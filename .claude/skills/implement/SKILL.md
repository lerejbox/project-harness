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

1. Run `git fetch origin` and merge `origin/<default branch>` into the issue's branch, keeping what both sides need, and rerun the affected tests.
2. Run both independent reviews once. Apply the shared limits in [standards-review step 4](../standards-review/SKILL.md#4-run-the-independent-reviews) from the first launch. When only one reviewer can run, wait for the bug report before starting the other review.
   - Start a fresh bug review in the background with the agent running this skill. In Codex run `bash scripts/bug-review --agent codex origin/<default branch>`. In Claude Code run `bash scripts/bug-review --agent claude origin/<default branch>`. If you cannot identify the agent, stop and report it.
   - Follow the `standards-review` skill (`.agents/skills/standards-review/SKILL.md`), using `origin/<default branch>` as the fixed point and the issue as its issue.

   When either review ends without its report (`scripts/bug-review` exits non-zero, or `standards-review` stops), stop and report what it said to the user: a pull request goes out only with both reviews. Once both have reported, fix each finding you agree with: yourself for an issue with no sub-issues, otherwise in one fresh implementer sub-agent. A `pre_existing` finding is a bug the change did not add: file it as a related issue instead.

   Tell each reviewer to review directly without starting another reviewer. Stop and report on a failed or uncertain start, a repeated failure without a new diagnosis, or a third distinct failed revision on this pull request.
3. Push the issue's branch and open a pull request, writing its body as [PR.md](PR.md) describes.
4. Run `bash scripts/wait-for-checks <pull request number>` after each push. Exit 0 completes the checks. Leave merging to the user.
   - On `FAILED TO START`, stop and report the run link. On cancelled, pending, unavailable or unknown results, stop and report the output.
   - Only fix a confirmed failure whose log identifies a problem in this change. Count each failed commit SHA on this pull request once, including the current commit, regardless of reruns. On exit 3 or an unverifiable count or cause, stop and report the failures, attempted fixes and what remains unknown.
   - Below that limit, fix the problem, push and repeat this step.
