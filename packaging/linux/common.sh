# shellcheck shell=bash
# Shared by build.sh, stage.sh and install.sh. Source this from the repository root,
# because all paths here are relative to it.

source packaging/lib.sh

readonly ASSET_DIR=packaging/linux/files
readonly RELEASE_DIR="${CARGO_TARGET_DIR:-target}/release"

# The body is a subshell, so os-release cannot overwrite the caller's variables.
distro_id() (
	if [[ -r /etc/os-release ]]; then
		# shellcheck disable=SC1091
		. /etc/os-release
	fi
	printf '%s' "${ID:-unknown}"
)

# Fail before changing anything if PREFIX is unsafe or the binaries are not built.
check_inputs() {
	local -r prefix=$1
	[[ $prefix == /* ]] || die "PREFIX must be an absolute path"
	# The prefix is substituted into systemd units with sed, so allow only characters
	# that mean nothing special to either.
	[[ $prefix =~ ^/[A-Za-z0-9._/+:-]+$ && "/$prefix/" != */../* ]] ||
		die "PREFIX contains unsupported characters: $prefix"

	local binary
	for binary in openergo-server openergo-client openergo; do
		[[ -x $RELEASE_DIR/$binary ]] ||
			die "missing prebuilt release binary: $RELEASE_DIR/$binary; run make as an unprivileged user first"
	done
}

render_unit() {
	local -r template=$1
	local -r destination=$2
	local -r prefix=$3
	local rendered

	grep -q '@PREFIX@' "$template" || die "unit template has no @PREFIX@ placeholder: $template"
	rendered=$(mktemp)
	sed "s|@PREFIX@|$prefix|g" "$template" >"$rendered"
	install -m 0644 "$rendered" "$destination"
	rm -f -- "$rendered"
}

# Copy the files that manual installs and distro packages have in common.
# The root is the staging directory, or empty for a live install. It is only part of
# the copy destination. The units must name the path they will run from, the prefix.
copy_common_files() {
	local -r root=$1
	local -r prefix=$2
	local -r dest=$root$prefix

	install -d -m 0755 \
		"$dest/bin" \
		"$dest/lib/systemd/system" \
		"$dest/lib/systemd/user" \
		"$dest/lib/udev/rules.d" \
		"$dest/share/doc/openergo"

	install -m 0755 \
		"$RELEASE_DIR/openergo-server" \
		"$RELEASE_DIR/openergo-client" \
		"$RELEASE_DIR/openergo" \
		"$dest/bin/"

	install -m 0644 "$ASSET_DIR/openergo.socket" \
		"$dest/lib/systemd/system/openergo.socket"
	render_unit "$ASSET_DIR/openergo.service.in" \
		"$dest/lib/systemd/system/openergo.service" "$prefix"
	render_unit "$ASSET_DIR/openergo-client.service.in" \
		"$dest/lib/systemd/user/openergo-client.service" "$prefix"

	install -m 0644 \
		docs/config-reference.md \
		docs/manual-install.md \
		"$dest/share/doc/openergo/"

	install -m 0644 "$ASSET_DIR/70-openergo-uinput.rules" \
		"$dest/lib/udev/rules.d/70-openergo-uinput.rules"
}
