# Fedora build images, one set per Fedora release. Both need the network to build,
# so that the containers started from them can run without it.
ARG FEDORA_RELEASE

# Creates the SRPM. docker-srpm.sh mounts the repository into it.
FROM fedora:${FEDORA_RELEASE} AS builder
# Match the host user, who owns the mounted repository.
ARG BUILDER_UID
RUN dnf -y install \
        dnf5-plugins \
        rpm-build \
        rust-packaging \
        shadow-utils \
        systemd-rpm-macros \
    && useradd --create-home --uid "${BUILDER_UID}" builder
USER builder

# Compiles the SRPM, which must be in the build context. docker-rebuild.sh runs it.
FROM builder AS rebuild
USER root
COPY *.src.rpm /tmp/
RUN dnf -y builddep /tmp/*.src.rpm
USER builder
