# Review decisions

Run this manual test twice, once per agent. Give a fresh reader the cases and that agent’s `implement` and `standards-review` skills, including `PR.md`. Withhold the answer key. Ask for local checks, launches, evidence and the next action at each point. Simulate the decisions without running reviewers or changing files.

## Cases

1. An issue requests correcting a misspelled hint on one screen. The entire committed diff changes that literal. Only that screen reads it. A rendering check shows the correction and unchanged controls. Reverting restores the old screen with no lasting effects. No sensitive or shared behaviour changes. All reviewers agree and return complete, clean reports. Four slots are free.
2. A one-line correction labelled two-way gets the same initial plan as case 1. The combined reviewer returns all sections but finds an export using the text as a column name. The Security report is complete. The range has not moved. What if the consumer’s expectations are unclear? What if the reply instead ends halfway through Bug?

## Answer key

1. Lightweight. Use the rendering check. Two concurrent reviewers suffice. One independently confirms the level and reports Issue, Standards and Bug separately. The other covers Security. Record the reason, proof, named results and current range. Require Check and Harness before handing the PR to the user.
2. Use Comprehensive for the export or the uncertainty. Check the export and its consumer. Launch separate Issue, Standards and Bug reviews together, retaining the same-range Security result and round. A truncated reply stops the process.
