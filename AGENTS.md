# {Project name}

{One sentence: what this project is.}

## Commands

- On Windows, run Bash scripts with Git Bash. Check that `bash --version` identifies an MSYS build.

- **Check:** `bash scripts/check` is the full check; CI runs it on each pull request.
{Add only what can't be found by looking, such as a non-standard build or run command.}

## Working agreements

- **Every task and step** including user requests, review findings and checks must justify its cost. Choose the fastest reliable way to meet the user's goal and constraints. Weigh the risk and benefit against time, cost and complexity. Skip optional work unless it prevents a concrete failure or changes a decision enough to justify the time.
- **When work takes longer than expected**, reassess immediately. Stop redundant work and continue independent steps. If a required check dominates delivery time, explain the requirement, expected delay and cheapest compliant option early. Keep required checks intact.
- **Durable lessons** belong in the repository so they follow the project across agents. Route reusable lessons through Project Harness and keep project-specific decisions in the affected project. Change personal or provider settings only when the user explicitly requests that scope.

## Workflow

- **A problem or change:** once the user describes one, find or create its issue.
- **Before changing any file:** work in your own worktree, so parallel sessions cannot overwrite each other. If `git rev-parse --path-format=absolute --git-dir --git-common-dir` prints the same path twice, you are in the shared main checkout: run `git fetch origin`, create one with `git worktree add -b <branch> .claude/worktrees/<branch> origin/HEAD`, where `<branch>` is `<issue number>-<short-slug>`, and do all further work inside it.
- **Building or fixing:** when the user asks you to, read and follow [.agents/skills/implement/SKILL.md](.agents/skills/implement/SKILL.md).

## Navigation

- **Domain docs** (`GLOSSARY.md`, `docs/adr/`): before exploring the codebase, or writing `GLOSSARY.md` or an ADR, read `docs/agents/domain.md`.
- **Issue tracker** (GitHub issues): before creating, reading, editing or closing an issue, read `docs/agents/issue-tracker.md`.
