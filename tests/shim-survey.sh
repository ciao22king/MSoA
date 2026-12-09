#!/bin/bash
# tools/shim-survey.sh must take a path with a space as one argument.
# Inputs used to be joined into one string and word-split by the for loop,
# so "/tmp/My App.app" became two nonexistent paths, the survey found
# nothing, and it still exited 0 with an empty report. otool/nm/file are
# stubbed so the test needs no macOS binaries.
#   ./tests/shim-survey.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-survey-test.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

fail=0
check() { if [ "$1" = "1" ]; then printf 'PASS  %s\n' "$2"; else printf 'FAIL  %s\n' "$2"; fail=1; fi; }

mkdir -p "$work/bin" "$work/My App.app/Contents/MacOS" "$work/NoSpace.app/Contents/MacOS"
cat >"$work/bin/sw_vers" <<'STUB'
#!/bin/sh
printf '14.0\n'
STUB
cat >"$work/bin/nm" <<'STUB'
#!/bin/sh
printf '(undefined) external _Foo (from UniformTypeIdentifiers)\n'
STUB
cat >"$work/bin/otool" <<'STUB'
#!/bin/sh
printf 'x\n'
STUB
cat >"$work/bin/file" <<'STUB'
#!/bin/sh
printf 'Mach-O 64-bit executable\n'
STUB
printf '#!/bin/sh\nexit 0\n' >"$work/My App.app/Contents/MacOS/MyApp"
printf '#!/bin/sh\nexit 0\n' >"$work/NoSpace.app/Contents/MacOS/NoSpace"
chmod +x "$work/bin/"* "$work/My App.app/Contents/MacOS/MyApp" "$work/NoSpace.app/Contents/MacOS/NoSpace"

out=$(PATH="$work/bin:$PATH" bash "$root/tools/shim-survey.sh" --target 10.15 "$work/My App.app" 2>&1)
rc=$?
check "$([ "$rc" = "0" ] && echo 1 || echo 0)" "spaced path: survey exits clean (rc=$rc)"
printf '%s\n' "$out" | grep -q $'^UniformTypeIdentifiers\t1\t1\t1\tc$' && check 1 "spaced path: the gated framework is reported" || check 0 "spaced path: the gated framework is reported (got: $out)"

out=$(PATH="$work/bin:$PATH" bash "$root/tools/shim-survey.sh" --target 10.15 "$work/NoSpace.app" 2>&1)
printf '%s\n' "$out" | grep -q $'^UniformTypeIdentifiers\t1\t1\t1\tc$' && check 1 "no-space path still reported" || check 0 "no-space path still reported (got: $out)"

out=$(bash "$root/tools/shim-survey.sh" --target 2>&1)
rc=$?
check "$([ "$rc" != "0" ] && echo 1 || echo 0)" "--target without a value is refused (rc=$rc)"

[ "$fail" = "0" ] || exit 1
printf 'shim-survey: clean\n'
