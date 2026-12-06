# Which missing APIs to rebuild first

`msoa shim` stands in for a system library a Mac does not have. Until now the
stand-in exported every symbol the app asked for as a NULL stub. That is enough
to get past dyld, and nothing more.

This document is the measurement that decides which of those symbols deserve a
real implementation, and the record of the ones that now have one. It is not a
wish list: every number below comes from undefined symbols in real binaries.

- [How the ranking was made](#how-the-ranking-was-made)
- [The ranking](#the-ranking)
- [What "rebuildable" means here](#what-rebuildable-means-here)
- [UniformTypeIdentifiers: the API that got rebuilt](#uniformtypeidentifiers-the-api-that-got-rebuilt)
- [What still returns NULL, and why](#what-still-returns-null-and-why)
- [Adding the next API](#adding-the-next-api)

## How the ranking was made

Three fields per binary, all from the public Command Line Tools (and, for the
survey run that produced the committed numbers, from LIEF on a Linux host
reading the same dyld binding records):

| Field | Tool | What it gives |
| --- | --- | --- |
| libraries | `otool -L` | every install name the binary loads |
| symbol → library | `nm -m` | `(undefined) external _UTTypePNG (from UniformTypeIdentifiers)` |
| deployment target | `otool -l` | `LC_BUILD_VERSION` minos |

`nm -u` is not enough on its own: it lists the undefined names and drops the
`(from …)` clause, so it cannot say which framework an app is missing. The
attribution matters more than the name — the same symbol name can come from two
libraries, and the shim must not shadow a library this Mac actually has.

A framework counts as *gated* when the Mac does not have it at all, or when it
first shipped after the baseline (10.13). That second clause is why SwiftUI,
Combine and CryptoKit appear at all: they exist on 10.15+, not on 10.13.

The ordering is by **references**, with two things read alongside it:

- **distinct** — the same symbol repeated across an app's binaries is one thing
  to implement, not ten.
- **kind** — `swift`, `c`, or `objc-class`. This decides whether a rebuild is
  possible at all, and it is the column that changes the outcome.

Reproduce it on the Mac you care about:

```sh
tools/shim-survey.sh --target 10.13 /Applications/SomeApp.app
tools/shim-survey.sh --target 10.13 ~/Downloads/*.app
```

## The ranking

Corpus: 8 open-source apps, 8 builds (Plash 2.10.1, 2.12.1 and 2.16.0 are three
separate builds of the same app), 23 Mach-O images with attributed symbols. Raw
rows in [`data/shim/survey.tsv`](../data/shim/survey.tsv).

| # | Framework | Introduced | References | Distinct | Builds | Apps | Kind | Rebuild? |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | SwiftUI | 10.15 | 3418 | 3418 | 6 | 4 | swift | no |
| 2 | Combine | 10.15 | 403 | 403 | 6 | 4 | swift | no |
| 3 | AppIntents | 13.0 | 274 | 274 | 2 | 2 | swift | no |
| 4 | SwiftData | 14.0 | 59 | 59 | 1 | 1 | swift | no |
| 5 | CryptoKit | 10.15 | 21 | 21 | 3 | 1 | swift | no |
| 6 | **UniformTypeIdentifiers** | 11.0 | 18 | **6** | 6 | 2 | **c** | **yes** |
| 7 | ScreenCaptureKit | 12.3 | 1 | 1 | 1 | 1 | objc-class | already typed |

Frequency alone says SwiftUI, and frequency alone is the wrong answer: 96% of
the references are Swift symbols, and no C shim can produce a Swift value.
UniformTypeIdentifiers has 18 references — 0.4% of the total — and is the only
row where a rebuild is both possible and worth doing, because it is 100% C and
the whole API is documented.

## What "rebuildable" means here

The shim compiles C into a dylib that takes over the missing library's install
name. "Rebuilt" means that dylib answers with a value the caller can use, not
with NULL:

1. **The ABI is right.** A function is exported as a function; a constant is
   exported as a data object of the right size. This is where the old generic
   stub was wrong for UniformTypeIdentifiers — the three symbols an app loads
   there are `const CFStringRef` globals, and the stub exported *functions* with
   those names, so the app dereferenced a code address as a pointer.
2. **The behaviour is the documented one,** implemented from public headers and
   public documentation.
3. **Unknown stays unknown, typed.** A type MSoA has never heard of answers
   "not declared", "does not conform", or a dynamic identifier — never a crash.

What is out of reach, and why:

- **Swift frameworks.** The symbols are mangled (`_$s7SwiftUI4ViewP…`) and name
  protocol requirements and type metadata, not C functions. Exporting a symbol
  with that name from C gives the runtime a pointer where it expects a witness
  table entry or a metadata accessor; the process dies in the Swift runtime
  instead of degrading. Rebuilding these would need the Swift ABI, the framework
  module interfaces, and a Swift toolchain in the shim — out of scope for a
  C-only, 10.13-compatible layer. They stay NULL stubs.
- **Objective-C classes with behaviour.** A class symbol is a class object, so
  the generic stub already answers it with an empty root class — the right
  symbol, the wrong object: the first message is an unrecognized selector. What
  can be rebuilt is the *documented query surface* of a class whose answer is
  data (ScreenCaptureKit's three content queries). What cannot be rebuilt is the
  behaviour inside it — Apple's capture pipeline, not a data table.
- **Anything where the answer is a live object graph.** `UTTypeCopyDeclaration`
  is a dictionary built from a type table, which is data. A function that returns
  a capture session is not.

## UniformTypeIdentifiers: the API that got rebuilt

What the two surveyed apps actually load: `_UTTypePNG`, `_UTTypeApplication`,
`_UTTypeBundle` — three globals. What that implies: an app that checks "is this
file an image" would have compared a NULL against a type, silently answered
"no", and carried on. With the compat layer it gets `public.png`, and
`UTTypeConformsTo(UTTypePNG, UTTypeImage)` answers true.

The implementation is MSoA's own, from the public reference documentation:

- [`lib/msoa/shim/uttype_logic.c`](../lib/msoa/shim/uttype_logic.c) — the
  type table (identifier, parent, preferred extension, preferred MIME type,
  description), tag aliases (`jpg`, `htm`, `tif`, …), conformance walk, and
  dynamic-identifier detection. Plain C, no Apple dependency, tested on Linux.
- [`lib/msoa/shim/uttype.c`](../lib/msoa/shim/uttype.c) — the CoreFoundation
  face: every function converts to and from `CFStringRef`, and the constants are
  defined as `const CFStringRef` objects.
- [`lib/msoa/shim/registry.tsv`](../lib/msoa/shim/registry.tsv) — the central
  registry that tells the generator which symbols are functions, which are data,
  and which prefix rule covers the constants it does not name.

### The functions

Signatures are the public ones (CoreServices `UTCoreTypes.h`; the same API, with
the same names, is what UniformTypeIdentifiers exports). "Degrades to" is what
the app gets for a type or tag MSoA does not know — never a crash, never an
abort.

| Function | Returns | Degrades to | Test |
| --- | --- | --- | --- |
| `Boolean UTTypeConformsTo(CFStringRef, CFStringRef)` | true when the first is the second or descends from it | `false` | `logic: png conforms to image`, `cf: NULL conforms to nothing` |
| `Boolean UTTypeEqual(CFStringRef, CFStringRef)` | identifier equality, case-insensitive | `false` | `logic: conformance ignores case`, `cf: equality ignores case` |
| `CFStringRef UTTypeCreatePreferredIdentifierForTag(class, tag, conformingTo)` | +1 identifier for the tag | a `dyn.` identifier for an unknown tag; `NULL` for an unknown tag class, and `NULL` when `conformingTo` is given and no declared type fits it | `logic: png names public.png`, `cf: the invented identifier is dynamic`, `cf: the conformance filter rejects a non-conforming type` |
| `CFArrayRef UTTypeCreateAllIdentifiersForTag(class, tag, conformingTo)` | +1 array of every matching identifier | empty array; `NULL` for an unknown tag class | `cf: png has at least one identifier` |
| `CFStringRef UTTypeCopyPreferredTagWithClass(UTI, class)` | +1 preferred tag | `NULL` when the type has no tag in that class | `logic: png prefers image/png`, `cf: a class with no tag yields NULL` |
| `CFArrayRef UTTypeCopyAllTagsWithClass(UTI, class)` | +1 array (zero or one here) | empty array | `cf: png has one MIME tag here` |
| `Boolean UTTypeIsDeclared(CFStringRef)` | true for a type in the table | `false` | `logic: an unknown type is not declared` |
| `Boolean UTTypeIsDynamic(CFStringRef)` | true for a `dyn.` identifier | `false` | `logic: the dyn. prefix ignores case` |
| `CFDictionaryRef UTTypeCopyDeclaration(CFStringRef)` | +1 dictionary: identifier, `UTTypeConformsTo`, description, tag specification | `NULL` for an unknown type | `cf: the declaration carries the identifier` |
| `CFURLRef UTTypeCopyDeclaringBundleURL(CFStringRef)` | the bundle that declared the type | always `NULL`: MSoA reads no `Info.plist` | `cf: there is no declaring bundle` |

Two documented approximations, both deliberate:

- **Dynamic identifiers** are `dyn.` plus a stable FNV-1a hash of tag class and
  tag, not Apple's reversible encoding. Code compares them and asks
  `UTTypeIsDynamic`; both work. The hash is stable across launches.
- **`UTTypeEqual`** compares identifiers and does not implement the
  dynamic-subset rule.

### The constants

57 `UTType*` constants, from `public.item` down to `public.database`, are
exported as `const CFStringRef` objects holding the documented identifier. Any
other `UTType*` symbol the app asks for — a constant newer than this table — is
emitted as 8 zero bytes by the registry's prefix rule, which is a typed NULL
rather than a code address. That rule is what makes the next macOS release's
constant safe to run into.

### The tests

| Where | What it proves |
| --- | --- |
| [`tests/shim/uttype_logic_test.c`](../tests/shim/uttype_logic_test.c) | the table and its logic, on any host: 2101 assertions, no CoreFoundation |
| [`tests/shim/uttype_cf_test.c`](../tests/shim/uttype_cf_test.c) | the same API through real `CFString`/`CFArray`/`CFDictionary`, including NULL tolerance |
| [`tests/shim/build-fixture.sh`](../tests/shim/build-fixture.sh) | an app that links a framework no Mac has, and uses the API |
| [`tests/shim-api.sh`](../tests/shim-api.sh) | all of it, plus the end-to-end launch on macOS: the app prints `png=public.png`, `conforms=1`, `preferred=public.jpeg`, `dynamic=yes` |
| [`tests/smoke.sh`](../tests/smoke.sh) | the generator with stubbed tools: a rebuilt function is not emitted as a stub, an unknown constant is zeroed data, and the manifest separates the two |

Degradation, concretely: nothing in this API can abort. An app that asks about
a type outside the table gets the same answers it would get for a type nobody
declared, which is a state every document-based app already handles.

## ScreenCaptureKit: the class that could be answered

One symbol, `_OBJC_CLASS_$_SCShareableContent`, in one of the eight surveyed
apps. A class symbol is a class object, and the generator already answered it:
the stand-in dylib exports an empty root class, which is a typed answer and the
wrong object. The app's first message — `+getShareableContentWithCompletionHandler:`
— is an unrecognized selector, which is a crash, not a degradation. That is the
one outcome this layer exists to prevent, so the type moved from `stub` to a
compat source.

[`lib/msoa/shim/screencapturekit.m`](../lib/msoa/shim/screencapturekit.m) is
the whole of it: the class with its three documented queries, each calling its
completion handler synchronously with a content object whose `displays`,
`windows` and `applications` are empty arrays and whose error is `nil`.
"Nothing to share" is a state every screen-sharing picker already draws.

| Symbol | Kind | What MSoA answers | Degrades to |
| --- | --- | --- | --- |
| `SCShareableContent` | `objc-class` | the class, with the three queries | an empty content set |
| `+getShareableContentWithCompletionHandler:` | method | handler called once, `(empty, nil)` | — |
| `+getShareableContentExcludingDesktopWindows:onScreenWindowsOnly:completionHandler:` | method | handler called once, `(empty, nil)` | — |
| `+getShareableContentExcludingDesktopWindows:onScreenWindowsOnly:belowWindowWithWindowID:completionHandler:` | method | handler called once, `(empty, nil)` | — |
| `SCDisplay`, `SCWindow`, `SCRunningApplication`, `SCStream` | not listed | generic stub | a typed NULL; the queries never produce one |

Deliberately not rebuilt: capture. `SCStream` is left to the generic stub — a
stream that produces no frame is worse than a NULL the app already checks.

### The tests

| Where | What it proves |
| --- | --- |
| [`tests/shim/build-fixture.sh`](../tests/shim/build-fixture.sh) | a gated app that links a fake ScreenCaptureKit and sends the class one documented query |
| [`tests/shim-api.sh`](../tests/shim-api.sh) | the class is not emitted as a root class, the compat source is compiled with `-fblocks`, and the macOS launch prints `sck: called=1 displays=0 windows=0 error=0` |

## What still returns NULL, and why

| Framework | Symbols | Why it stays a NULL stub |
| --- | --- | --- |
| SwiftUI | 3418 | Swift ABI: mangled symbols name protocol requirements and type metadata. A C stub cannot produce a `View`. |
| Combine | 403 | Swift ABI: publishers and subscribers are Swift types with witness tables. |
| AppIntents | 274 | Swift ABI, and the API is a declaration surface consumed by the system, not callable behaviour. |
| SwiftData | 59 | Swift ABI, plus it needs a persistent store. |
| CryptoKit | 21 | Swift ABI. (The C `CommonCrypto` it wraps is a different API, still present.) |
| ScreenCaptureKit | 1 | Rebuilt (see above). The class and its three content queries are MSoA's; the capture pipeline behind them is not. |
| anything else | — | No implementation in the registry. `msoa scan` says so before the launch. |

A framework MSoA has nothing for is not silent:

```
Gate open, API absent: Charts — no implementation, every symbol returns NULL.
Gate open, API rebuilt: UniformTypeIdentifiers — 3 symbol(s) implemented by MSoA,
the rest of that framework still returns NULL.
```

That line comes from `msoa_shim_api_state`, which plans the bundle the way the
shim would and reports per missing framework, before anything is translated or
launched. It is printed by `msoa scan`.

## Adding the next API

The generator reads the registry; it never learns framework names. To add an
API:

1. Write the implementation in `lib/msoa/shim/<name>.c`, plus a portable
   `<name>_logic.c` if the knowledge can be tested without Apple frameworks. Use
   `compat.h` for the trace hook.
2. Add the symbols to `lib/msoa/shim/registry.tsv`:

   ```
   @source   <name>   <name>.c,<name>_logic.c   CoreFoundation
   Framework <c-name> <name>   function|data    <returns>   <note>
   Framework <prefix> <name>   data-prefix      <returns>   <note>
   ```

3. Add a portable test next to `tests/shim/uttype_logic_test.c` and a line in
   `tests/shim-api.sh`.
4. Nothing else: `msoa shim` picks the source up, compiles it into the stub
   dylib, links the frameworks the registry names, records what it rebuilt in
   `Contents/.msoa-shim.json`, and falls back to NULL stubs if the source does
   not build on the host.

Two boundaries the plan holds. A library counts as missing only when **dyld**
cannot load it: from Big Sur on, the system libraries live in the dyld shared
cache and are not files on disk, so testing for the file would declare Foundation
itself missing and hand it to the stub generator. And each stub dylib compiles
only the sources its own framework needs — one Objective-C class defined by five
dylibs is a runtime hazard, not a shortcut.

One boundary the generator holds: symbols the C runtime provides (`libSystem`,
`libobjc`, `libdyld`, `libdispatch`) are never stubbed, whatever the plan shows.
A stub dylib that defines `malloc` or `printf` shadows them for its own code —
including the rebuilt APIs — and the app dies instead of degrading. `nm -m`
names the library each undefined symbol comes from, and that is what decides it.

The rule that decides whether an API belongs here: **can the answer be computed
from data and documented behaviour?** A type table, a version check, a default
value, a coordinate conversion: yes. Apple's rendering, capture or database
engine: no.
