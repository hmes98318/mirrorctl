/**
 * Fixture seam for permissions: what an ordinary user may run.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED_MIRROR } from "../support/mirror.ts";
import { assertExit } from "../support/mirrorctl.ts";

// Permissions are checked the same way everywhere.
const hosts = [
  ...(await runsFor("debian", ["debian-13"])),
  // The oldest Bash among the supported releases.
  ...(await runsFor("centos", ["centos-7"])),
];

/** Runs `mirrorctl.sh` as an ordinary user. */
function mirrorctlAsUser(container: Container, args: string) {
  return container.sh(
    `su nobody -s /bin/sh -c 'bash /mirrorctl/mirrorctl.sh ${args}'`,
  );
}

/** Command lines that need root, and what the refusal calls them. */
const needRoot = [
  { args: "apply --mirror official", subject: "apply" },
  { args: "apply --mirror official --dry-run", subject: "apply" },
  { args: "restore", subject: "restore" },
  { args: "restore --dry-run", subject: "restore" },
  { args: "backups", subject: "backups" },
];

/** Command lines that only read, which any user may run. */
const open = [
  "--help",
  "--version",
  "status",
  "status --root /roots/debian-13-deb822",
  "backups --root /roots/debian-13-deb822",
  `apply --mirror ${FIXED_MIRROR} --dry-run --root /roots/debian-13-deb822`,
];

/** Mistakes in a command line, which are told before the need for root. */
const mistaken = [
  { args: "apply", reason: "apply needs --mirror or --reset" },
  {
    args: "apply --mirror nowhere",
    reason: "Unknown mirror: nowhere (see the list command)",
  },
  {
    args: `apply --mirror ${FIXED_MIRROR} --root /roots/debian-13-deb822`,
    reason: "--root only inspects; use it with status or --dry-run",
  },
];

void describe("without root", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    for (const { args, subject } of needRoot) {
      void test(
        `${run.label}: "${args}" stops before it looks at the system`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            const result = await mirrorctlAsUser(container, args);

            assertExit(result, 4);
            assert.equal(result.stdout, "");
            assert.equal(
              result.stderr,
              `Error: ${subject} needs root; run it with sudo\n`,
            );
          }),
      );
    }

    for (const args of open) {
      void test(
        `${run.label}: "${args}" runs for an ordinary user`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            const result = await mirrorctlAsUser(container, args);

            assertExit(result, 0);
            assert.doesNotMatch(result.stderr, /needs root/);
          }),
      );
    }

    for (const { args, reason } of mistaken) {
      void test(
        `${run.label}: "${args}" is called a mistake before root is asked for`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            const result = await mirrorctlAsUser(container, args);

            assertExit(result, 2);
            assert.ok(
              result.stderr.endsWith(`\n\nError: ${reason}\n`),
              result.stderr,
            );
          }),
      );
    }

    void test(
      `${run.label}: unreadable backups of another root are not taken for none`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(
            "mkdir -p /tmp/other/var/backups/mirrorctl && " +
              "chmod 700 /tmp/other/var/backups/mirrorctl",
          );

          const result = await mirrorctlAsUser(
            container,
            "backups --root /tmp/other",
          );

          assertExit(result, 4);
          assert.match(
            result.stderr,
            /Reading the backups under \/tmp\/other\/var\/backups\/mirrorctl needs root/,
          );
          assert.doesNotMatch(result.stdout, /No backups/);
        }),
    );
  }
});
