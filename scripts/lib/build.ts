/**
 * Assembles the single-file `mirrorctl.sh` from the sources in `src/` and the
 * data in `data/`. Used by the build entry point and by the test runner.
 */
import { createHash } from "node:crypto";
import {
  chmod,
  mkdir,
  readdir,
  readFile,
  rename,
  writeFile,
} from "node:fs/promises";
import path from "node:path";

import { capture, isAvailable } from "./process.ts";

/** Absolute path of the repository root. */
export const REPOSITORY_ROOT = path.resolve(import.meta.dirname, "..", "..");

/** Result of a successful build. */
export interface BuildResult {
  readonly scriptPath: string;
  readonly checksumPath: string;
  readonly sha256: string;
  /** Checks that could not run because their tool is not installed. */
  readonly skippedChecks: readonly string[];
}

// Directories are concatenated in this order. Within a directory the order does
// not matter, because the files only define functions and variables.
const SOURCE_DIRECTORIES = ["lib", "core", "distros", "backends"];

const SHELL_DIRECTIVE = /^# shellcheck shell=bash\r?\n/m;

// Everything from this line of the header to the end of the script is wrapped in
// one compound command, which Bash reads to its end before it runs any of it. A
// download that was cut off therefore does nothing.
const BODY_START = /^set -Eeuo pipefail$/m;
const BODY_OPENING = `# All that follows is one command, so a cut-off download does nothing.
{
`;

async function readText(file: string): Promise<string> {
  const text = await readFile(file, "utf8");

  // Checkouts on Windows may carry CRLF endings, which Bash cannot run.
  return text.replaceAll("\r\n", "\n");
}

async function listFiles(
  directory: string,
  extension: string,
): Promise<string[]> {
  const entries = await readdir(directory, { withFileTypes: true });

  return entries
    .filter((entry) => entry.isFile() && entry.name.endsWith(extension))
    .map((entry) => path.join(directory, entry.name))
    .sort();
}

/** Returns the version in package.json, which the built script reports. */
export async function readVersion(): Promise<string> {
  const manifest: unknown = JSON.parse(
    await readText(path.join(REPOSITORY_ROOT, "package.json")),
  );

  if (
    typeof manifest !== "object" ||
    manifest === null ||
    !("version" in manifest) ||
    typeof manifest.version !== "string" ||
    !/^\d+\.\d+\.\d+(-[0-9A-Za-z.]+)?$/.test(manifest.version)
  ) {
    throw new Error('package.json has no valid "version" field');
  }

  return manifest.version;
}

/**
 * Joins the lines that a Bash data file continues with a backslash, so that each
 * call takes one line. Throws when the last line asks to be continued.
 */
export function joinContinuations(text: string): string {
  const lines: string[] = [];
  let call = "";

  for (const line of text.split("\n")) {
    const part = call === "" ? line : line.trimStart();

    // A comment runs to the end of its line, whatever that ends with.
    if (!/^\s*#/.test(call + part) && part.endsWith("\\")) {
      call += `${part.slice(0, -1).trimEnd()} `;
      continue;
    }

    lines.push(call + part);
    call = "";
  }

  if (call !== "") {
    throw new Error(`A data file ends in a continued line: ${call}`);
  }

  return lines.join("\n");
}

/**
 * Returns a file under `data/` as the built script carries it. The sources wrap
 * long calls for reading and for diffs; the build joins them to save lines.
 */
export async function readData(file: string): Promise<string> {
  const text = await readText(path.join(REPOSITORY_ROOT, "data", file));

  return joinContinuations(text.trimEnd());
}

/** Returns the files of the mirror catalog, relative to `data/`. */
export async function listCatalogFiles(): Promise<string[]> {
  const files = await listFiles(
    path.join(REPOSITORY_ROOT, "data", "mirrors"),
    ".conf",
  );

  return files.map((file) => path.join("mirrors", path.basename(file)));
}

/**
 * Wraps the lines of the data files in Bash functions, so that the data travels
 * inside the script and nothing has to be read at run time.
 */
async function embedData(): Promise<string> {
  const catalog = await Promise.all((await listCatalogFiles()).map(readData));
  const [regions, timeZones] = await Promise.all([
    readData("regions.conf"),
    readData("time-zones.conf"),
  ]);

  return [
    "# Registers the mirror catalog and the regions (data/mirrors/ and",
    "# data/regions.conf).",
    "mc_data_mirrors() {",
    ...catalog,
    regions,
    "}",
    "",
    "# Prints the countries and time zones (data/time-zones.conf).",
    "mc_data_time_zones() {",
    "  cat <<'MC_DATA_END'",
    timeZones,
    "MC_DATA_END",
    "}",
    "",
  ].join("\n");
}

/** Returns the complete text of the distributable script. */
async function assemble(): Promise<string> {
  const sourceRoot = path.join(REPOSITORY_ROOT, "src");
  const header = await readText(path.join(sourceRoot, "header.sh"));

  if (!BODY_START.test(header)) {
    throw new Error('src/header.sh has no "set -Eeuo pipefail" line');
  }

  const parts = [header.replace(BODY_START, `${BODY_OPENING}$&`)];

  for (const directory of SOURCE_DIRECTORIES) {
    for (const file of await listFiles(
      path.join(sourceRoot, directory),
      ".sh",
    )) {
      parts.push((await readText(file)).replace(SHELL_DIRECTIVE, ""));
    }
  }

  parts.push(await embedData());
  const main = await readText(path.join(sourceRoot, "main.sh"));

  parts.push(main.replace(SHELL_DIRECTIVE, ""), "}");
  const script = parts.map((part) => `${part.trimEnd()}\n`).join("\n");

  return script.replaceAll("@VERSION@", await readVersion());
}

/** Runs the syntax and lint checks that the machine supports. */
async function check(scriptPath: string): Promise<string[]> {
  const checks: readonly (readonly [string, readonly string[]])[] = [
    ["bash", ["-n", scriptPath]],
    // Backend and distribution functions are called by name (backend_apt_plan),
    // which ShellCheck cannot follow in the assembled script.
    ["shellcheck", ["--exclude=SC2329", scriptPath]],
  ];
  const skipped: string[] = [];

  for (const [command, args] of checks) {
    if (!(await isAvailable(command))) {
      skipped.push(command);
      continue;
    }

    const result = await capture(command, args);

    if (result.code !== 0) {
      throw new Error(
        `${command} rejected the built script:\n${result.stdout}${result.stderr}`,
      );
    }
  }

  return skipped;
}

/**
 * Builds `mirrorctl.sh` and its SHA-256 file into a directory.
 *
 * The script is checked before it replaces an earlier build, so a failed build
 * leaves the previous output in place.
 */
export async function build(
  outputDirectory: string = path.join(REPOSITORY_ROOT, "dist"),
): Promise<BuildResult> {
  const text = await assemble();

  await mkdir(outputDirectory, { recursive: true });
  const scriptPath = path.join(outputDirectory, "mirrorctl.sh");
  const draftPath = `${scriptPath}.draft`;

  await writeFile(draftPath, text);
  const skippedChecks = await check(draftPath);

  await chmod(draftPath, 0o755);
  await rename(draftPath, scriptPath);
  const sha256 = createHash("sha256").update(text).digest("hex");
  const checksumPath = `${scriptPath}.sha256`;

  await writeFile(checksumPath, `${sha256}  mirrorctl.sh\n`);

  return { scriptPath, checksumPath, sha256, skippedChecks };
}
