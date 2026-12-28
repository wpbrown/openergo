#!/usr/bin/env bash
set -Eeuo pipefail
# Install dependencies while online, then start a separate offline container.
release=$1
cd target/package/sources
sha256sum -c ./*.sha256
docker build -t rpm-builder - <<DOCKER
FROM fedora:$release
RUN dnf -y install rpm-build dnf5-plugins rust-packaging systemd-rpm-macros shadow-utils && useradd -m -u $(id -u) builder
DOCKER
if [[ $2 == source ]]; then
	docker run --rm --network none -v "$GITHUB_WORKSPACE:/repo" -w /repo \
		--user builder rpm-builder ./packaging/fedora/build-srpm.sh "$PACKAGE"
else
	docker build -t rpm-test -f - . <<'DOCKER'
FROM rpm-builder
COPY *.src.rpm /tmp/
RUN dnf -y builddep /tmp/*.src.rpm
USER builder
DOCKER
	docker run --rm --network none -e PACKAGE -e release="$release" rpm-test bash -euc '
		rpmbuild --rebuild /tmp/*.src.rpm
		rpmfile="$HOME/rpmbuild/RPMS/x86_64/openergo-$PACKAGE-1.fc$release.x86_64.rpm"
		rpm -qpl "$rpmfile"
		rpm -qp --requires "$rpmfile"
		rpm -qp --scripts "$rpmfile"
		rpm -qp --qf "[%{FILENAMES} %{FILEFLAGS:fflags}\\n]" "$rpmfile"
		sha256sum "$rpmfile"
	'
fi
