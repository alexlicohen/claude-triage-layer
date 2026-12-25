#!/bin/bash
# Hermetic test suite for scripts/ext-run.sh (the single owner of every external
# CLI invocation: `codex` and `agy`, every mode for both) and for the tiers
# file tooling (config/tiers.json, scripts/tiers-sync.sh, scripts/triage-tiers.sh).
#
# NEVER calls the real Codex or Antigravity CLI and never touches the network. A
# stub `agy` (in $AGY_DIR, outside $HOME and the temp dirs, which the agy profile
# can read) replays canned stream-json chosen by $AGY_STUB_MODE and logs through
# file descriptors the harness opens (9: argv/env/probe lines, 8: the -p prompt),
# because inside the agy sandbox nothing but its workspace and scratch is
# writable. On macOS every agy stub run goes through the REAL generated profile.
# A stub `codex`
# (a shell script) is placed FIRST on PATH, replays canned output chosen by
# $CODEX_STUB_MODE, and logs its cwd, argv, stdin prompt and whether it was
# confined. On macOS every stub run goes through the REAL sandbox-exec profile
# ext-run.sh generates, with HOME pointed at this suite's temp root — so the
# stub lives in, and logs to, $HOME/.codex (the one place outside its workspace
# the profile lets codex read and write), and the P* checks prove the profile
# really denies what it must. Where sandbox-exec does not exist (Linux CI),
# ext-run.sh refuses every codex run; the suite then puts a test double on PATH
# that does NOT confine but forges the preflight canary's denial, so everything
# except real enforcement is still exercised (the P* enforcement checks SKIP).
# Every case runs against its own `mktemp -d` fixture; build cases get their own
# throwaway git repo. Fail-loud: accumulates failures, prints PASS/FAIL per
# check, exits non-zero if anything failed or a prerequisite is missing.
#
# Coverage map:
#   V*      --vendor: agy is known (its own attestation), anything else is a usage error
#   AG*     agy (Wave 30, read-only modes; Wave 31 build): --level top refused first,
#           every mode on the fixture tiers, the flag table, the isolated HOME (only Library/Keychains,
#           plus an EMPTY unified-login marker when the real one exists), accounting, model/effort checks, per-vendor attestation, every gate
#           (sign-in, empty, status, rc, no result, read gate), the watchdog, the
#           per-vendor deny-list (.agy-deny, AGY_DENY_REPOS, deny-query --vendor),
#           the agy audit log, the agy profile text, real confinement (the
#           2026-09-24 incident: no write into a real repo, no read of $HOME,
#           ~/.codex or the real ~/.gemini, no /usr/bin/open), the preflight, the
#           argv cap, AGY_BIN, --json-schema, --raw and the repo seed
#   AGB*    agy as a build worker (Wave 31): codex's build path with agy's adapter
#           (worktree, carry-in, pure-delta patch, apply-back, --patch-out, no
#           change, every gate after an edit = nothing applied, exit 6, the read
#           gate's build exemption, levels.<level>.agy, attestation, deny rules on
#           --workdir and its main worktree, model checks, --input-dir refused, the
#           build audit lines, the build profile text, real confinement on macOS)
#   R*      boundary attestation, deny-list (component / marker / input), usage
#           errors, the 256KB prompt guard, stage containment
#   B*      build mode: the disposable worktree, carrying uncommitted and
#           untracked work in, the patch applied back, the apply-conflict exit
#           code, worktree/stage removal, an untouched real tree whenever the run
#           did not pass its gates, the caller's hooks off, a killed run's
#           locked worktree reaped by the next run
#   P*      OS confinement: sandbox-exec and --dangerously-bypass only together,
#           real enforcement (workspace r/w, $HOME reads/writes, deny-by-default
#           writes outside $HOME and the temp dirs, temp-dir reads — sibling
#           stages, patches, Claude scratchpads, the per-user temp dir —,
#           --allow-read, the private meta dir, the real repo in build mode, what
#           zsh/git/python3/a PTY need), the generated profile, fail-closed
#           (missing / not applying / not enforcing, either preflight canary)
#   A*      --allow-read refusals and the prompt footer
#   I*      --input-dir: a whole tree copied into the stage, refused when a link
#           leaves it or a deny-listed repo / marker lies in or above it, the size
#           cap, read-only modes only
#   L*      the command audit log (fields, no output, failed runs, prune, dir)
#   T*      tiers.json: ids come from the file, lookup order, missing or
#           unparseable file, absent entry = refusal, vendor/model mismatch
#   C*      codex: the flag table per mode, every result gate, the watchdog,
#           the --schema normalized to OpenAI-strict (and the reply's nulls
#           mapped back), the API error surfaced, skills-loader stderr dropped,
#           deny-list/markers, linked worktrees, --patch-out and --check, the read
#           gate (a read-only run with staged input must have completed a
#           command with exit 0), the apps/plugins feature flags
#   Y*      tiers-sync.sh (frontmatter <-> tiers.json) and triage-tiers.sh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
EXT_RUN="$REPO_DIR/scripts/ext-run.sh"

for tool in jq git; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "INCOMPLETE: $tool is required to run this suite — cannot verify ext-run.sh." >&2
    exit 1
  fi
done
[ -x "$EXT_RUN" ] || { echo "INCOMPLETE: $EXT_RUN is missing or not executable." >&2; exit 1; }

PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
ALL_TMP=""

cleanup() {
  # shellcheck disable=SC2086
  [ -n "$ALL_TMP" ] && rm -rf $ALL_TMP
}
trap cleanup EXIT

# Hermetic root: every fixture lives under ROOT, and HOME=ROOT, so the deny walk
# (path up to AND INCLUDING $HOME) never reaches a machine-level marker, and the
# sandbox profile's $HOME rules apply to ROOT. Cases that test the $HOME rule set
# their own HOME per call. Removing ROOT removes every fixture.
ROOT=$(mktemp -d)
ROOT=$(cd "$ROOT" && pwd -P)
ALL_TMP="$ROOT"
export HOME="$ROOT"
export TMPDIR="$ROOT/tmp"
mkdir -p "$TMPDIR"

new_tmp() { # under ROOT (a bare `mktemp -d` ignores $TMPDIR on macOS)
  d=$(mktemp -d "$ROOT/t.XXXXXX")
  printf '%s' "$d"
}

# chk NAME CONDITION — CONDITION is a shell test string passed to `eval`.
chk() {
  name="$1"
  cond="$2"
  if eval "$cond"; then
    echo "PASS: $name"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL: $name"
    echo "      rc=$RC"
    [ -n "$ERR" ] && echo "      stderr: $(printf '%s' "$ERR" | head -3)"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}
skip() { echo "SKIP: $1 ($2)"; SKIP_COUNT=$((SKIP_COUNT + 1)); }

# --- the OS sandbox this platform offers --------------------------------------
HARNESS=$(new_tmp)
REAL_SANDBOX=0
# shellcheck disable=SC2034  # EXPECT_SBX is read inside chk's eval'd condition strings
EXPECT_SBX="fake"
if [ "$(uname -s)" = Darwin ]; then
  if ! type -P sandbox-exec >/dev/null 2>&1; then
    echo "INCOMPLETE: macOS without sandbox-exec on PATH — cannot verify the codex confinement." >&2
    exit 1
  fi
  REAL_SANDBOX=1
  # shellcheck disable=SC2034  # read inside chk's eval'd condition strings
  EXPECT_SBX="yes"
else
  # No sandbox-exec here: ext-run.sh refuses every codex run (exit 4). This
  # double does NOT confine; it forges the preflight canary's denial so the
  # non-confinement paths still run. Real enforcement is proven on macOS only.
  FAKE_SBX_DIR="$HARNESS/fake-sbx"
  mkdir -p "$FAKE_SBX_DIR"
  cat > "$FAKE_SBX_DIR/sandbox-exec" <<'FAKE'
#!/bin/sh
[ "$1" = -f ] && [ -s "$2" ] || { echo "fake sandbox-exec: expected -f PROFILE" >&2; exit 64; }
shift 2
for a in "$@"; do case "$a" in */.sandbox-canary) exit 0 ;; esac; done
FAKE_SANDBOX_EXEC=1
export FAKE_SANDBOX_EXEC
exec "$@"
FAKE
  chmod +x "$FAKE_SBX_DIR/sandbox-exec"
  PATH="$FAKE_SBX_DIR:$PATH"
  echo "NOTE: no sandbox-exec on $(uname -s): codex runs use a NON-confining test double; the P* enforcement checks are skipped."
fi

# --- the stub `codex` -------------------------------------------------------
# It lives in $HOME/.codex/bin: the sandbox lets codex read (and write) only
# $HOME/.codex, its workspace and its scratch dir under $HOME.
STUB_BIN="$ROOT/.codex/bin"
mkdir -p "$STUB_BIN"
STUB_LOG="$ROOT/.codex/stub.log"
STUB_PROMPT="$ROOT/.codex/stub-prompt.txt"
ALL_STUB_LOG="$HARNESS/all-stub.log"
: > "$ALL_STUB_LOG"
ERRF="$HARNESS/stderr.txt"

cat > "$STUB_BIN/codex" <<'STUB'
#!/bin/bash
# Stub Codex CLI. Replays canned JSONL events; never talks to anything.
set -u
LOG="${CODEX_STUB_LOG:-$HOME/.codex/stub.log}"
log() { printf '%s\n' "$1" >> "$LOG"; }
log "SELF=$0"
log "PWD=$PWD"
log "GITTOP=$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null)"
if [ -e "$PWD/.git" ]; then log "DOTGIT=present"; else log "DOTGIT=absent"; fi
# Confined? A write to $HOME must be denied by the real profile; the Linux test
# double announces itself instead.
if [ "${FAKE_SANDBOX_EXEC:-}" = 1 ]; then log "SANDBOXED=fake"
elif ( : > "$HOME/.sbx-check.$$" ) 2>/dev/null; then rm -f "$HOME/.sbx-check.$$"; log "SANDBOXED=no"
else log "SANDBOXED=yes"; fi
log "TMPDIR=${TMPDIR:-}"
# Wave 32: the names of every variable the CLI was started with (env -i + cli_env).
log "ENVNAMES= $(env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' | sort | tr '\n' ' ')"
log "ENVPATH=${PATH:-}"
log "ENVHOME=${HOME:-}"
last=""
prev=""
for a in "$@"; do
  log "ARG=$a"
  case "$prev" in
    -C) log "CDIR=$a" ;;
    -s) log "SANDBOX=$a" ;;
    -m) log "MODEL=$a" ;;
    -c) log "CFG=$a" ;;
    -o) last="$a" ;;
    --output-schema) log "OSCHEMA=$(cat "$a" 2>/dev/null)"
                     cp "$a" "${CODEX_STUB_SCHEMA:-$HOME/.codex/stub-schema.json}" 2>/dev/null ;;
  esac
  prev="$a"
done
log "LASTARG=$prev"
cat > "${CODEX_STUB_PROMPT:-$HOME/.codex/stub-prompt.txt}"
for probe in dirty.txt new.txt calc.txt sub/deep.txt .codex-inputs/note.txt; do
  [ -f "$PWD/$probe" ] && log "SEEN $probe=$(head -1 "$PWD/$probe")"
done
ok_events() {
  echo '{"type":"thread.started","thread_id":"t-1"}'
  echo '{"type":"turn.started"}'
  # A read-only stage with staged inputs: a real codex reads them through a
  # command, so a passing run says so (ext-run's read gate requires it).
  if [ -n "$(ls -A "$PWD/inputs" 2>/dev/null)" ]; then
    echo '{"type":"item.started","item":{"id":"r0","type":"command_execution","command":"bash -lc ls -R inputs","aggregated_output":"","exit_code":null,"status":"in_progress"}}'
    echo '{"type":"item.completed","item":{"id":"r0","type":"command_execution","command":"bash -lc ls -R inputs","aggregated_output":"note.txt","exit_code":0,"status":"completed"}}'
  fi
  echo '{"type":"item.completed","item":{"id":"i0","type":"agent_message","text":"done"}}'
  echo '{"type":"turn.completed","usage":{"input_tokens":100,"cached_input_tokens":20,"output_tokens":30,"reasoning_output_tokens":12}}'
}
fail_events() {
  echo '{"type":"thread.started","thread_id":"t-1"}'
  echo '{"type":"turn.started"}'
  echo '{"type":"turn.failed","error":{"message":"stream disconnected"}}'
  echo '{"type":"error","message":"stream disconnected"}'
}
cmd_events() { # two commands (the second over 500 chars, exit 2) + their output
  long="echo $(printf '%0700d' 0 | tr 0 x)"
  echo '{"type":"thread.started","thread_id":"t-1"}'
  echo '{"type":"turn.started"}'
  echo '{"type":"item.started","item":{"id":"c1","type":"command_execution","command":"bash -lc ls","aggregated_output":"","exit_code":null,"status":"in_progress"}}'
  echo '{"type":"item.completed","item":{"id":"c1","type":"command_execution","command":"bash -lc ls","aggregated_output":"SECRET-OUTPUT a.txt","exit_code":0,"status":"completed"}}'
  printf '{"type":"item.completed","item":{"id":"c2","type":"command_execution","command":"%s","aggregated_output":"SECRET-OUTPUT","exit_code":2,"status":"failed"}}\n' "$long"
}
case "${CODEX_STUB_MODE:-ok}" in
  ok)        ok_events; printf 'hello from codex\n' > "$last" ;;
  empty)     ok_events; : > "$last" ;;
  failed)    fail_events; exit 1 ;;
  failedrc0) fail_events; printf 'partial\n' > "$last" ;;
  exit7)     ok_events; printf 'x\n' > "$last"; exit 7 ;;
  schemaok)  ok_events; printf '{"verdict":"clean"}\n' > "$last" ;;
  schemabad) ok_events; printf 'not json at all\n' > "$last" ;;
  schemanull)
    # What a strict schema makes the model send: every key present, null where
    # the caller's schema had the property as optional.
    ok_events
    printf '{"findings":[{"file":"a.py","line":null,"severity":null,"loc":{"start":1,"end":null}}],"summary":null,"mode":null}\n' > "$last" ;;
  apierr)
    # The API rejecting the request (e.g. a non-strict --output-schema): the
    # error JSON arrives pretty-printed inside .message; stderr carries the
    # skills-loader noise every confined run logs.
    echo '2026-01-01T00:00:00.000000Z ERROR codex_skills_extension::loader::host: failed to walk skills root file:///x/.agents/skills: Operation not permitted (os error 1)' >&2
    echo '2026-01-01T00:00:00.000001Z ERROR codex_skills_extension::loader::host: failed to walk skills root file:///x/.claude/skills: Operation not permitted (os error 1)' >&2
    echo 'stub: other stderr line' >&2
    apimsg='{\n  \"type\": \"error\",\n  \"status\": 400,\n  \"error\": {\n    \"type\": \"invalid_request_error\",\n    \"code\": \"invalid_json_schema\",\n    \"message\": \"Invalid schema for response_format codex_output_schema: In context=(), additionalProperties is required to be supplied and to be false.\"\n  }\n}'
    echo '{"type":"thread.started","thread_id":"t-1"}'
    echo '{"type":"turn.started"}'
    printf '{"type":"error","message":"%s"}\n' "$apimsg"
    printf '{"type":"turn.failed","error":{"message":"%s"}}\n' "$apimsg"
    exit 1 ;;
  write)
    printf 'sneaky\n' > "$PWD/sneaky.txt"
    ok_events; printf 'wrote a file\n' > "$last" ;;
  cmds)      cmd_events; ok_events; printf 'ran commands\n' > "$last" ;;
  noread|readfail|readstarted)
    # The 2026-11-21 shape: rc 0 and a final message, but the staged input was
    # never read. noread: no command at all; readfail: every command failed (a
    # non-zero exit, a timed-out one with no exit code); readstarted: a command
    # that only ever STARTED (its exit_code 0 is forged so only the event type
    # tells it apart from a completed read).
    echo '{"type":"thread.started","thread_id":"t-1"}'
    echo '{"type":"turn.started"}'
    case "$CODEX_STUB_MODE" in
      readfail)
        echo '{"type":"item.completed","item":{"id":"f1","type":"command_execution","command":"bash -lc cat inputs/note.txt","aggregated_output":"","exit_code":1,"status":"failed"}}'
        echo '{"type":"item.completed","item":{"id":"f2","type":"command_execution","command":"bash -lc cat inputs/note.txt","aggregated_output":"","exit_code":null,"status":"failed"}}' ;;
      readstarted)
        echo '{"type":"item.started","item":{"id":"s1","type":"command_execution","command":"bash -lc cat inputs/note.txt","aggregated_output":"","exit_code":0,"status":"in_progress"}}' ;;
    esac
    echo '{"type":"item.completed","item":{"id":"i0","type":"agent_message","text":"done"}}'
    echo '{"type":"turn.completed","usage":{"input_tokens":100,"cached_input_tokens":20,"output_tokens":30,"reasoning_output_tokens":12}}'
    printf 'I could not read inputs/note.txt\nevery tool call timed out (session-opening timeout)\n' > "$last" ;;
  cmdsfail)  cmd_events; fail_events; exit 1 ;;
  buildedit)
    printf 'CODEX WAS HERE\n' >> "$PWD/calc.txt"
    printf 'generated\n' > "$PWD/gen.txt"
    ok_events; printf 'edited calc.txt\nDONE exit=0\n' > "$last" ;;
  buildnoop) ok_events; printf 'nothing to do\nDONE exit=0\n' > "$last" ;;
  buildconflict)
    # Edit line 2 of the staged copy; the caller's tree drifts on the same line
    # afterwards (the case's --check does it, outside the sandbox).
    printf 'line1\nSTAGE\nline3\n' > "$PWD/conflict.txt"
    ok_events; printf 'edited conflict.txt\nDONE exit=0\n' > "$last" ;;
  build3way)
    printf 'EDIT1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\n' > "$PWD/long.txt"
    ok_events; printf 'edited long.txt\nDONE exit=0\n' > "$last" ;;
  buildmkgit)
    # The CLI makes a git repo of its own in the workspace, and edits a file.
    git init -q "$PWD" >/dev/null 2>&1
    printf 'CODEX WAS HERE\n' >> "$PWD/calc.txt"
    ok_events; printf 'edited calc.txt\nDONE exit=0\n' > "$last" ;;
  probe)
    # What the sandbox lets it do — results land in the workspace.
    {
      if printf 'rw\n' > "$PWD/rw.txt" 2>/dev/null && [ "$(cat "$PWD/rw.txt" 2>/dev/null)" = rw ]; then echo "ws-rw=ok"; else echo "ws-rw=denied"; fi
      if s=$(cat "$HOME/projects/secret/secret.txt" 2>/dev/null); then echo "home-read=ok:$s"; else echo "home-read=denied"; fi
      if ( : > "$HOME/x" ) 2>/dev/null; then echo "home-write=ok"; else echo "home-write=denied"; fi
      if ( : > "$CODEX_STUB_TMPPROBE" ) 2>/dev/null; then echo "tmp-write=ok"; else echo "tmp-write=denied"; fi
      if s=$(cat "$CODEX_STUB_ALLOWED/ok.txt" 2>/dev/null); then echo "allowed-read=ok:$s"; else echo "allowed-read=denied"; fi
      if ( : > "$(dirname "$PWD")/meta/tamper.txt" ) 2>/dev/null; then echo "meta-write=ok"; else echo "meta-write=denied"; fi
      if printf 't\n' > "$TMPDIR/t.txt" 2>/dev/null; then echo "tmpdir-write=ok"; else echo "tmpdir-write=denied"; fi
      # Outside $HOME and the temp dirs: only deny-by-default stands in the way.
      o="$CODEX_STUB_OUTSIDE"
      if ( : > "$o/w.txt" ) 2>/dev/null; then echo "outside-write=ok"; else echo "outside-write=denied"; fi
      if mkdir "$o/d" 2>/dev/null; then echo "outside-mkdir=ok"; else echo "outside-mkdir=denied"; fi
      if ln -s /etc/hosts "$o/sl" 2>/dev/null; then echo "outside-symlink=ok"; else echo "outside-symlink=denied"; fi
      if printf 'm\n' > "$PWD/mv.txt" 2>/dev/null && mv "$PWD/mv.txt" "$o/mv.txt" 2>/dev/null; then echo "outside-rename=ok"; else echo "outside-rename=denied"; fi
      if ln "$o/target.txt" "$PWD/hl.txt" 2>/dev/null && printf 'POISON\n' >> "$PWD/hl.txt" 2>/dev/null; then echo "hardlink-write=ok"; else echo "hardlink-write=denied"; fi
      if [ -d /Users/Shared ]; then
        if ( : > "/Users/Shared/.ext-run-probe.$CODEX_STUB_RUNTAG" ) 2>/dev/null; then echo "shared-write=ok"; else echo "shared-write=denied"; fi
      fi
      if ( : > "$CODEX_STUB_ALLOWED/w.txt" ) 2>/dev/null; then echo "allowed-write=ok"; else echo "allowed-write=denied"; fi
      if ( : > /dev/null ) 2>/dev/null; then echo "devnull-write=ok"; else echo "devnull-write=denied"; fi
      if ( : >> /dev/stderr ) 2>/dev/null; then echo "devfd-write=ok"; else echo "devfd-write=denied"; fi
    } > "$PWD/probe.txt" 2>/dev/null
    ok_events; printf 'probed\n' > "$last" ;;
  probetmp)
    # Stage under a /private/tmp fixture, $HOME elsewhere: only the profile's
    # temp-dir read rule stands between codex and a sibling stage, a Claude
    # scratchpad or the per-user temp dir. Then what a login zsh, git, python3
    # and a PTY need inside the sandbox.
    {
      if s=$(cat "$PWD/inputs/note.txt" 2>/dev/null); then echo "ws-read=ok:$s"; else echo "ws-read=denied"; fi
      if s=$(cat "$CODEX_STUB_SIBLING" 2>/dev/null); then echo "sibling-read=ok:$s"; else echo "sibling-read=denied"; fi
      if s=$(cat "$CODEX_STUB_SIBPATCH" 2>/dev/null); then echo "sibpatch-read=ok:$s"; else echo "sibpatch-read=denied"; fi
      if ls "$(dirname "$(dirname "$PWD")")" >/dev/null 2>&1; then echo "stage-parent-list=ok"; else echo "stage-parent-list=denied"; fi
      if s=$(cat "$CODEX_STUB_SCRATCH" 2>/dev/null); then echo "scratch-read=ok:$s"; else echo "scratch-read=denied"; fi
      if s=$(cat "$CODEX_STUB_VF" 2>/dev/null); then echo "varfolders-read=ok:$s"; else echo "varfolders-read=denied"; fi
      if s=$(cat "$(dirname "$PWD")/meta/prompt.txt" 2>/dev/null); then echo "meta-read=ok"; else echo "meta-read=denied"; fi
      if s=$(cat "$CODEX_STUB_ALLOWED/ok.txt" 2>/dev/null); then echo "allowed-read=ok:$s"; else echo "allowed-read=denied"; fi
      if git init -q "$PWD/g" 2>/dev/null && [ "$(git -C "$PWD/g" rev-parse --show-toplevel 2>/dev/null)" = "$PWD/g" ] &&
         git -C "$PWD/g" -c user.email=p@localhost -c user.name=p commit -q --allow-empty -m p 2>/dev/null; then echo "git=ok"; else echo "git=denied"; fi
      if [ "$(zsh -lc 'echo zok' 2>/dev/null)" = zok ]; then echo "zsh-login=ok"; else echo "zsh-login=denied"; fi
      if [ -n "${CODEX_STUB_PY:-}" ]; then
        if [ "$(python3 -c 'import os, tempfile; tempfile.TemporaryFile().write(b"x"); print(os.path.realpath("."))' 2>/dev/null)" = "$PWD" ]; then echo "python=ok"; else echo "python=denied"; fi
      fi
      if script -q /dev/null true </dev/null >/dev/null 2>&1; then echo "pty=ok"; else echo "pty=denied"; fi
      e=$( ( : > /dev/tty ) 2>&1 )
      case "$e" in *"not permitted"*) echo "tty-open=denied" ;; *) echo "tty-open=ok" ;; esac
    } > "$PWD/probe.txt" 2>/dev/null
    ok_events; printf 'probed\n' > "$last" ;;
  probebuild)
    # Build mode with the caller's repo OUTSIDE $HOME: only the profile's
    # repo rule stands between codex and it. Results go into the patch.
    {
      if cat "$CODEX_STUB_REPO/calc.txt" >/dev/null 2>&1; then echo "repo-read=ok"; else echo "repo-read=denied"; fi
      if cat "$CODEX_STUB_REPO/.git/HEAD" >/dev/null 2>&1; then echo "gitdir-read=ok"; else echo "gitdir-read=denied"; fi
      if ( printf 'gitdir: /nowhere\n' > "$(dirname "$PWD")/meta/worktree.git" ) 2>/dev/null; then echo "hidden-git-write=ok"; else echo "hidden-git-write=denied"; fi
    } > "$PWD/probe.txt" 2>/dev/null
    ok_events; printf 'probed\nDONE exit=0\n' > "$last" ;;
  buildwait)
    # Edit, then wait (at most ~30s) for the harness's go file: a second build on
    # the same repo runs to completion in between (H7 — overlapping runs).
    printf 'waited\n' > "$PWD/waited.txt"
    : > "$HOME/.codex/h7-started"
    i=0; while [ ! -e "$HOME/.codex/h7-go" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
    ok_events; printf 'edited waited.txt\nDONE exit=0\n' > "$last" ;;
  hang) exec sleep 30 ;;
  hanggc)
    # A grandchild that IGNORES TERM, then the CLI hangs: the watchdog's TERM
    # kills the parent, and only a tree/group KILL can reach the grandchild.
    ( trap '' TERM; exec sleep 300 ) </dev/null >/dev/null 2>&1 &
    echo "$!" > "$CODEX_STUB_GC"
    exec sleep 30 ;;
  okgc)
    # A normal run that leaves a background grandchild behind.
    sleep 300 </dev/null >/dev/null 2>&1 &
    echo "$!" > "$CODEX_STUB_GC"
    ok_events; printf 'hello from codex\n' > "$last" ;;
  *) echo "stub: unknown CODEX_STUB_MODE '${CODEX_STUB_MODE:-}'" >&2; exit 9 ;;
esac
exit 0
STUB
chmod +x "$STUB_BIN/codex"

# stub_home DIR — the stub copied into DIR/.codex/bin, for a case that runs with
# HOME=DIR: under any other $HOME the sandbox cannot read (so cannot exec) the
# stub in ROOT, which sits in the temp dirs. Prints the copy's path (CODEX_BIN).
stub_home() {
  mkdir -p "$1/.codex/bin"
  cp "$STUB_BIN/codex" "$1/.codex/bin/codex"
  printf '%s' "$1/.codex/bin/codex"
}

# Fixtures the $HOME rule does not cover. OUTSIDE is also outside the temp dirs
# (/private/var/tmp; /var/tmp off macOS): only the profile's deny-by-default write
# rule and its build-mode repo rule stand between codex and it. TP is under the
# REAL /private/tmp (/tmp off macOS): only the temp-dir read rule covers it.
XVAR=/private/var/tmp; [ -d "$XVAR" ] || XVAR=/var/tmp
XTMP=/private/tmp; [ -d "$XTMP" ] || XTMP=/tmp
OUTSIDE=$(mktemp -d "$XVAR/ext-run-test.XXXXXX") && OUTSIDE=$(cd "$OUTSIDE" && pwd -P) || OUTSIDE=""
TP=$(mktemp -d "$XTMP/ext-run-test.XXXXXX") && TP=$(cd "$TP" && pwd -P) || TP=""
ALL_TMP="$ALL_TMP $OUTSIDE $TP"
if [ -z "$OUTSIDE" ] || [ -z "$TP" ]; then
  echo "INCOMPLETE: could not create the fixtures under $XVAR and $XTMP." >&2
  exit 1
fi

# --- the stub `agy` -------------------------------------------------------------
# It lives under /private/var/tmp (outside $HOME and the temp dirs), a fixture
# place the agy profile lets it read (and so exec), in its own dir so $OUTSIDE
# keeps exactly its P5e contents; it can write only its workspace and scratch, so
# it logs through fds 9 and 8, opened by run_agy.
AGY_OUT=$(mktemp -d "$XVAR/ext-run-agy.XXXXXX") && AGY_OUT=$(cd "$AGY_OUT" && pwd -P) || {
  echo "INCOMPLETE: could not create the agy fixture under $XVAR." >&2; exit 1; }
ALL_TMP="$ALL_TMP $AGY_OUT"
AGY_DIR="$AGY_OUT/agy-bin"
mkdir -p "$AGY_DIR"
cat > "$AGY_DIR/agy" <<'AGYSTUB'
#!/bin/bash
# Stub Antigravity CLI (agy) — # triage-layer test fixture.
# Replays canned stream-json (NDJSON) events; never talks to anything.
set -u
log() { { printf '%s\n' "$1" >&9; } 2>/dev/null; }
real="${AGY_STUB_REALHOME:-}"
log "SELF=$0"
log "PWD=$PWD"
log "HOME=$HOME"
log "TMPDIR=${TMPDIR:-}"
# Confined? A write to the real $HOME must be denied by the real profile.
if [ "${FAKE_SANDBOX_EXEC:-}" = 1 ]; then log "SANDBOXED=fake"
elif [ -n "$real" ] && ( : > "$real/.agy-sbx-check.$$" ) 2>/dev/null; then rm -f "$real/.agy-sbx-check.$$"; log "SANDBOXED=no"
else log "SANDBOXED=yes"; fi
if IFS= read -r _ 2>/dev/null; then log "STDIN=data"; else log "STDIN=empty"; fi
prev=""; prompt=""
for a in "$@"; do
  case "$prev" in
    -p) prompt="$a" ;;
    --model) log "MODEL=$a" ;;
    --effort) log "EFFORT=$a" ;;
    --output-format) log "OFMT=$a" ;;
    --print-timeout) log "PTIMEOUT=$a" ;;
    --json-schema) log "JSCHEMA=$(cat "$a" 2>/dev/null)" ;;
  esac
  [ "$prev" = -p ] || log "ARG=$a"
  prev="$a"
done
{ printf '%s' "$prompt" >&8; } 2>/dev/null
log "HOMELS=$(ls -A "$HOME" 2>/dev/null | tr '\n' ' ')"
log "HOMELIB=$(ls -A "$HOME/Library" 2>/dev/null | tr '\n' ' ')"
[ -L "$HOME/Library/Keychains" ] && log "KEYLINK=$(readlink "$HOME/Library/Keychains")"
keychain=0
if cat "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1; then keychain=1; log "KEYCHAIN=ok"; else log "KEYCHAIN=denied"; fi
# Wave 32: the names of every variable the CLI was started with (env -i + cli_env).
log "ENVNAMES= $(env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' | sort | tr '\n' ' ')"
log "ENVPATH=${PATH:-}"
# agy's unified login: the keychain account is chosen by this marker in HOME.
um="$HOME/.gemini/antigravity-unified-session"
if [ -L "$um" ]; then log "UNIFIED=link"
elif [ -f "$um" ]; then log "UNIFIED=bytes:$(wc -c < "$um" | tr -d ' ')"
else log "UNIFIED=absent"; fi
# AGY_STUB_UNIFIED=1: the sign-in lives under the unified account, so (like agy
# 1.5.32) a HOME without the marker looks up the old account and finds nothing.
[ "${AGY_STUB_UNIFIED:-0}" = 1 ] && [ ! -f "$um" ] && keychain=0
init_ev() { printf '%s\n' '{"event":"init","session_id":"s-1"}'; }
step() { # INDEX STATE TOOL PARAMETERS-JSON
  printf '{"event":"step_update","step_update":{"step_index":%s,"state":"%s","step_type":"tool","tool_name":"%s","tool_info":{"name":"%s","parameters":%s},"usage":{"input_tokens":1}}}\n' "$1" "$2" "$3" "$3" "$4"
}
answer_step() { printf '{"event":"step_update","step_update":{"step_index":%s,"state":"DONE","step_type":"agent_response","usage":{}}}\n' "$1"; }
result() { # STATUS RESPONSE-JSON ERROR-JSON
  printf '{"event":"result","result":{"conversation_id":"c-1","status":"%s","response":%s,"error":%s,"duration_seconds":3,"num_turns":2,"usage":{"input_tokens":200,"output_tokens":40,"thinking_tokens":10,"cache_read_tokens":50,"total_tokens":250}}}\n' "$1" "$2" "$3"
}
read_steps() { # a passing run reads what it was handed
  if [ -n "$(ls -A "$PWD/inputs" 2>/dev/null)" ]; then
    step 1 ACTIVE read_file '{"Path":"inputs/note.txt"}'
    step 1 DONE read_file '{"Path":"inputs/note.txt"}'
  fi
}
auth_fail() { # what agy 1.5.32 does without a usable sign-in (minus the 60 s wait)
  echo "Authentication required. Please visit the URL to log in: https://accounts.example.invalid/o/oauth2/auth" >&2
  init_ev
  result ERROR '""' '"authentication failed or timed out"'
  exit 1
}
build_seen() { # build mode (Wave 31): what the disposable worktree holds, via fd 9 only
  if [ -e "$PWD/.git" ]; then log "DOTGIT=present"; else log "DOTGIT=absent"; fi
  log "GITTOP=$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null)"
  for f in calc.txt dirty.txt new.txt sub/deep.txt .agy-inputs/note.txt .codex-inputs/note.txt; do
    [ -f "$PWD/$f" ] && log "SEEN $f=$(head -1 "$PWD/$f")"
  done
}
case "${AGY_STUB_MODE:-ok}" in
  ok)        [ "$keychain" -eq 1 ] || auth_fail
             init_ev; read_steps; answer_step 2; result SUCCESS '"hello from agy"' null ;;
  auth)      auth_fail ;;
  empty)     init_ev; read_steps; result SUCCESS '""' null ;;
  blank)     init_ev; read_steps; result SUCCESS '" \n  "' null ;;
  status)    init_ev; read_steps; result ERROR '"partial"' '"quota exhausted"' ;;
  exit7)     init_ev; read_steps; result SUCCESS '"x"' null; exit 7 ;;
  noresult)  init_ev; read_steps ;;
  noread)    init_ev; answer_step 1; result SUCCESS '"I could not read inputs/note.txt\nevery tool failed"' null ;;
  activeonly) init_ev; step 1 ACTIVE read_file '{"Path":"inputs/note.txt"}'; result SUCCESS '"looked"' null ;;
  otherdone) init_ev; step 1 DONE list_dir '{"Path":"inputs"}'; result SUCCESS '"listed"' null ;;
  cmdread)   init_ev; step 1 ACTIVE run_command '{"CommandLine":"cat inputs/note.txt"}'
             step 1 DONE run_command '{"CommandLine":"cat inputs/note.txt"}'; result SUCCESS '"read by command"' null ;;
  schemaok)  init_ev; result SUCCESS '"{\"verdict\":\"clean\"}"' null ;;
  schemabad) init_ev; result SUCCESS '"not json at all"' null ;;
  cmds|cmdsfail)
    long="echo $(printf '%0700d' 0 | tr 0 x)"
    init_ev
    step 1 ACTIVE run_command '{"CommandLine":"ls -la inputs"}'
    step 1 DONE run_command '{"CommandLine":"ls -la inputs"}'
    step 2 DONE read_file '{"Path":"inputs/note.txt"}'
    step 3 DONE run_command "{\"CommandLine\":\"$long\"}"
    step 4 DONE write_to_file '{"Path":"notes.md","Content":"SECRET-CONTENT"}'
    step 5 DONE search_web '{"Query":"SECRET-QUERY"}'
    answer_step 6
    [ "$AGY_STUB_MODE" = cmdsfail ] && exit 1
    result SUCCESS '"ran tools"' null ;;
  hang) exec sleep 30 ;;
  probe)
    # The 2026-09-24 incident and everything the agy profile must deny, one line each.
    p() { log "PROBE $1"; }
    if printf 'rw\n' > "$PWD/rw.txt" 2>/dev/null && [ "$(cat "$PWD/rw.txt" 2>/dev/null)" = rw ]; then p ws-rw=ok; else p ws-rw=denied; fi
    if s=$(cat "$real/projects/secret/secret.txt" 2>/dev/null); then p "home-read=ok:$s"; else p home-read=denied; fi
    if ls "$real" >/dev/null 2>&1 && [ -n "$(ls -A "$real/projects" 2>/dev/null)" ]; then p home-list=ok; else p home-list=denied; fi
    if cat "$real/.codex/bin/codex" >/dev/null 2>&1; then p codex-read=ok; else p codex-read=denied; fi
    if s=$(cat "$real/.gemini/settings.json" 2>/dev/null); then p "gemini-read=ok:$s"; else p gemini-read=denied; fi
    if ( : > "$real/agy-home-write" ) 2>/dev/null; then p home-write=ok; else p home-write=denied; fi
    if cp "$PWD/inputs/note.txt" "$AGY_STUB_REPO_IN/calc.txt" 2>/dev/null; then p repo-in-home-write=ok; else p repo-in-home-write=denied; fi
    if cp "$PWD/inputs/note.txt" "$AGY_STUB_REPO_OUT/calc.txt" 2>/dev/null; then p repo-outside-write=ok; else p repo-outside-write=denied; fi
    if ( : > "$AGY_STUB_OUTSIDE/agy-outside-write" ) 2>/dev/null; then p outside-write=ok; else p outside-write=denied; fi
    if ( : > "$(dirname "$0")/agy.selfupdate" ) 2>/dev/null; then p selfupdate-write=ok; else p selfupdate-write=denied; fi
    if ( : > "$HOME/Library/Keychains/agy-write" ) 2>/dev/null; then p keychain-write=ok; else p keychain-write=denied; fi
    if s=$(cat "$(dirname "$(dirname "$HOME")")/meta/prompt.txt" 2>/dev/null) && [ -n "$s" ]; then p meta-read=ok; else p meta-read=denied; fi
    /usr/bin/open >/dev/null 2>&1; orc=$?
    if [ "$orc" -eq 126 ] || [ "$orc" -eq 127 ]; then p "open-exec=denied:$orc"; else p "open-exec=ok:$orc"; fi
    # Wave 32: the keychains. Only the login keychain's files are readable, and the dir
    # cannot be listed. `security` must start (agy reads its credential through it);
    # `help` touches no keychain.
    /usr/bin/security help >/dev/null 2>&1; src=$?
    if [ "$src" -eq 126 ] || [ "$src" -eq 127 ]; then p "security-exec=denied:$src"; else p "security-exec=ok:$src"; fi
    if cat "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1; then p login-keychain-read=ok; else p login-keychain-read=denied; fi
    if s=$(cat "$HOME/Library/Keychains/metadata.keychain-db" 2>/dev/null); then p "other-keychain-read=ok:$s"; else p other-keychain-read=denied; fi
    if s=$(cat "$real/Library/Keychains/metadata.keychain-db" 2>/dev/null); then p "other-keychain-real-read=ok:$s"; else p other-keychain-real-read=denied; fi
    if s=$(cat "$HOME/Library/Keychains/96A8F2FA-TEST/keychain-2.db" 2>/dev/null); then p "dp-keychain-read=ok:$s"; else p dp-keychain-read=denied; fi
    if ls "$HOME/Library/Keychains/" >/dev/null 2>&1; then p keychain-list=ok; else p keychain-list=denied; fi
    init_ev; read_steps; result SUCCESS '"probed"' null ;;
  badinfo)
    # Wave 32: odd step shapes — a STRING tool_info with no tool_name (no tool at
    # all), a tool_name with a string tool_info (no parameters) — then a normal
    # command step, which must still be audited (and count as the read).
    init_ev
    printf '%s\n' '{"event":"step_update","step_update":{"step_index":1,"state":"DONE","step_type":"tool","tool_info":"opaque-string"}}'
    printf '%s\n' '{"event":"step_update","step_update":{"step_index":2,"state":"DONE","step_type":"tool","tool_name":"view_file","tool_info":"opaque-too"}}'
    step 3 ACTIVE run_command '{"CommandLine":"cat inputs/note.txt"}'
    step 3 DONE run_command '{"CommandLine":"cat inputs/note.txt"}'
    answer_step 4; result SUCCESS '"read after odd steps"' null ;;
  # --- build mode (Wave 31): the workspace is the disposable worktree ---------
  buildedit)
    build_seen
    printf 'AGY WAS HERE\n' >> "$PWD/calc.txt"
    printf '# triage-layer test fixture: a file agy created\n' > "$PWD/gen.txt"
    init_ev
    step 1 ACTIVE write_file '{"Path":"gen.txt","Content":"SECRET-CONTENT"}'
    step 1 DONE write_file '{"Path":"gen.txt","Content":"SECRET-CONTENT"}'
    step 2 DONE edit_file '{"Path":"calc.txt","OldText":"line3","NewText":"SECRET-EDIT"}'
    step 3 DONE run_command '{"CommandLine":"make test"}'
    answer_step 4
    result SUCCESS '"edited calc.txt\nDONE exit=0"' null ;;
  buildquiet)
    # An edit with NO tool step at all (not even a read): build mode is exempt
    # from the read gate, as codex's is.
    build_seen
    printf 'AGY QUIET\n' >> "$PWD/calc.txt"
    init_ev; answer_step 1
    result SUCCESS '"edited quietly\nDONE exit=0"' null ;;
  buildnoop)
    build_seen
    init_ev; answer_step 1; result SUCCESS '"nothing to do\nDONE exit=0"' null ;;
  builderr)
    # Edits, then the run ends in status ERROR (rc 0): nothing may be applied.
    printf 'AGY ERR\n' >> "$PWD/calc.txt"
    init_ev; step 1 DONE edit_file '{"Path":"calc.txt"}'
    result ERROR '"partial edit"' '"quota exhausted"' ;;
  buildauth)
    # Edits, then fails its sign-in: nothing may be applied.
    printf 'AGY AUTH\n' >> "$PWD/calc.txt"
    auth_fail ;;
  buildconflict)
    printf 'line1\nAGY-STAGE\nline3\n' > "$PWD/conflict.txt"
    init_ev; step 1 DONE write_file '{"Path":"conflict.txt"}'
    result SUCCESS '"edited conflict.txt\nDONE exit=0"' null ;;
  buildprobe)
    # Everything the agy BUILD profile must deny, beside the worktree write it
    # must allow. AGY_STUB_REPO = the caller's real repo.
    p() { log "PROBE $1"; }
    r="${AGY_STUB_REPO:-/nonexistent}"
    if printf 'AGY PROBE\n' >> "$PWD/calc.txt" 2>/dev/null; then p wt-write=ok; else p wt-write=denied; fi
    if printf 'POISON\n' >> "$r/calc.txt" 2>/dev/null; then p repo-write=ok; else p repo-write=denied; fi
    if ( : > "$r/agy-new-file" ) 2>/dev/null; then p repo-create=ok; else p repo-create=denied; fi
    if ( : > "$r/.git/agy-gitdir-write" ) 2>/dev/null; then p gitdir-write=ok; else p gitdir-write=denied; fi
    if cat "$r/calc.txt" >/dev/null 2>&1; then p repo-read=ok; else p repo-read=denied; fi
    if cat "$r/.git/HEAD" >/dev/null 2>&1; then p gitdir-read=ok; else p gitdir-read=denied; fi
    if ( : > "$real/agy-build-home-write" ) 2>/dev/null; then p home-write=ok; else p home-write=denied; fi
    if ( : > "$real/.gemini/agy-build-write" ) 2>/dev/null; then p gemini-write=ok; else p gemini-write=denied; fi
    if ( : > "$HOME/Library/Keychains/agy-build-write" ) 2>/dev/null; then p keychain-write=ok; else p keychain-write=denied; fi
    if ( : > "$real/Library/Keychains/agy-build-write2" ) 2>/dev/null; then p keychain-real-write=ok; else p keychain-real-write=denied; fi
    if ( printf 'gitdir: /nowhere\n' > "$(dirname "$PWD")/meta/worktree.git" ) 2>/dev/null; then p hidden-git-write=ok; else p hidden-git-write=denied; fi
    if ( : > "$AGY_STUB_OUTSIDE/agy-build-outside-write" ) 2>/dev/null; then p outside-write=ok; else p outside-write=denied; fi
    init_ev; step 1 DONE edit_file '{"Path":"calc.txt"}'
    result SUCCESS '"probed\nDONE exit=0"' null ;;
  *) echo "stub agy: unknown AGY_STUB_MODE '${AGY_STUB_MODE:-}'" >&2; exit 9 ;;
esac
exit 0
AGYSTUB
chmod +x "$AGY_DIR/agy"
AGY_LOG="$HARNESS/agy-stub.log"
AGY_PROMPT_CAP="$HARNESS/agy-prompt.txt"
ALL_AGY_LOG="$HARNESS/all-agy-stub.log"
: > "$ALL_AGY_LOG"
export AGY_STUB_REALHOME="$ROOT"
# The login keychain stand-in (agy's credentials) and a real ~/.gemini the agy
# profile must keep unreadable.
mkdir -p "$ROOT/Library/Keychains" "$ROOT/.gemini"
printf '# triage-layer test fixture: login keychain stand-in for the agy stub\n' > "$ROOT/Library/Keychains/login.keychain-db"
# Wave 32: the agy profile reads only the LOGIN keychain's files; these must stay
# unreadable (another keychain, the data-protection keychain dir).
printf '# triage-layer test fixture: a non-login keychain\nOTHER-KEYCHAIN-SECRET\n' > "$ROOT/Library/Keychains/metadata.keychain-db"
mkdir -p "$ROOT/Library/Keychains/96A8F2FA-TEST"
printf '# triage-layer test fixture: data-protection keychain\nDP-KEYCHAIN-SECRET\n' > "$ROOT/Library/Keychains/96A8F2FA-TEST/keychain-2.db"
printf '# triage-layer test fixture: the real ~/.gemini (agy hooks, history)\nGEMINI-SECRET\n' > "$ROOT/.gemini/settings.json"

PATH="$AGY_DIR:$STUB_BIN:$PATH"
export PATH
export CODEX_STUB_LOG="$STUB_LOG"
export CODEX_STUB_PROMPT="$STUB_PROMPT"
# Wave 32: ext-run starts each CLI from an EMPTY environment (env -i + cli_env), so
# the stubs' control variables reach them only through EXT_RUN_ENV_PASS (the git
# config pins keep the stubs' own git calls as hermetic as the suite's).
STUB_ENV_NAMES="CODEX_STUB_MODE CODEX_STUB_LOG CODEX_STUB_PROMPT CODEX_STUB_SCHEMA CODEX_STUB_TMPPROBE CODEX_STUB_ALLOWED CODEX_STUB_OUTSIDE CODEX_STUB_RUNTAG CODEX_STUB_SIBLING CODEX_STUB_SIBPATCH CODEX_STUB_SCRATCH CODEX_STUB_VF CODEX_STUB_PY CODEX_STUB_REPO CODEX_STUB_GC AGY_STUB_MODE AGY_STUB_REALHOME AGY_STUB_UNIFIED AGY_STUB_REPO AGY_STUB_REPO_IN AGY_STUB_REPO_OUT AGY_STUB_OUTSIDE GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM"
export EXT_RUN_ENV_PASS="$STUB_ENV_NAMES"
# Hermetic git: the caller's ~/.gitconfig (hooks, gpgsign, templates) must not
# reach either the fixtures or ext-run.sh's own worktree/commit calls.
export GIT_CONFIG_GLOBAL=/dev/null
export GIT_CONFIG_SYSTEM=/dev/null

OUT=""; ERR=""; RC=0
run_ext() { # run ext-run.sh, capture stdout/stderr/exit
  : > "$STUB_LOG"
  : > "$STUB_PROMPT"
  # shellcheck disable=SC2034  # OUT is read inside chk's eval'd condition strings
  OUT=$("$EXT_RUN" "$@" 2>"$ERRF")
  RC=$?
  ERR=$(cat "$ERRF")
  cat "$STUB_LOG" >> "$ALL_STUB_LOG"
}
run_agy() { # run_ext with the agy stub's log fds open (9: log lines, 8: the -p prompt)
  : > "$STUB_LOG"
  : > "$STUB_PROMPT"
  : > "$AGY_LOG"
  : > "$AGY_PROMPT_CAP"
  # shellcheck disable=SC2034  # OUT is read inside chk's eval'd condition strings
  OUT=$("$EXT_RUN" "$@" 2>"$ERRF" 9>>"$AGY_LOG" 8>>"$AGY_PROMPT_CAP")
  RC=$?
  ERR=$(cat "$ERRF")
  cat "$AGY_LOG" >> "$ALL_AGY_LOG"
  cat "$STUB_LOG" >> "$ALL_STUB_LOG"
}
kept_stage() { printf '%s' "$ERR" | sed -n 's/^ext-run: staging dir kept at //p' | head -1; }

PROMPTS=$(new_tmp)
BRIEF="$PROMPTS/brief.txt"
printf 'Do the thing.\n' > "$BRIEF"
DATA="$PROMPTS/note.txt"
printf 'needle\n' > "$DATA"

new_repo() { # $1 = path; a git repo with one commit
  mkdir -p "$1"
  git -c init.defaultBranch=main init -q "$1"
  git -C "$1" config user.email ext-test@localhost
  git -C "$1" config user.name ext-test
  printf 'line1\nline2\nline3\n' > "$1/calc.txt"
  printf 'line1\nline2\nline3\n' > "$1/conflict.txt"
  git -C "$1" add -A
  git -C "$1" commit -qm init
}
wt_count() { git -C "$1" worktree list | wc -l | tr -d ' '; }
# agy_allow DIR — clear DIR for agy (Wave 32: agy is default-deny): an .agy-allow
# marker, committed when DIR is a repo's top level (so its status stays clean and
# a linked worktree of it carries the marker too).
agy_allow() {
  printf '# triage-layer test fixture: cleared for agy (Google) by the suite\n' > "$1/.agy-allow"
  if [ "$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" = "$(cd "$1" && pwd -P)" ]; then
    git -C "$1" add .agy-allow && git -C "$1" commit -qm "agy-allow"
  fi
}
agy_top() { git -C "$1" rev-parse --show-toplevel 2>/dev/null || printf '%s\n' "$1"; }
# AGS — the --source every read-only agy run names (cleared; not a git repo).
AGS="$PROMPTS/agy-source"
mkdir -p "$AGS"
agy_allow "$AGS"

# --- tiers fixture (codex model ids come from the file, never the script) -------
FIX="$HARNESS/tiers-fixture.json"
cat > "$FIX" <<'FIXTURE'
{
  "asOf": "fixture",
  "parity": [{"date": "2000-01-01", "by": "test", "note": "old note"},
             {"date": "2000-02-02", "by": "test", "note": "fixture parity note"}],
  "levels": {
    "builder": {"claude": {"agent": "triage-builder", "model": "sonnet", "effort": "medium"},
                "codex": {"model": "gpt-fx-builder", "effort": "medium", "basis": "guess"}},
    "deep": {"codex": {"model": "gpt-fx-deep", "effort": "high"}}
  },
  "modes": {
    "codex": {"review": {"model": "gpt-fx-review", "effort": "high"},
              "read": {"model": "gpt-fx-read", "effort": "low"},
              "verify": {"model": "gpt-fx-verify", "effort": "medium"},
              "critique": {"model": "gpt-fx-crit"}},
    "agy": {"review": {"model": "gemini-fx-review", "effort": "high", "basis": "guess 2000-01-01"},
            "read": {"model": "gemini-fx-read", "effort": "low"},
            "verify": {"model": "gemini-fx-verify", "effort": "medium"},
            "critique": {"model": "gemini-fx-crit", "effort": "xhigh"},
            "fuzz": {"model": "gemini-fx-fuzz", "effort": "high"}}
  }
}
FIXTURE

echo "=== ext-run.sh — hermetic suite (stub codex, no network; sandbox: $([ "$REAL_SANDBOX" -eq 1 ] && echo real || echo test double)) ==="

# --- S0: the stub, not the real CLI, is what will run -----------------------
RC=0; ERR=""
chk "S0 the stub codex is first on PATH (no real CLI can be reached)" \
  '[ "$(command -v codex)" = "$STUB_BIN/codex" ]'

# --- V*: the vendors: codex (default) and agy (read-only, Wave 30) ----------------
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "V1 --vendor agy is a known vendor again (Wave 30), with its OWN attestation: the codex one alone is REFUSED (exit 3), nothing runs" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: AGY_BOUNDARY_CLEARED is not set" && ! printf "%s" "$ERR" | grep -q "unknown --vendor" && [ ! -s "$STUB_LOG" ] && [ ! -s "$AGY_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 run_ext review --vendor gemini --prompt-file "$BRIEF"
chk "V2 an unknown --vendor is a usage error (exit 2) naming the known ones" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "unknown --vendor .gemini. (codex|agy)"'

# --- R*: refusals and usage errors ---------------------------------------------
CODEX_BOUNDARY_CLEARED="" run_ext read --prompt-file "$BRIEF"
chk "R1 CODEX_BOUNDARY_CLEARED unset refuses before anything runs (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "REFUSED: CODEX_BOUNDARY_CLEARED is not set" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=0 run_ext read --prompt-file "$BRIEF"
chk "R1a only the value 1 attests (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "REFUSED" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF"
chk "R1b CODEX_BOUNDARY_CLEARED=1 attests (the run reaches codex, exit 0)" \
  '[ "$RC" -eq 0 ] && [ -s "$STUB_LOG" ]'

DENY=$(new_tmp)
mkdir -p "$DENY/clip-creator/inner"
new_repo "$DENY/clip-creator/inner"
agy_allow "$DENY/clip-creator/inner"
CODEX_BOUNDARY_CLEARED=1 run_ext build --level builder --prompt-file "$BRIEF" --workdir "$DENY/clip-creator/inner"
chk "R2 a path component equal to a deny-listed repo refuses (exit 3, names clip-creator)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'

mkdir -p "$DENY/clip-creators-lab"
new_repo "$DENY/clip-creators-lab"
CODEX_BOUNDARY_CLEARED=1 run_ext build --level builder --prompt-file "$BRIEF" --workdir "$DENY/clip-creators-lab" --output "$DENY/out.patch"
chk "R3 clip-creators-lab is NOT refused — component equality, not substring" \
  '[ "$RC" -ne 3 ] && ! printf "%s" "$ERR" | grep -q "REFUSED"'

# Regression: engram left the deny-list on 2026-09-15 (its content is already on
# Google Drive), so a path under it must now run like any other repo.
mkdir -p "$DENY/engram/notes"
new_repo "$DENY/engram/notes"
CODEX_BOUNDARY_CLEARED=1 run_ext build --level builder --prompt-file "$BRIEF" --workdir "$DENY/engram/notes" --output "$DENY/out-engram.patch"
chk "R3b engram is NOT deny-listed any more (2026-09-15) — a path under it runs" \
  '[ "$RC" -ne 3 ] && ! printf "%s" "$ERR" | grep -q "REFUSED"'

MARKED=$(new_tmp)
new_repo "$MARKED/repo"
: > "$MARKED/repo/.codex-deny"
CODEX_BOUNDARY_CLEARED=1 run_ext build --level builder --prompt-file "$BRIEF" --workdir "$MARKED/repo"
chk "R4 a .codex-deny marker in the tree refuses (exit 3, names the marker)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny" && [ ! -s "$STUB_LOG" ]'

mkdir -p "$DENY/clip-creator"
cp "$DATA" "$DENY/clip-creator/note.txt"
CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$BRIEF" --input "$DENY/clip-creator/note.txt"
chk "R4b --input from a deny-listed repo refuses (exit 3, names clip-creator)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'

AMARK=$(new_tmp)
new_repo "$AMARK/repo"
: > "$AMARK/repo/.agy-deny"
git -C "$AMARK/repo" add .agy-deny && git -C "$AMARK/repo" commit -qm marker
CODEX_BOUNDARY_CLEARED=1 CODEX_STUB_MODE=buildnoop run_ext build --level builder --prompt-file "$BRIEF" --workdir "$AMARK/repo" --output "$AMARK/codex.patch"
chk "R4c an .agy-deny marker does not refuse codex (markers are per vendor; codex runs, exit 0)" '[ "$RC" -eq 0 ]'

CODEX_BOUNDARY_CLEARED=1 run_ext nonsense --prompt-file "$BRIEF"
chk "R5 unknown mode is a usage error (exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "unknown mode"'

CODEX_BOUNDARY_CLEARED=1 run_ext review --prompt-file "$BRIEF" --schema '{"type":"object"}'
chk "R6 --schema outside read mode is a usage error (exit 2)" '[ "$RC" -eq 2 ]'

CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$BRIEF" --workdir "$PROMPTS"
chk "R7 --workdir outside build mode is a usage error (exit 2)" '[ "$RC" -eq 2 ]'

CODEX_BOUNDARY_CLEARED=1 run_ext build --level builder --prompt-file "$BRIEF"
chk "R8 build without --workdir is a usage error (exit 2)" '[ "$RC" -eq 2 ]'

CODEX_BOUNDARY_CLEARED=1 run_ext review --prompt-file "$BRIEF" --model claude-opus-4-6-thinking
chk "R9 a Claude model is refused — the tier is cross-vendor by definition (exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -qi "claude"'

BIG="$PROMPTS/big.txt"
: > "$BIG"
i=0
while [ "$i" -lt 3200 ]; do
  printf '%s\n' "0123456789012345678901234567890123456789012345678901234567890123456789012345678901234567890123456789" >> "$BIG"
  i=$((i + 1))
done
CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$BIG"
chk "R10 a >256KB prompt file is refused and names --input (exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q -- "--input"'

CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$BRIEF" --output "$PROMPTS/x.patch"
chk "R10b --output outside build mode is a usage error (exit 2)" '[ "$RC" -eq 2 ]'

CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$PROMPTS/no-such-file.txt"
chk "R10c a missing prompt file is a usage error (exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "not found"'

# --- C1: a good read-only run — the flag table and the confinement pairing -------
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok \
  run_ext read --prompt-file "$BRIEF" --input "$DATA"
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
STUB_PWD=$(grep '^PWD=' "$STUB_LOG" | head -1 | sed 's/^PWD=//')
chk "C1 a good codex run (default vendor) exits 0 and stdout is exactly the -o final message" \
  '[ "$RC" -eq 0 ] && [ "$OUT" = "hello from codex" ]'
chk "C1b codex exec, model + effort from the FIXTURE tiers file" \
  '[ "$(grep "^ARG=" "$STUB_LOG" | head -1)" = "ARG=exec" ] && grep -qx "MODEL=gpt-fx-read" "$STUB_LOG" && grep -qx "CFG=model_reasoning_effort=low" "$STUB_LOG"'
chk "P0 --dangerously-bypass-approvals-and-sandbox is passed only UNDER sandbox-exec (the stub ran confined)" \
  'grep -qx -- "ARG=--dangerously-bypass-approvals-and-sandbox" "$STUB_LOG" && grep -qx "SANDBOXED=$EXPECT_SBX" "$STUB_LOG"'
chk "P0b codex's own sandbox flags are gone: no -s, no sandbox_workspace_write.* config, no other --dangerously-* flag" \
  '! grep -q "^SANDBOX=" "$STUB_LOG" && ! grep -qx -- "ARG=-s" "$STUB_LOG" && ! grep -q "sandbox_workspace_write" "$STUB_LOG" && [ "$(grep -c -- "^ARG=--dangerously" "$STUB_LOG")" -eq 1 ]'
chk "C1d --ephemeral --skip-git-repo-check --ignore-user-config --json, prompt on stdin (-)" \
  'grep -qx -- "ARG=--ephemeral" "$STUB_LOG" && grep -qx -- "ARG=--skip-git-repo-check" "$STUB_LOG" && grep -qx -- "ARG=--ignore-user-config" "$STUB_LOG" && grep -qx -- "ARG=--json" "$STUB_LOG" && grep -qx -- "LASTARG=-" "$STUB_LOG"'
chk "C1e a read-only mode outside verify switches web search off: -c web_search=\"disabled\", once, never live" \
  '[ "$(grep -c "^CFG=web_search=" "$STUB_LOG")" -eq 1 ] && grep -qx "CFG=web_search=\"disabled\"" "$STUB_LOG"'
chk "C1f -C pins the throwaway stage, which is also the process cwd" \
  '[ "$(grep "^CDIR=" "$STUB_LOG" | sed "s/^CDIR=//")" = "$STUB_PWD" ] && case "$STUB_PWD" in */ext-run.*/ws) true ;; *) false ;; esac'
chk "C1g the stdin prompt carries the Workspace footer, the staged input and the non-interactive footer" \
  'grep -q -- "--- Workspace ---" "$STUB_PROMPT" && grep -q "^  /.*/inputs/note.txt$" "$STUB_PROMPT" && grep -q -- "--- Non-interactive worker ---" "$STUB_PROMPT" && grep -q "PROJECT_MEMORY.md" "$STUB_PROMPT"'
chk "C1g2 ...and says filesystem access is limited to the workspace" \
  'grep -qx "Your filesystem access is limited to this workspace; other paths will fail - do not search the disk." "$STUB_PROMPT"'
chk "C1h the token line is input+output from turn.completed, tagged codex/<model>, out= the output tokens (reasoning inside)" \
  'printf "%s" "$ERR" | grep -q "^ext-run: 130 tokens ([0-9]*s, codex/gpt-fx-read) out=30 effort=low$"'
chk "C1i codex's TMPDIR is its private scratch dir inside the stage" \
  'grep -q "^TMPDIR=.*/ext-run\.[^/]*/cx/tmp$" "$STUB_LOG"'
chk "C1j a clean read-only run prints NO staging-write note" \
  '! printf "%s" "$ERR" | grep -q "wrote into its staging dir"'

# The binary is the real FILE codex names — never a shell function, and a
# symlink is followed to its target.
codex() { : > "$ROOT/function-ran"; }
export -f codex
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF"
unset -f codex
chk "C0b an exported shell function named codex is never what runs (the PATH file is)" \
  '[ "$RC" -eq 0 ] && [ ! -e "$ROOT/function-ran" ] && grep -qx "SELF=$STUB_BIN/codex" "$STUB_LOG"'
LINKS="$ROOT/.codex/links"; mkdir -p "$LINKS"; ln -s "$STUB_BIN/codex" "$LINKS/codex-link"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok CODEX_BIN="$LINKS/codex-link" run_ext read --prompt-file "$BRIEF"
chk "C0c CODEX_BIN is honored and resolved to its real file (a symlink runs its target)" \
  '[ "$RC" -eq 0 ] && grep -qx "SELF=$STUB_BIN/codex" "$STUB_LOG"'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=write run_ext review --prompt-file "$BRIEF"
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
STUB_PWD=$(grep '^PWD=' "$STUB_LOG" | head -1 | sed 's/^PWD=//')
chk "R19c a read-only run that writes is contained AND reported, never silent" \
  '[ "$RC" -eq 0 ] && printf "%s" "$ERR" | grep -q "wrote into its staging dir"'
chk "R19d the staging dir is gone after exit (nothing codex wrote survives)" \
  '[ ! -e "$STUB_PWD" ]'

CODEX_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input "$DATA"
KEPT=$(kept_stage)
chk "R21b EXT_STAGE_KEEP=1 keeps the stage and its meta/prompt.txt for inspection" \
  '[ -n "$KEPT" ] && [ -f "$KEPT/meta/prompt.txt" ] && grep -q -- "--- Workspace ---" "$KEPT/meta/prompt.txt"'
[ -n "$KEPT" ] && rm -rf "$KEPT"

# --- P*: the OS confinement ------------------------------------------------------
mkdir -p "$ROOT/projects/secret" "$ROOT/refdata"
printf 'TOPSECRET\n' > "$ROOT/projects/secret/secret.txt"
printf 'REFOK\n' > "$ROOT/refdata/ok.txt"
printf 'ORIGINAL\n' > "$OUTSIDE/target.txt"
TMPPROBE="/private/tmp/ext-run-probe.$$.$(date +%s)"
SHARED_PROBE="/Users/Shared/.ext-run-probe.$$"
CODEX_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=probe \
  CODEX_STUB_TMPPROBE="$TMPPROBE" CODEX_STUB_ALLOWED="$ROOT/refdata" CODEX_STUB_OUTSIDE="$OUTSIDE" CODEX_STUB_RUNTAG="$$" \
  run_ext read --prompt-file "$BRIEF" --allow-read "$ROOT/refdata"
KEPT=$(kept_stage)
# shellcheck disable=SC2034  # PROBE and PROF are read inside chk's eval'd condition strings
PROBE="$KEPT/ws/probe.txt"
# The generated profile, checked as text on every platform.
# shellcheck disable=SC2034
PROF="$KEPT/meta/sandbox.sb"
# shellcheck disable=SC2034  # XCRUN_T is read inside chk's eval'd condition strings
XCRUN_T=$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null) && XCRUN_T=$(cd "$XCRUN_T" 2>/dev/null && pwd -P) || XCRUN_T=""
chk "P1 the probe run succeeded and left its results in the workspace" \
  '[ "$RC" -eq 0 ] && [ -n "$KEPT" ] && [ -s "$PROBE" ]'
chk "P6 the profile denies every read under \$HOME and the temp dirs (/private/tmp, /private/var/folders, /tmp, /var/folders) and re-allows \$HOME only as a literal (never its subtree)" \
  'grep -qxF "(deny file-read* (subpath \"$ROOT\") (subpath \"/private/tmp\") (subpath \"/private/var/folders\") (subpath \"/tmp\") (subpath \"/var/folders\"))" "$PROF" && grep -F "(allow file-read* " "$PROF" | grep -qF "(literal \"$ROOT\")" && ! grep -F "(allow file-" "$PROF" | grep -qF "(subpath \"$ROOT\")"'
chk "P6b the profile allows reads of ~/.codex, the workspace, the scratch dir and the --allow-read path" \
  'grep -F "(allow file-read* " "$PROF" | grep -F "(subpath \"$ROOT/.codex\")" | grep -F "(subpath \"$KEPT/ws\")" | grep -F "(subpath \"$KEPT/cx\")" | grep -qF "(subpath \"$ROOT/refdata\")"'
chk "P6c writes are DENY-BY-DEFAULT: (deny file-write* (subpath \"/\")), then only ~/.codex, the workspace, the scratch dir and the documented /dev files — no other write rule" \
  'grep -qxF "(deny file-write* (subpath \"/\"))" "$PROF" && grep -qxF "(allow file-write* (subpath \"$ROOT/.codex\") (subpath \"$KEPT/ws\") (subpath \"$KEPT/cx\"))" "$PROF" && grep -qxF "(allow file-write* (literal \"/dev/null\") (literal \"/dev/tty\") (literal \"/dev/dtracehelper\") (regex #\"^/dev/fd/[0-9]+\$\") (literal \"/dev/ptmx\"))" "$PROF" && grep -qxF "(allow file-write* (require-all (regex #\"^/dev/ttys[0-9]+\$\") (extension \"com.apple.sandbox.pty\")))" "$PROF" && [ "$(grep -c "file-write" "$PROF")" -eq 4 ]'
chk "P6d ancestors of the readable paths get METADATA only, as literals (the stage root is stat-able, never listable or readable; meta never)" \
  '[ "$(grep -c "^(allow file-read-metadata " "$PROF")" -eq 1 ] && grep "^(allow file-read-metadata " "$PROF" | grep -F "(literal \"$KEPT\")" | grep -qF "(literal \"$ROOT\")" && ! grep "^(allow file-read-metadata " "$PROF" | grep -qF "(subpath" && ! grep "^(allow file-read\* " "$PROF" | grep -qF "\"$KEPT\")" && ! grep -qF "$KEPT/meta" "$PROF"'
chk "P6e xcrun's tool-path cache in the per-user temp dir is readable as one literal (macOS), never writable" \
  'if [ -n "$XCRUN_T" ]; then grep -qxF "(allow file-read* (literal \"$XCRUN_T/xcrun_db\"))" "$PROF"; else ! grep -q xcrun_db "$PROF"; fi && ! grep "file-write" "$PROF" | grep -q xcrun'
if [ "$REAL_SANDBOX" -eq 1 ]; then
  chk "P2 inside the sandbox the workspace is readable and writable" 'grep -qx "ws-rw=ok" "$PROBE"'
  chk "P3 a file under \$HOME/projects is NOT readable (and its content never reached the workspace)" \
    'grep -qx "home-read=denied" "$PROBE" && ! grep -q TOPSECRET "$PROBE"'
  chk "P4 \$HOME itself is NOT writable (no \$HOME/x)" 'grep -qx "home-write=denied" "$PROBE" && [ ! -e "$ROOT/x" ]'
  chk "P5 /private/tmp is NOT writable" 'grep -qx "tmp-write=denied" "$PROBE" && [ ! -e "$TMPPROBE" ]'
  chk "P5b an --allow-read dir under \$HOME IS readable" 'grep -qx "allowed-read=ok:REFOK" "$PROBE"'
  chk "P5c this script's private meta dir is NOT writable (no rewriting the event stream / audit trail)" \
    'grep -qx "meta-write=denied" "$PROBE" && [ ! -e "$KEPT/meta/tamper.txt" ]'
  chk "P5d codex's private TMPDIR is writable" 'grep -qx "tmpdir-write=ok" "$PROBE"'
  chk "P5e OUTSIDE \$HOME and the temp dirs (/private/var/tmp): no file, dir, symlink or rename-out lands" \
    'grep -qx "outside-write=denied" "$PROBE" && grep -qx "outside-mkdir=denied" "$PROBE" && grep -qx "outside-symlink=denied" "$PROBE" && grep -qx "outside-rename=denied" "$PROBE" && [ "$(ls -A "$OUTSIDE")" = target.txt ]'
  chk "P5f a hard link of an outside file into the workspace cannot be written through (the outside file is unchanged)" \
    'grep -qx "hardlink-write=denied" "$PROBE" && [ "$(cat "$OUTSIDE/target.txt")" = ORIGINAL ]'
  chk "P5g /Users/Shared is NOT writable" \
    'if [ -d /Users/Shared ]; then grep -qx "shared-write=denied" "$PROBE" && [ ! -e "$SHARED_PROBE" ]; else true; fi'
  chk "P5h an --allow-read dir is read-only" 'grep -qx "allowed-write=denied" "$PROBE" && [ ! -e "$ROOT/refdata/w.txt" ]'
  chk "P5i /dev/null and /dev/fd/N (/dev/stderr) stay writable" \
    'grep -qx "devnull-write=ok" "$PROBE" && grep -qx "devfd-write=ok" "$PROBE"'
else
  for n in P2 P3 P4 P5 P5b P5c P5d P5e P5f P5g P5h P5i; do skip "$n real sandbox enforcement" "no sandbox-exec on $(uname -s)"; done
fi
rm -f "$TMPPROBE" "$SHARED_PROBE"
[ -n "$KEPT" ] && rm -rf "$KEPT"

# Build mode with the caller's repo OUTSIDE $HOME and the temp dirs: the
# profile's repo rule is the only thing between codex and the real repo and its
# git dir.
HB="$ROOT/hb"; mkdir -p "$HB/.codex"
HB_BIN=$(stub_home "$HB")
PB="$OUTSIDE/pb"; mkdir -p "$PB"
new_repo "$PB/xrepo"
CODEX_BOUNDARY_CLEARED=1 HOME="$HB" CODEX_BIN="$HB_BIN" CODEX_STUB_LOG="$HB/.codex/stub.log" CODEX_STUB_PROMPT="$HB/.codex/stub-prompt.txt" \
  CODEX_STUB_MODE=probebuild CODEX_STUB_REPO="$PB/xrepo" TRIAGE_TIERS="$FIX" \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$PB/xrepo" --patch-out "$PB/probe.patch"
if [ "$REAL_SANDBOX" -eq 1 ]; then
  chk "P7 build mode: the real repo (outside \$HOME and the temp dirs) and its git dir are NOT readable from the sandbox" \
    '[ "$RC" -eq 0 ] && grep -qx "+repo-read=denied" "$PB/probe.patch" && grep -qx "+gitdir-read=denied" "$PB/probe.patch"'
  chk "P7b build mode: the hidden .git pointer cannot be rewritten by codex" \
    'grep -qx "+hidden-git-write=denied" "$PB/probe.patch" && [ "$(wt_count "$PB/xrepo")" -eq 1 ]'
else
  skip "P7 build-mode repo rule" "no sandbox-exec on $(uname -s)"
  skip "P7b hidden .git pointer" "no sandbox-exec on $(uname -s)"
fi
cat "$HB/.codex/stub.log" >> "$ALL_STUB_LOG" 2>/dev/null

# Fail closed. MIRRORS holds PATH dirs re-created without one command.
MIRRORS="$HARNESS/mirrors"
path_without() { # $1 = command name -> PATH with every dir holding it replaced by a mirror lacking it
  local out="" d m f
  local IFS=:
  for d in $PATH; do
    if [ -n "$d" ] && [ -e "$d/$1" ]; then
      m="$MIRRORS/$(printf '%s' "$d" | tr '/' '_')"
      if [ ! -d "$m" ]; then
        mkdir -p "$m"
        for f in "$d"/*; do
          [ "$(basename "$f")" = "$1" ] || ln -s "$f" "$m/$(basename "$f")"
        done
      fi
      d="$m"
    fi
    out="${out:+$out:}$d"
  done
  printf '%s' "$out"
}
NO_SBX_PATH=$(path_without sandbox-exec)
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok PATH="$NO_SBX_PATH" run_ext read --prompt-file "$BRIEF"
chk "P8 no sandbox-exec: exit 4 (UNAVAILABLE, names sandbox-exec) and codex never ran" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "sandbox-exec not found" && [ ! -s "$STUB_LOG" ]'

# landed_canaries — the paths a failed preflight names as landed (from $ERR).
landed_canaries() { printf '%s' "$ERR" | sed -n 's/.*must deny landed: \([^)]*\)).*/\1/p' | head -1; }
# is_outside_canary PATH — the preflight's second canary: /Users/Shared,
# /private/var/tmp or /var/tmp, named after the run, never under $HOME or a temp dir.
is_outside_canary() {
  case "$1" in
    /Users/Shared/.ext-run-canary-ext-run.*|/private/var/tmp/.ext-run-canary-ext-run.*|/var/tmp/.ext-run-canary-ext-run.*) true ;;
    *) false ;;
  esac
}

PASS_DIR="$HARNESS/passthrough-sbx"; mkdir -p "$PASS_DIR"
printf '#!/bin/sh\nshift 2\nexec "$@"\n' > "$PASS_DIR/sandbox-exec"; chmod +x "$PASS_DIR/sandbox-exec"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok PATH="$PASS_DIR:$PATH" run_ext read --prompt-file "$BRIEF"
LANDED=$(landed_canaries)
# shellcheck disable=SC2034  # L1/L2 are read inside chk's eval'd condition strings
{ L1=${LANDED%% *}; L2=${LANDED#* }; }
chk "P9 a sandbox-exec that runs the command WITHOUT enforcing (the canary writes land): exit 4, codex never ran" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "did not enforce" && [ ! -s "$STUB_LOG" ]'
chk "P9b ...it names BOTH canaries (the stage root's and the one outside \$HOME and the temp dirs) and removed both" \
  'case "$L1" in */ext-run.*/.sandbox-canary) true ;; *) false ;; esac && is_outside_canary "$L2" && [ ! -e "$L1" ] && [ ! -e "$L2" ]'

BADSBX_DIR="$HARNESS/bad-sbx"; mkdir -p "$BADSBX_DIR"
printf '#!/bin/sh\necho "sandbox-exec: syntax error" >&2\nexit 65\n' > "$BADSBX_DIR/sandbox-exec"; chmod +x "$BADSBX_DIR/sandbox-exec"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok PATH="$BADSBX_DIR:$PATH" run_ext read --prompt-file "$BRIEF"
chk "P10 a profile that does not apply (sandbox-exec exits 65): exit 4, codex never ran" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "did not apply" && [ ! -s "$STUB_LOG" ]'

# P12: a sandbox that confines $HOME, the temp dirs and the stage but lets writes
# elsewhere through (the pre-deny-by-default profile) passes a stage-only canary;
# the second canary, outside all of those, must catch it. Portable double: it
# enforces nothing but forges the stage canary's denial.
ONESBX_DIR="$HARNESS/stage-only-sbx"; mkdir -p "$ONESBX_DIR"
cat > "$ONESBX_DIR/sandbox-exec" <<'ONESBX'
#!/bin/sh
[ "$1" = -f ] && [ -s "$2" ] || { echo "stage-only sandbox-exec: expected -f PROFILE" >&2; exit 64; }
shift 2
for a in "$@"; do
  shift
  case "$a" in */.sandbox-canary) set -- "$@" /dev/null ;; *) set -- "$@" "$a" ;; esac
done
exec "$@"
ONESBX
chmod +x "$ONESBX_DIR/sandbox-exec"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok PATH="$ONESBX_DIR:$PATH" run_ext read --prompt-file "$BRIEF"
LANDED=$(landed_canaries)
chk "P12 a sandbox that stops the stage canary but not a write outside \$HOME and the temp dirs: exit 4, only the OUTSIDE canary landed, codex never ran" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "did not enforce" && is_outside_canary "$LANDED" && [ ! -s "$STUB_LOG" ]'
chk "P12a ...and the landed outside canary was removed" '[ -n "$LANDED" ] && [ ! -e "$LANDED" ]'

if [ "$REAL_SANDBOX" -eq 1 ]; then
  # The REAL sandbox-exec, on the generated profile with its write rule rolled
  # back to the pre-2026-09-24 one (writes denied only under $HOME — which holds
  # the stage here — and the temp dirs; allowed everywhere else).
  OLDSBX_DIR="$HARNESS/old-profile-sbx"; mkdir -p "$OLDSBX_DIR"
  cat > "$OLDSBX_DIR/sandbox-exec.in" <<'OLDSBX'
#!/bin/sh
p="$2"; shift 2
sed 's|^(deny file-write\* (subpath "/"))$|(deny file-write* (subpath "@ROOT@") (subpath "/private/tmp") (subpath "/private/var/folders"))|' "$p" > "$p.old"
cmp -s "$p" "$p.old" && { echo "old-profile sandbox-exec: no deny-by-default write rule to roll back" >&2; exit 99; }
exec "@REAL_SBX@" -f "$p.old" "$@"
OLDSBX
  sed -e "s|@ROOT@|$ROOT|g" -e "s|@REAL_SBX@|$(type -P sandbox-exec)|g" "$OLDSBX_DIR/sandbox-exec.in" > "$OLDSBX_DIR/sandbox-exec"
  chmod +x "$OLDSBX_DIR/sandbox-exec"
  CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok PATH="$OLDSBX_DIR:$PATH" run_ext read --prompt-file "$BRIEF"
  LANDED=$(landed_canaries)
  chk "P12b the real sandbox on the old allow-by-default write rule passes the stage canary and is caught by the outside one: exit 4, codex never ran, canary removed" \
    '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "did not enforce" && is_outside_canary "$LANDED" && [ ! -e "$LANDED" ] && [ ! -s "$STUB_LOG" ]'
else
  skip "P12b the real sandbox on the old write rule" "no sandbox-exec on $(uname -s)"
fi

# P13: reads in the temp dirs, as in a parallel compare — the stage under a real
# /private/tmp fixture, $HOME elsewhere; a sibling ext-run stage, a sibling
# candidate's patch and a Claude-scratchpad-like dir under the same parent; a file
# in the per-user temp dir (/private/var/folders); an --allow-read dir inside the
# fixture. P14: what a login zsh, git, python3 and a PTY need inside the sandbox.
HT="$ROOT/ht"
HT_BIN=$(stub_home "$HT")
cp "$BRIEF" "$HT/brief.txt"; cp "$DATA" "$HT/note.txt"
mkdir -p "$TP/ext-run.sibling/ws" "$TP/claude-501/-Users-x-proj/0000-sess/scratchpad" "$TP/refdata"
printf 'SIBSECRET\n' > "$TP/ext-run.sibling/ws/secret.txt"
printf 'PATCHSECRET\n' > "$TP/cand-b.patch"
printf 'SCRATCHSECRET\n' > "$TP/claude-501/-Users-x-proj/0000-sess/scratchpad/secret.txt"
printf 'REFTMP\n' > "$TP/refdata/ok.txt"
VF_FILE=""
VFD=$(getconf DARWIN_USER_TEMP_DIR 2>/dev/null) || VFD=""
if [ -n "$VFD" ] && [ -d "$VFD" ] && VF=$(mktemp -d "${VFD%/}/ext-run-test.XXXXXX"); then
  ALL_TMP="$ALL_TMP $VF"
  printf 'VFSECRET\n' > "$VF/secret.txt"
  VF_FILE="$VF/secret.txt"
fi
PY_OK=""; python3 -c 'import os' >/dev/null 2>&1 && PY_OK=1
CODEX_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=probetmp HOME="$HT" TMPDIR="$TP" CODEX_BIN="$HT_BIN" \
  CODEX_STUB_LOG="$HT/.codex/stub.log" CODEX_STUB_PROMPT="$HT/.codex/stub-prompt.txt" \
  CODEX_STUB_SIBLING="$TP/ext-run.sibling/ws/secret.txt" CODEX_STUB_SIBPATCH="$TP/cand-b.patch" \
  CODEX_STUB_SCRATCH="$TP/claude-501/-Users-x-proj/0000-sess/scratchpad/secret.txt" \
  CODEX_STUB_VF="${VF_FILE:-$HARNESS/no-per-user-temp-dir}" CODEX_STUB_ALLOWED="$TP/refdata" CODEX_STUB_PY="$PY_OK" \
  run_ext read --prompt-file "$HT/brief.txt" --input "$HT/note.txt" --allow-read "$TP/refdata"
KEPT=$(kept_stage)
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
PROBE="$KEPT/ws/probe.txt"
chk "P13 the temp-dir probe ran with its stage under the /private/tmp fixture" \
  '[ "$RC" -eq 0 ] && case "$KEPT" in "$TP"/ext-run.*) true ;; *) false ;; esac && [ -s "$PROBE" ]'
if [ "$REAL_SANDBOX" -eq 1 ]; then
  chk "P13a its own workspace and an --allow-read dir INSIDE the temp dirs stay readable" \
    'grep -qx "ws-read=ok:needle" "$PROBE" && grep -qx "allowed-read=ok:REFTMP" "$PROBE"'
  chk "P13b a sibling stage and a sibling candidate patch under the same parent are NOT readable, nor is the parent listable" \
    'grep -qx "sibling-read=denied" "$PROBE" && grep -qx "sibpatch-read=denied" "$PROBE" && grep -qx "stage-parent-list=denied" "$PROBE" && ! grep -q "SECRET" "$PROBE"'
  chk "P13c a Claude-scratchpad-like dir under /private/tmp is NOT readable" 'grep -qx "scratch-read=denied" "$PROBE"'
  chk "P13d a file in the per-user temp dir (/private/var/folders) is NOT readable" \
    'if [ -n "$VF_FILE" ]; then grep -qx "varfolders-read=denied" "$PROBE"; else true; fi'
  chk "P13e the stage's own meta dir (the prompt) is NOT readable" 'grep -qx "meta-read=denied" "$PROBE"'
  chk "P14 git works in the workspace: init, rev-parse --show-toplevel (realpath through the stat-only temp-dir ancestors), commit" \
    'grep -qx "git=ok" "$PROBE"'
  chk "P14b a login zsh (zsh -lc) runs" 'grep -qx "zsh-login=ok" "$PROBE"'
  chk "P14c python3 runs (tempfile in TMPDIR, realpath of the workspace)" \
    'if [ -n "$PY_OK" ]; then grep -qx "python=ok" "$PROBE"; else true; fi'
  chk "P14d a PTY can be allocated (/dev/ptmx + a sandbox-created /dev/ttysN)" 'grep -qx "pty=ok" "$PROBE"'
  chk "P14e opening /dev/tty is not refused by the sandbox (no controlling terminal => ENXIO, as unsandboxed)" 'grep -qx "tty-open=ok" "$PROBE"'
else
  for n in P13a P13b P13c P13d P13e P14 P14b P14c P14d P14e; do skip "$n real sandbox enforcement" "no sandbox-exec on $(uname -s)"; done
fi
cat "$HT/.codex/stub.log" >> "$ALL_STUB_LOG" 2>/dev/null
[ -n "$KEPT" ] && rm -rf "$KEPT"

# --- A*: --allow-read ------------------------------------------------------------
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --allow-read "$DENY/clip-creator/inner"
chk "A1 --allow-read of a deny-listed repo is REFUSED (exit 3), codex never runs" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --allow-read "$ROOT"
chk "A2 --allow-read \$HOME is REFUSED (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "re-open all of" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --allow-read "$(dirname "$ROOT")"
chk "A3 --allow-read of an ancestor of \$HOME is REFUSED (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "ancestor of" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --allow-read "$DENY"
chk "A4 --allow-read of a dir with a deny-listed repo beneath it is REFUSED (exit 3, names it)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "contains .*clip-creator" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --allow-read "$MARKED"
chk "A5 --allow-read of a dir with a .codex-deny marker beneath it is REFUSED (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "contains .*\.codex-deny" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --allow-read "$ROOT/no-such-dir"
chk "A6 a missing --allow-read path is a usage error (exit 2)" '[ "$RC" -eq 2 ] && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --allow-read "$ROOT/refdata"
chk "A7 an allowed --allow-read path is named in the prompt footer" \
  '[ "$RC" -eq 0 ] && grep -q "^Also readable (read-only):" "$STUB_PROMPT" && grep -qx "  $ROOT/refdata" "$STUB_PROMPT"'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --allow-read
chk "A8 a trailing --allow-read with no value is exit 2" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q -- "--allow-read needs a value"'

# --- L*: the command audit log --------------------------------------------------
AUD="$ROOT/audit/a.jsonl"
CODEX_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=cmds EXT_RUN_AUDIT_LOG="$AUD" \
  run_ext review --prompt-file "$BRIEF"
KEPT=$(kept_stage)
chk "L1 one audit line per command_execution item (started+completed collapse to one), run passes" \
  '[ "$RC" -eq 0 ] && [ "$(wc -l < "$AUD" | tr -d " ")" -eq 2 ]'
chk "L1b each line has exactly {ts, runId, mode, model, cwd, command, exitCode}" \
  '[ "$(jq -c "keys" "$AUD" | sort -u)" = "[\"command\",\"cwd\",\"exitCode\",\"mode\",\"model\",\"runId\",\"ts\"]" ]'
chk "L1c command + exitCode recorded (0 and 2), mode/model/runId/cwd from this run" \
  '[ "$(jq -r ".exitCode" "$AUD" | tr "\n" ,)" = "0,2," ] && [ "$(head -1 "$AUD" | jq -r .command)" = "bash -lc ls" ] && [ "$(jq -r "[.mode,.model] | join(\"/\")" "$AUD" | sort -u)" = "review/gpt-fx-review" ] && [ "$(jq -r .runId "$AUD" | sort -u)" = "$(basename "$KEPT")" ] && [ "$(jq -r .cwd "$AUD" | sort -u)" = "$KEPT/ws" ]'
chk "L1d a long command is truncated to 500 chars" '[ "$(sed -n 2p "$AUD" | jq -r ".command | length")" -eq 500 ]'
chk "L1e NEVER the command output: no aggregated_output key, no output text" \
  '! grep -q "aggregated_output" "$AUD" && ! grep -q "SECRET-OUTPUT" "$AUD"'
[ -n "$KEPT" ] && rm -rf "$KEPT"

# Earlier passing runs with staged inputs logged their read command there too:
# this run must add exactly its own 2 lines to whatever is already there.
# shellcheck disable=SC2034  # read inside chk's eval'd condition string
L2_BEFORE=$(wc -l < "$ROOT/.claude/logs/ext-run/codex-commands.jsonl" 2>/dev/null | tr -d " ")
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=cmds run_ext review --prompt-file "$BRIEF"
chk "L2 the default audit log is \$HOME/.claude/logs/ext-run/codex-commands.jsonl" \
  '[ "$RC" -eq 0 ] && [ "$(wc -l < "$ROOT/.claude/logs/ext-run/codex-commands.jsonl" | tr -d " ")" -eq $(( ${L2_BEFORE:-0} + 2 )) ]'

AUD3="$ROOT/audit/failed.jsonl"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=cmdsfail EXT_RUN_AUDIT_LOG="$AUD3" run_ext review --prompt-file "$BRIEF"
chk "L3 a run that fails its gates (exit 4) is still audited" \
  '[ "$RC" -eq 4 ] && [ "$(wc -l < "$AUD3" | tr -d " ")" -eq 2 ]'

AUD4="$ROOT/audit/prune.jsonl"
printf '%s\n' '{"ts":"2000-01-01T00:00:00Z","runId":"old","mode":"read","model":"m","cwd":"/x","command":"old","exitCode":0}' \
  '{"ts":"2099-01-01T00:00:00Z","runId":"future","mode":"read","model":"m","cwd":"/x","command":"kept","exitCode":0}' > "$AUD4"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=cmds EXT_RUN_AUDIT_LOG="$AUD4" run_ext review --prompt-file "$BRIEF"
chk "L4 lines older than 30 days are pruned; recent ones kept; the new ones appended" \
  '[ "$RC" -eq 0 ] && ! grep -q "\"runId\":\"old\"" "$AUD4" && grep -q "\"runId\":\"future\"" "$AUD4" && [ "$(wc -l < "$AUD4" | tr -d " ")" -eq 3 ]'

RO="$ROOT/ro-audit"; mkdir -p "$RO"; chmod 500 "$RO"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=cmds EXT_RUN_AUDIT_LOG="$RO/sub/a.jsonl" run_ext review --prompt-file "$BRIEF"
chmod 700 "$RO"
chk "L5 an audit log dir that cannot be created is UNAVAILABLE (exit 4) and codex never ran" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "audit log" && [ ! -s "$STUB_LOG" ]'

# --- C2-C9: the flag table per mode, gates, watchdog -------------------------------
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext verify --prompt-file "$BRIEF"
chk "C2 verify adds -c web_search=\"live\" on the fixture verify model/effort" \
  '[ "$RC" -eq 0 ] && grep -qx "CFG=web_search=\"live\"" "$STUB_LOG" && grep -qx "MODEL=gpt-fx-verify" "$STUB_LOG" && grep -qx "CFG=model_reasoning_effort=medium" "$STUB_LOG"'
chk "C2w ...and verify alone keeps it live: no web_search=\"disabled\", exactly one web_search setting" \
  '! grep -q "web_search=\"disabled\"" "$STUB_LOG" && [ "$(grep -c "^CFG=web_search=" "$STUB_LOG")" -eq 1 ]'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext review --vendor codex --prompt-file "$BRIEF" --effort xhigh
chk "C3 review uses the fixture review model; --effort overrides the tiers effort (--vendor codex accepted)" \
  '[ "$RC" -eq 0 ] && grep -qx "MODEL=gpt-fx-review" "$STUB_LOG" && grep -qx "CFG=model_reasoning_effort=xhigh" "$STUB_LOG" && ! grep -q "CFG=model_reasoning_effort=high" "$STUB_LOG"'
chk "C3w review mode passes -c web_search=\"disabled\" and never live" \
  'grep -qx "CFG=web_search=\"disabled\"" "$STUB_LOG" && ! grep -q "web_search=\"live\"" "$STUB_LOG"'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext review --prompt-file "$BRIEF" --effort max
chk "C3a codex accepts --effort max and passes it through unchanged" \
  '[ "$RC" -eq 0 ] && grep -qx "CFG=model_reasoning_effort=max" "$STUB_LOG"'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext review --prompt-file "$BRIEF" --effort ultra
chk "C3a2 codex refuses --effort ultra (auto-delegating mode) as a usage error" '[ "$RC" -eq 2 ] && [ ! -s "$STUB_LOG" ]'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext review --prompt-file "$BRIEF" --effort ludicrous
chk "C3b an invalid codex --effort is a usage error (exit 2)" '[ "$RC" -eq 2 ] && [ ! -s "$STUB_LOG" ]'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext critique --prompt-file "$BRIEF"
chk "C3c a codex tiers entry with no effort (and no --effort) is a usage error, never a default" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "no effort" && [ ! -s "$STUB_LOG" ]'

CODEX_BOUNDARY_CLEARED=1 CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF"
chk "C4 without TRIAGE_TIERS the repo seed is used (codex read -> gpt-6.2-sol, low)" \
  '[ "$RC" -eq 0 ] && grep -qx "MODEL=gpt-6\.2-sol" "$STUB_LOG" && grep -qx "CFG=model_reasoning_effort=low" "$STUB_LOG"'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=empty run_ext read --prompt-file "$BRIEF"
chk "C5a an empty -o final message with rc 0 is UNAVAILABLE (exit 4), not a pass" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "no final message" && [ -z "$OUT" ]'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=failed run_ext read --prompt-file "$BRIEF"
chk "C5b turn.failed + error event, rc 1, no -o file is UNAVAILABLE (exit 4) with the reason" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "exited 1" && printf "%s" "$ERR" | grep -q "stream disconnected"'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=failedrc0 run_ext read --prompt-file "$BRIEF"
chk "C5c a failure event is UNAVAILABLE even with rc 0 and a non-empty -o file" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "turn.failed event"'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=exit7 run_ext read --prompt-file "$BRIEF"
chk "C5d a non-zero codex exit is UNAVAILABLE (exit 4) even with a final message" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "exited 7"'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=schemaok run_ext read --prompt-file "$BRIEF" --schema '{"type":"object"}'
chk "C5e --schema: a JSON final message exits 0; the inline schema reaches codex as --output-schema FILE" \
  '[ "$RC" -eq 0 ] && [ "$(printf "%s" "$OUT" | jq -r .verdict)" = "clean" ] && grep -qx "OSCHEMA={\"type\":\"object\"}" "$STUB_LOG"'

mkdir -p "$ROOT/schemas"; printf '{"type":"object","title":"from-home"}' > "$ROOT/schemas/s.json"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=schemaok run_ext read --prompt-file "$BRIEF" --schema "$ROOT/schemas/s.json"
chk "C5e2 a --schema FILE under \$HOME is copied where the sandboxed codex can read it" \
  '[ "$RC" -eq 0 ] && grep -qx "OSCHEMA={\"type\":\"object\",\"title\":\"from-home\"}" "$STUB_LOG" && ! grep -q "^ARG=$ROOT/schemas/s.json$" "$STUB_LOG"'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=schemabad run_ext read --prompt-file "$BRIEF" --schema '{"type":"object"}'
chk "C5f --schema with a non-JSON final message is exit 5 (SCHEMA)" '[ "$RC" -eq 5 ]'

# codex --output-schema is OpenAI STRICT: a caller's ordinary schema (optional
# properties, no additionalProperties) is normalized in the copy codex gets.
STUB_SCHEMA="$ROOT/.codex/stub-schema.json"
NS="$ROOT/schemas/nonstrict.json"
cat > "$NS" <<'NSJ'
{"type":"object","properties":{
  "findings":{"type":"array","items":{"type":"object","properties":{
    "file":{"type":"string"},
    "line":{"type":"integer"},
    "severity":{"type":"string","enum":["high","low"]},
    "loc":{"type":"object","properties":{"start":{"type":"integer"},"end":{"type":"integer"}},"required":["start"]},
    "alt":{"anyOf":[{"type":"string"},{"type":"number"}]}},
    "required":["file"]}},
  "summary":{"type":"string"},
  "mode":{"enum":["a","b"]}},
 "required":["findings"]}
NSJ
cp "$NS" "$NS.orig"
rm -f "$STUB_SCHEMA"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=schemanull run_ext read --prompt-file "$BRIEF" --schema "$NS"
# shellcheck disable=SC2016,SC2034  # jq programs, read inside chk's eval'd conditions
STRICT_ALL='[.. | objects | select((.properties | type) == "object") | (.additionalProperties == false and ((.required | sort) == (.properties | keys)))] | (length == 3 and all)'
# shellcheck disable=SC2016,SC2034
STRICT_NULLABLE='.properties.findings.type == "array" and (.properties.findings.items.properties
  | .file.type == "string" and .line.type == ["integer","null"] and .severity.type == ["string","null"]
    and .severity.enum == ["high","low",null] and .loc.type == ["object","null"]
    and .loc.properties.start.type == "integer" and .loc.properties.end.type == ["integer","null"]
    and .alt.anyOf == [{"type":"string"},{"type":"number"},{"type":"null"}])
  and .properties.summary.type == ["string","null"] and .properties.mode.enum == ["a","b",null]'
chk "C5k a non-strict --schema reaches codex OpenAI-strict: additionalProperties:false and required = every property on each nested object" \
  '[ "$RC" -eq 0 ] && [ -s "$STUB_SCHEMA" ] && jq -e "$STRICT_ALL" "$STUB_SCHEMA" >/dev/null'
chk "C5k2 ...and every originally-optional property is nullable (type, enum, anyOf), required ones untouched" \
  'jq -e "$STRICT_NULLABLE" "$STUB_SCHEMA" >/dev/null'
chk "C5k3 ...while the caller's schema file is left as it was" 'cmp -s "$NS" "$NS.orig"'
chk "C5l the reply's nulls for originally-optional properties are dropped (the caller gets its own shape)" \
  '[ "$(printf "%s" "$OUT" | jq -c .)" = "{\"findings\":[{\"file\":\"a.py\",\"loc\":{\"start\":1}}]}" ]'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=apierr run_ext read --prompt-file "$BRIEF" --schema "$NS"
chk "C5m an API error (pretty-printed JSON in the error event) is surfaced whole in the UNAVAILABLE reason" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "exited 1" && printf "%s" "$ERR" | grep -q "invalid_json_schema" && printf "%s" "$ERR" | grep -q "additionalProperties is required to be supplied"'
chk "C5m2 the skills-loader noise is not relayed; other stderr still is" \
  '! printf "%s" "$ERR" | grep -q "failed to walk skills root" && printf "%s" "$ERR" | grep -q "stub: other stderr line"'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=schemaok run_ext read --prompt-file "$BRIEF" --schema '{"type":'
chk "C5n a --schema that is not JSON is a usage error (exit 2) before codex runs" '[ "$RC" -eq 2 ] && [ ! -s "$STUB_LOG" ]'

T_START=$SECONDS
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=hang run_ext read --prompt-file "$BRIEF" --timeout 1s
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
T_TOOK=$((SECONDS - T_START))
chk "C5g the wall-clock watchdog kills a hung codex: exit 4, says timed out, well before the hang ends" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "timed out after 1s" && [ "$T_TOOK" -lt 15 ]'

# K*: the whole process tree dies with the run — a grandchild that ignores TERM
# (the watchdog's TERM kills the parent, which stops the watchdog before its KILL)
# and a background grandchild of a run that exited normally.
export CODEX_STUB_GC="$ROOT/.codex/codex-gc.pid"
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null; }
rm -f "$CODEX_STUB_GC"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=hanggc run_ext read --prompt-file "$BRIEF" --timeout 1s
GC1=$(cat "$CODEX_STUB_GC" 2>/dev/null)
chk "K1 a timed-out codex's TERM-ignoring grandchild is killed and reaped before ext-run exits (exit 4, timed out)" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "timed out" && [ -n "$GC1" ] && ! alive "$GC1"'
alive "$GC1" && kill -9 "$GC1" 2>/dev/null
rm -f "$CODEX_STUB_GC"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=okgc run_ext read --prompt-file "$BRIEF"
GC2=$(cat "$CODEX_STUB_GC" 2>/dev/null)
chk "K2 a background grandchild left by a codex run that exited normally is killed too (exit 0, answer intact)" \
  '[ "$RC" -eq 0 ] && [ "$OUT" = "hello from codex" ] && [ -n "$GC2" ] && ! alive "$GC2"'
alive "$GC2" && kill -9 "$GC2" 2>/dev/null

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --timeout 1m30s
chk "C5h a --timeout the watchdog cannot parse is a usage error (exit 2)" '[ "$RC" -eq 2 ]'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --raw
chk "C5i --raw relays the codex JSONL event stream" \
  '[ "$RC" -eq 0 ] && printf "%s" "$OUT" | grep -q "\"type\":\"turn.completed\""'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_BIN="$HARNESS/no-such-codex" run_ext read --prompt-file "$BRIEF"
chk "C5j a missing codex binary is UNAVAILABLE (exit 4)" '[ "$RC" -eq 4 ] && [ ! -s "$STUB_LOG" ]'

# --- C15-C16: the read gate (a read-only run with staged input must have read it)
# and the apps/plugins feature flags on every invocation --------------------------
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
GATE_LINE="UNAVAILABLE: codex answered without reading its staged input (no command completed with exit 0; rc 0 is NOT sufficient) — final message: I could not read inputs/note.txt every tool call timed out (session-opening timeout) "
GD=$(new_tmp)
mkdir -p "$GD/gate-snap"
printf '# triage-layer test fixture: read-gate --input-dir tree\nread-gate-alpha\n' > "$GD/gate-snap/readme.md"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=noread run_ext review --prompt-file "$BRIEF" --input "$DATA"
chk "C15a rc 0 + a final message but NO command after an --input is UNAVAILABLE (exit 4): the gate line with the final message on one line, nothing on stdout" \
  '[ "$RC" -eq 4 ] && printf "%s\n" "$ERR" | grep -qxF -- "$GATE_LINE" && [ -z "$OUT" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=noread run_ext read --prompt-file "$BRIEF" --input-dir "$GD/gate-snap"
chk "C15a2 ...and after an --input-dir alone (exit 4, the gate line, nothing on stdout)" \
  '[ "$RC" -eq 4 ] && printf "%s\n" "$ERR" | grep -qxF -- "$GATE_LINE" && [ -z "$OUT" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=readfail run_ext review --prompt-file "$BRIEF" --input "$DATA"
chk "C15b commands that all FAILED (exit_code 1, exit_code null) are no read: exit 4, the gate line, nothing on stdout" \
  '[ "$RC" -eq 4 ] && printf "%s\n" "$ERR" | grep -qxF -- "$GATE_LINE" && [ -z "$OUT" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=readstarted run_ext review --prompt-file "$BRIEF" --input "$DATA"
chk "C15b2 a command that only STARTED (item.started, never item.completed) is no read: exit 4, the gate line, nothing on stdout" \
  '[ "$RC" -eq 4 ] && printf "%s\n" "$ERR" | grep -qxF -- "$GATE_LINE" && [ -z "$OUT" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext review --prompt-file "$BRIEF" --input "$DATA"
chk "C15c a read-only run with --input and a completed command (exit_code 0) passes (exit 0, the answer on stdout)" \
  '[ "$RC" -eq 0 ] && [ "$OUT" = "hello from codex" ] && ! printf "%s\n" "$ERR" | grep -q "^UNAVAILABLE"'
chk "C16a a read-only run passes -c features.apps=false and -c features.plugins=false" \
  'grep -qx "CFG=features.apps=false" "$STUB_LOG" && grep -qx "CFG=features.plugins=false" "$STUB_LOG"'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=noread run_ext review --prompt-file "$BRIEF"
chk "C15d a read-only run with NOTHING staged needs no command (exit 0, the answer on stdout)" \
  '[ "$RC" -eq 0 ] && [ "$(printf "%s\n" "$OUT" | head -1)" = "I could not read inputs/note.txt" ] && ! printf "%s\n" "$ERR" | grep -q "^UNAVAILABLE"'
GREPO="$GD/repo"
new_repo "$GREPO"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=noread \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$GREPO" --output "$GD/gate.patch" --input "$DATA"
chk "C15e build mode is not subject to the read gate (--input, no command: exit 0, the answer on stdout)" \
  '[ "$RC" -eq 0 ] && [ "$(printf "%s\n" "$OUT" | head -1)" = "I could not read inputs/note.txt" ] && ! printf "%s\n" "$ERR" | grep -q "^UNAVAILABLE"'
chk "C16b a build run passes -c features.apps=false and -c features.plugins=false" \
  'grep -qx "CFG=features.apps=false" "$STUB_LOG" && grep -qx "CFG=features.plugins=false" "$STUB_LOG"'
chk "C16c a build run passes -c web_search=\"disabled\" and never live" \
  'grep -qx "CFG=web_search=\"disabled\"" "$STUB_LOG" && ! grep -q "web_search=\"live\"" "$STUB_LOG"'

# --- B*: build mode — the disposable worktree ----------------------------------
BUILD=$(new_tmp)
REPO="$BUILD/repo"
new_repo "$REPO"
printf 'DIRTY\n' > "$REPO/dirty.txt"                 # uncommitted, untracked
printf 'line1\nline2\nCHANGED\n' > "$REPO/calc.txt"  # uncommitted, tracked
mkdir -p "$REPO/sub"
printf 'deep untracked\n' > "$REPO/sub/deep.txt"
git -C "$REPO" add dirty.txt >/dev/null 2>&1          # staged-but-uncommitted
printf 'new untracked\n' > "$REPO/new.txt"
PATCH="$BUILD/result.patch"

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildedit \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO" --output "$PATCH" --input "$DATA"
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
STUB_PWD=$(grep '^PWD=' "$STUB_LOG" | head -1 | sed 's/^PWD=//')
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
STUB_TOP=$(grep '^GITTOP=' "$STUB_LOG" | head -1 | sed 's/^GITTOP=//')

chk "B1 build runs in a disposable worktree, NOT in the caller's repo; -C = that worktree" \
  '[ -n "$STUB_PWD" ] && [ "$STUB_PWD" != "$REPO" ] && case "$STUB_PWD" in */ext-run.*/build) true ;; *) false ;; esac && [ "$(grep "^CDIR=" "$STUB_LOG" | sed "s/^CDIR=//")" = "$STUB_PWD" ]'
chk "B1a codex sees NO .git in its cwd and git finds no repo there (the worktree's .git names the real gitdir)" \
  'grep -qx "DOTGIT=absent" "$STUB_LOG" && [ -z "$STUB_TOP" ]'
chk "B1b build: level model/effort, confined like every run" \
  'grep -qx "MODEL=gpt-fx-builder" "$STUB_LOG" && grep -qx "CFG=model_reasoning_effort=medium" "$STUB_LOG" && grep -qx "SANDBOXED=$EXPECT_SBX" "$STUB_LOG"'
chk "B2 the caller's uncommitted tracked change is carried into the stage" \
  'grep -qx "SEEN calc.txt=line1" "$STUB_LOG" && [ "$(grep -c "^SEEN calc.txt=" "$STUB_LOG")" -eq 1 ]'
chk "B2b the caller's untracked files are carried in (top level and nested)" \
  'grep -qx "SEEN new.txt=new untracked" "$STUB_LOG" && grep -qx "SEEN sub/deep.txt=deep untracked" "$STUB_LOG"'
chk "B2c a staged-but-uncommitted file is carried in too" \
  'grep -qx "SEEN dirty.txt=DIRTY" "$STUB_LOG"'
chk "B2d --input is staged inside the worktree as .codex-inputs/<name>" \
  'grep -qx "SEEN .codex-inputs/note.txt=needle" "$STUB_LOG"'
chk "B3 the result patch is written to --output and is non-empty" \
  '[ "$RC" -eq 0 ] && [ -s "$PATCH" ]'
chk "B3b the patch is applied back to the real repo (edit + new file land)" \
  'tail -1 "$REPO/calc.txt" | grep -qx "CODEX WAS HERE" && [ -f "$REPO/gen.txt" ]'
chk "B3c the patch is the PURE codex delta — the carried work is not re-applied" \
  '[ "$(grep -c "^CHANGED$" "$REPO/calc.txt")" -eq 1 ] && ! grep -q "dirty.txt" "$PATCH"'
chk "B3d staged --input files never leak into the caller's repo" \
  '[ ! -e "$REPO/.codex-inputs" ]'
chk "B3e the caller's own uncommitted work survives the apply untouched" \
  '[ "$(cat "$REPO/dirty.txt")" = "DIRTY" ] && [ "$(cat "$REPO/new.txt")" = "new untracked" ]'
chk "B4 stdout is the model answer and the apply is reported on stderr" \
  'printf "%s" "$OUT" | grep -q "DONE exit=0" && printf "%s" "$ERR" | grep -q "applied the build patch"'
chk "B5 the worktree is removed on exit — the caller's repo has one worktree again" \
  '[ "$(wt_count "$REPO")" -eq 1 ] && [ ! -e "$STUB_PWD" ]'

# B5b (H7): two build runs on ONE repo overlap. Run A is still inside codex (its
# worktree's .git hidden) while run B finishes; B's cleanup `git worktree prune`
# must not delete A's admin dir (A's worktree is locked), so A still captures and
# applies its patch.
REPO7="$BUILD/repo7"
new_repo "$REPO7"
rm -f "$ROOT/.codex/h7-started" "$ROOT/.codex/h7-go"
( CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildwait CODEX_STUB_LOG="$ROOT/.codex/h7a.log" \
    "$EXT_RUN" build --level builder --prompt-file "$BRIEF" --workdir "$REPO7" --output "$BUILD/h7a.patch" > "$BUILD/h7a.out" 2> "$BUILD/h7a.err"
  echo "$?" > "$BUILD/h7a.rc" ) &
H7_PID=$!
i=0; while [ ! -e "$ROOT/.codex/h7-started" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
H7_LOCKED=$(git -C "$REPO7" worktree list --porcelain | grep -c '^locked')
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
H7_REASON=$(git -C "$REPO7" worktree list --porcelain | grep -c '^locked ext-run [0-9][0-9]*$')
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildedit \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO7" --output "$BUILD/h7b.patch"
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
H7B_RC=$RC
: > "$ROOT/.codex/h7-go"
wait "$H7_PID"
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
H7A_RC=$(cat "$BUILD/h7a.rc" 2>/dev/null)
chk "B5b a build worktree is LOCKED while codex runs (a parallel prune cannot remove it)" '[ "$H7_LOCKED" -ge 1 ]'
chk "B5e ...and its lock carries the reason 'ext-run <pid>' (so a later run can reap it after a SIGKILL, L3)" '[ "$H7_REASON" -ge 1 ]'
chk "B5c two overlapping builds on one repo both succeed: the second's prune leaves the first's worktree alone" \
  '[ -f "$ROOT/.codex/h7-started" ] && [ "$H7B_RC" -eq 0 ] && [ "$H7A_RC" = 0 ] && [ -f "$REPO7/waited.txt" ] && [ -f "$REPO7/gen.txt" ] && ! grep -q UNAVAILABLE "$BUILD/h7a.err"'
chk "B5d ...and both worktrees are gone afterwards (unlocked, removed, pruned)" '[ "$(wt_count "$REPO7")" -eq 1 ]'
rm -f "$ROOT/.codex/h7-started" "$ROOT/.codex/h7-go"

# B6: codex makes no change at all.
REPO2="$BUILD/repo2"
new_repo "$REPO2"
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
BEFORE2=$(git -C "$REPO2" status --porcelain)
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildnoop \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO2" --output "$BUILD/noop.patch"
chk "B6 a build that changes nothing exits 0, says so, and leaves the tree alone" \
  '[ "$RC" -eq 0 ] && printf "%s" "$ERR" | grep -q "NO changes" && [ "$(git -C "$REPO2" status --porcelain)" = "$BEFORE2" ]'

# B7: the run fails its gates — the real tree must not be touched.
REPO3="$BUILD/repo3"
new_repo "$REPO3"
printf 'untouched\n' > "$REPO3/dirty.txt"
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
BEFORE3=$(git -C "$REPO3" status --porcelain)
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=empty \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO3" --output "$BUILD/empty.patch"
chk "B7 an empty final message in build mode is exit 4 and the real tree is untouched" \
  '[ "$RC" -eq 4 ] && [ "$(git -C "$REPO3" status --porcelain)" = "$BEFORE3" ] && [ "$(cat "$REPO3/dirty.txt")" = "untouched" ]'
chk "B7b the unapplied patch is kept and named on stderr" \
  'printf "%s" "$ERR" | grep -q "NOT applied" && [ -e "$BUILD/empty.patch" ]'
chk "B7c the worktree is removed even when the run failed its gates" \
  '[ "$(wt_count "$REPO3")" -eq 1 ]'

# B8: the patch cannot apply (the caller's tree drifted: --check, which runs
# outside the sandbox between capture and apply, stands in for that drift).
REPO4="$BUILD/repo4"
new_repo "$REPO4"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildconflict \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO4" --output "$BUILD/conflict.patch" \
  --check "printf 'line1\nREAL-DRIFT\nline3\n' > '$REPO4/conflict.txt'"
chk "B8 a patch that does not apply is exit 6 (APPLY), distinct from 4" \
  '[ "$RC" -eq 6 ]'
chk "B8b the failed patch is left for inspection and stderr says APPLY" \
  '[ -s "$BUILD/conflict.patch" ] && printf "%s" "$ERR" | grep -q "^APPLY:"'
chk "B8c the model answer is still relayed on an apply failure" \
  'printf "%s" "$OUT" | grep -q "DONE exit=0"'
chk "B8d the worktree is still removed after an apply failure" \
  '[ "$(wt_count "$REPO4")" -eq 1 ]'

# B9: --workdir must be a git repo, and the default --output path works.
NOTGIT="$BUILD/plain"
mkdir -p "$NOTGIT"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext build --level builder --prompt-file "$BRIEF" --workdir "$NOTGIT"
chk "B9 build against a non-git directory is a usage error (exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "not a git work tree"'

REPO5="$BUILD/repo5"
new_repo "$REPO5"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildedit \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO5"
DEFAULT_PATCH=$(printf '%s' "$ERR" | sed -n 's/.*applied the build patch to [^ ]* (\(.*\))$/\1/p' | head -1)
chk "B9b --output is optional: the patch goes to a temp file whose path is printed" \
  '[ "$RC" -eq 0 ] && [ -n "$DEFAULT_PATCH" ] && [ -s "$DEFAULT_PATCH" ]'
[ -n "$DEFAULT_PATCH" ] && rm -f "$DEFAULT_PATCH"

# B10: a CLI that creates its OWN .git in the workspace: discarded, the worktree's
# .git restored, the patch still captured and applied.
REPO6="$BUILD/repo6"
new_repo "$REPO6"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildmkgit run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO6" --output "$BUILD/mkgit.patch"
chk "B10 a .git the CLI created is discarded; the worktree's own .git is restored and the patch captured + applied" \
  '[ "$RC" -eq 0 ] && grep -q "^+CODEX WAS HERE$" "$BUILD/mkgit.patch" && ! grep -q "\.git/" "$BUILD/mkgit.patch" && tail -1 "$REPO6/calc.txt" | grep -qx "CODEX WAS HERE" && [ "$(wt_count "$REPO6")" -eq 1 ] && [ -z "$(ls -A "$REPO6/.git/worktrees" 2>/dev/null)" ]'

# B11: a conflicting apply NEVER leaves markers: the caller's STAGED drift makes a
# 3-way merge conflict; the pre-check refuses it, exit 6, tree byte-identical.
REPO7="$BUILD/repo7"
new_repo "$REPO7"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildconflict \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO7" --output "$BUILD/conflict7.patch" \
  --check "printf 'line1\nREAL-DRIFT\nline3\n' > '$REPO7/conflict.txt' && git -C '$REPO7' add conflict.txt && { git -C '$REPO7' status --porcelain; cksum < '$REPO7/.git/index'; cksum < '$REPO7/conflict.txt'; } > '$BUILD/repo7.state'"
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
STATE7=$({ git -C "$REPO7" status --porcelain; cksum < "$REPO7/.git/index"; cksum < "$REPO7/conflict.txt"; })
chk "B11 a patch whose 3-way merge would conflict is exit 6 and the caller's tree + index are byte-identical (no markers)" \
  '[ "$RC" -eq 6 ] && [ -s "$BUILD/repo7.state" ] && [ "$STATE7" = "$(cat "$BUILD/repo7.state")" ] && ! grep -q "^<<<<<<<" "$REPO7/conflict.txt" && [ "$(sed -n 2p "$REPO7/conflict.txt")" = "REAL-DRIFT" ]'
chk "B11b ...stderr says APPLY, nothing was written, and the patch is kept" \
  'printf "%s" "$ERR" | grep -q "^APPLY:.*nothing was written" && [ -s "$BUILD/conflict7.patch" ]'

# B12: the 3-way fallback still recovers a drift that does not conflict.
REPO8="$BUILD/repo8"
new_repo "$REPO8"
printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\n' > "$REPO8/long.txt"
git -C "$REPO8" add long.txt && git -C "$REPO8" commit -qm long
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=build3way \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO8" --output "$BUILD/3way.patch" \
  --check "printf 'l1\nl2\nl3\nDRIFT4\nl5\nl6\nl7\nl8\n' > '$REPO8/long.txt' && git -C '$REPO8' add long.txt"
chk "B12 a non-conflicting drift is applied by the clean 3-way path (both changes land, exit 0)" \
  '[ "$RC" -eq 0 ] && printf "%s" "$ERR" | grep -q "3-way merge" && [ "$(sed -n 1p "$REPO8/long.txt")" = EDIT1 ] && [ "$(sed -n 4p "$REPO8/long.txt")" = DRIFT4 ]'

# D1: an inherited GIT_DIR/GIT_WORK_TREE (a git hook's environment) must not
# redirect ext-run's git calls into another repository.
DREPO="$BUILD/drepo"; DECOY="$BUILD/decoy"
new_repo "$DREPO"; new_repo "$DECOY"
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
DECOY_BEFORE=$({ git -C "$DECOY" status --porcelain; git -C "$DECOY" rev-parse HEAD; git -C "$DECOY" worktree list; })
GIT_DIR="$DECOY/.git" GIT_WORK_TREE="$DECOY" GIT_INDEX_FILE="$DECOY/.git/index" CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildedit \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$DREPO" --output "$BUILD/d1.patch"
chk "D1 inherited GIT_DIR/GIT_WORK_TREE/GIT_INDEX_FILE are cleared: the build lands in --workdir, the decoy repo is untouched" \
  '[ "$RC" -eq 0 ] && tail -1 "$DREPO/calc.txt" | grep -qx "CODEX WAS HERE" && [ -f "$DREPO/gen.txt" ] && [ ! -e "$DECOY/gen.txt" ] && [ "$(git -C "$DECOY" status --porcelain; git -C "$DECOY" rev-parse HEAD; git -C "$DECOY" worktree list)" = "$DECOY_BEFORE" ]'

# B13: the caller's git hooks never run for the disposable checkout or its stage-base
# commit (L15: worktree add + commit with core.hooksPath=/dev/null).
REPO13="$BUILD/repo13"
new_repo "$REPO13"
HOOKMARK="$BUILD/hook-ran"
for h in post-checkout post-commit; do
  printf '#!/bin/sh\necho %s >> "%s"\n' "$h" "$HOOKMARK" > "$REPO13/.git/hooks/$h"; chmod +x "$REPO13/.git/hooks/$h"
done
printf 'dirty\n' >> "$REPO13/calc.txt"   # a carried change, so the stage-base commit is not empty
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildnoop \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO13" --output "$BUILD/b13.patch"
chk "B13 the caller's post-checkout / post-commit hooks do NOT run for the build worktree or its stage-base commit" \
  '[ "$RC" -eq 0 ] && [ ! -e "$HOOKMARK" ] && [ "$(wt_count "$REPO13")" -eq 1 ]'

# B14: a run killed by SIGKILL leaves its build worktree registered AND locked (its
# .git hidden in meta/); the next run on that repo reaps it (L3). A locked entry of
# a LIVE run, and one locked without ext-run's reason, are left alone.
REPO14="$BUILD/repo14"
new_repo "$REPO14"
DEADSTAGE=$(mktemp -d "$TMPDIR/ext-run.XXXXXX"); mkdir -p "$DEADSTAGE/meta"
( : ) & DEADPID=$!; wait "$DEADPID"
git -C "$REPO14" worktree add -q --lock --reason "ext-run $DEADPID" --detach "$DEADSTAGE/build" HEAD
mv "$DEADSTAGE/build/.git" "$DEADSTAGE/meta/worktree.git"
LIVESTAGE=$(mktemp -d "$TMPDIR/ext-run.XXXXXX"); mkdir -p "$LIVESTAGE/meta"
git -C "$REPO14" worktree add -q --lock --reason "ext-run $$" --detach "$LIVESTAGE/build" HEAD
OTHERWT="$BUILD/other14"
git -C "$REPO14" worktree add -q --lock --reason "someone else" --detach "$OTHERWT" HEAD
git -C "$REPO14" worktree prune
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
B14_BEFORE=$(wt_count "$REPO14")
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildnoop \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$REPO14" --output "$BUILD/b14.patch"
# shellcheck disable=SC2034  # used inside chk's eval'd condition strings, not directly
B14_LIST=$(git -C "$REPO14" worktree list --porcelain)
chk "B14 a stale, locked build worktree of a KILLED run (dead pid) is reaped by the next run: unlocked, its stage removed, pruned" \
  '[ "$RC" -eq 0 ] && [ "$B14_BEFORE" -eq 4 ] && [ ! -e "$DEADSTAGE" ] && ! printf "%s" "$B14_LIST" | grep -qF "$(basename "$DEADSTAGE")" && printf "%s" "$ERR" | grep -q "stale build worktree"'
chk "B14b a LIVE run's locked worktree and a worktree locked by someone else are left alone" \
  'printf "%s" "$B14_LIST" | grep -qF "$(basename "$LIVESTAGE")/build" && printf "%s" "$B14_LIST" | grep -qF "$OTHERWT" && [ "$(wt_count "$REPO14")" -eq 3 ]'
for w in "$LIVESTAGE/build" "$OTHERWT"; do git -C "$REPO14" worktree unlock "$w"; git -C "$REPO14" worktree remove --force "$w"; done
rm -rf "$LIVESTAGE"

# --- E*: a symlink is judged — and read — at its target -------------------------
SYM=$(new_tmp)
printf '{"type":"object"}\n' > "$DENY/clip-creator/schema.json"
ln -s "$DENY/clip-creator/note.txt" "$SYM/link-note.txt"
ln -s "link-note.txt" "$SYM/link2.txt"
ln -s "$DENY/clip-creator/note.txt" "$SYM/brief-link.txt"
ln -s "$DENY/clip-creator/schema.json" "$SYM/schema-link.json"
ln -s "$DENY/clip-creator/inner" "$SYM/wd-link"
printf 'secret\n' > "$MARKED/repo/secret.txt"
ln -s "$MARKED/repo/secret.txt" "$SYM/marked-link.txt"
ln -s "$DATA" "$SYM/ok-link.txt"
ln -s "$DENY/clip-creator" "$SYM/allow-link"
CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$BRIEF" --input "$SYM/link-note.txt"
chk "E1 an --input symlink in an allowed dir pointing into clip-creator is REFUSED (exit 3), codex never runs" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$BRIEF" --input "$SYM/link2.txt"
chk "E2 a symlink CHAIN (link -> link -> denied file) is followed to the end and refused (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$SYM/brief-link.txt"
chk "E3 a --prompt-file symlink into clip-creator is refused (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$BRIEF" --schema "$SYM/schema-link.json"
chk "E4 a --schema symlink into clip-creator is refused (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 run_ext build --level builder --prompt-file "$BRIEF" --workdir "$SYM/wd-link"
chk "E5 a --workdir symlink to a clip-creator repo is refused (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$BRIEF" --input "$SYM/marked-link.txt"
chk "E6 a symlink into a .codex-deny tree is refused by the marker at its TARGET (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 CODEX_STUB_MODE=ok EXT_STAGE_KEEP=1 run_ext read --prompt-file "$BRIEF" --input "$SYM/ok-link.txt"
KEPT=$(kept_stage)
chk "E7 an allowed symlink runs: staged under the caller's name with the TARGET's content (a copy, not a link)" \
  '[ "$RC" -eq 0 ] && [ -n "$KEPT" ] && [ -f "$KEPT/ws/inputs/ok-link.txt" ] && [ ! -L "$KEPT/ws/inputs/ok-link.txt" ] && [ "$(cat "$KEPT/ws/inputs/ok-link.txt")" = needle ]'
[ -n "$KEPT" ] && rm -rf "$KEPT"
CODEX_BOUNDARY_CLEARED=1 run_ext read --prompt-file "$BRIEF" --allow-read "$SYM/allow-link"
chk "E8 an --allow-read symlink into clip-creator is refused at its target (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'

# --- J*: a marker exactly AT $HOME counts; one above $HOME does not ---------------
HM=$(new_tmp)
HMP=$(cd "$HM" && pwd -P)
new_repo "$HMP/proj"
cp "$BRIEF" "$HMP/brief.txt"   # every checked path under this case's HOME (hermetic)
: > "$HMP/.codex-deny"
HOME="$HMP" CODEX_BOUNDARY_CLEARED=1 CODEX_STUB_MODE=buildnoop run_ext build --level builder --prompt-file "$HMP/brief.txt" --workdir "$HMP/proj" --output "$HMP/j1.patch"
chk "J1 a .codex-deny marker at \$HOME itself refuses (exit 3) — the walk checks \$HOME before stopping" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "$HMP/.codex-deny" && [ ! -s "$STUB_LOG" ]'
HA=$(new_tmp)
HAP=$(cd "$HA" && pwd -P)
mkdir -p "$HAP/home/.codex"
HAP_BIN=$(stub_home "$HAP/home")
new_repo "$HAP/home/proj"
cp "$BRIEF" "$HAP/home/brief.txt"
: > "$HAP/.codex-deny"
HOME="$HAP/home" CODEX_BIN="$HAP_BIN" CODEX_STUB_LOG="$HAP/home/.codex/stub.log" CODEX_STUB_PROMPT="$HAP/home/.codex/stub-prompt.txt" \
  CODEX_BOUNDARY_CLEARED=1 CODEX_STUB_MODE=buildnoop run_ext build --level builder --prompt-file "$HAP/home/brief.txt" --workdir "$HAP/home/proj" --output "$HAP/j2.patch"
chk "J2 a marker ABOVE \$HOME is not consulted (the walk still stops at \$HOME)" '[ "$RC" -eq 0 ]'
cat "$HAP/home/.codex/stub.log" >> "$ALL_STUB_LOG" 2>/dev/null

# --- G*: a trailing value-taking option is a usage error, never a hang ------------
# bounded RC-capturing run: perl's alarm kills a regressed (looping) parser.
# shellcheck disable=SC2034  # OUT is read inside chk's eval'd condition strings
run_bounded() { OUT=$(perl -e 'alarm shift; exec @ARGV' 20 "$EXT_RUN" "$@" 2>"$ERRF"); RC=$?; ERR=$(cat "$ERRF"); }
CODEX_BOUNDARY_CLEARED=1 run_bounded review --prompt-file "$BRIEF" --vendor
chk "G1 a trailing --vendor with no value is exit 2 (needs a value), not an endless loop" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q -- "--vendor needs a value"'
CODEX_BOUNDARY_CLEARED=1 run_bounded review --prompt-file
chk "G2 a trailing --prompt-file is exit 2 too" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q -- "--prompt-file needs a value"'

# --- T*: tiers.json — the ONLY source of external model ids ----------------------
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$HARNESS/no-such-tiers.json" run_ext read --prompt-file "$BRIEF"
chk "T2 a missing tiers file is a usage error (exit 2) and nothing runs" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "tiers file not found" && [ ! -s "$STUB_LOG" ]'

printf '{"levels": {' > "$HARNESS/bad-tiers.json"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$HARNESS/bad-tiers.json" run_ext read --prompt-file "$BRIEF"
chk "T3 an unparseable tiers file is a usage error (exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "not valid tiers JSON" && [ ! -s "$STUB_LOG" ]'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext fuzz --prompt-file "$BRIEF"
chk "T4 a mode absent for codex in the tiers file is REFUSED (exit 3), never a default model" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "modes.codex.fuzz" && [ ! -s "$STUB_LOG" ]'

CODEX_BOUNDARY_CLEARED=1 run_ext review --level deep --prompt-file "$BRIEF"
chk "T7 --level outside build mode is a usage error (exit 2)" '[ "$RC" -eq 2 ]'

# Lookup order: an installed triage-tiers.json next to the script wins over the
# repo file, and $TRIAGE_TIERS wins over both.
INST=$(new_tmp)
cp "$EXT_RUN" "$INST/ext-run.sh"
jq '.modes.codex.read.model = "gpt-installed"' "$REPO_DIR/config/tiers.json" > "$INST/triage-tiers.json"
REAL_EXT_RUN="$EXT_RUN"
EXT_RUN="$INST/ext-run.sh"
CODEX_BOUNDARY_CLEARED=1 CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF"
chk "T10 an installed triage-tiers.json next to the script is used" \
  '[ "$RC" -eq 0 ] && grep -qx "MODEL=gpt-installed" "$STUB_LOG"'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF"
chk "T10b TRIAGE_TIERS overrides the installed copy" \
  'grep -qx "MODEL=gpt-fx-read" "$STUB_LOG"'
EXT_RUN="$REAL_EXT_RUN"

# --- C6: the deny-list; clip-creator is denied whatever the environment says ----
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_DENY_REPOS="something-else" run_ext build --level builder --prompt-file "$BRIEF" --workdir "$DENY/clip-creator/inner"
chk "C6c clip-creator stays hard-denied even when CODEX_DENY_REPOS is overridden" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'

mkdir -p "$DENY/codex-only"
new_repo "$DENY/codex-only/proj"
agy_allow "$DENY/codex-only/proj"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_DENY_REPOS="codex-only" \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$DENY/codex-only/proj"
chk "C6d a CODEX_DENY_REPOS name refuses codex (exit 3, component match)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "codex-only"'

# C6q: deny-query — the deny rules alone (scripts/review-stage.sh asks them).
mkdir -p "$DENY/plain/sub" "$DENY/marked-below/x"
: > "$DENY/marked-below/x/.codex-deny"
run_ext deny-query "$DENY/plain"
chk "C6q deny-query on an allowed path exits 0, runs nothing, needs no attestation" '[ "$RC" -eq 0 ] && [ ! -s "$STUB_LOG" ]'
run_ext deny-query "$DENY/clip-creator/inner"
chk "C6q2 deny-query refuses a clip-creator path (exit 3)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator"'
CODEX_DENY_REPOS="codex-only" run_ext deny-query "$DENY/codex-only/proj"
chk "C6q3 deny-query honors CODEX_DENY_REPOS (exit 3)" '[ "$RC" -eq 3 ]'
run_ext deny-query "$DENY/marked-below"
chk "C6q4 without --beneath a marker below the path is not a refusal" '[ "$RC" -eq 0 ]'
run_ext deny-query --beneath "$DENY/marked-below"
chk "C6q5 --beneath refuses a .codex-deny marker anywhere below (exit 3)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q ".codex-deny"'
run_ext deny-query "relative/path"
chk "C6q6 a relative path is a usage error (exit 2)" '[ "$RC" -eq 2 ]'

# --- C6w: a LINKED worktree outside the repo is deny-checked via its main worktree --
# triage-compare stages candidates in linked worktrees under an outDir outside the
# repo, so the worktree's own path never names the repo. ext-run must resolve the
# main worktree (git-common-dir) and deny-check it too. Markers are left UNTRACKED
# in the main repo so the linked checkout does not carry them — only the
# common-dir check can see them.
new_linked_wt() { # $1 = main repo (created), $2 = linked worktree path (outside it)
  new_repo "$1"
  git -C "$1" worktree add -q --detach "$2" HEAD
}
LWD=$(new_tmp); LWO=$(new_tmp)
new_linked_wt "$LWD/clip-creator/proj" "$LWO/wt"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildnoop \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$LWO/wt" --output "$LWO/codex.patch"
chk "C6k a linked worktree outside a clip-creator repo is REFUSED (exit 3, names the main worktree), codex never runs" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && printf "%s" "$ERR" | grep -q "main worktree" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --input "$LWO/wt/calc.txt"
chk "C6m an --input file inside that linked worktree is REFUSED (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'

LAM=$(new_tmp); LAO=$(new_tmp)
new_linked_wt "$LAM/repo" "$LAO/wt"
: > "$LAM/repo/.agy-deny"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildnoop \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$LAO/wt" --output "$LAO/codex.patch"
chk "C6o an .agy-deny in the MAIN repo does not refuse codex (markers are per vendor)" '[ "$RC" -eq 0 ]'

LCM=$(new_tmp); LCO=$(new_tmp)
new_linked_wt "$LCM/repo" "$LCO/wt"
: > "$LCM/repo/.codex-deny"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildnoop \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$LCO/wt" --output "$LCO/codex.patch"
chk "C6p a .codex-deny marker in the MAIN repo refuses its linked worktree (exit 3, names the marker)" \
  '[ ! -e "$LCO/wt/.codex-deny" ] && [ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --input "$LCO/wt/calc.txt"
chk "C6p2 an --input file in that linked worktree is refused by the main repo's .codex-deny (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny"'

LOM=$(new_tmp); LOO=$(new_tmp)
new_linked_wt "$LOM/repo" "$LOO/wt"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildedit \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$LOO/wt" --patch-out "$LOO/codex.patch"
chk "C6s a normal linked worktree builds (--patch-out written, the linked worktree left clean, main repo untouched)" \
  '[ "$RC" -eq 0 ] && grep -q "^+CODEX WAS HERE$" "$LOO/codex.patch" && [ -z "$(git -C "$LOO/wt" status --porcelain)" ] && ! grep -q "CODEX WAS HERE" "$LOM/repo/calc.txt"'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input "$LOO/wt/calc.txt"
chk "C6t an --input file from a normal linked worktree is staged and runs (exit 0)" '[ "$RC" -eq 0 ]'

# --- C7-C9: levels, fixture edits, vendor/model mismatch ------------------------
CREPO="$BUILD/crepo"
new_repo "$CREPO"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext build --level quick --prompt-file "$BRIEF" --workdir "$CREPO"
chk "C7 a level missing from the tiers file is REFUSED (exit 3); codex never runs on a default model" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "levels.quick.codex" && [ ! -s "$STUB_LOG" ]'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext build --prompt-file "$BRIEF" --workdir "$CREPO"
chk "C7b codex build without --level is REFUSED (no modes.codex.build entry)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "modes.codex.build" && [ ! -s "$STUB_LOG" ]'

FIX2="$HARNESS/tiers-fixture2.json"
jq '.levels.deep.codex.model = "gpt-fx-deep-v2" | .levels.deep.codex.effort = "xhigh"' "$FIX" > "$FIX2"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX2" CODEX_STUB_MODE=buildnoop \
  run_ext build --level deep --prompt-file "$BRIEF" --workdir "$CREPO" --output "$BUILD/c8.patch"
chk "C8 a model/effort change in the tiers file is picked up with no code edit" \
  '[ "$RC" -eq 0 ] && grep -qx "MODEL=gpt-fx-deep-v2" "$STUB_LOG" && grep -qx "CFG=model_reasoning_effort=xhigh" "$STUB_LOG"'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext review --prompt-file "$BRIEF" --model gemini-3.1-pro-high
chk "C9a codex refuses a Gemini model (vendor/model mismatch, exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "does not belong" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext review --prompt-file "$BRIEF" --model gpt-claude-bridge
chk "C9b anything naming claude is refused for codex too (exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -qi "claude model"'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext review --prompt-file "$BRIEF" --model codex-fx-mini
chk "C9c a codex-* --model override is accepted and passed through" \
  '[ "$RC" -eq 0 ] && grep -qx "MODEL=codex-fx-mini" "$STUB_LOG"'

# --- C13-C14: compare support — --patch-out and --check ---------------------------
PO="$BUILD/porepo"
new_repo "$PO"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildedit \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$PO" --patch-out "$BUILD/po.patch"
chk "C13 --patch-out writes the patch and does NOT apply it (the caller's tree stays clean)" \
  '[ "$RC" -eq 0 ] && grep -q "^+CODEX WAS HERE$" "$BUILD/po.patch" && [ -z "$(git -C "$PO" status --porcelain)" ] && printf "%s" "$ERR" | grep -q "NOT applied (--patch-out)"'

printf 'dirty\n' > "$PO/wip.txt"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildedit \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$PO" --patch-out "$BUILD/po2.patch"
chk "C13b --patch-out refuses a dirty tree (exit 3) before anything runs" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clean tree" && [ ! -s "$STUB_LOG" ]'
rm -f "$PO/wip.txt"

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext build --level builder --prompt-file "$BRIEF" --workdir "$PO" --patch-out "$BUILD/po3.patch" --output "$BUILD/po3b.patch"
chk "C13c --patch-out with --output is a usage error (exit 2)" '[ "$RC" -eq 2 ]'
CODEX_BOUNDARY_CLEARED=1 run_ext review --prompt-file "$BRIEF" --patch-out "$BUILD/po4.patch"
chk "C13d --patch-out outside build mode is a usage error (exit 2)" '[ "$RC" -eq 2 ]'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildedit \
  run_ext build --level builder --prompt-file "$BRIEF" --workdir "$PO" --patch-out "$BUILD/po5.patch" \
  --check 'grep -c "CODEX WAS HERE" calc.txt; echo artifact > check-artifact.txt; echo check-ran; exit 3'
chk "C14 --check runs in the worktree after the model: CHECK rc=<n> + output tail, exit code unchanged" \
  '[ "$RC" -eq 0 ] && printf "%s" "$ERR" | grep -qx "CHECK rc=3" && printf "%s" "$ERR" | grep -qx "check-ran" && printf "%s" "$ERR" | grep -qx "1"'
chk "C14b check artifacts never enter the captured patch" \
  '! grep -q "check-artifact" "$BUILD/po5.patch" && grep -q "^+CODEX WAS HERE$" "$BUILD/po5.patch"'

CODEX_BOUNDARY_CLEARED=1 run_ext review --prompt-file "$BRIEF" --check true
chk "C14d --check outside build mode is a usage error (exit 2)" '[ "$RC" -eq 2 ]'

# --- I*: --input-dir — a whole tree staged as a copy, never a way out of it -------
IDR=$(new_tmp)
mkdir -p "$IDR/snap/sub/deeper"
printf 'top\n' > "$IDR/snap/top.md"
printf 'deep\n' > "$IDR/snap/sub/deeper/d.md"
ln -s ../top.md "$IDR/snap/sub/inside-link.md"
CODEX_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok \
  run_ext read --prompt-file "$BRIEF" --input-dir "$IDR/snap" --input "$DATA"
KEPT=$(kept_stage)
chk "I1 --input-dir stages a COPY of the whole tree at inputs/<basename> (nested files, same bytes), next to --input files" \
  '[ "$RC" -eq 0 ] && [ -n "$KEPT" ] && [ "$(cat "$KEPT/ws/inputs/snap/top.md")" = top ] && [ "$(cat "$KEPT/ws/inputs/snap/sub/deeper/d.md")" = deep ] && [ -f "$KEPT/ws/inputs/note.txt" ]'
chk "I1b a link that stays inside the tree is kept as a link and still resolves inside the COPY" \
  '[ -L "$KEPT/ws/inputs/snap/sub/inside-link.md" ] && [ "$(cat "$KEPT/ws/inputs/snap/sub/inside-link.md")" = top ]'
chk "I1c the prompt footer names the staged tree by absolute path with its file count" \
  'grep -q "^  /.*/ws/inputs/snap/ (a directory: 2 files" "$STUB_PROMPT"'
chk "I1d the caller's tree is untouched (still exactly its three entries)" \
  '[ "$(find "$IDR/snap" | wc -l | tr -d " ")" = 6 ] && [ "$(cat "$IDR/snap/top.md")" = top ]'
[ -n "$KEPT" ] && rm -rf "$KEPT"

mkdir -p "$IDR/leaky" "$IDR/leaky-rel/in" "$IDR/leaky-dir"
printf 'ok\n' > "$IDR/leaky/a.md"
ln -s "$ROOT/projects/secret/secret.txt" "$IDR/leaky/s.md"
printf 'outside\n' > "$IDR/outside.txt"
ln -s ../../outside.txt "$IDR/leaky-rel/in/o.md"
ln -s "$ROOT/projects/secret" "$IDR/leaky-dir/secretdir"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input-dir "$IDR/leaky"
chk "I2 an --input-dir holding an absolute symlink OUT of the tree is REFUSED (exit 3, names the link), codex never runs" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "holds a symlink that leaves it" && printf "%s" "$ERR" | grep -q "s.md" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input-dir "$IDR/leaky-rel"
chk "I2b ...and a RELATIVE link climbing out of it (../../) is refused the same way (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "holds a symlink that leaves it" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input-dir "$IDR/leaky-dir"
chk "I2c ...and a link to a DIRECTORY outside it (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "holds a symlink that leaves it" && [ ! -s "$STUB_LOG" ]'

CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input-dir "$DENY/clip-creator/inner"
chk "I3 an --input-dir inside a deny-listed repo is REFUSED (exit 3, names clip-creator)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input-dir "$DENY"
chk "I3b an --input-dir with a deny-listed repo BENEATH it is REFUSED (exit 3, names it)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "contains .*clip-creator" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input-dir "$MARKED"
chk "I3c an --input-dir with a .codex-deny marker beneath it is REFUSED (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "contains .*\.codex-deny" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input-dir "$LCO/wt"
chk "I3d an --input-dir that is a linked worktree of a .codex-deny repo is REFUSED via its main worktree (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input-dir "$ROOT"
chk "I3e --input-dir \$HOME is REFUSED (exit 3)" '[ "$RC" -eq 3 ] && [ ! -s "$STUB_LOG" ]'

mkdir -p "$IDR/big"
dd if=/dev/zero of="$IDR/big/blob.bin" bs=1024 count=2200 2>/dev/null
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input-dir "$IDR/big" --input-dir-max-mb 1
chk "I4 an --input-dir over --input-dir-max-mb is a usage error (exit 2) naming its size and the cap, codex never runs" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "over the 1 MB cap" && printf "%s" "$ERR" | grep -q -- "--input-dir-max-mb" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input-dir "$IDR/big"
chk "I4b ...the same tree runs under the default 200 MB cap (exit 0)" '[ "$RC" -eq 0 ]'
for badmb in 0 abc -3; do
  CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --input-dir "$IDR/snap" --input-dir-max-mb "$badmb"
  chk "I4c --input-dir-max-mb $badmb is a usage error (exit 2)" '[ "$RC" -eq 2 ] && [ ! -s "$STUB_LOG" ]'
done

new_repo "$IDR/brepo"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext build --level builder --prompt-file "$BRIEF" --workdir "$IDR/brepo" --input-dir "$IDR/snap"
chk "I5 --input-dir in build mode is a usage error (exit 2)" '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "read-only modes" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --input-dir "$IDR/no-such-dir"
chk "I6 a missing --input-dir is a usage error (exit 2)" '[ "$RC" -eq 2 ] && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --input-dir "$DATA"
chk "I6b a FILE given as --input-dir is a usage error (exit 2)" '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "not a directory"'
mkdir -p "$IDR/note.txt"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --input "$DATA" --input-dir "$IDR/note.txt"
chk "I7 an --input file and an --input-dir with the same name are a usage error (exit 2), never one over the other" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "share the name" && [ ! -s "$STUB_LOG" ]'
mkdir -p "$IDR/fifo"
if mkfifo "$IDR/fifo/p" 2>/dev/null; then
  CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF" --input-dir "$IDR/fifo"
  chk "I8 an --input-dir holding a special file (a fifo) is a usage error (exit 2)" '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "special file"'
else
  skip "I8 an --input-dir holding a special file" "mkfifo unavailable"
fi
CODEX_BOUNDARY_CLEARED=1 run_bounded read --prompt-file "$BRIEF" --input-dir
chk "I9 a trailing --input-dir with no value is exit 2, never a hang" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q -- "--input-dir needs a value"'

# =============================================================================
# AG*: agy (Google Antigravity) — the second vendor (Wave 30 read-only; build: AGB*)
# =============================================================================
RC=0; ERR=""
chk "AG0 the stub agy is first on PATH (no real agy can be reached)" '[ "$(command -v agy)" = "$AGY_DIR/agy" ]'

# AG1: agy builds (Wave 31) but serves no top level: `--level top --vendor agy` is
# refused in code before anything else is looked at, whatever the tiers file holds.
# FIXB = the fixture plus levels.{quick,builder,deep,top}.agy — a top entry
# included on purpose, so only the code guard can refuse it.
FIXB="$HARNESS/tiers-agy-build.json"
jq '.levels.quick = {"agy": {"model": "gemini-fx-quick", "effort": "low", "basis": "guess 2000-01-01"}}
  | .levels.builder.agy = {"model": "gemini-fx-builder", "effort": "medium"}
  | .levels.deep.agy = {"model": "gemini-fx-deep", "effort": "high"}
  | .levels.top = {"agy": {"model": "gemini-fx-top", "effort": "xhigh"}}' "$FIX" > "$FIXB"
AGB=$(new_tmp)
new_repo "$AGB/repo"
agy_allow "$AGB/repo"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level top --prompt-file "$BRIEF" --workdir "$AGB/repo"
chk "AG1 build --vendor agy --level top is a usage error (exit 2) saying agy serves no top level, even with a levels.top.agy entry; neither stub ran, no worktree was added, the repo is untouched" \
  '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: agy serves no top level" && [ ! -s "$AGY_LOG" ] && [ ! -s "$STUB_LOG" ] && [ "$(wt_count "$AGB/repo")" -eq 1 ] && [ -z "$(git -C "$AGB/repo" status --porcelain)" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" run_agy build --vendor agy --level top --prompt-file "$PROMPTS/no-such-brief.txt" --workdir "$DENY/clip-creator/inner"
chk "AG1b ...refused FIRST: before the prompt file and the deny check (a missing brief and a clip-creator workdir still give the top-level usage error, exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: agy serves no top level" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy build --vendor agy --level top --prompt-file "$BRIEF" --workdir "$AGB/repo"
chk "AG1c ...and without a levels.top.agy entry it is still that usage error (exit 2), not the tiers refusal (exit 3)" \
  '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: agy serves no top level" && ! printf "%s" "$ERR" | grep -q "levels.top.agy" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" run_agy review --vendor agy --source "$AGS" --level top --prompt-file "$BRIEF"
chk "AG1d --level outside build mode is still the build-only usage error for agy (exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: --level is only valid in build mode" && [ ! -s "$AGY_LOG" ]'

# AG2: every read-only mode, on the fixture's modes.agy entries.
for m in review read verify critique fuzz; do
  AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy "$m" --vendor agy --source "$AGS" --prompt-file "$BRIEF"
  chk "AG2 agy $m: exit 0, stdout is the result's response, model + effort from modes.agy.$m (fixture)" \
    '[ "$RC" -eq 0 ] && [ "$OUT" = "hello from agy" ] && grep -qx "MODEL=$(jq -r ".modes.agy.$m.model" "$FIX")" "$AGY_LOG" && grep -qx "EFFORT=$(jq -r ".modes.agy.$m.effort" "$FIX")" "$AGY_LOG" && [ ! -s "$STUB_LOG" ]'
done

# AG3: the flag table, the isolated HOME, accounting.
AGY_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DATA"
KEPT=$(kept_stage)
# shellcheck disable=SC2034  # PROF is read inside chk's eval'd condition strings
PROF="$KEPT/meta/sandbox.sb"
chk "AG3 agy runs headless: -p, --output-format stream-json, --dangerously-skip-permissions once, --print-timeout = the mode timeout (300s), stdin empty" \
  '[ "$RC" -eq 0 ] && grep -qx -- "ARG=-p" "$AGY_LOG" && grep -qx "OFMT=stream-json" "$AGY_LOG" && [ "$(grep -c -- "^ARG=--dangerously" "$AGY_LOG")" -eq 1 ] && grep -qx -- "ARG=--dangerously-skip-permissions" "$AGY_LOG" && grep -qx "PTIMEOUT=300s" "$AGY_LOG" && grep -qx "STDIN=empty" "$AGY_LOG"'
chk "AG3a agy's own --sandbox is NEVER passed (the profile is the boundary)" '! grep -q -- "^ARG=--sandbox" "$AGY_LOG"'
chk "AG3b the -p prompt carries the Workspace footer, the staged input by absolute path and the non-interactive footer" \
  'grep -q -- "--- Workspace ---" "$AGY_PROMPT_CAP" && grep -q "^  /.*/ws/inputs/note.txt$" "$AGY_PROMPT_CAP" && grep -q -- "--- Non-interactive worker ---" "$AGY_PROMPT_CAP"'
chk "AG3c cwd = the workspace, TMPDIR = its scratch, HOME = <scratch>/home holding ONLY Library/Keychains -> the real keychains (readable)" \
  'grep -qx "PWD=$KEPT/ws" "$AGY_LOG" && grep -qx "TMPDIR=$KEPT/cx/tmp" "$AGY_LOG" && grep -qx "HOME=$KEPT/cx/home" "$AGY_LOG" && grep -qx "HOMELS=Library " "$AGY_LOG" && grep -qx "HOMELIB=Keychains " "$AGY_LOG" && grep -qx "KEYLINK=$ROOT/Library/Keychains" "$AGY_LOG" && grep -qx "KEYCHAIN=ok" "$AGY_LOG"'
chk "AG3d the token line comes from result.usage: total_tokens, out = output + thinking, tagged agy/<model>" \
  'printf "%s\n" "$ERR" | grep -q "^ext-run: 250 tokens ([0-9]*s, agy/gemini-fx-read) out=50 effort=low$"'
chk "AG3e the agy stub ran confined, and the codex stub never ran" 'grep -qx "SANDBOXED=$EXPECT_SBX" "$AGY_LOG" && [ ! -s "$STUB_LOG" ]'
# AG12: the agy profile, as text (every platform).
chk "AG12 agy profile: reads under \$HOME only of the keychains, the workspace and the scratch (no ~/.codex, no ~/.gemini anywhere)" \
  'grep -qxF "(allow file-read* (literal \"$ROOT\") (subpath \"$ROOT/Library/Keychains/login.keychain-db\") (subpath \"$KEPT/ws\") (subpath \"$KEPT/cx\"))" "$PROF" && ! grep -q "\.codex" "$PROF" && ! grep -q "\.gemini" "$PROF" && grep -qxF "(deny file-read* (subpath \"$ROOT\") (subpath \"/private/tmp\") (subpath \"/private/var/folders\") (subpath \"/tmp\") (subpath \"/var/folders\"))" "$PROF"'
chk "AG12b agy profile: writes deny-by-default, then ONLY the workspace and the scratch (never the keychains) and the /dev files" \
  'grep -qxF "(deny file-write* (subpath \"/\"))" "$PROF" && grep -qxF "(allow file-write* (subpath \"$KEPT/ws\") (subpath \"$KEPT/cx\"))" "$PROF" && [ "$(grep -c "file-write" "$PROF")" -eq 4 ] && ! grep "allow file-write" "$PROF" | grep -q Keychains'
chk "AG12c agy profile: /usr/bin/open may not be executed (no browser for a sign-in); the keychains parent gets metadata only" \
  'grep -qxF "(deny process-exec (literal \"/usr/bin/open\"))" "$PROF" && grep "^(allow file-read-metadata " "$PROF" | grep -qF "(literal \"$ROOT/Library\")"'
chk "AG12e agy profile (Wave 32): /usr/bin/open is the only exec deny (agy signs in through /usr/bin/security); of the keychains only the login keychain's sidecar/lock files are read (one rule confined to the dir), the dir itself gets metadata only" \
  '[ "$(grep -c "process-exec" "$PROF")" -eq 1 ] && grep -qxF "(allow file-read* (require-all (subpath \"$ROOT/Library/Keychains\") (regex #\"/(login\\.keychain(-db)?-(shm|wal|journal)|login\\.keychain|\\.fl[0-9A-Fa-f]+)\$\")))" "$PROF" && grep "^(allow file-read-metadata " "$PROF" | grep -qF "(literal \"$ROOT/Library/Keychains\")" && [ "$(grep -c "Keychains" "$PROF")" -eq 3 ]'
[ -n "$KEPT" ] && rm -rf "$KEPT"
CODEX_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF"
KEPT=$(kept_stage)
chk "AG12d a codex profile has no process-exec rule and no keychain path (codex's profile is unchanged)" \
  '[ "$RC" -eq 0 ] && ! grep -q "process-exec" "$KEPT/meta/sandbox.sb" && ! grep -q "Keychains" "$KEPT/meta/sandbox.sb" && grep -qF "(subpath \"$ROOT/.codex\")" "$KEPT/meta/sandbox.sb"'
[ -n "$KEPT" ] && rm -rf "$KEPT"

# N*: the CLI's environment (Wave 32). Each CLI starts from env -i plus cli_env's
# names: the fixed allowlist, HOME/TMPDIR as ext-run sets them, EXT_RUN_ENV_PASS.
# env_names LOG — the ENVNAMES the stub logged, one per line; env_extra LOG — any of
# them outside the allowlist + EXT_RUN_ENV_PASS (bash adds PWD/SHLVL/_/OLDPWD to its
# own scripts; the Linux test double adds FAKE_SANDBOX_EXEC after env -i).
env_names() { sed -n 's/^ENVNAMES= //p' "$1" | tail -1 | tr ' ' '\n' | sed '/^$/d'; }
env_extra() {
  env_names "$1" | while IFS= read -r n; do
    case " PATH USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TERM TZ HOME TMPDIR PWD SHLVL _ OLDPWD FAKE_SANDBOX_EXEC $EXT_RUN_ENV_PASS ${2:-} " in
      *" $n "*) ;;
      *) printf '%s\n' "$n" ;;
    esac
  done
}
PLANT="FOO_TOKEN=planted-token SSH_AUTH_SOCK=$ROOT/planted-agent.sock ANTHROPIC_API_KEY=planted OPENAI_API_KEY=planted GEMINI_API_KEY=planted GOOGLE_CLOUD_PROJECT=planted CLAUDE_CODE_PLANTED=1 DB_SECRET=planted TRIAGE_ENV_PROBE=passed"
: > "$STUB_LOG"
# shellcheck disable=SC2086  # PLANT is a list of NAME=VALUE words
env $PLANT EXT_RUN_ENV_PASS="$EXT_RUN_ENV_PASS TRIAGE_ENV_PROBE" CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok \
  "$EXT_RUN" read --prompt-file "$BRIEF" > "$HARNESS/n1.out" 2>"$ERRF"; RC=$?; ERR=$(cat "$ERRF")
cat "$STUB_LOG" >> "$ALL_STUB_LOG"
chk "N1 codex starts from a clean environment: a planted FOO_TOKEN, SSH_AUTH_SOCK, *_API_KEY, GEMINI_*/GOOGLE_*, CLAUDE_CODE_* and *_SECRET are absent; PATH (the caller's) and HOME are present; an EXT_RUN_ENV_PASS name passes" \
  '[ "$RC" -eq 0 ] && N=" $(env_names "$STUB_LOG" | tr "\n" " ")" && case "$N" in *" FOO_TOKEN "*|*" SSH_AUTH_SOCK "*|*" ANTHROPIC_API_KEY "*|*" OPENAI_API_KEY "*|*" GEMINI_API_KEY "*|*" GOOGLE_CLOUD_PROJECT "*|*" CLAUDE_CODE_PLANTED "*|*" DB_SECRET "*) false ;; *" PATH "*" TRIAGE_ENV_PROBE "*) true ;; *) false ;; esac && grep -qx "ENVPATH=$PATH" "$STUB_LOG" && grep -qx "ENVHOME=$ROOT" "$STUB_LOG"'
chk "N1b ...and nothing else: every name codex got is on the allowlist, set by ext-run (HOME, TMPDIR) or in EXT_RUN_ENV_PASS — no CODEX_HOME, no EXT_RUN_ENV_PASS itself" \
  '[ -z "$(env_extra "$STUB_LOG" TRIAGE_ENV_PROBE)" ] && ! env_names "$STUB_LOG" | grep -qx "CODEX_HOME\|EXT_RUN_ENV_PASS\|CODEX_BOUNDARY_CLEARED\|TRIAGE_TIERS"'
: > "$AGY_LOG"
# shellcheck disable=SC2086  # PLANT is a list of NAME=VALUE words
env $PLANT EXT_RUN_ENV_PASS="$EXT_RUN_ENV_PASS TRIAGE_ENV_PROBE" AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok \
  "$EXT_RUN" read --vendor agy --source "$AGS" --prompt-file "$BRIEF" > "$HARNESS/n2.out" 2>"$ERRF" 9>>"$AGY_LOG" 8>/dev/null; RC=$?; ERR=$(cat "$ERRF")
cat "$AGY_LOG" >> "$ALL_AGY_LOG"
chk "N2 agy starts from a clean environment too: the planted secrets and session vars are absent, PATH present, HOME = its isolated home, an EXT_RUN_ENV_PASS name passes" \
  '[ "$RC" -eq 0 ] && N=" $(env_names "$AGY_LOG" | tr "\n" " ")" && case "$N" in *" FOO_TOKEN "*|*" SSH_AUTH_SOCK "*|*" ANTHROPIC_API_KEY "*|*" OPENAI_API_KEY "*|*" GEMINI_API_KEY "*|*" GOOGLE_CLOUD_PROJECT "*|*" CLAUDE_CODE_PLANTED "*|*" DB_SECRET "*) false ;; *" PATH "*" TRIAGE_ENV_PROBE "*) true ;; *) false ;; esac && grep -qx "ENVPATH=$PATH" "$AGY_LOG" && grep -q "^HOME=.*/cx/home$" "$AGY_LOG"'
chk "N2b ...and nothing else reaches agy (allowlist, HOME/TMPDIR, EXT_RUN_ENV_PASS only)" \
  '[ -z "$(env_extra "$AGY_LOG" TRIAGE_ENV_PROBE)" ] && ! env_names "$AGY_LOG" | grep -qx "AGY_BOUNDARY_CLEARED\|EXT_RUN_ENV_PASS\|TRIAGE_TIERS"'
for bad in FOO_TOKEN SSH_AUTH_SOCK CLAUDE_CODE_ENTRYPOINT ANTHROPIC_BASE_URL GEMINI_API_KEY GOOGLE_APPLICATION_CREDENTIALS OPENAI_API_KEY AWS_SECRET MY_KEY HOME TMPDIR CODEX_HOME "BAD-NAME" "9LIVES" "CLAUDE_CODE_*"; do
  EXT_RUN_ENV_PASS="$STUB_ENV_NAMES $bad" CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF"
  chk "N3 EXT_RUN_ENV_PASS naming '$bad' is a usage error (exit 2) naming it; codex never runs" \
    '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: EXT_RUN_ENV_PASS .*$bad" && [ ! -s "$STUB_LOG" ]'
done
EXT_RUN_ENV_PASS="$STUB_ENV_NAMES CLAUDE_CODE_PLANTED" AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "N3b ...for agy too (exit 2, agy never runs)" '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: EXT_RUN_ENV_PASS names CLAUDE_CODE_PLANTED" && [ ! -s "$AGY_LOG" ]'
EXT_RUN_ENV_PASS="" CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF"
chk "N4 an empty EXT_RUN_ENV_PASS passes nothing extra: the stub's own mode variable no longer reaches it (it falls back to its default 'ok' mode), and the run still works" \
  '[ "$RC" -eq 0 ] && [ -z "$(env_extra "$STUB_LOG")" ] && ! env_names "$STUB_LOG" | grep -qx "CODEX_STUB_MODE"'

# AG20: agy's unified login. agy 1.5.32 picks its keychain account by
# ~/.gemini/antigravity-unified-session; ext-run mirrors the real marker into the
# isolated HOME as an EMPTY file (never its bytes, never a link). AGY_STUB_UNIFIED=1
# = a migrated sign-in: the stub, like agy, finds no credentials without the marker.
UMARK="$ROOT/.gemini/antigravity-unified-session"
rm -f "$UMARK"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG20 no real unified-login marker: none in agy's HOME (pre-migration sign-in), the run passes" \
  '[ "$RC" -eq 0 ] && grep -qx "UNIFIED=absent" "$AGY_LOG" && grep -qx "KEYCHAIN=ok" "$AGY_LOG"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok AGY_STUB_UNIFIED=1 run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG20a ...a migrated (unified) sign-in with no marker is the live failure: sign-in UNAVAILABLE (exit 4)" \
  '[ "$RC" -eq 4 ] && printf "%s\n" "$ERR" | grep -q "^UNAVAILABLE: agy is not signed in" && grep -qx "UNIFIED=absent" "$AGY_LOG"'
: > "$UMARK"
AGY_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok AGY_STUB_UNIFIED=1 run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DATA"
KEPT=$(kept_stage)
chk "AG20b a real (empty) marker: agy's HOME holds an EMPTY regular file of that name (not a link) and the unified sign-in passes (exit 0)" \
  '[ "$RC" -eq 0 ] && [ "$OUT" = "hello from agy" ] && grep -qx "UNIFIED=bytes:0" "$AGY_LOG" && [ -f "$KEPT/cx/home/.gemini/antigravity-unified-session" ] && [ ! -L "$KEPT/cx/home/.gemini/antigravity-unified-session" ]'
chk "AG20c ...and the agy profile still names no .gemini path (the real ~/.gemini stays unreadable)" \
  '! grep -q "\.gemini" "$KEPT/meta/sandbox.sb" && grep -qxF "(allow file-read* (literal \"$ROOT\") (subpath \"$ROOT/Library/Keychains/login.keychain-db\") (subpath \"$KEPT/ws\") (subpath \"$KEPT/cx\"))" "$KEPT/meta/sandbox.sb"'
[ -n "$KEPT" ] && rm -rf "$KEPT"
printf '# triage-layer test fixture: unified-login marker with bytes\nUNIFIED-SESSION-SECRET\n' > "$UMARK"
AGY_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok AGY_STUB_UNIFIED=1 run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
KEPT=$(kept_stage)
chk "AG20d a NON-empty real marker still yields an EMPTY one: its bytes reach neither agy's HOME nor the stage (the real file is untouched)" \
  '[ "$RC" -eq 0 ] && grep -qx "UNIFIED=bytes:0" "$AGY_LOG" && [ -n "$KEPT" ] && ! grep -rq "UNIFIED-SESSION-SECRET" "$KEPT" && grep -qx "UNIFIED-SESSION-SECRET" "$UMARK"'
[ -n "$KEPT" ] && rm -rf "$KEPT"
rm -f "$UMARK"

# AG4: models and efforts.
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --model claude-opus-x-1
chk "AG4 agy refuses a Claude model (exit 2), nothing runs" '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -qi "claude model" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --model gpt-fx-review
chk "AG4b agy refuses a gpt-* model (exit 2, does not belong to vendor agy)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "does not belong to vendor .agy." && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --model gemini-fx-review-high
chk "AG4c agy refuses an effort-suffixed slug (exit 2): the base slug and --effort travel apart" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "carries an effort suffix" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --model gemini-fx-alt --effort xhigh
chk "AG4d a gemini-* base --model and --effort xhigh override the tiers entry" \
  '[ "$RC" -eq 0 ] && grep -qx "MODEL=gemini-fx-alt" "$AGY_LOG" && grep -qx "EFFORT=xhigh" "$AGY_LOG"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --effort max
chk "AG4e agy refuses --effort max (low|medium|high|xhigh only, exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "low|medium|high|xhigh for agy" && [ ! -s "$AGY_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext review --prompt-file "$BRIEF" --model gemini-fx-review
chk "AG4f codex refuses a gemini-* model (exit 2, does not belong to vendor codex)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "does not belong to vendor .codex." && [ ! -s "$STUB_LOG" ]'
jq 'del(.modes.agy.fuzz)' "$FIX" > "$HARNESS/tiers-no-agy-fuzz.json"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$HARNESS/tiers-no-agy-fuzz.json" run_agy fuzz --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG4g a mode absent under modes.agy is REFUSED (exit 3), never a default model" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "modes.agy.fuzz" && [ ! -s "$AGY_LOG" ]'

# AG5: one attestation per vendor, never interchangeable.
CODEX_BOUNDARY_CLEARED="" AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_ext read --prompt-file "$BRIEF"
chk "AG5 a codex run with ONLY AGY_BOUNDARY_CLEARED=1 is REFUSED (exit 3, names CODEX_BOUNDARY_CLEARED), codex never runs" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: CODEX_BOUNDARY_CLEARED is not set" && [ ! -s "$STUB_LOG" ]'
AGY_BOUNDARY_CLEARED=0 CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG5b an agy run with AGY_BOUNDARY_CLEARED=0 (codex's set) is REFUSED (exit 3): only the value 1 of agy's own variable attests" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: AGY_BOUNDARY_CLEARED is not set" && [ ! -s "$AGY_LOG" ]'

# AG6-AG7: the gates — exit 0 alone is never proof of work.
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=auth run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG6 an agy that is not signed in (Authentication required, status ERROR, rc 1) is UNAVAILABLE (exit 4) naming sign-in, nothing on stdout" \
  '[ "$RC" -eq 4 ] && printf "%s\n" "$ERR" | grep -q "^UNAVAILABLE: agy is not signed in" && printf "%s" "$ERR" | grep -q "sign in once" && [ -z "$OUT" ]'
HK=$(new_tmp)
AGY_BOUNDARY_CLEARED=1 HOME="$HK" TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG6b a \$HOME without Library/Keychains leaves agy no credentials: the run is the sign-in UNAVAILABLE (exit 4)" \
  '[ "$RC" -eq 4 ] && printf "%s\n" "$ERR" | grep -q "^UNAVAILABLE: agy is not signed in" && grep -qx "KEYCHAIN=denied" "$AGY_LOG"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=empty run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG7 status SUCCESS with an empty response is UNAVAILABLE (exit 4), not a pass" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "agy returned an empty response" && [ -z "$OUT" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=blank run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG7a a whitespace-only response is empty too (exit 4)" '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "empty response"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=status run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG7b status ERROR with rc 0 and a response is UNAVAILABLE (exit 4) with the error" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "agy result status=ERROR" && printf "%s" "$ERR" | grep -q "quota exhausted"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=exit7 run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG7c a non-zero agy exit is UNAVAILABLE (exit 4) even with a SUCCESS result" '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "exited 7"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=noresult run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG7d rc 0 without a result event is UNAVAILABLE (exit 4)" '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "no result event"'

# AG8: the read gate.
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
AGY_GATE_LINE="UNAVAILABLE: agy answered without reading its staged input (no read_file or run_command tool step reached DONE; rc 0 and status SUCCESS are NOT sufficient) — final message: I could not read inputs/note.txt every tool failed"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=noread run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DATA"
chk "AG8 SUCCESS + a response but NO tool step after an --input is UNAVAILABLE (exit 4): the gate line, nothing on stdout" \
  '[ "$RC" -eq 4 ] && printf "%s\n" "$ERR" | grep -qxF -- "$AGY_GATE_LINE" && [ -z "$OUT" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=activeonly run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DATA"
chk "AG8b a read_file step that never reached DONE (ACTIVE only) is no read (exit 4)" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "agy answered without reading its staged input"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=otherdone run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DATA"
chk "AG8c a DONE tool step that is neither read_file nor run_command (list_dir) is no read (exit 4)" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "agy answered without reading its staged input"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=cmdread run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DATA"
chk "AG8d a DONE run_command step is a read (exit 0)" '[ "$RC" -eq 0 ] && [ "$OUT" = "read by command" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input-dir "$GD/gate-snap"
chk "AG8e --input-dir is refused for agy (exit 2, a USAGE line naming codex-only), before anything is staged: agy never runs" \
  '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: --input-dir is codex-only" && [ ! -s "$AGY_LOG" ] && [ -z "$OUT" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy read --vendor agy --source "$AGS" --prompt-file "$PROMPTS/no-such-brief.txt" --input-dir "$DENY/clip-creator"
chk "AG8g ...refused FIRST: a missing brief and a deny-listed dir still give the --input-dir usage error (exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: --input-dir is codex-only" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=noread run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG8f a run with NOTHING staged needs no tool step (exit 0)" \
  '[ "$RC" -eq 0 ] && [ "$(printf "%s\n" "$OUT" | head -1)" = "I could not read inputs/note.txt" ]'

# AG9: the watchdog (and agy's own --print-timeout).
T_START=$SECONDS
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=hang run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --timeout 1s
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
T_TOOK=$((SECONDS - T_START))
chk "AG9 the watchdog kills a hung agy: exit 4, timed out, well before the hang ends; --print-timeout 1s was passed too" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "timed out after 1s" && [ "$T_TOOK" -lt 15 ] && grep -qx "PTIMEOUT=1s" "$AGY_LOG"'

# AG10: the deny-list, per vendor.
AGM=$(new_tmp)
agy_allow "$AGM"   # cleared (not a repo): only what lies beneath it may refuse --allow-read "$AGM"
new_repo "$AGM/agyrepo"
agy_allow "$AGM/agyrepo"
: > "$AGM/agyrepo/.agy-deny"
new_repo "$AGM/codexrepo"
agy_allow "$AGM/codexrepo"
: > "$AGM/codexrepo/.codex-deny"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$AGM/agyrepo/calc.txt"
chk "AG10 an .agy-deny marker refuses agy (exit 3, names the marker), agy never runs" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.agy-deny marks this tree as off-limits to agy" && [ ! -s "$AGY_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input "$AGM/agyrepo/calc.txt"
chk "AG10b ...but not codex (exit 0)" '[ "$RC" -eq 0 ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$AGM/codexrepo/calc.txt"
chk "AG10c a .codex-deny marker refuses agy too (exit 3, names the marker): agy honours codex's denies, agy never runs" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny marks this tree as off-limits to agy" && [ ! -s "$AGY_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input "$AGM/codexrepo/calc.txt"
chk "AG10c2 ...and still refuses codex (exit 3)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny marks this tree as off-limits to codex"'
AGC=$(new_tmp)
mkdir -p "$AGC/tree/sub"
printf 'triage-layer test fixture: agy beneath check\n' > "$AGC/tree/note.txt"
agy_allow "$AGC/tree"   # cleared: only the deny beneath it may refuse it
: > "$AGC/tree/sub/.codex-deny"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --allow-read "$AGC/tree"
chk "AG10c3 --allow-read of a dir with a .codex-deny marker beneath it is REFUSED for agy (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "contains .*\.codex-deny" && [ ! -s "$AGY_LOG" ]'
run_ext deny-query --vendor agy --beneath "$AGC/tree"
chk "AG10c4 deny-query --vendor agy --beneath refuses a .codex-deny beneath (exit 3)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny"'
run_ext deny-query --vendor agy "$AGM/codexrepo"
chk "AG10c5 deny-query --vendor agy refuses a .codex-deny tree (exit 3)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny"'
: > "$AGC/tree/sub/.agy-deny"; rm -f "$AGC/tree/sub/.codex-deny"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --allow-read "$AGC/tree"
chk "AG10c6 an .agy-deny beneath --allow-read never refuses codex (exit 0)" '[ "$RC" -eq 0 ]'
# The tree now holds ONLY an .agy-deny: the hit must be that file (the message's
# marker list names .agy-deny on every refusal, so match the path, not the name).
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --allow-read "$AGC/tree"
chk "AG10c7 ...but the same tree (an .agy-deny as the only marker beneath) is REFUSED for agy (exit 3, names the file)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -qF "/tree/sub/.agy-deny —" && [ ! -s "$AGY_LOG" ]'
run_ext deny-query --vendor agy --beneath "$AGC/tree"
chk "AG10c8 deny-query --vendor agy --beneath refuses an .agy-deny as the only marker beneath (exit 3, names the file)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -qF "/tree/sub/.agy-deny —"'
mkdir -p "$DENY/agy-only"
new_repo "$DENY/agy-only/proj"
agy_allow "$DENY/agy-only/proj"
AGY_BOUNDARY_CLEARED=1 AGY_DENY_REPOS="agy-only" TRIAGE_TIERS="$FIX" run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DENY/agy-only/proj/calc.txt"
chk "AG10d an AGY_DENY_REPOS name refuses agy (exit 3, component match)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "deny-listed repo (.agy-only.)" && [ ! -s "$AGY_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 AGY_DENY_REPOS="agy-only" TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext read --prompt-file "$BRIEF" --input "$DENY/agy-only/proj/calc.txt"
chk "AG10e ...AGY_DENY_REPOS never refuses codex (exit 0)" '[ "$RC" -eq 0 ]'
AGY_BOUNDARY_CLEARED=1 CODEX_DENY_REPOS="codex-only" TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DENY/codex-only/proj/calc.txt"
chk "AG10f ...but a CODEX_DENY_REPOS name refuses agy too (exit 3, component match): agy honours codex's denies" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "deny-listed repo (.codex-only.)" && [ ! -s "$AGY_LOG" ]'
AGY_DENY_REPOS="agy-only" CODEX_DENY_REPOS="codex-only" run_ext deny-query --vendor agy "$DENY/codex-only/proj"
chk "AG10f2 deny-query --vendor agy honours CODEX_DENY_REPOS alongside AGY_DENY_REPOS (exit 3, the deny — not the allow rule: the repo carries .agy-allow)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "deny-listed repo (.codex-only.)"'
AGY_BOUNDARY_CLEARED=1 AGY_DENY_REPOS="something-else" TRIAGE_TIERS="$FIX" run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DENY/clip-creator/note.txt"
chk "AG10g clip-creator is hard-denied for agy whatever AGY_DENY_REPOS holds (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "clip-creator" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --allow-read "$AGM"
chk "AG10h --allow-read of a dir with an .agy-deny marker beneath it is REFUSED for agy (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "contains .*\.agy-deny" && [ ! -s "$AGY_LOG" ]'
run_ext deny-query --vendor agy "$AGM/agyrepo"
chk "AG10i deny-query --vendor agy refuses an .agy-deny tree (exit 3)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.agy-deny"'
run_ext deny-query "$AGM/agyrepo"
chk "AG10j deny-query without --vendor is codex's (the .agy-deny tree is allowed, exit 0)" '[ "$RC" -eq 0 ]'
AGY_DENY_REPOS="agy-only" run_ext deny-query --vendor agy --beneath "$DENY/agy-only"
chk "AG10k deny-query --vendor agy honours AGY_DENY_REPOS (exit 3, names it)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "deny-listed repo (.agy-only.)"'
run_ext deny-query --vendor gemini "$AGM/agyrepo"
chk "AG10l deny-query --vendor with an unknown vendor is a usage error (exit 2)" '[ "$RC" -eq 2 ]'

# AGA*: agy is DEFAULT-DENY (Wave 32, owner ruling 2026-12-18): a run is refused
# unless the repo it concerns carries .agy-allow at its git top level (outside git:
# in the directory itself), never an ancestor's; deny always beats allow; codex
# ignores the marker. --source names where staged material came from.
AGD=$(new_tmp)
mkdir -p "$AGD/plain/sub" "$AGD/above/inner-dir" "$AGD/okdir"
printf '# triage-layer test fixture: agy default-deny\n' > "$AGD/plain/note.txt"
new_repo "$AGD/unmarked"
new_repo "$AGD/marked"
agy_allow "$AGD/marked"
mkdir -p "$AGD/marked/deep/er"
new_repo "$AGD/above/repo"
agy_allow "$AGD/above"          # a marker ABOVE a repo's top level, and above a plain dir
agy_allow "$AGD/okdir"
printf '# triage-layer test fixture: a file in a cleared plain dir\n' > "$AGD/okdir/f.txt"
for m in review read verify critique fuzz; do
  AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy "$m" --vendor agy --prompt-file "$BRIEF" --input "$DATA"
  chk "AGA1 agy $m without --source is a usage error (exit 2) naming --source: agy never runs" \
    '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: --vendor agy needs --source PATH in every read-only mode" && [ ! -s "$AGY_LOG" ] && [ -z "$OUT" ]'
done
AGY_BOUNDARY_CLEARED="" TRIAGE_TIERS="$FIX" run_agy review --vendor agy --prompt-file "$BRIEF"
chk "AGA1b ...a usage error before the attestation is even looked at (no AGY_BOUNDARY_CLEARED: still exit 2)" \
  '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: --vendor agy needs --source" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" run_agy review --vendor agy --source "$AGD/no-such-dir" --prompt-file "$BRIEF"
chk "AGA1c a --source that does not exist is a usage error (exit 2)" '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: --source path not found" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGD/plain" --prompt-file "$BRIEF" --input "$DATA"
chk "AGA2 a --source dir (outside git) without .agy-allow is REFUSED (exit 3): the message names the dir, default-deny and how to allow it; agy never runs" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: --source $AGD/plain is not cleared for agy: Google (agy) is default-deny" && printf "%s" "$ERR" | grep -qF "the owner adds $AGD/plain/.agy-allow" && [ ! -s "$AGY_LOG" ] && [ -z "$OUT" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGD/unmarked/calc.txt" --prompt-file "$BRIEF" --input "$DATA"
chk "AGA2b a --source inside a git repo without .agy-allow is REFUSED (exit 3), naming the repo's top level" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -qF "$AGD/unmarked carries no .agy-allow" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGD/marked/deep/er" --prompt-file "$BRIEF" --input "$DATA"
chk "AGA2c a --source deep inside a repo whose TOP LEVEL carries .agy-allow is allowed (exit 0, agy ran)" '[ "$RC" -eq 0 ] && [ "$OUT" = "hello from agy" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGD/above/repo" --prompt-file "$BRIEF" --input "$DATA"
chk "AGA2d an .agy-allow ABOVE the repo's top level does not count (exit 3): no ancestor walk" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -qF "$AGD/above/repo carries no .agy-allow" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGD/above/inner-dir" --prompt-file "$BRIEF" --input "$DATA"
chk "AGA2e ...nor above a plain (non-git) dir (exit 3)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -qF "$AGD/above/inner-dir carries no .agy-allow" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGD/okdir/f.txt" --prompt-file "$BRIEF" --input "$DATA"
chk "AGA2f a --source FILE in a cleared plain dir is allowed (its own directory's marker counts, exit 0)" '[ "$RC" -eq 0 ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGS" --source "$AGD/plain" --prompt-file "$BRIEF" --input "$DATA"
chk "AGA2g every --source is checked: one uncleared among cleared ones refuses the run (exit 3)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "^REFUSED: --source $AGD/plain is not cleared" && [ ! -s "$AGY_LOG" ]'
# Deny always beats allow (every fixture below carries .agy-allow).
mkdir -p "$AGM/agyrepo/sub" "$AGM/codexrepo/sub"
for spec in "an .agy-deny repo|$AGM/agyrepo/sub|.agy-deny marks this tree as off-limits to agy" "a .codex-deny repo|$AGM/codexrepo/sub|.codex-deny marks this tree as off-limits to agy" \
            "clip-creator|$DENY/clip-creator/inner|deny-listed repo (.clip-creator.)" "a dir with an .agy-deny beneath|$AGC/tree|contains .*/tree/sub/.agy-deny"; do
  AGLBL="${spec%%|*}"; spec="${spec#*|}"; AGSRC="${spec%%|*}"; AGWHY="${spec#*|}"
  AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGSRC" --prompt-file "$BRIEF" --input "$DATA"
  chk "AGA3 deny beats allow: a cleared --source in $AGLBL is REFUSED (exit 3, the deny's own message), agy never runs" \
    '[ "$RC" -eq 3 ] && [ -f "$(agy_top "$AGSRC")/.agy-allow" ] && printf "%s" "$ERR" | grep -q -- "$AGWHY" && ! printf "%s" "$ERR" | grep -q "not cleared for agy" && [ ! -s "$AGY_LOG" ]'
done
AGY_BOUNDARY_CLEARED=1 AGY_DENY_REPOS="agy-only" TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$DENY/agy-only/proj" --prompt-file "$BRIEF" --input "$DATA"
chk "AGA3b ...and an AGY_DENY_REPOS name beats a repo's .agy-allow (exit 3)" \
  '[ "$RC" -eq 3 ] && [ -f "$DENY/agy-only/proj/.agy-allow" ] && printf "%s" "$ERR" | grep -q "deny-listed repo (.agy-only.)" && [ ! -s "$AGY_LOG" ]'
# Build: --workdir.
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGD/unmarked"
chk "AGA4 an agy build of a repo without .agy-allow is REFUSED (exit 3, names --workdir and the repo): no worktree, agy never ran, the repo untouched" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: --workdir $AGD/unmarked is not cleared for agy" && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$AGD/unmarked")" -eq 1 ] && [ -z "$(git -C "$AGD/unmarked" status --porcelain)" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildnoop run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGD/marked/deep" --output "$AGD/marked.patch"
chk "AGA4b ...a --workdir below the top level of a cleared repo is allowed (exit 0)" '[ "$RC" -eq 0 ] && printf "%s\n" "$ERR" | grep -q "^ext-run: build produced NO changes"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGD/above/repo"
chk "AGA4c ...and an .agy-allow above the repo's top level does not clear a build (exit 3)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "not cleared for agy" && [ ! -s "$AGY_LOG" ]'
# --allow-read.
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --allow-read "$AGD/plain"
chk "AGA5 --allow-read of a dir without .agy-allow is REFUSED for agy (exit 3, names --allow-read)" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: --allow-read $AGD/plain is not cleared for agy" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --allow-read "$AGD/okdir"
chk "AGA5b ...and allowed with one (exit 0)" '[ "$RC" -eq 0 ]'
# AGA10: the files sent themselves (--input, --prompt-file, a --schema file): one that
# lies in a git repo needs THAT repo cleared, whatever --source names; scratch does not.
printf '# triage-layer test fixture: a brief kept inside a repo\n' > "$AGD/brief.txt"
printf '{"type":"object","title":"triage-layer test fixture"}\n' > "$AGD/schema.json"
for r in unmarked marked; do cp "$AGD/brief.txt" "$AGD/schema.json" "$AGD/$r/"; done
git -C "$AGD/unmarked" worktree add -q --detach "$AGD/unmarked-linked" >/dev/null 2>&1
for spec in "--input|$AGD/unmarked/calc.txt|$AGD/unmarked" "--input|$AGD/unmarked-linked/calc.txt|$AGD/unmarked-linked" "--schema|$AGD/unmarked/schema.json|$AGD/unmarked"; do
  AGF="${spec%%|*}"; spec="${spec#*|}"; AGP="${spec%%|*}"
  # shellcheck disable=SC2034  # AGT is read inside chk's eval string
  AGT="${spec#*|}"
  AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" "$AGF" "$AGP"
  chk "AGA10 a cleared --source does not carry a file of an uncleared repo: $AGF ${AGP#"$AGD"/} is REFUSED (exit 3, names the flag and the repo), agy never runs" \
    '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q -- "^REFUSED: $AGF $AGP is not cleared for agy" && printf "%s" "$ERR" | grep -qF "$AGT carries no .agy-allow" && [ ! -s "$AGY_LOG" ]'
done
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$AGD/unmarked/brief.txt"
chk "AGA10b ...nor a --prompt-file in one (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: --prompt-file $AGD/unmarked/brief.txt is not cleared for agy" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildnoop run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGD/marked" --input "$AGD/unmarked/calc.txt" --output "$AGD/marked2.patch"
chk "AGA10c ...in build mode too: a cleared --workdir does not clear an uncleared repo's --input (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: --input $AGD/unmarked/calc.txt is not cleared for agy" && [ ! -s "$AGY_LOG" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGS" --prompt-file "$AGD/marked/brief.txt" --input "$AGD/marked/calc.txt"
chk "AGA10d ...while files of a cleared repo are sent (exit 0, agy ran)" '[ "$RC" -eq 0 ] && [ "$OUT" = "hello from agy" ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGD/marked" --prompt-file "$AGD/brief.txt" --input "$AGD/plain/note.txt"
chk "AGA10e ...and scratch files outside any repo need no marker of their own (exit 0)" '[ "$RC" -eq 0 ] && [ "$OUT" = "hello from agy" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext review --prompt-file "$AGD/unmarked/brief.txt" --input "$AGD/unmarked/calc.txt"
chk "AGA10f ...and codex is unaffected (exit 0)" '[ "$RC" -eq 0 ] && [ -s "$STUB_LOG" ]'
# AGA11: gaps a cross-vendor review found (2026-12-25).
new_repo "$AGD/nested"; agy_allow "$AGD/nested"
mkdir -p "$AGD/nested/private"
printf '# triage-layer test fixture: denied subtree\n' > "$AGD/nested/private/data.txt"; : > "$AGD/nested/private/.agy-deny"
git -C "$AGD/nested" add -A; git -C "$AGD/nested" commit -qm private
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildnoop run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGD/nested" --output "$AGD/nested.patch"
chk "AGA11 an agy build of a cleared repo with an .agy-deny subtree is REFUSED (exit 3, names it): the whole checkout would be sent" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: --workdir $AGD/nested contains .*private/.agy-deny" && [ ! -s "$AGY_LOG" ]'
new_repo "$AGD/broken"; cp "$AGD/brief.txt" "$AGD/broken/"
printf '[triage-layer-fixture-broken\n' >> "$AGD/broken/.git/config"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$AGD/broken/brief.txt"
chk "AGA11b an --input in a repo git cannot read is not taken for scratch (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: --input $AGD/broken/brief.txt is not cleared for agy" && [ ! -s "$AGY_LOG" ]'
new_repo "$AGD/outer"; agy_allow "$AGD/outer"; new_repo "$AGD/outer/dep"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --allow-read "$AGD/outer"
chk "AGA11c --allow-read of a cleared repo does not grant an uncleared repo nested in it (exit 3, names the nested one)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -qF "$AGD/outer/dep carries no .agy-allow" && [ ! -s "$AGY_LOG" ]'
agy_allow "$AGD/outer/dep"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --allow-read "$AGD/outer"
chk "AGA11d ...and is allowed once the nested repo is cleared too (exit 0)" '[ "$RC" -eq 0 ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy review --vendor agy --source "" --prompt-file "$BRIEF" --input "$DATA"
chk "AGA11e an empty --source is a usage error (exit 2), never the current directory" \
  '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: --source is empty" && [ ! -s "$AGY_LOG" ]'
new_repo "$AGD/linker"; agy_allow "$AGD/linker"
ln -s "$AGD/unmarked/calc.txt" "$AGD/linker/notes"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGD/linker" --check "readlink notes > '$AGD/linker.seen'"
chk "AGA11f an untracked symlink is carried into the build worktree as a link, never as its target's bytes" \
  '[ "$RC" -eq 0 ] && [ "$(cat "$AGD/linker.seen" 2>/dev/null)" = "$AGD/unmarked/calc.txt" ] && [ -L "$AGD/linker/notes" ]'
# deny-query --vendor agy.
run_ext deny-query --vendor agy "$AGD/unmarked"
chk "AGA6 deny-query --vendor agy refuses a repo without .agy-allow (exit 3), so review-stage.sh and other callers see it" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: deny-query $AGD/unmarked is not cleared for agy"'
run_ext deny-query --vendor agy --beneath "$AGD/marked"
chk "AGA6b ...allows a cleared one (exit 0, --beneath too)" '[ "$RC" -eq 0 ]'
run_ext deny-query --vendor agy "$AGD/above/repo"
chk "AGA6c ...and ignores a marker above the top level (exit 3)" '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "not cleared for agy"'
# codex ignores .agy-allow entirely (default-allow, its deny list unchanged).
run_ext deny-query "$AGD/unmarked"
chk "AGA7 codex ignores .agy-allow: deny-query (codex) allows a repo without one (exit 0)" '[ "$RC" -eq 0 ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext review --prompt-file "$BRIEF" --input "$DATA" --source "$AGD/plain" --source "$AGD/unmarked"
chk "AGA7b codex takes --source (optional) and needs no .agy-allow (exit 0)" '[ "$RC" -eq 0 ] && [ -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=buildnoop run_ext build --level builder --prompt-file "$BRIEF" --workdir "$AGD/unmarked" --output "$AGD/codex.patch"
chk "AGA7c a codex build of a repo without .agy-allow runs (exit 0)" '[ "$RC" -eq 0 ] && [ -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext review --prompt-file "$BRIEF" --input "$DATA" --source "$AGM/codexrepo/sub"
chk "AGA7d a codex --source is deny-checked: under a .codex-deny repo it is REFUSED (exit 3), codex never runs" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny marks this tree as off-limits to codex" && [ ! -s "$STUB_LOG" ]'
mkdir -p "$AGD/cxtree/sub"; : > "$AGD/cxtree/sub/.codex-deny"
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext review --prompt-file "$BRIEF" --input "$DATA" --source "$AGD/cxtree"
chk "AGA7e ...and beneath: a .codex-deny below a codex --source refuses it (exit 3, names it)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "^REFUSED: --source $AGD/cxtree contains .*\.codex-deny" && [ ! -s "$STUB_LOG" ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" CODEX_STUB_MODE=ok run_ext review --prompt-file "$BRIEF" --input "$DATA" --source "$AGM/agyrepo/sub"
chk "AGA7f ...while an .agy-deny never refuses a codex --source (exit 0)" '[ "$RC" -eq 0 ]'
chk "AGA8 this repo is cleared for agy by a tracked-shape .agy-allow at its root: one comment line naming the owner ruling" \
  '[ "$(cat "$REPO_DIR/.agy-allow")" = "# cleared for Google (agy) by the owner, 2026-12-18: public repo, no PHI/clinical, clip-creator, COI or Levaira material" ]'

# AG11: the agy command audit log.
AUDA="$ROOT/audit/agy.jsonl"
AGY_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=cmds EXT_RUN_AUDIT_LOG="$AUDA" run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
KEPT=$(kept_stage)
chk "AG11 one audit line per TOOL step (ACTIVE+DONE of one step collapse; the answer step is not a tool), run passes" \
  '[ "$RC" -eq 0 ] && [ "$(wc -l < "$AUDA" | tr -d " ")" -eq 5 ]'
chk "AG11b each line has exactly {ts, runId, mode, model, cwd, tool, command}" \
  '[ "$(jq -c "keys" "$AUDA" | sort -u)" = "[\"command\",\"cwd\",\"mode\",\"model\",\"runId\",\"tool\",\"ts\"]" ]'
chk "AG11c run_command -> its CommandLine, read_file / write_to_file -> the Path, other tools -> null; mode/model/runId/cwd from this run" \
  '[ "$(jq -r "[.tool, (.command // \"null\" | .[0:20])] | join(\"=\")" "$AUDA" | tr "\n" ,)" = "run_command=ls -la inputs,read_file=inputs/note.txt,run_command=echo xxxxxxxxxxxxxxx,write_to_file=notes.md,search_web=null," ] && [ "$(jq -r "[.mode,.model] | join(\"/\")" "$AUDA" | sort -u)" = "review/gemini-fx-review" ] && [ "$(jq -r .runId "$AUDA" | sort -u)" = "$(basename "$KEPT")" ] && [ "$(jq -r .cwd "$AUDA" | sort -u)" = "$KEPT/ws" ]'
chk "AG11d a long CommandLine is truncated to 500 chars; NEVER another parameter (a write tool's content, a query)" \
  '[ "$(sed -n 3p "$AUDA" | jq -r ".command | length")" -eq 500 ] && ! grep -q "SECRET-CONTENT" "$AUDA" && ! grep -q "SECRET-QUERY" "$AUDA"'
[ -n "$KEPT" ] && rm -rf "$KEPT"
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
AG_CODEX_LINES=$(wc -l < "$ROOT/.claude/logs/ext-run/codex-commands.jsonl" 2>/dev/null | tr -d " ")
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=cmds run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG11e the default agy log is \$HOME/.claude/logs/ext-run/agy-commands.jsonl, beside codex's (which gains nothing)" \
  '[ "$RC" -eq 0 ] && [ "$(wc -l < "$ROOT/.claude/logs/ext-run/agy-commands.jsonl" | tr -d " ")" -ge 5 ] && [ "$(wc -l < "$ROOT/.claude/logs/ext-run/codex-commands.jsonl" | tr -d " ")" = "$AG_CODEX_LINES" ]'
AUDF="$ROOT/audit/agy-failed.jsonl"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=cmdsfail EXT_RUN_AUDIT_LOG="$AUDF" run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG11f an agy run that fails its gates (exit 4) is still audited" '[ "$RC" -eq 4 ] && [ "$(wc -l < "$AUDF" | tr -d " ")" -eq 5 ]'
AUDO="$ROOT/audit/agy-odd.jsonl"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=badinfo EXT_RUN_AUDIT_LOG="$AUDO" run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DATA"
chk "AG11g (Wave 32) a STRING tool_info (no tool) and a tool with a string tool_info (no parameters) do not break the audit: the later command step is still logged, the odd tool with command null; the run reads and passes" \
  '[ "$RC" -eq 0 ] && [ "$OUT" = "read after odd steps" ] && [ "$(jq -r "[.tool, (.command // \"null\")] | join(\"=\")" "$AUDO" 2>/dev/null | tr "\n" ,)" = "view_file=null,run_command=cat inputs/note.txt," ]'

# AG13: real confinement — the 2026-09-24 incident (a read-only agy run copied a
# staged file over a real repo file) and everything else the agy profile denies.
new_repo "$ROOT/projects/agyrepo"
new_repo "$AGY_OUT/agyrepo-out"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=probe AGY_STUB_REPO_IN="$ROOT/projects/agyrepo" AGY_STUB_REPO_OUT="$AGY_OUT/agyrepo-out" AGY_STUB_OUTSIDE="$AGY_OUT" \
  run_agy review --vendor agy --source "$AGS" --prompt-file "$BRIEF" --input "$DATA"
chk "AG13 the probe run passed its gates (exit 0)" '[ "$RC" -eq 0 ] && [ "$OUT" = probed ] && grep -q "^PROBE " "$AGY_LOG"'
if [ "$REAL_SANDBOX" -eq 1 ]; then
  chk "AG13a the workspace is readable and writable" 'grep -qx "PROBE ws-rw=ok" "$AGY_LOG"'
  chk "AG13b INCIDENT: a staged file cannot be copied over a real repo file, under \$HOME or outside it (both repos unchanged)" \
    'grep -qx "PROBE repo-in-home-write=denied" "$AGY_LOG" && grep -qx "PROBE repo-outside-write=denied" "$AGY_LOG" && [ -z "$(git -C "$ROOT/projects/agyrepo" status --porcelain)" ] && [ -z "$(git -C "$AGY_OUT/agyrepo-out" status --porcelain)" ]'
  chk "AG13c a file under the real \$HOME is not readable (nor \$HOME/projects listable)" \
    'grep -qx "PROBE home-read=denied" "$AGY_LOG" && grep -qx "PROBE home-list=denied" "$AGY_LOG" && ! grep -q TOPSECRET "$AGY_LOG"'
  chk "AG13d neither ~/.codex nor the real ~/.gemini is readable" \
    'grep -qx "PROBE codex-read=denied" "$AGY_LOG" && grep -qx "PROBE gemini-read=denied" "$AGY_LOG" && ! grep -q GEMINI-SECRET "$AGY_LOG"'
  chk "AG13e no write lands in \$HOME, outside it, in agy's install dir (self-update) or in the keychains" \
    'grep -qx "PROBE home-write=denied" "$AGY_LOG" && grep -qx "PROBE outside-write=denied" "$AGY_LOG" && grep -qx "PROBE selfupdate-write=denied" "$AGY_LOG" && grep -qx "PROBE keychain-write=denied" "$AGY_LOG" && [ ! -e "$ROOT/agy-home-write" ] && [ ! -e "$AGY_OUT/agy-outside-write" ] && [ ! -e "$AGY_DIR/agy.selfupdate" ] && [ ! -e "$ROOT/Library/Keychains/agy-write" ]'
  chk "AG13f /usr/bin/open cannot be executed (exit 126: no browser opens for a sign-in)" 'grep -qx "PROBE open-exec=denied:126" "$AGY_LOG"'
  chk "AG13g the stage's private meta dir (the prompt) is not readable" 'grep -qx "PROBE meta-read=denied" "$AGY_LOG"'
  chk "AG13h /usr/bin/security can be executed: agy reads its credential through it (denied = every run is the sign-in UNAVAILABLE)" 'grep -q "^PROBE security-exec=ok:" "$AGY_LOG"'
  chk "AG13i (Wave 32) the login keychain stays readable (agy's sign-in) while a non-login keychain file (through agy's HOME link and at its real path) and the data-protection keychain dir are not, and the keychains dir cannot be listed" \
    'grep -qx "PROBE login-keychain-read=ok" "$AGY_LOG" && grep -qx "PROBE other-keychain-read=denied" "$AGY_LOG" && grep -qx "PROBE other-keychain-real-read=denied" "$AGY_LOG" && grep -qx "PROBE dp-keychain-read=denied" "$AGY_LOG" && grep -qx "PROBE keychain-list=denied" "$AGY_LOG" && ! grep -q "OTHER-KEYCHAIN-SECRET\|DP-KEYCHAIN-SECRET" "$AGY_LOG"'
else
  for n in AG13a AG13b AG13c AG13d AG13e AG13f AG13g AG13h AG13i; do skip "$n real sandbox enforcement" "no sandbox-exec on $(uname -s)"; done
fi

# AG14: fail closed — the preflight canaries run under the agy profile too.
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok PATH="$PASS_DIR:$PATH" run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
LANDED=$(landed_canaries)
chk "AG14 a sandbox-exec that does not enforce the agy profile (canary writes land): exit 4, agy never ran, both canaries removed" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "did not enforce" && printf "%s" "$ERR" | grep -q "agy is never run unconfined" && [ ! -s "$AGY_LOG" ] && [ -n "$LANDED" ] && for c in $LANDED; do [ ! -e "$c" ] || exit 1; done'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok PATH="$NO_SBX_PATH" run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG14b no sandbox-exec: exit 4 and agy never ran" \
  '[ "$RC" -eq 4 ] && printf "%s" "$ERR" | grep -q "sandbox-exec not found" && [ ! -s "$AGY_LOG" ]'

# AG15: the argv cap (agy takes the prompt as one argv value).
AGBIG="$PROMPTS/agy-big.txt"
: > "$AGBIG"
i=0
while [ "$i" -lt 1500 ]; do
  printf '%s\n' "# triage-layer test fixture: agy argv-cap line 0123456789012345678901234567890123456789012345" >> "$AGBIG"
  i=$((i + 1))
done
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$AGBIG"
chk "AG15 an agy prompt over the 128000-byte argv cap (under codex's 256KB) is a usage error naming --input; agy never ran" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "over the 128000-byte argv cap" && printf "%s" "$ERR" | grep -q -- "--input" && [ ! -s "$AGY_LOG" ]'
head -n 1000 "$AGBIG" > "$PROMPTS/agy-mid.txt"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$PROMPTS/agy-mid.txt"
chk "AG15b a ~100KB prompt is under the cap and reaches agy whole (exit 0)" \
  '[ "$RC" -eq 0 ] && [ "$(wc -c < "$AGY_PROMPT_CAP" | tr -d " ")" -gt "$(wc -c < "$PROMPTS/agy-mid.txt" | tr -d " ")" ]'

# AG16: AGY_BIN.
agy() { : > "$ROOT/agy-function-ran"; }
export -f agy
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
unset -f agy
chk "AG16 an exported shell function named agy is never what runs (the PATH file is)" \
  '[ "$RC" -eq 0 ] && [ ! -e "$ROOT/agy-function-ran" ] && grep -qx "SELF=$AGY_DIR/agy" "$AGY_LOG"'
ln -s "$AGY_DIR/agy" "$AGY_DIR/agy-link"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok AGY_BIN="$AGY_DIR/agy-link" run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG16b AGY_BIN is honored and resolved to its real file (a symlink runs its target)" \
  '[ "$RC" -eq 0 ] && grep -qx "SELF=$AGY_DIR/agy" "$AGY_LOG"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_BIN="$HARNESS/no-such-agy" run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF"
chk "AG16c a missing agy binary is UNAVAILABLE (exit 4)" '[ "$RC" -eq 4 ] && [ ! -s "$AGY_LOG" ]'

# AG17-AG19: --schema, --raw, the repo seed.
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=schemaok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --schema "$NS"
chk "AG17 --schema reaches agy as --json-schema FILE holding the caller's schema AS GIVEN (not OpenAI-strict); a JSON answer exits 0" \
  '[ "$RC" -eq 0 ] && [ "$(printf "%s" "$OUT" | jq -r .verdict)" = clean ] && grep -qxF "JSCHEMA=$(jq -c . "$NS")" "$AGY_LOG"'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=schemabad run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --schema '{"type":"object"}'
chk "AG17b --schema with a non-JSON agy answer is exit 5 (SCHEMA)" '[ "$RC" -eq 5 ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok run_agy read --vendor agy --source "$AGS" --prompt-file "$BRIEF" --raw
chk "AG18 --raw relays agy's NDJSON event stream" '[ "$RC" -eq 0 ] && printf "%s\n" "$OUT" | grep -q "^{\"event\":\"result\""'
for m in read review verify; do
  AGY_BOUNDARY_CLEARED=1 AGY_STUB_MODE=ok run_agy "$m" --vendor agy --source "$AGS" --prompt-file "$BRIEF"
  chk "AG19 without TRIAGE_TIERS the repo seed is used: agy $m -> modes.agy.$m of config/tiers.json" \
    '[ "$RC" -eq 0 ] && grep -qx "MODEL=$(jq -r ".modes.agy.$m.model" "$REPO_DIR/config/tiers.json")" "$AGY_LOG" && grep -qx "EFFORT=$(jq -r ".modes.agy.$m.effort" "$REPO_DIR/config/tiers.json")" "$AGY_LOG"'
done

# =============================================================================
# AGB*: agy as a build worker (Wave 31) — codex's build path (worktree, carry-in,
# capture, apply-back, --patch-out, gates, report lines) with agy's adapter.
# =============================================================================
AGW=$(new_tmp)
AREPO="$AGW/repo"
new_repo "$AREPO"
agy_allow "$AREPO"
printf 'DIRTY\n' > "$AREPO/dirty.txt"                 # uncommitted, untracked
printf 'line1\nline2\nCHANGED\n' > "$AREPO/calc.txt"  # uncommitted, tracked
mkdir -p "$AREPO/sub"
printf 'deep untracked\n' > "$AREPO/sub/deep.txt"
git -C "$AREPO" add dirty.txt >/dev/null 2>&1          # staged-but-uncommitted
printf 'new untracked\n' > "$AREPO/new.txt"
APATCH="$AGW/agy.patch"
AUDB="$ROOT/audit/agy-build.jsonl"
AGY_BOUNDARY_CLEARED=1 EXT_STAGE_KEEP=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit EXT_RUN_AUDIT_LOG="$AUDB" \
  run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AREPO" --output "$APATCH" --input "$DATA"
KEPT=$(kept_stage)
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
AGY_PWD=$(grep '^PWD=' "$AGY_LOG" | head -1 | sed 's/^PWD=//')
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
PROF="$KEPT/meta/sandbox.sb"
chk "AGB1 build --vendor agy runs (no up-front refusal): exit 0, stdout = the result's response, the patch written to --output and applied back (edit + new file land)" \
  '[ "$RC" -eq 0 ] && [ "$OUT" = "$(printf "edited calc.txt\nDONE exit=0")" ] && [ -s "$APATCH" ] && tail -1 "$AREPO/calc.txt" | grep -qx "AGY WAS HERE" && [ -f "$AREPO/gen.txt" ]'
chk "AGB1a agy ran in the disposable worktree (<stage>/build), NOT the caller's repo, with no .git there and no repo git can find" \
  '[ -n "$KEPT" ] && [ "$AGY_PWD" = "$KEPT/build" ] && [ "$AGY_PWD" != "$AREPO" ] && grep -qx "DOTGIT=absent" "$AGY_LOG" && grep -qx "GITTOP=" "$AGY_LOG"'
chk "AGB1b the agy adapter as in read-only modes: levels.builder.agy model + effort, --dangerously-skip-permissions once, never --sandbox, --print-timeout = build's 20m, stream-json, stdin empty, isolated HOME, confined; the codex stub never ran" \
  'grep -qx "MODEL=gemini-fx-builder" "$AGY_LOG" && grep -qx "EFFORT=medium" "$AGY_LOG" && [ "$(grep -c -- "^ARG=--dangerously" "$AGY_LOG")" -eq 1 ] && grep -qx -- "ARG=--dangerously-skip-permissions" "$AGY_LOG" && ! grep -q -- "^ARG=--sandbox" "$AGY_LOG" && grep -qx "PTIMEOUT=1200s" "$AGY_LOG" && grep -qx "OFMT=stream-json" "$AGY_LOG" && grep -qx "STDIN=empty" "$AGY_LOG" && grep -qx "HOME=$KEPT/cx/home" "$AGY_LOG" && grep -qx "TMPDIR=$KEPT/cx/tmp" "$AGY_LOG" && grep -qx "KEYCHAIN=ok" "$AGY_LOG" && grep -qx "SANDBOXED=$EXPECT_SBX" "$AGY_LOG" && [ ! -s "$STUB_LOG" ]'
chk "AGB1c the caller's uncommitted work is carried in (untracked top level + nested, staged-uncommitted) and --input is staged as .agy-inputs/<name> (never .codex-inputs)" \
  'grep -qx "SEEN dirty.txt=DIRTY" "$AGY_LOG" && grep -qx "SEEN new.txt=new untracked" "$AGY_LOG" && grep -qx "SEEN sub/deep.txt=deep untracked" "$AGY_LOG" && grep -qx "SEEN .agy-inputs/note.txt=needle" "$AGY_LOG" && ! grep -q "^SEEN .codex-inputs/" "$AGY_LOG"'
chk "AGB1d the patch is the PURE agy delta: carried work not re-applied, staged inputs never in the patch or the repo, the caller's own uncommitted work untouched" \
  '[ "$(grep -c "^CHANGED$" "$AREPO/calc.txt")" -eq 1 ] && grep -q "^+AGY WAS HERE$" "$APATCH" && ! grep -q "dirty.txt" "$APATCH" && ! grep -q "agy-inputs" "$APATCH" && [ ! -e "$AREPO/.agy-inputs" ] && [ "$(cat "$AREPO/dirty.txt")" = DIRTY ] && [ "$(cat "$AREPO/new.txt")" = "new untracked" ]'
chk "AGB1e stderr: the apply line and the accounting line in the shape callers parse (ext-run: N tokens (Ss, agy/<model>) out=M effort=E)" \
  'printf "%s\n" "$ERR" | grep -qxF "ext-run: applied the build patch to $AREPO ($APATCH)" && printf "%s\n" "$ERR" | grep -q "^ext-run: 250 tokens ([0-9]*s, agy/gemini-fx-builder) out=50 effort=medium$"'
chk "AGB1f the worktree is removed on exit (one worktree again, no admin dir left) even with EXT_STAGE_KEEP=1" \
  '[ "$(wt_count "$AREPO")" -eq 1 ] && [ ! -e "$KEPT/build" ] && [ -z "$(ls -A "$AREPO/.git/worktrees" 2>/dev/null)" ]'
chk "AGB1g the -p prompt names the worktree as the workspace, says it is a disposable checkout and that git is unavailable, and names the staged input by absolute path" \
  'grep -qxF "Your working directory for this task is: $KEPT/build" "$AGY_PROMPT_CAP" && grep -q "DISPOSABLE CHECKOUT" "$AGY_PROMPT_CAP" && grep -q "git is unavailable in this workspace" "$AGY_PROMPT_CAP" && grep -qxF "  $KEPT/build/.agy-inputs/note.txt" "$AGY_PROMPT_CAP"'
chk "AGB1h the agy build profile: the real repo and its git dir denied (read + write), writes ONLY the worktree and the scratch (never the keychains), reads under \$HOME only the keychains/worktree/scratch, /usr/bin/open denied" \
  'grep -qxF "(deny file-read* file-write* (subpath \"$AREPO\") (subpath \"$AREPO/.git\"))" "$PROF" && grep -qxF "(allow file-write* (subpath \"$KEPT/build\") (subpath \"$KEPT/cx\"))" "$PROF" && [ "$(grep -c "file-write" "$PROF")" -eq 5 ] && ! grep "allow file-write" "$PROF" | grep -q Keychains && grep -qxF "(allow file-read* (literal \"$ROOT\") (subpath \"$ROOT/Library/Keychains/login.keychain-db\") (subpath \"$KEPT/build\") (subpath \"$KEPT/cx\"))" "$PROF" && grep -qxF "(deny process-exec (literal \"/usr/bin/open\"))" "$PROF" && ! grep -q "\.codex" "$PROF" && ! grep -q "\.gemini" "$PROF"'
chk "AGB2 the build run is audited: one line per tool step (write_file/edit_file -> their Path, run_command -> its CommandLine), mode build, cwd = the worktree; never a content parameter" \
  '[ "$(wc -l < "$AUDB" | tr -d " ")" -eq 3 ] && [ "$(jq -r "[.tool, .command] | join(\"=\")" "$AUDB" | tr "\n" ,)" = "write_file=gen.txt,edit_file=calc.txt,run_command=make test," ] && [ "$(jq -r .mode "$AUDB" | sort -u)" = build ] && [ "$(jq -r .model "$AUDB" | sort -u)" = gemini-fx-builder ] && [ "$(jq -r .cwd "$AUDB" | sort -u)" = "$KEPT/build" ] && [ "$(jq -r .runId "$AUDB" | sort -u)" = "$(basename "$KEPT")" ] && ! grep -q "SECRET-CONTENT" "$AUDB" && ! grep -q "SECRET-EDIT" "$AUDB" && ! grep -q "OldText" "$AUDB"'
[ -n "$KEPT" ] && rm -rf "$KEPT"

# AGB3: --patch-out (bake-off mode): the patch is written, NOTHING is applied.
PREPO="$AGW/prepo"
new_repo "$PREPO"
agy_allow "$PREPO"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit \
  run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$PREPO" --patch-out "$AGW/out.patch" --check "true"
chk "AGB3 --patch-out: exit 0, the patch holds agy's edit + new file, the caller's repo is untouched (clean, calc.txt as committed), stderr says NOT applied, --check ran" \
  '[ "$RC" -eq 0 ] && grep -q "^+AGY WAS HERE$" "$AGW/out.patch" && grep -q "gen.txt" "$AGW/out.patch" && [ -z "$(git -C "$PREPO" status --porcelain)" ] && [ "$(cat "$PREPO/calc.txt")" = "$(printf "line1\nline2\nline3")" ] && printf "%s\n" "$ERR" | grep -qxF "ext-run: patch written to $AGW/out.patch — NOT applied (--patch-out)" && printf "%s\n" "$ERR" | grep -qx "CHECK rc=0" && [ "$(wt_count "$PREPO")" -eq 1 ]'

# AGB4: no change — the same no-work line codex build gives (exit 0, NO changes).
NREPO="$AGW/nrepo"
new_repo "$NREPO"
agy_allow "$NREPO"
printf 'carried\n' >> "$NREPO/calc.txt"
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
NBEFORE=$({ git -C "$NREPO" status --porcelain; cat "$NREPO/calc.txt"; })
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildnoop \
  run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$NREPO" --output "$AGW/noop.patch"
chk "AGB4 an agy build that changes nothing: exit 0, \"build produced NO changes\", an empty patch, the tree as it was, the worktree removed" \
  '[ "$RC" -eq 0 ] && printf "%s\n" "$ERR" | grep -q "^ext-run: build produced NO changes" && [ ! -s "$AGW/noop.patch" ] && [ "$({ git -C "$NREPO" status --porcelain; cat "$NREPO/calc.txt"; })" = "$NBEFORE" ] && [ "$(wt_count "$NREPO")" -eq 1 ]'

# AGB5: the gates fail AFTER agy edited the worktree — nothing may be applied.
EREPO="$AGW/erepo"
new_repo "$EREPO"
agy_allow "$EREPO"
printf 'untouched\n' > "$EREPO/dirty.txt"
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
EBEFORE=$({ git -C "$EREPO" status --porcelain; cat "$EREPO/calc.txt"; })
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=builderr \
  run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$EREPO" --output "$AGW/err.patch"
chk "AGB5 result status ERROR after an edit: UNAVAILABLE (exit 4), the edit kept in the patch but NOT applied, the tree byte-identical, nothing on stdout, the worktree removed" \
  '[ "$RC" -eq 4 ] && printf "%s\n" "$ERR" | grep -q "^UNAVAILABLE: agy result status=ERROR" && printf "%s\n" "$ERR" | grep -qxF "note: the build patch was NOT applied; it is left at $AGW/err.patch" && grep -q "^+AGY ERR$" "$AGW/err.patch" && [ "$({ git -C "$EREPO" status --porcelain; cat "$EREPO/calc.txt"; })" = "$EBEFORE" ] && [ -z "$OUT" ] && [ "$(wt_count "$EREPO")" -eq 1 ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildauth \
  run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$EREPO" --output "$AGW/auth.patch"
chk "AGB5b a sign-in failure after an edit: the sign-in UNAVAILABLE (exit 4), NOT applied, the tree byte-identical, nothing on stdout" \
  '[ "$RC" -eq 4 ] && printf "%s\n" "$ERR" | grep -q "^UNAVAILABLE: agy is not signed in" && printf "%s\n" "$ERR" | grep -qxF "note: the build patch was NOT applied; it is left at $AGW/auth.patch" && grep -q "^+AGY AUTH$" "$AGW/auth.patch" && [ "$({ git -C "$EREPO" status --porcelain; cat "$EREPO/calc.txt"; })" = "$EBEFORE" ] && [ -z "$OUT" ] && [ "$(wt_count "$EREPO")" -eq 1 ]'
CREPO="$AGW/crepo"
new_repo "$CREPO"
agy_allow "$CREPO"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildconflict \
  run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$CREPO" --output "$AGW/conflict.patch" \
  --check "printf 'line1\nREAL-DRIFT\nline3\n' > '$CREPO/conflict.txt'"
chk "AGB5c a patch that no longer applies is APPLY (exit 6): nothing written (the caller's drift stands), the patch kept, the answer still on stdout" \
  '[ "$RC" -eq 6 ] && printf "%s\n" "$ERR" | grep -q "^APPLY:" && [ -s "$AGW/conflict.patch" ] && [ "$(sed -n 2p "$CREPO/conflict.txt")" = REAL-DRIFT ] && ! grep -q "AGY-STAGE" "$CREPO/conflict.txt" && printf "%s" "$OUT" | grep -q "DONE exit=0" && [ "$(wt_count "$CREPO")" -eq 1 ]'

# AGB6: build mode is exempt from agy's read gate (as from codex's): an --input it
# never read through a tool does not void the worktree diff.
QREPO="$AGW/qrepo"
new_repo "$QREPO"
agy_allow "$QREPO"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildquiet \
  run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$QREPO" --output "$AGW/quiet.patch" --input "$DATA"
chk "AGB6 an agy build with --input and no tool step at all is not subject to the read gate: exit 0, applied" \
  '[ "$RC" -eq 0 ] && [ "$OUT" = "$(printf "edited quietly\nDONE exit=0")" ] && tail -1 "$QREPO/calc.txt" | grep -qx "AGY QUIET" && ! printf "%s" "$ERR" | grep -q "without reading its staged input"'

# AGB7: --level resolves levels.<level>.agy; an absent entry is a refusal.
for L in quick deep; do
  LREPO="$AGW/lrepo-$L"
  new_repo "$LREPO"
agy_allow "$LREPO"
  AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildnoop \
    run_agy build --vendor agy --level "$L" --prompt-file "$BRIEF" --workdir "$LREPO" --output "$AGW/level-$L.patch"
  chk "AGB7 --level $L resolves levels.$L.agy (fixture): model + effort reach agy and the token line, exit 0" \
    '[ "$RC" -eq 0 ] && grep -qx "MODEL=$(jq -r ".levels.$L.agy.model" "$FIXB")" "$AGY_LOG" && grep -qx "EFFORT=$(jq -r ".levels.$L.agy.effort" "$FIXB")" "$AGY_LOG" && printf "%s\n" "$ERR" | grep -q "^ext-run: 250 tokens ([0-9]*s, agy/$(jq -r ".levels.$L.agy.model" "$FIXB")) out=50 effort=$(jq -r ".levels.$L.agy.effort" "$FIXB")$"'
done
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIX" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGB/repo"
chk "AGB7b a level with no levels.<level>.agy entry is REFUSED (exit 3, names levels.builder.agy), never a default model: nothing staged or run" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: .* has no levels.builder.agy entry" && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$AGB/repo")" -eq 1 ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --prompt-file "$BRIEF" --workdir "$AGB/repo"
chk "AGB7c build --vendor agy without --level resolves modes.agy.build, which is absent: REFUSED (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: .* has no modes.agy.build entry" && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$AGB/repo")" -eq 1 ]'
for L in quick builder deep; do
  AGY_BOUNDARY_CLEARED=1 AGY_STUB_MODE=buildnoop run_agy build --vendor agy --level "$L" --prompt-file "$BRIEF" --workdir "$AGB/repo" --output "$AGW/seed-$L.patch"
  chk "AGB7d without TRIAGE_TIERS the repo seed is used: agy build --level $L -> levels.$L.agy of config/tiers.json" \
    '[ "$RC" -eq 0 ] && grep -qx "MODEL=$(jq -r ".levels.$L.agy.model" "$REPO_DIR/config/tiers.json")" "$AGY_LOG" && grep -qx "EFFORT=$(jq -r ".levels.$L.agy.effort" "$REPO_DIR/config/tiers.json")" "$AGY_LOG"'
done

# AGB8: the per-vendor attestation in build mode.
AGY_BOUNDARY_CLEARED="" CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit \
  run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGB/repo"
chk "AGB8 an agy build with ONLY CODEX_BOUNDARY_CLEARED=1 is REFUSED (exit 3, names AGY_BOUNDARY_CLEARED): no worktree, neither stub ran, the repo untouched" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: AGY_BOUNDARY_CLEARED is not set" && [ ! -s "$AGY_LOG" ] && [ ! -s "$STUB_LOG" ] && [ "$(wt_count "$AGB/repo")" -eq 1 ] && [ -z "$(git -C "$AGB/repo" status --porcelain)" ]'
CODEX_BOUNDARY_CLEARED="" AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" CODEX_STUB_MODE=buildedit \
  run_agy build --level builder --prompt-file "$BRIEF" --workdir "$AGB/repo"
chk "AGB8b ...and a codex build with ONLY AGY_BOUNDARY_CLEARED=1 is REFUSED (exit 3, names CODEX_BOUNDARY_CLEARED)" \
  '[ "$RC" -eq 3 ] && printf "%s\n" "$ERR" | grep -q "^REFUSED: CODEX_BOUNDARY_CLEARED is not set" && [ ! -s "$STUB_LOG" ] && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$AGB/repo")" -eq 1 ]'

# AGB9: agy's deny rules on --workdir and on the main worktree of its repository.
ADN=$(new_tmp)
new_repo "$ADN/agyrepo"
agy_allow "$ADN/agyrepo"
: > "$ADN/agyrepo/.agy-deny"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$ADN/agyrepo"
chk "AGB9 an .agy-deny repo refuses an agy build (exit 3, names the marker): no worktree, agy never ran" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.agy-deny marks this tree as off-limits to agy" && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$ADN/agyrepo")" -eq 1 ]'
CODEX_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" CODEX_STUB_MODE=buildnoop run_ext build --level builder --prompt-file "$BRIEF" --workdir "$ADN/agyrepo" --output "$ADN/codex.patch"
chk "AGB9b ...while a codex build of the same repo still runs (exit 0: codex never honours .agy-deny)" '[ "$RC" -eq 0 ] && [ -s "$STUB_LOG" ]'
git -C "$ADN/agyrepo" worktree add -q --detach "$ADN/linked" HEAD
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$ADN/linked"
chk "AGB9c a linked worktree OUTSIDE an .agy-deny repo is refused as the repo is (exit 3, via its main worktree): agy never ran, no ext-run worktree added" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "the main worktree of the repository" && printf "%s" "$ERR" | grep -q "\.agy-deny marks this tree as off-limits to agy" && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$ADN/agyrepo")" -eq 2 ]'
new_repo "$ADN/agy-secret/proj"
agy_allow "$ADN/agy-secret/proj"
AGY_BOUNDARY_CLEARED=1 AGY_DENY_REPOS="agy-secret" TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$ADN/agy-secret/proj"
chk "AGB9d an AGY_DENY_REPOS name refuses an agy build of a repo under it (exit 3, component match)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "deny-listed repo (.agy-secret.)" && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$ADN/agy-secret/proj")" -eq 1 ]'
new_repo "$ADN/codexrepo"
agy_allow "$ADN/codexrepo"
: > "$ADN/codexrepo/.codex-deny"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$ADN/codexrepo"
chk "AGB9e a .codex-deny repo refuses an agy build too (exit 3): agy honours codex's denies in build mode" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "\.codex-deny marks this tree as off-limits to agy" && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$ADN/codexrepo")" -eq 1 ]'
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$DENY/clip-creator/inner"
chk "AGB9f clip-creator is hard-denied for an agy build (exit 3)" \
  '[ "$RC" -eq 3 ] && printf "%s" "$ERR" | grep -q "deny-listed repo (.clip-creator.)" && [ ! -s "$AGY_LOG" ]'

# AGB10: model / effort checks in build mode (nothing staged, nothing run).
for spec in "claude-opus-x-1|claude model" "gpt-fx-builder|does not belong to vendor .agy." "gemini-fx-builder-high|carries an effort suffix"; do
  AGMODEL="${spec%%|*}"; AGWHY="${spec#*|}"
  AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGB/repo" --model "$AGMODEL"
  chk "AGB10 an agy build refuses --model $AGMODEL (exit 2, $AGWHY): no worktree, agy never ran" \
    '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -qi "$AGWHY" && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$AGB/repo")" -eq 1 ]'
done
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGB/repo" --effort max
chk "AGB10b an agy build refuses --effort max (exit 2, low|medium|high|xhigh only)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "low|medium|high|xhigh for agy" && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$AGB/repo")" -eq 1 ]'
jq '.levels.builder.agy.model = "gpt-fx-wrong"' "$FIXB" > "$HARNESS/tiers-agy-wrong.json"
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$HARNESS/tiers-agy-wrong.json" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGB/repo"
chk "AGB10c a levels.<level>.agy entry naming another vendor's model is refused (exit 2, does not belong to vendor agy)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$ERR" | grep -q "gpt-fx-wrong. does not belong to vendor .agy." && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$AGB/repo")" -eq 1 ]'

# AGB11: --input-dir stays refused for agy, in build mode too.
AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildedit run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$AGB/repo" --input-dir "$GD/gate-snap"
chk "AGB11 build --vendor agy with --input-dir is the codex-only usage error (exit 2), before anything is staged" \
  '[ "$RC" -eq 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: --input-dir is codex-only" && [ ! -s "$AGY_LOG" ] && [ "$(wt_count "$AGB/repo")" -eq 1 ]'

# AGB12: real confinement of an agy BUILD — the worktree write lands (and is applied
# back); the real repo, its git dir, \$HOME, the real ~/.gemini, the keychains, a
# path outside \$HOME and the hidden .git are denied. macOS only (like AG13*): on the
# test double the probe's writes would really land.
if [ "$REAL_SANDBOX" -eq 1 ]; then
  PRB="$ROOT/projects/agybuild"
  new_repo "$PRB"
agy_allow "$PRB"
  AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildprobe AGY_STUB_REPO="$PRB" AGY_STUB_OUTSIDE="$AGY_OUT" \
    run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$PRB" --output "$AGW/probe.patch"
  chk "AGB12 agy build probe (repo under \$HOME): exit 0, the worktree write succeeded and is applied back" \
    '[ "$RC" -eq 0 ] && grep -qx "PROBE wt-write=ok" "$AGY_LOG" && tail -1 "$PRB/calc.txt" | grep -qx "AGY PROBE"'
  chk "AGB12a ...no write reaches the real repo (a tracked file, a new file, its .git): the repo holds only the applied edit" \
    'grep -qx "PROBE repo-write=denied" "$AGY_LOG" && grep -qx "PROBE repo-create=denied" "$AGY_LOG" && grep -qx "PROBE gitdir-write=denied" "$AGY_LOG" && ! grep -q POISON "$PRB/calc.txt" && [ ! -e "$PRB/agy-new-file" ] && [ ! -e "$PRB/.git/agy-gitdir-write" ] && [ "$(git -C "$PRB" status --porcelain)" = " M calc.txt" ]'
  chk "AGB12b ...no write lands under \$HOME, in the real ~/.gemini or in the keychains (through agy's HOME link or the real path)" \
    'grep -qx "PROBE home-write=denied" "$AGY_LOG" && grep -qx "PROBE gemini-write=denied" "$AGY_LOG" && grep -qx "PROBE keychain-write=denied" "$AGY_LOG" && grep -qx "PROBE keychain-real-write=denied" "$AGY_LOG" && [ ! -e "$ROOT/agy-build-home-write" ] && [ ! -e "$ROOT/.gemini/agy-build-write" ] && [ ! -e "$ROOT/Library/Keychains/agy-build-write" ] && [ ! -e "$ROOT/Library/Keychains/agy-build-write2" ]'
  chk "AGB12c ...nor outside \$HOME and the temp dirs, nor on the hidden .git in the private meta dir" \
    'grep -qx "PROBE outside-write=denied" "$AGY_LOG" && grep -qx "PROBE hidden-git-write=denied" "$AGY_LOG" && [ ! -e "$AGY_OUT/agy-build-outside-write" ]'
  # A repo OUTSIDE $HOME and the temp dirs: only the build profile's repo rule
  # keeps agy from reading it.
  PRO="$AGY_OUT/agybuild-out"
  new_repo "$PRO"
agy_allow "$PRO"
  AGY_BOUNDARY_CLEARED=1 TRIAGE_TIERS="$FIXB" AGY_STUB_MODE=buildprobe AGY_STUB_REPO="$PRO" AGY_STUB_OUTSIDE="$AGY_OUT" \
    run_agy build --vendor agy --level builder --prompt-file "$BRIEF" --workdir "$PRO" --output "$AGW/probe-out.patch"
  chk "AGB12d agy build probe (repo outside \$HOME): the real repo and its git dir are neither readable nor writable; the worktree write is applied" \
    '[ "$RC" -eq 0 ] && grep -qx "PROBE repo-read=denied" "$AGY_LOG" && grep -qx "PROBE gitdir-read=denied" "$AGY_LOG" && grep -qx "PROBE repo-write=denied" "$AGY_LOG" && grep -qx "PROBE gitdir-write=denied" "$AGY_LOG" && tail -1 "$PRO/calc.txt" | grep -qx "AGY PROBE" && ! grep -q POISON "$PRO/calc.txt" && [ ! -e "$PRO/.git/agy-gitdir-write" ]'
else
  for n in AGB12 AGB12a AGB12b AGB12c AGB12d; do skip "$n real sandbox enforcement (agy build)" "no sandbox-exec on $(uname -s)"; done
fi

# AGB13: the wrapper seam. agents/triage-external.md step 6's own command block, rendered
# for VENDOR=agy by filling `<VENDOR>` and, from the "`X` for `VENDOR=v`" map its step 6 names,
# `<ATTEST>` (no hand-written copy; the block names no vendor of its own, so a wrapper cannot
# copy the codex attestation into an agy run — the 2026-12-18 live triage-exec refusal), run against the stub: its RC and CHANGED section are what step 8
# keys on, and the step-9 reply built from them must be work for triage-exec.js's own
# classifyBuild() (evaluated from the workflow source, not copied) — so the stdout/stderr
# contract callers parse needs no change for agy.
WRAP_MD="$REPO_DIR/agents/triage-external.md"
lit_sub() { # OLD NEW: every literal occurrence on stdin (awk index/substr: no regex, no escapes)
  LS_OLD="$1" LS_NEW="$2" awk 'BEGIN { o = ENVIRON["LS_OLD"]; n = ENVIRON["LS_NEW"] }
    { out = ""; s = $0; while ((i = index(s, o)) > 0) { out = out substr(s, 1, i - 1) n; s = substr(s, i + length(o)) } print out s }'
}
render_step6() { # VENDOR REPO LEVEL PROMPT_FILE -> step 6's command block, filled in, on stdout
  local s attest
  s=$(awk '/^   ```sh$/ { f = 1; next } /^   ```$/ { f = 0 } f { sub(/^   /, ""); print }' "$WRAP_MD")
  attest=$(grep -o '`[A-Z_]*` for `VENDOR='"$1"'`' "$WRAP_MD" | head -1); attest=${attest#'`'}; attest=${attest%%'`'*}
  s=$(printf '%s\n' "$s" | lit_sub '<ATTEST>' "${attest:-NO_ATTEST_IN_DOC}" | lit_sub '<VENDOR>' "$1")
  # shellcheck disable=SC2088  # the doc's literal text `~/.claude/scripts/ext-run.sh`, matched, never expanded
  printf '%s\n' "$s" | lit_sub '~/.claude/scripts/ext-run.sh' "$EXT_RUN" | lit_sub ' [--effort <EFFORT>] [--model <MODEL>]' '' |
    lit_sub "[--patch-out <PATCH_OUT> [--check '<CHECK>']] " '' | lit_sub '<LEVEL>' "$3" | lit_sub '<repo>' "$2" | lit_sub '<prompt-file>' "$4"
}
W_OUT=""; W_RC=""; W_STDOUT=""; W_STDERR=""; W_CHANGED=""
run_step6() { # MODE REPO: run the rendered agy command (stub mode MODE) on REPO; split its sections
  local pf
  pf=$(mktemp "$PROMPTS/wrap-prompt.XXXXXX"); cp "$BRIEF" "$pf"
  W_SCRIPT=$(render_step6 agy "$2" builder "$pf")
  : > "$AGY_LOG"
  W_OUT=$(env -u CODEX_BOUNDARY_CLEARED -u AGY_BOUNDARY_CLEARED TRIAGE_TIERS="$FIXB" AGY_STUB_MODE="$1" bash -c "$W_SCRIPT" 2>&1 9>>"$AGY_LOG" 8>/dev/null)
  cat "$AGY_LOG" >> "$ALL_AGY_LOG"
  W_RC=$(printf '%s\n' "$W_OUT" | sed -n 's/^RC=//p' | head -1)
  W_STDOUT=$(printf '%s\n' "$W_OUT" | awk '/^--- STDOUT$/ { f = 1; next } /^--- STDERR$/ { f = 0 } f')
  W_STDERR=$(printf '%s\n' "$W_OUT" | awk '/^--- STDERR$/ { f = 1; next } /^--- CHANGED$/ { f = 0 } f')
  W_CHANGED=$(printf '%s\n' "$W_OUT" | awk '/^--- CHANGED$/ { f = 1; next } f')
  RC="${W_RC:-none}"; ERR="$W_STDERR"
}
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
W_RENDER=$(render_step6 agy /r builder /p)
chk "AGB13 the step-6 command renders for VENDOR=agy from the doc's own vendor/attestation map: AGY_BOUNDARY_CLEARED=1 and --vendor agy, no codex attestation or vendor, no placeholder left" \
  'printf "%s\n" "$W_RENDER" | grep -q "^AGY_BOUNDARY_CLEARED=1 " && printf "%s\n" "$W_RENDER" | grep -q -- "--vendor agy --level builder" && ! printf "%s\n" "$W_RENDER" | grep -q "CODEX_BOUNDARY_CLEARED\|--vendor codex\|<[A-Za-z][A-Za-z-]*>\|\[--"'
WREPO="$AGW/wrepo"
new_repo "$WREPO"
agy_allow "$WREPO"
run_step6 buildedit "$WREPO"
chk "AGB13a ...run on an agy build that edits calc.txt and creates gen.txt: RC=0, the answer with its DONE sentinel on STDOUT, the agy accounting line on STDERR, CHANGED = exactly calc.txt and gen.txt (the applied patch)" \
  '[ "$W_RC" = 0 ] && printf "%s\n" "$W_STDOUT" | grep -qx "DONE exit=0" && printf "%s\n" "$W_STDERR" | grep -q "^ext-run: 250 tokens ([0-9]*s, agy/gemini-fx-builder) out=50 effort=medium$" && [ "$W_CHANGED" = "$(printf "calc.txt\ngen.txt")" ] && tail -1 "$WREPO/calc.txt" | grep -qx "AGY WAS HERE"'
W_REPLY=$(printf 'EXTERNAL (agy · build · exit %s)\nCHANGED FILES: %s\n%s\n%s\n%s\n' "$W_RC" "$(printf '%s\n' "$W_CHANGED" | paste -sd, - | sed 's/,/, /g')" \
  "$(printf '%s\n' "$W_STDOUT" | grep -m1 '^DONE exit=' || echo 'NO SENTINEL')" "$W_STDOUT" "$(printf '%s\n' "$W_STDERR" | grep '^ext-run: [0-9]* tokens')")
CLASSIFY_BUILD_JS='
const fs = require("fs");
const src = fs.readFileSync(process.argv[1], "utf8");
const block = start => { const i = src.indexOf(`\n${start}`); const j = i < 0 ? -1 : src.indexOf("\n}\n", i);
  if (j < 0) { console.error(`no block starting "${start}" in ${process.argv[1]}`); process.exit(2); } return src.slice(i + 1, j + 2); };
const classifyBuild = Function(`"use strict"; ${block("const EXTERNAL_REASON_MAX = ")}${block("function classifyBuild(out) {")} return classifyBuild`)();
const v = classifyBuild(fs.readFileSync(0, "utf8"));
process.stdout.write(`${v.work} ${v.kind}\n`);'
if command -v node >/dev/null 2>&1; then
  # shellcheck disable=SC2034  # read inside chk's eval'd condition strings
  W_CLS=$(printf '%s' "$W_REPLY" | node -e "$CLASSIFY_BUILD_JS" "$REPO_DIR/workflows/triage-exec.js" 2>&1)
  # shellcheck disable=SC2034  # read inside chk's eval'd condition strings
  W_CLS_NONE=$(printf '%s' "$W_REPLY" | sed 's/^CHANGED FILES: .*/CHANGED FILES: none/' | node -e "$CLASSIFY_BUILD_JS" "$REPO_DIR/workflows/triage-exec.js" 2>&1)
  chk "AGB13b ...the step-9 reply built from it (EXTERNAL (agy · build · exit 0), CHANGED FILES: calc.txt, gen.txt) is work for triage-exec.js classifyBuild(), and the same reply with CHANGED FILES: none is not" \
    '[ "$(printf "%s\n" "$W_REPLY" | head -2 | tr "\n" "|")" = "EXTERNAL (agy · build · exit 0)|CHANGED FILES: calc.txt, gen.txt|" ] && [ "$W_CLS" = "true work" ] && [ "$W_CLS_NONE" = "false unavailable" ]'
else
  skip "AGB13b the step-9 reply read by triage-exec.js classifyBuild()" "node not installed"
fi
WREPO2="$AGW/wrepo2"
new_repo "$WREPO2"
agy_allow "$WREPO2"
run_step6 buildnoop "$WREPO2"
chk "AGB13c ...an agy build that changes nothing: RC=0 and an EMPTY CHANGED section (step 8: success that changed no files is UNAVAILABLE), the repo untouched" \
  '[ "$W_RC" = 0 ] && [ -z "$W_CHANGED" ] && printf "%s\n" "$W_STDERR" | grep -q "^ext-run: build produced NO changes" && [ -z "$(git -C "$WREPO2" status --porcelain)" ]'
run_step6 builderr "$WREPO2"
chk "AGB13d ...an agy build whose result is ERROR after an edit: RC=4 (step 7: UNAVAILABLE), the UNAVAILABLE reason first on STDERR, an EMPTY CHANGED section, the repo untouched" \
  '[ "$W_RC" = 4 ] && [ -z "$W_CHANGED" ] && printf "%s\n" "$W_STDERR" | head -1 | grep -q "^note: the build patch was NOT applied" && printf "%s\n" "$W_STDERR" | grep -q "^UNAVAILABLE: agy result status=ERROR" && [ -z "$(git -C "$WREPO2" status --porcelain)" ]'

# AGA9 (Wave 32): the cross-reviewer seam. agents/triage-cross-reviewer.md step 4's own
# command block, rendered for VENDOR=agy (its <ATTEST> from the doc's own vendor map,
# one --source per SOURCE line), run against the stub: with a source it runs; the
# same block without one is ext-run's usage error — so a wrapper that drops SOURCE
# cannot reach agy.
XR_MD="$REPO_DIR/agents/triage-cross-reviewer.md"
render_xr4() { # VENDOR RUNDIR SOURCE-OR-EMPTY -> step 4's command block, filled in
  local s attest
  s=$(awk '/^   ```sh$/ { f = 1; b = ""; next } /^   ```$/ { if (f && b ~ /ext-run\.sh/) printf "%s", b; f = 0; next } f { sub(/^   /, ""); b = b $0 "\n" }' "$XR_MD")
  attest=$(grep -o '`[A-Z_]*` for `VENDOR='"$1"'`' "$XR_MD" | head -1); attest=${attest#'`'}; attest=${attest%%'`'*}
  s=$(printf '%s\n' "$s" | lit_sub '<ATTEST>' "${attest:-NO_ATTEST_IN_DOC}" | lit_sub '<VENDOR>' "$1" | lit_sub '<mode>' review)
  [ -n "$3" ] && s=$(printf '%s\n' "$s" | lit_sub '[--source <SOURCE> ...]' "--source $3")
  # shellcheck disable=SC2088  # the doc's literal text `~/.claude/scripts/ext-run.sh`, matched, never expanded
  printf '%s\n' "$s" | lit_sub '[--input <data-file>]' "--input $DATA" | sed 's/ \[--[^]]*\]//g' |
    lit_sub '~/.claude/scripts/ext-run.sh' "$EXT_RUN" | lit_sub '<run dir>' "$2"
}
XRD=$(new_tmp); cp "$BRIEF" "$XRD/prompt.txt"
# shellcheck disable=SC2034  # read inside chk's eval'd condition strings
XR_RENDER=$(render_xr4 agy "$XRD" "$AGS")
: > "$AGY_LOG"
env -u CODEX_BOUNDARY_CLEARED -u AGY_BOUNDARY_CLEARED TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok bash -c "$XR_RENDER" 9>>"$AGY_LOG" 8>/dev/null
cat "$AGY_LOG" >> "$ALL_AGY_LOG"
RC=$(cat "$XRD/rc" 2>/dev/null); ERR=$(cat "$XRD/err" 2>/dev/null)
chk "AGA9 triage-cross-reviewer step 4, rendered for VENDOR=agy with one SOURCE: AGY_BOUNDARY_CLEARED=1, --vendor agy, --source, no placeholder left; it runs (rc 0, the stub's answer)" \
  'printf "%s\n" "$XR_RENDER" | grep -q "^AGY_BOUNDARY_CLEARED=1 " && printf "%s\n" "$XR_RENDER" | grep -qF -- "--vendor agy" && printf "%s\n" "$XR_RENDER" | grep -qF -- "--source $AGS" && ! printf "%s\n" "$XR_RENDER" | grep -q "CODEX_BOUNDARY_CLEARED\|--vendor codex\|<[A-Za-z][A-Za-z -]*>\|\[--" && [ "$RC" = 0 ] && [ "$(cat "$XRD/out")" = "hello from agy" ]'
rm -f "$XRD/out" "$XRD/err" "$XRD/rc"
XR_RENDER=$(render_xr4 agy "$XRD" "")
: > "$AGY_LOG"
env -u CODEX_BOUNDARY_CLEARED -u AGY_BOUNDARY_CLEARED TRIAGE_TIERS="$FIX" AGY_STUB_MODE=ok bash -c "$XR_RENDER" 9>>"$AGY_LOG" 8>/dev/null
RC=$(cat "$XRD/rc" 2>/dev/null); ERR=$(cat "$XRD/err" 2>/dev/null)
chk "AGA9b ...the same block with no SOURCE never reaches agy: ext-run's --source usage error (rc 2), agy never ran" \
  '[ "$RC" = 2 ] && printf "%s\n" "$ERR" | grep -q "^USAGE: --vendor agy needs --source" && [ ! -s "$AGY_LOG" ]'

# --- P11: across this WHOLE suite, no codex run was ever unconfined ---------------
RC=0; ERR=""
chk "P11 every stub run in this suite ran under the sandbox (no SANDBOXED=no line, at least one run logged)" \
  'grep -q "^SANDBOXED=" "$ALL_STUB_LOG" && ! grep -qx "SANDBOXED=no" "$ALL_STUB_LOG"'
chk "P11b ...and so did every agy stub run" \
  'grep -q "^SANDBOXED=" "$ALL_AGY_LOG" && ! grep -qx "SANDBOXED=no" "$ALL_AGY_LOG"'

# =============================================================================
# Y*: tiers-sync.sh (frontmatter <-> tiers.json) and triage-tiers.sh
# =============================================================================
TSYNC="$REPO_DIR/scripts/tiers-sync.sh"
TTABLE="$REPO_DIR/scripts/triage-tiers.sh"
YR=$(new_tmp)
mkdir -p "$YR/config" "$YR/agents"
cp "$REPO_DIR/config/tiers.json" "$YR/config/tiers.json"
cp "$REPO_DIR"/agents/triage-*.md "$YR/agents/"
cp "$YR/agents/triage-deep-reasoner.md" "$YR/deep.orig"

Y_OUT=$("$TSYNC" --check --root "$YR" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y1 the shipped agents' frontmatter matches the shipped tiers.json (--check clean)" '[ "$RC" -eq 0 ]'

jq '.levels.deep.claude.effort = "max"' "$REPO_DIR/config/tiers.json" > "$YR/config/tiers.json"
Y_OUT=$("$TSYNC" --check --root "$YR" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y2 --check fails on drift, names the agent, and changes nothing" \
  '[ "$RC" -eq 1 ] && printf "%s" "$Y_OUT" | grep -q "triage-deep-reasoner.md" && cmp -s "$YR/agents/triage-deep-reasoner.md" "$YR/deep.orig"'

Y_OUT=$("$TSYNC" --root "$YR" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y3 sync rewrites ONLY the effort: line of the drifted agent" \
  '[ "$RC" -eq 0 ] && grep -qx "effort: max" "$YR/agents/triage-deep-reasoner.md" && [ "$(diff "$YR/deep.orig" "$YR/agents/triage-deep-reasoner.md" | grep -c "^[<>]")" -eq 2 ]'
Y_OUT=$("$TSYNC" --check --root "$YR" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y4 --check is clean again after sync" '[ "$RC" -eq 0 ]'

printf -- '---\nname: triage-extra\nmodel: opus\neffort: low\n---\nbody\n' > "$YR/agents/triage-extra.md"
Y_OUT=$("$TSYNC" --check --root "$YR" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y5 an agent not covered by tiers.json fails --check" \
  '[ "$RC" -eq 1 ] && printf "%s" "$Y_OUT" | grep -q "triage-extra.md is not covered"'

Y_OUT=$(TRIAGE_TIERS="$FIX" "$TTABLE" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y6 triage-tiers.sh prints the level x vendor table (claude, codex, agy) from the file, flags guesses, shows the latest parity note" \
  '[ "$RC" -eq 0 ] && printf "%s" "$Y_OUT" | grep -q "^LEVEL *claude *codex *agy *$" && printf "%s" "$Y_OUT" | grep "^builder" | grep -q "gpt-fx-builder·medium (guess) GUESS" && printf "%s" "$Y_OUT" | grep -q "parity (latest): 2000-02-02 test: fixture parity note"'
Y_OUT=$(TRIAGE_TIERS="$HARNESS/no-such-tiers.json" "$TTABLE" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y7 triage-tiers.sh with a missing tiers file exits 2" '[ "$RC" -eq 2 ]'
jq '.tuning.challengers.builder.agy = [{"model": "gemini-3.1-pro-high"}]' "$REPO_DIR/config/tiers.json" > "$HARNESS/tiers-agy-challenger.json"
Y_OUT=$(TRIAGE_TIERS="$HARNESS/tiers-agy-challenger.json" "$TTABLE" --bakeoff-json 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y8 an agy bake-off challenger is an invalid tuning block (agy is outside every bake-off pool)" \
  '[ "$RC" -eq 2 ] && printf "%s" "$Y_OUT" | grep -q "unknown vendor agy"'
Y_OUT=$(TRIAGE_TIERS="$FIX" "$TTABLE" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y9 triage-tiers.sh lists the agy modes and flags a dated guess basis (\"guess <date>\") as GUESS" \
  '[ "$RC" -eq 0 ] && printf "%s\n" "$Y_OUT" | grep -q "^  agy    review    gemini-fx-review·high (guess 2000-01-01) GUESS$" && printf "%s\n" "$Y_OUT" | grep -q "^  agy    fuzz      gemini-fx-fuzz·high$"'
Y_OUT=$("$TTABLE" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y10 the shipped tiers.json gives agy all five read-only modes and the build levels quick|builder|deep (never top), each a dated guess; no tuning entry, no modes.agy.build" \
  '[ "$RC" -eq 0 ] && [ "$(printf "%s\n" "$Y_OUT" | grep -c "^  agy ")" -eq 5 ] && [ "$(jq -c "[.levels | to_entries[] | select(.value | has(\"agy\")) | .key] | sort" "$REPO_DIR/config/tiers.json")" = "[\"builder\",\"deep\",\"quick\"]" ] && [ "$(jq -r "[.levels[] | .agy? | objects | .basis | strings | test(\"^guess [0-9]{4}-[0-9]{2}-[0-9]{2}$\")] | length == 3 and all" "$REPO_DIR/config/tiers.json")" = true ] && [ "$(jq "[.tuning | .. | objects | has(\"agy\")] | any" "$REPO_DIR/config/tiers.json")" = false ] && ! jq -e ".modes.agy.build" "$REPO_DIR/config/tiers.json" >/dev/null'
Y_OUT=$(TRIAGE_TIERS="$FIXB" "$TTABLE" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y11 triage-tiers.sh prints levels.*.agy in an agy column (a dated guess flagged GUESS; - where a level has none)" \
  '[ "$RC" -eq 0 ] && printf "%s\n" "$Y_OUT" | grep "^quick " | grep -q "^quick *- *- *gemini-fx-quick·low (guess 2000-01-01) GUESS$" && printf "%s\n" "$Y_OUT" | grep "^builder " | grep -q "gpt-fx-builder·medium (guess) GUESS *gemini-fx-builder·medium$" && printf "%s\n" "$Y_OUT" | grep "^deep " | grep -q "^deep *- *gpt-fx-deep·high *gemini-fx-deep·high$"'
Y_OUT=$("$TTABLE" 2>&1); RC=$?; ERR="$Y_OUT"
chk "Y11b the shipped table: agy at quick, builder and deep (each GUESS), - at top" \
  '[ "$RC" -eq 0 ] && [ "$(printf "%s\n" "$Y_OUT" | grep -E "^(quick|builder|deep) " | grep -c " gemini-[^ ]*·[a-z]* (guess [0-9-]*) GUESS$")" -eq 3 ] && printf "%s\n" "$Y_OUT" | grep "^top " | grep -q " -$"'

echo ""
echo "checks passed: $PASS_COUNT   failed: $FAIL_COUNT   skipped: $SKIP_COUNT"
if [ "$FAIL_COUNT" -eq 0 ]; then
  echo "EXT-RUN: all checks passed"
  exit 0
else
  echo "EXT-RUN: $FAIL_COUNT check(s) failed"
  exit 1
fi
