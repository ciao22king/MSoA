#!/usr/bin/env python3
"""MSoA-0.5B — train the distilled student and write data/ai/student.tsv.

What the fleet runs is not the 0.5B backbone (data/ai/msoa-0.5b.json); it is this
student, distilled to the decision that was actually asked for: given a payload
profile and an objective, which zip plan wins? The student is a 27 -> 8 -> 1
tanh network: 27*8 + 8 + 8 + 1 = 233 parameters. It is a real network, trained by
backprop on measured data, but small enough to run in awk on macOS 10.13 with no
runtime at all.

Training is pairwise (RankNet): for two plans on the same payload, the one with
higher measured utility should score higher.

    python3 lib/msoa/ai/train.py [--data data/ai/optimize.jsonl]
                                 [--out data/ai/student.tsv] [--epochs 60]
"""

import json
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from features import FEATURES  # noqa: E402

HIDDEN = 8
TIE = 0.02  # plans within 2% utility of each other are practically equivalent
SEED = 20261205


def load(path):
    rows = []
    with open(path) as fh:
        for line in fh:
            line = line.strip()
            if line:
                rows.append(json.loads(line))
    return rows


def vec(row):
    f = row["features"]
    return [float(f.get(name, 0.0)) for name in FEATURES]


def forward(model, x):
    w1, b1, w2, b2 = model
    h = []
    for j in range(HIDDEN):
        z = b1[j] + sum(w1[j][i] * x[i] for i in range(len(x)))
        h.append(math.tanh(z))
    return b2 + sum(w2[j] * h[j] for j in range(HIDDEN)), h


def accuracy(groups, model):
    """Returns (exact, practical, regret, groups)."""
    exact = practical = 0
    regret = 0.0
    for items in groups.values():
        scored = [(forward(model, x)[0], u) for x, u in items]
        choice = max(scored, key=lambda t: t[0])[1]
        best = max(u for _s, u in items)
        if abs(choice - best) < 1e-9:
            exact += 1
        if choice >= best - TIE:
            practical += 1
        regret += best - choice
    n = float(len(groups) or 1)
    return exact / n, practical / n, regret / n, len(groups)


def main(argv):
    data = "data/ai/optimize.jsonl"
    out = "data/ai/student.tsv"
    epochs = 40
    lr = 0.02
    for i, arg in enumerate(argv):
        if arg == "--data":
            data = argv[i + 1]
        elif arg == "--out":
            out = argv[i + 1]
        elif arg == "--epochs":
            epochs = int(argv[i + 1])
        elif arg == "--lr":
            lr = float(argv[i + 1])

    rows = load(data)
    if not rows:
        print("train: no rows in %s (run lib/msoa/ai/dataset.py first)" % data,
              file=sys.stderr)
        return 1

    grouped = {}
    for row in rows:
        grouped.setdefault((row["group"], row["goal"]), []).append(
            (vec(row), float(row["utility"])))

    pairs = []
    for items in grouped.values():
        for a in range(len(items)):
            for b in range(a + 1, len(items)):
                (xa, ua), (xb, ub) = items[a], items[b]
                # Closer than TIE carries no signal: it is below what the
                # dataset can resolve, so splitting them would be learning noise.
                if abs(ua - ub) < TIE:
                    continue
                pairs.append((xa, xb) if ua > ub else (xb, xa))
    if not pairs:
        print("train: no usable pairs (all utilities tie)", file=sys.stderr)
        return 1

    n = len(FEATURES)
    rng = random.Random(SEED)
    w1 = [[rng.uniform(-0.1, 0.1) for _ in range(n)] for _ in range(HIDDEN)]
    b1 = [0.0] * HIDDEN
    w2 = [rng.uniform(-0.1, 0.1) for _ in range(HIDDEN)]
    b2 = 0.0
    model = (w1, b1, w2, b2)

    # Adam state
    def zeros():
        return [[0.0] * n for _ in range(HIDDEN)], [0.0] * HIDDEN, [0.0] * HIDDEN, 0.0

    m1, mb1, m2, mb2 = zeros()
    v1, vb1, v2, vb2 = zeros()
    beta1, beta2, eps = 0.9, 0.999, 1e-8
    step_no = 0
    order = list(range(len(pairs)))
    batch = 32

    def grad_pair(xp, xn):
        sp, hp = forward(model, xp)
        sn, hn = forward(model, xn)
        margin = sp - sn
        g = -1.0 / (1.0 + math.exp(min(40.0, margin)))  # dL/dmargin
        g1 = [[0.0] * n for _ in range(HIDDEN)]
        gb1 = [0.0] * HIDDEN
        g2 = [0.0] * HIDDEN
        gb2 = 0.0
        for sign, x, h in ((g, xp, hp), (-g, xn, hn)):
            # output layer: dL/db2 = sign, dL/dw2_j = sign * h_j
            gb2 += sign
            for j in range(HIDDEN):
                g2[j] += sign * h[j]
                dz = sign * w2[j] * (1.0 - h[j] * h[j])  # tanh'
                gb1[j] += dz
                for i in range(n):
                    g1[j][i] += dz * x[i]
        return g1, gb1, g2, gb2

    for epoch in range(epochs):
        rng.shuffle(order)
        for start in range(0, len(order), batch):
            chunk = order[start:start + batch]
            acc1 = [[0.0] * n for _ in range(HIDDEN)]
            accb1 = [0.0] * HIDDEN
            acc2 = [0.0] * HIDDEN
            accb2 = 0.0
            for idx in chunk:
                xp, xn = pairs[idx]
                g1, gb1_, g2_, gb2_ = grad_pair(xp, xn)
                for j in range(HIDDEN):
                    accb1[j] += gb1_[j]
                    acc2[j] += g2_[j]
                    for i in range(n):
                        acc1[j][i] += g1[j][i]
                accb2 += gb2_
            step_no += 1
            bsize = float(len(chunk))
            bc1 = 1.0 - beta1 ** step_no
            bc2 = 1.0 - beta2 ** step_no
            for j in range(HIDDEN):
                mb1[j] = beta1 * mb1[j] + (1 - beta1) * accb1[j] / bsize
                vb1[j] = beta2 * vb1[j] + (1 - beta2) * (accb1[j] / bsize) ** 2
                b1[j] -= lr * (mb1[j] / bc1) / (math.sqrt(vb1[j] / bc2) + eps)
                m2[j] = beta1 * m2[j] + (1 - beta1) * acc2[j] / bsize
                v2[j] = beta2 * v2[j] + (1 - beta2) * (acc2[j] / bsize) ** 2
                w2[j] -= lr * (m2[j] / bc1) / (math.sqrt(v2[j] / bc2) + eps)
                for i in range(n):
                    grad = acc1[j][i] / bsize
                    m1[j][i] = beta1 * m1[j][i] + (1 - beta1) * grad
                    v1[j][i] = beta2 * v1[j][i] + (1 - beta2) * grad * grad
                    w1[j][i] -= lr * (m1[j][i] / bc1) / (math.sqrt(v1[j][i] / bc2) + eps)
            mb2 = beta1 * mb2 + (1 - beta1) * accb2 / bsize
            vb2 = beta2 * vb2 + (1 - beta2) * (accb2 / bsize) ** 2
            b2 -= lr * (mb2 / bc1) / (math.sqrt(vb2 / bc2) + eps)

    loss = 0.0
    for xp, xn in pairs:
        margin = forward(model, xp)[0] - forward(model, xn)[0]
        loss += math.log1p(math.exp(-max(-40.0, min(40.0, margin))))
    loss /= len(pairs)
    exact, practical, regret, groups_count = accuracy(grouped, model)

    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    with open(out, "w") as fh:
        fh.write("# MSoA-0.5B distilled student — generated by lib/msoa/ai/train.py\n")
        fh.write("# 27 -> %d -> 1 tanh, %d parameters, RankNet on measured data\n"
                 % (HIDDEN, HIDDEN * n + HIDDEN + HIDDEN + 1))
        fh.write("# format: B1<TAB>j<TAB>v | W1<TAB>j<TAB>i<TAB>v | W2<TAB>j<TAB>v | B2<TAB>v\n")
        fh.write("# features: %s\n" % " ".join(FEATURES))
        for j in range(HIDDEN):
            fh.write("B1\t%d\t%.8f\n" % (j, b1[j]))
        for j in range(HIDDEN):
            for i in range(n):
                # 1-based feature index: the awk scorer speaks the same numbering
                fh.write("W1\t%d\t%d\t%.8f\n" % (j, i + 1, w1[j][i]))
        for j in range(HIDDEN):
            fh.write("W2\t%d\t%.8f\n" % (j, w2[j]))
        fh.write("B2\t%.8f\n" % b2)

    print("rows: %d   pairs: %d   features: %d   hidden: %d   rank loss: %.4f"
          % (len(rows), len(pairs), n, HIDDEN, loss))
    print("plans chosen: exact %.1f%%, within %.0f%%: %.1f%%, mean regret %.4f"
          % (exact * 100, TIE * 100, practical * 100, regret))
    print("groups: %d   model: %s" % (groups_count, out))
    return 0 if practical >= 0.95 else 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
