/**
 * Reads the mirror catalog that is built into mirrorctl.
 */
import path from "node:path";

import { listCatalogFiles, readData } from "./build.ts";

/** Who a mirror of the catalog can be run by. */
const KINDS = ["official", "university", "research", "company", "community"];

/** Values of `--mirror` that name no mirror, so that no mirror may use them. */
const RESERVED_IDS = ["auto", "official"];

/** The country of a mirror that serves every country from the nearest site. */
const NO_COUNTRY = "--";

/** The catalog file of the mirrors that belong to no region. */
const WORLDWIDE = "worldwide";

/** A mirror declared in a file under `data/mirrors/`. */
export interface Mirror {
  readonly id: string;
  /** ISO 3166-1 alpha-2 country code, or `--` for a worldwide mirror. */
  readonly country: string;
  readonly kind: string;
  readonly name: string;
  /** Base URL without a trailing slash. */
  readonly url: string;
  /** Bandwidth in Mbit/s that the mirror lists report, if they report one. */
  readonly bandwidth: number | undefined;
  /** Directory of each repository tree below the base URL, by tree key. */
  readonly trees: ReadonlyMap<string, string>;
}

/** Splits a Bash call into its words, which may be quoted with `'`. */
function words(line: string): string[] {
  return [...line.matchAll(/'([^']*)'|(\S+)/g)].map(
    (match) => match[1] ?? match[2] ?? "",
  );
}

/**
 * Turns one `mirror` call into a mirror. Throws when it would not work in
 * mirrorctl, which prints names in fixed columns and uses HTTPS only.
 */
function parseMirror(line: string): Mirror {
  const [, id, country, kind, name, url, bandwidth, ...entries] = words(line);

  if (!id || !country || !kind || !name || !url || !bandwidth) {
    throw new Error(`Incomplete mirror declaration: ${line}`);
  }

  if (entries.length === 0) {
    throw new Error(`Mirror ${id}: no repository tree is declared`);
  }

  // The list command prints ids in a column of this width.
  if (!/^[a-z0-9][a-z0-9-]{0,13}$/.test(id)) {
    throw new Error(`Mirror ${id}: an id is up to 14 of a-z, 0-9, and "-"`);
  }

  if (RESERVED_IDS.includes(id)) {
    throw new Error(`Mirror ${id}: the id is a value of --mirror`);
  }

  if (country !== NO_COUNTRY && !/^[A-Z]{2}$/.test(country)) {
    throw new Error(`Mirror ${id}: ${country} is not a country code`);
  }

  if (!KINDS.includes(kind)) {
    throw new Error(`Mirror ${id}: kind is one of ${KINDS.join(", ")}`);
  }

  if (!/^[\x20-\x7e]+$/.test(name)) {
    throw new Error(`Mirror ${id}: the name must be plain ASCII`);
  }

  if (!url.startsWith("https://")) {
    throw new Error(`Mirror ${id}: the URL must use HTTPS`);
  }

  if (!/^(-|[1-9]\d*)$/.test(bandwidth)) {
    throw new Error(`Mirror ${id}: the bandwidth is Mbit/s or "-"`);
  }

  const trees = new Map<string, string>();

  for (const entry of entries) {
    const [key, directory] = entry.split("=");

    if (!key || !directory) {
      throw new Error(`Mirror ${id}: expected key=path, got ${entry}`);
    }

    trees.set(key, directory);
  }

  return {
    id,
    country,
    kind,
    name,
    url: url.replace(/\/+$/, ""),
    bandwidth: bandwidth === "-" ? undefined : Number(bandwidth),
    trees,
  };
}

/** Returns the region of each country, as `data/regions.conf` declares it. */
async function readRegions(): Promise<Map<string, string>> {
  const regions = new Map<string, string>([[NO_COUNTRY, WORLDWIDE]]);

  for (const line of (await readData("regions.conf")).split("\n")) {
    if (!line.startsWith("region ")) {
      continue;
    }

    const [, region, , ...countries] = words(line);

    for (const country of countries) {
      regions.set(country, region ?? "");
    }
  }

  return regions;
}

/**
 * Returns the mirrors of the catalog; throws on a duplicate id or host, and on a
 * mirror that is not in the file of its region.
 */
export async function readMirrors(): Promise<Mirror[]> {
  const regions = await readRegions();
  const mirrors: Mirror[] = [];

  for (const file of await listCatalogFiles()) {
    const region = path.basename(file, ".conf");

    for (const line of (await readData(file)).split("\n")) {
      if (!line.startsWith("mirror ")) {
        continue;
      }

      const mirror = parseMirror(line);

      if (regions.get(mirror.country) !== region) {
        throw new Error(
          `Mirror ${mirror.id}: ${mirror.country} does not belong in ${file}`,
        );
      }

      mirrors.push(mirror);
    }
  }

  const taken = new Set<string>();

  for (const mirror of mirrors) {
    for (const key of [mirror.id, new URL(mirror.url).hostname]) {
      if (taken.has(key)) {
        throw new Error(`Mirror ${mirror.id}: ${key} is declared twice`);
      }

      taken.add(key);
    }
  }

  return mirrors;
}
