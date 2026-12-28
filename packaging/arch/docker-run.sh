#!/usr/bin/env bash
# Run one of the scripts in this directory in an Arch container, for example:
#   packaging/arch/docker-run.sh build-package.sh 0.4.0 1
#
# Runs on the host with Docker. The repository is mounted, so results land in the
# checkout. The scripts need the network for makepkg's crates and the public AUR.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

(($# >= 1)) || die "usage: packaging/arch/docker-run.sh <script> [arguments...]"
script=packaging/arch/$1
shift
[[ -x $script ]] || die "no such script: $script"

# Docker reuses the cached image after the first script.
image=openergo-arch-builder
docker build --build-arg BUILDER_UID="$(id -u)" --tag "$image" packaging/arch
docker run --rm --volume "$PWD:/repo" --workdir /repo "$image" "$script" "$@"
