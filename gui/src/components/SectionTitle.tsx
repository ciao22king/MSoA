import type { ReactNode } from 'react';
import styles from './SectionTitle.module.css';

export type SectionTitleProps = {
  children: ReactNode;
  /** Mono count or unit shown after the words, e.g. 0 runs. */
  count?: ReactNode;
  trailing?: ReactNode;
};

export function SectionTitle({ children, count, trailing }: SectionTitleProps) {
  return (
    <div className={styles.row}>
      <h2 className={styles.title}>
        {children}
        {count !== undefined ? <span className={styles.count}> {count}</span> : null}
      </h2>
      {trailing}
    </div>
  );
}
