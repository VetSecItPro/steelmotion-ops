#!/bin/bash
# cross-review.sh: a second-model review of the current branch before its PR.
#
# Why: in the Orca and T3 Code trial a different model reviewing Codex's code found
# 8 of 8 and 9 of 9 real defects that the author's own passing tests missed, with no false alarms.
#
# Usage: cross-review.sh [base-branch]        (default: the repo's default branch)
#   Runs, in parallel and read-only:
#     codex  -> `codex exec review --base <base>` (Codex's own review prompt) under the read-only sandbox
#     agy    -> `agy -p --mode plan` (plan mode makes no edits) on the same diff
#   Writes .reports/cross-review/<CT stamp>.<random>/{diff.patch,codex.md,agy.md,summary.txt} in the repo.
#   Prints the two reviews and a summary line. Exit 0 when at least one reviewer answered,
#   2 when the diff is empty, 1 when neither reviewer produced a review.
#   A reviewer that is missing or not signed in is reported and skipped, never fatal on its own.
# Env: CROSS_REVIEW_TIMEOUT (seconds per reviewer, default 600), CROSS_REVIEW_ONLY=codex|agy.
set -u

root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "cross-review: not in a git repo" >&2; exit 1; }
cd "$root" || exit 1
base=${1:-$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')}
base=${base:-main}
git rev-parse --verify --quiet "$base" >/dev/null || { echo "cross-review: base '$base' not found" >&2; exit 1; }

mb=$(git merge-base "$base" HEAD) && [ -n "$mb" ] || { echo "cross-review: no merge base with $base" >&2; exit 1; }
diff=$(git diff "$mb"...HEAD)
[ -n "$diff" ] || { echo "cross-review: no committed changes on this branch against $base"; exit 2; }

stamp=$(TZ=America/Chicago date '+%Y-%m-%d_%H%M%S')
# In a repo that does not ignore .reports/, the output goes inside its git folder, so it can never be committed; mktemp
# keeps two runs in the same second apart (both).
if git check-ignore -q .reports/cross-review/x; then top="$root/.reports/cross-review"
else top="$(git rev-parse --absolute-git-dir)/cross-review"; fi
mkdir -p "$top" && out=$(mktemp -d "$top/$stamp.XXXX") || { echo "cross-review: cannot write to $top" >&2; exit 1; }
printf '%s\n' "$diff" > "$out/diff.patch"
files=$(git diff --name-only "$mb"...HEAD | wc -l | tr -d ' ')
lines=$(printf '%s\n' "$diff" | wc -l | tr -d ' ')
limit=${CROSS_REVIEW_TIMEOUT:-600}
only=${CROSS_REVIEW_ONLY:-}
case "$limit" in ''|*[!0-9]*|0) echo "cross-review: CROSS_REVIEW_TIMEOUT must be a whole number of seconds above 0" >&2; exit 1 ;; esac
case "$only" in ''|codex|agy) ;; *) echo "cross-review: CROSS_REVIEW_ONLY must be codex or agy" >&2; exit 1 ;; esac

ask='Review this change set as a senior engineer who did not write it. Report only real defects: wrong
results, crashes, unhandled inputs, security holes, data loss, race conditions, broken contracts with
callers, and tests that pass without testing the claim. For each: file and line, what goes wrong, a
concrete input or state that triggers it, and the fix in one sentence. Rank most severe first. Skip
style and naming. If you find nothing real, say "No defects found" and nothing else. Do not edit files.'

# Run a reviewer in its own process group and stop the whole group at the limit, or when this script is stopped: killing
# only the reviewer left the tools it had started running. Exit 142 means timed out.
limited() {
  perl -e '
    my $t = shift; my $p = fork; die "fork: $!" unless defined $p;
    if (!$p) { setpgrp(0, 0); exec @ARGV; exit 127 }
    setpgrp($p, $p);
    my $stop = sub { my $rc = shift; kill "TERM", -$p; select(undef, undef, undef, 0.5); kill "KILL", -$p; waitpid($p, 0); exit $rc };
    $SIG{ALRM} = sub { $stop->(142) }; $SIG{TERM} = $SIG{INT} = $SIG{HUP} = sub { $stop->(143) };
    alarm $t; waitpid($p, 0); my $s = $?; alarm 0;
    exit(($s & 127) ? 128 + ($s & 127) : $s >> 8)' "$limit" "$@"
}

run_codex() {
  command -v codex >/dev/null || { echo "SKIPPED: codex not installed" > "$out/codex.md"; return; }
  limited codex exec review --base "$base" -c sandbox_mode='"read-only"' -o "$out/codex.md" \
    </dev/null > "$out/codex.raw" 2>&1
  echo "rc=$?" > "$out/codex.rc"
  # -o writes only Codex's final review; the full session log stays in codex.raw for debugging.
  # An empty review is no review, even with rc 0: the log must not stand in for it.
  [ -s "$out/codex.md" ] || : > "$out/codex.md"
}

# agy gets a later limit of its own, so the one here always decides and reports it as a timeout.
run_agy() {
  command -v agy >/dev/null || { echo "SKIPPED: agy not installed" > "$out/agy.md"; return; }
  # agy takes the prompt as one argument (-p=...); a diff over 400 KB is cut and the cut is stated.
  local d; d=$(head -c 400000 "$out/diff.patch")
  [ "$(wc -c < "$out/diff.patch")" -gt 400000 ] && d="$d
[diff cut at 400 KB; review what is shown and say that the rest was not seen]"
  limited agy --mode plan --print-timeout "$((limit + 30))s" \
    -p="$ask

Base: $base. The unified diff below is the complete change set. Do not run any tools or commands:
review from the diff alone, and say so where a finding needs code the diff does not show.

$d" </dev/null > "$out/agy.md" 2>&1
  echo "rc=$?" > "$out/agy.rc"
}

echo "cross-review: $files files, $lines diff lines, base $base, reviewers: ${only:-codex and agy}"
[ "$only" = agy ] || run_codex &
[ "$only" = codex ] || run_agy &
wait

answered=0
for r in codex agy; do
  [ -n "$only" ] && [ "$only" != "$r" ] && continue
  f="$out/$r.md"
  rc=$(sed 's/rc=//' "$out/$r.rc" 2>/dev/null || echo skipped)
  size=$( [ -f "$f" ] && wc -c < "$f" | tr -d ' ' || echo 0)
  verdict="ok"
  if [ "$rc" = skipped ] || grep -q '^SKIPPED:' "$f" 2>/dev/null; then verdict="skipped"
  elif [ "$rc" = 142 ]; then verdict="timed out after ${limit}s"
  elif [ "$rc" != 0 ]; then verdict="failed (rc $rc)"
  elif [ "$size" -eq 0 ]; then verdict="no review (empty answer, rc 0)"
  # agy exits 0 when headless mode denies a tool and it gives up: that is no review (seen 2026-12-13).
  # Only a short answer can be a refusal: a real review may quote these words from the code it read.
  elif [ "$size" -lt 600 ] && grep -qiE 'no output produced|auto-denied|not signed in|login required' "$f"; then verdict="no review (see $r.md)"
  elif [ "$size" -lt 40 ] && ! grep -qiE 'no defects|does not (alter|introduce)' "$f"; then verdict="too short to be a review (see $r.md)"
  else answered=$((answered + 1)); fi
  echo "$r: $verdict, $size bytes" >> "$out/summary.txt"
  printf '\n===== %s (%s) =====\n' "$r" "$verdict"
  tail -c 12000 "$f" 2>/dev/null
  [ "$size" -gt 0 ] || tail -c 1500 "$out/$r.raw" 2>/dev/null
done
printf '\n===== summary =====\n'; cat "$out/summary.txt"; echo "saved: $out"
[ "$answered" -gt 0 ] || exit 1
exit 0
