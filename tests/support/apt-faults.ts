/**
 * Fault injection shared by the failure tests of apt.
 */
import type { Container } from "./docker.ts";

/**
 * Replaces apt-get with a stand-in whose trial update succeeds and whose
 * verification update runs a shell snippet, so that faults after writing can be
 * provoked without a network.
 */
export async function interceptVerification(
  container: Container,
  snippet: string,
): Promise<void> {
  await container.writeFile(
    "/usr/local/bin/apt-get",
    `#!/bin/sh
case "$*" in
  *List-Cleanup=0*)
    ${snippet}
    ;;
  *update*) exit 0 ;;
esac
exec /usr/bin/apt-get "$@"
`,
  );
  await container.mustSh("chmod 755 /usr/local/bin/apt-get");
}
