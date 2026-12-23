/**
 * Fixture seam for zypper: classification and the planned repository files of
 * sample system roots, inspected offline with `--root`.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED_MIRROR, FIXED, treeOf } from "../support/mirror.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";
import { plannedContent, plannedFiles } from "../support/output.ts";

// The oldest and the newest Bash among the supported releases.
const hosts = await runsFor("opensuse", [
  "opensuse-leap-15.6",
  "opensuse-tumbleweed",
]);

const REPOS = "/etc/zypp/repos.d";

const CUSTOM = "--root /roots/opensuse-tumbleweed-custom";
const SWITCHED = "--root /roots/opensuse-leap-16.0-switched";

/** The service repository of Leap 16 and the copy that stands in for it. */
const SERVICE = `${REPOS}/openSUSE_repo-oss.repo`;
const COPY = `${REPOS}/mirrorctl-openSUSE_repo-oss.repo`;

const KEY =
  "gpgkey=http://cdn.opensuse.org/distribution/leap/${releasever}/repo/oss/$basearch/repodata/repomd.xml.key";

/** The service repository file as the service wrote it, enabled or not. */
function serviceFile(enabled: 0 | 1): string {
  return `# Repository 'openSUSE:repo-oss' is maintained by the 'openSUSE' service.
# Manual changes may be overwritten by a service refresh.
# See also 'man zypper', section 'Services'.
[openSUSE:repo-oss]
name=repo-oss (\${releasever})
enabled=${String(enabled)}
autorefresh=1
baseurl=http://cdn.opensuse.org/distribution/leap/\${releasever}/repo/oss/$basearch
${KEY}
service=openSUSE
`;
}

/** The paths of repository files, by the aliases that name them. */
function files(...aliases: string[]): string[] {
  return aliases.map((alias) => `${REPOS}/${alias}.repo`);
}

void describe("zypper repository files", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    void test(
      `${run.label}: status tells official repositories from all others`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "status --root /roots/opensuse-tumbleweed-custom",
          );

          assertExit(result, 0);
          assert.match(result.stdout, /^Package manager: zypper$/m);
          const lines = result.stdout.split("\n");

          assert.ok(lines.includes(`${REPOS}/repo-oss.repo`), result.stdout);
          // The rows that the report must have, which are left once found.
          assert.deepEqual(
            [
              /^ {2}● repo-oss +Official source +http:\/\/download\.opensuse\.org\/tumbleweed\/repo\/oss\/$/,
              /^ {2}○ repo-non-oss +disabled +http:\/\/download\.opensuse\.org\/tumbleweed\/repo\/non-oss\/$/,
              /^ {2}● repo-update +USTC, CN +https:\/\/mirrors\.ustc\.edu\.cn\/opensuse\/update\/tumbleweed\/$/,
              /^ {2}● repo-debug +Official source +http:\/\/download\.opensuse\.org\/debug\/tumbleweed\/repo\/oss\/$/,
              /^ {2}- repo-openh264 +kept +http:\/\/codecs\.opensuse\.org\/openh264\/openSUSE_Tumbleweed$/,
              /^ {2}- home_someone +kept +https:\/\/download\.opensuse\.org\/repositories\/home:\/someone\/openSUSE_Tumbleweed\/$/,
              /^ {2}- corporate +kept +https:\/\/repo\.example\.com\/opensuse\/tumbleweed\/repo\/oss\/$/,
            ].filter((row) => !lines.some((line) => row.test(line))),
            [],
            result.stdout,
          );
        }),
    );

    void test(
      `${run.label}: official repositories are rebuilt and keep the user's settings`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply ${CUSTOM} --mirror tuna --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(
            plannedFiles(result.stdout),
            files("repo-debug", "repo-non-oss", "repo-oss", "repo-update"),
          );
          assert.equal(
            plannedContent(result.stdout, `${REPOS}/repo-oss.repo`),
            `# Managed by mirrorctl, mirror: tuna
[repo-oss]
name=openSUSE-Tumbleweed-Oss
enabled=1
autorefresh=1
baseurl=https://mirrors.tuna.tsinghua.edu.cn/opensuse/tumbleweed/repo/oss/
priority=90
keeppackages=1
gpgcheck=1
`,
          );
          assert.equal(
            plannedContent(result.stdout, `${REPOS}/repo-update.repo`),
            `# Managed by mirrorctl, mirror: tuna
[repo-update]
name=openSUSE-Tumbleweed-Update
enabled=1
autorefresh=0
baseurl=https://mirrors.tuna.tsinghua.edu.cn/opensuse/update/tumbleweed/
gpgkey=http://download.opensuse.org/update/tumbleweed/repodata/repomd.xml.key
`,
          );
          assert.match(result.stderr, /\[repo-oss\].*gpgcheck/);
          assert.match(result.stderr, /\[repo-update\].*gpgkey/);
          assert.match(
            result.stderr,
            /kept \[corporate\].*--replace-url 'https:\/\/repo\.example\.com\//,
          );
        }),
    );

    void test(
      `${run.label}: disabled debug and source repositories stay official`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/opensuse-leap-15.6 --mirror nchc --dry-run",
          );

          assertExit(result, 0);
          assert.deepEqual(
            plannedFiles(result.stdout),
            files(
              "repo-backports-update",
              "repo-non-oss",
              "repo-oss",
              "repo-sle-update",
              "repo-update-non-oss",
              "repo-update",
            ),
          );
          assert.equal(
            plannedContent(
              result.stdout,
              `${REPOS}/repo-backports-update.repo`,
            ),
            `# Managed by mirrorctl, mirror: nchc
[repo-backports-update]
name=Update repository of openSUSE Backports
enabled=1
autorefresh=1
baseurl=https://free.nchc.org.tw/opensuse/update/leap/$releasever/backports/
path=/
type=rpm-md
keeppackages=0
`,
          );
        }),
    );

    for (const root of ["leap-15.6", "leap-16.0", "tumbleweed"]) {
      void test(
        `${run.label}: the official source of a fresh opensuse-${root} changes nothing`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            const result = await mirrorctl(
              container,
              `apply --root /roots/opensuse-${root} --mirror official --dry-run`,
            );

            assertExit(result, 0);
            assert.match(result.stdout, /No changes needed/);
          }),
      );
    }

    void test(
      `${run.label}: switches back from a listed mirror whose openSUSE directory has another name`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(
            "cp -r /roots/opensuse-tumbleweed /tmp/root && " +
              "sed -i 's#http://download[.]opensuse[.]org/#https://ftp.acc.umu.se/mirror/opensuse.org/#' " +
              "/tmp/root/etc/zypp/repos.d/*.repo",
          );

          const result = await mirrorctl(
            container,
            "apply --root /tmp/root --mirror official --dry-run",
          );

          assertExit(result, 0);
          const planned = plannedContent(
            result.stdout,
            `${REPOS}/repo-oss.repo`,
          );

          assert.match(
            planned,
            /^baseurl=http:\/\/download\.opensuse\.org\/tumbleweed\/repo\/oss\/?$/m,
          );
        }),
    );

    void test(
      `${run.label}: switching back points mirrored repositories at the official source`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply ${CUSTOM} --mirror official --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(
            plannedFiles(result.stdout),
            files("repo-oss", "repo-update"),
          );
          assert.match(
            plannedContent(result.stdout, `${REPOS}/repo-update.repo`),
            /^baseurl=http:\/\/download\.opensuse\.org\/update\/tumbleweed\/$/m,
          );
        }),
    );

    void test(
      `${run.label}: --replace-url switches a repository on an unknown host`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply ${CUSTOM} --mirror tuna --dry-run ` +
              "--replace-url https://repo.example.com/opensuse/tumbleweed/repo/oss",
          );

          assertExit(result, 0);
          assert.match(
            plannedContent(result.stdout, `${REPOS}/corporate.repo`),
            /^baseurl=https:\/\/mirrors\.tuna\.tsinghua\.edu\.cn\/opensuse\/tumbleweed\/repo\/oss\/$/m,
          );
        }),
    );

    void test(
      `${run.label}: credentials in an official repository stop the switch`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/opensuse-tumbleweed-credentials --mirror tuna --dry-run",
          );

          assertExit(result, 4);
          assert.match(result.stderr, /\[repo-oss\].*credentials/);
        }),
    );

    void test(
      `${run.label}: a service repository is disabled and a copy stands in for it`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/opensuse-leap-16.0 --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [SERVICE, COPY]);
          assert.equal(plannedContent(result.stdout, SERVICE), serviceFile(0));
          assert.equal(
            plannedContent(result.stdout, COPY),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
[mirrorctl-openSUSE:repo-oss]
name=repo-oss (\${releasever})
enabled=1
autorefresh=1
baseurl=${treeOf(FIXED, "opensuse")}/distribution/leap/\${releasever}/repo/oss/$basearch
${KEY}
`,
          );
        }),
    );

    void test(
      `${run.label}: the same mirror changes nothing and another one only the copy`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const same = await mirrorctl(
            container,
            `apply ${SWITCHED} --mirror ${FIXED_MIRROR} --dry-run`,
          );
          const other = await mirrorctl(
            container,
            `apply ${SWITCHED} --mirror nchc --dry-run`,
          );

          assertExit(same, 0);
          assert.match(same.stdout, /No changes needed/);
          assertExit(other, 0);
          assert.deepEqual(plannedFiles(other.stdout), [COPY]);
          assert.match(
            plannedContent(other.stdout, COPY),
            /^baseurl=https:\/\/free\.nchc\.org\.tw\/opensuse\/distribution\//m,
          );
        }),
    );

    void test(
      `${run.label}: switching back removes the copy and enables the service repository`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply ${SWITCHED} --mirror official --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [COPY, SERVICE]);
          assert.match(
            result.stdout,
            new RegExp(`^--- ${COPY} \\(remove\\)$`, "m"),
          );
          assert.equal(plannedContent(result.stdout, SERVICE), serviceFile(1));
        }),
    );

    void test(
      `${run.label}: --reset returns repositories to their default state`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply ${CUSTOM} --reset --dry-run`,
          );

          assertExit(result, 0);
          assert.match(
            plannedContent(result.stdout, `${REPOS}/repo-debug.repo`),
            /^enabled=0$/m,
          );
          assert.match(
            plannedContent(result.stdout, `${REPOS}/repo-non-oss.repo`),
            /^enabled=1$/m,
          );
        }),
    );

    void test(
      `${run.label}: --reset adds the default repositories that are missing`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/opensuse-leap-15.6-bare --reset --dry-run",
          );

          assertExit(result, 0);
          assert.deepEqual(
            plannedFiles(result.stdout),
            files(
              "repo-oss",
              "repo-non-oss",
              "repo-update",
              "repo-update-non-oss",
              "repo-sle-update",
              "repo-backports-update",
            ),
          );
          assert.equal(
            plannedContent(result.stdout, `${REPOS}/repo-sle-update.repo`),
            `# Managed by mirrorctl, source: official
[repo-sle-update]
name=repo-sle-update
enabled=1
autorefresh=1
baseurl=http://download.opensuse.org/update/leap/$releasever/sle/
`,
          );
        }),
    );
  }
});
