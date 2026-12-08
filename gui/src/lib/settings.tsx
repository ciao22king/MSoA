import { createContext, useContext, useEffect, useMemo, useRef, useState } from 'react';
import type { ReactNode } from 'react';
import { invoke, isTauri } from '@tauri-apps/api/core';

export type Language = 'en' | 'it' | 'ja';
export type Theme = 'light' | 'dark' | 'system';

export type Settings = {
  language: Language;
  theme: Theme;
  cliPath: string;
  dataDir: string;
  reduceMotion: boolean;
};

export const DEFAULT_SETTINGS: Settings = {
  language: 'en',
  theme: 'system',
  cliPath: '',
  dataDir: '',
  reduceMotion: false,
};

const LANGUAGES: Language[] = ['en', 'it', 'ja'];
const THEMES: Theme[] = ['light', 'dark', 'system'];
const BROWSER_KEY = 'msoa.settings';

/**
 * The window cannot read the config file, and `npm run dev` in a browser has no
 * Rust side at all, so the fallback keeps development honest: same shape, same
 * defaults, stored in localStorage.
 */
function normalise(value: unknown): Settings {
  const raw = (value ?? {}) as Partial<Settings>;
  return {
    language: LANGUAGES.includes(raw.language as Language) ? (raw.language as Language) : 'en',
    theme: THEMES.includes(raw.theme as Theme) ? (raw.theme as Theme) : 'system',
    cliPath: typeof raw.cliPath === 'string' ? raw.cliPath : '',
    dataDir: typeof raw.dataDir === 'string' ? raw.dataDir : '',
    reduceMotion: raw.reduceMotion === true,
  };
}

async function readSettings(): Promise<Settings> {
  if (!isTauri()) {
    const stored = window.localStorage.getItem(BROWSER_KEY);
    return stored ? normalise(JSON.parse(stored)) : { ...DEFAULT_SETTINGS };
  }
  return normalise(await invoke<Settings>('settings_load'));
}

async function writeSettings(settings: Settings): Promise<void> {
  if (!isTauri()) {
    window.localStorage.setItem(BROWSER_KEY, JSON.stringify(settings));
    return;
  }
  await invoke('settings_save', { settings });
}

export type SettingsContextValue = {
  settings: Settings;
  /** Persisted on the next tick: the UI never waits for the disk. */
  update: (patch: Partial<Settings>) => void;
  ready: boolean;
  error: string | null;
  /** light or dark, after the system preference has had its say. */
  resolvedTheme: 'light' | 'dark';
};

const SettingsContext = createContext<SettingsContextValue | null>(null);

function systemTheme(): 'light' | 'dark' {
  return window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
}

export function SettingsProvider({ children }: { children: ReactNode }) {
  const [settings, setSettings] = useState<Settings>(DEFAULT_SETTINGS);
  const [ready, setReady] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [systemIsDark, setSystemIsDark] = useState(() => systemTheme() === 'dark');
  const loaded = useRef(false);

  useEffect(() => {
    let cancelled = false;
    readSettings()
      .then((loadedSettings) => {
        if (cancelled) return;
        setSettings(loadedSettings);
        setReady(true);
        loaded.current = true;
      })
      .catch((reason: unknown) => {
        if (cancelled) return;
        setError(String(reason));
        setReady(true);
        loaded.current = true;
      });
    return () => {
      cancelled = true;
    };
  }, []);

  useEffect(() => {
    if (!loaded.current) return;
    const id = window.setTimeout(() => {
      writeSettings(settings).catch((reason: unknown) => setError(String(reason)));
    }, 150);
    return () => window.clearTimeout(id);
  }, [settings]);

  useEffect(() => {
    const root = document.documentElement;
    root.dataset.theme = settings.theme;
    root.dataset.reduceMotion = settings.reduceMotion ? 'true' : 'false';
    root.lang = settings.language;
    try {
      window.localStorage.setItem('msoa.theme', settings.theme);
      window.localStorage.setItem('msoa.lang', settings.language);
      window.localStorage.setItem('msoa.reduce-motion', settings.reduceMotion ? 'true' : 'false');
    } catch {
      /* a webview without storage still keeps the file as the source */
    }
  }, [settings.theme, settings.reduceMotion, settings.language]);

  useEffect(() => {
    const query = window.matchMedia('(prefers-color-scheme: dark)');
    const onChange = (event: MediaQueryListEvent) => setSystemIsDark(event.matches);
    query.addEventListener('change', onChange);
    return () => query.removeEventListener('change', onChange);
  }, []);

  const value = useMemo<SettingsContextValue>(
    () => ({
      settings,
      ready,
      error,
      update: (patch) => setSettings((current) => normalise({ ...current, ...patch })),
      resolvedTheme: settings.theme === 'system' ? (systemIsDark ? 'dark' : 'light') : settings.theme,
    }),
    [settings, ready, error, systemIsDark],
  );

  return <SettingsContext.Provider value={value}>{children}</SettingsContext.Provider>;
}

export function useSettings(): SettingsContextValue {
  const value = useContext(SettingsContext);
  if (!value) throw new Error('useSettings must be used inside SettingsProvider');
  return value;
}
