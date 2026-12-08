import type { ReactNode } from 'react';
import { cx } from '../lib/cx';
import { Icon } from './Icon';
import type { IconName } from './Icon';
import styles from './EmptyState.module.css';

export type EmptyStateProps = {
  icon?: IconName;
  title: string;
  children: ReactNode;
  action?: ReactNode;
  compact?: boolean;
  className?: string;
};

export function EmptyState({ icon = 'folder', title, children, action, compact, className }: EmptyStateProps) {
  return (
    <div className={cx(styles.wrap, compact && styles.compact, className)}>
      <span className={styles.icon} aria-hidden="true">
        <Icon name={icon} size={18} />
      </span>
      <div className={styles.body}>
        <h2 className={styles.title}>{title}</h2>
        <p className={styles.text}>{children}</p>
        {action ? <div className={styles.action}>{action}</div> : null}
      </div>
    </div>
  );
}
