# shellcheck shell=bash
# Fedora releases: where each official repository lives, by id.

# distro_fedora_init: checks that the release is supported and describes it to the
# dnf5 backend.
distro_fedora_init() {
  case $_MC_OS_VERSION in
    42 | 43 | 44 | 45) ;;
    *)
      die "$_MC_EXIT_UNSUPPORTED" "Unsupported Fedora release: $_MC_OS_PRETTY (supported: 42 to 45)"
      ;;
  esac

  _MC_BACKEND=dnf5
  _MC_DNF_COMMAND=dnf5
  _MC_DNF_TREE=fedora
  _MC_DNF_OFFICIAL_URL=https://dl.fedoraproject.org/pub/fedora/linux
  _MC_DNF_DEFAULTS='fedora updates'
  _MC_DNF_SPEED_ID=updates
  _MC_DNF_GPGKEY=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-fedora-\$releasever-\$basearch
  _DNF_VAR_DIRS=(/usr/share/dnf5/vars.d /etc/dnf/vars)

  # ISO dates compare as text.
  if [[ -n $_MC_OS_SUPPORT_END && $(date -u +%F) > $_MC_OS_SUPPORT_END ]]; then
    _MC_EOL=yes
    _MC_DNF_ARCHIVE_URL=https://archives.fedoraproject.org/pub/archive/fedora/linux
    _MC_DNF_OFFICIAL_URL=$_MC_DNF_ARCHIVE_URL
  else
    # Updates, which the speed test reads, are published all day.
    _MC_FRESH_GRACE=no
  fi
}

# distro_fedora_trees HOST KIND: names the trees of the mirror catalog that serve
# the distribution.
distro_fedora_trees() {
  _SOURCES_KEYS=fedora
  _SOURCES_ROOTS=''
}

# distro_fedora_official_host HOST: succeeds for hosts run by the project.
distro_fedora_official_host() {
  [[ $1 == fedoraproject.org || $1 == *.fedoraproject.org ]]
}

# distro_fedora_directory ID FILE REPOSITORY PATH: prints the table line of one
# repository. REPOSITORY is its name at the official metalink service.
distro_fedora_directory() {
  printf '%s %s %s %s\n' "$1" "$2" "$4" \
    "metalink=https://mirrors.fedoraproject.org/metalink?repo=$3&arch=\$basearch"
}

# Prints "ID FILE PATH OFFICIAL" for every official repository of the release.
# The OpenH264 repository is served by Cisco, which no mirror may copy.
distro_fedora_repos() {
  local release=releases/\$releasever/Everything
  local updates=updates/\$releasever/Everything
  local testing=updates/testing/\$releasever/Everything
  local number=f\$releasever

  distro_fedora_directory fedora fedora.repo fedora-\$releasever "$release/\$basearch/os/"
  distro_fedora_directory fedora-debuginfo fedora.repo fedora-debug-\$releasever \
    "$release/\$basearch/debug/tree/"
  distro_fedora_directory fedora-source fedora.repo fedora-source-\$releasever \
    "$release/source/tree/"

  distro_fedora_directory updates fedora-updates.repo "updates-released-$number" \
    "$updates/\$basearch/"
  distro_fedora_directory updates-debuginfo fedora-updates.repo "updates-released-debug-$number" \
    "$updates/\$basearch/debug/"
  distro_fedora_directory updates-source fedora-updates.repo "updates-released-source-$number" \
    "$updates/source/tree/"

  distro_fedora_directory updates-testing fedora-updates-testing.repo "updates-testing-$number" \
    "$testing/\$basearch/"
  distro_fedora_directory updates-testing-debuginfo fedora-updates-testing.repo \
    "updates-testing-debug-$number" "$testing/\$basearch/debug/"
  distro_fedora_directory updates-testing-source fedora-updates-testing.repo \
    "updates-testing-source-$number" "$testing/source/tree/"
}
