# shellcheck shell=bash
# Backend for apt (Debian and Ubuntu).
#
# Reading splits every source file into official entries and content to keep. The
# plan rebuilds the official entries from templates, in the format of the file they
# came from, and appends the kept content unchanged.

# Official entries as parallel arrays, one element per type and suite.
_APT_E_FILE=()
_APT_E_TYPE=()
_APT_E_URI=()
_APT_E_SUITE=()
_APT_E_COMPS=()
_APT_E_KIND=()
# Signed-By value; empty when the source does not set it.
_APT_E_SIGNED=()
# Further options: "key=value ..." in .list files, "Field: value" lines in
# .sources files.
_APT_E_OPTIONS=()
# Address chosen for the entry by the plan.
_APT_E_NEW_URI=()
# Files that hold official entries, in the order apt reads them.
_APT_FILES=()
# Content of those files that is not an official entry.
declare -gA _APT_KEPT=()
# Files from which --reset discards lines that apt cannot read.
declare -gA _APT_DIRTY=()
# Generated content of each file without the kept content; used for trials.
declare -gA _APT_MANAGED=()
# Entries that were kept although they have the layout of an official source at an
# unrecognized address, as "URI SUITE".
_APT_LOOKALIKES=()
# Addresses in use, as "URI SUITE": those of the active entries that are official
# or have the layout of an official source.
_APT_CURRENT=()
# Active entries of all files in reading order, for the status report.
# Kind of the source matched by the last apt_classify call.
_APT_KIND=''

# --- reading -----------------------------------------------------------------

# apt_suite_kind SUITE: sets _APT_KIND for a suite of this release; fails for
# suites of other releases.
apt_suite_kind() {
  local codename=$_MC_APT_CODENAME

  case $1 in
    "$codename" | "$codename-updates" | "$codename-backports" | "$codename-backports-sloppy" | \
      "$codename-proposed" | "$codename-proposed-updates")
      _APT_KIND=main
      ;;
    "$codename-security" | "$codename/updates" | "$codename-security/updates")
      _APT_KIND=security
      ;;
    *) return 1 ;;
  esac
}

# apt_mirror_list URL: prints the addresses in the file that a "mirror+file:"
# source names, one per line; fails when there is no such file.
apt_mirror_list() {
  local path=${1#mirror+file:} url _

  while [[ $path == //* ]]; do
    path=${path#/}
  done

  [[ -f $(fs_path "$path") ]] || return 1
  while read -r url _ || [[ -n $url ]]; do
    [[ -z $url || $url == '#'* ]] || printf '%s\n' "$url"
  done <"$(fs_path "$path")"
}

# apt_classify_mirror_list URL KIND: classifies a "mirror+file:" source by the
# addresses in the file it names; it is official only when all of them are.
apt_classify_mirror_list() {
  local addresses url result=1

  addresses=$(apt_mirror_list "$1") || return 1
  while IFS= read -r url; do
    [[ -n $url ]] || continue
    [[ $url != mirror* ]] || return 1
    apt_classify_url "$url" "$2" || return
    result=0
  done <<<"$addresses"

  return "$result"
}

# apt_classify_url URL KIND: returns 0 when URL is a recognized official source of
# KIND or named by --replace-url, 2 when it is only laid out like one, and 1
# otherwise.
apt_classify_url() {
  if [[ $1 == mirror+file:* ]]; then
    ! target_replaces "$1" || return 0
    apt_classify_mirror_list "$1" "$2"
    return
  fi

  url_split "$1" || return 1
  case $_URL_SCHEME in
    http | https | ftp) ;;
    *) return 1 ;;
  esac

  ! target_replaces "$1" || return 0
  ! sources_recognizes_tree "$_URL_HOST" "$_URL_PATH" "$2" || return 0
  sources_distro looks_official "$_URL_HOST" "$_URL_PATH" "$2" || return 1
  return 2
}

# apt_classify URI SUITE COMPONENTS SIGNED_BY: sets _APT_KIND and returns like
# apt_classify_url. Suite, components, and key must be official ones too.
apt_classify() {
  local uri=$1 suite=$2 signed=$4 component
  local -a components=()

  apt_suite_kind "$suite" || return 1
  read -r -a components <<<"$3"
  ((${#components[@]} > 0)) || return 1

  for component in "${components[@]}"; do
    text_contains_word "$_MC_APT_COMPONENTS" "$component" || return 1
  done

  [[ -z $signed ]] || text_contains_word "$_MC_APT_KEYRINGS" "$signed" || return 1
  apt_classify_url "$uri" "$_APT_KIND"
}

# apt_add_entry FILE TYPE URI SUITE COMPONENTS KIND SIGNED_BY OPTIONS
apt_add_entry() {
  _APT_E_FILE+=("$1")
  _APT_E_TYPE+=("$2")
  _APT_E_URI+=("$3")
  _APT_E_SUITE+=("$4")
  _APT_E_COMPS+=("$5")
  _APT_E_KIND+=("$6")
  _APT_E_SIGNED+=("$7")
  _APT_E_OPTIONS+=("$8")
}

# apt_list FILE LABEL TYPE URI SUITE COMPONENTS: records an active entry for the
# status report. A list of mirrors in a file is provided by who runs its first
# address.
apt_list() {
  local name=$5 url=$4 addresses

  [[ $3 != deb-src ]] || name+=' (source)'
  if [[ $4 == mirror+file:* ]] && addresses=$(apt_mirror_list "$4"); then
    url=${addresses%%$'\n'*}
  fi

  entry_add "$1" "$2" enabled "$name" "$4" "$6" "$url"
}

# apt_unsafe_option NAME: succeeds for options that weaken verification; official
# entries get the template defaults instead.
apt_unsafe_option() {
  case ${1,,} in
    trusted | allow-insecure | allow-weak | allow-downgrade-to-insecure | \
      check-valid-until | check-date | valid-until-min | valid-until-max) return 0 ;;
    *) return 1 ;;
  esac
}

# apt_parse_paragraph FILE PARAGRAPH: reads one stanza of a .sources file.
apt_parse_paragraph() {
  local path=$1 paragraph=$2 line name='' value options='' only_marker=yes
  local -A field=()
  local -a names=() types=() uris=() suites=()

  while IFS= read -r line; do
    case $line in
      '# Managed by mirrorctl'*) continue ;;
      '#'*)
        only_marker=no
        continue
        ;;
      [[:space:]]*)
        only_marker=no
        if [[ -n $name ]]; then
          text_trim "$line"
          field[$name]+=" $_TEXT_TRIMMED"
        fi
        ;;
      *:*)
        only_marker=no
        name=${line%%:*}
        names+=("$name")
        name=${name,,}
        text_trim "${line#*:}"
        field[$name]=$_TEXT_TRIMMED
        ;;
      *) only_marker=no ;;
    esac
  done <<<"${paragraph%$'\n'}"

  [[ $only_marker == no ]] || return 0
  if ((${#names[@]} == 0)); then
    apt_keep_stanza "$path" "$paragraph"
    return 0
  fi

  case ${field[enabled]-yes} in
    no | false | off | 0)
      apt_keep_stanza "$path" "$paragraph"
      return 0
      ;;
  esac

  read -r -a types <<<"${field[types]-}"
  read -r -a uris <<<"${field[uris]-}"
  read -r -a suites <<<"${field[suites]-}"
  if ((${#types[@]} == 0 || ${#uris[@]} == 0 || ${#suites[@]} == 0)); then
    apt_keep_invalid "$path" "$paragraph"$'\n\n'
    return 0
  fi

  # The address and suite that keep the stanza, which a warning may name.
  local uri suite type label status=0 stopped=''
  local -a kinds=()

  for suite in "${suites[@]}"; do
    for uri in "${uris[@]}"; do
      apt_classify "$uri" "$suite" "${field[components]-}" "${field['signed-by']-}" || status=$?
      ((status == 0)) || {
        stopped="$uri $suite"
        break 2
      }
    done

    kinds+=("$_APT_KIND")
  done

  label=official
  ((status == 0)) || label=kept

  for type in "${types[@]}"; do
    for uri in "${uris[@]}"; do
      for suite in "${suites[@]}"; do
        apt_list "$path" "$label" "$type" "$uri" "$suite" "${field[components]-}"
        ((status == 1)) || _APT_CURRENT+=("$uri $suite")
      done
    done
  done

  if ((status != 0)); then
    ((status != 2)) || _APT_LOOKALIKES+=("$stopped")
    apt_keep_stanza "$path" "$paragraph"
    return 0
  fi

  for name in "${names[@]}"; do
    case ${name,,} in
      types | uris | suites | components | signed-by | enabled) continue ;;
    esac

    apt_unsafe_option "$name" && continue
    value=${field[${name,,}]}
    options+="$name: $value"$'\n'
  done

  local i
  for type in "${types[@]}"; do
    for ((i = 0; i < ${#suites[@]}; i++)); do
      apt_add_entry "$path" "$type" "${uris[0]}" "${suites[i]}" "${field[components]}" \
        "${kinds[i]}" "${field['signed-by']-}" "$options"
    done
  done
}

# apt_keep FILE TEXT: keeps TEXT in FILE.
apt_keep() {
  _APT_KEPT[$1]+=$2
}

# apt_keep_stanza FILE PARAGRAPH: keeps a stanza of a .sources file. The blank line
# after it keeps it apart from the next one.
apt_keep_stanza() {
  apt_keep "$1" "$2"$'\n\n'
}

# apt_keep_invalid FILE TEXT: handles TEXT that apt cannot read. It stays unless
# the sources are being reset.
apt_keep_invalid() {
  if [[ $_MC_OPT_RESET == yes ]]; then
    _APT_DIRTY[$1]=yes
  else
    apt_keep "$1" "$2"
  fi
}

apt_parse_sources() {
  local path=$1 line paragraph=''

  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line =~ ^[[:space:]]*$ ]]; then
      [[ -z $paragraph ]] || apt_parse_paragraph "$path" "${paragraph%$'\n'}"
      paragraph=''
    else
      paragraph+=$line$'\n'
    fi
  done <"$(fs_path "$path")"

  [[ -z $paragraph ]] || apt_parse_paragraph "$path" "${paragraph%$'\n'}"
}

# apt_split_line LINE: splits a one-line entry into the _APT_L_ variables; fails
# when LINE is not an entry.
apt_split_line() {
  local rest=${1%%#*} option name
  # The name of a disc holds spaces, inside brackets.
  local disc='^[[:space:]]*(cdrom:\[[^]]*\][^[:space:]]*)(.*)$'
  local -a list=()

  _APT_L_SIGNED=''
  _APT_L_OPTIONS=''

  read -r _APT_L_TYPE rest <<<"$rest"
  [[ $_APT_L_TYPE == deb || $_APT_L_TYPE == deb-src ]] || return 1

  if [[ $rest == '['* ]]; then
    [[ $rest == *']'* ]] || return 1
    option=${rest#'['}
    read -r -a list <<<"${option%%']'*}"
    rest=${rest#*']'}
  fi

  if [[ $rest =~ $disc ]]; then
    _APT_L_URI=${BASH_REMATCH[1]}
    read -r _APT_L_SUITE _APT_L_COMPS <<<"${BASH_REMATCH[2]}"
  else
    read -r _APT_L_URI _APT_L_SUITE _APT_L_COMPS <<<"$rest"
  fi

  for option in ${list[@]+"${list[@]}"}; do
    # An option may add to or remove from a default with "+=" and "-=".
    name=${option%%=*}
    name=${name%[-+]}

    if [[ $name == signed-by ]]; then
      _APT_L_SIGNED=${option#*=}
    elif ! apt_unsafe_option "$name"; then
      _APT_L_OPTIONS+="${_APT_L_OPTIONS:+ }$option"
    fi
  done
}

# Classifies the entry that apt_split_line found; returns like apt_classify.
apt_classify_line() {
  apt_classify "$_APT_L_URI" "$_APT_L_SUITE" "$_APT_L_COMPS" "$_APT_L_SIGNED"
}

# apt_parse_line FILE LINE: records the entry on a line of a .list file. Returns 1
# for an entry that is not official, and 2 when the line is not an entry.
apt_parse_line() {
  local path=$1 status=0

  apt_split_line "$2" || return 2
  apt_classify_line || status=$?
  ((status == 1)) || _APT_CURRENT+=("$_APT_L_URI $_APT_L_SUITE")

  if ((status != 0)); then
    apt_list "$path" kept "$_APT_L_TYPE" "$_APT_L_URI" "$_APT_L_SUITE" "$_APT_L_COMPS"
    ((status != 2)) || _APT_LOOKALIKES+=("$_APT_L_URI $_APT_L_SUITE")
    return 1
  fi

  apt_list "$path" official "$_APT_L_TYPE" "$_APT_L_URI" "$_APT_L_SUITE" "$_APT_L_COMPS"
  apt_add_entry "$path" "$_APT_L_TYPE" "$_APT_L_URI" "$_APT_L_SUITE" "$_APT_L_COMPS" \
    "$_APT_KIND" "$_APT_L_SIGNED" "$_APT_L_OPTIONS"
}

# apt_disabled_entry LINE: succeeds when the comment LINE holds an official entry
# that was commented out.
apt_disabled_entry() {
  local line=${1#"${1%%[![:space:]#]*}"}
  apt_split_line "$line" && apt_classify_line
}

# Reads a .list file. The template replaces official entries together with their
# commented-out forms and the comments directly above either; everything else is
# kept.
apt_parse_list() {
  local path=$1 line comments='' comment='^[[:space:]]*#' status

  while IFS= read -r line || [[ -n $line ]]; do
    case $line in
      '# Managed by mirrorctl'*) continue ;;
    esac

    if [[ $line =~ $comment ]]; then
      if apt_disabled_entry "$line"; then
        comments=''
      else
        comments+=$line$'\n'
      fi
      continue
    fi

    if [[ $line =~ ^[[:space:]]*$ ]]; then
      apt_keep "$path" "$comments$line"$'\n'
    else
      status=0
      apt_parse_line "$path" "$line" || status=$?
      case $status in
        1) apt_keep "$path" "$comments$line"$'\n' ;;
        2)
          apt_keep "$path" "$comments"
          apt_keep_invalid "$path" "$line"$'\n'
          ;;
      esac
    fi

    comments=''
  done <"$(fs_path "$path")"

  apt_keep "$path" "$comments"
}

# apt_read_file FILE: parses one source file and records it when it holds official
# entries.
apt_read_file() {
  local path=$1 before=${#_APT_E_FILE[@]}

  _APT_KEPT[$path]=''
  case $path in
    *.list) apt_parse_list "$path" ;;
    *.sources) apt_parse_sources "$path" ;;
  esac

  if ((${#_APT_E_FILE[@]} > before)) || [[ -n ${_APT_DIRTY[$path]-} ]]; then
    _APT_FILES+=("$path")
  fi
}

backend_apt_read_state() {
  local file prefix=${_MC_ROOT%/}
  [[ ! -f $(fs_path /etc/apt/sources.list) ]] || apt_read_file /etc/apt/sources.list
  for file in "$prefix"/etc/apt/sources.list.d/*.list "$prefix"/etc/apt/sources.list.d/*.sources; do
    [[ -f $file ]] || continue
    apt_read_file "${file#"$prefix"}"
  done
}

# Warns about entries that stay although they look like official sources.
backend_apt_report_kept() {
  local entry url
  for entry in ${_APT_LOOKALIKES[@]+"${_APT_LOOKALIKES[@]}"}; do
    url=${entry%% *}
    log_warn "kept $(url_redact "$url") ${entry#* }: $(sources_unrecognized "$url")"
  done
}

# Prints the name of the tree that a mirror must carry to serve this system.
backend_apt_mirror_key() {
  "distro_${_MC_OS_ID}_tree" main ''
}

# Prints the official address of that tree.
backend_apt_official_url() {
  local url
  url=$("distro_${_MC_OS_ID}_official_url" "$(backend_apt_mirror_key)" main)
  printf '%s' "${url%/}"
}

# Prints the file of that tree that shows the age of a mirror.
backend_apt_speed_release() {
  printf 'dists/%s/InRelease' "$_MC_APT_CODENAME"
}

# Prints the file of that tree that speed tests download.
backend_apt_speed_data() {
  printf 'dists/%s/main/binary-%s/Packages.xz' "$_MC_APT_CODENAME" "$_MC_ARCH"
}

backend_apt_has_official() {
  ((${#_APT_E_FILE[@]} > 0))
}

# Prints the sources in use, one "KIND URL NAME" line for each address of an
# enabled official repository. KIND is "direct", or "list" for the address of a
# list of mirrors.
backend_apt_current() {
  local entry uri suite addresses url

  for entry in ${_APT_CURRENT[@]+"${_APT_CURRENT[@]}"}; do
    read -r uri suite <<<"$entry"
    addresses=$uri
    [[ $uri != mirror+file:* ]] || addresses=$(apt_mirror_list "$uri") || continue

    while IFS= read -r url; do
      printf 'direct %s %s\n' "$url" "$suite"
    done <<<"$addresses"
  done
}

# Prints what the chosen addresses leave the official repositories with, like
# backend_apt_current.
backend_apt_planned() {
  local i url addresses

  for ((i = 0; i < ${#_APT_E_FILE[@]}; i++)); do
    url=${_APT_E_NEW_URI[i]}
    if [[ $url == mirror+file:* ]]; then
      addresses=$(apt_mirror_list "$url") || continue
      url=${addresses%%$'\n'*}
    fi

    printf 'direct %s %s\n' "$url" "${_APT_E_SUITE[i]}"
  done
}

# --- planning ----------------------------------------------------------------

# apt_target_uri KIND URL: prints the address that replaces URL, an official
# source of KIND. Security updates stay official when a mirror lacks them, and so
# does every tree that a custom URL does not name.
apt_target_uri() {
  local kind=$1 tree
  tree=$("distro_${_MC_OS_ID}_tree" "$kind" "$2")

  if [[ $kind == security && -n $_MC_OPT_SECURITY && $_MC_OPT_SECURITY != official ]]; then
    printf '%s' "$_MC_OPT_SECURITY"
    return
  fi

  if [[ $_MC_TARGET_KIND != official && ($kind != security || $_MC_OPT_SECURITY != official) ]]; then
    target_tree_url "$tree" && return 0
    [[ $kind == security || $_MC_TARGET_KIND == url ]] ||
      die "$_MC_EXIT_PRECHECK" "Mirror $_MC_TARGET_ID does not carry $tree"
  fi

  "distro_${_MC_OS_ID}_official_url" "$tree" "$kind"
}

# apt_union COMPONENTS COMPONENTS: prints both lists as one, in the order of
# first appearance.
apt_union() {
  local component merged=''
  local -a components=()
  read -r -a components <<<"$1 $2"
  for component in ${components[@]+"${components[@]}"}; do
    text_contains_word "$merged" "$component" || merged+="${merged:+ }$component"
  done
  printf '%s' "$merged"
}

# Fills _APT_R_* with the entries of one file, merging lines that name the same
# source, so that a suite split over several lines becomes one record.
apt_merge_records() {
  local path=$1 i key r
  local -A index=()

  _APT_R_TYPE=()
  _APT_R_URI=()
  _APT_R_SUITE=()
  _APT_R_COMPS=()
  _APT_R_SIGNED=()
  _APT_R_OPTIONS=()

  for ((i = 0; i < ${#_APT_E_FILE[@]}; i++)); do
    [[ ${_APT_E_FILE[i]} == "$path" ]] || continue
    key="${_APT_E_TYPE[i]}|${_APT_E_NEW_URI[i]}|${_APT_E_SUITE[i]}|${_APT_E_SIGNED[i]}|${_APT_E_OPTIONS[i]}"

    if [[ -n ${index[$key]+set} ]]; then
      r=${index[$key]}
      _APT_R_COMPS[r]=$(apt_union "${_APT_R_COMPS[r]}" "${_APT_E_COMPS[i]}")
      continue
    fi

    index[$key]=${#_APT_R_TYPE[@]}
    _APT_R_TYPE+=("${_APT_E_TYPE[i]}")
    _APT_R_URI+=("${_APT_E_NEW_URI[i]}")
    _APT_R_SUITE+=("${_APT_E_SUITE[i]}")
    _APT_R_COMPS+=("$(apt_union "${_APT_E_COMPS[i]}" '')")
    _APT_R_SIGNED+=("${_APT_E_SIGNED[i]}")
    _APT_R_OPTIONS+=("${_APT_E_OPTIONS[i]}")
  done
}

tpl_apt_stanza() {
  cat <<'TPL'
Types: {{TYPES}}
URIs: {{URI}}
Suites: {{SUITES}}
Components: {{COMPONENTS}}
Signed-By: {{SIGNED_BY}}
TPL
}

tpl_apt_line() {
  cat <<'TPL'
{{TYPE}} {{OPTIONS}}{{URI}} {{SUITE}} {{COMPONENTS}}
TPL
}

# Prints one line for each of the merged records.
apt_render_list() {
  local r options
  for ((r = 0; r < ${#_APT_R_TYPE[@]}; r++)); do
    options=${_APT_R_SIGNED[r]:+signed-by=${_APT_R_SIGNED[r]}}
    options+=${_APT_R_OPTIONS[r]:+${options:+ }${_APT_R_OPTIONS[r]}}
    render "$(tpl_apt_line)" "TYPE=${_APT_R_TYPE[r]}" "OPTIONS=${options:+[$options] }" \
      "URI=${_APT_R_URI[r]}" "SUITE=${_APT_R_SUITE[r]}" "COMPONENTS=${_APT_R_COMPS[r]}"
  done
}

# Prints the stanzas for the merged records. Types with identical content share a
# stanza, and so do suites.
apt_render_sources() {
  local r s g key
  local -A pair=() group=()
  local -a pair_record=() pair_types=() group_pair=() group_suites=()

  for ((r = 0; r < ${#_APT_R_TYPE[@]}; r++)); do
    key="${_APT_R_URI[r]}|${_APT_R_SUITE[r]}|${_APT_R_COMPS[r]}|${_APT_R_SIGNED[r]}|${_APT_R_OPTIONS[r]}"
    if [[ -n ${pair[$key]+set} ]]; then
      s=${pair[$key]}
      pair_types[s]+=" ${_APT_R_TYPE[r]}"
    else
      pair[$key]=${#pair_record[@]}
      pair_record+=("$r")
      pair_types+=("${_APT_R_TYPE[r]}")
    fi
  done

  for ((s = 0; s < ${#pair_record[@]}; s++)); do
    r=${pair_record[s]}
    key="${pair_types[s]}|${_APT_R_URI[r]}|${_APT_R_COMPS[r]}|${_APT_R_SIGNED[r]}|${_APT_R_OPTIONS[r]}"
    if [[ -n ${group[$key]+set} ]]; then
      g=${group[$key]}
      group_suites[g]+=" ${_APT_R_SUITE[r]}"
    else
      group[$key]=${#group_pair[@]}
      group_pair+=("$s")
      group_suites+=("${_APT_R_SUITE[r]}")
    fi
  done

  for ((g = 0; g < ${#group_pair[@]}; g++)); do
    s=${group_pair[g]}
    r=${pair_record[s]}

    ((g == 0)) || printf '\n'
    render "$(tpl_apt_stanza)" "TYPES=${pair_types[s]}" "URI=${_APT_R_URI[r]}" \
      "SUITES=${group_suites[g]}" "COMPONENTS=${_APT_R_COMPS[r]}" \
      "SIGNED_BY=${_APT_R_SIGNED[r]:-$_MC_APT_KEYRING}"
    printf '%s' "${_APT_R_OPTIONS[r]}"
  done
}

# apt_render_file FILE: prints the generated content of FILE.
apt_render_file() {
  apt_merge_records "$1"
  target_header
  printf '\n'
  case $1 in
    *.list) apt_render_list ;;
    *.sources) apt_render_sources ;;
  esac
}

# Replaces the official entries that were read with those of a fresh
# installation, in the file where the release puts them.
apt_reset_entries() {
  local kind suite components tree path listed=no

  _APT_E_FILE=()
  _APT_E_TYPE=()
  _APT_E_URI=()
  _APT_E_SUITE=()
  _APT_E_COMPS=()
  _APT_E_KIND=()
  _APT_E_SIGNED=()
  _APT_E_OPTIONS=()

  while read -r kind suite components; do
    tree=$("distro_${_MC_OS_ID}_tree" "$kind" '')
    apt_add_entry "$_MC_APT_DEFAULT_FILE" deb \
      "$("distro_${_MC_OS_ID}_official_url" "$tree" "$kind")" \
      "$suite" "$components" "$kind" '' ''
  done < <("distro_${_MC_OS_ID}_default_entries")

  for path in ${_APT_FILES[@]+"${_APT_FILES[@]}"}; do
    [[ $path != "$_MC_APT_DEFAULT_FILE" ]] || listed=yes
  done

  [[ $listed == yes ]] || _APT_FILES+=("$_MC_APT_DEFAULT_FILE")
}

# apt_has_entries FILE: succeeds when the plan puts official entries into FILE.
apt_has_entries() {
  local file
  for file in ${_APT_E_FILE[@]+"${_APT_E_FILE[@]}"}; do
    [[ $file != "$1" ]] || return 0
  done
  return 1
}

tpl_apt_cloud_init() {
  cat <<'TPL'
# Managed by mirrorctl: keeps cloud-init from replacing the apt sources.
apt:
  preserve_sources_list: true
TPL
}

# cloud-init writes the apt sources when a new instance first boots. Warns about
# it, and plans to turn that off if the user agrees to it specifically; --yes
# does not cover changing the settings of another program.
apt_plan_cloud_init() {
  local file prefix=${_MC_ROOT%/} line

  [[ -f $(fs_path /etc/cloud/cloud.cfg) ]] || return 0

  for file in "$prefix"/etc/cloud/cloud.cfg "$prefix"/etc/cloud/cloud.cfg.d/*.cfg; do
    [[ -f $file ]] || continue
    while IFS= read -r line || [[ -n $line ]]; do
      [[ $line =~ ^[[:space:]]*(apt_)?preserve_sources_list:[[:space:]]*([A-Za-z]+) ]] || continue
      [[ ${BASH_REMATCH[2],,} == true ]] ||
        log_warn "cloud-init is set to replace the apt sources of new instances (${file#"$prefix"})"
      return 0
    done <"$file"
  done

  log_warn "cloud-init may replace the apt sources when a new instance first boots"
  if [[ $_MC_OPT_DRY_RUN == yes || $_MC_OPT_YES == yes || ! -d $(fs_path /etc/cloud/cloud.cfg.d) ]]; then
    return 0
  fi

  if ui_confirm "Also tell cloud-init to keep these sources?"; then
    plan_write /etc/cloud/cloud.cfg.d/99-mirrorctl-preserve-apt.cfg "$(tpl_apt_cloud_init)"$'\n'
  fi
}

# Chooses the new address of every official entry and, on the running system,
# checks that it serves the entry.
backend_apt_resolve() {
  local i

  [[ $_MC_OPT_RESET != yes ]] || apt_reset_entries

  _APT_E_NEW_URI=()
  for ((i = 0; i < ${#_APT_E_FILE[@]}; i++)); do
    ! url_split "${_APT_E_URI[i]}" || [[ -z $_URL_USERINFO ]] ||
      die "$_MC_EXIT_PRECHECK" "The official source on $_URL_HOST carries credentials; they would be sent to another host"
    _APT_E_NEW_URI+=("$(apt_target_uri "${_APT_E_KIND[i]}" "${_APT_E_URI[i]}")")
  done

  [[ $_MC_ROOT != / ]] || apt_probe
}

backend_apt_plan() {
  local path managed kept
  local -a managed_files=()

  for path in ${_APT_FILES[@]+"${_APT_FILES[@]}"}; do
    kept=$(text_squeeze "${_APT_KEPT[$path]-}")
    if apt_has_entries "$path"; then
      managed_files+=("$path")
      managed=$(apt_render_file "$path")$'\n'
      _APT_MANAGED[$path]=$managed
      plan_write "$path" "$managed${kept:+$'\n'$kept$'\n'}"
    elif [[ -z $kept && $path == */sources.list.d/* ]]; then
      plan_delete "$path"
    else
      plan_write "$path" "${kept:+$kept$'\n'}"
    fi
  done

  # Only these files are tried and verified.
  _APT_FILES=(${managed_files[@]+"${managed_files[@]}"})
  plan_is_empty || apt_plan_cloud_init
}

# --- trial and verification --------------------------------------------------

# apt_update LOG [OPTION...]: runs "apt-get update" and fails when any source
# could not be refreshed.
apt_update() {
  local log=$1 line
  shift

  apt-get update -o APT::Update::Error-Mode=any "$@" >"$log" 2>&1 || return 1

  # apt before 2.0 ignores Error-Mode and only warns about failed downloads.
  while IFS= read -r line; do
    case $line in
      'E: '* | 'Err:'* | 'W: Failed to fetch '*) return 1 ;;
    esac
  done <"$log"
}

# apt_show_failure LOG: prints the lines of an update log that explain a failure.
apt_show_failure() {
  local line
  while IFS= read -r line; do
    case $line in
      'E: '* | 'W: '* | 'Err:'* | '  '*)
        text_redact "$line"
        printf '    %s\n' "$_TEXT_REDACTED" >&2
        ;;
    esac
  done <"$1"
}

# apt_write_managed DIRECTORY: writes the generated content of every file into a
# directory that apt can read as its only source directory.
apt_write_managed() {
  local directory=$1 path number=0
  mkdir -p "$directory"
  for path in ${_APT_FILES[@]+"${_APT_FILES[@]}"}; do
    printf '%s' "${_APT_MANAGED[$path]}" >"$directory/$number.${path##*.}"
    number=$((number + 1))
  done
  : >"$directory/../empty.list"
}

# Refreshes the new sources into temporary lists; the system is not touched. The
# user _apt downloads, so the lists and the cache are where it can reach them.
backend_apt_trial() {
  local dir=$_MC_STAGE/trial state

  plan_share || return 1
  state=$_MC_SHARE/apt
  mkdir -p "$state/lists/partial" "$state/cache/archives/partial"
  chown _apt "$state/lists/partial" "$state/cache/archives/partial" 2>/dev/null || true # a system may lack the user

  apt_write_managed "$dir/sources"
  apt_update "$dir/update.log" \
    -o "Dir::Etc::sourcelist=$dir/empty.list" \
    -o "Dir::Etc::sourceparts=$dir/sources" \
    -o "Dir::State::lists=$state/lists" \
    -o "Dir::Cache=$state/cache" && return 0

  apt_show_failure "$dir/update.log"
  return 1
}

# Refreshes the managed sources in place, leaving the lists of other sources
# alone, so that a broken third-party source cannot cause a rollback.
backend_apt_verify() {
  local dir=$_MC_STAGE/verify

  apt_write_managed "$dir/sources"
  apt_update "$dir/update.log" \
    -o "Dir::Etc::sourcelist=$dir/empty.list" \
    -o "Dir::Etc::sourceparts=$dir/sources" \
    -o APT::Get::List-Cleanup=0 && return 0

  apt_show_failure "$dir/update.log"
  return 1
}

# backend_apt_install PACKAGE...: prints the command that installs packages with
# this package manager, as mirrorctl asks for software that the system lacks.
backend_apt_install() {
  printf 'apt-get update && apt-get install -y %s' "$*"
}
