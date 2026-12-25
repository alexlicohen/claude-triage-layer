#!/bin/bash
# qc/mutate-allowed.sh — may the mutation sweep run on this machine? (single owner)
# Exit 0 = yes; exit 2 = no, reason on stderr.
#
# On a managed Mac, endpoint security (Cortex XDR Hash Control, 2026-10-08) quarantined
# the mutated scripts as malware. So: CI=true, or the deliberate override MUTATE_LOCAL=1,
# or a Mac that positively reports no MDM enrollment. Anything else is refused, including
# "cannot tell" (no `profiles` command, unexpected output).
set -u

[ "${CI:-}" = "true" ] && exit 0
[ "${MUTATE_LOCAL:-}" = "1" ] && exit 0

enrollment=$(profiles status -type enrollment 2>/dev/null)
if grep -qx 'MDM enrollment: No' <<< "$enrollment"; then
  exit 0
fi

echo "qc/mutate.sh: refused: this machine is managed, or its enrollment could not be read (endpoint security may quarantine the mutated scripts); the PR's CI run is the gate. Override: MUTATE_LOCAL=1" >&2
exit 2
