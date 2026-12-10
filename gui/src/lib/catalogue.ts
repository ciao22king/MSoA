export type CatalogueApp = {
  bundleId: string;
  name: string;
  class: string;
  blockers: string[];
  strategy: string;
  note: string;
};

export function readCatalogue(text: string): CatalogueApp[] {
  try {
    const start = text.indexOf('[');
    const end = text.lastIndexOf(']');
    if (start < 0 || end < 0 || end <= start) return [];
    const parsed = JSON.parse(text.slice(start, end + 1));
    if (!Array.isArray(parsed)) return [];
    const out: CatalogueApp[] = [];
    for (const item of parsed) {
      if (item === null || typeof item !== 'object') continue;
      const bundleId = (item as { bundleId?: unknown }).bundleId;
      const name = (item as { name?: unknown }).name;
      if (typeof bundleId !== 'string' || bundleId.trim() === '') continue;
      if (typeof name !== 'string' || name.trim() === '') continue;
      const cls = (item as { class?: unknown }).class;
      const strategy = (item as { strategy?: unknown }).strategy;
      const blockers = (item as { blockers?: unknown }).blockers;
      out.push({
        bundleId,
        name,
        class: typeof cls === 'string' ? cls : '',
        blockers: Array.isArray(blockers)
          ? blockers.filter((b): b is string => typeof b === 'string')
          : [],
        strategy: typeof strategy === 'string' ? strategy : '',
        note: typeof (item as { note?: unknown }).note === 'string' ? (item as { note: string }).note : '',
      });
    }
    return out;
  } catch {
    return [];
  }
}
