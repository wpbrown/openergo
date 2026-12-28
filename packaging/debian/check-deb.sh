#!/usr/bin/env bash
# Check a built DEB without installing it or running its maintainer scripts.
#
# Runs anywhere dpkg-deb is available. build-deb.sh runs it on every DEB.
# Prints the package metadata and contents, and fails on the first problem.
set -Eeuo pipefail

# shellcheck source=packaging/lib.sh
source "$(dirname -- "$0")/../lib.sh"

(($# == 1)) || die "usage: packaging/debian/check-deb.sh <path to openergo DEB>"
deb=$1
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

dpkg-deb -I "$deb"
dpkg-deb -c "$deb" | tee "$tmp/contents"
dpkg-deb -e "$deb" "$tmp/control"
dpkg-deb -x "$deb" "$tmp/files"

# Debhelper generates prerm and postrm and extends our postinst.
[[ $(dpkg-deb -f "$deb" Package) == openergo ]] || die "expected the main openergo package"
[[ $(dpkg-deb -f "$deb" Architecture) == amd64 ]] || die "expected an amd64 package"
[[ $(cat "$tmp/control/conffiles") == /etc/openergo.toml ]] ||
	die "expected /etc/openergo.toml as the only conffile"

for script in postinst prerm postrm; do
	[[ -x $tmp/control/$script ]] || die "missing or non-executable $script"
	sh -n "$tmp/control/$script"
done

depends=$(dpkg-deb -f "$deb" Depends)
for dep in libasound2t64 libc6 libgcc-s1 libudev1 init-system-helpers systemd udev kmod; do
	grep -qw "$dep" <<<"$depends" || die "missing dependency: $dep"
done

# Check owners and modes in the archive listing, because unpacking as a normal user
# loses the owners. Columns: 1 mode, 2 owner/group, 6 path.
awk '{
	mode = "-rw-r--r--"
	if ($1 ~ /^d/) mode = "drwxr-xr-x"
	if ($6 ~ /^\.\/usr\/bin\/openergo/) mode = "-rwxr-xr-x"
	if ($2 != "root/root" || $1 != mode) {
		print "bad permissions:", $0
		exit 1
	}
}' "$tmp/contents"

cd "$tmp/files"
for bin in usr/bin/openergo{,-client,-server}; do
	[[ -x $bin ]] || die "missing or non-executable $bin"
	# A binary built in the Nix dev shell cannot run on Debian.
	if grep -aFq /nix/store/ "$bin"; then
		die "unexpected Nix path in $bin"
	fi
done

required_files=(
	etc/openergo.toml
	usr/lib/modules-load.d/openergo.conf
	usr/lib/sysusers.d/openergo.conf
	usr/lib/udev/rules.d/70-openergo-uinput.rules
	usr/lib/systemd/system/openergo.socket
	usr/share/doc/openergo/copyright
)
for path in "${required_files[@]}"; do
	[[ -s $path ]] || die "missing $path"
done

# The units must name the installed paths, not the staging directory.
grep -Fx 'ExecStart=/usr/bin/openergo-server --config /etc/openergo.toml' \
	usr/lib/systemd/system/openergo.service || die "invalid server ExecStart"
grep -Fx 'ExecStart=/usr/bin/openergo-client' \
	usr/lib/systemd/user/openergo-client.service || die "invalid client ExecStart"
