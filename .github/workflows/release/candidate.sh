#!/usr/bin/env bash
set -Eeuo pipefail

source .github/workflows/release/common.sh
check_release_inputs

if [[ $GITHUB_REF_TYPE == branch ]]; then
	# The exporter requires a matching local tag. Never push this build-only ref.
	git tag "$tag" "$GITHUB_SHA"
fi
./scripts/prepare-sources.sh "$tag"

# The second revision exercises upgrades and stays out of the public release.
./scripts/build-deb.sh "$REVISION"
./scripts/build-deb.sh "$((REVISION + 1))"
(
	cd target/package
	sha256sum -c ./*.deb.sha256
)

# Let makepkg verify the local archive without network access. Only the
# generated recipe directory needs to be writable inside the container.
mkdir -p target/package/aur
docker run --rm --network none \
	--user "$(id -u):$(id -g)" --env HOME=/tmp \
	--volume "$PWD:/repo:ro" --workdir /repo \
	--volume "$PWD/target/package/aur:/out" \
	archlinux:base .github/workflows/release/prepare-aur.sh \
	"target/package/sources/openergo-$version.tar.gz" "$PKGREL" /out "$tag"
