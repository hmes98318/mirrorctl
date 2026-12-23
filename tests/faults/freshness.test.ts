/**
 * Failure seam for the age of mirrors: a fake mirror, the HTTP proxy of the
 * container, stands in for every mirror of the list and for the official
 * sources, and states when each of them was last updated.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { quickFor, withFakeMirror } from "../support/fake-mirror.ts";
import type { Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import type { TestRun } from "../support/matrix.ts";
import { TAIWAN, hostOf, literal } from "../support/mirror.ts";
import {
  PLAIN_SCRIPT,
  WRITE_PLAIN_SCRIPT,
  assertExit,
} from "../support/mirrorctl.ts";

/** The hours since each address was updated. */
type Age = (url: string) => number;

/**
 * Serves every file that is asked for. A file that states a time, in whichever
 * form, states the one that the age of its address gives.
 */
function aged(age: Age): Handler {
  const started = Date.now();

  return (request, response) => {
    const url = request.url ?? "";
    const time = new Date(started - age(url) * 3_600_000);
    const seconds = String(Math.floor(time.getTime() / 1000));
    let body = `Date: ${time.toUTCString()}\n`;

    if (url.endsWith("/project/trace/master")) {
      body = `${time.toUTCString()}\n`;
    } else if (url.endsWith("/repodata/repomd.xml")) {
      body = `<repomd>\n<data type="primary">\n<location href="repodata/primary.xml.gz"/>\n<timestamp>${seconds}</timestamp>\n</data>\n</repomd>\n`;
    }

    response.writeHead(200).end(request.method === "HEAD" ? "" : body);
  };
}

/**
 * Runs the speed test for Taiwan with every address reached through the fake
 * mirror, the official source included, which is asked over HTTP for that.
 */
function speedTest(
  run: TestRun,
  handler: Handler,
  body: (output: { stdout: string; stderr: string }) => void,
): Promise<void> {
  return withFakeMirror(handler, (proxy) =>
    withContainer(run, async (container) => {
      await container.mustSh(
        `${WRITE_PLAIN_SCRIPT} && sed -i 's#=https://dl.rockylinux.org/#=http://dl.rockylinux.org/#' ${PLAIN_SCRIPT}`,
      );

      const result = await container.sh(
        `http_proxy=${proxy.url} https_proxy=${proxy.url} bash ${PLAIN_SCRIPT} test --country TW`,
      );

      assertExit(result, 0);
      body(result);
    }),
  );
}

const TAIWAN_HOST = new RegExp(`//${literal(hostOf(TAIWAN))}/`);

/** The row of the result table of a mirror in Taiwan with the given status. */
function row(status: string): RegExp {
  return new RegExp(`^${TAIWAN.id} +TW +.* ${status}$`, "m");
}

/** A status of any mirror. */
function anyRow(status: string): RegExp {
  return new RegExp(`^[a-z0-9-]+ +(?:[A-Z]{2}|--) +.* ${status}$`, "m");
}

const debian13 = await runsFor("debian", ["debian-13"]);
const ubuntu = await runsFor("ubuntu", ["ubuntu-24.04"]);
const rocky = await runsFor("rocky", ["rocky-9"]);

void describe("age of mirrors", { concurrency: concurrency() }, () => {
  for (const run of debian13) {
    void test(
      `${run.label}: test says how many days a mirror is behind`,
      { skip: run.skip },
      () => {
        const age: Age = (url) =>
          url.startsWith("http://deb.debian.org/") ||
          !url.endsWith("/project/trace/master")
            ? 0
            : 73;

        return speedTest(run, aged(age), ({ stdout }) => {
          assert.match(stdout, /^MIRROR +CC +SPEED +UPDATED +STATUS *$/m);
          assert.match(stdout, anyRow("! behind 3d"));
          assert.doesNotMatch(stdout, anyRow("✓ current"));
        });
      },
    );

    void test(
      `${run.label}: test compares with the newest mirror when the official source does not answer`,
      { skip: run.skip },
      () => {
        const age: Age = (url) => (TAIWAN_HOST.test(url) ? 241 : 0);
        const served = aged(age);

        const withoutOfficial: Handler = (request, response) => {
          if (request.url?.startsWith("http://deb.debian.org/") === true) {
            response.writeHead(503).end();

            return;
          }

          served(request, response);
        };

        return speedTest(
          run,
          quickFor(TAIWAN_HOST, withoutOfficial),
          ({ stdout, stderr }) => {
            assert.match(stderr, /compared with the newest one$/m);
            assert.match(stdout, row("✗ behind 10d"));
            assert.match(stdout, anyRow("✓ current"));
          },
        );
      },
    );
  }

  // The release of Ubuntu itself never changes again, so it cannot tell.
  for (const run of ubuntu) {
    void test(
      `${run.label}: test does not call a mirror with old updates current`,
      { skip: run.skip },
      () => {
        const age: Age = (url) =>
          /^http:\/\/(archive|ports)\.ubuntu\.com\//.test(url) ||
          !url.includes("/dists/noble-updates/")
            ? 0
            : 361;

        return speedTest(run, aged(age), ({ stdout }) => {
          assert.match(stdout, anyRow("✗ behind 15d"));
          assert.doesNotMatch(stdout, anyRow("✓ current"));
        });
      },
    );
  }

  // Rocky Linux publishes now and then, so a mirror gets a day to take over a
  // new publication before the whole time since the last one counts against it.
  const renewed = [
    { official: 1, mirrored: 73, status: "✓ current" },
    { official: 48, mirrored: 121, status: "! behind 3d" },
  ];

  for (const run of rocky) {
    for (const { official, mirrored, status } of renewed) {
      void test(
        `${run.label}: a mirror ${String(mirrored)} hours old is ${status} when the official source published ${String(official)} hours ago`,
        { skip: run.skip },
        () => {
          const age: Age = (url) => {
            if (!url.includes("/AppStream/")) {
              return 0;
            }

            return url.startsWith("http://dl.rockylinux.org/")
              ? official
              : mirrored;
          };

          return speedTest(run, aged(age), ({ stdout }) => {
            assert.match(stdout, anyRow(status));
          });
        },
      );
    }
  }
});
