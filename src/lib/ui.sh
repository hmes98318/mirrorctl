# shellcheck shell=bash
# Questions to the user. Answers come from the terminal, because standard input
# may carry the script itself.

# A function that asks the questions in another way, such as inside the
# interface; empty to ask on the terminal.
_MC_UI_ASK=''

# ui_open: opens the controlling terminal on file descriptor 3; fails without one.
ui_open() {
  { exec 3<>/dev/tty; } 2>/dev/null
}

# ui_confirm QUESTION: succeeds when the user agrees. --yes agrees to everything;
# without a terminal nothing can be agreed to.
ui_confirm() {
  local reply=''

  [[ $_MC_OPT_YES != yes ]] || return 0

  if [[ -n $_MC_UI_ASK ]]; then
    "$_MC_UI_ASK" "$1"
    return
  fi

  ui_open || die "$_MC_EXIT_PRECHECK" "No terminal to confirm on; use --yes to apply without asking"
  printf '%s [y/N] ' "$1" >&3
  IFS= read -r reply <&3 || reply=''
  exec 3>&-

  [[ $reply == [yY] || $reply == [yY][eE][sS] ]]
}
