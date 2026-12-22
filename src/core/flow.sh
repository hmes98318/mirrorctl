# shellcheck shell=bash
# The commands, in the order of the apply flow: detect, read, choose, render,
# try, confirm, write, verify. Nothing here depends on a distribution.

# backend FUNCTION [ARGUMENT...]: calls a function of the selected backend.
backend() {
  local function=$1
  shift
  "backend_${_MC_BACKEND}_$function" "$@"
}

# flow_require_root WHAT: ends a run that lacks the root privilege, which WHAT
# needs on the running system. Another root given with --root is only inspected.
flow_require_root() {
  ((EUID == 0)) || [[ $_MC_ROOT != / ]] ||
    die "$_MC_EXIT_PRECHECK" "$1 needs root; run it with sudo"
}

# "writing" while the system holds a partly applied change.
_MC_TXN=''
# A file to create when an interrupt ends the run, whatever status it then ends
# with; empty for none.
_MC_INTERRUPT_MARK=''
# A file to create when a command has changed the system; empty for none.
_MC_CHANGE_MARK=''

# Runs on every exit: rolls back an unfinished change, whatever ended the script,
# and releases what the run holds.
flow_on_exit() {
  local status=$?
  trap - EXIT

  # Nothing may cut the rollback short: neither another signal nor a message that
  # cannot be written because the terminal is gone.
  trap '' HUP INT TERM PIPE
  set +e
  ((status != 130)) || [[ -z $_MC_INTERRUPT_MARK ]] || : >"$_MC_INTERRUPT_MARK"

  if [[ $_MC_TXN == writing ]]; then
    log_warn "Restoring the previous configuration"

    if backup_revert "$_MC_BACKUP_DIR"; then
      # The backup records no change any more, and restore would take it for the
      # latest one.
      rm -rf "$_MC_BACKUP_DIR"
      log_error "The change was rolled back; the previous configuration is back in place."
      status=$_MC_EXIT_ROLLED_BACK
    else
      log_error "Rollback failed. Restore the files with: sh $_MC_BACKUP_DIR/restore.sh"
      status=$_MC_EXIT_ROLLBACK_FAILED
      # The files that were not put back are in the copy, which therefore stays.
      _MC_BACKUP_COPY=''
    fi
  fi

  backup_drop_copy
  plan_cleanup
  exit "$status"
}

# Creates the staging directory and makes sure that it is removed, and an
# unfinished change rolled back, however the run ends.
flow_traps() {
  plan_init
  trap flow_on_exit EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 141' PIPE
  trap 'exit 143' TERM
}

# Prepares a command that may change the system.
flow_begin() {
  flow_traps
  [[ $_MC_OPT_DRY_RUN == yes ]] || backup_lock
}

# Notes that the command has changed the system.
flow_changed() {
  [[ -z $_MC_CHANGE_MARK ]] || : >"$_MC_CHANGE_MARK"
}

# Shows the planned changes and asks for consent. Fails when there is nothing
# left to do: a dry run, or the user declined.
flow_review() {
  if [[ $_MC_MENU == yes ]]; then
    menu_review && return 0
    log_info "Nothing was changed."
    return 1
  fi

  # With the consent already given, nobody decides anything by the differences.
  if [[ $_MC_OPT_YES == yes && $_MC_OPT_DRY_RUN == no ]]; then
    plan_list
    return 0
  fi

  plan_show

  if [[ $_MC_OPT_DRY_RUN == yes ]]; then
    log_info "Dry run: nothing was changed."
    return 1
  fi

  if ! ui_confirm "Apply these changes?"; then
    log_info "Nothing was changed."
    return 1
  fi
}

flow_status() {
  detect_system
  detect_warn_eol
  backend read_state
  printf 'System: %s, %s\n' "$_MC_OS_PRETTY" "$_MC_ARCH"
  printf 'Package manager: %s\n\n' "$_MC_BACKEND"
  backend status | flow_paint_status
}

# Colors the report of a backend: file names and the label of each entry.
flow_paint_status() {
  local line

  while IFS= read -r line; do
    case $line in
      /*) line=$_MC_C_BOLD$line$_MC_C_OFF ;;
      '  official'*) line="  ${_MC_C_GREEN}official$_MC_C_OFF${line#  official}" ;;
      '  kept'*) line="  ${_MC_C_YELLOW}kept$_MC_C_OFF${line#  kept}" ;;
    esac

    printf '%s\n' "$line"
  done
}

# "yes" once the package manager has read the new sources of the chosen mirror, so
# that the trial of the apply flow need not run again.
_MC_TRIAL_PASSED=no

# flow_try_mirror ID: succeeds when the sources of the system can be switched to
# the mirror ID and the package manager reads them. It runs in a subshell, so that
# nothing a failed attempt decided is left for the next one.
flow_try_mirror() {
  _MC_TARGET_KIND=mirror
  _MC_TARGET_ID=$1
  backend resolve || return 1
  backend plan || return 1
  plan_is_empty || backend trial
}

# flow_choose_mirror: sets the target to a mirror that keeps up with the official
# source, downloads fast, and whose sources the package manager can read. The
# nearby mirrors that answer are measured first, and all others only when none of
# those can be used. A mirror that does not work is told and the next one is
# tried; the run ends when none does.
flow_choose_mirror() {
  local id status release freshness official widened=no log=$_MC_STAGE/choose.log

  log_step "Choosing the fastest mirror"
  location_detect
  log_info "$(location_describe)"
  net_init
  survey_select near
  survey_without_china

  _MC_LATENCY_WAIT=$_MC_AUTO_LATENCY_WAIT
  survey_queue
  _MC_LATENCY_WAIT=''

  release=$(backend speed_release)
  freshness=$(fresh_file)
  official=$(
    _MC_PROBE_LIMIT=$_MC_AUTO_DOWNLOAD_LIMIT
    fresh_reference
  ) || official=''

  # The trials run in subshells, which could not tell where this directory is.
  plan_share || die "$_MC_EXIT_PRECHECK" "Cannot create a temporary directory"

  while :; do
    if ((${#_MC_SURVEY_QUEUE[@]} == 0)); then
      [[ $widened == no ]] || break
      widened=yes
      log_step "Checking the other mirrors"
      survey_supported
      survey_without_china
      survey_queue
      continue
    fi

    survey_round "$release" "$freshness" "$official"

    for id in ${_MC_SURVEY_IDS[@]+"${_MC_SURVEY_IDS[@]}"}; do
      log_step "Testing the new configuration with $id"
      status=0
      (flow_try_mirror "$id") >/dev/null 2>"$log" || status=$?

      if ((status == 0)); then
        _MC_TARGET_KIND=mirror
        _MC_TARGET_ID=$id
        _MC_TRIAL_PASSED=yes
        return 0
      fi

      # An interrupt ends the run, and no other mirror is tried.
      ((status < 128)) || exit "$status"
      _MC_SURVEY_BROKEN=$((_MC_SURVEY_BROKEN + 1))
      log_warn "$id cannot be used"
      log_excerpt "$log"
    done
  done

  ((_MC_SURVEY_STALE + _MC_SURVEY_BROKEN > 0)) ||
    die "$_MC_EXIT_PRECHECK" "No mirror of the catalog answers for this system; the system was not changed"
  die "$_MC_EXIT_PRECHECK" "No mirror could be used ($_MC_SURVEY_STALE more than $_MC_FRESH_LIMIT days" \
    "behind, $_MC_SURVEY_BROKEN not working); the system was not changed. Use --mirror official," \
    "or name a mirror with --mirror <id>."
}

flow_apply() {
  [[ $_MC_ROOT == / || $_MC_OPT_DRY_RUN == yes ]] ||
    cli_reject "--root only inspects; use it with status or --dry-run"
  target_init

  # Told now, rather than after probing mirrors or trying the new sources.
  preflight apply

  detect_system
  detect_warn_eol
  flow_begin

  backend read_state
  backend report_kept
  [[ $_MC_OPT_RESET == yes ]] || backend has_official ||
    die "$_MC_EXIT_PRECHECK" "No official repository entry was found. Name the sources to switch with" \
      "--replace-url <url>, or rebuild the default sources with --reset."

  [[ $_MC_TARGET_KIND != auto ]] || flow_choose_mirror
  backend resolve
  backend plan

  if plan_is_empty; then
    log_success "No changes needed: the official repositories already use this source."
    return 0
  fi

  # A trial runs the package manager and reaches the network, which only makes
  # sense for the running system. The choice of a mirror has tried the sources
  # already.
  if [[ $_MC_ROOT != / ]]; then
    log_info "Skipping the trial: --root does not point to the running system."
  elif [[ $_MC_TRIAL_PASSED != yes ]]; then
    log_step "Testing the new configuration"
    backend trial || die "$_MC_EXIT_PRECHECK" "The trial failed; the system was not changed"
  fi

  flow_review || return 0
  backup_new || die "$_MC_EXIT_PRECHECK" "Cannot write a backup; the system was not changed"

  log_step "Writing the new configuration"
  _MC_TXN=writing
  plan_execute || die "$_MC_EXIT_ERROR" "Writing the new configuration failed"

  log_step "Verifying"
  backend verify || die "$_MC_EXIT_ERROR" "Verification failed"
  _MC_TXN='done'

  # Some repositories may use another source, which the messages above name.
  log_success "Done: applied the configuration for ${_MC_TARGET_ID}."
  log_info "Backup: $_MC_BACKUP_DIR (undo with: mirrorctl.sh restore)"
  flow_changed
}
