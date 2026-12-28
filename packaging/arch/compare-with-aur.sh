#!/usr/bin/env bash
# Check that the rendered recipe is a valid update of the one published on the AUR,
# and record which AUR commit that was checked against.
#
# Runs on Arch as a normal user, usually through docker-run.sh. Only reads the public
# AUR repository. Expects the recipe from render-recipe.sh in target/package/aur/ and
# writes aur-head there. This check is here, not in the publisher, because it needs
# pacman's vercmp. The publisher refuses to push if the AUR no longer matches aur-head.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

(($# == 3)) ||
	die "usage: packaging/arch/compare-with-aur.sh <rc|stable> <package version> <pkgrel>"
channel=$1
candidate=$2-$3
cd target/package/aur

# Release candidates never go to the AUR.
if [[ $channel != stable ]]; then
	echo disabled >aur-head
	exit
fi

git clone --depth 1 --branch master https://aur.archlinux.org/openergo.git current
git -C current rev-parse HEAD >aur-head

# An epoch outranks the version number, and our recipe has none.
if grep -Eq '^\s*epoch\b' current/.SRCINFO; then
	die "the published recipe has an epoch"
fi
published=$(awk '
	$1 == "pkgver" { version = $3 }
	$1 == "pkgrel" { release = $3 }
	END { print version "-" release }
' current/.SRCINFO)
[[ $published =~ ^[0-9]+\.[0-9]+\.[0-9]+-[1-9][0-9]*$ ]] ||
	die "unexpected version in the published recipe: $published"

if cmp PKGBUILD current/PKGBUILD && cmp .SRCINFO current/.SRCINFO; then
	echo "The AUR already has this recipe"
	exit
fi

# A changed recipe must have a higher version, or users would not get the update.
[[ $(vercmp "$candidate" "$published") == 1 ]] ||
	die "$candidate is not newer than the published $published"
