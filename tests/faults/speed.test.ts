/**
 * Failure seam for the speed test: a fake mirror, the HTTP proxy of the
 * container, stands in for every mirror of the list. It takes a known time to
 * send its index, which `wget` leaves mirrorctl to time, and it answers the
 * latency checks of chosen hosts sooner than the others, which decides what is
 * measured.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { WITHOUT_CURL } from "../support/curl.ts";
import { withContainer } from "../support/docker.ts";
import { repository, withFakeMirror } from "../support/fake-mirror.ts";
import type { Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import type { TestRun } from "../support/matrix.ts";
import { TAIWAN, hostOf, literal } from "../support/mirror.ts";
import { assertExit, plainMirrorctl } from "../support/mirrorctl.ts";

/** Size of the index that the speed test downloads: 3 MB as mirrorctl counts. */
const INDEX_BYTES = 3 * 1024 * 1024;

/** Time that the fake mirror waits before it sends the index. */
const DELAY_MILLISECONDS = 300;

// The delay allows 10.0 MB/s at most. A speed above 3.0 MB/s means that the
// download was timed as shorter than one second.
const FASTEST = 10;
const SLOWEST_ABOVE = 3;

/** Time that the fake mirror takes to answer a latency check that is not quick. */
const SLOW_MILLISECONDS = 700;

/** The mirror whose download is timed. */
const TIMED = new RegExp(`//${literal(hostOf(TAIWAN))}/`);

/** Two mirrors that the catalog lists far down for a user in Germany. */
const FAR_DOWN = /\/\/(mirror\.zyner\.org|mirror\.mirohost\.net)\//;

/** A line of the result table: a mirror id and its country. */
const MEASURED = /^[a-z0-9-]+ +(?:[A-Z]{2}|--) /gm;

interface Case {
  readonly run: TestRun;
  /** What times the download on this release. */
  readonly clock: string;
  /** Paths of the index that the speed test downloads. */
  readonly index: RegExp;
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

const CASES: readonly Case[] = [
  // The date of BusyBox tells whole seconds only.
  ...(await cases("alpine", "alpine-3.23", {
    clock: "BusyBox wget with the clock of Bash",
    index: /\/community\//,
  })),
  ...(await cases(
    "debian",
    "debian-13",
    { clock: "GNU wget with the clock of Bash", index: /\/Packages\.xz$/ },
    WITHOUT_CURL,
  )),
  // Bash 4 has no clock of its own.
  ...(await cases(
    "ubuntu",
    "ubuntu-18.04",
    { clock: "GNU wget with the clock of date", index: /\/Packages\.xz$/ },
    WITHOUT_CURL,
  )),
];

/** A repository that is slow to send the index, and quick with all else. */
function slowIndex(index: RegExp): Handler {
  const others = repository(() => new Date());

  return (request, response) => {
    if (!index.test(request.url ?? "")) {
      others(request, response);

      return;
    }

    setTimeout(() => {
      response.writeHead(200).end(Buffer.alloc(INDEX_BYTES));
    }, DELAY_MILLISECONDS);
  };
}

/**
 * Passes the latency checks of the chosen hosts to the handler at once, and
 * those of all others later. Every other request is passed on at once.
 */
function quickFor(hosts: RegExp, handler: Handler): Handler {
  return (request, response) => {
    // BusyBox wget cannot send HEAD, so it asks for the first byte.
    const check =
      request.method === "HEAD" || request.headers.range === "bytes=0-0";

    if (!check || hosts.test(request.url ?? "")) {
      handler(request, response);

      return;
    }

    setTimeout(() => {
      handler(request, response);
    }, SLOW_MILLISECONDS);
  };
}

/** Refuses every latency check, as some proxies do, and serves downloads. */
function refusingChecks(handler: Handler): Handler {
  return (request, response) => {
    if (request.method === "HEAD") {
      response.writeHead(503).end();

      return;
    }

    handler(request, response);
  };
}

const debian13 = await runsFor("debian", ["debian-13"]);

void describe("speed test selection", { concurrency: concurrency() }, () => {
  for (const run of debian13) {
    void test(
      `${run.label}: test measures only the nearby mirrors that answer fastest`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          quickFor(
            FAR_DOWN,
            repository(() => new Date()),
          ),
          (proxy) =>
            withContainer(run, async (container) => {
              const result = await container.sh(
                plainMirrorctl(
                  "test --country DE",
                  `http_proxy=${proxy.url} https_proxy=${proxy.url} `,
                ),
              );

              assertExit(result, 0);
              assert.equal(result.stdout.match(MEASURED)?.length, 12);
              assert.match(result.stdout, /^zyner +SE /m);
              assert.match(result.stdout, /^mirohost +UA /m);
              assert.match(
                result.stdout,
                /Only the 12 mirrors that answered fastest were measured; the test command with --all measures every mirror/,
              );
            }),
        ),
    );

    void test(
      `${run.label}: test measures the mirrors of the country when no check succeeds`,
      { skip: run.skip },
      () =>
        withFakeMirror(refusingChecks(repository(() => new Date())), (proxy) =>
          withContainer(run, async (container) => {
            const result = await container.sh(
              plainMirrorctl(
                "test --country DE",
                `http_proxy=${proxy.url} https_proxy=${proxy.url} `,
              ),
            );

            assertExit(result, 0);
            assert.equal(result.stdout.match(MEASURED)?.length, 12);
            // Germany has more mirrors of Debian than are measured.
            assert.doesNotMatch(
              result.stdout,
              /^[a-z0-9-]+ +(?!DE )(?:[A-Z]{2}|--) /m,
            );
          }),
        ),
    );

    void test(
      `${run.label}: test --all measures the mirrors that answer slowly too`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          quickFor(
            FAR_DOWN,
            repository(() => new Date()),
          ),
          (proxy) =>
            withContainer(run, async (container) => {
              const result = await container.sh(
                plainMirrorctl(
                  "test --country DE --all",
                  `http_proxy=${proxy.url} https_proxy=${proxy.url} `,
                ),
              );

              assertExit(result, 0);
              assert.ok((result.stdout.match(MEASURED)?.length ?? 0) > 12);
              // A mirror of another region that answered slowly.
              assert.match(
                result.stdout,
                new RegExp(`^${TAIWAN.id} +${TAIWAN.country} +`, "m"),
              );
              assert.doesNotMatch(result.stdout, /answered fastest/);
            }),
        ),
    );
  }
});

void describe("speed test timing", { concurrency: concurrency() }, () => {
  for (const { run, clock, index } of CASES) {
    void test(
      `${run.label}: ${clock} measures a download of less than a second`,
      { skip: run.skip },
      () =>
        withFakeMirror(quickFor(TIMED, slowIndex(index)), (proxy) =>
          withContainer(run, async (container) => {
            const result = await container.sh(
              plainMirrorctl(
                "test --country TW",
                `http_proxy=${proxy.url} https_proxy=${proxy.url} `,
              ),
            );

            assertExit(result, 0);
            const speed = Number(
              new RegExp(
                `^${TAIWAN.id} +${TAIWAN.country} +([\\d.]+) MB/s `,
                "m",
              ).exec(result.stdout)?.[1],
            );

            assert.ok(
              speed > SLOWEST_ABOVE && speed <= FASTEST,
              `${TAIWAN.id} was measured at ${String(speed)} MB/s:\n${result.stdout}`,
            );
          }),
        ),
    );
  }
});
