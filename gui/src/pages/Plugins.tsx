import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { openModal } from '../lib/modal';
import { useNavigate } from 'react-router-dom';
import { Button } from '../components/Button';
import { Card } from '../components/Card';
import { EmptyState } from '../components/EmptyState';
import { Field } from '../components/Field';
import { Icon } from '../components/Icon';
import { Input } from '../components/Input';
import { LogPanel } from '../components/LogPanel';
import { Outcome } from '../components/Outcome';
import { Select } from '../components/Select';
import { Table } from '../components/Table';
import type { Column } from '../components/Table';
import { pluginsLoad, pluginsSave } from '../lib/api';
import type { PluginFile } from '../lib/api';
import {
  STAGES,
  appendLine,
  joinPlugins,
  parsePlugins,
  pluginLine,
  removeLine,
  replaceLine,
  stepLabel,
} from '../lib/plugins';
import type { PluginRow } from '../lib/plugins';
import { useRun } from '../lib/run';
import { useTopBarSlot } from '../lib/topbar';
import styles from './Plugins.module.css';

type Draft = { name: string; stage: string; command: string };
type Sheet = { mode: 'add' | 'edit'; line: number };

const EMPTY: Draft = { name: '', stage: STAGES[0], command: '' };

export function Plugins() {
  const navigate = useNavigate();
  const slot = useTopBarSlot();
  const run = useRun();
  const [file, setFile] = useState<PluginFile | null>(null);
  const [lines, setLines] = useState<string[]>([]);
  const [dirty, setDirty] = useState(false);
  const [saving, setSaving] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const [sheet, setSheet] = useState<Sheet | null>(null);
  const [draft, setDraft] = useState<Draft>(EMPTY);
  const opener = useRef<HTMLElement | null>(null);
  const sheetRef = useRef<HTMLDivElement | null>(null);

  const load = useCallback(() => {
    pluginsLoad()
      .then((value) => {
        setFile(value);
        setLines(value.text.split('\n'));
        setDirty(false);
      })
      .catch((reason: unknown) => setFailure(String(reason)));
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  useEffect(() => {
    if (!sheet) {
      opener.current?.focus();
      opener.current = null;
      return;
    }
    const node = sheetRef.current;
    node?.querySelector<HTMLElement>('input, select, button')?.focus();

    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setSheet(null);
        return;
      }
      if (event.key !== 'Tab' || !node) return;
      const focusable = Array.from(
        node.querySelectorAll<HTMLElement>(
          'a[href], button:not([disabled]), input, select, textarea, [tabindex]:not([tabindex="-1"])',
        ),
      ).filter((element) => element.offsetParent !== null);
      if (focusable.length === 0) return;
      const first = focusable[0];
      const last = focusable[focusable.length - 1];
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first.focus();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [sheet]);

  // While the sheet is open the shell makes everything behind it inert, and
  // keeps Escape for the sheet instead of handing it to a running command.
  useEffect(() => {
    if (!sheet) return;
    return openModal();
  }, [sheet]);

  const parsed = useMemo(() => parsePlugins(lines.join('\n')), [lines]);

  const openAdd = () => {
    opener.current = document.activeElement as HTMLElement | null;
    setDraft(EMPTY);
    setSheet({ mode: 'add', line: -1 });
  };

  const openEdit = (row: PluginRow) => {
    opener.current = document.activeElement as HTMLElement | null;
    setDraft({ name: row.name, stage: row.stage, command: row.command });
    setSheet({ mode: 'edit', line: row.line });
  };

  const commit = () => {
    if (!sheet) return;
    const line = pluginLine(draft);
    setLines((current) => (sheet.mode === 'add' ? appendLine(current, line) : replaceLine(current, sheet.line, line)));
    setDirty(true);
    setSheet(null);
  };

  const remove = (row: PluginRow) => {
    setLines((current) => removeLine(current, row.line));
    setDirty(true);
  };

  const save = async () => {
    setSaving(true);
    setFailure(null);
    try {
      const value = await pluginsSave(joinPlugins(lines));
      setFile(value);
      setLines(value.text.split('\n'));
      setDirty(false);
    } catch (reason: unknown) {
      setFailure(String(reason));
    } finally {
      setSaving(false);
    }
  };

  const columns: Array<Column<PluginRow>> = [
    { key: 'name', header: 'Name', render: (row) => row.name },
    { key: 'stage', header: 'Stage', render: (row) => <span className={styles.mono}>{row.stage}</span> },
    { key: 'command', header: 'Command', render: (row) => <span className={styles.mono}>{row.command}</span> },
    { key: 'step', header: 'Step', render: (row) => <span className={styles.muted}>{stepLabel(parsed.rows, row)}</span> },
    {
      key: 'actions',
      header: '',
      align: 'right',
      render: (row) => (
        <span className={styles.actions}>
          <Button size="small" variant="ghost" onClick={() => openEdit(row)}>
            Edit
          </Button>
          <Button size="small" variant="destructive" confirmLabel="Remove" onClick={() => remove(row)}>
            Remove
          </Button>
        </span>
      ),
    },
  ];

  return (
    <div className={styles.page}>
      {slot
        ? createPortal(
            <Button
              variant="primary"
              icon={<Icon name="check" size={15} />}
              onClick={() => void run.start(['plugins', 'check'])}
              disabled={run.running || dirty}
            >
              Check
            </Button>,
            slot,
          )
        : null}

      <Card
        title="Plugins"
        actions={
          <span className={styles.actions}>
            <Button size="small" variant="secondary" icon={<Icon name="plus" size={15} />} onClick={openAdd}>
              Add plugin
            </Button>
            <Button size="small" variant="secondary" onClick={save} disabled={!dirty || saving}>
              {saving ? 'Saving…' : dirty ? 'Save file' : 'Saved'}
            </Button>
          </span>
        }
      >
        <Table<PluginRow>
          label="Plugins"
          columns={columns}
          rows={parsed.rows}
          rowKey={(row) => `${row.line}-${row.name}`}
          empty={
            <EmptyState
              compact
              icon="plugins"
              title="No plugin registered"
              action={
                <Button size="small" variant="secondary" onClick={openAdd}>
                  Add plugin
                </Button>
              }
            >
              The file the CLI reads is empty or missing. One line per step:{' '}
              <span className={styles.mono}>name, stage, command</span>.
            </EmptyState>
          }
        />

        {parsed.problems.length > 0 ? (
          <ul className={styles.problems}>
            {parsed.problems.map((problem) => (
              <li key={problem}>{problem}</li>
            ))}
          </ul>
        ) : null}

        <p className={styles.path}>
          <span className={styles.muted}>File</span> {file?.path ?? 'not read yet'}
        </p>
        {dirty ? <p className={styles.note}>Unsaved changes. Check waits until the file is written.</p> : null}
        {failure ? <p className={styles.error}>{failure}</p> : null}
      </Card>

      <LogPanel
        title="Check log"
        lines={run.lines}
        running={run.running}
        empty={<span className={styles.mono}>msoa plugins check</span>}
      />

      {run.result && !run.running ? <Outcome code={run.result.code} lines={run.lines} /> : null}

      <p className={styles.note}>
        Which step a plugin produced is its stage and its place in the file: the only stage the CLI
        runs today is <span className={styles.mono}>post-translate</span>. A per-run attribution is
        not recorded anywhere; the translation log simply names each plugin as it runs.
      </p>

      {file && file.path === '' ? (
        <Button variant="secondary" onClick={() => navigate('/settings')}>
          Set path
        </Button>
      ) : null}

      {sheet
        ? createPortal(
            <div
              className={styles.overlay}
              role="presentation"
              onClick={(event) => {
                if (event.target === event.currentTarget) setSheet(null);
              }}
            >
              <div
                className={styles.sheet}
                ref={sheetRef}
                role="dialog"
                aria-modal="true"
                aria-label={sheet.mode === 'add' ? 'Add a plugin' : 'Edit plugin'}
              >
                <header className={styles.sheetHeader}>
                  <h2 className={styles.sheetTitle}>
                    {sheet.mode === 'add' ? 'Add a plugin' : 'Edit plugin'}
                  </h2>
                  <Button
                    size="small"
                    variant="ghost"
                    icon={<Icon name="close" size={15} />}
                    aria-label="Close"
                    onClick={() => setSheet(null)}
                  />
                </header>

                <div className={styles.sheetBody}>
                  <Field label="Name" htmlFor="plugin-name" hint="Unique in the file; the CLI reports this name.">
                    <Input
                      id="plugin-name"
                      value={draft.name}
                      autoFocus
                      onChange={(event) => setDraft({ ...draft, name: event.target.value })}
                      placeholder="strip-docs"
                    />
                  </Field>
                  <Field label="Stage" htmlFor="plugin-stage" hint="post-translate runs on the copy before it is signed.">
                    <Select
                      id="plugin-stage"
                      value={draft.stage}
                      options={STAGES.map((stage) => ({ value: stage, label: stage }))}
                      onChange={(value) => setDraft({ ...draft, stage: value })}
                    />
                  </Field>
                  <Field
                    label="Command"
                    htmlFor="plugin-command"
                    hint="Runs through the shell, with the bundle in MSOA_PLUGIN_APP."
                  >
                    <Input
                      id="plugin-command"
                      mono
                      value={draft.command}
                      onChange={(event) => setDraft({ ...draft, command: event.target.value })}
                      placeholder='find "$MSOA_PLUGIN_APP" -name "*.lproj" -maxdepth 3'
                    />
                  </Field>
                </div>

                <footer className={styles.sheetFooter}>
                  <Button variant="ghost" onClick={() => setSheet(null)}>
                    Cancel
                  </Button>
                  <Button
                    variant="primary"
                    onClick={commit}
                    disabled={draft.name.trim() === '' || draft.command.trim() === ''}
                  >
                    {sheet.mode === 'add' ? 'Add' : 'Save'}
                  </Button>
                </footer>
              </div>
            </div>,
            document.body,
          )
        : null}
    </div>
  );
}
