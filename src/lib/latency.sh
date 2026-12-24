# shellcheck shell=bash
# Whether mirrors answer, and how fast, told by one HTTP HEAD request each, or
# its closest equivalent. The results only order and label mirrors; whether a
# mirror works is checked before applying.

# Requests in flight at the same time.
_MC_LATENCY_PARALLEL=32

# Seconds after which latency_measure stops waiting for the requests that have not
# been answered, once one has been answered with "online". Empty to wait for all.
_MC_LATENCY_WAIT=''

# What sends the requests: "curl", "wget" (GNU), "busybox", or "none". Empty until
# latency_init chose.
_MC_LATENCY_TOOL=''
# Result by key: "online MICROSECONDS", "missing -", "http STATUS", "tls -",
# "offline -", or "unknown -".
declare -gA _MC_LATENCY=()
# What latency_grade and latency_label made of the result given to them last.
_MC_LATENCY_GRADE=''
_MC_LATENCY_LABEL=''

latency_init() {
  local version
  net_init

  case $_MC_NET_TOOL in
    curl) _MC_LATENCY_TOOL=curl ;;
    wget)
      version=$(wget --version 2>&1) || true
      _MC_LATENCY_TOOL=busybox
      [[ $version != *'GNU Wget'* ]] || _MC_LATENCY_TOOL=wget
      ;;
    *) _MC_LATENCY_TOOL=none ;;
  esac
}

# latency_result STATUS MICROSECONDS: prints the result for an HTTP status.
latency_result() {
  case $1 in
    [23][0-9][0-9]) printf 'online %s' "$2" ;;
    404 | 410) printf 'missing -' ;;
    [45][0-9][0-9]) printf 'http %s' "$1" ;;
    *) printf 'offline -' ;;
  esac
}

# latency_curl URL: prints the result of asking with curl.
latency_curl() {
  local reply code='' seconds='' status=0 fraction

  reply=$(curl -sSIL -A "$_MC_NET_AGENT" --max-redirs 5 --connect-timeout 4 --max-time 6 \
    -o /dev/null -w '%{http_code} %{time_total}' "$1" 2>/dev/null) || status=$?
  read -r code seconds <<<"$reply" || true # empty when curl printed nothing

  case $status in
    0) ;;
    35 | 51 | 58 | 60 | 77)
      printf 'tls -'
      return
      ;;
    *) code='' ;;
  esac

  # The time is seconds with a fraction, such as "0.123456".
  if [[ ! $seconds =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    code=''
    seconds=0
  fi

  fraction=${seconds#*.}000000
  latency_result "$code" $((10#${seconds%%.*} * 1000000 + 10#${fraction:0:6}))
}

# latency_wget URL: prints the result of asking with GNU or BusyBox wget, which
# both print the status line of every response. BusyBox cannot send HEAD, so it
# asks for the first byte only.
latency_wget() {
  local output line code='' status=0 start elapsed file into from
  local -a arguments=(--spider -S -T 5 -U "$_MC_NET_AGENT")

  if [[ $_MC_LATENCY_TOOL == wget ]]; then
    # GNU wget would try again and again after a timeout.
    arguments+=(-t 1)
  else
    arguments+=(--header 'Range: bytes=0-0')
  fi

  # The reply goes through a file, not a pipe. BusyBox wget leaves the process
  # that handles TLS behind when it is stopped in the middle of a handshake, and a
  # pipe would be held open until the server gives up. The file stays open after
  # its name is gone, so an interrupt leaves nothing behind.
  file=$(mktemp "${TMPDIR:-/tmp}/mirrorctl.XXXXXX") || {
    printf 'unknown -'
    return
  }
  exec {into}>"$file"
  exec {from}<"$file"
  rm -f "$file"

  start=$(net_clock)
  timeout 6 wget "${arguments[@]}" "$1" >&"$into" 2>&1 || status=$?
  elapsed=$(($(net_clock) - start))
  output=$(cat <&"$from")
  exec {into}>&- {from}<&-

  while IFS= read -r line; do
    [[ $line =~ ^[[:space:]]*HTTP/[0-9.]+[[:space:]]+([0-9]{3}) ]] || continue
    # After a redirect, the last response counts.
    code=${BASH_REMATCH[1]}
  done <<<"$output"

  if [[ -z $code ]] && ((status != 0)) &&
    [[ $_MC_LATENCY_TOOL:$status == wget:5 || $output == *'TLS error'* || $output == *certificate* ]]; then
    printf 'tls -'
    return
  fi

  latency_result "$code" "$elapsed"
}

# latency_probe KEY URL: prints "KEY RESULT" for an address.
latency_probe() {
  local url=$2 result
  case $_MC_LATENCY_TOOL in
    curl) result=$(latency_curl "$url") ;;
    wget | busybox) result=$(latency_wget "$url") ;;
    *) result='unknown -' ;;
  esac
  printf '%s %s\n' "$1" "$result"
}

# latency_probe_all KEY URL...: probes the addresses, as many at a time as there
# are slots: a pipe holds one byte for each free slot.
latency_probe_all() {
  local directory slots _

  directory=$(mktemp -d "${TMPDIR:-/tmp}/mirrorctl.XXXXXX") || return 1
  mkfifo "$directory/slots" || return 1
  exec {slots}<>"$directory/slots"
  rm -rf "$directory"
  printf '%*s' "$_MC_LATENCY_PARALLEL" '' >&"$slots"

  while (($# > 0)); do
    IFS= read -r -n 1 -u "$slots" _

    {
      # A probe that fails must still give its slot back.
      latency_probe "$1" "$2" || true
      printf ' ' >&"$slots"
    } &
    shift 2
  done

  wait
}

# latency_measure PROGRESS KEY URL...: records the result of every key that has
# none yet. Runs "PROGRESS DONE TOTAL" as results arrive, unless PROGRESS is
# empty. A key must not contain spaces. With _MC_LATENCY_WAIT set, it ends once
# that many seconds have passed and a key is online, and the keys that have not
# answered by then get no result: the requests for them go on until they time out,
# and nobody reads what they find.
latency_measure() {
  local progress=$1 key state value done_count=0 online=0 started=$SECONDS
  local first rest status directory results pid
  local -a queue=()

  shift
  [[ -n $_MC_LATENCY_TOOL ]] || latency_init

  while (($# > 0)); do
    [[ -n ${_MC_LATENCY[$1]+set} ]] || queue+=("$1" "$2")
    shift 2
  done

  ((${#queue[@]} > 0)) || return 0

  directory=$(mktemp -d "${TMPDIR:-/tmp}/mirrorctl.XXXXXX") || return 1
  mkfifo "$directory/results" || return 1

  # The requests run in the background, so that they can be stopped before they
  # have all been sent. Those that are still out when this returns must not hold
  # the lock of the run (see backup_lock), so they start without it.
  latency_probe_all "${queue[@]}" >"$directory/results" 2>/dev/null 9>&- &
  pid=$!
  exec {results}<"$directory/results"
  rm -rf "$directory"

  while :; do
    # Only the wait for the next result has a time limit. A read that times out
    # in the middle of a line loses what it has read, and the rest of the line
    # would then count as a result of its own, with a wrong key or none. A probe
    # writes its line in one piece, so once the first byte is here the rest is
    # too, and the end of the line is read without a limit.
    status=0
    first=''
    IFS= read -r -n 1 -t 0.1 -u "$results" first || status=$?

    if [[ -n $first ]]; then
      IFS= read -r -u "$results" rest || true # no newline when the pipe was closed
      read -r key state value <<<"$first$rest"

      _MC_LATENCY[$key]="$state $value"
      done_count=$((done_count + 1))
      [[ $state != online ]] || online=$((online + 1))
      [[ -z $progress ]] || "$progress" "$done_count" $((${#queue[@]} / 2))
    elif ((status <= 128)); then
      break
    fi

    [[ -z $_MC_LATENCY_WAIT ]] || ((online == 0 || SECONDS - started < _MC_LATENCY_WAIT)) || break
  done

  exec {results}<&-
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}

# latency_grade RESULT: sets _MC_LATENCY_GRADE to how a result rates: "good"
# below 200 ms, "fair" below 600 ms, "slow" above, "bad" for a mirror that cannot
# be used, and "none" when that is not known. A mirror that did not answer in
# time is not known to be down, so it does not rate as bad.
latency_grade() {
  case ${1%% *} in
    online)
      if ((${1#* } < 200000)); then
        _MC_LATENCY_GRADE=good
      elif ((${1#* } < 600000)); then
        _MC_LATENCY_GRADE=fair
      else
        _MC_LATENCY_GRADE=slow
      fi
      ;;
    missing | http | tls) _MC_LATENCY_GRADE=bad ;;
    *) _MC_LATENCY_GRADE=none ;;
  esac
}

# latency_label RESULT: sets _MC_LATENCY_LABEL to a result for people, "*" when
# nothing is known or the mirror did not answer in time.
latency_label() {
  local state=${1%% *} value=${1#* }

  case $state in
    online)
      if ((value < 1000)); then
        _MC_LATENCY_LABEL='<1 ms'
      else
        _MC_LATENCY_LABEL="$(((value + 500) / 1000)) ms"
      fi
      ;;
    missing) _MC_LATENCY_LABEL=missing ;;
    http) _MC_LATENCY_LABEL="HTTP $value" ;;
    tls) _MC_LATENCY_LABEL='TLS error' ;;
    *) _MC_LATENCY_LABEL='*' ;;
  esac
}
