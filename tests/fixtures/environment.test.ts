/**
 * Fixture seam for the environment check: what a command needs from the system,
 * told once when it starts. A directory first on PATH holds only the commands
 * that mirrorctl needs to run at all, so that the tools under test are missing.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import type { TestRun } from "../support/matrix.ts";
import { FIXED_MIRROR } from "../support/mirror.ts";
import { assertExit } from "../support/mirrorctl.ts";

// The official image has neither a download tool nor CA certificates, which the
// test image of the release adds.
const BARE = await runsFor("debian", ["debian-13"], { bare: true });
// The oldest Bash among the supported releases, which has a CA bundle.
const OLDEST = await runsFor("centos", ["centos-7"]);

/** The commands that every run of the script uses, apart from what is tested. */
const BASE =
  "bash cat chmod cp date dpkg grep head mkdir mkfifo mktemp readlink rm rpm sed " +
  "sha256sum sort stat stty tail timeout tr uname wc";

/** Builds the directory of commands: the base, and what a case adds to it. */
function tools(extra: string): string {
  return (
    "mkdir /tmp/tools && for tool in " +
    `${BASE} ${extra}; do found=$(command -v $tool) && ln -s "$found" /tmp/tools/ || true; done`
  );
}

/** A curl that the check finds, and that is never asked to answer. */
const FAKE_CURL =
  "printf '#!/bin/sh\\nexit 7\\n' >/tmp/tools/curl && chmod 755 /tmp/tools/curl";

const RUN = "PATH=/tmp/tools /tmp/tools/bash /mirrorctl/mirrorctl.sh";

const DOWNLOAD = "  - curl or wget (package: curl)\n";
const CERTIFICATES = "  - CA certificates (package: ca-certificates)\n";
const LOCK = "  - flock (package: util-linux)\n";

/** The command that installs packages on each of the systems below. */
function installer(run: TestRun): string {
  return run.distro === "debian"
    ? "apt-get update && apt-get install -y"
    : "yum install -y";
}

/** Everything that a refused command line says, as the system of a run says it. */
function refusal(
  run: TestRun,
  command: string,
  lacking: string,
  packages: string,
): string {
  return (
    `Error: ${command} needs software that this system lacks:\n${lacking}` +
    `Install it with:\n  ${installer(run)} ${packages}\n`
  );
}

/** Command lines that the system cannot run, and the whole of what is said. */
const refused = [
  {
    name: "list without a download tool and CA certificates",
    runs: BARE,
    after: ":",
    args: "list",
    stderr: (run: TestRun) =>
      refusal(run, "list", DOWNLOAD + CERTIFICATES, "curl ca-certificates"),
  },
  {
    name: "test without a download tool and CA certificates",
    runs: BARE,
    after: ":",
    args: "test",
    stderr: (run: TestRun) =>
      refusal(run, "test", DOWNLOAD + CERTIFICATES, "curl ca-certificates"),
  },
  {
    name: "list with a download tool but without CA certificates",
    runs: BARE,
    after: FAKE_CURL,
    args: "list",
    stderr: (run: TestRun) =>
      refusal(run, "list", CERTIFICATES, "ca-certificates"),
  },
  {
    name: "apply without a download tool and flock",
    runs: [...BARE, ...OLDEST],
    after: ":",
    args: `apply --mirror ${FIXED_MIRROR} --yes`,
    stderr: (run: TestRun) =>
      refusal(run, "apply", DOWNLOAD + LOCK, "curl util-linux"),
  },
  {
    name: "restore without flock",
    runs: [...BARE, ...OLDEST],
    after: ":",
    args: "restore",
    stderr: (run: TestRun) => refusal(run, "restore", LOCK, "util-linux"),
  },
].flatMap((entry) => entry.runs.map((run) => ({ ...entry, run })));

/** Command lines that need none of it, and so run on the same system. */
const allowed = [
  { name: "status", args: "status" },
  {
    name: "a dry run on another root",
    args: `apply --mirror ${FIXED_MIRROR} --dry-run --root /roots/debian-13-deb822`,
  },
  {
    name: "backups on another root",
    args: "backups --root /roots/debian-13-deb822",
  },
].flatMap((entry) =>
  [...BARE, ...OLDEST].map((run) => ({ after: ":", ...entry, run })),
);

void describe("the environment check", { concurrency: concurrency() }, () => {
  for (const { name, run, after, args, stderr } of refused) {
    void test(
      `${run.label}: ${name} stops before it looks at the system`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(tools(""));
          await container.mustSh(after);

          const result = await container.sh(`${RUN} ${args}`);

          assertExit(result, 4);
          assert.equal(result.stdout, "");
          assert.equal(result.stderr, stderr(run));
        }),
    );
  }

  for (const run of BARE) {
    void test(
      `${run.label}: a user without root is told to install with sudo`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(tools(""));

          const result = await container.sh(
            `setpriv --reuid=65534 --regid=65534 --clear-groups sh -c '${RUN} list'`,
          );

          assertExit(result, 4);
          assert.equal(
            result.stderr,
            "Error: list needs software that this system lacks:\n" +
              `${DOWNLOAD}${CERTIFICATES}Install it with:\n` +
              "  sudo sh -c 'apt-get update && apt-get install -y curl ca-certificates'\n",
          );
        }),
    );
  }

  for (const { name, run, after, args } of allowed) {
    void test(
      `${run.label}: ${name} needs none of them`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(tools(""));
          await container.mustSh(after);

          const result = await container.sh(`${RUN} ${args}`);

          assertExit(result, 0);
          assert.doesNotMatch(result.stderr, /needs software/);
        }),
    );
  }

  for (const run of BARE) {
    void test(
      `${run.label}: the menu names what it lacks before it opens`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(tools("stty"));

          const result = await container.sh(
            `script -qec 'TERM=xterm ${RUN}' /dev/null`,
          );

          assertExit(result, 4);
          assert.match(
            result.stdout,
            /The menu needs software that this system lacks:\s+- curl or wget \(package: curl\)\s+- CA certificates \(package: ca-certificates\)\s+- flock \(package: util-linux\)\s+Install it with:\s+apt-get update && apt-get install -y curl ca-certificates util-linux/,
          );
        }),
    );
  }
});
