# project-harness

A GitHub template for building software with AI coding agents you can trust. It gives an agent the instructions, skills and checks to make small, tested, reviewed changes, and stops it from loosening those rules itself. Built for Claude Code; other agents that read `AGENTS.md` follow the same instructions.

**You need:** [Claude Code](https://claude.com/claude-code) 2.1.333 or later, Git with Bash (on Windows, [Git for Windows](https://git-scm.com/download/win)), [GitHub CLI](https://cli.github.com/) 2.94+ signed in with `gh auth login`, and [gitleaks](https://github.com/gitleaks/gitleaks#installing) (commits fail without it). For the Python tools, [uv](https://docs.astral.sh/uv/getting-started/installation/); for TypeScript, [Node.js](https://nodejs.org/) with npm; for an existing project, [jq](https://jqlang.org/download/). Setup checks for each one and says what to install.

## Onboarding

One script sets up a new project or an existing one. It asks each choice in the terminal, and Enter takes the default:

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/lerejbox/project-harness/v0.1.0/scripts/setup)
```

Run it in the folder that will hold a new project, or inside an existing project's repo. Every question also has a flag (`bash scripts/setup --help`), so it runs without prompts too.

### From scratch

Setup asks for the repo name and visibility, the project name and a one-line description, the language, and the [configuration](#configuration) choices. It then creates your repo from the template, fills in `AGENTS.md`, turns the commit hooks on, creates the issue labels, commits and pushes. No agent is involved, so the same answers always give the same repo.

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
- **Checks the result:** `bash scripts/setup --verify` confirms the harness went in intact and `scripts/check` passes. Setup then opens the pull request.

Merge the pull request: agents start their work from your default branch, so they only see the harness once it is there. Then run `bash scripts/setup` again to make the checks required.

**Optional agent step.** Setup leaves `CLAUDE.md` and any tools it didn't recognise alone. An agent can fold them in, but this is agent work: the result can differ between runs, and `--verify` proves the harness survived but not that your own content did. Review its pull request line by line.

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
    IM --> CR[standards-review: standards + issue + security]
    IM --> BR[built-in /code-review: bugs]
    CR --> PR[Pull request]
    BR --> PR
    PR --> CI[CI: Check + Harness]
    CI --> M{Merge}
    M -->|default| U[You merge]
    M -.->|if configured, two-way door| AM[Auto-merge]
```

**Core skills** (run as part of every change):

- **`implement`**: builds an issue test-first, committing each failing test before the code. Hands independent sub-issues to parallel sub-agents, then reviews and opens the pull request.
- **`standards-review`**: three parallel reviews of a diff. One checks it against the coding standards and 12 common code smells; one checks it against its issue for missing requirements, unrequested work and wrong implementations; one looks for exploitable security holes, and a second agent tries to refute each before it is reported.
- **Claude Code's built-in `/code-review`**: `implement` runs it at the same time, through `scripts/bug-review`, to find bugs off the issue's path. `REVIEW.md` scopes what it reports.
- **`writing-for-agents`**: the style guide the agent loads before editing any instruction an agent reads.

**Optional** (on request):

- **`grill`** (say "grill me on this plan"): questions you about a plan in rounds, with a recommended answer for each, until every decision is settled.
- **`/retro`**: finds why an agent went wrong in a session and files fixes to the harness.
- **`/maintain`**: a periodic pass for what per-change review misses: shallow modules, docs that drifted from the code, untidy issues, dead code, and gaps a fresh agent stumbles on. Files issues; fixes them only if you say so.

## Why use this harness

Common problems with vibe coding, and what the harness does about each.

### Core: on for every task

| Problem | How the harness handles it |
| --- | --- |
| **Tests that prove nothing.** Every agent writes tests, but usually after the code. They check what the code does rather than what you asked for, mock its internals, and pass by construction. | Each test comes from one of the issue's to-dos, with its expected value taken from the issue or a worked example, never from the code under test. It is committed failing before the code exists, so it has been seen to fail; a bug fix starts with a test that reproduces the bug. Tests call the code the way its callers do, not private functions or mocked internals, so they survive refactors and catch real breaks. Once a test fails, the agent changes the code, not the test. The pull request shows the run going from failing to passing, and says what wasn't checked. |
| **Tests and checks weakened to go green.** The agent loosens a test or skips a hook instead of fixing the code. | `standards-review` flags any test changed after the commit that added it. The git guardrail blocks `--no-verify` and turning hooks off. Check scripts and settings are harness files: you're asked before an agent edits them. |
| **The agent rewrites its own rules.** Instructions, skills and checks drift looser over time. | Every steering file is listed in `.github/harness-paths`. You're asked before an agent edits one, and CI fails a pull request that mixes them with other changes, so rule changes reach you on their own. |
| **It builds the wrong thing.** Vague requests turn into guesses and scope creep. | Every change starts from an issue with checkable to-dos. `standards-review` checks the diff against the issue for missing, unrequested and wrong work. |
| **Bloated, duplicated, inconsistent code.** Each change adds a new helper, pattern or fallback. | `CODING_STANDARDS.md` requires one home and one way for each thing. `standards-review` checks it plus 12 common code smells. |
| **Bugs off the issue's path.** The change does what the issue asked and breaks something next to it. | Claude Code's built-in `/code-review` reviews every change for correctness, data-loss and efficiency bugs before the pull request opens. A script runs it headless with fixed guards and stops the agent if the review did not really run. |
| **Security holes.** Injection, unsafe deserialization, broken auth, vulnerable dependencies. | Semgrep's security rules run in CI on every pull request. `standards-review` has a security reviewer adapted from Anthropic's, which reports only findings a second agent could not refute, each with an exploit scenario. Setup turns on Dependabot alerts and security updates. |
| **Agents that never stop.** A review that starts more reviews, or an agent pushing fix after fix to a check it cannot pass. | Review agents do their review themselves and start no others. After Check fails on 3 commits of a pull request, the agent stops, comments what it tried and asks you. |
| **Irreversible actions.** Force pushes, hard resets, deleted branches, merges you didn't see. | The git guardrail blocks them. Only you merge. Each pull request says whether a revert would fully undo it. |
| **Parallel agents collide.** Two sessions edit the same checkout. | Each session works in its own git worktree and branch. Sub-issues that touch the same files run one after another. |
| **Instructions get bloated and vague.** The next agent misreads or skips them. | `writing-for-agents` keeps instructions precise and pruned. `scripts/check` caps their size and catches broken links. |
| **You and the agent mean different things by the same word.** English is now the coding language, but unlike code it is ambiguous, and everyone writes it differently. When you say "account", do you mean the customer or the login? | `GLOSSARY.md` gives each project term one short definition and lists the words to avoid. Agents read it before exploring the code, use its terms in issues, tests and pull requests, and add each new term as soon as it is settled. |
| **Past decisions get undone.** A new session doesn't know why something was built the way it is. | ADRs (decision records in `docs/adr/`) record hard-to-reverse decisions and why they were made. Agents read the ones for the area they work in, and flag anything that contradicts one instead of overriding it. |
| **Leaked secrets.** | The pre-commit hook scans staged changes with gitleaks, and CI scans every commit of each pull request, so a skipped hook does not let one through; `.gitignore` keeps out `.env` files and keys. |

### Optional: when you ask for it

| Problem | What to use |
| --- | --- |
| **A plan has gaps and fuzzy words before any code is written.** | **`grill`** questions you in rounds, with a recommended answer for each, until every decision is settled. It challenges words that conflict with the glossary and pins down vague ones. |
| **The codebase decays between changes.** Dead code, shallow modules, docs that drift from the code and untidy issues build up where per-change review can't see them. | **`/maintain`** looks across the codebase, checks docs against the code, and runs a cold-start test with a fresh agent. It files issues, and fixes them only if you say so. |
| **The same mistakes keep happening.** | **`/retro`** finds why a session went wrong and files fixes to the instructions, checks or skills. |

## Configuration

Everything works with the defaults. Setup asks the first four; to change them later, run `bash scripts/setup` inside the project, which leaves its changes for you to commit.

- **Auto-merge.** By default you merge every pull request. Answer yes (`--auto-merge yes`) to have two-way doors (pull requests a revert would fully undo) merge themselves once checks pass. It never merges harness changes.
- **Your project's one-way doors.** Each pull request says whether a revert would fully undo it. Name what can't be undone in your project, such as database migrations or emails sent to users, and setup lists them in `docs/agents/one-way-doors.md`.
- **Required checks.** By default, setup makes Check and Harness required before merging, which also blocks direct pushes to the default branch. GitHub allows this on public repos, and on private repos only with a paid plan; otherwise the checks still run on every pull request but don't block merging.
- **Dependabot.** By default, setup turns on Dependabot alerts and security updates, so a vulnerable dependency gets a fix pull request. Answer no (`--dependabot no`) to leave them off. Its pull requests always wait for you.
- **Scheduled maintenance.** `/maintain` can run on a schedule as well as by hand, for example with Claude Code's `/schedule`. It only files issues; include "settle" in the scheduled prompt to also let it fix up to 5 findings per run, each in its own pull request.
- **More protected files.** Add any file that steers agents, such as your own skills, to `.github/harness-paths`, with a matching ask rule in `.claude/settings.json`. `scripts/check` fails if the rule is missing.
- **Several glossaries.** In a repo with separate areas, such as ordering and billing, give each its own `GLOSSARY.md` and list them in a `GLOSSARY-MAP.md` at the root. The format is in `docs/agents/GLOSSARY-FORMAT.md`.
