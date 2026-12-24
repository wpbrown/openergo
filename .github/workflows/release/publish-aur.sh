#!/usr/bin/env bash
# Runs only after publish.sh --verify-published in the protected aur job.
set -Eeuo pipefail

source .github/workflows/release/common.sh
check_release_inputs

: "${AUR_MAINTAINER:?configure the AUR account}"
: "${AUR_GIT_NAME:?configure the commit author}"
: "${AUR_GIT_EMAIL:?configure the commit email}"
: "${AUR_KNOWN_HOSTS:?pin the verified aur.archlinux.org host key}"
: "${AUR_SSH_KEY:?configure a dedicated AUR SSH key}"

# Never create a new package or take over an orphaned one automatically.
curl --fail --silent --show-error 'https://aur.archlinux.org/rpc/v5/info/openergo' |
	jq -e --arg owner "$AUR_MAINTAINER" '
		.resultcount == 1 and .results[0].PackageBase == "openergo" and
		.results[0].Maintainer == $owner
	' >/dev/null || die "could not confirm AUR ownership of openergo"

# Keep the key and pinned host entry private to this job.
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
umask 077

printf '%s\n' "$AUR_SSH_KEY" >"$tmp/key"
unset AUR_SSH_KEY
printf '%s\n' "$AUR_KNOWN_HOSTS" >"$tmp/known_hosts"
export GIT_SSH_COMMAND="ssh -i $tmp/key -o IdentitiesOnly=yes -o BatchMode=yes \
	-o StrictHostKeyChecking=yes -o UserKnownHostsFile=$tmp/known_hosts"

git clone --branch master --single-branch ssh://aur@aur.archlinux.org/openergo.git "$tmp/aur"
cd "$tmp/aur"

current_version=$(awk '$1 == "pkgver" {print $3}' .SRCINFO)
current_revision=$(awk '$1 == "pkgrel" {print $3}' .SRCINFO)

# This package uses numeric X.Y.Z releases, integer revisions and no epoch.
# Stop for manual review if that convention changes.
[[ $current_version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $current_revision =~ ^[1-9][0-9]*$ ]] ||
	die "unexpected version in the AUR checkout"
if grep -q '^[[:space:]]*epoch =' .SRCINFO; then
	die "review the existing AUR epoch before updating"
fi

install -m 0644 "$GITHUB_WORKSPACE"/candidate/aur/{PKGBUILD,.SRCINFO} .
git add -- PKGBUILD .SRCINFO
if git diff --cached --quiet; then
	echo "The tested recipe is already on the AUR."
	exit 0
fi

current="$current_version-$current_revision"
next="${GITHUB_REF_NAME#v}-$PKGREL"
[[ $current != "$next" ]] || die "a different recipe already exists for $next"
printf '%s\n' "$current" "$next" | sort --version-sort --check=quiet ||
	die "refusing to downgrade $current to $next"

# A concurrent maintainer update must cause a normal push rejection.
git -c user.name="$AUR_GIT_NAME" -c user.email="$AUR_GIT_EMAIL" commit -m "Update openergo to $next"
git push origin HEAD:master
