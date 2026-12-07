/**
 * Fixture seam for the backups of earlier changes: what they list, and what a
 * restore would do with them. `debian-13-backups` holds two applies of one file.
 * The first one, from the official source to `twds`, is the original state; the
 * second one, to `nchc`, is the latest, and the file on that root is what it
 * wrote.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";
import { plannedContent } from "../support/output.ts";

// The fixtures describe other systems, so any release with Bash can read them.
const hosts = [
  ...(await runsFor("debian", ["debian-13"])),
  // The oldest Bash among the supported releases.
  ...(await runsFor("centos", ["centos-7"])),
];

void describe("backups", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    void test(
      `${run.label}: lists every backup in order`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "backups --root /roots/debian-13-backups",
          );

          assertExit(result, 0);
          assert.equal(result.stderr, "");
          assert.match(
            result.stdout,
            /^ID +CREATED +SOURCE +FILES\n0001-20261130T080000Z +2026-11-30T08:00:00Z +twds +1\n0002-20261201T090000Z +2026-12-01T09:00:00Z +nchc +1\n$/,
          );
        }),
    );

    void test(
      `${run.label}: says so when a system has no backups`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "backups --root /roots/debian-13-deb822",
          );

          assertExit(result, 0);
          assert.equal(
            result.stdout,
            "No backups under /roots/debian-13-deb822/var/backups/mirrorctl.\n",
          );
        }),
    );
  }
});

/** The file that the backups of `debian-13-backups` are about. */
const SOURCES = "/etc/apt/sources.list.d/debian.sources";

/** What the file held in each state, written the way an apply writes it. */
const STATES = {
  official: `Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
`,
  twds: `# Managed by mirrorctl, mirror: twds
Types: deb
URIs: https://mirror.twds.com.tw/debian
Suites: trixie trixie-updates
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
`,
};

/** Restores that go back to a state, and the state that they reach. */
const reaching = [
  { args: "restore", reaches: STATES.twds },
  { args: "restore 0002", reaches: STATES.twds },
  { args: "restore 0001", reaches: STATES.official },
];

void describe("restoring", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    for (const { args, reaches } of reaching) {
      void test(
        `${run.label}: "${args}" would put the file in the state that it names`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            const result = await mirrorctl(
              container,
              `${args} --dry-run --root /roots/debian-13-backups`,
            );

            assertExit(result, 0);
            assert.equal(plannedContent(result.stdout, SOURCES), reaches);
            assert.doesNotMatch(result.stderr, /changed after/);
          }),
      );
    }
  }
});

/** Gives a test a copy of the root that it may change. */
const COPY = "cp -R /roots/debian-13-backups /tmp/root";

/** Restores that find nothing to restore from, and what leads there. */
const unmatched = [
  { name: "an id that no backup has", args: "restore 0009", setup: ":" },
  {
    name: "a system without backups",
    args: "restore",
    setup: "rm -r /tmp/root/var/backups",
  },
];

void describe(
  "restoring what is not there",
  { concurrency: concurrency() },
  () => {
    for (const run of hosts) {
      for (const { name, args, setup } of unmatched) {
        void test(
          `${run.label}: ${name} is an error that changes nothing`,
          { skip: run.skip },
          () =>
            withContainer(run, async (container) => {
              await container.mustSh(`${COPY} && ${setup}`);

              const result = await mirrorctl(
                container,
                `${args} --dry-run --root /tmp/root`,
              );

              assertExit(result, 1);
              assert.equal(result.stdout, "");
              assert.equal(
                result.stderr,
                "Error: No matching backup under /tmp/root/var/backups/mirrorctl\n",
              );
            }),
        );
      }

      void test(
        `${run.label}: a file that already has the saved state needs no change`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(COPY);
            await container.writeFile(`/tmp/root${SOURCES}`, STATES.twds);

            const result = await mirrorctl(
              container,
              "restore --dry-run --root /tmp/root",
            );

            assertExit(result, 0);
            assert.equal(
              result.stdout,
              "No changes needed: the files already match the backup.\n",
            );
          }),
      );

      void test(
        `${run.label}: a file edited since the apply is named before it is overwritten`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(
              `${COPY} && echo '# local note' >>/tmp/root${SOURCES}`,
            );

            const result = await mirrorctl(
              container,
              "restore --dry-run --root /tmp/root",
            );

            assertExit(result, 0);
            assert.equal(
              result.stderr,
              `Warning: ${SOURCES} changed after mirrorctl wrote it; restoring discards those changes\n`,
            );
            assert.equal(plannedContent(result.stdout, SOURCES), STATES.twds);
          }),
      );

      void test(
        `${run.label}: a backup of another release of the system is told apart`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(
              `${COPY} && sed -i 's/^system=debian 13/system=debian 12/' /tmp/root/var/backups/*/0002-*/meta`,
            );

            const result = await mirrorctl(
              container,
              "restore --dry-run --root /tmp/root",
            );

            assertExit(result, 0);
            assert.equal(
              result.stderr,
              "Warning: The backup was made on debian 12; this system is debian 13\n",
            );
          }),
      );
    }
  },
);
