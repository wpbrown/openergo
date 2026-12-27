#!/usr/bin/env bash
set -Eeuo pipefail
if ((EUID == 0)); then
	pacman -Syu --needed --noconfirm base-devel rust alsa-lib systemd namcap git
	useradd -m builder
	chown builder target/package
	exec runuser -u builder -- bash "$0"
fi

archive="target/package/sources/openergo-$BASE.tar.gz"
.github/workflows/release/prepare-aur.sh "$archive" "$PKGREL" target/package/aur "$TAG"
cd target/package/aur
ln -s "../sources/openergo-$BASE.tar.gz" .
makepkg -C
makepkg --printsrcinfo | diff - .SRCINFO
pkg="openergo-$ARCH_VERSION-$PKGREL-x86_64.pkg.tar.zst"
pacman -Qip "$pkg"
pacman -Qlp "$pkg"
bsdtar -tf "$pkg" >files
for bin in openergo openergo-client openergo-server; do
	grep -Fx "usr/bin/$bin" files
done
namcap PKGBUILD "$pkg" || echo "See namcap diagnostics above"

# Only the read-only builder runs pacman's version comparison.
if [[ $AUR == true && $LIVE == true ]]; then
	git clone --depth 1 --branch master https://aur.archlinux.org/openergo.git current
	git -C current rev-parse HEAD >aur-head
	current=$(awk '$1=="pkgver"{v=$3} $1=="pkgrel"{r=$3} $1=="epoch"{exit 1}
		END{print v "-" r}' current/.SRCINFO)
	[[ $current =~ ^[0-9]+\.[0-9]+\.[0-9]+-[1-9][0-9]*$ ]]
	if ! (cmp PKGBUILD current/PKGBUILD && cmp .SRCINFO current/.SRCINFO); then
		[[ $(vercmp "$ARCH_VERSION-$PKGREL" "$current") == 1 ]]
	fi
else
	echo disabled >aur-head
fi
