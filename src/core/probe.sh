# shellcheck shell=bash
# Decisions that checking the sources of any backend may need.

# "yes" when the official source publishes all the time, as for a rolling
# release.
_MC_PROBE_CONTINUOUS=no

# " by N days" for the mirror that probe_lags found behind last, and empty for
# less than a day.
_MC_PROBE_BEHIND=''

# probe_lags OFFICIAL MIRRORED [frequent]: succeeds when a mirror is behind. Both
# times are in seconds since the epoch; fails when either is unknown. An index
# that is published often, and every index of a source that publishes all the
# time, lags when the two are more than a day apart. Any other one lags when they
# are more than a week apart, or when the newer official publication has been out
# for more than a day.
probe_lags() {
  local gap days

  [[ -n $1 && -n $2 ]] && (($1 > $2)) || return 1
  gap=$(($1 - $2))

  if [[ $_MC_PROBE_CONTINUOUS == yes || ${3-} == frequent ]]; then
    ((gap > 86400)) || return 1
  else
    # The newest official version of a source that publishes several times a day
    # is never old, so the gap alone has to catch a mirror that stopped.
    ((gap > 7 * 86400 || $(date -u +%s) - $1 > 86400)) || return 1
  fi

  days=$((gap / 86400))
  _MC_PROBE_BEHIND=''
  ((days == 0)) || _MC_PROBE_BEHIND=" by $days day"
  ((days <= 1)) || _MC_PROBE_BEHIND+=s
}

# probe_certificate URL: ends the run for a certificate that cannot be verified.
# A system without CA certificates is told what to install, and with a custom
# mirror on HTTPS, that its address may use HTTP instead.
probe_certificate() {
  local hint=''
  [[ $_MC_TARGET_KIND != url || $_MC_TARGET_URL != https://* ]] ||
    hint=', or give --mirror an http:// URL'
  net_has_ca_certificates ||
    die "$_MC_EXIT_PRECHECK" "HTTPS needs CA certificates, which this system lacks:" \
      "install the ca-certificates package$hint"
  die "$_MC_EXIT_PRECHECK" "The certificate of $1 cannot be verified"
}
