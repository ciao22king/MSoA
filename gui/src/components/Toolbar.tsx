import type { ReactNode } from 'react';
import { cx } from '../lib/cx';
import styles from './Toolbar.module.css';

export type ToolbarProps = {
  children?: ReactNode;
  end?: ReactNode;
  className?: string;
};

export function Toolbar({ children, end, className }: ToolbarProps) {
  return (
    <div className={cx(styles.bar, className)}>
      {children}
      {end ? <div className={styles.end}>{end}</div> : null}
    </div>
  );
}
