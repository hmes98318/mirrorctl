# shellcheck shell=bash
# The full-screen interface that runs when the command line names no command.
# Everything happens on the alternate screen. Work that takes time or changes the
# system runs in a subshell, so that its failure ends that action only; its
# messages are shown as they arrive.

# "yes" while the interface runs, which makes a change be reviewed in a pager.
_MC_MENU=no
# The directory of the files below, which lasts as long as the interface.
_MENU_DIRECTORY=''
# The messages of the running action, its name, and the question that it waits on.
_MENU_OUTPUT=''
_MENU_TASK=''
_MENU_QUESTION=''
# "yes" while the action runs. Once it has ended without success, how it ended is
# the last line of its messages.
_MENU_RUNNING=no
_MENU_OUTCOME=''
# How the action that ran last ended.
_MENU_STATUS=0
_MENU_CHANGED=no
# The lines of the messages on screen in their colors, and the class of each line
# of the status view.
_MENU_LINE_PAINT=()
_MENU_LINE_CLASS=()
# The style of the message that menu_message_style looked at.
_MENU_STYLE=''
# The action chosen in the main menu, and its row, where the cursor returns.
_MENU_CHOICE=''
_MENU_MAIN_CURSOR=0
# The filters of the mirror list: a country code and a kind of mirror, each empty
# to show all.
_MENU_FILTER_COUNTRY=''
_MENU_FILTER_KIND=''

# The main menu: an action, its name, and what it does for each row.
_MENU_ACTIONS=(auto switch official status test restore)
_MENU_LABELS=(Auto Switch Official Status Test Restore)
_MENU_ABOUT=(
  'Switch to the fastest up-to-date mirror'
  'Choose a mirror from the list'
  'Go back to the official sources'
  'Show every repository and its source'
  'Measure mirror speed and freshness'
  'Undo an earlier change'
)

# The rows of a filter picker: the value of each, "" for all, and its label.
_MENU_PICK_VALUES=()
_MENU_PICK_LABELS=()
_MENU_PICKED=''
# The hosts that the system takes its packages from, as sources_list prints them,
# as of the start of the interface or the end of the latest action that may have
# changed them.
_MENU_SOURCES=()
# "yes" once the user has asked the interface to end from within a view.
_MENU_QUIT=no
# "yes" once a change could not be rolled back, which leaves files that only the
# command in the errors restores.
_MENU_UNRESTORED=no
# The number of lines at the top of the review that hold warnings.
_MENU_REVIEW_WARNINGS=0
# The backups offered for restoring, "" for the state before the first apply.
_MENU_BACKUPS=()
_MENU_BACKUP_LABELS=()

# menu_heading NAME [NOTE]: sets the texts above a view, whose title line names
# it.
menu_heading() {
  _SCREEN_FOOTER_FOLLOWS=no
  _PAGER_LEFT=0
  _PAGER_FRAMED=no
  _SCREEN_TITLE="mirrorctl $_MC_G_CRUMB $1"
  _SCREEN_CONTEXT="$_MC_OS_PRETTY, $_MC_ARCH"
  _SCREEN_NOTE=${2-}
  _SCREEN_BANNER=()
}

menu_main_row() {
  local label about=${_MENU_ABOUT[$1]}

  printf -v label '%-10s' "${_MENU_LABELS[$1]}"
  _ROW_STYLED="$_TERM_S_KEY$(($1 + 1))$_TERM_S_OFF  $_TERM_S_BOLD$label$_TERM_S_OFF$_TERM_S_DIM$about$_TERM_S_OFF"
}

# Reads which hosts the system uses now. It runs apart from the interface: the
# state that is read stays out of it, and a system that cannot be read leaves the
# list empty, without an error to show.
menu_read_sources() {
  local output

  set +e
  output=$(
    set -e
    log_unkept sources_list 2>/dev/null
  )
  set -e

  _MENU_SOURCES=()
  [[ -z $output ]] || mapfile -t _MENU_SOURCES <<<"$output"
}

# Adds the name of the program to the banner, in large letters when the screen
# has room for them, and on one row otherwise.
menu_name_banner() {
  local line letters number=0 beside
  local -a art=()

  _SCREEN_TITLE=''
  _SCREEN_CONTEXT=''
  if [[ $_MC_G_UNICODE == no ]] || ((_TERM_COLS < 40 || _TERM_ROWS < 22)); then
    menu_banner_row "mirrorctl $_MC_VERSION" "$_TERM_S_BOLD"
    ((_TERM_ROWS < 16)) || _SCREEN_BANNER+=('')
    return 0
  fi

  # The name in blocks above its reflection: the two rows of the letters and the
  # row that the mirror below them shows. "|" separates "mirror" from "ctl".
  mapfile -t art <<'TPL'
█▀▄▀█ █ █▀█ █▀█ █▀█ █▀█  |█▀▀ ▀█▀ █
█ ▀ █ █ █▀▄ █▀▄ █▄█ █▀▄  |█▄▄  █  █▄▄
█ ▄ █ █ █▄▀ █▄▀ █▀█ █▄▀  |█▀▀  █  █▀▀
TPL

  for line in "${art[@]}"; do
    number=$((number + 1))
    beside=''

    # The version and what the program is go beside the letters.
    if ((_TERM_COLS >= 70)); then
      case $number in
        1) beside="v$_MC_VERSION" ;;
        2) beside='Linux package mirror switcher' ;;
      esac
    fi

    # The surface of the mirror lies between the letters and their reflection.
    if ((number == 3)); then
      term_rule 36
      _SCREEN_BANNER+=(" $_TERM_S_DIM$_TERM_RULE$_TERM_S_OFF")
      _SCREEN_BANNER+=(" $_TERM_S_DIM${line%%|*}${line#*|}$_TERM_S_OFF")
      continue
    fi

    term_fit "${line#*|}" 11
    letters=" $_TERM_S_KEY${line%%|*}$_TERM_S_OFF$_TERM_S_BOLD$_TERM_FIT$_TERM_S_OFF"
    _SCREEN_BANNER+=("$letters${beside:+   $_TERM_S_DIM$beside$_TERM_S_OFF}")
  done

  _SCREEN_BANNER+=('')
}

# Sets the banner of the main menu: the name, the system and where it is, a
# warning about a release that has ended, and the sources in use. What a small
# screen has no room for is left out.
menu_main_banner() {
  local place

  _SCREEN_BANNER=()
  menu_name_banner

  if [[ -z $_MC_COUNTRY ]]; then
    place='Location unknown'
  else
    location_country_name "$_MC_COUNTRY"
    place=$_MC_LOCATION_COUNTRY_NAME
    [[ -z $_MC_ZONE ]] || place+=' (from time zone)'
  fi

  if ((_TERM_ROWS >= 16)); then
    menu_banner_row "$_MC_OS_PRETTY $_MC_G_DOT $_MC_ARCH $_MC_G_DOT $place" "$_TERM_S_DIM"
  fi

  [[ $_MC_EOL != yes ]] ||
    menu_banner_row 'Warning: this release has reached its end of life: no regular security updates' \
      "$_TERM_S_FAIR"

  ((_TERM_ROWS < 14)) || _SCREEN_BANNER+=('')
  menu_sources_banner
}

# Adds to the banner a row for each host of _MENU_SOURCES, as many as the screen
# has room for.
menu_sources_banner() {
  local i host class label names style total=${#_MENU_SOURCES[@]}
  local shown room width=0 label_width=0 names_width line

  # Below the banner come the heading of the sources, the menu with a row above
  # and below it, and the key hints.
  screen_header_rows
  room=$((_TERM_ROWS - _SCREEN_HEADER_ROWS - 10))
  ((room <= 6)) || room=6

  ((total > 0 && room > 0)) || return 0
  shown=$total
  # The row that counts the other hosts needs room too.
  ((total <= room)) || shown=$((room > 1 ? room - 1 : 1))

  for ((i = 0; i < shown; i++)); do
    IFS='|' read -r host class label names <<<"${_MENU_SOURCES[i]}"
    ((${#host} <= width)) || width=${#host}
    ((${#label} <= label_width)) || label_width=${#label}
  done

  # The host matters most: who runs it takes the room that it leaves, and the
  # repositories take what is left after that.
  ((width <= _TERM_COLS - 6)) || width=$((_TERM_COLS - 6))
  ((label_width <= _TERM_COLS - width - 8)) || label_width=$((_TERM_COLS - width - 8))
  names_width=$((_TERM_COLS - width - label_width - 10))
  ((names_width >= 8)) || names_width=0

  menu_banner_row 'Sources' "$_TERM_S_HEADING"
  for ((i = 0; i < shown; i++)); do
    IFS='|' read -r host class label names <<<"${_MENU_SOURCES[i]}"

    case $class in
      official) style=$_TERM_S_GOOD ;;
      catalog) style=$_TERM_S_KEY ;;
      *) style=$_TERM_S_FAIR ;;
    esac

    line="   $style$_MC_G_ON$_TERM_S_OFF "

    # A few characters would say nothing.
    if ((label_width >= 8)); then
      text_shorten "$label" "$label_width"
      term_fit "$_TEXT_FITTED" "$label_width"
      line+="$style$_TERM_FIT$_TERM_S_OFF  "
    fi

    term_fit "$host" "$width"
    line+="$_TERM_S_BOLD$_TERM_FIT$_TERM_S_OFF"

    if ((names_width > 0)); then
      text_fit_list "$names" "$names_width"
      line+="  $_TERM_S_DIM$_TEXT_FITTED$_TERM_S_OFF"
    fi

    _SCREEN_BANNER+=("$line")
  done

  ((shown == total)) ||
    menu_banner_row "  +$((total - shown)) more (4 shows all)" "$_TERM_S_DIM"
}

# menu_banner_row TEXT STYLE: adds a row of one style to the banner.
menu_banner_row() {
  term_fit "$1" $((_TERM_COLS - 1))
  _SCREEN_BANNER+=(" $2$_TERM_FIT$_TERM_S_OFF")
}

# Shows the main menu and sets _MENU_CHOICE to the chosen action.
menu_main() {
  menu_heading ''
  _SCREEN_FOOTER_FOLLOWS=yes
  _SCREEN_HINTS=("$_MC_G_ARROWS" move Enter select 1-6 jump q quit)
  _LIST_ITEMS=(1 1 1 1 1 1)
  _LIST_CURSOR=$_MENU_MAIN_CURSOR

  while true; do
    screen_list menu_main_row '' menu_main_banner
    case $_SCREEN_KEY in
      enter) break ;;
      [1-6])
        _LIST_CURSOR=$((_SCREEN_KEY - 1))
        break
        ;;
      q | esc | closed)
        _MENU_CHOICE=quit
        return 0
        ;;
    esac
  done

  _MENU_MAIN_CURSOR=$_LIST_CURSOR
  _MENU_CHOICE=${_MENU_ACTIONS[_LIST_CURSOR]}
}

# menu_message_style LINE: sets _MENU_STYLE to the style of a message, which is
# a detail of its stage unless it says otherwise.
menu_message_style() {
  case $1 in
    '--- '*) _MENU_STYLE=$_TERM_S_HEADING ;;
    'Warning: '* | *'it keeps the official source'*) _MENU_STYLE=$_TERM_S_FAIR ;;
    'Error: '* | -*) _MENU_STYLE=$_TERM_S_BAD ;;
    +*) _MENU_STYLE=$_TERM_S_GOOD ;;
    'Nothing was changed.' | 'No mirror of the catalog serves this system.') _MENU_STYLE='' ;;
    *) _MENU_STYLE=$_TERM_S_DIM ;;
  esac
}

# menu_style_message LINE INDEX: gives a line of the messages in its colors.
menu_style_message() {
  _ROW_PAINTED=${_MENU_LINE_PAINT[$2]-}
}

# menu_wrap TEXT STYLE [LEAD LEAD_STYLE]: adds a message to the pager, wrapped to
# the screen. LEAD, when the message starts with it, has a style of its own.
menu_wrap() {
  local i=${#_PAGER_LINES[@]} lead=${3-} rest

  screen_wrap "$1" $((_TERM_COLS - 2))

  for (( ; i < ${#_PAGER_LINES[@]}; i++)); do
    rest=${_PAGER_LINES[i]}
    _MENU_LINE_PAINT[i]=''

    if [[ -n $lead && $rest == "$lead"* ]]; then
      rest=${rest#"$lead"}
      _MENU_LINE_PAINT[i]=${4-}$lead$_TERM_S_OFF
      lead=''
    fi

    _MENU_LINE_PAINT[i]+=$2$rest$_TERM_S_OFF
  done
}

# menu_mark_stage INDEX MARK STYLE: replaces the mark of the stage whose first
# line is at INDEX.
menu_mark_stage() {
  local title=${_PAGER_LINES[$1]#"$_MC_G_OK"}

  _PAGER_LINES[$1]=$2$title
  _MENU_LINE_PAINT[$1]=$3$2$_TERM_S_OFF$_TERM_S_BOLD$title$_TERM_S_OFF
}

# Fits the messages of the action, and its question, to the width of the screen.
# Each stage of the flow has a mark: done once another one follows or the action
# succeeds, and running or failed before that. The other messages go below their
# stage, and the measurements so far are one bar.
menu_task_layout() {
  local line stage=-1 bar=-1 count summary=no lead host style
  local measured='^Measured ([0-9]+) of ([0-9]+) mirrors$'
  # A line of the summary that ends with the new host of some repositories.
  local moved='^(  .*  )([^ ]+)$'

  _PAGER_LINES=()
  _MENU_LINE_PAINT=()

  while IFS= read -r line || [[ -n $line ]]; do
    # The flow marks a stage that failed without ending the action.
    if [[ $line == $'\036failed' ]]; then
      ((stage < 0)) || menu_mark_stage "$stage" "$_MC_G_FAIL" "$_TERM_S_BAD"
      stage=-1
      continue
    fi

    # Output of commands may hold control characters, which must not reach the
    # terminal.
    line=${line//$'\t'/    }
    line=${line//[[:cntrl:]]/}

    if [[ $line == '==> '* ]]; then
      stage=${#_PAGER_LINES[@]}
      bar=-1
      menu_wrap "$_MC_G_OK ${line#==> }" "$_TERM_S_BOLD" "$_MC_G_OK" "$_TERM_S_GOOD"
      continue
    fi

    if [[ $line =~ $measured ]]; then
      count="${BASH_REMATCH[1]}/${BASH_REMATCH[2]} mirrors"
      menu_bar "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
      ((bar >= 0)) || bar=${#_PAGER_LINES[@]}
      _PAGER_LINES[bar]="  [$_MENU_BAR] $count"
      _MENU_LINE_PAINT[bar]="  [$_TERM_S_GOOD$_MENU_BAR$_TERM_S_OFF] $count"
      continue
    fi

    case $line in
      'Done: '* | 'Switched '* | 'Restored '* | 'No changes needed'*)
        ((${#_PAGER_LINES[@]} == 0)) || menu_wrap '' ''
        menu_wrap "$_MC_G_OK $line" "$_TERM_S_GOOD$_TERM_S_BOLD"
        summary=yes
        continue
        ;;
    esac

    menu_message_style "$line"
    [[ $line == '  '* ]] || line="  $line"

    if [[ $summary == yes && $line =~ $moved && ${BASH_REMATCH[2]} != unchanged ]]; then
      lead=${BASH_REMATCH[1]}
      host=${BASH_REMATCH[2]}
      style=$_TERM_S_KEY
      ! sources_official_host "$host" || style=$_TERM_S_GOOD
      menu_wrap "$line" "$style" "$lead" ''
      continue
    fi

    menu_wrap "$line" "$_MENU_STYLE"
  done <"$_MENU_OUTPUT"

  if [[ -z $_MENU_OUTCOME ]]; then
    ((stage < 0)) || [[ $_MENU_RUNNING == no ]] ||
      menu_mark_stage "$stage" "$_MC_G_STEP" "$_TERM_S_KEY"
  else
    ((stage < 0)) || menu_mark_stage "$stage" "$_MC_G_FAIL" "$_TERM_S_BAD"
    menu_wrap '' ''
    menu_wrap "$_MC_G_FAIL $_MENU_OUTCOME" "$_TERM_S_BAD$_TERM_S_BOLD"
  fi

  [[ -z $_MENU_QUESTION ]] || menu_wrap "$_MENU_QUESTION" "$_TERM_S_KEY"
}

# Draws the end of the messages of the running action.
menu_task_draw() {
  term_size
  screen_fits || return 0
  menu_heading "$_MENU_TASK"

  if [[ -n $_MENU_QUESTION ]]; then
    _SCREEN_HINTS=(y yes n no "$_MC_G_ARROWS" scroll)
  else
    _SCREEN_HINTS=(Ctrl-C interrupt)
    _PAGER_TOP=1000000
  fi

  menu_task_layout
  pager_draw menu_style_message
}

# menu_confirm QUESTION: asks inside the view of the running action. Only "y"
# agrees.
menu_confirm() {
  local answer=no

  _MENU_QUESTION="$1 (y/n)"
  _PAGER_TOP=1000000
  term_drain

  while true; do
    menu_task_draw
    screen_wait
    case $_TERM_KEY in
      '') ;; # only the size changed
      up | k) _PAGER_TOP=$((_PAGER_TOP - 1)) ;;
      down | j) _PAGER_TOP=$((_PAGER_TOP + 1)) ;;
      *) break ;;
    esac
  done

  _MENU_QUESTION=''
  [[ $_TERM_KEY != [yY] ]] || answer=yes
  log_info "$1 $answer"
  [[ $answer == yes ]]
}

# menu_result STATUS CHANGED: shows how the action ended until the user leaves
# the view. CHANGED is "yes" when it changed the system; the user has then done
# what the interface is for, so Enter ends it.
menu_result() {
  local ended=finished what='nothing was changed' top=0

  case $1 in
    "$_MC_EXIT_ROLLED_BACK") what='the change was rolled back' ;;
    "$_MC_EXIT_ROLLBACK_FAILED") what='the rollback failed' ;;
  esac

  _MENU_RUNNING=no
  if [[ -e $_MC_INTERRUPT_MARK ]] || (($1 == 130)); then
    ended=failed
    _MENU_OUTCOME="Interrupted: $what"
  elif (($1 != 0)); then
    ended=failed
    _MENU_OUTCOME="Failed (exit status $1): $what"
  elif [[ $2 == yes ]]; then
    ended='done'
  fi

  # The end tells how it went; a report that changed nothing reads from the top.
  [[ $ended == finished ]] || top=1000000

  menu_heading "$_MENU_TASK"
  _SCREEN_FOOTER_FOLLOWS=yes
  _SCREEN_HINTS=(Enter menu "$_MC_G_ARROWS" scroll)
  [[ $ended != 'done' ]] || _SCREEN_HINTS=(Enter quit m 'main menu' "$_MC_G_ARROWS" scroll)
  _PAGER_TOP=$top
  term_drain

  while true; do
    screen_pager menu_style_message menu_task_layout
    case $ended:$_SCREEN_KEY in
      done:enter | done:q | done:closed)
        _MENU_QUIT=yes
        return 0
        ;;
      done:m | done:esc) return 0 ;;
      done:*) ;;
      *:enter | *:q | *:esc | *:closed) return 0 ;;
    esac
  done
}

# menu_execute NAME COMMAND...: runs a command inside the interface, showing its
# messages as they arrive. It runs in a subshell, so that its failure ends the
# action only. Sets _MENU_STATUS to its status, and _MENU_CHANGED to "yes" when
# it changed the system.
menu_execute() {
  local status changed=no

  _MENU_TASK=$1
  shift
  _MENU_OUTCOME=''
  _MENU_RUNNING=yes
  : >"$_MENU_OUTPUT"
  rm -f "$_MC_INTERRUPT_MARK" "$_MC_CHANGE_MARK"
  menu_task_draw

  # An interrupt ends the action, not the interface.
  trap : INT

  # The subshell must stop at errors, which it would not as part of a condition.
  # Its failures have been reported by the time it ends.
  set +e
  (
    set -e
    _MC_LOG_HOOK=menu_task_draw
    _MC_UI_ASK=menu_confirm
    log_plain "$@"
  ) </dev/null >>"$_MENU_OUTPUT" 2>&1
  status=$?
  set -e

  # Only these commands may change the sources. Reading them again as the end of
  # the action leaves nothing to wait for on the way back to the main menu.
  case $1 in
    menu_apply | menu_restore_backup)
      # The command is over, so an interrupt has nothing left to end.
      trap '' INT
      menu_read_sources
      ;;
  esac

  trap 'exit 130' INT
  [[ ! -e $_MC_CHANGE_MARK ]] || changed=yes

  menu_settle_errors "$status" "$changed"
  _MENU_STATUS=$status
  _MENU_CHANGED=$changed
}

# menu_run_action NAME COMMAND...: runs a command as menu_execute does, and then
# lets the user read its messages.
menu_run_action() {
  menu_execute "$@"
  menu_result "$_MENU_STATUS" "$_MENU_CHANGED"
}

# menu_settle_errors STATUS CHANGED: forgets the errors of earlier attempts once
# an action has changed the system, unless a rollback has failed.
menu_settle_errors() {
  if (($1 == _MC_EXIT_ROLLBACK_FAILED)); then
    _MENU_UNRESTORED=yes
  elif (($1 == 0)) && [[ $2 == yes && $_MENU_UNRESTORED == no ]]; then
    : >"$_MC_LOG_ERRORS"
  fi
}

# menu_apply MIRROR: switches the official repositories to MIRROR or "official".
menu_apply() {
  _MC_OPT_MIRROR=$1
  flow_apply
}

# menu_restore_backup ID: restores a backup.
menu_restore_backup() {
  _MC_OPT_BACKUP=$1
  flow_restore
}

# menu_change_row LINE: adds a planned change to the banner. The arrow and the new
# host take the color of who provides it, and what does not change is dim.
menu_change_row() {
  local before style

  case $1 in
    *'  unchanged'* | *'  stays official'*)
      menu_banner_row "$1" "$_TERM_S_DIM"
      return 0
      ;;
  esac

  style=$_TERM_S_KEY
  ! sources_official_host "${1##* }" || style=$_TERM_S_GOOD
  term_fit "$1" $((_TERM_COLS - 1))
  before=${_TERM_FIT%%"$_MC_G_ARROW"*}
  _SCREEN_BANNER+=(" $before$style${_TERM_FIT#"$before"}$_TERM_S_OFF")
}

# Sets the banner of the review: what is about to happen, which repositories
# move where, and how many files that takes. A small screen keeps the differences
# rather than the rows.
menu_review_banner() {
  local files=${#_MC_PLAN_PATH[@]} noun='files' room i

  _SCREEN_BANNER=()
  menu_banner_row "$_MC_REVIEW_TITLE Nothing is written yet." "$_TERM_S_BOLD"

  # What is left after the title, the lines around these rows, a frame with four
  # lines of the differences, and the key hints.
  room=$((_TERM_ROWS - 13))
  if ((room > 0)); then
    report_change_lines planned $((_TERM_COLS - 2))
    _SCREEN_BANNER+=('')

    for ((i = 0; i < ${#_MC_CHANGE_LINES[@]}; i++)); do
      if ((${#_MC_CHANGE_LINES[@]} > room && i == room - 1)); then
        menu_banner_row "  +$((${#_MC_CHANGE_LINES[@]} - i)) more" "$_TERM_S_DIM"
        break
      fi

      menu_change_row "${_MC_CHANGE_LINES[i]}"
    done

    ((files != 1)) || noun='file'
    menu_banner_row "  $files $noun to change" "$_TERM_S_DIM"
  fi

  _SCREEN_BANNER+=('')
}

# Fits the review to the width of the screen: the summary, the warnings of the
# running action, which the view would otherwise hide, and then the changes.
menu_review_layout() {
  local line

  menu_review_banner
  _PAGER_LINES=()
  while IFS= read -r line; do
    [[ $line != 'Warning: '* ]] || screen_wrap "$line" $((_TERM_COLS - 6))
  done <"$_MENU_OUTPUT"
  _MENU_REVIEW_WARNINGS=${#_PAGER_LINES[@]}
  # The differences start with a blank line, which only warnings above them need.
  mapfile -t -s $((_MENU_REVIEW_WARNINGS == 0)) -O "$_MENU_REVIEW_WARNINGS" \
    _PAGER_LINES <"$_MC_STAGE/review"
}

# Shows the planned changes and succeeds when the user wants them applied.
menu_review() {
  local accepted=no

  # The pager shows its own colors, so the text must come without any.
  log_plain plan_show >"$_MC_STAGE/review"

  menu_heading 'Review'
  _PAGER_FRAMED=yes
  _SCREEN_HINTS=(Enter apply q cancel "$_MC_G_ARROWS" scroll "$_MC_G_SIDEWAYS" sideways)
  _PAGER_TOP=0
  term_drain

  while true; do
    screen_pager menu_style_change menu_review_layout
    case $_SCREEN_KEY in
      enter | y)
        accepted=yes
        break
        ;;
      q | n | esc | closed) break ;;
    esac
  done

  [[ $accepted == yes ]]
}

# menu_style_change LINE INDEX: styles a line of the review.
menu_style_change() {
  if (($2 < _MENU_REVIEW_WARNINGS)); then
    _ROW_STYLED=$_TERM_S_FAIR
    return 0
  fi

  case $1 in
    '--- '*) _ROW_STYLED=$_TERM_S_HEADING ;;
    +*) _ROW_STYLED=$_TERM_S_GOOD ;;
    -*) _ROW_STYLED=$_TERM_S_BAD ;;
  esac
}

# menu_style_status LINE INDEX: styles a line of the status view by its class.
menu_style_status() {
  case ${_MENU_LINE_CLASS[$2]-} in
    file) _ROW_STYLED=$_TERM_S_BOLD ;;
    official) _ROW_STYLED=$_TERM_S_GOOD ;;
    mirror) _ROW_STYLED=$_TERM_S_KEY ;;
    unknown | kept | warning) _ROW_STYLED=$_TERM_S_FAIR ;;
    disabled) _ROW_STYLED=$_TERM_S_DIM ;;
    error) _ROW_STYLED=$_TERM_S_BAD ;;
  esac
}

# Shows the output of the status command in a pager.
menu_status() {
  local output line

  # A system that cannot be read explains why in the same output.
  set +e
  output=$(
    set -e
    log_plain flow_status 2>&1
  )
  set -e

  # A line of the report starts with its class; messages have none.
  _PAGER_LINES=()
  _MENU_LINE_CLASS=()
  while IFS= read -r line; do
    case $line in
      *$'\t'*)
        _MENU_LINE_CLASS+=("${line%%$'\t'*}")
        line=${line#*$'\t'}
        ;;
      'Error: '*) _MENU_LINE_CLASS+=(error) ;;
      *) _MENU_LINE_CLASS+=(warning) ;;
    esac
    _PAGER_LINES+=(" $line")
  done <<<"$output"

  menu_heading 'Status'
  _SCREEN_HINTS=(q back "$_MC_G_ARROWS" scroll "$_MC_G_SIDEWAYS" sideways)
  _PAGER_TOP=0

  while true; do
    screen_pager menu_style_status ''
    case $_SCREEN_KEY in
      q | esc | enter | closed) return 0 ;;
    esac
  done
}

# --- filtering ---------------------------------------------------------------

menu_pick_row() {
  _ROW_STYLED=${_MENU_PICK_LABELS[$1]}
  ((_LIST_ITEMS[$1])) || _ROW_STYLED=$_TERM_S_HEADING$_ROW_STYLED$_TERM_S_OFF
}

# menu_pick_add VALUE LABEL SELECTABLE: adds a row to the picker; SELECTABLE is 0
# for a heading.
menu_pick_add() {
  _MENU_PICK_VALUES+=("$1")
  _MENU_PICK_LABELS+=("$2")
  _LIST_ITEMS+=("$3")
}

# menu_pick NAME: lets the user choose a row of the picker, starting at
# _LIST_CURSOR, and sets _MENU_PICKED to its value; fails when they back out.
menu_pick() {
  menu_heading "$1" 'The numbers count the mirrors that the other filter leaves.'
  _SCREEN_HINTS=("$_MC_G_ARROWS" move Enter select q back)

  while true; do
    screen_list menu_pick_row '' ''
    case $_SCREEN_KEY in
      enter) break ;;
      q | esc | closed) return 1 ;;
    esac
  done

  _MENU_PICKED=${_MENU_PICK_VALUES[_LIST_CURSOR]}
}

# menu_choose_country: lets the user show the mirrors of one country, grouped by
# region, or of all; fails when they back out.
menu_choose_country() {
  local id region country label name cursor=0 start
  local -A mirrors_in=()

  survey_supported
  survey_filter '' "$_MENU_FILTER_KIND"

  for id in ${_MC_SURVEY_IDS[@]+"${_MC_SURVEY_IDS[@]}"}; do
    country=${_MC_MIRROR_COUNTRY[$id]}
    mirrors_in[$country]=$((${mirrors_in[$country]:-0} + 1))
  done

  # The cursor starts at the chosen country, or at the country of the system.
  start=${_MENU_FILTER_COUNTRY:-$_MC_COUNTRY}

  _MENU_PICK_VALUES=()
  _MENU_PICK_LABELS=()
  _LIST_ITEMS=()

  printf -v label '%-33s %4d' 'All countries' ${#_MC_SURVEY_IDS[@]}
  menu_pick_add '' "$label" 1

  if [[ -n ${mirrors_in[$_MC_WORLDWIDE]:-} ]]; then
    [[ $_MC_WORLDWIDE != "$start" ]] || cursor=${#_MENU_PICK_VALUES[@]}
    printf -v label '  %-28s %s %4d' Worldwide "$_MC_WORLDWIDE" "${mirrors_in[$_MC_WORLDWIDE]}"
    menu_pick_add "$_MC_WORLDWIDE" "$label" 1
  fi

  for region in "${_MC_REGION_IDS[@]}"; do
    name=${_MC_REGION_NAME[$region]}

    while read -r label country; do
      [[ -n $country ]] || continue

      if [[ -n $name ]]; then
        menu_pick_add '' "$name" 0
        name=''
      fi

      [[ $country != "$start" ]] || cursor=${#_MENU_PICK_VALUES[@]}
      printf -v label '  %-28s %s %4d' "${label//_/ }" "$country" "${mirrors_in[$country]}"
      menu_pick_add "$country" "$label" 1
    done < <(
      for country in "${!mirrors_in[@]}"; do
        [[ ${_MC_REGION_OF[$country]:-} != "$region" ]] || {
          location_country_name "$country"
          printf '%s %s\n' "${_MC_LOCATION_COUNTRY_NAME// /_}" "$country"
        }
      done | sort
    )
  done

  _LIST_CURSOR=$cursor
  menu_pick 'Filter by country' || return 1
  _MENU_FILTER_COUNTRY=$_MENU_PICKED
}

# menu_kind_label KIND: prints a kind of mirror for people.
menu_kind_label() {
  case $1 in
    official) printf 'Official' ;;
    university) printf 'University' ;;
    research) printf 'Research network' ;;
    company) printf 'Company' ;;
    community) printf 'Community' ;;
  esac
}

# menu_choose_kind: lets the user show one kind of mirror, or all; fails when they
# back out.
menu_choose_kind() {
  local id kind label cursor=0
  local -A mirrors_of=()

  survey_supported
  survey_filter "$_MENU_FILTER_COUNTRY" ''

  for id in ${_MC_SURVEY_IDS[@]+"${_MC_SURVEY_IDS[@]}"}; do
    kind=${_MC_MIRROR_KIND[$id]}
    mirrors_of[$kind]=$((${mirrors_of[$kind]:-0} + 1))
  done

  _MENU_PICK_VALUES=()
  _MENU_PICK_LABELS=()
  _LIST_ITEMS=()

  printf -v label '%-33s %4d' 'All types' ${#_MC_SURVEY_IDS[@]}
  menu_pick_add '' "$label" 1

  for kind in official university research company community; do
    [[ -n ${mirrors_of[$kind]:-} ]] || continue
    [[ $kind != "$_MENU_FILTER_KIND" ]] || cursor=${#_MENU_PICK_VALUES[@]}
    printf -v label '  %-31s %4d' "$(menu_kind_label "$kind")" "${mirrors_of[$kind]}"
    menu_pick_add "$kind" "$label" 1
  done

  _LIST_CURSOR=$cursor
  menu_pick 'Filter by type' || return 1
  _MENU_FILTER_KIND=$_MENU_PICKED
}

# --- choosing a mirror -------------------------------------------------------

# The mirrors on screen, one per row; empty for a heading.
_MENU_ROWS=()
_MENU_ROW_LABELS=()
# The mirrors that the system takes packages from, separated by spaces.
_MENU_IN_USE=''
# The bar that menu_bar made last.
_MENU_BAR=''
# "yes" once the mirror list has checked the mirrors in this run.
_MENU_CHECKED=no

# Sets _MENU_IN_USE from the hosts of _MENU_SOURCES.
menu_read_in_use() {
  local source host

  _MENU_IN_USE=''
  for source in ${_MENU_SOURCES[@]+"${_MENU_SOURCES[@]}"}; do
    host=${source%%|*}
    ! mirror_is_known_host "$host" || _MENU_IN_USE+=" ${_MC_MIRROR_HOSTS[$host]}"
  done
}

# menu_bar COUNT TOTAL: sets _MENU_BAR to the inside of a progress bar, filled
# to the share that COUNT is of TOTAL.
menu_bar() {
  local width=$((_TERM_COLS < 52 ? _TERM_COLS - 22 : 30))

  printf -v _MENU_BAR '%*s' $(($2 > 0 ? $1 * width / $2 : 0)) ''
  printf -v _MENU_BAR '%-*s' "$width" "${_MENU_BAR// /#}"
}

# Draws the progress of the latency checks.
menu_progress() {
  menu_bar "$1" "$2"
  screen_header
  term_row
  term_row "   [$_TERM_S_GOOD$_MENU_BAR$_TERM_S_OFF] $1/$2 mirrors"
  term_frame_end
}

# Checks every mirror that serves this system and has no result yet.
menu_check_mirrors() {
  survey_supported
  menu_heading 'Checking the mirrors...' "$(location_describe)"
  _SCREEN_HINTS=()
  term_size
  survey_check menu_progress
}

# Orders the mirrors that pass the filters, turns them into rows with headings,
# and sets the texts above them.
menu_mirror_entries() {
  local i id group='' heading country='' kind=All total online=0 unchecked=0 headline note

  survey_supported
  total=${#_MC_SURVEY_IDS[@]}
  survey_filter "$_MENU_FILTER_COUNTRY" "$_MENU_FILTER_KIND"
  survey_sort
  if [[ -n $_MENU_FILTER_COUNTRY ]]; then
    location_country_name "$_MENU_FILTER_COUNTRY"
    country=$_MC_LOCATION_COUNTRY_NAME
  fi

  _MENU_ROWS=()
  _MENU_ROW_LABELS=()
  _LIST_ITEMS=()

  for ((i = 0; i < ${#_MC_SURVEY_IDS[@]}; i++)); do
    id=${_MC_SURVEY_IDS[i]}
    heading=${country:-${_MC_SURVEY_GROUPS[i]}}

    if [[ $heading != "$group" ]]; then
      group=$heading
      _MENU_ROWS+=('')
      _MENU_ROW_LABELS+=("$group")
      _LIST_ITEMS+=(0)
    fi

    _MENU_ROWS+=("$id")
    _MENU_ROW_LABELS+=("${_MC_MIRROR_NAME[$id]}")
    _LIST_ITEMS+=(1)
    [[ ${_MC_LATENCY[$id]:-} != 'online '* ]] || online=$((online + 1))
    [[ -n ${_MC_LATENCY[$id]:-} ]] || unchecked=$((unchecked + 1))
  done

  headline='Choose a mirror'
  [[ -z $_MENU_FILTER_KIND ]] || kind=$(menu_kind_label "$_MENU_FILTER_KIND")
  printf -v note 'Country: %s (c)   Type: %s (t)   %d of %d shown, %d online' \
    "${country:-All}" "$kind" ${#_MC_SURVEY_IDS[@]} "$total" "$online"
  ((unchecked == 0)) || note+=", $unchecked not checked"
  menu_heading "$headline" "$note"
}

menu_mirror_row() {
  local id=${_MENU_ROWS[$1]} name result label style width kind='' bandwidth=''
  local mark=' ' mark_styled=' '

  if [[ -z $id ]]; then
    _ROW_STYLED=$_TERM_S_HEADING${_MENU_ROW_LABELS[$1]}$_TERM_S_OFF
    return
  fi

  # The country, the latency, and the space around them take 21 columns. A
  # screen of 52 columns also has room for the bandwidth, which takes 10, and one
  # of 76 for the type, which takes 12.
  width=$((_TERM_COLS - 21))

  if ((_TERM_COLS >= 52)); then
    width=$((width - 10))
    mirror_bandwidth "$id"
    printf -v bandwidth '  %8s' "$_MC_MIRROR_BANDWIDTH_LABEL"
  fi

  if ((_TERM_COLS >= 76)); then
    width=$((width - 12))
    printf -v kind '  %-10s' "${_MC_MIRROR_KIND[$id]}"
    kind=$_TERM_S_DIM$kind$_TERM_S_OFF
  fi

  ((width <= 48)) || width=48
  term_fit "${_MENU_ROW_LABELS[$1]}" "$width"
  name=$_TERM_FIT

  result=${_MC_LATENCY[$id]:-}
  latency_grade "$result"
  case $_MC_LATENCY_GRADE in
    good) style=$_TERM_S_GOOD ;;
    fair) style=$_TERM_S_FAIR ;;
    slow | bad) style=$_TERM_S_BAD ;;
    *) style=$_TERM_S_DIM ;;
  esac

  if text_contains_word "$_MENU_IN_USE" "$id"; then
    mark=$_MC_G_ON
    mark_styled=$_TERM_S_KEY$mark$_TERM_S_OFF
  fi

  latency_label "$result"
  printf -v label '%9s' "$_MC_LATENCY_LABEL"
  _ROW_STYLED="$mark_styled $name  $_TERM_S_DIM${_MC_MIRROR_COUNTRY[$id]}$_TERM_S_OFF$kind  $style$label$_TERM_S_OFF$_TERM_S_DIM$bandwidth$_TERM_S_OFF"
}

menu_mirror_detail() {
  local id=${_MENU_ROWS[$1]:-} said bandwidth

  [[ -n $id ]] || return 0

  latency_label "${_MC_LATENCY[$id]:-}"

  case ${_MC_LATENCY[$id]:-} in
    'online '*) said="answered in $_MC_LATENCY_LABEL" ;;
    'missing '*) said='lacks this release' ;;
    'http '*) said="answered $_MC_LATENCY_LABEL" ;;
    'tls '*) said='failed the TLS handshake' ;;
    'offline '*) said='did not answer in time' ;;
    *) said='not checked' ;;
  esac

  mirror_bandwidth "$id"
  bandwidth=$_MC_MIRROR_BANDWIDTH_LABEL
  [[ $bandwidth != '*' ]] || bandwidth='not listed'
  _ROW_STYLED="$_TERM_S_KEY${_MC_MIRROR_URL[$id]}$_TERM_S_OFF  id $id, $said, bandwidth $bandwidth"
}

# Lists the mirrors and switches to the chosen one.
menu_switch() {
  local cursor id

  survey_supported
  if ((${#_MC_SURVEY_IDS[@]} == 0)); then
    menu_run_action 'Switch to a mirror' survey_none
    return
  fi

  menu_read_in_use

  # The first visit lists the mirrors without waiting for the slow ones, and later
  # visits show what it found. "r" asks every mirror again and waits for all.
  if [[ $_MENU_CHECKED == no ]]; then
    _MC_LATENCY_WAIT=$_MC_SURVEY_LATENCY_WAIT
    menu_check_mirrors
    _MC_LATENCY_WAIT=''
    _MENU_CHECKED=yes
  fi

  _MENU_FILTER_COUNTRY=''
  _MENU_FILTER_KIND=''
  _LIST_CURSOR=0

  while true; do
    menu_mirror_entries

    # A narrow terminal cuts the line off, so the keys to leave come early.
    _SCREEN_HINTS=("$_MC_G_ARROWS" move Enter select q back c country t type r recheck a reset)

    while true; do
      screen_list menu_mirror_row menu_mirror_detail ''
      cursor=$_LIST_CURSOR
      case $_SCREEN_KEY in
        enter)
          id=${_MENU_ROWS[_LIST_CURSOR]}
          menu_run_action "Switch to ${_MC_MIRROR_NAME[$id]}" menu_apply "$id"
          return
          ;;
        c)
          if menu_choose_country; then cursor=0; fi
          break
          ;;
        t)
          if menu_choose_kind; then cursor=0; fi
          break
          ;;
        a)
          _MENU_FILTER_COUNTRY=''
          _MENU_FILTER_KIND=''
          cursor=0
          break
          ;;
        r)
          _MC_LATENCY=()
          menu_check_mirrors
          cursor=0
          break
          ;;
        q | esc | closed) return 0 ;;
      esac
    done

    _LIST_CURSOR=$cursor
  done
}

# --- measuring ---------------------------------------------------------------

# What the speed test found about the mirror of each row of _MENU_ROWS: its speed
# in bytes per second, and what survey_status says.
_MENU_SPEEDS=()
_MENU_GRADES=()
_MENU_STATUSES=()

menu_measured_row() {
  local id=${_MENU_ROWS[$1]} name speed=- style width=16 country='' country_styled=''
  local mark=' ' mark_styled=' '

  # The speed, the status, and the space around them take 30 columns. A screen
  # of 52 columns also has room for the country.
  ((_TERM_COLS >= 52 || _TERM_COLS - 30 >= width)) || width=$((_TERM_COLS - 30))

  if [[ -z $id ]]; then
    term_fit MIRROR "$width"
    name=$_TERM_FIT
    ((_TERM_COLS < 52)) || country=' CC'
    printf -v _ROW_STYLED '  %s%s  %-9s  STATUS' "$name" "$country" SPEED
    _ROW_STYLED=$_TERM_S_HEADING$_ROW_STYLED$_TERM_S_OFF
    return
  fi

  term_fit "$id" "$width"
  name=$_TERM_FIT
  if ((_MENU_SPEEDS[$1] != 0)); then
    survey_speed "${_MENU_SPEEDS[$1]}"
    speed=$_MC_SURVEY_SPEED
  fi

  printf -v speed '%9s' "$speed"

  if ((_TERM_COLS >= 52)); then
    printf -v country ' %-2s' "${_MC_MIRROR_COUNTRY[$id]}"
    country_styled=$_TERM_S_DIM$country$_TERM_S_OFF
  fi

  case ${_MENU_GRADES[$1]} in
    good) style=$_TERM_S_GOOD ;;
    fair) style=$_TERM_S_FAIR ;;
    bad) style=$_TERM_S_BAD ;;
    *) style=$_TERM_S_DIM ;;
  esac

  if text_contains_word "$_MENU_IN_USE" "$id"; then
    mark=$_MC_G_ON
    mark_styled=$_TERM_S_KEY$mark$_TERM_S_OFF
  fi

  _ROW_STYLED="$mark_styled $name$country_styled  $speed  $style${_MENU_STATUSES[$1]}$_TERM_S_OFF"
}

# Lists what the speed test found until a key that leaves the list, which is in
# _SCREEN_KEY.
menu_measured() {
  local note speed id grade status

  # The first row holds the names of the columns.
  _MENU_ROWS=('')
  _MENU_SPEEDS=(0)
  _MENU_GRADES=('')
  _MENU_STATUSES=('')
  _LIST_ITEMS=(0)

  {
    IFS= read -r note
    while read -r speed id _ grade status; do
      _MENU_ROWS+=("$id")
      _MENU_SPEEDS+=("$speed")
      _MENU_GRADES+=("$grade")
      _MENU_STATUSES+=("$status")
      _LIST_ITEMS+=(1)
    done
  } <"$_MC_SURVEY_RESULTS"

  menu_read_in_use
  menu_heading 'Test' "$note"
  _SCREEN_HINTS=(Enter switch a 'test all' q back)
  _LIST_CURSOR=1
  term_drain

  while true; do
    screen_list menu_measured_row '' ''
    case $_SCREEN_KEY in
      enter | a | q | esc | closed) return 0 ;;
    esac
  done
}

# Measures the mirrors and lists them, to switch to one from there.
menu_test() {
  local id

  _MC_OPT_ALL=no

  while true; do
    : >"$_MC_SURVEY_RESULTS"
    menu_execute 'Test' flow_test

    # A test that failed, was interrupted, or found no mirror to measure says so
    # where it ran.
    if ((_MENU_STATUS != 0)) || [[ -e $_MC_INTERRUPT_MARK || ! -s $_MC_SURVEY_RESULTS ]]; then
      menu_result "$_MENU_STATUS" no
      return
    fi

    menu_measured
    case $_SCREEN_KEY in
      enter) break ;;
      a) _MC_OPT_ALL=yes ;;
      *) return 0 ;;
    esac
  done

  id=${_MENU_ROWS[_LIST_CURSOR]}
  menu_run_action "Switch to ${_MC_MIRROR_NAME[$id]}" menu_apply "$id"
}

# --- restoring ---------------------------------------------------------------

menu_backup_row() {
  _ROW_STYLED=${_MENU_BACKUP_LABELS[$1]}
  ((_LIST_ITEMS[$1])) || _ROW_STYLED=$_TERM_S_HEADING$_ROW_STYLED$_TERM_S_OFF
}

# Lists the backups and restores the chosen one.
menu_restore() {
  local directory created label i first=no
  local -a backups=() labels=()

  while IFS= read -r directory; do
    # The time is cut as text, since date does not parse it everywhere.
    created=$(backup_meta "$directory" created)
    printf -v label '  %-20s  %s' "${created:0:10} ${created:11:5}" \
      "$(backup_meta "$directory" source)"

    # The newest backup comes first.
    backups=("${directory##*/}" ${backups[@]+"${backups[@]}"})
    labels=("$label" ${labels[@]+"${labels[@]}"})

    # The first backup holds the files as they were before any apply.
    [[ ${directory##*/} != 0001-* ]] || first=yes
  done < <(backup_list)

  if ((${#backups[@]} == 0)); then
    menu_run_action 'Restore' flow_backups
    return
  fi

  # The first row holds the names of the columns.
  printf -v label '  %-20s  %s' 'CHANGED AT (UTC)' 'SWITCHED TO'
  _MENU_BACKUPS=('' "${backups[@]}")
  _MENU_BACKUP_LABELS=("$label" "${labels[@]}")

  if [[ $first == yes ]]; then
    _MENU_BACKUPS+=(0001)
    _MENU_BACKUP_LABELS+=('  Before the first change')
  fi

  _LIST_ITEMS=(0)
  for ((i = 1; i < ${#_MENU_BACKUPS[@]}; i++)); do
    _LIST_ITEMS+=(1)
  done

  _LIST_CURSOR=1
  menu_heading 'Restore' 'Undoing a change also undoes every later one.'
  _SCREEN_HINTS=(Enter restore q back)

  while true; do
    screen_list menu_backup_row '' ''
    case $_SCREEN_KEY in
      enter)
        menu_run_action 'Restore' menu_restore_backup "${_MENU_BACKUPS[_LIST_CURSOR]}"
        return
        ;;
      q | esc | closed) return 0 ;;
    esac
  done
}

# --- the interface -----------------------------------------------------------

# Ends the interface, however it ends: puts the terminal back, shows the errors
# that the user still needs, and removes the files of the interface.
menu_exit() {
  local line

  term_leave
  if [[ -s $_MC_LOG_ERRORS ]]; then
    while IFS= read -r line; do
      # The terminal may be gone by now.
      printf '%sError:%s %s\n' "$_MC_C_RED" "$_MC_C_OFF" "$line" >&2 || break
    done <"$_MC_LOG_ERRORS"
  fi

  rm -rf "$_MENU_DIRECTORY"
}

menu_run() {
  detect_system
  location_detect
  term_init_style
  _MC_MENU=yes

  _MENU_DIRECTORY=$(mktemp -d "${TMPDIR:-/tmp}/mirrorctl.XXXXXX") ||
    die "$_MC_EXIT_ERROR" "Cannot create a temporary directory"
  _MENU_OUTPUT=$_MENU_DIRECTORY/output
  _MC_INTERRUPT_MARK=$_MENU_DIRECTORY/interrupted
  _MC_CHANGE_MARK=$_MENU_DIRECTORY/changed
  _MC_SURVEY_RESULTS=$_MENU_DIRECTORY/measured

  trap menu_exit EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  term_enter

  # From here on, an error would leave the screen with the interface.
  _MC_LOG_ERRORS=$_MENU_DIRECTORY/errors
  menu_read_sources

  while [[ $_MENU_QUIT == no ]]; do
    menu_main
    case $_MENU_CHOICE in
      switch) menu_switch ;;
      auto) menu_run_action 'Switch to the fastest mirror' menu_apply auto ;;
      official) menu_run_action 'Switch back to the official sources' menu_apply official ;;
      status) menu_status ;;
      test) menu_test ;;
      restore) menu_restore ;;
      quit) _MENU_QUIT=yes ;;
    esac
  done
}
