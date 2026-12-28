#!/usr/bin/env bash
# Compile Openergo and package one Debian revision of it.
#
# Runs on Ubuntu 24.04 as a normal user, after install-build-deps.sh. Packages the
# source tree this script is in. build-release.sh runs it in an unpacked archive.
# Writes the DEB and its .sha256 file to target/package/, and prints the DEB's path.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

((EUID != 0)) || die "Debian packages must be built as an unprivileged user"
(($# == 1 || $# == 2)) ||
	die "usage: packaging/debian/build-deb.sh <revision> [package version]"
revision=$1
[[ $revision =~ ^[1-9][0-9]*$ ]] || die "the revision must be a positive integer: $revision"
version=$(workspace_version)
native_version=${2:-$version}
check_native_version "$native_version" "$version"

# One DEB serves every supported Debian and Ubuntu version, so link it against the
# oldest one's libraries.
# shellcheck disable=SC1091
distro=$(. /etc/os-release && printf '%s %s' "$ID" "$VERSION_ID")
[[ $distro == "ubuntu 24.04" ]] || die "build the shared package on Ubuntu 24.04, not $distro"
[[ $(dpkg --print-architecture) == amd64 ]] || die "build the shared package on amd64"

export RUSTUP_TOOLCHAIN=$DEB_RUST_TOOLCHAIN
[[ $(rustc --version) == "rustc $RUSTUP_TOOLCHAIN "* ]] ||
	die "install Rust with rustup toolchain install $RUSTUP_TOOLCHAIN --profile minimal"

make build

# dpkg-buildpackage writes its outputs into the parent of the tree it builds, so
# give it a private parent directory.
out=$(realpath -m -- "${CARGO_TARGET_DIR:-target}/package")
mkdir -p "$out"
build=$(mktemp -d "$out/build.XXXXXXXX")
trap 'rm -rf -- "$build"' EXIT

# That tree holds only debian/ and the staged files in root/. debian/rules copies
# root/ into the package. With the real source tree, debhelper would find our
# Makefile and try to build with it.
package_tree=$build/openergo-$native_version
mkdir "$package_tree"
cp -a packaging/debian/debian "$package_tree/"
make stage PREFIX=/usr DESTDIR="$package_tree/root"
install -m 0644 docs/debian-install.md "$package_tree/root/usr/share/doc/openergo/"

# dpkg reads the package version from the changelog.
cat >"$package_tree/debian/changelog" <<CHANGELOG
openergo ($native_version-$revision) unstable; urgency=medium

  * Package upstream version $native_version (revision $revision).

 -- Will Brown <opensource@rebeagle.com>  $(LC_ALL=C date -R)
CHANGELOG

(
	cd "$package_tree"
	dpkg-buildpackage -b -us -uc
)

deb=openergo_$native_version-${revision}_amd64.deb
./packaging/debian/check-deb.sh "$build/$deb"

# Show the debug symbol package in the log. We do not release it.
cd "$build"
debug_deb=openergo-dbgsym_$native_version-${revision}_amd64.ddeb
if [[ -f $debug_deb ]]; then
	dpkg-deb -I "$debug_deb"
	dpkg-deb -c "$debug_deb"
fi

lintian --fail-on error "$deb"

sha256sum "$deb" >"$deb.sha256"
mv -- "$deb" "$deb.sha256" "$out/"
printf '%s\n' "$out/$deb"
