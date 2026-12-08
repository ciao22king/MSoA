import { EmptyState } from '../components/EmptyState';

export function Run() {
  return (
    <EmptyState icon="run" title="Nothing running">
      Run starts a translated app, streams what it prints and reports the exit code and the time it
      took. Stop is one button away while it runs.
    </EmptyState>
  );
}
