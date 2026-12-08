import { createContext, useContext } from 'react';

/**
 * The slot the top bar leaves for the page's one primary action. A page portals
 * its button into it, so the button keeps its own disabled state and the shell
 * stays free of page logic.
 */
export const TopBarSlot = createContext<HTMLElement | null>(null);

export function useTopBarSlot(): HTMLElement | null {
  return useContext(TopBarSlot);
}
