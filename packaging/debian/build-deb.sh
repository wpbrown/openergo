#!/usr/bin/env bash
set -Eeuo pipefail

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

((EUID != 0)) || die "Debian packages must be built as an unprivileged user"
[[ $# == 1 && $1 =~ ^[1-9][0-9]*$ ]] || die "usage: packaging/debian/build-deb.sh <positive revision>"
revision=$1

# Build once against the oldest supported Ubuntu runtime.
cd -- "$(dirname -- "$0")/../.."
# shellcheck disable=SC1091
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(dpkg --print-architecture) == amd64 ]] ||
	die "build the shared amd64 package on Ubuntu 24.04"

export RUSTUP_TOOLCHAIN=1.100.1
[[ $(rustc --version) == "rustc $RUSTUP_TOOLCHAIN "* ]] ||
	die "install Rust with rustup toolchain install $RUSTUP_TOOLCHAIN --profile minimal"

make build

pkgid=$(cargo pkgid --locked -p openergo-server)
version=${pkgid##*@}
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "unexpected workspace version: $version"

[[ -z ${DEB_VERSION_SUFFIX:-} || $DEB_VERSION_SUFFIX =~ ^~rc[1-9][0-9]*$ ]] || die "invalid RC suffix"
version+=${DEB_VERSION_SUFFIX:-}

# dpkg-buildpackage writes its outputs into the parent of the source tree.
out=$(realpath -m -- "${CARGO_TARGET_DIR:-target}/package")
mkdir -p "$out"
build=$(mktemp -d "$out/build.XXXXXXXX")
trap 'rm -rf -- "$build"' EXIT

# Isolate debhelper from the project Makefile and stage only the payload.
source_dir="$build/openergo-$version"
mkdir "$source_dir"
cp -a packaging/debian/debian "$source_dir/"
make stage PREFIX=/usr DESTDIR="$source_dir/root"
install -m 0644 docs/debian-install.md "$source_dir/root/usr/share/doc/openergo/"

cat >"$source_dir/debian/changelog" <<CHANGELOG
openergo ($version-$revision) unstable; urgency=medium

  * Package upstream version $version (revision $revision).

 -- Will Brown <opensource@rebeagle.com>  $(LC_ALL=C date -R)
CHANGELOG

(
	cd "$source_dir"
	dpkg-buildpackage -b -us -uc
)

# Inspect both outputs, but release only the main package.
deb="openergo_${version}-${revision}_amd64.deb"
./packaging/debian/check-deb.sh "$build/$deb"

cd "$build"
debug="openergo-dbgsym_${version}-${revision}_amd64.ddeb"
if [[ -f $debug ]]; then
	dpkg-deb -I "$debug"
	dpkg-deb -c "$debug"
fi

lintian --fail-on error "$deb"

sha256sum "$deb" >"$deb.sha256"
mv -- "$deb" "$deb.sha256" "$out/"
printf '%s\n' "$out/$deb"
