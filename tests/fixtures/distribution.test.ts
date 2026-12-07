/**
 * Fixture seam for the way the script is delivered: downloaded and piped into
 * Bash, possibly cut off halfway.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { assertExit, mirrorctl, snapshot } from "../support/mirrorctl.ts";
import { runOnTerminal } from "../support/terminal.ts";

const hosts = [
  ...(await runsFor("debian", ["debian-13"])),
  // The oldest Bash among the supported releases.
  ...(await runsFor("centos", ["centos-7"])),
];

void describe("piped script", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    void test(
      `${run.label}: the script runs from standard input`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await container.sh(
            "cat /mirrorctl/mirrorctl.sh | bash -s -- status --root /roots/debian-12-installer",
          );

          assertExit(result, 0);
          assert.match(result.stdout, /^System: Debian GNU\/Linux 12/);
        }),
    );

    void test(
      `${run.label}: the piped script takes menu answers from the terminal`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          // The documented one-line command: the script arrives on standard
          // input, so the keys have to come from the terminal.
          const session = await runOnTerminal(
            container,
            "cat /mirrorctl/mirrorctl.sh | bash",
            [{ see: /Switch back to the official sources/, type: "q" }],
          );

          assert.equal(session.code, 0, session.screen);
        }),
    );

    void test(
      `${run.label}: the script reports its version`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(container, "--version");

          assertExit(result, 0);
          assert.match(result.stdout, /^mirrorctl \d+\.\d+\.\d+$/m);
        }),
    );

    void test(
      `${run.label}: a cut-off download changes nothing`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, "/etc/apt");

          // Cut inside the code, right before the call, and inside the call.
          const output = await container.mustSh(
            'file=/mirrorctl/mirrorctl.sh; size=$(wc -c <"$file"); ' +
              "for length in 100 $((size / 4)) $((size / 2)) $((size - 40)) $((size - 20)) $((size - 3)); do " +
              'head -c "$length" "$file" | bash -s -- apply --reset --yes 2>/dev/null; ' +
              "done; true",
          );

          assert.equal(output, "");
          assert.equal(await snapshot(container, "/etc/apt"), original);
        }),
    );
  }
});
