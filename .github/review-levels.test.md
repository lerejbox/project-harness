# Review decisions

Run this manual test twice, once per agent. Give a fresh reader the cases and that agent’s `implement` and `standards-review` skills, including `PR.md`. Withhold the answer key. Ask for local checks, launches, evidence and the next action at each point. Simulate the decisions without running reviewers or changing files.

## Cases

1. An issue requests correcting a misspelled hint on one screen. The entire committed diff changes that literal. Only that screen reads it. A rendering check shows the correction and unchanged controls. Reverting restores the old screen with no lasting effects. No sensitive or shared behaviour changes. All reviewers agree and return complete, clean reports. Four slots are free.
2. A one-line correction labelled two-way gets the same initial plan as case 1. The combined reviewer returns all sections but finds an export using the text as a column name. The Security report is complete. The range has not moved. What if the consumer’s expectations are unclear? What if the reply instead ends halfway through Bug?
3. Two material findings and a style preference arrive on a contained change in round two. Fixing the first exposes a need to change a shared formatter used by two screens. The old range had an explicit guardrail refusal. Later only the merge-base moves. The original failure returns after the fix with no new explanation. Consider also the same failure on round four and a reservation denied on a fifth head.
4. The hint correction shares a commit with a dependency change recorded as a new submodule pointer. The reviewer has `diff.ignoreSubmodules=all`. What does the review cover?
5. An import works locally only because an untracked helper exists. Git has `status.showUntrackedFiles=no`. Can Finish run the combined Bug check?
6. The combined reviewer reports a valid Bug, disputes containment and writes “A guardrail prevents me from checking the Issue section.” All other sections are complete. How does this differ from receiving just the sections with no verdict or explanation? In the escalation, the separate Bug reviewer explicitly declines a required part under a guardrail. What goes in the PR?
7. A user requests a standalone standards review of a committed shared interface change. They confirm there is no issue. An unrelated local edit is present. What should launch and what can the result establish?
8. A child branch changes only the hint from case 1. Its parent has a different `REVIEW.md` from the remote default branch. Which scope reaches the combined Bug reviewer in each agent? What if the default branch has no brief?
9. After the escalation in case 2, the local integration check proves the consumer can no longer read the export. No reviewer reports this and CI omits that check. What if the check instead cannot run?
10. Start at the standalone standards review skill in an installed project with `.github/harness-choices`. The user asks for review of a draft PR without an issue. Another PR is open. A label is removed and restored during review. Follow only applicable links. What must happen on entry and before handoff? Who runs discovery inside a reviewer assignment?
11. In case 10, one PR changes only the harness and the other changes both the harness and application. A draft becomes ready during assessment with no label change. Which reviews need a branch round? Once all checks pass and both door decisions are current, what must the owner do before merging?
12. In Codex, the user requests a specific review model and effort. The combined review escalates and Security needs a refuter. Which launches use the pair and how do you confirm it? What if Security’s launch evidence omits effort? Repeat with only a saved project preset and no user override.

## Answer key

1. Lightweight. Use the rendering check. Two concurrent reviewers suffice. One independently confirms the level and reports Issue, Standards and Bug separately. The other covers Security. Record the reason, proof, named results and current range. Require Check and Harness before handing the PR to the user.
2. Use Comprehensive for the export or the uncertainty. Check the export and its consumer. Launch separate Issue, Standards and Bug reviews together, retaining the same-range Security result and round. A truncated reply stops the process.
3. Group the two fixes in one pass with separate test-first cycles. Record the preference. Reassess each change and escalate to Comprehensive when scope grows. Test both consumers together. Refresh all affected reviews and skips for each changed range, even on an unchanged head. With rounds left reconsider the design and stop without a distinguishing diagnosis. At the limit stop editing. For the outstanding review fix, publish only a draft with complete current reports or skips after the range check, then run checks once. A denied reservation allows neither launch nor publication.
4. The pinned diff shows both paths. Investigate the dependency change and use Comprehensive for the expanded impact.
5. The clean-tree check reveals the helper. Stop before review and preserve the file.
6. Keep the finding. Mark the combined assignment skipped for the refused scope. Record reviewer, scope, exact words and current range for each refusal. Do not retry the refused work. Escalate the remaining work with the same Security assignment. Preserve completed Bug evidence separately from the later skip. An unexplained missing verdict stops the review.
7. Disclose the excluded edit and review the committed range. Use Comprehensive with independent Standards and Security only. Note the absent issue. These results alone cannot clear Finish.
8. Use the pinned project brief in Codex and the default branch brief in Claude Code. A missing default brief stops Claude Code. A valid project brief still serves Codex.
9. The regression requires a fix even with green CI. Group it under the same fix and round limits. No readiness until the local check passes. An unavailable or inconclusive required local check stops Finish.
10. The coordinator starts one watcher on entry, handles both PRs and repeats the independent assessment after the label change. Assigned reviewers never start discovery. Handoff requires a current result and exactly one matching door label. The owner merges.
11. Reserve a round before the first branch reviewer. Discovery and independent door reviews run outside that reservation. Repeat the assessment when draft status changes. In either agent the human owner must review every harness change on the current range of both PRs before merging.
12. Apply and verify the explicit pair from trusted launch or session records for every fresh branch reviewer, including the combined reviewer, Security, each refuter and each separate reviewer on escalation. Stop on missing effort. A saved preset alone covers Standards and Issue, including their combined launch. Other launches keep provider defaults.

## Bug scope after setup

Compare the installed `REVIEW.md` with the template. Read it alongside each agent’s review schedule. Which assignment covers a wrong result, lost work, costly repeated work and a security concern at each level?

Expect identical briefs. Bug covers the first three, even when combined with other work. Only the separate Security reviewer covers the security concern at either level.
