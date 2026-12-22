# shellcheck shell=bash
# Checks of the apt sources before anything is tried: every suite must be served
# where the new configuration points, by a mirror that keeps up with it.

# Release files already downloaded, by "URL SUITE".
declare -gA _APT_RELEASES=()
# Architectures found by the last apt_architectures call.
_APT_ARCHS=()
# File of the release found by the last apt_release call.
_APT_RELEASE=''

# apt_release URL SUITE: downloads the release file of a suite and sets
# _APT_RELEASE to it. On failure, sets _MC_NET_ERROR.
apt_release() {
  local key="${1%/} $2" file
  if [[ -z ${_APT_RELEASES[$key]+set} ]]; then
    file=$_MC_STAGE/release.${#_APT_RELEASES[@]}
    net_fetch "${1%/}/dists/$2/InRelease" "$file" || return 1
    _APT_RELEASES[$key]=$file
  fi
  _APT_RELEASE=${_APT_RELEASES[$key]}
}

# apt_architectures INDEX: sets _APT_ARCHS to the architectures whose package
# indices apt reads for an entry: those that it names with "arch=" or
# "Architectures:", else the one of the system.
apt_architectures() {
  local i=$1 setting arch named=''
  local -a tokens=() archs=()

  if [[ ${_APT_E_FILE[i]} == *.sources ]]; then
    while IFS= read -r setting; do
      [[ ${setting,,} != architectures:* ]] || named=${setting#*:}
    done <<<"${_APT_E_OPTIONS[i]}"
  else
    read -r -a tokens <<<"${_APT_E_OPTIONS[i]}"
    for setting in ${tokens[@]+"${tokens[@]}"}; do
      [[ $setting != arch=* ]] || named=${setting#*=}
    done
  fi

  read -r -a archs <<<"${named//,/ }"
  ((${#archs[@]} > 0)) || archs=("$_MC_ARCH")

  _APT_ARCHS=()
  for arch in "${archs[@]}"; do
    # Packages for all architectures are listed in the other indices too.
    [[ $arch == all ]] || _APT_ARCHS+=("$arch")
  done
}

# apt_check_indices INDEX URL: ends the run unless the package indices that an
# entry needs are at URL. A mirror may copy a release file that lists more than it
# carries.
apt_check_indices() {
  local i=$1 url=${2%/} suite component arch path
  local -a components=()

  suite=${_APT_E_SUITE[i]}
  read -r -a components <<<"${_APT_E_COMPS[i]}"
  apt_architectures "$i"

  for arch in ${_APT_ARCHS[@]+"${_APT_ARCHS[@]}"}; do
    for component in "${components[@]}"; do
      path=$url/dists/$suite/$component/binary-$arch/Packages
      net_check "$path.gz" "$_MC_STAGE/check.log" ||
        net_check "$path.xz" "$_MC_STAGE/check.log" ||
        die "$_MC_EXIT_PRECHECK" "$url does not provide $component packages of $suite for $arch"
    done
  done
}

# apt_release_time FILE FIELD: prints a time given in a release file, in seconds
# since the epoch; fails when the file does not have the field.
apt_release_time() {
  local line

  while IFS= read -r line; do
    if [[ $line == "$2: "* ]]; then
      date -u -d "${line#"$2: "}" +%s 2>/dev/null
      return
    fi
  done <"$1"

  return 1
}

# backend_apt_published FILE: prints when the release in FILE was published.
backend_apt_published() {
  apt_release_time "$1" Date
}

# apt_accept_expired INDEX: lets apt use the release found last although its
# validity period has ended, which an archive no longer renews.
apt_accept_expired() {
  local i=$1 until

  until=$(apt_release_time "$_APT_RELEASE" Valid-Until) || return 0
  ((until < $(date -u +%s))) || return 0

  [[ -n ${_APT_EXPIRED[${_APT_E_SUITE[i]}]+set} ]] ||
    log_warn "The archived release of ${_APT_E_SUITE[i]} has expired; apt is told to use it anyway"
  _APT_EXPIRED[${_APT_E_SUITE[i]}]=yes

  if [[ ${_APT_E_FILE[i]} == *.sources ]]; then
    _APT_E_OPTIONS[i]+="Check-Valid-Until: no"$'\n'
  else
    _APT_E_OPTIONS[i]+="${_APT_E_OPTIONS[i]:+ }check-valid-until=no"
  fi
}

# apt_lags URL OFFICIAL_URL SUITE: succeeds when the suite at URL is behind the
# official one.
apt_lags() {
  local mirrored official frequency=''

  # Security and update suites are published often; Debian 10 and older name the
  # former <codename>/updates.
  case $3 in
    *-security | *-updates | */updates) frequency=frequent ;;
  esac

  apt_release "$1" "$3" || return 1
  mirrored=$(apt_release_time "$_APT_RELEASE" Date) || return 1
  # Without the official source there is nothing to compare with.
  apt_release "$2" "$3" || return 1
  official=$(apt_release_time "$_APT_RELEASE" Date) || return 1
  probe_lags "$official" "$mirrored" "$frequency"
}

# apt_check_freshness INDEX: warns when a mirror is behind, and keeps security
# updates on the official source in that case unless their address was chosen.
apt_check_freshness() {
  local i=$1 url suite kind official

  url=${_APT_E_NEW_URI[i]}
  suite=${_APT_E_SUITE[i]}
  kind=${_APT_E_KIND[i]}
  official=$("distro_${_MC_OS_ID}_official_url" "$("distro_${_MC_OS_ID}_tree" "$kind" "$url")" "$kind")

  [[ ${url%/} != "${official%/}" ]] || return 0
  apt_lags "$url" "$official" "$suite" || return 0

  if [[ $kind == security && -z $_MC_OPT_SECURITY ]]; then
    [[ -n ${_APT_LAGGING[$suite]+set} ]] ||
      log_warn "$url lags behind for $suite$_MC_PROBE_BEHIND; security updates stay on $official"
    _APT_E_NEW_URI[i]=$official
  else
    [[ -n ${_APT_LAGGING[$suite]+set} ]] ||
      log_warn "$url lags behind the official source for $suite$_MC_PROBE_BEHIND"
  fi

  _APT_LAGGING[$suite]=yes
}

# apt_probe_entry INDEX: makes sure the new address of an official entry serves
# its suite, moving it to the archive of the distribution when the suite is gone.
apt_probe_entry() {
  local i=$1 url suite archive

  url=${_APT_E_NEW_URI[i]}
  suite=${_APT_E_SUITE[i]}

  if ! apt_release "$url" "$suite"; then
    case $_MC_NET_ERROR in
      unreachable) die "$_MC_EXIT_PRECHECK" "Cannot reach $url" ;;
      certificate) probe_certificate "$url" ;;
    esac

    archive=$("distro_${_MC_OS_ID}_archive_url" "$("distro_${_MC_OS_ID}_tree" "${_APT_E_KIND[i]}" "$url")")
    if [[ -z $archive ]] || ! apt_release "$archive" "$suite"; then
      die "$_MC_EXIT_PRECHECK" "$url does not provide the suite $suite"
    fi

    [[ -n ${_APT_MOVED[$suite]+set} ]] ||
      log_warn "$url does not provide the suite $suite; using the archive $archive"
    _APT_MOVED[$suite]=yes
    url=$archive
    _APT_E_NEW_URI[i]=$url
    apt_accept_expired "$i"
  elif [[ $_MC_TARGET_KIND != official ]]; then
    apt_check_freshness "$i"
    url=${_APT_E_NEW_URI[i]}
  fi

  [[ ${_APT_E_TYPE[i]} != deb ]] || apt_check_indices "$i" "$url"
}

# Checks every official entry at its new address.
apt_probe() {
  local i
  declare -gA _APT_MOVED=() _APT_LAGGING=() _APT_EXPIRED=()
  net_init
  log_step "Checking the sources"
  for ((i = 0; i < ${#_APT_E_FILE[@]}; i++)); do
    apt_probe_entry "$i"
  done
}
