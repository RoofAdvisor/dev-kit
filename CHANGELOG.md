# Changelog

## 2.8.1 — four things a `/project-init` retrofit could not do as written

- **`rule-zero.sh` allows `.claude/settings.json` beside `.claude/settings.local.json`.** It
  read the first as a variant of the second, so step 6 failed in any repo with local settings.
- **New: `templates/tests/hooks_test.sh`, the project's own hooks harness.** Step 11 copied
  the kit's harness, which tests `../hooks` and cannot run outside the plugin, so the
  scaffolded `gates.yml` job `hooks` could not pass. The new one tests the project's
  `guard-local.sh` and its wiring. A project that copied the old file replaces it with this one.
- **New: `templates/scaffold/fetch-dev-kit.sh`, for npm 12.** npm 12 refuses git
  dependencies by default, so step 9's `github:` devDependency failed. The script clones the
  pinned tag into the same `node_modules` path, with no npm setting overridden. `gates.yml`
  runs it where a project has one; projects with an earlier `gates.yml` re-copy it.
- **`nginx-lb.conf` shares its upstream across workers (`zone`).** Each worker kept its own
  round-robin turn, so a short cross-instance test could reach only one instance.
- New harness `tests/scaffold_test.sh`.

## 2.8.0 — a push needs a verify that passed on its content, and the banner links the skills page

- **New: the pre-push check, `scripts/dev-kit-verified-tree.sh`.** The Stop hook asks a
  session whether it verified. Nothing asked the push. A passing verify now records the
  git tree id of the content it ran on, and a scaffolded git hook (`.githooks/pre-push`,
  from `templates/scaffold/githooks/pre-push`) refuses a branch push whose content has
  no such record. Built first in GHL-MCP on 2026-12-20, where all 18 failed pull-request
  runs of three days were failures a laptop reproduces; this is the same rule for every
  project that pins the kit.
  - Content, not time. A commit made after the verify, or an amended message, changes
    no tree and needs no second run. One changed byte does.
  - `dev-kit-verify-mark.sh` records a pass only when the content is the same before
    and after the run. `verify-record.sh` records a verify run through Claude's Bash tool.
  - A full verify vouches for the content whatever its base. A fast verify counts only
    from the merge-base it measured the change against.
  - Not judged: a delete, a tag, the default branch. A branch that changes nothing is
    let through and says nothing was checked.
  - The kit's own runtime files (`.claude/.last-verify`, `.session-log`,
    `.enforcement-log`) are left out of both sides, so a repo that never ignored them
    still matches.
  - The hook runs no test. `git push --no-verify` skips it; CI still gates the merge.
    With the kit's script missing it refuses and says to run `npm ci`.
- **Opt-in for existing projects.** `/project-init` writes the hook for a new project.
  An existing one gets it through `/framework-upgrade`, which offers it and does not
  assume. Nothing changes in a repo until `.githooks/pre-push` is there and
  `core.hooksPath` points at it.
- **The session-start banner links the skills-and-process page**, so a session can hand
  the link over when asked what dev-kit can do or what to run next.
  `DEV_KIT_REFERENCE_URL` replaces the link; set empty, the line is dropped. The default
  page is the owner's and opens only for people it is shared with.

## 2.7.3 — a session that only pulled is not asked for a verify

2.7.2 made the Stop hook judge what a session committed. It judged every path that
differed between the session's start and `HEAD`, so a session that only pulled, and
wrote nothing, was asked to verify other people's commits.

- **Only the session's own work is asked about.** A commit already on the remote's
  default branch is not the session's. Only that branch: a commit the session pushed to
  its own branch is still its own.
  - Pulled, wrote nothing: not asked.
  - A docs-only commit of its own beside a pull of source: not asked.
  - Source work of its own, committed or not, plus a pull: asked, and the pulled files
    count, since nothing has verified the two together.
  - Merging the default branch into a feature branch makes a commit of the session's
    own, so it is asked about; a fast-forward is not.
  - No remote default branch to compare with: every commit since the start is the
    session's, as in 2.7.2.
- **Fixed:** a file the session added and later removed, both in commits, is no
  difference between its start and `HEAD`, so removing it after the last pass was never
  seen. Committed removals are now read from the commits themselves. In a repository
  with no commit when the session started, that lookup also used a range that names no
  commit.


## 2.7.2 — committed work is asked for a verify too

The Stop hook read `git status`, so a session that committed before it stopped had a
clean tree and was never asked for a verify. Found in GHL-MCP: on 2026-12-17..19 its
session log shows 21 session starts and no recorded verify pass, and all 18 failed
pull-request runs of those days failed on something a laptop reproduces.

- **done-check judges what the session committed, not only what is uncommitted.** A
  session's first hook call in a tree notes the commit it started from. Every source
  path that differs between that commit and `HEAD` is judged with the uncommitted ones,
  by the same filters and the same clock.
  - Committed with no verify recorded: blocked.
  - Edited after the last pass, then committed: blocked.
  - Verified, then committed: not asked again. A file's mtime is when it was written,
    not when it was committed.
  - A deletion committed after the last pass: blocked, dated by its commit. One the
    verify already ran with is not.
  - Docs-only commits, and commits made before the session started, are not asked about.
- **Where the start is noted.** `session-context.sh` notes it at SessionStart, and
  `guard.sh` on a session's first command in a tree, since a session that starts in one
  checkout and moves into a worktree fires no SessionStart there. The first note stands
  across resume and compact. It is kept in the tree's own git dir
  (`dev-kit-session-base`), never in the working tree, so `git status` and any check
  that hashes the working tree never see it.
- **What a session will notice.** Pulling or rebasing in a tree during a session brings
  in commits the session did not write; their files are freshly written, so done-check
  asks for a verify before the session can stop. It still blocks only the first stop of
  a turn.
- **Not covered.** A payload with no `session_id`, and a session that began before this
  version was installed, have no note: only the working tree is judged, as before.

## 2.7.1 — a lease is not a bare force, and the test count survives a binary fixture

Two things found upgrading roof-club and GHL-MCP to 2.7.0.

- **`--force-with-lease` is allowed again, when the command names a branch that is not
  protected.** 2.7.0 read a forced push word by word and denied the lease at every
  position; before it, the lease was denied only straight after `push`. GHL-MCP's owner
  ruling of 2026-08-17 allows a lease for stacked-PR rebases: it refuses to move a ref
  someone else advanced. Now, in `guard.sh` and the fallback `guard-local.sh`:
  - a bare force (`--force`, `-f`, a `-uf` cluster, a `+refspec`) is denied wherever it
    sits, beside a lease or not;
  - a lease is denied when a refspec lands on a protected branch: `main`, `master`,
    `production` (`main`, `HEAD:main`, `x:refs/heads/main`), and in `guard.sh` any branch
    the project lists in `.claude/protected-branches`, one a line;
  - a lease must say which branch it moves. No refspec, `HEAD`, `@`, `--all` and
    `--mirror` are denied: they move whatever is checked out wherever the command ends
    up running. The guard reads nothing from the checkout, so `cd other && git push …`
    is judged by what it says, not by the session's own tree;
  - the value of `-o`, `--push-option`, `--repo`, `--receive-pack` and `--exec` is not
    read as a remote or a refspec.
- **`check_test_count.py` no longer crashes on a file under `tests/` that is not UTF-8.**
  The count at the base ref decoded `git show` strictly, so one binary fixture failed the
  gate with a traceback, and `pr_preflight.sh` with it, in both repos. It now reads the
  file as the worktree count already did.

## 2.7.0 — the gates that failed only in CI run before the push, and an outside review's findings

An outside review of 2.6.0 (2026-12) listed ten findings; all were checked against the
code and held. Separately, the run history showed where merge time went: 27 of dev-kit's
last 56 `gates` runs failed, and 9 of the 10 whose logs survived were `check_rollback` on
a pull-request body with no Rollback section, a check that could fail nowhere but CI.

**Fail before the push, not after it**

- **New `scripts/pr_preflight.sh <pr-body-file> [base-ref]`.** Runs `check_rollback`,
  `check_commits` and `check_test_count` on the drafted body and the base branch: the
  three gates that read something only CI had. `ship-it` runs it before `gh pr create`.
  A base ref that does not resolve is a failure, not a skip.
- **`check_rollback.py` reads the body from `PR_BODY_FILE`** as well as `PR_BODY`. A body
  that was given and is empty now fails (it passed before, in CI too); a run given no
  body at all still passes its migration half and says the Rollback section went unchecked.
- **`verify.sh` takes origin's default branch as `BASE_REF`** when the caller exported
  none and the branch is ahead of it, so `check_commits` and `check_test_count` run
  locally. It also lists `check_rollback`'s body half as not checked, where it printed
  `clean`.

**Guards (review items 2 and 3)**

- **A forced push and a root or home wipe are read word by word** (`hook_force_or_wipe`),
  in `guard.sh` and the scaffolded fallback `guard-local.sh`. The literal patterns caught
  the flag only straight after `push`, and a wipe only as `rm -rf /` or `rm -rf ~`:
  `git push origin main --force`, `git push origin +main`, `rm -fr ~` and `rm -rf $HOME`
  all passed. `--force-with-lease`, `-f` anywhere after `push`, a `-uf` cluster, split and
  long `rm` flags, flags after the target, `$HOME` and `${HOME}` are now denied; `rm -rf`
  of a scratch or home subfolder, a plain push and `--follow-tags` stay allowed.
- **done-check sees a change that leaves no file to date.** It read `git status` line by
  line, so a path with a space, a staged rename and a deletion were skipped when times
  were compared. It now reads `-z`, and the marker lists the removals and renames a
  verify ran with (`tracks=gone`, `gone=<path>`, written by `verify-record.sh` and
  `dev-kit-verify-mark.sh`); one the marker does not list blocks. A marker from an older
  writer lists none and is judged by mtime alone, as before, so a project pinning an
  earlier kit cannot loop.

**Supply chain (items 1, 4, 5, 6)**

- **`claude-code-action` is pinned to a commit SHA** in all three workflow templates
  (`bbf0250`, v1.0.298). Dependabot does not read `templates/`: refresh the pin at a release.
- **`mcp.json.tmpl` pins both MCP servers** (`figma-developer-mcp@0.13.3`,
  `@notionhq/notion-mcp-server@2.7.0`).
- **`axe_audit.mjs` checks the CDN copy's sha384** before injecting it, and fetches it
  itself; a copy that is not the reviewed 4.10.2 build is not run.
- **The scaffold spec no longer pipes a web script into bash** for Foundry: fetch at a
  fixed commit, check the sha256, then run.
- `conformance_test.sh` holds the action pin, the MCP pins and the skill field below.

**The rest (items 7 to 10)**

- **Six skills are user-only for real.** `brandkit`, `governance`, `image-to-code`,
  `migrate-design-system`, `prototype` and `redesign` carried `invocation: user`, a field
  Claude Code does not read, so the model could trigger each and every session carried
  its description. They now carry `disable-model-invocation: true`. Estimated at roughly
  480 of the ~3,423 always-on tokens (1,937 characters of description); not re-measured.
- `START_HERE.md` opens by saying this repo's hooks are on for any session started in it.
- `PROVENANCE.md`: upstream `plugin87/ux-ui-agent-skills` added its MIT licence text
  (`c684f4e`, 2026-09-13).
- The two plan files under `docs/superpowers/plans/` no longer carry a home-folder path.

**Upgrading.** A consumer's `gates` job fails a pull request whose body is empty, where
it passed before. Hooks are stricter on a forced push in any word order.

## 2.6.0 — `decide`: a prototype round in place of a question to the owner

Owner request of 2026-11-29: sessions were stopping on questions a person had to read, and
several piled up at once. When a decision would wait on a human, prototype the candidate
answers on a lower but capable model, review the prototypes, and make the decision.

- **New skill `decide`.** Sorts the decision (hard gate or delegable), spawns one
  `option-prototyper` per candidate in its own worktree, scores each against criteria fixed
  before the prototypes, picks, and records the choice as `[builder's decision <date> — owner
  to overrule]` in the spec and as a row in `docs/decisions/builder-decisions.md`.
- **New agent `option-prototyper`** (`model: sonnet`). Builds one candidate to the smallest
  depth that shows it working or failing; never merges, pushes, deploys, spends or messages.
- **Hard gates stay with the owner:** spend, production, secrets, deletion and anything
  irreversible, weakening auth or permissions, rewriting live data, messages to real
  customers, reversing an owner ruling, breaking a project rule. Those are still prototyped, then asked once with a recommendation.
- **`core` rule gains a Decisions section**, so every scaffolded project's instructions point
  at the skill. Existing projects pick it up through `framework-upgrade`.

Development skills 15 → 16; agents 5 → 6.

## 2.5.3 — a refusal before anything ran keeps the earlier marker

A local review of GHL-MCP#2356 found that a project's refusal under `DEV_KIT_VERIFY_MARK`
(GHL-MCP's `npm run verify:changed -- --plan`, which checks nothing) exited non-zero, and the
wrapper removed the marker an earlier passing `npm run verify` had written, as for any failed
run. Asking for the plan undid a real pass.

- **`dev-kit-verify-mark.sh` exports `DEV_KIT_VERIFY_REFUSED`**, a path, beside
  `DEV_KIT_VERIFY_MARK`. A command that refuses before checking anything creates that file
  and exits non-zero; the wrapper then leaves the marker as it was (as for an interrupt) and
  exits with the command's status. Any other non-zero exit still removes the marker. A
  command that creates the file and exits 0 writes no marker and exits 70. The file is
  removed when the wrapper exits. Break-verify: the refusal branch disabled, 2 red.

`tests/hooks_test.sh` 407 → 412. Projects that vendor the wrapper re-copy it; GHL-MCP's
`verify-changed.mjs` creates the file in its refusals (a separate GHL-MCP PR). Pick up as
for 2.5.0: `claude plugin marketplace update roofadvisor`, `claude plugin update
dev-kit@roofadvisor`, restart.

## 2.5.2 — a declared verify counts only as declared

Two of 2.5.1's open findings recorded a pass for a check that was narrower than, or other
than, the one declared. Owner go-ahead of 2026-11-22 to fix both.

- **A declared command counts only with nothing after it but redirections.** verify-record
  matched the declared words as a prefix, so `npm run verify:changed -- --base-ref HEAD`,
  which diffs the tree against itself and checks nothing, recorded a pass as the fast verify.
  Now any argument after a declared command means it is not a verify, and it does not fall
  through to the built-in list (`npm run verify -- --only lint` no longer counts as the
  built-in `npm run verify`). Redirections (`2>&1`, `> log`, `&>> log`) still count, and so
  does a pipe under `pipefail`, as before. Every declaration is tried, so a fast command that
  extends the full one (`npm run verify -- --fast`) is labelled fast, not full. Break-verify:
  the prefix match put back, 4 red; the fall-through put back, 1 red.
- **The wrapper half is the project's.** `dev-kit-verify-mark.sh` marks whatever it runs; a
  project whose verify takes narrowing options refuses them under `DEV_KIT_VERIFY_MARK`, as
  GHL-MCP's `verify-changed.mjs` now does for `--repo` and a non-default `--base-ref`
  (a separate GHL-MCP PR). Unchanged here.

`tests/hooks_test.sh` 401 → 407. Pick up as for 2.5.0: `claude plugin marketplace update
roofadvisor`, `claude plugin update dev-kit@roofadvisor`, restart.

Still open from the 2.5.1 review: a built-in command still counts with arguments after it
(`pytest tests/one.py`) when the project declares nothing that matches it, any non-empty `CI`
skips the marker, and a file deleted after a verify still does not make the marker stale.

## 2.5.1 — fixes from a local review of 2.5.0

Codex did not review roofadvisor/dev-kit#19 (usage limit), so it was reviewed locally after
it merged. Three findings were real; each fix has a test that goes red when it is undone.

- **verify-record no longer overwrites a wrapped run's marker.** A wrapped verify run through
  the Bash tool writes its own marker, dated from the run's start, and then verify-record
  fired and rewrote it, dated from the end. An edit a background subagent or another session
  made during the run then passed done-check. 2.5.0's reasoning ("no edit of Claude's lands
  inside a foreground Bash call") does not hold once subagents run in the background. Now
  verify-record leaves a marker whose `writer` is the wrapper and whose ctime is within the
  last 60 s (`hook_marker_fresh_from_wrapper`; `DEV_KIT_WRAPPER_FRESH_SECONDS` sets the window
  for tests), and skips its own log line, which the wrapper already wrote. Break-verify: the
  check removed, 3 red.
- **Telemetry goes to the main checkout.** 2.5.0 moved session-context's `.session-log` into
  the session's worktree, where it was deleted with the worktree after merge, and
  `session_report.py`, `/retro` and `/project-audit` read the checkout they run in. The
  session-start row, verify-record's line and the wrapper's line now go to the main checkout
  when the session is in a linked worktree and the main checkout has a `.claude/` folder
  (`hook_log_root`); otherwise to the tree itself. The verify marker stays with the tree
  verified. Break-verify: each writer sent back to the worktree, 1 red apiece.
- **The wrapped command knows it is wrapped.** `dev-kit-verify-mark.sh` exports
  `DEV_KIT_VERIFY_MARK=<label>` to the command when it will write a marker, so a mode that exits
  0 having checked nothing can refuse rather than leave a passing marker. GHL-MCP's
  `npm run verify:changed -- --plan` printed the plan, ran nothing, exited 0 and was marked;
  GHL-MCP's verify-changed.mjs now refuses `--plan` under the wrapper (a separate GHL-MCP PR).
  Break-verify: the export removed, 1 red. Projects that vendor the script should refresh it.

`tests/hooks_test.sh` 391 → 401. Pick up as for 2.5.0: `claude plugin marketplace update
roofadvisor`, `claude plugin update dev-kit@roofadvisor`, restart.

Not changed, from the same review: a declared command still counts with any arguments after
it, a fast command that extends the full one is labelled full, any non-empty `CI` skips the
marker, and a file deleted after a verify still does not make the marker stale.

## 2.5.0 — a verify run anywhere counts, a declared fast verify counts, and no second CLAUDE.md

Three owner rulings of 2026-11-22, from a dev-loop speed and token-spend audit of GHL-MCP
(its `docs/superpowers/plans/2026-11-22-dev-loop-speed-and-token-spend.md`, items 3 and 7;
rulings recorded on GHL-MCP main by roofadvisor/GHL-MCP#2347).

**1. A finished, passing verify run counts wherever it ran.** `done-check.sh` blocks a stop
without `.claude/.last-verify`, and only `verify-record.sh` wrote it: a verify run through
the Bash tool, in the foreground. That tool stops at 10 minutes. GHL-MCP's `npm run verify`
took 1,241 s on 2026-11-22, so no session there could meet the check honestly, and a run in
a terminal tab was never recorded.

- New `scripts/dev-kit-verify-mark.sh [--as full|fast] -- <command>`. It runs the verify,
  exits with its status, and writes the marker itself only on exit 0: in a terminal tab, in
  the Bash tool or as a background task. Self-contained (git, bash, `touch -r`), so a project
  vendors it as one file, or calls it from `node_modules/@roofadvisor/dev-kit/scripts/` when it
  pins the kit. It writes nothing under `CI`.
- Strict where it matters. The marker's mtime is the run's **start**, so a file edited during
  a 20-minute run is newer than the marker and still blocks. A run that finishes non-zero
  **removes** the marker, so an earlier pass no longer speaks for a tree that now fails. An
  interrupt (INT/TERM, exit 130/143) is not a finished run and leaves the marker alone. A
  pass whose marker cannot be written exits 70, loudly.

**2. A declared fast verify counts in place of the full one.** A project can now declare its
verify commands in `.claude/verify.json`:

```json
{"full": "npm run verify", "fast": "npm run verify:changed",
 "fast_note": "CI runs the full verify on every PR"}
```

- `verify-record.sh` records a run of the declared `full` or `fast` command, under the same
  rules as the built-ins (piped without pipefail, after `;` or `||`, backgrounded: not a
  run). Matching is by whole words, so `verify:changedX` is not `verify:changed`. A declared
  command must still name `verify` or `test` to pass the hook's cheap first filter, or be
  wrapped by `dev-kit-verify-mark.sh --as fast`, which needs no hook.
- The marker now says which verify ran: `writer`, `label` (`full`/`fast`), `command`, and
  `started` (wrapper) or `finished` (hook). A pre-2.5.0 marker is empty and still works.
- `done-check.sh`'s block names the commands that count (the declared full and fast ones,
  with `fast_note`), says a terminal run counts when wrapped, and on a stale marker names
  which verify it records: `Source changed after the last verify run (fast: \`npm run
  verify:changed\`, started …)`.
- An unreadable `verify.json` (bad JSON, a non-string value) declares nothing, so fewer runs
  count, the safe direction, and the block says the file could not be read.
- This answers the A28 deviation "no repo declares one machine-readably". The opt-in marker
  `.framework-state.json` stays unparsed; the declaration is a separate file.

**3. `session-context.sh` no longer prints CLAUDE.md.** Its own header called the injection
redundant: Claude Code loads CLAUDE.md itself, from the cwd and every folder above it. So the
copy cost every session a second CLAUDE.md, and in a worktree session it was the main
checkout's copy (the hook process starts where the session launched), which can be days
behind the worktree's. The `cat CLAUDE.md` is gone. The hook now reads the session's own
tree from the payload's `cwd` (`hook_enter_session_dir`), as done-check and verify-record
already do, so the `.claude/rules/` index and the `.claude/.session-log` telemetry belong to
the worktree too. The rules index, the ENFORCEMENT note and the telemetry columns are
unchanged.

**Tests.** `tests/hooks_test.sh` 345 → 391: 20 wrapper cases, 20 declared-verify cases and 6
session-context cases, controls included. Break-verify, each undone in turn on this tree:
the marker dated from the run's end (1 red: the edit-during-run case); a failed run keeping
the marker (3 red); the wrapper absent (16 red); verify-record ignoring the declaration (5
red); done-check's 2.4.2 messages (5 red); `cat CLAUDE.md` restored (2 red); the launch dir
instead of the session dir (2 red).

**Picking it up.** `claude plugin marketplace update roofadvisor`, then
`claude plugin update dev-kit@roofadvisor`, then restart Claude Code; the new copy lands in
`~/.claude/plugins/cache/roofadvisor/dev-kit/2.5.0`. Rulings 2 and 3 then apply with no change
in any repo. Ruling 1 needs each long-verify project to wrap its verify: GHL-MCP vendors
`scripts/dev-kit-verify-mark.sh` and its `verify` script calls it (a separate GHL-MCP PR).
Add `.claude/.last-verify` to the project's `.gitignore` if it is not there.


## 2.4.2 — the axe gate no longer measures a colour that is still fading

`kit/scripts/axe_audit.mjs --dark` set `data-theme="dark"` and ran axe at once. A component
with a colour transition (`transition: background 120ms`) then showed its new text colour on
its old background until the fade ended, and axe reported a contrast failure. Whether it did
depended on how long the axe-core script took to load, so the gate failed at random: about
1 run in 12 on roof-club's operator harness, with no code change, from 2026-11-02 to
2026-11-06 (`a[aria-current] > .trail > .meta`, `a[aria-current="page"] > .n`).
`measure_render.mjs` and `verify_states.mjs` already switched transitions off before the
flip; this gate did not.

- `axe_audit.mjs`, `lint_intent.mjs` and `verify_interactive.mjs` now inject
  `*{transition:none!important;animation:none!important}` before the theme flip, as the other
  colour gates do. `lint_intent` read a computed background the same way.
  `verify_interactive` took its "before" fingerprint mid-fade, so in dark a fade could read as
  the click having changed the control (a false pass).
- New harness `tests/render_gates_test.sh`, added to `scripts/verify.sh` and both workflows.
  The static rule is derived from the scripts: every gate that flips `data-theme` at run time
  and reads a colour must switch transitions off first. Seen red against 2.4.1, naming all
  three scripts. The rendered case (a 30-second background fade) fails on the unguarded
  script and passes on the guarded one. It runs when a browser and axe-core load, and prints
  a NOTE when they do not: this repo's CI installs no browser.
- Proven on roof-club's operator harness: with transitions stretched the old gate failed
  every run; with the guard it passed 15 of 15.

**Consumers:** only a repo that runs the kit's render gates needs the new pin. Today that is
roof-club (`@roofadvisor/dev-kit` as a devDependency, `design/systems/verify.sh`).

## 2.4.1 — format.sh is gone: it never ran

`hooks/format.sh` read the files to format from `CLAUDE_FILE_PATHS`, and Claude Code never
sets that variable: it appears 0 times in the CLI binary on 2.1.247 and 2.1.252, while
`CLAUDE_PROJECT_DIR` appears 24–25 times. So from 2.0.0 to 2.4.0 the PostToolUse formatter
exited on its first line in every repo. Its one harness case passed only because the case
exported the variable itself. Found while opting roof-club and AR-AP in (2026-11-04).

**Deleted rather than fixed.** Fixed to read `tool_input.file_path` from the payload, it would
run `uv run ruff format` and `pnpm exec prettier --write` after every edit. All three repos
using the kit chose not to auto-format. GHL-MCP and roof-club run `biome lint` and set Biome's
`formatter` to `"enabled": false` in `biome.json`. AR-AP's owner ruled that ruff carries
bug-finding rules only, with style left out on purpose (2026-11-03). A global format-on-edit
would override all three, and nothing depended on it, since it had never run.

- Removed `hooks/format.sh`, its `hooks/hooks.json` entry, and this repo's own
  `.claude/settings.json` entry for it.
- Removed it from `INSTRUCTIONS.md`, `skills/project-init/SKILL.md`,
  `skills/project-init/references/scaffold-spec.md` ("five hooks", no longer six) and the
  `scripts/upgrade.py` comment. `docs/BACKLOG.md` and older entries here keep the history.
- `tests/hooks_test.sh`: the two `format.sh` cases are gone (the false green, and a
  non-opted-in silence case). In their place is one guard: every `CLAUDE_*` variable a hook
  reads must be one the CLI sets (`CLAUDE_PROJECT_DIR`, `CLAUDE_PLUGIN_ROOT` — a kept list,
  measured as above). Seen red against `origin/main`'s hooks, naming `CLAUDE_FILE_PATHS`, and
  fail-loud on an empty folder. Hooks harness 346 → 345. `tests/conformance_test.sh` 49 → 47,
  because it checks each hook script and each `hooks.json` command, and there is one fewer of
  each.

**Downstream:** the opt-in markers in GHL-MCP, roof-club and AR-AP list `format.sh` among the
hooks they turn on. That list is informational, since nothing parses the marker, but it should
drop the line.

**Update:** `claude plugin marketplace update roofadvisor`, then
`claude plugin update dev-kit@roofadvisor`.

## 2.4.0 — the guard refuses an npm install through a linked node_modules (C-11)

Worktrees link `node_modules` to another checkout's install so one install serves many
trees. On 2026-10-31 a GHL-MCP worktree ran `npm --prefix apps/operator-ui ci` through such
a link. `npm ci` deletes every entry of `node_modules` before it installs, and through the
link those entries were the main checkout's packages. It emptied that install, and every
worktree linked to it lost its packages until 2026-11-04. Reproduced on npm 11.21.1: the
link's target is left empty, and the worktree gets a real directory in place of the link.

- **`npm ci` and its aliases deny** when the `node_modules` they would install into is a
  link. The message names the link's target and the remedy: remove the link in its own
  command (`rm node_modules` removes only the link), then install.
- **`npm install`, `npm i <pkg>` and their aliases deny too, for a smaller reason.** Measured,
  it left the target alone and replaced the link with a full install of its own. That is a
  second install in a tree that was sharing one, and on 2026-11-04 parallel installs took
  the machine's disk from 17 GB free to under 1 GB.
- **Where an install lands** is worked out as npm does: the session's `cwd`, moved by a `cd`
  earlier in the command or by `--prefix` / `-C`, then up to the nearest directory with a
  `package.json` or `node_modules`. A `cd` or `--prefix` that names a variable or a
  substitution denies, because the guard cannot evaluate it (G-03). Heredoc bodies are data,
  so a commit message that mentions `npm ci` does not deny.
- **Not covered, stated:** pnpm, yarn and bun (not measured), a quoted path containing a
  space (it resolves nowhere and passes), and a `cd` inside a subshell (treated as if it
  persisted). The `rm` of the link must be its own command, because the link is judged as
  it stands before the command runs.

`tests/hooks_test.sh`: 22 new cases (324 → 346) — 14 that must deny (2 of them fail-loud),
8 that must pass. Each branch (the link check, the fail-loud deny, heredoc skipping, the
walk-up) was broken in a copy and seen red on its own cases. C-11 is a new row in
`templates/rules/REGISTRY.md`. The rule binds only in repos that
opted in (`.claude/.framework-state.json`), like every dev-kit hook.

**Update:** `claude plugin marketplace update roofadvisor`, then
`claude plugin update dev-kit@roofadvisor`, then restart Claude Code.

## 2.3.0 — the review template runs on either credential, says "out of tokens", and proves it posted

`templates/github/claude-code-review.yml` takes in what roofadvisor/roof-club#429 learned
over several review rounds. On 2026-10-16 every automatic review in two repos failed at once
as "The review errored": the shared subscription token's session window was spent, and nothing
said so or told anyone to review another way.

- **Either credential.** `ANTHROPIC_API_KEY` first: it is billed per use and has no session
  window. `CLAUDE_CODE_OAUTH_TOKEN` is the fallback. Either one enables the job; with neither
  it still passes with a notice. `claude.yml.tmpl` and `gates.yml` gate the same way and hand
  the action both, and `preflight.yml` accepts either, so a repo holding only the API key is
  neither reported missing nor silently skipped.
- **Out of tokens.** A spent session window or API credit ("You've hit your session limit ·
  resets 10:10pm (UTC)", "Credit balance is too low") now reads as *Out of tokens*. It is
  matched only on an error result, against the wordings the limit messages use, never a bare
  throughput 429. Only the limit phrase and a reset time of a fixed shape are published, never
  the rest of the result text. The job posts one review per head commit saying the review did
  not run and what to do, and the check stays red.
- **No raw result text after the model ran.** A subscription run reports cost 0 whatever it
  did (claude-code-action#1614), so cost alone no longer decides that the text is the API's own
  error. It is printed only when cost is 0 and at most one turn ran. `claude.yml.tmpl`'s
  failure printer had the same leak and has the same fix; it now also reads a JSONL execution
  file, which it errored on before.
- **Green means this run's summary was posted.** Turns prove a session ran, not that it
  posted. The last step asks GitHub for a `COMMENTED` review from `claude[bot]`, posted since
  this run began, whose body carries the prompt's `<!-- claude-code-review -->` marker. An
  inline comment or an unmarked bot reply does not count: `@claude` in tag mode replies in a
  review thread as the same bot. A failed query, a missing start time, a turn count that is not
  a number, an unreadable execution file and a `git diff` error in the validation question all
  fail red. A per-PR concurrency group cancels an older run, so it cannot post inside a newer
  run's window.
- **An approval or change request from the bot is refused.** `Bash(gh pr review:*)` is a
  prefix match, so the prompt's ban is not enough against a prompt injection in the diff. The
  last step dismisses any `APPROVED` or `CHANGES_REQUESTED` review the bot submitted during the
  run and fails red. It does this first, on every path, so an approval cannot outlive a run
  that then errored or ran out of tokens. A reviews query that fails on any page fails red,
  since `--paginate` keeps the pages read before the failure.
- **Posted as a review, never an issue comment or an approval.** A gate that pulls a PR's
  findings reads its reviews and inline comments, and a verdict posted with `gh pr comment`
  is in neither. `--comment`, never `--approve`: an App's approval can count toward a
  required-reviews rule.
- **Against the project's baseline rules.** The prompt names what to read before the diff:
  `CLAUDE.md`, `.claude/rules/org.md`, every `always_apply: true` module, and each module for
  an area the diff touches. It also asks each finding to name the rule it breaks.

`tests/workflow_diagnostics_test.sh` now runs both steps' own shell under the runner's
`bash -e`, against a `gh` stub that applies the step's own `--jq` filters to fixtures
(28 → 97). Each new guard was mutated out of the template, and its case went red. Against
2.2.7's templates, the credential, both-inputs and OAuth-leak cases fail.

**Existing repos are not changed.** Copy the template in by hand where you want it, keeping
that repo's `paths:` and prompt, and set the secret yourself:
`gh secret set ANTHROPIC_API_KEY --repo <owner>/<repo>`.

**Update:** `claude plugin marketplace update roofadvisor`, then
`claude plugin update dev-kit@roofadvisor`, then restart Claude Code.

## 2.2.7 — the Stop hook judges the files in a new folder, not the folder

`git status` collapses a new, untracked folder to one `dir/` line. `done-check` filters
paths file by file, so it could not judge what was inside, and it misfired both ways:

- **A folder holding only config blocked the stop.** Codex had written `.codex/hooks.json`
  into a worktree, and on 2026-10-14 the 2.2.6 hook blocked a session over `.codex/`. On
  its own that file is excluded as config, like `package.json`. 2.2.5 had patched this for
  a folder holding only Finder junk; config was the same gap.
- **A folder of new source passed after a verify.** The check for changes newer than the
  last verify compares file times, and a `dir/` line is not a file, so it was skipped. Run
  verify, then add `src/feature/`, and the hook certified done on code no verify had seen.

The hook now lists every untracked file (`--untracked-files=all`) and filters each one,
so a new folder is judged by what it holds. This replaces 2.2.5's per-folder `find`.

`tests/hooks_test.sh`: 4 new cases, 1 retired (321 → 324). Both fixes were seen failing
against 2.2.6, and both controls pass on both sides. The retired case stubbed out that
per-folder `find`, which no longer exists. On this repo's own worktree, 2.2.6 listed
`.codex/` as a source change and 2.2.7 does not.

**Update:** `claude plugin marketplace update roofadvisor`, then
`claude plugin update dev-kit@roofadvisor`, then restart Claude Code.

## 2.2.6 — Rule 0 stops blocking a source file written after its own test

Under TDD the test comes first. `rule-zero` looks for an existing file whose name contains
the new file's stem, and `contactBulkBusinessHandler.test.ts` contains
`contactBulkBusinessHandler`, so the source was blocked as a "variant" of the test that
specifies it (GHL-MCP, 2026-10-09). A file's own test is now a sanctioned pair, beside the
plan-and-spec pair 2.1.1 already allowed:

- `<x>.test.<ext>`, `<x>.spec.<ext>`, and `<x>.<kind>.test.<ext>` /
  `<x>.<kind>.spec.<ext>` (`sync.integration.test.ts`);
- `test_<x>.<ext>`, `<x>_test.<ext>` and `<x>_spec.<ext>`, which is how pytest, Go and RSpec
  name them. The same search blocked `pricing.py` after `test_pricing.py` and `router.go`
  after `router_test.go`.

The exemption is keyed on the new file's full stem, not on the concept with its iteration
suffix stripped. So `reportV2.ts` beside `report.test.ts` still blocks, and so does
`widget.ts` when `widget-old.ts` sits next to `widget.test.ts`. The stem is matched
literally, so a Next.js `[id].tsx` is paired with `[id].test.tsx` rather than read as a
bracket class. The block message now names both sanctioned pairs.

The exemption runs before anything else reads the matches. A Codex review of the first
draft found that a variant's own test, written first in a new directory, kept the repo-wide
search from running and was then dropped, so `reportV2.ts` passed while `report.ts` lived
elsewhere. Filtering also comes before the five-line cap, which had let exempt tests crowd
a real duplicate out of view. The cap now applies only to the list the block message prints.

`tests/hooks_test.sh` gains 13 cases (308 → 321). The 8 "allows" cases were seen failing
against 2.2.5's hook. The 5 "still blocks" controls pass on both sides, and two of them, the
variant after its own test and the duplicate behind 30 tests, were seen failing against the
first draft. The `[id]` case was also seen failing against a copy of the fix with the stem
unquoted.

**Update:** `claude plugin update dev-kit@roofadvisor`, then restart Claude Code.

## 2.2.5 — the Stop hook stops looping, and judges the tree you are working in

`done-check` (Stop) and `verify-record` (PostToolUse:Bash) misfired in both directions
([#9](https://github.com/roofadvisor/dev-kit/issues/9)).

- **It blocked forever.** A stop that `done-check` blocks is retried with
  `stop_hook_active: true`. The hook never read its input, so it blocked every retry: on
  2026-09-29 in GHL-MCP it bounced a session's status updates for two hours while a
  subagent resolved a merge. It now blocks once and lets the retry through, which is the
  CLI's own advice ("return success while it's true").
- **It blocked mid-merge.** With a merge, rebase, cherry-pick or revert in progress it now
  stands down. Nobody can claim done on a half-merged tree, and verify cannot pass on
  conflict markers.
- **It judged the wrong tree.** A hook process starts where the session launched, which is
  the main checkout when the session works in a worktree. A worktree session was blocked
  by the main checkout's files, and its verify marker landed there too. Both hooks now
  read the `cwd` every payload carries. A repo whose opt-in marker is untracked stays
  opted in inside its worktrees, because the hooks also ask the main checkout.
- **Finder files counted as source.** `.DS_Store`, `Thumbs.db` and `desktop.ini` no longer
  count as a change, including an untracked folder that holds nothing else.
- **A mention of "verify" counted as a passing run.** `verify-record` touched the marker
  for any command containing "verify", so `gh pr checks 1591 | grep verify-src` certified
  done with no verify run. A run now counts only when both hold:
  - the command starts a verify or test entrypoint whose exit status is the command's own:
    not piped without `set -o pipefail`, not followed by `;` or `&`, not after `||`, and
    not inside a heredoc body (the lines after a heredoc are read as commands again);
  - the CLI reported a clean finish. The payload carries no exit code, and `PostToolUse`
    also fires for a non-zero exit the CLI reinterprets as success (a failing
    `npm run verify && git diff --stat` arrives as "Files differ"), for a run the
    two-minute timeout or the user moved to the background, and for an interrupt. None of
    those count.

**Behaviour change:** `npm run verify | tail -20`, `…; echo $?`, a verify that outruns the
Bash timeout, and a command holding a quoted or escaped operator
(`find … -exec … \; && npm run verify`) no longer count. Run the verify on its own and in the foreground (raise
the timeout if it is slow), or under `set -o pipefail`; the block message says so.

Also released here, from #8: `claude.yml.tmpl` and `/project-init` step 10 say that the
setup must install every package the verify command reaches, since nothing goes red in the
`@claude` workflow when one is missing; and no filled template names a `{{TOKEN}}` inside a
comment, where a two-line value breaks the YAML. `workflow_diagnostics` pins both.

`tests/hooks_test.sh` gains 83 cases (225 → 308). 47 were seen failing first, against 2.2.4's
hooks or against one of this release's drafts, which two review rounds caught recording
failed, backgrounded and misread runs; the rest are controls, plus three pins on behaviour
that already worked. The payload facts above are read from Claude Code 2.1.252's own input
and output schemas.

**Update:** `claude plugin update dev-kit@roofadvisor`, then restart Claude Code. The
installed plugin's copy of these hooks is what fires, not this repo's.

## 2.2.4 — the Claude workflow templates stop shipping three silent no-ops

Two repos wired these templates and spent a month on what they hid. Both fixed it locally;
this moves the mechanism into the kit, so the next scaffold starts with the fixes instead
of inheriting the month.

- **`@claude` never read the comment.** `claude.yml` set `prompt:`, and on a comment or
  issue event that switches the action to agent mode, which hands Claude the fixed text,
  never the comment that summoned it, and posts no reply (claude-code-action v1,
  `src/modes/detector.ts`; its public docs do not mention this). The template is tag mode
  now, with standing instructions in `--append-system-prompt`.
- **The review had nowhere to post.** A prompt means agent mode, which installs no comment
  tools unless they are named, and a headless run denies any tool it was not given
  (`src/mcp/install-mcp-server.ts`). The review ran and the PR saw nothing.
- **A green review could mean no review.** The action reports a session that never began as
  success: on 2026-09-19 a review check went green in 1.8 seconds having posted nothing. A
  new step judges every run that ran and fails when no turn was taken — turns, not cost,
  because a billed run can still have failed and a rejected token bills nothing. The App's
  own workflow-validation skip is the one shape that is not a defect, so the step asks that
  question too.
- **A missing credential failed every run.** `secrets` cannot be read from a job-level
  `if:`, so all three templates that call the action now carry the presence check as job
  env and skip with a notice. `preflight.yml` stays where a missing secret is reported
  loudly, once.
- **The verify instruction had nothing to run.** `claude.yml` is now `claude.yml.tmpl`,
  carrying the same `{{SETUP_CMDS}}` and `{{VERIFY}}` that `verify.yml.tmpl` fills.

`tests/workflow_diagnostics_test.sh` extracts the judgement's own shell from the template
and runs it against each session shape — ran, zero-turn, errored, billed-but-empty, JSONL,
no record, no result event, validation skip, unanswered validation — then pins the wiring
those shapes depend on.

**Known and left alone:** `gates.yml`'s schema job gets the credential gate, but its verdict
still travels through `$GITHUB_STEP_SUMMARY`, and no repo runs that job yet, so whether the
action writes there has never been observed; it fails closed either way. The `@claude`
workflow has no green-means-it-happened judgement — only the review does, because the review
is the shape that was measured.

## 2.2.3 — C-01 stops blocking `.environment`, a pipe to `head`, and sed on `.key`

Found by replaying every C-01 deny in GHL-MCP between 2026-09-12 and 2026-09-15 and
printing only counts, never a command: 13 of the 14 fell into two shapes, and the hook
suite was green the whole time.

- **A dotenv name has to end where a file name ends.** The dotenv arm checked the character
  before `.env` and never the one after, so any word starting with "env" counted. GitHub's
  deployments API names a field `environment`, and `gh api …/deployments --jq
  '… \(.environment) …'` denied, as would every jq `.envelope`. Two denies of that shape in
  three days. After the name there must now be the end of the command, a separator, a
  suffix dot (`.env.local`), or `rc`. `.env`, `.env.local`, `.envrc` and `./config/.env`
  still deny.
- **A reading verb has to read the segment that names `.key`.** The key arm counted `head`,
  `tail` or `cat` in *any* segment, so `node -e "…r.key…" | head -5` denied: `head` was
  reading a pipe. That was 11 of the 14. `cat server.key | head` still denies, because
  `cat` and the name share a segment.
- **A sed substitution is not a path.** `s/row\.key/row.id/` is one word holding a slash and
  a `.key`, which is exactly what the path signal looked for. Words that start with `s/` or
  escape the dot are skipped; no file name does either.
- **`.pem` gets the boundary `.env` was missing**, so `config.pemPath` stops denying and
  `cat cert.pem` doesn't.

The suite now re-runs each of these cases with `| head` and `| tail -3` appended and requires
the same verdict. None of 2.2.0's key allow cases had a reading verb in a second segment,
which is how that fix passed its own tests and failed on the first real pipeline.

**Known and left alone:** `f=server.key; cat "$f"` now passes, because the verb and the name
sit in different segments. It denied before only through the same over-broad rule behind the
11, and it joins the gaps the arm already states: `python3 -c "open('site.key').read()"`, and
`cat .e?v` in the arm beside it. These arms warn on plain spellings; they are not a guarantee.
`mnemonic` still denies as a plain word.

## 2.2.2 — Rule 0 stops blocking the first file in a new folder

Found in GHL-MCP by a session archiving dead code, which could not write a per-batch
`README.md`. The same logic refused every new Next.js `route.ts` and `page.tsx`.

- **A plain name is suspicious only beside itself.** Rule 0 searches the target
  directory for an existing file of the same concept, and fell back to searching the
  whole repository whenever that directory held no match — which is always true of a
  new directory. So the first file of its kind in a fresh folder was judged a duplicate
  of every same-named file anywhere. Replaying the hook against GHL-MCP's full file
  list: before this release, 2,675 of its 2,677 distinct filenames would be refused if
  created in a new directory; after it, 39.
- **What the repo-wide search is for still works.** It now runs only for a *variant* — a
  name that carried an iteration suffix or prefix, like `reportV2`, `report-final` or
  `new-report` — which is evidence the author meant another one of those. `reportV2.ts`
  created in an unrelated new folder is still refused while `report.ts` lives elsewhere.

**Known and left alone:** most of the 39 that remain are the rule doing its job
(`dedupeV2.ts`, `mainReportFixed.ts`, `incomingDraft.ts`). About thirty are not: the
suffix pattern reads any trailing number as a version, so a dated audit, a font weight
or a phase number looks like a variant, and `new-worktree.sh` looks exactly like
`new-report.ts`. A trial narrowing got 39 down to only 29, because those names are
lexically identical to real variants. That wants its own design, not a fold-in.

## 2.2.1 — C-01 stops reading a spread as a filename

The third false positive of one shape in as many days, and the one that blocked the
search for the other two.

- **`...env` is a rest-spread, not a dotenv file.** The dotenv arm decided "filename or
  property?" by the character before the dot: an identifier means `process.env`, anything
  else means a path. A spread puts a **dot** there, so `const { KIT, ...env } =
  process.env` denied as a secrets read, and so did a `grep` that went looking for the
  cause. A dot before the name is now never a dotenv reference: `./.env` and `../.env` end
  in a slash, and `..env` is a different file. Every path shape still denies, checked
  across fourteen of them.

Same disease as 2.2.0's `.key` fix, in the arm beside it, and the same lesson: these rules
decide from one character of context, so each new spelling of ordinary code finds the next
gap. The arm labels that release added are what made this one attributable.

## 2.2.0 — the kit is a dependency

Every design gate a project can run needs the plugin's `kit/`, and until now nothing
put it where a machine could find it without a human having installed Claude Code
first: the authoring gate ran by hand, three different resolvers answered "where is the
kit," and a bare CI runner was designed to print `SKIPPED`. The kit is now an installable
package.

Minor, not patch: tokens that never emitted before now do, and `project-init`'s output
changes.

- **`"@roofadvisor/dev-kit": "github:roofadvisor/dev-kit#v2.2.0"`.** `package.json` is
  `@roofadvisor/dev-kit`; `files` ships `kit/`, `scripts/` and `.claude-plugin/` — about
  1 MB, not the 2.3 MB repository — and every gate runs from
  `node_modules/@roofadvisor/dev-kit`. A gate that needs the kit fails naming `npm ci`;
  it never skips. Release tags exist from `v2.0.0` on, so there is something to pin, and
  `ship-it` cuts the next one.
- **The registry gates come the same way.** `templates/github/gates.yml` runs
  `check_*.py` from `node_modules` after `npm ci`, and fails while `.github/scripts/`
  still holds copies — the scanners skip dot-directories, so a forgotten copy would drift
  in silence. Nothing is copied into a project any more.
- **Single-file token mode works, and is proven.** `project-init` used to say "seed
  `design-tokens.json` from `kit/tokens/`"; a literal merge built 70 of 320 variables
  after seven silent key collisions. The seed is generated
  (`kit/scripts/make_single_file_tokens.mjs`), committed at
  `templates/scaffold/design-tokens.json`, and `/gate` proves it builds at parity with
  the directory on every plugin change. A scaffolded project gets its **own** authoring
  gate — validity, contrast, `--strict`, hardcodes — not the plugin's self-check.
- **Five bugs the investigation found, fixed together.** 2.1.0's unmapped-group report
  claimed the colour tiers by bare name, so any file's top-level `semantic` read as
  covered — `spacing.semantic`'s 30 tokens hid behind it and now emit (`--space-stack-md`,
  `--space-page-inline-padding`, …). Both resolvers accepted a ref by dropping its first
  segment, which let `{dataviz.…}` pass for `data-viz.json`; a ref now resolves by its
  real path only, and the typo is fixed. `package.json`'s version had drifted from
  `plugin.json`'s; `tests/release_test.sh` fails when they disagree, and also when the
  plugin's own CI runs fewer harnesses than `verify.sh` — it ran seven of eleven. And a
  colour tier now covers only the leaves the colour emitter wrote: a `dimension` under
  `semantic` in `colors.json` used to vanish under `--strict` without a word. That check
  immediately found a fifth: a colour is one by its `$type`, not by how its value is
  spelled, and a `^(#|rgb|hsl)` test had been dropping `component.button.ghost-bg:
  transparent` since the tier was written. It emits now, light and dark — and so will the
  `oklch(…)` ramps the token skill tells authors to generate.
- **Recorded and tested.** ADR 005 supersedes the scaffold-spec's two rationales —
  against vendoring, against a CI design job — as reasoning that was right for its
  premises. A consumer end-to-end job installs the kit on a bare runner from a git ref
  and runs the scaffolded gate, so the install path itself is under test.
- **C-06 admits `release`.** The commit gate had never run on this repository's own pull
  requests; the first time it did, it rejected `release:` — the type the three release
  commits before this one carry. The type is admitted, here and in every project that runs
  the gate from `node_modules`.
- **Templates hardened.** `gates.yml` reads the PR body through `env:` instead of
  splicing it into the script, installs with `npm ci --ignore-scripts`, and the
  scaffolded gate honours `KIT=` as the spec promised.
- **C-01 stops denying `d.key`.** The key-material guard read a property access as a
  filename, so `d.key },`, a `.rows[].key` jq filter and a `grep` for the word
  `keystore` were all blocked as key material — the last of them while someone was
  looking for the cause. `.key` now needs a second signal, a path or a verb that would
  read the file, the way C-03 needs one for a bare `TRUNCATE`. `id_rsa`, `.pem`,
  `credentials.json` and any `file_path` still deny on sight.
- **A deny says which arm fired.** A secret-class rule withholds the command, which is
  right, but it left every C-01 line reading the same: 147 of the 165 denials logged in
  this repo over six days were C-01, spread across six arms, and nothing distinguished a
  real block from a false positive afterwards. Each deny now carries a fixed label —
  `key-file`, `dotenv`, `literal`, `env-assign`, `key-name`, `crypto-term`, and the three
  KS-02 arms — inside the withheld marker, so the log keeps its three columns, and
  `/retro`'s fire report breaks the counts down by arm. The label never carries command
  text.

Upgrading a project: `framework-upgrade` → *kit as a devDependency (2.2.0)*. Upgrading
the plugin: `claude plugin update dev-kit@roofadvisor`.

## 2.1.1 — Rule 0 allows a plan beside its spec

One fix, found by using the plugin. `rule-zero.sh` blocked the first plan ever
written to the plugin's own convention: `writing-plans` puts a spec at
`docs/superpowers/specs/<x>-design.md` and its plan at
`docs/superpowers/plans/<x>.md`; the hook derives a concept from the plan's stem,
finds the spec repo-wide, and refuses. The merge's own pair predates the hook and
had never exercised it. The hook's message offered "state why a second file is the
right shape" — a step it provided no mechanism for.

- **A plan beside its spec is allowed.** A match whose basename is
  `<concept>-design.md` or `<concept>-spec.md` is the target's spec, not a
  variant, and is dropped. Every other match still blocks, including a `-v2` of
  the plan once the plan exists — three new harness cases, seen red first.
- **The message says what is actually sanctioned** instead of naming a step that
  does nothing.
- `package.json`'s version now matches `plugin.json`'s; it had said 2.0.0 since
  2.0.0. 2.2.0 makes that a test.

Upgrading is `claude plugin update dev-kit@roofadvisor`.

## 2.1.0 — the token builder stops discarding your tokens

Found by wiring a real project's tokens into its app rather than by reading the
code. `build_tokens.mjs` silently ignored any token group it did not recognise:
roof-club's base, product and operator systems each declared `font.line-height`,
the builder reads `font.leading`, and every line-height had been dropped from
every build since the tokens landed. No error, and nothing conspicuously absent
from the CSS to notice. A token you wrote and cannot use is worse than one you
never wrote, because you believe it is live.

Minor rather than patch: the fixes below cause tokens to emit that never emitted
before, so a project's generated CSS gains variables on upgrade.

- **Unmapped groups are now reported by name**, with the sibling groups the
  builder does read — a wrong key is nearly always a near miss, so
  `font.line-height` answers itself with *"this builder reads: font.family,
  font.size, font.weight, font.leading"*. It warns by default, so an upgrade
  cannot break an existing build; `--strict` makes it fatal, which is how a
  project's own token gate should run it.
- **Turned on, it found 62 dead tokens in this plugin's own token files**, so
  their fixes ship with it rather than a warning nobody could act on. DTCG
  gradient stop arrays (7) fell through to the shadow-layer branch and produced
  nothing — stops carry `position` and shadow layers never do, which is now what
  tells them apart. The `border` composite (4) had no shorthand. `states.*` (12),
  `data-viz.sequential` and `.diverging` (10), `typography.letterSpacing` (6) and
  `borders.width` (4) had no group entry at all. **324 light variables now, up
  from 286** — 38 tokens that were being authored and thrown away.
- **Three groups are excluded deliberately**, each recorded with its reason:
  `motion.keyframes` (from/to recipes — encode as `@keyframes`),
  `motion.reducedMotion` (a media-query concern), and `theming` (applied by
  selection, not flattened into `:root`). A check that cries wolf gets ignored,
  and is then worth nothing on the day it is right.
- **The builder had no tests**, despite generating every project's CSS.
  `tests/token_build_test.sh` adds 17, red-then-green, including that a shadow
  array does not regress into a gradient now that both are arrays of objects.
  Verify runs 389 assertions, up from 372.

One note recorded because it cost the first run: a group resolves either bare
(`font.size`, single-file layout) or stem-namespaced (`typography.fontSize`,
directory layout) depending on which candidate path matched. Checking a leaf
against one form only reported 62 false positives against this plugin's own
tokens — the same shape of bug as the one being fixed, two things that were never
speaking the same language.

Upgrading is `claude plugin update dev-kit@roofadvisor`.

## 2.0.1 — the guards stop firing on ordinary work

Seventeen fixes since 2.0.0, every one found by using the plugin rather than
reading it. No interface change: each narrows a check that was denying legitimate
work, or widens one that was missing a real leak.

- **C-01 rebuilt twice.** It first matched dotenv *filenames*, denying
  `process.env` and `os.environ` in every Node and Python command. The
  replacement matched reader *verbs*, and an adversarial review measured it
  against the rule it replaced: 65 commands newly allowed, only 4 of them
  intended. The other 61 were working leaks — `awk`, `python3 -c`,
  `curl -d @file`, `scp`, and `tac`, which is `cat` spelled backwards. It is an
  allowlist now: nine enumerated safe operations, deny by default, every command
  segment judged separately. A verb denylist that loses to reversing a word was
  never the mechanism.
- **Key material anchored.** Dictionary access denied as "key material is
  off-limits" because the extension was matched as a bare substring.
- **Shell control flow made transparent.** A loop that read only `.gitignore`
  denied, because a secrets filename appeared in it as a search pattern rather
  than a target. Keywords are now stripped and the real verb behind them judged,
  so a loop body that genuinely reads the file still denies.
- **Credential literals matched by issuer shape**, replacing a glob that denied
  the `sk-SK` locale and the npm lifecycle variables — the latter in every repo
  the plugin is installed in. Known issuers only; that limit is now stated in the
  code rather than implied.
- **Telemetry.** `verify-record.sh` truncated per line, so a multi-line command
  wrote one log line per input line — 91% of a real log was commit-message
  fragments, and `/retro` and `/project-audit` read that file.
  `session-context.sh` compared a logical `pwd` against a physical git root,
  mis-tagging every session reached through a symlink.
- **Broken references.** 17 skills cited a file at the wrong path; 131 catalog
  entries pointed into a directory this plugin deliberately does not ship, and
  now link to their real specs upstream at a pinned commit.
- **CI that had never run.** `main-verify.yml` watched `branches: [master]` in a
  repo whose default branch is `main`.

Upgrading is `claude plugin update dev-kit@roofadvisor`. Note that the updater
compares version strings, not commits — fixes pushed without a version bump do
not reach an installed copy, which is why this release exists.

## 2.0.0 — dev-kit: design-kit and f4d-kit merged into one plugin

`design-kit@roofadvisor` (the UX/UI design toolkit, 1.0.0) and `f4d-kit@f4d`
(the development framework, 1.23.8) are merged into a single plugin,
`dev-kit@roofadvisor`. One install now carries both halves — interview-driven
project scaffolding, composable rules modules, safety hooks, and audit agents,
alongside DTCG design tokens, component specs, and WCAG verification gates.
Design capability — the rules modules that load into every turn, and the
scaffolded `design-critic` agent — is opt-in per project, selected as one of
six bundles during `/project-init`'s Round 3, so a development-only project
carries none of it (see README).

**Three things that break a consumer:**

- Both old plugins must be uninstalled and `dev-kit` installed fresh — a
  plugin rename has no in-place upgrade path:
  ```bash
  claude plugin uninstall design-kit@roofadvisor
  claude plugin uninstall f4d-kit@f4d
  claude plugin marketplace add roofadvisor/dev-kit
  claude plugin install dev-kit@roofadvisor
  ```
- Every skill namespace changed: `f4d-kit:project-init` and `design-kit:gate`
  are now `dev-kit:project-init` and `dev-kit:gate`. Update any `CLAUDE.md`
  that names them by the old prefix; `/project-audit` reports stale prefixes
  it finds in an audited repo.
- `/scaffold-project` and `/ship` are removed. Their behaviour lives in
  `project-init` and `ship-it`, reached through the design bundles a project
  selects in Round 3 rather than through standalone commands.

**Known issues, disclosed rather than hidden:** this framework's own registry
treats a gate that fires wrongly as worse than no gate, so the two failures
below are named rather than suppressed. Neither is a regression introduced by
this merge — both predate it. Both are fixed here.

- **Fixed: `session-context.sh` wrote corrupt telemetry under any symlinked repo
  path.** It read the working directory with `pwd` (logical, preserving whatever
  spelling the shell was `cd`'d through) and compared it against
  `git rev-parse --show-toplevel` (physical, symlinks resolved). Under a symlink
  those never match, with two consequences: the prefix strip failed silently and
  wrote the entire absolute path into the relative-path field, and the
  root-versus-subdirectory test reported `subdir` while standing at the repo
  root. `/retro` and `/project-audit` both read that log. Now `pwd -P`, making
  both sides physical.

  This surfaced as a `tests/hooks_test.sh` failure that also occurs upstream, and
  was initially misdiagnosed — including in this changelog before release — as a
  macOS test artifact, on the grounds that `mktemp -d` returns a path under
  `/var/folders/...` where `/var` symlinks to `/private/var`. The test was right;
  the hook was wrong. It is fixed **without modifying the test**, which is the
  evidence: `bash tests/hooks_test.sh` goes from `pass=93 fail=1` to
  `pass=94 fail=0` on the hook change alone, and `bash scripts/verify.sh` now
  exits 0 with every gate clean.
- **Fixed: `measure_render.mjs` (the REAL-render WCAG gate) had no exemption
  for disabled controls, so it disagreed with its sibling `verify_states.mjs`
  about the same success criterion on the same element.** WCAG 2.2 SC 1.4.3
  exempts inactive UI components from contrast requirements, and `tabs.html`'s
  "Archived" tab correctly carries the `disabled` attribute
  (`kit/examples/component-states/tabs.html`). `verify_states.mjs` already
  encoded that exemption (`el.disabled || aria-disabled === 'true'` skips the
  element); `measure_render.mjs` walked every visible text node with no such
  check and scored the disabled tab's label as a live failure: **3.09:1**
  against the **4.5:1** AA requirement it does not, in fact, owe.

  This was initially misdiagnosed in this changelog — before release — as "a
  real WCAG AA contrast defect in the plugin's own bundled `tabs` component
  harness." The harness was correct; the gate was wrong. It is fixed by
  porting `verify_states.mjs`'s `isDisabled` check into `measure_render.mjs`,
  and the evidence is the gate rerun with Playwright and Chromium newly
  installed in this repo (`npm i -D playwright && npx playwright install
  chromium`): `node kit/scripts/accuracy_report.mjs` goes from **34/35** to
  **35/35** (100%), and `measure_render.mjs --dark` on every
  `component-states/*.html` harness — `tabs.html` included — passes.

**The design gate now has a real automatic path — say precisely what that
means.** This merge's own problem statement was that the design half "never
reaches the places that enforce anything": the gate (`accuracy_report.mjs`,
what `/gate` runs) previously fired only when a human or agent typed `/gate`
by hand, on no automatic path at all. `skills/project-init/references/scaffold-spec.md`'s
"Verify command by stack" table now appends a design-gate fragment whenever a
project selects a design module (`design-tokens` / `design-a11y` /
`design-components`), written identically into `CLAUDE.md`, the project's
`verify` script, and `.github/workflows/verify.yml`. The fragment resolves
the plugin's install location itself rather than treating
`${CLAUDE_PLUGIN_ROOT}` as an ordinary shell variable — outside a
plugin-declared hook it is not one, confirmed empirically (unset in a plain
Claude Code Bash tool call) — preferring it when a plugin-declared hook has
actually set it, and otherwise reading the install path straight out of
Claude Code's own `~/.claude/plugins/installed_plugins.json` registry, the
same file `claude plugin install` itself writes.

Precisely what "automatic" covers: the gate now runs for real every time a
scaffolded design project's own `verify` command runs from a shell where the
plugin is installed — a human or agent running `npm run verify` / `bash
verify.sh` locally, and automatically via `ship-it` step 1 — with no
Claude-specific environment required. It does **not** run on a bare GitHub
Actions runner: no plugin is installed there, so `templates/github/gates.yml`
still carries no design job (argued in that file) and the verify command's
design-gate segment prints `design gate: SKIPPED — …` and exits 0 rather than
failing on a precondition CI cannot meet — a skipped gate is disclosed as
exactly that, never as a pass. Read `GATE` anywhere in the rules registry
(`templates/rules/REGISTRY.md`) with that boundary in mind: real enforcement
wherever the plugin is present, an honest, non-blocking skip everywhere else.

Plugin identity: `dev-kit@roofadvisor` 2.0.0. Component inventory: 32 skills
(17 inherited from `design-kit`, 15 from `f4d-kit`), 2 commands, 5 agents,
4 hook events, ~3,423 always-on tokens on a clean-room install — see README
for the full breakdown.

## 1.23.8 — A23: this repo's own hooks anchored to ${CLAUDE_PROJECT_DIR}
A reviewer caught what PR #29 missed: repo-relative hook commands
(`hooks/x.sh`, shipped for this repo's own `.claude/settings.json`) only
resolve while the spawning shell's cwd **is** the repo root, and Claude Code
spawns every hook with cwd = wherever the session currently is. Confirmed live
on CLI 2.1.220: a `PreToolUse:Bash` hook wired with a bare relative path fired
once from root, then silently never fired again the moment the agent ran one
ordinary `cd` — the secrets guard, rule-zero, and done-check would all go dark
mid-session, no error, no log line. All six commands now anchor to
**`${CLAUDE_PROJECT_DIR}`** — a real env var Claude Code sets on every hook
process, distinct from `${CLAUDE_PLUGIN_ROOT}` (plugin-hooks-only; PR #29's
finding on that variable is unchanged) — and the anchored form was proven to
keep firing across the identical `cd` where the bare form went dark.

**Honest bound, not silently papered over:** anchoring does not fix a session
*launched* with cwd already inside a subdirectory — six live trials (both
path forms, one- and two-level-deep launches) show `.claude/settings.json` is
never discovered at all in that case, unlike `.claude/settings.local.json`,
which is documented to resolve through the repo root. No command-path fix can
help a file that's never read; tracked as **A23**, open. `tests/hooks_test.sh`
gains three cases reproducing the exact resolution mechanism `.claude/settings.json`
goes through (previous coverage invoked hooks via an absolute test-harness
path, sidestepping this). 43 → 46 hook tests, 147 → 150 total.

**Same-day review fix: the anchoring above shipped unquoted.** A reviewer on
this PR caught it before merge: `${CLAUDE_PROJECT_DIR}` is a real path that
can legitimately contain a space, an unquoted expansion word-splits in that
case, and Claude Code runs every hook command via `bash -c "$command"` — so
all six hooks would silently stop resolving (exit 127) on a project checked
out under a spaced path. Proven **fail-open**, not just asserted: per
`code.claude.com/docs/en/hooks.md`, exit 2 is the only exit code that blocks
`PreToolUse`/`Stop` hooks — a 127 is a non-blocking error and the tool call
proceeds. Demonstrated directly with `guard.sh`: a force-push command that the
quoted form correctly blocks (exit 2, BLOCKED) produces exit 127 and no
BLOCKED message at all through the unquoted form on a spaced path — the guard
never starts, so its own fail-loud (G-03) logic never gets a chance to run.
Fixed: every command now wraps the full expanded path in a literal quoted
pair (`"command": "\"${CLAUDE_PROJECT_DIR}/hooks/guard.sh\""`), verified via
`json.load` + `bash -c` end-to-end, not eyeballed. `tests/hooks_test.sh` gains
a spaced-project-directory fixture (red-then-green, plus a guard.sh
deny-survives-the-space hard-property case) and the existing generic
anchoring assertion now requires the quoted form. 46 → 50 hook tests,
150 → 154 total. Full evidence: `docs/BACKLOG.md` A23.

## 1.23.7 — A25: `verify.sh` now actually runs the checks it claimed to skip
Reviewer finding on an already-merged PR: `scripts/verify.sh` — the kit's one
advertised local verify command — printed "skipped locally (need BASE_REF —
CI runs these)" for `check_commits` (C-06) and `check_test_count` (C-08)
**unconditionally**, even when the caller (CI, or a person who exported
`BASE_REF` locally, exactly as intended) actually had it set. A branch with a
non-conventional commit subject, or one that deletes tests with no stated
reason, could report `VERIFY PASSED` locally while `gates.yml` correctly
failed the identical commit in CI — the two "verify" mechanisms diverged, and
the one this kit tells people to trust locally was the weaker one. If you run
`verify.sh` with `BASE_REF` set (matching CI's `BASE_REF=origin/<base
branch>`), it now runs both checks for real, the same invocation `gates.yml`
uses, and reports their actual pass/fail. No `BASE_REF` still skips, and the
skip is still printed, unchanged. Red-then-green proof, including a second
bug the proof surfaced (a caller's `BASE_REF` was leaking into the test
harnesses' own internal BASE_REF-set/unset assertions, now isolated), is in
`docs/acceptance/2026-08-13-a25-verify-sh-base-ref-gates.md`.

## 1.23.6 — A24: pin PyYAML instead of merely naming it
Reviewer finding on the already-merged PR #26, which added `pip install pyyaml` to `gates.yml` to fix a runner-image divergence against `main-verify.yml`: naming the dependency was right but incomplete. An unpinned `pip install pyyaml` still lets pip resolve whatever release is newest at install time, so a new PyYAML landing on PyPI between a PR's `gates.yml` run and the later `main-verify.yml` run on the merge commit could still change the conformance result on an otherwise-unchanged commit — the exact "green for a reason nothing in this repo controls" shape the original fix set out to remove, one layer down. Both workflows now pin the identical `pip install pyyaml==6.0.3`, plus the matching local-dev preflight message in `tests/conformance_test.sh`. No new lock/constraints file: verified this is the repo's only Python dependency (no `requirements.txt`/`constraints.txt`/`pyproject.toml` anywhere in the tree; every `scripts/*.py` imports only stdlib + `yaml`), so one would be disproportionate debt for a single package — two identical pinned lines, each with its own explanatory comment, instead. `conformance_test.sh` gained a same-pin assertion so a future edit that bumps one workflow's pin without the other fails CI instead of silently reopening this; red-then-green proven on that guard specifically (147 → 148 assertions). Proof for the pin itself is necessarily determinism, not red-then-green (a future PyPI release can't be forced to exist for a test): two independent `pip install pyyaml==6.0.3` runs in clean virtualenvs both resolved to `6.0.3`, and both workflow files grep to the byte-identical pin string.

## 1.23.5 — notion-sync templates: five review findings on the first real-world use

`templates/github/claude-code-review.yml`, `templates/github/notion-sync.yml`,
and `scripts/notion_sync.py` got their first outside review after being
copied byte-identical into three live RoofAdvisor repos — and their first
test file, `tests/notion_sync_test.sh` (14 checks). **The serious one:**
every `pull_request` event built a synthetic issue from the PR itself
(title, timestamp, labels) and sent it unconditionally, even when a real,
correct Notion row already existed for the linked issue — a PR whose title
or labels differ from its issue (the normal case) silently overwrote the
issue's own fields on every open, merge, or close. Fixed by splitting the
write path: an existing row gets only the fields a PR event actually owns
(`build_pr_mirror_props`); a not-yet-synced issue gets seeded from the real
GitHub issue (`fetch_issue`, using the `GITHUB_TOKEN` the workflow already
passed in but the script never read) instead of a fabrication. Also: a PR
closed without merging no longer gets stuck "In Review" forever (three
states, not two — merged / closed-unmerged / still open); `claude-code-review.yml`
now triggers on `ready_for_review`, not just `opened`/`synchronize`, so a
draft PR that goes ready with no further commit actually gets reviewed;
`notion-sync.yml`'s concurrency key is repo-wide instead of per-issue-number,
so a PR and the issue it closes can no longer race on the same row; and
`urlopen()` in `notion_sync.py` carries an explicit timeout so a stalled
Notion (or GitHub) connection fails the job promptly instead of occupying it
for hours. All five red-then-green: the harness was written and run against
the unmodified files first, so every failure below is a captured pre-fix
transcript, not a reconstruction — see `docs/BACKLOG.md` A22 for the exact
values. `scripts/verify.sh`: 147 → 162 assertions, all ten gates clean.

## 1.23.4 — A20: agents are selected, not assumed, and their absence is audited
Three gaps in the same shape, found in one 2026-08-12 audit. **The plan the user approves was lying by omission:** the interview's confirmation table listed the three conditional agents but not `verify-runner`, even though `LIFECYCLE.md`, `CADENCE.md`, and `ship-it/SKILL.md` all treat it as unconditional — the one agent that is *always* there was the one missing from what the user saw. `SKILL.md`'s `AGENTS:` line now reads `verify-runner (always-on)` separately from the conditional agents it derives. **Selection had no rule at all:** modules have an explicit interview-answer mapping; agents had nothing, and step 7 said "only the selected agents" without saying how anything got selected. Now: `schema-reviewer` / `integration-auditor` / `contract-drift-checker` are selected exactly when `database` / `data-integration` / `contracts` (respectively) is in `decided_modules` — not a new rule, just wiring up the pairing `ENFORCEMENT.md`'s honest-audit table already stated. Documented in `module-catalog.md`'s new *Agent Catalog* section and applied at `/project-init` step 3.7. **And nothing audited agent presence** — the A11 shape one layer up: a repo can lose `.claude/agents/*.md` files (deletion, a bad `.gitignore` entry, a sparse checkout) and nothing noticed. `scripts/check_agents.py` (new, registered as **G-07**) derives the expected agent set from which `.claude/rules/*.md` modules a repo actually holds, and flags any expected agent file that is missing or present-but-empty; not a CI gate, for the same reason `check_companions.py` isn't — a repo that never adopted the kit should not fail a check that assumes it did. `/project-audit`'s Enforcement layer runs it next to the A11 guard-local check it mirrors. `tests/agent_presence_test.sh` — 25 cases, later 30 after a review follow-up (adoption detection keyed on `.claude/.framework-state.json` instead of `.claude/rules/` presence, and a directory-masquerading-as-a-file case) — proves it red-then-green for all three conditional agents, the unconditional floor, the empty-file edge case, an unheld-module negative case, and G-03 fail-loud paths; wired into both loops of `scripts/verify.sh`.

## 1.23.3 — A18: every scaffolded repo's enforcement layer was dead — now it fires
`${CLAUDE_PLUGIN_ROOT}` does not resolve inside a project's own `.claude/settings.json` — a hook command built from it there is silently skipped, not run with an empty value (measured on CLI 2.1.220). `/project-init` wrote exactly that form, so **every repo this kit has ever scaffolded has had non-functional hooks**: no secrets guard, no rule-zero, no done-check, no session telemetry, since the day each was scaffolded. It looked protected — the `settings.json` entries were there — and was not.

Fix: `guard.sh`, `rule-zero.sh`, `done-check.sh`, `format.sh`, `verify-record.sh`, and `session-context.sh` are now declared once, globally, in the plugin's own `hooks/hooks.json` — the only place the variable resolves. Global means each one now matches on every repo the user has Claude Code open in, not only ones this kit scaffolded, so each hook's first move (`hook_opted_in`, `hooks/_parse.sh`) is a `.claude/.framework-state.json` presence check and an immediate `exit 0` otherwise — one `git rev-parse`, one `[ -f ]`, no stdin read, no dependency on jq/python3. Presence, not content, is the whole signal: a corrupted-but-present state file still counts as opted in (tested), so corrupting the marker can never silently disable enforcement the way removing the plugin already can. `/project-init` now writes only `guard-local.sh` into a target's `settings.json`; the exact broken form it used to emit is documented and replaced in `scaffold-spec.md`. **No migration needed for repos scaffolded before this fix** — every one already has `.claude/.framework-state.json` (written at step 7 or 11), so the moment a repo's plugin install updates past this version, its hooks start firing for real, with zero changes required in the target repo.

`hooks/hooks.json` and the opt-in gate are proven three ways: 16 new `tests/hooks_test.sh` cases (56 total) with a real red-then-green pair (the gate physically removed, then restored) showing the whole A18 section fail then pass; 13 new `tests/conformance_test.sh` cases (42 total) asserting the manifest parses, every command resolves to a real executable script, it stays in sync with this repo's own `settings.json`, and every declared hook actually calls the gate; and a live acceptance run against a real installed plugin and a real scaffolded-shape repo, `.enforcement-log` line included — `docs/acceptance/2026-08-12-a18-plugin-declared-hooks.md`. f4d-kit's own repo now carries `.claude/.framework-state.json` too, so its hooks stay armed under the new mechanism — deliberately double-wired alongside its existing repo-relative `settings.json` entries (A6: any exit-2 blocks regardless of order), at the cost of that one repo logging a real deny twice instead of once.

## 1.23.2 — A19: the scaffolder now names a real source for every workflow it writes
`/project-init` step 10 folded `verify.yml` into the `templates/github/` list built for `claude.yml`/`claude-code-review.yml`/`notion-sync.yml` — but `templates/github/` has no `verify.yml`; the repo has `templates/scaffold/verify.yml.tmpl` instead, which step 10 now cites and renders the same way `CLAUDE.md.tmpl` is (`{{DB_NAME}}`/`{{SETUP_CMDS}}`/`{{VERIFY}}` filled), unconditionally. The backlog's original write-up also claimed `gates.yml`/`preflight.yml` were unnamed by the scaffolder; that overstated it — step 11 already named both as destinations, they just had no source citation, unlike every sibling line in that step. Both now cite `${CLAUDE_PLUGIN_ROOT}/templates/github/<file>` explicitly, matching step 10's style, and step 10's own `claude.yml`/`claude-code-review.yml`/`notion-sync.yml` trio each now cite their own source individually instead of sharing one trailing clause — the shared-clause shape is exactly what let `verify.yml` get mis-scoped in the first place. `tests/conformance_test.sh` gained a 6-check section proving `SKILL.md` cites a real, existing, correct source for every `.github/workflows/` output, not just that the source file exists somewhere under `templates/` (which the pre-existing "spec-mandated artifacts" check already proved, and is exactly why it never caught this). Red-then-green: reverting only the `SKILL.md` fix reproduces 6/6 new checks failing (`pass=32 fail=6`); the fix turns all 6 green (`pass=38 fail=0`, full suite 153/153).

## 1.23.1 — A17: guess-list gate learns to see object-member lists
`check_guess_lists.py` matched only flat string-literal collections; GHL-MCP's real `CUSTOM_OBJECTS` — six files each redeclaring an array of *objects* sharing the same `objectKey` values — passed clean, the highest-value S-05 instance the re-audit found. New second detection path, name-agnostic like the first: a per-entry object property qualifies as an identifying key purely on shape (present on every entry, string-valued, distinct within its own array — nothing hardcodes "objectKey" or any other name literally), and its sorted values fingerprint exactly like a flat list, reusing the same 2+-files duplicate threshold (now a shared `MIN_MEMBERS` constant instead of the same magic number twice) and the same CLI-argument exclusion. Red-green measured against a fixture mirroring the real shape (`label`/`objectKey` and `label`/`objectId`/`objectKey` variants, values taken from the real repo): pre-fix reported "No duplicate constant lists found," post-fix blocks and names the `objectKey` fingerprint — and correctly does **not** unify the two files' `label` values, which drift in the real repo ("Building" vs "Buildings - Roof Records"), proving exact-match fingerprinting rather than fuzzy overlap. Fail-loud cases proven: an object-array with no discernible stable key (every column repeats) reports clean rather than crashing or false-flagging; a file that cannot be read (dangling symlink) is skipped without masking a real duplicate found elsewhere in the same walk, matching the pre-existing per-file read-exception path. Regression check: `verify.sh` run immediately before and after the code change (before any new test cases were added) produced byte-identical output at 159/159 assertions. Six new cases then added to `tests/gate_trio_test.sh` for the new path (43 → 49, full suite 159 → 165), all green; `check_guess_lists.py` still reports clean against this repo's own source post-change — no new false positives from the extension.

## 1.22.4 — A21: seven scanners agree on what a directory is
Six of the seven gate scripts each hand-rolled their own `SKIP` tuple instead of importing `_common.SKIP_DIRS` — the exact duplication `_common.py` was created to prevent, per its own docstring. They disagreed with each other: only `check_statelessness.py` and `check_guess_lists.py` skipped dot-prefixed directories; `check_test_count.py` skipped none by pattern (only `.git`/`.venv`/`.next` by exact name); `check_fixtures.py` matched skip names as a dirpath substring and never pruned its walk at all, so it silently walked every `node_modules` and `.git` tree in full. Measured: a fixture of 3 real test cases plus 80 phantom files in a `.cache/` directory took `check_test_count`'s count from 3 to 83; after this fix, 3 to 3. All seven scanners now consolidate on `_common.SKIP_DIRS` (a `frozenset`, extended additively per scanner where genuinely needed — e.g. `check_raw_sql.py` still excludes `migrations`/`db`/`sql`, documented inline rather than copied) and skip dot-directories uniformly. New `tests/scanner_agreement_test.sh` plants one trigger per scanner inside a single shared dot-directory and asserts all seven stay silent — wired into `verify.sh` (147 → 155 assertions). No user-facing or scaffolded-repo behavior changes; this is the kit's own tooling correctness.

## 1.22.2 — round-7 review fixes; S-04 honestly re-opened
Seven findings, all real. The one that matters most is a reversal: **S-04 goes back to tracked debt** — shipping an `assertNever` helper nobody is required to import enforces nothing, and marking it done was scoreboard inflation; its promote-when is now eslint `switch-exhaustiveness-check` / mypy strict-enum integration in the scaffold verify (44 enforced, 8 debts — the honest numbers). Recall fixes, re-measured on GHL-MCP: block-bodied promise catches (`.catch(() => { return []; })`) now caught (62→64) and log-hygiene scans complete multiline calls (1→5 — a formatter putting `req.body` on the next line no longer hides it). Correctness fixes: C-08 counts `async def test_` and compares from the **merge base** (tests added to main after branching are not the PR's deletions); G-05 enumerates baseline fixture paths so an outright-deleted fixture file is the strongest case removal, not an invisible one; the conformance MANDATED list includes the three newest gate scripts.


## 1.22.1 — A16: catch-empty gate tuned by measurement
The GHL-MCP re-audit measured the S-03 gate against reality: 147 raw findings, 93 of them the `request.json().catch(() => null)` body-parse idiom the original agent sweep excluded by judgment, and the flagship live sites (multi-statement catches — `reportSwallowed(...); return []`) missed by the return-first pattern. Both fixed: the body-parse idiom is excluded by design (a gate flagging 93 legitimate guards is a gate that gets disabled — A8), and the brace pattern now requires return-empty to *end* the block rather than start it. Re-measured post-fix: **62 findings, zero idiom noise, the F4 family caught mechanically**. Constructor-wrapped empties remain judgment and are documented as such. A17 filed: the guess-list gate is blind to object-member lists (the six-file `CUSTOM_OBJECTS` case).


## 1.22.0 — the last registry debt promoted; round-6 review fixes
**Every remaining global PROSE row is now enforced** (45 mechanically enforced, 7 project-conditional debts left): S-03 `check_catch_empty` (the catch-returns-empty trap the live audit found shipping raw IDs as report data), O-05 `check_log_hygiene` (payload/credential-shaped identifiers in log calls), C-08 `check_test_count` (repo-wide test-count decrease vs BASE_REF needs a stated `test-removal-ok` reason), G-05 fixture case-diff **implemented inside `check_fixtures`, whose docstring had claimed it for months** — the registry-honesty defect in the checker itself, now true — and S-04 `assertNever`/`assert_never` exhaustiveness helpers in both guard-test templates. All wired into `gates.yml`, all with red-then-green proofs and reasoned annotation escapes.

Round-6 fixes, all five findings real: the A6 artifact now rests on **direct observation** — marker-emitting hooks proved both hooks execute in both orders (no short-circuit; side-effectful hooks fire even on blocked calls — stated as a design consequence); both guards (plugin and fallback) treat key-present-but-nothing-extracted as a parse failure that blocks (`{"tool_input":{}}` and truncated payloads no longer slip through) and both now catch terminal `git push -f`; the conformance suite fail-louds once on missing PyYAML instead of ten confusing times, and its missing-piece check gained a curated list of every spec-mandated artifact (33 checked) instead of trusting a path regex that found four.


## 1.21.0 — O4 tier 1: mechanical conformance
`tests/conformance_test.sh` — 29 checks proving the pieces a scaffold is assembled from actually compose: every GitHub workflow template parses, the compose/verify templates **render** to valid YAML with tokens filled (the suite's first run caught exactly the right thing — raw `{{TOKEN}}` files aren't YAML, rendered ones must be), every hook and the fallback guard are executable, every registry section resolves as a module manifest against the always-on core, and every `templates/` path the init spec references exists (the missing-piece class the GHL-MCP audit hit). Tier 2 — behavioral, agent-run — is specified in `docs/acceptance/O4-protocol.md` and owns the debts bounded out of the A4/A5 acceptance: full-spec plan/execute parity, verify-green on the empty scaffold per module combo, and failing-verify-keeps-state. Cadence: one rich combo per minor release, all five before v2.0.


## 1.20.0 — A11: the guard floor that survives plugin absence
Every hook path is `${CLAUDE_PLUGIN_ROOT}/...` — uninstall the plugin and every guard silently vanishes while the repo looks fine (absence reads as permission; the jq bug one level up). Now `/project-init` writes `.claude/hooks/guard-local.sh` into the repo itself: self-contained (own minimal parser, no shared libs, deliberately no telemetry — zero dependencies that could fail with the plugin), blocking secret material (C-01), force-push (C-02), and unparseable input (G-03, fail-loud). Double-wired alongside the plugin guard — safe because A6 proved any exit-2 blocks in any order. `/project-audit` now asserts the fallback is present/executable/wired and that the installed plugin version matches the recorded framework state. Four red-green harness cases.


## 1.19.0 — A6: hook precedence, proven then documented
Three-run empirical protocol on CLI 2.1.220 — a validity control (allower only → write succeeds), then a blocker paired with an allower in both orders: **blocked both times**. Contract now in ENFORCEMENT.md: all matching hooks run; any exit-2 blocks; a passing hook cannot override; order affects only which message shows first. Plugin and project hook arrays merge per the settings docs — a project hook never disables a plugin hook. Design consequence stated: hooks must be independent, never order-reliant. Runnable protocol committed as the acceptance artifact.


## 1.18.1 — telemetry is fail-closed for secret-class denies
Round-4 review, both findings real. A C-01 deny can carry the secret anywhere in the command — a redirect payload (`printf sk-live-… > .env`), a quoted value, a key inside an RPC URL — shapes no assignment regex can enumerate. Secret-class rules (C-01, KS-01, KS-02) now **withhold the detail entirely**; the rule id and timestamp are the telemetry. Other rules keep assignment-redaction as defense in depth. Tested both ways (raw secrets proven absent from disk). And the harness now snapshots the kit's own enforcement log before running and asserts it is byte-identical after — a developer's legitimate local denies no longer fail the suite.


## 1.18.0 — round-3 review fixes + the UNREGISTERED denies get their rows
Twelve review findings on #8–#14, all verified, plus the registry decision: **C-09** (no destructive filesystem commands) and a new **Keysafety section** with **KS-01** (no broadcasting) / **KS-02** (no mainnet RPC) — the guard's three formerly-UNREGISTERED denies now carry real IDs (registry: 75 rules, 40 enforced). `UNREGISTERED` remains only as the fire-report's drift detector, now with zero standing members.

The serious ones: **the enforcement log no longer leaks what the guard blocks** — `log_deny` redacts `KEY/TOKEN/SECRET/PASSWORD`-style assignments before persisting (tested: the credential never reaches disk); **the hooks harness no longer pollutes the kit's real fire counts** (all deny cases run inside the disposable fixture, asserted); **`check_raw_sql` scans whole content** so multiline template literals can't walk past a per-line scan (tested red); **`check_pure_imports` covers Python filesystem IO** (`pathlib`/`os`/`shutil`/`tempfile`/`io`/`glob` imports and bare `open()` calls, `reopen(` proven not to false-positive); **`preexisting` gains a `null` sentinel** so "not yet captured" and "captured, empty" can never conflate in the saved-plan flow; **`upgrade.py` reconciliation now uses the renderer's complete validation** (single source — a manifest the audit rejects can no longer pass an upgrade) and reports NEW rules **against the recorded baseline** instead of naming every deliberately-unheld rule forever (`--apply` records registry IDs into the framework state).

Honesty tightenings from the same round: the import-time-registry annotation must now also cite **eager, unconditional startup imports** (a lazily-imported registration module recreates the drift); `session_report`'s promotion advice is evidence-gated on older CLIs (the hook injects an index, not contents); the audit describes a missing SessionStart as losing session-START records specifically (fire counts accrue independently); the A4/A5 acceptance claims are bounded to their exercised subset with full-spec parity and delete-discipline folded into O4; and the backlog's duplicated A6 entry is gone.


## 1.17.2 — A15 decided: session-context re-scoped, kept
The empirical test the twice-corrected doctrine demanded: a sentinel rule in a scratch repo's `.claude/rules/`, no hook, no `settings.json` — headless Claude Code **2.1.220** replied with the sentinel phrase exactly. Rules auto-load on the deployed CLI; the hook's loading rationale is dead. Decision: **re-scope, keep** — the hook's primary job is session telemetry (`.claude/.session-log`, the evidence layer for `session_report.py`, `/retro`, `/promote-rule`; retiring the hook would retire the evidence), and the rules-index injection stays as redundant defense-in-depth for older CLIs and `--setting-sources` exclusions, never to be cited as the reason rules load. All doctrine sites carry the evidence.


## 1.17.1 — A13: the import-time-registry exception, as doctrine
The live test's ST-01 false positive becomes a sanctioned, bounded exception: `statelessness.md` § *Import-time registries* documents why a module-level registry populated only at module top level is static-after-load (no cross-instance drift possible), the exact annotation (`stateless-ok import-time registration — <cite the call-site check>`), and the sharp boundary — any request-time registration makes it real ST-01, and since the scanner cannot see call-site timing across files, the annotation is a claim a reviewer verifies. The ST-01 finding message now points at the section. 4-case red-then-green harness added (`tests/statelessness_test.sh`).


## 1.17.0 — A10: enforcement telemetry
Hooks knew exactly what they blocked; nothing recorded it. Now every deny appends `timestamp<TAB>rule_id<TAB>detail` to `.claude/.enforcement-log` (shared `log_deny` in `_parse.sh`), each deny carries its registry ID in both the log and the block message, and `session_report.py` prints rules-by-fire-count on every path with an explicit flag for `UNREGISTERED` fires — three guard denies (broadcast, mainnet RPC, `rm -rf`) enforce rules the registry holds no row for, which is now visible instead of implicit. `/retro` reads the counts: fires-daily is a design problem the guard papers over; never-fires is a prune candidate. The hard property is tested (28-case harness): **telemetry can never weaken a deny** — with `.claude` unwritable the block still exits 2, and allowed commands write nothing.


## 1.16.1 — A4/A5 acceptance proven
The kill/re-run protocol ran against v1.16.0 in a scratch repo: killed after Round 2 → resumed at Round 3 with nothing re-asked; killed mid-scaffold after 6 files → resumed skipping exactly those (byte-identical, SHA-verified), completed 19 files with no duplication; commit-step re-entry skipped via `phases`; state deleted only after the Step-4 subset passed; `--plan` wrote zero files and its predeclared file-list matched `git ls-files` exactly (P-04). Also the A2 manifest's first scaffold exercise (22 rules validated). Verbatim evidence: `docs/acceptance/2026-08-11-a4-a5-acceptance.md`, honest bounds included (single-agent run; fresh-session gold proof still recommended; rich-scaffold verify is O4).


## 1.16.0 — the C-06 · D-06 · S-07 gate trio
Three PROSE rows promoted to enforced gates, per their own promote-when triggers:

- **C-06** `check_commits.py` — conventional-commit format on the PR range (`BASE_REF..HEAD`), 100-char subject ceiling, `Merge`/`Revert "` auto-subjects skipped. An empty or unresolvable range **blocks** (G-03): a gate that cannot see the commits it judges must not pass.
- **D-06** `check_raw_sql.py` — SQL string literals in handler-layer directories (`routes/ handlers/ controllers/ api/ endpoints/`) block; migrations and the data layer are excluded. Escape: `raw-sql-ok: <reason>` — an annotation **without** a reason is itself a violation.
- **S-07** `check_pure_imports.py` — network/DB/fs imports and bare `fetch()` calls in any `pure/` directory block (the global fetch needs no import to be IO). Escape: `pure-io-ok: <reason>`, same no-bare-annotations rule.

Both path-scoped gates state not-applicable out loud when the repo has no matching directories (A8: silence reads as "checked"). All three wired into the consolidated `gates.yml` job with their rule IDs. Proofs: `tests/gate_trio_test.sh`, 19 cases — every gate seen red on a planted violation, every fail-loud path seen to block, both annotations proven to require reasons. Registry: 37 mechanically enforced, 12 tracked debt.

## 1.15.0 — A2: the registry as a rendered view (A9 closed with it)
The framework's registry was S-05 committed by the framework that defines S-05: `/project-init` copied `REGISTRY.md` into every project and pruned it, so the framework registry and N project copies could disagree with no detection.

Now a project holds only `.claude/rules/manifest.json` (`{"rules": [...], "overrides": {...}}`). Rule text and status live in one place — the plugin registry — and `scripts/render_registry.py` renders a project's view on demand; `--validate` fails on any broken reference. Fail-loud throughout (G-03): unknown ID, override on an unheld rule, empty rules list, unknown manifest key, missing or unparseable inputs, and duplicate IDs on either side all block — an empty rendering that "worked" would be S-01 committed by the tool built to prevent it. `upgrade.py` reconciles manifests: new plugin rules surface as adoption candidates, a committed project `REGISTRY.md` flags as `STALE-REGISTRY`, and broken references exit 1. `REGISTRY.md` itself now states ID permanence (A9): supersede with a new ID, never renumber.

Proofs: `tests/render_registry_test.sh`, 11 cases, every fail-loud path seen red first; plus a live `upgrade.py` red/green exit-code check. `/project-init` writes manifests instead of copies; `/project-audit` validates them and treats a committed registry copy as a finding.

## 1.14.2 — round-2 review fixes, and the load-path doctrine corrected a second time
Nine review findings on #5/#6/#7, all verified. The big one: **1.14.1's correction was itself incomplete** — per the Claude Code memory docs, unscoped `.claude/rules/*.md` **auto-load at launch** (recursively, same priority as `.claude/CLAUDE.md`), so the claim that "only CLAUDE.md auto-loads" was false too. All doctrine sites now state the docs-verified truth; `session-context.sh` is re-labelled defense-in-depth pending **A15** (retire or re-justify, with an empirical `/context` test — its session-log telemetry job must survive either way). `session_report.py`'s decide-now branch no longer treats subdirectory starts as a broken load path (every logged session ran the hook that wrote the log).

Also fixed: legacy v1.13.0 state files without `preexisting`/`phases` are rejected like corrupt state instead of silently defaulting (a defaulted-empty inventory authorizes overwriting pre-existing RETROFIT files); the `preexisting` snapshot moves from plan confirmation to **first entry into Step 3** (files created between a saved plan and execution now land in the inventory) and is never recaptured on resume; the dry-run plan must list **host-level toolchain mutations** (`corepack enable`, `foundryup`, `uv init`); absent-mode gains an explicit discover-and-evaluate step for the repo's real instruction files; the statelessness gate runs from the **plugin's** copy on unscaffolded repos; and a missing org profile is recommended, never executed, mid-audit.

## 1.14.1 — the load-path doctrine was wrong, and it taught a live audit a false finding
The kit asserted in seven places that a session started in a subdirectory "never loads the repo-root instruction files." Live evidence disproved it: `CLAUDE.md` auto-loads with an **upward walk** from the session's cwd — a root file reaches `dist/reporting` fine (verified directly, and the audited repo's own phase-0 plan had verified the same independently, labelled "diagnosed wrong once already"). The GHL-MCP audit repeated the kit's claim verbatim as finding M2 and had to retract it under PR review.

What was, and remains, true: `AGENTS.md`-style guides and the `.claude/rules/*.md` modules never auto-load — without `session-context.sh` every session runs on `CLAUDE.md` alone. All seven sites now state that; `session_report.py`'s subdirectory FINDING is downgraded to a relative-path NOTE (doubly wrong before: sessions in its log had, by construction, run the hook that wrote the log). The hook itself is unchanged and still ships.

Also from the same review round: **no in-progress markers may survive into a committed audit report** — the live audit shipped a "recorded once the run completes" placeholder alongside the completed result.

## 1.14.0 — what the first live test taught the audit
`/project-audit` ran for the first time against a real, unscaffolded repo (GHL-MCP, on a scratch clone → their PR #1042) and two structural gaps surfaced.

**FRAMEWORK-absent mode.** The skill assumed a scaffolded repo; on an inherited or unscaffolded one the auditor had to improvise which checks translate. Now specified: which checks run as-is (enforcement layer judged against the repo's own instruction files, verify integrity, rules-vs-reality, spot checks), which are skipped **by construction** and must be declared in *Not checked* (version/drift, kit-registry honesty, kit gate scripts), and org checks recommend `/org-profile` when no profile exists.

**Adoption recommendation** is now a required report section when FRAMEWORK is absent or partial: the specific slice to adopt first, what NOT to adopt because a mature local equivalent exists, and the next step (`--plan`). Advice with dangers attached — merging the report adopts nothing.

**Backlog:** A13 opened for the ST-01 import-time-registry false positive found live; the test record and its foldbacks are in the backlog.

## 1.13.1 — review fixes from the first live test's PRs
Six review findings on #2/#3/#4, all confirmed against the shipped text:

- **Resume could not tell "pre-existing" from "interrupted mid-write"** — in RETROFIT both are absent from `written_files`, and the rules said both "rewrite it" and "never touch it". The state file now captures a `preexisting` inventory at plan confirmation; unrecorded planned targets redo their retrofit-safe (idempotent) operation when pre-existing, rewrite outright when not.
- **The scaffold commit was not resumable** — interrupt after the commit, resume, and `git commit` fails on `nothing to commit`, blocking verification and cleanup. Non-file steps now record into a `phases` map; the commit must be recorded, idempotent side effects may re-run.
- **Plan mode wrote the state file it claimed not to write** — a `--plan` on a RETROFIT repo left an untracked file in the target, contradicting "writes nothing". Plan mode now keeps state in memory and *offers* persistence at the end; only an explicit yes writes.
- **The plan omitted non-file side effects** — the commit, the upgrade baseline, the **remote** `SINGLE_INSTANCE` variable, and Step 4's stack/migrations/seed never appeared in the "complete" plan. They are now required plan output; P-04 parity covers effects, not just files.
- **"Read-only" contradicted the mandated report write** — the audit header now states its single exemption explicitly.
- **`file:line` was required where no line can exist** — absence and external-state findings may now cite a listing, command output, or external-system state; never omit a finding for lack of a line, never invent one.

## 1.13.0 — audit writes its report as a document
`/project-audit` now writes `docs/f4d-audit-<date>.md` into the audited repo (dedicated branch, never pushed unasked) — header, three-sentence summary, findings with file:line evidence, proposed changes ranked by what bites soonest with an explicit **danger** column (what adopting each change could break in this repo — a hook blocking a current workflow, a gate going red on existing code), a prioritized todo list handable to a fresh session, and a **Not checked** section, because silence reads as "checked and fine". The document is the only file the audit writes; the terminal summary stays. Requested for the first live retrofit test: audit a scratch clone, review the document, decide separately.

## 1.12.0 — A5: scaffolder dry run
`/project-init --plan` runs the identical interview and decision path, prints the complete plan — file tree, modules with the answer that decided each, gates/hooks/agents, local-stack choice, verify command — and stops without writing. P-04 applied to the scaffolder itself: the registry demanded preview/execute parity of every project while the scaffolder had no preview at all. Plan mode persists interview state, so a later real run resumes from the confirmed plan without re-asking (composes with 1.11.0). RETROFIT repos get `--plan` first by default.

## 1.11.0 — A4: resumable interview
`/project-init` was the longest single operation in the system — four interview rounds and ~30 file writes — with no persistence: an interruption lost everything and left a half-written directory.

Now: answers persist to `.claude/.init-state.json` after every completed round, the confirmed plan is recorded at Step 2 approval, and every scaffold write appends to `written_files`. A new Step 0 detects existing state and offers resume-or-discard — with a fail-loud path for a corrupt state file (never guess at partial state). The scaffold is idempotent on resume: skip exactly what `written_files` records; on-disk-but-unrecorded means interrupted mid-write, so rewrite. In RETROFIT, the resume list governs only files the run wrote — the never-overwrite rules still own everything pre-existing. Success (Step 4 verification passing) is the only thing that deletes the state; interrupted and failed runs both keep it. The state file is gitignored via `gitignore.tmpl`; its shape lives in one place, `scaffold-spec.md` § *Init state file*.

**Acceptance test still owed:** the kill-after-Round-2 / kill-mid-scaffold live re-run proof needs an interactive `/project-init` in a scratch repo. Until that runs, this is implemented-to-spec, not proven — same standard as any other guard.

## 1.10.2
- B-03 closed: the kit is published as `f4d/f4d-dev-env-configurator` (private). START_HERE, README install section, and the backlog now reference the real remote instead of instructing a push to a repo name that never existed. The plugin/product name remains `f4d-kit`; only repo-slug references changed.

## 1.10.1
- Added `docs/BACKLOG.md` — every open finding, blocked item, registry debt entry, opportunity, and working agreement in resumable form. Each item carries why it matters, what to build, done-when criteria, and files touched, so work can be picked up cold without re-deriving the reasoning.

## 1.10.0 — architecture pass
Full architecture review in `docs/ARCHITECTURE_REVIEW.md`. Verdict: the enforcement architecture is sound; the lifecycle architecture was built for day one and under-built for day two hundred. Twelve findings, top three fixed here.

**Framework violated its own G-02.** Five of seven hooks had no test, including `session-context.sh` — the load-path fix, the most load-bearing hook in the system. Now 24 test cases covering all seven. Writing those tests found a real bug: `done-check.sh` used `git diff HEAD`, which returns nothing in a repo with no commits and **misses untracked files entirely** — a brand new source file did not count as a change. Now uses `git status --porcelain`.

**A1 — upgrade path (critical).** `scripts/upgrade.py` + `/framework-upgrade`. Diffs a project's `.claude/` against the plugin and classifies each file as UNCHANGED / FRAMEWORK / LOCAL / CONFLICT / NEW / ORPHAN against a recorded baseline. Applies FRAMEWORK only; local customizations survive; conflicts go to a human. All four classifications proved with a live test. Without this, N repos scaffolded over N months sit at N versions and *"we are always working on the same system"* quietly becomes false.

**A3 — the framework had no ADRs of its own.** Three recorded: plugin distribution, GitHub over Linear, and document-everything-track-enforcement. Each with the alternatives that lost and why.

**A12 — secret preflight.** `preflight.yml` asserts that `CLAUDE_CODE_OAUTH_TOKEN`, `NOTION_TOKEN`, and `NOTION_WORK_DB` exist when the workflows depending on them are present. The framework told you what to add and never checked that you did.

**A7 / A8 — gate cost and false firing.** The five script gates collapse into one job: one checkout, one Python setup, all five checks with grouped output. `STATELESS_SINGLE_INSTANCE` now comes from a repo variable the scaffolder sets from the interview answer, so the statelessness gate does not fire wrongly on a single-instance project.

Remaining findings A2, A4, A5, A6, A9, A10, A11 are documented with severity, effort, and priority in the review.

## 1.9.0 — statelessness
A failure class the framework had no coverage for: state that works on one instance and fails intermittently on two. Structurally invisible, because local dev, tests, and CI are all single-instance — the first multi-instance environment is production.

**Interview** — Round 1 gains *"Will this ever run more than one instance?"* (`yes` / `no` / `serverless`; autoscale and serverless are both yes). A `yes` includes the module, switches the local stack to two instances, and ships the cross-instance tests — not asked about separately, that is what yes means. A `no` gets ADR 002 recording the choice and its reversal cost. Round 3 adds two follow-ups: what survives between requests (walk the list, don't accept "nothing"), and where long-running progress lives if the instance dies.

**`templates/rules/statelessness.md`** — the contract (any instance serves any request; any instance may die between requests), a where-state-must-live table covering sessions, caches, rate limits, locks, uploads, temp files, jobs, schedules, progress, and websockets, and the rules that follow.

**`scripts/check_statelessness.py`** — gate for ST-01..ST-07: module-level mutable collections, in-process locks, in-process schedulers, local-disk writes, migrations at boot, in-memory sessions, in-process rate limiters. Line-level `stateless-ok` annotation for genuine exceptions. Proved red on five planted violations, green when clean, and fixed so it no longer matches its own pattern table.

**`templates/scaffold/docker-compose.multi.yml.tmpl`** — the environment fix, and the most important part of this release. Two app instances behind nginx round-robin, redis for shared state, and migrations as a **separate** service so instances never race at boot. Now the default local stack for any multi-instance project; single-instance requires a recorded decision.

**`templates/tests/statelessness_test.py`** — cross-instance write-then-read, session survives an instance switch, rate limit is shared across instances, idempotent write through the load balancer, and a restart-loses-nothing test.

**Registry** — 14 new ST-* rules. Seven are gated, one is scaffold-enforced, one is tested; the rest carry project-conditional promote-when triggers.

**Also** — Definition of Done gained a Statelessness section, `/project-audit` checks whether the local stack is single-instance (if it is, every ST-* bug in that repo is currently invisible), and the org profile gained `multi_instance` and `shared_store` defaults.

## 1.8.0 — document everything, enforce what's ready, track the rest
Answers "can't we just document them now and figure out enforcement later?" — yes, provided the gap is tracked rather than forgotten.

**`templates/rules/REGISTRY.md`** — every rule the framework holds, with an ID (C-, G-, S-, P-, D-, I-, K-, M-, T-, O-), the layer it should live in, what enforces it today, and a promote-when trigger for anything still prose. `PROSE` on a mechanisable rule is now a tracked debt with a ticket, not an invisible gap. `JUDGMENT` is a finished state — do not mechanize it.

**Holes closed**
- H2 *agents were advisory* → `templates/github/gates.yml`: six CI jobs that FAIL the build, each named with the rule IDs it enforces. The schema job makes the agent's verdict a gate by acting on its PASS/FAIL line.
- H3 *rollback never tested* → `scripts/check_rollback.py`: every migration needs a down-path or an explicit irreversible declaration, and "revert the commit" is rejected as a rollback when a migration ran.
- H4 *contract drift not version-enforced* → `scripts/check_contract_pin.py`: fails when a consumer is unpinned or more than one major behind.
- H5 *fixtures rot silently* → `scripts/check_fixtures.py`: requires `_meta.recorded_at`, fails at 90 days, and requires all four fixtures per adapter.
- H6 *hub+local had no reconciliation* → `/notion-sync` Mode 5: three-way divergence report, hub canonical for mirror fields, and a 5%-for-two-checks trigger to drop the mode.
- H7 *promotion path was manual* → `/promote-rule`: identify by ID, confirm the rule was actually in context, choose the layer, build it red-first, wire it, update the registry, and promote to the framework only after it has proved itself in one repo. Also owns demotion.
- S-05 *guess lists* → `scripts/check_guess_lists.py`. It immediately caught real duplication in this kit's own scripts; fixed by extracting `scripts/_common.py`.

**Reference tests** — `templates/tests/guard_tests.{py,ts}` implement S-01 (non-empty before assertion) and S-02 (no raw ids in output) in both languages, each with a case proving the guard fails. Copied into every project by `/project-init`.

**Audit** — `/project-audit` now verifies **registry honesty**: every row claiming HOOK/TEST/GATE must have that check actually wired and running. A registry asserting enforcement that does not exist is worse than no registry.

## 1.7.0 — evidence, not recollection
- **Session telemetry.** `session-context.sh` now appends to `.claude/.session-log`: timestamp, whether the session started at the repo root, which subdirectory, whether CLAUDE.md existed, and the rules count. `verify-record.sh` (PostToolUse:Bash) records verify runs.
- **`scripts/session_report.py`** turns that log into findings with counts — how many sessions loaded no rules, how often verify ran, whether the rules set changed mid-window. This replaces "observe for a week and then decide," which no agent can do because every session starts blank.
- `/project-audit` and `/retro` now run the report **before** forming any opinion, and say so explicitly when there is no log rather than waiting for one.
- **`templates/process/TEST_STRATEGY.md`** — the pyramid mapped to this framework's real failure classes, per-component coverage, the seven guard tests ranked by yield, non-percentage coverage targets, and the four anti-patterns already hit in this kit.
- `.session-log` and `.last-verify` gitignored — local telemetry, not shared state.

## 1.6.0 — enforcement pass
Driven by a field report: a full set of rules was in force and none of them fired, because they were prose.

**Fixed a defect in this kit's own guards.** `guard.sh` depended on `jq`. On any machine without it the parse returned empty and the hook **exited 0 silently** — a key-safety guard that looked installed and enforced nothing. Both hooks now fall back to python3, then sed, and **fail loud (exit 2) rather than allowing** when input cannot be parsed.

**New hooks**
- `session-context.sh` (SessionStart) — fixes the load-path defect. `CLAUDE.md` only auto-loads from the directory a session starts in; a session started in `dist/` or `packages/x/` never saw the repo-root rules at all. This walks to the repo root and injects them regardless of cwd.
- `rule-zero.sh` (PreToolUse:Write) — blocks creating a variant alongside an existing canonical file (`reportV2`, `report-final`, `new-report`) until the existing one is named. Mechanical fix for the twenty-near-duplicates pattern.
- `done-check.sh` (Stop) — refuses a silent "done" when source changed and verify never ran, or ran before the newest change.

**New rules modules** — `guards` and `silent-degradation` are now always included, never asked about
- `silent-degradation` — no degrade-to-default, the `catch → []` trap that passes every downstream "is anything missing" gate, empty-collection vacuous pass, guess lists, one canonical resolver, the hardcode boundary, never render a raw id, cross-check load-bearing numbers
- `guards` — red-then-green hygiene, where a rule belongs by layer, naming the unguardable residual
- `capability-parity` — consumer enumeration on contract change, UI-as-proof, row-level vs call-level failure, preview/execute parity

**New process doc** — `templates/process/ENFORCEMENT.md`: the three-layer model, the load-path defect, and an honest audit of which f4d-kit rules are still prose that should not be, in priority order

**Other**
- Definition of Done gained Guard hygiene and Contract changes sections
- `/retro` now asks "was it even in context?" before "was it ignored?"
- `/project-audit` checks the enforcement layer first, and greps for the silent-degradation patterns
- `verify.yml` gained path filters so docs-only changes skip the full gate
- Added `tests/hooks_test.sh` — 14 red-then-green cases, all passing

## 1.5.0
- **Hub segmentation.** Work DB gained `Company` and `Hub Mode` properties plus By-company and per-company views. One hub database serves every company; adding a company is an option plus a view, not a new database
- Added the hub-mode branch to both interviews: `hub` (default) | `hub+local` | `local`, with the cost of each stated. Recorded in the org profile so it is asked once per company
- Added `templates/notion/SYNC_ARCHITECTURE.md` — documents the GitHub Actions path (shipped), the Notion Workers path (beta target, declarative schema and hosted runtime), and External Agents (alpha), with explicit migration triggers and the four invariants that make migration a swap rather than a rewrite
- `/notion-sync` now points at the architecture doc before any sync change

## 1.4.0
- Added `/repo-builder` — the front door. Orchestrates `/org-profile` → `/project-init` → `/notion-sync` → `gh repo create` → first commit → push → verify, in one pass
- Narrowed `claude-code-review.yml` to high-risk paths only: migrations, models, api/routes/handlers, webhooks, adapters, auth, billing, crypto/hashing, `*.sol`, openapi, schemas, workflows, Dockerfiles. Everything else is covered by verify plus human review
- Review prompt is now a ranked checklist rather than an open request, and explicitly excludes style

## 1.3.0
- Added `/notion-sync` — Notion Work DB as the triage UX and work queue over GitHub Issues
- `templates/notion/WORK_DB_SCHEMA.md` — schema with explicit field ownership (GitHub mirror vs triage vs context) and seven views including a Stale view for sync health
- `scripts/notion_sync.py` — one-directional GitHub → Notion sync; writes only the fields it owns, preserves all triage fields
- `templates/github/` — `notion-sync.yml`, `claude.yml` (issue → PR), `claude-code-review.yml` (auto review), plus `bug.yml` and `feature.yml` issue forms
- `/work-intake` now triages in the Work DB; `/ship-it` writes spec, ADR, and notes back
- `/project-init` wires the workflows and issue templates when the org profile has the GitHub App and a Work DB
- Org profile gained `notion_work_db`

## 1.2.0
- Added `/org-profile` — company-level context captured once per company, inherited by every project in it
- Added `templates/org/ORG.template.yml` — profile schema: identity, GitHub org, conventions, stack defaults, automation, business context, constraints
- `/project-init` gained **Round 0**: which company, project identity, silo-vs-shared, audience, expected lifespan. Runs `/org-profile` automatically when no profile exists, and skips every question a profile already answers
- Scaffold now writes `.claude/rules/org.md` from the company's constraints block
- CLAUDE.md template carries an org/audience/lifespan header
- `/project-audit` checks org alignment: profile exists, constraints in sync, conventions match, board membership

## 1.1.0
- Added the product management layer: `/work-intake`, `/write-spec`, `/decision-record`, `/ship-it`, `/retro`
- Added `templates/process/`: LIFECYCLE, DEFINITION (Ready + Done), CADENCE, and spec/ADR/PR templates
- `/project-init` now scaffolds `docs/specs/`, `docs/decisions/`, `docs/log.md`, `docs/intake.md`, the PR template, and ADR 001 for the chosen stack
- CLAUDE.md template gained a Process section pointing at the lifecycle
- Generalized webhook signature header convention — no project-specific naming

## 1.0.0
- Initial framework: `/project-init` interview skill, 17 rules modules, guard/format hooks, 4 subagents, scaffold templates, `/project-audit`, `/new-module`, `/new-integration`, `/contract-first`
