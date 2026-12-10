# shellcheck shell=bash
# Backups of the files that an apply changes, and the lock that serializes
# changes. Each backup is a directory with:
#   meta          key=value facts about the run
#   manifest.tsv  action, path, mode, SHA-256 before, SHA-256 after
#   files/...     the original files
#   restore.sh    restores the files without mirrorctl or a network

_MC_BACKUP_ROOT=/var/backups/mirrorctl
# Directory of the backup written by the current run.
_MC_BACKUP_DIR=''
# Directory of a copy that serves the rollback of the current run only, which
# removes it as it ends; empty for none.
_MC_BACKUP_COPY=''

backup_root() {
  fs_path "$_MC_BACKUP_ROOT"
}

# Takes the lock that keeps two runs from changing the system at the same time.
# Descriptor 9 holds it, and every process that starts while it is open inherits
# it, so the lock lasts until the last of them ends. What can outlive the run, a
# download with a time limit or a probe that the run no longer waits for, closes
# the descriptor (9>&-), or the next run is refused although none is running.
backup_lock() {
  local root
  root=$(backup_root)
  # Nothing has changed yet, so a place that cannot be used is a plain refusal.
  { mkdir -p "$root" && chmod 700 "$root" && exec 9>"$root/lock"; } 2>/dev/null ||
    die "$_MC_EXIT_PRECHECK" "Cannot create the backup directory $root; the system was not changed"
  flock -n 9 || die "$_MC_EXIT_PRECHECK" "Another mirrorctl run holds the lock $root/lock"
}

# Prints the backup directories, oldest first. Their names start with a sequence
# number, so name order is creation order.
backup_list() {
  local directory
  for directory in "$(backup_root)"/[0-9][0-9][0-9][0-9]-*; do
    [[ -f $directory/manifest.tsv ]] || continue
    printf '%s\n' "$directory"
  done
}

# backup_meta DIRECTORY KEY: prints one value of a backup's meta file.
backup_meta() {
  local line

  while IFS= read -r line; do
    if [[ $line == "$2="* ]]; then
      printf '%s' "${line#*=}"
      return 0
    fi
  done <"$1/meta"

  return 1
}

# Prints the next free sequence number.
backup_next_sequence() {
  local directory name highest=0 number
  while IFS= read -r directory; do
    name=${directory##*/}
    number=$((10#${name%%-*}))
    ((number > highest)) && highest=$number
  done < <(backup_list)
  printf '%04d' $((highest + 1))
}

# backup_new: creates the next backup of the system and saves into it every file
# of the current plan, before anything changes.
backup_new() {
  local directory
  directory=$(backup_root)/$(backup_next_sequence)-$(date -u +%Y%m%dT%H%M%SZ)
  backup_save "$directory" && return 0
  # An unfinished backup is of no use, and nothing lists it for removal.
  rm -rf "$directory"
  return 1
}

# Saves the files of the current plan for a rollback of this run alone, apart from
# the numbered backups, in a place that can outlast the run.
backup_copy() {
  local directory
  directory=$(backup_root)/rollback-$(date -u +%Y%m%dT%H%M%SZ)
  # A copy that an earlier run kept stays as it is.
  [[ ! -e $directory ]] || return 1
  _MC_BACKUP_COPY=$directory
  backup_save "$directory"
}

# Removes the copy that backup_copy made, if there is one.
backup_drop_copy() {
  [[ -z $_MC_BACKUP_COPY ]] || rm -rf "$_MC_BACKUP_COPY"
  _MC_BACKUP_COPY=''
}

# backup_save DIRECTORY: writes a backup of the planned files into a new DIRECTORY
# and makes it the one that a rollback uses.
backup_save() {
  local i path action source mode before after

  _MC_BACKUP_DIR=$1
  mkdir -m 700 "$_MC_BACKUP_DIR" "$_MC_BACKUP_DIR/files" || return 1

  {
    printf 'version=%s\n' "$_MC_VERSION"
    printf 'created=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'system=%s %s\n' "$_MC_OS_ID" "$_MC_OS_VERSION"
    printf 'source=%s\n' "${_MC_TARGET_ID:-restore}"
  } >"$_MC_BACKUP_DIR/meta" || return 1

  : >"$_MC_BACKUP_DIR/manifest.draft"
  for ((i = 0; i < ${#_MC_PLAN_PATH[@]}; i++)); do
    path=${_MC_PLAN_PATH[i]}
    action=${_MC_PLAN_ACTION[i]}
    source=$(fs_path "$path")
    mode=644
    before=-
    after=-

    if [[ $action != delete ]]; then
      after=$(fs_sha256 "$(plan_staged "$path")") || return 1
    fi

    if [[ -e $source ]]; then
      [[ $action != write ]] || action=modify
      mode=$(fs_mode "$source") || return 1
      before=$(fs_sha256 "$source") || return 1
      mkdir -p "$_MC_BACKUP_DIR/files${path%/*}" || return 1
      cp -p "$source" "$_MC_BACKUP_DIR/files$path" || return 1
    else
      action=create
    fi

    printf '%s\t%s\t%s\t%s\t%s\n' "$action" "$path" "$mode" "$before" "$after" \
      >>"$_MC_BACKUP_DIR/manifest.draft" || return 1
  done

  backup_write_script "$_MC_BACKUP_DIR" || return 1

  # The manifest marks the backup as complete.
  mv "$_MC_BACKUP_DIR/manifest.draft" "$_MC_BACKUP_DIR/manifest.tsv"
}

# Prints the fixed part of restore.sh.
tpl_backup_restore_script() {
  cat <<'TPL'
#!/bin/sh
# Restores the files saved in this backup. Needs neither network nor mirrorctl.
# Usage: sh restore.sh [system root]
set -eu
backup=$(cd "$(dirname "$0")" && pwd)
root=${1:-}

# put PATH MODE: copies a saved file back.
put() {
  cp -p "$backup/files$1" "$root$1"
  chmod "$2" "$root$1"
}

# drop PATH: removes a file that the change had created.
drop() {
  rm -f "$root$1"
}
TPL
}

# backup_write_script DIRECTORY: writes restore.sh, which needs only sh and cp.
backup_write_script() {
  local directory=$1 action path mode

  {
    tpl_backup_restore_script
    printf '\n'

    while IFS=$'\t' read -r action path mode _; do
      if [[ $action == create ]]; then
        printf 'drop %s\n' "$(text_quote "$path")"
      else
        printf 'put %s %s\n' "$(text_quote "$path")" "$mode"
      fi
    done <"$directory/manifest.draft"

    printf '%s\n' 'echo "Restored the files of this backup."'
  } >"$directory/restore.sh" && chmod 700 "$directory/restore.sh"
}

# backup_revert DIRECTORY: puts the files of one backup back in place. Fails when
# it cannot read which files those are, or cannot put one of them back.
backup_revert() {
  local directory=$1 action path mode status=0

  while IFS=$'\t' read -r action path mode _; do
    if [[ $action == create ]]; then
      rm -f "$(fs_path "$path")" || status=1
    else
      fs_install "$directory/files$path" "$(fs_path "$path")" "$mode" || status=1
    fi
  done <"$directory/manifest.tsv" || return 1

  return "$status"
}
