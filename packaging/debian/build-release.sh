#!/usr/bin/env bash
set -Eeuo pipefail
sudo apt-get update
sudo apt-get install -y build-essential pkg-config libasound2-dev libudev-dev \
	dpkg-dev debhelper fakeroot lintian zstd
rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
cd target/package/sources
sha256sum -c ./*.sha256
tar xf "openergo-$BASE.tar.gz"
cd "openergo-$BASE"
tar xf "../openergo-$BASE-vendor.tar.zst"
echo >>.cargo/config.toml
cat extra-config.toml >>.cargo/config.toml
export CARGO_NET_OFFLINE=true DEB_VERSION_SUFFIX="${PACKAGE#"$BASE"}"
./packaging/debian/build-deb.sh "$REVISION"
./packaging/debian/build-deb.sh "$(python3 -c 'import sys; print(int(sys.argv[1])+1)' "$REVISION")"
cd target/package
sha256sum -c ./*.deb.sha256
cp ./*.deb "$GITHUB_WORKSPACE/"
