/*
 * MSoA compat layer — the UniformTypeIdentifiers knowledge, tested on any host.
 *
 * uttype_logic.c has no Apple dependency, so this test runs on Linux CI with
 * plain cc and on macOS with clang. What it pins down is the behaviour the
 * compat layer promises to an app: which identifier a tag names, what conforms
 * to what, and that an unknown type is unknown rather than wrong.
 */
#include <stdio.h>
#include <string.h>

#include "uttype_logic.h"

static int checks = 0;
static int failures = 0;

static void ok(int condition, const char *what) {
  checks++;
  if (!condition) {
    failures++;
    fprintf(stderr, "FAIL: %s\n", what);
  }
}

static void same_string(const char *got, const char *want, const char *what) {
  checks++;
  if (got == NULL || want == NULL) {
    if (got != want) {
      failures++;
      fprintf(stderr, "FAIL: %s (got %s, want %s)\n", what,
              got ? got : "NULL", want ? want : "NULL");
    }
    return;
  }
  if (strcmp(got, want) != 0) {
    failures++;
    fprintf(stderr, "FAIL: %s (got %s, want %s)\n", what, got, want);
  }
}

int main(void) {
  size_t i;
  size_t j;

  /* conformance follows the parent chain */
  ok(msoa_uttype_conforms("public.png", "public.image"), "png conforms to image");
  ok(msoa_uttype_conforms("public.png", "public.data"), "png conforms to data");
  ok(msoa_uttype_conforms("public.png", "public.item"), "png conforms to item");
  ok(msoa_uttype_conforms("public.png", "public.png"), "png conforms to itself");
  ok(msoa_uttype_conforms("PUBLIC.PNG", "Public.Image"), "conformance ignores case");
  ok(!msoa_uttype_conforms("public.png", "public.text"), "png does not conform to text");
  ok(!msoa_uttype_conforms("public.text", "public.png"), "text does not conform to png");
  ok(!msoa_uttype_conforms("com.example.unknown", "public.data"),
     "an unknown type conforms to nothing");
  ok(!msoa_uttype_conforms(NULL, "public.data"), "NULL identifier is false");
  ok(!msoa_uttype_conforms("public.data", NULL), "NULL target is false");
  ok(msoa_uttype_same(NULL, NULL), "two NULLs are the same");
  ok(!msoa_uttype_same(NULL, "public.data"), "NULL and a string differ");

  /* the table itself: unique identifiers, resolvable parents, sane tags */
  ok(msoa_uttype_count() > 40, "the table carries a useful number of types");
  ok(msoa_uttype_at(msoa_uttype_count()) == NULL, "index past the end is NULL");
  for (i = 0; i < msoa_uttype_count(); i++) {
    const MSOAUtTypeEntry *entry = msoa_uttype_at(i);
    ok(entry != NULL && entry->identifier != NULL, "every entry has an identifier");
    if (entry == NULL) {
      continue;
    }
    ok(entry->description != NULL, "every entry has a description");
    if (entry->parent != NULL) {
      ok(msoa_uttype_lookup(entry->parent) != NULL,
         "every parent is a type MSoA knows");
    }
    if (entry->extension != NULL) {
      const char *p = entry->extension;
      ok(*p != '.', "a preferred extension carries no dot");
      for (; *p; p++) {
        ok((*p >= 'a' && *p <= 'z') || (*p >= '0' && *p <= '9'),
           "a preferred extension is lowercase");
      }
      ok(msoa_uttype_from_tag("public.filename-extension", entry->extension, NULL) != NULL,
         "every preferred extension maps back to a type");
    }
    if (entry->mime != NULL) {
      ok(strchr(entry->mime, '/') != NULL, "a preferred MIME type has a slash");
      ok(msoa_uttype_from_tag("public.mime-type", entry->mime, NULL) != NULL,
         "every preferred MIME type maps back to a type");
    }
    for (j = i + 1; j < msoa_uttype_count(); j++) {
      const MSOAUtTypeEntry *other = msoa_uttype_at(j);
      ok(other != NULL && !msoa_uttype_same(entry->identifier, other->identifier),
         "identifiers are unique");
    }
  }

  /* tags name types */
  same_string(msoa_uttype_from_tag("public.filename-extension", "png", NULL),
              "public.png", "png names public.png");
  same_string(msoa_uttype_from_tag("public.filename-extension", ".PNG", NULL),
              "public.png", "a dotted, upper-case extension still names public.png");
  same_string(msoa_uttype_from_tag("public.filename-extension", "jpg", NULL),
              "public.jpeg", "jpg names public.jpeg");
  same_string(msoa_uttype_from_tag("public.mime-type", "image/png", NULL),
              "public.png", "image/png names public.png");
  same_string(msoa_uttype_from_tag("public.mime-type", "image/jpg", NULL),
              "public.jpeg", "image/jpg names public.jpeg");
  same_string(msoa_uttype_from_tag("public.filename-extension", "png", "public.image"),
              "public.png", "the conformance filter keeps a matching type");
  ok(msoa_uttype_from_tag("public.filename-extension", "png", "public.text") == NULL,
     "the conformance filter rejects a non-matching type");
  ok(msoa_uttype_from_tag("public.filename-extension", "qqq", NULL) == NULL,
     "an unknown extension names nothing");
  ok(msoa_uttype_from_tag("public.filename-extension", "txt", NULL) != NULL,
     "txt is a known extension");
  ok(msoa_uttype_from_tag("com.example.class", "png", NULL) == NULL,
     "an unknown tag class names nothing");
  ok(msoa_uttype_from_tag(NULL, "png", NULL) == NULL, "NULL tag class is NULL");
  ok(msoa_uttype_from_tag("public.filename-extension", NULL, NULL) == NULL,
     "NULL tag is NULL");

  /* types prefer tags */
  same_string(msoa_uttype_tag("public.png", "public.filename-extension"), "png",
              "png prefers the png extension");
  same_string(msoa_uttype_tag("public.png", "public.mime-type"), "image/png",
              "png prefers image/png");
  ok(msoa_uttype_tag("public.png", "com.apple.ostype") == NULL,
     "png has no OSType in this table");
  ok(msoa_uttype_tag("com.example.unknown", "public.filename-extension") == NULL,
     "an unknown type has no preferred tag");
  ok(msoa_uttype_tag("public.png", NULL) == NULL, "NULL tag class is NULL");

  /* declared vs dynamic */
  ok(msoa_uttype_is_declared("public.png"), "png is declared");
  ok(!msoa_uttype_is_declared("com.example.unknown"), "an unknown type is not declared");
  ok(!msoa_uttype_is_declared(NULL), "NULL is not declared");
  ok(msoa_uttype_is_dynamic("dyn.abc123"), "a dyn. identifier is dynamic");
  ok(msoa_uttype_is_dynamic("DYN.ABC"), "the dyn. prefix ignores case");
  ok(!msoa_uttype_is_dynamic("public.png"), "a declared type is not dynamic");
  ok(!msoa_uttype_is_dynamic("dynamic.thing"), "the prefix is dyn. exactly");
  ok(!msoa_uttype_is_dynamic(NULL), "NULL is not dynamic");

  ok(msoa_uttype_lookup("com.example.unknown") == NULL, "unknown lookup is NULL");

  if (failures == 0) {
    printf("uttype logic: %d checks passed\n", checks);
    return 0;
  }
  printf("uttype logic: %d check(s) failed of %d\n", failures, checks);
  return 1;
}
