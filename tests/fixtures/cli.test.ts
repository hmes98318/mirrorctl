/**
 * Fixture seam for the command line: the help, and the command lines that cannot
 * be run.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED_MIRROR } from "../support/mirror.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";

// The command line is read the same way everywhere.
const hosts = [
  ...(await runsFor("debian", ["debian-13"])),
  // The oldest Bash among the supported releases.
  ...(await runsFor("centos", ["centos-7"])),
];

/** Command lines that cannot be run, and the reason that closes the output. */
const refused = [
  // No command, and no terminal to open the menu on.
  {
    args: "",
    reason:
      "The menu needs a terminal that can move the cursor; give a command instead.",
  },
  { args: "--bogus", reason: "Unknown argument: --bogus" },
  { args: "apply status", reason: "Unexpected argument: status" },
  { args: "apply --mirror", reason: "--mirror needs a value" },
  {
    args: "list --country Taiwan",
    reason: "--country takes a two-letter code, such as TW",
  },
  {
    args: `--mirror ${FIXED_MIRROR} --yes`,
    reason:
      "Name a command, such as apply; the menu opens only without any argument",
  },
  {
    args: "apply --dry-run",
    reason: "apply needs --mirror or --reset",
  },
  // Told only after the system has been looked at.
  {
    args: "apply --mirror nowhere --dry-run --root /roots/debian-13-deb822",
    reason: "Unknown mirror: nowhere (see the list command)",
  },
  {
    args: "apply --mirror auto --dry-run --root /roots/debian-13-deb822",
    reason:
      "--mirror auto measures from the running system; --root does not apply",
  },
  {
    args: `apply --mirror ${FIXED_MIRROR} --security official --dry-run --root /roots/rocky-9`,
    reason: "--security applies only to Debian and Ubuntu",
  },
  {
    args: `apply --mirror ${FIXED_MIRROR} --root /roots/debian-13-deb822`,
    reason: "--root only inspects; use it with status or --dry-run",
  },
  {
    args: "--yes",
    reason:
      "Name a command, such as apply; the menu opens only without any argument",
  },
  {
    args: "--country TW",
    reason:
      "Name a command, such as apply; the menu opens only without any argument",
  },
  {
    args: "apply --mirror ftp://mirror.example",
    reason: "Not an acceptable mirror URL: ftp://mirror.example",
  },
  {
    args: "apply --mirror 'http://mirror.example/a b'",
    reason: "Not an acceptable mirror URL: http://mirror.example/a b",
  },
  {
    args: `apply --mirror ${FIXED_MIRROR} --security sec.example`,
    reason: "Not an acceptable mirror URL: sec.example",
  },
  {
    args: "restore --root /roots/debian-13-backups",
    reason: "--root only inspects; use it with status or --dry-run",
  },
  {
    args: "test --root /roots/debian-13-deb822",
    reason: "test measures from the running system; --root does not apply",
  },
  {
    args: "status --root /nowhere",
    reason: "Not a directory: /nowhere",
  },
];

/** Command lines that ask for the help. */
const asked = ["-h", "--help", "apply --help"];

void describe("help", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    for (const args of asked) {
      void test(
        `${run.label}: "${args}" prints the help`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            const result = await mirrorctl(container, args);

            assertExit(result, 0);
            assert.equal(result.stderr, "");
            assert.match(result.stdout, /^Usage: mirrorctl\.sh/m);
            assert.match(result.stdout, /^ {2}-h, --help +Show this help$/m);
            assert.match(result.stdout, /restore \[<id>\]/);
            assert.match(result.stdout, /^The menu, apply, .* need root/m);
            assert.match(
              result.stdout,
              /^ {2}sudo bash mirrorctl\.sh apply --mirror auto$/m,
            );
            assert.match(
              result.stdout,
              /^ {2}bash mirrorctl\.sh test --country TW$/m,
            );
            assert.match(
              result.stdout,
              /^ {2}sudo bash mirrorctl\.sh restore$/m,
            );
          }),
      );
    }

    void test(
      `${run.label}: an error that the command line did not cause comes without help`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "status --root /roots/rhel-9",
          );

          assertExit(result, 3);
          assert.doesNotMatch(result.stderr, /Usage:/);
        }),
    );
  }
});

void describe(
  "command lines that cannot be run",
  { concurrency: concurrency() },
  () => {
    for (const run of hosts) {
      for (const { args, reason } of refused) {
        void test(
          `${run.label}: "${args}" shows the help and then the reason`,
          { skip: run.skip },
          () =>
            withContainer(run, async (container) => {
              const result = await mirrorctl(container, args);

              assertExit(result, 2);
              assert.equal(result.stdout, "");
              assert.match(result.stderr, /^Usage: mirrorctl\.sh/m);
              assert.ok(
                result.stderr.endsWith(`\n\nError: ${reason}\n`),
                result.stderr,
              );
            }),
        );
      }
    }
  },
);
