/**
 * Fault injection shared by the failure tests of apt.
 */
import type { Container } from "./docker.ts";

/**
 * Replaces apt-get with a stand-in whose updates succeed after running a shell
 * snippet, so that faults can be provoked without a network: one for the trial
 * of a change and one for the verification after writing it.
 */
export async function standInApt(
  container: Container,
  snippets: { readonly trial?: string; readonly verify?: string } = {},
): Promise<void> {
  const { trial = ":", verify = ":" } = snippets;

  await container.writeFile(
    "/usr/local/bin/apt-get",
    `#!/bin/sh
case "$*" in
  *List-Cleanup=0*)
    ${verify}
    exit 0
    ;;
  *update*)
    ${trial}
    exit 0
    ;;
esac
exec /usr/bin/apt-get "$@"
`,
  );
  await container.mustSh("chmod 755 /usr/local/bin/apt-get");
}

/** {@link standInApt} with a snippet for the verification only. */
export async function interceptVerification(
  container: Container,
  snippet: string,
): Promise<void> {
  await standInApt(container, { verify: snippet });
}
