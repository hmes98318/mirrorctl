# shellcheck shell=bash
# String helpers that avoid external commands such as awk and sed.

# What text_trim made of the value that it was given last.
_TEXT_TRIMMED=''

# text_trim VALUE: sets _TEXT_TRIMMED to VALUE without leading and trailing
# whitespace. Parsers call it for every line, where a command substitution would
# start a subshell each time.
text_trim() {
  local value=$1
  value=${value#"${value%%[![:space:]]*}"}
  _TEXT_TRIMMED=${value%"${value##*[![:space:]]}"}
}

# What text_columns counted last, and the text that text_cut made last.
_TEXT_COLUMNS=0
_TEXT_CUT=''

# text_columns TEXT: sets _TEXT_COLUMNS to the columns that TEXT takes on a
# terminal, one for each character. Bash counts bytes in the C locale, and the
# continuation bytes of UTF-8 take no column. Characters that a terminal draws
# two columns wide count as one; mirrorctl writes none of them itself.
text_columns() {
  local leading=${1//[$'\x80'-$'\xbf']/}
  _TEXT_COLUMNS=${#leading}
}

# text_cut TEXT WIDTH: sets _TEXT_CUT to the leading characters of TEXT that take
# at most WIDTH columns, without splitting a character.
text_cut() {
  local width=$(($2 > 0 ? $2 : 0)) i byte taken=0

  text_columns "$1"

  if ((_TEXT_COLUMNS <= width)); then
    _TEXT_CUT=$1
    return
  fi

  # Each byte of plain ASCII is a column.
  if ((_TEXT_COLUMNS == ${#1})); then
    _TEXT_CUT=${1:0:width}
    return
  fi

  _TEXT_CUT=''
  for ((i = 0; i < ${#1}; i++)); do
    byte=${1:i:1}

    if [[ $byte != [$'\x80'-$'\xbf'] ]]; then
      ((taken < width)) || break
      taken=$((taken + 1))
    fi

    _TEXT_CUT+=$byte
  done
}

# What text_shorten or text_fit_list made last.
_TEXT_FITTED=''

# text_shorten TEXT WIDTH: sets _TEXT_FITTED to TEXT, ended with dots when it is
# longer than WIDTH characters.
text_shorten() {
  _TEXT_FITTED=$1
  ((${#1} <= $2)) || _TEXT_FITTED=${1:0:$2>3?$2-3:0}...
}

# text_fit_list NAMES WIDTH: sets _TEXT_FITTED to as many of the leading names of
# the comma-separated NAMES as fit in WIDTH characters, followed by the number of
# the others.
text_fit_list() {
  local all=$1 width=$2 candidate suffix k
  local -a parts=()

  _TEXT_FITTED=$all
  ((${#all} > width)) || return 0

  IFS=',' read -r -a parts <<<"$all"
  _TEXT_FITTED=''

  for ((k = 0; k < ${#parts[@]}; k++)); do
    candidate=${_TEXT_FITTED:+$_TEXT_FITTED, }${parts[k]# }
    suffix=" +$((${#parts[@]} - k - 1))"
    ((${#candidate} + ${#suffix} <= width)) || break
    _TEXT_FITTED=$candidate
  done

  if ((k == 0)); then
    # Not even the first name fits.
    suffix=''
    ((${#parts[@]} == 1)) || suffix=" +$((${#parts[@]} - 1))"
    text_shorten "${parts[0]}" $((width - ${#suffix}))
    _TEXT_FITTED+=$suffix
  else
    _TEXT_FITTED+=" +$((${#parts[@]} - k))"
  fi
}

# What text_redact made last.
_TEXT_REDACTED=''

# text_redact LINE: sets _TEXT_REDACTED to LINE with its secrets replaced by
# "***": the credentials of every address in it, and the whole value of a setting
# that holds a user name or a password, as dnf and zypper write them. The line may
# be one of a difference, and the setting may be commented out.
text_redact() {
  local rest=$1 out='' credentials='://[^/?#[:space:]]*@'
  local setting='^([-+ ]?[[:space:]#;]*(proxy_)?(username|password)[[:space:]]*=[[:space:]]*)[^[:space:]]'

  if [[ $rest =~ $setting ]]; then
    _TEXT_REDACTED="${BASH_REMATCH[1]}***"
    return
  fi

  while [[ $rest =~ $credentials ]]; do
    out+=${rest%%"${BASH_REMATCH[0]}"*}'://***@'
    rest=${rest#*"${BASH_REMATCH[0]}"}
  done

  _TEXT_REDACTED=$out$rest
}

# Copies the standard input to the standard output, redacting each line.
text_redact_lines() {
  local line

  while IFS= read -r line || [[ -n $line ]]; do
    text_redact "$line"
    printf '%s\n' "$_TEXT_REDACTED"
  done
}

# text_contains_word LIST WORD: succeeds when the space-separated LIST has WORD.
text_contains_word() {
  [[ " $1 " == *" $2 "* ]]
}

# text_join SEPARATOR ITEM...: prints the items with SEPARATOR between them.
text_join() {
  local separator=$1 out=${2-} item
  shift
  [[ $# -eq 0 ]] || shift
  for item in "$@"; do
    out+=$separator$item
  done
  printf '%s' "$out"
}

# text_squeeze TEXT: prints TEXT without leading and trailing blank lines and
# with runs of blank lines reduced to one. Content that was kept from a file thus
# reads the same however often it is rewritten.
text_squeeze() {
  local line out='' blank=no

  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line =~ ^[[:space:]]*$ ]]; then
      [[ -z $out ]] || blank=yes
      continue
    fi

    [[ $blank == no ]] || out+=$'\n'
    blank=no
    out+=$line$'\n'
  done <<<"$1"

  printf '%s' "${out%$'\n'}"
}

# text_quote TEXT: prints TEXT as one word of POSIX sh, which does not know every
# form of quoting that Bash prints with %q.
text_quote() {
  local quote="'" escaped="'\\''" text
  text=${1//"$quote"/"$escaped"}
  printf "'%s'" "$text"
}

# render TEMPLATE KEY=VALUE...: prints TEMPLATE with every {{KEY}} replaced.
# Fails when a placeholder remains, so that a template never reaches a system
# half filled in.
render() {
  local out=$1 pair key value
  shift

  for pair in "$@"; do
    key=${pair%%=*}
    value=${pair#*=}
    # The pattern must not be wrapped in outer double quotes: Bash 4.2 would keep
    # literal quotes, and Bash 5.2 would expand "&" in the replacement.
    out=${out//"{{$key}}"/"$value"}
  done

  [[ $out != *'{{'[A-Z_]*'}}'* ]] || die "$_MC_EXIT_ERROR" "Unfilled placeholder in a template"
  printf '%s\n' "$out"
}
