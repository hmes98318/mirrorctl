/**
 * Builds the distributable single-file script.
 *
 * Usage:
 *   npm run build -- [options]
 *   node scripts/build.ts [options]
 *
 * Options:
 *   --out <dir>   Output directory (default: dist).
 *   -h, --help    Show this help.
 *
 * The output is `mirrorctl.sh` and `mirrorctl.sh.sha256`. The script is checked
 * with `bash -n` and ShellCheck when they are installed.
 */
import path from "node:path";
import { parseArgs } from "node:util";

import { build, REPOSITORY_ROOT } from "./lib/build.ts";
import { dim, fail, step, success, warn } from "./lib/terminal.ts";

const HELP = `Usage: npm run build -- [options]

Options:
  --out <dir>   Output directory (default: dist).
  -h, --help    Show this help.
`;

async function main(): Promise<void> {
  const { values } = parseArgs({
    options: {
      out: { type: "string", default: path.join(REPOSITORY_ROOT, "dist") },
      help: { type: "boolean", short: "h", default: false },
    },
  });

  if (values.help) {
    process.stdout.write(HELP);

    return;
  }

  step("Building mirrorctl.sh");
  const result = await build(path.resolve(values.out));

  for (const tool of result.skippedChecks) {
    warn(`${tool} is not installed, so its check was skipped`);
  }

  success(`Built ${path.relative(process.cwd(), result.scriptPath)}`);
  process.stdout.write(`${dim(`sha256 ${result.sha256}`)}\n`);
}

try {
  await main();
} catch (error: unknown) {
  fail(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
}
