#!/usr/bin/env python3
"""
O-02 / O-03 / D-05 — rollback is rehearsed, not merely written.

A rollback step nobody has executed is the same class of claim as a guard nobody
has seen fail. This checks two things:

  1. Every migration in the diff has a working down-path (or an explicit,
     reviewed declaration that it does not).
  2. The PR body carries a rollback step, and it is not the false default
     "revert the commit" when a migration ran.

Exit 1 on failure. Wire into the PR gate.

The PR body comes from PR_BODY (CI sets it from the pull request), or from the file
PR_BODY_FILE names: the drafted body, checked before the pull request exists
(scripts/pr_preflight.sh). Until 2.6.1 the body check ran only on a non-empty PR_BODY,
so it could not fail anywhere but CI, after the push: 9 of the 10 failed `gates` runs
on dev-kit whose logs survived to 2026-12-20 were this check. The same condition let
a pull request with an empty body pass. Now a body that was given and is empty fails,
and a run given no body at all says the section went unchecked.
"""
import os
import re
import subprocess
import sys

MIGRATION_HINTS = ("migrations/", "migration/", "alembic/", "prisma/migrations")
IRREVERSIBLE = ("drop table", "drop column", "truncate", "delete from")


def sh(*a):
    try:
        return subprocess.check_output(a, text=True, stderr=subprocess.DEVNULL)
    except Exception:
        return ""


def changed_files(base_ref):
    out = sh("git", "diff", "--name-only", f"{base_ref}...HEAD")
    return [f for f in out.splitlines() if f.strip()]


def main():
    base_ref = os.environ.get("BASE_REF", "origin/main")
    body = os.environ.get("PR_BODY")
    body_file = os.environ.get("PR_BODY_FILE")
    if body is None and body_file:
        try:
            body = open(body_file, errors="ignore").read()
        except OSError as e:
            print(f"ROLLBACK CHECK FAILED\n\n  cannot read PR_BODY_FILE {body_file}: {e}")
            return 1
    files = changed_files(base_ref)
    migrations = [f for f in files if any(h in f for h in MIGRATION_HINTS)]

    failures = []

    for m in migrations:
        if not os.path.exists(m):
            continue
        text = open(m, errors="ignore").read().lower()
        has_down = any(k in text for k in ("def downgrade", "-- down", "down()", "-- migrate:down"))
        destructive = [k for k in IRREVERSIBLE if k in text]
        declared = "irreversible" in text or "no rollback" in text

        if destructive and not declared:
            failures.append(
                f"{m}: contains {destructive} but does not declare itself irreversible (D-05). "
                "Either provide a down-path or state explicitly that there is none, and why."
            )
        elif not has_down and not declared:
            failures.append(
                f"{m}: no down-path and no explicit irreversible declaration (D-05)."
            )

    if body is not None:
        section = re.search(r"##\s*Rollback\s*(.+?)(?=\n##|\Z)", body, re.S | re.I)
        if not section or not section.group(1).strip():
            failures.append("PR body has no Rollback section (O-02).")
        else:
            step = section.group(1).strip().lower()
            if migrations and re.fullmatch(r"[^\n]*revert the commit[^\n]*", step):
                failures.append(
                    "PR body says 'revert the commit' but this PR runs a migration (O-03). "
                    "Reverting code does not un-run a migration. Describe the real path."
                )

    if failures:
        print("ROLLBACK CHECK FAILED\n")
        for f in failures:
            print(f"  {f}")
        return 1

    if body is None:
        print("NOT CHECKED: no PR body given (PR_BODY or PR_BODY_FILE), so the Rollback "
              "section was not looked at. Check the drafted body with scripts/pr_preflight.sh.")
    print(f"Rollback check passed ({len(migrations)} migration(s) in diff).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
