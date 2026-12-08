import type { ReactNode } from 'react';
import { cx } from '../lib/cx';
import styles from './Card.module.css';

export type CardProps = {
  title: string;
  /** Metric cards put the number here, in Fraunces. Omit it for a plain card. */
  value?: ReactNode;
  note?: ReactNode;
  actions?: ReactNode;
  footer?: ReactNode;
  children?: ReactNode;
  className?: string;
};

export function Card({ title, value, note, actions, footer, children, className }: CardProps) {
  return (
    <section className={cx(styles.card, className)}>
      <div className={styles.header}>
        <h2 className={styles.title}>{title}</h2>
        {actions}
      </div>
      {value !== undefined ? (
        <>
          <div className={styles.value}>{value}</div>
          {note !== undefined ? <div className={styles.note}>{note}</div> : null}
        </>
      ) : null}
      {children ? <div className={styles.body}>{children}</div> : null}
      {footer ? <div className={styles.footer}>{footer}</div> : null}
    </section>
  );
}
