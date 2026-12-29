# Agent Registry — Git-Based Definition Workflow

## What this is

The "agent definitions are code" half of the GxP-flavored prototype.
Every agent's configuration (prompt, model, tools) lives as a YAML
file in this repo. Changes go through a pull request, automated
validation, and human approval before being recorded as an approved
version in the `audit.agent_versions` table — the bridge to the
hash-chained execution log built earlier.

## What this does NOT do

It does not deploy an agent anywhere. Promotion (recording "this
version is approved") and deployment (making it actually run
somewhere — Flowise, a custom LiteLLM-routed wrapper, whatever
runtime you pick) are deliberately separate steps. Conflating them
would mean a deploy script could also write its own audit row,
which defeats the point of an independent approval record.

## Workflow

1. Edit or create `agents/<agent_id>/agent.yaml`.
2. Open a PR. GitHub Actions runs `scripts/validate.py` automatically
   — schema check plus policy lints (placeholder prompts, action-capable
   tools missing the approval flag, id/directory mismatches).
3. Require PRs and the validation check on `main`. With one maintainer,
   require 0 approving reviews; raise this to 1 when a second reviewer
   joins. Every PR other than the owner's own PR merged by the owner
   without a final-head approval needs an `APPROVED` review of its final
   head commit.
4. On merge, n8n promotes the PR. If the owner both wrote and merged
   their own PR without a review, the record uses
   `self-approved:<login>`; this is not an independent review.
5. That row's `content_hash` becomes the `agent_version_hash` your
   agent runtime should pass into every row it writes to
   `audit.agent_event_log` for executions using this version.

## Promotion path

n8n is the active promotion path and polls GitHub every 5 minutes for
merged PRs. It checks the PR reviews for an approver, hashes the
`agent.yaml` content at the merge commit, and writes approval records to
`audit.agent_versions` in the `agent_audit` database. Its Postgres
connection uses host `supabase-postgres`, port `5432`, and the
`audit_promoter` role. The `07_agent_versions_fix.sql` migration has
been applied to `agent_audit`.

GitHub Actions validates agent definitions but does not promote them.
Failed runs send a Telegram alert through the **Failure alerts to
Telegram** workflow; keep that workflow published.

Promotion remains separate from deployment.

## Setup checklist

1. The active n8n workflow writes to `audit.agent_versions` in
   `agent_audit`; `scripts/sql/07_agent_versions_fix.sql` has been
   applied to that database.
2. Create this repo on GitHub (or your git host of choice), push
   this structure.
3. Enable branch protection on `main`: require PRs and the validation
   status check. With one maintainer, require 0 approving reviews;
   raise this to 1 when a second reviewer joins.
4. Keep the **Failure alerts to Telegram** workflow published so failed
   promotion runs continue to send alerts.
5. See `n8n/SETUP.md` for polling behavior and queue operations.
