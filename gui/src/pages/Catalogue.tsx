import { useEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate } from 'react-router-dom';
import { Button } from '../components/Button';
import { Card } from '../components/Card';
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
import { stdoutText } from '../lib/cliOutput';
import { readCatalogue } from '../lib/catalogue';
import type { CatalogueApp } from '../lib/catalogue';
import { useRun } from '../lib/run';
import { useTopBarSlot } from '../lib/topbar';
import styles from './Catalogue.module.css';

const COLUMNS: Array<Column<CatalogueApp>> = [
  { key: 'name', header: 'Name', render: (row) => row.name },
  { key: 'bundleId', header: 'Bundle ID', render: (row) => <span className={styles.mono}>{row.bundleId}</span> },
  { key: 'class', header: 'Class', render: (row) => row.class },
  { key: 'blockers', header: 'Blockers', render: (row) => (row.blockers.length ? row.blockers.join(', ') : '—') },
  { key: 'strategy', header: 'Strategy', render: (row) => row.strategy },
];

export function Catalogue() {
  const navigate = useNavigate();
  const slot = useTopBarSlot();
  const run = useRun();
  const [info, setInfo] = useState<SystemInfo | null>(null);
  const [query, setQuery] = useState('');
  const [selected, setSelected] = useState<string | null>(null);
  const [klass, setKlass] = useState<string>('');
  const started = useRef(false);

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

  useEffect(() => {
    if (started.current) return;
    started.current = true;
    void run.start(['apps', '--json']);
  }, [run]);

  const apps = useMemo(() => readCatalogue(stdoutText(run.lines)), [run.lines]);
  const classes = useMemo(() => {
    const counts = new Map<string, number>();
    for (const app of apps) {
      counts.set(app.class, (counts.get(app.class) ?? 0) + 1);
    }
    return [...counts.entries()]
      .map(([value, count]) => ({ value, count }))
      .sort((a, b) => b.count - a.count || a.value.localeCompare(b.value));
  }, [apps]);
  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase();
    let out = apps;
    if (klass !== '') out = out.filter((app) => app.class === klass);
    if (needle === '') return out;
    return out.filter((app) =>
      app.name.toLowerCase().includes(needle) ||
      app.bundleId.toLowerCase().includes(needle) ||
      app.class.toLowerCase().includes(needle) ||
      app.blockers.some((b) => b.toLowerCase().includes(needle)),
    );
  }, [apps, klass, query]);
  const current = visible.find((app) => app.bundleId === selected) ?? null;

  const refresh = () => void run.start(['apps', '--json']);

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
        The catalogue comes from <span className={styles.mono}>msoa apps --json</span>. Point the window at the
        command in Settings and the listing appears.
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
              onClick={refresh}
              disabled={run.running}
            >
              Refresh
            </Button>,
            slot,
          )
        : null}

      <div className={styles.split}>
        <div className={styles.main}>
          <Card title="Catalogue">
            <p className={styles.mono}>
              {klass !== '' || query.trim() !== ''
                ? `${visible.length} of ${apps.length} apps`
                : `${apps.length} apps`}
            </p>
            <div className={styles.pillRow}>
              <button
                type="button"
                className={klass === '' ? styles.pillActive : styles.pill}
                onClick={() => setKlass('')}
              >
                All {apps.length}
              </button>
              {classes.map((c) => (
                <button
                  key={c.value}
                  type="button"
                  className={klass === c.value ? styles.pillActive : styles.pill}
                  onClick={() => setKlass(klass === c.value ? '' : c.value)}
                >
                  {c.value} {c.count}
                </button>
              ))}
            </div>
            <Field label="Search" htmlFor="catalogue-search">
              <Input
                id="catalogue-search"
                value={query}
                onChange={(event) => setQuery(event.target.value)}
                placeholder="Filter by name, bundle id, class or blocker"
                size="small"
              />
            </Field>
            <div className={styles.table}>
              <Table<CatalogueApp>
                label="Catalogue apps"
                columns={COLUMNS}
                rows={visible}
                rowKey={(row) => row.bundleId}
                selectedKey={current?.bundleId ?? null}
                onSelect={(row) => setSelected(row.bundleId)}
                empty={
                  run.result === null ? (
                    <EmptyState compact icon="libraries" title="Nothing loaded yet">
                      <span className={styles.mono}>Refresh</span> runs{' '}
                      <span className={styles.mono}>msoa apps --json</span>.
                    </EmptyState>
                  ) : (
                    <EmptyState compact icon="libraries" title="No app in the catalogue">
                      The command finished without listing an app.
                    </EmptyState>
                  )
                }
              />
            </div>
          </Card>

          <LogPanel
            title="Catalogue log"
            lines={run.lines}
            running={run.running}
            empty={<span className={styles.mono}>msoa apps --json</span>}
          />
        </div>

        <aside className={styles.aside} aria-label="Selected app">
          {current ? (
            <Card title="App">
              <dl className={styles.rows}>
                <div className={styles.row}>
                  <dt className={styles.key}>Name</dt>
                  <dd className={styles.value}>{current.name}</dd>
                </div>
                <div className={styles.row}>
                  <dt className={styles.key}>Bundle ID</dt>
                  <dd className={styles.value}>{current.bundleId}</dd>
                </div>
                <div className={styles.row}>
                  <dt className={styles.key}>Class</dt>
                  <dd className={styles.value}>{current.class}</dd>
                </div>
                <div className={styles.row}>
                  <dt className={styles.key}>Blockers</dt>
                  <dd className={styles.value}>
                    {current.blockers.length
                      ? current.blockers.map((b) => <div key={b}>{b}</div>)
                      : '—'}
                  </dd>
                </div>
                <div className={styles.row}>
                  <dt className={styles.key}>Strategy</dt>
                  <dd className={styles.value}>{current.strategy}</dd>
                </div>
                {current.note ? (
                  <div className={styles.row}>
                    <dt className={styles.key}>Note</dt>
                    <dd className={styles.value}>{current.note}</dd>
                  </div>
                ) : null}
              </dl>
            </Card>
          ) : (
            <Card title="App">
              <p className={styles.note}>Pick an app in the table to see its details.</p>
            </Card>
          )}
        </aside>
      </div>

      {run.result && !run.running ? <Outcome code={run.result.code} lines={run.lines} /> : null}
      {run.error ? <p className={styles.error}>{run.error}</p> : null}
    </div>
  );
}
