# Review commands

Use these commands from the repository root. Keep the pass ID and raw logs local. Report the required evidence in the PR. Send each JSON input on stdin in UTF-8. Replace the placeholders with actual values. Continue only on success, a [bounded correction](#bounded-corrections) or a [permitted refusal](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews). Any stop at Finish follows [the blocked path](../../.agents/skills/implement/SKILL.md#finish).

## Reserve

```sh
bash scripts/bug-review --begin-round HEAD_ID BASE_ID REF ISSUE AGENT LEVEL IMPLEMENTER
```

Unless the caller requests a Codex override, when the session exposes its model and effort, prefix the command with `REVIEW_SESSION_MODEL=MODEL REVIEW_SESSION_EFFORT=EFFORT` for the separate Bug CLI. Omit effort for a model without effort controls.

Use full commit IDs for the reviewed head and fixed point, the original fixed-point expression for REF (`origin/<base>` at Finish), the issue number, `codex` or `claude`, `Lightweight` or `Comprehensive`, and your session ID. Save stdout as ID. The reservation covers one independent pass across providers and linked worktrees in this clone. The branch and issue are spent even after a stop. Existing round histories stay spent. Bounded corrections use the original reservation. Never reset the records or move the same work to another branch, issue or clone to start over. A separate issue needs its own branch and pass.

For a standalone review append `standalone`. Use `-` for a confirmed absence of an issue. Standalone reviews cannot clear Finish. A direct Bug launch without ID consumes the branch as a standalone review.

## Launch reviewers

Run `node .github/review-pass assignments ID`. Confirm the range. AGENT at reservation identifies the current session. Explicit choices come from the reviewed commit. Other roles inherit the current session. Different choices within a combined review require Comprehensive. Combined uses Standards settings. Each refuter uses Security settings.

- **Separate Bug.** Run `BUG_REVIEW_PASS=ID BUG_REVIEW_HEAD=HEAD_ID bash scripts/bug-review --agent PROVIDER BASE_ID` with the returned Bug provider. The wrapper applies saved settings and stores the declaration. Without saved or session settings this headless review uses the provider's CLI defaults. Report any unverified model and effort.
- **Other assignments with a model.** From a clean tree run `bash scripts/bug-review --assignment ID AXIS < BRIEF` with `Combined`, `Issue`, `Standards`, `Security` or `Refute.N` (finding number starting at 1). Include the fetched issue and any required supporting files or history in the brief as applicable. The command supplies the pinned diff. Claude Code can inspect context with Read, Glob and Grep only. Use the printed reviewer ID. Recover an existing reply with `node .github/review-pass reply ID AXIS`. A stored reply still requires inspection.
- **Other assignments without a model.** Immediately before dispatch run `node .github/review-pass native ID AXIS` once for each scheduled assignment. Use the same axes as above. Keep that claim if a confirmed capacity rejection delays dispatch. Use fresh native sub-agents inheriting the coding session. Verify independent launch IDs and compare provider, model and effort with available session metadata. Report unverifiable inherited fields. Stop on conflicts.

For a caller-requested Codex override require both model and effort in a Codex session. Stop on a conflict with any saved assignment. For inherited assignments set both at launch (`fork_turns="none"`, `model` and `reasoning_effort` with `spawn_agent`, or `--model MODEL --effort EFFORT` before BASE_ID for Bug). Require matching launch evidence for every explicit setting.

For every launch outcome, including capacity and pre-launch guardrail refusals, follow the [decision rules](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews). Stop on missing required evidence. At a stop, report the blocked assignment and remedy without raw logs. Preserve completed work. Keep the same reservation and never relaunch or substitute a reviewer. End standalone reviews after aggregation.

### Saved choices

Use `harness config reviewers` before the next pass. Legacy `.github/reviewer-settings` only affects Standards and Issue. With both providers configured, use the active provider's row. A sole explicit choice follows the project across sessions. A session choice inherits the current session. On conflicting or damaged settings, reconcile the choices with the owner before committing a correction.

## Record assignments

The local records check consistency. They rely on you to apply the [decision rules](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews) to identities, coverage and refusals. Keep every finding in order.

- Identify each report with `id` (ID), `range` (full merge-base and reviewed head joined by `..`), `axis` and `reviewer` (distinct launch ID for each independent agent).
- A completed section has `status` equal to `complete`, a nonempty `summary` and a `findings` array. For a permitted skip use `status` equal to `skipped`, the skipped `scope` and verbatim `refusal` in place of the summary. Include retained findings in the array, even on a skip. Use an empty array for none.
- For a permitted pre-launch skip, record the refusal with `beforeLaunch` set to `true`, your session ID as `reviewer` and empty `findings`.
- For each finding preserve the original details in `description`, with the Git path in `file` and a positive `line` in the reviewed tree. Include `endLine` only for an inclusive range named by the reviewer. Include Bug `severity` exactly as returned.

For Lightweight run `node .github/review-pass combined ID` before acting on the verdict. Use axis `Combined` with the reviewer's `level` (`Lightweight`, `Comprehensive`, `uncertain` or `refused` with the verbatim refusal as the reason), `reason` and `sections` keyed by applicable axis. Put identity fields only on the combined report. The command prints the level for local checks.

At Finish run `node .github/review-pass collect ID` with a JSON object. Use a nonempty string `proof` describing impact, checks and outcomes, and an array `reports` containing one object per separate report with its identity and section fields together. Use axes `Security`, `Issue`, `Standards` as assigned and `Refute.1`, `Refute.2`, … in original finding order. Each completed verification includes integer `score`, its reasoning in the summary and empty findings. Omit stored reports.

For a permitted separate Bug refusal after launch, add a `Bug` skip with the wrapper’s printed `Reviewer` value. With an incomplete declaration, copy `reason` to `refusal` and leave `findings` empty. The command retains the declared findings. For a plain reply, follow the [guardrail refusal instructions](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews) to fill in the local refusal record and findings. For the refusal field in the [public skip record](../../.agents/skills/implement/PR.md#evidence), quote just the refusal verbatim.

## After review

Use the finding keys from `collect` for the [grouped repair](../../.agents/skills/implement/SKILL.md#finish). A failed repair stops unless the following test proves one original finding remains.

1. Only to preserve this option, use focused tests on the reviewed head or commit them alone directly on it. Before repair pipe `{"finding":"Issue.1","test":"app.test.js","command":["node","app.test.js"],"failure":"duplicate hint"}` to `node .github/review-pass regression ID`. For multiple findings send an array of these objects. Each trusted command must include the test path and exit 1 for that finding alone. Check the exact diagnostic line and use deterministic output. Commit the grouped repair once, preserving the test.
2. If just one registered test still fails with identical output, diagnose it. Pipe `{"finding":"Issue.1","reason":"cause","change":"specific fix","checks":["bash","scripts/check"]}` to `node .github/review-pass correct-review ID` with the affected regression command. It reproduces the recorded failure and spends the only correction before edits.
3. Make one issue commit directly on the grouped repair, confined to the finding file and reviewed scope. Run affected tests. `publish` reruns all registered tests unchanged and the recorded checks. Report the diagnosis, change and separate `corrected` range. Apply the [Finish stops](../../.agents/skills/implement/SKILL.md#finish).

## Bounded corrections

**Execution errors** share one recovery per Finish pass, separate from the targeted correction and CI limits. Diagnose first. Preserve evidence and deadlines across sessions, providers and worktrees. Verify the original range still applies under [the range check](../../.agents/skills/standards-review/SKILL.md#6-aggregate) and [Finish step 5](../../.agents/skills/implement/SKILL.md#finish). A clean merge alone is insufficient. Keep valid results and repeat only affected steps. Report the reason and remedy in the PR or a comment. Stop on recurrence, missing or disputed evidence, changed assessment or uncertainty. A failing repair never qualifies.

- **Recording or test setup.** Before repair, pipe `{"cause":"recording","reason":"diagnosis and remedy"}` to `node .github/review-pass recover ID`. Correct only transcription or path conversion before a result was written. Verify the intact reply, launch and identity against the pass. For pre-launch refusals prove the author from `assignments` is the same session. For a fixture or environment error use cause `setup`. Preserve assertions and prove red before green.
- **Interrupted assignment.** Confirm the process ended without usable findings or verdict. Preserve the clean head, brief and settings. Check session history for unsubmitted replies. Apply the [launch decisions](../../.agents/skills/standards-review/SKILL.md#4-run-the-independent-reviews). For confirmed cancellation or technical interruption before reply, prefix the original native claim or configured command with `REVIEW_RECOVERY=interrupted`. Dispatch only the missing role after a successful claim. For separate Bug require a structured incomplete file-read failure without findings. Prefix its wrapper with `REVIEW_RECOVERY=read-failure` for more diff context. Resume unlaunched roles normally.
- **Publication or network read.** Follow [Publish and verify](#publish-and-verify).
- **Older dev snapshot.** GitHub may show the base from before another PR merged. Verify that commit is an ancestor of live dev and both give the same unique reviewed merge base with a clean merge. For an older verifier that stopped solely on this mismatch after all checks passed, keep its record and the PR in draft. Within the original deadline, verify the unchanged PR, original head, body, evidence, jobs and workflow runs once against live dev. Give that evidence to the owner for manual merge only. Never clear the stop automatically, retry CI or repeat a review. Stop on any other discrepancy.

## CI corrections

1. On a confirmed failure read the job logs and count all distinct failed commit IDs on this PR. Multiple jobs and reruns on one commit count once. Stop on incomplete history or the third failed commit.
2. For a code or test failure, reproduce it and fix only its cause within files changed in the original PR. Stop if more files are needed. Preserve required checks and assertions. Inspect every change against the diagnosis, run affected tests and make one issue commit directly on the failed head.
3. Pipe `{"reason":"failed check and diagnosis","failed":["full failed commit ID"],"files":["path"]}` to `node .github/review-pass correct-ci ID PR_NUMBER`. Include all failed revisions and exactly the changed files. The verifier checks paths and history. You verify relevance. For a diagnosed infrastructure failure only, omit `files` and retry the same commit once within its original deadline.
4. Run `publish` below. Push the corrected commit and update the PR evidence, or rerun the failed infrastructure jobs. Verify the same PR with the pass ID. Each new commit gets a fresh bounded wait. On another confirmed failure return to step 1. Require green checks on the final commit before handoff.

## Publish and verify

Run `node .github/review-pass publish ID` immediately before pushing. Use its `reviewed`, optional `tested` (grouped repair), `corrected` (targeted correction), optional `ci` (CI corrections) and exact `final` head for the [PR](../../.agents/skills/implement/PR.md). The command checks the live base, clean tree and saved review evidence and pins the final commit. Record local tests separately.

Save the complete [PR body](../../.agents/skills/implement/PR.md#evidence) in a UTF-8 file outside the checkout. Run `node .github/review-pass body ID < FILE` before publishing each new head. If evidence is missing, correct the file and save again. Only a successful save counts. Publish that file with `--body-file FILE`.

Run `bash scripts/wait-for-checks PR_NUMBER ID`. If the saved body is missing, save it as above and repeat the wait with the same ID. Preflight has not started. Once it starts, a change to the PR body or replacement of an observed job link during the final check stops the change.

Failed reads get up to two automatic retries within the deadline without spending recovery. The watcher stops retrying after a failed or cancelled check. A successful response is final for that query. Without ID the command only observes checks.

Only on explicit permission from the verifier, repeat that command once within the original deadline. For damaged separators first prove the shell changed only em dashes to question marks and nobody else edited the PR. Restore exactly once with `gh pr edit PR_NUMBER --body-file FILE`. Require a new Harness run after the edit. For an interrupted network read change nothing. Stop on any other discrepancy.
