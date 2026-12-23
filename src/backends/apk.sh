# shellcheck shell=bash
# The apk backend (Alpine). A repository is one line of a file, and the order of
# the lines matters, so official lines are rewritten where they are, from their
# parts; every other line stays as it is.

# Set by the distribution module: the branch of the release and the official
# address of the tree.
_MC_APK_BRANCH=''
_MC_APK_OFFICIAL_URL=''

# Where apk reads repositories that the system administers.
_APK_MAIN=/etc/apk/repositories

# One element per line of the files that were read.
_APK_FILE=()
_APK_TEXT=()
# "official" or "lookalike" for a line that names a repository of either kind,
# "other" for the rest.
_APK_KIND=()
# Parts of an official line: "#" when it is commented out, "v2 " or "v3 ", "@tag "
# or nothing, the tree address, the path below it such as "v3.24/main", and the
# components that follow the address.
_APK_STATE=()
_APK_TYPE=()
_APK_TAG=()
_APK_TREE=()
_APK_PATH=()
_APK_COMPONENTS=()
# The address chosen for an official line.
_APK_URL=()
# The lines in the order the files are to have them.
_APK_ORDER=()
# Files in reading order.
_APK_FILES=()

# --- reading -----------------------------------------------------------------

# apk_classify URL COMPONENTS: prints "KIND TREE PATH" for an address that has the
# layout of an official repository, where KIND is official or lookalike; fails
# for every other address.
apk_classify() {
  local url=$1 names=$2 branch repository='' kind=official name

  # Variables of apk 3 are not expanded.
  [[ $url != *'$'* ]] || return 1
  url_split "$url" || return 1
  [[ $_URL_SCHEME == http || $_URL_SCHEME == https || $_URL_SCHEME == ftp ]] || return 1

  while [[ $url == */ ]]; do
    url=${url%/}
  done

  if [[ -z $names ]]; then
    repository=/${url##*/}
    url=${url%/*}
    names=${repository#/}
  fi

  for name in $names; do
    text_contains_word 'main community testing' "$name" || return 1
  done

  branch=${url##*/}
  [[ $branch =~ ^(v[0-9]+[.][0-9]+|edge|latest-stable)$ ]] || return 1
  url=${url%/*}

  # Other distributions use the same branch names, so the tree decides.
  if ! target_replaces "$1"; then
    url_split "$url" || return 1
    if ! sources_recognizes_tree "$_URL_HOST" "$_URL_PATH"; then
      distro_alpine_looks_official "$_URL_HOST" "$_URL_PATH" || return 1
      kind=lookalike
    fi
  fi

  printf '%s %s %s' "$kind" "$url" "$branch$repository"
}

# apk_add FILE TEXT KIND STATE TYPE TAG TREE PATH COMPONENTS: records a line.
apk_add() {
  _APK_FILE+=("$1")
  _APK_TEXT+=("$2")
  _APK_KIND+=("$3")
  _APK_STATE+=("$4")
  _APK_TYPE+=("$5")
  _APK_TAG+=("$6")
  _APK_TREE+=("$7")
  _APK_PATH+=("$8")
  _APK_COMPONENTS+=("$9")
}

# apk_read_line FILE LINE: records one line of a repository file.
apk_read_line() {
  local rest=$2 state='' type='' tag='' url='' names='' found kind=other tree='' below='' i=0
  local -a words=()

  if [[ $rest =~ ^[[:space:]]*#[[:space:]]*(.*)$ ]]; then
    state='#'
    rest=${BASH_REMATCH[1]}
  fi

  read -r -a words <<<"$rest"
  if ((${#words[@]} > 0)); then
    if [[ ${words[i]} == v[23] ]]; then
      type="${words[i]} "
      i=$((i + 1))
    fi

    if [[ ${words[i]-} == @* ]]; then
      tag="${words[i]} "
      i=$((i + 1))
    fi

    url=${words[i]-}
    names=${words[*]:i+1}
  fi

  if found=$(apk_classify "$url" "$names"); then
    read -r kind tree below <<<"$found"
  fi

  _APK_ORDER+=(${#_APK_FILE[@]})
  apk_add "$1" "$2" "$kind" "$state" "$type" "$tag" "$tree" "$below" "${names:+ $names}"
  apk_list "$1" "$kind" "$state" "$type" "$tag" "$url" "$names" "$below"
}

# apk_list FILE KIND STATE TYPE TAG URL NAMES BELOW: records a line that names a
# repository for the status report. BELOW is the path of a repository below its
# tree when the line is laid out like an official one.
apk_list() {
  local label=kept state=enabled url=$6 name=$8 path authority

  [[ $2 != official ]] || label=official
  if [[ -n $3 ]]; then
    # Of the commented lines only official repositories mean something.
    [[ $2 == official ]] || return 0
    state=disabled
  fi

  [[ -n $url ]] || return 0
  if [[ -z $name ]]; then
    # The last two parts of another address say most about what it holds. Its
    # credentials are no part of that.
    path=${url#*://}
    authority=${path%%/*}
    path=${authority##*@}${path#"$authority"}
    path=${path%/}
    name=${path##*/}
    if [[ $path == */* ]]; then
      path=${path%/*}
      name=${path##*/}/$name
    fi
  fi

  text_trim "$4$5"
  entry_add "$1" "$label" "$state" "$name${7:+ $7}" "$url" "$_TEXT_TRIMMED" "$url"
}

backend_apk_read_state() {
  local prefix=${_MC_ROOT%/} file line

  for file in "$prefix$_APK_MAIN" "$prefix"/etc/apk/repositories.d/*.list; do
    [[ -f $file ]] || continue
    _APK_FILES+=("${file#"$prefix"}")

    while IFS= read -r line || [[ -n $line ]]; do
      # An earlier run wrote this one.
      [[ $line != '# Managed by mirrorctl'* ]] || continue
      apk_read_line "${file#"$prefix"}" "$line"
    done <"$file"
  done
}

# Warns about lines that stay although they look like official repositories.
backend_apk_report_kept() {
  local i url
  for i in ${_APK_ORDER[@]+"${_APK_ORDER[@]}"}; do
    [[ ${_APK_KIND[i]} == lookalike && -z ${_APK_STATE[i]} ]] || continue
    url=${_APK_TREE[i]}/${_APK_PATH[i]}
    log_warn "kept $(url_redact "$url"): $(sources_unrecognized "$url")"
  done
}

backend_apk_has_official() {
  local i
  for i in ${_APK_ORDER[@]+"${_APK_ORDER[@]}"}; do
    [[ ${_APK_KIND[i]} != official || -n ${_APK_STATE[i]} ]] || return 0
  done
  return 1
}

# Prints the sources in use, one "KIND URL NAME" line for each address of an
# enabled official repository.
backend_apk_current() {
  local i
  for i in ${_APK_ORDER[@]+"${_APK_ORDER[@]}"}; do
    [[ ${_APK_KIND[i]} != other && -z ${_APK_STATE[i]} ]] || continue
    printf 'direct %s/%s %s%s\n' "${_APK_TREE[i]}" "${_APK_PATH[i]}" \
      "${_APK_PATH[i]}" "${_APK_COMPONENTS[i]}"
  done
}

# Prints what the chosen tree leaves the official repositories with, like
# backend_apk_current.
backend_apk_planned() {
  local i

  for i in ${_APK_ORDER[@]+"${_APK_ORDER[@]}"}; do
    [[ ${_APK_KIND[i]} == official && -z ${_APK_STATE[i]} ]] || continue
    printf 'direct %s %s%s\n' "${_APK_URL[i]}" "${_APK_PATH[i]}" "${_APK_COMPONENTS[i]}"
  done
}

backend_apk_mirror_key() {
  printf alpine
}

backend_apk_official_url() {
  printf '%s' "$_MC_APK_OFFICIAL_URL"
}

# Prints the file below a tree that shows the age of a mirror.
backend_apk_speed_release() {
  printf '%s/main/%s/APKINDEX.tar.gz' "$_MC_APK_BRANCH" "$_MC_ARCH"
}

# Prints the file below a tree that speed tests download, a larger index.
backend_apk_speed_data() {
  printf '%s/community/%s/APKINDEX.tar.gz' "$_MC_APK_BRANCH" "$_MC_ARCH"
}

# backend_apk_published FILE: prints when the index in FILE was signed, in seconds
# since the epoch: the time of the first member of the archive, which a tar header
# holds as eleven octal digits after 136 bytes.
backend_apk_published() {
  local stamp
  # head stops reading early, which ends gzip with a broken pipe.
  stamp=$({ gzip -dc "$1" 2>/dev/null || true; } | head -c 147 | tail -c 11)
  [[ $stamp =~ ^[0-7]{11}$ ]] || return 1
  printf '%s' $((8#$stamp))
}

# --- planning ----------------------------------------------------------------

# apk_add_default REPOSITORY: puts a default repository of the release next in the
# new order.
apk_add_default() {
  _APK_ORDER+=(${#_APK_FILE[@]})
  apk_add "$_APK_MAIN" '' official '' '' '' "$_MC_APK_OFFICIAL_URL" "$_MC_APK_BRANCH/$1" ''
}

# Replaces the official lines that were read with those of a fresh installation,
# at the place of the first one in the main file, or at its end.
apk_reset_lines() {
  local i added=no
  local -a read=(${_APK_ORDER[@]+"${_APK_ORDER[@]}"})

  _APK_ORDER=()
  for i in ${read[@]+"${read[@]}"} end; do
    if [[ $added == no ]] && { [[ $i == end || ${_APK_FILE[i]} != "$_APK_MAIN" ]] ||
      [[ ${_APK_KIND[i]} == official ]]; }; then
      added=yes
      apk_add_default main
      apk_add_default community
    fi

    [[ $i == end || ${_APK_KIND[i]} == official ]] || _APK_ORDER+=("$i")
  done

  [[ ${_APK_FILES[0]-} == "$_APK_MAIN" ]] ||
    _APK_FILES=("$_APK_MAIN" ${_APK_FILES[@]+"${_APK_FILES[@]}"})
}

# apk_addresses NUMBER: prints the addresses of the indexes that an official line
# names below a tree, one per component.
apk_addresses() {
  local name names=${_APK_COMPONENTS[$1]}

  if [[ -z $names ]]; then
    printf '%s\n' "${_APK_PATH[$1]}"
    return
  fi

  for name in $names; do
    printf '%s/%s\n' "${_APK_PATH[$1]}" "$name"
  done
}

# apk_check_freshness PATH FILE: warns when the mirror that served the index in
# FILE is behind the official source.
apk_check_freshness() {
  # Without the official source there is nothing to compare with.
  net_fetch "$_MC_APK_OFFICIAL_URL/$1" "$2.official" || return 0
  ! probe_lags "$(backend_apk_published "$2.official")" "$(backend_apk_published "$2")" ||
    log_warn "$_MC_TARGET_ID lags behind the official source for ${1%/*/*}$_MC_PROBE_BEHIND"
}

# apk_probe_line NUMBER: makes sure the new address of an official line serves it.
apk_probe_line() {
  local i=$1 address index url file=$_MC_STAGE/index.$1

  while IFS= read -r address; do
    index=$address/$_MC_ARCH/APKINDEX.tar.gz
    url=${_APK_URL[i]%/"${_APK_PATH[i]}"}/$index

    if ! net_fetch "$url" "$file"; then
      case $_MC_NET_ERROR in
        unreachable) die "$_MC_EXIT_PRECHECK" "Cannot reach $url" ;;
        certificate) probe_certificate "$url" ;;
      esac
      die "$_MC_EXIT_PRECHECK" "$url is missing"
    fi

    [[ $_MC_TARGET_KIND == official ]] || apk_check_freshness "$index" "$file"
  done < <(apk_addresses "$i")
}

# Checks every enabled official repository at its new address.
apk_probe() {
  local i
  net_init
  log_step "Checking the sources"
  for i in ${_APK_ORDER[@]+"${_APK_ORDER[@]}"}; do
    [[ ${_APK_KIND[i]} == official && -z ${_APK_STATE[i]} ]] || continue
    apk_probe_line "$i"
  done
}

backend_apk_resolve() {
  local i tree

  target_refuse_apt_options
  [[ $_MC_OPT_RESET != yes ]] || apk_reset_lines
  tree=$_MC_APK_OFFICIAL_URL
  if [[ $_MC_TARGET_KIND != official ]]; then
    tree=$(target_tree_url alpine) ||
      die "$_MC_EXIT_PRECHECK" "Mirror $_MC_TARGET_ID does not carry alpine"
  fi

  _APK_URL=()
  for ((i = 0; i < ${#_APK_FILE[@]}; i++)); do
    _APK_URL[i]=''
    [[ ${_APK_KIND[i]} == official ]] || continue

    ! url_split "${_APK_TREE[i]}" || [[ -z $_URL_USERINFO ]] ||
      die "$_MC_EXIT_PRECHECK" "The official repository on $_URL_HOST carries credentials; they would be sent to another host"

    _APK_URL[i]=$tree/${_APK_PATH[i]}
  done

  [[ $_MC_ROOT != / ]] || apk_probe
}

tpl_apk_line() {
  cat <<'TPL'
{{STATE}}{{TYPE}}{{TAG}}{{URL}}{{COMPONENTS}}
TPL
}

# apk_render_line NUMBER: prints a line as the plan wants it. A line that already
# has its address stays as the user wrote it.
apk_render_line() {
  local i=$1

  if [[ ${_APK_KIND[i]} != official ]] ||
    [[ -n ${_APK_TEXT[i]} && ${_APK_URL[i]} == "${_APK_TREE[i]}/${_APK_PATH[i]}" ]]; then
    printf '%s\n' "${_APK_TEXT[i]}"
    return
  fi

  render "$(tpl_apk_line)" "STATE=${_APK_STATE[i]}" "TYPE=${_APK_TYPE[i]}" \
    "TAG=${_APK_TAG[i]}" "URL=${_APK_URL[i]}" "COMPONENTS=${_APK_COMPONENTS[i]}"
}

# apk_plan_file FILE: plans the new content of one file, if any line changes.
apk_plan_file() {
  local path=$1 i line content='' current='' official=no

  for i in ${_APK_ORDER[@]+"${_APK_ORDER[@]}"}; do
    [[ ${_APK_FILE[i]} == "$path" ]] || continue
    line=$(apk_render_line "$i")
    content+=$line$'\n'
    [[ ${_APK_KIND[i]} != official ]] || official=yes
  done

  if [[ -f $(fs_path "$path") ]]; then
    while IFS= read -r line || [[ -n $line ]]; do
      [[ $line == '# Managed by mirrorctl'* ]] || current+=$line$'\n'
    done <"$(fs_path "$path")"
  fi

  [[ $content != "$current" ]] || return 0

  # A file of its own that held nothing but official repositories goes away.
  if [[ -z $content && $path != "$_APK_MAIN" ]]; then
    plan_delete "$path"
    return 0
  fi

  [[ $official != yes ]] || content=$(target_header)$'\n'$content
  plan_write "$path" "$content"
}

backend_apk_plan() {
  local path
  for path in ${_APK_FILES[@]+"${_APK_FILES[@]}"}; do
    apk_plan_file "$path"
  done
}

# --- trial and verification --------------------------------------------------

# apk_update DIRECTORY [OPTION...]: reads the indexes of the enabled official
# repositories only, and fails when any of them cannot be read.
apk_update() {
  local dir=$1 i lines=''
  shift

  for i in ${_APK_ORDER[@]+"${_APK_ORDER[@]}"}; do
    [[ ${_APK_KIND[i]} == official && -z ${_APK_STATE[i]} ]] || continue
    lines+=$(apk_render_line "$i")$'\n'
  done

  [[ -n $lines ]] || return 0
  mkdir -p "$dir"
  printf '%s' "$lines" >"$dir/repositories"

  apk update --repositories-file "$dir/repositories" "$@" </dev/null >"$dir/update.log" 2>&1 &&
    return 0

  log_excerpt "$dir/update.log"
  return 1
}

# Reads the new repositories into a private cache; the system is not touched.
backend_apk_trial() {
  mkdir -p "$_MC_STAGE/trial/cache"
  apk_update "$_MC_STAGE/trial" --cache-dir "$_MC_STAGE/trial/cache"
}

# Refreshes the official repositories in place, leaving all others alone, so that
# a broken third-party repository cannot cause a rollback.
backend_apk_verify() {
  apk_update "$_MC_STAGE/verify"
}

# backend_apk_install PACKAGE...: prints the command that installs packages with
# this package manager, as mirrorctl asks for software that the system lacks.
backend_apk_install() {
  printf 'apk update && apk add %s' "$*"
}
