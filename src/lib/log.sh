# shellcheck shell=bash
# Messages and exit statuses. Normal output goes to standard output, warnings and
# errors to standard error.

# Exit statuses of the command line (docs/architecture.md, CLI design).
readonly _MC_EXIT_ERROR=1
readonly _MC_EXIT_USAGE=2
readonly _MC_EXIT_UNSUPPORTED=3
readonly _MC_EXIT_PRECHECK=4
readonly _MC_EXIT_ROLLED_BACK=5
readonly _MC_EXIT_ROLLBACK_FAILED=6

_MC_C_BOLD=''
_MC_C_RED=''
_MC_C_GREEN=''
_MC_C_YELLOW=''
_MC_C_CYAN=''
_MC_C_DIM=''
_MC_C_OFF=''

# A function to call after each message, such as one that draws it, and a file
# that collects the errors, which must outlast the interface; empty for none.
_MC_LOG_HOOK=''
_MC_LOG_ERRORS=''

# Enables colors when standard output is a terminal and NO_COLOR is unset.
log_init() {
  if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
    _MC_C_BOLD=$'\e[1m'
    _MC_C_RED=$'\e[31m'
    _MC_C_GREEN=$'\e[32m'
    _MC_C_YELLOW=$'\e[33m'
    _MC_C_CYAN=$'\e[36m'
    _MC_C_DIM=$'\e[2m'
    _MC_C_OFF=$'\e[0m'
  fi
}

# log_plain COMMAND...: runs a command whose messages must come without colors.
log_plain() {
  local _MC_C_BOLD='' _MC_C_RED='' _MC_C_GREEN='' _MC_C_YELLOW=''
  local _MC_C_CYAN='' _MC_C_DIM='' _MC_C_OFF=''
  "$@"
}

# log_unkept COMMAND...: runs a command whose errors are not to be collected.
log_unkept() {
  local _MC_LOG_ERRORS=''
  "$@"
}

# Tells the hook that there is more to read.
log_notify() {
  [[ -z $_MC_LOG_HOOK ]] || "$_MC_LOG_HOOK"
}

log_info() {
  printf '%s\n' "$*"
  log_notify
}

# Announces a phase of the work that may take a while.
log_step() {
  printf '%s==>%s %s\n' "$_MC_C_BOLD" "$_MC_C_OFF" "$*"
  log_notify
}

log_success() {
  printf '%s%s%s\n' "$_MC_C_GREEN" "$*" "$_MC_C_OFF"
  log_notify
}

log_warn() {
  printf '%sWarning:%s %s\n' "$_MC_C_YELLOW" "$_MC_C_OFF" "$*" >&2
  log_notify
}

log_error() {
  # Kept first, so that an output which cannot be written does not lose it.
  [[ -z $_MC_LOG_ERRORS ]] || printf '%s\n' "$*" >>"$_MC_LOG_ERRORS"
  printf '%sError:%s %s\n' "$_MC_C_RED" "$_MC_C_OFF" "$*" >&2
  log_notify
}

# log_excerpt FILE: shows the end of the output of a command that failed, where
# package managers explain why.
log_excerpt() {
  local line
  while IFS= read -r line; do
    text_redact "$line"
    printf '    %s\n' "$_TEXT_REDACTED" >&2
  done < <(tail -n 15 "$1")
  log_notify
}

# die STATUS MESSAGE...: reports an error and ends the script with STATUS.
die() {
  local status=$1
  shift
  log_error "$@"
  exit "$status"
}
