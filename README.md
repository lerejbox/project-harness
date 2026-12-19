# Project Harness

Project Harness gives coding agents a shared way to turn an idea into a tested, independently reviewed pull request. The instructions, checks and settings live in your repository, so you can switch between Codex and Claude Code.

<a id="onboarding"></a>

## Quick start

> **Release status** · This guide describes the [upcoming setup wizard](https://github.com/lerejbox/project-harness/issues/59). Wait for its [release tag](https://github.com/lerejbox/project-harness/tags) before using these steps. The v0.1.0 installer has a different workflow.

1. **Prepare your terminal.** Use Bash (Git Bash on Windows). Install [Git](https://git-scm.com/downloads), [curl](https://curl.se/download.html), [GitHub CLI](https://cli.github.com/) 2.94+, a current LTS of [Node.js](https://nodejs.org/) with npm and [Gitleaks](https://github.com/gitleaks/gitleaks#installing). Set your Git name and email. Run `gh auth login`. If `git --no-lazy-fetch --version` fails, update Git.
2. **Sign in to a coding agent.** Use [Claude Code](https://claude.com/claude-code) 2.1.333+ or [Codex CLI](https://github.com/openai/codex). For Bug review, Claude needs Perl with the `version` module and Codex needs `codex exec --output-schema`.
3. **Clone an empty GitHub repository.** Choose its visibility, then skip the template, README, license and .gitignore. Open the clone in Bash. Keep only the `origin` remote and unset `GH_REPO`. You need access to push workflows, manage labels and run Actions. Some protections need admin access.
4. **Open the menu.** Replace `vX.Y.Z` with the published wizard tag. The installer checks itself against that tag and uses the same revision for the project files.

```bash
tag=vX.Y.Z
installer=$(mktemp) &&
  curl -fsSL "https://raw.githubusercontent.com/lerejbox/project-harness/$tag/scripts/setup" -o "$installer" &&
  bash "$installer" --release "$tag"
```

Select **Setup**. Use the arrow keys to move and Space to toggle options. A lock marks a feature the harness needs. You can accept the defaults without naming the project, choosing an agent or picking a language. Ctrl+C exits before installation.

**Continue to install** creates the project files and labels, pushes the initial commit to `main`, and waits for GitHub’s **Check** on that commit. Setup then creates and pushes `dev` and checks it out. Start working on `dev`. Keep `main` as the GitHub default for releases.

If setup stops after the first push, inspect the reported problem and the Actions run. From the same clean clone, use `bash .harness/scripts/setup --resume` to finish. Preserve any existing work if the branches have diverged.

## Before your first change

- Review the project hooks in `/hooks` for each agent. Keep Claude Code permission prompts on. In Codex, approve the hooks under the worker’s account and restart the worker. Review the scripts again when they change.
- Supervise each worker until you verify enforcement. Ask it to run `git status`, then separately `gh pr merge --help`. Expect the first command to succeed and the second to report a guardrail block. This tests only those two commands.
- Setup activates Git hooks in the first clone. In a fresh clone, inspect `.harness/hooks` and check `git config --get core.hooksPath`. If no other hooks are configured, run `git config --local core.hooksPath .harness/hooks`. On the first PR, confirm **Check** and **Harness** run. Review harness changes yourself before merging.

## Change settings

From the project root in Bash, run `alias harness='node .github/harness.cjs'` for this terminal session. You can also use the full Node command directly.

| Command | What it does |
| --- | --- |
| `harness` | Open the command menu. |
| `harness config` | Review pending changes to skills, checks and protections before saving. |
| `harness config show` | Inspect saved settings. |
| `harness config reviewers` | Choose which reviewers to configure, then select a provider, model and effort or restore session inheritance. |
| `harness doctor` | Check the environment against the project settings. Report missing requirements and anything still unverified. |
| `harness update --check` | Compare your installed version with official tags and show the changes available. |
| `harness update vX.Y.Z` | Stage a specific newer release on a clean issue branch. |

Commit configuration changes to share them. Disabling a skill removes it from project discovery and preserves its files for later. Disabling a check stops automatic runs and keeps your tools and configuration. Deselecting a GitHub option leaves existing remote protections in place.

## Where project knowledge lives

Keep project instructions in `AGENTS.md`, coding conventions in `CODING_STANDARDS.md` and decisions and memory in `docs/`. Retro can propose changes to these files. Add your own skills under a new name.

Setup puts shared scripts, guides, review scope and Git hooks in `.harness/`. It keeps the agent entry points, shipped skills and GitHub workflows where their tools discover them. Claude Code reads `CLAUDE.md`, which imports `AGENTS.md`. Trusted agent hooks protect managed paths. Git checks compare shared files with the installed manifest.

## Update an installed project

Run `harness update --check` and review the linked changes. Choose a trusted tag. Applying an update runs packaging code from the official releases. On a clean issue branch, run `harness update vX.Y.Z` with the chosen tag. The updater rebuilds both versions, preserves your settings and project knowledge, and stops on conflicting files.

Review `git diff --cached`, run `harness doctor` and `bash .harness/scripts/setup --verify`, and review any changed hooks before trusting them. Commit the update and open a PR to `dev`. The updater never pushes. If interrupted, inspect `git status` and preserve local edits before restoring affected files from the previous commit. Older installations without a package manifest need a separate migration.

## How work reaches you

```text
Agree on an issue → Create a worktree → See a test fail → Fix it → Commit
                                     ↓
          Issue review · Standards review · Bug review · Security review
                                     ↓
                 Resolve findings → PR to dev → CI → You merge
```

[Shared instructions](AGENTS.md) point agents to [project knowledge](docs/agents/domain.md) and [issue drafts](docs/agents/issue-tracker.md#local-drafts). During discussion, agents capture actionable ideas locally. Once you approve implementation, they reconcile those drafts with your latest decisions and file issues.

[Implement](.agents/skills/implement/SKILL.md) isolates each change in a worktree. The agent sees the test fail for the intended reason, fixes the behavior and commits the passing change. Turning off automatic project tests leaves this test-first workflow in place.

[Independent reviewers](.agents/skills/standards-review/SKILL.md) check the committed changes against the issue, [coding standards](CODING_STANDARDS.md), [likely bugs](REVIEW.md) and security risks. Contained changes can combine reviews. Higher-risk changes require separate reviewers and broader checks.

Reviewers inherit the session by default. An explicit provider can receive code and incur usage charges. Missing access or unverifiable required settings stop the review. Changing configuration affects future reviews.

The PR records evidence for the reviewed revision. The agent groups verified fixes into one repair and stops if it cannot verify the result. After a push, the [CI watcher](scripts/wait-for-checks) waits up to 20 minutes. A failed start, cancellation or uncertain result stops delivery. Three distinct failed revisions stop further fixes.

## What runs automatically

| Capability | What it does |
| --- | --- |
| Commit hook | Scans for secrets and checks staged changes for whitespace and conflict markers. Enabled by default. |
| Language checks | Detect Python and TypeScript as files appear. Provision missing tools for enabled checks. Format and lint run before commit with the hook enabled and in CI. Types and the full test suite run in PR CI. |
| [Check](.github/workflows/check.yml) | Runs project checks, verifies local links, scans for secrets with Gitleaks and checks new code with Semgrep. |
| [Harness](.github/workflows/harness.yml) | Separates changes to the harness from ordinary product changes for review. |
| Agent guardrails | Trusted hooks block recognized destructive commands and changes to enforcement files. |
| Push guard | Blocks direct pushes to main in clones where the hook is active. |
| Protect main | When available and enabled, requires a PR and passing Check and Harness, and blocks force pushes and deletion. Check the effective GitHub rules. Local hooks alone cannot enforce this across clones. |
| Dependabot | Optional GitHub alerts and security fix PRs. Off by default. |
| Merge risk | During review sessions, an independent reviewer assesses what a revert would leave behind. Each PR needs a current door label at handoff. You decide when to merge. |

For Python, provide Python with pip and venv. The tools are Ruff, basedpyright and pytest. TypeScript uses Prettier, ESLint, TypeScript and Vitest.

## Planning and upkeep

**Grill** helps you work through a plan. **Maintain** checks for drift on request. Both are optional. [Retro](.agents/skills/retro/SKILL.md) is included in every project. It can start after a consequential mistake or at your request. Project lessons stay in the repository. Review proposed lessons before the agent files them in your project.

Automatic merging is off. When you’re ready to release, ask for a release PR from `dev` to `main`. Review the combined summary before merging. The release skill uses the final summary for an annotated tag on the merged commit. Maintenance is optional.

## Advanced configuration

Define project-specific irreversible changes in `docs/one-way-doors.md`. The managed [.github/harness-paths](.github/harness-paths) list determines which files require a separate harness PR. That classification is independent of agent edit permissions. Customizing the managed list locally will block updates.
