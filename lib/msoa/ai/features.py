"""MSoA-0.5B — feature definition (shared by the dataset builder and the trainer).

The shipped runtime does not run a 500M-parameter network; it runs the distilled
ranker this module trains (a linear scoring head over the same feature vector).
Keeping the vector in one place is what makes training and inference agree:
tests/ai.sh checks that the awk scorer and this module pick the same plan.

Feature names are stable and ordered: data/ai/weights.tsv is written in this
order, and lib/msoa/ai/score.awk reproduces the numbers by name.
"""

import math

FEATURES = [
    "bias",
    "log_size",
    "entries",
    "is_dir",
    "is_zip",
    "is_dmg",
    "is_iso",
    "is_exe",
    "is_app",
    "is_file",
    "text_ratio",
    "gzip_ratio",
    "cores",
    "goal_size",
    "goal_speed",
    "goal_balanced",
    "plan_level",
    "plan_store",
    "plan_bzip2",
    "x_gz_level",
    "x_gz_store",
    "x_gz_bzip2",
    "x_goal_size_level",
    "x_goal_speed_level",
    "x_goal_speed_store",
    "x_goal_speed_bzip2",
    "x_goal_size_bzip2",
    "x_size_level",
    "x_size_store",
    "x_size_bzip2",
]

CONTAINER_KINDS = ("zip", "dmg", "iso", "exe", "app")


def features(profile, plan, goal):
    """profile: dict with bytes, entries, kind, text_ratio, gzip_ratio, cores.

    plan: dict with level (0..9), method ("deflate"|"bzip2"|"store").
    goal: "size" | "speed" | "balanced".
    """
    kind = profile.get("kind", "file")
    level = float(plan.get("level", 6)) / 9.0
    store = 1.0 if plan.get("method") == "store" or plan.get("level") == 0 else 0.0
    bzip2 = 1.0 if plan.get("method") == "bzip2" else 0.0
    gz = float(profile.get("gzip_ratio", 0.5))
    size = int(profile.get("bytes", 1))
    entries = int(profile.get("entries", 1))
    cores = float(profile.get("cores", 4))

    return {
        "bias": 1.0,
        "log_size": min(1.0, math.log2(size + 1) / 24.0),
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
        "goal_size": 1.0 if goal == "size" else 0.0,
        "goal_speed": 1.0 if goal == "speed" else 0.0,
        "goal_balanced": 1.0 if goal == "balanced" else 0.0,
        "plan_level": level,
        "plan_store": store,
        "plan_bzip2": bzip2,
        "x_gz_level": gz * level,
        # The decision that matters most: on an already-compressed payload every
        # deflate level costs time and can even grow the file, so store wins.
        "x_gz_store": gz * store,
        "x_gz_bzip2": gz * bzip2,
        "x_goal_size_level": (1.0 if goal == "size" else 0.0) * level,
        "x_goal_speed_level": (1.0 if goal == "speed" else 0.0) * level,
        "x_goal_speed_store": (1.0 if goal == "speed" else 0.0) * store,
        "x_goal_speed_bzip2": (1.0 if goal == "speed" else 0.0) * bzip2,
        "x_goal_size_bzip2": (1.0 if goal == "size" else 0.0) * bzip2,
        # Size interactions. bzip2 pays a fixed per-block overhead, so it only
        # wins above a payload size; store only wins below one. Without these the
        # network cannot express "bzip2 above 100 KiB", which is the real rule.
        "x_size_level": min(1.0, math.log2(size + 1) / 24.0) * level,
        "x_size_store": min(1.0, math.log2(size + 1) / 24.0) * store,
        "x_size_bzip2": min(1.0, math.log2(size + 1) / 24.0) * bzip2,
    }


def vector(profile, plan, goal):
    f = features(profile, plan, goal)
    return [f[name] for name in FEATURES]
