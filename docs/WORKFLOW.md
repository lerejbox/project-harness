# Workflow

This file owns reusable commands and procedures. [AGENTS](../AGENTS.md) owns conduct, [Decisions](DECISIONS.md) owns accepted design and [Current state](CURRENT_STATE.md) owns actual status.

## Adopt the template

Create an independent repository from this GitHub template. Adapt AGENTS, Decisions, Current state and the project checks before relying on them. Preserve the existing project's instructions and hooks when importing into an established repository. The installer refuses to overwrite an unrelated hook setup; reconcile that setup explicitly.

Maintain this template on `main`. Adopting projects select their own working branch and release policy. Use an issue for each agreed feature, bug or maintenance scope, with a conventional type-prefixed title and acceptance evidence. An optional `issue/<number>-<scope>` branch gives the reviewer its issue context. Use ordinary merges and immutable commit links for cross-branch handoffs; a branch change does not deploy code.

Record the adopted template's immutable commit URL and the adopted components in the project's Current state, including when using GitHub's template button. Template copies have independent history. For an update, compare against that recorded source, preserve local rules/configuration, validate the result and replace the source reference with the newly adopted commit.

The shared template owns the reusable scripts, hook defaults and core scaffold. Each project owns its application, test commands, accepted requirements, adapted instructions, records and environment/delivery settings. Template updates are optional reviewed changes; do not blindly replace a project's whole instructions or records. Private review logs and CLI credentials are not template payloads.

## Checks

Use Python 3.12+, Git and Node.js 22 for the supplied syntax checks/test fixtures. Add the runtimes required by the project's own source checks. The review/monitor scripts use the Python standard library.

```text
python scripts/check.py --suite source
python scripts/install_hooks.py
```

The installer records this Python executable and selects `.githooks` locally. Omitted review options preserve an existing selection; an unconfigured provider remains explicitly off. Each clone/worktree must have its intended setup verified.

Pre-commit screens the exact staged tree before requesting AI review. The mechanical checks cover applicable syntax, conflict markers, added-line whitespace and selected credential patterns; they do not establish business correctness or comprehensive security. Commit-message checks enforce the conventional subject and applicable issue reference. Pre-push checks the clean checked-out outgoing source; other refs need CI. Project-specific tests must verify actual behavior.

CI repeats essential source checks and uses fake review providers. It does not use personal subscription credentials or call review models. Inspect the repository's actual protection settings before claiming required-check enforcement. Record unavailable/skipped checks separately from passes.

## AI review

The independent [review instruction entrypoint](../config/ai-review.md) owns the checklist and finding threshold. A fresh CLI session receives the committed baseline, exact staged snapshot, their diff and the selected GitHub issue. It reads applicable maintained records and affected source as needed; it does not inherit the implementation conversation or execute project tests. Proposed instruction changes cannot approve themselves.

### Select the reviewer

Log into the selected subscription CLI account first: `claude auth login` or `codex login`. Use an explicit supported provider, model and effort. For the owner's selected profile:

```text
python scripts/install_hooks.py --review-provider claude --review-model claude-opus-5-5 --review-effort xhigh --review-timeout 600
python scripts/ai_review.py status
```

Codex is also supported when explicitly selected with its model/effort. There is no silent substitution or API-key billing route. The CLI must support the required isolated read tools and structured output. Settings, login or execution restrictions can leave a review incomplete; installation alone does not prove readiness. Reviewer-only restrictions do not change the CLI's normal coding permissions.

Local Git configuration uses `harness.*`; the wall bound is `harness.aiReviewTimeout`. On `issue/<number>-<scope>`, the number is inferred. Otherwise select the current issue explicitly:

```text
git config --local harness.aiReviewIssue 1
```

Replace 1 with the actual issue. The runner retrieves context from an HTTPS GitHub origin using existing noninteractive credentials. It does not write those credentials into reports. A CLI invocation may involve several provider requests internally.

Before relying on a newly selected reviewer/transport, use one bounded calibration containing a known defect, a valid exception and an unrelated clean change. Record detection, restraint, model/effort and limits in the issue. Fake providers validate plumbing; calibration is limited evidence of model judgment. Recalibrate only for a material change, rather than repeatedly tuning until green.

### Resolve findings once

Findings and incomplete reviews reject the initial commit. Read the report, assess every actionable finding and stage justified corrections. Explain a non-applicable finding with concrete evidence; ask the user about unresolved material uncertainty. An incomplete review requires guidance and cannot be agent-approved.

```text
python scripts/ai_review.py prepare-resolution --resolution .local/review-resolution.json
```

The coding agent fills this private template with a summary, explicit context changes, actual verification and each zero-based finding's `fixed` or `not_applicable` disposition, rationale and evidence. The record binds the original complete AI report, corrected tree and current review inputs. Missing, uncertain or stale records cannot approve a commit.

```text
python scripts/ai_review.py retry --resolution .local/review-resolution.json
git commit
```

The retry runs mechanical validation and checks the bound record, with no additional model call. Final fixes are **agent-resolved**, not freshly AI-reviewed. Cached approval applies only to identical inputs. Commit before changing the issue's context, then record completion evidence and commit links in the issue. Do not reset history, disable the gate or split a checkpoint to avoid a finding.

The committed reviewer role must exist before it can review a change. A new repository's initial bootstrap therefore requires a disclosed unreviewed commit with AI off; it must not be called an AI-approved installation. Subsequent changes use the configured gate.

## Review monitoring

Local programmatic monitoring covers `ai_review.py` operations and the pre-commit hook that invokes them. Merge-time checks, commit-message validation, pre-push tests and CI do not emit events. Gate outcomes describe review operations, not whether a commit or push ultimately succeeded. JSON events live beneath the Git-resolved `ai-review/monitor` directory, normally `.git/ai-review/monitor`. Linked worktrees may resolve a different metadata path. No service, database, WebApp or model call is needed to inspect logs:

```text
python scripts/review_monitor.py summary
python scripts/review_monitor.py list
python scripts/review_monitor.py show EVENT_ID
```

Use `--folder PATH` for another compatible monitor directory. Run command help for selection/output options. Summaries distinguish unique model review outcomes from repeated cached gate attempts and agent resolutions; preparation/status operations are not AI approvals. Timings identify what was measured instead of treating cached access as new model latency. Invalid/unreadable records are reported rather than silently counted as clean results.

Details preserve the available report explanations, triggers, consequences, recommendations, controlled diagnostics and agent dispositions. They are not hidden chain-of-thought. Logs may contain private repository context, so they stay outside tracked source and are not automatically uploaded or copied into template repositories. A monitor-write problem must be visible separately from the review verdict. Historical activity before monitoring has no invented timestamps or inferred outcomes.

Events are written when a workflow operation exits. A forcibly killed process or power loss can leave no event; this is not a live process monitor. A `complete` collection means the recorded files were readable, not that every historical operation was captured. Total elapsed time covers the observed operation; provider time covers its CLI invocation phase and is not a measurement of pure inference time.

### Record events from another reviewer

The monitor is independent of the bundled review runner. Another program can emit the same JSON contract without calling a model through this harness:

```text
python scripts/review_monitor.py record --input .local/review-event.json --folder .local/review-history
python scripts/review_monitor.py summary --folder .local/review-history
```

Use `--input -` to read JSON from standard input. A minimal completed model event is:

```json
{
  "outcome": "approved",
  "command": "run",
  "phase": "review",
  "review_id": "unique-review-attempt-id",
  "provider_invoked": true,
  "cached": false,
  "provider": "selected-provider",
  "model": "selected-model",
  "started_at": "2026-11-04T00:00:00Z",
  "elapsed_seconds": 14.2,
  "provider_seconds": 12.1,
  "review": {
    "status": "complete",
    "summary": "No actionable findings.",
    "findings": [],
    "maintenance": [],
    "gaps": []
  }
}
```

Supported outcomes are `approved`, `rejected`, `incomplete`, `agent_resolved`, `mechanical_rejected`, `off`, `skipped` and `prepared`. A new external review attempt uses its own stable `review_id`; reuse that ID for cached decisions and its agent resolution, with `provider_invoked: false`. Set `cached: true` only when reusing a result. Unknown durations stay absent or null. Preparation is not approval. Model verdicts come from the exposed review report when present; the gate outcome can still be `incomplete` if its inputs changed after that report.

Optional details include issue/head/tree references, effort, controlled reason/failure category, report/diagnostic paths, exposed findings and agent dispositions. The program generates an event ID, defaults the recording timestamp to UTC now and excludes unrecognized fields; this does not redact private text placed in accepted fields. Emit only deliberately selected metadata and explanations, never raw prompts, credentials, CLI output or hidden reasoning. The monitor records the emitter's claims; it cannot independently verify whether an external review or correction was valid.

Review the logs later for finding validity, false alarms, useful corrections and latency. Approval/rejection counts alone cannot establish whether the workflow is effective.

## Optional remote installation

For a user-operated on-prem or other separately installed environment, adopt [the on-prem profile](../profiles/on-prem.md). Put actual transfer/install/check/rollback steps in that project's selected delivery record. The generic harness does not install application code or infer environment bindings.
