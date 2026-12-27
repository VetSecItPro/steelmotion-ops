#!/usr/bin/env python3
"""Fold /gh-ship's pending history rows into the repo's history file. Stage 2.5, item 6.

    python3 ~/.claude/skills/gh-ship/history-fold.py [repo]          # fold, before the commit
    python3 ~/.claude/skills/gh-ship/history-fold.py --done [repo]   # after the commit succeeds
    python3 ~/.claude/skills/gh-ship/history-fold.py --check [repo]  # Stage 13, after writing the row

History lives at `.reports/gh-ship/history.json` (gitignored, 2026-11-05). A repo that chose to
TRACK its history keeps the legacy `.gh-ship-history.json` at its root, and this script uses that file
whenever git tracks it (two repos did on 2026-11-05).

Stage 13 never commits: when the history file is tracked, it appends its row to
`.git/gh-ship-history.pending.json` instead, and the NEXT run must fold those rows into its own
commit. That fold was prose until 2026-10-18, so it is a script with known-answer tests (`history-fold-test.py`) and a printed count.

Fold: appends pending rows in order, skips any already present, keeps the file's indentation,
writes atomically, and leaves the pending file in place. --done: removes the pending file only
when every pending row is in the history file as committed at HEAD.

--check: validates the newest history row and every pending row against the schema in recovery.md:
the required keys and one `outcome` word from OUTCOMES. On 2026-12-07, 139 of 583 rows across 17 repos had
no outcome and the rest used about 25 spellings, so the history could not be counted; old rows are left as
they are (a dated record), new ones must pass.

Exit codes: 0 ok, 2 refused (damaged JSON: nothing changed), 3 --done refused (not committed yet),
4 --check found an invalid row.
"""
import json, os, subprocess, sys, tempfile

args = [a for a in sys.argv[1:] if not a.startswith("--")]
done = "--done" in sys.argv[1:]
check = "--check" in sys.argv[1:]
OUTCOMES = ("success", "pushed-only", "blocked-on-human", "blocked-on-operator", "review-unresolved",
            "ci-unfixable", "nothing-to-ship", "aborted", "rolled-back", "failed")
REQUIRED = ("run_id", "branch", "outcome")
repo = os.path.abspath(args[0] if args else ".")


def git(*a):
    r = subprocess.run(["git", "-C", repo, *a], capture_output=True, text=True)
    return r.returncode, r.stdout


rc, gitdir = git("rev-parse", "--absolute-git-dir")
if rc != 0:
    print(f"gh-ship history fold: REFUSING, {repo} is not a git repo")
    sys.exit(2)
gitdir = gitdir.strip()
LEGACY, CURRENT = ".gh-ship-history.json", os.path.join(".reports", "gh-ship", "history.json")
rel = LEGACY if git("ls-files", "--error-unmatch", LEGACY)[0] == 0 else CURRENT
hist_path = os.path.join(repo, rel)
pend_path = os.path.join(gitdir, "gh-ship-history.pending.json")


def load(path, what):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (ValueError, OSError) as e:
        print(f"gh-ship history fold: REFUSING, {what} is not valid JSON ({e}); nothing changed")
        sys.exit(2)


def runs_of(doc):
    return doc if isinstance(doc, list) else doc.setdefault("runs", [])


def key(row):
    return json.dumps(row, sort_keys=True, ensure_ascii=False)


def problems(row):
    if not isinstance(row, dict):
        return ["not an object"]
    out = [f"missing {k}" for k in REQUIRED if not row.get(k)]
    if row.get("outcome") and row["outcome"] not in OUTCOMES:
        out.append(f"outcome {str(row['outcome'])[:40]!r} is not one of {', '.join(OUTCOMES)}")
    return out


if check:
    # A tracked repo writes this run's row to pending, so pending rows are what is new; the newest history
    # row is then a past, dated record and is never judged. With nothing pending (the gitignored file,
    # appended in place), the newest history row is this run's.
    rows = []
    if os.path.exists(pend_path):
        pdoc = load(pend_path, "the pending file")
        rows += [(f"pending row {i + 1}", r) for i, r in enumerate(pdoc if isinstance(pdoc, list) else pdoc.get("runs", []))]
    elif os.path.exists(hist_path):
        hruns = runs_of(load(hist_path, rel))
        rows += [("newest history row", hruns[-1])] if hruns else []
    bad = [(where, p) for where, r in rows for p in problems(r)]
    for where, p in bad:
        print(f"gh-ship history check: {where}: {p}")
    if not rows:
        print("gh-ship history check: REFUSING, no row to check (write the Stage 13 row first)")
        sys.exit(4)
    print(f"gh-ship history check: {len(rows)} row(s) checked, {len(bad)} problem(s)")
    sys.exit(4 if bad else 0)

if not os.path.exists(pend_path):
    print("gh-ship history fold: waiting rows: 0")
    sys.exit(0)

pending = load(pend_path, "the pending file")
pending = pending if isinstance(pending, list) else pending.get("runs", [])

if done:
    rc, committed = git("show", f"HEAD:{rel}")
    try:
        have = {key(r) for r in runs_of(json.loads(committed))} if rc == 0 else set()
    except ValueError:
        have = set()
    missing = [r for r in pending if key(r) not in have]
    if missing:
        print(f"gh-ship history fold: REFUSING --done, {len(missing)} pending row(s) not committed at HEAD; pending kept")
        sys.exit(3)
    os.remove(pend_path)
    print(f"gh-ship history fold: done, {len(pending)} row(s) committed, pending file removed")
    sys.exit(0)

if os.path.exists(hist_path):
    with open(hist_path, encoding="utf-8") as f:
        raw = f.read()
    hist = load(hist_path, rel)
else:
    raw, hist = "", {"schema_version": 2, "runs": []}

runs = runs_of(hist)
have = {key(r) for r in runs}
added = skipped = 0
for row in pending:
    if key(row) in have:
        skipped += 1
        continue
    runs.append(row)
    have.add(key(row))
    added += 1

indent = 2
for line in raw.splitlines()[1:]:
    stripped = line.lstrip(" ")
    if stripped and stripped != line:
        indent = len(line) - len(stripped)
        break
if raw and "\n" not in raw.strip():
    indent = None  # the file was compact; keep it compact

os.makedirs(os.path.dirname(hist_path), exist_ok=True)
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(hist_path), prefix=".history.", suffix=".tmp")
with os.fdopen(fd, "w", encoding="utf-8") as f:
    json.dump(hist, f, indent=indent, ensure_ascii=False)
    f.write("\n")
os.replace(tmp, hist_path)

rc, _ = git("ls-files", "--error-unmatch", rel)
tracked = f"tracked: stage {rel} in this commit" if rc == 0 else "untracked (history file is not in git)"
print(f"gh-ship history fold: waiting rows: {len(pending)}, folded: {added}, already present: {skipped}; {tracked}; "
      f"after the commit run with --done")
