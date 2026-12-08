import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { ReactNode } from 'react';
import { cx } from '../lib/cx';
import styles from './LogPanel.module.css';

export type LogLine = {
  id: number;
  /** Local time, hh:mm:ss. */
  at: string;
  stream: 'stdout' | 'stderr';
  text: string;
};

export type LogPanelProps = {
  title: string;
  lines: LogLine[];
  running?: boolean;
  empty?: ReactNode;
  className?: string;
};

export function LogPanel({ title, lines, running = false, empty, className }: LogPanelProps) {
  const [follow, setFollow] = useState(true);
  const body = useRef<HTMLDivElement | null>(null);

  useLayoutEffect(() => {
    const node = body.current;
    if (!node || !follow) return;
    node.scrollTop = node.scrollHeight;
  }, [lines.length, follow]);

  useEffect(() => {
    if (running && !follow) setFollow(true);
  }, [running, follow]);

  return (
    <section className={cx(styles.panel, className)} aria-label={title}>
      {running ? <div className={styles.bar} aria-hidden="true" /> : null}
      <header className={styles.header}>
        <span className={styles.title}>{title}</span>
        <span className={styles.right}>
          <span className={styles.state}>{running ? 'running' : 'idle'}</span>
          <button
            type="button"
            className={styles.follow}
            aria-pressed={follow}
            onClick={() => setFollow(!follow)}
          >
            <span className={styles.followDot} aria-hidden="true" />
            Follow
          </button>
        </span>
      </header>
      <div className={styles.body} ref={body} role="log" aria-live="polite" aria-relevant="additions">
        {lines.length === 0 ? (
          <p className={styles.empty}>{empty ?? 'Nothing has run yet.'}</p>
        ) : (
          lines.map((line) => (
            <div key={line.id} className={styles.line}>
              <span className={styles.at}>{line.at}</span>
              <span className={line.stream === 'stderr' ? styles.stderr : styles.stdout}>
                {line.text}
              </span>
            </div>
          ))
        )}
      </div>
    </section>
  );
}
