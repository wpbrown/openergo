#!/usr/bin/env bash
# make install: install onto this machine and start the server, for people building
# from source. Distro packages use stage.sh instead.
#
# Runs as root on a systemd distro, after "make build" as a normal user. Installs under
# PREFIX (default /usr/local) and /etc, and keeps an existing /etc/openergo.toml.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/linux/common.sh

check_install_dependencies() {
	require_command modprobe "install the 'kmod' package"
	require_command sed "install the 'sed' package"
	require_command mktemp "install the 'coreutils' package"
	require_command grep "install the 'grep' package"
	require_command install "install the 'coreutils' package"

	if [[ $(distro_id) == fedora ]]; then
		require_command getent "install the Fedora package 'glibc-common'"
		require_command groupadd "install the Fedora package 'shadow-utils'"
		require_command udevadm "install the Fedora package 'systemd-udev'"
		require_command systemctl "install the Fedora package 'systemd'"
	else
		require_command getent "install the Ubuntu package 'libc-bin'"
		require_command groupadd "install the Ubuntu package 'passwd'"
		require_command udevadm "install the Ubuntu package 'udev'"
		require_command systemctl "this installer requires a systemd-based Linux system"
	fi
}

ensure_group() {
	local -r group_name=$1

	if getent group "$group_name" >/dev/null; then
		printf 'Reusing existing group: %s\n' "$group_name"
	else
		groupadd --system "$group_name"
		printf 'Created system group: %s\n' "$group_name"
	fi
}

install_manual_files() {
	local -r prefix=$1
	copy_common_files "" "$prefix"

	install -m 0644 LICENSE "$prefix/share/doc/openergo/"
	install -m 0644 "$ASSET_DIR/openergo.conf" \
		/etc/modules-load.d/openergo.conf

	if [[ -e /etc/openergo.toml || -L /etc/openergo.toml ]]; then
		printf 'Preserved existing server configuration: /etc/openergo.toml\n'
	else
		install -m 0644 "$ASSET_DIR/openergo.toml" /etc/openergo.toml
		printf 'Installed default server configuration: /etc/openergo.toml\n'
	fi
}

reload_uinput_access() {
	# Our udev rule sets the group of /dev/uinput. Reloading rules does not apply them
	# to a device that already exists, so trigger it again. Tracking works without
	# uinput, so a failure here is only a warning.
	if ! systemctl is-active --quiet systemd-udevd.service ||
		! udevadm control --reload-rules ||
		! modprobe uinput ||
		! udevadm trigger --action=add --subsystem-match=misc --sysname-match=uinput --settle ||
		[[ ! -c /dev/uinput ]]; then
		printf '%s\n' 'warning: failed to prepare /dev/uinput. Dwell clicking may be unavailable.' >&2
	fi
}

# Give the new files the SELinux labels that Fedora's policy sets for their paths.
restore_selinux_contexts() {
	local -r prefix=$1

	command -v getenforce >/dev/null 2>&1 || return 0
	[[ $(getenforce) != Disabled ]] || return 0

	require_command restorecon "install the Fedora package 'policycoreutils'"
	restorecon -F \
		"$prefix/bin/openergo-server" \
		"$prefix/bin/openergo-client" \
		"$prefix/bin/openergo" \
		"$prefix/lib/systemd/system/openergo.socket" \
		"$prefix/lib/systemd/system/openergo.service" \
		"$prefix/lib/systemd/user/openergo-client.service" \
		/etc/openergo.toml \
		"$prefix/lib/udev/rules.d/70-openergo-uinput.rules" \
		/etc/modules-load.d/openergo.conf ||
		die "failed to restore SELinux contexts on installed Openergo files"
}

activate_system_services() {
	systemctl daemon-reload || die "systemd daemon-reload failed"
	systemctl enable openergo.socket openergo.service ||
		die "failed to enable the Openergo system socket and service"

	# Restart the socket while the service is stopped so it inherits the new socket.
	systemctl stop openergo.service || die "failed to stop the existing Openergo service"
	systemctl restart openergo.socket || die "failed to start or restart openergo.socket"
	systemctl start openergo.service || die "failed to start openergo.service"

	# Catch a service that starts and then exits straight away.
	sleep 1
	if ! systemctl is-active --quiet openergo.socket || ! systemctl is-active --quiet openergo.service; then
		systemctl status --no-pager openergo.socket openergo.service >&2 || true
		journalctl --no-pager --lines=50 -u openergo.socket -u openergo.service >&2 || true
		die "Openergo system socket or service did not remain active after installation"
	fi
}

((EUID == 0)) || die "install must run as root (for example, sudo make install)"
[[ -z ${DESTDIR:-} ]] || die "use make stage to install into DESTDIR"

prefix=${PREFIX:-/usr/local}
check_inputs "$prefix"
check_install_dependencies

# The socket and udev rule must be able to resolve their groups immediately.
getent group input >/dev/null ||
	die "required distro-managed group 'input' does not exist; this installer expects a systemd Linux input-device group"
ensure_group openergo
ensure_group uinput

install_manual_files "$prefix"
restore_selinux_contexts "$prefix"
reload_uinput_access
activate_system_services

printf 'Openergo installed under %s. Client user enrollment and service enablement remain manual.\n' "$prefix"
