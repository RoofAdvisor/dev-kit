#!/usr/bin/env bash
# Stop hook — refuses a silent "done" on a session that changed code but never
# ran the test suite. "Changed" is what is uncommitted in the tree AND what the session
# committed there since it started (2.7.2).
#
# Uses `git status --porcelain`, not `git diff HEAD`. The latter returns nothing
# in a repo with no commits, and misses untracked files entirely — so a brand new
# source file would not count as a change and the hook would pass silently.
# That is the exact failure class this framework exists to catch.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_parse.sh"
input=$(hook_read_input)
hook_enter_session_dir "$input"
hook_opted_in || exit 0
root=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0

# R1 (#9): this stop is the retry after a block. Claude Code sets stop_hook_active
# then, and its own cap message says to "return success while it's true" (CLI
# 2.1.252: "A hook blocked the turn from ending N consecutive times"). The first
# block already delivered the message; a second one only loops. On 2026-09-29 in
# GHL-MCP it bounced every status update for two hours.
[ "$(hook_top_field "$input" stop_hook_active)" = "true" ] && exit 0

# R2 (#9): a merge, rebase, cherry-pick or revert is in progress. Nobody can claim
# done on a half-merged tree, and verify cannot pass on conflict markers, so a block
# only demands a run that cannot succeed. The state lives in the worktree's own git
# dir, which is why this asks git where that is.
if gitdir=$(git rev-parse --absolute-git-dir 2>/dev/null); then
  for op in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply; do
    if [ -e "$gitdir/$op" ]; then
      echo "done-check: $op is present, so a merge, rebase, cherry-pick or revert is in progress in $root; not judging a half-merged tree." >&2
      exit 0
    fi
  done
fi

# Every added/modified/untracked path, excluding docs and config. Token
# sources are re-admitted explicitly, ahead of the blanket extension
# exclusion below: that exclusion is right for package.json/tsconfig.json/
# lockfiles but was also silently swallowing design-tokens.json and
# kit/tokens/*.json, which are a design project's source of truth, not
# project config.
#
# This is two independent filter passes over the same `git status`, unioned,
# rather than one grep -E include-list. An include-list built from a single
# alternation is tempting but wrong here: a branch meant to mean "no
# extension" (e.g. `[^.]*$`) matches a trailing empty string at the end of
# ANY line — including "package.json" — so it silently admits everything and
# defeats the exclusion entirely. Two separate, narrow passes avoid that trap.
#
# No `head` cap here. `$changed` is not just a display sample — the staleness
# loop below reads every line of it to compute `newest`. A shared cap on the
# two unioned passes starves the second pass whenever the first alone meets
# it: 20+ changed token files fill a `head -20` before a single ordinary
# source file from the second pass is ever read, so a source file modified
# after the verify marker silently never has its mtime examined, and the
# hook reports done on exactly the change it exists to catch. Reproduced by
# hand: 25 changed `kit/tokens/*.json` plus one `.ts` file modified after the
# marker — with a cap, exit 0 (wrong); without one, exit 2. Truncate only the
# human-facing sample below (already scoped to its own `head -5`), never the
# list the mtime loop walks.
#
# Every untracked FILE, not every untracked folder (--untracked-files=all). By
# default git collapses a new folder to one `dir/` line, which no per-file filter
# here can judge, and both directions misfired (2.2.7). A folder holding only config
# counted as source: Codex's .codex/hooks.json blocked a session on 2026-10-14,
# though the same file tracked is excluded as config. And the staleness loop below
# reads files, so it skipped a `dir/` line: verify, then add a folder of new source,
# and done was certified on code no verify had seen. 2.2.5 patched the first
# direction for OS junk alone, with a find per folder; listing the files retires
# that. A nested repository is still one `dir/` line, as git does not descend into
# it: it counts as a change, but has no mtime to compare.
#
# OS junk is not source: Finder writes .DS_Store into every folder it opens, and
# three of them in a main checkout blocked a session on 2026-09-30.
#
# Read NUL-delimited (-z), one path per entry. Line by line, git quotes a path that
# holds a space or a non-ASCII byte and writes a rename as `old -> new`: neither is a
# file name, so the staleness loop skipped both, and an edit to `my file.ts` after the
# pass was certified (outside review, 2026-12). With -z a rename is `XY new\0old\0`;
# the new name is the entry, and the old name is read off and dropped here (it is a
# removal: see `gone` below).
status=$(git -C "$root" status --porcelain -z --untracked-files=all 2>/dev/null \
  | while IFS= read -r -d '' e; do
      case "${e:0:2}" in (R?|?R|C?|?C) IFS= read -r -d '' _old || true ;; esac
      printf '%s\n' "${e:3}"
    done \
  | grep -Ev '^(docs|\.github|\.claude)/')
# Removals and old names of renames: changes with no file left to date.
gone=$(hook_gone_paths "$root" | grep -Ev '^(docs|\.github|\.claude)/')
status=$(printf '%s\n%s\n' "$status" "$gone" | grep -v '^$' | sort -u)

# What this session COMMITTED in this tree (2.7.2). `git status` shows only what is
# still uncommitted, so a session that committed before it stopped had a clean tree and
# was never asked: in GHL-MCP on 2026-12-17..19, 21 sessions and no recorded pass. The
# session's first hook call here noted the commit it started from
# (hook_session_base_note); every path that differs between that commit and HEAD is
# judged with the uncommitted ones, by the same filters and the same clock. A file's
# mtime is when it was last written, not when it was committed, so content verified and
# then committed needs no second run. With no note (no session_id in the payload, a
# session older than this hook) only the working tree is judged, as before.
session_base=$(hook_session_base "$input")
committed_gone=""

# Source paths only, from a list on stdin: the two passes the comment above describes.
src_only() {
  local l; l=$(cat)
  printf '%s\n' "$l" | grep -E '(^|/)design-tokens\.json$|(^|/)kit/tokens/.*\.json$'
  printf '%s\n' "$l" \
    | grep -Ev '\.(md|txt|json|ya?ml|lock)$' \
    | grep -Ev '(^|/)(\.DS_Store|Thumbs\.db|desktop\.ini)$'
}

# Only the session's OWN work is asked about (2.7.3). 2.7.2 judged every path that
# differed between the session's start and HEAD, so a session that only pulled, and
# wrote nothing, was asked to verify other people's commits. A commit already on the
# remote's default branch is not the session's. Only that branch: a commit the session
# pushed to its own branch is still its own. Once the session has source work of its
# own, committed or not, every path since its start counts again, the pulled ones
# included: nothing has verified the two together. A merge commit counts as the
# session's (-m), so merging the default branch into a feature branch is asked about;
# a fast-forward is not. With no remote default branch to compare with, every commit
# since the start is the session's, as in 2.7.2.
session_range=""
if [ -n "$session_base" ]; then
  # A repository with no commit when the session started is noted as the empty tree,
  # which names no commit to start a range from.
  if [ "$(git -C "$root" cat-file -t "$session_base" 2>/dev/null)" = "commit" ]; then
    session_range="$session_base..HEAD"
  else
    session_range="HEAD"
  fi
  committed=$(git -C "$root" -c core.quotepath=off diff --name-only --no-renames "$session_base" HEAD 2>/dev/null \
    | grep -Ev '^(docs|\.github|\.claude)/')
  default_ref=$(git -C "$root" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) || default_ref=""
  if [ -z "$default_ref" ]; then
    for r in origin/main origin/master; do
      git -C "$root" rev-parse -q --verify "$r^{commit}" >/dev/null 2>&1 && { default_ref=$r; break; }
    done
  fi
  if [ -n "$default_ref" ]; then
    own=$(git -C "$root" -c core.quotepath=off log --format= --name-only --no-renames -m "$session_range" --not "$default_ref" 2>/dev/null \
      | grep -Ev '^(docs|\.github|\.claude)/')
  else
    own=$committed
  fi
  if [ -n "$(printf '%s\n%s\n' "$status" "$own" | src_only)" ]; then
    # Removals are read from the commits, not from the two ends: a file the session
    # added and later removed is no difference between its start and HEAD, yet removing
    # it after the last pass is a change no verify saw.
    if [ -n "$default_ref" ]; then
      committed_gone=$(git -C "$root" -c core.quotepath=off log --format= --name-only --no-renames --diff-filter=D -m "$session_range" --not "$default_ref" 2>/dev/null)
    else
      committed_gone=$(git -C "$root" -c core.quotepath=off log --format= --name-only --no-renames --diff-filter=D -m "$session_range" 2>/dev/null)
    fi
    committed_gone=$(printf '%s\n' "$committed_gone" | grep -Ev '^(docs|\.github|\.claude)/' | grep -v '^$' | sort -u)
    status=$(printf '%s\n%s\n%s\n' "$status" "$committed" "$committed_gone" | grep -v '^$' | sort -u)
  fi
fi
changed=$(printf '%s\n' "$status" | src_only)
[ -z "$changed" ] && exit 0

# Said with every block below: a verify that ran but whose status the command did not
# carry never refreshed the marker (verify-record.sh), so say why it did not count.
counts="A verify counts only when it runs on its own and finishes: piped without set -o pipefail, followed by ; or &, after ||, backgrounded or interrupted, the command's exit status is not the verify's."
command -v python3 >/dev/null 2>&1 \
  || counts="$counts This host has no python3, which verify-record.sh needs to recognise a verify run, so no run can clear this."

# Which commands count (2.5.0). The project may declare its full verify and a fast
# one it accepts in place of it, because CI gates the change fully
# (.claude/verify.json; hook_verify_decl in _parse.sh). Named in every block, so the
# retry runs the right thing.
decl_note=""
decl_full=$(hook_verify_decl "$root" full) || decl_note=" (.claude/verify.json could not be read, so no declared command counts)"
decl_fast=$(hook_verify_decl "$root" fast) || decl_fast=""
fast_note=$(hook_verify_decl "$root" fast_note) || fast_note=""
run_what="Run the project verify command${decl_full:+ (\`$decl_full\`)}"
[ -n "$decl_fast" ] && run_what="$run_what, or its declared fast check \`$decl_fast\`${fast_note:+ ($fast_note)}"
run_what="$run_what$decl_note."
outside="A run outside this session's Bash tool (a terminal tab, a background task) counts when the verify is wrapped in dev-kit-verify-mark.sh, which writes the marker itself when the run exits 0."

marker="$root/.claude/.last-verify"
if [ ! -f "$marker" ]; then
  {
    echo "No verify run recorded this session, but source files changed:"
    printf '%s\n' "$changed" | head -5 | sed 's/^/  /'
    echo "$run_what"
    echo "A 'done' claim not backed by a passing run is a guess about the diff."
    echo "$counts"
    echo "$outside"
  } >&2
  exit 2
fi

# Modification time, portably. GNU coreutils takes -c %Y; BSD/macOS takes -f %m
# and rejects -c outright ("stat: illegal option -- c").
#
# This mattered: the previous version used the GNU form only, with `|| echo 0`
# as the fallback. On macOS — the platform this kit is developed on — every call
# errored, so `mtime` and `newest` were both 0, `0 -gt 0` was false, and the
# staleness branch below could never fire. The check reported success while
# evaluating nothing. A guard that silently degrades to a pass is the exact
# failure class this repo exists to catch, and it shipped inside the guard.
mtime_of() {
  stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || return 1
}

# Stale if any changed source file is newer than the last verify.
if ! mtime=$(mtime_of "$marker"); then
  # G-03: a guard that cannot evaluate its input must block, not allow.
  echo "done-check: cannot read the mtime of $marker — refusing to certify done." >&2
  echo "Neither 'stat -c %Y' (GNU) nor 'stat -f %m' (BSD) worked on this host." >&2
  exit 2
fi

newest=0
while IFS= read -r f; do
  [ -f "$root/$f" ] || continue
  if ! t=$(mtime_of "$root/$f"); then
    echo "done-check: cannot read the mtime of $f — refusing to certify done." >&2
    exit 2
  fi
  [ "$t" -gt "$newest" ] && newest=$t
done <<< "$changed"

if [ "$newest" -gt "$mtime" ]; then
  # Which verify the marker records, so the block says what was run and when. A
  # marker written before 2.5.0 is empty and says nothing.
  m_label=$(hook_marker_field "$marker" label)
  m_cmd=$(hook_marker_field "$marker" command)
  m_when=$(hook_marker_field "$marker" started)
  [ -n "$m_when" ] && m_when="started $m_when" || { m_when=$(hook_marker_field "$marker" finished); m_when=${m_when:+finished $m_when}; }
  last="the last verify run"
  if [ -n "$m_label" ]; then
    last="the last verify run ($m_label${m_cmd:+: \`$m_cmd\`}${m_when:+, $m_when})"
  fi
  {
    echo "Source changed after $last. Re-run verify before claiming done."
    echo "$run_what"
    echo "$counts"
    echo "$outside"
  } >&2
  exit 2
fi

# A removal this session COMMITTED after the verify (2.7.2). It is in neither `git status`
# nor on disk. If the marker lists it, the verify ran with it already gone. Otherwise
# the commit that removed it is dated: later than the marker, and no verify saw it.
# Dated by the commit, so a re-run always clears it, whichever writer made the marker.
if [ -n "$committed_gone" ]; then
  late=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    printf '%s\n' "$changed" | grep -Fxq -- "$f" || continue
    [ -e "$root/$f" ] && continue
    grep -Fxq -- "gone=$f" "$marker" 2>/dev/null && continue
    ct=$(git -C "$root" log -1 --format=%ct "$session_range" -- "$f" 2>/dev/null)
    case "$ct" in ''|*[!0-9]*) ct=0 ;; esac
    [ "$ct" -gt "$mtime" ] && late="$late  $f"$'\n'
  done <<< "$committed_gone"
  if [ -n "$late" ]; then
    {
      echo "Source removed in a commit made after the last verify run:"
      printf '%s' "$late" | head -5
      echo "Re-run verify before claiming done."
      echo "$run_what"
      echo "$counts"
      echo "$outside"
    } >&2
    exit 2
  fi
fi

# A removal or a rename made after the verify. Nothing is left to date, so the marker
# says which ones the run had in front of it (`gone=`, written by verify-record.sh and
# dev-kit-verify-mark.sh): one it does not list came later. Only a marker that lists
# removals at all (`tracks=gone`) is held to this. One from an older writer (a project
# pinning an earlier kit, a vendored wrapper) lists none, and no re-run of that writer
# could ever clear the block.
if [ "$(hook_marker_field "$marker" tracks)" = "gone" ]; then
  late=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    printf '%s\n' "$gone" | grep -Fxq -- "$f" || continue
    grep -Fxq -- "gone=$f" "$marker" 2>/dev/null || late="$late  $f"$'\n'
  done <<< "$changed"
  if [ -n "$late" ]; then
    {
      echo "Source removed or renamed after the last verify run:"
      printf '%s' "$late" | head -5
      echo "Re-run verify before claiming done."
      echo "$run_what"
      echo "$counts"
      echo "$outside"
    } >&2
    exit 2
  fi
fi
exit 0
