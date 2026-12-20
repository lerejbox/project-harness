---
name: implement
description: "Implement an issue: build it, using sub-agents for its sub-issues, review it and open the pull request. Use when the user asks to build, fix or work on an issue."
---

Implement the issue the user's request is about. Fetch it and state its title before starting. If it is ambiguous which issue, ask.

Work on a branch for the issue, never on the default branch. Before building, add the Finish steps to your task list.

**Coordinating multiple authorized issues.** Track each issue separately. A mandatory stop ends work on that change and blocks its dependents. Keep independent issues moving. Keep assignments waiting for capacity queued under the [launch rules](../standards-review/SKILL.md#4-run-the-independent-reviews). Never requeue a stopped review.

When a slot opens, a worker finishes or a dependency clears, start the next ready work that fits. Check the whole queue before handoff and continue every ready step within scope and capacity.

**When asked to settle issues**, follow each through delivery. Check the actual outcome of delegated work, CI and merges. After a merge, verify the linked issue closed and follow the [closure rules](../../../docs/agents/issue-tracker.md#commits-and-closing) if it stayed open. If a human must merge or another blocker leaves no authorized next step, tell the user immediately which issue is open, what is saved, why it stopped and who can act next. Never wait for the user to ask for status.

## Build

Before writing the text in a harness file (`.github/harness-paths`), follow `.agents/skills/writing-for-agents/SKILL.md`. Tell each implementer sub-agent you start to do the same.

**An issue with no sub-issues:** build it yourself, test-first as [TDD.md](TDD.md) describes. Run the affected tests as you go; CI runs the full check on the pull request.

**An issue with sub-issues:** you are the coordinator. You talk to the user; sub-agents build. A sub-issue is ready once every sub-issue that blocks it is merged into the issue's branch.

1. For each ready sub-issue, start an implementer sub-agent with a fresh context window, in the background, in its own worktree on its own branch. Point it at the issue and sub-issue instead of retelling them. Each implementer:
   - confirms its worktree is based on the tip of the issue's branch, and if not, moves onto it with `git reset --keep <issue-branch>`;
   - builds the sub-issue test-first as `.agents/skills/implement/TDD.md` describes;
   - merges the tip of the issue's branch into its own branch before reporting done.
2. Two ready sub-issues that change the same files run one after the other, not side by side.
3. When an implementer finishes, merge its branch into the issue's branch, then start the sub-issues that are now ready.
4. Once every sub-issue is merged, remove the implementers' worktrees.

## Finish

**Before reservation**, if a local test exposes a reproducible regression in this change, return to Build. After fixing it start Finish at step 1 with a fresh range, impact assessment and local checks.

**Execution errors.** Before declaring a stop, check [bounded corrections](../../../docs/agents/review-pass.md#bounded-corrections). Keep the same pass, branch, grouped repair and PR. Never repeat an AI review.

**Blocked path.** Outside those cases stop on any failed step, uncertain coverage, required work outside the plan or any required finding left after the submission. Apply the [strict stop](../standards-review/SKILL.md#4-run-the-independent-reviews) to this change, including prior CI and review stops. Keep unpublished edits local and keep or convert an existing PR to draft. Report-only findings alone permit delivery.

1. Record the intended PR base branch as `<base>`. Use the development base from AGENTS.md unless the PR targets a parent branch. Pass the base explicitly when opening the PR. Run `git fetch origin` and merge `origin/<base>` into the issue's branch, keeping what both sides need. Rerun the affected tests.
   For installed projects with `.github/harness-choices`, start [independent door review](../../../docs/agents/door-review.md) and verify its decision before handoff.
2. Follow [standards-review](../standards-review/SKILL.md) with `origin/<base>` as the fixed point and the originating issue. As implementer choose the level and finish its local checks before reserving the independent pass. Both levels require the same approvals and CI.
3. Use the verified findings and ratings from step 6 of that review. File qualifying `pre_existing` findings as related issues. Reproduce each remaining required finding on the reviewed head and [record the plan](../../../docs/agents/review-pass.md#decide-before-editing) before making changes.

   - For `reviewed`, continue directly to publication.
   - For `repair`, group all verified fixes for this work into [one submission](../../../docs/agents/review-pass.md#submit-a-repair). Follow [TDD.md](TDD.md) per fix. Do it yourself for an issue without sub-issues. Otherwise use one fresh implementer sub-agent. Reassess impact after each change. Stop on expanded scope, a new defect outside the plan or a failed fix. If the cause recurs, reconsider the design and report what the failing test shows. Run regression and integration tests, then seal the submission. Never launch another AI review of repairs, even for a single finding.
4. [Verify publication](../../../docs/agents/review-pass.md#publish-and-verify). Push exactly the returned final commit to the issue's branch and open or update the PR using [PR.md](PR.md).
5. Check for Git conflicts with dev before waiting for CI and again before handoff. For a confirmed conflict, follow the conflict step below. Otherwise run the [CI command with the pass ID](../../../docs/agents/review-pass.md#publish-and-verify) after the push. Update [PR evidence](PR.md#evidence) once on success. Watch for the new Harness run triggered by that edit and repeat the command within the 20-minute deadline. Leave the body unchanged after that. Before handoff, fetch again. Verify the PR still targets the intended repository and branch, and the issue branch and final commit match locally and on GitHub. Require the original base commit except for the dev case below.

   **If dev advances after all independent reports and the range check**, fetch and verify `git merge-base --all origin/dev HEAD` returns only the reviewed base commit. Before pushing, check for conflicts with `git merge-tree --write-tree origin/dev HEAD`. Stop on conflict or uncertainty before a PR exists. After pushing, check GitHub mergeability. If clean, keep verified checks for this head. Do not rebase, push or rerun CI just to catch up. Refresh the independent door decision in wizard installations. Wait for unknown mergeability within the existing deadline. Stop on a changed range or other block.

   **If Git reports a conflict with dev**, mark the PR as draft and merge `origin/dev` into the issue branch. Resolve only the conflicts, preserving both changes. Inspect the staged resolution and run affected tests. If intent or coverage is unclear, take the blocked path. Otherwise commit and push the resolution normally and observe fresh CI with `bash scripts/wait-for-checks PR_NUMBER`. Report the resolution and checks for owner review. The old pass cannot approve the new commit. Never reset the pass or force-push.

   For an unchanged, cleared head in a wizard installation, follow the [final handoff](../../../docs/agents/door-review.md#final-handoff). Otherwise leave merging to the user.

   For a confirmed failure check bounded corrections first. Otherwise on failure or uncertainty at either check, including cancellation, timeout, missing results or a failed start, take the blocked path. Include output, run links, attempted fixes and unknowns. Count distinct failed commit SHAs across this PR, including the current one and counting reruns once. The third failed revision, an uncertain count or an unexplained watcher exit 3 independently stops work. Remaining CI attempts never grant a repair or another pass.
