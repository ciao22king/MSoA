#!/usr/bin/env python3
"""MSoA-0.5B — build the training set from measured compressions.

Every row in data/ai/optimize.jsonl comes from a real `zip` run: real bytes out,
real milliseconds. The utility label is a per-payload normalisation of those two
numbers under the objective the user asked for (size / speed / balanced), so the
ranker learns what actually happens on this filesystem rather than a guess.

    python3 lib/msoa/ai/dataset.py [--out data/ai/optimize.jsonl]

Requires: python3, zip. No third-party packages.
"""

import gzip
import json
import os
import random
import resource
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from features import features  # noqa: E402

CORES = max(1, min(8, os.cpu_count() or 1))
PLANS = [(0, "store"), (1, "deflate"), (6, "deflate"), (9, "deflate")]
SIZES = [262144, 1048576, 4194304, 8388608]
DIR_MAX = 4194304
TEXT = (
    b"2026-12-05T09:12:44Z msoa translate MyApp.app --target 10.15.7\n"
    b"  [ok] signed 412 slices, 3 frameworks rewritten\n"
    b"  [--] universal payload thinned to x86_64\n"
)
WORDS = b"optimization compression archive budget latency cache throughput "


def rand_bytes(n, seed):
    r = random.Random(seed)
    return bytes(r.getrandbits(8) for _ in range(n))


def text_bytes(n, seed):
    r = random.Random(seed)
    out = bytearray()
    while len(out) < n:
        out += r.choice([TEXT, WORDS * 3, b'{"k": "v", "n": 12}\n'])
    return bytes(out[:n])


def mixed_bytes(n, seed):
    return text_bytes(n // 2, seed) + rand_bytes(n - n // 2, seed + 1)


def zeros(n):
    return b"\0" * n


def zip_supports_bzip2(tmp):
    src = os.path.join(tmp, "probe.txt")
    with open(src, "wb") as fh:
        fh.write(b"probe" * 100)
    out = os.path.join(tmp, "probe.zip")
    rc = subprocess.call(
        ["zip", "-q", "-X", "-9", "-Z", "bzip2", out, "probe.txt"],
        cwd=tmp, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    return rc == 0


def make_payload(tmp, kind, maker, size, idx):
    """Returns the path zip should be pointed at."""
    root = os.path.join(tmp, "p%d" % idx)
    os.makedirs(root)
    if kind == "file":
        path = os.path.join(root, "payload.bin")
        with open(path, "wb") as fh:
            fh.write(maker(size, idx))
        return root, "payload.bin"
    # a directory: 20 files, sizes uneven, so entries and dir handling matter
    r = random.Random(idx)
    parts = 20
    for i in range(parts):
        part = max(1, size // parts + r.randint(-size // 40 or -1, size // 40 or 1))
        name = "f%02d.dat" % i
        with open(os.path.join(root, name), "wb") as fh:
            fh.write(maker(max(1, part), idx * 31 + i))
    return root, "."


def profile_of(root, target, kind, method):
    path = root if target == "." else os.path.join(root, target)
    if kind == "file":
        total = os.path.getsize(path)
        sample = open(path, "rb").read(65536)
        entries = 1
    else:
        total = 0
        entries = 0
        sample = b""
        for dirpath, _dirs, files in os.walk(root):
            for name in files:
                p = os.path.join(dirpath, name)
                total += os.path.getsize(p)
                entries += 1
                if len(sample) < 65536:
                    with open(p, "rb") as fh:
                        sample += fh.read(8192)
        sample = sample[:65536]
    if not sample:
        sample = b"x"
    printable = sum(1 for b in sample if b in (9, 10, 13) or 32 <= b <= 126)
    text_ratio = printable / float(len(sample))
    gz = gzip.compress(sample, 9)
    gzip_ratio = min(1.0, len(gz) / float(len(sample)))
    return {
        "kind": kind,
        "bytes": total,
        "entries": entries,
        "text_ratio": round(text_ratio, 4),
        "gzip_ratio": round(gzip_ratio, 4),
        "cores": CORES,
    }


def run_zip(root, target, level, method, out, runs=3):
    cmd = ["zip", "-q", "-X"]
    if method == "bzip2":
        cmd += ["-Z", "bzip2", "-9"]
    else:
        cmd += ["-%d" % level]
    if target == ".":
        cmd += ["-r", out, "."]
    else:
        cmd += [out, target]
    # CPU time of the child, not wall clock: on a shared runner the wall clock is
    # scheduler noise, while ru_utime+ru_stime is the work the plan actually asked
    # for. The minimum of a few runs drops the stragglers.
    times = []
    size = None
    for _ in range(runs):
        before = resource.getrusage(resource.RUSAGE_CHILDREN)
        rc = subprocess.call(cmd, cwd=root, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL)
        after = resource.getrusage(resource.RUSAGE_CHILDREN)
        times.append(((after.ru_utime - before.ru_utime) +
                      (after.ru_stime - before.ru_stime)) * 1000.0)
        if rc != 0 or not os.path.exists(out):
            return None
        size = os.path.getsize(out)
        os.unlink(out)
    times.sort()
    return {"bytes": size, "ms": round(times[0], 3)}


def utility(size, ms, sizes, times, goal):
    span_s = max(sizes) - min(sizes) or 1.0
    span_t = max(times) - min(times) or 1.0
    s = (max(sizes) - size) / span_s
    t = (max(times) - ms) / span_t
    if goal == "size":
        return 0.90 * s + 0.10 * t
    if goal == "speed":
        return 0.85 * t + 0.15 * s
    return 0.55 * s + 0.45 * t


def main(argv):
    out_path = "data/ai/optimize.jsonl"
    if "--out" in argv:
        out_path = argv[argv.index("--out") + 1]
    tmp = tempfile.mkdtemp(prefix="msoa-ai-ds.")
    plans = list(PLANS)
    try:
        if zip_supports_bzip2(tmp):
            plans.append((9, "bzip2"))
        makers = [("text", text_bytes), ("binary", rand_bytes),
                  ("mixed", mixed_bytes), ("zeros", lambda n, s: zeros(n))]
        rows = []
        idx = 0
        for kind in ("file", "dir"):
            for mname, maker in makers:
                for size in SIZES:
                    if kind == "dir" and size > DIR_MAX:
                        continue
                    idx += 1
                    root, target = make_payload(tmp, kind, maker, size, idx)
                    prof = profile_of(root, target, kind, mname)
                    results = []
                    for level, method in plans:
                        out = os.path.join(tmp, "out-%d-%d-%s.zip" % (idx, level, method))
                        got = run_zip(root, target, level, method, out)
                        if got is None:
                            continue
                        got["level"] = level
                        got["method"] = method
                        results.append(got)
                    if len(results) < 2:
                        continue
                    sizes = [r["bytes"] for r in results]
                    times = [r["ms"] for r in results]
                    for goal in ("size", "speed", "balanced"):
                        for r in results:
                            rows.append({
                                "group": "p%d" % idx,
                                "payload": "%s/%s/%d" % (kind, mname, size),
                                "goal": goal,
                                "profile": prof,
                                "plan": {"level": r["level"], "method": r["method"]},
                                "size": r["bytes"],
                                "ms": r["ms"],
                                "utility": round(
                                    utility(r["bytes"], r["ms"], sizes, times, goal), 6),
                                "features": features(
                                    prof, {"level": r["level"], "method": r["method"]}, goal),
                            })
        os.makedirs(os.path.dirname(out_path) or ".", exist_ok=True)
        with open(out_path, "w") as fh:
            for row in rows:
                fh.write(json.dumps(row, separators=(",", ":")) + "\n")
        print("wrote %d rows to %s (%d payloads, %d plans)"
              % (len(rows), out_path, idx, len(plans)))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main(sys.argv[1:])
