/**
 * The version of the window, injected at build time from package.json by
 * `define` in vite.config.ts. The bundle config and the Cargo package carry
 * their own copy; this one is read, not written, so it cannot drift from what
 * npm built.
 */
export const APP_VERSION = __APP_VERSION__;

/** Shown under the wordmark, exactly as the spec writes it. */
export const APP_TAGLINE = 'app compatibility, quietly';
