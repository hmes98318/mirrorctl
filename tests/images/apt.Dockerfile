# Debian and Ubuntu images ship without a download tool and CA certificates,
# which mirrorctl needs before it starts. Both tools are added, so that a test
# can remove one to try the other.
ARG BASE=debian:13
FROM ${BASE}

# Sources that the packages come from, separated by semicolons, for releases that
# have left the usual archives. The sources of the image stay as they are.
ARG ARCHIVE_SOURCES=

RUN set -eu; \
    options=''; \
    if [ -n "$ARCHIVE_SOURCES" ]; then \
      printf '%s\n' "$ARCHIVE_SOURCES" | tr ';' '\n' >/tmp/archive.list; \
      options='-o Dir::Etc::SourceList=/tmp/archive.list -o Dir::Etc::SourceParts=/dev/null -o Acquire::Check-Valid-Until=false'; \
    fi; \
    apt-get $options update -qq; \
    apt-get $options install -y -qq --no-install-recommends ca-certificates curl wget; \
    rm -rf /var/lib/apt/lists/* /tmp/archive.list
