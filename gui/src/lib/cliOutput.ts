import type { LogLine } from '../components/LogPanel';

/** Everything the run wrote on stdout, in order: the CLI's own machine output. */
export function stdoutText(lines: LogLine[]): string {
  return lines
    .filter((line) => line.stream === 'stdout')
    .map((line) => line.text)
    .join('\n');
}

/**
 * A `msoa_field` line, matched exactly: two spaces, the label, then spaces up
 * to column 16 (`  %-14s %s`), then the value. A line that only starts with the
 * label word — a note `-- version reduced to fit`, or an unpadded line — is
 * prose, not a field, and must not be read as one. Labels longer than 14
 * columns (`already compatible`) exceed the pad, so for them the rule is at
 * least one space after the label. `msoa_field` in lib/msoa/40-inspect.sh.
 */
function fieldPattern(label: string, flags = ''): RegExp {
  const escaped = label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  // `%-14s %s`: pad the label to 14 columns, then one separating space.
  const pad = label.length <= 14 ? ` {${14 - label.length}} ` : ' ';
  return new RegExp(`^  ${escaped}${pad}`, flags);
}

/**
 * The value of a `msoa_field` line — the CLI prints two spaces, the label
 * padded to 14 columns, then the value: `  output        /Users/…/App.app`.
 * The last one wins, so a re-run cannot show a stale path.
 */
export function fieldValue(lines: LogLine[], label: string): string | null {
  const pattern = fieldPattern(label);
  for (let index = lines.length - 1; index >= 0; index -= 1) {
    const line = lines[index];
    if (line.stream !== 'stdout') continue;
    const match = pattern.exec(line.text);
    if (match) return line.text.slice(match[0].length).trim();
  }
  return null;
}

const MESSAGE_LIMIT = 160;

/**
 * The first line worth reading when a run failed: the first stderr line, or the
 * last thing it printed if it said nothing on stderr. One line, cut if long.
 */
export function firstError(lines: LogLine[]): string | null {
  const readable = (line: LogLine) => {
    const text = line.text.trim().split('\n')[0].trim();
    if (text === '') return null;
    return text.length > MESSAGE_LIMIT ? `${text.slice(0, MESSAGE_LIMIT - 1)}…` : text;
  };
  for (const line of lines) {
    if (line.stream !== 'stderr') continue;
    const text = readable(line);
    if (text) return text;
  }
  for (let index = lines.length - 1; index >= 0; index -= 1) {
    const text = readable(lines[index]);
    if (text) return text;
  }
  return null;
}

/** Every line the run printed, both streams, in order. */
export function allText(lines: LogLine[]): string {
  return lines.map((line) => line.text).join('\n');
}

/** `fieldValue` over a block of text rather than a line list. The last match
 * wins, as in `fieldValue`: a run can print the same label twice (the update
 * command prints `version` in its analysis and again on its own line). */
export function fieldIn(text: string, label: string): string | null {
  const pattern = fieldPattern(label, 'gm');
  let value: string | null = null;
  for (const match of text.matchAll(pattern)) {
    const start = match.index + match[0].length;
    const end = text.indexOf('\n', start);
    value = text.slice(start, end < 0 ? undefined : end).trim();
  }
  return value;
}
