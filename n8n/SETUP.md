# n8n Promotion Workflow

The n8n promotion workflow is active and polls GitHub every 5 minutes.
It records each approval in `audit.agent_versions` in the `agent_audit`
database, preserving the PR's GitHub `merged_at` time regardless of
when the poll processes it.

The Postgres connection uses host `supabase-postgres`, port `5432`, and
the `audit_promoter` role. The `scripts/sql/07_agent_versions_fix.sql`
migration has been applied to `agent_audit`. Credentials are managed in
n8n and are not stored in this repository.

Failed runs send a Telegram alert through the **Failure alerts to
Telegram** workflow. Keep that workflow published so failure alerts
continue to be delivered.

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

The workflow makes outbound calls to GitHub's API; it does not expose
the database to the internet.

On `main`, require a pull request and the validation status check.
While there is one maintainer, set required approving reviews to 0;
raise this to 1 when a second reviewer joins. An owner self-merged PR
without review is recorded as `self-approved:<login>`, not as an
independent review. Every other PR still requires an `APPROVED` review
of its final head commit.

If `promote.py` is ever run by hand for an owner's own merge, pass
`self-approved:<login>` as the approver.

## Starting bookmark

To reset the cursor to the current time and avoid processing older
merged PRs, update it. This skips any merged PRs before the reset time;
do this only when that is intended:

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

## When a PR blocks the queue

The workflow stops at the first non-owner-self-merged PR with a missing
final-head approval, any PR with an outstanding latest
`CHANGES_REQUESTED` review, or an API/Postgres failure. Later PRs remain
queued. Inspect the failed n8n execution, resolve the review or
transient error, then rerun the workflow; any agent rows already
inserted for that PR are safe to retry. Do not move the bookmark past an
unresolved PR. If an authorized decision is made to skip it, document
that disposition before manually advancing the composite cursor.

Polling runs every 5 minutes, and GitHub API throttling can delay a run.
Both delay processing but do not move the bookmark past an incomplete
PR.

## Rebuilding or replacing credentials

1. **Database:** apply `05_agent_versions.sql`,
   `06_poll_state.sql`, and `07_agent_versions_fix.sql`, in that order,
   to `agent_audit`. The `audit_promoter` login needs `USAGE` on schemas
   `audit` and `ops`, `SELECT` and `INSERT` on `audit.agent_versions`,
   `USAGE` on its `version_id` sequence, and `SELECT` and `UPDATE` on
   `ops.poll_state`. Set its password interactively with
   `\password audit_promoter` in `psql`, never in a file.
2. **GitHub token:** use a fine-grained token scoped to `agent-registry`
   only, with **Contents: Read-only** and **Pull requests: Read-only**.
   It expires after 90 days; the current token expires around
   29 March 2027. Create the replacement, paste it into the GitHub
   credential in n8n, and test it.
3. **Workflow:** replace `REPLACE_OWNER` and `REPLACE_REPO` in a copy
   of the JSON, not in the repository file. Import the copy into n8n.
4. **Postgres credential**, used by: *Get Last Checked Timestamp*,
   *Insert agent_versions Row*, *Update Last Checked Timestamp*.
5. **GitHub API credential**, used by: *Get Recently Closed PRs*,
   *Get Changed Files*, *Get PR Details*, *Get PR Reviews*,
   *Get File Content At Merge Commit*.
6. Set the starting bookmark, run the workflow once by hand, check the
   new row, then publish it.
7. In the workflow settings, set **Error Workflow** to **Failure
   alerts to Telegram**; that workflow must also be published.

## Verify a promotion

Edit `agents/risk-summarizer-v1/agent.yaml`, open a PR, get it
approved by a second account, merge it, then either wait up to 5
minutes or manually execute the workflow once in n8n's UI to trigger
it immediately. Check `audit.agent_versions` in the `agent_audit`
database for the new row, and check `ops.poll_state` to confirm the
bookmark advanced.
