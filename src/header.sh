#!/usr/bin/env bash
# mirrorctl @VERSION@: switch the official package sources of a Linux system
# between mirrors and back. Run it with --help for usage.
#
# SPDX-License-Identifier: MIT
#
# This file is generated from the sources in src/ and data/. Do not edit it.

# The checks below must stay valid POSIX sh, so that another shell can report
# what is missing before it reaches any Bash syntax.
if [ -z "${BASH_VERSION:-}" ]; then
  echo 'mirrorctl needs Bash 4.2 or later. Run it with: bash mirrorctl.sh' >&2
  echo 'On Alpine Linux, install Bash first: apk add bash' >&2
  exit 3
fi
case "$BASH_VERSION" in
  [0-3].* | 4.[01].*)
    echo "mirrorctl needs Bash 4.2 or later; this is Bash $BASH_VERSION." >&2
    exit 3
    ;;
esac

# Bash started as "sh" begins in POSIX mode, which rejects syntax used below.
set +o posix
set -Eeuo pipefail

_MC_VERSION='@VERSION@'
