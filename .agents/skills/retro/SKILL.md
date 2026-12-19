---
name: retro
description: "Run when the user requests a retrospective or when your mistake caused substantial rework, put data at risk or invalidated a reported result. Skip routine corrections unless requested."
---

Propose ways to prevent the mistake from recurring. For a retrospective you initiate, focus on that mistake and resume the original task after reporting. A user can request a session review even without a known mistake.

## Steps

1. Follow `.agents/skills/writing-for-agents/SKILL.md` for the writing style guide.

2. Use the current conversation and tool results unless the user specifies another session. For another session, read its primary records. Claude Code stores logs under `~/.claude/projects/` and Codex under `~/.codex/sessions/` by default. Identify gaps in the evidence.

3. For a user request, review each mistake and each stretch of unused work in scope. For an automatic review, trace just the triggering mistake. Cite the moment, explain what happened and what should have happened, and identify the main and contributing causes.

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

5. Present each diagnosis worst first. Give the [rating and reason](../../../docs/agents/issue-tracker.md#what-warrants-work) for every candidate, including rejected ones. Keep report-only suggestions advisory. Seek approval to file only qualifying changes. Require separate approval for each qualifying change based on an inference. Mark each candidate as **generic** when its fix belongs in what this project took from the **template** (`lerejbox/project-harness`: its skills, checks, guides or issue templates) and does not depend on this project's code, domain or setup. Otherwise mark it **project**.

6. After approval, follow [the issue guide](../../../docs/agents/issue-tracker.md) to file the accepted candidate in this repository. Wait for an implementation request before changing the project.

7. Unless `git remote get-url origin` names the template itself, ask for explicit consent to share each accepted generic improvement upstream with `lerejbox/project-harness`. Show the proposed issue first. Include the problem and fix, omitting local links, project names, code and data. Publish only the approved text.
