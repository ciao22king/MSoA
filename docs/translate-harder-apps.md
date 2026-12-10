# Translating hard apps to old macOS

MSoA copies an app, lowers its minimum system version, and re-signs the
copy. The copy still runs on the same Mac. Some apps refuse to start.
This file lists the real blockers and what MSoA can do.

The rule that decides everything: MSoA can remove code protections on
its own copy and re-sign it. MSoA cannot add a system API that the old
macOS does not have. If the app calls a missing API, it crashes.

## Hardened runtime

The hardened runtime is a signature flag. It turns on extra sandbox
rules (no unsigned code, no JIT without an entitlement). macOS 10.15
has this feature. An app built for a newer system often carries the
flag.

What MSoA can do: drop the flag (`runtime` option) when it re-signs
the copy. What stays: the app still needs the system APIs it calls.

## Library validation

Library validation is another signature rule. The system loads only
libraries that carry the same team ID as the app. After MSoA re-signs
the copy with a local identity, libraries from the original vendor no
longer match. The app dies on the first plug-in load.

What MSoA can do: re-sign every nested library and helper with the
same local identity, from the inside out. It can also add the
`disable-library-validation` entitlement. What stays: a vendor helper
that checks its own signature still refuses to run.

## Nested XPC services and helper apps

Many apps ship helpers inside the bundle (`Contents/Frameworks`,
`Contents/XPCServices`, helper apps). The system checks each nested
piece when the main app loads it. One piece signed for a newer system
blocks the whole app.

What MSoA can do: find every nested piece, lower its minimum version,
and re-sign from the innermost piece outwards. What stays: a helper
that talks to a new daemon or API still fails.

## App extensions

Extensions (share sheets, Finder sync, widgets) are separate bundles
with their own signature. The system launches them in their own
process. A re-signed main app with an old-signature extension breaks.

What MSoA can do: re-sign each extension with the main app order.
What stays: an extension that needs a newer framework still crashes.

## Swift runtime and weak-linked SwiftUI

Swift apps carry a private Swift runtime. Newer builds link symbols
that only exist in a newer system (`@available` guards aside). SwiftUI
is worse: many views have no fallback on old systems, and weak
linking (`-weak_framework SwiftUI`) only helps if the code checks
availability first.

What MSoA can do: bundle the Swift runtime copy with the app, weak-link
SwiftUI, and lower the deployment target. What stays: any SwiftUI view
or API that needs a newer OS has no replacement.

## arm64-only and x86-only builds

An arm64-only app has no Intel slice. On an Intel Mac it cannot run at
all, and no re-signing fix changes that. The reverse holds for
x86-only apps on Apple silicon (they need Rosetta 2).

What MSoA can do: nothing for the architecture. It can only refuse
early with a clear message. The fix is a universal build from the
vendor.

## Kernel extensions (kexts)

Older VPN and driver apps load a kext. Since macOS 10.15 the system
needs user approval for kexts, and since macOS 11 it prefers system
extensions. A translated copy cannot load a kext on a modern system,
and a kext built for a newer OS will not load on an old one.

What MSoA can do: nothing useful. Report it and skip the driver part.

## Virtualization framework (VM apps)

Apps like Docker Desktop and emulators use the Virtualization
framework. It landed in macOS 11. On macOS 10.15 the framework does
not exist, so the app cannot create a virtual machine at all.

What MSoA can do: nothing. The missing framework is a missing API.

## Metal-required apps

Modern media and game apps use Metal for rendering (Photoshop,
DaVinci Resolve, Blender, Krita canvas). Metal itself exists since
macOS 10.11, but new Metal shader and GPU features land in specific
releases. An app that needs a newer Metal feature crashes or shows a
black window on the old system.

What MSoA can do: keep the Metal paths untouched; there is no OpenGL
fallback to restore. What stays: the crash.

## Other blockers in the catalog

- `jit`: Electron and Chromium renderers need a JIT entitlement after
  the re-sign. MSoA keeps `com.apple.security.cs.allow-jit`.
- `code-resources-hash`: Adobe and LibreOffice seal resources with a
  hash in `_CodeSignature/CodeResources`. Editing a resource breaks
  the seal. MSoA updates the hash file when it re-signs.
- `sparkle-updater`: Sparkle checks the app signature before updates.
  A local re-sign makes updates fail. MSoA tells the user to disable
  auto-update.
- `notarized-strict`: notarization is a ticket stapled to the app.
  Re-signing removes it. Gatekeeper may block the copy until the user
  allows it in Privacy settings.
- `gamecenter-sip`: some games need Game Center, which needs SIP in a
  state an old system may not allow. MSoA cannot change SIP.
- `swift-runtime`, `swiftui-weak-link`: see the Swift section above.

## The limit

MSoA works on the copy only: strip the hardened runtime, turn off
library validation, re-sign nested helpers inside-out, keep needed
entitlements, and update sealed hashes. That is the whole toolbox.

MSoA cannot invent system APIs. If an app needs a framework, a view,
a syscall, or a GPU feature that the old macOS lacks, the copy
crashes. Lowering the version number in the plist does not add the
API. The honest result for such an app is a clear failure message,
not a broken launch.

## Bundled frameworks

### cef-bundle
Chromium Embedded Framework shipped inside the app. A re-sign can break the nested bundle signatures and CEF's own code resources; MSoA re-signs the helpers inside-out, but CEF may still need newer macOS APIs.

### qt-framework
Qt framework shipped inside the app. A re-sign can break the nested Qt bundle signatures; MSoA re-signs them, but Qt may still use macOS APIs newer than the target.

### gtk-framework
GTK framework shipped inside the app. A re-sign can break the nested bundle signatures; MSoA re-signs them, but GTK may still use macOS APIs newer than the target.

### java-runtime
A JVM shipped inside the app. The VM needs executable permissions and may use JIT; MSoA keeps the JIT entitlement, but the JVM may still need newer macOS APIs.

### dotnet-runtime
Mono or .NET shipped inside the app. The runtime needs executable permissions and may use JIT; MSoA keeps the JIT entitlement, but the runtime may still need newer macOS APIs.

### unity-engine
Unity player shipped inside the app. A re-sign can break the nested bundle signatures and Metal requirements; MSoA re-signs them, but Unity may still need newer graphics APIs.

### unreal-engine
Unreal player shipped inside the app. A re-sign can break the nested bundle signatures and Metal requirements; MSoA re-signs them, but Unreal may still need newer graphics APIs.

### rosetta-required
The binary is x86_64 only on an Apple silicon Mac. Rosetta 2 must be installed; MSoA cannot add an arm64 slice, so the app will not run without Rosetta.

### electron
Electron runtime shipped inside the app. A re-sign can break the nested helper signatures and V8 JIT; MSoA re-signs them and keeps JIT, but Electron may still need newer macOS APIs.

### tauri
Tauri runtime shipped inside the app, using WebKit. A re-sign can break the nested bundle signatures; MSoA re-signs them, but Tauri may still need newer macOS APIs.

### flutter
Flutter engine shipped inside the app. A re-sign can break the nested framework signatures; MSoA re-signs them, but Flutter may still need newer macOS APIs.

### python-embedded
A Python runtime shipped inside the app. A re-sign can break the nested framework signatures; MSoA re-signs them, but Python may still need newer macOS APIs.

### adobe-cep
Adobe CEP/CSXS extension runtime shipped inside the app. A re-sign can break the nested extension signatures; MSoA re-signs them, but CEP may still need newer macOS APIs.

### moltenvk
MoltenVK (Vulkan on Metal) shipped inside the app. A re-sign can break the nested library signatures; MSoA re-signs them, but MoltenVK may still need newer graphics APIs.

### webkit-embedded
WebKit.framework shipped inside the app under Contents/Frameworks. A re-sign can break the nested framework signatures; MSoA re-signs them, but WebKit may still need newer macOS APIs.
