#!/usr/bin/env bash
# Run one of the scripts in this directory in an Arch container, for example:
#   packaging/arch/docker-run.sh build-package.sh 0.4.0 1
#
# Runs on the host with Docker. The scripts can read the whole repository but write
# only to target/package/aur/, which this creates. They need the network for makepkg's
# crates and the public AUR.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

(($# >= 1)) || die "usage: packaging/arch/docker-run.sh <script> [arguments...]"
script=packaging/arch/$1
shift
[[ -x $script ]] || die "no such script: $script"

# Docker reuses the cached image after the first script. The Dockerfile says how to
# rebuild a stale one.
image=openergo-arch-builder
docker build --build-arg BUILDER_UID="$(id -u)" --tag "$image" packaging/arch

# makepkg runs build scripts from third-party crates. Mount the repository read-only,
# so that they cannot change the scripts that later steps run from it.
out=target/package/aur
mkdir -p "$out"
docker run --rm --volume "$PWD:/repo:ro" --volume "$PWD/$out:/repo/$out" \
	--workdir /repo "$image" "$script" "$@"
