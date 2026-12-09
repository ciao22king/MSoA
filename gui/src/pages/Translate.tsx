import { useEffect, useMemo, useState } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate } from 'react-router-dom';
import { open } from '@tauri-apps/plugin-dialog';
import { revealItemInDir } from '@tauri-apps/plugin-opener';
import { Button } from '../components/Button';
import { Card } from '../components/Card';
import { EmptyState } from '../components/EmptyState';
import { Field } from '../components/Field';
import { Icon } from '../components/Icon';
import { Input } from '../components/Input';
import { LiveStatus } from '../components/LiveStatus';
import { LogPanel } from '../components/LogPanel';
import { Outcome } from '../components/Outcome';
import { Toggle } from '../components/Toggle';
import { systemInfo } from '../lib/api';
import type { SystemInfo } from '../lib/api';
import { fieldValue } from '../lib/cliOutput';
import { useRun } from '../lib/run';
import { useTopBarSlot } from '../lib/topbar';
import styles from './Translate.module.css';

export function Translate() {
  const navigate = useNavigate();
  const slot = useTopBarSlot();
  const run = useRun();
  const [input, setInput] = useState<string | null>(null);
  const [output, setOutput] = useState<string | null>(null);
  const [force, setForce] = useState(false);
  const [copied, setCopied] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const [info, setInfo] = useState<SystemInfo | null>(null);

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

  const outputPath = useMemo(() => fieldValue(run.lines, 'output'), [run.lines]);
  const recordPath = useMemo(() => fieldValue(run.lines, 'report'), [run.lines]);
  const finished = run.result !== null && !run.running;
  const ok = finished && run.result?.code === 0;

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
      if (typeof picked === 'string') {
        if (directory) setOutput(picked);
        else setInput(picked);
      }
    } catch (reason: unknown) {
      setFailure(String(reason));
    }
  };

  const chooseInput = () => void choose(false);

  const chooseOutput = () => void choose(true);

  const start = () => {
    if (!input || !output) return;
    setCopied(false);
    const argv = ['translate', input, '--output', output];
    if (force) argv.push('--force');
    void run.start(argv);
  };

  const reveal = async (target: string | null) => {
    if (!target) return;
    try {
      await revealItemInDir(target);
    } catch {
      // The opener plugin is the only path to Finder: a failure leaves the path on screen.
    }
  };

  const copy = async (value: string | null) => {
    if (!value) return;
    try {
      await navigator.clipboard.writeText(value);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1600);
    } catch {
      setCopied(false);
    }
  };

  if (info !== null && info.cliPath === null) {
    return (
      <EmptyState
        icon="translate"
        title="No MSoA command found"
        action={
          <Button variant="secondary" onClick={() => navigate('/settings')}>
            Set path
          </Button>
        }
      >
        Translate runs <span className={styles.mono}>msoa translate</span>. Point the window at the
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
              icon={<Icon name="translate" size={15} />}
              onClick={start}
              disabled={!input || !output || run.running}
            >
              Translate
            </Button>,
            slot,
          )
        : null}

      <Card title="Source">
        <div className={styles.fields}>
          <Field
            label="App"
            htmlFor="translate-input"
            hint="macOS .app, Windows .exe or .msix — the copy keeps the original untouched."
          >
            <div className={styles.picker}>
              <Input
                id="translate-input"
                readOnly
                mono
                value={input ?? ''}
                placeholder="No app chosen"
              />
              <Button
                variant="secondary"
                icon={<Icon name="folder" size={15} />}
                onClick={chooseInput}
                disabled={run.running}
              >
                Choose
              </Button>
            </div>
          </Field>

          <Field
            label="Output folder"
            htmlFor="translate-output"
            hint="Where the translated copy is written. It must exist: the CLI does not create it."
          >
            <div className={styles.picker}>
              <Input
                id="translate-output"
                readOnly
                mono
                value={output ?? ''}
                placeholder="No folder chosen"
              />
              <Button
                variant="secondary"
                icon={<Icon name="folder" size={15} />}
                onClick={chooseOutput}
                disabled={run.running}
              >
                Choose
              </Button>
            </div>
          </Field>

          <div className={styles.switch}>
            <Toggle
              id="translate-force"
              label="Replace an existing copy"
              checked={force}
              onChange={setForce}
              disabled={run.running}
            />
            <div>
              <label htmlFor="translate-force" className={styles.switchLabel}>
                Replace an existing copy
              </label>
              <p className={styles.switchHint}>
                <span className={styles.mono}>--force</span>: an output that already exists is
                replaced instead of refused.
              </p>
            </div>
          </div>

          <p className={styles.note}>
            The CLI has no <span className={styles.mono}>--strip-junk</span> on{' '}
            <span className={styles.mono}>translate</span> (it belongs to{' '}
            <span className={styles.mono}>msoa optimize</span>) and no flag that turns the model
            off, so neither is offered here.
          </p>
        </div>
      </Card>

      {info !== null && !info.modelPresent ? (
        <EmptyState
          compact
          icon="ai"
          title="No model in the data folder"
          action={
            <Button variant="ghost" onClick={() => navigate('/settings')}>
              Settings
            </Button>
          }
        >
          Translate needs no model, so it still runs; the optimiser has nothing to suggest until
          MSoA's model is fetched into{' '}
          <span className={styles.mono}>{info.dataDir ?? 'the data directory'}</span>.
        </EmptyState>
      ) : null}

      <LogPanel
        title="Translate log"
        lines={run.lines}
        running={run.running}
        empty="The CLI prints its steps here while it works through the bundle."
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
        {failure ? <span className={styles.error}>{failure}</span> : null}
        {run.error ? <span className={styles.error}>{run.error}</span> : null}
        {finished ? (
          <span className={styles.muted}>
            exit {run.result?.code} in {((run.result?.ms ?? 0) / 1000).toFixed(2)} s
          </span>
        ) : null}
      </div>

      {finished && run.result ? (
        <LiveStatus>
          Translation finished with exit {run.result.code} in {(run.result.ms / 1000).toFixed(2)} seconds.
        </LiveStatus>
      ) : null}

      {ok ? (
        <Card
          title="Translated"
          actions={
            outputPath ? (
              <Button
                variant="secondary"
                size="small"
                icon={<Icon name="folder" size={15} />}
                aria-label="Reveal the output in its folder"
                onClick={() => void reveal(outputPath)}
              >
                Reveal
              </Button>
            ) : undefined
          }
        >
          <dl className={styles.rows}>
            <div className={styles.row}>
              <dt className={styles.key}>Output</dt>
              <dd className={styles.value}>{outputPath ?? 'the CLI printed no output path'}</dd>
            </div>
            <div className={styles.row}>
              <dt className={styles.key}>Record</dt>
              <dd className={styles.value}>{recordPath ?? 'the CLI wrote no report'}</dd>
            </div>
          </dl>
          {outputPath || recordPath ? (
            <Button
              size="small"
              variant="ghost"
              icon={<Icon name={copied ? 'check' : 'copy'} size={15} />}
              onClick={() => void copy(outputPath ?? recordPath)}
            >
              {copied ? 'Copied' : 'Copy path'}
            </Button>
          ) : null}
        </Card>
      ) : null}

      {finished && run.result ? <Outcome code={run.result.code} lines={run.lines} /> : null}

      {finished && !ok ? (
        <Card title="Not translated">
          <p className={styles.note}>
            The command stopped before the copy was written. The log above says where.
          </p>
        </Card>
      ) : null}
    </div>
  );
}
