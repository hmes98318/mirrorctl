/**
 * Failure seam for the downloads: the name that mirrorctl gives servers when it
 * probes and measures a mirror, with a fake mirror as the HTTP proxy.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { readVersion } from "../../scripts/lib/build.ts";
import { WITHOUT_CURL } from "../support/curl.ts";
import { withContainer } from "../support/docker.ts";
import { repository, withFakeMirror } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import type { TestRun } from "../support/matrix.ts";
import { FIXED_MIRROR } from "../support/mirror.ts";
import { assertExit, plainMirrorctl } from "../support/mirrorctl.ts";

/** The name that mirrorctl gives servers. */
const AGENT = `mirrorctl/${await readVersion()}`;

interface Case {
  readonly run: TestRun;
  /** Download tool that the image brings, or is left after the setup. */
  readonly tool: string;
  /** Names of the package manager, which keeps its own. */
  readonly packageManager: RegExp;
}

async function cases(
  distro: string,
  id: string,
  rest: Omit<Case, "run">,
  setup?: string,
): Promise<Case[]> {
  const runs = await runsFor(distro, [id]);

  return runs.map((run) => ({
    run: setup === undefined ? run : { ...run, setup },
    ...rest,
  }));
}

const APT = /^Debian APT-HTTP\//;

const CASES: readonly Case[] = [
  ...(await cases("debian", "debian-13", {
    tool: "curl",
    packageManager: APT,
  })),
  ...(await cases(
    "debian",
    "debian-13",
    { tool: "GNU wget", packageManager: APT },
    WITHOUT_CURL,
  )),
  ...(await cases("alpine", "alpine-3.23", {
    tool: "BusyBox wget",
    packageManager: /^libfetch\//,
  })),
];

void describe("downloads", { concurrency: concurrency() }, () => {
  for (const { run, tool, packageManager } of CASES) {
    void test(
      `${run.label}: ${tool} names mirrorctl while probing and measuring`,
      { skip: run.skip },
      () => {
        const agents: string[] = [];
        const answer = repository(() => new Date());

        return withFakeMirror(
          (request, response) => {
            agents.push(request.headers["user-agent"] ?? "");
            answer(request, response);
          },
          (proxy) =>
            withContainer(run, async (container) => {
              const mirrorctl = (args: string) =>
                plainMirrorctl(
                  args,
                  `http_proxy=${proxy.url} https_proxy=${proxy.url} `,
                );

              // The trial that follows the probes fails against the fake mirror.
              await container.sh(
                mirrorctl(`apply --mirror ${FIXED_MIRROR} --dry-run`),
              );
              const probes = agents.length;
              const measured = await container.sh(
                mirrorctl("test --country TW"),
              );

              assertExit(measured, 0);
              assert.ok(probes > 0 && agents.length > probes);
              assert.deepEqual(
                [...new Set(agents.filter((a) => !packageManager.test(a)))],
                [AGENT],
              );
            }),
        );
      },
    );
  }
});
