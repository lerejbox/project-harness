# Project Harness

Project Harness gives coding agents a workflow for turning an issue into a tested, reviewed pull request.

<a id="onboarding"></a>

## Quick start

For new projects, use [Claude Code](https://claude.com/claude-code) 2.1.333+ or [Codex CLI](https://github.com/openai/codex). Both use the same project instructions and review process.

**Release status** — The [v0.1.0 installer](https://github.com/lerejbox/project-harness/blob/v0.1.0/scripts/setup) creates a repository from the current template. Its version pins only the script. The [empty clone wizard](https://github.com/lerejbox/project-harness/issues/59) is still in development. Wait for that release if you need the installer and the project files to match.

1. Install [Git](https://git-scm.com/downloads) with Bash, [GitHub CLI](https://cli.github.com/) 2.94+, [Node.js](https://nodejs.org/) 18+ for the hooks and [Gitleaks](https://github.com/gitleaks/gitleaks#installing) for commits. Run `gh auth login`. On Windows, use Git Bash.
2. From the parent folder, inspect the published installer’s options. This preview only prints help. Hold off on installation while [offline test isolation](https://github.com/lerejbox/project-harness/issues/67) is unresolved.

   ```bash
   installer=$(mktemp) && curl -fsSL https://raw.githubusercontent.com/lerejbox/project-harness/v0.1.0/scripts/setup -o "$installer" && bash "$installer" --help
   ```

3. After setup creates and pushes a project, open its folder. Run `bash scripts/setup --help` to see the options installed there. [Verify the hooks and GitHub checks](#before-the-first-change) before handing work to an agent. Skip `/init` so the shared instructions stay intact.

## Why use this harness

These capabilities describe the template on `main`. Setup defaults below refer to [the current setup script](scripts/setup). The older installer has fewer choices.

### Core

| Capability | What it does |
| --- | --- |
| Agent instructions | [AGENTS.md](AGENTS.md) gives each session the same starting point. [writing-for-agents](.agents/skills/writing-for-agents/SKILL.md) guides instruction changes. |
| Project knowledge | A [glossary](docs/agents/GLOSSARY-FORMAT.md) defines terms. Decision records explain choices that are hard to reverse. |
| Implementation workflow | [implement](.agents/skills/implement/SKILL.md) gives each issue a branch and worktree. Independent sub-issues can run in parallel. |
| Test-driven development | The agent commits a failing test before the fix so reviewers can see the original failure. |
| Code review | Independent reviewers compare the change with the [coding standards](CODING_STANDARDS.md), test history and agreed issue scope. |
| Bug review | A separate reviewer checks for mistakes beyond the issue, including regressions and data loss. |
| Security review | A second reviewer challenges each reported security finding before it reaches you. |
| Code quality checks | [Language tools](#language-tools) check formatting, lint and types. |
| Automated testing | [Check](.github/workflows/check.yml) runs the configured test suite on pull requests. |
| Security scanning | CI scans new commits for secrets with Gitleaks and checks for new Semgrep findings against the merge base. |
| Continuous integration | CI runs [scripts/check](scripts/check) and requires scanners and link checks that can be skipped locally if tools are missing. |
| Harness protection | [Harness](.github/workflows/harness.yml) keeps [harness files](.github/harness-paths) in separate pull requests for human review. |
| Merge risk | The agent explains whether reverting the change would undo its effects. Independent classification is [planned](https://github.com/lerejbox/project-harness/issues/59). |

### Optional

| Capability | What it does | Availability |
| --- | --- | --- |
| [grill](.agents/skills/grill/SKILL.md) | Settle design questions before building. | On request |
| [retro](.agents/skills/retro/SKILL.md) | Turn mistakes from a session into proposed fixes. | On request |
| [maintain](.agents/skills/maintain/SKILL.md) | Find stale documentation and unused code. | On request |
| Pre-commit checks | Catch staged secrets, whitespace errors and conflict markers. | Enabled in the clone setup configures |
| Agent guardrails | Block recognized commands that merge, force push, discard work or skip hooks. | Requires [verified hooks](#before-the-first-change) |
| Protected file permissions | Prompt for native edits in Claude Code and deny recognized edits in Codex. | [Changes planned in #66](https://github.com/lerejbox/project-harness/issues/66) |
| Required checks | Require a pull request, Check and Harness on the default branch. | Suggested by default where rulesets are available |
| Dependabot | Enable alerts and security update pull requests. | Suggested for new projects on `main`. Choosing no leaves settings unchanged. |
| Automatic merging | Merge eligible reversible changes after Check passes. Harness changes and one-way doors wait for you. | Off by default |

### Language tools

| Language | Formatter | Linter | Type checker | Tests |
| --- | --- | --- | --- | --- |
| Python with [uv](https://docs.astral.sh/uv/getting-started/installation/) | Ruff | Ruff | basedpyright | pytest |
| TypeScript with npm | Prettier | ESLint | tsc | Vitest |
| Other | None | None | None | No language suite |

## Project workflow

```mermaid
flowchart TD
    I[Agree on an issue] --> W[Create a worktree and branch]
    W --> T[Commit a failing test]
    T --> F[Implement and test the change]
    F --> S[Standards review]
    F --> C[Issue review]
    F --> V[Security review]
    F --> B[Bug review]
    S --> R[Collect reports and resolve findings]
    C --> R
    V --> R
    B --> R
    R --> P[Open a pull request]
    P --> G[Check and Harness]
    G -->|Passed| M{Merge}
    G -->|Failed or uncertain| X[Investigate before proceeding]
    M -->|Default| H[You merge]
    M -->|Enabled and eligible| A[Automatic merge]
```

Four independent reviews produce two reports. [standards-review](.agents/skills/standards-review/SKILL.md) combines standards, issue coverage and security. [scripts/bug-review](scripts/bug-review) uses [REVIEW.md](REVIEW.md) for the separate bug report. Reviews can run together. A missing report stops the pull request.

Start reviews with a clean worktree, a known base and committed changes. Reviewers use the session’s provider. For an explicit model choice where supported, specify both model and effort and verify the selection. The built-in review also needs Perl with `version` and `JSON::PP`.

After a push, [wait-for-checks](scripts/wait-for-checks) waits up to 20 minutes. A startup failure, cancellation or uncertain result stops delivery. Verify both workflows on the current revision. [Automated verification of review and check freshness](https://github.com/lerejbox/project-harness/issues/68) is planned.

The agent fixes only failures traced to the change. It stops on a repeated failure without a new diagnosis or a third distinct failed commit. Reruns of the same commit count once.

## Before the first change

- **Trust the hooks.** Review the project and its hook commands in `/hooks`. Codex skips untrusted hooks. Approve the current definition in the worker’s own account and project, restart the session and repeat approval when the definition changes. Review script changes even when the command stays the same.
- **Verify each worktree.** Ask the agent to run `git status`, then separately `gh pr merge --help`. The first should succeed. The second should say `Blocked by the project guardrail: merging a pull request`. Keep the agent supervised if either result differs. A successful test covers those commands only.
- **Check the clone.** Run `git config --get core.hooksPath` and expect `.githooks`. Each fresh clone needs its own configuration.
- **Check GitHub.** Confirm the default branch rules require pull requests, Check and Harness and block force pushes and deletion. Verify both workflows on the first pull request. If Harness fails to start, inspect Actions policies for `pull_request_target` on `.github/workflows/harness.yml`. Preserve unrelated restrictions.

The owner reviews and merges harness changes. GitHub sees the account used by the agent. The default ruleset created by setup requires zero approvals, so it cannot enforce that distinction.

## Advanced configuration

- **Custom one-way doors.** Tell setup what a revert cannot undo, such as sending email. It records these examples in `docs/agents/one-way-doors.md`.
- **Extra protected files.** Selecting additional files in setup is planned.
