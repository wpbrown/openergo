#!/usr/bin/env bash
# Build the rendered recipe with makepkg and inspect the package. Users build their
# own from the AUR, so this package only proves that the recipe works.
#
# Runs on Arch as a normal user, usually through docker-run.sh. Downloads crates.
# Expects the source archive in target/package/sources/ and the recipe from
# render-recipe.sh in target/package/aur/. Writes nothing there. The package is
# inspected in the log and then discarded.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

(($# == 1)) || die "usage: packaging/arch/build-package.sh <package version>"
arch_version=$1
version=$(workspace_version)

# Build in a copy, because the build runs code from third-party crates. docker-run.sh
# also mounts the recipe read-only here.
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp target/package/aur/{PKGBUILD,.SRCINFO} "$tmp/"

# The recipe's download URL does not exist until the release is published. makepkg
# uses a source file beside the recipe instead.
ln -s "$PWD/target/package/sources/openergo-$version.tar.gz" "$tmp/"
cd "$tmp"

# The AUR reads .SRCINFO, not PKGBUILD, so the two must agree.
makepkg --printsrcinfo | diff - .SRCINFO || die ".SRCINFO does not match PKGBUILD"

makepkg

package=openergo-$arch_version-1-x86_64.pkg.tar.zst
pacman -Qip "$package"
pacman -Qlp "$package"
bsdtar -tf "$package" >files
for program in openergo openergo-client openergo-server; do
	grep -Fx "usr/bin/$program" files || die "package has no usr/bin/$program"
done

# namcap's findings need human judgment, so they do not fail the build.
namcap PKGBUILD "$package" || echo "See namcap diagnostics above"
