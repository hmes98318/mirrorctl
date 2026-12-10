/**
 * Prepares the container images of the tests, so that `npm test` finds them.
 *
 * Usage:
 *   npm run test-images -- [options]
 *   node scripts/test-images.ts [options]
 *
 * The official image of every release is pulled when it is missing. For the
 * releases whose official image lacks software that mirrorctl needs (Debian,
 * Ubuntu, Alpine, Arch Linux) an image named
 * `mirrorctl-test/<release>:<architecture>` is built from it with the Dockerfile
 * under `tests/images/`, which adds that software. Building again reuses the
 * cache, so it is quick when nothing changed.
 *
 * Options:
 *   --distro <name>      Only releases of this distribution, e.g. debian (repeatable).
 *   --case <id>          Only this release, e.g. debian-13 (repeatable).
 *   --platform <name>    linux/amd64 or linux/arm64 (repeatable; default: host).
 *   --all-platforms      Both platforms.
 *   --no-cache           Build without the cache, to take the newest packages.
 *   --list               Show the images and whether they exist.
 *   -h, --help           Show this help.
 */
import { parseArgs } from "node:util";

import { REPOSITORY_ROOT } from "./lib/build.ts";
import {
  listImages,
  prepareImages,
  requireImages,
  select,
  SELECTION_HELP,
  SELECTION_OPTIONS,
} from "./lib/images.ts";
import { fail, resetColors, success } from "./lib/terminal.ts";

const HELP = `Usage: npm run test-images -- [options]

Pulls the official images that the tests start from, and builds the test images
that are derived from the minimal ones, named mirrorctl-test/<release>:<arch>.

Options:
${SELECTION_HELP}
  --no-cache           build without the cache, to take the newest packages
  --list               show the images and whether they exist
  -h, --help           show this help
`;

async function main(): Promise<void> {
  const { values } = parseArgs({
    options: {
      ...SELECTION_OPTIONS,
      "no-cache": { type: "boolean", default: false },
      list: { type: "boolean", default: false },
      help: { type: "boolean", short: "h", default: false },
    },
  });

  if (values.help) {
    process.stdout.write(HELP);

    return;
  }

  process.chdir(REPOSITORY_ROOT);
  const selection = select(values);

  if (values.list) {
    await listImages(selection);

    return;
  }

  await prepareImages(selection, {
    rebuild: true,
    noCache: values["no-cache"],
  });
  await requireImages(selection);
  success("The images are ready");
}

try {
  await main();
} catch (error: unknown) {
  resetColors();
  fail(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
}
