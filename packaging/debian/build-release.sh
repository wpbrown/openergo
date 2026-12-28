#!/usr/bin/env bash
# Build the release DEBs from the exported archives: the requested revision, which
# is published, and the next one, which is only for testing upgrades.
#
# Runs on Ubuntu 24.04 as a normal user, after install-build-deps.sh. Expects the
# archives from prepare-sources.sh, with .sha256 files, in target/package/sources/.
# Writes both DEBs to target/package/.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

(($# == 2)) || die "usage: packaging/debian/build-release.sh <revision> <package version>"
revision=$1
native_version=$2
[[ $revision =~ ^[1-9][0-9]*$ ]] || die "the revision must be a positive integer: $revision"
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

upgrade_revision=$((revision + 1))
./packaging/debian/build-deb.sh "$revision" "$native_version"
./packaging/debian/build-deb.sh "$upgrade_revision" "$native_version"

cd target/package
sha256sum -c ./*.deb.sha256
cp ./*.deb "$out/"
