# shellcheck shell=bash
# The backups and restore commands.

# Ends the run when the backups exist but cannot be read, which would otherwise
# pass for there being none.
restore_require_readable() {
  local root
  root=$(backup_root)
  [[ ! -d $root || -r $root ]] ||
    die "$_MC_EXIT_PRECHECK" "Reading the backups under $root needs root; run it with sudo"
}

# restore_select: prints the backup chosen on the command line.
restore_select() {
  local directory name latest='' found=''

  while IFS= read -r directory; do
    latest=$directory
    name=${directory##*/}

    if [[ -n $_MC_OPT_BACKUP && ($name == "$_MC_OPT_BACKUP" || ${name%%-*} == "$_MC_OPT_BACKUP") ]]; then
      found=$directory
    fi
  done < <(backup_list)

  [[ -n $_MC_OPT_BACKUP ]] || found=$latest
  [[ -n $found ]] || return 1
  printf '%s' "$found"
}

# restore_plan DIRECTORY: plans the return to the state before the apply that
# wrote DIRECTORY, which also undoes every later apply. Warns about files whose
# content no backup holds, which the restore therefore loses.
restore_plan() {
  local chosen=$1 directory action path mode before after i current older=no
  local -a newest_first=() paths=()
  # held["SHA-256 PATH"] is set for every content of a file that a backup saved
  # or that an apply wrote; "-" stands for no file.
  local -A held=() source=() modes=()

  while IFS= read -r directory; do
    newest_first=("$directory" ${newest_first[@]+"${newest_first[@]}"})
  done < <(backup_list)
  for directory in "${newest_first[@]}"; do
    while IFS=$'\t' read -r action path mode before after; do
      held["$before $path"]=yes
      held["$after $path"]=yes

      # Backups older than the chosen one only tell which contents are held.
      [[ $older == no ]] || continue
      [[ -n ${source[$path]+set} ]] || paths+=("$path")

      # Older backups overwrite newer ones, so the oldest state wins.
      if [[ $action == create ]]; then
        source[$path]=''
      else
        source[$path]=$directory/files$path
        modes[$path]=$mode
      fi
    done <"$directory/manifest.tsv"

    [[ $directory != "$chosen" ]] || older=yes
  done

  for ((i = 0; i < ${#paths[@]}; i++)); do
    path=${paths[i]}
    current=-
    [[ ! -e $(fs_path "$path") ]] || current=$(fs_sha256 "$(fs_path "$path")")

    if [[ -z ${source[$path]} ]]; then
      plan_delete "$path"
    else
      plan_copy "$path" "${source[$path]}" "${modes[$path]}"
    fi

    if [[ -z ${held["$current $path"]+set} ]] && plan_has "$path"; then
      log_warn "$path changed after mirrorctl wrote it; restoring discards those changes"
    fi
  done
}

flow_restore() {
  local chosen system

  [[ $_MC_ROOT == / || $_MC_OPT_DRY_RUN == yes ]] ||
    cli_reject "--root only inspects; use it with status or --dry-run"

  preflight restore
  detect_os_release
  flow_begin
  restore_require_readable

  chosen=$(restore_select) || die "$_MC_EXIT_ERROR" "No matching backup under $(backup_root)"
  system="$_MC_OS_ID $_MC_OS_VERSION"
  if [[ $(backup_meta "$chosen" system) != "$system" ]]; then
    log_warn "The backup was made on $(backup_meta "$chosen" system); this system is $system"
  fi

  restore_plan "$chosen"
  if plan_is_empty; then
    log_success "No changes needed: the files already match the backup."
    return 0
  fi

  _MC_REVIEW_TITLE="Restore the backup ${chosen##*/}."
  flow_review || return 0
  backup_copy ||
    die "$_MC_EXIT_PRECHECK" "Cannot save the current files; the system was not changed"

  _MC_TXN=writing
  plan_execute || die "$_MC_EXIT_ERROR" "Restoring failed"

  _MC_TXN='done'
  log_success "Restored the files saved in ${chosen##*/}."
  flow_changed
}

flow_backups() {
  local directory count=0 files

  preflight backups
  restore_require_readable

  while IFS= read -r directory; do
    ((count > 0)) || printf '%-24s %-21s %-10s %s\n' ID CREATED SOURCE FILES
    count=$((count + 1))
    files=0

    while IFS= read -r _; do
      files=$((files + 1))
    done <"$directory/manifest.tsv"

    printf '%-24s %-21s %-10s %s\n' "${directory##*/}" "$(backup_meta "$directory" created)" \
      "$(backup_meta "$directory" source)" "$files"
  done < <(backup_list)

  ((count > 0)) || log_info "No backups under $(backup_root)."
}
