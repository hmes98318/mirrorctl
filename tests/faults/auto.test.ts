/**
 * Failure seam for the automatic choice of a mirror: a fake mirror stands in for
 * every mirror of the list and answers differently for each host, while the
 * package manager of Debian is replaced by one that finds nothing to complain
 * about. The hosts differ in how soon they answer and how fast they send the
 * index that the speed measurement downloads.
 */
import assert from "node:assert/strict";
import type { ServerResponse } from "node:http";
import { describe, test } from "node:test";

import { interceptVerification, standInApt } from "../support/apt-faults.ts";
import { withContainer } from "../support/docker.ts";
import {
  notFound,
  repository,
  withFakeMirror,
} from "../support/fake-mirror.ts";
import type { FakeMirror, Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import {
  CATALOG_HOSTS,
  catalogMirror,
  CHINA,
  FAR,
  FIXED,
  hostOf,
  OTHER_MIRROR,
} from "../support/mirror.ts";
import { assertExit, plainMirrorctl, snapshot } from "../support/mirrorctl.ts";

/**
 * A second mirror of the catalog. In the tests that pass it over it answers at
 * once but has no packages; in the others it downloads faster than the first.
 */
const OTHER = catalogMirror(OTHER_MIRROR);

/** How long the mirror that works takes to answer, which is longer. */
const SLOW_MS = 300;

/** What a mirror of the fake does with the requests that it gets. */
type Behavior = "works" | "lacks packages" | "is down";

/**
 * Answers for the host named in a proxied request, as each host is meant to
 * behave. The release file of a mirror that lacks packages is there, and so is
 * its index for a download, which is all that the measurements of latency and
 * speed ask for; the checks of apt before it switches find no index.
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
      const download =
        request.method === "GET" && pathname.endsWith("/Packages.xz");
      const stated =
        pathname.endsWith("/InRelease") ||
        pathname.endsWith("/project/trace/master");

      if (stated || download) {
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

/** Size of the index that the speed measurement downloads: 3 MiB. */
const INDEX_BYTES = 3 * 1024 * 1024;

/** How long a stalled index keeps the rest of its data back. */
const STALL_MS = 30_000;

/** How a host answers, in milliseconds. */
interface Host {
  /** The time before it answers anything but the index. */
  readonly answer: number;
  /**
   * The time before it sends the index, or "stalls" for an index of which it
   * sends the start at once and the rest much later, so that the download is
   * cut off by its time limit, or "fails" for a download that the host refuses.
   */
  readonly index: number | "stalls" | "fails";
  /** The hours since the mirror was last updated; now without it. */
  readonly hours?: number;
}

/**
 * Answers every host as `hosts` says, and a host that it does not name as
 * `others` says, or with "503 Service Unavailable" without it. A host that is
 * "down" gets that answer too. Every other host has the release file and the
 * index.
 */
function timed(
  hosts: Readonly<Record<string, Host | "down">>,
  others?: Host,
): Handler {
  return (request, response: ServerResponse) => {
    const { hostname, pathname } = new URL(
      request.url ?? "",
      "http://unknown.invalid",
    );
    const host = hosts[hostname] ?? others;

    if (host === undefined || host === "down") {
      response.writeHead(503).end();

      return;
    }

    const index = pathname.endsWith("/Packages.xz");

    if (index && host.index === "fails" && request.method === "GET") {
      response.writeHead(500).end();

      return;
    }

    if (index && host.index === "stalls") {
      response.writeHead(200);
      response.write(Buffer.alloc(INDEX_BYTES / 3));
      setTimeout(() => {
        response.end();
      }, STALL_MS).unref();

      return;
    }

    const delay = index
      ? typeof host.index === "number"
        ? host.index
        : 0
      : host.answer;

    setTimeout(() => {
      if (index) {
        response.writeHead(200).end(Buffer.alloc(INDEX_BYTES));
      } else {
        const age = (host.hours ?? 0) * 3_600_000;

        repository(() => new Date(Date.now() - age))(request, response);
      }
    }, delay).unref();
  };
}

/**
 * Every mirror of the catalog as `hosts` says, and as "down" those that it does
 * not name. The official hosts are not among them.
 */
function catalog(
  hosts: Readonly<Record<string, Host | "down">>,
): Record<string, Host | "down"> {
  return {
    ...Object.fromEntries(CATALOG_HOSTS.map((host) => [host, "down" as const])),
    ...hosts,
  };
}

/** A host that answers and sends the index at once. */
const QUICK: Host = { answer: 0, index: 0 };

/** A host that works, and is slower than {@link QUICK} at everything. */
const SLOWER: Host = { answer: 300, index: 1500 };

/** A quick host that was last updated a little more than eight days ago. */
const STALE: Host = { ...QUICK, hours: 193 };

/** How many times a mirror was asked for the index of the speed measurement. */
function indexRequests(mirror: FakeMirror): number {
  return mirror.requests.filter((path) => path.endsWith("/Packages.xz")).length;
}

/** The message that names the mirror that was applied. */
function done(id: string): RegExp {
  return new RegExp(`^Done: applied the configuration for ${id}\\.$`, "m");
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
            if (host === hostOf(OTHER)) {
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
                new RegExp(`^Warning: ${OTHER.id} cannot be used$`, "m"),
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
              assert.doesNotMatch(sources, new RegExp(hostOf(OTHER)));
            }),
        ),
    );

    void test(
      `${run.label}: a mirror whose trial fails is passed over for the next one`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          // Two mirrors answer, and the official hosts that stay in use.
          timed(
            catalog({ [hostOf(FIXED)]: QUICK, [hostOf(OTHER)]: QUICK }),
            QUICK,
          ),
          (mirror) =>
            withContainer(run, async (container) => {
              // Only the first trial fails.
              await standInApt(container, {
                trial: "[ -e /tmp/tried ] || { touch /tmp/tried; exit 100; }",
              });

              const result = await container.sh(
                plainMirrorctl(
                  "apply --mirror auto --yes",
                  `http_proxy=${mirror.url} `,
                ),
              );

              assertExit(result, 0);
              const [, failed] =
                /^Warning: (\S+) cannot be used$/m.exec(result.stderr) ?? [];
              const [, applied] =
                /^Done: applied the configuration for (\S+)\.$/m.exec(
                  result.stdout,
                ) ?? [];

              assert.deepEqual(
                [failed, applied].sort(),
                [FIXED.id, OTHER.id].sort(),
              );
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
          mirrors((host) =>
            host === hostOf(FIXED) || host === hostOf(OTHER)
              ? "lacks packages"
              : "is down",
          ),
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
                new RegExp(`^Warning: ${OTHER.id} cannot be used$`, "m"),
              );
              assert.match(
                result.stderr,
                /^Error: No mirror could be used \(0 more than 7 days behind, 2 not working\); the system was not changed\. Use --mirror official, or name a mirror with --mirror <id>\.$/m,
              );
              assert.equal(await snapshot(container, "/etc/apt"), original);
            }),
        ),
    );
    void test(
      `${run.label}: the mirror that downloads fastest is chosen over the one that answers first`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          timed(
            catalog({
              [hostOf(FIXED)]: { answer: 0, index: 1500 },
              [hostOf(OTHER)]: { answer: 300, index: 0 },
            }),
            QUICK,
          ),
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
                result.stdout,
                new RegExp(
                  `^Done: applied the configuration for ${OTHER.id}\\.$`,
                  "m",
                ),
              );
              const sources = await container.readFile(
                "/etc/apt/sources.list.d/debian.sources",
              );

              assert.match(
                sources,
                new RegExp(
                  `^# Managed by mirrorctl, mirror: ${OTHER.id}$`,
                  "m",
                ),
              );
            }),
        ),
    );

    // The mirror in China answers at once and sends its index at once, so that it
    // wins unless it is left out.
    void test(
      `${run.label}: a system in Taiwan does not measure mirrors in China`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          timed(
            catalog({
              [hostOf(CHINA)]: QUICK,
              [hostOf(FIXED)]: { answer: 300, index: 1500 },
            }),
            QUICK,
          ),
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
                result.stdout,
                new RegExp(
                  `^Done: applied the configuration for ${FIXED.id}\\.$`,
                  "m",
                ),
              );
              assert.deepEqual(
                mirror.requests.filter((url) => url.includes(hostOf(CHINA))),
                [],
              );
            }),
        ),
    );

    void test(
      `${run.label}: a system in Japan still measures mirrors in China`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          timed(
            catalog({
              [hostOf(CHINA)]: QUICK,
              [hostOf(FIXED)]: { answer: 300, index: 1500 },
            }),
            QUICK,
          ),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");

              const result = await container.sh(
                plainMirrorctl(
                  "apply --mirror auto --country JP --yes",
                  `http_proxy=${mirror.url} `,
                ),
              );

              assertExit(result, 0);
              assert.match(
                result.stdout,
                new RegExp(
                  `^Done: applied the configuration for ${CHINA.id}\\.$`,
                  "m",
                ),
              );
            }),
        ),
    );

    void test(
      `${run.label}: the speed measurement is limited to 12 mirrors`,
      { skip: run.skip },
      () =>
        withFakeMirror(timed({}, QUICK), (mirror) =>
          withContainer(run, async (container) => {
            await interceptVerification(container, "exit 0");

            const result = await container.sh(
              plainMirrorctl(
                "apply --mirror auto --yes",
                `http_proxy=${mirror.url} `,
              ),
            );

            assertExit(result, 0);
            assert.equal(indexRequests(mirror), 12);
          }),
        ),
    );

    // Every download is cut off by its time limit of 5 seconds, after which the
    // measurement has run for the time that it waits for, so one batch of four
    // is the most that it starts.
    void test(
      `${run.label}: the speed measurement stops when one mirror is measured and the time is up`,
      { skip: run.skip },
      () =>
        withFakeMirror(timed({}, { answer: 0, index: "stalls" }), (mirror) =>
          withContainer(run, async (container) => {
            await interceptVerification(container, "exit 0");

            const result = await container.sh(
              plainMirrorctl(
                "apply --mirror auto --yes",
                `http_proxy=${mirror.url} `,
              ),
            );

            assertExit(result, 0);
            const measured = indexRequests(mirror);

            assert.ok(
              measured > 0 && measured < 12,
              `${String(measured)} mirrors were measured`,
            );
          }),
        ),
    );

    // Every other mirror of the catalog keeps its answers back for 20 seconds, and
    // a check of latency waits 6 seconds for one at most. The mirrors that
    // answer are spread over the list, so that some of them are among those that
    // are asked first.
    void test(
      `${run.label}: the check of latency does not wait for mirrors that are slow once one has answered`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          timed(
            Object.fromEntries(
              CATALOG_HOSTS.filter((_host, index) => index % 2 === 0).map(
                (host) => [host, { answer: 20_000, index: 0 }],
              ),
            ),
            QUICK,
          ),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");

              const started = Date.now();
              const result = await container.sh(
                plainMirrorctl(
                  "apply --mirror auto --yes",
                  `http_proxy=${mirror.url} `,
                ),
              );
              const seconds = (Date.now() - started) / 1000;

              assertExit(result, 0);
              assert.match(
                result.stdout,
                /^Done: applied the configuration for /m,
              );
              assert.ok(seconds < 5, `the run took ${String(seconds)} seconds`);
            }),
        ),
    );

    // Each case has a slow current mirror, so that a quicker one would win on
    // speed alone. Hosts outside the catalog, the official one among them,
    // answer at once.
    const passedOver = [
      {
        behind: 73,
        measured: true,
        which: "3 days behind comes after a current one",
      },
      {
        behind: 193,
        measured: false,
        which: "8 days behind is not measured or chosen",
      },
    ];

    for (const { behind, measured, which } of passedOver) {
      void test(
        `${run.label}: a quicker mirror ${which}`,
        { skip: run.skip },
        () =>
          withFakeMirror(
            timed(
              catalog({
                [hostOf(FIXED)]: SLOWER,
                [hostOf(OTHER)]: { ...QUICK, hours: behind },
              }),
              QUICK,
            ),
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
                assert.match(result.stdout, done(FIXED.id));
                assert.equal(
                  mirror.requests.some(
                    (url) =>
                      url.includes(hostOf(OTHER)) &&
                      url.endsWith("/Packages.xz"),
                  ),
                  measured,
                );
              }),
          ),
      );
    }

    void test(
      `${run.label}: a mirror farther away is chosen when every nearby one is behind`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          timed(
            catalog({
              [hostOf(FIXED)]: STALE,
              [hostOf(OTHER)]: STALE,
              [hostOf(FAR)]: QUICK,
            }),
            QUICK,
          ),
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
              assert.match(result.stdout, done(FAR.id));
            }),
        ),
    );

    void test(
      `${run.label}: when every mirror is too far behind the system stays as it was`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          timed(
            catalog({ [hostOf(FIXED)]: STALE, [hostOf(OTHER)]: STALE }),
            QUICK,
          ),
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
                /^Error: No mirror could be used \(2 more than 7 days behind, 0 not working\)/m,
              );
              assert.equal(await snapshot(container, "/etc/apt"), original);
            }),
        ),
    );

    // Without an answer of the official source, the newest mirror stands for it.
    void test(
      `${run.label}: a stale mirror is not chosen when the official source does not answer`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          timed(catalog({ [hostOf(FIXED)]: SLOWER, [hostOf(OTHER)]: STALE })),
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
              assert.match(result.stdout, done(FIXED.id));
              assert.match(result.stderr, /compared with the newest one$/m);
            }),
        ),
    );

    // A measurement can fail for a reason that does not hold for the switch,
    // such as a name that takes long to resolve once.
    void test(
      `${run.label}: a mirror whose speed cannot be measured is still tried`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          timed({ [hostOf(FIXED)]: { answer: 0, index: "fails" } }),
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
              assert.match(result.stdout, done(FIXED.id));
            }),
        ),
    );
  }
});
