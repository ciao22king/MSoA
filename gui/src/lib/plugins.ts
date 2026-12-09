import type { LogLine } from '../components/LogPanel';

/**
 * `~/.msoa/plugins.tsv` — one plugin per line, `name<TAB>stage<TAB>command`,
 * with `#` comments and blank lines around them. The window edits the same text
 * the CLI parses, so a comment or an odd line survives an edit.
 */

/** The only stage the CLI runs today (`msoa help plugins`). */
export const STAGES = ['post-translate'];

export type PluginRow = {
  /** Position in the file, 0-based: the arc that edits it. */
  line: number;
  name: string;
  stage: string;
  command: string;
};

export type ParsedPlugins = {
  rows: PluginRow[];
  problems: string[];
};

function strip(line: string): string {
  return line.endsWith('\r') ? line.slice(0, -1) : line;
}

/** The same checks `msoa plugins check` makes, so the sheet can warn early. */
export function parsePlugins(text: string): ParsedPlugins {
  const rows: PluginRow[] = [];
  const problems: string[] = [];
  const seen = new Set<string>();

  text
    .split('\n')
    .map(strip)
    .forEach((line, index) => {
      const trimmed = line.trim();
      if (trimmed === '' || trimmed.startsWith('#')) return;
      // The CLI reads with `IFS=$tab read -r name stage command`, so the
      // command is the rest of the line — a tab inside it is part of the
      // command, not an extra field. Split on the first two tabs only.
      const first = line.indexOf('\t');
      const second = first < 0 ? -1 : line.indexOf('\t', first + 1);
      if (first < 0 || second < 0) {
        problems.push(`line ${index + 1}: expected name, stage and command separated by tabs`);
        return;
      }
      const name = line.slice(0, first);
      const stage = line.slice(first + 1, second);
      const command = line.slice(second + 1);
      if (name.trim() === '') problems.push(`line ${index + 1}: a plugin with no name`);
      if (!STAGES.includes(stage)) problems.push(`line ${index + 1}: unknown stage: ${stage}`);
      if (command.trim() === '') problems.push(`line ${index + 1}: ${name} has no command`);
      if (seen.has(name)) problems.push(`line ${index + 1}: ${name} is listed twice`);
      seen.add(name);
      rows.push({ line: index, name, stage, command });
    });

  return { rows, problems };
}

/** The text as it goes back to disk: one final newline, nothing else changed. */
export function joinPlugins(lines: string[]): string {
  const copy = [...lines];
  while (copy.length > 0 && copy[copy.length - 1].trim() === '') copy.pop();
  return copy.length === 0 ? '' : `${copy.join('\n')}\n`;
}

export function replaceLine(lines: string[], index: number, line: string): string[] {
  return lines.map((current, position) => (position === index ? line : current));
}

export function removeLine(lines: string[], index: number): string[] {
  return lines.filter((_, position) => position !== index);
}

export function appendLine(lines: string[], line: string): string[] {
  const copy = [...lines];
  while (copy.length > 0 && copy[copy.length - 1].trim() === '') copy.pop();
  return [...copy, line, ''];
}

export function pluginLine(row: { name: string; stage: string; command: string }): string {
  return [row.name.trim(), row.stage.trim(), row.command.trim()].join('\t');
}

/** Which plugin produced which post-translation step: the stage and its place. */
export function stepLabel(rows: PluginRow[], row: PluginRow): string {
  const peers = rows.filter((entry) => entry.stage === row.stage);
  const position = peers.findIndex((entry) => entry.line === row.line);
  return `${row.stage} ${position + 1} of ${peers.length}`;
}

/** The CLI names each plugin it ran in the translation log, in order. */
export function ranInLog(lines: LogLine[], name: string): boolean {
  return lines.some((line) => line.text.includes(`plugin ${name} `));
}
