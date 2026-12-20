---
name: maintain
description: "Look over the whole codebase for decay that per-change review cannot see, settle what you can, and bring the user only what needs them."
disable-model-invocation: true
---

# Maintain

`standards-review` and `scripts/bug-review` check each change. This pass looks for what builds up between changes: shallow modules, docs and instructions that disagree, code that duplicates or contradicts itself, untidy issues, leftovers and gaps a new reader would fall into. It runs by hand or on a schedule.

**Report-only by default.** Stop after filing the issues selected in step 3. Close, reopen, split or remove anything only when the user has said to settle (for example, the scheduled prompt says "settle").

## 1. Scope

- **Since the last run.** Find the newest issue whose body ends with "Found by the maintenance pass." and look at what changed since its date. With none, this is the first run: cover the whole repo, taking the last 90 days for hot spots.
- **Weight toward hot spots.** List the files changed most in that range (`git log --since=<date> --name-only --format= | sort | uniq -c | sort -rn | head -20`) and look there first. If the user named an area, take that instead.
- **Cover the whole repo** for Drift, Duplication, Harness text and Leftovers. Hot spots or a named area set only the order.

## 2. Look for findings

Run each area in a sub-agent with a fresh context window, so one area's reading does not crowd out the next.

### Architecture

Read `docs/agents/codebase-design.md` for the vocabulary (**module**, **interface**, **depth**, **seam**, **adapter**, **leverage**, **locality**) and use those terms exactly. Walk the hot spots and note friction:

- Understanding one concept means bouncing between many small modules.
- A module's interface is nearly as complex as its implementation.
- Pure functions were extracted for testability, but the bugs hide in how they are called (no **locality**).
- Modules leak across their seams.
- Code is untested, or hard to test through its current interface.

Apply the **deletion test** to anything that looks shallow. Label each candidate `Strong`, `Worth exploring` or `Speculative`; file only the first two. A candidate that contradicts an ADR is filed only when the friction is real enough to reopen the ADR, and says so. See [DEEPENING.md](DEEPENING.md) for how each kind of dependency is tested across the new seam.

A deepening changes structure, not behaviour: its issue's to-dos name what callers and users must still see, and its body carries a Mermaid before/after diagram.

### Drift

Read `AGENTS.md`, `CLAUDE.md`, the README, skills, docs `AGENTS.md` points to, ADRs, then remaining docs. Check every claim (command, path, link, name, rule, "X does Y") against config, files, code and every other doc covering the same case. Verify every link and path in every doc. Run `bash scripts/check --links-only` for local Markdown links and headings. Check anything it skips or misses directly.

Comments, docstrings and tests make claims too. Flag conflicting actions for the same case, comments that contradict code and tests that cannot fail or check removed behaviour.

Use commits and issues to decide which side is wrong. An intentional change can leave a doc stale. Code that ignores a recorded decision may be a bug. List outside claims you cannot verify as unverified.

### Duplication

Look for one job done in several places. Search for logic or values with the same shape and for paths or modules doing the job differently. Use the repo's duplicate detector if available, otherwise search for distinctive names and lines. Where copies agree, propose one shared home. Where they disagree, use Drift to establish intent.

### Harness text

Follow `.agents/skills/writing-for-agents/SKILL.md`, then apply its Precision and Pruning rules across every harness file (`.github/harness-paths`).

### Issue hygiene

Only when authorized to settle in step 3 may you change existing issues. To assess completion, verify each task against the delivered work, regardless of checkbox state. If delivery of any task is uncertain, report the missing evidence and leave the entire issue unchanged, including its checkboxes. Apply the following steps only after resolving that uncertainty.

- **Verified tasks**. Even on closed issues, record proof in each completed task's Details and tick it. Keep delivered issues closed.
- **Closed as completed**. Reopen only when evidence proves work is unfinished. Comment first with what remains and the evidence.
- **Open issues, including parents**. Close as completed only when all the issue's own tasks are verified, all sub-issues are closed as completed and any required PR has merged into dev. Comment first with links to the evidence.
- **Duplicates**: close the newer one, linking the other.
- **Several problems in one issue**: split it.
- **Plan buried in comments**: fold the current plan into the body.
- **Thin or off template** (no to-dos, no Not included): fill in what you can find out.
- **Stale** (untouched for 90 days): list it in the summary for the user to decide.
- **Labels nothing in the repo describes**: report them.

### Leftovers

Look for anything with no current reason to exist:

- Unreachable code or code never called, imported or loaded. Unused exports, dependencies, files, scripts, config and environment variables.
- Legacy and compatibility paths, fallbacks, shims and flags kept just in case.
- Hidden failures (`|| true`, `2>/dev/null`, empty catches), TODOs and FIXMEs without a linked issue, one-off scripts already run, debug output and commented-out code.

Before proposing removal:

1. Trace every reference: calls, imports, the name as a string, entry points (manifests, CLI, build and test config), CI, scripts and docs.
2. Trace which configurations, environments and error paths reach the code. Check what can enable or disable each flag and trigger each fallback.
3. Read why it was added (`git log -S <name>`, the commit and the issue). Propose removal only when that reason is gone.
4. If history leaves outside use possible (stored data, an installed copy, another service), ask the user.
5. Record the evidence in the issue.

For removals authorized under step 3, put each removal in its own commit.

### Cold-start test

Give a sub-agent with a fresh context window only the repo and these questions, and ask for each answer, the files it opened and where it hesitated:

- How do I build or fix something here, and what checks will run?
- Where would I change *(the behaviour from a recently merged pull request)*? Score the answer against the files that pull request changed.
- What is being worked on now, and what is blocked?
- Which sentences or names could you read two ways? Give both readings for each.

A wrong answer, an unnecessary detour, a guess or a sentence or name with two readings is a finding.

## 3. Act on each finding

Apply [what warrants work](../../../docs/agents/issue-tracker.md#what-warrants-work) to each finding and proposed to-do. For those that qualify, take what **misleads** first, then what is **missing**, then what is **heavy**. Keep the architecture exclusions in step 2. Settle at most 5 per run, worst first.

- **It needs the user** when it is a one-way door, it changes what users see, removed code might have users outside the repo, or two places (docs, code or both) disagree with no clear right side. File the issue with the question, as `docs/agents/issue-tracker.md` describes for a decision.
- **Otherwise it is yours.** File the issue. When settling is on, build it: one finding at a time, each in a fresh sub-agent that follows `.agents/skills/implement/SKILL.md` on its own branch and pull request. For an architecture candidate, follow [DESIGN-IT-TWICE.md](DESIGN-IT-TWICE.md) first. A candidate whose files overlap an open pull request from this pass waits for the next run.

End every issue body with "Found by the maintenance pass."

## 4. Summary

Tell the user in plain words what was filed, what was settled, what waits on them, and any issue assigned to them that has had no answer for 7 days. If nothing was worth doing, say so: an empty pass is a valid result.
