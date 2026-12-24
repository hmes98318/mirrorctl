# shellcheck shell=bash
# The mirror catalog (data/mirrors/). Its mirrors can be switched to, and their
# hosts are recognized as serving official content.

# The country of a mirror that serves every country from the nearest site.
_MC_WORLDWIDE=--

_MC_MIRROR_IDS=()
declare -gA _MC_MIRROR_COUNTRY=()
# "official", "university", "research", "company", or "community".
declare -gA _MC_MIRROR_KIND=()
# Who runs the mirror.
declare -gA _MC_MIRROR_NAME=()
declare -gA _MC_MIRROR_URL=()
# Bandwidth in Mbit/s that the mirror lists report; empty when none does.
declare -gA _MC_MIRROR_BANDWIDTH=()
# The bandwidth that mirror_bandwidth wrote out last.
_MC_MIRROR_BANDWIDTH_LABEL=''
declare -gA _MC_MIRROR_HOST=()
declare -gA _MC_MIRROR_PATHS=()
# Every host of the catalog, for looking one up.
declare -gA _MC_MIRROR_HOSTS=()

# mirror ID COUNTRY KIND NAME BASE_URL BANDWIDTH KEY=PATH...: registers a mirror.
# BANDWIDTH is in Mbit/s, or "-" when unknown. Each KEY names a repository tree;
# PATH is its directory below BASE_URL.
mirror() {
  local id=$1 host

  _MC_MIRROR_IDS+=("$id")
  _MC_MIRROR_COUNTRY[$id]=$2
  _MC_MIRROR_KIND[$id]=$3
  _MC_MIRROR_NAME[$id]=$4
  _MC_MIRROR_URL[$id]=${5%/}
  _MC_MIRROR_BANDWIDTH[$id]=${6#-} # "-" leaves it empty
  shift 6
  _MC_MIRROR_PATHS[$id]=" $* "

  host=${_MC_MIRROR_URL[$id]#*://}
  host=${host%%/*}
  _MC_MIRROR_HOST[$id]=$host
  _MC_MIRROR_HOSTS[$host]=$id
}

# mirror_exists ID: succeeds when ID names a mirror of the catalog.
mirror_exists() {
  [[ -n $1 && -n ${_MC_MIRROR_URL[$1]+set} ]]
}

# mirror_tree_url ID KEY: prints the URL of a repository tree of a mirror; fails
# when the mirror does not carry it.
mirror_tree_url() {
  local paths=${_MC_MIRROR_PATHS[$1]} rest path
  [[ $paths == *" $2="* ]] || return 1
  rest=${paths#*" $2="}
  path=${rest%% *}
  printf '%s/%s' "${_MC_MIRROR_URL[$1]}" "$path"
}

# mirror_bandwidth ID: sets _MC_MIRROR_BANDWIDTH_LABEL to the bandwidth of a
# mirror for people, "*" when it is unknown.
mirror_bandwidth() {
  local mbits=${_MC_MIRROR_BANDWIDTH[$1]} tenths

  if [[ -z $mbits ]]; then
    _MC_MIRROR_BANDWIDTH_LABEL='*'
  elif ((mbits < 1000)); then
    _MC_MIRROR_BANDWIDTH_LABEL="$mbits Mbps"
  else
    tenths=$(((mbits + 50) / 100))

    # A decimal only below ten gigabits, where it tells mirrors apart.
    if ((tenths < 100 && tenths % 10 != 0)); then
      _MC_MIRROR_BANDWIDTH_LABEL="$((tenths / 10)).$((tenths % 10)) Gbps"
    else
      _MC_MIRROR_BANDWIDTH_LABEL="$((tenths / 10)) Gbps"
    fi
  fi
}

# mirror_is_known_host HOST: succeeds when HOST serves a mirror of the catalog.
mirror_is_known_host() {
  [[ -n $1 && -n ${_MC_MIRROR_HOSTS[$1]+set} ]]
}

# What mirror_directory found last: a directory with a leading slash.
_MC_MIRROR_DIRECTORY=''

# mirror_directory ID KEY: sets _MC_MIRROR_DIRECTORY to the directory of a
# repository tree on the host of a mirror; fails when it does not carry the tree.
# Classification asks for every entry, where a command substitution would start a
# subshell each time.
mirror_directory() {
  local paths=${_MC_MIRROR_PATHS[$1]} rest url
  [[ $paths == *" $2="* ]] || return 1
  rest=${paths#*" $2="}
  url=${_MC_MIRROR_URL[$1]#*://}/${rest%% *}
  _MC_MIRROR_DIRECTORY=/${url#*/}
}

# mirror_declares HOST PATH KEY...: succeeds when PATH, with a leading slash, is
# the directory of one of these trees of the mirror of the catalog at HOST. Some
# mirrors name a directory unlike the official source does.
mirror_declares() {
  local host=$1 path=$2 key

  mirror_is_known_host "$host" || return 1
  shift 2

  for key in "$@"; do
    mirror_directory "${_MC_MIRROR_HOSTS[$host]}" "$key" || continue
    [[ $path != "$_MC_MIRROR_DIRECTORY" ]] || return 0
  done

  return 1
}

# mirror_covers HOST PATH KEY...: like mirror_declares, but also succeeds for a
# PATH below such a directory.
mirror_covers() {
  local host=$1 path=$2 key

  mirror_is_known_host "$host" || return 1
  shift 2

  for key in "$@"; do
    mirror_directory "${_MC_MIRROR_HOSTS[$host]}" "$key" || continue
    [[ $path != "$_MC_MIRROR_DIRECTORY" && $path != "$_MC_MIRROR_DIRECTORY"/* ]] || return 0
  done

  return 1
}
