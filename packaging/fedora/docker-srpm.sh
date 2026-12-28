#!/usr/bin/env bash
# Create the SRPM by running build-srpm.sh in an offline Fedora container.
#
# Runs on the host with Docker. Expects the archives from prepare-sources.sh, with
# .sha256 files, in target/package/sources/. Writes the SRPM beside them.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

(($# == 2)) || die "usage: packaging/fedora/docker-srpm.sh <Fedora release> <package version>"
fedora_release=$1
native_version=$2

(
	cd target/package/sources
	sha256sum -c ./*.sha256
)

image=openergo-fedora-builder
docker build \
	--target builder \
	--build-arg FEDORA_RELEASE="$fedora_release" \
	--build-arg BUILDER_UID="$(id -u)" \
	--tag "$image" \
	packaging/fedora

docker run --rm --network none \
	--volume "$PWD:/repo" --workdir /repo \
	"$image" ./packaging/fedora/build-srpm.sh "$native_version"
