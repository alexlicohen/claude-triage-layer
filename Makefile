.PHONY: lint test drift verify verify-live sync mutate tiers

lint:
	./test/lint.sh

test:
	./test/roundtrip.sh
	./test/usage-tally.sh
	./test/ext-run.sh
	./test/patch-check.sh
	./test/stage-worktree.sh
	./test/review-stage.sh
	node test/workflow-scenarios.mjs
	node test/compare-scenarios.mjs
	./test/parity-suite.sh
	node test/parity-scenarios.mjs
	./test/parity-report.sh
	./test/triage-context.sh

drift:
	./drift.sh

# Sync repo files into the live install (~/.claude) without touching
# CLAUDE.md/settings.json/permissions. .driftignore'd personal forks are skipped by
# every install mode (only a first install writes them).
sync:
	./install.sh --files-only

# Rewrite agents/*.md model:/effort: frontmatter from config/tiers.json (the one
# place a model or effort is edited). A no-op when they already agree; lint fails
# while they disagree.
tiers:
	./scripts/tiers-sync.sh

# Mutation gate: prove the test suite has teeth (killed/survivor/error per
# mutation). Strict: every cataloged mutation has a covering test, so any
# survivor fails the gate. Runs in CI and on an unmanaged Mac; qc/mutate-allowed.sh
# refuses a managed machine (endpoint security quarantines the mutated scripts).
# SHARD=K/N runs one part; CI runs every part as its own job.
mutate:
	./qc/mutate.sh --strict $(if $(SHARD),--shard $(SHARD))

# verify = the gate for any branch: lint -> test, fail-fast. It never touches the
# live ~/.claude install, so it passes on an unmerged/unsynced branch.
# verify-live = after `make sync`, also checks the live install matches the repo
# (verify, then drift).
verify: lint test

verify-live: verify drift
