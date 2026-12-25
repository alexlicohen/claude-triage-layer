# scripts/

## `triage-usage.sh` — deterministic per-tier token tally

Replaces the orchestrator eyeballing per-subagent token counts and summing them from
memory (see the `triage-plan` skill › Usage). Deterministic, read-only, offline.

```
Usage: triage-usage.sh [-v] [PATH]
```

Prints one rubric line:

```
Usage: haiku Nk · sonnet Nk · opus Nk · fable Nk (orchestrator excluded; /usage for quota)
```

With `-v`, also prints a per-agent breakdown table (agentId, tier, model family,
peak-context, cumulative output/input/cache-read).

### What it reads

Claude Code writes every spawned subagent's full transcript next to the main session
transcript:

```
~/.claude/projects/<slug>/<session-id>.jsonl              # orchestrator — EXCLUDED
~/.claude/projects/<slug>/<session-id>/subagents/
    agent-<agentId>.jsonl                                 # one subagent transcript
    agent-<agentId>.meta.json                             # {agentType, description, toolUseId, spawnDepth}
```

- Subagent assistant lines carry `.message.model` (`claude-opus-4-8`, `claude-fable-5`,
  `claude-sonnet-5`, `claude-haiku-*`, …) and
  `.message.usage {input_tokens, output_tokens, cache_creation_input_tokens, cache_read_input_tokens}`.
- The orchestrator's own turns live only in `<session-id>.jsonl` (they are `isSidechain:false`)
  and are **never counted** — hence "orchestrator excluded".
- `agent-<id>.meta.json` supplies `agentType` (the tier name, e.g. `triage-deep-reasoner`),
  used only for the human-readable `-v` breakdown.

`PATH` may be a session `.jsonl`, a session directory, a `subagents/` directory, or a
project directory (newest `*.jsonl` is used). Omitted → newest `*.jsonl` in
`~/.claude/projects/<slug-of-$PWD>` (the current session).

### What it counts, and why

For each subagent it takes the **peak context** the agent reached:

```
peak = max over assistant turns of (input_tokens + cache_creation_input_tokens + cache_read_input_tokens)
```

then attributes that peak to the model family of the peak turn and sums per family.

**Why this number.** It equals the per-subagent token figure Claude Code itself displays
(the context-window occupancy at the run's high-water mark). Verified against two known
runs in this repo's development session: a Fable code-review reached `64917` (~66k) and an
Opus principles-extraction run reached `98443` (~98k) — exactly the numbers the human
operator observed. Because a subagent's context grows monotonically, `peak == last turn`
in practice; `peak` is used for robustness against a small/compacted final turn.

Candidate metrics that were rejected because they do **not** reproduce the observed
per-agent numbers: `output + non-cached input` gave 77k/55k for those two runs (the ~98k
run is mostly re-read context, so any metric excluding `cache_read` undercounts it by
~45%); cumulative-across-turns totals ran to 0.8M–2.6M (they re-count the cached history
every turn).

### Limits (read before trusting the number)

- **It is a relative per-tier cost proxy, not billing.** It is dominated by
  `cache_read_input_tokens` (each turn re-reads the agent's accumulated context + system
  prompt + tool defs from cache, which is billed at a large discount). For authoritative
  quota/spend use `/usage` — as the rubric line itself says.
- **Cache reads ARE included** (they are part of the context the agent occupied). If you
  want new-tokens-only, that is not what this reports.
- **Cumulative output is not in the headline** (it is shown in `-v` as `CUM_OUT`). A
  high-output agent — e.g. Fable emitting a long review — is therefore *undercounted* by
  the headline; check `CUM_OUT` in `-v` when output cost matters.
- **Live sessions grow.** Running mid-session counts subagents in progress; totals rise as
  those agents append. The result is deterministic for a given on-disk state.
- **One record per message.** Claude Code writes a message's usage on every line of it (one
  per content block); repeated message ids are deduplicated (the last line of each id kept), so
  `CUM_*` count each message once. Records without an id stand alone.
- **A corrupt line is skipped, not the end of the file** (e.g. the partial trailing line of a
  transcript still being written): each transcript is parsed line by line, the later records
  still count, and the skip is warned on stderr after the headline (stdout stays the one line).
- **Per-family attribution uses the transcript's `model` field** (ground truth), so a
  read-only reviewer running on Opus is counted under `opus`, matching its actual model.

### Fail-loud behaviour

| Condition | Result | Exit |
|---|---|---|
| Success | rubric line (+ table with `-v`) | 0 |
| Bad flag / non-`.jsonl` file / too many args | error to stderr | 1 |
| Path does not exist | error | 2 |
| Default project dir unresolvable / no `*.jsonl` | error | 3 |
| Transcript empty / unreadable | error | 4 |
| No subagent transcripts, or all unparseable | `INCOMPLETE:` message | 5 |
| `jq` not installed | error | 6 |

A tier legitimately at 0 (no subagent of that model spawned) is reported as `0` — a real
measurement, distinct from the `INCOMPLETE` case, which never prints zeros as if measured.

### Requirements

`bash` (3.2+, i.e. macOS default — no bash-4 features) and `jq`. No GNU-only flags.

---

## `triage-stats.sh` — cross-session routing statistics

Where `triage-usage.sh` answers *"what did **this** session's subagents cost?"*, this answers
*"how is the triage layer being **routed** over many sessions?"* — the data you need to tune the
routing rules in `triage.md` (is `triage-builder` over- or under-used? does `triage-quick-task`
ever fire? where do the tokens go per week?). It aggregates every spawned subagent across a whole
project (all its sessions) or across every project.

```
Usage: triage-stats.sh [--project DIR | --all] [--weeks N]
```

- **(default)** — aggregate every session of **this cwd's** project
  (`~/.claude/projects/<slug-of-$PWD>`).
- **`--project DIR`** — aggregate a specific project. `DIR` may be a working directory (its slug
  names the project, e.g. `/Users/alex/projects/foo`) **or** a Claude project dir directly
  (`~/.claude/projects/<slug>`). Slug resolution is tried first, so passing your working directory
  does the intuitive thing.
- **`--all`** — aggregate every project under `~/.claude/projects`.
- **`--weeks N`** — only count subagents spawned within the last `N` weeks. **Default `4`.**
  `--weeks 0` disables the window (all time).

### What it reads

The **same** on-disk layout `triage-usage.sh` documents (see above): each spawned subagent's
`agent-<id>.jsonl` transcript and its `agent-<id>.meta.json` sidecar, under
`~/.claude/projects/<slug>/<session-id>/subagents/` — workflow subagents included
(`subagents/workflows/wf_*/…`, at any depth), each attributed to its own `<session-id>` (the dir
holding the last `/subagents/` in its path), never to `workflows` or a `wf_*` run id. The
orchestrator's own `<session-id>.jsonl`
is **never** opened — *orchestrator excluded*, exactly as in `triage-usage.sh`. Read-only; counts
only, never message content. One `jq` pass per transcript and one per sidecar — no file is re-read.

- **Tier** = the sidecar's `.agentType`. Any type beginning `triage-` is a **triage tier**;
  everything else (`workflow-subagent`, `general-purpose`, `Explore`, `fork`, …) is **non-triage**
  and is tallied in a **separate** table so it can't pollute the tier stats. A missing/empty
  `.agentType` buckets as `other`.
- **Peak-context tokens** = *exactly* the metric `triage-usage.sh` owns:
  `max` over assistant turns of `input + cache_creation + cache_read`. This script does not
  redefine it — it only sums/medians it across sessions (verified byte-identical to
  `triage-usage.sh` on real transcripts). It is a **relative cost proxy, not billing** — the same
  caveats in the `triage-usage.sh` limits section apply (dominated by `cache_read`; use `/usage`
  for quota).

### What each stat means

1. **Per-tier table** — for each of the five triage tiers (always shown, even at `0`, so an
   under-used tier is visible): distinct **sessions** the tier appeared in, **spawns** (agent
   count), and **total** + **median** peak-context tokens. Median (not mean) because a couple of
   huge deep-reasoner runs skew the average.
2. **Per-week rollup** — spawns per ISO week (`%G-W%V`, UTC) × triage tier. This is the routing
   trend: e.g. a week that is nearly all `builder` with zero `deep`/`reviewer` is a routing signal.
3. **Non-triage table** — the same sessions/spawns/total for non-triage subagents, kept out of the
   tier stats.
4. **Escalation markers** — see the limit below.

### Week grouping uses the embedded timestamp, not file mtime

A subagent's spawn time is the **earliest `.timestamp`** in its transcript (ISO-8601 UTC, e.g.
`2026-07-02T02:30:02.177Z`), bucketed by ISO week. This is deliberately **not** file `mtime`,
because the embedded timestamp is (a) present in every transcript line observed, (b) unambiguously
UTC, and (c) immune to file copies / rsync / git checkouts / backups that reset `mtime` — on a
sampled file the `mtime` disagreed with the embedded timestamp by hours. The `--weeks` window
compares this spawn date against a BSD-`date` cutoff.

### Limits (read before trusting the numbers)

- **The escalation stat is an explicitly-labelled LOWER BOUND, not an escalation rate.**
  Escalation chains are **not reliably recorded on disk.** The only signal is free text in
  `meta.json .description` — the `triage-exec` `redo:` / `deep<-fable:` labels, or orchestrator
  hints like `escalate` / `retry` / `prior attempt`. But **most subagents carry no description at
  all** (on the development machine, only ~24% did), and in practice these markers are almost
  entirely absent (≈3 hits across ~745 descriptions / ~3100 subagents). So the script scans the
  description-bearing minority and reports the **hit count as a floor**, alongside how many
  subagents had no description to scan. It never presents this as a rate, and never infers an
  escalation that isn't textually marked. If you need real escalation accounting, it has to be
  emitted at routing time (e.g. a structured field in the meta), not reconstructed here.
- **Peak-context is a relative cost proxy, not billing** (inherited from `triage-usage.sh`; it is
  dominated by cached-context re-reads). Cumulative output is *not* summed here.
- **Live sessions grow**; running mid-session counts in-progress subagents, and re-running later
  yields higher counts. Deterministic for a given on-disk state.
- **`--all` scans every transcript** (hundreds–thousands of files): a few tens of seconds is
  normal. A `--weeks` window skips the sidecar read for out-of-window transcripts, so a windowed
  run is cheaper than `--weeks 0`.

### Fail-loud behaviour

| Condition | Result | Exit |
|---|---|---|
| Success | tables + rollup + escalation line | 0 |
| Bad flag / bad `--weeks` / missing arg | error to stderr | 1 |
| `--project` path unresolvable (no dir, no slug match) | error | 2 |
| `~/.claude/projects` or default project dir missing | error | 3 |
| No subagent transcripts in scope, all outside the window, or all unparseable | `INCOMPLETE:` | 5 |
| `jq` not installed | error | 6 |

Per-transcript parse failures are **counted and reported** (`N unreadable — skipped`), never
silently dropped. A tier legitimately at `0` is reported as `0` (a real measurement), distinct
from the `INCOMPLETE` case, which never prints zeros as if measured.

### Requirements

`bash` (3.2+, macOS default) and `jq`. BSD-safe: uses BSD `date -v`; no `stat -c`, `readlink -f`,
GNU-only flags, or associative arrays.

---

## `ext-run.sh` — the single owner of every external-CLI invocation (`codex`, `agy`)

Nothing else in this repo, and no agent, may call `codex` (OpenAI Codex CLI) or `agy` (Google
Antigravity CLI, Gemini models; read-only modes since Wave 30, build since Wave 31) directly. The adapters, the OS sandbox
profile, the deny-list, the known-good flags, the timeouts, the build staging worktree, the
command audit log and the exit-code contract all live in this one script. It was `agy-run.sh`
until Wave 12.

**Threat model.** codex is treated as a trusted collaborator that can make mistakes, not as an
adversary. The confinement below, the deny-list and the bake-off leak checks exist to keep an
accident away from real trees and to keep bake-off measurements honest (no candidate may read
the answer); they are not built to contain a hostile model. Within that scope, what they do not
cover: reads outside `$HOME` and the temp dirs (see **Reads** below), `~/.codex` stays writable,
network egress is unrestricted (the workspace can reach OpenAI), `--check` and `patch-check.sh`
run candidate code unsandboxed, and the boundary attestation (`CODEX_BOUNDARY_CLEARED=1`) is the
caller's statement, never verified.

**agy (Google Antigravity) was retired on 2026-09-24 and re-added for the five read-only modes
in Wave 30**: its headless mode let the model set a per-command `BypassSandbox` flag, and a
read-only parity review used it to copy a file into a real repo. agy now runs under the same
`sandbox-exec` profile as codex (its own `--sandbox` is never passed), so that write is denied
whatever agy decides. Wave 31 made it a build worker too, through codex's build path (disposable
worktree, apply-back, `--patch-out`, the same gates and report lines), at levels
quick|builder|deep only. Details: **agy (read-only modes and build)** below.

```
Usage: ext-run.sh <review|read|verify|critique|fuzz|build> --prompt-file FILE
                  [--vendor codex|agy] [--level quick|builder|deep|top] [options]
       ext-run.sh deny-query [--vendor codex|agy] [--beneath] PATH...
```

`--vendor` defaults to `codex`. `build --vendor agy --level top` is exit 2 ("agy serves no top
level") before anything else is checked, staged or spawned, whatever the tiers file holds; so is
`--vendor agy` with `--input-dir` (codex-only), in every mode, and an agy read-only run without
`--source`. `deny-query` (default `--vendor codex`, which `review-stage.sh` relies on) runs only
that vendor's deny check (`--vendor agy`: agy's rules, which include codex's, plus agy's allow
rule — a repo without `.agy-allow` is exit 3).

**agy is default-deny (Wave 32, owner ruling 2026-12-18); codex is default-allow.** An agy run is
refused (exit 3) unless the repo it concerns carries an allow marker: a file named `.agy-allow` at
the git top level of the path, or — for a path outside any git repo — in that directory itself (a
file's own directory). There is no ancestor walk: a marker above the top level does not count. The
rule applies to build's `--workdir`, every `--source`, every `--allow-read` and `deny-query --vendor
agy`, and to the files sent themselves (`--input`, `--prompt-file`, a `--schema` file) when they lie
inside a git repo: a cleared `--source` does not carry an uncleared repo's file along, while a
scratch file outside any repo needs no marker. An agy build also refuses a repo with a deny marker
anywhere in it, and `--allow-read` checks every repo nested in the grant. The refusal names the path and the file to add. **Deny always beats allow:** `clip-creator`,
`.codex-deny`/`.agy-deny` markers (above and beneath) and `CODEX_DENY_REPOS`/`AGY_DENY_REPOS` still
refuse a repo that carries `.agy-allow`. codex ignores `.agy-allow`. `agy_allow_dir` /
`agy_allow_check` are the single owner of the rule (`agy_allow_staged` applies it to sent files). This repo carries one (tracked, one comment
line: cleared by the owner on 2026-12-18 — public repo, none of the Google-excluded material).

### Models come from the tiers file, never from the script

Every model id and effort is read from the tiers file: `$TRIAGE_TIERS`, else
`triage-tiers.json` next to the script (the installed copy of `config/tiers.json`), else
`../config/tiers.json` (the repo). A missing or unparseable file is exit 2.

- Read-only modes resolve `modes.<vendor>.<mode>`; build resolves `levels.<level>.<vendor>` with
  `--level` (there is no `modes.codex.build` or `modes.agy.build`, so build without `--level` is
  refused). agy has `modes.agy` (all five read-only modes) and, since Wave 31,
  `levels.quick|builder|deep.agy` (gemini-4-hydrogen low / gemini-4-neon medium / gemini-4-carbon
  high), every one basis `guess 2026-12-16`, flagged GUESS by `triage-tiers.sh` (its own column of
  the level table); no `levels.top.agy` (and `--level top` is refused for agy in code), no
  `tuning` entry, outside `DANGER_FAMILIES` (lint 6c2).
- **An absent entry is a refusal (exit 3), never a default model.** Deleting codex's entry
  under a level is how it stops being used there.
- `--model` overrides the resolved model but must be the vendor's: codex `gpt-*`/`codex-*`, agy
  a `gemini-*` **base** slug (agy also serves effort-suffixed aliases like `gemini-x-high`; those
  are refused, the effort travels as `--effort`). Anything naming `claude` is always refused.
- `scripts/triage-tiers.sh` prints the level × vendor table and the latest parity note and
  flags `basis: "guess"` entries. `make tiers` (`scripts/tiers-sync.sh`) writes the Claude
  agents' `model:`/`effort:` frontmatter from the same file; `test/lint.sh` fails while the
  two disagree. tiers-sync refuses (exit 1) an agent whose frontmatter is never closed —
  its body would otherwise be rewritten as frontmatter — and `--root` without a value
  (exit 2). `install.sh` reads the subagent default (`env.CLAUDE_CODE_SUBAGENT_MODEL`) from
  `levels.deep.claude.model` too.

### Modes

| Mode | codex flags (besides the common set) | Workspace | Timeout | Writes |
|---|---|---|---|---|
| `review` | `-c web_search="disabled"` | staging dir | 8m | no |
| `read` | `-c web_search="disabled"`; `--output-schema` with `--schema` | staging dir | 5m | no |
| `verify` | `-c web_search="live"` | staging dir | 5m | no |
| `critique` | `-c web_search="disabled"` | staging dir | 8m | no |
| `fuzz` | `-c web_search="disabled"` | staging dir | 8m | no |
| `build` | `-c web_search="disabled"` | **disposable git worktree** | 20m | **yes** |

Web search is explicit in every mode: `live` in `verify` (its job), `disabled` everywhere else
(left at codex's default, a confined review run on 0.171.0 still listed a web tool). The values
are the 0.171.0 binary's `WebSearchMode` enum (`disabled`, `cached`, `indexed`, `live`).

**Every run:** `cd <workspace> && TMPDIR=<stage>/cx/tmp sandbox-exec -f <profile> <codex>
exec -C <workspace> --dangerously-bypass-approvals-and-sandbox -m <model> -c
model_reasoning_effort=<effort> --ephemeral --skip-git-repo-check --ignore-user-config --json
-o <stage>/cx/last-message.txt -c features.apps=false -c features.plugins=false - < <prompt>`,
started from an **empty environment** (`/usr/bin/env -i` + `cli_env`, Wave 32; so no
`CODEX_HOME`). `<codex>` is the real file `CODEX_BIN` names (a PATH lookup that
never sees a shell function, symlinks resolved). The two `features` flags switch off the account's app connectors and plugins, which
`--ignore-user-config` does not remove (a confined run saw 320 tools, 295 of them
`mcp__codex_apps` connectors; with the flags, 24). Flags and sandbox wrapping re-verified live
against codex-cli 0.171.0 on 2026-11-24.
codex has no print-timeout, so a background watchdog enforces the mode timeout (`--timeout
N|Ns|Nm|Nh`). codex runs as its own process group (`set -m`; bash 3.2 has no `setsid`): the
watchdog signals the whole tree (frozen with STOP, leaves first) and the group, and after
every run `reap_tree` TERMs, then KILLs, whatever is left — a grandchild that ignores TERM or
outlives its exiting parent dies with the run. (A descendant that moves itself into a new
process group AND is orphaned escapes.) `--effort minimal|low|medium|high|xhigh|max`
overrides the tiers effort. codex auto-loads `~/.codex/AGENTS.md`, so its prompt gets a
footer: non-interactive worker, ask nothing, never touch `PROJECT_MEMORY.md`/handoffs/engram/
memory files, touch only the workspace, and "Your filesystem access is limited to this
workspace; other paths will fail - do not search the disk." (plus the `--allow-read` paths).

Options: `--prompt-file FILE` (required), `--input FILE` (repeatable), `--input-dir DIR`
(repeatable, read-only modes) with `--input-dir-max-mb N` (default 200), `--source PATH`
(repeatable), `--allow-read PATH` (repeatable), `--schema FILE|JSON` (read only), `--workdir DIR`,
`--output FILE`, `--patch-out FILE`, `--check CMD` and `--level` (build only), `--vendor`,
`--model`, `--effort`, `--timeout`, `--raw`.

`--source PATH` (Wave 32) names the repo or directory the staged material was taken from. It is
**only checked**, never staged, made readable or named in the prompt (`source_check`): the deny
check up the tree and on its repo's main worktree, no deny-listed repo or vendor deny marker
beneath it, and for agy the `.agy-allow` rule. A missing path is exit 2. **Required for `--vendor
agy` in every read-only mode** (exit 2 without one, before the attestation is looked at): a scratch
`--input` file says nothing about where its content came from — the deep review found a diff of a
denied repo, written to a temp file, passing because only the temp path was checked. Optional for
codex (checked when given), accepted in build mode too. `triage-cross-reviewer` passes a brief's
`SOURCE=<abs path>` lines, and the top level of any repo it diffs itself, as `--source`.

Data — diffs, logs, corpora — goes in with `--input`, never inlined into the brief: the sandbox
lets codex read only its workspace, so staging is the way in. A prompt file over 256 KB is a
usage error that names `--input`. Staged inputs are copied into the workspace and named in a
`--- Workspace ---` prompt footer by **absolute** path. A `--schema` (file or inline JSON; not
JSON = usage error) is copied into codex's scratch dir (it reads it inside the sandbox) in
**OpenAI-strict** form, because codex's `--output-schema` is strict structured output and the API
rejects anything else (codex exits 1: UNAVAILABLE). Every object with `properties` gets
`additionalProperties: false` and `required` = all its properties; a property the caller left
optional becomes nullable (`type` gains `"null"`, an `enum` gains `null`, `anyOf`/`oneOf` gain
`{"type":"null"}`). The reply is mapped back: a `null` under an originally-optional property is
dropped, so stdout has the shape the caller's schema describes. The caller's file is never
modified. When codex exits non-zero, the reason carries the API error (re-serialized onto one
line) and its stderr minus the `codex_skills_extension … failed to walk skills root` lines every
confined run logs.

`--input-dir DIR` stages a **copy of a whole tree** (a review snapshot: many files plus page
images) at `inputs/<basename>` and names it, with its file count, in the same footer. It is
checked before anything is staged, like `--input` and more: the deny check on DIR and on the main
worktree of the repo it sits in (exit 3); DIR is not `$HOME` or an ancestor of it (exit 3); no
deny-listed repo or `.codex-deny` marker anywhere beneath it (exit 3); **no symlink in it may
resolve outside it** — absolute, `../` or directory links alike (exit 3: a link out would smuggle
in whatever it names); links that stay inside are copied as links and still resolve inside the
copy; a special file (fifo, socket, device) is exit 2; a tree over `--input-dir-max-mb` (`du -sk`)
is exit 2 naming its size and the cap. Two staged inputs with one basename are exit 2. Read-only
modes only (build mode is exit 2), and codex only: `--vendor agy` with `--input-dir` is exit 2
before anything is resolved or staged (`USAGE: --input-dir is codex-only …`), because the trees it
carries are `review-stage.sh` snapshots, which record only codex's deny (`.codex-deny`).
`triage-cross-reviewer` passes a brief's `INPUT_DIR=<dir>` header line through as `--input-dir`
(codex briefs only).

### agy (read-only modes and build)

**Every agy run:** `cd <workspace> && env -i <cli_env: PATH… HOME=<stage>/cx/home TMPDIR=<stage>/cx/tmp> sandbox-exec -f
<agy profile> <agy> -p "<prompt>" --model <base slug> --effort <low|medium|high|xhigh>
--output-format stream-json --dangerously-skip-permissions --print-timeout <N>s [--json-schema
<stage>/cx/schema.json] </dev/null`. `<agy>` is the real file `AGY_BIN` names (default `agy` on
PATH, resolved like codex's). Flags verified live against agy 1.5.32 on 2026-12-16 under a copy of
this profile. agy's own `--sandbox` is never passed. The shared watchdog enforces the mode timeout
(`--timeout`) on top of `--print-timeout`.

- **Prompt on argv.** The assembled prompt (brief + footers) is one argv value, capped at 128000
  bytes (`AGY_ARGV_MAX`: Linux caps one argv string at 128 KiB, macOS argv + environment at
  1 MiB); over it is exit 2 naming `--input`, before any spawn.
- **Isolated HOME.** `<stage>/cx/home` holds only `Library/Keychains`, a link to the real
  `~/Library/Keychains` (agy's credentials are a login-keychain item, not a file). agy builds its
  `.gemini` state there, so it never needs the real `~/.gemini` (past conversations, user hooks,
  loose settings). One exception, "unified login" (agy 1.5.32): agy picks the keychain account of
  its `gemini` item (`antigravity-unified` vs `antigravity`) by whether
  `~/.gemini/antigravity-unified-session` exists in its HOME. When the real one exists, ext-run
  checks it outside the sandbox and creates an EMPTY file of that name in `<stage>/cx/home` —
  never the real file's bytes, never a link, and the profile gains no `~/.gemini` read; without
  it a migrated machine looks up the old account and the run fails the sign-in gate (exit 4).
  No real marker: nothing is created (a pre-migration sign-in keeps working). A failure to create
  it is UNAVAILABLE, like any other HOME setup failure.
- **The agy profile** differs from codex's (which is unchanged byte for byte) in these places: its
  `$HOME` reads are only the **login keychain's files** (Wave 32: `(subpath
  "~/Library/Keychains/login.keychain-db")` plus one rule confined to that dir for its
  `-shm`/`-wal`/`-journal` sidecars, the legacy `login.keychain` and the `.fl*` lock files;
  metadata on the dir and `~/Library`, so no listing) instead of `~/.codex` — every other keychain
  file (another keychain, the data-protection keychain dir) is unreadable, as are `~/.codex` and
  the real `~/.gemini`, and nothing under `$HOME` is writable; its write allow is only the
  workspace and `<stage>/cx`; and it ends with `(deny process-exec (literal "/usr/bin/open"))`, so
  a missing sign-in cannot open a browser. Before Wave 32 the profile read the whole
  `~/Library/Keychains`. The isolated HOME's
  `Library/Keychains` link still points at the whole dir; the profile, matching physical paths,
  is what narrows it. `/usr/bin/security` stays executable: agy reads its credential by running
  it, and denying it turned every live run into the sign-in UNAVAILABLE (exit 4, 2026-12-25; the
  narrowed reads alone sign in). So `security dump-keychain` can still list the login keychain's
  item names.
  agy's self-update writes into its install dir are denied by deny-by-default (harmless, not
  allowed). The preflight canaries run under the agy profile too (fail closed).
- **Gates** (same exit codes as codex's): a sign-in failure (`Authentication required` on stderr,
  or a result error naming authentication — agy waits 60 s, then exits 1 with status ERROR) is
  exit 4 `UNAVAILABLE: agy is not signed in … sign in once by running agy interactively`; then rc
  must be 0, the last `{"event":"result"}` must exist with `status` `SUCCESS` and a non-blank
  `response` (stdout); a read-only run with staged input also needs a `step_update` in state
  `DONE` whose tool is `read_file` or `run_command`, else exit 4 `UNAVAILABLE: agy answered
  without reading its staged input …`.
- **`--schema`**: passed as `--json-schema` with the caller's schema as given (no OpenAI-strict
  form, so no null-mapping of the reply); a non-JSON answer is exit 5.
- **Audit log**: `~/.claude/logs/ext-run/agy-commands.jsonl` beside codex's (same lock, prune and
  `EXT_RUN_AUDIT_LOG` override), one line per tool step (ACTIVE and DONE of one `step_index`
  collapse): `{ts, runId, mode, model, cwd, tool, command}`, where `command` is `run_command`'s
  `CommandLine` or a file tool's `Path` (first 500 chars) and `null` for any other tool — never
  another parameter (a write tool's content, a search query) and never output. The audit and the
  read gate read a step's tool name and parameters through ONE jq definition (`AGY_STEP_JQ`,
  Wave 32), tolerant of shape: a `tool_info` or `parameters` that is not an object reads as "no
  name" / "no parameters". Before, a string `tool_info` made the audit's slurping jq exit 5 (hidden
  by `2>/dev/null`), so every later step went unaudited while the line-by-line gate still passed.
- **Accounting**: `ext-run: <N> tokens (<S>s, agy/<model>) out=<M> effort=<E>` from the result's
  `usage`: N = `total_tokens` (else input + output + thinking), out = `output_tokens +
  thinking_tokens` (Gemini counts thinking apart from output).
- **Data boundary**: `AGY_BOUNDARY_CLEARED=1`, its own variable — a codex attestation never
  clears an agy run, nor the reverse. The material goes to Google: never PHI/clinical,
  `clip-creator`, COI-sensitive or Levaira material (`agents/triage-cross-reviewer.md`,
  `agents/triage-external.md`). On top of the attestation, the repo must carry `.agy-allow`
  (default-deny, above) and every read-only run must name its `--source`.
- **Build (Wave 31)**: `ext-run.sh build --vendor agy --level quick|builder|deep --workdir <repo>`
  is codex's build path with agy's adapter — the same disposable worktree (carry-in, hidden
  `.git`, stage-base commit), `--input` staged as `.agy-inputs/<name>`, the pure-delta capture,
  `apply_back` or `--patch-out`, `--check`, exit 6, the `NO changes` line and the accounting line;
  nothing is forked. The workspace is the worktree: the agy profile still writes only the
  workspace and `<stage>/cx`, plus the build-mode repo rule every build profile carries (the real
  repo, its main worktree and its git dir: no read, no write). Gates: the agy gates above (sign-in,
  rc, a `SUCCESS` result, a non-blank response) must hold before anything is applied; build mode
  is exempt from the read gate, as codex's is. `--print-timeout` is build's 20 m. Every tool step
  is audited (`write_file`/`edit_file` → their `Path`, `run_command` → its `CommandLine`, mode
  `build`, cwd = the worktree). `agents/triage-external.md` takes `VENDOR=agy` (never `top`,
  `EFFORT` up to `xhigh`, never `danger` work, only with the boundary cleared for Google) and passes
  `AGY_BOUNDARY_CLEARED=1 … --vendor agy`.

**Known limits.** (1) Web search cannot be switched off (no working agy setting found on
2026-12-16): every agy mode can search the web, not only `verify`. (2) `review-stage.sh` snapshots
carry codex's deny only, so `ext-run.sh` refuses `--input-dir` for agy (exit 2, before anything
is staged) and `triage-cross-reviewer` refuses an `INPUT_DIR` for `VENDOR=agy`; single files go
in with `--input`, deny-checked at their own path, and their origin is judged through the
required `--source` (Wave 32). `--source` is the caller's statement of origin: ext-run cannot tell
whether an `--input` really came from the named source. (3) The read gate accepts
only `read_file`/`run_command`; an input agy could consume only through another tool would be
refused. (4) Of the workflows only `triage-exec` plans agy (Wave 31b: `vendor: 'agy'` through
`triage-external`, `crossReview: 'agy'` through `triage-cross-reviewer`; never danger work, no
top level, effort up to `xhigh`, never in a bake-off); `triage-compare` and `triage-parity` still
accept only `claude|codex`. (5) One live agy build run (2026-12-17: builder, gemini-4-neon at
medium, 19.0k tokens, 26 s): the patch held only the two intended files (no agy state file landed
in it) and nothing outside the worktree was written. Not confirmed from that run: the real names
of agy's write/edit tools and their path parameter (the audit records `Path`, as live `read_file`
uses, so a write tool with another path parameter is logged with `command: null`).

### OS confinement (sandbox-exec) — fail closed

Staging controls what codex is *handed*, not what it can *reach*: codex's own seatbelt blocks
writes outside its workspace but not reads of the whole disk, its `sandbox_permissions` config
does not restrict reads, and an outer `sandbox-exec` does not nest with codex's own seatbelt
(every command rc 71 — the 2026-09-24 spike, codex-cli 0.156.1). So codex's sandbox is switched
off and **replaced** by a profile `write_profile` generates per run (SBPL, last match wins,
every path physical and escaped):

```
(version 1)
(allow default)
(deny file-read* (subpath "$HOME") (subpath "/private/tmp") (subpath "/private/var/folders")
                 (subpath "/tmp") (subpath "/var/folders"))
(deny file-read* file-write* (subpath <real repo>) (subpath <its git dir>) ...)   ; build only
(allow file-read* (literal "$HOME") (subpath "$HOME/.codex") (subpath <workspace>)
                  (subpath <stage>/cx) (subpath <each --allow-read>))
(allow file-read-metadata (literal <each ancestor of those paths>) ...)
(allow file-read* (literal "<per-user temp dir>/xcrun_db"))                          ; macOS
(deny file-write* (subpath "/"))
(allow file-write* (subpath "$HOME/.codex") (subpath <workspace>) (subpath <stage>/cx))
(allow file-write* (literal "/dev/null") (literal "/dev/tty") (literal "/dev/dtracehelper")
                   (regex #"^/dev/fd/[0-9]+$") (literal "/dev/ptmx"))
(allow file-write* (require-all (regex #"^/dev/ttys[0-9]+$")
                                (extension "com.apple.sandbox.pty")))
```

**Reads.** Nothing under `$HOME` or the temp dirs — where a parallel compare's sibling
stages and patches, other concurrent ext-run stages and Claude session scratchpads
(`/private/tmp/claude-<uid>/…`) live — is readable but `$HOME` itself (the directory entry),
`~/.codex`, the workspace, `<stage>/cx` and each `--allow-read` path (which may sit in a temp
dir). The stage root and `<stage>/meta` are not: codex gets the prompt on stdin and writes
the event stream through inherited fds. The ancestors of the readable paths get
**metadata only** (stat, never a listing): `realpath()` in git and node `lstat()`s every
component and fails on a denied `/private/tmp` without it. One temp-dir file is readable,
never writable: xcrun's tool-path cache, without which every `/usr/bin/git`, `python3`,
`make`… shim takes ~2 s instead of ~20 ms; writable, it could redirect those shims for later,
unsandboxed sessions.

**Writes are deny-by-default:** nothing anywhere — a user-owned `/opt/homebrew`,
`/Users/Shared`, `/private/var/tmp`, mounted volumes — but `~/.codex`, the workspace,
`<stage>/cx` and these device files. Each was verified 2026-09-24 (macOS 26.6, codex-cli
0.156.1) with a kill-on-touch rule and the stub; hard links, clones, renames, symlinks,
fifos and Unix sockets outside the allowed dirs are denied too:

| Device | Why |
|---|---|
| `/dev/null` | every shell redirect (`>/dev/null 2>&1`) |
| `/dev/tty` | bash, sh and zsh open it at every start (also under git's and python3's xcrun shims); a headless run has no controlling terminal, so the open fails ENXIO exactly as unsandboxed |
| `/dev/dtracehelper` | dyld opens it at every process start (sh, bash, zsh, git, python3, node, codex) to register DTrace probes; no filesystem effect |
| `/dev/fd/N` | `> /dev/stdout`, `2> /dev/stderr`, `tee /dev/stderr`, `>(…)` process substitution |
| `/dev/ptmx`, `/dev/ttysN` | codex's `exec_command` allocates a PTY when the model passes `tty: true`; a tty is writable only if it was created inside the sandbox (the `com.apple.sandbox.pty` extension), so the user's own terminals stay unwritable |

`<stage>/cx` is codex's scratch (TMPDIR, the `-o` file, the schema copy). `<stage>/meta` —
the prompt, the `--json` event stream, stderr, the profile and the build worktree's hidden
`.git` — is neither readable nor writable by codex, so it cannot rewrite its own audit trail
or swap in a gitdir for this script's later (unsandboxed) git calls. In build mode the real
repo, its main worktree and its git dir are denied outright (this matters for repos outside
`$HOME` and the temp dirs, which no other read rule covers).

**Fail closed, no opt-out:** no `sandbox-exec` (Linux) is exit 4 before anything runs; a
preflight then runs `/bin/sh` under the profile and requires it to apply (exit 0) **and** to
enforce: its writes to two paths the profile denies must not land — the stage root (inside
the temp dirs) and `.ext-run-canary-<run id>` in `/Users/Shared` (else `/private/var/tmp`,
else `/var/tmp`), outside `$HOME` and the temp dirs, where only deny-by-default stops it. A
landed canary is removed, then exit 4 and codex never starts; no qualifying canary dir, or a
canary path that already exists, is exit 4 too. The canaries guard against an accidental
no-op or a regressed profile (the pre-2026-09-24 one passes the stage canary and is caught by
the outside one); whoever controls `PATH` controls `CODEX_BIN` as well.

`--allow-read PATH` widens reads only, and is refused (exit 3) when the deny check refuses
PATH, when PATH is `$HOME` or an ancestor of it (that would re-open every repo), or when a
deny-listed repo or a deny marker of the vendor (codex: `.codex-deny`; agy: `.agy-deny` or
`.codex-deny`) lies anywhere beneath it.

Known limits: `~/.codex` stays writable (auth refresh, logs), so a run could edit
`~/.codex/config.toml` or `~/.codex/AGENTS.md`, which ext-run ignores (`--ignore-user-config`)
but an interactive codex session would load. zsh here-documents write to `$TMPPREFIX`
(default `/tmp/zsh`), which is denied, so a `cat <<EOF` inside a `zsh -lc` command fails.

### Command audit log

codex runs `--ephemeral`, so nothing of what it ran would survive the stage. After every run
(also a failed or interrupted one) ext-run appends one JSONL line per `command_execution`
item of the `--json` stream — item.started/item.completed collapse to one — to
`$EXT_RUN_AUDIT_LOG` (default `~/.claude/logs/ext-run/codex-commands.jsonl`):
`{ts, runId, mode, model, cwd, command (first 500 chars), exitCode}`. **Never**
`aggregated_output` or any file content. The log is written by ext-run, outside the sandbox;
a dir that cannot be created is exit 4 before codex runs. Lines older than 30 days are pruned
opportunistically, under a `mkdir` lock concurrent runs share.

### Build mode never touches the caller's working tree

1. `git worktree add --detach <stage> HEAD` — a disposable checkout of `--workdir`'s repo;
2. carries the caller's uncommitted work in (`git diff HEAD --binary` applied with
   `--index`, plus every untracked file from `git ls-files --others --exclude-standard`);
3. commits that carried state as the stage base, so the result patch is the **pure model
   delta** rather than a re-application of the caller's own changes;
4. points the CLI (codex: `-C` + cwd; agy: cwd) at the worktree — never at the real repo;
   staged `--input` files go in `.<vendor>-inputs/` (`.codex-inputs/`, `.agy-inputs/`). For the
   duration of the run the worktree's `.git` file — which names the REAL repo's gitdir — is moved
   into the script's private meta dir (not writable by the CLI), so the CLI cannot discover or
   write the real repository through git; it
   is restored (any `.git` the CLI created is discarded) before the capture, and always in
   the exit trap;
5. captures `git add -A && git diff --cached --binary` into `--output` (a `mktemp` file
   when `--output` is omitted; the path is always printed on stderr). `add -A` honours
   `.gitignore`, so a deliverable at an ignored path comes back as "no changes";
6. applies that patch back (`apply_back`, the single writer of the caller's tree) ONLY after
   a clean pre-check: `git apply --check` then `git apply`; else `git apply --3way --check`
   then `--3way` (for a tree that drifted while the CLI ran) — and since `--3way --check`
   exits 0 even when the merge *would* conflict ("Applied patch to 'f' with conflicts.",
   git 2.54), a 3-way check is clean only without "conflict" in its output. Anything else
   writes nothing: exit 6 with the tree byte-identical (one exception: a clean 3-way check followed by a failing `--3way` apply, a race with a concurrent edit — ext-run then says to inspect the tree). `--index` is deliberately *not*
   used: it refuses any path whose worktree copy differs from the index;
7. removes the worktree on every exit path, including failures — `EXT_STAGE_KEEP` cannot
   defeat that.

The patch is captured before the result gates, so a failed run still leaves something
inspectable, and it is applied only if every gate passes.

**Compare support.** `--patch-out FILE` writes the patch to FILE and never applies it; it
refuses (exit 3) when the caller's tree has uncommitted or untracked changes, so every
candidate starts from clean HEAD. `--check CMD` runs CMD (`bash -c`) in the worktree after the
run passed its gates, after the patch was captured (check artifacts never enter it) and
outside the model sandbox; it prints `CHECK rc=<n>` plus the last 20 lines of output on
stderr and never changes the exit code.

### Exit codes (the contract every caller keys off)

| Code | Meaning | Caller action |
|---|---|---|
| 0 | OK — stdout is the model's answer (the JSONL events with `--raw`) | relay |
| 2 | USAGE — bad mode/flags/missing file/bad tiers file, an agy read-only run without `--source`, a refused `EXT_RUN_ENV_PASS` name; nothing ran | caller bug, fail loud |
| 3 | REFUSED — deny-list hit, agy on a repo without `.agy-allow`, boundary not attested, the vendor not listed in the tiers file for this level/mode, a refused `--allow-read`, or `--patch-out` on a dirty tree; nothing ran | return `REFUSED: …` |
| 4 | UNAVAILABLE — CLI missing, no `sandbox-exec` or a profile that does not apply/enforce, audit log dir not writable, non-zero exit, timeout, a codex failure event / an agy result that is missing or not `SUCCESS`, agy not signed in, empty response, a read-only run with staged input that never read it (the read gate: codex no command completed with exit 0; agy no `read_file`/`run_command` step reached DONE), or the build stage could not be prepared | return `UNAVAILABLE: …`; never substitute your own work, never read as "no findings" |
| 5 | SCHEMA — `--schema` given and the response is not valid JSON | retry once or report INCOMPLETE |
| 6 | APPLY — build only: the patch would not apply cleanly to the real repo, so NOTHING was written (the tree is unchanged). The patch is left at `--output`; the answer still went to stdout | resolve by hand, or re-run |

Every REFUSED/USAGE decision is made before any availability check, so a refusal is the same
exit 3 on a machine without `sandbox-exec`.

**Exit 0 alone is never proof of work.** A failed codex turn emits `turn.failed` and
`{"type":"error"}` events, exits 1, and writes no `-o` file; the codex gate needs rc 0, a
non-empty `-o` file and no failure event. A codex rate limit is therefore UNAVAILABLE too.

**The read gate.** rc 0 with a final message can still mean codex never read its input: on
2026-11-21 five review runs exited 0 saying they could not read `inputs/input.md` (every tool
call timed out), and their event stream held no `command_execution` item at all. codex reaches
a staged file only through a tool, and every local read (plain shell or the session-based exec
tool) is a `command_execution` item. So a **read-only** run with at least one `--input` or
`--input-dir` also needs an `item.completed` event whose `item.type` is `command_execution` and
whose `item.exit_code` is 0; otherwise exit 4, `UNAVAILABLE: codex answered without reading its
staged input (no command completed with exit 0; rc 0 is NOT sufficient) — final message: …`
(its first 300 characters, on one line). Build mode and runs with nothing staged are exempt.
Known limit: an input codex could only consume through a non-shell tool (e.g. an image via
`view_image`) would be refused by this gate.

### Deny-list and the data boundary

Applied to the resolved path of `--prompt-file`, `--workdir` (and its repo top level), a
`--schema` file, every `--input`, every `--source` (also beneath it) and every `--allow-read`;
for agy, the `.agy-allow` rule (above) is then applied to `--workdir`, `--source`, `--allow-read`,
`deny-query` and any sent file that lies in a git repo, and never overrides a deny. "Resolved" is the whole symlink
chain (`resolve_path`, bash-3.2 `readlink` loop), not just the parent dir, and the resolved
path is also the one that is read — a link in an allowed dir pointing into a denied repo is
refused, never followed:

1. refuse if any **path component equals** a denied name — component equality, not
   substring, so `…/clip-creator/media` refuses and `…/clip-creators-lab` does not.
   `clip-creator` is hard-denied for every vendor; `CODEX_DENY_REPOS` adds names for codex
   **and agy**, `AGY_DENY_REPOS` for agy only (agy's boundary is the stricter one, so agy
   honours codex's denies as well as its own; codex never reads agy's);
2. refuse if one of the vendor's markers — `.codex-deny` for codex; `.agy-deny` or
   `.codex-deny` for agy — exists anywhere from that path up to **and including** `$HOME` (or
   `/` for a path outside it): a per-repo opt-out that needs no edit to this script
   (`--allow-read`/`--input-dir` also refuse those markers anywhere beneath them, and so does
   `deny-query --vendor agy`). codex ignores `.agy-deny`;
3. refuse unless the vendor's own attestation is `1`: `CODEX_BOUNDARY_CLEARED=1` for codex,
   `AGY_BOUNDARY_CLEARED=1` for agy (never interchangeable) — clinical/BCH/PHI (no BAA) is not a
   path pattern, so it stays an explicit caller attestation. COI material may go to codex
   (training opt-out confirmed, 2026-09-25), never to agy.

A path inside a linked git worktree is also checked as the **main worktree** of its repository
(`main_worktree_of`, via `--git-common-dir`), so a `.codex-deny` on a source repo also refuses
its staged checkouts, bake-off challengers included (for codex and agy alike).

The workspace (`-C`, cwd, the profile's workspace rule) is **not** a caller option: the script
supplies exactly one value, its own run directory, after that path has passed the deny check.

### Environment

| Var | Effect |
|---|---|
| `CODEX_BIN` / `AGY_BIN` | the codex / agy executable (default `codex` / `agy` looked up on PATH); resolved to its real file |
| `CODEX_DENY_REPOS` / `AGY_DENY_REPOS` | extra space-separated names codex and agy / agy only must never see (`clip-creator` is always denied) |
| `CODEX_BOUNDARY_CLEARED` / `AGY_BOUNDARY_CLEARED` | the run's vendor's own variable must be `1`, else REFUSED before anything runs |
| `EXT_STAGE_KEEP` | `1` keeps the staging dir (its path is printed on stderr). Never keeps the build worktree |
| `EXT_RUN_AUDIT_LOG` | the command audit log of the run (default `~/.claude/logs/ext-run/<vendor>-commands.jsonl`) |
| `EXT_RUN_ENV_PASS` | space-separated variable **names** passed through to the CLI (Wave 32). Each CLI starts from an empty environment (`/usr/bin/env -i`) plus `cli_env`'s list, the single owner: `PATH USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TERM TZ` (when set), `HOME` and `TMPDIR` as ext-run sets them (codex: the caller's `HOME`, no `CODEX_HOME`; agy: its isolated HOME), then these names. A name matching `SSH_AUTH_SOCK`, `CLAUDE_CODE_*`, `ANTHROPIC_*`, `GEMINI_*`, `GOOGLE_*`, `OPENAI_*`, `*_TOKEN`, `*_KEY` or `*_SECRET` (`env_never_pass`), one ext-run sets itself (`HOME`, `TMPDIR`, `CODEX_HOME`) or a non-name is exit 2. The test suite passes its stubs' control variables this way; a live setup that needs a proxy (`HTTPS_PROXY`) or CA bundle variable would too |
| `TRIAGE_TIERS` | the tiers file to read (overrides the installed and repo copies) |
| `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, `GIT_OBJECT_DIRECTORY`, `GIT_ALTERNATE_OBJECT_DIRECTORIES`, `GIT_COMMON_DIR`, `GIT_NAMESPACE`, `GIT_CEILING_DIRECTORIES` | **cleared** at the top (also by `patch-check.sh`, `stage-worktree.sh`, `parity-suite.sh`): an inherited absolute `GIT_DIR`/`GIT_WORK_TREE` (a git hook's environment) would otherwise redirect `git -C` into another repository |

Vendor-side token spend is invisible to `triage-usage.sh`, so each run echoes
`ext-run: <N> tokens (<S>s, codex/<model>) out=<M> effort=<E>` to **stderr**: `N` =
`input_tokens + output_tokens` summed over `turn.completed`; `out=` = `output_tokens`
(reasoning included), the part a bake-off compares; `effort=` is the effort the run actually
used (`agents/triage-external.md` relays this line verbatim — the last line of its report).
`triage-compare.js` cross-checks `effort=` against the candidate's asked-for effort: a
mismatch (like a model mismatch) makes the candidate `invalid`.

### Requirements and tests

`bash` (3.2+, macOS default), `jq`, `sandbox-exec` (macOS) for any codex or agy run, and `git`
for build mode.

`test/ext-run.sh` (wired into `make test`) is hermetic: a stub `codex` (a shell script living
in the test's `$HOME/.codex`) replays canned JSONL events and logs its cwd, argv, prompt and
whether it ran confined. On macOS every stub run goes through the REAL generated profile, and
the P* checks prove enforcement: workspace read/write works; a file under `$HOME/projects`,
writes to `$HOME` and `/private/tmp`, and writes to the private meta dir are denied; outside
`$HOME` and the temp dirs (`/private/var/tmp`, `/Users/Shared`) no file, dir, symlink,
rename-out or write through a hard link lands; with the stage under a real `/private/tmp`
fixture and `$HOME` elsewhere, a sibling stage, a sibling candidate's patch, a
Claude-scratchpad-like dir, a file in the per-user temp dir and the stage's own meta are
unreadable while the workspace and an `--allow-read` dir in the temp dirs stay readable; a
login zsh, git (init, realpath, commit), python3, a PTY and `/dev/fd` work; an
`--allow-read` dir is readable and read-only; in build mode the real repo (outside `$HOME`
and the temp dirs) and its git dir are unreadable and the hidden `.git` cannot be rewritten;
missing / non-applying / non-enforcing `sandbox-exec` is exit 4 with the stub never run —
including a double that stops only the stage canary and the real `sandbox-exec` on the old
allow-by-default write rule, both caught by the outside canary, which is then removed. Where
`sandbox-exec` does not exist (Linux CI) a NON-confining test double that forges the
preflight canary stands in, the enforcement checks SKIP, and everything else — the profile
text included — still runs. Also covered: the flag table, the
deny-list, `--allow-read` refusals, `--input-dir` (I*: a whole tree copied, links inside kept,
absolute / `../` / directory links out refused, deny-listed repos and markers in or above it,
`$HOME`, the size cap, special files, name collisions, read-only modes only), the audit log
(fields, no output, failed runs, prune), the exit-code contract, the watchdog, `--patch-out`/`--check`, the build-worktree round trip, symlink
chains, a marker at `$HOME`, an inherited `GIT_DIR`, a trailing option with no value, and
`tiers-sync.sh`/`triage-tiers.sh`. agy (AG*): a stub `agy` in `/private/var/tmp` (the agy profile
can read it there) replays stream-json and logs through fds 9/8 the harness opens (inside the
sandbox nothing but its workspace and scratch is writable); on macOS every agy stub run goes
through the real agy profile, and the probe proves the 2026-09-24 incident cannot recur (a staged
file copied over a real repo file, under `$HOME` or outside it, is denied) and that `$HOME`,
`~/.codex`, the real `~/.gemini`, the stage's meta dir, the keychains (writes), agy's install dir
and `/usr/bin/open` are out of reach. AG10* pin the deny split: `.codex-deny` and
`CODEX_DENY_REPOS` refuse agy too (paths, `--allow-read` beneath, `deny-query --vendor agy`),
while `.agy-deny` and `AGY_DENY_REPOS` never refuse codex; AG8e/AG8g refuse `--input-dir` for agy;
AG1–AG1d refuse `--level top` for agy (even with a `levels.top.agy` entry). AGB* (Wave 31) run
agy builds through the real worktree path: applied back with the carried work intact and a pure
delta, `--patch-out`, no change, status ERROR / sign-in failure after an edit (exit 4, nothing
applied), exit 6, the read gate's build exemption, level resolution, attestation, deny rules on
`--workdir` and its main worktree, model checks, the build audit lines and profile text, and on
macOS a probe that writes the worktree (applied) while writes to the real repo and its `.git`,
`$HOME`, the real `~/.gemini`, the keychains (link and real path), a path outside `$HOME` and the
hidden `.git` are denied, and a repo outside `$HOME` is unreadable. AGB13–AGB13d run the wrapper
seam: `agents/triage-external.md` step 6's own command block, rendered for `VENDOR=agy` from the
`<VENDOR>` and the "`X` for `VENDOR=v`" attestation map that step names, against the stub — RC and the CHANGED section (edit:
exactly the two changed paths; no change and status ERROR: empty), and the step-9 reply built
from them read by triage-exec.js's own `classifyBuild()` (work; with `CHANGED FILES: none`, not).
Wave 32: AGA* pin agy's default-deny — every read-only mode refuses a run without `--source`
(exit 2, before the attestation); an uncleared `--source` (plain dir or repo), `--workdir`,
`--allow-read` and `deny-query --vendor agy` are exit 3; a source deep in a cleared repo and a file
in a cleared plain dir pass; a marker above the top level counts for none of them; deny beats allow
(`.agy-deny`, `.codex-deny` above and beneath, `clip-creator`, `AGY_DENY_REPOS`, each fixture
carrying `.agy-allow`); codex ignores the marker and checks an optional `--source` (up the tree and
beneath); AGA9 runs `triage-cross-reviewer` step 4's own command block for `VENDOR=agy` (with a
SOURCE: runs; without: exit 2). N* pin the clean environment for both vendors (a planted
`FOO_TOKEN`, `SSH_AUTH_SOCK`, `*_API_KEY`, `CLAUDE_CODE_*`, `GEMINI_*`/`GOOGLE_*`, `*_SECRET` are
absent, `PATH` present, nothing outside the allowlist) and every refused `EXT_RUN_ENV_PASS` name;
AGA10* the allow rule on the files sent (`--input`, `--prompt-file`, a `--schema` file inside an
uncleared repo is exit 3 under a cleared `--source` / `--workdir`; scratch files need no marker);
AG12e/AG13h/AG13i the keychain narrowing (macOS: a non-login keychain, the data-protection dir and
a listing are denied while the login keychain stays readable and `security` can start); AG11g a string `tool_info` that no longer hides later steps from the
audit.
`qc/mutate.sh` proves the confinement and audit
guards have teeth (#56–#58), deny-by-default writes, the temp-dir read rule and the outside
canary (#60–#62), the `--input-dir` outside-symlink refusal (#70), as well as the git-env,
symlink and apply-back guards (#49–#51), and every agy guard (#413–#440, #442–#449; #441 the lint
pattern for a hard-coded `gemini-*` id; #450 lint 6c2, agy never in `DANGER_FAMILIES`; #451 the agy
column of `triage-tiers.sh`; #455 the wrapper's `VENDOR=agy` substitution pairs; #412, the Wave 30
build refusal, was retired with it; Wave 32: #472–#483 the default-deny rule, `--source` and deny
beats allow, #484–#485 the keychain narrowing and the `security` deny, #486–#490 the clean
environment and `EXT_RUN_ENV_PASS`, #491–#492 the shared step parser, #493 the cross-reviewer's
`--source`).

**Known limitation — `--check` is not sandboxed.** The check command runs in the disposable
worktree with this user's full rights, OUTSIDE the model sandbox, and it may execute code
codex wrote (tests, Makefiles, scripts). The worktree is the only confinement. The same holds
for `patch-check.sh`. A seatbelt profile would close this, but would also block checks that
need LibreOffice (grant-forge's docx rendering), so it is deliberately not done.

## `patch-check.sh` — the independent grader of a bake-off

```
patch-check.sh --repo DIR --base REV --check CMD [--check CMD2 ...] [--overlay DIR]
               [--timeout SECS] [--env-map FILE] [--baseline-on RCS] [--summary --tail-dir DIR] PATCH...
patch-check.sh --print-env --check CMD [--check CMD2 ...] [--env-map FILE]
```

`workflows/triage-compare.js` runs one brief on several candidates (Claude levels, codex),
each writing a patch. The candidates' own claims about their checks are never the grade; this
script is. `--check` is repeatable: `triage-compare.js` passes each of the brief's `checks` as
its own `--check`, and the GRADED run is ONE command, `bash -c 'A' && bash -c 'B'` (each check
single-quoted; one check runs as written) — the very command the candidates are shown — in ONE
process group under ONE `--timeout`: a check may rely on what an earlier one left running (a
server it started) until the run ends, and one check's own `||` fallback can never mask an
earlier check's failure. Checks run one by one only in `--baseline-on`'s classification pass
(below). For each PATCH, in argument order:

1. `git worktree add --detach` a fresh worktree of DIR at REV under a temp dir (hooks off),
   then `stage-worktree.sh link --base <the REV's sha>` on it (**Stage links** below) to learn
   the set L of links a staged worktree gets, and removes those symlinks again;
2. `git apply --binary`, falling back to `git apply --3way` (a conflict is `applies:false`);
   an **empty** patch file applies trivially and is still checked; diffstat and `files` are
   taken here, with no link present;
3. copies `--overlay DIR` into the worktree after the patch, still with no link present: hidden
   tests the candidates never saw, kept out of the diffstat. Never copied (`overlay-failed`, the
   check not run) when the overlay holds a linked path, or when an entry's destination — or a
   directory above it — is a symlink the patch made (GNU `cp` writes THROUGH a destination
   symlink, possibly out of the worktree);
4. `stage-worktree.sh link` again, right before the checks: a result other than L means the
   patch occupies a linked path — rejected (`applies:false`, `rc:null`, tail `REJECTED …`);
5. runs the graded command from the worktree root under a wall-clock watchdog (default 600s;
   over time = rc 124), with `PYTHONPATH`, `PYTHONHOME`, `PYTHONSTARTUP`, `NODE_PATH` and
   `PERL5LIB` unset (`SOURCE_BOUND_ENV`, the one list: inherited, they could import the source
   repo's code — a module the patch deleted would still load), the mapped `$PARITY_` tool
   variables exported (see
   **Parity env map** below) and `XDG_CACHE_HOME`, `TMPDIR` and `GRANTFORGE_CACHE_DIR` all pointed at a fresh
   per-patch dir beside the grading worktree (`<tmp root>/cache-<n>`, removed with it) — a check
   never refreshes a real user cache. grantforge honours `GRANTFORGE_CACHE_DIR` (its
   `config.cache_dir()`, whose default is `~/Library/Caches/grant-forge`, not XDG); the other two
   cover tools that follow XDG or `$TMPDIR`. (An old grant-forge base that still wrote its cache
   inside the package dir writes into the grading worktree, which is discarded.);
6. removes the worktree and its `.git/worktrees` bookkeeping (`cleanup_wt()`, also on every
   exit path via the trap).

It prints one JSON line per patch on stdout:

```json
{"patch":"/abs/x.patch","applies":true,"rc":0,"rcs":[0,0],"failedCheck":null,"diffstat":"1 file changed, 2 insertions(+)","tail":"<last 20 lines of check output>"}
```

`rc` is the graded run's exit (0 when all pass). `rcs` (each check's rc in order up to the one
that failed) and `failedCheck` (its 0-based index, null when all passed) are known with one
check, or when all passed (`rcs` all 0); with several checks and a failure they come only from
the `--baseline-on` rerun below, else `rcs` is `null` (which check failed is unknown). `rcs` is
`[]` when no check ran.

`--baseline-on RCS` (a comma-separated list of exit codes; `triage-compare.js` passes `126,127`,
"the check could not RUN") is the classification pass, the only place checks run one by one
(each its own `bash -c`, process group and `--timeout`). When a patch's graded run exits with
one of them: (a) with several checks the patch is re-graded check by check, stopping at the
first failure, to find WHICH check it was — `rcs`/`failedCheck` are kept only when that rerun
fails with the same rc, else they stay `null` (a check that needed an earlier one's background
process, a flaky check); (b) the result gets `"baseRc"` — THAT check's rc on the **pristine**
base — and `"baseRcs"`, every check's rc there. The base is an empty patch through the same
steps (links, overlay), run once per invocation, on first need, with EVERY check run even past
a failure. Both are `null` when the base could not be graded or the failing check is unknown.
The tail gains a line for each. The verdict is `triage-compare`'s (below). Without the flag
there is never a `baseRc`.

`applies:false` means `rc:null` and the check never ran; `tail` says why (including "patch file
not found"). `"error":"overlay-failed"` (with `applies:true, rc:null`) means the patch applied
but the `--overlay` copy failed, so the hidden tests are missing and the check was NOT run: the
patch is ungradable — `triage-compare.js` maps it to `invalid`, `parity-suite.sh verify-task`
to "neither base-fails nor solution-passes"; never a pass or a fail. `"error":"harness"` (with
`applies:false, rc:null`) means the GRADER itself failed (the patch file is missing, no temp
dir, no worktree, a stage-link step that failed, or whose output was not exactly one well-formed
result — empty, two objects, a malformed member, a non-null `env` from an outdated owner) — also ungradable, and never the candidate's
fault; `error` appears only in these two cases. Exit 0 = every patch was reported; exit 2 = usage
error (bad flag, a flag with no value, not a repo, unknown REV, an unmapped `$PARITY_` variable,
a malformed `--baseline-on`), nothing ran. It never applies a patch or copies an overlay into the
caller's working tree, index or HEAD; what the CHECK writes through a stage link is the
exception (next section) — detected by the bake-off's leakcheck, not prevented.

`--summary` (requires `--tail-dir DIR`, an absolute path, created if needed) prints ONE line
instead of one JSON object per patch:

```
PATCHCHECK {"base":"<sha>","results":[{"patch","applies","rc","rcs","failedCheck","diffstat","files","filesTruncated","tailFile"[,"error"][,"baseRc","baseRcs"]},...]}
```

— so a relay copying the line never sees candidate-written check output. Each patch's tail is
written to `--tail-dir DIR/<n>.tail` (`n` = its argument position) and `tailFile` names it;
`files` is the paths the applied patch changes (at most 200, else `filesTruncated:true`),
computed **before** the overlay. `triage-compare.js` parses the `PATCHCHECK ` line, cross-checks
it against `stage-worktree.sh`'s `leakcheck --line` output (sha, patch order, status/rc) and
treats a missing, garbled, or mismatched line the same as `error:"harness"` — invalid, never a
pass or a fail. It grades a 126/127 as `check-environment` only when the result pins the
failing check (`failedCheck`; `rcs` 0 before it, `rc` there) and the base's checks ran the same
way up to it — its first failing check is that check, with the same rc (`baseRcs[0..f]` equal to
`rcs`). The base running that check (any other rc) makes it the candidate's `fail`; the base
failing it with 126/127 but differently before it (base `[1,127]`, patch `[0,127]`: a failed
prerequisite on the base) is `INCONCLUSIVE` — `invalid`, never booked as pass or fail, not
`check-environment`. Unpinned, or no usable `baseRcs`: ungradable.

### Stage links — the grading worktree gets the candidates' toolchain

A repo that commits a `.triage-stage-links` (see `stage-worktree.sh` below; e.g. `.venv`) gets
its gitignored toolchain symlinked into every staged worktree — and, through the same owner
(`stage-worktree.sh link --base <sha>`: the grants read at the bake-off's base sha, refusal
rules, which paths), into every grading worktree, so a check like
`.venv/bin/python -m pytest` exits as it did for the candidates instead of 127. Because every
call reads the grants at the same sha, the candidates and every grading worktree share one
grant however HEAD moves during the run. No such file at the sha: no links, grading unchanged.
`stage-worktree.sh` must sit beside `patch-check.sh` (missing = exit 2).

The links exist only while CMD runs. While the patch is applied and the overlay copied there is
none, because `git apply --3way`'s fallback ("Falling back to direct application") and GNU `cp`
write THROUGH a symlink they meet — a patch adding `.venv/bin/x`, or an overlay file landing on a
link, would reach the real repo. Hence steps 1–4 above: L is taken on the pristine worktree, the
overlay is copied with no link present (and refused when it would pass through a symlink the
patch made), and a patched worktree that no longer gets exactly L (the patch made `.venv/…` or
`.venv` itself, so the link is refused as already present) is rejected rather than graded with a
toolchain the candidate supplied. A patch that un-ignores a linked path is graded normally:
diffstat and `files` were taken before the links came back. Refusal warnings ("entries NOT
linked") close the tail. What the CHECK itself writes through a link is **not prevented**: it
lands in the real repo, as in a staged worktree, and is **detected** afterwards — the bake-off's
`leakcheck`, which runs after grading, reports it unless `.triage-leakignore` excludes it.
Removing the worktree never follows a link.

**Links are only for self-contained toolchains.** A linked path that refers back to the repo —
an editable install (`*.pth`, `*.egg-link`, editable `direct_url.json`, setuptools'
`__editable__` finder naming the repo), a `.pth` path line, absolute or RELATIVE, that resolves
into it, or a symlink inside the linked path that does (`node_modules/local ->
../packages/local`) — would import the SOURCE repo's code, not the patched worktree's: the check
would grade the wrong code. `stage-worktree.sh` refuses such a link ("imports the source repo:
…"), so the check exits 127 on the patch and on the base alike (`baseRc`) and `triage-compare`
grades it `check-environment`. There is **no override**: an environment that points back to the
source repo can never be isolated by precedence — with `PYTHONPATH=<worktree>/src` first, a
module the patch DELETED is still imported from the repo through the editable install. (The
former `.triage-stage-env` override is retired: a committed one is ignored with a one-line
notice in the tail.) A self-contained venv — no reference to the repo, the project imported
from the check's cwd, the grading worktree's root — links and grades the worktree's code.

Known limits (not detected; such a toolchain can still grade against the source repo's code):
- a linked path whose `site-packages` (or another directory inside it) is a symlink to a directory OUTSIDE the repo: the scan does not follow directory symlinks, so a repo-bound `.pth` in the target is never read.
- an editable finder (`__editable__*`) or other metadata naming the repo through an alias path (`/alias/repo/src`, `/alias/repo` a symlink to the repo): finder mappings are compared textually, not physically resolved like `.pth` lines.

### Parity env map — no real paths to candidates

Task checks are shown to candidates, so they never name a real tool path (a
`/Users/…/.venv/bin/python` tells a candidate where the source repo lives). A check names a tool
only as an env var **`PARITY_[A-Z0-9_]+`**, quoted as usual: `"$PARITY_PY_3DP" -m pytest`. The
**env map** — `--env-map FILE`, else `$PARITY_ENV_MAP`, else `~/.agents/parity/envs.json` — is a
JSON object mapping each variable to an absolute path:

```json
{"PARITY_PY_3DP": "/abs/parity/env/3dp/bin/python", "PARITY_MKDOCS_3DP": "/abs/parity/env/3dp/bin/mkdocs"}
```

`resolve_env()` in `patch-check.sh` is the one owner of the rule: it collects every
`$PARITY_…`/`${PARITY_…}` reference in CMD (bash's full name, so `$PARITY_py` is refused, not
read as `PARITY_`), and exits 2 naming the variable when it is unmapped, when there is no map,
or when the map is not `{"PARITY_<NAME>": "/abs"}`. A check that references none never reads the
map. The mapped values are exported into the check at grading, OUTSIDE any sandbox. `--print-env`
prints the same resolution as `export PARITY_X='…'` lines (`parity-suite.sh` materialize and
verify-task call it). Candidates see the checks with the variables UNEXPANDED; only a task with
`"selfCheckEnv": true` lets them run the checks themselves (see `parity-suite.sh`) — the
trade-off: `.parity-env` reveals tool paths, never repo content.

The graded run is one process group; on timeout the whole tree is killed, and after the run
`reap_tree` kills anything it left running (a background server, a TERM-ignoring child) before
the worktree is removed — a server one check started stays up for the later checks. **Not a sandbox:** the check executes candidate-written code
(tests, Makefiles) with this user's rights, confined only by the disposable worktree — see the
`--check` limitation under `ext-run.sh`; a seatbelt profile would block LibreOffice-based checks.

`test/patch-check.sh` (wired into `make test`) runs it against scratch repos: applies+pass,
applies+fail, non-applying, empty, binary/new file, overlay visible to the check but absent from
the diffstat and the caller's tree, caller tree/index/HEAD untouched, worktrees cleaned (also
after a timeout), missing patch, usage errors (incl. a trailing flag with no value), overlay
copy failure (`overlay-failed`), an inherited decoy `GIT_DIR`, grandchildren killed (timeout and
normal exit), the env map (export with quoting intact, `PARITY_ENV_MAP`, `--env-map` precedence,
unmapped / missing map / invalid map / bad name => exit 2 before anything runs, a map-free check
never reading it, `--print-env`) and the per-patch cache dir (all three variables, one dir per
patch beside its worktree, removed), and the stage links (a venv-dependent check exits 127
without `.triage-stage-links` and passes with it; refusals unchanged and named in the tail; a
patch bringing its own `.venv` rejected with the real one untouched; an un-ignoring patch's
`files` free of the link; an overlay holding a linked path, or meeting a symlink the patch made
(into the repo, into a linked path, a symlinked directory), `overlay-failed` and never copied; a
failing, empty, doubled or malformed link step = `harness`; a missing `stage-worktree.sh` = exit
2; the grants read at the base sha, not a moved HEAD; a committed `.triage-stage-env` ignored
(nothing exported, a notice in the tail); `--baseline-on`'s `baseRc` (a deleted / un-chmodded
script: base 0; a missing toolchain: base 127); a REAL Python venv whose editable `.pth` names
the repo — linked by hand it imports the source repo's package (and a patch that DELETES the
package still imports, even with `PYTHONPATH=<worktree>/src` first), `patch-check` refuses it
(127 on patch and base, a committed `.triage-stage-env` changing nothing), while the same venv
without the `.pth` (self-contained) is linked and the check, run from the worktree root, imports
the grading worktree's patched code; and repeated `--check` (`&&` semantics, `rcs`,
`failedCheck`, an empty `--check` = exit 2, and the base run past a failure: a patch fixing
check 1 and failing check 2 with 127 gets that check's base rc, `baseRcs` `[1,127]` →
`baseRc` 127, or `[1,0]` → 0); the graded run as ONE `bash -c 'A' && bash -c 'B'` (a later
`||` masks nothing, single quotes survive; a background process check 1 starts is still up for
check 2 and reaped after; a failure without `--baseline-on` leaves `rcs` null, a rerun that does
not reproduce the rc pins nothing); and `SOURCE_BOUND_ENV` (all five variables unset in the
check; a self-contained venv with an inherited `PYTHONPATH=<repo>/src` sees a deleted package
as deleted).
`qc/mutate.sh` #32, #48, #63 (unmapped variable ignored), #66 (cache env not set), #337–#342
(stage links: never linked, kept during apply, occupied path graded, overlay copied through, a
failed link step read as none, missing owner not fatal), #353, #354, #356 (a malformed link
result read as none, no overlay alias guard, `--baseline-on` ignored) and #370–#372 (the base
stopping at its first failure, `baseRc` from the base's first failing check, an outdated owner's
`env` accepted), #379–#382 (import settings inherited, the list cut to `PYTHONPATH`, the graded
run split check by check, an unreproduced rerun trusted) prove those assertions have teeth.

## `stage-worktree.sh` — the staging area of a bake-off

```
stage-worktree.sh create    --repo R --base REV --count N --dir D
stage-worktree.sh diff      --worktree W --base SHA --out FILE
stage-worktree.sh leakcheck --repo R --dir D [--line]
stage-worktree.sh cleanup   --repo R --dir D
stage-worktree.sh apply     --repo R --patch P [--require-clean]
stage-worktree.sh ignored   --repo R
stage-worktree.sh link      --repo R --base REV --worktree W
stage-worktree.sh link      --repo R --base REV --check
```

`ignored` lists R's gitignored files with size and sub-second mtime, shallowest first: the one owner of
the real-repo leak fingerprint's IGNORED part. `leakcheck`, `review-stage.sh fingerprint` (its `ignored`
field) and `parity-suite.sh fingerprint` all call it.

**Per-repo opt-ins** (all absent = the strict behaviour, unchanged). Each file must be
**tracked** at R's root and is read at a **commit** (`git ls-tree <sha>` + `cat-file`; a symlink
or tree entry is ignored), never from the working tree — an uncommitted edit cannot widen it.
The commit is the bake-off's **base sha** — FROZEN for the whole run: `create` reads both at
the sha it stages, `link --base <sha>` (what `patch-check.sh` passes for every grading worktree)
reads the links there too, so a commit landing mid-run (HEAD moving, `BASE_MOVED`)
changes no grant. `ignored` (no base) reads HEAD. An opt-in file that exists but cannot be READ
(a missing object, a git failure) is a failure — `create`/`link`/`ignored` exit 1 — never "no
opt-in".

- `.triage-leakignore` — gitignore-style patterns for IGNORED paths a repo writes by design
  while a bake-off runs (e.g. an always-on daemon's `data/`). Only the ignored-files listing is
  filtered (`git ls-files -o -i --exclude-from`), so tracked and untracked-not-ignored paths are
  never excludable, whatever the patterns say. As in `.gitignore`, a file under an excluded
  directory cannot be re-included: write `data/*` + `!data/keep.json`, not `data/`. `create`
  reads it once and keeps the copy (`D/fingerprint.leakignore`), so `leakcheck` compares both
  snapshots under the same patterns even if HEAD moves; `create` and `leakcheck` print
  `leakignore: null | {file, blob, patterns, excluded}` (`excluded` = ignored paths left out
  now), and `leakcheck`'s detail names the count. `ignored` adds one `\tleakignore:<blob sha>`
  line (so `review-stage`/`parity-suite` fingerprints see a change of the patterns themselves)
  and says the count on stderr.
- `.triage-stage-links` — repo-relative gitignored dirs/files (one per line, `#` comments, a
  trailing `/` dropped), typically a toolchain: `.venv`, `node_modules`. `create` (via `link`,
  the one owner of the rule) symlinks each into every staged worktree as `W/P -> R/P`, so a
  check calling `.venv/bin/python` runs. Refused, listed in `linkRefused` and warned on stderr
  (never fatal): an absolute path, a `.`/`..` component (a leading `./` too: write `.venv`), a
  path tracked in R, at the base or in W's index, a path missing in R, a symlink there or whose
  parent resolves outside R, a path R does not gitignore, a toolchain **bound to R** (below), a
  path already present in W or whose parent resolves outside W. A git query that fails is exit 1,
  never a pass. Every link made is recorded in W's **manifest** (`<W's git dir>/triage-stage-links`,
  removed with the worktree): `diff` takes exactly those paths, while they are still symlinks, out
  of the index after `git add -A` — also one a candidate's own `git add -A` already staged (a
  `.venv/` pattern does not ignore the symlink FILE `.venv`) — and out of `ignoredNew`; any other
  symlink, a candidate's own (even one spelled `<repo>/P`), stays in the patch. A manifest that
  cannot be read fails the diff (`ok:false`), never "no links". `cleanup` removes the links, never
  what they point at. `link --repo R --base REV --worktree W` does the same for any linked
  worktree of R (it refuses a main working tree and a worktree of another repo) and prints
  `{step:"link", worktree, base, links, refused}`; `patch-check.sh` calls it for
  every grading worktree, so the grader runs the checks with the same links (see **Stage links**
  under `patch-check.sh` for why it links only right before the check). `link --repo R --base
  REV --check` applies the same rule to R at REV without a worktree (W's own refusals left out)
  and writes nothing: `{step:"link-check", base, links, refused}` — what the
  `triage-exec` pre-flight asks instead of re-implementing the rule.
  **Bound toolchains — links are only for self-contained toolchains.** A linked path that refers
  back to R would make every check run R's code instead of the worktree's, and no environment
  can undo that by precedence (an import path that still reaches R imports a module the patch
  DELETED). Refused with a reason starting `imports the source repo:` naming the file, with **no
  override**, when, inside R/P:
  - a `*.pth`, `*.egg-link`, editable `direct_url.json` (`"editable": true`) or `__editable__*`
    file (setuptools' finder) names R's absolute path (physical or as git spells it, plain or
    %-encoded);
  - a `*.pth`/`*.egg-link` path line — absolute OR RELATIVE, resolved against the file's own
    directory as `site.py` does (`import` and `#` lines skipped) — resolves into R;
  - a symlink's target resolves into R (a workspace package: `node_modules/local ->
    ../packages/local`; absolute or dangling alike);

  where "into R" means R or below it but NOT inside R/P itself (a venv's own `lib64 -> lib`, a
  `.pth` naming the venv's own dirs, `node_modules/.bin/x -> ../x/bin.js` and links out of R,
  such as `bin/python -> /opt/…/python3`, are fine), resolved physically (symlinks followed, a
  missing tail taken lexically). The scan is bounded — at most `STAGE_WT_BOUND_SCAN_MAX`
  (default 100000; a test knob) symlinks and metadata files, each at most 1 MiB — and fails
  closed: over the bound, an unreadable file, a symlink loop or a directory `find` cannot walk is
  refused as `could not be scanned …`, never read as self-contained. A self-contained venv whose
  checks import the project from their cwd (the worktree root) is linked and grades the
  worktree's code.
- `.triage-stage-env` — **retired** (it was a `PYTHONPATH` override for a bound toolchain): never
  read; a committed one only prints a one-line notice on stderr (`create`, `link`; in a grading
  tail through `patch-check.sh`) and lifts nothing. `create` writes no `D/wt-<i>.env` and no
  result carries `env`.
  A link is a hole in the staging on purpose: **writes through it land in R**, and the leak
  check sees them like any other ignored-file write. Running a linked venv's Python usually
  writes bytecode into it (`__pycache__/*.pyc` of packages not compiled yet), which reads as a
  LEAK — add a pattern such as `.venv/**/__pycache__/` to `.triage-leakignore` (and keep
  installs out of a bake-off: a `pip install` through the link is a real leak). Codex
  candidates never see the target (ext-run's read confinement denies R), so only the grader
  and Claude candidates benefit.

`workflows/triage-compare.js` never gives a candidate the real repo as its working directory.
`create` resolves REV to a sha **once**, fingerprints R (HEAD, `status --porcelain=v1 -uall`,
and a content manifest of every tracked + untracked non-ignored path), and makes N detached
worktrees `D/wt-1..N` at that sha (hooks off). D must be absolute, outside R, not containing R,
and absent or empty; it prints `{sha, worktrees, fingerprint, head, repo, links, linkRefused,
leakignore}`. Candidate *i* works
in `D/wt-i` — a wrapper that drops a flag, or an ext-run that applies its patch back, lands in
a throwaway checkout, and a moving HEAD in R no longer moves anyone's base.

`diff` is `git add -A` + `git diff --binary --cached SHA` in a staged worktree (new, deleted and
binary files included; FILE removed first, so a stale patch never survives a failed diff). It
refuses a main working tree, so it can never stage into R's index. `leakcheck` compares R with
the fingerprint: `CLEAN` (exit 0); `LEAK` (exit 7) when, with HEAD unchanged, the status or any
path's content changed, or, with HEAD moved, any path's content changed; `BASE_MOVED` (exit 0,
flagged) when someone committed and nothing else changed — grading stays at the recorded sha.
The fingerprint's IGNORED-path coverage (`stage-worktree.sh ignored`, the one owner: sub-second mtimes,
shallowest first, `STAGE_WT_IGN_LIST_MAX` a test knob; bounded — content hash for the first 2000 up to 256
KiB, size+mtime for the rest, at most 100000 listed) catches a candidate's accidental cache or
build-output write too, but always excludes `.claude/`, `PROJECT_MEMORY*.md` and `.DS_Store`: agent
bookkeeping writes them by design while a bake-off runs, so they are never a leak. `--line`
prints the same object plus `rc` as ONE line `LEAKCHECK {json}` — the single line a relay copies
verbatim (`workflows/triage-compare.js` parses it and cross-checks it, alongside `patch-check.sh
--summary`'s `PATCHCHECK` line, for sha / patch order / status agreement; a missing or garbled
line is treated as invalid). `cleanup` removes each staged worktree and its bookkeeping, prunes,
and deletes D; it refuses a D without a fingerprint. Every step prints one JSON line; except for
`apply`, R's working tree and index are only ever read (`--no-optional-locks`).

`apply` is the one deliberate write into R: an inline bake-off's fallback applies the chosen
candidate's patch P. Only an apply proven clean first is written: `git apply --check` then
`git apply` (index-free, so unrelated unstaged/untracked work does not block it); else `git apply
--3way --check`, which exits 0 even when the merge WOULD conflict, so it counts as clean only
with rc 0 **and** no `conflict` in its output, then `git apply --3way`; else nothing is written
and the exit is **6** with R byte-identical. `--require-clean` checks first that every path P
touches (`git apply --numstat` plus every rename/copy source from the patch headers) is unmodified and
not untracked in R, else exit 6 with nothing written (a failed status or path listing is exit 6 too) — a patch never lands on top of the caller's own uncommitted
work; `triage-exec`'s inline bake-offs always pass it. An empty P is a no-op success. It prints
`{step:"apply", repo, patch, ok, applied, method: plain|3way|empty|none, treeModified, error?}`.
`treeModified` is whether the paths P touches (index entries and files) differ from before the
call: `true` after a real apply, `false` on exit 6 — except that after a FAILED write it is
measured rather than assumed (a failed 3-way can leave conflict markers behind), so a caller
must never run anything on the tree while `treeModified` is `true` or absent. The rule mirrors
`ext-run.sh`'s `apply_back()` on purpose instead of sharing a helper: ext-run stays
self-contained (single owner of every external-CLI run, its own exit-6 contract and
diagnostics), and a runtime dependency from that danger-zone script on this one was judged
worse than a three-command rule kept in two places. Each copy has its own conflict-marker
mutation (#51 ext-run, #55 here).

`test/stage-worktree.sh` (wired into `make test`): sha resolution, worktrees at the exact sha,
refusals (D inside/containing R, populated D, relative D, unknown REV), a diff with
new/modified/deleted/binary files that applies cleanly at the sha through `patch-check.sh`, an
empty diff still checked, diff refusing the main tree and never leaving a stale patch, leakcheck
CLEAN / LEAK (tracked edit, untracked file, content change to an already-dirty file, an ignored
path written) / BASE_MOVED (including committing pre-existing work), the IGNORED fingerprint's
`.claude/`/`PROJECT_MEMORY*.md` exclusion, `.triage-leakignore` (absent = strict, committed only,
a working-tree widening ignored by `ignored` and leakcheck, patterns committed mid-run not re-read,
never a tracked or untracked-not-ignored path, a symlink entry not followed, negation and root
anchoring as in `.gitignore`, an unreadable committed file a failure) and `.triage-stage-links`
(committed only, each refusal — incl. a parent resolving outside R or W and a path tracked only at
the base — links in every worktree, the manifest, kept out of the patch and `ignoredNew` even when
a candidate staged one, a candidate's own symlink kept in the patch, an unreadable manifest or
links file a failure, the grants read at the base sha not a moved HEAD, a write through a link
still a LEAK unless excluded, cleanup not following links, standalone `link`, `link --check`, a
bound toolchain refused with no override (`.pth`, editable `direct_url.json`, `.egg-link`, an
`__editable__` finder; a relative `.pth` entry into R, also through `..` after a missing dir and
to R itself; `node_modules/local -> ../packages/local`, an absolute and a dangling symlink into R;
over the scan bound, a symlink loop and an unwalkable dir refused as unscannable; self references,
`import`/`#` lines, links inside the path or out of R, and a non-editable `direct_url.json` not),
a committed `.triage-stage-env` lifting nothing (one notice, no `env`, no `D/wt-<i>.env`)), `--line`'s single-line form, cleanup leaving no
worktree registered, and R's tree, index bytes and HEAD untouched; `apply` with a clean patch, a
drifted tree recovered by a clean 3-way merge, a conflicting patch (exit 6, tree incl.
untracked/unstaged work and index byte-identical, no markers), `--require-clean` refusing a
dirty path the patch touches (and passing a clean one), `treeModified` on every outcome
including a failed write, an empty patch and a relative path. `qc/mutate.sh` #39 proves the
new-file capture has teeth, #55 the apply conflict pre-check, #306–#320, #343–#346, #350, #351,
#363 and #364–#369 the opt-ins (commit-only reads, refusals, the manifest, unreadable files and
manifests as failures, the grants at the base sha, the bound scan: relative `.pth` entries,
symlinks into R, its bound, an unfinished or failed scan, `__editable__` finders).

## `review-stage.sh` — the staging area of a review bake-off

```
review-stage.sh snapshot    --repo R --base B --head H --include GLOB... [--exclude GLOB...]
                            [--context PATH...] [--extra SRC:DEST...] [--hard-exclude PATTERN...]
                            --out DIR
review-stage.sh fingerprint --repo R --path P... [--hard-exclude PATTERN...] [--out FILE]
review-stage.sh compare     A.json B.json
review-stage.sh deny-refresh --repo R --out DIR
```

A multi-value flag takes every argument up to the next `--flag` (and may repeat). Globs are git
pathspecs with `:(glob)` magic relative to the repo root (`*` stays in one directory, `**/` spans
any depth, so `docs/**/*.md` matches `docs/a.md`; a directory matches everything below it); no
leading `/`, `-` or `:`, no `.`/`..` components.

`snapshot` resolves B and H to shas and writes, into a DIR that is absolute, outside R, not
containing R and absent or empty: `DIR/snap` — the files of **commit H** (`git archive H`, never
the live tree, no `.git`) selected as (include − exclude) + context, symlinks and submodules
dropped, each `--extra SRC:DEST` (an absolute regular file **outside** R, e.g. a CAD cache) copied
to `snap/_extra/DEST`; `DIR/range.diff` — `git diff B H` over (include − exclude), no renames, no
external diff/textconv, `a/`/`b/` prefixes; `DIR/manifest.json` — `{base, head, baseRef, headRef,
include, exclude, context, hardExclude, files:[{path,bytes}], extras:[{src,dest,bytes}],
excluded:[{path, reason: hard-exclude|symlink|submodule, pattern?}], codexDenied}`. It prints one
JSON line `{step, ok, base, head, snap, diff, manifest, files, bytes, diffBytes, extras, excluded,
codexDenied}`; a failure removes what it wrote.

**Hard excludes** — `context/` and `PROJECT_MEMORY*.md` always, plus each `--hard-exclude` — are
applied to everything written into DIR whatever git thinks of the path (tracked, ignored or
untracked) and whatever `--include`/`--context` name. gitignore semantics, erring wide: a pattern
with no inner slash matches **any** path component (`context/` also drops `docs/context/x.md`); one
with a slash is anchored at the repo root and its `*` may cross directories; `**/x` also matches
top-level `x` and `a/**/b` also matches `a/b` (any depth in between), and matching is
case-insensitive by default. A hard-excluded path is never archived and never in range.diff (only
its name, in `manifest.excluded`); an `--extra`
whose DEST, or any component of whose SRC, matches is refused (exit 2). **Deny carries over:**
`review-stage.sh` never re-derives ext-run's deny rule — it only ASKS it, via `ext-run.sh
deny-query [--beneath] PATH...` (exit 0 allowed, 3 refused). When R (or its main worktree) or an
extra SRC is denied — a hard-denied repo name (clip-creator), `CODEX_DENY_REPOS`, or a
`.codex-deny` marker on the way up to `$HOME` — or `deny-query` itself errors (a non-3 failure,
a missing `ext-run.sh`), DIR gets a `.codex-deny` of its own, failing closed: `ext-run.sh` then
refuses the snapshot and the diff for codex exactly as it would the repo. Claude reviewers may
still read them. `deny-refresh` re-asks exactly those queries for a review **extend** that reuses
DIR (`deny-query --beneath` R's top level, and `deny-query` each `manifest.extras[].src`), so a
marker or `CODEX_DENY_REPOS` entry added since the snapshot is honoured; it prints one JSON line
`{step: "deny-refresh", codexDenied}` and fails closed (R no work tree, a missing or garbled
manifest, a missing or erroring `ext-run.sh` => `codexDenied: true`); when denied it also writes
`DIR/.codex-deny` (never removes one). Exit 0 whenever it answered, 2 on a usage error.

`fingerprint` is the review's SOURCE_CHANGED guard, scoped to its paths: `{step, head, paths,
status (git status --porcelain=v1 -uall --no-renames -- paths), tree (a hash over the content of
every changed/untracked path there, so a second edit to a dirty file counts), committed (a hash
over HEAD's blobs at the paths), ignored (the hash of `stage-worktree.sh ignored`, so the repo's committed
`.triage-leakignore` applies; compared only when both fingerprints carry it; a difference is
`IGNORED_CHANGED`)}`, hard-excluded paths left out of all three, read-only
(`--no-optional-locks`). `compare` exits 0 when status, tree and committed are equal — a change
outside the paths, or HEAD moving by a commit outside them, is no change (`headMoved` says so) —
and **7** otherwise, printing `{step, same, changed, headMoved, detail}`.

Exit codes: 0 ok / same; 1 the step failed; 2 usage, nothing written; 7 compare: changed.
`test/review-stage.sh` (in `make test`): the archive of H, never live edits or untracked files;
include/exclude/context; hard excludes winning over include, context and tracking at any depth,
in the snapshot and the diff, with the manifest listing them; symlinks dropped; extras (and their
refusals); range.diff byte-equal to `git diff B H` of the included paths; out-dir refusals; the
deny carry-over; R untouched; fingerprint scoping and compare codes; `HARD_DENY_REPOS` equal to
ext-run.sh's; deny-refresh (allowed, a marker or deny-list entry added after staging, an extra's
source marked, a missing ext-run.sh, a missing or garbled manifest, a non-repo). `qc/mutate.sh` #67
proves the hard exclude holds for tracked paths, #168/#169 the deny-refresh repo query and its
fail-closed manifest.

### The review bake-off (`triage-compare` kind `review`)

`Workflow({name:'triage-compare', args:{kind:'review', repo, repoName, base, head?, include,
exclude?, context?, extras?:[{src,dest}], hardExclude?, groundTruth, accepted?, conventions?,
outDir, reviewers:[{vendor, level, model?, effort?, label?}], adjudicators?, batchSize?:10,
reviewerTimeout?:'30m', adjudicatorTimeout?:'15m', extendResult?, supersedes?}}`:

1. one quick task runs `review-stage.sh snapshot` and `fingerprint` (to
   `<outDir>/fingerprint-before.json`); a failed snapshot throws before any reviewer;
2. every reviewer runs **in parallel** on the snapshot + range.diff only — Claude: its level's
   agent (model/effort passed through) with a findings schema, told to read nothing else, to
   prefix every command with `cd <snap> && `, never to run git, and that it may view images;
   codex: `triage-cross-reviewer` with `VENDOR=codex MODE=read MODEL= EFFORT= INPUT_DIR=<snap>`
   and `--input range.diff` (codex reviewers must pin model **and** effort: read mode's default
   model is the read-mode one, not the level's). Every codex spawn (reviewer or adjudicator) also
   carries `TIMEOUT=` (reviewers `30m`, adjudicators `15m`, overridable; N|Ns|Nm|Nh up to 3h —
   ext-run's read default of 5m killed a 144 MB snapshot review) and `PROMPT_BYTES=` = the UTF-8
   byte length of the prompt-file body (the text after the `…goes into the prompt file ---`
   marker, plus one final newline): `triage-cross-reviewer` writes the body into a private
   `mktemp -d` dir, normalizes the relay's two-space indent, checks `wc -c`, rewrites once and
   otherwise returns `REFUSED: prompt not verbatim` — an LLM wrapper is never trusted to carry a
   brief verbatim. Findings: `{file, line, severity:
   blocker|major|minor, category, claim, evidence (a ground-truth path/page), suggestedFix}`.
   Every prompt carries groundTruth, conventions and accepted deviations verbatim ("do not flag
   these unless you cite NEW ground-truth evidence"; a summary or replacement text is never
   ground truth), and the same note for both vendors that image links in the markdown are
   URL-encoded (`%5B` = `[` …) and must be decoded before opening. The live repo path and repo name appear in no reviewer, merge or adjudicator
   prompt. A reviewer that fails or returns no valid findings JSON is **unavailable** — never
   scored as zero; malformed single findings are dropped and flagged;
3. one deep merge agent clusters duplicates over opaque finding ids (it sees no reviewer label or
   id); membership is enforced by the workflow, which keeps the provenance (anonymized `R1..Rn`,
   label-blind order);
4. items (ids `M1..` in file/line order) go in batches to each adjudicator (default: claude deep
   opus·high + codex deep gpt-6.3-astra·high, i.e. `levels.deep` — `make lint` checks the pair
   against tiers.json), **blind** to labels, reviewer ids and provenance, reading only the
   snapshot; verdict per item `real | not-real | accepted-deviation | unsure` with evidence; a
   failed batch is retried once. Every adjudicator real → **real**; every one not-real or
   accepted-deviation → **rejected**; unsure, a missing verdict or any disagreement →
   **disputed** (for Alex);
5. per reviewer, over non-disputed items only: precision = its real / its adjudicated, recall =
   its real / all real (null when the denominator is 0), plus findings, real, rejected,
   disputed, tokens and seconds (codex from its ext-run line; parallel Claude spawns have none);
6. a final quick task re-fingerprints and runs `compare`: `sourceChanged` true is flagged
   SOURCE_CHANGED but is informational — every reviewer read the pinned snapshot.

Returns `{kind:'review', repoName, base, head, outDir, reviewers, items:[{id, file, line, severity,
category, claim, evidence, suggestedFix, verdict, adjudication, foundBy}], disputed, sourceChanged,
mergeFallback, flags, markdown}` — the markdown lists real items by file, then the disputed ones
with both adjudicators' evidence, the rejected, and the score table. ⚠ Fable before any top-level
Claude reviewer or adjudicator; a snapshot carrying `.codex-deny` makes every codex reviewer and
adjudicator unavailable without a spawn. Nothing is applied, nothing written outside outDir.
Known limit: an adjudicator of the same model as a reviewer judges its own kind of finding blind,
not independently. `test/compare-scenarios.mjs` RV* covers it; `qc/mutate.sh` #68 (provenance
reaching an adjudicator) and #69 (a disputed item scored as real) prove the blind + scoring rules.

**Extending a review** (`extendResult: <the prior result object>`, passed **inline**;
`supersedes?: [labels]`): re-pass the prior run's args (same groundTruth/conventions/accepted,
`outDir` = the prior outDir, `base`/`head` resolving to the prior shas — pass the shas) with
**only the new reviewers**, plus the result object the prior run returned (e.g. `JSON.parse` of its
saved result file). The path form `extend: '/file.json'` is refused with that guidance: the DSL
cannot read files, and a prior result (tens of KB) relayed through a quick
task is never verbatim — a large payload never passes through an LLM. The workflow validates the
object in code before any spawn — `kind:'review'`, base/head shas, `repoName` and `outDir` equal to
the args, well-formed items (`M<n>` ids, file, line, severity, text fields, verdict,
adjudication, foundBy naming only listed reviewers) and reviewers (unique file-safe labels, known
status), a sha `base`/`head` equal to the prior's — and the caller errors: a new label colliding
with a prior one, `supersedes` naming no prior reviewer, adjudicators other than the prior panel.
Then, instead of a snapshot, ONE quick task runs one tiny `jq -n` command (`git rev-parse` of
base/head, `snap/` + `range.diff` present, `<outDir>/manifest.json` base/head, file/extra counts,
diff/snapshot size, codexDenied, fingerprint-before present, and `codexDeniedNow` from
`review-stage.sh deny-refresh` — the codex deny re-asked now, not carried over) and relays its few
scalars. The extension's codex deny is the manifest's OR the re-asked one OR a relay that drops or
garbles `codexDeniedNow` (fail closed); a deny the re-check adds makes every codex reviewer and
adjudicator `unavailable` with no spawn and is flagged ("re-checked at extend"; `#166`/`#167`); a
base/head that does not resolve to the prior shas, or a snapshot that is gone or whose manifest is
not the prior's, is retried once and then refused before any reviewer. The merge agent sees the
prior items (ids + text, never verdicts or provenance) and the new findings: each new finding
**attaches** to a prior item (its reviewer joins `foundBy`; text, verdict and adjudication stay —
never re-adjudicated) or joins a **new item** numbered after the prior ids (`M31…`). Only new
items are adjudicated (same blind panel). Every reviewer not superseded — prior ones included — is
rescored over the combined items (a new real item lowers everyone's recall who missed it);
superseded runs stay in `reviewers` with `status: 'superseded'`, `priorStatus`, no scores, and
their findings stay in the items. The re-fingerprint goes to `fingerprint-extend.json`. Returns the
normal shape plus `extendedFrom: {base, head, outDir, reviewers, items}`, `newItems`, `superseded`; prior flags are carried as `prior
run: …`; the markdown is regenerated for the combined set with an "Extended with" line. EX* covers
it (EX10 runs the check's real `jq`/`git` command against a temp repo + outDir); #72 (attached items
re-adjudicated), #73 (a superseded reviewer scored) and #74 (a codex spawn without TIMEOUT) prove
it. Re-ingesting: an extended result, or a plain re-ingest of the same run with `--resolved`,
appends a new ledger line for that run at `revision` = the previous highest + 1 (never rewrites
the old line); `parity-report.sh report`/`history` read only the **latest** revision per run.
`superseded` is a reviewer's own `status` value (never folded into `unavailable`), so a report
can tell "this reviewer didn't answer" apart from "this reviewer's earlier run was superseded by
an extension." `ingest-review` derives the run id from the outDir basename when `--run` is
omitted — pass `--run` explicitly when ingesting an extension of an already-ingested review, so
the revision lands on the same run.

## `parity-suite.sh` — the task suite of a parity run

```
parity-suite.sh list         --suite DIR
parity-suite.sh materialize  --task DIR --out DIR [--env-map FILE]
parity-suite.sh verify-task  --task DIR --out DIR [--env-map FILE]
parity-suite.sh fingerprint  --task DIR
parity-suite.sh score-review --key FILE --findings FILE
```

`workflows/triage-parity.js` ranks candidates (vendor × model × effort) on a task suite. The suite
is private data kept **outside this repo** (planned at `~/.agents/parity/tasks`); this repo only
ships the machinery and three tiny synthetic fixtures (`test/fixtures/parity/suite`).

**Task format.** `<suite>/<band>/<id>/task.json` (`<band>` is `N` or `bN`, and must equal `band`;
`<id>` must equal `id`). Every path in it is relative to the task dir and may not leave it.

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | file-name-safe, unique in the suite |
| `band` | yes | 1–4 (B1 mechanical … B4 danger zone / judgment) |
| `kind` | yes | `build` (implement) or `review` (find seeded defects) |
| `source` | yes | `{type:"git", repo:"/abs/path", base:"<sha>"}` or `{type:"generator", script:"gen.sh"}` |
| `setup` | no | a patch applied at base and committed as the task's starting point |
| `brief`, `acceptance` | yes | what the candidates are told |
| `files` | yes | non-empty; the files the candidates may touch (build) or review |
| `checks` | build | shell commands run from the materialized repo root; the grade. Tools only as `"$PARITY_<NAME>"` (see **Parity env map** under `patch-check.sh`) |
| `overlay` | no | a dir (e.g. `hidden/`) copied only into GRADING worktrees — hidden tests |
| `solution` | build, for `verify-task` | the reference fix; never shown to candidates |
| `grading` | yes | `check` (the checks), `rubric` (checks + two blind judges vs the key), `seeded` (review tasks only) |
| `key` | rubric/seeded | `key.md`/`key.json` (rubric), `key.json` = `[{file,line,id,desc}]` (seeded) |
| `vendors` | yes | subset of `claude`, `codex` allowed on this task (`agy`, retired 2026-09-24, is still tolerated in older task files) |
| `timeoutMin` | no | per-check wall clock for `verify-task` (default 10) |
| `selfCheckEnv` | no | `true` = candidates get `.parity-env` so they can run the `$PARITY_` checks themselves (reveals tool paths, never repo content); default: they cannot |

**No real paths to candidates.** `brief`, `acceptance` and every `checks` entry are what
candidates see, so `list` (and every command that loads a task) rejects one naming a path under
`$HOME` — lint-style: `/Users/`, `~/`, `$HOME`/`${HOME}`, or the actual home dir — exit 2 naming
the field. `source.repo` is exempt: it is never shown to a candidate.

`list` prints every task (task.json + `taskDir`) sorted by band then id; any invalid task, or a
duplicate id, is exit 2 naming it. `materialize` builds `<out>/repo`: a git source is
`git clone --local --no-checkout`, detached at `base`, with the origin remote removed (nothing
can be pushed back); a generator is run as `<taskDir>/gen.sh <out>/repo` and must leave a clean
repo with at least one commit. `setup.patch` then becomes ONE commit. Identity, dates and git
config are fixed for every commit it makes (and for a generator's), so the same task always
gives the same sha. It never writes into the source repo, refuses an `--out` inside the source
or the task dir, rebuilds an `--out` it made before and refuses any other non-empty one.

**Deny propagation.** A clone's git-common-dir is the clone itself, so `ext-run.sh` — the owner
of every deny decision — would no longer see the source's `.codex-deny` markers or its
`CODEX_DENY_REPOS` names. `materialize` therefore refuses (exit 3) any source or task path with
a `clip-creator` component (`HARD_DENY_REPOS`, kept equal to ext-run's by a test), and writes
`<out>/.codex-deny` when the source is denied to codex (the same walk as ext-run: up to and
including `$HOME`; the source paths are kept as an array, so a path with spaces keeps its
status). ext-run finds that marker walking up from the clone and from any worktree of it
(triage-compare's staged worktrees). It prints `{repo, sha, denied:{codex}}`, `denied` being
what ext-run will see. (`.agy-deny` markers are not propagated: agy never reaches a parity
clone — the parity workflows run claude and codex only — and the propagated `.codex-deny` refuses
agy as well.)

**Env and `.parity-env`.** `materialize` resolves the task's checks against the env map first
(`patch-check.sh --print-env`; an unmapped variable is exit 2 naming it, nothing made). Only a
task with `"selfCheckEnv": true` gets `<out>/repo/.parity-env` — the `export PARITY_X='…'` lines
for the variables its checks use — and `/.parity-env` in the repo's `.git/info/exclude`. The
exclude lives in the common git dir, so it holds in every worktree of the repo: triage-compare
(`selfCheckEnv: true`) copies the file into each staged worktree, candidates are told
`To run the checks yourself, first run: . .parity-env`, and the file never enters a diff.
Without the opt-in, candidates are told the checks run only at grading.

**Source-repo leak guard.** `fingerprint` prints, for a git source,
`{id, source:"git", guarded:true, name, head, tree, ignored, refs}`: `name` is the repo
directory's name (never its path), `head` its HEAD sha, `tree` one hash over `git status
--porcelain=v1 -uall` and the content of every modified or untracked non-ignored file (so a
second edit to an already-dirty file changes it too); `ignored` is one hash over the IGNORED
files — the hash of `stage-worktree.sh ignored` (the one leak-fingerprint rule, the source's
committed `.triage-leakignore` included) — catching a candidate or a grader regenerating a gitignored cache
(e.g. grant-forge's) in the real source repo; `refs` is one hash over `refs/heads`, `refs/tags`
and `refs/stash` (a branch/tag/stash change that touches no tree and no HEAD). Everything runs
with `--no-optional-locks`, so not even the index is refreshed. A generator source has no source
repo to guard and prints `{id, source:"generator", guarded:false}`. `triage-parity.js` requires
and compares both `tree`/`ignored`/`refs` fingerprints for every git-sourced task and exposes
`tasks[].guarded` (`false` for a generator task — unguarded, never a leak signal); it takes the
fingerprint before a task's candidates run (in the materialize spawn, before materializing — no
valid fingerprint, no run) and after grading, for EVERY task kind (build, rubric, review): any
difference voids every result of the task (`invalid`, reason and flag `SOURCE_CHANGED <name>:
HEAD moved|tree changed|ignored files changed|refs/config/hooks changed`); no after-fingerprint
(one retry) is `SOURCE_UNVERIFIED`, also invalid. The run continues — a concurrent human commit
is possible, so the flag tells the orchestrator to investigate rather than aborting.

`verify-task` materializes, then for a build task runs `patch-check.sh` twice — an empty patch
(the base) and `solution.patch`, both with the overlay and the env map's variables exported — and prints
`{id, kind, sha, baseFails, solutionPasses, ok}`: `ok` needs the base to FAIL (the task is not
pre-solved) and the solution to PASS. For a review task it checks the key is a non-empty seed
list whose files exist at the sha. Exit 0 = ok, 1 = not.

`score-review` is deterministic: a finding `{file, line, desc}` matches a seed `{file, line,
id, desc}` when the file is the same (`./x` and an absolute path ending in `/x` count) and the
lines are at most 3 apart; pairs are assigned closest-first, each seed and each finding at most
once. It prints `{recall, precision, matched:[seed ids], seeds, findings}` (no findings =>
precision 0). triage-parity passes a review at recall ≥ 0.6 and precision ≥ 0.5.

Exit codes: 0 ok; 1 the step failed; 2 usage error or invalid task; 3 refused (deny-listed).
`test/parity-suite.sh` (in `make test`) covers every subcommand on the synthetic fixtures,
including the real `ext-run.sh` refusing a clone of a marked source (stub CLIs that must not
run), the `$HOME`-path lint, the env map through verify-task (exported, unmapped => exit 2),
`.parity-env` only on opt-in and never in a staged worktree's diff, and `fingerprint` (HEAD move,
tracked/re-edited/untracked changes, generator, clip-creator, missing repo). `qc/mutate.sh` #44
proves deny propagation has teeth; #64 (review tasks not re-fingerprinted) and #65 (judges handed
a repo path) cover the workflow side in `test/parity-scenarios.mjs`.

## `parity-report.sh` — the parity ledger and the tier-change decision rule

```
parity-report.sh ingest-compare --result FILE --repo-name NAME --level L --source inline|suite
                                --run ID [--task ID] [--applied LABEL] [--ts ISO]
parity-report.sh ingest-parity  --result FILE [--run ID] [--ts ISO]
parity-report.sh ingest-review  --result FILE --repo-name NAME [--resolved FILE] [--run ID] [--ts ISO]
parity-report.sh migrate        [--from ~/.agents/evidence/vendor-parity.jsonl]
parity-report.sh backfill-modelid [--dry-run]
parity-report.sh report         [--json] [--model ID|FAMILY] [--since DATE]
parity-report.sh history        [--json] [--model ID|FAMILY] [--since DATE]
parity-report.sh rates          [--json]
parity-report.sh void           --run ID --reason TEXT [--ts ISO]
      every subcommand also takes [--ledger F] [--tiers F]
```

Single owner of the ledger schema and of the rule that turns outcomes into a **proposed**
`config/tiers.json` change. `triage-parity.js` and inline bake-offs only produce results; the
orchestrator saves a result as JSON, ingests it here, then runs `report`. It never writes
tiers.json (a `--ledger` that is the tiers file is refused) — Alex approves every change.
`ingest-compare` **requires** `--run` (a globally unique run id — its own idempotence key,
since a compare result carries no run id of its own); `ingest-parity` and `ingest-review` still
default it to the result's outDir basename. Every run id (and `--task`) is an id token: letters,
digits, `. _ : + -`, 1–80 characters; a refusal says why (the offending characters, e.g. `'~'`,
or the length) so the caller that built the id can be fixed from the message.

**Voiding a bad measurement.** `void --run ID --reason TEXT [--ts ISO]` marks a whole run as a
bad measurement (a broken grader relay, a missing toolchain) without rewriting anything: it appends one
`{"v":1,"ts","source":"void","run","reason"}` line under the ledger lock. `report`, `rates`,
`history` and the decision rule then drop every row of that run, review revisions included, so
voided rows never count toward minN; void markers and the dropped rows are not counted as
malformed. The run must already be in the ledger (unknown id or missing `--reason`/ledger: exit 2);
voiding it again is a no-op with a notice. `report --json` and `history --json` list them under
`voided: [{run, reason, ts, lines}]`. It is not undone: ingest a corrected run under a new `--run`.

**After a manual `triage-compare` (orchestrator recipe).** The compare never applies anything:
pick a candidate (or ask the user), `git apply` its patch, re-run the checks, then ingest — the
ledger's one writer, scores only:
`~/.claude/scripts/parity-report.sh ingest-compare --result <file> --repo-name <name> --level <level> --source inline --run <unique id> [--applied <label>]`.
Inline bake-offs inside `triage-exec` apply on their own; the orchestrator only writes each
`report.ingest[i].result` to `.file` and runs `.cmd`.

**Concurrency and idempotence.** Every ledger write (`ingest-*`, `migrate`, `backfill-modelid`)
holds ONE lock, `<real ledger>.lock` (a `mkdir` lock recording the holder's pid; a lock whose pid
is dead, or that has no pid ~5 s after it appeared, is taken over), across its read-check-append
or its snapshot-validate-replace — so two writers never interleave. The takeover is atomic: it
runs under a second mutex, `<lock>.takeover`, and removes the lock only if it is still the same
lock dir (inode) with the same stale pid — two waiters that saw one stale lock never both take it,
and a takeover never removes the fresh lock another waiter has just made. A mutex older than ~5 s
is orphaned and cleared; a holder releases only a lock whose pid is its own. `PARITY_LOCK_TRIES` (default 300 tries × 0.1s) bounds the wait; still
locked after that is exit 1 with nothing written. A symlinked ledger is written through to its
target (`real_path()` follows the symlink chain; the link itself is never replaced) — `backfill-
modelid`'s rename lands on the target, not the link. Each new line carries `runHash` — a hash of
its canonical result plus the ingest options that shape it (never `--ts`, so re-ingesting the
same run at a different observed time still matches). Re-ingesting a run whose lines all carry
the SAME `runHash` appends only the observations (run, task, candidate) not already present —
idempotent, and the way an interrupted multi-line ingest (e.g. `ingest-parity`, one line per
graded task) safely resumes. A run id already in the ledger under a DIFFERENT `runHash` is
refused (exit 2, "run id … is already in the ledger with DIFFERENT content") — pass a globally
unique `--run`. Lines written before Wave 16B have no `runHash`; they keep the old
skip-by-run-id behaviour (any line with that run id already present skips the whole ingest).

**Config.** `tuning` in the tiers file, read through `triage-tiers.sh --bakeoff-json` (the one
validator; also what the orchestrator passes to triage-exec as `args.bakeoff.config`):
`sampleRate` (the explore rate), `maintain {rate, maxWidth}` (the plateau rate, > 0 and ≤
sampleRate, and the Wilson-CI width that earns it), `challengerMix` (vendor shares, sum 1), `challengers` (`level → vendor → [{model,
effort}]`), `rule {minN, cheaperTolerance, pricierMargin, confidence: "wilson95"}`, `ledger`
(default path, `~` expanded) and `pauseAtWeeklyPct`. An invalid or missing block is exit 2 for
every subcommand and a `make lint` failure.

**Ledger** (JSON lines, schema v 1) — scores and metadata only, never patch contents, briefs,
checks, tails, diffstats or paths from the target repo (`repoName` is a bare name; `task`, `run`
and labels are id tokens; anything else is refused with exit 2 and nothing written):

```
{"v":1, "ts":"<ISO>", "tsSource":"option|result|inferred-at-ingest", "source":"inline|suite", "run":<id|null>, "repoName":"<name>",
 "level":"quick|builder|deep|top", "band":<1-4, suite lines only>, "task":<id|null>,
 "candidates":[{"label","vendor","model","effort","status","totalTokens","seconds","modelId","modelIdSource"}],
 "applied":<label|null>, "migrated":"vendor-parity.jsonl" (migrated lines only), "runHash":<hex>}
```

`ts` is always stored as UTC (`YYYY-MM-DDTHH:MM:SSZ`): an offset in `--ts` or the result's own
`ts` is honored and converted, no zone means UTC, a bare date means midnight UTC, fractions are
dropped. The run's time is `--ts`, else the result's own top-level `ts` (the run-time date the
result carries), else now; `tsSource` records which (`option`, `result`, or `inferred-at-ingest`
when the ingest time stood in for the run time); a `--ts` that disagrees with the result's own
`ts` is refused. `PARITY_TODAY=YYYY-MM-DD` overrides "today" for
alias resolution and `tuning.rejected` expiry (tests only; unset in normal use uses the real UTC
date).

**Model versions** (Wave 15). `model` keeps what was configured; `modelId` is the concrete
version it ran on and `modelIdSource` says how that is known: `pinned` (a concrete id was
configured for the run — the result carried it), `inferred-at-ingest` (the result carried no
model, so the tiers default as it is at INGEST time was filled in — wrong if tiers changed since
the run; the row still counts, flagged; `ingest-*` lists such candidates in `inferredModels`),
`observed` (the runner reported it: a
triage-compare candidate with `modelFrom: "runner"`, from ext-run's `vendor/model` line) or
`inferred-by-date` (a bare alias resolved through the tiers file's `aliasHistory`
`{vendor: {alias: [{id, from: "YYYY-MM-DD"}]}}`: the last entry with `from` ≤ the line's UTC
date); both null for no model or an alias before its first entry. A `[1m]`-style suffix is a
context window, not a version, and is stripped. Schema stays v 1: lines written before Wave 15
have no `modelId` and are resolved the same way at read time; `backfill-modelid` writes it into
them (in place: same dir and mode, one rename, refused if the ledger changed meanwhile;
idempotent — a row that has the key, even null, and malformed lines stay byte-identical;
`--dry-run` only reports). `triage-tiers.sh --bakeoff-json` validates `aliasHistory`.

`status` is `pass`/`fail` (graded) or the candidate's own non-graded status (`unavailable`,
`invalid`, `denied`, `unresolved`, `ungraded`, `skipped`, else `unknown`) — never turned into a
fail. A null model/effort is filled at ingest from `levels.<the candidate's level>.<vendor>`,
which is exactly what ran (agents and ext-run default to that entry). `ingest-compare` writes one
line per compare (`--level` = the planned level). `ingest-parity` writes one line per **graded**
(task, candidate run), `level` = the band's level (B1 quick … B4 top), `run` = the outDir
basename; a run already in the ledger is skipped. `migrate` converts the legacy evidence file
best-effort: a compare line → one line; a parity aggregate → one pass/fail line per counted
outcome per band (it had no task ids or per-task tokens; models resolved from the label via the
tiers file); idempotent by run id.

`ingest-review` takes a `triage-compare` kind `review` result and writes **one** line with
`source: "inline-review"` and no `candidates` (so it can never enter the build rule):

```
{"v":1, "ts", "source":"inline-review", "run":<id|null>, "repoName",
 "reviewers":[{"label","vendor","level","model","effort","status":"ok|unavailable|superseded",
   "precision","recall","n","real","rejected","disputed","findings","totalTokens","seconds",
   "modelId","modelIdSource"}],
 "items":<merged items>, "real":<real items>, "disputed":<still disputed>, "resolved":<by Alex>,
 "revision":<1, 2, ...>, "runHash":<hex>}
```

Scores are **recomputed here** from the items' verdicts and `foundBy` after applying `--resolved`
(Alex's verdicts for disputed ids, `{"M3":"real","M7":"not-real"}`; an id that is not a disputed
item, or any other value, is exit 2): precision = real / (real + rejected) with `n` = that
denominator, recall = real / all real, null for a zero denominator; an unavailable reviewer keeps
null scores and n 0. No file path, claim, evidence, flag or markdown reaches the ledger. Run id =
`--run`, else the result's outDir basename. Ingesting a run already in the ledger with the SAME
`runHash` is skipped; with different content (an extended result, or a plain re-ingest after
`--resolved`) it instead appends a new line for that run at `revision` = the previous highest + 1
(the first line is revision 1) rather than refusing — `report`/`history` read only the LATEST
revision per run, so resolve disputes and re-ingest freely; the earlier revision(s) stay in the
ledger but are superseded. A reviewer's own `status` can independently be `superseded` (an
extend's older reviewer, carried through from the workflow result) — never folded into
`unavailable`. Reviewers carry `modelId`/`modelIdSource` too.

**Rule** (`report`). Groups graded outcomes per level × vendor × (**modelId**, effort) — two
versions under one alias never pool — with `n` (the EFFECTIVE outcome count, see **Outcomes**
below), `passes`, `rate`, Wilson 95% lower and upper bounds, `excluded` (non-graded) count,
`observations` (the raw graded count before collapsing) and `ties` (excluded observations),
mean tokens and seconds, first/last ts, the configured `models` pooled and a `role` (incumbent |
challenger | null). Per level × vendor the incumbent is `levels.<level>.<vendor>` as a concrete
id (a tiers alias resolves as of today). A challenger is every OTHER (modelId, effort) there
whose model is a **current** id — one the tiers file configures today for that vendor, in any
`levels` entry or `tuning.challengers` entry, resolved as of today; a superseded version (e.g.
`claude-opus-5` once `opus` means `claude-opus-5-5`) or a model the tiers file no longer names is
never a challenger — it shows in `history` only, keeping its counts. `tuning.rejected`
(`[{level, vendor, model, effort, until?}]`, `until` inclusive UTC, absent = no end date): a
qualifying rejected challenger gets verdict **`rejected`** instead of `propose` — Alex turned
that proposal down, so it is never proposed again (and never holds its level at the explore
rate as a gap) until `until` expires. Cheapness by **family**, a whole token of the id, so every
version ranks: claude haiku < sonnet < opus < fable; codex luna < sol < astra; agy flash < pro
(historical ledger rows still validate; since Wave 31 agy has `levels.quick|builder|deep` entries
for `ext-run.sh build`, and since Wave 31b triage-exec plans agy, but agy stays outside the
bake-off pool, so it has no ledger rows and is never proposed, and `rates` ignores those entries:
see `PLANNERS` under **Rates**);
then effort low < medium < high < xhigh < max. Two versions of one
family at one effort are unranked: a version upgrade is a tiers edit, not a rule outcome.

**Outcomes** (reps are not independent trials). Within a group, the graded observations of one
(run, task) — the reps of one candidate on one task, or the same inline run ingested twice —
collapse to ONE outcome by majority; a tie (e.g. 1 pass + 1 fail) is EXCLUDED from `n`, `passes`
and Wilson (counted in `ties`, never a pass or a fail). A line with no run id, or a migrated
legacy line, is its own outcome. `n` is that effective count; `observations` is the raw graded
count before collapsing.

| Case | Verdict |
|---|---|
| either side has n < minN | `insufficient-data`, naming the graded runs still needed on each side |
| cheaper challenger, rejected | `rejected` |
| cheaper challenger, not rejected | `propose` iff its Wilson LB ≥ incumbent rate − cheaperTolerance, else `keep` |
| pricier challenger, rejected | `rejected` |
| pricier challenger, not rejected | `propose` iff its rate − incumbent rate ≥ pricierMargin, else `keep` |
| no family token / same cost | `unranked`, never proposed |

One proposal per level × vendor: a qualifying pricier challenger first (quality; highest rate,
then cheapest), else the cheapest qualifying cheaper one. Markdown by default (a table per
level, the decisions with their reasons, the proposals, then a separate **Reviews
(inline-review)** section: per vendor × model × effort, reviews, mean precision and mean recall
(each with its n) and unavailable count — never mixed into the build pass rates, and "Review
metrics do not drive tier proposals yet"); `--json` gives `{ledger, tiers, lines, malformed, filters,
rule, groups, decisions, proposals, sampling, history, reviews: {lines, groups, note}, note}`.
Malformed ledger lines are counted, not fatal. `--model` keeps rows whose modelId is the id or has
it as a whole token (`--model opus` = every Opus version); `--since` keeps lines with ts ≥ the
date; both narrow what the rule sees, so `rates` refuses them.

**History** (`history`; also `report --json` `.history`). Per level × vendor, every modelId ×
effort ever graded there, oldest first — old versions stay visible after an upgrade: n, passes,
rate, Wilson LB/UB, first/last ts, role; plus `current` (the incumbent's id and effort, and
whether it has data yet). `--json`: `{ledger, tiers, lines, filters, history: [{level, vendor,
current: {modelId, effort, seen}, entries: [...]}]}`.

**Rates** (`rates`; also `report --json` `.sampling` and a markdown table). The inline bake-off
sampling rate per **level**, from the same groups and proposals:

| State | When | Rate |
|---|---|---|
| `none` | no challenger configured at the level (`tuning.challengers`; quick today) | 0 |
| `unsampleable` | challengers are configured but no inline bake-off can ever run there (top today: claude never runs a top bake-off — Fable spawns only via `runFable()` — nor challenges at top, and the only codex challenger is the codex incumbent itself); `reason` says so | 0 |
| `maintain` | for every vendor with a `levels` entry or configured challengers there: the incumbent and every configured challenger that inline bake-offs can reach have n ≥ minN, each Wilson 95% interval is ≤ `maintain.maxWidth` wide, and no proposal is pending for that level × vendor | `maintain.rate` |
| `explore` | otherwise; `reason` names every gap (`codex gpt-6-sol@medium n=3 < 8`, a CI width, a pending proposal) | `sampleRate` |

Reachability mirrors triage-exec's `bakeoffPick()`: a config gets inline data only as a planner
(an incumbent with at least one other drawable challenger) or as a challenger (drawable against
some planner; never claude at top, never equal to the planned config). A config no inline
bake-off can reach is never a gap — it would hold its level at `explore` forever — and the reason
names it as "not reachable by inline bake-offs (suite runs only)".

Only the vendors an inline bake-off can plan count — as planners, as gaps, as "not reachable"
configs: `PLANNERS` in parity-report.sh (`claude`, `codex`), which `make lint`
(`planner-vendors`) keeps equal to triage-exec.js `BAKEOFF_VENDORS`, the bake-off pool. agy is a
triage-exec plan vendor since Wave 31b but stays outside the pool (an agy subtask is never sampled;
a tuning naming agy is refused), so its `levels.quick|builder|deep` entries feed no bake-off:
without this rule builder and deep would carry an agy n=0 gap no inline bake-off can ever close
(stuck at `explore`), and a `levels.top.agy` entry would turn top from `unsampleable` into a
planner level (RA10/RA10b). Moving agy into the bake-off pool means adding it to both lists.

A `rejected` challenger (`tuning.rejected`) is no proposal, so it is no gap either — it does not
by itself force `explore`.

`--json`: `{asOf (the tiers file's), params, levels: {<level>: {state, rate, reason}}, rates:
{<level>: rate}}`; the orchestrator passes `.rates` verbatim as triage-exec `args.bakeoff.rates`.
Counts are keyed by the tiers file's current (vendor, modelId, effort), so a model or effort
change there — or an alias that moves (a new `aliasHistory` entry) — restarts at n = 0 → explore;
there is no other reset, and the old version keeps its counts in `history`. Only build lines count.

**Pinning and upgrading a model.** Claude entries in `config/tiers.json` (levels, agents,
tuning.challengers, and so `DEFAULT_ADJUDICATORS`) are concrete ids — `make lint` refuses a bare
alias there — so a new release never arrives silently. To adopt one: edit the id in
`config/tiers.json` (and the `DEFAULT_ADJUDICATORS` line if it is `levels.deep`) → `make tiers`
(agent frontmatter) → `make verify` → `make sync`. The new id starts at n = 0 (explore); the old
one stays in `history`, so it can be compared or reinstated by editing the id back. When a Claude
Code alias moves, append `{id, from}` to its `aliasHistory` list (never edit a past entry) so
old alias-only lines keep resolving to the version they ran on.

Exit codes: 0 ok; 1 ledger write failed (or it changed during a backfill); 2 usage / invalid
input / invalid tiers file (nothing written). `test/parity-report.sh` (in `make test`) covers both ingest shapes, the refusals,
no-repo-content, migrate + idempotence, Wilson bounds, every rule branch, exclusions and that
tiers.json is never written, and (RV*) ingest-review: the line schema, recomputed scores with
and without resolutions, unavailable never zero, no review content, idempotence, and a report
whose build groups/decisions/proposals are byte-identical with or without review lines; `qc/mutate.sh`
#43 (cheapness order), #52 (minN), #53 (Wilson LB vs point rate) and #54 (non-graded status as
fail) prove the rule has teeth; RA*/RT* cover `rates` (each explore cause, maintain, a model or
effort change restarting at n = 0, review lines ignored, none) and the `maintain` schema, with
#82 (n ≥ minN), #83 (CI width) and #84 (a pending proposal forces explore). MV* cover model
versions: modelId/modelIdSource per ingest case, the alias-date boundary, backfill (dry run,
by-date resolution, untouched rows, idempotence), two Opus versions kept apart, a pinned edit and
a moved alias both restarting at n = 0, history and its filters, and family cheapness with
versioned ids — #87 (group by modelId), #88 (from ≤ date), #89 (family order) and #90 (backfill
idempotence).

## `parity-cost.sh` — Claude cost per parity candidate

```
parity-cost.sh DIR...
```

Sums the Claude usage of a workflow run from its transcripts: every `agent-*.jsonl` below DIR
(pass the run's `.../subagents/workflows/wf_<id>/` dir; a parent dir sums every run under it),
labelled from `agent-*.meta.json`'s `description`. Billing-style sums — input, cache read,
cache write, output — per agent label, per model, and per parity candidate: agents labelled
`candidate:<label>` (triage-compare) or `candidate:<label>@<task>` (triage-parity reviewers)
fold onto `<label>`, with a `-r<N>` repetition suffix removed; everything else (loaders,
graders, judges, cleanup) is `overhead`. Claude Code repeats a message id across content-block
lines with a growing usage object, so each id counts once with the max of each field.

Prints one JSON object: `{agents, skippedLines, total:{input, cacheRead, cacheWrite, output,
messages}, byModel, byLabel, byCandidate, overhead}`. `skippedLines` counts transcript lines
that are not JSON, or not a JSON object — a partial write from a still-running agent, or a
corrupt line mid-file — and is never fatal; it does not count against `agents`, and a
transcript with only skipped lines still counts as having no usage.

This is a different cut from `triage-usage.sh`, which keeps the per-tier PEAK-context proxy;
the per-label/per-candidate attribution lives only here. External spend is vendor-side and is
reported by the parity run itself (`externalTokens`, from ext-run's accounting line). Exit 2 =
usage, 5 = INCOMPLETE (no transcripts, or none with usage) — never a silent zero. Tested in
`test/parity-suite.sh` on a synthetic transcript (`test/fixtures/parity/cost`).
