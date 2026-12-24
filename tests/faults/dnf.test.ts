/**
 * Failure seam for dnf and yum: broken mirrors and faults injected around the
 * package manager.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { notFound, withFakeMirror } from "../support/fake-mirror.ts";
import type { Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import type { TestRun } from "../support/matrix.ts";
import { FIXED, hostOf, literal, treeOf } from "../support/mirror.ts";
import {
  PLAIN_SCRIPT,
  WRITE_PLAIN_SCRIPT,
  assertExit,
  mirrorctl,
  snapshot,
} from "../support/mirrorctl.ts";
import { interceptMakecache, metadata, now } from "../support/repo-faults.ts";
import { repoSettings } from "../support/repo-files.ts";

const rocky = await runsFor("rocky", ["rocky-9"]);
// The oldest Bash among the supported releases.
const centos = await runsFor("centos", ["centos-7"]);
const releases = [...rocky, ...centos];

/** The package manager command of a release. */
function packageManager(run: TestRun): string {
  return run.id === "centos-7" ? "yum" : "dnf";
}

/** The repository of the release that holds the base system. */
function baseRepository(run: TestRun): string {
  return run.id === "centos-7" ? "base" : "baseos";
}

/**
 * Replaces mv with a stand-in that counts the attempts to move a repository file
 * into place, and fails those for which the shell test of `$n` holds.
 */
async function failMoves(container: Container, failing: string): Promise<void> {
  await container.writeFile(
    "/usr/local/bin/mv",
    `#!/bin/sh
case "$*" in
  */etc/yum.repos.d/*)
    n=$(($(cat /tmp/moves 2>/dev/null || echo 0) + 1))
    echo "$n" >/tmp/moves
    if ${failing}; then
      exit 1
    fi
    ;;
esac
exec /usr/bin/mv "$@"
`,
  );
  await container.mustSh("chmod 755 /usr/local/bin/mv");
}

/** The repository file that the release package of EPEL 9 installs. */
const EPEL_REPO = `[epel]
name=EPEL
metalink=https://mirrors.fedoraproject.org/metalink?repo=epel-$releasever&arch=$basearch
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-EPEL-9
`;

/**
 * Stands in, as the HTTP proxy of the container, for the mirror and the official
 * sources. All repositories are new, except that EPEL on the mirror is as many
 * hours old as `hours` says, or is missing.
 */
function epelOnMirror(hours: number | "missing"): Handler {
  return (request, response) => {
    const url = request.url ?? "";
    const mirrored =
      url.includes(`//${hostOf(FIXED)}/`) && url.includes("/Everything/");

    if (mirrored && hours === "missing") {
      notFound(request, response);
    } else {
      metadata(now() - (mirrored ? Number(hours) * 3600 : 0))(
        request,
        response,
      );
    }
  };
}

/**
 * Switches a system that has EPEL to a mirror of the list, with every address
 * reached through the fake, the official source of EPEL included.
 */
function switchWithEpel(
  run: TestRun,
  handler: Handler,
  body: (output: { stdout: string; stderr: string; epel: string }) => void,
): Promise<void> {
  return withFakeMirror(handler, (proxy) =>
    withContainer(run, async (container) => {
      await interceptMakecache(container, "dnf", 0);
      await container.writeFile("/etc/yum.repos.d/epel.repo", EPEL_REPO);
      await container.mustSh(
        `${WRITE_PLAIN_SCRIPT} && sed -i 's#=https://dl.fedoraproject.org/#=http://dl.fedoraproject.org/#' ${PLAIN_SCRIPT}`,
      );

      const result = await container.sh(
        `http_proxy=${proxy.url} https_proxy=${proxy.url} bash ${PLAIN_SCRIPT} apply --mirror ${FIXED.id} --yes`,
      );

      assertExit(result, 0);
      body({
        ...result,
        epel: await container.mustSh("cat /etc/yum.repos.d/epel.repo"),
      });
    }),
  );
}

/** The address of EPEL on the mirror, as the fake serves it. */
const MIRRORED_EPEL = new RegExp(
  `^baseurl=http://${literal(treeOf(FIXED, "epel").replace("https://", ""))}/`,
  "m",
);

void describe("EPEL on a mirror", { concurrency: concurrency() }, () => {
  for (const run of rocky) {
    void test(
      `${run.label}: a mirror without EPEL leaves it on the official source`,
      { skip: run.skip },
      () =>
        switchWithEpel(run, epelOnMirror("missing"), ({ stdout, epel }) => {
          assert.match(
            stdout,
            /^\[epel\] is not on [a-z0-9-]+; it keeps the official source$/m,
          );
          assert.equal(epel, EPEL_REPO);
        }),
    );

    void test(
      `${run.label}: EPEL that is 8 days behind stays on the official source`,
      { skip: run.skip },
      () =>
        switchWithEpel(run, epelOnMirror(193), ({ stderr, epel }) => {
          assert.match(
            stderr,
            /lags behind the official source for \[epel\] by 8 days; it keeps the official source$/m,
          );
          assert.equal(epel, EPEL_REPO);
        }),
    );

    void test(
      `${run.label}: EPEL that is 2 days behind is switched with a warning`,
      { skip: run.skip },
      () =>
        switchWithEpel(run, epelOnMirror(49), ({ stderr, epel }) => {
          assert.match(
            stderr,
            /lags behind the official source for \[epel\] by 2 days$/m,
          );
          assert.match(epel, MIRRORED_EPEL);
        }),
    );
  }
});

void describe("dnf failures", { concurrency: concurrency() }, () => {
  for (const run of releases) {
    const command = packageManager(run);

    void test(
      `${run.label}: a host name that does not resolve changes nothing`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const original = await snapshot(container, "/etc/yum.repos.d");

          const applied = await mirrorctl(
            container,
            "apply --mirror http://mirror.invalid/repo --yes",
          );

          assertExit(applied, 4);
          assert.match(
            applied.stderr,
            /Cannot reach http:\/\/mirror\.invalid\//,
          );
          assert.equal(await snapshot(container, "/etc/yum.repos.d"), original);
        }),
    );

    void test(
      `${run.label}: a mirror without the repository changes nothing`,
      { skip: run.skip },
      () =>
        withFakeMirror(notFound, (mirror) =>
          withContainer(run, async (container) => {
            const original = await snapshot(container, "/etc/yum.repos.d");

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/repo --yes`,
            );

            assertExit(applied, 4);
            assert.match(
              applied.stderr,
              /does not provide the repository \[[a-z-]+\]$/m,
            );
            assert.equal(
              await snapshot(container, "/etc/yum.repos.d"),
              original,
            );
          }),
        ),
    );

    void test(
      `${run.label}: files that are written are relabeled, and a failure to do so is reported`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(now()), (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, command, 0);
            await container.writeFile(
              "/usr/local/bin/restorecon",
              '#!/bin/sh\necho "$1" >>/tmp/relabeled\nexit 1\n',
            );
            await container.mustSh("chmod 755 /usr/local/bin/restorecon");

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/repo --yes`,
            );

            assertExit(applied, 0);
            assert.match(
              await container.readFile("/tmp/relabeled"),
              /^\/etc\/yum\.repos\.d\/\S+\.repo$/m,
            );
            assert.match(
              applied.stderr,
              /restorecon failed for \/etc\/yum\.repos\.d\//,
            );
          }),
        ),
    );

    void test(
      `${run.label}: metadata that the package manager cannot use fails the trial`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(now()), (mirror) =>
          withContainer(run, async (container) => {
            const original = await snapshot(container, "/etc/yum.repos.d");

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/repo --yes`,
            );

            assertExit(applied, 4);
            assert.match(applied.stderr, /The trial failed/);
            assert.equal(
              await snapshot(container, "/etc/yum.repos.d"),
              original,
            );
          }),
        ),
    );

    void test(
      `${run.label}: a failed verification rolls the change back`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(now()), (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, command, 1);
            const original = await snapshot(container, "/etc/yum.repos.d");

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/repo --yes`,
            );

            assertExit(applied, 5);
            assert.match(applied.stderr, /rolled back/);
            assert.equal(
              await snapshot(container, "/etc/yum.repos.d"),
              original,
            );
          }),
        ),
    );

    // The scripts are written by Bash, whose version differs between releases.
    void test(
      `${run.label}: restore.sh puts back a file whose name needs quoting`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(now()), (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, command, 0);
            await container.mustSh(
              `mv "$(grep -lx '\\[${baseRepository(run)}\\]' /etc/yum.repos.d/*.repo)" ` +
                `"/etc/yum.repos.d/mirrör's base.repo"`,
            );
            const original = await snapshot(container, "/etc/yum.repos.d");

            assertExit(
              await mirrorctl(
                container,
                `apply --mirror ${mirror.url}/repo --yes`,
              ),
              0,
            );
            assert.notEqual(
              await snapshot(container, "/etc/yum.repos.d"),
              original,
            );

            const restored = await container.sh(
              "sh /var/backups/mirrorctl/0001-*/restore.sh",
            );

            assertExit(restored, 0);
            assert.equal(
              await snapshot(container, "/etc/yum.repos.d"),
              original,
            );
          }),
        ),
    );

    void test(
      `${run.label}: a disabled repository that the mirror lacks stays official`,
      { skip: run.skip },
      () => {
        // Repository directories carry the name of the repository, in the case
        // that the distribution uses.
        const absent = run.id === "centos-7" ? "/centosplus/" : "/CRB/";
        const id = run.id === "centos-7" ? "centosplus" : "crb";

        const handler: Handler = (request, response) => {
          if (request.url?.includes(absent) === true) {
            notFound(request, response);
          } else {
            metadata(now())(request, response);
          }
        };

        return withFakeMirror(handler, (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, command, 0);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/repo --yes`,
            );

            assertExit(applied, 0);
            assert.match(applied.stdout, new RegExp(`\\[${id}\\] is not on`));
            const sections = [...(await repoSettings(container))];
            const settingsOf = (name: string) =>
              sections.find(([section]) =>
                section.endsWith(`[${name}]`),
              )?.[1] ?? [];

            assert.doesNotMatch(
              settingsOf(id).join("\n"),
              /host\.docker\.internal/,
            );
            assert.match(
              settingsOf(baseRepository(run)).join("\n"),
              /^baseurl=http:\/\/host\.docker\.internal:/m,
            );
          }),
        );
      },
    );

    void test(
      `${run.label}: an enabled source repository that the mirror lacks stays official`,
      { skip: run.skip },
      () => {
        const id = run.id === "centos-7" ? "base-source" : "baseos-source";

        const handler: Handler = (request, response) => {
          if (/\/source\//i.test(request.url ?? "")) {
            notFound(request, response);
          } else {
            metadata(now())(request, response);
          }
        };

        return withFakeMirror(handler, (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, command, 0);
            await container.mustSh(
              `sed -i '/^\\[${id}\\]/,/^enabled/s/^enabled=0/enabled=1/' /etc/yum.repos.d/*.repo`,
            );

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/repo --yes`,
            );

            assertExit(applied, 0);
            assert.match(applied.stdout, new RegExp(`\\[${id}\\] is not on`));
            const source =
              [...(await repoSettings(container))].find(([section]) =>
                section.endsWith(`[${id}]`),
              )?.[1] ?? [];

            assert.ok(source.includes("enabled=1"));
            assert.doesNotMatch(source.join("\n"), /host\.docker\.internal/);
          }),
        );
      },
    );

    // The archive of an ended release never changes, which fixes the time of the
    // official publication.
    if (run.id === "centos-7") {
      void test(
        `${run.label}: a mirror that lags behind is reported`,
        { skip: run.skip },
        () =>
          withFakeMirror(metadata(1), (mirror) =>
            withContainer(run, async (container) => {
              await interceptMakecache(container, command, 0);

              const applied = await mirrorctl(
                container,
                `apply --mirror ${mirror.url}/repo --yes`,
              );

              assertExit(applied, 0);
              assert.match(
                applied.stderr,
                /lags behind the official source for \[base\] by \d+ days$/m,
              );
            }),
          ),
      );
    }
  }
});

/** The transaction around a change, which every backend shares. */
void describe("rollback that fails", { concurrency: concurrency() }, () => {
  for (const run of centos) {
    const command = packageManager(run);

    void test(
      `${run.label}: a rollback that cannot read the list of saved files is reported as failed`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(now()), (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(
              container,
              command,
              1,
              "mv /var/backups/mirrorctl/*/manifest.tsv /tmp/manifest.tsv",
            );
            const original = await snapshot(container, "/etc/yum.repos.d");

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/repo --yes`,
            );

            assertExit(applied, 6);
            assert.doesNotMatch(applied.stderr, /rolled back/);
            assert.match(
              applied.stderr,
              /Rollback failed\. Restore the files with: sh \/var\/backups\/mirrorctl\/\S+\/restore\.sh$/m,
            );
            // Nothing was put back, which the script that is named still does.
            assert.notEqual(
              await snapshot(container, "/etc/yum.repos.d"),
              original,
            );
            await container.mustSh("sh /var/backups/mirrorctl/*/restore.sh");
            assert.equal(
              await snapshot(container, "/etc/yum.repos.d"),
              original,
            );
          }),
        ),
    );

    void test(
      `${run.label}: a restore that cannot be rolled back keeps the copy that its report names`,
      { skip: run.skip },
      () =>
        withFakeMirror(metadata(now()), (mirror) =>
          withContainer(run, async (container) => {
            await interceptMakecache(container, command, 0);
            assertExit(
              await mirrorctl(
                container,
                `apply --mirror ${mirror.url}/repo --yes`,
              ),
              0,
            );
            const applied = await snapshot(container, "/etc/yum.repos.d");

            // The first file reaches its place, and nothing after it does.
            await failMoves(container, '[ "$n" -gt 1 ]');

            const restored = await mirrorctl(container, "restore --yes");

            assertExit(restored, 6);
            assert.match(
              restored.stderr,
              /Rollback failed\. Restore the files with: sh \/var\/backups\/mirrorctl\/rollback-\w+\/restore\.sh$/m,
            );
            assert.notEqual(
              await snapshot(container, "/etc/yum.repos.d"),
              applied,
            );
            // The copy is not one of the backups that the commands work with.
            const listed = await mirrorctl(container, "backups");

            assert.doesNotMatch(listed.stdout, /rollback/);
            await container.mustSh(
              "sh /var/backups/mirrorctl/rollback-*/restore.sh",
            );
            assert.equal(
              await snapshot(container, "/etc/yum.repos.d"),
              applied,
            );
          }),
        ),
    );

    const restores = [
      { name: "a finished restore", failing: "false", status: 0 },
      {
        name: "a restore that is rolled back",
        failing: '[ "$n" -eq 2 ]',
        status: 5,
      },
    ];

    for (const { name, failing, status } of restores) {
      void test(
        `${run.label}: ${name} leaves only the numbered backups`,
        { skip: run.skip },
        () =>
          withFakeMirror(metadata(now()), (mirror) =>
            withContainer(run, async (container) => {
              await interceptMakecache(container, command, 0);
              assertExit(
                await mirrorctl(
                  container,
                  `apply --mirror ${mirror.url}/repo --yes`,
                ),
                0,
              );
              await failMoves(container, failing);

              const restored = await mirrorctl(container, "restore --yes");

              assertExit(restored, status);
              assert.match(
                await container.mustSh("ls /var/backups/mirrorctl"),
                /^0001-\w+\nlock\n?$/,
              );
            }),
          ),
      );
    }
  }
});
