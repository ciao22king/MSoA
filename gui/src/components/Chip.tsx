import type { ReactNode } from 'react';
import { cx } from '../lib/cx';
import styles from './Chip.module.css';

export type ChipState =
  | 'ready'
  | 'translatable'
  | 'blocked'
  | 'unreadable'
  | 'missing-dependencies'
  | 'no-declared-gate'
  | 'running'
  | 'idle';

const CLASS: Record<ChipState, string> = {
  ready: styles.ready,
  translatable: styles.translatable,
  blocked: styles.blocked,
  unreadable: styles.unreadable,
  'missing-dependencies': styles.missingDependencies,
  'no-declared-gate': styles.noGate,
  running: styles.running,
  idle: styles.idle,
};

const LABEL: Record<ChipState, string> = {
  ready: 'Ready',
  translatable: 'Translatable',
  blocked: 'Blocked',
  unreadable: 'Unreadable',
  'missing-dependencies': 'Missing dependencies',
  'no-declared-gate': 'No declared gate',
  running: 'Running',
  idle: 'Idle',
};

export type ChipProps = {
  state: ChipState;
  children?: ReactNode;
  className?: string;
};

export function Chip({ state, children, className }: ChipProps) {
  return (
    <span className={cx(styles.chip, CLASS[state], className)}>
      <span className={styles.dot} aria-hidden="true" />
      {children ?? LABEL[state]}
    </span>
  );
}
