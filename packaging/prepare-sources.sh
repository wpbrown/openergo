#!/usr/bin/env bash
# Export the archives that the distro packages are built from:
#   openergo-X.Y.Z.tar.gz          the committed source tree, for every package
#   openergo-X.Y.Z-vendor.tar.zst  its locked Cargo dependencies, for the offline DEB
#                                  and Fedora builds. The Arch recipe downloads them.
#
# Runs in a Git checkout with cargo, GNU tar, gzip and zstd. Downloads crates.
# Writes the archives and their .sha256 files to target/package/sources/.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/.."
source packaging/lib.sh

(($# == 1)) || die "usage: packaging/prepare-sources.sh <commit or tag>"
version=$(workspace_version)

# The version above comes from the working tree, so it must be the exported commit.
commit=$(git rev-parse --verify --end-of-options "$1^{commit}")
[[ $commit == "$(git rev-parse HEAD)" ]] || die "check out $commit before exporting"

out=$PWD/target/package/sources
mkdir -p "$out"
tmp=$(mktemp -d "$out/export.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

# gzip -n omits the timestamp so that repeated exports are identical.
name=openergo-$version
source_archive=$name.tar.gz
vendor_archive=$name-vendor.tar.zst
git archive --prefix="$name/" "$commit" | gzip -n >"$tmp/$source_archive"

# Vendor from the exported lockfile, not the checkout. The package builds unpack
# this archive over the source tree and append extra-config.toml, which points
# Cargo at vendor/, to .cargo/config.toml.
cd "$tmp"
tar -xzf "$source_archive"
(
	cd "$name"
	cargo vendor --locked vendor >extra-config.toml

	# Fixed order, times and owners keep this archive reproducible too.
	tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
		-cf - vendor extra-config.toml |
		zstd -3 -o "../$vendor_archive"
)

for file in "$source_archive" "$vendor_archive"; do
	sha256sum "$file" >"$file.sha256"
	mv -- "$file" "$file.sha256" "$out/"
done
printf '%s\n' "$out"
