#!/usr/bin/env bash
# dev-kit PreToolUse guard. Exit 2 = hard block, stderr returned to Claude.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/_parse.sh"
hook_opted_in || exit 0

input=$(cat)
cmd=$(hook_field "$input" "command")
# Which field it came from matters for the dotenv rule below: a command can be
# read for intent (`cat` leaks, `test -f` does not), a bare path cannot. Read
# would dump the file and an Edit payload carries its content, so a path gets
# the strict treatment.
via_path=""
[ -z "$cmd" ] && { cmd=$(hook_field "$input" "file_path"); [ -n "$cmd" ] && via_path=1; }
[ -z "$cmd" ] && { cmd=$(hook_field "$input" "path"); [ -n "$cmd" ] && via_path=1; }

# A guard that cannot read its input must not pretend to pass. This hook is
# wired with a matcher (Write|Edit|Bash), so every payload it sees MUST yield a
# command or path — key-present-but-nothing-extracted is a parse failure, not
# a pass ({"tool_input":{}} and truncated payloads land here).
if [ -z "$cmd" ] && [ -n "$input" ]; then
  log_deny "G-03" "no extractable field from tool input"
  echo "BLOCKED: guard.sh could not extract a command or path from the tool input." >&2
  echo "Install jq or python3, or fix the hook/matcher. Refusing to allow unverified." >&2
  exit 2
fi
[ -z "$cmd" ] && exit 0

# A session that moves into another tree fires no SessionStart there. Its first command
# does reach this hook, before it can commit anything: note where it starts (2.7.2;
# hooks/_parse.sh hook_session_base_note). Commands only: a read or an edit moves no HEAD.
[ -z "$via_path" ] && hook_session_base_note "$input"

# deny <rule-id> <message> [arm]. If a deny ever needs the id UNREGISTERED, that
# is a registry-honesty gap: give the rule a row (IDs are permanent, A9) before
# shipping the deny — the fire report flags UNREGISTERED loudly for a reason.
#
# The arm names WHICH branch of the rule fired. For a secret-class rule it is
# the only telemetry there is, because the command itself is withheld
# (hooks/_parse.sh). Always a fixed label chosen here, never anything from $cmd.
deny() { log_deny "$1" "$cmd" "${3-}"; echo "BLOCKED by dev-kit [$1]: $2" >&2; exit 2; }

shopt -s nocasematch

# nocasematch (below) turns every bare-substring pattern into an English-word
# pattern too. The rules that follow are therefore matched against the command
# with the documented-safe .env variants removed: the C-01 message tells you to
# use .env.example, so firing C-01 on .env.example contradicts the guard's own
# instruction. Removal, not a separate allow-arm — `case` stops at the first
# match, so an allow-arm for .env.example would skip every rule after it and
# `cat .env.example && git push --force` would sail through.
scrubbed=${cmd//.env.example/}
scrubbed=${scrubbed//.env.sample/}
scrubbed=${scrubbed//.env.template/}

# C-03 is checked here rather than in the case below because it needs two
# conditions, not one substring. A bare `TRUNCATE` match denies the English word
# "truncated" — that is not hypothetical, it denied this repo's own commit
# message and then denied the `grep truncate hooks/guard.sh` that went looking
# for the cause. So: either an unambiguous two-word SQL form, or a bare verb in
# a command that is demonstrably talking to a database.
sql_hit=""
case "$scrubbed" in
  *"DROP DATABASE"*|*"DROP SCHEMA"*|*"TRUNCATE TABLE"*|*"TRUNCATE ONLY"*) sql_hit=1 ;;
esac
if [ -z "$sql_hit" ]; then
  case "$scrubbed" in
    *psql*|*mysql*|*mariadb*|*sqlite3*|*psycopg*|*dbshell*|*".sql"*)
      case "$scrubbed" in
        *TRUNCATE*|*"DROP TABLE"*|*"DROP DATABASE"*|*"DROP SCHEMA"*) sql_hit=1 ;;
      esac ;;
  esac
fi
[ -n "$sql_hit" ] && deny "C-03" "destructive database operation. Use a migration, or scripts/dev-reset.sh locally."

# Dotenv files: the question is whether a VALUE reaches this transcript, not
# whether a filename appears in the command.
#
# Matching the filename alone denied `test -f`, `ls`, `wc`, `cp`, `cut -d= -f1`
# and every `process.env` / `os.environ` in ordinary Node and Python — none of
# which emit a value — while catching `cat`, which does. A guard that blocks the
# safe majority is one people learn to route around, and the industry consensus
# on secret scanning says the fix is narrower rules, not broader ones.
#
# Two stages: is a dotenv file referenced at all, and if so would this command
# print it? The reference test is anchored so a property access (preceded by an
# identifier character) is not a filename.
#
# A DOT is excluded from that anchor too, and for the same reason one character
# further along: `const { KIT, ...env } = process.env` is a rest-spread, and the
# spread's third dot sits exactly where the anchor expected a separator, so an
# ordinary destructure denied as a dotenv read — including the one that found
# this. A dotenv path never carries a dot immediately before the name: `./.env`
# and `../.env` end in a slash, and `..env` is a different file. The cases below
# hold both halves.
#
# Known imprecision: `case` globbing cannot prove the reader verb TARGETS the
# dotenv file, only that both appear. `cat README.md && test -f .env` therefore
# denies. That fails safe, it is rare, and the alternative is a shell parser in
# a hook that has to stay fast and dependency-free.
#
# And the name has to END where a file name ends. The anchor above only looked
# BEFORE `.env`, so any word that merely starts with "env" matched: GitHub's
# deployments API names a field `environment`, and `gh api …/deployments --jq
# '… \(.environment) …'` denied, as would every jq `.envelope`. Two denies of
# that shape in GHL-MCP between 2026-09-12 and 2026-09-15. After the name: the
# end of the command, a separator, a dot that starts a suffix (`.env.local`),
# or `rc`.
envref=""
case "$scrubbed" in
  ".env"|".env"[!A-Za-z0-9_]*|".envrc"|".envrc"[!A-Za-z0-9_]*) envref=1 ;;
  *[!A-Za-z0-9_.]".env"|*[!A-Za-z0-9_.]".env"[!A-Za-z0-9_]*) envref=1 ;;
  *[!A-Za-z0-9_.]".envrc"|*[!A-Za-z0-9_.]".envrc"[!A-Za-z0-9_]*) envref=1 ;;
esac
if [ -n "$envref" ]; then
  # ALLOWLIST, not a denylist. A previous revision listed the verbs that print a
  # file — cat, head, less and eight others — and allowed everything else. An
  # adversarial review measured that against the filename rule it replaced: 65
  # commands the old rule denied were newly allowed, only 4 of them intended.
  # The other 61 were working leaks — awk, sed -n, python3 -c, base64,
  # `source .env && env`, `docker run --env-file`, `curl -d @.env`, `scp`, and
  # `tac`, which is cat spelled backwards. That last one is the argument: if a
  # verb list loses to reversing a word, the list was never the mechanism.
  # "Which programs print a file" has no finite answer; "which operations on a
  # secrets file are safe" has a short one, so enumerate that instead and deny
  # by default.
  #
  # Safe means the command emits no value and moves none anywhere readable.
  # Every segment of the command must be safe — one unsafe segment condemns the
  # whole line, because `test -f .env && cat .env` is not a safe command.
  safe=1

  # Constructs that can smuggle a read past any verb check at all. Command
  # substitution, eval, xargs and a redirect FROM the file all execute or emit
  # something this parser cannot see.
  case "$scrubbed" in
    *'$('*|*'`'*|*eval*|*xargs*|*'<'*) safe="" ;;
  esac

  if [ -n "$safe" ]; then
    # Split on the separators that start a new command, then require every
    # segment's leading verb to be one we have reasoned about.
    seps=${scrubbed//&&/$'\n'}; seps=${seps//||/$'\n'}
    seps=${seps//;/$'\n'};      seps=${seps//|/$'\n'}
    while IFS= read -r seg; do
      seg=${seg#"${seg%%[![:space:]]*}"}          # ltrim
      [ -z "$seg" ] && continue
      # Strip leading control-flow keywords rather than allowing them. Splitting
      # on `;` yields `do cat .env`, whose first word is `do` — so treating `do`
      # as safe would wave the `cat` straight through. Measured: it did, until
      # this loop was added. Keywords are transparent, not permitted.
      while :; do
        w=${seg%%[[:space:]]*}
        case "$w" in
          # A loop or case HEADER runs no command — `for p in a b` is a variable
          # and a word list, so stripping the keyword would leave `p` as the
          # "verb". The whole segment is transparent.
          for|case) seg=""; break ;;
          # These PRECEDE a command on the same segment: strip and judge what
          # follows. `do cat .env` must be judged on the cat.
          do|done|then|else|elif|fi|esac|if|while|until|'{'|'}')
              rest=${seg#"$w"}; rest=${rest#"${rest%%[![:space:]]*}"}
              [ -z "$rest" ] && { seg=""; break; }
              seg=$rest ;;
          *)  break ;;
        esac
      done
      [ -z "$seg" ] && continue                   # segment was only keywords
      verb=${seg%%[[:space:]]*}; verb=${verb##*/}  # first word, path stripped
      case "$verb" in
        # Existence, metadata, shape. Emit nothing from inside the file.
        test|'['|'[['|ls|wc|stat|file|du|touch|true|:|cd|echo|printf|mkdir|chmod) ;;
        # Copy and move: bytes go somewhere, nothing is printed. Restricted to a
        # dotenv-shaped destination, so `cp .env docs/notes.txt` — which stages a
        # secret for a later read or a commit — is not quietly safe.
        cp|mv) dest=${seg##* }                       # last word is the destination
               case "$dest" in *.env|*.env.*|*.envrc) ;; *) safe="" ;; esac ;;
        # In-place only. Without -i, sed prints.
        sed) case "$seg" in *" -i"*) ;; *) safe="" ;; esac ;;
        # Counts, verdicts and filenames only. -C is CONTEXT and prints matches;
        # nocasematch would have folded it into -c, so match case-sensitively.
        grep|egrep|rg)
            case "$seg" in
              *" -c "*|*" -q "*|*" -l "*|*" -L "*|*--count*|*--quiet*|*--files-with-matches*) ;;
              *) safe="" ;;
            esac ;;
        # Key names only. -f2 is every value, -c is a character range over the
        # whole line: the previous deny message recommended `cut -d= -f1` while
        # allowing both of those.
        cut) case "$seg" in *"-f1"*|*"-f 1"*) ;; *) safe="" ;; esac ;;
        *) safe="" ;;
      esac
      [ -z "$safe" ] && break
    done <<< "$seps"
  fi

  # A file-targeting tool gives no verb to judge at all. Read dumps the file
  # outright and an Edit payload carries its content, so a bare path is never
  # safe. This branch survived the review's bypass attempts intact.
  [ -n "$via_path" ] && safe=""

  [ -z "$safe" ] && deny "C-01" "that would expose the file's values — printing them here, or copying them somewhere they can be read or committed. Safe: test -f, ls, wc, stat, cut -d= -f1 for key names, grep -c/-q/-l, sed -i, and cp/mv to a .env* name. Reference a value as \$VAR." "dotenv"
fi

# Credential literals by issuer shape. The named-assignment arm below only
# catches a value assigned to a recognisably-named variable, so a bare
# `printf sk-live-… > file` walks past it — a literal secret in the command
# text, which this transcript then keeps.
#
# A regex, not a glob, because the discriminator is "followed by a long token":
# `sk-SK` is a locale and `$npm_package_version` is in every package.json
# script, while `sk-<40 chars>` and `AKIA<16>` are keys. An earlier glob version
# denied both of those false positives, the npm one in every repo the plugin is
# installed in.
#
# nocasematch is off for this test on purpose: the AWS prefixes are uppercase by
# definition, and folding case would deny the word "asia".
#
# Known limit, stated rather than implied: this catches KNOWN ISSUERS ONLY. A
# bare hex token, a JWT, or a `postgres://user:pass@host` URL has no prefix to
# match and passes. Entropy scoring would reach those; it is deliberately not
# here, because a hook must stay fast and dependency-free, and a scorer tuned
# loose enough to catch them flags every UUID and content hash.
shopt -u nocasematch
if [[ "$scrubbed" =~ (^|[^A-Za-z0-9_])(sk-[A-Za-z0-9]{12,}|sk-proj-|sk-live-|sk-test-|sk_live_|sk_test_|rk_live_|pk_live_|ghp_[A-Za-z0-9]{8,}|gho_[A-Za-z0-9]{8,}|ghs_[A-Za-z0-9]{8,}|ghu_[A-Za-z0-9]{8,}|github_pat_|glpat-[A-Za-z0-9_-]{12,}|xox[baprs]-[A-Za-z0-9-]{10,}|AKIA[A-Z0-9]{12,}|ASIA[A-Z0-9]{12,}|shpat_[a-f0-9]{16,}|hf_[A-Za-z0-9]{20,}|-----BEGIN[ A-Z]*PRIVATE\ KEY) ]]; then
  shopt -s nocasematch
  deny "C-01" "that is a credential literal sitting in the command text, where this transcript keeps it. Put the value in your shell or a dotenv file and reference it as \$VAR." "literal"
fi
shopt -s nocasematch

# `.key` and `keystore` are file markers and ordinary code at the same time —
# a property access, a jq filter, an English word. Anchoring `.key` on what
# FOLLOWS it fixed the identifier that KEEPS GOING (`list(d.keys())`,
# `$cfg.keyboard`), but a property access ENDS exactly where an extension ends,
# so `d.key },` and `jq '.rows[].key'` denied too, and `grep keystore` denied
# the search for the cause — the story C-03 tells about a bare TRUNCATE.
#
# The `.env` anchor above cannot be borrowed: a dotenv file has nothing before
# its dot, so an identifier there proves a property. A key file always has
# something before its dot, which makes `server.key` and `d.key` the same
# shape. The token alone can never decide.
#
# So two signals, the way C-03 takes two: the marker is referenced, AND either
# it sits in a path or the command carries a verb that would put the file's
# bytes into this transcript or into another file. `ls`, `test -f` and `stat`
# are not such verbs — the dotenv arm above already calls them safe, for the
# case that guards actual values.
#
# Known gaps, stated rather than hidden: an interpreter that opens the file
# itself — `python3 -c "open('site.key').read()"` — carries neither signal, and
# since 2.2.3 neither does a variable that carries the name into another
# segment: `f=server.key; cat "$f"`. The reading verb must share a segment with
# the name (below), because the looser rule denied every `… x.key … | head`.
# The names that only ever mean key material (`id_rsa`, `.pem`,
# `credentials.json`) still deny on any mention below, and a bare file_path is
# always strict, which is the route a Read or an Edit would take.
keyref=""
case "$scrubbed" in
  # A path or an extension, never the bare word.
  *"keystore/"*|*"/keystore"*|*".keystore"*) keyref=1 ;;
  *".key"|*".key"[!A-Za-z0-9_]*) keyref=2 ;;
esac
if [ "$keyref" = 2 ]; then
  keyref=""
  # A path: the slash and the extension in one token, no whitespace between.
  # `scripts/x.py -c 'print(d.key)'` has a slash and a `.key`, but not in the
  # same word, and that is the whole difference. Judged word by word, because a
  # sed substitution is one word holding both — `s/row\.key/row.id/` — and no
  # file name starts with `s/` or escapes its dot.
  set -f
  for word in $scrubbed; do
    [[ "$word" =~ /[^[:space:]]*\.key([^A-Za-z0-9_]|$) ]] || continue
    bare=${word#\"}; bare=${bare#\'}
    case "$bare" in s/*) continue ;; esac
    case "$word" in *'\.key'*) continue ;; esac
    keyref=1; break
  done
  set +f
  # Or a verb that reads the file out, or puts its bytes somewhere they persist.
  # Judged in VERB POSITION and case-sensitively, both learned the hard way on
  # this fix's own commit: `git push origin HEAD` matched `head` when the list
  # was applied to the whole line under nocasematch. The verb of that command
  # is `git`.
  if [ -z "$keyref" ]; then
    seps=${scrubbed//&&/$'\n'}; seps=${seps//||/$'\n'}
    seps=${seps//;/$'\n'};      seps=${seps//|/$'\n'}
    shopt -u nocasematch
    while IFS= read -r seg; do
      seg=${seg#"${seg%%[![:space:]]*}"}
      # Control-flow keywords are transparent, not permitted — the dotenv arm
      # above has the measurement that made that necessary.
      while :; do
        w=${seg%%[[:space:]]*}
        case "$w" in
          for|case) seg=""; break ;;
          do|done|then|else|elif|fi|esac|if|while|until|'{'|'}')
              rest=${seg#"$w"}; rest=${rest#"${rest%%[![:space:]]*}"}
              [ -z "$rest" ] && { seg=""; break; }
              seg=$rest ;;
          *)  break ;;
        esac
      done
      [ -z "$seg" ] && continue
      verb=${seg%%[[:space:]]*}; verb=${verb##*/}
      case "$verb" in
        cat|tac|bat|less|more|head|tail|nl|strings|xxd|od|base64|cp|mv|scp|rsync|install|tar|zip|curl|openssl|ssh-keygen|ssh-add|gpg|keytool|certutil)
            # Only when it reads THIS segment's `.key`. Anywhere in the command
            # was the rule before 2.2.3, so `head` reading a pipe denied
            # `… r.key … | head -5`: 11 of 14 C-01 denies in GHL-MCP between
            # 2026-09-12 and 2026-09-15.
            shopt -s nocasematch
            case "$seg" in *".key"|*".key"[!A-Za-z0-9_]*) keyref=1 ;; esac
            shopt -u nocasematch
            [ -n "$keyref" ] && break ;;
      esac
    done <<< "$seps"
    shopt -s nocasematch
  fi
  # Read dumps the file and an Edit payload carries its content, so a bare path
  # is never safe — the same branch the dotenv arm relies on.
  [ -n "$via_path" ] && keyref=1
fi
[ -n "$keyref" ] && deny "C-01" "key material is off-limits. Reference it by path in config; never read it into a transcript." "key-file"

case "$scrubbed" in
  # Key material, unlike a dotenv file, has no safe read: any mention denies.
  # It is also rare in ordinary work, so the strictness costs nothing. `.pem`
  # has to end where an extension ends, though, or `config.pemPath` denies.
  *"id_rsa"*|*".pem"|*".pem"[!A-Za-z0-9_]*|*"credentials.json"*)
      deny "C-01" "key material is off-limits. Reference it by path in config; never read it into a transcript." "key-name" ;;
  # Unambiguous crypto terms: no ordinary-code reading, so no second signal.
  *"mnemonic"*|*"seed phrase"*)
      deny "C-01" "key material is off-limits." "crypto-term" ;;
  *"PRIVATE_KEY"*|*"SECRET_KEY"*|*"_TOKEN="*|*"API_KEY="*)
      deny "C-01" "never interpolate a credential into a command. Reference the env var by name." "env-assign" ;;
  # (Credential literals by issuer shape are matched below, with a regex —
  #  glob patterns cannot express "followed by a long token", which is what
  #  separates a real key from a word that merely starts the same way.)
  # The flag itself, terminal or followed by whitespace — not every flag that
  # merely starts with it (`--broadcast-mode=off` broadcasts nothing).
  *"--broadcast"|*"--broadcast"[[:space:]]*)
      deny "KS-01" "no transaction broadcasting from an agent session. Use anvil or a fork." "broadcast" ;;
  # An endpoint or a network selection, not the word. `cat docs/mainnet.md` and
  # a commit message about the mainnet launch are not RPC calls.
  *"infura.io"*|*"alchemy.com"*|*"polygon-rpc.com"*|*"://"*"mainnet"*)
      deny "KS-02" "no mainnet RPC in an agent session. Use a local or forked chain." "rpc-host" ;;
  *"--network mainnet"*|*"--network=mainnet"*|*"--chain mainnet"*|*"--chain=mainnet"*)
      deny "KS-02" "no mainnet RPC in an agent session. Use a local or forked chain." "network-flag" ;;
  *"--rpc-url"*"mainnet"*|*"--fork-url"*"mainnet"*)
      deny "KS-02" "no mainnet RPC in an agent session. Use a local or forked chain." "rpc-url" ;;
  # Root and home themselves — terminal, or with a following argument or glob.
  # `rm -rf /` as a bare substring also denies `rm -rf /tmp/scratch`, which is
  # exactly where a session is told to put its scratch work.
  # Read word by word, wherever the flags sit: hook_force_or_wipe below.
  *":(){"*)
      deny "C-09" "destructive command." ;;
esac

# A forced push, and a recursive delete of root or home, in any word order
# (hooks/_parse.sh has the reading and why the literal patterns were replaced).
# The project's own long-lived branches, one a line, `#` for a comment. Added to main,
# master and production, which are always protected.
protected_extra=""
guard_root=$(git rev-parse --show-toplevel 2>/dev/null) || guard_root=""
if [ -n "$guard_root" ] && [ -f "$guard_root/.claude/protected-branches" ]; then
  protected_extra=$(sed -e 's/#.*//' "$guard_root/.claude/protected-branches" 2>/dev/null | tr -s '[:space:]' ' ')
fi
case "$(hook_force_or_wipe "$scrubbed" "$protected_extra")" in
  C-02)           deny "C-02" "force-push is human-only. A --force-with-lease push that names a branch other than a protected one is allowed." ;;
  C-02:protected) deny "C-02" "a lease push onto a protected branch (main, master, production, or one listed in .claude/protected-branches) is human-only." ;;
  C-02:unnamed)   deny "C-02" "a lease push must say which branch it moves. Name it: git push --force-with-lease origin <branch>. HEAD, no refspec, --all and --mirror move whatever is checked out where the command runs." ;;
  C-09)           deny "C-09" "destructive command." ;;
esac

# C-11 — an npm install whose node_modules is a link.
#
# A worktree often links its node_modules to another checkout's install, so one
# install serves many trees. An install run through that link reaches the other
# tree. `npm ci` deletes every entry of node_modules before it installs, and
# through a link those entries are the other checkout's packages; it then puts a
# real directory where the link was. On 2026-10-31 one GHL-MCP worktree's
# `npm --prefix apps/operator-ui ci` emptied the main checkout's install this
# way, and every worktree linked to it lost its packages. Reproduced on npm
# 11.21.1: the link's target was left empty. `npm install` was measured too and
# left the target alone — it replaced the link with a full install of its own.
# It is denied for that smaller reason: a tree that shared an install gains a
# second one, and on 2026-11-04 parallel installs took that machine's disk from
# 17 GB free to under 1 GB. The remedy is the same for both, and deliberate:
# remove the link in its own command (`rm node_modules` removes the link, never
# the files it points at), then install.
#
# Where an install lands: the session's cwd, moved by any `cd` before it in the
# command, or by --prefix / -C. With neither, npm walks up to the nearest
# directory holding a package.json or a node_modules, and so does this. A
# directory this cannot work out — a variable, a substitution, `cd -` — denies,
# because a guard that cannot evaluate its input must not pass it (G-03).
# Heredoc bodies are data and are skipped, so a commit message that mentions
# `npm ci` is not an install.
#
# Known gaps, stated: npm only — pnpm, yarn and bun were not measured. A quoted
# path with a space in it is split like any other word, resolves to a directory
# that does not exist, and passes. A `cd` inside a subshell is treated as if it
# persisted. The `rm` that removes the link must be its own command, because the
# link is judged as it stands before this command runs.
c11_dir() { # <base> <word>: the absolute directory a cd or --prefix names, or nothing when it cannot be known
  local base=$1 p=$2
  p=${p%)}; p=${p#\"}; p=${p%\"}; p=${p#\'}; p=${p%\'}
  case "$p" in ''|-|*'$'*|*'`'*|*'*'*|*'?'*|*'('*) return 0 ;; esac
  case "$p" in '~') p=$HOME ;; '~/'*) p=$HOME/${p#\~/} ;; '~'*) return 0 ;; esac
  case "$p" in /*) ;; *) [ -n "$base" ] || return 0; p=$base/$p ;; esac
  printf '%s' "$p"
}
c11_segment() { # one command segment: a cd moves $here; an npm install through a link denies
  set -- $1
  local w
  while [ $# -gt 0 ]; do                       # openers, control flow, VAR=value prefixes
    case "$1" in
      '('*) w=${1#\(}; shift; [ -n "$w" ] && set -- "$w" "$@" ;;
      '{'|do|then|else|elif|if|while|until|'!'|time) shift ;;
      [A-Za-z_]*=*) shift ;;
      *) break ;;
    esac
  done
  [ $# -eq 0 ] && return 0
  local verb=${1##*/}; shift
  case "$verb" in
    cd) { [ "${1-}" = -P ] || [ "${1-}" = -L ]; } && shift
        if [ $# -eq 0 ]; then here=$HOME; else here=$(c11_dir "$here" "$1"); fi ;;
    npm)
      local sub="" prefix="" kind a t up to
      while [ $# -gt 0 ]; do
        a=$1; shift
        case "$a" in
          --prefix|-C) prefix=${1-}; [ $# -gt 0 ] && shift ;;
          --prefix=*)  prefix=${a#--prefix=} ;;
          -*) ;;
          *) [ -z "$sub" ] && sub=${a%%[\)\"\']*} ;;
        esac
      done
      case "$sub" in
        ci|clean-install|ic|install-clean|isntall-clean|cit|install-ci-test|clean-install-test|sit) kind=ci ;;
        install|i|in|ins|inst|insta|instal|isnt|isnta|isntal|isntall|add|it|install-test) kind=install ;;
        *) return 0 ;;
      esac
      if [ -n "$prefix" ]; then t=$(c11_dir "$here" "$prefix"); else t=$here; fi
      [ -n "$t" ] || deny "C-11" "cannot tell which directory this npm $sub installs into: a cd or --prefix names a variable or a substitution. Through a linked node_modules an install can wipe another tree's packages, so write the path out." "unresolved"
      if [ -z "$prefix" ]; then
        up=$t
        while [ "$up" != / ] && [ ! -f "$up/package.json" ] && [ ! -e "$up/node_modules" ] && [ ! -L "$up/node_modules" ]; do
          up=${up%/*}; [ -n "$up" ] || up=/
        done
        [ "$up" = / ] || t=$up
      fi
      if [ -L "$t/node_modules" ]; then
        to=$(readlink "$t/node_modules")
        [ "$kind" = ci ] && deny "C-11" "$t/node_modules is a link to $to. npm ci empties the directory a link points at before it installs, so this would wipe the packages of every tree sharing that install. To give this tree its own install, remove the link in its own command first (rm $t/node_modules removes only the link), then run npm ci." "ci-through-link"
        deny "C-11" "$t/node_modules is a link to $to, an install other trees share. npm install would put a second full install here in place of the link. If this tree needs its own, remove the link in its own command first (rm $t/node_modules removes only the link), then install; otherwise use the shared install as it is." "install-through-link"
      fi ;;
  esac
}
if [ -z "$via_path" ]; then
  case "$cmd" in *npm*)
    shopt -u nocasematch
    here=$(hook_top_field "$input" cwd)
    { [ -n "$here" ] && [ -d "$here" ]; } || here=$PWD
    seps=${cmd//&&/$'\n'}; seps=${seps//||/$'\n'}
    seps=${seps//;/$'\n'};      seps=${seps//|/$'\n'}
    heredoc=""
    set -f
    while IFS= read -r seg; do
      seg=${seg#"${seg%%[![:space:]]*}"}
      if [ -n "$heredoc" ]; then              # inside a heredoc body: data until its terminator
        [ "${seg%"${seg##*[![:space:]]}"}" = "$heredoc" ] && heredoc=""
        continue
      fi
      opening=""
      case "$seg" in *'<<'*)
        rest=${seg#*<<}
        case "$rest" in '<'*) ;; *)           # <<< is a here-string, not a heredoc
          rest=${rest#-}; rest=${rest#"${rest%%[![:space:]]*}"}
          opening=${rest%%[[:space:]]*}
          opening=${opening#\'}; opening=${opening%\'}; opening=${opening#\"}; opening=${opening%\"} ;;
        esac ;;
      esac
      [ -n "$seg" ] && c11_segment "$seg"
      heredoc=$opening
    done <<< "$seps"
    set +f ;;
  esac
fi
exit 0
