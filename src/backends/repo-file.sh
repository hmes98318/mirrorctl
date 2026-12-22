# shellcheck shell=bash
# Reads .repo files, the INI format of dnf, yum, and zypper, and the metadata of
# the repositories they name. A file is the text before its first section
# followed by sections; the comment lines directly above a section header belong
# to that section. Nothing is evaluated, and every byte that is not rewritten can
# be printed back.

# Text before the first section, by file.
declare -gA _REPO_PREAMBLE=()
# One element per section, in file order.
_REPO_FILE=()
_REPO_ID=()
_REPO_HEAD=()
_REPO_BODY=()

# The value that repo_get found last.
_REPO_FOUND=''

# Variables that addresses may contain, by name.
declare -gA _REPO_VARS=()

# Entries of the section that repo_entries read last. A value includes the lines
# that continue it, and a raw block is the entry as written.
_REPO_E_KEY=()
_REPO_E_VALUE=()
_REPO_E_RAW=()
# Comment lines inside that section.
_REPO_E_COMMENTS=()

# repo_append FILE TEXT: adds TEXT to the section of FILE read last, or to its
# preamble.
repo_append() {
  local last=$((${#_REPO_ID[@]} - 1))
  if ((last >= 0)) && [[ ${_REPO_FILE[last]} == "$1" ]]; then
    _REPO_BODY[last]+=$2
  else
    _REPO_PREAMBLE[$1]+=$2
  fi
}

# repo_parse FILE: reads a file of the inspected system. Header comments that an
# earlier run wrote are dropped.
repo_parse() {
  local path=$1 line pending=''
  local section='^\[([^]]+)\][[:space:]]*$' comment='^[#;]'

  _REPO_PREAMBLE[$path]=''
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line == '# Managed by mirrorctl'* ]]; then
      continue
    fi

    if [[ $line =~ $section ]]; then
      _REPO_FILE+=("$path")
      _REPO_ID+=("${BASH_REMATCH[1]}")
      _REPO_HEAD+=("$pending")
      _REPO_BODY+=("$line"$'\n')
      pending=''
    elif [[ $line =~ $comment ]]; then
      pending+=$line$'\n'
    else
      repo_append "$path" "$pending$line"$'\n'
      pending=''
    fi
  done <"$(fs_path "$path")"

  repo_append "$path" "$pending"
}

# repo_entries INDEX...: sets the _REPO_E_ variables from one section, or from
# several as if each added to the one before.
repo_entries() {
  local index

  _REPO_E_KEY=()
  _REPO_E_VALUE=()
  _REPO_E_RAW=()
  _REPO_E_COMMENTS=()

  for index in "$@"; do
    repo_add_entries "$index"
  done
}

# repo_add_entries INDEX: adds the entries of a section to the _REPO_E_ variables.
repo_add_entries() {
  local line first=yes last start=${#_REPO_E_KEY[@]}
  local entry='^([^[:space:]#;=[][^=]*)=(.*)$' continuation='^[[:space:]]+[^[:space:]]'

  while IFS= read -r line; do
    if [[ $first == yes ]]; then
      first=no
      continue
    fi

    last=$((${#_REPO_E_KEY[@]} - 1))
    if [[ $line =~ ^[[:space:]]*[#\;] ]]; then
      _REPO_E_COMMENTS+=("$line")
    elif [[ $line =~ $continuation ]] && ((last >= start)); then
      _REPO_E_VALUE[last]+=$'\n'$line
      _REPO_E_RAW[last]+=$'\n'$line
    elif [[ $line =~ $entry ]]; then
      text_trim "${BASH_REMATCH[1]}"
      _REPO_E_KEY+=("$_TEXT_TRIMMED")
      text_trim "${BASH_REMATCH[2]}"
      _REPO_E_VALUE+=("$_TEXT_TRIMMED")
      _REPO_E_RAW+=("$line")
    fi
  done <<<"${_REPO_BODY[$1]}"
}

# repo_get KEY: sets _REPO_FOUND to the value that KEY has in the section read
# last; when the section does not set it, empties _REPO_FOUND and fails. Package
# managers let the last setting win.
repo_get() {
  local i

  _REPO_FOUND=''
  for ((i = ${#_REPO_E_KEY[@]} - 1; i >= 0; i--)); do
    if [[ ${_REPO_E_KEY[i]} == "$1" ]]; then
      _REPO_FOUND=${_REPO_E_VALUE[i]}
      return 0
    fi
  done

  return 1
}

# repo_true VALUE: succeeds when VALUE turns a boolean setting on.
repo_true() {
  case ${1,,} in
    1 | yes | true | on) return 0 ;;
    *) return 1 ;;
  esac
}

# repo_enabled: succeeds when the section read last is enabled, which is the
# default.
repo_enabled() {
  repo_get enabled || return 0
  repo_true "$_REPO_FOUND"
}

# repo_load_vars DIRECTORY...: adds the variables that the files of directories of
# the inspected system define, one per file; the later directory wins.
repo_load_vars() {
  local directory file value

  for directory in "$@"; do
    for file in "${_MC_ROOT%/}$directory"/*; do
      [[ -f $file ]] || continue
      value=''
      IFS= read -r value <"$file" || true # the last line may lack its newline
      _REPO_VARS[${file##*/}]=$value
    done
  done
}

# repo_expand TEXT: prints TEXT with its variables replaced; unknown ones stay.
# As in dnf, "${name:+word}" is word when the variable has a value and nothing
# otherwise, and "${name:-word}" is the value or else word.
repo_expand() {
  local rest=$1 out='' match name operator value
  local variable='[$](\{([A-Za-z0-9_]+)(:[-+][^}]*)?\}|([A-Za-z0-9_]+))'

  while [[ $rest =~ $variable ]]; do
    match=${BASH_REMATCH[0]}
    name=${BASH_REMATCH[2]}${BASH_REMATCH[4]}
    operator=${BASH_REMATCH[3]}

    case $operator in
      :+*) value=${_REPO_VARS[$name]:+${operator:2}} ;;
      :-*) value=${_REPO_VARS[$name]:-${operator:2}} ;;
      *) value=${_REPO_VARS[$name]-$match} ;;
    esac

    out+=${rest%%"$match"*}$value
    rest=${rest#*"$match"}
  done

  printf '%s' "$out$rest"
}

# repo_published FILE: prints when the newest data that the repomd.xml in FILE
# lists was made, in seconds since the epoch.
repo_published() {
  local text newest=0 timestamp='<timestamp>([0-9]+)'
  text=$(<"$1")
  while [[ $text =~ $timestamp ]]; do
    ((BASH_REMATCH[1] <= newest)) || newest=${BASH_REMATCH[1]}
    text=${text#*'<timestamp>'}
  done
  ((newest > 0)) && printf '%s' "$newest"
}

# repo_primary_location FILE: prints where the repomd.xml in FILE says the package
# index is, below the repository.
repo_primary_location() {
  local text location='href="([^"]+)"'
  text=$(<"$1")
  [[ $text == *'<data type="primary">'* ]] || return 1
  [[ ${text#*'<data type="primary">'} =~ $location ]] || return 1
  printf '%s' "${BASH_REMATCH[1]}"
}
