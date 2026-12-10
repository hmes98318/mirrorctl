/**
 * Failure seam for the files that a run writes outside the system: what another
 * user of the machine can learn from them while a change is tried.
 */
import assert from "node:assert/strict";
import { describe, test } from "node:test";
import { gzipSync } from "node:zlib";

import { withContainer } from "../support/docker.ts";
import type { Container } from "../support/docker.ts";
import { repository, withFakeMirror } from "../support/fake-mirror.ts";
import type { Handler } from "../support/fake-mirror.ts";
import { concurrency, runsFor } from "../support/matrix.ts";
import { assertExit, mirrorctl } from "../support/mirrorctl.ts";
import { metadata, now } from "../support/repo-faults.ts";

const SECRET = "s3cret-token";

/** Answers every Alpine index with the start of an archive signed now. */
function apkIndex(): Handler {
  const header = Buffer.alloc(512);

  header.write(".SIGN.RSA.test");
  header.write(now().toString(8).padStart(11, "0"), 136);
  const archive = gzipSync(header);

  return (request, response) => {
    response.writeHead(200).end(request.method === "HEAD" ? "" : archive);
  };
}

/**
 * Replaces a package manager with a stand-in that lets every call succeed. While
 * the new configuration is tried, which the shell command `isTrial` tells apart
 * from the other calls, it lists the temporary files that hold the secret, as
 * seen by root and by another user.
 */
async function watchTrial(
  container: Container,
  command: string,
  isTrial: string,
): Promise<void> {
  const search = `grep -r -l -F ${SECRET} /tmp`;

  await container.writeFile(
    `/usr/local/bin/${command}`,
    `#!/bin/sh
if ${isTrial}; then
  ${search} >/root/seen-by-root 2>/dev/null
  su -s /bin/sh nobody -c '${search}' >/root/seen-by-others 2>/dev/null
fi
exit 0
`,
  );
  await container.mustSh(`chmod 755 /usr/local/bin/${command}`);
}

/** A system whose package source file, which only root may read, has a secret. */
interface Case {
  readonly distro: string;
  readonly id: string;
  readonly command: string;
  readonly isTrial: string;
  readonly file: string;
  /** Appended to the file: a repository of the user's that needs the secret. */
  readonly addition: string;
  readonly mirror: () => Handler;
  /** The options that send every official repository to a mirror at a URL. */
  readonly target: (url: string) => string;
}

const cases: readonly Case[] = [
  {
    distro: "debian",
    id: "debian-13",
    command: "apt-get",
    isTrial: 'case "$*" in *Dir::State::lists=*) true ;; *) false ;; esac',
    file: "/etc/apt/sources.list.d/debian.sources",
    addition: `
Types: deb
URIs: https://builder:${SECRET}@repo.example.com/pkgs
Suites: stable
Components: main
`,
    mirror: () => repository(() => new Date()),
    target: (url) => `--mirror ${url}/debian --security ${url}/debian-security`,
  },
  {
    distro: "rocky",
    id: "rocky-9",
    command: "dnf",
    isTrial: 'case "$*" in *--setopt=cachedir=*) true ;; *) false ;; esac',
    file: "/etc/yum.repos.d/rocky.repo",
    addition: `
[private]
name=private
baseurl=https://repo.example.com/pkgs/
enabled=0
username=builder
password=${SECRET}
`,
    mirror: () => metadata(now()),
    target: (url) => `--mirror ${url}/rocky`,
  },
  {
    distro: "opensuse",
    id: "opensuse-leap-16.0",
    command: "zypper",
    isTrial: '[ -n "$ZYPP_CONF" ]',
    file: "/etc/zypp/repos.d/private.repo",
    addition: `[private]
name=private
baseurl=https://builder:${SECRET}@repo.example.com/pkgs/
enabled=0
autorefresh=0
`,
    mirror: () => metadata(now()),
    target: (url) => `--mirror ${url}/opensuse`,
  },
  {
    distro: "alpine",
    id: "alpine-3.24",
    command: "apk",
    isTrial: 'case "$*" in *--cache-dir*) true ;; *) false ;; esac',
    file: "/etc/apk/repositories",
    addition: `https://builder:${SECRET}@repo.example.com/pkgs
`,
    mirror: apkIndex,
    target: (url) => `--mirror ${url}/alpine`,
  },
];

/** Answers every request with the current time, which suits a lastupdate file. */
function arbitraryMirror(): Handler {
  const body = `${String(now())}\n`;

  return (request, response) => {
    response.writeHead(200).end(request.method === "HEAD" ? "" : body);
  };
}

/**
 * Replaces pacman with a stand-in that lets every call succeed and records
 * whether the download user of pacman can enter the database directory of the
 * trial. The sandbox of pacman itself does not work in emulated containers.
 */
async function watchDownloadUser(container: Container): Promise<void> {
  await container.writeFile(
    "/usr/local/sbin/pacman",
    `#!/bin/sh
previous=
for argument; do
  [ "$previous" != --dbpath ] || database=$argument
  previous=$argument
done
case "$*" in
  */trial/*-Sy*)
    if setpriv --reuid=alpm --regid=alpm --clear-groups test -x "$database"; then
      echo yes
    else
      echo no
    fi >/root/entered
    ;;
esac
exit 0
`,
  );
  await container.mustSh("chmod 755 /usr/local/sbin/pacman");
}

const pacman = await runsFor("arch");

const runs = await Promise.all(
  cases.map(async (entry) => ({
    entry,
    runs: await runsFor(entry.distro, [entry.id]),
  })),
);

void describe("temporary files", { concurrency: concurrency() }, () => {
  for (const { entry, runs: selected } of runs) {
    for (const run of selected) {
      void test(
        `${run.label}: only root can read the credentials in them`,
        { skip: run.skip },
        () =>
          withFakeMirror(entry.mirror(), (mirror) =>
            withContainer(run, async (container) => {
              await container.mustSh(`cat >>${entry.file}`, {
                input: entry.addition,
              });
              await container.mustSh(`chmod 600 ${entry.file}`);
              await watchTrial(container, entry.command, entry.isTrial);

              const applied = await mirrorctl(
                container,
                `apply ${entry.target(mirror.url)} --yes`,
              );

              assertExit(applied, 0);
              assert.notEqual(
                await container.readFile("/root/seen-by-root"),
                "",
              );
              assert.equal(
                await container.readFile("/root/seen-by-others"),
                "",
              );
            }),
          ),
      );
    }
  }

  for (const run of pacman) {
    void test(
      `${run.label}: the download user of pacman can enter the trial database`,
      { skip: run.skip },
      () =>
        withFakeMirror(arbitraryMirror(), (mirror) =>
          withContainer(run, async (container) => {
            await watchDownloadUser(container);

            const applied = await mirrorctl(
              container,
              `apply --mirror ${mirror.url}/archlinux --yes`,
            );

            assertExit(applied, 0);
            assert.equal(await container.readFile("/root/entered"), "yes\n");
          }),
        ),
    );
  }
});
