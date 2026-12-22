# shellcheck shell=bash
# The zypper backend (openSUSE). Official repositories are rebuilt where they are.
# Those that a repository service maintains are the exception: a refresh of the
# service brings their addresses back and leaves only the choice to enable them
# to the user. Such a repository is disabled, and a copy that points to the chosen
# source stands in for it.

_ZYPP_DIR=/etc/zypp/repos.d
# The alias of a copy is this mark followed by the alias of the original.
_ZYPP_MARK=mirrorctl-
# Paths of the official repositories below the root of a tree.
_ZYPP_LAYOUT='(ports/[a-z0-9_]+/)?((debug|source)/)?'
_ZYPP_LAYOUT+='(distribution/leap/[^/]+/repo/(oss|non-oss)'
_ZYPP_LAYOUT+='|update/leap/[^/]+/(oss|non-oss|sle|backports|backports_debug)'
_ZYPP_LAYOUT+='|tumbleweed/repo/(oss|non-oss)|update/tumbleweed)'
_ZYPP_LAYOUT+='(/([$]basearch|[$][{]basearch[}]|[$]arch|[$][{]arch[}]'
_ZYPP_LAYOUT+='|x86_64|aarch64|i586|ppc64le|s390x))?/?$'

# What zypp_split found in an address.
_ZYPP_ROOT=''
_ZYPP_PATH=''
_ZYPP_KIND=''

# Indexes of the official sections among the parsed ones.
_ZYPP_SECTIONS=()
# By the index of an official section: the address of its tree and its path below
# it, "yes" when it is not on the system yet, and for a service repository and its
# copy the index of the other one.
_ZYPP_TREE_OF=()
_ZYPP_PATH_OF=()
_ZYPP_NEW=()
_ZYPP_COPY_OF=()
_ZYPP_ORIGINAL_OF=()
# The plan for an official section: "render" rebuilds it, "enable" only chooses
# whether it is enabled, and "drop" removes it.
_ZYPP_DO=()
_ZYPP_ENABLED=()
_ZYPP_ADDRESS=()
# Aliases of the official repositories that the new configuration enables.
_ZYPP_MANAGED=()
# Kept repositories that look official, and the lines of the status report.
_ZYPP_LOOKALIKES=()
# Addresses in use, as "ALIAS ADDRESS": those of the enabled repositories that
# are official or look so.
_ZYPP_CURRENT=()
_ZYPP_LIST_FILE=()
_ZYPP_LIST_LINE=()

# --- reading -----------------------------------------------------------------

# Sets the variables that addresses of the inspected system may contain.
zypp_load_vars() {
  local minor=''

  [[ $_MC_OS_VERSION != *.* ]] || minor=${_MC_OS_VERSION#*.}

  _REPO_VARS=()
  _REPO_VARS["releasever"]=$_MC_OS_VERSION
  _REPO_VARS["releasever_major"]=${_MC_OS_VERSION%%.*}
  _REPO_VARS["releasever_minor"]=$minor
  _REPO_VARS["arch"]=$_MC_ARCH
  _REPO_VARS["basearch"]=$_MC_ARCH
  repo_load_vars /etc/zypp/vars.d
}

# zypp_split ADDRESS: sets _ZYPP_ROOT to the address of a tree and _ZYPP_PATH to
# the path of an official repository below it; fails for every other address.
zypp_split() {
  local rest

  [[ $1 != *' '* ]] && url_split "$1" || return 1
  [[ $_URL_SCHEME == http || $_URL_SCHEME == https || $_URL_SCHEME == ftp ]] || return 1

  rest=${1#*://}
  [[ $rest == */* ]] || return 1
  rest=${rest#*/}
  _ZYPP_ROOT=${1%"/$rest"}

  # The longest path that has the layout of a repository counts.
  while [[ ! $rest =~ ^$_ZYPP_LAYOUT ]]; do
    [[ $rest == */* ]] || return 1
    _ZYPP_ROOT+=/${rest%%/*}
    rest=${rest#*/}
  done

  _ZYPP_PATH=$rest
}

# zypp_classify ADDRESS: like zypp_split, and sets _ZYPP_KIND to "official" for a
# recognized tree or to "lookalike" for one that is only laid out like it.
zypp_classify() {
  zypp_split "$1" || return 1
  _ZYPP_KIND=official
  ! target_replaces "$1" || return 0
  url_split "$_ZYPP_ROOT" || return 1
  ! sources_recognizes_tree "$_URL_HOST" "$_URL_PATH" || return 0
  distro_opensuse_looks_official "$_URL_HOST" "$_URL_PATH" || return 1
  _ZYPP_KIND=lookalike
}

# What zypp_address_now found last.
_ZYPP_LAST_ADDRESS=''

# Sets _ZYPP_LAST_ADDRESS to the address of the section read last.
zypp_address_now() {
  repo_get baseurl || true # a repository may name no address
  _ZYPP_LAST_ADDRESS=${_REPO_FOUND//$'\n'/ }
}

# zypp_official INDEX: records an official section whose address was just split.
zypp_official() {
  _ZYPP_SECTIONS+=("$1")
  _ZYPP_TREE_OF[$1]=$_ZYPP_ROOT
  _ZYPP_PATH_OF[$1]=$_ZYPP_PATH
}

# zypp_read_section INDEX: records one parsed section.
zypp_read_section() {
  local i=$1 id address line state=enabled label=kept used=no

  id=${_REPO_ID[i]}
  repo_entries "$i"
  zypp_address_now
  address=$_ZYPP_LAST_ADDRESS
  repo_enabled || state=disabled

  if [[ $id == "$_ZYPP_MARK"* ]]; then
    # This tool wrote it, whatever address it was given.
    if zypp_split "$address"; then
      label=official
    fi
  elif zypp_classify "$address"; then
    if [[ $_ZYPP_KIND == official ]]; then
      label=official
    else
      used=yes
      _ZYPP_LOOKALIKES+=("[$id] in ${_REPO_FILE[i]}: $(sources_unrecognized "$address")")
    fi
  fi

  if [[ $label == official ]]; then
    used=yes
    zypp_official "$i"
  fi

  [[ $used == no || $state == disabled ]] || _ZYPP_CURRENT+=("$id $address")
  _ZYPP_LIST_FILE+=("${_REPO_FILE[i]}")
  printf -v line '%-8s  %-8s  %s  %s' "$label" "$state" "$id" "$address"
  _ZYPP_LIST_LINE+=("$line")
}

backend_zypper_read_state() {
  local prefix=${_MC_ROOT%/} file i
  zypp_load_vars

  for file in "$prefix$_ZYPP_DIR"/*.repo; do
    [[ -f $file ]] || continue
    repo_parse "${file#"$prefix"}"
  done

  for ((i = 0; i < ${#_REPO_ID[@]}; i++)); do
    zypp_read_section "$i"
  done
}

# Warns about repositories that stay although they look official.
backend_zypper_report_kept() {
  local entry
  for entry in ${_ZYPP_LOOKALIKES[@]+"${_ZYPP_LOOKALIKES[@]}"}; do
    log_warn "kept $entry"
  done
}

backend_zypper_has_official() {
  ((${#_ZYPP_SECTIONS[@]} > 0))
}

# Prints the repositories below the name of their file.
backend_zypper_status() {
  local i file=''

  for ((i = 0; i < ${#_ZYPP_LIST_FILE[@]}; i++)); do
    if [[ ${_ZYPP_LIST_FILE[i]} != "$file" ]]; then
      file=${_ZYPP_LIST_FILE[i]}
      printf '%s\n' "$file"
    fi

    printf '  %s\n' "${_ZYPP_LIST_LINE[i]}"
  done
}

# Prints the sources in use, one "KIND URL NAME" line for each enabled official
# repository. A copy goes by the name of the repository that it stands in for.
backend_zypper_current() {
  local entry id address
  for entry in ${_ZYPP_CURRENT[@]+"${_ZYPP_CURRENT[@]}"}; do
    read -r id address <<<"$entry"
    printf 'direct %s %s\n' "$(repo_expand "$address")" "${id#"$_ZYPP_MARK"}"
  done
}

backend_zypper_mirror_key() {
  printf opensuse
}

backend_zypper_official_url() {
  printf '%s' "$_MC_ZYPP_OFFICIAL_URL"
}

# Prints the directory of the architecture below the tree of Tumbleweed, as the
# official repositories of the system have it; nothing for Leap.
zypp_ports() {
  local i

  [[ $_MC_OS_ID == opensuse-tumbleweed ]] || return 0
  for i in ${_ZYPP_SECTIONS[@]+"${_ZYPP_SECTIONS[@]}"}; do
    [[ ! ${_ZYPP_PATH_OF[i]} =~ ^(ports/[a-z0-9_]+/) ]] || printf '%s' "${BASH_REMATCH[1]}"
    return 0
  done

  case $_MC_ARCH in
    x86_64) ;;
    aarch64) printf 'ports/aarch64/' ;;
    *) die "$_MC_EXIT_UNSUPPORTED" "The default repositories of the architecture $_MC_ARCH are not known" ;;
  esac
}

# Prints the metadata file of the main repository, below the tree of a mirror.
backend_zypper_speed_release() {
  local ports path
  zypp_load_vars
  ports=$(zypp_ports) || return 1
  read -r _ path < <(distro_opensuse_repos "$ports")
  printf '%s/repodata/repomd.xml' "$(repo_expand "${path%/}")"
}

# backend_zypper_speed_data FILE: prints the package index that the repomd.xml in
# FILE names, below the tree of a mirror.
backend_zypper_speed_data() {
  local release location
  location=$(repo_primary_location "$1") || return 1
  release=$(backend_zypper_speed_release)
  printf '%s%s' "${release%repodata/repomd.xml}" "$location"
}

# backend_zypper_published FILE: prints when the repository of the repomd.xml in
# FILE was published, in seconds since the epoch.
backend_zypper_published() {
  repo_published "$1"
}

# --- choosing ----------------------------------------------------------------

# zypp_default ALIAS: prints the path of the default repository that has the
# alias, with or without the prefix of the service; fails when there is none.
zypp_default() {
  local ports name path

  ports=$(zypp_ports) || exit
  while read -r name path; do
    if [[ $name == "${1#openSUSE:}" ]]; then
      printf '%s' "$path"
      return 0
    fi
  done < <(distro_opensuse_repos "$ports")

  return 1
}

# zypp_find ALIAS: prints the index of the section with the alias; fails when
# there is none.
zypp_find() {
  local i

  for ((i = 0; i < ${#_REPO_ID[@]}; i++)); do
    if [[ ${_REPO_ID[i]} == "$1" ]]; then
      printf '%s' "$i"
      return 0
    fi
  done

  return 1
}

# zypp_append ALIAS FILE SETTINGS: adds a section that is not on the system yet
# and prints nothing; its index is the last one.
zypp_append() {
  _REPO_PREAMBLE["$2"]+=''
  _REPO_FILE+=("$2")
  _REPO_ID+=("$1")
  _REPO_HEAD+=('')
  _REPO_BODY+=("[$1]"$'\n'"$3")
  _ZYPP_NEW[${#_REPO_ID[@]} - 1]=yes
}

# Adds the default repositories that a reset must bring back.
zypp_restore_defaults() {
  local ports name path

  ports=$(zypp_ports) || exit
  while read -r name path; do
    ! zypp_find "$name" >/dev/null || continue
    ! zypp_find "openSUSE:$name" >/dev/null || continue

    zypp_append "$name" "$_ZYPP_DIR/$name.repo" "name=$name"$'\n'"autorefresh=1"$'\n'
    _ZYPP_ROOT=''
    _ZYPP_PATH=$path
    zypp_official $((${#_REPO_ID[@]} - 1))
  done < <(distro_opensuse_repos "$ports")
}

# zypp_pair_copy INDEX: finds the copy that stands in for the service repository
# of a section, or prepares one.
zypp_pair_copy() {
  local i=$1 id copy j settings=''

  id=${_REPO_ID[i]}
  if ! copy=$(zypp_find "$_ZYPP_MARK$id"); then
    repo_entries "$i"
    for ((j = 0; j < ${#_REPO_E_KEY[@]}; j++)); do
      [[ ${_REPO_E_KEY[j]} == service ]] || settings+=${_REPO_E_RAW[j]}$'\n'
    done

    id=$_ZYPP_MARK$id
    zypp_append "$id" "$_ZYPP_DIR/${id//[^A-Za-z0-9._-]/_}.repo" "$settings"
    copy=$((${#_REPO_ID[@]} - 1))
  fi

  # A copy that was edited beyond recognition is rebuilt.
  if [[ -z ${_ZYPP_PATH_OF[copy]+set} ]]; then
    _ZYPP_ROOT=${_ZYPP_TREE_OF[i]}
    _ZYPP_PATH=${_ZYPP_PATH_OF[i]}
    zypp_official "$copy"
  fi

  _ZYPP_COPY_OF[i]=$copy
  _ZYPP_ORIGINAL_OF[copy]=$i
}

# Ends the run when an official repository carries credentials, which a switch
# would send to another host.
zypp_check_credentials() {
  local i
  for i in ${_ZYPP_SECTIONS[@]+"${_ZYPP_SECTIONS[@]}"}; do
    ! url_split "${_ZYPP_TREE_OF[i]}" || [[ -z $_URL_USERINFO ]] ||
      die "$_MC_EXIT_PRECHECK" "[${_REPO_ID[i]}] in ${_REPO_FILE[i]} carries credentials;" \
        "they would be sent to another host"
  done
}

# zypp_extra PATH: succeeds for debug and source repositories.
zypp_extra() {
  [[ /$1 == */debug/* || /$1 == */source/* || $1 == *backports_debug* ]]
}

# zypp_official_address TREE PATH: prints the official address of a repository.
# One that already is on a host of the project stays as it is.
zypp_official_address() {
  if url_split "$1" && distro_opensuse_official_host "$_URL_HOST"; then
    printf '%s/%s' "$1" "$2"
  else
    printf '%s/%s' "$_MC_ZYPP_OFFICIAL_URL" "$2"
  fi
}

# zypp_target_address TREE PATH: prints the address of a repository at the chosen
# source.
zypp_target_address() {
  local base

  if [[ $_MC_TARGET_KIND == official ]]; then
    zypp_official_address "$1" "$2"
    return
  fi

  base=$(target_tree_url opensuse) ||
    die "$_MC_EXIT_PRECHECK" "Mirror $_MC_TARGET_ID does not carry opensuse"
  printf '%s/%s' "$base" "$2"
}

# zypp_choose_plain INDEX: plans a repository that no service maintains.
zypp_choose_plain() {
  local i=$1 tree path default enabled=0 current

  tree=${_ZYPP_TREE_OF[i]}
  path=${_ZYPP_PATH_OF[i]}
  repo_entries "$i"
  zypp_address_now
  current=$_ZYPP_LAST_ADDRESS
  ! repo_enabled || enabled=1

  if [[ $_MC_OPT_RESET == yes ]]; then
    enabled=0
    if default=$(zypp_default "${_REPO_ID[i]}"); then
      enabled=1
      [[ $default == "$path" ]] || tree=''
      path=$default
    fi
  fi

  _ZYPP_DO[i]=render
  _ZYPP_ENABLED[i]=$enabled

  # Few mirrors carry debug and source packages, so a disabled repository of that
  # kind has nothing to gain from a switch.
  if [[ $_MC_TARGET_KIND != official && -n $current ]] && ((enabled == 0)) && zypp_extra "$path"; then
    _ZYPP_ADDRESS[i]=$current
    return
  fi

  _ZYPP_ADDRESS[i]=$(zypp_target_address "$tree" "$path")
}

# zypp_choose_service INDEX: plans a service repository together with the copy
# that may stand in for it. The repository is needed when either one is enabled.
zypp_choose_service() {
  local i=$1 copy needed=0

  copy=${_ZYPP_COPY_OF[i]}
  if [[ $_MC_OPT_RESET == yes ]]; then
    ! zypp_default "${_REPO_ID[i]}" >/dev/null || needed=1
  else
    repo_entries "$i"
    ! repo_enabled || needed=1
    repo_entries "$copy"
    [[ ${_ZYPP_NEW[copy]-} == yes ]] || ! repo_enabled || needed=1
  fi

  _ZYPP_DO[i]=enable
  if [[ $_MC_TARGET_KIND == official ]] || ((needed == 0)); then
    _ZYPP_ENABLED[i]=$needed
    _ZYPP_DO[copy]=drop
    return
  fi

  _ZYPP_ENABLED[i]=0
  _ZYPP_DO[copy]=render
  _ZYPP_ENABLED[copy]=1
  _ZYPP_ADDRESS[copy]=$(zypp_target_address "${_ZYPP_TREE_OF[i]}" "${_ZYPP_PATH_OF[i]}")
}

zypp_choose() {
  local i

  for i in ${_ZYPP_SECTIONS[@]+"${_ZYPP_SECTIONS[@]}"}; do
    [[ -z ${_ZYPP_ORIGINAL_OF[i]-} ]] || continue
    if [[ -n ${_ZYPP_COPY_OF[i]-} ]]; then
      zypp_choose_service "$i"
    else
      zypp_choose_plain "$i"
    fi
  done
}

# zypp_name INDEX: prints the alias that messages use. A copy goes by the name of
# the repository it stands in for.
zypp_name() {
  printf '%s' "${_REPO_ID[${_ZYPP_ORIGINAL_OF[$1]-$1}]}"
}

# zypp_check_freshness INDEX FILE: warns when the mirror that served the
# repomd.xml in FILE is behind the official source.
zypp_check_freshness() {
  local i=$1 path
  path=$(repo_expand "${_ZYPP_PATH_OF[i]%/}")
  # Without the official source there is nothing to compare with.
  net_fetch "$_MC_ZYPP_OFFICIAL_URL/$path/repodata/repomd.xml" "$2.official" || return 0
  ! probe_lags "$(repo_published "$2.official")" "$(repo_published "$2")" ||
    log_warn "$_MC_TARGET_ID lags behind the official source for [$(zypp_name "$i")]$_MC_PROBE_BEHIND"
}

# zypp_keep_official INDEX: leaves a repository that the chosen source lacks on
# the official one.
zypp_keep_official() {
  local i=$1 original

  log_info "[$(zypp_name "$i")] is not on $_MC_TARGET_ID; it keeps the official source"
  original=${_ZYPP_ORIGINAL_OF[i]-}
  if [[ -n $original ]]; then
    _ZYPP_DO[i]=drop
    _ZYPP_ENABLED[original]=1
    return
  fi

  _ZYPP_ADDRESS[i]=$(zypp_official_address "${_ZYPP_TREE_OF[i]}" "${_ZYPP_PATH_OF[i]}")
}

# zypp_probe_section INDEX: makes sure that the new address of a repository serves
# it. Disabled, debug, and source repositories may be missing.
zypp_probe_section() {
  local i=$1 url file optional=no

  url=$(repo_expand "${_ZYPP_ADDRESS[i]%/}")
  file=$_MC_STAGE/repomd.$i

  if ((_ZYPP_ENABLED[i] == 0)) || zypp_extra "${_ZYPP_PATH_OF[i]}"; then
    optional=yes
    net_check "$url/repodata/repomd.xml" "$file.log" && return 0
  elif net_fetch "$url/repodata/repomd.xml" "$file"; then
    [[ $_MC_TARGET_KIND == official ]] || zypp_check_freshness "$i" "$file"
    return 0
  fi

  case $_MC_NET_ERROR in
    unreachable) die "$_MC_EXIT_PRECHECK" "Cannot reach $url" ;;
    certificate) probe_certificate "$url" ;;
    *)
      [[ $optional == yes && $_MC_TARGET_KIND != official ]] ||
        die "$_MC_EXIT_PRECHECK" "$url does not provide the repository [$(zypp_name "$i")]"
      zypp_keep_official "$i"
      ;;
  esac
}

# Checks every repository that gets an address.
zypp_probe() {
  local i
  net_init
  log_step "Checking the sources"
  for i in ${_ZYPP_SECTIONS[@]+"${_ZYPP_SECTIONS[@]}"}; do
    [[ ${_ZYPP_DO[i]-} == render ]] || continue
    zypp_probe_section "$i"
  done
}

backend_zypper_resolve() {
  local i

  target_refuse_apt_options
  zypp_check_credentials
  [[ $_MC_OPT_RESET != yes ]] || zypp_restore_defaults

  for i in ${_ZYPP_SECTIONS[@]+"${_ZYPP_SECTIONS[@]}"}; do
    repo_entries "$i"
    [[ ${_REPO_ID[i]} == "$_ZYPP_MARK"* ]] || ! repo_get service || zypp_pair_copy "$i"
  done

  zypp_choose
  [[ $_MC_ROOT != / ]] || zypp_probe

  _ZYPP_MANAGED=()
  for i in ${_ZYPP_SECTIONS[@]+"${_ZYPP_SECTIONS[@]}"}; do
    [[ ${_ZYPP_DO[i]-} == drop ]] || ((${_ZYPP_ENABLED[i]:-0} == 0)) ||
      _ZYPP_MANAGED+=("${_REPO_ID[i]}")
  done
}

# --- planning ----------------------------------------------------------------

# zypp_trusted_keys VALUE: succeeds when every key of a gpgkey setting is a file of
# the system or comes from the project.
zypp_trusted_keys() {
  local key
  local -a listed=()

  read -r -d '' -a listed <<<"${1//,/ }" || true # the input has no NUL terminator
  ((${#listed[@]} > 0)) || return 1

  for key in "${listed[@]}"; do
    [[ $key == file://* ]] ||
      { url_split "$key" && distro_opensuse_official_host "$_URL_HOST"; } || return 1
  done
}

# Prints the settings of the section read last that weaken verification.
zypp_unsafe_settings() {
  local key weak=()

  for key in gpgcheck repo_gpgcheck pkg_gpgcheck; do
    if repo_get "$key" && ! repo_true "$_REPO_FOUND"; then
      weak+=("$key")
    fi
  done

  if repo_get gpgkey && ! zypp_trusted_keys "$_REPO_FOUND"; then
    weak+=(gpgkey)
  fi

  ((${#weak[@]} == 0)) || text_join ', ' "${weak[@]}"
}

# zypp_changes INDEX: succeeds when the plan for a section differs from what the
# system has.
zypp_changes() {
  local i=$1 enabled=0

  case ${_ZYPP_DO[i]-} in
    drop) return 0 ;;
    '') return 1 ;;
  esac

  [[ ${_ZYPP_NEW[i]-} != yes ]] || return 0
  repo_entries "$i"
  ! repo_enabled || enabled=1
  [[ $enabled == "${_ZYPP_ENABLED[i]}" ]] || return 0
  [[ ${_ZYPP_DO[i]} == render ]] || return 1

  zypp_address_now
  [[ $_ZYPP_LAST_ADDRESS != "${_ZYPP_ADDRESS[i]}" || -n $(zypp_unsafe_settings) ]]
}

tpl_zypper_section() {
  cat <<'TPL'
[{{ID}}]
name={{NAME}}
enabled={{ENABLED}}
autorefresh={{REFRESH}}
baseurl={{URL}}
TPL
}

# zypp_render INDEX: prints an official section as the template and the remaining
# settings of the system make it.
zypp_render() {
  local i=$1 id name refresh unsafe j key value

  id=${_REPO_ID[i]}
  repo_entries "$i"
  name=$id
  ! repo_get name || name=$_REPO_FOUND
  refresh=0
  ! repo_get autorefresh || refresh=$_REPO_FOUND

  unsafe=$(zypp_unsafe_settings)
  [[ -z $unsafe ]] ||
    log_warn "[$id] in ${_REPO_FILE[i]}: settings that weaken verification are replaced ($unsafe)"

  render "$(tpl_zypper_section)" "ID=$id" "NAME=$name" "ENABLED=${_ZYPP_ENABLED[i]}" \
    "REFRESH=$refresh" "URL=${_ZYPP_ADDRESS[i]}"

  for ((j = 0; j < ${#_REPO_E_KEY[@]}; j++)); do
    key=${_REPO_E_KEY[j]}
    value=${_REPO_E_VALUE[j]}
    case $key in
      name | enabled | autorefresh | baseurl) continue ;;
      gpgcheck | repo_gpgcheck | pkg_gpgcheck)
        repo_true "$value" || {
          printf '%s=1\n' "$key"
          continue
        }
        ;;
      gpgkey)
        zypp_trusted_keys "$value" || {
          value=$(zypp_official_address '' "${_ZYPP_PATH_OF[i]}")
          printf 'gpgkey=%s/repodata/repomd.xml.key\n' "${value%/}"
          continue
        }
        ;;
    esac

    printf '%s\n' "${_REPO_E_RAW[j]}"
  done
}

# zypp_toggled INDEX VALUE: prints a section as it is written, except for whether
# it is enabled.
zypp_toggled() {
  local line head='' rest='' present=no

  while IFS= read -r line; do
    if [[ $line =~ ^enabled[[:space:]]*= ]]; then
      line=enabled=$2
      present=yes
    fi

    if [[ -z $head ]]; then
      head=$line$'\n'
    else
      rest+=$line$'\n'
    fi
  done < <(printf '%s' "${_REPO_BODY[$1]}")

  [[ $present == yes ]] || head+=enabled=$2$'\n'
  printf '%s' "${_REPO_HEAD[$1]}$head$rest"
}

# zypp_section INDEX: prints a section of a file as the plan wants it.
zypp_section() {
  local i=$1
  if ! zypp_changes "$i"; then
    printf '%s' "${_REPO_HEAD[i]}${_REPO_BODY[i]}"
  elif [[ ${_ZYPP_DO[i]} == enable ]]; then
    zypp_toggled "$i" "${_ZYPP_ENABLED[i]}"
  else
    zypp_render "$i"
  fi
}

# zypp_plan_file FILE: plans the new content of a file, if any section changes. A
# file in which only enabled settings change is otherwise kept as it is.
zypp_plan_file() {
  local path=$1 i block content='' changes=no rebuild=no

  for ((i = 0; i < ${#_REPO_ID[@]}; i++)); do
    if [[ ${_REPO_FILE[i]} == "$path" ]] && zypp_changes "$i"; then
      changes=yes
      [[ ${_ZYPP_DO[i]} == enable ]] || rebuild=yes
    fi
  done
  [[ $changes == yes ]] || return 0

  for ((i = 0; i < ${#_REPO_ID[@]}; i++)); do
    [[ ${_REPO_FILE[i]} == "$path" && ${_ZYPP_DO[i]-} != drop ]] || continue

    # The marker keeps the line break at the end of the section.
    block=$(zypp_section "$i" && printf .)
    block=${block%.}

    if [[ $rebuild == yes ]]; then
      block=$(text_squeeze "$block")$'\n\n'
    fi

    content+=$block
  done

  if [[ $rebuild == no ]]; then
    plan_write "$path" "${_REPO_PREAMBLE[$path]}$content"
    return 0
  fi

  block=$(text_squeeze "${_REPO_PREAMBLE[$path]}")
  if [[ -z $content && -z $block ]]; then
    plan_delete "$path"
    return 0
  fi

  [[ -z $block ]] || content=$block$'\n\n'$content
  plan_write "$path" "$(target_header)"$'\n'"${content%$'\n'}"
}

backend_zypper_plan() {
  local i path
  local -A planned=()

  for ((i = 0; i < ${#_REPO_ID[@]}; i++)); do
    path=${_REPO_FILE[i]}
    [[ -z ${planned[$path]+set} ]] || continue
    planned[$path]=yes
    zypp_plan_file "$path"
  done
}

# --- trial and verification --------------------------------------------------

# zypp_refresh LOG COMMAND...: refreshes the managed repositories only, and fails
# when any of them cannot be read. Nothing may read standard input, which can be
# the script itself.
zypp_refresh() {
  local log=$1
  shift
  "$@" "${_ZYPP_MANAGED[@]}" </dev/null >"$log" 2>&1 && return 0
  log_excerpt "$log"
  return 1
}

# zypp_trial_copy FILE DIRECTORY: copies a repository file for the trial without
# the settings that name a service. zypper removes the repositories of a service
# that it does not know, and the trial knows none.
zypp_trial_copy() {
  local line
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line =~ ^[[:space:]]*service[[:space:]]*= ]] || printf '%s\n' "$line"
  done <"$1" >"$2/${1##*/}"
}

# Reads the new repositories with a configuration of its own, so that no service
# and no cache of the system is touched.
backend_zypper_trial() {
  local dir=$_MC_STAGE/trial i file

  ((${#_ZYPP_MANAGED[@]} > 0)) || return 0
  mkdir -p "$dir/repos" "$dir/services" "$dir/cache"

  for ((i = 0; i < ${#_REPO_ID[@]}; i++)); do
    file=${_REPO_FILE[i]}
    if plan_has "$file"; then
      file=$(plan_staged "$file")
    fi

    # A file that the plan removes has no new content.
    [[ ! -f $file ]] || zypp_trial_copy "$file" "$dir/repos"
  done

  printf '[main]\nreposdir = %s\nservicesdir = %s\ncachedir = %s\n' \
    "$dir/repos" "$dir/services" "$dir/cache" >"$dir/zypp.conf"
  zypp_refresh "$dir/refresh.log" env "ZYPP_CONF=$dir/zypp.conf" zypper --non-interactive refresh
}

# Refreshes the managed repositories in place, leaving all others alone, so that a
# broken third-party repository cannot cause a rollback.
backend_zypper_verify() {
  ((${#_ZYPP_MANAGED[@]} > 0)) || return 0
  zypp_refresh "$_MC_STAGE/verify.log" zypper --non-interactive refresh --force
}

# backend_zypper_install PACKAGE...: prints the command that installs packages with
# this package manager, as mirrorctl asks for software that the system lacks.
backend_zypper_install() {
  printf 'zypper install -y %s' "$*"
}
