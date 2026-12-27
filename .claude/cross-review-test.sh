#!/bin/bash
# Offline tests for cross-review.sh: stand-in codex and agy binaries on PATH, so no model
# is called and no quota is spent. Each case states the verdict and exit code it must produce.
# Run: bash ~/.claude/cross-review-test.sh
set -u
X="$(cd "$(dirname "$0")" && pwd)/cross-review.sh"  # the checkout in CI, ~/.claude on the Mac
T=$(mktemp -d) && [ -d "$T" ] || { echo "cross-review-test: no temp dir" >&2; exit 1; }
trap 'command rm -rf "$T"' EXIT
fails=0; n=0
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null  # a global ignore file must not decide case 12

repo() {  # a repo with main plus a branch "work" holding one commit, or none when $1 = empty
  local r="$T/repo$RANDOM"; mkdir -p "$r"; cd "$r" || exit 1
  git init -q -b main; echo a > f.txt; git add f.txt; git -c user.name=t -c user.email=t@t commit -qm seed
  git checkout -qb work
  [ "${1:-}" = empty ] || { echo b >> f.txt; git -c user.name=t -c user.email=t@t commit -qam change; }
}

fake() {  # fake <name> <exit code> <text>: codex writes its -o file like the real one; agy prints
  local bin="$T/bin"; mkdir -p "$bin"
  if [ "$1" = codex ]; then
    cat > "$bin/codex" <<EOF
#!/bin/bash
o=""; while [ \$# -gt 0 ]; do [ "\$1" = -o ] && o=\$2; shift; done
[ -n "\$o" ] && printf '%s' "$3" > "\$o"
echo "session log line"; exit $2
EOF
  else
    printf '#!/bin/bash\nprintf "%%s" %q\nexit %s\n' "$3" "$2" > "$bin/agy"
  fi
  chmod +x "$bin/$1"
}

check() {  # check <name> <expected exit> <grep pattern the output must hold> [env...]
  local name=$1 want=$2 pat=$3; shift 3
  local got out
  out=$(env PATH="$T/bin:/usr/bin:/bin" "$@" "$X" main 2>&1); got=$?
  n=$((n + 1))
  if [ "$got" = "$want" ] && printf '%s' "$out" | grep -qE "$pat"; then echo "PASS $name"
  else fails=$((fails + 1)); echo "FAIL $name (exit $got, want $want; pattern '$pat')"; printf '%s\n' "$out" | tail -8; fi
}

reset_bin() { command rm -rf "$T/bin"; mkdir -p "$T/bin"; }

# 1 both reviewers report defects
reset_bin; fake codex 0 "[P1] pay.py:5 divides by 10, an 18 percent tip becomes 180 percent"; fake agy 0 "1. pay.py:5 wrong divisor: split_bill(100,2,18) returns 140"
repo; check "both answer (codex)" 0 'codex: ok'
repo; check "both answer (agy)" 0 'agy: ok'
# 2 a short no-defects answer is a review, not a failure (seen live 2026-12-13)
reset_bin; fake codex 0 "No defects found"; fake agy 0 "No defects found"
repo; check "short no-defects counts as a review" 0 'agy: ok'
# bad settings stop before any reviewer runs
repo; check "non-numeric timeout refused" 1 'whole number' CROSS_REVIEW_TIMEOUT='1; system("id")'
repo; check "unknown reviewer refused" 1 'codex or agy' CROSS_REVIEW_ONLY=Codex
# 3 agy denies its own tool and exits 0: no review
reset_bin; fake codex 0 "[P2] something real at f.txt:1 with a trigger and a fix"; fake agy 0 'jetski: no output produced - a tool required the "command" permission, so it was auto-denied.'
repo; check "agy tool denial is not a review" 0 'agy: no review'
# 4 neither answers: exit 1
reset_bin; fake codex 3 ""; fake agy 0 "no output produced, auto-denied"
repo; check "no reviewer answered exits 1" 1 'codex: failed'
# 5 a reviewer that is not installed is skipped, the other still counts
reset_bin; fake codex 0 "[P1] f.txt:1 a real finding with a trigger and a one-line fix"
repo; check "missing agy is skipped" 0 'agy: skipped'
# 6 a reviewer that hangs is cut off at the timeout
reset_bin; fake codex 0 "[P1] f.txt:1 a real finding with a trigger and a one-line fix"; printf '#!/bin/bash\nsleep 30\n' > "$T/bin/agy"; chmod +x "$T/bin/agy"
repo; check "hung reviewer times out" 0 'agy: timed out' CROSS_REVIEW_TIMEOUT=2
# 7 nothing committed on the branch: exit 2, no reviewer called
reset_bin; printf '#!/bin/bash\ntouch %q/called; exit 0\n' "$T" > "$T/bin/codex"; chmod +x "$T/bin/codex"
repo empty; check "empty diff exits 2" 2 'no committed changes'
[ -e "$T/called" ] && { fails=$((fails + 1)); echo "FAIL empty diff still called a reviewer"; }
# 8 CROSS_REVIEW_ONLY runs one reviewer
reset_bin; fake codex 0 "[P1] f.txt:1 a real finding with a trigger and a one-line fix"; printf '#!/bin/bash\ntouch %q/agycalled; exit 0\n' "$T" > "$T/bin/agy"; chmod +x "$T/bin/agy"
repo; check "only codex" 0 'reviewers: codex' CROSS_REVIEW_ONLY=codex
[ -e "$T/agycalled" ] && { fails=$((fails + 1)); echo "FAIL CROSS_REVIEW_ONLY=codex still called agy"; }

# 9: rc 0 with an empty answer is no review, whatever the session log holds
reset_bin; fake codex 0 ""; fake agy 0 "1. f.txt:1 a real finding with a trigger and a one-line fix"
repo; check "empty codex answer is not a review" 0 'codex: no review \(empty'
# 10 a long real review that quotes a denial phrase still counts
reset_bin; fake codex 0 "No defects found"; fake agy 0 "1. hook.py:9 prints 'auto-denied' for allowed tools. $(printf 'The branch is inverted. %.0s' $(seq 1 40))"
repo; check "a review quoting a denial phrase counts" 0 'agy: ok'
# 11 a timeout stops what the reviewer started, not only the reviewer
reset_bin; fake codex 0 "No defects found"
printf '#!/bin/bash\n(sleep 4; touch %q/orphan) &\nsleep 30\n' "$T" > "$T/bin/agy"; chmod +x "$T/bin/agy"
repo; check "timeout with a child running" 0 'agy: timed out' CROSS_REVIEW_TIMEOUT=1; sleep 4
[ ! -e "$T/orphan" ] || { fails=$((fails + 1)); echo "FAIL the reviewer's child outlived the timeout"; }
# 12 output never lands where git would commit it; an ignoring repo keeps .reports/; two quick runs do not share a folder
reset_bin; fake codex 0 "No defects found"; fake agy 0 "No defects found"
repo; check "repo not ignoring .reports" 0 'saved: .*/\.git/cross-review/'
[ -z "$(git status --porcelain)" ] || { fails=$((fails + 1)); echo "FAIL output shows up in git status"; }
repo; echo '.reports/' > .git/info/exclude; check "repo ignoring .reports" 0 'saved: .*/\.reports/cross-review/'
check "second run at once" 0 'saved:'; [ "$(ls .reports/cross-review | wc -l | tr -d ' ')" = 2 ] || { fails=$((fails + 1)); echo "FAIL two runs shared a folder"; }

echo "$((n - fails)) of $n passed"
[ "$fails" -eq 0 ]
