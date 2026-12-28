#!/usr/bin/env bash
# Run one of the scripts in this directory in an Arch container, for example:
#   packaging/arch/docker-run.sh build-package.sh 0.4.0
#
# Runs on the host with Docker. The scripts can read the whole repository but write
# only to target/package/aur/, which this creates. build-package.sh cannot write even
# there. They need the network for makepkg's crates and the public AUR.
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

# build-package.sh runs build scripts from third-party crates. Give it only a read-only
# repository, so that they cannot change the recipe or the scripts that later steps run.
out=target/package/aur
mkdir -p "$out"
volumes=(--volume "$PWD:/repo:ro")
[[ $script == */build-package.sh ]] || volumes+=(--volume "$PWD/$out:/repo/$out")
docker run --rm "${volumes[@]}" --workdir /repo "$image" "$script" "$@"
