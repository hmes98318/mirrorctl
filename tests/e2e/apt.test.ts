/**
 * End-to-end seam for Debian and Ubuntu: real containers and public mirrors.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import {
  FIXED,
  FIXED_MIRROR,
  LIVE_MIRROR,
  hostOf,
  literal,
  plain,
  treeOf,
} from "../support/mirror.ts";
import {
  assertExit,
  chosenMirror,
  mirrorctl,
  mirrorctlOnTerminal,
  plainMirrorctl,
  snapshot,
} from "../support/mirrorctl.ts";
import { KEYS, lastFrame, runOnTerminal } from "../support/terminal.ts";

// Releases whose archives mirrors still carry in the usual place.
const releases = [
  ...(await runsFor("debian", ["debian-12", "debian-13"])),
  ...(await runsFor("ubuntu")),
];

/** The source entries of the system, without comments. */
function activeSources(container: Container): Promise<string> {
  return container.mustSh(
    'cat /etc/apt/sources.list /etc/apt/sources.list.d/* 2>/dev/null | grep -v "^#" || true',
  );
}

/**
 * The source entries without those of the security suites. A mirror that carries
 * no security suite leaves them official, and the mirror that mirrorctl chooses is
 * not known beforehand. An entry is a paragraph of a file in the deb822 format or
 * a line of one in the one-line format.
 */
function withoutSecurity(sources: string): string {
  return sources
    .split(/\n\s*\n|\n(?=deb(?:-src)? )/)
    .filter((entry) => !entry.includes("security"))
    .join("\n");
}

/**
 * What apt would download, without the addresses, to show that a switch loses no
 * suite, component, or source type.
 */
function effectiveSources(container: Container): Promise<string> {
  return container.mustSh(
    "apt-get indextargets --no-release-info --format '$(TARGET_OF) $(RELEASE) $(COMPONENT) $(ARCHITECTURE) $(IDENTIFIER)' | sort -u",
  );
}

void describe("apt on a mirror", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    void test(
      `${run.label}: apply switches the official sources and apt installs from the mirror`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const before = await effectiveSources(container);

          const applied = await mirrorctl(
            container,
            `apply --mirror ${LIVE_MIRROR} --yes`,
          );

          assertExit(applied, 0);
          const chosen = chosenMirror(applied);
          const address = new RegExp(literal(`${chosen.url}/`));

          assert.equal(await effectiveSources(container), before);
          const sources = await activeSources(container);

          assert.match(sources, address);
          assert.doesNotMatch(
            withoutSecurity(sources),
            /(debian\.org|ubuntu\.com)/,
          );
          const installed = await container.mustSh(
            "apt-get update && apt-get install -y --no-install-recommends hello && hello",
          );

          assert.match(installed, address);
          assert.match(installed, /Hello, world!/);
          const again = await mirrorctl(
            container,
            `apply --mirror ${chosen.id} --yes`,
          );

          assertExit(again, 0);
          assert.match(again.stdout, /No changes needed/);
        }),
    );

    void test(
      `${run.label}: apt keeps downloading as its unprivileged user during the trial`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          // Passes every call on and keeps what apt-get printed.
          await container.writeFile(
            "/usr/local/bin/apt-get",
            `#!/bin/sh
/usr/bin/apt-get "$@" >/tmp/apt-call.log 2>&1
status=$?
cat /tmp/apt-call.log
cat /tmp/apt-call.log >>/root/apt.log
exit $status
`,
          );
          await container.mustSh("chmod 755 /usr/local/bin/apt-get");

          const applied = await mirrorctl(
            container,
            `apply --mirror ${LIVE_MIRROR} --dry-run`,
          );

          assertExit(applied, 0);
          const printed = await container.readFile("/root/apt.log");

          assert.match(
            printed,
            new RegExp(literal(`${chosenMirror(applied).url}/`)),
          );
          assert.doesNotMatch(printed, /unsandboxed/);
        }),
    );

    void test(
      `${run.label}: restore 0001 and restore.sh undo every apply`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, "/etc/apt");
          const first = await mirrorctl(
            container,
            `apply --mirror ${LIVE_MIRROR} --yes`,
          );

          assertExit(first, 0);
          const chosen = chosenMirror(first);

          assertExit(
            await mirrorctl(container, "apply --mirror official --yes"),
            0,
          );

          const listed = await mirrorctl(container, "backups");
          const restored = await mirrorctl(container, "restore 0001 -y");
          const afterRestore = await snapshot(container, "/etc/apt");

          assertExit(
            await mirrorctl(container, `apply --mirror ${chosen.id} --yes`),
            0,
          );
          await container.mustSh(
            'sh "$(ls -d /var/backups/mirrorctl/[0-9]* | tail -n 1)/restore.sh"',
          );

          assertExit(listed, 0);
          assert.match(
            listed.stdout,
            new RegExp(`^0001-\\S+ .*${chosen.id}`, "m"),
          );
          assert.match(listed.stdout, /^0002-\S+ .*official/m);
          assertExit(restored, 0);
          assert.equal(afterRestore, original);
          assert.equal(await snapshot(container, "/etc/apt"), original);
        }),
    );

    void test(
      `${run.label}: restore returns the source files to their original bytes`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, "/etc/apt");

          assertExit(
            await mirrorctl(container, `apply --mirror ${LIVE_MIRROR} --yes`),
            0,
          );

          const restored = await mirrorctl(container, "restore --yes");

          assertExit(restored, 0);
          assert.equal(await snapshot(container, "/etc/apt"), original);
        }),
    );
  }
});

// Every release, including those whose suites moved to an archive. Whether a
// mirror still carries such a release differs between mirrors, so these tests
// name a mirror that does.
const everyRelease = [
  ...(await runsFor("debian")),
  ...(await runsFor("ubuntu")),
];

void describe("apt round trip", { concurrency: concurrency() }, () => {
  for (const run of everyRelease) {
    void test(
      `${run.label}: switching back keeps every suite, and restore undoes both applies`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, "/etc/apt");
          const before = await effectiveSources(container);

          // Plain HTTP needs no CA certificates, which the images lack.
          assertExit(
            await container.sh(
              plainMirrorctl(`apply --mirror ${FIXED_MIRROR} --yes`),
            ),
            0,
          );
          await container.mustSh("apt-get update -qq");

          const applied = await mirrorctl(
            container,
            "apply --mirror official --yes",
          );

          assertExit(applied, 0);
          assert.equal(await effectiveSources(container), before);
          assert.doesNotMatch(
            await activeSources(container),
            new RegExp(literal(hostOf(FIXED))),
          );
          await container.mustSh(
            "apt-get update && apt-get install -y --no-install-recommends hello && hello",
          );
          assertExit(await mirrorctl(container, "restore 0001 --yes"), 0);
          assert.equal(await snapshot(container, "/etc/apt"), original);
        }),
    );
  }
});

const debian13 = await runsFor("debian", ["debian-13"]);

void describe("mirror speed", { concurrency: concurrency() }, () => {
  for (const run of debian13) {
    for (const tool of ["curl", "wget"]) {
      void test(
        `${run.label}: test measures speed and age with ${tool}`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(`apt-get install -y -qq ${tool}`);

            const result = await mirrorctl(container, "test --country TW");

            assertExit(result, 0);
            assert.match(
              result.stdout,
              /^[a-z0-9-]+ +([A-Z]{2}|--) +[\d.]+ [KM]B\/s +\d{4}-\d\d-\d\d \d\d:\d\d UTC +(current|behind)$/m,
            );
          }),
      );
    }
  }
});

/**
 * Releases that have left the mirrors, what their sources hold before the switch
 * besides the main suites, and what the sources must and must not name after it.
 */
const endOfLife = [
  {
    runs: await runsFor("debian", ["debian-10"]),
    setup: ":",
    // Every suite is in the archive, so nothing is left on the mirror.
    named: /archive\.debian\.org\/debian buster main/,
    unnamed: new RegExp(`(${literal(hostOf(FIXED))}|deb\\.debian\\.org)`),
  },
  {
    runs: await runsFor("debian", ["debian-11"]),
    setup:
      'echo "deb http://deb.debian.org/debian bullseye-backports main" >>/etc/apt/sources.list',
    // The main suite is on the mirror and the backports are in the archive.
    named: new RegExp(
      `${literal(plain(treeOf(FIXED, "debian")))} bullseye main[\\s\\S]*archive\\.debian\\.org/debian bullseye-backports main`,
    ),
    unnamed: /deb\.debian\.org/,
  },
].flatMap((entry) => entry.runs.map((run) => ({ ...entry, run })));

void describe(
  "apt after the end of life",
  { concurrency: concurrency() },
  () => {
    for (const { run, setup, named, unnamed } of endOfLife) {
      void test(
        `${run.label}: suites that left the mirror come from the archive`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(setup);

            const applied = await container.sh(
              plainMirrorctl(`apply --mirror ${FIXED_MIRROR} --yes`),
            );

            assertExit(applied, 0);
            assert.match(applied.stderr, /archive\.debian\.org/);
            // Some suites do not use the mirror, so the summary must not say so.
            assert.match(
              applied.stdout,
              new RegExp(
                `^Done: applied the configuration for ${FIXED_MIRROR}\\.$`,
                "m",
              ),
            );
            const sources = await activeSources(container);

            assert.match(sources, named);
            assert.doesNotMatch(sources, unnamed);
            await container.mustSh(
              "apt-get update && apt-get install -y --no-install-recommends hello && hello",
            );
          }),
      );
    }
  },
);

const PRESERVE = "/etc/cloud/cloud.cfg.d/99-mirrorctl-preserve-apt.cfg";

void describe("apt on a terminal", { concurrency: concurrency() }, () => {
  for (const run of debian13) {
    void test(
      `${run.label}: declining the change leaves the system alone`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, "/etc/apt");

          const result = await mirrorctlOnTerminal(
            container,
            `apply --mirror ${LIVE_MIRROR}`,
            "n",
          );

          assertExit(result, 0);
          assert.match(result.stdout, /Apply these changes\? \[y\/N\]/);
          assert.match(result.stdout, /Nothing was changed/);
          assert.equal(await snapshot(container, "/etc/apt"), original);
        }),
    );

    void test(
      `${run.label}: the menu switches to the chosen mirror`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const session = await runOnTerminal(
            container,
            "TZ=Asia/Hong_Kong bash /mirrorctl/mirrorctl.sh",
            [
              { see: /What do you want to do\?/, type: "1" },
              { see: /Choose a mirror[\s\S]*, answered in/, type: KEYS.enter },
              { see: /Review the changes/, type: KEYS.enter },
              { see: /Done[\s\S]*Enter quit/, type: KEYS.enter },
            ],
          );

          assert.equal(session.code, 0, session.screen);
          // Below the list, the interface names the mirror under the cursor.
          // Which one answers first depends on the network.
          const chosen = /(https:\/\/\S+) +id ([a-z0-9-]+), answered/.exec(
            lastFrame(session, /Choose a mirror/),
          );

          assert.ok(chosen, session.screen);
          const [, url = "", id = ""] = chosen;

          assert.match(
            session.screen,
            new RegExp(`Done: applied the configuration for ${id}\\b`),
          );
          assert.ok(
            (await activeSources(container)).includes(`${url}/debian`),
            `the sources do not name ${url}`,
          );
        }),
    );

    void test(
      `${run.label}: cloud-init keeps the sources only when the user agrees`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh("mkdir -p /etc/cloud/cloud.cfg.d");
          await container.writeFile("/etc/cloud/cloud.cfg", "users: []\n");

          const unattended = await mirrorctl(
            container,
            `apply --mirror ${LIVE_MIRROR} --yes`,
          );

          assertExit(unattended, 0);
          // --yes does not cover the settings of another program.
          assert.match(
            unattended.stderr,
            /cloud-init may replace the apt sources/,
          );
          await container.mustSh(`test ! -e ${PRESERVE}`);

          const agreed = await mirrorctlOnTerminal(
            container,
            "apply --mirror official",
            "y",
            "y",
          );

          assertExit(agreed, 0);
          assert.match(
            await container.readFile(PRESERVE),
            /^apt:\n {2}preserve_sources_list: true$/m,
          );
          assertExit(await mirrorctl(container, "restore --yes"), 0);
          await container.mustSh(`test ! -e ${PRESERVE}`);
        }),
    );
  }
});
