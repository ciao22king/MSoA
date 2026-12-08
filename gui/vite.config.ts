import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import pkg from './package.json';

// Tauri drives this dev server, so the port is fixed and the Rust tree is not
// watched: a change in src-tauri restarts the window, not the HMR server.
export default defineConfig({
  plugins: [react()],
  // The version the window shows comes from package.json, the same file npm and
  // the lockfile read: there is no second copy in the source.
  define: { __APP_VERSION__: JSON.stringify(pkg.version) },
  clearScreen: false,
  server: {
    port: 1420,
    strictPort: true,
    host: '127.0.0.1',
    watch: { ignored: ['**/src-tauri/**'] },
  },
  build: {
    target: 'safari15',
    outDir: 'dist',
    emptyOutDir: true,
    sourcemap: false,
  },
});
