// Minimal smoke check for readCatalogue. Run with: npx tsx gui/src/lib/catalogue.test.ts
import { readCatalogue } from './catalogue';

const a = readCatalogue('[{"bundleId":"com.a","name":"App A","class":"electron","blockers":["x","y"],"strategy":"s","note":"n1"},{"bundleId":"com.b","name":"App B"}]');
console.assert(a.length === 2, a);
console.assert(a[0].bundleId === 'com.a' && a[0].blockers.length === 2 && a[0].note === 'n1', a[0]);
console.assert(a[1].class === '' && a[1].blockers.length === 0 && a[1].note === '', a[1]);

const b = readCatalogue('');
console.assert(Array.isArray(b) && b.length === 0, b);

const c = readCatalogue('{not json');
console.assert(Array.isArray(c) && c.length === 0, c);

const d = readCatalogue('[{"bundleId":"com.x","class":"x"}]');
console.assert(d.length === 0, d);

const e = readCatalogue('[{"bundleId":"com.z","name":"Z"}]');
console.assert(e.length === 1 && e[0].note === '', e);

console.log('catalogue tests: ok');
