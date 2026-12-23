/**
 * Fixture seam for credentials: a repository of the user's that needs a password
 * is added to a sample system root, and no output may show the password. The
 * repository sits in the file of an official one, so the differences show it.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";

import { withContainer } from "../support/docker.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { FIXED_MIRROR } from "../support/mirror.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";

// The fixtures describe other systems, so any release with Bash can read them.
const hosts = [
  ...(await runsFor("debian", ["debian-13"])),
  // The oldest Bash among the supported releases.
  ...(await runsFor("centos", ["centos-7"])),
];

/** Part of every password below, which no output may show. */
const PASSWORD = /s3cret/;

/** What is left of an address once its credentials are hidden. */
const HIDDEN_ADDRESS = /\*\*\*@repo\.corp\.example/;

/** A system of each package manager, and what the user added to it. */
const systems = [
  {
    name: "apt",
    root: "debian-13-deb822",
    file: "etc/apt/sources.list.d/debian.sources",
    added:
      "\nTypes: deb\nURIs: https://alice:s3cret@repo.corp.example/debian\nSuites: trixie\nComponents: main\n",
    shown: HIDDEN_ADDRESS,
  },
  {
    name: "dnf, with several addresses and a password setting",
    root: "rocky-9",
    file: "etc/yum.repos.d/rocky.repo",
    added:
      "\n[corp]\nname=corp\nbaseurl=https://alice:s3cret@repo.corp.example/el9,https://bob:s3cret-too@repo2.corp.example/el9\nusername=alice\npassword=s3cret words\nenabled=1\n",
    shown: /^ password=\*\*\*$/m,
  },
  {
    name: "zypper",
    root: "opensuse-leap-15.6",
    file: "etc/zypp/repos.d/repo-oss.repo",
    added:
      "\n[corp]\nname=corp\nenabled=1\nbaseurl=https://alice:s3cret@repo.corp.example/leap\n",
    shown: HIDDEN_ADDRESS,
  },
  {
    name: "apk, with a repository right below the host",
    root: "alpine-3.24",
    file: "etc/apk/repositories",
    added: "https://alice:s3cret@repo.corp.example/main\n",
    shown: HIDDEN_ADDRESS,
  },
  {
    name: "pacman",
    root: "arch",
    file: "etc/pacman.d/mirrorlist",
    added: "Server = https://alice:s3cret@repo.corp.example/$repo/os/$arch\n",
    shown: HIDDEN_ADDRESS,
  },
];

void describe("credentials in sources", { concurrency: concurrency() }, () => {
  for (const run of hosts) {
    for (const { name, root, file, added, shown } of systems) {
      void test(
        `${run.label}: neither status nor the differences show a password (${name})`,
        { skip: run.skip },
        () =>
          withContainer(run, async (container) => {
            await container.writeFile("/tmp/added", added);
            await container.mustSh(
              `cp -R /roots/${root} /tmp/root && cat /tmp/added >>/tmp/root/${file}`,
            );

            const status = await mirrorctl(
              container,
              "status --root /tmp/root",
            );
            const planned = await mirrorctl(
              container,
              `apply --root /tmp/root --mirror ${FIXED_MIRROR} --dry-run`,
            );

            assertExit(status, 0);
            assertExit(planned, 0);
            assert.doesNotMatch(status.stdout + status.stderr, PASSWORD);
            assert.doesNotMatch(planned.stdout + planned.stderr, PASSWORD);
            assert.match(status.stdout, HIDDEN_ADDRESS);
            assert.match(planned.stdout, shown);
          }),
      );
    }
  }
});
