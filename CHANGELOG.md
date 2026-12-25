# Changelog

Reverse-chronological. Each entry cites the commit(s) it corresponds to and,
where known, the test-count delta. See `test/roundtrip.sh` and `test/lint.sh`
for the current check catalog.

## Wave 32 — agy default-deny, `--source`, keychain narrowing, clean CLI environment, tolerant step parser (branch wave32-agy-default-deny; 2026-12-18)

Trigger: the 2026-12-18 deep review of Waves 30–31 and the owner ruling that agy is default-deny.
**32a** (`scripts/ext-run.sh`, `test/ext-run.sh`, `qc/mutate.sh`, `agents/triage-cross-reviewer.md`,
`.agy-allow`, docs; 163de33, then the 2026-12-25 pick-up below). Rule/workflow files (`triage.md`, the `triage-plan` skill,
`AGENTS.md`, `workflows/*.js`) untouched: their wording is 32b.

- **agy is default-deny.** `agy_allow_dir`/`agy_allow_check` (single owner): an agy run is refused
  (exit 3, the message names the path and the `.agy-allow` file to add) unless the repo carries
  `.agy-allow` at its git top level (outside git: in the directory itself); no ancestor walk.
  Checked on build `--workdir`, every `--source`, every `--allow-read`, `deny-query --vendor
  agy`, and (`agy_allow_staged`) on `--input`, `--prompt-file` and a `--schema` file that lie in a
  git repo: a cleared `--source` must not carry an uncleared repo's file along. Deny always beats allow (the deny checks run first and exit). codex ignores the marker.
  This repo carries a tracked `.agy-allow` (one comment line, the owner's 2026-12-18 clearance).
- **`--source PATH`** (repeatable, `source_check`): where staged material came from; only checked
  (deny up the tree and on the main worktree, beneath, agy's allow rule), never staged. Required
  for agy in every read-only mode (exit 2, before the attestation): the review found a diff of a
  denied repo passing because only its scratch path was checked. Optional for codex.
  `triage-cross-reviewer`: `SOURCE=<abs path>` brief lines → `--source`; a repo the wrapper diffs
  itself is a source; `VENDOR=agy` without one → `REFUSED: no SOURCE for agy`. The command block
  stays vendor-neutral.
- **Keychains.** The agy profile reads only the login keychain's files (`login.keychain-db` +
  `-shm`/`-wal`/`-journal`, legacy `login.keychain`, `.fl*` locks; one rule confined to the dir;
  the dir itself metadata only). An exec deny of `/usr/bin/security` was built and dropped: live,
  it made every run the sign-in UNAVAILABLE, while the narrowed reads alone sign in.
- **Clean environment.** codex and agy start from `/usr/bin/env -i` + `cli_env` (single owner):
  `PATH USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TERM TZ`, `HOME`/`TMPDIR` as ext-run sets them (agy:
  its isolated HOME; codex: no `CODEX_HOME`), and `EXT_RUN_ENV_PASS` names. `env_never_pass`
  refuses `SSH_AUTH_SOCK`, `CLAUDE_CODE_*`, `ANTHROPIC_*`, `GEMINI_*`, `GOOGLE_*`, `OPENAI_*`,
  `*_TOKEN`, `*_KEY`, `*_SECRET`; `HOME`/`TMPDIR`/`CODEX_HOME` and non-names are refused too
  (exit 2). The test suite passes its stub variables through `EXT_RUN_ENV_PASS`.
- **Audit parser.** `AGY_STEP_JQ` (`agy_tool`, `agy_params`, tolerant of non-object `tool_info` /
  `parameters`) is spliced into the audit and the read gate. Reproduced before the fix: a string
  `tool_info` made HEAD's slurping audit jq exit 5 with no lines.
- **Cross-vendor review (codex, 2026-12-25), five gaps closed:** an agy build refuses a repo with a
  deny marker anywhere in it; untracked symlinks are carried as links, not as their target's bytes
  (codex builds too); a file in a repo git cannot read is not scratch; `--allow-read` checks repos
  nested in the grant; an empty `--source` is a usage error.
- Tests: ext-run 393 → 468 (+75): AGA11* (the review's gaps), AGA10* (sent files), AGA1–AGA9 (default-deny, `--source`, deny beats allow, codex
  ignores the marker, the cross-reviewer's step-4 block rendered and run with and without SOURCE),
  N1–N4 (environment for both vendors, every refused `EXT_RUN_ENV_PASS` name), AG12e / AG13h /
  AG13i (profile text; macOS probe: `security` can start, a non-login keychain, the
  data-protection dir and a listing are denied, the login keychain readable), AG11g (string
  `tool_info`); every read-only agy run now names `--source`, every agy build repo and deny
  fixture carries `.agy-allow` (so the deny tests are deny-beats-allow tests); AG10f2/AG10k now
  match the deny message. Other suites unchanged.
- Mutations: 497–505 new on 2026-12-25 (497–500 sent files, 501–505 the review's gaps), 485 now
  re-adds the `security` exec deny; 472–493 new (472–483 allow rule / `--source` / deny beats allow, 484–485 keychain,
  486–490 environment, 491–492 step parser, 493 cross-reviewer `--source`); re-anchored 56, 426,
  427 (the `env -i` exec lines, `cli_env`'s agy HOME), 433, 434 (the read gate on `agy_tool`).
  Dry-checked in memory (every ext-run/test/cross-reviewer mutation: anchor found on the intended
  line, `bash -n`, verify true mutated and false unmutated) and kill-checked against the suite
  without a mutated file on disk: 27/27 killed (baseline through the same harness 454/0); the
  strict CI mutate run is the gate.

Deferred / not verified:
- Live on 2026-12-25 with a synthetic fixture: agy read and agy build (patch applied) under the
  narrowed keychain reads, codex read under `env -i`: all exit 0. A proxy or CA variable would
  need `EXT_RUN_ENV_PASS`.
- Not blocked: `security dump-keychain` lists the login keychain's item names, and
  `login.keychain-db` itself is readable (agy needs both). Threat model: accidents.
- Not fixed, from the same review: an archived `login.keychain` in a subfolder of
  `~/Library/Keychains` is readable (the filename rule is not anchored to the top); a name in
  `EXT_RUN_ENV_PASS` that ext-run.sh also uses as a variable is passed with the script's value.
- A **codex** build still sends a subtree that carries a nested `.codex-deny` (unchanged here).
- The suite's keychain stand-ins keep their real file names (`login.keychain-db` and two others,
  text only): do not run `test/ext-run.sh` on a managed Mac before they can be renamed.
- `--source` is the caller's statement: ext-run cannot tell whether a scratch `--input` came from it.
- `workflows/triage-exec.js` cross-review briefs carry no `SOURCE=` line; for `crossReview: 'agy'`
  the wrapper derives the source from the repo it diffs (`Repository:` + `git -C <repo> diff`).
  Not run with a real Haiku wrapper.
- `noFable` and rule 7 stay (owner ruling 2026-12-24); the wording in `triage.md` / the
  `triage-plan` skill / `AGENTS.md` for default-deny, `--source` and `EXT_RUN_ENV_PASS` is open.

## CI: mutation sweep on Ubuntu only, in 4 parallel jobs; one run per PR update (branch ci-shard-mutate; 2026-12-25)

Trigger: the macOS sweep took up to 5h16m against GitHub's 6 h job limit, or never got a runner, and
Ubuntu already kills every mutation. `make mutate` is now its own job, Ubuntu only, 4 shards, beside
`verify` (still on both OSes) instead of after it. New `qc/mutate-shard.sh` owns the split (ids dealt out
in turn); `make mutate SHARD=2/4` runs one part, `qc/mutate.sh --list` prints the ids. Pushes run CI only
on `main`: a PR no longer runs everything twice. Jobs per PR update: 6 (was 4, each with a full sweep).
From the 2026-12-24 timings the longest shard should take about 40 min (unsplit: 2h14m).

Tests: `test/roundtrip.sh` +4 (MS1-MS4, 263 -> 267; MS1 checks that the shards in `ci.yml` cover every
mutation exactly once), mutations 495-496.

Limits: a branch without a PR gets no CI. The macOS sweep runs only by hand (`make mutate` on an
unmanaged Mac); do it after big changes to `ext-run.sh` or its sandbox profile.

## Mutation sweep allowed on an unmanaged Mac (branch mutate-local-unmanaged; 2026-12-24)

Trigger: Alex's current Mac is not managed and runs no Cortex XDR, the only reason the sweep was
CI-only. New `qc/mutate-allowed.sh` owns the decision: CI, `MUTATE_LOCAL=1`, or a Mac reporting
`MDM enrollment: No`; anything else (managed, unreadable, no `profiles` command) is refused. CI stays
the merge gate. AGENTS.md, Makefile and `qc/mutate.sh` no longer say Cortex runs on "this Mac".

Tests: `test/roundtrip.sh` +5 (MH1-MH5, 258 -> 263), mutation 494 (472-493 are taken by the
unmerged wave32 branch).

Limit: the gate reads MDM enrollment only; endpoint security installed without MDM is not detected.

## Rules follow the 5.6 models — retention no longer excludes material from Fable (branch rules-retention-5-6; 2026-12-24)

Trigger: Alex, "accept the retention. update our rules to match the latest models". Opus 5.6 (deep
tier, reviewer, usual orchestrator) requires the same 30-day retention as Fable, so rule 7(a) no
longer separated anything. `triage.md` + `triage-plan` rule 7: (a) retention excludes nothing, a
project boundary may still bar Fable; (b) classifier-sensitive work unchanged, still `noFable`; Fable
is a second look, not an assumed upgrade. README and the `triage-fable-architect` description now
compare Opus 5.6 / Fable 5.2 (closes the previous entry's deferred item). Wording only: no code,
tier or test change.

Deferred: removing `noFable` from `triage-exec.js` (Wave 32b); whether Fable 5.2 should stay the
`top` rung needs a parity run.

## Model bump — every tier pointer to the latest version (branch tiers-claude-5-6; 2026-12-22)

Trigger: Alex, "update everything to latest versions". No parity run backs the new ids.
`config/tiers.json`: Claude builder `claude-sonnet-5-6`, deep + `triage-reviewer` + the deep claude
challenger `claude-opus-5-6`, top `claude-fable-5-2`; codex `gpt-6-sol` -> `gpt-6.2-sol` and
`gpt-6-astra` -> `gpt-6.3-astra` in levels, challengers and modes (source: `~/.codex/models_cache.json`
fetched 2026-12-22). Unchanged: `claude-haiku-5-5` and `gpt-6-luna` (no newer version), agy
(`gemini-4-*`, last listed 2026-12-16; not re-listed, that needs an agy launch). `aliasHistory` gains
the three Claude ids; `make tiers` rewrote 4 agent files; `triage-compare.js` `DEFAULT_ADJUDICATORS`
follows (lint 6b).

Tests (check counts unchanged): `test/parity-report.sh` now freezes `aliasHistory` too
(`test/fixtures/parity/alias-history-pinned.json`): it was the one live part of its fixture tiers,
so a new history entry broke RV6/MV6b/MV6c/LI12. workflow-scenarios S44 takes the planned codex deep
rung from the shipped levels instead of a literal. Pins of the shipped ids updated: parity-report
MV0, compare-scenarios RV8/RV9/RV12/RV13/RV19, ext-run C4 (not run locally: Cortex).

Deferred: README prose still compares Fable 5.1 / Opus 5.5 and their price ratios (not re-verified
for the new versions), as does the `triage-fable-architect` description; ledger history for the
new ids starts at n=0 (explore), so bake-off sampling returns to `sampleRate`.

## Wave 31 — agy as an external build worker (31a: `ext-run.sh build --vendor agy`) and a triage-exec plan / cross-review vendor (31b) (branch wave31-agy-build; 2026-12-17)

Trigger: the Wave 30 deferred item (2): agy builds through `ext-run.sh` and `triage-external`
(31a), then `triage-exec` plans it (31b); `triage-compare` / `triage-parity` still plan only
`claude|codex`. Commits: 1707be7 (31a), 9cec16d (31b); PR #44, merge 8b9988d (CI strict mutate: 445 killed,
0 survived on macOS + ubuntu). Follow-up (branch wave31b-agy-wording): `triage.md`, the
`triage-plan` skill and `AGENTS.md` name agy as a plan vendor (no `danger`/`top`/max effort,
outside the bake-off pool).

**Wave 31c — wrapper command blocks are vendor-neutral** (same follow-up branch). The first live
`triage-exec` run with an agy subtask after the sync (run wf_803053e1-861, 2026-12-18) was
REFUSED by `ext-run.sh` (exit 3, nothing left the machine) and re-ran on Claude: the Haiku
wrapper applied only half of `triage-external.md`'s "`X` in place of `Y`" instruction
(`--vendor agy` with `CODEX_BOUNDARY_CLEARED=1`). Cause: the command block was the codex command
and agy a prose substitution; AGB13 rendered it with a perfect substituter. Fix: step 6 of
`agents/triage-external.md` and step 4 of `agents/triage-cross-reviewer.md` now read
`<ATTEST>=1 … --vendor <VENDOR>` with an explicit per-vendor map; AGB13 renders from that map;
mutation 455 re-anchored (block hard-codes `--vendor codex`), 471 new (map gives agy the codex
variable). Check counts unchanged (ext-run 393). Not covered by a test: whether a real Haiku
wrapper fills the placeholders (one hand-run, see PROJECT_MEMORY).

**Wave 31b — triage-exec plans agy** (`workflows/triage-exec.js`; `triage-compare.js`,
`triage-parity.js`, `ext-run.sh` and the agent files untouched):
- `VENDORS` = `claude|codex|agy`: `vendor: 'agy'` on a subtask or the plan spawns `triage-external`
  through the existing `runOn()` external path, header `VENDOR=agy LEVEL=<level> [EFFORT=…]
  [WORKDIR=…]`. `BOUNDARY_ATTESTATION` is now one sentence per external vendor, the single owner
  both briefs read by vendor: codex's sentence unchanged; agy's clears the boundary for Google
  specifically (no PHI/clinical, clip-creator, COI-sensitive or Levaira material), as
  `agents/triage-external.md` step 2 requires. An agy brief never carries codex's, nor both.
- Refused before any spawn, each message naming the subtask (id and index), the reason and, for a
  vendor inherited from `args.vendor`, that origin: danger work on a vendor `DANGER_FAMILIES` does
  not list (agy; never lifted or rerouted), a level above `VENDOR_CEILING` (agy: up to deep, so no
  top), an effort above it (agy: up to xhigh, so no max). The `fable` alias with `vendor: 'agy'`
  keeps the existing alias/vendor refusal. A subtask that names its own vendor is judged on it.
- No work (no reply, REFUSED, UNAVAILABLE, exit 6, no change, rejected spawn): the same level on
  Claude as for codex, never codex; listed in `report.external.agy`. `report.external` is now keyed
  by the external vendors in play only (`inPlay()`: the plan-level vendor, a subtask planned or
  routed to it, a bake-off that applied its patch), so codex plans report exactly as before.
- Bake-offs: new single owner `BAKEOFF_VENDORS` = `claude|codex` (agy stays outside the pool:
  measurement freeze). `bakeoffPick()` skips an agy-planned subtask first
  (`agy-outside-bakeoff-pool`, even while paused) and draws challengers from the pool only; a
  `tuning.challengerMix` or `tuning.challengers` that names agy is refused by the entry checks (the
  message says agy is outside the pool). Lint 6d2 now pins parity-report.sh `PLANNERS` to
  `BAKEOFF_VENDORS` (it pinned `VENDORS`): `PLANNERS` and `rates` unchanged; parity-report.sh
  comments only.
- `CROSS_REVIEW_VENDORS` gains `agy`: `crossReview: 'agy'` = one `triage-cross-reviewer` spawn with
  `VENDOR=agy` and Google's attestation; `true` still means codex; refused / unavailable as before.
- `classifyExternal()` unchanged (item checked, no gap): it reads vendor-agnostic tokens
  (`EXTERNAL (` / `REFUSED:` / `UNAVAILABLE:`), and `classifyBuild()`'s `exit <n>)` and
  `CHANGED FILES:` reads match the agy reply of `triage-external.md` step 9 (`EXTERNAL (agy · build ·
  exit <rc>)`), which AGB13 already fed through `classifyBuild()`. The lint-pinned copies in
  triage-compare.js / triage-parity.js are untouched.
- `meta.whenToUse` names `vendor?: claude|codex|agy`; the usage text lists agy's limits.
- Tests: workflow-scenarios 472 → 516 (new S79 ×10 agy header + attestation at subtask and plan
  level, S80 ×10 the refusals and the own-vendor rule, S81 ×6 no work → same level on Claude never
  codex + a verification failure redone on Claude, S82 ×6 never sampled, S83 ×4 tuning naming agy
  refused, S84 ×6 `crossReview: 'agy'` happy / unavailable / refused and `true` still codex, S85 ×2
  `external` keyed by vendors in play; rewritten to the new contract, not weakened: S13's `agy`
  cross-review refusal case → the retired `'both'` mode, S30's agy-is-unknown cases → `"Agy"` /
  `"AGY"`, S65's one-sentence count → one sentence per vendor, each read by vendor). Refusal
  assertions compare the message's first line only, so the usage text bad() appends (which names
  agy, danger, top and bake-offs) cannot satisfy them. Lint 98 OK lines (6d2 re-pinned, same
  count); other suites unchanged.
- Mutations (catalog 430 → 445): new 456 agy above its ceiling level, 457 above its ceiling effort,
  458 agy danger not refused (S80), 459 judged on `args.vendor` before the subtask's own (S80's
  codex-top case), 460 an agy subtask sampled (S82), 461 / 462 `challengerMix` / `challengers` take
  agy (S83, S41), 463 codex's attestation for every vendor, 464 both attestations (S79, S65, S32),
  465 codex's attestation in every cross-review (S84, S65), 466 `crossReview: 'agy'` runs codex
  (S84), 467 no-work agy falls back to codex (S81), 468 `external` keyed by every external vendor
  (S39, S55, S79), 469 `inPlay()` drops its plan-vendor arm (S85), 470 `BAKEOFF_VENDORS` gains agy
  (lint 6d2). Re-anchored: 86 (`inPlay()`'s bake-off arm), 170 (the per-vendor attestation line);
  454's text names `BAKEOFF_VENDORS`. Dry-checked in memory, never written to disk: all 103
  triage-exec.js mutations plus 452–454 apply, keep their syntax, verify on the mutated text and not
  on the unmutated one; each triage-exec.js mutant was run through the real scenario suite (source
  piped in on a file descriptor) or lint's node checks: all 103 fail as they must. Strict run in CI.

**Wave 31a — `ext-run.sh build --vendor agy`** (commit 1707be7):
- **ext-run.sh**: the Wave 30 up-front refusal of `build --vendor agy` is gone; agy build runs
  codex's build path unchanged (worktree + carry-in + stage-base commit, hidden `.git`,
  `.agy-inputs/` via the existing `.<vendor>-inputs` name, pure-delta capture, `apply_back` or
  `--patch-out`, `--check`, exit 6, the `NO changes` and accounting lines) with agy's adapter
  (`agy_invoke`, `agy_gate`, the isolated HOME, its profile). Nothing forked. The agy profile in
  build mode is the read-only agy profile with the worktree as its workspace plus the repo rule
  every build profile already carried: writes only the worktree and `<stage>/cx`; the real repo,
  its git dir and main worktree unreadable and unwritable. New: `--level top --vendor agy` is exit 2
  ("agy serves no top level") in the `--level` block, before the prompt file, tiers or deny checks,
  whatever the tiers file holds; the agy read gate exempts build mode, as codex's does. Every
  Wave 30 guard (agy deny rules incl. the main worktree, `AGY_BOUNDARY_CLEARED`, gemini base slugs,
  efforts, sign-in gate, `/usr/bin/open`, `--input-dir` refused, audit) applies unchanged in build
  mode. codex behaviour unchanged (no codex code path touched; every codex test as before).
- **config/tiers.json** `levels.quick|builder|deep.agy` = gemini-4-hydrogen low / gemini-4-neon
  medium / gemini-4-carbon high, basis `guess 2026-12-16`; no `levels.top.agy`, no `tuning` entry.
  `triage-tiers.sh` prints an `agy` column in the level table (GUESS-flagged).
- **agents/triage-external.md**: `VENDOR=<codex|agy>` header (agy: no `top`, `EFFORT` up to
  `xhigh`); Google boundary (never PHI/clinical, clip-creator, COI-sensitive, Levaira; must be
  cleared for Google specifically); `danger` work stays codex-only; `AGY_BOUNDARY_CLEARED=1 …
  --vendor agy`, never both attestations. Frontmatter model/effort unchanged (`make tiers` clean).
- **scripts/parity-report.sh** `rates`: only `PLANNERS` vendors (`claude`, `codex` = triage-exec.js
  `VENDORS`) count as planners, gaps or "not reachable" configs. Without it the new agy levels
  entries changed the sampling controller: builder and deep gained `agy gemini-4-neon@medium n=0 <
  8` / `agy gemini-4-carbon@high n=0 < 8` gaps that no inline bake-off can ever close (both levels
  stuck at `explore`, i.e. codex/claude challengers at sampleRate 0.5 instead of `maintain` 0.05
  once settled), and a `levels.top.agy` entry would have made top a planner level. With it, `rates`
  (plain and `--json`) on the shipped tiers is byte-identical to HEAD's on the same ledger
  (checked on an empty ledger). Stale "agy has no levels entry" comment fixed.
- **Lint**: 6c (danger floor vs tiers levels) now covers only the vendors `DANGER_FAMILIES` lists
  (it failed on `levels.deep.agy`, which has no floor family); new 6c2: `DANGER_FAMILIES` must not
  list agy; new 6d2 (`planner-vendors`): parity-report.sh `PLANNERS` equals triage-exec.js
  `VENDORS`, the owner, so wiring agy into the workflows cannot leave the sampling controller behind.
  `workflows/*.js` untouched.
- Tests: ext-run 342 → 393 (AG1/AG1b rewritten: they pinned the build refusal, now they pin the
  top-level refusal; new AG1c, AG1d, AGB1–AGB1h, AGB2, AGB3, AGB4, AGB5–AGB5c, AGB6, AGB7 ×2,
  AGB7b, AGB7c, AGB7d ×3, AGB8, AGB8b, AGB9–AGB9f, AGB10 ×3, AGB10b, AGB10c, AGB11, AGB12–AGB12d
  (macOS real sandbox; skipped on Linux like AG13*), AGB13–AGB13d (the wrapper seam:
  `agents/triage-external.md` step 6's own command block rendered for `VENDOR=agy` from the
  substitution pairs that step names, run against the stub — RC and CHANGED for an edit, no change
  and status ERROR — and the step-9 reply read by triage-exec.js's own `classifyBuild()`), Y11,
  Y11b; Y6 header now `LEVEL claude codex agy`, Y10 now pins `levels.quick|builder|deep.agy` (dated
  guesses, no top) instead of "no level"; Y8 label only); parity-report 238 → 240 (RA10: agy levels
  entries at builder/deep leave every level's state, rate and reason as on the agy-free tiers;
  RA10b: a `levels.top.agy` entry leaves top unsampleable); lint 96 → 98 OK lines (6c2, 6d2); other
  suites unchanged (roundtrip 258, usage 34, patch-check 94, stage-worktree 128, review-stage 83,
  workflow-scenarios 472, compare-scenarios 395, parity-suite 119, parity-scenarios 136,
  triage-context 19). The agy stub gained build modes (buildedit, buildquiet, buildnoop, builderr,
  buildauth, buildconflict, buildprobe), logging through fd 9 only.
- Mutations (catalog 423 → 430): 412 (the build refusal) retired with it; 435 re-anchored to the
  read gate's new condition line; new 448 `--level top` not refused for agy (killed by AG1, AG1b,
  AG1c), 449 the agy read gate applies in build mode (AGB6), 450 `DANGER_FAMILIES` lists agy, as a
  single line so 6c still parses (lint 6c2), 451 `triage-tiers.sh` agy column always `-` (Y11,
  Y11b), 452 `rates` counts non-planner vendors in its gap set (RA10, RA10b), 453 `rates` lets a
  non-planner vendor plan (RA10b: top turns `explore`), 454 `PLANNERS` drifts from `VENDORS` as a
  single-line def (lint 6d2), 455 triage-external.md's `VENDOR=agy` instruction drops the
  `--vendor` swap (AGB13: the render keeps `--vendor codex`; AGB13a: codex refuses, exit 3).
  Dry-checked in memory, never written to disk: all 75 mutations anchored in the edited scripts
  (plus 450) apply, keep `bash -n` and satisfy their verify; the evaluator's 4 flags (62, 128, 294,
  411) are identical on HEAD; every parity-report.sh mutation (39 + 452–454) still anchors and
  verifies, 452/453 were run through a pipe (`bash -s`) against RA10/RA10b's inputs and 454
  through 6d2's node check (all fail as they must). Kill reasoned, not run locally — strict run in CI.
- Live run (2026-12-17, after 31a): one agy build passed (builder, gemini-4-neon at medium, 19.0k
  tokens, 26 s); the patch held only the two intended files (no agy state file in it) and nothing
  outside the worktree was written. Still unconfirmed: agy's write/edit tool names and their path
  parameter in the audit log (the audit records `Path`; another parameter name logs
  `command: null`).
- Deferred (Wave 31 as a whole): (1) agy in the bake-off pool (`BAKEOFF_VENDORS`, `tuning`,
  `PLANNERS`) — measurement freeze; (2) agy web search still cannot be switched off (Wave 30 limit,
  build mode included); (3) triage-compare / triage-parity still accept only `claude|codex`
  candidates; (4) rubric wording (`triage.md`, the `triage-plan` skill, AGENTS.md) for agy as a
  triage-exec plan vendor and `crossReview: 'agy'` is pending Alex's approval (not touched here);
  (5) the wrappers' LLM steps (header parsing, the Google boundary refusal, step 7's mapping) have
  no automated test: AGB13 covers only the shell command and the reply format, and S79–S84 only
  what triage-exec sends and how it reads the reply; (6) one live agy build run only; no live
  triage-exec run with `vendor: 'agy'` or `crossReview: 'agy'` yet.

## Wave 30 — agy re-added as a read-only ext-run vendor (branch wave30-agy-readonly; 2026-12-16)

Trigger: a second cross-vendor family for the read-only modes. agy was retired in Wave 13R
(0aeb555) after a read-only run used its model-settable BypassSandbox to write into a real repo;
the sandbox-exec confinement every ext-run call now gets did not exist then. Facts verified live
against agy 1.5.32 on 2026-12-16 under a copy of the ext-run profile (flags, keychain auth, the
isolated HOME, stream-json, self-update blocked).
Commits: 7fd4297 (SC2337), 89b2ba1 (agy vendor), 4b8293f (AG10c7/c8: kills mutation 421, the one survivor of the first CI run), merge 0d76c23 (PR #42; CI strict mutate 423 killed, 0 survived).
Follow-up (branch wave30b-agy-wording; 2026-12-17, wording only, no check-count change): triage.md (5405 → 5483 of 5500 bytes), skills/triage-plan/SKILL.md and AGENTS.md now name agy as the second external vendor (read-only, cross-reviewer only, stricter Google boundary).
- **`ext-run.sh --vendor agy`** for review|read|verify|critique|fuzz (`agy_invoke()`, `agy_gate()`,
  `agy_audit_lines()`; `AGY_BIN` resolved like `CODEX_BIN`). `agy -p <prompt> --model <base slug>
  --effort <low|medium|high|xhigh> --output-format stream-json --dangerously-skip-permissions
  --print-timeout <N>s [--json-schema FILE]`, stdin `/dev/null`, always under `sandbox-exec`; agy's
  own `--sandbox` is never passed. `build --vendor agy` is exit 2 before anything is checked,
  staged or spawned. The prompt is one argv value: over 128000 bytes (`AGY_ARGV_MAX`) is exit 2.
  The watchdog is now one shared `await_run()` (codex's behaviour unchanged).
- **agy profile** (`write_profile`): its one `$HOME` read is `~/Library/Keychains` (agy's
  credentials are a login-keychain item), read-only, in place of `~/.codex`; writes only the
  workspace and `<stage>/cx`; `(deny process-exec (literal "/usr/bin/open"))`. agy runs with
  `HOME=<stage>/cx/home` holding only `Library/Keychains` -> the real one, so it builds its own
  `.gemini` there and never reads the real `~/.gemini` or `~/.codex`. Unified-login marker (found
  by the first live run: sign-in gate exit 4): agy 1.5.32 picks its keychain account
  (`antigravity-unified` vs `antigravity`) by `~/.gemini/antigravity-unified-session`; when the
  real one exists, ext-run (outside the sandbox) creates an EMPTY file of that name in the isolated
  HOME — never its bytes, never a link, no profile change; absent, nothing is created. The codex profile is
  byte-identical to before (compared old vs new, read and build). The preflight canaries run under
  the agy profile (fail closed).
- **agy gates** (codex's exit codes): sign-in failure (`Authentication required` / a result error
  naming authentication) = exit 4 naming sign-in; rc 0, a result event, `status` SUCCESS and a
  non-blank `response` required; read gate: a read-only run with staged input needs a DONE
  `read_file` or `run_command` step, else exit 4. `--schema` goes to agy as given (no OpenAI-strict
  form, no null-mapping). Accounting line `ext-run: N tokens (Ss, agy/<model>) out=M effort=E` from
  `result.usage` (N = total_tokens; out = output + thinking).
- **Per-vendor boundary**: `AGY_BOUNDARY_CLEARED=1` is agy's own attestation (a codex attestation
  never clears agy, nor the reverse); `deny_names()` / `deny_markers()` are vendor-aware: agy's
  boundary is the stricter one, so agy honours codex's denies AND its own (hard list +
  `CODEX_DENY_REPOS` + `AGY_DENY_REPOS`; `.agy-deny` and `.codex-deny`, in the walk up to `$HOME`,
  beneath `--allow-read`/`--input-dir` and in `deny-query --vendor agy`), while codex is unchanged
  (it never reads `AGY_DENY_REPOS` or `.agy-deny`); `.agy-deny` markers are live again (the
  "inert" comment is gone); `deny-query --vendor codex|agy` (default codex, so `review-stage.sh`
  is unchanged). `--vendor agy` with `--input-dir` is exit 2 before anything is resolved or
  staged: the trees `--input-dir` carries are `review-stage.sh` snapshots, which record only
  codex's deny, so a snapshot of an `.agy-deny` tree would pass agy's walk. Audit log `~/.claude/logs/ext-run/agy-commands.jsonl` beside codex's (same lock
  and prune): one line per tool step, `{ts, runId, mode, model, cwd, tool, command}`, command =
  `CommandLine`/`Path` only, never another parameter or output.
- **config/tiers.json** `modes.agy` (review/critique/fuzz, read, verify; basis `guess 2026-12-16`).
  No `levels.*.agy`, nothing in `tuning`, `DANGER_FAMILIES` untouched. `triage-tiers.sh` flags a
  dated `guess <date>` basis as GUESS too.
- **agents/triage-cross-reviewer.md**: `VENDOR=agy` accepted (default codex); Google boundary
  (never PHI/clinical, clip-creator, COI-sensitive or Levaira; the brief must clear it for Google
  specifically); `AGY_BOUNDARY_CLEARED=1`; `INPUT_DIR` refused for agy (review snapshots carry
  only codex's deny; ext-run.sh now enforces it too); agy honours codex's denies. Frontmatter
  model/effort unchanged (`make tiers` clean).
- **Lint 7** also catches a hard-coded `gemini-*` model id.
- **Review follow-up** (triage-reviewer FIX ×2 on the first build): (1) `--input-dir` refused for
  agy in `ext-run.sh` itself, not only in the cross-reviewer's prose; (2) agy honours codex's
  denies (above). Test flips: AG8e (agy `--input-dir` now exit 2), AG10c (`.codex-deny` refuses
  agy), AG10f (`CODEX_DENY_REPOS` refuses agy); new AG8g, AG10c2–c6 (incl. `.agy-deny` beneath
  `--allow-read` still never refuses codex), AG10f2.
- **shellcheck 0.12.0 / SC2337** (Homebrew upgrade 2026-12-16; `grep -q` at the end of a pipefail
  pipe can exit before its writer, which then dies of SIGPIPE and turns a match into rc 141 —
  reproduced: `seq 1 200000 | grep -q 1` under pipefail = 141): every site now gives grep a
  non-pipe input, no disable directive, lint unchanged. `install.sh` `is_ignored` and
  `stage-worktree.sh` cleanup's remaining-worktree check read through a process substitution
  (`< <(…)`); `patch-check.sh` `--baseline-on` and `parity-report.sh` `check_since`,
  `PARITY_TODAY`, `--model`, `check_ts`, `is_token`, `--repo-name` ×2 and void's `--reason`
  control-character check use a here-string (`<<<`). Equivalence: 175-case old-vs-new
  differential (empty, embedded/trailing newline, tab, control chars, over-length, dash-leading
  values; the driftignore fixture with CRLF, comments, blank lines, an empty query) — 0
  differences: a here-string adds only one trailing newline, i.e. at most an extra empty line,
  which none of the patterns can match. `drift.sh`'s identical `is_ignored` pipe is not under
  pipefail (its status is grep's alone), so it is left as is. New coverage for lines that had
  none: parity-report MV8e (bad `--model`), MV8f (bad `PARITY_TODAY`), VD8c (a tab in `--reason`);
  stage-worktree S9g/S9h (a worktree left registered under the stage → cleanup exit 1, ok false).
  Mutation anchors refreshed: 145 (split from 146: install.sh's anchor is now the
  process-substitution line), 332 (void's here-string line).
- Tests: ext-run 245 → 342 (V1/V2 rewritten to the new contract; R4c/C6o renamed — `.agy-deny`
  still never refuses codex; new AG0–AG20d, P11b, Y9, Y10; AG20–AG20d = the unified-login marker). A stub `agy` in `/private/var/tmp`
  logs through fds 9/8 (the agy sandbox can write nothing else); on macOS every agy stub run goes
  through the real profile, and the probe re-creates the 2026-09-24 incident (a staged file
  copied over a real repo file, under `$HOME` and outside it: denied) and checks `$HOME`,
  `~/.codex`, the real `~/.gemini`, meta, keychain writes, the install dir (self-update) and
  `/usr/bin/open`. parity-report 235 → 238, stage-worktree 126 → 128; other suites unchanged.
  Mutations 412–447 (catalog 387 → 423; 418–421 re-anchored to the new deny_names/deny_markers
  lines; 442 agy drops `CODEX_DENY_REPOS`, 443 agy drops `.codex-deny`, 444 codex honours
  `.agy-deny`, 445 codex reads `AGY_DENY_REPOS`, 446 agy takes `--input-dir`, 447 the
  unified-login marker is never mirrored). Dry-checked in
  memory, never written to disk: 220 of the 222 mutations anchored in the five edited scripts
  apply, keep `bash -n` and satisfy their verify (209's two-step apply and 294's `grep -e` verify
  are outside the dry-check's model; neither anchors in an edited line); kill reasoned against the suite, not run
  locally — strict run in CI.
- Deferred: (1) agy web search cannot be switched off (no working setting found): every agy mode
  can search, not only verify; (2) agy build mode and triage-exec routing (`vendor: 'agy'`) —
  Wave 31; (3) agy in bake-off pools (`tuning`) — deferred; (4) `review-stage.sh` snapshots carry
  only codex's deny, so `--input-dir` (ext-run.sh) and `INPUT_DIR` (cross-reviewer) are refused for
  agy until snapshots carry agy's deny too; a single FILE from a snapshot passed to agy with
  `--input` has the same gap (deny-checked at the snapshot's path, not the source's) and is not
  guarded; (5) one live run only (review mode, gemini-4-carbon high, agy 1.5.32, 2026-12-16: exit 0);
  the other four modes are stub-tested.
- Wave 28 merge 4e23ad7; Wave 29 commit 4ff3260, merge 34df5bc (filled in above).

## Wave 29 — string-plan diagnosis + codex web search off (branch wave29-string-plan-web-off; 2026-11-25)

Trigger: Wave 28's two deferred items. A triage-exec launch was refused three times with only
"args must be a plan object (got string)": the Workflow harness passes an args that is not valid
JSON through as the raw string (valid JSON arrives as an object), and the plan was one closing
brace short.
Commits: 4ff3260; merge 34df5bc (PR #41).
- **String-plan diagnosis** (`triage-exec.js` top-of-file arg checks, new `stringArgsCause()`): a
  string args is still refused (string plans are never accepted), but the message names the
  cause. Not valid JSON: "arrived as a string because it is not valid JSON" with the parser's
  error, the string's length and its last 60 characters (truncation and unbalanced braces show
  at the end). Valid JSON: "arrived double-encoded — pass the plan object itself". Non-string
  non-objects keep the old "(got <type>)." message.
- **Web search off outside verify** (`ext-run.sh` `codex_invoke()`): every non-verify mode passes
  `-c web_search="disabled"`; verify keeps `-c web_search="live"` and is the only mode with it.
  Before, non-verify modes left codex's default and a confined review run on 0.171.0 still listed
  a web tool. Value from the installed codex-cli 0.171.0 binary (`strings`): the serde enum
  `WebSearchMode` = `disabled|cached|indexed|live`, and its config hint "Set `web_search` to
  `"live"`, `"indexed"`, `"cached"`, or `"disabled"` at the top level". Not run live (stub tests
  only). Flag-table comment and `scripts/README.md` › Modes updated.
- Tests: workflow-scenarios 462 → 472 (S13s-1..7); ext-run 242 → 245 (C2w, C3w, C16c; C1e now
  asserts the off flag instead of no web_search at all). Mutations 408–411 (reasoned against the
  suite, not run locally; strict run in CI).
- Deferred: (1) `triage-compare.js` and `triage-parity.js` keep the generic "args must be an object
  (got string)" message; (2) verify mode's `live` path was not re-run live (flag unchanged).
- Live (2026-11-25, 0.171.0, review mode): tool list 24 → 23, no `web` namespace; staged input
  read, rc 0.

## Wave 28 — codex read gate + app connectors off (branch wave28-codex-read-gate; 2026-11-24)

Trigger: on 2026-11-21 five cross-vendor reviews from another project (codex-cli 0.171.0, upgraded
that morning) exited 0 with a final message saying codex could not read `inputs/input.md`
("session-opening timeout" on every tool call; no command in the audit log). Not reproduced
afterwards (six live runs read their input); cause unknown.
Commits: fe0e3d5 (feature flags), 1a45d1c (read gate, tests, docs); merge 4e23ad7 (PR #40).
- **Read gate** (`ext-run.sh` `codex_gate()`): a read-only run with a staged `--input`/`--input-dir`
  whose event stream has no `item.completed` `command_execution` with `exit_code` 0 is exit 4,
  `UNAVAILABLE: codex answered without reading its staged input …`, instead of a pass. Build mode
  and runs without staged input are unaffected. Known limit: an input codex could only consume
  through a non-shell tool (an image via `view_image`) would be refused.
- **App connectors off**: `codex_invoke()` passes `-c features.apps=false -c features.plugins=false`.
  `--ignore-user-config` does not remove the account's connectors: a confined run saw 320 tools
  (295 `mcp__codex_apps`); with the flags 24, and `list_mcp_resources` is empty (verified live,
  0.171.0). A minimal run also fell from ~74k to ~29k tokens.
- Flags and the sandbox wrapping re-verified live against codex-cli 0.171.0 (2026-11-24).
- Tests: ext-run 233 → 242 (C15a–e, C16a–b; stub modes `noread`, `readfail`, `readstarted`; the
  stub's passing events now include a read when inputs are staged). Mutations 401–407 (each
  hand-checked against the suite; strict run in CI).
- Wave 27 hashes: e5f5e30 (installer), 44f2183 (mutation re-anchor), merge f4cdaf6.
- Process: built by the deep tier from a direct brief, not triage-exec, so no bake-off: the
  Workflow harness delivered the plan args as a string and `triage-exec` refuses a non-object.
- Deferred: (1) `triage-exec` accepting a JSON-string plan (danger zone; needs Alex's call);
  (2) codex still has its `web` tool in non-verify read-only modes; (3) `~/.codex/AGENTS.md`
  (a symlink into `~/.agents`) is unreadable in the sandbox: one error item per run, harmless;
  (4) the 2026-11-21 timeout's cause.

## Wave 27 — rubric split + backups only for local edits (branch wave27-rubric-split; 2026-10-18)

Requested by the ~/projects root session (best-practices review: always-loaded instructions short,
situational workflows as skills); Alex chose the skill, the backup design and the cleanup here.
Commits: 8f303b7 (rubric split), e5f5e30 (installer), 44f2183 (mutation re-anchor); merge f4cdaf6.
- **Rubric split**: `triage.md` (injected every main-session turn) 9,496 → 5,405 bytes, the
  always-on core: tiers, routing, delegation, Fable rule 7, danger floor, codex boundary, rule 10's
  exclusions, verification 1–7 in short form, session end, kill switch. Everything plan-time moves
  verbatim to the new `skills/triage-plan/SKILL.md` (10.4 KB, loaded on demand): bake-off
  construction, report handling (withheld, LEAK, ingest, external, needsUser, deniedGates),
  verification 6–7 in full, usage, the full tier table. Rule numbers kept (rule 7, rule 10,
  verification 4/6 are cited by triage-exec.js, README and the CLAUDE.md adapter). The three
  workflows' `whenToUse` start with "Load the triage-plan skill first.". Above the 2–3 KB target:
  the first ~4 KB cut weakened a dozen rules (worst: rule 10's PHI/boundary exclusions only in
  the skill) — restored.
- Gates for the rewrite: an independent rule-by-rule preservation audit (deep tier, fresh context;
  FIX → PASS after one round) and a codex second opinion (24 findings, all addressed). Lint:
  `triage.md` budget 9,500 → 5,500; the skill joins the model-id scan.
- **Installer** (install.sh / uninstall.sh / drift.sh): the skill installs to
  `~/.claude/skills/triage-plan/SKILL.md`, uninstall removes it (non-repo bytes to the backup dir
  as usual) and its dir only when empty, never `skills/` or another skill; drift checks it.
- **Backups only for local edits**: new `in_repo_history()` next to the backup owners. A differing
  installed file whose bytes match a committed version of the same SOURCE path on any ref is
  replaced without a backup (note printed; `--dry-run` says which case). No git, REPO_DIR not the
  top of its own work tree, or any git error → backed up as before. CLAUDE.md backups unchanged.
  Cause: every repo change used to back up the previous release (33 such files, all in git).
- Tests: roundtrip 243 → 258 (HIST1–5, NG1–2, SK1–8). Mutations 387–400 (275 re-anchored: its triage.md heading moved). Built by triage-exec
  (deep, danger); first run aborted LEAK (orchestrator edited the tree mid-bake-off; nothing
  applied); re-run: planned and codex challenger both pass, planned applied, reviewer PASS.
- Deferred: whether Claude Code re-attaches a loaded skill's body after compaction is unknown;
  the core's load line covers resumed work and session end.

## Wave 26 — harness-friction fixes A, D, G (branch wave26-harness-friction; 2026-10-18)

Source: transcript scan Aug 30–Oct 17 (1,760 tool errors) by the ~/projects root session;
Alex approved A, D, G there. Commit: c05b835 (PR #38, merge 0c3360d).
- **A — gate denials and sleep-polls (`workflows/triage-exec.js`)**: the check-gate prompt
  now runs the command in one Bash call with `timeout: 600000`; a backgrounded command is
  waited on with a bounded `grep -q '^CHECKRC '` loop (never `sleep N; cmd`: 68 of 82
  sleep-poll blocks followed a backgrounding); a denied command is relayed verbatim. New
  `gateDenied()` (next to the verdict parsers): `runGate()` no longer retries a gate whose
  reply is an auto-mode or built-in-safety-check DENIAL (14 seen: scratchpad scripts as
  `checks`, whose retry then drew [Auto-Mode Bypass]); it is reported `pass: null`,
  `incomplete`, named in the new `report.deniedGates`, and logged as needing the user. A
  classifier OUTAGE ("gave no verdict") does not match and keeps its one retry; the regex is
  narrower than the proposal (`auto mode classifier` alone matched the outage text).
- **D — checks guidance (`triage.md` rule 1, README › Workflow arguments › checks)**: checks
  are inline commands or repo-tracked targets, never scratchpad scripts (the classifier sees
  only the command). README also: `bash -c '…'` for small inline bodies (a heredoc breaks the
  `{ cmd ; }` wrapper), the denial behaviour and the gate's wait loop. triage.md 9,394 → 9,496
  bytes (budget 9,500; hook `--check` 9,637 of 10,000).
- **G — `agents/triage-external.md` step 4**: the prompt file is filled with
  `cat > <path> <<'TRIAGE_PROMPT_EOF'`, not the Write tool (22 Write-before-Read errors on
  the mktemp-created file).
- Tests: workflow-scenarios 452 → 462 (S6b: safety-check and classifier denials tried once,
  INCOMPLETE, `deniedGates`; an outage retried; check output quoting the words still counts).
  Mutation 386 (denied gate retried) added; strict mutate runs in CI.
- Deferred: whether a repo-tracked script on its own avoids the classifier denial is
  unverified (the scan saw only scratchpad scripts denied).

## Wave 25 — agy + migration leftovers (branch wave25-lean-leftovers; lean audit 2026-10-08, findings 5–8)

Commit: 2afd3c5 (PR #37, merge 4c8ef81). +262 / −1,347
lines (net −1,085; CHANGELOG excluded; 408 of the deletions are the legacy fixtures).
- **agy remnants (finding 5)**: `RETIRED_VENDORS` gone from triage-exec/compare/parity and
  `RETIRED_CROSS_REVIEW` from triage-exec; `agy` (and `crossReview: 'agy'|'both'`) is now refused
  by the generic unknown-vendor / crossReview checks (S30 asserts `vendor: 'agy'` at subtask and
  plan level). ext-run.sh: the `agy)` refusal arm (`--vendor agy` is now exit 2, unknown vendor,
  not exit 3) and the deprecated `AGY_BOUNDARY_CLEARED` alias are removed
  (`CODEX_BOUNDARY_CLEARED=1` is the only attestation; unset still refuses);
  `AGY_STAGE_KEEP` → `EXT_STAGE_KEEP`. The two codex wrapper agents lose their `VENDOR=agy`
  clauses. Tests: S31, ext-run V1b/V1c (+ the agy tiers fixture) and R1c removed, V1 now
  expects the usage error; C1/RV1's by-name agy checks dropped (their table rows stay as
  unknown-vendor refusals).
- **Retired-file migrations (finding 6)**: install.sh `retire_renamed()`, `retire_triage_run()`,
  the three `SHIPPED_*_SHA256` lists, `file_sha256` and the now-unused `backup_move`; the
  `Agent(triage-overflow)` allow-rule removal (install and uninstall); uninstall's
  `triage-overflow` agent and `triage-run.js` / `agy-run.sh` removal. `test/fixtures/legacy/`
  deleted; roundtrip cases L, O, V and M1d/M1e removed. `LEGACY_SUBAGENT_MODELS` /
  `sub_model_action()` untouched. Kept: uninstall's pre-Wave-9 `hooks/triage-verify.sh`,
  SubagentStop and `triage-preinstall.json` handling (not in finding 6).
- **Legacy `@triage.md` import migration (finding 7)**: `LEGACY_IMPORT_AWK` (install, uninstall,
  triage-context.sh), `has_legacy`, `rubric_fits`/`rubric_note` (they only gated the import's
  removal), the `LEGACY` preflight flag and the now-unused `planned_copy`. The hook no longer
  stays silent when CLAUDE.md has an `@triage.md` line. A fresh install is unchanged: hook
  append (`triage_hook_action`, `TRIAGE_HOOK_OWNED_JQ`), the pointer line, the outdated-pointer
  replacement, `disableAllHooks` block, the 10,000-char cap check, kill switch, subagent silence.
  triage.md's kill-switch line drops the `@triage.md` clause (9,492 → 9,394 bytes; `--check`
  9,535 of 10,000). Tests: roundtrip RUB and NORM removed; SS, OFF, PIN, FC, FALSE, BYTE and
  CRLF rebuilt on the outdated pointer line (CRLF/byte-exact coverage kept); Z4, SS10, N8's
  awk copy removed; triage-context L1–L6 removed.
- **`overflow` (finding 8)**: the plan flag, the `overflow` level/tier alias, `viaOverflow`'s
  danger arm and the report's `wantsOverflow` arm. A plan that still sets `overflow` (true or
  false) is refused by a new `bad()` line; a `level`/`tier` of `overflow` is refused as an
  unknown level. Scenarios S22–S24 and S34 removed; S25 now asserts the refusals; S28/S29 lose
  their overflow parts; S36c and S39 use `vendor: 'codex'` instead of the alias. Docs: triage.md
  (triage-external row), agents/triage-external.md, the meta `whenToUse`, README.
- Check counts (make verify): roundtrip 270 → 243 (−27), ext-run 236 → 233 (−3),
  workflow-scenarios 486 → 452 (−34), compare 397 → 395 (−2), triage-context 25 → 19 (−6);
  lint 96, usage 34, patch-check 94, stage-worktree 126, review-stage 83, parity-suite 119,
  parity-scenarios 136, parity-report 235 unchanged.
- Mutation catalog 372 → 361: retired 16, 59, 134, 176, 181, 188, 201, 207, 208, 295, 303, 305
  (their code is gone); added 385 (the `args.overflow` refusal); re-anchored 28; re-described
  177, 196 (now the CRLF pointer line), 202. Full `make mutate` not run; see the deferred list.
- Mutation testing is CI-only (Alex 2026-10-08): Cortex XDR Hash Control quarantined
  `mut-192/uninstall.sh` in a local `--only` run (prevention id f18b158c-…). `qc/mutate.sh`
  exits 2 unless `CI=true` (GitHub Actions) or `MUTATE_LOCAL=1`; AGENTS.md's gate line says so.
  The PR's CI run is the strict mutate gate.
- Deferred / not done: full strict `make mutate` locally (CI runs it);
  `parity-report.sh` `FAMILY_ORDER`/`VENDORS` still list `agy` (historical ledger lines) and
  `parity-suite.sh` still tolerates `agy` in older task files (both out of scope).
- AGENTS.md (approved by Alex): danger-zone, sync and single-owner bullets no longer name agy,
  the legacy-import migration, `retire_renamed()` or the `SHIPPED_*` lists.

## Wave 24 — Haiku 5.5 + CC 2.1.290–2.1.293 review (branch wave24-haiku55)

- Quick level and the two codex wrappers (`triage-cross-reviewer`, `triage-external`) →
  `claude-haiku-5-5` (CC 2.1.293: 1M context; `aliasHistory` haiku from 2026-10-07). Haiku 4.5
  had no thinking (model catalog `thinking: none`), so their `effort: low` was nominal; Haiku
  5.5 takes low…max (catalog default medium) and `low` now applies. Kept at low (mechanical
  work / relays). Quick ledger groups restart at n=0 (grouping is by modelId); quick has no
  bake-off challengers, so only parity runs are affected.
- triage.md: effort is raised via a subtask's or the Agent tool's `effort` (Agent `effort`
  param new in CC 2.1.292); rule 7's by-hand deep@max fallback is now settable.
- Reviewed, no change needed: hook-output `<system-reminder>` escaping (2.1.292; triage.md
  carries none), `agentType` in the `subagentStatusLine` payload (2.1.293; not used here),
  `agent.spawn` mod hook now sees workflow agents (2.1.292; deferred — a possible enforced
  Fable gate, since `permissions.ask` on Agent spawns isn't enforced under auto mode).
- Checks: MV0 expects the new quick id; counts unchanged.

## Fixture hash fix — Cortex XDR false positive (branch fixture-unique-hashes)

Cortex XDR "Hash Control" quarantined `flat/__init__.py` (15-byte `WHO = "source"\n`, sha256
fb9e02dc…) when patch-check P20f git-cloned its venv fixture, raising several "Malware"
alerts. The Python fixture bodies in `test/patch-check.sh` and `test/stage-worktree.sh` now carry
a `# triage-layer test fixture` comment, so their hashes are unique. Assertions unchanged;
check counts unchanged (patch-check 94, stage-worktree 126). Deferred: the tiny JS fixture
(`module.exports = "source"`, stage-worktree) was not flagged and is left as is.

## Wave 23 — bake-off portability (coach bug report) + rsync removal (branch wave23-bakeoff-portability)

Coach session report 2026-10-05: inline bake-offs unusable in ~/projects/coach — false LEAK from
gitignored files a live daemon writes, and staged worktrees without `.venv` (every check rc 127,
both candidates graded fail, one artefact row in the ledger).
- `.triage-leakignore` (tracked, read at the bake-off base sha): gitignore-style patterns
  excluded from the ignored-files leak fingerprint; tracked and untracked-not-ignored paths are
  never excludable; excluded count reported.
- `.triage-stage-links` (tracked, base sha): gitignored toolchain paths symlinked into
  candidate AND grading worktrees through one owner (`stage-worktree.sh link`); a harness link
  manifest keeps them out of patches; links absent during patch apply and overlay copy. STRICT:
  a toolchain that references the source repo (absolute/relative .pth, egg-link, direct_url,
  internal symlinks into the repo) is refused — it would grade the source repo's code. Known
  limits: a site-packages symlinked to an external dir; editable finder metadata via an alias
  path. Check processes run with PYTHONPATH/PYTHONHOME/PYTHONSTARTUP/NODE_PATH/PERL5LIB cleared.
- Grading: rc 126/127 is `invalid` (check environment) only when the base fails identically at
  the same first check; otherwise the candidate's fail. Graded runs keep the combined command;
  per-check runs only classify. triage-exec skips a bake-off up front ("checks need an untracked
  toolchain") when a check needs an untracked input the owner's link check does not cover.
- `parity-report.sh void --run <id> --reason <text>`: append-only void markers; report, rates,
  history and the rule drop voided runs.
- qc/mutate.sh copies with a tar pipe (pipefail, file-count check) instead of rsync — Cortex XDR
  on Alex's Mac flagged ~300 rsync copies per `make mutate`.
- Four codex cross-review rounds on the linking work; the last two findings documented as
  limits (Alex's stop point).
- Checks: patch-check 44 → 94, stage-worktree 67 → 126, review-stage 79 → 83, workflow-scenarios
  457 → 486, compare 379 → 397, parity-suite 116 → 119, parity-report 222 → 235; strict mutate
  372 killed / 0 survived (catalog 299 → 372).

## Wave 22 — deep-review fixes, Waves 16–21 (branch wave22-review-fixes)

Source: code-review-deep wf_4edf6fac-44a over 953a087..main (88 agents; GO-with-fixes; 32
confirmed) + codex review; private report in dot-agents reviews/claude-triage-layer/2026-10-05-*.
- Verdict relays fail closed: objective checks print a tagged `CHECKRC <n>` parsed in
  `assess()` (H1); the reviewer needs a positive PASS|FIX|ESCALATE (H2); crossReview needs a
  positive `CROSS-REVIEW (` header, else UNAVAILABLE (M11); external `exit 6` / no changed
  files = unavailable → Claude fallback (M2); triage-compare/triage-parity use lint-pinned
  copies of `classifyExternal()` (H4).
- Plan repo: optional `args.repo` — checks run there, briefs carry `Repository:`, WORKDIR is
  set, bake-off repo defaults to it (H3; the 2026-10-04 worktree incident).
- Bake-offs: one-command tagged dirty check (M12); any leak ≠ false or a missing compare
  result stops the whole plan (M5); Fable-family models never enter a bake-off pool (X1); repo-
  relative `files` (M3); empty/out-of-scope "passes" never ledgered (M6); run ids token-legal
  and ≤ 80 chars (M1); run-time date/model carried into the ingest result (M8); the
  model/effort mismatch guard fails closed without accounting (M7).
- Staging/installer: rename/copy sources covered by `--require-clean` (M4); a failed status
  query is never clean (L5); `repo_top` failure no longer falls through to the cwd repo (X3,
  found by a fix worker); one ignored-files fingerprint owner (M10); `sub_model_action` keeps a
  user's deliberate model change (X2); uninstall writes settings first (L4); one legacy-line
  normalisation (L10/U1); pointer line tells the session to read the rubric if it is absent
  (M9); stale locked build worktrees pruned (L3); hooks off in build worktrees (L15).
- Ledger/tooling: atomic stale-lock takeover (L6); per-session workflow attribution in
  triage-stats (L7); unsampleable levels say so instead of exploring forever (L9); lint flags
  hard-coded model ids (L11) and checks the family split against its owner (L12);
  triage-usage dedupes message ids and skips corrupt lines (L16).
- Checks: workflow-scenarios 412 → 457, roundtrip 254 → 270, compare 348 → 379,
  parity-report 204 → 222, review-stage 71 → 79, stage-worktree 54 → 67, usage 30 → 34,
  triage-context 22 → 25, parity-scenarios 125 → 136; mutations 214 → 298 ids (92 new or
  re-anchored, each killed with --only).
- Deferred: codex cross-review of the fix wave timed out (UNAVAILABLE); hooks in Desktop/IDE/
  Remote Control still unverified.

## Wave 21 — triage.md via SessionStart hook; noFable (branch wave21-triage-hook)

- triage.md trimmed 12,511 → 9,289 B (4a63148, approved): restated AGENTS.md rules → pointers;
  an independent rule-by-rule check found 15/~153 rules weakened (qualifiers, paths) — all
  restored. Label + file = 9,430 ≤ the 10,000-char hook cap (lint: `triage-context.sh --check`).
- New `scripts/triage-context.sh`: SessionStart hook delivering triage.md to the MAIN session
  only (SessionStart doesn't fire for subagents; re-injects on clear/compact). Silent on
  `triage.disabled` (new kill switch), a legacy `@triage.md` import, or `agent_id`; notice on a
  missing/oversize rubric. Saves ~3.6k input tokens per subagent spawn (measured, Haiku A/B).
- install.sh (bare): `triage_hook_action()` appends one CLAUDE_DIR-pinned command hook
  (matcher startup|resume|clear|compact; ownership = exact `TRIAGE_HOOK_OWNED_JQ`, type
  command; foreign hooks untouched), then migrates `@triage.md` → pointer line, byte-exact;
  no migration when hooks are disabled or the installed rubric fails `--check`; fails closed.
  uninstall.sh removes only that hook (parity test N8). drift reports pending migration.
- triage-exec plan flag `noFable`: no path spawns Fable (redoStep stops at deep@max →
  `report.needsUser`; runFable refuses; claude top subtasks rejected up front). Rule 7: set it
  for 7(a)/(b) material.
- Checks: roundtrip 192 → 254, workflow-scenarios 382 → 412, new triage-context 22.
  Reviewer PASS each round; codex cross-review 3 rounds on the hook (round-3 edge cases —
  managed hook policy, hand-edited hook fields, inherited TRIAGE_MD, nested imports in forks —
  accepted under the accidents-not-adversary threat model; README notes managed settings), 1
  manual round on noFable (no Fable escape; 2 reporting gaps fixed).
- Live migration: Alex runs a bare `./install.sh`, then `make verify-live` + one probe.
  Unverified: hooks in Desktop / IDE / Remote Control surfaces.

## Wave 20 — audit residue (branch wave20-audit-residue)

- `CODEX_BOUNDARY_CLEARED=1` is the boundary attestation in `scripts/ext-run.sh`;
  `AGY_BOUNDARY_CLEARED=1` stays as a deprecated alias (same refusal when neither is set). Both
  wrapper agents set the new name. ext-run 229 → 232 (R1a–R1c); new mutations for dropping
  either name.
- agy history removed from always-loaded text (triage.md vendor line, both wrapper
  descriptions); refusals stay in code.
- triage.md rule 1: Ultracode stays off — with its reason.
- builder, deep-reasoner and fable-architect get `disallowedTools: Agent` (CC 2.1.289 docs +
  binary schema); lint keeps it, with a mutation.
- Inline bake-off for this change skipped: the Haiku dirty-check relay returned `rc: null`
  ("dirty check failed") — see backlog.

## Wave 19c — Fable boundary points to one list (branch wave19c-phi-pointer)

- triage.md rule 7(a) no longer enumerates its own categories ("clinical/regulated, …"); it
  points to the adapter's Fable-excluded list, the one definition (Alex 2026-10-03: one term,
  "clinical patient data/PHI"). make verify green, counts unchanged.

## Wave 19b — /doctor prompt-audit fixes (branch wave19b-doctor-audit)

- `agents/triage-reviewer.md` body matches `reviewWanted()`/`redoStep()`: reviews any level on
  `danger`, FIX goes to a worker at the same level.
- `agents/triage-deep-reasoner.md`: ESCALATE goes to the orchestrator (deep@max first, then
  Fable where the boundary allows), not straight to Fable (earlier audit L12).
- triage.md line 5: only large reading/implementation/test/review legs go to the tiers
  (matches rules 1–2). AGENTS.md line 5: current behaviour, not wave history.
- Checks: make verify green, counts unchanged (wording only).

## Wave 19 — CC 2.1.288 review + prompt audit (branch wave19-audit)

- Builder level → `claude-sonnet-5-5` (Sonnet 5.5, CC ≥ 2.1.284; `aliasHistory` sonnet from
  2026-09-28). Builder ledger groups restart at n=0 (grouping is by modelId). Rule/resolution
  tests in `test/parity-report.sh` now read `test/fixtures/parity/levels-pinned.json`, so a
  model upgrade no longer breaks them; MV0 checks the shipped file.
- triage.md: main-loop-only header (subagents without `omitClaudeMd` load it); reviewer scope
  matches `reviewWanted()` (danger subtasks at any level, `review: 'always'`); delegation
  rules 1–2 no longer send every small task through a workflow; ext-run internals, the
  ingest-compare recipe and uninstall steps moved to scripts/README.md / README.md (absolute
  pointers); overhead figure ~25k.
- `triage-cross-reviewer` gets `omitClaudeMd: true` (thin wrapper, like triage-external).
- Workflow `whenToUse` strings cut to ≤ ~500 chars (the listing truncated them); full arg
  specs in README.md › Workflow arguments; no model ids (tiers.json owns them); triage-exec
  no longer calls bake-offs opt-in.
- Checks: parity-report 204 (unchanged count); make verify green. Inline bake-offs: s2
  (claude opus@medium challenger) and s3 (codex astra@high) both pass, planned applied.
- Deferred: `AGY_BOUNDARY_CLEARED` rename (danger-zone env var, low value); `make mutate`
  not re-run (no guard logic changed; CI runs it).

## triage-usage.sh counts workflow transcripts (branch usage-tally-workflows)

- `scripts/triage-usage.sh` tallied only `subagents/agent-*.jsonl`; agents spawned inside a
  Workflow run write to `subagents/workflows/wf_*/`, so a workflow-only session exited
  INCOMPLETE. The scan is now recursive (`find | sort`, bash-3.2 safe). A directory
  argument is still classified shallowly (named `subagents`, or direct transcripts), so a
  project dir keeps meaning "its newest session", never a sum over every session.
- Checks: usage-tally 25 → 30; mutations 174 (scan reverts to direct children) and 175
  (deep directory classifier), both killed.
- Live check of Wave 18: this change ran as a PLANNED codex subtask (gpt-6-sol@medium)
  with no hand-written attestation — `ranExternally: [s1]`, `refused`/`unavailable`
  empty. Orchestrator fixes on top of the codex patch: the project-dir regression (4.8,
  175) and a `--only 174` baseline-skip special case removed from qc/mutate.sh.

## Tuning 2026-09-27 — more codex bake-off samples, fewer challengers (branch tuning-codex-challengers)

Only 4 of 146 ledger lines came from inline bake-offs (2 of them forced); at 0.2 split over
four deep challengers, no level reaches minN by the 2026-10-26 review. Alex's call:
- `tuning.sampleRate` 0.2 → 0.5 and `challengerMix` codex 0.8/claude 0.1 → 0.9/0.1: the
  effective codex challenger rate rises 0.16 → 0.45 (OpenAI quota only); the claude one
  stays ~0.05 (was 0.04).
- Challengers concentrated: builder claude sonnet@high and deep claude sonnet@high dropped
  (not a switch anyone would make). Deep codex keeps both sol@medium and astra@high: the
  rule compares within a vendor, and astra@high (the codex incumbent) gets data only as a
  challenger.
- `test/parity-report.sh` rule/rate tests now pin a frozen tuning block
  (`test/fixtures/parity/tuning-rules.json` = the previous tuning); RT checks the shipped
  tuning. Retuning no longer breaks 15 rule tests.
- Known limit (not changed; measurement freeze): pass-rate saturation — a cheaper
  challenger needs ~17 straight passes vs opus@high (0.857) and ~73 vs astra@high (1.0).

## Wave 18 — external refusals are attested and reported (branch wave18-external-refusals)

Live failure 2026-09-27 (wf_e41e2345-ec5): both planned codex subtasks were refused by
triage-external (no boundary attestation); one refusal followed a preamble line, was
read as work and reported as "codex output failed verification".
- Auto-attest (user decision): runOn() prepends `BOUNDARY_ATTESTATION` to every
  triage-external brief; choosing `vendor: 'codex'` at plan time is the orchestrator's
  boundary decision. One constant, shared with the crossReview brief. The wrapper's own
  refusals and ext-run.sh's deny-list are unchanged.
- `classifyExternal()` (replaces `externalProducedNothing()`): the first line starting
  `EXTERNAL (` / `REFUSED:` / `UNAVAILABLE:` decides; none = `malformed` (no work).
- Reporting: escalation reason and log name kind + reason; `report.external.<vendor>`
  gains `refused[{id, reason}]` and `unavailable[{id, reason, kind}]`.
- Checks: workflow-scenarios 369 → 382; mutations 170–173.
- First live inline bake-off since Wave 16 (deep rate forced to 1): planned opus@high and
  codex gpt-6-astra@high both pass, leak false, planned applied, ledger +1 line — the
  16A grader relay works live.

## Wave 17 — review-extend deny refresh; verify/drift split (branch wave17-extend-deny-verify-split)

Closes two Wave 16 deferred items.
- Review `extend` re-asks the codex deny before any codex reviewer or adjudicator runs:
  new `review-stage.sh deny-refresh --repo --out` re-runs the snapshot's own
  `codex_denied()` queries (repo `--beneath` + each extra; `ext-run.sh deny-query` still
  owns the rule) and prints `{"codexDenied": bool}`; a missing/garbled manifest, a
  non-repo, or a missing/erroring `ext-run.sh` answers denied, and a deny writes
  `<snap>/.codex-deny`. triage-compare runs it inside the existing extend check spawn
  (no new spawn); the extend's deny = prior OR manifest OR refreshed OR relay missing
  (fail closed), with its own flag and unavailable reason.
- `make verify` = lint → test (the gate for any branch, no live-install dependence);
  new `make verify-live` = verify → drift, run after `make sync`. AGENTS.md line 3
  updated (approved).
- Checks: review-stage 61 → 71, compare-scenarios 339 → 348; mutations 166–169
  (refreshed deny ignored, relay-missing fails open, repo query not re-asked, missing
  manifest fails open).
- Note: both packets were planned on codex but the triage-external wrapper refused
  them (brief lacked a data-boundary attestation); triage-exec redid them on Claude.

## Wave 16 — deep-review fixes: bake-off/grading correctness, ledger integrity, install safety (branch wave16)

Triggered by a deep multi-agent + codex review of Waves 10–15 (2026-09-25). Threat model
decision: codex is a trusted collaborator that can err, not an adversary — the fixes below
target accidents to working trees and wrong measurements; anti-escape hardening is
deliberately out of scope. Danger floor by model family (claude opus|fable, codex
gpt-6-astra). `.claude/agent-memory` untracked from this public repo (`b8dbc9f`).

**Follow-up — mutations for 16A's covered-but-unmutated guards** (branch wave16-mutations):
ids 150–163 (the `--require-clean` apply flag, plan effort on applied results, apply
patch identity, the planned-candidate danger floor, top-claude, high-bit challenger
pick, `ranExternally`, `outOfScope`, Claude-only `selfCheckEnv`, U4 non-empty errors,
all-malformed reviewer, `cleanPath` first `/snap/`, `PATCHCHECK` and `LEAKCHECK` lines).
All 14 killed by existing assertions — no test needed strengthening; 159 (U4) is
killed only by general invariant checks, a thinner margin than the rest. Catalog 144 → 158.

**Fix — same-second install backups (16C regression, caught by Ubuntu CI on PR #21):**
`backup_path` took the first free `<stamp>-N` name, so once pruning freed an older slot a
fast same-second sync reused it and the newest backup sorted oldest and was pruned; `-N`
also sorted as text (`-10` before `-2`) and glob order followed the locale. Now a clash
takes one past the highest `-N`, and `backups_oldest_first` orders by (stamp, numeric
N) under `LC_ALL=C`. `TRIAGE_INSTALL_STAMP` (test hook) pins the stamp; roundtrip R4
(12 same-second syncs keep edit-8..edit-12) is deterministic where R2 was timing-
dependent. Mutations 164–165; roundtrip 191 → 192, catalog 158 → 160.

### 16A — bake-off / grading correctness + danger floor (`b438cb5`)

- Inline bake-offs (`triage-exec`): an empty or out-of-scope diff never counts as the
  passing choice; an applied reply needs `applied` + `plain|3way` + our patch path. An
  unknown leak state, a failed compare, or an unknown/tree-modifying apply WITHHOLDS the
  subtask (never run in place; `withheld`, incomplete). Same-repo guard (repo-mismatch).
  Apply via `stage-worktree.sh apply --require-clean`. Redo after an applied challenger
  keeps the plan's effort; a level climb drops a lower plan effort; `runFable` takes the
  step's effort. A rejected external spawn falls back to the same level on Claude.
  `weeklyPct` missing pauses (`weekly-unknown`). No Fable bake-off candidate (top is
  claude-only). High-bit challenger pick; truthful `ranExternally`; `modelFrom` in ingest;
  untruncated ingest run id (hash-suffixed when long).
- Danger floor by model family: `DANGER_FAMILIES {claude: opus|fable, codex: astra}` (+
  codex effort ≥ high) on challengers and the planned candidate; lint 6c checks
  `tiers.json` `levels.deep`/`levels.top`.
- Grading (`triage-compare`): several checks each in their own `bash -c`; `patch-check
  --summary` (one `PATCHCHECK` line, tails to files) and `leakcheck --line` (`LEAKCHECK`)
  are parsed and cross-checked (sha, patch order, status/rc); missing or garbled is
  invalid. The grader is told the Bash timeout (file + wait); `changedFiles`/`outOfScope`
  are surfaced; `selfCheckEnv` is Claude-only (recorded); a model/effort mismatch against
  ext-run's line (now with `effort=`) is invalid; a `patch-check.sh` harness fault is
  `error:"harness"`; `ignoredNew`/`gitlinks` are surfaced; only non-empty errors count.
- Staging: the leak fingerprint covers ignored paths too (bounded; `.claude/` and
  `PROJECT_MEMORY*.md` excluded — agents write them by design); `apply` reports
  `treeModified` (measured after a failed write, not assumed); `ext-run.sh` locks its
  build worktree so a parallel prune can't remove it.
- Review: hard excludes now match `**/x` against a top-level `x` and `a/**/b` against
  `a/b`, defaults case-insensitive; `extend` refuses a changed include/exclude/context/
  hard-exclude; deny carry-over asks `ext-run.sh deny-query` instead of re-deriving the
  rule (fail closed on `CODEX_DENY_REPOS` or an error); an all-malformed reviewer round is
  `unavailable`; finding paths are cut at the first `/snap/`.
- Deferred: mutations for several already-covered guards; a deny refresh before codex in
  a review `extend` (the prior snapshot's marker is trusted, not re-asked); anti-escape
  items (out of scope by the threat model above).

### 16B — parity ledger integrity (`3373f72`)

- `parity-report.sh`: every new line carries `runHash` (a hash of the canonical result plus
  the ingest options that shape it). Re-ingesting a run with the same hash appends only its
  missing observations (idempotent; recovers an interrupted multi-line ingest); a run id
  already present with a *different* hash is refused (exit 2). `ingest-compare` now
  requires `--run`; `ingest-parity` takes `--run` (default: outDir basename). Pre-runHash
  lines keep the old skip-by-run-id behaviour.
- One ledger lock (`<real ledger>.lock`, pid, stale takeover, `PARITY_LOCK_TRIES`) held by
  every writer across read-check-append and snapshot-validate-replace; `backfill-modelid`
  writes through a symlinked ledger to its target.
- Reps collapse per (run, task, config) by majority, ties excluded: `n` is the effective
  count; `observations`/`ties` are the raw counts.
- Only current configured model ids are challengers (superseded versions stay in
  `history` only); a new optional `tuning.rejected [{level, vendor, model, effort,
  until?}]` turns a would-be proposal into verdict `rejected` and frees its level from
  `explore`.
- Review revisions: an extended result, or a `--resolved` re-ingest, appends a new line at
  revision n+1; `report` reads only the latest revision per run; `superseded` is its own
  reviewer status/column.
- `ts` is stored as UTC (offsets honored, also on read); a result's own `ts` is used, a
  disagreeing `--ts` is refused; `opus[1m]`-style models are accepted; `PARITY_TODAY`
  overrides "today" for tests.
- `parity-suite.sh fingerprint` adds `ignored` (capped, shallowest first,
  `PARITY_FP_IGNORED_CAP`) and `refs` (branches/tags/stash/config/hooks), plus `guarded`
  (`false` for generator tasks); `triage-parity.js` requires and compares both, exposes
  `tasks[].guarded`, and forwards `modelFrom` on build rows.
- `triage-tiers.sh`: `tuning.rejected` validation, with one failing-input test per
  TUNING_ERRORS/ALIAS_ERRORS branch. `parity-cost.sh`: a corrupt transcript line is
  skipped and counted (`skippedLines`).
- Deferred: no-pid lock takeover (~5s) untested; mtime-based ignored-file hashing misses a
  same-second, same-size rewrite; concurrent user writes to ignored files in a source repo
  void the task.

### 16C — install/uninstall safety + documentation accuracy (`b8192e9`)

- Uninstall never destroys bytes the repo can't reproduce: an installed file is deleted
  only while byte-identical to the clone's copy; a forked `triage.md`, a tuned statusline,
  leftovers of older installs, and every `agent-memory/triage-*` dir are moved to
  `$CLAUDE_DIR/triage-uninstall-backup-<UTC>/`. The settings rewrite is computed before any
  file is touched: a `jq` failure is rc 1 with nothing changed.
- Install backups are timestamped (`<file>.bak-triage-<UTC>[-N]`, newest 5 kept per file;
  single owner `backup_path`/`prune_backups`).
- Retired files behind checksums: `retire_renamed` deletes `agy-run.sh`/
  `triage-overflow.md` only when the bytes match a shipped revision
  (`SHIPPED_AGY_RUN_SHA256`, `SHIPPED_OVERFLOW_AGENT_SHA256`), else moves them aside.
- Subagent default now comes from `config/tiers.json` (`levels.deep.claude.model`; install
  refuses without one) and its ownership is recorded: install writes
  `env.TRIAGE_LAYER_OWNS_SUBAGENT_MODEL` next to the model; upgrade/removal only while the
  value matches the marker, and a stale marker is dropped. Pre-marker values
  (`claude-opus-5`, `claude-opus-5-5`; list frozen) are upgraded, never removed by
  uninstall (it says so).
- `drift.sh` warns "settings migration pending" (warn-only) via the new read-only
  `install.sh --settings-status`.
- Failures fail: install/uninstall `jq` or write errors exit 1, never print
  `Installed.`/`Uninstalled.`; a wrong-shaped `settings.json` is refused upfront;
  `.driftignore` entries are normalized (CR/whitespace) in `install.sh` and `drift.sh`;
  `tiers-sync --root` without a value exits 2, and an unclosed frontmatter fails.
- Docs: `README.md` "Security and data flow"; `scripts/README.md` ext-run threat model;
  `triage.md` rule refs 7/7(b), `ingest-compare`/`ingest-parity` hand-offs, bake-off
  `outDir` shape, danger work restricted to Opus/Fable or `gpt-6-astra`, the second-opinion
  bar aligned with `AGENTS.md`, runtime bake-off challengers; `triage-external`
  description; the manual install/uninstall lists now point at `install.sh`; "the user" in
  shipped text.
- Deferred: `make verify` → drift against the live install (merge-base or verify-live
  split); `drift.sh`'s fork-base sha for `triage.md`; the TTL key is still owned by value
  equality; uninstall moves shipped legacy files aside rather than checksum-deleting them.

**Checks**: `make verify` green — roundtrip 191, usage 25, ext-run 229, patch-check 44,
stage-worktree 54, review-stage 61, workflow-scenarios 369, compare-scenarios 339,
parity-suite 114, parity-scenarios 125, parity-report 204; strict `make mutate` 144 killed /
0 survived (catalog 85 → 144: 91–109 16A, 110–129 16B, 130–149 16C).

## Wave 15 — model-version tracking: pinned Claude ids, modelId in the ledger, history (branch wave15-modelids)

- **Pinned ids.** Verified first (CC 2.1.282): code.claude.com/docs/en/sub-agents
  — frontmatter `model` takes "a full model ID such as `claude-opus-5-5`" (the
  binary's agent loader keeps any non-empty string), and a workflow `agent()`
  `model` is the per-invocation model of the same resolver (docs/en/workflows;
  the runtime passes `opts.model` verbatim to it). `config/tiers.json` Claude
  entries (levels, agents, tuning.challengers) are now `claude-haiku-4-5-20251001`,
  `claude-sonnet-5`, `claude-opus-5-5`, `claude-fable-5-1`; `make tiers`
  rewrote the seven agents' frontmatter; `DEFAULT_ADJUDICATORS` pins
  `claude-opus-5-5` (so the default adjudicator label is now
  `claude-deep-claude-opus-5-5-high`: extending a pre-Wave-15 review needs the
  prior panel passed explicitly — the existing refusal says so). Context: a
  pinned id no longer inherits the main loop's exact model (the family-alias
  rule); Opus 5.5, Sonnet 5 and Fable 5.1 are native 1M, so nothing is lost.
  New lint check `pinned-ids`: no bare alias where a Claude model is configured.
- **aliasHistory** in `config/tiers.json` (`{vendor: {alias: [{id, from}]}}`,
  validated by `triage-tiers.sh` ALIAS_ERRORS in the same `--bakeoff-json` pass;
  not printed): opus → claude-opus-5 from 2026-08-29 (Wave 9 made it the
  subagent default) → claude-opus-5-5 from 2026-09-22 (Wave 11 / CC 2.1.280);
  sonnet, haiku, fable → today's ids from 2026-09-23 (the ledger's first line).
- **Ledger `modelId` + `modelIdSource`** (`parity-report.sh`, `model_id` the one
  resolver): `pinned` | `observed` | `inferred-by-date`; `model` keeps what was
  configured; `[1m]` suffixes stripped. Every ingest path (compare, parity,
  review, migrate) fills them; schema stays v 1 (optional keys).
  `triage-compare.js` build candidates gain `modelFrom: candidate|runner|null`
  so a codex model read off ext-run's line is ledgered as `observed`.
  **`backfill-modelid [--dry-run]`** writes them into old lines (by line date;
  idempotent; untouched and malformed lines byte-identical; same dir + mode,
  one rename, refused if the ledger changed meanwhile). Dry run on a copy of the
  real ledger: 144 lines, 85 pinned + 69 inferred-by-date, report groups
  byte-identical before/after and n/passes identical to Wave 14's report.
- **Rule keyed by concrete id.** Groups by (level, vendor, modelId, effort)
  (old lines resolved at read time); incumbents/challengers resolved to ids (a
  tiers alias as of today), so a pinned edit OR a moved alias starts at n = 0 →
  explore. Cheapness by family token (haiku < sonnet < opus < fable; luna < sol
  < astra), so new versions rank; same family + effort = unranked. Groups gain
  `models`, `firstTs`/`lastTs`, `role`. New **`history [--json]`** view and
  `--model <id|family>` / `--since <date>` on report/history (refused on
  `rates`). The Wave 14 "alias swap doesn't reset counts" caveat is gone;
  scripts/README documents pin + upgrade (edit id → `make tiers` → verify → sync).
- **Checks**: parity-report 94 → 123 (MV0–MV9b), compare-scenarios 303 → 304
  (C8 modelFrom; RV8/RV19/C3 expectations moved to pinned ids),
  usage-tally 24 → 25 (4.3: pinned/dated/[1m] ids tally by family),
  workflow-scenarios 334 (S43 expectation → `claude-sonnet-5`), lint +1
  (pinned-ids). Mutations 87 (group by modelId), 88 (from ≤ date boundary),
  89 (family cheapness order), 90 (backfill idempotence), each KILLED;
  catalog 81 → 85.
- **Deferred**: `observed` only reaches the ledger from a direct triage-compare
  result — triage-exec's ingest mapping and triage-parity rows drop
  `modelFrom` (their codex candidates are pinned anyway); Claude runs are never
  observed (the Workflow `agent()` result carries no resolved model — would need
  transcript mining via parity-cost.sh). Two versions of one family are
  unranked, so the rule never proposes a version upgrade (a tiers edit by
  design). `install.sh` still hard-codes the `CLAUDE_CODE_SUBAGENT_MODEL`
  default (`claude-opus-5-5`) outside tiers.json. The real ledger is not
  backfilled yet (orchestrator, after review).

## Wave 14 — adaptive bake-off sampling rate; codex data boundary relaxed (branch wave14-optout)

- **14A — per-level sampling rate that never stops.** `config/tiers.json`
  `tuning.maintain = {rate: 0.05, maxWidth: 0.35}`; `tuning.sampleRate` stays
  the one explore rate (and triage-exec's fallback) — no `rates.explore`
  duplicate. `triage-tiers.sh` TUNING_ERRORS validates it: `maintain.rate` in
  (0, 1] and ≤ `sampleRate` (sampling never stops at a plateau), `maxWidth` in
  (0, 1]. `parity-report.sh` (the one owner of the rule) gains `rates [--json]`
  and `report --json .sampling` + a markdown table: per level, `none` (no
  configured challenger: rate 0), `maintain` iff for every vendor with a
  `levels` entry or configured challengers there the incumbent and every
  configured challenger have n ≥ minN, every Wilson 95% interval is ≤ maxWidth
  wide and no proposal is pending for that level × vendor (rate
  `maintain.rate`), else `explore` at `sampleRate` with a reason naming every
  gap. `--json` = `{asOf, params, levels: {<level>: {state, rate, reason}},
  rates: {<level>: rate}}`. Groups gain `wilsonUB` (one `wilsonBound()` formula,
  sign ±1). Reset on a model change is the existing grouping: counts are keyed
  by the tiers file's current (vendor, model, effort), so a new model/effort
  starts at n = 0 → explore; no separate mechanism. Only build lines count.
  `triage-exec.js`: optional `args.bakeoff.rates` (`{level: number in [0,1]}`,
  validated before any spawn — unknown level, out of range, non-number → throw);
  `bakeoffPick()` samples at `rates[level]`, else `sampleRate`; with `rates`
  given, sampled records and `not-sampled` skips carry `{rate, rateFrom:
  'rates'|'sampleRate'}`. Absent → byte-identical 13B behavior (S40–S53
  unchanged).
- **14B — codex data boundary.** Alex confirmed the codex account's training
  opt-out and ruled that COI material may go to codex. Removed
  "COI" from the refusal classes in `scripts/ext-run.sh` (header + attestation
  comment), `agents/triage-external.md` rule 2, `agents/triage-cross-reviewer.md`
  rule 1, `README.md` and `scripts/README.md`. Still excluded: clinical/BCH/PHI
  (no BAA), `clip-creator`, `.codex-deny` / `CODEX_DENY_REPOS`. The
  `AGY_BOUNDARY_CLEARED` attestation is unchanged; the Fable retention rule in
  `triage.md` is untouched.
- **Checks**: workflow-scenarios 310 → 325 (S54), parity-report 68 → 94 (RT*
  tuning.maintain schema, RA* rates: no data, settled, pending proposal, wide
  CI, n < minN alone, review lines ignored, model/effort/challenger change →
  n = 0, empty challenger lists → none, Wilson UB); other suites unchanged.
  Mutations 82–85 (rates n ≥ minN, CI width, proposal forces explore,
  triage-exec using `rates[level]`), each KILLED (`qc/mutate.sh --only`);
  #76's anchor refreshed for the new draw line; catalog 76 → 80.
- **14C — bake-offs on by default + first live run.** `triage.md` rule 10
  (and Alex's live fork, rule 9; approved 2026-09-25): every `triage-exec`
  plan carries `args.bakeoff` (config from `triage-tiers.sh --bakeoff-json`,
  rates from `parity-report.sh rates --json`) unless Alex opts out or the work
  is PHI/BCH or classifier-sensitive; review bake-offs stay opt-in. AGENTS.md
  gate counts updated (approved). First live inline bake-off (run
  `bakeoff-1`, deep rate forced to 1 for the test): a danger deep subtask —
  `externalReport()` gains `bakeoffApplied` and `report.external` appears when
  a bake-off applied an external challenger's patch. Planned claude opus@high
  and challenger codex gpt-6-astra@high both passed, leak false, planned patch
  applied, checks green; ingested as one ledger line. This exercised the nested
  `workflow('triage-compare')` live for the first time. workflow-scenarios
  325 → 334; mutation 86 (the bake-off arm of `externalInPlay`), catalog 80 → 81.
- **Deferred**: a model swapped under an unchanged claude alias (`opus`,
  `sonnet`) does not reset counts — bump the tiers entry. The planned Claude
  candidate's tokens are null in the ledger (parallel compare: Claude
  outTokens unavailable), so cost comparisons stay one-sided for inline runs.

## Wave 13 — agy retired; every codex run OS-confined and audited (uncommitted)

- **13B — inline build bake-offs in `triage-exec` (opt-in `args.bakeoff`).**
  `bakeoff = {config: <triage-tiers.sh --bakeoff-json>, seed, repo, outDir
  (outside repo), weeklyPct?}`; absent → unchanged (no bake-off fields). New
  optional subtask field `checks: string[]` (its own checks: the bake-off's
  grade; the plan checks stay the verify gate). `bakeoffPick()` owns sampling:
  eligible = own checks (or the plan's, when it is the only subtask), non-empty
  `files`, an id usable as a path/ledger token, and a `tuning.challengers` entry
  differing from the planned (vendor, model, effort); codex challengers of
  danger work must clear `codexDangerEffort()`'s floor (excluded, never
  lifted); none at `weeklyPct >= pauseAtWeeklyPct`. Deterministic: FNV-1a over
  `seed\0id\0brief` < `sampleRate`, second/third hashes pick the vendor
  (cumulative `challengerMix`, VENDORS order; empty pool → the other) and the
  entry. Sampled subtasks run first, one at a time: `git status --porcelain`
  on their files (any output or no answer → run in place), then a nested
  two-candidate `triage-compare` (planned = exactly what `runSubtask()` would
  spawn, vs the challenger; `parallel:true`, base HEAD, outDir `<outDir>/<id>`).
  `bakeoffChoice()` owns the apply: planned pass → planned; else challenger
  pass → challenger (`⚠ Bake-off fallback` log); else a failing planned diff
  that applied at the sha → planned (verify + remediation run on it); else in
  place. Applied via `stage-worktree.sh apply` (exit 6 / no answer → in place);
  the applied result joins `results` (`bakeoff:true`, the candidate's
  level/vendor/effort) so verify/assess/remediation are unchanged — an applied
  codex challenger that fails verification is redone on Claude at its level by
  `redoStep()` (no new path). A compare LEAK aborts the run (nothing applied,
  nothing else runs, `error: LEAK…`, as triage-parity does); throw / no result /
  unknown leak state → in place. Budget: each bake-off is WORK via `spawn()`
  on `RESERVE`. `report()` gains `bakeoffs` (per sampled subtask),
  `bakeoffSkipped` ({id, reason} for the rest) and `ingest`: a workflow cannot
  write files, so each graded compare returns its compact result (scores and ids
  only) plus a `file` path and a ready `parity-report.sh ingest-compare` command;
  the orchestrator writes the file and runs it (`--run <outDir basename>:<id>`,
  `--applied` only when a patch was applied). Test harness: `workflow()` mock.
- **Checks (13B)**: workflow-scenarios 228 → 310 (S40–S53). Mutations 75–81
  (pause, sample threshold, challenger fallback, LEAK abort, dirty-files guard,
  codex danger floor on challengers, bake-off fields without `args.bakeoff`),
  each KILLED by an assertion (`qc/mutate.sh --only`); catalog 69 → 76.
- **Deferred (13B)**: no live run yet (the nested `workflow()` call from
  triage-exec is exercised only by the mock); `triage.md`/README usage text and
  AGENTS.md counts (approval); a sampled subtask is graded at HEAD without
  other subtasks' changes (plans already assume independent subtasks); a Claude
  challenger's redo keeps its effort but reverts to the level agent's model;
  `external` in the report stays plan-derived (a codex challenger shows in
  `bakeoffs`, and in `returnedToClaude` only if redone); the in-place run after
  a failed bake-off is a second spend on the planned rung.
- **agy retired (Alex, 2026-09-24).** A read-only parity review on agy set its
  model-settable `BypassSandbox` flag and copied a file into a real repo. agy
  is gone from `config/tiers.json` (`levels.builder.agy`, `modes.agy`),
  `ext-run.sh` (adapter, effort-suffix handling, flags, `.agy-deny`,
  `AGY_DENY_REPOS`), `triage-tiers.sh` (column + tuning vendor) and
  `parity-suite.sh` (marker propagation; `denied` is `{codex}`). Refused by
  name everywhere: `ext-run.sh --vendor agy` → exit 3; triage-exec `vendor`,
  plan `vendor`, `crossReview: 'agy'|'both'` → `bad()`; compare/parity
  candidates and parity judges → entry-contract error. `overflow` (flag and
  alias) now means builder-level work on **codex**; overflow + `danger` still
  runs on Claude deep (an explicit `vendor:'codex'` + danger is lifted, as in
  Wave 12). `crossReview: true` = codex. The report's `overflow` mirror of
  `external.agy` is gone. Leftover `.agy-deny` markers are inert; old parity
  task files listing `agy` and historical agy ledger rows still validate.
  `AGY_BOUNDARY_CLEARED`/`AGY_STAGE_KEEP` keep their names (callers and the
  live install use them).
- **Codex OS confinement (`ext-run.sh`).** Every codex run is `cd <ws> &&
  TMPDIR=<stage>/cx/tmp sandbox-exec -f <per-run profile> <codex real path>
  exec -C <ws> --dangerously-bypass-approvals-and-sandbox …` (codex's `-s` and
  `sandbox_workspace_write.*` flags dropped: its seatbelt does not nest).
  Profile: no reads under `$HOME` but `$HOME` (literal), `~/.codex`, the
  workspace, codex's scratch dir and `--allow-read` paths; no writes under
  `$HOME`, `/private/tmp`, `/private/var/folders` or the stage but `~/.codex`,
  the workspace, the scratch dir and `/dev/null`. Tighter than the spike's
  profile in three places: the private meta dir (event stream, profile,
  hidden `.git`) is not codex-writable, the build repo + its git dir are
  denied read/write, and the stage root is write-denied (the canary target).
  Fail closed: no `sandbox-exec`, a profile that does not apply, or one that
  does not enforce (preflight canary write lands) → exit 4, codex never runs.
  All REFUSED/USAGE checks now precede the availability checks.
- **`--allow-read PATH`** (repeatable): refused when the deny check refuses it,
  when it is `$HOME` or an ancestor, or when a deny-listed repo or
  `.codex-deny` lies beneath it.
- **Command audit log**: one JSONL line per `command_execution` item —
  `{ts, runId, mode, model, cwd, command[0:500], exitCode}`, never output —
  to `${EXT_RUN_AUDIT_LOG:-~/.claude/logs/ext-run/codex-commands.jsonl}`,
  also for failed/interrupted runs; 30-day prune under a mkdir lock; an
  uncreatable log dir is exit 4.
- **Tests**: `test/ext-run.sh` rewritten around a stub codex run under the REAL
  profile (macOS): enforcement P1–P11, `--allow-read` A1–A8, audit L1–L5,
  agy refusal V1–V2; a non-confining canary-forging double on Linux (P2–P7
  SKIP there). 172 → 168 checks (agy duplicates gone). Scenarios 226 → 228,
  compare 116 → 117, parity-suite 74 → 75, parity-scenarios 100 → 101.
- **Mutations**: dropped 13/14 (agy gates), 27 (`exclude_slash_tmp`), 30
  (`crossReview 'both'`); re-anchored 16 (overflow danger guard), 24, 44; new
  56 (no sandbox-exec), 57 (`$HOME` subpath read), 58 (audit records output),
  59 (`--vendor agy` accepted). Still 54.
- Deferred: live codex run under the profile (orchestrator); the live
  `~/.claude/triage.md` fork, AGENTS.md line 4 and PROJECT_MEMORY need
  Alex-approved edits; writes outside `$HOME`/tmp dirs (e.g. `/opt/homebrew`,
  `/Users/Shared`, `/private/var/tmp`) still fall to `(allow default)`;
  `--check`/patch-check still run candidate code unsandboxed; no Linux
  confinement backend (codex is unavailable there by design).

## Wave 12 — vendor-neutral tiers: Codex alongside agy, level/vendor/role split

- **Three axes replace the 7-tier list.** **level** (`quick|builder|deep|top`,
  `top` replaces `fable` as the name; `fable` kept as the `top`+claude alias)
  describes the task, never a model; **vendor** (`claude|codex|agy`) says who
  serves it, read from `config/tiers.json`, not code; **role**
  (`implement`/`review`/`read`) is unchanged. `overflow` is no longer a tier —
  it's `builder`+`vendor:'agy'`, kept as an alias. `triage-overflow` →
  `triage-external` (any vendor, any level it serves). Rule 6: "never to
  `agy`; `codex` is allowed at any level `config/tiers.json` lists for it"
  (Alex's decision 2026-09-23, rechecked by the parity workflow); the
  data-boundary class barring Fable-retention material is unchanged.
- **`config/tiers.json`**: the single place naming a model/effort, Claude or
  external, each entry tagged `basis` (`alex <date>` / `incumbent <date>` /
  `guess`). `make tiers` syncs `agents/*.md` frontmatter to it; `test/lint.sh`
  fails on drift.
- **`scripts/agy-run.sh` → `scripts/ext-run.sh`**: adds `--vendor agy|codex`
  and `--level`; a Codex adapter (`codex exec`, non-interactive footer since
  codex auto-loads `~/.codex/AGENTS.md`); per-vendor deny (`.agy-deny` /
  `.codex-deny`, same walk-to-`$HOME` logic); `--patch-out`/`--check` for
  compare/bake-off use.
- **`workflows/triage-exec.js`**: subtask `vendor`; `codex`+`danger` allowed
  (effort floored `high`, level lifted to ≥`deep`), `agy` never takes
  `danger`; external `UNAVAILABLE` falls back to Claude at the same level,
  logged; failed checks/`ESCALATE:` still climb only the Claude ladder —
  no auto-escalation across vendors. `crossReview` gains `'agy'|'codex'|'both'`.
- **Compare / bake-off, final design (`35e546a`).** Each candidate runs in
  its own detached worktree from `scripts/stage-worktree.sh` at one resolved
  sha; the real repo is never a candidate workdir; grading is only
  `scripts/patch-check.sh`; a `leakcheck` invalidates the whole run. Why: the
  first live run leaked — the external wrapper dropped `--patch-out`, so a
  codex patch applied to the real tree (reverted), and `isolation:'worktree'`
  was based on `main`, not the branch head.
- **Installer fork fix**: a bare `install.sh` used to clobber a
  `.driftignore`-listed personal fork after the first install; `is_ignored`
  is now checked in every mode whenever the installed copy already exists.
- **Parity machinery (`037f3e1`, `6cc7c86`, `2469dea`).**
  `scripts/parity-suite.sh` (task format/validation, `materialize`,
  `verify-task`, `score-review`), `scripts/parity-cost.sh` (Claude spend per
  candidate from a transcript dir), `workflows/triage-parity.js` (climbs a
  private task suite band-by-band, build tasks graded by a nested
  `triage-compare`, review tasks by seeded-defect recall/precision, rubric
  tasks by two blind judges; adaptive stop; proposes but never writes
  `tiers.json`). `materialize` builds each task repo as one root commit from
  `git archive` rather than a clone — a clone-based version leaked replayed
  fixes via git history, caught in review. Review tasks route external
  candidates through read mode with their own model/effort, not the
  review-mode default (`6cc7c86`).
  Private 17-task suite at `~/.agents/parity` (kept private because it lives
  alongside private grant-forge material). Two pilot runs, 9 candidates
  (`wf_fa44f0b0-a5e` bands 1–2, `wf_c5a32cce-ae6` bands 3–4): the suite
  saturates above the quick tier (only 4/17 tasks discriminate, n=1);
  `luna-low` beats `haiku-low`; `codex sol-medium` passed every graded task.
  The auto-proposal (sonnet at deep/top, luna at codex top) was **not**
  adopted; only `tiers.json`'s `basis` field was updated (`2469dea`) to
  record the pilot as evidence, not a tier change.
- **Boundary markers added outside this repo**: `.agy-deny` in
  one confidential local project (cleared for Claude + Codex only);
  `.agy-deny`+`.codex-deny` on one PHI-adjacent local corpus.
- **Cross-vendor review before merge** (codex + agy on the danger-zone diff,
  via `ext-run.sh`; two agy claims were false positives): fixed `leak:null`
  accepted as graded, overlay-copy failure graded without hidden tests,
  inherited `GIT_DIR`/`GIT_WORK_TREE` redirecting staging, symlinked inputs
  bypassing deny, space-containing deny sources, trailing-option parse loop,
  `--3way` conflict markers left on exit 6, the worktree `.git` pointer visible
  to the external CLI (now hidden during the run), `$HOME` marker unchecked,
  watchdog orphaning grandchildren, and fixed `/tmp/ext-*` files racing between
  parallel candidates (this may have mis-marked some parity candidates
  `unavailable`; grades were unaffected). Known limitation, documented: grading
  runs candidate code unsandboxed (confined to a disposable worktree).
- **Checks**: roundtrip 153, usage-tally 24, ext-run 172, patch-check 25,
  stage-worktree 34, workflow-scenarios 226, compare-scenarios 116,
  parity-suite 74, parity-scenarios 104 (928 total); `qc/mutate.sh` 23 → 50.
- **Deferred**: suite v2 (harder band-4 tasks, reps ≥ 3, a minimum-n/margin
  gate before adopting a proposal); codex review JSON invalid on
  `syn-r-seeded` (likely strict-schema quirks); codex read/verify-mode model
  in `config/tiers.json` still `guess`; live end-to-end `triage-exec` codex
  routing (only compare/parity have exercised it live); the reverse direction
  (Codex orchestrating); Wave 13 inline bake-offs on real work (decided 2026-09-24: 1-in-5 sampling, ~80% codex challengers, challenger fallback, tracked ledger); `triage-reviewer`'s zero recorded uses; the usage-
  guard weekly reading looked stale all session.

## Wave 11 — Opus 5.5 as orchestrator; effort retune; deep@max before Fable

Uncommitted at time of writing (branch `wave11-opus55`).

- **Orchestrator recommendation: Opus 5.5** (`claude-opus-5-5`, launched
  2026-09-22): Anthropic places it at Fable 5.1's level on most work, ahead on
  Terminal-Bench 4.0 / GDPval-AA / OSWorld 2.0, at $4/$20 vs $10/$50, with no
  30-day retention requirement. `triage.md` drops "most expensive tier"
  framing: on the deep tier's own model, delegation buys context isolation and
  parallelism, not capability; one module may be read inline to plan.
- **Subagent default `claude-opus-5` → `claude-opus-5-5`.** `install.sh`
  upgrades a value equal to a previous installer default
  (`LEGACY_SUBAGENT_MODELS`); any other user value is left alone.
  `uninstall.sh` removes current or legacy defaults; roundtrip N8 asserts the
  two scripts' lists match (they can't share a sourced file: shellcheck runs
  without `-x`).
- **Effort retune for Opus 5.5** (thinks more per level than Opus 5; its
  `medium` beats Opus 5 `high`): `triage-deep-reasoner` xhigh → high,
  `triage-reviewer` high → medium. Rubric now says effort is raised via the
  `triage-exec` subtask `effort` field — the Agent tool has no effort knob and
  brief prose doesn't change it.
- **`triage-exec`: one deep@`max` attempt before any Fable escalation.**
  `redoStep()` owns the decision; a deep subtask below `max` that escalates is
  re-run at `max` (`owesFable`) and reaches Fable only if that fails too. A plan
  with `effort:'max'` goes straight to Fable. Every Fable spawn now goes through
  `runFable()` (⚠ print + unavailable fallback) — remediation-round Fable
  spawns previously printed nothing and had no fallback. Fable unavailable
  after deep@max → no duplicate deep@max, recorded `fable->none`, failed loudly.
- **Rule 6 rewritten**: Fable 5.1 and Opus 5.5 both run a cyber classifier;
  Opus 5.5 adds bio and `reasoning_extraction`. No tier is classifier-free — on
  a refusal, rephrase or surface it rather than re-sending up the ladder.
- **Checks**: roundtrip 114 → 123, workflow-scenarios 128 → 153 (266 → 300,
  plus agy-run 64 unchanged); mutations 18 → 23 (19–21 legacy-model upgrade /
  uninstall, 22–23 deep@max step; 17 re-anchored).
- **Deferred**: a plan's explicit `effort` passes through to escalated tiers
  (a deep@high subtask reaches Fable at `high`); prompt-audit findings not
  applied (worker `ESCALATE:` not parsed by `assess()` when checks exist and no
  reviewer runs; workers still hold the Agent tool; check-runner 1–3-sentence
  vs quote-40-lines contract); Max weekly-quota weighting of Opus 5.5 vs Fable
  unconfirmed; builder-tier Sonnet 5 vs Opus 5.5@low A/B; revisit tiers when
  Sonnet 5.5 / Haiku 5.5 ship.

## Wave 10 — agy tiers: overflow build worker + five read-only cross-vendor modes

`e399233`, `7c2baac`

- **Wave 9 follow-ups** (`e399233`): Fable 5.1 strings, a node-26 lint check,
  a prompt-cache statusline segment (`scripts/triage-cache-segment.sh`),
  `omitClaudeMd` on `triage-quick-task`, and a rule-4 note on
  `CLAUDE_CODE_WORKFLOW_MAX_CONCURRENT_AGENTS` for fan-out.
- **`scripts/agy-run.sh` is the single owner of every Antigravity CLI
  invocation.** Modes: `review|read|verify|critique|fuzz|build`, each pinned
  to an explicit Gemini model — no mode ever falls back to a default model.
  Success requires exit code 0 **and** empty `denied_actions` **and** a
  non-empty response; agy reports `SUCCESS` with empty output when tools are
  auto-denied or on timeout, so exit-code-only checks would have passed on
  nothing.
- **Deny-list by repo-name component** (`engram`, `clip-creator`) plus a
  `.agy-deny` marker file and an `AGY_BOUNDARY_CLEARED=1` attestation the
  caller must set. The list is default-allow: anything not on it runs unless
  marked.
- **Deny-list narrowed to `clip-creator` alone (2026-09-15).** `engram` came
  off the list: its content already lives on Google Drive, so routing it to agy
  adds no exposure. Mechanism unchanged (component match + `.agy-deny` marker +
  `AGY_BOUNDARY_CLEARED=1`); `test/agy-run.sh` grows an explicit R3b regression
  check that a path under `engram` is no longer refused (63 → 64 checks).
- **`build` mode stages in a disposable git worktree** and applies the result
  back as a patch; exit 6 means the patch didn't apply.
- **Seventh agent: `triage-overflow`** (Haiku wrapper). `triage-cross-reviewer`
  generalised from its single review mode to all five read-only agy modes.
  Both set `omitClaudeMd`.
- **`triage-exec` overflow tier.** A plan-level `overflow: true` rewrites the
  `builder` tier only — `danger` always wins over it, unavailable falls
  sideways to `builder`, a failure escalates up to `deep`. `report().overflow`
  is derived, not separately tracked.
- **Install/uninstall/drift cover the 7th agent and script**, plus a new
  warning when `CLAUDE_CODE_SUBAGENT_MODEL_FORCE` is set (agy modes pin their
  own model per-call; a global force would silently fight that). Rubric and
  README updated; lint count 7.
- **Checks: 214 → 266** (roundtrip 114 + usage-tally 24 + workflow-scenarios
  128) plus a new standalone 63-check `test/agy-run.sh` suite that prints its
  own summary. Verified against Claude Code 2.1.272.
- **Mutation catalog 11 → 12** at `e399233`; the count after this wave's
  mutation packet lands is **12 → 18 (see `qc/mutate.sh`)**.
- Deferred, honestly: no cron/unattended agy (OAuth persistence is flaky under
  cron); no runtime quota polling inside the workflow (overflow is a
  plan-time call only); agy-side allow-rules instead of
  `--dangerously-skip-permissions` (would mean owning another vendor's config
  — revisit if agy grows a `--permissions-file`); `fuzz` mode has no
  `triage-exec` wiring yet; `read` mode ships but isn't recommended — agy
  loops on `run_command` for single-file reads (revisit if a `--workspace`
  flag lands); vendor spend is not added to `scripts/triage-usage.sh` (its
  contract is Claude transcripts only; per-run count is relayed on stderr
  instead); `--add-dir` is never caller-supplied; the deny-list is
  default-allow (drop `.agy-deny` into repos not consciously cleared); agy
  persists plan/walkthrough artifacts under
  `~/.gemini/antigravity-cli/brain/`, outside the workspace.

## Wave 9 — `triage-run` → `triage-exec`: the plan comes in, only execution goes out

`0c7c396`

- **Classification moved to the orchestrator.** The main loop is now a frontier
  model that already holds the task context and is the best classifier in the
  system, so spending a spawn on a classify agent was pure waste.
  `workflows/triage-run.js` → `workflows/triage-exec.js`: the classify agent and
  its `PLAN_SCHEMA` are deleted, the `Classify` phase is gone, and the workflow
  is a pure executor for a plan handed in via `args`.
- **Entry contract, validated in plain JS before any spawn**:
  `{subtasks:[{id?, brief, tier, files?, acceptance, danger?, effort?}],
  checks?: string[], review?: auto|always|never, crossReview?: boolean}`.
  Malformed args throw with the expected shape in the message — never a
  half-executed, billed run. Missing ids are assigned positionally.
- **`danger` is now enforced, not merely suggested.** A `danger: true` subtask
  planned onto `quick`/`builder` is upgraded to `deep` in JS and logged; before,
  the rule lived only in the classify prompt, where a mis-classification could
  silently route correctness-critical work to Sonnet.
- **Per-command objective gates.** `checks` is a list, one quick-task gate per
  command, so a FAIL is attributable to the command that produced it and the
  return value carries `{cmd, pass}` per check. `effort` is passed through to
  `agent()`, and every `agent()` call sets `agentType` (an omitted one would
  inherit the orchestrator's model — the most expensive possible worker).
- **Optional cross-vendor stage.** `crossReview: true` runs
  `triage-cross-reviewer` with the data-boundary-cleared brief; findings are
  logged and returned but deliberately never reach `assess()`, remediation, or
  the verdict. Closes the wave-7 deferred item ("the workflow does NOT route to
  the new tier").
- **The return value is a distillate** — `{subtasks:[{id,tier,status,attempts}],
  checks:[{cmd,pass}], review, crossReview?, escalations, …}`. Worker prose no
  longer enters the orchestrator's context, which is the point of delegating.
- **Reused unchanged** (single owners preserved): `TIER_AGENT`, `spawn()` as the
  one budget gate, the Fable→deep@`max` availability fallback, `assess()` as the
  one verdict parser, file-attribution remediation, one-tier-up escalation,
  `RESERVE`.
- **Installer slimmed to what the layer actually needs.** `install.sh` no longer
  writes `model`, `effortLevel`, or `statusLine` — your orchestrator and your
  statusline are yours. The preinstall snapshot and its restore are gone with
  them (nothing is overwritten, so there is nothing to restore); `statusline.sh`
  is still copied but unwired, and the installer prints the exact JSON to wire
  it. It now sets `env.CLAUDE_CODE_SUBAGENT_MODEL` and `subagentPromptCacheTtl`
  **only when unset**, and `uninstall.sh` removes them **only while they still
  hold the values we wrote**.
- **Legacy retirement.** Install removes a superseded
  `~/.claude/workflows/triage-run.js` when its SHA-256 matches one of the seven
  revisions this repo shipped (`SHIPPED_TRIAGE_RUN_SHA256` in `install.sh`,
  fixture at `test/fixtures/legacy/triage-run.js`); a copy you edited is kept
  with a note rather than silently deleted.
- **Rubric (`triage.md`)** ported to the new flow: scout-minimally/plan-inline,
  reading legs never run in the main loop, the `CLAUDE_CODE_SUBAGENT_MODEL`
  default, Fable's two hard exclusions (retention-constrained material and
  security work), `crossReview` on `triage-exec`, and an on-request-only usage
  line. The per-escalation post-mortem rule was dropped with the classify stage.
- **Checks: 140 → 214** — roundtrip 70 → 88 (new case K: user-set settings keys
  survive install *and* uninstall; new case L: legacy-workflow retirement, both
  branches; the `model`/`effortLevel`/`statusLine` assertions inverted from
  "installed value" to "never touched"; `H3` removed with the obsolete
  `< 2.1.187` classify-loop warning), scenarios 46 → 102 (entry-contract
  validation ×15, id assignment, effort passthrough, `agentType` always set,
  review modes, ungated-run INCOMPLETE, danger upgrade, multi-check attribution,
  Fable fallback, cross-review, distillate). usage-tally unchanged at 24.
- **Mutation catalog 10 → 11**, all killed: #7 re-anchored onto `assess()`'s
  `incomplete` tri-state (its old anchor died with the per-type verification
  shape), #11 added for the new args-validation guard (`bad()` made a no-op).
- Deferred, honestly: `test/fixtures/legacy/triage-run.js` is a 20 KB byte-copy
  kept only so case L can run from the mutation harness's `.git`-less repo copy
  — a checksum-only fixture would be smaller but would no longer prove the real
  file's bytes hash to a listed value. `install.sh`/`uninstall.sh`/`roundtrip.sh`
  still contain the string `triage-run` by necessity: the migration path has to
  name the file it retires.

## Wave 8 — routing-rubric refinements (builder/deep tie-breaker, per-project danger zones, quiet empty tally)

- **Rule 1 (triage.md)**: explicit builder/deep tie-breaker at the boundary
  where mis-routes concentrate — cause known AND spec written → `triage-builder`;
  either missing → `triage-deep-reasoner`.
- **Rule 6 (triage.md)**: the danger-zone enumeration now also honors any
  correctness-critical files the *project's own* CLAUDE.md/AGENTS.md names — this
  rubric loads globally, but each repo declares its own danger zone.
- **Usage tally (triage.md)**: suppress the usage line entirely when no
  subagents ran (an all-zeros tally is noise).
- **Checks**: docs-only, no executable surface changed. Check total unchanged at
  140 (0 assertions touched); `make mutate` 10/10 killed. Ported from the
  maintainer's personal-fork optimization pass; the fork's prose compressions
  were intentionally NOT ported — the shared rubric keeps its explanatory form.

## Wave 7 — triage-cross-reviewer: cross-vendor review as a routable tier

- **New sixth tier `agents/triage-cross-reviewer.md`**: a thin Haiku·low wrapper
  that runs an external, non-Anthropic CLI reviewer (worked example: Antigravity
  CLI `agy` on an explicit Gemini model) and relays findings verbatim. Protocol:
  data-boundary guard (refuses excluded repos) → prompt file with inlined diff →
  single hardened `agy` invocation → `UNAVAILABLE`/`REFUSED` fail-loud paths →
  verbatim relay under a `CROSS-REVIEW (…)` header. Tiers are Claude Code
  subagents and external binaries can't be spawned as one — the wrapper is what
  makes cross-vendor review routable by the rubric and parallelizable.
- **Rubric**: tier-table row; verification rule 6 now routes via the tier (or
  direct invocation); usage-tally section documents that the tier's external
  spend is vendor-side and invisible to the tally (only Haiku wrapper overhead
  appears).
- **Installer/uninstaller**: worker allowlist and removal list grew to six
  (`Agent(triage-cross-reviewer)` allow rule; per-name removal).
- **Checks**: lint agent-count 5→6 (+README claim); roundtrip A7/A12 allowlist
  counts, I3 six-agent removal. Check total unchanged at 140 (assertions
  updated in place); mutation gate 10/10 killed (mutation 4's `for a in
  $AGENTS` anchor unaffected).
- Deferred, honestly: `/triage-run` (workflows/triage-run.js) does NOT route to
  the new tier — orchestrator-rubric routing only for now; wiring it into the
  workflow classifier needs workflow-scenario coverage and is parked until
  usage justifies it. No mutation for the agent file itself (prose, no
  executable surface — gate sized to the bug surface).

## Wave 6 — agent-agnostic instructions, cross-vendor review, orchestrator-model generalization

- **AGENTS.md is now the canonical working-rules file**; `CLAUDE.md` is a
  one-line `@AGENTS.md` import wrapper (Claude Code's documented import
  syntax) reserved for Claude-specific additions. Content unchanged — this
  makes the repo's rules readable by any AGENTS.md-aware agent (Antigravity
  CLI, Codex, Cursor, Copilot, VS Code ≥1.104).
- **Verification rule 6 (triage.md): optional cross-vendor second opinion**
  on danger-zone diffs via an external CLI agent (worked example: Google's
  Antigravity CLI with an explicit Gemini model), with the non-TTY stdout
  workaround, signal-not-verdict framing, and a data-boundary warning.
- **Orchestrator line generalized (triage.md + README diagram)**: the rubric
  no longer asserts the main loop is Opus-class — the session model varies
  with `/model`, and self-handling hard reasoning is gated on outranking the
  deep tier. Previously, a user who switched to a cheaper session model
  inherited an inverted rule licensing under-class self-handling.
- Test-count delta: none (docs/rubric only; 140 checks remain green).
- Deferred: no mutation for the new rubric text (prose, no executable
  surface); native AGENTS.md support in Claude Code (upstream issue #34235)
  would make the wrapper optional.

## Wave 5 — strict mutation CI, routing stats, budget-aware /triage-run, escalation post-mortems

- **Mutation gate strict + in CI**: covering tests added for both wave-4
  survivors — round-trip Case I (a user-authored `agents/triage-mine.md`
  survives uninstall) and Case J (drift.sh: clean sandbox exits 0; a deleted
  installed file yields `MISSING (not installed)` + non-zero). Sweep is now
  **10 killed / 0 survivors / 0 errors**; `make mutate` runs `--strict` (any
  future surviving mutant fails the build) and is a CI step on both OSes.
- **`scripts/triage-stats.sh`** — cross-session routing stats (per-tier
  spawns/sessions/total/median peak-context tokens, ISO-week rollups;
  `--project` / `--all` / `--weeks`). Evidence-based design choices: week
  bucketing uses the embedded UTC `.timestamp` on transcript lines (present
  300/300 sampled; mtime rejected as copy/rsync-mutable and disagreed with
  embedded time by hours), and the escalation stat ships as an explicitly
  labelled LOWER BOUND after sampling showed escalations are not recorded on
  disk (only ~24% of 3,121 sampled subagents carry any description; escalation
  markers ≈ 0). Fail-loud INCOMPLETE scoping; unreadable sessions counted and
  reported, never dropped. Installed/uninstalled/drift-checked like the usage
  script.
- **Budget-aware `/triage-run`** — wires the Workflow DSL `budget` global.
  One tuned constant (`RESERVE = 60_000`, sized from real gate costs in the
  usage tally) floors WORK spawns (Execute + remediation) so verification
  always has room — work is skipped before verification, since an unverified
  result is worse than a smaller verified one. `spawn()` is the single owner
  of the budget decision; the DSL's hard-ceiling throw is caught and recorded
  as a skip (partial results preserved). No silent caps: every skip is logged
  and returned in `budget.skipped`; all-skipped returns an explicit error.
  With no budget set the control flow is unchanged (proven by short-circuit
  analysis + scenario S9). Scenario suite 28 → 46 assertions.
- **Escalation post-mortems (rubric)** — informed directly by the stats
  investigation: since escalations are unrecoverable from transcripts, the
  escalation protocol now instructs the orchestrator to append a dated
  one-line post-mortem to the failing tier's `.claude/agent-memory/<agent>/
  MEMORY.md` at escalation time, and to consult it when briefing that tier.
  Rubric-only by necessity: workflows have no filesystem access, and the
  on-disk record doesn't exist — the orchestrator is the only writer.
- Check count: **113 → 138** (68 round-trip + 24 usage-tally + 46 scenario),
  plus the strict 10-mutation sweep in CI.

## Wave 4 — mutation gate, usage-tally tests, statusline spend, installer dry-run/files-only/version-warn

Four parallel builder workstreams, orchestrator-verified and integrated.

- **`qc/mutate.sh` + `make mutate`** — automated tests-with-teeth gate: 10
  cataloged mutations, each applied to a fresh temp copy of the repo (anchor-based
  matching, not line numbers; a baseline pass per suite so an already-red suite
  reports ERROR, never a false kill; a verify-applied grep so an unmatched anchor
  is ERROR, never a silent kill). Tri-state KILLED/SURVIVOR/ERROR; `--only <id>`,
  `--strict`. First sweep: **8 killed, 2 survivors, 0 errors** — the survivors
  (uninstall glob-revert; drift MISSING-branch) are real untested guards, each
  reported with a suggested covering test. `--strict` stays off in `make mutate`
  until they're covered.
- **`test/usage-tally.sh` + `test/fixtures/usage/`** (wired into `make test`) —
  24 checks over fully synthetic fixtures: peak-vs-sum-vs-last context math,
  missing meta.json degraded behavior, unknown model → `other`, and every
  distinct exit code (verified against the script's own EX_* constants).
- **`statusline.sh` subagent-spend segment** — appends ` · sub Nk` (total
  session subagent spend) via `scripts/triage-usage.sh` behind a 30-second
  cache keyed by `session_id`, using the documented `transcript_path` stdin
  field when present; any failure renders an empty segment (the existing
  degradation contract). Cold render ~0.6s, warm ~0.15s.
- **`install.sh --dry-run` / `--files-only`** (composable) — dry-run prints an
  honest per-item mutation plan (create/overwrite-with-backup/unchanged per
  file, CLAUDE.md append status, settings keys, permission rules, snapshot)
  and writes nothing; files-only copies just the installed files, skipping
  `.driftignore`-listed personal forks (`skipped (expected fork): triage.md`)
  — the primitive behind the new `make sync` target. Round-trip cases F/G/H
  added.
- **Version-compat warning** — `install.sh` parses `claude --version`
  (BSD-safe awk compare, no `sort -V`) and warns per threshold
  (2.1.172/2.1.186/2.1.187) or when unverifiable; never blocks the install.
- Check count: **64 → 113** (61 round-trip + 24 usage-tally + 28 scenario),
  plus the 10-mutation sweep. `make test` now runs all three suites.
- Live-fire integration notes: the drift gate caught the repo-ahead
  `statusline.sh` before sync (second real catch); `make sync` correctly
  skipped the personal `triage.md` fork on its first use; and a builder's
  self-verification caught a `set -e` bare-`[ ]`-as-last-statement footgun in
  `install_file` plus an exec-bit-stripping write-back in `qc/mutate.sh` that
  was producing false kills.
- Deferred: covering tests for the two mutation survivors (then flip CI to
  `--strict`); R4 routing stats; R7 budget-aware /triage-run; R8 escalation
  feedback loop.

## Wave 3.1 — tri-state verification (fail-loud INCOMPLETE) + workflow scenario tests

- `workflows/triage-run.js`: closed the wave-3 known gap — a verifier gate whose
  agent dies (`agent()` → null) is no longer a non-failing empty string on the
  single-gate paths. All gates (objective, reviewer, seam) now get ONE bounded
  retry of the *gate itself*; a second null makes the verification **INCOMPLETE**
  (tri-state PASS/FAIL/INCOMPLETE, per the grant-forge fail-loud spine): loudly
  logged, flagged on the returned `verification.incomplete`, and — deliberately —
  NOT remediated (a dead verifier says nothing about the work; re-running
  subtasks on it would be remediation without a signal). A real failure from
  whichever seam gate DID run still remediates on that gate's feedback. This
  supersedes wave 3's seam-path "null counts as FAIL" semantics.
- Added `test/workflow-scenarios.mjs` (wired into `make test`): executes the
  actual workflow body under mocked DSL globals — the previously ad-hoc,
  discarded harness is now a committed regression net. 8 scenarios / 28
  assertions covering both wave-3 features and the tri-state paths (gate
  retry-then-clean, dead-gate INCOMPLETE with no remediation on both single-gate
  paths, seam with one dead + one failing gate). Teeth proven by mutation:
  reverting the INCOMPLETE fix in the source makes S6 go RED (26/2), restore
  goes green (28/0). Check count: **36 → 64** (36 round-trip + 28 scenario).
- First real shellcheck pass (CI run 28560142799, both OSes) failed as wave 3
  predicted it might, with real findings in the test harness itself: an SC1073
  parse error (a comment line beginning with the literal word `shellcheck`,
  misread as a directive) and 13× SC2034 (3 genuinely dead captures deleted;
  10 false positives — vars consumed inside `chk`'s eval'd condition strings —
  suppressed individually with the repo's labeled-justification convention).
  All 7 `.sh` files now pass `shellcheck -S warning` with zero findings.

## Wave 3 — CI harness, drift checker, deterministic usage tally, workflow seam-checks (`9ceb599`)

Three parallel workstreams (built by tier workers per the triage rubric itself:
one builder, two deep-reasoners; orchestrator-verified and integrated), applying
the principles extracted from grant-forge (`~/.claude/coding-principles.md`):
fail-loud, one green gate, tests-with-teeth, docs-tested-against-code.

**Deterministic usage tally** (new `scripts/`):
- Added `scripts/triage-usage.sh` + `scripts/README.md`: the per-tier usage
  tally is now computed from the session's on-disk subagent transcripts
  (`~/.claude/projects/<slug>/<session-id>/subagents/agent-*.jsonl` + their
  `.meta.json`), not recalled by the orchestrator from memory. Sums each
  subagent's peak context (`max over turns of input + cache_creation +
  cache_read`) per model family — the same figure Claude Code displays
  per subagent; validated against two known runs (64,917 ≈ the observed
  ~66k Fable review; 98,443 ≈ the observed ~98k Opus extraction). Counts
  only — never message content. Fail-loud: missing subagents dir →
  `INCOMPLETE` (exit 5), unreadable/empty input → distinct non-zero exits,
  never silent zeros. Known limit (documented): peak-context under-weights
  output-heavy runs; cumulative output is shown in `-v`.
- `install.sh`/`uninstall.sh`/`drift.sh` wire the script in as an installed
  file (`~/.claude/scripts/triage-usage.sh`); `triage.md` § Usage tally now
  instructs the orchestrator to run it instead of recalling numbers.

**`/triage-run` workflow — seam-check enforcement + targeted remediation**:
- `PLAN_SCHEMA` gains a required per-subtask `danger` flag (correctness-critical:
  shared primitive/dispatcher, ≥3 modules, format-sensitive output). Any
  danger subtask + an available objective check → BOTH the objective check
  AND the reviewer run (rubric verification rule 4); either failing fails the
  round; a null/unrunnable gate in the seam path counts as FAIL (fail-loud).
- Remediation is now targeted: the verifier's failure text is matched against
  each subtask's declared files (path-boundary regex, basename or path-suffix);
  only implicated subtasks re-run. Attribution matching nothing → re-run ALL,
  loudly logged (no silent narrowing). Verdict parsing consolidated into a
  single owner (`assess()`); scenario-verified by executing the workflow body
  under mocked DSL globals (4 control-flow scenarios, all green).
- Known gap (deferred, tracked): the pre-existing single-gate objective/review
  paths still treat a null verifier as a non-failing empty string — a latent
  fail-silent the seam path does not share. *(Resolved in wave 3.1, above.)*

**CI harness, round-trip tests, drift checker**:
- Added `test/roundtrip.sh`: a 21+-check (currently 36) install/uninstall
  round-trip suite covering: (A) a no-trailing-newline `CLAUDE.md` plus
  pre-existing settings, install → idempotent re-install → uninstall-restore;
  (B) a fully empty `CLAUDE_DIR` round-trip (null snapshot keys deleted, no
  `"permissions": {}` residue); (C) a symlinked `settings.json` (install
  writes through the link, link survives); (D) an invalid `settings.json`
  (install aborts before any mutation, error mentions "not valid JSON");
  (E) a Fable `ask`→`deny`-converted rule still cleaned up by uninstall; plus
  two direct `statusline.sh` checks (non-numeric `used_percentage` doesn't
  crash, numeric renders `Opus · ctx 42%`). Every case runs in its own
  `mktemp -d` sandbox — never touches the real `~/.claude`. Fail-loud runner:
  `set -u`, accumulates all failures, prints `RESULT: N passed, M failed`,
  exits non-zero on any failure or a missing `jq` prerequisite.
  Test count: **0 → 36 checks** (spec baseline was a verified 21-check run
  against dc9d4c2; this implementation covers the same 5 cases + 2 statusline
  checks at finer granularity).
- Added `test/lint.sh`: `bash -n` on every `*.sh`, `node --check` on every
  `workflows/*.js`, `shellcheck --severity=warning` on every `*.sh` when
  installed (loud `SKIP:` + still-green exit locally when absent — CI always
  installs it, so CI gets the full lint), and a docs-consistency check that
  every path README.md's install / manual-install sections cite actually
  exists, and that README's "five subagent definitions" claim matches
  `ls agents/triage-*.md | wc -l`.
- Added `drift.sh` (repo root): compares the installed copies under
  `~/.claude` (or `$CLAUDE_DIR`) against the repo for the 5 agents,
  `statusline.sh`, `workflows/triage-run.js`, `scripts/triage-usage.sh`,
  and `triage.md`, printing `same` / `MISSING (not installed)` / `FORKED`
  per file. A MISSING file in an otherwise-present install counts as
  unexpected drift (fail-loud) unless listed in `.driftignore`. Honors
  `.driftignore` (added, containing `triage.md` — the user's live
  `triage.md` is a deliberate personal fork, not drift). No install at all
  → `INCOMPLETE` notice, exit 0 (so CI, which never has an install, passes).
  First real catch, same session it was built: it flagged
  `workflows/triage-run.js` as FORKED (repo ahead of the live install after
  the seam-check upgrade) and failed `make verify` until the install was
  synced.
- Added `Makefile` (`lint`, `test`, `drift`, `verify` = lint → drift → test,
  fail-fast) as the single green-gate entry point.
- Added `.github/workflows/ci.yml`: push + pull_request, macos-latest +
  ubuntu-latest matrix, installs shellcheck, checks for `jq`/`node`, runs
  `make verify`.
- Spot-checked that the round-trip suite has teeth: flipped one assertion's
  expected value (`A5`, `opus[1m]` → a wrong literal) mid-development,
  confirmed the runner reported `FAIL` + a non-zero suite exit, then
  restored the correct value and re-confirmed green. See the harness-builder
  session transcript for the RED output.
- **Deferred / known gaps** (honest list):
  - `shellcheck` was not installed on the dev machine this wave was built
    on, so the shellcheck pass itself was only exercised via `SKIP:` locally
    — it has not yet been run and eyeballed for real findings outside CI.
    First CI run on this branch is the first real shellcheck pass.
  - No mutation-sweep tool (à la grant-forge's `qc/mutation_sweep.py`) — the
    "tests have teeth" claim above is a single manual spot-check, not an
    automated mutation gate.
  - `install.sh`/`uninstall.sh` are not tested against a `settings.json`
    that already has a non-empty `permissions.deny` for unrelated rules
    (only the Fable-specific deny path in Case E is covered).
  - No test exercises `CLAUDE_DIR` pointing at a path with no write
    permission (install/uninstall's behavior there is unverified).

## Wave 2 — code-review fixes: installer safety, workflow correctness, docs

- `dc9d4c2` — Fix code-review findings: installer safety (settings.json
  validated *before* any mutation; symlinked `settings.json` written through,
  not replaced; locally-modified installed files backed up to `*.bak-triage`
  before being overwritten), workflow correctness (`triage-run.js` null/plan
  guards, Fable-unavailable fallback to `triage-deep-reasoner@max`), and docs.
- `e725975` — `triage.md`: reconcile the user's live fork with the installed
  rubric; generalize new rules (Fable-availability guard, dedup-check,
  danger-zone routing) so they apply beyond the incident that prompted them.
- These two commits are the basis the wave-3 round-trip suite was built to
  verify: a "verified 21-check round-trip suite (all green 2026-07-01
  against commit dc9d4c2)" spec — cited above — confirmed cases A–E and the
  statusline behavior all hold post-fix, before wave 3 turned that spec into
  a runnable, repo-committed test.

## Wave 1 — initial model-triage layer

- `4d37be3` — Claude Code model triage layer: 5 tiered subagent
  definitions (`triage-quick-task` / `triage-builder` / `triage-deep-reasoner`
  / `triage-fable-architect` / `triage-reviewer`), the `triage.md` routing
  rubric, escalation protocol, and verification protocol.
- `4ecf4ef` — Added per-agent project memory, the `/triage-run` workflow
  command, a (since-retired — see wave 2) `SubagentStop` hook, and a
  `ccusage`-aware statusline.
- `b242918` — Harness-enforced the triage rubric at the permissions layer
  (`ask` gate before Fable spawns, `allow` for the four cheaper worker
  spawns); retired the `SubagentStop` hook (it derailed builder/quick-task
  workers rather than reaching the orchestrator); fixed the uninstall
  restore path.
- `097d93f`, `61a0147` — Guarded for an unavailable Fable tier: `triage.md`
  and `triage-run.js` both remap to `triage-deep-reasoner` at max effort
  when a Fable spawn hard-fails (stale model registry), rather than
  silently dropping the subtask.
- No automated tests existed for this wave; verification was manual
  (install → inspect `~/.claude` → uninstall → inspect restore).
