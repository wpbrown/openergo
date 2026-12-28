# Install Openergo on Fedora

Openergo is published for x86_64 Fedora 44 and 45 through the
[wpbrown/openergo COPR project](https://copr.fedorainfracloud.org/coprs/wpbrown/openergo/).
Enable the project, install the package and start the system units.

```sh
sudo dnf copr enable wpbrown/openergo
sudo dnf install openergo
sudo systemctl enable --now openergo.socket openergo.service
systemctl status openergo.socket openergo.service
```

Enroll only the account that should receive usage data. Run this command
from that account and leave membership in `input` and `uinput` to the server.

```sh
sudo usermod -aG openergo "$USER"
```

Log out of all sessions and log back in. Verify that `id` shows the
`openergo` group. Then start the user client and watch the status stream.

```sh
id
systemctl --user daemon-reload
systemctl --user enable --now openergo-client.service
openergo
```

Press Ctrl+C to exit the monitor. Check the client connection with
`journalctl --user -u openergo-client.service -b`.

## Optional dwell clicks

To allow dwell clicks, change `allow` to `true` in the existing
`[dwell_click]` section of `/etc/openergo.toml` and run
`sudo systemctl restart openergo.service`. If the kernel lacks uinput
support, leave this setting disabled. For diagnostics, check
`ls -l /dev/uinput` and `journalctl -b -u openergo.service`. Expect
owner `root`, group `uinput` and mode `0660`. Check local udev rules and
SELinux audit messages if access fails.

User settings go in `~/.config/openergo/client.toml`.
See the [configuration reference](config-reference.md).

## Release candidates

To test release candidates, also enable the preview project. Keep the stable
project enabled, because the preview project never receives stable releases.

```sh
sudo dnf copr enable wpbrown/openergo-preview
sudo dnf upgrade
```

## Upgrades and removal

`sudo dnf upgrade` brings Openergo updates with the rest of the system. After
updating, review any `.rpmnew` config and restart the client with
`systemctl --user restart openergo-client.service`. Before removing the
package, run `systemctl --user disable --now openergo-client.service`
for each enrolled user. Then run `sudo dnf remove openergo`. Edited
configuration may be saved as `/etc/openergo.toml.rpmsave`. Group
memberships and files in home directories remain.
