import { useState } from 'react';
import { Outlet, useLocation } from 'react-router-dom';
import { TopBarSlot } from '../lib/topbar';
import { navTitle } from '../nav';
import { Sidebar } from './Sidebar';
import { TopBar } from './TopBar';
import styles from './AppShell.module.css';

export function AppShell() {
  const { pathname } = useLocation();
  const [slot, setSlot] = useState<HTMLElement | null>(null);

  return (
    <TopBarSlot.Provider value={slot}>
      <div className={styles.shell}>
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
