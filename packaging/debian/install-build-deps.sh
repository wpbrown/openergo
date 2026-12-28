#!/usr/bin/env bash
# Install what build-deb.sh and build-release.sh need.
#
# Runs on a disposable Ubuntu 24.04 machine with sudo and rustup. It changes the
# system it runs on, so do not use it on a machine you care about.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

sudo apt-get update
sudo apt-get install -y \
	build-essential pkg-config libasound2-dev libudev-dev \
	dpkg-dev debhelper fakeroot lintian zstd
rustup toolchain install "$DEB_RUST_TOOLCHAIN" --profile minimal
