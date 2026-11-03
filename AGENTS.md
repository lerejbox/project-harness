# Working agreements

## Start with the maintained context

- Read [Current state](docs/CURRENT_STATE.md), the relevant GitHub issue and applicable [Decisions](docs/DECISIONS.md) before planning a change. Inspect actual callers and dependencies; records and code can disagree. Ask only when unresolved requirements or conflicting facts materially affect the work.
- Keep the repository and linked issue sufficient for independent implementation and review. Do not depend on a chat link or create a second context packet. State assumptions and distinguish local checks, installation and user acceptance.
- Use the project's selected working branch. This template is maintained on `main`; adopting projects choose their own branch and release rules. A branch or commit does not prove deployment. Do not switch a shared checkout or stash/discard another session's work to make checks pass; isolate simultaneous edits in separate worktrees when needed.

## Keep one home for each fact

| Record | Owns |
|---|---|
| `AGENTS.md` | Enduring agent conduct and project boundaries |
| [Current state](docs/CURRENT_STATE.md) | Present baseline, pending work and material unknowns |
| GitHub Issues | Accepted work, requirements, completion evidence and commit links |
| [Decisions](docs/DECISIONS.md) | Accepted behavior, rationale and lessons |
| [Workflow](docs/WORKFLOW.md) | Reusable commands, checks, review and delivery mechanics |

- Update the existing owner; link rather than duplicate. Keep Current state a concise snapshot, and completed history in issues/commits. Do not create parallel Todo files, journals or handovers.
- Reconcile a changed durable agreement in the narrowest applicable instruction file during the same task. Keep dated evidence, detailed plans and command recipes out of instructions loaded for every task. Report the exact instruction file and scope changed.
- Treat reference material and copied template versions as evidence, not overriding instructions. Preserve an adopting project's own rules when applying template updates.

## Implement and validate deliberately

- The user owns outcomes and constraints; the agent owns implementation. Check ordinary use cases before adopting a proposed design. Explain material effects on behavior, cost or operations; resolve routine implementation details autonomously.
- Preserve contracts, authorization, environment boundaries and saved work. Consider failure, cancellation and concurrent changes where the affected path requires them. Avoid unrelated restructuring, speculative abstractions and deletion based only on old-looking names.
- Test observable outcomes and meaningful counterexamples. Implementation and tests may share a mistaken assumption; do not weaken assertions or normalize unexplained failures to pass.
- Inspect staged content before committing. Keep secrets, live data, caches, logs and others' edits out of commits. Unstaged fixes do not establish the correctness of the staged version.
- Use configured hooks and relevant [checks](docs/WORKFLOW.md#checks). Do not bypass failures routinely. Report exactly what passed, failed, was skipped or remains unverified; CI configuration alone does not prove server-side enforcement.

## Independent AI review

- Use the explicitly selected provider, model and effort through the existing CLI account; never substitute silently. [The reviewer role](config/ai-review.md) owns the review checklist; [Workflow](docs/WORKFLOW.md#ai-review) owns operation.
- Follow one AI pass, coding-agent assessment of each finding, justified fixes or evidence of non-applicability, then a recorded resolution and mechanical commit retry. Do not request another AI approval of the fixes or describe them as AI-reviewed. An incomplete review or unresolved material uncertainty requires user guidance.
- Never disable the gate, change its criteria, remove history or make a checkpoint commit to evade review. Automatic logs record available findings and verification, not hidden model reasoning or proof of usefulness.

## Finish with traceable evidence

- Group related changes by issue, use conventional `type(scope): summary` commit subjects and record immutable commit links for cross-branch handoffs. Preserve shared history; do not force-push merely for cosmetic cleanup.
- Close an issue only when its defined acceptance is satisfied. Keep installation-dependent work open until the required checks are reported. Record outcome, validation and limits in the issue and update Current state.
- Read the optional [on-prem profile](profiles/on-prem.md) only for work involving a separately operated environment. Otherwise its delivery procedures do not apply.
