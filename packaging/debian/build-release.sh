#!/usr/bin/env bash
# Build the release DEB from the exported archives.
#
# Runs on Ubuntu 24.04 as a normal user, after install-build-deps.sh. Expects the
# archives from prepare-sources.sh, with .sha256 files, in target/package/sources/.
# Writes the DEB to target/package/.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

(($# == 1)) || die "usage: packaging/debian/build-release.sh <package version>"
native_version=$1
version=$(workspace_version)
check_native_version "$native_version" "$version"

out=$PWD/target/package
cd "$out/sources"
sha256sum -c ./*.sha256

# Build in the unpacked archive, not the checkout, so that all distros package the
# same source. The scripts below are therefore the archived copies as well.
tar -xf "openergo-$version.tar.gz"
cd "openergo-$version"
tar -xf "../openergo-$version-vendor.tar.zst"

# Build offline with the vendored crates, keeping the project's own Cargo settings.
echo >>.cargo/config.toml
cat extra-config.toml >>.cargo/config.toml
export CARGO_NET_OFFLINE=true

# Keep the outputs in this tree, even if the caller has set another target directory.
export CARGO_TARGET_DIR="$PWD/target"
./packaging/debian/build-deb.sh 1 "$native_version"

cd target/package
sha256sum -c ./*.deb.sha256
cp ./*.deb "$out/"
