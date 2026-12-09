#!/usr/bin/env python3
"""Make one system framework a weak link instead of a hard one.

A Tauri app built on a new macOS SDK comes out with a hard (LC_LOAD_DYLIB)
link to UniformTypeIdentifiers, a framework macOS 11 introduced. On 10.15
dyld then refuses the whole binary before main() runs: the icon is clicked
and nothing happens, with no window and no message.

LC_LOAD_WEAK_DYLIB is the same load command with one bit more in `cmd`, so
the file keeps every offset and size: dyld skips the framework on a macOS
that does not have it and loads it normally on one that does. The bundle
must be signed after this runs, because the signature covers these bytes.

    python3 scripts/weaken-framework.py UniformTypeIdentifiers path/to/binary

Prints what it changed. A binary that already has the weak link, or never
had the hard one, is reported and left alone.
"""

import struct
import sys

LC_LOAD_DYLIB = 0xC
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REQ_DYLD = 0x80000000

FAT_MAGIC = 0xCAFEBABE
MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC = 0xFEEDFACE
MH_CIGAM = 0xCEFAEDFE
MH_CIGAM_64 = 0xCFFAEDFE


def slices(data):
    """Yield (offset, size) for each architecture in the file."""
    if len(data) < 8:
        return []
    magic = struct.unpack_from(">I", data, 0)[0]
    if magic != FAT_MAGIC:
        return [(0, len(data))]
    count = struct.unpack_from(">I", data, 4)[0]
    found = []
    for index in range(count):
        _, _, offset, size, _ = struct.unpack_from(">iiIII", data, 8 + index * 20)
        found.append((offset, size))
    return found


def patch_slice(buffer, data, framework):
    """Rewrite the matching load command in place. Returns (hard, weak)."""
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic in (MH_MAGIC, MH_MAGIC_64):
        endian = "<"
    elif magic in (MH_CIGAM, MH_CIGAM_64):
        endian = ">"
    else:
        return (0, 0)

    header = 32 if magic in (MH_MAGIC_64, MH_CIGAM_64) else 28
    command_count = struct.unpack_from(endian + "I", data, 16)[0]
    path = header
    hard = weak = 0
    for _ in range(command_count):
        cmd, size = struct.unpack_from(endian + "II", data, path)
        if cmd == LC_LOAD_DYLIB:
            name_offset = struct.unpack_from(endian + "I", data, path + 8)[0]
            end = data.index(b"\0", path + name_offset)
            name = data[path + name_offset:end].decode("utf-8", "replace")
            if framework + ".framework" in name:
                struct.pack_into(endian + "I", buffer, path, LC_LOAD_WEAK_DYLIB)
                print("  %s -> %s" % (name, "LC_LOAD_WEAK_DYLIB"))
                hard += 1
        elif cmd == LC_LOAD_WEAK_DYLIB:
            name_offset = struct.unpack_from(endian + "I", data, path + 8)[0]
            end = data.index(b"\0", path + name_offset)
            name = data[path + name_offset:end].decode("utf-8", "replace")
            if framework + ".framework" in name:
                print("  %s is already weak" % name)
                weak += 1
        path += size
    return (hard, weak)


def main(argv):
    if len(argv) < 3:
        print(__doc__.strip().splitlines()[0])
        print("usage: weaken-framework.py <FrameworkName> <binary> [<binary>...]")
        return 2
    framework, files = argv[1], argv[2:]
    changed = 0
    for name in files:
        with open(name, "r+b") as handle:
            buffer = bytearray(handle.read())
            total_hard = total_weak = 0
            for offset, size in slices(bytes(buffer)):
                hard, weak = patch_slice(
                    buffer, bytes(buffer[offset:offset + size]), framework
                )
                total_hard += hard
                total_weak += weak
            if total_hard:
                handle.seek(0)
                handle.write(buffer)
                changed += total_hard
                print("%s: %d hard link(s) to %s made weak" % (name, total_hard, framework))
            elif total_weak:
                print("%s: already weak, nothing to change" % name)
            else:
                print("%s: no link to %s, nothing to change" % (name, framework))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
