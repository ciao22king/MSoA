import type { LogLine } from '../components/LogPanel';
import { fieldValue, stdoutText } from './cliOutput';

/**
 * `msoa optimize <path> --dry-run [--json]`. With `--json` the record goes to
 * stdout and the report to stderr, so both streams are read here: the profile
 * and the ranked plans are only in the human half.
 */
export type PlanRow = {
  method: string;
  level: string;
  score: number;
};

export type AiReport = {
  target: string | null;
  payload: string | null;
  objective: string | null;
  profile: string | null;
  model: string | null;
  plans: PlanRow[];
  json: string | null;
  jsonError: string | null;
};

const PLAN = /^\s*(-?\d+(?:\.\d+)?)\s+level\s+(\d+)\s+(\S+)\s*$/;

export function readAi(lines: LogLine[]): AiReport {
  const text = lines.map((line) => line.text).join('\n');
  const plans: PlanRow[] = [];

  for (const line of text.split('\n')) {
    const match = PLAN.exec(line);
    if (!match) continue;
    const score = Number(match[1]);
    if (!Number.isFinite(score)) continue;
    plans.push({ score, level: match[2], method: match[3] });
  }
  plans.sort((left, right) => right.score - left.score);

  const raw = stdoutText(lines);
  const start = raw.indexOf('{');
  const end = raw.lastIndexOf('}');
  let json: string | null = null;
  let jsonError: string | null = null;
  if (start >= 0 && end > start) {
    const slice = raw.slice(start, end + 1);
    try {
      JSON.parse(slice);
      json = slice;
    } catch (reason: unknown) {
      jsonError = String(reason);
    }
  }

  return {
    target: fieldValue(lines, 'target'),
    payload: fieldValue(lines, 'payload'),
    objective: fieldValue(lines, 'objective'),
    profile: fieldValue(lines, 'profile'),
    model: fieldValue(lines, 'model'),
    plans,
    json,
    jsonError,
  };
}

/** `app, 1.2 MB, 456 files` — the three parts the CLI prints, kept apart. */
export function readPayload(value: string | null): string[] {
  if (!value) return [];
  return value
    .split(',')
    .map((part) => part.trim())
    .filter((part) => part !== '');
}

/** `text 0.42 / gzip 0.31 / cores 8` — label/value pairs, as printed. */
export function readProfile(value: string | null): Array<{ label: string; value: string }> {
  if (!value) return [];
  return value
    .split('/')
    .map((part) => part.trim())
    .filter((part) => part !== '')
    .map((part) => {
      const space = part.lastIndexOf(' ');
      if (space < 0) return { label: part, value: '' };
      return { label: part.slice(0, space).trim(), value: part.slice(space + 1).trim() };
    });
}

/** `student.tsv, 785 parameters, 30 -> 16 -> 16 -> 1` — the model card line. */
export function readModel(value: string | null): Array<{ label: string; value: string }> {
  if (!value) return [];
  const parts = value
    .split(',')
    .map((part) => part.trim())
    .filter((part) => part !== '');
  return parts.map((part, index) => {
    const label = index === 0 ? 'File' : index === 1 ? 'Parameters' : 'Shape';
    return { label, value: part };
  });
}
