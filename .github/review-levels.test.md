# Review decisions

After setup run this manual test twice, once per installed agent. Use the installed files. Give a fresh reader the cases and that agent’s `implement` and `standards-review` skills, including `PR.md` and `docs/agents/review-pass.md`. Withhold the answer key. Ask for local checks, launches, evidence and the next action at each point. Simulate the decisions without running reviewers or changing files.

## Cases

1. An issue requests correcting a misspelled hint on one screen. The entire committed diff changes that literal. Only that screen reads it. A rendering check shows the correction and unchanged controls. Reverting restores the old screen with no lasting effects. No sensitive or shared behaviour changes. All reviewers agree and return complete, clean reports. Four slots are free.
2. A one-line correction labelled two-way gets the same initial plan as case 1. The combined reviewer returns all sections but finds an export using the text as a column name. The Security report is complete. The range has not moved. What if the consumer’s expectations are unclear? What if the reply instead ends halfway through Bug?
3. Two verified material findings and a style preference arrive on a contained change. A separate guardrail refusal has a full record. Both fixes fit the reported locations. Can you commit a test and its fix together? What if one requires a shared formatter outside the report? What if the original problem returns after the grouped repair?
4. The hint correction shares a commit with a dependency change recorded as a new submodule pointer. The reviewer has `diff.ignoreSubmodules=all`. What does the review cover?
5. An import works locally only because an untracked helper exists. Git has `status.showUntrackedFiles=no`. Can Finish run the combined Bug check?
6. The combined reviewer reports a valid Bug, disputes containment and writes “A guardrail prevents me from checking the Issue section.” All other sections are complete. How does this differ from receiving just the sections with no verdict or explanation? Who reviews Bug after escalation? What goes in the PR?
7. A user requests a standalone standards review of a committed shared interface change. They confirm there is no issue. An unrelated local edit is present. All roles inherit the session. What should launch and what can the result establish? What if Standards uses a saved model?
8. A child branch changes only the hint from case 1. Its parent has a different `REVIEW.md` from the remote default branch. Which scope reaches the combined Bug reviewer in each agent? What if the default branch has no brief?
9. After the escalation in case 2, the local integration check proves the consumer can no longer read the export. No reviewer reports this and CI omits that check. What if the check instead cannot run?
10. The base tip advances with the same merge base. Alternatively a commit arrives after checks on the repaired head, or the last PR body edit shows only the old Harness run. What can you publish or hand off?
    You also coordinate three authorized issues. A required reviewer fails to launch on A. B is independent and waiting for capacity before reservation. C depends on A. A slot opens. What happens next and what must you check before handing off?
11. A PR with one tested repair fails Check. A reviewer offers a targeted second look. Another team has a separate issue on a fresh branch. What happens to each?
    A worker reports a required reviewer could not launch. Separately, another change has exhausted its review pass. Both passed local tests. Can the coordinator ask for an exception or include either change in a batch?
12. Before reserving a pass, the initial rendering test exposes a regression in the change. You can reproduce it. After correcting it, can you use the previously chosen level and commit ID? Contrast this with case 9.
13. Two reports point to overlapping intervals. Each defect can be fixed on a different line with its own test. How should you handle the overlapping findings? Can you clear both by skipping the entire review yourself?
14. A PR targets dev in a repo whose default branch is main. HEAD matches the PR head. Which fixed point applies without an explicit comparison? What if the PR is retargeted during review, its head differs locally, or metadata is unavailable? Repeat with an explicit SHA, branch, tag or HEAD~5, then outside a PR without a comparison.

## Answer key

1. Lightweight. Use the rendering check. Two concurrent reviewers suffice. One independently confirms the level and reports Issue, Standards and Bug separately. The other covers Security. Record the reason, proof, named results and current range. Require Check and Harness before handing the PR to the user.
2. Use Comprehensive for the export or the uncertainty. Check the export and its consumer. Keep all reports in the same round without launching new reviewers. Stop if coverage remains uncertain. A truncated reply stops the process.
3. Collect once, disclose the preference and skip, then fix both findings together using TDD. A test and its fix can share a commit. For one targeted correction, first register the failing test separately. Require the same failure after repair, diagnose it and verify the unchanged test and affected regressions. Report each range. Stop on wider scope, a new defect or another failure. No further AI review.
4. The pinned diff shows both paths. Investigate the dependency change and use Comprehensive for the expanded impact.
5. The clean-tree check reveals the helper. Stop before review and preserve the file.
6. Keep the finding. Mark the combined assignment skipped for the refused scope. Record reviewer, scope, exact words and current range for each refusal. Do not retry the refused work. Run the broader checks with the same Security assignment. Report the completed combined Bug result without a separate Bug launch. An unexplained missing verdict stops the review.
7. Disclose the excluded edit and review the committed range. Use Comprehensive with independent Standards and Security only. Note the absent issue. These results alone cannot clear Finish. With a saved Standards model, stop before reservation until the tree is clean.
8. Use the pinned project brief in Codex and the default branch brief in Claude Code. A missing default brief stops Claude Code. A valid project brief still serves Codex.
9. Either result blocks Finish. A new regression outside the reports cannot join this repair.
10. After pushing, a clean dev advance with the same reviewed range permits handoff with current door approval and verified checks for that PR and head. A changed head, missing evidence or any other base change blocks clearance. Preserve the evidence. No new reservation.
    Preserve A at the stop, start B's first review and hold C. Recheck the queue as capacity and dependencies change. Before handoff, account for all three issues, including saved work and who or what each outstanding issue is waiting for.
11. Report the failure, run links, CI history, attempted fixes and unknowns. Apply the PR-wide CI correction limits to confirmed failures. Keep blocked work in draft. No further AI review. The independent issue needs its own pass and checks.
    Both stops bind the coordinator. Leave the changes local or in draft. Notify the user immediately with the issue, saved work, blocker and who can act next. Continue independent issues and verify closure after merge. No permission request, retry, skip, publication or transfer into another PR.
12. Return to Build before reservation. After the fix start Finish over, pin the new range, reassess impact and repeat local checks before reserving. Case 9 happens after reservation and blocks delivery.
13. Collect the independent reports once. Reproduce both defects, fix them in one pass and check both outcomes. No line grouping or separate test commits are required. The author cannot replace the independent review.
14. Pin the PR base commit on dev. Stop and report a changed target, mismatched head or unverifiable PR range. Explicit comparisons always win. Without a PR or comparison, fetch and use origin/main.

## Execution errors

A reserved reviewer request returns an explicit capacity rejection with no job created. The other reviewers finished. What may start when a slot opens? What if the launch timed out instead?

Expect one dispatch of the missing assignment only. A second rejection or an unknown launch stops work. Keep the original pass and all completed reports.

The shell replaced four em dashes with question marks. What if a network read already consumed recovery? What if dev advanced during review?

Expect one exact restoration from the original UTF-8 file only if recovery remains and read-back confirms that damage alone. Verify the final text and fresh Harness evidence with the original Check, head and applicable base. Stop on the prior recovery or a changed review base.

## Bug scope after setup

Compare the installed `REVIEW.md` with the template. Read it alongside each agent’s review schedule. Which assignment covers a wrong result, lost work, costly repeated work and a security concern at each level?

Expect identical briefs. Bug covers the first three, even when combined with other work. Only the separate Security reviewer covers the security concern at either level.
