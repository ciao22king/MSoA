/*
 * MSoA compat layer — shared glue.
 *
 * A compat source is compiled into the same stub dylib as the generated NULL
 * stubs, so it may use anything the app itself could use: CoreFoundation, the
 * Objective-C runtime, libSystem. Nothing else is linked in, and nothing is
 * taken from Apple's implementation of the framework being replaced.
 *
 * MSOAG_TRACE(library, symbol) reports a call to the same sink the generated
 * stubs use (MSOA_SHIM_LOG), and compiles to nothing unless the shim was built
 * with --trace. A compat implementation is therefore as observable as a stub:
 * `msoa shim --trace` tells you which rebuilt API the app actually reached.
 */
#ifndef MSOA_COMPAT_H
#define MSOA_COMPAT_H

#if defined(MSOAG_SHIM_TRACE)
void msoa_compat_trace(const char *library, const char *symbol);
#define MSOAG_TRACE(library, symbol) msoa_compat_trace((library), (symbol))
#else
#define MSOAG_TRACE(library, symbol) ((void)0)
#endif

/* Tag classes of the old UTType API, as public strings (UTType.h). */
#define MSOAG_TAG_CLASS_FILENAME_EXTENSION "public.filename-extension"
#define MSOAG_TAG_CLASS_MIME_TYPE "public.mime-type"
#define MSOAG_TAG_CLASS_NSPBOARD_TYPE "com.apple.nspboard-type"
#define MSOAG_TAG_CLASS_OSTYPE "com.apple.ostype"

#define MSOAG_UTTYPE_LIBRARY "UniformTypeIdentifiers"

#endif /* MSOA_COMPAT_H */
