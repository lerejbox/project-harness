---
name: implement
description: "Implement an issue: build it, using sub-agents for its sub-issues, review it and open the pull request. Use when the user asks to build, fix or work on an issue."
---

Implement the issue the user's request is about. Fetch it and state its title before starting. If it is ambiguous which issue, ask.

Work on a branch for the issue, never on the default branch. Before building, add the Finish steps to your task list.

## Build

Before writing the text in a harness file (`.github/harness-paths`), call the Skill tool with "writing-for-agents". Tell each implementer sub-agent you start to do the same.

**An issue with no sub-issues:** build it yourself, test-first as [TDD.md](TDD.md) describes. Run the affected tests as you go; CI runs the full check on the pull request.

**An issue with sub-issues:** you are the coordinator. You talk to the user; sub-agents build. A sub-issue is ready once every sub-issue that blocks it is merged into the issue's branch.

1. For each ready sub-issue, start an implementer sub-agent with a fresh context window, in the background, in its own worktree on its own branch. Point it at the issue and sub-issue instead of retelling them. Each implementer:
   - confirms its worktree is based on the tip of the issue's branch, and if not, moves onto it with `git reset --keep <issue-branch>`;
   - builds the sub-issue test-first as `.claude/skills/implement/TDD.md` describes;
   - merges the tip of the issue's branch into its own branch before reporting done.
2. Two ready sub-issues that change the same files run one after the other, not side by side.
3. When an implementer finishes, merge its branch into the issue's branch, then start the sub-issues that are now ready.
4. Once every sub-issue is merged, remove the implementers' worktrees.

## Finish

1. Run `git fetch origin` and merge `origin/<default branch>` into the issue's branch, keeping what both sides need, and rerun the affected tests.
2. Obtain both independent reviews. Apply the shared limits and stop conditions in [standards-review step 4](../standards-review/SKILL.md#4-run-the-independent-reviews) from the first launch. When only one reviewer can run, wait for the bug report before starting the other review.
   - Start a fresh bug review in the background with the agent running this skill. In Codex run `bash scripts/bug-review --agent codex origin/<default branch>`. In Claude Code run `bash scripts/bug-review --agent claude origin/<default branch>`. If you cannot identify the agent, follow the stop rule below.
   - Follow the `standards-review` skill (`.claude/skills/standards-review/SKILL.md`), using `origin/<default branch>` as the fixed point and the issue as its issue.

   A nonzero `scripts/bug-review` exit stops the review unless the shared failed-launch rule permits a retry. If a shared stop condition applies, follow the stop rule below before any push. Once both reviews have reported, fix each finding you agree with: yourself for an issue with no sub-issues, otherwise in one fresh implementer sub-agent. A `pre_existing` finding is a bug the change did not add: file it as a related issue instead.
3. Apply the fix check below before pushing review fixes. Push the issue's branch and open a pull request, writing its body as [PR.md](PR.md) describes.
4. Run `bash scripts/wait-for-checks <pull request number>` after each push. Exit 0 completes the checks. Leave merging to the user.
   - On exit 1, verify the last line gives a count below the script's limit. Explain from the log how this change caused the failure and how the proposed fix differs from every fix already tried on this pull request. Only then fix it, apply the fix check below, push once and repeat step 4.
   - If any condition is unmet or the command returns any other nonzero status, follow the stop rule.

**Fix check.** For each behavior change made to resolve a review or CI finding, use one fresh independent reviewer under the shared limits and brief rules in standards-review step 4. Give it the finding, the diff from immediately before the fix and the affected tests. Require a report covering the changed lines and those tests. Only a complete report with no findings permits the push. On any new problem or no remaining start, stop and report without another fix.

**Stop rule for reviews and checks.** End the loop immediately. Comment on the pull request if one exists, then report to the user even if commenting failed. Include the failure output, the run link for `FAILED TO START`, what each attempt tried and the likely cause or what remains unknown.
