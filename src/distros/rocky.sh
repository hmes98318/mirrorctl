# shellcheck shell=bash
# Rocky Linux releases: where each official repository lives, by id.

# distro_rocky_init: checks that the release is supported and describes it to the
# dnf backend.
distro_rocky_init() {
  local major=${_MC_OS_VERSION%%.*}
  case $major in
    8) _MC_DNF_GPGKEY=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-rockyofficial ;;
    9 | 10) _MC_DNF_GPGKEY=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-$major ;;
    *)
      die "$_MC_EXIT_UNSUPPORTED" "Unsupported Rocky Linux release: $_MC_OS_PRETTY (supported: 8 to 10)"
      ;;
  esac

  _MC_BACKEND=dnf
  _MC_DNF_COMMAND=dnf
  _MC_DNF_TREE=rocky
  _MC_DNF_OFFICIAL_URL=https://dl.rockylinux.org/pub/rocky
  _MC_DNF_DEFAULTS='baseos appstream extras'
  distro_epel_init

  # AppStream is published more often than the repository of the speed test.
  _MC_FRESH_FILE="$major/AppStream/{{ARCH}}/os/repodata/repomd.xml"
}

# distro_rocky_trees HOST KIND: names the trees of the mirror catalog that serve
# the distribution.
distro_rocky_trees() {
  _SOURCES_KEYS='rocky epel'
  _SOURCES_ROOTS=''
}

# distro_rocky_official_host HOST: succeeds for hosts run by the project.
distro_rocky_official_host() {
  [[ $1 == rockylinux.org || $1 == *.rockylinux.org ]] || distro_epel_official_host "$1"
}

# distro_rocky_directory ID DIRECTORY QUERY FILE DEBUG_FILE SOURCE_FILE: prints
# the table lines of the binary, debug, and source repositories that mirror one
# directory. QUERY names the directory to the official mirror list.
distro_rocky_directory() {
  local id=$1 directory=$2 query=$3 type=''
  local list='mirrorlist=https://mirrors.rockylinux.org/mirrorlist?arch='

  # Since Rocky 9, a variable selects the kind of release in the mirror list.
  [[ ${_MC_OS_VERSION%%.*} == 8 ]] || type=\$rltype
  printf '%s %s %s %s\n' \
    "$id" "$4" "\$releasever/$directory/\$basearch/os/" \
    "$list\$basearch&repo=$query-\$releasever$type" \
    "$id-debuginfo" "$5" "\$releasever/$directory/\$basearch/debug/tree/" \
    "$list\$basearch&repo=$query-\$releasever-debug$type" \
    "$id-source" "$6" "\$releasever/$directory/source/tree/" \
    "${list}source&repo=$query-\$releasever-source$type"
}

# Prints "ID FILE PATH OFFICIAL" for every official repository of the release.
distro_rocky_repos() {
  local entry file directory id
  distro_epel_repos

  if [[ ${_MC_OS_VERSION%%.*} == 8 ]]; then
    # Rocky 8 splits its repositories into one file per directory.
    for entry in baseos:BaseOS:BaseOS appstream:AppStream:AppStream extras:extras:Extras \
      plus:plus:Plus powertools:PowerTools:PowerTools ha:HighAvailability:HighAvailability \
      resilient-storage:ResilientStorage:ResilientStorage nfv:nfv:NFV rt:RT:RT devel:Devel:Devel; do
      IFS=: read -r id directory file <<<"$entry"
      distro_rocky_directory "$id" "$directory" "${directory/#plus/rockyplus}" \
        "Rocky-$file.repo" Rocky-Debuginfo.repo Rocky-Sources.repo
    done

    return 0
  fi

  for entry in rocky:BaseOS rocky:AppStream rocky:CRB rocky-addons:HighAvailability \
    rocky-addons:ResilientStorage rocky-addons:NFV rocky-addons:RT rocky-addons:SAP \
    rocky-addons:SAPHANA rocky-extras:extras rocky-extras:plus rocky-security:security \
    rocky-devel:devel; do
    IFS=: read -r file directory <<<"$entry"
    distro_rocky_directory "${directory,,}" "$directory" "$directory" \
      "$file.repo" "$file.repo" "$file.repo"
  done
}
