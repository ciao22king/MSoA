import type { ChipState } from '../components/Chip';

/** One word the CLI writes at the end of a report: `translated`, `failed`, … */
export function resultChip(result: string): ChipState {
  if (result.startsWith('translated')) return 'ready';
  if (result.startsWith('failed')) return 'blocked';
  if (result === '') return 'idle';
  return 'translatable';
}

export function resultLabel(result: string): string {
  if (result === '') return 'Incomplete';
  return result;
}
