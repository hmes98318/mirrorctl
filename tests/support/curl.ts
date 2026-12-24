/**
 * A stand-in for the `curl` command that answers requests with chosen statuses
 * and times, so that latency checks need no network.
 */
import type { Container } from "./docker.ts";

/** What a host answers: an HTTP status and the time that the request took. */
export interface Reply {
  readonly status: number;
  readonly milliseconds: number;
  /** Seconds that the answer is held back, for a host that is slow. */
  readonly delaySeconds?: number;
}

/** How hosts that are not named behave; they never answer. */
export interface Unnamed {
  /** Seconds that pass before `curl` gives up on them. */
  readonly delaySeconds?: number;
}

/** File in the container that collects the arguments of every call. */
export const CURL_LOG = "/tmp/curl.log";

/** The shell command that waits before a reply, empty when there is no delay. */
function wait(seconds: number | undefined): string {
  return seconds === undefined ? "" : `sleep ${String(seconds)}; `;
}

/**
 * Installs a `curl` that fills the `-w` format of each call with the reply of
 * the host in its last argument. Hosts that are not named do not answer, which
 * `curl` reports with status 000 and exit status 7. Also gives the system a CA
 * bundle, so that HTTPS addresses are asked for as they are.
 */
export async function fakeCurl(
  container: Container,
  replies: Readonly<Record<string, Reply>>,
  unnamed: Unnamed = {},
): Promise<void> {
  const cases = Object.entries(replies).map(([host, reply]) => {
    const seconds = (reply.milliseconds / 1000).toFixed(6);

    return `  ${host}) ${wait(reply.delaySeconds)}answer ${String(reply.status)} ${seconds} ;;`;
  });

  await container.writeFile(
    "/usr/local/bin/curl",
    [
      "#!/bin/sh",
      `printf '%s\\n' "$*" >>${CURL_LOG}`,
      "format=''",
      "previous=''",
      "for argument; do",
      '  [ "$previous" != -w ] || format=$argument',
      "  previous=$argument",
      "done",
      "# The address is the last argument.",
      "host=${previous#*://}",
      "host=${host%%/*}",
      "answer() {",
      "  printf '%s' \"$format\" |",
      '    sed -e "s/%{http_code}/$1/" -e "s/%{time_total}/$2/"',
      "}",
      "case $host in",
      ...cases,
      "  *)",
      `    ${wait(unnamed.delaySeconds)}answer 000 0.000000`,
      "    exit 7",
      "    ;;",
      "esac",
      "",
    ].join("\n"),
  );
  await container.mustSh(
    "chmod 755 /usr/local/bin/curl && " +
      "{ [ -s /etc/ssl/certs/ca-certificates.crt ] || " +
      "[ -s /etc/pki/tls/certs/ca-bundle.crt ] || " +
      "{ mkdir -p /etc/ssl/certs && echo test >/etc/ssl/certs/ca-certificates.crt; }; }",
  );
}

/**
 * Setup of a container that has to use GNU `wget`: the test images of Debian and
 * Ubuntu bring both tools, and mirrorctl takes `curl` when it finds it.
 */
export const WITHOUT_CURL = "rm /usr/bin/curl";
