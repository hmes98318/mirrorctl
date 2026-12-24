# shellcheck shell=bash
# The list and test commands: which mirrors serve this system, nearest first, how
# fast they are, and whether they keep up with the official source.

# Mirrors measured at the same time; more would disturb each other.
_MC_SURVEY_PARALLEL=4
# Mirrors that the speed test measures without --all, and usable ones that one
# round of --mirror auto measures at most. Each one takes up to ten seconds and a
# few megabytes, so more of them would take minutes.
_MC_SURVEY_MEASURED=12

# Seconds that a round of measurements of --mirror auto runs, at least, before it
# stops starting batches once a current mirror has been measured.
_MC_AUTO_SPEED_WAIT=5
# Seconds after which a check of latency that someone is waiting on, the first one
# of --mirror auto and of the mirror list, stops waiting for slow mirrors once one
# has answered.
_MC_SURVEY_LATENCY_WAIT=2
# Seconds that each download of that measurement may take.
_MC_AUTO_DOWNLOAD_LIMIT=5

# Mirrors chosen for display, nearest first, and the heading of each.
_MC_SURVEY_IDS=()
_MC_SURVEY_GROUPS=()
# "yes" when mirrors farther away were left out.
_MC_SURVEY_NARROWED=no
# "yes" when the speed test measures only some of the chosen mirrors.
_MC_SURVEY_LIMITED=no
# The file that the speed test writes its results to for the interface, which
# lists them itself; empty on the command line.
_MC_SURVEY_RESULTS=''
# What survey_status says about a mirror, and how good that is: "good", "fair",
# "bad", or "unknown".
_MC_SURVEY_STATUS=''
_MC_SURVEY_GRADE=''
# How far the mirror that survey_tier looked at last is.
_MC_SURVEY_TIER=0
# What orders the mirror that survey_time looked at last by its latency.
_MC_SURVEY_TIME=0

# The choice of --mirror auto: the mirrors still to be measured and all that were
# ever queued, the number of the last measurement, the mirrors that the last
# round measured and the current ones among them, and how many are too far behind
# or do not work.
_MC_SURVEY_QUEUE=()
declare -gA _MC_SURVEY_QUEUED=()
_MC_SURVEY_NUMBER=0
_MC_SURVEY_USABLE=0
_MC_SURVEY_CURRENT=0
_MC_SURVEY_ROUND_STALE=0
_MC_SURVEY_ROUND_BROKEN=0
_MC_SURVEY_STALE=0
_MC_SURVEY_BROKEN=0
# The time of the newest mirror measured, which stands for that of the official
# source when it cannot be read.
_MC_SURVEY_NEWEST=0
# The speed and age of the mirror that the last round ranked first, and what each
# rank says about the age.
_MC_SURVEY_FIRST=''
_MC_SURVEY_GRADES=('current' 'a few days behind' 'age unknown' 'speed unknown')
# What survey_heading and survey_speed made last.
_MC_SURVEY_HEADING=''
_MC_SURVEY_SPEED=''

# Sets _MC_SURVEY_IDS to every mirror that carries this system.
survey_supported() {
  local id key
  key=$(backend mirror_key)
  _MC_SURVEY_IDS=()
  for id in ${_MC_MIRROR_IDS[@]+"${_MC_MIRROR_IDS[@]}"}; do
    ! mirror_tree_url "$id" "$key" >/dev/null || _MC_SURVEY_IDS+=("$id")
  done
}

# survey_tier ID: sets _MC_SURVEY_TIER to how far a mirror is: 1 in the user's
# country, 2 worldwide, 3 in the same region, and 4 elsewhere. Without a country,
# worldwide mirrors are 9 and each region is a tier of its own, from 10 up in the
# order of the region list.
survey_tier() {
  local country=${_MC_MIRROR_COUNTRY[$1]} region i
  region=${_MC_REGION_OF[$country]:-}

  if [[ -z $_MC_COUNTRY && $country == "$_MC_WORLDWIDE" ]]; then
    _MC_SURVEY_TIER=9
  elif [[ -z $_MC_COUNTRY ]]; then
    for ((i = 0; i < ${#_MC_REGION_IDS[@]}; i++)); do
      [[ $region != "${_MC_REGION_IDS[i]}" ]] || break
    done

    _MC_SURVEY_TIER=$((10 + i))
  elif [[ $country == "$_MC_COUNTRY" ]]; then
    _MC_SURVEY_TIER=1
  elif [[ $country == "$_MC_WORLDWIDE" ]]; then
    _MC_SURVEY_TIER=2
  elif [[ -n $region && $region == "${_MC_REGION_OF[$_MC_COUNTRY]:-}" ]]; then
    _MC_SURVEY_TIER=3
  else
    _MC_SURVEY_TIER=4
  fi
}

# survey_heading TIER ID: sets _MC_SURVEY_HEADING to the heading of the group
# that a mirror of that tier is in.
survey_heading() {
  local region

  case $1 in
    1)
      location_country_name "$_MC_COUNTRY"
      _MC_SURVEY_HEADING=$_MC_LOCATION_COUNTRY_NAME
      ;;
    2 | 9) _MC_SURVEY_HEADING=Worldwide ;;
    4) _MC_SURVEY_HEADING='Other regions' ;;
    *)
      region=${_MC_REGION_OF[${_MC_MIRROR_COUNTRY[$2]}]:-}
      if [[ -n $region ]]; then
        _MC_SURVEY_HEADING=${_MC_REGION_NAME[$region]}
      else
        _MC_SURVEY_HEADING='Other regions'
      fi
      ;;
  esac
}

# survey_select SCOPE: chooses the mirrors to show: with "near" those of the
# user's country and region and the worldwide ones, and with "all" every one.
# Without a mirror in the country or its region, "near" shows all of them.
survey_select() {
  local id located=no
  local -a near=()

  survey_supported
  _MC_SURVEY_NARROWED=no
  [[ $1 == near ]] || return 0

  for id in ${_MC_SURVEY_IDS[@]+"${_MC_SURVEY_IDS[@]}"}; do
    survey_tier "$id"
    case $_MC_SURVEY_TIER in
      1 | 3)
        located=yes
        near+=("$id")
        ;;
      2) near+=("$id") ;;
    esac
  done

  [[ $located == yes ]] || return 0
  ((${#near[@]} == ${#_MC_SURVEY_IDS[@]})) || _MC_SURVEY_NARROWED=yes
  _MC_SURVEY_IDS=("${near[@]}")
}

# survey_filter COUNTRY KIND: keeps the chosen mirrors of the country and of the
# kind; an empty argument keeps all.
survey_filter() {
  local id
  local -a kept=()

  for id in ${_MC_SURVEY_IDS[@]+"${_MC_SURVEY_IDS[@]}"}; do
    [[ -z $1 || ${_MC_MIRROR_COUNTRY[$id]} == "$1" ]] || continue
    [[ -z $2 || ${_MC_MIRROR_KIND[$id]} == "$2" ]] || continue
    kept+=("$id")
  done

  _MC_SURVEY_IDS=(${kept[@]+"${kept[@]}"})
}

# survey_without_china: for a user in Taiwan, drops the chosen mirrors in China,
# which download slowly from there however low their latency is.
survey_without_china() {
  local id
  local -a kept=()
  [[ $_MC_COUNTRY == TW ]] || return 0
  for id in ${_MC_SURVEY_IDS[@]+"${_MC_SURVEY_IDS[@]}"}; do
    [[ ${_MC_MIRROR_COUNTRY[$id]} == CN ]] || kept+=("$id")
  done
  _MC_SURVEY_IDS=(${kept[@]+"${kept[@]}"})
}

# survey_check PROGRESS: asks every chosen mirror for the release file of this
# system, those near the user first: a check that stops waiting has their answers
# by then. PROGRESS is as for latency_measure.
survey_check() {
  local id key release
  local -a queue=() by_tier=() nearest=()

  key=$(backend mirror_key)
  release=$(backend speed_release)

  for id in ${_MC_SURVEY_IDS[@]+"${_MC_SURVEY_IDS[@]}"}; do
    survey_tier "$id"
    by_tier[_MC_SURVEY_TIER]+=" $id"
  done

  # An id holds no space, so the groups split back into the ids.
  read -r -a nearest <<<"${by_tier[*]-}"

  for id in ${nearest[@]+"${nearest[@]}"}; do
    queue+=("$id" "$(mirror_tree_url "$id" "$key")/$release")
  done

  latency_measure "$1" ${queue[@]+"${queue[@]}"}
}

# survey_time ID: sets _MC_SURVEY_TIME to the latency of a mirror, and to more
# than any latency for one that did not answer.
survey_time() {
  _MC_SURVEY_TIME=999999999
  [[ ${_MC_LATENCY[$1]:-} != 'online '* ]] || _MC_SURVEY_TIME=${_MC_LATENCY[$1]#* }
}

# Orders the chosen mirrors by distance, then by latency with those that did not
# answer last, then as the catalog lists them.
survey_sort() {
  local i id tier lines=''

  for ((i = 0; i < ${#_MC_SURVEY_IDS[@]}; i++)); do
    id=${_MC_SURVEY_IDS[i]}
    survey_tier "$id"
    survey_time "$id"
    lines+="$_MC_SURVEY_TIER $_MC_SURVEY_TIME $i $id"$'\n'
  done

  _MC_SURVEY_IDS=()
  _MC_SURVEY_GROUPS=()

  while read -r tier _ _ id; do
    survey_heading "$tier" "$id"

    _MC_SURVEY_IDS+=("$id")
    _MC_SURVEY_GROUPS+=("$_MC_SURVEY_HEADING")
  done < <(printf '%s' "$lines" | sort -k 1,1n -k 2,2n -k 3,3n)
}

# Keeps the chosen mirrors that answer fastest, wherever they are, when there are
# more than the speed test measures. Among those that did not answer, the nearest
# come first: where checks are refused, the country of the user is still measured.
survey_fastest() {
  local i id lines=''

  ((${#_MC_SURVEY_IDS[@]} > _MC_SURVEY_MEASURED)) || return 0
  log_step "Checking which of ${#_MC_SURVEY_IDS[@]} mirrors answer fastest"
  survey_check ''

  for ((i = 0; i < ${#_MC_SURVEY_IDS[@]}; i++)); do
    id=${_MC_SURVEY_IDS[i]}
    survey_tier "$id"
    survey_time "$id"
    lines+="$_MC_SURVEY_TIME $_MC_SURVEY_TIER $i $id"$'\n'
  done

  _MC_SURVEY_IDS=()
  while read -r _ _ _ id; do
    ((${#_MC_SURVEY_IDS[@]} == _MC_SURVEY_MEASURED)) || _MC_SURVEY_IDS+=("$id")
  done < <(printf '%s' "$lines" | sort -k 1,1n -k 2,2n -k 3,3n)

  _MC_SURVEY_LIMITED=yes
}

# survey_queue: queues those of the chosen mirrors that were not queued before
# and that answer, the fastest to answer first. The others are of no use to a
# choice that nobody makes by looking.
survey_queue() {
  local i id lines=''
  local -a fresh=()

  for id in ${_MC_SURVEY_IDS[@]+"${_MC_SURVEY_IDS[@]}"}; do
    [[ -n ${_MC_SURVEY_QUEUED[$id]+set} ]] || fresh+=("$id")
  done

  _MC_SURVEY_IDS=(${fresh[@]+"${fresh[@]}"})
  survey_check ''

  for ((i = 0; i < ${#_MC_SURVEY_IDS[@]}; i++)); do
    id=${_MC_SURVEY_IDS[i]}
    [[ ${_MC_LATENCY[$id]:-} == 'online '* ]] || continue
    lines+="${_MC_LATENCY[$id]#* } $i $id"$'\n'
  done

  _MC_SURVEY_QUEUE=()
  while read -r _ _ id; do
    _MC_SURVEY_QUEUE+=("$id")
    _MC_SURVEY_QUEUED[$id]=yes
  done < <(printf '%s' "$lines" | sort -k 1,1n -k 2,2n)
}

# survey_rank OFFICIAL FILE...: reads the result lines of survey_measure in FILE
# and sets _MC_SURVEY_IDS to the usable mirrors: the current ones first, then
# those behind, then those of unknown age, each group with the fastest first and
# mirrors of one speed as they were measured. Those whose speed could not be
# measured come last, as the switch may still work. Sets _MC_SURVEY_USABLE,
# _MC_SURVEY_CURRENT, and the mirrors of this round that are too far behind or
# broken. An empty OFFICIAL
# compares with the newest mirror.
survey_rank() {
  local reference=$1 file speed id updated problem days grade number=0 lines=''
  shift

  if [[ -z $reference ]]; then
    for file; do
      read -r _ _ updated _ <"$file" || continue
      [[ $updated == - ]] || ((updated <= _MC_SURVEY_NEWEST)) || _MC_SURVEY_NEWEST=$updated
    done

    ((_MC_SURVEY_NEWEST == 0)) || reference=$_MC_SURVEY_NEWEST
  fi

  _MC_SURVEY_USABLE=0
  _MC_SURVEY_CURRENT=0
  _MC_SURVEY_ROUND_STALE=0
  _MC_SURVEY_ROUND_BROKEN=0

  for file; do
    number=$((number + 1))
    read -r speed id updated problem <"$file" || continue
    grade=2

    if [[ $problem == stale ]]; then
      _MC_SURVEY_ROUND_STALE=$((_MC_SURVEY_ROUND_STALE + 1))
      continue
    elif [[ $problem != - && $problem != incomplete ]]; then
      _MC_SURVEY_ROUND_BROKEN=$((_MC_SURVEY_ROUND_BROKEN + 1))
      continue
    elif [[ $updated != - ]] && days=$(fresh_days "$updated" "$reference"); then
      if ((days > _MC_FRESH_LIMIT)); then
        _MC_SURVEY_ROUND_STALE=$((_MC_SURVEY_ROUND_STALE + 1))
        continue
      fi

      grade=$((days > 0))
    fi

    if [[ $problem == incomplete ]]; then
      grade=3
    else
      _MC_SURVEY_USABLE=$((_MC_SURVEY_USABLE + 1))
      ((grade != 0)) || _MC_SURVEY_CURRENT=$((_MC_SURVEY_CURRENT + 1))
    fi

    lines+="$grade $speed $number $id"$'\n'
  done

  _MC_SURVEY_IDS=()
  _MC_SURVEY_FIRST=''
  while read -r grade speed _ id; do
    if [[ -z $_MC_SURVEY_FIRST ]]; then
      _MC_SURVEY_FIRST=${_MC_SURVEY_GRADES[grade]}
      if ((grade != 3)); then
        survey_speed "$speed"
        _MC_SURVEY_FIRST="$_MC_SURVEY_SPEED, $_MC_SURVEY_FIRST"
      fi
    fi

    _MC_SURVEY_IDS+=("$id")
  done < <(printf '%s' "$lines" | sort -k 1,1n -k 2,2nr -k 3,3n)
}

# survey_round RELEASE FRESHNESS OFFICIAL: measures queued mirrors, four at a
# time, until none is left, _MC_SURVEY_MEASURED usable ones are measured, or a
# current one is and _MC_AUTO_SPEED_WAIT seconds are up: the fastest has been
# found, and the slower ones do not matter. Mirrors too far behind are not
# measured and do not count. Sets _MC_SURVEY_IDS as survey_rank does.
survey_round() {
  local release=$1 freshness=$2 official=$3 started=$SECONDS id file
  local -a batch=() files=()

  log_step "Measuring the mirrors"

  while ((${#_MC_SURVEY_QUEUE[@]} > 0)); do
    batch=("${_MC_SURVEY_QUEUE[@]:0:_MC_SURVEY_PARALLEL}")
    _MC_SURVEY_QUEUE=(${_MC_SURVEY_QUEUE[@]+"${_MC_SURVEY_QUEUE[@]:${#batch[@]}}"})

    for id in "${batch[@]}"; do
      _MC_SURVEY_NUMBER=$((_MC_SURVEY_NUMBER + 1))
      file=$_MC_STAGE/survey.$_MC_SURVEY_NUMBER.result
      files+=("$file")

      (
        _MC_PROBE_LIMIT=$_MC_AUTO_DOWNLOAD_LIMIT
        survey_measure "$id" "$_MC_SURVEY_NUMBER" "$release" "$freshness" "$official"
      ) >"$file" &
    done

    wait
    survey_rank "$official" "${files[@]}"

    ((_MC_SURVEY_USABLE < _MC_SURVEY_MEASURED)) || break
    ((SECONDS - started < _MC_AUTO_SPEED_WAIT || _MC_SURVEY_CURRENT == 0)) || break
  done

  ((${#_MC_SURVEY_IDS[@]} == 0)) ||
    log_info "${_MC_SURVEY_IDS[0]} comes first: $_MC_SURVEY_FIRST"
  _MC_SURVEY_STALE=$((_MC_SURVEY_STALE + _MC_SURVEY_ROUND_STALE))
  _MC_SURVEY_BROKEN=$((_MC_SURVEY_BROKEN + _MC_SURVEY_ROUND_BROKEN))
}

survey_none() {
  log_info "No mirror of the catalog serves this system."
}

# Prints "near" or "all", as the command line asks.
survey_scope() {
  if [[ $_MC_OPT_ALL == yes ]]; then
    printf all
  else
    printf near
  fi
}

# Says that --all shows more, when mirrors were left out.
survey_note_narrowed() {
  [[ $_MC_SURVEY_NARROWED != yes ]] ||
    log_info "Only nearby mirrors are shown; --all shows every mirror."
}

flow_list() {
  local i id group='' result color

  preflight list
  detect_system
  detect_warn_eol
  location_detect
  survey_select "$(survey_scope)"

  printf 'System: %s, %s\n' "$_MC_OS_PRETTY" "$_MC_ARCH"
  if [[ -z $_MC_COUNTRY ]]; then
    printf '%s; use --country <code>.\n\n' "$(location_describe)"
  else
    printf '%s\n\n' "$(location_describe)"
  fi

  if ((${#_MC_SURVEY_IDS[@]} == 0)); then
    survey_none
    return 0
  fi

  survey_check ''
  survey_sort

  printf '%s%-16s %-3s %9s %9s  %s%s\n' "$_MC_C_BOLD" MIRROR CC LATENCY BANDWIDTH URL "$_MC_C_OFF"
  for ((i = 0; i < ${#_MC_SURVEY_IDS[@]}; i++)); do
    id=${_MC_SURVEY_IDS[i]}

    if [[ ${_MC_SURVEY_GROUPS[i]} != "$group" ]]; then
      group=${_MC_SURVEY_GROUPS[i]}
      printf '%s%s%s\n' "$_MC_C_YELLOW" "$group" "$_MC_C_OFF"
    fi

    result=${_MC_LATENCY[$id]:-}
    latency_grade "$result"
    case $_MC_LATENCY_GRADE in
      good) color=$_MC_C_GREEN ;;
      fair) color=$_MC_C_YELLOW ;;
      slow | bad) color=$_MC_C_RED ;;
      *) color=$_MC_C_DIM ;;
    esac

    latency_label "$result"
    mirror_bandwidth "$id"
    printf '  %-14s %-3s %s%9s%s %9s  %s\n' "$id" "${_MC_MIRROR_COUNTRY[$id]}" \
      "$color" "$_MC_LATENCY_LABEL" "$_MC_C_OFF" "$_MC_MIRROR_BANDWIDTH_LABEL" \
      "${_MC_MIRROR_URL[$id]}"
  done

  printf '\n'
  survey_note_narrowed
}

# survey_measure MIRROR NUMBER RELEASE FRESHNESS [OFFICIAL]: writes one result
# line, "SPEED MIRROR UPDATED PROBLEM", with the speed in bytes per second and 0
# for a mirror that cannot be used or is not measured. UPDATED is the time that
# the file FRESHNESS states, and PROBLEM is why there is no speed; each is "-"
# when there is none. With the time of the official source, a mirror too far
# behind it is reported as "stale" and not measured.
survey_measure() {
  local id=$1 file=$_MC_STAGE/survey.$2 release=$3 freshness=$4 official=${5-}
  local url data speed days updated=''

  url=$(mirror_tree_url "$id" "$(backend mirror_key)")

  if ! net_fetch "$url/$release" "$file.release"; then
    printf '0 %s - %s\n' "$id" "$_MC_NET_ERROR"
    return
  fi

  if [[ $freshness == "$release" ]]; then
    updated=$(fresh_time "$file.release") || updated=''
  elif net_fetch "$url/$freshness" "$file.fresh"; then
    updated=$(fresh_time "$file.fresh") || updated=''
  fi

  if days=$(fresh_days "$updated" "$official") && ((days > _MC_FRESH_LIMIT)); then
    printf '0 %s %s stale\n' "$id" "$updated"
    return
  fi

  if ! data=$(backend speed_data "$file.release") ||
    ! speed=$(net_speed "$url/$data" "$file.data"); then
    printf '0 %s %s incomplete\n' "$id" "${updated:--}"
    return
  fi

  printf '%s %s %s -\n' "$speed" "$id" "${updated:--}"
}

# survey_speed BYTES_PER_SECOND: sets _MC_SURVEY_SPEED to a speed for people.
survey_speed() {
  if (($1 >= 1048576)); then
    _MC_SURVEY_SPEED="$(($1 / 1048576)).$(($1 % 1048576 * 10 / 1048576)) MB/s"
  else
    _MC_SURVEY_SPEED="$(($1 / 1024)) KB/s"
  fi
}

# survey_report_progress COUNT: says in the interface, which shows nothing else
# meanwhile, how far the speed test is.
survey_report_progress() {
  [[ $_MC_MENU != yes ]] ||
    log_info "Measured $1 of ${#_MC_SURVEY_IDS[@]} mirrors"
}

# survey_status UPDATED PROBLEM REFERENCE: sets _MC_SURVEY_STATUS to what the
# speed test says about a mirror, and _MC_SURVEY_GRADE. A mirror that could not
# be measured says why instead of its age.
survey_status() {
  local days

  _MC_SURVEY_GRADE=bad

  if [[ $2 != - ]]; then
    _MC_SURVEY_STATUS="$_MC_G_FAIL $2"
  elif [[ $1 == - ]] || ! days=$(fresh_days "$1" "$3"); then
    _MC_SURVEY_STATUS=unknown
    _MC_SURVEY_GRADE=unknown
  elif ((days == 0)); then
    _MC_SURVEY_STATUS="$_MC_G_OK current"
    _MC_SURVEY_GRADE=good
  elif ((days <= _MC_FRESH_LIMIT)); then
    _MC_SURVEY_STATUS="! behind ${days}d"
    _MC_SURVEY_GRADE=fair
  else
    _MC_SURVEY_STATUS="$_MC_G_FAIL behind ${days}d"
  fi
}

# survey_rows REFERENCE FILE...: prints a line for each result of survey_measure
# in FILE, the fastest first: "SPEED MIRROR UPDATED GRADE STATUS".
survey_rows() {
  local reference=$1 speed id updated problem
  shift

  while read -r speed id updated problem; do
    survey_status "$updated" "$problem" "$reference"
    printf '%s %s %s %s %s\n' "$speed" "$id" "$updated" "$_MC_SURVEY_GRADE" "$_MC_SURVEY_STATUS"
  done < <(cat "$@" | sort -rn)
}

# survey_table REFERENCE FILE...: prints the results as a table, with how far
# each mirror is behind REFERENCE.
survey_table() {
  local speed id updated grade status shown color

  printf '%s%-16s %-3s %-11s %-21s %s%s\n' "$_MC_C_BOLD" MIRROR CC SPEED UPDATED STATUS "$_MC_C_OFF"

  while read -r speed id updated grade status; do
    shown=-
    if ((speed != 0)); then
      survey_speed "$speed"
      shown=$_MC_SURVEY_SPEED
    fi

    [[ $updated == - ]] || updated=$(date -u -d "@$updated" '+%Y-%m-%d %H:%M UTC')

    case $grade in
      good) color=$_MC_C_GREEN ;;
      fair) color=$_MC_C_YELLOW ;;
      bad) color=$_MC_C_RED ;;
      *) color=$_MC_C_DIM ;;
    esac

    printf '%-16s %-3s %-11s %-21s %s%s%s\n' "$id" "${_MC_MIRROR_COUNTRY[$id]}" \
      "$shown" "$updated" "$color" "$status" "$_MC_C_OFF"
  done < <(survey_rows "$@")
}

# survey_save TOTAL REFERENCE FILE...: writes the results to _MC_SURVEY_RESULTS:
# a line that says which of TOTAL mirrors they are, and those of survey_rows. An
# empty REFERENCE stands for the newest mirror.
survey_save() {
  local total=$1 reference=$2 kind=mirrors note file updated newest=0
  shift 2

  [[ $_MC_SURVEY_NARROWED != yes ]] || kind='nearby mirrors'
  ((total != 1)) || kind=${kind%s}
  note="${#_MC_SURVEY_IDS[@]} $kind"
  [[ $_MC_SURVEY_LIMITED != yes ]] ||
    note="${#_MC_SURVEY_IDS[@]} fastest-answering of $total $kind"

  if [[ -z $reference ]]; then
    for file; do
      read -r _ _ updated _ <"$file" || continue
      [[ $updated == - ]] || ((updated <= newest)) || newest=$updated
    done

    note+=', compared with the newest one'
    ((newest == 0)) || reference=$newest
  fi

  {
    printf '%s\n' "$note"
    survey_rows "$reference" "$@"
  } >"$_MC_SURVEY_RESULTS"
}

flow_test() {
  local id release freshness reference number=0 total updated
  local -a files=()

  preflight test
  detect_system
  detect_warn_eol
  location_detect
  net_init
  survey_select "$(survey_scope)"

  if ((${#_MC_SURVEY_IDS[@]} == 0)); then
    survey_none
    return 0
  fi

  log_info "$(location_describe)"
  flow_traps
  total=${#_MC_SURVEY_IDS[@]}
  _MC_SURVEY_LIMITED=no
  [[ $_MC_OPT_ALL == yes ]] || survey_fastest

  release=$(backend speed_release)
  freshness=$(fresh_file)
  reference=$(fresh_reference) || reference=''

  log_step "Testing mirrors"
  for id in "${_MC_SURVEY_IDS[@]}"; do
    number=$((number + 1))
    survey_measure "$id" "$number" "$release" "$freshness" >"$_MC_STAGE/survey.$number.result" &
    files+=("$_MC_STAGE/survey.$number.result")

    if ((number % _MC_SURVEY_PARALLEL == 0)); then
      wait
      survey_report_progress "$number"
    fi
  done

  wait
  ((number % _MC_SURVEY_PARALLEL == 0)) || survey_report_progress "$number"

  if [[ -n $_MC_SURVEY_RESULTS ]]; then
    survey_save "$total" "$reference" "${files[@]}"
    return 0
  fi

  if [[ -z $reference ]]; then
    while read -r _ _ updated _; do
      [[ $updated == - ]] || ((updated <= ${reference:-0})) || reference=$updated
    done < <(cat "${files[@]}")
  fi

  survey_table "$reference" "${files[@]}"

  if [[ $_MC_SURVEY_LIMITED == yes ]]; then
    log_info "Only the $_MC_SURVEY_MEASURED mirrors that answered fastest were measured; the test command with --all measures every mirror."
  else
    survey_note_narrowed
  fi
}
