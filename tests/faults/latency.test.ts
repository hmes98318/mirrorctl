/**
 * Failure seam for the latency check: the real download tools of three
 * releases, with a fake mirror as their HTTP proxy that stands in for every
 * mirror of the list.
 *
 * BusyBox wget cannot send HEAD, so it is expected to ask for one byte instead.
 * Whatever the tool, mirrorctl names itself. Like some public mirrors, the fake
 * one turns clients that call themselves wget away. A server inside the
 * container stands in for mirrors that never finish the TLS handshake.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { readVersion } from "../../scripts/lib/build.ts";
import { WITHOUT_CURL } from "../support/curl.ts";
import { withContainer } from "../support/docker.ts";
import { refusingWget, withFakeMirror } from "../support/fake-mirror.ts";
import type { Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import type { TestRun } from "../support/matrix.ts";
import { TAIWAN } from "../support/mirror.ts";
import { assertExit, plainMirrorctl } from "../support/mirrorctl.ts";

interface Case {
  readonly run: TestRun;
  /** Name of the download tool that the image brings, or is left after the setup. */
  readonly tool: string;
  /** Method of the requests, followed by the range that they ask for. */
  readonly request: string;
  /** A mirror that answers with a server error, as [id, host]. */
  readonly broken: readonly [string, string];
  /** A mirror that never answers, as [id, host]. */
  readonly silent: readonly [string, string];
}

/** The name that mirrorctl gives servers. */
const AGENT = `mirrorctl/${await readVersion()}`;

const TUNA = ["tuna", "mirrors.tuna.tsinghua.edu.cn"] as const;
const NCHC = ["nchc", "free.nchc.org.tw"] as const;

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
  ...(await cases(
    "debian",
    "debian-13",
    { tool: "GNU wget", request: "HEAD", broken: NCHC, silent: TUNA },
    WITHOUT_CURL,
  )),
  ...(await cases("rocky", "rocky-9", {
    tool: "curl",
    request: "HEAD",
    broken: NCHC,
    silent: ["riken", "ftp.riken.jp"],
  })),
  ...(await cases("alpine", "alpine-3.23", {
    tool: "BusyBox wget",
    request: "GET bytes=0-0",
    broken: ["nycu", "linux.cs.nycu.edu.tw"],
    silent: TUNA,
  })),
];

/** What the fake mirror saw. */
interface Traffic {
  readonly requests: Set<string>;
  /** Names that the clients gave themselves. */
  readonly agents: Set<string | undefined>;
  /** Requests that were waiting for an answer at the same time, at most. */
  peak: number;
}

/**
 * Answers for the host named in a proxied request. Every host but the silent one
 * answers after half a second, so that requests in flight pile up.
 */
function mirrors(
  statuses: ReadonlyMap<string, number>,
  silent: string,
  traffic: Traffic,
): Handler {
  let waiting = 0;

  return (request, response) => {
    const { hostname } = new URL(request.url ?? "", "http://unknown.invalid");

    traffic.agents.add(request.headers["user-agent"]);
    traffic.requests.add(
      [request.method, request.headers.range].filter(Boolean).join(" "),
    );

    if (hostname === silent) {
      return;
    }

    waiting++;
    traffic.peak = Math.max(traffic.peak, waiting);
    setTimeout(() => {
      waiting--;
      response.writeHead(statuses.get(hostname) ?? 200).end();
    }, 500);
  };
}

void describe("latency check", { concurrency: concurrency() }, () => {
  for (const { run, tool, request, broken, silent } of CASES) {
    void test(
      `${run.label}: ${tool} checks many mirrors at once and tells them apart`,
      { skip: run.skip },
      () => {
        const traffic: Traffic = {
          requests: new Set(),
          agents: new Set(),
          peak: 0,
        };
        const statuses = new Map([
          ["mirrors.ustc.edu.cn", 404],
          [broken[1], 503],
        ]);
        const handler = refusingWget(mirrors(statuses, silent[1], traffic));

        return withFakeMirror(handler, (proxy) =>
          withContainer(run, async (container) => {
            const result = await container.sh(
              plainMirrorctl("list --all", `http_proxy=${proxy.url} `),
            );

            assertExit(result, 0);
            assert.match(
              result.stdout,
              new RegExp(`^ {2}${TAIWAN.id} +${TAIWAN.country} +\\d+ ms `, "m"),
            );
            assert.match(result.stdout, /^ {2}ustc +CN +missing /m);
            assert.match(
              result.stdout,
              new RegExp(`^ {2}${broken[0]} +\\S+ +HTTP 503 `, "m"),
            );
            assert.match(
              result.stdout,
              new RegExp(`^ {2}${silent[0]} +\\S+ +\\* `, "m"),
            );
            assert.deepEqual([...traffic.requests], [request]);
            assert.deepEqual([...traffic.agents], [AGENT]);
            assert.ok(
              traffic.peak >= 16 && traffic.peak <= 32,
              `${String(traffic.peak)} requests at the same time`,
            );
          }),
        );
      },
    );
  }
});

/**
 * Resolves every mirror of the list to the container itself, where a server
 * accepts connections to the HTTPS port and never says a word.
 */
const STALL_EVERY_MIRROR =
  "sed -n 's#^mirror .* https://\\([^ /]*\\).*#127.0.0.1 \\1#p' " +
  "/mirrorctl/mirrorctl.sh >>/etc/hosts && " +
  "{ nc -lk -p 443 -e sleep 300 >/dev/null 2>&1 & } && sleep 1";

void describe("stalled handshake", { concurrency: concurrency() }, async () => {
  for (const run of await runsFor("alpine", ["alpine-3.23"])) {
    void test(
      `${run.label}: mirrors that stall the TLS handshake do not hold up BusyBox wget`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(STALL_EVERY_MIRROR);

          const result = await container.sh(
            "timeout 90 bash /mirrorctl/mirrorctl.sh list --country HK",
          );

          assertExit(result, 0);
          assert.match(result.stdout, /^ {2}xtom-hk +HK +\* /m);
        }),
    );
  }
});
