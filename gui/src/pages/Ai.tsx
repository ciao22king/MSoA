import { useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { open } from '@tauri-apps/plugin-dialog';
import { Button } from '../components/Button';
import { Card } from '../components/Card';
import { Icon } from '../components/Icon';
import { Input } from '../components/Input';
import { LiveStatus } from '../components/LiveStatus';
import { LogPanel } from '../components/LogPanel';
import { Outcome } from '../components/Outcome';
import { Table } from '../components/Table';
import type { Column } from '../components/Table';
import { Toggle } from '../components/Toggle';
import { readAi, readModel, readPayload, readProfile } from '../lib/ai';
import type { PlanRow } from '../lib/ai';
import { useRun } from '../lib/run';
import { useTopBarSlot } from '../lib/topbar';
import styles from './Ai.module.css';

const COLUMNS: Array<Column<PlanRow>> = [
  { key: 'method', header: 'Method', render: (row) => <span className={styles.mono}>{row.method}</span> },
  { key: 'level', header: 'Level', render: (row) => <span className={styles.mono}>{row.level}</span> },
  { key: 'score', header: 'Score', align: 'right', render: (row) => <span className={styles.mono}>{row.score.toFixed(4)}</span> },
];

export function Ai() {
  const slot = useTopBarSlot();
  const run = useRun();
  const [path, setPath] = useState<string | null>(null);
  const [asJson, setAsJson] = useState(false);
  const [copied, setCopied] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const json = useRef<HTMLDetailsElement | null>(null);

  const report = useMemo(() => readAi(run.lines), [run.lines]);
  const payload = readPayload(report.payload);
  const profile = readProfile(report.profile);
  const model = readModel(report.model);

  const choose = async (directory: boolean) => {
    try {
      const picked = await open({ multiple: false, directory });
      if (typeof picked === 'string') setPath(picked);
    } catch (reason: unknown) {
      setFailure(String(reason));
    }
  };

  const chooseFile = () => void choose(false);

  const chooseFolder = () => void choose(true);

  const start = () => {
    if (!path) return;
    setCopied(false);
    const argv = ['ai', path, '--dry-run'];
    if (asJson) argv.push('--json');
    void run.start(argv);
  };

  const copy = async () => {
    if (!report.json) return;
    try {
      await navigator.clipboard.writeText(report.json);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1600);
    } catch {
      setCopied(false);
    }
  };

  return (
    <div className={styles.page}>
      {slot
        ? createPortal(
            <Button
              variant="primary"
              icon={<Icon name="ai" size={15} />}
              onClick={start}
              disabled={!path || run.running}
            >
              Dry run
            </Button>,
            slot,
          )
        : null}

      <Card title="Payload">
        <div className={styles.picker}>
          <Input
            mono
            readOnly
            value={path ?? ''}
            placeholder="No file or folder chosen"
            aria-label="Payload path"
          />
          <Button variant="secondary" icon={<Icon name="folder" size={15} />} onClick={chooseFile} disabled={run.running}>
            Choose file
          </Button>
          <Button variant="ghost" icon={<Icon name="folder" size={15} />} onClick={chooseFolder} disabled={run.running}>
            Choose folder
          </Button>
        </div>

        <div className={styles.switch}>
          <Toggle id="ai-json" label="JSON record" checked={asJson} onChange={setAsJson} disabled={run.running} />
          <div>
            <label htmlFor="ai-json" className={styles.switchLabel}>
              JSON record
            </label>
            <p className={styles.switchHint}>
              Adds <span className={styles.mono}>--json</span>: the record arrives on stdout, the
              report on stderr.
            </p>
          </div>
        </div>
      </Card>

      <LogPanel
        title="Optimiser log"
        lines={run.lines}
        running={run.running}
        empty="The measured profile and the ranked plans appear here."
      />

      {run.result && !run.running ? <Outcome code={run.result.code} lines={run.lines} /> : null}

      {failure ? <p className={styles.error}>{failure}</p> : null}
      {run.error ? <p className={styles.error}>{run.error}</p> : null}

      {run.result && !run.running ? (
        <LiveStatus>
          Dry run finished with exit {run.result.code} in {(run.result.ms / 1000).toFixed(2)} seconds.
        </LiveStatus>
      ) : null}

      {report.payload || report.profile || report.target ? (
        <Card title="Measured">
          <dl className={styles.rows}>
            {report.target ? (
              <div className={styles.row}>
                <dt className={styles.key}>Target</dt>
                <dd className={styles.value}>{report.target}</dd>
              </div>
            ) : null}
            {payload.length > 0 ? (
              <div className={styles.row}>
                <dt className={styles.key}>Payload</dt>
                <dd className={styles.value}>{payload.join(' · ')}</dd>
              </div>
            ) : null}
            {report.objective ? (
              <div className={styles.row}>
                <dt className={styles.key}>Objective</dt>
                <dd className={styles.value}>{report.objective}</dd>
              </div>
            ) : null}
            {profile.map((entry) => (
              <div key={entry.label} className={styles.row}>
                <dt className={styles.key}>{entry.label}</dt>
                <dd className={styles.value}>{entry.value}</dd>
              </div>
            ))}
          </dl>
        </Card>
      ) : null}

      <Card
        title="Model"
        actions={
          <Button
            size="small"
            variant="secondary"
            icon={<Icon name="refresh" size={15} />}
            onClick={() => void run.start(['ai', '--pull'])}
            disabled={run.running}
          >
            Pull model
          </Button>
        }
      >
        {model.length > 0 ? (
          <dl className={styles.rows}>
            {model.map((entry) => (
              <div key={entry.label} className={styles.row}>
                <dt className={styles.key}>{entry.label}</dt>
                <dd className={styles.value}>{entry.value}</dd>
              </div>
            ))}
          </dl>
        ) : (
          <p className={styles.note}>
            The model is described on the first line of a run. <span className={styles.mono}>Pull model</span>{' '}
            runs <span className={styles.mono}>msoa ai --pull</span>, which replaces the student with the
            published one.
          </p>
        )}
      </Card>

      <Card title="Plans">
        <Table<PlanRow>
          label="Candidate plans"
          columns={COLUMNS}
          rows={report.plans}
          rowKey={(row) => `${row.method}-${row.level}`}
          empty="No ranked plan yet: run a dry run on a payload."
        />
        <p className={styles.note}>
          The ranking carries a score per plan, not a time: seconds are only measured once a plan is
          actually run, and the CLI keeps that in its own last-plan record.
        </p>
      </Card>

      {report.json ? (
        <details
          className={styles.details}
          ref={json}
          onKeyDown={(event) => {
            if (event.key !== 'Escape' || !json.current) return;
            json.current.open = false;
            // Closed here: the shell must not also stop a running command on
            // the same keystroke.
            event.preventDefault();
          }}
        >
          <summary className={styles.summary}>
            <span>JSON record</span>
            <Button
              size="small"
              variant="ghost"
              icon={<Icon name={copied ? 'check' : 'copy'} size={15} />}
              aria-label={copied ? 'JSON record copied' : 'Copy the JSON record'}
              onClick={(event) => {
                event.preventDefault();
                void copy();
              }}
            >
              {copied ? 'Copied' : 'Copy'}
            </Button>
          </summary>
          <pre className={styles.json}>{report.json}</pre>
        </details>
      ) : null}

      {report.jsonError ? <p className={styles.error}>The JSON record could not be read: {report.jsonError}</p> : null}
    </div>
  );
}
