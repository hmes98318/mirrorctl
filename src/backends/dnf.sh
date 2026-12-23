# shellcheck shell=bash
# The dnf backend, which also drives yum. It rebuilds the official repository
# sections from a template and leaves every other section as it is.

# Set by the distribution module: the command that manages packages, the name of
# the tree that a mirror must carry, the official address of that tree, the local
# signing key, the repositories that a reset restores, and the repository that
# speed tests read.
_MC_DNF_COMMAND=''
_MC_DNF_TREE=''
_MC_DNF_OFFICIAL_URL=''
_MC_DNF_GPGKEY=''
_MC_DNF_DEFAULTS=''
_MC_DNF_SPEED_ID=baseos
# Repositories that a reset enables when the system has them, and never adds.
_MC_DNF_OPTIONAL_DEFAULTS=''

# Official repositories of the release, "FILE PATH OFFICIAL [KEY]" by id. KEY is
# set when a repository is signed with another key than the release.
declare -gA _DNF_TABLE=()
# One element per official section: its index among the parsed sections.
_DNF_E_SECTION=()
# Lines of the status report, by file.
# Kept sections that carry an official id.
_DNF_LOOKALIKES=()
# Sections whose sources are in use: the official ones, and those in the file of
# the distribution whose address is not recognized.
_DNF_CURRENT=()
# What dnf_addresses and dnf_find_unrecognized found last.
_DNF_ADDRESSES=()
_DNF_UNRECOGNIZED=''
# The source settings that dnf_sources or dnf5_sources found last.
_DNF_SOURCES=''

# Sets _DNF_SOURCES to the active source settings of the section read last, one
# "key=value" line each.
dnf_sources() {
  local i

  _DNF_SOURCES=''
  for ((i = 0; i < ${#_REPO_E_KEY[@]}; i++)); do
    case ${_REPO_E_KEY[i]} in
      baseurl | metalink | mirrorlist)
        _DNF_SOURCES+=${_DNF_SOURCES:+$'\n'}${_REPO_E_KEY[i]}=${_REPO_E_VALUE[i]//$'\n'/ }
        ;;
    esac
  done
}

# dnf_addresses SOURCES: sets _DNF_ADDRESSES to the addresses of source settings,
# one "key=value" line each. A baseurl may list several, separated by spaces or
# commas.
dnf_addresses() {
  local line value
  local -a found=()

  _DNF_ADDRESSES=()
  while IFS= read -r line; do
    value=${line#*=}
    [[ $line != baseurl=* ]] || value=${value//,/ }
    read -r -a found <<<"$value"
    _DNF_ADDRESSES+=(${found[@]+"${found[@]}"})
  done <<<"$1"
}

# dnf_replaced SOURCES: succeeds when --replace-url names one of the addresses.
dnf_replaced() {
  local url
  dnf_addresses "$1"
  for url in ${_DNF_ADDRESSES[@]+"${_DNF_ADDRESSES[@]}"}; do
    ! target_replaces "$url" || return 0
  done
  return 1
}

# dnf_find_unrecognized SOURCES: sets _DNF_UNRECOGNIZED to the first address that
# is not a recognized official one; fails when all of them are.
dnf_find_unrecognized() {
  local url

  dnf_addresses "$1"
  for url in ${_DNF_ADDRESSES[@]+"${_DNF_ADDRESSES[@]}"}; do
    ! sources_recognizes_address "$url" || continue

    # A variable may stand for the host or for a directory of the tree.
    [[ $url != *'$'* ]] || ! sources_recognizes_address "$(repo_expand "$url")" || continue

    _DNF_UNRECOGNIZED=$url
    return 0
  done

  return 1
}

# dnf_classify INDEX GIVEN OWN ENABLED: succeeds when the section of an official
# id is to be switched: --replace-url names one of the GIVEN sources, or the
# section is in the file of the distribution and either --reset rebuilds it or
# all of its OWN sources are recognized. Otherwise records why it stays; of an
# address that is not recognized, only for a repository that is ENABLED ("yes").
dnf_classify() {
  local i=$1 id file expected

  id=${_REPO_ID[i]}
  file=${_REPO_FILE[i]}
  ! dnf_replaced "$2" || return 0
  expected=${_DNF_TABLE[$id]%% *}

  if [[ ${file##*/} != "$expected" ]]; then
    _DNF_LOOKALIKES+=("[$id] in $file: the distribution defines it in $expected")
    return 1
  fi

  [[ $_MC_OPT_RESET != yes ]] || return 0
  dnf_find_unrecognized "$3" || return 0

  if [[ $4 == yes ]]; then
    _DNF_LOOKALIKES+=("[$id] in $file: $(sources_unrecognized "$_DNF_UNRECOGNIZED")")
    _DNF_CURRENT+=("$i")
  fi

  return 1
}

# dnf_entry FILE LABEL STATE ID SOURCES: records a repository for the status
# report, with the address that it names, or every setting when it has several.
dnf_entry() {
  local sources=$5 first=${5%%$'\n'*} line address note='' url kind=direct

  # An address of its own wins over a list of mirrors.
  while IFS= read -r line; do
    [[ $line != baseurl=* ]] || first=$line
  done <<<"$sources"

  [[ -z $first || $first == baseurl=* ]] || kind=list
  url=${first#*=}
  url=${url%%[ ,]*}

  if [[ $sources == *$'\n'* ]]; then
    address=${sources//$'\n'/ }
  else
    address=${sources#*=}
    [[ -z $sources || $sources == baseurl=* ]] || note=${sources%%=*}
  fi

  entry_add "$1" "$2" "$3" "$4" "$address" "$note" "$(repo_expand "$url")" "$kind"
}

# dnf_read_section INDEX: records one parsed section.
dnf_read_section() {
  local i=$1 id file state=enabled label=kept enabled=yes sources

  id=${_REPO_ID[i]}
  file=${_REPO_FILE[i]}
  repo_entries "$i"
  dnf_sources
  sources=$_DNF_SOURCES
  repo_enabled || state=disabled enabled=no

  if [[ -n ${_DNF_TABLE[$id]+set} ]] && dnf_classify "$i" "$sources" "$sources" "$enabled"; then
    label=official
    _DNF_E_SECTION+=("$i")
    _DNF_CURRENT+=("$i")
  fi

  dnf_entry "$file" "$label" "$state" "$id" "$sources"
}

backend_dnf_read_state() {
  local id file path official key repo i prefix=${_MC_ROOT%/}
  dnf_load_vars

  while read -r id file path official key; do
    _DNF_TABLE[$id]="$file $path $official $key"
  done < <("distro_${_MC_OS_ID}_repos")

  for repo in "$prefix"/etc/yum.repos.d/*.repo; do
    [[ -f $repo ]] || continue
    repo_parse "${repo#"$prefix"}"
  done

  for ((i = 0; i < ${#_REPO_ID[@]}; i++)); do
    dnf_read_section "$i"
  done
}

# Warns about sections that stay although they carry an official id.
backend_dnf_report_kept() {
  local entry
  for entry in ${_DNF_LOOKALIKES[@]+"${_DNF_LOOKALIKES[@]}"}; do
    log_warn "kept $entry"
  done
}

backend_dnf_has_official() {
  ((${#_DNF_E_SECTION[@]} > 0))
}

# dnf_current_section ID: prints the sources in use by the section read last, when
# it is enabled. An address of its own wins over a list of mirrors.
dnf_current_section() {
  local key value url kind=direct
  local -a addresses=()

  repo_enabled || return 0

  for key in baseurl metalink mirrorlist; do
    repo_get "$key" || true # a missing setting reads as empty
    value=${_REPO_FOUND//$'\n'/ }
    [[ $key != baseurl ]] || value=${value//,/ }
    read -r -a addresses <<<"$value"
    if ((${#addresses[@]} > 0)); then
      for url in "${addresses[@]}"; do
        printf '%s %s %s\n' "$kind" "$(repo_expand "$url")" "$1"
      done
      return 0
    fi

    kind=list
  done
}

# Prints the sources in use, one "KIND URL NAME" line for each address of an
# enabled repository of the distribution. KIND is "direct", or "list" for the
# address of a list of mirrors.
backend_dnf_current() {
  local i
  for i in ${_DNF_CURRENT[@]+"${_DNF_CURRENT[@]}"}; do
    repo_entries "$i"
    dnf_current_section "${_REPO_ID[i]}"
  done
}

# dnf_planned_address ID SOURCES: prints "KIND URL ID" for each address that the
# source settings leave a repository with, one "key=value" line each. Of a key
# that repeats, the last line counts; commented lines do not.
dnf_planned_address() {
  local line key url kind=direct
  local -A value=()
  local -a addresses=()

  while IFS= read -r line; do
    case $line in
      baseurl=* | metalink=* | mirrorlist=*) value[${line%%=*}]=${line#*=} ;;
    esac
  done <<<"$2"

  for key in baseurl metalink mirrorlist; do
    url=${value[$key]-}
    [[ $key != baseurl ]] || url=${url//,/ }
    read -r -a addresses <<<"$url"

    if ((${#addresses[@]} > 0)); then
      for url in "${addresses[@]}"; do
        printf '%s %s %s\n' "$kind" "$(repo_expand "$url")" "$1"
      done
      return 0
    fi

    kind=list
  done
}

# Prints what the chosen sources leave the official repositories with, like
# backend_dnf_current.
backend_dnf_planned() {
  local k

  for ((k = 0; k < ${#_DNF_E_SECTION[@]}; k++)); do
    ((_DNF_E_ENABLED[k] == 0)) || dnf_planned_address "${_DNF_E_ID[k]}" "${_DNF_E_SOURCE[k]}"
  done
}

# Prints the name of the tree that a mirror must carry to serve this system.
backend_dnf_mirror_key() {
  printf '%s' "$_MC_DNF_TREE"
}

# Prints the official address of that tree.
backend_dnf_official_url() {
  printf '%s' "$_MC_DNF_OFFICIAL_URL"
}

# --- planning ----------------------------------------------------------------

# dnf_official_setting KEYS: prints the first active or commented-out "key=value"
# of the section read last whose key matches the pattern KEYS and whose address
# belongs to the project; fails when there is none.
dnf_official_setting() {
  local i line pattern="^($1)\$"
  local commented="^[[:space:]]*[#;][[:space:]]*($1)[[:space:]]*=[[:space:]]*(.*)\$"

  for ((i = 0; i < ${#_REPO_E_KEY[@]}; i++)); do
    [[ ${_REPO_E_KEY[i]} =~ $pattern ]] || continue
    dnf_official_address "${_REPO_E_VALUE[i]}" || continue
    printf '%s=%s' "${_REPO_E_KEY[i]}" "${_REPO_E_VALUE[i]}"
    return 0
  done

  for line in ${_REPO_E_COMMENTS[@]+"${_REPO_E_COMMENTS[@]}"}; do
    [[ $line =~ $commented ]] || continue
    dnf_official_address "${BASH_REMATCH[2]}" || continue

    # The match above was replaced by the one inside url_split.
    [[ $line =~ $commented ]]
    text_trim "${BASH_REMATCH[2]}"
    printf '%s=%s' "${BASH_REMATCH[1]}" "$_TEXT_TRIMMED"
    return 0
  done

  return 1
}

# dnf_official_address URL: succeeds when URL is on a host of the project.
dnf_official_address() {
  url_split "$1" && sources_official_host "$_URL_HOST"
}

# dnf_resolve_entry NUMBER: chooses the source lines of one official section.
dnf_resolve_entry() {
  local k=$1 i id path official base lines list vendor

  i=${_DNF_E_SECTION[k]}
  id=${_REPO_ID[i]}
  read -r _ path official _ <<<"${_DNF_TABLE[$id]}"
  _DNF_E_ID[k]=$id
  _DNF_E_PATH[k]=$path
  repo_entries "$i"

  _DNF_E_ENABLED[k]=0
  if [[ $_MC_OPT_RESET == yes ]]; then
    ! text_contains_word "$_MC_DNF_DEFAULTS $_MC_DNF_OPTIONAL_DEFAULTS" "$id" ||
      _DNF_E_ENABLED[k]=1
  elif repo_enabled; then
    _DNF_E_ENABLED[k]=1
  fi

  # An archived release has a fixed address; otherwise the section's own lines
  # are preferred over the table, so that switching back restores them.
  vendor=''
  if [[ $official == baseurl=* ]]; then
    list=$official
    # A disabled debug or source repository has no reason to change its address.
    if dnf_extra_repository "$id" && ((_DNF_E_ENABLED[k] == 0)); then
      list=$(dnf_official_setting baseurl) || list=$official
    fi
  else
    list=$(dnf_official_setting 'mirrorlist|metalink') || list=$official
    vendor=$(dnf_official_setting baseurl) || vendor=''
  fi

  printf -v lines '%s\n' "$list" ${vendor:+"#$vendor"}
  _DNF_E_OFFICIAL[k]=${lines%$'\n'}
  _DNF_E_SOURCE[k]=${_DNF_E_OFFICIAL[k]}

  # Few mirrors carry debug and source packages, so a disabled repository of that
  # kind has nothing to gain from a switch.
  [[ $_MC_TARGET_KIND != official ]] || return 0
  ! dnf_extra_repository "$id" || ((_DNF_E_ENABLED[k] == 1)) || return 0

  if base=$(target_tree_url "$(dnf_tree "$id")"); then
    printf -v lines '%s\n' "#$list" ${vendor:+"#$vendor"} "baseurl=$base/$path"
    _DNF_E_SOURCE[k]=${lines%$'\n'}
  elif dnf_epel_repository "$id"; then
    ((_DNF_E_ENABLED[k] == 0)) ||
      log_info "[$id] is not on $_MC_TARGET_ID; it keeps the official source"
  else
    die "$_MC_EXIT_PRECHECK" "Mirror $_MC_TARGET_ID does not carry $_MC_DNF_TREE"
  fi
}

# dnf_epel_repository ID: succeeds for the repositories of EPEL, which have a
# tree of their own. A mirror without it, or with an old one, still serves the
# release.
dnf_epel_repository() {
  [[ $1 == epel* ]]
}

# dnf_tree ID: prints the name of the tree that a mirror must carry to serve a
# repository.
dnf_tree() {
  if dnf_epel_repository "$1"; then
    printf epel
  else
    printf '%s' "$_MC_DNF_TREE"
  fi
}

# dnf_extra_repository ID: succeeds for debug and source repositories.
dnf_extra_repository() {
  [[ $1 == *-debuginfo || $1 == *-source || $1 == debuginfo ]]
}

# dnf_refuse_credentials ID FILE: ends the run when the section read last carries
# credentials, which a switch would send to another host.
dnf_refuse_credentials() {
  local key url

  for key in username password sslclientcert sslclientkey; do
    repo_get "$key" || true # a missing setting reads as empty
    [[ -z $_REPO_FOUND ]] ||
      die "$_MC_EXIT_PRECHECK" "[$1] in $2 carries credentials ($key);" \
        "they would be sent to another host"
  done

  for key in baseurl metalink mirrorlist; do
    repo_get "$key" || true
    dnf_addresses "$key=${_REPO_FOUND//$'\n'/ }"
    for url in ${_DNF_ADDRESSES[@]+"${_DNF_ADDRESSES[@]}"}; do
      ! url_split "$url" || [[ -z $_URL_USERINFO ]] ||
        die "$_MC_EXIT_PRECHECK" "[$1] in $2 carries credentials in an address ($key);" \
          "they would be sent to another host"
    done
  done
}

dnf_check_credentials() {
  local i
  for i in ${_DNF_E_SECTION[@]+"${_DNF_E_SECTION[@]}"}; do
    repo_entries "$i"
    dnf_refuse_credentials "${_REPO_ID[i]}" "${_REPO_FILE[i]}"
  done
}

# Adds the default repositories that a reset must bring back.
dnf_restore_defaults() {
  local id file

  for id in $_MC_DNF_DEFAULTS; do
    ! text_contains_word "${_REPO_ID[*]-}" "$id" || continue
    file=/etc/yum.repos.d/${_DNF_TABLE[$id]%% *}
    _REPO_PREAMBLE["$file"]+=''
    _REPO_FILE+=("$file")
    _REPO_ID+=("$id")
    _REPO_HEAD+=('')
    _REPO_BODY+=("[$id]"$'\n')
    _DNF_E_SECTION+=($((${#_REPO_ID[@]} - 1)))
  done
}

backend_dnf_resolve() {
  local k

  target_refuse_apt_options
  [[ $_MC_OPT_RESET != yes ]] || dnf_restore_defaults
  dnf_check_credentials

  for ((k = 0; k < ${#_DNF_E_SECTION[@]}; k++)); do
    dnf_resolve_entry "$k"
  done

  [[ $_MC_ROOT != / ]] || dnf_probe
}

# dnf_local_keys VALUE: succeeds when every key of a gpgkey setting is a file of
# the system.
dnf_local_keys() {
  local key
  local -a keys=()
  read -r -d '' -a keys <<<"${1//,/ }" || true # the input has no NUL terminator
  ((${#keys[@]} > 0)) || return 1
  for key in "${keys[@]}"; do
    [[ $key == file://* ]] || return 1
  done
}

# Prints the settings of the section read last that weaken verification.
dnf_unsafe_settings() {
  local found=() key

  # dnf5 also accepts the longer name.
  for key in gpgcheck pkg_gpgcheck; do
    if repo_get "$key" && ! repo_true "$_REPO_FOUND"; then
      found+=("$key")
    fi
  done

  if repo_get gpgkey && ! dnf_local_keys "$_REPO_FOUND"; then
    found+=(gpgkey)
  fi

  if repo_get sslverify && ! repo_true "$_REPO_FOUND"; then
    found+=(sslverify)
  fi

  ((${#found[@]} == 0)) || text_join ', ' "${found[@]}"
}

# dnf_section_changes NUMBER: succeeds when rebuilding the section would change
# what dnf does.
dnf_section_changes() {
  local k=$1 line wanted='' enabled=0

  repo_entries "${_DNF_E_SECTION[k]}"
  while IFS= read -r line; do
    [[ $line == '#'* ]] || wanted+=${wanted:+$'\n'}$line
  done <<<"${_DNF_E_SOURCE[k]}"

  ! repo_enabled || enabled=1
  dnf_sources
  [[ $_DNF_SOURCES != "$wanted" || $enabled != "${_DNF_E_ENABLED[k]}" || -n $(dnf_unsafe_settings) ]]
}

tpl_dnf_section() {
  cat <<'TPL'
[{{ID}}]
name={{NAME}}
{{SOURCE}}
enabled={{ENABLED}}
gpgcheck=1
gpgkey={{GPGKEY}}
TPL
}

# dnf_render_section NUMBER: prints an official section as the template and the
# remaining settings of the system make it.
dnf_render_section() {
  local k=$1 i id name key fallback unsafe j

  i=${_DNF_E_SECTION[k]}
  id=${_REPO_ID[i]}
  repo_entries "$i"

  name="$_MC_OS_NAME \$releasever - $id"
  ! repo_get name || name=$_REPO_FOUND

  read -r _ _ _ fallback <<<"${_DNF_TABLE[$id]}"
  key=${fallback:-$_MC_DNF_GPGKEY}
  if repo_get gpgkey && dnf_local_keys "$_REPO_FOUND"; then
    key=$_REPO_FOUND
  fi

  unsafe=$(dnf_unsafe_settings)
  [[ -z $unsafe ]] ||
    log_warn "[$id] in ${_REPO_FILE[i]}: settings that weaken verification are replaced ($unsafe)"

  render "$(tpl_dnf_section)" "ID=$id" "NAME=$name" "SOURCE=${_DNF_E_SOURCE[k]}" \
    "ENABLED=${_DNF_E_ENABLED[k]}" "GPGKEY=$key"

  for ((j = 0; j < ${#_REPO_E_KEY[@]}; j++)); do
    case ${_REPO_E_KEY[j]} in
      name | mirrorlist | metalink | baseurl | enabled | gpgcheck | gpgkey) continue ;;
      pkg_gpgcheck | sslverify) repo_true "${_REPO_E_VALUE[j]}" || continue ;;
    esac
    printf '%s\n' "${_REPO_E_RAW[j]}"
  done
}

# dnf_plan_file FILE: plans the new content of a file with official sections, if
# any of them changes.
dnf_plan_file() {
  local path=$1 k i block content changes=no
  local -A official=()

  for ((k = 0; k < ${#_DNF_E_SECTION[@]}; k++)); do
    i=${_DNF_E_SECTION[k]}
    [[ ${_REPO_FILE[i]} == "$path" ]] || continue
    official[$i]=$k
    ! dnf_section_changes "$k" || changes=yes
  done
  [[ $changes == yes ]] || return 0

  content=$(target_header)$'\n'
  block=$(text_squeeze "${_REPO_PREAMBLE[$path]}")
  [[ -z $block ]] || content+=$block$'\n\n'

  for ((i = 0; i < ${#_REPO_ID[@]}; i++)); do
    [[ ${_REPO_FILE[i]} == "$path" ]] || continue
    if [[ -n ${official[$i]+set} ]]; then
      block=$(dnf_render_section "${official[$i]}")
    else
      block=$(text_squeeze "${_REPO_HEAD[i]}${_REPO_BODY[i]}")
    fi

    content+=$block$'\n\n'
  done

  plan_write "$path" "${content%$'\n'}"
}

backend_dnf_plan() {
  local i path
  local -A seen=()

  for i in ${_DNF_E_SECTION[@]+"${_DNF_E_SECTION[@]}"}; do
    path=${_REPO_FILE[i]}
    [[ -z ${seen[$path]+set} ]] || continue
    seen[$path]=yes
    dnf_plan_file "$path"
  done
}

# --- trial and verification --------------------------------------------------

# Prints the ids of the official repositories that the new configuration enables,
# separated by commas.
dnf_enabled_ids() {
  local k found=()
  for ((k = 0; k < ${#_DNF_E_ID[@]}; k++)); do
    ((_DNF_E_ENABLED[k] == 0)) || found+=("${_DNF_E_ID[k]}")
  done
  ((${#found[@]} == 0)) || text_join , "${found[@]}"
}

# dnf_makecache LOG IDS [OPTION...]: downloads the metadata of the named
# repositories only, and fails when any of them cannot be read. Nothing may read
# standard input, which can be the script itself.
dnf_makecache() {
  local log=$1 ids=$2
  shift 2
  local -a command=("$_MC_DNF_COMMAND" "$@" '--disablerepo=*' "--enablerepo=$ids"
    '--setopt=*.skip_if_unavailable=False')

  if [[ $_MC_DNF_COMMAND == yum ]]; then
    # yum trusts its cache even when the address has changed.
    "${command[@]}" clean metadata </dev/null >"$log" 2>&1 || return 1
  else
    command+=(--refresh)
  fi

  "${command[@]}" makecache </dev/null >>"$log" 2>&1
}

# Reads the new repositories into a private directory and cache; the system is not
# touched.
backend_dnf_trial() {
  local dir=$_MC_STAGE/trial ids file i

  ids=$(dnf_enabled_ids)
  [[ -n $ids ]] || return 0
  mkdir -p "$dir/repos" "$dir/cache"

  for file in /etc/yum.repos.d/*.repo; do
    [[ ! -f $file ]] || cp "$file" "$dir/repos/"
  done

  for i in "${_DNF_E_SECTION[@]}"; do
    file=${_REPO_FILE[i]}
    ! plan_has "$file" || cp "$(plan_staged "$file")" "$dir/repos/"
  done

  dnf_makecache "$dir/makecache.log" "$ids" \
    "--setopt=reposdir=$dir/repos" "--setopt=cachedir=$dir/cache" && return 0

  log_excerpt "$dir/makecache.log"
  return 1
}

# Refreshes the managed repositories in place, leaving all others alone, so that a
# broken third-party repository cannot cause a rollback.
backend_dnf_verify() {
  local ids
  ids=$(dnf_enabled_ids)
  [[ -n $ids ]] || return 0
  dnf_makecache "$_MC_STAGE/verify.log" "$ids" && return 0
  log_excerpt "$_MC_STAGE/verify.log"
  return 1
}

# backend_dnf_install PACKAGE...: prints the command that installs packages with
# this package manager, as mirrorctl asks for software that the system lacks.
backend_dnf_install() {
  printf '%s install -y %s' "$_MC_DNF_COMMAND" "$*"
}
