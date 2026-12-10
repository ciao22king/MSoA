// Minimal smoke check for parseFrameworks. Run with: npx tsx gui/src/lib/compat.test.ts
import { parseFrameworks } from './compat';

const a = parseFrameworks({ frameworks: ['qt-framework', 'cef-bundle'] });
console.assert(JSON.stringify(a) === '["qt-framework","cef-bundle"]', a);
const b = parseFrameworks({});
console.assert(JSON.stringify(b) === '[]', b);
const c = parseFrameworks(null);
console.assert(JSON.stringify(c) === '[]', c);
console.log('compat tests: ok');