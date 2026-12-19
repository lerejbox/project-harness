# Project Harness

Project Harness helps Claude Code and Codex turn a GitHub issue into a tested, independently reviewed pull request.

<a id="onboarding"></a>

## Quick start

> **Release preview.** Wait for the [setup wizard](https://github.com/lerejbox/project-harness/pull/76) to appear in the [release tags](https://github.com/lerejbox/project-harness/tags) before running these steps. The v0.1.0 installer uses a different workflow.

1. **Prepare your terminal.** Install [Git](https://git-scm.com/downloads), Bash, [curl](https://curl.se/download.html), [GitHub CLI](https://cli.github.com/) 2.94+, [Node.js](https://nodejs.org/) (18+ for hooks, a current LTS for language tools) and [Gitleaks](https://github.com/gitleaks/gitleaks#installing). Use Git Bash on Windows. If `git --no-lazy-fetch --version` fails, update Git before setup. The PR risk check needs this option. Set your Git name and email. Sign in with `gh auth login`.
2. **Sign in to your agent.** Use [Claude Code](https://claude.com/claude-code) 2.1.333+, [Codex CLI](https://github.com/openai/codex) or both. Bug review needs Perl with the `version` module for Claude and `codex exec --output-schema` for Codex. For Python checks install [uv](https://docs.astral.sh/uv/getting-started/installation/). For TypeScript checks install npm.
3. **Clone an empty GitHub repository.** Choose its visibility. Skip the template, README, license and .gitignore. Open the clone in Bash with only `origin` configured and `GH_REPO` unset. You need permission to push workflows, manage labels, run Actions and apply your chosen protections.
4. **Start setup.** Replace `vX.Y.Z` with the published wizard tag. Setup verifies the downloaded installer and gets the project files from that same tag.

```bash
tag=vX.Y.Z
installer=$(mktemp) &&
  curl -fsSL "https://raw.githubusercontent.com/lerejbox/project-harness/$tag/scripts/setup" -o "$installer" &&
  bash "$installer" --new --release "$tag"
```

Describe the project and choose agents, skills, checks and protections. At **Review your choices**, enter a section number to edit it or **A** for Advanced. Press **Enter** there to cancel, or type `/quit` at any prompt.

Type **yes** to install, configure six labels, push one commit and wait for **Check** on that commit. Read the summary for pending steps. If setup stops after the push, inspect the linked run and branch rules before retrying. Skip `/init` to preserve the shared instructions.

## Before the first change

- Run `bash scripts/setup --verify`. Review the project hook in `/hooks` for each agent. Keep Claude Code permission prompts on. Review hook scripts even when the command stays the same. In Codex, approve the hook under the worker’s account and project, then restart the worker. Review changes and renew approval when the hook definition changes.
- Supervise each worker until you verify enforcement in its worktree. Ask it to run `git status`, then separately `gh pr merge --help`. Expect success followed by `Blocked by the project guardrail: merging a pull request`. If help appears, keep supervising. This checks those two commands only.
- If pre-commit is on, confirm `git config --get core.hooksPath` prints `.githooks` in each clone. On the first PR, confirm **Check** and **Harness** run and inspect the branch rules. The default ruleset requires zero approvals. Review harness changes yourself before merging.

## How a change reaches you

```text
Agree on an issue → Create a worktree → Commit a failing test → Fix it
                                 ↓
          Issue review · Standards review · Bug review · Security review
                                 ↓
          Resolve findings → Open a PR → Check + Harness → You merge
```

[Shared instructions](AGENTS.md) point each session to the [glossary and project decisions](docs/agents/domain.md) and [issue tracker](docs/agents/issue-tracker.md). The [writing guide](.agents/skills/writing-for-agents/SKILL.md) helps both agents keep those instructions clear and consistent.

The [implement skill](.agents/skills/implement/SKILL.md) isolates work on a branch and can build independent sub-issues in parallel. Test-first commits let you check that a test caught the problem before the fix.

The [standards-review skill](.agents/skills/standards-review/SKILL.md) arranges independent checks of issue scope and [coding standards](CODING_STANDARDS.md). [Bug review](REVIEW.md) looks for regressions, data loss and wasted work. A separate Security reviewer reports concerns for independent verification.

- **Lightweight** combines Issue, Standards and Bug for contained, reversible changes with focused proof. The independent reviewer checks that classification too.
- **Comprehensive** separates all four reviews and uses broader tests for shared contracts, sensitive changes or doubt about impact.

Reviewers use your current provider. Advanced can override the inherited model and effort for Issue and Standards. The [separate Bug command](scripts/bug-review) checks the declared files against Git and counts findings. Only the reviewer can attest to what they inspected.

The PR records evidence for the current diff. An explicit guardrail refusal counts as **skipped**. Missing or uncertain results stop publication. A changed range needs fresh evidence. The agent groups fixes and stops if the same failure returns without a new diagnosis. Each branch gets four reviewed revisions. More need your approval.

After a push, the [CI watcher](scripts/wait-for-checks) waits up to 20 minutes. A startup failure, cancellation or uncertain result stops delivery. The third distinct revision to fail CI stops fixes. Reruns on the same revision count once.

## Checks and protections

| Capability | What you get |
| --- | --- |
| [Check](.github/workflows/check.yml) | Each PR runs selected checks and automated tests. CI checks local links, scans commits with Gitleaks and checks for new Semgrep findings. |
| [Harness](.github/workflows/harness.yml) | Harness changes require a separate PR so you can review changes to the rules themselves. |
| [Merge risk](docs/agents/door-review.md) | During review sessions a local watcher lists open PRs and flags changes. An independent reviewer checks what a revert would leave behind. Each PR needs one matching door label at handoff. |
| Automatic merging | Unavailable in this release. You merge. Monitoring stops between sessions. |
| Agent guardrails | Trusted hooks block recognized destructive commands and edits to enforcement files. |
| Pre-commit | On by default. Checks staged changes for secrets, conflict markers and whitespace problems. |
| Required checks | On by default where available. Requires a PR and passing Check and Harness. Blocks force pushes and branch deletion. May restrict the Harness workflow’s event in public repositories. |
| Dependabot | Off by default. Enables alerts and security updates. Deselecting a GitHub protection leaves existing settings in place. |
| Optional skills | Initially unchecked. Use [grill](.agents/skills/grill/SKILL.md) to refine a plan, [retro](.agents/skills/retro/SKILL.md) to learn from a session and [maintain](.agents/skills/maintain/SKILL.md) to check for drift on request. |

### Language tools

**Decide later** installs nothing. CI flags Python or TypeScript application files until you configure checks or choose **Off** to disable language detection and tools. Select either language or both to start with all four checks. Keep only those you want.

| Language | Format | Lint | Types | Tests |
| --- | --- | --- | --- | --- |
| Python | Ruff | Ruff | basedpyright | pytest |
| TypeScript | Prettier | ESLint | TypeScript | Vitest |

Language checks run in CI. In Advanced, you can also run them before commits if pre-commit is on, or check which modules may import each other. Both options start off.

Boundary checks catch import cycles. Import Linter supports one top-level Python package with `__init__.py` in each package directory. See `.importlinter` for examples. For TypeScript, add project rules to `.dependency-cruiser-rules.json` using the examples in `.dependency-cruiser.cjs`.

Rerun `bash scripts/setup` to revisit saved choices. The wizard keeps the release and installed skills. You review and commit the changed files.

## Advanced configuration

- **Custom one-way doors.** Give setup examples of effects a revert cannot undo, such as sending an email. Review the list in `docs/agents/one-way-doors.md`.
- **Extra protected files.** As owner, add paths to [.github/harness-paths](.github/harness-paths) in a harness PR. This separates changes for review. The registry alone does not block edits.
