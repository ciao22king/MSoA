# MSoA for macOS

How to install, run and use MSoA on a Mac: every command, every option, the
optimiser, the network layer and what to do when something does not work.

What MSoA is, why it exists and what it deliberately does not do are in the
[main README](README.md). The Windows side has its own guide,
[README-Windows.md](README-Windows.md).

## Requirements

- macOS 10.13 or newer. The code is Bash 3.2 compatible, so it runs on the
  `/bin/bash` that ships with macOS: no Homebrew, Python or Node runtime.
- `perl`, which ships with macOS, for the Mach-O `minos` patcher.
- Command Line Tools for `otool`, `lipo` and `install_name_tool`
  (`xcode-select --install`). Without them MSoA still translates, but skips
  dependency analysis and says so.
- `clang`, from those same Command Line Tools, only for `msoa shim` / `--shim`.
- No sudo, no SIP changes, no root access.

## Install

On macOS:

```sh
curl -fsSL https://raw.githubusercontent.com/ciao22king/MSoA/main/install.sh | bash
```

The installer picks `/usr/local` when it is writable and falls back to
`~/.local`, links `msoa` into `<prefix>/bin` and prints a `PATH` hint if needed.

At the end it asks one question — **train MSoA-0.5B on this Mac?** The optimiser
ships trained (785 parameters, 90.7% held-out accuracy), so *no* is a complete
answer: the published weights are downloaded from
[Hugging Face](https://huggingface.co/Ciao22/MSoA-0.5B), and the copy inside the
installer is kept when there is no network. Answering *y* re-measures
compression on this machine and refits the student, a few minutes with
`python3`. Piped installs (`curl ... | bash`) have no terminal, so they never
stop to ask and never block: they take the trained model.

```sh
./install.sh --no-train          # skip even the question
./install.sh --train             # train here, no question
MSOA_TRAIN=no ./install.sh       # the same, for scripts
```

From a checkout:

```sh
git clone https://github.com/ciao22king/MSoA.git
cd MSoA
./install.sh --prefix "$HOME/.local"
```

Then:

```sh
msoa doctor
```

## Quick start

```sh
# 1. What does this app actually need?
msoa scan ~/Downloads/SomeApp.dmg

# 2. Translate it for this Mac
msoa translate ~/Downloads/SomeApp.dmg

# 3. Launch the translated copy
open ~/Applications/MSoA/SomeApp.app
```

`translate` writes to `~/Applications/MSoA` by default; use `--output DIR` to
choose somewhere else. The original file is never modified.

On Windows the same three steps are `msoa scan`, `msoa compat` and
`msoa install`, with `msoa run` for an unpackaged `.exe` that checks the
version while it runs — see [README-Windows.md](README-Windows.md).

## Commands on macOS

| Command | What it does |
| --- | --- |
| `msoa detect` | Show this Mac's macOS version, codename, architecture, SIP, Rosetta |
| `msoa hardware` | The detected machine and how translation is tuned for it |
| `msoa doctor` | Check every tool MSoA needs (ditto, codesign, hdiutil, otool, PlistBuddy…) |
| `msoa scan <input>` | Read-only compatibility report and a verdict, including whether the app has the hardened runtime and library validation |
| `msoa compat <input>` | What it would exactly take to run here — gate, absent frameworks, missing dylibs — plus the command that does it (`--json` for scripts) |
| `msoa inspect <input>` | Full report: bundles, Mach-O payloads, min OS, SDK, dependencies |
| `msoa translate <input>` | Produce a translated copy |
| `msoa install <input>` | **The whole job in one command**: lower the gates, fetch missing frameworks, optimise for this Mac, install into `/Applications`, drop the installer (`--keep-source` keeps it) and put an icon on the Desktop (`--no-desktop` skips it) |
| `msoa run <input>` | Translate, optimise for this Mac and launch |
| `msoa convert <input> -e <ext>` | Carry the bytes to another container (`zip`, `iso`, `dmg`, `exe`, `app`) on any host; patches nothing |
| `msoa update <app\|name>` | Update an app to its newest version this macOS can run (also `msoa App.app --update`) |
| `msoa update-all` | The same for every app MSoA has translated |
| `msoa sysupdate` | Refresh the compatibility table and adapt the framework packs to this macOS |
| `msoa online` | Check the network MSoA uses: GitHub, the table, the mirror and every app's update feed (`--json` for scripts) |
| `msoa revert <app>` | Undo a translation, restoring the original `Info.plist` files |
| `msoa history` | Past translations and where their reports live |
| `msoa frameworks` | Where MSoA looks for replacement frameworks |
| `msoa plugins` | Third-party steps a translation runs, from `~/.msoa/plugins.tsv` (`plugins check` validates the file) |
| `msoa shim <app>` | Stub the system libraries this macOS lacks so the app starts (`revert-shim` undoes it) |
| `msoa --selfupdate` | Install the newest GitHub release (also `msoa self-update`) |
| `msoa version` | Print the installed version, which is the release tag |
| `msoa uninstall [--purge]` | Remove MSoA |

### translate options

```
--target <version>     Gate the app at this macOS version instead of the current one
--format app|dmg|auto  Rebuild the result as .app or .dmg (default: like the input)
--output, -o <dir>     Where to write the result
--frameworks <dir>     Extra directory with replacement frameworks/dylibs
--fetch / --no-fetch   When a third-party framework is missing: use a build
                       already on this Mac (Homebrew, MacPorts,
                       MSOA_LIBRARY_PATH), else fetch an open-source release,
                       adapt it to this macOS and add it to ~/.msoa/frameworks;
                       if nothing downloads, name the open-source projects to
                       build from (install does this)
--desktop / --no-desktop
                       Put a launcher on the Desktop named "<App> (MSoA).app"
                       that keeps the app's own icon (install does this)
--optimize             Thin universal payloads to this Mac's architecture
                       (install and run do this already)
--no-optimize          Keep universal payloads
--jobs <n>             Signing workers (default: one per core, max 8)
--replace              Delete the original higher-version file once the new
                       artifact exists and verifies
--keep-source          Never delete the original (default for translate/run)
--force, -f            Replace an existing output
--dry-run, -n          Analyse and report, write nothing
--no-sign              Do not re-sign ad-hoc (the app probably will not launch)
--keep-quarantine      Leave the com.apple.quarantine attribute in place
--strict               Fail on unresolved dependencies or a failed signature
--shim                 Stub the system libraries this macOS lacks (see the shim section)
```

### One command does everything

`msoa install` is the everyday path. It lowers both launch gates, fetches the
third-party frameworks the app is missing, optimises the bundle for this Mac,
puts it in `/Applications` (or `~/Applications` when `/Applications` is not
writable), removes the installer and leaves an icon on the Desktop, in one run:

```sh
msoa install ~/Downloads/SomeApp-12.dmg
# -> /Applications/SomeApp.app, optimised for this Mac, installer gone
# -> ~/Desktop/SomeApp (MSoA).app, same icon as the app
```

Missing frameworks are satisfied in four steps, cheapest first. The bundle is
checked first — many packages ship their own — then the Mac itself: Homebrew,
MacPorts, `--frameworks` and `MSOA_LIBRARY_PATH` are searched for a compatible
build, which needs no network at all. Only then is the web used: the project's
GitHub releases first (that is where open-source projects publish ready-made
builds), then a general search. A library is accepted only when it is the right
one with a slice for this Mac; its deployment target is lowered to this macOS,
it is signed ad hoc, put in `~/.msoa/frameworks` and rebound into the app. When
nothing can be downloaded, `install` says so and names the open-source projects
that build the library, or calls it vendor-only so you know a replacement app is
the way forward. `--no-fetch` turns the whole lookup off; `--no-desktop` leaves
the Desktop untouched.

The individual steps stay available when you want to look before you leap:
`msoa scan` first, `msoa translate` with `--optimize` and `--replace` by hand,
or `--no-optimize` to keep universal payloads.

### One artifact at a time

By default the original stays where it is, so a failed translation can never
cost you the download. Pass `--replace` to keep only the translated artifact:

```sh
msoa translate ~/Downloads/SomeApp-12.dmg --replace
# writes ~/Applications/MSoA/SomeApp-macOS-10.15.7.dmg and deletes SomeApp-12.dmg

msoa install ~/Downloads/SomeApp-12.dmg
# writes /Applications/SomeApp.app and deletes SomeApp-12.dmg
```

Replacement happens **after** the new artifact is built and verified, is refused
for system paths, for the output itself, and for anything that contains the
output. It never runs with `--no-sign`, or when the translated bundle fails
`codesign --verify`: in that case the original stays and MSoA says why.
`--keep-source` turns replacement off again.

## MSoA-0.5B — the optimiser

Model card, weights and the measured dataset: [Ciao22/MSoA-0.5B](https://huggingface.co/Ciao22/MSoA-0.5B)
on Hugging Face. `tools/publish-hf.sh` republishes them from this tree.

`msoa optimize` is the part of MSoA that decides instead of asking. Say what you
want, in a command or in a sentence:

```sh
msoa optimize build/
msoa "compress this folder as much as possible"
msoa optimize ~/Downloads/SomeApp.app --goal speed
```

The verb is what activates it: `optimize`, `optimise`, `ai`, `compress`, `slim`,
`shrink`, `reduce`, `speed up`, `make it smaller` — as a command or anywhere in
the sentence. The objective is read from the same words: *speed* for `fast`,
`quick`, `speed up`; *size* for `small`, `smaller`, `compress`, `size`; otherwise
*balanced*.

Then it does five things:

1. **Profiles the payload** — kind, bytes, files, the ratio of printable text in a
   64 KiB stratified sample (sixteen 4 KiB windows spread over the payload, or
   one middle window from sixteen files of a tree), and how well that sample
   already compresses with `gzip -9`. A ratio near 1.0 means it is already
   compressed.
2. **Scores every plan** — store, deflate 1, deflate 6, deflate 9, and bzip2 when
   the local `zip` supports it — with its distilled model, and prints the ranking.
3. **Runs the winner**, without asking twice.
4. **Verifies** the archive with `unzip -t` before calling it done.
5. **Reports** the bytes before and after, the time, and the ratio.

```
MSoA-0.5B
  target         build/
  payload        dir, 124.0 KB, 30 files
  objective      size
  profile        text 1.0000 / gzip 0.1318 / cores 2
  model          student.tsv, 785 parameters, 30 -> 16 -> 16 -> 1

Candidate plans, best first
    5.8097  level 9 bzip2
    4.5250  level 9 deflate
    3.5281  level 6 deflate
    3.1810  level 1 deflate
    1.8775  level 0 store

Packing with the chosen plan
  [ok] wrote /tmp/msoa-ai-out.bGxFdz/ex-optimized.zip
  size           4.4 KB (was 124.0 KB)
  time           6 ms
  verified       unzip -t passed
```

The same payload of random bytes, asked for speed, ranks `store` first and
reports 98% of the original: the model learned that deflate only adds overhead
to data that is already incompressible.

### What actually runs, and what does not

The name is the model card, not a lie told quickly: `data/ai/msoa-0.5b.json`
describes the 0.5B teacher (498,291,200 parameters, 21 layers, 1280 hidden,
32000 vocabulary, SwiGLU + RoPE), the optimisation transcripts it would be
fine-tuned on and the hardware that takes (8×H100, ~60 GPU-hours).

**No 0.5B weights are in this repository**, and the runtime does not pretend to
run them: a 0.5B checkpoint is about a gigabyte, which does not belong in an
install that has to work on macOS 10.13. What ships is the decision distilled
out of it — a 30 → 16 → 16 → 1 tanh network, **785 parameters**, scored by
`lib/msoa/ai/score.awk` in POSIX awk, so it needs no Python, no Node and no
downloads. `tests/ai.sh` proves the awk scorer and the Python trainer pick the
same plan, value by value.

The student is trained, not hand-written:

- `lib/msoa/ai/dataset.py` runs real `zip` at every level on **54 payloads**
  (text, source, binary, skewed, mixed, zero-filled; files and directory trees;
  16 KiB to 4 MiB), measures the bytes it really wrote, and labels each plan
  with the utility of the objective. Time is a **calibrated cost model** — the
  throughput of each plan measured at 4 MiB and scaled linearly — because
  timing a 64 KiB payload measures `zip`'s startup noise, and that made the same
  payload choose different plans on different runs.
- `lib/msoa/ai/train.py` fits the network with RankNet over the measured order,
  plus a target margin and weight decay so the winner's logit does not run to
  the horizon (an unregularised ranker memorised the training payloads).
- The reported number is **5-fold cross-validation by payload**: every group is
  predicted by a model that never saw that payload.

On the shipped dataset: **90.7% of 162 payload/objective groups get exactly the
best plan out-of-fold**, 93.8% within 2% utility, with a mean regret of 0.008.
Fitted on everything (what ships) it is 97.5% exact. The remaining misses are
near-degenerate cases — zero-filled payloads where every deflate level writes
the same 4,200 bytes — where "which is best" is decided by measurement noise
rather than by a rule.

```sh
msoa ai --pull           # download the trained model from Hugging Face
msoa ai --train          # rebuild the dataset from measured runs and retrain
```

### Reading the web when the payload is new

When the model has never seen the kind of thing in front of it, it can go and
read how to do it, using `curl` through MSoA's one network layer (retries,
mirror, cache, offline):

```sh
msoa ai --learn "how to make a dmg smaller"
msoa ai --learn "optimize a zip without recompressing" --fetch
msoa ai -k                     # what it has learned so far
msoa optimize App.app --web    # research while deciding, without leaving a note
```

`--learn` searches DuckDuckGo (HTML, then lite, then Wikipedia's API), parses
the result markup, unwraps the redirects, saves a note in
`~/Library/Application Support/MSoA/ai/knowledge/`, and with `--fetch` also
reads the top page and keeps a text extract. Offline, it says so and falls back
to the built-in knowledge base (`data/ai/recipes.tsv`), which is what gets printed
next to the chosen plan either way.

### How the objective is measured

Both objectives are **log gains**, not fractions of a fixed scale:

| objective | utility |
| --- | --- |
| `size` | `ln(payload / archive) + 0.02 · ln(slowest / this)` |
| `speed` | `ln(slowest / this) + 0.25 · ln(payload / archive)` |
| `balanced` | `0.5 · ln(payload / archive) + 0.5 · ln(slowest / this)` |

The second term is a sanity bound, not a competing objective. At 0.10 (the
first attempt) "size" preferred a 9% larger archive because it was 3 ms faster;
at 0.25 "speed" cannot hand back a 50× larger archive to save milliseconds.

### What it earns: `msoa bench`

The formula above is also the benchmark. `msoa bench` generates twelve payloads
— six shapes, each as one file and as a twenty-file tree — measures every plan
this Mac can run on each of them, and scores the plan the model picks against
the best one measured here:

```
  case         objective chosen     best         bytes        regret
  text-file    size   9 bzip2    9 bzip2      377          0.0000
  source-file  speed  0 store    1 deflate    63282        0.4109
  mixed-file   size   9 deflate  9 deflate    263608       0.0000
  ...
  size      exact 6/12   mean regret 0.0024   mean size +0.2%   worst +2.8%
  speed     exact 6/12   mean regret 0.2006   mean size +136.8%   worst +728.7%
  balanced  exact 5/12   mean regret 0.0954   mean size +24.5%   worst +98.0%
```

`regret` is utility given up against the measured best, so a row is a result and
not a vote: nothing in the table was written down in advance. `--json` prints
the record (payload digest, profile, chosen plan, best plan, bytes, milliseconds
per row), and the Windows build produces the same record for the same bytes —
`tests/bench.sh` fails if the two disagree on a single decision.

The numbers are published, including the parts the model gets wrong:
[`Ciao22/MSoA-bench`](https://huggingface.co/datasets/Ciao22/MSoA-bench). On
this machine `size` is optimal or within 3% everywhere, and `speed` is where it
loses — on `source-file` it stores a payload that `1 deflate` halves, to save a
couple of milliseconds.

### Limits, stated plainly

- The optimiser picks between **container plans** (how the bytes are packed). It
  does not rewrite Mach-O slices: for that, `msoa translate --optimize` and
  `msoa install` already thin universal payloads for this Mac.
- `.dmg` plans (UDZO/ULFO) need `hdiutil` and therefore macOS; on Linux the
  planner still ranks them but `msoa convert` is the tool that writes them.
- The Windows port has the same optimiser (`win/lib/85-ai.ps1`, `msoa optimize`
  / `msoa ai`), the same model file and the same scorer. `msoa bench` runs there
  too, and the test suite compares the plan each build chooses.
- Accuracy is measured on the payload shapes in the dataset. A payload nothing
  like them (a 200 GB sparse disk image) gets a principled guess, which is why
  the ranking is always printed before anything is packed.

## Carrying an app to another OS (`msoa convert`)

`translate` patches an app so it launches here. `convert` does the opposite:
it carries the bytes from one container to another so an artifact built on one
OS opens on the other — a `.dmg` built on Windows, an `.exe` built on a Mac —
and it never patches, lowers or signs anything.

```sh
msoa convert MyApp.app -e dmg       # mountable on a Mac, built anywhere
msoa convert MyApp.app -e exe       # PE32 stub with the payload as a zip overlay
msoa convert setup.exe -e zip       # the payload back out
msoa convert image.iso -e app       # unwrap the bundle inside
msoa convert setup.exe -e app       # a native macOS bundle around it
```

The flag is `-e` (`--to`, `--ext` and `--format` mean the same), the target
is one of `zip`, `iso`, `dmg`, `exe` or `app`, and the payload always travels
as a zip. A `.dmg` made outside macOS is ISO9660 content with a `.dmg`
extension, which is why it mounts on a Mac; an `.exe` made outside Windows is
a minimal valid PE32 with the payload appended as a zip overlay, which any
unzip that ignores the prefix — or `msoa convert app.exe -e zip` — recovers.
`--output DIR` chooses where the wrapper lands, `--force` replaces an existing
one and `--dry-run` prints the plan without writing anything. Unlike every
other command that touches an app, `convert` runs on any host.

The wrappers are made to look native on the system they land on, rather than
like files moved from somewhere else:

- A payload that already is a macOS `.app` is carried as that `.app`.
- Anything else, when you ask for `-e app`, becomes a **real macOS bundle**:
  `Contents/Info.plist` with a bundle identifier and a version, `PkgInfo`, a
  `.icns` icon (`data/AppIcon.icns`) and `Contents/MacOS/launcher`. Finder
  shows an icon and a name, and double-clicking expands `Payload.zip` into
  `~/Library/Application Support/MSoA/Wrappers/<name>` and opens what it
  finds with Launch Services — a `.app`, a `.dmg`, or the single file. If it
  finds a Windows `.exe` it says so with a native alert instead of failing
  silently.
- A payload that already is a single Windows `.exe` is carried **unchanged**,
  so the result is the real executable and runs natively, with no stub in
  front of it. Only a payload with no runnable executable gets the PE32 stub
  and its zip overlay.

That is what makes `msoa convert setup.exe -e app` produce something that
looks and behaves like a Mac app, and `msoa convert MyApp.app -e exe` hand a
Windows user the real program when one is inside.

## Updating apps and packs

Three commands keep a translated library current once it is installed.

```sh
msoa --update "Some App"              # newest version, translated, in place
msoa "/Applications/Some App.app" --update   # the same thing
msoa --update-all                     # every app MSoA has translated
msoa --sysupdate                      # table + framework packs
```

`update` reads the app's own `SUFeedURL` (Sparkle, which most Mac apps publish),
takes the **highest release whose `sparkle:minimumSystemVersion` this macOS
satisfies**, downloads it, translates it and swaps it in. Releases that ask for
a newer macOS are skipped rather than half-translated. With `--check` it reads
the feed and stops: it reports whether something newer exists, downloads
nothing and touches nothing, which is the cheapest way to answer "am I behind?". The new build is prepared
beside the old one and only moved into place after it verifies, so a failed
update leaves the installed app untouched. An app without a feed is reported as
such — MSoA does not guess where a download lives; download it and run
`msoa install`.
`update-all` walks the registry at `~/Library/Application Support/MSoA/apps.tsv`
(everything `install`/`translate` has produced, plus bundles still carrying a
`.msoa-manifest`), continues past an app that fails, and ends with a summary.

`sysupdate` refreshes the framework compatibility table from the MSoA repository
and then walks the framework packs: every library whose deployment target
(`minos`) is newer than this macOS gets its gate lowered with the same patcher
`translate` uses, a backup `*.msoa-orig`, and an ad-hoc signature so the copy
still loads. Libraries without a slice for this Mac are reported, not patched.
It never touches `/System` or Apple's own frameworks — only the packs you put in
`~/.msoa/frameworks` (or pass with `--frameworks`).

`update` and `update-all` accept `--check` (read the feed, install nothing) and
`--dry-run` (show the whole plan); `sysupdate` accepts `--dry-run`.

### The network: one layer, and how to see it

Every request MSoA makes — the GitHub release API, the compatibility table,
Sparkle appcasts, an app's installer — goes through one layer
(`lib/msoa/05-net.sh`) instead of each command calling `curl` its own way:

- **Retries and timeouts.** A connect timeout and a total timeout, with retries,
  so one bad Wi-Fi minute does not fail an update. `MSOA_NET_TIMEOUT` (default
  30s) and `MSOA_NET_RETRIES` (default 2) tune them.
- **A real User-Agent**, because the GitHub API rejects requests without one.
- **An optional GitHub token.** Anonymous API calls are limited to 60 per hour
  per IP, which a shared network or a CI runner can exhaust. Set
  `MSOA_GITHUB_TOKEN` (or `GITHUB_TOKEN`) and the request is authenticated. The
  token is sent as a header and never printed, logged or written down.
- **A mirror.** `raw.githubusercontent.com` content also exists on the jsDelivr
  CDN (`cdn.jsdelivr.net/gh/…`), which is used when the raw host does not
  answer. `MSOA_MIRROR=off` turns that off.
- **A conditional cache.** The compatibility table is fetched with
  `If-None-Match`, so a repeated `msoa sysupdate` costs a `304` instead of a
  download, and the last good copy is used when the network is down
  (`MSOA_CACHE_TTL`, default 300s). Library searches are cached too, for longer
  (`MSOA_SEARCH_TTL`, default one day), so the second app that needs the same
  framework costs no request at all.
- **Offline mode.** `MSOA_OFFLINE=1` makes every request fail immediately and
  honestly instead of stalling.

When something does not arrive, ask the layer what it sees:

```sh
msoa online                 # every endpoint, its status and how long it took
msoa online --strict        # exit 1 if one of them failed (good in a script)
msoa online --json          # schema 1, for a wrapper or a bug report
msoa online --no-feeds      # only the endpoints MSoA itself uses
```

The report covers GitHub's release API, the compatibility table, its CDN
mirror, and the Sparkle feed of every app MSoA has translated — so a feed that
moved is visible before an update fails on it. Nothing is downloaded or changed.

## Versions and releases

The CLI carries no version number. `install.sh` records the release tag it
installed in `<prefix>/share/msoa/VERSION` and `msoa version` reads it; a plain
git checkout has no tag, so it reports `dev`. The number lives where it belongs,
in the GitHub release tag (`v1.2.3`), and nothing is bumped until a release is
published.

```sh
msoa --selfupdate             # install the latest release
msoa --selfupdate --dry-run   # show what would be installed
```

`--selfupdate` asks GitHub for `releases/latest`, compares that tag with the
installed one and reinstalls it through the same `install.sh`. When the
repository has no release yet it falls back to the `main` branch and says so.

## How translation works

`msoa translate` runs a fixed pipeline and logs every step to a report in
`~/Library/Application Support/MSoA/reports`:

1. **Stage the input.** A `.dmg` is mounted read-only with `hdiutil`; `.zip` is
   expanded with `ditto`; `.pkg` is expanded with `pkgutil --expand-full`. The
   app bundle inside is located. A package's `preinstall`/`postinstall` scripts
   are never run and never rewritten: a translation produces an app, not a
   package, so the scripts are copied beside the output as
   `<name>-pkg-scripts/` at the end and listed. Their paths still name the place
   the package itself installs into, which is where the translated app goes too.
2. **Analyse.** `Info.plist`, `LSMinimumSystemVersion`, the executable's
   `LC_BUILD_VERSION` (`minos`/`sdk`), architectures, every Mach-O payload and
   every linked library.
3. **Check the architecture.** A binary with no slice for your Mac cannot be
   translated. On Apple Silicon, x86_64-only apps are accepted when Rosetta 2
   is installed.
4. **Copy.** The bundle is copied with `ditto`, so the original stays untouched.
5. **Lower the gates.** There are two, and both have to go:
   - `LSMinimumSystemVersion`, which LaunchServices checks, is set to your macOS
     version in the main bundle and in every nested bundle (helpers, `.appex`,
     `.xpc`, embedded frameworks); `LSMinimumSystemVersionByArchitecture` is
     removed. The original plist is kept as
     `Contents/Resources/msoa-plists/Contents/Info.plist` (one file per plist,
     under the path it came from), because a loose file in `Contents/` is a
     nested code object codesign refuses to sign.
   - The Mach-O `minos` (deployment target), which dyld checks before running
     anything, is lowered in every executable, dylib and framework with
     `lib/msoa/macho-minos.pl` (32/64-bit, both endiannesses, universal
     binaries). The original values are recorded in
     `Contents/Resources/.msoa-manifest`.

   `msoa revert` restores both.
6. **Repair dependencies.** Third-party libraries the app links but this Mac
   does not have are looked up in the framework packs, copied into
   `Contents/Frameworks`, and the load commands are rewritten with
   `install_name_tool` to point at the copy that travels with the app.
7. **Re-sign, verify, clean up.** Modifying a bundle invalidates its signature,
   so every payload is signed ad-hoc again, from the inside out: the loose
   Mach-O files, then the nested bundles (`*.framework`, `*.appex`, `*.xpc`,
   `*.bundle`, helper `*.app`), then the outer bundle. A framework is signed
   once, as a bundle; its `Versions/<x>` binary and the `Versions/Current`
   symlink are covered by that signature, not by a second one. The entitlements
   and the hardened runtime flag of the old signature are kept
   (`--preserve-metadata`, `--entitlements`, `--options runtime`), because a
   helper that loses them is killed at launch. The quarantine flag is cleared
   and `codesign --verify --deep --strict` confirms the result. When it does not
   verify the command fails: the copy that could not be signed is removed, a
   copy that was already in place comes back, and the app in `/Applications` is
   left as it was. A `codesign` that exits non-zero is reported with the payload
   that failed; it is never dropped. Then the app is registered with
   LaunchServices.
8. **Packaging.** With `--format dmg` — the default when the input is a `.dmg` —
   the translated bundle is rebuilt as `<App>-macOS-<version>.dmg` with
   `hdiutil create -fs HFS+` (LZFSE `ULFO`, `UDZO` fallback), including the
   conventional `/Applications` symlink, and the image is checked with
   `hdiutil verify`.
   With `--replace` the original, higher-version file is deleted only after the
   new artifact exists and verifies, so exactly one artifact is left.

The whole run is summarised in the terminal and in the report file.

### A signature MSoA cannot re-make

Ad-hoc signing is not the vendor's signature. These cases can still fail after a
translation that reports success:

- **Hardened runtime with library validation.** Library validation asks that
  every library an app loads is signed by the same team as the app, and an
  ad-hoc signature has no team. The kernel kills the process at launch, and
  Launch Services only then answers
  `LSOpenURLsWithRole() failed with error -10810`. The launch error arrives after
  the real cause, so it looks like a launch bug and is not one.
- **An entitlement the app needs.** MSoA keeps the entitlements it can read, but
  an app that needs a capability its signature granted (a JIT, an extension) can
  refuse to start when that capability is missing.
- **An app that checks its own signature.** Some apps read their own signature
  and quit when it is not the vendor's.

`msoa scan` prints `hardened`: it says whether the app has the hardened runtime
and library validation, before you translate it. When the signature does not
verify, no translated copy is installed.

`msoa revert` restores the plists and the Mach-O minos and signs the result ad
hoc, but it cannot restore the vendor's certificate. When an app still does not
launch after a revert, reinstall it from the vendor.

## Hardware awareness

MSoA reads the machine it runs on instead of assuming: model, chip, logical
cores, memory, GPU and Metal support, free space on the working volume, the CPU
feature set and whether Rosetta 2 is installed.

```sh
msoa hardware
```

What that changes during a translation:

- **Workers.** Patching, signing and verification fan out over the available
  cores (one worker per core, capped at 8). `--jobs N` overrides it.
- **Thinning.** `lipo -thin` drops the architectures this Mac cannot run,
  turning a universal binary into a single-slice app: smaller, faster to sign,
  less for dyld to map. `install` and `run` do it automatically; `translate`
  needs `--optimize`, and `--no-optimize` turns it off anywhere.
- **Packaging.** Disk images are built with LZFSE (`ULFO`), which is faster than
  zlib on every Mac that supports it, with `UDZO` as the fallback.
- **Disk space.** Before copying, the free space on the working volume is checked
  and MSoA warns when roughly 3× the app size is not available.
- **Honest hardware notes.** `scan` and `inspect` warn when an app links Metal on
  a Mac whose GPU does not report Metal support, or when it ships an `x86_64h`
  slice and the CPU reports no AVX2.

Everything the probes return can be overridden for testing through
`MSOA_HW_MODEL`, `MSOA_HW_CHIP`, `MSOA_HW_CORES`, `MSOA_HW_RAM_BYTES`,
`MSOA_HW_GPU`, `MSOA_HW_METAL`, `MSOA_HW_AVX2`, `MSOA_HW_DISK_FREE_KB`
and `MSOAg_JOBS`.

`MSOA_LIBRARY_PATH` (colon-separated directories) is where the dependency
lookup looks before it downloads anything; `MSOA_GITHUB_TOKEN` lifts the
anonymous rate limit on the release search.

## Framework packs

Some apps link libraries Apple never shipped with your macOS — Sparkle builds
for newer SDKs, custom dylibs, backported frameworks. `msoa install` and `msoa
translate --fetch` find them: a build already on this Mac, else an open-source
release, adapted to this macOS. You can still supply your own, and that always
wins over a download.

```sh
mkdir -p ~/.msoa/frameworks
# accepted layouts:
#   ~/.msoa/frameworks/Sparkle.framework/Versions/A/Sparkle
#   ~/.msoa/frameworks/libfoo.1.dylib
#   ~/.msoa/frameworks/12.0/...   (subdirectories are searched too)

msoa translate SomeApp.app --frameworks ~/my-backports
```

`MSOA_LIBRARY_PATH` (colon-separated directories) adds your own folders to the
same search, so a library kept next to your other builds is picked up without a
download. `--no-fetch` then keeps the run on what is already on this Mac.

Use `msoa scan` first: it lists exactly which libraries are missing.

## Planning a rescue before touching anything (`msoa compat`)

`msoa scan` gives a verdict. `msoa compat` gives the plan behind it: it reads the
bundle once, sorts every dependency into *installed*, *inside the bundle*,
*absent system library the shim can stand in for* and *missing third-party dylib
that needs a pack*, and names the command that carries the plan out.

```sh
msoa compat /Applications/SomeApp.app
msoa compat ~/Downloads/SomeApp.dmg --json
```

The verdicts are the words `msoa scan` already uses, plus one:
`translatable-with-shim` means the version gate is patchable but a system
library is genuinely absent, so a stub is the only way in.

`--json` prints schema 1 and nothing else — app, host, requires, architectures,
gate, frameworks[], libraries[], verdict, plan[] and command — so a wrapper or a
support script does not have to parse prose:

```json
{ "schema": 1, "verdict": "translatable-with-shim",
  "gate": { "needsPatch": true, "required": "12.0", "host": "10.15.7" },
  "frameworks": [ { "name": "Charts", "minimum": "13.0", "present": false, "shim": true } ],
  "plan": ["translate", "shim"],
  "command": "msoa translate 'SomeApp.app' --shim" }
```

## Forcing an app onto the APIs your macOS has (shim)

When an app links a system library your macOS never shipped, dyld stops before
`main()`: `Library not loaded: /System/Library/Frameworks/Charts.framework/…`.
Lowering the deployment target cannot help — the library is not there.

`msoa shim` is the blunt answer. For every missing library it builds a stand-in
dylib that takes over that library's role in the load commands, exporting the
symbols the app asks for as stubs that return NULL. It rewrites those load
commands to `@rpath`, adds the frameworks rpath and re-signs the bundle.

```sh
msoa shim /Applications/SomeApp.app --dry-run   # what would be stubbed
msoa shim /Applications/SomeApp.app            # build the stubs, re-sign
msoa revert-shim /Applications/SomeApp.app     # put the original links back
```

`msoa translate … --shim` does the same inside a translation, before signing, and
`msoa shim` works on whatever MSoA already installed. The app then launches: code
paths that never touch the missing API work, the ones that do get a null result.

A bundle that carries a shim says so in `msoa inspect` — the record, the stubbed
libraries and the symbol count — and `msoa revert` removes the shim along with
the rest of a translation, so no command leaves behind a stub that only
`revert-shim` knows about.

Every stubbed library and symbol is printed and recorded in
`Contents/Resources/.msoa-shim`, and nothing is stubbed silently. This is **not a
backport**: Apple's implementation is not there, so a feature that depends on it
stays broken — usually an empty screen, sometimes a crash on that one path. It turns "refuses to launch" into "launches, this feature missing", and nothing
more.

### Rebuilt APIs (the compat layer)

Some missing APIs can be rebuilt rather than stubbed. When the answer is data
and documented behaviour — a type table, a version check, a default value — the
shim compiles MSoA's own C into the stand-in dylib, so the API really works
instead of returning NULL. Only public headers and public documentation are
used: no Apple code, no Apple binaries.

What is rebuilt today, on every macOS back to 10.13:

| Framework | Rebuilt | Notes |
| --- | --- | --- |
| UniformTypeIdentifiers | the UTType C API: 10 functions, 57 `UTType*` constants, plus the declarations `CoreTypes.bundle` carries | macOS 11 introduced the framework; the API itself is the old LaunchServices one |
| ScreenCaptureKit | the three `SCShareableContent` content queries: 1 class, 3 methods | macOS 12.3 introduced the framework; the queries answer with an empty content set |
| UserNotifications | the request surface: 6 classes, 2 constants, 12 methods | macOS 10.14 introduced the framework; permission and delivery are refused the way the API documents a refusal |

That matters for the common case: an app that checks "is this file an image"
against `UTTypePNG` used to compare NULL and silently answer "no". It now gets
`public.png`, and `UTTypeConformsTo(UTTypePNG, UTTypeImage)` answers true.

The table is not the whole answer, though: a type MSoA never listed — an ICNS, a
text clipping, whatever a framework on the machine declares — used to come back
as `dyn.…` even though the Mac knows it. So the shim also reads the declarations
macOS itself carries, `/System/Library/CoreServices/CoreTypes.bundle/Contents/Info.plist`,
once, at the first question, and answers from them wherever its table has
nothing. A type only that bundle declares is declared, resolves from its
extension, conforms to its declared parents, hands back its declaration, and
names CoreTypes as the bundle that declares it. The file belongs to the system,
so nothing is shipped and a Mac without it falls back to the table alone.

ScreenCaptureKit is the other shape a rebuild takes. The surveyed app loads one
symbol, the `SCShareableContent` class object, and the generic stub answers
that with an empty class — which is the right *symbol* and the wrong *object*:
the first documented call dies with `unrecognized selector sent to class`.
The compat source gives the class its documented surface instead: the three
queries call their handler, synchronously, with a content object whose
displays, windows and applications are empty and whose error is nil. A
screen-sharing picker draws an empty list, which is a state it already handles.

UserNotifications is the third. Its documented failure mode *is* a return value:
the completion handler gets `granted` and an `NSError`, and a refused delivery
gets an error too. So the compat layer refuses in the API's own vocabulary —
`UNErrorDomain` code 1, settings saying `denied`, empty pending and delivered
lists — and an app that asks for permission at launch shows its "notifications
are off" state instead of dying on the first message.

Two things the layer is careful about:

- **Constants are data, not functions.** A `UTType*` symbol is a global
  `CFStringRef`; the app loads the address and reads a pointer from it. The
  registry marks those symbols `data`, so they are exported as objects. An
  unknown `UTType*` constant becomes 8 zero bytes — a typed NULL, never a code
  address.
- **Unknown stays unknown.** A type outside MSoA's table answers "not declared", "does not conform", or a `dyn.` identifier — the same answers the public API gives for a type nobody declared. Nothing aborts.

`msoa scan` says which half you are in, before you translate or launch:

```
Gate open, API rebuilt: UniformTypeIdentifiers — 3 symbol(s) implemented by MSoA,
the rest of that framework still returns NULL.
Gate open, API absent: Charts — no implementation, every symbol returns NULL.
```

Swift frameworks (SwiftUI, Combine, AppIntents, SwiftData, CryptoKit,
Translation) stay NULL stubs: their symbols are Swift ABI — mangled protocol
requirements, metadata accessors, witness tables — which a C stand-in cannot
produce, and `msoa scan` says so before the launch.

`Network.framework` stays a stub for a different reason: the measured corpus has
zero `nw_*` references, so there is nothing to rank it above. The measurement,
and the table that decides what comes next, is
[`docs/shim-api-priority.md`](docs/shim-api-priority.md); it is regenerated from
`data/shim/*.tsv` by `tools/shim-corpus.py`, and `tests/corpus.sh` fails when the
document and the data disagree. Adding an API is a
source file plus lines in [`lib/msoa/shim/registry.tsv`](lib/msoa/shim/registry.tsv);
the generator reads the registry, not the framework name.

## Localization and third-party steps

### Languages

MSoA speaks English and, for the messages that do not change shape, Italian and
Japanese. The catalogues are [`data/i18n/it.tsv`](data/i18n/it.tsv) and
[`data/i18n/ja.tsv`](data/i18n/ja.tsv): one English line, a TAB, its
translation. Nothing else was translated, and that is the contract — a line the
catalogue does not hold stays in English, so a user never reads half a sentence
with a path spliced into it. A line that gains a variable can be translated by
adding its new form to the catalogue.

```
MSOA_LANG=it msoa compat ~/Downloads/SomeApp.dmg   # or ja; otherwise the locale decides
```

`LANG`/`LC_ALL` are honoured when `MSOA_LANG` is not set, so an Italian system
sees Italian without configuring anything. Regenerate the catalogues with
[`tools/i18n-build.sh`](tools/i18n-build.sh).

### Third-party steps (`msoa plugins`)

A translation can run your own step without patching MSoA: one line per plugin
in `~/.msoa/plugins.tsv` (or `$MSOA_PLUGIN_FILE`),
`name<TAB>stage<TAB>command`.

```
fix-bundle	post-translate	./my-step.sh "$MSOA_PLUGIN_APP"
```

`post-translate` runs on the translated bundle *before* MSoA signs it, so
whatever the plugin changes is covered by the signature that follows. The
command gets `MSOA_PLUGIN_NAME`, `MSOA_PLUGIN_STAGE`, `MSOA_PLUGIN_APP`,
`MSOA_PLUGIN_INPUT` and `MSOA_PLUGIN_ROOT`, and runs from the bundle's parent
directory. A plugin that fails — or runs longer than `MSOA_PLUGIN_TIMEOUT`
seconds, 60 by default — is reported as a warning and the translation still
stands. `msoa plugins` lists what would run, `msoa plugins check` validates the
file before you rely on it.

### Seeing what the stubs are asked for (`--trace`)

A stub that returns NULL says nothing about which part of the missing API the app
actually reached. Built with `--trace`, each stub reports the call:

```sh
msoa shim /Applications/SomeApp.app --trace --emit-source ~/Desktop/msoa-src
MSOA_SHIM_LOG=~/Desktop/msoa-shim.log open /Applications/SomeApp.app
cat ~/Desktop/msoa-shim.log        # library<TAB>symbol, one line per call
```

Without `MSOA_SHIM_LOG` a traced stub costs one `getenv()` per call and prints
nothing. The log is the difference between "some feature is broken" and
"`_SCStreamCreate` was called 41 times, so it is the capture path that needs a
real implementation".

### Auditing the stubs (`--emit-source`, `.msoa-shim.json`)

`--emit-source DIR` keeps the generated C — one file per stub — plus an
`index.tsv` of library, stub file and symbol count, so a stub can be read
instead of trusted. Every shimmed bundle also carries
`Contents/.msoa-shim.json` (schema 1): the libraries replaced, and per library
the compat sources compiled in (`compat`), the symbols that are really
implemented (`implemented`) and the ones that return NULL or are zeroed
(`stubbed`). The architecture, the minos, whether verification passed, and
whether a compat source failed to build and fell back to NULL (`fallback`) are
there too.

`msoa shim` checks its own work before returning: it plans the patched bundle a
second time and warns loudly if a load command still points at a library this
macOS lacks. `revert-shim` removes both manifests and the stub dylibs.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `otool: command not found` | `xcode-select --install` (Command Line Tools) |
| App opens then quits immediately | `msoa inspect` the app: a missing system framework or API is the usual cause |
| `missing dependencies` warning | Add the libraries to `~/.msoa/frameworks` and retranslate with `--force` |
| "app is damaged" from Gatekeeper | `xattr -dr com.apple.quarantine /path/to/App.app`, or right-click → Open |
| Nothing happens on `open` | Check `msoa history`, read the newest report; try launching from Terminal to see stderr |
| `LSOpenURLsWithRole() failed with error -10810`, or `zsh: killed` on the binary | The signature does not verify: run `codesign -v --verbose=4 /path/App.app`. A translated copy is never installed in this state; for an app that is already in place, `msoa revert "$APP"` then reinstall it from the vendor if it still refuses |
| hdiutil cannot mount the image | Open the `.dmg` in Finder once, or drag the app out and pass the `.app` instead |
| An update or `sysupdate` says it could not download | `msoa online`: it shows which endpoint failed, whether a mirror answered, and whether GitHub is rate limiting you (`MSOA_GITHUB_TOKEN` lifts that) |

The Windows symptoms — `running scripts is disabled on this system`,
`Add-AppxPackage failed`, an app still saying it needs a newer Windows, a layer
that does not apply, a manifest that does not fit — are in the
[Windows troubleshooting table](README-Windows.md#troubleshooting).

## Machine-readable output

Two commands produce JSON that is stable enough to parse in a script or a bug
report, and both are described by JSON Schemas shipped in the repository under
[`data/schemas/`](data/schemas/):

- `msoa compat <app> --json` prints the compatibility plan (schema 1). Schema:
  [`data/schemas/msoa-compat.schema.json`](data/schemas/msoa-compat.schema.json).
- `msoa shim` (and `msoa translate --shim`) write
  `Contents/Resources/.msoa-shim.json`
  (schema 1) with every stubbed library, the exported symbols and whether the
  result was verified. Schema:
  [`data/schemas/msoa-shim.schema.json`](data/schemas/msoa-shim.schema.json).

Both documents carry a `schema` field (always `1` for these formats) and a
`generator` field with the MSoA version, so a consumer can tell which format it
is looking at before parsing the rest. The schemas are written against JSON
Schema draft 2020-12 and can be used to validate output with any standard
validator, for example:

```sh
python3 -m jsonschema -i /path/to/.msoa-shim.json data/schemas/msoa-shim.schema.json
```

## Uninstall

```sh
msoa uninstall          # keeps your reports
msoa uninstall --purge  # removes reports too
```

On Windows:

```powershell
msoa uninstall          # keeps your reports
msoa uninstall --purge  # removes reports too
```

There is no separate PowerShell uninstall script: `msoa uninstall` is the way,
and it refuses to run inside a source checkout. It removes the installed scripts
and the `msoa.cmd` shim, and it leaves compatibility layers alone on purpose —
`msoa unlayer --all` removes those, because they belong to the apps you keep.

Or without the CLI:

```sh
curl -fsSL https://raw.githubusercontent.com/ciao22king/MSoA/main/uninstall.sh | bash
```

