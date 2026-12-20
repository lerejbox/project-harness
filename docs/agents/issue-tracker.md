# Issue tracker: GitHub

This repo's work lives in GitHub issues, through the `gh` CLI (2.94 or later). `gh <command> --help` has the syntax. This file holds only this repo's conventions and the traps `--help` won't warn you about.

## Local drafts

On planning, preview feedback or resumption run `node .github/issue-drafts.cjs list` from the project root. It rebuilds `INDEX.md` under `issue-drafts/` in the directory printed by `git rev-parse --path-format=absolute --git-common-dir`. Linked worktrees share this catalog. Separate clones do not. Open matching drafts before continuing. Treat each as the planning issue.

### Capture

At the first checkable to-do, delegate local capture to one background writer for the discussion. Continue talking. Relay corrections in order, confirm pickup and verify the saved drafts and index. If delegation fails or is unavailable, reconcile outstanding edits and capture directly.

Use [Writing an issue](#writing-an-issue) for draft text only. Defer tracker actions to publication. Keep one slug per problem. Include acceptance checks and dependencies. Replace superseded decisions, mark proposals and separate open questions. Keep private notes and local metadata outside the issue text.

Pipe the title, a blank line and the complete Markdown body as UTF-8 to `node .github/issue-drafts.cjs save SLUG new`. Use lowercase letters, digits and hyphens starting with a letter. For updates replace `new` with the revision printed by `list` before reading. Use the command for every edit. On a conflict reload and reconcile. Verify each active problem has one link and the intended contents.

### Publish

Discussion and preview approval stay local. Publish only scope the user finalized and asked to implement, or explicitly asked to file earlier. Separate workflows that already require filing during implementation, maintenance or an approved retrospective keep their own triggers.

1. Pause writers and verify outstanding saves. Compare the entire catalog with the latest discussion, including omissions, reversals, withdrawals and dependent changes. Hold disputed drafts locally.
2. For each approved draft confirm the GitHub owner and repository. Search for matches by problem, including earlier attempts. For a match read the live issue including `updatedAt`. Merge partial changes into its full title and body, preserving unrelated work and evidence. Save that complete revision.
3. Immediately before **each** write recheck the target, live state, intended text and revision against the latest user decisions. Repeat reconciliation if anything changed. Run one command below with that revision. Use the template label and append `,harness` for harness work.

```sh
node .github/issue-drafts.cjs publish SLUG REV OWNER/REPO new LABELS
node .github/issue-drafts.cjs publish SLUG REV OWNER/REPO NUMBER UPDATED_AT
node .github/issue-drafts.cjs publish SLUG REV OWNER/REPO NUMBER verify
```

The last form only reads GitHub. Each successful command verifies the open issue URL, title and complete body, removes that revision and rebuilds the index. The last draft leaves no catalog unless other files remain. Check labels, assignments and dependencies separately. Report the verified URLs. Begin implementation only on request from the live issue.

### Recovery

On error report what remains. Run `list` and inspect GitHub before retrying. Use `verify` for a matching write. A `.pending` file blocks a second creation after an uncertain result. Remove it manually only after confirming no issue was created. Reconcile conflicting edits with the owner. GitHub can change between the last read and the edit.

If the lock directory `issue-drafts.lock` beside the catalog exists, wait for the command to finish. Remove an abandoned lock only after confirming no command is active across worktrees. Recover any `SLUG.md.tmp` contents before removing that temporary file. Run `list` to rebuild the generated index after interruption.

## Units of work

- **Issue:** one problem. It is worked in one session and lands in one pull request.
- **To-do:** a checkpoint inside an issue, ticked when its outcome is checked.
- **Sub-issue:** a piece of the issue that a sub-agent can build on its own. It merges into the issue's branch, with no pull request of its own.
- **Related issue:** a different problem that turned up. It gets its own session and pull request.
- **Harness issue:** in `lerejbox/project-harness`, every development change is harness work, including its README. Keep related documentation and code together. In installed projects, use `.github/harness-paths`. Separate harness changes from product work in their own issue and PR. Keep approved agent lessons in `AGENTS.md`, `CODING_STANDARDS.md`, `MEMORY.md`, `docs/memory/` or project-owned skills. Only the updater changes locked files.
- **Handoff:** verify the `harness` label on every harness development PR. Tell the owner what changed and leave review and merge to them, even for reversible changes. In installed projects, only eligible two-way application changes may auto-merge. Release promotion follows the human-invoked release skill.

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

- In projects with `.github/harness-choices`, follow [PR discovery](door-review.md) to route same-repository dev → main PRs to the human-invoked release skill and every other PR to independent door review.
- Every commit on an issue's branch ends with the number of the issue or sub-issue it serves, such as `(#12)`.
- **Development PRs** Start the Summary with one standalone `Closes #12` line per delivered issue or sub-issue. Keep the lines together, then leave a blank line. For stacked PRs, repeat the delivered issues on the final PR into dev.
- **On merge into dev** Both manual and automated same-repository merges comment with the PR and commit, then close issues with a completed checklist. If automation fails, verify delivery and remaining tasks before closing by hand. Check fork PRs manually. Close research without a PR once its tasks are complete.
- **Release** Reference completed issues in the patch notes. Delivery to dev settles the issue even when main ships later.

## Traps

- **Read an issue** with `gh issue view <number> --json number,title,body,labels,comments`. Run from a script or agent, `--comments` alone prints only the comments.
- **Count open blockers** with `gh api repos/<owner>/<repo>/issues/<n> --jq .issue_dependencies_summary.blocked_by`; 0 means startable. `--json blockedBy` also lists closed blockers.
- **Edit a body** right after fetching it, so a concurrent edit is not overwritten.
- **Close** by commenting first (`gh issue comment`), then `gh issue close`. On an already-closed issue, `gh issue close --comment` drops the comment and still exits 0.
