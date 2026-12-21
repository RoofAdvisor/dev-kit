#!/usr/bin/env bash
# dev-kit-verified-tree — which exact content a verify passed on, and whether a push
# carries that content.
#
#   dev-kit-verified-tree.sh tree                         print the working tree's id
#   dev-kit-verified-tree.sh record --as full|fast [--tree <id>]
#                                                         record a pass on that content
#   dev-kit-verified-tree.sh pre-push <remote> <url>      git's pre-push hook: ref lines
#                                                         on stdin; exit 1 refuses
#
# Why it exists. The Stop hook (hooks/done-check.sh) asks a SESSION whether it verified.
# Nothing asked the PUSH. In GHL-MCP on 2026-12-17..19 all 18 failed pull-request runs
# failed on something a laptop reproduces, 28 of their 33 failing checks were ones the
# project's fast verify already ran, and no passing verify was recorded on those days.
# GHL-MCP built this check first (its scripts/lib/verifiedTree.mjs); this is the same
# rule for every project that pins the kit.
#
# How. A verify that passes records the git TREE id of what it checked: the working
# tree as it stands, untracked files included, ignored files not. A push is let through
# when the pushed commit's tree has such a record. Content, not time: a commit made
# after the verify, an amended message or a rebase that changes no file changes no tree,
# so none needs a second run; one changed byte does.
#
#  - A full verify vouches for the content whatever it is based on. A fast verify
#    (--as fast) checks the change against a base, so its record also carries the
#    merge-base with the remote's default branch and counts only from that base.
#  - The kit's own runtime files (.claude/.last-verify, .session-log, .enforcement-log)
#    are left out of both sides. A verify writes the first of them itself, and a repo
#    that never ignored them would otherwise never match.
#  - Not judged: a delete, a tag, and the remote's default branch, which its ruleset
#    guards. A branch that changes nothing against its base is let through and SAYS
#    nothing was checked.
#  - The ledger is <git common dir>/dev-kit-verified-trees: outside the working tree
#    (writing it changes no tree id), shared by every worktree (a tree id means the same
#    content in each), never pushed. A line that is not a record vouches for nothing.
#  - `git push --no-verify` skips the hook. CI still gates the merge.
#
# Who records: scripts/dev-kit-verify-mark.sh, when the tree is the same before and
# after the run (a file edited while a verify ran was not checked by it), and
# hooks/verify-record.sh for a verify run through Claude's Bash tool. Nothing is
# recorded under CI.
#
# Self-contained: git and bash only.
set -uo pipefail
me=dev-kit-verified-tree
KEEP=400
RUNTIME=(.claude/.last-verify .claude/.session-log .claude/.enforcement-log)

die() { echo "$me: $1" >&2; exit "${2:-64}"; }
root=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repository."
ledger="$(cd "$root" && cd "$(git rev-parse --git-common-dir)" && pwd -P)/dev-kit-verified-trees"

# The remote's default branch as last fetched, or nothing.
default_ref() {
  local r
  r=$(git -C "$root" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null) && { printf '%s' "$r"; return 0; }
  for r in origin/main origin/master; do
    git -C "$root" rev-parse -q --verify "$r^{commit}" >/dev/null 2>&1 && { printf '%s' "$r"; return 0; }
  done
  return 0
}

# A tree id with the kit's runtime files left out. $1 is "worktree" or a commit.
# Built in a throwaway index, so the real index, HEAD and the stash are untouched.
content_tree() {
  local dir idx real out
  dir=$(mktemp -d "${TMPDIR:-/tmp}/$me.XXXXXX") || return 1
  idx="$dir/index"
  if [ "$1" = "worktree" ]; then
    real=$(git -C "$root" rev-parse --git-path index 2>/dev/null)
    case "$real" in /*) ;; *) real="$root/$real" ;; esac
    # A copy keeps git's stat cache, so only changed files are read again.
    [ -f "$real" ] && cp "$real" "$idx"
    GIT_INDEX_FILE="$idx" git -C "$root" add -A >/dev/null 2>&1 || { rm -rf "$dir"; return 1; }
  else
    GIT_INDEX_FILE="$idx" git -C "$root" read-tree "$1" >/dev/null 2>&1 || { rm -rf "$dir"; return 1; }
  fi
  GIT_INDEX_FILE="$idx" git -C "$root" rm -q --cached --ignore-unmatch -- "${RUNTIME[@]}" >/dev/null 2>&1
  out=$(GIT_INDEX_FILE="$idx" git -C "$root" write-tree 2>/dev/null) || { rm -rf "$dir"; return 1; }
  rm -rf "$dir"
  printf '%s' "$out"
}

cmd=${1:-}; [ $# -gt 0 ] && shift
case "$cmd" in
  tree)
    content_tree worktree || die "cannot read the working tree." 70
    echo ;;

  record)
    label=full; tree=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --as) [ $# -ge 2 ] || die "--as needs full or fast"; label=$2; shift 2 ;;
        --tree) [ $# -ge 2 ] || die "--tree needs an id"; tree=$2; shift 2 ;;
        *) die "usage: $me record --as full|fast [--tree <id>]" ;;
      esac
    done
    case "$label" in full|fast) ;; *) die "--as must be full or fast, not '$label'" ;; esac
    [ -n "${CI:-}" ] && exit 0
    [ -n "$tree" ] || tree=$(content_tree worktree) || die "cannot read the working tree; nothing recorded." 70
    base="-"
    def=$(default_ref)
    [ -n "$def" ] && base=$(git -C "$root" merge-base HEAD "$def" 2>/dev/null) || base="-"
    [ -n "$base" ] || base="-"
    printf '%s\t%s\t%s\t%s\n' "$tree" "$base" "$label" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$ledger" 2>/dev/null \
      || die "cannot write $ledger; nothing recorded." 70
    if [ "$(wc -l < "$ledger" | tr -d ' ')" -gt "$KEEP" ]; then
      tail -"$KEEP" "$ledger" > "$ledger.tmp.$$" && mv -f "$ledger.tmp.$$" "$ledger" || rm -f "$ledger.tmp.$$"
    fi
    echo "$me: recorded ($label) for content ${tree:0:12}. A push of exactly this content passes the pre-push check." >&2 ;;

  pre-push)
    def=$(default_ref); defname=${def#origin/}
    refused=0
    while read -r local_ref local_sha remote_ref remote_sha; do
      [ -n "${local_ref:-}" ] || continue
      case "$local_sha" in *[!0]*) ;; *) continue ;; esac                 # a delete
      case "$remote_ref" in refs/heads/*) ;; *) continue ;; esac          # a tag, a note
      name=${remote_ref#refs/heads/}
      # The default branch is the ruleset's to guard.
      if [ "$name" = "$defname" ] || { [ -z "$defname" ] && { [ "$name" = main ] || [ "$name" = master ]; }; }; then continue; fi
      tree=$(content_tree "$local_sha") || { echo "pre-push: REFUSED $name: cannot read the tree of ${local_sha:0:9}." >&2; refused=1; continue; }
      base="-"
      [ -n "$def" ] && base=$(git -C "$root" merge-base "$local_sha" "$def" 2>/dev/null) || base="-"
      [ -n "$base" ] || base="-"
      if [ "$base" != "-" ] && [ "$(content_tree "$base")" = "$tree" ]; then
        echo "pre-push: $name changes nothing against $def, so nothing was checked." >&2
        continue
      fi
      hit=""
      if [ -f "$ledger" ]; then
        hit=$(awk -F'\t' -v t="$tree" -v b="$base" \
          'NF == 4 && $1 == t && ($3 == "full" || ($3 == "fast" && $2 == b)) { h = $3 " verify, " $4 } END { print h }' "$ledger" 2>/dev/null)
      fi
      if [ -n "$hit" ]; then
        echo "pre-push: $name: a verify passed on exactly this content ($hit)." >&2
        if [ "$base" != "-" ]; then
          behind=$(git -C "$root" rev-list --count "$base..$def" 2>/dev/null || echo 0)
          [ "$behind" -gt 0 ] 2>/dev/null && echo "pre-push: $name is $behind commit(s) behind $def as last fetched. CI tests the merge with it, which no local run has seen." >&2
        fi
        continue
      fi
      refused=1
      echo "pre-push: REFUSED $name (${local_sha:0:9}): no recorded verify passed on this exact content." >&2
      if [ "$local_sha" = "$(git -C "$root" rev-parse -q --verify HEAD 2>/dev/null)" ]; then
        now=$(content_tree worktree) || now=""
        if [ -n "$now" ] && [ "$now" != "$tree" ]; then
          echo "  The working tree is not the commit being pushed:" >&2
          git -C "$root" diff-tree -r --name-only "$tree" "$now" 2>/dev/null | head -5 | sed 's/^/    /' >&2
          echo "  A verify checks the working tree, so commit or remove those first." >&2
        fi
      fi
      echo "  Run the project's verify (through scripts/dev-kit-verify-mark.sh, or in Claude's Bash tool), then push again." >&2
      echo "  \`git push --no-verify\` skips this check; CI still gates the merge." >&2
    done
    exit "$refused" ;;

  *) die "usage: $me tree | record --as full|fast [--tree <id>] | pre-push <remote> <url>" ;;
esac
