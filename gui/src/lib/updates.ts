import type { ChipState } from '../components/Chip';

/**
 * One app's answer from `msoa update <app> --check`. The CLI prints `version`,
 * `feed` (only when the app publishes one) and `available` (only when the feed
 * carries something newer); nothing here is guessed.
 */
export type UpdateCheck = {
  version: string | null;
  feed: string | null;
  available: string | null;
};

export type UpdateState = {
  chip: ChipState;
  label: string;
};

export function updateState(check: UpdateCheck | null, code: number | null): UpdateState {
  if (!check || code === null) return { chip: 'idle', label: 'Not checked' };
  if (check.available) return { chip: 'translatable', label: 'Update available' };
  if (code === 0) return { chip: 'ready', label: 'Up to date' };
  if (!check.feed) return { chip: 'idle', label: 'No update feed' };
  return { chip: 'blocked', label: 'Check failed' };
}
