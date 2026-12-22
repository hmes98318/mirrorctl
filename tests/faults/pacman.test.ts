/**
 * Failure seam for pacman: broken mirrors and faults injected around the package
 * manager.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { notFound, withFakeMirror } from "../support/fake-mirror.ts";
import type { Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { assertExit, mirrorctl, snapshot } from "../support/mirrorctl.ts";

const releases = await runsFor("arch");

const MIRRORLIST = "/etc/pacman.d/mirrorlist";

/**
 * A mirror that changed last at the given time and answers every database with
 * data that pacman cannot read.
 */
function damaged(timestamp: number): Handler {
  return (request, response) => {
    if (request.url?.endsWith("/lastupdate") === true) {
      response.writeHead(200).end(`${String(timestamp)}\n`);
    } else if (request.url?.endsWith(".db") === true) {
      response
        .writeHead(200)
        .end(request.method === "HEAD" ? "" : "not a database\n");
    } else {
      notFound(request, response);
    }
  };
}

/**
 * Replaces pacman with a stand-in whose trial succeeds and whose verification
 * exits with the given status.
 */
async function interceptRefresh(
  container: Container,
  verification: number,
): Promise<void> {
  await container.writeFile(
    "/usr/local/sbin/pacman",
    `#!/bin/sh
case "$*" in
  */trial/*) exit 0 ;;
  */verify/*) exit ${String(verification)} ;;
esac
exec /usr/bin/pacman "$@"
`,
  );
  await container.mustSh("chmod 755 /usr/local/sbin/pacman");
}

/** The current time in seconds since the epoch. */
function now(): number {
  return Math.floor(Date.now() / 1000);
}

void describe("pacman failures", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    void test(
      `${run.label}: a host name that does not resolve changes nothing`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, MIRRORLIST);

          const applied = await mirrorctl(
            container,
            "apply --mirror http://mirror.invalid/archlinux --yes",
          );

          assertExit(applied, 4);
          assert.match(
            applied.stderr,
            /Cannot reach http:\/\/mirror\.invalid\//,
          );
          assert.equal(await snapshot(container, MIRRORLIST), original);
        }),
    );

    void test(
      `${run.label}: a mirror without the repository changes nothing`,
      { skip: run.skip },
      () =>
        withFakeMirror(notFound, (mirror) =>
          withContainer(run, async (container) => {
            const original = await snapshot(container, MIRRORLIST);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/archlinux --yes`,
            );

            assertExit(applied, 4);
            assert.match(
              applied.stderr,
              /does not provide the repository \[core\]$/m,
            );
            assert.equal(await snapshot(container, MIRRORLIST), original);
          }),
        ),
    );

    void test(
      `${run.label}: a damaged database fails the trial although the download succeeds`,
      { skip: run.skip },
      () =>
        withFakeMirror(damaged(now()), (mirror) =>
          withContainer(run, async (container) => {
            const original = await snapshot(
              container,
              MIRRORLIST,
              "/var/lib/pacman/sync",
            );

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/archlinux --yes`,
            );

            assertExit(applied, 4);
            assert.match(applied.stderr, /The trial failed/);
            assert.equal(
              await snapshot(container, MIRRORLIST, "/var/lib/pacman/sync"),
              original,
            );
          }),
        ),
    );

    void test(
      `${run.label}: a failed verification rolls the change back`,
      { skip: run.skip },
      () =>
        withFakeMirror(damaged(now()), (mirror) =>
          withContainer(run, async (container) => {
            await interceptRefresh(container, 1);
            const original = await snapshot(container, MIRRORLIST);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/archlinux --yes`,
            );

            assertExit(applied, 5);
            assert.match(applied.stderr, /rolled back/);
            assert.equal(await snapshot(container, MIRRORLIST), original);
          }),
        ),
    );

    void test(
      `${run.label}: a mirror that lags behind is reported`,
      { skip: run.skip },
      () =>
        withFakeMirror(damaged(1), (mirror) =>
          withContainer(run, async (container) => {
            await interceptRefresh(container, 0);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/archlinux --yes`,
            );

            assertExit(applied, 0);
            assert.match(
              applied.stderr,
              /custom lags behind the official source by \d+ days$/m,
            );
          }),
        ),
    );
  }
});
