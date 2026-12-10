/**
 * Runs the built script through its command line, which is the only seam the
 * tests use.
 */
import assert from "node:assert/strict";

import type { Mirror } from "../../scripts/lib/mirrors.ts";
import type { CommandResult } from "../../scripts/lib/process.ts";
import type { Container, ExecOptions } from "./docker.ts";
import { catalogMirror } from "./mirror.ts";

/** Runs `mirrorctl.sh` with the given arguments, written as shell words. */
export function mirrorctl(
  container: Container,
  args: string,
  options?: ExecOptions,
): Promise<CommandResult> {
  return container.sh(`bash /mirrorctl/mirrorctl.sh ${args}`, options);
}

/** Where the copy of mirrorctl for plain HTTP is written. */
export const PLAIN_SCRIPT = "/tmp/plain-mirrorctl.sh";

/**
 * Writes a copy of mirrorctl whose listed mirrors use plain HTTP, which a fake
 * mirror serves and which needs none of the CA certificates that some images
 * lack.
 */
export const WRITE_PLAIN_SCRIPT = `sed -e '/^mirror /s# https://# http://#' /mirrorctl/mirrorctl.sh >${PLAIN_SCRIPT}`;

/**
 * Returns the command that writes that copy and runs it with the given
 * arguments, written as shell words, after the given variable assignments.
 */
export function plainMirrorctl(args: string, environment = ""): string {
  return `${WRITE_PLAIN_SCRIPT} && ${environment}bash ${PLAIN_SCRIPT} ${args}`;
}

/**
 * Returns the mirror that `--mirror auto` chose, which its last trial names. The
 * tests that let mirrorctl choose accept any mirror, and then check the system
 * against the one that it chose.
 */
export function chosenMirror(result: CommandResult): Mirror {
  const trials = [
    ...result.stdout.matchAll(
      /^==> Testing the new configuration with ([a-z0-9-]+)$/gm,
    ),
  ];
  const id = trials.at(-1)?.[1];

  assert.ok(id !== undefined, `no mirror was chosen\n${result.stdout}`);

  return catalogMirror(id);
}

/** Asserts the exit status and shows the output when it differs. */
export function assertExit(result: CommandResult, expected: number): void {
  assert.equal(
    result.code,
    expected,
    `exit status ${String(result.code)}, expected ${String(expected)}\n--- stdout\n${result.stdout}--- stderr\n${result.stderr}`,
  );
}

/**
 * Returns a listing of every file below the given directories with its mode and
 * content hash, for asserting that nothing changed.
 */
export function snapshot(
  container: Container,
  ...directories: string[]
): Promise<string> {
  const paths = directories.join(" ");

  return container.mustSh(
    `find ${paths} -type f -exec sha256sum {} + | sort -k 2; ` +
      `find ${paths} -exec stat -c '%a %U %n' {} + | sort -k 3`,
  );
}

/**
 * Runs `mirrorctl.sh` on a terminal and types the given answers, one per
 * question. The transcript is in `stdout`.
 */
export function mirrorctlOnTerminal(
  container: Container,
  args: string,
  ...answers: string[]
): Promise<CommandResult> {
  const typed = answers.map((answer) => `'${answer}'`).join(" ");

  return container.sh(
    `printf '%s\\n' ${typed} | script -qec 'bash /mirrorctl/mirrorctl.sh ${args}' /dev/null`,
  );
}
