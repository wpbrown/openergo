#!/usr/bin/env bash
set -Eeuo pipefail

source .github/workflows/release/common.sh
check_release_inputs

[[ $# == 0 || ($# == 1 && $1 == --verify-published) ]] || die "unexpected publication option"
[[ $RUN =~ ^[0-9]+$ ]] || die "supply a successful candidate run ID"
[[ $EXPECTED =~ ^[0-9a-f]{64}$ ]] || die "supply the tested Debian SHA-256"

# A successful run of another workflow or commit cannot authorize this release.
gh api "repos/$GH_REPO/actions/runs/$RUN" |
	jq -e --arg sha "$GITHUB_SHA" --arg ref "$GITHUB_REF_NAME" '
		.head_branch == $ref and .actor.id == 5326080 and
		.triggering_actor.id == 5326080 and .head_sha == $sha and .conclusion == "success" and
		.event == "workflow_dispatch" and .path == ".github/workflows/release.yml"
	' >/dev/null || die "run $RUN is not a successful release candidate for $GITHUB_SHA"

mkdir candidate
cd candidate
gh run download "$RUN" --name "linux-$GITHUB_REF_NAME-$REVISION-arch$PKGREL"

deb="openergo_${version}${DEB_VERSION_SUFFIX}-${REVISION}_amd64.deb"
source_file="openergo-$version.tar.gz"
vendor="openergo-$version-vendor.tar.zst"

printf '%s  %s\n' "$EXPECTED" "$deb" | sha256sum -c -
sha256sum -c "$deb.sha256"
(
	cd sources
	sha256sum -c "$source_file.sha256" "$vendor.sha256"
)

# Inspect the generated files as data. Never source a candidate PKGBUILD
# in a job that can publish releases.
digest=$(sha256sum "sources/$source_file" | cut -d' ' -f1)
grep -Fxq "pkgver=$version" aur/PKGBUILD || die "wrong Arch version"
grep -Fxq "pkgrel=$PKGREL" aur/PKGBUILD || die "wrong Arch revision"
grep -Fxq "sha256sums=('$digest')" aur/PKGBUILD || die "wrong Arch source checksum"

metadata=(
	"pkgver = $version"
	"pkgrel = $PKGREL"
	"source = https://github.com/$GH_REPO/releases/download/$tag/$source_file"
	"sha256sums = $digest"
)
for field in "${metadata[@]}"; do
	grep -Fxq $'\t'"$field" aur/.SRCINFO || die "missing .SRCINFO field: $field"
done

if [[ ${1:-} == --verify-published ]]; then
	# Compare the actual release asset before the AUR job receives its SSH key.
	gh release download "$GITHUB_REF_NAME" --pattern "$source_file" --dir published
	cmp "sources/$source_file" "published/$source_file"
	exit 0
fi

flags=(--verify-tag --generate-notes)
if [[ $GITHUB_REF_TYPE == branch ]]; then
	flags=(--prerelease --latest=false --target "$GITHUB_SHA" --notes "Preview of $GITHUB_SHA for package testing.")
else
	[[ $(gh api "repos/$GH_REPO/commits/$tag" --jq .sha) == "$GITHUB_SHA" ]] || die "tag moved"
fi
gh release create "$tag" "${flags[@]}" \
	"$deb" "$deb.sha256" \
	"sources/$source_file"{,.sha256} \
	"sources/$vendor"{,.sha256}
