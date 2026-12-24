# shellcheck shell=bash
# The two kinds of full-screen views: a list to choose from and a pager for long
# text. Both redraw when a key moves them or the terminal changes size, and
# return any other key to their caller.

# Texts above the view, each left out when empty: the two sides of the title
# line, and below it a note about the view.
_SCREEN_TITLE=''
_SCREEN_CONTEXT=''
_SCREEN_NOTE=''
# Further rows between the title line and the note, with their styles.
_SCREEN_BANNER=()
# Pairs of a key and what it does, for the line of key hints, which follows the
# content when _SCREEN_FOOTER_FOLLOWS is "yes" and stays at the bottom otherwise.
_SCREEN_HINTS=()
_SCREEN_FOOTER_FOLLOWS=no
# The key that ended the view.
_SCREEN_KEY=''
# What screen_header_rows counted last.
_SCREEN_HEADER_ROWS=0

# Smallest terminal that a view fits in.
_SCREEN_MIN_ROWS=10
_SCREEN_MIN_COLS=40

# The list: one number per row, 1 for a row that can be chosen and 0 for a
# heading, and the chosen row.
_LIST_ITEMS=()
_LIST_CURSOR=0
_LIST_TOP=0
# What a row renderer returns: the row with its styles.
_ROW_STYLED=''
# A style of the pager may give the line with its own colors instead.
_ROW_PAINTED=''

# The pager: the lines to show, the first line and column in view, "yes" to draw
# a frame around the lines, and the line that pager_line prepared last.
_PAGER_LINES=()
_PAGER_TOP=0
_PAGER_LEFT=0
_PAGER_FRAMED=no
_PAGER_TEXT=''
# What pager_height found last.
_PAGER_HEIGHT=0

# Starts a frame with the title line, the banner, and the note.
screen_header() {
  local left=" $_SCREEN_TITLE" line used gap i

  term_frame_begin

  if [[ -n $_SCREEN_TITLE ]]; then
    term_fit "$left" "$_TERM_COLS"
    line=$_TERM_S_BOLD$_TERM_FIT

    # The system goes to the right, when both fit.
    text_columns "$left"
    used=$_TEXT_COLUMNS
    text_columns "$_SCREEN_CONTEXT"
    if ((used + _TEXT_COLUMNS + 3 <= _TERM_COLS)); then
      printf -v gap '%*s' $((_TERM_COLS - used - _TEXT_COLUMNS - 1)) ''
      line=$_TERM_S_BOLD$left$_TERM_S_OFF$gap$_TERM_S_DIM$_SCREEN_CONTEXT
    fi

    term_row "$line$_TERM_S_OFF"
    term_row
  fi

  for ((i = 0; i < ${#_SCREEN_BANNER[@]}; i++)); do
    term_row "${_SCREEN_BANNER[i]}"
  done

  if [[ -n $_SCREEN_NOTE ]]; then
    term_fit "$_SCREEN_NOTE" $((_TERM_COLS - 1))
    term_row " $_TERM_S_DIM$_TERM_FIT$_TERM_S_OFF"
  fi
}

# Sets _SCREEN_HEADER_ROWS to the number of rows that screen_header takes.
screen_header_rows() {
  _SCREEN_HEADER_ROWS=${#_SCREEN_BANNER[@]}
  [[ -z $_SCREEN_TITLE ]] || _SCREEN_HEADER_ROWS=$((_SCREEN_HEADER_ROWS + 2))
  [[ -z $_SCREEN_NOTE ]] || _SCREEN_HEADER_ROWS=$((_SCREEN_HEADER_ROWS + 1))
}

# Adds the line of key hints. A line too long for the screen loses its
# separators, and then half of its space, as the terminal does not wrap.
screen_footer() {
  local i plain='' line='' separator=' ' between=$((${#_SCREEN_HINTS[@]} / 2 - 1))

  for ((i = 0; i + 1 < ${#_SCREEN_HINTS[@]}; i += 2)); do
    plain+="  ${_SCREEN_HINTS[i]} ${_SCREEN_HINTS[i + 1]}"
  done

  # The line stays a column short of the screen, as clearing the rest of a row
  # also clears the column that the cursor is on.
  text_columns "${plain#  }"
  if ((_TEXT_COLUMNS + 3 * between < _TERM_COLS - 1)); then
    separator="  $_TERM_S_DIM|$_TERM_S_OFF  "
  elif ((_TEXT_COLUMNS < _TERM_COLS - 1)); then
    separator='  '
  fi

  for ((i = 0; i + 1 < ${#_SCREEN_HINTS[@]}; i += 2)); do
    line+="${line:+$separator}$_TERM_S_KEY${_SCREEN_HINTS[i]}$_TERM_S_OFF ${_SCREEN_HINTS[i + 1]}"
  done

  if [[ $_SCREEN_FOOTER_FOLLOWS == no ]]; then
    while ((_TERM_DRAWN < _TERM_ROWS - 1)); do
      term_row
    done
  fi

  term_row " $line"
}

# Succeeds when the terminal is large enough; otherwise draws a note instead.
screen_fits() {
  ((_TERM_ROWS < _SCREEN_MIN_ROWS || _TERM_COLS < _SCREEN_MIN_COLS)) || return 0
  term_frame_begin
  term_row 'Terminal too small.'
  term_row "Needs ${_SCREEN_MIN_COLS}x$_SCREEN_MIN_ROWS."
  term_row 'q quits.'
  term_frame_end
  return 1
}

# Waits for a key, or for the terminal to change size, which sets no key.
screen_wait() {
  local rows=$_TERM_ROWS cols=$_TERM_COLS
  while ! term_read_key; do
    term_size
    ((rows == _TERM_ROWS && cols == _TERM_COLS)) || return 0
  done
}

# list_move STEP COUNT: moves the cursor COUNT times in the direction of STEP, to
# the next row that can be chosen, for as long as there is one.
list_move() {
  local n i

  for ((n = 0; n < $2; n++)); do
    for ((i = _LIST_CURSOR + $1; i >= 0 && i < ${#_LIST_ITEMS[@]}; i += $1)); do
      ((! _LIST_ITEMS[i])) || break
    done

    ((i >= 0 && i < ${#_LIST_ITEMS[@]})) || break
    _LIST_CURSOR=$i
  done
}

# list_draw RENDERER DETAIL VISIBLE: draws the list with VISIBLE rows. RENDERER
# is called as "RENDERER INDEX" and DETAIL, when not empty, as "DETAIL INDEX".
list_draw() {
  local renderer=$1 detail=$2 visible=$3 i row total=${#_LIST_ITEMS[@]}

  screen_header

  if ((_LIST_TOP > 0)); then
    term_row "$_TERM_S_DIM   more above$_TERM_S_OFF"
  else
    term_row
  fi

  for ((i = _LIST_TOP; i < _LIST_TOP + visible && i < total; i++)); do
    "$renderer" "$i"
    if ((i == _LIST_CURSOR)); then
      # The chosen row keeps its colors. Its other text takes the style of the
      # selection, and nothing in it stays dim. Keys have that style already, and
      # setting it twice in a row makes some terminals show part of the code.
      row=${_ROW_STYLED//"$_TERM_S_KEY"/}
      row=${row//"$_TERM_S_DIM"/}
      row=${row//"$_TERM_S_OFF"/$_TERM_S_OFF$_TERM_S_SELECTED}
      term_row " $_TERM_S_KEY$_MC_G_CURSOR$_TERM_S_OFF $_TERM_S_SELECTED$row$_TERM_S_OFF"
    else
      term_row "   $_ROW_STYLED"
    fi
  done

  if ((_LIST_TOP + visible < total)); then
    term_row "$_TERM_S_DIM   more below$_TERM_S_OFF"
  else
    term_row
  fi

  if [[ -n $detail ]]; then
    _ROW_STYLED=''
    "$detail" "$_LIST_CURSOR"
    term_row "   $_ROW_STYLED"
  fi

  screen_footer
  term_frame_end
}

# screen_list RENDERER DETAIL BANNER: lets the user move through the list until a
# key that does not move, which is left in _SCREEN_KEY. BANNER, when not empty, is
# called before each frame to fit _SCREEN_BANNER to the size of the screen.
screen_list() {
  local visible

  ((_LIST_CURSOR < ${#_LIST_ITEMS[@]})) || _LIST_CURSOR=0
  ((_LIST_ITEMS[_LIST_CURSOR])) || list_move 1 1
  _LIST_TOP=0
  term_size

  while true; do
    [[ -z $3 ]] || "$3"

    # Below the header come a row above the list, one below it, the detail of the
    # chosen row, and the key hints.
    screen_header_rows
    visible=$((_TERM_ROWS - _SCREEN_HEADER_ROWS - 3))
    [[ -z $2 ]] || visible=$((visible - 1))
    ((_LIST_CURSOR >= _LIST_TOP)) || _LIST_TOP=$_LIST_CURSOR
    ((_LIST_CURSOR < _LIST_TOP + visible)) || _LIST_TOP=$((_LIST_CURSOR - visible + 1))

    # A heading right above the first row belongs on the screen with it.
    if ((_LIST_TOP > 0 && _LIST_TOP == _LIST_CURSOR)) && ((! _LIST_ITEMS[_LIST_TOP - 1])); then
      _LIST_TOP=$((_LIST_TOP - 1))
    fi

    ! screen_fits || list_draw "$1" "$2" "$visible"
    screen_wait

    case $_TERM_KEY in
      '') ;; # only the size changed
      up | k) list_move -1 1 ;;
      down | j) list_move 1 1 ;;
      pageup) list_move -1 "$visible" ;;
      pagedown) list_move 1 "$visible" ;;
      home | g) list_move -1 ${#_LIST_ITEMS[@]} ;;
      end | G) list_move 1 ${#_LIST_ITEMS[@]} ;;
      *)
        _SCREEN_KEY=$_TERM_KEY
        return 0
        ;;
    esac
  done
}

# screen_wrap TEXT WIDTH: appends TEXT to _PAGER_LINES, broken between words into
# lines of at most WIDTH characters; the lines after the first are indented.
screen_wrap() {
  local text=$1 width=$2 piece word_end='^(.*[^ ]) +[^ ]*$'

  text=${text//$'\t'/    }
  text=${text//[[:cntrl:]]/}

  while ((${#text} > width)); do
    piece=${text:0:width+1}
    if [[ $piece =~ $word_end ]]; then
      piece=${BASH_REMATCH[1]}
    else
      piece=${text:0:width}
    fi

    _PAGER_LINES+=("$piece")
    text=${text:${#piece}}
    text=${text#"${text%%[! ]*}"}
    [[ -n $text ]] || return 0
    text="  $text"
  done

  _PAGER_LINES+=("$text")
}

# Sets _PAGER_HEIGHT to how many of _PAGER_LINES fit on the screen: below the
# header come the counter and the key hints, a frame, and a blank row after a
# note.
pager_height() {
  local around=2
  [[ -z $_SCREEN_NOTE ]] || around=3
  [[ $_PAGER_FRAMED == no ]] || around=$((around + 1))
  screen_header_rows
  _PAGER_HEIGHT=$((_TERM_ROWS - _SCREEN_HEADER_ROWS - around))
}

# pager_line STYLE INDEX: sets _PAGER_TEXT to what can be shown of a line, from
# the first column in view on, and _ROW_STYLED to its style.
pager_line() {
  local line=${_PAGER_LINES[$2]//$'\t'/    }
  # Files may hold control characters, which must not reach the terminal.
  line=${line//[[:cntrl:]]/}
  _ROW_STYLED=''
  _ROW_PAINTED=''
  "$1" "$line" "$2"
  _PAGER_TEXT=${line:_PAGER_LEFT}
}

# pager_frame STYLE HEIGHT COUNTER: adds HEIGHT lines inside a frame, whose
# bottom side holds COUNTER.
pager_frame() {
  local i side=$_TERM_S_DIM$_MC_G_SIDE$_TERM_S_OFF

  term_rule $((_TERM_COLS - 4))
  term_row " $_TERM_S_DIM$_MC_G_TOP_LEFT$_TERM_RULE$_MC_G_TOP_RIGHT$_TERM_S_OFF"

  for ((i = _PAGER_TOP; i < _PAGER_TOP + $2; i++)); do
    _ROW_STYLED=''
    _PAGER_TEXT=''
    ((i >= ${#_PAGER_LINES[@]})) || pager_line "$1" "$i"

    term_fit "$_PAGER_TEXT" $((_TERM_COLS - 6))
    # The right side is put at its column, as text beyond ASCII can take fewer
    # columns than it has bytes.
    term_row " $side $_ROW_STYLED$_TERM_FIT$_TERM_S_OFF "$'\e[K\e['"$((_TERM_COLS - 1))G$side"
  done

  # A piece of the side comes before the counter, which has a blank around it.
  term_rule $((_TERM_COLS - 7 - ${#3}))
  term_row " $_TERM_S_DIM$_MC_G_BOTTOM_LEFT$_MC_G_RULE $3 $_TERM_RULE$_MC_G_BOTTOM_RIGHT$_TERM_S_OFF"
}

# pager_draw STYLE: draws the part of _PAGER_LINES that is in view. STYLE is
# called as "STYLE LINE INDEX" and sets _ROW_STYLED to the style of that line, or
# _ROW_PAINTED, outside a frame, to a colored form that fits the screen.
pager_draw() {
  local style=$1 visible i end counter total=${#_PAGER_LINES[@]}

  pager_height
  visible=$_PAGER_HEIGHT
  ((_PAGER_TOP <= total - visible)) || _PAGER_TOP=$((total - visible))
  ((_PAGER_TOP >= 0)) || _PAGER_TOP=0
  end=$((_PAGER_TOP + visible < total ? _PAGER_TOP + visible : total))
  counter="lines $((total > 0 ? _PAGER_TOP + 1 : 0))-$end of $total"

  screen_header
  [[ -z $_SCREEN_NOTE ]] || term_row

  if [[ $_PAGER_FRAMED == yes ]]; then
    pager_frame "$style" "$visible" "$counter"
  else
    for ((i = _PAGER_TOP; i < end; i++)); do
      pager_line "$style" "$i"

      if [[ -n $_ROW_PAINTED ]]; then
        term_row " $_ROW_PAINTED$_TERM_S_OFF"
        continue
      fi

      text_cut "$_PAGER_TEXT" $((_TERM_COLS - 2))
      term_row " $_ROW_STYLED$_TEXT_CUT$_TERM_S_OFF"
    done

    if [[ $_SCREEN_FOOTER_FOLLOWS == no ]]; then
      while ((_TERM_DRAWN < _TERM_ROWS - 2)); do
        term_row
      done
    fi

    # Nothing to count when everything is in view.
    ((total > visible)) || counter=''
    term_row "$_TERM_S_DIM $counter$_TERM_S_OFF"
  fi

  screen_footer
  term_frame_end
}

# screen_pager STYLE LAYOUT: shows _PAGER_LINES from _PAGER_TOP on until a key
# that does not scroll, which is left in _SCREEN_KEY. LAYOUT, when not empty, is
# called before each frame to fit the lines to the size of the screen.
screen_pager() {
  local visible

  term_size

  while true; do
    [[ -z $2 ]] || "$2"
    ! screen_fits || pager_draw "$1"
    pager_height
    visible=$_PAGER_HEIGHT
    screen_wait

    case $_TERM_KEY in
      '') ;; # only the size changed
      up | k) _PAGER_TOP=$((_PAGER_TOP - 1)) ;;
      down | j) _PAGER_TOP=$((_PAGER_TOP + 1)) ;;
      pageup) _PAGER_TOP=$((_PAGER_TOP - visible)) ;;
      pagedown | ' ') _PAGER_TOP=$((_PAGER_TOP + visible)) ;;
      home | g) _PAGER_TOP=0 ;;
      end | G) _PAGER_TOP=${#_PAGER_LINES[@]} ;;
      right) _PAGER_LEFT=$((_PAGER_LEFT + 8)) ;;
      left) _PAGER_LEFT=$((_PAGER_LEFT >= 8 ? _PAGER_LEFT - 8 : 0)) ;;
      *)
        _SCREEN_KEY=$_TERM_KEY
        return 0
        ;;
    esac
  done
}
