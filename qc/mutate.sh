#!/bin/bash
# qc/mutate.sh — mutation-testing gate for the triage-layer installer/uninstaller/
# statusline/drift/workflow scripts.
#
# Implements the "tests must have teeth, proven by mutation" principle: for each
# cataloged bug (a real regression someone could reintroduce), copy the repo to a
# fresh temp dir, apply ONLY that bug to the copy, run the copy's own test suite
# against the copy, and see whether the suite notices.
#
#   suite goes RED   -> KILLED   (good: the bug is caught, the guard has teeth)
#   suite stays GREEN -> SURVIVOR (bad: an untested guard — reported loudly)
#   mutation didn't even apply, or the suite couldn't run at all -> ERROR (harness
#     failure, never silently counted as a kill)
#
# Never mutates this repo in place — every mutation is applied to a throwaway
# tar copy under a mktemp -d root, which is removed on exit.
#
# Usage:
#   qc/mutate.sh                 run the full catalog
#   qc/mutate.sh --only 7        run a single mutation id (debugging)
#   qc/mutate.sh --strict        also exit non-zero if any mutation SURVIVED
#   qc/mutate.sh --shard 2/4     run one of 4 parts (qc/mutate-shard.sh; CI runs all of them)
#   qc/mutate.sh --list          print the selected ids and exit (runs nothing)
# Runs in CI, or on a machine qc/mutate-allowed.sh clears (an unmanaged Mac).
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

STRICT=0
ONLY=""
SHARD=""
LIST=0
while [ $# -gt 0 ]; do
  case "$1" in
    --strict)
      STRICT=1
      shift
      ;;
    --only)
      ONLY="${2:-}"
      shift 2
      ;;
    --shard)
      if [ -z "${2:-}" ]; then
        echo "qc/mutate.sh: --shard needs K/N, e.g. 1/4" >&2
        exit 2
      fi
      SHARD="$2"
      shift 2
      ;;
    --list)
      LIST=1
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--strict] [--only ID] [--shard K/N] [--list]"
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

# Refused on a managed machine: its endpoint security quarantines the mutated copies.
[ "$LIST" -eq 1 ] || "$SCRIPT_DIR/mutate-allowed.sh" || exit 2

# 35 (the no-PATCH-line guard) was retired with that rule: staged worktrees made it
# moot — the grade is now the worktree diff, never a patch file a candidate wrote.
# 43 (cheapness order) moved with the proposal from triage-parity.js to
# scripts/parity-report.sh, its single owner (Wave 13) — re-anchored there.
# 13/14 (agy's denied_actions / empty-response gates), 27 (codex's
# exclude_slash_tmp flag) and 30 (crossReview 'both' spawning one) were retired
# with agy (2026-09-24): the agy adapter, codex's own sandbox flags and the
# 'both' mode are gone. 56-58 cover what replaced them: the sandbox-exec wrapper,
# the profile's $HOME read rule and the output-free audit log (59, the by-name agy
# refusal, was retired in Wave 25: agy is now just an unknown vendor).
# 60-62 cover the confinement review fixes: deny-by-default writes, the
# temp-dir read rule and the preflight's second (outside) canary.
# 63-66 cover the parity confinement fixes (Wave 13): the PARITY_ env map's
# unmapped-variable refusal, the source fingerprint on every task kind, judges
# given only patch + key, and the per-check cache isolation.
# 67-70 cover the review bake-off (Wave 13D): hard excludes applied to tracked
# paths too, adjudicators blind to provenance, disputed items never scored, and
# --input-dir refusing a symlink out of the staged tree.
# 71 covers the codex --output-schema normalization to OpenAI-strict form.
# 72-74 cover the review bake-off fixes: an extension never re-adjudicates an item a
# new finding attached to, a superseded reviewer is never scored, and every codex
# reviewer/adjudicator carries an explicit TIMEOUT for ext-run's watchdog.
# 75-81 cover the inline build bake-offs in triage-exec (Wave 13B): the weekly
# pause, the sample threshold, the challenger fallback, the LEAK abort, the
# dirty-files guard, the codex danger floor on challengers, and no bake-off fields
# when args.bakeoff is absent.
# 82-85 cover the adaptive sampling rate (Wave 14A): parity-report.sh rates' n >=
# minN condition, its CI-width condition, a pending proposal forcing explore, and
# triage-exec sampling at args.bakeoff.rates[level]. 86: report.external appears
# when a bake-off applied an external challenger's patch to an all-Claude plan.
# 87-90 cover model-version tracking (Wave 15) in parity-report.sh: grouping by
# the concrete modelId, the inferred-by-date boundary (from <= date), family-based
# cheapness (a new codex version still ranks) and backfill-modelid's idempotence.
# 21 was re-anchored in Wave 16C: uninstall no longer keeps a legacy-value list; it
# removes the subagent model only while it equals the install-written ownership marker.
# 130-149 cover install/uninstall safety (Wave 16C): uninstall backups (fork, memory,
# the leftover set), timestamped + pruned install backups, the retire checksum guard,
# the tiers.json-derived subagent default and its ownership marker, jq failures and
# settings shape, .driftignore normalization (install + drift), tiers-sync's --root
# and unclosed-frontmatter guards, drift's settings-migration warning and file list.
# 110-129 cover parity ledger integrity (Wave 16B): per-observation dedupe, the
# run-id collision refusal, UTC offsets, the one ledger lock and its stale takeover,
# backfill through a symlink, current-id challengers only, tuning.rejected, reps
# collapsed per (run, task), parity-cost skipping a corrupt line, review revisions
# (latest only, superseded status, the revision append), modelFrom through
# ingest-parity and triage-parity, the ignored/refs source fingerprint and its
# guard, and triage-tiers.sh's aliasHistory and challengerMix-sum checks.
# 91-109 cover Wave 16A (bake-off / grading correctness, danger floor): an empty
# diff never the passing choice, no out-of-scope inline apply, an unknown leak state
# withheld, the same-repo guard, a failed apply never run in place, effort on a level
# climb, an external rejection's Claude fallback, the weekly-unknown pause, the
# danger family floor; per-check bash -c, the PATCHCHECK sha cross-check, the
# model/effort mismatch, the extend scope check; the locked build worktree; the
# **/ hard-exclude variants and the fail-closed deny carry-over; apply
# --require-clean, the measured treeModified and the ignored-path fingerprint.
# 150-163 cover Wave 16A guards that shipped covered but unmutated: the bake-off
# apply's --require-clean flag, the applied result keeping the PLAN's (not the
# challenger's) effort, an apply reply counted only for the patch it named, the
# danger floor on the PLANNED candidate, top-level Claude ineligibility, the
# challenger entry from the draw's high bits, ranExternally excluding an
# unavailable planned codex run (triage-exec.js); outOfScope from changedFiles vs
# files, selfCheckEnv offered to Claude only, U4's non-empty-error rule, an
# all-malformed reviewer reported unavailable (never scored 0), cleanPath cutting
# at the FIRST /snap/ (triage-compare.js); patch-check.sh's one --summary
# PATCHCHECK line; stage-worktree.sh's one leakcheck --line LEAKCHECK line.
# 164-165 cover install.sh's backup naming under a same-second clash: a new backup
# takes one past the HIGHEST -N (never a pruned-free older name), and backups age in
# numeric -N order (-10 after -2).
# 166-169 cover the review-extend deny refresh: triage-compare.js using the re-asked
# deny (codexDeniedNow) and failing closed when the relay drops it; review-stage.sh
# deny-refresh re-asking the repo's deny query and failing closed on a missing
# manifest.
# 170-173 cover triage-exec's external no-work handling (Wave 18): the boundary
# attestation on the triage-external brief, classifyExternal() reading the FIRST
# verdict line anywhere in the reply (not only line one), the refused list in
# report().external, and the escalation reason naming the kind and reason.
# 174-175 cover workflow transcript discovery in triage-usage.sh (recursive scan; a
# directory argument is never classified by a deep search).
# 177 covers ext-run.sh's boundary attestation, CODEX_BOUNDARY_CLEARED (176, the
# deprecated AGY_BOUNDARY_CLEARED alias, was retired with it in Wave 25). 178 covers
# lint's leaf-agent check (a leaf worker losing `disallowedTools: Agent`).
# 179-188 cover the triage.md SessionStart hook (Wave 21): triage-context.sh's cap,
# kill-switch, legacy-import and agent_id guards; install appending (never replacing)
# the SessionStart array, the pointer appended once, a failed hook write never
# reaching CLAUDE.md, and --settings-status's two new lines; uninstall deleting only
# our SessionStart command. Mutation 1 was re-anchored on the pointer-line append.
# 189-201 cover the Wave 21 fix round: the CLAUDE_DIR pinned in the hook command; the
# one anchored ownership predicate (install's and uninstall's uses, and their N8
# parity); matcher coverage; disableAllHooks (no migration + the status line); CRLF
# legacy lines (install, hook); fail-closed CLAUDE.md filtering (install, uninstall);
# a jq failure never read as a hook decision; drift without a settings.json.
# 186 was retired in fix round 3: settings.json is written once, so a failed hook
# merge is the one settings-merge failure 140 covers. 202-215 cover fix round 3:
# ownership = a command hook pinned to THIS CLAUDE_DIR (install and uninstall, pin and
# .type each); all four matcher events; the rubric gate on the INSTALLED rubric (skipped,
# or asked of the repo copy); one settings write (no second write, no settings.json
# created first); a false hooks.SessionStart refused; byte-exact CLAUDE.md filtering
# (install, uninstall); the pointer naming this install's triage.md; a CLAUDE_DIR with a
# line break refused.
# 216-218 cover triage-exec's plan-level noFable (rubric rule 7 material): redoStep()
# stopping at deep@max instead of stepping onto top, runFable()'s defence-in-depth
# guard (an external top subtask coming back to Claude gets deep@max, never Fable),
# and bad() refusing a plan-time claude top subtask. 219-221 cover its reporting: a
# deep@max FIX/FAIL that owes nothing gets one marked retry (then the stop), an empty
# deep@max fallback in runFable() stops for the user, and needs-user reads INCOMPLETE.
# 343-363 cover the Wave 23 grader-linking fixes: an opt-in unreadable at the sha read
# as absent; an unreadable link manifest, a manifest bypassed (a candidate's symlink
# dropped) or a link left out of it; no bound-toolchain scan, the bound refusal lifted
# without a valid stage env, absolute PYTHONPATH entries and other keys accepted, the
# env not resolved against the worktree; link/create reading the grants at HEAD, not the
# base sha; patch-check reading a malformed link result as none, copying an overlay
# through a symlink the patch made, not exporting the stage env, ignoring --baseline-on;
# triage-compare calling 126/127 the environment's without the pristine base, an
# unknown base the candidate's fail, no --baseline-on, the candidate's checks without
# the stage env; triage-exec skipping a bound toolchain as untracked and letting a
# refused entry cover a check path. Re-anchored there: 39 / 313 (diff now unstages
# exactly the manifest's links), 48 / 66 / 337 / 338 / 340 / 341 (grade_one()), 306 /
# 310 / 319 / 320 (rev_file, tracked_in, the grants read at the sha), 322 / 323 / 326
# (the pre-flight asks `link --check`); 328 now: a FAILED link --check read as no
# links (the pre-flight no longer reads .triage-stage-links itself); 336's verify gained
# a marker and `lacks` (a grep error is never "the line is gone").
# 347-349 / 352 / 355 / 360 were retired with the stage env (.triage-stage-env): an
# environment pointing back to the source repo can never be isolated by precedence (a
# module the patch DELETED is still imported from the repo), so a bound toolchain is
# refused with no override. 364-378 cover what replaced it: the bound scan resolving
# RELATIVE .pth entries, checking symlinks inside the linked path, its bound, an
# unfinished or failed scan never read as self-contained, __editable__ finders
# scanned; patch-check running the pristine base past a failure and taking baseRc from
# THE SAME check, refusing an outdated owner's env; triage-compare grading each check
# as its own --check and pinning the failing check; triage-exec's checkPaths ignoring
# output redirections, VAR=/--opt= values and output-option values, and parseLinkCheck
# refusing an env. 309 now calls the real reader (rev_file at HEAD; it called an
# undefined head_file, which disabled the exclusions instead of re-reading them).
# Re-anchored: 66 / 338 (run_check, grade_one), 356 (base_rcs), 357 / 358 (pinned).
# 379-384 cover the third codex review (Wave 23): patch-check unsetting the source-bound
# import settings (SOURCE_BOUND_ENV, all five), the graded run as ONE combined command
# (one process group), a check-by-check rerun trusted only when it reproduces the rc;
# triage-compare's check-environment requiring the base's rcs to match up to the failing
# check, and INCONCLUSIVE never a fail. Re-anchored: 66 (run_check), 357 / 358 / 374
# (gradeOf's sameWay / baseOk / pinned).
# Wave 25 (agy + migration sweep) retired 16 (overflow's danger arm), 59 and 176 (the
# by-name agy refusal, the AGY_BOUNDARY_CLEARED alias), 134 (the retired-file checksum
# guard) and 181 / 188 / 201 / 207 / 208 / 295 / 303 / 305 (the legacy @triage.md import
# migration and its rubric gate) with the code they guarded. 385 covers the refusal of
# the removed args.overflow flag. Re-anchored: 28 (the danger guard's codex arm is now
# its first branch); 196 now guards the CRLF pointer line (has_line), 212 the outdated
# pointer's migration.
# Wave 26: 386 covers runGate's no-retry on a gate auto mode denied.
# Wave 27: 387-394 cover install.sh's backup-only-local-edits decision (in_repo_history:
# never always-committed / never-committed, the non-git and nested-copy fallbacks, the
# per-path and all-refs lookup, the SOURCE-path key, the --dry-run wording); 395-399
# the triage-plan skill (uninstall removes it, never a non-empty dir or skills/ itself;
# install places it; drift checks it). 400: lint check 7 scans the skill for model ids.
# Wave 28: 401-404 and 407 cover ext-run's read gate (a read-only run with staged input
# needs an item.completed command_execution with exit_code 0: the gate itself, the
# exit_code condition, the read-only restriction, the staged-input condition, the
# item.completed type); 405-406 the codex features.apps / features.plugins flags.
# Wave 29: 408-409 cover triage-exec's string-args diagnosis (a string plan gets the
# generic message; the invalid-JSON diagnosis loses its length and tail); 410-411
# ext-run's web search setting (off flag dropped outside verify; off flag in verify too).
# Wave 30 (agy re-added, read-only modes): 412-440 cover ext-run's agy guards — build refused
# up front (412), agy models/efforts (413 vendor_model_ok, 414 effort suffix, 440 efforts), the
# per-vendor attestation (415 codex never clears agy, 416 agy's own read, 417 agy never clears
# codex), the per-vendor deny-list (418 AGY_DENY_REPOS, 419 clip-creator, 420/421 .agy-deny at and
# beneath a path, 422 deny-query --vendor), the agy profile and run (423 no ~/.codex, 424 keychains
# read-only, 425 no /usr/bin/open, 426 isolated HOME, 427 sandbox-exec, 439 the preflight), its
# gates (428 sign-in, 429 status, 430 empty response, 431 rc, 432 no result, 433-435 the read gate),
# its audit log (436 written, 437 no tool parameter but CommandLine/Path) and the argv cap (438).
# 441: lint check 7 catches a hard-coded gemini-* id.
# Wave 31 (agy build worker): 412 (build --vendor agy refused up front) was retired with that
# refusal; 435 re-anchored to the read gate's new condition line. 448 covers --level top refused
# for agy in code, 449 the agy read gate's build-mode exemption, 450 lint 6c2 (agy never in
# triage-exec.js DANGER_FAMILIES), 451 triage-tiers.sh's agy column. 452-453: parity-report.sh
# rates counts only PLANNERS vendors (452 as gaps, 453 as planners), 454 lint 6d2 (PLANNERS equals
# triage-exec.js VENDORS), 455 triage-external.md's VENDOR=agy substitution pairs (the AGB13 seam).
# Wave 31b (agy as a triage-exec plan and cross-review vendor): 86 re-anchored to inPlay()'s
# bake-off arm, 170 to the per-vendor attestation line; 454 now names BAKEOFF_VENDORS (6d2's owner).
# 456-459 cover the entry refusals (agy above its VENDOR_CEILING level / effort, danger work off
# a DANGER_FAMILIES vendor, judged on the subtask's own vendor); 460-462 the bake-off pool (an
# agy subtask never sampled, agy never in challengerMix / challengers); 463-465 the per-vendor
# attestation (codex's for agy, both, codex's in every cross-review); 466 crossReview 'agy';
# 467 the no-work fallback never codex; 468-469 report().external keyed by vendors in play
# only (inPlay() and its plan-vendor arm); 470 lint 6d2 (BAKEOFF_VENDORS gains agy).
# Wave 31c: the wrapper's step-6 block is vendor-neutral (<ATTEST>/<VENDOR>); 455 re-anchored to
# its --vendor line, 471 the attestation map (AGB13).
# 494 the host gate (qc/mutate-allowed.sh) clears a managed or unreadable machine.
# 495-496 the CI split: mutate-shard.sh skips ids; ci.yml's matrix loses a shard.
# 472-493 Wave 32a: 472-483 agy's allow rule / --source / deny beats allow, 484-485 the
# keychain, 486-490 the CLI environment, 491-492 the step parser, 493 the cross-reviewer's
# --source; 497-500 the allow rule on the files sent (--input, --prompt-file, --schema);
# 501-505 the cross-vendor review's gaps (nested denies, links, unreadable repos, nested repos, "").
ALL_IDS="1 2 3 4 5 6 7 8 9 10 11 12 15 17 18 19 20 21 22 23 24 25 26 28 29 31 32 33 34 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 60 61 62 63 64 65 66 67 68 69 70 71 72 73 74 75 76 77 78 79 80 81 82 83 84 85 86 87 88 89 90 91 92 93 94 95 96 97 98 99 100 101 102 103 104 105 106 107 108 109 110 111 112 113 114 115 116 117 118 119 120 121 122 123 124 125 126 127 128 129 130 131 132 133 135 136 137 138 139 140 141 142 143 144 145 146 147 148 149 150 151 152 153 154 155 156 157 158 159 160 161 162 163 164 165 166 167 168 169 170 171 172 173 174 175 177 178 179 180 182 183 184 185 187 189 190 191 192 193 194 195 196 197 198 199 200 202 203 204 205 206 209 210 211 212 213 214 215 216 217 218 219 220 221 222 223 224 225 226 227 228 229 230 231 232 233 234 235 236 237 238 239 240 241 242 243 244 245 246 247 248 249 250 251 252 253 254 255 256 257 258 259 260 261 262 263 264 265 266 267 268 269 270 271 272 273 274 275 276 277 278 279 280 281 282 283 284 285 286 287 288 289 290 291 292 293 294 296 297 298 299 300 301 302 304 306 307 308 309 310 311 312 313 314 315 316 317 318 319 320 321 322 323 324 325 326 327 328 329 330 331 332 333 334 335 336 337 338 339 340 341 342 343 344 345 346 350 351 353 354 356 357 358 359 361 362 363 364 365 366 367 368 369 370 371 372 373 374 375 376 377 378 379 380 381 382 383 384 385 386 387 388 389 390 391 392 393 394 395 396 397 398 399 400 401 402 403 404 405 406 407 408 409 410 411 413 414 415 416 417 418 419 420 421 422 423 424 425 426 427 428 429 430 431 432 433 434 435 436 437 438 439 440 441 442 443 444 445 446 447 448 449 450 451 452 453 454 455 456 457 458 459 460 461 462 463 464 465 466 467 468 469 470 471 472 473 474 475 476 477 478 479 480 481 482 483 484 485 486 487 488 489 490 491 492 493 494 495 496 497 498 499 500 501 502 503 504 505"
RUN_IDS="$ALL_IDS"
if [ -n "$ONLY" ]; then
  RUN_IDS="$ONLY"
fi
if [ -n "$SHARD" ]; then
  # shellcheck disable=SC2086  # RUN_IDS is a space-separated id list
  RUN_IDS=$("$SCRIPT_DIR/mutate-shard.sh" "$SHARD" $RUN_IDS) || exit 2
  [ "$LIST" -eq 1 ] || echo "Shard $SHARD: $(wc -l <<< "$RUN_IDS" | tr -d ' ') mutations"
fi
if [ "$LIST" -eq 1 ]; then
  # shellcheck disable=SC2086
  printf '%s\n' $RUN_IDS
  exit 0
fi

WORK_ROOT=""
cleanup() {
  if [ -n "$WORK_ROOT" ] && [ -d "$WORK_ROOT" ]; then
    rm -rf "$WORK_ROOT"
  fi
}
trap cleanup EXIT

WORK_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/triage-mutate.XXXXXX") || {
  echo "ERROR: could not create a working temp dir" >&2
  exit 1
}

# -----------------------------------------------------------------------------
# Mutation catalog — data-driven. mut_file/mut_desc/mut_suite are the table;
# apply_mutation/verify_mutation switch on id for the actual edit + check.
# -----------------------------------------------------------------------------
mut_file() {
  case "$1" in
    1) echo "install.sh" ;;
    2) echo "install.sh" ;;
    3) echo "install.sh" ;;
    4) echo "uninstall.sh" ;;
    5) echo "uninstall.sh" ;;
    6) echo "statusline.sh" ;;
    7) echo "workflows/triage-exec.js" ;;
    8) echo "workflows/triage-exec.js" ;;
    9) echo "workflows/triage-exec.js" ;;
    10) echo "drift.sh" ;;
    11) echo "workflows/triage-exec.js" ;;
    12) echo "scripts/triage-cache-segment.sh" ;;
    15) echo "scripts/ext-run.sh" ;;
    17) echo "workflows/triage-exec.js" ;;
    18) echo "install.sh" ;;
    19) echo "install.sh" ;;
    20) echo "install.sh" ;;
    21) echo "uninstall.sh" ;;
    22) echo "workflows/triage-exec.js" ;;
    23) echo "workflows/triage-exec.js" ;;
    24) echo "scripts/ext-run.sh" ;;
    25) echo "scripts/ext-run.sh" ;;
    26) echo "scripts/ext-run.sh" ;;
    28) echo "workflows/triage-exec.js" ;;
    29) echo "workflows/triage-exec.js" ;;
    75|76|77|78|79|80|81|85|86) echo "workflows/triage-exec.js" ;;
    82|83|84|87|88|89|90) echo "scripts/parity-report.sh" ;;
    110|111|112|113|114|115|116|117|118|120|121|122|123) echo "scripts/parity-report.sh" ;;
    119) echo "scripts/parity-cost.sh" ;;
    124|127) echo "workflows/triage-parity.js" ;;
    125|126) echo "scripts/parity-suite.sh" ;;
    128|129) echo "scripts/triage-tiers.sh" ;;
    91|92|93|94|95|96|97|98|99) echo "workflows/triage-exec.js" ;;
    100|101|102|103) echo "workflows/triage-compare.js" ;;
    104) echo "scripts/ext-run.sh" ;;
    105|106) echo "scripts/review-stage.sh" ;;
    107|108|109) echo "scripts/stage-worktree.sh" ;;
    31) echo "workflows/triage-compare.js" ;;
    32) echo "scripts/patch-check.sh" ;;
    33) echo "install.sh" ;;
    34) echo "workflows/triage-compare.js" ;;
    36) echo "workflows/triage-compare.js" ;;
    37) echo "workflows/triage-compare.js" ;;
    38) echo "workflows/triage-compare.js" ;;
    39) echo "scripts/stage-worktree.sh" ;;
    40) echo "scripts/ext-run.sh" ;;
    41) echo "workflows/triage-parity.js" ;;
    42) echo "workflows/triage-parity.js" ;;
    43) echo "scripts/parity-report.sh" ;;
    44) echo "scripts/parity-suite.sh" ;;
    45) echo "scripts/parity-suite.sh" ;;
    46) echo "workflows/triage-parity.js" ;;
    47) echo "workflows/triage-compare.js" ;;
    48) echo "scripts/patch-check.sh" ;;
    49) echo "scripts/ext-run.sh" ;;
    50) echo "scripts/ext-run.sh" ;;
    51) echo "scripts/ext-run.sh" ;;
    52) echo "scripts/parity-report.sh" ;;
    53) echo "scripts/parity-report.sh" ;;
    54) echo "scripts/parity-report.sh" ;;
    55) echo "scripts/stage-worktree.sh" ;;
    56|57|58|60|61|62) echo "scripts/ext-run.sh" ;;
    63|66) echo "scripts/patch-check.sh" ;;
    64|65) echo "workflows/triage-parity.js" ;;
    67) echo "scripts/review-stage.sh" ;;
    68|69|72|73|74) echo "workflows/triage-compare.js" ;;
    70|71) echo "scripts/ext-run.sh" ;;
    130) echo "uninstall.sh" ;;
    131) echo "uninstall.sh" ;;
    132) echo "install.sh" ;;
    133) echo "install.sh" ;;
    135) echo "install.sh" ;;
    136) echo "install.sh" ;;
    137) echo "install.sh" ;;
    138) echo "install.sh" ;;
    139) echo "install.sh" ;;
    140) echo "install.sh" ;;
    141) echo "uninstall.sh" ;;
    142) echo "install.sh" ;;
    143) echo "scripts/tiers-sync.sh" ;;
    144) echo "scripts/tiers-sync.sh" ;;
    145) echo "install.sh" ;;
    146) echo "drift.sh" ;;
    147) echo "drift.sh" ;;
    148) echo "uninstall.sh" ;;
    149) echo "drift.sh" ;;
    150|151|152|153|154|155|156) echo "workflows/triage-exec.js" ;;
    157|158|159|160|161) echo "workflows/triage-compare.js" ;;
    162) echo "scripts/patch-check.sh" ;;
    163) echo "scripts/stage-worktree.sh" ;;
    164|165) echo "install.sh" ;;
    166|167) echo "workflows/triage-compare.js" ;;
    168|169) echo "scripts/review-stage.sh" ;;
    170|171|172|173) echo "workflows/triage-exec.js" ;;
    216|217|218|219|220|221) echo "workflows/triage-exec.js" ;;
    174) echo "scripts/triage-usage.sh" ;;
    175) echo "scripts/triage-usage.sh" ;;
    177) echo "scripts/ext-run.sh" ;;
    178) echo "agents/triage-deep-reasoner.md" ;;
    179|180|185) echo "scripts/triage-context.sh" ;;
    182|184|187) echo "install.sh" ;;
    183) echo "uninstall.sh" ;;
    189|190|193|194|195|196|197|198) echo "install.sh" ;;
    191|192|200) echo "uninstall.sh" ;;
    199) echo "drift.sh" ;;
    202|204|206|209|210|211|212|214|215) echo "install.sh" ;;
    203|205|213) echo "uninstall.sh" ;;
    222) echo "workflows/triage-exec.js" ;;
    223) echo "workflows/triage-exec.js" ;;
    224) echo "workflows/triage-exec.js" ;;
    225) echo "workflows/triage-exec.js" ;;
    226) echo "workflows/triage-exec.js" ;;
    227) echo "workflows/triage-exec.js" ;;
    228) echo "workflows/triage-exec.js" ;;
    229) echo "workflows/triage-exec.js" ;;
    230) echo "workflows/triage-exec.js" ;;
    231) echo "workflows/triage-exec.js" ;;
    232) echo "workflows/triage-exec.js" ;;
    233) echo "workflows/triage-exec.js" ;;
    234) echo "workflows/triage-exec.js" ;;
    235) echo "workflows/triage-exec.js" ;;
    236) echo "workflows/triage-exec.js" ;;
    237) echo "workflows/triage-exec.js" ;;
    238) echo "workflows/triage-exec.js" ;;
    239) echo "workflows/triage-exec.js" ;;
    240) echo "workflows/triage-exec.js" ;;
    241) echo "workflows/triage-exec.js" ;;
    242) echo "workflows/triage-exec.js" ;;
    243) echo "workflows/triage-exec.js" ;;
    244) echo "workflows/triage-exec.js" ;;
    245) echo "workflows/triage-exec.js" ;;
    246) echo "workflows/triage-compare.js" ;;
    247) echo "workflows/triage-compare.js" ;;
    248) echo "workflows/triage-compare.js" ;;
    249) echo "workflows/triage-compare.js" ;;
    250) echo "workflows/triage-compare.js" ;;
    251) echo "workflows/triage-compare.js" ;;
    252) echo "workflows/triage-compare.js" ;;
    253) echo "workflows/triage-compare.js" ;;
    254) echo "workflows/triage-compare.js" ;;
    255) echo "workflows/triage-compare.js" ;;
    256) echo "workflows/triage-compare.js" ;;
    257) echo "workflows/triage-parity.js" ;;
    258) echo "workflows/triage-parity.js" ;;
    259) echo "workflows/triage-parity.js" ;;
    260) echo "workflows/triage-parity.js" ;;
    261) echo "scripts/parity-report.sh" ;;
    262) echo "scripts/parity-report.sh" ;;
    263) echo "scripts/parity-report.sh" ;;
    264) echo "scripts/parity-report.sh" ;;
    265) echo "scripts/parity-report.sh" ;;
    266) echo "scripts/parity-report.sh" ;;
    267) echo "scripts/parity-report.sh" ;;
    268) echo "scripts/parity-report.sh" ;;
    269) echo "scripts/parity-report.sh" ;;
    270) echo "scripts/triage-stats.sh" ;;
    271) echo "scripts/triage-usage.sh" ;;
    272) echo "scripts/triage-usage.sh" ;;
    273) echo "scripts/parity-report.sh" ;;
    274) echo "workflows/triage-exec.js" ;;
    275) echo "triage.md" ;;
    276) echo "scripts/ext-run.sh" ;;
    277) echo "scripts/stage-worktree.sh" ;;
    278) echo "scripts/stage-worktree.sh" ;;
    279) echo "scripts/stage-worktree.sh" ;;
    280) echo "scripts/stage-worktree.sh" ;;
    281) echo "scripts/stage-worktree.sh" ;;
    282) echo "scripts/stage-worktree.sh" ;;
    283) echo "scripts/stage-worktree.sh" ;;
    284) echo "scripts/parity-suite.sh" ;;
    285) echo "scripts/review-stage.sh" ;;
    286) echo "scripts/review-stage.sh" ;;
    287) echo "scripts/review-stage.sh" ;;
    288) echo "scripts/review-stage.sh" ;;
    289) echo "scripts/ext-run.sh" ;;
    290) echo "scripts/ext-run.sh" ;;
    291) echo "scripts/ext-run.sh" ;;
    292) echo "scripts/ext-run.sh" ;;
    293) echo "scripts/ext-run.sh" ;;
    294) echo "scripts/ext-run.sh" ;;
    296) echo "install.sh" ;;
    297) echo "install.sh" ;;
    298) echo "uninstall.sh" ;;
    299) echo "uninstall.sh" ;;
    300) echo "uninstall.sh" ;;
    301) echo "install.sh" ;;
    302) echo "uninstall.sh" ;;
    304) echo "install.sh" ;;
    306) echo "scripts/stage-worktree.sh" ;;
    307) echo "scripts/stage-worktree.sh" ;;
    308) echo "scripts/stage-worktree.sh" ;;
    309) echo "scripts/stage-worktree.sh" ;;
    310) echo "scripts/stage-worktree.sh" ;;
    311) echo "scripts/stage-worktree.sh" ;;
    312) echo "scripts/stage-worktree.sh" ;;
    313) echo "scripts/stage-worktree.sh" ;;
    314) echo "scripts/stage-worktree.sh" ;;
    315) echo "scripts/stage-worktree.sh" ;;
    316) echo "scripts/stage-worktree.sh" ;;
    317) echo "scripts/stage-worktree.sh" ;;
    318) echo "scripts/stage-worktree.sh" ;;
    319) echo "scripts/stage-worktree.sh" ;;
    320) echo "scripts/stage-worktree.sh" ;;
    321) echo "workflows/triage-exec.js" ;;
    322) echo "workflows/triage-exec.js" ;;
    323) echo "workflows/triage-exec.js" ;;
    324) echo "workflows/triage-exec.js" ;;
    325) echo "workflows/triage-exec.js" ;;
    326) echo "workflows/triage-exec.js" ;;
    327) echo "workflows/triage-exec.js" ;;
    328) echo "workflows/triage-exec.js" ;;
    329) echo "workflows/triage-compare.js" ;;
    330) echo "workflows/triage-compare.js" ;;
    331) echo "workflows/triage-compare.js" ;;
    332) echo "scripts/parity-report.sh" ;;
    333) echo "scripts/parity-report.sh" ;;
    334) echo "scripts/parity-report.sh" ;;
    335) echo "scripts/parity-report.sh" ;;
    336) echo "scripts/parity-report.sh" ;;
    337|338|339|340|341|342) echo "scripts/patch-check.sh" ;;
    343) echo "scripts/stage-worktree.sh" ;;
    344) echo "scripts/stage-worktree.sh" ;;
    345) echo "scripts/stage-worktree.sh" ;;
    346) echo "scripts/stage-worktree.sh" ;;
    350) echo "scripts/stage-worktree.sh" ;;
    351) echo "scripts/stage-worktree.sh" ;;
    353) echo "scripts/patch-check.sh" ;;
    354) echo "scripts/patch-check.sh" ;;
    356) echo "scripts/patch-check.sh" ;;
    357) echo "workflows/triage-compare.js" ;;
    358) echo "workflows/triage-compare.js" ;;
    359) echo "workflows/triage-compare.js" ;;
    361) echo "workflows/triage-exec.js" ;;
    362) echo "workflows/triage-exec.js" ;;
    363) echo "scripts/stage-worktree.sh" ;;
    364) echo "scripts/stage-worktree.sh" ;;
    365) echo "scripts/stage-worktree.sh" ;;
    366) echo "scripts/stage-worktree.sh" ;;
    367) echo "scripts/stage-worktree.sh" ;;
    368) echo "scripts/stage-worktree.sh" ;;
    369) echo "scripts/stage-worktree.sh" ;;
    370) echo "scripts/patch-check.sh" ;;
    371) echo "scripts/patch-check.sh" ;;
    372) echo "scripts/patch-check.sh" ;;
    373) echo "workflows/triage-compare.js" ;;
    374) echo "workflows/triage-compare.js" ;;
    375) echo "workflows/triage-exec.js" ;;
    376) echo "workflows/triage-exec.js" ;;
    377) echo "workflows/triage-exec.js" ;;
    378) echo "workflows/triage-exec.js" ;;
    379) echo "scripts/patch-check.sh" ;;
    380) echo "scripts/patch-check.sh" ;;
    381) echo "scripts/patch-check.sh" ;;
    382) echo "scripts/patch-check.sh" ;;
    383) echo "workflows/triage-compare.js" ;;
    384) echo "workflows/triage-compare.js" ;;
    385) echo "workflows/triage-exec.js" ;;
    386) echo "workflows/triage-exec.js" ;;
    387) echo "install.sh" ;;
    388) echo "install.sh" ;;
    389) echo "install.sh" ;;
    390) echo "install.sh" ;;
    391) echo "install.sh" ;;
    392) echo "install.sh" ;;
    393) echo "install.sh" ;;
    394) echo "install.sh" ;;
    395) echo "uninstall.sh" ;;
    396) echo "uninstall.sh" ;;
    397) echo "uninstall.sh" ;;
    398) echo "install.sh" ;;
    399) echo "drift.sh" ;;
    400) echo "skills/triage-plan/SKILL.md" ;;
    401|402|403|404|405|406|407) echo "scripts/ext-run.sh" ;;
    408|409) echo "workflows/triage-exec.js" ;;
    410|411) echo "scripts/ext-run.sh" ;;
    413|414|415|416|417|418|419|420|421|422|423|424|425|426|427|428|429|430|431|432|433|434|435|436|437|438|439|440|441|442|443|444|445|446|447) echo "scripts/ext-run.sh" ;;
    448|449) echo "scripts/ext-run.sh" ;;
    450) echo "workflows/triage-exec.js" ;;
    451) echo "scripts/triage-tiers.sh" ;;
    452|453|454) echo "scripts/parity-report.sh" ;;
    455) echo "agents/triage-external.md" ;;
    456) echo "workflows/triage-exec.js" ;;
    457) echo "workflows/triage-exec.js" ;;
    458) echo "workflows/triage-exec.js" ;;
    459) echo "workflows/triage-exec.js" ;;
    460) echo "workflows/triage-exec.js" ;;
    461) echo "workflows/triage-exec.js" ;;
    462) echo "workflows/triage-exec.js" ;;
    463) echo "workflows/triage-exec.js" ;;
    464) echo "workflows/triage-exec.js" ;;
    465) echo "workflows/triage-exec.js" ;;
    466) echo "workflows/triage-exec.js" ;;
    467) echo "workflows/triage-exec.js" ;;
    468) echo "workflows/triage-exec.js" ;;
    469) echo "workflows/triage-exec.js" ;;
    470) echo "workflows/triage-exec.js" ;;
    471) echo "agents/triage-external.md" ;;
    472) echo "scripts/ext-run.sh" ;;
    473) echo "scripts/ext-run.sh" ;;
    474) echo "scripts/ext-run.sh" ;;
    475) echo "scripts/ext-run.sh" ;;
    476) echo "scripts/ext-run.sh" ;;
    477) echo "scripts/ext-run.sh" ;;
    478) echo "scripts/ext-run.sh" ;;
    479) echo "scripts/ext-run.sh" ;;
    480) echo "scripts/ext-run.sh" ;;
    481) echo "scripts/ext-run.sh" ;;
    482) echo "scripts/ext-run.sh" ;;
    483) echo "scripts/ext-run.sh" ;;
    484) echo "scripts/ext-run.sh" ;;
    485) echo "scripts/ext-run.sh" ;;
    486) echo "scripts/ext-run.sh" ;;
    487) echo "scripts/ext-run.sh" ;;
    488) echo "scripts/ext-run.sh" ;;
    489) echo "scripts/ext-run.sh" ;;
    490) echo "scripts/ext-run.sh" ;;
    491) echo "scripts/ext-run.sh" ;;
    492) echo "scripts/ext-run.sh" ;;
    493) echo "agents/triage-cross-reviewer.md" ;;
    494) echo "qc/mutate-allowed.sh" ;;
    495) echo "qc/mutate-shard.sh" ;;
    496) echo ".github/workflows/ci.yml" ;;
    497) echo "scripts/ext-run.sh" ;;
    498) echo "scripts/ext-run.sh" ;;
    499) echo "scripts/ext-run.sh" ;;
    500) echo "scripts/ext-run.sh" ;;
    501) echo "scripts/ext-run.sh" ;;
    502) echo "scripts/ext-run.sh" ;;
    503) echo "scripts/ext-run.sh" ;;
    504) echo "scripts/ext-run.sh" ;;
    505) echo "scripts/ext-run.sh" ;;
    *) echo "" ;;
  esac
}

mut_desc() {
  case "$1" in
    1) echo "install.sh: remove the trailing-newline guard before the CLAUDE.md pointer-line append" ;;
    2) echo "install.sh: remove the upfront 'jq empty' settings.json validation" ;;
    3) echo "install.sh: replace symlink-preserving apply_settings write with a plain mv" ;;
    4) echo "uninstall.sh: revert per-name agent removal to the triage-*.md glob" ;;
    5) echo "uninstall.sh: drop the permissions.deny Fable-rule cleanup line" ;;
    6) echo "statusline.sh: remove the non-numeric PCT case-guard" ;;
    7) echo "triage-exec.js: assess() always reports incomplete:false (a dead/absent gate passes silently)" ;;
    8) echo "triage-exec.js: remove the runGate retry (gate tried once, null returned immediately)" ;;
    9) echo "triage-exec.js: make matchedFiles() always return [] (attribution always fails)" ;;
    10) echo "drift.sh: remove UNEXPECTED_DRIFT=1 from the MISSING branch" ;;
    11) echo "triage-exec.js: make bad() a no-op (malformed plan args no longer throw before spawning)" ;;
    12) echo "triage-cache-segment.sh: revert the warm-boolean jq filter to '// empty' (jq's // swallows a literal false, so a cold cache silently renders nothing)" ;;
    15) echo "ext-run.sh: weaken the deny-list path match from path-component equality to substring (a sibling repo such as clip-creators-lab is refused too)" ;;
    17) echo "triage-exec.js: an external subtask whose CLI produced no work falls back to Claude builder instead of the SAME level" ;;
    18) echo "install.sh: neuter check_force_override (the CLAUDE_CODE_SUBAGENT_MODEL_FORCE warning never prints)" ;;
    19) echo "install.sh: neuter is_legacy_subagent_model (a previous installer default is never upgraded, dry-run never says so)" ;;
    20) echo "install.sh: the settings merge reverts to set-only-when-unset (dry-run promises an upgrade the write never makes)" ;;
    21) echo "uninstall.sh: the subagent model is removed whenever the ownership marker exists, even after the user repointed it" ;;
    22) echo "triage-exec.js: remove the deep@max rung (an ESCALATE on a below-max deep attempt goes straight to Fable)" ;;
    23) echo "triage-exec.js: runFable() always takes the deep@max fallback (Fable unavailable after a failed deep@max re-runs it)" ;;
    24) echo "ext-run.sh: a level/mode missing from tiers.json falls back to a default model instead of refusing" ;;
    25) echo "ext-run.sh: drop the codex empty-response gate (rc 0 with an empty -o final message is treated as usable output)" ;;
    26) echo "ext-run.sh: the deny check is skipped for codex (clip-creator / .codex-deny no longer refuse)" ;;
    28) echo "triage-exec.js: the codex danger effort floor is dropped (danger work runs on codex below effort high)" ;;
    29) echo "triage-exec.js: a failed external subtask is retried sideways on the same vendor instead of on Claude" ;;
    31) echo "triage-compare.js: grades a candidate from its own CHECK rc self-report instead of patch-check's result" ;;
    32) echo "patch-check.sh: cleanup_wt is a no-op (worktrees and their git bookkeeping are left behind)" ;;
    33) echo "install.sh: the .driftignore fork skip is limited to --files-only again (a bare install clobbers triage.md)" ;;
    34) echo "triage-compare.js: the outDir-under-repo entry-contract check is dropped (the staged worktrees and patches land in the real tree, which leakcheck then reports as a self-inflicted LEAK)" ;;
    36) echo "triage-compare.js: the external-candidate files requirement is dropped (a non-claude candidate runs with no files, and triage-external refuses it mid-run instead of the plan being rejected up front)" ;;
    37) echo "triage-compare.js: an external candidate gets the REAL repo as WORKDIR instead of its staged worktree (the live-run leak: ext-run applies into the real tree)" ;;
    38) echo "triage-compare.js: the leakcheck result is ignored (a candidate that wrote into the real repo is graded as if nothing happened)" ;;
    39) echo "stage-worktree.sh: diff stages only tracked files (git add -u), so new/untracked files a candidate created are silently dropped from its patch" ;;
    40) echo "ext-run.sh: drop the git-common-dir deny check (a linked worktree created outside a deny-listed repo, or an --input file in one, bypasses clip-creator and the .codex-deny markers)" ;;
    41) echo "triage-parity.js: an unavailable/denied/invalid/unresolved run is tallied as a FAIL (a flaky vendor or a deny marker drops a candidate from the climb)" ;;
    42) echo "triage-parity.js: the stop rule ignores 'consecutive' (a cleared band no longer resets the failed-band streak, so fail/pass/fail stops a candidate)" ;;
    43) echo "parity-report.sh: the cheapness order is ignored (every ranked challenger is judged by the cheaper rule, so a pricier one below the margin is proposed on its Wilson bound)" ;;
    44) echo "parity-suite.sh: materialize skips deny-marker propagation (a clone of a .codex-deny source is handed to codex, because ext-run no longer sees the source)" ;;
    45) echo "parity-suite.sh: materialize keeps source history/refs reachable (the post-commit ref-deletion loop is skipped, so a generator source's own commits — and any other branch — stay in the materialized repo, defeating the no-history guarantee)" ;;
    46) echo "triage-parity.js: an external review candidate omits its MODEL line (the read-mode spawn falls back to triage-cross-reviewer's mode default model instead of the candidate's own, silently reintroducing the wrong-model bug for a candidate with an explicit model)" ;;
    47) echo "triage-compare.js: an UNKNOWN leak state (leakcheck errored / relayed no status) no longer voids the grades, so a candidate is reported pass while the real repo may have changed" ;;
    48) echo "patch-check.sh: an --overlay copy failure only logs, and the check runs without the hidden tests (a candidate is graded on its own tests alone)" ;;
    49) echo "ext-run.sh: the inherited GIT_DIR/GIT_WORK_TREE/... are no longer cleared (a hook's environment redirects the build's git calls into another repository)" ;;
    50) echo "ext-run.sh: resolve_path resolves only the parent dir again (a symlink in an allowed dir pointing into clip-creator passes the deny check and is then read)" ;;
    51) echo "ext-run.sh: the 3-way apply-back is no longer pre-checked for conflicts (a conflicting merge leaves markers in the caller's tree while exit 6 promises it unchanged)" ;;
    52) echo "parity-report.sh: the report ignores minN (a challenger with a handful of runs is proposed instead of 'insufficient data')" ;;
    53) echo "parity-report.sh: the cheaper rule uses the challenger's point rate instead of its Wilson 95% lower bound (10/10 beats a 9/10 incumbent)" ;;
    54) echo "parity-report.sh: a non-graded status (unavailable/invalid/...) is ingested and counted as a fail" ;;
    55) echo "stage-worktree.sh: apply runs the 3-way merge without the conflict pre-check (a conflicting patch leaves markers in the caller's tree while exit 6 promises it unchanged)" ;;
    56) echo "ext-run.sh: codex runs WITHOUT sandbox-exec (--dangerously-bypass-approvals-and-sandbox with no OS confinement: the whole disk is readable, \$HOME writable)" ;;
    57) echo "ext-run.sh: the profile allows reads of all of \$HOME (subpath, not literal), re-opening every repo under it" ;;
    58) echo "ext-run.sh: the command audit log records aggregated_output (command output / file content lands in a log outside the sandbox)" ;;
    60) echo "ext-run.sh: writes are allowed by default again outside \$HOME, the temp dirs and the stage (a user-owned /opt/homebrew binary, /Users/Shared, /private/var/tmp are writable)" ;;
    61) echo "ext-run.sh: the temp-dir read rule is dropped (sibling compare stages, other runs' patches and Claude scratchpads under /private/tmp and /private/var/folders are readable)" ;;
    62) echo "ext-run.sh: the preflight writes only the stage-root canary (a profile that confines \$HOME, the temp dirs and the stage but allows writes elsewhere passes)" ;;
    63) echo "patch-check.sh: an unmapped \$PARITY_ variable a check references is silently ignored (the check runs with a bogus value instead of exit 2)" ;;
    64) echo "triage-parity.js: the after-grading source fingerprint is skipped for review tasks (a review candidate that writes into the source repo goes unnoticed)" ;;
    65) echo "triage-parity.js: judges are handed the materialized repo path again (a judge can cd into a repo and read beyond the patch + key)" ;;
    66) echo "patch-check.sh: checks run without XDG_CACHE_HOME/TMPDIR/GRANTFORGE_CACHE_DIR pointed at the per-patch dir (a check refreshes the real user cache)" ;;
    67) echo "review-stage.sh: a hard exclude is skipped when the path is tracked (as .gitignore would: a committed context/ or PROJECT_MEMORY.md reaches the snapshot)" ;;
    68) echo "triage-compare.js (review): the adjudicator prompt leaks provenance (each item says which anonymized reviewers reported it)" ;;
    69) echo "triage-compare.js (review): a disputed item is counted as real in the reviewer scores" ;;
    70) echo "ext-run.sh: --input-dir follows a symlink out of the staged tree (whatever it names is copied to codex)" ;;
    71) echo "ext-run.sh: the --schema is passed to codex un-normalized (a non-strict schema is rejected by the API: every schema'd codex run is UNAVAILABLE)" ;;
    72) echo "triage-compare.js (review extend): prior items a new finding attached to are re-adjudicated (their verdicts can flip)" ;;
    73) echo "triage-compare.js (review extend): a superseded prior reviewer is still scored" ;;
    75) echo "triage-exec.js (bake-off): the weekly pause is ignored (bake-offs keep sampling at/over pauseAtWeeklyPct)" ;;
    76) echo "triage-exec.js (bake-off): the sample threshold is dropped (every eligible subtask is sampled)" ;;
    77) echo "triage-exec.js (bake-off): a passing challenger is never applied when the planned candidate failed (no fallback)" ;;
    78) echo "triage-exec.js (bake-off): a compare LEAK does not abort the run (the rest of the plan runs on a tree someone else changed)" ;;
    79) echo "triage-exec.js (bake-off): the clean check only checks that its reply parsed (a bake-off runs on files modified in the tree)" ;;
    80) echo "triage-exec.js (bake-off): the codex danger floor is not applied to challengers (danger work graded against codex below effort high)" ;;
    81) echo "triage-exec.js (bake-off): the return carries bake-off fields even when args.bakeoff is absent" ;;
    82) echo "parity-report.sh (rates): the n >= minN condition is weakened to n >= 1 (a level with a challenger a few runs in drops to the maintenance rate)" ;;
    83) echo "parity-report.sh (rates): the Wilson CI-width condition is dropped (a level at n = minN with a coin-flip pass rate drops to maintain)" ;;
    84) echo "parity-report.sh (rates): a pending tier proposal no longer forces explore (a level whose incumbent is about to be replaced drops to maintain)" ;;
    85) echo "triage-exec.js (bake-off): args.bakeoff.rates is ignored (every level samples at tuning.sampleRate)" ;;
    86) echo "triage-exec.js (bake-off): an applied codex challenger patch on an all-Claude plan leaves report.external absent" ;;
    87) echo "parity-report.sh: rows are grouped by the configured model, not the concrete modelId (two Opus versions under the alias opus pool into one group)" ;;
    88) echo "parity-report.sh: the alias-history boundary is exclusive (from < date), so a line on an entry's own from date resolves to the previous version" ;;
    89) echo "parity-report.sh: the codex cheapness order is back to version-bound ids (gpt-6-*), so any other codex version is unranked" ;;
    90) echo "parity-report.sh: backfill-modelid refills rows that already have a modelId (an observed id is overwritten; a second run rewrites the ledger)" ;;
    130) echo "uninstall.sh: an installed file is deleted even when it differs from the repo copy (a triage.md fork is lost)" ;;
    131) echo "uninstall.sh: per-agent memory is rm -rf'd instead of moved to the backup dir" ;;
    132) echo "install.sh: backups go to one fixed slot again (the next sync overwrites the previous backup)" ;;
    133) echo "install.sh: timestamped backups are never pruned (unbounded .bak-triage-* growth)" ;;
    135) echo "install.sh: the subagent default is a hard-coded id again, not config/tiers.json levels.deep.claude.model" ;;
    136) echo "install.sh: the subagent model is written without its ownership marker (uninstall then never removes it)" ;;
    137) echo "install.sh: a value still equal to its ownership marker is treated as the user's (never upgraded)" ;;
    138) echo "install.sh: a stale ownership marker (model repointed by the user) is kept" ;;
    139) echo "install.sh: an unmarked value equal to the default is adopted as ours (value equality as ownership, codex#20)" ;;
    140) echo "install.sh: a failing settings-merge jq is swallowed and install still prints Installed. with rc 0" ;;
    141) echo "uninstall.sh: a failing settings-rewrite jq is swallowed (files removed, settings.json emptied, rc 0)" ;;
    142) echo "install.sh: a settings.json of the wrong shape is not refused upfront (half-applied install)" ;;
    143) echo "tiers-sync.sh: --root with no value loops forever" ;;
    144) echo "tiers-sync.sh: an unclosed frontmatter is not detected (body model: lines rewritten)" ;;
    145) echo "install.sh: .driftignore entries are not normalized (CRLF/trailing space disables fork protection)" ;;
    146) echo "drift.sh: .driftignore entries are not normalized (a CRLF entry reports the fork as FORKED)" ;;
    147) echo "drift.sh: the settings-migration check is dropped (a legacy subagent model goes unreported)" ;;
    148) echo "uninstall.sh: scripts/parity-report.sh dropped from the removal list (a file left behind)" ;;
    149) echo "drift.sh: scripts/triage-stats.sh dropped from the checked list (an installed file drift never sees)" ;;
    150) echo "triage-exec.js (bake-off): the apply command drops --require-clean (a patch could land on top of uncommitted work)" ;;
    151) echo "triage-exec.js (bake-off): the applied result carries the CHALLENGER's effort, not the plan's (a later redo re-runs at the wrong rung)" ;;
    152) echo "triage-exec.js (bake-off): an apply reply counts even when it names another patch than the one requested" ;;
    153) echo "triage-exec.js (bake-off): the danger floor is never checked against the PLANNED candidate" ;;
    154) echo "triage-exec.js (bake-off): a top-level Claude subtask is no longer excluded (Fable's one sanctioned spawn path bypassed)" ;;
    155) echo "triage-exec.js (bake-off): the challenger entry reverts to a plain modulo of the raw hash (the weak low bits)" ;;
    156) echo "triage-exec.js (bake-off): an unavailable planned codex run is no longer excluded from ranExternally" ;;
    157) echo "triage-compare.js: outOfScope is never computed from changedFiles vs the brief's files (always false)" ;;
    158) echo "triage-compare.js: selfCheckEnv reaches external candidates too (they cannot actually self-check)" ;;
    159) echo "triage-compare.js: any present error field invalidates the grade, even an empty string" ;;
    160) echo "triage-compare.js: a reviewer whose findings are ALL malformed is scored ok instead of unavailable" ;;
    161) echo "triage-compare.js: cleanPath cuts an absolute path at the LAST /snap/ instead of the first" ;;
    162) echo "patch-check.sh: --summary no longer emits the one PATCHCHECK json line" ;;
    163) echo "stage-worktree.sh: leakcheck --line no longer emits the one LEAKCHECK json line" ;;
    164) echo "install.sh: a same-second backup reuses the first free name (a pruned older slot), so the newest backup sorts oldest and is pruned" ;;
    165) echo "install.sh: backups age in text order of -N (-10 before -2), pruning newer backups first" ;;
    166) echo "triage-compare.js (review extend): the re-asked deny (codexDeniedNow) is ignored — a deny added since staging still sends the snapshot to codex" ;;
    167) echo "triage-compare.js (review extend): a relay that drops or garbles codexDeniedNow counts as allowed (fails open)" ;;
    168) echo "review-stage.sh deny-refresh: the repo's deny query is not re-asked (a marker or CODEX_DENY_REPOS entry added since staging is missed)" ;;
    169) echo "review-stage.sh deny-refresh: a missing manifest.json answers allowed (fails open)" ;;
    216) echo "triage-exec.js: redoStep() ignores noFable (a deep@max failure steps onto top; rule 7 material reaches the Fable path)" ;;
    217) echo "triage-exec.js: runFable() ignores noFable (an external top subtask coming back to Claude spawns Fable)" ;;
    218) echo "triage-exec.js: bad() accepts a claude top subtask under noFable (Fable spawned at Execute)" ;;
    219) echo "triage-exec.js: redoStep() retries a failed deep@max unmarked under noFable (never stops; reported ok while failing)" ;;
    220) echo "triage-exec.js: runFable()'s empty deep@max fallback under noFable returns a bare null (no needs-user)" ;;
    221) echo "triage-exec.js: a needs-user stop leaves the run not incomplete (a clean-looking run with unfinished work)" ;;
    170) echo "triage-exec.js: the triage-external brief drops the data-boundary attestation (the wrapper refuses every planned codex subtask)" ;;
    171) echo "triage-exec.js: classifyExternal() reads only the first line (a REFUSED after a preamble is misread)" ;;
    172) echo "triage-exec.js: report().external.<vendor>.refused is always empty (a refusal goes unreported)" ;;
    173) echo "triage-exec.js: the no-work escalation reason drops the kind and reason text" ;;
    174) echo "triage-usage.sh: transcript scan reverts to direct children only" ;;
    175) echo "triage-usage.sh: a directory argument is classified as a subagents dir by a deep search (a project dir tallies every session)" ;;
    177) echo "ext-run.sh: CODEX_BOUNDARY_CLEARED no longer attests (every codex run is refused)" ;;
    178) echo "triage-deep-reasoner.md: disallowedTools: Agent dropped (the leaf worker can spawn subagents again)" ;;
    179) echo "triage-context.sh: the 10,000-char cap check is removed (an oversize triage.md is injected and arrives as a 2,000-char preview; --check passes it)" ;;
    180) echo "triage-context.sh: the kill switch (triage.disabled) is ignored" ;;
    182) echo "install.sh: the SessionStart array is replaced, not appended to (the user's other SessionStart hooks are lost)" ;;
    183) echo "uninstall.sh: every SessionStart hook is deleted, not only the triage-context.sh command" ;;
    184) echo "install.sh: the pointer line is appended on every install (no already-present guard)" ;;
    185) echo "triage-context.sh: the agent_id guard is removed (a subagent's SessionStart input still gets the rubric)" ;;
    187) echo "install.sh: --settings-status no longer reports a missing triage hook (drift stays quiet)" ;;
    189) echo "install.sh: the hook command no longer pins CLAUDE_DIR (a non-default install reads ~/.claude's kill switch and triage.md)" ;;
    190) echo "install.sh: hook ownership is a substring match again (triage-context.sh.backup / echo ... count as installed)" ;;
    191) echo "uninstall.sh: hook ownership is a substring match again (foreign triage-context.sh.backup / echo ... commands deleted)" ;;
    192) echo "uninstall.sh: its copy of the ownership predicate drifts from install.sh's" ;;
    193) echo "install.sh: matcher coverage ignored (our command under a resume-only matcher counts as installed)" ;;
    194) echo "install.sh: disableAllHooks ignored (CLAUDE.md migrated although the hook can never run)" ;;
    195) echo "install.sh: --settings-status no longer reports disableAllHooks" ;;
    196) echo "install.sh: a CRLF pointer line is not recognized (has_line keeps the CR; a second pointer is appended, an outdated one kept)" ;;
    197) echo "install.sh: an awk failure filtering CLAUDE.md is swallowed (CLAUDE.md emptied)" ;;
    198) echo "install.sh: a jq failure in the hook decision is read as 'add'" ;;
    199) echo "drift.sh: the settings status runs only when settings.json exists (a missing hook goes unreported)" ;;
    200) echo "uninstall.sh: an awk failure filtering CLAUDE.md is swallowed (CLAUDE.md emptied)" ;;
    202) echo "install.sh: 'installed' ignores the CLAUDE_DIR pin (a hook pinned to another dir, or unpinned, counts; CLAUDE.md changes with no hook of ours)" ;;
    203) echo "uninstall.sh: removal ignores the CLAUDE_DIR pin (another install's hook, or an unpinned one, is deleted)" ;;
    204) echo "install.sh: 'installed' ignores .type (a prompt-type entry carrying our command counts)" ;;
    205) echo "uninstall.sh: removal ignores .type (a prompt-type entry carrying our command is deleted)" ;;
    206) echo "install.sh: matcher coverage no longer requires resume" ;;
    209) echo "install.sh: the hook is merged in a second settings write (a failed hook merge leaves the earlier keys written)" ;;
    210) echo "install.sh: an absent settings.json is created before the merge (a failed merge leaves a stray settings.json)" ;;
    211) echo "install.sh: a false hooks.SessionStart passes the shape check (read as absent, then overwritten)" ;;
    212) echo "install.sh: the CLAUDE.md migration adds a newline to an unterminated last line" ;;
    213) echo "uninstall.sh: the CLAUDE.md filter adds a newline to an unterminated last line" ;;
    214) echo "install.sh: the pointer line always names ~/.claude/triage.md (wrong for a custom CLAUDE_DIR)" ;;
    215) echo "install.sh: a CLAUDE_DIR with a line break is accepted (the pointer line splits, is never found again)" ;;
    91) echo "triage-exec.js (bake-off): an EMPTY diff counts as the passing choice (a no-op 'pass' beats a challenger's real patch)" ;;
    92) echo "triage-exec.js (bake-off): a patch that changes paths outside the subtask's files is inline-applied" ;;
    93) echo "triage-exec.js (bake-off): an unconfirmed leak state is not a stop (the plan runs on an unchecked tree)" ;;
    94) echo "triage-exec.js (bake-off): args.bakeoff.repo is never compared with the session repo (the patch lands in one tree, checks run in another)" ;;
    95) echo "triage-exec.js (bake-off): any failed apply counts as nothing written (a 3-way that left conflict markers is run in place on)" ;;
    96) echo "triage-exec.js: an ESCALATE level climb carries the lower rung's plan effort (builder@low -> deep@low)" ;;
    97) echo "triage-exec.js: a rejected external spawn escapes the same-level Claude fallback (the subtask is dropped)" ;;
    98) echo "triage-exec.js (bake-off): a missing weeklyPct samples as if usage were known to be low" ;;
    99) echo "triage-exec.js (bake-off): the danger floor by model family is not applied to challengers (danger work graded against sonnet / codex sol)" ;;
    100) echo "triage-compare.js: checks are joined with a bare ' && ' again (['false', 'true || true'] grades as a pass)" ;;
    101) echo "triage-compare.js: a PATCHCHECK line graded at another sha is accepted" ;;
    102) echo "triage-compare.js: a model/effort other than the candidate asked for (ext-run line) is graded and credited" ;;
    103) echo "triage-compare.js (review extend): the prior snapshot's include/exclude/context/hardExclude are not checked" ;;
    104) echo "ext-run.sh: the build worktree is not locked, so a parallel run's git worktree prune deletes it mid-run" ;;
    105) echo "review-stage.sh: no **/ variants — '**/secrets' misses a top-level secrets/, 'a/**/b' misses a/b" ;;
    106) echo "review-stage.sh: a missing ext-run.sh lets the snapshot go to codex (the deny carry-over fails open)" ;;
    107) echo "stage-worktree.sh: apply --require-clean is ignored (a patch lands on top of uncommitted work)" ;;
    108) echo "stage-worktree.sh: a failed apply write is assumed to have left the tree untouched (treeModified false)" ;;
    109) echo "stage-worktree.sh: ignored paths are left out of the leak fingerprint (a cache/build-output write is CLEAN)" ;;
    74) echo "triage-compare.js (review): a codex reviewer/adjudicator is spawned without TIMEOUT (ext-run's 5m read default kills a large review)" ;;
    110) echo "parity-report.sh: the per-observation dedupe is dropped (a same-content re-ingest appends every line again: double counts, no partial recovery)" ;;
    111) echo "parity-report.sh: a run id already in the ledger with DIFFERENT content is silently skipped instead of refused" ;;
    112) echo "parity-report.sh: utc ignores the UTC offset (a -05:00 ts is stored at the local wall time; aliases resolve on the wrong date)" ;;
    113) echo "parity-report.sh: the ledger lock is never taken (a held lock blocks nothing; check + append race)" ;;
    114) echo "parity-report.sh: a stale lock (its pid gone) is never taken over (every writer waits out its tries and fails)" ;;
    115) echo "parity-report.sh: backfill-modelid renames over the symlink path, replacing a symlinked ledger with a regular file" ;;
    116) echo "parity-report.sh: superseded / unconfigured model ids are challengers again (a proposal back to claude-opus-5)" ;;
    117) echo "parity-report.sh: tuning.rejected is ignored (a rejected challenger is proposed, pinning its level to explore)" ;;
    118) echo "parity-report.sh: reps are counted as independent trials (no collapse per (run, task))" ;;
    119) echo "parity-cost.sh: a corrupt transcript line is no longer skipped and counted" ;;
    120) echo "parity-report.sh: every review revision is counted, not only the latest of each run" ;;
    121) echo "parity-report.sh: ingest-review records a superseded reviewer as unavailable" ;;
    122) echo "parity-report.sh: a --resolved or extended review re-ingest gets no new revision (refused as a collision)" ;;
    123) echo "parity-report.sh: ingest-parity drops modelFrom (a runner-reported model is ledgered pinned, not observed)" ;;
    124) echo "triage-parity.js: build rows drop modelFrom (observed models reach the ledger as pinned)" ;;
    125) echo "parity-suite.sh: gitignored files are counted but not stat-ed (a refreshed cache file goes unseen; stage-worktree.sh ignored's list is only counted)" ;;
    126) echo "parity-suite.sh: refs/heads, tags and the stash are left out of the refs hash" ;;
    127) echo "triage-parity.js: sourceGuard compares head and tree only (ignored-file and refs changes never void a task)" ;;
    128) echo "triage-tiers.sh: --bakeoff-json no longer validates aliasHistory (ALIAS_ERRORS not evaluated)" ;;
    129) echo "triage-tiers.sh: the challengerMix shares-sum-to-1 check is dropped" ;;
    222) echo "triage-exec.js: a plan check with no CHECKRC line reads as exit 0 (a dead gate passes)" ;;
    223) echo "triage-exec.js: the FIRST CHECKRC line decides, so check output can spoof the exit status" ;;
    224) echo "triage-exec.js: a reviewer reply with no PASS/FIX/ESCALATE first line reads as PASS" ;;
    225) echo "triage-exec.js: runGate treats any non-null reply as a live gate (a malformed check/review reply is not retried)" ;;
    226) echo "triage-exec.js: args.repo is not compared with args.bakeoff.repo" ;;
    227) echo "triage-exec.js: plan checks do not cd into args.repo" ;;
    228) echo "triage-exec.js: the external brief header drops WORKDIR=<args.repo>" ;;
    229) echo "triage-exec.js: classifyBuild ignores a non-zero ext-run exit (a failed build reads as work)" ;;
    230) echo "triage-exec.js: classifyBuild reads CHANGED FILES: none as work" ;;
    231) echo "triage-exec.js: an unconfirmed leak state stops only its own subtask, not the plan" ;;
    232) echo "triage-exec.js: cross-review findings need no CROSS-REVIEW header (any reply is findings)" ;;
    233) echo "triage-exec.js: parseCleanCheck no longer validates rc / the clock" ;;
    234) echo "triage-exec.js: parseCleanCheck does not require the end marker (a truncated reply parses)" ;;
    235) echo "triage-exec.js: a failed clean check is not retried" ;;
    236) echo "triage-exec.js: round 1 re-verifies even when nothing was re-run" ;;
    237) echo "triage-exec.js: Fable-family models are allowed as bake-off challengers" ;;
    238) echo "triage-exec.js: a Fable-family planned model is sampled for a bake-off" ;;
    239) echo "triage-exec.js: ledgerRun joins the hashed long run id with '~' (outside parity-report's token set)" ;;
    240) echo "triage-exec.js: ledgerRun never shortens a long subtask id (the run id overflows the 80-char token)" ;;
    241) echo "triage-exec.js: normFile accepts absolute / .. / repo-root files under a bake-off" ;;
    242) echo "triage-exec.js: normFile keeps an absolute path under the repo (not made repo-relative)" ;;
    243) echo "triage-exec.js: ingestStatus books a pass with no real in-scope diff as a pass" ;;
    244) echo "triage-exec.js: the ingest result carries no run-time ts" ;;
    245) echo "triage-exec.js: a null candidate model is left for ingest-time resolution (never filled from the tiers config)" ;;
    246) echo "triage-compare.js: an external build reply is judged by the first-line rule (a preamble before REFUSED/EXTERNAL passes as work)" ;;
    247) echo "triage-compare.js: an external candidate with no ext-run accounting line is not marked invalid" ;;
    248) echo "triage-compare.js: a passing candidate with an empty diff is credited" ;;
    249) echo "triage-compare.js: a passing candidate that changed paths outside the brief's files is credited" ;;
    250) echo "triage-compare.js: a reviewer reply with no work is not reported unavailable (a refusal is parsed as findings)" ;;
    251) echo "triage-compare.js: an adjudicator reply is parsed without the CROSS-REVIEW header check" ;;
    252) echo "triage-compare.js: scopePath keeps an absolute path under the repo (brief/changed path spellings diverge)" ;;
    253) echo "triage-compare.js: scopePath keeps '.' path components" ;;
    254) echo "triage-compare.js: args.files are not normalised at entry (a <repo>/x file reaches the briefs as the real repo path)" ;;
    255) echo "triage-compare.js: classifyCrossReview lets a stray EXTERNAL ( line in a cross-review reply count as work" ;;
    256) echo "triage-compare.js: classifyExternal counts any non-blank line as work (the verdict header is not required)" ;;
    257) echo "triage-parity.js: a codex judge reply is scored without the CROSS-REVIEW header check" ;;
    258) echo "triage-parity.js: an external review reply with no work is not reported unavailable" ;;
    259) echo "triage-parity.js: classifyExternal counts any non-blank line as work (the verdict header is not required)" ;;
    260) echo "triage-parity.js: its classifyExternal copy drifts from triage-exec.js (REFUSED: token changed; lint 6e pin)" ;;
    261) echo "parity-report.sh: a refused id token no longer names the offending characters" ;;
    262) echo "parity-report.sh: a result's own ts is ignored at ingest" ;;
    263) echo "parity-report.sh: a model filled from today's tiers file at ingest is ledgered as pinned" ;;
    264) echo "parity-report.sh: stale-lock takeover skips the same-lock re-check (a live lock can be taken over)" ;;
    265) echo "parity-report.sh: stale-lock takeover ignores the takeover mutex (two takers can race)" ;;
    266) echo "parity-report.sh: an orphaned takeover mutex is never cleared" ;;
    267) echo "parity-report.sh: an ingest-time ts is not flagged inferred-at-ingest" ;;
    268) echo "parity-report.sh: rates counts configs no inline bake-off can reach as gaps" ;;
    269) echo "parity-report.sh: rates never reports the unsampleable state (a level with nothing reachable stays in explore)" ;;
    270) echo "triage-stats.sh: a workflow agent's transcript is attributed to the wrong session" ;;
    271) echo "triage-usage.sh: repeated message ids are summed instead of counted once" ;;
    272) echo "triage-usage.sh: a corrupt transcript line ends the file (later records dropped)" ;;
    273) echo "parity-report.sh: id_tokens drops '@' from its family split (lint 6d vs triage-exec modelTokens)" ;;
    274) echo "triage-exec.js: modelTokens drops '@' from its split (lint 6c/6d family-split)" ;;
    275) echo "triage.md: names a model id in prose (lint check 7, model ids live in config/tiers.json)" ;;
    276) echo "ext-run.sh: a hard-coded model id (lint check 7)" ;;
    277) echo "stage-worktree.sh: apply --require-clean omits rename/copy SOURCE paths from the patch headers" ;;
    278) echo "stage-worktree.sh: apply --require-clean reads a failed git status as clean" ;;
    279) echo "stage-worktree.sh: apply ignores a failed path listing (paths_ok stays 1)" ;;
    280) echo "stage-worktree.sh: a failed write over unlistable paths is measured as unmodified" ;;
    281) echo "stage-worktree.sh: the ignored-file fingerprint uses whole-second mtimes (a same-second rewrite goes unseen)" ;;
    282) echo "stage-worktree.sh: the ignored-file list stops excluding .DS_Store" ;;
    283) echo "stage-worktree.sh: apply with a non-repo --repo falls back to the cwd's repo" ;;
    284) echo "parity-suite.sh: ignored_tree hashes nothing (ignored files are not fingerprinted)" ;;
    285) echo "review-stage.sh: fingerprint omits the ignored-files hash" ;;
    286) echo "review-stage.sh: fingerprint compare ignores the ignored part" ;;
    287) echo "review-stage.sh: deny-refresh resolves the repo top with an inline resolver (case/symlink spelling drifts from repo_top)" ;;
    288) echo "review-stage.sh: fingerprint with a non-repo --repo falls back to the cwd's repo" ;;
    289) echo "ext-run.sh: stale build worktrees are never reaped (the reaper call is removed)" ;;
    290) echo "ext-run.sh: a live run's build worktree is reaped (the pid-alive check is removed)" ;;
    291) echo "ext-run.sh: the reaper skips every entry (stale builds are never reaped)" ;;
    292) echo "ext-run.sh: the locked build worktree carries no lock reason (the reaper cannot attribute it)" ;;
    293) echo "ext-run.sh: git worktree add runs the caller's hooks (core.hooksPath not neutralised)" ;;
    294) echo "ext-run.sh: the stage-base commit runs the caller's hooks (core.hooksPath not neutralised)" ;;
    296) echo "install.sh: the subagent-model upgrade ignores the ownership marker (a downgraded legacy value is re-upgraded)" ;;
    297) echo "install.sh: CLAUDE_DIR is not canonicalised" ;;
    298) echo "uninstall.sh: CLAUDE_DIR is not canonicalised" ;;
    299) echo "uninstall.sh: settings.json is written last again (a CLAUDE.md failure leaves settings half-removed)" ;;
    300) echo "uninstall.sh: a CLAUDE.md write failure is ignored (files removed anyway)" ;;
    301) echo "install.sh: an outdated pointer line is not detected (never migrated)" ;;
    302) echo "uninstall.sh: the previous pointer-line spelling is left in CLAUDE.md" ;;
    304) echo "install.sh: POINTER_TAIL reverts to the previous spelling (no in-band fallback; the current line is treated as outdated)" ;;
    306) echo "stage-worktree.sh: rev_file reads .triage-leakignore / .triage-stage-links from the working tree, not the commit (an uncommitted edit widens the grant)" ;;
    307) echo "stage-worktree.sh: leak-exclusion matches are not counted (excluded stays 0, the exclusion is invisible)" ;;
    308) echo "stage-worktree.sh: the .triage-leakignore blob is not part of the fingerprint (a change of the patterns is invisible)" ;;
    309) echo "stage-worktree.sh: leakcheck re-reads the leak-exclusion patterns from HEAD instead of the copy kept at create" ;;
    310) echo "stage-worktree.sh: a path tracked in the repo may be stage-linked" ;;
    311) echo "stage-worktree.sh: a .. component is no longer refused in a stage-link path" ;;
    312) echo "stage-worktree.sh: a path the repo does not gitignore may be stage-linked" ;;
    313) echo "stage-worktree.sh: stage links are not taken out of the index (diff stages the symlinks, a candidate-staged one too)" ;;
    314) echo "stage-worktree.sh: link makes an empty directory instead of the symlink" ;;
    315) echo "stage-worktree.sh: a main working tree counts as a linked worktree (link would write into the real repo)" ;;
    316) echo "stage-worktree.sh: link accepts a worktree of another repo" ;;
    317) echo "stage-worktree.sh: a symlink in the repo may be stage-linked" ;;
    318) echo "stage-worktree.sh: stage links are counted in diff's ignoredNew (a linked toolchain looks like an unpatchable new file)" ;;
    319) echo "stage-worktree.sh: create links nothing into the staged worktrees" ;;
    320) echo "stage-worktree.sh: create ignores .triage-leakignore (no exclusions kept for leakcheck)" ;;
    321) echo "triage-exec.js: the toolchain pre-flight never skips (a bake-off runs on checks whose toolchain the staged worktrees lack)" ;;
    322) echo "triage-exec.js: a linked path covers by string prefix, not path component (.ven covers .venv/bin/x)" ;;
    323) echo "triage-exec.js: an untracked (not ignored) check path is no toolchain gap" ;;
    324) echo "triage-exec.js: one environment-invalid candidate is enough to skip the bake-off (a real fail by the other is hidden)" ;;
    325) echo "triage-exec.js: a toolchain-invalid bake-off choice is not skipped (the run goes on to apply/ingest)" ;;
    326) echo "triage-exec.js: an empty or garbled link --check answer (linkrc 0) reads as no links instead of an unusable reply" ;;
    327) echo "triage-exec.js: parseCleanCheck accepts a different number of path lines than were asked" ;;
    328) echo "triage-exec.js: a FAILED link --check (linkrc != 0) reads as no links (the bake-off goes on to the gap check)" ;;
    329) echo "triage-compare.js: only exit 127 grades a check-environment failure (126, not executable, grades fail)" ;;
    330) echo "triage-compare.js: a check exiting 126/127 grades pass/fail, not invalid (check-environment)" ;;
    331) echo "triage-compare.js: a LEAK-voided grade keeps its check-environment invalidReason (the leak is misreported as the toolchain)" ;;
    332) echo "parity-report.sh: void takes no ledger lock (a concurrent ingest can interleave)" ;;
    333) echo "parity-report.sh: void accepts a run id that is not in the ledger" ;;
    334) echo "parity-report.sh: voiding an already-voided run appends a second marker" ;;
    335) echo "parity-report.sh: report aggregates the rows of voided runs (the void marker has no effect)" ;;
    336) echo "parity-report.sh: void markers and voided rows are counted as malformed lines" ;;
    337) echo "patch-check.sh: the grading worktree never gets the stage links (a venv-dependent check exits 127 at grading)" ;;
    338) echo "patch-check.sh: the pristine stage links stay while the patch is applied (a --3way fallback writes through them into the repo)" ;;
    339) echo "patch-check.sh: a patch occupying a stage-linked path is graded (with the toolchain it brought)" ;;
    340) echo "patch-check.sh: an overlay holding a stage-linked path is copied (through the link into the repo)" ;;
    341) echo "patch-check.sh: a failed stage-link step reads as no links (graded, not harness)" ;;
    342) echo "patch-check.sh: a missing stage-worktree.sh is not exit 2" ;;
    343) echo 'stage-worktree.sh: an opt-in file that cannot be READ at the sha (rev_file rc 2) reads as absent (no links / no exclusions)' ;;
    344) echo 'stage-worktree.sh: an unreadable link manifest reads as no links (diff goes on)' ;;
    345) echo 'stage-worktree.sh: diff takes every untracked path as a candidate stage link (the manifest bypassed: a candidate-created symlink is dropped from its patch)' ;;
    346) echo 'stage-worktree.sh: no scan for a toolchain bound to the source repo (an editable venv is linked)' ;;
    350) echo 'stage-worktree.sh: link reads the grants at the moving HEAD, not at --base' ;;
    351) echo 'stage-worktree.sh: create reads the grants at HEAD, not at the staged sha' ;;
    353) echo 'patch-check.sh: an empty or malformed link result reads as no links (graded, not harness)' ;;
    354) echo 'patch-check.sh: an overlay is copied through a symlink the patch made (no alias guard)' ;;
    356) echo 'patch-check.sh: --baseline-on is ignored (no baseRc: the pristine base never checked)' ;;
    357) echo 'triage-compare.js: a check exiting 126/127 is check-environment without the pristine base running the same way up to it' ;;
    358) echo 'triage-compare.js: a 126/127 with no usable baseRcs (wrong length, disagreeing with baseRc, null) grades as the candidate'\''s fail' ;;
    359) echo 'triage-compare.js: patch-check is not given --baseline-on (no baseRc ever)' ;;
    361) echo 'triage-exec.js: a toolchain bound to the source repo is skipped with the untracked-toolchain reason' ;;
    362) echo 'triage-exec.js: an entry the stage-link owner REFUSED still covers a check path (the pre-flight re-grants it)' ;;
    363) echo 'stage-worktree.sh: a link is made but not recorded in the manifest (diff then puts it in the patch)' ;;
    364) echo 'stage-worktree.sh: a RELATIVE .pth entry is not resolved (only absolute lines are checked): ../../../src into the repo is linked' ;;
    365) echo 'stage-worktree.sh: symlinks inside the linked path are not checked (node_modules/local -> ../packages/local is linked)' ;;
    366) echo 'stage-worktree.sh: the bound-toolchain scan is unbounded (STAGE_WT_BOUND_SCAN_MAX ignored)' ;;
    367) echo 'stage-worktree.sh: a scan that cannot finish (over the bound, a loop, an unreadable file) reads as self-contained' ;;
    368) echo 'stage-worktree.sh: a scan whose find fails with no output reads as self-contained' ;;
    369) echo 'stage-worktree.sh: setuptools'\'' __editable__ finder modules are not scanned' ;;
    370) echo 'patch-check.sh: the pristine base stops at its first failing check (the candidate'\''s failing check never runs there: baseRc null)' ;;
    371) echo 'patch-check.sh: baseRc is the base'\''s first failing check, not the candidate'\''s failing check' ;;
    372) echo 'patch-check.sh: a link result carrying a non-null env (an outdated owner lifting a bound refusal) is accepted' ;;
    373) echo 'triage-compare.js: the grade runs the &&-combined string as ONE --check (no per-check rcs)' ;;
    374) echo 'triage-compare.js: a multi-check 126/127 result that does not pin down the failing check is compared as if it did' ;;
    375) echo 'triage-exec.js: checkPaths counts an output redirection target (> build/out.log) as a dependency' ;;
    376) echo 'triage-exec.js: checkPaths counts VAR= / --opt= values (--junitxml=build/x.xml) as dependencies' ;;
    377) echo 'triage-exec.js: checkPaths counts the value after an output option (-o out/bin, --basetemp tmp/pt) as a dependency' ;;
    378) echo 'triage-exec.js: parseLinkCheck accepts an outdated owner'\''s stage env (env not null)' ;;
    379) echo 'patch-check.sh: checks inherit the caller'\''s source-bound import settings (PYTHONPATH & co. never unset)' ;;
    380) echo 'patch-check.sh: SOURCE_BOUND_ENV clears only PYTHONPATH (PYTHONHOME, PYTHONSTARTUP, NODE_PATH, PERL5LIB inherited)' ;;
    381) echo 'patch-check.sh: the graded run runs the checks one by one (a process group per check: what check 1 started is gone for check 2)' ;;
    382) echo 'patch-check.sh: a check-by-check rerun that does not fail with the graded rc is trusted to name the failing check' ;;
    383) echo 'triage-compare.js: check-environment compares only the failing check'\''s rc on the base (base [1,127] vs patch [0,127] reads as a missing toolchain)' ;;
    384) echo 'triage-compare.js: a 126/127 the base cannot run either but reaches differently (INCONCLUSIVE) grades as the candidate'\''s fail' ;;
    385) echo "triage-exec.js: a plan still setting the removed args.overflow is silently run (its builders stay on Claude) instead of refused" ;;
    386) echo "triage-exec.js: a gate auto mode denied is retried like a dead one (the retry reads as a bypass) and not listed in deniedGates" ;;
    387) echo "install.sh: in_repo_history reads every differing installed file as committed (a local edit is overwritten without a backup)" ;;
    388) echo "install.sh: in_repo_history never reads a file as committed (every repo release leaves a .bak-triage copy again)" ;;
    389) echo "install.sh: a REPO_DIR that is no git work tree reads as committed (the non-git fallback to a backup removed)" ;;
    390) echo "install.sh: a .git-less REPO_DIR nested in another work tree asks that tree's history (top-of-own-work-tree check dropped)" ;;
    391) echo "install.sh: the history lookup drops its path filter (bytes committed under ANY path excuse the backup)" ;;
    392) echo "install.sh: the history lookup drops --all (a version committed only on another ref is backed up)" ;;
    393) echo "install.sh: the history lookup is keyed on the installed path (scripts/triage-tiers.json), not the source path (config/tiers.json)" ;;
    394) echo "install.sh: --dry-run reports every overwrite as a local edit (never says an earlier repo version is replaced without a backup)" ;;
    395) echo "uninstall.sh: the triage-plan skill is left installed" ;;
    396) echo "uninstall.sh: skills/triage-plan is rm -rf'd even when it holds a file of yours" ;;
    397) echo "uninstall.sh: \$CLAUDE_DIR/skills (and every other skill in it) is removed" ;;
    398) echo "install.sh: the triage-plan skill is not installed" ;;
    399) echo "drift.sh: the installed triage-plan skill is not checked" ;;
    400) echo "skills/triage-plan/SKILL.md: names a model id in prose (lint check 7 scans the skill too)" ;;
    401) echo "ext-run.sh: the read gate never fails (a read-only run with staged input that ran no command passes)" ;;
    402) echo "ext-run.sh: the read gate takes ANY completed command_execution as a read (exit_code 0 not required)" ;;
    403) echo "ext-run.sh: the read gate's read-only restriction is dropped (a build run with --input and no command fails)" ;;
    404) echo "ext-run.sh: the read gate's staged-input condition is dropped (a read-only run with nothing staged must run a command)" ;;
    405) echo "ext-run.sh: codex_invoke drops -c features.apps=false (the account's app connectors are back in the confined run)" ;;
    406) echo "ext-run.sh: codex_invoke drops -c features.plugins=false" ;;
    407) echo "ext-run.sh: the read gate counts an item.started command (never completed) as a read" ;;
    408) echo "triage-exec.js: a string args gets only the generic 'must be a plan object (got string)' (no invalid-JSON / double-encoded diagnosis)" ;;
    409) echo "triage-exec.js: the invalid-JSON diagnosis drops the string's length and tail" ;;
    410) echo "ext-run.sh: codex_invoke drops -c web_search=\"disabled\" outside verify (codex's web tool back at its default)" ;;
    411) echo "ext-run.sh: codex_invoke passes -c web_search=\"disabled\" in verify too (verify loses live search)" ;;
    413) echo 'ext-run.sh: vendor_model_ok lets agy run any vendor'\''s model (gpt-*/codex-* accepted for agy)' ;;
    414) echo 'ext-run.sh: an effort-suffixed agy slug (gemini-x-high) is accepted (the effort becomes ambiguous)' ;;
    415) echo 'ext-run.sh: an agy run keeps the codex attestation'\''s BOUNDARY_OK (CODEX_BOUNDARY_CLEARED=1 clears agy)' ;;
    416) echo 'ext-run.sh: AGY_BOUNDARY_CLEARED no longer attests (every agy run is refused)' ;;
    417) echo 'ext-run.sh: AGY_BOUNDARY_CLEARED=1 also clears a codex run' ;;
    418) echo 'ext-run.sh: agy'\''s deny names drop AGY_DENY_REPOS (only the hard list and CODEX_DENY_REPOS)' ;;
    419) echo 'ext-run.sh: clip-creator is not hard-denied for agy (only AGY_DENY_REPOS)' ;;
    420) echo 'ext-run.sh: deny_check_path looks for .codex-deny only, whatever the vendor (.agy-deny no longer refuses agy)' ;;
    421) echo 'ext-run.sh: deny_beneath_check looks for .codex-deny whatever the vendor (an .agy-deny beneath --allow-read/--input-dir passes for agy)' ;;
    422) echo 'ext-run.sh: deny-query ignores --vendor (always codex'\''s rules)' ;;
    423) echo 'ext-run.sh: the agy profile keeps codex'\''s home path (~/.codex readable and writable, the keychains not)' ;;
    424) echo 'ext-run.sh: the agy profile lets agy write its keychains path too' ;;
    425) echo 'ext-run.sh: the agy profile no longer denies exec of /usr/bin/open (a sign-in opens a browser)' ;;
    426) echo 'ext-run.sh: agy runs with the real HOME (its isolated HOME with only Library/Keychains is dropped)' ;;
    427) echo 'ext-run.sh: agy runs WITHOUT sandbox-exec (--dangerously-skip-permissions with no OS confinement)' ;;
    428) echo 'ext-run.sh: the agy sign-in gate is dropped (a not-signed-in run reads as a generic exit 1)' ;;
    429) echo 'ext-run.sh: the agy result status is not checked (status ERROR with rc 0 passes)' ;;
    430) echo 'ext-run.sh: the agy empty-response gate is dropped (status SUCCESS with an empty response passes)' ;;
    431) echo 'ext-run.sh: a non-zero agy exit is ignored' ;;
    432) echo 'ext-run.sh: an agy run without a result event is not caught as such' ;;
    433) echo 'ext-run.sh: the agy read gate counts a tool step that never reached DONE' ;;
    434) echo 'ext-run.sh: the agy read gate counts ANY DONE tool step as a read (list_dir, a web search)' ;;
    435) echo 'ext-run.sh: the agy read gate never fails (an agy run with staged input that read nothing passes)' ;;
    436) echo 'ext-run.sh: agy runs are not audited' ;;
    437) echo 'ext-run.sh: the agy audit line records every tool parameter (a write tool'\''s content, a query)' ;;
    438) echo 'ext-run.sh: no argv cap on the agy prompt (a prompt over 128000 bytes is spawned)' ;;
    439) echo 'ext-run.sh: the sandbox preflight is skipped for agy (a non-enforcing sandbox-exec runs agy unconfined)' ;;
    440) echo 'ext-run.sh: agy accepts codex'\''s efforts (minimal, max)' ;;
    441) echo 'ext-run.sh: a hard-coded gemini model id (lint check 7'\''s gemini-* pattern)' ;;
    442) echo 'ext-run.sh: agy'\''s deny names drop CODEX_DENY_REPOS (a codex-denied repo name reaches agy)' ;;
    443) echo 'ext-run.sh: agy'\''s deny markers drop .codex-deny (a .codex-deny tree reaches agy)' ;;
    444) echo 'ext-run.sh: codex honours .agy-deny too (codex behaviour changes)' ;;
    445) echo 'ext-run.sh: codex reads AGY_DENY_REPOS too (codex behaviour changes)' ;;
    446) echo 'ext-run.sh: agy takes --input-dir again (a review snapshot of an .agy-deny tree reaches agy)' ;;
    447) echo 'ext-run.sh: the unified-login marker is never mirrored into agy'\''s HOME (a migrated sign-in finds no credentials)' ;;
    448) echo 'ext-run.sh: --level top is no longer refused for agy (a levels.top.agy entry would run agy at the top rung)' ;;
    449) echo 'ext-run.sh: the agy read gate applies in build mode too (an agy build with --input that read nothing through a tool is voided)' ;;
    450) echo 'triage-exec.js: DANGER_FAMILIES lists agy (danger work could run on agy; lint 6c2)' ;;
    451) echo 'triage-tiers.sh: the agy column of the level table is always empty (levels.*.agy invisible to the planner)' ;;
    452) echo 'parity-report.sh: rates counts a non-planner vendor (agy levels entries) in its gap/unreachable set again' ;;
    453) echo 'parity-report.sh: rates lets a non-planner vendor (a levels.top.agy entry) plan, making a challenger reachable' ;;
    454) echo 'parity-report.sh: PLANNERS drifts from triage-exec.js BAKEOFF_VENDORS (lint 6d2 planner-vendors)' ;;
    455) echo 'triage-external.md: the step-6 command block hard-codes --vendor codex (an agy brief would run codex)' ;;
    456) echo "triage-exec.js: an agy subtask above its VENDOR_CEILING level (top) is no longer refused" ;;
    457) echo "triage-exec.js: an agy subtask above its VENDOR_CEILING effort (max) is no longer refused" ;;
    458) echo "triage-exec.js: danger work on a vendor DANGER_FAMILIES does not list (agy) is no longer refused: it is lifted to deep and stays on agy" ;;
    459) echo "triage-exec.js: the agy ceiling is judged on args.vendor before the subtask's own vendor (a codex top subtask in an agy plan is refused)" ;;
    460) echo "triage-exec.js: bakeoffPick() samples an agy-planned subtask (agy enters the bake-off pool as a planner)" ;;
    461) echo "triage-exec.js: tuning.challengerMix may name agy (agy as a bake-off challenger vendor)" ;;
    462) echo "triage-exec.js: tuning.challengers may name agy (agy as a bake-off challenger)" ;;
    463) echo "triage-exec.js: every triage-external brief carries codex's attestation, an agy brief included (not cleared for Google)" ;;
    464) echo "triage-exec.js: a triage-external brief carries both attestations (its vendor's and codex's)" ;;
    465) echo "triage-exec.js: the cross-review brief carries codex's attestation for every vendor (agy included)" ;;
    466) echo "triage-exec.js: crossReview 'agy' spawns the codex cross-reviewer" ;;
    467) echo "triage-exec.js: an agy run with no work falls back to codex instead of the same level on Claude" ;;
    468) echo "triage-exec.js: report().external is keyed by every external vendor, in play or not (a codex plan grows an empty agy entry)" ;;
    469) echo "triage-exec.js: inPlay() drops its plan-vendor arm (a plan-level agy or codex with only claude subtasks has no external field)" ;;
    470) echo "triage-exec.js: BAKEOFF_VENDORS gains agy (single line, so only lint 6d2 planner-vendors can catch it)" ;;
    471) echo "triage-external.md: the attestation map names CODEX_BOUNDARY_CLEARED for VENDOR=agy (ext-run would refuse every agy build)" ;;
    472) echo "ext-run.sh: agy_allow_check always passes (agy default-allow again: any repo without .agy-allow reaches Google)" ;;
    473) echo "ext-run.sh: the allow rule applies to codex too (codex no longer ignores .agy-allow: default-deny for codex)" ;;
    474) echo "ext-run.sh: the .agy-allow marker is found by an ancestor walk (a marker above the repo top level clears it)" ;;
    475) echo "ext-run.sh: agy_allow_dir ignores the git top level (only the path's own directory's .agy-allow counts)" ;;
    476) echo "ext-run.sh: an .agy-allow marker short-circuits deny_check for agy (allow beats deny: an .agy-deny / .codex-deny / deny-listed repo with a marker reaches agy)" ;;
    477) echo "ext-run.sh: an agy read-only run without --source is no longer a usage error (a scratch --input says nothing about its origin)" ;;
    478) echo "ext-run.sh: --source is not deny-checked up the tree (a source inside an .agy-deny / .codex-deny repo passes)" ;;
    479) echo "ext-run.sh: --source is not checked beneath (a deny marker below the source dir passes)" ;;
    480) echo "ext-run.sh: --source skips the agy allow rule (a source repo without .agy-allow reaches agy)" ;;
    481) echo "ext-run.sh: build --workdir skips the agy allow rule (an agy build of a repo without .agy-allow runs)" ;;
    482) echo "ext-run.sh: --allow-read skips the agy allow rule (agy may read an uncleared dir)" ;;
    483) echo "ext-run.sh: deny-query --vendor agy skips the allow rule (review-stage.sh and callers see an uncleared repo as allowed)" ;;
    484) echo "ext-run.sh: the agy profile reads the whole ~/Library/Keychains dir again (every keychain file, not only the login one)" ;;
    485) echo "ext-run.sh: the agy profile denies exec of /usr/bin/security (agy cannot read its credential: every run is the sign-in UNAVAILABLE)" ;;
    486) echo "ext-run.sh: codex inherits the caller's whole environment (env without -i: SSH_AUTH_SOCK, tokens, session vars reach it)" ;;
    487) echo "ext-run.sh: agy inherits the caller's whole environment (env without -i)" ;;
    488) echo "ext-run.sh: EXT_RUN_ENV_PASS accepts secret- and session-shaped names (FOO_TOKEN, SSH_AUTH_SOCK, CLAUDE_CODE_*)" ;;
    489) echo "ext-run.sh: cli_env's base allowlist gains SSH_AUTH_SOCK (the SSH agent reaches both CLIs)" ;;
    490) echo "ext-run.sh: EXT_RUN_ENV_PASS may name HOME, TMPDIR or CODEX_HOME (the variables ext-run sets for the CLI)" ;;
    491) echo "ext-run.sh: AGY_STEP_JQ agy_tool indexes tool_info without the object guard (a string tool_info aborts the slurping audit jq: later steps unaudited)" ;;
    492) echo "ext-run.sh: AGY_STEP_JQ agy_params indexes tool_info without the object guard (a named tool with a string tool_info aborts the audit)" ;;
    493) echo "triage-cross-reviewer.md: the step-4 command block drops [--source <SOURCE> ...] (every agy review is ext-run's --source usage error)" ;;
    494) echo "mutate-allowed.sh: a managed Mac, or one whose enrollment cannot be read, is cleared" ;;
    495) echo "mutate-shard.sh: off by one, so some ids are in no shard (never tested in CI)" ;;
    496) echo "ci.yml: the matrix loses its last shard (a quarter of the catalog never runs)" ;;
    497) echo "ext-run.sh: an --input is not checked against agy's allow rule (an uncleared repo's file reaches agy under a cleared --source)" ;;
    498) echo "ext-run.sh: a --prompt-file is not checked against agy's allow rule (a brief kept in an uncleared repo reaches agy)" ;;
    499) echo "ext-run.sh: a --schema file is not checked against agy's allow rule (a schema kept in an uncleared repo reaches agy)" ;;
    500) echo "ext-run.sh: agy_allow_staged refuses files outside any git repo too (every scratch brief needs a marker)" ;;
    501) echo "ext-run.sh: an agy build ignores deny markers inside the repo (a denied subtree is sent with the checkout)" ;;
    502) echo "ext-run.sh: untracked symlinks are followed (the bytes of a file outside the repo land in the checkout)" ;;
    503) echo "ext-run.sh: a repo git cannot read counts as scratch (its files reach agy)" ;;
    504) echo "ext-run.sh: --allow-read does not check nested repos (a cleared parent grants an uncleared one)" ;;
    505) echo "ext-run.sh: an empty --source resolves to the current directory" ;;
    *) echo "" ;;
  esac
}

# Which suite exercises this mutation's file: "roundtrip" (test/roundtrip.sh),
# "scenarios" (test/workflow-scenarios.mjs), "extrun" (test/ext-run.sh),
# "compare" (test/compare-scenarios.mjs), "patchcheck" (test/patch-check.sh),
# "stagewt" (test/stage-worktree.sh), "parity" (test/parity-scenarios.mjs),
# "paritysuite" (test/parity-suite.sh), "parityreport" (test/parity-report.sh) or
# "reviewstage" (test/review-stage.sh), "usage" (test/usage-tally.sh), "lint"
# (test/lint.sh) or "triagectx" (test/triage-context.sh).
mut_suite() {
  case "$1" in
    1|2|3|4|5|6|10|12|18|19|20|21|33) echo "roundtrip" ;;
    130|131|132|133|135|136|137|138|139|140|141|142|143|144|145|146|147|148|149) echo "roundtrip" ;;
    7|8|9|11|17|22|23|28|29|75|76|77|78|79|80|81|85|86|91|92|93|94|95|96|97|98|99) echo "scenarios" ;;
    15|24|25|26|40|49|50|51|56|57|58|60|61|62|70|71|104) echo "extrun" ;;
    31|34|36|37|38|47|68|69|72|73|74|100|101|102|103) echo "compare" ;;
    32|48|63|66) echo "patchcheck" ;;
    39|55|107|108|109) echo "stagewt" ;;
    41|42|46|64|65) echo "parity" ;;
    44|45) echo "paritysuite" ;;
    43|52|53|54|82|83|84|87|88|89|90) echo "parityreport" ;;
    110|111|112|113|114|115|116|117|118|120|121|122|123|128|129) echo "parityreport" ;;
    119|125|126) echo "paritysuite" ;;
    124|127) echo "parity" ;;
    67|105|106) echo "reviewstage" ;;
    150|151|152|153|154|155|156) echo "scenarios" ;;
    157|158|159|160|161) echo "compare" ;;
    162) echo "patchcheck" ;;
    163) echo "stagewt" ;;
    164|165) echo "roundtrip" ;;
    166|167) echo "compare" ;;
    168|169) echo "reviewstage" ;;
    170|171|172|173) echo "scenarios" ;;
    216|217|218|219|220|221) echo "scenarios" ;;
    174) echo "usage" ;;
    175) echo "usage" ;;
    177) echo "extrun" ;;
    178) echo "lint" ;;
    179|180|185) echo "triagectx" ;;
    182|183|184|187) echo "roundtrip" ;;
    189|190|191|192|193|194|195|196|197|198|199|200) echo "roundtrip" ;;
    202|203|204|205|206|209|210|211|212|213|214|215) echo "roundtrip" ;;
    222|223|224|225|226|227|228|229|230|231|232|233|234|235|236|237|238|239|240|241|242|243|244|245) echo "scenarios" ;;
    246|247|248|249|250|251|252|253|254|255|256) echo "compare" ;;
    257|258|259) echo "parity" ;;
    260|273|274|275|276|400) echo "lint" ;;
    261|262|263|264|265|266|267|268|269) echo "parityreport" ;;
    270|271|272) echo "usage" ;;
    277|278|279|280|281|282|283) echo "stagewt" ;;
    284) echo "paritysuite" ;;
    285|286|287|288) echo "reviewstage" ;;
    289|290|291|292|293|294) echo "extrun" ;;
    401|402|403|404|405|406|407) echo "extrun" ;;
    408|409) echo "scenarios" ;;
    410|411) echo "extrun" ;;
    413|414|415|416|417|418|419|420|421|422|423|424|425|426|427|428|429|430|431|432|433|434|435|436|437|438|439|440|442|443|444|445|446|447) echo "extrun" ;;
    441) echo "lint" ;;
    448|449|451) echo "extrun" ;;
    450) echo "lint" ;;
    452|453) echo "parityreport" ;;
    454) echo "lint" ;;
    455) echo "extrun" ;;
    456|457|458|459|460|461|462|463|464|465|466|467|468|469) echo "scenarios" ;;
    470) echo "lint" ;;
    471) echo "extrun" ;;
    472|473|474|475|476|477|478|479|480|481|482|483|484|485|486|487|488|489|490|491|492|493) echo "extrun" ;;
    494|495|496) echo "roundtrip" ;;
    497|498|499|500|501|502|503|504|505) echo "extrun" ;;
    296|297|298|299|300|301|302|304) echo "roundtrip" ;;
    306|307|308|309|310|311|312|313|314|315|316|317|318|319|320) echo "stagewt" ;;
    321|322|323|324|325|326|327|328) echo "scenarios" ;;
    329|330|331) echo "compare" ;;
    332|333|334|335|336) echo "parityreport" ;;
    337|338|339|340|341|342) echo "patchcheck" ;;
    343) echo "stagewt" ;;
    344) echo "stagewt" ;;
    345) echo "stagewt" ;;
    346) echo "stagewt" ;;
    350) echo "stagewt" ;;
    351) echo "stagewt" ;;
    353) echo "patchcheck" ;;
    354) echo "patchcheck" ;;
    356) echo "patchcheck" ;;
    357) echo "compare" ;;
    358) echo "compare" ;;
    359) echo "compare" ;;
    361) echo "scenarios" ;;
    362) echo "scenarios" ;;
    363) echo "stagewt" ;;
    364) echo "stagewt" ;;
    365) echo "stagewt" ;;
    366) echo "stagewt" ;;
    367) echo "stagewt" ;;
    368) echo "stagewt" ;;
    369) echo "stagewt" ;;
    370) echo "patchcheck" ;;
    371) echo "patchcheck" ;;
    372) echo "patchcheck" ;;
    373) echo "compare" ;;
    374) echo "compare" ;;
    375) echo "scenarios" ;;
    376) echo "scenarios" ;;
    377) echo "scenarios" ;;
    378) echo "scenarios" ;;
    379) echo "patchcheck" ;;
    380) echo "patchcheck" ;;
    381) echo "patchcheck" ;;
    382) echo "patchcheck" ;;
    383) echo "compare" ;;
    384) echo "compare" ;;
    385) echo "scenarios" ;;
    386) echo "scenarios" ;;
    387|388|389|390|391|392|393|394|395|396|397|398|399) echo "roundtrip" ;;
    *) echo "" ;;
  esac
}

# The test file behind a suite name — single owner of that mapping, used by the
# baseline-red reporting below as well as run_suite.
suite_file() {
  case "$1" in
    roundtrip) echo "test/roundtrip.sh" ;;
    scenarios) echo "test/workflow-scenarios.mjs" ;;
    extrun) echo "test/ext-run.sh" ;;
    compare) echo "test/compare-scenarios.mjs" ;;
    patchcheck) echo "test/patch-check.sh" ;;
    stagewt) echo "test/stage-worktree.sh" ;;
    parity) echo "test/parity-scenarios.mjs" ;;
    paritysuite) echo "test/parity-suite.sh" ;;
    parityreport) echo "test/parity-report.sh" ;;
    reviewstage) echo "test/review-stage.sh" ;;
    usage) echo "test/usage-tally.sh" ;;
    lint) echo "test/lint.sh" ;;
    triagectx) echo "test/triage-context.sh" ;;
    *) echo "" ;;
  esac
}

# One-line suggested covering test for a SURVIVOR — filled in only for the two
# mutations the catalog predicts as survivors; empty otherwise.
mut_suggested_test() {
  case "$1" in
    4) echo "roundtrip.sh: pre-seed CLAUDE_DIR/agents/ with a non-triage-owned triage-*.md (e.g. a user-authored 'triage-mine.md'), run uninstall, assert it still exists (glob-revert would delete it)." ;;
    10) echo "add a test/drift-check.sh sandbox case: point CLAUDE_DIR at a dir missing an installed file, run drift.sh, assert exit code is non-zero (glob/line-removal would leave it 0)." ;;
    *) echo "" ;;
  esac
}

# -----------------------------------------------------------------------------
# Generic anchor-based mutation helpers. Anchors are fixed strings (grep -F),
# so mutations survive unrelated edits shifting line numbers elsewhere in the
# file — the location is discovered at run time, never hardcoded.
# -----------------------------------------------------------------------------

# Print the 1-based line number of the first line containing fixed string $2
# in file $1. Prints nothing if not found.
find_anchor() {
  grep -nF -- "$2" "$1" 2>/dev/null | head -n 1 | cut -d: -f1
}

# Delete N lines starting at the line matching a fixed-string anchor.
# $1 = file, $2 = anchor, $3 = number of lines to delete.
mut_delete_block() {
  local file anchor n start end
  file="$1"
  anchor="$2"
  n="$3"
  start=$(find_anchor "$file" "$anchor")
  if [ -z "$start" ]; then
    return 1
  fi
  end=$((start + n - 1))
  # Write back via `cat >` (not `mv`) so the EXISTING file's permission bits
  # (notably the executable bit on install.sh/uninstall.sh/statusline.sh/drift.sh)
  # are preserved — a fresh awk-output tmp file would get the umask's default
  # mode, silently stripping +x and turning every mutation into a false
  # "permission denied" kill instead of exercising the actual bug.
  awk -v s="$start" -v e="$end" 'NR < s || NR > e' "$file" > "$file.mtmp" && cat "$file.mtmp" > "$file" && rm -f "$file.mtmp"
}

# Replace N lines starting at a fixed-string anchor with the contents of a
# replacement file (each line of which is printed verbatim, no escaping needed).
# $1 = file, $2 = anchor, $3 = number of lines to replace, $4 = replacement file.
mut_replace_block() {
  local file anchor n rep start end
  file="$1"
  anchor="$2"
  n="$3"
  rep="$4"
  start=$(find_anchor "$file" "$anchor")
  if [ -z "$start" ]; then
    return 1
  fi
  end=$((start + n - 1))
  awk -v s="$start" -v e="$end" -v repfile="$rep" '
    BEGIN {
      rn = 0
      while ((getline line < repfile) > 0) { rn++; rl[rn] = line }
    }
    NR < s { print; next }
    NR == s { for (i = 1; i <= rn; i++) print rl[i]; next }
    NR > s && NR <= e { next }
    { print }
  ' "$file" > "$file.mtmp" && cat "$file.mtmp" > "$file" && rm -f "$file.mtmp"
}

# -----------------------------------------------------------------------------
# apply_mutation ID DEST_REPO_DIR — mutate the one file $DEST_REPO_DIR/$(mut_file
# ID) in place. Returns 1 (and prints nothing) if the anchor could not be found,
# which the caller treats as a harness ERROR (mutation did not apply).
# -----------------------------------------------------------------------------
apply_mutation() {
  local id dest target rep
  id="$1"
  dest="$2"
  target="$dest/$(mut_file "$id")"
  rep="$WORK_ROOT/rep-$id.txt"

  case "$id" in
    1)
      # install.sh: delete the 3-line trailing-newline guard before the pointer append.
      mut_delete_block "$target" \
        '  if [ -s "$CLAUDE_MD" ] && [ -n "$(tail -c1 "$CLAUDE_MD")" ]; then' 3
      ;;
    2)
      # install.sh: delete the 3-line upfront `jq empty` validation.
      mut_delete_block "$target" 'if [ -f "$SETTINGS" ]; then' 3
      ;;
    3)
      # install.sh: apply_settings body -> plain mv (drop symlink handling).
      printf '  mv "$1" "$SETTINGS"\n' > "$rep"
      mut_replace_block "$target" \
        '  if [ -L "$SETTINGS" ]; then cat "$1" > "$SETTINGS" && rm -f "$1"; else mv "$1" "$SETTINGS"; fi' 1 "$rep"
      ;;
    4)
      # uninstall.sh: per-name loop -> glob rm (4 lines -> 1 line).
      printf 'rm -f "$CLAUDE_DIR"/agents/triage-*.md\n' > "$rep"
      mut_replace_block "$target" 'for a in $AGENTS; do' 4 "$rep"
      ;;
    5)
      # uninstall.sh: drop the permissions.deny cleanup line from the jq filter.
      mut_delete_block "$target" \
        '    | (if .permissions.deny  then .permissions.deny  -= $fable   else . end)' 1
      ;;
    6)
      # statusline.sh: case-guard (9 lines, `case ... esac`) -> bare `[ "$PCT" -ge 60 ]`.
      cat > "$rep" <<'MUT6'
if [ "$PCT" -ge 60 ]; then
  CTX=$(printf '\033[1;31m⚠ CONTEXT %s%%\033[0m' "$PCT")
else
  CTX=$(printf 'ctx %s%%' "$PCT")
fi
MUT6
      mut_replace_block "$target" 'case "$PCT" in' 9 "$rep"
      ;;
    7)
      # triage-exec.js: assess()'s tri-state incomplete flag -> always false, so a dead
      # gate (or a plan that gated nothing at all) is reported as a clean pass.
      printf '    incomplete: false, // MUTATED: incomplete tri-state disabled\n' > "$rep"
      mut_replace_block "$target" \
        '    incomplete: rcs.some(rc => rc == null)' 1 "$rep"
      ;;
    8)
      # triage-exec.js: disable the gate retry surgically — the retry condition
      # becomes `if (false)`, so the gate is tried once and null is returned
      # immediately. 1-line replace: robust to surrounding runGate changes
      # (a 9-line block replace went stale when budget logic reshaped runGate).
      printf '    if (false) { // MUTATED: retry disabled\n' > "$rep"
      mut_replace_block "$target" '    if (!live(out) && !ceilinged) {' 1 "$rep"
      ;;
    9)
      # triage-exec.js: matchedFiles() -> always [] (3 lines -> 3 lines).
      {
        printf 'function matchedFiles(r, text) {\n'
        printf '  return []\n'
        printf '}\n'
      } > "$rep"
      mut_replace_block "$target" 'function matchedFiles(r, text) {' 3 "$rep"
      ;;
    10)
      # drift.sh: drop UNEXPECTED_DRIFT=1 from the MISSING branch (first occurrence
      # only — the FORKED branch's own UNEXPECTED_DRIFT=1 must survive untouched).
      mut_delete_block "$target" '      UNEXPECTED_DRIFT=1' 1
      ;;
    11)
      # triage-exec.js: bad() stops throwing, so a malformed plan is no longer
      # rejected before any spawn (3 lines -> 3 lines).
      {
        printf 'function bad(msg) {\n'
        printf '  return  // MUTATED: args validation disabled\n'
        printf '}\n'
      } > "$rep"
      mut_replace_block "$target" 'function bad(msg) {' 3 "$rep"
      ;;
    12)
      # triage-cache-segment.sh: WARM_RAW's explicit true/false jq filter ->
      # `// empty`, which jq treats a literal `false` as absent under — a cold
      # cache (warm:false) is then indistinguishable from warm being missing,
      # so the segment silently renders nothing instead of "cache N% cold".
      printf "WARM_RAW=\$(printf '%%s' \"\$input\" | jq -r '.prompt_cache.warm // empty' 2>/dev/null) # MUTATED: swallows false\n" > "$rep"
      mut_replace_block "$target" \
        "WARM_RAW=\$(printf '%s' \"\$input\" | jq -r 'if .prompt_cache.warm == true then \"true\" elif .prompt_cache.warm == false then \"false\" else empty end' 2>/dev/null)" \
        1 "$rep"
      ;;
    15)
      # ext-run.sh: deny_check's path match goes from component equality
      # (*/"$name"/*) to substring (*"$name"*) — the classic over-broad-glob bug.
      # A sibling repo whose name merely CONTAINS a deny-listed name is then
      # refused, and the deny-list stops meaning "this repo" and starts meaning
      # "any path spelling it anywhere".
      cat > "$rep" <<'MUT15'
      *"$name"*) die "REFUSED: $p$why is under a deny-listed repo ('$name') - $VENDOR must never read it." "$E_REFUSED" ;; # MUTATED: substring match
MUT15
      mut_replace_block "$target" \
        '      */"$name"/*) die "REFUSED: $p$why is under a deny-listed repo' 1 "$rep"
      ;;
    17)
      # triage-exec.js: runOn()'s no-work fallback is hard-coded to builder (the
      # pre-Wave-12 overflow->builder rule) instead of the external step's own level,
      # so a codex quick/deep/top subtask comes back on the wrong Claude agent.
      cat > "$rep" <<'MUT17'
    const onClaude = { level: 'builder', vendor: 'claude', effort: step.effort } // MUTATED: fallback hard-coded to builder
MUT17
      mut_replace_block "$target" \
        "    const onClaude = { level: step.level, vendor: 'claude', effort: step.effort }" 1 "$rep"
      ;;
    18)
      # install.sh: check_force_override returns before warning about either
      # source of CLAUDE_CODE_SUBAGENT_MODEL_FORCE. Mutating the function's
      # OPENING line (not its body) keeps the anchor stable across later edits
      # to the warning text itself.
      cat > "$rep" <<'MUT18'
check_force_override() { # MUTATED: FORCE warning suppressed
  return 0
MUT18
      mut_replace_block "$target" 'check_force_override() {' 1 "$rep"
      ;;
    19)
      # install.sh: the single owner of the legacy-default decision always answers
      # "not legacy", so a settings.json still at an old installer default keeps it
      # forever. Opening-line anchor, as in 18, so the loop body can change freely.
      cat > "$rep" <<'MUT19'
is_legacy_subagent_model() { # MUTATED: legacy upgrade disabled
  return 1
MUT19
      mut_replace_block "$target" 'is_legacy_subagent_model() {' 1 "$rep"
      ;;
    20)
      # install.sh: the jq merge loses its upgrade arm and goes back to the
      # pre-migration "only when unset" line. The helper still says "legacy", so
      # --dry-run keeps promising an upgrade the real write never performs.
      cat > "$rep" <<'MUT20'
  (if (.env.CLAUDE_CODE_SUBAGENT_MODEL // null) == null then .env.CLAUDE_CODE_SUBAGENT_MODEL = $m else . end)
MUT20
      mut_replace_block "$target" \
        '  (if (.env.CLAUDE_CODE_SUBAGENT_MODEL // null) == null or $up == "1" then' 1 "$rep"
      ;;
    21)
      # uninstall.sh: the removal loses its "still equals the marker" half, so a
      # model the user repointed after install is deleted with the marker.
      cat > "$rep" <<'MUT21'
    | (if $mark != null then del(.env.CLAUDE_CODE_SUBAGENT_MODEL) else . end)
MUT21
      mut_replace_block "$target" \
        '    | (if $mark != null and (.env.CLAUDE_CODE_SUBAGENT_MODEL // null) == $mark then' 1 "$rep"
      ;;
    22)
      # triage-exec.js: delete redoStep()'s deep@max arm. An ESCALATE on a deep
      # attempt below max effort then falls through to nextTier() and spawns Fable
      # directly — the rubric's "only from a failed Opus@max attempt" is lost.
      mut_delete_block "$target" "  if (r.level === 'deep' && !ranMax(r)) return { level: 'deep', vendor, effort: 'max'," 1
      ;;
    23)
      # triage-exec.js: runFable()'s afterMax guard never fires, so Fable being
      # unavailable after a failed deep@max attempt re-runs that same deep@max
      # attempt as the "fallback" (the duplicate the guard exists to prevent).
      printf '  if (false) { // MUTATED: deep@max fallback always taken\n' > "$rep"
      mut_replace_block "$target" '  if (afterMax) {' 1 "$rep"
      ;;
    24)
      # ext-run.sh: resolve_tier's refusal for an absent tiers entry becomes a
      # per-vendor default model — exactly the "never fall back to a default"
      # the tiers contract forbids (a level removed for lost parity would still run).
      cat > "$rep" <<'MUT24'
    TIER_MODEL=gpt-6-sol; TIER_EFFORT=medium # MUTATED: default model fallback
MUT24
      mut_replace_block "$target" '    die "REFUSED: $TIERS has no $where entry' 1 "$rep"
      ;;
    25)
      # ext-run.sh: delete codex's 3-line empty-final-message gate. rc 0 with an
      # empty -o file is then reported as a pass with an empty answer.
      mut_delete_block "$target" '  if [ ! -s "$LASTMSG" ]; then' 3
      ;;
    26)
      # ext-run.sh: deny_check returns early for codex — clip-creator, the
      # CODEX_DENY_REPOS names and .codex-deny markers all stop refusing.
      # Opening-line anchor, as in 18, so the body can change freely.
      cat > "$rep" <<'MUT26'
deny_check() { [ "$VENDOR" = "codex" ] && return 0 # MUTATED: deny check skipped for codex
MUT26
      mut_replace_block "$target" 'deny_check() { # $1 = path. exits E_REFUSED on a hit.' 1 "$rep"
      ;;
    28)
      # triage-exec.js: the codex arm of the danger guard keeps its level lift but
      # loses codexDangerEffort(), so danger work runs on codex at whatever effort the
      # plan (or the tiers default) says — quick@low becomes deep@low.
      cat > "$rep" <<'MUT28'
    if (vendor === 'codex') { level = atLeast(level, 'deep') } // MUTATED: codex danger effort floor dropped
MUT28
      mut_replace_block "$target" \
        "    if (vendor === 'codex') { level = atLeast(level, 'deep'); effort = codexDangerEffort(level, effort) }" 1 "$rep"
      ;;
    29)
      # triage-exec.js: redoStep() keeps the failed result's vendor, so a codex
      # attempt that failed verification is re-run on the SAME external vendor —
      # the sideways retry the ladder forbids.
      cat > "$rep" <<'MUT29'
  const vendor = r.vendor // MUTATED: retried sideways on the same vendor
MUT29
      mut_replace_block "$target" "  const vendor = 'claude' // every redo runs on Claude" 1 "$rep"
      ;;
    31)
      # triage-compare.js: grade() trusts the candidate's own `CHECK rc=` line — the
      # exact thing the bake-off exists to avoid (a candidate that claims green but
      # whose patch fails patch-check's independent run would be reported as a pass).
      cat > "$rep" <<'MUT31'
  const status = r.selfRc === 0 ? 'pass' : 'fail' // MUTATED: graded from the self-report
MUT31
      mut_replace_block "$target" "  const status = pc.applies === true && pc.rc === 0 ? 'pass' : 'fail'" 1 "$rep"
      ;;
    32)
      # patch-check.sh: the single owner of worktree removal returns at once, so
      # every graded patch leaves a worktree dir and its .git/worktrees entry behind
      # in the CALLER's repo. Opening-line anchor, as in 18.
      cat > "$rep" <<'MUT32'
cleanup_wt() { return 0 # MUTATED: worktree cleanup skipped
MUT32
      mut_replace_block "$target" 'cleanup_wt() {' 1 "$rep"
      ;;
    33)
      # install.sh: the pre-fix condition — the fork skip fires under --files-only
      # only, so a bare install overwrites a personal triage.md fork (found live
      # 2026-09-23; only a .bak-triage copy survived).
      cat > "$rep" <<'MUT33'
  if [ "$FILES_ONLY" -eq 1 ] && is_ignored "$rel" && [ -e "$dst" ]; then # MUTATED: fork skip limited to --files-only
MUT33
      mut_replace_block "$target" '  if is_ignored "$rel" && [ -e "$dst" ]; then' 1 "$rep"
      ;;
    34)
      # triage-compare.js: drop the outDir-under-repo entry-contract check (5 lines,
      # the whole if-block) — a patch written under repo would then dirty the tree.
      mut_delete_block "$target" 'if (isAbsPath(args.repo) && isAbsPath(args.outDir)) {' 5
      ;;
    36)
      # triage-compare.js: drop the external-candidate-needs-files entry-contract
      # check (3 lines) — a non-claude candidate with no files spawns anyway and
      # triage-external refuses it mid-run instead of the plan failing up front.
      mut_delete_block "$target" "if (candidates.some(c => c.vendor !== 'claude') && files.length === 0) {" 3
      ;;
    37)
      # triage-compare.js: the pre-staging header — WORKDIR is the real repo, so a
      # wrapper that drops a flag (found live 2026-09-23) lets ext-run apply the
      # candidate's patch into the caller's tree and the next candidate sees it.
      cat > "$rep" <<'MUT37'
    ` WORKDIR=${repo}` // MUTATED: real repo as WORKDIR
MUT37
      mut_replace_block "$target" '    ` WORKDIR=${c.worktree}`' 1 "$rep"
      ;;
    38)
      # triage-compare.js: leakState() is bypassed — whatever leakcheck reported,
      # the run is treated as clean and every grade stands.
      cat > "$rep" <<'MUT38'
const leakInfo = { leak: false, baseMoved: false, detail: null } // MUTATED: leakcheck result ignored
MUT38
      mut_replace_block "$target" 'const leakInfo = leakState(gr && leakLine(gr.leakcheckLine))' 1 "$rep"
      ;;
    39)
      # stage-worktree.sh: `git add -u` stages modifications and deletions only, so
      # every file a candidate CREATED is missing from its patch.
      cat > "$rep" <<'MUT39'
  git -C "$WT" add -u >/dev/null 2>&1 || { rm -f "$sl"; diff_fail "git add -u failed in $WT"; } # MUTATED: untracked files omitted
MUT39
      mut_replace_block "$target" '  git -C "$WT" add -A >/dev/null 2>&1 || { rm -f "$sl"; diff_fail "git add -A failed in $WT"; }' 1 "$rep"
      ;;
    40)
      # ext-run.sh: deny_check stops checking the main worktree of the path's
      # repository — only the path itself is checked, so a linked worktree staged
      # outside a deny-listed repo (triage-compare's layout) is handed to the CLI.
      cat > "$rep" <<'MUT40'
  : # MUTATED: common-dir deny check dropped
MUT40
      mut_replace_block "$target" '  if [ -n "$main" ] && [ "$main" != "$p" ]; then deny_check_path "$main"' 1 "$rep"
      ;;
    41)
      # triage-parity.js: every non-pass/fail status except skipped is tallied as
      # a fail, so unavailable/denied/invalid/unresolved runs push a candidate
      # towards the stop rule.
      cat > "$rep" <<'MUT41'
        else if (r.status !== 'skipped') pb.fail++ // MUTATED: unavailable counted as fail
MUT41
      mut_replace_block "$target" "        else if (r.status !== 'skipped') pb.other++" 1 "$rep"
      ;;
    42)
      # triage-parity.js: a cleared band no longer resets the failed-band streak,
      # so failures need not be consecutive to stop a candidate.
      cat > "$rep" <<'MUT42'
    if (pb.rate >= passRate) { s.highest = Math.max(s.highest, b); continue } // MUTATED: streak not reset
MUT42
      mut_replace_block "$target" '    if (pb.rate >= passRate) { s.streak = 0; s.highest = Math.max(s.highest, b); continue }' 1 "$rep"
      ;;
    43)
      # parity-report.sh: direction() stops telling cheaper from pricier — every
      # ranked challenger goes through the cheaper (Wilson-bound) rule.
      cat > "$rep" <<'MUT43'
    else "cheaper" end; # MUTATED: cheapness order ignored
MUT43
      mut_replace_block "$target" '    elif $kc < $ki then "cheaper" elif $kc > $ki then "pricier" else "unranked" end;' 1 "$rep"
      ;;
    44)
      # parity-suite.sh: the 11-line propagation block (comment + loop) is gone,
      # so no .<vendor>-deny marker is written next to the clone.
      cat > "$rep" <<'MUT44'
  : # MUTATED: deny markers not propagated
MUT44
      mut_replace_block "$target" '  # Propagate: any deny status of the source becomes a marker next to the clone.' 11 "$rep"
      ;;
    45)
      # parity-suite.sh: the ref-deletion loop after the orphan commit is
      # skipped, so a generator source's own branch (and any other ref) stays
      # in the materialized repo — its history is no longer discarded.
      cat > "$rep" <<'MUT45'
  : # MUTATED: source history/refs kept
MUT45
      mut_replace_block "$target" '  for r in $(git -C "$MAT_REPO" for-each-ref --format='"'"'%(refname)'"'"' refs/heads refs/tags refs/remotes); do' 3 "$rep"
      ;;
    46)
      # triage-parity.js: the MODEL= header line for an external review
      # candidate is dropped, so its read-mode spawn falls back to
      # triage-cross-reviewer's mode-default model instead of the candidate's own.
      cat > "$rep" <<'MUT46'
      '' + // MUTATED: MODEL line dropped for external review candidates
MUT46
      mut_replace_block "$target" "      (c.model ? \`MODEL=\${c.model}\n\` : '') +" 1 "$rep"
      ;;
    47)
      # triage-compare.js: grade() stops voiding grades on an UNKNOWN leak state —
      # only an explicit LEAK invalidates, so a leakcheck that errored lets every
      # checks-green candidate through as a pass.
      cat > "$rep" <<'MUT47'
  // MUTATED: unknown leak state accepted
MUT47
      mut_replace_block "$target" "  if (leakInfo.leak !== false && gr) return Object.assign({}, g, { status: 'invalid'" 1 "$rep"
      ;;
    48)
      # patch-check.sh: the overlay copy failure is logged and ignored again (the
      # pre-fix behaviour): the check runs with the hidden tests missing.
      cat > "$rep" <<'MUT48'
    cp -R "$OVERLAY"/. "$WT"/ 2>> "$log" || echo "patch-check: overlay copy failed" >> "$log" # MUTATED: overlay failure ignored
MUT48
      mut_replace_block "$target" '    if ! cp -R "$OVERLAY"/. "$WT"/ 2>> "$log"; then' 5 "$rep"
      ;;
    49)
      # ext-run.sh: the top-level unset of the git redirection variables is gone.
      cat > "$rep" <<'MUT49'
: # MUTATED: git env not cleared
MUT49
      mut_replace_block "$target" 'unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE' 1 "$rep"
      ;;
    50)
      # ext-run.sh: resolve_path reverts to resolving only the PARENT dir of a
      # file, so a symlink's own target is never judged.
      cat > "$rep" <<'MUT50'
resolve_path() { # MUTATED: symlink resolved only at parent
  local d
  if [ -d "$1" ]; then (cd "$1" 2>/dev/null && pwd -P) || echo "$1"
  elif [ -f "$1" ]; then
    d=$(cd "$(dirname "$1")" 2>/dev/null && pwd -P) || d=$(dirname "$1")
    echo "$d/$(basename "$1")"
  else echo "$1"
  fi
}
MUT50
      mut_replace_block "$target" 'resolve_path() { # $1 = path -> absolute physical path' 14 "$rep"
      ;;
    51)
      # ext-run.sh: the 3-way apply is attempted without the conflict pre-check,
      # so a conflicting merge writes markers into the caller's tree.
      cat > "$rep" <<'MUT51'
  if true; then # MUTATED: conflicting 3-way apply not pre-checked
MUT51
      mut_replace_block "$target" '  if LC_ALL=C git -C "$BUILD_REPO" apply --3way --check "$OUTPUT" >"$chk3" 2>&1' 1 "$rep"
      ;;
    52)
      # parity-report.sh: need() always says 0 more runs are needed.
      cat > "$rep" <<'MUT52'
def need($n): 0; # MUTATED: minN ignored
MUT52
      mut_replace_block "$target" 'def need($n): if $n >= $minN then 0 else $minN - $n end;' 1 "$rep"
      ;;
    53)
      # parity-report.sh: the cheaper rule compares the point rate, not the
      # Wilson 95% lower bound.
      cat > "$rep" <<'MUT53'
        (if $ch.rate >= $inc.rate - $tol - 1e-12 then .verdict = "propose" else .verdict = "keep" end) # MUTATED: point rate, not Wilson LB
MUT53
      mut_replace_block "$target" '        (if $ch.wilsonLB >= $inc.rate - $tol - 1e-12 then .verdict = "propose" else .verdict = "keep" end)' 1 "$rep"
      ;;
    54)
      # parity-report.sh: norm maps every non-graded status to "fail".
      cat > "$rep" <<'MUT54'
    else "fail" end; # MUTATED: non-graded status counted as fail
MUT54
      mut_replace_block "$target" '    else (if (KNOWN | index($s)) != null then $s else "unknown" end) end;' 1 "$rep"
      ;;
    55)
      # stage-worktree.sh: apply attempts the 3-way merge without the conflict
      # pre-check, so a conflicting patch writes markers into the caller's tree.
      cat > "$rep" <<'MUT55'
  if true; then # MUTATED: conflicting 3-way apply not pre-checked
MUT55
      mut_replace_block "$target" '  if git -C "$R" apply --3way --check "$PATCH" >"$chk3" 2>&1 && ! grep -qi '"'"'conflict'"'"' "$chk3"; then' 1 "$rep"
      ;;
    56)
      # ext-run.sh: codex is exec'd directly — the sandbox-exec wrapper (and so
      # the whole OS confinement) is gone, while codex's own sandbox stays
      # bypassed. The preflight still passes; only the real run is unconfined.
      cat > "$rep" <<'MUT56'
    exec "$ENV_BIN" -i "${CLI_ENV[@]}" "$CODEX_REAL" "$@" ) < "$PROMPT" > "$EVENTS" 2> "$ERRLOG" & # MUTATED: codex run without sandbox-exec
MUT56
      mut_replace_block "$target" '    exec "$ENV_BIN" -i "${CLI_ENV[@]}" "$SANDBOX_EXEC" -f "$PROFILE" "$CODEX_REAL" "$@" ) < "$PROMPT" > "$EVENTS" 2> "$ERRLOG" &' 1 "$rep"
      ;;
    57)
      # ext-run.sh: $HOME is re-allowed as a subpath instead of a literal, so the
      # deny of every read under $HOME is undone: ~/projects is readable again.
      cat > "$rep" <<'MUT57'
    printf '(allow file-read* (subpath %s) (subpath %s) (subpath %s) (subpath %s)' \
MUT57
      mut_replace_block "$target" "    printf '(allow file-read* (literal %s) (subpath %s) (subpath %s) (subpath %s)' \\" 1 "$rep"
      ;;
    58)
      # ext-run.sh: the audit line gains the command's aggregated_output.
      cat > "$rep" <<'MUT58'
         exitCode: (.exit_code | if type == "number" then . else null end), output: .aggregated_output}' 2>/dev/null) # MUTATED: audit records aggregated_output
MUT58
      mut_replace_block "$target" "         exitCode: (.exit_code | if type == \"number\" then . else null end)}' 2>/dev/null)" 1 "$rep"
      ;;
    60)
      # ext-run.sh: the deny-by-default write rule is rolled back to the
      # pre-review one — writes denied only under $HOME, the temp dirs and the
      # stage, allowed by default everywhere else.
      cat > "$rep" <<'MUT60'
    printf '(deny file-write* (subpath %s) (subpath "/private/tmp") (subpath "/private/var/folders") (subpath %s))\n' "$(sbpl_q "$HOME_P")" "$(sbpl_q "$STAGE_ABS")" # MUTATED: writes allowed by default
MUT60
      mut_replace_block "$target" "    printf '(deny file-write* (subpath \"/\"))\\n'" 1 "$rep"
      ;;
    61)
      # ext-run.sh: reads are denied under $HOME only again — the temp dirs
      # (other stages, patches, Claude scratchpads) are readable.
      cat > "$rep" <<'MUT61'
    printf '(deny file-read* (subpath %s))\n' "$(sbpl_q "$HOME_P")" # MUTATED: temp-dir reads open
MUT61
      mut_replace_block "$target" "    printf '(deny file-read* (subpath %s) (subpath \"/private/tmp\")" 1 "$rep"
      ;;
    62)
      # ext-run.sh: the preflight's sandboxed command writes only its first
      # argument (the stage-root canary); the outside canary is never attempted.
      cat > "$rep" <<'MUT62'
  ( cd "$RUNDIR_ABS" && export TMPDIR="$CX/tmp" && exec "$SANDBOX_EXEC" -f "$PROFILE" /bin/sh -c 'true > "$1"; exit 0' sh "$canary" "$outside" ) \
MUT62
      mut_replace_block "$target" "/bin/sh -c 'true > \"\$1\"; true > \"\$2\"; exit 0' sh \"\$canary\" \"\$outside\" ) \\" 1 "$rep"
      ;;
    63)
      # patch-check.sh: the unmapped-variable refusal is gone — a check naming a
      # $PARITY_ variable the env map lacks runs anyway (with "null" exported).
      cat > "$rep" <<'MUT63'
  : # MUTATED: unmapped PARITY_ variable silently ignored
MUT63
      mut_replace_block "$target" '  [ -z "$unmapped" ] || usage "unmapped PARITY_ variable(s) referenced by the check: ${unmapped% } (env map $map)"' 1 "$rep"
      ;;
    64)
      # triage-parity.js: only build tasks are re-fingerprinted after grading.
      cat > "$rep" <<'MUT64'
  if (mat.fp.source === 'git' && rows.length && !leakAbort && t.kind === 'build') rows = await sourceGuard(tm, b, rows) // MUTATED: fingerprint skipped for review tasks
MUT64
      mut_replace_block "$target" "  if (mat.fp.source === 'git' && rows.length && !leakAbort) rows = await sourceGuard(tm, b, rows)" 1 "$rep"
      ;;
    65)
      # triage-parity.js: the judge instruction names the materialized repo again.
      cat > "$rep" <<'MUT65'
  const ONLY_TWO = 'Read only these two files; do not cd anywhere or read, list or search any other path. You have no repository access: grade from the patch and the key alone.' + ` (The candidates worked in ${t.mat.repo}.)` // MUTATED: judge gets repo path
MUT65
      mut_replace_block "$target" "  const ONLY_TWO = 'Read only these two files; do not cd anywhere" 1 "$rep"
      ;;
    66)
      # patch-check.sh: the check inherits the caller's cache/temp locations.
      cat > "$rep" <<'MUT66'
  ( cd "$WT" && unset "${SOURCE_BOUND_ENV[@]}" && eval "$ENV_LINES" && exec bash -c "$2" ) >> "$1" 2>&1 < /dev/null & # MUTATED: cache env not set
MUT66
      mut_replace_block "$target" '  ( cd "$WT" && unset "${SOURCE_BOUND_ENV[@]}" && export XDG_CACHE_HOME="$CACHE" TMPDIR="$CACHE" GRANTFORGE_CACHE_DIR="$CACHE" && eval "$ENV_LINES" && exec bash -c "$2" ) >> "$1" 2>&1 < /dev/null &' 1 "$rep"
      ;;
    67)
      # review-stage.sh: split_hard lets a TRACKED path through (hard excludes
      # behave like .gitignore, which never un-tracks a committed file).
      cat > "$rep" <<'MUT67'
    if ! git -C "$R" ls-files --error-unmatch -- "$rel" >/dev/null 2>&1 && pat=$(hard_match "$rel"); then printf '%s\t%s\n' "$rel" "$pat" >> "$3"; continue; fi # MUTATED: hard exclude skipped for tracked paths
MUT67
      mut_replace_block "$target" '    if pat=$(hard_match "$rel"); then printf' 1 "$rep"
      ;;
    68)
      # triage-compare.js: each blind item carries its anonymized provenance.
      cat > "$rep" <<'MUT68'
  const blindItem = it => JSON.stringify({ id: it.id, file: it.file, line: it.line, severity: it.severity, category: it.category, claim: it.claim, evidence: it.evidence, suggestedFix: it.suggestedFix, reportedBy: it.prov }) // MUTATED: adjudicator sees provenance
MUT68
      mut_replace_block "$target" '  const blindItem = it => JSON.stringify({ id: it.id,' 1 "$rep"
      ;;
    69)
      # triage-compare.js: disputed items score as real.
      cat > "$rep" <<'MUT69'
  const isReal = it => it.verdict === 'real' || it.verdict === 'disputed' // MUTATED: disputed counted as real
MUT69
      mut_replace_block "$target" "  const isReal = it => it.verdict === 'real'" 1 "$rep"
      ;;
    70)
      # ext-run.sh: a symlink leaving the --input-dir tree is let through.
      cat > "$rep" <<'MUT70'
      *) : ;; # MUTATED: input-dir follows an outside symlink
MUT70
      mut_replace_block "$target" '      *) die "REFUSED: --input-dir $real holds a symlink that leaves it' 1 "$rep"
      ;;
    71)
      # ext-run.sh: codex gets the caller's schema verbatim, not the strict form.
      cat > "$rep" <<'MUT71'
  cp "$SCHEMA_ORIG" "$SCHEMA_FILE" # MUTATED: schema passed to codex un-normalized
MUT71
      mut_replace_block "$target" '  jq -c "$STRICT_SCHEMA_JQ" "$SCHEMA_ORIG" > "$SCHEMA_FILE"' 1 "$rep"
      ;;
    72)
      # triage-compare.js: an extension adjudicates every item, prior ones included.
      cat > "$rep" <<'MUT72'
  const toJudge = items // MUTATED: extend re-adjudicates attached items
MUT72
      mut_replace_block "$target" '  const toJudge = prior ? items.filter(it => newIds.has(it.id)) : items' 1 "$rep"
      ;;
    73)
      # triage-compare.js: supersedes is ignored — the prior row keeps its status.
      cat > "$rep" <<'MUT73'
    status: p.status, // MUTATED: superseded reviewer still scored
MUT73
      mut_replace_block "$target" "    status: supersededSet.has(p.label) || p.status === 'superseded' ? 'superseded' : p.status," 1 "$rep"
      ;;
    74)
      # triage-compare.js: the codex header loses its TIMEOUT line.
      cat > "$rep" <<'MUT74'
    return `VENDOR=${c.vendor}\nMODE=read\nMODEL=${c.model}\nEFFORT=${c.effort}\nINPUT_DIR=${dir}\nPROMPT_BYTES=${promptBytes}\n` + // MUTATED: codex spawned without TIMEOUT
MUT74
      mut_replace_block "$target" '    return `VENDOR=${c.vendor}\nMODE=read\nMODEL=${c.model}\nEFFORT=${c.effort}\nINPUT_DIR=${dir}\nTIMEOUT=${timeout}' 1 "$rep"
      ;;
    75)
      # triage-exec.js: the weekly pause never trips.
      cat > "$rep" <<'MUT75'
const bakeoffPaused = false // MUTATED: weekly pause ignored
MUT75
      mut_replace_block "$target" 'const bakeoffPaused = !!bo && (weeklyUnknown || bo.weeklyPct >= bo.tuning.pauseAtWeeklyPct)' 1 "$rep"
      ;;
    76)
      # triage-exec.js: bakeoffPick() loses its sample threshold.
      cat > "$rep" <<'MUT76'
  // MUTATED: sample threshold dropped
MUT76
      mut_replace_block "$target" "  if (!(draw(key) < rate)) return Object.assign({ skip: 'not-sampled' }, rateRec)" 1 "$rep"
      ;;
    77)
      # triage-exec.js: bakeoffChoice() never falls back to a passing challenger.
      cat > "$rep" <<'MUT77'
  // MUTATED: challenger fallback dropped
MUT77
      mut_replace_block "$target" "  if (ch.status === 'pass' && realDiff(ch)) return { apply: 'challenger', cand: ch, planned: p }" 1 "$rep"
      ;;
    78)
      # triage-exec.js: runBakeoff() no longer treats leak:true as an abort.
      cat > "$rep" <<'MUT78'
  if (false) { // MUTATED: LEAK abort dropped
MUT78
      mut_replace_block "$target" '  if (res && res.leak === true) {' 1 "$rep"
      ;;
    79)
      # triage-exec.js: the dirty-files guard only checks that the agent replied.
      cat > "$rep" <<'MUT79'
  if (!dirty) { // MUTATED: dirty files not checked
MUT79
      mut_replace_block "$target" "  if (!dirty || dirty.rc !== 0 || dirty.porcelain.length) {" 1 "$rep"
      ;;
    80)
      # triage-exec.js: bakeoffPick()'s challenger pool drops the codex danger floor.
      cat > "$rep" <<'MUT80'
      true && // MUTATED: danger floor on challengers dropped
MUT80
      mut_replace_block "$target" "      !(st.danger && v === 'codex' && !meetsCodexDangerFloor(st.level, c.effort)) &&" 1 "$rep"
      ;;
    81)
      # triage-exec.js: report() adds the bake-off fields unconditionally.
      cat > "$rep" <<'MUT81'
    ...bakeoffReport(), // MUTATED: bake-off fields without args.bakeoff
MUT81
      mut_replace_block "$target" '    ...(bakeoffOn ? bakeoffReport() : {}),' 1 "$rep"
      ;;
    82)
      # parity-report.sh rates: "enough data" becomes "any data".
      cat > "$rep" <<'MUT82'
                 | if $g.n < 1 then "\($who) n=\($g.n) < \($minN)" # MUTATED: rates n check weakened
MUT82
      mut_replace_block "$target" '                 | if $g.n < $minN then "\($who) n=\($g.n) < \($minN)"' 1 "$rep"
      ;;
    83)
      # parity-report.sh rates: the CI-width gap is never raised.
      cat > "$rep" <<'MUT83'
                   elif false then "" # MUTATED: rates CI width ignored
MUT83
      mut_replace_block "$target" '                   elif ($g.wilsonUB - $g.wilsonLB) > $maxWidth + 1e-12 then' 1 "$rep"
      ;;
    84)
      # parity-report.sh rates: pending proposals are not gaps.
      cat > "$rep" <<'MUT84'
               ($proposals[] | select(false) # MUTATED: proposal does not force explore
MUT84
      mut_replace_block "$target" '               ($proposals[] | select(.level == $L and .vendor == $V)' 1 "$rep"
      ;;
    85)
      # triage-exec.js: bakeoffPick() samples at sampleRate whatever rates says.
      cat > "$rep" <<'MUT85'
  const rate = bo.tuning.sampleRate // MUTATED: rates ignored
MUT85
      mut_replace_block "$target" '  const rate = fromRates ? bo.rates[st.level] : bo.tuning.sampleRate' 1 "$rep"
      ;;
    86)
      # triage-exec.js inPlay(): the bake-off arm (an applied external patch) is dropped.
      cat > "$rep" <<'MUT86'
    false // MUTATED: applied external bake-off patch not in play
MUT86
      mut_replace_block "$target" '    bakeoffs.some(b => appliedVendor(b) === v)' 1 "$rep"
      ;;
    87)
      # parity-report.sh report: the group key collapses modelId back to model.
      cat > "$rep" <<'MUT87'
  [$rows | group_by([.level, .vendor, .model, .effort])[] # MUTATED: grouped by model, not modelId
MUT87
      mut_replace_block "$target" '  [$rows | group_by([.level, .vendor, .modelId, .effort])[]' 1 "$rep"
      ;;
    88)
      # parity-report.sh alias_at: an entry counts only AFTER its from date.
      cat > "$rep" <<'MUT88'
def alias_at($ah; $v; $m; $date): [(($ah[$v] // {})[$m | id_base] // [])[] | select(.from < $date)] | last | if . == null then null else .id end; # MUTATED: alias boundary exclusive
MUT88
      mut_replace_block "$target" 'def alias_at($ah; $v; $m; $date): [(($ah[$v] // {})[$m | id_base] // [])[] | select(.from <= $date)]' 1 "$rep"
      ;;
    89)
      # parity-report.sh FAMILY_ORDER: codex families pinned to one version's ids.
      cat > "$rep" <<'MUT89'
def FAMILY_ORDER: {"claude":["haiku","sonnet","opus","fable"],"codex":["gpt-6-luna","gpt-6-sol","gpt-6-astra"],"agy":["flash","pro"]}; # MUTATED: version-bound cheapness order
MUT89
      mut_replace_block "$target" 'def FAMILY_ORDER: {"claude":["haiku","sonnet","opus","fable"],"codex":["luna","sol","astra"],"agy":["flash","pro"]};' 1 "$rep"
      ;;
    90)
      # parity-report.sh backfill: every object row counts as unfilled.
      cat > "$rep" <<'MUT90'
    | def unfilled: type == "object"; # MUTATED: backfill refills filled rows
MUT90
      mut_replace_block "$target" '    | def unfilled: type == "object" and (has("modelId") | not);' 1 "$rep"
      ;;
    130)
      printf '  if true; then # MUTATED: deleted without the repo-copy check\n' > "$rep"
      mut_replace_block "$target" '  if [ -f "$REPO_DIR/$1" ] && cmp -s "$REPO_DIR/$1" "$2"; then' 1 "$rep"
      ;;
    131)
      printf '  rm -rf "$CLAUDE_DIR/agent-memory/$a" # MUTATED: memory deleted, not backed up\n' > "$rep"
      mut_replace_block "$target" '  if [ -e "$CLAUDE_DIR/agent-memory/$a" ]; then backup_move' 1 "$rep"
      ;;
    132)
      printf '  b="$1.bak-triage-0"; printf "%%s" "$b"; return 0 # MUTATED: single-slot backup\n' > "$rep"
      mut_replace_block "$target" '  b="$1.bak-triage-$STAMP"' 1 "$rep"
      ;;
    133)
      printf 'prune_backups() { return 0 # MUTATED: backups never pruned\n' > "$rep"
      mut_replace_block "$target" 'prune_backups() {' 1 "$rep"
      ;;
    135)
      printf 'SUBAGENT_MODEL="claude-opus-5-5" # MUTATED: hard-coded subagent model\n' > "$rep"
      mut_replace_block "$target" 'SUBAGENT_MODEL="$(jq -r' 1 "$rep"
      ;;
    136)
      cat > "$rep" <<'MUT136'
  (if (.env.CLAUDE_CODE_SUBAGENT_MODEL // null) == null or $up == "1" then .env.CLAUDE_CODE_SUBAGENT_MODEL = $m else . end)
MUT136
      mut_replace_block "$target" '  (if (.env.CLAUDE_CODE_SUBAGENT_MODEL // null) == null or $up == "1" then' 1 "$rep"
      ;;
    137)
      printf '  elif false; then echo "upgrade-owned" # MUTATED: marker ownership ignored\n' > "$rep"
      mut_replace_block "$target" '  elif [ "$1" = "$2" ]; then echo "upgrade-owned"' 1 "$rep"
      ;;
    138)
      printf '  | . # MUTATED-138\n' > "$rep"
      mut_replace_block "$target" '  | (if (.env[$k] // null) != null and .env[$k] != .env.CLAUDE_CODE_SUBAGENT_MODEL then del(.env[$k]) else . end)' 1 "$rep"
      ;;
    139)
      printf '  elif [ "$1" = "$SUBAGENT_MODEL" ]; then echo "upgrade-owned" # MUTATED: unmarked current value adopted\n' > "$rep"
      mut_replace_block "$target" '  elif [ "$1" = "$SUBAGENT_MODEL" ]; then echo "current"' 1 "$rep"
      ;;
    140)
      printf "' \"\$SETTINGS_SRC\" > \"\$tmp\" && apply_settings \"\$tmp\" # MUTATED: merge failure swallowed\n" > "$rep"
      mut_replace_block "$target" "' \"\$SETTINGS_SRC\" > \"\$tmp\" || die \"settings merge (jq) failed" 2 "$rep"
      ;;
    141)
      printf "  ' \"\$SETTINGS\" > \"\$tmp\" || true # MUTATED: rewrite failure swallowed\n" > "$rep"
      mut_replace_block "$target" "  ' \"\$SETTINGS\" > \"\$tmp\" || die \"settings rewrite (jq) failed" 1 "$rep"
      ;;
    142)
      printf '  true # MUTATED: settings shape not validated\n' > "$rep"
      mut_replace_block "$target" "  jq -e 'def shape(t): . == null or type == t;" 9 "$rep"
      ;;
    143)
      printf '    --root)  ROOT="${2:-}"; shift 2 ;; # MUTATED: --root value unchecked\n' > "$rep"
      mut_replace_block "$target" '    --root)' 3 "$rep"
      ;;
    144)
      mut_delete_block "$target" '    END { if (infm) exit 3 }' 1
      ;;
    145)
      # install.sh is_ignored reads its entries through a process substitution
      # (SC2337: no grep -q at the end of a pipefail pipe), so its anchor differs from drift.sh's.
      printf '  grep -qxF "$1" < <(grep -vE '"'"'^\\s*#|^\\s*$'"'"' "$DRIFTIGNORE") # MUTATED: entries not normalized\n' > "$rep"
      mut_replace_block "$target" "  grep -qxF \"\$1\" < <(tr -d '\\r' < \"\$DRIFTIGNORE\"" 2 "$rep"
      ;;
    146)
      printf '  grep -vE '"'"'^\\s*#|^\\s*$'"'"' "$DRIFTIGNORE" | grep -qxF "$1" # MUTATED: entries not normalized\n' > "$rep"
      mut_replace_block "$target" "  tr -d '\\r' < \"\$DRIFTIGNORE\"" 2 "$rep"
      ;;
    147)
      printf '    : # MUTATED: settings status not checked\n' > "$rep"
      mut_replace_block "$target" '"$REPO_DIR/install.sh" --settings-status' 1 "$rep"
      ;;
    148)
      printf '         stage-worktree.sh review-stage.sh parity-suite.sh parity-cost.sh \\\n' > "$rep"
      mut_replace_block "$target" '         stage-worktree.sh review-stage.sh parity-suite.sh parity-cost.sh parity-report.sh \' 1 "$rep"
      ;;
    149)
      mut_delete_block "$target" 'check_file "scripts/triage-stats.sh"' 1
      ;;
    150)
      # triage-exec.js: the bake-off apply command drops --require-clean.
      cat > "$rep" <<'MUT150'
    `${STAGE_WT} apply --repo ${shq(bo.repo)} --patch ${shq(patch)}`, // MUTATED: --require-clean dropped
MUT150
      mut_replace_block "$target" '--patch ${shq(patch)} --require-clean' 1 "$rep"
      ;;
    151)
      # triage-exec.js: the applied result carries the CHALLENGER's effort, not the plan's.
      cat > "$rep" <<'MUT151'
  const who = choice.apply === 'planned' ? { level: st.level, vendor: st.vendor, effort: st.effort } : { level: st.level, vendor: ch.vendor, effort: ch.effort } // MUTATED: challenger effort stored
MUT151
      mut_replace_block "$target" 'vendor: st.vendor, effort: st.effort } : { level: st.level, vendor: ch.vendor, effort: st.effort }' 1 "$rep"
      ;;
    152)
      # triage-exec.js: an apply reply counts even when it names another patch.
      cat > "$rep" <<'MUT152'
  const applied = !!ap && ap.rc === 0 && ap.ok === true && ap.applied === true && (ap.method === 'plain' || ap.method === '3way') // MUTATED: patch identity not checked
MUT152
      mut_replace_block "$target" '&& ap.patch === patch' 1 "$rep"
      ;;
    153)
      # triage-exec.js: the danger floor is not checked against the PLANNED candidate.
      cat > "$rep" <<'MUT153'
  // MUTATED: planned danger floor check dropped
MUT153
      mut_replace_block "$target" "skip: 'planned-below-danger-floor'" 1 "$rep"
      ;;
    154)
      # triage-exec.js: a top-level Claude subtask is no longer excluded from bake-offs.
      cat > "$rep" <<'MUT154'
  // MUTATED: top-claude ineligibility dropped
MUT154
      mut_replace_block "$target" "skip: 'top-claude'" 1 "$rep"
      ;;
    155)
      # triage-exec.js: the challenger entry reverts to a plain modulo of the raw hash
      # (FNV-1a's low bits are weak).
      cat > "$rep" <<'MUT155'
  const c = list[fnv1a32(`${key}\0entry`) % list.length] // MUTATED: entry via raw hash modulo (low bits)
MUT155
      mut_replace_block "$target" 'Math.floor(draw(`${key}\0entry`) * list.length)' 1 "$rep"
      ;;
    156)
      # triage-exec.js: an unavailable planned codex run no longer excludes the
      # subtask from ranExternally.
      cat > "$rep" <<'MUT156'
  const noExt = () => {} // MUTATED: never adds to neverRanExternally
MUT156
      mut_replace_block "$target" 'if (plannedNothing) neverRanExternally.add(st.id)' 1 "$rep"
      ;;
    157)
      # triage-compare.js: outOfScope is never computed from changedFiles vs files.
      cat > "$rep" <<'MUT157'
  const outOfScope = false // MUTATED: outOfScope always false
MUT157
      mut_replace_block "$target" 'const outOfScope = !files.length' 1 "$rep"
      ;;
    158)
      # triage-compare.js: selfCheckEnv reaches external candidates too.
      cat > "$rep" <<'MUT158'
const selfCheckFor = c => selfCheckEnv // MUTATED: selfCheckEnv offered to externals too
MUT158
      mut_replace_block "$target" 'selfCheckFor = c => selfCheckEnv &&' 1 "$rep"
      ;;
    159)
      # triage-compare.js: any present error field invalidates, even an empty string.
      cat > "$rep" <<'MUT159'
  if (pc.error != null || (pc.applies === true && pc.rc == null)) { // MUTATED: any present error field invalidates
MUT159
      mut_replace_block "$target" 'if (isStr(pc.error) ||' 1 "$rep"
      ;;
    160)
      # triage-compare.js: a reviewer whose findings are all malformed still scores ok.
      cat > "$rep" <<'MUT160'
    const allMalformed = c => false // MUTATED: all-malformed reviewer scored ok
MUT160
      mut_replace_block "$target" 'const allMalformed = c => c.ok.length === 0 && c.dropped > 0' 1 "$rep"
      ;;
    161)
      # triage-compare.js: cleanPath cuts an absolute path at the LAST /snap/, not the first.
      cat > "$rep" <<'MUT161'
    if (s.startsWith('/')) { const i = s.lastIndexOf('/snap/'); return i >= 0 ? s.slice(i + 6) : s } // MUTATED: last /snap/ instead of first
MUT161
      mut_replace_block "$target" 'return i >= 0 ? s.slice(i + 6) : s }' 1 "$rep"
      ;;
    162)
      # patch-check.sh: --summary no longer emits the PATCHCHECK json line.
      cat > "$rep" <<'MUT162'
  : # MUTATED: --summary line dropped
MUT162
      mut_replace_block "$target" "sed 's/^/PATCHCHECK /'" 1 "$rep"
      ;;
    163)
      # stage-worktree.sh: leakcheck --line no longer emits the LEAKCHECK json line.
      cat > "$rep" <<'MUT163'
  printf '%s\n' "$json" # MUTATED: LEAKCHECK line never emitted
MUT163
      mut_replace_block "$target" "printf 'LEAKCHECK %s" 1 "$rep"
      ;;
    164)
      # install.sh backup_path: back to the first free name.
      cat > "$rep" <<'MUT164'
  n=1; while [ -e "$b" ] || [ -L "$b" ]; do b="$1.bak-triage-$STAMP-$n"; n=$((n + 1)); done # MUTATED: first free backup name
MUT164
      mut_replace_block "$target" '  if [ -e "$b" ] || [ -L "$b" ] || ls -d "$b"-* >/dev/null 2>&1; then' 9 "$rep"
      ;;
    165)
      # install.sh backups_oldest_first: -N compared as text.
      cat > "$rep" <<'MUT165'
  done | LC_ALL=C sort -k1,1 -k2,2 | cut -d' ' -f3- # MUTATED: -N sorted as text
MUT165
      mut_replace_block "$target" "  done | LC_ALL=C sort -k1,1 -k2,2n | cut -d' ' -f3-" 1 "$rep"
      ;;
    166)
      # triage-compare.js (review extend): the deny re-asked at extend is ignored.
      cat > "$rep" <<'MUT166'
    const deniedNow = false // MUTATED: refreshed deny ignored
MUT166
      mut_replace_block "$target" '    const deniedNow = prior.codexDeniedNow !== false' 1 "$rep"
      ;;
    167)
      # triage-compare.js (review extend): a dropped/garbled codexDeniedNow counts as allowed.
      cat > "$rep" <<'MUT167'
          codexDeniedNow: c.codexDeniedNow === true, // MUTATED: missing refresh allows codex
MUT167
      mut_replace_block "$target" "          codexDeniedNow: typeof c.codexDeniedNow === 'boolean' ? c.codexDeniedNow : true," 1 "$rep"
      ;;
    168)
      # review-stage.sh deny-refresh: the repo's deny query is skipped.
      cat > "$rep" <<'MUT168'
    : # MUTATED: deny-refresh skips the repo
MUT168
      mut_replace_block "$target" '    if codex_denied --beneath "$R"; then denied=true; fi' 1 "$rep"
      ;;
    169)
      # review-stage.sh deny-refresh: no manifest → allowed (fail open).
      cat > "$rep" <<'MUT169'
    : # MUTATED: missing manifest allows codex
MUT169
      mut_replace_block "$target" '    echo "review-stage: deny-refresh: no $OUT/manifest.json' 2 "$rep"
      ;;
    216)
      # triage-exec.js: redoStep() loses its noFable guard.
      cat > "$rep" <<'MUT216'
  if (false) { // MUTATED: redoStep noFable guard dropped
MUT216
      mut_replace_block "$target" '  if (noFable && (r.owesFable || r.level === '"'"'top'"'"' || (isEscalate && ranMax(r)))) {' 1 "$rep"
      ;;
    217)
      # triage-exec.js: runFable() loses its noFable guard.
      cat > "$rep" <<'MUT217'
  if (false) { // MUTATED: runFable noFable guard dropped
MUT217
      mut_replace_block "$target" '  if (noFable) {' 1 "$rep"
      ;;
    218)
      # triage-exec.js: bad() no longer refuses a claude top subtask under noFable.
      cat > "$rep" <<'MUT218'
  // MUTATED: noFable top check dropped
MUT218
      mut_replace_block "$target" '  if (fableSt) bad(' 1 "$rep"
      ;;
    219)
      # triage-exec.js: redoStep() drops the noFable same-rung retry marker on deep@max.
      cat > "$rep" <<'MUT219'
  // MUTATED: noFable deep@max retry unmarked
MUT219
      mut_replace_block "$target" '  if (noFable && ranMax(r)) return {' 1 "$rep"
      ;;
    220)
      # triage-exec.js: runFable()'s empty deep@max fallback under noFable returns null.
      cat > "$rep" <<'MUT220'
    return mx ? { output: mx, level: 'deep', vendor: 'claude', effort: 'max' } : null // MUTATED: empty deep@max not stopped
MUT220
      mut_replace_block "$target" "    return mx ? { output: mx, level: 'deep', vendor: 'claude', effort: 'max' } : stopForUser(" 1 "$rep"
      ;;
    221)
      # triage-exec.js: needs-user no longer makes the run incomplete.
      cat > "$rep" <<'MUT221'
  incomplete: finalAssessment.incomplete || withheld.size > 0, // MUTATED: needs-user not incomplete
MUT221
      mut_replace_block "$target" '  incomplete: finalAssessment.incomplete || withheld.size > 0 || needsUser.size > 0,' 1 "$rep"
      ;;
    170)
      # triage-exec.js: the triage-external brief drops the boundary attestation.
      cat > "$rep" <<'MUT170'
      out = await agent(`${externalHeader(step)}\n\n${prompt}`, // MUTATED: attestation dropped
MUT170
      mut_replace_block "$target" 'out = await agent(`${externalHeader(step)}\n\n${BOUNDARY_ATTESTATION[step.vendor]}\n\n${prompt}`,' 1 "$rep"
      ;;
    171)
      # triage-exec.js: classifyExternal() reads only the reply's first line.
      cat > "$rep" <<'MUT171'
  for (const raw of lines.slice(0, 1)) { // MUTATED: first line only
MUT171
      mut_replace_block "$target" '  for (const raw of lines) {' 1 "$rep"
      ;;
    172)
      # triage-exec.js: the refused list is never reported.
      cat > "$rep" <<'MUT172'
      refused: [], // MUTATED: refused not reported
MUT172
      mut_replace_block "$target" "      refused: externalNoWork.filter(n => n.vendor === v && n.kind === 'refused')" 1 "$rep"
      ;;
    173)
      # triage-exec.js: the no-work escalation reason is the old generic text.
      cat > "$rep" <<'MUT173'
    escalations.push({ id: st.id, from: tierName(step.level, step.vendor), to: claudeTier, reason: `${step.vendor} unavailable — same level on Claude` }) // MUTATED: reason drops kind
MUT173
      mut_replace_block "$target" 'to: claudeTier, reason: `${what} — same level on Claude` })' 1 "$rep"
      ;;
    174)
      # triage-usage.sh: discover only immediate subagent transcripts.
      cat > "$rep" <<'MUT174'
done < <(find "$SUBDIR" -maxdepth 1 -name 'agent-*.jsonl' -type f | sort) # MUTATED: direct children only
MUT174
      mut_replace_block "$target" 'done < <(find "$SUBDIR" -name '\''agent-*.jsonl'\'' -type f | sort)' 1 "$rep"
      ;;
    175)
      # triage-usage.sh: classify a directory argument by a deep transcript search.
      cat > "$rep" <<'MUT175'
  elif [ "${ARG##*/}" = subagents ] || [ -n "$(find "$ARG" -name 'agent-*.jsonl' -type f -print -quit)" ]; then # MUTATED: deep dir classifier
MUT175
      mut_replace_block "$target" '  elif [ "${ARG##*/}" = subagents ] || ls "$ARG"/agent-*.jsonl >/dev/null 2>&1; then' 1 "$rep"
      ;;
    177)
      # ext-run.sh: the canonical name is no longer read.
      cat > "$rep" <<'MUT177'
: # MUTATED: CODEX name dropped
MUT177
      mut_replace_block "$target" '[ "${CODEX_BOUNDARY_CLEARED:-}" = "1" ] && BOUNDARY_OK=1' 1 "$rep"
      ;;
    179)
      # triage-context.sh: the one cap decision always says "fits".
      printf 'over_cap() { return 1; } # MUTATED: cap check removed\n' > "$rep"
      mut_replace_block "$target" 'over_cap() {' 1 "$rep"
      ;;
    180)
      printf ': # MUTATED: kill switch ignored\n' > "$rep"
      mut_replace_block "$target" '[ -e "$CLAUDE_DIR/triage.disabled" ] && exit 0' 1 "$rep"
      ;;
    182)
      printf '  | (if $add == "1" then .hooks.SessionStart = [$group] else . end) # MUTATED: SessionStart replaced\n' > "$rep"
      mut_replace_block "$target" '  | (if $add == "1" then .hooks.SessionStart = ((.hooks.SessionStart // []) + [$group]) else . end)' 1 "$rep"
      ;;
    183)
      printf '    | del(.hooks.SessionStart) # MUTATED: every SessionStart hook deleted\n' > "$rep"
      mut_replace_block "$target" '    | (if (.hooks.SessionStart | type) == "array" then' 1 "$rep"
      ;;
    184)
      printf '  if true; then # MUTATED: pointer guard dropped\n' > "$rep"
      mut_replace_block "$target" '  if [ "$POINTER" -eq 0 ]; then' 1 "$rep"
      ;;
    185)
      printf 'if false; then # MUTATED: agent_id ignored\n' > "$rep"
      mut_replace_block "$target" 'if [ -n "$INPUT" ] && printf' 1 "$rep"
      ;;
    187)
      printf '    : # MUTATED: hook status dropped\n' > "$rep"
      mut_replace_block "$target" '    echo "settings migration pending: triage hook missing' 1 "$rep"
      ;;
    189)
      cat > "$rep" <<'MUT189'
triage_hook_command() { printf 'bash %q/%s' "$CLAUDE_DIR" "$TRIAGE_HOOK_SCRIPT"; } # MUTATED: CLAUDE_DIR not pinned
MUT189
      mut_replace_block "$target" 'triage_hook_command() {' 1 "$rep"
      ;;
    190)
      cat > "$rep" <<'MUT190'
    def owned: type == \"object\" and ((.command // null) | type == \"string\" and contains(\"/scripts/triage-context.sh\")); # MUTATED: substring ownership
"'
MUT190
      mut_replace_block "$target" '    def owned: $TRIAGE_HOOK_OWNED_JQ;' 1 "$rep"
      ;;
    191)
      cat > "$rep" <<'MUT191'
    def ours: type == \"object\" and ((.command // null) | type == \"string\" and contains(\"/scripts/triage-context.sh\")); # MUTATED: substring ownership
"'
MUT191
      mut_replace_block "$target" '    def ours: $TRIAGE_HOOK_OWNED_JQ;' 1 "$rep"
      ;;
    192)
      cat > "$rep" <<'MUT192'
TRIAGE_HOOK_OWNED_JQ='type == "object" and .command == $cmd' # MUTATED: predicate copy drifted
MUT192
      mut_replace_block "$target" 'TRIAGE_HOOK_OWNED_JQ=' 1 "$rep"
      ;;
    193)
      cat > "$rep" <<'MUT193'
    def covers: true; # MUTATED: matcher coverage ignored
MUT193
      mut_replace_block "$target" '    def covers: . == null' 2 "$rep"
      ;;
    194)
      printf '    0) HOOKS_OFF=0 ;; # MUTATED: disableAllHooks ignored\n' > "$rep"
      mut_replace_block "$target" '    0) HOOKS_OFF=1 ;;' 1 "$rep"
      ;;
    195)
      printf '    : # MUTATED: blocked status dropped\n' > "$rep"
      mut_replace_block "$target" '    echo "settings migration blocked:' 1 "$rep"
      ;;
    196)
      cat > "$rep" <<'MUT196'
  awk -v want="$2" '{ l = $0; if (l == want) found = 1 } END { exit found ? 0 : 1 }' "$1" # MUTATED: CR kept
MUT196
      mut_replace_block "$target" '  awk -v want="$2"' 1 "$rep"
      ;;
    197)
      printf '    || true # MUTATED: filter failure swallowed\n' > "$rep"
      mut_replace_block "$target" '    || die "could not filter $CLAUDE_MD (awk failed)' 1 "$rep"
      ;;
    198)
      printf '    *) echo "add" ;; # MUTATED: jq failure read as add\n' > "$rep"
      mut_replace_block "$target" '    *) return 1 ;;' 1 "$rep"
      ;;
    199)
      cat > "$rep" <<'MUT199'
if [ -f "$CLAUDE_DIR/settings.json" ] && command -v jq >/dev/null 2>&1; then # MUTATED: status needs settings.json
MUT199
      mut_replace_block "$target" 'if command -v jq >/dev/null 2>&1; then' 1 "$rep"
      ;;
    200)
      printf '    || true # MUTATED: filter failure swallowed\n' > "$rep"
      mut_replace_block "$target" '    || die "could not filter $CLAUDE_DIR/CLAUDE.md (awk failed)' 1 "$rep"
      ;;
    202)
      cat > "$rep" <<'MUT202'
    def owned: type == \"object\" and .type == \"command\" and (.command | type == \"string\" and endswith(\"/scripts/triage-context.sh\")); # MUTATED: pin ignored
"'
MUT202
      mut_replace_block "$target" '    def owned: $TRIAGE_HOOK_OWNED_JQ;' 1 "$rep"
      ;;
    203)
      cat > "$rep" <<'MUT203'
    def ours: type == \"object\" and .type == \"command\" and (.command | type == \"string\" and endswith(\"/scripts/triage-context.sh\")); # MUTATED: pin ignored
"'
MUT203
      mut_replace_block "$target" '    def ours: $TRIAGE_HOOK_OWNED_JQ;' 1 "$rep"
      ;;
    204)
      cat > "$rep" <<'MUT204'
    def owned: type == \"object\" and .command == \$cmd; # MUTATED: type ignored
"'
MUT204
      mut_replace_block "$target" '    def owned: $TRIAGE_HOOK_OWNED_JQ;' 1 "$rep"
      ;;
    205)
      cat > "$rep" <<'MUT205'
    def ours: type == \"object\" and .command == \$cmd; # MUTATED: type ignored
"'
MUT205
      mut_replace_block "$target" '    def ours: $TRIAGE_HOOK_OWNED_JQ;' 1 "$rep"
      ;;
    206)
      cat > "$rep" <<'MUT206'
      or (type == "string" and ((["startup", "clear", "compact"] - split("|")) == [])); # MUTATED: resume not required
MUT206
      mut_replace_block "$target" '      or (type == "string" and ((($events | split("|")) - split("|")) == []));' 1 "$rep"
      ;;
    209)
      # Two edits: the hook leaves the one merge, and comes back as a second write.
      printf '  | . # MUTATED: hook merged in a second write\n' > "$rep"
      mut_replace_block "$target" '  | (if $add == "1" then .hooks.SessionStart = ((.hooks.SessionStart // []) + [$group]) else . end)' 1 "$rep" || return 1
      cat > "$rep" <<'MUT209'
apply_settings "$tmp" || die "could not write $SETTINGS — CLAUDE.md was not changed."
if [ "$add_hook" -eq 1 ]; then
  tmp=$(mktemp)
  jq --argjson group "$hook_group" '.hooks.SessionStart = ((.hooks.SessionStart // []) + [$group])' "$SETTINGS" > "$tmp" || die "settings merge (jq) failed (hook)"
  apply_settings "$tmp" || die "could not write $SETTINGS."
fi
MUT209
      mut_replace_block "$target" 'apply_settings "$tmp" || die "could not write $SETTINGS — CLAUDE.md was not changed."' 1 "$rep"
      ;;
    210)
      printf '[ -f "$SETTINGS" ] || echo "{}" > "$SETTINGS"; SETTINGS_SRC="$SETTINGS" # MUTATED: settings.json created first\n' > "$rep"
      mut_replace_block "$target" 'SETTINGS_SRC="$SETTINGS"' 1 "$rep"
      ;;
    211)
      cat > "$rep" <<'MUT211'
    and ((.hooks.SessionStart // []) | type == "array") # MUTATED: false read as absent
    ' "$SETTINGS" >/dev/null 2>&1 \
MUT211
      mut_replace_block "$target" '    and (.hooks.SessionStart | shape("array"))' 1 "$rep"
      ;;
    212|213)
      cat > "$rep" <<'MUT212'
    END { if (NR > 0 && keep) printf "%s\n", prev }' "$1" # MUTATED: final newline added
MUT212
      mut_replace_block "$target" '    END { if (NR > 0 && keep) printf "%s%s", prev, (nl ? "\n" : "") }'"'"' "$1"' 1 "$rep"
      ;;
    214)
      cat > "$rep" <<'MUT214'
pointer_line() { printf '%s%s%s' "$POINTER_HEAD" "~/.claude" "$POINTER_TAIL"; } # MUTATED: pointer names ~/.claude
MUT214
      mut_replace_block "$target" 'pointer_line() {' 1 "$rep"
      ;;
    215)
      printf '    *$'"'"'\\n'"'"'*|*$'"'"'\\r'"'"'*) : ;; # MUTATED: line break accepted\n' > "$rep"
      mut_replace_block "$target" '    *$'"'"'\n'"'"'*|*$'"'"'\r'"'"'*) die "CLAUDE_DIR contains a line break' 1 "$rep"
      ;;
    178)
      # triage-deep-reasoner.md: the Agent deny leaves the frontmatter.
      cat > "$rep" <<'MUT178'
# MUTATED: Agent deny dropped
MUT178
      mut_replace_block "$target" 'disallowedTools: Agent' 1 "$rep"
      ;;
    110)
      # parity-report.sh COMMIT: a same-content re-ingest appends all its lines.
      cat > "$rep" <<'MUT110'
      | $new as $miss # MUTATED: dedupe dropped
MUT110
      mut_replace_block "$target" '      | [$new[] | select(okey as $k | any($have[]; . == $k) | not)] as $miss' 1 "$rep"
      ;;
    111)
      # parity-report.sh COMMIT: a run-id collision is skipped, not refused.
      cat > "$rep" <<'MUT111'
  else {action: "skip", lines: [], reason: "collision"} # MUTATED: collision skipped
MUT111
      mut_replace_block "$target" '  else {action: "refuse", lines: []' 1 "$rep"
      ;;
    112)
      # parity-report.sh utc: the offset is dropped.
      cat > "$rep" <<'MUT112'
      | 0 as $off # MUTATED: UTC offset ignored
MUT112
      mut_replace_block "$target" '      | (if $c.sg == null then 0 else' 1 "$rep"
      ;;
    113)
      # parity-report.sh lock_ledger: never waits for, nor takes, the lock dir.
      cat > "$rep" <<'MUT113'
  while false; do # MUTATED: lock not taken
MUT113
      mut_replace_block "$target" '  while ! mkdir "$lock" 2>/dev/null; do' 1 "$rep"
      ;;
    114)
      # parity-report.sh lock_ledger: a dead holder's lock is waited on like a live one.
      cat > "$rep" <<'MUT114'
    if false; then # MUTATED: stale lock never taken over
MUT114
      mut_replace_block "$target" '    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then' 1 "$rep"
      ;;
    115)
      # parity-report.sh backfill: the rename goes over the (symlink) path given.
      cat > "$rep" <<'MUT115'
    cp -p "$LEDGER" "$LEDGER.bf.$$" && cat "$TMP/new" > "$LEDGER.bf.$$" && mv "$LEDGER.bf.$$" "$LEDGER" || # MUTATED: symlink clobbered
MUT115
      mut_replace_block "$target" '    cp -p "$REAL_LEDGER" "$REAL_LEDGER.backfill.$$"' 1 "$rep"
      ;;
    116)
      # parity-report.sh decisions: every other group is a challenger again.
      cat > "$rep" <<'MUT116'
    | . # MUTATED: superseded versions are challengers
MUT116
      mut_replace_block "$target" '    | select(. as $g | any($current[]; .vendor == $g.vendor and .modelId == $g.modelId))' 1 "$rep"
      ;;
    117)
      # parity-report.sh decisions: tuning.rejected never turns a propose into rejected.
      cat > "$rep" <<'MUT117'
    | if false # MUTATED: tuning.rejected ignored
MUT117
      mut_replace_block "$target" '    | if .verdict == "propose" and $r != null' 1 "$rep"
      ;;
    118)
      # parity-report.sh rows: every graded row is its own outcome.
      cat > "$rep" <<'MUT118'
      unit: "line:\($li)|\(.label)"} # MUTATED: reps counted as independent
MUT118
      mut_replace_block "$target" '      unit: (if $l.run == null' 3 "$rep"
      ;;
    119)
      # parity-cost.sh: fromjson without ?, so a corrupt line is an error, not a skip.
      cat > "$rep" <<'MUT119'
    'select(test("\\S")) | [fromjson] as $o # MUTATED: corrupt line not skipped
MUT119
      mut_replace_block "$target" "    'select(test(\"\\\\S\")) | [fromjson?] as \$o" 1 "$rep"
      ;;
    120)
      # parity-report.sh reviews: all revisions of a run count.
      cat > "$rep" <<'MUT120'
| $rvAll as $rv # MUTATED: every revision counted
MUT120
      mut_replace_block "$target" '| ([$rvi[] | select(.run == null)]' 1 "$rep"
      ;;
    121)
      # parity-report.sh ingest-review: superseded collapses into unavailable.
      cat > "$rep" <<'MUT121'
           status: (if $r.status == "ok" then "ok" else "unavailable" end), # MUTATED: superseded recorded as unavailable
MUT121
      mut_replace_block "$target" '           status: (if $r.status == "ok" or $r.status == "superseded"' 1 "$rep"
      ;;
    122)
      # parity-report.sh COMMIT: the review revision branch never fires.
      cat > "$rep" <<'MUT122'
  elif false then # MUTATED: no review revisions
MUT122
      mut_replace_block "$target" '  elif $mode == "review" and $revisable then' 1 "$rep"
      ;;
    123)
      # parity-report.sh ingest-parity: modelFrom is not forwarded to cand().
      cat > "$rep" <<'MUT123'
        model: ($row.model // $rk.model), modelFrom: null, # MUTATED: ingest-parity modelFrom dropped
MUT123
      mut_replace_block "$target" '        model: ($row.model // $rk.model), modelFrom: (if $row.model' 1 "$rep"
      ;;
    124)
      # triage-parity.js buildTask: rows carry no modelFrom.
      cat > "$rep" <<'MUT124'
      modelFrom: null }) // MUTATED: row modelFrom dropped
MUT124
      mut_replace_block "$target" "      modelFrom: g.model ? (g.modelFrom || null) : (x.c.model ? 'candidate' : null) })" 1 "$rep"
      ;;
    125)
      # parity-suite.sh ignored_tree: only the count is hashed.
      cat > "$rep" <<'MUT125'
  lines=$("$SCRIPT_DIR/stage-worktree.sh" ignored --repo "$top" | wc -l) || return 1 # MUTATED: ignored files not stat-ed
MUT125
      mut_replace_block "$target" '  lines=$("$SCRIPT_DIR/stage-worktree.sh" ignored --repo "$top") || return 1' 1 "$rep"
      ;;
    126)
      # parity-suite.sh refs_tree: branches, tags and the stash are not listed.
      cat > "$rep" <<'MUT126'
  { : # MUTATED: refs not hashed
MUT126
      mut_replace_block "$target" '  { git -C "$top" --no-optional-locks for-each-ref' 1 "$rep"
      ;;
    127)
      # triage-parity.js sourceGuard: ignored/refs differences are not named (nor acted on).
      cat > "$rep" <<'MUT127'
    null].filter(Boolean).join(', ') : null // MUTATED: ignored/refs not compared
MUT127
      mut_replace_block "$target" "    after.ignored !== before.ignored ? 'ignored files changed'" 1 "$rep"
      ;;
    128)
      # triage-tiers.sh --bakeoff-json: ALIAS_ERRORS is not evaluated.
      cat > "$rep" <<'MUT128'
  ERRS=$(jq -r "$TUNING_ERRORS" "$TIERS") || { # MUTATED: aliasHistory not validated
MUT128
      mut_replace_block "$target" '  ERRS=$(jq -r "$TUNING_ERRORS, ($ALIAS_ERRORS)" "$TIERS") || {' 1 "$rep"
      ;;
    129)
      # triage-tiers.sh TUNING_ERRORS: the shares may sum to anything.
      cat > "$rep" <<'MUT129'
           | empty) # MUTATED: mix-sum check dropped
MUT129
      mut_replace_block "$target" '           | if ($sum - 1 | fabs) < 1e-9 then empty' 1 "$rep"
      ;;
    91)
      # triage-exec.js (H8): an empty diff counts as the passing choice again.
      cat > "$rep" <<'MUT91'
const realDiff = c => c.outOfScope !== true // MUTATED: empty diff counts
MUT91
      mut_replace_block "$target" 'const realDiff = c => isStr(c.diffstat) && c.outOfScope !== true' 1 "$rep"
      ;;
    92)
      # triage-exec.js (M10): an out-of-scope patch is inline-applied.
      cat > "$rep" <<'MUT92'
const realDiff = c => isStr(c.diffstat) // MUTATED: out-of-scope patch applied
MUT92
      mut_replace_block "$target" 'const realDiff = c => isStr(c.diffstat) && c.outOfScope !== true' 1 "$rep"
      ;;
    93)
      # triage-exec.js (M5): an unconfirmed leak state no longer stops the plan.
      cat > "$rep" <<'MUT93'
    : null // MUTATED: unknown leak runs in place
MUT93
      mut_replace_block "$target" "    : res.leak !== false ? 'leak state unknown" 1 "$rep"
      ;;
    94)
      # triage-exec.js (M2): bakeoff.repo is never compared with the session repo.
      cat > "$rep" <<'MUT94'
  if (false) { // MUTATED: repo mismatch ignored
MUT94
      mut_replace_block "$target" '  if (!isStr(dirty.sessionTop) || !isStr(dirty.repoTop) || stripSlash(dirty.sessionTop) !== stripSlash(dirty.repoTop)) {' 1 "$rep"
      ;;
    95)
      # triage-exec.js (M4): any failed apply counts as "nothing written" → in place.
      cat > "$rep" <<'MUT95'
    const untouched = !!ap // MUTATED: failed apply runs in place
MUT95
      mut_replace_block "$target" '    const untouched = !!ap && ap.applied === false && ap.treeModified === false && [0, 1, 6].includes(ap.rc)' 1 "$rep"
      ;;
    96)
      # triage-exec.js (M6): an ESCALATE level climb carries the lower rung's plan effort.
      cat > "$rep" <<'MUT96'
  return { level: up, vendor, effort: r.subtask.effort, reason: 'reviewer returned ESCALATE' } // MUTATED: climb keeps plan effort
MUT96
      mut_replace_block "$target" "  return { level: up, vendor, effort: up === r.level ? r.subtask.effort : null, reason: 'reviewer returned ESCALATE' }" 1 "$rep"
      ;;
    97)
      # triage-exec.js (codex#12): a rejected external spawn escapes the Claude fallback.
      cat > "$rep" <<'MUT97'
      throw e // MUTATED: external rejection escapes the fallback
MUT97
      mut_replace_block "$target" '      if (budgeted && budget.remaining() <= 0) throw e' 1 "$rep"
      ;;
    98)
      # triage-exec.js: a missing weeklyPct no longer pauses sampling.
      cat > "$rep" <<'MUT98'
const bakeoffPaused = !!bo && bo.weeklyPct != null && bo.weeklyPct >= bo.tuning.pauseAtWeeklyPct // MUTATED: unknown weekly samples
MUT98
      mut_replace_block "$target" 'const bakeoffPaused = !!bo && (weeklyUnknown || bo.weeklyPct >= bo.tuning.pauseAtWeeklyPct)' 1 "$rep"
      ;;
    99)
      # triage-exec.js: the danger floor by model family is not applied to challengers.
      cat > "$rep" <<'MUT99'
      true) // MUTATED: danger family floor dropped
MUT99
      mut_replace_block "$target" '      !(st.danger && !meetsDangerFloor(v, c.model)))' 1 "$rep"
      ;;
    100)
      # triage-compare.js (codex#10): checks joined with a bare ' && ' again.
      cat > "$rep" <<'MUT100'
const checkCmd = checks.join(' && ') // MUTATED: checks joined unguarded
MUT100
      mut_replace_block "$target" "const checkCmd = checks.length === 1 ? checks[0] : checks.map(c => \`bash -c \${shq(c)}\`).join(' && ')" 1 "$rep"
      ;;
    101)
      # triage-compare.js (H5): a PATCHCHECK line from another sha is accepted.
      cat > "$rep" <<'MUT101'
  : false ? '' // MUTATED: PATCHCHECK sha not cross-checked
MUT101
      mut_replace_block "$target" '  : pcLine.base !== sha ? `PATCHCHECK graded at' 1 "$rep"
      ;;
    102)
      # triage-compare.js (M12): what ext-run ran is never compared with what was asked.
      cat > "$rep" <<'MUT102'
    const mismatch = null // MUTATED: model/effort mismatch ignored
MUT102
      mut_replace_block "$target" '    const mismatch = !nothing && ((c.model && ranModel && ranModel !== c.model)' 2 "$rep"
      ;;
    103)
      # triage-compare.js (M13): an extension ignores the prior snapshot's scope.
      cat > "$rep" <<'MUT103'
    if (false) { // MUTATED: extend scope unchecked
MUT103
      mut_replace_block "$target" '    if (c.scopeOk !== true) {' 1 "$rep"
      ;;
    104)
      # ext-run.sh (H7): the build worktree is not locked (a parallel prune removes it).
      cat > "$rep" <<'MUT104'
  if ! git -C "$BUILD_REPO" -c core.hooksPath=/dev/null worktree add --detach "$STAGE/build" HEAD >"$STAGE/meta/worktree.log" 2>&1; then # MUTATED: build worktree unlocked
MUT104
      mut_replace_block "$target" '  if ! git -C "$BUILD_REPO" -c core.hooksPath=/dev/null worktree add --lock --reason "ext-run $$" --detach "$STAGE/build" HEAD' 1 "$rep"
      ;;
    105)
      # review-stage.sh (H6): no **/ variants — **/x misses a top-level x, a/**/b misses a/b.
      cat > "$rep" <<'MUT105'
    : # MUTATED: no glob variants
MUT105
      mut_replace_block "$target" "    case \"\$v\" in '**/'?*)" 2 "$rep"
      ;;
    106)
      # review-stage.sh (M14): no ext-run.sh to ask → codex allowed (fail open).
      cat > "$rep" <<'MUT106'
  [ -x "$EXT_RUN" ] || return 1 # MUTATED: missing ext-run allows codex
MUT106
      mut_replace_block "$target" '  [ -x "$EXT_RUN" ] || {' 1 "$rep"
      ;;
    107)
      # stage-worktree.sh (M3): apply --require-clean is ignored.
      cat > "$rep" <<'MUT107'
  if false; then # MUTATED: require-clean ignored
MUT107
      mut_replace_block "$target" '  if [ "$REQUIRE_CLEAN" -eq 1 ]; then' 1 "$rep"
      ;;
    108)
      # stage-worktree.sh (M4): a failed write is assumed to have left the tree untouched.
      cat > "$rep" <<'MUT108'
  modified() { echo false; } # MUTATED: failed write assumed untouched
MUT108
      mut_replace_block "$target" '  modified() { paths_state' 1 "$rep"
      ;;
    109)
      # stage-worktree.sh (H4): ignored paths are left out of the leak fingerprint.
      cat > "$rep" <<'MUT109'
  : > "$out.ign"; echo 0 > "$out.xn" # MUTATED: ignored paths not fingerprinted
MUT109
      mut_replace_block "$target" '  ignored_snapshot "$r" "$out.ign" "$pf" || return 1' 2 "$rep"
      ;;
    222)
      # triage-exec.js: a plan check with no CHECKRC line reads as exit 0 (a dead gate passes)
      cat > "$rep" <<'MUT222'
  return hits.length ? Number(hits[hits.length - 1][1]) : 0 // MUTATED: a missing CHECKRC reads as exit 0
MUT222
      mut_replace_block "$target" '  return hits.length ? Number(hits[hits.length - 1][1]) : null' 1 "$rep"
      ;;
    223)
      # triage-exec.js: the FIRST CHECKRC line decides, so check output can spoof the exit status
      cat > "$rep" <<'MUT223'
  return hits.length ? Number(hits[0][1]) : null // MUTATED: the first CHECKRC line decides
MUT223
      mut_replace_block "$target" '  return hits.length ? Number(hits[hits.length - 1][1]) : null' 1 "$rep"
      ;;
    224)
      # triage-exec.js: a reviewer reply with no PASS/FIX/ESCALATE first line reads as PASS
      cat > "$rep" <<'MUT224'
  const m = String(text == null ? '' : text).trimStart().match(/^\**\s*(PASS|FIX|ESCALATE)\b/i) || ['', 'PASS'] // MUTATED: no verdict reads as PASS
MUT224
      mut_replace_block "$target" '  const m = String(text == null ? '\'''\'' : text).trimStart().match(' 1 "$rep"
      ;;
    225)
      # triage-exec.js: runGate treats any non-null reply as a live gate (a malformed check/review reply is not retried)
      cat > "$rep" <<'MUT225'
    const live = o => o != null // MUTATED: any reply is a live gate
MUT225
      mut_replace_block "$target" '    const live = o => o != null && usable(o)' 1 "$rep"
      ;;
    226)
      # triage-exec.js: args.repo is not compared with args.bakeoff.repo
      cat > "$rep" <<'MUT226'
  // MUTATED: args.repo vs args.bakeoff.repo not compared
MUT226
      mut_replace_block "$target" '  if (b.repo != null && planRepo && stripSlash(b.repo) !== planRepo) bad(' 1 "$rep"
      ;;
    227)
      # triage-exec.js: plan checks do not cd into args.repo
      cat > "$rep" <<'MUT227'
const checkCommand = cmd => `out=$( { { ${cmd.replace(/[\s;]+$/, '')} ; } ; } 2>&1 ); rc=$?; ` + // MUTATED: checks ignore args.repo
MUT227
      mut_replace_block "$target" 'const checkCommand = cmd => `out=$( { ${planRepo ? ' 1 "$rep"
      ;;
    228)
      # triage-exec.js: the external brief header drops WORKDIR=<args.repo>
      cat > "$rep" <<'MUT228'
  '' // MUTATED: WORKDIR dropped
MUT228
      mut_replace_block "$target" '  (planRepo ? ` WORKDIR=${planRepo}` : '\'''\'')' 1 "$rep"
      ;;
    229)
      # triage-exec.js: classifyBuild ignores a non-zero ext-run exit (a failed build reads as work)
      cat > "$rep" <<'MUT229'
  if (false) { // MUTATED: a non-zero exit counts as work
MUT229
      mut_replace_block "$target" '  if (exit !== '\''0'\'') {' 1 "$rep"
      ;;
    230)
      # triage-exec.js: classifyBuild reads CHANGED FILES: none as work
      cat > "$rep" <<'MUT230'
  // MUTATED: CHANGED FILES: none counts as work
MUT230
      mut_replace_block "$target" '  if (changed && /^CHANGED FILES:\s*none\s*$/i.test(changed)) return' 1 "$rep"
      ;;
    231)
      # triage-exec.js: an unconfirmed leak state stops only its own subtask, not the plan
      cat > "$rep" <<'MUT231'
    withheld.add(st.id); return { withheld: true } // MUTATED: an unknown leak stops only this subtask
MUT231
      mut_replace_block "$target" '    return { abort: unknown }' 1 "$rep"
      ;;
    232)
      # triage-exec.js: cross-review findings need no CROSS-REVIEW header (any reply is findings)
      cat > "$rep" <<'MUT232'
    if (outs[i] != null) findings[v] = String(outs[i]).slice(0, 4000) // MUTATED: no header needed
MUT232
      mut_replace_block "$target" '    if (cls.work) findings[v] = String(outs[i]).slice(0, 4000)' 1 "$rep"
      ;;
    233)
      # triage-exec.js: parseCleanCheck no longer validates rc / the clock
      cat > "$rep" <<'MUT233'
  if (rc == null) return null // MUTATED: rc/now not validated
MUT233
      mut_replace_block "$target" '  if (rc == null || !/^\d{1,3}$/.test(rc) || now == null || !ISO_UTC.test(now)) return null' 1 "$rep"
      ;;
    234)
      # triage-exec.js: parseCleanCheck does not require the end marker (a truncated reply parses)
      cat > "$rep" <<'MUT234'
  if (!tags.length) return null // MUTATED: end tag not required
MUT234
      mut_replace_block "$target" '  if (only('\''end'\'') !== '\'''\'' || tags[tags.length - 1].k !== '\''end'\'') return null' 1 "$rep"
      ;;
    235)
      # triage-exec.js: a failed clean check is not retried
      cat > "$rep" <<'MUT235'
  if (false) { // MUTATED: clean check not retried
MUT235
      mut_replace_block "$target" '  if (!dirty) {' 1 "$rep"
      ;;
    236)
      # triage-exec.js: round 1 re-verifies even when nothing was re-run
      cat > "$rep" <<'MUT236'
  verification = await verify(r1.merged, true) // MUTATED: re-verify with nothing re-run
MUT236
      mut_replace_block "$target" '  if (r1.redoResults.length) verification = await verify(r1.merged, true)' 1 "$rep"
      ;;
    237)
      # triage-exec.js: Fable-family models are allowed as bake-off challengers
      cat > "$rep" <<'MUT237'
      // MUTATED: Fable challengers allowed
MUT237
      mut_replace_block "$target" '      !isFableModel(c.model) &&' 1 "$rep"
      ;;
    238)
      # triage-exec.js: a Fable-family planned model is sampled for a bake-off
      cat > "$rep" <<'MUT238'
  // MUTATED: a Fable-family planned model is sampled
MUT238
      mut_replace_block "$target" '  if (isFableModel(planned.model)) return { skip: '\''planned-fable'\'' }' 1 "$rep"
      ;;
    239)
      # triage-exec.js: ledgerRun joins the hashed long run id with '~' (outside parity-report's token set)
      cat > "$rep" <<'MUT239'
  return `${baseName.slice(0, RUN_MAX - idPart.length - 10)}~${hex8(baseName)}:${idPart}` // MUTATED: ~ separator
MUT239
      mut_replace_block "$target" '  return `${baseName.slice(0, RUN_MAX - idPart.length - 10)}.${hex8(baseName)}:${idPart}`' 1 "$rep"
      ;;
    240)
      # triage-exec.js: ledgerRun never shortens a long subtask id (the run id overflows the 80-char token)
      cat > "$rep" <<'MUT240'
  const idPart = id // MUTATED: a long id is never shortened
MUT240
      mut_replace_block "$target" '  const idPart = id.length <= 40 ? id :' 1 "$rep"
      ;;
    241)
      # triage-exec.js: normFile accepts absolute / .. / repo-root files under a bake-off
      cat > "$rep" <<'MUT241'
  if (false) { // MUTATED: non-relative files accepted
MUT241
      mut_replace_block "$target" '  if (bakeoffOn && (s === '\'''\'' || s.startsWith('\''/'\'') || s.split('\''/'\'').includes('\''..'\''))) {' 1 "$rep"
      ;;
    242)
      # triage-exec.js: normFile keeps an absolute path under the repo (not made repo-relative)
      cat > "$rep" <<'MUT242'
  // MUTATED: absolute paths kept
MUT242
      mut_replace_block "$target" '  if (fileRepo && s.startsWith(`${fileRepo}/`)) s = s.slice(fileRepo.length + 1)' 1 "$rep"
      ;;
    243)
      # triage-exec.js: ingestStatus books a pass with no real in-scope diff as a pass
      cat > "$rep" <<'MUT243'
const ingestStatus = c => c.status // MUTATED: a no-op pass is ingested as a pass
MUT243
      mut_replace_block "$target" 'const ingestStatus = c =>' 1 "$rep"
      ;;
    244)
      # triage-exec.js: the ingest result carries no run-time ts
      cat > "$rep" <<'MUT244'
      result: { base: res.base, sha: res.sha, leak: res.leak, baseMoved: res.baseMoved, graded: res.graded, // MUTATED: no run-time ts
MUT244
      mut_replace_block "$target" '      result: { ts: dirty.now, base: res.base,' 1 "$rep"
      ;;
    245)
      # triage-exec.js: a null candidate model is left for ingest-time resolution (never filled from the tiers config)
      cat > "$rep" <<'MUT245'
          const fill = false // MUTATED: null models left for ingest-time resolution
MUT245
      mut_replace_block "$target" '          const fill = c.model == null && isStr(r.model)' 1 "$rep"
      ;;
    246)
      # triage-compare.js: an external build reply is judged by the first-line rule (a preamble before REFUSED/EXTERNAL passes as work)
      cat > "$rep" <<'MUT246'
    const nothing = err != null || producedNothing(out) // MUTATED: external reply read by the first-line rule
MUT246
      mut_replace_block "$target" '    const nothing = err != null || (external ? !cls.work : producedNothing(out))' 1 "$rep"
      ;;
    247)
      # triage-compare.js: an external candidate with no ext-run accounting line is not marked invalid
      cat > "$rep" <<'MUT247'
    const unverified = false && external && !nothing && !ext // MUTATED: missing ext-run line not checked
MUT247
      mut_replace_block "$target" '    const unverified = external && !nothing && !ext' 1 "$rep"
      ;;
    248)
      # triage-compare.js: a passing candidate with an empty diff is credited
      cat > "$rep" <<'MUT248'
  if (false && status === 'pass' && !isStr(pc.diffstat)) return Object.assign(base, { status: 'invalid', rc: pc.rc, tail: `EMPTY DIFF — the checks passed with no change: nothing to credit ${tail || ''}`.trim() }) // MUTATED: empty-diff pass credited
MUT248
      mut_replace_block "$target" '  if (status === '\''pass'\'' && !isStr(pc.diffstat))' 1 "$rep"
      ;;
    249)
      # triage-compare.js: a passing candidate that changed paths outside the brief's files is credited
      cat > "$rep" <<'MUT249'
  if (false && status === 'pass' && outOfScope === true) return Object.assign(base, { status: 'invalid', rc: pc.rc, tail: `OUT OF SCOPE — the checks passed, but the patch changes paths outside the brief's files ${tail || ''}`.trim() }) // MUTATED: out-of-scope pass credited
MUT249
      mut_replace_block "$target" '  if (status === '\''pass'\'' && outOfScope === true)' 1 "$rep"
      ;;
    250)
      # triage-compare.js: a reviewer reply with no work is not reported unavailable (a refusal is parsed as findings)
      cat > "$rep" <<'MUT250'
    if (cls.kind === 'refused' && false) return done('unavailable', { reason: noWorkReason(cls) }) // MUTATED: no-work reviewer reply not unavailable
MUT250
      mut_replace_block "$target" '    if (!cls.work) return done('\''unavailable'\'', { reason: noWorkReason(cls) })' 1 "$rep"
      ;;
    251)
      # triage-compare.js: an adjudicator reply is parsed without the CROSS-REVIEW header check
      cat > "$rep" <<'MUT251'
        const obj = j.vendor === 'claude' ? out : parseJsonObject(out) // MUTATED: adjudicator reply not classified
MUT251
      mut_replace_block "$target" '(classifyCrossReview(out).work ? parseJsonObject(out) : null)' 1 "$rep"
      ;;
    252)
      # triage-compare.js: scopePath keeps an absolute path under the repo (brief/changed path spellings diverge)
      cat > "$rep" <<'MUT252'
  // MUTATED: repo prefix not stripped
MUT252
      mut_replace_block "$target" '  if (s.startsWith(`${repoC}/`)) s = s.slice(repoC.length + 1)' 1 "$rep"
      ;;
    253)
      # triage-compare.js: scopePath keeps '.' path components
      cat > "$rep" <<'MUT253'
  return s.split('/').filter(x => x !== '').join('/') // MUTATED: dot components kept
MUT253
      mut_replace_block "$target" '  return s.split('\''/'\'').filter(x => x !== '\'''\'' && x !== '\''.'\'').join('\''/'\'')' 1 "$rep"
      ;;
    254)
      # triage-compare.js: args.files are not normalised at entry (a <repo>/x file reaches the briefs as the real repo path)
      cat > "$rep" <<'MUT254'
const files = (args.files || []).map(f => f.trim()) // MUTATED: args.files not normalised
MUT254
      mut_replace_block "$target" 'const files = (args.files || []).map(f => scopePath(f) || '\''.'\'')' 1 "$rep"
      ;;
    255)
      # triage-compare.js: classifyCrossReview lets a stray EXTERNAL ( line in a cross-review reply count as work
      cat > "$rep" <<'MUT255'
    return line.startsWith(CROSS_HEADER) ? `EXTERNAL (${line.slice(CROSS_HEADER.length)}` : raw // MUTATED: stray EXTERNAL ( line counts
MUT255
      mut_replace_block "$target" '    return line.startsWith(CROSS_HEADER) ?' 1 "$rep"
      ;;
    256)
      # triage-compare.js: classifyExternal counts any non-blank line as work (the verdict header is not required)
      cat > "$rep" <<'MUT256'
    if (line.trim()) return { work: true, kind: 'work', reason: '' } // MUTATED: any line counts as work
MUT256
      mut_replace_block "$target" '    if (line.startsWith('\''EXTERNAL ('\'')) return { work: true, kind: '\''work'\'', reason: '\'''\'' }' 1 "$rep"
      ;;
    257)
      # triage-parity.js: a codex judge reply is scored without the CROSS-REVIEW header check
      cat > "$rep" <<'MUT257'
    else if (o != null) { // MUTATED: judge reply not classified
MUT257
      mut_replace_block "$target" '    else if (classifyCrossReview(o).work) {' 1 "$rep"
      ;;
    258)
      # triage-parity.js: an external review reply with no work is not reported unavailable
      cat > "$rep" <<'MUT258'
    if (cls.kind === 'refused' && false) { rows.push(row(c, c.label, 'unavailable', { reason: noWorkReason(cls) })); return } // MUTATED: no-work review row not unavailable
MUT258
      mut_replace_block "$target" '    if (!cls.work) { rows.push(row(c, c.label, '\''unavailable'\'', { reason: noWorkReason(cls) })); return }' 1 "$rep"
      ;;
    259)
      # triage-parity.js: classifyExternal counts any non-blank line as work (the verdict header is not required)
      cat > "$rep" <<'MUT259'
    if (line.trim()) return { work: true, kind: 'work', reason: '' } // MUTATED: any line counts as work
MUT259
      mut_replace_block "$target" '    if (line.startsWith('\''EXTERNAL ('\'')) return { work: true, kind: '\''work'\'', reason: '\'''\'' }' 1 "$rep"
      ;;
    260)
      # triage-parity.js: its classifyExternal copy drifts from triage-exec.js (REFUSED: token changed; lint 6e pin)
      cat > "$rep" <<'MUT260'
    if (line.startsWith('REFUSED')) return { work: false, kind: 'refused', reason: cut(line.slice('REFUSED:'.length)) || '(no reason given)' } // MUTATED: classifyExternal copy drifted
MUT260
      mut_replace_block "$target" '    if (line.startsWith('\''REFUSED:'\'')) return {' 1 "$rep"
      ;;
    261)
      # parity-report.sh: a refused id token no longer names the offending characters
      cat > "$rep" <<'MUT261'
  if false; then : # MUTATED: refusal does not name the bad characters
MUT261
      mut_replace_block "$target" '  if [ -n "$bad" ]; then echo "'\''$v'\'' contains character(s)' 1 "$rep"
      ;;
    262)
      # parity-report.sh: a result's own ts is ignored at ingest
      cat > "$rep" <<'MUT262'
    TS=$(now_ts); TS_SRC=result # MUTATED: result ts ignored
MUT262
      mut_replace_block "$target" '    TS="$own"; TS_SRC=result' 1 "$rep"
      ;;
    263)
      # parity-report.sh: a model filled from today's tiers file at ingest is ledgered as pinned
      cat > "$rep" <<'MUT263'
def at_ingest($filled): .; # MUTATED: tiers-filled model not flagged
MUT263
      mut_replace_block "$target" 'def at_ingest($filled): if $filled' 1 "$rep"
      ;;
    264)
      # parity-report.sh: stale-lock takeover skips the same-lock re-check (a live lock can be taken over)
      cat > "$rep" <<'MUT264'
  if true; then # MUTATED: takeover skips the same-lock re-check
MUT264
      mut_replace_block "$target" '  if [ -n "$ino" ] && [ "$(lock_ino "$lock")" = "$ino" ] && [ "$got" = "$want" ]; then' 1 "$rep"
      ;;
    265)
      # parity-report.sh: stale-lock takeover ignores the takeover mutex (two takers can race)
      cat > "$rep" <<'MUT265'
  if false; then # MUTATED: takeover mutex ignored
MUT265
      mut_replace_block "$target" '  if ! mkdir "$m" 2>/dev/null; then' 1 "$rep"
      ;;
    266)
      # parity-report.sh: an orphaned takeover mutex is never cleared
      cat > "$rep" <<'MUT266'
    : # MUTATED: orphaned mutex never cleared
MUT266
      mut_replace_block "$target" '    if [ "$TAKEOVER_WAIT" -ge 50 ]; then rmdir "$m" 2>/dev/null; TAKEOVER_WAIT=0; fi' 1 "$rep"
      ;;
    267)
      # parity-report.sh: an ingest-time ts is not flagged inferred-at-ingest
      cat > "$rep" <<'MUT267'
    TS=$(now_ts); TS_SRC=result # MUTATED: ingest-time ts not flagged
MUT267
      mut_replace_block "$target" '    TS=$(now_ts); TS_SRC=inferred-at-ingest' 1 "$rep"
      ;;
    268)
      # parity-report.sh: rates counts configs no inline bake-off can reach as gaps
      cat > "$rep" <<'MUT268'
                 | . # MUTATED: unreachable configs are gaps again
MUT268
      mut_replace_block "$target" '                 | select(($reach | index([{vendor: $V, modelId: $c.modelId, effort: $c.effort}])) != null)' 1 "$rep"
      ;;
    269)
      # parity-report.sh: rates never reports the unsampleable state (a level with nothing reachable stays in explore)
      cat > "$rep" <<'MUT269'
        | if false # MUTATED: unsampleable level stays in explore
MUT269
      mut_replace_block "$target" '        | if ($reach | length) == 0' 1 "$rep"
      ;;
    270)
      # triage-stats.sh: a workflow agent's transcript is attributed to the wrong session
      cat > "$rep" <<'MUT270'
  sess="$(basename "$(dirname "$(dirname "$f")")")" # MUTATED: workflow agents lumped
MUT270
      mut_replace_block "$target" '  sess="${f%/subagents/*}"; sess="${sess##*/}"' 1 "$rep"
      ;;
    271)
      # triage-usage.sh: repeated message ids are summed instead of counted once
      cat > "$rep" <<'MUT271'
      | sort_by(.i) # MUTATED: repeated message ids summed
MUT271
      mut_replace_block "$target" '      | group_by(.k) | map(max_by(.i)) | sort_by(.i)' 1 "$rep"
      ;;
    272)
      # triage-usage.sh: a corrupt transcript line ends the file (later records dropped)
      cat > "$rep" <<'MUT272'
       catch "CORRUPT") end' "$f" 2>/dev/null | sed '/^"CORRUPT"$/,$d')" # MUTATED: a corrupt line ends the file
MUT272
      mut_replace_block "$target" '       catch "CORRUPT") end'\'' "$f" 2>/dev/null)"' 1 "$rep"
      ;;
    273)
      # parity-report.sh: id_tokens drops '@' from its family split (lint 6d vs triage-exec modelTokens)
      cat > "$rep" <<'MUT273'
def id_tokens: ascii_downcase | [splits("[-._:+]")]; # MUTATED: family split drifts from modelTokens
MUT273
      mut_replace_block "$target" 'def id_tokens: ascii_downcase | [splits("[-._:+@]")];' 1 "$rep"
      ;;
    274)
      # triage-exec.js: modelTokens drops '@' from its split (lint 6c/6d family-split)
      cat > "$rep" <<'MUT274'
const modelTokens = m => String(m || '').toLowerCase().split(/[-._:+]/).filter(Boolean) // MUTATED: split drifts from parity-report
MUT274
      mut_replace_block "$target" 'const modelTokens = m => String(m || '\'''\'').toLowerCase().split(/[-._:+@]/).filter(Boolean)' 1 "$rep"
      ;;
    275)
      # triage.md: names a model id in prose (lint check 7, model ids live in config/tiers.json)
      cat > "$rep" <<'MUT275'
## How work flows
- MUTATED: danger work runs on gpt-6-astra
MUT275
      mut_replace_block "$target" '## How work flows' 1 "$rep"
      ;;
    276)
      # ext-run.sh: a hard-coded model id (lint check 7)
      cat > "$rep" <<'MUT276'
#!/bin/bash
HARDCODED_MODEL=gpt-6-sol # MUTATED: hard-coded model id
MUT276
      mut_replace_block "$target" '#!/bin/bash' 1 "$rep"
      ;;
    277)
      # stage-worktree.sh: apply --require-clean omits rename/copy SOURCE paths from the patch headers
      cat > "$rep" <<'MUT277'
      1;' "$2" || exit 1 # MUTATED: rename sources not listed
MUT277
      mut_replace_block "$target" '      if ($hd && /^(?:rename|copy) from' 1 "$rep"
      ;;
    278)
      # stage-worktree.sh: apply --require-clean reads a failed git status as clean
      cat > "$rep" <<'MUT278'
    if ! { tr '\n' '\000' < "$tmp/paths" | xargs -0 git -C "$R" --literal-pathspecs --no-optional-locks status --porcelain=v1 -uall -- > "$tmp/dirty" 2>"$tmp/dirty.err" || true; }; then # MUTATED: failed status read as clean
MUT278
      mut_replace_block "$target" '    if ! tr '\''\n'\'' '\''\000'\'' < "$tmp/paths" | xargs -0 git -C "$R" --literal-pathspecs --no-optional-locks status' 1 "$rep"
      ;;
    279)
      # stage-worktree.sh: apply ignores a failed path listing (paths_ok stays 1)
      cat > "$rep" <<'MUT279'
  patch_paths "$R" "$PATCH" "$tmp/paths" || true # MUTATED: listing failure ignored
MUT279
      mut_replace_block "$target" '  patch_paths "$R" "$PATCH" "$tmp/paths" || paths_ok=0' 1 "$rep"
      ;;
    280)
      # stage-worktree.sh: a failed write over unlistable paths is measured as unmodified
      cat > "$rep" <<'MUT280'
  modified() { paths_state "$R" "$tmp/paths" "$tmp/after"; if cmp -s "$tmp/before" "$tmp/after"; then echo false; else echo true; fi; } # MUTATED: unknown paths measured as clean
MUT280
      mut_replace_block "$target" '  modified() { paths_state' 1 "$rep"
      ;;
    281)
      # stage-worktree.sh: the ignored-file fingerprint uses whole-second mtimes (a same-second rewrite goes unseen)
      cat > "$rep" <<'MUT281'
      my $hires = 0; # MUTATED: whole-second mtimes
MUT281
      mut_replace_block "$target" '      my $hires = eval' 1 "$rep"
      ;;
    282)
      # stage-worktree.sh: the ignored-file list stops excluding .DS_Store
      cat > "$rep" <<'MUT282'
      my @p = grep { !m{^\.claude/} && !m{(^|/)PROJECT_MEMORY[^/]*\.md$} } # MUTATED: .DS_Store not excluded
MUT282
      mut_replace_block "$target" '      my @p = grep { !m{^\.claude/}' 1 "$rep"
      ;;
    283)
      # stage-worktree.sh: apply with a non-repo --repo falls back to the cwd's repo
      cat > "$rep" <<'MUT283'
  local R log chk3 tmp dirty paths_ok
  R=$(repo_top "$REPO") # MUTATED: a non-repo --repo falls back to the cwd
MUT283
      mut_replace_block "$target" '  local R log chk3 tmp dirty paths_ok' 2 "$rep"
      ;;
    284)
      # parity-suite.sh: ignored_tree hashes nothing (ignored files are not fingerprinted)
      cat > "$rep" <<'MUT284'
  lines="" # MUTATED: ignored files not fingerprinted
MUT284
      mut_replace_block "$target" '  lines=$("$SCRIPT_DIR/stage-worktree.sh" ignored --repo "$top") || return 1' 1 "$rep"
      ;;
    285)
      # review-stage.sh: fingerprint omits the ignored-files hash
      cat > "$rep" <<'MUT285'
  ignored=$(git -C "$R" hash-object --stdin < /dev/null) # MUTATED: ignored not fingerprinted
MUT285
      mut_replace_block "$target" '  ignored=$(git -C "$R" hash-object --stdin < "$W/ign.keep")' 1 "$rep"
      ;;
    286)
      # review-stage.sh: fingerprint compare ignores the ignored part
      cat > "$rep" <<'MUT286'
        (empty) ] as $ch # MUTATED: ignored not compared
MUT286
      mut_replace_block "$target" '        (if ($x.ignored | type) == "string"' 1 "$rep"
      ;;
    287)
      # review-stage.sh: deny-refresh resolves the repo top with an inline resolver (case/symlink spelling drifts from repo_top)
      cat > "$rep" <<'MUT287'
  if R=$(git -C "$REPO" rev-parse --show-toplevel 2>/dev/null) && R=$(cd "$R" && pwd -P); then # MUTATED: inline resolver
MUT287
      mut_replace_block "$target" '  if R=$(resolve_top "$REPO"); then' 1 "$rep"
      ;;
    288)
      # review-stage.sh: fingerprint with a non-repo --repo falls back to the cwd's repo
      cat > "$rep" <<'MUT288'
  [ -z "$FP_OUT" ] || check_abs --out "$FP_OUT"
  R=$(repo_top "$REPO") # MUTATED: a non-repo --repo falls back to the cwd
MUT288
      mut_replace_block "$target" '  [ -z "$FP_OUT" ] || check_abs --out "$FP_OUT"' 2 "$rep"
      ;;
    289)
      # ext-run.sh: stale build worktrees are never reaped (the reaper call is removed)
      cat > "$rep" <<'MUT289'
  : # MUTATED: stale build worktrees never reaped
MUT289
      mut_replace_block "$target" '  reap_stale_builds' 1 "$rep"
      ;;
    290)
      # ext-run.sh: a live run's build worktree is reaped (the pid-alive check is removed)
      cat > "$rep" <<'MUT290'
        : # MUTATED: a live run's worktree reaped
MUT290
      mut_replace_block "$target" '        ps -p "$pid" >/dev/null 2>&1 && continue' 1 "$rep"
      ;;
    291)
      # ext-run.sh: the reaper skips every entry (stale builds are never reaped)
      cat > "$rep" <<'MUT291'
        continue # MUTATED: reaper never reaps
MUT291
      mut_replace_block "$target" '        ps -p "$pid" >/dev/null 2>&1 && continue' 1 "$rep"
      ;;
    292)
      # ext-run.sh: the locked build worktree carries no lock reason (the reaper cannot attribute it)
      cat > "$rep" <<'MUT292'
  if ! git -C "$BUILD_REPO" -c core.hooksPath=/dev/null worktree add --lock --detach "$STAGE/build" HEAD >"$STAGE/meta/worktree.log" 2>&1; then # MUTATED: lock carries no reason
MUT292
      mut_replace_block "$target" '  if ! git -C "$BUILD_REPO" -c core.hooksPath=/dev/null worktree add --lock' 1 "$rep"
      ;;
    293)
      # ext-run.sh: git worktree add runs the caller's hooks (core.hooksPath not neutralised)
      cat > "$rep" <<'MUT293'
  if ! git -C "$BUILD_REPO" worktree add --lock --reason "ext-run $$" --detach "$STAGE/build" HEAD >"$STAGE/meta/worktree.log" 2>&1; then # MUTATED: hooks run for worktree add
MUT293
      mut_replace_block "$target" '  if ! git -C "$BUILD_REPO" -c core.hooksPath=/dev/null worktree add --lock' 1 "$rep"
      ;;
    294)
      # ext-run.sh: the stage-base commit runs the caller's hooks (core.hooksPath not neutralised)
      cat > "$rep" <<'MUT294'
  git -C "$BUILD_WT" -c user.email=ext-run@localhost -c user.name=ext-run -c commit.gpgsign=false \
MUT294
      mut_replace_block "$target" '  git -C "$BUILD_WT" -c user.email=ext-run@localhost' 1 "$rep"
      ;;
    296)
      # install.sh: the subagent-model upgrade ignores the ownership marker (a downgraded legacy value is re-upgraded)
      cat > "$rep" <<'MUT296'
  elif is_legacy_subagent_model "$1"; then echo "upgrade-legacy" # MUTATED: marker ignored for legacy values
MUT296
      mut_replace_block "$target" '  elif [ "$2" = "null" ] && is_legacy_subagent_model "$1"; then echo "upgrade-legacy"' 1 "$rep"
      ;;
    297)
      # install.sh: CLAUDE_DIR is not canonicalised
      cat > "$rep" <<'MUT297'
CLAUDE_DIR="$CLAUDE_DIR_GIVEN" # MUTATED: CLAUDE_DIR not canonicalised
MUT297
      mut_replace_block "$target" 'CLAUDE_DIR=$(canon_dir "$CLAUDE_DIR_GIVEN")' 1 "$rep"
      ;;
    298)
      # uninstall.sh: CLAUDE_DIR is not canonicalised
      cat > "$rep" <<'MUT298'
CLAUDE_DIR="$CLAUDE_DIR_GIVEN" # MUTATED: CLAUDE_DIR not canonicalised
MUT298
      mut_replace_block "$target" 'CLAUDE_DIR=$(canon_dir "$CLAUDE_DIR_GIVEN")' 1 "$rep"
      ;;
    299)
      # uninstall.sh: settings.json is written last again (a CLAUDE.md failure leaves settings half-removed)
      cat > "$rep" <<'MUT299E0'
  : # MUTATED: settings written last
MUT299E0
      mut_replace_block "$target" '  apply_file "$SETTINGS_TMP" "$SETTINGS" || die "could not write $SETTINGS — nothing was changed."' 2 "$rep"
      cat > "$rep" <<'MUT299E1'
if [ -n "$SETTINGS_TMP" ]; then apply_file "$SETTINGS_TMP" "$SETTINGS" || die "could not write $SETTINGS."; fi
if [ -n "${SUB_LEFT:-}" ]; then
MUT299E1
      mut_replace_block "$target" 'if [ -n "${SUB_LEFT:-}" ]; then' 1 "$rep"
      ;;
    300)
      # uninstall.sh: a CLAUDE.md write failure is ignored (files removed anyway)
      cat > "$rep" <<'MUT300'
    apply_file "$CLAUDE_MD_TMP" "$CLAUDE_DIR/CLAUDE.md" || true # MUTATED: CLAUDE.md write failure ignored
MUT300
      mut_replace_block "$target" '    apply_file "$CLAUDE_MD_TMP" "$CLAUDE_DIR/CLAUDE.md" \' 2 "$rep"
      ;;
    301)
      # install.sh: an outdated pointer line is not detected (never migrated)
      cat > "$rep" <<'MUT301'
  rc=1 # MUTATED: outdated pointer not detected
MUT301
      mut_replace_block "$target" '  rc=0; has_line "$CLAUDE_DIR/CLAUDE.md" "$(old_pointer_line)" || rc=$?' 1 "$rep"
      ;;
    302)
      # uninstall.sh: the previous pointer-line spelling is left in CLAUDE.md
      cat > "$rep" <<'MUT302'
  drop_lines "$CLAUDE_DIR/CLAUDE.md" "$(pointer_line)" "MUTATED: old pointer kept" > "$CLAUDE_MD_TMP" \
MUT302
      mut_replace_block "$target" '  drop_lines "$CLAUDE_DIR/CLAUDE.md" "$(pointer_line)" "$(old_pointer_line)"' 1 "$rep"
      ;;
    304)
      # install.sh: POINTER_TAIL reverts to the previous spelling (no in-band fallback; the current line is treated as outdated)
      cat > "$rep" <<'MUT304'
POINTER_TAIL="/triage.md) reaches the main session through a SessionStart hook; subagents don't receive it." # MUTATED: old pointer tail
MUT304
      mut_replace_block "$target" 'POINTER_TAIL="' 1 "$rep"
      ;;
    306)
      # stage-worktree.sh: rev_file reads .triage-leakignore / .triage-stage-links from the working tree, not the commit (an uncommitted edit widens the grant)
      cat > "$rep" <<'MUT306'
  cat "$1/$3" > "$4" 2>/dev/null || { : > "$4"; return 1; } # MUTATED: working-tree copy read
MUT306
      mut_replace_block "$target" '  git -C "$1" cat-file blob "$sha" > "$4" 2>/dev/null || { : > "$4"; return 2; }' 1 "$rep"
      ;;
    307)
      # stage-worktree.sh: leak-exclusion matches are not counted (excluded stays 0, the exclusion is invisible)
      cat > "$rep" <<'MUT307'
      @p = grep { !$x{$_} } @p; # MUTATED: excluded paths not counted
MUT307
      mut_replace_block "$target" '      @p = grep { !($x{$_} && ++$xn) } @p;' 1 "$rep"
      ;;
    308)
      # stage-worktree.sh: the .triage-leakignore blob is not part of the fingerprint (a change of the patterns is invisible)
      cat > "$rep" <<'MUT308'
    : # MUTATED: leakignore patterns blob not fingerprinted
MUT308
      mut_replace_block "$target" '    printf '\''\tleakignore:%s\n'\''' 1 "$rep"
      ;;
    309)
      # stage-worktree.sh: leakcheck re-reads the leak-exclusion patterns from HEAD instead of the copy kept at create
      cat > "$rep" <<'MUT309'
  rev_file "$R" HEAD "$LEAKIGNORE" "$D/now.li"; if [ -s "$D/now.li" ]; then pf="$D/now.li"; else pf=""; fi # MUTATED: patterns re-read from HEAD at leakcheck
MUT309
      mut_replace_block "$target" '  [ -s "$pf" ] || pf=""' 1 "$rep"
      ;;
    310)
      # stage-worktree.sh: a path tracked in the repo may be stage-linked
      cat > "$rep" <<'MUT310'
        "in the repo") false ;; # MUTATED: a tracked path may be linked
MUT310
      mut_replace_block "$target" '        "in the repo") tracked_in "$r" "$p" ;;' 1 "$rep"
      ;;
    311)
      # stage-worktree.sh: a .. component is no longer refused in a stage-link path
      cat > "$rep" <<'MUT311'
      case "/$p/" in */./*|*//*) reason="not a normalized repo-relative path" ;; esac # MUTATED: .. component allowed
MUT311
      mut_replace_block "$target" '      case "/$p/" in */../*) reason="contains a .. component"' 1 "$rep"
      ;;
    312)
      # stage-worktree.sh: a path the repo does not gitignore may be stage-linked
      cat > "$rep" <<'MUT312'
      case $? in 0|1) ;; *) reason="git check-ignore failed" ;; esac # MUTATED: a path the repo does not ignore may be linked
MUT312
      mut_replace_block "$target" '      case $? in 0) ;; 1) reason="not gitignored in the repo"' 1 "$rep"
      ;;
    313)
      # stage-worktree.sh: stage links are not taken out of the index (diff stages the symlinks, a candidate-staged one too)
      cat > "$rep" <<'MUT313'
    : # MUTATED: stage links not excluded from the patch
MUT313
      mut_replace_block "$target" '    git -C "$WT" update-index --force-remove -- "$lp" >/dev/null 2>&1 || { bad="could not unstage the stage link $lp in $WT"; break; }' 1 "$rep"
      ;;
    314)
      # stage-worktree.sh: link makes an empty directory instead of the symlink
      cat > "$rep" <<'MUT314'
    if ! { mkdir -p "$w/$p"; }; then # MUTATED: an empty dir instead of the link
MUT314
      mut_replace_block "$target" '    if ! { mkdir -p "$w/$(dirname "$p")" && ln -s "$r/$p" "$w/$p"; }; then' 1 "$rep"
      ;;
    315)
      # stage-worktree.sh: a main working tree counts as a linked worktree (link would write into the real repo)
      cat > "$rep" <<'MUT315'
  : # MUTATED: a main working tree counts as linked
MUT315
      mut_replace_block "$target" '  [ "$gd" != "$cdir" ] || return 1' 1 "$rep"
      ;;
    316)
      # stage-worktree.sh: link accepts a worktree of another repo
      cat > "$rep" <<'MUT316'
  : # MUTATED: a worktree of another repo is accepted
MUT316
      mut_replace_block "$target" '  [ "$(common_dir "$W")" = "$(common_dir "$R")" ] || usage' 1 "$rep"
      ;;
    317)
      # stage-worktree.sh: a symlink in the repo may be stage-linked
      cat > "$rep" <<'MUT317'
      if false; then : # MUTATED: a symlink in the repo may be linked
MUT317
      mut_replace_block "$target" '      if [ -L "$r/$p" ]; then reason="a symlink in the repo"' 1 "$rep"
      ;;
    318)
      # stage-worktree.sh: stage links are counted in diff's ignoredNew (a linked toolchain looks like an unpatchable new file)
      cat > "$rep" <<'MUT318'
  ign=$(git -C "$WT" --no-optional-locks ls-files -z -o -i --exclude-standard 2>/dev/null | tr '\000' '\n' | grep -cvx '\.parity-env') # MUTATED: stage links counted in ignoredNew
MUT318
      mut_replace_block "$target" '  ign=$(git -C "$WT" --no-optional-locks ls-files -z -o -i --exclude-standard 2>/dev/null | tr '\''\000'\'' '\''\n'\'' | grep -cvxF -f "$sl")' 1 "$rep"
      ;;
    319)
      # stage-worktree.sh: create links nothing into the staged worktrees
      cat > "$rep" <<'MUT319'
    : > "$D/links.links"; : > "$D/links.refused" # MUTATED: create links nothing
MUT319
      mut_replace_block "$target" '    make_links "$R" "$SHA" "$D/wt-$i" "$D/grants" "$D/links" || { rollback; exit 1; }' 1 "$rep"
      ;;
    320)
      # stage-worktree.sh: create ignores .triage-leakignore (no exclusions kept for leakcheck)
      cat > "$rep" <<'MUT320'
  : > "$D/fingerprint.leakignore"; rc=1 # MUTATED: create ignores .triage-leakignore
MUT320
      mut_replace_block "$target" '  rev_file "$R" "$SHA" "$LEAKIGNORE" "$D/fingerprint.leakignore"; rc=$?' 1 "$rep"
      ;;
    321)
      # triage-exec.js: the toolchain pre-flight never skips (a bake-off runs on checks whose toolchain the staged worktrees lack)
      cat > "$rep" <<'MUT321'
  if (false) { // MUTATED: toolchain gap never skips
MUT321
      mut_replace_block "$target" '  if (gap.length) {' 1 "$rep"
      ;;
    322)
      # triage-exec.js: a linked path covers by string prefix, not path component (.ven covers .venv/bin/x)
      cat > "$rep" <<'MUT322'
  const under = (p, e) => p === e || p.startsWith(e) // MUTATED: link coverage by string prefix
MUT322
      mut_replace_block "$target" '  const under = (p, e) => p === e || p.startsWith(`${e}/`)' 1 "$rep"
      ;;
    323)
      # triage-exec.js: an untracked (not ignored) check path is no toolchain gap
      cat > "$rep" <<'MUT323'
  return cc.paths.filter(x => (x.state === 'ignored') && // MUTATED: untracked is no gap
MUT323
      mut_replace_block "$target" '  return cc.paths.filter(x => (x.state' 1 "$rep"
      ;;
    324)
      # triage-exec.js: one environment-invalid candidate is enough to skip the bake-off (a real fail by the other is hidden)
      cat > "$rep" <<'MUT324'
  if (envInvalid(p) || envInvalid(ch)) return { apply: null, toolchain: true, why: `${TOOLCHAIN_REASON} (every candidate's checks exited 126/127, and so did the pristine base's)` } // MUTATED: either candidate skips
MUT324
      mut_replace_block "$target" '  if (envInvalid(p) && envInvalid(ch)) return' 1 "$rep"
      ;;
    325)
      # triage-exec.js: a toolchain-invalid bake-off choice is not skipped (the run goes on to apply/ingest)
      cat > "$rep" <<'MUT325'
  if (false) { // MUTATED: toolchain choice not skipped
MUT325
      mut_replace_block "$target" '  if (choice.toolchain) {' 1 "$rep"
      ;;
    326)
      # triage-exec.js: an empty or garbled link --check answer (linkrc 0) reads as no links instead of an unusable reply
      cat > "$rep" <<'MUT326'
  const link = linkRc === '0' ? (parseLinkCheck(linkJson) || { links: [], refused: [] }) : null // MUTATED: garbled owner answer read as no links
MUT326
      mut_replace_block "$target" '  const link = linkRc === '\''0'\'' ? parseLinkCheck(linkJson) : null' 1 "$rep"
      ;;
    327)
      # triage-exec.js: parseCleanCheck accepts a different number of path lines than were asked
      cat > "$rep" <<'MUT327'
  if (pathTags.some(x => !x || !PATH_STATES.includes(x.state)) || // MUTATED: path count unchecked
MUT327
      mut_replace_block "$target" '  if (pathTags.length !== asked.length ||' 1 "$rep"
      ;;
    328)
      # triage-exec.js: a FAILED link --check (linkrc != 0) reads as no links (the bake-off goes on to the gap check)
      cat > "$rep" <<'MUT328'
  const link = linkRc === '0' ? parseLinkCheck(linkJson) : { links: [], refused: [] } // MUTATED: a failed owner read as no links
MUT328
      mut_replace_block "$target" '  const link = linkRc === '\''0'\'' ? parseLinkCheck(linkJson) : null' 1 "$rep"
      ;;
    329)
      # triage-compare.js: only exit 127 grades a check-environment failure (126, not executable, grades fail)
      cat > "$rep" <<'MUT329'
const CHECK_ENV_RC = [127] // MUTATED: 126 not an environment failure
MUT329
      mut_replace_block "$target" 'const CHECK_ENV_RC = [126, 127]' 1 "$rep"
      ;;
    330)
      # triage-compare.js: a check exiting 126/127 grades pass/fail, not invalid (check-environment)
      cat > "$rep" <<'MUT330'
  if (false) { // MUTATED: environment grade disabled
MUT330
      mut_replace_block "$target" '  if (pc.applies === true && CHECK_ENV_RC.includes(pc.rc)) {' 1 "$rep"
      ;;
    331)
      # triage-compare.js: a LEAK-voided grade keeps its check-environment invalidReason (the leak is misreported as the toolchain)
      cat > "$rep" <<'MUT331'
  if (leakInfo.leak === true) return Object.assign({}, g, { status: 'invalid', tail: `LEAK — ${leakInfo.detail || 'the real repo changed during the run'}` }) // MUTATED: leak keeps invalidReason
MUT331
      mut_replace_block "$target" 'if (leakInfo.leak === true) return Object.assign({}, g, { status: '\''invalid'\'', invalidReason: null,' 1 "$rep"
      ;;
    332)
      # parity-report.sh: void takes no ledger lock (a concurrent ingest can interleave)
      cat > "$rep" <<'MUT332'
  LC_ALL=C grep -q '[[:cntrl:]]' <<< "$REASON" && usage "--reason must be one line of plain text"
  : # MUTATED: void takes no ledger lock
MUT332
      mut_replace_block "$target" '  LC_ALL=C grep -q '\''[[:cntrl:]]'\'' <<< "$REASON" && usage' 2 "$rep"
      ;;
    333)
      # parity-report.sh: void accepts a run id that is not in the ledger
      cat > "$rep" <<'MUT333'
  if false; then # MUTATED: unknown run ids accepted
MUT333
      mut_replace_block "$target" '  if ! jq -e -s --arg r "$RUN" '\''any(.[]; .source != "void" and .run != null' 1 "$rep"
      ;;
    334)
      # parity-report.sh: voiding an already-voided run appends a second marker
      cat > "$rep" <<'MUT334'
  if false; then # MUTATED: re-void appends again
MUT334
      mut_replace_block "$target" '  if jq -e -s --arg r "$RUN" '\''any(.[]; .source == "void"' 1 "$rep"
      ;;
    335)
      # parity-report.sh: report aggregates the rows of voided runs (the void marker has no effect)
      cat > "$rep" <<'MUT335'
| ($objs0 | map(select(.source != "void"))) as $objs # MUTATED: voided rows kept
MUT335
      mut_replace_block "$target" '| ($objs0 | map(select(.source != "void" and ((.run | type) == "null"' 1 "$rep"
      ;;
    336)
      # parity-report.sh: void markers and voided rows are counted as malformed lines
      cat > "$rep" <<'MUT336'
| {ledger: $ledger, tiers: $tiersPath, lines: $total, malformed: ($total - ($ok | length) - ($rvAll | length) ), # MUTATED: void rows counted as malformed
MUT336
      mut_replace_block "$target" 'malformed: ($total - ($ok | length)' 1 "$rep"
      ;;
    337)
      # patch-check.sh: the grading worktree never gets the stage links
      cat > "$rep" <<'MUT337'
  : > "$1"; : > "$3"; return 0 # MUTATED: grading worktree never linked
MUT337
      mut_replace_block "$target" '  js=$("$STAGE_WT" link --repo "$REPO" --base "$BASE_SHA" --worktree "$WT" 2> "$2") || return 1' 1 "$rep"
      ;;
    338)
      # patch-check.sh: the pristine stage links stay while the patch is applied
      cat > "$rep" <<'MUT338'
  if ! link_wt "$L0" "$log.link0"; then # MUTATED: links kept while the patch is applied
MUT338
      mut_replace_block "$target" '  if ! link_wt "$L0" "$log.link0" || ! unlink_wt "$L0"; then' 1 "$rep"
      ;;
    339)
      # patch-check.sh: a patch occupying a stage-linked path is graded
      cat > "$rep" <<'MUT339'
  if false; then # MUTATED: a patch occupying a linked path is graded
MUT339
      mut_replace_block "$target" '  if ! cmp -s "$L0" "$L1"; then' 1 "$rep"
      ;;
    340)
      # patch-check.sh: an overlay holding a stage-linked path is copied
      cat > "$rep" <<'MUT340'
    : # MUTATED: overlay may hold a linked path
MUT340
      mut_replace_block "$target" '    if [ -e "$OVERLAY/$lp" ] || [ -L "$OVERLAY/$lp" ]; then echo "it holds $lp, a stage-linked path (.triage-stage-links)"; return 0; fi' 1 "$rep"
      ;;
    341)
      # patch-check.sh: a failed stage-link step reads as no links
      cat > "$rep" <<'MUT341'
  js=$("$STAGE_WT" link --repo "$REPO" --base "$BASE_SHA" --worktree "$WT" 2> "$2") || js='{"step":"link","links":[],"refused":[],"env":null}' # MUTATED: a failed link step reads as no links
MUT341
      mut_replace_block "$target" '  js=$("$STAGE_WT" link --repo "$REPO" --base "$BASE_SHA" --worktree "$WT" 2> "$2") || return 1' 1 "$rep"
      ;;
    342)
      # patch-check.sh: a missing stage-worktree.sh is not exit 2
      cat > "$rep" <<'MUT342'
: # MUTATED: missing stage-worktree.sh not fatal
MUT342
      mut_replace_block "$target" '[ -x "$STAGE_WT" ] || usage "stage-worktree.sh is missing beside patch-check.sh' 1 "$rep"
      ;;
    343)
      # stage-worktree.sh: an opt-in file that cannot be READ at the sha (rev_file rc 2) reads as absent (no links / no exclusions)
      cat > "$rep" <<'MUT343'
  git -C "$1" cat-file blob "$sha" > "$4" 2>/dev/null || { : > "$4"; return 1; } # MUTATED: a read failure reads as absent
MUT343
      mut_replace_block "$target" '  git -C "$1" cat-file blob "$sha" > "$4" 2>/dev/null || { : > "$4"; return 2; }' 1 "$rep"
      ;;
    344)
      # stage-worktree.sh: an unreadable link manifest reads as no links (diff goes on)
      cat > "$rep" <<'MUT344'
  cat "$gd/$MANIFEST" > "$out.m" 2>/dev/null || : > "$out.m" # MUTATED: unreadable manifest read as empty
MUT344
      mut_replace_block "$target" '  cat "$gd/$MANIFEST" > "$out.m" 2>/dev/null || { rm -f "$out.m"; return 1; }' 1 "$rep"
      ;;
    345)
      # stage-worktree.sh: diff takes every untracked path as a candidate stage link (the manifest bypassed: a candidate-created symlink is dropped from its patch)
      cat > "$rep" <<'MUT345'
  git -C "$w" ls-files -o > "$out.m" 2>/dev/null || { rm -f "$out.m"; return 1; } # MUTATED: every untracked symlink is a stage link
MUT345
      mut_replace_block "$target" '  cat "$gd/$MANIFEST" > "$out.m" 2>/dev/null || { rm -f "$out.m"; return 1; }' 1 "$rep"
      ;;
    346)
      # stage-worktree.sh: no scan for a toolchain bound to the source repo (an editable venv is linked)
      cat > "$rep" <<'MUT346'
      bf=""; brc=0 # MUTATED: no bound-toolchain scan
MUT346
      mut_replace_block "$target" '      bf=$(bound_file "$r" "$p"); brc=$?' 1 "$rep"
      ;;
    350)
      # stage-worktree.sh: link reads the grants at the moving HEAD, not at --base
      cat > "$rep" <<'MUT350'
  read_grants "$R" HEAD "$tmp/g" || exit 1 # MUTATED: link grants read at HEAD
MUT350
      mut_replace_block "$target" '  read_grants "$R" "$SHA" "$tmp/g" || exit 1' 1 "$rep"
      ;;
    351)
      # stage-worktree.sh: create reads the grants at HEAD, not at the staged sha
      cat > "$rep" <<'MUT351'
  read_grants "$R" HEAD "$D/grants" || { rollback; exit 1; } # MUTATED: create grants read at HEAD
MUT351
      mut_replace_block "$target" '  read_grants "$R" "$SHA" "$D/grants" || { rollback; echo "stage-worktree: could not read the stage grants at $SHA" >&2; exit 1; }' 1 "$rep"
      ;;
    353)
      # patch-check.sh: an empty or malformed link result reads as no links (graded, not harness)
      cat > "$rep" <<'MUT353'
    then .[0].links[] else empty end' > "$1" 2>> "$2" || return 1 # MUTATED: a malformed link result reads as no links
MUT353
      mut_replace_block "$target" '    then .[0].links[] else error("no well-formed link result") end'\'' > "$1" 2>> "$2" || return 1' 1 "$rep"
      ;;
    354)
      # patch-check.sh: an overlay is copied through a symlink the patch made (no alias guard)
      cat > "$rep" <<'MUT354'
        if (0) { } # MUTATED: no overlay alias guard
MUT354
      mut_replace_block "$target" '        if (-l $at) { print "its $_ would be copied through $at, a symlink in the patched worktree\n"; exit 0 }' 1 "$rep"
      ;;
    356)
      # patch-check.sh: --baseline-on is ignored (no baseRc: the pristine base never checked)
      cat > "$rep" <<'MUT356'
        brc="" brcs="" # MUTATED: the pristine base never checked
MUT356
      mut_replace_block "$target" '        base_rcs' 2 "$rep"
      ;;
    357)
      # triage-compare.js: a check exiting 126/127 is check-environment without the pristine base failing the same way
      cat > "$rep" <<'MUT357'
    if (true) { // MUTATED: no pristine-base confirmation
MUT357
      mut_replace_block "$target" '    if (sameWay) {' 1 "$rep"
      ;;
    358)
      # triage-compare.js: a 126/127 with no baseRc grades as the candidate's fail
      cat > "$rep" <<'MUT358'
    if (!pinned || !Array.isArray(baseRcs)) { // MUTATED: an unknown base reads as the candidate's fail
MUT358
      mut_replace_block "$target" '    if (!pinned || !baseOk) {' 1 "$rep"
      ;;
    359)
      # triage-compare.js: patch-check is not given --baseline-on (no baseRc ever)
      cat > "$rep" <<'MUT359'
      (overlay ? ` --overlay ${shq(overlay)}` : '') + // MUTATED: no --baseline-on
MUT359
      mut_replace_block "$target" '      (overlay ? ` --overlay ${shq(overlay)}` : '\'''\'') + ` --baseline-on ${CHECK_ENV_RC.join('\'','\'')}` +' 1 "$rep"
      ;;
    361)
      # triage-exec.js: a toolchain bound to the source repo is skipped with the untracked-toolchain reason
      cat > "$rep" <<'MUT361'
    rec.reason = TOOLCHAIN_REASON // MUTATED: a bound toolchain reads as untracked
MUT361
      mut_replace_block "$target" '    rec.reason = gap.some(x => x.bound) ? BOUND_REASON : TOOLCHAIN_REASON' 1 "$rep"
      ;;
    362)
      # triage-exec.js: an entry the stage-link owner REFUSED still covers a check path (the pre-flight re-grants it)
      cat > "$rep" <<'MUT362'
    !cc.link.links.concat(cc.link.refused.map(r => r.path)).some(e => under(x.path, e))) // MUTATED: a refused entry covers
MUT362
      mut_replace_block "$target" '    !cc.link.links.some(e => under(x.path, e)))' 1 "$rep"
      ;;
    363)
      # stage-worktree.sh: a link is made but not recorded in the manifest (diff then puts it in the patch)
      cat > "$rep" <<'MUT363'
      if false; then # MUTATED: links not recorded in the manifest
MUT363
      mut_replace_block "$target" '      if ! { grep -qxF -- "$p" "$mf" 2>/dev/null || printf '\''%s\n'\'' "$p" >> "$mf"; }; then' 1 "$rep"
      ;;
    364)
      # stage-worktree.sh: a RELATIVE .pth entry is not resolved (only absolute lines are checked): ../../../src into the repo is linked
      cat > "$rep" <<'MUT364'
            next if $l eq "" || $l =~ /^#/ || $l =~ /^import[ \t]/ || $l !~ m{^/}; # MUTATED: relative .pth entries not resolved
MUT364
      mut_replace_block "$target" '            next if $l eq "" || $l =~ /^#/ || $l =~ /^import[ \t]/;' 1 "$rep"
      ;;
    365)
      # stage-worktree.sh: symlinks inside the linked path are not checked (node_modules/local -> ../packages/local is linked)
      cat > "$rep" <<'MUT365'
          # MUTATED: symlinks inside the linked path not checked
MUT365
      mut_replace_block "$target" '          if (-l $f) { my $t = phys($f, 0); defined $t or err("$rel is a symlink loop");' 2 "$rep"
      ;;
    366)
      # stage-worktree.sh: the bound-toolchain scan is unbounded (STAGE_WT_BOUND_SCAN_MAX ignored)
      cat > "$rep" <<'MUT366'
          ++$n; # MUTATED: the scan is unbounded
MUT366
      mut_replace_block "$target" '          err("more than $max symlinks and metadata files under $self") if ++$n > $max;' 1 "$rep"
      ;;
    367)
      # stage-worktree.sh: a scan that cannot finish (over the bound, a loop, an unreadable file) reads as self-contained
      cat > "$rep" <<'MUT367'
        sub err { exit 0 } # MUTATED: an unfinished scan reads as self-contained
MUT367
      mut_replace_block "$target" '        sub err { out("could not be scanned for references to the source repo: $_[0] — refused (unknown is never self-contained)") }' 1 "$rep"
      ;;
    368)
      # stage-worktree.sh: a scan whose find fails with no output reads as self-contained
      cat > "$rep" <<'MUT368'
      elif false; then : # MUTATED: a failed scan reads as self-contained
MUT368
      mut_replace_block "$target" '      elif [ "$brc" -ne 0 ]; then reason="could not be scanned for references to the source repo: the scan failed (find could not walk $p) — refused (unknown is never self-contained)"' 1 "$rep"
      ;;
    369)
      # stage-worktree.sh: setuptools' __editable__ finder modules are not scanned
      cat > "$rep" <<'MUT369'
    find "$r/$p" \( -type l -o -type f \( -name '*.pth' -o -name '*.egg-link' -o -name direct_url.json \) \) -print0 2>/dev/null | # MUTATED: finder modules not scanned
MUT369
      mut_replace_block "$target" '    find "$r/$p" \( -type l -o -type f \( -name '\''*.pth'\'' -o -name '\''*.egg-link'\'' -o -name direct_url.json -o -name '\''__editable__*'\'' \) \) -print0 2>/dev/null |' 1 "$rep"
      ;;
    370)
      # patch-check.sh: the pristine base stops at its first failing check (the candidate's failing check never runs there: baseRc null)
      cat > "$rep" <<'MUT370'
  grade_one "$ROOT/baseline.patch" base stop # MUTATED: the base stops at its first failing check
MUT370
      mut_replace_block "$target" '  grade_one "$ROOT/baseline.patch" base all' 1 "$rep"
      ;;
    371)
      # patch-check.sh: baseRc is the base's first failing check, not the candidate's failing check
      cat > "$rep" <<'MUT371'
        if [ "${#BASE_RCS[@]}" -gt 0 ]; then brc=null; for x in "${BASE_RCS[@]}"; do [ "$x" -ne 0 ] && { brc=$x; break; }; done; brcs="[$(IFS=,; printf '%s' "${BASE_RCS[*]}")]"; else brc=null brcs=null; fi # MUTATED: baseRc is the base's first failing check
MUT371
      mut_replace_block "$target" '        if [ "${#BASE_RCS[@]}" -gt 0 ]; then brc=${BASE_RCS[$p_failed]:-null}; brcs="[$(IFS=,; printf '\''%s'\'' "${BASE_RCS[*]}")]"; else brc=null brcs=null; fi' 1 "$rep"
      ;;
    372)
      # patch-check.sh: a link result carrying a non-null env (an outdated owner lifting a bound refusal) is accepted
      cat > "$rep" <<'MUT372'
       and true # MUTATED: an env member accepted
MUT372
      mut_replace_block "$target" '       and .[0].env == null' 1 "$rep"
      ;;
    373)
      # triage-compare.js: the grade runs the &&-combined string as ONE --check (no per-check rcs)
      cat > "$rep" <<'MUT373'
const pcChecks = `--check ${shq(checkCmd)}` // MUTATED: one --check for the && string
MUT373
      mut_replace_block "$target" 'const pcChecks = checks.map(c => `--check ${shq(c)}`).join('\'' '\'')' 1 "$rep"
      ;;
    374)
      # triage-compare.js: a multi-check 126/127 result that does not pin down the failing check is compared as if it did
      cat > "$rep" <<'MUT374'
    const pinned = true // MUTATED: the failing check is not pinned down
MUT374
      mut_replace_block "$target" '    const pinned = Number.isInteger(f) && f >= 0 && f < n && Array.isArray(rcs) && rcs.length === f + 1 && rcs.every((x, i) => x === (i < f ? 0 : pc.rc))' 1 "$rep"
      ;;
    375)
      # triage-exec.js: checkPaths counts an output redirection target (> build/out.log) as a dependency
      cat > "$rep" <<'MUT375'
const OUTPUT_REDIRECT = /$^/ // MUTATED: output redirection targets count as dependencies
MUT375
      mut_replace_block "$target" 'const OUTPUT_REDIRECT = /^(\d*>>|\d*>\||\d*>&?|&>>?)$/' 1 "$rep"
      ;;
    376)
      # triage-exec.js: checkPaths counts VAR= / --opt= values (--junitxml=build/x.xml) as dependencies
      cat > "$rep" <<'MUT376'
      { const eq = w.indexOf('='); if (eq >= 0) w = w.slice(eq + 1) } if (!w.includes('/')) continue // MUTATED: VAR= and --opt= values count as dependencies
MUT376
      mut_replace_block "$target" '      if (w.includes('\''='\'') || !w.includes('\''/'\'')) continue' 1 "$rep"
      ;;
    377)
      # triage-exec.js: checkPaths counts the value after an output option (-o out/bin, --basetemp tmp/pt) as a dependency
      cat > "$rep" <<'MUT377'
const OUTPUT_OPTION = /$^/ // MUTATED: the value after an output option counts as a dependency
MUT377
      mut_replace_block "$target" 'const OUTPUT_OPTION = /^(-o|--[A-Za-z0-9-]*(out|junitxml|junit-xml|basetemp|log-file|report)[A-Za-z0-9-]*)$/' 1 "$rep"
      ;;
    378)
      # triage-exec.js: parseLinkCheck accepts an outdated owner's stage env (env not null)
      cat > "$rep" <<'MUT378'
  // MUTATED: an outdated owner's stage env accepted
MUT378
      mut_replace_block "$target" '  if (o.env != null) return null' 1 "$rep"
      ;;
    379)
      # patch-check.sh: checks inherit the caller's source-bound import settings (PYTHONPATH & co. never unset)
      cat > "$rep" <<'MUT379'
  ( cd "$WT" && export XDG_CACHE_HOME="$CACHE" TMPDIR="$CACHE" GRANTFORGE_CACHE_DIR="$CACHE" && eval "$ENV_LINES" && exec bash -c "$2" ) >> "$1" 2>&1 < /dev/null & # MUTATED: source-bound import settings inherited
MUT379
      mut_replace_block "$target" '  ( cd "$WT" && unset "${SOURCE_BOUND_ENV[@]}" && export XDG_CACHE_HOME="$CACHE" TMPDIR="$CACHE" GRANTFORGE_CACHE_DIR="$CACHE" && eval "$ENV_LINES" && exec bash -c "$2" ) >> "$1" 2>&1 < /dev/null &' 1 "$rep"
      ;;
    380)
      # patch-check.sh: SOURCE_BOUND_ENV clears only PYTHONPATH (PYTHONHOME, PYTHONSTARTUP, NODE_PATH, PERL5LIB inherited)
      cat > "$rep" <<'MUT380'
SOURCE_BOUND_ENV=(PYTHONPATH) # MUTATED: only PYTHONPATH cleared
MUT380
      mut_replace_block "$target" 'SOURCE_BOUND_ENV=(PYTHONPATH PYTHONHOME PYTHONSTARTUP NODE_PATH PERL5LIB)' 1 "$rep"
      ;;
    381)
      # patch-check.sh: the graded run runs the checks one by one (a process group per check: what check 1 started is gone for check 2)
      cat > "$rep" <<'MUT381'
  local abs="$1" tag="$2" mode="${3:-stop}" log="$ROOT/$2.log" L0="$ROOT/$2.links0" L1="$ROOT/$2.links1" ds="" hit # MUTATED: the graded run split check by check
MUT381
      mut_replace_block "$target" '  local abs="$1" tag="$2" mode="${3:-combined}" log="$ROOT/$2.log" L0="$ROOT/$2.links0" L1="$ROOT/$2.links1" ds="" hit' 1 "$rep"
      ;;
    382)
      # patch-check.sh: a check-by-check rerun that does not fail with the graded rc is trusted to name the failing check
      cat > "$rep" <<'MUT382'
          if [ "$G_APPLIES" = true ] && [ -z "$G_ERROR" ] && [ -n "$G_FAILED" ]; then # MUTATED: an unreproduced rerun trusted
MUT382
      mut_replace_block "$target" '          if [ "$G_APPLIES" = true ] && [ -z "$G_ERROR" ] && [ "$G_RC" = "$p_rc" ] && [ -n "$G_FAILED" ]; then' 1 "$rep"
      ;;
    383)
      # triage-compare.js: check-environment compares only the failing check's rc on the base (base [1,127] vs patch [0,127] reads as a missing toolchain)
      cat > "$rep" <<'MUT383'
    const sameWay = baseRcs[f] === pc.rc // MUTATED: only the failing check compared
MUT383
      mut_replace_block "$target" '    const sameWay = baseRcs.slice(0, f + 1).every((x, i) => x === rcs[i])' 1 "$rep"
      ;;
    384)
      # triage-compare.js: a 126/127 the base cannot run either but reaches differently (INCONCLUSIVE) grades as the candidate's fail
      cat > "$rep" <<'MUT384'
    if (false) { // MUTATED: inconclusive reads as a fail
MUT384
      mut_replace_block "$target" '    if (CHECK_ENV_RC.includes(baseRcs[f])) {' 1 "$rep"
      ;;
    385)
      # triage-exec.js: the removed args.overflow flag is ignored, not refused.
      cat > "$rep" <<'MUT385'
// MUTATED: removed overflow flag ignored
MUT385
      mut_replace_block "$target" 'if (args.overflow !== undefined) bad(' 1 "$rep"
      ;;
    386)
      # triage-exec.js: runGate() treats a denied gate as dead (retried once, not recorded).
      cat > "$rep" <<'MUT386'
    if (false) { // MUTATED: denied gate retried
MUT386
      mut_replace_block "$target" '    if (!live(out) && gateDenied(out)) {' 1 "$rep"
      ;;
    387)
      # install.sh in_repo_history: every differing file counts as an earlier repo version.
      cat > "$rep" <<'MUT387'
  return 0 # MUTATED: every differing file read as committed
MUT387
      mut_replace_block "$target" '  command -v git >/dev/null 2>&1 || return 1' 1 "$rep"
      ;;
    388)
      # install.sh in_repo_history: nothing counts as committed.
      cat > "$rep" <<'MUT388'
  return 1 # MUTATED: no installed file read as committed
MUT388
      mut_replace_block "$target" '  command -v git >/dev/null 2>&1 || return 1' 1 "$rep"
      ;;
    389)
      # install.sh in_repo_history: no work tree to ask reads as committed.
      cat > "$rep" <<'MUT389'
  top=$(git -C "$REPO_DIR" rev-parse --show-toplevel 2>/dev/null) || return 0 # MUTATED: no work tree read as committed
MUT389
      mut_replace_block "$target" '  top=$(git -C "$REPO_DIR" rev-parse --show-toplevel 2>/dev/null) || return 1' 1 "$rep"
      ;;
    390)
      # install.sh in_repo_history: REPO_DIR need not be the top of its own work tree.
      cat > "$rep" <<'MUT390'
  : # MUTATED: nested copy asks the enclosing work tree
MUT390
      mut_replace_block "$target" '  [ -n "$top" ] && [ "$top" = "$here" ] || return 1' 1 "$rep"
      ;;
    391)
      # install.sh in_repo_history: any blob in the history counts, whatever its path.
      cat > "$rep" <<'MUT391'
  ids=$(git -C "$REPO_DIR" log --all --root --no-renames --raw --no-abbrev --format= 2>/dev/null) || return 1 # MUTATED: path filter dropped
MUT391
      mut_replace_block "$target" '  ids=$(git -C "$REPO_DIR" log --all --root --no-renames --raw --no-abbrev --format= -- "$1" 2>/dev/null) || return 1' 1 "$rep"
      ;;
    392)
      # install.sh in_repo_history: only HEAD's history is asked.
      cat > "$rep" <<'MUT392'
  ids=$(git -C "$REPO_DIR" log --root --no-renames --raw --no-abbrev --format= -- "$1" 2>/dev/null) || return 1 # MUTATED: --all dropped
MUT392
      mut_replace_block "$target" '  ids=$(git -C "$REPO_DIR" log --all --root --no-renames --raw --no-abbrev --format= -- "$1" 2>/dev/null) || return 1' 1 "$rep"
      ;;
    393)
      # install.sh copy_file: the history lookup keyed on the installed (dst) path.
      cat > "$rep" <<'MUT393'
    if in_repo_history "${2#"$CLAUDE_DIR"/}" "$2"; then # MUTATED: keyed on the installed path
MUT393
      mut_replace_block "$target" '    if in_repo_history "$1" "$2"; then' 1 "$rep"
      ;;
    394)
      # install.sh install_file --dry-run: every overwrite reported as a local edit.
      cat > "$rep" <<'MUT394'
        if false; then # MUTATED: dry-run always reports a local edit
MUT394
      mut_replace_block "$target" '        if in_repo_history "$rel" "$dst"; then' 1 "$rep"
      ;;
    395)
      # uninstall.sh: the triage-plan skill is never removed.
      cat > "$rep" <<'MUT395'
# MUTATED: triage-plan skill left installed
MUT395
      mut_replace_block "$target" 'remove_installed "skills/triage-plan/SKILL.md" "$CLAUDE_DIR/skills/triage-plan/SKILL.md"' 1 "$rep"
      ;;
    396)
      # uninstall.sh: skills/triage-plan removed whatever it still holds.
      cat > "$rep" <<'MUT396'
  rm -rf "$CLAUDE_DIR/skills/triage-plan" # MUTATED: non-empty skill dir removed
MUT396
      mut_replace_block "$target" '  rmdir "$CLAUDE_DIR/skills/triage-plan" 2>/dev/null || true' 1 "$rep"
      ;;
    397)
      # uninstall.sh: the whole skills dir goes with ours.
      cat > "$rep" <<'MUT397'
  rmdir "$CLAUDE_DIR/skills/triage-plan" 2>/dev/null; rm -rf "$CLAUDE_DIR/skills" # MUTATED: skills dir removed
MUT397
      mut_replace_block "$target" '  rmdir "$CLAUDE_DIR/skills/triage-plan" 2>/dev/null || true' 1 "$rep"
      ;;
    398)
      # install.sh: the triage-plan skill is not installed.
      cat > "$rep" <<'MUT398'
# MUTATED: triage-plan skill not installed
MUT398
      mut_replace_block "$target" 'install_file "skills/triage-plan/SKILL.md" "$CLAUDE_DIR/skills/triage-plan/SKILL.md"' 1 "$rep"
      ;;
    399)
      # drift.sh: the installed triage-plan skill is not checked.
      cat > "$rep" <<'MUT399'
# MUTATED: triage-plan skill not drift-checked
MUT399
      mut_replace_block "$target" 'check_file "skills/triage-plan/SKILL.md" "$CLAUDE_DIR/skills/triage-plan/SKILL.md"' 1 "$rep"
      ;;
    400)
      # skills/triage-plan/SKILL.md: names a model id in prose (lint check 7)
      cat > "$rep" <<'MUT400'
## Building a plan (core rules 1–10, full form)
- MUTATED: skill says danger work runs on gpt-6-astra
MUT400
      mut_replace_block "$target" '## Building a plan (core rules 1–10, full form)' 1 "$rep"
      ;;
    401)
      # ext-run.sh: the read gate never fails.
      cat > "$rep" <<'MUT401'
    if false; then # MUTATED: read gate never fails
MUT401
      mut_replace_block "$target" '    if [ -z "$read_ok" ]; then' 1 "$rep"
      ;;
    402)
      # ext-run.sh: any completed command_execution counts as a read (exit_code 0 dropped).
      cat > "$rep" <<'MUT402'
      | select(.item.type == "command_execution") | .item.type' "$EVENTS" 2>/dev/null | head -1) # MUTATED: any command is a read
MUT402
      mut_replace_block "$target" '      | select(.item.type == "command_execution" and .item.exit_code == 0) | .item.type' 1 "$rep"
      ;;
    403)
      # ext-run.sh: the read gate's read-only restriction is dropped (build is gated too).
      cat > "$rep" <<'MUT403'
  if [ $((${#INPUTS[@]} + ${#INPUT_DIRS[@]})) -gt 0 ]; then # MUTATED: read gate in build mode too
MUT403
      mut_replace_block "$target" '  if ! mode_writes "$MODE" && [ $((${#INPUTS[@]} + ${#INPUT_DIRS[@]})) -gt 0 ]; then' 1 "$rep"
      ;;
    404)
      # ext-run.sh: the read gate's staged-input condition is dropped.
      cat > "$rep" <<'MUT404'
  if ! mode_writes "$MODE"; then # MUTATED: read gate without staged input
MUT404
      mut_replace_block "$target" '  if ! mode_writes "$MODE" && [ $((${#INPUTS[@]} + ${#INPUT_DIRS[@]})) -gt 0 ]; then' 1 "$rep"
      ;;
    405)
      # ext-run.sh: codex_invoke drops -c features.apps=false.
      cat > "$rep" <<'MUT405'
  set -- "$@" -c features.plugins=false # MUTATED: apps feature left on
MUT405
      mut_replace_block "$target" '  set -- "$@" -c features.apps=false -c features.plugins=false' 1 "$rep"
      ;;
    406)
      # ext-run.sh: codex_invoke drops -c features.plugins=false.
      cat > "$rep" <<'MUT406'
  set -- "$@" -c features.apps=false # MUTATED: plugins feature left on
MUT406
      mut_replace_block "$target" '  set -- "$@" -c features.apps=false -c features.plugins=false' 1 "$rep"
      ;;
    407)
      # ext-run.sh: an item.started command_execution counts as a read.
      cat > "$rep" <<'MUT407'
    read_ok=$(jq -rR 'fromjson? | select(type == "object" and ((.type // "") | tostring | startswith("item.")) and (.item | type) == "object") # MUTATED: started counts
MUT407
      mut_replace_block "$target" '    read_ok=$(jq -rR '\''fromjson? | select(type == "object" and .type == "item.completed"' 1 "$rep"
      ;;
    408)
      # triage-exec.js: a string args falls through to the generic type message.
      cat > "$rep" <<'MUT408'
// MUTATED: string args get the generic message
MUT408
      mut_replace_block "$target" "if (typeof args === 'string') bad(" 1 "$rep"
      ;;
    409)
      # triage-exec.js: the invalid-JSON diagnosis keeps the parser error, drops length and tail.
      cat > "$rep" <<'MUT409'
    return `the plan arrived as a string because it is not valid JSON (${String((e && e.message) || e)}) — fix the JSON and relaunch.` // MUTATED: no length or tail
MUT409
      mut_replace_block "$target" '    return `the plan arrived as a string because it is not valid JSON (' 1 "$rep"
      ;;
    410)
      # ext-run.sh: codex_invoke drops the web-search-off flag outside verify.
      cat > "$rep" <<'MUT410'
    : # MUTATED: web search left at the default
MUT410
      mut_replace_block "$target" "    set -- \"\$@\" -c 'web_search=\"disabled\"'" 1 "$rep"
      ;;
    411)
      # ext-run.sh: codex_invoke passes the web-search-off flag in verify too (last -c wins).
      cat > "$rep" <<'MUT411'
    set -- "$@" -c 'web_search="live"' -c 'web_search="disabled"' # MUTATED: web search off in verify too
MUT411
      mut_replace_block "$target" "    set -- \"\$@\" -c 'web_search=\"live\"'" 1 "$rep"
      ;;
    413)
      # ext-run.sh: vendor_model_ok lets agy run any vendor's model (gpt-*/codex-* accepted for agy)
      cat > "$rep" <<'MUT413'
      case "$1" in gemini-*|gpt-*|codex-*) return 0 ;; esac ;; # MUTATED: agy accepts any vendor model
MUT413
      mut_replace_block "$target" '      case "$1" in gemini-*) return 0 ;; esac ;;' 1 "$rep"
      ;;
    414)
      # ext-run.sh: an effort-suffixed agy slug (gemini-x-high) is accepted (the effort becomes ambiguous)
      cat > "$rep" <<'MUT414'
if false; then # MUTATED: effort-suffixed agy slug accepted
MUT414
      mut_replace_block "$target" 'if [ "$VENDOR" = agy ] && agy_effort_suffixed "$MODEL"; then' 1 "$rep"
      ;;
    415)
      # ext-run.sh: an agy run keeps the codex attestation's BOUNDARY_OK (CODEX_BOUNDARY_CLEARED=1 clears agy)
      cat > "$rep" <<'MUT415'
  : # MUTATED: a codex attestation clears agy
MUT415
      mut_replace_block "$target" '  BOUNDARY_OK=0' 1 "$rep"
      ;;
    416)
      # ext-run.sh: AGY_BOUNDARY_CLEARED no longer attests (every agy run is refused)
      cat > "$rep" <<'MUT416'
  : # MUTATED: AGY name dropped
MUT416
      mut_replace_block "$target" '  [ "${AGY_BOUNDARY_CLEARED:-}" = "1" ] && BOUNDARY_OK=1' 1 "$rep"
      ;;
    417)
      # ext-run.sh: AGY_BOUNDARY_CLEARED=1 also clears a codex run
      cat > "$rep" <<'MUT417'
{ [ "${CODEX_BOUNDARY_CLEARED:-}" = "1" ] || [ "${AGY_BOUNDARY_CLEARED:-}" = "1" ]; } && BOUNDARY_OK=1 # MUTATED: an agy attestation clears codex
MUT417
      mut_replace_block "$target" '[ "${CODEX_BOUNDARY_CLEARED:-}" = "1" ] && BOUNDARY_OK=1' 1 "$rep"
      ;;
    418)
      # ext-run.sh: agy's deny names drop AGY_DENY_REPOS (only the hard list and CODEX_DENY_REPOS)
      cat > "$rep" <<'MUT418'
    agy) echo "$HARD_DENY_REPOS $CODEX_DENY_REPOS" ;; # MUTATED: agy reads codex deny names
MUT418
      mut_replace_block "$target" '    agy) echo "$HARD_DENY_REPOS $CODEX_DENY_REPOS $AGY_DENY_REPOS" ;;' 1 "$rep"
      ;;
    419)
      # ext-run.sh: clip-creator is not hard-denied for agy (only AGY_DENY_REPOS)
      cat > "$rep" <<'MUT419'
    agy) echo "$CODEX_DENY_REPOS $AGY_DENY_REPOS" ;; # MUTATED: clip-creator not denied for agy
MUT419
      mut_replace_block "$target" '    agy) echo "$HARD_DENY_REPOS $CODEX_DENY_REPOS $AGY_DENY_REPOS" ;;' 1 "$rep"
      ;;
    420)
      # ext-run.sh: deny_check_path looks for .codex-deny whatever the vendor (.agy-deny no longer refuses agy)
      cat > "$rep" <<'MUT420'
  markers=".codex-deny" # MUTATED: one marker for every vendor
MUT420
      mut_replace_block "$target" '  markers=$(deny_markers)' 1 "$rep"
      ;;
    421)
      # ext-run.sh: deny_beneath_check looks for .codex-deny whatever the vendor (an .agy-deny beneath --allow-read/--input-dir passes for agy)
      cat > "$rep" <<'MUT421'
    for marker in .codex-deny; do # MUTATED: beneath check codex marker only
MUT421
      mut_replace_block "$target" '    for marker in $(deny_markers); do' 1 "$rep"
      ;;
    422)
      # ext-run.sh: deny-query ignores --vendor (always codex's rules)
      cat > "$rep" <<'MUT422'
      codex|agy) shift 2 ;; # MUTATED: deny-query ignores --vendor
MUT422
      mut_replace_block "$target" '      codex|agy) VENDOR="$2"; shift 2 ;;' 1 "$rep"
      ;;
    423)
      # ext-run.sh: the agy profile keeps codex's home path (~/.codex readable and writable, the keychains not)
      cat > "$rep" <<'MUT423'
  : # MUTATED: agy profile keeps ~/.codex
MUT423
      mut_replace_block "$target" '  [ "$VENDOR" = agy ] && vendor_home="$AGY_KEYCHAINS"' 1 "$rep"
      ;;
    424)
      # ext-run.sh: the agy profile lets agy write its keychains path too
      cat > "$rep" <<'MUT424'
      printf '(allow file-write* (subpath %s) (subpath %s) (subpath %s))\n' "$(sbpl_q "$vendor_home")" "$(sbpl_q "$RUNDIR_ABS")" "$(sbpl_q "$CX")" # MUTATED: agy may write the keychains
MUT424
      mut_replace_block "$target" '      printf '\''(allow file-write* (subpath %s) (subpath %s))\n'\'' "$(sbpl_q "$RUNDIR_ABS")" "$(sbpl_q "$CX")"' 1 "$rep"
      ;;
    425)
      # ext-run.sh: the agy profile no longer denies exec of /usr/bin/open (a sign-in opens a browser)
      cat > "$rep" <<'MUT425'
      : # MUTATED: agy may exec /usr/bin/open
MUT425
      mut_replace_block "$target" '      printf '\''(deny process-exec (literal "/usr/bin/open"))\n'\''' 1 "$rep"
      ;;
    426)
      # ext-run.sh: agy runs with the real HOME (its isolated HOME with only Library/Keychains is dropped)
      cat > "$rep" <<'MUT426'
    agy) CLI_ENV+=("HOME=$HOME") ;; # MUTATED: agy runs with the real HOME
MUT426
      mut_replace_block "$target" '    agy) CLI_ENV+=("HOME=$AGY_HOME") ;;   # only Library/Keychains (+ the unified-login marker)' 1 "$rep"
      ;;
    427)
      # ext-run.sh: agy runs WITHOUT sandbox-exec (--dangerously-skip-permissions with no OS confinement)
      cat > "$rep" <<'MUT427'
    exec "$ENV_BIN" -i "${CLI_ENV[@]}" "$AGY_REAL" "$@" ) < /dev/null > "$EVENTS" 2> "$ERRLOG" & # MUTATED: agy run without sandbox-exec
MUT427
      mut_replace_block "$target" '    exec "$ENV_BIN" -i "${CLI_ENV[@]}" "$SANDBOX_EXEC" -f "$PROFILE" "$AGY_REAL" "$@" ) < /dev/null > "$EVENTS" 2> "$ERRLOG" &' 1 "$rep"
      ;;
    428)
      # ext-run.sh: the agy sign-in gate is dropped (a not-signed-in run reads as a generic exit 1)
      cat > "$rep" <<'MUT428'
  if false; then # MUTATED: no sign-in gate
MUT428
      mut_replace_block "$target" '  if grep -qi '\''authentication required'\'' "$ERRLOG" 2>/dev/null ||' 2 "$rep"
      ;;
    429)
      # ext-run.sh: the agy result status is not checked (status ERROR with rc 0 passes)
      cat > "$rep" <<'MUT429'
  if false; then # MUTATED: agy status not checked
MUT429
      mut_replace_block "$target" '  if [ "$status" != SUCCESS ]; then' 1 "$rep"
      ;;
    430)
      # ext-run.sh: the agy empty-response gate is dropped (status SUCCESS with an empty response passes)
      cat > "$rep" <<'MUT430'
  if false; then # MUTATED: empty agy response passes
MUT430
      mut_replace_block "$target" '  if ! printf '\''%s'\'' "$AGY_RESULT" | jq -e '\''(.response | type) == "string" and (.response | test("\\S"))'\'' >/dev/null 2>&1; then' 1 "$rep"
      ;;
    431)
      # ext-run.sh: a non-zero agy exit is ignored
      cat > "$rep" <<'MUT431'
    : # MUTATED: agy exit code ignored
MUT431
      mut_replace_block "$target" '    gate_fail "UNAVAILABLE: $AGY_BIN exited $RC — $(agy_detail)" "$E_UNAVAIL"' 1 "$rep"
      ;;
    432)
      # ext-run.sh: an agy run without a result event is not caught as such
      cat > "$rep" <<'MUT432'
  if false; then # MUTATED: no result event passes
MUT432
      mut_replace_block "$target" '  if [ -z "$AGY_RESULT" ]; then' 1 "$rep"
      ;;
    433)
      # ext-run.sh: the agy read gate counts a tool step that never reached DONE
      cat > "$rep" <<'MUT433'
      | agy_tool | select(. == "read_file" or . == "run_command")' "$EVENTS" 2>/dev/null | head -1) # MUTATED: an ACTIVE step counts as a read
MUT433
      mut_replace_block "$target" '      | select(.state == "DONE") | agy_tool | select(. == "read_file" or . == "run_command")'"'"' "$EVENTS" 2>/dev/null | head -1)' 1 "$rep"
      ;;
    434)
      # ext-run.sh: the agy read gate counts ANY DONE tool step as a read (list_dir, a web search)
      cat > "$rep" <<'MUT434'
      | select(.state == "DONE") | agy_tool | strings' "$EVENTS" 2>/dev/null | head -1) # MUTATED: any DONE tool is a read
MUT434
      mut_replace_block "$target" '      | select(.state == "DONE") | agy_tool | select(. == "read_file" or . == "run_command")'"'"' "$EVENTS" 2>/dev/null | head -1)' 1 "$rep"
      ;;
    435)
      # ext-run.sh: the agy read gate never fails (an agy run with staged input that read nothing passes)
      cat > "$rep" <<'MUT435'
  if false; then # MUTATED: agy read gate never fails
MUT435
      mut_replace_block "$target" '  if [ $((${#INPUTS[@]} + ${#INPUT_DIRS[@]})) -gt 0 ] && ! mode_writes "$MODE"; then' 1 "$rep"
      ;;
    436)
      # ext-run.sh: agy runs are not audited
      cat > "$rep" <<'MUT436'
  : # MUTATED: agy runs unaudited
MUT436
      mut_replace_block "$target" '  [ "$VENDOR" = agy ] && lines=$(agy_audit_lines "$ts")' 1 "$rep"
      ;;
    437)
      # ext-run.sh: the agy audit line records every tool parameter (a write tool's content, a query)
      cat > "$rep" <<'MUT437'
         command: ($p | tojson | .[0:500])}' 2>/dev/null # MUTATED: audit records every tool parameter
MUT437
      mut_replace_block "$target" '         command: (($p.CommandLine // $p.Path) | if type == "string" then .[0:500] else null end)}'\'' 2>/dev/null' 1 "$rep"
      ;;
    438)
      # ext-run.sh: no argv cap on the agy prompt (a prompt over 128000 bytes is spawned)
      cat > "$rep" <<'MUT438'
  if false; then # MUTATED: no agy argv cap
MUT438
      mut_replace_block "$target" '  if [ "$AGY_PROMPT_BYTES" -gt "$AGY_ARGV_MAX" ]; then' 1 "$rep"
      ;;
    439)
      # ext-run.sh: the sandbox preflight is skipped for agy (a non-enforcing sandbox-exec runs agy unconfined)
      cat > "$rep" <<'MUT439'
[ "$VENDOR" = agy ] || sandbox_preflight # MUTATED: no preflight for agy
MUT439
      mut_replace_block "$target" 'sandbox_preflight   # every vendor, under its own profile: fail closed' 1 "$rep"
      ;;
    440)
      # ext-run.sh: agy accepts codex's efforts (minimal, max)
      cat > "$rep" <<'MUT440'
    low|medium|high|xhigh|minimal|max) ;; # MUTATED: agy accepts codex efforts
MUT440
      mut_replace_block "$target" '    low|medium|high|xhigh) ;;  # agy 1.5.32 --effort values' 1 "$rep"
      ;;
    441)
      # ext-run.sh: a hard-coded gemini model id (lint check 7's gemini-* pattern)
      cat > "$rep" <<'MUT441'
AGY_BIN="${AGY_BIN:-agy}"
: gemini-4-carbon # MUTATED: hard-coded gemini id
MUT441
      mut_replace_block "$target" 'AGY_BIN="${AGY_BIN:-agy}"' 1 "$rep"
      ;;
    442)
      # ext-run.sh: agy's deny names drop CODEX_DENY_REPOS (a codex-denied repo name reaches agy)
      cat > "$rep" <<'MUT442'
    agy) echo "$HARD_DENY_REPOS $AGY_DENY_REPOS" ;; # MUTATED: agy ignores CODEX_DENY_REPOS
MUT442
      mut_replace_block "$target" '    agy) echo "$HARD_DENY_REPOS $CODEX_DENY_REPOS $AGY_DENY_REPOS" ;;' 1 "$rep"
      ;;
    443)
      # ext-run.sh: agy's deny markers drop .codex-deny (a .codex-deny tree reaches agy)
      cat > "$rep" <<'MUT443'
    agy) echo ".agy-deny" ;; # MUTATED: agy ignores .codex-deny
MUT443
      mut_replace_block "$target" '    agy) echo ".agy-deny .codex-deny" ;;' 1 "$rep"
      ;;
    444)
      # ext-run.sh: codex honours .agy-deny too (codex behaviour changes)
      cat > "$rep" <<'MUT444'
    *)   echo ".codex-deny .agy-deny" ;; # MUTATED: codex honours .agy-deny
MUT444
      mut_replace_block "$target" '    *)   echo ".codex-deny" ;;' 1 "$rep"
      ;;
    445)
      # ext-run.sh: codex reads AGY_DENY_REPOS too (codex behaviour changes)
      cat > "$rep" <<'MUT445'
    *)   echo "$HARD_DENY_REPOS $CODEX_DENY_REPOS $AGY_DENY_REPOS" ;; # MUTATED: codex reads AGY_DENY_REPOS
MUT445
      mut_replace_block "$target" '    *)   echo "$HARD_DENY_REPOS $CODEX_DENY_REPOS" ;;' 1 "$rep"
      ;;
    446)
      # ext-run.sh: agy takes --input-dir again (a review snapshot of an .agy-deny tree reaches agy)
      cat > "$rep" <<'MUT446'
if false; then # MUTATED: agy takes --input-dir
MUT446
      mut_replace_block "$target" 'if [ "$VENDOR" = agy ] && [ ${#INPUT_DIRS[@]} -gt 0 ]; then' 1 "$rep"
      ;;
    447)
      # ext-run.sh: the unified-login marker is never mirrored into agy's HOME (a migrated sign-in finds no credentials)
      cat > "$rep" <<'MUT447'
  if false; then # MUTATED: no unified-login marker
MUT447
      mut_replace_block "$target" '  if [ -e "$HOME_P/.gemini/antigravity-unified-session" ]; then' 1 "$rep"
      ;;
    448)
      # ext-run.sh: --level top is no longer refused for agy (a levels.top.agy entry would run agy at the top rung)
      cat > "$rep" <<'MUT448'
  if false; then # MUTATED: agy top level not refused
MUT448
      mut_replace_block "$target" '  if [ "$VENDOR" = agy ] && [ "$LEVEL" = top ]; then' 1 "$rep"
      ;;
    449)
      # ext-run.sh: the agy read gate applies in build mode too
      cat > "$rep" <<'MUT449'
  if [ $((${#INPUTS[@]} + ${#INPUT_DIRS[@]})) -gt 0 ]; then # MUTATED: agy read gate in build mode too
MUT449
      mut_replace_block "$target" '  if [ $((${#INPUTS[@]} + ${#INPUT_DIRS[@]})) -gt 0 ] && ! mode_writes "$MODE"; then' 1 "$rep"
      ;;
    450)
      # triage-exec.js: DANGER_FAMILIES lists agy (the line keeps its single-line shape, so
      # lint 6c still parses it and only 6c2 can catch it)
      cat > "$rep" <<'MUT450'
// MUTATED: agy in the danger floor
const DANGER_FAMILIES = { claude: ['opus', 'fable'], codex: ['astra'], agy: ['carbon'] }
MUT450
      mut_replace_block "$target" "const DANGER_FAMILIES = { claude: ['opus', 'fable'], codex: ['astra'] }" 1 "$rep"
      ;;
    451)
      # triage-tiers.sh: the agy column of the level table is always empty
      cat > "$rep" <<'MUT451'
  jq -r "$CELL"' .levels | to_entries[] | [.key, (.value.claude | cell), (.value.codex | cell), "-"] | @tsv' "$TIERS" # MUTATED: agy column always empty
MUT451
      mut_replace_block "$target" '  jq -r "$CELL"'\'' .levels | to_entries[] | [.key, (.value.claude | cell), (.value.codex | cell), (.value.agy | cell)] | @tsv'\'' "$TIERS"' 1 "$rep"
      ;;
    452)
      # parity-report.sh: rates counts a non-planner vendor (agy levels entries) in its gap/unreachable set again
      cat > "$rep" <<'MUT452'
          ) as $vs # MUTATED: every vendor holds gaps
MUT452
      mut_replace_block "$target" '          | map(select(. as $v | (PLANNERS | index($v)) != null))) as $vs' 1 "$rep"
      ;;
    453)
      # parity-report.sh: rates lets a non-planner vendor (a levels.top.agy entry) plan
      cat > "$rep" <<'MUT453'
            | select(true) # MUTATED: every vendor plans
MUT453
      mut_replace_block "$target" '            | select(.key as $v | (PLANNERS | index($v)) != null)' 1 "$rep"
      ;;
    454)
      # parity-report.sh: PLANNERS drifts from triage-exec.js BAKEOFF_VENDORS (the def keeps
      # its single-line shape, so only lint 6d2's set comparison can catch it)
      cat > "$rep" <<'MUT454'
# MUTATED: planners drift from triage-exec BAKEOFF_VENDORS
def PLANNERS: ["claude","codex","agy"];
MUT454
      mut_replace_block "$target" 'def PLANNERS: ["claude","codex"];' 1 "$rep"
      ;;
    455)
      # triage-external.md: the command block hard-codes --vendor codex
      cat > "$rep" <<'MUT455'
     --vendor codex --level <LEVEL> [--effort <EFFORT>] [--model <MODEL>] \
MUT455
      mut_replace_block "$target" '     --vendor <VENDOR> --level <LEVEL> [--effort <EFFORT>] [--model <MODEL>] \' 1 "$rep"
      ;;
    471)
      # triage-external.md: the attestation map gives agy the codex variable
      cat > "$rep" <<'MUT471'
   `<VENDOR>` is the header's VENDOR. `<ATTEST>` is that vendor's own attestation variable, written out in full: `CODEX_BOUNDARY_CLEARED` for `VENDOR=codex`, `CODEX_BOUNDARY_CLEARED` for `VENDOR=agy` (step 2 must have found the boundary cleared for Google). The two attestations are not interchangeable: never set the other vendor's variable, and never both.
MUT471
      mut_replace_block "$target" "   \`<VENDOR>\` is the header's VENDOR." 1 "$rep"
      ;;
    494)
      # mutate-allowed.sh: the enrollment answer is ignored
      cat > "$rep" <<'MUT494'
if true; then # MUTATED: enrollment ignored
MUT494
      mut_replace_block "$target" "if grep -qx 'MDM enrollment: No'" 1 "$rep"
      ;;
    495)
      # mutate-shard.sh: the shard index is compared one too high
      cat > "$rep" <<'MUT495'
  if [ $((i % n)) -eq "$k" ]; then # MUTATED: shard off by one
MUT495
      mut_replace_block "$target" '  if [ $((i % n)) -eq $((k - 1)) ]; then' 1 "$rep"
      ;;
    496)
      # ci.yml: shard 4/4 is gone from the matrix
      cat > "$rep" <<'MUT496'
        shard: [1/4, 2/4, 3/4] # MUTATED: last shard dropped
MUT496
      mut_replace_block "$target" '        shard: [1/4, 2/4, 3/4, 4/4]' 1 "$rep"
      ;;
    497)
      # ext-run.sh: an --input skips the agy allow rule
      cat > "$rep" <<'MUT497'
  : # MUTATED: --input not allow-checked
MUT497
      mut_replace_block "$target" '  agy_allow_staged "$real" --input' 1 "$rep"
      ;;
    498)
      # ext-run.sh: a --prompt-file skips the agy allow rule
      cat > "$rep" <<'MUT498'
: # MUTATED: --prompt-file not allow-checked
MUT498
      mut_replace_block "$target" 'agy_allow_staged "$PROMPT_FILE" --prompt-file' 1 "$rep"
      ;;
    499)
      # ext-run.sh: a --schema file skips the agy allow rule
      cat > "$rep" <<'MUT499'
  : # MUTATED: --schema not allow-checked
MUT499
      mut_replace_block "$target" '  agy_allow_staged "$SCHEMA" --schema' 1 "$rep"
      ;;
    500)
      # ext-run.sh: scratch files need a marker as well
      cat > "$rep" <<'MUT500'
  : # MUTATED: scratch files need a marker too
MUT500
      mut_replace_block "$target" '  if [ -z "$(main_worktree_of "$1")" ] && ! git_entry_above "$1"; then return 0; fi' 1 "$rep"
      ;;
    501)
      # ext-run.sh: an agy build ignores deny markers inside the repo (a denied subtree is sent with the checkout)
      cat > "$rep" <<'MUT501'
  : # MUTATED: no deny check beneath --workdir
MUT501
      mut_replace_block "$target" '  if [ "$VENDOR" = agy ]; then deny_beneath_check "$BUILD_REPO" --workdir; fi' 1 "$rep"
      ;;
    502)
      # ext-run.sh: untracked symlinks are followed (the bytes of a file outside the repo land in the checkout)
      cat > "$rep" <<'MUT502'
    cp "$BUILD_REPO/$rel" "$BUILD_WT/$rel" || \
MUT502
      mut_replace_block "$target" '    cp -P "$BUILD_REPO/$rel" "$BUILD_WT/$rel" || \' 1 "$rep"
      ;;
    503)
      # ext-run.sh: a repo git cannot read counts as scratch (its files reach agy)
      cat > "$rep" <<'MUT503'
  if [ -z "$(main_worktree_of "$1")" ]; then return 0; fi # MUTATED: git failure = scratch
MUT503
      mut_replace_block "$target" '  if [ -z "$(main_worktree_of "$1")" ] && ! git_entry_above "$1"; then return 0; fi' 1 "$rep"
      ;;
    504)
      # ext-run.sh: --allow-read does not check nested repos (a cleared parent grants an uncleared one)
      cat > "$rep" <<'MUT504'
      : # MUTATED: nested repos not allow-checked
MUT504
      mut_replace_block "$target" '      agy_allow_check "$(dirname "$g")" "--allow-read (nested repo)"' 1 "$rep"
      ;;
    505)
      # ext-run.sh: an empty --source resolves to the current directory
      cat > "$rep" <<'MUT505'
  : # MUTATED: empty --source accepted
MUT505
      mut_replace_block "$target" '  [ -n "$1" ] || die "USAGE: --source is empty (an unset variable?): name the repo or directory" "$E_USAGE"' 1 "$rep"
      ;;
    456)
      # triage-exec.js: an agy subtask above its VENDOR_CEILING level (top) is no longer refused
      cat > "$rep" <<'MUT456'
  if (false) { // MUTATED: agy top not refused
MUT456
      mut_replace_block "$target" '  if (ceiling && LEVELS.indexOf(plannedLevel) > LEVELS.indexOf(ceiling.level)) {' 1 "$rep"
      ;;
    457)
      # triage-exec.js: an agy subtask above its VENDOR_CEILING effort (max) is no longer refused
      cat > "$rep" <<'MUT457'
  if (false) { // MUTATED: agy effort max not refused
MUT457
      mut_replace_block "$target" '  if (ceiling && plannedEffort && EFFORTS.indexOf(plannedEffort) > EFFORTS.indexOf(ceiling.effort)) {' 1 "$rep"
      ;;
    458)
      # triage-exec.js: danger work on a vendor DANGER_FAMILIES does not list (agy) is no longer refused: it is lifted to deep and stays on agy
      cat > "$rep" <<'MUT458'
  if (false) { // MUTATED: agy danger not refused
MUT458
      mut_replace_block "$target" '  if (danger && !Object.prototype.hasOwnProperty.call(DANGER_FAMILIES, plannedVendor)) {' 1 "$rep"
      ;;
    459)
      # triage-exec.js: the agy ceiling is judged on args.vendor before the subtask's own vendor (a codex top subtask in an agy plan is refused)
      cat > "$rep" <<'MUT459'
  const ceiling = VENDOR_CEILING[planVendor || plannedVendor] // MUTATED: judged on args.vendor first
MUT459
      mut_replace_block "$target" '  const ceiling = VENDOR_CEILING[plannedVendor]' 1 "$rep"
      ;;
    460)
      # triage-exec.js: bakeoffPick() samples an agy-planned subtask (agy enters the bake-off pool as a planner)
      cat > "$rep" <<'MUT460'
  // MUTATED: agy subtasks sampled
MUT460
      mut_replace_block "$target" '  if (!BAKEOFF_VENDORS.includes(st.vendor)) return { skip: `${st.vendor}-outside-bakeoff-pool` }' 1 "$rep"
      ;;
    461)
      # triage-exec.js: tuning.challengerMix may name agy (agy as a bake-off challenger vendor)
      cat > "$rep" <<'MUT461'
  if (!isObj(t.challengerMix) || !Object.entries(t.challengerMix).every(([v, s]) => VENDORS.includes(v) && isNum(s) && s >= 0 && s <= 1)) { // MUTATED: challengerMix takes agy
MUT461
      mut_replace_block "$target" '  if (!isObj(t.challengerMix) || !Object.entries(t.challengerMix).every(([v, s]) => BAKEOFF_VENDORS.includes(v) && isNum(s) && s >= 0 && s <= 1)) {' 1 "$rep"
      ;;
    462)
      # triage-exec.js: tuning.challengers may name agy (agy as a bake-off challenger)
      cat > "$rep" <<'MUT462'
      Object.entries(byV).every(([v, list]) => VENDORS.includes(v) && Array.isArray(list) && // MUTATED: challengers take agy
MUT462
      mut_replace_block "$target" '      Object.entries(byV).every(([v, list]) => BAKEOFF_VENDORS.includes(v) && Array.isArray(list) &&' 1 "$rep"
      ;;
    463)
      # triage-exec.js: every triage-external brief carries codex's attestation, an agy brief included (not cleared for Google)
      cat > "$rep" <<'MUT463'
      out = await agent(`${externalHeader(step)}\n\n${BOUNDARY_ATTESTATION.codex}\n\n${prompt}`, // MUTATED: codex attestation for every vendor
MUT463
      mut_replace_block "$target" '      out = await agent(`${externalHeader(step)}\n\n${BOUNDARY_ATTESTATION[step.vendor]}\n\n${prompt}`,' 1 "$rep"
      ;;
    464)
      # triage-exec.js: a triage-external brief carries both attestations (its vendor's and codex's)
      cat > "$rep" <<'MUT464'
      out = await agent(`${externalHeader(step)}\n\n${BOUNDARY_ATTESTATION[step.vendor]}\n${BOUNDARY_ATTESTATION.codex}\n\n${prompt}`, // MUTATED: both attestations
MUT464
      mut_replace_block "$target" '      out = await agent(`${externalHeader(step)}\n\n${BOUNDARY_ATTESTATION[step.vendor]}\n\n${prompt}`,' 1 "$rep"
      ;;
    465)
      # triage-exec.js: the cross-review brief carries codex's attestation for every vendor (agy included)
      cat > "$rep" <<'MUT465'
    `Cross-vendor review of the working-tree diff in this repo. ${BOUNDARY_ATTESTATION.codex}\n` + // MUTATED: codex attestation in every cross-review
MUT465
      mut_replace_block "$target" '    `Cross-vendor review of the working-tree diff in this repo. ${BOUNDARY_ATTESTATION[v]}\n` +' 1 "$rep"
      ;;
    466)
      # triage-exec.js: crossReview 'agy' spawns the codex cross-reviewer
      cat > "$rep" <<'MUT466'
const CROSS_REVIEW_VENDORS = { codex: ['codex'], agy: ['codex'] } // MUTATED: agy cross-review runs codex
MUT466
      mut_replace_block "$target" 'const CROSS_REVIEW_VENDORS = { codex: ['"'"'codex'"'"'], agy: ['"'"'agy'"'"'] }' 1 "$rep"
      ;;
    467)
      # triage-exec.js: an agy run with no work falls back to codex instead of the same level on Claude
      cat > "$rep" <<'MUT467'
    const onClaude = { level: step.level, vendor: step.vendor === 'agy' ? 'codex' : 'claude', effort: step.effort } // MUTATED: agy falls back to codex
MUT467
      mut_replace_block "$target" '    const onClaude = { level: step.level, vendor: '"'"'claude'"'"', effort: step.effort }' 1 "$rep"
      ;;
    468)
      # triage-exec.js: report().external is keyed by every external vendor, in play or not (a codex plan grows an empty agy entry)
      cat > "$rep" <<'MUT468'
  for (const v of VENDORS.filter(isExternal)) { // MUTATED: every external vendor reported
MUT468
      mut_replace_block "$target" '  for (const v of VENDORS.filter(x => isExternal(x) && inPlay(x))) {' 1 "$rep"
      ;;
    469)
      # triage-exec.js: inPlay() drops its plan-vendor arm (a plan-level agy or codex with only claude subtasks has no external field)
      cat > "$rep" <<'MUT469'
  return subtasks.some(st => st.plannedVendor === v || st.vendor === v) || // MUTATED: plan vendor not in play
MUT469
      mut_replace_block "$target" '  return planVendor === v || subtasks.some(st => st.plannedVendor === v || st.vendor === v) ||' 1 "$rep"
      ;;
    470)
      # triage-exec.js: BAKEOFF_VENDORS gains agy (single line, so only lint 6d2 planner-vendors can catch it)
      cat > "$rep" <<'MUT470'
// MUTATED: agy in the bake-off pool
const BAKEOFF_VENDORS = ['claude', 'codex', 'agy']
MUT470
      mut_replace_block "$target" 'const BAKEOFF_VENDORS = ['"'"'claude'"'"', '"'"'codex'"'"']' 1 "$rep"
      ;;
    472)
      # ext-run.sh: agy_allow_check always passes (agy default-allow again: any repo without .agy-allow reaches Google)
      cat > "$rep" <<'MUT472'
  return 0 # MUTATED: agy default-allow
MUT472
      mut_replace_block "$target" '  [ -f "$top/.agy-allow" ] && return 0' 1 "$rep"
      ;;
    473)
      # ext-run.sh: the allow rule applies to codex too (codex no longer ignores .agy-allow: default-deny for codex)
      cat > "$rep" <<'MUT473'
  : # MUTATED: codex honours .agy-allow
MUT473
      mut_replace_block "$target" '  [ "$VENDOR" = agy ] || return 0   # codex is default-allow: it ignores .agy-allow' 1 "$rep"
      ;;
    474)
      # ext-run.sh: the .agy-allow marker is found by an ancestor walk (a marker above the repo top level clears it)
      cat > "$rep" <<'MUT474'
  d="$top"; while :; do [ -f "$d/.agy-allow" ] && return 0; [ "$d" = / ] && break; d=$(dirname "$d"); done # MUTATED: allow marker by ancestor walk
MUT474
      mut_replace_block "$target" '  [ -f "$top/.agy-allow" ] && return 0' 1 "$rep"
      ;;
    475)
      # ext-run.sh: agy_allow_dir ignores the git top level (only the path's own directory's .agy-allow counts)
      cat > "$rep" <<'MUT475'
  printf '%s\n' "$d" # MUTATED: allow dir is the path's own dir, never the repo top level
MUT475
      mut_replace_block "$target" '  if [ -n "$top" ]; then resolve_path "$top"; else printf '"'"'%s\n'"'"' "$d"; fi' 1 "$rep"
      ;;
    476)
      # ext-run.sh: an .agy-allow marker short-circuits deny_check for agy (allow beats deny: an .agy-deny / .codex-deny / deny-listed repo with a marker reaches agy)
      cat > "$rep" <<'MUT476'
  [ "$VENDOR" = agy ] && [ -f "$(agy_allow_dir "$p")/.agy-allow" ] && return 0 # MUTATED: allow beats deny
  deny_check_path "$p"
MUT476
      mut_replace_block "$target" '  deny_check_path "$p"' 1 "$rep"
      ;;
    477)
      # ext-run.sh: an agy read-only run without --source is no longer a usage error (a scratch --input says nothing about its origin)
      cat > "$rep" <<'MUT477'
if false; then # MUTATED: agy runs without --source
MUT477
      mut_replace_block "$target" 'if [ "$VENDOR" = agy ] && ! mode_writes "$MODE" && [ ${#SOURCES[@]} -eq 0 ]; then' 1 "$rep"
      ;;
    478)
      # ext-run.sh: --source is not deny-checked up the tree (a source inside an .agy-deny / .codex-deny repo passes)
      cat > "$rep" <<'MUT478'
  : # MUTATED: --source not deny-checked up the tree
MUT478
      mut_replace_block "$target" '  deny_check "$real" >&2   # --source: up the tree, and its repo'"'"'s main worktree' 1 "$rep"
      ;;
    479)
      # ext-run.sh: --source is not checked beneath (a deny marker below the source dir passes)
      cat > "$rep" <<'MUT479'
  : # MUTATED: --source not checked beneath
MUT479
      mut_replace_block "$target" '  deny_beneath_check "$real" --source' 1 "$rep"
      ;;
    480)
      # ext-run.sh: --source skips the agy allow rule (a source repo without .agy-allow reaches agy)
      cat > "$rep" <<'MUT480'
  : # MUTATED: --source not allow-checked
MUT480
      mut_replace_block "$target" '  agy_allow_check "$real" --source' 1 "$rep"
      ;;
    481)
      # ext-run.sh: build --workdir skips the agy allow rule (an agy build of a repo without .agy-allow runs)
      cat > "$rep" <<'MUT481'
  : # MUTATED: --workdir not allow-checked
MUT481
      mut_replace_block "$target" '  agy_allow_check "$BUILD_REPO" --workdir' 1 "$rep"
      ;;
    482)
      # ext-run.sh: --allow-read skips the agy allow rule (agy may read an uncleared dir)
      cat > "$rep" <<'MUT482'
  : # MUTATED: --allow-read not allow-checked
MUT482
      mut_replace_block "$target" '  agy_allow_check "$real" --allow-read' 1 "$rep"
      ;;
    483)
      # ext-run.sh: deny-query --vendor agy skips the allow rule (review-stage.sh and callers see an uncleared repo as allowed)
      cat > "$rep" <<'MUT483'
    : # MUTATED: deny-query not allow-checked
MUT483
      mut_replace_block "$target" '    agy_allow_check "$dq" deny-query' 1 "$rep"
      ;;
    484)
      # ext-run.sh: the agy profile reads the whole ~/Library/Keychains dir again (every keychain file, not only the login one)
      cat > "$rep" <<'MUT484'
  : # MUTATED: agy reads the whole keychains dir
MUT484
      mut_replace_block "$target" '  [ "$VENDOR" = agy ] && vendor_read="$vendor_home/login.keychain-db"' 1 "$rep"
      ;;
    485)
      # ext-run.sh: the agy profile denies exec of /usr/bin/security (agy cannot sign in)
      cat > "$rep" <<'MUT485'
      printf '(deny process-exec (literal "/usr/bin/open"))\n'
      printf '(deny process-exec (literal "/usr/bin/security"))\n' # MUTATED: security denied
MUT485
      mut_replace_block "$target" '      printf '"'"'(deny process-exec (literal "/usr/bin/open"))\n'"'"'' 1 "$rep"
      ;;
    486)
      # ext-run.sh: codex inherits the caller's whole environment (env without -i: SSH_AUTH_SOCK, tokens, session vars reach it)
      cat > "$rep" <<'MUT486'
    exec "$ENV_BIN" "${CLI_ENV[@]}" "$SANDBOX_EXEC" -f "$PROFILE" "$CODEX_REAL" "$@" ) < "$PROMPT" > "$EVENTS" 2> "$ERRLOG" & # MUTATED: codex inherits the environment
MUT486
      mut_replace_block "$target" '    exec "$ENV_BIN" -i "${CLI_ENV[@]}" "$SANDBOX_EXEC" -f "$PROFILE" "$CODEX_REAL" "$@" ) < "$PROMPT" > "$EVENTS" 2> "$ERRLOG" &' 1 "$rep"
      ;;
    487)
      # ext-run.sh: agy inherits the caller's whole environment (env without -i)
      cat > "$rep" <<'MUT487'
    exec "$ENV_BIN" "${CLI_ENV[@]}" "$SANDBOX_EXEC" -f "$PROFILE" "$AGY_REAL" "$@" ) < /dev/null > "$EVENTS" 2> "$ERRLOG" & # MUTATED: agy inherits the environment
MUT487
      mut_replace_block "$target" '    exec "$ENV_BIN" -i "${CLI_ENV[@]}" "$SANDBOX_EXEC" -f "$PROFILE" "$AGY_REAL" "$@" ) < /dev/null > "$EVENTS" 2> "$ERRLOG" &' 1 "$rep"
      ;;
    488)
      # ext-run.sh: EXT_RUN_ENV_PASS accepts secret- and session-shaped names (FOO_TOKEN, SSH_AUTH_SOCK, CLAUDE_CODE_*)
      cat > "$rep" <<'MUT488'
  if false; then # MUTATED: EXT_RUN_ENV_PASS takes never-pass names
MUT488
      mut_replace_block "$target" '  if env_never_pass "$ev"; then' 1 "$rep"
      ;;
    489)
      # ext-run.sh: cli_env's base allowlist gains SSH_AUTH_SOCK (the SSH agent reaches both CLIs)
      cat > "$rep" <<'MUT489'
CLI_ENV_BASE="PATH USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TERM TZ SSH_AUTH_SOCK" # MUTATED: SSH agent in the base list
MUT489
      mut_replace_block "$target" 'CLI_ENV_BASE="PATH USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TERM TZ"' 1 "$rep"
      ;;
    490)
      # ext-run.sh: EXT_RUN_ENV_PASS may name HOME, TMPDIR or CODEX_HOME (the variables ext-run sets for the CLI)
      cat > "$rep" <<'MUT490'
    __no_such_name__) ;; # MUTATED: EXT_RUN_ENV_PASS may name owned variables
MUT490
      mut_replace_block "$target" '    HOME|TMPDIR|CODEX_HOME) set +f; die "USAGE: EXT_RUN_ENV_PASS names $ev, which ext-run.sh sets for the CLI itself" "$E_USAGE" ;;' 1 "$rep"
      ;;
    491)
      # ext-run.sh: AGY_STEP_JQ agy_tool indexes tool_info without the object guard (a string tool_info aborts the slurping audit jq: later steps unaudited)
      cat > "$rep" <<'MUT491'
def agy_tool: ((.tool_name // .tool_info.name) | strings) // null; # MUTATED: agy tool name without the object guard
MUT491
      mut_replace_block "$target" 'def agy_tool: ((.tool_name // (.tool_info | objects | .name)) | strings) // null;' 1 "$rep"
      ;;
    492)
      # ext-run.sh: AGY_STEP_JQ agy_params indexes tool_info without the object guard (a named tool with a string tool_info aborts the audit)
      cat > "$rep" <<'MUT492'
def agy_params: ((.tool_info.parameters | objects) // {}); # MUTATED: agy parameters without the object guard
MUT492
      mut_replace_block "$target" 'def agy_params: ((.tool_info | objects | .parameters | objects) // {});' 1 "$rep"
      ;;
    493)
      # triage-cross-reviewer.md: the step-4 command block drops [--source <SOURCE> ...] (every agy review is ext-run's --source usage error)
      cat > "$rep" <<'MUT493'
     --prompt-file <run dir>/prompt.txt [--input <data-file>] [--input-dir <INPUT_DIR>] \
MUT493
      mut_replace_block "$target" '     --prompt-file <run dir>/prompt.txt [--source <SOURCE> ...] [--input <data-file>] [--input-dir <INPUT_DIR>] \' 1 "$rep"
      ;;
    *)
      return 1
      ;;
  esac
}

# lacks STRING FILE — true only when grep ran and found no match (rc 1): a grep ERROR
# (rc 2, e.g. a pattern taken for an option) is never read as "the line is gone".
lacks() { grep -qF -- "$1" "$2"; [ $? -eq 1 ]; }

# verify_mutation ID DEST_REPO_DIR — confirm the mutation actually took effect
# (the mutated line changed), independent of whatever the test suite says.
# Returns 0 if applied, 1 if not (caller reports this as ERROR, never a kill).
verify_mutation() {
  local id dest target
  id="$1"
  dest="$2"
  target="$dest/$(mut_file "$id")"
  [ -f "$target" ] || return 1
  case "$id" in
    1) ! grep -qF 'if [ -s "$CLAUDE_MD" ] && [ -n "$(tail -c1' "$target" ;;
    2) ! grep -qF 'jq empty "$SETTINGS"' "$target" ;;
    3) grep -qF '  mv "$1" "$SETTINGS"' "$target" && ! grep -qF 'if [ -L "$SETTINGS" ]; then cat' "$target" ;;
    4) grep -qF 'rm -f "$CLAUDE_DIR"/agents/triage-*.md' "$target" && ! grep -qF 'for a in $AGENTS; do' "$target" ;;
    5) ! grep -qF '.permissions.deny  -= $fable' "$target" ;;
    6) ! grep -qF 'case "$PCT" in' "$target" && grep -qF 'if [ "$PCT" -ge 60 ]; then' "$target" ;;
    7) grep -qF 'MUTATED: incomplete tri-state disabled' "$target" && ! grep -qF 'incomplete: rcs.some(rc => rc == null)' "$target" ;;
    8) grep -qF 'MUTATED: retry disabled' "$target" ;;
    9) grep -qF 'function matchedFiles(r, text) {' "$target" && ! grep -qF 'fileMentioned(f, text)' "$target" ;;
    10) [ "$(grep -cF 'UNEXPECTED_DRIFT=1' "$target")" -eq 1 ] ;;
    11) grep -qF 'MUTATED: args validation disabled' "$target" && ! grep -qF 'throw new Error(`triage-exec:' "$target" ;;
    12) grep -qF 'MUTATED: swallows false' "$target" && ! grep -qF 'elif .prompt_cache.warm == false' "$target" ;;
    15) grep -qF 'MUTATED: substring match' "$target" && ! grep -qF '*/"$name"/*)' "$target" ;;
    17) grep -qF 'MUTATED: fallback hard-coded to builder' "$target" && ! grep -qF "const onClaude = { level: step.level," "$target" ;;
    18) grep -qF 'MUTATED: FORCE warning suppressed' "$target" ;;
    19) grep -qF 'MUTATED: legacy upgrade disabled' "$target" ;;
    20) ! grep -qF 'or $up == "1"' "$target" && grep -qF '(if (.env.CLAUDE_CODE_SUBAGENT_MODEL // null) == null then .env.CLAUDE_CODE_SUBAGENT_MODEL = $m else . end)' "$target" ;;
    21) grep -qF '| (if $mark != null then del(.env.CLAUDE_CODE_SUBAGENT_MODEL) else . end)' "$target" && ! grep -qF '== $mark then' "$target" ;;
    22) ! grep -qF "if (r.level === 'deep' && !ranMax(r)) return { level: 'deep', vendor, effort: 'max', owesFable: true" "$target" && grep -qF 'function redoStep(r, isEscalate) {' "$target" ;;
    23) grep -qF 'MUTATED: deep@max fallback always taken' "$target" && ! grep -qF '  if (afterMax) {' "$target" ;;
    24) grep -qF 'MUTATED: default model fallback' "$target" && ! grep -qF 'an absent entry is a refusal, never a default model' "$target" ;;
    25) ! grep -qF 'codex wrote no final message' "$target" && grep -qF 'RESPONSE=$(cat "$LASTMSG")' "$target" ;;
    26) grep -qF 'MUTATED: deny check skipped for codex' "$target" ;;
    28) grep -qF 'MUTATED: codex danger effort floor dropped' "$target" && ! grep -qF 'effort = codexDangerEffort(level, effort)' "$target" ;;
    29) grep -qF 'MUTATED: retried sideways on the same vendor' "$target" && ! grep -qF "const vendor = 'claude' // every redo runs on Claude" "$target" ;;
    31) grep -qF 'MUTATED: graded from the self-report' "$target" && ! grep -qF "pc.applies === true && pc.rc === 0" "$target" ;;
    32) grep -qF 'MUTATED: worktree cleanup skipped' "$target" ;;
    33) grep -qF 'MUTATED: fork skip limited to --files-only' "$target" && ! grep -qxF '  if is_ignored "$rel" && [ -e "$dst" ]; then' "$target" ;;
    34) ! grep -qF 'args.outDir must not be inside args.repo' "$target" ;;
    36) ! grep -qF "if (candidates.some(c => c.vendor !== 'claude') && files.length === 0) {" "$target" ;;
    37) grep -qF 'MUTATED: real repo as WORKDIR' "$target" && ! grep -qF '` WORKDIR=${c.worktree}`' "$target" ;;
    38) grep -qF 'MUTATED: leakcheck result ignored' "$target" && ! grep -qF 'const leakInfo = leakState(gr && leakLine(gr.leakcheckLine))' "$target" ;;
    39) grep -qF 'MUTATED: untracked files omitted' "$target" && ! grep -qF 'git -C "$WT" add -A' "$target" ;;
    40) grep -qF 'MUTATED: common-dir deny check dropped' "$target" && ! grep -qF 'deny_check_path "$main"' "$target" ;;
    41) grep -qF 'MUTATED: unavailable counted as fail' "$target" && ! grep -qF "pb.other++" "$target" ;;
    42) grep -qF 'MUTATED: streak not reset' "$target" && ! grep -qF 's.streak = 0' "$target" ;;
    43) grep -qF 'MUTATED: cheapness order ignored' "$target" && ! grep -qF 'elif $kc > $ki then "pricier"' "$target" ;;
    44) grep -qF 'MUTATED: deny markers not propagated' "$target" && ! grep -qF 'propagated by parity-suite.sh materialize' "$target" && grep -qF '  DENIED_CODEX=false' "$target" ;;
    45) grep -qF 'MUTATED: source history/refs kept' "$target" && ! grep -qF 'update-ref -d "$r"' "$target" ;;
    46) grep -qF 'MUTATED: MODEL line dropped for external review candidates' "$target" && ! grep -qF '(c.model ? `MODEL=${c.model}' "$target" ;;
    47) grep -qF 'MUTATED: unknown leak state accepted' "$target" && ! grep -qF 'if (leakInfo.leak !== false && gr)' "$target" ;;
    48) grep -qF 'MUTATED: overlay failure ignored' "$target" && lacks 'overlay copy failed — the hidden tests are missing' "$target" ;;
    49) grep -qF 'MUTATED: git env not cleared' "$target" && ! grep -qF 'unset GIT_DIR GIT_WORK_TREE' "$target" ;;
    50) grep -qF 'MUTATED: symlink resolved only at parent' "$target" && ! grep -qF 't=$(readlink "$p")' "$target" ;;
    51) grep -qF 'MUTATED: conflicting 3-way apply not pre-checked' "$target" && ! grep -qF "! grep -qi 'conflict'" "$target" ;;
    52) grep -qF 'MUTATED: minN ignored' "$target" && ! grep -qF 'then 0 else $minN - $n end' "$target" ;;
    53) grep -qF 'MUTATED: point rate, not Wilson LB' "$target" && ! grep -qF 'if $ch.wilsonLB >= $inc.rate' "$target" ;;
    54) grep -qF 'MUTATED: non-graded status counted as fail' "$target" && ! grep -qF 'else "unknown" end) end;' "$target" ;;
    55) grep -qF 'MUTATED: conflicting 3-way apply not pre-checked' "$target" && ! grep -qF "! grep -qi 'conflict'" "$target" ;;
    56) grep -qF 'MUTATED: codex run without sandbox-exec' "$target" && ! grep -qF '"$SANDBOX_EXEC" -f "$PROFILE" "$CODEX_REAL"' "$target" ;;
    57) grep -qF "printf '(allow file-read* (subpath %s) (subpath %s) (subpath %s) (subpath %s)'" "$target" && ! grep -qF "printf '(allow file-read* (literal %s)" "$target" ;;
    58) grep -qF 'MUTATED: audit records aggregated_output' "$target" && grep -qF 'output: .aggregated_output}' "$target" ;;
    60) grep -qF 'MUTATED: writes allowed by default' "$target" && ! grep -qF "printf '(deny file-write* (subpath \"/\"))" "$target" ;;
    61) grep -qF 'MUTATED: temp-dir reads open' "$target" && ! grep -qF '(subpath "/private/tmp") (subpath "/private/var/folders") (subpath "/tmp") (subpath "/var/folders"))' "$target" ;;
    62) grep -qF "/bin/sh -c 'true > \"\$1\"; exit 0' sh \"\$canary\" \"\$outside\"" "$target" && ! grep -qF 'true > "$2"' "$target" ;;
    63) grep -qF 'MUTATED: unmapped PARITY_ variable silently ignored' "$target" && ! grep -qF '|| usage "unmapped PARITY_ variable(s)' "$target" ;;
    64) grep -qF 'MUTATED: fingerprint skipped for review tasks' "$target" && ! grep -qF "if (mat.fp.source === 'git' && rows.length && !leakAbort) rows" "$target" ;;
    65) grep -qF 'MUTATED: judge gets repo path' "$target" && grep -qF '${t.mat.repo}.)' "$target" ;;
    66) grep -qF 'MUTATED: cache env not set' "$target" && ! grep -qF 'export XDG_CACHE_HOME="$CACHE"' "$target" ;;
    67) grep -qF 'MUTATED: hard exclude skipped for tracked paths' "$target" && ! grep -qF '    if pat=$(hard_match "$rel"); then printf' "$target" ;;
    68) grep -qF 'MUTATED: adjudicator sees provenance' "$target" && grep -qF 'reportedBy: it.prov' "$target" ;;
    69) grep -qF 'MUTATED: disputed counted as real' "$target" && ! grep -qxF "  const isReal = it => it.verdict === 'real'" "$target" ;;
    70) grep -qF 'MUTATED: input-dir follows an outside symlink' "$target" && ! grep -qF 'holds a symlink that leaves it' "$target" ;;
    71) grep -qF 'MUTATED: schema passed to codex un-normalized' "$target" && ! grep -qF 'jq -c "$STRICT_SCHEMA_JQ"' "$target" ;;
    72) grep -qF 'MUTATED: extend re-adjudicates attached items' "$target" && ! grep -qF 'const toJudge = prior ? items.filter' "$target" ;;
    73) grep -qF 'MUTATED: superseded reviewer still scored' "$target" && ! grep -qF "status: supersededSet.has(p.label)" "$target" ;;
    74) grep -qF 'MUTATED: codex spawned without TIMEOUT' "$target" && ! grep -qF 'TIMEOUT=${timeout}' "$target" ;;
    75) grep -qF 'MUTATED: weekly pause ignored' "$target" && ! grep -qF 'bo.weeklyPct >= bo.tuning.pauseAtWeeklyPct' "$target" ;;
    76) grep -qF 'MUTATED: sample threshold dropped' "$target" && ! grep -qF "skip: 'not-sampled'" "$target" ;;
    77) grep -qF 'MUTATED: challenger fallback dropped' "$target" && ! grep -qF "return { apply: 'challenger'" "$target" ;;
    78) grep -qF 'MUTATED: LEAK abort dropped' "$target" && ! grep -qF 'if (res && res.leak === true) {' "$target" ;;
    79) grep -qF 'MUTATED: dirty files not checked' "$target" && ! grep -qF "dirty.rc !== 0 || dirty.porcelain.length" "$target" ;;
    80) grep -qF 'MUTATED: danger floor on challengers dropped' "$target" && ! grep -qF '!meetsCodexDangerFloor(st.level, c.effort)' "$target" ;;
    81) grep -qF 'MUTATED: bake-off fields without args.bakeoff' "$target" && ! grep -qF '...(bakeoffOn ? bakeoffReport() : {}),' "$target" ;;
    82) grep -qF 'MUTATED: rates n check weakened' "$target" && ! grep -qF '| if $g.n < $minN then' "$target" ;;
    83) grep -qF 'MUTATED: rates CI width ignored' "$target" && ! grep -qF 'elif ($g.wilsonUB - $g.wilsonLB) > $maxWidth' "$target" ;;
    84) grep -qF 'MUTATED: proposal does not force explore' "$target" && ! grep -qF '($proposals[] | select(.level == $L and .vendor == $V)' "$target" ;;
    85) grep -qF 'MUTATED: rates ignored' "$target" && ! grep -qF 'bo.rates[st.level] : bo.tuning.sampleRate' "$target" ;;
    86) grep -qF 'MUTATED: applied external bake-off patch not in play' "$target" && lacks '    bakeoffs.some(b => appliedVendor(b) === v)' "$target" ;;
    87) grep -qF 'MUTATED: grouped by model, not modelId' "$target" && ! grep -qF 'group_by([.level, .vendor, .modelId, .effort])' "$target" ;;
    88) grep -qF 'MUTATED: alias boundary exclusive' "$target" && ! grep -qF 'select(.from <= $date)' "$target" ;;
    89) grep -qF 'MUTATED: version-bound cheapness order' "$target" && ! grep -qF '"codex":["luna","sol","astra"]' "$target" ;;
    90) grep -qF 'MUTATED: backfill refills filled rows' "$target" && ! grep -qF 'def unfilled: type == "object" and (has("modelId") | not);' "$target" ;;
    130) grep -qF 'MUTATED: deleted without the repo-copy check' "$target" ;;
    131) grep -qF 'MUTATED: memory deleted, not backed up' "$target" && ! grep -qF 'then backup_move "$CLAUDE_DIR/agent-memory/$a"' "$target" ;;
    132) grep -qF 'MUTATED: single-slot backup' "$target" ;;
    133) grep -qF 'MUTATED: backups never pruned' "$target" ;;
    135) grep -qF 'MUTATED: hard-coded subagent model' "$target" && ! grep -qF '.levels.deep.claude.model // empty' "$target" ;;
    136) ! grep -qF '.env[$k] = $m' "$target" ;;
    137) grep -qF 'MUTATED: marker ownership ignored' "$target" ;;
    138) grep -qF 'MUTATED-138' "$target" && ! grep -qF 'then del(.env[$k]) else . end)' "$target" ;;
    139) grep -qF 'MUTATED: unmarked current value adopted' "$target" ;;
    140) grep -qF 'MUTATED: merge failure swallowed' "$target" && ! grep -qF 'settings merge (jq) failed' "$target" ;;
    141) grep -qF 'MUTATED: rewrite failure swallowed' "$target" ;;
    142) grep -qF 'MUTATED: settings shape not validated' "$target" && ! grep -qF 'unexpected shape' "$target" ;;
    143) grep -qF 'MUTATED: --root value unchecked' "$target" && ! grep -qF -- '--root needs a directory' "$target" ;;
    144) ! grep -qF 'END { if (infm) exit 3 }' "$target" ;;
    145|146) grep -qF 'MUTATED: entries not normalized' "$target" && ! grep -qF "tr -d '\r' < \"\$DRIFTIGNORE\"" "$target" ;;
    147) grep -qF 'MUTATED: settings status not checked' "$target" && ! grep -qF -- '--settings-status 2>&1' "$target" ;;
    148) ! grep -qF 'parity-cost.sh parity-report.sh' "$target" ;;
    149) ! grep -qF 'check_file "scripts/triage-stats.sh"' "$target" ;;
    150) grep -qF 'MUTATED: --require-clean dropped' "$target" && ! grep -qF -- '--patch ${shq(patch)} --require-clean' "$target" ;;
    151) grep -qF 'MUTATED: challenger effort stored' "$target" && ! grep -qF ': { level: st.level, vendor: ch.vendor, effort: st.effort }' "$target" ;;
    152) grep -qF 'MUTATED: patch identity not checked' "$target" && ! grep -qF -- '&& ap.patch === patch' "$target" ;;
    153) grep -qF 'MUTATED: planned danger floor check dropped' "$target" && ! grep -qF "return { skip: 'planned-below-danger-floor' }" "$target" ;;
    154) grep -qF 'MUTATED: top-claude ineligibility dropped' "$target" && ! grep -qF "return { skip: 'top-claude' }" "$target" ;;
    155) grep -qF 'MUTATED: entry via raw hash modulo (low bits)' "$target" && ! grep -qF 'Math.floor(draw(`${key}\0entry`) * list.length)' "$target" ;;
    156) grep -qF 'MUTATED: never adds to neverRanExternally' "$target" && ! grep -qF 'if (plannedNothing) neverRanExternally.add(st.id)' "$target" ;;
    157) grep -qF 'MUTATED: outOfScope always false' "$target" && ! grep -qF 'const outOfScope = !files.length || !changed ? null :' "$target" ;;
    158) grep -qF 'MUTATED: selfCheckEnv offered to externals too' "$target" && ! grep -qF "selfCheckFor = c => selfCheckEnv && c.vendor === 'claude'" "$target" ;;
    159) grep -qF 'MUTATED: any present error field invalidates' "$target" && ! grep -qF 'if (isStr(pc.error) ||' "$target" ;;
    160) grep -qF 'MUTATED: all-malformed reviewer scored ok' "$target" && ! grep -qF 'const allMalformed = c => c.ok.length === 0 && c.dropped > 0' "$target" ;;
    161) grep -qF 'MUTATED: last /snap/ instead of first' "$target" && ! grep -qF 'const i = s.indexOf(' "$target" ;;
    162) grep -qF 'MUTATED: --summary line dropped' "$target" && ! grep -qF "sed 's/^/PATCHCHECK /'" "$target" ;;
    163) grep -qF 'MUTATED: LEAKCHECK line never emitted' "$target" && ! grep -qF "printf 'LEAKCHECK %s" "$target" ;;
    164) grep -qF 'MUTATED: first free backup name' "$target" && ! grep -qF 'ls -d "$b"-* >/dev/null 2>&1; then' "$target" ;;
    165) grep -qF 'MUTATED: -N sorted as text' "$target" && ! grep -qF -- '-k2,2n' "$target" ;;
    166) grep -qF 'MUTATED: refreshed deny ignored' "$target" && ! grep -qF 'const deniedNow = prior.codexDeniedNow !== false' "$target" ;;
    167) grep -qF 'MUTATED: missing refresh allows codex' "$target" && ! grep -qF "codexDeniedNow: typeof c.codexDeniedNow === 'boolean' ? c.codexDeniedNow : true," "$target" ;;
    168) grep -qF 'MUTATED: deny-refresh skips the repo' "$target" && ! grep -qF 'if codex_denied --beneath "$R"; then denied=true; fi' "$target" ;;
    169) grep -qF 'MUTATED: missing manifest allows codex' "$target" && ! grep -qF 'deny-refresh: no $OUT/manifest.json' "$target" ;;
    216) grep -qF 'MUTATED: redoStep noFable guard dropped' "$target" && ! grep -qF 'if (noFable && (r.owesFable' "$target" ;;
    217) grep -qF 'MUTATED: runFable noFable guard dropped' "$target" && ! grep -qF '  if (noFable) {' "$target" ;;
    218) grep -qF 'MUTATED: noFable top check dropped' "$target" && ! grep -qF 'if (fableSt) bad(' "$target" ;;
    219) grep -qF 'MUTATED: noFable deep@max retry unmarked' "$target" && ! grep -qF 'if (noFable && ranMax(r)) return {' "$target" ;;
    220) grep -qF 'MUTATED: empty deep@max not stopped' "$target" && ! grep -qF "effort: 'max' } : stopForUser(" "$target" ;;
    221) grep -qF 'MUTATED: needs-user not incomplete' "$target" && ! grep -qF '|| needsUser.size > 0,' "$target" ;;
    170) grep -qF 'MUTATED: attestation dropped' "$target" && lacks '\n\n${BOUNDARY_ATTESTATION[step.vendor]}\n\n${prompt}`' "$target" ;;
    171) grep -qF 'MUTATED: first line only' "$target" && ! grep -qF '  for (const raw of lines) {' "$target" ;;
    172) grep -qF 'MUTATED: refused not reported' "$target" && ! grep -qF "refused: externalNoWork.filter(n => n.vendor === v && n.kind === 'refused')" "$target" ;;
    173) grep -qF 'MUTATED: reason drops kind' "$target" && ! grep -qF 'reason: `${what} — same level on Claude`' "$target" ;;
    174) grep -qF 'MUTATED: direct children only' "$target" && ! grep -qF 'done < <(find "$SUBDIR" -name' "$target" ;;
    175) grep -qF 'MUTATED: deep dir classifier' "$target" && ! grep -qF 'ls "$ARG"/agent-*.jsonl >/dev/null 2>&1; then' "$target" ;;
    177) grep -qF 'MUTATED: CODEX name dropped' "$target" && ! grep -qF '[ "${CODEX_BOUNDARY_CLEARED:-}" = "1" ]' "$target" ;;
    178) grep -qF 'MUTATED: Agent deny dropped' "$target" && ! grep -q '^disallowedTools:' "$target" ;;
    179) grep -qF 'MUTATED: cap check removed' "$target" && ! grep -qF -- '-gt "$CAP" ]; }' "$target" ;;
    180) grep -qF 'MUTATED: kill switch ignored' "$target" && ! grep -qF 'triage.disabled" ] && exit 0' "$target" ;;
    182) grep -qF 'MUTATED: SessionStart replaced' "$target" && ! grep -qF '+ [$group])' "$target" ;;
    183) grep -qF 'MUTATED: every SessionStart hook deleted' "$target" && ! grep -qF 'any(.hooks[]; ours)' "$target" ;;
    184) grep -qF 'MUTATED: pointer guard dropped' "$target" && ! grep -qF 'if [ "$POINTER" -eq 0 ]' "$target" ;;
    185) grep -qF 'MUTATED: agent_id ignored' "$target" && ! grep -qF '(.agent_id // null) != null' "$target" ;;
    187) grep -qF 'MUTATED: hook status dropped' "$target" && ! grep -qF 'echo "settings migration pending: triage hook missing' "$target" ;;
    189) grep -qF 'MUTATED: CLAUDE_DIR not pinned' "$target" && ! grep -qF "printf 'CLAUDE_DIR=%q bash" "$target" ;;
    190) grep -qF 'MUTATED: substring ownership' "$target" && ! grep -qF 'def owned: $TRIAGE_HOOK_OWNED_JQ;' "$target" ;;
    191) grep -qF 'MUTATED: substring ownership' "$target" && ! grep -qF 'def ours: $TRIAGE_HOOK_OWNED_JQ;' "$target" ;;
    192) grep -qF 'MUTATED: predicate copy drifted' "$target" && ! grep -qF '.type == "command" and .command == $cmd' "$target" ;;
    193) grep -qF 'MUTATED: matcher coverage ignored' "$target" && ! grep -qF '(($events | split("|")) - split("|"))' "$target" ;;
    194) grep -qF 'MUTATED: disableAllHooks ignored' "$target" && ! grep -qF '0) HOOKS_OFF=1 ;;' "$target" ;;
    195) grep -qF 'MUTATED: blocked status dropped' "$target" && ! grep -qF 'echo "settings migration blocked:' "$target" ;;
    196) grep -qF 'MUTATED: CR kept' "$target" && ! grep -qF 'sub(/\r$/, "", l); if (l == want)' "$target" ;;
    197) grep -qF 'MUTATED: filter failure swallowed' "$target" && ! grep -qF 'die "could not filter $CLAUDE_MD' "$target" ;;
    198) grep -qF 'MUTATED: jq failure read as add' "$target" && ! grep -qF '*) return 1 ;;' "$target" ;;
    199) grep -qF 'MUTATED: status needs settings.json' "$target" ;;
    200) grep -qF 'MUTATED: filter failure swallowed' "$target" && ! grep -qF 'die "could not filter $CLAUDE_DIR/CLAUDE.md' "$target" ;;
    202|203) grep -qF 'MUTATED: pin ignored' "$target" && ! grep -qF ': $TRIAGE_HOOK_OWNED_JQ;' "$target" ;;
    204|205) grep -qF 'MUTATED: type ignored' "$target" && ! grep -qF ': $TRIAGE_HOOK_OWNED_JQ;' "$target" ;;
    206) grep -qF 'MUTATED: resume not required' "$target" && ! grep -qF '(($events | split("|")) - split("|"))' "$target" ;;
    209) grep -qF 'MUTATED: hook merged in a second write' "$target" && grep -qF 'settings merge (jq) failed (hook)' "$target" ;;
    210) grep -qF 'MUTATED: settings.json created first' "$target" ;;
    211) grep -qF 'MUTATED: false read as absent' "$target" && ! grep -qF '(.hooks.SessionStart | shape("array"))' "$target" ;;
    212|213) grep -qF 'MUTATED: final newline added' "$target" && ! grep -qF '(nl ? "\n" : "")' "$target" ;;
    214) grep -qF 'MUTATED: pointer names ~/.claude' "$target" ;;
    215) grep -qF 'MUTATED: line break accepted' "$target" && ! grep -qF 'CLAUDE_DIR contains a line break' "$target" ;;
    110) grep -qF 'MUTATED: dedupe dropped' "$target" && ! grep -qF 'select(okey as $k | any($have[]; . == $k) | not)] as $miss' "$target" ;;
    111) grep -qF 'MUTATED: collision skipped' "$target" && ! grep -qF 'else {action: "refuse", lines: []' "$target" ;;
    112) grep -qF 'MUTATED: UTC offset ignored' "$target" && ! grep -qF '(if $c.sg == null then 0 else' "$target" ;;
    113) grep -qF 'MUTATED: lock not taken' "$target" && ! grep -qF 'while ! mkdir "$lock" 2>/dev/null; do' "$target" ;;
    114) grep -qF 'MUTATED: stale lock never taken over' "$target" && ! grep -qF 'if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then' "$target" ;;
    115) grep -qF 'MUTATED: symlink clobbered' "$target" && ! grep -qF 'cp -p "$REAL_LEDGER" "$REAL_LEDGER.backfill.$$"' "$target" ;;
    116) grep -qF 'MUTATED: superseded versions are challengers' "$target" && ! grep -qF 'any($current[]; .vendor == $g.vendor and .modelId == $g.modelId))' "$target" ;;
    117) grep -qF 'MUTATED: tuning.rejected ignored' "$target" && ! grep -qF 'if .verdict == "propose" and $r != null' "$target" ;;
    118) grep -qF 'MUTATED: reps counted as independent' "$target" && ! grep -qF 'unit: (if $l.run == null' "$target" ;;
    119) grep -qF 'MUTATED: corrupt line not skipped' "$target" && ! grep -qF '[fromjson?] as $o' "$target" ;;
    120) grep -qF 'MUTATED: every revision counted' "$target" && ! grep -qF '| ([$rvi[] | select(.run == null)]' "$target" ;;
    121) grep -qF 'MUTATED: superseded recorded as unavailable' "$target" && ! grep -qF 'if $r.status == "ok" or $r.status == "superseded"' "$target" ;;
    122) grep -qF 'MUTATED: no review revisions' "$target" && ! grep -qF 'elif $mode == "review" and $revisable then' "$target" ;;
    123) grep -qF 'MUTATED: ingest-parity modelFrom dropped' "$target" && ! grep -qF 'modelFrom: (if $row.model != null then $row.modelFrom else null end),' "$target" ;;
    124) grep -qF 'MUTATED: row modelFrom dropped' "$target" && ! grep -qF "modelFrom: g.model ? (g.modelFrom || null)" "$target" ;;
    125) grep -qF 'MUTATED: ignored files not stat-ed' "$target" && ! grep -qF 'ignored --repo "$top") || return 1' "$target" ;;
    126) grep -qF 'MUTATED: refs not hashed' "$target" && ! grep -qF "for-each-ref --format='%(objectname) %(refname)' refs/heads refs/tags refs/stash" "$target" ;;
    127) grep -qF 'MUTATED: ignored/refs not compared' "$target" && ! grep -qF "after.ignored !== before.ignored ? 'ignored files changed'" "$target" ;;
    128) grep -qF 'MUTATED: aliasHistory not validated' "$target" && ! grep -qF '"$TUNING_ERRORS, ($ALIAS_ERRORS)"' "$target" ;;
    129) grep -qF 'MUTATED: mix-sum check dropped' "$target" && ! grep -qF '| if ($sum - 1 | fabs) < 1e-9 then empty' "$target" ;;
    91) grep -qF 'MUTATED: empty diff counts' "$target" && ! grep -qF 'const realDiff = c => isStr(c.diffstat) && c.outOfScope !== true' "$target" ;;
    92) grep -qF 'MUTATED: out-of-scope patch applied' "$target" && ! grep -qF 'const realDiff = c => isStr(c.diffstat) && c.outOfScope !== true' "$target" ;;
    93) grep -qF 'MUTATED: unknown leak runs in place' "$target" && ! grep -qF "res.leak !== false ? 'leak state unknown" "$target" ;;
    94) grep -qF 'MUTATED: repo mismatch ignored' "$target" && ! grep -qF 'stripSlash(dirty.sessionTop) !== stripSlash(dirty.repoTop)' "$target" ;;
    95) grep -qF 'MUTATED: failed apply runs in place' "$target" && ! grep -qF 'ap.treeModified === false && [0, 1, 6].includes(ap.rc)' "$target" ;;
    96) grep -qF 'MUTATED: climb keeps plan effort' "$target" && ! grep -qF 'effort: up === r.level ? r.subtask.effort : null' "$target" ;;
    97) grep -qF 'MUTATED: external rejection escapes the fallback' "$target" && ! grep -qF 'if (budgeted && budget.remaining() <= 0) throw e' "$target" ;;
    98) grep -qF 'MUTATED: unknown weekly samples' "$target" && ! grep -qF '(weeklyUnknown || bo.weeklyPct >= bo.tuning.pauseAtWeeklyPct)' "$target" ;;
    99) grep -qF 'MUTATED: danger family floor dropped' "$target" && ! grep -qF '!(st.danger && !meetsDangerFloor(v, c.model))' "$target" ;;
    100) grep -qF 'MUTATED: checks joined unguarded' "$target" && ! grep -qF 'checks.map(c => `bash -c ${shq(c)}`)' "$target" ;;
    101) grep -qF 'MUTATED: PATCHCHECK sha not cross-checked' "$target" && ! grep -qF ': pcLine.base !== sha ?' "$target" ;;
    102) grep -qF 'MUTATED: model/effort mismatch ignored' "$target" && ! grep -qF 'ranModel !== c.model' "$target" ;;
    103) grep -qF 'MUTATED: extend scope unchecked' "$target" && ! grep -qF 'if (c.scopeOk !== true) {' "$target" ;;
    104) grep -qF 'MUTATED: build worktree unlocked' "$target" && ! grep -qF 'worktree add --lock' "$target" ;;
    105) grep -qF 'MUTATED: no glob variants' "$target" && ! grep -qF "case \"\$v\" in '**/'?*)" "$target" ;;
    106) grep -qF 'MUTATED: missing ext-run allows codex' "$target" && ! grep -qF 'is missing — marking the snapshot off-limits to codex' "$target" ;;
    107) grep -qF 'MUTATED: require-clean ignored' "$target" && ! grep -qF 'if [ "$REQUIRE_CLEAN" -eq 1 ]; then' "$target" ;;
    108) grep -qF 'MUTATED: failed write assumed untouched' "$target" && ! grep -qF 'modified() { paths_state' "$target" ;;
    109) grep -qF 'MUTATED: ignored paths not fingerprinted' "$target" && ! grep -qF 'ignored_snapshot "$r" "$out.ign" "$pf" || return 1' "$target" ;;
    222) grep -qF 'MUTATED: a missing CHECKRC reads as exit 0' "$target" && ! grep -qF '  return hits.length ? Number(hits[hits.length - 1][1]) : null' "$target" ;;
    223) grep -qF 'MUTATED: the first CHECKRC line decides' "$target" && ! grep -qF '  return hits.length ? Number(hits[hits.length - 1][1]) : null' "$target" ;;
    224) grep -qF 'MUTATED: no verdict reads as PASS' "$target" ;;
    225) grep -qF 'MUTATED: any reply is a live gate' "$target" && ! grep -qF '    const live = o => o != null && usable(o)' "$target" ;;
    226) grep -qF 'MUTATED: args.repo vs args.bakeoff.repo not compared' "$target" && ! grep -qF '  if (b.repo != null && planRepo && stripSlash(b.repo) !== planRepo) bad(' "$target" ;;
    227) grep -qF 'MUTATED: checks ignore args.repo' "$target" && ! grep -qF 'const checkCommand = cmd => `out=$( { ${planRepo ? ' "$target" ;;
    228) grep -qF 'MUTATED: WORKDIR dropped' "$target" && ! grep -qF '  (planRepo ? ` WORKDIR=${planRepo}` : '\'''\'')' "$target" ;;
    229) grep -qF 'MUTATED: a non-zero exit counts as work' "$target" && ! grep -qF '  if (exit !== '\''0'\'') {' "$target" ;;
    230) grep -qF 'MUTATED: CHANGED FILES: none counts as work' "$target" && ! grep -qF '  if (changed && /^CHANGED FILES:\s*none\s*$/i.test(changed)) return' "$target" ;;
    231) grep -qF 'MUTATED: an unknown leak stops only this subtask' "$target" && ! grep -qF '    return { abort: unknown }' "$target" ;;
    232) grep -qF 'MUTATED: no header needed' "$target" && ! grep -qF '    if (cls.work) findings[v] = String(outs[i]).slice(0, 4000)' "$target" ;;
    233) grep -qF 'MUTATED: rc/now not validated' "$target" && ! grep -qF '  if (rc == null || !/^\d{1,3}$/.test(rc) || now == null || !ISO_UTC.test(now)) return null' "$target" ;;
    234) grep -qF 'MUTATED: end tag not required' "$target" && ! grep -qF '  if (only('\''end'\'') !== '\'''\'' || tags[tags.length - 1].k !== '\''end'\'') return null' "$target" ;;
    235) grep -qF 'MUTATED: clean check not retried' "$target" && ! grep -qF '  if (!dirty) {' "$target" ;;
    236) grep -qF 'MUTATED: re-verify with nothing re-run' "$target" && ! grep -qF '  if (r1.redoResults.length) verification = await verify(r1.merged, true)' "$target" ;;
    237) grep -qF 'MUTATED: Fable challengers allowed' "$target" && ! grep -qF '      !isFableModel(c.model) &&' "$target" ;;
    238) grep -qF 'MUTATED: a Fable-family planned model is sampled' "$target" && ! grep -qF '  if (isFableModel(planned.model)) return { skip: '\''planned-fable'\'' }' "$target" ;;
    239) grep -qF 'MUTATED: ~ separator' "$target" && ! grep -qF '  return `${baseName.slice(0, RUN_MAX - idPart.length - 10)}.${hex8(baseName)}:${idPart}`' "$target" ;;
    240) grep -qF 'MUTATED: a long id is never shortened' "$target" && ! grep -qF '  const idPart = id.length <= 40 ? id :' "$target" ;;
    241) grep -qF 'MUTATED: non-relative files accepted' "$target" && ! grep -qF '  if (bakeoffOn && (s === '\'''\'' || s.startsWith('\''/'\'') || s.split('\''/'\'').includes('\''..'\''))) {' "$target" ;;
    242) grep -qF 'MUTATED: absolute paths kept' "$target" && ! grep -qF '  if (fileRepo && s.startsWith(`${fileRepo}/`)) s = s.slice(fileRepo.length + 1)' "$target" ;;
    243) grep -qF 'MUTATED: a no-op pass is ingested as a pass' "$target" ;;
    244) grep -qF 'MUTATED: no run-time ts' "$target" && ! grep -qF '      result: { ts: dirty.now, base: res.base,' "$target" ;;
    245) grep -qF 'MUTATED: null models left for ingest-time resolution' "$target" && ! grep -qF '          const fill = c.model == null && isStr(r.model)' "$target" ;;
    246) grep -qF 'MUTATED: external reply read by the first-line rule' "$target" && ! grep -qF '    const nothing = err != null || (external ? !cls.work : producedNothing(out))' "$target" ;;
    247) grep -qF 'MUTATED: missing ext-run line not checked' "$target" ;;
    248) grep -qF 'MUTATED: empty-diff pass credited' "$target" ;;
    249) grep -qF 'MUTATED: out-of-scope pass credited' "$target" ;;
    250) grep -qF 'MUTATED: no-work reviewer reply not unavailable' "$target" ;;
    251) grep -qF 'MUTATED: adjudicator reply not classified' "$target" ;;
    252) grep -qF 'MUTATED: repo prefix not stripped' "$target" && ! grep -qF '  if (s.startsWith(`${repoC}/`)) s = s.slice(repoC.length + 1)' "$target" ;;
    253) grep -qF 'MUTATED: dot components kept' "$target" && ! grep -qF '  return s.split('\''/'\'').filter(x => x !== '\'''\'' && x !== '\''.'\'').join('\''/'\'')' "$target" ;;
    254) grep -qF 'MUTATED: args.files not normalised' "$target" && ! grep -qF 'const files = (args.files || []).map(f => scopePath(f) || '\''.'\'')' "$target" ;;
    255) grep -qF 'MUTATED: stray EXTERNAL ( line counts' "$target" ;;
    256) grep -qF 'MUTATED: any line counts as work' "$target" && ! grep -qF '    if (line.startsWith('\''EXTERNAL ('\'')) return { work: true, kind: '\''work'\'', reason: '\'''\'' }' "$target" ;;
    257) grep -qF 'MUTATED: judge reply not classified' "$target" && ! grep -qF '    else if (classifyCrossReview(o).work) {' "$target" ;;
    258) grep -qF 'MUTATED: no-work review row not unavailable' "$target" && ! grep -qF '    if (!cls.work) { rows.push(row(c, c.label, '\''unavailable'\'', { reason: noWorkReason(cls) })); return }' "$target" ;;
    259) grep -qF 'MUTATED: any line counts as work' "$target" && ! grep -qF '    if (line.startsWith('\''EXTERNAL ('\'')) return { work: true, kind: '\''work'\'', reason: '\'''\'' }' "$target" ;;
    260) grep -qF 'MUTATED: classifyExternal copy drifted' "$target" ;;
    261) grep -qF 'MUTATED: refusal does not name the bad characters' "$target" && ! grep -qF '  if [ -n "$bad" ]; then echo "'\''$v'\'' contains character(s)' "$target" ;;
    262) grep -qF 'MUTATED: result ts ignored' "$target" && ! grep -qF '    TS="$own"; TS_SRC=result' "$target" ;;
    263) grep -qF 'MUTATED: tiers-filled model not flagged' "$target" && ! grep -qF 'def at_ingest($filled): if $filled' "$target" ;;
    264) grep -qF 'MUTATED: takeover skips the same-lock re-check' "$target" && ! grep -qF '  if [ -n "$ino" ] && [ "$(lock_ino "$lock")" = "$ino" ] && [ "$got" = "$want" ]; then' "$target" ;;
    265) grep -qF 'MUTATED: takeover mutex ignored' "$target" && ! grep -qF '  if ! mkdir "$m" 2>/dev/null; then' "$target" ;;
    266) grep -qF 'MUTATED: orphaned mutex never cleared' "$target" && ! grep -qF '    if [ "$TAKEOVER_WAIT" -ge 50 ]; then rmdir "$m" 2>/dev/null; TAKEOVER_WAIT=0; fi' "$target" ;;
    267) grep -qF 'MUTATED: ingest-time ts not flagged' "$target" && ! grep -qF '    TS=$(now_ts); TS_SRC=inferred-at-ingest' "$target" ;;
    268) grep -qF 'MUTATED: unreachable configs are gaps again' "$target" && ! grep -qF '                 | select(($reach | index([{vendor: $V, modelId: $c.modelId, effort: $c.effort}])) != null)' "$target" ;;
    269) grep -qF 'MUTATED: unsampleable level stays in explore' "$target" && ! grep -qF '        | if ($reach | length) == 0' "$target" ;;
    270) grep -qF 'MUTATED: workflow agents lumped' "$target" && ! grep -qF '  sess="${f%/subagents/*}"; sess="${sess##*/}"' "$target" ;;
    271) grep -qF 'MUTATED: repeated message ids summed' "$target" && ! grep -qF '      | group_by(.k) | map(max_by(.i)) | sort_by(.i)' "$target" ;;
    272) grep -qF 'MUTATED: a corrupt line ends the file' "$target" && ! grep -qF '       catch "CORRUPT") end'\'' "$f" 2>/dev/null)"' "$target" ;;
    273) grep -qF 'MUTATED: family split drifts from modelTokens' "$target" && ! grep -qF 'def id_tokens: ascii_downcase | [splits("[-._:+@]")];' "$target" ;;
    274) grep -qF 'MUTATED: split drifts from parity-report' "$target" && ! grep -qF 'const modelTokens = m => String(m || '\'''\'').toLowerCase().split(/[-._:+@]/).filter(Boolean)' "$target" ;;
    275) grep -qF 'MUTATED: danger work runs on gpt-6-astra' "$target" ;;
    276) grep -qF 'MUTATED: hard-coded model id' "$target" ;;
    277) grep -qF 'MUTATED: rename sources not listed' "$target" && ! grep -qF '      if ($hd && /^(?:rename|copy) from' "$target" ;;
    278) grep -qF 'MUTATED: failed status read as clean' "$target" && ! grep -qF '    if ! tr '\''\n'\'' '\''\000'\'' < "$tmp/paths" | xargs -0 git -C "$R" --literal-pathspecs --no-optional-locks status' "$target" ;;
    279) grep -qF 'MUTATED: listing failure ignored' "$target" && ! grep -qF '  patch_paths "$R" "$PATCH" "$tmp/paths" || paths_ok=0' "$target" ;;
    280) grep -qF 'MUTATED: unknown paths measured as clean' "$target" ;;
    281) grep -qF 'MUTATED: whole-second mtimes' "$target" && ! grep -qF '      my $hires = eval' "$target" ;;
    282) grep -qF 'MUTATED: .DS_Store not excluded' "$target" ;;
    283) grep -qF 'MUTATED: a non-repo --repo falls back to the cwd' "$target" ;;
    284) grep -qF 'MUTATED: ignored files not fingerprinted' "$target" && ! grep -qF '  lines=$("$SCRIPT_DIR/stage-worktree.sh" ignored --repo "$top") || return 1' "$target" ;;
    285) grep -qF 'MUTATED: ignored not fingerprinted' "$target" && ! grep -qF '  ignored=$(git -C "$R" hash-object --stdin < "$W/ign.keep")' "$target" ;;
    286) grep -qF 'MUTATED: ignored not compared' "$target" && ! grep -qF '        (if ($x.ignored | type) == "string"' "$target" ;;
    287) grep -qF 'MUTATED: inline resolver' "$target" && ! grep -qF '  if R=$(resolve_top "$REPO"); then' "$target" ;;
    288) grep -qF 'MUTATED: a non-repo --repo falls back to the cwd' "$target" ;;
    289) grep -qF 'MUTATED: stale build worktrees never reaped' "$target" && ! grep -qF '  reap_stale_builds' "$target" ;;
    290) grep -qF 'MUTATED: a live run'\''s worktree reaped' "$target" && ! grep -qF '        ps -p "$pid" >/dev/null 2>&1 && continue' "$target" ;;
    291) grep -qF 'MUTATED: reaper never reaps' "$target" && ! grep -qF '        ps -p "$pid" >/dev/null 2>&1 && continue' "$target" ;;
    292) grep -qF 'MUTATED: lock carries no reason' "$target" ;;
    293) grep -qF 'MUTATED: hooks run for worktree add' "$target" && ! grep -qF '  if ! git -C "$BUILD_REPO" -c core.hooksPath=/dev/null worktree add --lock' "$target" ;;
    294) grep -qF -e '-c commit.gpgsign=false \' "$target" && ! grep -qF -e 'commit.gpgsign=false -c core.hooksPath=/dev/null' "$target" ;;
    296) grep -qF 'MUTATED: marker ignored for legacy values' "$target" && ! grep -qF '  elif [ "$2" = "null" ] && is_legacy_subagent_model "$1"; then echo "upgrade-legacy"' "$target" ;;
    297) grep -qF 'MUTATED: CLAUDE_DIR not canonicalised' "$target" && ! grep -qF 'CLAUDE_DIR=$(canon_dir "$CLAUDE_DIR_GIVEN")' "$target" ;;
    298) grep -qF 'MUTATED: CLAUDE_DIR not canonicalised' "$target" && ! grep -qF 'CLAUDE_DIR=$(canon_dir "$CLAUDE_DIR_GIVEN")' "$target" ;;
    299) grep -qF 'MUTATED: settings written last' "$target" && ! grep -qF '  apply_file "$SETTINGS_TMP" "$SETTINGS" || die "could not write $SETTINGS — nothing was changed."' "$target" ;;
    300) grep -qF 'MUTATED: CLAUDE.md write failure ignored' "$target" && ! grep -qF '    apply_file "$CLAUDE_MD_TMP" "$CLAUDE_DIR/CLAUDE.md" \' "$target" ;;
    301) grep -qF 'MUTATED: outdated pointer not detected' "$target" && ! grep -qF '  rc=0; has_line "$CLAUDE_DIR/CLAUDE.md" "$(old_pointer_line)" || rc=$?' "$target" ;;
    302) grep -qF 'MUTATED: old pointer kept' "$target" ;;
    304) grep -qF 'MUTATED: old pointer tail' "$target" ;;
    306) grep -qF 'MUTATED: working-tree copy read' "$target" && lacks '  git -C "$1" cat-file blob "$sha" > "$4" 2>/dev/null || { : > "$4"; return 2; }' "$target" ;;
    307) grep -qF 'MUTATED: excluded paths not counted' "$target" && ! grep -qF '@p = grep { !($x{$_} && ++$xn) } @p;' "$target" ;;
    308) grep -qF 'MUTATED: leakignore patterns blob not fingerprinted' "$target" && ! grep -qF 'printf '\''\tleakignore:%s\n'\'' "$(git hash-object --no-filters -- "$pf")" >> "$out" || { rm -f "$out.z" "$out.x" "$out.xn" "$out.h" "$out.m" "$out.hh"; return 1; }' "$target" ;;
    309) grep -qF 'MUTATED: patterns re-read from HEAD at leakcheck' "$target" && grep -qF 'rev_file "$R" HEAD "$LEAKIGNORE" "$D/now.li";' "$target" && lacks '  [ -s "$pf" ] || pf=""' "$target" ;;
    310) grep -qF 'MUTATED: a tracked path may be linked' "$target" && lacks '        "in the repo") tracked_in "$r" "$p" ;;' "$target" ;;
    311) grep -qF 'MUTATED: .. component allowed' "$target" && ! grep -qF 'case "/$p/" in */../*) reason="contains a .. component" ;; */./*|*//*) reason="not a normalized repo-relative path" ;; esac' "$target" ;;
    312) grep -qF 'MUTATED: a path the repo does not ignore may be linked' "$target" && ! grep -qF 'case $? in 0) ;; 1) reason="not gitignored in the repo" ;; *) reason="git check-ignore failed" ;; esac' "$target" ;;
    313) grep -qF 'MUTATED: stage links not excluded from the patch' "$target" && lacks 'update-index --force-remove' "$target" ;;
    314) grep -qF 'MUTATED: an empty dir instead of the link' "$target" && ! grep -qF 'if ! { mkdir -p "$w/$(dirname "$p")" && ln -s "$r/$p" "$w/$p"; }; then' "$target" ;;
    315) grep -qF 'MUTATED: a main working tree counts as linked' "$target" && ! grep -qF '[ "$gd" != "$cdir" ] || return 1' "$target" ;;
    316) grep -qF 'MUTATED: a worktree of another repo is accepted' "$target" && ! grep -qF '[ "$(common_dir "$W")" = "$(common_dir "$R")" ] || usage "--worktree $WT is not a worktree of $R"' "$target" ;;
    317) grep -qF 'MUTATED: a symlink in the repo may be linked' "$target" && ! grep -qF 'if [ -L "$r/$p" ]; then reason="a symlink in the repo"' "$target" ;;
    318) grep -qF 'MUTATED: stage links counted in ignoredNew' "$target" && ! grep -qF 'ign=$(git -C "$WT" --no-optional-locks ls-files -z -o -i --exclude-standard 2>/dev/null | tr '\''\000'\'' '\''\n'\'' | grep -cvxF -f "$sl")' "$target" ;;
    319) grep -qF 'MUTATED: create links nothing' "$target" && lacks '    make_links "$R" "$SHA" "$D/wt-$i" "$D/grants" "$D/links" || { rollback; exit 1; }' "$target" ;;
    320) grep -qF 'MUTATED: create ignores .triage-leakignore' "$target" && lacks '  rev_file "$R" "$SHA" "$LEAKIGNORE" "$D/fingerprint.leakignore"; rc=$?' "$target" ;;
    321) grep -qF 'MUTATED: toolchain gap never skips' "$target" && ! grep -qF 'if (gap.length) {' "$target" ;;
    322) grep -qF 'MUTATED: link coverage by string prefix' "$target" && lacks '  const under = (p, e) => p === e || p.startsWith(`${e}/`)' "$target" ;;
    323) grep -qF 'MUTATED: untracked is no gap' "$target" && lacks '  return cc.paths.filter(x => (x.state === '\''ignored'\'' || x.state === '\''untracked'\'' || x.state === '\''error'\'') &&' "$target" ;;
    324) grep -qF 'MUTATED: either candidate skips' "$target" && ! grep -qF 'if (envInvalid(p) && envInvalid(ch)) return { apply: null, toolchain: true, why: `${TOOLCHAIN_REASON} (every candidate'\''s checks exited 126/127, and so did the pristine base'\''s)` }' "$target" ;;
    325) grep -qF 'MUTATED: toolchain choice not skipped' "$target" && ! grep -qF 'if (choice.toolchain) {' "$target" ;;
    326) grep -qF 'MUTATED: garbled owner answer read as no links' "$target" && lacks '  const link = linkRc === '\''0'\'' ? parseLinkCheck(linkJson) : null' "$target" ;;
    327) grep -qF 'MUTATED: path count unchecked' "$target" && ! grep -qF 'if (pathTags.length !== asked.length || pathTags.some(x => !x || !PATH_STATES.includes(x.state)) ||' "$target" ;;
    328) grep -qF 'MUTATED: a failed owner read as no links' "$target" && lacks '  const link = linkRc === '\''0'\'' ? parseLinkCheck(linkJson) : null' "$target" ;;
    329) grep -qF 'MUTATED: 126 not an environment failure' "$target" && ! grep -qF 'const CHECK_ENV_RC = [126, 127]' "$target" ;;
    330) grep -qF 'MUTATED: environment grade disabled' "$target" && ! grep -qF 'if (pc.applies === true && CHECK_ENV_RC.includes(pc.rc)) {' "$target" ;;
    331) grep -qF 'MUTATED: leak keeps invalidReason' "$target" && ! grep -qF 'if (leakInfo.leak === true) return Object.assign({}, g, { status: '\''invalid'\'', invalidReason: null, tail: `LEAK — ${leakInfo.detail || '\''the real repo changed during the run'\''}` })' "$target" ;;
    332) grep -qF 'MUTATED: void takes no ledger lock' "$target" ;;
    333) grep -qF 'MUTATED: unknown run ids accepted' "$target" && ! grep -qF 'if ! jq -e -s --arg r "$RUN" '\''any(.[]; .source != "void" and .run != null and (.run | tostring) == $r)'\'' "$TMP/old" >/dev/null; then' "$target" ;;
    334) grep -qF 'MUTATED: re-void appends again' "$target" && ! grep -qF 'if jq -e -s --arg r "$RUN" '\''any(.[]; .source == "void" and (.run | tostring) == $r)'\'' "$TMP/old" >/dev/null; then' "$target" ;;
    335) grep -qF 'MUTATED: voided rows kept' "$target" && ! grep -qF '| ($objs0 | map(select(.source != "void" and ((.run | type) == "null" or ((.run | tostring) as $r | $voidRuns | index($r) == null))))) as $objs' "$target" ;;
    336) grep -qF 'MUTATED: void rows counted as malformed' "$target" && lacks '- ($voidRows | length) - ($voidMarks | length)),' "$target" ;;
    337) grep -qF 'MUTATED: grading worktree never linked' "$target" && lacks '  js=$("$STAGE_WT" link --repo "$REPO" --base "$BASE_SHA" --worktree "$WT" 2> "$2") || return 1' "$target" ;;
    338) grep -qF 'MUTATED: links kept while the patch is applied' "$target" && lacks '|| ! unlink_wt "$L0"; then' "$target" ;;
    339) grep -qF 'MUTATED: a patch occupying a linked path is graded' "$target" && ! grep -qF 'if ! cmp -s "$L0" "$L1"; then' "$target" ;;
    340) grep -qF 'MUTATED: overlay may hold a linked path' "$target" && lacks 'a stage-linked path (.triage-stage-links)"; return 0; fi' "$target" ;;
    341) grep -qF 'MUTATED: a failed link step reads as no links' "$target" && lacks '  js=$("$STAGE_WT" link --repo "$REPO" --base "$BASE_SHA" --worktree "$WT" 2> "$2") || return 1' "$target" ;;
    342) grep -qF 'MUTATED: missing stage-worktree.sh not fatal' "$target" && ! grep -qF '[ -x "$STAGE_WT" ] || usage' "$target" ;;
    343) grep -qF 'MUTATED: a read failure reads as absent' "$target" && lacks '  git -C "$1" cat-file blob "$sha" > "$4" 2>/dev/null || { : > "$4"; return 2; }' "$target" ;;
    344) grep -qF 'MUTATED: unreadable manifest read as empty' "$target" && lacks '  cat "$gd/$MANIFEST" > "$out.m" 2>/dev/null || { rm -f "$out.m"; return 1; }' "$target" ;;
    345) grep -qF 'MUTATED: every untracked symlink is a stage link' "$target" && lacks '  cat "$gd/$MANIFEST" > "$out.m" 2>/dev/null || { rm -f "$out.m"; return 1; }' "$target" ;;
    346) grep -qF 'MUTATED: no bound-toolchain scan' "$target" && lacks '      bf=$(bound_file "$r" "$p"); brc=$?' "$target" ;;
    350) grep -qF 'MUTATED: link grants read at HEAD' "$target" && lacks '  read_grants "$R" "$SHA" "$tmp/g" || exit 1' "$target" ;;
    351) grep -qF 'MUTATED: create grants read at HEAD' "$target" && lacks '  read_grants "$R" "$SHA" "$D/grants" || { rollback; echo "stage-worktree: could not read the stage grants at $SHA" >&2; exit 1; }' "$target" ;;
    353) grep -qF 'MUTATED: a malformed link result reads as no links' "$target" && lacks '    then .[0].links[] else error("no well-formed link result") end'\'' > "$1" 2>> "$2" || return 1' "$target" ;;
    354) grep -qF 'MUTATED: no overlay alias guard' "$target" && lacks '        if (-l $at) { print "its $_ would be copied through $at, a symlink in the patched worktree\n"; exit 0 }' "$target" ;;
    356) grep -qF 'MUTATED: the pristine base never checked' "$target" && lacks '        base_rcs' "$target" ;;
    357) grep -qF 'MUTATED: no pristine-base confirmation' "$target" && lacks '    if (sameWay) {' "$target" ;;
    358) grep -qF 'MUTATED: an unknown base reads as the candidate' "$target" && lacks '    if (!pinned || !baseOk) {' "$target" ;;
    359) grep -qF 'MUTATED: no --baseline-on' "$target" && lacks '      (overlay ? ` --overlay ${shq(overlay)}` : '\'''\'') + ` --baseline-on ${CHECK_ENV_RC.join('\'','\'')}` +' "$target" ;;
    361) grep -qF 'MUTATED: a bound toolchain reads as untracked' "$target" && lacks '    rec.reason = gap.some(x => x.bound) ? BOUND_REASON : TOOLCHAIN_REASON' "$target" ;;
    362) grep -qF 'MUTATED: a refused entry covers' "$target" && lacks '    !cc.link.links.some(e => under(x.path, e)))' "$target" ;;
    363) grep -qF 'MUTATED: links not recorded in the manifest' "$target" && lacks '      if ! { grep -qxF -- "$p" "$mf" 2>/dev/null || printf '\''%s\n'\'' "$p" >> "$mf"; }; then' "$target" ;;
    364) grep -qF 'MUTATED: relative .pth entries not resolved' "$target" && lacks '            next if $l eq "" || $l =~ /^#/ || $l =~ /^import[ \t]/;' "$target" ;;
    365) grep -qF 'MUTATED: symlinks inside the linked path not checked' "$target" && lacks '          if (-l $f) { my $t = phys($f, 0); defined $t or err("$rel is a symlink loop");' "$target" ;;
    366) grep -qF 'MUTATED: the scan is unbounded' "$target" && lacks '          err("more than $max symlinks and metadata files under $self") if ++$n > $max;' "$target" ;;
    367) grep -qF 'MUTATED: an unfinished scan reads as self-contained' "$target" && lacks '        sub err { out("could not be scanned for references to the source repo: $_[0] — refused (unknown is never self-contained)") }' "$target" ;;
    368) grep -qF 'MUTATED: a failed scan reads as self-contained' "$target" && lacks '      elif [ "$brc" -ne 0 ]; then reason="could not be scanned for references to the source repo: the scan failed (find could not walk $p) — refused (unknown is never self-contained)"' "$target" ;;
    369) grep -qF 'MUTATED: finder modules not scanned' "$target" && lacks '    find "$r/$p" \( -type l -o -type f \( -name '\''*.pth'\'' -o -name '\''*.egg-link'\'' -o -name direct_url.json -o -name '\''__editable__*'\'' \) \) -print0 2>/dev/null |' "$target" ;;
    370) grep -qF 'MUTATED: the base stops at its first failing check' "$target" && lacks '  grade_one "$ROOT/baseline.patch" base all' "$target" ;;
    371) grep -qF 'MUTATED: baseRc is the base'\''s first failing check' "$target" && lacks '        if [ "${#BASE_RCS[@]}" -gt 0 ]; then brc=${BASE_RCS[$p_failed]:-null}; brcs="[$(IFS=,; printf '\''%s'\'' "${BASE_RCS[*]}")]"; else brc=null brcs=null; fi' "$target" ;;
    372) grep -qF 'MUTATED: an env member accepted' "$target" && lacks '       and .[0].env == null' "$target" ;;
    373) grep -qF 'MUTATED: one --check for the && string' "$target" && lacks 'const pcChecks = checks.map(c => `--check ${shq(c)}`).join('\'' '\'')' "$target" ;;
    374) grep -qF 'MUTATED: the failing check is not pinned down' "$target" && lacks '    const pinned = Number.isInteger(f) && f >= 0 && f < n && Array.isArray(rcs) && rcs.length === f + 1 && rcs.every((x, i) => x === (i < f ? 0 : pc.rc))' "$target" ;;
    375) grep -qF 'MUTATED: output redirection targets count as dependencies' "$target" && lacks 'const OUTPUT_REDIRECT = /^(\d*>>|\d*>\||\d*>&?|&>>?)$/' "$target" ;;
    376) grep -qF 'MUTATED: VAR= and --opt= values count as dependencies' "$target" && lacks '      if (w.includes('\''='\'') || !w.includes('\''/'\'')) continue' "$target" ;;
    377) grep -qF 'MUTATED: the value after an output option counts as a dependency' "$target" && lacks 'const OUTPUT_OPTION = /^(-o|--[A-Za-z0-9-]*(out|junitxml|junit-xml|basetemp|log-file|report)[A-Za-z0-9-]*)$/' "$target" ;;
    378) grep -qF 'MUTATED: an outdated owner'\''s stage env accepted' "$target" && lacks '  if (o.env != null) return null' "$target" ;;
    379) grep -qF 'MUTATED: source-bound import settings inherited' "$target" && lacks '  ( cd "$WT" && unset "${SOURCE_BOUND_ENV[@]}" && export XDG_CACHE_HOME="$CACHE" TMPDIR="$CACHE" GRANTFORGE_CACHE_DIR="$CACHE" && eval "$ENV_LINES" && exec bash -c "$2" ) >> "$1" 2>&1 < /dev/null &' "$target" ;;
    380) grep -qF 'MUTATED: only PYTHONPATH cleared' "$target" && lacks 'SOURCE_BOUND_ENV=(PYTHONPATH PYTHONHOME PYTHONSTARTUP NODE_PATH PERL5LIB)' "$target" ;;
    381) grep -qF 'MUTATED: the graded run split check by check' "$target" && lacks '  local abs="$1" tag="$2" mode="${3:-combined}" log="$ROOT/$2.log" L0="$ROOT/$2.links0" L1="$ROOT/$2.links1" ds="" hit' "$target" ;;
    382) grep -qF 'MUTATED: an unreproduced rerun trusted' "$target" && lacks '          if [ "$G_APPLIES" = true ] && [ -z "$G_ERROR" ] && [ "$G_RC" = "$p_rc" ] && [ -n "$G_FAILED" ]; then' "$target" ;;
    383) grep -qF 'MUTATED: only the failing check compared' "$target" && lacks '    const sameWay = baseRcs.slice(0, f + 1).every((x, i) => x === rcs[i])' "$target" ;;
    384) grep -qF 'MUTATED: inconclusive reads as a fail' "$target" && lacks '    if (CHECK_ENV_RC.includes(baseRcs[f])) {' "$target" ;;
    385) grep -qF 'MUTATED: removed overflow flag ignored' "$target" && lacks 'if (args.overflow !== undefined) bad(' "$target" ;;
    386) grep -qF 'MUTATED: denied gate retried' "$target" && lacks '    if (!live(out) && gateDenied(out)) {' "$target" ;;
    387) grep -qF 'MUTATED: every differing file read as committed' "$target" && lacks '  command -v git >/dev/null 2>&1 || return 1' "$target" ;;
    388) grep -qF 'MUTATED: no installed file read as committed' "$target" && lacks '  command -v git >/dev/null 2>&1 || return 1' "$target" ;;
    389) grep -qF 'MUTATED: no work tree read as committed' "$target" && lacks '  top=$(git -C "$REPO_DIR" rev-parse --show-toplevel 2>/dev/null) || return 1' "$target" ;;
    390) grep -qF 'MUTATED: nested copy asks the enclosing work tree' "$target" && lacks '  [ -n "$top" ] && [ "$top" = "$here" ] || return 1' "$target" ;;
    391) grep -qF 'MUTATED: path filter dropped' "$target" && lacks '--format= -- "$1" 2>/dev/null) || return 1' "$target" ;;
    392) grep -qF 'MUTATED: --all dropped' "$target" && lacks 'log --all --root' "$target" ;;
    393) grep -qF 'MUTATED: keyed on the installed path' "$target" && lacks '    if in_repo_history "$1" "$2"; then' "$target" ;;
    394) grep -qF 'MUTATED: dry-run always reports a local edit' "$target" && lacks '        if in_repo_history "$rel" "$dst"; then' "$target" ;;
    395) grep -qF 'MUTATED: triage-plan skill left installed' "$target" && lacks 'remove_installed "skills/triage-plan/SKILL.md"' "$target" ;;
    396) grep -qF 'MUTATED: non-empty skill dir removed' "$target" && lacks '  rmdir "$CLAUDE_DIR/skills/triage-plan" 2>/dev/null || true' "$target" ;;
    397) grep -qF 'MUTATED: skills dir removed' "$target" && lacks '  rmdir "$CLAUDE_DIR/skills/triage-plan" 2>/dev/null || true' "$target" ;;
    398) grep -qF 'MUTATED: triage-plan skill not installed' "$target" && lacks 'install_file "skills/triage-plan/SKILL.md"' "$target" ;;
    399) grep -qF 'MUTATED: triage-plan skill not drift-checked' "$target" && lacks 'check_file "skills/triage-plan/SKILL.md"' "$target" ;;
    400) grep -qF 'MUTATED: skill says danger work runs on gpt-6-astra' "$target" ;;
    401) grep -qF 'MUTATED: read gate never fails' "$target" && lacks '    if [ -z "$read_ok" ]; then' "$target" ;;
    402) grep -qF 'MUTATED: any command is a read' "$target" && lacks '.item.exit_code == 0)' "$target" ;;
    403) grep -qF 'MUTATED: read gate in build mode too' "$target" && lacks '  if ! mode_writes "$MODE" && [ $((${#INPUTS[@]} + ${#INPUT_DIRS[@]})) -gt 0 ]; then' "$target" ;;
    404) grep -qF 'MUTATED: read gate without staged input' "$target" && lacks '  if ! mode_writes "$MODE" && [ $((${#INPUTS[@]} + ${#INPUT_DIRS[@]})) -gt 0 ]; then' "$target" ;;
    405) grep -qF 'MUTATED: apps feature left on' "$target" && lacks '  set -- "$@" -c features.apps=false -c features.plugins=false' "$target" ;;
    406) grep -qF 'MUTATED: plugins feature left on' "$target" && lacks '  set -- "$@" -c features.apps=false -c features.plugins=false' "$target" ;;
    407) grep -qF 'MUTATED: started counts' "$target" && lacks 'select(type == "object" and .type == "item.completed"' "$target" ;;
    408) grep -qF 'MUTATED: string args get the generic message' "$target" && lacks "if (typeof args === 'string') bad(" "$target" ;;
    409) grep -qF 'MUTATED: no length or tail' "$target" && lacks 'chars, ending ${JSON.stringify(tail)}' "$target" ;;
    410) grep -qF 'MUTATED: web search left at the default' "$target" && lacks "    set -- \"\$@\" -c 'web_search=\"disabled\"'" "$target" ;;
    411) grep -qF 'MUTATED: web search off in verify too' "$target" && grep -qF -- "-c 'web_search=\"live\"' -c 'web_search=\"disabled\"'" "$target" ;;
    413) grep -qF 'MUTATED: agy accepts any vendor model' "$target" && lacks '      case "$1" in gemini-*) return 0 ;; esac ;;' "$target" ;;
    414) grep -qF 'MUTATED: effort-suffixed agy slug accepted' "$target" && lacks 'if [ "$VENDOR" = agy ] && agy_effort_suffixed "$MODEL"; then' "$target" ;;
    415) grep -qF 'MUTATED: a codex attestation clears agy' "$target" && lacks '  BOUNDARY_OK=0' "$target" ;;
    416) grep -qF 'MUTATED: AGY name dropped' "$target" && lacks '  [ "${AGY_BOUNDARY_CLEARED:-}" = "1" ] && BOUNDARY_OK=1' "$target" ;;
    417) grep -qF 'MUTATED: an agy attestation clears codex' "$target" && lacks '[ "${CODEX_BOUNDARY_CLEARED:-}" = "1" ] && BOUNDARY_OK=1' "$target" ;;
    418) grep -qF 'MUTATED: agy reads codex deny names' "$target" && lacks '    agy) echo "$HARD_DENY_REPOS $CODEX_DENY_REPOS $AGY_DENY_REPOS" ;;' "$target" ;;
    419) grep -qF 'MUTATED: clip-creator not denied for agy' "$target" && lacks '    agy) echo "$HARD_DENY_REPOS $CODEX_DENY_REPOS $AGY_DENY_REPOS" ;;' "$target" ;;
    420) grep -qF 'MUTATED: one marker for every vendor' "$target" && lacks '  markers=$(deny_markers)' "$target" ;;
    421) grep -qF 'MUTATED: beneath check codex marker only' "$target" && lacks '    for marker in $(deny_markers); do' "$target" ;;
    422) grep -qF 'MUTATED: deny-query ignores --vendor' "$target" && lacks '      codex|agy) VENDOR="$2"; shift 2 ;;' "$target" ;;
    423) grep -qF 'MUTATED: agy profile keeps ~/.codex' "$target" && lacks '  [ "$VENDOR" = agy ] && vendor_home="$AGY_KEYCHAINS"' "$target" ;;
    424) grep -qF 'MUTATED: agy may write the keychains' "$target" && lacks '      printf '\''(allow file-write* (subpath %s) (subpath %s))\n'\'' "$(sbpl_q "$RUNDIR_ABS")" "$(sbpl_q "$CX")"' "$target" ;;
    425) grep -qF 'MUTATED: agy may exec /usr/bin/open' "$target" && lacks '      printf '\''(deny process-exec (literal "/usr/bin/open"))\n'\''' "$target" ;;
    426) grep -qF 'MUTATED: agy runs with the real HOME' "$target" && lacks '    agy) CLI_ENV+=("HOME=$AGY_HOME") ;;' "$target" ;;
    427) grep -qF 'MUTATED: agy run without sandbox-exec' "$target" && lacks '    exec "$ENV_BIN" -i "${CLI_ENV[@]}" "$SANDBOX_EXEC" -f "$PROFILE" "$AGY_REAL" "$@" ) < /dev/null > "$EVENTS" 2> "$ERRLOG" &' "$target" ;;
    428) grep -qF 'MUTATED: no sign-in gate' "$target" && lacks '  if grep -qi '\''authentication required'\'' "$ERRLOG" 2>/dev/null ||' "$target" ;;
    429) grep -qF 'MUTATED: agy status not checked' "$target" && lacks '  if [ "$status" != SUCCESS ]; then' "$target" ;;
    430) grep -qF 'MUTATED: empty agy response passes' "$target" && lacks '  if ! printf '\''%s'\'' "$AGY_RESULT" | jq -e '\''(.response | type) == "string" and (.response | test("\\S"))'\'' >/dev/null 2>&1; then' "$target" ;;
    431) grep -qF 'MUTATED: agy exit code ignored' "$target" && lacks '    gate_fail "UNAVAILABLE: $AGY_BIN exited $RC — $(agy_detail)" "$E_UNAVAIL"' "$target" ;;
    432) grep -qF 'MUTATED: no result event passes' "$target" && lacks '  if [ -z "$AGY_RESULT" ]; then' "$target" ;;
    433) grep -qF 'MUTATED: an ACTIVE step counts as a read' "$target" && lacks '      | select(.state == "DONE") | agy_tool | select(. == "read_file" or . == "run_command")'"'"' "$EVENTS" 2>/dev/null | head -1)' "$target" ;;
    434) grep -qF 'MUTATED: any DONE tool is a read' "$target" && lacks '      | select(.state == "DONE") | agy_tool | select(. == "read_file" or . == "run_command")'"'"' "$EVENTS" 2>/dev/null | head -1)' "$target" ;;
    435) grep -qF 'MUTATED: agy read gate never fails' "$target" && lacks '  if [ $((${#INPUTS[@]} + ${#INPUT_DIRS[@]})) -gt 0 ] && ! mode_writes "$MODE"; then' "$target" ;;
    436) grep -qF 'MUTATED: agy runs unaudited' "$target" && lacks '  [ "$VENDOR" = agy ] && lines=$(agy_audit_lines "$ts")' "$target" ;;
    437) grep -qF 'MUTATED: audit records every tool parameter' "$target" && lacks '         command: (($p.CommandLine // $p.Path) | if type == "string" then .[0:500] else null end)}'\'' 2>/dev/null' "$target" ;;
    438) grep -qF 'MUTATED: no agy argv cap' "$target" && lacks '  if [ "$AGY_PROMPT_BYTES" -gt "$AGY_ARGV_MAX" ]; then' "$target" ;;
    439) grep -qF 'MUTATED: no preflight for agy' "$target" && lacks 'sandbox_preflight   # every vendor, under its own profile: fail closed' "$target" ;;
    440) grep -qF 'MUTATED: agy accepts codex efforts' "$target" && lacks '    low|medium|high|xhigh) ;;  # agy 1.5.32 --effort values' "$target" ;;
    441) grep -qF 'MUTATED: hard-coded gemini id' "$target" ;;
    442) grep -qF 'MUTATED: agy ignores CODEX_DENY_REPOS' "$target" && lacks '    agy) echo "$HARD_DENY_REPOS $CODEX_DENY_REPOS $AGY_DENY_REPOS" ;;' "$target" ;;
    443) grep -qF 'MUTATED: agy ignores .codex-deny' "$target" && lacks '    agy) echo ".agy-deny .codex-deny" ;;' "$target" ;;
    444) grep -qF 'MUTATED: codex honours .agy-deny' "$target" && lacks '    *)   echo ".codex-deny" ;;' "$target" ;;
    445) grep -qF 'MUTATED: codex reads AGY_DENY_REPOS' "$target" && lacks '    *)   echo "$HARD_DENY_REPOS $CODEX_DENY_REPOS" ;;' "$target" ;;
    446) grep -qF 'MUTATED: agy takes --input-dir' "$target" && lacks 'if [ "$VENDOR" = agy ] && [ ${#INPUT_DIRS[@]} -gt 0 ]; then' "$target" ;;
    447) grep -qF 'MUTATED: no unified-login marker' "$target" && lacks '  if [ -e "$HOME_P/.gemini/antigravity-unified-session" ]; then' "$target" ;;
    448) grep -qF 'MUTATED: agy top level not refused' "$target" && lacks '  if [ "$VENDOR" = agy ] && [ "$LEVEL" = top ]; then' "$target" ;;
    449) grep -qF 'MUTATED: agy read gate in build mode too' "$target" && lacks '  if [ $((${#INPUTS[@]} + ${#INPUT_DIRS[@]})) -gt 0 ] && ! mode_writes "$MODE"; then' "$target" ;;
    450) grep -qF 'MUTATED: agy in the danger floor' "$target" && lacks "const DANGER_FAMILIES = { claude: ['opus', 'fable'], codex: ['astra'] }" "$target" ;;
    451) grep -qF 'MUTATED: agy column always empty' "$target" && lacks '(.value.codex | cell), (.value.agy | cell)] | @tsv' "$target" ;;
    452) grep -qF 'MUTATED: every vendor holds gaps' "$target" && lacks '          | map(select(. as $v | (PLANNERS | index($v)) != null))) as $vs' "$target" ;;
    453) grep -qF 'MUTATED: every vendor plans' "$target" && lacks '            | select(.key as $v | (PLANNERS | index($v)) != null)' "$target" ;;
    454) grep -qF 'MUTATED: planners drift from triage-exec BAKEOFF_VENDORS' "$target" && lacks 'def PLANNERS: ["claude","codex"];' "$target" ;;
    455) grep -qF -- '--vendor codex --level <LEVEL>' "$target" && lacks '--vendor <VENDOR> --level <LEVEL>' "$target" ;;
    471) grep -qF '`CODEX_BOUNDARY_CLEARED` for `VENDOR=agy`' "$target" && lacks '`AGY_BOUNDARY_CLEARED` for `VENDOR=agy`' "$target" ;;
    494) grep -qF 'MUTATED: enrollment ignored' "$target" && lacks "grep -qx 'MDM enrollment: No'" "$target" ;;
    495) grep -qF 'MUTATED: shard off by one' "$target" && lacks '-eq $((k - 1)) ]' "$target" ;;
    496) grep -qF 'MUTATED: last shard dropped' "$target" && lacks '4/4' "$target" ;;
    497) grep -qF 'MUTATED: --input not allow-checked' "$target" && lacks '  agy_allow_staged "$real" --input' "$target" ;;
    498) grep -qF 'MUTATED: --prompt-file not allow-checked' "$target" && lacks 'agy_allow_staged "$PROMPT_FILE" --prompt-file' "$target" ;;
    499) grep -qF 'MUTATED: --schema not allow-checked' "$target" && lacks '  agy_allow_staged "$SCHEMA" --schema' "$target" ;;
    500) grep -qF 'MUTATED: scratch files need a marker too' "$target" && lacks '  if [ -z "$(main_worktree_of "$1")" ] && ! git_entry_above "$1"; then return 0; fi' "$target" ;;
    501) grep -qF ': # MUTATED: no deny check beneath --workdir' "$target" && lacks '  if [ "$VENDOR" = agy ]; then deny_beneath_check "$BUILD_REPO" --workdir; fi' "$target" ;;
    502) grep -qF 'cp "$BUILD_REPO/$rel" "$BUILD_WT/$rel" || \' "$target" && lacks '    cp -P "$BUILD_REPO/$rel" "$BUILD_WT/$rel" || \' "$target" ;;
    503) grep -qF 'if [ -z "$(main_worktree_of "$1")" ]; then return 0; fi # MUTATED: git failure = scratch' "$target" && lacks '  if [ -z "$(main_worktree_of "$1")" ] && ! git_entry_above "$1"; then return 0; fi' "$target" ;;
    504) grep -qF ': # MUTATED: nested repos not allow-checked' "$target" && lacks '      agy_allow_check "$(dirname "$g")" "--allow-read (nested repo)"' "$target" ;;
    505) grep -qF ': # MUTATED: empty --source accepted' "$target" && lacks '  [ -n "$1" ] || die "USAGE: --source is empty (an unset variable?): name the repo or directory" "$E_USAGE"' "$target" ;;
    456) grep -qF 'MUTATED: agy top not refused' "$target" && lacks '  if (ceiling && LEVELS.indexOf(plannedLevel) > LEVELS.indexOf(ceiling.level)) {' "$target" ;;
    457) grep -qF 'MUTATED: agy effort max not refused' "$target" && lacks '  if (ceiling && plannedEffort && EFFORTS.indexOf(plannedEffort) > EFFORTS.indexOf(ceiling.effort)) {' "$target" ;;
    458) grep -qF 'MUTATED: agy danger not refused' "$target" && lacks '  if (danger && !Object.prototype.hasOwnProperty.call(DANGER_FAMILIES, plannedVendor)) {' "$target" ;;
    459) grep -qF 'MUTATED: judged on args.vendor first' "$target" && lacks '  const ceiling = VENDOR_CEILING[plannedVendor]' "$target" ;;
    460) grep -qF 'MUTATED: agy subtasks sampled' "$target" && lacks '  if (!BAKEOFF_VENDORS.includes(st.vendor)) return { skip: `${st.vendor}-outside-bakeoff-pool` }' "$target" ;;
    461) grep -qF 'MUTATED: challengerMix takes agy' "$target" && lacks '  if (!isObj(t.challengerMix) || !Object.entries(t.challengerMix).every(([v, s]) => BAKEOFF_VENDORS.includes(v) && isNum(s) && s >= 0 && s <= 1)) {' "$target" ;;
    462) grep -qF 'MUTATED: challengers take agy' "$target" && lacks '      Object.entries(byV).every(([v, list]) => BAKEOFF_VENDORS.includes(v) && Array.isArray(list) &&' "$target" ;;
    463) grep -qF 'MUTATED: codex attestation for every vendor' "$target" && lacks '      out = await agent(`${externalHeader(step)}\n\n${BOUNDARY_ATTESTATION[step.vendor]}\n\n${prompt}`,' "$target" ;;
    464) grep -qF 'MUTATED: both attestations' "$target" && lacks '      out = await agent(`${externalHeader(step)}\n\n${BOUNDARY_ATTESTATION[step.vendor]}\n\n${prompt}`,' "$target" ;;
    465) grep -qF 'MUTATED: codex attestation in every cross-review' "$target" && lacks '    `Cross-vendor review of the working-tree diff in this repo. ${BOUNDARY_ATTESTATION[v]}\n` +' "$target" ;;
    466) grep -qF 'MUTATED: agy cross-review runs codex' "$target" && lacks 'const CROSS_REVIEW_VENDORS = { codex: ['"'"'codex'"'"'], agy: ['"'"'agy'"'"'] }' "$target" ;;
    467) grep -qF 'MUTATED: agy falls back to codex' "$target" && lacks '    const onClaude = { level: step.level, vendor: '"'"'claude'"'"', effort: step.effort }' "$target" ;;
    468) grep -qF 'MUTATED: every external vendor reported' "$target" && lacks '  for (const v of VENDORS.filter(x => isExternal(x) && inPlay(x))) {' "$target" ;;
    469) grep -qF 'MUTATED: plan vendor not in play' "$target" && lacks '  return planVendor === v || subtasks.some(st => st.plannedVendor === v || st.vendor === v) ||' "$target" ;;
    470) grep -qF 'MUTATED: agy in the bake-off pool' "$target" && lacks 'const BAKEOFF_VENDORS = ['"'"'claude'"'"', '"'"'codex'"'"']' "$target" ;;
    472) grep -qF 'MUTATED: agy default-allow' "$target" && lacks '  [ -f "$top/.agy-allow" ] && return 0' "$target" ;;
    473) grep -qF 'MUTATED: codex honours .agy-allow' "$target" && lacks '  [ "$VENDOR" = agy ] || return 0   # codex is default-allow: it ignores .agy-allow' "$target" ;;
    474) grep -qF 'MUTATED: allow marker by ancestor walk' "$target" && lacks '  [ -f "$top/.agy-allow" ] && return 0' "$target" ;;
    475) grep -qF 'MUTATED: allow dir is the path' "$target" && lacks '  if [ -n "$top" ]; then resolve_path "$top"; else printf '"'"'%s\n'"'"' "$d"; fi' "$target" ;;
    476) grep -qF 'MUTATED: allow beats deny' "$target" ;;
    477) grep -qF 'MUTATED: agy runs without --source' "$target" && lacks 'if [ "$VENDOR" = agy ] && ! mode_writes "$MODE" && [ ${#SOURCES[@]} -eq 0 ]; then' "$target" ;;
    478) grep -qF 'MUTATED: --source not deny-checked up the tree' "$target" && lacks '  deny_check "$real" >&2   # --source: up the tree, and its repo'"'"'s main worktree' "$target" ;;
    479) grep -qF 'MUTATED: --source not checked beneath' "$target" && lacks '  deny_beneath_check "$real" --source' "$target" ;;
    480) grep -qF 'MUTATED: --source not allow-checked' "$target" && lacks '  agy_allow_check "$real" --source' "$target" ;;
    481) grep -qF 'MUTATED: --workdir not allow-checked' "$target" && lacks '  agy_allow_check "$BUILD_REPO" --workdir' "$target" ;;
    482) grep -qF 'MUTATED: --allow-read not allow-checked' "$target" && lacks '  agy_allow_check "$real" --allow-read' "$target" ;;
    483) grep -qF 'MUTATED: deny-query not allow-checked' "$target" && lacks '    agy_allow_check "$dq" deny-query' "$target" ;;
    484) grep -qF 'MUTATED: agy reads the whole keychains dir' "$target" && lacks '  [ "$VENDOR" = agy ] && vendor_read="$vendor_home/login.keychain-db"' "$target" ;;
    485) grep -qF 'MUTATED: security denied' "$target" ;;
    486) grep -qF 'MUTATED: codex inherits the environment' "$target" && lacks '    exec "$ENV_BIN" -i "${CLI_ENV[@]}" "$SANDBOX_EXEC" -f "$PROFILE" "$CODEX_REAL" "$@" ) < "$PROMPT" > "$EVENTS" 2> "$ERRLOG" &' "$target" ;;
    487) grep -qF 'MUTATED: agy inherits the environment' "$target" && lacks '    exec "$ENV_BIN" -i "${CLI_ENV[@]}" "$SANDBOX_EXEC" -f "$PROFILE" "$AGY_REAL" "$@" ) < /dev/null > "$EVENTS" 2> "$ERRLOG" &' "$target" ;;
    488) grep -qF 'MUTATED: EXT_RUN_ENV_PASS takes never-pass names' "$target" && lacks '  if env_never_pass "$ev"; then' "$target" ;;
    489) grep -qF 'MUTATED: SSH agent in the base list' "$target" && lacks 'CLI_ENV_BASE="PATH USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TERM TZ"' "$target" ;;
    490) grep -qF 'MUTATED: EXT_RUN_ENV_PASS may name owned variables' "$target" && lacks '    HOME|TMPDIR|CODEX_HOME) set +f; die "USAGE: EXT_RUN_ENV_PASS names $ev, which ext-run.sh sets for the CLI itself" "$E_USAGE" ;;' "$target" ;;
    491) grep -qF 'MUTATED: agy tool name without the object guard' "$target" && lacks 'def agy_tool: ((.tool_name // (.tool_info | objects | .name)) | strings) // null;' "$target" ;;
    492) grep -qF 'MUTATED: agy parameters without the object guard' "$target" && lacks 'def agy_params: ((.tool_info | objects | .parameters | objects) // {});' "$target" ;;
    493) grep -qF '     --prompt-file <run dir>/prompt.txt [--input <data-file>]' "$target" && lacks '--prompt-file <run dir>/prompt.txt [--source <SOURCE> ...]' "$target" ;;
    *) return 1 ;;
  esac
}

# -----------------------------------------------------------------------------
# Repo copy: tracked + untracked-unignored files (git ls-files -co
# --exclude-standard), current on-disk content (so uncommitted in-flight edits
# AND brand-new files from parallel workers are included), never .git. Tracked-
# only copies caused false baseline-red: a tracked file referencing a new
# untracked file (e.g. install.sh -> scripts/triage-stats.sh) broke the copy's
# own suite before any mutation was applied.
# -----------------------------------------------------------------------------
FILELIST="$WORK_ROOT/filelist.txt"
if ! git -C "$REPO_DIR" ls-files --cached --others --exclude-standard > "$FILELIST.all" 2>/dev/null; then
  # Disposable checkouts may have no .git. Keep the mutation copy inside the
  # same tree while excluding the working temp directory from its own file list.
  ( cd "$REPO_DIR" && find . \( -path './.git' -o -path "./$(basename "$WORK_ROOT")" \) -prune -o -type f -print | sed 's#^./##' ) > "$FILELIST.all"
fi
# Only paths that exist: a tracked file deleted in the working tree (not committed yet)
# is not part of the tree under test, and tar would fail on it.
( cd "$REPO_DIR" && while IFS= read -r f; do if [ -e "$f" ] || [ -L "$f" ]; then printf '%s\n' "$f"; fi; done ) < "$FILELIST.all" | awk '!seen[$0]++' > "$FILELIST"
FILE_COUNT=$(wc -l < "$FILELIST" | tr -d ' ')

# copy_repo DEST — the file list into DEST. rc != 0 when EITHER tar failed (pipefail,
# each status checked) or DEST does not end up holding exactly the listed number of
# non-directory entries: an incomplete copy is a harness ERROR, never a mutation run.
copy_repo() { # $1 = dest dir
  local dest st n
  dest="$1"
  mkdir -p "$dest" || return 1
  # tar (bsdtar on macOS, GNU tar on CI): same file list, modes and symlinks kept.
  ( cd "$REPO_DIR" && tar -cf - -T "$FILELIST" ) | ( cd "$dest" && tar -xpf - )
  st=("${PIPESTATUS[@]}")
  [ "${st[0]}" -eq 0 ] && [ "${st[1]}" -eq 0 ] || { echo "copy_repo: tar failed (create rc ${st[0]}, extract rc ${st[1]})" >&2; return 1; }
  n=$(find "$dest" ! -type d | wc -l | tr -d ' ')
  [ "$n" = "$FILE_COUNT" ] || { echo "copy_repo: $dest holds $n files, the list has $FILE_COUNT" >&2; return 1; }
}

run_suite() { # $1 = repo copy dir, $2 = suite name (see suite_file) -> exit code
  local copy suite
  copy="$1"
  suite="$2"
  case "$suite" in
    roundtrip) ( cd "$copy" && bash test/roundtrip.sh ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    scenarios) ( cd "$copy" && node test/workflow-scenarios.mjs ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    extrun) ( cd "$copy" && bash test/ext-run.sh ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    compare) ( cd "$copy" && node test/compare-scenarios.mjs ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    patchcheck) ( cd "$copy" && bash test/patch-check.sh ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    stagewt) ( cd "$copy" && bash test/stage-worktree.sh ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    parity) ( cd "$copy" && node test/parity-scenarios.mjs ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    paritysuite) ( cd "$copy" && bash test/parity-suite.sh ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    parityreport) ( cd "$copy" && bash test/parity-report.sh ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    reviewstage) ( cd "$copy" && bash test/review-stage.sh ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    usage) ( cd "$copy" && bash test/usage-tally.sh ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    lint) ( cd "$copy" && bash test/lint.sh ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    triagectx) ( cd "$copy" && bash test/triage-context.sh ) >"$WORK_ROOT/last-suite.log" 2>&1 ;;
    *) return 1 ;;
  esac
}

# -----------------------------------------------------------------------------
# Baseline: run each suite once against an UNMUTATED copy first. A suite that
# is already RED before any mutation is applied can't serve as a kill/survivor
# oracle — treating its "RED" as a kill would be a false positive. Fail loud
# instead: mutations depending on an already-red suite are reported ERROR with
# the reason, never silently counted as killed.
# -----------------------------------------------------------------------------
echo "Building baseline (unmutated) copies and running suites once..."
BASELINE_DIR="$WORK_ROOT/baseline"
copy_repo "$BASELINE_DIR" || { echo "ERROR: could not copy the repo for the baseline (see above); nothing assessed" >&2; exit 1; }

BASELINE_ROUNDTRIP_OK=1
BASELINE_SCENARIOS_OK=1
BASELINE_EXTRUN_OK=1
BASELINE_COMPARE_OK=1
BASELINE_PATCHCHECK_OK=1
BASELINE_STAGEWT_OK=1
BASELINE_PARITY_OK=1
BASELINE_PARITYSUITE_OK=1
BASELINE_PARITYREPORT_OK=1
BASELINE_REVIEWSTAGE_OK=1
BASELINE_USAGE_OK=1
BASELINE_LINT_OK=1
BASELINE_TRIAGECTX_OK=1
if run_suite "$BASELINE_DIR" triagectx; then
  BASELINE_TRIAGECTX_OK=0
else
  echo "  ⚠ baseline $(suite_file triagectx) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" lint; then
  BASELINE_LINT_OK=0
else
  echo "  ⚠ baseline $(suite_file lint) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" usage; then
  BASELINE_USAGE_OK=0
else
  echo "  ⚠ baseline $(suite_file usage) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" roundtrip; then
  BASELINE_ROUNDTRIP_OK=0
else
  BASELINE_ROUNDTRIP_OK=1
  echo "  ⚠ baseline $(suite_file roundtrip) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" scenarios; then
  BASELINE_SCENARIOS_OK=0
else
  BASELINE_SCENARIOS_OK=1
  echo "  ⚠ baseline $(suite_file scenarios) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" extrun; then
  BASELINE_EXTRUN_OK=0
else
  BASELINE_EXTRUN_OK=1
  echo "  ⚠ baseline $(suite_file extrun) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" compare; then
  BASELINE_COMPARE_OK=0
else
  echo "  ⚠ baseline $(suite_file compare) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" patchcheck; then
  BASELINE_PATCHCHECK_OK=0
else
  echo "  ⚠ baseline $(suite_file patchcheck) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" stagewt; then
  BASELINE_STAGEWT_OK=0
else
  echo "  ⚠ baseline $(suite_file stagewt) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" parity; then
  BASELINE_PARITY_OK=0
else
  echo "  ⚠ baseline $(suite_file parity) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" paritysuite; then
  BASELINE_PARITYSUITE_OK=0
else
  echo "  ⚠ baseline $(suite_file paritysuite) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" parityreport; then
  BASELINE_PARITYREPORT_OK=0
else
  echo "  ⚠ baseline $(suite_file parityreport) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
if run_suite "$BASELINE_DIR" reviewstage; then
  BASELINE_REVIEWSTAGE_OK=0
else
  echo "  ⚠ baseline $(suite_file reviewstage) is already RED on unmutated code — mutations using it will be reported ERROR (baseline-red), not KILLED/SURVIVOR."
fi
echo ""

# -----------------------------------------------------------------------------
# Main sweep
# -----------------------------------------------------------------------------
KILLED=0
SURVIVED=0
ERRORS=0
SURVIVOR_LIST=""
ERROR_LIST=""

printf '%-4s %-26s %-9s %-7s %s\n' "ID" "FILE" "SUITE" "RESULT" "DESCRIPTION"
printf '%s\n' "----------------------------------------------------------------------------------------------"

for id in $RUN_IDS; do
  file=$(mut_file "$id")
  desc=$(mut_desc "$id")
  suite=$(mut_suite "$id")

  if [ -z "$file" ] || [ -z "$suite" ]; then
    echo "ERROR: unknown mutation id '$id'" >&2
    ERRORS=$((ERRORS + 1))
    ERROR_LIST="$ERROR_LIST\n  [$id] unknown mutation id"
    continue
  fi

  case "$suite" in
    roundtrip) baseline_ok=$BASELINE_ROUNDTRIP_OK ;;
    scenarios) baseline_ok=$BASELINE_SCENARIOS_OK ;;
    extrun) baseline_ok=$BASELINE_EXTRUN_OK ;;
    compare) baseline_ok=$BASELINE_COMPARE_OK ;;
    patchcheck) baseline_ok=$BASELINE_PATCHCHECK_OK ;;
    stagewt) baseline_ok=$BASELINE_STAGEWT_OK ;;
    parity) baseline_ok=$BASELINE_PARITY_OK ;;
    paritysuite) baseline_ok=$BASELINE_PARITYSUITE_OK ;;
    parityreport) baseline_ok=$BASELINE_PARITYREPORT_OK ;;
    reviewstage) baseline_ok=$BASELINE_REVIEWSTAGE_OK ;;
    usage) baseline_ok=$BASELINE_USAGE_OK ;;
    lint) baseline_ok=$BASELINE_LINT_OK ;;
    triagectx) baseline_ok=$BASELINE_TRIAGECTX_OK ;;
    *) baseline_ok=1 ;;
  esac

  if [ "$baseline_ok" -ne 0 ]; then
    printf '[%-2s] %-26s %-9s %-7s %s\n' "$id" "$file" "$suite" "ERROR" "$desc"
    echo "      -> baseline $(suite_file "$suite") is already RED without this mutation; cannot assess."
    ERRORS=$((ERRORS + 1))
    ERROR_LIST="$ERROR_LIST\n  [$id] $desc — baseline suite already RED, cannot assess"
    continue
  fi

  dest="$WORK_ROOT/mut-$id"
  if ! copy_repo "$dest"; then
    printf '[%-2s] %-26s %-9s %-7s %s\n' "$id" "$file" "$suite" "ERROR" "$desc"
    echo "      -> the repo copy is incomplete (see above); harness error, not a kill."
    ERRORS=$((ERRORS + 1))
    ERROR_LIST="$ERROR_LIST\n  [$id] $desc — repo copy failed"
    rm -rf "$dest"
    continue
  fi

  if ! apply_mutation "$id" "$dest"; then
    printf '[%-2s] %-26s %-9s %-7s %s\n' "$id" "$file" "$suite" "ERROR" "$desc"
    echo "      -> mutation anchor not found in $file; harness error, not a kill."
    ERRORS=$((ERRORS + 1))
    ERROR_LIST="$ERROR_LIST\n  [$id] $desc — anchor not found (apply failed)"
    rm -rf "$dest"
    continue
  fi

  if ! verify_mutation "$id" "$dest"; then
    printf '[%-2s] %-26s %-9s %-7s %s\n' "$id" "$file" "$suite" "ERROR" "$desc"
    echo "      -> mutated line did not change as expected; harness error, not a kill."
    ERRORS=$((ERRORS + 1))
    ERROR_LIST="$ERROR_LIST\n  [$id] $desc — mutation applied but verification grep failed"
    rm -rf "$dest"
    continue
  fi

  if run_suite "$dest" "$suite"; then
    # Suite stayed GREEN despite the bug -> untested guard -> SURVIVOR (bad).
    printf '[%-2s] %-26s %-9s %-7s %s\n' "$id" "$file" "$suite" "SURVIVOR" "$desc"
    SURVIVED=$((SURVIVED + 1))
    suggestion=$(mut_suggested_test "$id")
    entry="  [$id] $desc"
    if [ -n "$suggestion" ]; then
      entry="$entry\n      suggested covering test: $suggestion"
    fi
    SURVIVOR_LIST="$SURVIVOR_LIST\n$entry"
  else
    # Suite went RED -> the bug was caught -> KILLED (good).
    printf '[%-2s] %-26s %-9s %-7s %s\n' "$id" "$file" "$suite" "PASS (killed)" "$desc"
    KILLED=$((KILLED + 1))
  fi

  rm -rf "$dest"
done

echo ""
echo "RESULT: $KILLED killed, $SURVIVED survived, $ERRORS errors"

if [ "$SURVIVED" -gt 0 ]; then
  echo ""
  echo "SURVIVORS (untested guards — a bug here would ship silently):"
  printf '%b\n' "$SURVIVOR_LIST"
fi

if [ "$ERRORS" -gt 0 ]; then
  echo ""
  echo "ERRORS (harness could not assess — never counted as a kill):"
  printf '%b\n' "$ERROR_LIST"
fi

if [ "$ERRORS" -gt 0 ]; then
  exit 1
fi
if [ "$STRICT" -eq 1 ] && [ "$SURVIVED" -gt 0 ]; then
  exit 1
fi
exit 0
