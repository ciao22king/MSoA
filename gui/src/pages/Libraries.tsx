import { useEffect, useMemo, useState } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate } from 'react-router-dom';
import { Button } from '../components/Button';
import { Card } from '../components/Card';
import { Chip } from '../components/Chip';
import { EmptyState } from '../components/EmptyState';
import { Field } from '../components/Field';
import { Icon } from '../components/Icon';
import { Input } from '../components/Input';
import { LogPanel } from '../components/LogPanel';
import { Outcome } from '../components/Outcome';
import { Table } from '../components/Table';
import type { Column } from '../components/Table';
import { systemInfo } from '../lib/api';
import type { SystemInfo } from '../lib/api';
import { allText } from '../lib/cliOutput';
import { readRoots } from '../lib/libraries';
import type { LibraryRoot } from '../lib/libraries';
import { useRun } from '../lib/run';
import { useTopBarSlot } from '../lib/topbar';
import styles from './Libraries.module.css';

const COLUMNS: Array<Column<LibraryRoot>> = [
  { key: 'path', header: 'Folder', render: (row) => <span className={styles.mono}>{row.path}</span> },
  { key: 'count', header: 'Inside', render: (row) => <span className={styles.mono}>{row.count ?? '—'}</span> },
  { key: 'state', header: 'State', render: (row) => <Chip state={row.state} /> },
];

export function Libraries() {
  const navigate = useNavigate();
  const slot = useTopBarSlot();
  const run = useRun();
  const [info, setInfo] = useState<SystemInfo | null>(null);
  const [query, setQuery] = useState('');
  const [selected, setSelected] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    systemInfo()
      .then((value) => {
        if (!cancelled) setInfo(value);
      })
      .catch(() => {
        if (!cancelled) setInfo(null);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  const roots = useMemo(() => readRoots(allText(run.lines)), [run.lines]);
  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase();
    if (needle === '') return roots;
    return roots.filter((root) => root.path.toLowerCase().includes(needle));
  }, [roots, query]);
  const current = visible.find((root) => root.key === selected) ?? null;
  const command = info?.os === 'macOS' ? 'frameworks' : 'libraries';

  const check = () => void run.start([command]);

  if (info !== null && info.cliPath === null) {
    return (
      <EmptyState
        icon="libraries"
        title="No MSoA command found"
        action={
          <Button variant="secondary" onClick={() => navigate('/settings')}>
            Set path
          </Button>
        }
      >
        The folders MSoA reads for libraries come from{' '}
        <span className={styles.mono}>msoa {command}</span>. Point the window at the command in
        Settings and the listing appears.
      </EmptyState>
    );
  }

  return (
    <div className={styles.page}>
      {slot
        ? createPortal(
            <Button
              variant="primary"
              icon={<Icon name="refresh" size={15} />}
              onClick={check}
              disabled={run.running}
            >
              Check
            </Button>,
            slot,
          )
        : null}

      <div className={styles.split}>
        <div className={styles.main}>
          <Card title="Where MSoA looks">
            <Field label="Search" htmlFor="libraries-search">
              <Input
                id="libraries-search"
                value={query}
                onChange={(event) => setQuery(event.target.value)}
                placeholder="Filter by folder"
                size="small"
              />
            </Field>
            <div className={styles.table}>
              <Table<LibraryRoot>
                label="Library folders"
                columns={COLUMNS}
                rows={visible}
                rowKey={(row) => row.key}
                selectedKey={current?.key ?? null}
                onSelect={(row) => setSelected(row.key)}
                empty={
                  run.result === null ? (
                    <EmptyState compact icon="libraries" title="Nothing checked yet">
                      <span className={styles.mono}>Check</span> runs{' '}
                      <span className={styles.mono}>msoa {command}</span> and lists the folders it
                      actually prints.
                    </EmptyState>
                  ) : (
                    <EmptyState compact icon="libraries" title="No folder named">
                      The command finished without naming a folder. Its own words are in the log.
                    </EmptyState>
                  )
                }
              />
            </div>
          </Card>

          <LogPanel
            title="Check log"
            lines={run.lines}
            running={run.running}
            empty={<span className={styles.mono}>msoa {command}</span>}
          />
        </div>

        <aside className={styles.aside} aria-label="Selected folder">
          {current ? (
            <Card title="Folder" actions={<Chip state={current.state} />}>
              <dl className={styles.rows}>
                <div className={styles.row}>
                  <dt className={styles.key}>Path</dt>
                  <dd className={styles.value}>{current.path}</dd>
                </div>
                {current.count ? (
                  <div className={styles.row}>
                    <dt className={styles.key}>Inside</dt>
                    <dd className={styles.value}>{current.count}</dd>
                  </div>
                ) : null}
                <div className={styles.row}>
                  <dt className={styles.key}>Reported</dt>
                  <dd className={styles.value}>{current.detail}</dd>
                </div>
                <div className={styles.row}>
                  <dt className={styles.key}>Source</dt>
                  <dd className={styles.value}>msoa {command}</dd>
                </div>
              </dl>
            </Card>
          ) : (
            <Card title="Folder">
              <p className={styles.note}>Pick a folder in the table to see what the listing says about it.</p>
            </Card>
          )}
        </aside>
      </div>

      {run.result && !run.running ? <Outcome code={run.result.code} lines={run.lines} /> : null}
      {run.error ? <p className={styles.error}>{run.error}</p> : null}
    </div>
  );
}
