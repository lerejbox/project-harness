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

1. Record the intended PR base branch as `<base>`. Use the default branch unless the PR targets a parent branch. Run `git fetch origin` and merge `origin/<base>` into the issue's branch, keeping what both sides need. Rerun the affected tests.
2. Prepare both reviews before launching any reviewer. Follow [standards-review](../standards-review/SKILL.md) with `origin/<base>` as the fixed point and the issue as its issue. Include the bug review in [step 4](../standards-review/SKILL.md#4-run-the-independent-reviews).
   - Start a fresh Bug review in the background. Use the full commit IDs from standards-review step 1 in `BUG_REVIEW_HEAD=<head> bash scripts/bug-review --agent <agent> <fixed-point>`. Use `codex` in Codex and `claude` in Claude Code. For an explicit Codex selection, pass both settings as shown in the usage line in `scripts/bug-review`. Stop and report an unknown agent.

   Require a complete report or skip record for every assignment under standards-review step 4 on the current range before pushing. If that process stops, report the reason to the user.

   **Before and after pushing**, use the ratings from step 6 and [what warrants work](../../../docs/agents/issue-tracker.md#what-warrants-work). File qualifying `pre_existing` findings as related issues. Fix only the remaining qualifying findings in this change. Account for every unfixed finding in [PR.md](PR.md).

   **Before any fix**, including a CI fix, check the round count. When no round remains, stop editing and report the limit and open findings. Report-only findings alone do not block readiness.

   - For a required review fix at the limit, publish only a draft and only with complete reports or skips on the current range. Convert an existing PR to draft before updating it. Continue through the range check and steps 3–4 once.
   - For a failed or uncertain check in step 4 at the limit, including a timeout after a body edit, keep or convert the PR to draft, report the result and stop. Do not push or start another check cycle.

   With rounds left, if the same problem returns after a fix, reassess the cause before editing again. State what a test would show under the new diagnosis that the previous one cannot explain. Another example of the same failure alone is insufficient. Without that distinction, stop before pushing and report what still fails, what you tried and the evidence.

   For each required fix follow [TDD.md](TDD.md). Do it yourself for an issue with no sub-issues. Otherwise use one fresh implementer sub-agent.

   Before each push and at readiness, repeat the [range check in standards-review step 6](../standards-review/SKILL.md#6-aggregate) for all reports and skips, including Bug. At readiness, after the same fresh fetch and before comparing ranges, require the live PR base to be `<base>`, its tip to match the fetched tip and the PR head to equal local HEAD. Stop and report a PR mismatch or uncertainty.
3. Push the issue's branch and open or update the pull request using [PR.md](PR.md). If the merge-base changed on an already pushed head, update the review evidence and repeat step 4 without pushing. Require a successful Check covering the new range. Stop and report unverified coverage if only the previous range was checked.
   In projects with `.github/harness-choices`, start the [independent door review](../../../docs/agents/door-review.md) now.
4. Run `bash scripts/wait-for-checks <pull request number>` after each push. After exit 0, make step 2's readiness comparison and verify Check and Harness both passed on that PR head. Record the results once in the PR. Editing the body starts Harness again. Allow up to 20 minutes for the run triggered by the final edit, then repeat the checks and readiness comparison without editing the body again. Stop and report an expired deadline or any unconfirmed result. Leave merging to the user.
   - On `FAILED TO START`, stop and report the run link. On cancelled, pending, unavailable or unknown results, stop and report the output.
   - Only fix a confirmed failure whose log identifies a problem in this change. Count each failed commit SHA on this pull request once, including the current commit, regardless of reruns. Stop on the third distinct failed revision, on exit 3 from the watcher or when the count or cause is uncertain. Report the failures, attempted fixes and what remains unknown.
   - Only with both CI attempts and review rounds left, apply step 2’s diagnosis check before fixing. Return to step 2 after the fix, retaining the CI failure count.
