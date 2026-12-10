/**
 * Reads the `.repo` files of a container, to compare what the package manager is
 * configured to do before and after a change.
 */
import type { Container } from "./docker.ts";

/** Settings of every section, by `<file> [<id>]`, as sorted `key=value` text. */
export type RepoSettings = ReadonlyMap<string, readonly string[]>;

/**
 * Returns the active settings of all sections. Comments are ignored, continued
 * lines are joined, and a section without `enabled` gets the default.
 */
export async function repoSettings(
  container: Container,
): Promise<RepoSettings> {
  const text = await container.mustSh(
    "for file in /etc/yum.repos.d/*.repo; do " +
      'echo "== $file"; cat "$file"; echo; done',
  );
  const sections = new Map<string, string[]>();
  let file = "";
  let lines: string[] | undefined;

  for (const line of text.split("\n")) {
    const header = /^\[([^\]]+)\]\s*$/.exec(line);

    if (line.startsWith("== ")) {
      file = line.slice(3);
      lines = undefined;
    } else if (header) {
      lines = [];
      sections.set(`${file} [${header[1] ?? ""}]`, lines);
    } else if (/^\s+\S/.test(line) && lines && lines.length > 0) {
      lines.push(`${lines.pop() ?? ""} ${line.trim()}`);
    } else if (/^[^\s#;]/.test(line)) {
      lines?.push(line.replace(/\s*=\s*/, "=").trimEnd());
    }
  }

  for (const settings of sections.values()) {
    if (!settings.some((setting) => setting.startsWith("enabled="))) {
      settings.push("enabled=1");
    }

    settings.sort();
  }

  return sections;
}
