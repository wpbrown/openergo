# Packaging

These scripts build Openergo from source and turn it into distro packages. They
are plain Bash, run on any suitable machine, and know nothing about GitHub Actions.
Choosing versions and publishing is the job of [`.github/release`](../.github/release/README.md).

| Path | Contents |
| --- | --- |
| `lib.sh` | Helpers and version checks used by the other scripts |
| `prepare-sources.sh` | Exports the source that all release packages are built from, and vendored crates for offline builds |
| `linux/` | `make build`, `make stage` and `make install`, one script each |
| `linux/files/` | systemd units, udev rule, groups, man pages and default configuration |
| `debian/` | Builds the DEB for Debian and Ubuntu. `debian/debian/` is the metadata directory that dpkg requires |
| `fedora/` | Creates the SRPM that COPR builds, and checks that it compiles |
| `arch/` | Renders the AUR recipe, and checks that it builds and updates the published one |

Each script starts with a comment on where it runs, what it needs and what it writes.

## How a release is built

```
prepare-sources.sh ── source and vendor archives
  ├─ debian/build-release.sh ── DEB, built on Ubuntu 24.04
  ├─ fedora/docker-srpm.sh ── SRPM ── fedora/docker-rebuild.sh ── test RPM, discarded
  └─ arch/docker-run.sh ── render-recipe.sh ── build-package.sh ── compare-with-aur.sh
```

The Fedora and Arch test packages are discarded, because COPR and AUR users build their
own. The Arch build runs in a container that cannot write to the repository, including
the recipe in `target/package/aur/`.

The DEB and Fedora builds are offline and use both archives. The Arch recipe uses only
the source archive, and cargo downloads the crates.

All three packages run `make stage`, which copies built programs and the files in
`linux/files/` into a staging directory. The Arch recipe and Fedora spec compile
with cargo directly. The DEB uses `make build`.

`docker-*.sh` scripts run on the host and start a container. The other scripts in
`fedora/` and `arch/` run inside one, or directly on a machine with that distro.

`arch/openergo-git/` is a separate AUR recipe that builds the latest `master`. It takes
its version from the last stable tag, so release tags must stay reachable from
`master`. The release workflow does not publish it. Its `PKGBUILD` and `.SRCINFO` are
pushed to the AUR by hand, and only when the recipe changes.

Release candidates are spelled `0.4.1~rc2` on Debian and Fedora, and `0.4.1rc2` on
Arch. The source archive is always named after the plain version, `0.4.1`.

## Running it locally

Everything is written to `target/package/`. Run these from the repository root, in a
clean checkout of the commit to package. The source archive leaves out uncommitted
changes, but the version, the scripts and the Arch template are read from the checkout,
so a modified checkout can give a mixed result.

```sh
./packaging/prepare-sources.sh HEAD

# Fedora. Needs Docker.
./packaging/fedora/docker-srpm.sh 44 0.4.1
./packaging/fedora/docker-rebuild.sh 44 0.4.1

# Arch. Needs Docker. Remove target/package/aur before repeating this. The build image
# is cached and goes stale. packaging/arch/Dockerfile says how to rebuild it.
./packaging/arch/docker-run.sh render-recipe.sh \
    target/package/sources/openergo-0.4.1.tar.gz target/package/aur
./packaging/arch/docker-run.sh build-package.sh 0.4.1
# This fails if the AUR already has 0.4.1-1 with a different recipe, as it should.
./packaging/arch/docker-run.sh compare-with-aur.sh stable 0.4.1

# Debian. Needs a disposable Ubuntu 24.04 machine with rustup.
./packaging/debian/install-build-deps.sh
./packaging/debian/build-release.sh 0.4.1
```

To package the checkout as it is, without exporting it, use
`./packaging/debian/build-deb.sh 1`. To install from source without a package, see
[Manual installation](../docs/manual-install.md).
