# MSoA-0.5B — distilled student (runtime).
#
# Runs the tanh network that lib/msoa/ai/train.py fits, in POSIX awk, so the
# optimiser works on a macOS 10.13 machine with no python3 and no third-party
# runtime. The layer sizes come from the model file (DIMS), so the student can
# grow without touching this file.
#
# Input, from stdin, "key value" per line:
#   bytes entries kind text_ratio gzip_ratio cores goal
#   plan <level> <method>          (one line per candidate plan)
# -v model=<data/ai/student.tsv>
#
# Output: "score<TAB>level<TAB>method" per candidate, best last.

BEGIN {
  feat[1] = "bias"; feat[2] = "log_size"; feat[3] = "entries"
  feat[4] = "is_dir"; feat[5] = "is_zip"; feat[6] = "is_dmg"; feat[7] = "is_iso"
  feat[8] = "is_exe"; feat[9] = "is_app"; feat[10] = "is_file"
  feat[11] = "text_ratio"; feat[12] = "gzip_ratio"; feat[13] = "cores"
  feat[14] = "goal_size"; feat[15] = "goal_speed"; feat[16] = "goal_balanced"
  feat[17] = "plan_level"; feat[18] = "plan_store"; feat[19] = "plan_bzip2"
  feat[20] = "x_gz_level"; feat[21] = "x_gz_store"; feat[22] = "x_gz_bzip2"
  feat[23] = "x_goal_size_level"; feat[24] = "x_goal_speed_level"
  feat[25] = "x_goal_speed_store"; feat[26] = "x_goal_speed_bzip2"
  feat[27] = "x_goal_size_bzip2"
  feat[28] = "x_size_level"; feat[29] = "x_size_store"; feat[30] = "x_size_bzip2"

  while ((getline line < model) > 0) {
    if (line ~ /^#/ || line == "") continue
    split(line, f, "\t")
    if (f[1] == "DIMS") {
      L = 0
      for (i = 2; i <= 5; i++) {
        D[i - 1] = f[i] + 0
        if (i < 5) L++
      }
    } else if (f[1] == "W1" || f[1] == "W2" || f[1] == "W3") {
      W[substr(f[1], 2) SUBSEP (f[2] + 0) SUBSEP (f[3] + 0)] = f[4] + 0
    } else if (f[1] == "B1" || f[1] == "B2" || f[1] == "B3") {
      B[substr(f[1], 2) SUBSEP (f[2] + 0)] = f[3] + 0
    }
  }
  close(model)
  NF_FEAT = D[1]
  goal = "balanced"
  cores = 4
  np = 0
}

$1 == "plan" { np++; plevel[np] = $2 + 0; pmethod[np] = $3; next }
{ P[$1] = $2 }

function tanh(z,   e) {
  if (z > 20) return 1
  if (z < -20) return -1
  e = exp(2 * z)
  return (e - 1) / (e + 1)
}

END {
  if (P["goal"] != "") goal = P["goal"]
  if (P["cores"] != "") cores = P["cores"] + 0
  gz = P["gzip_ratio"] + 0
  if (gz < 0) gz = 0
  if (gz > 1) gz = 1
  lg = log(P["bytes"] + 1) / log(2) / 24.0
  if (lg > 1) lg = 1
  en = (P["entries"] + 0) / 2000.0
  if (en > 1) en = 1
  cr = (cores - 1) / 8.0
  if (cr < 0) cr = 0
  if (cr > 1) cr = 1
  tr = P["text_ratio"] + 0

  for (p = 1; p <= np; p++) {
    lv = plevel[p] / 9.0
    store = (pmethod[p] == "store" || plevel[p] == 0) ? 1 : 0
    bz = (pmethod[p] == "bzip2") ? 1 : 0
    gs = (goal == "size")
    gp = (goal == "speed")
    gb = (goal == "balanced")

    X[1] = 1
    X[2] = lg
    X[3] = en
    X[4] = (P["kind"] == "dir")
    X[5] = (P["kind"] == "zip")
    X[6] = (P["kind"] == "dmg")
    X[7] = (P["kind"] == "iso")
    X[8] = (P["kind"] == "exe")
    X[9] = (P["kind"] == "app")
    X[10] = (P["kind"] == "file")
    X[11] = tr
    X[12] = gz
    X[13] = cr
    X[14] = gs
    X[15] = gp
    X[16] = gb
    X[17] = lv
    X[18] = store
    X[19] = bz
    X[20] = gz * lv
    X[21] = gz * store
    X[22] = gz * bz
    X[23] = gs * lv
    X[24] = gp * lv
    X[25] = gp * store
    X[26] = gp * bz
    X[27] = gs * bz
    X[28] = lg * lv
    X[29] = lg * store
    X[30] = lg * bz

    for (i = 1; i <= NF_FEAT; i++) A[i] = X[i]
    for (l = 1; l <= L; l++) {
      for (j = 1; j <= D[l + 1]; j++) {
        z = B[l SUBSEP j]
        for (i = 1; i <= D[l]; i++) z += W[l SUBSEP j SUBSEP i] * A[i]
        N[j] = (l < L) ? tanh(z) : z
      }
      for (j = 1; j <= D[l + 1]; j++) A[j] = N[j]
    }

    printf "%.6f\t%d\t%s\n", A[1], plevel[p], pmethod[p]
  }
}
