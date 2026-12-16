# project-harness

A GitHub template for building software with AI coding agents you can trust. It gives an agent the instructions, skills and checks to make small, tested, reviewed changes, and flags changes to its own rules for human review. See [agent protections](#agent-protections) before starting a session.

**You need:** [Claude Code](https://claude.com/claude-code) 2.1.333+ or [Codex](https://developers.openai.com/codex/), [Node.js](https://nodejs.org/) 18+ for the hooks, Git with Bash (on Windows, [Git for Windows](https://git-scm.com/download/win)), [GitHub CLI](https://cli.github.com/) 2.94+ signed in with `gh auth login`, and [gitleaks](https://github.com/gitleaks/gitleaks#installing) (commits fail without it). For the Python tools, [uv](https://docs.astral.sh/uv/getting-started/installation/); for TypeScript, [Node.js](https://nodejs.org/) with npm; for an existing project, [jq](https://jqlang.org/download/). If an older Claude Code is installed alongside Codex, use Codex until you update Claude Code. Verify hook enforcement separately in each session.

## Onboarding

Use the v0.2.0 installer. The v0.1.0 installer lacks these checks and GitHub rules. The installer uses the current template on main. It asks each choice in the terminal, and Enter takes the default:

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/lerejbox/project-harness/v0.2.0/scripts/setup)
```

Run it in the folder that will hold a new project, or inside an existing project's repo. Every question also has a flag (`bash scripts/setup --help`), so it runs without prompts too.

Don't run `/init` in a harness project. Claude Code's `/init` writes a `CLAUDE.md`, and Claude Code loads that file instead of `AGENTS.md`, so its sessions lose the harness's rules; Codex's `/init` rewrites `AGENTS.md` itself.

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

- **Copies the harness files** without overwriting yours. It merges your `.claude/settings.json`, `.gitignore` and `.gitattributes` with the harness's versions. It preserves an existing `CLAUDE.md` for review. Conflicting files at other template paths stop setup before it writes.
- **Moves line endings to LF** in a commit of its own.
- **Wires the tools it recognises** into `scripts/check` and CI: your npm `format:check`, `lint`, `typecheck` and `test` scripts, an ESLint config, and ruff, basedpyright, pyright, mypy and pytest in a uv project.
- **Opens the pull request, then checks the result:** `bash scripts/setup --verify` confirms the harness went in intact and `scripts/check` passes. A `CLAUDE.md` containing more than `@AGENTS.md` fails it, because Claude Code loads it instead of `AGENTS.md`: fold it in on the `adopt-harness` branch before merging, with step 1 of the agent prompt below.

After the owner merges adoption, update the local default branch from origin. Run `bash scripts/setup --required-checks yes` there to configure GitHub protections. Setup defers those settings while the workflow is absent from the default branch.

**Owner step.** Reconcile protected files yourself or approve the individual native edits in Claude Code. A trusted Codex hook denies these changes. Review the adoption diff for your existing instructions and tooling. The following prompt can guide the review.

> Finish adopting project-harness.
> 1. Move the instructions in `CLAUDE.md` into `AGENTS.md` or the doc each one belongs in, then leave only `@AGENTS.md` in `CLAUDE.md`.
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
    CR --> PR[Pull request]
    PR --> CI[CI: Check + Harness]
    CI --> M{Merge}
    M -->|default| U[You merge]
    M -.->|if configured, two-way door| AM[Auto-merge]
```

**Core skills** (run as part of every change):

- **`implement`**: builds an issue test-first, committing each failing test before the code. Hands independent sub-issues to parallel sub-agents, then reviews and opens the pull request.
- **`code-review`**: two parallel reviews of a diff. One checks it against the coding standards and 12 common code smells; the other checks it against its issue for missing requirements, unrequested work and wrong implementations.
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
| **Tests and checks weakened to go green.** The agent loosens a test or skips a hook instead of fixing the code. | `code-review` flags any test changed after the commit that added it. The git guardrail blocks `--no-verify` and turning hooks off. Check scripts and settings are harness files: see [agent protections](#agent-protections). |
| **The agent rewrites its own rules.** Instructions, skills and checks drift looser over time. | Every steering file is listed in `.github/harness-paths`. The [agent protections](#agent-protections) cover these paths. CI fails a pull request that mixes them with other changes, so rule changes reach you on their own. |
| **It builds the wrong thing.** Vague requests turn into guesses and scope creep. | Every change starts from an issue with checkable to-dos. `code-review` checks the diff against the issue for missing, unrequested and wrong work. |
| **Bloated, duplicated, inconsistent code.** Each change adds a new helper, pattern or fallback. | `CODING_STANDARDS.md` requires one home and one way for each thing. `code-review` checks it plus 12 common code smells. |
| **Irreversible actions.** Force pushes, hard resets, deleted branches, merges you didn't see. | The git guardrail blocks common forms of these commands. You review harness changes and decide when to merge. Each pull request says whether a revert would fully undo it. |
| **Parallel agents collide.** Two sessions edit the same checkout. | Each session works in its own git worktree and branch. Sub-issues that touch the same files run one after another. |
| **Instructions get bloated and vague.** The next agent misreads or skips them. | `writing-for-agents` keeps instructions precise and pruned. `scripts/check` caps their size and catches broken links. |
| **You and the agent mean different things by the same word.** English is now the coding language, but unlike code it is ambiguous, and everyone writes it differently. When you say "account", do you mean the customer or the login? | `GLOSSARY.md` gives each project term one short definition and lists the words to avoid. Agents read it before exploring the code, use its terms in issues, tests and pull requests, and add each new term as soon as it is settled. |
| **Past decisions get undone.** A new session doesn't know why something was built the way it is. | ADRs (decision records in `docs/adr/`) record hard-to-reverse decisions and why they were made. Agents read the ones for the area they work in, and flag anything that contradicts one instead of overriding it. |
| **Leaked secrets.** | The pre-commit hook scans staged changes with gitleaks; `.gitignore` keeps out `.env` files and keys. |

### Optional: when you ask for it

| Problem | What to use |
| --- | --- |
| **A plan has gaps and fuzzy words before any code is written.** | **`grill`** questions you in rounds, with a recommended answer for each, until every decision is settled. It challenges words that conflict with the glossary and pins down vague ones. |
| **The codebase decays between changes.** Dead code, shallow modules, docs that drift from the code and untidy issues build up where per-change review can't see them. | **`/maintain`** looks across the codebase, checks docs against the code, and runs a cold-start test with a fresh agent. It files issues, and fixes them only if you say so. |
| **The same mistakes keep happening.** | **`/retro`** finds why a session went wrong and files fixes to the instructions, checks or skills. |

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

### Migrating skills

The harness owns `grill`, `implement`, `maintain`, `retro`, `standards-review` and `writing-for-agents`. Before adoption or sync, commit local changes and rename any unrelated skills using these names. Reconcile customizations in `.agents/skills`. Run `bash scripts/check --sync-skills` to copy those six directories into `.claude/skills`. Review the diff, remove stale files it reports and commit both copies. Project-specific skills with other names can stay in either tree.

## Manual configuration

1. Put Git and Node.js on the agent's PATH. Use Git Bash on Windows for the scripts. In each fresh clone run `git config core.hooksPath .githooks` and `bash scripts/check`. Setup does this for the clone it configures.
2. **Claude Code** — review workspace trust and the project PreToolUse hook in `/hooks`. Keep permission prompts enabled.
3. **Codex skips untrusted hooks.** Follow [the owner steps](#trust-codex-hooks-in-orca) before giving a worker unsupervised access. For standalone Codex, use your own worktree and account home.
4. **Verify each agent in every new worktree.** Ask it to run `git status`, then separately `gh pr merge --help`. The first must succeed. The second must report `Blocked by the project guardrail: merging a pull request`. Help output, generic errors or two denials all mean verification failed. Keep the session supervised until both results match. Missing runtimes and host timeouts can let commands through.
5. **GitHub Actions** — when you enable required checks in a public repo, setup inspects active [Actions policies](https://docs.github.com/en/rest/actions/policies) before requesting a workflow-specific exception. If setup reports a conflict or refusal, review **Settings > Actions > Policies**. Configure an active event policy targeting only `.github/workflows/harness.yml` and allowing only `pull_request_target`. Leave unrelated policies in place. Setup skips explicit includes for other workflow files and flags possible overlaps such as wildcards for owner review. Confirm Harness starts and passes on a fresh PR.
6. **Branch protection** — in **Settings > Rules > Rulesets**, inspect the rules that apply to the default branch. If necessary create a branch ruleset or edit the incomplete one. Activate it, target the default branch, leave bypass empty, restrict deletions, block force pushes and require a PR. Setup defaults to zero approvals. Preserve stricter requirements. Require Check. If Harness is missing, after its first passing run select **Require status checks to pass > Add checks**, choose **Harness**, and save. Rerun `bash scripts/setup --required-checks yes` to verify. A nonzero exit means setup did not confirm all protections. Earlier changes may remain in effect.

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
5. Exit Codex, restart the Orca worker under that account and run both verification requests in [manual configuration](#manual-configuration), step 4. Verify every new worker. Repeat approval for a new home, missing trust or changed hook definition. Review script-only changes too, even if the hash stays the same.

## Configuration

Complete [manual configuration](#manual-configuration) after setup. Setup asks the first three questions. To change them later, run `bash scripts/setup` inside the project, which leaves its changes for you to commit.

- **Auto-merge.** By default you merge every pull request. Answer yes (`--auto-merge yes`) to have two-way doors (pull requests a revert would fully undo) merge themselves once checks pass. It never merges harness changes.
- **Your project's one-way doors.** Each pull request says whether a revert would fully undo it. Name what can't be undone in your project, such as database migrations or emails sent to users, and setup lists them in `docs/agents/one-way-doors.md`.
- **Required checks.** The default yes authorizes setup to configure the protections above. Public repositories and eligible paid private repositories support rulesets. Choosing `--required-checks no` leaves these settings unchanged. Check [manual configuration](#manual-configuration) after any failure.
- **Scheduled maintenance.** `/maintain` can run on a schedule as well as by hand, for example with Claude Code's `/schedule`. It only files issues; include "settle" in the scheduled prompt to also let it fix up to 5 findings per run, each in its own pull request.
- **More protected files.** Add any file that steers agents, such as your own skills, to `.github/harness-paths`, with a matching ask rule in `.claude/settings.json`. `scripts/check` fails if the rule is missing.
- **Several glossaries.** In a repo with separate areas, such as ordering and billing, give each its own `GLOSSARY.md` and list them in a `GLOSSARY-MAP.md` at the root. The format is in `docs/agents/GLOSSARY-FORMAT.md`.
