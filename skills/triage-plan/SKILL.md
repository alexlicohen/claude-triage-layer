---
name: triage-plan
description: Main-session detail of the model triage layer (the always-on core is ~/.claude/triage.md). Load BEFORE writing, running or resuming any triage-exec, triage-compare or triage-parity plan or a custom fan-out workflow (args, checks, bakeoff block, noFable, vendor, concurrency); before any codex or agy use (triage-external, triage-cross-reviewer in any mode, ext-run.sh) or reading its result; when handling a workflow report or finding pending ones at session end / wrap-up (report.ingest, withheld, LEAK, report.external, needsUser, deniedGates); or when the user asks for a "usage report". Not for subagents.
---

# Triage plan detail

The core rubric (`~/.claude/triage.md`) keeps the rules every turn needs; this skill holds what you need when you build a plan, read its report, ask codex for a second opinion, or report usage. Rule numbers match the core's. Docs (every README.md path here): `~/projects/claude-triage-layer/` (ext-run: `scripts/README.md` › `ext-run.sh`). AGENTS.md = `~/.agents/AGENTS.md`.

## Tiers: level × vendor × role

**Level** describes the task, never a model: `quick` (mechanical) · `builder` (cause known AND spec written) · `deep` (either missing, design, danger zone) · `top` (second architectural opinion, or last resort after deep@max; `fable` = top+claude). **Vendor**: `claude` (default) | `codex` | `agy` (Google Antigravity, Gemini; quick|builder|deep only: `danger`, `top` or effort `max` on agy is refused at plan time). **Role**: implement · review · read. Model/effort per level × vendor is **data**: `~/.claude/scripts/triage-tiers.json` (repo `config/tiers.json`; `triage-tiers.sh` prints it; `GUESS` = unverified; README.md › Tiers are data).

| Agent | Role | Send it |
|---|---|---|
| `triage-quick-task` | implement, `quick` | Mechanical, unambiguous: renames, simple edits, lookups, boilerplate, formatting |
| `triage-builder` | implement, `builder` | Spec'd features, known-cause fixes, tests, routine refactors |
| `triage-deep-reasoner` | implement, `deep` | **Workhorse**: unfamiliar debugging, root cause, design, danger zone, hard fan-out. Effort: raise only for the hardest, via subtask/Agent `effort` (prose doesn't). |
| `triage-fable-architect` | implement, `top`+claude | Rare: second opinion, or correctness-critical last resort; rule 7. |
| `triage-reviewer` | review, read-only | Diff gate: by hand on quick/builder output lacking an objective check; triage-exec runs it per `review` (`auto`: no checks or a `danger` subtask; `always`; `never`) |
| `triage-external` | implement, via codex or agy, **edits the repo** | External work chosen at plan time (`vendor: 'codex'` or `'agy'`) or a rule-10 challenger (codex only); never a failed run's fallback; disposable worktree. triage-exec attests planned codex briefs (choosing codex = the boundary decision); `REFUSED`/`UNAVAILABLE` → re-run on Claude, in `report.external.codex`. |
| `triage-cross-reviewer` | review/read via codex (default) or agy (`VENDOR=agy`), read-only | Modes `review` · `read` (distil; typed JSON) · `verify` (web fact check) · `critique` (attack a decomposition) · `fuzz`. Brief must state the data boundary is cleared for that vendor. |

An `agent()`/`Agent` call without model/agentType runs on `CLAUDE_CODE_SUBAGENT_MODEL` (= deep/claude), never Fable; keep it so.

Work reaches a non-Anthropic vendor only via the 2 external agents, and only `~/.claude/scripts/ext-run.sh` runs `codex` or `agy`. Deny: `clip-creator` always; `.codex-deny` markers opt a tree out of both vendors (challengers too), `.agy-deny` out of agy only. agy is default-deny on top: only a repo with `.agy-allow` at its git top level, and only Alex adds one.

**agy boundary (stricter than codex; ruling 2026-12-16):** never PHI/clinical, `clip-creator`, COI-sensitive or Levaira (consumer terms, no BAA). Every agy read-mode run names `--source <repo or dir the material came from>` (`SOURCE=<abs path>` in a cross-reviewer brief); a build sends the whole checkout. Exit 3 "not cleared for agy" = stop or use codex/Claude; never add the marker or copy files out of the repo to get past it. Staged `--input` files only (no `--input-dir`); its web search cannot be switched off yet. Never `danger` work, never in a bake-off (an agy subtask is not sampled), never the fallback for a failed codex run; a failed agy run re-runs on Claude. Threat model: accidents, not a hostile model.

## Building a plan (core rules 1–10, full form)

1. **Scout minimally, plan inline, then hand implementation to a workflow.** You classify; never spawn a classifier. Small edits: inline; several subtasks or a check-gated change: plan `repo` + `subtasks` + `checks` (README.md › Workflow arguments), run `Workflow({name:'triage-exec', args})`; it runs, verifies, re-runs, escalates in the background. Each `checks` entry is an inline command or a repo-tracked target (`make verify`), never a scratchpad script: the gate's classifier sees only the command, not the script body; small inline bodies go in `bash -c '…'` (a heredoc breaks the gate's `{ cmd ; }` wrapper). Multi-phase = workflows in sequence (understand → design → exec → review), reading each result between. Ultracode stays **off** (multiplies agents; user-enabled per prompt).
2. **Delegate reads that would flood this context** (corpora, many files, logs, broad searches) to a cheap worker returning a distillate; a brief's inputs or a module to plan: inline. Too big or dull for cheap Claude: `triage-cross-reviewer` `read` (1M context, no Claude quota; `--schema` shapes, never validates); fast-moving facts: `verify`.
3. **Route by predicted difficulty upfront — never ladder-climb.** Tie-breaker: the `builder`/`deep` definitions above.
4. **Parallelize by kind.** Breadth (pre-enumerated lookups): no cap, one cheap worker per item via `pipeline()`; wide ones need `CLAUDE_CODE_WORKFLOW_MAX_CONCURRENT_AGENTS` (≤ 256, settings.json `env`). Judgment (deep, open-ended): under ~8; never shard a modest job. ~25k tokens per delegation: fewer, meatier briefs.
5. **Weekly quota.** Before a builder/deep plan: `bash ~/.claude/skills/usage-guard/usage_guard.sh --once`; at Weekly ≥ 80% ask once per session (`AskUserQuestion`) whether to shunt it to Codex (yes = plan `vendor: 'codex'`).
6. **Load-bearing briefs**: AGENTS.md › Planning, delegation and review. No "double-check your work": deep tiers over-verify.
7. **Fable escalation — only as needed.** (a) Retention excludes nothing (Alex 2026-12-24): the deep tier's Opus 5.6 needs the same 30-day retention as Fable; a project boundary may still bar Fable. (b) Classifier-sensitive work (adapter list): no tier is classifier-free; deep by default; on a refusal rephrase or surface it, never re-send up. For (b) or a barring boundary the plan sets `noFable: true` (triage-exec stops at deep@max, reports needs-user). Else escalate only from a failed/escalated deep@max (triage-exec runs it first), as a second look, not an assumed upgrade (Anthropic's published scores put Opus 5.6 ahead of Fable 5.2; no parity run here yet): print `⚠ Escalating to Fable: <reason>` first; if the spawn hard-fails (stale registry: restart), fall back to `triage-deep-reasoner` at `max` and print `⚠ Fable unavailable — using triage-deep-reasoner at max effort`. Codex at any level tiers.json lists, chosen at plan time.
8. **Danger-zone → deep tier**, never builder (zones: AGENTS.md › Danger zones); `danger` work runs only on the model families in triage-exec's `DANGER_FAMILIES` (codex at effort ≥ high); triage-exec enforces it, challengers too.
9. **Dedup-check** (AGENTS.md › Working style, Danger zones): brief "reuse/extend X, do not reimplement" + the ONE owning module.
10. **Build bake-offs are on by default (opt-out).** Every `triage-exec` plan carries `repo: <abs repo root>` (checks and review run there) and `bakeoff: {config: <~/.claude/scripts/triage-tiers.sh --bakeoff-json>, rates: <~/.claude/scripts/parity-report.sh rates --json | jq .rates>, seed: "<session id>:<plan #>", outDir: <scratchpad>/bakeoff-<session id>-<plan #>, weeklyPct: <usage_guard --once Weekly %>}` — `outDir` globally unique (ledger run ids derive from it); `weeklyPct` required (missing = sampling paused). A codex challenger sends its staged checkout to OpenAI. Omit `bakeoff` only on the user's "no bake-offs" (session or equivalent), or for PHI/clinical (no BAA), classifier-sensitive (7(b)) or work a project boundary keeps from external vendors. triage-exec samples, grades and applies; never hand-apply a bake-off patch. `bakeoff.repo` defaults to `repo`. Review bake-offs stay opt-in.

## Reading a triage-exec report

- `withheld` (apply state unknown, not run; `report.incomplete`) → inspect the tree, re-run without `bakeoff`.
- An `error` starting `LEAK` = the plan stopped: inspect the repo first.
- Then for each `report.ingest[i]`, write `.result` as JSON to `.file`, then run `.cmd`.
- `report.external.<vendor>` (codex, agy): planned external work that came back `REFUSED`/`UNAVAILABLE` and re-ran on Claude.
- `needsUser` (noFable stop at deep@max) and `deniedGates` (a check auto mode or a safety check denied; never retried): the run is INCOMPLETE and needs the user.

## Verification (full form)

Basics, second-opinion criteria: AGENTS.md › Verification; › Planning, delegation and review.

1. Objective checks gate every returned change; triage-exec runs `checks:[…]`.
2. Failure → one retry, then escalate one tier (AGENTS.md). Failed external run (incl. `UNAVAILABLE`/null) → same level on Claude, then its ladder; never another vendor.
3. Non-trivial change, no objective check → `triage-reviewer` (PASS / FIX → same tier / ESCALATE → one tier up; triage-exec's cases: its table row). Never a check on your own work.
4. Core/shared modules: end to end (AGENTS.md); triage-exec runs checks AND reviewer on `danger` subtasks at any level.
5. Expensive fan-out: decomposition check first (AGENTS.md), ideally `triage-cross-reviewer` `critique` (other family, no Claude quota; finds hidden couplings).
6. **Cross-vendor second opinion**: `~/.claude/scripts/ext-run.sh <mode> --vendor codex --prompt-file …` or triage-exec `crossReview: true` (codex) or `'agy'`, never the CLI. (a) explicit non-Claude model; (b) diff/corpus as a staged `--input` file, never inlined or with the real repo as cwd (nothing to write = read-only); (c) findings = signal, not verdict; (d) exit 0 with nothing = `UNAVAILABLE`, not "no findings". `CODEX_BOUNDARY_CLEARED=1` is the boundary attestation. For agy: `--vendor agy --source <repo>` with `AGY_BOUNDARY_CLEARED=1`; the two attestations are not interchangeable.
7. **Bake-off and parity workflows** (`triage-compare` build/review, `triage-parity`) never apply. After a compare: pick (or ask the user), apply, re-check, ingest (`scripts/README.md` › `parity-report.sh`). Parity: `ingest-parity`, then `report` proposes tier changes; the user approves each.

## Usage

`/workflows`: per-agent tokens per run; `/usage`: authoritative quota. Only when asked ("usage report"): run `~/.claude/scripts/triage-usage.sh`, print its line verbatim (`INCOMPLETE` too). Codex spend is vendor-side (`ext-run: N tokens`, stderr); its wrappers cost only Haiku.

## Session end (full form)

This layer's part of AGENTS.md › Session end: run each pending `report.ingest` or hand off run id + result file (runs: `~/.claude/projects/<slug>/<session>/workflows/`); then commit + push the dot-agents ledger; `make sync` after repo changes; name open PRs and CI state.

Kill switch: `touch ~/.claude/triage.disabled` (next startup, /clear or compaction; `rm` re-enables). Full uninstall: `README.md` › Disable / uninstall.
