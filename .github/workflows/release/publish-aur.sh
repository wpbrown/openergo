#!/usr/bin/env bash
set -Eeuo pipefail
: "${AUR_MAINTAINER:?}" "${AUR_GIT_NAME:?}" "${AUR_GIT_EMAIL:?}" "${AUR_SSH_KEY:?}"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
umask 077
printf '%s\n' "$AUR_SSH_KEY" >"$tmp/key"
unset AUR_SSH_KEY

# https://archlinux.org/news/aur-migration-new-ssh-hostkeys/
ssh-keyscan -t ed25519 aur.archlinux.org | sort -u >"$tmp/hosts"
[[ $(ssh-keygen -lf "$tmp/hosts" | awk '{print $2}') == SHA256:RFzBCUItH9LZS0cKB5UE6ceAYhBD5C8GeOBip8Z11+4 ]]
export GIT_SSH_COMMAND="ssh -F /dev/null -i $tmp/key -o IdentitiesOnly=yes -o BatchMode=yes \
	-o StrictHostKeyChecking=yes -o GlobalKnownHostsFile=/dev/null -o UserKnownHostsFile=$tmp/hosts"

url=ssh://aur@aur.archlinux.org/openergo.git
git clone --branch master --single-branch "$url" "$tmp/aur"
cd "$tmp/aur"
curl -fsS https://aur.archlinux.org/rpc/v5/info/openergo |
	jq -e --arg owner "$AUR_MAINTAINER" '
		.resultcount == 1 and .results[0].PackageBase == "openergo" and
		.results[0].Maintainer == $owner' >/dev/null

files="$GITHUB_WORKSPACE/candidate"
[[ -f PKGBUILD && ! -L PKGBUILD && -f .SRCINFO && ! -L .SRCINFO ]]
if ! (cmp "$files/PKGBUILD" PKGBUILD && cmp "$files/.SRCINFO" .SRCINFO); then
	[[ $(git rev-parse HEAD) == "$(<"$files/aur-head")" ]]
	install -m 0644 "$files"/{PKGBUILD,.SRCINFO} .
	git add -- PKGBUILD .SRCINFO
	next=$(jq -r '.arch + "-" + .pkgrel' "$files/manifest.json")
	git -c user.name="$AUR_GIT_NAME" -c user.email="$AUR_GIT_EMAIL" commit -m "Update openergo to $next"
	[[ $(git ls-remote --exit-code origin refs/heads/master | cut -f1) == "$(<"$files/aur-head")" ]]
	git push origin HEAD:master
fi
[[ $(git ls-remote --exit-code origin refs/heads/master | cut -f1) == "$(git rev-parse HEAD)" ]]
echo "Verified https://aur.archlinux.org/packages/openergo at $(git rev-parse HEAD)" >>"$GITHUB_STEP_SUMMARY"
