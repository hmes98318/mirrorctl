/**
 * Failure seam for apk: broken mirrors and faults injected around the package
 * manager.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";
import { gzipSync } from "node:zlib";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import {
  notFound,
  refusingWget,
  withFakeMirror,
} from "../support/fake-mirror.ts";
import type { Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { assertExit, mirrorctl, snapshot } from "../support/mirrorctl.ts";

// The newest release, and an ended one whose official indexes no longer change.
const releases = await runsFor("alpine", ["alpine-3.20", "alpine-3.24"]);

const REPOSITORIES = "/etc/apk/repositories";

/**
 * Answers every index with the start of an archive signed at the given time,
 * which apk itself cannot use.
 */
function index(timestamp: number): Handler {
  const header = Buffer.alloc(512);

  header.write(".SIGN.RSA.test");
  header.write(timestamp.toString(8).padStart(11, "0"), 136);
  const archive = gzipSync(header);

  return (request, response) => {
    if (request.url?.endsWith("/APKINDEX.tar.gz") !== true) {
      notFound(request, response);

      return;
    }

    response.writeHead(200).end(request.method === "HEAD" ? "" : archive);
  };
}

/**
 * Replaces apk with a stand-in whose trial succeeds and whose verification exits
 * with the given status. Only the trial uses a private cache directory.
 */
async function interceptUpdate(
  container: Container,
  verification: number,
): Promise<void> {
  await container.writeFile(
    "/usr/local/bin/apk",
    `#!/bin/sh
case "$*" in
  *--cache-dir*) exit 0 ;;
  update*) exit ${String(verification)} ;;
esac
exec /sbin/apk "$@"
`,
  );
  await container.mustSh("chmod 755 /usr/local/bin/apk");
}

void describe("apk failures", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    void test(
      `${run.label}: a host name that does not resolve changes nothing`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, REPOSITORIES);

          const applied = await mirrorctl(
            container,
            "apply --mirror http://mirror.invalid/alpine --yes",
          );

          assertExit(applied, 4);
          assert.match(
            applied.stderr,
            /Cannot reach http:\/\/mirror\.invalid\//,
          );
          assert.equal(await snapshot(container, REPOSITORIES), original);
        }),
    );

    void test(
      `${run.label}: a mirror without the repository changes nothing`,
      { skip: run.skip },
      () =>
        withFakeMirror(notFound, (mirror) =>
          withContainer(run, async (container) => {
            const original = await snapshot(container, REPOSITORIES);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/alpine --yes`,
            );

            assertExit(applied, 4);
            assert.match(
              applied.stderr,
              /\/main\/.*APKINDEX\.tar\.gz is missing/,
            );
            assert.equal(await snapshot(container, REPOSITORIES), original);
          }),
        ),
    );

    void test(
      `${run.label}: a mirror that turns clients named wget away can be used`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          refusingWget(index(Math.floor(Date.now() / 1000))),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptUpdate(container, 0);

              const applied = await mirrorctl(
                container,
                `apply --mirror ${mirror.url}/alpine --yes`,
              );

              assertExit(applied, 0);
              assert.match(applied.stdout, /Done: applied/);
            }),
        ),
    );

    void test(
      `${run.label}: an index that apk cannot use fails the trial`,
      { skip: run.skip },
      () =>
        withFakeMirror(index(Math.floor(Date.now() / 1000)), (mirror) =>
          withContainer(run, async (container) => {
            const original = await snapshot(container, REPOSITORIES);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/alpine --yes`,
            );

            assertExit(applied, 4);
            assert.match(applied.stderr, /The trial failed/);
            assert.equal(await snapshot(container, REPOSITORIES), original);
          }),
        ),
    );

    void test(
      `${run.label}: a failed verification rolls the change back`,
      { skip: run.skip },
      () =>
        withFakeMirror(index(Math.floor(Date.now() / 1000)), (mirror) =>
          withContainer(run, async (container) => {
            await interceptUpdate(container, 1);
            const original = await snapshot(container, REPOSITORIES);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/alpine --yes`,
            );

            assertExit(applied, 5);
            assert.match(applied.stderr, /rolled back/);
            assert.equal(await snapshot(container, REPOSITORIES), original);
          }),
        ),
    );

    if (run.id === "alpine-3.20") {
      void test(
        `${run.label}: a mirror that lags behind is reported`,
        { skip: run.skip },
        () =>
          withFakeMirror(index(1), (mirror) =>
            withContainer(run, async (container) => {
              await interceptUpdate(container, 0);

              const applied = await mirrorctl(
                container,
                `apply --mirror ${mirror.url}/alpine --yes`,
              );

              assertExit(applied, 0);
              assert.match(
                applied.stderr,
                /lags behind the official source for v3\.20\/main$/m,
              );
            }),
          ),
      );
    }
  }
});
