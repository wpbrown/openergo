#!/usr/bin/env bash
# Run on Arch with the source archive beside its SHA-256 file.
set -Eeuo pipefail

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

[[ $# == 3 || $# == 4 ]] || die "usage: prepare-aur.sh <source.tar.gz> <pkgrel> <output directory> [tag]"
archive=$(realpath -e -- "$1")
pkgrel=$2
out=$(realpath -m -- "$3")
template="$(dirname -- "$0")/../../../packaging/arch/PKGBUILD.in"

[[ $pkgrel =~ ^[1-9][0-9]*$ ]] || die "pkgrel must be a positive integer"
file=${archive##*/}
[[ $file =~ ^openergo-([0-9]+\.[0-9]+\.[0-9]+)\.tar\.gz$ ]] ||
	die "expected openergo-<version>.tar.gz"
version=${BASH_REMATCH[1]}

tag=${4:-v$version}
package=$version
if [[ $tag != "v$version" ]]; then
	[[ ${tag%-rc.*} == "v$version" && $tag =~ -rc\.([1-9][0-9]*)$ ]] || die "invalid source tag"
	package+=rc${BASH_REMATCH[1]}
fi

# Pin the archive produced by this candidate, before it has a public URL.
read -r digest filename <"$archive.sha256"
[[ $filename == "$file" && $digest =~ ^[0-9a-f]{64}$ ]] ||
	die "invalid checksum file for $file"

mkdir -p -- "$out"
tmp=$(mktemp -d "$out/build.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
sed -e "s/@TAG@/$tag/g" \
	-e "s/@UPSTREAM@/$version/g;s/@VERSION@/$package/g" \
	-e "s/@PKGREL@/$pkgrel/g" \
	-e "s/@SHA256@/$digest/g" "$template" >"$tmp/PKGBUILD"

# makepkg finds local sources beside the recipe and checks the pinned digest.
cd "$tmp"
ln -s "$archive" "$file"
makepkg --verifysource
makepkg --printsrcinfo >.SRCINFO
mv PKGBUILD .SRCINFO "$out/"
