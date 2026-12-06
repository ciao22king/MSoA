/*
 * MSoA compat layer — UniformTypeIdentifiers: the type database, portable.
 *
 * The old UTType C API answers four questions about a type: which type an
 * extension or MIME type names, which tags a type prefers, whether one type
 * conforms to another, and whether a type is declared or dynamic. None of that
 * needs CoreFoundation, so the knowledge lives here as plain C and is tested on
 * any host; uttype.c only converts to and from CFStringRef.
 *
 * The table is MSoA's own: the identifiers, the conformance edges and the
 * preferred tags come from Apple's public documentation ("System-Declared
 * Uniform Type Identifiers" and the UTType reference), and only the entries a
 * document-based app plausibly touches are listed. A type that is not here is
 * simply unknown: UTTypeIsDeclared answers false and UTTypeConformsTo answers
 * false, which is what the public API promises for a type nobody declared.
 *
 * No Apple code, no Apple headers: identifiers and behaviour only.
 */
#ifndef MSOA_UTTYPE_LOGIC_H
#define MSOA_UTTYPE_LOGIC_H

#include <stddef.h>

typedef struct {
  const char *identifier;
  const char *parent;
  const char *extension;
  const char *mime;
  const char *description;
} MSOAUtTypeEntry;

size_t msoa_uttype_count(void);
const MSOAUtTypeEntry *msoa_uttype_at(size_t index);
const MSOAUtTypeEntry *msoa_uttype_lookup(const char *identifier);

/* 1 when <identifier> is <target> or conforms to it, directly or by ancestry. */
int msoa_uttype_conforms(const char *identifier, const char *target);

/* The preferred identifier for a tag in a tag class, or NULL. */
const char *msoa_uttype_from_tag(const char *tag_class, const char *tag,
                                 const char *conform_to);

/* The preferred tag of a type in a tag class, or NULL. */
const char *msoa_uttype_tag(const char *identifier, const char *tag_class);

int msoa_uttype_is_declared(const char *identifier);
int msoa_uttype_is_dynamic(const char *identifier);

/* Case-insensitive comparison, the one UTIs are compared with. */
int msoa_uttype_same(const char *a, const char *b);

#endif /* MSOA_UTTYPE_LOGIC_H */
