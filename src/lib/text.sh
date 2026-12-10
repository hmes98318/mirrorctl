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
