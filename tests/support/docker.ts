/**
 * Disposable containers for the tests.
 *
 * Every test gets its own container, started with `--rm` and with the built
 * script and the fixtures mounted read-only. Containers carry a label with the id
 * of the test run so that the runner can remove leftovers of its own run only.
 */
import path from "node:path";

import { REPOSITORY_ROOT } from "../../scripts/lib/build.ts";
import { capture } from "../../scripts/lib/process.ts";
import type { CommandResult } from "../../scripts/lib/process.ts";
import type { Platform } from "./matrix.ts";
import { TEST_TIME_ZONE } from "./mirror.ts";

/** Label that marks containers created by the tests. */
export const CONTAINER_LABEL = "mirrorctl-test";

/** A running container. */
export interface Container {
  /** Id that the Docker command line knows the container by. */
  readonly id: string;
  /** Runs a Bash-free shell snippet with `sh -c` and returns its outcome. */
  sh(script: string, options?: ExecOptions): Promise<CommandResult>;
  /**
   * Runs a shell snippet that must succeed and returns its standard output.
   * Throws with the full output otherwise, which is meant for test setup.
   */
  mustSh(script: string, options?: ExecOptions): Promise<string>;
  /** Writes a file, creating its parent directory. */
  writeFile(file: string, content: string): Promise<void>;
  /** Returns the content of a file. */
  readFile(file: string): Promise<string>;
}

/** Options of {@link Container.sh}. */
export interface ExecOptions {
  /** Standard input of the command. */
  readonly input?: string;
  /** Defaults to five minutes. */
  readonly timeoutMs?: number;
}

/** What a container is started from. */
export interface ContainerSpec {
  readonly image: string;
  readonly platform: Platform;
  readonly setup?: string;
}

const DEFAULT_TIMEOUT_MS = 300_000;

function bindMount(source: string, target: string): string {
  return `type=bind,source=${source},target=${target},readonly`;
}

async function start(spec: ContainerSpec): Promise<string> {
  const result = await capture(
    "docker",
    [
      "run",
      "--detach",
      "--rm",
      "--init",
      "--pull=never",
      "--platform",
      spec.platform,
      "--label",
      `${CONTAINER_LABEL}=${process.env.MC_TEST_RUN_ID ?? "manual"}`,
      "--add-host",
      "host.docker.internal:host-gateway",
      "--env",
      `TZ=${TEST_TIME_ZONE}`,
      "--mount",
      bindMount(path.join(REPOSITORY_ROOT, "dist"), "/mirrorctl"),
      "--mount",
      bindMount(path.join(REPOSITORY_ROOT, "tests", "roots"), "/roots"),
      spec.image,
      // Ends the container even if the test process dies before removing it.
      "sleep",
      "1800",
    ],
    { timeoutMs: DEFAULT_TIMEOUT_MS },
  );

  if (result.code !== 0) {
    throw new Error(`Cannot start ${spec.image}: ${result.stderr}`);
  }

  return result.stdout.trim();
}

function wrap(id: string): Container {
  async function sh(
    script: string,
    options: ExecOptions = {},
  ): Promise<CommandResult> {
    const timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS;
    const result = await capture(
      "docker",
      ["exec", "--interactive", id, "sh", "-c", script],
      {
        input: options.input,
        timeoutMs,
      },
    );

    if (result.timedOut) {
      throw new Error(
        `Timed out after ${String(timeoutMs)} ms: ${script}\n${result.stdout}${result.stderr}`,
      );
    }

    return result;
  }

  async function mustSh(
    script: string,
    options?: ExecOptions,
  ): Promise<string> {
    const result = await sh(script, options);

    if (result.code !== 0) {
      throw new Error(
        `Command failed (${String(result.code)}): ${script}\n${result.stdout}${result.stderr}`,
      );
    }

    return result.stdout;
  }

  return {
    id,
    sh,
    mustSh,
    async writeFile(file: string, content: string): Promise<void> {
      await mustSh(`mkdir -p "$(dirname '${file}')" && cat > '${file}'`, {
        input: content,
      });
    },
    readFile(file: string): Promise<string> {
      return mustSh(`cat '${file}'`);
    },
  };
}

/** Starts a container, runs the body, and always removes the container. */
export async function withContainer(
  spec: ContainerSpec,
  body: (container: Container) => Promise<void>,
): Promise<void> {
  const id = await start(spec);

  try {
    const container = wrap(id);

    if (spec.setup !== undefined) {
      await container.mustSh(spec.setup);
    }

    await body(container);
  } finally {
    await capture("docker", ["rm", "--force", id], {
      timeoutMs: DEFAULT_TIMEOUT_MS,
    });
  }
}
