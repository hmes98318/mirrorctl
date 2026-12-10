/**
 * Child process helpers shared by the development scripts and the test support.
 *
 * Commands are always started without a shell, so arguments need no quoting and
 * behave the same on Windows, macOS, and Linux.
 */
import { spawn } from "node:child_process";

/** Outcome of a command whose output was captured. */
export interface CommandResult {
  /** Exit status, or 128 when the process ended because of a signal. */
  readonly code: number;
  readonly stdout: string;
  readonly stderr: string;
  /** True when the command was killed because it exceeded its timeout. */
  readonly timedOut: boolean;
}

/** Options for {@link capture}. */
export interface CaptureOptions {
  /** Data written to the command's standard input before it is closed. */
  readonly input?: string;
  /** Milliseconds after which the command is killed. */
  readonly timeoutMs?: number;
}

/**
 * Runs a command and collects its output.
 *
 * Resolves for any exit status; rejects only when the command cannot be started,
 * for example because it is not installed.
 */
export function capture(
  command: string,
  args: readonly string[],
  options: CaptureOptions = {},
): Promise<CommandResult> {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { stdio: ["pipe", "pipe", "pipe"] });
    const stdout: Buffer[] = [];
    const stderr: Buffer[] = [];
    let timedOut = false;
    const timer =
      options.timeoutMs === undefined
        ? undefined
        : setTimeout(() => {
            timedOut = true;
            child.kill("SIGKILL");
          }, options.timeoutMs);

    child.stdout.on("data", (chunk: Buffer) => stdout.push(chunk));
    child.stderr.on("data", (chunk: Buffer) => stderr.push(chunk));
    // A command that exits without reading its input closes the pipe early; that
    // is not an error of the caller.
    child.stdin.on("error", () => undefined);
    child.on("error", (error) => {
      clearTimeout(timer);
      reject(error);
    });
    child.on("close", (code) => {
      clearTimeout(timer);
      resolve({
        code: code ?? 128,
        stdout: Buffer.concat(stdout).toString("utf8"),
        stderr: Buffer.concat(stderr).toString("utf8"),
        timedOut,
      });
    });
    child.stdin.end(options.input ?? "");
  });
}

/**
 * Runs a command attached to the current terminal.
 *
 * @return the exit status, or 128 when the process ended because of a signal.
 */
export function runAttached(
  command: string,
  args: readonly string[],
  env: NodeJS.ProcessEnv = process.env,
): Promise<number> {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { stdio: "inherit", env });

    child.on("error", reject);
    child.on("close", (code) => {
      resolve(code ?? 128);
    });
  });
}

/** Reports whether a command can be started on this machine. */
export async function isAvailable(command: string): Promise<boolean> {
  try {
    const result = await capture(command, ["--version"], { timeoutMs: 30_000 });

    return result.code === 0;
  } catch {
    return false;
  }
}
