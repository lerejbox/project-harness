# Review commands

Use these commands from the repository root. Keep the pass ID and raw logs local. Report the required evidence in the PR. Send each JSON input on stdin in UTF-8. Replace the placeholders with actual values. Continue only on success or a [permitted refusal](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews). Any stop at Finish follows [the blocked path](../../.agents/skills/implement/SKILL.md#finish).

## Reserve

```sh
bash scripts/bug-review --begin-round HEAD_ID BASE_ID REF ISSUE AGENT LEVEL IMPLEMENTER
```

Use full commit IDs for the reviewed head and fixed point, the original fixed-point expression for REF (`origin/<base>` at Finish), the issue number, `codex` or `claude`, `Lightweight` or `Comprehensive`, and your session ID. Save stdout as ID. The reservation covers one independent pass across providers and linked worktrees in this clone. The branch and issue are spent even after a stop. Existing round histories stay spent. Never reset the records or move the same work to another branch, issue or clone to start over. A separate issue needs its own branch and pass.

For a standalone review append `standalone`. Use `-` for a confirmed absence of an issue. Standalone reviews cannot clear Finish. A direct Bug launch without ID consumes the branch as a standalone review.

## Record assignments

The local records check consistency. They rely on you to apply the [decision rules](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews) to identities, coverage and refusals. Keep every finding in order.

- Identify each report with `id` (ID), `range` (full merge-base and reviewed head joined by `..`), `axis` and `reviewer` (distinct launch ID for each independent agent).
- A completed section has `status` equal to `complete`, a nonempty `summary` and a `findings` array. For a permitted skip use `status` equal to `skipped`, the skipped `scope` and verbatim `refusal` in place of the summary. Include retained findings in the array, even on a skip. Use an empty array for none.
- Only when a guardrail explicitly prevents you from launching Security or a refutation, record that skip with `beforeLaunch` set to `true`, your session ID as `reviewer` and empty `findings`. You cannot provide this skip for Issue, Standards or Bug.
- For each finding preserve the original details in `description`, with the Git path in `file` and a positive `line` in the reviewed tree. Include `endLine` only for an inclusive range named by the reviewer. Include Bug `severity` exactly as returned.

For Lightweight run `node .github/review-pass combined ID` before scheduling any escalation. Use axis `Combined` with the reviewer's `level` (`Lightweight`, `Comprehensive`, `uncertain` or `refused` with the verbatim refusal as the reason), `reason` and `sections` keyed by applicable axis. Put identity fields only on the combined report. The command prints the resulting level.

For a separate Bug launch use `BUG_REVIEW_PASS=ID BUG_REVIEW_HEAD=HEAD_ID bash scripts/bug-review --agent AGENT BASE_ID`. When the caller chose both Codex settings insert `--model MODEL --effort EFFORT` before BASE_ID. The wrapper stores the declaration. End standalone reviews after aggregation.

At Finish run `node .github/review-pass collect ID` with a JSON object. Use a nonempty string `proof` describing impact, checks and outcomes, and an array `reports` containing one object per separate report with its identity and section fields together. Use axes `Security`, `Issue`, `Standards` as assigned and `Refute.1`, `Refute.2`, … in original finding order. Each completed verification includes integer `score`, its reasoning in the summary and empty findings. Omit stored reports.

For a permitted separate Bug refusal after launch, add a `Bug` skip with the wrapper’s printed `Reviewer` value. With an incomplete declaration, copy `reason` to `refusal` and leave `findings` empty. The command retains the declared findings. For a plain refusal, quote the refusal alone. If it follows findings written as `file:line (severity): description`, transcribe each in order, including any line interval. If the reply cannot be reconstructed, keep its full text in the skip record and stop before publication. For the refusal field in the [public skip record](../../.agents/skills/implement/PR.md#evidence), quote just the refusal verbatim.

## Decide before editing

`collect` returns findings keyed by assignment and ordinal. Run `node .github/review-pass plan ID` with one decision per returned key, or `{}` for no findings. Every decision needs the [rating](issue-tracker.md#what-warrants-work) in `rating` and its `reason`.

- For `Report only` give just those fields.
- For a qualifying `pre_existing` finding add the related issue number as `related`.
- For a required repair add `reproduction` with the verified failure and a nonempty `tests` array of regression test paths. Choose paths separate from every repair target. Use test or spec filenames such as `app.test.js`, `test_app.py` or files under a tests directory.
- If any reported intervals overlap, or two touch and share tests, give every required repair an integer `pair` in order from 1 with no gaps. Use the same number only for duplicate reports of one defect at overlapping locations. Each pair must change different original lines. If separate fixes would rewrite the same line, stop before editing.

The result is `reviewed` for unchanged delivery or `repair` for one grouped submission. A PR label cannot grant either result.

## Submit a repair

After `repair`, keep a linear history with one [test and fix pair](../../.agents/skills/implement/TDD.md) per distinct repair. Use the reserved [issue in each commit subject](issue-tracker.md#commits-and-closing). Keep file modes.

1. Add lines only in the planned regression files. On the clean test commit record the red run with `node .github/review-pass test ID red node app.test.js`.
2. Change only the reported location in the original changed file. Replacements must stay inside it and insertions must touch it. Leave earlier fixes intact. On the clean fix commit record the green run with `node .github/review-pass test ID green node app.test.js`.

Replace `node app.test.js` in both commands with the same trusted test command. Pass each planned test path as a separate argument. Use no secrets or reviewer-supplied commands. Each run consumes the next step before the command starts. A failed run cannot be retried by amending or replacing its commit. The red command expects the test to exit 1, the green command expects 0. Inspect the failure and each edit yourself. Git can check locations and history. Only you can confirm the failure reproduces the finding and the edit addresses it.

Run `node .github/review-pass seal ID FINAL_HEAD` once, with the full repaired commit ID. Supply nonempty strings for `regression` (commands and results), `integration` (broader checks and outcomes) and each value of `resolved` (one entry per required finding key giving evidence of resolution). This consumes the submission, verifies every intermediate commit and runs `bash scripts/check`. A failed submission stays blocked.

## Publish and verify

Run `node .github/review-pass publish ID` immediately before pushing. Use its `reviewed`, optional `tested` and exact `final` head for the [PR](../../.agents/skills/implement/PR.md). The command checks the live base, clean tree and saved evidence.

Use `bash scripts/wait-for-checks PR_NUMBER ID` for each CI step in Finish. Omitting ID only observes checks and cannot clear the submission.
