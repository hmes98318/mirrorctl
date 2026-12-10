/**
 * Failure seam for the full-screen interface: changes that are applied,
 * cancelled, refused, and interrupted inside it. A fake mirror is the HTTP proxy
 * that stands in for every server, and stand-ins for the package managers
 * succeed without reading anything.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";
import { stripVTControlCharacters } from "node:util";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import {
  notFound,
  repository,
  withFakeMirror,
} from "../support/fake-mirror.ts";
import type { FakeMirror, Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED_MIRROR } from "../support/mirror.ts";
import { plainMirrorctl, snapshot } from "../support/mirrorctl.ts";
import { KEYS, lastFrame, runOnTerminal } from "../support/terminal.ts";
import type { Session, Step } from "../support/terminal.ts";

const DEBIAN_SOURCES = "/etc/apt/sources.list.d/debian.sources";
const CLOUD_SETTING = "/etc/cloud/cloud.cfg.d/99-mirrorctl-preserve-apt.cfg";

/** A mirror that serves every file, published just now. */
const current: Handler = repository(() => new Date());

/** mirrorctl with every request of the system sent to a fake mirror. */
function proxied(proxy: FakeMirror, args: string): string {
  return plainMirrorctl(
    args,
    `http_proxy=${proxy.url} https_proxy=${proxy.url} `,
  );
}

/**
 * The menu in a time zone, followed by its exit status. Ctrl-C reaches the shell
 * that runs the command too, which must not end with it.
 *
 * The menu takes no options and a fake mirror serves plain HTTP only, so this
 * runs a copy of the script whose listed mirrors use that. The copy also lists
 * no mirror of Hong Kong besides xTom, which therefore comes first there.
 */
function menu(proxy: FakeMirror, zone = "Asia/Hong_Kong"): string {
  return (
    "sed -e '/^mirror xtom-hk /!{/^mirror [^ ]* HK /d;}' " +
    "-e '/^mirror /s# https://# http://#' /mirrorctl/mirrorctl.sh >/tmp/menu.sh; " +
    `trap : INT; TZ=${zone} http_proxy=${proxy.url} ` +
    `https_proxy=${proxy.url} bash /tmp/menu.sh; echo "status $?"`
  );
}

/** Steps from the main menu to the review of a switch to the first mirror. */
const TO_THE_MIRRORS: readonly Step[] = [
  { see: /What do you want to do\?/, type: "1" },
  {
    see: /Choose a mirror[\s\S]*, (answered|lacks this release|not checked)/,
    type: KEYS.enter,
  },
];

/** Steps from a result back to the main menu and out of the interface. */
const AND_QUIT: readonly Step[] = [
  { see: /What do you want to do\?/, type: "q" },
  { see: /status \d+/ },
];

/**
 * The result view of an action that changed nothing or did not finish, whose
 * headline says how it ended.
 */
function result(headline: string): RegExp {
  return new RegExp(`${headline}[\\s\\S]*Enter menu`);
}

/** The result view of an action that changed the system. */
const CHANGED = /Done[\s\S]*Enter quit[\s\S]*m main menu/;

/** What stays on the terminal after a change that could not be rolled back. */
const ROLLBACK_FAILURE =
  /^Error: Verification failed\nError: Rollback failed\. Restore the files with: sh \/var\/backups\/mirrorctl\/\S+\/restore\.sh\nstatus 0$/;

/**
 * Replaces apt-get with a stand-in whose updates succeed after running a shell
 * snippet: one for the trial and one for the verification after writing.
 */
async function standInApt(
  container: Container,
  snippets: { readonly trial?: string; readonly verify?: string } = {},
): Promise<void> {
  const { trial = ":", verify = ":" } = snippets;

  await container.writeFile(
    "/usr/local/bin/apt-get",
    `#!/bin/sh
case "$*" in
  *List-Cleanup=0*)
    ${verify}
    exit 0
    ;;
  *update*)
    ${trial}
    exit 0
    ;;
esac
exec /usr/bin/apt-get "$@"
`,
  );
  await container.mustSh("chmod 755 /usr/local/bin/apt-get");
}

/** Asserts that the interface took the screen once and kept it until the end. */
function assertOneInterface(session: Session): void {
  assert.match(afterTheInterface(session), /status 0/);
  assert.equal(session.raw.split("\u001b[?1049h").length - 1, 1);
  assert.equal(session.raw.split("\u001b[?1049l").length - 1, 1);
}

/** What was printed on the normal screen after the interface left. */
function afterTheInterface(session: Session): string {
  return stripVTControlCharacters(
    session.raw.slice(session.raw.lastIndexOf("\u001b[?1049l")),
  );
}

/** The lines printed on the normal screen after the interface left. */
function linesAfterTheInterface(session: Session): string[] {
  return afterTheInterface(session).trim().split(/\r*\n/);
}

const debian13 = await runsFor("debian", ["debian-13"]);

void describe("changes in the menu", { concurrency: concurrency() }, () => {
  for (const run of debian13) {
    void test(
      `${run.label}: a switch is reviewed and applied in the interface, which Enter then ends`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            await standInApt(container);

            const session = await runOnTerminal(container, menu(proxy), [
              ...TO_THE_MIRRORS,
              { see: /Review the changes/, type: KEYS.enter },
              { see: CHANGED, type: KEYS.enter },
              { see: /status \d+/ },
            ]);

            assertOneInterface(session);
            assert.match(
              lastFrame(session, /Enter quit/),
              /applied the configuration for xtom-hk/,
            );
            // The normal screen gets none of the messages.
            assert.match(afterTheInterface(session), /^\s*status 0\s*$/);
            assert.match(
              await container.readFile(DEBIAN_SOURCES),
              /http:\/\/mirror\.xtom\.com\.hk\/debian/,
            );
          }),
        ),
    );

    void test(
      `${run.label}: "q" on the result of a change ends the interface`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            await standInApt(container);

            const session = await runOnTerminal(container, menu(proxy), [
              ...TO_THE_MIRRORS,
              { see: /Review the changes/, type: KEYS.enter },
              { see: CHANGED, type: "q" },
              { see: /status \d+/ },
            ]);

            assertOneInterface(session);
          }),
        ),
    );

    const backToTheMenu = [
      { name: '"m"', key: "m" },
      { name: "Escape", key: KEYS.escape },
    ] as const;

    for (const { name, key } of backToTheMenu) {
      void test(
        `${run.label}: ${name} on the result of a change returns to the main menu`,
        { skip: run.skip },
        () =>
          withFakeMirror(current, (proxy) =>
            withContainer(run, async (container) => {
              await standInApt(container);

              const session = await runOnTerminal(container, menu(proxy), [
                ...TO_THE_MIRRORS,
                { see: /Review the changes/, type: KEYS.enter },
                { see: CHANGED, type: key },
                ...AND_QUIT,
              ]);

              assertOneInterface(session);
              assert.match(
                lastFrame(session, /What do you want to do\?/),
                /mirror\.xtom\.com\.hk +xTom Hong Kong, HK/,
              );
            }),
          ),
      );
    }

    void test(
      `${run.label}: the main menu shows what a restore left, read before its result appears`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            await standInApt(container);
            await container.mustSh(
              proxied(proxy, "apply --mirror xtom-hk --yes"),
            );

            const session = await runOnTerminal(container, menu(proxy), [
              { see: /What do you want to do\?/, type: "5" },
              { see: /Undo the apply[\s\S]*q back/, type: KEYS.enter },
              { see: /Review the changes/, type: KEYS.enter },
              {
                see: CHANGED,
                // Another program changes the sources while the result shows.
                before: () =>
                  container.writeFile(
                    DEBIAN_SOURCES,
                    "Types: deb\nURIs: http://later.example/debian\n" +
                      "Suites: trixie\nComponents: main\n",
                  ),
                type: "m",
              },
              ...AND_QUIT,
            ]);

            assertOneInterface(session);
            const frame = lastFrame(session, /What do you want to do\?/);

            assert.match(frame, /deb\.debian\.org +Official source/);
            assert.doesNotMatch(frame, /xtom|later\.example/);
          }),
        ),
    );

    void test(
      `${run.label}: keys typed while the sources are tested do not answer the review`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            await standInApt(container, { trial: "sleep 3" });
            const original = await snapshot(container, "/etc/apt");

            const session = await runOnTerminal(container, menu(proxy), [
              ...TO_THE_MIRRORS,
              {
                see: /Testing the new configuration/,
                type: `${KEYS.enter}${KEYS.enter}y`,
              },
              { see: /Review the changes/, type: "q" },
              { see: result("Finished"), type: KEYS.enter },
              ...AND_QUIT,
            ]);

            assertOneInterface(session);
            assert.match(
              lastFrame(session, /Enter menu/),
              /Nothing was changed/,
            );
            assert.equal(await snapshot(container, "/etc/apt"), original);
          }),
        ),
    );

    void test(
      `${run.label}: a mirror that fails the check ends with the reason`,
      { skip: run.skip },
      () =>
        withFakeMirror(notFound, (proxy) =>
          withContainer(run, async (container) => {
            await standInApt(container);
            const original = await snapshot(container, "/etc/apt");

            const session = await runOnTerminal(container, menu(proxy), [
              ...TO_THE_MIRRORS,
              { see: result("Failed"), type: KEYS.enter },
              ...AND_QUIT,
            ]);

            assertOneInterface(session);
            assert.match(
              lastFrame(session, /Enter menu/),
              /does\s+not\s+provide\s+the\s+suite\s+trixie/,
            );
            assert.doesNotMatch(afterTheInterface(session), /Backup/);
            assert.equal(await snapshot(container, "/etc/apt"), original);
          }),
        ),
    );

    void test(
      `${run.label}: Ctrl-C after writing rolls back and returns to the menu`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            await standInApt(container, { verify: "sleep 60" });
            const original = await snapshot(container, "/etc/apt");

            const session = await runOnTerminal(container, menu(proxy), [
              ...TO_THE_MIRRORS,
              { see: /Review the changes/, type: KEYS.enter },
              { see: /Verifying/, type: KEYS.interrupt },
              { see: result("Interrupted"), type: KEYS.enter },
              ...AND_QUIT,
            ]);

            assertOneInterface(session);
            assert.match(lastFrame(session, /Enter menu/), /rolled back/);
            assert.equal(await snapshot(container, "/etc/apt"), original);
          }),
        ),
    );

    const failures = [
      {
        name: "a failed trial leaves its error",
        snippets: { trial: "exit 100" },
        lines: [
          "Error: The trial failed; the system was not changed",
          "status 0",
        ],
        steps: [
          ...TO_THE_MIRRORS,
          { see: result("Failed"), type: KEYS.enter },
          ...AND_QUIT,
        ],
      },
      {
        name: "a rolled back change leaves its errors",
        snippets: { verify: "exit 100" },
        lines: [
          "Error: Verification failed",
          "Error: The change was rolled back; the previous configuration is back in place.",
          "status 0",
        ],
        steps: [
          ...TO_THE_MIRRORS,
          { see: /Review the changes/, type: KEYS.enter },
          { see: result("Failed"), type: KEYS.enter },
          ...AND_QUIT,
        ],
      },
    ];

    for (const { name, snippets, lines, steps } of failures) {
      void test(
        `${run.label}: ${name} on the terminal and nothing else`,
        { skip: run.skip },
        () =>
          withFakeMirror(current, (proxy) =>
            withContainer(run, async (container) => {
              await standInApt(container, snippets);

              const session = await runOnTerminal(
                container,
                menu(proxy),
                steps,
              );

              assertOneInterface(session);
              assert.deepEqual(linesAfterTheInterface(session), lines);
            }),
          ),
      );
    }

    void test(
      `${run.label}: a change that succeeds clears the errors of earlier attempts`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            // Only the first trial fails.
            await standInApt(container, {
              trial: "[ -e /tmp/tried ] || { touch /tmp/tried; exit 100; }",
            });

            const session = await runOnTerminal(container, menu(proxy), [
              ...TO_THE_MIRRORS,
              { see: result("Failed"), type: KEYS.enter },
              ...TO_THE_MIRRORS,
              { see: /Review the changes/, type: KEYS.enter },
              { see: CHANGED, type: KEYS.enter },
              { see: /status \d+/ },
            ]);

            assertOneInterface(session);
            assert.deepEqual(linesAfterTheInterface(session), ["status 0"]);
          }),
        ),
    );

    void test(
      `${run.label}: errors met while the main menu reads the sources are not printed`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            // Arch Linux on another architecture, which reading its sources
            // refuses.
            await container.writeFile("/etc/os-release", "ID=arch\n");
            await container.writeFile(
              "/usr/local/bin/uname",
              "#!/bin/sh\necho aarch64\n",
            );
            await container.mustSh("chmod 755 /usr/local/bin/uname");

            const session = await runOnTerminal(
              container,
              menu(proxy),
              AND_QUIT,
            );

            assertOneInterface(session);
            assert.deepEqual(linesAfterTheInterface(session), ["status 0"]);
          }),
        ),
    );

    void test(
      `${run.label}: a failed rollback leaves the command that restores the files on the terminal`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            // Verifying fails after the saved files have gone elsewhere.
            await standInApt(container, {
              verify: "mv /var/backups/mirrorctl/*/files /tmp/saved; exit 1",
            });

            const session = await runOnTerminal(container, menu(proxy), [
              ...TO_THE_MIRRORS,
              { see: /Review the changes/, type: KEYS.enter },
              { see: result("Failed"), type: KEYS.enter },
              ...AND_QUIT,
            ]);

            assertOneInterface(session);
            assert.match(
              linesAfterTheInterface(session).join("\n"),
              ROLLBACK_FAILURE,
            );
          }),
        ),
    );

    void test(
      `${run.label}: a later change that succeeds keeps the errors of a failed rollback`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            // Only the first change fails to verify and to roll back.
            await standInApt(container, {
              verify:
                "[ -e /tmp/saved ] || " +
                "{ mv /var/backups/mirrorctl/*/files /tmp/saved; exit 1; }",
            });

            const session = await runOnTerminal(container, menu(proxy), [
              ...TO_THE_MIRRORS,
              { see: /Review the changes/, type: KEYS.enter },
              { see: result("Failed"), type: KEYS.enter },
              { see: /What do you want to do\?/, type: "2" },
              { see: /Review the changes/, type: KEYS.enter },
              { see: CHANGED, type: KEYS.enter },
              { see: /status \d+/ },
            ]);

            assertOneInterface(session);
            assert.match(
              linesAfterTheInterface(session).join("\n"),
              ROLLBACK_FAILURE,
            );
          }),
        ),
    );

    const answers = [
      { name: '"y" agrees to', key: "y", exists: 0 },
      { name: "Enter does not agree to", key: KEYS.enter, exists: 1 },
    ] as const;

    for (const { name, key, exists } of answers) {
      void test(
        `${run.label}: ${name} a question inside the interface`,
        { skip: run.skip },
        () =>
          withFakeMirror(current, (proxy) =>
            withContainer(run, async (container) => {
              await standInApt(container);
              await container.writeFile("/etc/cloud/cloud.cfg", "");
              await container.mustSh("mkdir -p /etc/cloud/cloud.cfg.d");

              const session = await runOnTerminal(container, menu(proxy), [
                ...TO_THE_MIRRORS,
                { see: /keep these sources\?[\s\S]*y yes/, type: key },
                { see: /Review the changes/, type: KEYS.enter },
                { see: CHANGED, type: KEYS.enter },
                { see: /status \d+/ },
              ]);

              assertOneInterface(session);
              const found = await container.sh(`test -e ${CLOUD_SETTING}`);

              assert.equal(found.code, exists);
            }),
          ),
      );
    }
  }
});

const centos7 = await runsFor("centos", ["centos-7"]);

void describe(
  "changes in the menu on Bash 4.2",
  { concurrency: concurrency() },
  () => {
    for (const run of centos7) {
      void test(
        `${run.label}: Ctrl-C at the review ends the switch and keeps the interface`,
        { skip: run.skip },
        () =>
          withFakeMirror(current, (proxy) =>
            withContainer(run, async (container) => {
              await container.writeFile(
                "/usr/local/bin/yum",
                "#!/bin/sh\nexit 0\n",
              );
              await container.mustSh("chmod 755 /usr/local/bin/yum");
              const original = await snapshot(container, "/etc/yum.repos.d");

              const session = await runOnTerminal(
                container,
                menu(proxy, "Asia/Shanghai"),
                [
                  ...TO_THE_MIRRORS,
                  { see: /Review the changes/, type: KEYS.interrupt },
                  { see: result("Interrupted"), type: KEYS.enter },
                  ...AND_QUIT,
                ],
              );

              assertOneInterface(session);
              assert.equal(
                await snapshot(container, "/etc/yum.repos.d"),
                original,
              );
            }),
          ),
      );
    }
  },
);

const rocky9 = await runsFor("rocky", ["rocky-9"]);

void describe("speed test in the menu", { concurrency: concurrency() }, () => {
  for (const run of rocky9) {
    void test(
      `${run.label}: the speed test shows its progress and results inside the interface`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            const session = await runOnTerminal(
              container,
              menu(proxy),
              [
                { see: /What do you want to do\?/, type: "4" },
                { see: result("Finished"), type: KEYS.enter },
                ...AND_QUIT,
              ],
              { rows: 60 },
            );

            assertOneInterface(session);
            assert.match(
              lastFrame(session, /Enter menu/),
              /Measured 12 of 12 mirrors[\s\S]*MIRROR +CC +SPEED[\s\S]*answered fastest were measured/,
            );
          }),
        ),
    );
  }
});

void describe("restoring in the menu", { concurrency: concurrency() }, () => {
  // Two applies, which leave the first and one later backup.
  const applyTwice = async (
    container: Container,
    proxy: FakeMirror,
  ): Promise<void> => {
    await standInApt(container);

    for (const mirror of [FIXED_MIRROR, "official"]) {
      await container.mustSh(
        proxied(proxy, `apply --mirror ${mirror} --country HK --yes`),
      );
    }
  };

  const toTheBackups: Step = { see: /What do you want to do\?/, type: "5" };

  for (const run of debian13) {
    void test(
      `${run.label}: the review of a restore shows what it warns about`,
      { skip: run.skip },
      () =>
        withFakeMirror(current, (proxy) =>
          withContainer(run, async (container) => {
            await applyTwice(container, proxy);
            await container.mustSh(`echo '# local note' >>${DEBIAN_SOURCES}`);

            const session = await runOnTerminal(container, menu(proxy), [
              toTheBackups,
              { see: /Undo the apply/, type: KEYS.enter },
              { see: /Review the changes[\s\S]*Enter apply/, type: "q" },
              { see: result("Finished"), type: KEYS.enter },
              ...AND_QUIT,
            ]);

            assert.match(
              lastFrame(session, /Enter apply/),
              /Warning: \/etc\/apt\/sources\.list\.d\/debian\.sources changed after mirrorctl wrote it; restoring[\s\S]*discards those changes[\s\S]*--- \/etc\/apt/,
            );
          }),
        ),
    );

    const lists = [
      { name: "with the first backup", setup: ":", offered: true },
      {
        name: "without the first backup",
        setup: "rm -r /var/backups/mirrorctl/0001-*",
        offered: false,
      },
    ];

    for (const { name, setup, offered } of lists) {
      void test(
        `${run.label}: the backups ${name} offer the original state: ${String(offered)}`,
        { skip: run.skip },
        () =>
          withFakeMirror(current, (proxy) =>
            withContainer(run, async (container) => {
              await applyTwice(container, proxy);
              await container.mustSh(setup);

              const session = await runOnTerminal(container, menu(proxy), [
                toTheBackups,
                { see: /Undo the apply[\s\S]*q back/, type: "q" },
                ...AND_QUIT,
              ]);

              assert.equal(
                lastFrame(session, /Undo the apply/).includes(
                  "before the first apply",
                ),
                offered,
              );
            }),
          ),
      );
    }
  }
});
