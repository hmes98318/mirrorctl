/**
 * Fixture seam for detection: systems that mirrorctl refuses to change, and what
 * it says about the ones that it changes.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { fakeCurl } from "../support/curl.ts";
import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";

const debianHost = await runsFor("debian", ["debian-13"]);
// The oldest Bash among the supported releases, on a release that has ended.
const centosHost = await runsFor("centos", ["centos-7"]);
// The fixtures describe other systems, so any release with Bash can read them.
const hosts = [...debianHost, ...centosHost];

const unsupported = [
  { root: "rhel-9", reason: /Red Hat Enterprise Linux.*subscription/ },
  { root: "kali", reason: /Unsupported system: Kali GNU\/Linux Rolling/ },
  { root: "debian-forky", reason: /Unsupported Debian release: .*forky/ },
];

void describe("unsupported systems", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    for (const { root, reason } of unsupported) {
      void test(`${run.label}: ${root} is refused`, { skip: run.skip }, () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `status --root /roots/${root}`,
          );

          assertExit(result, 3);
          assert.match(result.stderr, reason);
        }),
      );
    }
  }
});

// A root of each other package manager.
const otherFamilies = [
  "rocky-9",
  "fedora-45",
  "arch",
  "alpine-3.24",
  "opensuse-leap-16.0",
];

void describe("options of one family", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    for (const root of otherFamilies) {
      void test(
        `${run.label}: ${root} refuses --security`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            const result = await mirrorctl(
              container,
              `apply --mirror official --security official --dry-run --root /roots/${root}`,
            );

            assertExit(result, 2);
            assert.match(result.stderr, /only to Debian and Ubuntu$/m);
          }),
      );
    }
  }
});

/** A root of a release that gets no more regular security updates. */
const ended = [
  { name: "CentOS Linux 7", setup: ":", root: "/roots/centos-7" },
  { name: "openSUSE Leap 15.6", setup: ":", root: "/roots/opensuse-leap-15.6" },
  {
    // Fedora tells its end date, which the fixture still has ahead of it.
    name: "a Fedora release past its support end date",
    setup:
      "cp -r /roots/fedora-45 /tmp/root && " +
      "sed -i 's/^SUPPORT_END=.*/SUPPORT_END=2025-01-01/' /tmp/root/etc/os-release",
    root: "/tmp/root",
  },
];

const endOfLife =
  /^Warning: .+ has reached its end of life and no longer gets regular security updates$/m;

const warningCommands = [
  "status",
  "apply --mirror official --dry-run",
  "list --country TW",
];

void describe(
  "releases past their end of life",
  { concurrency: concurrency() },
  () => {
    for (const run of hosts) {
      for (const { name, setup, root } of ended) {
        for (const command of warningCommands) {
          void test(
            `${run.label}: ${command} warns about ${name} and goes on`,
            { skip: run.skip },
            () =>
              withContainer(run, async (container) => {
                await fakeCurl(container, {});
                await container.mustSh(setup);

                const result = await mirrorctl(
                  container,
                  `${command} --root ${root}`,
                );

                assertExit(result, 0);
                assert.match(result.stderr, endOfLife);
              }),
          );
        }
      }

      for (const command of warningCommands) {
        void test(
          `${run.label}: ${command} says nothing about a supported release`,
          { skip: run.skip },
          () =>
            withContainer(run, async (container) => {
              await fakeCurl(container, {});

              const result = await mirrorctl(
                container,
                `${command} --root /roots/debian-13-deb822`,
              );

              assertExit(result, 0);
              assert.doesNotMatch(result.stderr, /end of life/);
            }),
        );
      }
    }

    // Measuring speeds works on the running system only.
    for (const run of centosHost) {
      void test(
        `${run.label}: test warns about the release of the system and goes on`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await fakeCurl(container, {});

            const result = await mirrorctl(container, "test --country TW");

            assertExit(result, 0);
            assert.match(result.stderr, endOfLife);
          }),
      );
    }

    for (const run of debianHost) {
      void test(
        `${run.label}: test says nothing about the supported release of the system`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await fakeCurl(container, {});

            const result = await mirrorctl(container, "test --country TW");

            assertExit(result, 0);
            assert.doesNotMatch(result.stderr, /end of life/);
          }),
      );
    }
  },
);
