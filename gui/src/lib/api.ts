import { invoke } from '@tauri-apps/api/core';
import { listen } from '@tauri-apps/api/event';
import type { UnlistenFn } from '@tauri-apps/api/event';

/** What the System card shows; every field comes from the machine or the CLI. */
export type SystemInfo = {
  os: string;
  osVersion: string;
  cliPath: string | null;
  msoaVersion: string | null;
  dataDir: string | null;
  modelPresent: boolean;
};

export type RunStream = 'stdout' | 'stderr';

export type OutputEvent = {
  runId: string;
  stream: RunStream;
  line: string;
};

export type DoneEvent = {
  runId: string;
  /** 124 when the run was stopped from the window. */
  code: number;
  ms: number;
};

/**
 * The `msoa` the window would run. No argument reads the path from Settings;
 * an empty string ignores it and looks again, which is what Detect does.
 */
export function whichCli(path?: string): Promise<string | null> {
  return invoke<string | null>('msoa_which', { path: path ?? null });
}

/** What the Test button asks: does this path run, and what does it report. */
export type CliProbe = {
  path: string | null;
  version: string | null;
  dataDir: string | null;
  error: string | null;
};

/** Probes the typed path without saving it; an empty path means Detect. */
export function probeCli(path?: string): Promise<CliProbe> {
  return invoke<CliProbe>('msoa_probe', { path: path ?? null });
}

/** The folder settings.json lives in, for the Open config folder button. */
export function configFolder(): Promise<string> {
  return invoke<string>('settings_folder');
}

export function systemInfo(): Promise<SystemInfo> {
  return invoke<SystemInfo>('system_info');
}

/** An app the CLI recorded as translated, read from its own `apps.tsv`. */
export type TranslatedApp = {
  name: string;
  path: string;
  version: string;
  bundleId: string;
  recordedAt: string;
};

/** Runs the CLI's registry, or launches an app through the same pipes. */
export type RunTarget = {
  /** An app bundle to launch instead of the CLI. */
  app?: string;
  cwd?: string;
};

export function apps(): Promise<TranslatedApp[]> {
  return invoke<TranslatedApp[]>('msoa_apps');
}

/**
 * Starts `msoa <argv>` and streams it as `msoa://output` then `msoa://done`.
 * With a target, the same pipes carry the app the Run screen launches.
 */
export function startRun(argv: string[], runId: string, target?: RunTarget): Promise<void> {
  return invoke('msoa_run', {
    argv,
    runId,
    program: target?.app ?? null,
    cwd: target?.cwd ?? null,
  });
}

export function stopRun(runId: string): Promise<void> {
  return invoke('msoa_stop', { runId });
}

export function onRunOutput(handler: (event: OutputEvent) => void): Promise<UnlistenFn> {
  return listen<OutputEvent>('msoa://output', (event) => handler(event.payload));
}

export function onRunDone(handler: (event: DoneEvent) => void): Promise<UnlistenFn> {
  return listen<DoneEvent>('msoa://done', (event) => handler(event.payload));
}

/** The plugin file the CLI runs: `~/.msoa/plugins.tsv`, or its override. */
export type PluginFile = {
  path: string;
  text: string;
};

/** One report the CLI wrote under its own `reports` folder. */
export type Report = {
  path: string;
  name: string;
  when: string;
  input: string;
  host: string;
  version: string;
  result: string;
};

export function pluginsLoad(): Promise<PluginFile> {
  return invoke<PluginFile>('plugins_load');
}

export function pluginsSave(text: string): Promise<PluginFile> {
  return invoke<PluginFile>('plugins_save', { text });
}

export function reports(): Promise<Report[]> {
  return invoke<Report[]>('msoa_reports');
}

export function reportText(path: string): Promise<string> {
  return invoke<string>('msoa_report_text', { path });
}
