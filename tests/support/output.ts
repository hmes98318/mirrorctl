/**
 * Reads the change summary that `--dry-run` prints.
 */
import assert from "node:assert/strict";

/**
 * Returns the content that a dry run would give a file: the unchanged and added
 * lines of its section in the change summary.
 */
export function plannedContent(output: string, file: string): string {
  const lines = output.split("\n");
  const header = lines.findIndex(
    (line) => line.startsWith(`--- ${file} (`) && line.endsWith(")"),
  );

  assert.notEqual(header, -1, `no change of ${file} in:\n${output}`);
  const body = lines.slice(header + 1);
  // Every line of a section carries a prefix, so an empty line ends it.
  const end = body.indexOf("");

  return body
    .slice(0, end)
    .filter((line) => !line.startsWith("-"))
    .map((line) => `${line.slice(1)}\n`)
    .join("");
}

/** Returns the files that a dry run would change. */
export function plannedFiles(output: string): string[] {
  return [...output.matchAll(/^--- (\S+) \((?:create|modify|remove)\)$/gm)].map(
    (match) => match[1] ?? "",
  );
}
