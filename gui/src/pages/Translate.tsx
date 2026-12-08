import { EmptyState } from '../components/EmptyState';

export function Translate() {
  return (
    <EmptyState icon="translate" title="Nothing translated yet">
      Translate takes an app, an output folder and the force, strip and model switches, then streams
      the CLI as it packs a copy that can open here.
    </EmptyState>
  );
}
