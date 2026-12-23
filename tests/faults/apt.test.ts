/**
 * Failure seam for apt: broken mirrors, missing prerequisites, and faults
 * injected around the package manager.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { interceptVerification } from "../support/apt-faults.ts";
import { withContainer } from "../support/docker.ts";
import {
  notFound,
  repository,
  withFakeMirror,
} from "../support/fake-mirror.ts";
import type { Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import type { Platform } from "../support/matrix.ts";
import {
  FIXED,
  FIXED_MIRROR,
  hostOf,
  literal,
  plain,
  treeOf,
} from "../support/mirror.ts";
import {
  PLAIN_SCRIPT,
  WRITE_PLAIN_SCRIPT,
  assertExit,
  mirrorctl,
  plainMirrorctl,
  snapshot,
} from "../support/mirrorctl.ts";
import { plannedContent } from "../support/output.ts";

const DEBIAN_SOURCES = "/etc/apt/sources.list.d/debian.sources";

/**
 * A command line of mirrorctl that sends every request to a fake mirror, which
 * thereby stands in for the listed mirrors and the official sources.
 */
function proxied(proxy: string, args: string): string {
  return plainMirrorctl(args, `http_proxy=${proxy} `);
}

const TO_FIXED = `apply --mirror ${FIXED_MIRROR} --yes`;

/** The options that send both Debian trees to a mirror at a URL. */
function customMirror(url: string): string {
  return `--mirror ${url}/debian --security ${url}/debian-security`;
}

const debian13 = await runsFor("debian", ["debian-13"]);
const ubuntu = await runsFor("ubuntu", ["ubuntu-24.04"]);

/**
 * An architecture that the system of each platform does not have, with the
 * official archive that serves it.
 */
const FOREIGN: Readonly<Record<Platform, { arch: string; uri: string }>> = {
  "linux/arm64": { arch: "amd64", uri: "http://archive.ubuntu.com/ubuntu" },
  "linux/amd64": {
    arch: "arm64",
    uri: "http://ports.ubuntu.com/ubuntu-ports",
  },
};

/**
 * The archives of Ubuntu 24.04, standing in for both official hosts: each lacks
 * the package indices of the architectures that the other one serves.
 */
const splitArchives: Handler = (request, response) => {
  const url = request.url ?? "";
  const lacking = url.includes("/ubuntu-ports/")
    ? "/binary-amd64/"
    : "/binary-arm64/";

  if (url.includes(lacking)) {
    notFound(request, response);
  } else {
    repository(() => new Date())(request, response);
  }
};

void describe("apt with a foreign architecture", () => {
  const forms = [
    {
      name: "a one-line entry with arch=",
      file: "/etc/apt/sources.list.d/foreign.list",
      entry: (arch: string, uri: string) =>
        `deb [arch=${arch}] ${uri} noble main\n`,
    },
    {
      name: "a stanza with Architectures:",
      file: "/etc/apt/sources.list.d/foreign.sources",
      entry: (arch: string, uri: string) => `Types: deb
URIs: ${uri}
Suites: noble
Components: main
Architectures: ${arch}
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
`,
    },
  ];

  for (const run of ubuntu) {
    const { arch, uri } = FOREIGN[run.platform];

    for (const { name, file, entry } of forms) {
      void test(
        `${run.label}: ${name} is checked for the architecture it names`,
        { skip: run.skip },
        () =>
          withFakeMirror(splitArchives, (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");
              await container.writeFile(file, entry(arch, uri));

              const planned = await container.sh(
                proxied(mirror.url, "apply --mirror official --dry-run"),
              );

              assertExit(planned, 0);
              assert.ok(
                mirror.requests.includes(
                  `${uri}/dists/noble/main/binary-${arch}/Packages.gz`,
                ),
                mirror.requests.join("\n"),
              );
            }),
          ),
      );
    }
  }
});

void describe("apt change summary", { concurrency: concurrency() }, () => {
  for (const run of debian13) {
    void test(
      `${run.label}: apply ends with where each repository comes from now`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          repository(() => new Date()),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");
              await container.mustSh(WRITE_PLAIN_SCRIPT);

              const applied = await container.sh(
                proxied(mirror.url, `${TO_FIXED} --security official`),
              );

              assertExit(applied, 0);
              const summary = applied.stdout.slice(
                applied.stdout.indexOf("Done:"),
              );

              assert.match(
                summary,
                new RegExp(
                  `^ +trixie, trixie-updates +${literal(hostOf(FIXED))}$`,
                  "m",
                ),
              );
              assert.match(
                summary,
                /^ +trixie-security +deb\.debian\.org +unchanged \(official\)$/m,
              );
              assert.match(
                summary,
                /^Backup: \/var\/backups\/mirrorctl\/0001-\S+ \(undo with: mirrorctl\.sh restore\)$/m,
              );
            }),
        ),
    );
  }
});

void describe("apt failure reports", { concurrency: concurrency() }, () => {
  for (const run of debian13) {
    void test(
      `${run.label}: the output of a failed update is shown without its password`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          repository(() => new Date()),
          (mirror) =>
            withContainer(run, async (container) => {
              await container.writeFile(
                "/usr/local/bin/apt-get",
                `#!/bin/sh
case "$*" in
  *update*)
    echo "E: Failed to fetch https://alice:s3cret@repo.corp.example/debian  401 Unauthorized"
    exit 100
    ;;
esac
exec /usr/bin/apt-get "$@"
`,
              );
              await container.mustSh("chmod 755 /usr/local/bin/apt-get");
              await container.mustSh(WRITE_PLAIN_SCRIPT);

              const applied = await container.sh(
                proxied(mirror.url, `${TO_FIXED} --security official`),
              );

              assertExit(applied, 4);
              assert.doesNotMatch(applied.stdout + applied.stderr, /s3cret/);
              assert.match(applied.stderr, /\*\*\*@repo\.corp\.example/);
            }),
        ),
    );
  }
});

void describe("apt failures", { concurrency: concurrency() }, () => {
  const brokenSources = [
    {
      name: "a host name that does not resolve",
      args: "--mirror http://mirror.invalid/debian",
      message: /Cannot reach http:\/\/mirror\.invalid\/debian$/m,
      setup: ":",
    },
    {
      name: "HTTPS without CA certificates",
      args: `--mirror ${FIXED_MIRROR}`,
      message: /install the ca-certificates package$/m,
      setup: "rm -f /etc/ssl/certs/ca-certificates.crt",
    },
    {
      name: "a custom HTTPS mirror without CA certificates",
      args: `--mirror ${treeOf(FIXED, "debian")}`,
      message: /ca-certificates package, or give --mirror an http:\/\/ URL$/m,
      setup: "rm -f /etc/ssl/certs/ca-certificates.crt",
    },
  ];

  for (const run of debian13) {
    for (const { name, args, message, setup } of brokenSources) {
      void test(
        `${run.label}: ${name} stops the switch and changes nothing`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(setup);
            const original = await snapshot(container, "/etc/apt");

            const applied = await mirrorctl(container, `apply ${args} --yes`);

            assertExit(applied, 4);
            assert.match(applied.stderr, message);
            assert.equal(await snapshot(container, "/etc/apt"), original);
          }),
      );
    }

    void test(
      `${run.label}: a second run is refused while one holds the lock`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh("mkdir -p /var/backups/mirrorctl");

          const result = await container.sh(
            "flock /var/backups/mirrorctl/lock " +
              `bash /mirrorctl/mirrorctl.sh apply --mirror ${FIXED_MIRROR} --yes`,
          );

          assertExit(result, 4);
          assert.match(result.stderr, /Another mirrorctl run/);
        }),
    );

    // What turns the source file of the release into a link to a file elsewhere.
    const link =
      "mkdir -p /etc/apt/elsewhere && " +
      `mv ${DEBIAN_SOURCES} /etc/apt/elsewhere/ && ` +
      `ln -s /etc/apt/elsewhere/debian.sources ${DEBIAN_SOURCES}`;
    const linked = [
      { name: "a switch", setup: ":", args: "apply --mirror official --reset" },
      {
        name: "a restore",
        setup: plainMirrorctl(`apply --mirror ${FIXED_MIRROR} --yes`),
        args: "restore",
      },
    ];

    for (const { name, setup, args } of linked) {
      void test(
        `${run.label}: ${name} leaves a source file that is a symbolic link alone`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await interceptVerification(container, "exit 0");
            await container.mustSh(`${setup} && ${link}`);
            const original = await snapshot(container, "/etc/apt");

            const result = await mirrorctl(container, `${args} --yes`);

            assertExit(result, 4);
            assert.match(
              result.stderr,
              /debian\.sources is a symbolic link, which mirrorctl does not replace/,
            );
            assert.equal(await snapshot(container, "/etc/apt"), original);
          }),
      );
    }

    void test(
      `${run.label}: a change without a terminal needs --yes`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(
            "apt-get update -qq && apt-get install -y -qq ca-certificates",
          );
          const original = await snapshot(container, "/etc/apt");

          const result = await mirrorctl(
            container,
            `apply --mirror ${FIXED_MIRROR}`,
          );

          assertExit(result, 4);
          assert.match(result.stderr, /--yes/);
          assert.equal(await snapshot(container, "/etc/apt"), original);
        }),
    );

    void test(
      `${run.label}: a mirror without the files fails and changes nothing`,
      { skip: run.skip },
      () =>
        withFakeMirror(notFound, (mirror) =>
          withContainer(run, async (container) => {
            const original = await snapshot(container, "/etc/apt");

            const applied = await mirrorctl(
              container,
              `apply ${customMirror(mirror.url)} --yes`,
            );

            assertExit(applied, 4);
            assert.match(applied.stderr, /does not provide the suite trixie$/m);
            assert.equal(await snapshot(container, "/etc/apt"), original);
            assert.ok(mirror.requests.length > 0, "the mirror was not asked");
          }),
        ),
    );

    // A mirror that has the release files but none of the packages.
    const releaseOnly: Handler = (request, response) => {
      if (request.url?.endsWith("/InRelease") === true) {
        repository(() => new Date())(request, response);
      } else {
        notFound(request, response);
      }
    };

    for (const tool of ["curl", "wget"]) {
      void test(
        `${run.label}: ${tool} finds a mirror that lacks the packages`,
        { skip: run.skip },
        () =>
          withFakeMirror(releaseOnly, (mirror) =>
            withContainer(run, async (container) => {
              await container.mustSh(
                `apt-get update -qq && apt-get install -y -qq ${tool}`,
              );

              const applied = await mirrorctl(
                container,
                `apply ${customMirror(mirror.url)} --yes`,
              );

              assertExit(applied, 4);
              assert.match(
                applied.stderr,
                /does not provide main packages of trixie for \w+$/m,
              );
            }),
          ),
      );
    }

    // All addresses are reached through the fake mirror as a proxy, which makes
    // it the official source too and fixes both publication dates. The hours say
    // how long ago the official source and the mirrored security suite were
    // published.
    const officialSecurity = "http://deb.debian.org/debian-security";
    const mirroredSecurity = plain(treeOf(FIXED, "debian-security"));
    const ages = [
      { official: 72, mirrored: 240, security: officialSecurity },
      { official: 1, mirrored: 721, security: officialSecurity },
      { official: 1, mirrored: 12, security: mirroredSecurity },
    ];

    for (const { official, mirrored, security } of ages) {
      void test(
        `${run.label}: security updates published ${String(mirrored)} hours ago, ${String(official)} hours officially, come from ${security}`,
        { skip: run.skip },
        () => {
          const started = Date.now();
          const hoursAgo = (hours: number) =>
            new Date(started - hours * 3_600_000);

          const published = (url: string) => {
            const behind =
              !url.startsWith("http://deb.debian.org/") &&
              url.includes("debian-security");

            return hoursAgo(behind ? mirrored : official);
          };

          return withFakeMirror(repository(published), (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");

              const planned = await container.sh(
                proxied(mirror.url, `apply --mirror ${FIXED_MIRROR} --dry-run`),
              );

              assertExit(planned, 0);
              const sources = plannedContent(
                planned.stdout,
                "/etc/apt/sources.list.d/debian.sources",
              );

              assert.match(
                sources,
                new RegExp(
                  `^URIs: ${literal(plain(treeOf(FIXED, "debian")))}$`,
                  "m",
                ),
              );
              assert.ok(sources.includes(`\nURIs: ${security}\n`), sources);
            }),
          );
        },
      );
    }

    // The official source has just published every suite. A suite of updates
    // lags after a day, any other after a week.
    const stale = [
      { hours: 49, reported: ["trixie-updates 2 days"] },
      { hours: 193, reported: ["trixie 8 days", "trixie-updates 8 days"] },
    ];

    for (const { hours, reported } of stale) {
      void test(
        `${run.label}: a mirror whose suites are ${String(hours)} hours old is reported for ${reported.join(" and ")}`,
        { skip: run.skip },
        () => {
          const started = Date.now();

          const published = (url: string) => {
            const age = url.startsWith("http://deb.debian.org/") ? 1 : hours;

            return new Date(started - age * 3_600_000);
          };

          return withFakeMirror(repository(published), (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");

              const planned = await container.sh(
                proxied(mirror.url, `apply --mirror ${FIXED_MIRROR} --dry-run`),
              );

              assertExit(planned, 0);
              const warnings = [
                ...planned.stderr.matchAll(
                  /lags behind the official source for (\S+) by (\d+ days?)$/gm,
                ),
              ].map((match) => `${String(match[1])} ${String(match[2])}`);

              assert.deepEqual(warnings.sort(), reported);
              assert.match(
                planned.stderr,
                /lags behind for trixie-security by \d+ days?; security updates stay on/,
              );
            }),
          );
        },
      );
    }

    void test(
      `${run.label}: an expired release in the archive is accepted with a warning`,
      { skip: run.skip },
      () => {
        const archived = repository(
          () => new Date("2024-01-01"),
          new Date("2024-01-08"),
        );

        // The release has left every address but the archive.
        const handler: Handler = (request, response) => {
          if (request.url?.startsWith("http://archive.debian.org/") === true) {
            archived(request, response);
          } else {
            notFound(request, response);
          }
        };

        return withFakeMirror(handler, (mirror) =>
          withContainer(run, async (container) => {
            await interceptVerification(container, "exit 0");

            const planned = await container.sh(
              `http_proxy=${mirror.url} bash /mirrorctl/mirrorctl.sh ` +
                "apply --mirror http://mirror.test/debian --dry-run",
            );

            assertExit(planned, 0);
            assert.match(planned.stderr, /expired/);
            assert.match(
              plannedContent(
                planned.stdout,
                "/etc/apt/sources.list.d/debian.sources",
              ),
              /^URIs: http:\/\/archive\.debian\.org\/debian\n(.+\n)*Check-Valid-Until: no$/m,
            );
          }),
        );
      },
    );

    const interrupted = [
      { name: "a failing verification", snippet: "exit 100" },
      {
        name: "SIGTERM during the verification",
        snippet: 'kill -TERM "$PPID"; sleep 1; exit 0',
      },
      {
        name: "SIGINT during the verification",
        snippet: 'kill -INT "$PPID"; sleep 1; exit 0',
      },
      {
        name: "SIGPIPE during the verification",
        snippet: 'kill -PIPE "$PPID"; sleep 1; exit 0',
      },
    ];

    for (const { name, snippet } of interrupted) {
      void test(
        `${run.label}: ${name} rolls the files back`,
        { skip: run.skip },
        () =>
          withFakeMirror(
            repository(() => new Date()),
            (mirror) =>
              withContainer(run, async (container) => {
                await interceptVerification(container, snippet);
                const original = await snapshot(container, "/etc/apt");

                const applied = await mirrorctl(
                  container,
                  `apply ${customMirror(mirror.url)} --yes`,
                );

                assertExit(applied, 5);
                assert.equal(await snapshot(container, "/etc/apt"), original);
              }),
          ),
      );
    }

    // A terminal that is gone takes no more messages, as this device does.
    void test(
      `${run.label}: files are rolled back when no message can be written`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          repository(() => new Date()),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 100");
              const original = await snapshot(container, "/etc/apt");

              const applied = await mirrorctl(
                container,
                `apply ${customMirror(mirror.url)} --yes 2>/dev/full`,
              );

              assertExit(applied, 5);
              assert.equal(await snapshot(container, "/etc/apt"), original);
            }),
        ),
    );

    for (const signal of ["HUP", "INT", "TERM"]) {
      void test(
        `${run.label}: SIG${signal} during a rollback does not cut it short`,
        { skip: run.skip },
        () =>
          withFakeMirror(
            repository(() => new Date()),
            (mirror) =>
              withContainer(run, async (container) => {
                await interceptVerification(
                  container,
                  "touch /tmp/rolling-back; exit 100",
                );
                // Every file that the rollback moves into place sends one.
                await container.writeFile(
                  "/usr/local/bin/mv",
                  `#!/bin/sh
[ ! -e /tmp/rolling-back ] || kill -${signal} "$PPID"
exec /usr/bin/mv "$@"
`,
                );
                await container.mustSh("chmod 755 /usr/local/bin/mv");
                const original = await snapshot(container, "/etc/apt");

                const applied = await mirrorctl(
                  container,
                  `apply ${customMirror(mirror.url)} --yes`,
                );

                assertExit(applied, 5);
                assert.match(applied.stderr, /was rolled back/);
                assert.equal(await snapshot(container, "/etc/apt"), original);
              }),
          ),
      );
    }

    void test(
      `${run.label}: restore undoes the latest apply that was not rolled back`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          repository(() => new Date()),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(
                container,
                "[ ! -e /tmp/broken ] || exit 100; exit 0",
              );
              const original = await snapshot(container, "/etc/apt");

              await container.mustSh(proxied(mirror.url, TO_FIXED));
              await container.mustSh("touch /tmp/broken");
              assertExit(
                await container.sh(
                  proxied(mirror.url, "apply --mirror official --yes"),
                ),
                5,
              );

              const listed = await mirrorctl(container, "backups");
              const restored = await mirrorctl(container, "restore --yes");

              assert.doesNotMatch(listed.stdout, /^0002-/m);
              assertExit(restored, 0);
              assert.equal(await snapshot(container, "/etc/apt"), original);
            }),
        ),
    );

    // Two applies and the restore of the second one, after which the sources
    // hold what the first apply wrote.
    const twiceAppliedOnceRestored = (proxy: string) =>
      [TO_FIXED, "apply --mirror official --yes", "restore --yes"]
        .map((args) => proxied(proxy, args))
        .join(" && ");
    const changes = [
      { name: "nothing else changed", edit: ":", warnings: 0 },
      {
        name: "a file was edited since",
        edit: `echo '# local note' >>${DEBIAN_SOURCES}`,
        warnings: 1,
      },
    ];

    for (const { name, edit, warnings } of changes) {
      void test(
        `${run.label}: restore after an earlier restore, when ${name}, warns ${String(warnings)} times`,
        { skip: run.skip },
        () =>
          withFakeMirror(
            repository(() => new Date()),
            (mirror) =>
              withContainer(run, async (container) => {
                await interceptVerification(container, "exit 0");
                const original = await snapshot(container, "/etc/apt");

                await container.mustSh(
                  `${twiceAppliedOnceRestored(mirror.url)} && ${edit}`,
                );

                const restored = await mirrorctl(
                  container,
                  "restore 0001 --yes",
                );

                assertExit(restored, 0);
                assert.equal(
                  restored.stderr.match(/changed after mirrorctl wrote it/g)
                    ?.length ?? 0,
                  warnings,
                );
                assert.equal(await snapshot(container, "/etc/apt"), original);
              }),
          ),
      );
    }

    // A line of the differences between two versions of a file.
    const difference = /^(--- |@@ |[-+]URIs:)/m;

    for (const flag of ["--yes", "-y"]) {
      void test(
        `${run.label}: apply ${flag} names the changed files instead of showing the differences`,
        { skip: run.skip },
        () =>
          withFakeMirror(
            repository(() => new Date()),
            (mirror) =>
              withContainer(run, async (container) => {
                await interceptVerification(container, "exit 0");

                const applied = await container.sh(
                  proxied(mirror.url, `apply --mirror ${FIXED_MIRROR} ${flag}`),
                );

                assertExit(applied, 0);
                assert.match(
                  applied.stdout,
                  /^write: \/etc\/apt\/sources\.list\.d\/debian\.sources$/m,
                );
                assert.doesNotMatch(applied.stdout, difference);
                assert.match(
                  await container.readFile(DEBIAN_SOURCES),
                  new RegExp(literal(hostOf(FIXED))),
                );
              }),
          ),
      );
    }

    void test(
      `${run.label}: restore --yes names the changed files instead of showing the differences`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          repository(() => new Date()),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");
              await container.mustSh(proxied(mirror.url, TO_FIXED));

              const restored = await mirrorctl(container, "restore --yes");

              assertExit(restored, 0);
              assert.match(
                restored.stdout,
                /^write: \/etc\/apt\/sources\.list\.d\/debian\.sources$/m,
              );
              assert.doesNotMatch(restored.stdout, difference);
            }),
        ),
    );

    const toFixed = `apply --mirror ${FIXED_MIRROR}`;
    const previews = [
      {
        name: "a dry run, even with --yes,",
        command: (proxy: string) =>
          proxied(proxy, `${toFixed} --dry-run --yes`),
      },
      {
        name: "a question about the changes",
        command: (proxy: string) =>
          `${WRITE_PLAIN_SCRIPT} && export http_proxy=${proxy} && printf 'n\\n' | ` +
          `script -qec 'bash ${PLAIN_SCRIPT} ${toFixed}' /dev/null`,
      },
    ];

    for (const { name, command } of previews) {
      void test(
        `${run.label}: ${name} shows the differences`,
        { skip: run.skip },
        () =>
          withFakeMirror(
            repository(() => new Date()),
            (mirror) =>
              withContainer(run, async (container) => {
                await interceptVerification(container, "exit 0");

                const result = await container.sh(command(mirror.url));

                assertExit(result, 0);
                assert.match(
                  result.stdout,
                  new RegExp(
                    `\\+URIs: ${literal(plain(treeOf(FIXED, "debian")))}`,
                  ),
                );
              }),
          ),
      );
    }

    // apt itself skips a file with such a name, which mirrorctl still reads.
    void test(
      `${run.label}: restore.sh puts back a file whose name needs quoting`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          repository(() => new Date()),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");
              await container.mustSh(
                `cp ${DEBIAN_SOURCES} "/etc/apt/sources.list.d/mirrör's list.sources"`,
              );
              const original = await snapshot(container, "/etc/apt");

              await container.mustSh(proxied(mirror.url, TO_FIXED));
              assert.notEqual(await snapshot(container, "/etc/apt"), original);

              const restored = await container.sh(
                "sh /var/backups/mirrorctl/0001-*/restore.sh",
              );

              assertExit(restored, 0);
              assert.equal(await snapshot(container, "/etc/apt"), original);
            }),
        ),
    );
  }
});
