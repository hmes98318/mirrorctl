/**
 * End-to-end seam for zypper: real openSUSE containers and public mirrors.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import type { Mirror } from "../../scripts/lib/mirrors.ts";
import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { LIVE_MIRROR, treeOf } from "../support/mirror.ts";
import {
  assertExit,
  chosenMirror,
  mirrorctl,
  snapshot,
} from "../support/mirrorctl.ts";

const releases = await runsFor("opensuse");

const REPOS = "/etc/zypp/repos.d";

/** The OpenH264 repository is served by Cisco and never moves to a mirror. */
const CISCO = "repo-openh264";

/**
 * Where the repositories of the distribution are on a mirror. Mirrors differ in
 * which releases and platforms they carry, which the choice of mirrorctl
 * accounts for.
 */
function repositoriesOf(mirror: Mirror): string {
  return `${treeOf(mirror, "opensuse")}/`;
}

/** The addresses of the enabled repositories as zypper sees them, by alias. */
async function enabledRepositories(
  container: Container,
): Promise<Map<string, string>> {
  const output = await container.mustSh("zypper --non-interactive -x repos");
  const repositories = new Map<string, string>();

  for (const match of output.matchAll(
    /<repo ([^>]*)>\s*<url>([^<]*)<\/url>/g,
  )) {
    const attributes = match[1] ?? "";
    const alias = /alias="([^"]*)"/.exec(attributes)?.[1];

    if (alias !== undefined && attributes.includes('enabled="1"')) {
      repositories.set(alias, match[2] ?? "");
    }
  }

  assert.notEqual(repositories.size, 0, output);

  return repositories;
}

/** Installs a package, which proves that the repositories are usable. */
async function installPackage(container: Container): Promise<void> {
  await container.mustSh(
    "zypper --non-interactive install tree && tree --version",
  );
}

void describe("zypper on a mirror", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    void test(
      `${run.label}: apply switches the official repositories and packages install from the mirror`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const before = await enabledRepositories(container);

          const applied = await mirrorctl(
            container,
            `apply --mirror ${LIVE_MIRROR} --yes`,
          );

          assertExit(applied, 0);
          const chosen = chosenMirror(applied);
          const after = await enabledRepositories(container);

          assert.deepEqual(
            [...after.keys()]
              .map((alias) => alias.replace(/^mirrorctl-/, ""))
              .sort(),
            [...before.keys()].sort(),
          );
          // The repository of Cisco is not a mirror of the distribution.
          assert.deepEqual(
            [...after].filter(([alias]) => alias.endsWith(CISCO)),
            [...before].filter(([alias]) => alias.endsWith(CISCO)),
          );
          assert.deepEqual(
            [...after]
              .filter(
                ([alias, url]) =>
                  !alias.endsWith(CISCO) &&
                  !url.startsWith(repositoriesOf(chosen)),
              )
              .map(([alias]) => alias),
            [],
          );
          await installPackage(container);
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
          const original = await enabledRepositories(container);

          assertExit(
            await mirrorctl(container, `apply --mirror ${LIVE_MIRROR} --yes`),
            0,
          );

          const applied = await mirrorctl(
            container,
            "apply --mirror official --yes",
          );

          assertExit(applied, 0);
          assert.deepEqual(await enabledRepositories(container), original);
          await installPackage(container);
        }),
    );

    void test(
      `${run.label}: restore returns the repository files to their original bytes`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, REPOS);

          assertExit(
            await mirrorctl(container, `apply --mirror ${LIVE_MIRROR} --yes`),
            0,
          );

          const restored = await mirrorctl(container, "restore --yes");

          assertExit(restored, 0);
          assert.equal(await snapshot(container, REPOS), original);
        }),
    );
  }
});

// Only Leap 16 and later have the repository service.
const serviced = releases.filter((run) =>
  run.id.startsWith("opensuse-leap-16"),
);

void describe(
  "zypper repository service",
  { concurrency: concurrency() },
  () => {
    for (const run of serviced) {
      void test(
        `${run.label}: the switch survives a refresh and a reinstall of the service`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            const first = await mirrorctl(
              container,
              `apply --mirror ${LIVE_MIRROR} --yes`,
            );

            assertExit(first, 0);
            const switched = await enabledRepositories(container);

            await container.mustSh(
              "zypper --non-interactive refresh-services --force && " +
                "zypper --non-interactive install --force openSUSE-repos-Leap",
            );

            assert.deepEqual(await enabledRepositories(container), switched);
            const again = await mirrorctl(
              container,
              `apply --mirror ${chosenMirror(first).id} --yes`,
            );

            assertExit(again, 0);
            assert.match(again.stdout, /No changes needed/);
          }),
      );
    }
  },
);

const measured = await runsFor("opensuse", ["opensuse-leap-16.0"]);

void describe("zypper mirror speed", { concurrency: concurrency() }, () => {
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
