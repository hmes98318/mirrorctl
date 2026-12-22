/**
 * Failure seam for dnf5: broken mirrors and faults injected around the package
 * manager.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { notFound, withFakeMirror } from "../support/fake-mirror.ts";
import type { Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED_MIRROR } from "../support/mirror.ts";
import {
  assertExit,
  mirrorctl,
  PLAIN_SCRIPT,
  snapshot,
  WRITE_PLAIN_SCRIPT,
} from "../support/mirrorctl.ts";
import { interceptMakecache, metadata, now } from "../support/repo-faults.ts";

const releases = await runsFor("fedora", ["fedora-45"]);

const OVERRIDES = "/etc/dnf/repos.override.d";

const OVERRIDE = `${OVERRIDES}/99-mirrorctl.repo`;

/** Every file that configures a repository. */
function configuration(container: Container): Promise<string> {
  return snapshot(
    container,
    "/etc/yum.repos.d",
    "/usr/share/dnf5/repos.d",
    OVERRIDES,
  );
}

/** A mirror that has everything except the addresses that match. */
function without(absent: RegExp): Handler {
  return (request, response) => {
    if (absent.test(request.url ?? "")) {
      notFound(request, response);
    } else {
      metadata(now())(request, response);
    }
  };
}

void describe("dnf5 failures", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    void test(
      `${run.label}: a host name that does not resolve changes nothing`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await configuration(container);

          const applied = await mirrorctl(
            container,
            "apply --mirror http://mirror.invalid/fedora --yes",
          );

          assertExit(applied, 4);
          assert.match(
            applied.stderr,
            /Cannot reach http:\/\/mirror\.invalid\//,
          );
          assert.equal(await configuration(container), original);
        }),
    );

    void test(
      `${run.label}: a mirror without the repository changes nothing`,
      { skip: run.skip },
      () =>
        withFakeMirror(notFound, (mirror) =>
          withContainer(run, async (container) => {
            const original = await configuration(container);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/fedora --yes`,
            );

            assertExit(applied, 4);
            assert.match(
              applied.stderr,
              /does not provide the repository \[fedora\]$/m,
            );
            assert.equal(await configuration(container), original);
          }),
        ),
    );

    // The trial must read the new addresses, not those the system already has.
    void test(
      `${run.label}: metadata that the package manager cannot use fails the trial`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(now()), (mirror) =>
          withContainer(run, async (container) => {
            const original = await configuration(container);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/fedora --yes`,
            );

            assertExit(applied, 4);
            assert.match(applied.stderr, /The trial failed/);
            assert.equal(await configuration(container), original);
          }),
        ),
    );

    void test(
      `${run.label}: a failed verification rolls the change back`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(now()), (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, "dnf5", 1);
            const original = await configuration(container);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/fedora --yes`,
            );

            assertExit(applied, 5);
            assert.match(applied.stderr, /rolled back/);
            assert.equal(await configuration(container), original);
          }),
        ),
    );

    void test(
      `${run.label}: a disabled repository that the mirror lacks stays official`,
      { skip: run.skip },
      () =>
        withFakeMirror(without(/\/testing\//), (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, "dnf5", 0);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/fedora --yes`,
            );

            assertExit(applied, 0);
            assert.match(applied.stdout, /\[updates-testing\] is not on/);
            const written = await container.mustSh(`cat ${OVERRIDE}`);

            assert.doesNotMatch(written, /updates-testing/);
            assert.match(
              written,
              /^\[fedora\]\nmetalink=\nbaseurl=http:\/\/host\.docker\.internal:/m,
            );
          }),
        ),
    );

    void test(
      `${run.label}: an enabled source repository that the mirror lacks stays official`,
      { skip: run.skip },
      () =>
        withFakeMirror(without(/\/source\//), (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, "dnf5", 0);
            await container.mustSh(`mkdir -p ${OVERRIDES}`);
            await container.writeFile(
              `${OVERRIDES}/50-sources.repo`,
              "[fedora-source]\nenabled=1\n",
            );

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/fedora --yes`,
            );

            assertExit(applied, 0);
            assert.match(applied.stdout, /\[fedora-source\] is not on/);
            assert.doesNotMatch(
              await container.mustSh(`cat ${OVERRIDE}`),
              /fedora-source/,
            );
          }),
        ),
    );

    // The repository of a release never changes after it, which fixes the time
    // of the official publication.
    void test(
      `${run.label}: a mirror that lags behind is reported`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(1), (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, "dnf5", 0);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/fedora --yes`,
            );

            assertExit(applied, 0);
            assert.match(
              applied.stderr,
              /lags behind the official source for \[fedora\] by \d+ days$/m,
            );
          }),
        ),
    );

    // Updates are published all day, so the official one is hardly ever a day
    // old. Both addresses are reached through the fake mirror as a proxy.
    void test(
      `${run.label}: updates that lag two days behind are reported although the official source just published`,
      { skip: run.skip },
      () => {
        const started = now();

        const published: Handler = (request, response) => {
          const official = request.url?.startsWith(
            "http://dl.fedoraproject.org/",
          );
          const age = official === true ? 1 : 49;

          metadata(started - age * 3600)(request, response);
        };

        return withFakeMirror(published, (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, "dnf5", 0);
            await container.mustSh(
              `${WRITE_PLAIN_SCRIPT} && sed -i 's#=https://dl.fedoraproject.org/#=http://dl.fedoraproject.org/#' ${PLAIN_SCRIPT}`,
            );

            const applied = await container.sh(
              `http_proxy=${mirror.url} bash ${PLAIN_SCRIPT} apply --mirror ${FIXED_MIRROR} --dry-run`,
            );

            assertExit(applied, 0);
            assert.match(
              applied.stderr,
              /lags behind the official source for \[updates\] by 2 days$/m,
            );
          }),
        );
      },
    );
  }
});
