# project-harness

A GitHub template for taking a change from an issue to a tested, reviewed pull request. [See what you get](#why-use-this-harness) on `main`.

## Onboarding

Use Bash with Git and curl ([Git for Windows](https://git-scm.com/download/win)), [GitHub CLI](https://cli.github.com/) 2.94+ signed in with `gh auth login`, and [Gitleaks](https://github.com/gitleaks/gitleaks) for the commit hook. Add [uv](https://docs.astral.sh/uv/getting-started/installation/) for Python, [Node.js](https://nodejs.org/) with npm for TypeScript and [jq](https://jqlang.org/download/) for adoption.

For the review workflow, install [Codex CLI](https://github.com/openai/codex) or [Claude Code](https://claude.com/claude-code) 2.1.333+. Claude Code review also uses Perl with `version` and `JSON::PP`. Setup on `main` checks Claude Code first if installed, even alongside Codex. Other agents can read `AGENTS.md`. The bundled skills live under `.claude/skills/` and the command hook and edit prompts apply only to Claude Code.

Run this in the parent folder for a new project or inside an existing GitHub repository.

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/lerejbox/project-harness/v0.1.0/scripts/setup)
```

**What the tag pins.** This runs the [v0.1.0 installer](https://github.com/lerejbox/project-harness/blob/v0.1.0/scripts/setup). It takes template files from `main` by default and skips the agent prerequisite check and Dependabot question. Once installed, use `bash scripts/setup --help` to see the local options. Rerun `bash scripts/setup` to change settings and review any file changes before committing. Repository settings can take effect immediately.

Avoid `/init` here. It can rewrite `AGENTS.md` in Codex or create a `CLAUDE.md` that takes precedence over the shared instructions in Claude Code.

### From scratch

Choose a repository name and visibility, project name and description, language, automatic merging, [one-way doors](#advanced-configuration) and required checks. Enter accepts the displayed default. Setup creates the repository, fills in `AGENTS.md`, enables the hooks, creates labels, commits and pushes.

For new projects, setup wires these tools into `scripts/check` and CI and adds the formatter to the commit hook.

| Language | Formatter | Linter | Type checker | Tests |
| --- | --- | --- | --- | --- |
| Python (uv) | Ruff | Ruff | basedpyright | pytest |
| TypeScript (npm) | Prettier | ESLint | tsc | Vitest |

For another language, add the tools under "Project checks" in `scripts/check` and install them in [Check](.github/workflows/check.yml).

### An existing project

Start with a clean working tree on the branch you want to adopt into and a GitHub `origin`. Setup checks for conflicting paths and creates an `adopt-harness` branch. It merges `.claude/settings.json`, `.gitignore` and `.gitattributes`, copies the harness files and commits any LF normalization separately.

Check which npm scripts and uv tools setup detected. It can miss ESLint even when a configuration file exists.

- **v0.1.0 installer** verifies before offering to push and open a pull request. If verification fails, check the local branch before expecting a pull request.
- **Setup on `main`** offers to push and open the pull request first, then verifies. Fix any failures on `adopt-harness` before merging.

**Optional agent prompt**

> Finish adopting project-harness. If setup stopped on a path conflict, show me how to preserve both versions before proceeding. Move any instructions from a conflicting `CLAUDE.md` into `AGENTS.md` or the relevant guide and remove the conflict. Add missing formatter, lint, type and test commands under "Project checks" in `scripts/check`, install their dependencies in CI and protect their settings. Keep unrelated changes separate.

Review the merged files and run `bash scripts/setup --verify` to check the installation and run `scripts/check`. After adoption, rerun setup on the updated default branch to request required checks and inspect the resulting ruleset on GitHub.

## Project workflow

```mermaid
flowchart TD
    A[Describe a problem] -.->|optional| G[grill the plan]
    A --> I[Find or open an issue]
    G --> I
    I --> W[Create a worktree and branch]
    W --> IM[implement with failing tests first]
    IM --> SR[standards-review]
    SR --> S[Standards and issue coverage]
    SR --> F[Independent security review]
    F --> R[Challenge each finding]
    IM --> B[Bug review with the session agent]
    S --> P[Collect reports and fix agreed issues]
    R --> P
    B --> P
    P --> PR[Open a pull request]
    PR --> C[Check and Harness]
    C -->|passed| M{Merge}
    C -->|startup failure| X[Stop and report]
    M -->|default| U[You merge]
    M -.->|enabled and eligible| AM[Auto-merge]
```

[implement](.claude/skills/implement/SKILL.md) can divide independent sub-issues among agents. It requires both review reports before opening the pull request. File pre-existing bugs as separate issues.

- [standards-review](.claude/skills/standards-review/SKILL.md) assigns separate reviewers to standards, issue coverage and security. Its [security brief](.claude/skills/standards-review/SECURITY.md) adapts Anthropic's review. A fresh reviewer tries to refute each finding. Only findings with a concrete exploit scenario and a refuter score of at least 8/10 survive.
- [scripts/bug-review](scripts/bug-review) runs a bounded, headless review with the session's agent. Claude Code uses its built-in `/code-review` and Codex uses a fresh read-only `codex exec`. [REVIEW.md](REVIEW.md) scopes both.

Reviewers work directly and start no others. Run at most three reviewers at once, including bug review and refuters. When parallel work is unavailable, run them one at a time, starting with bug review.

Start with a resolvable base and a nonempty committed diff. Stop if either is missing, the provider is unknown, a fresh context is unavailable, a reviewer fails or a report is missing, incomplete, malformed or truncated. Cancel outstanding reviews where possible and identify the affected review or finding and the reason.

After each push, [wait-for-checks](scripts/wait-for-checks) waits up to **20 minutes**. Stop and report a failed or uncertain start, a repeated failure without a new diagnosis, or a third distinct failed revision on the pull request. Reruns of one commit count once. Only fix confirmed failures traced to this change. Stop and report cancellations, unresolved results and timeouts. On exit 3 or an unverifiable failure count or cause, stop and report failures, attempted fixes and remaining unknowns.

## Why use this harness

### Core

| Capability | What you get on `main` |
| --- | --- |
| Agent instructions | [AGENTS.md](AGENTS.md) gives sessions a shared workflow. [writing-for-agents](.claude/skills/writing-for-agents/SKILL.md) guides harness edits. |
| Project knowledge | A [glossary or glossary map](docs/agents/GLOSSARY-FORMAT.md) keeps terms consistent. Decision records preserve the reasons behind hard-to-reverse choices. |
| Implementation workflow | Each issue has checkable outcomes and an isolated branch and worktree. |
| Test-driven development | The agent commits a failing test based on the requirement before implementing it. Bug fixes start with a reproducer. |
| Code review | Reviewers check [coding standards](CODING_STANDARDS.md), 12 code smells, test history and missing, incorrect or unrequested work. |
| Bug detection | A separate review looks beyond the issue for correctness, security, data loss and costly performance bugs. |
| Security review | A second opinion filters out security findings that fail independent scrutiny. |
| Code quality checks | [Language tools](#from-scratch) catch formatting, lint and type errors. |
| Automated testing | Check runs the project's configured tests on pull requests. |
| Security scanning | CI runs Gitleaks over the commits a pull request adds, even if a later commit removes a secret. Semgrep flags new findings against the merge base using `p/default` and `p/github-actions`. |
| Loop limits | [Review and retry limits](#project-workflow) stop recursive reviews and repeated fixes without a diagnosis. |
| Continuous integration | CI repeats [scripts/check](scripts/check) and requires scanners and link checks that local runs can skip when tools are missing. |
| Harness protection | Harness checks that [protected files](.github/harness-paths) change in separate pull requests. Check the [startup warning](#advanced-configuration) before relying on it. |
| Merge risk classification | The agent explains whether reverting would undo the change. This is a judgment recorded in the pull request. |

### Optional

| Capability | What you get | When it applies |
| --- | --- | --- |
| [grill](.claude/skills/grill/SKILL.md) | Resolve open design questions in rounds with a recommendation for each. | On request |
| [retro](.claude/skills/retro/SKILL.md) | Turn session failures into issues for harness fixes. | On request |
| [maintain](.claude/skills/maintain/SKILL.md) | Find stale docs, dead code and other problems missed in individual changes. | On request |
| Pre-commit checks | Catch staged secrets, conflict markers and whitespace errors. `.gitignore` excludes common key and environment files. | Setup enables hooks per clone. In another clone run `git config core.hooksPath .githooks`. |
| Agent guardrails | Block commands such as force pushes, merges, discarding work and bypassing hooks. | Claude Code hook |
| Protected file permissions | Ask before editing harness files. | Claude Code edit rules |
| Dependabot | Get vulnerability alerts and security update pull requests where fixes are available. | [Setup choice on main](#advanced-configuration) |
| Required checks | Require Check and Harness before merging and block direct pushes to the default branch. | Defaults to yes where GitHub rulesets are available. |
| Automatic merging | Merge eligible two-way doors after Check passes. Harness changes wait for you. | Off by default |

## Advanced configuration

**Check Harness startup first.** On this public repository, [#49](https://github.com/lerejbox/project-harness/issues/49) can leave Harness missing even when Check passes. The wait script reports a workflow startup failure with the run link. A missing required check can block merging.

- **Dependabot.** Run `bash scripts/setup --dependabot yes` to enable alerts and security updates. Use `--dependabot no` to preserve existing protections. Setup on `main` suggests yes for new repositories and on first adoption when both protections are off. Reruns default to keeping current settings. Review update pull requests yourself unless they qualify for automatic merging.
- **One-way doors.** Tell setup what a revert cannot undo, such as sending email or migrating data. It records these cases in `docs/agents/one-way-doors.md`.
- **Automatic merging.** With `--auto-merge yes`, the agent labels pull requests by risk. The pull request must target the default branch and include its latest commits. The workflow also requires a passing Check on the head commit, `two-way-door` without `one-way-door` and no harness changes.
- **Extra protected files.** Add each path to `.github/harness-paths` and a matching ask rule to `.claude/settings.json`. Run `bash scripts/check` to catch missing rules.
