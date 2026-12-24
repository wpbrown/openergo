#!/usr/bin/env bash
# Export the exact release tag and the matching locked Cargo dependencies.
set -Eeuo pipefail

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

cd -- "$(dirname -- "$0")/.."
version=$(sed -n 's/^version = "\([^"]*\)"/\1/p' Cargo.toml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected workspace version: $version"
[[ $# == 1 && ${1%-preview.*} == "v$version" ]] || die "expected workspace version v$version"
[[ $1 == "v$version" || $1 =~ -preview\.[0-9]+$ ]] || die "invalid preview tag"

ref="refs/tags/$1"
[[ $(git rev-parse --verify "$ref^{commit}") == "$(git rev-parse HEAD)" ]] ||
	die "check out $ref before exporting"

out="$PWD/target/package/sources"
mkdir -p "$out"
tmp=$(mktemp -d "$out/export.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

# Source0 is shared by Arch and Fedora. Omit the gzip timestamp.
name=openergo-$version
git archive --prefix="$name/" "$ref" | gzip -n >"$tmp/$name.tar.gz"

# Vendor from the exported lockfile. Fedora unpacks this second archive
# beside Cargo.toml and appends the generated config to the project's own.
cd "$tmp"
tar -xzf "$name.tar.gz"
(
	cd "$name"
	cargo vendor --locked vendor >extra-config.toml

	tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
		-cf - vendor extra-config.toml | zstd -3 -o "../$name-vendor.tar.zst"
)

for file in "$name.tar.gz" "$name-vendor.tar.zst"; do
	sha256sum "$file" >"$file.sha256"
	mv -- "$file" "$file.sha256" "$out/"
done
printf '%s\n' "$out"
