# Development

The design source of truth is `docs/architecture.md`; supported distribution versions are defined in `docs/distro-support.md`.

## Distribution

- Ship mirrorctl as one self-contained script built from `src/` and `data/`. Never download code, templates, or configuration while it runs.
- Never edit files under `dist/`; regenerate them with `npm run build`.
- Distribute `mirrorctl.sh` and `mirrorctl.sh.sha256` only as the assets of a GitHub Release. The CI workflow attaches them to the draft release of a pushed version tag after its checks and tests pass, and a maintainer publishes the draft. Never commit them to the repository or upload them by hand.
- Keep release immutability enabled for the repository. Never move, delete, or reuse a version tag whose release is published; release a new version instead.
- Never edit `data/time-zones.conf` by hand; regenerate it with `npm run update-time-zones`.
- Keep everything after the built script's version check inside the one `{ … }` command that the build puts around it, end that command with `main "$@"` and `exit`, and keep all other behavior inside functions, so that a truncated download runs nothing.
- Read interactive input from `/dev/tty`, because standard input may carry the script itself.

## Mirror Catalog

- Record in `data/mirrors/` only mirrors that a distribution provides and large public mirrors that an organization runs. Never record personal or small self-hosted mirrors.
- Record a mirror only when it serves HTTPS, and verify every declared tree with `npm run check-mirrors`.
- Record the bandwidth of a mirror only as a published mirror list reports it, never as a measurement or an estimate.

## Compatibility

- Support Bash 4.2 and later. Do not use `local -n`, `mapfile -d`, `${variable@Q}`, or `wait -n`.
- Do not depend on `awk`, `diff`, `cmp`, `envsubst`, `dialog`, or `whiptail`; require only Bash, coreutils-level commands, `flock`, and one of `curl` or `wget`.
- Use only command options that BusyBox also accepts in code that runs on Alpine.

## Design Constraints

- Keep package-manager format logic in backends and distribution differences in distribution modules; the core flow contains no distribution conditionals.
- Describe distributions and mirrors as data, so that adding one does not change the flow.
- Rebuild official repository entries from templates; never modify a user's file by text substitution. Preserve all other content verbatim.
- Use a package manager's override layer instead of rewriting vendor files wherever it provides one.
- Design for physical machines and virtual machines; containers are a test environment. Add no code path or fallback that exists only because a container image lacks a tool or a certificate bundle.
- Check what a command needs (privilege, `curl` or `wget`, `flock`, CA certificates) once, when the command starts, and end with one message that names everything missing. Do not degrade or substitute another tool.
- Fail closed: stop without changing the system on an unknown version, when no official entry is found, or when a mirror lacks required data.
- Make every operation idempotent; applying the same source twice writes nothing the second time.
- Do not trust a package manager's exit status without the options that make failures visible, as listed in the trial and verification section of `docs/architecture.md`.
- Write user-facing messages in en-US.
- Restore the terminal settings and screen on every way out of the full-screen interface.

## Scripts

- Write development tooling in `scripts/` as TypeScript that Node.js 24 LTS runs directly. Never compile it to JavaScript.
- Keep scripts working on Windows, macOS, and Linux.
- Keep only executable entry points at the first level of `scripts/`, and put all other code in subdirectories.
- Begin every entry point with a documentation comment that describes its usage and options.
- Extract shared code only when more than one caller actually needs it; do not split modules for their own sake.
- Prefer the Node.js standard library. Add a dependency only when it is mainstream, stable, actively maintained, and has a clear purpose.
- Color terminal output and report the state of each step. Account for output from the Docker CLI changing terminal colors.
