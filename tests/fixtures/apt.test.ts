/**
 * Fixture seam for apt: classification and rendering of sample system roots,
 * inspected offline with `--root`.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED_MIRROR, FIXED, treeOf } from "../support/mirror.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";
import { plannedContent, plannedFiles } from "../support/output.ts";

// The fixtures describe other systems, so any release with Bash can read them.
const hosts = [
  ...(await runsFor("debian", ["debian-13"])),
  // The oldest Bash among the supported releases.
  ...(await runsFor("centos", ["centos-7"])),
];

/** What a cloud image says about its apt sources, and what mirrorctl tells then. */
const cloudInit = [
  {
    name: "it says nothing about the sources",
    write: ":",
    told: "Warning: cloud-init may replace the apt sources when a new instance first boots",
  },
  {
    name: "it keeps the sources",
    write:
      "printf 'apt:\\n  preserve_sources_list: true\\n' >/tmp/root/etc/cloud/cloud.cfg.d/99-keep.cfg",
    told: "",
  },
  {
    name: "its older setting keeps the sources",
    write:
      "echo 'apt_preserve_sources_list: true' >/tmp/root/etc/cloud/cloud.cfg.d/99-keep.cfg",
    told: "",
  },
  {
    name: "it is set to replace them",
    write:
      "printf 'apt:\\n  preserve_sources_list: false\\n' >/tmp/root/etc/cloud/cloud.cfg.d/99-replace.cfg",
    told: "Warning: cloud-init is set to replace the apt sources of new instances (/etc/cloud/cloud.cfg.d/99-replace.cfg)",
  },
];

void describe("apt source files", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    void test(
      `${run.label}: switches back from a listed mirror whose archive directory has another name`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          await container.mustSh(
            "cp -r /roots/ubuntu-24.04 /tmp/root && " +
              "sed -i -E 's#^URIs: http://(archive|security)[.]ubuntu[.]com/ubuntu/#URIs: https://ftp.iij.ad.jp/pub/linux/ubuntu/archive/#' " +
              "/tmp/root/etc/apt/sources.list.d/ubuntu.sources",
          );

          const result = await mirrorctl(
            container,
            "apply --root /tmp/root --mirror official --dry-run",
          );

          assertExit(result, 0);
          const planned = plannedContent(
            result.stdout,
            "/etc/apt/sources.list.d/ubuntu.sources",
          );

          assert.doesNotMatch(planned, /iij/);
          assert.match(
            planned,
            /^URIs: http:\/\/archive\.ubuntu\.com\/ubuntu\/?$/m,
          );
          assert.match(
            planned,
            /^URIs: http:\/\/security\.ubuntu\.com\/ubuntu\/?$/m,
          );
        }),
    );

    void test(
      `${run.label}: a Debian installer layout keeps third-party and cdrom entries`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/debian-12-installer --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [
            "/etc/apt/sources.list",
          ]);
          assert.equal(
            plannedContent(result.stdout, "/etc/apt/sources.list"),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
deb ${treeOf(FIXED, "debian")} bookworm main non-free-firmware
deb-src ${treeOf(FIXED, "debian")} bookworm main non-free-firmware
deb ${treeOf(FIXED, "debian-security")} bookworm-security main non-free-firmware
deb-src ${treeOf(FIXED, "debian-security")} bookworm-security main non-free-firmware
deb ${treeOf(FIXED, "debian")} bookworm-updates main non-free-firmware
deb-src ${treeOf(FIXED, "debian")} bookworm-updates main non-free-firmware

#deb cdrom:[Debian GNU/Linux 12.0.0 _Bookworm_ - Official amd64 DVD Binary-1 with firmware 20230610-10:21]/ bookworm contrib main non-free-firmware

# This system was installed using small removable media
# (such as CD, DVD or a USB stick).

# Added by hand for the in-house database packages
deb https://repo.example.com/mariadb/debian bookworm main
deb cdrom:[Debian GNU/Linux 12.0.0 _Bookworm_ - Official amd64 DVD Binary-1]/ bookworm main
`,
          );
          assert.match(
            result.stderr,
            /kept https:\/\/repo\.example\.com\/mariadb\/debian bookworm.*--replace-url/,
          );
        }),
    );

    void test(
      `${run.label}: status separates official entries from kept ones`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "status --root /roots/debian-12-installer",
          );

          assertExit(result, 0);
          assert.equal(
            result.stdout,
            `System: Debian GNU/Linux 12 (bookworm), amd64
Package manager: apt
Repositories: 6 official, 3 kept

/etc/apt/sources.list
  ● bookworm                    Official source  http://deb.debian.org/debian/  main non-free-firmware
  ● bookworm (source)           Official source  http://deb.debian.org/debian/  main non-free-firmware
  ● bookworm-security           Official source  http://security.debian.org/debian-security  main non-free-firmware
  ● bookworm-security (source)  Official source  http://security.debian.org/debian-security  main non-free-firmware
  ● bookworm-updates            Official source  http://deb.debian.org/debian/  main non-free-firmware
  ● bookworm-updates (source)   Official source  http://deb.debian.org/debian/  main non-free-firmware
  - bookworm                    kept             https://repo.example.com/mariadb/debian  main
  - bookworm                    kept             cdrom:[Debian GNU/Linux 12.0.0 _Bookworm_ - Official amd64 DVD Binary-1]/  main

/etc/apt/sources.list.d/docker.sources
  - bookworm                    kept             https://download.docker.com/linux/debian  stable
`,
          );
        }),
    );

    void test(
      `${run.label}: entry options survive, except those that weaken verification`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/debian-12-options --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.equal(
            plannedContent(
              result.stdout,
              "/etc/apt/sources.list.d/provider.list",
            ),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg arch=amd64] ${treeOf(FIXED, "debian")} bookworm main
deb ${treeOf(FIXED, "debian")} bookworm-updates main

# Comment of the provider, set apart from the entries.
`,
          );
        }),
    );

    void test(
      `${run.label}: sources on an unknown mirror stop the switch with advice`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/debian-12-corporate --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 4);
          assert.match(
            result.stderr,
            /mirror\.corp\.example\/debian bookworm:/,
          );
          assert.match(result.stderr, /--replace-url .*--reset/);
        }),
    );

    void test(
      `${run.label}: a mirror from the published list counts as official`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/debian-12-public-mirror --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.equal(
            plannedContent(result.stdout, "/etc/apt/sources.list"),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
deb ${treeOf(FIXED, "debian")} bookworm main
deb ${treeOf(FIXED, "debian")} bookworm-updates main
`,
          );
        }),
    );

    void test(
      `${run.label}: --replace-url switches the entries that use the URL`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/debian-12-corporate --mirror ${FIXED_MIRROR} --dry-run ` +
              "--replace-url http://mirror.corp.example/debian " +
              "--replace-url http://mirror.corp.example/security/",
          );

          assertExit(result, 0);
          assert.equal(
            plannedContent(result.stdout, "/etc/apt/sources.list"),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
deb ${treeOf(FIXED, "debian")} bookworm main
deb ${treeOf(FIXED, "debian-security")} bookworm-security main
deb ${treeOf(FIXED, "debian")} bookworm-updates main

deb http://mirror.corp.example/tools bookworm tools
`,
          );
        }),
    );

    void test(
      `${run.label}: a cloud image's mirror lists are classified by their URLs`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/debian-13-cloud --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.match(result.stderr, /cloud-init/);
          assert.deepEqual(plannedFiles(result.stdout), [
            "/etc/apt/sources.list.d/debian.sources",
          ]);
          assert.equal(
            plannedContent(
              result.stdout,
              "/etc/apt/sources.list.d/debian.sources",
            ),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
Types: deb deb-src
URIs: ${treeOf(FIXED, "debian")}
Suites: trixie trixie-updates trixie-backports
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.pgp

Types: deb deb-src
URIs: ${treeOf(FIXED, "debian-security")}
Suites: trixie-security
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.pgp
`,
          );
        }),
    );

    void test(
      `${run.label}: Ubuntu lines split by component merge on the ports tree`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/ubuntu-22.04 --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.equal(
            plannedContent(result.stdout, "/etc/apt/sources.list"),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
deb ${treeOf(FIXED, "ubuntu-ports")} jammy main restricted universe multiverse
deb ${treeOf(FIXED, "ubuntu-ports")} jammy-updates main restricted universe multiverse
deb ${treeOf(FIXED, "ubuntu-ports")} jammy-backports main restricted universe multiverse
deb ${treeOf(FIXED, "ubuntu-ports")} jammy-security main restricted universe multiverse
`,
          );
        }),
    );

    void test(
      `${run.label}: Ubuntu deb822 sources switch, PPA and ESM sources stay`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/ubuntu-24.04 --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [
            "/etc/apt/sources.list.d/ubuntu.sources",
          ]);
          assert.equal(
            plannedContent(
              result.stdout,
              "/etc/apt/sources.list.d/ubuntu.sources",
            ),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
Types: deb
URIs: ${treeOf(FIXED, "ubuntu")}
Suites: noble noble-updates noble-backports noble-security
Components: main universe restricted multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

# See http://help.ubuntu.com/community/UpgradeNotes for how to upgrade to
# newer versions of the distribution.
`,
          );
          assert.doesNotMatch(result.stderr, /kept/);
        }),
    );

    void test(
      `${run.label}: --reset rebuilds the default sources and keeps the rest`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/debian-12-installer --mirror ${FIXED_MIRROR} --reset --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [
            "/etc/apt/sources.list",
            "/etc/apt/sources.list.d/debian.sources",
          ]);
          assert.equal(
            plannedContent(result.stdout, "/etc/apt/sources.list"),
            `#deb cdrom:[Debian GNU/Linux 12.0.0 _Bookworm_ - Official amd64 DVD Binary-1 with firmware 20230610-10:21]/ bookworm contrib main non-free-firmware

# This system was installed using small removable media
# (such as CD, DVD or a USB stick).

# Added by hand for the in-house database packages
deb https://repo.example.com/mariadb/debian bookworm main
deb cdrom:[Debian GNU/Linux 12.0.0 _Bookworm_ - Official amd64 DVD Binary-1]/ bookworm main
`,
          );
          assert.equal(
            plannedContent(
              result.stdout,
              "/etc/apt/sources.list.d/debian.sources",
            ),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
Types: deb
URIs: ${treeOf(FIXED, "debian")}
Suites: bookworm bookworm-updates
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: ${treeOf(FIXED, "debian-security")}
Suites: bookworm-security
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
`,
          );
        }),
    );

    void test(
      `${run.label}: --reset discards lines that apt cannot read`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/debian-12-broken --reset --dry-run",
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [
            "/etc/apt/sources.list",
            "/etc/apt/sources.list.d/tools.list",
            "/etc/apt/sources.list.d/debian.sources",
          ]);
          assert.equal(
            plannedContent(result.stdout, "/etc/apt/sources.list"),
            "",
          );
          assert.equal(
            plannedContent(result.stdout, "/etc/apt/sources.list.d/tools.list"),
            "deb https://tools.example.com/apt stable main\n",
          );
          assert.match(
            plannedContent(
              result.stdout,
              "/etc/apt/sources.list.d/debian.sources",
            ),
            /^# Managed by mirrorctl, source: official\nTypes: deb\nURIs: http:\/\/deb\.debian\.org\/debian\n/,
          );
        }),
    );

    void test(
      `${run.label}: --reset on Ubuntu 22.04 writes the defaults to sources.list`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/ubuntu-22.04 --mirror official --reset --dry-run",
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [
            "/etc/apt/sources.list",
          ]);
          assert.equal(
            plannedContent(result.stdout, "/etc/apt/sources.list"),
            `# Managed by mirrorctl, source: official
deb http://ports.ubuntu.com/ubuntu-ports/ jammy main restricted universe multiverse
deb http://ports.ubuntu.com/ubuntu-ports/ jammy-updates main restricted universe multiverse
deb http://ports.ubuntu.com/ubuntu-ports/ jammy-backports main restricted universe multiverse
deb http://ports.ubuntu.com/ubuntu-ports/ jammy-security main restricted universe multiverse
`,
          );
        }),
    );

    void test(
      `${run.label}: deb822 folded fields merge and disabled stanzas stay`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/debian-13-deb822 --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.equal(
            plannedContent(
              result.stdout,
              "/etc/apt/sources.list.d/debian.sources",
            ),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
Types: deb deb-src
URIs: ${treeOf(FIXED, "debian")}
Suites: trixie trixie-updates
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
architectures: amd64 arm64

# Comment about the Debian archive

Enabled: no
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie-backports
Components: main
`,
          );
        }),
    );

    void test(
      `${run.label}: credentials in an official source stop the switch`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const root = "--root /roots/debian-13-credentials";

          const status = await mirrorctl(container, `status ${root}`);
          const applied = await mirrorctl(
            container,
            `apply ${root} --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(status, 0);
          assertExit(applied, 4);
          assert.match(applied.stderr, /credentials/);
          assert.doesNotMatch(applied.stdout + applied.stderr, /secret/);
        }),
    );

    for (const { name, write, told } of cloudInit) {
      void test(
        `${run.label}: cloud-init is told about when ${name}`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.mustSh(
              `cp -R /roots/debian-13-cloud /tmp/root && ${write}`,
            );

            const result = await mirrorctl(
              container,
              `apply --root /tmp/root --mirror ${FIXED_MIRROR} --dry-run`,
            );

            assertExit(result, 0);
            assert.equal(
              result.stderr
                .split("\n")
                .filter((line) => line.includes("cloud-init"))
                .join("\n"),
              told,
            );
          }),
      );
    }

    void test(
      `${run.label}: a custom mirror URL replaces the primary tree as it is written`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/debian-12-installer --mirror http://mirror.example/pub/deb/ --dry-run",
          );

          assertExit(result, 0);
          assert.match(
            plannedContent(result.stdout, "/etc/apt/sources.list"),
            /^deb http:\/\/mirror\.example\/pub\/deb bookworm main non-free-firmware$/m,
          );
        }),
    );

    void test(
      `${run.label}: a custom mirror URL leaves the other Ubuntu tree official`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          // An entry for a foreign architecture, which uses the other tree.
          await container.mustSh(
            "cp -r /roots/ubuntu-22.04 /tmp/root && " +
              "echo 'deb [arch=amd64] https://mirrors.tuna.tsinghua.edu.cn/ubuntu jammy main' >>/tmp/root/etc/apt/sources.list",
          );

          const result = await mirrorctl(
            container,
            "apply --root /tmp/root --mirror http://mirror.example/ports --dry-run",
          );

          assertExit(result, 0);
          const sources = plannedContent(
            result.stdout,
            "/etc/apt/sources.list",
          );

          assert.match(
            sources,
            /^deb http:\/\/mirror\.example\/ports jammy main restricted universe multiverse$/m,
          );
          assert.match(
            sources,
            /^deb \[arch=amd64\] http:\/\/archive\.ubuntu\.com\/ubuntu\/ jammy main$/m,
          );
        }),
    );

    const securityChoices = [
      {
        args: `--mirror ${FIXED_MIRROR} --security official`,
        security: "http://deb.debian.org/debian-security",
      },
      {
        args: "--mirror http://mirror.example/pub/debian --security http://sec.example/updates",
        security: "http://sec.example/updates",
      },
      {
        args: "--mirror http://mirror.example/pub/debian",
        security: "http://deb.debian.org/debian-security",
      },
      {
        args: `--mirror ${FIXED_MIRROR}`,
        security: treeOf(FIXED, "debian-security"),
      },
    ];

    for (const { args, security } of securityChoices) {
      void test(
        `${run.label}: ${args} chooses where security updates come from`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            const result = await mirrorctl(
              container,
              `apply --root /roots/debian-12-installer ${args} --dry-run`,
            );

            assertExit(result, 0);
            const sources = plannedContent(
              result.stdout,
              "/etc/apt/sources.list",
            );

            assert.ok(
              sources.includes(
                `deb ${security} bookworm-security main non-free-firmware\n`,
              ),
              sources,
            );
          }),
      );
    }
  }
});
