#!/usr/bin/env bash
set -Eeuo pipefail

source .github/workflows/release/common.sh
check_release_inputs

sudo apt-get update
sudo apt-get install -y \
	build-essential pkg-config libasound2-dev libudev-dev \
	dpkg-dev debhelper fakeroot lintian zstd

rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
