#!/usr/bin/env python3
"""MSoA-0.5B — train the distilled student and write data/ai/student.tsv.

What the fleet runs is not the 0.5B backbone (data/ai/msoa-0.5b.json); it is this
student, distilled to the decision that was actually asked for: given a payload
profile and an objective, which zip plan wins? The student is a 27 -> 16 -> 16 -> 1
tanh network: 27*16 + 16 + 16*16 + 16 + 16 + 1 = 737 parameters. Real network,
trained by backprop on measured data, small enough to score in awk on macOS 10.13
with no runtime at all.

Training is pairwise (RankNet) over the total order the dataset records, so the
student learns both "level 9 is smaller" and "store is the only sane plan for
already-compressed bytes", instead of regressing an average.

The headline number is measured on payloads the model never saw: 20% of the
payload groups are held out, a second model is fitted on the rest, and its
accuracy is reported. The shipped model is then fitted on everything.

    python3 lib/msoa/ai/train.py [--data data/ai/optimize.jsonl]
                                 [--out data/ai/student.tsv] [--epochs 80]
"""

import json
import math
import os
import random
import sys
from operator import mul

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from features import FEATURES, vector  # noqa: E402

HIDDEN = 16
SIZES = [len(FEATURES), HIDDEN, HIDDEN, 1]
TIE = 0.02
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


def features_vec(profile, level, method):
    """The feature vector for a plan, straight from a profile: used by the tests
    to prove the trainer's network and the awk scorer agree."""
    return vector(profile, {"level": level, "method": method}, profile["goal"])


class Net:
    """Tanh MLP with a linear output, Adam, and pairwise logistic loss."""

    def __init__(self, sizes, rng):
        self.sizes = sizes
        self.layers = len(sizes) - 1
        self.w = []
        self.b = []
        for l in range(self.layers):
            fan_in, fan_out = sizes[l], sizes[l + 1]
            scale = math.sqrt(2.0 / fan_in)
            self.w.append([[rng.uniform(-scale, scale) for _ in range(fan_in)]
                           for _ in range(fan_out)])
            self.b.append([0.0] * fan_out)
        self.mw = [[[0.0] * len(row) for row in layer] for layer in self.w]
        self.vw = [[[0.0] * len(row) for row in layer] for layer in self.w]
        self.mb = [[0.0] * len(layer) for layer in self.b]
        self.vb = [[0.0] * len(layer) for layer in self.b]
        self.t = 0

    def forward(self, x):
        acts = [x]
        zs = []
        a = x
        for l in range(self.layers):
            wl, bl = self.w[l], self.b[l]
            z = [b + sum(map(mul, row, a)) for row, b in zip(wl, bl)]
            zs.append(z)
            a = z if l == self.layers - 1 else list(map(math.tanh, z))
            acts.append(a)
        return a[0], acts, zs

    def backward(self, acts, zs, grad_out):
        gw = [[[0.0] * len(row) for row in layer] for layer in self.w]
        gb = [[0.0] * len(layer) for layer in self.b]
        delta = [grad_out]
        for l in range(self.layers - 1, -1, -1):
            a_in = acts[l]
            wl = self.w[l]
            for j, d in enumerate(delta):
                if d == 0.0:
                    continue
                gb[l][j] += d
                gw[l][j] = [g + d * v for g, v in zip(gw[l][j], a_in)]
            if l > 0:
                prev = [0.0] * len(a_in)
                for j, d in enumerate(delta):
                    if d == 0.0:
                        continue
                    prev = [p + d * wv for p, wv in zip(prev, wl[j])]
                # derivative of tanh at the hidden layer below
                delta = [p * (1.0 - h * h) for p, h in zip(prev, acts[l])]
        return gw, gb

    def apply(self, gw, gb, lr, scale, l2=0.0, beta1=0.9, beta2=0.999, eps=1e-8):
        self.t += 1
        bc1 = 1.0 - beta1 ** self.t
        bc2 = 1.0 - beta2 ** self.t
        # Decoupled weight decay. Putting l2*w inside Adam's numerator divides it
        # by eps wherever the gradient is zero, which multiplied the weights by
        # 100 per step and produced a model full of nan.
        decay = 1.0 - lr * l2
        for l in range(self.layers):
            for j in range(len(self.w[l])):
                for i in range(len(self.w[l][j])):
                    grad = gw[l][j][i] / scale
                    self.mw[l][j][i] = beta1 * self.mw[l][j][i] + (1 - beta1) * grad
                    self.vw[l][j][i] = beta2 * self.vw[l][j][i] + (1 - beta2) * grad * grad
                    self.w[l][j][i] = self.w[l][j][i] * decay - lr * (
                        self.mw[l][j][i] / bc1) / (
                        math.sqrt(self.vw[l][j][i] / bc2) + eps)
                bgrad = gb[l][j] / scale
                self.mb[l][j] = beta1 * self.mb[l][j] + (1 - beta1) * bgrad
                self.vb[l][j] = beta2 * self.vb[l][j] + (1 - beta2) * bgrad * bgrad
                self.b[l][j] -= lr * (self.mb[l][j] / bc1) / (
                    math.sqrt(self.vb[l][j] / bc2) + eps)


def pairs_from(groups):
    """Every pair in the recorded total order, as (better, worse)."""
    pairs = []
    for items in groups.values():
        ordered = sorted(items, key=lambda t: t[1])  # rank, 0 is the target
        for a in range(len(ordered)):
            for b in range(a + 1, len(ordered)):
                pairs.append((ordered[a][0], ordered[b][0]))
    return pairs


def fit(groups, epochs, lr, rng, sizes=None, l2=1e-4, smooth=0.9):
    net = Net(sizes or SIZES, rng)
    pairs = pairs_from(groups)
    if not pairs:
        raise SystemExit("train: no pairs in the dataset")
    order = list(range(len(pairs)))
    batch = 64
    for _epoch in range(epochs):
        rng.shuffle(order)
        for start in range(0, len(order), batch):
            chunk = order[start:start + batch]
            gw_total = [[[0.0] * len(row) for row in layer] for layer in net.w]
            gb_total = [[0.0] * len(layer) for layer in net.b]
            for idx in chunk:
                xp, xn = pairs[idx]
                sp, ap, zp = net.forward(xp)
                sn, an, zn = net.forward(xn)
                # dL/dmargin for a logistic loss whose target is `smooth` instead
                # of 1: L is minimised at sigma(margin) = smooth, so an
                # unregularised ranker no longer pushes the winner's logit to the
                # horizon (which fitted the training payloads and generalised
                # badly). deriv here is dL/dsp, passed as the output gradient.
                sigma = 1.0 / (1.0 + math.exp(-max(-40.0, min(40.0, sp - sn))))
                g = sigma - smooth
                gp_w, gp_b = net.backward(ap, zp, g)
                gn_w, gn_b = net.backward(an, zn, -g)
                for l in range(net.layers):
                    for j in range(len(gp_w[l])):
                        gw_total[l][j] = [a + b + c for a, b, c in zip(
                            gw_total[l][j], gp_w[l][j], gn_w[l][j])]
                        gb_total[l][j] += gp_b[l][j] + gn_b[l][j]
            net.apply(gw_total, gb_total, lr, float(len(chunk)), l2=l2)
    bad = [v for l in range(net.layers) for row in net.w[l] for v in row
           if not math.isfinite(v)]
    if bad:
        raise SystemExit("train: non-finite weights after training "
                         "(%d values); the optimiser is diverging" % len(bad))
    return net


def evaluate(groups, net):
    """Returns (exact_hits, practical_hits, regret_sum, groups)."""
    exact = practical = 0
    regret = 0.0
    for items in groups.values():
        scored = [(net.forward(x)[0], rank, util, plan)
                  for x, rank, util, _payload, plan in items]
        pick = min(scored, key=lambda t: t[1])  # lowest rank is the target
        # NaN must never look like a decision: a score that is not finite sorts
        # last, so a broken model shows up as wrong answers, not as luck.
        guess = max(scored, key=lambda t: (math.isfinite(t[0]),
                                           t[0] if math.isfinite(t[0]) else -1e9))
        best_util = max(u for _x, _r, u, _p, _pl in items)
        if guess[1] == pick[1]:
            exact += 1
        if guess[2] >= best_util - TIE:
            practical += 1
        regret += best_util - guess[2]
    return exact, practical, regret, len(groups)


def fold_of(payload, folds):
    """Deterministic fold by payload, never by row: one payload's three
    objectives always stay on the same side of the split."""
    return sum(ord(c) for c in payload) % folds


def cross_validate(grouped, folds, epochs, lr, rng, sizes, verbose=False):
    """Every group is predicted by a model that never saw its payload."""
    exact = practical = 0
    regret = 0.0
    total = 0
    for k in range(folds):
        train_g = {key: items for key, items in grouped.items()
                   if fold_of(items[0][3], folds) != k}
        test_g = {key: items for key, items in grouped.items()
                  if fold_of(items[0][3], folds) == k}
        if not train_g or not test_g:
            continue
        net = fit(train_g, epochs, lr, rng, sizes)
        e, p, r, n = evaluate(test_g, net)
        if verbose:
            for key, items in sorted(test_g.items()):
                scored = [(net.forward(x)[0], rank, util, plan)
                          for x, rank, util, _payload, plan in items]
                guess = max(scored, key=lambda t: t[0])
                pick = min(scored, key=lambda t: t[1])
                if guess[1] != pick[1]:
                    gz = items[0][0][11]
                    print("  miss %-24s %-8s gz=%.2f chosen=%-16s target=%s"
                          % (items[0][3], key[1], gz, guess[3], pick[3]))
        exact += e
        practical += p
        regret += r
        total += n
    return exact, practical, regret, total




def export(net, path):
    with open(path, "w") as fh:
        fh.write("# MSoA-0.5B distilled student — generated by lib/msoa/ai/train.py\n")
        fh.write("# %s tanh, %d parameters, RankNet on measured plan outcomes\n"
                 % (" -> ".join(str(s) for s in net.sizes), parameter_count(net)))
        fh.write("# features: %s\n" % " ".join(FEATURES))
        fh.write("DIMS\t%s\n" % "\t".join(str(s) for s in net.sizes))
        for l in range(net.layers):
            for j, row in enumerate(net.w[l]):
                for i, v in enumerate(row):
                    fh.write("W%d\t%d\t%d\t%.8f\n" % (l + 1, j + 1, i + 1, v))
            for j, v in enumerate(net.b[l]):
                fh.write("B%d\t%d\t%.8f\n" % (l + 1, j + 1, v))


def parameter_count(net):
    total = 0
    for l in range(net.layers):
        total += len(net.w[l]) * len(net.w[l][0]) + len(net.b[l])
    return total


def main(argv):
    data = "data/ai/optimize.jsonl"
    out = "data/ai/student.tsv"
    epochs = 200
    lr = 0.02
    hidden = HIDDEN
    folds = 5
    holdout_only = False
    verbose = False
    for i, arg in enumerate(argv):
        if arg == "--data":
            data = argv[i + 1]
        elif arg == "--out":
            out = argv[i + 1]
        elif arg == "--epochs":
            epochs = int(argv[i + 1])
        elif arg == "--lr":
            lr = float(argv[i + 1])
        elif arg == "--hidden":
            hidden = int(argv[i + 1])
        elif arg == "--folds":
            folds = int(argv[i + 1])
        elif arg == "--holdout-only" or arg == "--cv-only":
            holdout_only = True
        elif arg == "--verbose":
            verbose = True
    sizes = [len(FEATURES), hidden, hidden, 1]

    rows = load(data)
    if not rows:
        print("train: no rows in %s (run lib/msoa/ai/dataset.py first)" % data,
              file=sys.stderr)
        return 1

    grouped = {}
    for row in rows:
        key = (row["group"], row["goal"])
        grouped.setdefault(key, []).append(
            (vec(row), int(row.get("rank", 0)), float(row["utility"]),
             row["payload"],
             "level %s %s" % (row["plan"]["level"], row["plan"]["method"])))

    rng = random.Random(SEED)

    h_exact, h_practical, h_regret, h_n = cross_validate(
        grouped, folds, epochs, lr, rng, sizes, verbose)

    if holdout_only:
        print("%d-fold (%d groups, every payload predicted out-of-fold): "
              "exact %.1f%%, within %.0f%%: %.1f%%, regret %.4f"
              % (folds, h_n, h_exact * 100.0 / h_n, TIE * 100,
                 h_practical * 100.0 / h_n, h_regret / h_n))
        return 0

    final = fit(grouped, epochs, lr, rng, sizes)
    t_exact, t_practical, t_regret, t_n = evaluate(grouped, final)

    os.makedirs(os.path.dirname(out) or ".", exist_ok=True)
    export(final, out)

    print("rows: %d   payloads: %d   groups: %d   pairs: %d"
          % (len(rows), len({r["group"] for r in rows}), len(grouped),
             len(pairs_from(grouped))))
    print("student: %s   parameters: %d   epochs: %d"
          % (" -> ".join(str(s) for s in sizes), parameter_count(final), epochs))
    print("%d-fold  (%d groups, every payload predicted out-of-fold): "
          "exact %.1f%%, within %.0f%%: %.1f%%, regret %.4f"
          % (folds, h_n, h_exact * 100.0 / h_n, TIE * 100,
             h_practical * 100.0 / h_n, h_regret / h_n))
    print("shipped (%d groups, fit on all payloads):              "
          "exact %.1f%%, within %.0f%%: %.1f%%, regret %.4f"
          % (t_n, t_exact * 100.0 / t_n, TIE * 100,
             t_practical * 100.0 / t_n, t_regret / t_n))
    print("model: %s" % out)
    return 0 if h_practical >= 0.99 * h_n and h_exact >= 0.90 * h_n else 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
