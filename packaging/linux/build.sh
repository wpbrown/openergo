#!/usr/bin/env bash
# make build: compile the release binaries, after checking that the Rust toolchain
# and native libraries are present.
#
# Runs on Ubuntu or Fedora as a normal user. Used for manual installs and by
# build-deb.sh. The Fedora spec and Arch PKGBUILD run cargo themselves.
# Writes to target/release/, or to CARGO_TARGET_DIR if set.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/linux/common.sh

# Required by the locked dependencies. rust_version_is_supported repeats the numbers.
readonly MINIMUM_RUST_VERSION=1.90.0

rust_version_is_supported() {
	local -r version=$1

	[[ $version =~ ^([0-9]+)\.([0-9]+)\.([0-9]+) ]] || return 1
	local -r major=${BASH_REMATCH[1]}
	local -r minor=${BASH_REMATCH[2]}

	((major > 1 || (major == 1 && minor >= 90)))
}

check_rust_toolchain() {
	if ! command -v cargo >/dev/null 2>&1 || ! command -v rustc >/dev/null 2>&1; then
		die "Cargo and Rust $MINIMUM_RUST_VERSION or newer are required. Install rustup as your normal user from https://rustup.rs/, then select a current stable toolchain"
	fi

	local rust_version
	rust_version=$(rustc --version | awk '{print $2}')
	if ! rust_version_is_supported "$rust_version"; then
		die "Rust $rust_version is too old; Rust $MINIMUM_RUST_VERSION or newer is required by locked dependencies. Install or update rustup as your normal user, then select a current stable toolchain"
	fi
}

check_native_dependencies() {
	local -a dependencies # pkg-config module:distro package
	local install_command
	if [[ $DISTRO_ID == fedora ]]; then
		dependencies=(
			"alsa:alsa-lib-devel"
			"libudev:systemd-devel"
		)
		install_command="sudo dnf install"
	else
		dependencies=(
			"alsa:libasound2-dev"
			"libudev:libudev-dev"
		)
		install_command="sudo apt install"
	fi

	local -a missing_packages=()
	local entry module package
	for entry in "${dependencies[@]}"; do
		module=${entry%%:*}
		package=${entry#*:}
		if ! pkg-config --exists "$module"; then
			missing_packages+=("$package")
		fi
	done

	if ((${#missing_packages[@]} > 0)); then
		die "native development libraries are missing. Run: $install_command ${missing_packages[*]}"
	fi
}

((EUID != 0)) || die "build must run as an unprivileged user, not root"
DISTRO_ID=$(distro_id)

if [[ $DISTRO_ID == fedora ]]; then
	require_command awk "install the Fedora package 'gawk'"
	require_command cc "run: sudo dnf install gcc gcc-c++ make"
	require_command pkg-config "install the Fedora package 'pkgconf-pkg-config'"
else
	require_command awk "install the Ubuntu package 'gawk'"
	require_command cc "install the Ubuntu package 'build-essential'"
	require_command pkg-config "install the Ubuntu package 'pkg-config'"
fi

check_rust_toolchain
check_native_dependencies

cargo build --release --locked \
	--package openergo-server \
	--package openergo-client \
	--package openergo-cli
