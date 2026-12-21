#!/usr/bin/env bash
# pr_preflight — the checks that used to fail only in CI, run on the drafted pull
# request before it is pushed.
#
#   bash scripts/pr_preflight.sh <pr-body-file> [base-ref]
#
# Three gates read something a laptop did not have: check_rollback reads the pull
# request's body, check_commits and check_test_count read the base branch. gates.yml
# supplies both, so each could fail only after a push, and every miss cost a push, a
# red run and a second push. Measured on dev-kit, 2026-12-20: 27 of its last 56 `gates`
# runs failed, and 9 of the 10 whose logs survived were check_rollback on a body with
# no Rollback section. This runs the same three scripts on the same inputs: the body
# from the file `gh pr create --body-file` will be given, the base from origin.
#
# Exits 0 only when all three pass, 1 when any fails, 64 on a usage error. A base ref
# that cannot be resolved is a failure, not a skip: a check that did not run must not
# read as a pass.
set -uo pipefail
me=pr_preflight
[ $# -ge 1 ] && [ $# -le 2 ] || { echo "usage: $me <pr-body-file> [base-ref]" >&2; exit 64; }
body_file=$1
[ -f "$body_file" ] || { echo "$me: no such PR body file: $body_file" >&2; exit 64; }
kit="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
git rev-parse --show-toplevel >/dev/null 2>&1 || { echo "$me: not inside a git repository." >&2; exit 64; }

base=${2:-${BASE_REF:-}}
if [ -z "$base" ]; then
  base=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || base=origin/main
fi
if ! git rev-parse --verify -q "$base^{commit}" >/dev/null 2>&1; then
  echo "$me: base ref '$base' does not resolve. Fetch it (git fetch origin) or name one: $me <pr-body-file> <base-ref>." >&2
  exit 1
fi

fail=0
for g in check_rollback check_commits check_test_count; do
  echo "== $g (base $base)"
  env -u PR_BODY BASE_REF="$base" PR_BODY_FILE="$body_file" python3 "$kit/$g.py" || fail=1
done
echo
if [ "$fail" -eq 0 ]; then echo "PR PREFLIGHT PASSED"; else echo "PR PREFLIGHT FAILED: fix the above before pushing."; fi
exit "$fail"
