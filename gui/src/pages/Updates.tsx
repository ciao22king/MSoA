import { useCallback, useEffect, useMemo, useState } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate } from 'react-router-dom';
import { Button } from '../components/Button';
import { Card } from '../components/Card';
import { Chip } from '../components/Chip';
import { EmptyState } from '../components/EmptyState';
import { Icon } from '../components/Icon';
import { LiveStatus } from '../components/LiveStatus';
import { LogPanel } from '../components/LogPanel';
import { Outcome } from '../components/Outcome';
import { Table } from '../components/Table';
import type { Column } from '../components/Table';
import { Toggle } from '../components/Toggle';
import { apps as listApps } from '../lib/api';
import type { TranslatedApp } from '../lib/api';
import { allText, fieldIn } from '../lib/cliOutput';
import { useRun } from '../lib/run';
import { useTopBarSlot } from '../lib/topbar';
import { updateState } from '../lib/updates';
import type { UpdateCheck } from '../lib/updates';
import styles from './Updates.module.css';

type Row = TranslatedApp & { check: UpdateCheck | null; code: number | null };

export function Updates() {
  const navigate = useNavigate();
  const slot = useTopBarSlot();
  const run = useRun();
  const [apps, setApps] = useState<TranslatedApp[] | null>(null);
  const [checks, setChecks] = useState<Record<string, { check: UpdateCheck; code: number }>>({});
  const [pending, setPending] = useState<string | null>(null);
  const [failure, setFailure] = useState<string | null>(null);
  const [drySys, setDrySys] = useState(false);

  const load = useCallback(() => {
    setFailure(null);
    listApps()
      .then((value) => setApps(value))
      .catch((reason: unknown) => {
        setApps(null);
        setFailure(String(reason));
      });
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  useEffect(() => {
    if (!pending || run.running || !run.result) return;
    const text = allText(run.lines);
    const check: UpdateCheck = {
      version: fieldIn(text, 'version'),
      feed: fieldIn(text, 'feed'),
      available: fieldIn(text, 'available'),
    };
    setChecks((current) => ({ ...current, [pending]: { check, code: run.result?.code ?? 1 } }));
    setPending(null);
  }, [pending, run.running, run.result, run.lines]);

  const rows: Row[] = useMemo(
    () =>
      (apps ?? []).map((app) => ({
        ...app,
        check: checks[app.path]?.check ?? null,
        code: checks[app.path]?.code ?? null,
      })),
    [apps, checks],
  );

  const columns: Array<Column<Row>> = [
    { key: 'name', header: 'App', render: (row) => <span className={styles.name}>{row.name}</span> },
    { key: 'installed', header: 'Installed', render: (row) => <span className={styles.mono}>{row.version || 'unknown'}</span> },
    {
      key: 'available',
      header: 'Available',
      render: (row) => <span className={styles.mono}>{row.check?.available ?? '—'}</span>,
    },
    {
      key: 'state',
      header: 'State',
      render: (row) => {
        const state = updateState(row.check, row.code);
        return <Chip state={state.chip}>{state.label}</Chip>;
      },
    },
    {
      key: 'actions',
      header: '',
      align: 'right',
      render: (row) => (
        <span className={styles.actions}>
          <Button
            size="small"
            variant="ghost"
            onClick={() => {
              setPending(row.path);
              void run.start(['update', row.path, '--check']);
            }}
            disabled={run.running}
          >
            Check
          </Button>
          <Button
            size="small"
            variant="secondary"
            onClick={() => {
              setPending(null);
              void run.start(['update', row.path]);
            }}
            disabled={run.running}
          >
            Update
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
              icon={<Icon name="updates" size={15} />}
              onClick={() => void run.start(['update-all', '--check'])}
              disabled={run.running}
            >
              Check all
            </Button>,
            slot,
          )
        : null}

      <Card
        title="Installed apps"
        actions={
          <Button size="small" variant="ghost" icon={<Icon name="refresh" size={15} />} onClick={load} disabled={run.running}>
            Refresh
          </Button>
        }
      >
        <Table<Row>
          label="Installed apps"
          columns={columns}
          rows={rows}
          rowKey={(row) => row.path}
          empty={
            <EmptyState compact icon="updates" title="No translated app recorded">
              Updates reads the apps in the CLI's own registry. Translate one first and it appears
              here with its installed version.
            </EmptyState>
          }
        />
        {failure ? <p className={styles.error}>{failure}</p> : null}
        <p className={styles.note}>
          <span className={styles.mono}>Check all</span> runs{' '}
          <span className={styles.mono}>update-all --check</span> and prints its summary in the log;
          the version a row can update to comes from that row's own check. An app whose{' '}
          <span className={styles.mono}>Info.plist</span> has no feed stays at “No update feed”.
        </p>
      </Card>

      <Card title="Framework table">
        <div className={styles.sysupdate}>
          <Button
            variant="secondary"
            icon={<Icon name="refresh" size={15} />}
            onClick={() => void run.start(drySys ? ['sysupdate', '--dry-run'] : ['sysupdate'])}
            disabled={run.running}
          >
            {drySys ? 'Dry run sysupdate' : 'Refresh table'}
          </Button>
          <div className={styles.switch}>
            <Toggle id="updates-dry" label="Dry run" checked={drySys} onChange={setDrySys} disabled={run.running} />
            <label htmlFor="updates-dry" className={styles.switchLabel}>
              Dry run
            </label>
          </div>
        </div>
        <p className={styles.note}>
          <span className={styles.mono}>sysupdate</span> refreshes the compatibility table the CLI
          keeps in its data folder, and on macOS adapts the framework packs afterwards.
        </p>
      </Card>

      <LogPanel
        title="Update log"
        lines={run.lines}
        running={run.running}
        empty="Every check and every install prints here."
      />

      <div className={styles.actions}>
        {run.running ? (
          <Button variant="secondary" icon={<Icon name="stop" size={15} />} onClick={() => void run.stop()}>
            Stop
          </Button>
        ) : null}
        {run.result && !run.running ? <Outcome code={run.result.code} lines={run.lines} /> : null}
        {run.result && !run.running ? (
          <LiveStatus>The update command finished with exit {run.result.code}.</LiveStatus>
        ) : null}
      </div>

      {apps === null && failure ? (
        <Button variant="secondary" onClick={() => navigate('/settings')}>
          Set path
        </Button>
      ) : null}
    </div>
  );
}
