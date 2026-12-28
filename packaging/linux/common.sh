# shellcheck shell=bash
# All paths are relative to the repository root.
readonly ASSET_DIR=packaging/linux/files
readonly RELEASE_DIR="${CARGO_TARGET_DIR:-target}/release"

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

require_command() {
	local command_name="$1"
	local remediation="$2"

	command -v "${command_name}" >/dev/null 2>&1 ||
		die "required command '${command_name}' was not found; ${remediation}"
}

distro_id() (
	if [[ -r /etc/os-release ]]; then
		# shellcheck disable=SC1091
		. /etc/os-release
	fi
	printf '%s' "${ID:-unknown}"
)

check_inputs() {
	local -r prefix=$1
	[[ "${prefix}" == /* ]] || die "PREFIX must be an absolute path"
	[[ "${prefix}" =~ ^/[A-Za-z0-9._/+:-]+$ && "/${prefix}/" != */../* ]] ||
		die "PREFIX contains unsupported characters: ${prefix}"

	local binary
	for binary in openergo-server openergo-client openergo; do
		[[ -x "${RELEASE_DIR}/${binary}" ]] ||
			die "missing prebuilt release binary: ${RELEASE_DIR}/${binary}; run make as an unprivileged user first"
	done
}

render_unit() {
	local template="$1"
	local destination="$2"
	local prefix="$3"
	local rendered

	grep -q '@PREFIX@' "${template}" || die "unit template has no @PREFIX@ placeholder: ${template}"
	rendered="$(mktemp)"
	sed "s|@PREFIX@|${prefix}|g" "${template}" >"${rendered}"
	install -m 0644 "${rendered}" "${destination}"
	rm -f -- "${rendered}"
}

# Only the copy destination includes DESTDIR. Units need the runtime prefix.
copy_common_files() {
	local -r root="$1" prefix="$2"
	local -r dest="$root$prefix"

	install -d -m 0755 \
		"${dest}/bin" \
		"${dest}/lib/systemd/system" \
		"${dest}/lib/systemd/user" \
		"${dest}/lib/udev/rules.d" \
		"${dest}/share/doc/openergo"

	install -m 0755 \
		"${RELEASE_DIR}/openergo-server" \
		"${RELEASE_DIR}/openergo-client" \
		"${RELEASE_DIR}/openergo" \
		"${dest}/bin/"

	install -m 0644 "${ASSET_DIR}/openergo.socket" \
		"${dest}/lib/systemd/system/openergo.socket"
	render_unit "${ASSET_DIR}/openergo.service.in" \
		"${dest}/lib/systemd/system/openergo.service" "${prefix}"
	render_unit "${ASSET_DIR}/openergo-client.service.in" \
		"${dest}/lib/systemd/user/openergo-client.service" "${prefix}"

	install -m 0644 \
		"docs/config-reference.md" \
		"docs/manual-install.md" \
		"${dest}/share/doc/openergo/"

	install -m 0644 "${ASSET_DIR}/70-openergo-uinput.rules" \
		"${dest}/lib/udev/rules.d/70-openergo-uinput.rules"
}
