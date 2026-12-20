# Review commands

Use these commands from the repository root. Keep the pass ID and raw logs local. Report the required evidence in the PR. Send each JSON input on stdin in UTF-8. Replace the placeholders with actual values. Continue only on success, a [bounded correction](#bounded-corrections) or a [permitted refusal](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews). Any stop at Finish follows [the blocked path](../../.agents/skills/implement/SKILL.md#finish).

## Reserve

```sh
bash scripts/bug-review --begin-round HEAD_ID BASE_ID REF ISSUE AGENT LEVEL IMPLEMENTER
```

Unless the caller requests a Codex override, when the session exposes its model and effort, prefix the command with `REVIEW_SESSION_MODEL=MODEL REVIEW_SESSION_EFFORT=EFFORT` for the separate Bug CLI. Omit effort for a model without effort controls.

Use full commit IDs for the reviewed head and fixed point, the original fixed-point expression for REF (`origin/<base>` at Finish), the issue number, `codex` or `claude`, `Lightweight` or `Comprehensive`, and your session ID. Save stdout as ID. The reservation covers one independent pass across providers and linked worktrees in this clone. The branch and issue are spent even after a stop. Existing round histories stay spent. Never reset the records or move the same work to another branch, issue or clone to start over. A separate issue needs its own branch and pass.

For a standalone review append `standalone`. Use `-` for a confirmed absence of an issue. Standalone reviews cannot clear Finish. A direct Bug launch without ID consumes the branch as a standalone review.

## Launch reviewers

Run `node .github/review-pass assignments ID`. Confirm the range. AGENT at reservation identifies the current session. Explicit choices come from the reviewed commit. Other roles inherit the current session. Different choices within a combined review require Comprehensive. Combined uses Standards settings. Each refuter uses Security settings.

- **Separate Bug.** Run `BUG_REVIEW_PASS=ID BUG_REVIEW_HEAD=HEAD_ID bash scripts/bug-review --agent PROVIDER BASE_ID` with the returned Bug provider. The wrapper applies saved settings and stores the declaration. Without saved or session settings this headless review uses the provider's CLI defaults. Report any unverified model and effort.
- **Other assignments with a model.** From a clean tree run `bash scripts/bug-review --assignment ID AXIS < BRIEF` with `Combined`, `Issue`, `Standards`, `Security` or `Refute.N` (finding number starting at 1). Include the fetched issue and any required supporting files or history in the brief as applicable. The command supplies the pinned diff. Claude Code has no tools. Use the printed reviewer ID. Recover an existing reply with `node .github/review-pass reply ID AXIS`. A stored reply still requires inspection.
- **Other assignments without a model.** Use fresh native sub-agents inheriting the coding session. Verify independent launch IDs and compare provider, model and effort with available session metadata. Report unverifiable inherited fields. Stop on conflicts.

For a caller-requested Codex override require both model and effort in a Codex session. Stop on a conflict with any saved assignment. For inherited assignments set both at launch (`fork_turns="none"`, `model` and `reasoning_effort` with `spawn_agent`, or `--model MODEL --effort EFFORT` before BASE_ID for Bug). Require matching launch evidence for every explicit setting.

On any launch failure or missing required evidence, report the blocked assignment and remedy without raw logs. Preserve completed work. Keep the same reservation and never relaunch or substitute a reviewer. End standalone reviews after aggregation.

### Saved choices

Use `harness config reviewers` before the next pass. Legacy `.github/reviewer-settings` only affects Standards and Issue. With both providers configured, use the active provider's row. A sole explicit choice follows the project across sessions. A session choice inherits the current session. On conflicting or damaged settings, reconcile the choices with the owner before committing a correction.

## Record assignments

The local records check consistency. They rely on you to apply the [decision rules](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews) to identities, coverage and refusals. Keep every finding in order.

- Identify each report with `id` (ID), `range` (full merge-base and reviewed head joined by `..`), `axis` and `reviewer` (distinct launch ID for each independent agent).
- A completed section has `status` equal to `complete`, a nonempty `summary` and a `findings` array. For a permitted skip use `status` equal to `skipped`, the skipped `scope` and verbatim `refusal` in place of the summary. Include retained findings in the array, even on a skip. Use an empty array for none.
- Only when a guardrail explicitly prevents you from launching Security or a refutation, record that skip with `beforeLaunch` set to `true`, your session ID as `reviewer` and empty `findings`. You cannot provide this skip for Issue, Standards or Bug.
- For each finding preserve the original details in `description`, with the Git path in `file` and a positive `line` in the reviewed tree. Include `endLine` only for an inclusive range named by the reviewer. Include Bug `severity` exactly as returned.

For Lightweight run `node .github/review-pass combined ID` before scheduling any escalation. Use axis `Combined` with the reviewer's `level` (`Lightweight`, `Comprehensive`, `uncertain` or `refused` with the verbatim refusal as the reason), `reason` and `sections` keyed by applicable axis. Put identity fields only on the combined report. The command prints the resulting level.

At Finish run `node .github/review-pass collect ID` with a JSON object. Use a nonempty string `proof` describing impact, checks and outcomes, and an array `reports` containing one object per separate report with its identity and section fields together. Use axes `Security`, `Issue`, `Standards` as assigned and `Refute.1`, `Refute.2`, … in original finding order. Each completed verification includes integer `score`, its reasoning in the summary and empty findings. Omit stored reports.

For a permitted separate Bug refusal after launch, add a `Bug` skip with the wrapper’s printed `Reviewer` value. With an incomplete declaration, copy `reason` to `refusal` and leave `findings` empty. The command retains the declared findings. For a plain reply, follow the [guardrail refusal instructions](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews) to fill in the local refusal record and findings. For the refusal field in the [public skip record](../../.agents/skills/implement/PR.md#evidence), quote just the refusal verbatim.

## Decide before editing

`collect` returns findings keyed by assignment and ordinal. Run `node .github/review-pass plan ID` with one decision per returned key, or `{}` for no findings. Every decision needs the [rating](issue-tracker.md#what-warrants-work) in `rating` and its `reason`.

- For `Report only` give just those fields.
- For a qualifying `pre_existing` finding add the related issue number as `related`.
- For a required repair add `reproduction` with the verified failure and a nonempty `tests` array of regression test paths. Choose paths separate from every repair target. Use test or spec filenames such as `app.test.js`, `test_app.py` or files under a tests directory.
- If any reported intervals overlap, or two touch and share tests, give every required repair an integer `pair` in order from 1 with no gaps. Use the same number only for duplicate reports of one defect at overlapping locations. Identical skill mirrors under .agents and .claude count as one location when both blobs match before and after the change. Each pair must change different original lines. If separate fixes would rewrite the same line, stop before editing.

If validation rejects a grouping before saving the plan, correct the numbering on the same reports and submit the plan again. Once saved, it is final.

The result is `reviewed` for unchanged delivery or `repair` for one grouped submission. A PR label cannot grant either result.

## Submit a repair

After `repair`, keep a linear history with one [test and fix pair](../../.agents/skills/implement/TDD.md) per distinct repair. Use the reserved [issue in each commit subject](issue-tracker.md#commits-and-closing). Keep file modes.

1. Add lines only in the planned regression files. On the clean test commit record the red run with `node .github/review-pass test ID red node app.test.js`.
2. Change only the reported location in the original changed file. Replacements must stay inside it and insertions must touch it. Leave earlier fixes intact. On the clean fix commit record the green run with `node .github/review-pass test ID green node app.test.js`.

Replace `node app.test.js` in both commands with the same trusted test command. Pass each planned test path as a separate argument. Use no secrets or reviewer-supplied commands. Each run consumes the next step before the command starts. A failed run cannot be retried by amending or replacing its commit. The red command expects the test to exit 1, the green command expects 0. Inspect the failure and each edit yourself. Git can check locations and history. Only you can confirm the failure reproduces the finding and the edit addresses it.

Run `node .github/review-pass seal ID FINAL_HEAD` once, with the full repaired commit ID. Supply nonempty strings for `regression` (commands and results), `integration` (broader checks and outcomes) and each value of `resolved` (one entry per required finding key giving evidence of resolution). This consumes the submission, verifies every intermediate commit and runs `bash scripts/check`. On failure check the conditions below.

## Bounded corrections

Keep all receipts. Record the failed command, cause, correction and fresh results in PR evidence. Allow one correction per stage on this pass. Stop if recovery fails, the cause is uncertain, a product assertion failed, a new defect appears or another substantive edit is needed. Never weaken a test or change the repair plan.

- **Fixture failed during green.** Inspect the failure. Commit only the fixture correction in the planned test files. Run `node .github/review-pass fixture ID "cause" "expected red diagnostic" node app.test.js` with the original command. Use a distinctive failure message from the intended assertion. Check that it appears only on red. Both runs use fresh worktrees at the same path. Continue any remaining planned pairs before sealing.
- **Verification failed after recording the submission.** Once the environment or verifier is fixed, run `node .github/review-pass verify ID "cause"` on the identical head. History verification and the test suite each have one retry. A history error leaves the suite retry available. For a checkout line-ending mismatch, confirm the files match the committed blobs after normalization and repeat the failed comparison first. Never edit committed code to qualify for a retry.
- **CI failed.** Confirm the failed checks and all failed commit IDs on this PR. Stop on incomplete history, the third distinct failed commit, or an expired deadline. Choose one route.
  - For a diagnosed infrastructure failure keep the exact commit, including any sealed repairs.
  - If only Harness rejected an optional README edit alongside harness changes and there was no repair, restore only README.md to the reviewed base in one commit. Confirm the issue is still fully delivered.

  Before rerunning or pushing, pipe `{"reason":"diagnosis","failed":["full failed commit ID"]}` with every distinct failed SHA to `node .github/review-pass correct-ci ID PR_NUMBER`. Run `publish` below. Rerun the failed jobs or push the README withdrawal on the same PR. Verify fresh results within the original deadline.

## Publish and verify

Run `node .github/review-pass publish ID` immediately before pushing. Use its `reviewed`, optional `tested` and exact `final` head for the [PR](../../.agents/skills/implement/PR.md). The command checks the live base, clean tree and saved evidence.

Use `bash scripts/wait-for-checks PR_NUMBER ID` for each CI step in Finish. Omitting ID only observes checks and cannot clear the submission.
