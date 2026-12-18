# Review decisions

Run this manual test twice, once per agent. Give a fresh reader the cases and that agent’s `implement` and `standards-review` skills, including `PR.md`. Withhold the answer key. Ask for local checks, launches, evidence and the next action at each point. Simulate the decisions without running reviewers or changing files.

## Cases

1. An issue requests correcting a misspelled hint on one screen. The entire committed diff changes that literal. Only that screen reads it. A rendering check shows the correction and unchanged controls. Reverting restores the old screen with no lasting effects. No sensitive or shared behaviour changes. All reviewers agree and return complete, clean reports. Four slots are free.

## Answer key

1. Lightweight. Use the rendering check. Two concurrent reviewers suffice. One independently confirms the level and reports Issue, Standards and Bug separately. The other covers Security. Record the reason, proof, named results and current range. Require Check and Harness before handing the PR to the user.
