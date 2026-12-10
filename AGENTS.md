# AGENTS.md

<!-- project-standards: 0.7.0 -->

## Mandatory Instructions

Before making changes, read and follow:

- `docs/standards/common/development-guidelines.md`

Treat it as mandatory repository-wide guidance.

Before changing source code, scripts, tests, or toolchain configuration, also read and follow:

- `docs/standards/mirrorctl/coding-style.md`
- `docs/standards/mirrorctl/development.md`

Read these additional standards when the task touches their scope:

- `docs/standards/mirrorctl/testing.md`: any change to mirrorctl behavior or to tests.
- `docs/standards/mirrorctl/security-privacy.md`: any change to source classification, repository rendering, signing keys, network access, backups, or credential handling.

## Verification

Before finishing a change, run these commands and resolve every failure the change causes, without suppressing or disabling checks:

- `shfmt -w .` — (shell) applies formatting and automatic fixes.
- `shfmt -d . && shfmt -f . | xargs shellcheck` — (shell) checks formatting, linting, and types without modifying files.
- `npm test` — (shell) runs the tests.
- `npm run format` — (typescript) applies formatting and automatic fixes.
- `npm run verify` — (typescript) checks formatting, linting, and types without modifying files.
- `npm run build` — builds `dist/mirrorctl.sh` and its SHA-256 file.

## Hard Constraints

- Never run mirrorctl, test helpers, or any command that changes package sources on the host machine; run them only inside disposable Docker containers.

## Documentation Skill Prerequisite

This file and `docs/standards/` are maintained with [project-standards](https://github.com/hmes98318/project-standards).

Before the first documentation edit in each task, including `AGENTS.md` and `docs/standards/`, load the installed `project-standards` skill and complete its "Skill Version Check" first. It updates the skill automatically, without asking.

If the skill is not installed, ask the user whether to install it, following the [installation instructions](https://github.com/hmes98318/project-standards#installation), and leave documentation edits pending until it is available.

## Development Documentation

- Store development documentation under `docs/`.
- Write project development documentation in `zh-TW`.
- Keep all `AGENTS.md` files and files under `docs/standards/` in en-US.

Development documentation is a coherent technical explanation of the system as it currently is, not a record of changes.

- Content: explain what the subject is for, how it is structured and works, and why it is designed that way, including key decisions and trade-offs, so readers can understand the design without reading the source. Cover what the subject warrants and skip boilerplate sections. Do not record change history, task progress, or per-change implementation notes; version control and dedicated changelogs hold those.
- Form: write connected prose. Use lists and tables only for enumerable information such as steps, options, settings, or comparisons. State each fact once, in the section that owns it. Explain behavior and design rather than code mechanics; for exhaustive detail such as full schemas or signatures, point to the authoritative source, but still state the settings, defaults, and limits a reader needs to use the system.
- Structure: organize by subject from overview to detail, not by when changes were made.
- Before development: review the relevant documentation. For new features or changes to documented architecture, design, or behavior, revise the documentation to the intended design first, then implement according to it and correct any divergence.
- Updating: edit a document into its new final state instead of appending to it. Read the affected sections and the structure around them, then integrate the new information where it belongs: merge, rewrite, move, or delete existing content, remove outdated or duplicated statements, and keep terminology, cross-references, and related sections consistent. Reorganize sections when the change calls for it, but confine rewriting to the changed content and what depends on it. Prefer updating an existing document over creating a duplicate or conflicting one.

## Instruction Precedence

Follow instructions in this order:

1. Explicit task requirements.
2. The closest applicable `AGENTS.md`.
3. This root `AGENTS.md`.
4. Documents referenced by the applicable `AGENTS.md`.
5. Existing implementation patterns that do not conflict with the above.

Scoped `AGENTS.md` files may specialize local rules but must not weaken repository-wide hard constraints or the Documentation Skill Prerequisite.

## Commits

Follow the [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) specification for all commit messages: `<type>[(scope)][!]: <description>`.

Write commit messages in `en-US` while keeping Conventional Commits types, scopes, and footer tokens in English.

A commit message records the intent of one change; the diff already shows what changed. Describe only the changes actually being committed (for example, as shown by `git diff --staged`), not the whole task or conversation.

- Type: choose by the primary intent: `feat` new capability, `fix` bug fix, `perf` performance improvement, `refactor` restructuring without behavior change, `style` formatting without logic change, `docs` documentation only, `test` tests only, `build` or `ci` build and pipeline, `chore` other maintenance, `revert` reverting an earlier commit. Use only these types unless repository tooling defines others.
- Scope: add only when it names the one affected application or module; omit it for repository-wide or multi-module changes.
- Description: imperative mood where the language has one, lowercase initial where the language has case, no trailing period, naming the concrete change and its effect, not vague wording such as "update code" or "various improvements". Keep the whole first line, including type and scope, within 72 characters.
- One commit, one logical change. When the pending changes mix unrelated concerns, stage and commit them separately.
- Body: omit it when the description is self-explanatory. Otherwise add one or two sentences on why the change was needed, a non-obvious decision, or an impact on behavior or compatibility. Take reasons from the task or conversation; never invent motivation, impact, or references such as issue numbers. Use bullets only for genuinely separate points, at most three.
- Do not list files, functions, or individual edits, and do not mention accompanying tests, documentation, or formatting unless they are the change. Do not restate the description, repeat a point in different words, or narrate the working process.
- Mark breaking changes with `!` after the type or scope and a `BREAKING CHANGE:` footer that states the impact.
