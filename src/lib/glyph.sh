# shellcheck shell=bash
# The symbols of the interface and of the command output: UTF-8 ones, or plain
# ASCII ones for a terminal whose locale names another encoding. Each takes one
# column; how many bytes they take is what text_columns accounts for.

# "yes" when the symbols are UTF-8 ones, and pictures may be drawn with them.
_MC_G_UNICODE=no
_MC_G_CURSOR='>'
# An enabled official repository, a disabled one, and an entry that stays.
_MC_G_ON='*'
_MC_G_OFF='o'
_MC_G_KEPT='-'
# A step that has finished, that has failed, and that is running.
_MC_G_OK='+'
_MC_G_FAIL='x'
_MC_G_STEP='>'
# What separates the parts of a title, and what points from an old source to a new
# one.
_MC_G_CRUMB='>'
_MC_G_ARROW='->'
_MC_G_DOT='-'
_MC_G_RULE='-'
_MC_G_SIDE='|'
_MC_G_TOP_LEFT='+'
_MC_G_TOP_RIGHT='+'
_MC_G_BOTTOM_LEFT='+'
_MC_G_BOTTOM_RIGHT='+'
_MC_G_ARROWS='Up/Down'
_MC_G_SIDEWAYS='Left/Right'

# glyph_init LOCALE: chooses the UTF-8 symbols unless LOCALE names another
# encoding. An empty LOCALE, as containers and many servers have, counts as
# UTF-8.
glyph_init() {
  case ${1:-UTF-8} in
    *[Uu][Tt][Ff]8* | *[Uu][Tt][Ff]-8*)
      _MC_G_UNICODE=yes
      _MC_G_CURSOR='❯'
      _MC_G_ON='●'
      _MC_G_OFF='○'
      _MC_G_OK='✓'
      _MC_G_FAIL='✗'
      _MC_G_STEP='›'
      _MC_G_CRUMB='›'
      _MC_G_ARROW='→'
      _MC_G_DOT='·'
      _MC_G_RULE='─'
      _MC_G_SIDE='│'
      _MC_G_TOP_LEFT='┌'
      _MC_G_TOP_RIGHT='┐'
      _MC_G_BOTTOM_LEFT='└'
      _MC_G_BOTTOM_RIGHT='┘'
      _MC_G_ARROWS='↑↓'
      _MC_G_SIDEWAYS='←→'
      ;;
  esac
}
