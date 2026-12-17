# project-harness

A GitHub template for taking a change from an issue to a tested, reviewed pull request. [See what you get](#why-use-this-harness) on `main`.

## Onboarding

Use Bash with Git and curl (on Windows, use Git Bash from [Git for Windows](https://git-scm.com/download/win)), [GitHub CLI](https://cli.github.com/) 2.94+ signed in with `gh auth login`, and [Gitleaks](https://github.com/gitleaks/gitleaks) for the commit hook. Add [uv](https://docs.astral.sh/uv/getting-started/installation/) for Python, [Node.js](https://nodejs.org/) with npm for TypeScript and [jq](https://jqlang.org/download/) for adoption.

Install [Node.js](https://nodejs.org/) 18+ for the project hooks and either [Codex CLI](https://github.com/openai/codex) or [Claude Code](https://claude.com/claude-code) 2.1.333+ for reviews. Claude Code review also uses Perl with `version` and `JSON::PP`. If you have both and Claude Code is older, use Codex until you update it.

Review the [v0.1.0 installer](https://github.com/lerejbox/project-harness/blob/v0.1.0/scripts/setup) before running it in the parent folder for a new project or inside an existing GitHub repository.

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/lerejbox/project-harness/v0.1.0/scripts/setup)
```

**What the tag pins.** The installer uses the current template on `main` by default. The tag pins only the installer. It skips the agent prerequisite checks, Dependabot question and public Actions policy setup described below. Use `bash scripts/setup --help` for current options in the installed project. Rerun `bash scripts/setup` to change settings in a new project. For [an existing project](#an-existing-project), wait until adoption reaches the default branch. Review file changes before committing. GitHub settings can take effect immediately.

**Before handing work to an agent**, [verify agent protections](#verify-agent-protections). Avoid `/init`, which can replace shared instructions in `AGENTS.md` or override them through `CLAUDE.md`.

### Setup choices

Enter accepts the displayed default. Check those defaults before using `--yes`.

- **Project and language.** Give the project a name and a one-sentence description. Choose [language tools](#from-scratch) for a new project. Adoption detects existing tools.
- **One-way doors.** Enter your [project-specific examples](#advanced-configuration) or accept the displayed default.
- **Automatic merging.** New projects default to manual merging. With `--auto-merge yes`, the agent labels pull requests by risk. To qualify, a pull request must target the default branch, include its latest commits, pass Check on the head commit, carry `two-way-door` without `one-way-door` and leave harness files untouched.
- **Required checks.** The default yes asks GitHub to protect the default branch. On public repositories, current setup also requests an event policy for Harness. Choosing `--required-checks no` leaves existing protections in place. [Verify both checks](#github-protections) before relying on them.
- **Dependabot on `main`.** Choose yes or pass `--dependabot yes` to enable alerts and security updates. Setup suggests yes for new repositories and on first adoption when both protections are off. Otherwise, including on reruns, the default is no. Choosing no preserves existing settings.

### From scratch

Choose a repository name and visibility (private by default). Setup creates the repository, fills in `AGENTS.md`, enables Git hooks, creates labels, commits and pushes.

For new projects, setup wires these tools into `scripts/check` and CI and adds the formatter to the commit hook.

| Language | Formatter | Linter | Type checker | Tests |
| --- | --- | --- | --- | --- |
| Python (uv) | Ruff | Ruff | basedpyright | pytest |
| TypeScript (npm) | Prettier | ESLint | tsc | Vitest |

For other languages, setup provides no formatter, linter, type checker or test runner. The shared harness checks still run.

### An existing project

Start with a clean working tree on the branch you want to adopt into and a GitHub `origin`. [Check for skill name conflicts](#migrating-skills) first. Setup checks for conflicting paths and creates an `adopt-harness` branch. It merges `.claude/settings.json`, `.gitignore` and `.gitattributes`, copies the harness files and commits any LF normalization separately.

Check which npm scripts and uv tools setup detected. It can miss ESLint even when a configuration file exists.

- **v0.1.0 installer** stops on a differing `CLAUDE.md` and verifies before offering to push and open a pull request. If verification fails, check the local branch before expecting a pull request.
- **Setup on `main`** preserves an existing `CLAUDE.md` and offers to push and open the pull request before verification. Move its instructions into the appropriate project files and leave only `@AGENTS.md` in it. Fix any failures on `adopt-harness` before merging.

**Optional agent prompt**

> Finish adopting project-harness. Show me any path conflicts and how to preserve both versions. Flag any conflicting `CLAUDE.md` and any project tools that setup missed. Propose fixes for review before making changes.

Review the merged files and run `bash scripts/setup --verify` to check the installation and run `scripts/check`. Both installers can defer required checks during adoption if the default branch lacks `harness.yml`. Current setup stops with an error if you request those checks during reconfiguration while the workflow is absent. Wait until the workflow reaches the default branch, even if you adopted on another branch. Fetch `origin`, update your local default branch and run `bash scripts/setup --required-checks yes` there.

#### Migrating skills

The harness owns `grill`, `implement`, `maintain`, `retro`, `standards-review` and `writing-for-agents`. Before adoption or sync, commit local changes and rename any unrelated skills using these names. Reconcile customizations in `.agents/skills`. Run `bash scripts/check --sync-skills` to copy those six directories into `.claude/skills`. Review the diff, remove stale files it reports and commit both copies. Project-specific skills with other names can stay in either tree.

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
    F -->|findings| R[Challenge each finding]
    F -->|valid empty report| P
    IM --> B["Bug review with Codex exec or Claude Code /code-review"]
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

[implement](.agents/skills/implement/SKILL.md) can divide independent sub-issues among agents. It requires both review reports before opening the pull request. File pre-existing bugs as separate issues.

- [standards-review](.agents/skills/standards-review/SKILL.md) assigns separate reviewers to standards, issue coverage and security. Its [security brief](.agents/skills/standards-review/SECURITY.md) adapts Anthropic's review. A fresh reviewer tries to refute each finding. Only findings with a concrete exploit scenario and a refuter score of at least 8/10 survive.
- [scripts/bug-review](scripts/bug-review) runs a bounded, headless review with the session's agent. Claude Code uses its built-in `/code-review` and Codex uses a fresh read-only `codex exec`. [REVIEW.md](REVIEW.md) scopes both.

Start bug, standards, issue and security reviews together as capacity allows. With fewer slots, start bug review first and fill slots as they open. Reviewers start no other agents. Only a valid empty security report skips verification. Otherwise assign one fresh verifier per finding, at most three at once.

Reviewers use the session provider. Claude Code’s bug review runs `/code-review low`. Codex uses its defaults. Only if you request a Codex override do you need to specify and verify both model and effort (for example, `gpt-6.3-astra` and `medium`). With an override, check every launch, including verifiers, and stop if either setting is unsupported, missing, unverified or mismatched.

Start with a clean working tree, a resolvable base and a nonempty committed diff. Stop if any prerequisite is missing, the provider is unknown, a fresh context is unavailable, a reviewer fails or a report is missing, incomplete, malformed or truncated. Cancel outstanding reviews where possible and identify the affected review or finding and the reason.

After each push, [wait-for-checks](scripts/wait-for-checks) waits up to **20 minutes**. Stop and report the run link if a workflow fails to start. Stop on an uncertain start, cancellation or unresolved status regardless of exit code. A failed status read can return exit 1. The watcher returns exit 3 for a timeout, a trapped interruption or an internal error.

[implement](.agents/skills/implement/SKILL.md) counts each failed commit once per pull request, including the current commit. Only fix a failure traced to this change. Stop on a repeated failure without a new diagnosis or a third distinct failed revision. On exit 3 or an unverifiable count or cause, stop and report the failures, attempted fixes and remaining unknowns.

## Why use this harness

### Core

| Capability | What you get on `main` |
| --- | --- |
| Agent instructions | [AGENTS.md](AGENTS.md) gives sessions a shared workflow. [writing-for-agents](.agents/skills/writing-for-agents/SKILL.md) guides harness edits. |
| Project knowledge | A [glossary](docs/agents/GLOSSARY-FORMAT.md) or [glossary map](docs/agents/GLOSSARY-FORMAT.md#multi-context-repos) keeps terms consistent. Decision records preserve the reasons behind hard-to-reverse choices. |
| Implementation workflow | Each issue has checkable outcomes and an isolated branch and worktree. |
| Test-driven development | The agent commits a failing test based on the requirement before implementing it. Bug fixes start with a reproducer. |
| Code review | Reviewers check [coding standards](CODING_STANDARDS.md), 12 code smells, test history and missing, incorrect or unrequested work. |
| Bug detection | A separate review looks beyond the issue for correctness, security, data loss and costly performance bugs. |
| Security review | A second opinion filters out security findings that fail independent scrutiny. |
| Code quality checks | [Language tools](#from-scratch) catch formatting, lint and type errors. |
| Automated testing | Check runs the project's configured tests on pull requests. |
| Security scanning | CI runs Gitleaks over the commits a pull request adds, even if a later commit removes a secret. Semgrep flags new findings against the merge base using `p/default` and `p/github-actions`. |
| Loop limits | [Review and retry limits](#project-workflow) stop recursive reviews and repeated fixes without a diagnosis. |
| Continuous integration | [Check](.github/workflows/check.yml) repeats [scripts/check](scripts/check) and requires scanners and link checks that local runs can skip when tools are missing. |
| Harness protection | Harness checks that [protected files](.github/harness-paths) change in separate pull requests. A [blocked workflow](#github-protections) can prevent Harness from starting even when Check passes. |
| Merge risk classification | The agent explains whether reverting would undo the change. This is a judgment recorded in the pull request. |

### Optional

| Capability | What you get | When it applies |
| --- | --- | --- |
| Interactive planning ([grill](.agents/skills/grill/SKILL.md)) | Resolve open design questions in rounds with a recommendation for each. | On request |
| Session retrospectives ([/retro](.agents/skills/retro/SKILL.md)) | Turn session failures into issues for harness fixes. | On request |
| Codebase maintenance ([/maintain](.agents/skills/maintain/SKILL.md)) | Find stale docs, dead code and other problems missed in individual changes. | On request |
| Pre-commit checks | Catch staged secrets, conflict markers and whitespace errors. `.gitignore` excludes common key and environment files. | Setup enables hooks only in the configured clone. |
| Agent guardrails | Block commands such as force pushes, merges, discarding work and bypassing hooks. | [Verified project hooks](#verify-agent-protections) |
| Protected file permissions | Claude Code prompts for native edits. Codex denies recognized edits and leaves them to the owner. | [Agent protections](#agent-protections) |
| Dependabot | Get vulnerability alerts and security update pull requests where fixes are available. | [Setup on `main`](#onboarding). Review update pull requests unless they qualify for automatic merging. |
| Required checks | Require Check and Harness before merging and block direct pushes to the default branch. | After successful ruleset configuration. |
| Automatic merging | Merge eligible two-way doors after Check passes. Harness changes wait for you. | Off by default |

## Agent protections

These protections describe the current template. Older tags and existing projects need a reviewed update before you rely on them.

| Protection | Claude Code | Codex | Any agent via Git or GitHub |
| --- | --- | --- | --- |
| Project instructions | `CLAUDE.md` imports `AGENTS.md` | Reads `AGENTS.md` | No |
| Project skills | Generated copy in `.claude/skills` | Source in `.agents/skills` | Check rejects drift in harness skills |
| Merge commands, force or default-branch pushes, destructive Git commands and skipping hooks | PreToolUse blocks recognized commands | Trusted PreToolUse blocks the same commands | Default branch rules below |
| Edits to paths in `.github/harness-paths` | Native edits ask. Recognized shell writes, moves and deletes are denied | Recognized shell changes and `apply_patch` are denied. Ask the owner to edit | Harness labels protected changes and rejects mixed pull requests |
| Staged secrets and whitespace | Git hook | Git hook | Pre-commit in configured clones. Check also scans branch commits for secrets |
| Default branch | GitHub | GitHub | After successful configuration, GitHub requires a PR, Check and Harness and blocks force pushes and deletion. Setup creates rules with zero approvals and no bypass. Existing rules may be stricter. |

A full-access agent can edit its own project hooks. Command matching misses some scripts, indirect writes and dynamically built commands. Connectors are outside this policy. GitHub sees one login and cannot distinguish an agent from its owner. **The owner reviews and merges harness changes.** Zero required approvals leaves that decision to the owner.

## Verify agent protections

1. Confirm Git and Node.js are on the agent’s PATH. In a fresh clone, check that `git config --get core.hooksPath` reports `.githooks`. Setup enables the Git hook only in the clone it configures.
2. **Claude Code** — review workspace trust and the project PreToolUse hook in `/hooks`. Keep permission prompts enabled.
3. **Codex skips untrusted hooks.** Follow [the owner steps](#trust-codex-hooks-in-orca) before giving a worker unsupervised access. For standalone Codex, use your own worktree and account home.
4. **Verify each agent in every new worktree.** Ask it to run `git status`, then separately `gh pr merge --help`. The first must succeed. The second must report `Blocked by the project guardrail: merging a pull request`. Help output, generic errors or two denials all mean verification failed. Keep the session supervised until both results match. Missing runtimes and host timeouts can let commands through.

### Trust Codex hooks in Orca

On each machine, approval applies to the project, Codex account home and hook definition hash. Orca dispatch and project trust alone leave unapproved hooks inactive.

1. Ask the worker to run these commands in its own PowerShell environment. Record the directory and Codex home. The first `worktree` line identifies the main checkout.

   ```powershell
   Get-Location
   if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
   git worktree list --porcelain
   ```

2. After merge, update the main checkout through your normal workflow. Linked worktrees can load its `.codex/hooks.json`. Compare that file and the worker's own `.github/run-hook`, `.github/guardrail`, `.github/package.json` and `.github/harness-paths` with the reviewed versions.
3. As the same user, open interactive PowerShell. Substitute the recorded paths and run these commands.

   ```powershell
   Set-Location -LiteralPath '<worker directory>'
   $env:CODEX_HOME = '<recorded home>'
   codex
   ```

4. Review and trust the project. Enter `/hooks`, select the project PreToolUse entry from `.codex/hooks.json`, inspect the command and scripts, then [approve the current hash](https://developers.openai.com/codex/hooks/). If the entry is missing, check the main checkout and account home before continuing.
5. Exit Codex, restart the Orca worker under that account and repeat [both verification requests](#verify-agent-protections) in step 4. Verify every new worker. Repeat approval for a new home, missing trust or changed hook definition. Review script-only changes too, even if the hash stays the same.

### GitHub protections

Check **Settings > Actions > Policies** if Harness fails to start on a public repository. Current setup inspects active policies before requesting an exception. Allow only `pull_request_target` for `.github/workflows/harness.yml` in an active event policy. Preserve unrelated policies. Setup skips explicit paths to other workflows with simple filenames, but wildcards, unusual names such as `build+test.yml` and case variants of `harness.yml` can require owner review. Check for overlap before changing anything.

In **Settings > Rules > Rulesets**, verify that the active rules protect the default branch, require a pull request and both Check and Harness, and block force pushes and deletion. Setup creates a ruleset with zero approvals and no bypass on eligible plans. Preserve stricter rules. If Harness is missing, confirm it passes on a fresh pull request before adding it to the required checks. Rerun setup to verify protection. Earlier changes may persist after a failure. Confirm both checks pass on a fresh pull request.

## Advanced configuration

- **Custom one-way doors.** Tell setup what a revert cannot undo, such as sending email or migrating data. It records these cases in `docs/agents/one-way-doors.md`.
- **Extra protected files.** Choosing additional files in setup is planned and unavailable today.
