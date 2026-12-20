# Project Harness

## Purpose

Project Harness gives AI coding agents clear boundaries and a workflow to follow. You can delegate work with more confidence because tests and independent reviews help catch common pitfalls of vibe coding, like an agent building the wrong thing or breaking a feature that already works.

For example, suppose you ask Codex to add a CSV export that includes only the rows you selected. If you switch to Claude Code midway, it can read the issue, pick up the branch and check that the export leaves out unselected rows.

<a id="onboarding"></a>

## Quick Start

1. [Create an empty GitHub repository](https://github.com/new) and clone it.
2. Open the cloned folder in Bash and run the command below.

> Coming with the MVP. `vX.Y.Z` is a placeholder until release.

```bash
tag=vX.Y.Z
installer=$(mktemp) &&
  curl -fsSL "https://raw.githubusercontent.com/lerejbox/project-harness/$tag/scripts/setup" -o "$installer" &&
  bash "$installer" --release "$tag"
```

Select **harness setup** and follow the wizard.

## Supported Agent Harnesses

- [Codex](https://github.com/openai/codex)
- [Claude Code](https://claude.com/claude-code)

## Flow Diagram

Here’s how a change moves through a project set up with the wizard.

```mermaid
flowchart TD
    plan(["Discuss what to build with your agent<br/>Optional · Grill the plan"])
    plan --> draft["Agent drafts a local issue"]
    draft -->|You ask to build| issue["Find or create a GitHub issue"]
    issue --> branch

    subgraph implement["Implement skill"]
        branch["Read the issue<br/>Branch from dev"]
        branch --> tdd["Test-driven development (TDD)<br/>Show what fails, then make the test pass"]

        subgraph review["Independent AI review · One pass"]
            requirements["Issue<br/>Meets your requirements?"]
            standards["Standards<br/>Follows project rules?"]
            bugs["Bugs<br/>What could break?"]
            security["Security<br/>What could be exposed?"]
            requirements ~~~ bugs
            standards ~~~ security
        end

        tdd --> review --> fixes["Fix and retest once if needed"]
        fixes -->|Ready| pr["Open a PR to dev"]
        pr --> ci{"GitHub checks"}
        pr -->|Conflict| resolve["Agent resolves the conflict"]
        resolve -->|Fresh checks pass| manual
        ci -->|Pass · Two-way door| auto["Auto-merge to dev"]
        ci -->|Pass · One-way door or harness edit| manual["You review and merge to dev"]
    end

    fixes -->|Blocked| pause["Discuss how to proceed with your agent"]
    resolve -->|Blocked| pause
    ci -->|Fail| pause

    auto --> release["One PR from dev to main<br/>Optional · /release"]
    manual --> release
    release --> batch{"Integration CI"}
    batch -->|Pass| main(["You merge into main"])
    batch -->|Fail| pause

    classDef owner fill:#e0edff,stroke:#4275b4,color:#153760
    classDef blocked fill:#fff1d6,stroke:#b7791f,color:#683c0a
    class plan,manual,main owner
    class pause blocked
```

**Auto-merge** is on by default for reversible application changes from the same repository. If another PR merges first, yours can still merge without rebasing or rerunning CI. A conflict resolution changes the code, so you review it after fresh checks. Merges in the official Project Harness repository stay manual.

## Features

| Feature | What you get |
| --- | --- |
| Issue tracking | Your agent captures ideas as you talk and files GitHub issues when you approve the work. |
| AI reviews | Reviewers check requirements, coding standards, bugs and security.                                         |
| Automated checks | Project Harness detects Python and TypeScript and sets up the checks you enable, from formatting to tests. |
| Auto-merge | A two-way door means reverting fully undoes the change. Lasting effects or a project rule make it a one-way door and require your approval. |
| Releases | CI tests the batch before you merge. Optionally, run `/release` to summarize it and resume after merging to tag the release. |
| Git safeguards | Block direct pushes to `main` in the setup clone. Requires GitHub branch protection.                        |
| Project memory | After a mistake, /retro can suggest a rule for you to approve and keep in this project.                     |
| Planning and maintenance | Enable Grill to work through a plan or `/maintain` to check the whole repo for conflicting instructions, stale docs and tests, duplicate logic and unused code. It reports findings and files issues by default. It records evidence before proposing removals and makes changes only when you ask. |
| Updates | Review official updates before applying them. Your project settings, instructions and decisions stay yours. |

## Editing Harness Files with your Agent

| Agent access after installation | Files |
| --- | --- |
| Can edit with your approval | Project instructions (`AGENTS.md`), coding standards (`CODING_STANDARDS.md`), project docs and skills you create |
| 🔒 Locked | Everything in `.harness/`, bundled skills such as `implement` and `retro`, and the hooks and GitHub workflows installed by Project Harness |
