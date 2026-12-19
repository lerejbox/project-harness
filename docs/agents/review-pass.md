# Review commands

Use these commands from the repository root. Keep the returned pass ID and original replies private. Send each JSON input on stdin in UTF-8. Replace the placeholders with actual values. Run the next command only after success. Any stop at Finish follows [the blocked path](../../.agents/skills/implement/SKILL.md#finish).

## Reserve

```sh
bash scripts/bug-review --begin-round HEAD_ID BASE_ID REF ISSUE AGENT LEVEL IMPLEMENTER
```

Use full commit IDs for the reviewed head and fixed point, the original fixed-point expression for REF (`origin/<base>` at Finish), the issue number, `codex` or `claude`, `Lightweight` or `Comprehensive`, and your session ID. Save stdout as ID. The reservation covers one independent pass across providers and linked worktrees in this clone. The branch and issue are spent even after a stop. Existing round histories stay spent. Never reset the records or move the same work to another branch, issue or clone to start over. A separate issue needs its own branch and pass.

For a standalone review append `standalone`. Use `-` for a confirmed absence of an issue. Standalone reviews cannot clear Finish. A direct Bug launch without ID consumes the branch as a standalone review.

## Record assignments

Verify each reply against the actual launch and the [decision rules](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews). The local records check consistency. They rely on you to verify identities, coverage, explicit refusals and the content of reports. Keep every finding in order.

- Identify each report with `id` (ID), `range` (full merge-base and reviewed head joined by `..`), `axis` and `reviewer` (distinct launch ID).
- A completed section has `status` equal to `complete`, a nonempty `summary` and a `findings` array. For a permitted skip use `status` equal to `skipped`, the skipped `scope` and verbatim `refusal` in place of the summary. Include retained findings in the array, even on a skip. Use an empty array for none.
- For each finding preserve the original details in `description`, with the Git path in `file` and a positive `line` in the reviewed tree. Include `endLine` only for an inclusive range named by the reviewer. Include Bug `severity` exactly as returned.

For Lightweight run `node .github/review-pass combined ID` before scheduling any escalation. Use axis `Combined` with the reviewer's `level` (`Lightweight`, `Comprehensive` or `uncertain`), `reason` and `sections` keyed by applicable axis. The command prints the resulting level. Keep the same ID on escalation.

For a separate Bug launch use `BUG_REVIEW_PASS=ID BUG_REVIEW_HEAD=HEAD_ID bash scripts/bug-review --agent AGENT BASE_ID`. When the caller chose both Codex settings insert `--model MODEL --effort EFFORT` before BASE_ID. The wrapper stores the declaration. End standalone reviews after aggregation.

At Finish run `node .github/review-pass collect ID` with `proof` describing impact, checks and outcomes, and `reports` containing each separate report's identity and section together. Use axes `Security`, `Issue`, `Standards` as assigned and `Refute.1`, `Refute.2`, … in original finding order. Each completed verification includes integer `score`, its reasoning in the summary and empty findings. Omit stored reports. For a permitted separate Bug skip include a `Bug` skip record. If the wrapper saved an incomplete declaration, match its exact reviewer and refusal reason and leave the input findings empty. The command retains the saved findings.

## Decide before editing

`collect` returns findings keyed by assignment and ordinal. Run `node .github/review-pass plan ID` with one decision per returned key, or `{}` for no findings. Every decision needs the [rating](issue-tracker.md#what-warrants-work) in `rating` and its `reason`.

- For `Report only` give just those fields.
- For a qualifying `pre_existing` finding add the related issue number as `related`.
- For a required repair add `reproduction` with the verified failure and `tests` listing its planned regression test paths. Use test or spec filenames such as `app.test.js`, `test_app.py` or files under a tests directory.

The result is `reviewed` for unchanged delivery or `repair` for one grouped submission. A PR label cannot grant either result.

## Submit a repair

Only after `repair`, keep a linear sequence of test and fix pairs ending each commit subject in `(#ISSUE)`. Each test commit adds lines only in the planned regression files for that fix. Each fix changes only reported locations in original changed files. Each replaced line must be covered and each insertion must border a reported line. Keep file modes. Check every edit against its finding, including new test code. Git can verify locations and history, not whether the changes are necessary.

Run `node .github/review-pass seal ID FINAL_HEAD` once, with the full repaired commit ID. Supply `regression` with the failing and passing commands and results, `integration` with the broader checks and outcomes, and `resolved` mapping every required finding key to evidence of its resolution. This consumes the submission, verifies every intermediate commit and runs `bash scripts/check`. A failed submission stays blocked.

## Publish and verify

Run `node .github/review-pass publish ID` immediately before pushing. Use its `reviewed`, optional `tested` and exact `final` head for the [PR](../../.agents/skills/implement/PR.md). The command checks the live base, clean tree and saved evidence.

For each of the two CI checks in Finish run `bash scripts/wait-for-checks PR_NUMBER ID`. The first successful result permits recording the evidence. The second requires a new successful Harness run for the edit. Omitting ID only observes checks and cannot clear the submission.
