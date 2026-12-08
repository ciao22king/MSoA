import type { ReactNode } from 'react';

/*
 * Hand-drawn icons: 24x24 coordinate space, 1.5 stroke that does not scale with
 * the box, round caps and joins, currentColor. No icon font, no set to license.
 */
export type IconName =
  | 'home'
  | 'scan'
  | 'translate'
  | 'run'
  | 'libraries'
  | 'plugins'
  | 'ai'
  | 'updates'
  | 'history'
  | 'settings'
  | 'search'
  | 'chevron-down'
  | 'chevron-right'
  | 'copy'
  | 'close'
  | 'sun'
  | 'moon'
  | 'folder'
  | 'alert'
  | 'check'
  | 'stop'
  | 'plus'
  | 'trash'
  | 'refresh';

const PATHS: Record<IconName, ReactNode> = {
  home: <path d="M4 10.4 12 4l8 6.4V19a1 1 0 0 1-1 1h-4.4v-5.4H9.4V20H5a1 1 0 0 1-1-1z" />,
  scan: (
    <>
      <path d="M4 9V5.6A1.6 1.6 0 0 1 5.6 4H9M15 4h3.4A1.6 1.6 0 0 1 20 5.6V9M20 15v3.4a1.6 1.6 0 0 1-1.6 1.6H15M9 20H5.6A1.6 1.6 0 0 1 4 18.4V15" />
      <path d="M8 12h8" />
    </>
  ),
  translate: (
    <>
      <path d="M4 6.5h8.5M8.2 6.5c0 4-1.8 7.2-4.2 9.1M5.6 10.6c1.2 2.4 2.9 4 4.8 5.2" />
      <path d="m13.6 19 3.9-9.8 3.9 9.8M15 16.2h5" />
    </>
  ),
  run: <path d="M8.6 5.7 18 12l-9.4 6.3z" />,
  libraries: <path d="M12 4.2 20 8l-8 3.8L4 8zM4 12l8 3.8 8-3.8M4 16l8 3.8 8-3.8" />,
  plugins: <path d="M9 4v3.6M15 4v3.6M7 7.6h10v3.2a5 5 0 0 1-10 0zM12 15.8V20" />,
  ai: (
    <>
      <circle cx="6.2" cy="7" r="2.2" />
      <circle cx="17.8" cy="7" r="2.2" />
      <circle cx="12" cy="18" r="2.2" />
      <path d="M7.9 8.6 10.8 16M16.1 8.6 13.2 16M8.4 7h7.2" />
    </>
  ),
  updates: <path d="M20 12a8 8 0 1 1-2.4-5.7M20 4.4V9h-4.6" />,
  history: <path d="M4 12a8 8 0 1 0 2.4-5.7M4 4.4V9h4.6M12 8v4.6l3.2 1.8" />,
  settings: (
    <>
      <path d="M4 8h8.6M18 8h2M4 16h3.4M12.4 16H20" />
      <circle cx="15.3" cy="8" r="2.2" />
      <circle cx="9.7" cy="16" r="2.2" />
    </>
  ),
  search: (
    <>
      <circle cx="11" cy="11" r="6" />
      <path d="m15.6 15.6 4.4 4.4" />
    </>
  ),
  'chevron-down': <path d="m7 10 5 5 5-5" />,
  'chevron-right': <path d="m10 7 5 5-5 5" />,
  copy: <path d="M9 9V6.6A1.6 1.6 0 0 1 10.6 5h6.8A1.6 1.6 0 0 1 19 6.6v6.8a1.6 1.6 0 0 1-1.6 1.6H15M6.6 9h6.8A1.6 1.6 0 0 1 15 10.6v6.8A1.6 1.6 0 0 1 13.4 19H6.6A1.6 1.6 0 0 1 5 17.4v-6.8A1.6 1.6 0 0 1 6.6 9z" />,
  close: <path d="m6.2 6.2 11.6 11.6M17.8 6.2 6.2 17.8" />,
  sun: (
    <>
      <circle cx="12" cy="12" r="3.8" />
      <path d="M12 3.2v1.8M12 19v1.8M3.2 12H5M19 12h1.8M5.8 5.8 7.1 7.1M16.9 16.9l1.3 1.3M18.2 5.8 16.9 7.1M7.1 16.9l-1.3 1.3" />
    </>
  ),
  moon: <path d="M19.2 14.6A7.6 7.6 0 0 1 9.4 4.8a7.6 7.6 0 1 0 9.8 9.8z" />,
  folder: <path d="M4 7.4A1.4 1.4 0 0 1 5.4 6h3.3l1.9 2.1h8A1.4 1.4 0 0 1 20 9.5v7.1A1.4 1.4 0 0 1 18.6 18H5.4A1.4 1.4 0 0 1 4 16.6z" />,
  alert: <path d="M12 4.4 20.6 19H3.4zM12 9.8v4.2M12 16.8v.1" />,
  check: <path d="m5.4 12.4 4.4 4.4L18.8 7.2" />,
  stop: <path d="M7.2 7.2h9.6v9.6H7.2z" />,
  plus: <path d="M12 5.2v13.6M5.2 12h13.6" />,
  trash: <path d="M4.8 7.2h14.4M9.6 7.2V4.6h4.8v2.6M6.4 7.2 7.4 19.4h9.2l1-12.2M10.2 10.8v5.4M13.8 10.8v5.4" />,
  refresh: <path d="M20 12a8 8 0 1 1-2.4-5.7M20 4.4V9h-4.6" />,
};

export type IconProps = {
  name: IconName;
  size?: 20 | 18 | 15;
  className?: string;
};

export function Icon({ name, size = 18, className }: IconProps) {
  return (
    <svg
      className={className}
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.5}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      focusable="false"
    >
      {PATHS[name]}
    </svg>
  );
}
