/**
 * The distribution releases that the container tests cover, and the selection
 * made by the test runner through environment variables.
 */
import { capture } from "../../scripts/lib/process.ts";

/** CPU platforms that the tests can run on. */
export const PLATFORMS = ["linux/amd64", "linux/arm64"] as const;

/** One of {@link PLATFORMS}. */
export type Platform = (typeof PLATFORMS)[number];

/** Name of the Dockerfile under `tests/images/`, without its extension. */
export type Recipe = "apk" | "apt" | "pacman";

/** A distribution release and the container image that represents it. */
export interface DistroCase {
  /** Unique name, such as `debian-13`. */
  readonly id: string;
  /** Distribution, such as `debian`. */
  readonly distro: string;
  /** The official image of the release. */
  readonly base: string;
  readonly platforms: readonly Platform[];
  /**
   * The Dockerfile that derives the test image from the official one, which is
   * too minimal for mirrorctl. Absent when the official image does.
   */
  readonly recipe?: Recipe;
  /** Build arguments of the Dockerfile, besides the base image. */
  readonly arguments?: Readonly<Record<string, string>>;
}

/** A case combined with the platform it runs on. */
export interface TestRun extends DistroCase {
  /** The image that the containers of the run start from. */
  readonly image: string;
  readonly platform: Platform;
  /** Test name suffix, such as `debian-13 (arm64)`. */
  readonly label: string;
  /** Reason to skip the run, or `false` when it can run. */
  readonly skip: string | false;
}

function release(
  distro: string,
  id: string,
  base: string,
  platforms: readonly Platform[] = PLATFORMS,
): DistroCase {
  return { id, distro, base, platforms };
}

/**
 * Debian and Ubuntu have neither a download tool nor CA certificates. Releases
 * that have left the usual archives install them from `archive`, whose sources
 * are separated by semicolons.
 */
function apt(
  distro: string,
  id: string,
  base: string,
  archive?: string,
): DistroCase {
  return {
    ...release(distro, id, base),
    recipe: "apt",
    arguments: archive === undefined ? {} : { ["ARCHIVE_SOURCES"]: archive },
  };
}

const ARCHIVE = "deb http://archive.debian.org/debian";

/** Alpine has no Bash until it is installed. */
function alpine(version: string): DistroCase {
  return {
    ...release("alpine", `alpine-${version}`, `alpine:${version}`),
    recipe: "apk",
  };
}

/** The syscall filter of pacman does not work in emulated containers. */
function arch(): DistroCase {
  return {
    ...release("arch", "arch", "archlinux:latest", ["linux/amd64"]),
    recipe: "pacman",
  };
}

/** Every release in the support matrix of `docs/distro-support.md`. */
export const CASES: readonly DistroCase[] = [
  apt("debian", "debian-10", "debian:10", `${ARCHIVE} buster main`),
  apt(
    "debian",
    "debian-11",
    "debian:11",
    `${ARCHIVE} bullseye main;${ARCHIVE}-security bullseye-security main`,
  ),
  apt("debian", "debian-12", "debian:12.15"),
  apt("debian", "debian-13", "debian:13"),
  apt("ubuntu", "ubuntu-18.04", "ubuntu:18.04"),
  apt("ubuntu", "ubuntu-20.04", "ubuntu:20.04"),
  apt("ubuntu", "ubuntu-22.04", "ubuntu:22.04"),
  apt("ubuntu", "ubuntu-24.04", "ubuntu:24.04"),
  apt("ubuntu", "ubuntu-26.04", "ubuntu:26.04"),
  release("rocky", "rocky-8", "rockylinux/rockylinux:8"),
  release("rocky", "rocky-9", "rockylinux:9.9"),
  release("rocky", "rocky-10", "rockylinux/rockylinux:10"),
  release("almalinux", "almalinux-8", "almalinux:8"),
  release("almalinux", "almalinux-9", "almalinux:9"),
  release("almalinux", "almalinux-10", "almalinux:10"),
  release("centos", "centos-7", "centos:7"),
  release("centos", "centos-8", "centos:8"),
  release("centos", "centos-stream-8", "quay.io/centos/centos:stream8"),
  release("centos", "centos-stream-9", "quay.io/centos/centos:stream9"),
  release("centos", "centos-stream-10", "quay.io/centos/centos:stream10"),
  release("fedora", "fedora-42", "fedora:42"),
  release("fedora", "fedora-43", "fedora:43"),
  release("fedora", "fedora-44", "fedora:44"),
  release("fedora", "fedora-45", "fedora:45"),
  arch(),
  release("opensuse", "opensuse-leap-15.6", "opensuse/leap:15.6"),
  release("opensuse", "opensuse-leap-16.0", "opensuse/leap:16.0"),
  release("opensuse", "opensuse-leap-16.1", "opensuse/leap:16.1"),
  release("opensuse", "opensuse-tumbleweed", "opensuse/tumbleweed:latest"),
  alpine("3.20"),
  alpine("3.21"),
  alpine("3.22"),
  alpine("3.23"),
  alpine("3.24"),
];

/** The platform that containers run on without emulation. */
export function hostPlatform(): Platform {
  return process.arch === "arm64" ? "linux/arm64" : "linux/amd64";
}

/** Narrows an arbitrary string to a known platform. */
export function isPlatform(value: string): value is Platform {
  return PLATFORMS.some((platform) => platform === value);
}

function listFromEnvironment(name: string): string[] {
  return (process.env[name] ?? "").split(",").filter((item) => item !== "");
}

/** Prefix of the names of the test images that are derived from official ones. */
export const IMAGE_PREFIX = "mirrorctl-test";

/**
 * Returns the image that the tests of a release start their containers from:
 * the derived one, or the official one when it has all that mirrorctl needs.
 */
export function testImage(entry: DistroCase, platform: Platform): string {
  return entry.recipe === undefined
    ? entry.base
    : `${IMAGE_PREFIX}/${entry.id}:${platform.replace("linux/", "")}`;
}

/**
 * Reports whether the image for a platform is already present locally.
 *
 * A Docker older than API 1.49, such as the 28.0 on the GitHub-hosted runners,
 * refuses to inspect a platform. Its image store keeps one platform for each
 * image, so the platform that the image reports for itself is the one to compare.
 */
export async function hasImage(
  image: string,
  platform: Platform,
): Promise<boolean> {
  const inspect = (...options: string[]) =>
    capture("docker", ["image", "inspect", ...options, image], {
      timeoutMs: 60_000,
    });
  const result = await inspect("--platform", platform, "--format", "{{.Os}}");

  if (result.code === 0) {
    // The containerd image store also finds a platform whose content was never
    // downloaded, without any of its details.
    return result.stdout.trim() !== "";
  }

  const own = await inspect("--format", "{{.Os}}/{{.Architecture}}");

  return own.code === 0 && own.stdout.trim() === platform;
}

/** Options of {@link runsFor}. */
export interface RunOptions {
  /**
   * Starts the containers from the official image, for tests of what mirrorctl
   * does on a system that lacks what the test image adds.
   */
  readonly bare?: boolean;
}

/**
 * Returns the runs of one distribution that the runner selected.
 *
 * `MC_TEST_CASES` limits the case ids and `MC_TEST_PLATFORMS` the platforms.
 * Without a selection every case runs on the host platform. Runs whose image is
 * missing are returned with a skip reason, so that they show up in the report.
 */
export async function runsFor(
  distro: string,
  ids?: readonly string[],
  options: RunOptions = {},
): Promise<TestRun[]> {
  const selectedCases = listFromEnvironment("MC_TEST_CASES");
  const requested = listFromEnvironment("MC_TEST_PLATFORMS").filter(isPlatform);
  const platforms = requested.length > 0 ? requested : [hostPlatform()];
  const candidates = CASES.filter(
    (entry) =>
      entry.distro === distro &&
      (ids === undefined || ids.includes(entry.id)) &&
      (selectedCases.length === 0 || selectedCases.includes(entry.id)),
  ).flatMap((entry) =>
    platforms
      .filter((platform) => entry.platforms.includes(platform))
      .map((platform) => ({ ...entry, platform })),
  );

  return Promise.all(
    candidates.map(async (candidate) => {
      const image =
        options.bare === true
          ? candidate.base
          : testImage(candidate, candidate.platform);

      return {
        ...candidate,
        image,
        label: `${candidate.id} (${candidate.platform.replace("linux/", "")})`,
        skip: (await hasImage(image, candidate.platform))
          ? false
          : `image ${image} for ${candidate.platform} is not present; run npm run test-images`,
      };
    }),
  );
}

/**
 * The release with the oldest supported Bash. The fixture tests of what every
 * backend shares run on it alone: they read sample systems, so the release
 * supplies the shell only.
 */
export function oldestBash(): Promise<TestRun[]> {
  return runsFor("centos", ["centos-7"]);
}

/**
 * A current and the oldest Bash, for what depends on how Bash reads a terminal:
 * the interface, and the script that is piped into a shell.
 */
export async function currentAndOldestBash(): Promise<TestRun[]> {
  return [...(await runsFor("debian", ["debian-13"])), ...(await oldestBash())];
}

/** Number of tests of one file that may use containers at the same time. */
export function concurrency(): number {
  const value = Number(process.env.MC_TEST_CONCURRENCY ?? "4");

  return Number.isInteger(value) && value > 0 ? value : 4;
}
