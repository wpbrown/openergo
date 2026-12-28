#!/usr/bin/env bash
# Prove that the SRPM compiles offline on one Fedora release, as COPR will do.
# The resulting RPM is inspected in the log and then discarded.
#
# Runs on the host with Docker. Expects exactly one SRPM, with its .sha256 file, in
# target/package/sources/. Writes nothing there.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

(($# == 2)) || die "usage: packaging/fedora/docker-rebuild.sh <Fedora release> <package version>"
fedora_release=$1
native_version=$2

(
	cd target/package/sources
	sha256sum -c ./*.sha256
)

# The SRPM directory is the build context, so the image gets the SRPM and its build
# dependencies but nothing from the checkout.
image=openergo-fedora-rebuild
docker build \
	--file packaging/fedora/Dockerfile \
	--target rebuild \
	--build-arg FEDORA_RELEASE="$fedora_release" \
	--build-arg BUILDER_UID="$(id -u)" \
	--tag "$image" \
	target/package/sources

docker run --rm --network none \
	--volume "$PWD/packaging/fedora/rebuild-rpm.sh:/rebuild-rpm.sh:ro" \
	"$image" /rebuild-rpm.sh "$fedora_release" "$native_version"
