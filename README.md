# Project Harness

## Purpose

Project Harness gives AI coding agents clear boundaries and a workflow to follow. You can delegate work with more confidence because tests and independent reviews help catch common pitfalls of vibe coding, like an agent building the wrong thing or breaking a feature that already works.

For example, suppose you ask Codex to add a CSV export that includes only the rows you selected. If you switch to Claude Code midway, it can read the issue, pick up the branch and check that the export leaves out unselected rows.

<a id="onboarding"></a>

## Quick Start

1. [Create an empty GitHub repository](https://github.com/new) and clone it.
2. Open the cloned folder in Bash and run the command below.

```bash
tag=$(git ls-remote --refs --tags --sort=-v:refname https://github.com/lerejbox/project-harness.git |
  awk -F/ '$3 ~ /^v[0-9]+\.[0-9]+\.[0-9]+$/ && $3 != "v0.1.0" {print $3; exit}')
[ -n "$tag" ] || echo "No compatible Project Harness release found."
[ -n "$tag" ] &&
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
        ci -->|Pass · Two-way application change| auto["Auto-merge to dev"]
        ci -->|Pass · One-way door or harness edit| manual["You review and merge to dev"]
    end

    fixes -->|Blocked| pause["Discuss how to proceed with your agent"]
    resolve -->|Blocked| pause
    ci -->|Fail| pause

    auto --> release["You run /release and confirm the version"]
    manual --> release
    release --> notes["One PR from dev to main<br/>with patch notes"]
    notes --> batch{"Integration CI"}
    batch -->|Pass| main(["Auto-merge to main and tag the release"])
    batch -->|Fail| pause

    classDef owner fill:#e0edff,stroke:#4275b4,color:#153760
    classDef blocked fill:#fff1d6,stroke:#b7791f,color:#683c0a
    class plan,manual,release owner
    class pause blocked
```

**In your project**, reversible application changes from the same repository auto-merge into `dev` by default after review and checks. Turning off Auto-merge affects only development PRs. If another PR merges first, yours can still merge without rebasing or rerunning CI. You review conflict resolutions after fresh checks.

**In the official Project Harness repository**, every development PR gets the `harness` label, even a README edit. The owner reviews and merges each one.

## Features

| Feature | What you get |
| --- | --- |
| Issue tracking | Your agent captures ideas as you talk and files GitHub issues when you approve the work. |
| AI reviews | Reviewers check requirements, coding standards, bugs and security.                                         |
| Automated checks | Project Harness detects Python and TypeScript and sets up the checks you enable, from formatting to tests. |
| Auto-merge | A two-way door means reverting fully undoes the change. Lasting effects or a project rule make it a one-way door and require your approval. |
| Releases | `/release` approves the current GitHub `dev` commit, including harness edits and one-way doors. Confirm the suggested version or supply your own. After integration CI passes, the agent attempts to merge that commit into `main` even if Auto-merge is off. If automation is blocked, use **Create a merge commit** after meeting repository requirements. Failed CI pauses the release. If `dev` changes, run `/release` again. The tag includes the patch notes. |
| Git safeguards | Block direct pushes to `main` in the setup clone. Requires GitHub branch protection.                        |
| Project memory | After a mistake, /retro can suggest a rule for you to approve and keep in this project.                     |
| Planning and maintenance | Enable Grill to work through a plan or `/maintain` to check the whole repo for conflicting instructions, stale docs and tests, duplicate logic and unused code. It reports findings and files issues by default. It records evidence before proposing removals and makes changes only when you ask. |
| Updates | Review official updates before applying them. Your project settings, instructions and decisions stay yours. |

## Editing Harness Files with your Agent

| Agent access after installation | Files |
| --- | --- |
| Can edit with your approval | Project instructions (`AGENTS.md`), coding standards (`CODING_STANDARDS.md`), project memory (`MEMORY.md` or `docs/memory/`) and skills you create |
| 🔒 Locked | Everything in `.harness/`, bundled skills such as `implement` and `retro`, and the hooks and GitHub workflows installed by Project Harness |

Both kinds of changes get a separate `harness` PR for you to review and merge. Only the updater changes locked files. When a change comes from `/retro`, the PR explains what went wrong, what the agent learned and how the new rule would help.
