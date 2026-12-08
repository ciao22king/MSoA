import { EmptyState } from '../components/EmptyState';

export function Scan() {
  return (
    <EmptyState icon="scan" title="Nothing scanned yet">
      Point MSoA at an .app, .exe or .msix and it reads the launch gate, the dependency states and
      the verdict. The picker and the report arrive with the next piece.
    </EmptyState>
  );
}
