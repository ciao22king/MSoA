import type { IconName } from './components/Icon';

export type NavGroup = 'WORK' | 'LIBRARY' | 'SYSTEM';

export type NavItem = {
  path: string;
  label: string;
  icon: IconName;
  group: NavGroup;
};

export const GROUPS: NavGroup[] = ['WORK', 'LIBRARY', 'SYSTEM'];

export const NAV: NavItem[] = [
  { path: '/', label: 'Home', icon: 'home', group: 'WORK' },
  { path: '/scan', label: 'Scan', icon: 'scan', group: 'WORK' },
  { path: '/translate', label: 'Translate', icon: 'translate', group: 'WORK' },
  { path: '/run', label: 'Run', icon: 'run', group: 'WORK' },
  { path: '/libraries', label: 'Libraries', icon: 'folder', group: 'LIBRARY' },
  { path: '/catalogue', label: 'Catalogue', icon: 'libraries', group: 'LIBRARY' },
  { path: '/plugins', label: 'Plugins', icon: 'plugins', group: 'LIBRARY' },
  { path: '/ai', label: 'AI', icon: 'ai', group: 'LIBRARY' },
  { path: '/updates', label: 'Updates', icon: 'updates', group: 'SYSTEM' },
  { path: '/history', label: 'History', icon: 'history', group: 'SYSTEM' },
  { path: '/settings', label: 'Settings', icon: 'settings', group: 'SYSTEM' },
];

export function navTitle(pathname: string): string {
  const exact = NAV.find((item) => item.path === pathname);
  if (exact) return exact.label;
  const parent = NAV.find((item) => item.path !== '/' && pathname.startsWith(item.path));
  return parent ? parent.label : 'MSoA';
}
