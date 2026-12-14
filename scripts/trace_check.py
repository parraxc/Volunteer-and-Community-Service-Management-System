#!/usr/bin/env python3
"""Check the traceability matrix (docs/traceability.csv).

For every requirement (FR, NFR, RQ) the matrix names a design decision, the
database objects and files that implement it, and the tests that prove it.
This script confirms, for one verification log:

  * every object named exists (database objects are read from the live schema,
    files from git),
  * every test named is a PASS line in the log (a name may use * as a wildcard),
  * evidence files named exist (required with --release),
  * the matrix and the requirements document list the same IDs,
  * with --tag: the log was written for the commit the tag points at, on a
    clean worktree, and nothing outside docs/ changed since.

It prints one result per requirement and exits 1 if anything failed.
"""
import argparse, csv, fnmatch, glob, re, subprocess, sys
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OBJECT_QUERY = """
SELECT CONCAT('table:',LOWER(table_name)) FROM information_schema.tables
  WHERE table_schema='volunteer_db' AND table_type='BASE TABLE'
UNION ALL SELECT CONCAT('view:',LOWER(table_name)) FROM information_schema.views
  WHERE table_schema='volunteer_db'
UNION ALL SELECT CONCAT(LOWER(routine_type),':',LOWER(routine_name)) FROM information_schema.routines
  WHERE routine_schema='volunteer_db'
UNION ALL SELECT DISTINCT CONCAT('trigger:',LOWER(event_object_table)) FROM information_schema.triggers
  WHERE trigger_schema='volunteer_db'
"""


def split(cell):
    return [x.strip() for x in cell.split('|') if x.strip()]


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, cwd=ROOT, **kw)


def load_matrix(path):
    with open(path, newline='') as fh:
        return list(csv.DictReader(fh))


def load_log(path):
    text = Path(path).read_text(errors='replace')
    passed, failed = set(), set()
    for line in text.splitlines():
        m = re.match(r'^PASS  (.+?)\s*$', line)
        if m:
            passed.add(m.group(1))
            continue
        m = re.match(r'^FAIL  (.*?)(?:   \(.*\))?\s*$', line)
        if m:
            failed.add(m.group(1))
    commit = re.search(r'^commit:\s+([0-9a-f]{40})', text, re.M)
    dirty = re.search(r'^worktree:\s+DIRTY', text, re.M) is not None
    return passed, failed, (commit.group(1) if commit else None), dirty


def load_objects(cnf, from_file):
    if from_file:
        return {l.strip().lower() for l in Path(from_file).read_text().splitlines() if l.strip()}
    cp = run(['mysql', f'--defaults-extra-file={cnf}', '-N', '-B', '-e', OBJECT_QUERY])
    if cp.returncode != 0:
        sys.exit('cannot read the live schema: ' + cp.stderr.strip())
    return {l.strip().lower() for l in cp.stdout.splitlines() if l.strip()}


def tracked_files(include_untracked):
    args = ['git', 'ls-files', '--cached']
    if include_untracked:
        args += ['--others', '--exclude-standard']
    return set(run(args).stdout.splitlines())


def name_matches(pattern, names):
    rx = re.compile('^' + '.*'.join(re.escape(p) for p in pattern.split('*')) + '$')
    return [n for n in names if rx.match(n)]


def check_object(obj, db_objects, files):
    kind, _, name = obj.partition(':')
    if kind == 'file':
        return bool(fnmatch.filter(files, name))
    if kind == 'history':
        return f'table:{name.lower()}history' in db_objects
    return f'{kind}:{name}'.lower() in db_objects


def frd_ids(path):
    text = Path(path).read_text()
    return set(re.findall(r'^\|\s*((?:FR|NFR|RQ)-\d+)\s*\|', text, re.M))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--log', required=True, help='verification log (logs/verify_*.log or release log)')
    ap.add_argument('--matrix', default=str(ROOT / 'docs/traceability.csv'))
    ap.add_argument('--cnf', default=str(Path.home() / '.volunteer_build.cnf'))
    ap.add_argument('--objects-from', help='read database objects from a file instead of MySQL (testing)')
    ap.add_argument('--frd', help='requirements document; its IDs must match the matrix')
    ap.add_argument('--tag', help='release tag the log must belong to')
    ap.add_argument('--release', action='store_true', help='evidence files are required, not pending')
    ap.add_argument('--in-progress', action='store_true', help='the log is still being written by verify_live')
    ap.add_argument('--self', dest='self_test', default='', help='test name to skip while --in-progress (the caller)')
    ap.add_argument('--out', help='write the result table to this markdown file')
    a = ap.parse_args()

    problems = []
    rows = load_matrix(a.matrix)
    passed, failed, log_commit, dirty = load_log(a.log)
    db_objects = load_objects(a.cnf, a.objects_from)
    files = tracked_files(include_untracked=not a.release)

    # ---- log versus tag -------------------------------------------------
    header = [f'log:      {a.log}', f'commit:   {log_commit or "(none recorded)"}']
    if not log_commit:
        problems.append('the log records no commit')
    if a.tag:
        cp = run(['git', 'rev-parse', f'{a.tag}^{{commit}}'])
        tag_commit = cp.stdout.strip()
        header.append(f'tag:      {a.tag} -> {tag_commit or "NOT FOUND"}')
        if cp.returncode != 0:
            problems.append(f'tag {a.tag} does not exist')
        elif log_commit != tag_commit:
            problems.append(f'the log was written for {log_commit}, but {a.tag} is {tag_commit}')
        if dirty:
            problems.append('the log was written on a dirty worktree')
        if cp.returncode == 0:
            changed = run(['git', 'diff', '--name-only', a.tag, 'HEAD']).stdout.split()
            outside = [f for f in changed if not f.startswith('docs/')]
            if outside:
                problems.append('files outside docs/ changed since the tag: ' + ', '.join(outside[:5]))
    elif dirty and not a.in_progress:
        header.append('worktree: DIRTY (this result is not tied to a clean commit)')

    # ---- requirements document ------------------------------------------
    ids = [r['id'] for r in rows]
    if len(ids) != len(set(ids)):
        problems.append('duplicate IDs in the matrix')
    frd = a.frd
    if not frd:
        for cand in ('Functional Requirements.md', 'docs/Functional Requirements.md', 'Functional_Requirements.md', 'docs/Functional_Requirements.md'):
            if (ROOT / cand).exists():
                frd = str(ROOT / cand)
                break
    if frd and Path(frd).exists():
        doc = frd_ids(frd)
        if set(ids) - doc:
            problems.append('in the matrix but not in the requirements document: ' + ', '.join(sorted(set(ids) - doc)))
        if doc - set(ids):
            problems.append('in the requirements document but not in the matrix: ' + ', '.join(sorted(doc - set(ids))))
    else:
        header.append('requirements document: not found, ID comparison skipped')

    # ---- every requirement ------------------------------------------------
    results = []
    for r in rows:
        why = []
        status = 'PASS'
        if not r['design_decision'].strip():
            why.append('no design decision')
        objs = split(r['objects'])
        tests = split(r['test_ids'])
        evid = split(r['evidence'])
        if not objs:
            why.append('no object')
        for o in objs:
            if not check_object(o, db_objects, files):
                why.append(f'object missing: {o}')
        if not tests and not evid:
            why.append('no test and no evidence')
        for t in tests:
            if a.in_progress and t == a.self_test:
                continue
            hits = name_matches(t, passed)
            bad = name_matches(t, failed)
            if bad:
                why.append(f'test FAILED: {bad[0]}')
            elif not hits:
                why.append(f'test not passed in the log: {t}')
        pending = False
        for e in evid:
            if not glob.glob(str(ROOT / e)):
                if a.release:
                    why.append(f'evidence missing: {e}')
                else:
                    pending = True
        if why:
            status = 'FAIL'
        elif pending:
            status = 'PENDING'
        results.append((r['id'], r['type'], status, len(tests), why))

    # ---- report -----------------------------------------------------------
    for h in header:
        print(h)
    print()
    for rid, typ, status, nt, why in results:
        print(f'{rid:7} {status:8} {nt} test(s)')
        for w in why:
            print(f'          - {w}')
    n_fail = sum(1 for x in results if x[2] == 'FAIL')
    n_pend = sum(1 for x in results if x[2] == 'PENDING')
    print()
    for p in problems:
        print('PROBLEM:', p)
    print(f'{len(results)} requirements: {len(results) - n_fail - n_pend} traced and passed, '
          f'{n_pend} pending evidence, {n_fail} failed; {len(problems)} problem(s)')

    if a.out:
        with open(a.out, 'w') as fh:
            fh.write('# Traceability result\n\n')
            for h in header:
                fh.write(f'- {h}\n')
            fh.write(f'- generated: {datetime.now():%Y-%m-%d %H:%M}\n\n')
            fh.write('| Requirement | Result | Tests | Notes |\n|---|---|---|---|\n')
            for rid, typ, status, nt, why in results:
                fh.write(f'| {rid} | {status} | {nt} | {"; ".join(why)} |\n')
            for p in problems:
                fh.write(f'\nPROBLEM: {p}\n')
    return 1 if (n_fail or problems) else 0


if __name__ == '__main__':
    sys.exit(main())
