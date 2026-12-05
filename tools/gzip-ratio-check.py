"""How far is the Windows gzip_ratio feature from the one the model learned?

The dataset was built on 64 KiB samples compressed at zlib level 9
(lib/msoa/ai/dataset.py, profile_of). The Windows port has no gzip -9: it uses
GZipStream, whose default level is zlib's default (6). This rebuilds the 54
training payloads, samples them the way both builds do, measures the ratio at
level 9 and at level 6, and counts how many of the 162 payload/objective
decisions change when the model is fed the wrong number.

    python3 tools/gzip-ratio-check.py [--verbose]

Nothing is written; the numbers it prints are what win/lib/85-ai.ps1 and its
comments cite.
"""

import os
import random
import sys
import tempfile
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(ROOT, "lib", "msoa", "ai"))

import dataset  # noqa: E402
import train  # noqa: E402

SAMPLE_LIMIT = 65536
CHUNKS = 16
CHUNK = 4096

# The sampler the Windows port had before it was aligned with macOS: 16 KiB in
# 1 KiB windows, and the first 1 KiB of each sampled file inside a tree.
WIN16_LIMIT = 16384
WIN16_CHUNK = 1024


def sample_macos(root, target):
    """The sampler in dataset.profile_of, without the ratio: 64 KiB."""
    if target != ".":
        path = os.path.join(root, target)
        return dataset.chunks_of(path, os.path.getsize(path))[:SAMPLE_LIMIT]

    files = []
    for dirpath, _dirs, names in os.walk(root):
        for name in names:
            path = os.path.join(dirpath, name)
            files.append((path, os.path.getsize(path)))
    files.sort()
    sample = b""
    step = max(1, len(files) // 16) if files else 1
    for path, size in files[::step][:16]:
        sample += dataset.chunks_of(path, size, chunks=1, size=CHUNK)
    return sample[:SAMPLE_LIMIT]


def sample_win16(root, target):
    """What the Windows port measured before this change: 16 KiB, 1 KiB windows."""
    if target != ".":
        path = os.path.join(root, target)
        size = os.path.getsize(path)
        if size <= WIN16_LIMIT:
            with open(path, "rb") as fh:
                return fh.read()
        out = bytearray()
        with open(path, "rb") as fh:
            for i in range(CHUNKS):
                span = size - WIN16_CHUNK
                off = int(span * i / (CHUNKS - 1))
                fh.seek(off)
                out += fh.read(WIN16_CHUNK)
        return bytes(out)

    files = []
    for dirpath, _dirs, names in os.walk(root):
        for name in names:
            path = os.path.join(dirpath, name)
            files.append((path, os.path.getsize(path)))
    files.sort()
    step = len(files) // 16
    if step < 1:
        step = 1
    sample = b""
    index = 0
    picked = 0
    while index < len(files) and picked < 16:
        path, size = files[index]
        if size <= WIN16_CHUNK:
            with open(path, "rb") as fh:
                sample += fh.read()
        else:
            with open(path, "rb") as fh:
                fh.seek((size - WIN16_CHUNK) // 2)
                sample += fh.read(WIN16_CHUNK)
        index += step
        picked += 1
    return sample


def ratio(sample, level):
    if not sample:
        return 0.5
    return min(1.0, len(zlib.compress(sample, level)) / float(len(sample)))


def fit(xs, ys):
    """Least squares y = a*x + b."""
    n = float(len(xs))
    sx = sum(xs)
    sy = sum(ys)
    sxx = sum(x * x for x in xs)
    sxy = sum(x * y for x, y in zip(xs, ys))
    denom = n * sxx - sx * sx
    if abs(denom) < 1e-12:
        return 1.0, 0.0
    a = (n * sxy - sx * sy) / denom
    b = (sy - a * sx) / n
    return a, b


def residual_stats(xs, ys, a, b):
    errors = [abs((a * x + b) - y) for x, y in zip(xs, ys)]
    mean = sum(errors) / len(errors)
    rms = (sum(e * e for e in errors) / len(errors)) ** 0.5
    return mean, rms, max(errors)


def load_student(path):
    """The shipped weights, in the same net the trainer uses."""
    net = train.Net([30, 16, 16, 1], random.Random(0))
    with open(path) as fh:
        for line in fh:
            if line.startswith("#") or not line.strip():
                continue
            parts = line.rstrip("\n").split("\t")
            layer = int(parts[0][1:]) - 1 if parts[0][0] in "WB" and parts[0] != "DIMS" else None
            if layer is None:
                continue
            if parts[0].startswith("W"):
                net.w[layer][int(parts[1]) - 1][int(parts[2]) - 1] = float(parts[3])
            else:
                net.b[layer][int(parts[1]) - 1] = float(parts[2])
    return net


def decisions(net, profiles, goal):
    """The plan the shipped model picks for one profile and objective."""
    chosen = {}
    for name, prof in profiles.items():
        row = dict(prof)
        row["goal"] = goal
        best = None
        best_score = None
        for level, method in dataset.PLANS + [(9, "bzip2")]:
            score = net.forward(train.features_vec(row, level, method))[0]
            if best_score is None or score > best_score:
                best, best_score = (level, method), score
        chosen[name] = best
    return chosen


def main(argv):
    verbose = "--verbose" in argv
    tmp = tempfile.mkdtemp(prefix="msoa-gzip.")
    net = load_student(os.path.join(ROOT, "data", "ai", "student.tsv"))

    makers = [
        ("text", dataset.text_bytes),
        ("source", dataset.source_bytes),
        ("binary", dataset.rand_bytes),
        ("skewed", dataset.skewed_bytes),
        ("mixed", dataset.mixed_bytes),
        ("zeros", dataset.zeros),
    ]

    names = []
    mac9 = {}
    mac6 = {}
    win6 = {}
    text_ratio = {}
    idx = 0

    for kind in ("file", "dir"):
        sizes = dataset.FILE_SIZES if kind == "file" else dataset.DIR_SIZES
        for maker_name, maker in makers:
            for size in sizes:
                idx += 1
                root, target = dataset.make_payload(tmp, kind, maker, size, idx)
                name = "%s/%s/%d" % (kind, maker_name, size)
                names.append(name)

                mac_sample = sample_macos(root, target)
                old_sample = sample_win16(root, target)
                mac9[name] = ratio(mac_sample, 9)
                mac6[name] = ratio(mac_sample, 6)
                win6[name] = ratio(old_sample, 6)

                printable = sum(1 for b in mac_sample
                                if b in (9, 10, 13) or 32 <= b <= 126)
                text_ratio[name] = (printable / float(len(mac_sample))
                                    if mac_sample else 0.5)

                base = {
                    "bytes": 0,
                    "entries": 0,
                    "kind": kind,
                    "text_ratio": round(text_ratio[name], 4),
                    "cores": 2,
                }
                if target == ".":
                    entries = 0
                    total = 0
                    for dirpath, _d, files in os.walk(root):
                        for f in files:
                            entries += 1
                            total += os.path.getsize(os.path.join(dirpath, f))
                    base["entries"] = entries
                    base["bytes"] = total
                else:
                    base["entries"] = 1
                    base["bytes"] = os.path.getsize(os.path.join(root, target))
                # Stashed per payload so the plan comparison can rebuild them.
                mac9[name + "#profile"] = base

    profiles9 = {}
    profiles6 = {}
    profiles_win6 = {}
    for name in names:
        base = mac9[name + "#profile"]
        p9 = dict(base)
        p9["gzip_ratio"] = round(mac9[name], 4)
        p6 = dict(base)
        p6["gzip_ratio"] = round(mac6[name], 4)
        pw = dict(base)
        pw["gzip_ratio"] = round(win6[name], 4)
        profiles9[name] = p9
        profiles6[name] = p6
        profiles_win6[name] = pw

    xs = [mac6[n] for n in names]
    ys = [mac9[n] for n in names]
    a, b = fit(xs, ys)
    mean_err, rms_err, max_err = residual_stats(xs, ys, a, b)

    print("samples: %d payloads, 64 KiB stratified, text ratio sampled the same way"
          % len(names))
    print("ratio at zlib 9 (what the model learned): mean %.4f" % (sum(ys) / len(ys)))
    print("ratio at zlib 6 (GZipStream default):      mean %.4f" % (sum(xs) / len(xs)))
    deltas = [y - x for x, y in zip(xs, ys)]
    print("delta 6 -> 9: mean %+.4f, min %+.4f, max %+.4f"
          % (sum(deltas) / len(deltas), min(deltas), max(deltas)))
    print("fit: ratio9 = %.4f * ratio6 + %.4f  (mean |err| %.4f, rms %.4f, max %.4f)"
          % (a, b, mean_err, rms_err, max_err))

    by_shape = {}
    for name in names:
        shape = name.split("/")[1]
        bucket = by_shape.setdefault(shape, [])
        bucket.append((mac9[name], mac6[name], win6[name]))
    print("per shape: level 6 - level 9 (64 KiB) | 16 KiB sample - level 9")
    for shape in sorted(by_shape):
        rows = by_shape[shape]
        d_level = sum(r[1] - r[0] for r in rows) / len(rows)
        d_sample = sum(r[2] - r[0] for r in rows) / len(rows)
        print("  %-7s %+.4f %+.4f" % (shape, d_level, d_sample))
    worst = max(names, key=lambda n: abs(mac9[n] - mac6[n]))
    print("worst level delta: %s ratio9 %.4f vs ratio6 %.4f"
          % (worst, mac9[worst], mac6[worst]))

    total = 0
    shifted = {"level6": 0, "level9": 0, "win16": 0}
    for goal in ("size", "speed", "balanced"):
        truth = decisions(net, profiles9, goal)
        level6 = decisions(net, profiles6, goal)
        win16 = decisions(net, profiles_win6, goal)
        for name in names:
            total += 1
            if level6[name] != truth[name]:
                shifted["level6"] += 1
            if win16[name] != truth[name]:
                shifted["win16"] += 1
            if verbose and (level6[name] != truth[name] or win16[name] != truth[name]):
                print("  %-22s %-8s truth %s | default %s | 16k %s"
                      % (name, goal, truth[name], level6[name], win16[name]))
        level9 = decisions(net, profiles9, goal)

    print("")
    print("decisions compared: %d (54 payloads x 3 objectives)" % total)
    print("same 64 KiB sample, default level: %d differ (%.1f%%)"
          % (shifted["level6"], 100.0 * shifted["level6"] / total))
    print("old 16 KiB sample, default level:  %d differ (%.1f%%)"
          % (shifted["win16"], 100.0 * shifted["win16"] / total))

    calibrated = {}
    for name in names:
        base = mac9[name + "#profile"]
        prof = dict(base)
        value = a * win6[name] + b
        prof["gzip_ratio"] = round(min(1.0, max(0.0, value)), 4)
        calibrated[name] = prof
    after = 0
    for goal in ("size", "speed", "balanced"):
        truth = decisions(net, profiles9, goal)
        c = decisions(net, calibrated, goal)
        for name in names:
            if c[name] != truth[name]:
                after += 1
    print("calibrated old 16 KiB sample:      %d differ (%.1f%%)"
          % (after, 100.0 * after / total))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
