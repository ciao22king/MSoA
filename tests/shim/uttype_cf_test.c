/*
 * MSoA compat layer — the UTType C API against real CoreFoundation.
 *
 * Links the compat dylib (uttype.c + uttype_logic.c) and exercises every public
 * function, including the paths that must return a typed NULL rather than
 * crash. Runs on macOS only, because CoreFoundation is what it tests.
 */
#include <CoreFoundation/CoreFoundation.h>

#include <stdio.h>
#include <string.h>

extern const CFStringRef UTTypePNG;
extern const CFStringRef UTTypeImage;
extern const CFStringRef UTTypeData;
extern const CFStringRef UTTypeText;
extern const CFStringRef UTTypeApplication;

extern Boolean UTTypeConformsTo(CFStringRef inUTI, CFStringRef inConformsToUTI);
extern Boolean UTTypeEqual(CFStringRef inUTI1, CFStringRef inUTI2);
extern CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef inTagClass,
                                                         CFStringRef inTag,
                                                         CFStringRef inConformingToUTI);
extern CFArrayRef UTTypeCreateAllIdentifiersForTag(CFStringRef inTagClass,
                                                   CFStringRef inTag,
                                                   CFStringRef inConformingToUTI);
extern CFStringRef UTTypeCopyPreferredTagWithClass(CFStringRef inUTI,
                                                   CFStringRef inTagClass);
extern CFArrayRef UTTypeCopyAllTagsWithClass(CFStringRef inUTI,
                                             CFStringRef inTagClass);
extern Boolean UTTypeIsDeclared(CFStringRef inUTI);
extern Boolean UTTypeIsDynamic(CFStringRef inUTI);
extern CFDictionaryRef UTTypeCopyDeclaration(CFStringRef inUTI);
extern CFURLRef UTTypeCopyDeclaringBundleURL(CFStringRef inUTI);

static int checks = 0;
static int failures = 0;

static void ok(int condition, const char *what) {
  checks++;
  if (!condition) {
    failures++;
    fprintf(stderr, "FAIL: %s\n", what);
  }
}

/* The C string of a CFString, or NULL. */
static const char *text(CFStringRef string, char *buffer, size_t size) {
  if (string == NULL) {
    return NULL;
  }
  if (!CFStringGetCString(string, buffer, (CFIndex)size, kCFStringEncodingUTF8)) {
    return NULL;
  }
  return buffer;
}

static void is_text(CFStringRef string, const char *want, const char *what) {
  char buffer[256];
  const char *got = text(string, buffer, sizeof buffer);
  checks++;
  if (got == NULL || strcmp(got, want) != 0) {
    failures++;
    fprintf(stderr, "FAIL: %s (got %s, want %s)\n", what, got ? got : "NULL", want);
  }
}

static CFStringRef cf(const char *s) {
  return CFStringCreateWithCString(kCFAllocatorDefault, s, kCFStringEncodingUTF8);
}

static const char *const EXT = "public.filename-extension";
static const char *const MIME = "public.mime-type";

int main(void) {
  char buffer[256];
  CFStringRef tag_class;
  CFStringRef tag;
  CFStringRef uti;
  CFArrayRef array;
  CFDictionaryRef declaration;
  CFDictionaryRef tags;
  CFStringRef value;
  CFStringRef extension;
  CFStringRef path;
  CFURLRef url;

  /* the constants are real CFStrings, not code addresses */
  ok(UTTypePNG != NULL, "UTTypePNG is not NULL");
  is_text(UTTypePNG, "public.png", "UTTypePNG is public.png");
  is_text(UTTypeApplication, "com.apple.application", "UTTypeApplication is com.apple.application");

  /* conformance */
  ok(UTTypeConformsTo(UTTypePNG, UTTypeImage), "png conforms to image");
  ok(UTTypeConformsTo(UTTypePNG, UTTypeData), "png conforms to data");
  ok(!UTTypeConformsTo(UTTypeImage, UTTypePNG), "image does not conform to png");
  ok(!UTTypeConformsTo(NULL, UTTypeImage), "NULL conforms to nothing");
  ok(!UTTypeConformsTo(UTTypePNG, NULL), "nothing conforms to NULL");
  ok(!UTTypeConformsTo(NULL, NULL), "NULL conforms to NULL is false, not a crash");

  /* equality */
  uti = cf("PUBLIC.PNG");
  ok(UTTypeEqual(UTTypePNG, uti), "equality ignores case");
  CFRelease(uti);
  ok(!UTTypeEqual(UTTypePNG, UTTypeImage), "different types are not equal");
  ok(!UTTypeEqual(NULL, UTTypePNG), "NULL is not equal to a type");

  /* declared vs dynamic */
  ok(UTTypeIsDeclared(UTTypePNG), "png is declared");
  uti = cf("com.example.not-a-type");
  ok(!UTTypeIsDeclared(uti), "an unknown identifier is not declared");
  ok(!UTTypeIsDynamic(uti), "an unknown identifier is not dynamic");
  CFRelease(uti);
  ok(!UTTypeIsDeclared(NULL), "NULL is not declared");
  ok(!UTTypeIsDynamic(NULL), "NULL is not dynamic");

  /* tags name types */
  tag_class = cf(EXT);
  tag = cf("png");
  uti = UTTypeCreatePreferredIdentifierForTag(tag_class, tag, NULL);
  is_text(uti, "public.png", "png names public.png");
  ok(uti != NULL && !UTTypeIsDynamic(uti), "a known type is not dynamic");
  if (uti != NULL) {
    CFRelease(uti);
  }
  CFRelease(tag);
  tag = cf("jpg");
  uti = UTTypeCreatePreferredIdentifierForTag(tag_class, tag, NULL);
  is_text(uti, "public.jpeg", "jpg names public.jpeg");
  if (uti != NULL) {
    CFRelease(uti);
  }
  uti = UTTypeCreatePreferredIdentifierForTag(tag_class, tag, UTTypeText);
  ok(uti == NULL, "the conformance filter rejects a non-conforming type");
  if (uti != NULL) {
    CFRelease(uti);
  }
  CFRelease(tag);

  tag = cf("msoa-no-such-extension");
  uti = UTTypeCreatePreferredIdentifierForTag(tag_class, tag, NULL);
  ok(uti != NULL, "an unknown tag still names a type");
  ok(uti != NULL && UTTypeIsDynamic(uti), "the invented identifier is dynamic");
  ok(uti != NULL && !UTTypeIsDeclared(uti), "the invented identifier is not declared");
  if (uti != NULL) {
    CFRelease(uti);
  }
  CFRelease(tag);
  CFRelease(tag_class);

  uti = UTTypeCreatePreferredIdentifierForTag(cf("com.example.tag-class"), cf("x"), NULL);
  ok(uti == NULL, "an unknown tag class is the documented NULL");
  if (uti != NULL) {
    CFRelease(uti);
  }

  /* every identifier for a tag */
  tag_class = cf(EXT);
  tag = cf("png");
  array = UTTypeCreateAllIdentifiersForTag(tag_class, tag, NULL);
  ok(array != NULL && CFArrayGetCount(array) >= 1, "png has at least one identifier");
  if (array != NULL && CFArrayGetCount(array) >= 1) {
    is_text((CFStringRef)CFArrayGetValueAtIndex(array, 0), "public.png",
            "the first identifier for png is public.png");
    CFRelease(array);
  }
  ok(UTTypeCreateAllIdentifiersForTag(NULL, tag, NULL) == NULL,
     "an unknown tag class yields NULL, not an empty array");
  CFRelease(tag);
  CFRelease(tag_class);

  /* a type prefers tags */
  tag_class = cf(EXT);
  uti = UTTypeCopyPreferredTagWithClass(UTTypePNG, tag_class);
  is_text(uti, "png", "png prefers the png extension");
  if (uti != NULL) {
    CFRelease(uti);
  }
  CFRelease(tag_class);
  tag_class = cf(MIME);
  uti = UTTypeCopyPreferredTagWithClass(UTTypePNG, tag_class);
  is_text(uti, "image/png", "png prefers image/png");
  if (uti != NULL) {
    CFRelease(uti);
  }
  array = UTTypeCopyAllTagsWithClass(UTTypePNG, tag_class);
  ok(array != NULL && CFArrayGetCount(array) == 1, "png has one MIME tag here");
  if (array != NULL && CFArrayGetCount(array) == 1) {
    is_text((CFStringRef)CFArrayGetValueAtIndex(array, 0), "image/png",
            "the MIME tag is image/png");
    CFRelease(array);
  }
  CFRelease(tag_class);
  tag_class = cf("com.apple.ostype");
  ok(UTTypeCopyPreferredTagWithClass(UTTypePNG, tag_class) == NULL,
     "a class with no tag yields NULL");
  CFRelease(tag_class);
  ok(UTTypeCopyPreferredTagWithClass(NULL, NULL) == NULL, "NULL in, NULL out");

  /* declarations */
  declaration = UTTypeCopyDeclaration(UTTypePNG);
  ok(declaration != NULL, "png has a declaration");
  if (declaration != NULL) {
    value = (CFStringRef)CFDictionaryGetValue(declaration, CFSTR("UTTypeIdentifier"));
    is_text(value, "public.png", "the declaration carries the identifier");
    value = (CFStringRef)CFDictionaryGetValue(declaration, CFSTR("UTTypeConformsTo"));
    is_text(value, "public.image", "the declaration carries the parent");
    tags = (CFDictionaryRef)CFDictionaryGetValue(declaration, CFSTR("UTTypeTagSpecification"));
    ok(tags != NULL && CFGetTypeID(tags) == CFDictionaryGetTypeID(),
       "the declaration carries a tag specification");
    if (tags != NULL) {
      extension = (CFStringRef)CFDictionaryGetValue(tags, CFSTR("public.filename-extension"));
      is_text(extension, "png", "the tag specification carries the extension");
    }
    CFRelease(declaration);
  }
  uti = cf("com.example.not-a-type");
  ok(UTTypeCopyDeclaration(uti) == NULL, "an unknown type has no declaration");
  CFRelease(uti);
  ok(UTTypeCopyDeclaration(NULL) == NULL, "NULL has no declaration");

  /* The declarations store reads the system's CoreTypes.bundle at run time, so
   * public.png names the bundle that declares it. */
  url = UTTypeCopyDeclaringBundleURL(UTTypePNG);
  ok(url != NULL, "png names the bundle that declares it");
  if (url != NULL) {
    path = CFURLCopyFileSystemPath(url, kCFURLPOSIXPathStyle);
    ok(path != NULL && CFStringHasSuffix(path, CFSTR("CoreTypes.bundle")),
       "and that bundle is CoreTypes.bundle");
    if (path != NULL) {
      CFRelease(path);
    }
    CFRelease(url);
  }
  uti = cf("com.example.not-a-type");
  ok(UTTypeCopyDeclaringBundleURL(uti) == NULL,
     "an unknown type has no declaring bundle");
  CFRelease(uti);
  ok(UTTypeCopyDeclaringBundleURL(NULL) == NULL, "NULL has no declaring bundle");

  (void)buffer;
  if (failures == 0) {
    printf("uttype corefoundation: %d checks passed\n", checks);
    return 0;
  }
  printf("uttype corefoundation: %d check(s) failed of %d\n", failures, checks);
  return 1;
}
