/*
 * MSoA compat layer — UniformTypeIdentifiers, the C API.
 *
 * What this replaces: /System/Library/Frameworks/UniformTypeIdentifiers.framework,
 * which macOS 11 introduced. The functions below have existed, with the same
 * names and semantics, in CoreServices/LaunchServices since macOS 10.3, so the
 * API itself is old and documented; what a 10.13 Mac lacks is the dylib the app
 * links against, and the UTType* constants that live there as global objects.
 *
 * This file therefore implements the public API from the documentation and
 * MSoA's own type database (uttype_logic.c). It never calls into Apple's
 * implementation of the framework and ships no Apple code: only CFString,
 * CFArray, CFDictionary and CFURL, which every macOS has.
 *
 * Every function is total: it tolerates NULL, returns false/0 for anything it
 * does not know, and never aborts. An app that asks about a type MSoA has never
 * heard of gets "not declared", "does not conform", or a dynamic identifier —
 * which is exactly what the public API says an unknown type answers.
 *
 * Two documented approximations, both visible in .msoa-shim.json and in the API
 * priority document:
 *   * a dynamic identifier is "dyn." plus a stable FNV-1a hash of the tag, not
 *     Apple's reversible encoding. It compares and round-trips through
 *     UTTypeIsDynamic, which is what callers use it for.
 *   * UTTypeEqual compares the identifiers case-insensitively and does not
 *     implement the dynamic-subset rule.
 */
#include <CoreFoundation/CoreFoundation.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "compat.h"
#include "uttype_logic.h"

/* ------------------------------------------------------------------------- */
/* CF <-> C                                                                  */
/* ------------------------------------------------------------------------- */

static char *msoa_cstring(CFStringRef string) {
  CFIndex length;
  CFIndex size;
  char *buffer;
  if (string == NULL) {
    return NULL;
  }
  length = CFStringGetLength(string);
  size = CFStringGetMaximumSizeForEncoding(length, kCFStringEncodingUTF8) + 1;
  buffer = (char *)malloc((size_t)size);
  if (buffer == NULL) {
    return NULL;
  }
  if (!CFStringGetCString(string, buffer, size, kCFStringEncodingUTF8)) {
    free(buffer);
    return NULL;
  }
  return buffer;
}

static CFStringRef msoa_cfstring(const char *text) {
  if (text == NULL) {
    return NULL;
  }
  return CFStringCreateWithCString(kCFAllocatorDefault, text,
                                   kCFStringEncodingUTF8);
}

/* A stable identifier for a tag nothing declares: "dyn." + FNV-1a of the tag
 * class and the tag. Same input, same identifier, for the life of the process
 * and across launches, which is what code compares. */
static char *msoa_dynamic_identifier(const char *tag_class, const char *tag) {
  unsigned long hash = 2166136261UL;
  const char *parts[2];
  size_t i;
  char *out = (char *)malloc(24);
  if (out == NULL) {
    return NULL;
  }
  parts[0] = tag_class;
  parts[1] = tag;
  for (i = 0; i < 2; i++) {
    const char *p = parts[i];
    while (p != NULL && *p) {
      hash ^= (unsigned long)(unsigned char)*p++;
      hash *= 16777619UL;
    }
  }
  snprintf(out, 24, "dyn.%08lx", hash & 0xffffffffUL);
  return out;
}

/* ------------------------------------------------------------------------- */
/* the public C API                                                          */
/* ------------------------------------------------------------------------- */

Boolean UTTypeConformsTo(CFStringRef inUTI, CFStringRef inConformsToUTI) {
  char *uti;
  char *target;
  int answer = 0;

  MSOAG_TRACE(MSOAG_UTTYPE_LIBRARY, "UTTypeConformsTo");
  uti = msoa_cstring(inUTI);
  target = msoa_cstring(inConformsToUTI);
  if (uti != NULL && target != NULL) {
    answer = msoa_uttype_conforms(uti, target);
  }
  free(uti);
  free(target);
  return answer ? 1 : 0;
}

Boolean UTTypeEqual(CFStringRef inUTI1, CFStringRef inUTI2) {
  char *a;
  char *b;
  int answer = 0;

  MSOAG_TRACE(MSOAG_UTTYPE_LIBRARY, "UTTypeEqual");
  a = msoa_cstring(inUTI1);
  b = msoa_cstring(inUTI2);
  if (a != NULL && b != NULL) {
    answer = msoa_uttype_same(a, b);
  }
  free(a);
  free(b);
  return answer ? 1 : 0;
}

CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef inTagClass,
                                                  CFStringRef inTag,
                                                  CFStringRef inConformingToUTI) {
  char *tag_class;
  char *tag;
  char *conform_to;
  const char *identifier;
  CFStringRef result = NULL;

  MSOAG_TRACE(MSOAG_UTTYPE_LIBRARY, "UTTypeCreatePreferredIdentifierForTag");
  tag_class = msoa_cstring(inTagClass);
  tag = msoa_cstring(inTag);
  conform_to = msoa_cstring(inConformingToUTI);
  if (tag_class == NULL || tag == NULL) {
    free(tag_class);
    free(tag);
    free(conform_to);
    return NULL;
  }
  if (!msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_FILENAME_EXTENSION) &&
      !msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_MIME_TYPE) &&
      !msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_NSPBOARD_TYPE) &&
      !msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_OSTYPE)) {
    /* The documentation's one NULL: a tag class nobody knows. */
    free(tag_class);
    free(tag);
    free(conform_to);
    return NULL;
  }
  identifier = msoa_uttype_from_tag(tag_class, tag, conform_to);
  if (identifier != NULL) {
    result = msoa_cfstring(identifier);
  } else if (conform_to == NULL) {
    /* An unknown tag still names a type: the API answers with a dynamic one. */
    char *dynamic = msoa_dynamic_identifier(tag_class, tag);
    if (dynamic != NULL) {
      result = msoa_cfstring(dynamic);
      free(dynamic);
    }
  }
  /* With a conformance filter the answer is different: an identifier returned
   * here must conform to inConformingToUTI, and a dynamic identifier conforms to
   * nothing. So when no declared type fits, the documented answer is NULL —
   * inventing one would break the caller's promise, not keep it. */
  free(tag_class);
  free(tag);
  free(conform_to);
  return result;
}

CFArrayRef UTTypeCreateAllIdentifiersForTag(CFStringRef inTagClass,
                                            CFStringRef inTag,
                                            CFStringRef inConformingToUTI) {
  char *tag_class;
  char *tag;
  char *conform_to;
  CFMutableArrayRef array = NULL;
  size_t i;

  MSOAG_TRACE(MSOAG_UTTYPE_LIBRARY, "UTTypeCreateAllIdentifiersForTag");
  tag_class = msoa_cstring(inTagClass);
  tag = msoa_cstring(inTag);
  conform_to = msoa_cstring(inConformingToUTI);
  if (tag_class == NULL || tag == NULL) {
    free(tag_class);
    free(tag);
    free(conform_to);
    return NULL;
  }
  array = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
  if (array == NULL) {
    free(tag_class);
    free(tag);
    free(conform_to);
    return NULL;
  }
  for (i = 0; i < msoa_uttype_count(); i++) {
    const MSOAUtTypeEntry *entry = msoa_uttype_at(i);
    int matches = 0;
    if (entry == NULL) {
      continue;
    }
    if (msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_FILENAME_EXTENSION) &&
        entry->extension != NULL && msoa_uttype_same(entry->extension, tag)) {
      matches = 1;
    } else if (msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_MIME_TYPE) &&
               entry->mime != NULL && msoa_uttype_same(entry->mime, tag)) {
      matches = 1;
    }
    if (!matches) {
      continue;
    }
    if (conform_to != NULL && !msoa_uttype_conforms(entry->identifier, conform_to)) {
      continue;
    }
    {
      CFStringRef identifier = msoa_cfstring(entry->identifier);
      if (identifier != NULL) {
        CFArrayAppendValue(array, identifier);
        CFRelease(identifier);
      }
    }
  }
  free(tag_class);
  free(tag);
  free(conform_to);
  return array;
}

CFStringRef UTTypeCopyPreferredTagWithClass(CFStringRef inUTI,
                                            CFStringRef inTagClass) {
  char *uti;
  char *tag_class;
  const char *tag;
  CFStringRef result = NULL;

  MSOAG_TRACE(MSOAG_UTTYPE_LIBRARY, "UTTypeCopyPreferredTagWithClass");
  uti = msoa_cstring(inUTI);
  tag_class = msoa_cstring(inTagClass);
  if (uti != NULL && tag_class != NULL) {
    tag = msoa_uttype_tag(uti, tag_class);
    if (tag != NULL) {
      result = msoa_cfstring(tag);
    }
  }
  free(uti);
  free(tag_class);
  return result;
}

CFArrayRef UTTypeCopyAllTagsWithClass(CFStringRef inUTI, CFStringRef inTagClass) {
  char *uti;
  char *tag_class;
  const char *tag;
  CFMutableArrayRef array;
  CFStringRef value;

  MSOAG_TRACE(MSOAG_UTTYPE_LIBRARY, "UTTypeCopyAllTagsWithClass");
  uti = msoa_cstring(inUTI);
  tag_class = msoa_cstring(inTagClass);
  if (uti == NULL || tag_class == NULL) {
    free(uti);
    free(tag_class);
    return NULL;
  }
  array = CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
  if (array == NULL) {
    free(uti);
    free(tag_class);
    return NULL;
  }
  tag = msoa_uttype_tag(uti, tag_class);
  if (tag != NULL) {
    value = msoa_cfstring(tag);
    if (value != NULL) {
      CFArrayAppendValue(array, value);
      CFRelease(value);
    }
  }
  free(uti);
  free(tag_class);
  return array;
}

Boolean UTTypeIsDeclared(CFStringRef inUTI) {
  char *uti;
  int answer = 0;

  MSOAG_TRACE(MSOAG_UTTYPE_LIBRARY, "UTTypeIsDeclared");
  uti = msoa_cstring(inUTI);
  if (uti != NULL) {
    answer = msoa_uttype_is_declared(uti);
  }
  free(uti);
  return answer ? 1 : 0;
}

Boolean UTTypeIsDynamic(CFStringRef inUTI) {
  char *uti;
  int answer = 0;

  MSOAG_TRACE(MSOAG_UTTYPE_LIBRARY, "UTTypeIsDynamic");
  uti = msoa_cstring(inUTI);
  if (uti != NULL) {
    answer = msoa_uttype_is_dynamic(uti);
  }
  free(uti);
  return answer ? 1 : 0;
}

CFDictionaryRef UTTypeCopyDeclaration(CFStringRef inUTI) {
  char *uti;
  const MSOAUtTypeEntry *entry;
  CFMutableDictionaryRef declaration;
  CFStringRef identifier;
  CFStringRef description;
  CFMutableDictionaryRef tags;
  CFStringRef tag;

  MSOAG_TRACE(MSOAG_UTTYPE_LIBRARY, "UTTypeCopyDeclaration");
  uti = msoa_cstring(inUTI);
  if (uti == NULL) {
    return NULL;
  }
  entry = msoa_uttype_lookup(uti);
  free(uti);
  if (entry == NULL) {
    return NULL;
  }

  declaration =
      CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                &kCFTypeDictionaryKeyCallBacks,
                                &kCFTypeDictionaryValueCallBacks);
  if (declaration == NULL) {
    return NULL;
  }
  identifier = msoa_cfstring(entry->identifier);
  if (identifier != NULL) {
    CFDictionarySetValue(declaration, CFSTR("UTTypeIdentifier"), identifier);
    CFRelease(identifier);
  }
  if (entry->parent != NULL) {
    CFStringRef parent = msoa_cfstring(entry->parent);
    if (parent != NULL) {
      CFDictionarySetValue(declaration, CFSTR("UTTypeConformsTo"), parent);
      CFRelease(parent);
    }
  }
  if (entry->description != NULL) {
    description = msoa_cfstring(entry->description);
    if (description != NULL) {
      CFDictionarySetValue(declaration, CFSTR("UTTypeDescription"), description);
      CFRelease(description);
    }
  }
  tags = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                   &kCFTypeDictionaryKeyCallBacks,
                                   &kCFTypeDictionaryValueCallBacks);
  if (tags != NULL) {
    if (entry->extension != NULL) {
      tag = msoa_cfstring(entry->extension);
      if (tag != NULL) {
        CFDictionarySetValue(tags, CFSTR("public.filename-extension"), tag);
        CFRelease(tag);
      }
    }
    if (entry->mime != NULL) {
      tag = msoa_cfstring(entry->mime);
      if (tag != NULL) {
        CFDictionarySetValue(tags, CFSTR("public.mime-type"), tag);
        CFRelease(tag);
      }
    }
    CFDictionarySetValue(declaration, CFSTR("UTTypeTagSpecification"), tags);
    CFRelease(tags);
  }
  return declaration;
}

/* MSoA does not read anybody's Info.plist, so there is no declaring bundle.
 * The documentation allows NULL, and NULL is a typed answer, not a crash. */
CFURLRef UTTypeCopyDeclaringBundleURL(CFStringRef inUTI) {
  MSOAG_TRACE(MSOAG_UTTYPE_LIBRARY, "UTTypeCopyDeclaringBundleURL");
  (void)inUTI;
  return NULL;
}

/* ------------------------------------------------------------------------- */
/* the constants                                                             */
/* ------------------------------------------------------------------------- */
/*
 * The framework exports these as global CFStringRef objects, so the app loads
 * the symbol's *address* and reads a pointer out of it. A generated function
 * stub would hand it a code address instead — which is why the shim records
 * these as data, and why they are variables here, initialized with a constant
 * CFString the compiler emits.
 */
const CFStringRef UTTypeItem = CFSTR("public.item");
const CFStringRef UTTypeData = CFSTR("public.data");
const CFStringRef UTTypeContent = CFSTR("public.content");
const CFStringRef UTTypeText = CFSTR("public.text");
const CFStringRef UTTypePlainText = CFSTR("public.plain-text");
const CFStringRef UTTypeUTF8PlainText = CFSTR("public.utf8-plain-text");
const CFStringRef UTTypeUTF16PlainText = CFSTR("public.utf16-plain-text");
const CFStringRef UTTypeHTML = CFSTR("public.html");
const CFStringRef UTTypeXML = CFSTR("public.xml");
const CFStringRef UTTypeJSON = CFSTR("public.json");
const CFStringRef UTTypeYAML = CFSTR("public.yaml");
const CFStringRef UTTypeRTF = CFSTR("public.rtf");
const CFStringRef UTTypeVCard = CFSTR("public.vcard");
const CFStringRef UTTypeCommaSeparatedText =
    CFSTR("public.comma-separated-values-text");
const CFStringRef UTTypeTabSeparatedText =
    CFSTR("public.tab-separated-values-text");
const CFStringRef UTTypeSourceCode = CFSTR("public.source-code");
const CFStringRef UTTypeCSource = CFSTR("public.c-source");
const CFStringRef UTTypeShellScript = CFSTR("public.shell-script");
const CFStringRef UTTypeLog = CFSTR("public.log");
const CFStringRef UTTypeURL = CFSTR("public.url");
const CFStringRef UTTypeFileURL = CFSTR("public.file-url");
const CFStringRef UTTypeImage = CFSTR("public.image");
const CFStringRef UTTypePNG = CFSTR("public.png");
const CFStringRef UTTypeJPEG = CFSTR("public.jpeg");
const CFStringRef UTTypeTIFF = CFSTR("public.tiff");
const CFStringRef UTTypeGIF = CFSTR("public.gif");
const CFStringRef UTTypeHEIC = CFSTR("public.heic");
const CFStringRef UTTypeHEIF = CFSTR("public.heif");
const CFStringRef UTTypeSVG = CFSTR("public.svg-image");
const CFStringRef UTTypePDF = CFSTR("public.pdf");
const CFStringRef UTTypeAudiovisualContent = CFSTR("public.audiovisual-content");
const CFStringRef UTTypeMovie = CFSTR("public.movie");
const CFStringRef UTTypeVideo = CFSTR("public.video");
const CFStringRef UTTypeAudio = CFSTR("public.audio");
const CFStringRef UTTypeMP3 = CFSTR("public.mp3");
const CFStringRef UTTypeMPEG4Movie = CFSTR("public.mpeg-4");
const CFStringRef UTTypeMPEG4Audio = CFSTR("public.mpeg-4-audio");
const CFStringRef UTTypeAIFF = CFSTR("public.aiff-audio");
const CFStringRef UTTypeWAV = CFSTR("public.wav-audio");
const CFStringRef UTTypeArchive = CFSTR("public.archive");
const CFStringRef UTTypeZIP = CFSTR("public.zip-archive");
const CFStringRef UTTypeDirectory = CFSTR("public.directory");
const CFStringRef UTTypeFolder = CFSTR("public.folder");
const CFStringRef UTTypeBundle = CFSTR("com.apple.bundle");
const CFStringRef UTTypePackage = CFSTR("com.apple.package");
const CFStringRef UTTypeApplicationBundle = CFSTR("com.apple.application-bundle");
const CFStringRef UTTypeApplication = CFSTR("com.apple.application");
const CFStringRef UTTypeExecutable = CFSTR("public.executable");
const CFStringRef UTTypeUnixExecutable = CFSTR("public.unix-executable");
const CFStringRef UTTypeObjectCode = CFSTR("public.object-code");
const CFStringRef UTTypeDiskImage = CFSTR("public.disk-image");
const CFStringRef UTTypeSymbolicLink = CFSTR("public.symbolic-link");
const CFStringRef UTTypeAliasFile = CFSTR("com.apple.alias-file");
const CFStringRef UTTypePropertyList = CFSTR("com.apple.property-list");
const CFStringRef UTTypeWebArchive = CFSTR("com.apple.webarchive");
const CFStringRef UTTypeFont = CFSTR("public.font");
const CFStringRef UTTypeDatabase = CFSTR("public.database");
