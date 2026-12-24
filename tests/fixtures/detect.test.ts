/**
 * Fixture seam for detection: systems that mirrorctl refuses to change, and what
 * it says about the ones whose release has ended.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { fakeCurl } from "../support/curl.ts";
import { withContainer } from "../support/docker.ts";
import { concurrency, oldestBash } from "../support/matrix.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";

const hosts = await oldestBash();

const unsupported = [
  {
    name: "rhel-9",
    setup: ":",
    root: "/roots/rhel-9",
    reason: /Red Hat Enterprise Linux.*subscription/,
  },
  {
    name: "kali",
    setup: ":",
    root: "/roots/kali",
    reason: /Unsupported system: Kali GNU\/Linux Rolling/,
  },
  {
    name: "debian-forky",
    setup: ":",
    root: "/roots/debian-forky",
    reason: /Unsupported Debian release: .*forky/,
  },
  {
    name: "a directory without os-release",
    setup: "mkdir /tmp/empty",
    root: "/tmp/empty",
    reason: /Cannot find os-release under \/tmp\/empty/,
  },
];

void describe("unsupported systems", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    for (const { name, setup, root, reason } of unsupported) {
      void test(`${run.label}: ${name} is refused`, { skip: run.skip }, () =>
        withContainer(run, async (container) => {
          await container.mustSh(setup);

          const result = await mirrorctl(container, `status --root ${root}`);

          assertExit(result, 3);
          assert.match(result.stderr, reason);
        }),
      );
    }
  }
});

const endOfLife =
  /^Warning: .+ has reached its end of life and no longer gets regular security updates$/m;

/**
 * Command lines on a system whose release gets no more regular security updates:
 * one for each way that the end of a release is known, and one for each other
 * command that tells it.
 */
const ended = [
  {
    name: "status of CentOS Linux 7",
    setup: ":",
    args: "status --root /roots/centos-7",
  },
  {
    name: "status of openSUSE Leap 15.6",
    setup: ":",
    args: "status --root /roots/opensuse-leap-15.6",
  },
  {
    // Fedora tells its end date, which the fixture still has ahead of it.
    name: "status of a Fedora release past its support end date",
    setup:
      "cp -r /roots/fedora-45 /tmp/root && " +
      "sed -i 's/^SUPPORT_END=.*/SUPPORT_END=2025-01-01/' /tmp/root/etc/os-release",
    args: "status --root /tmp/root",
  },
  {
    name: "apply",
    setup: ":",
    args: "apply --mirror official --dry-run --root /roots/centos-7",
  },
  {
    name: "list",
    setup: ":",
    args: "list --country TW --root /roots/centos-7",
  },
  // Measuring speeds works on the running system only, which is CentOS 7.
  { name: "test", setup: ":", args: "test --country TW" },
];

void describe(
  "releases past their end of life",
  { concurrency: concurrency() },
  () => {
    for (const run of hosts) {
      for (const { name, setup, args } of ended) {
        void test(
          `${run.label}: ${name} warns and goes on`,
          { skip: run.skip },
          () =>
            withContainer(run, async (container) => {
              await fakeCurl(container, {});
              await container.mustSh(setup);

              const result = await mirrorctl(container, args);

              assertExit(result, 0);
              assert.match(result.stderr, endOfLife);
            }),
        );
      }

      void test(
        `${run.label}: a supported release comes without the warning`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            const result = await mirrorctl(
              container,
              "status --root /roots/debian-13-deb822",
            );

            assertExit(result, 0);
            assert.doesNotMatch(result.stderr, /end of life/);
          }),
      );
    }
  },
);
