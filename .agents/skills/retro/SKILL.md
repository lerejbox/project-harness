---
name: retro
description: "Conduct a retrospective on a coding session."
disable-model-invocation: true
---

The user has asked for a **retrospective**. You are suggesting improvements to the coding agent's **environment** to improve future runs.

## Steps

1. Follow `.agents/skills/writing-for-agents/SKILL.md` for the writing style guide.

2. Read the primary sources for the session the user specifies. This may mean searching through session logs on this machine; Claude Code keeps them in `~/.claude/projects/<project path, separators as ->/*.jsonl`. If the user doesn't specify a session, default to the current one.

3. Diagnose each mistake, and each stretch of tool calls that produced nothing the final result used, in the session: what the agent did, what it should have done, and why, citing the moment. Name its main cause, and note any other:

- **Context**: what it needed was missing, hard to find or out of its reach. Fixed through Navigation, Information access, Tool economy or Skills.
- **Wording**: an instruction was ambiguous, wrong or contradicted another. Quote it and the reading the agent took. Fixed in that instruction, through Skills, Coding standards, AGENTS.md or No-ops.
- **Reasoning**: it had what it needed, clearly worded, and still got it wrong. Caught afterwards by Automated checks or Coding standards.

When the session does not show why, such as reasoning never written down or context lost to compaction, say you cannot tell. Then give your best inference, labelled as one, with the evidence for it, and ask the user whether they know more. A cannot-tell is a valid diagnosis; a cause stated without evidence is not.

4. Look for candidates for each diagnosis in these categories. Drop a candidate no diagnosis leads to.

- **Navigation**: how easy was it for the agent to find the right files? Are there hidden dependencies between files? Would a **context pointer** make it easier? _Use when_ the session took a long time to find a piece of information.
- **Automated checks**: are there automated checks that could catch errors the agent made? Linting, typing, tests, filesystem linters? Read the check command `AGENTS.md` names and `.github/workflows/` first, so a check that already exists but sits unwired or silently broken is the finding, not a reinvention. A repo where neither a pre-commit hook nor CI runs its lint, typecheck and test commands is itself a finding. _Use when_ the agent made a mistake an automated check could have caught, or the repo has no such check at all.
- **Coding standards**: should the **reviewer agent** be given a new rule to enforce? Should an existing rule be removed or clarified? A violation a machine can catch (a fixed syntactic pattern, a banned API, an import shape, a file location) becomes a check: a rule in the repo's linter, a pre-commit hook or a CI job, whichever its existing checks make cheapest. Only a judgement call becomes a rule in `CODING_STANDARDS.md`, as its opening says. _Use when_ the reviewer agent failed to catch a mistake.
- **AGENTS.md**: are there any steering instructions that should be moved to coding standards (or automated checks) instead? Use the repository's [working agreements](../../../AGENTS.md#working-agreements) to choose where the lesson belongs. Would a fresh session with a different agent find the rule from the repository alone?
- **Tool economy**: did the agent make expensive tool calls that could be streamlined? Is there any custom tooling (CLI's, MCP's) that is particularly token-inefficient? _Use when_ the agent made an expensive tool call.
- **No-ops**: look for instructions in steering files that don't modify the agent's behavior.
- **Information access**: look for opportunities to increase the agent's access to information. Teeing dev server logs, readonly access to third-party services. _Use when_ a crucial piece of information was not available to the agent.
- **Skills**: did a skill fail to trigger when it should have, or steer the agent wrong? Fix its description or its body. _Use when_ the agent improvised where a skill existed, or followed a skill into a mistake.

5. Present each diagnosis worst first. Give the [rating and reason](../../../docs/agents/issue-tracker.md#what-warrants-work) for every candidate, including report-only suggestions alongside qualifying changes. Seek approval only for qualifying changes. Require separate approval for any candidate based on an inference. Mark each candidate as **generic** when its fix belongs in what this project took from the **template** (`lerejbox/project-harness`: its skills, checks, guides or issue templates) and does not depend on this project's code, domain or setup. Otherwise mark it **project**.

6. File each accepted candidate as an issue in this repo, as `docs/agents/issue-tracker.md` describes: a harness issue when its fix changes a harness file. Then, unless `git remote get-url origin` names the template, ask the user about each accepted generic one: "Post this as an issue on the official harness, `lerejbox/project-harness`, to help improve it?" On a yes, post it there with the problem, the fix and the local issue's link, leaving out this project's names, code and data.
