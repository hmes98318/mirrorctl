# shellcheck shell=bash
# Line differences for the change summary, without depending on diff(1).

# diff_lines OLD NEW: prints the lines of both files, prefixed with "-" for lines
# only in OLD, "+" for lines only in NEW, and a space for common lines. Either file
# may be /dev/null. Repository files are small, so the quadratic table is fine.
diff_lines() {
  local -a old=() new=() table=()
  local n m width i j down right

  mapfile -t old <"$1"
  mapfile -t new <"$2"

  n=${#old[@]}
  m=${#new[@]}
  width=$((m + 1))

  # table[i * width + j] is the longest common subsequence of old[i..] and new[j..].
  for ((i = n - 1; i >= 0; i--)); do
    for ((j = m - 1; j >= 0; j--)); do
      if [[ ${old[i]} == "${new[j]}" ]]; then
        table[i * width + j]=$((${table[(i + 1) * width + j + 1]:-0} + 1))
      else
        down=${table[(i + 1) * width + j]:-0}
        right=${table[i * width + j + 1]:-0}
        table[i * width + j]=$((down >= right ? down : right))
      fi
    done
  done

  i=0
  j=0
  while ((i < n || j < m)); do
    if ((i < n && j < m)) && [[ ${old[i]} == "${new[j]}" ]]; then
      printf ' %s\n' "${old[i]}"
      i=$((i + 1))
      j=$((j + 1))
    elif ((i < n)) && ((j >= m || ${table[(i + 1) * width + j]:-0} >= ${table[i * width + j + 1]:-0})); then
      printf -- '-%s\n' "${old[i]}"
      i=$((i + 1))
    else
      printf '+%s\n' "${new[j]}"
      j=$((j + 1))
    fi
  done
}
