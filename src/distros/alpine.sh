# shellcheck shell=bash
# Alpine releases: official repositories and their default sources.

# distro_alpine_init: checks that the release is supported and describes it to the
# apk backend.
distro_alpine_init() {
  local release=${_MC_OS_VERSION%.*}
  [[ $_MC_OS_VERSION == *.*.* ]] || release=$_MC_OS_VERSION

  case $release in
    3.20 | 3.21) _MC_EOL=yes ;;
    3.22 | 3.23 | 3.24) ;;
    *)
      die "$_MC_EXIT_UNSUPPORTED" "Unsupported Alpine release: $_MC_OS_PRETTY (supported: 3.20 to 3.24)"
      ;;
  esac

  _MC_BACKEND=apk
  _MC_APK_BRANCH=v$release
  _MC_APK_OFFICIAL_URL=https://dl-cdn.alpinelinux.org/alpine

  # A mirror writes this each time it synchronizes; the indexes of a release can
  # stay unchanged for days.
  if [[ $_MC_EOL != yes ]]; then
    _MC_FRESH_FILE='last-updated'
    _MC_FRESH_FORMAT=epoch
    _MC_FRESH_GRACE=no
  fi
}

# distro_alpine_trees HOST KIND: describes the Alpine tree to the recognition of
# sources.
distro_alpine_trees() {
  _SOURCES_KEYS=alpine
  _SOURCES_ROOTS=/alpine
}

# distro_alpine_looks_official HOST PATH: succeeds when a tree root is laid out
# like an Alpine tree: at the root of a host, or in a directory of that name.
distro_alpine_looks_official() {
  [[ -z $2 || ${2##*/} =~ ^alpine(-?linux)?$ ]]
}

# distro_alpine_official_host HOST: succeeds for hosts run by the project.
distro_alpine_official_host() {
  [[ $1 == alpinelinux.org || $1 == *.alpinelinux.org ]]
}
