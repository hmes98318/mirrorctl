/**
 * Fault injection shared by the failure tests of the RPM package managers: dnf,
 * yum, dnf5, and zypper.
 */
import type { Container } from "./docker.ts";
import { notFound } from "./fake-mirror.ts";
import type { Handler } from "./fake-mirror.ts";

/**
 * Replaces the package manager with a stand-in whose trial succeeds and whose
 * verification runs a shell command and exits with the given status, so that the
 * flow can be tested without a mirror that holds real metadata. Only the trial
 * uses a private cache directory.
 */
export async function interceptMakecache(
  container: Container,
  command: string,
  verification: number,
  whileVerifying = ":",
): Promise<void> {
  await container.writeFile(
    `/usr/local/bin/${command}`,
    `#!/bin/sh
case "$*" in
  *--setopt=cachedir=*) exit 0 ;;
  *makecache*)
    ${whileVerifying}
    exit ${String(verification)}
    ;;
esac
exec /usr/bin/${command} "$@"
`,
  );
  await container.mustSh(`chmod 755 /usr/local/bin/${command}`);
}

/** Answers every metadata file with a repository made at the given time. */
export function metadata(timestamp: number): Handler {
  return (request, response) => {
    if (request.url?.endsWith("/repodata/repomd.xml") !== true) {
      notFound(request, response);

      return;
    }

    response
      .writeHead(200)
      .end(
        request.method === "HEAD"
          ? ""
          : `<repomd>\n<data type="primary">\n<location href="repodata/primary.xml.gz"/>\n<timestamp>${String(timestamp)}</timestamp>\n</data>\n</repomd>\n`,
      );
  };
}

/** The current time in seconds since the epoch. */
export function now(): number {
  return Math.floor(Date.now() / 1000);
}
