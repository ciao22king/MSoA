import { useEffect, useState } from 'react';
import { Outlet, useLocation, useNavigate } from 'react-router-dom';
import { useModalOpen } from '../lib/modal';
import { stopActiveRun } from '../lib/run';
import { TopBarSlot } from '../lib/topbar';
import { navTitle } from '../nav';
import { Sidebar } from './Sidebar';
import { TopBar } from './TopBar';
import styles from './AppShell.module.css';

/** A shortcut must never take a key away from something the user is typing in. */
function isEditing(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false;
  if (target.isContentEditable) return true;
  const tag = target.tagName.toLowerCase();
  return tag === 'input' || tag === 'textarea' || tag === 'select';
}

export function AppShell() {
  const { pathname } = useLocation();
  const navigate = useNavigate();
  const modal = useModalOpen();
  const [slot, setSlot] = useState<HTMLElement | null>(null);

  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      // Escape belongs to whatever is on top: a dialog closes itself, a <details>
      // closes itself and says so with preventDefault, and only then does it stop
      // a run.
      if (event.key === 'Escape') {
        if (event.defaultPrevented || modal) return;
        if (stopActiveRun()) event.preventDefault();
        return;
      }

      if (!event.metaKey && !event.ctrlKey) return;
      if (isEditing(event.target)) return;

      if (event.key === ',') {
        event.preventDefault();
        navigate('/settings');
        return;
      }

      // The page's own primary action is the button it puts in the top bar.
      if (event.key === 'Enter') {
        const primary = slot?.querySelector<HTMLButtonElement>('button');
        if (!primary || primary.disabled) return;
        event.preventDefault();
        primary.click();
      }
    };

    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [modal, navigate, slot]);

  return (
    <TopBarSlot.Provider value={slot}>
      <div className={styles.shell} inert={modal ? true : undefined}>
        <Sidebar />
        <div className={styles.main}>
          <TopBar title={navTitle(pathname)} slotRef={setSlot} />
          <main className={styles.content}>
            <div className={styles.inner}>
              <Outlet />
            </div>
          </main>
        </div>
      </div>
    </TopBarSlot.Provider>
  );
}
