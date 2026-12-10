/**
 * Fixture seam for the full-screen interface: what it shows, how keys move
 * through it, and how it leaves the terminal. A stand-in `curl` gives fixed
 * latencies, so no test needs the network.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { CURL_LOG, fakeCurl } from "../support/curl.ts";
import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED, hostOf, literal } from "../support/mirror.ts";
import { KEYS, lastFrame, runOnTerminal } from "../support/terminal.ts";

const debianHost = await runsFor("debian", ["debian-13"]);
// The oldest Bash among the supported releases, on a release that has ended.
const centosHost = await runsFor("centos", ["centos-7"]);
const hosts = [...debianHost, ...centosHost];

const MENU = "bash /mirrorctl/mirrorctl.sh";

/** The menu of a system whose time zone names no country: UTC, as a server has. */
const MENU_WITHOUT_COUNTRY = `TZ=UTC ${MENU}`;

/**
 * Runs a command and then reports its status and whether the settings of the
 * terminal are the ones it started with.
 */
function checked(command: string): string {
  return (
    "trap : INT; before=$(stty -g); " +
    `${command}; echo "status $?"; ` +
    '[ "$(stty -g)" = "$before" ] && echo settings restored'
  );
}

/**
 * Gives the container the configuration of a fixture root, which the menu then
 * reads as that of its own system. Stand-ins answer for the commands that tell
 * the architecture elsewhere.
 */
async function becomeSystem(container: Container, root: string): Promise<void> {
  await container.mustSh(
    "rm -r /etc/apt/sources.list.d && mkdir /etc/apt/sources.list.d && " +
      `cd /roots/${root} && cp -R $(ls -d etc usr 2>/dev/null) /`,
  );
  const standIns = {
    rpm: "exec uname -m",
    apk: "cat /etc/apk/arch",
    // Arch Linux has a single architecture.
    ...(root === "arch" ? { uname: "echo x86_64" } : {}),
  };

  for (const [name, script] of Object.entries(standIns)) {
    await container.writeFile(
      `/usr/local/bin/${name}`,
      `#!/bin/sh\n${script}\n`,
    );
    await container.mustSh(`chmod 755 /usr/local/bin/${name}`);
  }
}

/** Asserts that the interface left the screen it switched to. */
function assertScreenRestored(raw: string): void {
  const entered = raw.lastIndexOf("\u001b[?1049h");

  assert.notEqual(entered, -1, "the alternate screen was never used");
  assert.ok(raw.lastIndexOf("\u001b[?1049l") > entered);
}

void describe("full-screen menu", { concurrency: concurrency() }, () => {
  for (const run of centosHost) {
    void test(
      `${run.label}: warns on the main menu that the release has ended`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});

          const session = await runOnTerminal(container, MENU, [
            { see: /What do you want to do\?/, type: "q" },
          ]);

          assert.match(session.screen, /reached its end of life/);
        }),
    );
  }

  for (const run of debianHost) {
    void test(
      `${run.label}: the main menu says nothing about the end of a supported release`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});

          const session = await runOnTerminal(container, MENU, [
            { see: /What do you want to do\?/, type: "q" },
          ]);

          assert.doesNotMatch(session.screen, /end of life/);
        }),
    );
  }

  for (const run of hosts) {
    void test(
      `${run.label}: lists the nearest mirrors first by latency and goes back with Escape`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {
            "mirrors.tuna.tsinghua.edu.cn": { status: 200, milliseconds: 30.2 },
            "mirrors.ustc.edu.cn": { status: 200, milliseconds: 4.7 },
          });

          const session = await runOnTerminal(
            container,
            checked(`TZ=Asia/Shanghai ${MENU}`),
            [
              { see: /What do you want to do\?/, type: "1" },
              {
                see: /USTC +CN +university +5 ms +10 Gbps[\s\S]*Tsinghua University TUNA +CN +university +30 ms +20 Gbps/,
                type: KEYS.escape,
              },
              { see: /What do you want to do\?/, type: "q" },
              { see: /status 0\s+settings restored/ },
            ],
          );

          assert.match(
            session.screen,
            /China, from the time zone Asia\/Shanghai/,
          );
          assertScreenRestored(session.raw);
        }),
    );

    void test(
      `${run.label}: lists the mirrors of every region, and filters them on demand`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {
            "mirrors.aliyun.com": { status: 200, milliseconds: 12 },
          });

          const session = await runOnTerminal(
            container,
            `TZ=Asia/Shanghai ${MENU}`,
            [
              { see: /What do you want to do\?/, type: "1" },
              {
                see: /Country: All \(c\) +Type: All \(t\)[\s\S]*\n? *China/,
                type: KEYS.end,
              },
              // The far end of the unfiltered list.
              { see: /Other regions|more above/, type: "c" },
              // The picker starts at the country of the system.
              {
                see: /Filter by country[\s\S]*China +CN +\d+/,
                type: KEYS.enter,
              },
              { see: /Country: China \(c\) +Type: All \(t\)/, type: "t" },
              { see: /Filter by type[\s\S]*Company +\d+/, type: KEYS.end },
              { see: /Filter by type/, type: KEYS.enter },
              { see: /Country: China \(c\) +Type: Company \(t\)/, type: "r" },
              { see: /Country: China \(c\) +Type: Company \(t\)/, type: "a" },
              { see: /Country: All \(c\) +Type: All \(t\)/, type: "q" },
              { see: /What do you want to do\?/, type: "q" },
            ],
          );

          const filtered = lastFrame(session, /Type: Company \(t\)/);

          assert.match(filtered, /Alibaba Cloud +CN +company +12 ms/);
          assert.doesNotMatch(filtered, /university|East Asia|Other regions/);
          // The second check of the mirrors was asked for.
          const asked = await container.mustSh(
            `grep -c mirrors.aliyun.com/ ${CURL_LOG}`,
          );

          assert.equal(asked.trim(), "2");
        }),
    );

    void test(
      `${run.label}: lists every mirror without asking when the time zone names no country`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});

          await runOnTerminal(container, MENU_WITHOUT_COUNTRY, [
            { see: /Location unknown/, type: "1" },
            {
              see: /Choose a mirror[\s\S]*Country: All \(c\)[\s\S]*East Asia/,
              type: "q",
            },
            { see: /What do you want to do\?/, type: "q" },
          ]);
        }),
    );

    void test(
      `${run.label}: reaches the end of a list that is longer than the screen`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await fakeCurl(container, {});

          // A screen too short for the list, which End then takes to the far end.
          await runOnTerminal(
            container,
            `TZ=Asia/Shanghai ${MENU}`,
            [
              { see: /What do you want to do\?/, type: "1" },
              { see: /Choose a mirror[\s\S]*more below/, type: KEYS.end },
              { see: /more above/, type: "q" },
              { see: /What do you want to do\?/, type: "q" },
            ],
            { rows: 12, columns: 40 },
          );
        }),
    );

    void test(
      `${run.label}: shows the outcome of an action without leaving the screen`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const session = await runOnTerminal(container, checked(MENU), [
            // Nothing was applied yet, so there is no backup.
            { see: /What do you want to do\?/, type: "5" },
            {
              see: /Finished[\s\S]*No backups under[\s\S]*Enter menu/,
              type: KEYS.enter,
            },
            { see: /What do you want to do\?/, type: "q" },
            { see: /status 0\s+settings restored/ },
          ]);

          assert.equal(session.raw.split("\u001b[?1049h").length - 1, 1);
          assert.equal(session.raw.split("\u001b[?1049l").length - 1, 1);
        }),
    );

    void test(
      `${run.label}: shows the current sources and returns to the menu`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await runOnTerminal(container, MENU, [
            { see: /What do you want to do\?/, type: "3" },
            { see: /Current sources[\s\S]*\/etc\/(apt|yum)/, type: "q" },
            { see: /What do you want to do\?/, type: "q" },
          ]);
        }),
    );

    void test(
      `${run.label}: Ctrl-C leaves the terminal as it was`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const session = await runOnTerminal(container, checked(MENU), [
            { see: /What do you want to do\?/, type: KEYS.interrupt },
            { see: /status 130\s+settings restored/ },
          ]);

          assertScreenRestored(session.raw);
        }),
    );

    void test(
      `${run.label}: an ordinary user is told that the menu needs root`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const session = await runOnTerminal(
            container,
            // Unlike su, setpriv leaves the user at the terminal.
            checked(
              `setpriv --reuid=65534 --regid=65534 --clear-groups ${MENU}`,
            ),
            [{ see: /status \d+\s+settings restored/ }],
          );

          assert.match(session.screen, /status 4/);
          assert.match(
            session.screen,
            /Error: The menu needs root; run it with sudo/,
          );
          assert.ok(!session.raw.includes("\u001b[?1049h"));
        }),
    );

    void test(
      `${run.label}: a terminal that cannot move the cursor gets the usage`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const session = await runOnTerminal(container, `TERM=dumb ${MENU}`, [
            { see: /needs a terminal that can move the cursor/ },
          ]);

          assert.equal(session.code, 2, session.screen);
        }),
    );
  }
});

/**
 * Roots of every backend, the size of the screen, and the rows that the main
 * menu shows about their sources.
 */
const CURRENT_SOURCES = [
  {
    root: "ubuntu-24.04",
    rows: [
      /archive\.ubuntu\.com +Official source +noble, noble-updates, noble-backports/,
      /security\.ubuntu\.com +Official source +noble-security/,
    ],
    // Third-party repositories are not sources of the distribution.
    absent: /launchpad|esm\.ubuntu\.com/,
  },
  {
    // Cloud images name their sources through a list of addresses.
    root: "debian-13-cloud",
    rows: [
      /deb\.debian\.org +Official source +trixie, trixie-updates, trixie-backports, trixie-security/,
    ],
    absent: /corp\.example|mirror\+file/,
  },
  {
    root: "debian-13-credentials",
    rows: [/ deb\.debian\.org +Official source +trixie/],
    absent: /alice|secret/,
  },
  {
    root: "rocky-9",
    rows: [
      /mirrors\.rockylinux\.org +Official mirror list +extras, baseos, appstream/,
    ],
    absent: /devel|plus/,
  },
  {
    root: "fedora-45",
    rows: [
      /mirrors\.fedoraproject\.org +Official mirror list +fedora, updates/,
    ],
    absent: /updates-testing|openh264/,
  },
  {
    root: "fedora-45-switched",
    rows: [/free\.nchc\.org\.tw +NCHC, TW +fedora, updates/],
    // The repository of Cisco is not one that mirrorctl switches.
    absent: /fedoraproject|openh264/,
  },
  {
    root: "arch",
    rows: [
      /fastly\.mirror\.pkgbuild\.com +Official source +mirrorlist/,
      /geo\.mirror\.pkgbuild\.com +Official source +mirrorlist/,
    ],
    absent: /Not in the mirror list/,
  },
  {
    root: "alpine-3.24-custom",
    rows: [
      /dl-cdn\.alpinelinux\.org +Official source/,
      /mirrors\.tuna\.tsinghua\.edu\.cn +Tsinghua University TUNA, CN +v3\.24\/community/,
      /mirror\.corp\.example +Not in the mirror list +v3\.24\/main/,
    ],
    absent: /packages\.corp\.example|postmarketos/,
  },
  {
    root: "opensuse-leap-16.0-switched",
    rows: [
      new RegExp(
        `${literal(hostOf(FIXED))} +${literal(FIXED.name)}, ${FIXED.country} +\\S*repo-`,
      ),
    ],
    absent: /codecs\.opensuse\.org|mirrorctl-/,
  },
] as const;

// Cloudflare, the worldwide mirror of the list, carries the archive of Debian.
void describe(
  "worldwide mirrors in the menu",
  { concurrency: concurrency() },
  () => {
    for (const run of debianHost) {
      void test(
        `${run.label}: filters the list to the worldwide mirrors`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await fakeCurl(container, {});

            // Without a country, the picker starts at "All countries", and the
            // worldwide mirrors come right after.
            const session = await runOnTerminal(
              container,
              MENU_WITHOUT_COUNTRY,
              [
                { see: /Location unknown/, type: "1" },
                { see: /Choose a mirror/, type: "c" },
                {
                  see: /Filter by country[\s\S]*Worldwide +-- +\d+/,
                  type: KEYS.down,
                },
                { see: /Filter by country/, type: KEYS.enter },
                {
                  see: /Country: Worldwide \(c\)[\s\S]*Cloudflare Mirrors +--/,
                  type: "q",
                },
                { see: /What do you want to do\?/, type: "q" },
              ],
            );

            const filtered = lastFrame(session, /Country: Worldwide \(c\)/);

            assert.doesNotMatch(filtered, /East Asia|Europe/);
          }),
      );

      void test(
        `${run.label}: names a worldwide mirror that the system uses`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await becomeSystem(container, "debian-13-deb822");
            await container.mustSh(
              "sed -i 's#http://deb.debian.org#https://cloudflaremirrors.com#' /etc/apt/sources.list.d/*.sources",
            );

            await runOnTerminal(container, MENU, [
              {
                see: /cloudflaremirrors\.com +Cloudflare Mirrors, worldwide/,
                type: "q",
              },
            ]);
          }),
      );
    }
  },
);

/** Views and actions that change nothing, entered from the main menu. */
const CHANGING_NOTHING = [
  {
    name: "the view of the current sources",
    open: "3",
    shown: /\/etc\/apt\/sources\.list[\s\S]*q back/,
    back: "q",
  },
  {
    name: "an action that changes nothing",
    open: "5",
    shown: /No backups under[\s\S]*Enter menu/,
    back: KEYS.enter,
  },
] as const;

void describe(
  "sources in the main menu",
  { concurrency: concurrency() },
  () => {
    for (const run of debianHost) {
      for (const { name, open, shown, back } of CHANGING_NOTHING) {
        void test(
          `${run.label}: returning from ${name} does not read the sources again`,
          { skip: run.skip },
          () =>
            withContainer(run, async (container) => {
              const list = "/etc/apt/sources.list";

              await container.mustSh("rm /etc/apt/sources.list.d/*");
              await container.writeFile(
                list,
                "deb http://first.example/debian trixie main\n",
              );

              const session = await runOnTerminal(container, MENU, [
                {
                  see: /What do you want to do\?/,
                  // Another program changes the sources while the menu is open.
                  before: () =>
                    container.writeFile(
                      list,
                      "deb http://second.example/debian trixie main\n",
                    ),
                  type: open,
                },
                { see: shown, type: back },
                { see: /What do you want to do\?/, type: "q" },
              ]);

              const frame = lastFrame(session, /What do you want to do\?/);

              assert.match(frame, /first\.example/);
              assert.doesNotMatch(frame, /second\.example/);
            }),
        );
      }

      for (const { root, rows, absent } of CURRENT_SOURCES) {
        void test(
          `${run.label}: shows the hosts that ${root} uses`,
          { skip: run.skip },
          () =>
            withContainer(run, async (container) => {
              await becomeSystem(container, root);

              const session = await runOnTerminal(
                container,
                MENU,
                [{ see: /What do you want to do\?/, type: "q" }],
                { columns: 120 },
              );

              const frame = lastFrame(session, /What do you want to do\?/);

              assert.match(frame, /Current sources/);
              rows.forEach((row) => {
                assert.match(frame, row);
              });
              assert.doesNotMatch(frame, absent);
            }),
        );
      }

      void test(
        `${run.label}: control characters in a source do not reach the terminal`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh("rm /etc/apt/sources.list.d/*");
            await container.writeFile(
              "/etc/apt/sources.list",
              // A sequence that would set the title of the terminal.
              "deb http://evil\u001b]0;owned\u0007.example/debian trixie main\n",
            );
            const session = await runOnTerminal(container, MENU, [
              { see: /What do you want to do\?/, type: "q" },
            ]);

            assert.match(
              lastFrame(session, /What do you want to do\?/),
              /evil\]0;owned\.example +Not in the mirror list/,
            );
            assert.ok(!session.raw.includes("\u001b]0;"));
          }),
      );
    }
  },
);
