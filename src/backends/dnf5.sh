# shellcheck shell=bash
# The dnf5 backend. It never edits the repository definitions of the
# distribution: every change is a setting in one override file of its own.

# The override file that this tool owns.
_DNF5_OWN=/etc/dnf/repos.override.d/99-mirrorctl.repo

# Indexes among the parsed sections: the definition that dnf5 uses for each
# repository, and the sections of override files in the order they apply.
_DNF5_DEFINITIONS=()
_DNF5_OVERRIDES=()
# One element per official repository: the lines of the override file.
_DNF5_LINES=()
# Definitions that are switched, by index among the parsed sections.
_DNF5_OFFICIAL=()

# dnf5_matches ID PATTERN: succeeds when the section name of an override, which
# may be a glob, applies to a repository.
dnf5_matches() {
  local regex=${2//./[.]}
  regex=${regex//\*/.*}
  regex=${regex//\?/.}
  [[ $1 =~ ^$regex$ ]]
}

# dnf5_load INDEX SCOPE: reads the settings that apply to the repository of a
# definition: those of the definition itself (SCOPE=definition), with the
# overrides of others (SCOPE=base), or with every override (SCOPE=effective).
dnf5_load() {
  local definition=$1 scope=$2 i
  local -a sections=("$definition")

  if [[ $scope != definition ]]; then
    for i in ${_DNF5_OVERRIDES[@]+"${_DNF5_OVERRIDES[@]}"}; do
      [[ $scope == effective || ${_REPO_FILE[i]} != "$_DNF5_OWN" ]] || continue
      ! dnf5_matches "${_REPO_ID[definition]}" "${_REPO_ID[i]}" || sections+=("$i")
    done
  fi

  repo_entries "${sections[@]}"
}

# Sets _DNF_SOURCES to the source settings that are in effect in the section read
# last, one "key=value" line each. An empty value switches a setting off.
dnf5_sources() {
  local key
  _DNF_SOURCES=''
  for key in metalink mirrorlist baseurl; do
    repo_get "$key" || continue
    [[ -z $_REPO_FOUND ]] ||
      _DNF_SOURCES+=${_DNF_SOURCES:+$'\n'}$key=${_REPO_FOUND//$'\n'/ }
  done
}

# Reads the definitions, of which the first one of a repository counts.
dnf5_read_definitions() {
  local prefix=${_MC_ROOT%/} directory file i

  for directory in /etc/yum.repos.d /etc/distro.repos.d /usr/share/dnf5/repos.d; do
    for file in "$prefix$directory"/*.repo; do
      [[ -f $file ]] || continue
      repo_parse "${file#"$prefix"}"
    done
  done

  local -a known=()
  for ((i = 0; i < ${#_REPO_ID[@]}; i++)); do
    ! text_contains_word "${known[*]-}" "${_REPO_ID[i]}" || continue
    known+=("${_REPO_ID[i]}")
    _DNF5_DEFINITIONS+=("$i")
  done
}

# Reads the override files in the order of their names; a file in /etc replaces
# the one of the same name in /usr.
dnf5_read_overrides() {
  local prefix=${_MC_ROOT%/} system=/usr/share/dnf5/repos.override.d
  local local=/etc/dnf/repos.override.d name path first=${#_REPO_ID[@]} i file

  while IFS= read -r name; do
    path=$local/$name
    [[ -f $prefix$path ]] || path=$system/$name
    repo_parse "$path"
  done < <(for file in "$prefix$system"/*.repo "$prefix$local"/*.repo; do
    [[ ! -f $file ]] || printf '%s\n' "${file##*/}"
  done | sort -u)

  for ((i = first; i < ${#_REPO_ID[@]}; i++)); do
    _DNF5_OVERRIDES+=("$i")
  done
}

# dnf5_find ID: prints the index of the definition of a repository.
dnf5_find() {
  local i

  for i in ${_DNF5_DEFINITIONS[@]+"${_DNF5_DEFINITIONS[@]}"}; do
    [[ ${_REPO_ID[i]} != "$1" ]] || {
      printf '%s' "$i"
      return 0
    }
  done

  return 1
}

# dnf5_managed INDEX: succeeds when this tool's own override file chooses the
# sources of a definition, which makes it the tool's to switch back.
dnf5_managed() {
  local i

  for i in ${_DNF5_OVERRIDES[@]+"${_DNF5_OVERRIDES[@]}"}; do
    [[ ${_REPO_FILE[i]} == "$_DNF5_OWN" ]] || continue
    dnf5_matches "${_REPO_ID[$1]}" "${_REPO_ID[i]}" || continue

    repo_entries "$i"
    dnf5_sources
    [[ -z $_DNF_SOURCES ]] || return 0
  done

  return 1
}

# dnf5_classify INDEX ENABLED: succeeds when a definition with an official id is to
# be switched, as dnf_classify decides from its definition and, for
# --replace-url, the overrides of others; or when this tool manages it already.
dnf5_classify() {
  local given
  ! dnf5_managed "$1" || return 0

  dnf5_load "$1" base
  dnf5_sources
  given=$_DNF_SOURCES

  dnf5_load "$1" definition
  dnf5_sources
  dnf_classify "$1" "$given" "$_DNF_SOURCES" "$2"
}

# dnf5_read_repository INDEX: records one repository for the status report.
dnf5_read_repository() {
  local i=$1 id file state=enabled label=kept enabled=yes sources

  id=${_REPO_ID[i]}
  file=${_REPO_FILE[i]}
  dnf5_load "$i" effective
  dnf5_sources
  sources=$_DNF_SOURCES
  repo_enabled || state=disabled enabled=no

  if [[ -n ${_DNF_TABLE[$id]+set} ]] && dnf5_classify "$i" "$enabled"; then
    label=official
    _DNF5_OFFICIAL[i]=yes
  fi

  dnf_entry "$file" "$label" "$state" "$id" "$sources"
}

backend_dnf5_read_state() {
  local id file path official i
  local -a order=()
  dnf_load_vars

  while read -r id file path official; do
    _DNF_TABLE["$id"]="$file $path $official"
    order+=("$id")
  done < <("distro_${_MC_OS_ID}_repos")

  dnf5_read_definitions
  dnf5_read_overrides

  for i in ${_DNF5_DEFINITIONS[@]+"${_DNF5_DEFINITIONS[@]}"}; do
    dnf5_read_repository "$i"
  done

  # Official repositories are handled in the order of the table.
  for id in "${order[@]}"; do
    i=$(dnf5_find "$id") || continue
    [[ -z ${_DNF5_OFFICIAL[i]-} ]] || {
      _DNF_E_SECTION+=("$i")
      _DNF_CURRENT+=("$i")
    }
  done
}

backend_dnf5_report_kept() {
  backend_dnf_report_kept
}

backend_dnf5_has_official() {
  backend_dnf_has_official
}

backend_dnf5_current() {
  local i
  for i in ${_DNF_CURRENT[@]+"${_DNF_CURRENT[@]}"}; do
    dnf5_load "$i" effective
    dnf_current_section "${_REPO_ID[i]}"
  done
}

# Prints what the chosen sources leave the official repositories with, which are
# the settings of their definitions and the overriding ones.
backend_dnf5_planned() {
  local k

  for ((k = 0; k < ${#_DNF_E_SECTION[@]}; k++)); do
    ((_DNF_E_ENABLED[k] == 1)) || continue
    dnf5_load "${_DNF_E_SECTION[k]}" base
    dnf_sources
    dnf_planned_address "${_DNF_E_ID[k]}" "$_DNF_SOURCES"$'\n'"${_DNF_E_SOURCE[k]}"
  done
}

backend_dnf5_mirror_key() {
  backend_dnf_mirror_key
}

backend_dnf5_official_url() {
  backend_dnf_official_url
}

backend_dnf5_speed_release() {
  backend_dnf_speed_release
}

backend_dnf5_speed_data() {
  backend_dnf_speed_data "$1"
}

backend_dnf5_published() {
  backend_dnf_published "$1"
}

# --- planning ----------------------------------------------------------------

# dnf5_later_setting ID KEY: prints the override file that applies after this
# tool's own and sets KEY for a repository; fails when there is none.
dnf5_later_setting() {
  local i

  for i in ${_DNF5_OVERRIDES[@]+"${_DNF5_OVERRIDES[@]}"}; do
    [[ ${_REPO_FILE[i]##*/} > ${_DNF5_OWN##*/} ]] || continue
    dnf5_matches "$1" "${_REPO_ID[i]}" || continue
    repo_entries "$i"
    repo_get "$2" || continue
    printf '%s' "${_REPO_FILE[i]}"
    return 0
  done

  return 1
}

# Ends the run when another override file chooses the sources of an official
# repository: the two would fight over them.
dnf5_check_overrides() {
  local i j key

  for i in ${_DNF_E_SECTION[@]+"${_DNF_E_SECTION[@]}"}; do
    for j in ${_DNF5_OVERRIDES[@]+"${_DNF5_OVERRIDES[@]}"}; do
      [[ ${_REPO_FILE[j]} != "$_DNF5_OWN" ]] || continue
      dnf5_matches "${_REPO_ID[i]}" "${_REPO_ID[j]}" || continue

      repo_entries "$j"
      for key in baseurl metalink mirrorlist; do
        ! repo_get "$key" ||
          die "$_MC_EXIT_PRECHECK" "${_REPO_FILE[j]} sets the sources of [${_REPO_ID[i]}];" \
            "remove that setting ($key) before switching"
      done
    done
  done
}

# Succeeds when every address of the section read last belongs to the project.
dnf5_official_sources() {
  local url
  dnf5_sources
  dnf_addresses "$_DNF_SOURCES"
  for url in ${_DNF_ADDRESSES[@]+"${_DNF_ADDRESSES[@]}"}; do
    dnf_official_address "$url" || return 1
  done
}

# Warns about default repositories without a definition, which an override cannot
# bring back.
dnf5_report_missing() {
  local id
  for id in $_MC_DNF_DEFAULTS; do
    dnf5_find "$id" >/dev/null ||
      log_warn "[$id] has no definition; reinstall the fedora-repos package to restore it"
  done
}

# dnf5_key INDEX: prints the signing key of a repository as its definition names
# it, or that of the release when the definition names no local one.
dnf5_key() {
  local key
  dnf5_load "$1" definition
  key=$_MC_DNF_GPGKEY
  if repo_get gpgkey && dnf_local_keys "$_REPO_FOUND"; then
    key=$_REPO_FOUND
  fi
  printf '%s' "$key"
}

# dnf5_resolve_entry NUMBER: chooses the override lines of one official
# repository, for the chosen target and for the official source.
dnf5_resolve_entry() {
  local k=$1 i id path official base lines

  i=${_DNF_E_SECTION[k]}
  id=${_REPO_ID[i]}
  read -r _ path official <<<"${_DNF_TABLE[$id]}"
  _DNF_E_ID[k]=$id
  _DNF_E_PATH[k]=$path

  _DNF_E_ENABLED[k]=0
  if [[ $_MC_OPT_RESET == yes ]]; then
    ! text_contains_word "$_MC_DNF_DEFAULTS" "$id" || _DNF_E_ENABLED[k]=1
  else
    # Includes the state that an earlier reset wrote into the own file.
    dnf5_load "$i" effective
    ! repo_enabled || _DNF_E_ENABLED[k]=1
  fi

  # The definition needs no override while it points at the project.
  dnf5_load "$i" base
  lines=''
  if ! dnf5_official_sources; then
    lines=$official$'\n'
    ! repo_get mirrorlist || lines+=mirrorlist=$'\n'
    lines+=baseurl=
  fi
  _DNF_E_OFFICIAL[k]=$lines

  # Few mirrors carry debug and source packages, so a disabled repository of that
  # kind has nothing to gain from a switch.
  if [[ $_MC_TARGET_KIND != official ]] &&
    { ! dnf_extra_repository "$id" || ((_DNF_E_ENABLED[k] == 1)); }; then
    base=$(target_tree_url "$_MC_DNF_TREE") ||
      die "$_MC_EXIT_PRECHECK" "Mirror $_MC_TARGET_ID does not carry $_MC_DNF_TREE"
    lines=metalink=$'\n'
    ! repo_get mirrorlist || lines+=mirrorlist=$'\n'
    lines+=baseurl=$base/$path
  fi

  _DNF_E_SOURCE[k]=$lines
}

backend_dnf5_resolve() {
  local k i

  target_refuse_apt_options
  [[ $_MC_OPT_RESET != yes ]] || dnf5_report_missing
  dnf5_check_overrides

  for i in ${_DNF_E_SECTION[@]+"${_DNF_E_SECTION[@]}"}; do
    dnf5_load "$i" base
    dnf_refuse_credentials "${_REPO_ID[i]}" "${_REPO_FILE[i]}"
  done

  for ((k = 0; k < ${#_DNF_E_SECTION[@]}; k++)); do
    dnf5_resolve_entry "$k"
  done

  [[ $_MC_ROOT != / ]] || dnf_probe
}

# dnf5_override NUMBER: sets the override lines of one official repository: its
# sources, a state that differs from the rest of the system, and verification
# that the rest of the system weakens.
dnf5_override() {
  local k=$1 i id enabled=0 lines unsafe key line later

  i=${_DNF_E_SECTION[k]}
  id=${_REPO_ID[i]}

  dnf5_load "$i" base
  lines=${_DNF_E_SOURCE[k]}
  ! repo_enabled || enabled=1
  [[ $enabled == "${_DNF_E_ENABLED[k]}" ]] ||
    lines+=${lines:+$'\n'}enabled=${_DNF_E_ENABLED[k]}

  unsafe=$(dnf_unsafe_settings)
  if [[ -n $unsafe ]]; then
    log_warn "[$id]: settings that weaken verification are overridden ($unsafe)"

    for key in ${unsafe//,/}; do
      case $key in
        gpgkey) line=gpgkey=$(dnf5_key "$i") ;;
        *) line=$key=1 ;;
      esac

      lines+=${lines:+$'\n'}$line
    done
  fi

  while IFS= read -r line; do
    [[ -n $line ]] || continue
    ! later=$(dnf5_later_setting "$id" "${line%%=*}") ||
      die "$_MC_EXIT_PRECHECK" "$later overrides ${line%%=*} of [$id] after $_DNF5_OWN;" \
        "remove that setting before switching"
  done <<<"$lines"

  _DNF5_LINES[k]=$lines
}

backend_dnf5_plan() {
  local k content='' header

  for ((k = 0; k < ${#_DNF_E_SECTION[@]}; k++)); do
    dnf5_override "$k"
    [[ -z ${_DNF5_LINES[k]} ]] ||
      content+=$'\n'"[${_DNF_E_ID[k]}]"$'\n'${_DNF5_LINES[k]}$'\n'
  done

  if [[ -z $content ]]; then
    plan_delete "$_DNF5_OWN"
    return 0
  fi

  header=$(target_header)
  # The first section follows the header without a blank line.
  plan_write "$_DNF5_OWN" "$header$content"
}

# --- trial and verification --------------------------------------------------

# dnf5_trial_options NUMBER: prints the command line options that give dnf5 the
# new settings of one repository, one per line. Options take no variables.
dnf5_trial_options() {
  local k=$1 id key value line

  id=${_DNF_E_ID[k]}
  dnf5_load "${_DNF_E_SECTION[k]}" base

  for key in metalink mirrorlist baseurl; do
    repo_get "$key" || true # a missing setting reads as empty
    value=$_REPO_FOUND

    while IFS= read -r line; do
      [[ $line != "$key="* ]] || value=${line#*=}
    done <<<"${_DNF5_LINES[k]}"

    printf -- '--setopt=%s.%s=%s\n' "$id" "$key" "$(repo_expand "${value//$'\n'/ }")"
  done

  while IFS= read -r line; do
    case $line in
      '' | metalink=* | mirrorlist=* | baseurl=* | enabled=*) ;;
      *) printf -- '--setopt=%s.%s\n' "$id" "$(repo_expand "$line")" ;;
    esac
  done <<<"${_DNF5_LINES[k]}"
}

# dnf5_makecache LOG IDS [OPTION...]: downloads the metadata of the named
# repositories only, and fails when any of them cannot be read.
dnf5_makecache() {
  local log=$1 ids=$2
  shift 2
  "$_MC_DNF_COMMAND" "$@" "--repo=$ids" '--setopt=*.skip_if_unavailable=False' \
    --refresh makecache </dev/null >"$log" 2>&1 && return 0
  log_excerpt "$log"
  return 1
}

# Reads the new sources with a private cache; the system is not touched.
backend_dnf5_trial() {
  local dir=$_MC_STAGE/trial ids k line
  local -a options=()

  ids=$(dnf_enabled_ids)
  [[ -n $ids ]] || return 0
  mkdir -p "$dir/cache"

  for ((k = 0; k < ${#_DNF_E_SECTION[@]}; k++)); do
    ((_DNF_E_ENABLED[k] == 1)) || continue
    while IFS= read -r line; do
      options+=("$line")
    done < <(dnf5_trial_options "$k")
  done

  dnf5_makecache "$dir/makecache.log" "$ids" "${options[@]}" "--setopt=cachedir=$dir/cache"
}

backend_dnf5_verify() {
  local ids
  ids=$(dnf_enabled_ids)
  [[ -n $ids ]] || return 0
  dnf5_makecache "$_MC_STAGE/verify.log" "$ids"
}

# backend_dnf5_install PACKAGE...: prints the command that installs packages with
# this package manager, as mirrorctl asks for software that the system lacks.
backend_dnf5_install() {
  printf '%s install -y %s' "$_MC_DNF_COMMAND" "$*"
}
