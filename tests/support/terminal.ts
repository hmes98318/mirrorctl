/**
 * Drives the full-screen interface through a terminal inside a container: waits
 * for text to appear, then types keys.
 */
import { spawn } from "node:child_process";
import { stripVTControlCharacters } from "node:util";

import type { Container } from "./docker.ts";

/** Byte sequences that a terminal sends for keys. */
export const KEYS = {
  enter: "\r",
  escape: "\u001b",
  up: "\u001b[A",
  down: "\u001b[B",
  right: "\u001b[C",
  end: "\u001b[F",
  interrupt: "\u0003",
} as const;

/** Text that only the main menu of mirrorctl shows, in its key hints. */
export const MAIN_MENU = /1-6 jump/;

/** The title line of the mirror list, which the main menu does not show. */
export const MIRROR_LIST = /› Choose a mirror/;

/** The review of changes, drawn down to its key hints. */
export const REVIEW = /› Review[\s\S]*Enter apply/;

/** One step of a session: wait until the text shows up, then type. */
export interface Step {
  /** Text expected in the output that followed the previous step. */
  readonly see: RegExp;
  /** Work in the container to finish once the text shows up, before typing. */
  readonly before?: () => Promise<unknown>;
  /** Keys to type, if any. */
  readonly type?: string;
}

/** What a session printed and how it ended. */
export interface Session {
  readonly code: number;
  /** Everything printed, without terminal control sequences. */
  readonly screen: string;
  /** Everything printed, including the control sequences. */
  readonly raw: string;
}

/** Options of {@link runOnTerminal}. */
export interface TerminalOptions {
  readonly rows?: number;
  readonly columns?: number;
  /** Seconds to wait for the text of each step. */
  readonly patience?: number;
}

/**
 * Returns the text of the last frame of the full-screen interface that shows the
 * pattern, or an empty string when none does.
 */
export function lastFrame(session: Session, pattern: RegExp): string {
  // Every frame starts by moving the cursor home.
  const frames = session.raw
    .split("\u001b[H")
    .map((frame) => stripVTControlCharacters(frame));

  return frames.filter((frame) => pattern.test(frame)).at(-1) ?? "";
}

/**
 * Runs a shell command on a terminal of the given size and goes through the
 * steps. Fails when a text does not appear in time or the command ends early.
 */
export function runOnTerminal(
  container: Container,
  command: string,
  steps: readonly Step[],
  options: TerminalOptions = {},
): Promise<Session> {
  const { rows = 30, columns = 100, patience = 120 } = options;
  const inner = `stty icrnl isig rows ${String(rows)} cols ${String(columns)}; ${command}`;
  const child = spawn("docker", [
    "exec",
    "--interactive",
    "--env",
    "TERM=xterm",
    container.id,
    "script",
    "-qec",
    inner,
    "/dev/null",
  ]);

  return new Promise((resolve, reject) => {
    let raw = "";
    // Where the output that followed the previous step starts.
    let seen = 0;
    let next = 0;
    let timer: NodeJS.Timeout | undefined;

    const fail = (reason: string): void => {
      clearTimeout(timer);
      child.kill();
      reject(
        new Error(
          `${reason}\n--- screen\n${stripVTControlCharacters(raw).slice(-4000)}`,
        ),
      );
    };

    const waitFor = (step: Step | undefined): void => {
      clearTimeout(timer);

      if (step !== undefined) {
        timer = setTimeout(() => {
          fail(`Did not see ${String(step.see)}`);
        }, patience * 1000);
      }
    };

    // Set while the work of a step runs, which holds the session at that step.
    let working = false;

    const finish = (step: Step): void => {
      // Only output that follows the keys can answer them.
      seen = raw.length;
      next++;
      waitFor(steps[next]);

      if (step.type !== undefined) {
        child.stdin.write(step.type);
      }
    };

    const advance = (): void => {
      for (let step = steps[next]; step !== undefined; step = steps[next]) {
        if (
          working ||
          !step.see.test(stripVTControlCharacters(raw.slice(seen)))
        ) {
          return;
        }

        const { before } = step;

        if (before === undefined) {
          finish(step);
          continue;
        }

        working = true;
        clearTimeout(timer);
        before().then(
          () => {
            working = false;
            finish(step);
            advance();
          },
          (error: unknown) => {
            fail(`The work of a step failed: ${String(error)}`);
          },
        );
      }
    };

    const collect = (chunk: Buffer): void => {
      raw += chunk.toString("utf8");
      advance();
    };

    child.stdout.on("data", collect);
    child.stderr.on("data", collect);
    child.on("error", (error) => {
      fail(error.message);
    });
    child.on("close", (code) => {
      if (next < steps.length) {
        fail(`The command ended before ${String(steps[next]?.see)} appeared`);

        return;
      }

      clearTimeout(timer);
      resolve({ code: code ?? -1, screen: stripVTControlCharacters(raw), raw });
    });
    waitFor(steps[0]);
  });
}
