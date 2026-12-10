# shellcheck shell=bash
# Downloads with curl, or with wget on a system that has no curl.

# "curl", "wget", or empty when neither is available.
_MC_NET_TOOL=''
# Why the last request failed: "missing", "certificate", or "unreachable".
_MC_NET_ERROR=''
# The name that curl, wget, and Bash give servers, in the form of curl's own, so
# that mirrors can tell mirrorctl apart. The default of wget must never be sent:
# some public mirrors turn such clients away.
_MC_NET_AGENT=mirrorctl/$_MC_VERSION

net_init() {
  if command -v curl >/dev/null 2>&1; then
    _MC_NET_TOOL=curl
  elif command -v wget >/dev/null 2>&1; then
    _MC_NET_TOOL=wget
  else
    _MC_NET_TOOL=''
  fi
}

# net_explain STATUS LOG: sets _MC_NET_ERROR from the exit status and the output
# of the tool. Each tool reports the same failures in its own way; BusyBox wget
# ends every failure with status 1, so only its message tells them apart.
net_explain() {
  local output
  output=$(<"$2")

  case $_MC_NET_TOOL:$1 in
    curl:22 | wget:8) _MC_NET_ERROR=missing ;;
    curl:60 | curl:77 | wget:5) _MC_NET_ERROR=certificate ;;
    *)
      case $output in
        *'404 '*'Not Found'* | *'403 '*'Forbidden'*) _MC_NET_ERROR=missing ;;
        *'ertificate verif'* | *'certificate is not trusted'*) _MC_NET_ERROR=certificate ;;
        *) _MC_NET_ERROR=unreachable ;;
      esac
      ;;
  esac
}

# Seconds that each download of net_fetch and net_speed may take; empty for their
# own limits, 120 and 10. --mirror auto sets it for the downloads that it races.
_MC_PROBE_LIMIT=''

# net_limited SECONDS COMMAND...: runs a command with a time limit, without the
# lock of the run (see backup_lock). BusyBox timeout leaves a process behind
# until the limit is up, even when the command has long ended, and a process that
# still holds the lock when the run is over makes the next run refuse to start.
net_limited() {
  timeout "$@"
} 9>&-

# net_fetch URL FILE: downloads URL into FILE. On failure, sets _MC_NET_ERROR.
net_fetch() {
  local url=$1 file=$2 status=0

  case $_MC_NET_TOOL in
    curl)
      curl -fsSL -A "$_MC_NET_AGENT" --connect-timeout 10 --max-time "${_MC_PROBE_LIMIT:-120}" \
        -o "$file" "$url" >"$file.log" 2>&1 || status=$?
      ;;
    wget)
      net_limited "${_MC_PROBE_LIMIT:-120}" wget -U "$_MC_NET_AGENT" -T 10 -O "$file" "$url" \
        >"$file.log" 2>&1 || status=$?
      ;;
    *) return 1 ;;
  esac

  ((status == 0)) && return 0
  net_explain "$status" "$file.log"
  return 1
}

# Prints a clock in microseconds, to time requests with. Bash 5 has one of its
# own. Before that date tells it, and a date without nanoseconds, such as that of
# BusyBox, leaves a resolution of one second.
net_clock() {
  local now=${EPOCHREALTIME:-}

  if [[ -n $now ]]; then
    # Only the digits count, whatever separates the fraction.
    printf '%s' "${now//[!0-9]/}"
    return
  fi

  now=$(date +%s%N)
  if [[ $now =~ ^[0-9]{16,}$ ]]; then
    printf '%s' "${now:0:${#now}-3}"
  else
    printf '%s000000' "$(date +%s)"
  fi
}

# net_speed URL FILE: prints the download speed of URL in bytes per second,
# measured for at most about 10 seconds, or _MC_PROBE_LIMIT. FILE may receive the data.
net_speed() {
  local url=$1 file=$2 status=0 result size milliseconds start code time

  case $_MC_NET_TOOL in
    curl)
      # Four megabytes are enough to tell mirrors apart.
      result=$(curl -sSL -A "$_MC_NET_AGENT" --connect-timeout 10 --max-time "${_MC_PROBE_LIMIT:-10}" -r 0-4194303 \
        -o /dev/null -w '%{http_code} %{size_download} %{time_total}' "$url" 2>"$file.log") ||
        status=$?

      # 28 means the time ran out, which still measures the speed.
      ((status == 0 || status == 28)) || return 1
      read -r code size time <<<"$result"
      [[ $code == 20[06] ]] || return 1
      size=${size%.*}

      # The time is seconds with a fraction, such as "1.234567".
      milliseconds=${time#*.}000
      milliseconds=$((10#${time%%.*} * 1000 + 10#${milliseconds:0:3}))
      ;;
    wget)
      start=$(net_clock)
      net_limited "${_MC_PROBE_LIMIT:-10}" wget -U "$_MC_NET_AGENT" -T 10 -O "$file" "$url" \
        >"$file.log" 2>&1 || status=$?
      milliseconds=$((($(net_clock) - start) / 1000))

      # timeout ends wget with 124 or, in BusyBox, with its signal.
      ((status == 0 || status == 124 || status == 143)) || return 1

      size=$(($(wc -c <"$file")))
      rm -f "$file"
      ;;
    *) return 1 ;;
  esac

  ((size > 0)) || return 1
  printf '%s' $((size * 1000 / (milliseconds > 0 ? milliseconds : 1)))
}

# Succeeds when the system has a bundle of CA certificates to verify servers with.
net_has_ca_certificates() {
  local bundle
  for bundle in /etc/ssl/certs/ca-certificates.crt /etc/pki/tls/certs/ca-bundle.crt \
    /etc/ssl/ca-bundle.pem /etc/ssl/cert.pem; do
    [[ ! -s $bundle ]] || return 0
  done
  return 1
}

# net_check URL LOG: succeeds when URL exists, without downloading it. On failure,
# sets _MC_NET_ERROR.
net_check() {
  local url=$1 log=$2 status=0

  case $_MC_NET_TOOL in
    curl)
      curl -fsSIL -A "$_MC_NET_AGENT" --connect-timeout 10 --max-time 30 -o /dev/null "$url" \
        >"$log" 2>&1 || status=$?
      ;;
    wget) wget -U "$_MC_NET_AGENT" -T 10 --spider "$url" >"$log" 2>&1 || status=$? ;;
    *) return 1 ;;
  esac

  ((status == 0)) && return 0
  net_explain "$status" "$log"
  return 1
}
