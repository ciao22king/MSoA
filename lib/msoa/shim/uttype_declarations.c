/*
 * MSoA compat layer — the system type declarations, as a plain C store.
 *
 * See uttype_declarations.h. The records are copied because the plist they come
 * from is released straight after reading, and because the tables that point at
 * them live for the life of the process: once stored, a declaration is never
 * moved or freed.
 */
#include "uttype_declarations.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static MSOASystemDeclaration *msoa_decls = NULL;
static size_t msoa_decl_total = 0;
static size_t msoa_decl_capacity = 0;

static char *msoa_decl_copy(const char *text) {
  char *copy;
  size_t length;

  if (text == NULL) {
    return NULL;
  }
  length = strlen(text);
  if (length == 0) {
    return NULL;
  }
  copy = (char *)malloc(length + 1);
  if (copy == NULL) {
    return NULL;
  }
  memcpy(copy, text, length + 1);
  return copy;
}

static int msoa_decl_fold(char c) {
  if (c >= 'A' && c <= 'Z') {
    return c - 'A' + 'a';
  }
  return c;
}

static int msoa_decl_same(const char *a, const char *b) {
  if (a == NULL || b == NULL) {
    return a == b;
  }
  while (*a && *b) {
    if (msoa_decl_fold(*a) != msoa_decl_fold(*b)) {
      return 0;
    }
    a++;
    b++;
  }
  return *a == '\0' && *b == '\0';
}

void msoa_decl_reset(void) {
  size_t i;
  for (i = 0; i < msoa_decl_total; i++) {
    free((void *)msoa_decls[i].identifier);
    free((void *)msoa_decls[i].parents);
    free((void *)msoa_decls[i].extension);
    free((void *)msoa_decls[i].mime);
  }
  free(msoa_decls);
  msoa_decls = NULL;
  msoa_decl_total = 0;
  msoa_decl_capacity = 0;
}

size_t msoa_decl_count(void) { return msoa_decl_total; }

const MSOASystemDeclaration *msoa_decl_at(size_t index) {
  if (index >= msoa_decl_total) {
    return NULL;
  }
  return &msoa_decls[index];
}

const MSOASystemDeclaration *msoa_decl_lookup(const char *identifier) {
  size_t i;
  if (identifier == NULL) {
    return NULL;
  }
  for (i = 0; i < msoa_decl_total; i++) {
    if (msoa_decl_same(msoa_decls[i].identifier, identifier)) {
      return &msoa_decls[i];
    }
  }
  return NULL;
}

int msoa_decl_add(const char *identifier, const char *parents,
                  const char *extension, const char *mime) {
  char *id;
  MSOASystemDeclaration *grown;

  if (identifier == NULL || *identifier == '\0') {
    return 0;
  }
  /* Two bundles can declare the same type; the first one wins, as it does in
   * LaunchServices, so a duplicate is not an error. */
  if (msoa_decl_lookup(identifier) != NULL) {
    return 0;
  }
  if (msoa_decl_total == msoa_decl_capacity) {
    size_t capacity = msoa_decl_capacity == 0 ? 256 : msoa_decl_capacity * 2;
    grown = (MSOASystemDeclaration *)realloc(
        msoa_decls, capacity * sizeof(MSOASystemDeclaration));
    if (grown == NULL) {
      return 0;
    }
    msoa_decls = grown;
    msoa_decl_capacity = capacity;
  }
  id = msoa_decl_copy(identifier);
  if (id == NULL) {
    return 0;
  }
  msoa_decls[msoa_decl_total].identifier = id;
  msoa_decls[msoa_decl_total].parents = msoa_decl_copy(parents);
  msoa_decls[msoa_decl_total].extension = msoa_decl_copy(extension);
  msoa_decls[msoa_decl_total].mime = msoa_decl_copy(mime);
  msoa_decl_total++;
  return 1;
}

int msoa_decl_load_text(const char *text) {
  const char *line;
  int added = 0;

  if (text == NULL) {
    return 0;
  }
  line = text;
  while (*line) {
    const char *end = line;
    char field[4][512];
    size_t fields = 0;
    const char *cursor = line;

    while (*end && *end != '\n') {
      end++;
    }
    /* Four TAB separated fields; anything past the fourth is ignored. */
    field[0][0] = '\0';
    field[1][0] = '\0';
    field[2][0] = '\0';
    field[3][0] = '\0';
    while (cursor <= end && fields < 4) {
      const char *tab = cursor;
      size_t length;
      while (tab < end && *tab != '\t') {
        tab++;
      }
      length = (size_t)(tab - cursor);
      if (length >= sizeof(field[0])) {
        length = sizeof(field[0]) - 1;
      }
      memcpy(field[fields], cursor, length);
      field[fields][length] = '\0';
      fields++;
      cursor = tab + 1;
      if (tab >= end) {
        break;
      }
    }
    if (field[0][0] != '\0' && field[0][0] != '#') {
      added += msoa_decl_add(field[0], field[1][0] ? field[1] : NULL,
                             field[2][0] ? field[2] : NULL,
                             field[3][0] ? field[3] : NULL);
    }
    line = *end ? end + 1 : end;
  }
  return added;
}
