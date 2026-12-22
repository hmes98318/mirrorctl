# shellcheck shell=bash
# Reads dnf repositories over the network: every address that a switch writes must
# serve repository metadata, by a mirror that keeps up with the official source.

# The official repositories that a switch addresses, one element each: id, path
# below the tree of a mirror, whether it is to be enabled, its new source lines,
# and those of the official source. Both dnf backends fill them before dnf_probe.
_DNF_E_ID=()
_DNF_E_PATH=()
_DNF_E_ENABLED=()
_DNF_E_SOURCE=()
_DNF_E_OFFICIAL=()

# Directories that define the variables addresses may contain.
_DNF_VAR_DIRS=(/etc/dnf/vars /etc/yum/vars)
# Set by the distribution module for an ended release: the archive that serves it
# when a mirror no longer does.
_MC_DNF_ARCHIVE_URL=''

# Sets the variables of addresses from the release and the variables directories
# of the inspected system. Like dnf, the later directory wins.
dnf_load_vars() {
  local basearch=$_MC_ARCH

  case $basearch in
    i?86) basearch=i386 ;;
    armv7*) basearch=armhfp ;;
  esac

  _REPO_VARS=()
  _REPO_VARS["releasever"]=${_MC_OS_VERSION%%.*}
  _REPO_VARS["basearch"]=$basearch
  _REPO_VARS["arch"]=$_MC_ARCH
  repo_load_vars "${_DNF_VAR_DIRS[@]}"
}

# backend_dnf_published FILE: prints when the repository of the repomd.xml in FILE
# was published, in seconds since the epoch.
backend_dnf_published() {
  repo_published "$1"
}

# Prints the metadata file of the repository that speed tests read, below the
# tree of a mirror.
backend_dnf_speed_release() {
  local id path _
  dnf_load_vars
  while read -r id _ path _; do
    [[ $id != "$_MC_DNF_SPEED_ID" ]] || break
  done < <("distro_${_MC_OS_ID}_repos")
  printf '%srepodata/repomd.xml' "$(repo_expand "$path")"
}

# backend_dnf_speed_data FILE: prints the package index that the repomd.xml in
# FILE names, below the tree of a mirror.
backend_dnf_speed_data() {
  local release location
  location=$(repo_primary_location "$1") || return 1
  release=$(backend_dnf_speed_release)
  printf '%s%s' "${release%repodata/repomd.xml}" "$location"
}

# dnf_baseurl LINES: prints the first address that the source lines make dnf read
# directly; fails when they leave the choice to a mirror list.
dnf_baseurl() {
  local line

  while IFS= read -r line; do
    # An empty setting switches an address of the vendor off.
    if [[ $line == baseurl=?* ]]; then
      line=${line#baseurl=}
      printf '%s' "${line%%[, ]*}"
      return 0
    fi
  done <<<"$1"

  return 1
}

# dnf_check_freshness NUMBER FILE: warns when the mirror that served the
# repomd.xml in FILE is behind the official source. A repository of EPEL that is
# too far behind goes back to the official source.
dnf_check_freshness() {
  local k=$1 id=${_DNF_E_ID[$1]} official published mirrored frequency='' root=$_MC_DNF_OFFICIAL_URL
  [[ $id != updates* ]] || frequency=frequent

  if dnf_epel_repository "$id"; then
    root=$_MC_EPEL_OFFICIAL_URL
    frequency=frequent
  fi

  official=$root/$(repo_expand "${_DNF_E_PATH[k]}")repodata/repomd.xml
  # Without the official source there is nothing to compare with.
  net_fetch "$official" "$2.official" || return 0
  published=$(backend_dnf_published "$2.official")
  mirrored=$(backend_dnf_published "$2")
  probe_lags "$published" "$mirrored" "$frequency" || return 0

  if dnf_epel_repository "$id" && (((published - mirrored) / 86400 > _MC_FRESH_LIMIT)); then
    log_warn "$_MC_TARGET_ID lags behind the official source for [$id]$_MC_PROBE_BEHIND;" \
      "it keeps the official source"
    _DNF_E_SOURCE[k]=${_DNF_E_OFFICIAL[k]}
  else
    log_warn "$_MC_TARGET_ID lags behind the official source for [$id]$_MC_PROBE_BEHIND"
  fi
}

# dnf_keep_official NUMBER: moves a repository that the mirror does not have back
# to the official source.
dnf_keep_official() {
  log_info "[${_DNF_E_ID[$1]}] is not on $_MC_TARGET_ID; it keeps the official source"
  _DNF_E_SOURCE[$1]=${_DNF_E_OFFICIAL[$1]}
}

# dnf_probe_optional NUMBER URL: moves a repository that a mirror may well lack
# back to the official source when the new address does not have it. Such are
# disabled repositories and those of debug and source packages.
dnf_probe_optional() {
  local k=$1 url=$2

  [[ ${_DNF_E_SOURCE[k]} != "${_DNF_E_OFFICIAL[k]}" ]] || return 0
  net_check "$url/repodata/repomd.xml" "$_MC_STAGE/check.log" && return 0

  case $_MC_NET_ERROR in
    unreachable) die "$_MC_EXIT_PRECHECK" "Cannot reach $url" ;;
    certificate) probe_certificate "$url" ;;
    *) dnf_keep_official "$k" ;;
  esac
}

# dnf_probe_archive NUMBER FILE: moves a repository of an ended release to the
# archive when the mirror no longer has it; fails when the archive lacks it too.
dnf_probe_archive() {
  local k=$1 address url

  [[ -n $_MC_DNF_ARCHIVE_URL ]] || return 1
  address=$_MC_DNF_ARCHIVE_URL/${_DNF_E_PATH[k]}
  url=$(repo_expand "$address")
  net_fetch "${url}repodata/repomd.xml" "$2" || return 1

  log_warn "$_MC_TARGET_ID no longer carries [${_DNF_E_ID[k]}] of this ended release;" \
    "it uses $_MC_DNF_ARCHIVE_URL"
  _DNF_E_SOURCE[k]=${_DNF_E_SOURCE[k]%baseurl=*}baseurl=$address
}

# dnf_probe_entry NUMBER: makes sure the new address of an official repository
# serves it. A mirror list is left to the trial.
dnf_probe_entry() {
  local k=$1 url file

  url=$(dnf_baseurl "${_DNF_E_SOURCE[k]}") || return 0
  url=$(repo_expand "$url")
  url=${url%/}

  if ((_DNF_E_ENABLED[k] == 0)) || dnf_extra_repository "${_DNF_E_ID[k]}"; then
    dnf_probe_optional "$k" "$url"
    return 0
  fi

  file=$_MC_STAGE/repomd.$k
  if ! net_fetch "$url/repodata/repomd.xml" "$file"; then
    case $_MC_NET_ERROR in
      unreachable) die "$_MC_EXIT_PRECHECK" "Cannot reach $url" ;;
      certificate) probe_certificate "$url" ;;
      *)
        if dnf_epel_repository "${_DNF_E_ID[k]}"; then
          dnf_keep_official "$k"
        else
          dnf_probe_archive "$k" "$file" ||
            die "$_MC_EXIT_PRECHECK" "$url does not provide the repository [${_DNF_E_ID[k]}]"
        fi
        ;;
    esac

    return 0
  fi

  [[ $_MC_TARGET_KIND == official ]] || dnf_check_freshness "$k" "$file"
}

# Checks every official repository at its new address.
dnf_probe() {
  local k
  net_init
  log_step "Checking the sources"
  for ((k = 0; k < ${#_DNF_E_ID[@]}; k++)); do
    dnf_probe_entry "$k"
  done
}
