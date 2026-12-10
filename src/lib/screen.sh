# shellcheck shell=bash
# The two kinds of full-screen views: a list to choose from and a pager for long
# text. Both redraw when a key moves them or the terminal changes size, and
# return any other key to their caller.

# Plain ASCII texts around the view: the two parts of the title bar, and below it
# a line that names the view and one with a note about it.
_SCREEN_TITLE=''
_SCREEN_CONTEXT=''
_SCREEN_HEADLINE=''
_SCREEN_NOTE=''
# A style added to the headline.
_SCREEN_HEADLINE_STYLE=''
# Further rows between the title bar and the headline, with their styles.
_SCREEN_BANNER=()
# Pairs of a key and what it does, for the bottom line.
_SCREEN_HINTS=()
# The key that ended the view.
_SCREEN_KEY=''

# Smallest terminal that a view fits in.
_SCREEN_MIN_ROWS=10
_SCREEN_MIN_COLS=40

# The list: one number per row, 1 for a row that can be chosen and 0 for a
# heading, and the chosen row.
_LIST_ITEMS=()
_LIST_CURSOR=0
_LIST_TOP=0
# What a row renderer returns: the row without styles, and with them.
_ROW_PLAIN=''
_ROW_STYLED=''

# The pager: the lines to show, the first line and column in view, "yes" to draw
# a frame around the lines, and the line that pager_line prepared last.
_PAGER_LINES=()
_PAGER_TOP=0
_PAGER_LEFT=0
_PAGER_FRAMED=no
_PAGER_TEXT=''

# Starts a frame with the title bar, the banner, the headline, and the note.
screen_header() {
  local left=" $_SCREEN_TITLE" right="  $_SCREEN_CONTEXT " width i

  term_frame_begin
  width=$((_TERM_COLS - ${#left}))
  if ((width > ${#right})); then
    printf -v right '%*s' "$width" "$right"
  fi

  term_fit "$left$right" "$_TERM_COLS"
  term_row "$_TERM_S_TITLE$_TERM_FIT$_TERM_S_OFF"
  term_row

  for ((i = 0; i < ${#_SCREEN_BANNER[@]}; i++)); do
    term_row "${_SCREEN_BANNER[i]}"
  done

  term_fit "$_SCREEN_HEADLINE" $((_TERM_COLS - 3))
  term_row "   $_TERM_S_BOLD$_SCREEN_HEADLINE_STYLE$_TERM_FIT$_TERM_S_OFF"
  term_fit "$_SCREEN_NOTE" $((_TERM_COLS - 3))
  term_row "   $_TERM_S_DIM$_TERM_FIT$_TERM_S_OFF"
}

# Adds the line of key hints at the bottom of the frame. A line longer than the
# screen is cut off, as the terminal does not wrap.
screen_footer() {
  local i line=' '

  for ((i = 0; i + 1 < ${#_SCREEN_HINTS[@]}; i += 2)); do
    line+="$_TERM_S_KEY${_SCREEN_HINTS[i]}$_TERM_S_OFF ${_SCREEN_HINTS[i + 1]}   "
  done

  while ((_TERM_DRAWN < _TERM_ROWS - 1)); do
    term_row
  done

  term_row "$line"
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

# list_step FROM STEP: prints the next row that can be chosen, going from FROM in
# the direction of STEP; fails when there is none.
list_step() {
  local i

  for ((i = $1 + $2; i >= 0 && i < ${#_LIST_ITEMS[@]}; i += $2)); do
    if ((_LIST_ITEMS[i])); then
      printf '%s' "$i"
      return 0
    fi
  done

  return 1
}

# list_move STEP COUNT: moves the cursor COUNT times, as far as rows allow.
list_move() {
  local n next
  for ((n = 0; n < $2; n++)); do
    next=$(list_step "$_LIST_CURSOR" "$1") || break
    _LIST_CURSOR=$next
  done
}

# list_draw RENDERER DETAIL VISIBLE: draws the list with VISIBLE rows. RENDERER
# is called as "RENDERER INDEX" and DETAIL, when not empty, as "DETAIL INDEX".
list_draw() {
  local renderer=$1 detail=$2 visible=$3 i total=${#_LIST_ITEMS[@]}

  screen_header

  if ((_LIST_TOP > 0)); then
    term_row "$_TERM_S_DIM   more above$_TERM_S_OFF"
  else
    term_row
  fi

  for ((i = _LIST_TOP; i < _LIST_TOP + visible && i < total; i++)); do
    "$renderer" "$i"
    if ((i == _LIST_CURSOR)); then
      term_fit "$_ROW_PLAIN" $((_TERM_COLS - 3))
      term_row " $_TERM_S_KEY$_TERM_G_CURSOR$_TERM_S_OFF $_TERM_S_SELECTED$_TERM_FIT$_TERM_S_OFF"
    else
      term_row "   $_ROW_STYLED"
    fi
  done

  if ((_LIST_TOP + visible < total)); then
    term_row "$_TERM_S_DIM   more below$_TERM_S_OFF"
  else
    term_row
  fi

  _ROW_STYLED=''
  [[ -z $detail ]] || "$detail" "$_LIST_CURSOR"
  term_row "   $_ROW_STYLED"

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

    # The header takes four rows besides the banner, and four more follow the
    # list.
    visible=$((_TERM_ROWS - 8 - ${#_SCREEN_BANNER[@]}))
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

# Prints how many of _PAGER_LINES fit on the screen: the header takes four rows,
# and three more surround the lines, or four with a frame.
pager_height() {
  local around=7
  [[ $_PAGER_FRAMED == no ]] || around=8
  printf '%s' $((_TERM_ROWS - around))
}

# pager_line STYLE INDEX: sets _PAGER_TEXT to what can be shown of a line, from
# the first column in view on, and _ROW_STYLED to its style.
pager_line() {
  local line=${_PAGER_LINES[$2]//$'\t'/    }
  # Files may hold control characters, which must not reach the terminal.
  line=${line//[[:cntrl:]]/}
  _ROW_STYLED=''
  "$1" "$line" "$2"
  _PAGER_TEXT=${line:_PAGER_LEFT}
}

# pager_frame STYLE HEIGHT COUNTER: adds HEIGHT lines inside a frame, whose
# bottom side holds COUNTER.
pager_frame() {
  local i side=$_TERM_S_DIM$_TERM_G_SIDE$_TERM_S_OFF

  term_rule $((_TERM_COLS - 4))
  term_row " $_TERM_S_DIM$_TERM_G_TOP_LEFT$_TERM_RULE$_TERM_G_TOP_RIGHT$_TERM_S_OFF"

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
  term_row " $_TERM_S_DIM$_TERM_G_BOTTOM_LEFT$_TERM_G_RULE $3 $_TERM_RULE$_TERM_G_BOTTOM_RIGHT$_TERM_S_OFF"
}

# pager_draw STYLE: draws the part of _PAGER_LINES that is in view. STYLE is
# called as "STYLE LINE INDEX" and sets _ROW_STYLED to the style of that line.
pager_draw() {
  local style=$1 visible i end counter total=${#_PAGER_LINES[@]}

  visible=$(pager_height)
  ((_PAGER_TOP <= total - visible)) || _PAGER_TOP=$((total - visible))
  ((_PAGER_TOP >= 0)) || _PAGER_TOP=0
  end=$((_PAGER_TOP + visible < total ? _PAGER_TOP + visible : total))
  counter="lines $((total > 0 ? _PAGER_TOP + 1 : 0))-$end of $total"

  screen_header
  term_row

  if [[ $_PAGER_FRAMED == yes ]]; then
    pager_frame "$style" "$visible" "$counter"
  else
    for ((i = _PAGER_TOP; i < end; i++)); do
      pager_line "$style" "$i"
      term_row " $_ROW_STYLED${_PAGER_TEXT:0:_TERM_COLS-2}$_TERM_S_OFF"
    done

    while ((_TERM_DRAWN < _TERM_ROWS - 2)); do
      term_row
    done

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
    visible=$(pager_height)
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
