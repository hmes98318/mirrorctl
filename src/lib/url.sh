# shellcheck shell=bash
# Splits repository URLs into the parts that classification needs.

_URL_SCHEME=''
_URL_USERINFO=''
_URL_HOST=''
# Path with a leading and without a trailing slash; empty for the root.
_URL_PATH=''

# url_split URL: sets the _URL_ variables; fails when URL has no "scheme://host".
url_split() {
  local url=$1 authority

  [[ $url == *://* ]] || return 1
  _URL_SCHEME=${url%%://*}
  url=${url#*://}
  authority=${url%%/*}
  _URL_PATH=${url#"$authority"}

  while [[ $_URL_PATH == */ ]]; do
    _URL_PATH=${_URL_PATH%/}
  done

  _URL_USERINFO=''
  if [[ $authority == *@* ]]; then
    _URL_USERINFO=${authority%@*}
    authority=${authority##*@}
  fi

  _URL_HOST=${authority%%:*}
  _URL_HOST=${_URL_HOST,,}

  [[ -n $_URL_HOST ]]
}

# url_redact URL: prints URL with its credentials, if it has any, replaced.
url_redact() {
  local url=$1 mask='***@'
  if url_split "$url" && [[ -n $_URL_USERINFO ]]; then
    url=${url/"$_URL_USERINFO@"/$mask}
  fi
  printf '%s' "$url"
}

# url_is_acceptable URL: succeeds for an http(s) URL made only of characters that
# are safe to write into repository files. IPv6 addresses are not supported.
url_is_acceptable() {
  local pattern='^https?://[A-Za-z0-9._-]+(:[0-9]+)?(/[A-Za-z0-9._~%+/-]*)?$'
  [[ $1 =~ $pattern ]]
}
