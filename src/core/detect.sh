# shellcheck shell=bash
# Identifies the inspected system and selects its distribution module.

_MC_OS_ID=''
_MC_OS_NAME=''
_MC_OS_VERSION=''
_MC_OS_CODENAME=''
_MC_OS_PRETTY=''
# Date after which the release gets no updates, when os-release names one.
_MC_OS_SUPPORT_END=''
_MC_ARCH=''
# Name of the package manager backend, set by the distribution module.
_MC_BACKEND=''
# "yes" when the release no longer receives updates.
_MC_EOL=no

# What os_release_value made of the value that it was given last.
_MC_OS_VALUE=''

# os_release_value VALUE: sets _MC_OS_VALUE to an os-release value without its
# quotes and backslash escapes.
os_release_value() {
  local value=$1 quote
  quote=${value:0:1}
  if [[ ($quote == '"' || $quote == "'") && ${#value} -ge 2 && ${value: -1} == "$quote" ]]; then
    value=${value:1:${#value}-2}
  fi
  _MC_OS_VALUE=${value//\\/}
}

# Reads os-release as data. The file is never sourced, because with --root it may
# come from an untrusted system.
detect_os_release() {
  local file line key value

  file=$(fs_path /etc/os-release)
  [[ -f $file ]] || file=$(fs_path /usr/lib/os-release)
  [[ -f $file ]] || die "$_MC_EXIT_UNSUPPORTED" "Cannot find os-release under $_MC_ROOT"

  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line == [A-Z_]*=* ]] || continue
    key=${line%%=*}
    os_release_value "${line#*=}"
    value=$_MC_OS_VALUE

    case $key in
      ID) _MC_OS_ID=$value ;;
      NAME) _MC_OS_NAME=$value ;;
      VERSION_ID) _MC_OS_VERSION=$value ;;
      VERSION_CODENAME) _MC_OS_CODENAME=$value ;;
      SUPPORT_END) _MC_OS_SUPPORT_END=$value ;;
      PRETTY_NAME) _MC_OS_PRETTY=$value ;;
    esac
  done <"$file"

  [[ -n $_MC_OS_PRETTY ]] || _MC_OS_PRETTY="$_MC_OS_NAME $_MC_OS_VERSION"
}

# Prints the architecture of the installed dpkg package under --root.
detect_dpkg_status_arch() {
  local file line found=no

  file=$(fs_path /var/lib/dpkg/status)
  [[ -f $file ]] || return 1

  while IFS= read -r line; do
    case $line in
      'Package: dpkg') found=yes ;;
      'Architecture: '*)
        if [[ $found == yes ]]; then
          printf '%s' "${line#Architecture: }"
          return 0
        fi
        ;;
      '') found=no ;;
    esac
  done <"$file"

  return 1
}

# Prints the architecture that apk uses for the system under --root.
detect_apk_arch() {
  local file machine

  if [[ $_MC_ROOT == / ]]; then
    apk --print-arch
    return
  fi

  file=$(fs_path /etc/apk/arch)
  if [[ -s $file ]]; then
    IFS= read -r machine <"$file" || true # the last line may lack its newline
  else
    machine=$(uname -m)
    case $machine in
      i?86) machine=x86 ;;
      armv7*) machine=armv7 ;;
      arm64) machine=aarch64 ;;
    esac
  fi

  printf '%s' "$machine"
}

# Prints the machine architecture as the named package manager spells it.
detect_arch() {
  local machine

  if [[ $1 == apt ]]; then
    if [[ $_MC_ROOT == / ]]; then
      dpkg --print-architecture
      return
    fi

    detect_dpkg_status_arch && return
    machine=$(uname -m)
    case $machine in
      x86_64) printf amd64 ;;
      aarch64 | arm64) printf arm64 ;;
      *) printf '%s' "$machine" ;;
    esac

    return
  fi

  if [[ $1 == pacman ]]; then
    uname -m
    return
  fi

  if [[ $1 == apk ]]; then
    detect_apk_arch
    return
  fi

  # The RPM database of another root cannot be asked without its own tools.
  if [[ $_MC_ROOT == / ]]; then
    rpm --eval '%{_arch}'
    return
  fi

  uname -m
}

# Warns about a release that gets no more regular security updates. mirrorctl
# switches it like any other: the distribution keeps serving its files.
detect_warn_eol() {
  [[ $_MC_EOL != yes ]] ||
    log_warn "$_MC_OS_PRETTY has reached its end of life and no longer gets regular security updates"
}

# Loads the distribution module of the inspected system. Only exact ID matches are
# accepted: applying templates to a derivative would break it.
detect_system() {
  detect_os_release

  case $_MC_OS_ID in
    debian) distro_debian_init ;;
    ubuntu) distro_ubuntu_init ;;
    rocky) distro_rocky_init ;;
    almalinux) distro_almalinux_init ;;
    centos) distro_centos_init ;;
    fedora) distro_fedora_init ;;
    alpine) distro_alpine_init ;;
    arch) distro_arch_init ;;
    opensuse-leap) distro_opensuse_leap_init ;;
    opensuse-tumbleweed) distro_opensuse_tumbleweed_init ;;
    rhel)
      die "$_MC_EXIT_UNSUPPORTED" "Unsupported system: $_MC_OS_PRETTY (its repositories come with a subscription and are not mirrored)"
      ;;
    *)
      die "$_MC_EXIT_UNSUPPORTED" "Unsupported system: $_MC_OS_PRETTY (ID=$_MC_OS_ID)"
      ;;
  esac

  _MC_ARCH=$(detect_arch "$_MC_BACKEND")
}
