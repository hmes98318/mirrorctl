/**
 * The mirrors that the tests name. Tests refer to a mirror through this module,
 * so that using another one takes a change here and nowhere else.
 *
 * What stays outside it is data recorded in the fixture systems under
 * `tests/roots/`, such as the backups of a system that was once switched to a
 * mirror: it is input, and the tests that read it name what it records.
 */
import { readMirrors } from "../../scripts/lib/mirrors.ts";
import type { Mirror } from "../../scripts/lib/mirrors.ts";

/**
 * What tests that reach the real public mirrors give `--mirror`: the choice of
 * mirrorctl, and the tests accept whichever mirror it names.
 */
export const LIVE_MIRROR = "auto";

/**
 * The time zone of every test container, from which mirrorctl finds the country.
 * Without one the location is unknown and `--mirror auto` measures every mirror
 * of the catalog that carries the system, instead of those near Taiwan.
 */
export const TEST_TIME_ZONE = "Asia/Taipei";

/**
 * Id of the mirror of the catalog that tests with fixed expectations switch to:
 * those that run on fixtures, and those whose fake mirror stands in for it.
 */
export const FIXED_MIRROR = "twds";

/**
 * Id of a mirror of the catalog other than {@link FIXED_MIRROR}, for the tests
 * that need a second one: one that has no packages in a fake, and one that has
 * dropped a release that ended, whose repositories mirrorctl then takes from the
 * archive of the project.
 */
export const OTHER_MIRROR = "nchc";

/**
 * Id of a mirror in Taiwan that carries Alpine, other than
 * {@link FIXED_MIRROR}, for the tests of `--mirror auto` on Alpine that need a
 * second mirror near the system. {@link OTHER_MIRROR} carries none.
 */
export const OTHER_ALPINE_MIRROR = "nycu";

/**
 * Id of a mirror in Taiwan, for the tests that list mirrors for a system in the
 * time zone of Taipei, and need a mirror that the list shows for it.
 */
export const TAIWAN_MIRROR = "twds";

/**
 * Ids of mirrors in Australia, whose region the catalog lists after those of most
 * other mirrors, for the test of the order in which the mirrors are asked. Every
 * system of the matrix is served by at least one of them.
 */
export const AUSTRALIAN_MIRRORS = ["aarnet", "rackspace-au"] as const;

/**
 * Id of a mirror in China, for the tests of what `--mirror auto` leaves out for a
 * system in Taiwan. It carries every tree that the tests of Debian need.
 */
export const CHINA_MIRROR = "aliyun";

const CATALOG = await readMirrors();

/** Returns the mirror of the catalog with the given id. */
export function catalogMirror(id: string): Mirror {
  const mirror = CATALOG.find((entry) => entry.id === id);

  if (mirror === undefined) {
    throw new Error(`The catalog has no mirror ${id}`);
  }

  return mirror;
}

/**
 * Returns the first mirror of the catalog that does not carry the repository
 * tree with the given key, such as `centos-vault`, among those that carry the
 * tree `having` when it is given.
 */
export function mirrorWithout(key: string, having?: string): Mirror {
  const mirror = CATALOG.find(
    (entry) =>
      !entry.trees.has(key) &&
      (having === undefined || entry.trees.has(having)),
  );

  if (mirror === undefined) {
    throw new Error(`Every mirror of the catalog carries ${key}`);
  }

  return mirror;
}

/**
 * Id of a mirror of the catalog that is in another region than the test
 * containers, so that `--mirror auto` comes to it only when no nearby one can be
 * used.
 */
export const FAR_MIRROR = "halifax";

/** The mirror that {@link FAR_MIRROR} names. */
export const FAR = catalogMirror(FAR_MIRROR);

/** The mirror that {@link FIXED_MIRROR} names. */
export const FIXED = catalogMirror(FIXED_MIRROR);

/** The mirror that {@link TAIWAN_MIRROR} names. */
export const TAIWAN = catalogMirror(TAIWAN_MIRROR);

/** The mirror that {@link CHINA_MIRROR} names. */
export const CHINA = catalogMirror(CHINA_MIRROR);

/** Returns the host name that a mirror is reached at. */
export function hostOf(mirror: Mirror): string {
  return new URL(mirror.url).hostname;
}

/** The host names of every mirror of the catalog. */
export const CATALOG_HOSTS: readonly string[] = [
  ...new Set(CATALOG.map(hostOf)),
];

/**
 * Returns the address of a repository tree of a mirror, written the way mirrorctl
 * writes it into the sources of a system. The key is the one of the catalog, such
 * as `debian`.
 */
export function treeOf(mirror: Mirror, key: string): string {
  const directory = mirror.trees.get(key);

  if (directory === undefined) {
    throw new Error(`Mirror ${mirror.id} has no tree ${key}`);
  }

  return `${mirror.url}/${directory}`;
}

/**
 * Returns an address as the copy of mirrorctl for plain HTTP writes it, which
 * the tests with a fake mirror run.
 */
export function plain(url: string): string {
  return url.replace(/^https:/, "http:");
}

/** Escapes text so that a regular expression matches it as it is. */
export function literal(text: string): string {
  return RegExp.escape(text);
}
