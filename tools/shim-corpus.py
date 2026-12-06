#!/usr/bin/env python3
"""Measure which APIs an app needs and a Mac does not have, from real binaries.

    tools/shim-corpus.py --corpus data/shim/corpus.tsv --target 10.13 \
        --out data/shim/survey-2026.tsv
    tools/shim-corpus.py --from ~/Downloads/Some.app
    tools/shim-corpus.py --table data/shim/survey.tsv data/shim/survey-2026.tsv
    tools/shim-corpus.py --check-doc docs/shim-api-priority.md --table ...

This reads the Mach-O files itself, with the standard library only, so the same
numbers can be reproduced on a Linux host and on the Mac that will run the app.
It reads exactly what `tools/shim-survey.sh` reads on macOS:

    otool -L   the install names a binary loads            (LC_LOAD_DYLIB …)
    nm -m      "(undefined) external _X (from Library)"    (LC_SYMTAB + n_desc)
    otool -l   the binary's deployment target              (LC_BUILD_VERSION)

The library of an undefined symbol comes from its n_desc library ordinal, the
same field that makes `nm -m` print `(from …)`. Nothing here writes to a binary,
and nothing here ships code: it only counts names.

Columns, one row per (app, framework):

    app         the bundle the symbols came from
    minos       the app's deployment target, from its main binary
    framework   the missing framework the symbols are bound to
    introduced  the macOS release that first shipped it
    references  undefined symbols bound to it, over every binary in the app
    distinct    distinct symbol names among them
    kind        swift | c | objc-class
    examples    up to six symbol names, when there are few
"""

import argparse
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FRAMEWORKS = os.path.join(ROOT, "data", "shim", "frameworks.tsv")

LC_SYMTAB = 0x2
LC_LOAD_DYLIB = 0xC
LC_ID_DYLIB = 0xD
LC_LAZY_LOAD_DYLIB = 0x20
LC_VERSION_MIN_MACOSX = 0x24
LC_BUILD_VERSION = 0x32
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_LOAD_UPWARD_DYLIB = 0x80000023
DYLIB_COMMANDS = (
    LC_LOAD_DYLIB,
    LC_LOAD_WEAK_DYLIB,
    LC_REEXPORT_DYLIB,
    LC_LOAD_UPWARD_DYLIB,
    LC_LAZY_LOAD_DYLIB,
)
MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC_32 = 0xFEEDFACE
FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF

# Symbol name after the Mach-O leading underscore.
SWIFT = re.compile(r"^(\$s|\$S)")
OBJC_CLASS = re.compile(r"^OBJC_(METACLASS|CLASS)_\$_")
OBJC_OTHER = re.compile(r"^OBJC_")
OBJC_IVAR = re.compile(r"^OBJC_IVAR_\$_")


def version(value):
    """A packed xxxx.yy.zz version as text."""
    return "%d.%d.%d" % ((value >> 16) & 0xFFFF, (value >> 8) & 0xFF, value & 0xFF)


def version_tuple(text):
    parts = [int(p) for p in str(text).split(".") if p != ""]
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts[:3])


def framework_name(install_name):
    """`…/Foo.framework/Versions/A/Foo` -> `Foo`, `…/libfoo.dylib` -> `libfoo`."""
    name = os.path.basename(install_name)
    if ".framework/" in install_name:
        name = install_name.split(".framework/")[0]
        name = os.path.basename(name)
    elif name.endswith(".dylib"):
        name = name[: -len(".dylib")]
    return name


def short_library(name):
    """The name `nm -m` prints: libSystem.B becomes libSystem."""
    if len(name) > 2 and name[-2] == "." and name[-1].isalpha():
        return name[:-2]
    return name


UNDEFINED_LINE = re.compile(r"\(undefined\) (?:\w+ )?external (\S+)(?: \(from ([^)]+)\))?")


def nm_attribution(path):
    """What `nm -m` says about the same binary, for the equivalence check."""
    output = subprocess.check_output(["nm", "-m", path], stderr=subprocess.DEVNULL).decode("utf-8", "replace")
    pairs = set()
    for line in output.splitlines():
        match = UNDEFINED_LINE.search(line)
        if match:
            library = (match.group(2) or "").strip()
            pairs.add((match.group(1), short_library(library) if library else ""))
    return pairs


class MachO:
    """The three things the ranking needs, read out of one Mach-O slice."""

    def __init__(self, path):
        self.path = path
        self.libraries = []      # install names, in load-command order
        self.minos = ""
        self.undefined = []      # (symbol, library name)
        with open(path, "rb") as handle:
            self.data = handle.read()
        self._parse()

    def _slices(self):
        data = self.data
        if len(data) < 8:
            return []
        magic = struct.unpack(">I", data[:4])[0]
        if magic in (FAT_MAGIC, FAT_MAGIC_64):
            count = struct.unpack(">I", data[4:8])[0]
            step = 32 if magic == FAT_MAGIC_64 else 20
            slices = []
            for i in range(count):
                start = 8 + i * step
                entry = data[start:start + step]
                if len(entry) < 16:
                    break
                if magic == FAT_MAGIC_64:
                    offset, size = struct.unpack(">QQ", entry[8:24])
                else:
                    offset, size = struct.unpack(">II", entry[8:16])
                slices.append((offset, size))
            return slices
        return [(0, len(data))]

    def _parse(self):
        for offset, size in self._slices():
            try:
                self._parse_slice(offset, size)
            except (struct.error, IndexError):
                continue
        # A universal binary carries the same symbol once per architecture.
        # It is one API to implement, not one per slice.
        seen = {}
        for symbol, library in self.undefined:
            seen.setdefault((symbol, library), True)
        self.undefined = [(symbol, library) for symbol, library in seen]

    def _parse_slice(self, start, size):
        data = self.data
        magic = struct.unpack("<I", data[start:start + 4])[0]
        if magic == MH_MAGIC_64:
            header = struct.unpack("<IiiIIIII", data[start:start + 32])
            ncmds, sizeofcmds = header[4], header[5]
            cursor, end = start + 32, start + 32 + sizeofcmds
            nlist_format, nlist_size = "<IBBHQ", 16
        elif magic == MH_MAGIC_32:
            header = struct.unpack("<IiiIIII", data[start:start + 28])
            ncmds, sizeofcmds = header[4], header[5]
            cursor, end = start + 28, start + 28 + sizeofcmds
            nlist_format, nlist_size = "<IBBHI", 12
        else:
            return

        symtab = None
        for _ in range(ncmds):
            if cursor + 8 > end:
                break
            cmd, cmdsize = struct.unpack("<II", data[cursor:cursor + 8])
            if cmdsize < 8:
                break
            body = data[cursor:cursor + cmdsize]
            if cmd in DYLIB_COMMANDS:
                # dylib_command: name is a lc_str offset from the command start.
                name_offset = struct.unpack("<I", body[8:12])[0]
                name = body[name_offset:].split(b"\0", 1)[0].decode("utf-8", "replace")
                self.libraries.append(name)
            elif cmd == LC_BUILD_VERSION:
                self.minos = version(struct.unpack("<I", body[12:16])[0])
            elif cmd == LC_VERSION_MIN_MACOSX:
                self.minos = version(struct.unpack("<I", body[8:12])[0])
            elif cmd == LC_SYMTAB:
                symtab = struct.unpack("<IIII", body[8:24])
            cursor += cmdsize

        if symtab is None:
            return
        symoff, nsyms, stroff, strsize = symtab
        strings = data[start + stroff:start + stroff + strsize]
        for i in range(nsyms):
            entry = data[start + symoff + i * nlist_size:start + symoff + (i + 1) * nlist_size]
            if len(entry) < nlist_size:
                break
            fields = struct.unpack(nlist_format, entry)
            n_strx, n_type, _n_sect, n_desc = fields[0], fields[1], fields[2], fields[3]
            if (n_type & 0x0E) != 0 or (n_type & 0x01) == 0:
                continue  # not an external undefined symbol
            ordinal = (n_desc >> 8) & 0xFF
            name = strings[n_strx:].split(b"\0", 1)[0].decode("utf-8", "replace")
            if not name:
                continue
            self.undefined.append((name, self._library_for(ordinal)))

    def _library_for(self, ordinal):
        if ordinal == 0:
            return "self"
        if ordinal == 0xFE:
            return "flat"
        if ordinal == 0xFF:
            return "main"
        if 1 <= ordinal <= len(self.libraries):
            return framework_name(self.libraries[ordinal - 1])
        return "unknown"


def is_macho(path):
    try:
        with open(path, "rb") as handle:
            head = handle.read(4)
    except OSError:
        return False
    if len(head) < 4:
        return False
    return struct.unpack(">I", head)[0] in (MH_MAGIC_64, MH_MAGIC_32, FAT_MAGIC, FAT_MAGIC_64)


def binariy_paths(bundle):
    """Every Mach-O file inside a .app, in a stable order."""
    found = []
    for base, _dirs, files in os.walk(bundle):
        for name in files:
            path = os.path.join(base, name)
            if os.path.islink(path):
                continue
            if is_macho(path):
                found.append(path)
    return sorted(found)


def symbol_kind(symbol):
    name = symbol[1:] if symbol.startswith("_") else symbol
    if SWIFT.match(name):
        return "swift"
    if OBJC_CLASS.match(name):
        return "objc-class"
    if OBJC_IVAR.match(name) or OBJC_OTHER.match(name):
        return "objc"
    return "c"


def introduced_table(path=FRAMEWORKS):
    """framework -> (introduced, public reference)."""
    table = {}
    if not os.path.exists(path):
        return table
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            if not line.strip() or line.startswith("#"):
                continue
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 2:
                table[parts[0]] = (parts[1], parts[2] if len(parts) >= 3 else "")
    return table


def main_binary(bundle):
    """The executable named by Info.plist, so its minos is the app's."""
    plist = os.path.join(bundle, "Contents", "Info.plist")
    name = ""
    try:
        with open(plist, "rb") as handle:
            raw = handle.read()
        match = re.search(rb"<key>CFBundleExecutable</key>\s*<string>([^<]+)</string>", raw)
        if match:
            name = match.group(1).decode("utf-8", "replace")
    except OSError:
        return ""
    candidate = os.path.join(bundle, "Contents", "MacOS", name)
    return candidate if name and is_macho(candidate) else ""


def scan_bundle(bundle, target, table):
    """Rows for one .app: one per (framework, kind), with examples."""
    rows = []
    app = os.path.basename(bundle)
    if app.endswith(".app"):
        app = app[: -len(".app")]
    main = main_binary(bundle)
    minos = ""
    refs = {}
    binaries = binariy_paths(bundle)
    for path in binaries:
        try:
            macho = MachO(path)
        except (OSError, struct.error):
            continue
        if path == main:
            minos = macho.minos
        for symbol, library in macho.undefined:
            if library in ("self", "flat", "main", "unknown"):
                continue
            if library not in table or version_tuple(table[library][0]) <= version_tuple(target):
                continue
            entry = refs.setdefault(library, {"refs": 0, "names": set(), "kinds": {}})
            entry["refs"] += 1
            entry["names"].add(symbol)
            entry["kinds"][symbol_kind(symbol)] = entry["kinds"].get(symbol_kind(symbol), 0) + 1
    if not minos:
        minos = "?"
    print(
        "corpus: %s minos=%s binaries=%d gated=%d" % (app, minos, len(binaries), len(refs)),
        file=sys.stderr,
    )
    if not refs:
        return rows
    for library in sorted(refs, key=lambda name: -refs[name]["refs"]):
        entry = refs[library]
        kind = max(entry["kinds"], key=lambda k: (entry["kinds"][k], k))
        examples = ""
        if len(entry["names"]) <= 6:
            examples = " ".join(sorted(entry["names"]))
        rows.append(
            {
                "app": app,
                "minos": minos,
                "framework": library,
                "introduced": table[library][0],
                "references": entry["refs"],
                "distinct": len(entry["names"]),
                "kind": kind,
                "examples": examples,
            }
        )
    return rows


def read_corpus(path):
    entries = []
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            line = line.rstrip("\n")
            if not line.strip() or line.startswith("#"):
                continue
            parts = line.split("\t")
            while len(parts) < 5:
                parts.append("")
            entries.append(
                {"name": parts[0], "license": parts[1], "repo": parts[2], "asset": parts[3], "note": parts[4]}
            )
    return entries


def github_json(url):
    request = urllib.request.Request(url, headers={"User-Agent": "msoa-corpus"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.loads(response.read().decode("utf-8"))


def release_asset(entry):
    """The newest release with an asset matching the entry's glob, and its tag."""
    pattern = entry["asset"] or "*"
    releases = []
    try:
        releases.append(github_json("https://api.github.com/repos/%s/releases/latest" % entry["repo"]))
    except Exception:
        pass
    # Not every project marks a release as latest; then the list is the way in.
    if not any(
        re.match(fnmatch_to_regex(pattern), asset.get("name", "")) and not asset.get("name", "").endswith((".sha256", ".sig", ".asc", ".txt", ".json"))
        for release in releases
        for asset in release.get("assets", [])
    ):
        releases = github_json("https://api.github.com/repos/%s/releases?per_page=10" % entry["repo"])
        if not isinstance(releases, list):
            raise SystemExit("%s: cannot list releases" % entry["name"])
    release = None
    for candidate in releases:
        if candidate.get("draft"):
            continue
        if any(re.match(fnmatch_to_regex(pattern), asset.get("name", "")) for asset in candidate.get("assets", [])):
            release = candidate
            break
    if release is None:
        raise SystemExit("%s: no release matches %s" % (entry["name"], pattern))
    candidates = []
    for asset in release.get("assets", []):
        name = asset.get("name", "")
        if not re.match(fnmatch_to_regex(pattern), name):
            continue
        if name.endswith((".sha256", ".sig", ".asc", ".txt", ".json")):
            continue
        candidates.append(asset)
    if not candidates:
        raise SystemExit("%s: no release asset matches %s" % (entry["name"], pattern))
    candidates.sort(key=lambda a: a.get("size", 0))
    asset = candidates[0]
    return release.get("tag_name", "?"), asset["browser_download_url"], asset["name"]


def fnmatch_to_regex(pattern):
    out = ""
    for char in pattern:
        if char == "*":
            out += ".*"
        elif char == "?":
            out += "."
        else:
            out += re.escape(char)
    return "^" + out + "$"


def fetch(entry, workdir):
    tag, url, name = release_asset(entry)
    target = os.path.join(workdir, "%s-%s" % (entry["name"], re.sub(r"[^A-Za-z0-9._-]", "_", tag)))
    print("corpus: %s %s -> %s" % (entry["name"], tag, name), file=sys.stderr)
    if not os.path.isdir(target):
        os.makedirs(target)
        archive = os.path.join(workdir, os.path.basename(name))
        if not os.path.exists(archive):
            print("corpus: downloading %s" % url, file=sys.stderr)
            with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "msoa-corpus"}), timeout=300) as response:
                with open(archive, "wb") as handle:
                    shutil.copyfileobj(response, handle)
        if name.endswith(".zip"):
            with zipfile.ZipFile(archive) as bundle:
                bundle.extractall(target)
        elif name.endswith(".dmg") and sys.platform == "darwin":
            subprocess.check_call(["hdiutil", "attach", "-nobrowse", "-quiet", "-mountpoint", target, archive])
        else:
            raise SystemExit("%s: cannot unpack %s here" % (entry["name"], name))
    return tag, target


def app_bundles(directory):
    found = []
    for base, dirs, _files in os.walk(directory):
        for name in list(dirs):
            if name.endswith(".app"):
                found.append(os.path.join(base, name))
                dirs.remove(name)
    return sorted(found)


def write_rows(rows, out):
    header = ["app", "minos", "framework", "introduced", "references", "distinct", "kind", "examples"]
    out.write("\t".join(header) + "\n")
    for row in rows:
        out.write("\t".join(str(row[key]) for key in header) + "\n")


def read_rows(paths):
    rows = []
    for path in paths:
        with open(path, encoding="utf-8") as handle:
            header = None
            for line in handle:
                line = line.rstrip("\n")
                if not line or line.startswith("#"):
                    continue
                if header is None:
                    header = line.split("\t")
                    continue
                parts = line.split("\t")
                rows.append(dict(zip(header, parts)))
    return rows


def registry_frameworks(path=os.path.join(ROOT, "lib", "msoa", "shim", "registry.tsv")):
    """The frameworks the compat layer can rebuild something for."""
    implemented = set()
    if not os.path.exists(path):
        return implemented
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            if not line.strip() or line.startswith("#") or line.startswith("@"):
                continue
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= 2:
                implemented.add(parts[0])
    return implemented


def table(rows):
    """The markdown table the document carries, from the TSVs."""
    apps = {}
    frameworks = {}
    implemented = registry_frameworks()
    for row in rows:
        apps.setdefault(row["app"], row.get("minos", "?"))
        entry = frameworks.setdefault(
            row["framework"],
            {"refs": 0, "builds": 0, "apps": set(), "kinds": {}, "since": row["introduced"], "distinct": 0},
        )
        entry["refs"] += int(row["references"])
        entry["builds"] += 1
        entry["apps"].add(row["app"])
        entry["kinds"][row["kind"]] = entry["kinds"].get(row["kind"], 0) + int(row["distinct"])
        entry["distinct"] += int(row["distinct"])
    references = introduced_table()
    lines = [
        "| # | Framework | Introduced | References | Distinct | Builds | Apps | Kind | Rebuild? | Reference |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    ordered = sorted(frameworks.items(), key=lambda item: -item[1]["refs"])
    for index, (name, entry) in enumerate(ordered, 1):
        kind = max(entry["kinds"], key=lambda k: (entry["kinds"][k], k)) if entry["kinds"] else "c"
        if name in implemented:
            rebuild = "yes"
        elif kind == "swift":
            rebuild = "no, Swift ABI"
        else:
            rebuild = "no"
        docs = references.get(name, ("", ""))[1]
        link = "[reference](%s)" % docs if docs else "—"
        lines.append(
            "| %d | %s | %s | %d | %d | %d | %d | %s | %s | %s |"
            % (
                index,
                name,
                entry["since"],
                entry["refs"],
                entry["distinct"],
                entry["builds"],
                len(entry["apps"]),
                kind,
                rebuild,
                docs,
            )
        )
    return "\n".join(lines), apps


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--corpus", help="TSV of upstream apps to download and measure")
    parser.add_argument("--from", dest="local", action="append", default=[], help="an .app to measure, already on disk")
    parser.add_argument("--target", default="10.13", help="the macOS version to measure against")
    parser.add_argument("--out", help="write the TSV here instead of stdout")
    parser.add_argument("--table", nargs="*", help="print the markdown table for these TSVs")
    parser.add_argument("--rewrite-doc", help="replace the ranking tables in this document with the data's")
    parser.add_argument("--compare", help="check the reader against nm -m on one binary (macOS)")
    parser.add_argument("--check-doc", help="fail when the tables in this document differ from the TSVs")
    parser.add_argument("--check-table", action="append", default=[], help="a TSV the document must carry")
    parser.add_argument("--only", help="measure just this corpus entry")
    parser.add_argument("--cache", help="keep downloads here")
    args = parser.parse_args()

    if args.table is not None:
        rows = read_rows(args.table)
        text, apps = table(rows)
        print(text)
        print("", file=sys.stderr)
        for name, minos in sorted(apps.items()):
            print("corpus: %s (minos %s)" % (name, minos), file=sys.stderr)
        return 0

    if args.compare:
        # The published numbers are only worth what this check proves: the same
        # attribution nm -m gives, for the same binary.
        image = MachO(args.compare)
        mine = {(symbol, short_library(library)) for symbol, library in image.undefined}
        theirs = nm_attribution(args.compare)
        missing = sorted(theirs - mine)
        extra = sorted(mine - theirs)
        for symbol, library in missing[:10]:
            print("only nm has: %s from %s" % (symbol, library), file=sys.stderr)
        for symbol, library in extra[:10]:
            print("only the reader has: %s from %s" % (symbol, library), file=sys.stderr)
        if missing or extra:
            print("compare: %d symbol(s) disagree" % (len(missing) + len(extra)), file=sys.stderr)
            return 1
        print("compare: %d symbol(s), same attribution as nm -m" % len(mine))
        return 0

    if args.rewrite_doc:
        # The tables belong to the data: rewriting them is one command, and the
        # document stays a generated artifact rather than a copy.
        tables = [
            table(read_rows([os.path.join(ROOT, "data", "shim", "survey.tsv")]))[0],
            table(read_rows([os.path.join(ROOT, "data", "shim", "survey-2026.tsv")]))[0],
            table(
                read_rows(
                    [
                        os.path.join(ROOT, "data", "shim", "survey.tsv"),
                        os.path.join(ROOT, "data", "shim", "survey-2026.tsv"),
                    ]
                )
            )[0],
        ]
        with open(args.rewrite_doc, encoding="utf-8") as handle:
            lines = handle.read().split("\n")
        out = []
        index = 0
        position = 0
        while position < len(lines):
            if lines[position].startswith("| # | Framework") and index < len(tables):
                out.extend(tables[index].split("\n"))
                index += 1
                while position < len(lines) and lines[position].startswith("|"):
                    position += 1
                continue
            out.append(lines[position])
            position += 1
        with open(args.rewrite_doc, "w", encoding="utf-8") as handle:
            handle.write("\n".join(out))
        print("rewrite-doc: %d table(s) written to %s" % (index, args.rewrite_doc), file=sys.stderr)
        return 0 if index == 3 else 1

    if args.check_doc:
        # The tables are generated, so a document that disagrees with its own
        # data is a bug: this is the check that keeps them together.
        with open(args.check_doc, encoding="utf-8") as handle:
            document = handle.read()
        missing = 0
        for path in args.check_table or []:
            text, _apps = table(read_rows([path]))
            if text not in document:
                print("check-doc: %s does not carry the table for %s" % (args.check_doc, path), file=sys.stderr)
                missing += 1
        combined = [] if not args.check_table else args.check_table
        if combined:
            text, _apps = table(read_rows(combined))
            if text not in document:
                print("check-doc: %s does not carry the combined table" % args.check_doc, file=sys.stderr)
                missing += 1
        return 1 if missing else 0

    table_map = introduced_table()
    rows = []
    for path in args.local:
        rows.extend(scan_bundle(path, args.target, table_map))

    if args.corpus:
        workdir = args.cache or tempfile.mkdtemp(prefix="msoa-corpus.")
        entries = read_corpus(args.corpus)
        for entry in entries:
            if args.only and entry["name"] != args.only:
                continue
            try:
                tag, directory = fetch(entry, workdir)
            except (SystemExit, OSError, urllib.error.URLError) as error:
                print("corpus: %s: %s" % (entry["name"], error), file=sys.stderr)
                continue
            for bundle in app_bundles(directory):
                for row in scan_bundle(bundle, args.target, table_map):
                    row["note"] = entry["name"] + " " + tag
                    rows.append(row)

    if not rows:
        print("corpus: nothing gated found for target %s" % args.target, file=sys.stderr)
        return 1
    if args.out:
        with open(args.out, "w", encoding="utf-8") as handle:
            handle.write("# MSoA API survey — generated by tools/shim-corpus.py, do not edit.\n")
            handle.write("# target %s\n" % args.target)
            write_rows(rows, handle)
        print("corpus: %d row(s) -> %s" % (len(rows), args.out), file=sys.stderr)
    else:
        write_rows(rows, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
