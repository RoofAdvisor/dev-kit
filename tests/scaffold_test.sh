#!/usr/bin/env bash
# What /project-init writes into a project must work there, where the plugin's own tree is
# absent. Each case builds a throwaway project from the templates and runs what was written.
set -uo pipefail
exec </dev/null
KIT="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $1 (expected '$2', got '$3')"; fi }
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

# --- the project hooks harness (step 11; gates.yml job `hooks`) ----------------------------
proj="$work/proj"; mkdir -p "$proj/.claude/hooks" "$proj/tests"
cp "$KIT/templates/scaffold/guard-local.sh" "$proj/.claude/hooks/"
chmod +x "$proj/.claude/hooks/guard-local.sh"
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash|Read|Edit|Write","hooks":[{"type":"command","command":".claude/hooks/guard-local.sh"}]}]}}\n' \
  > "$proj/.claude/settings.json"
cp "$KIT/templates/tests/hooks_test.sh" "$proj/tests/hooks_test.sh" 2>/dev/null
harness() { (cd "$proj" && bash tests/hooks_test.sh >/dev/null 2>&1); echo $?; }

check "the project harness passes in a scaffolded project" 0 "$(harness)"

# It must be able to fail: a guard that allows everything, one that is not wired, one gone.
printf '#!/usr/bin/env bash\nexit 0\n' > "$proj/.claude/hooks/guard-local.sh"
check "the harness fails on a guard that allows everything" 1 "$(harness)"
cp "$KIT/templates/scaffold/guard-local.sh" "$proj/.claude/hooks/"
mv "$proj/.claude/settings.json" "$work/settings.json"; echo '{}' > "$proj/.claude/settings.json"
check "the harness fails on a guard that is not wired" 1 "$(harness)"
cp "$work/settings.json" "$proj/.claude/settings.json"
rm "$proj/.claude/hooks/guard-local.sh"
check "the harness fails on a missing guard" 1 "$(harness)"

grep -q 'templates/tests/hooks_test\.sh' "$KIT/skills/project-init/SKILL.md"
check "project-init names the project harness, not the kit's own" 0 $?

# --- the kit without an npm git dependency (step 9) ----------------------------------------
# A local repository stands in for github.com, so no network is used.
src="$work/kit-src"; mkdir -p "$src/scripts"
( cd "$src" && git init -q && echo one > scripts/marker \
  && git add -A && git -c user.name=t -c user.email=t@t commit -qm one && git tag v0.0.1 \
  && echo two > scripts/marker && git -c user.name=t -c user.email=t@t commit -qam two )
app="$work/app"; mkdir -p "$app/scripts"
sed 's/{{DEV_KIT_VERSION}}/0.0.1/' "$KIT/templates/scaffold/fetch-dev-kit.sh" > "$app/scripts/fetch-dev-kit.sh" 2>/dev/null
dest="$app/node_modules/@roofadvisor/dev-kit"
fetch() { (cd "$work" && DEV_KIT_REPO="file://$src" bash "$app/scripts/fetch-dev-kit.sh" >/dev/null 2>&1); echo $?; }

check "the fetch script succeeds, run from outside the project" 0 "$(fetch)"
check "it puts the pinned tag, not the branch tip, where the gates look" one "$(cat "$dest/scripts/marker" 2>/dev/null)"
echo stale > "$dest/stale"
check "a second run succeeds" 0 "$(fetch)"
check "a second run replaces the earlier copy" "gone" "$([ -e "$dest/stale" ] && echo kept || echo gone)"
sed -i.bak 's/v0\.0\.1/v9.9.9/' "$app/scripts/fetch-dev-kit.sh"
check "a pin that does not exist fails" "nonzero" "$([ "$(fetch)" != 0 ] && echo nonzero || echo zero)"

grep -q 'scripts/fetch-dev-kit\.sh' "$KIT/templates/github/gates.yml"
check "gates.yml runs the fetch script where a project has one" 0 $?

# --- nginx round-robin (step 8) ------------------------------------------------------------
# Without a shared-memory zone each nginx worker keeps its own round-robin turn, so a short
# cross-instance test can be answered by one server throughout.
missing=$(awk '/^[[:space:]]*upstream[[:space:]]/ {name=$2; zone=0; inside=1}
  inside && /^[[:space:]]*zone[[:space:]]/ {zone=1}
  inside && /}/ {if (!zone) print name; inside=0}' "$KIT"/templates/scaffold/*.conf)
check "every scaffolded nginx upstream shares a zone across workers" "" "$missing"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
