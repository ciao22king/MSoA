import type { ChipState } from '../components/Chip';

/**
 * `msoa libraries` (Windows) and `msoa frameworks` (macOS) both print the
 * folders MSoA reads before it downloads anything:
 *
 *   [+] /Users/me/.msoa/frameworks (3 framework(s))     macOS
 *   [ ] /Users/me/.msoa/frameworks (missing)
 *   [ok] C:\MSoA\libraries  (12 .dll)                   Windows
 *
 * Neither command has a `--json`, so this reads that listing — and nothing the
 * listing does not say.
 */
export type LibraryRoot = {
  key: string;
  path: string;
  count: string | null;
  state: ChipState;
  detail: string;
};

// The note is the last parenthesised group on the line: `msoa frameworks`
// prints `(3 framework(s))`, whose own parentheses must not end the match
// early, and a folder name may carry parentheses of its own. The note shapes
// are fixed (`missing`, `N framework(s)`, `1 .dll`, `N .dll`).
const LINE = /^\s*\[(\s*(?:ok|\+)?\s*)\]\s*(.+?)\s+\((missing|\d+ framework\(s\)|\d+ \.dll)\)\s*$/;

export function readRoots(text: string): LibraryRoot[] {
  const plain = text.replace(/\u001b\[[0-9;]*m/g, '');
  const roots: LibraryRoot[] = [];
  const seen = new Set<string>();

  for (const line of plain.split('\n')) {
    const match = LINE.exec(line);
    if (!match) continue;
    const path = match[2].trim();
    const note = match[3].trim();
    if (path === '' || seen.has(path)) continue;
    seen.add(path);
    const missing = note === 'missing';
    const count = missing ? null : note;
    roots.push({
      key: path,
      path,
      count,
      state: missing ? 'missing-dependencies' : 'ready',
      detail: note,
    });
  }

  return roots;
}
