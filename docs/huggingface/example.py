"""Score compression plans with the MSoA-0.5B student — Python stdlib only.

    python3 example.py student.tsv

Loads data/ai/student.tsv, builds the 30-feature vector for each candidate plan
and prints the plans best first, exactly like lib/msoa/ai/score.awk does.
"""

import math
import sys

FEATURES = [
    "bias", "log_size", "entries", "is_dir", "is_zip", "is_dmg", "is_iso",
    "is_exe", "is_app", "is_file", "text_ratio", "gzip_ratio", "cores",
    "goal_size", "goal_speed", "goal_balanced", "plan_level", "plan_store",
    "plan_bzip2", "x_gz_level", "x_gz_store", "x_gz_bzip2",
    "x_goal_size_level", "x_goal_speed_level", "x_goal_speed_store",
    "x_goal_speed_bzip2", "x_goal_size_bzip2", "x_size_level", "x_size_store",
    "x_size_bzip2",
]


def load(path):
    dims, weights, biases = [], {}, {}
    with open(path) as fh:
        for line in fh:
            if line.startswith("#") or not line.strip():
                continue
            f = line.rstrip("\n").split("\t")
            if f[0] == "DIMS":
                dims = [int(x) for x in f[1:]]
            elif f[0].startswith("W"):
                weights[(int(f[0][1:]), int(f[1]), int(f[2]))] = float(f[3])
            else:
                biases[(int(f[0][1:]), int(f[1]))] = float(f[2])
    return dims, weights, biases


def tanh(z):
    if z > 20:
        return 1.0
    if z < -20:
        return -1.0
    e = math.exp(2 * z)
    return (e - 1) / (e + 1)


def vector(profile, plan, goal):
    size = int(profile.get("bytes", 1))
    entries = int(profile.get("entries", 1))
    cores = float(profile.get("cores", 4))
    kind = profile.get("kind", "file")
    gz = float(profile.get("gzip_ratio", 0.5))
    level = float(plan["level"]) / 9.0
    store = 1.0 if plan["method"] == "store" or plan["level"] == 0 else 0.0
    bzip2 = 1.0 if plan["method"] == "bzip2" else 0.0
    lg = min(1.0, math.log2(size + 1) / 24.0)
    gs = 1.0 if goal == "size" else 0.0
    gp = 1.0 if goal == "speed" else 0.0
    f = {
        "bias": 1.0,
        "log_size": lg,
        "entries": min(1.0, entries / 2000.0),
        "is_dir": 1.0 if kind == "dir" else 0.0,
        "is_zip": 1.0 if kind == "zip" else 0.0,
        "is_dmg": 1.0 if kind == "dmg" else 0.0,
        "is_iso": 1.0 if kind == "iso" else 0.0,
        "is_exe": 1.0 if kind == "exe" else 0.0,
        "is_app": 1.0 if kind == "app" else 0.0,
        "is_file": 1.0 if kind == "file" else 0.0,
        "text_ratio": float(profile.get("text_ratio", 0.5)),
        "gzip_ratio": gz,
        "cores": min(1.0, (cores - 1.0) / 8.0),
        "goal_size": gs,
        "goal_speed": gp,
        "goal_balanced": 1.0 if goal == "balanced" else 0.0,
        "plan_level": level,
        "plan_store": store,
        "plan_bzip2": bzip2,
        "x_gz_level": gz * level,
        "x_gz_store": gz * store,
        "x_gz_bzip2": gz * bzip2,
        "x_goal_size_level": gs * level,
        "x_goal_speed_level": gp * level,
        "x_goal_speed_store": gp * store,
        "x_goal_speed_bzip2": gp * bzip2,
        "x_goal_size_bzip2": gs * bzip2,
        "x_size_level": lg * level,
        "x_size_store": lg * store,
        "x_size_bzip2": lg * bzip2,
    }
    return [f[name] for name in FEATURES]


def score(dims, weights, biases, x):
    a = x
    for layer in range(1, len(dims)):
        out = []
        for j in range(1, dims[layer] + 1):
            z = biases[(layer, j)]
            for i in range(1, dims[layer - 1] + 1):
                z += weights[(layer, j, i)] * a[i - 1]
            out.append(tanh(z) if layer < len(dims) - 1 else z)
        a = out
    return a[0]


if __name__ == "__main__":
    model = sys.argv[1] if len(sys.argv) > 1 else "student.tsv"
    dims, weights, biases = load(model)
    profile = {"bytes": 127000, "entries": 30, "kind": "dir",
               "text_ratio": 1.0, "gzip_ratio": 0.1318, "cores": 2}
    plans = [
        {"level": 0, "method": "store"},
        {"level": 1, "method": "deflate"},
        {"level": 6, "method": "deflate"},
        {"level": 9, "method": "deflate"},
        {"level": 9, "method": "bzip2"},
    ]
    for goal in ("size", "speed", "balanced"):
        ranked = sorted(
            ((score(dims, weights, biases, vector(profile, p, goal)), p) for p in plans),
            reverse=True)
        print(goal)
        for value, plan in ranked:
            print("  %8.4f  level %d %s" % (value, plan["level"], plan["method"]))
