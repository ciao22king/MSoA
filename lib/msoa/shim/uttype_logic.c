/*
 * MSoA compat layer — UniformTypeIdentifiers: the type database.
 *
 * Public identifiers, conformance edges and preferred tags, from Apple's public
 * documentation. See uttype_logic.h for why this is plain C and what it is not.
 */
#include "uttype_logic.h"
#include "compat.h"

#include <string.h>

static const MSOAUtTypeEntry msoa_uttypes[] = {
    /* identifier, parent, preferred extension, preferred MIME type, description */
    {"public.item", NULL, NULL, NULL, "Item"},
    {"public.data", "public.item", NULL, NULL, "Data"},
    {"public.content", "public.item", NULL, NULL, "Content"},
    {"public.text", "public.data", NULL, NULL, "Text"},
    {"public.plain-text", "public.text", "txt", "text/plain", "Plain text"},
    {"public.utf8-plain-text", "public.plain-text", "txt", "text/plain", "UTF-8 text"},
    {"public.utf16-plain-text", "public.plain-text", NULL, NULL, "UTF-16 text"},
    {"public.html", "public.text", "html", "text/html", "HTML"},
    {"public.xml", "public.text", "xml", "application/xml", "XML"},
    {"public.json", "public.text", "json", "application/json", "JSON"},
    {"public.yaml", "public.text", "yaml", "application/yaml", "YAML"},
    {"public.rtf", "public.text", "rtf", "application/rtf", "RTF"},
    {"public.vcard", "public.text", "vcf", "text/vcard", "vCard"},
    {"public.comma-separated-values-text", "public.text", "csv", "text/csv", "CSV"},
    {"public.tab-separated-values-text", "public.text", "tsv",
     "text/tab-separated-values", "TSV"},
    {"public.source-code", "public.plain-text", NULL, NULL, "Source code"},
    {"public.c-source", "public.source-code", "c", "text/x-c", "C source"},
    {"public.shell-script", "public.plain-text", "sh", "application/x-sh",
     "Shell script"},
    {"public.log", "public.plain-text", "log", "text/plain", "Log"},
    {"public.url", "public.data", NULL, NULL, "URL"},
    {"public.file-url", "public.url", NULL, NULL, "File URL"},
    {"public.image", "public.data", NULL, NULL, "Image"},
    {"public.png", "public.image", "png", "image/png", "PNG image"},
    {"public.jpeg", "public.image", "jpeg", "image/jpeg", "JPEG image"},
    {"public.tiff", "public.image", "tiff", "image/tiff", "TIFF image"},
    {"public.gif", "public.image", "gif", "image/gif", "GIF image"},
    {"public.heic", "public.image", "heic", "image/heic", "HEIC image"},
    {"public.heif", "public.image", "heif", "image/heif", "HEIF image"},
    {"public.svg-image", "public.image", "svg", "image/svg+xml", "SVG image"},
    {"public.pdf", "public.data", "pdf", "application/pdf", "PDF document"},
    {"public.audiovisual-content", "public.data", NULL, NULL, "Audiovisual content"},
    {"public.movie", "public.audiovisual-content", "mov", "video/quicktime", "Movie"},
    {"public.video", "public.movie", NULL, NULL, "Video"},
    {"public.audio", "public.audiovisual-content", NULL, NULL, "Audio"},
    {"public.mp3", "public.audio", "mp3", "audio/mpeg", "MP3 audio"},
    {"public.mpeg-4", "public.movie", "mp4", "video/mp4", "MPEG-4 movie"},
    {"public.mpeg-4-audio", "public.audio", "m4a", "audio/mp4", "MPEG-4 audio"},
    {"public.aiff-audio", "public.audio", "aiff", "audio/aiff", "AIFF audio"},
    {"public.wav-audio", "public.audio", "wav", "audio/x-wav", "WAV audio"},
    {"public.archive", "public.data", NULL, NULL, "Archive"},
    {"public.zip-archive", "public.archive", "zip", "application/zip", "ZIP archive"},
    {"public.directory", "public.item", NULL, NULL, "Directory"},
    {"public.folder", "public.directory", NULL, NULL, "Folder"},
    {"com.apple.bundle", "public.directory", NULL, NULL, "Bundle"},
    {"com.apple.package", "com.apple.bundle", NULL, NULL, "Package"},
    {"com.apple.application-bundle", "com.apple.bundle", "app", NULL,
     "Application bundle"},
    {"public.executable", "public.data", NULL, NULL, "Executable"},
    {"public.unix-executable", "public.executable", NULL, NULL, "Unix executable"},
    {"com.apple.executable", "public.executable", NULL, NULL, "Mach-O executable"},
    {"com.apple.application", "com.apple.executable", NULL, NULL, "Application"},
    {"public.object-code", "public.data", NULL, NULL, "Object code"},
    {"public.disk-image", "public.data", "dmg", NULL, "Disk image"},
    {"public.symbolic-link", "public.data", NULL, NULL, "Symbolic link"},
    {"com.apple.alias-file", "public.data", NULL, NULL, "Alias"},
    {"com.apple.property-list", "public.data", "plist", NULL, "Property list"},
    {"com.apple.webarchive", "public.data", "webarchive", NULL, "Web archive"},
    {"public.font", "public.data", "ttf", NULL, "Font"},
    {"public.database", "public.data", NULL, NULL, "Database"},
};

static const size_t msoa_uttype_total =
    sizeof(msoa_uttypes) / sizeof(msoa_uttypes[0]);

/* Tags whose preferred type is not simply the table entry of the same name:
 * "jpg" is the extension everybody writes even though "jpeg" is preferred. */
typedef struct {
  const char *tag_class;
  const char *tag;
  const char *identifier;
} MSOAUtTypeAlias;

static const MSOAUtTypeAlias msoa_aliases[] = {
    {MSOAG_TAG_CLASS_FILENAME_EXTENSION, "jpg", "public.jpeg"},
    {MSOAG_TAG_CLASS_FILENAME_EXTENSION, "jpe", "public.jpeg"},
    {MSOAG_TAG_CLASS_FILENAME_EXTENSION, "tif", "public.tiff"},
    {MSOAG_TAG_CLASS_FILENAME_EXTENSION, "htm", "public.html"},
    {MSOAG_TAG_CLASS_FILENAME_EXTENSION, "m4v", "public.mpeg-4"},
    {MSOAG_TAG_CLASS_FILENAME_EXTENSION, "text", "public.plain-text"},
    {MSOAG_TAG_CLASS_FILENAME_EXTENSION, "dylib", "public.unix-executable"},
    {MSOAG_TAG_CLASS_MIME_TYPE, "image/jpg", "public.jpeg"},
    {MSOAG_TAG_CLASS_MIME_TYPE, "text/xml", "public.xml"},
    {MSOAG_TAG_CLASS_MIME_TYPE, "text/json", "public.json"},
    {MSOAG_TAG_CLASS_MIME_TYPE, "application/x-apple-diskimage", "public.disk-image"},
};

static const size_t msoa_alias_total =
    sizeof(msoa_aliases) / sizeof(msoa_aliases[0]);

static char msoa_uttype_fold(char c) {
  if (c >= 'A' && c <= 'Z') {
    return (char)(c - 'A' + 'a');
  }
  return c;
}

int msoa_uttype_same(const char *a, const char *b) {
  if (a == NULL || b == NULL) {
    return a == b;
  }
  while (*a && *b) {
    if (msoa_uttype_fold(*a) != msoa_uttype_fold(*b)) {
      return 0;
    }
    a++;
    b++;
  }
  return *a == '\0' && *b == '\0';
}

static int msoa_uttype_prefix(const char *text, const char *prefix) {
  if (text == NULL || prefix == NULL) {
    return 0;
  }
  while (*prefix) {
    if (!*text || msoa_uttype_fold(*text) != msoa_uttype_fold(*prefix)) {
      return 0;
    }
    text++;
    prefix++;
  }
  return 1;
}

size_t msoa_uttype_count(void) { return msoa_uttype_total; }

const MSOAUtTypeEntry *msoa_uttype_at(size_t index) {
  if (index >= msoa_uttype_total) {
    return NULL;
  }
  return &msoa_uttypes[index];
}

const MSOAUtTypeEntry *msoa_uttype_lookup(const char *identifier) {
  size_t i;
  if (identifier == NULL) {
    return NULL;
  }
  for (i = 0; i < msoa_uttype_total; i++) {
    if (msoa_uttype_same(msoa_uttypes[i].identifier, identifier)) {
      return &msoa_uttypes[i];
    }
  }
  return NULL;
}

int msoa_uttype_conforms(const char *identifier, const char *target) {
  const MSOAUtTypeEntry *entry;
  int hops = 0;

  if (identifier == NULL || target == NULL) {
    return 0;
  }
  if (msoa_uttype_same(identifier, target)) {
    return 1;
  }
  entry = msoa_uttype_lookup(identifier);
  while (entry != NULL && entry->parent != NULL && hops < 32) {
    if (msoa_uttype_same(entry->parent, target)) {
      return 1;
    }
    entry = msoa_uttype_lookup(entry->parent);
    hops++;
  }
  return 0;
}

int msoa_uttype_is_declared(const char *identifier) {
  return msoa_uttype_lookup(identifier) != NULL;
}

int msoa_uttype_is_dynamic(const char *identifier) {
  return msoa_uttype_prefix(identifier, "dyn.");
}

const char *msoa_uttype_from_tag(const char *tag_class, const char *tag,
                                 const char *conform_to) {
  const char *wanted = tag;
  size_t i;

  if (tag_class == NULL || tag == NULL) {
    return NULL;
  }
  if (msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_FILENAME_EXTENSION) &&
      wanted[0] == '.') {
    wanted++;
  }

  for (i = 0; i < msoa_alias_total; i++) {
    if (!msoa_uttype_same(msoa_aliases[i].tag_class, tag_class) ||
        !msoa_uttype_same(msoa_aliases[i].tag, wanted)) {
      continue;
    }
    if (conform_to == NULL || msoa_uttype_conforms(msoa_aliases[i].identifier,
                                                   conform_to)) {
      return msoa_aliases[i].identifier;
    }
  }

  for (i = 0; i < msoa_uttype_total; i++) {
    const char *candidate = NULL;
    if (msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_FILENAME_EXTENSION) &&
        msoa_uttypes[i].extension != NULL &&
        msoa_uttype_same(msoa_uttypes[i].extension, wanted)) {
      candidate = msoa_uttypes[i].identifier;
    } else if (msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_MIME_TYPE) &&
               msoa_uttypes[i].mime != NULL &&
               msoa_uttype_same(msoa_uttypes[i].mime, wanted)) {
      candidate = msoa_uttypes[i].identifier;
    }
    if (candidate == NULL) {
      continue;
    }
    if (conform_to == NULL || msoa_uttype_conforms(candidate, conform_to)) {
      return candidate;
    }
  }
  return NULL;
}

const char *msoa_uttype_tag(const char *identifier, const char *tag_class) {
  const MSOAUtTypeEntry *entry = msoa_uttype_lookup(identifier);

  if (entry == NULL || tag_class == NULL) {
    return NULL;
  }
  if (msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_FILENAME_EXTENSION)) {
    return entry->extension;
  }
  if (msoa_uttype_same(tag_class, MSOAG_TAG_CLASS_MIME_TYPE)) {
    return entry->mime;
  }
  return NULL;
}
