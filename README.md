# Project harness

A reusable GitHub template for personal projects developed with coding agents. It provides a small set of maintained project records, mechanical Git hooks, one-pass AI review through Codex or Claude CLI accounts, and programmatic local review logs. It contains no application runtime or deployment bindings.

Create a repository with **Use this template**, then adapt its instructions, decisions, source checks and Current state to that project's actual needs. The template is maintained independently: copied snapshots do not update automatically. Take later improvements only through an explicit reviewed change that preserves project-specific rules and configuration.

Start with [Workflow](docs/WORKFLOW.md) for hook setup, model selection, review resolution, local log commands and checks. [AGENTS.md](AGENTS.md) is the agent entrypoint; [Current state](docs/CURRENT_STATE.md) describes this template's current preparation boundary. Projects with a user-operated remote installation can adopt the optional [on-prem profile](profiles/on-prem.md).

The monitor writes local JSON records and computes counts and timings without an LLM or WebApp. Logs stay in Git metadata and are not committed, pushed or included when creating a repository from this template. Review findings contain the model's exposed explanations and recommendations; they are not its hidden internal reasoning. AI approval, cached decisions, incomplete runs and coding-agent resolutions remain distinguishable.

Initial review/hook code was extracted from [AI Tender Eval at `b52a192`](https://github.com/lerejbox/ai-tender-eval/tree/b52a192b1e239ef11f79f90a0ca54566e51a68f9). That commit is provenance for the tooling, not a dependency on that application's documents, data, environment configuration or releases.
