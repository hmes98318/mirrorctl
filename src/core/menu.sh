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
# The style of each line of the messages on screen, and of the message that
# menu_message_style looked at.
_MENU_LINE_STYLES=()
_MENU_STYLE=''
# The action chosen in the main menu, and its row, where the cursor returns.
_MENU_CHOICE=''
_MENU_MAIN_CURSOR=0
# The filters of the mirror list: a country code and a kind of mirror, each empty
# to show all.
_MENU_FILTER_COUNTRY=''
_MENU_FILTER_KIND=''

# The main menu: an action and its label for each row.
_MENU_ACTIONS=(switch official status test restore quit)
_MENU_LABELS=(
  'Switch to a mirror'
  'Switch back to the official sources'
  'Show the current sources'
  'Test mirror speed'
  'Restore a backup'
  'Quit'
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

# menu_heading HEADLINE [NOTE]: sets the texts above a view.
menu_heading() {
  _SCREEN_HEADLINE_STYLE=''
  _PAGER_LEFT=0
  _PAGER_FRAMED=no
  _SCREEN_TITLE="mirrorctl $_MC_VERSION"
  _SCREEN_CONTEXT="$_MC_OS_PRETTY, $_MC_ARCH"
  _SCREEN_HEADLINE=$1
  _SCREEN_NOTE=${2-}
}

menu_main_row() {
  printf -v _ROW_PLAIN '%d  %s' $(($1 + 1)) "${_MENU_LABELS[$1]}"
  _ROW_STYLED="$_TERM_S_KEY$(($1 + 1))$_TERM_S_OFF  ${_MENU_LABELS[$1]}"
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

# What menu_fit_names made of a list of repositories.
_MENU_FITTED=''

# menu_fit_names NAMES WIDTH: sets _MENU_FITTED to as many of the leading names
# of the comma-separated NAMES as fit in WIDTH characters, followed by the number
# of the others.
menu_fit_names() {
  local all=$1 width=$2 candidate suffix k
  local -a parts=()

  _MENU_FITTED=$all
  ((${#all} > width)) || return 0

  IFS=',' read -r -a parts <<<"$all"
  _MENU_FITTED=''

  for ((k = 0; k < ${#parts[@]}; k++)); do
    candidate=${_MENU_FITTED:+$_MENU_FITTED, }${parts[k]# }
    suffix=" +$((${#parts[@]} - k - 1))"
    ((${#candidate} + ${#suffix} <= width)) || break
    _MENU_FITTED=$candidate
  done

  if ((k == 0)); then
    # Not even the first name fits.
    suffix=''
    ((${#parts[@]} == 1)) || suffix=" +$((${#parts[@]} - 1))"
    menu_cut "${parts[0]}" $((width - ${#suffix}))
    _MENU_FITTED+=$suffix
  else
    _MENU_FITTED+=" +$((${#parts[@]} - k))"
  fi
}

# menu_cut TEXT WIDTH: sets _MENU_FITTED to TEXT, shortened with dots when it is
# longer than WIDTH characters.
menu_cut() {
  _MENU_FITTED=$1
  ((${#1} <= $2)) || _MENU_FITTED=${1:0:$2>3?$2-3:0}...
}

# Sets the banner of the main menu: a warning about a release that has ended, and
# the sources in use.
menu_main_banner() {
  _SCREEN_BANNER=()
  if [[ $_MC_EOL == yes ]]; then
    menu_banner_row 'Warning: this release has reached its end of life: no regular security updates' \
      "$_TERM_S_FAIR"
    # A very short screen needs the row for the list.
    ((_TERM_ROWS < 14)) || _SCREEN_BANNER+=('')
  fi

  menu_sources_banner
}

# Adds to the banner a row for each host of _MENU_SOURCES, as many as the screen
# has room for.
menu_sources_banner() {
  local i host class label names style total=${#_MENU_SOURCES[@]}
  local shown room width=0 label_width=0 names_width line

  # The menu takes 14 rows with its header and footer, and the banner two more
  # for its title and the blank line below it.
  room=$((_TERM_ROWS - 16 - ${#_SCREEN_BANNER[@]}))
  ((room <= 6)) || room=6
  # A screen that has room for one row only gives up the blank line below the
  # list.
  ((room > 0 || _TERM_ROWS < 14)) || room=1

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
  ((width <= _TERM_COLS - 7)) || width=$((_TERM_COLS - 7))
  names_width=$((_TERM_COLS - width - label_width - 10))

  if ((names_width < 8)); then
    names_width=0
    label_width=$((_TERM_COLS - width - 7))
  fi

  menu_banner_row 'Current sources' "$_TERM_S_HEADING"
  for ((i = 0; i < shown; i++)); do
    IFS='|' read -r host class label names <<<"${_MENU_SOURCES[i]}"

    case $class in
      official) style=$_TERM_S_GOOD ;;
      catalog) style=$_TERM_S_KEY ;;
      *) style=$_TERM_S_FAIR ;;
    esac

    term_fit "$host" "$width"
    line="     $_TERM_S_BOLD$_TERM_FIT$_TERM_S_OFF"

    # A few characters would say nothing.
    if ((label_width >= 8)); then
      menu_cut "$label" "$label_width"
      term_fit "$_MENU_FITTED" "$label_width"
      line+="  $style$_TERM_FIT$_TERM_S_OFF"
    fi

    if ((names_width > 0)); then
      menu_fit_names "$names" "$names_width"
      line+="  $_TERM_S_DIM$_MENU_FITTED$_TERM_S_OFF"
    fi

    _SCREEN_BANNER+=("$line")
  done

  ((shown == total)) ||
    menu_banner_row "  +$((total - shown)) more (3 shows all)" "$_TERM_S_DIM"
  ((_TERM_ROWS < 16)) || _SCREEN_BANNER+=('')
}

# menu_banner_row TEXT STYLE: adds a row of one style to the banner.
menu_banner_row() {
  term_fit "$1" $((_TERM_COLS - 3))
  _SCREEN_BANNER+=("   $2$_TERM_FIT$_TERM_S_OFF")
}

# Shows the main menu and sets _MENU_CHOICE to the chosen action.
menu_main() {
  menu_heading 'What do you want to do?' "$(location_describe)"
  _SCREEN_HINTS=("$_TERM_G_ARROWS" move Enter select q quit)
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

  # Only the main menu has a banner.
  _SCREEN_BANNER=()
  _MENU_MAIN_CURSOR=$_LIST_CURSOR
  _MENU_CHOICE=${_MENU_ACTIONS[_LIST_CURSOR]}
}

# menu_message_style LINE: sets _MENU_STYLE to the style of a message.
menu_message_style() {
  case $1 in
    '==> '* | '--- '*) _MENU_STYLE=$_TERM_S_HEADING ;;
    'Warning: '*) _MENU_STYLE=$_TERM_S_FAIR ;;
    'Error: '* | -*) _MENU_STYLE=$_TERM_S_BAD ;;
    'Done: '* | 'Restored '* | 'No changes needed'* | +*) _MENU_STYLE=$_TERM_S_GOOD ;;
    '    '*) _MENU_STYLE=$_TERM_S_DIM ;;
    *) _MENU_STYLE='' ;;
  esac
}

# menu_style_message LINE INDEX: styles a line of the messages on screen.
menu_style_message() {
  _ROW_STYLED=${_MENU_LINE_STYLES[$2]-}
}

# menu_wrap TEXT STYLE: adds a message to the pager, wrapped to the screen.
menu_wrap() {
  screen_wrap "$1" $((_TERM_COLS - 2))
  while ((${#_MENU_LINE_STYLES[@]} < ${#_PAGER_LINES[@]})); do
    _MENU_LINE_STYLES+=("$2")
  done
}

# Fits the messages of the action, and its question, to the width of the screen.
menu_task_layout() {
  local line

  _PAGER_LINES=()
  _MENU_LINE_STYLES=()

  while IFS= read -r line || [[ -n $line ]]; do
    menu_message_style "$line"
    menu_wrap "$line" "$_MENU_STYLE"
  done <"$_MENU_OUTPUT"

  [[ -z $_MENU_QUESTION ]] || menu_wrap "$_MENU_QUESTION" "$_TERM_S_KEY"
}

# Draws the end of the messages of the running action.
menu_task_draw() {
  term_size
  screen_fits || return 0

  if [[ -n $_MENU_QUESTION ]]; then
    menu_heading "$_MENU_TASK" 'Answer the question below.'
    _SCREEN_HINTS=(y yes n no "$_TERM_G_ARROWS" scroll)
  else
    menu_heading "$_MENU_TASK" 'Working...'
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
  local headline=Finished style='' note=$_MENU_TASK top=0

  if [[ -e $_MC_INTERRUPT_MARK ]] || (($1 == 130)); then
    headline=Interrupted
    style=$_TERM_S_FAIR
    top=1000000
  elif (($1 != 0)); then
    headline=Failed
    style=$_TERM_S_BAD
    top=1000000
  elif [[ $2 == yes ]]; then
    headline=Done
    style=$_TERM_S_GOOD
    top=1000000
  fi

  (($1 == 0)) || note+=" (exit status $1)"
  menu_heading "$headline" "$note"
  _SCREEN_HEADLINE_STYLE=$style
  _SCREEN_HINTS=(Enter menu "$_TERM_G_ARROWS" scroll)
  [[ $headline != Done ]] || _SCREEN_HINTS=(Enter quit m 'main menu' "$_TERM_G_ARROWS" scroll)

  # The end tells how it went; a report that changed nothing reads from the top.
  _PAGER_TOP=$top
  term_drain

  while true; do
    screen_pager menu_style_message menu_task_layout
    case $headline:$_SCREEN_KEY in
      Done:enter | Done:q | Done:closed)
        _MENU_QUIT=yes
        return 0
        ;;
      Done:m | Done:esc) return 0 ;;
      Done:*) ;;
      *:enter | *:q | *:esc | *:closed) return 0 ;;
    esac
  done
}

# menu_run_action NAME COMMAND...: runs a command inside the interface, showing
# its messages as they arrive, and then lets the user read them. It runs in a
# subshell, so that its failure ends the action only.
menu_run_action() {
  local status changed=no

  _MENU_TASK=$1
  shift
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
  menu_result "$status" "$changed"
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

# Fits the review to the width of the screen: the warnings of the running action,
# which the view would otherwise hide, and then the changes.
menu_review_layout() {
  local line
  _PAGER_LINES=()
  while IFS= read -r line; do
    [[ $line != 'Warning: '* ]] || screen_wrap "$line" $((_TERM_COLS - 6))
  done <"$_MENU_OUTPUT"
  _MENU_REVIEW_WARNINGS=${#_PAGER_LINES[@]}
  mapfile -t -O "$_MENU_REVIEW_WARNINGS" _PAGER_LINES <"$_MC_STAGE/review"
}

# Shows the planned changes and succeeds when the user wants them applied.
menu_review() {
  local accepted=no

  # The pager shows its own colors, so the text must come without any.
  log_plain plan_show >"$_MC_STAGE/review"

  menu_heading 'Review the changes' 'Nothing has been written yet.'
  _PAGER_FRAMED=yes
  _SCREEN_HINTS=(Enter apply q cancel "$_TERM_G_ARROWS" scroll "$_TERM_G_SIDEWAYS" sideways)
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

  [[ $accepted == yes ]] || return 1

  # The messages say which files change.
  plan_list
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

menu_style_status() {
  case $1 in
    /*) _ROW_STYLED=$_TERM_S_HEADING ;;
    '  official  enabled'* | '  official  deb'*) _ROW_STYLED=$_TERM_S_GOOD ;;
    '  official  disabled'*) _ROW_STYLED=$_TERM_S_DIM ;;
    '  kept'*) _ROW_STYLED=$_TERM_S_FAIR ;;
  esac
}

# Shows the output of the status command in a pager.
menu_status() {
  local output

  # A system that cannot be read explains why in the same output.
  set +e
  output=$(
    set -e
    log_plain flow_status 2>&1
  )
  set -e

  mapfile -t _PAGER_LINES <<<"$output"
  menu_heading 'Current sources' 'Official repositories can be switched; the others are kept.'
  _SCREEN_HINTS=(q back "$_TERM_G_ARROWS" scroll "$_TERM_G_SIDEWAYS" sideways)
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
  _ROW_PLAIN=${_MENU_PICK_LABELS[$1]}
  if ((_LIST_ITEMS[$1])); then
    _ROW_STYLED=$_ROW_PLAIN
  else
    _ROW_STYLED=$_TERM_S_HEADING$_ROW_PLAIN$_TERM_S_OFF
  fi
}

# menu_pick_add VALUE LABEL SELECTABLE: adds a row to the picker; SELECTABLE is 0
# for a heading.
menu_pick_add() {
  _MENU_PICK_VALUES+=("$1")
  _MENU_PICK_LABELS+=("$2")
  _LIST_ITEMS+=("$3")
}

# menu_pick HEADLINE: lets the user choose a row of the picker, starting at
# _LIST_CURSOR, and sets _MENU_PICKED to its value; fails when they back out.
menu_pick() {
  menu_heading "$1" 'The numbers count the mirrors that the other filter leaves.'
  _SCREEN_HINTS=("$_TERM_G_ARROWS" move Enter select q back)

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
          label=$(location_country_name "$country")
          printf '%s %s\n' "${label// /_}" "$country"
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

# Draws the progress of the latency checks.
menu_progress() {
  local width=30 bar
  printf -v bar '%*s' $(($1 * width / $2)) ''
  screen_header
  term_row
  term_fit "${bar// /#}" "$width"
  term_row "   [$_TERM_S_GOOD$_TERM_FIT$_TERM_S_OFF] $1/$2 mirrors"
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
  local i id group='' heading country='' kind=All total online=0 headline note

  survey_supported
  total=${#_MC_SURVEY_IDS[@]}
  survey_filter "$_MENU_FILTER_COUNTRY" "$_MENU_FILTER_KIND"
  survey_sort
  [[ -z $_MENU_FILTER_COUNTRY ]] || country=$(location_country_name "$_MENU_FILTER_COUNTRY")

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
  done

  headline='Choose a mirror'
  [[ -z $_MENU_FILTER_KIND ]] || kind=$(menu_kind_label "$_MENU_FILTER_KIND")
  printf -v note 'Country: %s (c)   Type: %s (t)   %d of %d shown, %d online' \
    "${country:-All}" "$kind" ${#_MC_SURVEY_IDS[@]} "$total" "$online"
  menu_heading "$headline" "$note"
}

menu_mirror_row() {
  local id=${_MENU_ROWS[$1]} name result label style width kind='' kind_plain='' bandwidth=''

  if [[ -z $id ]]; then
    _ROW_PLAIN=${_MENU_ROW_LABELS[$1]}
    _ROW_STYLED=$_TERM_S_HEADING$_ROW_PLAIN$_TERM_S_OFF
    return
  fi

  # The country, the latency, and the space around them take 21 columns. A
  # screen of 52 columns also has room for the bandwidth, which takes 10, and one
  # of 76 for the type, which takes 12.
  width=$((_TERM_COLS - 21))

  if ((_TERM_COLS >= 52)); then
    width=$((width - 10))
    printf -v bandwidth '  %8s' "$(mirror_bandwidth "$id")"
  fi

  if ((_TERM_COLS >= 76)); then
    width=$((width - 12))
    printf -v kind_plain '  %-10s' "${_MC_MIRROR_KIND[$id]}"
    kind=$_TERM_S_DIM$kind_plain$_TERM_S_OFF
  fi

  ((width <= 48)) || width=48
  term_fit "${_MENU_ROW_LABELS[$1]}" "$width"
  name=$_TERM_FIT

  result=${_MC_LATENCY[$id]:-}
  case $(latency_grade "$result") in
    good) style=$_TERM_S_GOOD ;;
    fair) style=$_TERM_S_FAIR ;;
    slow | bad) style=$_TERM_S_BAD ;;
    *) style=$_TERM_S_DIM ;;
  esac

  printf -v label '%9s' "$(latency_label "$result")"
  _ROW_PLAIN="  $name  ${_MC_MIRROR_COUNTRY[$id]}$kind_plain  $label$bandwidth"
  _ROW_STYLED="  $name  $_TERM_S_DIM${_MC_MIRROR_COUNTRY[$id]}$_TERM_S_OFF$kind  $style$label$_TERM_S_OFF$_TERM_S_DIM$bandwidth$_TERM_S_OFF"
}

menu_mirror_detail() {
  local id=${_MENU_ROWS[$1]:-} said bandwidth

  [[ -n $id ]] || return 0

  case ${_MC_LATENCY[$id]:-} in
    'online '*) said="answered in $(latency_label "${_MC_LATENCY[$id]}")" ;;
    'missing '*) said='lacks this release' ;;
    'http '*) said="answered $(latency_label "${_MC_LATENCY[$id]}")" ;;
    'tls '*) said='failed the TLS handshake' ;;
    'offline '*) said='did not answer in time' ;;
    *) said='not checked' ;;
  esac

  bandwidth=$(mirror_bandwidth "$id")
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

  menu_check_mirrors
  _MENU_FILTER_COUNTRY=''
  _MENU_FILTER_KIND=''
  _LIST_CURSOR=0

  while true; do
    menu_mirror_entries

    # A narrow terminal cuts the line off, so the keys to leave come early.
    _SCREEN_HINTS=("$_TERM_G_ARROWS" move Enter select q back c country t type r recheck a reset)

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

# --- restoring ---------------------------------------------------------------

menu_backup_row() {
  _ROW_PLAIN=${_MENU_BACKUP_LABELS[$1]}
  _ROW_STYLED=$_ROW_PLAIN
}

# Lists the backups and restores the chosen one.
menu_restore() {
  local directory label i first=no
  local -a backups=() labels=()

  while IFS= read -r directory; do
    printf -v label 'Undo the apply of %s to %s' "$(backup_meta "$directory" created)" \
      "$(backup_meta "$directory" source)"

    # The newest backup comes first.
    backups=("${directory##*/}" ${backups[@]+"${backups[@]}"})
    labels=("$label" ${labels[@]+"${labels[@]}"})

    # The first backup holds the files as they were before any apply.
    [[ ${directory##*/} != 0001-* ]] || first=yes
  done < <(backup_list)

  if ((${#backups[@]} == 0)); then
    menu_run_action 'Restore a backup' flow_backups
    return
  fi

  _MENU_BACKUPS=("${backups[@]}")
  _MENU_BACKUP_LABELS=("${labels[@]}")

  if [[ $first == yes ]]; then
    _MENU_BACKUPS+=(0001)
    _MENU_BACKUP_LABELS+=('Restore the state before the first apply')
  fi

  _LIST_ITEMS=()
  for ((i = 0; i < ${#_MENU_BACKUPS[@]}; i++)); do
    _LIST_ITEMS+=(1)
  done

  _LIST_CURSOR=0
  menu_heading 'Restore a backup' 'Undoing an apply also undoes every later one.'
  _SCREEN_HINTS=("$_TERM_G_ARROWS" move Enter select q back)

  while true; do
    screen_list menu_backup_row '' ''
    case $_SCREEN_KEY in
      enter)
        menu_run_action 'Restore a backup' \
          menu_restore_backup "${_MENU_BACKUPS[_LIST_CURSOR]}"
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
      official) menu_run_action 'Switch back to the official sources' menu_apply official ;;
      status) menu_status ;;
      test) menu_run_action 'Test mirror speed' flow_test ;;
      restore) menu_restore ;;
      quit) _MENU_QUIT=yes ;;
    esac
  done
}
