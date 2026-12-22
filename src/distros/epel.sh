# shellcheck shell=bash
# EPEL, the packages that the Fedora project builds for Enterprise Linux, which
# Rocky Linux, AlmaLinux, and CentOS Stream share: where each of its
# repositories lives, by id. A system has them only when epel-release installed
# them, so none is ever added.

_MC_EPEL_OFFICIAL_URL=https://dl.fedoraproject.org/pub/epel

# distro_epel_init: tells the dnf backend which repositories of EPEL --reset
# enables, when the system has them.
distro_epel_init() {
  _MC_DNF_OPTIONAL_DEFAULTS='epel epel-next'
}

# distro_epel_official_host HOST: succeeds for hosts run by the Fedora project.
distro_epel_official_host() {
  [[ $1 == fedoraproject.org || $1 == *.fedoraproject.org ]]
}

# distro_epel_directory ID FILE DIRECTORY QUERY DEBUG_QUERY SOURCE_QUERY
# [SOURCE_ARCH]: prints the table lines of the binary, debug, and source
# repositories that mirror one directory. A query names a repository to the
# official metalink.
distro_epel_directory() {
  local list='metalink=https://mirrors.fedoraproject.org/metalink?repo='
  local key=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-EPEL-${_MC_OS_VERSION%%.*}

  printf '%s %s %s %s %s\n' \
    "$1" "$2" "$3/\$basearch/" "$list$4&arch=\$basearch" "$key" \
    "$1-debuginfo" "$2" "$3/\$basearch/debug/" "$list$5&arch=\$basearch" "$key" \
    "$1-source" "$2" "$3/source/tree/" "$list$6&arch=${7:-\$basearch}" "$key"
}

# Prints "ID FILE PATH OFFICIAL KEY" for every repository of EPEL for the
# release.
distro_epel_repos() {
  local major=${_MC_OS_VERSION%%.*} release=\$releasever

  if ((major >= 10)); then
    # Since EPEL 10, CentOS Stream has a branch of its own, "10s" beside "10",
    # which the files of the vendor tell apart by the stream variable.
    release+=\$'{stream:+s}'
    distro_epel_directory epel epel.repo "$release/Everything" \
      "epel-$release" "epel-debug-$release" "epel-source-$release" source
    distro_epel_directory epel-testing epel-testing.repo "testing/$release/Everything" \
      "epel-testing-$release" "epel-testing-debug-$release" "epel-testing-source-$release" source
    return 0
  fi

  distro_epel_directory epel epel.repo "$release/Everything" \
    "epel-$major" "epel-debug-$major" "epel-source-$major"
  distro_epel_directory epel-testing epel-testing.repo "testing/$release/Everything" \
    "testing-epel$major" "testing-debug-epel$major" "testing-source-epel$major"

  if ((major == 8)); then
    distro_epel_directory epel-modular epel-modular.repo "$release/Modular" \
      epel-modular-8 epel-modular-debug-8 epel-modular-source-8
    distro_epel_directory epel-testing-modular epel-testing-modular.repo "testing/$release/Modular" \
      testing-modular-epel8 testing-modular-debug-epel8 testing-modular-source-epel8
  else
    # Only CentOS Stream 9 installs these.
    distro_epel_directory epel-next epel-next.repo "next/$release/Everything" \
      epel-next-9 epel-next-debug-9 epel-next-source-9
    distro_epel_directory epel-next-testing epel-next-testing.repo "testing/next/$release/Everything" \
      epel-testing-next-9 epel-testing-next-debug-9 epel-testing-next-source-9
  fi
}
