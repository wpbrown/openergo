#!/usr/bin/env bash
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/linux/common.sh

# Package builders supply an empty staging root and prebuilt binaries.
[[ -n ${DESTDIR:-} ]] || die "stage requires a nonempty DESTDIR"
root=$(realpath -m -- "$DESTDIR")
[[ $root != / ]] || die "cannot stage into /"

prefix=${PREFIX:-/usr/local}
check_inputs "$prefix"
umask 022
mkdir -p -- "$root"
entry=$(find "$root" -mindepth 1 -print -quit)
[[ -z $entry ]] || die "DESTDIR must be empty"

# Keep even temporary unit files inside the offline root.
dest="$root$prefix"
TMPDIR="$root" copy_common_files "$root" "$prefix"

# Native packages use vendor directories and distro-managed groups.
install -d -m 0755 "${dest}/share/man/man1"
install -m 0644 "${ASSET_DIR}"/openergo*.1 "${dest}/share/man/man1/"
install -Dm 0644 "${ASSET_DIR}/openergo.sysusers" "${dest}/lib/sysusers.d/openergo.conf"
install -Dm 0644 "${ASSET_DIR}/openergo.conf" "${dest}/lib/modules-load.d/openergo.conf"
install -Dm 0644 "${ASSET_DIR}/openergo.toml" "${root}/etc/openergo.toml"
