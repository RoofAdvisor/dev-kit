# Shared JSON field extraction. Sourced by other hooks.
#
# A18 — every hook in this file is now declared globally via hooks/hooks.json
# (the plugin manifest), because that is the ONLY form where $CLAUDE_PLUGIN_ROOT
# resolves — a hook path built from it inside a project's own .claude/settings.json
# is silently skipped, never run, not even with an empty value (measured on CLI
# 2.1.220; docs/BACKLOG.md A18). Global means each hook now matches on EVERY repo
# the user has Claude Code open in, not only ones this kit scaffolded — so the
# very first thing every hook does is call hook_opted_in and exit 0 if the
# current repo never asked for this. That check must be cheap and safe to run
# unconditionally, including outside any git repo and on a repo with no
# .claude/ directory at all: one `git rev-parse`, one `[ -f ]`, nothing parsed,
# no dependency on jq/python3. It never reads stdin itself; done-check and
# verify-record read the payload first only to learn which tree the session is
# in (hook_enter_session_dir).
hook_opted_in() {
  local root out gitdir common
  out=$(git rev-parse --show-toplevel --git-dir --git-common-dir 2>/dev/null) || return 1
  root=${out%%$'\n'*}; out=${out#*$'\n'}; gitdir=${out%%$'\n'*}; common=${out#*$'\n'}
  # Presence is the whole signal — deliberately not parsed. This file's
  # CONTENT is irrelevant to opt-in status (upgrade.py's --apply and
  # /project-init step 7 are the only writers, and nothing downstream of this
  # check reads a field out of it), so a corrupted-but-present file must still
  # count as opted in: erring toward MORE enforcement on a state we cannot
  # fully trust is the safe direction, and the alternative — parsing it here
  # and failing open on a parse error — would make a corrupted marker file a
  # way to silently go dark, which is the exact failure class A18 exists to
  # close, not reopen one level up.
  [ -f "$root/.claude/.framework-state.json" ] && return 0
  # A linked worktree carries only what is committed, so a repo whose marker is
  # untracked opted in from its main checkout: ask there too. Without this, a hook
  # that enters the session's worktree (hook_enter_session_dir) would go dark in it.
  # Only a real linked worktree has one: its git dir sits under the common dir's
  # worktrees/, and that common dir is a checkout's own .git. A --separate-git-dir
  # repo or a bare repo's worktree has no main checkout, and a marker in some
  # folder above its git dir is not its opt-in. One git call either way.
  case "$gitdir" in "$common"/worktrees/*) ;; *) return 1 ;; esac
  [ "${common##*/}" = .git ] || return 1
  [ -f "${common%/.git}/.claude/.framework-state.json" ]
}

hook_field() {
  local json="$1" key="$2" out=""
  if command -v jq >/dev/null 2>&1; then
    out=$(printf '%s' "$json" | jq -r ".tool_input.${key} // \"\"" 2>/dev/null)
  elif command -v python3 >/dev/null 2>&1; then
    out=$(printf '%s' "$json" | python3 -c "
import sys,json
try: print(json.load(sys.stdin).get('tool_input',{}).get('$key','') or '')
except Exception: print('')
" 2>/dev/null)
  else
    out=$(printf '%s' "$json" | sed -n "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -1)
  fi
  printf '%s' "$out"
}

# True when the payload had content but nothing could be extracted — i.e. the
# parser failed rather than the field being genuinely absent.
hook_parse_failed() {
  local json="$1"
  [ -n "$json" ] && ! printf '%s' "$json" | grep -q '"tool_input"'
}

# The hook's stdin payload, or "" when there is none. Guarded on a terminal, so a
# hook run by hand, or by a harness that inherits a TTY, never waits on the keyboard.
hook_read_input() { [ -t 0 ] && return 0; cat; }

# Top-level payload fields; hook_field above reads only tool_input.*. A boolean
# comes back as "true"/"false", an absent field as "".
hook_top_field() {
  local json="$1" key="$2" out=""
  [ -z "$json" ] && return 0
  if command -v jq >/dev/null 2>&1; then
    out=$(printf '%s' "$json" | jq -r --arg k "$key" \
      'if type == "object" and has($k) and .[$k] != null then .[$k] | tostring else "" end' 2>/dev/null)
  elif command -v python3 >/dev/null 2>&1; then
    out=$(printf '%s' "$json" | python3 -c "
import sys, json
try:
    v = json.load(sys.stdin).get(sys.argv[1])
    print('' if v is None else json.dumps(v) if isinstance(v, bool) else v)
except Exception:
    print('')
" "$key" 2>/dev/null)
  else
    out=$(printf '%s' "$json" | sed -nE "s/.*\"${key}\"[[:space:]]*:[[:space:]]*(\"([^\"]*)\"|(true|false)).*/\2\3/p" | head -1)
  fi
  printf '%s' "$out"
}

# Move to the directory Claude is working in. A hook process starts where the
# session launched, and CLAUDE_PROJECT_DIR stays on the main checkout when the
# session works in a worktree, so `git rev-parse` from the hook's own cwd judges
# the wrong tree: on 2026-09-30 a worktree session was blocked by the main
# checkout's stray files, and its verify marker landed in the main checkout. Every
# payload carries `cwd`, where Claude actually is (CLI 2.1.252 input schema). With
# no payload, or no such directory, the hook's own cwd stands.
hook_enter_session_dir() {
  local d; d=$(hook_top_field "$1" cwd)
  if [ -n "$d" ] && [ -d "$d" ]; then cd "$d" 2>/dev/null || true; fi
  return 0
}

# True when the command RUNS the verify (or a test runner) and that run's exit
# status is the command's own. The payload carries no exit code, and the CLI
# reports some non-zero exits as success (hook_bash_ran_clean refuses those), so
# the command must also be shaped so that its status IS the verify's (#9 R3):
#  - mentioning is not running: `gh pr checks 1591 | grep verify-src` and
#    `cat scripts/verify.sh` both reset the marker under the old *verify* match;
#  - `verify | tail` without pipefail, `verify; echo` and `verify &` exit with
#    someone else's status, and after `x || verify` the verify may never have run;
#  - a heredoc body is data, but the lines after its terminator are commands;
#  - a # comment runs to the end of its line, and no further.
# A command it cannot parse is not a verify. A missed record costs one block, and
# the retry passes (R1); a false one certifies a change nothing checked.
#
# Optional 2nd and 3rd arguments: the project's declared full and fast verify
# commands (.claude/verify.json, hook_verify_decl). The declared words count too,
# under the same rules about what masks its status, with nothing after them but
# redirections: an argument could narrow what the command checks. On a match it
# prints which verify ran: "fast" for the declared fast one, else "full".
hook_is_verify_run() {
  command -v python3 >/dev/null 2>&1 || return 1
  python3 - "$1" "${2-}" "${3-}" <<'PY'
import re, shlex, sys

DECL = []
for kind, text in (("full", sys.argv[2]), ("fast", sys.argv[3])):
    try:
        w = shlex.split(text)
    except ValueError:
        w = []
    if w:
        DECL.append((kind, w))

if re.search(r"\\[;&|]|(['\"])[;&|]+\1", sys.argv[1]):
    sys.exit(1)
# The shell drops a backslash-newline before it tokenizes.
lines = sys.argv[1].replace("\\\n", "").split("\n")
# Skip each heredoc body through its terminator, then keep reading: the lines after
# it are commands again. A heredoc it cannot read, or one never closed, is refused.
HD = re.compile(r"<<(-?)[ \t]*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\2")
kept, i = [], 0
while i < len(lines):
    line = lines[i]
    kept.append(line)
    i += 1
    bare = line.replace("<<<", "   ")
    if "<<" in bare and not HD.search(bare):
        sys.exit(1)
    for m in HD.finditer(bare):
        tabs, word = m.group(1) == "-", m.group(3)
        while i < len(lines) and (lines[i].lstrip("\t") if tabs else lines[i]) != word:
            i += 1
        if i >= len(lines):
            sys.exit(1)
        i += 1
# A newline separates commands unless the line ends in an operator that continues
# it. The `;` goes AFTER the newline, so a # comment, which shlex runs to the end of
# its line, cannot swallow the commands on the lines below.
cmd = "\n;".join(kept)
# shlex ends a word at `#`; bash keeps a `#` inside a word as a literal.
cmd = re.sub(r"(?<=[^\s;&|()<>])#", "\x00", cmd)
lex = shlex.shlex(cmd, posix=True, punctuation_chars=True)
lex.whitespace_split = True
try:
    toks = list(lex)
except ValueError:
    sys.exit(1)
_t = []
for t in toks:
    if t == ";" and _t and _t[-1] in ("&&", "||", "|", "|&"):
        continue
    _t.append(t)
toks = _t

OPS = {"&&", "||", ";", "|", "&", "|&", ";;", ";&", ";;&", "&|"}
REDIR = {">&", "<&", "&>", "&>>", ">|"}
MASK = {";", "&", ";;", ";&", ";;&", "&|"}
segs, ops = [[]], []
for t in toks:
    if t and all(c in "();<>|&" for c in t) and t not in OPS and t not in REDIR \
            and any(c in ";|&" for c in t):
        sys.exit(1)  # an operator run like `;(` or `|(`: cannot tell what masks what
    if t in OPS:
        ops.append(t)
        segs.append([])
    else:
        segs[-1].append(t)

if "||" in ops:
    sys.exit(1)


def pipefail_on(upto):
    on = False
    for idx, s in enumerate(segs[:upto]):
        if s[:1] != ["set"]:
            continue
        if ops[idx] in ("|", "|&") or (idx > 0 and ops[idx - 1] in ("|", "|&", "&&", "||")):
            continue
        for k in range(2, len(s)):
            if s[k - 1] == "--":
                break
            if s[k] == "pipefail" and "o" in s[k - 1]:
                on = s[k - 1].startswith("-") if s[k - 1][:1] in "-+" else on
    return on


RDOP = {"<", ">", ">>", ">&", "<&", "&>", "&>>", ">|", "<>"}


def only_redirects(rest):
    # `2>&1`, `> out.log`, `&>> log`: where the output goes, not what is checked.
    i = 0
    while i < len(rest):
        if rest[i].isdigit() and i + 1 < len(rest) and rest[i + 1] in RDOP:
            i += 1
        if rest[i] not in RDOP or i + 1 >= len(rest) or rest[i + 1] in RDOP:
            return False
        i += 2
    return True


def runs_verify(words):
    while words and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[0]):
        words = words[1:]
    if not words:
        return False
    # A declared command counts only as declared (2.5.2). Arguments after it can
    # narrow it, as `npm run verify:changed -- --base-ref HEAD` checks nothing, so a
    # declared command with anything but redirections after it is not a verify, and
    # does not fall through to the built-in list either. Every declaration is tried,
    # so a fast command that extends the full one is labelled fast.
    narrowed = False
    for kind, w in DECL:
        if words[:len(w)] == w:
            if only_redirects(words[len(w):]):
                return kind
            narrowed = True
    if narrowed:
        return False
    return "full" if builtin_verify(words) else False


def builtin_verify(words):
    head, rest = words[0], words[1:]
    if head.rsplit("/", 1)[-1] in ("verify", "verify.sh"):
        return True
    if head in ("bash", "sh", "zsh") and rest and rest[0].rsplit("/", 1)[-1] in ("verify", "verify.sh"):
        return True
    if head == "npm":
        return rest[:2] in (["run", "verify"], ["run-script", "verify"], ["run", "test"]) or rest[:1] == ["test"]
    if head in ("pnpm", "yarn", "bun"):
        return rest[:1] in (["verify"], ["test"]) or rest[:2] in (["run", "verify"], ["run", "test"])
    if head in ("make", "just"):
        return rest[:1] == ["verify"]
    if head == "pytest" or (head in ("python", "python3") and rest[:2] == ["-m", "pytest"]):
        return True
    if head == "vitest" or (head == "npx" and rest[:1] == ["vitest"]):
        return True
    if head == "forge":
        return rest[:1] == ["test"]
    if head == "node":
        # /gate runs `node .../accuracy_report.mjs`, whose child gates execSync
        # beneath it where no PostToolUse can see them.
        return bool(rest) and rest[0].endswith("accuracy_report.mjs")
    return False


for i, words in enumerate(segs):
    kind = runs_verify(words)
    if not kind:
        continue
    after = ops[i:]
    if after[:1] in (["|"], ["|&"]) and not pipefail_on(i):
        continue
    if any(o in MASK for o in after):
        continue
    print(kind)
    sys.exit(0)
sys.exit(1)
PY
}

# The project's declared verify commands: .claude/verify.json at ROOT, e.g.
#   {"full": "npm run verify", "fast": "npm run verify:changed",
#    "fast_note": "CI runs the full verify on every PR"}
# "fast" is a quicker check the project accepts in place of the full verify for
# done-check, because CI gates the change fully. Prints KEY's string value, or
# nothing when the file or the key is absent. Returns 1 when the file is present
# but cannot be read (bad JSON, a non-string value, no python3): the caller then
# knows of no declared command, so fewer runs count, which is the safe direction,
# and done-check says why.
hook_verify_decl() {
  local f="$1/.claude/verify.json"
  [ -f "$f" ] || return 0
  command -v python3 >/dev/null 2>&1 || return 1
  python3 -c '
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(1)
if not isinstance(d, dict):
    sys.exit(1)
v = d.get(sys.argv[2])
if v is None:
    sys.exit(0)
if not isinstance(v, str):
    sys.exit(1)
print(v.split("\n")[0].strip())
' "$f" "$2" 2>/dev/null
}

# One key=value field of a verify marker (.claude/.last-verify), or nothing. A
# marker written before 2.5.0 is empty: every field is then absent.
hook_marker_field() {
  sed -n "s/^$2=//p" "$1" 2>/dev/null | head -1
}

# True when MARKER was written by scripts/dev-kit-verify-mark.sh within the last
# FRESH seconds (default 60; DEV_KIT_WRAPPER_FRESH_SECONDS overrides it, for tests).
# A wrapped verify run through the Bash tool writes its own marker, dated from the
# run's START, and then verify-record fires. Rewriting the marker there would date it
# from the END and let an edit made during the run (a background subagent, another
# session in the same checkout) pass done-check (2.5.1). The ctime is the write: the
# wrapper's `touch -r` and `mv` both set it, and nothing can set it back.
hook_marker_fresh_from_wrapper() {
  local m="$1" fresh="${DEV_KIT_WRAPPER_FRESH_SECONDS:-60}" c now
  [ -f "$m" ] || return 1
  [ "$(hook_marker_field "$m" writer)" = "dev-kit-verify-mark" ] || return 1
  c=$(stat -c %Z "$m" 2>/dev/null || stat -f %c "$m" 2>/dev/null) || return 1
  now=$(date +%s)
  [ "$((now - c))" -ge 0 ] && [ "$((now - c))" -le "$fresh" ]
}

# The checkout whose .claude/.session-log keeps a session's telemetry: the MAIN
# worktree, not a linked one. A linked worktree is deleted after its branch merges,
# and session_report.py, /retro and /project-audit read the checkout they run in, so
# telemetry written into a worktree was lost with it (2.5.1). Falls back to this
# tree's own root for a bare or separate-git-dir repo, or a main checkout with no
# .claude/ folder (one that never opted in gets no new folder from a hook).
# Prints the directory; returns 1 outside a repo. The verify marker is NOT kept here:
# it belongs to the tree that was verified.
hook_log_root() {
  local top common main
  top=$(git rev-parse --show-toplevel 2>/dev/null) || return 1
  common=$(git rev-parse --git-common-dir 2>/dev/null) && common=$(cd "$common" 2>/dev/null && pwd -P) || common=""
  main=""
  [ -n "$common" ] && [ "${common##*/}" = ".git" ] && main=${common%/.git}
  if [ -n "$main" ] && [ "$main" != "$top" ] && [ -d "$main/.claude" ]; then
    printf '%s\n' "$main"
  else
    printf '%s\n' "$top"
  fi
}

# True when the CLI reported this Bash call as a clean finish. PostToolUse is not
# "passed": the CLI fires PostToolUseFailure only for an exit it judges an error,
# and it reinterprets some non-zero exits as success (exit 1 from a line ending in
# grep, diff, test or git diff arrives as "No matches found" or "Files differ" in
# returnCodeInterpretation). A run moved to the background, by the two-minute
# timeout or by the user, reports success the moment it moves; an interrupt does
# not throw. All of those arrive as PostToolUse (CLI 2.1.252's Bash output schema).
# A payload without tool_response is judged by the rest; one it cannot read is not.
hook_bash_ran_clean() {
  command -v python3 >/dev/null 2>&1 || return 1
  printf '%s' "$1" | python3 -c '
import json, sys
try:
    p = json.load(sys.stdin)
except Exception:
    sys.exit(1)
if not isinstance(p, dict) or p.get("hook_event_name") not in (None, "", "PostToolUse"):
    sys.exit(1)
ti = p.get("tool_input")
if isinstance(ti, dict) and ti.get("run_in_background") is True:
    sys.exit(1)
if "tool_response" in p:
    r = p["tool_response"]
    if not isinstance(r, dict) or r.get("interrupted") is True or r.get("returnCodeInterpretation"):
        sys.exit(1)
    if r.get("backgroundTaskId") or r.get("timedOutAfterMs") is not None:
        sys.exit(1)
    if any(r.get(k) is True for k in ("backgroundedByUser", "backgroundedByTurnAbort", "backgroundedToDeliverMessage")):
        sys.exit(1)
sys.exit(0)
'
}

# A10 — enforcement telemetry. Appends: ISO-time <TAB> rule_id <TAB> detail
# to .claude/.enforcement-log at the repo root of the cwd.
#
# HARD PROPERTY: this function must never change control flow. Every failure
# path returns 0 — an unwritable log must never weaken a deny, and a deny must
# never be delayed waiting on telemetry. The guard blocks; the log is a bonus.
log_deny() {
  local rule="$1" detail="${2-}" arm="${3-}"
  local root
  root=$(git rev-parse --show-toplevel 2>/dev/null) || return 0
  mkdir -p "$root/.claude" 2>/dev/null || return 0
  # FAIL-CLOSED for secret-class rules: a C-01/KS-* deny is EXPECTED to carry a
  # secret somewhere in the command — as an assignment, a redirect target's
  # payload, or a key embedded in an RPC URL. No regex can enumerate those
  # shapes, so for these rules the detail is withheld entirely; the rule id and
  # timestamp are the telemetry. For every other rule, assignment-shaped values
  # are redacted as defense in depth.
  # WHICH ARM fired is not a secret, and withholding it made a real block and a
  # false positive look identical in the log — 147 of the 165 denies recorded
  # here in six days were C-01, across six different arms, with no way to tell
  # them apart afterwards. The label is a fixed string chosen at the deny site,
  # never anything derived from the command, and it stays inside this column so
  # the log keeps its three fields (session_report.py counts a fourth as
  # malformed).
  case "$rule" in
    C-01|KS-01|KS-02) detail="[withheld — secret-class deny${arm:+: $arm}]" ;;
    *)
      detail=$(printf '%s' "$detail" \
        | sed -E 's/([A-Za-z_]*(KEY|TOKEN|SECRET|PASS(WORD)?|MNEMONIC|CREDENTIAL)[A-Za-z_]*[[:space:]]*=)[^[:space:]]+/\1[REDACTED]/Ig' \
        2>/dev/null) || detail="[redaction failed — detail withheld]" ;;
  esac
  printf '%s\t%s\t%s\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$rule" "$(printf '%s' "$detail" | head -c 120 | tr '\n\t' '  ')" \
    >> "$root/.claude/.enforcement-log" 2>/dev/null || true
  return 0
}

# hook_force_or_wipe <command> [extra protected branches] — prints one of:
#   C-02            a bare forced push
#   C-02:protected  a lease push that lands on a protected branch
#   C-02:unnamed    a lease push that does not itself say which branch it moves
#   C-09            a recursive delete of root or home
# and nothing otherwise.
#
# The command is read as words, not as one string. The patterns this replaces
# were literal — a forced push only as `push` directly followed by the flag, a
# wipe only as `rm -rf` directly followed by `/` or `~` — so the flag after the
# refspec, a `+refspec`, `-fr`, split flags, and $HOME all passed (outside
# review, 2026-12). Each `&&`, `||`, `;`, `|` segment is judged alone, so a
# `-f` belonging to a later command is not read as the push's flag. Quotes are
# dropped first: `bash -c "…"` and "$HOME" hide nothing.
#
# A lease is not a bare force (2.7.1). --force-with-lease refuses to move a ref
# someone else advanced, and a stacked-PR rebase needs it; GHL-MCP's owner ruling of
# 2026-08-17 allows it, and 2.7.0 denied it at every position. A bare force (--force,
# -f, a +refspec) is C-02 wherever it sits, beside a lease or not.
#
# A lease is judged from the command alone, never from the checkout. It is allowed
# only when every refspec says where it lands and none of those is protected: main,
# master, production, and any name passed as the second argument (the project's
# .claude/protected-branches). A lease that names no refspec, names one as HEAD or @,
# or pushes --all or --mirror moves whatever is checked out wherever the command ends
# up running. Reading the branch here would judge `cd other && git push …` by this
# session's tree, not the one pushed, so that push is refused: name the branch.
hook_force_or_wipe() {
  local seps seg w base dest pushed removing recursive wipe lease tomain unnamed npos skipval extra="${2-}" x
  local -a words
  seps=${1//&&/$'\n'}; seps=${seps//||/$'\n'}
  seps=${seps//;/$'\n'}; seps=${seps//|/$'\n'}
  seps=${seps//[\"\'\\]/}
  seps=${seps//[\`()]/ }
  while IFS= read -r seg; do
    pushed=""; removing=""; recursive=""; wipe=""; lease=""; tomain=""; unnamed=""; npos=0; skipval=""
    read -ra words <<< "$seg"
    for w in ${words[@]+"${words[@]}"}; do
      if [ -n "$pushed" ]; then
        if [ -n "$skipval" ]; then
          skipval=""
        else
          case "$w" in
            --force|+?*) echo "C-02"; return 0 ;;
            --force-with-lease|--force-with-lease=*|--force-if-includes) lease=1 ;;
            # Every branch at once: nothing here names where it lands.
            --all|--mirror|--branches) unnamed=1 ;;
            # An option that takes its value as the next word: that word is not a
            # remote or a refspec.
            -o|--push-option|--repo|--receive-pack|--exec) skipval=1 ;;
            -*)
              # A short-flag cluster holding f: -f, -uf, -fu. Never a long flag
              # (--follow-tags) and never a branch name (fix/ff-only has no dash).
              [[ "$w" =~ ^-[A-Za-z]*[fF][A-Za-z]*$ ]] && { echo "C-02"; return 0; } ;;
            *)
              # The first plain word is the remote; each one after it is a refspec,
              # and what follows its last colon is where it lands.
              npos=$((npos + 1))
              if [ "$npos" -ge 2 ]; then
                dest=${w##*:}; dest=${dest#refs/heads/}
                case "$dest" in
                  main|master|production) tomain=1 ;;
                  HEAD|@|"")              unnamed=1 ;;
                  *) for x in $extra; do [ "$dest" = "$x" ] && tomain=1; done ;;
                esac
              fi ;;
          esac
        fi
      fi
      if [ -n "$removing" ]; then
        case "$w" in
          --no-preserve-root) echo "C-09"; return 0 ;;
          --recursive)        recursive=1 ;;
          --*)                ;;
          -*)                 case "$w" in *[rR]*) recursive=1 ;; esac ;;
          /|"/*"|/.|"~"|"~/"|"~/*"|'$HOME'|'$HOME/'|'$HOME/*'|'${HOME}'|'${HOME}/'|'${HOME}/*')
                              wipe=1 ;;
        esac
      fi
      base=${w##*/}
      [ "$w" = "push" ] && pushed=1
      [ "$base" = "rm" ] && removing=1
    done
    # Judged at the end of the segment: `rm / -rf` puts the flags last, and a lease
    # may come before or after the refspec it covers.
    [ -n "$wipe" ] && [ -n "$recursive" ] && { echo "C-09"; return 0; }
    if [ -n "$lease" ]; then
      [ -n "$tomain" ] && { echo "C-02:protected"; return 0; }
      { [ -n "$unnamed" ] || [ "$npos" -lt 2 ]; } && { echo "C-02:unnamed"; return 0; }
    fi
  done <<< "$seps"
  return 0
}

# hook_gone_paths <root> — one path per line: every tracked file git reports removed,
# and the old name of every rename. These changes leave no file to date, so done-check
# cannot judge them by mtime; the marker lists the ones a verify ran with (`gone=`), and
# a removal the marker does not list was made after that verify. Read NUL-delimited
# (-z): a rename comes as `XY new\0old\0`, and no path is quoted.
# scripts/dev-kit-verify-mark.sh carries its own copy; keep the two alike.
hook_gone_paths() {
  local e xy old
  git -C "$1" status --porcelain -z --untracked-files=no 2>/dev/null \
    | while IFS= read -r -d '' e; do
        xy=${e:0:2}
        case "$xy" in
          (R?|?R) IFS= read -r -d '' old || old=""; [ -n "$old" ] && printf '%s\n' "$old" ;;
          (C?|?C) IFS= read -r -d '' old || true ;;
        esac
        case "$xy" in (*D*) printf '%s\n' "${e:3}" ;; esac
      done
  return 0
}

# Where a session started in a tree, so done-check can judge what it COMMITTED there
# (2.7.2). done-check read `git status` alone: a session that committed before it
# stopped had a clean tree and was never asked for a verify. In GHL-MCP on
# 2026-12-17..19 that was 21 session starts with no recorded pass, and 18 pull-request
# runs that failed on something a laptop reproduces.
#
# hook_session_base_note <payload> — notes HEAD for this session in this tree, once.
# Called by session-context.sh, and by guard.sh on a session's commands, because a
# session that starts in one checkout and moves into a worktree fires no SessionStart
# there. The first note stands: SessionStart fires again on resume and compact, and by
# then HEAD holds the session's own commits.
#
# The note is in the tree's own git dir (a linked worktree has its own), never in the
# working tree: an untracked file there would show in `git status` and change what a
# content-addressed check sees (GHL-MCP's pre-push hook hashes the working tree).
# No session_id in the payload, or no git dir: nothing is noted, and done-check judges
# the working tree alone, as it did before.
HOOK_EMPTY_TREE=4b825dc642cb6eb9a060e54bf8d69288fbee4904
hook_session_base_file() {
  local gd; gd=$(git rev-parse --absolute-git-dir 2>/dev/null) || return 1
  printf '%s/dev-kit-session-base' "$gd"
}
hook_session_base_note() {
  local d sid f head
  sid=$(hook_top_field "$1" session_id); [ -n "$sid" ] || return 0
  d=$(hook_top_field "$1" cwd)
  { [ -n "$d" ] && [ -d "$d" ]; } || d=.
  f=$(cd "$d" 2>/dev/null && hook_session_base_file) || return 0
  if [ -f "$f" ] && awk -F'\t' -v s="$sid" '$1 == s { found = 1 } END { exit !found }' "$f" 2>/dev/null; then
    return 0
  fi
  # A repository with no commit yet starts from the empty tree.
  head=$(git -C "$d" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null) || head=$HOOK_EMPTY_TREE
  printf '%s\t%s\t%s\n' "$sid" "$head" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$f" 2>/dev/null || return 0
  # Newest 200 sessions; an older one is no longer running.
  if [ "$(wc -l < "$f" 2>/dev/null | tr -d ' ')" -gt 200 ] 2>/dev/null; then
    tail -200 "$f" > "$f.tmp.$$" 2>/dev/null && mv -f "$f.tmp.$$" "$f" 2>/dev/null || rm -f "$f.tmp.$$" 2>/dev/null
  fi
  return 0
}
# hook_session_base <payload> — the commit (or empty tree) this session started from in
# the CURRENT tree, or nothing when none was noted or the object is gone.
hook_session_base() {
  local sid f base
  sid=$(hook_top_field "$1" session_id); [ -n "$sid" ] || return 0
  f=$(hook_session_base_file) || return 0
  [ -f "$f" ] || return 0
  base=$(awk -F'\t' -v s="$sid" '$1 == s { print $2; exit }' "$f" 2>/dev/null)
  [ -n "$base" ] || return 0
  git cat-file -e "$base" 2>/dev/null || return 0
  printf '%s' "$base"
}
