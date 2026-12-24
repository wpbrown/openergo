# Install Openergo on Arch Linux

The x86_64 recipe is generated from `packaging/arch/PKGBUILD.in` for
each release candidate. Openergo is not yet published on the AUR.

## Build and install

On an up-to-date Arch builder, install the build tools.

```sh
sudo pacman -Syu --needed base-devel
```

Use the extracted artifact from the **Linux release** candidate run.
To generate the same files locally in a tagged source checkout, place
the release archive and its `.sha256` file in `sources/` and run the
following command with the matching version and Arch revision.

```sh
.github/workflows/release/prepare-aur.sh sources/openergo-0.3.2.tar.gz 1 aur
```

Review `aur/PKGBUILD`. Before publication, copy the
matching `sources/openergo-<version>.tar.gz` into the `aur/` directory.
After publication, makepkg can fetch that archive from GitHub instead.
Run these commands as your normal user from the candidate directory.

```sh
cd aur
makepkg -s
```

On the target machine, update Arch and reboot if the kernel changed.
Install the main package, adjusting the filename to the version you built.
Start both system units explicitly.

```sh
sudo pacman -U ./openergo-0.3.2-1-x86_64.pkg.tar.zst
sudo systemctl enable --now openergo.socket openergo.service
systemctl status openergo.socket openergo.service
```

## Enable the client

From the account that should receive usage data, run
`sudo usermod -aG openergo "$USER"`. Leave the raw device groups
`input` and `uinput` to the server. Log out of all sessions and back in,
then check that `id` lists `openergo` before starting the client.

```sh
id
systemctl --user daemon-reload
systemctl --user enable --now openergo-client.service
openergo
```

Press Ctrl+C to exit the status monitor. Check the connection with
`journalctl --user -b -u openergo-client.service`. Per-user settings go
in `~/.config/openergo/client.toml`. See the [configuration reference](config-reference.md).

## Optional dwell clicks

To authorize clicks, set `allow = true` in the existing `[dwell_click]`
section of `/etc/openergo.toml` and run `sudo systemctl restart openergo.service`.
If clicks fail, check `journalctl -b -u openergo.service` and
`ls -l /dev/uinput`. Expect owner `root`, group `uinput` and mode `0660`.
Tracking can run with clicks disabled if the kernel lacks uinput.

## Upgrades and removal

Install the newer package with `sudo pacman -U` and its filename. Merge
any changes from `/etc/openergo.toml.pacnew`. Restart the running server
with `sudo systemctl try-restart openergo.service`. Running clients
reconnect. Each user can then load the updated client with
`systemctl --user try-restart openergo-client.service`.

Before removal, have each enrolled user run
`systemctl --user disable --now openergo-client.service`. Then run

```sh
sudo systemctl disable --now openergo.socket openergo.service
sudo pacman -R openergo
```

Pacman saves an edited server configuration as `/etc/openergo.toml.pacsave`.
Group memberships and user data remain. Review the saved configuration
before restoring any settings on reinstall.
