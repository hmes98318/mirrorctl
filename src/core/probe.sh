# shellcheck shell=bash
# Decisions that checking the sources of any backend may need.

# "yes" when the official source publishes all the time, as for a rolling
# release.
_MC_PROBE_CONTINUOUS=no

# probe_lags OFFICIAL MIRRORED: succeeds when a mirror is behind although the
# newer official publication has been out for more than a day, or, with a source
# that publishes all the time, when the two are more than a day apart. Both are
# times in seconds since the epoch; fails when either is unknown.
probe_lags() {
  local waited
  [[ -n $1 && -n $2 ]] && (($1 > $2)) || return 1

  if [[ $_MC_PROBE_CONTINUOUS == yes ]]; then
    waited=$(($1 - $2))
  else
    waited=$(($(date -u +%s) - $1))
  fi

  ((waited > 86400))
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
