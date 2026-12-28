#!/usr/bin/env bash
# Run on Fedora with the output of prepare-sources.sh.
set -Eeuo pipefail

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

((EUID != 0)) || die "build the SRPM as an unprivileged user"
cd -- "$(dirname -- "$0")/../.."

version=$(sed -n 's/^version = "\([^"]*\)"/\1/p' Cargo.toml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected workspace version: $version"
name=openergo-$version

cd target/package/sources
sha256sum -c "$name.tar.gz.sha256" "$name-vendor.tar.zst.sha256"

# Use the spec from the archive, even if the checkout has changed.
tmp=$(mktemp -d "$PWD/srpm.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

spec="$tmp/openergo.spec"
package=${1:-$version}
[[ ${package%~rc*} == "$version" && ($package == "$version" || $package =~ ~rc[1-9][0-9]*$) ]] ||
	die "invalid RPM version"
tar -xOf "$name.tar.gz" "$name/packaging/fedora/openergo.spec" |
	sed -e "s/@UPSTREAM@/$version/g" -e "s/@VERSION@/$package/g" >"$spec"
spec_version=$(rpmspec -q --srpm --qf '%{version}' "$spec")
[[ $spec_version == "$package" ]] || die "spec version $spec_version differs from $package"

# RPM records the build time and host. Use midnight UTC on the latest
# changelog date and a fixed host so independent builds have the same header.
changelog_time=$(rpmspec -q --srpm --qf '%{changelogtime}' "$spec")
[[ $changelog_time =~ ^[0-9]+$ ]] || die "missing RPM changelog date"
export SOURCE_DATE_EPOCH=$((changelog_time / 86400 * 86400))

rpmbuild -bs \
	--define "_sourcedir ." \
	--define "_srcrpmdir $tmp" \
	--define 'use_source_date_epoch_as_buildtime 1' \
	--define '_buildhost localhost' \
	"$spec"

# Ask RPM for the full release suffix, including the builder's distro tag.
srpm=$(rpmspec -q --srpm --qf '%{name}-%{version}-%{release}.src.rpm' "$spec")
mv -- "$tmp/$srpm" .
sha256sum "$srpm" >"$srpm.sha256"
printf '%s\n' "$PWD/$srpm"
