import { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { Card } from '../components/Card';
import { Chip } from '../components/Chip';
import { Button } from '../components/Button';
import { EmptyState } from '../components/EmptyState';
import { Icon } from '../components/Icon';
import { Table } from '../components/Table';
import type { Column } from '../components/Table';
import { reports, systemInfo } from '../lib/api';
import type { Report, SystemInfo } from '../lib/api';
import { resultChip, resultLabel } from '../lib/reports';
import styles from './Home.module.css';

const ACTIVITY_LIMIT = 5;

const ACTIVITY_COLUMNS: Array<Column<Report>> = [
  { key: 'when', header: 'Time', render: (row) => <span className={styles.mono}>{row.when || row.name}</span> },
  { key: 'app', header: 'App', render: (row) => <span className={styles.mono}>{row.input || '—'}</span> },
  {
    key: 'result',
    header: 'Result',
    render: (row) => <Chip state={resultChip(row.result)}>{resultLabel(row.result)}</Chip>,
  },
];

export function Home() {
  const navigate = useNavigate();
  const [info, setInfo] = useState<SystemInfo | null>(null);
  const [failure, setFailure] = useState<string | null>(null);
  const [activity, setActivity] = useState<Report[] | null>(null);

  useEffect(() => {
    let cancelled = false;
    systemInfo()
      .then((value) => {
        if (!cancelled) setInfo(value);
      })
      .catch((reason: unknown) => {
        if (!cancelled) setFailure(String(reason));
      });
    // The same reports History reads: nothing about this table is invented.
    reports()
      .then((value) => {
        if (!cancelled) setActivity(value.slice(0, ACTIVITY_LIMIT));
      })
      .catch(() => {
        if (!cancelled) setActivity([]);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  const cliMissing = info !== null && info.cliPath === null;
  const checking = info === null && failure === null;

  return (
    <div className={styles.page}>
      <section className={styles.hero} aria-label="Selected app">
        <div className={styles.heroTop}>
          <div>
            <p className={styles.appName}>No app selected</p>
            <p className={styles.appPath}>—</p>
          </div>
          <Chip state="idle">No app</Chip>
        </div>

        <div className={styles.metrics}>
          <Card title="Minimum OS" value="—" note="not selected" />
          <Card title="Gate" value="—" note="not selected" />
          <Card title="Dependencies" value="—" note="not selected" />
        </div>

        <div className={styles.actions}>
          <Button variant="primary" icon={<Icon name="translate" size={15} />} onClick={() => navigate('/translate')}>
            Translate
          </Button>
          <Button variant="secondary" icon={<Icon name="scan" size={15} />} onClick={() => navigate('/scan')}>
            Scan
          </Button>
          <Button variant="ghost" icon={<Icon name="run" size={15} />} onClick={() => navigate('/run')}>
            Run
          </Button>
        </div>
      </section>

      <Card title="Recent activity">
        <Table<Report>
          label="Recent activity"
          columns={ACTIVITY_COLUMNS}
          rows={activity ?? []}
          rowKey={(row) => row.path}
          onSelect={(row) => navigate(`/history?open=${encodeURIComponent(row.path)}`)}
          empty={
            activity === null ? (
              <EmptyState compact icon="history" title="Reading the reports">
                The folder the CLI writes into is being read.
              </EmptyState>
            ) : (
              <EmptyState compact icon="history" title="No runs yet">
                Scan, translate or run an app and the last reports appear here with their result.
              </EmptyState>
            )
          }
        />
      </Card>

      <Card title="System">
        <dl className={styles.rows}>
          <div className={styles.row}>
            <dt className={styles.key}>This system</dt>
            <dd className={styles.value}>
              {checking ? (
                <span className={styles.muted}>checking…</span>
              ) : info ? (
                <>
                  {info.os} <span className={styles.mono}>{info.osVersion}</span>
                </>
              ) : (
                <span className={styles.muted}>unknown</span>
              )}
            </dd>
          </div>

          <div className={styles.row}>
            <dt className={styles.key}>MSoA</dt>
            <dd className={styles.value}>
              {checking ? (
                <span className={styles.muted}>checking…</span>
              ) : cliMissing ? (
                <>
                  <Chip state="idle">Not found</Chip>
                  <Button size="small" variant="secondary" onClick={() => navigate('/settings')}>
                    Set path
                  </Button>
                </>
              ) : (
                <span className={styles.mono}>{info?.msoaVersion ?? 'version not reported'}</span>
              )}
            </dd>
          </div>

          <div className={styles.row}>
            <dt className={styles.key}>Command</dt>
            <dd className={styles.value}>
              {info?.cliPath ? (
                <span className={styles.mono} title={info.cliPath}>
                  {info.cliPath}
                </span>
              ) : (
                <span className={`${styles.mono} ${styles.muted}`}>—</span>
              )}
            </dd>
          </div>

          <div className={styles.row}>
            <dt className={styles.key}>Data dir</dt>
            <dd className={styles.value}>
              {info?.dataDir ? (
                <span className={styles.mono}>{info.dataDir}</span>
              ) : (
                <span className={`${styles.mono} ${styles.muted}`}>—</span>
              )}
            </dd>
          </div>

          <div className={styles.row}>
            <dt className={styles.key}>Model</dt>
            <dd className={styles.value}>
              {checking ? (
                <span className={styles.muted}>checking…</span>
              ) : info?.modelPresent ? (
                <Chip state="ready">Present</Chip>
              ) : (
                <Chip state="idle">Not present</Chip>
              )}
            </dd>
          </div>

          {failure ? (
            <div className={styles.row}>
              <dt className={styles.key}>Bridge</dt>
              <dd className={`${styles.value} ${styles.error}`}>{failure}</dd>
            </div>
          ) : null}
        </dl>
      </Card>
    </div>
  );
}
