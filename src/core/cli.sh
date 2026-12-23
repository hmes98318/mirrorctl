# shellcheck shell=bash
# Command line parsing.

# The target of apply: a mirror id, "auto", "official", or the URL of a custom
# mirror.
_MC_OPT_MIRROR=''
# Two-letter country of the user; empty to tell it from the time zone.
_MC_OPT_COUNTRY=''
# "yes" to list the mirrors of every country, and to test every one of them.
_MC_OPT_ALL=no
# Where security updates come from: a URL, "official", or empty to follow the
# target.
_MC_OPT_SECURITY=''
# Source URLs to switch even though mirrorctl does not recognize them.
_MC_OPT_REPLACE=()
_MC_OPT_YES=no
_MC_OPT_DRY_RUN=no
_MC_OPT_BACKUP=''
_MC_OPT_RESET=no

cli_usage() {
  cat <<'USAGE'
mirrorctl switches the official package sources of a Linux system between mirrors.

Usage: mirrorctl.sh                       open the menu
       mirrorctl.sh <command> [options]   run a command

Commands:
  status   Show the detected system and its package sources
  list     List nearby mirrors for this system with their latency and bandwidth
  test     Measure the speed and age of the nearby mirrors that answer fastest
  apply    Switch the official repositories to a mirror or back to the official sources
  backups  List the backups written by earlier runs
  restore  Return the files to their state before an apply: restore [<id>]
           (the latest apply when no <id> is given)

The menu, apply, restore, and backups need root.

Options of list and test:
  --country <code>        Your country, such as TW (default: from the time zone);
                          apply --mirror auto takes it too
  --all                   List the mirrors of every country; test measures all

Options of apply:
  --mirror <id|auto|official|url>
                          Target: a mirror of the list, the nearby mirror that
                          downloads fastest and works, the official sources, or
                          the repository tree of another mirror
  --security <official|url>
                          Source of security updates (Debian and Ubuntu)
  --replace-url <url>     Also switch entries at or below this URL (repeatable)
  --reset                 Rebuild the default official sources

Options of apply and restore:
  --dry-run               Show the changes without writing anything
  -y, --yes               Apply without asking, naming the changed files only

Other options:
  -h, --help              Show this help
  -V, --version           Show the version

Examples:
  sudo bash mirrorctl.sh apply --mirror auto
  bash mirrorctl.sh test --country TW
  sudo bash mirrorctl.sh restore
USAGE
}

# cli_reject REASON...: ends a run whose command line cannot be run, showing the
# help and then the reason. The reason comes last, where it stays in view.
cli_reject() {
  cli_usage >&2
  printf '\n' >&2
  die "$_MC_EXIT_USAGE" "$@"
}

# cli_value OPTION [VALUE...]: prints the value that must follow OPTION.
cli_value() {
  [[ $# -ge 2 && -n $2 ]] || cli_reject "$1 needs a value"
  printf '%s' "$2"
}

cli_run() {
  local command='' url given=$#

  while (($# > 0)); do
    case $1 in
      status | list | test | apply | backups | restore)
        [[ -z $command ]] || cli_reject "Unexpected argument: $1"
        command=$1
        ;;
      --reset) _MC_OPT_RESET=yes ;;
      --all) _MC_OPT_ALL=yes ;;
      --mirror)
        _MC_OPT_MIRROR=$(cli_value "$@")
        shift
        ;;
      --country)
        _MC_OPT_COUNTRY=$(cli_value "$@")
        shift
        [[ $_MC_OPT_COUNTRY =~ ^[A-Za-z]{2}$ ]] ||
          cli_reject "--country takes a two-letter code, such as TW"
        _MC_OPT_COUNTRY=${_MC_OPT_COUNTRY^^}
        ;;
      --security)
        url=$(cli_value "$@")
        shift
        [[ $url == official ]] || url_is_acceptable "$url" ||
          cli_reject "Not an acceptable mirror URL: $url"
        _MC_OPT_SECURITY=$url
        ;;
      --replace-url)
        url=$(cli_value "$@")
        shift
        # apt names a file of addresses as "mirror+file:" and its path.
        url_split "$url" || [[ $url == mirror+file:/* ]] || cli_reject "Not a URL: $url"
        _MC_OPT_REPLACE+=("$url")
        ;;
      --root)
        _MC_ROOT=$(cli_value "$@")
        shift
        [[ -d $_MC_ROOT ]] || cli_reject "Not a directory: $_MC_ROOT"
        ;;
      --dry-run) _MC_OPT_DRY_RUN=yes ;;
      -y | --yes) _MC_OPT_YES=yes ;;
      -h | --help)
        cli_usage
        return 0
        ;;
      -V | --version)
        printf 'mirrorctl %s\n' "$_MC_VERSION"
        return 0
        ;;
      [0-9][0-9][0-9][0-9]*)
        [[ $command == restore && -z $_MC_OPT_BACKUP ]] ||
          cli_reject "Unexpected argument: $1"
        _MC_OPT_BACKUP=$1
        ;;
      *) cli_reject "Unknown argument: $1" ;;
    esac

    shift
  done

  case $command in
    status) flow_status ;;
    list) flow_list ;;
    test)
      [[ $_MC_ROOT == / ]] || cli_reject "test measures from the running system; --root does not apply"
      flow_test
      ;;
    apply)
      if [[ -z $_MC_OPT_MIRROR ]]; then
        [[ $_MC_OPT_RESET == yes ]] || cli_reject "apply needs --mirror or --reset"
        _MC_OPT_MIRROR=official
      fi

      flow_apply
      ;;
    backups) flow_backups ;;
    restore) flow_restore ;;
    '')
      # Scripts that forget the command must not be left waiting for a key.
      ((given == 0)) ||
        cli_reject "Name a command, such as apply; the menu opens only without any argument"

      if ! ui_open || ! term_supported; then
        cli_reject "The menu needs a terminal that can move the cursor; give a command instead."
      fi

      preflight menu
      menu_run
      ;;
  esac
}
