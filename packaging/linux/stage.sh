#!/usr/bin/env bash
# make stage: copy prebuilt binaries and support files into DESTDIR for a distro
# package. It never touches the running system.
#
# All three distro package builds run this. Expects binaries from "make build" (or an
# equivalent cargo build) and an empty or missing DESTDIR. Packages use PREFIX=/usr.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/linux/common.sh

[[ -n ${DESTDIR:-} ]] || die "stage requires a nonempty DESTDIR"
root=$(realpath -m -- "$DESTDIR")
[[ $root != / ]] || die "cannot stage into /"

prefix=${PREFIX:-/usr/local}
check_inputs "$prefix"
umask 022
mkdir -p -- "$root"
entry=$(find "$root" -mindepth 1 -print -quit)
[[ -z $entry ]] || die "DESTDIR must be empty"

# TMPDIR keeps even the temporary unit files inside DESTDIR.
TMPDIR="$root" copy_common_files "$root" "$prefix"

# Packages also need these. "make install" puts its configuration in /etc and creates
# the groups itself, while packages use the vendor directories and systemd-sysusers.
dest=$root$prefix
install -d -m 0755 "$dest/share/man/man1"
install -m 0644 "$ASSET_DIR"/openergo*.1 "$dest/share/man/man1/"
install -Dm 0644 "$ASSET_DIR/openergo.sysusers" "$dest/lib/sysusers.d/openergo.conf"
install -Dm 0644 "$ASSET_DIR/openergo.conf" "$dest/lib/modules-load.d/openergo.conf"
install -Dm 0644 "$ASSET_DIR/openergo.toml" "$root/etc/openergo.toml"
