# project-harness

A GitHub template for building software with AI coding agents you can trust. It gives an agent the instructions, skills and checks to make small, tested, reviewed changes, and stops it from loosening those rules itself. Built for Claude Code; other agents that read `AGENTS.md` follow the same instructions.

**You need:** [Claude Code](https://claude.com/claude-code) (planned bug detection, [#42](https://github.com/lerejbox/project-harness/issues/42), will need 2.1.333 or later), Git with Bash (on Windows, [Git for Windows](https://git-scm.com/download/win)), [GitHub CLI](https://cli.github.com/) 2.94+ signed in with `gh auth login`, and [gitleaks](https://github.com/gitleaks/gitleaks#installing) (commits fail without it). For the Python tools, [uv](https://docs.astral.sh/uv/getting-started/installation/); for TypeScript, [Node.js](https://nodejs.org/) with npm; for an existing project, [jq](https://jqlang.org/download/). Setup checks for each one and says what to install.

## Onboarding

One script sets up a new project or an existing one. It asks each choice in the terminal, and Enter takes the default:

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/lerejbox/project-harness/v0.1.0/scripts/setup)
```

Run it in the folder that will hold a new project, or inside an existing project's repo. Every question also has a flag (`bash scripts/setup --help`), so it runs without prompts too. To change a choice later, run `bash scripts/setup` again inside the project. It leaves its changes for you to commit.

Don't run `/init` in a harness project. Claude Code's `/init` writes a `CLAUDE.md`, and Claude Code loads that file instead of `AGENTS.md`, so its sessions lose the harness's rules; Codex's `/init` rewrites `AGENTS.md` itself.

### From scratch

Setup asks for the repo name and visibility, the project name and a one-line description, the language, whether to merge two-way doors automatically, your project's [one-way doors](#advanced-configuration) and whether to require checks. The [feature tables](#why-use-this-harness) give each default. It then creates your repo from the template, fills in `AGENTS.md`, turns the commit hooks on, creates the issue labels, commits and pushes. No agent is involved, so the same answers always give the same repo.

The language decides which checks it installs and wires into `scripts/check`, CI and the commit hook:

| Language | Formatter | Linter | Type checker | Tests |
| --- | --- | --- | --- | --- |
| Python (uv) | ruff format | ruff | basedpyright | pytest |
| TypeScript (npm) | prettier | eslint | tsc | vitest |
| Other | none yet | none yet | none yet | none yet |

The linter settings enforce `CODING_STANDARDS.md`: likely bugs, swallowed errors, unused code and complexity, never style. Setup plants a violation for each check and confirms the check catches it. For another language, add your tools under "Project checks" in `scripts/check`, and until then those steps are skipped.

### An existing project

Run setup inside the repo, with your work committed. On an `adopt-harness` branch, it does the following:

- **Copies the harness files** without overwriting yours. It merges your `.claude/settings.json`, `.gitignore` and `.gitattributes` with the harness's versions. If any other file of yours is at a harness path, it stops before changing anything and names the file.
- **Moves line endings to LF** in a commit of its own.
- **Wires the tools it recognises** into `scripts/check` and CI: your npm `format:check`, `lint`, `typecheck` and `test` scripts, an ESLint config, and ruff, basedpyright, pyright, mypy and pytest in a uv project.
- **Opens the pull request, then checks the result:** `bash scripts/setup --verify` confirms the harness went in intact and `scripts/check` passes. A `CLAUDE.md` of yours fails it, because Claude Code loads it instead of `AGENTS.md`: fold it in on the `adopt-harness` branch before merging, with step 1 of the agent prompt below.

Merge the pull request: agents start their work from your default branch, so they only see the harness once it is there. Then run `bash scripts/setup` again to make the checks required.

**Agent step.** Setup leaves `CLAUDE.md` and any tools it didn't recognise alone. An agent can fold them in (required for `CLAUDE.md`, optional for the tools), but this is agent work: the result can differ between runs, and `--verify` proves the harness survived but not that your own content did. Review its pull request line by line.

> Finish adopting project-harness.
> 1. Move the instructions in `CLAUDE.md` into `AGENTS.md` or the doc each one belongs in, then delete `CLAUDE.md`.
> 2. Find my formatter, linter, type checker and test runner that `scripts/check` doesn't run yet. Add each as a check-only command under "Project checks", its CI setup in `.github/workflows/check.yml`, and its settings file in `.github/harness-paths` with its ask rule in `.claude/settings.json`.
> 3. Run `bash scripts/check` until it passes, then open a pull request with only harness files, and a second one for anything else.

## Project workflow

```mermaid
flowchart TD
    A[You describe a problem] -.->|optional| G[grill: settle the plan]
    A --> I[Agent finds or opens the issue]
    G --> I
    I --> W[Own git worktree and branch]
    W --> IM[implement: test-first, sub-agents for sub-issues]
    IM --> CR[code-review: standards + issue]
    IM -.->|planned #42| BR[built-in /code-review: bugs]
    CR --> PR[Pull request]
    BR -.-> PR
    PR --> CI[CI: Check + Harness]
    CI --> M{Merge}
    M -->|default| U[You merge]
    M -.->|if configured, two-way door| AM[Auto-merge]
```

**Core skills** (run as part of every change):

- **`implement`**: builds an issue test-first, committing each failing test before the code. Hands independent sub-issues to parallel sub-agents, then reviews and opens the pull request.
- **`code-review`**: two parallel reviews of a diff. One checks it against the coding standards and 12 common code smells; the other checks it against its issue for missing requirements, unrequested work and wrong implementations.
- **Planned review changes:** `code-review` becomes `standards-review` and Claude Code's built-in `/code-review` runs beside it to look for bugs ([#42](https://github.com/lerejbox/project-harness/issues/42)). `standards-review` gains a security reviewer ([#43](https://github.com/lerejbox/project-harness/issues/43)). Review agents start no other agents, and an agent stops after Check fails on 3 commits of a pull request ([#44](https://github.com/lerejbox/project-harness/issues/44)).
- **`writing-for-agents`**: the style guide the agent loads before editing any instruction an agent reads.

**Optional** (on request):

- **`grill`** (say "grill me on this plan"): questions you about a plan in rounds, with a recommended answer for each, until every decision is settled.
- **`/retro`**: finds why an agent went wrong in a session and files fixes to the harness.
- **`/maintain`**: a periodic pass for what per-change review misses: shallow modules, docs that drifted from the code, untidy issues, dead code, and gaps a fresh agent stumbles on. Files issues; fixes them only if you say so.

## Why use this harness

What a project gets. **Today** says what `main` does now. **Planned** names the issue that adds it. Core features are part of every project. Optional features are ones a project can go without, and some of them are always on today.

### Core

| Feature | What you get | Today |
| --- | --- | --- |
| **Agent instructions** | Every agent session gets the same rules and engineering standards (`AGENTS.md`, `CODING_STANDARDS.md`). | On |
| **Project knowledge** | Agents use one meaning per project term and keep past decisions (`GLOSSARY.md`, ADRs in `docs/adr/`). | On. A repo with separate areas can have [several glossaries](docs/agents/GLOSSARY-FORMAT.md) |
| **Implementation workflow** | Each change goes from an issue to a pull request, in its own worktree and branch (`implement`). | On |
| **Test-driven development** | Each requirement gets a test that is seen to fail before the code is written. | On |
| **Code review** | Each change is checked against the coding standards and its issue before its pull request opens. | On, as `code-review`. Planned: renamed `standards-review` ([#42](https://github.com/lerejbox/project-harness/issues/42)) |
| **Bug detection** | Each change is reviewed for bugs outside what its issue asked for. | Planned ([#42](https://github.com/lerejbox/project-harness/issues/42)), with Claude Code's built-in `/code-review` |
| **Security review** | Each change is reviewed for security holes. A second agent challenges each finding, and each one kept comes with an exploit scenario. | Planned ([#43](https://github.com/lerejbox/project-harness/issues/43)) |
| **Code quality checks (formatting, linting and types)** | A formatter, linter and type checker run on every pull request. The linter enforces the coding standards. | On for Python and TypeScript ([tools](#from-scratch)). Other languages: add your own to `scripts/check` |
| **Automated testing** | The full test suite runs on every pull request. | On for Python (pytest) and TypeScript (vitest). Other languages: add your own |
| **Security scanning** | Scanners look for leaked secrets, insecure code and vulnerable dependencies. | Secrets scanned before each commit. Planned ([#40](https://github.com/lerejbox/project-harness/issues/40)): secrets in CI, Semgrep security rules, and Dependabot on by default |
| **Loop limits** | Reviews start no extra agents, and an agent stops and asks you after repeated failed fixes. | Planned ([#44](https://github.com/lerejbox/project-harness/issues/44)) |
| **Continuous integration** | `scripts/check` runs on every pull request. | On |
| **Harness protection** | Changes to agent rules and checks arrive in pull requests of their own. | On. On public repos the Harness check fails to start until [#49](https://github.com/lerejbox/project-harness/issues/49) is fixed |
| **Merge risk classification** | The agent states in each pull request whether a revert would fully undo it (a two-way door). | An instruction in `implement`, with no check. With automatic merging on, agents are also told to label each pull request `two-way-door` or `one-way-door` |

### Optional

| Feature | What you get | Today |
| --- | --- | --- |
| **Interactive planning (`grill`)** | A plan is questioned in rounds until every decision is settled. | On request ("grill me") |
| **Session retrospectives (`/retro`)** | Why a session went wrong, filed as fixes to the harness. | On request |
| **Codebase maintenance (`/maintain`)** | Decay that per-change review misses, filed as issues. | On request |
| **Pre-commit checks** | Each commit is scanned for secrets, conflict markers and whitespace errors. | Always on |
| **Agent guardrails** | A hook blocks agent commands that merge, force push, push to the default branch, discard work or skip hooks. | Always on, Claude Code only. Planned: other agents ([#59](https://github.com/lerejbox/project-harness/issues/59)) |
| **Protected file permissions** | You're asked before an agent edits a harness file. | Always on, Claude Code only. Planned: other agents ([#59](https://github.com/lerejbox/project-harness/issues/59)) |
| **Required checks** | Check and Harness must pass before merging, and direct pushes to the default branch are blocked. | Setup asks. Default on (public repos, or private on a paid plan) |
| **Automatic merging** | A pull request labelled as a two-way door merges itself once Check passes. Harness changes wait for you. | Setup asks. Default off |

`grill`, `/retro` and `/maintain` are available in every project and run when you ask. A separate skill picker in setup, with all three unchecked by default, is planned. To add your own one-way doors and protected files, see [Advanced configuration](#advanced-configuration).

## Advanced configuration

Setup handles the routine choices. These go further.

- **Your project's one-way doors.** Setup asks what a revert can't undo in your project, such as database migrations or emails sent to users. It lists them in `docs/agents/one-way-doors.md`, and agents use that list when they say whether a pull request is a one-way door.
- **Extra protected files.** A file of your own that steers agents, such as your own skill, can be protected like the harness files. Setup has no choice for this yet. List it in [`.github/harness-paths`](.github/harness-paths), whose header gives the rules, and `scripts/check` names any ask rule still missing.
- **Planned setup choices.** Setup will ask which coding agents the project uses and set each one up ([#59](https://github.com/lerejbox/project-harness/issues/59)). A skill picker for `grill`, `/retro` and `/maintain` is also planned.

Some prompts come from outside setup, and setup can't answer them for you:

- Claude Code asks you before an agent edits a protected file.
- GitHub needs `gh auth login`, and required checks on a private repo need a paid plan.
- On a public repo, the Harness check fails to start until [#49](https://github.com/lerejbox/project-harness/issues/49) is resolved, likely with a GitHub Actions policy that you allow.
- With other agents ([#59](https://github.com/lerejbox/project-harness/issues/59)), Codex will ask you to trust the project and its hook once, and again when the hook changes.
