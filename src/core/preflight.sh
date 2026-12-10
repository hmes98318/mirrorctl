# shellcheck shell=bash
# What a command needs from the system, checked once when the command starts, so
# that a missing tool is told at the start and not found halfway through.

# preflight_install PACKAGE...: prints the command that installs the packages with
# the package manager of this system, ready to copy; prints nothing when the
# system cannot be identified. The system is identified in a subshell, so that
# nothing of it stays behind, and a system that mirrorctl does not support is still
# told what it lacks.
preflight_install() {
  local command
  command=$(detect_system >/dev/null 2>&1 && backend install "$@") || return 0
  # Quoted as a whole, so that the privilege covers every part of the command.
  ((EUID == 0)) || command="sudo sh -c '$command'"
  printf '%s' "$command"
}

# preflight COMMAND: ends the run unless the system has what COMMAND needs. The
# privilege is told on its own, because nothing else can be installed without it.
# Everything else that is missing is told together, with the command that installs
# it.
preflight() {
  local subject=$1 root=no download=no certificates=no lock=no message item command
  local -a missing=() packages=()

  case $1 in
    list | test)
      download=yes
      certificates=yes
      ;;
    apply)
      root=yes
      [[ $_MC_ROOT != / ]] || download=yes
      [[ $_MC_OPT_DRY_RUN == yes ]] || lock=yes
      ;;
    restore)
      root=yes
      [[ $_MC_OPT_DRY_RUN == yes ]] || lock=yes
      ;;
    backups) root=yes ;;
    menu)
      subject='The menu'
      root=yes
      download=yes
      certificates=yes
      lock=yes
      ;;
  esac

  [[ $root == no ]] || flow_require_root "$subject"

  if [[ $download == yes ]]; then
    net_init
    if [[ -z $_MC_NET_TOOL ]]; then
      missing+=('curl or wget (package: curl)')
      packages+=(curl)
    fi
  fi

  if [[ $certificates == yes ]] && ! net_has_ca_certificates; then
    missing+=('CA certificates (package: ca-certificates)')
    packages+=(ca-certificates)
  fi

  if [[ $lock == yes ]] && ! command -v flock >/dev/null 2>&1; then
    missing+=('flock (package: util-linux)')
    packages+=(util-linux)
  fi

  ((${#missing[@]} > 0)) || return 0
  message="$subject needs software that this system lacks:"

  for item in "${missing[@]}"; do
    message+=$'\n'"  - $item"
  done

  command=$(preflight_install "${packages[@]}")
  [[ -z $command ]] || message+=$'\n'"Install it with:"$'\n'"  $command"

  die "$_MC_EXIT_PRECHECK" "$message"
}
