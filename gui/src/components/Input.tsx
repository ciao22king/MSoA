import type { InputHTMLAttributes } from 'react';
import { cx } from '../lib/cx';
import styles from './Input.module.css';

// `size` is an HTML attribute of its own, so the component's height takes it
// over here: an input in this app is either 32 or 36 tall.
export type InputProps = Omit<InputHTMLAttributes<HTMLInputElement>, 'className' | 'size'> & {
  size?: 'small' | 'default';
  mono?: boolean;
  className?: string;
};

export function Input({ size = 'default', mono = false, className, readOnly, ...rest }: InputProps) {
  return (
    <input
      {...rest}
      readOnly={readOnly}
      spellCheck={false}
      autoComplete="off"
      className={cx(
        styles.input,
        size === 'small' && styles.small,
        mono && styles.mono,
        readOnly && styles.readOnly,
        className,
      )}
    />
  );
}
