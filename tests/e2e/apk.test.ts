/**
 * End-to-end seam for apk: real Alpine containers and public mirrors.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import {
  LIVE_MIRROR,
  catalogMirror,
  literal,
  treeOf,
} from "../support/mirror.ts";
import {
  assertExit,
  chosenMirror,
  mirrorctl,
  snapshot,
} from "../support/mirrorctl.ts";
import { KEYS, MAIN_MENU, REVIEW, runOnTerminal } from "../support/terminal.ts";

const releases = await runsFor("alpine");

/** Where the repositories of a mirror are, as the file writes them. */
function alpineOf(id: string): string {
  return `${treeOf(catalogMirror(id), "alpine")}/`;
}

// The menu is on a system in Hong Kong, which has one mirror of the list that
// carries Alpine.
const HONG_KONG = "xtom-hk";

/** The lines that apk acts on. */
async function repositories(container: Container): Promise<string[]> {
  const text = await container.readFile("/etc/apk/repositories");

  return text
    .split("\n")
    .filter((line) => line !== "" && !line.startsWith("#"));
}

void describe("apk on a mirror", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    void test(
      `${run.label}: apply switches the official repositories and packages install from the mirror`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const before = await repositories(container);

          const applied = await mirrorctl(
            container,
            `apply --mirror ${LIVE_MIRROR} --yes`,
          );

          assertExit(applied, 0);
          const chosen = chosenMirror(applied);
          const after = await repositories(container);

          assert.equal(after.length, before.length);
          assert.deepEqual(
            after.filter((line) => !line.startsWith(alpineOf(chosen.id))),
            [],
          );
          await container.mustSh("apk add tree && tree --version");
          const source = await container.mustSh("apk policy tree");

          assert.match(source, new RegExp(literal(alpineOf(chosen.id))));
          const again = await mirrorctl(
            container,
            `apply --mirror ${chosen.id} --yes`,
          );

          assertExit(again, 0);
          assert.match(again.stdout, /No changes needed/);
        }),
    );

    void test(
      `${run.label}: switching back to the official sources restores the vendor repositories`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await repositories(container);

          assertExit(
            await mirrorctl(container, `apply --mirror ${LIVE_MIRROR} --yes`),
            0,
          );

          const applied = await mirrorctl(
            container,
            "apply --mirror official --yes",
          );

          assertExit(applied, 0);
          assert.deepEqual(await repositories(container), original);
          await container.mustSh("apk add tree && tree --version");
        }),
    );

    void test(
      `${run.label}: restore returns the repository file to its original bytes`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, "/etc/apk/repositories");

          assertExit(
            await mirrorctl(container, `apply --mirror ${LIVE_MIRROR} --yes`),
            0,
          );

          const restored = await mirrorctl(container, "restore --yes");

          assertExit(restored, 0);
          assert.equal(
            await snapshot(container, "/etc/apk/repositories"),
            original,
          );
        }),
    );
  }
});

const interactive = await runsFor("alpine", ["alpine-3.23"]);

void describe("apk menu", { concurrency: concurrency() }, () => {
  for (const run of interactive) {
    void test(
      `${run.label}: the menu switches to the chosen mirror with the BusyBox tools`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          // The image has no command that provides a terminal to a test.
          await container.mustSh("apk add -q --no-cache util-linux-misc");

          // The only mirror of Hong Kong that carries Alpine comes first.
          const session = await runOnTerminal(
            container,
            "TZ=Asia/Hong_Kong bash /mirrorctl/mirrorctl.sh",
            [
              { see: MAIN_MENU, type: "2" },
              {
                see: new RegExp(`› Choose a mirror[\\s\\S]*id ${HONG_KONG}`),
                type: KEYS.enter,
              },
              { see: REVIEW, type: KEYS.enter },
              { see: /✓ Switched to[\s\S]*Enter quit/, type: KEYS.enter },
            ],
          );

          assert.equal(session.code, 0, session.screen);
          assert.deepEqual(
            (await repositories(container)).filter(
              (line) => !line.startsWith(alpineOf(HONG_KONG)),
            ),
            [],
          );
        }),
    );
  }
});

const measured = await runsFor("alpine", ["alpine-3.24"]);

void describe("apk mirror speed", { concurrency: concurrency() }, () => {
  for (const run of measured) {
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
