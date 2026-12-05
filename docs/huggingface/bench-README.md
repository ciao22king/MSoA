---
license: apache-2.0
tags:
  - benchmark
  - compression
  - zip
  - model-evaluation
pretty_name: MSoA-bench
configs:
  - config_name: results
    data_files:
      - split: macos
        path: results-macos.jsonl
      - split: windows
        path: results-windows.jsonl
---

<div align="center">

<h1>MSoA-bench</h1>

<p><b>What <a href="https://huggingface.co/Ciao22/MSoA-0.5B">MSoA-0.5B</a> actually earns when it packs something —<br/>measured, not asserted.</b></p>

<p>
  <a href="https://huggingface.co/Ciao22/MSoA-0.5B"><img alt="Model" src="https://img.shields.io/badge/model-MSoA--0.5B-8957e5"></a>
  <a href="https://github.com/ciao22king/MSoA"><img alt="Source on GitHub" src="https://img.shields.io/badge/source-GitHub-181717?logo=github&amp;logoColor=white"></a>
  <img alt="Cases" src="https://img.shields.io/badge/cases-12-blue">
  <img alt="Plans measured" src="https://img.shields.io/badge/plans%20measured-5-success">
  <img alt="Builds" src="https://img.shields.io/badge/builds-macOS%20%2B%20Windows-orange">
  <img alt="License" src="https://img.shields.io/badge/license-Apache--2.0-blue">
</p>

<p>
  <a href="#results">Results</a> ·
  <a href="#the-twelve-payloads">Payloads</a> ·
  <a href="#reproducing">Reproduce</a> ·
  <a href="https://huggingface.co/Ciao22/MSoA-0.5B">Model</a> ·
  <a href="https://github.com/ciao22king/MSoA">Source</a>
</p>

</div>

The optimiser picks a zip plan — `0 store`, `1/6/9 deflate`, `9 bzip2` — from a
profile of the payload and one objective (`size`, `speed`, `balanced`).
MSoA-bench takes twelve payloads, measures **every** plan the machine can run on
each one, and scores the plan the model picked against the best one measured
there. The score is the utility the choice earns, using the same log-gain
formula the training labels use:

| objective | utility |
|---|---|
| `size` | `ln(payload / bytes) + 0.02 · ln(slowest / ms)` |
| `speed` | `ln(slowest / ms) + 0.25 · ln(payload / bytes)` |
| `balanced` | `0.5 · ln(payload / bytes) + 0.5 · ln(slowest / ms)` |

So a row is not "did it pick the plan I wrote in a table": the best plan is
discovered on the spot, and `regret` is how much utility the model's choice gave
up against it.

## The twelve payloads

Six shapes, each as a single file and as a twenty-file tree. They are generated
from a seed rather than shipped, byte for byte identical on macOS and Windows:

| shape | content |
|---|---|
| `text` | one 74-byte line repeated (compresses enormously) |
| `source` | numbered `def step_N(value)` lines (structured, very compressible) |
| `binary` | incompressible, from a 31-bit LCG seeded with the size |
| `skewed` | a tenth text, nine tenths zeros |
| `mixed` | half text, half incompressible |
| `zeros` | all zeros |

| case | kind | size |
|---|---|---|
| text-file / text-dir | file / tree | 262144 B |
| source-file / source-dir | file / tree | 524288 B |
| binary-file / binary-dir | file / tree | 524288 B |
| skewed-file / skewed-dir | file / tree | 524288 B |
| mixed-file / mixed-dir | file / tree | 524288 B |
| zeros-file / zeros-dir | file / tree | 131072 B |

A tree is the same bytes split in twenty parts, so `text-file` and `text-dir`
carry identical payloads and differ only in how they are packed.

## Results

Both records were produced by the same commit. `results-macos.jsonl` comes from
the bash build (the macOS implementation) and `results-windows.jsonl` from the
PowerShell build, on the same machine.

| objective | build | exact | mean regret | mean size over best | worst |
|---|---|---|---|---|---|
| `size` | macOS | 6/12 | 0.0024 | +0.2% | +2.8% |
| `size` | Windows | 8/12 | 0.0002 | +0.0% | 0.0% |
| `speed` | macOS | 6/12 | 0.2006 | +136.8% | +728.7% |
| `speed` | Windows | 5/12 | 0.1539 | +143.5% | +728.2% |
| `balanced` | macOS | 5/12 | 0.0954 | +24.5% | +98.0% |
| `balanced` | Windows | 6/12 | 0.0687 | +21.9% | +98.2% |

"Exact" counts the rows where the model's plan is the measured best. It differs
between the two builds because the two zip encoders do not write identical
bytes; the **decisions** do not differ — all 36 case/objective decisions are the
same on both builds, which `tests/bench.sh` checks.

`size` is the objective the model was trained hardest on and it shows: every
choice is optimal or within 3% of it. `speed` is where it fails, and the failure
is systematic rather than a near-tie:

- `source-file`, `source-dir`: it stores the payload at 524408 B where
  `1 deflate` writes 63282 B (+729%) to save a couple of milliseconds.
- `zeros-file` balanced: it picks `9 deflate` (263 B) where `9 bzip2` writes
  164 B (+60%).
- `mixed-*` balanced: it stores 524408 B where `1 deflate` writes 264854 B
  (+98%).

The pattern is one belief: the model over-estimates what compression costs in
time, so whenever speed has half the weight or more it reaches for `store` on
payloads that halve.

## Reproducing

```sh
msoa ai --pull        # the model
msoa bench            # the table
msoa bench --json     # the record, one row per case and objective
```

`msoa bench` takes a few seconds. The Windows build runs the same command from
`win/bin/msoa.ps1`, generates the same payloads (compare the `digest` field) and
measures with its own zip writer.

## Files

| file | what it is |
|---|---|
| `cases.tsv` | the twelve cases: `id  kind  shape  size` |
| `results-macos.jsonl` | one row per case and objective, bash build |
| `results-windows.jsonl` | one row per case and objective, PowerShell build |
| `summary.csv` | the table above, per build and objective |

Every row carries the payload `digest`, the profile the model saw (`text_ratio`,
`gzip_ratio`, `bytes`, `entries`), the plan chosen, the best plan measured, the
bytes each wrote, the milliseconds measured and the regret. Payloads are not
shipped: they are generated, and the digest is enough to prove a rerun produced
the same bytes.

<details>
<summary><b>Limits</b></summary>

- Timings are one pass on one machine. The byte columns are stable; the speed
  term moves with load, which is why `bytes` and `regret` differ slightly
  between the two records.
- Twelve payloads at four shapes and five plans is a small benchmark by design:
  it runs in seconds, in the test suite, on every change.
- The payloads are synthetic. A real `.app` is a different distribution, and the
  benchmark does not claim otherwise.

</details>

## Licence

Apache-2.0, the same as the model and the runtime that produced these numbers.
