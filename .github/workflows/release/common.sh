# shellcheck shell=bash

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

check_release_inputs() {
	version=$(sed -n 's/^version = "\([^"]*\)"/\1/p' Cargo.toml)
	[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "invalid workspace version"
	tag="v$version"
	export DEB_VERSION_SUFFIX=
	if [[ $GITHUB_REF == refs/heads/release-preview ]]; then
		local id=${RUN:-$GITHUB_RUN_ID}
		[[ $id =~ ^[0-9]+$ ]] || die "invalid candidate ID"
		tag+="-preview.$id"
		DEB_VERSION_SUFFIX="~preview.$id"
	elif [[ $GITHUB_REF != "refs/tags/$tag" ]]; then
		die "select release-preview or the workspace tag $tag"
	fi
	[[ $REVISION =~ ^[1-9][0-9]*$ ]] || die "expected a positive Debian revision"
	[[ $PKGREL =~ ^[1-9][0-9]*$ ]] || die "expected a positive Arch pkgrel"
}
