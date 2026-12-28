# shellcheck shell=bash
# Helpers shared by the packaging scripts.

# The compiler for the released DEBs. Fedora and Arch use their distro's Rust.
# Keep in step with RUSTUP_TOOLCHAIN in .github/workflows/release.yml, which exports
# the source and vendor archives.
# shellcheck disable=SC2034
readonly DEB_RUST_TOOLCHAIN=1.100.1

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

require_command() {
	local -r command_name=$1
	local -r remediation=$2

	command -v "$command_name" >/dev/null 2>&1 ||
		die "required command '$command_name' was not found; $remediation"
}

# Print the X.Y.Z version from Cargo.toml. Call this from the repository root.
workspace_version() {
	local version
	version=$(sed -n 's/^version = "\([^"]*\)"/\1/p' Cargo.toml)
	[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected workspace version: $version"
	printf '%s\n' "$version"
}

# Debian and Fedora spell release candidates 0.4.0~rc2, because their tools sort
# "~" before the end of the string and so upgrade 0.4.0~rc2 to 0.4.0.
check_native_version() {
	local -r native_version=$1
	local -r version=$2
	local -r suffix=${native_version#"$version"}

	[[ $native_version == "$version$suffix" ]] ||
		die "package version $native_version does not match workspace version $version"
	[[ -z $suffix || $suffix =~ ^~rc[1-9][0-9]*$ ]] ||
		die "invalid release candidate suffix in package version: $native_version"
}
