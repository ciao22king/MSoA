import { useEffect, useState } from 'react';
import { NavLink } from 'react-router-dom';
import { GROUPS, NAV } from '../nav';
import { systemInfo } from '../lib/api';
import { APP_TAGLINE, APP_VERSION } from '../lib/app';
import { cx } from '../lib/cx';
import { useSettings } from '../lib/settings';
import { Icon } from './Icon';
import styles from './Sidebar.module.css';

export function Sidebar() {
  const { settings } = useSettings();
  const [cliVersion, setCliVersion] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    systemInfo()
      .then((info) => {
        if (!cancelled) setCliVersion(info.msoaVersion);
      })
      .catch(() => {
        if (!cancelled) setCliVersion(null);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  // A new window over an old command is the case the user has to know about.
  const mismatch = cliVersion !== null && cliVersion !== APP_VERSION;

  return (
    <aside className={styles.sidebar} aria-label="MSoA">
      <div className={styles.brand}>
        <p className={styles.wordmark}>
          MSoA
          <span className={styles.dot} aria-hidden="true" />
        </p>
        <p className={styles.tagline}>{APP_TAGLINE}</p>
      </div>

      <nav className={styles.nav} aria-label="Sections">
        {GROUPS.map((group) => (
          <div key={group} className={styles.group}>
            <p className={styles.groupLabel}>{group}</p>
            <ul>
              {NAV.filter((item) => item.group === group).map((item) => (
                <li key={item.path}>
                  <NavLink
                    to={item.path}
                    end={item.path === '/'}
                    className={({ isActive }) => cx(styles.item, isActive && styles.active)}
                  >
                    <Icon name={item.icon} size={18} />
                    {item.label}
                  </NavLink>
                </li>
              ))}
            </ul>
          </div>
        ))}
      </nav>

      <div className={styles.footer}>
        {mismatch ? (
          <span className={styles.versions}>
            app {APP_VERSION} · cli {cliVersion}
          </span>
        ) : (
          <>
            <span>{APP_VERSION}</span>
            <span>{settings.language}</span>
          </>
        )}
      </div>
    </aside>
  );
}
