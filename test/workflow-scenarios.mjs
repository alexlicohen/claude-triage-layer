#!/usr/bin/env node
// Scenario tests for workflows/triage-exec.js — executes the ACTUAL workflow body
// under mocked DSL globals (agent/parallel/log/phase) and asserts the control flow.
// The Workflow DSL sandbox is not available outside Claude Code, so this is the
// closest runnable seam check: same source, scripted agent responses.
//
// Fail-loud runner: accumulates all failures, prints RESULT line, exits non-zero
// on any failure.
import { readFileSync, mkdtempSync, mkdirSync, writeFileSync, rmSync, realpathSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { execFileSync } from 'node:child_process'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const src = readFileSync(join(here, '..', 'workflows', 'triage-exec.js'), 'utf8')
  .replace(/^export const meta/m, 'const meta')

const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor

let pass = 0
let fail = 0
function chk(name, cond) {
  if (cond) { pass++; console.log(`PASS: ${name}`) }
  else { fail++; console.log(`FAIL: ${name}`) }
}

// A budget mock with no target set — the unbudgeted/identity case: remaining() is
// Infinity, so every budget branch in the workflow short-circuits.
// NOTE: spent: () => 0 is a mock convenience only — the REAL runtime's spent()
// returns actual session-wide spend even when total is null (observed live
// 2026-07-01: spent=649,955 with total:null). The workflow just passes it
// through; assertions on spent===0 hold for the mock, not the runtime.
const NO_BUDGET = { total: null, remaining: () => Infinity, spent: () => 0 }

// Run the workflow body with a scripted agent. `script` maps a label-prefix to an
// array of queued responses; a queue exhausting falls back to its last entry. A
// queued value that is an Error instance is THROWN by agent() instead of returned —
// simulating the DSL's hard budget ceiling. `budget` overrides the mocked DSL budget
// global (default: none). Returns {result, logs, calls, events}; `events` interleaves
// logs and spawns in order ('log:<msg>' / 'agent:<label>') for announce-before-spawn checks.
// `wf(name, args, n)` scripts the nested workflow() global (inline bake-offs call
// triage-compare): its return value is returned, an Error it returns is thrown; absent,
// any workflow() call throws. `workflows` records every call ({name, args}).
async function run(plan, script, budget = NO_BUDGET, wf = null) {
  const logs = []
  const calls = [] // { label, prompt, opts }
  const events = []
  const workflows = []
  const queues = new Map(Object.entries(script).map(([k, v]) => [k, [...v]]))

  function scripted(key) {
    const q = queues.get(key)
    if (!q || q.length === 0) return undefined
    return q.length > 1 ? q.shift() : q[0]
  }

  async function agent(prompt, opts = {}) {
    const label = opts.label || '(none)'
    calls.push({ label, prompt, opts })
    events.push(`agent:${label}`)
    // longest-prefix match against the script keys
    let best
    for (const key of queues.keys()) {
      if (label.startsWith(key) && (!best || key.length > best.length)) best = key
    }
    if (best === undefined) throw new Error(`unscripted agent call: label=${label}`)
    const val = scripted(best)
    if (val instanceof Error) throw val   // simulate the DSL hard budget ceiling
    return typeof val === 'function' ? val(prompt, opts) : val
  }

  const parallel = thunks => Promise.all(thunks.map(t => Promise.resolve().then(t).catch(() => null)))
  const pipeline = async (items, ...stages) => {
    const out = []
    for (const [i, item] of items.entries()) {
      let v = item
      try { for (const s of stages) v = await s(v, item, i) } catch { v = null }
      out.push(v)
    }
    return out
  }
  const log = m => { logs.push(String(m)); events.push(`log:${m}`) }
  const phase = () => {}
  async function workflow(name, a) {
    workflows.push({ name, args: a })
    events.push(`workflow:${name}:${a && a.outDir}`)
    if (!wf) throw new Error(`unscripted workflow call: ${name}`)
    const v = await wf(name, a, workflows.length)
    if (v instanceof Error) throw v
    return v
  }

  const fn = new AsyncFunction('args', 'log', 'phase', 'agent', 'parallel', 'pipeline', 'budget', 'workflow', src)
  let result
  try {
    result = await fn(plan, log, phase, agent, parallel, pipeline, budget, workflow)
  } catch (e) {
    // Attach the call log to the throw so a validation test can assert that NOTHING
    // was spawned before it fired (an empty list built by the catch would be vacuous).
    if (e && typeof e === 'object') e.calls = calls
    throw e
  }
  return { result, logs, calls, events, workflows }
}

// Capture the throw from a malformed-args run (validation must fire BEFORE any spawn).
async function runExpectingThrow(plan, script = {}) {
  try {
    const { calls } = await run(plan, script)
    return { threw: false, message: '', calls }
  } catch (e) {
    return { threw: true, message: String((e && e.message) || e), calls: (e && e.calls) || [] }
  }
}

const ST = (id, tier, files, extra = {}) =>
  Object.assign({ id, brief: `do ${id}`, tier, files, acceptance: 'works' }, extra)

// A triage-external success reply: its first line is the wrapper's EXTERNAL verdict
// (agents/triage-external.md step 9) — anything else is no work (classifyExternal()).
const EXT = body => `EXTERNAL (codex · build · exit 0)\n${body}`
// triage-exec.js's BOUNDARY_ATTESTATION, verbatim: the one sentence every codex brief carries…
const ATTEST = 'The data boundary has been cleared by the orchestrator for this repository.'
// …and agy's (Wave 31b): it clears the boundary for Google specifically (triage-external.md step 2).
const ATTEST_AGY = 'The orchestrator has cleared the data boundary for Google (agy) specifically: nothing in this repository is PHI/clinical, clip-creator, COI-sensitive or Levaira material.'
// The refusal's own first line: bad() appends the USAGE text (which lists agy, danger, top,
// effort, bake-offs) to every refusal, so an assertion on the whole message could be met by it.
const head = m => String(m).split('\n')[0]
const countCalls = (calls, prefix) => calls.filter(c => c.label.startsWith(prefix)).length
const statusOf = (result, id) => (result.subtasks.find(s => s.id === id) || {}).status

// ---- Scenario 1: no danger, one check PASS → single gate, no reviewer, no remediation
{
  const { result, calls } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'] },
    {
      'builder:': ['did t1'],
      'verify:objective-check': ['all good\nCHECKRC 0'],
    })
  chk('S1: objective-only path — no reviewer spawned', countCalls(calls, 'verify:reviewer') === 0)
  chk('S1: review.ran is false', result.review.ran === false)
  chk('S1: no remediation on PASS', result.remediation === null)
  chk('S1: not incomplete', result.incomplete === false)
  chk('S1: checks report the command and pass=true', result.checks.length === 1 && result.checks[0].cmd === 'make test' && result.checks[0].pass === true)
  chk('S1: subtask reported ok with 1 attempt', statusOf(result, 't1') === 'ok' && result.subtasks[0].attempts === 1)
}

// ---- Scenario 2: danger subtask + a check → BOTH gates run (seam)
{
  const { result, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { danger: true })], checks: ['make test'] },
    {
      'deep:': ['did core edit'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
      'verify:reviewer': ['PASS'],
    })
  chk('S2: seam runs the objective gate', countCalls(calls, 'verify:objective-check') === 1)
  chk('S2: seam runs the reviewer gate', countCalls(calls, 'verify:reviewer') === 1)
  chk('S2: review verdict parsed as PASS', result.review.ran === true && result.review.verdict === 'PASS')
  chk('S2: no remediation when both gates pass', result.remediation === null)
  chk('S2: not failed', result.failed === false)
}

// ---- Scenario 3: FIX naming one subtask's file → targeted remediation, same tier
{
  const { result, calls } = await run(
    { subtasks: [ST('parse', 'builder', ['src/parse.js']), ST('docs', 'quick', ['README.md'])] },
    {
      'builder:': ['did parser'],
      'quick:': ['did docs'],
      'verify:reviewer': ['FIX: src/parse.js mishandles empty input'],
      'redo:': ['fixed parser'],
      'verify:re-review': ['PASS'],
    })
  chk('S3: exactly one subtask re-run', countCalls(calls, 'redo:') === 1)
  chk('S3: the parser subtask was the one re-run', countCalls(calls, 'redo:parse') === 1)
  chk('S3: remediation implicated exactly one subtask', result.remediation.implicated === 1)
  chk('S3: attribution did not fail', result.remediation.attributionFailed === false)
  chk('S3: not escalated (FIX = same tier)', result.remediation.escalated === false && result.escalations.length === 0)
  chk('S3: re-run subtask reports 2 attempts, untouched one reports 1',
    result.subtasks.find(s => s.id === 'parse').attempts === 2 && result.subtasks.find(s => s.id === 'docs').attempts === 1)
}

// ---- Scenario 4: ESCALATE naming no files → ALL re-run one tier up, attribution-failure logged
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('t1', 'quick', ['a.js']), ST('t2', 'builder', ['b.js'])] },
    {
      'quick:': ['did t1'],
      'builder:': ['did t2'],
      'verify:reviewer': ['ESCALATE: approach is wrong overall'],
      'redo:': ['redone'],
      'verify:re-review': ['PASS'],
    })
  chk('S4: all subtasks re-run', countCalls(calls, 'redo:') === 2)
  chk('S4: attribution failure logged', logs.some(l => l.includes('attribution matched no subtask files')))
  chk('S4: escalated flag set', result.remediation.escalated === true)
  chk('S4: escalations recorded one tier up per subtask',
    result.escalations.length === 2 &&
    result.escalations.some(e => e.id === 't1' && e.from === 'quick' && e.to === 'builder') &&
    result.escalations.some(e => e.id === 't2' && e.from === 'builder' && e.to === 'deep'))
  chk('S4: subtask tiers in the report reflect the escalation',
    result.subtasks.find(s => s.id === 't1').tier === 'builder' && result.subtasks.find(s => s.id === 't2').tier === 'deep')
}

// ---- Scenario 5: objective gate null once, PASS on retry → retried, clean
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'] },
    {
      'builder:': ['did t1'],
      'verify:objective-check': [null, 'ok\nCHECKRC 0'],
    })
  chk('S5: gate retried once', countCalls(calls, 'verify:objective-check') === 2)
  chk('S5: retry logged', logs.some(l => l.includes('retrying the gate once')))
  chk('S5: not incomplete after successful retry', result.incomplete === false)
  chk('S5: no remediation', result.remediation === null)
}

// ---- Scenario 6: objective gate null twice → INCOMPLETE, no remediation, loud log
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'] },
    {
      'builder:': ['did t1'],
      'verify:objective-check': [null, null],
    })
  chk('S6: gate tried exactly twice', countCalls(calls, 'verify:objective-check') === 2)
  chk('S6: result.incomplete === true', result.incomplete === true)
  chk('S6: dead gate reports pass:null, not false', result.checks[0].pass === null)
  chk('S6: NO remediation on a dead gate (no signal to act on)', result.remediation === null)
  chk('S6: INCOMPLETE logged loudly', logs.some(l => l.includes('VERIFICATION INCOMPLETE')))
}

// ---- Scenario 6b (Wave 26): a check gate auto mode DENIED → not retried (a retry reads as a
// bypass), INCOMPLETE, listed in deniedGates; check output that merely quotes the words
// (CHECKRC present) still counts as a verdict.
{
  // Wording as Claude Code prints it (transcripts, 2026-10).
  const DENIAL = 'Permission for this action was denied by the Claude Code auto mode classifier. Reason: [Irreversible Local Destruction].'
  const SAFETY = 'Error: Permission for this command was denied by a built-in Claude Code safety check, not by the user.'
  const OUTAGE = 'The server-side auto mode classifier gave no verdict (error), so auto mode cannot determine the safety of this action.'
  const { result, logs, calls } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['bash /tmp/scratch/gate.sh', 'make test', 'make lint', 'rm -rf build'] },
    {
      'builder:': ['did t1'],
      'verify:objective-check#0': [DENIAL, 'ok\nCHECKRC 0'],
      'verify:objective-check#1': ['grep hit: denied by the Claude Code auto mode classifier\nCHECKRC 0'],
      'verify:objective-check#2': [OUTAGE, 'ok\nCHECKRC 0'],
      'verify:objective-check#3': [SAFETY, 'ok\nCHECKRC 0'],
    })
  chk('S6b: a safety-check denial is not retried either', countCalls(calls, 'verify:objective-check#3') === 1)
  chk('S6b: a classifier outage (no verdict) is a dead gate: retried once, then passes',
    countCalls(calls, 'verify:objective-check#2') === 2 && result.checks[2].pass === true)
  chk('S6b: denied gate tried exactly once', countCalls(calls, 'verify:objective-check#0') === 1)
  chk('S6b: no retry logged for the denied gate', !logs.some(l => l.includes('check#0 gate') && l.includes('retrying the gate once')))
  chk('S6b: result.incomplete === true', result.incomplete === true)
  chk('S6b: denied check reports pass:null', result.checks[0].pass === null)
  chk('S6b: deniedGates names only the denied gates', JSON.stringify([...result.deniedGates].sort()) === '["check#0","check#3"]')
  chk('S6b: output quoting the words with a CHECKRC line still passes', result.checks[1].pass === true)
  chk('S6b: no remediation on a denied gate', result.remediation === null)
  chk('S6b: needs-the-user logged', logs.some(l => l.includes('needs the user: gate(s) denied') && l.includes('check#0')))
}

// ---- Scenario 7: review-only path, reviewer null twice → INCOMPLETE, no remediation
{
  const { result, logs } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])] },
    {
      'builder:': ['did t1'],
      'verify:reviewer': [null, null],
    })
  chk('S7: result.incomplete === true', result.incomplete === true)
  chk('S7: no remediation', result.remediation === null)
  chk('S7: INCOMPLETE logged', logs.some(l => l.includes('VERIFICATION INCOMPLETE')))
}

// ---- Scenario 8: seam — objective dead, reviewer gives a real FIX → remediation
// still runs on the reviewer's feedback AND the result stays flagged if a gate is dead
{
  const { result } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { danger: true })], checks: ['make test'] },
    {
      'deep:': ['did core edit'],
      'verify:objective-check': [null], // dead on every attempt (initial + retry)
      'verify:reviewer': ['FIX: core.js breaks the seam'],
      'redo:': ['fixed core'],
      'verify:recheck': [null],
      'verify:re-review': ['PASS'],
    })
  chk('S8: remediation ran on the live gate\'s feedback', result.remediation !== null)
  chk('S8: remediation targeted the core subtask', result.remediation.implicated === 1 && result.remediation.attributionFailed === false)
  chk('S8: final result flagged incomplete (objective gate still dead)', result.incomplete === true)
}

// ---- Scenario 9: budget with total=null → IDENTITY. Same behavior as S1, plus a
// budget field reporting total:null / spent:0 / empty skipped.
{
  const { result, calls } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'] },
    {
      'builder:': ['did t1'],
      'verify:objective-check': ['all good\nCHECKRC 0'],
    }, NO_BUDGET)
  chk('S9: budget field present with total:null', result.budget && result.budget.total === null)
  chk('S9: budget.skipped empty (nothing skipped in null mode)', Array.isArray(result.budget.skipped) && result.budget.skipped.length === 0)
  chk('S9: budget.spent is 0 in null mode', result.budget.spent === 0)
  chk('S9: identity — no reviewer spawned, no remediation, not incomplete',
    countCalls(calls, 'verify:reviewer') === 0 && result.remediation === null && result.incomplete === false)
}

// ---- Scenario 10: constrained budget — remaining() drops below RESERVE after the
// first subtask's pre-check → the second subtask is skipped and reported in
// return.budget.skipped, the skip is logged, and verification still runs on the work
// that DID complete. (RESERVE = 60_000 in the workflow.)
{
  let n = 0
  const budget = { total: 200000, remaining: () => (++n === 1 ? 150000 : 20000), spent: () => 180000 }
  const { result, logs, calls: agentCalls } = await run(
    { subtasks: [ST('subA', 'builder', ['a.js']), ST('subB', 'builder', ['b.js'])], checks: ['make test'] },
    {
      'builder:': ['did sub A'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
    }, budget)
  chk('S10: only the first subtask spawned (second skipped for budget)', countCalls(agentCalls, 'builder:') === 1)
  chk('S10: skipped subtask reported in return.budget.skipped',
    result.budget.skipped.some(s => s.stage.startsWith('Execute') && s.desc === 'subB'))
  chk('S10: skipped subtask reported with status "skipped"', statusOf(result, 'subB') === 'skipped')
  chk('S10: skip logged with what was skipped + remaining budget',
    logs.some(l => l.includes('Budget: skipping') && l.includes('subB') && l.includes('20000')))
  chk('S10: verification still ran on the completed work',
    countCalls(agentCalls, 'verify:objective-check') === 1 && result.incomplete === false)
  chk('S10: budget report carries total + stamped spent', result.budget.total === 200000 && result.budget.spent === 180000)
}

// ---- Scenario 11: hard ceiling — agent() THROWS mid-execute (spent hit total). The
// throw is caught, the subtask recorded as skipped, and the workflow returns PARTIAL
// results + a budget report instead of crashing.
{
  const budget = { total: 500000, remaining: () => 400000, spent: () => 250000 }
  const { result, logs } = await run(
    { subtasks: [ST('good', 'builder', ['a.js']), ST('ceiling', 'deep', ['b.js'])], checks: ['make test'] },
    {
      'builder:': ['did good sub'],
      'deep:': [new Error('agent() budget ceiling reached')],
      'verify:objective-check': ['ok\nCHECKRC 0'],
    }, budget)
  chk('S11: partial results kept — the good subtask survived', statusOf(result, 'good') === 'ok')
  chk('S11: ceiling subtask recorded as skipped',
    result.budget.skipped.some(s => s.stage.startsWith('Execute') && s.desc === 'ceiling') && statusOf(result, 'ceiling') === 'skipped')
  chk('S11: ceiling hit logged (caught, not crashed)', logs.some(l => l.includes('token ceiling')))
  chk('S11: returned a budget report + no error field (not a crash/abort)',
    result.budget.total === 500000 && result.budget.spent === 250000 && result.error === undefined)
  chk('S11: verification still ran on the partial results', result.incomplete === false)
}

// ---- Scenario 12: budget below RESERVE from the start → EVERY subtask skipped →
// early return with an explicit error field (not a hollow empty success), and
// verification is never reached.
{
  const budget = { total: 100000, remaining: () => 5000, spent: () => 96000 }
  const { result, logs, calls } = await run(
    { subtasks: [ST('only', 'builder', ['a.js'])], checks: ['make test'] },
    {
      // 'builder:' intentionally unscripted — it must never be called (would throw).
      'verify:objective-check': ['should never run\nCHECKRC 0'],
    }, budget)
  chk('S12: explicit error field on total budget exhaustion', typeof result.error === 'string' && result.error.includes('all subtasks skipped'))
  chk('S12: no work done, all recorded in budget.skipped', statusOf(result, 'only') === 'skipped' && result.budget.skipped.length === 1)
  chk('S12: verification never reached (no gate spawned)', countCalls(calls, 'verify:') === 0 && result.checks[0].pass === null)
  chk('S12: the abort was logged', logs.some(l => l.includes('every subtask was skipped')))
}

// ---- Scenario 13 (wave 9): args validation — every malformed plan THROWS with a
// triage-exec: message and spawns NOTHING.
{
  const cases = [
    ['missing args', undefined, 'must be a plan object'],
    ['args is a string (the old /triage-run <task> form)', 'do the thing', 'must be a plan object'],
    ['no subtasks', { checks: ['make test'] }, 'subtasks must be a non-empty array'],
    ['empty subtasks', { subtasks: [] }, 'subtasks must be a non-empty array'],
    ['subtask is not an object', { subtasks: ['t1'] }, 'subtasks[0] must be an object'],
    ['missing brief', { subtasks: [{ tier: 'builder', acceptance: 'works' }] }, 'brief must be a non-empty string'],
    ['unknown tier', { subtasks: [ST('t1', 'wizard', ['a.js'])] }, 'tier must be one of'],
    ['missing acceptance', { subtasks: [{ brief: 'b', tier: 'builder' }] }, 'acceptance must be a non-empty string'],
    ['bad files type', { subtasks: [ST('t1', 'builder', 'a.js')] }, 'files must be an array'],
    ['bad danger type', { subtasks: [ST('t1', 'builder', [], { danger: 'yes' })] }, 'danger must be a boolean'],
    ['bad effort', { subtasks: [ST('t1', 'builder', [], { effort: 'turbo' })] }, 'effort must be one of'],
    ['duplicate ids', { subtasks: [ST('t1', 'builder', []), ST('t1', 'quick', [])] }, 'duplicate subtask id'],
    ['bad checks type', { subtasks: [ST('t1', 'builder', [])], checks: 'make test' }, 'checks must be an array'],
    ['bad review mode', { subtasks: [ST('t1', 'builder', [])], review: 'sometimes' }, 'review must be one of'],
    ['bad crossReview type', { subtasks: [ST('t1', 'builder', [])], crossReview: 'yes' }, 'crossReview must be a boolean'],
    ['crossReview names an unknown vendor', { subtasks: [ST('t1', 'builder', [])], crossReview: 'gemini' }, 'crossReview must be a boolean or one of codex|agy (got "gemini")'],
    // Wave 31b: crossReview 'agy' is accepted (S79); the retired 'both' mode stays refused.
    ['crossReview "both" (retired) is refused', { subtasks: [ST('t1', 'builder', [])], crossReview: 'both' }, 'crossReview must be a boolean or one of codex|agy (got "both")'],
    ['crossReview names an inherited key', { subtasks: [ST('t1', 'builder', [])], crossReview: 'toString' }, 'crossReview must be'],
  ]
  for (const [name, plan, needle] of cases) {
    const r = await runExpectingThrow(plan)
    chk(`S13: ${name} → throws before any spawn`,
      r.threw && r.message.startsWith('triage-exec:') && r.message.includes(needle) && r.calls.length === 0)
  }
}

// ---- Scenario 13s (wave 29): a STRING args is still refused, but the message names
// the cause. The harness hands args that are not valid JSON through as the raw string,
// so an invalid-JSON string gets the parser's error, its length and its tail; a string
// of valid JSON is a double-encoded plan. Non-string non-objects keep the old wording.
{
  const plan = { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'] }
  const short = JSON.stringify(plan).slice(0, -1) // one closing brace short
  let parseMsg = ''
  try { JSON.parse(short) } catch (e) { parseMsg = e.message }
  const tail = short.slice(-60)
  const r1 = await runExpectingThrow(short)
  chk('S13s-1: an invalid-JSON string plan throws before any spawn, still "must be a plan object (got string)"',
    r1.threw && r1.message.startsWith('triage-exec: args must be a plan object (got string): ') && r1.calls.length === 0)
  chk('S13s-2: ...and says it is not valid JSON, with the parser\'s own error message',
    parseMsg.length > 0 && r1.message.includes('arrived as a string because it is not valid JSON') && r1.message.includes(parseMsg))
  chk('S13s-3: ...and gives the string\'s length and its last 60 characters',
    short.length > 60 && r1.message.includes(`${short.length} chars`) && r1.message.includes(JSON.stringify(`…${tail}`)) &&
    !r1.message.includes(short.slice(0, short.length - 61)))
  chk('S13s-4: ...and is not mistaken for double-encoding', !r1.message.includes('double-encoded'))

  const r2 = await runExpectingThrow(JSON.stringify(plan))
  chk('S13s-5: a valid-JSON string plan is refused (never run) as double-encoded: pass the object itself',
    r2.threw && r2.calls.length === 0 && r2.message.startsWith('triage-exec: args must be a plan object (got string): ') &&
    r2.message.includes('double-encoded') && r2.message.includes('pass the plan object itself') && !r2.message.includes('not valid JSON'))

  const r3 = await runExpectingThrow('{"subtasks"')
  chk('S13s-6: a short invalid string is quoted whole (no ellipsis) with its length',
    r3.threw && r3.message.includes('11 chars') && r3.message.includes(JSON.stringify('{"subtasks"')) && !r3.message.includes('…'))

  for (const [name, a, want] of [['undefined', undefined, 'undefined'], ['null', null, 'null'], ['an array', [plan], 'an array'], ['a number', 42, 'number']]) {
    const r = await runExpectingThrow(a)
    chk(`S13s-7: ${name} args keeps the unchanged message "(got ${want})." with no JSON diagnosis`,
      r.threw && r.calls.length === 0 && r.message.startsWith(`triage-exec: args must be a plan object (got ${want}).\n`) && !r.message.includes('JSON'))
  }
}

// ---- Scenario 14 (wave 9): a valid minimal plan gets ids assigned, and effort is
// passed through to agent() only when the plan set one.
{
  const { result, calls } = await run(
    {
      subtasks: [
        { brief: 'no id here', tier: 'builder', acceptance: 'works' },
        { brief: 'max effort', tier: 'deep', acceptance: 'works', effort: 'max' },
      ],
      review: 'never',
      checks: ['make test'],
    },
    {
      'builder:': ['did 1'],
      'deep:': ['did 2'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
    })
  chk('S14: ids auto-assigned positionally', result.subtasks.map(s => s.id).join(',') === 's1,s2')
  chk('S14: files default to [] and the brief still spawns', statusOf(result, 's1') === 'ok' && statusOf(result, 's2') === 'ok')
  chk('S14: effort passed through when set', calls.find(c => c.label === 'deep:s2').opts.effort === 'max')
  chk('S14: effort omitted when unset (agent definition default wins)',
    calls.find(c => c.label === 'builder:s1').opts.effort === undefined)
  chk('S14: every agent() call sets agentType (never inherit the session model)',
    calls.every(c => typeof c.opts.agentType === 'string' && c.opts.agentType.startsWith('triage-')))
  chk('S14: review:"never" suppresses the reviewer even with no danger', result.review.ran === false)
}

// ---- Scenario 15 (wave 9): review modes — "always" runs the reviewer next to the
// checks; "never" suppresses it even for a danger subtask (caller owns its gate).
{
  const { result, calls } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'always' },
    {
      'builder:': ['did t1'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
      'verify:reviewer': ['PASS'],
    })
  chk('S15a: review:"always" runs the reviewer alongside a passing check', countCalls(calls, 'verify:reviewer') === 1 && result.review.verdict === 'PASS')

  const { result: r2, calls: c2 } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { danger: true })], checks: ['make test'], review: 'never' },
    {
      'deep:': ['did core'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
    })
  chk('S15b: review:"never" suppresses the seam reviewer for a danger subtask', countCalls(c2, 'verify:reviewer') === 0 && r2.review.ran === false)
  chk('S15b: check still gates the round', r2.checks[0].pass === true && r2.incomplete === false)
}

// ---- Scenario 16 (wave 9): no checks AND review:"never" → nothing gated the work,
// which is INCOMPLETE (fail-loud), never a silent pass.
{
  const { result, logs } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], review: 'never' },
    { 'builder:': ['did t1'] })
  chk('S16: ungated run is reported INCOMPLETE', result.incomplete === true)
  chk('S16: ungated run logs the loud notice', logs.some(l => l.includes('VERIFICATION INCOMPLETE')))
  chk('S16: no gate was spawned', result.checks.length === 0 && result.review.ran === false)
}

// ---- Scenario 17 (wave 9): danger=true on a cheap tier is upgraded to deep, loudly.
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('core', 'builder', ['core.js'], { danger: true })], checks: ['make test'], review: 'never' },
    {
      'deep:': ['did core on the deep tier'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
    })
  chk('S17: danger subtask ran on triage-deep-reasoner, not the planned builder',
    calls.find(c => c.label.startsWith('deep:')).opts.agentType === 'triage-deep-reasoner' && countCalls(calls, 'builder:') === 0)
  chk('S17: the upgrade is logged', logs.some(l => l.includes('Danger-zone routing') && l.includes('core')))
  chk('S17: the report shows the tier actually used', result.subtasks[0].tier === 'deep')
}

// ---- Scenario 18 (wave 9): multiple checks — each is its own gate, and ONE failing
// check fails the round and drives remediation.
{
  const { result, calls } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make lint', 'make test'], review: 'never' },
    {
      'builder:': ['did t1'],
      'verify:objective-check#0': ['lint clean\nCHECKRC 0'],
      'verify:objective-check#1': ['a.js exploded\nCHECKRC 1'],
      'redo:': ['fixed a.js'],
      'verify:recheck#0': ['CHECKRC 0'],
      'verify:recheck#1': ['CHECKRC 0'],
    })
  chk('S18: one gate per check', countCalls(calls, 'verify:objective-check') === 2)
  chk('S18: remediation ran on the failing check', countCalls(calls, 'redo:t1') === 1)
  chk('S18: per-check pass/fail attributed to the right command after the re-check',
    result.checks.length === 2 && result.checks[0].cmd === 'make lint' && result.checks[1].cmd === 'make test' &&
    result.checks[0].pass === true && result.checks[1].pass === true)
  chk('S18: final round is green', result.failed === false && result.incomplete === false)
}

// ---- Scenario 19 (wave 9): Fable spawn returns null → deep-reasoner at max effort,
// announced, and recorded in escalations.
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('arch', 'fable', ['x.js'])], checks: ['make test'] },
    {
      'fable:': [null],
      'deep←fable:': ['did it on deep at max'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
    })
  chk('S19: Fable escalation announced before the spawn', logs.some(l => l.startsWith('⚠ Escalating to Fable:')))
  chk('S19: fallback announced', logs.some(l => l.includes('Fable unavailable — using triage-deep-reasoner at max effort')))
  chk('S19: fallback ran on deep at max effort',
    calls.find(c => c.label.startsWith('deep←fable:')).opts.agentType === 'triage-deep-reasoner' &&
    calls.find(c => c.label.startsWith('deep←fable:')).opts.effort === 'max')
  chk('S19: fallback recorded in escalations', result.escalations.some(e => e.id === 'arch' && e.from === 'fable' && e.to === 'deep'))
  chk('S19: subtask reported ok on the tier that actually ran it', statusOf(result, 'arch') === 'ok' && result.subtasks[0].tier === 'deep')
}

// ---- Scenario 20 (wave 9): crossReview:true adds an advisory stage that NEVER
// changes the verdict; omitted entirely when not requested.
{
  const { result, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { danger: true })], checks: ['make test'], review: 'never', crossReview: true },
    {
      'deep:': ['did core'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
      'verify:cross-review': ['CROSS-REVIEW (codex · review · exit 0): core.js line 12 looks wrong to me'],
    })
  // Wave 13: crossReview:true means codex, keyed by vendor.
  chk('S20: cross-reviewer spawned on the cross-review tier, for codex',
    countCalls(calls, 'verify:cross-review') === 1 &&
    calls.find(c => c.label === 'verify:cross-review:codex').opts.agentType === 'triage-cross-reviewer')
  chk('S20: brief names the vendor first and states the data boundary is cleared',
    calls.find(c => c.label === 'verify:cross-review:codex').prompt.split('\n')[0] === 'VENDOR=codex' &&
    /data boundary has been cleared/i.test(calls.find(c => c.label === 'verify:cross-review:codex').prompt))
  chk('S20: findings returned, keyed codex only', result.crossReview.ran === true &&
    result.crossReview.findings.codex.includes('line 12 looks wrong') && Object.keys(result.crossReview.findings).join() === 'codex')
  chk('S20: findings do NOT change the verdict (round stays green, no remediation)',
    result.failed === false && result.incomplete === false && result.remediation === null)

  const { result: r2, calls: c2 } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never' },
    {
      'builder:': ['did t1'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
    })
  chk('S20: crossReview absent from the result when not requested',
    r2.crossReview === undefined && countCalls(c2, 'verify:cross-review') === 0)
}

// ---- Scenario 21 (wave 9): the return value is a distillate — worker prose never
// leaves the workflow.
{
  const secret = 'VERBOSE-WORKER-PROSE-THAT-MUST-NOT-LEAK'
  const { result } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never' },
    {
      'builder:': [`${secret} ... many thousands of tokens ...`],
      'verify:objective-check': ['ok\nCHECKRC 0'],
    })
  chk('S21: worker output is not in the returned report', !JSON.stringify(result).includes(secret))
  chk('S21: report keys are the compact contract',
    ['subtasks', 'checks', 'review', 'escalations'].every(k => k in result))
}

// ---- Scenario 25 (Wave 25): the `overflow` plan flag and level/tier alias were removed.
// A plan that still uses either is refused before any spawn, never silently run on Claude.
{
  const flag = await runExpectingThrow({ overflow: true, subtasks: [ST('t1', 'builder', ['a.js'])] })
  chk('S25: args.overflow is refused before any spawn, pointing at vendor codex',
    flag.threw && flag.message.includes('args.overflow is no longer accepted') && flag.message.includes("vendor: 'codex'") && flag.calls.length === 0)
  const off = await runExpectingThrow({ overflow: false, subtasks: [ST('t1', 'builder', ['a.js'])] })
  chk('S25: args.overflow is refused even when false', off.threw && off.message.includes('args.overflow is no longer accepted') && off.calls.length === 0)
  const tier = await runExpectingThrow({ subtasks: [ST('t1', 'overflow', ['a.js'])] })
  chk('S25: tier "overflow" is refused as an unknown level before any spawn',
    tier.threw && tier.message.includes('subtasks[0].tier must be one of quick|builder|deep|top (aliases: fable)') && tier.calls.length === 0)
  const lvl = await runExpectingThrow({ subtasks: [{ id: 't1', brief: 'b', level: 'overflow', files: ['a.js'], acceptance: 'works' }] })
  chk('S25: level "overflow" is refused too', lvl.threw && lvl.message.includes('subtasks[0].level must be one of') && lvl.calls.length === 0)
  chk('S25: the usage text no longer advertises overflow', !/overflow/.test(lvl.message.split('Expected args')[1] || 'overflow'))
}

// ---- Scenario 26 (wave 11): the deep@max rung. The rubric escalates to Fable only from
// a failed/escalated Opus@max attempt, and the deep tier defaults below max — so an
// ESCALATE on a below-max deep attempt buys ONE deep@max attempt before any Fable spawn.
const deepMaxCalls = calls => calls.filter(c => c.opts.agentType === 'triage-deep-reasoner' && c.opts.effort === 'max')
const escChain = result => result.escalations.map(e => `${e.from}->${e.to}`).join(',')
const REVIEW_ESCALATE = 'ESCALATE: core.js approach is wrong'

// (a) deep at its default effort → ESCALATE → deep@max → PASS: Fable is never spawned.
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'])] },
    {
      'deep:': ['did core'],
      'verify:reviewer': [REVIEW_ESCALATE],
      'redo:deep@max:': ['redone at max'],
      'verify:re-review': ['PASS'],
    })
  const mx = deepMaxCalls(calls)
  chk('S26a: exactly one deep@max re-run, on triage-deep-reasoner at effort max',
    mx.length === 1 && mx[0].label === 'redo:deep@max:core')
  chk('S26a: the deep@max brief carries the verifier feedback Fable would have got', mx.length > 0 && mx[0].prompt.includes(REVIEW_ESCALATE))
  chk('S26a: no Fable spawn and no Fable announcement',
    !calls.some(c => c.opts.agentType === 'triage-fable-architect') && !logs.some(l => l.includes('Escalating to Fable')))
  chk('S26a: the step is its own escalation entry, deep -> deep@max', escChain(result) === 'deep->deep@max' && result.escalations[0].id === 'core')
  chk('S26a: green after ONE round; subtask reports deep with 2 attempts',
    result.failed === false && result.remediation.rounds === 1 &&
    result.subtasks[0].tier === 'deep' && result.subtasks[0].attempts === 2)
}

// (b) deep@high → ESCALATE → deep@max still fails (a plain FIX counts) → Fable, announced first.
{
  const { result, events, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { effort: 'high' })] },
    {
      'deep:': ['did core'],
      'verify:reviewer': [REVIEW_ESCALATE],
      'redo:deep@max:': ['redone at max'],
      'verify:re-review': ['FIX: core.js still drops the edge case', 'PASS'],
      'redo:fable:': ['fable fixed it'],
    })
  const iMax = events.indexOf('agent:redo:deep@max:core')
  const iFable = events.indexOf('agent:redo:fable:core')
  const iWarn = events.findIndex(e => e.startsWith('log:⚠ Escalating to Fable: core'))
  const fable = calls.find(c => c.label === 'redo:fable:core')
  chk('S26b: the plan ran deep at effort high, then deep@max, then Fable — in that order',
    (calls.find(c => c.label === 'deep:core') || { opts: {} }).opts.effort === 'high' && iMax > 0 && iFable > iMax)
  chk('S26b: Fable ran on triage-fable-architect', fable && fable.opts.agentType === 'triage-fable-architect')
  chk('S26b: ⚠ Escalating to Fable printed AFTER deep@max and BEFORE the Fable spawn', iWarn > iMax && iWarn < iFable)
  chk('S26b: the Fable brief carries the deep@max attempt\'s failure feedback', !!fable && fable.prompt.includes('still drops the edge case'))
  chk('S26b: escalations = deep->deep@max, then deep@max->fable', escChain(result) === 'deep->deep@max,deep@max->fable')
  chk('S26b: the Fable round is re-verified; final green on fable with 3 attempts',
    countCalls(calls, 'verify:re-review') === 2 && result.failed === false && result.remediation.rounds === 2 &&
    result.subtasks[0].tier === 'fable' && result.subtasks[0].attempts === 3)
}

// (c) the plan already set effort:'max' on the deep subtask → straight to Fable.
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { effort: 'max' })] },
    {
      'deep:': ['did core at max'],
      'verify:reviewer': [REVIEW_ESCALATE],
      'redo:fable:': ['fable did it'],
      'verify:re-review': ['PASS'],
    })
  chk('S26c: no extra deep@max step — deep-reasoner ran once (the plan\'s own max attempt)',
    countCalls(calls, 'redo:deep@max:') === 0 && calls.filter(c => c.opts.agentType === 'triage-deep-reasoner').length === 1)
  chk('S26c: straight to Fable, announced', countCalls(calls, 'redo:fable:core') === 1 && logs.some(l => l.startsWith('⚠ Escalating to Fable: core')))
  chk('S26c: one escalation, recorded from the max rung', escChain(result) === 'deep@max->fable')
  chk('S26c: one round, green on fable', result.remediation.rounds === 1 && result.failed === false && result.subtasks[0].tier === 'fable')
}

// (d) Fable unavailable after the deep@max step. Contract: the unavailable→deep@max
// fallback is SKIPPED (deep@max is the attempt that just failed), logged, and recorded as
// fable->none; nothing new ran, so there is no re-verify and the deep@max verdict stands.
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'])] },
    {
      'deep:': ['did core'],
      'verify:reviewer': [REVIEW_ESCALATE],
      'redo:deep@max:': ['redone at max'],
      'verify:re-review': ['FIX: core.js still wrong'],
      'redo:fable:': [null],
      'redo:deep←fable:': ['MUST NOT RUN'],
    })
  chk('S26d: deep@max ran exactly once — the fallback did not re-run it',
    deepMaxCalls(calls).length === 1 && countCalls(calls, 'redo:deep←fable:') === 0)
  chk('S26d: Fable was announced and attempted once; the skip is logged',
    countCalls(calls, 'redo:fable:core') === 1 && logs.some(l => l.startsWith('⚠ Escalating to Fable: core')) &&
    logs.some(l => l.includes('Fable unavailable') && l.includes('NOT re-run')))
  chk('S26d: escalations record the skip (to:none), so the report never reads as if Fable ran',
    escChain(result) === 'deep->deep@max,deep@max->fable,fable->none')
  chk('S26d: no re-verify of unchanged work — the deep@max verdict stands, failed loudly',
    countCalls(calls, 'verify:re-review') === 1 && result.failed === true && result.review.verdict === 'FIX')
  chk('S26d: subtask keeps its deep@max output: deep, 2 attempts, 2 rounds',
    result.subtasks[0].tier === 'deep' && result.subtasks[0].attempts === 2 && result.remediation.rounds === 2)

  // Same contract from the other entry: a plan-time fable subtask whose Execute spawn fell
  // back to deep@max, then ESCALATEd → Fable again (no extra max step: it already ran at
  // max) → unavailable → no second deep@max.
  const { result: r2, calls: c2 } = await run(
    { subtasks: [ST('arch', 'fable', ['x.js'])] },
    {
      'fable:': [null],
      'deep←fable:': ['did it on deep at max'],
      'verify:reviewer': ['ESCALATE: x.js is wrong'],
      'redo:fable:': [null],
      'redo:deep←fable:': ['MUST NOT RUN'],
      'verify:re-review': ['ESCALATE: x.js is wrong'],
    })
  chk('S26d: after the Execute fallback, deep@max still runs only once in total',
    deepMaxCalls(c2).length === 1 && countCalls(c2, 'redo:deep←fable:') === 0 && countCalls(c2, 'redo:fable:arch') === 1)
  chk('S26d: fallback, re-escalation and skip all on record',
    escChain(r2) === 'fable->deep,deep@max->fable,fable->none' && r2.failed === true)
}

// (e) a plain FIX on a below-max deep attempt is a same-rung retry — no deep@max step.
{
  const { result, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'])] },
    {
      'deep:': ['did core'],
      'verify:reviewer': ['FIX: core.js off by one'],
      'redo:': ['fixed'],
      'verify:re-review': ['PASS'],
    })
  chk('S26e: FIX retries deep at the plan\'s effort, not max, with no escalation entry',
    countCalls(calls, 'redo:core') === 1 && (calls.find(c => c.label === 'redo:core') || { opts: { effort: '?' } }).opts.effort === undefined &&
    deepMaxCalls(calls).length === 0 && result.escalations.length === 0 && result.failed === false)
}

// (f) round 2 is targeted: when the post-deep@max failure names only ANOTHER subtask's
// file, the deep@max subtask is not sent to Fable (its one extra round would be wasted).
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js']), ST('ui', 'builder', ['ui.js'])] },
    {
      'deep:': ['did core'],
      'builder:': ['did ui'],
      'verify:reviewer': ['ESCALATE: the approach is wrong overall'],
      'redo:deep@max:': ['core at max'],
      'redo:ui': ['ui on deep'],
      'verify:re-review': ['FIX: ui.js still renders nothing'],
    })
  chk('S26f: round 1 took core to deep@max and ui one tier up',
    escChain(result) === 'deep->deep@max,builder->deep' && deepMaxCalls(calls).length === 1)
  chk('S26f: failure pinned on ui.js only → no Fable spawn, one round, failed loudly',
    !calls.some(c => c.opts.agentType === 'triage-fable-architect') && result.remediation.rounds === 1 &&
    result.failed === true && logs.some(l => l.includes('attributed only to other subtasks')))
}


// ════════════════════════ Wave 12: levels × vendors ════════════════════════
const LV = (id, level, files, extra = {}) =>
  Object.assign({ id, brief: `do ${id}`, level, files, acceptance: 'works' }, extra)
const extCalls = calls => calls.filter(c => c.opts.agentType === 'triage-external')
const firstLine = c => (c ? String(c.prompt).split('\n')[0] : '')
const GREEN = { 'verify:objective-check': ['ok\nCHECKRC 0'] }

// ---- Scenario 27: `level` is the field; `tier` is its alias; both given must agree.
{
  const { result, calls } = await run(
    { subtasks: [LV('a', 'deep', ['a.js']), ST('b', 'builder', ['b.js'], { level: 'builder' })], checks: ['make test'], review: 'never' },
    { 'deep:': ['did a'], 'builder:': ['did b'], ...GREEN })
  chk('S27: level:"deep" runs on triage-deep-reasoner', calls.find(c => c.label === 'deep:a').opts.agentType === 'triage-deep-reasoner')
  chk('S27: tier and level both given and equal is accepted', calls.find(c => c.label === 'builder:b').opts.agentType === 'triage-builder')
  chk('S27: report carries level + vendor + legacy tier name',
    result.subtasks.every(x => x.vendor === 'claude') && result.subtasks[0].level === 'deep' && result.subtasks[0].tier === 'deep')

  const conflict = await runExpectingThrow({ subtasks: [ST('t1', 'builder', ['a.js'], { level: 'deep' })] })
  chk('S27: tier:"builder" + level:"deep" throws before any spawn',
    conflict.threw && /level "deep" and tier "builder" disagree/.test(conflict.message) && conflict.calls.length === 0)
  const unknown = await runExpectingThrow({ subtasks: [LV('t1', 'wizard', ['a.js'])] })
  chk('S27: unknown level throws, naming the field', unknown.threw && unknown.message.includes('subtasks[0].level must be one of quick|builder|deep|top') && unknown.calls.length === 0)
  const none = await runExpectingThrow({ subtasks: [{ brief: 'b', acceptance: 'works' }] })
  chk('S27: no level and no tier throws', none.threw && none.message.includes('level (or its alias tier)') && none.calls.length === 0)
  const oldName = await runExpectingThrow({ subtasks: [LV('t1', 'fable', ['a.js'], { tier: 'deep' })] })
  chk('S27: alias vs level conflict (level fable = top, tier deep) throws', oldName.threw && oldName.message.includes('disagree') && oldName.calls.length === 0)
}

// ---- Scenario 28: the legacy alias fable = top on Claude.
{
  const { result, calls, logs } = await run(
    { subtasks: [ST('f', 'fable', ['f.js'])], checks: ['make test'], review: 'never' },
    { 'fable:': ['fable did f'], ...GREEN })
  const f = result.subtasks.find(x => x.id === 'f')
  chk('S28: tier:"fable" = level top on claude, via runFable (announced)',
    f.level === 'top' && f.vendor === 'claude' && f.tier === 'fable' &&
    calls.find(c => c.label === 'fable:f').opts.agentType === 'triage-fable-architect' && logs.some(l => l.startsWith('⚠ Escalating to Fable: f')))
  const both = await run(
    { subtasks: [ST('f', 'fable', [], { level: 'top' })], checks: ['make test'], review: 'never' },
    { 'fable:': ['ok'], ...GREEN })
  chk('S28: an alias and its expansion given together agree', both.result.subtasks.map(x => x.tier).join() === 'fable')
  const clash = await runExpectingThrow({ subtasks: [ST('f', 'fable', [], { vendor: 'codex' })] })
  chk('S28: tier:"fable" with vendor:"codex" throws (the alias implies claude)',
    clash.threw && clash.message.includes('implies vendor claude') && clash.calls.length === 0)
}

// ---- Scenario 29: plan-level vendor default.
{
  const { result, calls } = await run(
    { vendor: 'codex', subtasks: [LV('b', 'builder', ['b.js']), LV('d', 'deep', ['d.js'], { vendor: 'claude' })], checks: ['make test'], review: 'never' },
    { 'codex:': [EXT('codex did b')], 'deep:': ['did d'], ...GREEN })
  chk('S29: a subtask without vendor takes the plan default (codex)',
    extCalls(calls).length === 1 && firstLine(extCalls(calls)[0]) === 'VENDOR=codex LEVEL=builder')
  chk('S29: a subtask vendor overrides the plan default', calls.find(c => c.label === 'deep:d').opts.agentType === 'triage-deep-reasoner')
  chk('S29: report shows both vendors', result.subtasks.map(x => `${x.id}=${x.vendor}`).join() === 'b=codex,d=claude')
}

// ---- Scenario 30: an unknown vendor throws before any spawn (subtask or plan level).
{
  const sub = await runExpectingThrow({ subtasks: [LV('t1', 'builder', ['a.js'], { vendor: 'gemini' })] })
  chk('S30: unknown subtask vendor throws before any spawn',
    sub.threw && sub.message.includes('subtasks[0].vendor must be one of claude|codex|agy (got "gemini")') && sub.calls.length === 0)
  const plan = await runExpectingThrow({ vendor: 'openai', subtasks: [LV('t1', 'builder', ['a.js'])] })
  chk('S30: unknown plan vendor throws before any spawn',
    plan.threw && plan.message.includes('args.vendor must be one of') && plan.calls.length === 0)
  chk('S30: the usage text advertises level and vendor', /level: quick\|builder\|deep\|top/.test(plan.message) && /vendor\?:/.test(plan.message))
  // Wave 31b: agy is a plan vendor (S79-S84); vendor names stay exact (case-sensitive).
  const agy = await runExpectingThrow({ subtasks: [LV('t1', 'builder', ['a.js'], { vendor: 'Agy' })] })
  const planAgy = await runExpectingThrow({ vendor: 'AGY', subtasks: [LV('t1', 'builder', ['a.js'])] })
  chk('S30: a vendor that only resembles agy ("Agy", "AGY") is refused as unknown (subtask and plan level) before any spawn',
    agy.threw && agy.message.includes('subtasks[0].vendor must be one of claude|codex|agy (got "Agy")') && agy.calls.length === 0 &&
    planAgy.threw && planAgy.message.includes('args.vendor must be one of claude|codex|agy (got "AGY")') && planAgy.calls.length === 0)
}

// ---- Scenario 32: codex routing — triage-external, the exact header line, the brief
// after it, and the wrapper's OWN effort left at its default.
{
  const { result, calls } = await run(
    { subtasks: [LV('c1', 'builder', ['c.js'], { vendor: 'codex', effort: 'medium' }), LV('c2', 'quick', ['q.js'], { vendor: 'codex' })], checks: ['make test'], review: 'never' },
    { 'codex:': ['EXTERNAL (codex · build · exit 0)\nCHANGED FILES: c.js'], ...GREEN })
  const c1 = calls.find(c => c.label === 'codex:builder:c1')
  const c2 = calls.find(c => c.label === 'codex:quick:c2')
  chk('S32: codex subtask spawns triage-external', !!c1 && c1.opts.agentType === 'triage-external' && c2.opts.agentType === 'triage-external')
  chk('S32: exact header line with EFFORT when the plan set one', firstLine(c1) === 'VENDOR=codex LEVEL=builder EFFORT=medium')
  chk('S32: EFFORT omitted when the plan set none', firstLine(c2) === 'VENDOR=codex LEVEL=quick')
  chk('S32: the header is followed by a blank line, the boundary attestation, a blank line and the full brief',
    c1.prompt.startsWith(`VENDOR=codex LEVEL=builder EFFORT=medium\n\n${ATTEST}\n\ndo c1\n`) && c1.prompt.includes('Acceptance criteria: works'))
  chk('S32: the Haiku wrapper runs at its own effort (EFFORT is the external model\'s)', c1.opts.effort === undefined)
  chk('S32: no Claude worker spawned for the codex subtasks',
    !calls.some(c => c.opts.phase === 'Execute' && c.opts.agentType !== 'triage-external'))
  chk('S32: report: ok on codex', result.subtasks.every(x => x.vendor === 'codex' && x.status === 'ok') && result.subtasks[0].tier === 'codex:builder')
}

// ---- Scenario 33: danger on codex is ALLOWED, lifted to >= deep and effort >= high.
{
  const { calls, logs, result } = await run(
    {
      vendor: 'codex',
      subtasks: [
        LV('q', 'quick', ['q.js'], { danger: true, effort: 'low' }),
        LV('b', 'builder', ['b.js'], { danger: true }),
        LV('m', 'deep', ['m.js'], { danger: true, effort: 'max' }),
        LV('x', 'deep', ['x.js'], { danger: true, effort: 'xhigh' }),
        LV('t', 'top', ['t.js'], { danger: true }),
      ],
      checks: ['make test'], review: 'never',
    },
    { 'codex:': [EXT('did it')], ...GREEN })
  const hdr = id => firstLine(calls.find(c => c.label.startsWith('codex:') && c.label.endsWith(`:${id}`)))
  chk('S33: codex+danger quick@low → deep at effort high (still on codex)', hdr('q') === 'VENDOR=codex LEVEL=deep EFFORT=high')
  chk('S33: codex+danger builder, effort unset → deep at effort high', hdr('b') === 'VENDOR=codex LEVEL=deep EFFORT=high')
  chk('S33: an explicit max is kept', hdr('m') === 'VENDOR=codex LEVEL=deep EFFORT=max')
  chk('S33: an explicit xhigh is kept', hdr('x') === 'VENDOR=codex LEVEL=deep EFFORT=xhigh')
  chk('S33: top keeps its level; unset effort floors to xhigh, never lowered to high', hdr('t') === 'VENDOR=codex LEVEL=top EFFORT=xhigh')
  chk('S33: every danger subtask ran on codex (5 external spawns, no Claude worker)',
    extCalls(calls).length === 5 && !calls.some(c => c.opts.phase === 'Execute' && c.opts.agentType !== 'triage-external'))
  chk('S33: the lift is logged for the changed subtasks only',
    logs.some(l => l.includes('Danger-zone routing') && l.includes('"q"') && l.includes('codex:deep@high')) &&
    !logs.some(l => l.includes('Danger-zone routing') && (l.includes('"m"') || l.includes('"x"'))))
  chk('S33: the report shows the lifted level', result.subtasks.find(x => x.id === 'q').level === 'deep')
}

// ---- Scenario 35: an external spawn with no work (null, UNAVAILABLE, REFUSED) reruns
// the SAME level on Claude — never the same vendor again, never a climb.
{
  const { result, calls, logs } = await run(
    {
      vendor: 'codex',
      subtasks: [LV('q', 'quick', ['q.js']), LV('b', 'builder', ['b.js']), LV('d', 'deep', ['d.js']), LV('t', 'top', ['t.js'])],
      checks: ['make test'], review: 'never',
    },
    {
      'codex:quick:': [null],
      'codex:builder:': ['REFUSED: /x is under a deny-listed repo'],
      'codex:deep:': ['UNAVAILABLE: codex exited 4 (rate limited)'],
      'codex:top:': [null],
      'quick←codex:': ['q on Claude'],
      'builder←codex:': ['b on Claude'],
      'deep←codex:': ['d on Claude'],
      'fable:': ['t on Fable'],
      ...GREEN,
    })
  const lbl = l => calls.find(c => c.label === l)
  chk('S35: null quick → triage-quick-task', lbl('quick←codex:q').opts.agentType === 'triage-quick-task')
  chk('S35: REFUSED builder → triage-builder', lbl('builder←codex:b').opts.agentType === 'triage-builder')
  chk('S35: UNAVAILABLE deep → triage-deep-reasoner', lbl('deep←codex:d').opts.agentType === 'triage-deep-reasoner')
  chk('S35: null top → Fable, only via runFable (announced first)',
    lbl('fable:t').opts.agentType === 'triage-fable-architect' &&
    logs.some(l => l.startsWith('⚠ Escalating to Fable: t')))
  chk('S35: exactly one external spawn per subtask (no sideways retry)', extCalls(calls).length === 4)
  chk('S35: each fallback logged as codex→claude',
    ['q', 'b', 'd', 't'].every(id => logs.some(l => l.includes('codex→claude') && l.includes(` ${id} `))))
  chk('S35: escalations record <vendor>:<level> -> same-level Claude rung',
    escChain(result).split(',').sort().join() === ['codex:quick->quick', 'codex:builder->builder', 'codex:deep->deep', 'codex:top->fable'].sort().join())
  chk('S35: all ok on Claude at the planned level',
    result.subtasks.map(x => `${x.id}:${x.tier}:${x.status}`).join() === 'q:quick:ok,b:builder:ok,d:deep:ok,t:fable:ok')
  chk('S35: external.codex: routed all, ranExternally none',
    JSON.stringify(result.external.codex.routed) === '["q","b","d","t"]' && result.external.codex.ranExternally.length === 0 &&
    result.external.codex.returnedToClaude.length === 4)
}

// ---- Scenario 36: an external result that FAILS verification goes onto the Claude
// ladder from its level (redoStep) — never a second external spawn.
{
  // (a) plain objective FAIL on codex builder → Claude builder with the failure text.
  const { result, calls } = await run(
    { subtasks: [LV('b', 'builder', ['b.js'], { vendor: 'codex' })], checks: ['make test'], review: 'never' },
    { 'codex:': [EXT('did b')], 'verify:objective-check': ['b.js broke\nCHECKRC 1'], 'redo:': ['fixed on Claude'], 'verify:recheck': ['ok\nCHECKRC 0'] })
  chk('S36a: redo ran on triage-builder with the failure text',
    calls.find(c => c.label === 'redo:b').opts.agentType === 'triage-builder' && calls.find(c => c.label === 'redo:b').prompt.includes('b.js broke'))
  chk('S36a: never a second external spawn', extCalls(calls).length === 1)
  chk('S36a: escalation codex:builder -> builder; ranExternally still credits codex',
    escChain(result) === 'codex:builder->builder' && result.external.codex.ranExternally.includes('b') &&
    result.external.codex.returnedToClaude.includes('b→builder'))
  chk('S36a: green, on Claude builder, 2 attempts',
    result.failed === false && result.subtasks[0].tier === 'builder' && result.subtasks[0].attempts === 2)

  // (b) reviewer ESCALATE on codex deep at max → Claude deep@max (an external max is NOT
  // an Opus@max attempt, so Fable is not next).
  const { result: r2, calls: c2, logs: l2 } = await run(
    { subtasks: [LV('d', 'deep', ['d.js'], { vendor: 'codex', effort: 'max' })] },
    { 'codex:': [EXT('did d')], 'verify:reviewer': ['ESCALATE: d.js approach wrong'], 'redo:deep@max:': ['redone'], 'verify:re-review': ['PASS'] })
  chk('S36b: ESCALATE on codex deep@max → Claude deep@max, not Fable',
    deepMaxCalls(c2).length === 1 && deepMaxCalls(c2)[0].label === 'redo:deep@max:d' &&
    !c2.some(c => c.opts.agentType === 'triage-fable-architect') && !l2.some(l => l.includes('Escalating to Fable')))
  chk('S36b: never a second external spawn; escalation codex:deep -> deep@max',
    extCalls(c2).length === 1 && escChain(r2) === 'codex:deep->deep@max' && r2.failed === false)

  // (c) ESCALATE on a codex builder subtask climbs the Claude ladder: builder -> deep.
  const { result: r3, calls: c3 } = await run(
    { subtasks: [LV('o', 'builder', ['o.js'], { vendor: 'codex' })] },
    { 'codex:': [EXT('did o')], 'verify:reviewer': ['ESCALATE: o.js wrong'], 'redo:': ['redone'], 'verify:re-review': ['PASS'] })
  chk('S36c: ESCALATE on codex builder → Claude deep, no second external spawn',
    c3.find(c => c.label === 'redo:o').opts.agentType === 'triage-deep-reasoner' && extCalls(c3).length === 1 &&
    escChain(r3) === 'codex:builder->deep')
}

// ---- Scenario 37: top on Claude is ONLY ever spawned through runFable (announced);
// top on codex is an external spawn, and no Fable is involved.
{
  const { calls, events } = await run(
    { subtasks: [LV('t', 'top', ['t.js']), LV('c', 'top', ['c.js'], { vendor: 'codex' })], checks: ['make test'], review: 'never' },
    { 'fable:': ['fable did t'], 'codex:': [EXT('codex did c')], ...GREEN })
  const fableCalls = calls.filter(c => c.opts.agentType === 'triage-fable-architect')
  const iWarn = events.indexOf('log:⚠ Escalating to Fable: t — do t')
  chk('S37: exactly one Fable spawn, labelled by runFable, announced before it',
    fableCalls.length === 1 && fableCalls[0].label === 'fable:t' && iWarn >= 0 && iWarn < events.indexOf('agent:fable:t'))
  chk('S37: top on codex is one triage-external spawn with LEVEL=top, and is not announced as Fable',
    extCalls(calls).length === 1 && firstLine(extCalls(calls)[0]) === 'VENDOR=codex LEVEL=top' &&
    !events.some(e => e.startsWith('log:⚠ Escalating to Fable: c')))
}

// ---- Scenario 38: crossReview modes — codex only.
{
  const { result, logs } = await run(
    { subtasks: [LV('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never', crossReview: 'codex' },
    { 'builder:': ['did t1'], ...GREEN,
      'verify:cross-review:codex': ['CROSS-REVIEW (codex · review · exit 0)\ncodex finding'] })
  chk('S38: still advisory — verdict unchanged', result.failed === false && result.remediation === null)
  chk('S38: success logged naming codex', logs.some(l => l.includes('Cross-review returned findings from codex')))

  const { result: r2, logs: l2 } = await run(
    { subtasks: [LV('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never', crossReview: true },
    { 'builder:': ['did t1'], ...GREEN, 'verify:cross-review:codex': [null] })
  chk('S38: codex unavailable → ran false, no findings; loud log names it',
    r2.crossReview.ran === false && Object.keys(r2.crossReview.findings).length === 0 &&
    l2.some(l => l.includes('no findings from codex')))

  const { calls: c3, result: r3 } = await run(
    { subtasks: [LV('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never', crossReview: 'codex' },
    { 'builder:': ['did t1'], ...GREEN, 'verify:cross-review:codex': ['CROSS-REVIEW (codex · review · exit 0)\ncodex finding'] })
  chk('S38: crossReview "codex" → one codex spawn only',
    c3.filter(c => c.opts.agentType === 'triage-cross-reviewer').length === 1 && firstLine(c3.find(c => c.label === 'verify:cross-review:codex')) === 'VENDOR=codex' &&
    Object.keys(r3.crossReview.findings).join() === 'codex')

  const { calls: c4 } = await run(
    { subtasks: [LV('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never', crossReview: true },
    { 'builder:': ['did t1'], ...GREEN, 'verify:cross-review': ['codex finding'] })
  chk('S38: crossReview true now means codex (one spawn)',
    c4.filter(c => c.opts.agentType === 'triage-cross-reviewer').map(c => c.label).join() === 'verify:cross-review:codex')
  const { calls: c5, result: r5 } = await run(
    { subtasks: [LV('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never', crossReview: false },
    { 'builder:': ['did t1'], ...GREEN })
  chk('S38: crossReview false → no spawn, no field', !c5.some(c => c.opts.agentType === 'triage-cross-reviewer') && r5.crossReview === undefined)
}

// ---- Scenario 39: report().external counts per vendor (codex only).
{
  const { result } = await run(
    {
      subtasks: [
        LV('o', 'builder', ['o.js'], { vendor: 'codex' }),
        LV('c', 'builder', ['c.js'], { vendor: 'codex' }),
        LV('n', 'deep', ['n.js'], { vendor: 'codex' }),
        LV('k', 'quick', ['k.js']),
      ],
      checks: ['make test'], review: 'never',
    },
    { 'codex:builder:': [EXT('did it')], 'codex:deep:': [null], 'deep←codex:': ['n on Claude'], 'quick:': ['did k'], ...GREEN })
  chk('S39: external.codex counts every codex subtask, across levels',
    JSON.stringify(result.external.codex) === JSON.stringify({ routed: ['o', 'c', 'n'], ranExternally: ['o', 'c'], returnedToClaude: ['n→deep'], refused: [],
      unavailable: [{ id: 'n', reason: 'spawn returned nothing', kind: 'no-reply' }] }))
  chk('S39: external is keyed by codex only', Object.keys(result.external).join() === 'codex')

  const { result: r2 } = await run(
    { subtasks: [LV('k', 'quick', ['k.js'])], checks: ['make test'], review: 'never' },
    { 'quick:': ['did k'], ...GREEN })
  chk('S39: an all-Claude plan has no external field', r2.external === undefined)
}

// ════ Wave 13B: inline build bake-offs (args.bakeoff) ═══════════════════════
// The config is the REAL `triage-tiers.sh --bakeoff-json` output (what the orchestrator
// passes verbatim); each scenario overrides the tuning fields it depends on, so a later
// retune of config/tiers.json cannot silently change what these assert.
const BO_REAL = JSON.parse(execFileSync(join(here, '..', 'scripts', 'triage-tiers.sh'), ['--bakeoff-json'],
  { env: Object.assign({}, process.env, { TRIAGE_TIERS: join(here, '..', 'config', 'tiers.json') }), encoding: 'utf8' }))
const clone = o => JSON.parse(JSON.stringify(o))
// The challengers are fixed HERE (not the shipped tuning), so a retune of
// config/tiers.json cannot change which challenger a scenario sees.
const FIXED_CHALLENGERS = {
  builder: { codex: [{ model: 'gpt-6-sol', effort: 'medium' }], claude: [{ model: 'claude-sonnet-5', effort: 'high' }] },
  deep: { codex: [{ model: 'gpt-6-sol', effort: 'medium' }, { model: 'gpt-6-astra', effort: 'high' }],
    claude: [{ model: 'claude-opus-5-5', effort: 'medium' }, { model: 'claude-sonnet-5', effort: 'high' }] },
  top: { codex: [{ model: 'gpt-6-astra', effort: 'xhigh' }], claude: [] },
}
function BO(tuning = {}, extra = {}) {
  const config = clone(BO_REAL)
  Object.assign(config.tuning, { sampleRate: 1, challengerMix: { codex: 1, claude: 0 }, pauseAtWeeklyPct: 80, challengers: clone(FIXED_CHALLENGERS) }, tuning)
  return Object.assign({ config, seed: 'seed-1', repo: '/r/repo', outDir: '/o/bake', weeklyPct: 10 }, extra)
}
// The sampling hash, restated: FNV-1a 32-bit over seed \0 id \0 brief (unit interval).
function fnvT(s) { let h = 0x811c9dc5; for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 0x01000193) >>> 0 } return h >>> 0 }
const drawT = s => fnvT(s) / 4294967296
function seedWhere(pred, id, brief) {
  for (let i = 0; i < 10000; i++) if (pred(drawT(`sd${i}\0${id}\0${brief}`))) return `sd${i}`
  throw new Error('no seed found')
}
// A scripted triage-compare: statuses per label, plus overrides per candidate/result.
const DIFF = '1 file changed, 2 insertions(+)'
function CMP(statuses, over = {}) {
  return (name, a) => Object.assign({
    base: 'HEAD', sha: 'a'.repeat(40), leak: false, baseMoved: false, graded: true,
    candidates: a.candidates.map(c => Object.assign({
      label: c.label, vendor: c.vendor, level: c.level, model: c.model || null, effort: c.effort || null,
      status: statuses[c.label], applies: ['pass', 'fail'].includes(statuses[c.label]) ? true : null,
      rc: statuses[c.label] === 'pass' ? 0 : statuses[c.label] === 'fail' ? 1 : null,
      diffstat: ['pass', 'fail'].includes(statuses[c.label]) ? DIFF : null,
      patch: ['pass', 'fail'].includes(statuses[c.label]) ? `${a.outDir}/${c.label}.patch` : null,
      outTokens: null, totalTokens: c.vendor === 'codex' ? 1234 : null, seconds: c.vendor === 'codex' ? 56 : null, selfRc: 0, tail: 'x',
    }, (over.cand || {})[c.label] || {})),
  }, over.result || {})
}
// The dirty check's reply for a clean tree in the session repo, and stage-worktree.sh
// apply's reply for the patch the prompt names (a function of the prompt: the
// workflow requires the relayed patch to be the one it asked for).
// The clean check's reply: the tagged stdout of triage-exec's one command (cleanCheckCmd()).
// A function of the prompt: one `CLEANCHECK path` line per path the command asks about
// (its `for q in '…' …; do` list; state from opts.paths, default tracked), then the
// stage-link owner's answer (`link --check`): its exit (opts.linkRc) and its JSON line —
// opts.links accepted, opts.refused [{path, reason}] — or opts.linkcheck verbatim.
const askedOf = prompt => { const m = String(prompt).match(/for q in ((?:'[^']*' ?)+); do/); return m ? [...m[1].matchAll(/'([^']*)'/g)].map(x => x[1]) : [] }
const LINK_BASE = 'a'.repeat(40)
const LINKCHECK = (links = [], refused = []) => JSON.stringify({ step: 'link-check', base: LINK_BASE, links, refused })
const DIRTY = ({ porcelain = '', rc = 0, sessionTop = '/r/repo', repoTop = '/r/repo', now = '2026-10-05T12:00:00Z', paths = {}, links = [], refused = [], linkRc = 0, linkcheck } = {}) => prompt =>
  [`CLEANCHECK rc ${rc}`, ...porcelain.split('\n').filter(Boolean).map(l => `CLEANCHECK porcelain ${l}`),
    `CLEANCHECK sessionTop ${sessionTop}`, `CLEANCHECK repoTop ${repoTop}`, `CLEANCHECK now ${now}`,
    ...askedOf(prompt).map(q => `CLEANCHECK path ${paths[q] || 'tracked'} ${q}`),
    `CLEANCHECK linkrc ${linkRc}`, `CLEANCHECK linkcheck ${linkcheck != null ? linkcheck : linkRc === 0 ? LINKCHECK(links, refused) : ''}`, 'CLEANCHECK end'].join('\n')
const DIRTY_OK = DIRTY()
const patchOf = p => (p.match(/--patch '([^']+)'/) || [])[1]
const APPLIED = (over = {}) => p => Object.assign({ step: 'apply', ok: true, applied: true, method: 'plain', treeModified: true, patch: patchOf(p), rc: 0 }, over)
const CLEAN = { 'bakeoff:dirty:': [DIRTY_OK], 'bakeoff:apply:': [APPLIED()] }
const OWN = ['node test/t1.mjs']
const BST = (id, level, extra = {}) => LV(id, level, [`src/${id}.js`], Object.assign({ checks: [`node test/${id}.mjs`] }, extra))

// ---- Scenario 40: bakeoff absent → no compare, no bake-off fields (subtask checks
// accepted and otherwise inert); present → the fields always come back.
{
  const { result, workflows, calls } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never' },
    { 'builder:': ['did t1'], ...GREEN })
  chk('S40: no bakeoff → no triage-compare call', workflows.length === 0)
  chk('S40: no bakeoff → no bake-off agent', !calls.some(c => c.label.startsWith('bakeoff:')))
  chk('S40: no bakeoff → no bakeoffs/bakeoffSkipped/ingest fields',
    !('bakeoffs' in result) && !('bakeoffSkipped' in result) && !('ingest' in result))
  chk('S40: the subtask ran in place as before', countCalls(calls, 'builder:t1') === 1 && statusOf(result, 't1') === 'ok')
}

// ---- Scenario 41: the bakeoff entry contract throws before any spawn.
{
  const base = { subtasks: [BST('t1', 'builder')], checks: ['make test'] }
  const cases = [
    ['bakeoff not an object', { bakeoff: 'yes' }, 'args.bakeoff must be an object'],
    ['config missing', { bakeoff: Object.assign(BO(), { config: undefined }) }, 'args.bakeoff.config must be'],
    ['sampleRate 0', { bakeoff: BO({ sampleRate: 0 }) }, 'sampleRate'],
    ['sampleRate > 1', { bakeoff: BO({ sampleRate: 1.5 }) }, 'sampleRate'],
    ['challengerMix unknown vendor', { bakeoff: BO({ challengerMix: { agy: 1 } }) }, 'challengerMix'],
    ['challenger without effort', { bakeoff: BO({ challengers: { builder: { codex: [{ model: 'gpt-6-sol' }] } } }) }, 'challengers'],
    ['pauseAtWeeklyPct missing', { bakeoff: BO({ pauseAtWeeklyPct: undefined }) }, 'pauseAtWeeklyPct'],
    ['seed missing', { bakeoff: BO({}, { seed: '' }) }, 'args.bakeoff.seed'],
    ['relative repo', { bakeoff: BO({}, { repo: 'repo' }) }, 'args.bakeoff.repo'],
    ['outDir with a space', { bakeoff: BO({}, { outDir: '/o/b ake' }) }, 'args.bakeoff.outDir must be an absolute'],
    ['outDir inside repo', { bakeoff: BO({}, { outDir: '/r/repo/bake/' }) }, 'must be outside'],
    ['outDir == repo', { bakeoff: BO({}, { outDir: '/r/repo/' }) }, 'must be outside'],
    ['outDir contains repo', { bakeoff: BO({}, { outDir: '/r' }) }, 'must be outside'],
    ['weeklyPct a string', { bakeoff: BO({}, { weeklyPct: '81' }) }, 'weeklyPct'],
  ]
  for (const [name, extra, needle] of cases) {
    const r = await runExpectingThrow(Object.assign({}, base, extra))
    chk(`S41: ${name} → throws before any spawn`, r.threw && r.message.includes(needle) && r.calls.length === 0)
  }
  const r = await runExpectingThrow({ subtasks: [LV('t1', 'builder', ['a.js'], { checks: 'make test' })] })
  chk('S41: subtask checks not an array → throws', r.threw && r.message.includes('subtasks[0].checks') && r.calls.length === 0)
  const r2 = await runExpectingThrow({ subtasks: [LV('t1', 'builder', ['a.js'], { checks: ['ok', ' '] })] })
  chk('S41: subtask checks with an empty command → throws', r2.threw && r2.message.includes('subtasks[0].checks'))
}

// ---- Scenario 42: paused at weeklyPct >= pauseAtWeeklyPct (no sampling, logged).
{
  const { result, workflows, calls, logs } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({}, { weeklyPct: 80 }) },
    { ...CLEAN, 'builder:': ['did t1'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S42: weekly 80% at a pause of 80% → no compare', workflows.length === 0 && !calls.some(c => c.label.startsWith('bakeoff:')))
  chk('S42: paused is logged', logs.some(l => l.startsWith('Bake-off paused: weekly usage 80%')))
  chk('S42: bakeoffSkipped says paused; bakeoffs and ingest empty',
    JSON.stringify(result.bakeoffSkipped) === JSON.stringify([{ id: 't1', reason: 'paused' }]) && result.bakeoffs.length === 0 && result.ingest.length === 0)
  chk('S42: the subtask ran in place', countCalls(calls, 'builder:t1') === 1)
  const { workflows: w2 } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({}, { weeklyPct: 79.9 }) },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S42: weekly 79.9% → sampled', w2.length === 1)
}

// ---- Scenario 43: deterministic sampling — same seed, same decision; the threshold holds.
{
  const brief = 'do t1'
  const inS = seedWhere(u => u < 0.2, 't1', brief)
  const outS = seedWhere(u => u >= 0.2, 't1', brief)
  const plan = seed => ({ subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({ sampleRate: 0.2 }, { seed }) })
  const a = await run(plan(inS), { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  const b = await run(plan(inS), { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S43: a seed under the rate samples', a.workflows.length === 1 && a.result.bakeoffs.length === 1)
  chk('S43: same seed → same decision and challenger',
    b.workflows.length === 1 && JSON.stringify(a.workflows[0].args.candidates) === JSON.stringify(b.workflows[0].args.candidates))
  const c = await run(plan(outS), { ...CLEAN, 'builder:': ['did t1'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S43: a seed at/over the rate does not sample', c.workflows.length === 0 &&
    JSON.stringify(c.result.bakeoffSkipped) === JSON.stringify([{ id: 't1', reason: 'not-sampled' }]))
  // Vendor: challengerMix decides; an empty pool falls to the other vendor.
  const toClaude = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({ challengerMix: { codex: 0, claude: 1 } }) },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S43: challengerMix claude:1 → a claude challenger (from tuning, not the incumbent)',
    JSON.stringify(toClaude.workflows[0].args.candidates[1]) === JSON.stringify({ vendor: 'claude', level: 'builder', label: 'challenger', model: 'claude-sonnet-5', effort: 'high' }))
  const fallsOver = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never',
      bakeoff: BO({ challengerMix: { codex: 1, claude: 0 }, challengers: { builder: { codex: [], claude: [{ model: 'sonnet', effort: 'high' }] } } }) },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S43: codex pool empty → the claude challenger', fallsOver.workflows.length === 1 && fallsOver.workflows[0].args.candidates[1].vendor === 'claude')
  const cmpArgs = a.workflows[0].args
  chk('S43: compare args — repo, HEAD, own checks, outDir/<id>, parallel, files, brief, acceptance',
    cmpArgs.repo === '/r/repo' && cmpArgs.base === 'HEAD' && JSON.stringify(cmpArgs.checks) === JSON.stringify(OWN) &&
    cmpArgs.outDir === '/o/bake/t1' && cmpArgs.parallel === true && JSON.stringify(cmpArgs.files) === '["src/t1.js"]' &&
    cmpArgs.brief === 'do t1' && cmpArgs.acceptance === 'works')
  chk('S43: planned candidate = what runSubtask would spawn (no model; plan effort only)',
    JSON.stringify(cmpArgs.candidates[0]) === JSON.stringify({ vendor: 'claude', level: 'builder', label: 'planned' }))
  chk('S43: codex challenger from tuning', JSON.stringify(cmpArgs.candidates[1]) === JSON.stringify({ vendor: 'codex', level: 'builder', label: 'challenger', model: 'gpt-6-sol', effort: 'medium' }))
}

// ---- Scenario 44: ineligible subtasks run normally, with the reason recorded.
{
  // Multi-subtask plan: only subtasks with their OWN checks are eligible.
  const m = await run(
    { subtasks: [LV('a', 'builder', ['a.js']), LV('b', 'builder', ['b.js'])], checks: ['make test'], review: 'never', bakeoff: BO() },
    { 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S44: multi-subtask without own checks → no compare, reason no-own-checks', m.workflows.length === 0 &&
    m.result.bakeoffSkipped.every(s => s.reason === 'no-own-checks') && m.result.bakeoffSkipped.length === 2)
  // The only subtask: the plan's checks are its checks.
  const only = await run(
    { subtasks: [LV('a', 'builder', ['a.js'])], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S44: the only subtask uses the plan checks as its grade', only.workflows.length === 1 && JSON.stringify(only.workflows[0].args.checks) === '["make test"]')
  const noChecks = await run(
    { subtasks: [LV('a', 'builder', ['a.js'])], review: 'never', bakeoff: BO() },
    { 'builder:': ['did it'], 'verify:reviewer': ['PASS'] }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S44: no checks anywhere → no-checks', noChecks.workflows.length === 0 && noChecks.result.bakeoffSkipped[0].reason === 'no-checks')
  const noFiles = await run(
    { subtasks: [LV('a', 'builder', [], { checks: ['t'] })], checks: ['make test'], review: 'never', bakeoff: BO() },
    { 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S44: no files → no-files', noFiles.workflows.length === 0 && noFiles.result.bakeoffSkipped[0].reason === 'no-files')
  const noCh = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({ challengers: { builder: { codex: [], claude: [] } } }) },
    { 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S44: no challenger at the level → no-challenger', noCh.workflows.length === 0 && noCh.result.bakeoffSkipped[0].reason === 'no-challenger')
  // A challenger identical to the planned rung (codex deep, whatever the shipped levels name) is not a challenger.
  const same = await run(
    { subtasks: [BST('t1', 'deep', { vendor: 'codex' })], checks: ['make test'], review: 'never',
      bakeoff: BO({ challengers: { deep: { codex: [{ model: BO_REAL.levels.deep.codex.model, effort: BO_REAL.levels.deep.codex.effort }], claude: [] } } }) },
    { 'codex:deep:': [EXT('did it')], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S44: only challenger == planned (vendor, model, effort) → no-challenger', same.workflows.length === 0 && same.result.bakeoffSkipped[0].reason === 'no-challenger')
  const badId = await run(
    { subtasks: [BST('fix parser', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S44: an id that is not a path/ledger token → id-not-a-token', badId.workflows.length === 0 && badId.result.bakeoffSkipped[0].reason === 'id-not-a-token')
  // Dirty files: sampled, but git status shows the files modified → no compare, run in place.
  const dirty = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ porcelain: ' M src/t1.js\n' })], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  const dcall = dirty.calls.find(c => c.label === 'bakeoff:dirty:t1')
  chk('S44: dirty check runs git status --porcelain on exactly the subtask files',
    dcall && dcall.prompt.includes(`git -C '/r/repo' status --porcelain -- 'src/t1.js'`) && dcall.opts.agentType === 'triage-quick-task')
  chk('S44: dirty files → no compare, ran in place', dirty.workflows.length === 0 && countCalls(dirty.calls, 'builder:t1') === 1 && statusOf(dirty.result, 't1') === 'ok')
  chk('S44: dirty → bakeoffs outcome skipped with the reason',
    dirty.result.bakeoffs[0].outcome === 'skipped' && dirty.result.bakeoffs[0].reason === 'files modified in the tree' && dirty.result.bakeoffs[0].applied === null)
  const unknown = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:dirty:': [null], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S44: dirty check that returns nothing (twice) counts as dirty: dirty check unavailable', unknown.workflows.length === 0 && unknown.result.bakeoffs[0].reason === 'dirty check unavailable' &&
    countCalls(unknown.calls, 'bakeoff:dirty:t1') === 2)
  const nonzero = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ rc: 128 })], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S44: dirty check with a non-zero rc counts as dirty (dirty check failed, not retried)', nonzero.workflows.length === 0 &&
    nonzero.result.bakeoffs[0].reason === 'dirty check failed' && countCalls(nonzero.calls, 'bakeoff:dirty:t1') === 1)
}

// ---- Scenario 45: danger — a codex challenger must clear the codex danger floor
// (effort >= high); a sub-floor one is excluded, never lifted.
{
  const subFloorOnly = BO({ challengers: { deep: { codex: [{ model: 'gpt-6-sol', effort: 'medium' }], claude: [] } } })
  const r = await run(
    { subtasks: [BST('core', 'deep', { danger: true })], checks: ['make test'], review: 'never', bakeoff: subFloorOnly },
    { ...CLEAN, 'deep:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S45: danger + only sub-floor codex challengers → no-challenger, no compare',
    r.workflows.length === 0 && r.result.bakeoffSkipped[0].reason === 'no-challenger')
  const r2 = await run(
    { subtasks: [BST('core', 'deep')], checks: ['make test'], review: 'never', bakeoff: subFloorOnly },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S45: the same challenger is fine for non-danger work', r2.workflows.length === 1)
  const mixed = BO({ challengers: { deep: { codex: [{ model: 'gpt-6-sol', effort: 'medium' }, { model: 'gpt-6-astra', effort: 'high' }], claude: [] } } })
  let allAtFloor = true
  for (let i = 0; i < 12; i++) {
    const x = await run(
      { subtasks: [BST('core', 'deep', { danger: true })], checks: ['make test'], review: 'never', bakeoff: Object.assign(clone(mixed), { seed: `s${i}` }) },
      { ...CLEAN, ...GREEN, 'verify:reviewer': ['PASS'] }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
    const ch = x.workflows[0] && x.workflows[0].args.candidates[1]
    if (!ch || ch.model !== 'gpt-6-astra' || ch.effort !== 'high') allAtFloor = false
  }
  chk('S45: danger → only the at-floor codex challenger is ever picked (12 seeds)', allAtFloor)
}

// ---- Scenario 46: planned passes → the planned patch is applied; nothing runs in place.
{
  const { result, calls, workflows, events } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  const ap = calls.find(c => c.label === 'bakeoff:apply:t1')
  chk('S46: one compare, then stage-worktree.sh apply of the planned patch',
    workflows.length === 1 && ap && ap.prompt.includes(`~/.claude/scripts/stage-worktree.sh apply --repo '/r/repo' --patch '/o/bake/t1/planned.patch'`) &&
    ap.opts.agentType === 'triage-quick-task')
  chk('S46: apply comes after the compare', events.findIndex(e => e.startsWith('workflow:triage-compare')) >= 0 &&
    events.indexOf('agent:bakeoff:apply:t1') > events.findIndex(e => e.startsWith('workflow:triage-compare')))
  chk('S46: no in-place worker spawn', countCalls(calls, 'builder:') === 0)
  chk('S46: the applied result is verified like any other', countCalls(calls, 'verify:objective-check') === 1 && result.failed === false && result.incomplete === false)
  chk('S46: subtask ok, planned rung, 1 attempt', JSON.stringify(result.subtasks[0]) === JSON.stringify({ id: 't1', tier: 'builder', level: 'builder', vendor: 'claude', status: 'ok', attempts: 1 }))
  const b = result.bakeoffs[0]
  chk('S46: bakeoffs record', JSON.stringify(b) === JSON.stringify({ id: 't1', challenger: { vendor: 'codex', model: 'gpt-6-sol', effort: 'medium' },
    outcome: 'planned', compareOutDir: '/o/bake/t1', applied: 'planned', candidates: [{ label: 'planned', status: 'pass' }, { label: 'challenger', status: 'fail' }] }))
  const ing = result.ingest[0]
  chk('S46: one ingest entry: file under the compare outDir, ready-to-run cmd with --applied planned',
    result.ingest.length === 1 && ing.id === 't1' && ing.file === '/o/bake/t1/compare-result.json' &&
    ing.cmd === `~/.claude/scripts/parity-report.sh ingest-compare --result '/o/bake/t1/compare-result.json' --repo-name repo --level builder --source inline --task t1 --run bake:t1 --applied planned`)
  chk('S46: ingest result is compact — scores and ids only (no patch, tail, diffstat)',
    ing.result.candidates.length === 2 && ing.result.candidates.every(c => !('patch' in c) && !('tail' in c) && !('diffstat' in c)) &&
    ing.result.candidates[1].totalTokens === 1234 && ing.result.leak === false && ing.result.sha === 'a'.repeat(40))
}

// ---- Scenario 47: planned fails, challenger passes → the challenger's patch (⚠ fallback);
// if it then fails verification, redoStep() sends it to Claude at its level.
{
  const { result, calls, logs } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'fail', challenger: 'pass' }))
  chk('S47: the ⚠ fallback line is logged', logs.includes(`⚠ Bake-off fallback: "t1" planned builder failed, challenger codex gpt-6-sol@medium passed — applying the challenger's patch`))
  chk('S47: the challenger patch is applied', calls.some(c => c.label === 'bakeoff:apply:t1' && c.prompt.includes(`--patch '/o/bake/t1/challenger.patch'`)))
  chk('S47: no in-place spawn; subtask reports the challenger rung',
    countCalls(calls, 'builder:') === 0 && result.subtasks[0].tier === 'codex:builder' && result.subtasks[0].vendor === 'codex')
  chk('S47: bakeoffs outcome challenger; ingest --applied challenger',
    result.bakeoffs[0].outcome === 'challenger' && result.bakeoffs[0].applied === 'challenger' && result.ingest[0].cmd.endsWith(' --applied challenger'))
  const { result: r2, calls: c2 } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'verify:objective-check': ['src/t1.js broke\nCHECKRC 1'], 'verify:recheck': ['ok\nCHECKRC 0'], 'redo:': ['fixed on claude'] },
    NO_BUDGET, CMP({ planned: 'fail', challenger: 'pass' }))
  const redo = c2.find(c => c.label.startsWith('redo:'))
  chk('S47: an applied codex challenger that fails verification is redone on Claude at its level',
    redo && redo.opts.agentType === 'triage-builder' && r2.escalations.some(e => e.id === 't1' && e.from === 'codex:builder' && e.to === 'builder') &&
    r2.failed === false && r2.subtasks[0].tier === 'builder' && r2.subtasks[0].attempts === 2)
}

// ---- Scenario 48: both fail → the planned diff is applied and the normal remediation
// runs on it; a planned diff that is empty is "nothing produced" → run in place.
{
  const { result, calls } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'verify:objective-check': ['src/t1.js broke\nCHECKRC 1'], 'verify:recheck': ['ok\nCHECKRC 0'], 'redo:': ['fixed'] },
    NO_BUDGET, CMP({ planned: 'fail', challenger: 'fail' }))
  chk('S48: both fail → the planned patch is applied', calls.some(c => c.label === 'bakeoff:apply:t1' && c.prompt.includes('/o/bake/t1/planned.patch')) &&
    result.bakeoffs[0].outcome === 'planned')
  chk('S48: … and the remediation ladder runs on it', countCalls(calls, 'redo:t1') === 1 && result.remediation && result.remediation.rounds === 1 && result.failed === false)
  const empty = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'fail', challenger: 'fail' }, { cand: { planned: { diffstat: '' } } }))
  chk('S48: planned failed with an empty diff → no apply, run in place',
    !empty.calls.some(c => c.label.startsWith('bakeoff:apply:')) && countCalls(empty.calls, 'builder:t1') === 1 && empty.result.bakeoffs[0].outcome === 'in-place')
  const noApply = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'fail', challenger: 'fail' }, { cand: { planned: { applies: false } } }))
  chk('S48: planned diff that did not apply at the sha → run in place', countCalls(noApply.calls, 'builder:t1') === 1 && noApply.result.bakeoffs[0].outcome === 'in-place')
}

// ---- Scenario 49: planned produced nothing → in place (challenger fail); a compare that
// throws / returns no list / cannot confirm the leak state → the WHOLE PLAN STOPS,
// LEAK-style (review 2026-10-05 M5: the tree's state is unknown, so nothing further runs
// on it or takes it as a clean baseline; the run is INCOMPLETE with an explicit error).
{
  const { result, calls } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'unavailable', challenger: 'fail' }))
  chk('S49: planned unavailable, challenger fail → no apply, run in place',
    !calls.some(c => c.label.startsWith('bakeoff:apply:')) && countCalls(calls, 'builder:t1') === 1 && statusOf(result, 't1') === 'ok')
  chk('S49: outcome in-place, candidates recorded, still ingested (leak false, one graded)',
    result.bakeoffs[0].outcome === 'in-place' && result.bakeoffs[0].applied === null && result.bakeoffs[0].candidates[0].status === 'unavailable' &&
    result.ingest.length === 1 && !result.ingest[0].cmd.includes('--applied'))
  const thrown = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, () => new Error('staging failed'))
  chk('S49: a compare that throws → plan stopped: no in-place spawn, no verification, reason recorded, no ingest, incomplete with a LEAK STATE UNKNOWN error',
    countCalls(thrown.calls, 'builder:t1') === 0 && countCalls(thrown.calls, 'verify:') === 0 && thrown.result.bakeoffs[0].outcome === 'skipped' &&
    thrown.result.bakeoffs[0].reason.includes('staging failed') && thrown.result.ingest.length === 0 &&
    thrown.result.incomplete === true && /^LEAK STATE UNKNOWN: .*staging failed/.test(thrown.result.error) && JSON.stringify(thrown.result.withheld) === '[]' &&
    thrown.logs.some(l => l.startsWith('⚠ LEAK STATE UNKNOWN in the bake-off for "t1"')))
  const nothing = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, () => null)
  chk('S49: a compare that returns nothing → plan stopped, never run in place', countCalls(nothing.calls, 'builder:t1') === 0 &&
    /^LEAK STATE UNKNOWN: .*no candidate list/.test(nothing.result.error) && nothing.result.incomplete === true)
  const unknownLeak = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'invalid', challenger: 'invalid' }, { result: { leak: null, graded: false } }))
  chk('S49: leak state unknown → no apply, NOT run in place (plan stopped), not ingested, incomplete',
    !unknownLeak.calls.some(c => c.label.startsWith('bakeoff:apply:')) && countCalls(unknownLeak.calls, 'builder:t1') === 0 &&
    unknownLeak.result.ingest.length === 0 && unknownLeak.result.incomplete === true && /leak state unknown/.test(unknownLeak.result.bakeoffs[0].reason))
  const passLeakNull = await run(
    { subtasks: [BST('t1', 'builder'), LV('n1', 'builder', ['n.js'])], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }, { result: { leak: null } }))
  chk('S49 (M5): planned PASS with leak null on t1 → no apply, no in-place; the plan stops: the unsampled n1 NEVER spawns, nothing verified; incomplete, not failed',
    !passLeakNull.calls.some(c => c.label.startsWith('bakeoff:apply:')) && countCalls(passLeakNull.calls, 'builder:t1') === 0 &&
    countCalls(passLeakNull.calls, 'builder:n1') === 0 && countCalls(passLeakNull.calls, 'verify:') === 0 &&
    passLeakNull.result.incomplete === true && passLeakNull.result.failed === false && statusOf(passLeakNull.result, 'n1') === 'failed' &&
    /^LEAK STATE UNKNOWN: .*leak state unknown/.test(passLeakNull.result.error) && passLeakNull.result.ingest.length === 0)
  const second = await run(
    { subtasks: [BST('t1', 'builder'), BST('t2', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, (name, a, n) => CMP({ planned: 'pass', challenger: 'fail' }, n === 1 ? { result: { leak: null } } : {})(name, a))
  chk('S49 (M5): leak null on the FIRST sampled subtask → the second bake-off never starts (no dirty check, no compare)',
    second.workflows.length === 1 && countCalls(second.calls, 'bakeoff:dirty:t2') === 0 && countCalls(second.calls, 'builder:') === 0)
}

// ---- Scenario 50: LEAK → nothing applied, nothing further runs, the run aborts loudly.
{
  const { result, calls, logs } = await run(
    { subtasks: [BST('t1', 'builder'), BST('t2', 'builder'), LV('t3', 'builder', ['c.js'])], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }, { result: { leak: true, graded: false } }))
  chk('S50: leak true → no apply', !calls.some(c => c.label.startsWith('bakeoff:apply:')))
  chk('S50: leak true → no further compare, no worker, no verification', calls.filter(c => c.label.startsWith('bakeoff:dirty:')).length === 1 &&
    countCalls(calls, 'builder:') === 0 && countCalls(calls, 'verify:') === 0)
  chk('S50: loud ⚠ LEAK log', logs.some(l => l.startsWith('⚠ LEAK in the bake-off for "t1"')))
  chk('S50: result is an explicit error, incomplete', result.incomplete === true && /^LEAK/.test(result.error) &&
    result.bakeoffs[0].outcome === 'skipped' && result.bakeoffs[0].reason === 'LEAK' && result.ingest.length === 0)
}

// ---- Scenario 51: stage-worktree.sh apply refuses (exit 6) or returns nothing → in place.
{
  const { result, calls, logs } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { 'bakeoff:dirty:': [DIRTY_OK], 'bakeoff:apply:': [{ ok: false, applied: false, method: 'none', treeModified: false, rc: 6 }], 'builder:': ['did it'], ...GREEN },
    NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S51: apply exit 6 → run in place', countCalls(calls, 'builder:t1') === 1 && result.bakeoffs[0].outcome === 'in-place' &&
    result.bakeoffs[0].applied === null && result.bakeoffs[0].reason.includes('exit 6'))
  chk('S51: the result is the in-place one (no bakeoff marker needed), still ingested without --applied',
    statusOf(result, 't1') === 'ok' && result.ingest.length === 1 && !result.ingest[0].cmd.includes('--applied') && logs.some(l => l.includes('was not applied')))
  const lost = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { 'bakeoff:dirty:': [DIRTY_OK], 'bakeoff:apply:': [null], 'builder:': ['did it'], ...GREEN },
    NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S51: apply returned nothing → WITHHELD (M4: the patch may have landed), loud, never run in place',
    countCalls(lost.calls, 'builder:t1') === 0 && lost.result.bakeoffs[0].outcome === 'withheld' && /may already hold/.test(lost.result.bakeoffs[0].reason) &&
    lost.result.incomplete === true && lost.logs.some(l => l.startsWith('⚠ Bake-off "t1" WITHHELD')))
}

// ---- Scenario 52: sampled subtasks run FIRST, one at a time, before the parallel rest.
{
  const order = []
  const wf = (name, a) => { order.push(`cmp:${a.outDir}`); return CMP({ planned: 'pass', challenger: 'fail' })(name, a) }
  const { result, events } = await run(
    { subtasks: [LV('n1', 'builder', ['n.js']), BST('t1', 'builder'), BST('t2', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, wf)
  const idx = p => events.findIndex(e => e.startsWith(p))
  chk('S52: both sampled compares precede the unsampled subtask\'s worker',
    idx('workflow:triage-compare:/o/bake/t1') >= 0 && idx('workflow:triage-compare:/o/bake/t2') >= 0 &&
    idx('workflow:triage-compare:/o/bake/t2') < idx('agent:builder:n1'))
  chk('S52: one at a time — t1 applied before t2\'s dirty check', idx('agent:bakeoff:apply:t1') >= 0 && idx('agent:bakeoff:apply:t1') < idx('agent:bakeoff:dirty:t2') &&
    idx('agent:bakeoff:dirty:t2') < idx('workflow:triage-compare:/o/bake/t2'))
  chk('S52: every subtask reported ok; the unsampled one ran in place',
    ['n1', 't1', 't2'].every(id => statusOf(result, id) === 'ok') && JSON.stringify(result.bakeoffSkipped) === JSON.stringify([{ id: 'n1', reason: 'no-own-checks' }]))
}

// ---- Scenario 53: budget — a bake-off is WORK on the RESERVE floor via spawn().
{
  const lowBudget = { total: 100_000, remaining: () => 50_000, spent: () => 50_000 }
  const { result, workflows, calls } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, lowBudget, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S53: under the reserve → no bake-off spawn, recorded as a Bakeoff skip',
    workflows.length === 0 && !calls.some(c => c.label.startsWith('bakeoff:')) && result.budget.skipped.some(s => s.stage === 'Bakeoff:builder' && s.desc === 't1'))
  chk('S53: the bakeoffs record says budget', result.bakeoffs[0].outcome === 'skipped' && result.bakeoffs[0].reason === 'budget')
}

// ════ Wave 14A: adaptive per-level sampling rate (args.bakeoff.rates) ═════════
// rates = parity-report.sh rates --json .rates; the level's rate replaces sampleRate.
{
  const brief = 'do t1'
  const mid = seedWhere(u => u >= 0.2 && u < 0.9, 't1', brief)
  const tiny = seedWhere(u => u < 0.001, 't1', brief)
  const plan = (seed, rates, tuning = { sampleRate: 0.2 }) =>
    ({ subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO(tuning, { seed, rates }) })
  const up = await run(plan(mid, { builder: 0.9 }), { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S54: rates[level] above sampleRate is used — a draw in [0.2, 0.9) samples', up.workflows.length === 1 && up.result.bakeoffs.length === 1)
  chk('S54: the sampled record carries the rate used and where it came from',
    up.result.bakeoffs[0]?.rate === 0.9 && up.result.bakeoffs[0]?.rateFrom === 'rates')
  const down = await run(plan(mid, { builder: 0.1 }, { sampleRate: 1 }), { ...CLEAN, 'builder:': ['did t1'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S54: rates[level] below sampleRate is used — the same draw is not sampled at 0.1, rate recorded on the skip',
    down.workflows.length === 0 && JSON.stringify(down.result.bakeoffSkipped) === JSON.stringify([{ id: 't1', reason: 'not-sampled', rate: 0.1, rateFrom: 'rates' }]))
  const zero = await run(plan(tiny, { builder: 0 }, { sampleRate: 1 }), { ...CLEAN, 'builder:': ['did t1'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S54: rates[level] = 0 → never sampled, even for a draw under 0.001 at sampleRate 1',
    zero.workflows.length === 0 && zero.result.bakeoffSkipped[0]?.reason === 'not-sampled' && zero.result.bakeoffSkipped[0]?.rate === 0 &&
    countCalls(zero.calls, 'builder:t1') === 1)
  const other = await run(plan(mid, { deep: 0, quick: 0 }, { sampleRate: 1 }), { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S54: rates without this level → tuning.sampleRate, recorded as rateFrom sampleRate',
    other.workflows.length === 1 && other.result.bakeoffs[0]?.rate === 1 && other.result.bakeoffs[0]?.rateFrom === 'sampleRate')
  const ineligible = await run(
    { subtasks: [LV('a', 'builder', [], { checks: ['t'] })], checks: ['make test'], review: 'never', bakeoff: BO({}, { rates: { builder: 1 } }) },
    { 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S54: a skip before the draw (no-files) carries no rate', JSON.stringify(ineligible.result.bakeoffSkipped) === JSON.stringify([{ id: 'a', reason: 'no-files' }]))
  const absent = await run(plan(mid, undefined, { sampleRate: 1 }), { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S54: rates absent → 13B behavior: sampleRate decides, no rate fields on the record',
    absent.workflows.length === 1 && absent.result.bakeoffs.length === 1 && !('rate' in absent.result.bakeoffs[0]) && !('rateFrom' in absent.result.bakeoffs[0]))
  const base = { subtasks: [BST('t1', 'builder')], checks: ['make test'] }
  for (const [name, rates] of [['a number', 0.2], ['an array', [0.2]], ['an unknown level', { expert: 0.1 }], ['a rate above 1', { builder: 1.5 }],
    ['a negative rate', { deep: -0.1 }], ['a string rate', { builder: '0.2' }], ['a NaN rate', { builder: NaN }], ['a null rate', { builder: null }]]) {
    const r = await runExpectingThrow(Object.assign({}, base, { bakeoff: BO({}, { rates }) }))
    chk(`S54: rates ${name} → throws before any spawn`, r.threw && r.message.includes('args.bakeoff.rates') && r.calls.length === 0)
  }
}

// ---- Scenario 55: report().external credits an APPLIED external bake-off patch
// (bakeoffApplied, read off the bakeoffs records); absent/unchanged otherwise.
{
  const deepCodex = BO({ challengers: { deep: { codex: [{ model: 'gpt-6-astra', effort: 'high' }], claude: [] } } })
  // (a) planned claude deep fails, codex challenger passes → applied → external appears.
  const a = await run(
    { subtasks: [BST('t1', 'deep')], checks: ['make test'], review: 'never', bakeoff: deepCodex },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'fail', challenger: 'pass' }))
  chk('S55: codex challenger applied to an all-Claude plan → external.codex.bakeoffApplied = [t1]',
    a.result.bakeoffs[0].applied === 'challenger' &&
    JSON.stringify(a.result.external) === JSON.stringify({ codex: { routed: [], ranExternally: [], returnedToClaude: [], refused: [], unavailable: [], bakeoffApplied: ['t1'] } }))
  // … and it stays credited when verification then sends it back to Claude.
  const back = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'verify:objective-check': ['src/t1.js broke\nCHECKRC 1'], 'verify:recheck': ['ok\nCHECKRC 0'], 'redo:': ['fixed on claude'] },
    NO_BUDGET, CMP({ planned: 'fail', challenger: 'pass' }))
  chk('S55: an applied codex challenger redone on Claude → still bakeoffApplied, and returnedToClaude',
    JSON.stringify(back.result.external.codex.bakeoffApplied) === '["t1"]' && back.result.external.codex.returnedToClaude.includes('t1→builder'))
  // (b) planned passes → external absent exactly as before (all-Claude plan).
  const b = await run(
    { subtasks: [BST('t1', 'deep')], checks: ['make test'], review: 'never', bakeoff: deepCodex },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S55: planned claude passes → no external field', b.result.bakeoffs[0].applied === 'planned' && b.result.external === undefined)
  // A claude challenger applied, or nothing applied (in place) → still no external field.
  const cl = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({ challengerMix: { codex: 0, claude: 1 } }) },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'fail', challenger: 'pass' }))
  chk('S55: claude challenger applied → no external field', cl.result.bakeoffs[0].applied === 'challenger' && cl.result.external === undefined)
  const none = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did t1'], ...GREEN }, NO_BUDGET, CMP({ planned: 'unavailable', challenger: 'fail' }))
  chk('S55: nothing applied (in place) → no external field', none.result.bakeoffs[0].applied === null && none.result.external === undefined)
  // A planned codex subtask: external was already present; the bakeoffApplied array
  // names it when its own (codex) patch landed, and is empty when a claude one did.
  const pc = await run(
    { subtasks: [BST('t1', 'builder', { vendor: 'codex' })], checks: ['make test'], review: 'never', bakeoff: BO({ challengerMix: { codex: 0, claude: 1 } }) },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S55: planned codex patch applied → bakeoffApplied names it',
    JSON.stringify(pc.result.external.codex) === JSON.stringify({ routed: ['t1'], ranExternally: ['t1'], returnedToClaude: [], refused: [], unavailable: [], bakeoffApplied: ['t1'] }))
  const pcl = await run(
    { subtasks: [BST('t1', 'builder', { vendor: 'codex' })], checks: ['make test'], review: 'never', bakeoff: BO({ challengerMix: { codex: 0, claude: 1 } }) },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'fail', challenger: 'pass' }))
  chk('S55: planned codex, claude challenger applied → external present, bakeoffApplied empty',
    JSON.stringify(pcl.result.external.codex.bakeoffApplied) === '[]' && JSON.stringify(pcl.result.external.codex.routed) === '["t1"]')
  // (c) args.bakeoff absent → external exactly as before: no bakeoffApplied key.
  const off = await run(
    { subtasks: [BST('t1', 'builder', { vendor: 'codex' })], checks: ['make test'], review: 'never' },
    { 'codex:': [EXT('did t1 externally')], ...GREEN })
  chk('S55: no bakeoff → external.codex has no bakeoffApplied key',
    JSON.stringify(off.result.external) === JSON.stringify({ codex: { routed: ['t1'], ranExternally: ['t1'], returnedToClaude: [], refused: [], unavailable: [] } }))
  const offClaude = await run(
    { subtasks: [BST('t1', 'deep')], checks: ['make test'], review: 'never' },
    { 'deep:': ['did t1'], ...GREEN })
  chk('S55: no bakeoff, all-Claude plan → no external field', offClaude.result.external === undefined)
}

// ════ Wave 16A: bake-off / grading correctness + the danger floor ══════════════
// ---- Scenario 56 (H8): an EMPTY diff never counts as the passing choice.
{
  const emptyPlanned = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }, { cand: { planned: { diffstat: '' } } }))
  chk('S56: planned "passes" with an empty diff, challenger passes with a real one → the CHALLENGER is applied',
    emptyPlanned.result.bakeoffs[0].applied === 'challenger' && emptyPlanned.calls.some(c => c.label === 'bakeoff:apply:t1' && c.prompt.includes('/o/bake/t1/challenger.patch')))
  const bothEmpty = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }, { cand: { planned: { diffstat: '' }, challenger: { diffstat: null } } }))
  chk('S56: both "pass" with no diff → nothing applied; the subtask runs in place (no work was done)',
    !bothEmpty.calls.some(c => c.label.startsWith('bakeoff:apply:')) && countCalls(bothEmpty.calls, 'builder:t1') === 1 &&
    bothEmpty.result.bakeoffs[0].outcome === 'in-place' && /empty diff/.test(bothEmpty.result.bakeoffs[0].reason))
  const emptyApply = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:apply:': [APPLIED({ applied: false, method: 'empty', treeModified: false })], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S56: an apply reply of method "empty" (applied false) is never counted as applied → in place (nothing was written)',
    countCalls(emptyApply.calls, 'builder:t1') === 1 && emptyApply.result.bakeoffs[0].applied === null && emptyApply.result.bakeoffs[0].outcome === 'in-place')
}

// ---- Scenario 57 (M10): a patch outside the subtask's files is never inline-applied.
{
  const out = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }, { cand: { planned: { outOfScope: true } } }))
  chk('S57: planned passes but outOfScope → the in-scope passing challenger is applied instead',
    out.result.bakeoffs[0].applied === 'challenger')
  const both = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'fail', challenger: 'pass' }, { cand: { planned: { outOfScope: true }, challenger: { outOfScope: true } } }))
  chk('S57: every usable patch out of scope → nothing applied, in place, the reason says so',
    !both.calls.some(c => c.label.startsWith('bakeoff:apply:')) && /outside its files/.test(both.result.bakeoffs[0].reason))
}

// ---- Scenario 58 (M2): args.bakeoff.repo must be the session repo.
{
  const r = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ sessionTop: '/elsewhere/repo' })], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S58: a session repo other than args.bakeoff.repo → no compare, reason repo-mismatch, run in place (nothing touched)',
    r.workflows.length === 0 && r.result.bakeoffs[0].reason === 'repo-mismatch' && countCalls(r.calls, 'builder:t1') === 1 && statusOf(r.result, 't1') === 'ok')
  const noTop = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ sessionTop: '' })], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S58: an unknown session top level counts as a mismatch', noTop.workflows.length === 0 && noTop.result.bakeoffs[0].reason === 'repo-mismatch')
  const d = r.calls.find(c => c.label === 'bakeoff:dirty:t1')
  chk('S58: the dirty step also reads both top levels (physical, pwd -P)', d && d.prompt.includes('CLEANCHECK sessionTop %s\\n\' "$(t=$(git rev-parse --show-toplevel 2>/dev/null) && cd "$t" && pwd -P)"') &&
    d.prompt.includes(`CLEANCHECK repoTop %s\\n' "$(t=$(git -C '/r/repo' rev-parse --show-toplevel 2>/dev/null) && cd "$t" && pwd -P)"`))
}

// ---- Scenario 59 (M3/M4): apply --require-clean; an unknown or tree-modifying apply is withheld.
{
  const ok = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S59: the apply runs stage-worktree.sh apply --require-clean (every path the patch touches must be clean)',
    ok.calls.some(c => c.label === 'bakeoff:apply:t1' && c.prompt.includes(`apply --repo '/r/repo' --patch '/o/bake/t1/planned.patch' --require-clean`)))
  const dirtyTouch = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:apply:': [{ step: 'apply', ok: false, applied: false, method: 'none', treeModified: false, rc: 6, error: '--require-clean: uncommitted changes in Makefile' }], 'builder:': ['did it'], ...GREEN },
    NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S59: exit 6 from --require-clean (nothing written) → in place, the reason names it',
    countCalls(dirtyTouch.calls, 'builder:t1') === 1 && /exit 6/.test(dirtyTouch.result.bakeoffs[0].reason) && /Makefile/.test(dirtyTouch.result.bakeoffs[0].reason))
  const markers = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:apply:': [APPLIED({ ok: false, applied: false, method: '3way', treeModified: true, rc: 1 })], 'builder:': ['did it'], ...GREEN },
    NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S59: a failed 3-way that modified the tree (conflict markers) → WITHHELD loudly, never run in place (codex#11)',
    countCalls(markers.calls, 'builder:t1') === 0 && markers.result.bakeoffs[0].outcome === 'withheld' && /conflict markers/.test(markers.result.bakeoffs[0].reason) &&
    markers.result.incomplete === true)
  const wrongPatch = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:apply:': [APPLIED({ patch: '/o/bake/t1/challenger.patch' })], 'builder:': ['did it'], ...GREEN },
    NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S59: an "applied" reply naming another patch is not our apply → withheld (unknown), never ok',
    wrongPatch.result.bakeoffs[0].outcome === 'withheld' && countCalls(wrongPatch.calls, 'builder:t1') === 0 && wrongPatch.result.bakeoffs[0].applied === null)
  const noTM = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:apply:': [{ ok: false, applied: false, method: 'none', rc: 1 }], 'builder:': ['did it'], ...GREEN },
    NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S59: a failed apply with no treeModified in the reply is unknown → withheld', noTM.result.bakeoffs[0].outcome === 'withheld')
  const bud = { total: 1_000_000, remaining: () => 900_000, spent: () => 100_000 }
  const ceil = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:apply:': [new Error('agent() budget ceiling reached')], 'builder:': ['did it'], ...GREEN }, bud, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S59: the budget ceiling during the apply step → withheld, not run in place',
    countCalls(ceil.calls, 'builder:t1') === 0 && ceil.result.bakeoffs[0].outcome === 'withheld' && JSON.stringify(ceil.result.withheld) === '["t1"]')
}

// ---- Scenario 60 (M5/M6): effort follows the PLAN's level, never a challenger's or a lower rung's.
{
  const { calls } = await run(
    { subtasks: [BST('t1', 'builder', { effort: 'high' })], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'verify:objective-check': ['src/t1.js broke\nCHECKRC 1'], 'verify:recheck': ['ok\nCHECKRC 0'], 'redo:': ['fixed on claude'] },
    NO_BUDGET, CMP({ planned: 'fail', challenger: 'pass' }))
  const redo = calls.find(c => c.label.startsWith('redo:'))
  chk('S60: M5 — the redo after an applied challenger (gpt-6-sol@medium) runs at the PLAN\'s effort (high)',
    redo && redo.opts.agentType === 'triage-builder' && redo.opts.effort === 'high')
  const esc = await run(
    { subtasks: [ST('t', 'builder', ['t.js'], { effort: 'low' })], checks: ['make test'], review: 'always' },
    { 'builder:': ['did t'], 'verify:objective-check': ['ok\nCHECKRC 0'], 'verify:reviewer': ['ESCALATE: needs deeper work'], 'redo:': ['redone deep'], 'verify:recheck': ['ok\nCHECKRC 0'], 'verify:re-review': ['PASS'] })
  const up = esc.calls.find(c => c.label === 'redo:t')
  chk('S60: M6 — ESCALATE from builder@low climbs to deep WITHOUT carrying effort low (the deep agent\'s default)',
    up && up.opts.agentType === 'triage-deep-reasoner' && !('effort' in up.opts))
  const fab = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { effort: 'xhigh' })] },
    { 'deep:': ['did core'], 'verify:reviewer': [REVIEW_ESCALATE], 'redo:deep@max:': ['redone at max'],
      'verify:re-review': ['FIX: core.js still wrong', 'PASS'], 'redo:fable:': ['fable fixed it'] })
  const f = fab.calls.find(c => c.label === 'redo:fable:core')
  const mx = fab.calls.find(c => c.label === 'redo:deep@max:core')
  chk('S60: M6 — Fable after deep@max runs at its own default (no deep-level plan effort), deep@max at max',
    f && f.opts.agentType === 'triage-fable-architect' && !('effort' in f.opts) && mx && mx.opts.effort === 'max')
  const topPlan = await run(
    { subtasks: [ST('arch', 'top', ['a.js'], { effort: 'max' })], checks: ['make test'], review: 'never' },
    { 'fable:': ['designed it'], ...GREEN })
  const tf = topPlan.calls.find(c => c.label === 'fable:arch')
  chk('S60: a planned top subtask\'s Fable spawn gets the step\'s (plan\'s) effort via runFable()', tf && tf.opts.effort === 'max')
}

// ---- Scenario 61 (M7): the ingest result forwards modelFrom.
{
  const { result } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }, { cand: { planned: { model: 'claude-sonnet-5', modelFrom: 'runner' }, challenger: { modelFrom: 'candidate' } } }))
  const c = result.ingest[0].result.candidates
  chk('S61: ingest candidates carry modelFrom (runner / candidate), so observed ids are ledgered as observed',
    c[0].modelFrom === 'runner' && c[1].modelFrom === 'candidate')
  // The run id: <outDir basename>:<id>, the id never truncated; too long → hashed basename.
  const longBase = `/o/${'b'.repeat(70)}`
  const ids = ['subtask-alpha-one', 'subtask-alpha-two']
  const two = await run(
    { subtasks: ids.map(id => BST(id, 'builder')), checks: ['make test'], review: 'never', bakeoff: BO({}, { outDir: longBase }) },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  const runs = two.result.ingest.map(x => (x.cmd.match(/ --run (\S+)/) || [])[1])
  chk('S61: a long outDir basename never truncates the subtask id: distinct run ids, each ending in :<id>, each <= 80 chars, --run always passed',
    runs.length === 2 && runs.every(Boolean) && new Set(runs).size === 2 && runs.every((r, i) => r.endsWith(`:${ids[i]}`) && r.length <= 80) &&
    runs.every(r => /\.[0-9a-f]{8}:/.test(r)))
  // M1: every run id must pass the REAL ledger token rule — parity-report.sh's is_token,
  // read from the script and run through grep -E exactly as the script runs it.
  const isTok = readFileSync(join(here, '..', 'scripts', 'parity-report.sh'), 'utf8').match(/^is_token\(\) \{[^\n]*grep -Eq '([^']+)'/m)
  const tokenOk = v => { try { execFileSync('grep', ['-Eq', isTok[1]], { input: v }); return true } catch { return false } }
  const longIds = ['a'.repeat(34), `${'b'.repeat(70)}-x`, 'c'.repeat(80), `${'c'.repeat(79)}d`, 'short']
  const lr = await run(
    { subtasks: longIds.map(id => BST(id, 'builder')), checks: ['make test'], review: 'never',
      bakeoff: BO({}, { outDir: '/scratch/bakeoff-626e8492-d56e-4e8e-a940-aea2b6cb294f-12' }) },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  const lruns = lr.result.ingest.map(x => (x.cmd.match(/ --run (\S+)/) || [])[1])
  chk('S61 (M1): the rule-10 outDir with ids of 5–80 chars → every --run passes parity-report.sh is_token (the real rule), all distinct',
    !!isTok && lruns.length === longIds.length && lruns.every(r => r && tokenOk(r) && r.length <= 80) && new Set(lruns).size === longIds.length &&
    !tokenOk('a~b') && lr.result.ingest.every(x => tokenOk((x.cmd.match(/ --task (\S+)/) || [])[1])))
  chk('S61: a short outDir basename keeps the plain <basename>:<id> form', result.ingest[0].cmd.includes(' --run bake:t1'))
}

// ---- Scenario 62 (codex#12): an external agent() rejection is "produced nothing" → same-level Claude.
{
  const { result, calls, logs } = await run(
    { subtasks: [LV('x', 'builder', ['x.js'], { vendor: 'codex' })], checks: ['make test'], review: 'never' },
    { 'codex:builder:': [new Error('spawn rejected: wrapper crashed')], 'builder←codex:': ['did x on claude'], ...GREEN })
  chk('S62: a rejected external spawn falls back to the SAME level on Claude (logged, escalation recorded), the subtask ok',
    countCalls(calls, 'builder←codex:x') === 1 && statusOf(result, 'x') === 'ok' && logs.some(l => l.includes('codex spawn for x was rejected')) &&
    result.escalations.some(e => e.id === 'x' && e.from === 'codex:builder' && e.to === 'builder') && JSON.stringify(result.external.codex.ranExternally) === '[]')
  const spent = { total: 100_000, remaining: (() => { let n = 0; return () => (++n === 1 ? 90_000 : 0) })(), spent: () => 100_000 }
  const ceil = await run(
    { subtasks: [LV('x', 'builder', ['x.js'], { vendor: 'codex' }), LV('y', 'builder', ['y.js'])], checks: ['make test'], review: 'never' },
    { 'codex:builder:': [new Error('agent() budget ceiling reached')], 'builder:': ['did y'], 'builder←codex:': ['should not run'], ...GREEN }, spent)
  chk('S62: …but the budget CEILING (remaining 0) stays a budget skip — no Claude fallback spawned',
    countCalls(ceil.calls, 'builder←codex:') === 0 && ceil.result.budget.skipped.some(s => s.desc === 'x'))
}

// ---- Scenario 63 (LOW): weekly unknown pauses; Fable never a bake-off candidate;
// ranExternally truthful; the challenger entry from the draw's high bits.
{
  const unk = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({}, { weeklyPct: undefined }) },
    { ...CLEAN, 'builder:': ['did t1'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S63: weeklyPct missing → no sampling, reason weekly-unknown, logged',
    unk.workflows.length === 0 && unk.result.bakeoffSkipped[0].reason === 'weekly-unknown' && unk.logs.some(l => l.includes('weekly usage unknown')))
  const top = await run(
    { subtasks: [BST('arch', 'top')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { 'fable:': ['designed it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S63: a planned top/claude subtask is never sampled (top-claude) — Fable runs only through runFable()',
    top.workflows.length === 0 && top.result.bakeoffSkipped[0].reason === 'top-claude' && countCalls(top.calls, 'fable:arch') === 1)
  const topCx = await run(
    { subtasks: [BST('arch', 'top', { vendor: 'codex' })], checks: ['make test'], review: 'never',
      bakeoff: BO({ challengerMix: { codex: 0, claude: 1 }, challengers: { top: { codex: [], claude: [{ model: 'claude-fable-5-1', effort: 'xhigh' }] } } }) },
    { 'codex:top:': [EXT('did it')], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S63: a claude challenger at level top is never offered (no Fable bake-off candidate)', topCx.workflows.length === 0 && topCx.result.bakeoffSkipped[0].reason === 'no-challenger')
  const ne = await run(
    { subtasks: [BST('t1', 'builder', { vendor: 'codex' })], checks: ['make test'], review: 'never', bakeoff: BO({ challengerMix: { codex: 0, claude: 1 } }) },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'unavailable', challenger: 'pass' }))
  chk('S63: planned codex unavailable, claude challenger applied → ranExternally does NOT list it',
    ne.result.bakeoffs[0].applied === 'challenger' && JSON.stringify(ne.result.external.codex.ranExternally) === '[]' && JSON.stringify(ne.result.external.codex.routed) === '["t1"]')
  const two = [{ model: 'gpt-6-sol', effort: 'medium' }, { model: 'gpt-6-sol', effort: 'high' }]
  let allHigh = true
  let seen = new Set()
  for (let i = 0; i < 16; i++) {
    const seed = `hb${i}`
    const x = await run(
      { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({ challengers: { builder: { codex: two, claude: [] } } }, { seed }) },
      { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
    const got = x.workflows[0].args.candidates[1].effort
    const want = two[Math.floor(drawT(`${seed}\0t1\0do t1\0entry`) * 2)].effort
    if (got !== want) allHigh = false
    seen.add(got)
  }
  chk('S63: the challenger entry is floor(draw(key\\0entry) * n) — the high bits — and both entries occur', allHigh && seen.size === 2)
}

// ---- Scenario 64: the DANGER FLOOR by model family (claude opus|fable, codex astra).
{
  const mixed = BO({ challengerMix: { codex: 0, claude: 1 } })
  let onlyOpus = true
  for (let i = 0; i < 12; i++) {
    const x = await run(
      { subtasks: [BST('core', 'deep', { danger: true })], checks: ['make test'], review: 'never', bakeoff: Object.assign(clone(mixed), { seed: `df${i}` }) },
      { ...CLEAN, ...GREEN, 'verify:reviewer': ['PASS'] }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
    const ch = x.workflows[0] && x.workflows[0].args.candidates[1]
    if (!ch || ch.model !== 'claude-opus-5-5') onlyOpus = false
  }
  chk('S64: danger → a Claude challenger is always a floor family (opus), never sonnet (12 seeds)', onlyOpus)
  const solHigh = BO({ challengers: { deep: { codex: [{ model: 'gpt-6-sol', effort: 'high' }], claude: [{ model: 'claude-sonnet-5', effort: 'max' }] } } })
  const r = await run(
    { subtasks: [BST('core', 'deep', { danger: true })], checks: ['make test'], review: 'never', bakeoff: solHigh },
    { ...CLEAN, 'deep:': ['did it'], ...GREEN, 'verify:reviewer': ['PASS'] }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S64: danger → codex sol even at effort high, and sonnet even at max, are excluded (below the family floor) → no-challenger',
    r.workflows.length === 0 && r.result.bakeoffSkipped[0].reason === 'no-challenger')
  const r2 = await run(
    { subtasks: [BST('core', 'deep')], checks: ['make test'], review: 'never', bakeoff: solHigh },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S64: the same challengers are fine for non-danger work', r2.workflows.length === 1)
  const astraMed = await run(
    { subtasks: [BST('core', 'deep', { danger: true })], checks: ['make test'], review: 'never',
      bakeoff: BO({ challengers: { deep: { codex: [{ model: 'gpt-6-astra', effort: 'medium' }], claude: [] } } }) },
    { ...CLEAN, 'deep:': ['did it'], ...GREEN, 'verify:reviewer': ['PASS'] }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S64: a floor FAMILY is not enough for codex: astra below effort high is still excluded (both floors hold)',
    astraMed.workflows.length === 0 && astraMed.result.bakeoffSkipped[0].reason === 'no-challenger')
  const low = BO()
  low.config.levels.deep.claude.model = 'claude-sonnet-5'
  const r3 = await run(
    { subtasks: [BST('core', 'deep', { danger: true })], checks: ['make test'], review: 'never', bakeoff: low },
    { ...CLEAN, 'deep:': ['did it'], ...GREEN, 'verify:reviewer': ['PASS'] }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S64: a planned danger rung whose configured model is below the floor → not sampled (planned-below-danger-floor)',
    r3.workflows.length === 0 && r3.result.bakeoffSkipped[0].reason === 'planned-below-danger-floor')
  const fam = BO({ challengerMix: { codex: 1, claude: 0 }, challengers: { deep: { codex: [{ model: 'gpt-7-astra', effort: 'high' }, { model: 'gpt-7-astral', effort: 'high' }], claude: [] } } })
  let famOk = true
  for (let i = 0; i < 8; i++) {
    const r4 = await run(
      { subtasks: [BST('core', 'deep', { danger: true })], checks: ['make test'], review: 'never', bakeoff: Object.assign(clone(fam), { seed: `fm${i}` }) },
      { ...CLEAN, ...GREEN, 'verify:reviewer': ['PASS'] }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
    if (!(r4.workflows.length === 1 && r4.workflows[0].args.candidates[1].model === 'gpt-7-astra')) famOk = false
  }
  chk('S64: family = a WHOLE token of the id: a newer astra version clears the floor, "astral" does not (8 seeds)', famOk)
}

// ---- Scenario 65 (live failure 2026-09-27, wf_e41e2345-ec5): every external brief
// carries the ONE boundary attestation, and classifyExternal() decides on the FIRST
// verdict line anywhere in the reply — a REFUSED after a Haiku preamble is no work
// (never "codex output failed verification"), and every no-work outcome is named.
{
  chk('S65: each vendor\'s attestation sentence exists once in triage-exec.js (one owner, BOUNDARY_ATTESTATION), and both briefs take it by vendor',
    src.split(ATTEST).length === 2 && src.split(ATTEST_AGY).length === 2 && !src.includes('${BOUNDARY_ATTESTATION}') &&
    (src.match(/\$\{BOUNDARY_ATTESTATION\[step\.vendor\]\}/g) || []).length === 1 && (src.match(/\$\{BOUNDARY_ATTESTATION\[v\]\}/g) || []).length === 1)
  const long = 'x'.repeat(400)
  const { result, calls, logs } = await run(
    {
      vendor: 'codex',
      subtasks: ['p', 'u', 'm', 'e', 'l', 'w'].map(id => LV(id, 'builder', [`${id}.js`])),
      checks: ['make test'], review: 'never',
    },
    {
      'codex:builder:p': ['Looking at this task, I need to verify the data boundary first.\n\n  REFUSED: brief does not state the data boundary was checked'],
      'codex:builder:u': ['UNAVAILABLE: codex exited 4 (rate limited)'],
      'codex:builder:m': ['Looking at this task, I need to verify a few things.\nRunning ext-run.sh now.'],
      'codex:builder:e': [''],
      'codex:builder:l': [`REFUSED: ${long}`],
      'codex:builder:w': [EXT('CHANGED FILES: w.js\nDONE exit=0\nREFUSED: relayed worker text, not a verdict\nUNAVAILABLE: also relayed')],
      'builder←codex:': ['redone on Claude'],
      ...GREEN,
    })
  const ext = result.external.codex
  chk('S65: every triage-external brief is header, blank line, the attestation, blank line, then the brief',
    extCalls(calls).length === 6 && extCalls(calls).every(c => c.prompt.split('\n')[1] === '' && c.prompt.split('\n')[2] === ATTEST && c.prompt.split('\n')[3] === ''))
  chk('S65: the Claude fallback brief carries no header (the attestation is external-only)',
    calls.filter(c => c.label.startsWith('builder←codex:')).every(c => !c.prompt.startsWith('VENDOR=')))
  chk('S65: a REFUSED after a preamble (the live failure) → same-level Claude fallback',
    calls.some(c => c.label === 'builder←codex:p' && c.opts.agentType === 'triage-builder'))
  chk('S65: refused lists p (reason after the token, trimmed) and the long reason cut to 160',
    JSON.stringify(ext.refused) === JSON.stringify([{ id: 'p', reason: 'brief does not state the data boundary was checked' }, { id: 'l', reason: long.slice(0, 160) }]))
  const un = id => ext.unavailable.find(x => x.id === id) || {}
  chk('S65: UNAVAILABLE first line → unavailable, kind unavailable, reason text kept',
    un('u').kind === 'unavailable' && un('u').reason === 'codex exited 4 (rate limited)')
  chk('S65: a preamble-only reply → unavailable, kind malformed, reason quotes the reply start',
    un('m').kind === 'malformed' && un('m').reason.includes('Looking at this task') && un('m').reason.length <= 160 &&
    calls.some(c => c.label === 'builder←codex:m'))
  chk('S65: an empty reply → malformed', un('e').kind === 'malformed' && un('e').reason === 'empty reply')
  chk('S65: unavailable lists exactly u, m, e (never a refusal, never the worker)',
    ext.unavailable.map(x => x.id).join() === 'u,m,e')
  chk('S65: EXTERNAL first, a later REFUSED/UNAVAILABLE in relayed output → work (no fallback, ran externally)',
    !calls.some(c => c.label === 'builder←codex:w') && result.subtasks.find(s => s.id === 'w').vendor === 'codex' &&
    JSON.stringify(ext.ranExternally) === '["w"]')
  const esc = id => (result.escalations.find(e => e.id === id) || {}).reason || ''
  chk('S65: escalation reasons name the kind and the reason text',
    esc('p') === 'codex refused: brief does not state the data boundary was checked — same level on Claude' &&
    esc('u').startsWith('codex unavailable: codex exited 4') && esc('m').startsWith('codex malformed: ') && esc('e').startsWith('codex malformed: empty reply'))
  chk('S65: no no-work outcome is ever reported as external work that failed verification',
    !result.escalations.some(e => /failed verification/.test(e.reason || '')) && result.escalations.length === 5 && result.remediation === null)
  chk('S65: the fallback log names the kind and the reason',
    logs.some(l => l.includes('codex→claude') && l.includes('codex refused: brief does not state') && l.includes(' p ')) &&
    logs.some(l => l.includes('codex→claude') && l.includes('codex malformed:') && l.includes(' m ')))
}

// ---- Scenario 66: noFable (rubric rule 7 material) — deep@max is the ceiling. Where the
// ladder would go to Fable, triage-exec stops instead: no triage-fable-architect spawn,
// an escalation deep -> user, the subtask listed in report.needsUser.
const fableSpawned = calls => calls.some(c => c.opts.agentType === 'triage-fable-architect')

// (a) reviewer ESCALATE at deep → deep@max still runs → it fails too → stop, needs the user.
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'])], noFable: true },
    {
      'deep:': ['did core'],
      'verify:reviewer': [REVIEW_ESCALATE],
      'redo:deep@max:': ['redone at max'],
      'verify:re-review': ['FIX: core.js still drops the edge case'],
      'redo:fable:': ['MUST NOT RUN'],
    })
  chk('S66a: the deep@max step still runs, once', deepMaxCalls(calls).length === 1 && countCalls(calls, 'redo:deep@max:core') === 1)
  chk('S66a: no Fable spawn and no Fable announcement', !fableSpawned(calls) && !logs.some(l => l.includes('Escalating to Fable')))
  chk('S66a: escalations = deep->deep@max, then deep->user with the noFable reason',
    escChain(result) === 'deep->deep@max,deep->user' &&
    result.escalations[1].reason === 'noFable: Fable excluded for this plan — needs the user')
  chk('S66a: needsUser lists core; its status is needs-user; noFable echoed; failed loudly',
    JSON.stringify(result.needsUser) === '["core"]' && statusOf(result, 'core') === 'needs-user' &&
    result.noFable === true && result.failed === true)
  chk('S66a: the stop keeps the deep@max output (2 attempts, 2 rounds) and re-verifies nothing new',
    result.subtasks[0].attempts === 2 && result.remediation.rounds === 2 && countCalls(calls, 'verify:re-review') === 1)
  chk('S66a: the stop is logged as needing the user', logs.some(l => l.includes('noFable: core') && l.includes('needs the user')))

  // An ESCALATE on the plan's own deep@max attempt stops in round 1 (no extra max step).
  const { result: r2, calls: c2 } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { effort: 'max' })], noFable: true },
    {
      'deep:': ['did core at max'],
      'verify:reviewer': [REVIEW_ESCALATE],
      'verify:re-review': [REVIEW_ESCALATE],
      'redo:': ['MUST NOT RUN'],
    })
  chk('S66a: ESCALATE at the plan\'s deep@max → no redo spawn, no Fable, stopped for the user',
    countCalls(c2, 'redo:') === 0 && !fableSpawned(c2) && escChain(r2) === 'deep->user' &&
    JSON.stringify(r2.needsUser) === '["core"]' && r2.failed === true)
}

// (b) the deep@max attempt fails an OBJECTIVE check (reviewer passes) → the same stop.
{
  const { result, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'])], checks: ['make test'], review: 'always', noFable: true },
    {
      'deep:': ['did core'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
      'verify:reviewer': [REVIEW_ESCALATE],
      'redo:deep@max:': ['redone at max'],
      'verify:recheck': ['core.js: 1 failing\nCHECKRC 1'],
      'verify:re-review': ['PASS'],
      'redo:fable:': ['MUST NOT RUN'],
    })
  chk('S66b: deep@max ran once, then a failed check → no Fable spawn',
    deepMaxCalls(calls).length === 1 && !fableSpawned(calls))
  chk('S66b: escalation deep -> user recorded; needsUser = [core]; failed',
    escChain(result) === 'deep->deep@max,deep->user' && JSON.stringify(result.needsUser) === '["core"]' &&
    result.failed === true && result.checks[0].pass === false)
}

// (c) a plan-time claude top subtask (level top, or the alias fable) with noFable throws
// before any spawn; a codex top subtask is accepted (codex is not Fable).
{
  const t1 = await runExpectingThrow({ subtasks: [ST('arch', 'fable', ['x.js'])], noFable: true }, { 'fable:': ['MUST NOT RUN'] })
  chk('S66c: noFable + tier fable throws before any spawn, naming noFable',
    t1.threw && t1.calls.length === 0 && t1.message.includes('noFable') && t1.message.includes('"arch"'))
  const t2 = await runExpectingThrow(
    { subtasks: [ST('a', 'deep', ['a.js']), { id: 'arch', brief: 'b', level: 'top', acceptance: 'ok', files: ['x.js'] }], noFable: true },
    { 'deep:': ['MUST NOT RUN'], 'fable:': ['MUST NOT RUN'] })
  chk('S66c: noFable + level top (claude by default) throws before any spawn', t2.threw && t2.calls.length === 0 && t2.message.includes('noFable'))
  const t3 = await runExpectingThrow(
    { subtasks: [{ id: 'arch', brief: 'b', level: 'top', vendor: 'codex', acceptance: 'ok', files: ['x.js'] }], noFable: true, review: 'never', checks: ['make test'] },
    { 'codex:': [EXT('ok')], 'verify:objective-check': ['ok\nCHECKRC 0'] })
  chk('S66c: noFable + a codex top subtask is accepted', !t3.threw)
}

// (d) a non-boolean noFable throws before any spawn.
{
  const t1 = await runExpectingThrow({ subtasks: [ST('a', 'deep', ['a.js'])], noFable: 'yes' }, { 'deep:': ['MUST NOT RUN'] })
  const t2 = await runExpectingThrow({ subtasks: [ST('a', 'deep', ['a.js'])], noFable: 1 }, { 'deep:': ['MUST NOT RUN'] })
  chk('S66d: noFable "yes" and 1 both throw before any spawn',
    t1.threw && t1.calls.length === 0 && t1.message.includes('args.noFable must be a boolean') &&
    t2.threw && t2.calls.length === 0)
}

// (e) a codex top subtask coming back to Claude under noFable goes to deep@max, never Fable:
// when codex produced no work (runFable()'s guard), and when its work failed verification
// (redoStep()'s guard: deep@max first, then the stop).
{
  const { result, logs, calls } = await run(
    { subtasks: [{ id: 'arch', brief: 'b', level: 'top', vendor: 'codex', acceptance: 'ok', files: ['x.js'] }], noFable: true, checks: ['make test'], review: 'never' },
    {
      'codex:': ['UNAVAILABLE: codex exited 4'],
      'fable←codex:': ['MUST NOT RUN'],
      'deep@max:': ['did it on deep at max'],
      'verify:objective-check': ['ok\nCHECKRC 0'],
    })
  const mx = deepMaxCalls(calls)
  chk('S66e: codex no work → deep-reasoner at max (label deep@max:arch), no Fable spawn or announcement',
    mx.length === 1 && mx[0].label === 'deep@max:arch' && !fableSpawned(calls) && !logs.some(l => l.includes('Escalating to Fable')))
  chk('S66e: the diversion is on record (reason says Fable never spawned); the subtask ran deep and passed',
    escChain(result) === 'codex:top->fable,fable->deep' && result.escalations[1].reason.includes('Fable never spawned') &&
    result.subtasks[0].tier === 'deep' && result.failed === false && result.needsUser.length === 0)

  const { result: r2, calls: c2 } = await run(
    { subtasks: [{ id: 'arch', brief: 'b', level: 'top', vendor: 'codex', acceptance: 'ok', files: ['x.js'] }], noFable: true },
    {
      'codex:': [EXT('did it')],
      'verify:reviewer': ['FIX: x.js wrong'],
      'redo:deep@max:': ['redone at max'],
      'verify:re-review': ['FIX: x.js still wrong'],
      'redo:fable:': ['MUST NOT RUN'],
    })
  chk('S66e: codex top work failing verification → deep@max (not Fable), then the stop',
    deepMaxCalls(c2).length === 1 && !fableSpawned(c2) && escChain(r2) === 'codex:top->deep@max,deep->user' &&
    JSON.stringify(r2.needsUser) === '["arch"]' && r2.failed === true)
}

// (f) without noFable nothing changes (S26b–d still reach Fable); the report echoes false.
{
  const { result } = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'] },
    { 'builder:': ['did t1'], 'verify:objective-check': ['ok\nCHECKRC 0'] })
  chk('S66f: default plan echoes noFable false and an empty needsUser',
    result.noFable === false && Array.isArray(result.needsUser) && result.needsUser.length === 0)
}

// (g) a deep@max attempt that owes nothing yet (no prior deep → deep@max step) fails with
// FIX / an objective FAIL: one same-rung retry, then the stop — never a second retry, never
// `ok` while it still fails. Entry path 1: the plan's own deep@max, reviewer FIX.
{
  const { result, logs, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { effort: 'max' })], noFable: true },
    {
      'deep:': ['did core at max'],
      'verify:reviewer': ['FIX: core.js drops the edge case'],
      'redo:deep@max:': ['retried at max'],
      'verify:re-review': ['FIX: core.js still drops the edge case'],
      'redo:': ['MUST NOT RUN'],
    })
  chk('S66g: plan deep@max + FIX → exactly one redo, at deep@max; no Fable',
    countCalls(calls, 'redo:') === 1 && countCalls(calls, 'redo:deep@max:core') === 1 &&
    deepMaxCalls(calls).length === 2 && !fableSpawned(calls))
  chk('S66g: the retry stays on its rung (no escalation entry); the second failure stops: deep -> user',
    escChain(result) === 'deep->user' && result.escalations[0].reason === 'noFable: Fable excluded for this plan — needs the user')
  chk('S66g: needs-user, not ok: needsUser [core], status needs-user, 2 attempts, 2 rounds, failed and incomplete',
    JSON.stringify(result.needsUser) === '["core"]' && statusOf(result, 'core') === 'needs-user' &&
    result.subtasks[0].attempts === 2 && result.remediation.rounds === 2 &&
    result.failed === true && result.incomplete === true)
  chk('S66g: the run logs the stop and the INCOMPLETE line',
    logs.some(l => l.includes('noFable: core failed at deep@max')) && logs.some(l => l.includes('INCOMPLETE — needs the user (noFable): core')))

  // The one retry passes → ok, nobody needs the user, a clean run.
  const { result: r2, calls: c2 } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { effort: 'max' })], noFable: true },
    {
      'deep:': ['did core at max'],
      'verify:reviewer': ['FIX: core.js drops the edge case'],
      'redo:deep@max:': ['retried at max'],
      'verify:re-review': ['PASS'],
    })
  chk('S66g: the retry passes → status ok, needsUser empty, not failed, not incomplete, 1 round',
    countCalls(c2, 'redo:') === 1 && statusOf(r2, 'core') === 'ok' && r2.needsUser.length === 0 &&
    r2.failed === false && r2.incomplete === false && r2.remediation.rounds === 1 && r2.escalations.length === 0)
}

// (h) entry path 2: codex top → no work → deep@max in place of Fable (runFable()); its
// output then fails an OBJECTIVE check twice → one same-rung retry, then the stop.
{
  const { result, calls } = await run(
    { subtasks: [{ id: 'arch', brief: 'b', level: 'top', vendor: 'codex', acceptance: 'ok', files: ['x.js'] }], noFable: true, checks: ['make test'], review: 'never' },
    {
      'codex:': ['UNAVAILABLE: codex exited 4'],
      'deep@max:': ['did it on deep at max'],
      'verify:objective-check': ['x.js: 1 failing\nCHECKRC 1'],
      'redo:deep@max:': ['retried at max'],
      'verify:recheck': ['x.js: still 1 failing\nCHECKRC 1'],
      'redo:': ['MUST NOT RUN'],
    })
  chk('S66h: codex→deep@max fallback + FAIL → one redo at deep@max, no Fable',
    countCalls(calls, 'redo:') === 1 && countCalls(calls, 'redo:deep@max:arch') === 1 &&
    deepMaxCalls(calls).length === 2 && !fableSpawned(calls))
  chk('S66h: escalations codex:top->fable, fable->deep, deep->user; needs-user; failed + incomplete; the check still fails',
    escChain(result) === 'codex:top->fable,fable->deep,deep->user' && JSON.stringify(result.needsUser) === '["arch"]' &&
    statusOf(result, 'arch') === 'needs-user' && result.failed === true && result.incomplete === true &&
    result.checks[0].pass === false && result.subtasks[0].attempts === 2)
}

// (i) the deep@max that stands in for Fable (codex top, no work) returns NOTHING → the
// ladder this plan allows is spent: stopped for the user, never a bare dropped subtask.
{
  const { result, logs, calls } = await run(
    { subtasks: [{ id: 'arch', brief: 'b', level: 'top', vendor: 'codex', acceptance: 'ok', files: ['x.js'] }], noFable: true, checks: ['make test'], review: 'never' },
    {
      'codex:': ['UNAVAILABLE: codex exited 4'],
      'deep@max:': [null],
      'verify:objective-check': ['ok\nCHECKRC 0'],
      'redo:': ['MUST NOT RUN'],
    })
  chk('S66i: empty deep@max fallback → no Fable, no redo, escalation deep -> user',
    !fableSpawned(calls) && countCalls(calls, 'redo:') === 0 && deepMaxCalls(calls).length === 1 &&
    escChain(result) === 'codex:top->fable,fable->deep,deep->user')
  chk('S66i: needsUser [arch], status needs-user (not failed/ok), 0 attempts; the run is INCOMPLETE though the gate passed',
    JSON.stringify(result.needsUser) === '["arch"]' && statusOf(result, 'arch') === 'needs-user' &&
    result.subtasks[0].attempts === 0 && result.failed === false && result.incomplete === true)
  chk('S66i: the stop names the empty output', logs.some(l => l.includes('noFable: arch returned no output at deep@max')))
}

// (j) two subtasks: one stops for the user, the other's redo succeeds (attribution moves
// from both files in round 1 to core.js alone in round 2). Report fields stay consistent.
{
  const { result, calls } = await run(
    { subtasks: [ST('core', 'deep', ['core.js'], { effort: 'max' }), ST('ui', 'builder', ['ui.js'])], noFable: true, checks: ['make test'], review: 'never' },
    {
      'deep:core': ['did core at max'],
      'builder:ui': ['did ui'],
      'verify:objective-check': ['core.js: 1 failing\nui.js: 1 failing\nCHECKRC 1'],
      'redo:deep@max:core': ['retried core at max'],
      'redo:ui': ['redid ui'],
      'verify:recheck': ['core.js: still 1 failing\nCHECKRC 1'],
    })
  const st = id => result.subtasks.find(s => s.id === id)
  chk('S66j: round 1 redoes both (core at deep@max, ui at builder); round 2 spawns nothing',
    countCalls(calls, 'redo:deep@max:core') === 1 && countCalls(calls, 'redo:ui') === 1 && countCalls(calls, 'redo:') === 2 &&
    !fableSpawned(calls) && result.remediation.rounds === 2)
  chk('S66j: needsUser = [core] only; core needs-user, ui ok, both 2 attempts',
    JSON.stringify(result.needsUser) === '["core"]' && st('core').status === 'needs-user' && st('ui').status === 'ok' &&
    st('core').attempts === 2 && st('ui').attempts === 2 && st('ui').tier === 'builder')
  chk('S66j: the only escalation is core deep -> user; the run is failed (check still red) and incomplete',
    escChain(result) === 'deep->user' && result.escalations[0].id === 'core' &&
    result.failed === true && result.incomplete === true && result.checks[0].pass === false)
}

// ════════════════ Wave 22: deep review 2026-10-05 (waves 16–21) fixes ════════════════

// ---- Scenario 67 (H1): an objective check counts only on the shell's own CHECKRC line.
// Every reply below used to read as pass=true (no bare FAIL line); each is now a dead
// gate: retried once, then pass null and INCOMPLETE — never green, never remediated.
{
  const dead = ['**FAIL**', 'tests ran\nFAILED', 'Result: FAIL', 'ESCALATE: the suite is broken',
    'I can\'t help with running that command, as it may be unsafe.', 'all good\nPASS', 'CHECKRC', 'CHECKRC x', 'ok\nCHECKRC 0 (exit)', '']
  let allDead = true
  for (const reply of dead) {
    const { result, calls, logs } = await run(
      { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never' },
      { 'builder:': ['did t1'], 'verify:objective-check': [reply] })
    if (!(countCalls(calls, 'verify:objective-check') === 2 && result.checks[0].pass === null && result.incomplete === true &&
      result.failed === false && result.remediation === null && logs.some(l => l.includes('check#0 gate gave no usable verdict')))) {
      allDead = false
      console.log(`  (S67 reply not dead: ${JSON.stringify(reply)})`)
    }
  }
  chk('S67: **FAIL** / FAILED / Result: FAIL / ESCALATE / a refusal / an untagged PASS / a garbled tag → retried once, then pass null + INCOMPLETE (never green)', allDead)
  const red = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never' },
    { 'builder:': ['did t1'], 'verify:objective-check': ['a.js: 1 failing\nCHECKRC 2'], 'redo:': ['fixed'], 'verify:recheck': ['```\nok\nCHECKRC 0\n```'] })
  chk('S67: CHECKRC 2 is a failure (remediated); a fenced CHECKRC 0 on the re-check is green',
    red.result.remediation && red.result.remediation.rounds === 1 && countCalls(red.calls, 'redo:t1') === 1 && red.result.checks[0].pass === true && red.result.incomplete === false)
  const last = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never' },
    { 'builder:': ['did t1'], 'verify:objective-check': ['PASS: S61 prints\nCHECKRC 0\nmore output\nCHECKRC 1'], 'redo:': ['fixed'], 'verify:recheck': ['CHECKRC 0'] })
  chk('S67: the LAST CHECKRC line decides (a CHECKRC 0 inside the command\'s own output never masks the shell\'s 1)', last.result.remediation !== null && countCalls(last.calls, 'redo:t1') === 1)
  const retry = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never' },
    { 'builder:': ['did t1'], 'verify:objective-check': ['Result: PASS', 'ok\nCHECKRC 0'] })
  chk('S67: an unusable first reply, then a tagged one → retried once and green', countCalls(retry.calls, 'verify:objective-check') === 2 &&
    retry.result.checks[0].pass === true && retry.result.incomplete === false)
  const p = retry.calls.find(c => c.label === 'verify:objective-check#0').prompt
  chk('S67: the check runs as ONE command: the plan\'s command braced, its tail, then the shell\'s CHECKRC line',
    p.includes('out=$( { { make test ; } ; } 2>&1 ); rc=$?;') && p.includes('tail -n 40; echo "CHECKRC $rc"') && p.includes('from the repo root'))
}

// ---- Scenario 68 (H2): the reviewer counts only on a positive PASS / FIX / ESCALATE.
{
  const fix = await run(
    { subtasks: [ST('t1', 'builder', ['a.js'])] },
    { 'builder:': ['did t1'], 'verify:reviewer': ['**FIX**: a.js drops the edge case'], 'redo:': ['fixed'], 'verify:re-review': ['pass — looks right now'] })
  chk('S68: **FIX** is a FIX (remediated), and a lowercase "pass" on the re-review is PASS',
    fix.result.remediation && countCalls(fix.calls, 'redo:t1') === 1 && fix.result.review.verdict === 'PASS' && fix.result.incomplete === false && fix.result.failed === false)
  let allDead = true
  for (const reply of ['Looks fine to me.', 'I cannot review this repository.', 'PASSED', 'Verdict: PASS', '']) {
    const { result, calls } = await run({ subtasks: [ST('t1', 'builder', ['a.js'])] }, { 'builder:': ['did t1'], 'verify:reviewer': [reply] })
    if (!(countCalls(calls, 'verify:reviewer') === 2 && result.review.ran === true && result.review.verdict === null &&
      result.incomplete === true && result.failed === false && result.remediation === null)) { allDead = false; console.log(`  (S68 reply not dead: ${JSON.stringify(reply)})`) }
  }
  chk('S68: prose, a refusal, PASSED, "Verdict: PASS" or an empty reply → reviewer retried once, then verdict null + INCOMPLETE (never PASS)', allDead)
  const again = await run({ subtasks: [ST('t1', 'builder', ['a.js'])] }, { 'builder:': ['did t1'], 'verify:reviewer': ['Let me look.', 'PASS'] })
  chk('S68: a prose reply then PASS → retried once, PASS, complete', countCalls(again.calls, 'verify:reviewer') === 2 && again.result.review.verdict === 'PASS' && again.result.incomplete === false)
}

// ---- Scenario 69 (H3): args.repo — checks, reviewer, cross-review, briefs and WORKDIR
// all name the plan's tree; bakeoff.repo defaults to it; a disagreeing pair throws.
{
  const R = '/w/tree'
  const { result, calls } = await run(
    { repo: `${R}/`, subtasks: [LV('c', 'builder', ['c.js']), LV('x', 'builder', ['x.js'], { vendor: 'codex' })], checks: ['make test'], review: 'always', crossReview: true },
    { 'builder:': ['did c'], 'codex:': [EXT('did x')], ...GREEN, 'verify:reviewer': ['PASS'], 'verify:cross-review:codex': ['CROSS-REVIEW (codex · review · exit 0)\nno issues'] })
  const chkP = calls.find(c => c.label === 'verify:objective-check#0').prompt
  const revP = calls.find(c => c.label === 'verify:reviewer').prompt
  const xrP = calls.find(c => c.label === 'verify:cross-review:codex').prompt
  const extP = calls.find(c => c.opts.agentType === 'triage-external').prompt
  const workP = calls.find(c => c.label === 'builder:c').prompt
  chk('S69: checks run as cd <repo> && { cmd }', chkP.includes(`out=$( { cd '${R}' && { make test ; } ; } 2>&1 )`) && !chkP.includes('from the repo root'))
  chk('S69: the reviewer reads git -C <repo> under a Repository: header', revP.startsWith(`Repository: ${R}\n`) &&
    revP.includes(`\`git -C '${R}' status\``) && revP.includes(`\`git -C '${R}' diff\``))
  chk('S69: the cross-review brief: VENDOR, MODE=review, Repository:, git -C <repo>', xrP.startsWith(`VENDOR=codex\nMODE=review\nRepository: ${R}\n`) &&
    xrP.includes(`\`git -C '${R}' diff\``))
  chk('S69: the external header carries WORKDIR=<repo>; worker briefs open with Repository:',
    extP.split('\n')[0] === `VENDOR=codex LEVEL=builder WORKDIR=${R}` && workP.startsWith(`Repository: ${R} `) && extP.includes(`Repository: ${R} `))
  chk('S69: the run is otherwise unchanged (green, complete)', result.failed === false && result.incomplete === false)
  const bo = await run(
    { repo: R, subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({}, { repo: undefined }) },
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ sessionTop: R, repoTop: R })], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  const dP = bo.calls.find(c => c.label === 'bakeoff:dirty:t1').prompt
  chk('S69: bakeoff.repo defaults to args.repo: the compare and the apply target it, the clean check reads args.repo\'s top level',
    bo.workflows.length === 1 && bo.workflows[0].args.repo === R && bo.result.bakeoffs[0].applied === 'planned' &&
    bo.calls.find(c => c.label === 'bakeoff:apply:t1').prompt.includes(`--repo '${R}'`) &&
    dP.includes(`sessionTop %s\\n' "$(t=$(git -C '${R}' rev-parse --show-toplevel`) && !dP.includes('$(git rev-parse'))
  const same = await run(
    { repo: R, subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({}, { repo: `${R}/` }) },
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ sessionTop: R, repoTop: R })], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S69: args.repo and the same bakeoff.repo (trailing slash) are accepted', same.workflows.length === 1)
  const diff = await runExpectingThrow({ repo: R, subtasks: [BST('t1', 'builder')], checks: ['make test'], bakeoff: BO() })
  chk('S69: args.repo and a different bakeoff.repo → throws before any spawn', diff.threw && /name different trees/.test(diff.message) && diff.calls.length === 0)
  const rel = await runExpectingThrow({ repo: 'w/tree', subtasks: [ST('t1', 'builder', ['a.js'])] })
  chk('S69: a relative args.repo → throws before any spawn', rel.threw && /args\.repo must be an absolute path/.test(rel.message) && rel.calls.length === 0)
  const none = await runExpectingThrow({ subtasks: [BST('t1', 'builder')], checks: ['make test'], bakeoff: BO({}, { repo: undefined }) })
  chk('S69: no args.repo and no bakeoff.repo → throws', none.threw && /args\.bakeoff\.repo must be/.test(none.message))
  const unset = await run({ subtasks: [ST('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'always' },
    { 'builder:': ['did t1'], ...GREEN, 'verify:reviewer': ['PASS'] })
  chk('S69: args.repo unset → no Repository: header, plain git, checks from the repo root (today\'s behaviour)',
    !unset.calls.some(c => c.prompt.includes('Repository:')) && unset.calls.find(c => c.label === 'verify:reviewer').prompt.includes('`git status`') &&
    !unset.calls.some(c => c.prompt.includes('WORKDIR=')))
}

// ---- Scenario 70 (M2): a build reply that wrote nothing is not work — exit 6, CHANGED
// FILES: none, or no exit 0 in the header → the same-level Claude fallback.
{
  const cases = [
    ['EXTERNAL (codex · build · exit 6)\nCHANGED FILES: none\nNO SENTINEL\npatch at /tmp/p', 'exit 6'],
    ['EXTERNAL (codex · build · exit 0)\nCHANGED FILES: none\nDONE exit=0', 'CHANGED FILES: none'],
    ['EXTERNAL (codex · build)\nCHANGED FILES: x.js', 'no exit code'],
  ]
  let ok = true
  for (const [reply, why] of cases) {
    const { result, calls } = await run(
      { subtasks: [LV('x', 'builder', ['x.js'], { vendor: 'codex' })], checks: ['make test'], review: 'never' },
      { 'codex:builder:': [reply], 'builder←codex:': ['did x on claude'], ...GREEN })
    const u = result.external.codex.unavailable
    if (!(countCalls(calls, 'builder←codex:x') === 1 && statusOf(result, 'x') === 'ok' && JSON.stringify(result.external.codex.ranExternally) === '[]' &&
      u.length === 1 && u[0].kind === 'unavailable' && u[0].reason.includes(why) &&
      result.escalations.some(e => e.id === 'x' && e.from === 'codex:builder' && e.to === 'builder'))) { ok = false; console.log(`  (S70 case failed: ${why})`) }
  }
  chk('S70: exit 6 / CHANGED FILES: none / no exit code → unavailable, re-run on Claude builder, never in ranExternally', ok)
  const work = await run(
    { subtasks: [LV('x', 'builder', ['x.js'], { vendor: 'codex' })], checks: ['make test'], review: 'never' },
    { 'codex:builder:': ['EXTERNAL (codex · build · exit 0)\nCHANGED FILES: x.js\nDONE exit=0'], ...GREEN })
  chk('S70: exit 0 with a changed file is work (no fallback)', countCalls(work.calls, 'builder←codex:') === 0 && JSON.stringify(work.result.external.codex.ranExternally) === '["x"]')
}

// ---- Scenario 71 (M11): cross-review findings need a positive CROSS-REVIEW ( header.
{
  const xr = async reply => run(
    { subtasks: [LV('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never', crossReview: true },
    { 'builder:': ['did t1'], ...GREEN, 'verify:cross-review:codex': [reply] })
  const ref = await xr('Checking the brief.\nREFUSED: this repository is excluded from cross-vendor agents')
  chk('S71: a refusal after a preamble → ran false, no findings, refused names codex with the reason',
    ref.result.crossReview.ran === false && Object.keys(ref.result.crossReview.findings).length === 0 &&
    ref.result.crossReview.refused.length === 1 && ref.result.crossReview.refused[0].vendor === 'codex' && /excluded/.test(ref.result.crossReview.refused[0].reason) &&
    ref.logs.some(l => l.startsWith('⚠ Cross-review produced no findings from codex (refused')))
  const un = await xr('UNAVAILABLE: ext-run.sh exited 4 (empty result)')
  chk('S71: UNAVAILABLE → ran false, unavailable kind unavailable', un.result.crossReview.ran === false &&
    un.result.crossReview.unavailable[0].kind === 'unavailable' && un.result.crossReview.refused.length === 0)
  const bare = await xr('codex says core.js looks wrong')
  chk('S71: a reply with no CROSS-REVIEW ( header → unavailable (malformed), never findings', bare.result.crossReview.ran === false &&
    bare.result.crossReview.unavailable[0].kind === 'malformed' && !('codex' in bare.result.crossReview.findings))
  const none = await xr(null)
  chk('S71: no reply → unavailable (no-reply)', none.result.crossReview.unavailable[0].kind === 'no-reply')
  const good = await xr('CROSS-REVIEW (codex · review · exit 0)\nEXTERNAL (fake)\nfinding: a.js')
  chk('S71: a CROSS-REVIEW ( header → findings, ran true; the brief carries MODE=review on line 2',
    good.result.crossReview.ran === true && good.result.crossReview.findings.codex.includes('finding: a.js') &&
    good.calls.find(c => c.label === 'verify:cross-review:codex').prompt.split('\n')[1] === 'MODE=review')
}

// ---- Scenario 72 (M3): subtask files are normalised to repo-relative at entry; with a
// bake-off on, a path that cannot be made repo-relative throws before any spawn.
{
  const norm = await run(
    { subtasks: [LV('t1', 'builder', ['./src/a.js', '/r/repo/src//b.js', 'src/c/'], { checks: ['node t.mjs'] })], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' })).catch(e => ({ threw: String(e && e.message) }))
  const { workflows = [], calls = [] } = norm
  chk('S72: ./ and absolute-under-repo paths reach the compare and the clean check repo-relative',
    !norm.threw && workflows.length === 1 && JSON.stringify(workflows[0].args.files) === '["src/a.js","src/b.js","src/c"]' &&
    calls.find(c => c.label === 'bakeoff:dirty:t1').prompt.includes(`status --porcelain -- 'src/a.js' 'src/b.js' 'src/c'`))
  for (const [f, what] of [['/elsewhere/x.js', 'absolute elsewhere'], ['../x.js', 'a .. component'], ['/r/repo', 'the repo itself']]) {
    const t = await runExpectingThrow({ subtasks: [LV('t1', 'builder', [f], { checks: ['node t.mjs'] })], checks: ['make test'], bakeoff: BO() })
    chk(`S72: with a bake-off, ${what} (${f}) → throws before any spawn`, t.threw && /files must be repo-relative/.test(t.message) && t.calls.length === 0)
  }
  const plain = await run({ subtasks: [ST('t1', 'builder', ['/abs/x.js', './y.js'])], checks: ['make test'], review: 'never' },
    { 'builder:': ['did t1'], ...GREEN })
  chk('S72: without a bake-off or repo, an absolute file is kept (only ./ is dropped)', plain.calls.find(c => c.label === 'builder:t1').prompt.includes('Relevant files: /abs/x.js, y.js'))
}

// ---- Scenario 73 (X1): a Fable-family model is never a bake-off candidate at ANY level,
// planned or challenger, with or without noFable.
{
  const FABLE = 'claude-fable-5-1'
  for (const nf of [false, true]) {
    const ch = await run(
      { subtasks: [BST('core', 'deep')], checks: ['make test'], review: 'never', noFable: nf,
        bakeoff: BO({ challengerMix: { codex: 0, claude: 1 }, challengers: { deep: { claude: [{ model: FABLE, effort: 'high' }], codex: [] } } }) },
      { ...CLEAN, 'deep:': ['did core'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
    chk(`S73: a deep Fable challenger is never offered (noFable ${nf}) → no-challenger, no compare`,
      ch.workflows.length === 0 && ch.result.bakeoffSkipped[0].reason === 'no-challenger' && countCalls(ch.calls, 'deep:core') === 1)
    const cfg = BO({}, {})
    cfg.config.levels.deep.claude = { model: FABLE, effort: 'high' }
    const pl = await run(
      { subtasks: [BST('core', 'deep')], checks: ['make test'], review: 'never', noFable: nf, bakeoff: cfg },
      { ...CLEAN, 'deep:': ['did core'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
    chk(`S73: a planned deep subtask whose level model is Fable-family is never sampled (noFable ${nf}) → planned-fable`,
      pl.workflows.length === 0 && pl.result.bakeoffSkipped[0].reason === 'planned-fable')
  }
  const mix = await run(
    { subtasks: [BST('core', 'deep')], checks: ['make test'], review: 'never',
      bakeoff: BO({ challengerMix: { codex: 0, claude: 1 }, challengers: { deep: { claude: [{ model: FABLE, effort: 'high' }], codex: [{ model: 'gpt-6-astra', effort: 'high' }] } } }) },
    { ...CLEAN, ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S73: with a Fable entry and a codex one, the codex one is drawn', mix.workflows.length === 1 && mix.workflows[0].args.candidates[1].model === 'gpt-6-astra')
}

// ---- Scenario 74 (L8): a round 1 that re-ran nothing does not re-verify.
{
  const { result, calls } = await run(
    { subtasks: [LV('core', 'deep', ['core.js'], { effort: 'max' })], review: 'always', noFable: true },
    { 'deep:': ['did core'], 'verify:reviewer': ['ESCALATE: core.js approach wrong'] })
  chk('S74: noFable stop in round 1 → nothing re-run, no re-review, the round-1 verdict stands; needs-user',
    countCalls(calls, 'redo:') === 0 && countCalls(calls, 'verify:re-review') === 0 && countCalls(calls, 'verify:reviewer') === 1 &&
    result.review.verdict === 'ESCALATE' && JSON.stringify(result.needsUser) === '["core"]' && result.incomplete === true)
}

// ---- Scenario 75 (M8 / M6 / M12): the ingest result is recorded at RUN time (ts from
// the clean check, null models resolved from args.bakeoff.config); a pass with no real
// in-scope diff is ingested invalid; the clean check is ONE strict tagged reply.
{
  const cfg = BO()
  const { result } = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: cfg },
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ now: '2026-10-05T09:08:07Z' })], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  const r = result.ingest[0].result
  const want = cfg.config.levels.builder.claude
  chk('S75 (M8): ingest result ts = the clean check\'s run-time clock', r.ts === '2026-10-05T09:08:07Z')
  chk('S75 (M8): the planned Claude candidate (model null from the compare) carries the config\'s model/effort, modelFrom tiers; the challenger keeps its own',
    r.candidates[0].model === want.model && r.candidates[0].effort === (want.effort || null) && r.candidates[0].modelFrom === 'tiers' &&
    r.candidates[1].model === 'gpt-6-sol' && r.candidates[1].modelFrom === null)
  const noop = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET,
    CMP({ planned: 'pass', challenger: 'pass' }, { cand: { planned: { diffstat: null }, challenger: { outOfScope: true } } }))
  chk('S75 (M6): an empty-diff pass and an out-of-scope pass are ingested invalid, never pass (and nothing applied)',
    noop.result.ingest.length === 1 && noop.result.ingest[0].result.candidates.every(c => c.status === 'invalid') && noop.result.bakeoffs[0].applied === null)
  const fails = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'fail', challenger: 'fail' }, { cand: { planned: { diffstat: null } } }))
  chk('S75 (M6): a fail stays a fail in the ingest', fails.result.ingest[0].result.candidates.every(c => c.status === 'fail'))
  // M12: strict parse — every malformed reply is retried once, then the sample is skipped.
  const bad = [
    'CLEANCHECK rc 0\nCLEANCHECK sessionTop /r/repo\nCLEANCHECK repoTop /r/repo\nCLEANCHECK now 2026-10-05T12:00:00Z',            // no end
    p => `${DIRTY_OK(p)}\nCLEANCHECK rc 0`,                                                                                             // end not last, rc twice
    p => DIRTY_OK(p).replace('CLEANCHECK rc 0', 'CLEANCHECK rc null'),                                                                 // rc not a status
    p => DIRTY_OK(p).replace('2026-10-05T12:00:00Z', 'today'),                                                                     // now not ISO
    p => DIRTY_OK(p).replace('CLEANCHECK repoTop /r/repo', 'CLEANCHECK repoTop r/repo'),                                             // relative top
    'porcelain: ""\nrc: 0\nsessionTop: /r/repo',                                                                                // a paraphrase
  ]
  let strict = true
  for (const reply of bad) {
    const x = await run(
      { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
      { ...CLEAN, 'bakeoff:dirty:': [reply], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
    if (!(x.workflows.length === 0 && countCalls(x.calls, 'bakeoff:dirty:t1') === 2 && x.result.bakeoffs[0].reason === 'dirty check unavailable' &&
      countCalls(x.calls, 'builder:t1') === 1 && x.logs.some(l => l.includes('clean check gave no usable reply')))) { strict = false; console.log(`  (S75 lax on: ${JSON.stringify(String(reply).slice(0, 60))})`) }
  }
  chk('S75 (M12): a clean-check reply missing/duplicating a tag, a non-status rc, a bad time, a relative top or a paraphrase → retried once, then skipped (dirty check unavailable)', strict)
  const second = await run(
    { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'bakeoff:dirty:': ['Sure! Running it now.', p => `Output:\n\`\`\`\n${DIRTY_OK(p)}\n\`\`\``], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S75 (M12): a chatty first reply, then the tagged stdout (fenced) → retried once and sampled', second.workflows.length === 1 && countCalls(second.calls, 'bakeoff:dirty:t1') === 2 &&
    second.result.bakeoffs[0].applied === 'planned')
}

// ---- Scenario 76 (Wave 23): toolchain pre-flight. Checks that run a gitignored or
// untracked repo path (.venv/bin/python) would exit 127 in every staged worktree: the
// clean check asks about every path the checks name, and an ignored/untracked one that
// no .triage-stage-links entry covers skips the bake-off BEFORE anything is staged.
{
  const TOOL = 'checks need an untracked toolchain'
  const VCHK = ['.venv/bin/python -m pytest tests/test_t1.py']
  const plan = (checks = VCHK) => ({ subtasks: [BST('t1', 'builder', { checks })], checks: ['make test'], review: 'never', bakeoff: BO() })
  const { result, workflows, calls, logs } = await run(plan(),
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ paths: { '.venv/bin/python': 'ignored' } })], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  const d = calls.find(c => c.label === 'bakeoff:dirty:t1')
  chk('S76: the clean check asks about every path the checks name, and asks the stage-link OWNER (link --check at HEAD), in the ONE command — no copy of its rules',
    d && JSON.stringify(askedOf(d.prompt)) === JSON.stringify(['.venv/bin/python', 'tests/test_t1.py']) &&
    d.prompt.includes(`~/.claude/scripts/stage-worktree.sh link --check --repo '/r/repo' --base HEAD`) && !d.prompt.includes('.triage-stage-links') &&
    d.prompt.includes('CLEANCHECK path %s %s') && d.prompt.includes('CLEANCHECK linkcheck ') && countCalls(calls, 'bakeoff:dirty:') === 1)
  chk('S76: an ignored toolchain path with no stage-link → no compare, skipped with the toolchain reason, nothing ingested',
    workflows.length === 0 && result.bakeoffs.length === 1 && result.bakeoffs[0].outcome === 'skipped' && result.bakeoffs[0].reason === TOOL &&
    JSON.stringify(result.bakeoffs[0].untracked) === '[".venv/bin/python"]' && result.ingest.length === 0)
  chk('S76: …the subtask ran in place as usual, and the skip names the path', countCalls(calls, 'builder:t1') === 1 && statusOf(result, 't1') === 'ok' &&
    logs.some(l => l.includes(TOOL) && l.includes('.venv/bin/python is ignored')))
  const untr = await run(plan(['./scripts/local-run.sh']),
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ paths: { 'scripts/local-run.sh': 'untracked' } })], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S76: an untracked (present, not ignored) script run as ./x → skipped too', untr.workflows.length === 0 && untr.result.bakeoffs[0].reason === TOOL &&
    JSON.stringify(askedOf(untr.calls.find(c => c.label === 'bakeoff:dirty:t1').prompt)) === '["scripts/local-run.sh"]')
  // Covered by a path the owner LINKS (the path itself, or a directory above it) → the bake-off runs.
  for (const links of [['.venv'], ['.venv/bin/python'], ['node_modules', '.venv']]) {
    const cov = await run(plan(),
      { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ paths: { '.venv/bin/python': 'ignored' }, links })], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
    chk(`S76: the owner linking ${JSON.stringify(links)} covers .venv/bin/python → the bake-off runs and applies`,
      cov.workflows.length === 1 && cov.result.bakeoffs[0].applied === 'planned' && !('untracked' in cov.result.bakeoffs[0]))
  }
  // An entry the owner REFUSED covers nothing: the refusal is named; a BOUND one skips with its own reason.
  const refusedRun = await run(plan(),
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ paths: { '.venv/bin/python': 'ignored' }, refused: [{ path: '.venv', reason: 'already exists in the worktree' }] })], 'builder:': ['did it'], ...GREEN },
    NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S76: an entry the owner refused does not cover → skipped with the toolchain reason, the refusal in the log',
    refusedRun.workflows.length === 0 && refusedRun.result.bakeoffs[0].reason === TOOL && refusedRun.logs.some(l => l.includes('was refused: already exists in the worktree')))
  const BOUND = 'linked toolchain imports the source repo'
  const boundRun = await run(plan(),
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ paths: { '.venv/bin/python': 'ignored' }, refused: [{ path: '.venv', reason: 'imports the source repo: lib/x.pth (an editable install) names /r/repo' }] })], 'builder:': ['did it'], ...GREEN },
    NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S76: a toolchain the owner refused as BOUND to the source repo → skipped "linked toolchain imports the source repo", run in place, nothing ingested',
    boundRun.workflows.length === 0 && boundRun.result.bakeoffs[0].reason === BOUND && JSON.stringify(boundRun.result.bakeoffs[0].untracked) === '[".venv/bin/python"]' &&
    boundRun.result.ingest.length === 0 && countCalls(boundRun.calls, 'builder:t1') === 1 && boundRun.logs.some(l => l.includes(BOUND)))
  // The owner FAILED (an opt-in it could not read): no bake-off, no retry; a path git could not classify is a gap.
  const ownerFail = await run(plan(),
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ paths: { '.venv/bin/python': 'ignored' }, linkRc: 1 })], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S76: link --check exiting non-zero → no bake-off ("stage-link check failed"), never read as no links, not retried',
    ownerFail.workflows.length === 0 && ownerFail.result.bakeoffs[0].reason === 'stage-link check failed' && countCalls(ownerFail.calls, 'bakeoff:dirty:t1') === 1 &&
    countCalls(ownerFail.calls, 'builder:t1') === 1)
  const errState = await run(plan(),
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ paths: { '.venv/bin/python': 'error' }, links: ['node_modules'] })], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S76: a check path git could not classify (state error) is a gap → skipped', errState.workflows.length === 0 && errState.result.bakeoffs[0].reason === TOOL)
  const near = await run(plan(),
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ paths: { '.venv/bin/python': 'ignored' }, links: ['.ven', '.venv/bin/pyth', 'venv'] })], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S76: a stage-link that is only a string prefix (.ven, .venv/bin/pyth) does not cover → skipped', near.workflows.length === 0 && near.result.bakeoffs[0].reason === TOOL)
  const fine = await run(plan(['node tests/new_test.mjs', 'make -C build check']),
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ paths: { 'tests/new_test.mjs': 'absent' } })], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S76: an absent path (a file the subtask creates) and tracked paths → the bake-off runs', fine.workflows.length === 1 && fine.result.bakeoffs[0].applied === 'planned')
  // checkPaths(): which words count as repo-relative paths.
  const words = await run(plan(['A=x/y ./scripts/run.sh --out=build/out/ http://h/p ~/home/x /abs/p $HOME/x ../up/x a/./b "q/r s" t/*.py ./ x/y']),
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY()], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S76: checkPaths keeps ./x and repo-relative words; drops VAR=/--opt= values, URLs, ~, absolute, $VAR, .. and . components, globs, duplicates',
    JSON.stringify(askedOf(words.calls.find(c => c.label === 'bakeoff:dirty:t1').prompt)) === '["scripts/run.sh","q/r","x/y"]')
  // Only INPUTS are dependencies: outputs (redirection targets, option values, the value
  // after an output option) are never asked about, so a gitignored build/ never skips.
  const IO = ['.venv/bin/python -m pytest --junitxml=build/x.xml --cov-report html:cov/h tests/t.py > build/out.log 2>&1',
    'cc -o out/bin src/main.c && cat < data/in.txt >>logs/run.log && FOO=bar/baz node_modules/.bin/tool --basetemp tmp/pt &> logs/all.log',
    'tee build/tee.log <<< "x/y" && cat <<EOF2 && sh scripts/gen.sh --output-dir gen/out 2> err/e.log']
  const io = await run(plan(IO), { ...CLEAN, 'bakeoff:dirty:': [DIRTY()], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S76: checkPaths asks only about inputs (executables, files read, < inputs) — never a > / >> / 2> / &> target, a --x=/VAR= value, the value after -o/--basetemp/--*report*/--output-dir, a here-string or heredoc word',
    JSON.stringify(askedOf(io.calls.find(c => c.label === 'bakeoff:dirty:t1').prompt)) ===
      '[".venv/bin/python","tests/t.py","src/main.c","data/in.txt","node_modules/.bin/tool","build/tee.log","scripts/gen.sh"]')
  const outRun = await run(plan(['python3 -m pytest --junitxml=build/results.xml > build/pytest.log']),
    { ...CLEAN, 'bakeoff:dirty:': [DIRTY({ paths: { 'build/results.xml': 'ignored', 'build/pytest.log': 'ignored' } })], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S76: a check whose only paths are OUTPUTS under a gitignored build/ is no toolchain gap → the bake-off runs',
    outRun.workflows.length === 1 && outRun.result.bakeoffs[0].applied === 'planned' && askedOf(outRun.calls.find(c => c.label === 'bakeoff:dirty:t1').prompt).length === 0)
  // Strict parse of the new tags: a lost path line, an unknown state, an extra path line,
  // no linkrc, an empty / garbled / wrong-shape owner answer with linkrc 0 → retried
  // once, then 'dirty check unavailable' (never "no links").
  const bad = [
    p => DIRTY()(p).replace('CLEANCHECK path tracked tests/test_t1.py\n', ''),
    p => DIRTY()(p).replace('CLEANCHECK path tracked .venv', 'CLEANCHECK path maybe .venv'),
    p => DIRTY()(p).replace('CLEANCHECK end', 'CLEANCHECK path tracked other/x\nCLEANCHECK end'),
    p => DIRTY()(p).replace('CLEANCHECK linkrc 0\n', ''),
    p => DIRTY()(p).replace(/\nCLEANCHECK end$/, ''),                                // complete but truncated before the end marker
    DIRTY({ linkcheck: '' }),
    DIRTY({ linkcheck: '{"step":"link-check"' }),
    DIRTY({ linkcheck: `${LINKCHECK()} ${LINKCHECK()}` }),
    DIRTY({ linkcheck: LINKCHECK().replace('"link-check"', '"link"') }),
    DIRTY({ linkcheck: LINKCHECK().replace('"links":[]', '"links":"none"') }),
    DIRTY({ linkcheck: LINKCHECK(['../up']) }),
    DIRTY({ linkcheck: LINKCHECK([], [{ path: '.venv' }]) }),
    DIRTY({ linkcheck: LINKCHECK().replace('}', ',"env":{"PYTHONPATH":"src"}}') }),   // an outdated owner's stage env
    p => DIRTY()(p).replace('CLEANCHECK linkcheck ', 'CLEANCHECK linkcheck {}\nCLEANCHECK linkcheck '),
  ]
  let strict = true
  for (const reply of bad) {
    const x = await run(plan(), { ...CLEAN, 'bakeoff:dirty:': [reply], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
    if (!(x.workflows.length === 0 && countCalls(x.calls, 'bakeoff:dirty:t1') === 2 && x.result.bakeoffs[0].reason === 'dirty check unavailable' && countCalls(x.calls, 'builder:t1') === 1)) {
      strict = false; console.log(`  (S76 lax on: ${String(reply)})`)
    }
  }
  chk('S76: a lost/extra path line, an unknown path state, no linkrc, no end marker, an empty / garbled / doubled / wrong-shape owner answer → retried once, then skipped (dirty check unavailable)', strict)
}

// ---- Scenario 77 (Wave 23): every candidate graded invalid because its checks could
// not run (triage-compare invalidReason 'check-environment', rc 126/127) → the bake-off
// is skipped with the toolchain reason, nothing is ledgered, the subtask runs in place.
{
  const TOOL = 'checks need an untracked toolchain'
  const ENV = rc => ({ status: 'invalid', applies: true, rc, invalidReason: 'check-environment', diffstat: DIFF, patch: '/o/bake/t1/x.patch' })
  const plan = { subtasks: [BST('t1', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() }
  const { result, workflows, calls, logs } = await run(plan, { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET,
    CMP({ planned: 'invalid', challenger: 'invalid' }, { cand: { planned: ENV(127), challenger: ENV(126) } }))
  chk('S77: every candidate check-environment → skipped with the toolchain reason, no ingest, no apply',
    workflows.length === 1 && result.bakeoffs[0].outcome === 'skipped' && result.bakeoffs[0].reason === TOOL && result.bakeoffs[0].applied === null &&
    result.ingest.length === 0 && countCalls(calls, 'bakeoff:apply:') === 0)
  chk('S77: …the subtask ran in place as usual', countCalls(calls, 'builder:t1') === 1 && statusOf(result, 't1') === 'ok' && logs.some(l => l.includes(TOOL)))
  const mixed = await run(plan, { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET,
    CMP({ planned: 'invalid', challenger: 'fail' }, { cand: { planned: ENV(127), challenger: { diffstat: null } } }))
  chk('S77: one candidate check-environment, the other a real fail → not the toolchain skip; the env one is ingested invalid, never pass/fail',
    mixed.result.bakeoffs[0].outcome === 'in-place' && mixed.result.bakeoffs[0].reason !== TOOL && mixed.result.ingest.length === 1 &&
    mixed.result.ingest[0].result.candidates.find(c => c.label === 'planned').status === 'invalid' && countCalls(mixed.calls, 'builder:t1') === 1)
  const plainInvalid = await run(plan, { ...CLEAN, 'builder:': ['did it'], ...GREEN }, NO_BUDGET,
    CMP({ planned: 'invalid', challenger: 'invalid' }, { cand: { planned: { invalidReason: null }, challenger: ENV(127) } }))
  chk('S77: invalid for another reason + check-environment → an ordinary in-place, not the toolchain skip',
    plainInvalid.result.bakeoffs[0].outcome === 'in-place' && plainInvalid.result.bakeoffs[0].reason !== TOOL)
}

// ---- Scenario 78 (Wave 23): the clean-check command against a REAL git repo (bash),
// with the REPO's stage-worktree.sh as the owner (the command's ~/.claude/scripts/ is
// pointed at this checkout): tracked / ignored / untracked / absent states; the owner's
// own rules decide what is linkable — an uncommitted list is not read, an entry it does
// not accept (./.venv/ unnormalized, local.sh not gitignored) covers nothing, a
// toolchain bound to the source repo (an editable .pth, a relative .pth into the repo)
// is skipped with its own reason, and a committed .triage-stage-env lifts nothing.
{
  const TOOL = 'checks need an untracked toolchain'
  const BOUND = 'linked toolchain imports the source repo'
  const tmp = realpathSync(mkdtempSync(join(tmpdir(), 'wfs-s78-')))
  const repo = join(tmp, 'repo')
  const scripts = join(here, '..', 'scripts')
  try {
    const git = (...a) => execFileSync('git', ['-C', repo, '-c', 'user.name=t', '-c', 'user.email=t@t', '-c', 'commit.gpgsign=false', ...a], { stdio: 'pipe' })
    mkdirSync(join(repo, 'tests'), { recursive: true })
    mkdirSync(join(repo, '.venv', 'bin'), { recursive: true })
    mkdirSync(join(repo, '.venv', 'lib', 'site-packages'), { recursive: true })
    execFileSync('git', ['init', '-q', repo])
    writeFileSync(join(repo, '.gitignore'), '.venv/\n')
    writeFileSync(join(repo, 'tests', 't1.py'), 'x\n')
    writeFileSync(join(repo, '.venv', 'bin', 'python'), '#!/bin/sh\n')
    git('add', '.gitignore', 'tests/t1.py')
    git('commit', '-q', '-m', 'init')
    writeFileSync(join(repo, 'local.sh'), 'x\n')   // untracked, not ignored
    const shell = prompt => execFileSync('bash', ['-c', String(prompt).slice(String(prompt).indexOf('\n') + 1).split('~/.claude/scripts/').join(`${scripts}/`)], { encoding: 'utf8' })
    const CH = ['.venv/bin/python -m pytest tests/t1.py && ./local.sh && node tests/new.mjs']
    const CH2 = ['.venv/bin/python -m pytest tests/t1.py && node tests/new.mjs']
    const plan = (checks = CH) => ({ repo, subtasks: [LV('t1', 'builder', ['src/t1.js'], { checks })], checks: ['make test'], review: 'never',
      bakeoff: BO({}, { repo, outDir: join(tmp, 'bake') }) })
    let replies = []
    const dirtyRun = async checks => {
      replies = []
      return run(plan(checks), { ...CLEAN, 'bakeoff:dirty:': [p => { const o = shell(p); replies.push(o); return o }], 'builder:': ['did it'], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
    }
    const owner = () => { const m = (replies[0] || '').match(/^CLEANCHECK linkcheck (.*)$/m); try { return JSON.parse(m[1]) } catch (e) { return null } }
    const a = await dirtyRun()
    const txt = replies[0] || ''
    chk('S78: real repo — states tracked / ignored / untracked / absent, and the owner answers linkrc 0 with no links (no stage-links file)',
      txt.includes('CLEANCHECK path ignored .venv/bin/python\n') && txt.includes('CLEANCHECK path tracked tests/t1.py\n') &&
      txt.includes('CLEANCHECK path untracked local.sh\n') && txt.includes('CLEANCHECK path absent tests/new.mjs\n') && txt.includes('CLEANCHECK linkrc 0\n') &&
      owner() && owner().step === 'link-check' && owner().links.length === 0)
    chk('S78: real repo — .venv (ignored) and local.sh (untracked) uncovered → skipped before staging',
      a.workflows.length === 0 && a.result.bakeoffs[0].reason === TOOL && JSON.stringify(a.result.bakeoffs[0].untracked) === '[".venv/bin/python","local.sh"]')
    // A stage-links file only in the working tree is NOT read (the owner reads the commit).
    writeFileSync(join(repo, '.triage-stage-links'), '.venv\n')
    const b = await dirtyRun()
    chk('S78: real repo — an uncommitted .triage-stage-links is ignored by the owner → still skipped',
      owner() && owner().links.length === 0 && b.workflows.length === 0 && b.result.bakeoffs[0].reason === TOOL)
    // Committed, but entries the OWNER refuses: ./.venv/ (not normalized), local.sh (not gitignored).
    writeFileSync(join(repo, '.triage-stage-links'), '# toolchains\n\n  ./.venv/  \nlocal.sh\n')
    git('add', '.triage-stage-links')
    git('commit', '-q', '-m', 'links')
    const c = await dirtyRun()
    chk('S78: real repo — entries the owner refuses (./.venv/ unnormalized, local.sh not gitignored) cover nothing → skipped, refusals named',
      owner() && owner().links.length === 0 && JSON.stringify(owner().refused.map(r => r.reason)) === '["not a normalized repo-relative path","not gitignored in the repo"]' &&
      c.workflows.length === 0 && c.result.bakeoffs[0].reason === TOOL && c.logs.some(l => l.includes('local.sh is untracked (its .triage-stage-links entry was refused: not gitignored in the repo)')))
    writeFileSync(join(repo, '.triage-stage-links'), '.venv/\n')
    git('commit', '-q', '-am', 'links fixed')
    const d = await dirtyRun(CH2)
    chk('S78: real repo — a committed .venv/ the owner links covers .venv/bin/python → the bake-off runs',
      JSON.stringify(owner() && owner().links) === '[".venv"]' && d.workflows.length === 1 && d.result.bakeoffs[0].applied === 'planned')
    // A venv bound to the source repo (an editable .pth naming <repo>/src): skipped as such.
    writeFileSync(join(repo, '.venv', 'lib', 'site-packages', '__editable__.t-0.1.pth'), `${repo}/src\n`)
    const e = await dirtyRun(CH2)
    chk('S78: real repo — an editable .pth naming the repo makes the owner refuse .venv → skipped "linked toolchain imports the source repo"',
      e.workflows.length === 0 && e.result.bakeoffs[0].reason === BOUND && e.logs.some(l => l.includes('imports the source repo: lib/site-packages/__editable__.t-0.1.pth')))
    writeFileSync(join(repo, '.triage-stage-env'), 'PYTHONPATH=src\n')
    git('add', '.triage-stage-env')
    git('commit', '-q', '-m', 'env')
    const f = await dirtyRun(CH2)
    chk('S78: real repo — a committed .triage-stage-env (the retired override) lifts NOTHING → still skipped as bound, no env in the owner\'s answer',
      owner() && !('env' in owner()) && owner().links.length === 0 && f.workflows.length === 0 && f.result.bakeoffs[0].reason === BOUND)
    // A RELATIVE .pth entry that climbs out of the venv into the repo: bound too.
    rmSync(join(repo, '.venv', 'lib', 'site-packages', '__editable__.t-0.1.pth'))
    writeFileSync(join(repo, '.venv', 'lib', 'site-packages', 'rel.pth'), '../../../src\n')
    const g = await dirtyRun(CH2)
    chk('S78: real repo — a RELATIVE .pth entry resolving into the repo (../../../src) is bound → skipped "linked toolchain imports the source repo"',
      g.workflows.length === 0 && g.result.bakeoffs[0].reason === BOUND && g.logs.some(l => l.includes('imports the source repo: lib/site-packages/rel.pth puts')))
  } catch (e) {
    chk(`S78: real-repo clean check ran (${String(e && e.message).slice(0, 200)})`, false)
  } finally {
    rmSync(tmp, { recursive: true, force: true })
  }
}

// ════ Wave 31b: agy (Google Antigravity) as a plan vendor and a cross-review vendor ════
// A triage-external success reply for agy (agents/triage-external.md step 9, VENDOR=agy).
const EXT_AGY = body => `EXTERNAL (agy · build · exit 0)\n${body}`

// ---- Scenario 79: agy subtasks spawn triage-external with VENDOR=agy and Google's
// attestation — never codex's in its place, never both — at subtask and plan level.
{
  const { result, calls, logs } = await run(
    { subtasks: [LV('a1', 'builder', ['a.js'], { vendor: 'agy', effort: 'medium' }), LV('a2', 'quick', ['q.js'], { vendor: 'agy' }),
      LV('c1', 'builder', ['c.js'], { vendor: 'codex' })], checks: ['make test'], review: 'never' },
    { 'agy:': [EXT_AGY('CHANGED FILES: a.js\nDONE exit=0')], 'codex:': [EXT('CHANGED FILES: c.js')], ...GREEN })
  const a1 = calls.find(c => c.label === 'agy:builder:a1')
  const a2 = calls.find(c => c.label === 'agy:quick:a2')
  const c1 = calls.find(c => c.label === 'codex:builder:c1')
  chk('S79: an agy subtask spawns triage-external (the wrapper at its own effort), labelled agy:<level>:<id>',
    !!a1 && !!a2 && a1.opts.agentType === 'triage-external' && a2.opts.agentType === 'triage-external' && a1.opts.effort === undefined)
  chk('S79: exact agy header lines (EFFORT only when the plan set one)',
    firstLine(a1) === 'VENDOR=agy LEVEL=builder EFFORT=medium' && firstLine(a2) === 'VENDOR=agy LEVEL=quick')
  chk('S79: header, blank line, Google\'s attestation, blank line, then the full brief',
    a1.prompt.startsWith(`VENDOR=agy LEVEL=builder EFFORT=medium\n\n${ATTEST_AGY}\n\ndo a1\n`) && a1.prompt.includes('Acceptance criteria: works'))
  chk('S79: an agy brief never carries codex\'s attestation, and carries exactly one attestation (never both)',
    [a1, a2].every(c => !c.prompt.includes(ATTEST) && c.prompt.split('data boundary').length === 2))
  chk('S79: …and the codex brief in the same plan keeps codex\'s, never Google\'s',
    c1.prompt.split('\n')[2] === ATTEST && !c1.prompt.includes(ATTEST_AGY) && c1.prompt.split('data boundary').length === 2)
  chk('S79: the external routing is logged for agy', logs.some(l => l.startsWith('⚠ External routing: "a1" runs on agy at level builder (effort medium)')))
  chk('S79: report: agy subtasks ok on agy (tier agy:<level>), codex on codex',
    result.subtasks.map(x => `${x.id}:${x.tier}:${x.status}`).join() === 'a1:agy:builder:ok,a2:agy:quick:ok,c1:codex:builder:ok')
  chk('S79: report.external is keyed by both vendors in play, each with its own subtasks',
    Object.keys(result.external).sort().join() === 'agy,codex' &&
    JSON.stringify(result.external.agy) === JSON.stringify({ routed: ['a1', 'a2'], ranExternally: ['a1', 'a2'], returnedToClaude: [], refused: [], unavailable: [] }) &&
    JSON.stringify(result.external.codex.routed) === '["c1"]')
  // Plan-level vendor agy: subtasks without a vendor take it (deep, the ceiling, is fine);
  // one that names claude stays on Claude; WORKDIR follows args.repo.
  const p = await run(
    { repo: '/w/tree', vendor: 'agy', subtasks: [LV('p', 'deep', ['p.js'], { effort: 'xhigh' }), LV('k', 'deep', ['k.js'], { vendor: 'claude' })], checks: ['make test'], review: 'never' },
    { 'agy:': [EXT_AGY('CHANGED FILES: p.js')], 'deep:': ['did k'], ...GREEN })
  const pc = p.calls.find(c => c.label === 'agy:deep:p')
  chk('S79: plan-level vendor agy → the vendor-less subtask runs on agy (deep@xhigh is within its ceiling), with WORKDIR=<repo>',
    !!pc && firstLine(pc) === 'VENDOR=agy LEVEL=deep EFFORT=xhigh WORKDIR=/w/tree' && pc.prompt.split('\n')[2] === ATTEST_AGY)
  chk('S79: …a subtask naming claude stays on Claude; external is keyed by agy only',
    p.calls.find(c => c.label === 'deep:k').opts.agentType === 'triage-deep-reasoner' && Object.keys(p.result.external).join() === 'agy' &&
    p.result.failed === false && p.result.incomplete === false)
}

// ---- Scenario 80: agy limits are REFUSED before any spawn — danger work, top (and the
// fable alias), effort max; a plan-level agy is judged per subtask, and a subtask that
// names its own vendor is judged on it. Each message names the subtask and the reason.
{
  const refusals = [
    ['agy + danger', { subtasks: [LV('d', 'builder', ['d.js'], { vendor: 'agy', danger: true })] },
      'triage-exec: subtask "d" (subtasks[0]) on vendor agy is danger: true, but agy is not a DANGER_FAMILIES vendor and never takes danger work — give it vendor claude or codex.'],
    ['agy + level top', { subtasks: [LV('t', 'top', ['t.js'], { vendor: 'agy' })] },
      'triage-exec: subtask "t" (subtasks[0]) on vendor agy is level top, but agy serves levels up to deep only — plan it at deep or below, or give it another vendor.'],
    ['agy + tier top', { subtasks: [ST('t', 'top', ['t.js'], { vendor: 'agy' })] },
      'triage-exec: subtask "t" (subtasks[0]) on vendor agy is level top, but agy serves levels up to deep only — plan it at deep or below, or give it another vendor.'],
    ['agy + effort max', { subtasks: [LV('m', 'deep', ['m.js'], { vendor: 'agy', effort: 'max' })] },
      'triage-exec: subtask "m" (subtasks[0]) on vendor agy has effort max, but agy takes effort up to xhigh only — lower it, or give it another vendor.'],
    ['plan vendor agy + a danger subtask without a vendor', { vendor: 'agy', subtasks: [LV('ok', 'quick', ['o.js']), LV('d2', 'deep', ['d.js'], { danger: true })] },
      'triage-exec: subtask "d2" (subtasks[1]) on vendor agy (from args.vendor) is danger: true, but agy is not a DANGER_FAMILIES vendor and never takes danger work — give it vendor claude or codex.'],
    ['plan vendor agy + a top subtask without a vendor', { vendor: 'agy', subtasks: [LV('t2', 'top', ['t.js'])] },
      'triage-exec: subtask "t2" (subtasks[0]) on vendor agy (from args.vendor) is level top, but agy serves levels up to deep only — plan it at deep or below, or give it another vendor.'],
    ['plan vendor agy + effort max without a vendor', { vendor: 'agy', subtasks: [LV('m2', 'builder', ['m.js'], { effort: 'max' })] },
      'triage-exec: subtask "m2" (subtasks[0]) on vendor agy (from args.vendor) has effort max, but agy takes effort up to xhigh only — lower it, or give it another vendor.'],
    ['the fable alias with vendor agy', { subtasks: [ST('f', 'fable', ['f.js'], { vendor: 'agy' })] },
      'triage-exec: subtasks[0]: tier "fable" implies vendor claude, but vendor is "agy".'],
  ]
  for (const [name, plan, want] of refusals) {
    const r = await runExpectingThrow(Object.assign({ checks: ['make test'] }, plan))
    chk(`S80: ${name} → refused before any spawn, the first line naming the subtask and the reason`, r.threw && r.calls.length === 0 && head(r.message) === want)
  }
  // Judged on the subtask's own vendor: with a plan-level agy, a codex top subtask, a
  // claude danger subtask and a fable-tier one run where they say (never on agy). A
  // refusal here is a FAIL line, not a crash of the whole suite.
  const own = await run(
    { vendor: 'agy', subtasks: [LV('ct', 'top', ['ct.js'], { vendor: 'codex' }), LV('cd', 'builder', ['cd.js'], { vendor: 'claude', danger: true }),
      ST('fa', 'fable', ['fa.js'])], checks: ['make test'], review: 'never' },
    { 'codex:': [EXT('CHANGED FILES: ct.js')], 'deep:': ['did cd'], 'fable:': ['did fa'], ...GREEN }).catch(e => ({ threw: head(e && e.message) }))
  const { result = { subtasks: [] }, calls = [] } = own
  chk(`S80: plan vendor agy, a subtask naming codex at top → codex top (not refused, never agy)${own.threw ? ` [threw: ${own.threw}]` : ''}`,
    !own.threw && firstLine(calls.find(c => c.label === 'codex:top:ct')) === 'VENDOR=codex LEVEL=top' && !calls.some(c => String(c.prompt).startsWith('VENDOR=agy')))
  chk('S80: …a claude danger subtask is lifted to deep on Claude; a fable-tier one runs Fable (the alias names its vendor)',
    !own.threw && (calls.find(c => c.label === 'deep:cd') || { opts: {} }).opts.agentType === 'triage-deep-reasoner' &&
    (calls.find(c => c.label === 'fable:fa') || { opts: {} }).opts.agentType === 'triage-fable-architect' &&
    result.subtasks.map(x => `${x.id}:${x.vendor}`).join() === 'ct:codex,cd:claude,fa:claude')
}

// ---- Scenario 81: an agy run with no work (no reply, REFUSED, UNAVAILABLE, exit 6)
// re-runs the SAME level on Claude — never codex, never agy again — and is listed in
// report.external.agy; agy work that fails verification is redone on Claude too.
{
  const { result, calls, logs } = await run(
    { subtasks: [LV('n', 'builder', ['n.js'], { vendor: 'agy', effort: 'high' }), LV('r', 'deep', ['r.js'], { vendor: 'agy' }),
      LV('u', 'quick', ['u.js'], { vendor: 'agy' }), LV('x', 'builder', ['x.js'], { vendor: 'agy' })], checks: ['make test'], review: 'never' },
    {
      'agy:builder:n': [null],
      'agy:deep:r': ['REFUSED: boundary not cleared for Google'],
      'agy:quick:u': ['UNAVAILABLE: agy is not signed in'],
      'agy:builder:x': ['EXTERNAL (agy · build · exit 6)\nCHANGED FILES: none\nNO SENTINEL'],
      'builder←agy:': ['on claude'], 'deep←agy:': ['on claude'], 'quick←agy:': ['on claude'],
      ...GREEN,
    })
  const lbl = l => calls.find(c => c.label === l) || { opts: {} }
  chk('S81: each no-work agy subtask re-runs at its level on Claude (builder keeps its effort)',
    lbl('builder←agy:n').opts.agentType === 'triage-builder' && lbl('builder←agy:n').opts.effort === 'high' &&
    lbl('deep←agy:r').opts.agentType === 'triage-deep-reasoner' && lbl('quick←agy:u').opts.agentType === 'triage-quick-task' &&
    lbl('builder←agy:x').opts.agentType === 'triage-builder')
  chk('S81: never on codex: exactly one external spawn per subtask, every one VENDOR=agy',
    extCalls(calls).length === 4 && extCalls(calls).every(c => firstLine(c).startsWith('VENDOR=agy ')) && !calls.some(c => String(c.prompt).startsWith('VENDOR=codex')))
  chk('S81: escalations <agy:level> -> the same level on Claude',
    escChain(result).split(',').sort().join() === ['agy:builder->builder', 'agy:deep->deep', 'agy:quick->quick', 'agy:builder->builder'].sort().join())
  chk('S81: report.external.agy lists the refusal and each unavailable kind; external has no codex key',
    Object.keys(result.external).join() === 'agy' &&
    JSON.stringify(result.external.agy) === JSON.stringify({ routed: ['n', 'r', 'u', 'x'], ranExternally: [], returnedToClaude: ['n→builder', 'r→deep', 'u→quick', 'x→builder'],
      refused: [{ id: 'r', reason: 'boundary not cleared for Google' }],
      unavailable: [{ id: 'n', reason: 'spawn returned nothing', kind: 'no-reply' }, { id: 'u', reason: 'agy is not signed in', kind: 'unavailable' },
        { id: 'x', reason: 'exit 6: the patch did not apply, nothing was written', kind: 'unavailable' }] }))
  chk('S81: the fallback is logged as agy→claude with the kind and reason; every subtask ends ok on Claude',
    logs.some(l => l.startsWith('⚠ agy→claude: agy refused: boundary not cleared for Google')) &&
    result.subtasks.map(x => `${x.id}:${x.tier}:${x.status}`).join() === 'n:builder:ok,r:deep:ok,u:quick:ok,x:builder:ok')
  // agy work that fails verification → redoStep() puts it on Claude at its level.
  const v = await run(
    { subtasks: [LV('v', 'builder', ['v.js'], { vendor: 'agy' })], checks: ['make test'], review: 'never' },
    { 'agy:': [EXT_AGY('CHANGED FILES: v.js')], 'verify:objective-check': ['v.js broke\nCHECKRC 1'], 'redo:': ['fixed on Claude'], 'verify:recheck': ['ok\nCHECKRC 0'] })
  chk('S81: agy output that fails verification is redone on Claude builder (never a second external spawn)',
    v.calls.find(c => c.label === 'redo:v').opts.agentType === 'triage-builder' && extCalls(v.calls).length === 1 &&
    escChain(v.result) === 'agy:builder->builder' && v.result.escalations[0].reason === 'agy output failed verification — same level on Claude' &&
    JSON.stringify(v.result.external.agy.ranExternally) === '["v"]' && JSON.stringify(v.result.external.agy.returnedToClaude) === '["v→builder"]' && v.result.failed === false)
}

// ---- Scenario 82: agy stays OUTSIDE the bake-off pool — an agy-planned subtask is never
// sampled (checked first, even while paused), and runs on agy as planned.
{
  chk('S82: the shipped bake-off config has levels entries for agy (they are not the pool)', 'agy' in BO_REAL.levels.builder && !('agy' in BO_REAL.tuning.challengerMix))
  const POOL = 'agy-outside-bakeoff-pool'
  const a = await run(
    { subtasks: [BST('ag', 'builder', { vendor: 'agy' })], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'agy:': [EXT_AGY('CHANGED FILES: src/ag.js')], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S82: an agy subtask (own checks, files, sampleRate 1) → no compare, no bake-off agent',
    a.workflows.length === 0 && !a.calls.some(c => c.label.startsWith('bakeoff:')))
  chk('S82: …bakeoffSkipped says agy is outside the bake-off pool; no bakeoffs, no ingest',
    JSON.stringify(a.result.bakeoffSkipped) === JSON.stringify([{ id: 'ag', reason: POOL }]) && a.result.bakeoffs.length === 0 && a.result.ingest.length === 0 &&
    a.logs.some(l => l.includes(`not sampled: "ag" (${POOL})`)))
  chk('S82: …it ran on agy as planned; external.agy.bakeoffApplied is empty',
    extCalls(a.calls).length === 1 && firstLine(extCalls(a.calls)[0]) === 'VENDOR=agy LEVEL=builder' && statusOf(a.result, 'ag') === 'ok' &&
    JSON.stringify(a.result.external.agy.bakeoffApplied) === '[]')
  const paused = await run(
    { vendor: 'agy', subtasks: [BST('ag', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO({}, { weeklyPct: 95 }) },
    { 'agy:': [EXT_AGY('CHANGED FILES: src/ag.js')], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'pass' }))
  chk('S82: plan-level agy while paused → the pool reason still wins (checked first)',
    JSON.stringify(paused.result.bakeoffSkipped) === JSON.stringify([{ id: 'ag', reason: POOL }]) && paused.workflows.length === 0)
  const mixed = await run(
    { subtasks: [BST('ag', 'builder', { vendor: 'agy' }), BST('cl', 'builder')], checks: ['make test'], review: 'never', bakeoff: BO() },
    { ...CLEAN, 'agy:': [EXT_AGY('CHANGED FILES: src/ag.js')], ...GREEN }, NO_BUDGET, CMP({ planned: 'pass', challenger: 'fail' }))
  chk('S82: a mixed plan → the claude subtask is sampled (codex challenger), the agy one skipped for the pool',
    mixed.workflows.length === 1 && mixed.workflows[0].args.outDir === '/o/bake/cl' && mixed.workflows[0].args.candidates.every(c => c.vendor !== 'agy') &&
    JSON.stringify(mixed.result.bakeoffSkipped) === JSON.stringify([{ id: 'ag', reason: POOL }]) && mixed.result.bakeoffs.map(b => b.id).join() === 'cl')
}

// ---- Scenario 83: agy is never a bake-off challenger — a tuning whose challengerMix or
// challengers names agy is refused before any spawn, saying it is outside the pool.
{
  const base = { subtasks: [BST('t1', 'builder')], checks: ['make test'] }
  const mix = await runExpectingThrow(Object.assign({}, base, { bakeoff: BO({ challengerMix: { codex: 0.5, agy: 0.5 } }) }))
  chk('S83: challengerMix naming agy → refused before any spawn, outside the bake-off pool',
    mix.threw && mix.calls.length === 0 && head(mix.message) ===
      'triage-exec: args.bakeoff.config.tuning.challengerMix must be {vendor: share in [0, 1]} over claude|codex — it names agy, which stays outside the bake-off pool (measurement freeze).')
  const ch = await runExpectingThrow(Object.assign({}, base, { bakeoff: BO({ challengers: Object.assign(clone(FIXED_CHALLENGERS), { deep: { codex: [{ model: 'gpt-6-astra', effort: 'high' }], agy: [{ model: 'gemini-4-carbon', effort: 'high' }] } }) }) }))
  chk('S83: challengers naming agy (one level) → refused before any spawn, outside the bake-off pool',
    ch.threw && ch.calls.length === 0 && head(ch.message) ===
      'triage-exec: args.bakeoff.config.tuning.challengers must be {level: {vendor: [{model, effort}]}} over claude|codex — it names agy, which stays outside the bake-off pool (measurement freeze).')
  const emptyAgy = await runExpectingThrow(Object.assign({}, base, { bakeoff: BO({ challengers: { builder: { codex: [{ model: 'gpt-6-sol', effort: 'medium' }], agy: [] } } }) }))
  chk('S83: …even an empty agy challenger list is refused (the pool has no agy key at all)', emptyAgy.threw && emptyAgy.calls.length === 0 && head(emptyAgy.message).includes('it names agy'))
  const unknown = await runExpectingThrow(Object.assign({}, base, { bakeoff: BO({ challengerMix: { codex: 0.5, gemini: 0.5 } }) }))
  chk('S83: a vendor that is no plan vendor at all is refused WITHOUT the pool note (the note is specific to agy)',
    unknown.threw && head(unknown.message).includes('challengerMix must be') && !head(unknown.message).includes('outside the bake-off pool'))
}

// ---- Scenario 84: crossReview 'agy' — one triage-cross-reviewer spawn told VENDOR=agy
// with Google's attestation; refused / unavailable reported as today; `true` stays codex.
{
  const xr = async (crossReview, reply, key) => run(
    { subtasks: [LV('t1', 'builder', ['a.js'])], checks: ['make test'], review: 'never', crossReview },
    { 'builder:': ['did t1'], ...GREEN, [key]: [reply] })
  const ok = await xr('agy', 'CROSS-REVIEW (agy · review · exit 0)\nagy finding: a.js', 'verify:cross-review:agy')
  const xc = ok.calls.filter(c => c.opts.agentType === 'triage-cross-reviewer')
  chk('S84: crossReview "agy" → exactly one cross-reviewer spawn, labelled verify:cross-review:agy, VENDOR=agy then MODE=review',
    xc.length === 1 && xc[0].label === 'verify:cross-review:agy' && xc[0].prompt.split('\n')[0] === 'VENDOR=agy' && xc[0].prompt.split('\n')[1] === 'MODE=review')
  chk('S84: the agy cross-review brief carries Google\'s attestation, never codex\'s',
    xc[0].prompt.includes(ATTEST_AGY) && !xc[0].prompt.includes(ATTEST) && xc[0].prompt.split('data boundary').length === 2)
  chk('S84: findings keyed agy, ran true, still advisory (verdict unchanged), logged',
    ok.result.crossReview.ran === true && Object.keys(ok.result.crossReview.findings).join() === 'agy' && ok.result.crossReview.findings.agy.includes('agy finding: a.js') &&
    ok.result.failed === false && ok.result.remediation === null && ok.logs.some(l => l.includes('Cross-review returned findings from agy')))
  const un = await xr('agy', null, 'verify:cross-review:agy')
  chk('S84: agy unavailable (no reply) → ran false, unavailable names agy, loud log',
    un.result.crossReview.ran === false && JSON.stringify(un.result.crossReview.unavailable) === JSON.stringify([{ vendor: 'agy', kind: 'no-reply', reason: 'spawn returned nothing' }]) &&
    un.logs.some(l => l.startsWith('⚠ Cross-review produced no findings from agy (no-reply')))
  const ref = await xr('agy', 'REFUSED: boundary not cleared for Google', 'verify:cross-review:agy')
  chk('S84: agy refused → refused [{vendor: agy, reason}], no findings',
    JSON.stringify(ref.result.crossReview.refused) === JSON.stringify([{ vendor: 'agy', reason: 'boundary not cleared for Google' }]) && ref.result.crossReview.ran === false)
  const t = await xr(true, 'CROSS-REVIEW (codex · review · exit 0)\nfinding', 'verify:cross-review:codex')
  const tc = t.calls.filter(c => c.opts.agentType === 'triage-cross-reviewer')
  chk('S84: crossReview true still means codex: one spawn, VENDOR=codex, codex\'s attestation and never Google\'s',
    tc.length === 1 && tc[0].label === 'verify:cross-review:codex' && tc[0].prompt.split('\n')[0] === 'VENDOR=codex' &&
    tc[0].prompt.includes(ATTEST) && !tc[0].prompt.includes(ATTEST_AGY) && Object.keys(t.result.crossReview.findings).join() === 'codex')
}

// ---- Scenario 85: report.external is keyed by the external vendors in play only — the
// plan-level vendor alone puts agy in play; an all-Claude plan has none.
{
  const p = await run(
    { vendor: 'agy', subtasks: [LV('k', 'builder', ['k.js'], { vendor: 'claude' })], checks: ['make test'], review: 'never' },
    { 'builder:': ['did k'], ...GREEN })
  chk('S85: plan-level vendor agy with every subtask on claude → external keyed agy only, nothing routed',
    JSON.stringify(p.result.external) === JSON.stringify({ agy: { routed: [], ranExternally: [], returnedToClaude: [], refused: [], unavailable: [] } }))
  const c = await run(
    { vendor: 'codex', subtasks: [LV('k', 'builder', ['k.js'], { vendor: 'claude' })], checks: ['make test'], review: 'never' },
    { 'builder:': ['did k'], ...GREEN })
  chk('S85: …the same with codex → keyed codex only (no agy entry for a codex plan)',
    JSON.stringify(c.result.external) === JSON.stringify({ codex: { routed: [], ranExternally: [], returnedToClaude: [], refused: [], unavailable: [] } }))
}

console.log('')
console.log(`RESULT: ${pass} passed, ${fail} failed`)
process.exit(fail > 0 ? 1 : 0)
