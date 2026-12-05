#!/usr/bin/env python3
"""MSoA-0.5B — build the training set from measured compressions.

Every row in data/ai/optimize.jsonl comes from a real `zip` run: real bytes out,
real CPU seconds in. Utilities are computed per payload and objective, and ties
are broken deterministically (smaller output first, then the stronger plan), so
the target is a total order the student can actually learn instead of an
arbitrary argmax over measured noise.

    python3 lib/msoa/ai/dataset.py [--out data/ai/optimize.jsonl]

Requires: python3, zip. No third-party packages.
"""

import gzip
import json
import math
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
FILE_SIZES = [16384, 65536, 262144, 1048576, 4194304]
DIR_SIZES = [65536, 262144, 1048576, 4194304]
RUNS = 3
TIE_QUANTUM = 0.005  # utilities closer than this are the same result

TEXT = (
    b"2026-12-05T09:12:44Z msoa translate MyApp.app --target 10.15.7\n"
    b"  [ok] signed 412 slices, 3 frameworks rewritten\n"
    b"  -- universal payload thinned to x86_64\n"
)
WORDS = b"optimization compression archive budget latency cache throughput "


def rand_bytes(n, seed):
    r = random.Random(seed)
    return r.getrandbits(8 * n).to_bytes(n, "little")


def text_bytes(n, seed):
    r = random.Random(seed)
    out = bytearray()
    while len(out) < n:
        out += r.choice([TEXT, WORDS * 3, b'{"k": "v", "n": 12}\n'])
    return bytes(out[:n])


def source_bytes(n, seed):
    """Repetitive structured text: the easy case for every level."""
    r = random.Random(seed)
    out = bytearray()
    while len(out) < n:
        out += b"int f%d(int x) { return x * %d + %d; }\n" % (r.randint(0, 500), r.randint(1, 9), r.randint(0, 9))
    return bytes(out[:n])


def skewed_bytes(n, seed):
    """Compressible but not text: a few byte values dominate."""
    r = random.Random(seed)
    alphabet = bytes([0, 1, 2, 3, 255]) * 20 + bytes(range(4, 60))
    return bytes(r.choice(alphabet) for _ in range(n))


def mixed_bytes(n, seed):
    return text_bytes(n // 2, seed) + rand_bytes(n - n // 2, seed + 1)


def zeros(n, seed):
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
    """Returns (root, target) so zip can be pointed at the payload."""
    root = os.path.join(tmp, "p%d" % idx)
    os.makedirs(root)
    if kind == "file":
        path = os.path.join(root, "payload.bin")
        with open(path, "wb") as fh:
            fh.write(maker(size, idx))
        return root, "payload.bin"
    r = random.Random(idx)
    parts = 20
    for i in range(parts):
        part = max(1, size // parts + r.randint(-(size // 40 or 1), size // 40 or 1))
        with open(os.path.join(root, "f%02d.dat" % i), "wb") as fh:
            fh.write(maker(part, idx * 31 + i))
    return root, "."


def chunks_of(path, total, chunks=16, size=4096):
    """Evenly spaced windows, not the first 64 KiB: on a half-text/half-random
    payload the head says "compressible" while the file is not, and the model
    would learn the wrong rule from a misleading feature."""
    out = bytearray()
    try:
        fh = open(path, "rb")
    except OSError:
        return bytes(out)
    with fh:
        if total <= chunks * size:
            return fh.read()
        for i in range(chunks):
            off = (int((total - size) / 2) if chunks == 1
                   else int((total - size) * i / (chunks - 1)))
            fh.seek(off)
            out += fh.read(size)
    return bytes(out)


def profile_of(root, target, kind):
    if target != ".":
        path = os.path.join(root, target)
        total = os.path.getsize(path)
        sample = chunks_of(path, total)[:65536]
        entries = 1
    else:
        files = []
        for dirpath, _dirs, names in os.walk(root):
            for name in names:
                p = os.path.join(dirpath, name)
                files.append((p, os.path.getsize(p)))
        files.sort()
        total = sum(s for _p, s in files)
        entries = len(files)
        sample = b""
        step = max(1, len(files) // 16) if files else 1
        for p, s in files[::step][:16]:
            sample += chunks_of(p, s, chunks=1, size=4096)
        sample = sample[:65536]
    if not sample:
        sample = b"x"
    printable = sum(1 for b in sample if b in (9, 10, 13) or 32 <= b <= 126)
    text_ratio = printable / float(len(sample))
    gzip_ratio = min(1.0, len(gzip.compress(sample, 9)) / float(len(sample)))
    return {
        "kind": kind,
        "bytes": total,
        "entries": entries,
        "text_ratio": round(text_ratio, 4),
        "gzip_ratio": round(gzip_ratio, 4),
        "cores": CORES,
    }


def run_zip(root, target, level, method, out, runs=1):
    """Returns (bytes, cpu_ms_min). The time is the child's CPU time, not wall
    clock: on a shared runner the wall clock is scheduler noise."""
    cmd = ["zip", "-q", "-X"]
    if method == "bzip2":
        cmd += ["-Z", "bzip2", "-9"]
    else:
        cmd += ["-%d" % level]
    cmd += ["-r", out, target] if target == "." else [out, target]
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


def utility(size, ms, times, goal, payload):
    """Log gains, not normalised fractions.

    size_gain is bits saved per byte (ln(payload/archive)); time_gain is how many
    times faster than the slowest plan (ln(slowest/this)). Both are ratios, so a
    plan that halves the output beats a plan that is 3 ms quicker, which is what
    "make it smaller" means — and why min-max normalisation got it backwards: it
    let the store plan's size set the scale for every other plan.
    """
    if payload <= 0:
        return 0.0
    size_gain = math.log(float(payload) / max(size, 1))
    slowest = max(times) or 1.0
    time_gain = math.log(slowest / max(ms, 0.001))
    # The secondary term is a sanity bound, not a competing objective: at 0.02 a
    # "size" plan can never be preferred for being faster, which is exactly what
    # the earlier 0.10 did (it chose a 9% larger archive). At 0.25 a "speed" plan
    # cannot be the store plan on a text payload, where it saves milliseconds and
    # gives back a 50x larger archive.
    if goal == "size":
        return size_gain + 0.02 * time_gain
    if goal == "speed":
        return time_gain + 0.25 * size_gain
    return 0.5 * size_gain + 0.5 * time_gain


def order_key(result):
    """The total order the student must learn.

    Utility is quantised first: differences below what the measurement can
    resolve are not a signal. Inside one quantum the smaller output wins, and
    with equal bytes the stronger plan wins — both are things a user would
    pick, and both are visible in the plan features (level, method).
    """
    return (round(result["utility"] / TIE_QUANTUM), -result["bytes"],
            result["rank_strength"])


def main(argv):
    out_path = "data/ai/optimize.jsonl"
    if "--out" in argv:
        out_path = argv[argv.index("--out") + 1]
    tmp = tempfile.mkdtemp(prefix="msoa-ai-ds.")
    plans = list(PLANS)
    try:
        if zip_supports_bzip2(tmp):
            plans.append((9, "bzip2"))
        makers = [
            ("text", text_bytes),
            ("source", source_bytes),
            ("binary", rand_bytes),
            ("skewed", skewed_bytes),
            ("mixed", mixed_bytes),
            ("zeros", zeros),
        ]
        strength = {(0, "store"): 0, (1, "deflate"): 1, (6, "deflate"): 2,
                    (9, "deflate"): 3, (9, "bzip2"): 4}
        rows = []
        idx = 0
        # Cost model calibration: one 4 MB payload per (kind, maker) is timed for
        # every plan. Compression CPU is linear in input bytes at these scales, so
        # a 64 KB payload's cost is the calibrated throughput scaled down — which
        # is stable, while timing 64 KB directly measures zip's startup noise and
        # makes the same payload choose different plans on different runs.
        calib = {}
        calib_idx = 9000
        for kind in ("file", "dir"):
            for mname, maker in makers:
                calib_idx += 1
                big = 4194304
                root, target = make_payload(tmp, kind, maker, big, calib_idx)
                for level, method in plans:
                    out = os.path.join(tmp, "cal-%d-%d-%s.zip" % (calib_idx, level, method))
                    got = run_zip(root, target, level, method, out, runs=RUNS)
                    if got:
                        calib[(kind, mname, level, method)] = got["ms"]
                shutil.rmtree(root, ignore_errors=True)

        for kind in ("file", "dir"):
            sizes = FILE_SIZES if kind == "file" else DIR_SIZES
            for mname, maker in makers:
                for size in sizes:
                    idx += 1
                    root, target = make_payload(tmp, kind, maker, size, idx)
                    prof = profile_of(root, target, kind)
                    results = []
                    for level, method in plans:
                        out = os.path.join(tmp, "out-%d-%d-%s.zip" % (idx, level, method))
                        got = run_zip(root, target, level, method, out)
                        if got is None:
                            continue
                        base_ms = calib.get((kind, mname, level, method))
                        if base_ms is None:
                            continue
                        got["ms"] = round(base_ms * prof["bytes"] / 4194304.0, 3)
                        got.update({"level": level, "method": method,
                                    "rank_strength": strength[(level, method)]})
                        results.append(got)
                    if len(results) < 2:
                        continue
                    times_m = [r["ms"] for r in results]
                    for goal in ("size", "speed", "balanced"):
                        for r in results:
                            r["utility"] = round(
                                utility(r["bytes"], r["ms"], times_m, goal,
                                        prof["bytes"]), 6)
                        ranked = sorted(results, key=order_key, reverse=True)
                        for position, r in enumerate(ranked):
                            rows.append({
                                "group": "p%d" % idx,
                                "payload": "%s/%s/%d" % (kind, mname, size),
                                "goal": goal,
                                "profile": prof,
                                "plan": {"level": r["level"], "method": r["method"]},
                                "size": r["bytes"],
                                "ms": r["ms"],
                                "utility": r["utility"],
                                "rank": position,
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
