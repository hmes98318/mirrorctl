/**
 * End-to-end seam for the latency check: releases with different download
 * tools ask real public mirrors.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";

const CASES = [
  // The oldest Bash among the supported releases, with curl. No mirror in Taiwan
  // carries the ended release.
  ...(await runsFor("centos", ["centos-7"])).map((run) => ({
    run,
    country: "CN",
    mirror: "(tuna|aliyun|nju)",
  })),
  // BusyBox wget over HTTPS, which some of these mirrors would turn away.
  ...(await runsFor("alpine", ["alpine-3.23"])).map((run) => ({
    run,
    country: "CN",
    mirror: "(tuna|ustc|bfsu)",
  })),
];

void describe("latency of real mirrors", { concurrency: concurrency() }, () => {
  for (const { run, country, mirror } of CASES) {
    void test(
      `${run.label}: list shows how long the mirrors of a country take`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `list --country ${country}`,
          );

          assertExit(result, 0);
          assert.match(
            result.stdout,
            new RegExp(`^ {2}${mirror} +${country} +\\d+ ms `, "m"),
          );
        }),
    );
  }
});
