# Testing

## Policy

| Surface                                         | Requirement  | Depth | Dependency strategy                                    |
| ----------------------------------------------- | ------------ | ----- | ------------------------------------------------------ |
| Source detection, classification, and rendering | Required     | Broad | Offline fixtures inspected with `--root`               |
| End-to-end distribution flows                   | Required     | Broad | Real distribution containers and real public mirrors   |
| Failure handling and rollback                   | Required     | Broad | Containers with local fake mirrors and injected faults |
| Tooling under `scripts/`                        | Not required | —     | —                                                      |

Every change to mirrorctl behavior adds or updates tests for the affected required surfaces. Tooling under `scripts/` carries no test obligation, but its behavior must still be verified by running it.

## Seams

Test mirrorctl only through the command line of the built script, run inside containers. Agree any other seam with the user before writing tests for it.

- Fixtures: run `status`, `backups`, and `apply` or `restore` with `--dry-run` against a fixture directory given with `--root`, and assert on output and exit status.
- End to end: apply a mirror, install a package, switch back to the official sources, and restore, then assert that files match their original bytes.
- Faults: provoke unreachable and broken mirrors, missing CA certificates, and interrupts, and assert that the system is unchanged or rolled back.

## Method

- Develop behavior test-first in vertical slices: write one failing test, then the smallest implementation that passes it.
- Take expected values from an independent source, such as the vendor defaults shipped in a distribution image, a literal written by hand, or the design documents. Never compute them with the implementation under test.
- Share no state between tests, and use the network, mirrors, or the clock only where the surface's dependency strategy requires it.
- Do not put conditionals or loops in test bodies; generate repeated cases by calling `test` once per entry of a case table.
- Cover each behavior once. Add a case for another input, release, or backend only when it takes a different path through the code.
- Run a fixture test of behavior that every backend shares on `centos:7` only, which has the oldest supported Bash; a test of how Bash reads a terminal or a piped script runs on a current release too.
- Test what the interface does, not how it is drawn: assert on the text it shows, the keys it answers, and the state it leaves behind, never on layout, colors, truncation, frame characters, or screen size.

## Mirrors

- Name a mirror of the catalog only through `tests/support/mirror.ts`, so that using another one is a change in that module and nowhere else. What the fixture systems under `tests/roots/` record is input, and keeps the mirror it was recorded with.
- End-to-end tests that reach real public mirrors pass `--mirror auto` and check the system against the mirror that mirrorctl reports it chose. Use a fixed mirror only when the expectation depends on what that mirror carries, such as a release that has left the mirrors, and state why in a comment.
- Test containers run with the time zone that `tests/support/mirror.ts` names, so that mirrorctl finds the country and `--mirror auto` measures the mirrors near it instead of every mirror of the catalog. A test of a system whose location is unknown sets its own time zone.

## Containers

- Run tests through `npm test`.
- When an official image lacks software that mirrorctl needs to run, derive a test image from it with a Dockerfile under `tests/images/` instead of installing the software in each container. Build derived images with `npm run test-images`, and name them `mirrorctl-test/<case>:<architecture>`.
- A test that needs a system with less than its image has removes the software inside its own container; a test of what mirrorctl does without the software starts from the official image.
- Run containers with `--rm` and mount the built script and fixtures read-only. Never remove containers, images, or volumes that the tests did not create, and never prune.
- Verify Bash 4.2 support on `centos:7`; the `bash:4.2` image does not reproduce its behavior.
- Cover both `amd64` and `arm64` where an image exists.
- The test tooling must work with the Docker of the GitHub-hosted runners, 28.0 with API 1.48, and not only with a current Docker Desktop: use no Docker option that needs a newer API. Reproduce the runners locally by setting `DOCKER_API_VERSION=1.48`, which makes the client refuse such an option as the runners do.
- Report every supported version and architecture that was not tested.
