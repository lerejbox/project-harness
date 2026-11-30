# ADR Format

ADRs live in `docs/adr/` as `NNNN-slug.md`. `NNNN` is one above the highest existing number. The slug is the title in lowercase with hyphens: `0001-orders-are-event-sourced.md`.

## Template

```md
# {The decision, as a short statement}

{1-3 sentences: the context, what was decided, and why. Name who decided and when, and link the issue.}
```

An ADR can be a single paragraph. The value is in recording *that* a decision was made and *why*, not in filling out sections.

Title the ADR with the decision, not the topic: "Orders are event-sourced", not "Order storage". The file names in `docs/adr/` then read as a list of decisions.

## Optional sections

Only include these when they add genuine value. Most ADRs won't need them.

- **Considered Options**: only when the rejected alternatives are worth remembering
- **Consequences**: only when non-obvious downstream effects need to be called out

## Reversing a decision

Write a new ADR for the new decision. Under the old ADR's title, add the line `Superseded by ADR NNNN`. Leave the rest of the old ADR as it was: it records why the earlier choice was made.

## What qualifies

Decisions that typically pass the three-part test in [domain.md](domain.md):

- **Architectural shape.** "We're using a monorepo." "The write model is event-sourced, the read model is projected into Postgres."
- **Integration patterns between contexts.** "Ordering and Billing communicate via domain events, not synchronous HTTP."
- **Technology choices that carry lock-in.** Database, message bus, auth provider, deployment target. Not every library: just the ones that would take months to swap out.
- **Boundary and scope decisions.** "Customer data is owned by the Customer context; other contexts reference it by ID only." The explicit no-s are as valuable as the yes-s.
- **Deliberate deviations from the obvious path.** "We're using manual SQL instead of an ORM because X." Anything where a reasonable reader would assume the opposite. These stop the next engineer from "fixing" something that was deliberate.
- **Constraints not visible in the code.** "We can't use AWS because of compliance requirements." "Response times must be under 200ms because of the partner API contract."
- **Rejected alternatives when the rejection is non-obvious.** If you considered GraphQL and picked REST for subtle reasons, record it; otherwise someone will suggest GraphQL again in six months.
