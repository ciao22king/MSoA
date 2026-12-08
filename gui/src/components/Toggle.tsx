import { cx } from '../lib/cx';
import styles from './Toggle.module.css';

export type ToggleProps = {
  id?: string;
  checked: boolean;
  onChange: (checked: boolean) => void;
  /** Required: the switch carries no visible text of its own. */
  label: string;
  disabled?: boolean;
  className?: string;
};

export function Toggle({ id, checked, onChange, label, disabled, className }: ToggleProps) {
  return (
    <button
      id={id}
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={label}
      disabled={disabled}
      className={cx(styles.toggle, checked && styles.on, className)}
      onClick={() => onChange(!checked)}
    >
      <span className={styles.knob} />
    </button>
  );
}
