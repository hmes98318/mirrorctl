# shellcheck shell=bash
# AlmaLinux releases: where each official repository lives, by id.

# distro_almalinux_init: checks that the release is supported and describes it to
# the dnf backend.
distro_almalinux_init() {
  local major=${_MC_OS_VERSION%%.*} key
  key=AlmaLinux-$major
  _MC_DNF_DEFAULTS='baseos appstream extras'

  case $major in
    8) key=AlmaLinux ;;
    9) ;;
    10) _MC_DNF_DEFAULTS+=' crb' ;;
    *)
      die "$_MC_EXIT_UNSUPPORTED" "Unsupported AlmaLinux release: $_MC_OS_PRETTY (supported: 8 to 10)"
      ;;
  esac

  _MC_BACKEND=dnf
  _MC_DNF_COMMAND=dnf
  _MC_DNF_TREE=almalinux
  _MC_DNF_OFFICIAL_URL=https://repo.almalinux.org/almalinux
  _MC_DNF_GPGKEY=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-$key
  distro_epel_init

  # The time of the last synchronization.
  _MC_FRESH_FILE=TIME
  _MC_FRESH_FORMAT=epoch
  _MC_FRESH_GRACE=no
}

# distro_almalinux_trees HOST KIND: names the trees of the mirror catalog that serve
# the distribution.
distro_almalinux_trees() {
  _SOURCES_KEYS='almalinux epel'
  _SOURCES_ROOTS=''
}

# distro_almalinux_official_host HOST: succeeds for hosts run by the project.
distro_almalinux_official_host() {
  [[ $1 == almalinux.org || $1 == *.almalinux.org ]] || distro_epel_official_host "$1"
}

# distro_almalinux_directory ID DIRECTORY FILE DEBUG_QUERY: prints the table
# lines of the binary, debug, and source repositories that mirror one directory.
# DEBUG_QUERY is the suffix of the debug repository in the official mirror list.
# Debug and source packages are only in the official vault and in full mirrors.
distro_almalinux_directory() {
  local list=mirrorlist=https://mirrors.almalinux.org/mirrorlist/\$releasever/
  printf '%s %s %s %s\n' \
    "$1" "$3" "\$releasever/$2/\$basearch/os/" "$list$1" \
    "$1-debuginfo" "$3" "\$releasever/$2/debug/\$basearch/" "$list$1-$4" \
    "$1-source" "$3" "\$releasever/$2/Source/" "$list$1-source"
}

# Prints "ID FILE PATH OFFICIAL" for every official repository of the release.
distro_almalinux_repos() {
  local entry id directory file
  distro_epel_repos

  if [[ ${_MC_OS_VERSION%%.*} == 8 ]]; then
    # AlmaLinux 8 keeps the default repositories in one file.
    for entry in baseos:BaseOS appstream:AppStream extras:extras ha:HighAvailability \
      plus:plus powertools:PowerTools resilientstorage:ResilientStorage sap:SAP \
      saphana:SAPHANA; do
      IFS=: read -r id directory <<<"$entry"

      case $id in
        baseos | appstream | extras) file=almalinux.repo ;;
        *) file=almalinux-$id.repo ;;
      esac

      distro_almalinux_directory "$id" "$directory" "$file" debuginfo
    done

    return 0
  fi

  for entry in baseos:BaseOS appstream:AppStream crb:CRB extras:extras \
    highavailability:HighAvailability plus:plus resilientstorage:ResilientStorage sap:SAP \
    saphana:SAPHANA; do
    IFS=: read -r id directory <<<"$entry"
    distro_almalinux_directory "$id" "$directory" "almalinux-$id.repo" debug
  done
}
