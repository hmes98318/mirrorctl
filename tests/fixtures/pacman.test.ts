/**
 * Fixture seam for pacman: classification and rendering of the mirror list of
 * sample system roots, inspected offline with `--root`.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED, FIXED_MIRROR, literal, treeOf } from "../support/mirror.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";
import { plannedContent, plannedFiles } from "../support/output.ts";

const hosts = await runsFor("arch");

const MIRRORLIST = "/etc/pacman.d/mirrorlist";

const FALLBACK = "Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch";

void describe("pacman mirror list", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    void test(
      `${run.label}: status lists the servers of the mirror list`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "status --root /roots/arch-custom",
          );

          assertExit(result, 0);
          assert.equal(
            result.stdout,
            `System: Arch Linux, x86_64
Package manager: pacman
Servers: 2 official, 1 kept

/etc/pacman.d/mirrorlist
  ● mirrorlist  Not in the mirror list  http://mirror.corp.example/archlinux/$repo/os/$arch
  - cache       kept                    http://cache.corp.example:9129/repo/archlinux/$repo/os/$arch
  ● mirrorlist  Official source         https://geo.mirror.pkgbuild.com/$repo/os/$arch
`,
          );
        }),
    );

    void test(
      `${run.label}: the mirror list is rebuilt with an official fallback`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/arch-custom --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [MIRRORLIST]);
          assert.equal(
            plannedContent(result.stdout, MIRRORLIST),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
CacheServer = http://cache.corp.example:9129/repo/archlinux/$repo/os/$arch
Server = ${treeOf(FIXED, "archlinux")}/$repo/os/$arch
${FALLBACK}
`,
          );
        }),
    );

    void test(
      `${run.label}: the official source replaces servers of others`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/arch-custom --mirror official --dry-run",
          );

          assertExit(result, 0);
          assert.equal(
            plannedContent(result.stdout, MIRRORLIST),
            `# Managed by mirrorctl, source: official
CacheServer = http://cache.corp.example:9129/repo/archlinux/$repo/os/$arch
${FALLBACK}
Server = https://fastly.mirror.pkgbuild.com/$repo/os/$arch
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
            "apply --root /roots/arch --mirror official --dry-run",
          );

          assertExit(result, 0);
          assert.match(result.stdout, /No changes needed/);
        }),
    );

    void test(
      `${run.label}: a list without an active server can be switched`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/arch-pristine --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.match(
            plannedContent(result.stdout, MIRRORLIST),
            new RegExp(
              `^Server = ${literal(treeOf(FIXED, "archlinux"))}/`,
              "m",
            ),
          );
        }),
    );
  }
});
