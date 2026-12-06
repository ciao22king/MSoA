/*
 * MSoA compat layer — UniformTypeIdentifiers: the declarations a Mac already
 * carries.
 *
 * MSoA's own table covers the types a document-based app touches, and nothing
 * else, so a perfectly real type — an ICNS, a text clipping, whatever a
 * framework on the machine declared — used to answer "not declared" and come
 * back as a dynamic identifier. The types are not MSoA's to know: macOS declares
 * them in CoreTypes.bundle, and that bundle is on every system back to 10.13.
 *
 * So the shim reads the declarations at run time and answers from them. The
 * reading needs CoreFoundation (a plist is a CF object); everything else is
 * plain C, so the store, the conformance walk and the tag lookup are tested on
 * any host with the same code that runs on the Mac.
 *
 * No Apple code and no Apple table ships here: the identifiers come from the
 * system MSoA is running on, at run time.
 */
#ifndef MSOA_UTTYPE_DECLARATIONS_H
#define MSOA_UTTYPE_DECLARATIONS_H

#include <stddef.h>

typedef struct {
  const char *identifier;
  const char *parents;   /* space separated conformance parents, or NULL */
  const char *extension; /* preferred filename extension, or NULL */
  const char *mime;      /* preferred MIME type, or NULL */
} MSOASystemDeclaration;

/* Add one declaration. Duplicate identifiers keep the first one, which is the
 * one the system lists first. Returns 1 when the record was stored. */
int msoa_decl_add(const char *identifier, const char *parents,
                  const char *extension, const char *mime);

void msoa_decl_reset(void);
size_t msoa_decl_count(void);
const MSOASystemDeclaration *msoa_decl_at(size_t index);
const MSOASystemDeclaration *msoa_decl_lookup(const char *identifier);

/* Load declarations from text, one per line, TAB separated:
 *   identifier <TAB> parents (space separated) <TAB> extension <TAB> mime
 * A blank field is a declaration without that field. This is the format the
 * tests feed in; the Mac fills the same store from CoreTypes.bundle. */
int msoa_decl_load_text(const char *text);

#endif /* MSOA_UTTYPE_DECLARATIONS_H */
