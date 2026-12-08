# Coding Style

## Style Authority

Variant: Recommended. Style authority: [ShellCheck wiki](https://www.shellcheck.net/wiki/) and shfmt conventions.

Variant: Recommended. Style authority: [typescript-eslint recommended configurations](https://typescript-eslint.io/users/configs) and Prettier defaults.

## Toolchain

### shell

- Formatting: shfmt, configured in `.editorconfig`.
- Linting: ShellCheck, configured in `.shellcheckrc`.
- Type checking: none.
- Testing: `node:test`.

### typescript

- Formatting: Prettier, configured in `.prettierrc.json`.
- Linting: ESLint with typescript-eslint, configured in `eslint.config.mjs`.
- Type checking: TypeScript compiler, configured in `tsconfig.json`.
- Testing: none.

These tools and their configuration govern every concern listed above except testing.

## Code Comments

`Full` — Document module responsibilities and relationships, important types, public interfaces, and nontrivial functions, including private helpers. Explain purpose and relevant inputs, outputs, side effects, and failures; explain business rules, edge cases, design decisions, and complex flows beside the implementation.

- Apply coverage to new or materially changed units and fill missing required explanations within those units.
- Use native documentation-comment syntax for contracts and nearby inline comments for implementation reasoning.
- Exclude generated and vendored code from manual additions. Meet license and tooling requirements for comments under every policy, including adding required notices, directives, or documentation comments.

Documentation comments use `#` comments.

Documentation comments use JSDoc `/** ... */` blocks.

## Style Rules

### shell

- Start every script with an explicit shebang, `#!/usr/bin/env bash` for Bash or `#!/bin/sh` for POSIX scripts, start sourced libraries with `# shellcheck shell=bash`, and keep Bash features out of `sh` scripts.
- Begin Bash scripts with `set -euo pipefail`, and handle expected failures explicitly with `if` or `|| true` plus a comment.
- Create temporary files and directories with `mktemp`, and remove them in a `trap ... EXIT` handler.
- Write error messages to standard error and exit with a non-zero status.
- Use arrays, not strings, for lists and command arguments, and expand them as `"${array[@]}"`.
- Put `source` lines at the top of the script, after the header comment and `set` options, and give ShellCheck a `# shellcheck source=path` directive when the sourced path is computed.

### typescript

- Prefer named exports, and use a default export only where a framework or tool requires one, such as configuration files.
- Validate data at boundaries (network, storage, user input, environment) and give it a precise type there; trust types internally.
- Prefer real implementations or in-memory fakes over mocks; mock only external boundaries, and assert on calls only when the call is the behavior under test.
- Test observable behavior through the public API, and name each test after the behavior and its expected outcome.
- Model alternatives with discriminated unions instead of optional fields or boolean flags.
- Use `undefined` for absent values unless an external API requires `null`.

## Naming

- Name TypeScript files in `kebab-case`, including test files named `<name>.test.ts`.
- Name namespace imports in `lowerCamelCase`.
- Prefix shell functions of a module with the module name, such as `backend_apt_render` or `distro_debian_repos`, so that dispatch by name stays possible.
- Prefix global shell variables with `_MC_` or with a prefix of their module, such as `_APT_` or `_URL_`, so that ShellCheck can check each source file on its own.

## Bash Conventions

- Put logic in functions and declare function variables with `local`.
- Begin the built script with `set -Eeuo pipefail`, and check the status of critical commands explicitly instead of relying on `errexit` alone.
- Do not add a `BASH_SOURCE` execution guard around the entry point; the built script must also run when piped into `bash`.
- Substitute template placeholders only with an assignment of the form `out=${out//"{{KEY}}"/"$value"}` without outer double quotes; other forms behave differently between Bash 4.2 and 5.2.
- Keep templates in here-documents inside functions, never directly inside a command substitution.
- Guard expansions of possibly empty arrays with `${array[@]+"${array[@]}"}`.

## TypeScript Conventions

- Treat data of unknown shape as `unknown` and narrow it with a type guard or schema validation before use.
- Never use a type assertion to bypass type checking; allow one only where a framework or tool integration requires it, with the evidence stated.
