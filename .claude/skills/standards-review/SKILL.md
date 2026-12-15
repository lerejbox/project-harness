---
name: standards-review
description: "Review changes since a fixed point against this repo's standards, the issue they serve, and security holes. Use when reviewing a branch, a pull request or work in progress, or asked to \"review since X\"."
---

Three-axis review of the diff between `HEAD` and a fixed point the user supplies:

- **Standards**: does the code conform to this repo's documented coding standards?
- **Issue**: does the code faithfully implement the originating issue?
- **Security**: does the code add an exploitable vulnerability?

The axes run as **parallel sub-agents** so they don't pollute each other's context, then this skill aggregates their findings. Start every sub-agent with a fresh context window.

## Process

### 1. Pin the fixed point

Whatever the user said is the fixed point (a commit SHA, branch name, tag, `main`, `HEAD~5`, etc.). If they didn't specify one, run `git fetch origin`, use `origin/<default branch>`, and say so.

Capture the diff command once: `git diff <fixed-point>...HEAD` (three-dot, so the comparison is against the merge-base). Also note the list of commits via `git log <fixed-point>..HEAD --oneline`, and the test history via `git log -p --cc <fixed-point>..HEAD -- <the test files in the diff>`, which shows a test changed after the commit that added it.

That diff covers committed work only. If `git status --short` shows uncommitted changes, tell the user they are excluded from this review.

Before going further, confirm the fixed point resolves (`git rev-parse <fixed-point>`) and the diff is non-empty. If either check fails, tell the user and stop.

### 2. Identify the issue

Look for the originating issue, in this order:

1. An issue the caller passed as an argument.
2. Issue references in the commit messages (`(#123)`, `Closes #45`), read as `docs/agents/issue-tracker.md` describes. When they name an issue and its sub-issues, the issue is the parent.
3. If nothing is found, ask the user which issue it is. If they say there isn't one, continue without an issue.

### 3. Identify the standards sources

Search the repo for every file that documents how code should be written. When `CODING_STANDARDS.md` or `CONTRIBUTING.md` exists, it must be on the list. When the diff changes the text in a harness file (`.github/harness-paths`), `.claude/skills/writing-for-agents/SKILL.md` is on the list for that text, with `SKILL-MECHANICS.md` beside it when a skill changed.

On top of whatever the repo documents, the Standards axis always carries the **smell baseline** below: a fixed set of Fowler code smells (_Refactoring_, ch.3) that applies even when a repo documents nothing. Two rules bind it:

- **The repo overrides.** A documented repo standard always wins; where it endorses something the baseline would flag, suppress the smell.
- **Always a judgement call.** Each smell is a labelled heuristic ("possible Feature Envy"), never a hard violation. Like any standard here, skip anything tooling already enforces.

Each smell reads *what it is* → *how to fix*; match it against the diff:

- **Mysterious Name**: a function, variable, or type whose name doesn't reveal what it does or holds. → rename it; if no honest name comes, the design's murky.
- **Duplicated Code**: the same logic shape appears in more than one hunk or file in the change. → extract the shared shape, call it from both.
- **Feature Envy**: a method that reaches into another object's data more than its own. → move the method onto the data it envies.
- **Data Clumps**: the same few fields or params keep travelling together (a type wanting to be born). → bundle them into one type, pass that.
- **Primitive Obsession**: a primitive or string standing in for a domain concept that deserves its own type. → give the concept its own small type.
- **Repeated Switches**: the same `switch`/`if`-cascade on the same type recurs across the change. → replace with polymorphism, or one map both sites share.
- **Shotgun Surgery**: one logical change forces scattered edits across many files in the diff. → gather what changes together into one module.
- **Divergent Change**: one file or module is edited for several unrelated reasons. → split so each module changes for one reason.
- **Speculative Generality**: abstraction, parameters, or hooks added for needs the issue doesn't have. → delete it; inline back until a real need shows.
- **Message Chains**: long `a.b().c().d()` navigation the caller shouldn't depend on. → hide the walk behind one method on the first object.
- **Middle Man**: a class or function that mostly just delegates onward. → cut it, call the real target direct.
- **Refused Bequest**: a subclass or implementer that ignores or overrides most of what it inherits. → drop the inheritance, use composition.

### 4. Spawn the sub-agents in parallel

Issue the sub-agent calls together (three, or two with no issue), in the foreground, and aggregate the reports they return. End every sub-agent prompt in this step and step 5 with: "Do this review yourself, with your own tools; call no skill and start no agent." A review sub-agent that starts the review again fans out without limit.

**Standards sub-agent prompt** should include:

- The full diff command, commit list and test-history command.
- The list of standards-source files you found in step 3, **plus the smell baseline from step 3, with its two rules,** pasted in full (the sub-agent has no other access to it).
- The brief: "Report, per file/hunk where relevant, (a) every documented-standard violation, citing file and rule; (b) any baseline smell, named, with the hunk quoted. Mark each hard or judgement. Under 400 words."
- When the diff changes the text in a harness file: "Search the other harness files for each instruction the diff adds; one already stated elsewhere is a finding under single source of truth."

**Issue sub-agent prompt** should include:

- The diff command and commit list.
- The issue number, or its fetched contents.
- The brief: "Report: (a) requirements the issue asked for that are missing or partial; (b) behaviour in the diff that wasn't asked for (scope creep); (c) requirements that look implemented but where the implementation looks wrong. Quote the issue line for each finding. Under 400 words."

If there is no issue, skip the Issue sub-agent and note this in the final report.

**Security sub-agent prompt** should include:

- The diff command and commit list.
- The `## Find` section of [SECURITY.md](SECURITY.md), pasted in full.

### 5. Refute each security finding

For each finding the Security sub-agent reported, start one sub-agent, all in parallel, in the foreground. Its prompt includes the diff command, the finding as reported, and the `## Refute` section of [SECURITY.md](SECURITY.md), pasted in full. Keep a finding only when its refuting sub-agent gave it a score of 8 or more out of 10 and it names an exploit scenario. With no findings, start none.

### 6. Aggregate

Present the reports under `## Standards`, `## Issue` and `## Security` headings, verbatim or lightly cleaned. Under Security, list each kept finding with its score. Keep each axis's findings in its own order. A change can pass one axis and fail another: code that follows every standard but implements the wrong thing, or code that does exactly what the issue asked but breaks the project's conventions. Reporting them separately stops one axis from masking the other.

End with a one-line summary: total findings per axis, and the worst finding _within each axis_ (if any).
