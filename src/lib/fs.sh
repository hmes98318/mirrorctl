# shellcheck shell=bash
# File system access. Paths of the inspected system are always given as absolute
# paths of that system and resolved against the --root directory.

# Directory that holds the system being inspected; "/" for the running system.
_MC_ROOT=/

# fs_path PATH: prints where PATH of the inspected system is on this machine.
fs_path() {
  printf '%s' "${_MC_ROOT%/}$1"
}

# fs_sha256 FILE: prints the SHA-256 of a file.
fs_sha256() {
  local line
  line=$(sha256sum "$1") || return 1
  printf '%s' "${line%% *}"
}

# fs_same FILE FILE: succeeds when both files exist with identical content.
fs_same() {
  [[ -f $1 && -f $2 ]] || return 1
  [[ $(fs_sha256 "$1") == "$(fs_sha256 "$2")" ]]
}

# fs_install SOURCE TARGET MODE: atomically replaces TARGET with the content of
# SOURCE. The temporary file lives next to TARGET, so the rename stays on one file
# system and new files get the SELinux context of their directory. Its name has no
# extension that a package manager would read.
fs_install() {
  local source=$1 target=$2 mode=$3 draft
  draft=$(mktemp "${target%/*}/.mirrorctl.XXXXXX") || return 1

  if cat "$source" >"$draft" && chmod "$mode" "$draft" && mv -f "$draft" "$target"; then
    if command -v restorecon >/dev/null 2>&1; then
      restorecon "$target" >/dev/null 2>&1 || log_warn "restorecon failed for $target"
    fi
    return 0
  fi

  rm -f "$draft"
  return 1
}

# fs_mode FILE: prints the permission bits of a file, e.g. 644.
fs_mode() {
  stat -c '%a' "$1"
}
