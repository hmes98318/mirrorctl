/**
 * End-to-end seam for dnf and yum, and the speed test of every dnf family: real
 * containers and public mirrors.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import type { TestRun } from "../support/matrix.ts";
import { FIXED, LIVE_MIRROR, hostOf } from "../support/mirror.ts";
import {
  assertExit,
  chosenMirror,
  mirrorctl,
  snapshot,
} from "../support/mirrorctl.ts";
import { repoSettings } from "../support/repo-files.ts";
import type { RepoSettings } from "../support/repo-files.ts";

const releases = [
  ...(await runsFor("rocky")),
  ...(await runsFor("almalinux")),
  ...(await runsFor("centos")),
];

/** Releases whose official source is an archive. */
const ARCHIVED = new Set(["centos-7", "centos-8", "centos-stream-8"]);

/** The package manager command of a release. */
function packageManager(run: TestRun): string {
  return run.id === "centos-7" ? "yum" : "dnf";
}

/** The ids and addresses of the enabled repositories, as dnf or yum see them. */
async function enabledRepositories(
  container: Container,
  command: string,
): Promise<{ ids: string[]; addresses: string[] }> {
  const output = await container.mustSh(`${command} -v repolist enabled`);
  const values = (key: string) =>
    [...output.matchAll(new RegExp(`^${key}\\s*:\\s*(\\S+)`, "gm"))].map(
      (match) => match[1] ?? "",
    );

  return {
    // yum appends the release and the architecture to an id.
    ids: values("Repo-id").map((id) => id.replace(/\/.*$/, "")),
    addresses: values("Repo-baseurl"),
  };
}

void describe("dnf on a mirror", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    const command = packageManager(run);

    void test(
      `${run.label}: apply switches the official repositories and packages install from the mirror`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          // The vendor list of an archived release no longer answers.
          const ids = [...(await repoSettings(container))]
            .filter(([, settings]) => settings.includes("enabled=1"))
            .map(([section]) => section.replace(/^.*\[(.*)\]$/, "$1"))
            .sort();

          const applied = await mirrorctl(
            container,
            `apply --mirror ${LIVE_MIRROR} --yes`,
          );

          assertExit(applied, 0);
          const chosen = chosenMirror(applied);
          const after = await enabledRepositories(container, command);

          assert.deepEqual(after.ids.sort(), ids);
          assert.equal(after.addresses.length, ids.length);
          assert.deepEqual(
            after.addresses.filter(
              (address) => !address.startsWith(`${chosen.url}/`),
            ),
            [],
          );
          await container.mustSh(
            `${command} -y install tree && tree --version`,
          );
          const again = await mirrorctl(
            container,
            `apply --mirror ${chosen.id} --yes`,
          );

          assertExit(again, 0);
          assert.match(again.stdout, /No changes needed/);
        }),
    );
  }
});

/**
 * Switches a system to a mirror and back to the official sources, and returns
 * the settings and the files of its repositories from before the first switch.
 */
async function switchThereAndBack(
  container: Container,
): Promise<{ settings: RepoSettings; files: string }> {
  const original = {
    settings: await repoSettings(container),
    files: await snapshot(container, "/etc/yum.repos.d"),
  };

  assertExit(
    await mirrorctl(container, `apply --mirror ${LIVE_MIRROR} --yes`),
    0,
  );
  assertExit(await mirrorctl(container, "apply --mirror official --yes"), 0);

  return original;
}

/** Undoes both switches, which leaves the files as the image ships them. */
async function assertRestores(
  container: Container,
  files: string,
): Promise<void> {
  assertExit(await mirrorctl(container, "restore 0001 --yes"), 0);
  assert.equal(await snapshot(container, "/etc/yum.repos.d"), files);
}

// Releases whose official source is an archive have no vendor settings that a
// switch back could restore.
const maintained = releases.filter((run) => !ARCHIVED.has(run.id));
const archived = releases.filter((run) => ARCHIVED.has(run.id));

void describe("dnf switching back", { concurrency: concurrency() }, () => {
  for (const run of maintained) {
    void test(
      `${run.label}: the official sources have the vendor settings again, and restore the original files`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const { settings, files } = await switchThereAndBack(container);

          assert.deepEqual(await repoSettings(container), settings);
          await container.mustSh(
            `${packageManager(run)} -y install tree && tree --version`,
          );
          await assertRestores(container, files);
        }),
    );
  }

  for (const run of archived) {
    void test(
      `${run.label}: the official sources are the vault of the project, and restore the original files`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const { files } = await switchThereAndBack(container);

          const after = await enabledRepositories(
            container,
            packageManager(run),
          );

          assert.notEqual(after.ids.length, 0);
          assert.deepEqual(
            after.addresses.filter(
              (address) => !address.startsWith("https://vault.centos.org/"),
            ),
            [],
          );
          assert.equal(after.addresses.length, after.ids.length);
          await container.mustSh(
            `${packageManager(run)} -y install tree && tree --version`,
          );
          await assertRestores(container, files);
        }),
    );
  }
});

const measured = [
  ...(await runsFor("rocky", ["rocky-9"])),
  ...(await runsFor("fedora", ["fedora-45"])),
];

void describe("dnf mirror speed", { concurrency: concurrency() }, () => {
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

/** Releases that the tests of EPEL run on: one of each way to name a release. */
const EPEL_RELEASES = new Set(["rocky-9", "almalinux-10"]);

void describe("dnf with EPEL", { concurrency: concurrency() }, () => {
  for (const run of releases.filter(({ id }) => EPEL_RELEASES.has(id))) {
    void test(
      `${run.label}: apply switches EPEL with the release and its packages install`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh("dnf -y install epel-release");

          const applied = await mirrorctl(
            container,
            `apply --mirror ${FIXED.id} --yes`,
          );

          assertExit(applied, 0);
          const settings = await repoSettings(container);
          const epel = [...settings].find(([section]) =>
            section.endsWith("[epel]"),
          )?.[1];

          assert.match(
            String(epel),
            new RegExp(`baseurl=https://${hostOf(FIXED)}/`),
          );
          await container.mustSh("dnf -y install htop");
        }),
    );
  }
});
