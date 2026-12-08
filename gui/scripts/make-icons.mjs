// Rasterises src-tauri/icons/icon.svg at 1024x1024, the source `tauri icon`
// wants. Run through `npm run icons`, then `npx tauri icon` writes the .icns,
// the .ico and every PNG size from it.
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';

const here = path.dirname(fileURLToPath(import.meta.url));
const icons = path.resolve(here, '..', 'src-tauri', 'icons');
const source = path.join(icons, 'icon.svg');
const target = path.join(icons, 'app-icon.png');

await mkdir(icons, { recursive: true });
const info = await sharp(source, { density: 384 }).resize(1024, 1024).png().toFile(target);
console.log(`icons: ${path.relative(process.cwd(), target)} ${info.width}x${info.height}`);
