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
2. Review the change with two reviews at once:
   - Start `bash scripts/bug-review origin/<default branch>` with the Bash tool in the background. It runs Claude Code's built-in `/code-review`, which looks for bugs. When it exits non-zero, stop and report what it printed to the user.
   - Call the Skill tool with "standards-review", using `origin/<default branch>` as the fixed point and the issue as its issue.

   Once both have reported, fix each finding you agree with: yourself for an issue with no sub-issues, otherwise in one fresh implementer sub-agent. A `pre_existing` finding is a bug the change did not add: file it as a related issue instead.
3. Push the issue's branch and open a pull request, writing its body as [PR.md](PR.md) describes.
4. Wait for every check with `bash scripts/wait-for-checks <pull request number>`. When it exits 3, Check has failed on 3 commits: stop fixing, comment on the pull request with what failed, what each attempt tried and your best guess at the cause, then report to the user. When it exits non-zero otherwise, fix what it names and push, then wait again. Leave merging to the user.
