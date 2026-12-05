# shellcheck shell=bash
# Arch Linux, a rolling release.

# distro_arch_init: describes the system to the pacman backend.
distro_arch_init() {
  _MC_BACKEND=pacman
  # The official source publishes all the time, so a mirror lags behind by its
  # distance to it.
  _MC_PROBE_CONTINUOUS=yes
}

# distro_arch_official_host HOST: succeeds for hosts run by the project.
distro_arch_official_host() {
  [[ $1 == archlinux.org || $1 == *.archlinux.org || $1 == pkgbuild.com || $1 == *.pkgbuild.com ]]
}
