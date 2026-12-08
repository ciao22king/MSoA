import { useEffect, useRef, useState } from 'react';
import type { ButtonHTMLAttributes, ReactNode } from 'react';
import { cx } from '../lib/cx';
import styles from './Button.module.css';

export type ButtonVariant = 'primary' | 'secondary' | 'ghost' | 'destructive';
export type ButtonSize = 'small' | 'default';

export type ButtonProps = Omit<ButtonHTMLAttributes<HTMLButtonElement>, 'className'> & {
  variant?: ButtonVariant;
  size?: ButtonSize;
  icon?: ReactNode;
  /** Destructive only: the first click asks, the second one acts. Never a modal. */
  confirmLabel?: string;
  className?: string;
};

export function Button({
  variant = 'secondary',
  size = 'default',
  icon,
  confirmLabel,
  className,
  children,
  onClick,
  type = 'button',
  ...rest
}: ButtonProps) {
  const [armed, setArmed] = useState(false);
  const timer = useRef<number | undefined>(undefined);

  useEffect(() => {
    return () => {
      if (timer.current !== undefined) window.clearTimeout(timer.current);
    };
  }, []);

  const disarm = () => {
    if (timer.current !== undefined) window.clearTimeout(timer.current);
    timer.current = undefined;
    setArmed(false);
  };

  const needsConfirm = variant === 'destructive' && Boolean(confirmLabel);

  return (
    <button
      {...rest}
      type={type}
      className={cx(
        styles.button,
        styles[variant],
        size === 'small' && styles.small,
        !children && styles.iconOnly,
        armed && styles.armed,
        className,
      )}
      onClick={(event) => {
        if (needsConfirm && !armed) {
          setArmed(true);
          timer.current = window.setTimeout(() => setArmed(false), 4000);
          return;
        }
        disarm();
        onClick?.(event);
      }}
    >
      {icon ? <span className={styles.icon}>{icon}</span> : null}
      {children ? <span>{needsConfirm && armed ? confirmLabel : children}</span> : null}
    </button>
  );
}
