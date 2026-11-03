# Decisions and lessons

## A reusable core with explicit adoption

The harness is maintained in its own repository. GitHub template copies are independent snapshots. Updates are optional reviewed changes, preserving the adopting project's requirements, instructions, hooks and configuration; there is no automatic cross-repository update or application coupling.

The core owns local coding/review mechanics. Remote installation procedures belong in the optional on-prem profile and the adopting project's actual delivery record. The core does not mandate Dev/Main environments or a particular application framework.

## One AI pass with coding-agent resolution

An independent reviewer examines exact staged content against the linked issue and applicable repository context. It reports concrete missed problems rather than rerunning mechanical checks or conducting a broad maintenance sweep. Findings and incomplete reviews block the commit.

The coding agent assesses completed-review findings, implements justified corrections and records a disposition and verification for each finding. The retry validates that record and the corrected staged source mechanically, without another AI call. Corrected source is labelled agent-resolved; incomplete reviews cannot be converted into approval this way.

## Explicit providers and useful evidence

Codex and Claude CLI accounts are supported without automatic provider/model fallback. The owner's current personal preference is Claude Opus 5.5 at `xhigh`; adopting projects may explicitly choose another supported profile. Setup remains opt-in and account credentials stay outside the repository.

Monitoring is deterministic and local. Distinguish model verdicts from repeated cached gate decisions, setup failures and agent resolutions. Capture exposed findings, recommendations, dispositions and timings; do not imply access to hidden reasoning. Counts and a successful calibration do not themselves prove that review improves outcomes. Evaluate actual findings and operational cost before expanding the system.
