# shellcheck shell=bash
# Which addresses serve the official repositories, and who runs each host. Only a
# recognized address is switched: one on a host of the distribution, or one in a
# repository tree that the mirror catalog declares for a mirror. Everything else
# counts as third party, even when it is laid out like an official repository.

# What distro_NAME_trees HOST KIND sets: the keys of the repository trees of a
# kind of source in the mirror catalog, and, for backends that take a tree root,
# the directories that these trees have on the hosts of the distribution, "/" for
# the root of a host. KIND is "main" or "security" for apt, and empty otherwise.
_SOURCES_KEYS=''
_SOURCES_ROOTS=''

# sources_distro FUNCTION ARGUMENT...: calls distro_NAME_FUNCTION of the module of
# the distribution. The two releases of openSUSE share their functions.
sources_distro() {
  local function=distro_${_MC_OS_ID%%-*}_$1
  shift
  "$function" "$@"
}

# sources_official_host HOST: succeeds for hosts run by the distribution.
sources_official_host() {
  sources_distro official_host "$1"
}

# sources_recognizes_tree HOST PATH [KIND]: succeeds when PATH, with a leading
# slash and empty for the root, is the root of a repository tree of the system at
# HOST: a directory that the tree has on the hosts of the distribution, or one
# that the catalog declares for the mirror at HOST. apt, apk, and zypper name a
# tree root, below which suites or repositories lie.
sources_recognizes_tree() {
  local -a keys=()
  sources_distro trees "$1" "${3-}"
  if sources_official_host "$1" && text_contains_word "$_SOURCES_ROOTS" "${2:-/}"; then
    return 0
  fi
  read -r -a keys <<<"$_SOURCES_KEYS"
  mirror_declares "$1" "$2" "${keys[@]}"
}

# sources_recognizes_address URL: succeeds when a dnf repository or list service
# address is official: anywhere on a host of the distribution, or in a tree that
# the catalog declares for a mirror.
sources_recognizes_address() {
  local -a keys=()
  url_split "$1" || return 1
  ! sources_official_host "$_URL_HOST" || return 0
  sources_distro trees "$_URL_HOST" ''
  read -r -a keys <<<"$_SOURCES_KEYS"
  mirror_covers "$_URL_HOST" "$_URL_PATH" "${keys[@]}"
}

# sources_unrecognized URL: prints why an entry that is laid out like an official
# repository stays, with the option that switches it. An address with credentials
# gets none, as mirrorctl never sends them to another host.
sources_unrecognized() {
  local option
  option=" (switch it with --replace-url $(text_quote "$1"))"
  ! url_split "$1" || [[ -z $_URL_USERINFO ]] || option=''
  printf 'its address is not recognized as an official source%s' "$option"
}

# sources_identity KIND HOST: prints "CLASS LABEL" for a host: CLASS is
# "official", "catalog", or "unknown", and LABEL says who runs it. KIND "list"
# names a service that hands out mirrors.
sources_identity() {
  local id country

  if [[ $1 == list ]] && sources_official_host "$2"; then
    printf 'official Official mirror list'
  elif mirror_is_known_host "$2"; then
    id=${_MC_MIRROR_HOSTS[$2]}
    country=${_MC_MIRROR_COUNTRY[$id]}
    [[ $country != "$_MC_WORLDWIDE" ]] || country=worldwide
    printf 'catalog %s, %s' "${_MC_MIRROR_NAME[$id]}" "$country"
  elif sources_official_host "$2"; then
    printf 'official Official source'
  else
    printf 'unknown Not in the mirror list'
  fi
}

# Prints "HOST|CLASS|LABEL|NAMES" for every host that the enabled official
# repositories use, in the order they appear. NAMES are the repositories that use
# the host. Neither text holds control characters, which files may hold and which
# must not reach the terminal.
sources_list() {
  local lines kind url name host i
  local -a hosts=() kinds=() repositories=()
  local -A position=()

  detect_system
  backend read_state
  lines=$(backend current)

  while read -r kind url name; do
    url_split "$url" || continue
    host=${_URL_HOST//[[:cntrl:]|]/}
    name=${name//[[:cntrl:]|]/}
    [[ -n $host ]] || continue

    if [[ -z ${position[$host]+set} ]]; then
      position[$host]=${#hosts[@]}
      hosts+=("$host")
      kinds+=("$kind")
      repositories+=('')
    fi

    i=${position[$host]}
    [[ ", ${repositories[i]}, " == *", $name, "* ]] ||
      repositories[i]+=${repositories[i]:+, }$name
  done <<<"$lines"

  for ((i = 0; i < ${#hosts[@]}; i++)); do
    kind=$(sources_identity "${kinds[i]}" "${hosts[i]}")
    printf '%s|%s|%s|%s\n' "${hosts[i]}" "${kind%% *}" "${kind#* }" "${repositories[i]}"
  done
}
