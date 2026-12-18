#!/bin/bash
# scripts/parity-report.sh — the parity LEDGER and the tier-change DECISION RULE.
# Single owner of both: the ledger schema (what a bake-off leaves behind), and the
# rule that turns accumulated outcomes into a PROPOSED config/tiers.json change.
# triage-parity.js and inline bake-offs (triage-exec + triage-compare) only
# produce results; the orchestrator ingests them here, then runs `report`.
# It never writes tiers.json — Alex approves every change.
#
# Usage:
#   parity-report.sh ingest-compare --result FILE --repo-name NAME --level L
#                    --source inline|suite --run ID [--task ID] [--applied LABEL]
#                    [--ts ISO] [--ledger F] [--tiers F]
#   parity-report.sh ingest-parity  --result FILE [--run ID] [--ts ISO] [--ledger F] [--tiers F]
#   parity-report.sh ingest-review  --result FILE --repo-name NAME [--resolved FILE]
#                    [--run ID] [--ts ISO] [--ledger F] [--tiers F]
#   parity-report.sh migrate        [--from F] [--ledger F] [--tiers F]
#   parity-report.sh backfill-modelid [--dry-run] [--ledger F] [--tiers F]
#   parity-report.sh void           --run ID --reason TEXT [--ts ISO] [--ledger F] [--tiers F]
#   parity-report.sh report         [--ledger F] [--tiers F] [--json] [--model M] [--since DATE]
#   parity-report.sh history        [--ledger F] [--tiers F] [--json] [--model M] [--since DATE]
#   parity-report.sh rates          [--ledger F] [--tiers F] [--json]
#
# ingest-compare  FILE = a triage-compare return value (JSON). Appends ONE ledger
#                 line for the compare. --level is the level the work was planned
#                 at; --applied names the candidate whose patch was applied. --run
#                 is REQUIRED (the run id is the idempotence key; see Run ids).
# ingest-parity   FILE = a triage-parity return value. Appends one line per GRADED
#                 (task, candidate run), source "suite", level = the task's band's
#                 level (B1 quick, B2 builder, B3 deep, B4 top), run = --run, else
#                 the basename of its outDir.
# Run ids (every ingest): a run id must be globally unique (e.g. carry the session
#                 id) and an id token: letters, digits, . _ : + -, 1-80 characters
#                 (a refusal names the offending characters or the length). Each new line stores runHash = a hash of the canonical result
#                 JSON + the options that shape its lines. Re-ingesting a run whose
#                 lines carry the SAME runHash appends only the observations (run,
#                 task, candidate labels) still missing — a no-op normally, the
#                 recovery after an interrupted multi-line ingest; a run id already
#                 there with a DIFFERENT runHash is refused (exit 2: a collision,
#                 never silently skipped or double-counted); lines written before
#                 runHash existed are skipped as before. The run's time: --ts, else
#                 the result's own top-level ts (the run-time date it carries), else
#                 now — recorded in the line's tsSource: option | result |
#                 inferred-at-ingest (a --ts that disagrees with the result's ts is
#                 refused); every ts is stored as UTC
#                 (YYYY-MM-DDTHH:MM:SSZ; an offset is honored, no zone = UTC, a bare
#                 date = midnight UTC, fractions dropped).
# Lock: every ledger writer (ingest-*, migrate, backfill-modelid) holds ONE lock,
#                 <real ledger>.lock (a mkdir lock with the holder's pid; a lock
#                 whose pid is gone, or that never got a pid within ~5 s, is stale
#                 and taken over — atomically: under the <lock>.takeover mutex, and
#                 only if it is still the same lock dir with the same stale pid, so
#                 two waiters never both take it, nor remove a fresh lock), across its
#                 read-check-append or snapshot-validate-replace. A symlinked ledger is written through to its target (the
#                 link stays). PARITY_LOCK_TRIES (default 300 x 0.1 s) bounds the wait;
#                 still locked => exit 1, nothing written.
# ingest-review   FILE = a triage-compare kind:"review" result. Appends ONE ledger line
#                 (source "inline-review") with per-reviewer precision/recall/n,
#                 recomputed here AFTER applying --resolved (Alex's verdicts for
#                 disputed item ids: {"M3": "real", "M7": "not-real"}; a resolved
#                 item then counts like an agreed one, an unresolved one stays out).
#                 precision = its real items / its adjudicated (real + rejected)
#                 items (n = that denominator), recall = its real items / all real
#                 items; null when the denominator is 0; an unavailable reviewer is
#                 recorded with null scores, never 0; a superseded one (an extension
#                 re-ran it) keeps status superseded, null scores. Run id = --run,
#                 else the result's outDir basename. REVISIONS: an extended result
#                 (it has extendedFrom) or an ingest with --resolved, for a run
#                 already in the ledger, appends a new line with revision = the
#                 highest so far + 1 (the first line is revision 1); `report` reads
#                 only the LATEST revision of each review run. The same content again
#                 is skipped; different content that is neither is refused (Run ids).
# migrate         converts the legacy ~/.agents/evidence/vendor-parity.jsonl (the
#                 default --from) best-effort: a compare line -> one ledger line; a
#                 parity aggregate -> one line per counted pass/fail per band (no
#                 task ids or tokens existed). Idempotent: keyed by run id.
# void            appends ONE marker line {"v":1,"ts","source":"void","run","reason"}
#                 (under the ledger lock; the ledger stays append-only) that makes
#                 report, rates, history and the decision rule ignore EVERY row of
#                 that run (all lines and revisions): for a bad measurement. The run
#                 must already be in the ledger (an unknown id is refused, exit 2);
#                 voiding a run again is a no-op with a notice. The reason is free
#                 text (<= 300 chars), metadata only. `history --json` lists the voided
#                 runs separately ({run, reason, ts, lines}); `report --json` too.
# report          aggregates graded outcomes and applies tuning.rule (below).
#                 Markdown by default, one JSON object with --json. Review lines
#                 (source inline-review) get their OWN section — mean precision /
#                 recall per vendor x model x effort — never mixed into the build
#                 pass rates, and they do not drive tier proposals (yet).
# backfill-modelid gives every ledger candidate/reviewer WITHOUT a modelId key one
#                 (Model ids, below; never "observed": nothing reported it then).
#                 Rewrites the ledger in place under the lock (same dir + mode as
#                 the real file behind any symlink, one rename; refused if the
#                 ledger changed meanwhile). Idempotent: a row that has the
#                 key (even null) is left alone; lines with nothing to fill and
#                 malformed lines stay byte-identical. --dry-run writes nothing.
# history         per level x vendor, EVERY modelId x effort ever graded there (old
#                 versions stay listed): n, passes, rate, Wilson LB/UB, first/last
#                 ts, role (incumbent = current | challenger | null), and the current
#                 incumbent even before it has data. Markdown, or JSON with --json.
# --model M       report/history only: keep rows whose modelId is M, or has M as a
#                 whole token (a family: --model opus = every Opus version).
# --since DATE    report/history only: keep ledger lines with ts >= DATE. Filters
#                 narrow what the rule sees; `rates` never takes them.
# rates           the inline bake-off SAMPLING RATE per level (Rates, below): one
#                 line per level, or with --json {asOf, params, levels: {<level>:
#                 {state, rate, reason}}, rates: {<level>: rate}}. The orchestrator
#                 passes `.rates` verbatim as triage-exec args.bakeoff.rates. Also the
#                 `sampling` field of report --json.
#
# Ledger: JSON lines, default tuning.ledger of the tiers file (~ expanded). Schema
# (v 1), scores and metadata ONLY — never patch contents, briefs, checks or paths
# from the target repo (repoName is a bare name; task/run/labels are id tokens):
#   {"v":1, "ts":"<ISO>", "tsSource":"option|result|inferred-at-ingest", "source":"inline|suite",
#    "run":<id|null>, "repoName":"<name>",
#    "level":"quick|builder|deep|top", "band":<1-4, suite only>, "task":<id|null>,
#    "candidates":[{"label","vendor","model","effort","status","totalTokens","seconds",
#                   "modelId","modelIdSource"}],
#    "applied":<label|null>, "migrated":<"vendor-parity.jsonl", migrated lines only>,
#    "runHash":<hex, Wave 16B+>}
#   Review line (ingest-review; no candidates, so it never enters the build rule):
#   {"v":1, "ts", "source":"inline-review", "run":<id|null>, "repoName",
#    "reviewers":[{"label","vendor","level","model","effort","status":"ok|unavailable|superseded",
#      "precision","recall","n","real","rejected","disputed","findings","totalTokens","seconds",
#      "modelId","modelIdSource"}],
#    "items":<merged items>, "real":<real items>, "disputed":<still disputed>, "resolved":<by Alex>,
#    "revision":<1, 2, ...>, "runHash"}
#   Schema stays v 1: runHash/revision/superseded/tsSource are additive (older lines lack them).
#   status: pass | fail (GRADED) | unavailable | invalid | denied | unresolved |
#   ungraded | skipped | unknown — only pass/fail ever count. A candidate's null
#   model/effort is filled at ingest from the tiers file's levels.<its level>.<vendor>
#   (exactly what ran: agents and ext-run.sh default to that entry).
#
# Model ids (Wave 15; model_id in DEFS is the one resolver): `model` keeps what was
# configured; `modelId` is the concrete version and `modelIdSource` says how it is
# known: pinned (a concrete id was configured for the run: the result carried it),
# inferred-at-ingest (the result carried NO model: the tiers default as it is at
# ingest time was filled in, which a tiers edit since the run makes wrong), observed
# (the runner reported it: a triage-compare candidate with modelFrom "runner", i.e.
# ext-run's vendor/model line), inferred-by-date (a bare alias resolved through the
# tiers file's aliasHistory at the line's UTC date: the last entry with from <=
# date), or both null (no model, or an alias before its first entry). A context
# suffix like [1m] is not a version and is stripped. Lines written before Wave 15
# have no modelId: `report` resolves them the same way at read time, and
# backfill-modelid writes it into them. Schema stays v 1 (both keys optional).
#
# Outcomes (M28: reps are not independent trials): within a group, the graded
# observations of one (run, task) — the reps of one candidate on one task, or the
# same inline run ingested twice — collapse to ONE outcome by majority; a tie
# (e.g. 1 pass + 1 fail) is EXCLUDED (counted in `ties`, never a pass or a fail).
# A line with no run id, or a migrated legacy line, is its own outcome; an inline
# line from before runHash collapses only with an IDENTICAL line of its run id
# (a double ingest), never with a different run that reused the id. n (what
# minN, Wilson and the rule use) is that EFFECTIVE count; `observations` is the
# raw graded count.
#
# Rule (tuning.rule, validated by triage-tiers.sh --bakeoff-json): per level x vendor,
# the incumbent is levels.<level>.<vendor> {model, effort}; every other (model,
# effort) of that vendor at that level whose model is a CURRENT id — one the tiers
# file configures today for that vendor (any levels entry or tuning.challengers
# entry, resolved as of today) — is a challenger, all keyed by CONCRETE id (modelId).
# A superseded version (claude-opus-5 once opus means claude-opus-5-5) or a model
# the tiers file does not name is never a challenger: it shows in `history` only.
# tuning.rejected [{level, vendor, model, effort, until?}] (Alex turned the proposal
# down; until = YYYY-MM-DD, inclusive, UTC; absent = no end): a qualifying rejected
# challenger gets verdict "rejected" instead of "propose", so it is never proposed
# and never holds its level at the explore rate. Cheapness by FAMILY, a whole token
# of the id, so every version ranks: claude haiku < sonnet < opus < fable; codex
# luna < sol < astra; agy flash < pro; then effort low < medium < high < xhigh <
# max. Two versions of one family at one effort are unranked (never proposed): a
# version upgrade is Alex's tiers edit, not a rule outcome. (agy was retired as a
# workflow vendor 2026-09-24: it stays a known vendor here so historical ledger rows
# keep validating. Since Wave 31 it has levels.quick|builder|deep entries for
# `ext-run.sh build --vendor agy`, and since Wave 31b triage-exec plans it, but it stays
# outside the bake-off pool, so it gets no new rows and is never proposed, and `rates`
# ignores it: see PLANNERS.)
#   both n >= minN, else  insufficient-data (with the graded runs still needed)
#   CHEAPER challenger:   propose iff its Wilson 95% lower bound >= incumbent rate - cheaperTolerance
#   PRICIER challenger:   propose iff its rate - incumbent rate >= pricierMargin
#   same cost / no family token: unranked, never proposed
# One proposal per level x vendor: a qualifying pricier challenger first (highest
# rate, then cheapest), else the cheapest qualifying cheaper one.
#
# Rates (tuning.sampleRate = explore, tuning.maintain {rate, maxWidth}), per LEVEL
# (sampling is decided per subtask at its level), from the same groups/proposals:
#   none      no challenger configured at the level (tuning.challengers) -> rate 0
#   unsampleable  challengers are configured, but no inline bake-off can ever run
#             there (mirrors triage-exec bakeoffPick: claude never runs a top bake-off
#             nor challenges at top; a challenger equal to the planned config is
#             dropped), e.g. top with only the codex incumbent as its challenger -> rate 0
#             and the reason says why (instead of explore forever)
#   maintain  iff for EVERY planner vendor (PLANNERS: the vendors an inline bake-off
#             may plan, lint-pinned to triage-exec's BAKEOFF_VENDORS; a vendor outside
#             that pool, agy, counts nowhere here) with a levels.<level> entry or configured
#             challengers there: the incumbent and every configured challenger that
#             inline bake-offs can REACH (a planner with a drawable challenger, or a
#             drawable challenger; the rest are named "not reachable", never gaps) have
#             n >= minN, each Wilson 95% interval (UB - LB) is <= maxWidth, and there
#             is no proposal for that level x vendor -> maintain.rate
#   explore   otherwise, the reason naming every gap -> sampleRate
# (A rejected challenger is no proposal, so it is no gap either.)
# TODAY = the UTC date (PARITY_TODAY=YYYY-MM-DD overrides it, for tests): a tiers
# alias resolves, and tuning.rejected until-dates expire, as of TODAY.
# Counts are keyed by the CURRENT (vendor, modelId, effort) of the tiers file, so a
# model or effort change there starts at n=0 -> explore again (no separate reset),
# and so does an alias that moves (a new aliasHistory entry): old versions keep
# their counts and stay visible in `history`. Only build lines count (review lines
# never do).
#
# Exit codes: 0 ok; 1 ledger write failed (or it changed during a backfill, or it
# stayed locked); 2 usage / invalid input / invalid tiers file / run-id collision
# (nothing written). bash-3.2-safe.
set -uo pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
usage() { echo "parity-report: USAGE: $1" >&2; exit 2; }
check_since() { grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}' <<< "$1" || usage "--since must be an ISO date (YYYY-MM-DD...) (got '$1')"; }
command -v jq >/dev/null 2>&1 || usage "jq is required"

SUB="${1:-}"
[ $# -gt 0 ] && shift
RESULT="" REPO_NAME="" LEVEL="" SOURCE="" TASK="" APPLIED="" RUN="" TS="" LEDGER="" TIERS="" FROM="" RESOLVED="" JSON=0
FMODEL="" FSINCE="" DRY=0 REASON=""
while [ $# -gt 0 ]; do
  case "$1" in
    --json) JSON=1; shift; continue ;;
    --dry-run) DRY=1; shift; continue ;;
    -h|--help) sed -n "2,$(grep -n '^set -uo pipefail' "$0" | cut -d: -f1)p" "$0" | sed '$d'; exit 0 ;;
  esac
  [ $# -ge 2 ] || usage "$1 needs a value"
  case "$1" in
    --result)    RESULT="$2" ;;
    --repo-name) REPO_NAME="$2" ;;
    --level)     LEVEL="$2" ;;
    --source)    SOURCE="$2" ;;
    --task)      TASK="$2" ;;
    --applied)   APPLIED="$2" ;;
    --run)       RUN="$2" ;;
    --ts)        TS="$2" ;;
    --ledger)    LEDGER="$2" ;;
    --tiers)     TIERS="$2" ;;
    --from)      FROM="$2" ;;
    --resolved)  RESOLVED="$2" ;;
    --model)     FMODEL="$2" ;;
    --since)     FSINCE="$2" ;;
    --reason)    REASON="$2" ;;
    *)           usage "unknown argument $1" ;;
  esac
  shift 2
done

# --- tiers + tuning: read through triage-tiers.sh, the one tuning validator ----
if [ -z "$TIERS" ]; then
  if [ -n "${TRIAGE_TIERS:-}" ]; then TIERS="$TRIAGE_TIERS"
  elif [ -f "$SCRIPT_DIR/triage-tiers.json" ]; then TIERS="$SCRIPT_DIR/triage-tiers.json"
  else TIERS="$SCRIPT_DIR/../config/tiers.json"
  fi
fi
[ -f "$TIERS" ] || usage "tiers file not found: $TIERS"
[ -x "$SCRIPT_DIR/triage-tiers.sh" ] || usage "triage-tiers.sh (the tuning validator) is missing next to this script"
CFG=$(TRIAGE_TIERS="$TIERS" "$SCRIPT_DIR/triage-tiers.sh" --bakeoff-json) || usage "the tiers file $TIERS has no valid tuning block (see triage-tiers.sh --bakeoff-json)"

if [ -z "$LEDGER" ]; then
  LEDGER=$(printf '%s' "$CFG" | jq -r '.tuning.ledger')
  case "$LEDGER" in \~/*) LEDGER="$HOME/${LEDGER#\~/}" ;; esac
fi
case "$LEDGER" in /*) ;; *) usage "--ledger must be an absolute path (got '$LEDGER')" ;; esac
# real_path P — P with every symlink of the file itself followed and its directory
# made physical: writers lock and replace THIS file, so a symlinked ledger keeps
# its link (backfill's rename replaces the target, never the link).
real_path() {
  local p="$1" t n=0
  while [ -L "$p" ] && [ "$n" -lt 40 ]; do
    t=$(readlink "$p") || break
    case "$t" in /*) p="$t" ;; *) p="$(dirname "$p")/$t" ;; esac
    n=$((n + 1))
  done
  if [ -d "$(dirname "$p")" ]; then printf '%s/%s\n' "$(cd "$(dirname "$p")" && pwd -P)" "$(basename "$p")"; else printf '%s\n' "$p"; fi
}
REAL_LEDGER=$(real_path "$LEDGER")
# The ledger is appended to; the tiers file must never be that target.
if [ -e "$LEDGER" ] && [ "$REAL_LEDGER" = "$(real_path "$TIERS")" ]; then
  usage "refusing: --ledger is the tiers file"
fi
# aliasHistory (validated above by the same triage-tiers.sh call): resolves a bare
# alias to the concrete id it pointed at on a date. TODAY = the date a tiers entry
# that is still an alias is resolved at (UTC, like every ledger ts); PARITY_TODAY
# overrides it (date-independent tests).
AH=$(jq -c '.aliasHistory // {}' "$TIERS") || usage "could not read aliasHistory from $TIERS"
if [ -n "${PARITY_TODAY:-}" ]; then
  grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' <<< "$PARITY_TODAY" || usage "PARITY_TODAY must be YYYY-MM-DD (got '$PARITY_TODAY')"
  TODAY="$PARITY_TODAY"
else
  TODAY=$(date -u +%Y-%m-%d)
fi
if [ -n "$FMODEL$FSINCE" ]; then
  case "$SUB" in report|history) ;; *) usage "--model/--since filter report and history only" ;; esac
  [ -z "$FMODEL" ] || grep -Eq '^[A-Za-z0-9._+-]{1,80}$' <<< "$FMODEL" || usage "--model must be a model id or family token (got '$FMODEL')"
  [ -z "$FSINCE" ] || check_since "$FSINCE"
fi
[ "$DRY" -eq 0 ] || [ "$SUB" = backfill-modelid ] || usage "--dry-run is a backfill-modelid option"

# --- shared jq definitions (the ONE copy of statuses, orders and defaults) -----
DEFS='
def LEVELS: ["quick","builder","deep","top"];
def VENDORS: ["claude","codex","agy"];
# PLANNERS — the vendors an inline bake-off can PLAN: exactly workflows/triage-exec.js
# BAKEOFF_VENDORS, the bake-off pool (test/lint.sh planner-vendors checks it against that
# owner). `rates` counts only these as planners and gaps, so a vendor with levels entries
# that no bake-off can plan (agy: a triage-exec plan vendor since Wave 31b, outside the
# pool) never holds a level at explore with an n=0 it cannot close.
def PLANNERS: ["claude","codex"];
def EFFORTS: ["low","medium","high","xhigh","max"];
def BAND_LEVEL: {"1":"quick","2":"builder","3":"deep","4":"top"};
# FAMILY_ORDER — cheapness by model FAMILY, matched as a whole token of the id
# (split on - . _ : + @), so every version of a family ranks: claude-opus-5 and
# claude-opus-5-5 are both "opus". An id with no known family token is unranked.
# The SPLIT is not owned here: workflows/triage-exec.js modelTokens owns it (the
# family tokens of the danger floor); id_tokens must split on the same separators, which
# test/lint.sh (family-split) checks against that owner.
def FAMILY_ORDER: {"claude":["haiku","sonnet","opus","fable"],"codex":["luna","sol","astra"],"agy":["flash","pro"]};
def id_base: sub("\\[[^\\]]*\\]$"; "");
def id_tokens: ascii_downcase | [splits("[-._:+@]")];
def family_rank($v): (FAMILY_ORDER[$v] // []) as $o | (if type == "string" then id_tokens else [] end) as $t
  | [range(0; $o | length) as $k | select(($t | index($o[$k])) != null) | $k] | first // -1;
# Model-id resolution — THE one place a configured model becomes a concrete id.
# $ah = the tiers file aliasHistory {vendor: {alias: [{id, from}]}}. A model is an
# alias iff it (minus a context suffix like [1m]) is a key there; it resolves to
# the last entry whose from <= $date (null before the first one). Anything else is
# already a concrete id (suffix stripped: [1m] is a context window, not a version).
def is_alias($ah; $v; $m): ($m | type) == "string" and ((($ah[$v] // {})[$m | id_base]) | type) == "array";
def alias_at($ah; $v; $m; $date): [(($ah[$v] // {})[$m | id_base] // [])[] | select(.from <= $date)] | last | if . == null then null else .id end;
# model_id -> {modelId, modelIdSource}: pinned (a concrete id was configured),
# observed ($obs: the runner reported it), inferred-by-date (an alias resolved by
# $date), or both null (no model, or an alias with no entry yet on $date).
def model_id($ah; $v; $m; $date; $obs):
  if ($m | type) != "string" then {modelId: null, modelIdSource: null}
  elif is_alias($ah; $v; $m) then alias_at($ah; $v; $m; $date) as $id
    | if $id == null then {modelId: null, modelIdSource: null} else {modelId: $id, modelIdSource: "inferred-by-date"} end
  else {modelId: ($m | id_base), modelIdSource: (if $obs then "observed" else "pinned" end)} end;
# current_id — a TIERS entry (incumbent or challenger) as a concrete id today.
def current_id($ah; $v; $m; $today): if is_alias($ah; $v; $m) then (alias_at($ah; $v; $m; $today) // $m) elif ($m | type) == "string" then ($m | id_base) else $m end;
# utc — an ISO date/time as UTC "YYYY-MM-DDTHH:MM:SSZ": an offset is honored, no
# zone means UTC, a bare date is midnight UTC, a fraction is dropped; null when
# the value is not an ISO date/time. THE one ts normalization (ingest and report).
def utc: if type != "string" then null else
  (capture("^(?<y>[0-9]{4})-(?<mo>[0-9]{2})-(?<d>[0-9]{2})(T(?<h>[0-9]{2}):(?<mi>[0-9]{2})(:(?<s>[0-9]{2})(\\.[0-9]+)?)?(Z|(?<sg>[+-])(?<oh>[0-9]{2}):?(?<om>[0-9]{2}))?)?$") // null) as $c
  | if $c == null then null else
      ([($c.y | tonumber), ($c.mo | tonumber) - 1, ($c.d | tonumber), (($c.h // "0") | tonumber), (($c.mi // "0") | tonumber), (($c.s // "0") | tonumber), 0, 0] | mktime) as $e
      | (if $c.sg == null then 0 else (($c.oh | tonumber) * 3600 + ($c.om | tonumber) * 60) * (if $c.sg == "-" then -1 else 1 end) end) as $off
      | ($e - $off) | todate end end;
def date_of: ((utc // (if type == "string" then . else "" end)) | .[0:10]);
def safe: type == "string" and test("^[A-Za-z0-9._:+-]{1,80}$");
# model_ok — a model id token, optionally with a short context suffix (opus[1m]);
# the suffix is not a version (id_base strips it) and is never free text.
def model_ok: type == "string" and test("^[A-Za-z0-9._:+-]{1,80}(\\[[A-Za-z0-9]{1,8}\\])?$");
def GRADED: ["pass","fail"];
def KNOWN: ["unavailable","invalid","denied","unresolved","ungraded","skipped"];
# norm — the ONLY status mapping: pass/fail are graded; every other status keeps
# its own name (or "unknown") and is never a fail.
def norm: (if type == "string" then ascii_downcase else "unknown" end) as $s
  | if $s == "pass" then "pass"
    elif $s == "fail" then "fail"
    else (if (KNOWN | index($s)) != null then $s else "unknown" end) end;
def num_or_null: if type == "number" then . else null end;
# at_ingest($filled) — a row whose model the result did NOT carry was filled from
# the tiers file as it is at INGEST time, which may not be what ran (a tiers edit
# between the run and its ingest): its modelIdSource says so, never "pinned".
def at_ingest($filled): if $filled and .modelId != null then .modelIdSource = "inferred-at-ingest" else . end;
# cand($lvl) — one ledger candidate from a result candidate. The model the result
# carries (what ran, recorded at run time) is used as is; a null model/effort
# defaults to the tiers entry of the level it ran at, flagged inferred-at-ingest;
# modelId/modelIdSource via model_id at the line date $date (observed iff the result
# says modelFrom "runner").
def cand($levels; $ah; $date; $lvl):
  (if (.level | type) == "string" and (.level as $x | LEVELS | index($x)) != null then .level else $lvl end) as $cl
  | ($levels[$cl][.vendor] // {}) as $def
  | (.modelFrom == "runner" and .model != null) as $obs
  | (.model == null) as $filled
  | {label, vendor,
     model: (if .model == null then ($def.model // null) else .model end),
     effort: (if .effort == null then ($def.effort // null) else .effort end),
     status: (.status | norm), totalTokens: (.totalTokens | num_or_null), seconds: (.seconds | num_or_null)}
  | . + model_id($ah; .vendor; .model; $date; $obs)
  | at_ingest($filled);
def cand_ok: (.label | safe) and ((.vendor as $x | VENDORS | index($x)) != null)
  and (.model == null or (.model | model_ok)) and (.effort == null or ((.effort as $x | EFFORTS | index($x)) != null))
  and (.modelId == null or (.modelId | safe));
'

now_ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }
check_ts() {
  grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]+)?)?(Z|[+-][0-9]{2}:?[0-9]{2})?)?$' <<< "$1" ||
    usage "--ts must be an ISO date/time (got '$1')"
}
is_token() { grep -Eq '^[A-Za-z0-9._:+-]{1,80}$' <<< "$1"; }
# token_why VALUE — why VALUE is not an id token (empty when it is one): the refusal
# names the rule it broke, so a caller that built the id (triage-exec's run ids) can
# be fixed from the message alone. The token rule itself stays is_token's.
token_why() {
  local v="$1" bad
  is_token "$v" && return 0
  if [ -z "$v" ]; then echo "it is empty"; return 0; fi
  bad=$(printf '%s' "$v" | LC_ALL=C tr -d 'A-Za-z0-9._:+-' | LC_ALL=C fold -w1 | sort -u | tr -d '\n')
  if [ -n "$bad" ]; then echo "'$v' contains character(s) outside [A-Za-z0-9._:+-]: '$bad'"
  else echo "'$v' is ${#v} characters (the limit is 80)"; fi
}
# need_token FLAG VALUE — usage-refuse unless VALUE is an id token, saying why.
need_token() {
  local why
  why=$(token_why "$2")
  [ -z "$why" ] || usage "$1 must be an id token (letters, digits, . _ : + -, at most 80 characters, never text from the repo): $why"
}
# utc_of TS — TS (already check_ts-valid) normalized by the one jq utc.
utc_of() { jq -rn --arg t "$1" "$DEFS"' $t | utc // empty'; }
# run_ts FILE — sets TS: --ts, else FILE's own top-level ts (the run-time date the
# result carries), else now; always UTC. A --ts that disagrees with the result's own
# ts is refused. TS_SRC says which (the line's tsSource): option | result |
# inferred-at-ingest (neither was given: the ingest time stands in for the run time).
TS_SRC=""
run_ts() {
  local own
  own=$(jq -r 'if (.ts | type) == "string" then .ts else empty end' "$1" 2>/dev/null)
  if [ -n "$own" ]; then
    check_ts "$own"
    own=$(utc_of "$own")
  fi
  if [ -n "$TS" ]; then
    check_ts "$TS"
    TS=$(utc_of "$TS")
    [ -z "$own" ] || [ "$own" = "$TS" ] || usage "--ts $TS disagrees with the result's own ts $own (omit --ts to use the result's)"
    TS_SRC=option
  elif [ -n "$own" ]; then
    TS="$own"; TS_SRC=result
  else
    TS=$(now_ts); TS_SRC=inferred-at-ingest
  fi
  [ -n "$TS" ] || usage "could not normalize the timestamp to UTC"
}
# hash_of — a hex content hash of stdin (sha256 where available; cksum otherwise).
hash_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-32
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -c1-32
  else cksum | tr -s ' ' '-' | cut -d- -f1,2
  fi
}
# run_hash FILE OPTS... — runHash: FILE's canonical JSON (sorted keys, compact)
# plus the ingest options that shape its lines (never --ts: the same run ingested
# at another time is the same run).
run_hash() {
  local f="$1"; shift
  { jq -S -c . "$f" && printf '%s\n' "$@"; } | hash_of
}

# --- the ONE ledger lock (every writer) --------------------------------------
# A mkdir lock dir holding the holder's pid. TAKEOVER of a stale lock (its pid gone,
# or no pid ~5 s after it appeared) is serialized by a second mkdir mutex,
# <lock>.takeover: under it the waiter re-reads the lock and removes it only if it is
# still the SAME lock dir (inode) with the SAME stale pid — so two waiters that both
# saw one stale lock can never both remove it, and a takeover never removes the fresh
# lock another waiter has just made (the race of a bare check-then-rm). The mutex is
# held for microseconds; one older than ~5 s is orphaned (its holder was killed
# inside that window) and is cleared. A holder releases only a lock whose pid is its own.
LOCK_HELD=""
TAKEOVER_WAIT=0
lock_ino() { ls -di "$1" 2>/dev/null | awk '{print $1}'; }
# take_over LOCK PID INO — remove LOCK iff, under the takeover mutex, it is still the
# dir INO whose pid file reads PID (empty = none) and PID (if any) is not running.
# Returns 1 while another waiter holds the mutex (the caller waits and retries).
take_over() {
  local lock="$1" want="$2" ino="$3" m="$1.takeover" got
  if ! mkdir "$m" 2>/dev/null; then
    TAKEOVER_WAIT=$((TAKEOVER_WAIT + 1))
    if [ "$TAKEOVER_WAIT" -ge 50 ]; then rmdir "$m" 2>/dev/null; TAKEOVER_WAIT=0; fi
    return 1
  fi
  TAKEOVER_WAIT=0
  got=$(cat "$lock/pid" 2>/dev/null || true)
  if [ -n "$ino" ] && [ "$(lock_ino "$lock")" = "$ino" ] && [ "$got" = "$want" ]; then
    if [ -z "$want" ] || ! kill -0 "$want" 2>/dev/null; then rm -rf "$lock"; fi
  fi
  rmdir "$m" 2>/dev/null
  return 0
}
lock_ledger() {
  local lock="$REAL_LEDGER.lock" tries=0 nopid=0 nopid_ino="" max="${PARITY_LOCK_TRIES:-300}" pid ino
  case "$max" in ''|*[!0-9]*) usage "PARITY_LOCK_TRIES must be a whole number (got '$max')" ;; esac
  mkdir -p "$(dirname "$REAL_LEDGER")" 2>/dev/null || { echo "parity-report: could not create $(dirname "$REAL_LEDGER")" >&2; exit 1; }
  while ! mkdir "$lock" 2>/dev/null; do
    ino=$(lock_ino "$lock")
    pid=$(cat "$lock/pid" 2>/dev/null || true)
    if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
      # Stale: its holder is gone. Take it over atomically (take_over), then retry.
      nopid=0
      take_over "$lock" "$pid" "$ino" && continue
    elif [ -z "$pid" ] && [ -n "$ino" ]; then
      # A holder killed between its mkdir and its pid write never releases it: the
      # SAME lock dir still pid-less after ~5 s is stale.
      if [ "$ino" = "$nopid_ino" ]; then nopid=$((nopid + 1)); else nopid_ino="$ino"; nopid=1; fi
      if [ "$nopid" -ge 50 ]; then take_over "$lock" "" "$ino" && { nopid=0; continue; }; fi
    else
      nopid=0
    fi
    tries=$((tries + 1))
    if [ "$tries" -ge "$max" ]; then
      echo "parity-report: the ledger is locked by pid ${pid:-?} ($lock) — nothing written; run it again (remove $lock only if no parity-report is running)" >&2
      exit 1
    fi
    sleep 0.1
  done
  printf '%s\n' "$$" > "$lock/pid"
  LOCK_HELD="$lock"
}
# Release only our own lock (a lock taken over meanwhile is someone else's now).
unlock_ledger() {
  if [ -n "$LOCK_HELD" ]; then
    [ "$(cat "$LOCK_HELD/pid" 2>/dev/null)" = "$$" ] && rm -rf "$LOCK_HELD"
    LOCK_HELD=""
  fi
}

append() { # $1 file of JSON lines to append (the caller holds the lock)
  [ -n "$LOCK_HELD" ] || { echo "parity-report: internal: append without the ledger lock" >&2; exit 1; }
  cat "$1" >> "$REAL_LEDGER" || { echo "parity-report: could not append to $LEDGER" >&2; exit 1; }
}
ledger_runs() { # distinct run ids already in the ledger, one per line
  [ -f "$REAL_LEDGER" ] || return 0
  jq -R -r 'fromjson? | .run? // empty | strings' "$REAL_LEDGER" | sort -u
}

# commit_lines MODE FILE REVISABLE — THE idempotence / collision decision, taken
# and applied under the lock. FILE = the new lines of ONE run (same run, same
# runHash). MODE build|review. Prints {action, appended, reason}; exit 2 on a
# collision (nothing written).
COMMIT='
def okey: [.run, (.task // null), ([(.candidates // [])[]? | objects | .label] | join(","))];
($new[0].run) as $run | ($new[0].runHash) as $h
| [$old[] | select($run != null and .run == $run and .source != "void")] as $same
| if $run == null or ($same | length) == 0 then {action: "append", lines: $new, reason: null}
  elif any($same[]; .runHash == $h) then
    if $mode == "review" then {action: "skip", lines: [], reason: "run already in the ledger with the same content"}
    else [$same[] | select(.runHash == $h) | okey] as $have
      | [$new[] | select(okey as $k | any($have[]; . == $k) | not)] as $miss
      | if ($miss | length) == 0 then {action: "skip", lines: [], reason: "run already in the ledger with the same content"}
        else {action: "append", lines: $miss, reason: "completed an interrupted ingest: \($miss | length) missing observation(s) appended"} end
    end
  elif $mode == "review" and $revisable then
    {action: "append", lines: [$new[] | .revision = (([$same[] | .revision // 1] | max) + 1)],
     reason: "new revision of review run \($run) (the earlier revision(s) are superseded in report)"}
  elif all($same[]; .runHash == null) then {action: "skip", lines: [], reason: "run already in the ledger (written before content hashes)"}
  else {action: "refuse", lines: [], reason: "run id \($run) is already in the ledger with DIFFERENT content (runHash \([$same[] | .runHash // empty] | unique | join(",")) vs \($h)) — nothing written; pass a globally unique --run"}
  end'
commit_lines() {
  local mode="$1" file="$2" revisable="${3:-false}"
  lock_ledger
  if [ -f "$REAL_LEDGER" ]; then jq -R -c 'fromjson? | objects' "$REAL_LEDGER" > "$TMP/old" 2>/dev/null || : > "$TMP/old"; else : > "$TMP/old"; fi
  jq -n -c --arg mode "$mode" --argjson revisable "$revisable" --slurpfile new "$file" --slurpfile old "$TMP/old" "$COMMIT" > "$TMP/decision" 2>"$TMP/err" ||
    { unlock_ledger; echo "parity-report: could not check the ledger: $(head -c 300 "$TMP/err")" >&2; exit 1; }
  if [ "$(jq -r .action "$TMP/decision")" = refuse ]; then
    unlock_ledger
    usage "$(jq -r .reason "$TMP/decision")"
  fi
  jq -c '.lines[]' "$TMP/decision" > "$TMP/commit"
  [ -s "$TMP/commit" ] && append "$TMP/commit"
  unlock_ledger
  jq -c '{action, appended: (.lines | length), reason}' "$TMP/decision"
}

TMP=$(mktemp -d) || { echo "parity-report: mktemp failed" >&2; exit 1; }
trap 'unlock_ledger; rm -rf "$TMP"' EXIT

# ---------------------------------------------------------------------------
do_ingest_compare() {
  [ -n "$RESULT" ] && [ -n "$REPO_NAME" ] && [ -n "$LEVEL" ] && [ -n "$SOURCE" ] ||
    usage "ingest-compare needs --result --repo-name --level --source"
  [ -f "$RESULT" ] || usage "--result is not a file: $RESULT"
  grep -Eq '^[A-Za-z0-9._-]{1,64}$' <<< "$REPO_NAME" || usage "--repo-name must be a bare name (letters, digits, . _ -), never a path"
  case "$LEVEL" in quick|builder|deep|top) ;; *) usage "--level must be quick|builder|deep|top" ;; esac
  case "$SOURCE" in inline|suite) ;; *) usage "--source must be inline|suite" ;; esac
  [ -z "$TASK" ] || need_token --task "$TASK"
  [ -n "$RUN" ] || usage "ingest-compare needs --run (a globally unique run id: the idempotence key)"
  need_token --run "$RUN"
  jq -e 'type == "object" and (.candidates | type == "array" and length > 0)' "$RESULT" >/dev/null 2>&1 ||
    usage "--result is not a triage-compare result (no candidates array): $RESULT"
  run_ts "$RESULT"
  local h
  h=$(run_hash "$RESULT" compare "$REPO_NAME" "$LEVEL" "$SOURCE" "$TASK" "$APPLIED")
  jq -c --argjson cfg "$CFG" --argjson ah "$AH" --arg ts "$TS" --arg tsSrc "$TS_SRC" --arg src "$SOURCE" --arg repo "$REPO_NAME" --arg lvl "$LEVEL" \
     --arg task "$TASK" --arg applied "$APPLIED" --arg run "$RUN" --arg h "$h" "$DEFS"'
    [.candidates[] | cand($cfg.levels; $ah; ($ts | date_of); $lvl)] as $c
    | if ($c | all(cand_ok)) | not then error("a candidate has an invalid label/vendor/model/effort")
      elif $applied != "" and ([$c[].label] | index($applied)) == null then error("--applied \($applied) is not a candidate label")
      else {v: 1, ts: $ts, tsSource: $tsSrc, source: $src, run: $run, repoName: $repo, level: $lvl,
            task: (if $task == "" then null else $task end), candidates: $c,
            applied: (if $applied == "" then null else $applied end), runHash: $h} end' "$RESULT" > "$TMP/line" 2>"$TMP/err" ||
    usage "could not ingest $RESULT: $(sed 's/^jq: error[^:]*: //' "$TMP/err" | head -c 300)"
  commit_lines build "$TMP/line" > "$TMP/c" || exit $?
  jq -c --slurpfile c "$TMP/c" '{step:"ingest-compare", ledger:$l, run, lines:$c[0].appended, candidates:(.candidates | length),
     graded:([.candidates[] | select(.status == "pass" or .status == "fail")] | length), tsSource}
     + ([.candidates[] | select(.modelIdSource == "inferred-at-ingest") | .label] as $inf
        | if ($inf | length) > 0 then {inferredModels: $inf} else {} end)
     + (if $c[0].appended == 0 then {skipped: $c[0].reason} elif $c[0].reason != null then {note: $c[0].reason} else {} end)' --arg l "$LEDGER" "$TMP/line"
}

# ---------------------------------------------------------------------------
do_ingest_parity() {
  [ -n "$RESULT" ] || usage "ingest-parity needs --result"
  [ -f "$RESULT" ] || usage "--result is not a file: $RESULT"
  jq -e 'type == "object" and (.tasks | type == "array") and (.ranking | type == "array")' "$RESULT" >/dev/null 2>&1 ||
    usage "--result is not a triage-parity result (needs tasks and ranking): $RESULT"
  run_ts "$RESULT"
  local run="$RUN" h
  if [ -n "$run" ]; then
    need_token --run "$run"
  else
    run=$(jq -r '(.outDir // "") | tostring | sub("/+$"; "") | split("/") | last // ""' "$RESULT")
    is_token "$run" || usage "the parity result's outDir basename is not an id token: $(token_why "$run") (pass --run)"
  fi
  h=$(run_hash "$RESULT" parity)
  jq -c --argjson cfg "$CFG" --argjson ah "$AH" --arg ts "$TS" --arg tsSrc "$TS_SRC" --arg run "$run" --arg h "$h" "$DEFS"'
    (reduce .ranking[] as $r ({}; .[$r.label] = $r)) as $rank
    | .tasks[] as $t
    | (BAND_LEVEL[($t.band | tostring)]) as $lvl
    | select($lvl != null)
    | $t.results[]
    | select(.label != null and $rank[.label] != null)
    | . as $row | $rank[.label] as $rk
    | ({label: ($row.runLabel // $row.label), vendor: ($row.vendor // $rk.vendor), level: $rk.level,
        model: ($row.model // $rk.model), modelFrom: (if $row.model != null then $row.modelFrom else null end),
        effort: $rk.effort, status: $row.status,
        totalTokens: $row.totalTokens, seconds: $row.seconds} | cand($cfg.levels; $ah; ($ts | date_of); $rk.level)) as $c
    | select(GRADED | index($c.status) != null)
    | if ($c | cand_ok) | not then error("candidate \($row.label) has an invalid label/vendor/model/effort")
      else {v: 1, ts: $ts, tsSource: $tsSrc, source: "suite", run: $run, repoName: "parity-suite", level: $lvl, band: $t.band,
            task: (if ($t.id | safe) then $t.id else null end), candidates: [$c], applied: null, runHash: $h} end' "$RESULT" > "$TMP/lines" 2>"$TMP/err" ||
    usage "could not ingest $RESULT: $(sed 's/^jq: error[^:]*: //' "$TMP/err" | head -c 300)"
  if [ ! -s "$TMP/lines" ]; then
    jq -nc --arg l "$LEDGER" --arg r "$run" '{step:"ingest-parity", ledger:$l, run:$r, lines:0, graded:0}'
    return 0
  fi
  commit_lines build "$TMP/lines" > "$TMP/c" || exit $?
  jq -c --arg l "$LEDGER" --arg r "$run" --arg s "$TS_SRC" --argjson n "$(wc -l < "$TMP/lines" | tr -d ' ')" \
    '{step:"ingest-parity", ledger:$l, run:$r, lines:.appended, graded:$n, tsSource:$s}
     + (if .appended == 0 then {skipped: .reason} elif .reason != null then {note: .reason} else {} end)' "$TMP/c"
}

# ---------------------------------------------------------------------------
do_ingest_review() {
  [ -n "$RESULT" ] && [ -n "$REPO_NAME" ] || usage "ingest-review needs --result --repo-name"
  [ -f "$RESULT" ] || usage "--result is not a file: $RESULT"
  grep -Eq '^[A-Za-z0-9._-]{1,64}$' <<< "$REPO_NAME" || usage "--repo-name must be a bare name (letters, digits, . _ -), never a path"
  [ -z "$RUN" ] || need_token --run "$RUN"
  jq -e 'type == "object" and .kind == "review" and (.reviewers | type == "array" and length > 0) and (.items | type == "array")' "$RESULT" >/dev/null 2>&1 ||
    usage "--result is not a triage-compare review result (kind \"review\" with reviewers and items): $RESULT"
  run_ts "$RESULT"
  local res='{}'
  if [ -n "$RESOLVED" ]; then
    [ -f "$RESOLVED" ] || usage "--resolved is not a file: $RESOLVED"
    jq -e 'type == "object" and all(.[]; . == "real" or . == "not-real")' "$RESOLVED" >/dev/null 2>&1 ||
      usage "--resolved must be a JSON object {\"<disputed item id>\": \"real\" | \"not-real\"}"
    res=$(jq -c . "$RESOLVED")
    local bad
    bad=$(jq -r --argjson r "$res" '[.items[] | select(.verdict == "disputed") | .id] as $d | [$r | keys[] | select(. as $k | $d | index($k) | not)] | join(", ")' "$RESULT")
    [ -z "$bad" ] || usage "--resolved names id(s) that are not disputed items of this review: $bad"
  fi
  local run="$RUN"
  if [ -z "$run" ]; then
    run=$(jq -r '(.outDir // "") | tostring | sub("/+$"; "") | split("/") | last // ""' "$RESULT")
    is_token "$run" || run=""
  fi
  local h revisable=false
  h=$(run_hash "$RESULT" review "$REPO_NAME" "$res")
  # An extension (extendedFrom) or Alex's --resolved verdicts may revise a run.
  if [ -n "$RESOLVED" ] || jq -e '.extendedFrom | type == "object"' "$RESULT" >/dev/null 2>&1; then revisable=true; fi
  jq -c --argjson cfg "$CFG" --argjson ah "$AH" --argjson res "$res" --arg ts "$TS" --arg tsSrc "$TS_SRC" --arg run "$run" --arg repo "$REPO_NAME" --arg h "$h" "$DEFS"'
    ([.items[] | if .verdict == "disputed" and $res[.id] != null
                 then .verdict = (if $res[.id] == "real" then "real" else "rejected" end) | .resolved = true else . end]) as $items
    | ([$items[] | select(.verdict == "real")] | length) as $allReal
    | [.reviewers[] | . as $r
        | ($cfg.levels[$r.level // ""][$r.vendor] // {}) as $def
        | {label, vendor, level: (if (LEVELS | index($r.level)) != null then $r.level else null end),
           model: (if $r.model == null then ($def.model // null) else $r.model end),
           effort: (if $r.effort == null then ($def.effort // null) else $r.effort end),
           status: (if $r.status == "ok" or $r.status == "superseded" then $r.status else "unavailable" end),
           totalTokens: ($r.tokens | num_or_null), seconds: ($r.seconds | num_or_null)}
        | . + model_id($ah; .vendor; .model; ($ts | date_of); false)
        | at_ingest($r.model == null)
        | if .status != "ok" then . + {precision: null, recall: null, n: 0, real: null, rejected: null, disputed: null, findings: null}
          else ([$items[] | select((.foundBy // []) | index($r.label))]) as $mine
            | ([$mine[] | select(.verdict == "real")] | length) as $real
            | ([$mine[] | select(.verdict == "rejected")] | length) as $rej
            | . + {precision: (if ($real + $rej) == 0 then null else $real / ($real + $rej) end),
                   recall: (if $allReal == 0 then null else $real / $allReal end),
                   n: ($real + $rej), real: $real, rejected: $rej,
                   disputed: ([$mine[] | select(.verdict == "disputed")] | length),
                   findings: ($r.findings | num_or_null)} end] as $revs
    | if ($revs | all(cand_ok)) | not then error("a reviewer has an invalid label/vendor/model/effort")
      else {v: 1, ts: $ts, tsSource: $tsSrc, source: "inline-review", run: (if $run == "" then null else $run end), repoName: $repo,
            reviewers: $revs, items: ($items | length), real: $allReal,
            disputed: ([$items[] | select(.verdict == "disputed")] | length),
            resolved: ([$items[] | select(.resolved == true)] | length), revision: 1, runHash: $h} end' "$RESULT" > "$TMP/line" 2>"$TMP/err" ||
    usage "could not ingest $RESULT: $(sed 's/^jq: error[^:]*: //' "$TMP/err" | head -c 300)"
  commit_lines review "$TMP/line" "$revisable" > "$TMP/c" || exit $?
  # The line as committed (a revision number may have been set).
  jq -c '.lines[0] // empty' "$TMP/decision" > "$TMP/committed"
  [ -s "$TMP/committed" ] || cp "$TMP/line" "$TMP/committed"
  jq -c --arg l "$LEDGER" --slurpfile c "$TMP/c" '{step:"ingest-review", ledger:$l, run, revision, tsSource, lines:$c[0].appended, reviewers:(.reviewers | length),
     scored:([.reviewers[] | select(.precision != null)] | length), disputed, resolved}
     + (if $c[0].appended == 0 then {skipped: $c[0].reason} elif $c[0].reason != null then {note: $c[0].reason} else {} end)' "$TMP/committed"
}

# ---------------------------------------------------------------------------
do_migrate() {
  [ -n "$FROM" ] || FROM="$HOME/.agents/evidence/vendor-parity.jsonl"
  [ -f "$FROM" ] || usage "--from is not a file: $FROM"
  lock_ledger   # held across the run-id read and the append (released on exit)
  ledger_runs > "$TMP/runs"
  # Each legacy line -> its run id, then its ledger lines. Legacy labels are
  # <vendor>-<model token>-<effort> (parity) or <vendor>-<level> (compare).
  jq -R -c --argjson cfg "$CFG" --argjson ah "$AH" --slurpfile have <(jq -R -s 'split("\n") | map(select(length > 0))' "$TMP/runs") "$DEFS"'
    def vendor_of: split("-")[0];
    def resolve_model($v; $tok): [$cfg.levels[][$v]? | objects | .model | strings | select(contains($tok))] | first // $tok;
    def ts_of: (.date // "1970-01-01") + "T00:00:00Z";
    fromjson? | select(type == "object")
    | . as $l
    | (if .run then "legacy:" + (.run | tostring) else "legacy:" + (.date // "?") + ":" + (.repo // "?") + ":" + (.level // "?") end) as $run
    | select(($have[0] | index($run)) == null)
    | if (.candidates | type) != "array" then empty
      elif .bands then
        .candidates[] as $c
        | ($c.label | tostring | split("-")) as $p
        | ($p[0]) as $v | select((VENDORS | index($v)) != null)
        | ($c | to_entries[] | select(.key | test("^b[1-4]$"))) as $b
        | (BAND_LEVEL[$b.key[1:]]) as $lvl
        | ((if ($p | length) > 1 then resolve_model($v; $p[1]) else null end)) as $m
        | ((if ($p | length) > 2 and (EFFORTS | index($p[2])) != null then $p[2] else null end)) as $e
        | ({label: $c.label, vendor: $v, level: $lvl, model: $m, effort: $e, status: null, totalTokens: null, seconds: null}) as $base
        | ([range(0; ($b.value.pass // 0)) | "pass"] + [range(0; ($b.value.fail // 0)) | "fail"])[] as $st
        | {v: 1, ts: ($l | ts_of), source: "suite", run: $run, repoName: "parity-suite", level: $lvl, band: ($b.key[1:] | tonumber),
           task: null, candidates: [($base | .status = $st | cand($cfg.levels; $ah; ($l | ts_of | date_of); $lvl))], applied: null, migrated: "vendor-parity.jsonl"}
      else
        {v: 1, ts: ($l | ts_of), source: "inline", run: $run,
         repoName: ((.repo // "unknown") | tostring | gsub("[^A-Za-z0-9._-]"; "_")),
         level: .level, task: null,
         candidates: [.candidates[] | (.label | tostring | split("-")) as $p
           | {label, vendor: $p[0], level: (if ($p | length) > 1 and (LEVELS | index($p[1])) != null then $p[1] else $l.level end),
              model, effort, status, totalTokens, seconds} | cand($cfg.levels; $ah; ($l | ts_of | date_of); $l.level)],
         applied: null, migrated: "vendor-parity.jsonl"}
      end' "$FROM" > "$TMP/lines" 2>"$TMP/err" || usage "could not migrate $FROM: $(head -c 300 "$TMP/err")"
  if jq -e -s 'any(.[]; (.candidates | all(.label != null and (.vendor as $v | ["claude","codex","agy"] | index($v)) != null)) | not)' "$TMP/lines" >/dev/null 2>&1; then
    usage "a legacy line has a candidate with no recognisable vendor — nothing written"
  fi
  local legacy migrated nlines
  legacy=$(jq -R -c 'fromjson? | select(type == "object")' "$FROM" | wc -l | tr -d ' ')
  migrated=$(jq -r '.run' "$TMP/lines" | sort -u | grep -c . || true)
  nlines=$(wc -l < "$TMP/lines" | tr -d ' ')
  [ -s "$TMP/lines" ] && append "$TMP/lines"
  unlock_ledger
  jq -nc --arg l "$LEDGER" --arg f "$FROM" --argjson legacy "$legacy" --argjson m "$migrated" --argjson n "$nlines" \
    '{step:"migrate", from:$f, ledger:$l, legacyLines:$legacy, migrated:$m, skipped:($legacy - $m), lines:$n}'
}

# ---------------------------------------------------------------------------
# backfill-modelid — give every ledger candidate/reviewer that has no modelId key
# one, via model_id at its line date (never observed: nothing reported it then).
# Idempotent (a row with the key, even null, is left alone); lines with nothing
# to fill, and malformed lines, are kept byte-identical; line order is kept.
do_backfill() {
  [ -f "$REAL_LEDGER" ] || usage "the ledger does not exist: $LEDGER"
  local before
  # The lock is held from the snapshot to the replace (released on exit); the
  # checksum still guards against a writer that does not take it.
  [ "$DRY" -eq 1 ] || lock_ledger
  before=$(cksum < "$REAL_LEDGER")
  jq -R -c --argjson ah "$AH" "$DEFS"'
    . as $raw
    | (try fromjson catch null) as $o
    | def unfilled: type == "object" and (has("modelId") | not);
      if ($o | type) != "object" then {line: $raw, filled: []}
      else ($o.ts | date_of) as $d
        | [($o.candidates, $o.reviewers) | arrays | .[] | select(unfilled)
           | model_id($ah; .vendor; .model; $d; false) | .modelIdSource // "unresolved"] as $filled
        | if ($filled | length) == 0 then {line: $raw, filled: []}
          else {line: ($o | with_entries(if (.key == "candidates" or .key == "reviewers") and (.value | type) == "array"
                  then .value |= map(if unfilled then . + model_id($ah; .vendor; .model; $d; false) else . end)
                  else . end) | tojson), filled: $filled} end
      end' "$REAL_LEDGER" > "$TMP/bf" 2>"$TMP/err" || usage "could not read the ledger $LEDGER: $(head -c 300 "$TMP/err")"
  jq -r '.line' "$TMP/bf" > "$TMP/new"
  local summary
  summary=$(jq -s -c --arg l "$LEDGER" --argjson dry "$DRY" '
    {step: "backfill-modelid", ledger: $l, dryRun: ($dry == 1), lines: length,
     updatedLines: ([.[] | select(.filled | length > 0)] | length),
     filled: ([.[].filled[]] | group_by(.) | map({key: .[0], value: length}) | from_entries)}' "$TMP/bf")
  if [ "$DRY" -eq 0 ] && [ "$(printf '%s' "$summary" | jq .updatedLines)" -gt 0 ]; then
    [ "$(cksum < "$REAL_LEDGER")" = "$before" ] || { echo "parity-report: $LEDGER changed during the backfill — nothing written, run it again" >&2; exit 1; }
    # Same directory, same mode (cp -p) as the REAL file, then one rename over it: a
    # reader never sees half a ledger, and a symlinked ledger keeps its link.
    cp -p "$REAL_LEDGER" "$REAL_LEDGER.backfill.$$" && cat "$TMP/new" > "$REAL_LEDGER.backfill.$$" && mv "$REAL_LEDGER.backfill.$$" "$REAL_LEDGER" ||
      { rm -f "$REAL_LEDGER.backfill.$$"; echo "parity-report: could not rewrite $LEDGER" >&2; exit 1; }
  fi
  unlock_ledger
  printf '%s\n' "$summary"
}

# ---------------------------------------------------------------------------
# void — append a marker that excludes a whole run from every aggregate. The
# known-run check, the already-voided check and the append are ONE locked step.
do_void() {
  [ -n "$RUN" ] && [ -n "$REASON" ] || usage "void needs --run and --reason"
  [ -f "$REAL_LEDGER" ] || usage "the ledger does not exist: $LEDGER"
  [ "${#REASON}" -le 300 ] || usage "--reason is at most 300 characters (got ${#REASON})"
  LC_ALL=C grep -q '[[:cntrl:]]' <<< "$REASON" && usage "--reason must be one line of plain text"
  lock_ledger
  jq -R -c 'fromjson? | objects' "$REAL_LEDGER" > "$TMP/old" 2>/dev/null || : > "$TMP/old"
  if jq -e -s --arg r "$RUN" 'any(.[]; .source == "void" and (.run | tostring) == $r)' "$TMP/old" >/dev/null; then
    unlock_ledger
    echo "parity-report: run $RUN is already voided — nothing written" >&2
    jq -nc --arg l "$LEDGER" --arg r "$RUN" '{step:"void", ledger:$l, run:$r, appended:0, reason:"already voided"}'
    return 0
  fi
  if ! jq -e -s --arg r "$RUN" 'any(.[]; .source != "void" and .run != null and (.run | tostring) == $r)' "$TMP/old" >/dev/null; then
    unlock_ledger
    usage "run $RUN is not in the ledger $LEDGER — nothing voided"
  fi
  jq -nc --arg ts "${TS:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}" --arg r "$RUN" --arg why "$REASON" \
    '{v:1, ts:$ts, source:"void", run:$r, reason:$why}' > "$TMP/void"
  append "$TMP/void"
  unlock_ledger
  jq -c --arg l "$LEDGER" '{step:"void", ledger:$l, run, appended:1, reason}' "$TMP/void"
}

# ---------------------------------------------------------------------------
# report — aggregation + THE decision rule (+ the history view).
REPORT='
# wilsonBound — the Wilson 95% score interval: $sgn -1 = lower, +1 = upper bound.
def wilsonBound($s; $n; $sgn): if $n == 0 then null else
  (1.959963984540054) as $z | ($s / $n) as $p
  | (($p + $z * $z / (2 * $n) + $sgn * $z * (($p * (1 - $p) / $n + $z * $z / (4 * $n * $n)) | sqrt)) / (1 + $z * $z / $n))
  | if . < 0 then 0 elif . > 1 then 1 else . end end;
def wilson($s; $n): wilsonBound($s; $n; -1);
def wilsonUB($s; $n): wilsonBound($s; $n; 1);
def mean: if length == 0 then null else add / length end;
def cheap_key($v; $m; $e):
  [($m | family_rank($v)), (if $e == null then -1 else (EFFORTS | index($e) // -1) end)];
# direction — cheapness of challenger $c against incumbent $i (same vendor).
def direction($c; $i):
  cheap_key($c.vendor; $c.modelId; $c.effort) as $kc | cheap_key($i.vendor; $i.modelId; $i.effort) as $ki
  | if $kc[0] < 0 or $ki[0] < 0 then "unranked"
    elif $kc < $ki then "cheaper" elif $kc > $ki then "pricier" else "unranked" end;
def need($n): if $n >= $minN then 0 else $minN - $n end;
# rid — a ledger row'"'"'s concrete id: its own modelId, else resolved now from its
# model at the line date (old lines), else the configured model itself.
def rid($d): if (.modelId | type) == "string" then .modelId
  else (model_id($ah; .vendor; .model; $d; false).modelId // .model) end;
def keep_model: $fModel == "" or . == $fModel or ((. // "") | id_tokens | index($fModel | ascii_downcase)) != null;
def keep_ts: $fSince == "" or ((utc // (. // "" | tostring))) >= $fSince;
# outcome — the ONE collapse of a unit'"'"'s graded observations (the reps of one
# candidate on one (run, task)): majority pass/fail, a tie is "tie" (excluded).
def outcome: ([.[] | select(.status == "pass")] | length) as $p | (length - $p) as $f
  | if $p > $f then "pass" elif $f > $p then "fail" else "tie" end;

($lines | map(fromjson? | select(type == "object"))) as $objs0
# VOID markers (parity-report.sh void): every row of a voided run is dropped before
# anything else sees it; the markers themselves are neither rows nor malformed.
| ($objs0 | map(select(.source == "void" and (.run | type) != "null"))) as $voidMarks
| ([$voidMarks[] | .run | tostring] | unique) as $voidRuns
| ($objs0 | map(select(.source != "void" and (.run | type) != "null" and ((.run | tostring) as $r | $voidRuns | index($r) != null)))) as $voidRows
| ($objs0 | map(select(.source != "void" and ((.run | type) == "null" or ((.run | tostring) as $r | $voidRuns | index($r) == null))))) as $objs
| ([$voidRuns[] as $r | ([$voidMarks[] | select((.run | tostring) == $r)] | first) as $m
    | {run: $r, reason: ($m.reason // null), ts: ($m.ts // null), lines: ([$voidRows[] | select((.run | tostring) == $r)] | length)}]) as $voided
| ($objs | map(select((.candidates | type) == "array" and .source != "inline-review"))) as $ok
# Review lines are their own section: never a build row, never a proposal input.
| ($objs | map(select(.source == "inline-review" and (.reviewers | type) == "array"))) as $rvAll
# Only the LATEST revision of each review run counts (a --resolved or extended
# re-ingest supersedes the earlier line(s)); a review line with no run id stands alone.
| ([$rvAll | to_entries[] | .value + {_i: .key}]) as $rvi
| ([$rvi[] | select(.run == null)] + ([$rvi[] | select(.run != null)] | group_by(.run) | map(max_by([(.revision // 1), ._i]))) | sort_by(._i) | map(del(._i))) as $rv
| ($lines | length) as $total
| [$ok | to_entries[] | .key as $li | .value as $l | select($l.ts | keep_ts) | $l.candidates[] | select(type == "object")
   | {level: $l.level, vendor, model, modelId: rid($l.ts | date_of), effort, status: (.status | norm),
      totalTokens: (.totalTokens | num_or_null), seconds: (.seconds | num_or_null), ts: ($l.ts | utc // $l.ts),
      unit: (if $l.run == null or $l.migrated != null then "line:\($li)"
             elif $l.runHash == null and $l.source == "inline" then "run:\($l.run | tostring)|\($l.task // "" | tostring)|\($l.candidates | tojson)"
             else "run:\($l.run | tostring)|\($l.task // "" | tostring)" end)}
   | select(.modelId | keep_model)] as $rows
# Incumbents and configured challengers, as concrete ids (a tiers alias resolves as of today).
| [ $levels | to_entries[] | .key as $L | .value | to_entries[] | select(.value | type == "object")
    | {level: $L, vendor: .key, modelId: current_id($ah; .key; (.value.model // null); $today), effort: (.value.effort // null)} ] as $incs
| [ ($challengers // {}) | to_entries[] | .key as $L | .value | to_entries[] | .key as $V | .value[]?
    | {level: $L, vendor: $V, modelId: current_id($ah; $V; .model; $today), effort} ] as $chcfg
# CURRENT ids per vendor: every model the tiers file configures today (M26: an older
# version or an unconfigured model is never a challenger, only history).
| ([$incs[], $chcfg[] | {vendor, modelId}] | unique) as $current
# tuning.rejected, resolved to current ids; an entry past its until date is dropped.
| [ ($rejected // [])[] | select(.until == null or .until >= $today)
    | {level, vendor, modelId: current_id($ah; .vendor; .model; $today), effort, until: (.until // null)} ] as $rej
| def role($g): if any($incs[]; .level == $g.level and .vendor == $g.vendor and .modelId == $g.modelId and .effort == $g.effort) then "incumbent"
    elif any($chcfg[]; .level == $g.level and .vendor == $g.vendor and .modelId == $g.modelId and .effort == $g.effort) then "challenger"
    else null end;
  [$rows | group_by([.level, .vendor, .modelId, .effort])[]
   | . as $g | ([$g[] | select(.status as $x | GRADED | index($x) != null)]) as $gr
   | ([$gr | group_by(.unit)[] | outcome]) as $units
   | ([$units[] | select(. != "tie")] | length) as $n | ([$units[] | select(. == "pass")] | length) as $s
   | {level: $g[0].level, vendor: $g[0].vendor, modelId: $g[0].modelId, effort: $g[0].effort,
      models: ([$g[] | .model] | unique),
      n: $n, passes: $s, rate: (if $n == 0 then null else $s / $n end), wilsonLB: wilson($s; $n), wilsonUB: wilsonUB($s; $n),
      observations: ($gr | length), ties: ([$units[] | select(. == "tie")] | length),
      excluded: (($g | length) - ($gr | length)),
      meanTokens: ([$g[] | .totalTokens | numbers] | mean), meanSeconds: ([$g[] | .seconds | numbers] | mean),
      firstTs: ([$g[] | .ts | strings] | min), lastTs: ([$g[] | .ts | strings] | max)}
   | .role = role(.)] as $groups
| [ $incs[] as $i
    | ([$groups[] | select(.level == $i.level and .vendor == $i.vendor and .modelId == $i.modelId and .effort == $i.effort)] | first
       // {level: $i.level, vendor: $i.vendor, modelId: $i.modelId, effort: $i.effort, n: 0, passes: 0, rate: null, wilsonLB: null}) as $inc
    | $groups[] | select(.level == $i.level and .vendor == $i.vendor and ((.modelId == $i.modelId and .effort == $i.effort) | not))
    | select(. as $g | any($current[]; .vendor == $g.vendor and .modelId == $g.modelId))
    | . as $ch | direction($ch; $inc) as $dir
    | need($inc.n) as $ni | need($ch.n) as $nc
    | {level: $i.level, vendor: $i.vendor, incumbent: $inc, challenger: $ch, direction: $dir, needIncumbent: $ni, needChallenger: $nc}
    | if $dir == "unranked" then .verdict = "unranked" | .why = "cheapness unknown or equal (no family token, or same family and effort) — never proposed"
      elif $ni > 0 or $nc > 0 then .verdict = "insufficient-data"
        | .why = "insufficient data: needs \($ni) more graded run(s) of the incumbent and \($nc) of the challenger (minN \($minN))"
      elif $dir == "cheaper" then
        (if $ch.wilsonLB >= $inc.rate - $tol - 1e-12 then .verdict = "propose" else .verdict = "keep" end)
        | .why = "cheaper: Wilson LB \($ch.wilsonLB * 1000 | round / 1000) vs incumbent rate \($inc.rate * 1000 | round / 1000) - \($tol)"
      else
        (if $ch.rate - $inc.rate >= $margin - 1e-12 then .verdict = "propose" else .verdict = "keep" end)
        | .why = "pricier: rate \($ch.rate * 1000 | round / 1000) - incumbent \($inc.rate * 1000 | round / 1000) vs margin \($margin)"
      end
    | ([$rej[] | select(.level == $i.level and .vendor == $i.vendor and .modelId == $ch.modelId and .effort == $ch.effort)] | first) as $r
    | if .verdict == "propose" and $r != null
      then .verdict = "rejected" | .why = "rejected by Alex (tuning.rejected\(if $r.until then ", until \($r.until)" else "" end)); would propose: \(.why)"
      else . end ] as $decisions
| [ $decisions | map(select(.verdict == "propose")) | group_by([.level, .vendor])[]
    | (map(select(.direction == "pricier")) | sort_by([-(.challenger.rate), cheap_key(.challenger.vendor; .challenger.modelId; .challenger.effort)]) | first) as $up
    | (map(select(.direction == "cheaper")) | sort_by([cheap_key(.challenger.vendor; .challenger.modelId; .challenger.effort), -(.challenger.wilsonLB)]) | first) as $down
    | ($up // $down)
    | {level, vendor, direction, from: {model: .incumbent.modelId, effort: .incumbent.effort}, to: {model: .challenger.modelId, effort: .challenger.effort},
       incumbent: {n: .incumbent.n, rate: .incumbent.rate}, challenger: {n: .challenger.n, rate: .challenger.rate, wilsonLB: .challenger.wilsonLB}, why} ] as $proposals
# Sampling rate per level (header: Rates) — from the same groups and proposals.
# REACHABILITY mirrors triage-exec bakeoffPick(): a claude subtask at top is never a
# bake-off (Fable runs only through runFable()) and claude is never a challenger at
# top; a challenger equal to the planned (vendor, model, effort) is dropped. So a
# config gets inline data only as a PLANNER (an incumbent with at least one other
# drawable challenger) or as a CHALLENGER (drawable against some planner). A config
# that can never get inline data is no gap (it would hold its level at explore
# forever); a level with nothing reachable is "unsampleable" at rate 0.
| [ LEVELS[] as $L
    | ($challengers[$L] // {}) as $chL
    | if ([$chL[]? | arrays | length] | add // 0) == 0
      then {key: $L, value: {state: "none", rate: 0, reason: "no challenger configured at \($L)"}}
      else
        # Only PLANNERS vendors (triage-exec BAKEOFF_VENDORS) plan or hold a gap: agy
        # subtasks are never sampled, so no inline bake-off ever plans agy.
        ([(($levels[$L] // {}) | to_entries[] | select(.value | type == "object") | .key), ($chL | keys[])] | unique
          | map(select(. as $v | (PLANNERS | index($v)) != null))) as $vs
        | [ ($levels[$L] // {}) | to_entries[] | select((.value | type) == "object" and (.value.model | type) == "string")
            | select(.key != "claude" or $L != "top")
            | select(.key as $v | (PLANNERS | index($v)) != null)
            | {vendor: .key, model: .value.model, effort: (.value.effort // null)} ] as $planners
        | [ $chL | to_entries[] | .key as $W | select($W != "claude" or $L != "top") | .value[]? | objects
            | {vendor: $W, model, effort: (.effort // null)} ] as $draws
        | ([ ($planners[] as $p | select(any($draws[]; . != $p)) | $p),
             ($draws[] as $c | select(any($planners[]; . != $c)) | $c) ]
           | map({vendor, modelId: current_id($ah; .vendor; .model; $today), effort}) | unique) as $reach
        | ([ $vs[] as $V
             | ([($incs[] | select(.level == $L and .vendor == $V) | {vendor, modelId, effort}),
                 ($chcfg[] | select(.level == $L and .vendor == $V) | {vendor, modelId, effort})] | unique)[]
             | select(. as $c | ($reach | index([$c])) == null)
             | "\(.vendor) \(.modelId)@\(.effort)" ] | unique) as $unreach
        | ("not reachable by inline bake-offs (suite runs only): " + ($unreach | join(", "))) as $unreachWhy
        | if ($reach | length) == 0
          then {key: $L, value: {state: "unsampleable", rate: 0,
                reason: ("no inline bake-off can run at \($L): no planned vendor there has a challenger other than itself"
                  + (if $L == "top" then " (claude never runs a top bake-off: Fable spawns only via runFable(), and is never a top challenger)" else "" end)
                  + "; " + $unreachWhy)}}
          else
        [ $vs[] as $V
            | ([($incs[] | select(.level == $L and .vendor == $V) | {modelId, effort}),
                ($chcfg[] | select(.level == $L and .vendor == $V) | {modelId, effort})] | unique) as $cfgs
            | (($cfgs[] | . as $c
                 | select(($reach | index([{vendor: $V, modelId: $c.modelId, effort: $c.effort}])) != null)
                 | ([$groups[] | select(.level == $L and .vendor == $V and .modelId == $c.modelId and .effort == $c.effort)] | first
                    // {n: 0, wilsonLB: null, wilsonUB: null}) as $g
                 | "\($V) \($c.modelId)@\($c.effort)" as $who
                 | if $g.n < $minN then "\($who) n=\($g.n) < \($minN)"
                   elif ($g.wilsonUB - $g.wilsonLB) > $maxWidth + 1e-12 then "\($who) CI width \(($g.wilsonUB - $g.wilsonLB) * 1000 | round / 1000) > \($maxWidth)"
                   else empty end),
               ($proposals[] | select(.level == $L and .vendor == $V)
                 | "proposal pending for \($L)/\($V): \(.from.model)@\(.from.effort) -> \(.to.model)@\(.to.effort)")) ] as $gaps
        | (if ($unreach | length) > 0 then " — " + $unreachWhy else "" end) as $note
        | if ($gaps | length) == 0
          then {key: $L, value: {state: "maintain", rate: $maintainRate,
                reason: ("settled: every incumbent and challenger at n >= \($minN), Wilson 95% CI width <= \($maxWidth), no proposal" + $note)}}
          else {key: $L, value: {state: "explore", rate: $exploreRate, reason: (($gaps | join("; ")) + $note)}} end
          end
      end ] | from_entries as $rateLevels
# History — per level x vendor, every modelId x effort ever graded there (old
# versions included), with the current incumbent named even before it has data.
| [ ([$groups[] | {level, vendor}] + [$incs[] | {level, vendor}]) | unique[] as $lv
    | ([$incs[] | select(.level == $lv.level and .vendor == $lv.vendor)] | first) as $cur
    | ([$groups[] | select(.level == $lv.level and .vendor == $lv.vendor)]) as $ents
    | select(($ents | length) > 0 or ($fModel == "" and $fSince == ""))
    | {level: $lv.level, vendor: $lv.vendor,
       current: (if $cur == null then null else {modelId: $cur.modelId, effort: $cur.effort,
                 seen: any($ents[]; .modelId == $cur.modelId and .effort == $cur.effort)} end),
       entries: [$ents | sort_by([.firstTs, .modelId, .effort])[]
         | {modelId, effort, models, n, passes, rate, wilsonLB, wilsonUB, observations, ties, excluded, firstTs, lastTs, role}]} ]
  | sort_by([(.level as $x | LEVELS | index($x) // 9), .vendor]) as $history
| [ $rv[] | . as $l | select($l.ts | keep_ts) | .reviewers[] | select(type == "object")
    | {vendor, model, modelId: rid($l.ts | date_of), effort, status, precision: (.precision | num_or_null), recall: (.recall | num_or_null)}
    | select(.modelId | keep_model) ]
  | group_by([.vendor, .modelId, .effort])
  | map(. as $g | {vendor: $g[0].vendor, modelId: $g[0].modelId, effort: $g[0].effort, models: ([$g[] | .model] | unique),
        reviews: ([$g[] | select(.status == "ok")] | length), unavailable: ([$g[] | select(.status != "ok" and .status != "superseded")] | length),
        superseded: ([$g[] | select(.status == "superseded")] | length),
        meanPrecision: ([$g[] | .precision | numbers] | mean), nPrecision: ([$g[] | .precision | numbers] | length),
        meanRecall: ([$g[] | .recall | numbers] | mean), nRecall: ([$g[] | .recall | numbers] | length)}) as $rgroups
| {ledger: $ledger, tiers: $tiersPath, lines: $total, malformed: ($total - ($ok | length) - ($rvAll | length) - ($voidRows | length) - ($voidMarks | length)),
   filters: {model: (if $fModel == "" then null else $fModel end), since: (if $fSince == "" then null else $fSince end)},
   rule: {minN: $minN, cheaperTolerance: $tol, pricierMargin: $margin, confidence: "wilson95"},
   groups: $groups, decisions: $decisions, proposals: $proposals,
   sampling: {asOf: $asOf, params: {explore: $exploreRate, maintain: $maintainRate, maxWidth: $maxWidth, minN: $minN},
              levels: $rateLevels, rates: ($rateLevels | map_values(.rate))},
   history: $history, voided: $voided,
   reviews: {lines: ($rv | length), supersededRevisions: (($rvAll | length) - ($rv | length)), groups: $rgroups,
             note: "review bake-offs (source inline-review) are reported separately from build pass rates and do not drive tier proposals yet"},
   note: "proposal only: parity-report.sh never writes tiers.json; Alex approves every change"}
'

MARKDOWN='
def f3: if . == null then "—" else (. * 1000 | round / 1000 | tostring) end;
def fi: if . == null then "—" else (. | round | tostring) end;
def me: (.modelId // .model // "default") + (if .effort then " · " + .effort else "" end);
. as $R
| ["# Parity report", "",
   "ledger: \(.ledger) (\(.lines) line(s)\(if .malformed > 0 then ", \(.malformed) malformed skipped" else "" end)) · tiers: \(.tiers)",
   "rule: minN \(.rule.minN) · cheaper: Wilson 95% LB >= incumbent rate - \(.rule.cheaperTolerance) · pricier: rate - incumbent rate >= \(.rule.pricierMargin)",
   "Only pass/fail count; unavailable/invalid/denied/unresolved/ungraded/skipped are excluded (Excl.). Rows are keyed by the concrete model id.",
   "n = effective outcomes: the reps of one candidate on one (run, task) collapse to one by majority; a tie is excluded (Obs. = raw graded observations)."]
  + (if .filters.model != null or .filters.since != null then ["filters: model \(.filters.model // "any") · since \(.filters.since // "any")"] else [] end)
  + ([ "quick","builder","deep","top" ] | map(. as $L | ($R.groups | map(select(.level == $L))) as $g
      | if ($g | length) == 0 then empty else
        ["", "## \($L)", "", "| Vendor | Model id | Effort | n | Pass | Rate | Wilson LB | Excl. | Obs. (ties) | Mean tokens | Mean s | |",
         "|---|---|---|---|---|---|---|---|---|---|---|---|"]
        + ($g | sort_by([.vendor, .modelId, .effort]) | map("| \(.vendor) | \(.modelId // "—") | \(.effort // "—") | \(.n) | \(.passes) | \(.rate | f3) | \(.wilsonLB | f3) | \(.excluded) | \(.observations) (\(.ties)) | \(.meanTokens | fi) | \(.meanSeconds | fi) | \(if .role == "incumbent" then "incumbent" else "" end) |"))
      end) | add // [])
  + ["", "## Decisions", ""]
  + (if (.decisions | length) == 0 then ["No challenger measured against an incumbent yet."] else
      ["| Level | Vendor | Incumbent (n, rate) | Challenger (n, rate) | Direction | Verdict | Why |", "|---|---|---|---|---|---|---|"]
      + (.decisions | map("| \(.level) | \(.vendor) | \(.incumbent | me) (\(.incumbent.n), \(.incumbent.rate | f3)) | \(.challenger | me) (\(.challenger.n), \(.challenger.rate | f3)) | \(.direction) | \(.verdict) | \(.why) |")) end)
  + ["", "## Proposals", ""]
  + (if (.proposals | length) == 0 then ["None: no challenger clears the rule."] else
      (.proposals | map("- \(.level)/\(.vendor): \(.from | me) -> \(.to | me) (\(.direction); \(.why))")) end)
  + ["", "## Sampling rates (inline bake-offs)", "",
     "explore \(.sampling.params.explore) · maintain \(.sampling.params.maintain) (all n >= \(.sampling.params.minN), CI width <= \(.sampling.params.maxWidth), no proposal)", "",
     "| Level | State | Rate | Reason |", "|---|---|---|---|"]
  + (.sampling.levels | to_entries | map("| \(.key) | \(.value.state) | \(.value.rate) | \(.value.reason) |"))
  + ["", "## Reviews (inline-review) — separate from build pass rates", ""]
  + (if (.reviews.groups | length) == 0 then ["No review bake-offs ingested yet."] else
      ["| Vendor | Model id | Effort | Reviews | Mean precision (n) | Mean recall (n) | Unavailable | Superseded |", "|---|---|---|---|---|---|---|---|"]
      + (.reviews.groups | sort_by([.vendor, .modelId, .effort]) | map("| \(.vendor) | \(.modelId // "—") | \(.effort // "—") | \(.reviews) | \(.meanPrecision | f3) (\(.nPrecision)) | \(.meanRecall | f3) (\(.nRecall)) | \(.unavailable) | \(.superseded) |")) end)
  + (if .reviews.supersededRevisions > 0 then ["\(.reviews.supersededRevisions) earlier review revision(s) superseded (only the latest revision of a run counts)."] else [] end)
  + ["Review metrics do not drive tier proposals yet: the proposals above come from build pass rates only."]
  + ["", "Proposal only: parity-report.sh never writes tiers.json. Alex approves every change (edit config/tiers.json, make tiers, make verify)."]
| .[]
'

HISTORY_MD='
def f3: if . == null then "—" else (. * 1000 | round / 1000 | tostring) end;
def d: if . == null then "—" else .[0:10] end;
["# Parity history", "",
 "ledger: \(.ledger) · tiers: \(.tiers)\(if .filters.model != null or .filters.since != null then " · filters: model \(.filters.model // "any"), since \(.filters.since // "any")" else "" end)",
 "Every model id x effort ever graded at each level x vendor; old versions stay listed. Only pass/fail count."]
+ (if (.history | length) == 0 then ["", "No graded build runs match."] else
   (.history | map(
     ["", "## \(.level) / \(.vendor) — current: \(if .current == null then "none (no tiers entry)" else "\(.current.modelId) · \(.current.effort)\(if .current.seen then "" else " (no data yet)" end)" end)", ""]
     + (if (.entries | length) == 0 then ["No graded runs yet."] else
        ["| Model id | Effort | n | Pass | Rate | Wilson LB | Wilson UB | First | Last | |", "|---|---|---|---|---|---|---|---|---|---|"]
        + (.entries | map("| \(.modelId // "—") | \(.effort // "—") | \(.n) | \(.passes) | \(.rate | f3) | \(.wilsonLB | f3) | \(.wilsonUB | f3) | \(.firstTs | d) | \(.lastTs | d) | \(if .role == "incumbent" then "current" elif .role == "challenger" then "challenger" else "" end) |"))
       end)) | add)
   end)
| .[]
'

compute_report() { # -> $TMP/report.json
  local lines="$TMP/ledger"
  if [ -f "$LEDGER" ]; then cp "$LEDGER" "$lines"; else : > "$lines"; fi
  jq -R -s -c 'split("\n") | map(select(test("\\S")))' "$lines" > "$TMP/lines.json"
  jq -n -c --argjson cfg "$CFG" --argjson ah "$AH" --arg today "$TODAY" --arg fModel "$FMODEL" --arg fSince "$FSINCE" \
     --slurpfile lines "$TMP/lines.json" --arg ledger "$LEDGER" --arg tiersPath "$TIERS" "$DEFS"'
    $cfg.levels as $levels | $cfg.tuning.rule.minN as $minN | $cfg.tuning.rule.cheaperTolerance as $tol
    | $cfg.tuning.rule.pricierMargin as $margin | $lines[0] as $lines
    | $cfg.tuning.challengers as $challengers | ($cfg.tuning.rejected // []) as $rejected | $cfg.tuning.sampleRate as $exploreRate
    | $cfg.tuning.maintain.rate as $maintainRate | $cfg.tuning.maintain.maxWidth as $maxWidth | ($cfg.asOf // null) as $asOf
    | '"$REPORT" > "$TMP/report.json" 2>"$TMP/err" || { echo "parity-report: report failed: $(head -c 400 "$TMP/err")" >&2; exit 2; }
}

do_rates() {
  compute_report
  if [ "$JSON" -eq 1 ]; then
    jq -c .sampling "$TMP/report.json"
  else
    jq -r '.sampling.levels | to_entries[] | "\(.key)\t\(.value.state)\t\(.value.rate)\t\(.value.reason)"' "$TMP/report.json"
  fi
}

do_report() {
  compute_report
  if [ "$JSON" -eq 1 ]; then
    cat "$TMP/report.json"
  else
    jq -r "$MARKDOWN" "$TMP/report.json"
  fi
}

do_history() {
  compute_report
  if [ "$JSON" -eq 1 ]; then
    jq -c '{ledger, tiers, lines, filters, history, voided}' "$TMP/report.json"
  else
    jq -r "$HISTORY_MD" "$TMP/report.json"
  fi
}

case "$SUB" in
  ingest-compare)   do_ingest_compare ;;
  ingest-parity)    do_ingest_parity ;;
  ingest-review)    do_ingest_review ;;
  migrate)          do_migrate ;;
  backfill-modelid) do_backfill ;;
  void)             do_void ;;
  report)           do_report ;;
  history)          do_history ;;
  rates)            do_rates ;;
  *)                usage "parity-report.sh ingest-compare|ingest-parity|ingest-review|migrate|backfill-modelid|void|report|history|rates [options] (see the header)" ;;
esac
