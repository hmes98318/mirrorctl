# shellcheck shell=bash
# The entries that a backend has read, and the status report that is made of
# them, which thus looks the same for every package manager.

# One element per entry, in the order of the files: the file, "official" or
# "kept", "enabled" or "disabled", what the entry is called, the address that it
# names, a note about it, and the address that tells who provides it, with
# "direct", or "list" for a service that hands out mirrors.
_MC_ENTRY_FILE=()
_MC_ENTRY_LABEL=()
_MC_ENTRY_STATE=()
_MC_ENTRY_NAME=()
_MC_ENTRY_ADDRESS=()
_MC_ENTRY_NOTE=()
_MC_ENTRY_URL=()
_MC_ENTRY_KIND=()
# What the package manager of the system calls its entries.
_MC_ENTRY_NOUN=repositories

# The report that report_build made: its lines, and for each the class that
# chooses its color: "file", "official", "mirror", "unknown", "disabled", "kept",
# or "" for none.
_MC_REPORT_LINE=()
_MC_REPORT_CLASS=()

# entry_add FILE LABEL STATE NAME ADDRESS NOTE [URL [KIND]]: records an entry for
# the status report. No text keeps control characters, which files may hold and
# which must not reach the terminal.
entry_add() {
  local address=${5//[[:cntrl:]]/ } word redacted=''
  local -a words=()

  # Files may hold credentials, which the report must not show.
  if [[ $address == *@* ]]; then
    read -r -a words <<<"$address"
    for word in "${words[@]}"; do
      redacted+=${redacted:+ }$(url_redact "$word")
    done
    address=$redacted
  fi

  _MC_ENTRY_FILE+=("${1//[[:cntrl:]]/}")
  _MC_ENTRY_LABEL+=("$2")
  _MC_ENTRY_STATE+=("$3")
  _MC_ENTRY_NAME+=("${4//[[:cntrl:]]/}")
  _MC_ENTRY_ADDRESS+=("$address")
  _MC_ENTRY_NOTE+=("${6//[[:cntrl:]]/ }")
  _MC_ENTRY_URL+=("${7-}")
  _MC_ENTRY_KIND+=("${8-direct}")
}

# report_counts: prints how many official entries there are and, when there are
# any, how many are kept.
report_counts() {
  local label official=0 kept=0

  for label in ${_MC_ENTRY_LABEL[@]+"${_MC_ENTRY_LABEL[@]}"}; do
    case $label in
      official) official=$((official + 1)) ;;
      kept) kept=$((kept + 1)) ;;
    esac
  done

  printf '%d official' "$official"
  [[ ${1-} != noun ]] || printf ' %s' "$_MC_ENTRY_NOUN"
  ((kept == 0)) || printf ', %d kept' "$kept"
}

# report_line TEXT CLASS: adds a line to the report.
report_line() {
  _MC_REPORT_LINE+=("$1")
  _MC_REPORT_CLASS+=("$2")
}

# Sets _MC_REPORT_LINE and _MC_REPORT_CLASS to the entries below the names of
# their files: a mark, the name, who provides it, and the address. The mark and
# the words say what the color says too.
report_build() {
  local i count=${#_MC_ENTRY_FILE[@]} file='' who mark class identity host line
  local name_width=0 who_width=0
  local -a whos=() marks=() classes=()

  for ((i = 0; i < count; i++)); do
    mark=$_MC_G_ON
    if [[ ${_MC_ENTRY_LABEL[i]} == kept ]]; then
      mark=$_MC_G_KEPT
      class=kept
      who=kept
      [[ ${_MC_ENTRY_STATE[i]} == enabled ]] || who='kept, disabled'
    elif [[ ${_MC_ENTRY_STATE[i]} == disabled ]]; then
      mark=$_MC_G_OFF
      class=disabled
      who=disabled
    else
      host=''
      ! url_split "${_MC_ENTRY_URL[i]}" || host=${_URL_HOST//[[:cntrl:]]/}
      identity=$(sources_identity "${_MC_ENTRY_KIND[i]}" "$host")
      who=${identity#* }
      case ${identity%% *} in
        official) class=official ;;
        catalog) class=mirror ;;
        *) class=unknown ;;
      esac
    fi

    marks+=("$mark")
    classes+=("$class")
    whos+=("$who")

    text_columns "${_MC_ENTRY_NAME[i]}"
    ((_TEXT_COLUMNS <= name_width)) || name_width=$_TEXT_COLUMNS
    text_columns "$who"
    ((_TEXT_COLUMNS <= who_width)) || who_width=$_TEXT_COLUMNS
  done

  _MC_REPORT_LINE=()
  _MC_REPORT_CLASS=()

  for ((i = 0; i < count; i++)); do
    if [[ ${_MC_ENTRY_FILE[i]} != "$file" ]]; then
      [[ -z $file ]] || report_line '' ''
      file=${_MC_ENTRY_FILE[i]}
      report_line "$file" file
    fi

    term_fit "${_MC_ENTRY_NAME[i]}" "$name_width"
    line="  ${marks[i]} $_TERM_FIT"
    term_fit "${whos[i]}" "$who_width"
    line+="  $_TERM_FIT  ${_MC_ENTRY_ADDRESS[i]}"
    [[ -z ${_MC_ENTRY_NOTE[i]} ]] || line+="  ${_MC_ENTRY_NOTE[i]}"
    report_line "$line" "${classes[i]}"
  done
}

# Prints the report on the standard output, in color when that is a terminal.
# Inside the interface, which colors it itself, each line starts with its class
# and a tab.
report_print() {
  local i color

  report_build

  for ((i = 0; i < ${#_MC_REPORT_LINE[@]}; i++)); do
    if [[ $_MC_MENU == yes ]]; then
      printf '%s\t%s\n' "${_MC_REPORT_CLASS[i]}" "${_MC_REPORT_LINE[i]}"
      continue
    fi

    case ${_MC_REPORT_CLASS[i]} in
      file) color=$_MC_C_BOLD ;;
      official) color=$_MC_C_GREEN ;;
      mirror) color=$_MC_C_CYAN ;;
      unknown | kept) color=$_MC_C_YELLOW ;;
      disabled) color=$_MC_C_DIM ;;
      *) color='' ;;
    esac

    printf '%s%s%s\n' "$color" "${_MC_REPORT_LINE[i]}" "${color:+$_MC_C_OFF}"
  done
}

# The repositories that a change moves. Those of one element share the host that
# they come from, which is empty for one that the change adds, and the host that
# they go to.
_MC_CHANGE_NAMES=()
_MC_CHANGE_FROM=()
_MC_CHANGE_TO=()

# report_changes BEFORE AFTER: groups the repositories of AFTER by the hosts that
# they come from and go to. Both are lines as "backend current" prints them: a
# kind, an address, and a name.
report_changes() {
  local url name host key i
  local -A from=() counted=() position=()

  _MC_CHANGE_NAMES=()
  _MC_CHANGE_FROM=()
  _MC_CHANGE_TO=()

  while read -r _ url name; do
    if [[ -z $name ]] || ! url_split "$url"; then continue; fi
    [[ -n ${from[$name]+set} ]] || from[$name]=${_URL_HOST//[[:cntrl:]|]/}
  done <<<"$1"

  while read -r _ url name; do
    if [[ -z $name ]] || ! url_split "$url"; then continue; fi
    [[ -z ${counted[$name]+set} ]] || continue
    counted[$name]=yes
    host=${_URL_HOST//[[:cntrl:]|]/}
    key="${from[$name]-}|$host"

    if [[ -z ${position[$key]+set} ]]; then
      position[$key]=${#_MC_CHANGE_TO[@]}
      _MC_CHANGE_NAMES+=('')
      _MC_CHANGE_FROM+=("${from[$name]-}")
      _MC_CHANGE_TO+=("$host")
    fi

    i=${position[$key]}
    _MC_CHANGE_NAMES[i]+=${_MC_CHANGE_NAMES[i]:+, }${name//[[:cntrl:]]/}
  done <<<"$2"
}

# report_change_lines FORM [WIDTH]: prints a line for each group of changes. FORM
# "planned" names the old and the new host, and "applied" the new one. A line
# longer than WIDTH, when given, loses names.
report_change_lines() {
  local form=$1 width=${2-0} i names from to gap note room
  local names_width=0 from_width=0 to_width=0

  for ((i = 0; i < ${#_MC_CHANGE_TO[@]}; i++)); do
    ((${#_MC_CHANGE_NAMES[i]} <= names_width)) || names_width=${#_MC_CHANGE_NAMES[i]}
    ((${#_MC_CHANGE_FROM[i]} <= from_width)) || from_width=${#_MC_CHANGE_FROM[i]}
    ((${#_MC_CHANGE_TO[i]} <= to_width)) || to_width=${#_MC_CHANGE_TO[i]}
  done

  text_columns "$_MC_G_ARROW"
  printf -v gap '%*s' "$_TEXT_COLUMNS" ''

  if ((width > 0)); then
    # Besides the names a line holds the hosts, or the new host and a note.
    room=$((width - from_width - to_width - _TEXT_COLUMNS - 10))
    [[ $form == planned ]] || room=$((width - to_width - 26))
    ((room >= 8)) || room=8
    ((names_width <= room)) || names_width=$room
  fi

  for ((i = 0; i < ${#_MC_CHANGE_TO[@]}; i++)); do
    text_fit_list "${_MC_CHANGE_NAMES[i]}" "$names_width"
    term_fit "$_TEXT_FITTED" "$names_width"
    names=$_TERM_FIT
    from=${_MC_CHANGE_FROM[i]}
    to=${_MC_CHANGE_TO[i]}

    note=''
    if [[ $from == "$to" ]]; then
      note=unchanged
      ! sources_official_host "$to" || note='unchanged (official)'
    fi

    if [[ $form == planned ]]; then
      term_fit "$from" "$from_width"
      if [[ -z $note ]]; then
        printf '  %s  %s  %s  %s\n' "$names" "$_TERM_FIT" "$_MC_G_ARROW" "$to"
      else
        [[ $note == unchanged ]] || note='stays official'
        printf '  %s  %s  %s  %s\n' "$names" "$_TERM_FIT" "$gap" "$note"
      fi
    elif [[ -z $note ]]; then
      printf '  %s  %s\n' "$names" "$to"
    else
      term_fit "$to" "$to_width"
      printf '  %s  %s  %s\n' "$names" "$_TERM_FIT" "$note"
    fi
  done
}
