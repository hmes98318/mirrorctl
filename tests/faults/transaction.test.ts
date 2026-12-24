/**
 * Failure seam for the transaction around a change: a write that fails halfway,
 * a place for the backups that cannot be used, and a dry run that must write
 * nothing. They run through apt, which the other backends share the flow with.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { interceptVerification } from "../support/apt-faults.ts";
import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { repository, withFakeMirror } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { assertExit, mirrorctl, snapshot } from "../support/mirrorctl.ts";
import { plannedFiles } from "../support/output.ts";

const DEBIAN_SOURCES = "/etc/apt/sources.list.d/debian.sources";

/**
 * Makes the move of the second file into place fail, as a disk that fills up
 * would. Only the files that mirrorctl installs are counted; the rollback that
 * follows moves its own files and gets through.
 */
async function failSecondInstall(container: Container): Promise<void> {
  await container.writeFile(
    "/usr/local/bin/mv",
    `#!/bin/sh
case "$*" in
  *.mirrorctl.*)
    count=$(cat /tmp/installs 2>/dev/null || echo 0)
    count=$((count + 1))
    echo "$count" >/tmp/installs
    [ "$count" -ne 2 ] || exit 1
    ;;
esac
exec /usr/bin/mv "$@"
`,
  );
  await container.mustSh("chmod 755 /usr/local/bin/mv");
}

/** The options that send both Debian trees to a mirror at a URL. */
function customMirror(url: string): string {
  return `--mirror ${url}/debian --security ${url}/debian-security`;
}

const debian13 = await runsFor("debian", ["debian-13"]);

void describe("the transaction", { concurrency: concurrency() }, () => {
  for (const run of debian13) {
    void test(
      `${run.label}: a write that fails halfway puts every file back`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          repository(() => new Date()),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");
              // A second file with an official entry, so that two files change.
              await container.mustSh(
                "echo 'deb http://deb.debian.org/debian trixie main' >/etc/apt/sources.list",
              );
              await failSecondInstall(container);
              const original = await snapshot(container, "/etc/apt");

              const applied = await mirrorctl(
                container,
                `apply ${customMirror(mirror.url)} --yes`,
              );
              const listed = await mirrorctl(container, "backups");

              assertExit(applied, 5);
              assert.match(
                applied.stderr,
                /Writing the new configuration failed/,
              );
              assert.equal(await snapshot(container, "/etc/apt"), original);
              assert.equal(
                listed.stdout,
                "No backups under /var/backups/mirrorctl.\n",
              );
            }),
        ),
    );

    // Something that is not a directory stands where the backups belong.
    for (const args of [
      "apply --mirror official --reset --yes",
      "restore --yes",
    ]) {
      void test(
        `${run.label}: "${args}" stops before any change when the backups have no place`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(
              "mkdir -p /var/backups && : >/var/backups/mirrorctl",
            );
            const original = await snapshot(container, "/etc/apt");

            const result = await mirrorctl(container, args);

            assertExit(result, 4);
            assert.equal(result.stdout, "");
            assert.equal(
              result.stderr,
              "Error: Cannot create the backup directory /var/backups/mirrorctl; the system was not changed\n",
            );
            assert.equal(await snapshot(container, "/etc/apt"), original);
          }),
      );
    }

    void test(
      `${run.label}: a backup that cannot be saved leaves nothing behind and changes nothing`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          repository(() => new Date()),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");
              // Copying the files into the backup is what fails.
              await container.writeFile(
                "/usr/local/bin/cp",
                "#!/bin/sh\nexit 1\n",
              );
              await container.mustSh("chmod 755 /usr/local/bin/cp");
              const original = await snapshot(container, "/etc/apt");

              const applied = await mirrorctl(
                container,
                `apply ${customMirror(mirror.url)} --yes`,
              );

              assertExit(applied, 4);
              assert.match(
                applied.stderr,
                /Cannot write a backup; the system was not changed/,
              );
              assert.equal(await snapshot(container, "/etc/apt"), original);
              assert.equal(
                await container.mustSh(
                  "find /var/backups/mirrorctl -mindepth 1 -type d",
                ),
                "",
              );
            }),
        ),
    );

    void test(
      `${run.label}: a restore that cannot save the current files changes nothing`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          repository(() => new Date()),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");
              assertExit(
                await mirrorctl(
                  container,
                  `apply ${customMirror(mirror.url)} --yes`,
                ),
                0,
              );
              const applied = await snapshot(container, "/etc/apt");

              // Only the copy that a restore would be rolled back from fails.
              await container.writeFile(
                "/usr/local/bin/cp",
                '#!/bin/sh\ncase "$*" in *rollback-*) exit 1 ;; esac\nexec /usr/bin/cp "$@"\n',
              );
              await container.mustSh("chmod 755 /usr/local/bin/cp");

              const restored = await mirrorctl(container, "restore --yes");

              assertExit(restored, 4);
              assert.match(
                restored.stderr,
                /Cannot save the current files; the system was not changed/,
              );
              assert.equal(await snapshot(container, "/etc/apt"), applied);
            }),
        ),
    );

    void test(
      `${run.label}: a dry run on the running system writes neither files nor backups`,
      { skip: run.skip },
      () =>
        withFakeMirror(
          repository(() => new Date()),
          (mirror) =>
            withContainer(run, async (container) => {
              await interceptVerification(container, "exit 0");
              const original = await snapshot(container, "/etc/apt");

              const planned = await mirrorctl(
                container,
                `apply ${customMirror(mirror.url)} --dry-run`,
              );

              assertExit(planned, 0);
              assert.deepEqual(plannedFiles(planned.stdout), [DEBIAN_SOURCES]);
              assert.equal(await snapshot(container, "/etc/apt"), original);
              assertExit(
                await container.sh("test -e /var/backups/mirrorctl"),
                1,
              );
            }),
        ),
    );
  }
});
