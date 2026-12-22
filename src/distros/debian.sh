# shellcheck shell=bash
# Debian releases: official repositories and their default sources.

# distro_debian_init: checks that the release is supported and describes it to the
# apt backend.
distro_debian_init() {
  local codename
  case $_MC_OS_VERSION in
    10) codename=buster ;;
    11) codename=bullseye ;;
    12) codename=bookworm ;;
    13) codename=trixie ;;
    *)
      die "$_MC_EXIT_UNSUPPORTED" "Unsupported Debian release: $_MC_OS_PRETTY (supported: 10 to 13)"
      ;;
  esac

  [[ $_MC_OS_VERSION != 10 && $_MC_OS_VERSION != 11 ]] || _MC_EOL=yes

  # A mirror writes this each time it synchronizes; a suite can stay unchanged for
  # months. An ended release is told by its release file.
  if [[ $_MC_EOL != yes ]]; then
    _MC_FRESH_FILE=project/trace/master
    _MC_FRESH_FORMAT='date'
    _MC_FRESH_GRACE=no
  fi

  _MC_BACKEND=apt
  _MC_APT_CODENAME=$codename
  _MC_APT_COMPONENTS='main contrib non-free non-free-firmware'

  case $_MC_OS_VERSION in
    10 | 11) _MC_APT_DEFAULT_FILE=/etc/apt/sources.list ;;
    *) _MC_APT_DEFAULT_FILE=/etc/apt/sources.list.d/debian.sources ;;
  esac

  _MC_APT_KEYRINGS='/usr/share/keyrings/debian-archive-keyring.gpg /usr/share/keyrings/debian-archive-keyring.pgp'
  if [[ $_MC_OS_VERSION == 13 ]]; then
    _MC_APT_KEYRING=/usr/share/keyrings/debian-archive-keyring.pgp
  else
    _MC_APT_KEYRING=/usr/share/keyrings/debian-archive-keyring.gpg
  fi
}

# distro_debian_trees HOST KIND: describes the trees of a kind of source (main or
# security) to the recognition of sources.
distro_debian_trees() {
  if [[ $2 == security ]]; then
    _SOURCES_KEYS=debian-security
    _SOURCES_ROOTS=/debian-security

    # The security host serves the tree at its root as well.
    [[ $1 != security.debian.org ]] || _SOURCES_ROOTS+=' /'
  else
    _SOURCES_KEYS=debian
    _SOURCES_ROOTS=/debian
  fi
}

# distro_debian_looks_official HOST PATH KIND: succeeds when a tree root is laid
# out like a Debian archive of a kind, wherever it is.
distro_debian_looks_official() {
  if [[ $3 == security ]]; then
    [[ ${2##*/} == debian-security ]] || [[ $1 == security.debian.org && -z $2 ]]
  else
    [[ ${2##*/} == debian ]]
  fi
}

# distro_debian_official_host HOST: succeeds for hosts run by the project.
distro_debian_official_host() {
  [[ $1 == debian.org || $1 == *.debian.org ]]
}

# distro_debian_tree KIND URL: prints the tree that holds sources of a kind.
distro_debian_tree() {
  if [[ $1 == security ]]; then
    printf debian-security
  else
    printf debian
  fi
}

# Prints the entries of a fresh installation as "KIND SUITE COMPONENTS" lines.
distro_debian_default_entries() {
  local security=$_MC_APT_CODENAME-security
  [[ $_MC_OS_VERSION != 10 ]] || security=$_MC_APT_CODENAME/updates
  printf 'main %s main\n' "$_MC_APT_CODENAME" "$_MC_APT_CODENAME-updates"
  printf 'security %s main\n' "$security"
}

# distro_debian_archive_url TREE: prints where suites go that left the mirrors.
distro_debian_archive_url() {
  printf 'http://archive.debian.org/%s' "$1"
}

# distro_debian_official_url TREE KIND: prints the default official address.
distro_debian_official_url() {
  printf 'http://deb.debian.org/%s' "$1"
}
