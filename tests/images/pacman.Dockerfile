# The syscall filter of pacman does not work in emulated containers, so it is
# switched off in the image.
ARG BASE=archlinux:latest
FROM ${BASE}

RUN sed -i '/^DisableSandboxFilesystem/a DisableSandboxSyscalls' /etc/pacman.conf
