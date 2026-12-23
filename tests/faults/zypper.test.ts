/**
 * Failure seam for zypper: broken mirrors and faults injected around the package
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
import { metadata, now } from "../support/repo-faults.ts";

// A release with a repository service and one without.
const releases = await runsFor("opensuse", [
  "opensuse-leap-16.0",
  "opensuse-tumbleweed",
]);

const REPOS = "/etc/zypp/repos.d";
const CACHE = "/var/cache/zypp";

/**
 * Replaces zypper with a stand-in whose trial succeeds and whose verification
 * exits with the given status. Only the trial has a configuration of its own.
 */
async function interceptRefresh(
  container: Container,
  verification: number,
): Promise<void> {
  await container.writeFile(
    "/usr/local/bin/zypper",
    `#!/bin/sh
[ -z "$ZYPP_CONF" ] || exit 0
case "$*" in
  *'refresh --force'*) exit ${String(verification)} ;;
esac
exec /usr/bin/zypper "$@"
`,
  );
  await container.mustSh("chmod 755 /usr/local/bin/zypper");
}

/**
 * Sets the clock that mirrorctl reads two days ahead. A mirror is blamed for
 * lagging only when the official source published more than a day ago, and the
 * official source of a maintained release publishes whenever it likes, so the
 * test must not depend on when it runs.
 */
async function advanceClock(container: Container): Promise<void> {
  await container.writeFile(
    "/usr/local/bin/date",
    `#!/bin/sh
case "$*" in
  '-u +%s') echo $(($(/usr/bin/date -u +%s) + 172800)) ;;
  *) exec /usr/bin/date "$@" ;;
esac
`,
  );
  await container.mustSh("chmod 755 /usr/local/bin/date");
}

/** A mirror that answers every metadata file with data zypper cannot read. */
const damaged: Handler = (request, response) => {
  if (request.url?.endsWith("/repodata/repomd.xml") !== true) {
    notFound(request, response);

    return;
  }

  response
    .writeHead(200)
    .end(request.method === "HEAD" ? "" : "not metadata\n");
};

/** A current mirror that carries no debug packages. */
function withoutDebug(timestamp: number): Handler {
  const current = metadata(timestamp);

  return (request, response) => {
    if (request.url?.includes("/debug/") === true) {
      notFound(request, response);
    } else {
      current(request, response);
    }
  };
}

void describe("zypper failures", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    const tumbleweed = run.id === "opensuse-tumbleweed";
    // The aliases differ between the releases.
    const debug = tumbleweed ? "repo-debug" : "openSUSE:repo-oss-debug";
    const main = tumbleweed ? "repo-oss" : "openSUSE:repo-oss";
    // Repositories are checked in the order of their files.
    const first = tumbleweed ? "repo-non-oss" : "openSUSE:repo-oss";

    void test(
      `${run.label}: a host name that does not resolve changes nothing`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, REPOS);

          const applied = await mirrorctl(
            container,
            "apply --mirror http://mirror.invalid/opensuse --yes",
          );

          assertExit(applied, 4);
          assert.match(
            applied.stderr,
            /Cannot reach http:\/\/mirror\.invalid\//,
          );
          assert.equal(await snapshot(container, REPOS), original);
        }),
    );

    void test(
      `${run.label}: a mirror without the repository changes nothing`,
      { skip: run.skip },
      () =>
        withFakeMirror(notFound, (mirror) =>
          withContainer(run, async (container) => {
            const original = await snapshot(container, REPOS);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/opensuse --yes`,
            );

            assertExit(applied, 4);
            assert.ok(
              applied.stderr.includes(
                `does not provide the repository [${first}]`,
              ),
              applied.stderr,
            );
            assert.equal(await snapshot(container, REPOS), original);
          }),
        ),
    );

    void test(
      `${run.label}: damaged metadata fails the trial and leaves the system alone`,
      { skip: run.skip },
      () =>
        withFakeMirror(damaged, (mirror) =>
          withContainer(run, async (container) => {
            await container.mustSh(`mkdir -p ${CACHE}`);
            const original = await snapshot(container, REPOS, CACHE);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/opensuse --yes`,
            );

            assertExit(applied, 4);
            assert.match(applied.stderr, /The trial failed/);
            assert.equal(await snapshot(container, REPOS, CACHE), original);
          }),
        ),
    );

    void test(
      `${run.label}: a failed verification rolls the change back`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(now()), (mirror) =>
          withContainer(run, async (container) => {
            await interceptRefresh(container, 4);
            const original = await snapshot(container, REPOS);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/opensuse --yes`,
            );

            assertExit(applied, 5);
            assert.match(applied.stderr, /rolled back/);
            assert.equal(await snapshot(container, REPOS), original);
          }),
        ),
    );

    void test(
      `${run.label}: a mirror that lags behind is reported`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(1), (mirror) =>
          withContainer(run, async (container) => {
            await interceptRefresh(container, 0);
            await advanceClock(container);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/opensuse --yes`,
            );

            assertExit(applied, 0);
            assert.ok(
              applied.stderr.includes(
                `custom lags behind the official source for [${main}] by `,
              ),
              applied.stderr,
            );
          }),
        ),
    );

    void test(
      `${run.label}: an enabled debug repository that the mirror lacks stays official`,
      { skip: run.skip },
      () =>
        withFakeMirror(withoutDebug(now()), (mirror) =>
          withContainer(run, async (container) => {
            await container.mustSh(
              `zypper --non-interactive modifyrepo --enable '${debug}'`,
            );
            await interceptRefresh(container, 0);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/opensuse --yes`,
            );

            assertExit(applied, 0);
            assert.ok(
              applied.stdout.includes(
                `[${debug}] is not on custom; it keeps the official source`,
              ),
              applied.stdout,
            );
            const status = await mirrorctl(container, "status");

            assert.match(
              status.stdout,
              /● \S*debug\S* +Official source +http:\/\/(download|cdn)\.opensuse\.org\//,
            );
          }),
        ),
    );
  }
});
