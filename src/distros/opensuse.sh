# shellcheck shell=bash
# openSUSE Leap and Tumbleweed: which releases are known, and where the official
# repositories of a new installation live.

# Set by the init functions: the official address of the tree that a mirror
# copies.
_MC_ZYPP_OFFICIAL_URL=''

# distro_opensuse_leap_init: checks that the release is supported and describes it
# to the zypper backend.
distro_opensuse_leap_init() {
  case $_MC_OS_VERSION in
    15.6)
      _MC_EOL=yes
      _MC_ZYPP_OFFICIAL_URL=http://download.opensuse.org
      ;;
    16.0 | 16.1) _MC_ZYPP_OFFICIAL_URL=http://cdn.opensuse.org ;;
    *)
      die "$_MC_EXIT_UNSUPPORTED" "Unsupported openSUSE Leap release: $_MC_OS_PRETTY (supported: 15.6, 16.0, and 16.1)"
      ;;
  esac

  _MC_BACKEND=zypper
}

# distro_opensuse_tumbleweed_init: describes the rolling release to the zypper
# backend.
distro_opensuse_tumbleweed_init() {
  _MC_BACKEND=zypper
  _MC_ZYPP_OFFICIAL_URL=http://download.opensuse.org
  # The official source publishes all the time, so a mirror lags behind by its
  # distance to it.
  _MC_PROBE_CONTINUOUS=yes
  _MC_FRESH_GRACE=no
}

# distro_opensuse_trees HOST KIND: describes the openSUSE tree to the recognition
# of sources. The hosts of the project serve it at their root.
distro_opensuse_trees() {
  _SOURCES_KEYS=opensuse
  _SOURCES_ROOTS=/
}

# distro_opensuse_looks_official HOST PATH: succeeds when a tree root is laid out
# like an openSUSE tree: at the root of a host, or in a directory of that name,
# unlike the build service of the project.
distro_opensuse_looks_official() {
  local directory=${2##*/}
  [[ -z $2 || ${directory,,} == opensuse || ${directory,,} == download.opensuse.org ]]
}

# distro_opensuse_official_host HOST: succeeds for the hosts that serve the
# project as a whole. Its mirrors are in the published list instead.
distro_opensuse_official_host() {
  case $1 in
    download.opensuse.org | cdn.opensuse.org | downloadcontent.opensuse.org | mirrorcache.opensuse.org) return 0 ;;
    *) return 1 ;;
  esac
}

# distro_opensuse_repos PORTS: prints "ALIAS PATH" for every official repository
# that a new installation enables. PORTS is the directory of the architecture,
# which only Tumbleweed uses. The OpenH264 repository is served by Cisco, which
# no mirror may copy.
distro_opensuse_repos() {
  local release=distribution/leap/\$releasever/repo update=update/leap/\$releasever

  case $_MC_OS_VERSION in
    15.*)
      printf '%s %s\n' repo-oss "$release/oss/" repo-non-oss "$release/non-oss/" \
        repo-update "$update/oss/" repo-update-non-oss "$update/non-oss/" \
        repo-sle-update "$update/sle/" repo-backports-update "$update/backports/"
      ;;
    16.*) printf '%s %s\n' repo-oss "$release/oss/\$basearch" ;;
    *)
      printf '%s %s\n' repo-oss "$1tumbleweed/repo/oss/" \
        repo-non-oss "$1tumbleweed/repo/non-oss/" repo-update "$1update/tumbleweed/"
      ;;
  esac
}
