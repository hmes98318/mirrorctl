# shellcheck shell=bash
# Ubuntu LTS releases. The packages of x86 live in the "ubuntu" tree and those of
# other architectures in "ubuntu-ports"; arm64 moved to the former in 26.04.

# distro_ubuntu_init: checks that the release is supported and describes it to the
# apt backend.
distro_ubuntu_init() {
  local codename
  case $_MC_OS_VERSION in
    18.04) codename=bionic ;;
    20.04) codename=focal ;;
    22.04) codename=jammy ;;
    24.04) codename=noble ;;
    26.04) codename=resolute ;;
    *)
      die "$_MC_EXIT_UNSUPPORTED" "Unsupported Ubuntu release: $_MC_OS_PRETTY (supported: the LTS releases 18.04 to 26.04)"
      ;;
  esac

  [[ $_MC_OS_VERSION != 18.04 && $_MC_OS_VERSION != 20.04 ]] || _MC_EOL=yes

  # The release itself never changes again, while updates are published all day.
  if [[ $_MC_EOL != yes ]]; then
    _MC_FRESH_FILE=dists/$codename-updates/InRelease
    _MC_FRESH_GRACE=no
  fi

  _MC_BACKEND=apt
  _MC_APT_CODENAME=$codename
  _MC_APT_COMPONENTS='main restricted universe multiverse'

  case $_MC_OS_VERSION in
    18.04 | 20.04 | 22.04) _MC_APT_DEFAULT_FILE=/etc/apt/sources.list ;;
    *) _MC_APT_DEFAULT_FILE=/etc/apt/sources.list.d/ubuntu.sources ;;
  esac

  _MC_APT_KEYRINGS=/usr/share/keyrings/ubuntu-archive-keyring.gpg
  _MC_APT_KEYRING=/usr/share/keyrings/ubuntu-archive-keyring.gpg
}

# distro_ubuntu_trees HOST KIND: describes the trees of the Ubuntu archives to the
# recognition of sources; main and security sources share them.
distro_ubuntu_trees() {
  _SOURCES_KEYS='ubuntu ubuntu-ports'
  _SOURCES_ROOTS='/ubuntu /ubuntu-ports'
}

# distro_ubuntu_looks_official HOST PATH KIND: succeeds when a tree root is laid
# out like an Ubuntu archive. Personal package archives use the same layout and
# are not part of the distribution.
distro_ubuntu_looks_official() {
  [[ $1 != *.launchpad.net && $1 != *.launchpadcontent.net ]] || return 1
  [[ ${2##*/} == ubuntu || ${2##*/} == ubuntu-ports ]]
}

# distro_ubuntu_official_host HOST: succeeds for hosts run by the project.
distro_ubuntu_official_host() {
  [[ $1 == ubuntu.com || $1 == *.ubuntu.com ]]
}

# distro_ubuntu_tree KIND URL: prints the tree that the official source at URL
# uses: the one that the catalog declares there, else the one that its directory
# is named after. The architecture decides when the address does not tell.
distro_ubuntu_tree() {
  local tree

  if url_split "$2"; then
    for tree in ubuntu-ports ubuntu; do
      ! mirror_declares "$_URL_HOST" "$_URL_PATH" "$tree" || {
        printf '%s' "$tree"
        return
      }
    done

    case ${_URL_PATH##*/} in
      ubuntu | ubuntu-ports)
        printf '%s' "${_URL_PATH##*/}"
        return
        ;;
    esac
  fi

  case $_MC_ARCH in
    amd64 | i386) printf ubuntu ;;
    arm64)
      case $_MC_OS_VERSION in
        18.04 | 20.04 | 22.04 | 24.04) printf ubuntu-ports ;;
        *) printf ubuntu ;;
      esac
      ;;
    *) printf ubuntu-ports ;;
  esac
}

# Prints the entries of a fresh installation as "KIND SUITE COMPONENTS" lines.
distro_ubuntu_default_entries() {
  local components='main universe restricted multiverse'
  [[ $_MC_APT_DEFAULT_FILE == *.sources ]] || components=$_MC_APT_COMPONENTS
  printf "main %s $components\n" "$_MC_APT_CODENAME" "$_MC_APT_CODENAME-updates" \
    "$_MC_APT_CODENAME-backports"
  printf 'security %s %s\n' "$_MC_APT_CODENAME-security" "$components"
}

# distro_ubuntu_archive_url TREE: prints where suites go that left the mirrors.
# Retired releases of both trees move to the same host.
distro_ubuntu_archive_url() {
  printf 'http://old-releases.ubuntu.com/ubuntu/'
}

# distro_ubuntu_official_url TREE KIND: prints the default official address.
distro_ubuntu_official_url() {
  if [[ $1 == ubuntu-ports ]]; then
    printf 'http://ports.ubuntu.com/ubuntu-ports/'
  elif [[ $2 == security ]]; then
    printf 'http://security.ubuntu.com/ubuntu/'
  else
    printf 'http://archive.ubuntu.com/ubuntu/'
  fi
}
