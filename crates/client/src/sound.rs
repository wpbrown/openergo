use rodio::{CpalError, CpalErrorKind, Decoder, DeviceSinkError};
use rootcause::prelude::*;
use std::io::Cursor;
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};
use tracing::warn;

const RETRY_DELAY: Duration = Duration::from_secs(5);

struct AudioOutput<T> {
    name: &'static str,
    connection: Option<Connection<T>>,
    create: fn(rodio::MixerDeviceSink) -> T,
    last_failure: Option<Instant>,
}

struct Connection<T> {
    output: T,
    errors: Arc<StreamErrors>,
    warned_realtime: bool,
}

#[derive(Default)]
struct StreamErrors {
    failure: OnceLock<CpalError>,
    realtime_denied: OnceLock<CpalError>,
}

impl StreamErrors {
    // Called on the audio thread. Defer logging and reopening to playback.
    fn record(&self, error: CpalError) {
        let slot = match error.kind() {
            // CPAL handles underrun recovery and automatic rerouting.
            CpalErrorKind::Xrun | CpalErrorKind::DeviceChanged => return,
            CpalErrorKind::RealtimeDenied => &self.realtime_denied,
            _ => &self.failure,
        };
        let _ = slot.set(error);
    }
}

pub struct SoundPlayer {
    output: AudioOutput<rodio::MixerDeviceSink>,
}

pub struct QueuedSoundPlayer {
    output: AudioOutput<(rodio::Player, rodio::MixerDeviceSink)>,
}

impl SoundPlayer {
    pub fn new(name: &'static str) -> Result<Self, Report> {
        Ok(Self {
            output: AudioOutput::new(name, std::convert::identity)?,
        })
    }

    pub fn play(&mut self, bytes: &'static [u8]) {
        let cursor = Cursor::new(bytes);
        if let Ok(source) = Decoder::try_from(cursor) {
            self.output.with_output(|sink| sink.mixer().add(source));
        }
    }
}

impl QueuedSoundPlayer {
    pub fn new(name: &'static str) -> Result<Self, Report> {
        Ok(Self {
            output: AudioOutput::new(name, |sink| {
                let player = rodio::Player::connect_new(sink.mixer());
                (player, sink)
            })?,
        })
    }

    pub fn play(&mut self, bytes: &'static [u8]) {
        let cursor = Cursor::new(bytes);
        if let Ok(source) = Decoder::try_from(cursor) {
            self.output.with_output(|(player, _)| player.append(source));
        }
    }

    pub fn play_repeat(&mut self, bytes: &'static [u8], n: u32) {
        for _ in 0..n {
            self.play(bytes);
        }
    }
}

impl<T> AudioOutput<T> {
    fn new(name: &'static str, create: fn(rodio::MixerDeviceSink) -> T) -> Result<Self, Report> {
        match Connection::open(create) {
            Ok(connection) => Ok(Self {
                name,
                connection: Some(connection),
                create,
                last_failure: None,
            }),
            Err(DeviceSinkError::NoDevice) => {
                warn!(
                    name,
                    "No default audio output available; will retry on playback"
                );
                Ok(Self {
                    name,
                    connection: None,
                    create,
                    last_failure: Some(Instant::now()),
                })
            }
            Err(error) => Err(error).context("Failed to open audio output")?,
        }
    }

    fn with_output<R>(&mut self, use_output: impl FnOnce(&T) -> R) -> Option<R> {
        let name = self.name;
        if let Some(connection) = &mut self.connection {
            if !connection.warned_realtime
                && let Some(error) = connection.errors.realtime_denied.get()
            {
                warn!(name, "Audio realtime scheduling denied: {error}");
                connection.warned_realtime = true;
            }
            if let Some(error) = connection.errors.failure.get() {
                warn!(name, kind = ?error.kind(), "Audio output stream failed; reopening {name}: {error}");
                self.connection = None;
            }
        }

        if self.connection.is_none() && self.can_retry() {
            match Connection::open(self.create) {
                Ok(connection) => {
                    self.connection = Some(connection);
                    self.last_failure = None;
                }
                Err(error) => {
                    warn!(name, "Failed to open audio output: {error}");
                    self.last_failure = Some(Instant::now());
                }
            }
        }

        self.connection
            .as_ref()
            .map(|connection| use_output(&connection.output))
    }

    fn can_retry(&self) -> bool {
        self.last_failure
            .is_none_or(|failure| failure.elapsed() >= RETRY_DELAY)
    }
}

impl<T> Connection<T> {
    fn open(create: fn(rodio::MixerDeviceSink) -> T) -> Result<Self, DeviceSinkError> {
        let errors = Arc::new(StreamErrors::default());
        let callback_errors = Arc::clone(&errors);
        let mut sink = rodio::DeviceSinkBuilder::from_default_device()?
            .with_error_callback(move |error| callback_errors.record(error))
            .open_sink_or_fallback()?;
        sink.log_on_drop(false);
        let output = create(sink);
        Ok(Self {
            output,
            errors,
            warned_realtime: false,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recoverable_events_do_not_require_reopening() {
        let errors = StreamErrors::default();
        for kind in [CpalErrorKind::Xrun, CpalErrorKind::DeviceChanged] {
            errors.record(CpalError::new(kind));
        }
        assert!(errors.realtime_denied.get().is_none());
        errors.record(CpalError::new(CpalErrorKind::RealtimeDenied));
        assert!(errors.realtime_denied.get().is_some());
        assert!(errors.failure.get().is_none());
    }

    #[test]
    fn first_stream_failure_is_preserved() {
        for kind in [
            CpalErrorKind::DeviceNotAvailable,
            CpalErrorKind::StreamInvalidated,
            CpalErrorKind::BackendError,
        ] {
            let errors = StreamErrors::default();
            errors.record(CpalError::new(kind));
            errors.record(CpalError::new(CpalErrorKind::Other));
            assert_eq!(errors.failure.get().unwrap().kind(), kind);
        }
    }
}
