import type { ReactNode } from 'react';

/**
 * A sentence for screen readers only: what the eye reads in the toolbar (exit
 * code and duration) is announced when a run ends. `role="status"` already
 * implies a polite live region; both are set because some webviews honour one.
 */
export function LiveStatus({ children }: { children: ReactNode }) {
  return (
    <p className="sr-only" role="status" aria-live="polite">
      {children}
    </p>
  );
}
