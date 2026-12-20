# Pull request body

Use this template for writing the PR body:

```markdown
## Summary

<closing lines>

<diagram, diff-sketch, or tree>

## Evidence

- **Before:** <screenshot/output/failing test run>
  **After:** <screenshot/output/passing test run>
- **Review level** — Give the level, impact and rollback reasoning, local checks and results. Include the combined reviewer’s verdict and reason when applicable. Explain any escalation.
- **Bug review** — List each completed Bug result separately. For a complete Bug section in a combined report, give the reviewer and finding count even if another section was skipped. For a completed separate review, copy the last line of `scripts/bug-review`. Put wholly or partly refused Bug results under Reviews skipped.
- **Reviewed range** — Give the full original base and head from [standards-review step 6](../standards-review/SKILL.md#6-aggregate) and name each reviewer. Keep their reports on that range.
- **Tested repairs** — If repaired, show the reviewed head through the final head separately. State that the repairs received tests without a second AI review. Map each finding to its reproduction, test and fix commits, regression and integration results and mechanical checks.
- **Reviews skipped:** include each complete [standards-review step 4](../standards-review/SKILL.md#4-run-the-independent-reviews) skip record for the reviewed range and any retained findings. Use step 6’s separate list for unverified findings.
- **Check and Harness** — Name the final head. Replace pending with the exact block printed by the first successful CI command, including both job links. Keep it intact so the watcher can verify the edit.
- **Not checked:** <what, and where it needs checking>
- **Kept on purpose:** <optional: each fallback or old path the change keeps, and who depends on it>
- **Decided along the way:** <each unfixed finding with its rating, reason and any related issue, plus each merge conflict and its resolution. Omit only when none apply.>

## Merge Danger

**Door:** <one-way or two-way>

<optional: description>

**Blast Radius:** <one-word description>

<optional: potential ramifications of merge>
```

## Sections

Skip all preambles and keep prose brief. Use the user's domain language from `GLOSSARY.md`.

### Summary

Start with the closing line `docs/agents/issue-tracker.md` asks for. When the pull request targets another pull request's branch instead of the default branch, put `Merge after #<that pull request>` before it. Then pick the smallest view that makes the key point clear:

- **Pseudocode** for logic or an algorithm.
- **Call tree** for runtime control flow.
- **Component tree** for UI structure, including the state and module boundaries that matter.
- **Shallow file tree** for file responsibility or a broad refactor.
- **Mermaid** for component interaction or data flow.
- **Diff** of any of the above, when the point is what changes and the surrounding shape already exists:

```diff
 submitForm
   createSession
     persistPrompt
+    expandSkillMention
     launchAgent
-  navigateToSession
+  navigateToSession
+    subscribeToEvents
```

Place each visual next to the short text it supports. Keep only the calls, files, props, states and boundaries the reviewer needs. Use one, sometimes several, rarely all.

For a [harness issue](../../../docs/agents/issue-tracker.md#units-of-work), list what changed, the previous behavior and why the change matters. For Retro, explain the mistake, the lesson and how each proposed rule would prevent a repeat. Verify the `harness` label and hand the PR to the owner for review and manual merge.

### Evidence

Concrete evidence that the change works, as a before and after. A screenshot is strongest when the change is visual and the environment can take one. Otherwise show execution: test results or console output, with the exact test that failed and now passes as pseudocode.
### Merge Danger

To call the door, imagine the change merged and deployed, then reverted and the previous version deployed again. If everything is back as it was, the door is two-way. If something stays changed, it is one-way: name what stays changed and who it affects, in plain words. Things that typically stay changed: data deleted or rewritten, a message or file people already received, and a change made by hand outside the repo. A leftover the previous version ignores, such as an unused new column, does not count. If `docs/agents/one-way-doors.md` exists, it lists this project's own.

The blast radius is what could break if the change is wrong. Name the area in one word, then the possible consequences.
