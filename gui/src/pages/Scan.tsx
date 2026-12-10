import { useEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate } from 'react-router-dom';
import { open } from '@tauri-apps/plugin-dialog';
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
import { Toolbar } from '../components/Toolbar';
import { systemInfo } from '../lib/api';
import type { SystemInfo } from '../lib/api';
import { stdoutText } from '../lib/cliOutput';
import { readCompat } from '../lib/compat';
import type { DependencyRow } from '../lib/compat';
import { useRun } from '../lib/run';
import { useTopBarSlot } from '../lib/topbar';
import styles from './Scan.module.css';

const DEPENDENCY_COLUMNS: Array<Column<DependencyRow>> = [
  { key: 'name', header: 'Library', render: (row) => <span className={styles.mono}>{row.name}</span> },
  { key: 'state', header: 'State', render: (row) => <Chip state={row.state} /> },
  {
    key: 'detail',
    header: 'Detail',
    render: (row) => <span className={styles.muted}>{row.detail || '—'}</span>,
  },
];

const FRAMEWORK_LABELS: Record<string, string> = {
  'cef-bundle': 'Chromium Embedded',
  'qt-framework': 'Qt',
  'gtk-framework': 'GTK',
  'java-runtime': 'Java',
  'dotnet-runtime': '.NET / Mono',
  'unity-engine': 'Unity',
  'unreal-engine': 'Unreal',
  'electron': 'Electron',
  'tauri': 'Tauri',
  'flutter': 'Flutter',
  'python-embedded': 'Python',
  'adobe-cep': 'Adobe CEP',
  'moltenvk': 'MoltenVK',
  'webkit-embedded': 'WebKit',
};

export function Scan() {
  const navigate = useNavigate();
  const slot = useTopBarSlot();
  const run = useRun();
  const [path, setPath] = useState<string | null>(null);
  const [info, setInfo] = useState<SystemInfo | null>(null);
  const [copied, setCopied] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const json = useRef<HTMLDetailsElement | null>(null);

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

  const parsed = useMemo(
    () => (run.result ? readCompat(stdoutText(run.lines)) : { report: null, error: null }),
    [run.result, run.lines],
  );
  const report = parsed.report;

  const choose = async (directory: boolean) => {
    try {
      const picked = await open(
        directory
          ? { multiple: false, directory: true }
          : {
              multiple: false,
              directory: false,
              filters: [{ name: 'Apps', extensions: ['app', 'exe', 'msix'] }],
            },
      );
      if (typeof picked === 'string') setPath(picked);
    } catch (reason: unknown) {
      setFailure(String(reason));
    }
  };

  const chooseApp = () => void choose(false);

  const chooseFolder = () => void choose(true);

  const start = () => {
    if (!path) return;
    setCopied(false);
    void run.start(['compat', path, '--json']);
  };

  const copy = async () => {
    if (!report) return;
    try {
      await navigator.clipboard.writeText(report.raw);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1600);
    } catch {
      setCopied(false);
    }
  };

  if (info !== null && info.cliPath === null) {
    return (
      <EmptyState
        icon="scan"
        title="No MSoA command found"
        action={
          <Button variant="secondary" onClick={() => navigate('/settings')}>
            Set path
          </Button>
        }
      >
        Scan runs <span className={styles.mono}>msoa compat --json</span>. Point the window at the
        command in Settings and the screen fills in.
      </EmptyState>
    );
  }

  return (
    <div className={styles.page}>
      {slot
        ? createPortal(
            <Button
              variant="primary"
              icon={<Icon name="scan" size={15} />}
              onClick={start}
              disabled={!path || run.running}
            >
              Scan
            </Button>,
            slot,
          )
        : null}

      <Card title="App" actions={<span className={styles.muted}>macOS .app, Windows .exe or .msix</span>}>
        <div className={styles.picker}>
          <Button variant="secondary" icon={<Icon name="folder" size={15} />} onClick={chooseApp} disabled={run.running}>
            Choose app
          </Button>
          <Button variant="ghost" icon={<Icon name="folder" size={15} />} onClick={chooseFolder} disabled={run.running}>
            Choose folder
          </Button>
        </div>
        <p className={styles.path} title={path ?? undefined}>
          {path ?? 'Nothing chosen yet.'}
        </p>
      </Card>

      <LogPanel
        title="Scan log"
        lines={run.lines}
        running={run.running}
        empty="compat prints its steps here while it reads the bundle."
      />

      <Toolbar>
        {run.running ? (
          <Button variant="secondary" icon={<Icon name="stop" size={15} />} onClick={() => void run.stop()}>
            Stop
          </Button>
        ) : (
          <Button variant="ghost" onClick={run.clear} disabled={run.lines.length === 0}>
            Clear log
          </Button>
        )}
        {failure ? <span className={styles.error}>{failure}</span> : null}
        {run.error ? <span className={styles.error}>{run.error}</span> : null}
        {run.result && !run.running ? (
          <span className={styles.muted}>
            exit {run.result.code} in {(run.result.ms / 1000).toFixed(2)} s
          </span>
        ) : null}
      </Toolbar>

      {run.result && !run.running ? <Outcome code={run.result.code} lines={run.lines} /> : null}

      {run.result && !report ? (
        <Card title="No report">
          <p className={styles.note}>
            The command finished with exit {run.result.code} and printed no compat JSON
            {parsed.error ? ` (${parsed.error})` : ''}. The log above is what it said.
          </p>
        </Card>
      ) : null}

      {run.result && !run.running ? (
        <LiveStatus>
          Scan finished with exit {run.result.code} in {(run.result.ms / 1000).toFixed(2)} seconds.
        </LiveStatus>
      ) : null}

      {report ? (
        <>
          <div className={styles.cards}>
            {report.identity.length > 0 ? (
              <Card title="Identity">
                <dl className={styles.rows}>
                  {report.identity.map((entry) => (
                    <div key={entry.label} className={styles.row}>
                      <dt className={styles.key}>{entry.label}</dt>
                      <dd className={styles.value}>{entry.value}</dd>
                    </div>
                  ))}
                </dl>
              </Card>
            ) : null}

            {report.gate.length > 0 ? (
              <Card title="Launch gate">
                <dl className={styles.rows}>
                  {report.gate.map((entry) => (
                    <div key={entry.label} className={styles.row}>
                      <dt className={styles.key}>{entry.label}</dt>
                      <dd className={styles.value}>{entry.value}</dd>
                    </div>
                  ))}
                </dl>
              </Card>
            ) : null}

            {report.profile ? (
              <Card title="Profile">
                <dl className={styles.rows}>
                  <div className={styles.row}>
                    <dt className={styles.key}>Profile</dt>
                    <dd className={styles.value}>{report.profile.class}</dd>
                  </div>
                  {report.profile.blockers ? (
                    <div className={styles.row}>
                      <dt className={styles.key}>Blockers</dt>
                      <dd className={styles.value}>{report.profile.blockers}</dd>
                    </div>
                  ) : null}
                </dl>
              </Card>
            ) : null}

            {report.frameworks.length > 0 ? (
              <Card title="Frameworks">
                <div className={styles.frameworks}>
                  {report.frameworks.map((token) => (
                    <span key={token} className={styles.frameworkTag}>
                      {FRAMEWORK_LABELS[token] ?? token}
                    </span>
                  ))}
                </div>
              </Card>
            ) : null}

            <Card title="Verdict" actions={<Chip state={report.verdict.chip} />}>
              {report.verdict.raw ? (
                <p className={styles.note}>{report.verdict.raw}</p>
              ) : null}
              {report.reasons.length > 0 ? (
                <ul className={styles.reasons}>
                  {report.reasons.map((reason) => (
                    <li key={reason}>{reason}</li>
                  ))}
                </ul>
              ) : (
                <p className={styles.note}>The report gives no reason.</p>
              )}
            </Card>
          </div>

          <Card title="Dependencies">
            <Table<DependencyRow>
              label="Dependencies"
              columns={DEPENDENCY_COLUMNS}
              rows={report.dependencies}
              rowKey={(row) => row.key}
              empty="The report lists no libraries."
            />
          </Card>

          <Card title="Frameworks">
            <Table<DependencyRow>
              label="Frameworks"
              columns={DEPENDENCY_COLUMNS}
              rows={report.dependencyFrameworks}
              rowKey={(row) => row.key}
              empty="The report lists no frameworks."
            />
          </Card>

          {report.plan.length > 0 || report.command ? (
            <Card
              title="Plan"
              actions={
                report.command ? <span className={styles.mono}>{report.command}</span> : undefined
              }
            >
              {report.plan.length > 0 ? (
                <ol className={styles.plan}>
                  {report.plan.map((step) => (
                    <li key={step}>{step}</li>
                  ))}
                </ol>
              ) : (
                <p className={styles.note}>The report gives no step-by-step plan.</p>
              )}
            </Card>
          ) : null}

          <details
            className={styles.details}
            ref={json}
            onKeyDown={(event) => {
              if (event.key !== 'Escape' || !json.current) return;
              json.current.open = false;
              // Closed here: the shell must not also stop a running command
              // on the same keystroke.
              event.preventDefault();
            }}
          >
            <summary className={styles.summary}>
              <span>Raw JSON</span>
              <Button
                size="small"
                variant="ghost"
                icon={<Icon name={copied ? 'check' : 'copy'} size={15} />}
                aria-label={copied ? 'Raw JSON copied' : 'Copy the raw JSON'}
                onClick={(event) => {
                  event.preventDefault();
                  void copy();
                }}
              >
                {copied ? 'Copied' : 'Copy'}
              </Button>
            </summary>
            <pre className={styles.json}>{report.raw}</pre>
          </details>
        </>
      ) : null}
    </div>
  );
}
