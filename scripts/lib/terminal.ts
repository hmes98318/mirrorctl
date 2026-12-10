/**
 * Colored status output shared by the development scripts.
 *
 * Colors are applied only when the target stream is a terminal; `NO_COLOR` and
 * `FORCE_COLOR` are honored by `util.styleText`.
 */
import { styleText } from "node:util";

type Style = Parameters<typeof styleText>[0];

function paint(style: Style, text: string, stream: NodeJS.WriteStream): string {
  return styleText(style, text, { stream });
}

/** Prints the start of a step that may take a while. */
export function step(message: string): void {
  process.stdout.write(
    `${paint(["cyan", "bold"], "›", process.stdout)} ${message}\n`,
  );
}

/** Prints the successful result of a step. */
export function success(message: string): void {
  process.stdout.write(
    `${paint(["green", "bold"], "✔", process.stdout)} ${message}\n`,
  );
}

/** Prints a problem that does not stop the script. */
export function warn(message: string): void {
  process.stderr.write(
    `${paint(["yellow", "bold"], "!", process.stderr)} ${message}\n`,
  );
}

/** Prints a failure; the caller decides how to exit. */
export function fail(message: string): void {
  process.stderr.write(
    `${paint(["red", "bold"], "✖", process.stderr)} ${message}\n`,
  );
}

/** Dims secondary details such as paths. */
export function dim(text: string): string {
  return paint(["gray"], text, process.stdout);
}

/**
 * Restores the default terminal colors.
 *
 * Child processes such as the Docker CLI write their own escape sequences to the
 * inherited terminal and can leave it colored, so call this after each of them.
 */
export function resetColors(): void {
  if (process.stdout.isTTY) {
    process.stdout.write("\u001b[0m");
  }

  if (process.stderr.isTTY) {
    process.stderr.write("\u001b[0m");
  }
}
