#!/usr/bin/env bash
# Inspect the archive without installing it or executing maintainer scripts.
set -Eeuo pipefail

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

deb=${1:?usage: check-deb.sh path/to/openergo.deb}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

dpkg-deb -I "$deb"
dpkg-deb -c "$deb" | tee "$tmp/contents"
dpkg-deb -e "$deb" "$tmp/control"
dpkg-deb -x "$deb" "$tmp/files"

# Check the generated control files, including debhelper's lifecycle hooks.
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

# An unprivileged extraction loses the archive's owner and group.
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

# Catch staging paths accidentally baked into the rendered units.
grep -Fx 'ExecStart=/usr/bin/openergo-server --config /etc/openergo.toml' \
	usr/lib/systemd/system/openergo.service || die "invalid server ExecStart"
grep -Fx 'ExecStart=/usr/bin/openergo-client' \
	usr/lib/systemd/user/openergo-client.service || die "invalid client ExecStart"
