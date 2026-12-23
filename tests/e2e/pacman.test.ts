/**
 * End-to-end seam for pacman: a real Arch Linux container and public mirrors.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { LIVE_MIRROR, literal, treeOf } from "../support/mirror.ts";
import {
  assertExit,
  chosenMirror,
  mirrorctl,
  snapshot,
} from "../support/mirrorctl.ts";

const releases = await runsFor("arch");

const MIRRORLIST = "/etc/pacman.d/mirrorlist";

/** The addresses that pacman asks, for one repository. */
async function servers(container: Container): Promise<string[]> {
  const output = await container.mustSh("pacman-conf --repo=core Server");

  return output.split("\n").filter((line) => line !== "");
}

void describe("pacman on a mirror", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    void test(
      `${run.label}: apply switches the mirror list and packages install from the mirror`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const applied = await mirrorctl(
            container,
            `apply --mirror ${LIVE_MIRROR} --yes`,
          );

          assertExit(applied, 0);
          const chosen = chosenMirror(applied);
          const archlinux = treeOf(chosen, "archlinux");

          assert.deepEqual(await servers(container), [
            `${archlinux}/core/os/x86_64`,
            "https://geo.mirror.pkgbuild.com/core/os/x86_64",
          ]);
          await container.mustSh("pacman -Sy");
          assert.match(
            await container.mustSh("pacman -Sp tree"),
            new RegExp(`^${literal(archlinux)}/extra/os/x86_64/tree-`, "m"),
          );
          await container.mustSh(
            "pacman -Su --noconfirm tree && tree --version",
          );
          const again = await mirrorctl(
            container,
            `apply --mirror ${chosen.id} --yes`,
          );

          assertExit(again, 0);
          assert.match(again.stdout, /No changes needed/);
        }),
    );

    void test(
      `${run.label}: switching back to the official sources uses the servers of the project`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          assertExit(
            await mirrorctl(container, `apply --mirror ${LIVE_MIRROR} --yes`),
            0,
          );

          const applied = await mirrorctl(
            container,
            "apply --mirror official --yes",
          );

          assertExit(applied, 0);
          assert.deepEqual(await servers(container), [
            "https://geo.mirror.pkgbuild.com/core/os/x86_64",
            "https://fastly.mirror.pkgbuild.com/core/os/x86_64",
          ]);
          await container.mustSh("pacman -Syu --noconfirm tree");
        }),
    );

    void test(
      `${run.label}: restore returns the mirror list to its original bytes`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, MIRRORLIST);

          assertExit(
            await mirrorctl(container, `apply --mirror ${LIVE_MIRROR} --yes`),
            0,
          );

          const restored = await mirrorctl(container, "restore --yes");

          assertExit(restored, 0);
          assert.equal(await snapshot(container, MIRRORLIST), original);
        }),
    );

    void test(
      `${run.label}: test measures the speed and age of mirrors`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(container, "test --country TW");

          assertExit(result, 0);
          assert.match(
            result.stdout,
            /^[a-z0-9-]+ +([A-Z]{2}|--) +\d+(\.\d)? [KM]B\/s +\d{4}-\d{2}-\d{2} \d{2}:\d{2} UTC +(✓ current|! behind \d+d|✗ behind \d+d)$/m,
          );
        }),
    );
  }
});
