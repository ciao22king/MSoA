import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { revealItemInDir } from '@tauri-apps/plugin-opener';
import { Button } from '../components/Button';
import { Card } from '../components/Card';
import { Chip } from '../components/Chip';
import { EmptyState } from '../components/EmptyState';
import { Field } from '../components/Field';
import { Icon } from '../components/Icon';
import { Input } from '../components/Input';
import { Select } from '../components/Select';
import { Table } from '../components/Table';
import type { Column } from '../components/Table';
import { reportText, reports } from '../lib/api';
import type { Report } from '../lib/api';
import { resultChip, resultLabel } from '../lib/reports';
import { useTopBarSlot } from '../lib/topbar';
import styles from './History.module.css';

export function History() {
  const navigate = useNavigate();
  const [params, setParams] = useSearchParams();
  const slot = useTopBarSlot();
  const [items, setItems] = useState<Report[] | null>(null);
  const [failure, setFailure] = useState<string | null>(null);
  const [selected, setSelected] = useState<Report | null>(null);
  const [text, setText] = useState<string | null>(null);
  const [reading, setReading] = useState(false);
  const [outcome, setOutcome] = useState('all');
  const [query, setQuery] = useState('');

  const load = useCallback(() => {
    setFailure(null);
    reports()
      .then((value) => setItems(value))
      .catch((reason: unknown) => {
        setItems(null);
        setFailure(String(reason));
      });
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  const outcomes = useMemo(() => {
    const seen = new Set<string>();
    for (const item of items ?? []) seen.add(resultLabel(item.result));
    return ['all', ...Array.from(seen).sort()];
  }, [items]);

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase();
    return (items ?? []).filter((item) => {
      if (outcome !== 'all' && resultLabel(item.result) !== outcome) return false;
      if (needle === '') return true;
      return item.input.toLowerCase().includes(needle) || item.name.includes(needle);
    });
  }, [items, outcome, query]);

  const open = useCallback(async (item: Report) => {
    setSelected(item);
    setText(null);
    setReading(true);
    try {
      const body = await reportText(item.path);
      setText(body);
    } catch (reason: unknown) {
      setText(String(reason));
    } finally {
      setReading(false);
    }
  }, []);

  // Home sends the row it was clicked from here: the same log view, opened on
  // the report that row stands for. The parameter is dropped once used, so the
  // next visit starts clean and a reload does not reopen it.
  const wanted = params.get('open');
  const opened = useRef<string | null>(null);
  useEffect(() => {
    if (!wanted || !items || opened.current === wanted) return;
    const found = items.find((item) => item.path === wanted);
    if (!found) return;
    opened.current = wanted;
    void open(found);
    setParams({}, { replace: true });
  }, [wanted, items, open, setParams]);

  const columns: Array<Column<Report>> = [
    { key: 'when', header: 'When', render: (row) => <span className={styles.mono}>{row.when || row.name}</span> },
    { key: 'input', header: 'Input', render: (row) => <span className={styles.mono}>{row.input || '—'}</span> },
    { key: 'result', header: 'Result', render: (row) => <Chip state={resultChip(row.result)}>{resultLabel(row.result)}</Chip> },
    {
      key: 'open',
      header: '',
      align: 'right',
      render: (row) => (
        <Button
          size="small"
          variant="ghost"
          icon={<Icon name="history" size={15} />}
          aria-label={`Open the log of ${row.input || row.name}`}
          onClick={() => void open(row)}
        >
          Open log
        </Button>
      ),
    },
  ];

  return (
    <div className={styles.page}>
      {slot
        ? createPortal(
            <Button variant="primary" icon={<Icon name="refresh" size={15} />} onClick={load}>
              Reload
            </Button>,
            slot,
          )
        : null}

      <Card title="Reports">
        <div className={styles.filters}>
          <Field label="Search" htmlFor="history-search">
            <Input
              id="history-search"
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder="Filter by input or timestamp"
              size="small"
            />
          </Field>
          <Field label="Result" htmlFor="history-result">
            <Select
              id="history-result"
              size="small"
              value={outcome}
              onChange={setOutcome}
              options={outcomes.map((value) => ({ value, label: value === 'all' ? 'All results' : value }))}
            />
          </Field>
        </div>

        <Table<Report>
          label="Reports"
          columns={columns}
          rows={visible}
          rowKey={(row) => row.path}
          empty={
            items !== null && items.length === 0 ? (
              <EmptyState compact icon="history" title="No run recorded yet">
                The CLI writes one report per translation in its own{' '}
                <span className={styles.mono}>reports</span> folder. Translate or shim an app and
                the run appears here.
              </EmptyState>
            ) : (
              <EmptyState compact icon="history" title="Nothing matches">
                Widen the search or pick another result.
              </EmptyState>
            )
          }
        />
        {failure ? <p className={styles.error}>{failure}</p> : null}
        <p className={styles.note}>
          Duration and the command name are not in the report: the file records the date, the host,
          the input and the result, so those are the columns.
        </p>
      </Card>

      {selected ? (
        <Card
          title={selected.name}
          actions={
            <Button
              size="small"
              variant="ghost"
              icon={<Icon name="folder" size={15} />}
              aria-label="Reveal the log in its folder"
              onClick={() => {
                void revealItemInDir(selected.path);
              }}
            >
              Reveal
            </Button>
          }
        >
          <dl className={styles.rows}>
            <div className={styles.row}>
              <dt className={styles.key}>File</dt>
              <dd className={styles.value}>{selected.path}</dd>
            </div>
            {selected.host ? (
              <div className={styles.row}>
                <dt className={styles.key}>Host</dt>
                <dd className={styles.value}>{selected.host}</dd>
              </div>
            ) : null}
            {selected.version ? (
              <div className={styles.row}>
                <dt className={styles.key}>MSoA</dt>
                <dd className={styles.value}>{selected.version}</dd>
              </div>
            ) : null}
          </dl>
          <pre className={styles.log}>{reading ? 'reading…' : (text ?? '')}</pre>
        </Card>
      ) : null}

      {items === null && !failure ? (
        <EmptyState icon="history" title="Reading the reports">
          The folder the CLI writes into is being read.
        </EmptyState>
      ) : null}

      {failure ? (
        <Button variant="secondary" onClick={() => navigate('/settings')}>
          Set path
        </Button>
      ) : null}
    </div>
  );
}
