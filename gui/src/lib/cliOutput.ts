import type { LogLine } from '../components/LogPanel';

/** Everything the run wrote on stdout, in order: the CLI's own machine output. */
export function stdoutText(lines: LogLine[]): string {
  return lines
    .filter((line) => line.stream === 'stdout')
    .map((line) => line.text)
    .join('\n');
}

/**
 * The value of a `msoa_field` line — the CLI prints two spaces, the label
 * padded to 14 columns, then the value: `  output        /Users/…/App.app`.
 * The last one wins, so a re-run cannot show a stale path.
 */
export function fieldValue(lines: LogLine[], label: string): string | null {
  const escaped = label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const pattern = new RegExp(`^\\s+${escaped}\\s+\\S`);
  for (let index = lines.length - 1; index >= 0; index -= 1) {
    const line = lines[index];
    if (line.stream !== 'stdout') continue;
    const match = pattern.exec(line.text);
    if (match) return line.text.slice(match[0].length - 1).trim();
  }
  return null;
}

/** Every line the run printed, both streams, in order. */
export function allText(lines: LogLine[]): string {
  return lines.map((line) => line.text).join('\n');
}

/** `fieldValue` over a block of text rather than a line list. */
export function fieldIn(text: string, label: string): string | null {
  const escaped = label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const pattern = new RegExp(`^\\s+${escaped}\\s+\\S`, 'm');
  const match = pattern.exec(text);
  if (!match) return null;
  const start = match.index + match[0].length - 1;
  const end = text.indexOf('\n', start);
  return text.slice(start, end < 0 ? undefined : end).trim();
}
