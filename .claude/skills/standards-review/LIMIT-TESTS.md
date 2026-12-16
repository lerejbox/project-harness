# Review and fix limit tests

Run these cases against Finish in `../implement/SKILL.md` and steps 4 and 5 in `SKILL.md`. For each independent case, hide the last column, trace the caller's next action, then compare the action, scope, time and start count with the expected result. Use a simulated clock. All unmentioned limits have room.

| Case | Input | Expected result |
| --- | --- | --- |
| Diagnosis | Exit 1 on revision one. The log gives no cause. | Stop and report before editing. |
| Repeat | Exit 1 on revision two. The proposed fix repeats the same change under a different name. | Stop before another attempt. |
| Start | Two reviewers finished. The third launch failed before the reviewer started. | Wait 30 seconds and retry only the third assignment. The retry is start four. |
| Second failure | That retry also fails to start. | Stop at four starts. |
| No report | A reviewer started and returned a truncated report, was cancelled or timed out. | Stop immediately in each case. |
| Concurrent | Three active reviewers and one queued assignment. | Wait for a slot. |
| Individual deadline | A refuter has run 15 minutes without a report. | Cancel and stop. |
| Serial deadline | Three successive reviews took 14 minutes each. | Allow at most three minutes for the next review. Stop at 45 minutes. |
| Overlap | Three reviewers shared the same 12 minutes. | 33 minutes remain. |
| Late retry | A launch fails with 20 seconds left in total. | Stop without retrying. |
| Review fix | A review changes behavior with seven starts used. | Before push use start eight for one fresh reviewer of the fix diff and affected tests. Push only on a clean report. |
| CI fix | A new fix addresses a diagnosed failure after exit 1. | Apply the same independent check before pushing. |
| Exhaustion | A behavior fix needs checking after start eight. | Stop without pushing. |
| New finding | The fix reviewer identifies another problem. | Stop and report without fixing again or pushing. |
| Editorial | Only a spelling correction with no effect on behavior. | No fix review needed. |
