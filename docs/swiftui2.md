# The SwiftUI2 demo workflow

`.github/workflows/swiftui2.yml` is the only thing that proves the SwiftUI2 module
(the library target `SwiftUI`, built from `swiftui2/Sources/SwiftUI2`) still does
what it claims: compile against a macOS 10.13 deployment target, draw a frame
without a window server, and leave nothing behind that expects a Swift runtime
the old system does not have.

It runs on `macos-15`, with a 20 minute timeout, on pushes to `main` that touch
`swiftui2/**` or the workflow itself, on `workflow_dispatch`, and on pull
requests.

## What the workflow proves

The steps run in this order, and each one is a gate of its own:

1. **Build the Intel slice** — compiles the demo for
   `x86_64-apple-macosx10.13` into a scratch directory of its own
   (`.build-intel`). This proves the sources compile at all when the deployment
   target is 10.13, and it is done first so its output is never lost behind a
   later failure.
2. **Check the Intel slice targets 10.13** — reads the deployment target out of
   the Mach-O load commands and fails unless it is 10.13. This proves the build
   really targeted 10.13 instead of silently inheriting the runner's macOS
   version. The value is read from whichever load command the linker wrote:
   `minos` from `LC_BUILD_VERSION`, or `version` from `LC_VERSION_MIN_MACOSX`.
   It is never read from the `cmdsize` line, which is a size, not a version.
3. **Build the demo** — the ordinary `swift build -c release` for the host
   (arm64). This proves the demo and the library also build natively, which is
   what the snapshot below actually runs.
4. **Bundle the Swift runtime next to the demo** — runs
   `swiftui2/scripts/bundle-runtime.sh` on the arm64 binary, copying the Swift
   dylibs it links against next to it and retargeting the load commands to
   `@rpath`. This proves the binary can carry its own runtime instead of
   depending on `/usr/lib/swift`, which does not exist on 10.13.
5. **Check the bundled runtime and no /usr/lib/swift** — inspects the
   executable and the bundled `libswiftCore.dylib` with `otool -L`. This proves
   that no *strong* reference to `/usr/lib/swift` is left: weak references are
   allowed because dyld tolerates a missing weak library, a strong one would be
   fatal on 10.13.
6. **Snapshot the demo without a window server** — runs the demo with
   `--snapshot demo.png --size 400x300` and requires the printed
   `painted pixels: N` with `N > 0`. This proves the layout and drawing code
   paints real content in a headless process, with no window server involved.
7. **Check the PNG really is 400x300 and holds a drawing** — reads the size back
   with `sips` and the byte count with `stat`. This proves the file on disk is
   the requested image and is not a trivially small, empty one.

## Why 10.13 is checked on an Intel slice

An arm64 macOS binary cannot declare a minimum below 11.0: that is where arm64
macOS starts, and the linker refuses anything older. So the 10.13 claim can only
be demonstrated on an `x86_64` build, which is why the first two steps use
`--triple x86_64-apple-macosx10.13`.

That Intel build uses `--scratch-path .build-intel`, a separate build directory,
so it never overwrites the arm64 build or the runtime bundled next to it. The
snapshot steps then run the arm64 binary, untouched.

## The Swift runtime is not shipped by Xcode any more

Since Xcode 15 the toolchain no longer contains the macOS Swift standard library
for releases older than 10.14.4: `usr/lib/swift/macosx` holds only linking stubs,
because from 10.14.4 on the runtime is part of the OS. A binary that linked
against the real dylibs can therefore not find them anywhere on a modern machine.

`swiftui2/scripts/bundle-runtime.sh` deals with that by looking for the dylibs in
every place they can sensibly be:

- `TOOLCHAIN_DIR`, when it is set and holds `libswiftCore.dylib`;
- the `swiftc` found via `xcrun`, and its `lib/swift/macosx`,
  `lib/swift-5.0/macosx`, `lib/swift-5.5/macosx`;
- the selected developer directory, for the same three layouts;
- every `/Applications/Xcode*.app`;
- every toolchain in `/Library/Developer/Toolchains`;
- `/usr/lib/swift`, for machines that still have the runtime on disk.

It only ever copies macOS dylibs: the same Xcode also carries
`iphonesimulator` and `appletvsimulator` copies, and bundling those would break
the binary. When it finds nothing at all it exits with code **3**.

The workflow treats that exit code as information, not as a build failure: it
records the fact and skips only the bundle assertions, and every other gate (the
Intel build, the 10.13 check, the snapshot, the PNG check) stays hard. That is a
limit of the toolchain, not an error in the build: a toolchain that ships no
back-deployment runtime cannot produce a binary that runs on 10.13, and pretending
otherwise would be worse than saying so. To get a binary that really runs on 10.13
you need the dylibs from an older toolchain, passed in through `TOOLCHAIN_DIR`.

## Writing for 10.13

Three real traps, each with its rule:

- **Opaque return types are 10.15+.** `var body: some View` needs macOS 10.15,
  so on 10.13 the body is written as `AnyView` (or as a concrete view type).
- **`Identifiable` is 10.15+.** `ForEach` over a collection of `Identifiable`
  elements cannot be used, so iterate a `Range<Int>` or a collection of
  `Hashable` values instead.
- **`ViewBuilder` and `ConditionalContent` need `import CoreGraphics`.** Their
  signatures use `CGSize`/`CGRect`, so a file that only writes views still has
  to import the framework that declares them.

## Running it yourself

The same four things the workflow does, by hand:

```sh
cd swiftui2
swift build -c release --disable-sandbox --triple x86_64-apple-macosx10.13 --scratch-path .build-intel
swift build -c release --disable-sandbox
bash scripts/bundle-runtime.sh "$(swift build -c release --disable-sandbox --show-bin-path)/SwiftUI2Demo"
"$(swift build -c release --disable-sandbox --show-bin-path)/SwiftUI2Demo" --snapshot demo.png --size 400x300
```

The first command builds the Intel slice that the 10.13 check inspects; the
second builds the demo for the host; the third bundles the Swift runtime next to
it (exit code 3 means this toolchain has none, which is expected on Xcode 15+
unless you point `TOOLCHAIN_DIR` at an older one); the last writes `demo.png`
and prints `snapshot: 400x300, painted pixels: N`.
