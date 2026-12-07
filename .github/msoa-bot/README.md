# MSoA-Bot

A workflow (`.github/workflows/msoa-bot.yml`) and a script (`run.sh` here) that
check every pull request against `main` and comment a table with the result.
It runs on `opened`, `synchronize`, `reopened` and `ready_for_review`, with the
`GITHUB_TOKEN` of the Actions run: no separate app, no extra token. It shows up
as `github-actions[bot]`.

## What it checks

| Check | What it refuses |
| --- | --- |
| `size` | more than 400 changed lines in total, more than 40 files |
| `paths` | a file outside `docs/`, `lib/`, `bin/`, `data/`, `win/`, `tests/`, `tools/`, `packaging/`, `.github/`, or outside `README*`, `LICENSE`, the `setup.*` scripts, `install.*`, `uninstall.sh` |
| `workflow` | a change under `.github/workflows/` from anyone but `ciao22king` |
| `binaries` | a binary file, or a file added over 1 MB |
| `secrets` | private keys, GitHub, Slack, AWS and OpenAI tokens in the added lines (the value is never printed, only file and line) |
| `syntax` | `bash -n` for every changed `.sh`, `sh -n` and `bash -n` for `bin/msoa`, `py_compile` for `.py`, `json.load` for `.json`, `yaml.safe_load` for `.yml`/`.yaml`; `.c` is skipped, there is no Windows compiler on the runner |
| `shellcheck` | `shellcheck -S error` on the changed `.sh` files, when shellcheck is installed |

## When it merges

Only when every check passes **and** the author is `ciao22king` **or** the pull
request carries the label `msoa-bot:trusted`. It then squash-merges, with the
pull request's own title as the commit subject, deletes the branch, and comments
that the pull request was merged by MSoA-Bot.

Every check passing but no trust means no merge: the comment says everything is
green and asks for a maintainer or the label.

## When it rejects

Label `msoa-bot:rejected` plus a comment with the table and one line per failed
check. Rejecting never closes the pull request, never deletes anything and never
merges: the author corrects and pushes, and the label stays until someone removes
it.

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
