/**
 * Fixture seam for apk: classification and rewriting of the repository files of
 * sample system roots, inspected offline with `--root`.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED_MIRROR, FIXED, treeOf } from "../support/mirror.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";
import { plannedContent, plannedFiles } from "../support/output.ts";

// Alpine itself, with the oldest and the newest BusyBox among the releases.
const hosts = await runsFor("alpine", ["alpine-3.20", "alpine-3.24"]);

const REPOSITORIES = "/etc/apk/repositories";

const EXTRA = "/etc/apk/repositories.d/extra.list";

const KEPT = `
# Company packages
https://packages.corp.example/alpine/v3.24/internal
https://mirror.corp.example/alpine/v3.24/main
https://mirrors.tuna.tsinghua.edu.cn/postmarketos/v25.12
/srv/packages
`;

void describe("apk repository files", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    void test(
      `${run.label}: status separates official repositories from kept ones`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "status --root /roots/alpine-3.24-custom",
          );

          assertExit(result, 0);
          assert.equal(
            result.stdout,
            `System: Alpine Linux v3.24, x86_64
Package manager: apk
Repositories: 5 official, 4 kept

/etc/apk/repositories
  ● v3.24/main            Official source               http://dl-cdn.alpinelinux.org/alpine/v3.24/main/
  ● v3.24/community       Tsinghua University TUNA, CN  https://mirrors.tuna.tsinghua.edu.cn/alpine/v3.24/community
  ○ edge/main             disabled                      https://dl-cdn.alpinelinux.org/alpine/edge/main
  ● edge/testing          Official source               https://dl-cdn.alpinelinux.org/alpine/edge/testing  @testing
  - v3.24/internal        kept                          https://packages.corp.example/alpine/v3.24/internal
  - v3.24/main            kept                          https://mirror.corp.example/alpine/v3.24/main
  - postmarketos/v25.12   kept                          https://mirrors.tuna.tsinghua.edu.cn/postmarketos/v25.12
  - srv/packages          kept                          /srv/packages

/etc/apk/repositories.d/extra.list
  ● v3.24 main community  Official source               https://dl-cdn.alpinelinux.org/alpine/v3.24  v2
`,
          );
        }),
    );

    void test(
      `${run.label}: official lines are rewritten where they are`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/alpine-3.24-custom --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [REPOSITORIES, EXTRA]);
          assert.equal(
            plannedContent(result.stdout, REPOSITORIES),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
# Local settings
#/media/cdrom/apks
${treeOf(FIXED, "alpine")}/v3.24/main
${treeOf(FIXED, "alpine")}/v3.24/community
#${treeOf(FIXED, "alpine")}/edge/main
@testing ${treeOf(FIXED, "alpine")}/edge/testing
${KEPT}`,
          );
          assert.equal(
            plannedContent(result.stdout, EXTRA),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
v2 ${treeOf(FIXED, "alpine")}/v3.24 main community
`,
          );
          assert.match(
            result.stderr,
            /kept https:\/\/mirror\.corp\.example\/alpine\/v3\.24\/main.*--replace-url/,
          );
        }),
    );

    void test(
      `${run.label}: switches back from a listed mirror whose Alpine directory has another name`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(
            "cp -r /roots/alpine-3.24 /tmp/root && " +
              "sed -i 's#https://dl-cdn[.]alpinelinux[.]org/alpine/#https://ftp.acc.umu.se/mirror/alpinelinux.org/#' " +
              "/tmp/root/etc/apk/repositories",
          );

          const result = await mirrorctl(
            container,
            "apply --root /tmp/root --mirror official --dry-run",
          );

          assertExit(result, 0);
          const planned = plannedContent(result.stdout, REPOSITORIES);

          assert.doesNotMatch(planned, /umu/);
          assert.match(
            planned,
            /^https:\/\/dl-cdn\.alpinelinux\.org\/alpine\/v3\.24\/main$/m,
          );
        }),
    );

    void test(
      `${run.label}: --replace-url switches a mirror that is not on the list`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/alpine-3.24-custom --mirror ${FIXED_MIRROR} ` +
              "--replace-url https://mirror.corp.example/alpine/v3.24/main --dry-run",
          );

          assertExit(result, 0);
          assert.doesNotMatch(
            plannedContent(result.stdout, REPOSITORIES),
            /mirror\.corp\.example/,
          );
        }),
    );

    void test(
      `${run.label}: the official source of a fresh system changes nothing`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/alpine-3.24 --mirror official --dry-run",
          );

          assertExit(result, 0);
          assert.match(result.stdout, /No changes needed/);
        }),
    );

    void test(
      `${run.label}: --reset puts the default repositories in place of the official ones`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/alpine-3.24-custom --reset --dry-run",
          );

          assertExit(result, 0);
          assert.equal(
            plannedContent(result.stdout, REPOSITORIES),
            `# Managed by mirrorctl, source: official
# Local settings
#/media/cdrom/apks
https://dl-cdn.alpinelinux.org/alpine/v3.24/main
https://dl-cdn.alpinelinux.org/alpine/v3.24/community
${KEPT}`,
          );
          // A file of its own that only held official repositories is removed.
          assert.match(
            result.stdout,
            /^--- \/etc\/apk\/repositories\.d\/extra\.list \(remove\)$/m,
          );
        }),
    );
  }
});
