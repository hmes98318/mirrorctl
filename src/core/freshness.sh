# shellcheck shell=bash
# How far a mirror is behind the official source, told by one file below the tree
# of each. The speed test and --mirror auto judge mirrors by it. What a planned
# change may use is checked repository by repository instead (see probe_lags).

# The file below a tree that shows how far a mirror has got, in which {{ARCH}}
# stands for the architecture, and how it states the time: "published" as the
# release files of the backend do, "epoch" as seconds, or as a "date" on its first
# line. Without a file, the release file of the speed test is read.
_MC_FRESH_FILE=''
_MC_FRESH_FORMAT=published
# "no" for a file that is written on a schedule, or by a source that publishes all
# the time. Any other one is renewed now and then, so that a mirror which has not
# taken over a publication yet seems to be behind by the whole time since the one
# before: that is not held against it for a day.
_MC_FRESH_GRACE=yes
# Days that a mirror may be behind and still be chosen.
_MC_FRESH_LIMIT=7

# Prints the freshness file of this system, below the tree of a mirror.
fresh_file() {
  local file=$_MC_FRESH_FILE

  [[ -n $file ]] || file=$(backend speed_release) || return 1
  file=${file//"{{ARCH}}"/"$_MC_ARCH"}
  printf '%s' "$file"
}

# fresh_time FILE: prints the time that the freshness file in FILE states, in
# seconds since the epoch; fails when it states none.
fresh_time() {
  local line=''

  if [[ $_MC_FRESH_FORMAT == published ]]; then
    backend published "$1"
    return
  fi

  IFS= read -r line <"$1" || true # the line may lack its newline

  if [[ $_MC_FRESH_FORMAT == epoch ]]; then
    [[ $line =~ ^[0-9]+$ ]] || return 1
    printf '%s' "$line"
    return
  fi

  # date takes an empty text for today.
  [[ -n $line ]] && date -u -d "$line" +%s 2>/dev/null
}

# Prints the time of the official source that mirrors are compared with. When it
# cannot be read, warns and fails: the newest mirror then stands for it.
fresh_reference() {
  local file=$_MC_STAGE/fresh.official

  net_fetch "$(backend official_url)/$(fresh_file)" "$file" && fresh_time "$file" && return
  log_warn "The age of the official source cannot be read; mirrors are compared with the newest one"
  return 1
}

# fresh_days UPDATED REFERENCE: prints how many whole days a mirror updated at
# UPDATED is behind REFERENCE, 0 for one that is current: no more than a day
# behind. Both are seconds since the epoch; fails when either is empty.
fresh_days() {
  local lag

  [[ -n $1 && -n $2 ]] || return 1
  lag=$(($2 - $1))

  if ((lag <= 86400)) ||
    { [[ $_MC_FRESH_GRACE == yes ]] && (($(date -u +%s) - $2 < 86400)); }; then
    printf 0
  else
    printf '%d' $((lag / 86400))
  fi
}
