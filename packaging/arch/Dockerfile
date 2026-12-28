# Arch build image. Arch is a rolling release, so upgrade the base image to the
# packages users have today. A cached image goes stale. To rebuild it, run this from the
# repository root:
#   docker build --no-cache --build-arg BUILDER_UID="$(id -u)" \
#       --tag openergo-arch-builder packaging/arch
FROM archlinux:base
RUN pacman -Syu --needed --noconfirm \
        alsa-lib \
        base-devel \
        git \
        namcap \
        rust \
        systemd

# makepkg refuses to run as root. Match the host user, who owns the mounted repository.
ARG BUILDER_UID
RUN useradd --create-home --uid "${BUILDER_UID}" builder
USER builder
