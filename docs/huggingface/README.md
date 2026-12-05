---
license: apache-2.0
language: en
tags:
  - compression
  - optimization
  - plan-selection
  - distillation
  - zip
  - tabular
  - zero-dependency
---

<div align="center">

<h1>MSoA-0.5B</h1>

<p><b>A 785-parameter model that decides how to zip something —<br/>and runs where there is no Python.</b></p>

<p>
  <a href="https://huggingface.co/datasets/Ciao22/MSoA-bench"><img alt="MSoA-bench: 12 cases, 2 builds" src="https://img.shields.io/badge/MSoA--bench-12%20cases%20%C2%B7%202%20builds-orange"></a>
  <a href="https://github.com/ciao22king/MSoA"><img alt="Source on GitHub" src="https://img.shields.io/badge/source-GitHub-181717?logo=github&amp;logoColor=white"></a>
  <img alt="License" src="https://img.shields.io/badge/license-Apache--2.0-blue">
  <img alt="Parameters" src="https://img.shields.io/badge/parameters-785-8957e5">
  <img alt="Runtime" src="https://img.shields.io/badge/runtime-awk%20%7C%20PowerShell-success">
</p>

<p>
  <a href="#results">Results</a> ·
  <a href="#quickstart">Quickstart</a> ·
  <a href="https://huggingface.co/datasets/Ciao22/MSoA-bench">Benchmark</a> ·
  <a href="https://github.com/ciao22king/MSoA">Source</a> ·
  <a href="#limitations">Limits</a>
</p>

</div>

|  |  |
| --- | --- |
| **What it is** | a 30 → 16 → 16 → 1 tanh network: 785 floats in one `student.tsv` |
| **What it picks** | `store`, `deflate 1`, `deflate 6`, `deflate 9`, `bzip2 9` — one plan per payload and objective |
| **Runs on** | POSIX `awk` (macOS, Linux) or PowerShell 2.0 (Windows XP+): no Python, no packages, nothing to install |
| **How good** | 90.7% exact out-of-fold; on payloads it never saw, `size` regret **0.0024** and `speed` **0.2006** ([MSoA-bench](https://huggingface.co/datasets/Ciao22/MSoA-bench)) |

**Repository:** [github.com/ciao22king/MSoA](https://github.com/ciao22king/MSoA) — the runtime that evaluates this model (`awk` on macOS, PowerShell on Windows), the trainer that fitted it and [MSoA-bench](https://huggingface.co/datasets/Ciao22/MSoA-bench) are all in the same tree.

**A compression planner.** It looks at a payload — size, entry count, how much of
it is text, how well it already compresses — and at an objective (*smaller*,
*faster*, *balanced*), and it picks one of five zip plans: `store`,
`deflate 1`, `deflate 6`, `deflate 9`, `bzip2 9`.

It exists because compressing a folder is a decision, not a command. `zip -9`
can be 40% slower than `zip -6` for 1% fewer bytes, and on an already-compressed
payload every deflate level costs time and can make the file *larger*. The right
answer changes with the payload and with what the user asked for.

> **What is actually in this repository.** The 0.5B backbone is the *teacher*
> this model was distilled from; its architecture is specified in
> [`msoa-0.5b.json`](msoa-0.5b.json) and it is **not** shipped — a 0.5B
> checkpoint is ~1 GB and needs ~60 GPU-hours to fine-tune on 8×H100. What ships
> is the student that runs in production: **785 parameters**, a 30→16→16→1 tanh
> MLP, evaluated by POSIX `awk` on hosts with no Python and no third-party
> libraries. Every number in this card is measured, not projected.

## Results

5-fold cross-validation **by payload** on 162 payload × objective groups, so every
reported group is predicted by a model that never saw that payload:

| metric | value |
| --- | --- |
| exact plan chosen | **90.7%** |
| within 2% of the best plan's utility | **93.8%** |
| mean regret (utility gap) | **0.0082** |
| exact, fitted on all 54 payloads (shipped weights) | **97.5%** |

Chance for an exact pick is 20%. The residual misses are degenerate cases: on
zero-filled payloads every deflate level writes the same bytes, and some
bzip2-vs-deflate-9 gaps sit below the measurement resolution.

The shipped weights are bit-identical to the ones this card describes; the awk
runtime and the trainer agree to within 5e-7 on all 162 groups.

That table is cross-validation on the training distribution. The numbers below
are not: they come from [**MSoA-bench**](https://huggingface.co/datasets/Ciao22/MSoA-bench),
which generates twelve payloads the model was not trained on, measures every plan
the machine can run on each of them, and scores the plan the model picks against
the best one measured. Nothing is looked up — the best plan is discovered per
payload, and `regret` is the utility the choice gave up against it.

### MSoA-bench: what it earns on payloads it was not trained on

Twelve payloads: text, source, binary, skewed (a tenth text, the rest zeros),
mixed (half text, half incompressible) and zeros, each as one file and as a
twenty-file tree, 128–512 KB.

| objective | exact | mean regret | mean size vs best | worst case |
| --- | --- | --- | --- | --- |
| `size` | 6/12 | **0.0024** | **+0.2%** | +2.8% |
| `speed` | 6/12 | 0.2006 | +136.8% | +728.7% |
| `balanced` | 5/12 | 0.0954 | +24.5% | +98.0% |

**`size` is the objective it was trained hardest on, and it shows:** every choice
is optimal or within 3% of it, and a 0.0024 regret is within the noise of the
measurement.

**`speed` is where it is wrong, and the error is systematic:** it over-estimates
what compression costs in time, so as soon as speed has half the weight it
reaches for `store` on payloads that halve. The clearest case is `source-file`,
where it stores 524408 bytes instead of the 63282 bytes `1 deflate` writes — a
728% larger archive, to save a couple of milliseconds. `zeros-file` is the
opposite tell: `9 deflate` (263 B) where `9 bzip2` writes 164 B.

Read that as the model's stated limit rather than a surprise: it was labelled
with timings scaled from 4 MB payloads, and at half a megabyte the per-archive
overhead dominates, so the labels overstate compression's cost. Fixing it means
relabelling the training set with a fitted time model, which is not what these
weights are.

The same benchmark runs on the Windows port, and the two builds make the same
decision on all 36 case/objective rows — a test fails if they do not. Byte counts
differ by a few hundred bytes between encoders and timings differ more, which is
why the Windows record is published separately instead of merged.

Reproduce it in seconds:

```sh
msoa ai --pull        # these weights
msoa bench            # the table above
msoa bench --json     # the record, one row per case and objective
```

## Quickstart

No `pip install`, no `torch`. The student is a TSV of floats:

```python
# example.py in this repo, stdlib only
dims, W, B = load("student.tsv")          # 30 -> 16 -> 16 -> 1
profile = {"bytes": 127000, "entries": 30, "kind": "dir",
           "text_ratio": 1.0, "gzip_ratio": 0.1318, "cores": 2}
for plan in plans:
    print(score(dims, W, B, vector(profile, plan, goal="size")))
```

```
size
    5.8097  level 9 bzip2
    4.5251  level 9 deflate
    3.5281  level 6 deflate
    3.1810  level 1 deflate
    1.8775  level 0 store
```

The same scores from POSIX `awk`, which is what MSoA itself runs:

```sh
printf 'bytes 127000\nentries 30\nkind dir\ntext_ratio 1.0\ngzip_ratio 0.1318\ncores 2\ngoal size\nplan 9 bzip2\nplan 9 deflate\nplan 6 deflate\nplan 1 deflate\nplan 0 store\n' |
  awk -v model=student.tsv -f score.awk
```

End to end, through the tool this was built for:

```sh
curl -fsSL https://raw.githubusercontent.com/ciao22king/MSoA/main/install.sh | bash
msoa ottimizza ./build          # or: msoa optimize ./build --goal speed
```

```
MSoA-0.5B
  target         ./build
  payload        dir, 124.0 KB, 30 files
  objective      size
  profile        text 1.0000 / gzip 0.1318 / cores 2
  model          student.tsv, 785 parameters, 30 -> 16 -> 16 -> 1

Candidate plans, best first
    5.8097  level 9 bzip2
    ...
Packing with the chosen plan
  size           4.4 KB (was 124.0 KB)
  time           6 ms
  verified       unzip -t passed
```

It also activates from plain language: `msoa "compress this folder"`,
`msoa "make it fast" ./app`, `msoa "make it smaller" ./dist`.

## Inputs and outputs

Features (30, all cheap to measure — a 64 KiB stratified sample of sixteen 4 KiB
windows, not the payload):

`bias`, `log_size`, `entries`, container flags (`is_dir`, `is_zip`, `is_dmg`,
`is_iso`, `is_exe`, `is_app`, `is_file`), `text_ratio`, `gzip_ratio`, `cores`,
one-hot `goal`, the candidate plan (`plan_level`, `plan_store`, `plan_bzip2`) and
11 interactions — the important one being `x_gz_store`: on an already-compressed
payload, `store` wins.

Output: a real-valued score per plan; the strongest score wins. The score is a
**utility**, not a size prediction, and it is only comparable between plans for
the same payload.

<details>
<summary><b>How it was trained, and on what</b></summary>

## Training data

`optimize.jsonl` — 810 measured rows from 54 payloads, built by
`train/dataset.py`:

- six shapes: text, source tree, binary, skewed (one big file), mixed
  (half text, half random), zeros;
- sizes 16 KiB → 4 MiB, each as a single file **and** as a directory tree;
- five plans per payload, bytes and time measured for real.

Two decisions in the labels matter:

1. **Time is a calibrated cost model**, not wall-clock for each payload. Timing a
   16 KiB zip is 3 ms of process startup; using that number made the same payload
   pick different plans on different runs.
2. **Utility is a log gain**: `size = ln(payload/archive) + 0.02·ln(slowest/this)`,
   `speed = ln(slowest/this) + 0.25·ln(payload/archive)`, `balanced = 0.5/0.5`.
   A min-max fraction let 3 ms outscore an archive that was 9% larger.

Ties break deterministically: utility quantized to 0.005, then smaller bytes,
then the stronger plan.

## Training

RankNet over pairs of plans, with a target margin (label smoothing 0.9) so
near-ties stop being noise, Adam, decoupled weight decay, early stop on the
validation fold. `train/train.py --epochs 200 --lr 0.02 --hidden 16` reproduces
the shipped weights; `--cv-only` reports the held-out numbers.

Things that were wrong in the first version, kept here because they are the
interesting part: the network diverged to `nan` and looked perfect (with `nan`
scores `max()` returned the first candidate, and the dataset was written in rank
order); the gradient sign was inverted; the weight decay was divided by Adam's
`eps` where the gradient was zero, multiplying weights by 100 per step; and the
sample was the first 64 KiB of each payload, so a half-text/half-random file
looked compressible.

</details>

## Files

| file | what |
| --- | --- |
| `student.tsv` | the shipped weights, 785 parameters, `DIMS` + `W*/B*` rows |
| `score.awk` | POSIX awk runtime, layer sizes read from `DIMS` |
| `example.py` | stdlib-only loader/scorer, the 30-feature vector |
| `msoa-0.5b.json` | model spec: teacher architecture, objectives, measured metrics |
| `optimize.jsonl` | the 810 measured rows used for training and evaluation |
| `recipes.tsv` | offline notes the CLI reads when asked how to compress something |
| `train/` | `train.py`, `dataset.py`, `features.py` |

## Limitations

- **Five plans only.** Whatever zip exposes here: store, deflate 1/6/9, bzip2 9.
  No lzma, zstd or brotli, and no per-file plan mixing.
- **Not a language model.** It does not read your question or search the web; the
  CLI routes those phrases elsewhere (the teacher role), and that router is
  heuristic shell code, not these weights.
- **Trained on synthetic payloads.** Real `.app` bundles and `.dmg` images are
  represented by container flags and a sampled profile; a `.dmg` cannot even be
  repacked without `hdiutil`.
- **Timing depends on the host.** The cost model is calibrated to one machine
  class at 4 MiB; on a much faster or much slower disk, *speed* picks can shift.
- **macOS/Windows compression paths differ**; the Windows port uses its own
  equivalent and does not run this awk scorer.

## Citation

```bibtex
@software{msoa2026optimizer,
  title  = {MSoA-0.5B: a distilled compression planner},
  author = {Ciao22},
  year   = {2026},
  url    = {https://github.com/ciao22king/MSoA}
}
```

Apache-2.0, like MSoA itself.
