import { firstError } from '../lib/cliOutput';
import type { LogLine } from './LogPanel';
import styles from './Outcome.module.css';

/**
 * The line every screen shows when a command failed: the code and the first
 * thing it said. The log keeps the rest, so this stays one line.
 */
export function Outcome({ code, lines }: { code: number; lines: LogLine[] }) {
  if (code === 0) return null;
  const message = firstError(lines);
  return (
    <p className={styles.line} role="status">
      <span className={styles.code}>{code === 124 ? 'stopped' : `exit ${code}`}</span>
      {message ? <span className={styles.message}>{message}</span> : null}
    </p>
  );
}
