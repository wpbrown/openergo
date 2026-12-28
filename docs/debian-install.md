# Install Openergo on Ubuntu or Debian

Use the same amd64 package on Ubuntu 24.04, Ubuntu 26.04 and Debian 13.
Download the main `.deb` and its matching `.deb.sha256` from the
[release page](https://github.com/wpbrown/openergo/releases).
Run these commands from the download directory. Replace `VERSION` with the
version in the name of the file you downloaded.

```sh
deb=openergo_VERSION-1_amd64.deb
sha256sum -c "$deb.sha256"
sudo apt install "./$deb"
systemctl status openergo.socket openergo.service
```

APT starts the system socket and server on a fresh systemd installation.
Only enroll trusted users. Membership allows a client to connect to the
local input tracking service. Run this from the account you want to enroll.

```sh
sudo usermod -aG openergo "$USER"
```

Log out of all sessions for this user and log back in. Check that `id`
includes `openergo`. Leave the `input` and `uinput` groups for the server.

```sh
id
systemctl --user daemon-reload
systemctl --user enable --now openergo-client.service
openergo
```

The CLI streams status until you press Ctrl+C. Check the connection with
`journalctl --user -u openergo-client.service -b`. User settings go in
`~/.config/openergo/client.toml`. See the [configuration reference](config-reference.md).

## Optional dwell clicks

The package prepares access to the kernel's uinput device. Clicks are
disabled by default. To authorize them, edit the existing section in
`/etc/openergo.toml` and run `sudo systemctl restart openergo.service`.

```toml
[dwell_click]
allow = true
```

If uinput is unavailable, keep `allow = false` to continue tracking.
Check `journalctl -u openergo.service -b` and `ls -l /dev/uinput`.
Expect owner `root`, group `uinput` and mode `0660`. Check local udev
rules for conflicts if the permissions differ.

## Updates and removal

Install a newer file with the same APT command. Review any configuration
prompts and restart the user service to run the new client binary.

```sh
systemctl --user restart openergo-client.service
```

To uninstall, first run `systemctl --user disable --now openergo-client.service`
for each enrolled user. Run `sudo apt remove openergo` to retain the server
configuration or `sudo apt purge openergo` to delete it. Groups, memberships
and files in home directories remain. To revoke access, run
`sudo gpasswd -d "$USER" openergo` and log out of all sessions.
