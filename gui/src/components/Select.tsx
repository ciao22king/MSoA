import { cx } from '../lib/cx';
import { Icon } from './Icon';
import styles from './Select.module.css';

export type SelectOption = { value: string; label: string };

export type SelectProps = {
  id?: string;
  value: string;
  options: SelectOption[];
  onChange: (value: string) => void;
  size?: 'small' | 'default';
  disabled?: boolean;
  ariaLabel?: string;
  className?: string;
};

export function Select({
  id,
  value,
  options,
  onChange,
  size = 'default',
  disabled,
  ariaLabel,
  className,
}: SelectProps) {
  return (
    <span className={cx(styles.wrap, className)}>
      <select
        id={id}
        className={cx(styles.select, size === 'small' && styles.small)}
        value={value}
        disabled={disabled}
        aria-label={ariaLabel}
        onChange={(event) => onChange(event.target.value)}
      >
        {options.map((option) => (
          <option key={option.value} value={option.value}>
            {option.label}
          </option>
        ))}
      </select>
      <span className={styles.chevron}>
        <Icon name="chevron-down" size={15} />
      </span>
    </span>
  );
}
