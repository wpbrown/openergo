# Install Openergo on Arch Linux

The [openergo AUR package](https://aur.archlinux.org/packages/openergo)
builds the stable release from source for x86_64.

## Install with an AUR helper

On an up-to-date Arch system, run the command for your helper as your
normal user. Review the recipe before approving the build.

**yay**

```sh
yay -S openergo
```

**paru**

```sh
paru -S openergo
```

After installation, [enable the server](#enable-the-server).

## Install manually

If you don't use an AUR helper, install the build tools and clone the recipe.

```sh
sudo pacman -Syu --needed base-devel git
git clone https://aur.archlinux.org/openergo.git
cd openergo
```

Review `PKGBUILD` and `.SRCINFO`. As your normal user, build and install
Openergo and its dependencies.

```sh
makepkg -si
```

## Development package

The [openergo-git AUR package](https://aur.archlinux.org/packages/openergo-git)
builds the latest commit on `master` instead of the stable release. It replaces
`openergo`, so only one of them can be installed. Install it with
`yay -S openergo-git` or `paru -S openergo-git` and approve the removal of
`openergo`. To install it manually, follow the steps above with
`https://aur.archlinux.org/openergo-git.git` and the `openergo-git` directory.

Switching between the two packages saves an edited `/etc/openergo.toml` as
`/etc/openergo.toml.pacsave` and installs the default. Copy your settings back,
then restart a running server with `sudo systemctl try-restart openergo.service`.

AUR helpers look for new commits only when asked to check development packages.
Upgrade with `yay -Syu --devel` or `paru -Syu --devel`. For a manual upgrade, run
these in the recipe directory, review any changes and build again.

```sh
git restore PKGBUILD
git pull --ff-only
makepkg -si
```

The rest of this guide applies to both packages. Use `openergo-git` as the
package name when removing this one.

## Enable the server

If the system update changed your kernel, reboot first. Then enable
both system units.

```sh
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

Use `yay -Syu` or `paru -Syu` to upgrade with your helper. For a manual
upgrade, run `git pull --ff-only` in the recipe directory, review the
changes and run `makepkg -si` again.

Merge any changes from `/etc/openergo.toml.pacnew`. Restart the running server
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
