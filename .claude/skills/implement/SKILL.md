---
name: implement
description: "Implement an issue: build it, using sub-agents for its sub-issues, review it and open the pull request. Use when the user asks to build, fix or work on an issue."
---

Implement the issue the user's request is about. Fetch it and state its title before starting. If it is ambiguous which issue, ask.

Work on a branch for the issue, never on the default branch. Before building, add the Finish steps to your task list.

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

**Blocked path.** Otherwise stop on any failed step, uncertain coverage, required work outside the plan or any required finding left after the submission. Keep unpublished edits local and keep or convert an existing PR to draft. Report the reason, evidence and outstanding work to the user. Preserve prior CI and review stops. Report-only findings alone permit delivery.

1. Record the intended PR base branch as `<base>`. Use the development base from AGENTS.md unless the PR targets a parent branch. Pass the base explicitly when opening the PR. Run `git fetch origin` and merge `origin/<base>` into the issue's branch, keeping what both sides need. Rerun the affected tests.
   For installed projects with `.github/harness-choices`, start [independent door review](../../../docs/agents/door-review.md) and verify its decision before handoff.
2. Follow [standards-review](../standards-review/SKILL.md) with `origin/<base>` as the fixed point and the originating issue. As implementer choose the level and finish its local checks before reserving the independent pass. Both levels require the same approvals and CI.
3. Use the verified findings and ratings from step 6 of that review. File qualifying `pre_existing` findings as related issues. Reproduce each remaining required finding on the reviewed head and [record the plan](../../../docs/agents/review-pass.md#decide-before-editing) before making changes.

   - For `reviewed`, continue directly to publication.
   - For `repair`, group all verified fixes for this work into [one submission](../../../docs/agents/review-pass.md#submit-a-repair). Follow [TDD.md](TDD.md) per fix. Do it yourself for an issue without sub-issues. Otherwise use one fresh implementer sub-agent. Reassess impact after each change. Stop on expanded scope, a new defect outside the plan or a failed fix. If the cause recurs, reconsider the design and report what the failing test shows. Run regression and integration tests, then seal the submission. Never launch another AI review of repairs, even for a single finding.
4. [Verify publication](../../../docs/agents/review-pass.md#publish-and-verify). Push exactly the returned final commit to the issue's branch and open or update the PR using [PR.md](PR.md).
5. Run the [CI command with the pass ID](../../../docs/agents/review-pass.md#publish-and-verify) after the push. Update [PR evidence](PR.md#evidence) once on success. Watch for the new Harness run triggered by that edit and repeat the command within the 20-minute deadline. Leave the body unchanged after that. Immediately before handing off, fetch again and verify the live PR base name, pinned tip, branch and final head against local and remote refs. In wizard installations, follow the [final handoff](../../../docs/agents/door-review.md#final-handoff) for eligible dev PRs. Otherwise leave merging to the user.

   On failure or uncertainty at either check, including cancellation, timeout, missing results or a failed start, take the blocked path. Include output, run links, attempted fixes and unknowns. Count distinct failed commit SHAs across this PR, including the current one and counting reruns once. The third failed revision, an uncertain count or watcher exit 3 independently stops work. Remaining CI attempts never grant a repair or another pass.
