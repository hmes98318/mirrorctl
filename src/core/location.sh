# shellcheck shell=bash
# Where the user is, as far as the local settings tell; no service is asked. The
# country decides which mirrors come first.

# Two-letter country code; empty when unknown.
_MC_COUNTRY=''
# Name of the time zone that was found; empty when --country named the country.
_MC_ZONE=''
# The embedded countries and time zones, read on first use.
_MC_ZONE_TABLE=''
# The name that location_country_name found last.
_MC_LOCATION_COUNTRY_NAME=''

# Region of each country and name of each region.
declare -gA _MC_REGION_OF=()
declare -gA _MC_REGION_NAME=()
_MC_REGION_IDS=()

# region ID NAME COUNTRY...: registers a geographic region.
region() {
  local id=$1 country
  _MC_REGION_IDS+=("$id")
  _MC_REGION_NAME[$id]=$2
  shift 2
  for country in "$@"; do
    _MC_REGION_OF[$country]=$id
  done
}

# Prints the name of the time zone, such as Asia/Taipei; nothing when unknown.
location_time_zone() {
  local zone='' target line file

  # TZ describes the running system only. A value without a slash is a rule, such
  # as "UTC0", rather than the name of a place.
  if [[ $_MC_ROOT == / && ${TZ:-} == */* ]]; then
    zone=${TZ#:}
  fi

  if [[ -z $zone ]]; then
    target=$(readlink "$(fs_path /etc/localtime)" 2>/dev/null) || target=''
    [[ $target != *zoneinfo/* ]] || zone=$target
  fi

  file=$(fs_path /etc/timezone)
  if [[ -z $zone && -f $file ]]; then
    read -r zone <"$file" || true # the line may lack its newline
  fi

  file=$(fs_path /etc/sysconfig/clock)
  if [[ -z $zone && -f $file ]]; then
    while IFS= read -r line || [[ -n $line ]]; do
      [[ $line != ZONE=* ]] || zone=${line#ZONE=}
    done <"$file"
    zone=${zone//\"/}
  fi

  zone=${zone##*zoneinfo/}
  zone=${zone#posix/}
  zone=${zone#right/}

  # Only the characters of zone names, because the value is looked up and shown.
  [[ $zone =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] || return 0
  printf '%s' "$zone"
}

location_load_table() {
  [[ -n $_MC_ZONE_TABLE ]] || _MC_ZONE_TABLE=$'\n'$(mc_data_time_zones)$'\n'
}

# location_zone_country ZONE: prints the country of a time zone; fails for a name
# that belongs to no country, such as Etc/UTC.
location_zone_country() {
  local rest_of_line=$'([^\n]*)'

  location_load_table
  # A regex finds a line of the long table far sooner than cutting the string
  # around a pattern does. Its quoted part is matched as it is written.
  [[ $_MC_ZONE_TABLE =~ $'\n'"zone $1 "$rest_of_line ]] || return 1
  printf '%s' "${BASH_REMATCH[1]}"
}

# location_country_name CODE: sets _MC_LOCATION_COUNTRY_NAME to the name of a
# country, "Worldwide" for the mirrors of no country, or the code when the table
# lacks it.
location_country_name() {
  local rest_of_line=$'([^\n]*)'

  if [[ $1 == "$_MC_WORLDWIDE" ]]; then
    _MC_LOCATION_COUNTRY_NAME=Worldwide
    return 0
  fi

  location_load_table
  _MC_LOCATION_COUNTRY_NAME=$1
  [[ ! $_MC_ZONE_TABLE =~ $'\n'"country $1 "$rest_of_line ]] ||
    _MC_LOCATION_COUNTRY_NAME=${BASH_REMATCH[1]}
}

# Sets the country from --country or else from the time zone.
location_detect() {
  location_load_table
  _MC_ZONE=''
  _MC_COUNTRY=$_MC_OPT_COUNTRY
  [[ -z $_MC_COUNTRY ]] || return 0
  _MC_ZONE=$(location_time_zone)
  [[ -n $_MC_ZONE ]] || return 0
  _MC_COUNTRY=$(location_zone_country "$_MC_ZONE") || _MC_COUNTRY=''
}

# Prints one line about the location and how it is known.
location_describe() {
  if [[ -z $_MC_COUNTRY ]]; then
    printf 'Location unknown%s' "${_MC_ZONE:+ (time zone $_MC_ZONE)}"
    return 0
  fi

  location_country_name "$_MC_COUNTRY"
  printf 'Location: %s%s' "$_MC_LOCATION_COUNTRY_NAME" "${_MC_ZONE:+, from the time zone $_MC_ZONE}"
}
