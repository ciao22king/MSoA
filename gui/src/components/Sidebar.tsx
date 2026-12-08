import { NavLink } from 'react-router-dom';
import { GROUPS, NAV } from '../nav';
import { APP_TAGLINE, APP_VERSION } from '../lib/app';
import { cx } from '../lib/cx';
import { useSettings } from '../lib/settings';
import { Icon } from './Icon';
import styles from './Sidebar.module.css';

export function Sidebar() {
  const { settings } = useSettings();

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
        <span>{APP_VERSION}</span>
        <span>{settings.language}</span>
      </div>
    </aside>
  );
}
