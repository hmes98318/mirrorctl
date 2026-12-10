/**
 * Fixture seam for the mirror list: which mirrors are shown for a location, in
 * which order, and what their latency check says. A stand-in `curl` gives fixed
 * answers, so no test needs the network.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { CURL_LOG, fakeCurl } from "../support/curl.ts";
import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { hostOf, literal, TAIWAN, treeOf } from "../support/mirror.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";

const hosts = [
  ...(await runsFor("debian", ["debian-13"])),
  // The oldest Bash among the supported releases.
  ...(await runsFor("centos", ["centos-7"])),
];

/** The fixture of a system that worldwide mirrors carry, unlike the Ubuntu one. */
const DEBIAN = "debian-13-deb822";

/**
 * Copies a fixture to /tmp/root and gives it a time zone, the way systemd records
 * it.
 */
async function rootInZone(
  container: Container,
  zone: string,
  fixture = "ubuntu-24.04",
): Promise<string> {
  await container.mustSh(
    `cp -r /roots/${fixture} /tmp/root && mkdir -p /tmp/root/etc && ` +
      `ln -sfn /usr/share/zoneinfo/${zone} /tmp/root/etc/localtime`,
  );

  return "--root /tmp/root";
}

/** Returns the headings and mirror ids of a listing, in their order. */
function rows(listing: string): string[] {
  const table = listing.slice(listing.indexOf("\nMIRROR "));

  return table
    .split("\n")
    .slice(2)
    .map((line) => /^ {2}(\S+)|^([A-Z][^.]*)$/.exec(line))
    .flatMap((match) => match?.[1] ?? match?.[2] ?? []);
}

void describe("mirror list", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    void test(
      `${run.label}: shows the country of the time zone, then its region`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});
          const root = await rootInZone(container, "Asia/Taipei");

          const result = await mirrorctl(container, `list ${root}`);

          assertExit(result, 0);
          assert.match(
            result.stdout,
            /Taiwan, from the time zone Asia\/Taipei/,
          );
          const shown = rows(result.stdout);

          assert.equal(shown[0], "Taiwan");
          assert.ok(shown.indexOf(TAIWAN.id) < shown.indexOf("East Asia"));
          assert.ok(shown.indexOf("East Asia") < shown.indexOf("riken"));
          assert.doesNotMatch(result.stdout, /^ {2}kernel /m);
          assert.match(
            result.stdout,
            new RegExp(
              `^ {2}${TAIWAN.id} +${TAIWAN.country} +\\* +(\\*|[\\d.]+ [MG]bps) +${literal(TAIWAN.url)}$`,
              "m",
            ),
          );
        }),
    );

    void test(
      `${run.label}: shows the bandwidth that the mirror lists report, or *`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});
          const root = await rootInZone(container, "Asia/Taipei");

          const result = await mirrorctl(container, `list ${root}`);

          assertExit(result, 0);
          assert.match(result.stdout, /^MIRROR +CC +LATENCY +BANDWIDTH +URL$/m);
          assert.match(result.stdout, /^ {2}zju +CN +\* +1 Gbps +https/m);
          assert.match(result.stdout, /^ {2}lzu +CN +\* +100 Mbps +https/m);
          assert.match(result.stdout, /^ {2}nycu +TW +\* +\* +https/m);
        }),
    );

    void test(
      `${run.label}: lists the worldwide mirrors after those of the country`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});
          const root = await rootInZone(container, "Asia/Taipei", DEBIAN);

          const result = await mirrorctl(container, `list ${root}`);

          assertExit(result, 0);
          const shown = rows(result.stdout);

          assert.ok(shown.indexOf(TAIWAN.id) < shown.indexOf("Worldwide"));
          assert.ok(shown.indexOf("Worldwide") < shown.indexOf("cloudflare"));
          assert.ok(shown.indexOf("cloudflare") < shown.indexOf("East Asia"));
          assert.match(result.stdout, /^ {2}cloudflare +-- /m);
        }),
    );

    void test(
      `${run.label}: lists every mirror when only worldwide ones are near`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});
          const root = await rootInZone(container, "Asia/Taipei", DEBIAN);

          const result = await mirrorctl(
            container,
            `list ${root} --country AQ`,
          );

          assertExit(result, 0);
          assert.match(result.stdout, /^ {2}cloudflare /m);
          assert.match(result.stdout, /^ {2}kernel /m);
          assert.doesNotMatch(result.stdout, /Only nearby mirrors are shown/);
        }),
    );

    void test(
      `${run.label}: --country overrides the time zone`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});
          const root = await rootInZone(container, "Asia/Taipei");

          const result = await mirrorctl(
            container,
            `list ${root} --country jp`,
          );

          assertExit(result, 0);
          const shown = rows(result.stdout);

          assert.equal(shown[0], "Japan");
          assert.ok(shown.indexOf("riken") < shown.indexOf("East Asia"));
          assert.ok(shown.indexOf("East Asia") < shown.indexOf(TAIWAN.id));
        }),
    );

    void test(
      `${run.label}: --all adds the mirrors of other regions`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});
          const root = await rootInZone(container, "Asia/Taipei");

          const result = await mirrorctl(container, `list ${root} --all`);

          assertExit(result, 0);
          const shown = rows(result.stdout);

          assert.ok(shown.indexOf("riken") < shown.indexOf("Other regions"));
          assert.ok(shown.indexOf("Other regions") < shown.indexOf("kernel"));
        }),
    );

    void test(
      `${run.label}: a UTC system lists every mirror and asks for the country`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});
          const root = await rootInZone(container, "Etc/UTC", DEBIAN);

          const result = await mirrorctl(container, `list ${root}`);

          assertExit(result, 0);
          assert.match(result.stdout, /Location unknown.*use --country/);
          assert.equal(rows(result.stdout)[0], "Worldwide");
          assert.match(result.stdout, new RegExp(`^ {2}${TAIWAN.id} `, "m"));
          assert.match(result.stdout, /^ {2}kernel /m);
        }),
    );

    void test(
      `${run.label}: the running system may name its time zone in TZ`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});

          const result = await container.sh(
            "TZ=Asia/Tokyo bash /mirrorctl/mirrorctl.sh list",
          );

          assertExit(result, 0);
          assert.match(result.stdout, /Japan, from the time zone Asia\/Tokyo/);
        }),
    );

    void test(
      `${run.label}: sorts the mirrors of a group by their latency`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {
            [hostOf(TAIWAN)]: { status: 200, milliseconds: 30.2 },
            "free.nchc.org.tw": { status: 200, milliseconds: 4.7 },
          });
          const root = await rootInZone(container, "Asia/Taipei");

          const result = await mirrorctl(container, `list ${root}`);

          assertExit(result, 0);
          const shown = rows(result.stdout);

          assert.equal(shown[1], "nchc");
          assert.equal(shown[2], TAIWAN.id);
          assert.match(result.stdout, /^ {2}nchc +TW +5 ms +20 Gbps +https/m);
          assert.match(
            result.stdout,
            new RegExp(
              `^ {2}${TAIWAN.id} +${TAIWAN.country} +30 ms +(\\*|[\\d.]+ [MG]bps) +https`,
              "m",
            ),
          );
        }),
    );

    void test(
      `${run.label}: tells a missing release and errors apart from silence`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {
            "free.nchc.org.tw": { status: 404, milliseconds: 3 },
            [hostOf(TAIWAN)]: { status: 503, milliseconds: 3 },
            "mirror.ossplanet.net": { status: 200, milliseconds: 900 },
          });
          const root = await rootInZone(container, "Asia/Taipei");

          const result = await mirrorctl(container, `list ${root}`);

          assertExit(result, 0);
          assert.match(result.stdout, /^ {2}nchc +TW +missing /m);
          assert.match(
            result.stdout,
            new RegExp(`^ {2}${TAIWAN.id} +${TAIWAN.country} +HTTP 503 `, "m"),
          );
          assert.match(result.stdout, /^ {2}nycu +TW +\* /m);
          // Mirrors that answer come first, however slow they are.
          assert.equal(rows(result.stdout)[1], "ossplanet");
        }),
    );

    void test(
      `${run.label}: asks each mirror for the release file of the system`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});
          const root = await rootInZone(container, "Asia/Taipei");

          assertExit(await mirrorctl(container, `list ${root}`), 0);

          assert.match(
            await container.readFile(CURL_LOG),
            new RegExp(
              `^.*${literal(treeOf(TAIWAN, "ubuntu"))}/dists/noble/InRelease$`,
              "m",
            ),
          );
        }),
    );

    void test(
      `${run.label}: refuses a country that is not two letters`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(container, "list --country Taiwan");

          assertExit(result, 2);
          assert.match(result.stderr, /--country takes a two-letter code/);
        }),
    );
  }
});

/** Ways that a system records its time zone, besides the link of systemd. */
const records = [
  {
    name: "the file /etc/timezone",
    write: "echo Asia/Taipei >/tmp/root/etc/timezone",
    place: "Taiwan, from the time zone Asia/Taipei",
  },
  {
    name: "the ZONE setting of /etc/sysconfig/clock",
    write:
      "mkdir /tmp/root/etc/sysconfig && " +
      "echo 'ZONE=\"Asia/Tokyo\"' >/tmp/root/etc/sysconfig/clock",
    place: "Japan, from the time zone Asia/Tokyo",
  },
];

void describe("the place of a system", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    for (const { name, write, place } of records) {
      void test(`${run.label}: is read from ${name}`, { skip: run.skip }, () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});
          await container.mustSh(
            `cp -r /roots/ubuntu-24.04 /tmp/root && mkdir -p /tmp/root/etc && ${write}`,
          );

          const result = await mirrorctl(container, "list --root /tmp/root");

          assertExit(result, 0);
          assert.ok(
            result.stdout.includes(`Location: ${place}\n`),
            result.stdout,
          );
        }),
      );
    }

    void test(
      `${run.label}: is not taken from the TZ of the system that inspects it`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});
          const root = await rootInZone(container, "Asia/Taipei");

          const result = await container.sh(
            `TZ=Asia/Tokyo bash /mirrorctl/mirrorctl.sh list ${root}`,
          );

          assertExit(result, 0);
          assert.match(
            result.stdout,
            /Taiwan, from the time zone Asia\/Taipei/,
          );
        }),
    );
  }
});
