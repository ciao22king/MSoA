import { EmptyState } from '../components/EmptyState';

export function Updates() {
  return (
    <EmptyState icon="updates" title="No feed known">
      Updates compares installed builds with what MSoA can verify, and says so plainly when there is
      no feed for an app.
    </EmptyState>
  );
}
