/**
 * Fixture seam for dnf and yum: classification and rendering of sample system
 * roots, inspected offline with `--root`.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import type { TestRun } from "../support/matrix.ts";
import {
  FIXED,
  FIXED_MIRROR,
  mirrorWithout,
  treeOf,
} from "../support/mirror.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";
import { plannedContent, plannedFiles } from "../support/output.ts";

/** A mirror that has no tree for the vault of the ended release CentOS 7. */
const LACKING = mirrorWithout("centos-vault");

const hosts = [
  ...(await runsFor("rocky", ["rocky-9"])),
  // The oldest Bash among the supported releases.
  ...(await runsFor("centos", ["centos-7"])),
];

/** The architecture that the RPM tools of a run report. */
function rpmArch(run: TestRun): string {
  return run.platform === "linux/arm64" ? "aarch64" : "x86_64";
}

void describe("dnf repository files", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    void test(
      `${run.label}: status separates official repositories from kept ones`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "status --root /roots/rocky-9-custom",
          );

          assertExit(result, 0);
          assert.equal(
            result.stdout,
            `System: Rocky Linux 9.9 (Blue Onyx), ${rpmArch(run)}
Package manager: dnf

/etc/yum.repos.d/epel.repo
  kept      enabled   epel  metalink=https://mirrors.fedoraproject.org/metalink?repo=epel-$releasever&arch=$basearch
/etc/yum.repos.d/rocky.repo
  official  enabled   baseos  mirrorlist=https://mirrors.rockylinux.org/mirrorlist?arch=$basearch&repo=BaseOS-$releasever$rltype
  official  enabled   crb  mirrorlist=https://mirrors.rockylinux.org/mirrorlist?arch=$basearch&repo=CRB-$releasever$rltype
  official  disabled  baseos-source  mirrorlist=https://mirrors.rockylinux.org/mirrorlist?arch=source&repo=BaseOS-$releasever-source$rltype
  kept      enabled   internal  baseurl=http://repo.corp.example/rocky/$releasever/
`,
          );
        }),
    );

    void test(
      `${run.label}: official sections are rebuilt and keep the user's settings`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/rocky-9-custom --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [
            "/etc/yum.repos.d/rocky.repo",
          ]);
          assert.equal(
            plannedContent(result.stdout, "/etc/yum.repos.d/rocky.repo"),
            `# Managed by mirrorctl, mirror: ${FIXED.id}
# rocky.repo
# Reviewed by the platform team.

[baseos]
name=Rocky Linux $releasever - BaseOS
#mirrorlist=https://mirrors.rockylinux.org/mirrorlist?arch=$basearch&repo=BaseOS-$releasever$rltype
#baseurl=http://dl.rockylinux.org/$contentdir/$releasever/BaseOS/$basearch/os/
baseurl=${treeOf(FIXED, "rocky")}/$releasever/BaseOS/$basearch/os/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9
countme=1
metadata_expire=6h
exclude=kernel*
 php*

[crb]
name=Rocky Linux $releasever - CRB
#mirrorlist=https://mirrors.rockylinux.org/mirrorlist?arch=$basearch&repo=CRB-$releasever$rltype
#baseurl=http://dl.rockylinux.org/$contentdir/$releasever/CRB/$basearch/os/
baseurl=${treeOf(FIXED, "rocky")}/$releasever/CRB/$basearch/os/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9
priority=10

[baseos-source]
name=Rocky Linux $releasever - BaseOS - Source
mirrorlist=https://mirrors.rockylinux.org/mirrorlist?arch=source&repo=BaseOS-$releasever-source$rltype
#baseurl=http://dl.rockylinux.org/$contentdir/$releasever/BaseOS/source/tree/
enabled=0
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9

[internal]
name=In-house packages
baseurl=http://repo.corp.example/rocky/$releasever/
enabled=1
`,
          );
          assert.match(result.stderr, /\[crb\].*gpgcheck, gpgkey, sslverify/);
        }),
    );

    void test(
      `${run.label}: an archived release moves to the vault tree of the mirror`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/centos-7 --mirror tuna --dry-run",
          );

          assertExit(result, 0);
          // The source repositories stay: they are disabled and already read the
          // vault.
          assert.deepEqual(plannedFiles(result.stdout), [
            "/etc/yum.repos.d/CentOS-Base.repo",
            "/etc/yum.repos.d/CentOS-CR.repo",
            "/etc/yum.repos.d/CentOS-fasttrack.repo",
          ]);
          assert.equal(
            plannedContent(result.stdout, "/etc/yum.repos.d/CentOS-Base.repo"),
            `# Managed by mirrorctl, mirror: tuna
# CentOS-Base.repo
#
# The mirror system uses the connecting IP address of the client and the
# update status of each mirror to pick mirrors that are updated to and
# geographically close to the client.  You should use this for CentOS updates
# unless you are manually picking other mirrors.
#
# If the mirrorlist= does not work for you, as a fall back you can try the 
# remarked out baseurl= line instead.
#
#

[base]
name=CentOS-$releasever - Base
#baseurl=https://vault.centos.org/altarch/7.9.2009/os/$basearch/
baseurl=https://mirrors.tuna.tsinghua.edu.cn/centos-vault/altarch/7.9.2009/os/$basearch/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-7
       file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-7-aarch64

[updates]
name=CentOS-$releasever - Updates
#baseurl=https://vault.centos.org/altarch/7.9.2009/updates/$basearch/
baseurl=https://mirrors.tuna.tsinghua.edu.cn/centos-vault/altarch/7.9.2009/updates/$basearch/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-7
       file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-7-aarch64

[extras]
name=CentOS-$releasever - Extras
#baseurl=https://vault.centos.org/altarch/7.9.2009/extras/$basearch/
baseurl=https://mirrors.tuna.tsinghua.edu.cn/centos-vault/altarch/7.9.2009/extras/$basearch/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-7
       file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-7-aarch64

[centosplus]
name=CentOS-$releasever - Plus
#baseurl=https://vault.centos.org/altarch/7.9.2009/centosplus/$basearch/
baseurl=https://mirrors.tuna.tsinghua.edu.cn/centos-vault/altarch/7.9.2009/centosplus/$basearch/
enabled=0
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-7
       file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-7-aarch64
`,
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
            "apply --root /roots/rocky-9 --mirror official --dry-run",
          );

          assertExit(result, 0);
          assert.match(result.stdout, /No changes needed/);
        }),
    );

    void test(
      `${run.label}: a custom mirror URL is the repository tree, written as it is`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/rocky-9 --mirror http://mirror.example/linux/rocky-linux/ --dry-run",
          );

          assertExit(result, 0);
          assert.match(
            plannedContent(result.stdout, "/etc/yum.repos.d/rocky.repo"),
            /^baseurl=http:\/\/mirror\.example\/linux\/rocky-linux\/\$releasever\/BaseOS\/\$basearch\/os\/$/m,
          );
        }),
    );

    void test(
      `${run.label}: --reset restores the default repositories`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            "apply --root /roots/rocky-9-custom --reset --dry-run",
          );

          assertExit(result, 0);
          assert.deepEqual(plannedFiles(result.stdout), [
            "/etc/yum.repos.d/rocky.repo",
            "/etc/yum.repos.d/rocky-extras.repo",
          ]);
          assert.equal(
            plannedContent(result.stdout, "/etc/yum.repos.d/rocky-extras.repo"),
            `# Managed by mirrorctl, source: official
[extras]
name=Rocky Linux $releasever - extras
mirrorlist=https://mirrors.rockylinux.org/mirrorlist?arch=$basearch&repo=extras-$releasever$rltype
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-Rocky-9
`,
          );
          const main = plannedContent(
            result.stdout,
            "/etc/yum.repos.d/rocky.repo",
          );

          assert.match(main, /^\[appstream\]\n[^[]*^enabled=1$/m);
          assert.match(main, /^\[crb\]\n[^[]*^enabled=0$/m);
          // Sections that are not official stay.
          assert.match(main, /^\[internal\]$/m);
        }),
    );

    void test(
      `${run.label}: credentials in an official section stop the switch`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/rocky-9-credentials --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 4);
          assert.match(
            result.stderr,
            /\[baseos\] in \/etc\/yum\.repos\.d\/rocky\.repo carries credentials/,
          );
          assert.doesNotMatch(result.stderr, /example-only/);
        }),
    );

    void test(
      `${run.label}: a mirror without the tree of the release stops the switch`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/centos-7 --mirror ${LACKING.id} --dry-run`,
          );

          assertExit(result, 4);
          assert.match(
            result.stderr,
            new RegExp(`${LACKING.id} does not carry centos-vault`),
          );
        }),
    );

    void test(
      `${run.label}: CentOS Stream sections swap the metalink for the mirror`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/centos-stream-10 --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          const addons = plannedContent(
            result.stdout,
            "/etc/yum.repos.d/centos-addons.repo",
          );

          assert.ok(
            addons.includes(`[extras-common]
name=CentOS Stream $releasever - Extras packages
#metalink=https://mirrors.centos.org/metalink?repo=centos-extras-sig-extras-common-$stream&arch=$basearch&protocol=https,http
baseurl=${treeOf(FIXED, "centos-stream")}/SIGs/$stream/extras/$basearch/extras-common/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-CentOS-SIG-Extras-SHA512
repo_gpgcheck=0
metadata_expire=6h
countme=1
`),
            addons,
          );
        }),
    );

    void test(
      `${run.label}: AlmaLinux keeps the vendor lines as comments`,
      { skip: run.skip },
      () =>
        withContainer(run, async (container) => {
          const result = await mirrorctl(
            container,
            `apply --root /roots/almalinux-9 --mirror ${FIXED_MIRROR} --dry-run`,
          );

          assertExit(result, 0);
          const baseos = plannedContent(
            result.stdout,
            "/etc/yum.repos.d/almalinux-baseos.repo",
          );

          assert.ok(
            baseos.startsWith(`# Managed by mirrorctl, mirror: ${FIXED.id}
[baseos]
name=AlmaLinux $releasever - BaseOS
#mirrorlist=https://mirrors.almalinux.org/mirrorlist/$releasever/baseos
#baseurl=https://repo.almalinux.org/almalinux/$releasever/BaseOS/$basearch/os/
baseurl=${treeOf(FIXED, "almalinux")}/$releasever/BaseOS/$basearch/os/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux-9
countme=1
metadata_expire=86400
enabled_metadata=1

[baseos-debuginfo]
name=AlmaLinux $releasever - BaseOS - Debug
mirrorlist=https://mirrors.almalinux.org/mirrorlist/$releasever/baseos-debug
#baseurl=https://vault.almalinux.org/$releasever/BaseOS/debug/$basearch/
enabled=0
`),
            baseos,
          );
          assert.equal(plannedFiles(result.stdout).length, 9);
        }),
    );
  }
});
