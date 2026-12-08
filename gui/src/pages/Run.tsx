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
import { apps as listApps, systemInfo } from '../lib/api';
import type { SystemInfo, TranslatedApp } from '../lib/api';
import { useRun } from '../lib/run';
import { useTopBarSlot } from '../lib/topbar';
import styles from './Run.module.css';

const COLUMNS: Array<Column<TranslatedApp>> = [
  {
    key: 'name',
    header: 'App',
    render: (row) => (
      <span className={styles.name}>
        {row.name}
        {row.version ? <span className={styles.version}>{row.version}</span> : null}
      </span>
    ),
  },
  { key: 'bundleId', header: 'Bundle ID', render: (row) => <span className={styles.mono}>{row.bundleId || '—'}</span> },
  { key: 'recordedAt', header: 'Recorded', render: (row) => <span className={styles.muted}>{row.recordedAt || '—'}</span> },
  { key: 'path', header: 'Path', render: (row) => <span className={styles.mono}>{row.path}</span> },
];

function exitChip(code: number) {
  if (code === 124) return <Chip state="idle">Stopped</Chip>;
  if (code === 0) return <Chip state="ready">Exit 0</Chip>;
  return <Chip state="blocked">Exit {code}</Chip>;
}

export function Run() {
  const navigate = useNavigate();
  const slot = useTopBarSlot();
  const run = useRun();
  const [info, setInfo] = useState<SystemInfo | null>(null);
  const [apps, setApps] = useState<TranslatedApp[] | null>(null);
  const [selected, setSelected] = useState<TranslatedApp | null>(null);
  const [failure, setFailure] = useState<string | null>(null);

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

  const load = useCallback(() => {
    setFailure(null);
    listApps()
      .then((value) => {
        setApps(value);
        setSelected((current) => (current && value.some((app) => app.path === current.path) ? current : null));
      })
      .catch((reason: unknown) => {
        setApps(null);
        setFailure(String(reason));
      });
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  const finished = run.result !== null && !run.running;
  const target = useMemo(() => selected, [selected]);

  const start = () => {
    if (!target) return;
    void run.start([], { app: target.path });
  };

  if (info !== null && info.cliPath === null) {
    return (
      <EmptyState
        icon="run"
        title="No MSoA command found"
        action={
          <Button variant="secondary" onClick={() => navigate('/settings')}>
            Set path
          </Button>
        }
      >
        Run reads the list of translated apps from the CLI's own data folder. Point the window at
        the command in Settings and the list appears.
      </EmptyState>
    );
  }

  return (
    <div className={styles.page}>
      {slot
        ? createPortal(
            <Button
              variant="primary"
              icon={<Icon name="run" size={15} />}
              onClick={start}
              disabled={!target || run.running}
            >
              Run
            </Button>,
            slot,
          )
        : null}

      <Card
        title="Translated apps"
        actions={
          <Button size="small" variant="ghost" icon={<Icon name="refresh" size={15} />} onClick={load} disabled={run.running}>
            Refresh
          </Button>
        }
      >
        <Table<TranslatedApp>
          label="Translated apps"
          columns={COLUMNS}
          rows={apps ?? []}
          rowKey={(row) => row.path}
          selectedKey={target?.path ?? null}
          onSelect={(row) => setSelected(row)}
          empty={
            <EmptyState
              compact
              icon="run"
              title="No translated apps yet"
              action={
                <Button variant="secondary" size="small" onClick={() => navigate('/translate')}>
                  Translate one
                </Button>
              }
            >
              The list is the registry the CLI writes to its own data folder; nothing here is
              guessed.
            </EmptyState>
          }
        />
        {failure ? <p className={styles.error}>{failure}</p> : null}
      </Card>

      {target ? (
        <Card title={target.name}>
          <dl className={styles.rows}>
            <div className={styles.row}>
              <dt className={styles.key}>Path</dt>
              <dd className={styles.value}>{target.path}</dd>
            </div>
            {target.bundleId ? (
              <div className={styles.row}>
                <dt className={styles.key}>Bundle ID</dt>
                <dd className={styles.value}>{target.bundleId}</dd>
              </div>
            ) : null}
            {target.version ? (
              <div className={styles.row}>
                <dt className={styles.key}>Version</dt>
                <dd className={styles.value}>{target.version}</dd>
              </div>
            ) : null}
            {target.recordedAt ? (
              <div className={styles.row}>
                <dt className={styles.key}>Recorded</dt>
                <dd className={styles.value}>{target.recordedAt}</dd>
              </div>
            ) : null}
          </dl>
        </Card>
      ) : null}

      <LogPanel
        title="Output"
        lines={run.lines}
        running={run.running}
        empty="What the app prints on stdout and stderr lands here, errors in brick."
      />

      <div className={styles.actions}>
        {run.running ? (
          <Button variant="secondary" icon={<Icon name="stop" size={15} />} onClick={() => void run.stop()}>
            Stop
          </Button>
        ) : (
          <Button variant="ghost" onClick={run.clear} disabled={run.lines.length === 0}>
            Clear log
          </Button>
        )}
        {run.error ? <span className={styles.error}>{run.error}</span> : null}
      </div>

      {finished && run.result ? <Outcome code={run.result.code} lines={run.lines} /> : null}

      {finished && run.result ? (
        <LiveStatus>
          Run finished with exit {run.result.code} in {(run.result.ms / 1000).toFixed(2)} seconds.
        </LiveStatus>
      ) : null}

      {finished ? (
        <Card title="Finished" actions={exitChip(run.result?.code ?? 0)}>
          <dl className={styles.rows}>
            <div className={styles.row}>
              <dt className={styles.key}>Exit code</dt>
              <dd className={styles.value}>{run.result?.code}</dd>
            </div>
            <div className={styles.row}>
              <dt className={styles.key}>Duration</dt>
              <dd className={styles.value}>{((run.result?.ms ?? 0) / 1000).toFixed(2)} s</dd>
            </div>
          </dl>
          {run.result?.code === 124 ? (
            <p className={styles.note}>Stop ends the app with code 124, the bridge's own signal.</p>
          ) : null}
        </Card>
      ) : null}
    </div>
  );
}
