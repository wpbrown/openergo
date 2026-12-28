#!/usr/bin/env bash
# Render the AUR recipe, PKGBUILD and .SRCINFO, for one source archive.
#
# Runs on Arch as a normal user, usually through docker-run.sh. Expects the archive's
# .sha256 file beside it. Writes both files to the output directory, which must be
# target/package/aur when run through docker-run.sh.
# The tag is the GitHub release that will host the archive. It defaults to vX.Y.Z.
set -Eeuo pipefail

# shellcheck source=packaging/lib.sh
source "$(dirname -- "$0")/../lib.sh"

(($# == 3 || $# == 4)) ||
	die "usage: packaging/arch/render-recipe.sh <source.tar.gz> <pkgrel> <output directory> [tag]"
archive=$(realpath -e -- "$1")
pkgrel=$2
out=$(realpath -m -- "$3")
template=$(realpath -e -- "$(dirname -- "$0")/PKGBUILD.in")

[[ $pkgrel =~ ^[1-9][0-9]*$ ]] || die "pkgrel must be a positive integer"
archive_name=${archive##*/}
[[ $archive_name =~ ^openergo-([0-9]+\.[0-9]+\.[0-9]+)\.tar\.gz$ ]] ||
	die "expected openergo-<version>.tar.gz"
version=${BASH_REMATCH[1]}

# Arch versions cannot contain "-". Tag v0.4.0-rc.2 becomes 0.4.0rc2, which pacman
# sorts before 0.4.0.
tag=${4:-v$version}
if [[ $tag == "v$version" ]]; then
	arch_version=$version
elif [[ $tag =~ ^"v$version"-rc\.([1-9][0-9]*)$ ]]; then
	arch_version=${version}rc${BASH_REMATCH[1]}
else
	die "tag $tag does not match source version $version"
fi

# Pin the digest of this exact archive. It has no public URL yet.
read -r digest checked_name <"$archive.sha256"
[[ $checked_name == "$archive_name" ]] || die "checksum file is for $checked_name, not $archive_name"
[[ $digest =~ ^[0-9a-f]{64}$ ]] || die "invalid SHA-256 in $archive_name.sha256"

mkdir -p -- "$out"
tmp=$(mktemp -d "$out/build.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

# .github/release/release_lib/candidate.py renders the same template to check this.
sed \
	-e "s/@TAG@/$tag/g" \
	-e "s/@UPSTREAM@/$version/g" \
	-e "s/@VERSION@/$arch_version/g" \
	-e "s/@PKGREL@/$pkgrel/g" \
	-e "s/@SHA256@/$digest/g" \
	"$template" >"$tmp/PKGBUILD"

# makepkg uses a source file beside the recipe instead of downloading it, and still
# checks its digest.
cd "$tmp"
ln -s "$archive" "$archive_name"
makepkg --verifysource
makepkg --printsrcinfo >.SRCINFO
mv PKGBUILD .SRCINFO "$out/"
