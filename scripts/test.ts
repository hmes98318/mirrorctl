/**
 * Builds mirrorctl and runs the container tests with Node's test runner.
 *
 * Usage:
 *   npm test -- [options] [test files...]
 *   node scripts/test.ts [options] [test files...]
 *
 * Options:
 *   --seam <name>        fixtures, e2e, or faults (repeatable; default: all).
 *   --distro <name>      Only releases of this distribution, e.g. debian (repeatable).
 *   --case <id>          Only this release, e.g. debian-13 (repeatable).
 *   --platform <name>    linux/amd64 or linux/arm64 (repeatable; default: host).
 *   --all-platforms      Run on both platforms.
 *   --concurrency <n>    Containers running at the same time per file (default: 4).
 *   --pull               Make the missing images of the selection first: pull the
 *                        official ones, build the test images (see test-images).
 *   --require-images     Fail when an image of the selection is missing.
 *   --list               Show the selected releases and whether images exist.
 *   --no-build           Test the existing build in dist/.
 *   -h, --help           Show this help.
 *
 * Releases whose image is missing are reported as skipped, unless
 * --require-images is given. Test containers are started with `--rm`; leftovers
 * of this run are removed when the run ends.
 */
import { randomUUID } from "node:crypto";
import { parseArgs } from "node:util";

import { CONTAINER_LABEL } from "../tests/support/docker.ts";
import { build, REPOSITORY_ROOT } from "./lib/build.ts";
import {
  listImages,
  prepareImages,
  requireImages,
  requireKnown,
  select,
  SELECTION_HELP,
  SELECTION_OPTIONS,
} from "./lib/images.ts";
import type { Selection } from "./lib/images.ts";
import { capture, runAttached } from "./lib/process.ts";
import { fail, resetColors, step, success, warn } from "./lib/terminal.ts";

const HELP = `Usage: npm test -- [options] [test files...]

Options:
  --seam <name>        fixtures, e2e, or faults (repeatable; default: all)
${SELECTION_HELP}
  --concurrency <n>    containers running at the same time per file (default: 4)
  --pull               make the missing images of the selection first
  --require-images     fail when an image of the selection is missing
  --list               show the selected releases and whether images exist
  --no-build           test the existing build in dist/
  -h, --help           show this help
`;

const SEAMS = ["fixtures", "e2e", "faults"];

function parseCommandLine() {
  return parseArgs({
    allowPositionals: true,
    options: {
      ...SELECTION_OPTIONS,
      seam: { type: "string", multiple: true, default: [] },
      concurrency: { type: "string", default: "4" },
      pull: { type: "boolean", default: false },
      "require-images": { type: "boolean", default: false },
      list: { type: "boolean", default: false },
      "no-build": { type: "boolean", default: false },
      help: { type: "boolean", short: "h", default: false },
    },
  });
}

type Options = ReturnType<typeof parseCommandLine>["values"];

async function removeLeftovers(runId: string): Promise<void> {
  const filter = `label=${CONTAINER_LABEL}=${runId}`;
  const listed = await capture("docker", [
    "ps",
    "--all",
    "--quiet",
    "--filter",
    filter,
  ]);
  const ids = listed.stdout.split("\n").filter((id) => id !== "");

  if (ids.length > 0) {
    warn(`Removing ${String(ids.length)} leftover test container(s)`);
    await capture("docker", ["rm", "--force", ...ids]);
  }
}

async function runTests(
  options: Options,
  selection: Selection,
  files: readonly string[],
): Promise<number> {
  const seams = options.seam.length > 0 ? options.seam : SEAMS;
  const patterns =
    files.length > 0
      ? files
      : seams.map((seam) => `tests/${seam}/**/*.test.ts`);
  const runId = randomUUID();
  const environment: NodeJS.ProcessEnv = {
    ...process.env,
    ["MC_TEST_RUN_ID"]: runId,
    ["MC_TEST_CASES"]: selection.cases.map((entry) => entry.id).join(","),
    ["MC_TEST_PLATFORMS"]: selection.platforms.join(","),
    ["MC_TEST_CONCURRENCY"]: options.concurrency,
  };
  // Ctrl+C reaches the test processes too; wait for them, then clean up.
  const ignoreInterrupt = (): void => undefined;

  process.on("SIGINT", ignoreInterrupt);

  try {
    return await runAttached(
      process.execPath,
      ["--test", "--test-reporter=spec", "--test-concurrency=2", ...patterns],
      environment,
    );
  } finally {
    resetColors();
    await removeLeftovers(runId);
    process.off("SIGINT", ignoreInterrupt);
  }
}

async function main(): Promise<number> {
  const { values, positionals } = parseCommandLine();

  if (values.help) {
    process.stdout.write(HELP);

    return 0;
  }

  process.chdir(REPOSITORY_ROOT);
  requireKnown("seam", values.seam, SEAMS);
  const selection = select(values);

  if (values.pull) {
    await prepareImages(selection, { rebuild: false, noCache: false });
  }

  if (values.list) {
    await listImages(selection);

    return 0;
  }

  if (values["require-images"]) {
    await requireImages(selection);
  }

  if (!values["no-build"]) {
    step("Building mirrorctl.sh");
    const result = await build();

    for (const tool of result.skippedChecks) {
      warn(`${tool} is not installed, so its check was skipped`);
    }
  }

  step(`Running tests for ${selection.platforms.join(", ")}`);
  const code = await runTests(values, selection, positionals);

  if (code === 0) {
    success("All selected tests passed");
  } else {
    fail("Some tests failed");
  }

  return code;
}

try {
  process.exitCode = await main();
} catch (error: unknown) {
  resetColors();
  fail(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
}
