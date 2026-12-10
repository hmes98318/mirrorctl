/**
 * Fixture seam for recognition: which addresses mirrorctl takes for official
 * ones, and what it keeps and tells about the others, across the backends.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED, FIXED_MIRROR, literal, treeOf } from "../support/mirror.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";
import { plannedContent, plannedFiles } from "../support/output.ts";

// The fixtures describe other systems, so any release with Bash can read them.
const hosts = [
  ...(await runsFor("debian", ["debian-13"])),
  // The oldest Bash among the supported releases.
  ...(await runsFor("centos", ["centos-7"])),
];

const APK = "/etc/apk/repositories";
const ROCKY = "/etc/yum.repos.d/rocky.repo";

/** A shell command that copies a fixture to /tmp/root and edits a file of it. */
function edited(root: string, file: string, script: string): string {
  return `cp -r /roots/${root} /tmp/root && sed -i -E '${script}' /tmp/root${file}`;
}

/** A shell command that copies a fixture to /tmp/root and appends to a file. */
function appended(root: string, file: string, line: string): string {
  return `cp -r /roots/${root} /tmp/root && printf '%s\\n' '${line}' >>/tmp/root${file}`;
}

/** Replaces the source line of the section of a repository ID. */
function sourced(id: string, source: string): string {
  return `/^\\[${id}\\]$/,/^$/ s#^(mirrorlist|metalink)=.*#${source}#`;
}

/**
 * Listed mirrors whose directory of a tree is not the usual name of it, written
 * into a fresh system. Switching back must take them for official ones.
 */
const listed = [
  {
    name: "the Ubuntu archive of a mirror in ubuntu/archive",
    setup: edited(
      "ubuntu-24.04",
      "/etc/apt/sources.list.d/ubuntu.sources",
      "s#^URIs: http://(archive|security)[.]ubuntu[.]com/ubuntu/#URIs: https://mirrors.netix.net/ubuntu/archive/#",
    ),
    file: "/etc/apt/sources.list.d/ubuntu.sources",
    mirror: /netix/,
  },
  {
    name: "the Alpine tree of a mirror in pub/alpinelinux",
    setup: edited(
      "alpine-3.24",
      APK,
      "s#https://dl-cdn[.]alpinelinux[.]org/alpine/#https://mirror.math.princeton.edu/pub/alpinelinux/#",
    ),
    file: APK,
    mirror: /princeton/,
  },
  {
    name: "the Rocky tree of a mirror in rocky-linux",
    setup: edited(
      "rocky-9",
      ROCKY,
      sourced(
        "baseos",
        "baseurl=https://mirror.netzwerge.de/rocky-linux/$releasever/BaseOS/$basearch/os/",
      ),
    ),
    file: ROCKY,
    mirror: /netzwerge/,
  },
  {
    name: "the CentOS Stream tree of a mirror in mirror.stream.centos.org",
    setup: edited(
      "centos-stream-10",
      "/etc/yum.repos.d/centos.repo",
      sourced(
        "baseos",
        "baseurl=https://www.mirrorservice.org/sites/mirror.stream.centos.org/$releasever-stream/BaseOS/$basearch/os/",
      ),
    ),
    file: "/etc/yum.repos.d/centos.repo",
    mirror: /mirrorservice/,
  },
];

/**
 * Repositories whose address is not an official one although they have the layout
 * of one. A switch leaves them alone and says how to name them.
 */
const unrecognized = [
  {
    name: "a third-party apt repository on a listed mirror",
    setup: appended(
      "ubuntu-24.04",
      "/etc/apt/sources.list.d/mariadb.list",
      "deb https://mirrors.tuna.tsinghua.edu.cn/mariadb/repo/11.4/ubuntu noble main",
    ),
    address: "https://mirrors.tuna.tsinghua.edu.cn/mariadb/repo/11.4/ubuntu",
  },
  {
    name: "an apt archive on an official host in another directory",
    setup: appended(
      "ubuntu-24.04",
      "/etc/apt/sources.list.d/staging.list",
      "deb http://archive.ubuntu.com/staging/ubuntu noble main",
    ),
    address: "http://archive.ubuntu.com/staging/ubuntu",
  },
  {
    name: "an apt stanza that names an internal mirror before the official archive",
    setup: edited(
      "ubuntu-24.04",
      "/etc/apt/sources.list.d/ubuntu.sources",
      "s#^URIs: http://archive[.]ubuntu[.]com/ubuntu/#URIs: https://repo.corp.example/ubuntu http://archive.ubuntu.com/ubuntu/#",
    ),
    address: "https://repo.corp.example/ubuntu",
  },
  {
    name: "an Alpine tree that a listed mirror does not declare",
    setup: appended("alpine-3.24", APK, `${FIXED.url}/pub/alpine/v3.24/main`),
    address: `${FIXED.url}/pub/alpine/v3.24/main`,
  },
  {
    name: "a third-party openSUSE repository on a listed mirror",
    setup: appended(
      "opensuse-tumbleweed",
      "/etc/zypp/repos.d/project.repo",
      "[project]\nenabled=1\nbaseurl=https://mirrors.tuna.tsinghua.edu.cn/example-project/opensuse/tumbleweed/repo/oss/",
    ),
    address:
      "https://mirrors.tuna.tsinghua.edu.cn/example-project/opensuse/tumbleweed/repo/oss/",
  },
  {
    name: "a distribution repository pointed at an internal mirror",
    setup: edited(
      "rocky-9",
      ROCKY,
      sourced(
        "baseos",
        "baseurl=https://repo.corp.example/rocky/$releasever/BaseOS/$basearch/os/",
      ),
    ),
    address: "https://repo.corp.example/rocky/$releasever/BaseOS/$basearch/os/",
  },
  {
    name: "a distribution repository with a fallback on another host",
    setup: edited(
      "rocky-9",
      ROCKY,
      sourced(
        "baseos",
        "baseurl=https://dl.rockylinux.org/pub/rocky/$releasever/BaseOS/$basearch/os/,https://repo.corp.example/rocky/",
      ),
    ),
    address: "https://repo.corp.example/rocky/",
  },
];

void describe("official addresses", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    for (const { name, setup, file, mirror } of listed) {
      void test(
        `${run.label}: switching back recognizes ${name}`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(setup);

            const result = await mirrorctl(
              container,
              "apply --root /tmp/root --mirror official --dry-run",
            );

            assertExit(result, 0);
            assert.doesNotMatch(plannedContent(result.stdout, file), mirror);
          }),
      );
    }

    for (const { name, setup, address } of unrecognized) {
      void test(
        `${run.label}: a switch keeps ${name} and says how to name it`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(setup);

            const result = await mirrorctl(
              container,
              `apply --root /tmp/root --mirror ${FIXED_MIRROR} --dry-run`,
            );

            assertExit(result, 0);
            assert.doesNotMatch(
              result.stdout,
              new RegExp(`^-.*${literal(address)}`, "m"),
            );
            assert.match(
              result.stderr,
              new RegExp(
                `^Warning: kept .*not recognized as an official source.*--replace-url '${literal(address)}'`,
                "m",
              ),
            );
          }),
      );
    }

    void test(
      `${run.label}: a mirror that declares its Ubuntu archive keeps it on that tree`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          // The directory of this archive is not named after the tree, and the
          // root is an arm64 system, which would otherwise use the ports tree.
          await container.mustSh(
            appended(
              "ubuntu-22.04",
              "/etc/apt/sources.list",
              "deb [arch=amd64] https://mirrors.netix.net/ubuntu/archive jammy main",
            ),
          );

          const result = await mirrorctl(
            container,
            "apply --root /tmp/root --mirror official --dry-run",
          );

          assertExit(result, 0);
          assert.match(
            plannedContent(result.stdout, "/etc/apt/sources.list"),
            /^deb \[arch=amd64\] http:\/\/archive\.ubuntu\.com\/ubuntu\/ jammy main$/m,
          );
        }),
    );

    void test(
      `${run.label}: the option that a warning shows switches the repository`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(
            edited(
              "rocky-9",
              ROCKY,
              sourced(
                "baseos",
                "baseurl=https://repo.corp.example/rocky/$releasever/BaseOS/$basearch/os/",
              ),
            ),
          );

          const result = await mirrorctl(
            container,
            `apply --root /tmp/root --mirror ${FIXED_MIRROR} --dry-run ` +
              "--replace-url 'https://repo.corp.example/rocky/$releasever/BaseOS/$basearch/os/'",
          );

          assertExit(result, 0);
          assert.match(
            plannedContent(result.stdout, ROCKY),
            new RegExp(
              `^\\[baseos\\]\\n(.+\\n)*?baseurl=${literal(treeOf(FIXED, "rocky"))}/\\$releasever/BaseOS/\\$basearch/os/$`,
              "m",
            ),
          );
        }),
    );

    void test(
      `${run.label}: the option that a warning shows switches a source that names a list of mirrors`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const list = "mirror+file:///etc/apt/mirrors/debian.list";

          await container.mustSh(
            edited(
              "debian-13-cloud",
              "/etc/apt/mirrors/debian.list",
              "s#deb[.]debian[.]org#repo.corp.example#",
            ),
          );
          const apply = `apply --root /tmp/root --mirror ${FIXED_MIRROR} --dry-run`;

          const kept = await mirrorctl(container, apply);
          const switched = await mirrorctl(
            container,
            `${apply} --replace-url '${list}'`,
          );

          assertExit(kept, 0);
          assert.match(
            kept.stderr,
            new RegExp(
              `^Warning: kept .*--replace-url '${literal(list)}'`,
              "m",
            ),
          );
          assertExit(switched, 0);
          assert.match(
            plannedContent(
              switched.stdout,
              "/etc/apt/sources.list.d/debian.sources",
            ),
            new RegExp(`^URIs: ${literal(treeOf(FIXED, "debian"))}$`, "m"),
          );
        }),
    );

    void test(
      `${run.label}: --replace-url of a tree root switches the repositories below it`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(
            edited(
              "rocky-9",
              ROCKY,
              `${sourced("baseos", "baseurl=https://repo.corp.example/rocky/$releasever/BaseOS/$basearch/os/")}; ` +
                sourced(
                  "appstream",
                  "baseurl=https://repo.corp.example/rocky/$releasever/AppStream/$basearch/os/",
                ),
            ),
          );

          const result = await mirrorctl(
            container,
            `apply --root /tmp/root --mirror ${FIXED_MIRROR} --dry-run ` +
              "--replace-url https://repo.corp.example/rocky",
          );

          assertExit(result, 0);
          assert.doesNotMatch(
            plannedContent(result.stdout, ROCKY),
            /repo\.corp\.example/,
          );
        }),
    );

    const corporate = [
      {
        name: "a tree root covers only what lies below it",
        url: "http://repo.corp.example/debian/",
        switched: new RegExp(
          `^deb ${literal(treeOf(FIXED, "debian"))} bookworm main$`,
          "m",
        ),
        kept: /^deb http:\/\/repo\.corp\.example\/debian-security bookworm-security main$/m,
      },
      {
        name: "a host root covers every tree of the host",
        url: "http://repo.corp.example",
        switched: new RegExp(
          `^deb ${literal(treeOf(FIXED, "debian-security"))} bookworm-security main$`,
          "m",
        ),
        kept: /^deb http:\/\/repo\.corp\.example\/tools bookworm tools$/m,
      },
    ];

    for (const { name, url, switched, kept } of corporate) {
      void test(
        `${run.label}: with --replace-url, ${name}`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(
              "cp -r /roots/debian-12-corporate /tmp/root",
            );
            await container.writeFile(
              "/tmp/root/etc/apt/sources.list",
              `deb http://repo.corp.example/debian bookworm main
deb http://repo.corp.example/debian-security bookworm-security main
deb http://repo.corp.example/tools bookworm tools
`,
            );

            const result = await mirrorctl(
              container,
              `apply --root /tmp/root --mirror ${FIXED_MIRROR} --dry-run --replace-url ${url}`,
            );

            assertExit(result, 0);
            const planned = plannedContent(
              result.stdout,
              "/etc/apt/sources.list",
            );

            assert.match(planned, switched);
            assert.match(planned, kept);
          }),
      );
    }

    void test(
      `${run.label}: part of a directory name covers nothing`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/debian-12-corporate --mirror ${FIXED_MIRROR} --dry-run ` +
              "--replace-url http://mirror.corp.example/deb",
          );

          assertExit(result, 4);
          assert.match(result.stderr, /No official repository entry/);
        }),
    );

    const secret = sourced(
      "baseos",
      "baseurl=https://builder:s3cret@repo.corp.example/rocky/$releasever/BaseOS/$basearch/os/",
    );

    void test(
      `${run.label}: a repository on an internal mirror with a password is kept without printing it`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(edited("rocky-9", ROCKY, secret));

          const result = await mirrorctl(
            container,
            `apply --root /tmp/root --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout).includes(ROCKY), true);
          assert.doesNotMatch(result.stdout, /^-baseurl=/m);
          assert.match(result.stderr, /^Warning: kept \[baseos\] /m);
          assert.doesNotMatch(result.stderr, /s3cret|--replace-url/);
        }),
    );

    const stops = [
      { name: "--reset", args: "--reset" },
      {
        name: "naming it",
        args: "--replace-url https://builder:s3cret@repo.corp.example/rocky",
      },
    ];

    for (const { name, args } of stops) {
      void test(
        `${run.label}: ${name} stops at a repository with a password`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(edited("rocky-9", ROCKY, secret));

            const result = await mirrorctl(
              container,
              `apply --root /tmp/root --mirror ${FIXED_MIRROR} --dry-run ${args}`,
            );

            assertExit(result, 4);
            assert.match(result.stderr, /\[baseos\].*credentials/);
            assert.doesNotMatch(result.stdout + result.stderr, /s3cret/);
          }),
      );
    }

    void test(
      `${run.label}: --reset rebuilds a distribution repository pointed elsewhere`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(
            edited(
              "rocky-9",
              ROCKY,
              sourced(
                "baseos",
                "baseurl=https://repo.corp.example/rocky/$releasever/BaseOS/$basearch/os/",
              ),
            ),
          );

          const result = await mirrorctl(
            container,
            `apply --root /tmp/root --mirror ${FIXED_MIRROR} --reset --dry-run`,
          );

          assertExit(result, 0);
          assert.match(
            plannedContent(result.stdout, ROCKY),
            new RegExp(
              `^\\[baseos\\]\\n(.+\\n)*?baseurl=${literal(treeOf(FIXED, "rocky"))}/\\$releasever/BaseOS/\\$basearch/os/$`,
              "m",
            ),
          );
        }),
    );
  }
});
