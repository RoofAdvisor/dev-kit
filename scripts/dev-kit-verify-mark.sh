#!/usr/bin/env bash
# dev-kit-verify-mark — runs the project's verify and, only if it exits 0, writes the
# marker hooks/done-check.sh reads (.claude/.last-verify at the repo root).
#
#   bash scripts/dev-kit-verify-mark.sh [--as full|fast] -- <command> [args...]
#
# Why it exists: hooks/verify-record.sh sees only a verify run through Claude's Bash
# tool, in the foreground, and that tool stops at 10 minutes. GHL-MCP's `npm run
# verify` takes ~21 minutes (1,241 s measured 2026-11-22), so no session there could
# meet done-check honestly, and a run in a terminal tab was never recorded. Wrapped by
# this script, the run writes its own marker wherever it runs: terminal tab, Bash tool,
# background task.
#
# What keeps it strict:
#  - The marker is written only after the command exits 0, and this script exits with
#    the command's own status. The one exception is loud: a pass whose marker cannot be
#    written exits 70, as does a start stamp that cannot be made.
#  - The marker's mtime is the run's START, not its end. done-check blocks when a source
#    file is newer than the marker, so a file edited while a 20-minute run was going is
#    still newer than the marker and still blocks.
#  - A run that finishes non-zero deletes the marker: the last verify of this tree
#    failed, so no earlier pass speaks for it. An interrupt (Ctrl-C, TERM) is not a
#    finished run and leaves the marker as it was.
#  - The marker lists the removals and renames in the tree as the run starts. They have
#    no file to date, so done-check blocks on one the marker does not list.
#  - A pass is also recorded for the pre-push check (scripts/dev-kit-verified-tree.sh),
#    by the content it ran on, when that content is the same before and after the run.
#  - --as names which verify ran (full, or the project's declared fast check;
#    .claude/verify.json). The marker records it with the command, and done-check
#    names it when it blocks.
#  - The command runs with DEV_KIT_VERIFY_MARK set to the label (only when a marker
#    will be written), so a mode of it that exits 0 having checked nothing can refuse
#    (2.5.1). GHL-MCP's verify-changed.mjs refuses --plan this way.
#  - Its session-log line goes to the main checkout when this is a linked worktree, as
#    the hooks' do (2.5.1): a worktree is deleted after merge, its log with it.
#  - A command that refuses BEFORE checking anything (GHL-MCP's verify-changed.mjs
#    under DEV_KIT_VERIFY_MARK) creates the file DEV_KIT_VERIFY_REFUSED names and exits
#    non-zero: nothing ran, so like an interrupt it leaves the marker as it was, where
#    any other non-zero exit removes it (2.5.3). A refusal that exits 0 writes no marker
#    and exits 70.
#
# Self-contained on purpose, so a project can vendor it as one file or call it from
# node_modules/@roofadvisor/dev-kit/scripts/ when it pins the kit. Needs git, bash and
# touch -r; no python3. Writes nothing under CI (CI set): a marker there has no reader.
set -uo pipefail

me=dev-kit-verify-mark
usage() {
  echo "usage: $me [--as full|fast] -- <verify command> [args...]" >&2
  exit 64
}

label=full
while [ $# -gt 0 ]; do
  case "$1" in
    --as) [ $# -ge 2 ] || usage; label=$2; shift 2 ;;
    --as=*) label=${1#--as=}; shift ;;
    --) shift; break ;;
    *) usage ;;
  esac
done
[ $# -gt 0 ] || usage
case "$label" in full|fast) ;; *) echo "$me: --as must be full or fast, not '$label'" >&2; exit 64 ;; esac

root=""
if [ -z "${CI:-}" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || root=""
  [ -n "$root" ] || echo "$me: not inside a git repository; running without a marker." >&2
fi

stamp=""
if [ -n "$root" ]; then
  stamp=$(mktemp "${TMPDIR:-/tmp}/$me.XXXXXX") || { echo "$me: cannot create a start stamp; refusing to run without one." >&2; exit 70; }
fi
started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
# The removals and renames in the tree as the run STARTS, one path per line. They leave
# no file to date, so done-check cannot judge them by mtime: the marker lists them, and
# one the marker does not list was made after this run began. A copy of hook_gone_paths
# (hooks/_parse.sh), since this script stands alone; keep the two alike.
gone=""
if [ -n "$root" ]; then
  gone=$(git -C "$root" status --porcelain -z --untracked-files=no 2>/dev/null \
    | while IFS= read -r -d '' e; do
        xy=${e:0:2}
        case "$xy" in
          (R?|?R) IFS= read -r -d '' old || old=""; [ -n "$old" ] && printf '%s\n' "$old" ;;
          (C?|?C) IFS= read -r -d '' old || true ;;
        esac
        case "$xy" in (*D*) printf '%s\n' "${e:3}" ;; esac
      done)
fi
refusal=""
[ -n "$stamp" ] && refusal="$stamp.refused"
trap '[ -n "$stamp" ] && rm -f "$stamp" "$refusal"' EXIT
# The content this run starts on, for the pre-push check (2.8.0;
# scripts/dev-kit-verified-tree.sh, beside this file). A pass is recorded for a push
# only when the content is the same when the run ends: a file edited while a verify ran
# was not checked by it. The script missing (this file vendored alone) records nothing,
# and says so once the run has passed.
vtree="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/dev-kit-verified-tree.sh"
tree_before=""
if [ -n "$root" ] && [ -f "$vtree" ]; then
  tree_before=$(bash "$vtree" tree 2>/dev/null) || tree_before=""
fi
# Without these traps bash would still exit on the signal, but say so plainly: an
# interrupted run writes nothing.
trap 'echo "$me: interrupted; no marker written." >&2; exit 130' INT
trap 'echo "$me: terminated; no marker written." >&2; exit 143' TERM

# Tells the command it runs under this script, so a mode of it that exits 0 without
# checking anything (GHL-MCP's `verify-changed.mjs --plan`) can refuse instead of
# leaving a passing marker (2.5.1). Set only when a marker will be written.
[ -n "$root" ] && export DEV_KIT_VERIFY_MARK="$label" DEV_KIT_VERIFY_REFUSED="$refusal"
"$@"
status=$?

[ -n "$root" ] || exit "$status"
marker="$root/.claude/.last-verify"
# The command said it refused before checking anything (2.5.3): no run finished, so the
# marker stays as it was, as for an interrupt. Read before the status, so a refusal that
# exits 0 can never be marked a pass.
if [ -e "$refusal" ]; then
  if [ "$status" -eq 0 ]; then
    echo "$me: '$1' said it refused, yet exited 0; no marker written, the earlier one left as it was." >&2
    exit 70
  fi
  echo "$me: '$1' refused before checking anything (exit $status); the marker is left as it was." >&2
  exit "$status"
fi
if [ "$status" -ne 0 ]; then
  gone=""
  [ -f "$marker" ] && rm -f "$marker" && gone=" (the earlier one was removed)"
  echo "$me: '$1' exited $status; no verify marker$gone." >&2
  exit "$status"
fi

mkdir -p "$root/.claude" || { echo "$me: cannot create $root/.claude; no marker written." >&2; exit 70; }
cmdline=$(printf '%s ' "$@" | head -1 | cut -c1-200 | tr '\t' ' ')
tmp="$marker.tmp.$$"
{
  echo "writer=$me"
  echo "label=$label"
  echo "command=${cmdline% }"
  echo "started=$started"
  echo "finished=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "tracks=gone"
  if [ -n "$gone" ]; then printf '%s\n' "$gone" | sed 's/^/gone=/'; fi
} > "$tmp" && touch -r "$stamp" "$tmp" && mv -f "$tmp" "$marker" || {
  rm -f "$tmp"
  echo "$me: the verify passed, but the marker could not be written to $marker." >&2
  exit 70
}
# Telemetry goes to the MAIN checkout when this is a linked worktree with one that has
# a .claude/ folder: a worktree is deleted after merge, and its log with it (2.5.1; the
# same rule as hooks/_parse.sh hook_log_root). The marker stays with the tree verified.
logroot=$root
common=$(git rev-parse --git-common-dir 2>/dev/null) && common=$(cd "$common" 2>/dev/null && pwd -P) || common=""
if [ -n "$common" ] && [ "${common##*/}" = ".git" ] && [ -d "${common%/.git}/.claude" ]; then
  logroot=${common%/.git}
fi
printf '%s\tverify\t%s: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$label" "$(printf '%s' "${cmdline% }" | cut -c1-60)" \
  >> "$logroot/.claude/.session-log" 2>/dev/null
echo "$me: verify passed ($label); marker written, dated from the run's start ($started)." >&2
if [ ! -f "$vtree" ]; then
  echo "$me: dev-kit-verified-tree.sh is not beside this script, so this pass is not recorded for the pre-push check." >&2
elif [ -z "$tree_before" ]; then
  echo "$me: the working tree could not be read when the run started, so this pass is not recorded for the pre-push check." >&2
else
  tree_after=$(bash "$vtree" tree 2>/dev/null) || tree_after=""
  if [ "$tree_after" = "$tree_before" ]; then
    bash "$vtree" record --as "$label" --tree "$tree_after" || true
  else
    echo "$me: files changed while the verify ran, so this pass is NOT recorded for the pre-push check: it did not check them. Run it again without editing." >&2
  fi
fi
exit 0
