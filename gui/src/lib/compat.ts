import type { ChipState } from '../components/Chip';

/**
 * The `msoa compat … --json` report, flattened for the screen. The macOS CLI
 * and the Windows port print different objects (schema 1 each,
 * `data/schemas/msoa-compat*.schema.json`), so every read here is optional: a
 * field that is not in the JSON produces no row at all.
 */

export type ReportRow = {
  label: string;
  value: string;
};

export type DependencyRow = {
  key: string;
  name: string;
  detail: string;
  state: ChipState;
};

export type CompatReport = {
  identity: ReportRow[];
  gate: ReportRow[];
  profile: { class: string; blockers: string | null; strategy: string | null; note: string | null } | null;
  frameworks: string[];
  dependencyFrameworks: DependencyRow[];
  dependencies: DependencyRow[];
  verdict: { raw: string; chip: ChipState };
  reasons: string[];
  plan: string[];
  command: string | null;
  raw: string;
};

type Json = Record<string, unknown>;

const VERDICT_CHIP: Record<string, ChipState> = {
  ready: 'ready',
  translatable: 'translatable',
  'translatable-with-shim': 'translatable',
  'needs-packs': 'missing-dependencies',
  'missing-dependencies': 'missing-dependencies',
  'no-declared-gate': 'no-declared-gate',
  blocked: 'blocked',
  unreadable: 'unreadable',
};

const LIBRARY_STATE: Record<string, ChipState> = {
  present: 'ready',
  bundle: 'ready',
  missing: 'missing-dependencies',
};

function record(value: unknown): Json | null {
  return typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Json) : null;
}

function text(value: unknown): string | null {
  if (typeof value === 'string') return value.trim() === '' ? null : value.trim();
  if (typeof value === 'number' || typeof value === 'boolean') return String(value);
  return null;
}

function list(value: unknown): unknown[] {
  return Array.isArray(value) ? value : [];
}

function row(label: string, value: unknown): ReportRow | null {
  const shown = text(value);
  if (shown === null) return null;
  return { label, value: shown };
}

function keep(rows: Array<ReportRow | null>): ReportRow[] {
  return rows.filter((entry): entry is ReportRow => entry !== null);
}

function hostValue(host: Json | null): string | null {
  if (!host) return null;
  const parts = [text(host.os), text(host.version), text(host.build), text(host.arch)].filter(
    (part): part is string => part !== null,
  );
  return parts.length > 0 ? parts.join(' · ') : null;
}

function requiresValue(requires: unknown): string | null {
  const direct = text(requires);
  if (direct !== null) return direct;
  const shape = record(requires);
  if (!shape) return null;
  const parts = [text(shape.label), text(shape.version), text(shape.source)].filter(
    (part): part is string => part !== null,
  );
  return parts.length > 0 ? parts.join(' · ') : null;
}

function frameworkRows(value: unknown): DependencyRow[] {
  return list(value).flatMap((entry, index) => {
    const shape = record(entry);
    if (!shape) return [];
    const name = text(shape.name) ?? `framework ${index + 1}`;
    const minimum = text(shape.minimum);
    const present = shape.present === true;
    const shim = shape.shim === true;
    const detail = [text(shape.library), minimum ? `minimum ${minimum}` : null, shim ? 'shim available' : null]
      .filter((part): part is string => part !== null)
      .join(' · ');
    const state: ChipState = present ? 'ready' : shim ? 'translatable' : 'missing-dependencies';
    return [{ key: `framework-${index}-${name}`, name, detail, state }];
  });
}

function libraryRows(value: unknown): DependencyRow[] {
  return list(value).flatMap((entry, index) => {
    const shape = record(entry);
    if (!shape) return [];
    const name = text(shape.path) ?? text(shape.name) ?? `library ${index + 1}`;
    const state = text(shape.state) ?? '';
    const detail = [
      text(shape.state),
      text(shape.shim) ? 'shim available' : null,
      list(shape.functions).length > 0 ? `${list(shape.functions).length} function(s)` : null,
    ]
      .filter((part): part is string => part !== null)
      .join(' · ');
    return [{ key: `library-${index}-${name}`, name, detail, state: LIBRARY_STATE[state] ?? 'idle' }];
  });
}

function advisoryText(value: unknown): string[] {
  return list(value).flatMap((entry) => {
    const direct = text(entry);
    if (direct !== null) return [direct];
    const shape = record(entry);
    if (!shape) return [];
    const parts = Object.values(shape)
      .map(text)
      .filter((part): part is string => part !== null);
    return parts.length > 0 ? [parts.join(' · ')] : [];
  });
}

export function normaliseCompat(value: unknown, raw: string): CompatReport | null {
  const report = record(value);
  if (!report) return null;

  const host = record(report.host);
  const gate = record(report.gate);
  const architecture = record(report.architecture);
  const profileRecord = record(report.profile);
  const profileClass = profileRecord ? text(profileRecord.class) : null;
  const profile = profileClass
    ? {
        class: profileClass,
        blockers: text(profileRecord?.blockers),
        strategy: text(profileRecord?.strategy),
        note: text(profileRecord?.note),
      }
    : null;
  const verdict = text(report.verdict) ?? '';

  const identity = keep([
    row('Name', report.name),
    row('Bundle ID', report.bundleId),
    row('Version', report.version),
    row('Kind', report.kind),
    row('Path', report.app),
    row('This machine', hostValue(host)),
    row('Requires', requiresValue(report.requires)),
    row('Architectures', report.architectures),
  ]);

  const gateRows = keep([
    gate ? row('Needs patch', gate.needsPatch === true ? 'yes' : 'no') : null,
    row('Required', gate?.required ?? gate?.requiredBuild),
    row('On this machine', gate?.host ?? gate?.hostBuild),
  ]);

  const reasons: string[] = [];
  const reason = architecture ? text(architecture.reason) : null;
  if (reason) reasons.push(reason);
  reasons.push(...advisoryText(report.advisory));

  return {
    identity: architecture
      ? [...identity, ...keep([row('Runs here', architecture.ok === true ? 'yes' : 'no')])]
      : identity,
    gate: gateRows,
    profile,
    frameworks: list(report.frameworks).map((entry) => text(entry)).filter((entry): entry is string => entry !== null),
    dependencyFrameworks: frameworkRows(report.dependencyFrameworks),
    dependencies: libraryRows(report.libraries),
    verdict: { raw: verdict, chip: VERDICT_CHIP[verdict] ?? 'idle' },
    reasons,
    plan: list(report.plan).map((step) => text(step) ?? JSON.stringify(step)),
    command: text(report.command),
    raw,
  };
}

/** Pulls the JSON object out of a run that may also have printed log lines. */
export function readCompat(text: string): { report: CompatReport | null; error: string | null } {
  const start = text.indexOf('{');
  const end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return { report: null, error: 'no JSON object in the output' };
  const slice = text.slice(start, end + 1);
  try {
    const report = normaliseCompat(JSON.parse(slice), slice);
    return { report, error: report ? null : 'this reply is not a compat report' };
  } catch (reason: unknown) {
    return { report: null, error: String(reason) };
  }
}

/** Extracts the `frameworks` array from a compat report (or any JSON), defaulting to []. */
export function parseFrameworks(value: unknown): string[] {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return [];
  const frameworks = (value as Record<string, unknown>).frameworks;
  if (!Array.isArray(frameworks)) return [];
  return frameworks.filter((entry): entry is string => typeof entry === 'string');
}
