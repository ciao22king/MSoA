import type { ReactNode } from 'react';
import { cx } from '../lib/cx';
import styles from './Field.module.css';

export type FieldProps = {
  label: string;
  htmlFor?: string;
  hint?: ReactNode;
  children: ReactNode;
  className?: string;
};

export function Field({ label, htmlFor, hint, children, className }: FieldProps) {
  return (
    <div className={cx(styles.field, className)}>
      <label className={styles.label} htmlFor={htmlFor}>
        {label}
      </label>
      <div className={styles.control}>{children}</div>
      {hint ? <div className={styles.hint}>{hint}</div> : null}
    </div>
  );
}
