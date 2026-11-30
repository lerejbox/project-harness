---
name: retro
description: "Conduct a retrospective on a coding session."
disable-model-invocation: true
---

The user has asked for a **retrospective**. You are suggesting improvements to the coding agent's **environment** to improve future runs.

## Steps

1. Call the Skill tool with `writing-for-agents` for the writing style guide.

2. Read the primary sources for the session the user specifies. This may mean searching through session logs on this machine. If the user doesn't specify a session, default to the current one.

3. Diagnose each mistake, and each stretch of tool calls that produced nothing the final result used, in the session: what the agent did, what it should have done, and why, citing the moment. Name its main cause, and note any other:

- **Context**: what it needed was missing, hard to find or out of its reach. Fixed through Navigation, Information access, Tool economy or Skills.
- **Wording**: an instruction was ambiguous, wrong or contradicted another. Quote it and the reading the agent took. Fixed in that instruction, through Skills, Coding standards, AGENTS.md or No-ops.
- **Reasoning**: it had what it needed, clearly worded, and still got it wrong. Caught afterwards by Automated checks or Coding standards.

When the session does not show why, such as reasoning never written down or context lost to compaction, say you cannot tell. Then give your best inference, labelled as one, with the evidence for it, and ask the user whether they know more. A cannot-tell is a valid diagnosis; a cause stated without evidence is not.

4. Look for candidates for each diagnosis in these categories. Drop a candidate no diagnosis leads to.

- **Navigation**: how easy was it for the agent to find the right files? Are there hidden dependencies between files? Would a **navigation pointer** make it easier? _Use when_ the session took a long time to find a piece of information.
- **Automated checks**: are there automated checks that could catch errors the agent made? Linting, typing, tests, filesystem linters? Read `scripts/check` and `.github/workflows/` first, so a check that already exists but sits unwired or silently broken is the finding, not a reinvention. A repo with no **guardrail** (no pre-commit hook and no CI job running its lint/typecheck/test command) is itself a finding: an un-linted repo is a standing missed opportunity, not a neutral default. _Use when_ the agent made a mistake an automated check could have caught, or the repo has no guardrail at all.
- **Coding standards**: should the **reviewer agent** be given a new rule to enforce? Should an existing rule be removed or clarified? Classify the violation first: a **mechanical** one (a fixed syntactic pattern, a banned API, an import shape, a file-location rule) gets a deterministic check, full stop: a custom rule in the repo's own linter, a new pre-commit hook, or a new CI job, whichever the repo's language and existing guardrail make cheapest. Default to building the check over writing the rule. Reserve `CODING_STANDARDS.md` for genuine **judgement calls** (cross-file consistency, "matches the surrounding style," anything no guardrail could ever substitute for). _Use when_ the reviewer agent failed to catch a mistake.
- **AGENTS.md**: are there any steering instructions that should be moved to coding standards (or automated checks) instead? _Use when_ the AGENTS.md file is particularly large - in the repo OR the user's global scope.
- **Tool economy**: did the agent make expensive tool calls that could be streamlined? Is there any custom tooling (CLI's, MCP's) that is particularly token-inefficient? _Use when_ the agent made an expensive tool call.
- **No-ops**: look for instructions in steering files that don't modify the agent's behavior. _Use when_ the steering files are large and unwieldy.
- **Information access**: look for opportunities to increase the agent's access to information. Teeing dev server logs, readonly access to third-party services. _Use when_ a crucial piece of information was not available to the agent.
- **Skills**: did a skill fail to trigger when it should have, or steer the agent wrong? Fix its description or its body. _Use when_ the agent improvised where a skill existed, or followed a skill into a mistake.

5. Present each diagnosis to the user, worst first, followed by its candidates, or by why no change is worth it. Label a candidate that rests on an inference as such, and file it only when the user approves it on its own, not as part of accepting the rest. Mark each candidate as **generic** when its fix belongs in what this project took from the **template** (`lerejbox/project-harness`: its skills, checks, guides or issue templates) and does not depend on this project's code, domain or setup; otherwise **project**.

6. File each accepted candidate as an issue in this repo, as `docs/agents/issue-tracker.md` describes: a harness issue when its fix changes a harness file. Then, unless `git remote get-url origin` names the template, ask the user about each accepted generic one: "Post this as an issue on the official harness, `lerejbox/project-harness`, to help improve it?" On a yes, post it there with the problem, the fix and the local issue's link, leaving out this project's names, code and data.

## Reference

### Implementation vs Review

Remember that all work goes through two stages: implementation and review. The implementation agent has the most **context pressure**. They are responsible for exploration, writing code, and debugging failures.

The review agent has the least context pressure - it receives a diff, so no exploration needed. It often does not need to write code or debug.

This means that the review agent should be responsible for imposing coding standards, not the implementation agent.

### Files

You have access to several files in the repo:

- `CLAUDE.md`/`AGENTS.md`: these files are pushed to the context window of any agent working in this repo. They should be used incredibly sparingly, usually only for **navigation pointers** to other files.
- `CODING_STANDARDS.md`: this file is read during review, not implementation. Add **navigation pointers** to docs folders if the standards file gets more than 1,000 lines long.
- Docs: use docs as references files, pointed to by other files. Look for existing docs before writing new ones.
- Skills: use skills for docs (since their description goes into the agent's context window), or for user-invoked commands. Follow the advice in the `writing-for-agents` skill.
