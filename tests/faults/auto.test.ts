/**
 * Failure seam for the automatic choice of a mirror: a fake mirror stands in for
 * every mirror of the list and answers differently for each host, while the
 * package manager of Debian is replaced by one that finds nothing to complain
 * about.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { interceptVerification } from "../support/apt-faults.ts";
import { withContainer } from "../support/docker.ts";
import {
  notFound,
  repository,
  withFakeMirror,
} from "../support/fake-mirror.ts";
import type { Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import {
  catalogMirror,
  FIXED,
  hostOf,
  OTHER_MIRROR,
} from "../support/mirror.ts";
import { assertExit, plainMirrorctl, snapshot } from "../support/mirrorctl.ts";

/** A mirror that answers at once but has no packages. */
const LACKING = catalogMirror(OTHER_MIRROR);

/** How long the mirror that works takes to answer, which is longer. */
const SLOW_MS = 300;

/** What a mirror of the fake does with the requests that it gets. */
type Behavior = "works" | "lacks packages" | "is down";

/**
 * Answers for the host named in a proxied request, as each host is meant to
 * behave. The release file of a mirror that lacks packages is there, which is all
 * that the check of latency asks for.
 */
function mirrors(behavior: (host: string) => Behavior): Handler {
  return (request, response) => {
    const { hostname, pathname } = new URL(
      request.url ?? "",
      "http://unknown.invalid",
    );
    const how = behavior(hostname);
    if (how === "is down") {
      response.writeHead(503).end();
    } else if (how === "lacks packages") {
      if (pathname.endsWith("/InRelease")) {
        repository(() => new Date())(request, response);
      } else {
        notFound(request, response);
      }
    } else {
      setTimeout(() => {
        repository(() => new Date())(request, response);
      }, SLOW_MS);
    }
  };
}

const runs = await runsFor("debian", ["debian-13"]);

void describe("automatic choice", { concurrency: concurrency() }, () => {
  for (const run of runs) {
    void test(
      `${run.label}: a mirror that answers first but lacks packages is passed over`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          mirrors((host) => {
            if (host === hostOf(LACKING)) {
              return "lacks packages";
            }
            return host === hostOf(FIXED) ? "works" : "is down";
          }),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");

              const result = await container.sh(
                plainMirrorctl(
                  "apply --mirror auto --yes",
                  `http_proxy=${mirror.url} `,
                ),
              );

              assertExit(result, 0);
              assert.match(
                result.stderr,
                new RegExp(`^Warning: ${LACKING.id} cannot be used$`, "m"),
              );
              assert.match(
                result.stderr,
                /does not provide main packages of trixie for \w+$/m,
              );
              assert.match(
                result.stdout,
                new RegExp(
                  `^Done: applied the configuration for ${FIXED.id}\\.$`,
                  "m",
                ),
              );
              const sources = await container.readFile(
                "/etc/apt/sources.list.d/debian.sources",
              );
              assert.match(
                sources,
                new RegExp(
                  `^# Managed by mirrorctl, mirror: ${FIXED.id}$`,
                  "m",
                ),
              );
              assert.doesNotMatch(sources, new RegExp(hostOf(LACKING)));
            }),
        ),
    );

    void test(
      `${run.label}: no mirror that answers leaves the system as it was`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          mirrors(() => "is down"),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");
              const original = await snapshot(container, "/etc/apt");

              const result = await container.sh(
                plainMirrorctl(
                  "apply --mirror auto --yes",
                  `http_proxy=${mirror.url} `,
                ),
              );

              assertExit(result, 4);
              assert.match(
                result.stderr,
                /^Error: No mirror of the catalog answers for this system; the system was not changed$/m,
              );
              assert.equal(await snapshot(container, "/etc/apt"), original);
            }),
        ),
    );

    void test(
      `${run.label}: when every mirror that answers is unusable the run ends and changes nothing`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          mirrors(() => "lacks packages"),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");
              const original = await snapshot(container, "/etc/apt");

              const result = await container.sh(
                plainMirrorctl(
                  "apply --mirror auto --yes",
                  `http_proxy=${mirror.url} `,
                ),
              );

              assertExit(result, 4);
              assert.match(
                result.stderr,
                new RegExp(`^Warning: ${LACKING.id} cannot be used$`, "m"),
              );
              assert.match(
                result.stderr,
                /^Error: No mirror could be used; the system was not changed$/m,
              );
              assert.equal(await snapshot(container, "/etc/apt"), original);
            }),
        ),
    );
  }
});
