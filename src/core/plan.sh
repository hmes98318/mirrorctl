# shellcheck shell=bash
# The list of changes that a backend wants to make. Backends only describe the
# target state; showing, writing, and rolling back happen here and in the flow.

# Directory for rendered files and trial runs that only its owner can enter,
# because it holds copies of system files. Removed on exit.
_MC_STAGE=''
# Directory that every user can enter, for what the unprivileged users of the
# package managers write while a trial downloads; empty until plan_share creates
# it. No file of the system is copied into it. Removed on exit.
_MC_SHARE=''
_MC_PLAN_ACTION=()
_MC_PLAN_PATH=()
# Permission bits to set; empty keeps those of the existing file, or 644.
_MC_PLAN_MODE=()

# Creates the staging directory.
plan_init() {
  _MC_STAGE=$(mktemp -d "${TMPDIR:-/tmp}/mirrorctl.XXXXXX")
  mkdir -p "$_MC_STAGE/files"
}

# Sets _MC_SHARE to the directory that every user can enter, creating it first.
# Fails when it cannot be created.
plan_share() {
  [[ -z $_MC_SHARE ]] || return 0
  _MC_SHARE=$(mktemp -d "${TMPDIR:-/tmp}/mirrorctl.XXXXXX") || return 1
  chmod 755 "$_MC_SHARE"
}

plan_cleanup() {
  [[ -z $_MC_STAGE ]] || rm -rf "$_MC_STAGE"
  [[ -z $_MC_SHARE ]] || rm -rf "$_MC_SHARE"
  _MC_STAGE=''
  _MC_SHARE=''
}

# plan_staged PATH: prints where the new content of PATH is staged.
plan_staged() {
  printf '%s' "$_MC_STAGE/files$1"
}

# plan_write PATH CONTENT: wants PATH to have CONTENT. Records nothing when the
# file already has it, which keeps every command idempotent.
plan_write() {
  local path=$1 staged
  staged=$(plan_staged "$path")
  mkdir -p "${staged%/*}"
  printf '%s' "$2" >"$staged"
  fs_same "$(fs_path "$path")" "$staged" && return 0
  plan_add write "$path" ''
}

# plan_copy PATH SOURCE MODE: wants PATH to have the content of the file SOURCE
# and the permission bits MODE.
plan_copy() {
  local path=$1 staged current
  staged=$(plan_staged "$path")
  mkdir -p "${staged%/*}"
  cp "$2" "$staged"

  current=$(fs_path "$path")
  if fs_same "$current" "$staged" && [[ $(fs_mode "$current") == "$3" ]]; then
    return 0
  fi

  plan_add write "$path" "$3"
}

# plan_add ACTION PATH MODE: records one change. Ends the run when PATH is a
# symbolic link: writing puts a new file in its place, which no backup could turn
# back into the link.
plan_add() {
  [[ ! -L $(fs_path "$2") ]] || die "$_MC_EXIT_PRECHECK" \
    "$2 is a symbolic link, which mirrorctl does not replace; the system was not changed"
  _MC_PLAN_ACTION+=("$1")
  _MC_PLAN_PATH+=("$2")
  _MC_PLAN_MODE+=("$3")
}

# plan_delete PATH: wants PATH to be removed.
plan_delete() {
  [[ -e $(fs_path "$1") ]] || return 0
  plan_add delete "$1" ''
}

# plan_has PATH: succeeds when a change of PATH is planned.
plan_has() {
  local path
  for path in ${_MC_PLAN_PATH[@]+"${_MC_PLAN_PATH[@]}"}; do
    [[ $path != "$1" ]] || return 0
  done
  return 1
}

plan_is_empty() {
  ((${#_MC_PLAN_PATH[@]} == 0))
}

# Prints every planned change with its line differences.
plan_show() {
  local i path current staged label

  for ((i = 0; i < ${#_MC_PLAN_PATH[@]}; i++)); do
    path=${_MC_PLAN_PATH[i]}
    current=$(fs_path "$path")
    staged=$(plan_staged "$path")
    label=modify

    if [[ ${_MC_PLAN_ACTION[i]} == delete ]]; then
      label=remove
      staged=/dev/null
    elif [[ ! -e $current ]]; then
      label=create
      current=/dev/null
    fi

    printf '\n%s--- %s (%s)%s\n' "$_MC_C_BOLD" "$path" "$label" "$_MC_C_OFF"
    diff_lines "$current" "$staged" | text_redact_lines | plan_paint
  done

  printf '\n'
}

# Names every file that changes, one per line.
plan_list() {
  local i
  for ((i = 0; i < ${#_MC_PLAN_PATH[@]}; i++)); do
    log_info "${_MC_PLAN_ACTION[i]}: ${_MC_PLAN_PATH[i]}"
  done
}

# Colors added and removed lines.
plan_paint() {
  local line

  while IFS= read -r line; do
    case $line in
      +*) line=$_MC_C_GREEN$line$_MC_C_OFF ;;
      -*) line=$_MC_C_RED$line$_MC_C_OFF ;;
    esac

    printf '%s\n' "$line"
  done
}

# Writes the planned changes to the system.
plan_execute() {
  local i path target mode

  for ((i = 0; i < ${#_MC_PLAN_PATH[@]}; i++)); do
    path=${_MC_PLAN_PATH[i]}
    target=$(fs_path "$path")

    if [[ ${_MC_PLAN_ACTION[i]} == delete ]]; then
      rm -f "$target" || return 1
      continue
    fi

    mode=${_MC_PLAN_MODE[i]}
    if [[ -z $mode ]]; then
      mode=644
      [[ ! -e $target ]] || mode=$(fs_mode "$target")
    fi

    fs_install "$(plan_staged "$path")" "$target" "$mode" || return 1
  done
}
