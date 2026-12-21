# {Project name}

{One sentence: what this project is.}

## Commands

- On Windows, run Bash scripts with Git Bash. Check that `bash --version` identifies an MSYS build.

- **Check:** CI runs `bash scripts/check` on development pull requests.
{Add only what can't be found by looking, such as a non-standard build or run command.}

## Working agreements

- **Every task and step** including user requests, review findings and checks must justify its cost. Choose the fastest reliable way to meet the user's goal and constraints. Weigh the risk and benefit against time, cost and complexity. Skip optional work unless it prevents a concrete failure or changes a decision enough to justify the time.
- **When work takes longer than expected**, reassess immediately. Stop redundant work and continue independent steps. If a required check dominates delivery time, explain the requirement, expected delay and cheapest compliant option early. Keep required checks intact.
- **Keep project-specific and reusable lessons in this repository.** Put approved rules for every task in `AGENTS.md` and link narrower guidance from the relevant step so both agents can find it. Ignore conflicting personal instructions. Leave personal and provider settings, instructions and memories untouched unless the user explicitly requests that scope.

## Workflow

- **When you discover your mistake caused substantial rework, put data at risk or invalidated a reported result**, start [Retro](.agents/skills/retro/SKILL.md) without waiting for a request. Skip routine corrections unless the user requests a retrospective.
- **During discussion, previews, resumption or filing**, follow [Local drafts](docs/agents/issue-tracker.md#local-drafts) before acting on feedback or publishing work.
- **Development base** for `lerejbox/project-harness` is `dev`. Start issue branches there and target PRs there with normal checks and reviews. A human invoking the release skill approves the exact remote `dev` commit for promotion to protected `main` in one PR after integration CI. Follow that skill for merging and tagging. Maintenance is optional. In other repositories use their configured development branch or the default branch.
- **Before changing checkout files:** work in your own worktree, so parallel sessions cannot overwrite each other. If `git rev-parse --path-format=absolute --git-dir --git-common-dir` prints the same path twice, you are in the shared checkout: run `git fetch origin`, create one with `git worktree add -b <branch> .claude/worktrees/<branch> origin/<base>`, where `<base>` is the development base and `<branch>` is `<issue number>-<short-slug>`, and do all further work inside it.
- **Building or fixing:** start with [Local drafts](docs/agents/issue-tracker.md#local-drafts). With no matching draft, find the live issue or capture and publish the requested work. Once the live issue is verified, follow [.agents/skills/implement/SKILL.md](.agents/skills/implement/SKILL.md).
- **Before using a running application as evidence**, verify that the endpoint serves the change under test, including uncommitted edits. Trace it to the worktree and confirm the server loaded the edits, or verify the deployed build includes them. A responding port alone proves only reachability. Reuse a verified preview or start a separate instance as needed, leaving other sessions undisturbed. If the target was wrong or uncertain, rerun the affected checks on a verified target or report them as unverified. Keep unrelated results.

## Navigation

- **Domain docs** (`GLOSSARY.md`, `docs/adr/`): before exploring the codebase, or writing `GLOSSARY.md` or an ADR, read `docs/agents/domain.md`.
- **Issue tracker** (GitHub issues): before creating, reading, editing or closing an issue, read `docs/agents/issue-tracker.md`.
