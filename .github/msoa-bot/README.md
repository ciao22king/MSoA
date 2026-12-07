# MSoA-Bot

A workflow (`.github/workflows/msoa-bot.yml`) and a script (`run.sh` here) that
check every pull request against `main` and comment a table with the result.
It runs on `opened`, `synchronize`, `reopened` and `ready_for_review`, with the
`GITHUB_TOKEN` of the Actions run: no separate app, no extra token. It shows up
as `github-actions[bot]`.

## What it checks

| Check | What it refuses |
| --- | --- |
| `size` | more than 200 changed lines and 20 files from a `BASE` author, more than 400 and 40 from anyone else |
| `description` | a `BASE` author whose pull request body says nothing (under 20 characters) |
| `paths` | a file outside `docs/`, `lib/`, `bin/`, `data/`, `win/`, `tests/`, `tools/`, `packaging/`, `.github/`, or outside `README*`, `LICENSE`, the `setup.*` scripts, `install.*`, `uninstall.sh` |
| `workflow` | a change under `.github/workflows/` from anyone but `ciao22king` |
| `binaries` | a binary file, or a file added over 1 MB |
| `secrets` | private keys, GitHub, Slack, AWS and OpenAI tokens in the added lines (the value is never printed, only file and line) |
| `syntax` | `bash -n` for every changed `.sh`, `sh -n` and `bash -n` for `bin/msoa`, `py_compile` for `.py`, `json.load` for `.json`, `yaml.safe_load` for `.yml`/`.yaml`; `.c` is skipped, there is no Windows compiler on the runner |
| `shellcheck` | `shellcheck -S warning` for `BASE`, `-S error` for `KNOWN`, on the changed `.sh` files, when shellcheck is installed |
| `ai` | a risk of 0.80 or more from the reviewer: `WARN` between 0.55 and 0.79 is reported but does not block |

## The AI reviewer

`lib/msoa/ai/review.py` reads the **whole** diff of the pull request (every
file, not the first page) and puts a risk on it, the same way MSoA-0.5B puts a
score on a compression plan: a fixed vector of features, the weights in a data
file, one number in 0..1 and the signals that moved it.

The two files that define it:

- `lib/msoa/ai/review.py` — the features and the scoring, standard library only.
- `data/ai/review-weights.tsv` — one `name<TAB>weight<TAB>comment` per signal,
  so tuning the reviewer is a data change and not a code change.

The features are what a diff can show: which paths it touches (`docs`, `tests`,
`lib/msoa`, `bin`, `win`, `data`, `packaging`, `.github/workflows`), whether it
adds binaries or deletes files, its size, and the shapes of shell that break a
machine (`sudo`, `rm -rf`, `curl | sh`, `eval`, `chmod 777`, `launchctl`,
`defaults write`, `osascript`) plus the same secret patterns the `secrets` check
scans. The score is `sigmoid(sum of the active weights)`, and the three
verdicts are:

| Verdict | Score | In the table | Merge |
| --- | --- | --- | --- |
| `low` | below 0.55 | `ai | PASS` | unaffected |
| `warn` | 0.55 to 0.79 | `ai | WARN` | allowed; the comment ends with `attenzione: il revisore segnala <signals>` |
| `high` | 0.80 and above | `ai | FAIL` | blocked like any other failure, and a `TRUSTED` author is reset |

If the reviewer or its weights are missing, or the diff cannot be read, the row
is `ai | SKIP | revisore non disponibile` and nothing else changes: the bot
never breaks because of the reviewer. `tests/review.sh` checks the two ends of
the scale on throwaway repositories.

## Reputation

The bot remembers nothing except `.github/msoa-bot/state.json`, and it counts
what an author has already landed. The level comes from the pull requests that
were merged in this repository (`gh search prs --author <login> --merged`), and
is printed on every comment:

    autore @someone — livello KNOWN (3 PR mergiate)

| Level | Merged pull requests | Checks | Auto-merge |
| --- | --- | --- | --- |
| `BASE` | 0 | `size` (200 lines, 20 files), `description`, `paths`, `workflow`, `binaries`, `secrets`, `syntax`, `shellcheck -S warning` | only if the author is `ciao22king` |
| `KNOWN` | 1 to 9 | `size` (400 lines, 40 files), `paths`, `workflow`, `binaries`, `secrets`, `syntax`, `shellcheck -S error` | yes |
| `TRUSTED` | 10 or more | `size`, `paths`, `secrets`, `syntax`; `workflow`, `binaries` and `shellcheck` are reported as `SKIP` | yes |

If the search for merged pull requests fails the author counts as `BASE`: a
broken API must never look like a good reputation.

The label `msoa-bot:trusted` forces `TRUSTED` whatever the count says. That is
the manual override, for the occasional contributor whose number has not caught
up yet.

**Reset.** A `TRUSTED` author who fails a check loses the reputation: the bot
stamps the current UTC time under `resets["<login>"]` in `state.json`, commits
it to `main` through the contents API with the message `MSoA-Bot: azzera la
reputazione di <login>`, and says so in the comment. From then on only pull
requests created after that stamp count, so the next one starts again from
`BASE`. A `BASE` or `KNOWN` author who fails changes nothing in the file.

## When it merges

Only when every check passes **and** the author is `ciao22king`, **or** the
level is `KNOWN`/`TRUSTED` (the label forces `TRUSTED`). It then squash-merges,
with the pull request's own title as the commit subject, deletes the branch, and
comments that the pull request was merged by MSoA-Bot.

A `BASE` author outside `ciao22king` passing every check gets no merge: the
comment says everything is green and asks for a maintainer or the label.

## When it rejects

Label `msoa-bot:rejected` plus a comment with the table and one line per failed
check. Rejecting never closes the pull request, never deletes anything and never
merges: the author corrects and pushes, and the label stays until someone removes
it. If the author was `TRUSTED`, the reputation is reset as described above.

## Adding the label

Labels named in the comments have to exist on the repository. Create them once:

    gh label create "msoa-bot:trusted"  --description "MSoA-Bot may merge this pull request" --color 0E8A16
    gh label create "msoa-bot:rejected" --description "MSoA-Bot found a failing check"        --color B60205

Then, on a trusted pull request, either the maintainer adds `msoa-bot:trusted`
from the sidebar or:

    gh pr edit <number> --add-label "msoa-bot:trusted"

The label is read on the next event (`synchronize`, `reopened`,
`ready_for_review`), so push or reopen after adding it.

## Pull requests from forks

The job runs only on pull requests whose branch is in this repository. Actions
hands a fork a read-only `GITHUB_TOKEN`, so the bot could neither comment nor
merge there; on those pull requests the check is skipped instead of failing, and
a maintainer looks at them by hand. A pull request becomes bot-checked once its
branch is pushed into this repository.

## What it never does

No releases, no tags, no `git push --force`, no `gh pr close`, and no merge of a
pull request with a failing check. Drafts and the pull requests of
`dependabot[bot]` and `renovate[bot]` get a comment and are left alone.
