# {Project name}

{One sentence: what this project is.}

## Commands

- On Windows, run Bash scripts with Git Bash. Check that `bash --version` identifies an MSYS build.

- **Check:** `bash scripts/check` is the full check; CI runs it on each pull request.
{Add only what can't be found by looking, such as a non-standard build or run command.}

## Workflow

- **During discussion, previews, resumption or filing**, follow [Local drafts](docs/agents/issue-tracker.md#local-drafts) before acting on feedback or publishing work.
- **Before changing checkout files:** work in your own worktree, so parallel sessions cannot overwrite each other. If `git rev-parse --path-format=absolute --git-dir --git-common-dir` prints the same path twice, you are in the shared main checkout: run `git fetch origin`, create one with `git worktree add -b <branch> .claude/worktrees/<branch> origin/HEAD`, where `<branch>` is `<issue number>-<short-slug>`, and do all further work inside it.
- **Building or fixing:** start with [Local drafts](docs/agents/issue-tracker.md#local-drafts). With no matching draft, find the live issue or capture and publish the requested work. Once the live issue is verified, follow [.agents/skills/implement/SKILL.md](.agents/skills/implement/SKILL.md).

## Navigation

- **Domain docs** (`GLOSSARY.md`, `docs/adr/`): before exploring the codebase, or writing `GLOSSARY.md` or an ADR, read `docs/agents/domain.md`.
- **Issue tracker** (GitHub issues): before creating, reading, editing or closing an issue, read `docs/agents/issue-tracker.md`.
