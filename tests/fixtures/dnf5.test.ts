/**
 * Fixture seam for dnf5: classification and the override file of sample system
 * roots, inspected offline with `--root`.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED_MIRROR } from "../support/mirror.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";
import { plannedContent, plannedFiles } from "../support/output.ts";

const hosts = await runsFor("fedora", ["fedora-45"]);

const OVERRIDE = "/etc/dnf/repos.override.d/99-mirrorctl.repo";

const METALINK = "metalink=https://mirrors.fedoraproject.org/metalink?repo=";

void describe("dnf5 override file", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    void test(
      `${run.label}: status shows the effective sources of every repository`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "status --root /roots/fedora-45-custom",
          );

          assertExit(result, 0);
          assert.match(result.stdout, /^Package manager: dnf5$/m);
          const lines = result.stdout.split("\n");

          // The rows that the report must have, which are left once found.
          assert.deepEqual(
            [
              /^ {2}- fedora +kept +https:\/\/mirror\.example\.internal\/fedora\/releases\/\$releasever\/Everything\/\$basearch\/os\/$/,
              /^ {2}● fedora-source +Official mirror list +https:\/\/mirrors\.fedoraproject\.org\/metalink\?repo=fedora-source-\$releasever&arch=\$basearch +metalink$/,
              /^ {2}○ updates-testing +disabled +https:\/\/mirrors\.fedoraproject\.org\/metalink\?repo=updates-testing-f\$releasever&arch=\$basearch +metalink$/,
              /^ {2}- fedora-cisco-openh264 +kept +https:\/\/mirrors\.fedoraproject\.org\/metalink\?repo=fedora-cisco-openh264-\$releasever&arch=\$basearch +metalink$/,
            ].filter((row) => !lines.some((line) => row.test(line))),
            [],
            result.stdout,
          );
        }),
    );

    void test(
      `${run.label}: a mirror is chosen in the override file only`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/fedora-45 --mirror nchc --dry-run",
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [OVERRIDE]);
          assert.equal(
            plannedContent(result.stdout, OVERRIDE),
            `# Managed by mirrorctl, mirror: nchc
[fedora]
metalink=
baseurl=https://free.nchc.org.tw/fedora/linux/releases/$releasever/Everything/$basearch/os/

[updates]
metalink=
baseurl=https://free.nchc.org.tw/fedora/linux/updates/$releasever/Everything/$basearch/

[updates-testing]
metalink=
baseurl=https://free.nchc.org.tw/fedora/linux/updates/testing/$releasever/Everything/$basearch/
`,
          );
        }),
    );

    void test(
      `${run.label}: the official source of a fresh system changes nothing`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/fedora-45 --mirror official --dry-run",
          );

          assertExit(result, 0);
          assert.match(result.stdout, /No changes needed/);
        }),
    );

    void test(
      `${run.label}: switching back removes the override file`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/fedora-45-switched --mirror official --dry-run",
          );

          assertExit(result, 0);
          assert.match(
            result.stdout,
            /^--- \/etc\/dnf\/repos\.override\.d\/99-mirrorctl\.repo \(remove\)$/m,
          );
        }),
    );

    void test(
      `${run.label}: the official source overrides altered definitions`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/fedora-45-custom --mirror official --dry-run " +
              "--replace-url https://mirror.example.internal/fedora",
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [OVERRIDE]);
          assert.equal(
            plannedContent(result.stdout, OVERRIDE),
            `# Managed by mirrorctl, source: official
[fedora]
${METALINK}fedora-$releasever&arch=$basearch
baseurl=
gpgcheck=1
`,
          );
          assert.match(result.stderr, /\[fedora\].*gpgcheck/);
        }),
    );

    void test(
      `${run.label}: a definition pointed at an unrecognized address gets no override`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/fedora-45-custom --mirror nchc --dry-run",
          );

          assertExit(result, 0);
          assert.doesNotMatch(
            plannedContent(result.stdout, OVERRIDE),
            /^\[fedora\]$/m,
          );
          assert.match(
            result.stderr,
            /^Warning: kept \[fedora\] .*--replace-url 'https:\/\/mirror\.example\.internal\/fedora\/releases\/\$releasever\/Everything\/\$basearch\/os\/'/m,
          );
        }),
    );

    void test(
      `${run.label}: an enabled source repository follows the mirror`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/fedora-45-custom --mirror nchc --dry-run",
          );

          assertExit(result, 0);
          assert.match(
            plannedContent(result.stdout, OVERRIDE),
            /^\[fedora-source\]\nmetalink=\nbaseurl=https:\/\/free\.nchc\.org\.tw\/fedora\/linux\/releases\/\$releasever\/Everything\/source\/tree\/$/m,
          );
        }),
    );

    void test(
      `${run.label}: --reset restores the default repositories in the override`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/fedora-45-custom --reset --dry-run",
          );

          assertExit(result, 0);
          assert.match(
            plannedContent(result.stdout, OVERRIDE),
            /^\[fedora-source\]\nenabled=0$/m,
          );
        }),
    );

    void test(
      `${run.label}: another override of an official source stops the switch`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/fedora-45-conflict --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 4);
          assert.match(
            result.stderr,
            /\/etc\/dnf\/repos\.override\.d\/50-local\.repo.*\[updates\]/,
          );
        }),
    );

    void test(
      `${run.label}: an override that would undo the one of mirrorctl stops the switch`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          // It sorts after 99-mirrorctl, so dnf5 would let it win.
          await container.mustSh(
            "cp -r /roots/fedora-45 /tmp/root && " +
              "mkdir -p /tmp/root/etc/dnf/repos.override.d && " +
              "printf '[updates]\\ngpgcheck=0\\n' >/tmp/root/etc/dnf/repos.override.d/zz-local.repo",
          );

          const result = await mirrorctl(
            container,
            `apply --root /tmp/root --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 4);
          assert.match(
            result.stderr,
            /zz-local\.repo overrides gpgcheck of \[updates\] after \S*99-mirrorctl\.repo/,
          );
        }),
    );
  }
});
