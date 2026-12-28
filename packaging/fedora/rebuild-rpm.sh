#!/usr/bin/env bash
# Compile the SRPM and print the RPM's contents, dependencies and scriptlets.
#
# docker-rebuild.sh runs this in the "rebuild" image, as an unprivileged user with no
# network. Only this file is mounted, so it cannot use packaging/lib.sh.
set -Eeuo pipefail

fedora_release=${1:?usage: rebuild-rpm.sh <Fedora release> <package version>}
native_version=${2:?usage: rebuild-rpm.sh <Fedora release> <package version>}

# This also runs the spec's %check section, which starts each program once.
rpmbuild --rebuild /tmp/*.src.rpm

# The exact name confirms the version and the release's dist tag.
rpm=$HOME/rpmbuild/RPMS/x86_64/openergo-$native_version-1.fc$fedora_release.x86_64.rpm
rpm -qpl "$rpm"
rpm -qp --requires "$rpm"
rpm -qp --scripts "$rpm"
rpm -qp --qf '[%{FILENAMES} %{FILEFLAGS:fflags}\n]' "$rpm"
sha256sum "$rpm"
