# Issue tracker: GitHub

This repo's work lives in GitHub issues, through the `gh` CLI (2.94 or later). `gh <command> --help` has the syntax. This file holds only this repo's conventions and the traps `--help` won't warn you about.

## Units of work

- **Issue:** one problem. It is worked in one session and lands in one pull request.
- **To-do:** a checkpoint inside an issue, ticked when its outcome is checked.
- **Sub-issue:** a piece of the issue that a sub-agent can build on its own. It merges into the issue's branch, with no pull request of its own.
- **Related issue:** a different problem that turned up. It gets its own session and pull request.
- **Harness issue:** a change to a harness file, one listed in `.github/harness-paths`. It is a related issue even when the work at hand turned it up. Its pull request changes only harness files (the Harness check fails one that doesn't).

Choosing between a to-do, a sub-issue and a related issue is your call. A small problem needs no sub-issues. A related issue gets its own session unless the user says to work it here.

## What warrants work

Rate each review finding, issue you propose and individual to-do you add by its trigger and consequence. Apply the first matching rating. Always carry out explicit user requests regardless of rating. You may advise against them.

- **Always** — A specific trigger can lose data, expose secrets, cause a security failure or let a check or review pass incorrectly. A rare trigger counts.
- **Normal use** — Show how ordinary use breaks a feature, misses an agreed requirement, violates a hard documented rule, blocks or noticeably slows work, or leads a reader to take the wrong action. Weigh how often users encounter the problem and what it costs them against the effort to fix it and maintain the fix. If the benefit does not justify the work, rate it Report only.
- **Report only** — Everything else, including preferences and unusual inputs that stop safely with a clear message. Tell the user why. Omit agent-proposed fixes, issues and to-dos at this rating.

For **Always** and **Normal use**, act subject to the required approvals and checks.

## Writing an issue

- **Before creating an issue**, search open issues for the same problem. If one exists, work on it instead.
- Use the matching template in `.github/ISSUE_TEMPLATE/` and its label.
- When a question needing the user's decision is still open at the end of the session, put it under Open questions and assign the issue to them. Once they answer, write the decision into the body and unassign them.
- The body is the current plan. When a decision changes the plan, edit the body instead of adding a comment. No status or date lines.
- Once a to-do is done, its Details hold the commit link and what was checked.
- Create a sub-issue with `--parent`, or attach one with `--add-sub-issue`. Record what blocks an issue with `--blocked-by`, or `--add-blocked-by` on edit.

## Commits and closing

- Every commit on an issue's branch ends with the number of the issue or sub-issue it serves, such as `(#12)`.
- The pull request names every issue and sub-issue it closes (`Closes #12`), so GitHub closes them on merge. A pull request into another branch closes nothing; GitHub closes its issues when the chain reaches the default branch. An issue with no pull request, such as research, is closed by hand once its to-dos are ticked.

## Traps

- **Read an issue** with `gh issue view <number> --json number,title,body,labels,comments`. Run from a script or agent, `--comments` alone prints only the comments.
- **Count open blockers** with `gh api repos/<owner>/<repo>/issues/<n> --jq .issue_dependencies_summary.blocked_by`; 0 means startable. `--json blockedBy` also lists closed blockers.
- **Edit a body** right after fetching it, so a concurrent edit is not overwritten.
- **Close** by commenting first (`gh issue comment`), then `gh issue close`. On an already-closed issue, `gh issue close --comment` drops the comment and still exits 0.
