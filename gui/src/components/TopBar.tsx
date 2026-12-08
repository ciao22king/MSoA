import { useSettings } from '../lib/settings';
import { Button } from './Button';
import { Icon } from './Icon';
import styles from './TopBar.module.css';

export function TopBar({
  title,
  slotRef,
}: {
  title: string;
  /** Where the page portals its one primary action. */
  slotRef?: (node: HTMLDivElement | null) => void;
}) {
  const { update, resolvedTheme } = useSettings();
  const next = resolvedTheme === 'dark' ? 'light' : 'dark';

  return (
    <header className={styles.bar}>
      <h1 className={styles.title}>{title}</h1>
      <div className={styles.actions}>
        <div className={styles.slot} ref={slotRef} />
        <Button
          variant="ghost"
          size="small"
          icon={<Icon name={resolvedTheme === 'dark' ? 'sun' : 'moon'} size={18} />}
          aria-label={next === 'dark' ? 'Switch to the dark theme' : 'Switch to the light theme'}
          title={next === 'dark' ? 'Dark theme' : 'Light theme'}
          onClick={() => update({ theme: next })}
        />
      </div>
    </header>
  );
}
