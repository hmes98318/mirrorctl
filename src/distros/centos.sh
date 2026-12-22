# shellcheck shell=bash
# CentOS Linux and CentOS Stream: where each official repository lives, by id.
# Releases that reached their end of life are served from the vault only.

# distro_centos_init: checks that the release is supported and describes it to the
# dnf backend.
distro_centos_init() {
  local major=${_MC_OS_VERSION%%.*} key=centosofficial

  _MC_DNF_COMMAND=dnf
  _MC_DNF_DEFAULTS='baseos appstream extras'

  case $_MC_OS_NAME:$major in
    'CentOS Linux:7')
      _MC_DNF_COMMAND=yum
      _MC_DNF_DEFAULTS='base updates extras'
      _MC_DNF_SPEED_ID=base
      key=CentOS-7
      _MC_EOL=yes
      ;;
    'CentOS Linux:8') _MC_EOL=yes ;;
    'CentOS Stream:8')
      _MC_DNF_DEFAULTS+=' extras-common'
      _MC_EOL=yes
      ;;
    'CentOS Stream:9') _MC_DNF_DEFAULTS='baseos appstream extras-common' ;;
    'CentOS Stream:10')
      _MC_DNF_DEFAULTS='baseos appstream extras-common'
      key=centosofficial-SHA256
      ;;
    *)
      die "$_MC_EXIT_UNSUPPORTED" "Unsupported CentOS release: $_MC_OS_PRETTY" \
        "(supported: CentOS Linux 7 and 8, CentOS Stream 8 to 10)"
      ;;
  esac

  # CentOS Linux has no EPEL that still changes.
  [[ $_MC_OS_NAME != 'CentOS Stream' ]] || distro_epel_init

  _MC_BACKEND=dnf
  _MC_DNF_GPGKEY=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-$key

  if [[ $_MC_EOL == yes ]]; then
    _MC_DNF_TREE=centos-vault
    _MC_DNF_OFFICIAL_URL=https://vault.centos.org
  else
    _MC_DNF_TREE=centos-stream
    _MC_DNF_OFFICIAL_URL=https://mirror.stream.centos.org
    # The time of the last synchronization. The vault of ended releases keeps an
    # old one, so only the release files can judge it.
    _MC_FRESH_FILE=TIME
    _MC_FRESH_FORMAT=epoch
    _MC_FRESH_GRACE=no
  fi
}

# distro_centos_trees HOST KIND: names the trees of the mirror catalog that serve
# the distribution.
distro_centos_trees() {
  _SOURCES_KEYS='centos-stream centos-vault epel'
  _SOURCES_ROOTS=''
}

# distro_centos_official_host HOST: succeeds for hosts run by the project.
distro_centos_official_host() {
  [[ $1 == centos.org || $1 == *.centos.org ]] || distro_epel_official_host "$1"
}

# distro_centos_vault ID FILE PATH [KEY]: prints the table line of a repository
# of an archived release. KEY names a signing key that differs from that of the
# release.
distro_centos_vault() {
  printf '%s %s %s baseurl=%s/%s %s\n' "$1" "$2" "$3" "$_MC_DNF_OFFICIAL_URL" "$3" \
    "${4:+file:///etc/pki/rpm-gpg/$4}"
}

distro_centos7_repos() {
  local entry id file directory release=7.9.2009 prefix=''
  local contentdir=${_REPO_VARS[contentdir]-}

  # Architectures other than x86_64 have a tree of their own.
  [[ $contentdir != altarch && (-n $contentdir || $_MC_ARCH == x86_64) ]] || prefix=altarch/

  for entry in base:Base:os updates:Base:updates extras:Base:extras \
    centosplus:Base:centosplus cr:CR:cr fasttrack:fasttrack:fasttrack; do
    IFS=: read -r id file directory <<<"$entry"
    distro_centos_vault "$id" "CentOS-$file.repo" "$prefix$release/$directory/\$basearch/"
  done

  # Source packages are the same for every architecture.
  for entry in base:os updates:updates extras:extras centosplus:centosplus; do
    IFS=: read -r id directory <<<"$entry"
    distro_centos_vault "$id-source" CentOS-Sources.repo "$release/$directory/Source/"
  done
}

distro_centos8_repos() {
  local entry id file directory release=8.5.2111

  for entry in baseos:BaseOS:BaseOS appstream:AppStream:AppStream cr:ContinuousRelease:cr \
    devel:Devel:Devel extras:Extras:extras fasttrack:FastTrack:fasttrack \
    ha:HighAvailability:HighAvailability plus:Plus:centosplus powertools:PowerTools:PowerTools; do
    IFS=: read -r id file directory <<<"$entry"
    distro_centos_vault "$id" "CentOS-Linux-$file.repo" "$release/$directory/\$basearch/os/"
  done

  for entry in baseos:BaseOS appstream:AppStream extras:extras plus:centosplus; do
    IFS=: read -r id directory <<<"$entry"
    distro_centos_vault "$id-source" CentOS-Linux-Sources.repo "$release/$directory/Source/"
  done
}

distro_centos_stream8_repos() {
  local entry id file directory release=8-stream

  for entry in baseos:BaseOS:BaseOS appstream:AppStream:AppStream extras:Extras:extras \
    ha:HighAvailability:HighAvailability nfv:NFV:NFV powertools:PowerTools:PowerTools \
    rt:RealTime:RT resilientstorage:ResilientStorage:ResilientStorage; do
    IFS=: read -r id file directory <<<"$entry"
    distro_centos_vault "$id" "CentOS-Stream-$file.repo" "$release/$directory/\$basearch/os/"
  done

  distro_centos_vault extras-common CentOS-Stream-Extras-common.repo \
    "$release/extras/\$basearch/extras-common/" RPM-GPG-KEY-CentOS-SIG-Extras

  for entry in baseos:BaseOS appstream:AppStream extras:extras ha:HighAvailability nfv:NFV \
    powertools:PowerTools rt:RT resilientstorage:ResilientStorage; do
    IFS=: read -r id directory <<<"$entry"
    distro_centos_vault "$id-source" CentOS-Stream-Sources.repo "$release/$directory/Source/"
  done
}

# distro_centos_stream ID FILE PATH REPOSITORY ARCH [KEY]: prints the table line
# of a CentOS Stream repository, which the official metalink calls REPOSITORY.
distro_centos_stream() {
  printf '%s %s %s metalink=%s?repo=%s&arch=%s&protocol=https,http %s\n' "$1" "$2" "$3" \
    https://mirrors.centos.org/metalink "$4" "$5" "${6:+file:///etc/pki/rpm-gpg/$6}"
}

distro_centos_stream_repos() {
  local entry id file directory repository key=RPM-GPG-KEY-CentOS-SIG-Extras-SHA512

  for entry in baseos:centos:BaseOS appstream:centos:AppStream crb:centos:CRB \
    highavailability:centos-addons:HighAvailability nfv:centos-addons:NFV rt:centos-addons:RT \
    resilientstorage:centos-addons:ResilientStorage; do
    IFS=: read -r id file directory <<<"$entry"
    distro_centos_stream "$id" "$file.repo" "\$stream/$directory/\$basearch/os/" \
      "centos-$id-\$stream" \$basearch
    distro_centos_stream "$id-debuginfo" "$file.repo" \
      "\$stream/$directory/\$basearch/debug/tree/" "centos-$id-debug-\$stream" \$basearch
    distro_centos_stream "$id-source" "$file.repo" "\$stream/$directory/source/tree/" \
      "centos-$id-source-\$stream" source
  done

  repository=centos-extras-sig-extras-common
  distro_centos_stream extras-common centos-addons.repo \
    SIGs/\$stream/extras/\$basearch/extras-common/ "$repository-\$stream" \$basearch "$key"
  distro_centos_stream extras-common-source centos-addons.repo \
    SIGs/\$stream/extras/source/extras-common/ "$repository-source-\$stream" source "$key"
}

# Prints "ID FILE PATH OFFICIAL [KEY]" for every official repository of the
# release, and for those of EPEL on CentOS Stream.
distro_centos_repos() {
  [[ $_MC_OS_NAME != 'CentOS Stream' ]] || distro_epel_repos

  case $_MC_OS_NAME:${_MC_OS_VERSION%%.*} in
    'CentOS Linux:7') distro_centos7_repos ;;
    'CentOS Linux:8') distro_centos8_repos ;;
    'CentOS Stream:8') distro_centos_stream8_repos ;;
    *) distro_centos_stream_repos ;;
  esac
}
