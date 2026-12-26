#!/usr/bin/env bash
# This project's hooks must block what they claim to, and fail loud on input they cannot
# read (G-02, G-03). Written by /project-init; needs nothing but bash, so CI can run it
# without the plugin. Add a case here, fail-loud included, for every hook the project adds.
set -uo pipefail
exec </dev/null
cd "$(dirname "$0")/.." || exit 1
GUARD=.claude/hooks/guard-local.sh
pass=0; fail=0
result() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 (expected $2, got $3)"; fi }
check() { # name expected_exit payload
  printf '%s' "$3" | "$GUARD" >/dev/null 2>&1; result "$1" "$2" "$?"
}

[ -x "$GUARD" ]; result "guard-local.sh exists and is executable" 0 $?
grep -q 'guard-local\.sh' .claude/settings.json 2>/dev/null
result "guard-local.sh is wired in .claude/settings.json" 0 $?

check "blocks a secrets file"        2 '{"tool_input":{"file_path":"/x/.env"}}'
check "blocks a force push"          2 '{"tool_input":{"command":"git push --force origin main"}}'
check "allows a normal command"      0 '{"tool_input":{"command":"npm test"}}'
check "fails loud on garbage"        2 'not json at all'
check "fails loud on an empty input" 2 '{"tool_input":{}}'

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
