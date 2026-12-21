#!/usr/bin/env bash
# dev-kit FALLBACK guard (A11) — written INTO the repo by /project-init.
#
# Every other guard lives at ${CLAUDE_PLUGIN_ROOT}/... — if the plugin is
# uninstalled, disabled, or missing on a new machine, those hooks silently
# vanish and the repo looks fine. Absence reads as permission. This file is the
# floor that survives: SELF-CONTAINED (no plugin paths, no shared libs),
# covering only the never-acceptable class — secret material (C-01) and
# force-push (C-02). It runs ALONGSIDE the plugin guard when both exist; A6
# proved any exit-2 blocks regardless of order, so double-wiring is safe.
#
# No telemetry here by design: the fallback's one job is to still block when
# everything else is gone, with zero dependencies that could take it down too.
set -uo pipefail

input=$(cat)

field() {  # minimal, dependency-free extraction of "name":"value"
  printf '%s' "$input" | sed -nE 's/.*"'"$1"'"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)".*/\1/p' | head -1
}

cmd=$(field "command")
[ -z "$cmd" ] && cmd=$(field "file_path")
[ -z "$cmd" ] && cmd=$(field "path")

# G-03: a guard that cannot read its input must block, not shrug. Wired with a
# matcher, so every payload must yield a field — a bare "tool_input" key is not
# proof of anything ({"tool_input":{}} and truncated payloads must block).
if [ -z "$cmd" ] && [ -n "$input" ]; then
  echo "BLOCKED by guard-local [G-03]: could not extract a command or path from the tool input; refusing to allow unverified." >&2
  exit 2
fi
[ -z "$cmd" ] && exit 0

shopt -s nocasematch
case "$cmd" in
  *".env"*|*"id_rsa"*|*".pem"*|*"credentials.json"*|*"keystore"*|*"mnemonic"*|*".key"*|*"PRIVATE_KEY"*|*"SECRET_KEY"*|*"_TOKEN="*|*"API_KEY="*)
    echo "BLOCKED by guard-local [C-01]: secret material is off-limits (fallback guard — plugin may be absent)." >&2
    exit 2 ;;
esac

# C-02, read word by word: a bare force (--force, -f, a short-flag cluster holding f, a
# `+refspec`) wherever it sits after `push`. A literal pattern caught the flag only
# when it came straight after `push` (outside review, 2026-12). A lease is not a bare
# force (2.7.1): --force-with-lease is allowed only when the command itself names
# every branch it moves and none is main, master or production. One that names no
# refspec, names it as HEAD or @, or pushes --all or --mirror is refused: it moves
# whatever is checked out wherever the command ends up running, and nothing here reads
# the checkout. Self-contained on purpose; the plugin's own guard has the same reading
# in hooks/_parse.sh, and also honours the project's .claude/protected-branches.
block_c02() {
  echo "BLOCKED by guard-local [C-02]: $1 (fallback guard — plugin may be absent)." >&2
  exit 2
}
seps=${cmd//&&/$'\n'}; seps=${seps//||/$'\n'}; seps=${seps//;/$'\n'}; seps=${seps//|/$'\n'}
seps=${seps//[\"\'\\]/}; seps=${seps//[\`()]/ }
while IFS= read -r seg; do
  pushed=""; lease=""; tomain=""; unnamed=""; npos=0; skipval=""
  read -ra words <<< "$seg"
  for w in ${words[@]+"${words[@]}"}; do
    if [ -n "$pushed" ]; then
      if [ -n "$skipval" ]; then
        skipval=""
      else
        case "$w" in
          --force|+?*) block_c02 "force-push is human-only" ;;
          --force-with-lease|--force-with-lease=*|--force-if-includes) lease=1 ;;
          --all|--mirror|--branches) unnamed=1 ;;
          -o|--push-option|--repo|--receive-pack|--exec) skipval=1 ;;
          -*) [[ "$w" =~ ^-[A-Za-z]*[fF][A-Za-z]*$ ]] && block_c02 "force-push is human-only" ;;
          *)  npos=$((npos + 1))
              if [ "$npos" -ge 2 ]; then
                dest=${w##*:}; dest=${dest#refs/heads/}
                case "$dest" in
                  main|master|production) tomain=1 ;;
                  HEAD|@|"")              unnamed=1 ;;
                esac
              fi ;;
        esac
      fi
    fi
    [ "$w" = "push" ] && pushed=1
  done
  if [ -n "$lease" ]; then
    [ -n "$tomain" ] && block_c02 "a lease push onto main, master or production is human-only"
    if [ -n "$unnamed" ] || [ "$npos" -lt 2 ]; then
      block_c02 "a lease push must name the branch it moves (git push --force-with-lease origin <branch>)"
    fi
  fi
done <<< "$seps"
exit 0
