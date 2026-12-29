# Setting Up: GitHub Polling → n8n Promotion Workflow

This replaces an earlier webhook-based design. Reasoning: you don't
currently run a reverse proxy or tunnel, and standing one up purely
to receive this one webhook would add infrastructure and attack
surface for a benefit (near-real-time promotion) that doesn't
actually matter here — `audit.agent_versions` records the PR's
`merged_at` time regardless of when n8n got around to processing it,
so a 5-minute polling lag costs nothing on the traceability claim.

## What this workflow does, step by step

1. Every 5 minutes, reads `ops.poll_state` for the composite cursor:
   merge time and PR number of the last fully processed PR.
2. Fetches all pages of closed PRs targeting `main`, then keeps only
   merged PRs after the cursor and sorts them oldest first.
3. Processes one PR at a time. It fetches all changed-file pages and
   keeps `agents/<id>/agent.yaml` files except files whose status is
   `removed`.
4. If no agent files remain, it advances the cursor for that PR and
   continues.
5. Otherwise, it fetches that PR's reviews once. For each reviewer, it
   considers their latest non-`COMMENTED` review. An owner-authored PR
   merged by the owner without an `APPROVED` review of its final head
   commit is recorded with approver `self-approved:<login>`; this is
   not an independent review. Any other PR requires at least one latest
   `APPROVED` review on its final head commit. In both cases, no
   reviewer's latest state may be `CHANGES_REQUESTED`.
6. It hashes and inserts every remaining agent file from that PR.
   Inserts use `(agent_id, git_commit)` for idempotency; a conflict is
   treated as already recorded so a retry can complete.
7. Only after all those inserts succeed does it update the cursor once
   for that PR and continue to the next one. A processing failure stops
   the run without advancing past the failing PR.

No inbound exposure of anything. n8n only makes outbound calls to
GitHub's API, same as your other LiteLLM/OpenClaw integrations
already do.

## 1. Apply the new SQL

Run `scripts/sql/06_poll_state.sql` against the same `postgres`
database as before (Adminer, same pattern as `05_agent_versions.sql`).
This creates a new `ops` schema and the `ops.poll_state` table.

## 2. Import the workflow

n8n: **Workflows → Import from File** →
`agent-registry-promotion-polling-workflow.json`.

## 3. Fill in the placeholders

Two things need editing before this runs:

- **Get Recently Closed PRs** node: replace `REPLACE_OWNER` and
  `REPLACE_REPO` in the URL with your actual GitHub username/org and
  repo name.
- Every node showing `REPLACE_WITH_CREDENTIAL_ID`: attach real
  credentials (see step 4).

On `main`, require a pull request and the validation status check.
While there is one maintainer, set required approving reviews to 0;
raise this to 1 when a second reviewer joins. An owner self-merged PR
without review is recorded as `self-approved:<login>`, not as an
independent review. Every other PR still requires an `APPROVED` review
of its final head commit.

## 4. Credentials

- **GitHub credential**: fine-grained Personal Access Token, scoped
  to this repo only, **Pull requests: Read-only** and **Contents:
  Read-only**. Attach to the three GitHub HTTP Request nodes
  (*Get Recently Closed PRs*, *Get Changed Files*, *Get PR Reviews*,
  *Get File Content At Merge Commit*).
- **Postgres credential**: the `audit_promoter` role (from the SQL
  migrations), host `192.168.68.65`, database `postgres`. Attach to
  all three Postgres nodes (*Get Last Checked Timestamp*, *Insert
  agent_versions Row*, *Update Last Checked Timestamp*).

No webhook secret to configure this time — nothing to verify since
nothing is receiving inbound requests.

## 5. Set the starting bookmark

The SQL migration seeds the cursor in the distant past, so the first
run would otherwise inspect historical merged PRs. If you want polling
to start at activation time instead, run this update immediately before
activating the workflow:

```sql
UPDATE ops.poll_state
SET value = json_build_object(
      'merged_at', clock_timestamp(),
      'pr_number', 0
    )::text,
    updated_at = clock_timestamp()
WHERE key = 'agent_registry_last_merged_at';
```

The workflow also accepts the original timestamp-only seed; after the
first successfully processed PR, it stores the composite cursor format.

## 6. Activate the workflow

Toggle **Active**. It runs on its own every 5 minutes from then on —
no GitHub-side webhook configuration needed at all.

## When a PR blocks the queue

The workflow stops at the first non-owner-self-merged PR with a missing
final-head approval, any PR with an outstanding latest
`CHANGES_REQUESTED` review, or an API/Postgres failure. Later PRs remain
queued. Inspect the failed n8n execution, resolve the review or
transient error, then rerun the workflow; any agent rows already
inserted for that PR are safe to retry. Do not move the bookmark past an
unresolved PR. If an authorized decision is made to skip it, document
that disposition before manually advancing the composite cursor.

The owner self-merge exception applies only when the owner authored and
merged the PR without an independent review. While running
`scripts/promote.py` by hand for that case, pass
`self-approved:<login>` as the approver. For any other PR, pass the
reviewer's GitHub username.

Polling runs every 5 minutes, and GitHub API throttling can delay a run.
Both delay processing but do not move the bookmark past an incomplete
PR.

## Test it end to end

Edit `agents/risk-summarizer-v1/agent.yaml`, open a PR, get it
approved by a second account, merge it, then either wait up to 5
minutes or manually execute the workflow once in n8n's UI to trigger
it immediately. Check `audit.agent_versions` in Adminer for the new
row, and check `ops.poll_state` to confirm the bookmark advanced.
