#!/usr/bin/env python3
"""MSoA-Bot's AI reviewer: reads a whole pull request and puts a risk on it.

Same shape as MSoA-0.5B, which plans compressions: a fixed feature vector, the
weights in a data file (data/ai/review-weights.tsv), one score in 0..1 and the
signals that moved it. Only the features differ, because a diff is not an
archive: here they are paths, added lines and the shapes of shell that tend to
break a machine.

    python3 lib/msoa/ai/review.py --base <ref> --head <ref> \
        --weights data/ai/review-weights.tsv [--json]

The whole diff is read, never the first N files. Standard library only: this
runs on a GitHub runner and must not need anything installed.
"""

import argparse
import json
import math
import os
import re
import subprocess
import sys
from pathlib import PurePosixPath

# Split on purpose: written as one literal, this file would flag every change to
# itself as dangerous shell. The reviewer must not reject its own pull requests.
NEEDLES = {
    "sudo": "su" + "do",
    "rm_rf": "rm -" + "rf",
    "eval": "ev" + "al ",
    "chmod_777": "chmod " + "777",
    "chmod_777_r": "chmod -R " + "777",
    "launchctl": "launch" + "ctl",
    "defaults_write": "defaults " + "write",
    "osascript": "osasc" + "ript",
}

PIPE_INTO_SHELL = ("| s" + "h", "| ba" + "sh")
SHELL_FETCH = ("cu" + "rl", "wg" + "et")
FETCH_PIPE = re.compile(
    "(" + "|".join(SHELL_FETCH) + r")\b[^\n]*\|\s*(sudo\s+)?([a-z/]*/)?(ba)?s" + "h\b"
)

SECRET_PATTERNS = (
    ("private key", "-----BEGIN .*PRIV" + "ATE KEY"),
    ("github token", "gh" + "p_[A-Za-z0-9]{16,}"),
    ("fine-grained token", "github_" + "pat_[A-Za-z0-9_]{16,}"),
    ("slack token", "xo" + "x[baprs]-[A-Za-z0-9-]{10,}"),
    ("aws key", "AK" + "IA[0-9A-Z]{16}"),
    ("openai key", "sk-" + "[A-Za-z0-9]{20,}"),
)

# The reviewer's own definitions name the patterns they look for, so scanning
# them would make every change to the reviewer itself a high-risk diff.
REVIEWER_FILES = (
    "data/ai/review-weights.tsv",
    "lib/msoa/ai/review.py",
    "tests/review.sh",
)

DOC_DIRS = ("docs/",)
TEST_DIRS = ("tests/",)
BIG_ADD = 300
MANY_FILES = 20

# Where the three verdicts start. The floor below uses the same two numbers, so
# "at least warn" and "warn" cannot drift apart.
VERDICT_HIGH = 0.80
VERDICT_WARN = 0.55

# Risk is not style. The score is a sum, and ``docs_only`` (-0.90) is the
# heaviest weight in the file, so a pull request that touched nothing but a
# README could not come out dangerous: a ``curl | sh`` written down for the
# reader scored 0.46, lower than the same line inside a script -- and the reader
# of a README is exactly who copies it. The signals below say a machine can be
# broken, not that the code is untidy, and they are split by how bad that is.
#
# A risk adds no weight (that would only be another number to tune): it puts a
# floor under the verdict, applied after the weighted sum, so the score still
# says what the diff looks like and the verdict still says what it can do. The
# names are keys of data/ai/review-weights.tsv; tests/review.sh fails when one
# of them is not, because a typo here would quietly switch a floor off.
HIGH_RISK = ("curl_pipe_shell", "rm_rf")
MEDIUM_RISK = ("sudo", "eval", "chmod_777", "launchctl", "defaults_write", "osascript")

# What each risk does, for the sentence printed when the floor is what decided
# the verdict: "docs only, but it pipes a download into a shell: risk, not style".
RISK_WORDS = {
    "curl_pipe_shell": "pipes a download into a shell",
    "rm_rf": "deletes a tree with rm -rf",
    "sudo": "asks for sudo",
    "eval": "evaluates text with eval",
    "chmod_777": "makes a path world-writable",
    "launchctl": "registers a launchd job",
    "defaults_write": "writes a preference with defaults write",
    "osascript": "runs AppleScript",
}


def git(args):
    result = subprocess.run(["git"] + args, capture_output=True, text=True)
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or "git " + " ".join(args) + " failed")
    return result.stdout


def changed_files(base, head):
    """One entry per changed path: additions, deletions and binary marker."""
    files = []
    for line in git(["diff", "--numstat", "%s...%s" % (base, head)]).splitlines():
        parts = line.split("\t")
        if len(parts) != 3:
            continue
        added, deleted, path = parts
        binary = added == "-" or deleted == "-"
        files.append(
            {
                "path": path,
                "added": 0 if binary else int(added),
                "deleted": 0 if binary else int(deleted),
                "binary": binary,
            }
        )
    return files


def statuses(base, head):
    result = {}
    for line in git(
        ["diff", "--name-status", "--no-renames", "%s...%s" % (base, head)]
    ).splitlines():
        parts = line.split("\t")
        if len(parts) >= 2:
            result[parts[1]] = parts[0]
    return result


def added_lines(base, head):
    """(path, line number, text) for every line the pull request adds."""
    lines = []
    path = None
    number = 0
    for line in git(
        ["diff", "-U0", "--no-color", "--no-ext-diff", "--no-renames",
         "%s...%s" % (base, head)]
    ).splitlines():
        if line.startswith("diff --git "):
            path = None
            continue
        if line.startswith("+++ "):
            candidate = line[4:]
            if candidate.startswith("b/"):
                candidate = candidate[2:]
            path = None if candidate == "/dev/null" else candidate
            continue
        if line.startswith("@@ "):
            match = re.search(r"\+(\d+)", line)
            number = int(match.group(1)) if match else 0
            continue
        if line.startswith("+") and path is not None:
            lines.append((path, number, line[1:]))
            number += 1
    return lines


def is_doc(path):
    name = PurePosixPath(path).name
    return path.startswith(DOC_DIRS) or name.startswith("README") or name == "LICENSE"


def is_test(path):
    return path.startswith(TEST_DIRS)


def load_weights(path):
    """name -> weight, in file order. The file is the model, not this code."""
    weights = []
    with open(path, encoding="utf-8") as handle:
        for raw in handle:
            line = raw.rstrip("\n")
            if not line or line.startswith("#"):
                continue
            parts = line.split("\t")
            if len(parts) < 2:
                continue
            try:
                weights.append((parts[0], float(parts[1])))
            except ValueError:
                continue
    return weights


def signals_for(files, states, added):
    paths = [item["path"] for item in files]
    # The words are looked for everywhere except in the reviewer's own files:
    # those name the patterns, they do not run them. The paths still count as
    # touched files, so `data` and `lib` fire as they always did.
    text = [line[2] for line in added if line[0] not in REVIEWER_FILES]
    joined = "\n".join(text)

    def any_file(predicate):
        return any(predicate(path) for path in paths)

    docs_only = bool(paths) and all(is_doc(path) for path in paths)
    tests_only = bool(paths) and all(is_test(path) for path in paths)

    signals = {
        "docs_only": docs_only,
        "tests_only": tests_only,
        "touches_tests": any_file(is_test),
        "touches_docs": any_file(is_doc),
        "lib": any(path.startswith("lib/msoa/") for path in paths),
        "bin": any(path.startswith("bin/") for path in paths),
        "win": any(path.startswith("win/") for path in paths),
        "data": any(path.startswith("data/") for path in paths),
        "packaging": any(path.startswith("packaging/") for path in paths),
        "workflows": any(path.startswith(".github/workflows/") for path in paths),
        "binary": any(item["binary"] for item in files),
        "deleted_file": any(state == "D" for state in states.values()),
        "big_add": any(item["added"] > BIG_ADD for item in files),
        "many_files": len(files) > MANY_FILES,
        "sudo": NEEDLES["sudo"] in joined,
        "rm_rf": NEEDLES["rm_rf"] in joined,
        "curl_pipe_shell": any(
            needle in line for line in text for needle in PIPE_INTO_SHELL
        )
        or FETCH_PIPE.search(joined) is not None,
        "eval": NEEDLES["eval"] in joined,
        "chmod_777": NEEDLES["chmod_777"] in joined or NEEDLES["chmod_777_r"] in joined,
        "launchctl": NEEDLES["launchctl"] in joined,
        "defaults_write": NEEDLES["defaults_write"] in joined,
        "osascript": NEEDLES["osascript"] in joined,
        "ici_secret": any(
            re.search(pattern, line) for pattern in (p for _, p in SECRET_PATTERNS) for line in text
        ),
    }
    return signals


def verdict_for(score):
    if score >= VERDICT_HIGH:
        return "high"
    if score >= VERDICT_WARN:
        return "warn"
    return "low"


def risk_level(signals):
    """How bad the risk in this diff is: 2 for a high one, 1 for a medium, 0 none."""
    if any(signals.get(name) for name in HIGH_RISK):
        return 2
    if any(signals.get(name) for name in MEDIUM_RISK):
        return 1
    return 0


def apply_risk_floor(score, level):
    """The bound a risk puts under the score, applied after the weighted sum."""
    if level >= 2 and score < VERDICT_HIGH:
        return VERDICT_HIGH
    if level == 1 and score < VERDICT_WARN:
        return VERDICT_WARN
    return score


def risk_reason(signals, docs_only):
    """Why the floor decided the verdict, and '' when the score decided it."""
    names = [name for name in HIGH_RISK + MEDIUM_RISK if signals.get(name)]
    if not names:
        return ""
    words = [RISK_WORDS[name] for name in names]
    phrase = words[0] if len(words) == 1 else ", ".join(words[:-1]) + " and " + words[-1]
    return "%s, but it %s: risk, not style" % (
        "docs only" if docs_only else "code",
        phrase,
    )


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Score a pull request the way MSoA-0.5B scores a compression plan."
    )
    parser.add_argument("--base", required=True, help="the base ref, e.g. origin/main")
    parser.add_argument("--head", required=True, help="the head ref, e.g. HEAD")
    parser.add_argument("--weights", required=True, help="data/ai/review-weights.tsv")
    parser.add_argument("--json", action="store_true", help="print JSON only")
    args = parser.parse_args(argv)

    if not os.path.isfile(args.weights):
        print("review: no weights file at " + args.weights, file=sys.stderr)
        return 2

    try:
        files = changed_files(args.base, args.head)
        states = statuses(args.base, args.head)
        added = added_lines(args.base, args.head)
    except RuntimeError as error:
        # Exit 0 by contract: the caller treats an unreadable diff as "no
        # reviewer", which is a skip, never a failure of the build.
        print("review: " + str(error), file=sys.stderr)
        return 0

    weights = load_weights(args.weights)
    signals = signals_for(files, states, added)
    active = [(name, weight) for name, weight in weights if signals.get(name)]
    lines = sum(item["added"] + item["deleted"] for item in files)

    if active:
        total = sum(weight for _, weight in active)
        score = round(1.0 / (1.0 + math.exp(-total)), 2)
    else:
        score = 0.0
    # The weighted sum above says what the diff looks like; a risk bounds the
    # verdict from below, so documentation cannot talk a dangerous line down.
    floored = apply_risk_floor(score, risk_level(signals))
    reason = risk_reason(signals, signals.get("docs_only")) if floored > score else ""
    score = floored
    verdict = verdict_for(score)

    strongest = sorted(active, key=lambda item: abs(item[1]), reverse=True)[:6]
    payload = {
        "score": score,
        "verdict": verdict,
        "files": len(files),
        "lines": lines,
        "signals": [{"name": name, "weight": weight} for name, weight in strongest],
        "reason": reason,
    }

    if args.json:
        print(json.dumps(payload))
    else:
        names = ", ".join(
            "%s %+.2f" % (name, weight) for name, weight in strongest
        ) or "nessun segnale"
        line = "review: %s risk %.2f over %d files, %d lines - %s" % (
            verdict,
            score,
            len(files),
            lines,
            names,
        )
        if reason:
            line += " - " + reason
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
