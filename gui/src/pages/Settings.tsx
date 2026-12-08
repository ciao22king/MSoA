import { useCallback, useEffect, useState } from 'react';
import { openPath } from '@tauri-apps/plugin-opener';
import { Card } from '../components/Card';
import { Button } from '../components/Button';
import { Field } from '../components/Field';
import { Icon } from '../components/Icon';
import { Input } from '../components/Input';
import { SectionTitle } from '../components/SectionTitle';
import { Select } from '../components/Select';
import { Toggle } from '../components/Toggle';
import { configFolder, probeCli, systemInfo, whichCli } from '../lib/api';
import type { CliProbe, SystemInfo } from '../lib/api';
import { useSettings } from '../lib/settings';
import styles from './Settings.module.css';

const LANGUAGE_OPTIONS = [
  { value: 'en', label: 'English' },
  { value: 'it', label: 'Italiano' },
  { value: 'ja', label: '日本語' },
];

const THEME_OPTIONS = [
  { value: 'system', label: 'System' },
  { value: 'light', label: 'Warm light' },
  { value: 'dark', label: 'Warm dark' },
];

export function Settings() {
  const { settings, update, error, ready } = useSettings();
  const [info, setInfo] = useState<SystemInfo | null>(null);
  const [detected, setDetected] = useState<string | null>(null);
  const [detecting, setDetecting] = useState(false);
  const [probe, setProbe] = useState<CliProbe | null>(null);
  const [testing, setTesting] = useState(false);
  const [folderError, setFolderError] = useState<string | null>(null);

  const refresh = useCallback(() => {
    systemInfo()
      .then((value) => setInfo(value))
      .catch(() => setInfo(null));
  }, []);

  useEffect(() => {
    refresh();
  }, [refresh]);

  const detect = async () => {
    setDetecting(true);
    try {
      const found = await whichCli('');
      setDetected(found);
      update({ cliPath: found ?? '' });
    } catch {
      setDetected(null);
    } finally {
      setDetecting(false);
    }
  };

  const test = async () => {
    setTesting(true);
    setProbe(null);
    try {
      setProbe(await probeCli(settings.cliPath));
    } catch (reason: unknown) {
      setProbe({ path: null, version: null, dataDir: null, error: String(reason) });
    } finally {
      setTesting(false);
    }
  };

  const openFolder = async () => {
    setFolderError(null);
    try {
      await openPath(await configFolder());
    } catch (reason: unknown) {
      setFolderError(String(reason));
    }
  };

  const dataDirHint = info?.dataDir
    ? `Empty uses the CLI's own directory, ${info.dataDir}.`
    : "Empty uses the CLI's own directory.";

  return (
    <div className={styles.page}>
      <SectionTitle>Preferences</SectionTitle>

      <Card title="General">
        <div className={styles.fields}>
          <Field label="Language" htmlFor="settings-language" hint="Passed to the CLI as MSOA_LANG on every run.">
            <Select
              id="settings-language"
              value={settings.language}
              options={LANGUAGE_OPTIONS}
              onChange={(value) => update({ language: value as typeof settings.language })}
            />
          </Field>

          <Field label="Theme" htmlFor="settings-theme">
            <Select
              id="settings-theme"
              value={settings.theme}
              options={THEME_OPTIONS}
              onChange={(value) => update({ theme: value as typeof settings.theme })}
            />
          </Field>

          <Field
            label="MSoA CLI path"
            htmlFor="settings-cli-path"
            hint={
              detected
                ? `Found ${detected}.`
                : info?.cliPath
                  ? `Currently running ${info.cliPath}.`
                  : 'Empty means PATH, then the usual install locations, then this checkout.'
            }
          >
            <div>
              <div className={styles.row}>
                <Input
                  id="settings-cli-path"
                  mono
                  value={settings.cliPath}
                  placeholder={info?.cliPath ?? '/usr/local/bin/msoa'}
                  onChange={(event) => update({ cliPath: event.target.value })}
                />
                <Button variant="secondary" size="small" icon={<Icon name="refresh" size={15} />} onClick={detect} disabled={detecting}>
                  {detecting ? 'Looking' : 'Detect'}
                </Button>
                <Button variant="ghost" size="small" onClick={test} disabled={testing}>
                  {testing ? 'Testing' : 'Test'}
                </Button>
              </div>
              {probe ? (
                probe.error ? (
                  <p className={styles.error} role="status">
                    {probe.error}
                  </p>
                ) : (
                  <p className={styles.note} role="status">
                    {probe.path} answered {probe.version ?? 'without a version'}
                    {probe.dataDir ? ` · data dir ${probe.dataDir}` : ' · no data folder beside it'}
                  </p>
                )
              ) : null}
            </div>
          </Field>

          <Field label="Data dir" htmlFor="settings-data-dir" hint={dataDirHint}>
            <Input
              id="settings-data-dir"
              mono
              value={settings.dataDir}
              placeholder={info?.dataDir ?? ''}
              onChange={(event) => update({ dataDir: event.target.value })}
            />
          </Field>

          <Field label="Reduce motion" htmlFor="settings-reduce-motion" hint="Turns off every transition and the log bar sweep.">
            <Toggle
              id="settings-reduce-motion"
              label="Reduce motion"
              checked={settings.reduceMotion}
              onChange={(checked) => update({ reduceMotion: checked })}
            />
          </Field>
        </div>
      </Card>

      <div className={styles.footer}>
        <Button variant="ghost" size="small" icon={<Icon name="folder" size={15} />} onClick={() => void openFolder()}>
          Open config folder
        </Button>
        <span>
          {ready ? 'Changes are saved as you go, in settings.json in the app config folder.' : 'Loading settings…'}
        </span>
        {error ? <p className={styles.error}>{error}</p> : null}
        {folderError ? <p className={styles.error}>{folderError}</p> : null}
      </div>
    </div>
  );
}
