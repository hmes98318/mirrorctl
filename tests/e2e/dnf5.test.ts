/**
 * End-to-end seam for dnf5: real Fedora containers and public mirrors.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import type { CommandResult } from "../../scripts/lib/process.ts";
import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import type { TestRun } from "../support/matrix.ts";
import { LIVE_MIRROR, OTHER_MIRROR, treeOf } from "../support/mirror.ts";
import {
  assertExit,
  chosenMirror,
  mirrorctl,
  snapshot,
} from "../support/mirrorctl.ts";

const releases = await runsFor("fedora");

const OVERRIDES = "/etc/dnf/repos.override.d";

/** The OpenH264 repository is served by Cisco and never moves to a mirror. */
const CISCO = "fedora-cisco-openh264";

/**
 * A release that has ended. The other mirror no longer carries it, so the choice
 * of mirrorctl cannot be left to find a mirror that does: the release is switched
 * to that mirror, which exercises the archive.
 */
const ENDED_RELEASE = "fedora-42";
const ARCHIVE = "https://archives.fedoraproject.org/pub/archive/fedora/linux/";

/** What a release gives `--mirror`. */
function mirrorFor(run: TestRun): string {
  return run.id === ENDED_RELEASE ? OTHER_MIRROR : LIVE_MIRROR;
}

/**
 * The mirror that applying `mirrorFor(run)` switched a release to, and what its
 * repositories begin with then.
 */
function switchedTo(
  run: TestRun,
  applied: CommandResult,
): { id: string; prefix: string } {
  if (run.id === ENDED_RELEASE) {
    return { id: OTHER_MIRROR, prefix: ARCHIVE };
  }

  const chosen = chosenMirror(applied);

  return { id: chosen.id, prefix: `${treeOf(chosen, "fedora")}/` };
}

/** Effective source settings of one repository. */
interface Sources {
  readonly baseurl: string;
  readonly metalink: string;
}

/** The sources of the enabled repositories as dnf5 resolves them, by id. */
async function enabledSources(
  container: Container,
): Promise<Map<string, Sources>> {
  const output = await container.mustSh(
    "ids=$(dnf5 -q repo list --enabled | tail -n +2 | cut -d ' ' -f 1 | paste -sd ,); " +
      'dnf5 --dump-repo-config="$ids"',
  );
  const sources = new Map<string, Sources>();

  for (const block of output.split(/^(?==+ ")/m)) {
    const id = /^=+ "([^"]+)"/.exec(block)?.[1];

    if (id === undefined) {
      continue;
    }

    const value = (key: string) =>
      new RegExp(`^${key} = (.*)$`, "m").exec(block)?.[1] ?? "";

    sources.set(id, {
      baseurl: value("baseurl"),
      metalink: value("metalink"),
    });
  }

  return sources;
}

void describe("dnf5 on a mirror", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    void test(
      `${run.label}: apply switches the official repositories and packages install from the new source`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const before = await enabledSources(container);

          const applied = await mirrorctl(
            container,
            `apply --mirror ${mirrorFor(run)} --yes`,
          );

          assertExit(applied, 0);
          const switched = switchedTo(run, applied);
          const after = await enabledSources(container);

          assert.deepEqual([...after.keys()].sort(), [...before.keys()].sort());
          // The repository of Cisco is not a mirror of the distribution.
          assert.deepEqual(after.get(CISCO), before.get(CISCO));
          assert.deepEqual(
            [...after]
              .filter(
                ([id, sources]) =>
                  id !== CISCO &&
                  (sources.metalink !== "" ||
                    !sources.baseurl.startsWith(switched.prefix)),
              )
              .map(([id]) => id),
            [],
          );
          await container.mustSh(
            `dnf5 -y --disablerepo=${CISCO} install tree && tree --version`,
          );
          const again = await mirrorctl(
            container,
            `apply --mirror ${switched.id} --yes`,
          );

          assertExit(again, 0);
          assert.match(again.stdout, /No changes needed/);
        }),
    );

    void test(
      `${run.label}: switching back to the official sources removes every override`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await enabledSources(container);

          assertExit(
            await mirrorctl(
              container,
              `apply --mirror ${mirrorFor(run)} --yes`,
            ),
            0,
          );

          const applied = await mirrorctl(
            container,
            "apply --mirror official --yes",
          );

          assertExit(applied, 0);
          assert.deepEqual(await enabledSources(container), original);
          assert.equal(await container.mustSh(`find ${OVERRIDES} -type f`), "");
          await container.mustSh(
            `dnf5 -y --disablerepo=${CISCO} install tree && tree --version`,
          );
        }),
    );

    void test(
      `${run.label}: restore leaves the configuration with its original bytes`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const directories = ["/etc/yum.repos.d", "/usr/share/dnf5/repos.d"];

          await container.mustSh(
            `mkdir -p ${directories.join(" ")} ${OVERRIDES}`,
          );
          const original = await snapshot(container, ...directories, OVERRIDES);

          assertExit(
            await mirrorctl(
              container,
              `apply --mirror ${mirrorFor(run)} --yes`,
            ),
            0,
          );

          const restored = await mirrorctl(container, "restore --yes");

          assertExit(restored, 0);
          assert.equal(
            await snapshot(container, ...directories, OVERRIDES),
            original,
          );
        }),
    );
  }
});
