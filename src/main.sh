# shellcheck shell=bash
# Entry point. Everything runs from main. The build wraps the script in one
# compound command that ends here, so that a truncated download does nothing.

main() {
  # Which characters the terminal shows is told by the locale of the user, read
  # before it is replaced.
  glyph_init "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}"

  # Package manager output is parsed, so it must be in the C locale.
  export LC_ALL=C
  umask 022

  log_init
  mc_data_mirrors

  cli_run "$@"
}

main "$@"
exit
