/**
 * Prepares a release of mirrorctl: sets the version, commits it, and tags the
 * commit. Pushing the tag starts the CI workflow, which builds and tests the
 * script and publishes the GitHub Release that users download.
 *
 * Usage:
 *   npm run release -- <version> [options]
 *   npm run release -- --check <tag>
 *   node scripts/release.ts ...
 *
 * Arguments:
 *   <version>      Version to release, such as 0.2.0.
 *
 * Options:
 *   --dry-run      Check the preconditions and show what would change.
 *   --check <tag>  Verify that the tag names the version in package.json.
 *   -h, --help     Show this help.
 *
 * A release needs a clean working tree. It writes the version to package.json
 * and package-lock.json, commits them, and creates an annotated tag. Nothing is
 * pushed.
 */
import { readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { parseArgs } from "node:util";

import { readVersion, REPOSITORY_ROOT } from "./lib/build.ts";
import { capture, runAttached } from "./lib/process.ts";
import { dim, fail, step, success } from "./lib/terminal.ts";

const HELP = `Usage: npm run release -- <version> [options]
       npm run release -- --check <tag>

Options:
  --dry-run      check the preconditions and show what would change
  --check <tag>  verify that the tag names the version in package.json
  -h, --help     show this help
`;

/** Every file that a release writes, relative to the repository root. */
const RELEASE_FILES = ["package.json", "package-lock.json"];

const VERSION = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;

type JsonObject = Record<string, unknown>;

function isObject(value: unknown): value is JsonObject {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function inRepository(file: string): string {
  return path.join(REPOSITORY_ROOT, file);
}

async function git(...args: string[]): Promise<string> {
  const result = await capture("git", ["-C", REPOSITORY_ROOT, ...args]);

  if (result.code !== 0) {
    throw new Error(`git ${args.join(" ")} failed:\n${result.stderr}`);
  }

  return result.stdout.trim();
}

/** Runs git on the terminal, where hooks and signing may ask questions. */
async function gitOnTerminal(...args: string[]): Promise<void> {
  const code = await runAttached("git", ["-C", REPOSITORY_ROOT, ...args]);

  if (code !== 0) {
    throw new Error(`git ${args.join(" ")} failed`);
  }
}

/**
 * Throws unless the version can be released now.
 *
 * Untracked files count as changes, so that the tag marks the tested sources
 * and nothing that exists only on this machine.
 */
async function checkPreconditions(version: string): Promise<void> {
  if (!VERSION.test(version)) {
    throw new Error(`"${version}" is not a version such as 0.2.0`);
  }

  if ((await git("status", "--porcelain")) !== "") {
    throw new Error(
      "The working tree has changes; commit or remove them first",
    );
  }

  const compare = (other: string): number =>
    version.localeCompare(other, "en", { numeric: true });
  const current = await readVersion();

  if (compare(current) < 0) {
    throw new Error(`${version} is lower than the current version ${current}`);
  }

  const tags = (await git("tag", "--list", "v*")).split("\n");
  const newer = tags
    .map((tag) => tag.slice(1))
    .find((released) => VERSION.test(released) && compare(released) <= 0);

  if (newer !== undefined) {
    throw new Error(`${version} is not newer than the released ${newer}`);
  }
}

/** Rewrites a JSON file in the two-space layout that npm uses. */
async function editJson(
  file: string,
  edit: (content: JsonObject) => void,
): Promise<void> {
  const content: unknown = JSON.parse(
    await readFile(inRepository(file), "utf8"),
  );

  if (!isObject(content)) {
    throw new Error(`${file} does not contain a JSON object`);
  }

  edit(content);
  await writeFile(
    inRepository(file),
    `${JSON.stringify(content, undefined, 2)}\n`,
  );
}

async function writeVersion(version: string): Promise<void> {
  await editJson("package.json", (manifest) => {
    manifest.version = version;
  });
  await editJson("package-lock.json", (lock) => {
    // The lock file repeats the version in the entry of the root package.
    const packages = lock.packages;
    const rootPackage = isObject(packages) ? packages[""] : undefined;

    if (!isObject(rootPackage)) {
      throw new Error("package-lock.json has no entry for the root package");
    }

    lock.version = version;
    rootPackage.version = version;
  });
}

/**
 * Writes, commits, and tags a release. A failure before the commit exists puts
 * every file back.
 *
 * The commit may be empty: the first release, or a release that repeats the
 * version of a tag that was deleted before its release was published, finds the
 * version already written.
 */
async function release(version: string): Promise<void> {
  const tag = `v${version}`;
  // The commit and the tag carry the same text.
  const message = `mirrorctl ${tag}`;
  const originals = await Promise.all(
    RELEASE_FILES.map(async (file) => ({
      file,
      text: await readFile(inRepository(file), "utf8"),
    })),
  );

  try {
    step(`Writing version ${version}`);
    await writeVersion(version);
    step(`Committing and tagging ${tag}`);
    await git("add", "--", ...RELEASE_FILES);
    await gitOnTerminal("commit", "--quiet", "--allow-empty", "-m", message);
  } catch (error: unknown) {
    await git("reset", "--quiet", "--", ...RELEASE_FILES);

    for (const { file, text } of originals) {
      await writeFile(inRepository(file), text);
    }

    throw error;
  }

  await gitOnTerminal("tag", "--annotate", "-m", message, tag);
  success(`Released ${tag}; nothing was pushed`);
  const branch = (await git("branch", "--show-current")) || "HEAD";

  process.stdout.write(
    `${dim(`Publish it with: git push --atomic origin ${branch} ${tag}`)}\n`,
  );
}

/** Fails unless the tag names the version in package.json. */
async function check(tag: string): Promise<void> {
  step(`Checking the release ${tag}`);
  const version = await readVersion();

  if (tag !== `v${version}`) {
    fail(`The tag is ${tag}, but package.json has ${version}`);
    process.exitCode = 1;

    return;
  }

  success(`${tag} is the version in package.json`);
}

async function main(): Promise<void> {
  const { values, positionals } = parseArgs({
    allowPositionals: true,
    options: {
      "dry-run": { type: "boolean", default: false },
      check: { type: "string" },
      help: { type: "boolean", short: "h", default: false },
    },
  });

  if (values.help) {
    process.stdout.write(HELP);

    return;
  }

  if (values.check !== undefined) {
    if (positionals.length > 0 || values["dry-run"]) {
      throw new Error("--check takes only a tag");
    }

    await check(values.check);

    return;
  }

  const [version, ...extra] = positionals;

  if (version === undefined || extra.length > 0) {
    throw new Error("Give exactly one version, such as 0.2.0 (see --help)");
  }

  await checkPreconditions(version);

  if (values["dry-run"]) {
    success(`Version ${version} can be released`);
    process.stdout.write(
      `${dim(`Would write ${RELEASE_FILES.join(", ")}, commit them, and tag v${version}`)}\n`,
    );

    return;
  }

  await release(version);
}

try {
  await main();
} catch (error: unknown) {
  fail(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
}
