import { useSyncExternalStore } from 'react';

/**
 * Whether something modal is on screen. The shell uses it for two things a page
 * cannot do alone: `inert` on everything behind the dialog, and keeping `Esc`
 * for the dialog instead of stopping a run.
 */
let open = 0;
const listeners = new Set<() => void>();

function emit() {
  for (const listener of listeners) listener();
}

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

function snapshot() {
  return open > 0;
}

/** Registers one open modal; call the returned function when it closes. */
export function openModal(): () => void {
  open += 1;
  emit();
  let released = false;
  return () => {
    if (released) return;
    released = true;
    open -= 1;
    emit();
  };
}

export function useModalOpen(): boolean {
  return useSyncExternalStore(subscribe, snapshot, snapshot);
}
