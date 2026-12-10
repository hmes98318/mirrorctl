/**
 * The images that the container tests start from: the official image of a
 * release, or the image derived from it by a Dockerfile under `tests/images/`
 * when the official one lacks software that mirrorctl needs.
 *
 * Images are only ever created here. Nothing is removed or pruned: building an
 * image again moves its name, and the old image stays for the user to remove.
 */
import path from "node:path";

import {
  CASES,
  hasImage,
  hostPlatform,
  isPlatform,
  PLATFORMS,
  testImage,
} from "../../tests/support/matrix.ts";
import type { DistroCase, Platform } from "../../tests/support/matrix.ts";
import { REPOSITORY_ROOT } from "./build.ts";
import { runAttached } from "./process.ts";
import { dim, resetColors, step, success, warn } from "./terminal.ts";

/** Label that marks the images that were derived for the tests. */
export const IMAGE_LABEL = "mirrorctl-test.image";

/** Directory with the Dockerfiles, which is also the build context. */
const IMAGES_DIRECTORY = path.join(REPOSITORY_ROOT, "tests", "images");

/** The options that select releases and platforms. */
export const SELECTION_OPTIONS = {
  distro: { type: "string", multiple: true, default: [] as string[] },
  case: { type: "string", multiple: true, default: [] as string[] },
  platform: { type: "string", multiple: true, default: [] as string[] },
  "all-platforms": { type: "boolean", default: false },
} as const;

/** The help text of {@link SELECTION_OPTIONS}. */
export const SELECTION_HELP = `  --distro <name>      only releases of this distribution (repeatable)
  --case <id>          only this release, e.g. debian-13 (repeatable)
  --platform <name>    linux/amd64 or linux/arm64 (repeatable; default: host)
  --all-platforms      both platforms`;

/** The values that the command line gave for {@link SELECTION_OPTIONS}. */
export interface SelectionValues {
  readonly distro: readonly string[];
  readonly case: readonly string[];
  readonly platform: readonly string[];
  readonly "all-platforms": boolean;
}

/** The releases and platforms that a command works on. */
export interface Selection {
  readonly cases: readonly DistroCase[];
  readonly platforms: readonly Platform[];
}

/** Throws when a value of an option is not one that exists. */
export function requireKnown(
  kind: string,
  values: readonly string[],
  known: readonly string[],
): void {
  const unknown = values.filter((value) => !known.includes(value));

  if (unknown.length > 0) {
    throw new Error(
      `Unknown ${kind}: ${unknown.join(", ")} (known: ${known.join(", ")})`,
    );
  }
}

/** Turns the values of {@link SELECTION_OPTIONS} into the selection. */
export function select(values: SelectionValues): Selection {
  requireKnown("distribution", values.distro, [
    ...new Set(CASES.map((entry) => entry.distro)),
  ]);
  requireKnown(
    "case",
    values.case,
    CASES.map((entry) => entry.id),
  );
  requireKnown("platform", values.platform, PLATFORMS);
  const cases = CASES.filter(
    (entry) =>
      (values.distro.length === 0 || values.distro.includes(entry.distro)) &&
      (values.case.length === 0 || values.case.includes(entry.id)),
  );
  const requested = values.platform.filter(isPlatform);
  let platforms: readonly Platform[] =
    requested.length > 0 ? requested : [hostPlatform()];

  if (values["all-platforms"]) {
    platforms = PLATFORMS;
  }

  const runs = cases.flatMap((entry) =>
    entry.platforms.filter((platform) => platforms.includes(platform)),
  );

  if (runs.length === 0) {
    throw new Error(`No selected release runs on ${platforms.join(", ")}`);
  }

  return { cases, platforms };
}

async function forEachImage(
  selection: Selection,
  visit: (entry: DistroCase, platform: Platform) => Promise<void>,
): Promise<void> {
  for (const entry of selection.cases) {
    for (const platform of selection.platforms) {
      if (entry.platforms.includes(platform)) {
        await visit(entry, platform);
      }
    }
  }
}

/**
 * Returns the images of a release that are not present. A release needs its
 * official image, because the tests of what mirrorctl does without the software
 * of the test image start from it, and the test image when it has one.
 */
async function missingImages(
  entry: DistroCase,
  platform: Platform,
): Promise<string[]> {
  const missing: string[] = [];

  for (const image of new Set([entry.base, testImage(entry, platform)])) {
    if (!(await hasImage(image, platform))) {
      missing.push(image);
    }
  }

  return missing;
}

/** Shows the images of the selection and whether they are present. */
export async function listImages(selection: Selection): Promise<void> {
  await forEachImage(selection, async (entry, platform) => {
    const image = testImage(entry, platform);
    const origin = image === entry.base ? "" : ` ${dim(`from ${entry.base}`)}`;
    const line = `${entry.id.padEnd(22)} ${platform.padEnd(12)} ${dim(image)}${origin}`;
    const missing = await missingImages(entry, platform);

    if (missing.length === 0) {
      success(line);
    } else {
      warn(`${line} (missing: ${missing.join(", ")})`);
    }
  });
}

/** Options of {@link prepareImages}. */
export interface PrepareOptions {
  /** Builds the derived images that are present as well. */
  readonly rebuild: boolean;
  /** Builds without the cache of earlier builds, which would keep old packages. */
  readonly noCache: boolean;
}

async function pullImage(
  entry: DistroCase,
  platform: Platform,
): Promise<boolean> {
  step(`Pulling ${entry.base} for ${platform}`);
  const code = await runAttached("docker", [
    "pull",
    "--platform",
    platform,
    entry.base,
  ]);

  resetColors();

  return code === 0;
}

async function buildImage(
  entry: DistroCase,
  platform: Platform,
  noCache: boolean,
): Promise<boolean> {
  const image = testImage(entry, platform);

  step(`Building ${image} from ${entry.base}`);
  const buildArguments = { ["BASE"]: entry.base, ...entry.arguments };
  const code = await runAttached("docker", [
    "build",
    "--load",
    "--platform",
    platform,
    "--tag",
    image,
    "--label",
    `${IMAGE_LABEL}=${entry.id}`,
    ...Object.entries(buildArguments).flatMap(([name, value]) => [
      "--build-arg",
      `${name}=${value}`,
    ]),
    ...(noCache ? ["--no-cache"] : []),
    "--file",
    path.join(IMAGES_DIRECTORY, `${entry.recipe ?? ""}.Dockerfile`),
    IMAGES_DIRECTORY,
  ]);

  resetColors();

  return code === 0;
}

/**
 * Makes the images of the selection present: pulls the official image of each
 * release when it is missing, then builds the image derived from it when that
 * is missing. A release whose image cannot be made is reported, and its tests
 * will be skipped.
 */
export async function prepareImages(
  selection: Selection,
  options: PrepareOptions,
): Promise<void> {
  await forEachImage(selection, async (entry, platform) => {
    if (
      !(await hasImage(entry.base, platform)) &&
      !(await pullImage(entry, platform))
    ) {
      warn(
        `Could not make ${entry.base} for ${platform}; its tests will be skipped`,
      );

      return;
    }

    if (entry.recipe === undefined) {
      return;
    }

    const image = testImage(entry, platform);

    if (
      (options.rebuild || !(await hasImage(image, platform))) &&
      !(await buildImage(entry, platform, options.noCache))
    ) {
      warn(
        `Could not make ${image} for ${platform}; its tests will be skipped`,
      );
    }
  });
}

/** Fails when an image is missing, so that no test is skipped unnoticed. */
export async function requireImages(selection: Selection): Promise<void> {
  const missing: string[] = [];

  await forEachImage(selection, async (entry, platform) => {
    for (const image of await missingImages(entry, platform)) {
      missing.push(`${image} (${platform})`);
    }
  });

  if (missing.length > 0) {
    throw new Error(`Missing images: ${missing.join(", ")}`);
  }
}
