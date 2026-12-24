# shellcheck shell=bash
# The full-screen terminal: the alternate screen, key presses, styles, and the
# frame that is drawn at once. Everything goes through the descriptor 3 that
# ui_open connects to the controlling terminal.

_TERM_ROWS=24
_TERM_COLS=80
# Settings of the terminal before term_enter; empty while it is left alone.
_TERM_SAVED=''
# The key that term_read_key read last: a character, or "enter", "esc", "up",
# "down", "left", "right", "pageup", "pagedown", "home", "end", "backspace",
# "closed", or "other".
_TERM_KEY=''
# The frame being put together, and the number of its rows.
_TERM_FRAME=''
_TERM_DRAWN=0
# The text that term_fit laid out last, and the line that term_rule drew last.
_TERM_FIT=''
_TERM_RULE=''

# Styles, empty without colors.
_TERM_S_HEADING=''
_TERM_S_SELECTED=''
_TERM_S_BOLD=''
_TERM_S_DIM=''
_TERM_S_GOOD=''
_TERM_S_FAIR=''
_TERM_S_BAD=''
_TERM_S_KEY=''
_TERM_S_OFF=''
# "yes" when the last wait for a key ended with one.
_TERM_KEY_RECENT=no
# Succeeds when the terminal can move the cursor.
term_supported() {
  [[ -n ${TERM:-} && $TERM != dumb ]] && command -v stty >/dev/null 2>&1
}

# Chooses colors unless NO_COLOR is set.
term_init_style() {
  [[ -z ${NO_COLOR:-} ]] || return 0
  _TERM_S_HEADING=$'\e[1;33m'
  _TERM_S_SELECTED=$'\e[1;36m'
  _TERM_S_BOLD=$'\e[1m'
  _TERM_S_DIM=$'\e[2m'
  _TERM_S_GOOD=$'\e[32m'
  _TERM_S_FAIR=$'\e[33m'
  _TERM_S_BAD=$'\e[31m'
  _TERM_S_KEY=$'\e[1;36m'
  _TERM_S_OFF=$'\e[0m'
}

# Switches to the alternate screen, without echo, cursor, or line wrapping.
term_enter() {
  [[ -z $_TERM_SAVED ]] || return 0
  _TERM_SAVED=$(stty -g <&3) || die "$_MC_EXIT_ERROR" "Cannot read the settings of the terminal"
  stty -echo -icanon min 1 time 0 <&3
  # Descriptor 4 never has anything to read, so that term_read_key can wait on it.
  exec 4<> <(:)
  # The last sequence makes the mouse wheel send arrow keys, where supported.
  printf '\e[?1049h\e[?25l\e[?7l\e[?1007h' >&3
}

# Puts the terminal back as it was; does nothing outside the alternate screen.
term_leave() {
  [[ -n $_TERM_SAVED ]] || return 0
  # The terminal may be gone, which leaves nothing to restore.
  printf '\e[0m\e[?1007l\e[?7h\e[?25h\e[?1049l' >&3 || true
  stty "$_TERM_SAVED" <&3 || true
  exec 4>&-
  _TERM_SAVED=''
}

# Reads the current size of the terminal.
term_size() {
  local size rows='' cols=''
  size=$(stty size <&3 2>/dev/null) || size=''
  read -r rows cols <<<"$size" || true # empty when the size is unknown
  _TERM_ROWS=$((rows > 0 ? rows : 24))
  _TERM_COLS=$((cols > 0 ? cols : 80))
}

# Reads the rest of an escape sequence after its first byte.
term_read_escape() {
  local sequence='' next

  while IFS= read -rsn1 -t 0.1 -u 3 next; do
    sequence+=$next
    [[ $sequence != [\[O] ]] || continue
    [[ $next != [A-Za-z~] ]] || break
  done

  case $sequence in
    '') _TERM_KEY=esc ;;
    '[A' | 'OA') _TERM_KEY=up ;;
    '[B' | 'OB') _TERM_KEY=down ;;
    '[C' | 'OC') _TERM_KEY=right ;;
    '[D' | 'OD') _TERM_KEY=left ;;
    '[5~') _TERM_KEY=pageup ;;
    '[6~') _TERM_KEY=pagedown ;;
    '[H' | 'OH' | '[1~' | '[7~') _TERM_KEY=home ;;
    '[F' | 'OF' | '[4~' | '[8~') _TERM_KEY=end ;;
    *) _TERM_KEY=other ;;
  esac
}

# term_pass_interrupt KEY: Bash 4.2 reads Ctrl-C as a key instead of raising the
# signal, so this raises it for the running shell.
term_pass_interrupt() {
  [[ $1 != $'\x03' ]] || kill -INT "$BASHPID"
}

# Discards the keys typed so far, so that they answer nothing that is shown
# later.
term_drain() {
  local key
  while IFS= read -rsn1 -t 0.05 -u 3 key; do
    term_pass_interrupt "$key"
  done
}

# Waits about a second for a key and sets _TERM_KEY; fails when none arrived.
term_read_key() {
  local key='' moment pause=0.05 moments=20

  _TERM_KEY=''

  # Keys tend to follow keys. For the second after one, the terminal is looked at
  # every 10 ms, as waiting longer is felt while moving through a list; an idle
  # screen wakes up less often.
  [[ $_TERM_KEY_RECENT == no ]] || pause=0.01 moments=100

  # Bash loses a key that arrives just as the time limit of a read ends. So the
  # terminal is only watched meanwhile, which takes nothing from it, and read
  # without a limit once something is there.
  for ((moment = 0; moment < moments; moment++)); do
    ! read -r -t 0 -u 3 || break
    read -r -t "$pause" -u 4 || true
  done

  if ((moment == moments)); then
    _TERM_KEY_RECENT=no
    return 1
  fi

  _TERM_KEY_RECENT=yes

  if ! IFS= read -rsn1 -u 3 key; then
    _TERM_KEY=closed
    return 0
  fi

  term_pass_interrupt "$key"
  case $key in
    '') _TERM_KEY=enter ;;
    $'\e') term_read_escape ;;
    $'\x7f' | $'\b') _TERM_KEY=backspace ;;
    *) _TERM_KEY=$key ;;
  esac
}

# term_fit TEXT WIDTH: sets _TERM_FIT to TEXT cut or padded to WIDTH columns.
term_fit() {
  local width=$(($2 > 0 ? $2 : 0))

  text_cut "$1" "$width"
  text_columns "$_TEXT_CUT"
  printf -v _TERM_FIT '%s%*s' "$_TEXT_CUT" $((width - _TEXT_COLUMNS)) ''
}

# term_rule WIDTH: sets _TERM_RULE to a horizontal line of WIDTH columns.
term_rule() {
  printf -v _TERM_RULE '%*s' $(($1 > 0 ? $1 : 0)) ''
  _TERM_RULE=${_TERM_RULE// /$_MC_G_RULE}
}

term_frame_begin() {
  _TERM_FRAME=$'\e[H'
  _TERM_DRAWN=0
}

# term_row [TEXT]: adds a row to the frame; rows below the screen are dropped.
term_row() {
  ((_TERM_DRAWN < _TERM_ROWS)) || return 0
  ((_TERM_DRAWN == 0)) || _TERM_FRAME+=$'\r\n'
  _TERM_FRAME+=${1-}$'\e[K'
  _TERM_DRAWN=$((_TERM_DRAWN + 1))
}

# Clears the rows that were not filled and shows the frame.
term_frame_end() {
  while ((_TERM_DRAWN < _TERM_ROWS)); do
    term_row
  done
  printf '%s' "$_TERM_FRAME" >&3
}
