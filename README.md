# project-harness

A GitHub template for building software with AI coding agents you can trust. It surrounds a repo with instructions, skills and checks that steer an agent toward small, tested, reviewed changes, and it keeps the agent from loosening those rules itself.

## What's inside

- **Workflow skills** in `.claude/skills/`:
  - `implement` builds an issue test-first and opens a pull request.
  - `code-review` checks a change against the coding standards and against its issue.
  - `grill` stress-tests a plan with you before any code is written.
  - `retro` diagnoses why an agent made a mistake and files fixes to the harness.
  - `maintain` looks across the codebase for decay that per-change review misses.
  - `writing-for-agents` is the standard for every instruction an agent reads.
- **Checks:** `scripts/check`, run by CI on every pull request; a pre-commit hook; and a guardrail that blocks force pushes, skipped hooks and agents merging pull requests.
- **A harness the agent can't quietly change:** the files that steer agents are listed in `.github/harness-paths`. You are asked before an agent edits one, and a change to them goes in a pull request of its own, which waits for you to merge.

`AGENTS.md` is the entry point. The template is built for Claude Code first; other tools that read `AGENTS.md` follow the same instructions. Keep instructions in `AGENTS.md` rather than adding a `CLAUDE.md`.

## Status

Usable, with onboarding still to come: setting a new project up from this template (its checks, commands and labels) is not written yet.
