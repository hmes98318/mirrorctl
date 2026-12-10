/**
 * Verifies that every repository tree declared in the mirror catalog
 * (`data/mirrors/`) serves the releases that mirrorctl supports, and still
 * follows the official source.
 *
 * Usage:
 *   npm run check-mirrors -- [options]
 *   node scripts/check-mirrors.ts [options]
 *
 * Options:
 *   --mirror <id>   Check only this mirror; may be repeated.
 *   --key <key>     Check only this repository tree; may be repeated.
 *   --timeout <s>   Seconds to wait for each request (default: 20).
 *   -h, --help      Show this help.
 *
 * The script asks public mirrors and the official sources for files and exits
 * with status 1 when a declared tree lacks one of its files, redirects to plain
 * HTTP for it, or has an index that states no date or is more than 180 days
 * older than that of the official source.
 */
import { parseArgs } from "node:util";
import { constants, gunzipSync } from "node:zlib";

import { readMirrors } from "./lib/mirrors.ts";
import type { Mirror } from "./lib/mirrors.ts";
import { dim, fail, step, success } from "./lib/terminal.ts";

const HELP = `Usage: npm run check-mirrors -- [options]

Options:
  --mirror <id>   Check only this mirror; may be repeated.
  --key <key>     Check only this repository tree; may be repeated.
  --timeout <s>   Seconds to wait for each request (default: 20).
  -h, --help      Show this help.
`;

/**
 * Files that each tree must serve, one per release family that mirrorctl points
 * at it. Releases that left the mirrors are served by the archive trees.
 */
const PROBES: ReadonlyMap<string, readonly string[]> = new Map([
  ["debian", ["dists/trixie/InRelease", "dists/bookworm/InRelease"]],
  [
    "debian-security",
    ["dists/trixie-security/InRelease", "dists/bookworm-security/InRelease"],
  ],
  [
    "ubuntu",
    [
      "dists/jammy/InRelease",
      "dists/noble/InRelease",
      "dists/resolute-security/InRelease",
    ],
  ],
  [
    "ubuntu-ports",
    [
      "dists/jammy/main/binary-arm64/Packages.gz",
      "dists/noble/main/binary-arm64/Packages.gz",
    ],
  ],
  [
    "rocky",
    [
      "8/BaseOS/x86_64/os/repodata/repomd.xml",
      "9/BaseOS/aarch64/os/repodata/repomd.xml",
      "10/BaseOS/x86_64/os/repodata/repomd.xml",
    ],
  ],
  [
    "almalinux",
    [
      "8/BaseOS/x86_64/os/repodata/repomd.xml",
      "9/BaseOS/aarch64/os/repodata/repomd.xml",
      "10/BaseOS/x86_64/os/repodata/repomd.xml",
    ],
  ],
  [
    "centos-stream",
    [
      "9-stream/BaseOS/x86_64/os/repodata/repomd.xml",
      "10-stream/BaseOS/aarch64/os/repodata/repomd.xml",
    ],
  ],
  [
    "centos-vault",
    [
      "7.9.2009/os/x86_64/repodata/repomd.xml",
      "8.5.2111/BaseOS/x86_64/os/repodata/repomd.xml",
      "8-stream/BaseOS/x86_64/os/repodata/repomd.xml",
    ],
  ],
  [
    "fedora",
    [
      "releases/44/Everything/x86_64/os/repodata/repomd.xml",
      "updates/44/Everything/aarch64/repodata/repomd.xml",
    ],
  ],
  ["archlinux", ["core/os/x86_64/core.db", "extra/os/x86_64/extra.db"]],
  [
    "opensuse",
    [
      "distribution/leap/16.0/repo/oss/x86_64/repodata/repomd.xml",
      "distribution/leap/16.1/repo/oss/aarch64/repodata/repomd.xml",
      "tumbleweed/repo/oss/repodata/repomd.xml",
    ],
  ],
  [
    "alpine",
    [
      "v3.22/main/x86_64/APKINDEX.tar.gz",
      "v3.24/community/aarch64/APKINDEX.tar.gz",
    ],
  ],
]);

/** An index of a tree that changes often, which shows whether a copy follows. */
interface Index {
  /** Path below the tree. */
  readonly file: string;
  /** Address of the tree at the project, which the mirrors are compared with. */
  readonly official: string;
  /**
   * Returns when the index was published, in milliseconds since the epoch, from
   * the start of the file; `NaN` when it states no time.
   */
  readonly published: (start: Buffer) => number;
}

/** Returns the date that an APT release file states. */
function releaseDate(start: Buffer): number {
  return Date.parse(/^Date: (.+)$/m.exec(start.toString())?.[1] ?? "");
}

/** Returns the newest time that a `repomd.xml` lists for its files. */
function repomdDate(start: Buffer): number {
  const times = [...start.toString().matchAll(/<timestamp>(\d+)/g)].map(
    (match) => Number(match[1]) * 1000,
  );

  return times.length > 0 ? Math.max(...times) : Number.NaN;
}

/** Returns the time of the last change that an Arch Linux tree states. */
function lastUpdate(start: Buffer): number {
  const text = start.toString().trim();

  return /^\d+$/.test(text) ? Number(text) * 1000 : Number.NaN;
}

/**
 * Returns the time in the tar header of the first member of an
 * `APKINDEX.tar.gz`, which is the signature of the index.
 */
function apkIndexDate(start: Buffer): number {
  try {
    // The start of a compressed file ends in the middle of a member.
    const tar = gunzipSync(start, { finishFlush: constants.Z_SYNC_FLUSH });

    return Number.parseInt(tar.toString("latin1", 136, 148), 8) * 1000;
  } catch {
    // Not compressed data, such as a web page that answers for any path.
    return Number.NaN;
  }
}

/**
 * The index of each tree whose date is compared, of the current release. The
 * archive tree `centos-vault` has none, as its releases no longer change. The
 * release file of a Debian suite changes only with a point release, and the
 * `updates/` of a Fedora release stays empty until that release is out, so
 * neither of those shows the age of a mirror.
 */
const INDICES: ReadonlyMap<string, Index> = new Map([
  [
    "debian",
    {
      file: "dists/trixie-updates/InRelease",
      official: "https://deb.debian.org/debian",
      published: releaseDate,
    },
  ],
  [
    "debian-security",
    {
      file: "dists/trixie-security/InRelease",
      official: "https://security.debian.org/debian-security",
      published: releaseDate,
    },
  ],
  [
    "ubuntu",
    {
      file: "dists/resolute-updates/InRelease",
      official: "https://archive.ubuntu.com/ubuntu",
      published: releaseDate,
    },
  ],
  [
    "ubuntu-ports",
    {
      file: "dists/resolute-updates/InRelease",
      official: "https://ports.ubuntu.com/ubuntu-ports",
      published: releaseDate,
    },
  ],
  [
    "rocky",
    {
      file: "10/BaseOS/x86_64/os/repodata/repomd.xml",
      official: "https://dl.rockylinux.org/pub/rocky",
      published: repomdDate,
    },
  ],
  [
    "almalinux",
    {
      file: "10/BaseOS/x86_64/os/repodata/repomd.xml",
      official: "https://repo.almalinux.org/almalinux",
      published: repomdDate,
    },
  ],
  [
    "centos-stream",
    {
      file: "10-stream/BaseOS/x86_64/os/repodata/repomd.xml",
      official: "https://mirror.stream.centos.org",
      published: repomdDate,
    },
  ],
  [
    "fedora",
    {
      file: "updates/45/Everything/x86_64/repodata/repomd.xml",
      official: "https://dl.fedoraproject.org/pub/fedora/linux",
      published: repomdDate,
    },
  ],
  [
    "archlinux",
    {
      file: "lastupdate",
      official: "https://geo.mirror.pkgbuild.com",
      published: lastUpdate,
    },
  ],
  [
    "opensuse",
    {
      file: "tumbleweed/repo/oss/repodata/repomd.xml",
      official: "https://download.opensuse.org",
      published: repomdDate,
    },
  ],
  [
    "alpine",
    {
      file: "v3.24/main/x86_64/APKINDEX.tar.gz",
      official: "https://dl-cdn.alpinelinux.org/alpine",
      published: apkIndexDate,
    },
  ],
]);

/** A tree is stale when its index is more days than this behind. */
const STALE_AFTER_DAYS = 180;

const DAY_MS = 86_400_000;

/**
 * How much of an index is read: all of a `repomd.xml`, and the start of the
 * other indices, which states their date.
 */
const INDEX_START = 64 * 1024;

/**
 * Mirrors checked at the same time. Each one is asked for one file after the
 * other, to stay polite to it.
 */
const PARALLEL = 24;

/** Redirects followed for one file before it counts as unavailable. */
const REDIRECTS = 10;

/**
 * Asks for a file and follows the redirects one by one, because a mirror that
 * sends clients to plain HTTP does not serve the file over HTTPS: apt refuses
 * such a redirect, and other package managers follow it without a word. Returns
 * the successful response, or why there is none.
 */
async function ask(
  url: string,
  init: RequestInit,
  timeoutMs: number,
): Promise<Response | string> {
  let current = url;

  for (let redirects = 0; redirects <= REDIRECTS; redirects++) {
    const response = await fetch(current, {
      ...init,
      redirect: "manual",
      signal: AbortSignal.timeout(timeoutMs),
    });

    if (response.ok) {
      return response;
    }

    // Nothing else is read, and an unread body would keep the connection busy.
    await response.body?.cancel();
    const location = response.headers.get("location");

    if (response.status < 300 || response.status >= 400 || location === null) {
      return `HTTP ${String(response.status)}`;
    }

    current = new URL(location, current).href;

    if (!current.startsWith("https://")) {
      return `redirects to plain HTTP (${new URL(current).host})`;
    }
  }

  return "redirects too often";
}

/**
 * Runs a request, once more after a lost connection, so that one does not report
 * a broken mirror. Returns the reason when both attempts fail.
 */
async function twice<T>(
  request: () => Promise<T | string>,
): Promise<T | string> {
  let failure = "";

  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      return await request();
    } catch (error: unknown) {
      failure = error instanceof Error ? error.message : String(error);
    }
  }

  return failure;
}

/** Returns why a file cannot be downloaded, or `undefined` when it can. */
async function unavailable(
  url: string,
  timeoutMs: number,
): Promise<string | undefined> {
  const answered = await twice(() => ask(url, { method: "HEAD" }, timeoutMs));

  return typeof answered === "string" ? answered : undefined;
}

/** Returns the first bytes of a response and drops the rest. */
async function startOf(response: Response): Promise<Buffer> {
  const chunks: Uint8Array[] = [];
  let size = 0;

  for await (const chunk of response.body ?? []) {
    chunks.push(chunk);
    size += chunk.length;

    if (size >= INDEX_START) {
      break;
    }
  }

  return Buffer.concat(chunks).subarray(0, INDEX_START);
}

/**
 * Returns when the index of a tree was published, in milliseconds since the
 * epoch, or why that cannot be told. The date is read from the index itself:
 * some mirrors report dates of files that are years off.
 */
function publication(
  tree: string,
  index: Index,
  timeoutMs: number,
): Promise<number | string> {
  return twice(async () => {
    const headers = { range: `bytes=0-${String(INDEX_START - 1)}` };
    const answered = await ask(`${tree}/${index.file}`, { headers }, timeoutMs);

    if (typeof answered === "string") {
      return answered;
    }

    const time = index.published(await startOf(answered));

    return time > 0 ? time : "the index states no date";
  });
}

/**
 * Returns why a tree no longer follows the official source, whose index was
 * published at a given time, or `undefined` when it does.
 */
async function stale(
  tree: string,
  index: Index,
  official: number,
  timeoutMs: number,
): Promise<string | undefined> {
  const time = await publication(tree, index, timeoutMs);

  if (typeof time === "string") {
    return time;
  }

  const days = (official - time) / DAY_MS;

  return days > STALE_AFTER_DAYS
    ? `${String(Math.floor(days))} days behind the official source`
    : undefined;
}

/** Returns when the official source published the index of each tree. */
async function officialTimes(
  keys: Iterable<string>,
  timeoutMs: number,
): Promise<Map<string, number>> {
  const times = new Map<string, number>();

  for (const key of keys) {
    const index = INDICES.get(key);

    if (index === undefined) {
      continue;
    }

    const time = await publication(index.official, index, timeoutMs);

    if (typeof time === "string") {
      throw new Error(
        `Cannot compare ${key}: ${time} ${index.official}/${index.file}`,
      );
    }

    times.set(key, time);
  }

  return times;
}

/** Something that a tree of a mirror must pass. */
interface Check {
  readonly name: string;
  readonly url: string;
  /** Returns why the check fails, or `undefined` when it passes. */
  readonly run: () => Promise<string | undefined>;
}

/** Returns the checks of the selected trees of a mirror. */
function checksOf(
  mirror: Mirror,
  keys: readonly string[] | undefined,
  official: ReadonlyMap<string, number>,
  timeoutMs: number,
): Check[] {
  return selectedTrees(mirror, keys).flatMap(([key, directory]) => {
    const files = PROBES.get(key);

    if (files === undefined) {
      throw new Error(`Mirror ${mirror.id}: unknown tree key ${key}`);
    }

    const name = `${mirror.id} ${key}`;
    const tree = `${mirror.url}/${directory}`;
    const checks: Check[] = files.map((file) => ({
      name,
      url: `${tree}/${file}`,
      run: () => unavailable(`${tree}/${file}`, timeoutMs),
    }));
    const index = INDICES.get(key);
    const time = official.get(key);

    if (index !== undefined && time !== undefined) {
      checks.push({
        name,
        url: `${tree}/${index.file}`,
        run: () => stale(tree, index, time, timeoutMs),
      });
    }

    return checks;
  });
}

/** Returns the trees of a mirror that are to be checked. */
function selectedTrees(
  mirror: Mirror,
  keys: readonly string[] | undefined,
): [string, string][] {
  return [...mirror.trees].filter(([key]) => keys?.includes(key) ?? true);
}

async function main(): Promise<void> {
  const { values } = parseArgs({
    options: {
      mirror: { type: "string", multiple: true },
      key: { type: "string", multiple: true },
      timeout: { type: "string", default: "20" },
      help: { type: "boolean", short: "h", default: false },
    },
  });

  if (values.help) {
    process.stdout.write(HELP);

    return;
  }

  const timeoutMs = Number(values.timeout) * 1000;

  if (!(timeoutMs > 0)) {
    throw new Error(`--timeout needs a positive number of seconds`);
  }

  const mirrors = await readMirrors();

  for (const id of values.mirror ?? []) {
    if (!mirrors.some((mirror) => mirror.id === id)) {
      throw new Error(`Unknown mirror: ${id}`);
    }
  }

  for (const key of values.key ?? []) {
    if (!PROBES.has(key)) {
      throw new Error(
        `Unknown key: ${key} (known: ${[...PROBES.keys()].join(", ")})`,
      );
    }
  }

  const selected = mirrors.filter(
    (mirror) =>
      (values.mirror?.includes(mirror.id) ?? true) &&
      selectedTrees(mirror, values.key).length > 0,
  );

  if (selected.length === 0) {
    throw new Error("No selected mirror declares a selected tree");
  }

  const keys = new Set(
    selected.flatMap((mirror) =>
      selectedTrees(mirror, values.key).map(([key]) => key),
    ),
  );

  step("Reading the indices of the official sources");
  const official = await officialTimes(keys, timeoutMs);
  const queue = selected.map((mirror) =>
    checksOf(mirror, values.key, official, timeoutMs),
  );
  const total = queue.reduce((sum, checks) => sum + checks.length, 0);

  step(`Checking ${String(total)} files of ${String(queue.length)} mirrors`);
  let next = 0;
  let broken = 0;

  const worker = async (): Promise<void> => {
    for (let checks = queue[next++]; checks; checks = queue[next++]) {
      for (const check of checks) {
        const reason = await check.run();

        if (reason !== undefined) {
          broken++;
          fail(`${check.name}: ${reason} ${check.url}`);
        }
      }
    }
  };

  await Promise.all(Array.from({ length: PARALLEL }, worker));

  if (broken > 0) {
    fail(`${String(broken)} of ${String(total)} checks failed`);
    process.exitCode = 1;

    return;
  }

  success(
    `All files are available and up to date ${dim(`(${String(total)})`)}`,
  );
}

try {
  await main();
} catch (error: unknown) {
  fail(error instanceof Error ? error.message : String(error));
  process.exitCode = 1;
}
