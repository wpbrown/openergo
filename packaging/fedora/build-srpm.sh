#!/usr/bin/env bash
# Create the SRPM from the exported archives.
#
# Runs on Fedora as a normal user, usually in the container from docker-srpm.sh.
# Expects the archives from prepare-sources.sh in target/package/sources/. Writes
# the SRPM and its .sha256 file beside them, and prints the SRPM's path.
set -Eeuo pipefail

cd -- "$(dirname -- "$0")/../.."
source packaging/lib.sh

((EUID != 0)) || die "build the SRPM as an unprivileged user"
(($# <= 1)) || die "usage: packaging/fedora/build-srpm.sh [package version]"
version=$(workspace_version)
native_version=${1:-$version}
check_native_version "$native_version" "$version"

cd target/package/sources
name=openergo-$version
sha256sum -c "$name.tar.gz.sha256" "$name-vendor.tar.zst.sha256"

tmp=$(mktemp -d "$PWD/srpm.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT

# Take the spec from the archive, so the SRPM matches the exported commit even if
# the checkout has changed since.
spec=$tmp/openergo.spec
tar -xOf "$name.tar.gz" "$name/packaging/fedora/openergo.spec" |
	sed -e "s/@UPSTREAM@/$version/g" -e "s/@VERSION@/$native_version/g" >"$spec"
spec_version=$(rpmspec -q --srpm --qf '%{version}' "$spec")
[[ $spec_version == "$native_version" ]] ||
	die "spec version $spec_version differs from $native_version"

# RPM records the build time and host. Use midnight UTC on the latest changelog
# date and a fixed host, so that independent builds produce the same SRPM.
changelog_time=$(rpmspec -q --srpm --qf '%{changelogtime}' "$spec")
[[ $changelog_time =~ ^[0-9]+$ ]] || die "missing RPM changelog date"
seconds_per_day=86400
export SOURCE_DATE_EPOCH=$((changelog_time / seconds_per_day * seconds_per_day))

rpmbuild -bs \
	--define "_sourcedir ." \
	--define "_srcrpmdir $tmp" \
	--define 'use_source_date_epoch_as_buildtime 1' \
	--define '_buildhost localhost' \
	"$spec"

# Ask RPM for the file name, because it includes the builder's dist tag (.fc44).
srpm=$(rpmspec -q --srpm --qf '%{name}-%{version}-%{release}.src.rpm' "$spec")
mv -- "$tmp/$srpm" .
sha256sum "$srpm" >"$srpm.sha256"
printf '%s\n' "$PWD/$srpm"
