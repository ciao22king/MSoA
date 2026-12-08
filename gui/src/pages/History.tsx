import { EmptyState } from '../components/EmptyState';

export function History() {
  return (
    <EmptyState icon="history" title="No runs recorded">
      Every command run from this window will be listed here with its time, its result, how long it
      took and the log it left behind.
    </EmptyState>
  );
}
