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

n8n is the intended promotion path but is not active yet. It will poll
GitHub for merged PRs, check the PR reviews for an approver, hash the
approved `agent.yaml` content at the merge commit, and insert a row into
`audit.agent_versions` using credentials already scoped on the LAN.

GitHub Actions validates agent definitions but does not promote them.
GitHub-hosted runners cannot reach the LAN-only Postgres database, and
the n8n workflow avoids exposing that database to the internet.

Until n8n promotion is active, run `scripts/promote.py` manually after
each merge. For an owner self-merged PR without a review, pass
`self-approved:<login>` as the approver. For any other PR, pass the
GitHub username of the reviewer who approved its final head commit, not
the person who merged it.
Promotion remains separate from deployment.

## Known gaps

- n8n promotion is not active yet. Until activation, use the documented
  manual promotion process.
- An owner-authored PR merged by the owner without an `APPROVED` review
  of its final head commit is recorded as `self-approved:<login>`, not
  as an independent review. Every other PR needs an `APPROVED` review
  of its final head commit.
- A non-owner-self-merged PR without that approval, or any PR with an
  outstanding latest `CHANGES_REQUESTED` review, stops the queue.
  Resolve the review or processing failure and rerun before later PRs
  can be promoted.
- Polling and GitHub API throttling can delay promotion, though the
  bookmark does not advance past an incomplete PR.

## Setup checklist

1. Run `scripts/sql/05_agent_versions.sql` against your `postgres`
   database, `audit` schema (same place as the rest of the audit
   log) — set the `CHANGE_ME` password for `audit_promoter` first.
2. Create this repo on GitHub (or your git host of choice), push
   this structure.
3. Enable branch protection on `main`: require PR review, require
   the validation status check.
4. Fix the known gaps, then configure and activate the n8n polling
   workflow as the intended promotion path (see `n8n/SETUP.md`).
5. Store the n8n GitHub and Postgres credentials in the n8n credential
   store.
