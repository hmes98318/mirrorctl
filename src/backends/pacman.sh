# shellcheck shell=bash
# The pacman backend. The mirror list holds nothing but addresses of the official
# repositories, so the whole file is generated. Other repositories are defined in
# pacman.conf, which is never changed.

_PACMAN_LIST=/etc/pacman.d/mirrorlist
_PACMAN_CONF=/etc/pacman.conf
# The only architecture that Arch Linux is built for.
_PACMAN_ARCH=x86_64
# The official sources, of which the first is the fallback behind a mirror.
_PACMAN_OFFICIAL=(https://geo.mirror.pkgbuild.com https://fastly.mirror.pkgbuild.com)

# Active servers as written, the lines that name a cache server, and whether the
# list names any server, active or commented out.
_PACMAN_SERVERS=()
_PACMAN_CACHE=()
_PACMAN_LISTED=no
# Tree addresses of the planned servers; empty when the list stays as it is.
_PACMAN_NEW=()
# Official repositories that pacman.conf enables, the lines of its options, and
# the settings of each of those repositories.
_PACMAN_REPOS=()
_PACMAN_OPTIONS=''
declare -gA _PACMAN_SETTINGS=()

# --- reading -----------------------------------------------------------------

# pacman_read_line LINE: records one line of the mirror list.
pacman_read_line() {
  local line

  text_trim "$1"
  line=$_TEXT_TRIMMED

  if [[ $line =~ ^Server[[:space:]]*=[[:space:]]*([^[:space:]]+)$ ]]; then
    _PACMAN_SERVERS+=("${BASH_REMATCH[1]}")
    _PACMAN_LISTED=yes
    entry_add "$_PACMAN_LIST" official enabled mirrorlist "${BASH_REMATCH[1]}" '' "${BASH_REMATCH[1]}"
  elif [[ $line =~ ^CacheServer[[:space:]]*=[[:space:]]*(.*)$ ]]; then
    _PACMAN_CACHE+=("$line")
    entry_add "$_PACMAN_LIST" kept enabled cache "${BASH_REMATCH[1]}" '' "${BASH_REMATCH[1]}"
  elif [[ $line =~ ^#[#[:space:]]*Server[[:space:]]*= ]]; then
    _PACMAN_LISTED=yes
  fi
}

# Reads which official repositories pacman.conf enables: those that take their
# servers from the mirror list.
pacman_read_conf() {
  local file line section=''
  local header='^\[(.+)\]$' include="^Include[[:space:]]*=[[:space:]]*$_PACMAN_LIST\$"

  file=$(fs_path "$_PACMAN_CONF")
  [[ -f $file ]] || return 0

  while IFS= read -r line || [[ -n $line ]]; do
    text_trim "$line"
    line=$_TEXT_TRIMMED

    if [[ $line =~ $header ]]; then
      section=${BASH_REMATCH[1]}
    elif [[ $section == options ]]; then
      _PACMAN_OPTIONS+=$line$'\n'
    elif [[ $line =~ $include ]]; then
      _PACMAN_REPOS+=("$section")
    elif [[ $line =~ ^(SigLevel|Usage)[[:space:]]*= ]]; then
      _PACMAN_SETTINGS["$section"]+=$line$'\n'
    fi
  done <"$file"
}

backend_pacman_read_state() {
  local file line

  # What the report counts are the servers of one list.
  _MC_ENTRY_NOUN=servers

  # The package manager of another root cannot be asked.
  [[ $_MC_ROOT != / || $_MC_ARCH == "$_PACMAN_ARCH" ]] ||
    die "$_MC_EXIT_UNSUPPORTED" "Unsupported architecture: $_MC_ARCH (Arch Linux is $_PACMAN_ARCH only)"
  _MC_ARCH=$_PACMAN_ARCH

  file=$(fs_path "$_PACMAN_LIST")
  if [[ -f $file ]]; then
    while IFS= read -r line || [[ -n $line ]]; do
      pacman_read_line "$line"
    done <"$file"
  fi

  pacman_read_conf
}

# Every server of the list is replaced, so none is kept by mistake.
backend_pacman_report_kept() {
  :
}

backend_pacman_has_official() {
  [[ $_PACMAN_LISTED == yes ]]
}

# Prints the sources in use, one "KIND URL NAME" line for each server.
backend_pacman_current() {
  local server
  for server in ${_PACMAN_SERVERS[@]+"${_PACMAN_SERVERS[@]}"}; do
    printf 'direct %s mirrorlist\n' "$server"
  done
}

# Prints what the planned list leaves the system with, like
# backend_pacman_current.
backend_pacman_planned() {
  local tree

  if ((${#_PACMAN_NEW[@]} == 0)); then
    backend_pacman_current
    return
  fi

  for tree in "${_PACMAN_NEW[@]}"; do
    printf 'direct %s mirrorlist\n' "$tree"
  done
}

backend_pacman_mirror_key() {
  printf archlinux
}

backend_pacman_official_url() {
  printf '%s' "${_PACMAN_OFFICIAL[0]}"
}

# Prints the file below a tree that shows the age of a mirror: the time of the
# last change that it has.
backend_pacman_speed_release() {
  printf lastupdate
}

# Prints the file below a tree that speed tests download.
backend_pacman_speed_data() {
  printf 'extra/os/%s/extra.db' "$_PACMAN_ARCH"
}

# backend_pacman_published FILE: prints the time that a lastupdate file holds, in
# seconds since the epoch.
backend_pacman_published() {
  local stamp=''
  IFS= read -r stamp <"$1" || true # the line may lack its newline
  [[ $stamp =~ ^[0-9]+$ ]] || return 1
  printf '%s' "$stamp"
}

# --- planning ----------------------------------------------------------------

# Succeeds when the list has servers and all of them are official ones.
pacman_all_official() {
  local server
  ((${#_PACMAN_SERVERS[@]} > 0)) || return 1
  for server in "${_PACMAN_SERVERS[@]}"; do
    url_split "$server" && distro_arch_official_host "$_URL_HOST" || return 1
  done
}

# pacman_probe: makes sure that the first new server has every enabled repository.
pacman_probe() {
  local tree=${_PACMAN_NEW[0]} repository url file=$_MC_STAGE/probe

  net_init
  log_step "Checking the sources"

  for repository in ${_PACMAN_REPOS[@]+"${_PACMAN_REPOS[@]}"}; do
    url=$tree/$repository/os/$_PACMAN_ARCH/$repository.db
    net_check "$url" "$file.log" && continue
    case $_MC_NET_ERROR in
      unreachable) die "$_MC_EXIT_PRECHECK" "Cannot reach $url" ;;
      certificate) probe_certificate "$url" ;;
    esac
    die "$_MC_EXIT_PRECHECK" "$tree does not provide the repository [$repository]"
  done

  [[ $_MC_TARGET_KIND != official ]] || return 0
  # Without both times there is nothing to compare.
  net_fetch "${_PACMAN_OFFICIAL[0]}/lastupdate" "$file.official" || return 0
  net_fetch "$tree/lastupdate" "$file.mirror" || return 0

  ! probe_lags "$(backend_pacman_published "$file.official")" \
    "$(backend_pacman_published "$file.mirror")" ||
    log_warn "$_MC_TARGET_ID lags behind the official source$_MC_PROBE_BEHIND"
}

backend_pacman_resolve() {
  local tree

  target_refuse_apt_options
  _PACMAN_NEW=()
  if [[ $_MC_TARGET_KIND != official ]]; then
    tree=$(target_tree_url archlinux) ||
      die "$_MC_EXIT_PRECHECK" "Mirror $_MC_TARGET_ID does not carry archlinux"
    _PACMAN_NEW=("$tree" "${_PACMAN_OFFICIAL[0]}")
  elif [[ $_MC_OPT_RESET == yes ]] || ! pacman_all_official; then
    _PACMAN_NEW=("${_PACMAN_OFFICIAL[@]}")
  fi

  [[ $_MC_ROOT != / ]] || ((${#_PACMAN_NEW[@]} == 0)) || pacman_probe
}

tpl_pacman_server() {
  cat <<'TPL'
Server = {{TREE}}/$repo/os/$arch
TPL
}

backend_pacman_plan() {
  local tree line content='' current='' wanted=()

  ((${#_PACMAN_NEW[@]} > 0)) || return 0
  for tree in "${_PACMAN_NEW[@]}"; do
    line=$(render "$(tpl_pacman_server)" "TREE=$tree")
    wanted+=("${line#Server = }")
    content+=$line$'\n'
  done

  current=${_PACMAN_SERVERS[*]-}
  [[ $current != "${wanted[*]}" ]] || return 0

  for ((line = ${#_PACMAN_CACHE[@]} - 1; line >= 0; line--)); do
    content=${_PACMAN_CACHE[line]}$'\n'$content
  done

  plan_write "$_PACMAN_LIST" "$(target_header)"$'\n'"$content"
}

# --- trial and verification --------------------------------------------------

# pacman_run DIRECTORY DATABASE ARGUMENT...: runs pacman with the configuration
# of a temporary directory and a temporary database.
pacman_run() {
  local dir=$1 database=$2
  shift 2
  pacman --config "$dir/pacman.conf" --dbpath "$database" --logfile "$dir/pacman.log" "$@" </dev/null
}

# pacman_refresh DIRECTORY: downloads the databases of the official repositories
# from the first new server alone, into a temporary database. The database of the
# system is never refreshed on its own, which would lead to partial upgrades.
pacman_refresh() {
  local dir=$1 database repository content errors

  ((${#_PACMAN_REPOS[@]} > 0)) || return 0

  # pacman downloads with an unprivileged user of its own, which must reach the
  # database; the configuration stays where only root can read it.
  plan_share || return 1

  database=$_MC_SHARE/${dir##*/}
  mkdir -p "$dir" "$database"
  render "$(tpl_pacman_server)" "TREE=${_PACMAN_NEW[0]}" >"$dir/mirrorlist"
  content='[options]'$'\n'$_PACMAN_OPTIONS
  for repository in "${_PACMAN_REPOS[@]}"; do
    content+="[$repository]"$'\n'${_PACMAN_SETTINGS[$repository]-}"Include = $dir/mirrorlist"$'\n'
  done

  printf '%s' "$content" >"$dir/pacman.conf"
  if ! pacman_run "$dir" "$database" -Sy >"$dir/refresh.log" 2>&1; then
    log_excerpt "$dir/refresh.log"
    return 1
  fi

  # pacman downloads a damaged database without complaint; reading it shows it.
  for repository in "${_PACMAN_REPOS[@]}"; do
    if ! errors=$(pacman_run "$dir" "$database" -Slq "$repository" 2>&1 >/dev/null) ||
      [[ $errors == *'error:'* ]]; then
      printf '%s\n' "$errors" >"$dir/read.log"
      log_excerpt "$dir/read.log"
      return 1
    fi
  done
}

backend_pacman_trial() {
  pacman_refresh "$_MC_STAGE/trial"
}

backend_pacman_verify() {
  pacman_refresh "$_MC_STAGE/verify"
}

# backend_pacman_install PACKAGE...: prints the command that installs packages with
# this package manager, as mirrorctl asks for software that the system lacks.
backend_pacman_install() {
  printf 'pacman -Syu --needed %s' "$*"
}
