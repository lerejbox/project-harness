# Domain Docs

How skills should consume this repo's domain documentation when exploring the codebase.

## Before exploring, read these

- **`GLOSSARY.md`** at the repo root, or
- **`GLOSSARY-MAP.md`** at the repo root if it exists: it points at one `GLOSSARY.md` per context. Read each one relevant to the topic.
- **`docs/adr/`**: read ADRs that touch the area you're about to work in. In multi-context repos, also check `src/<context>/docs/adr/` for context-scoped decisions.

If any of these files don't exist, **proceed silently**. Don't flag their absence; don't suggest creating them upfront. They are created when a term or decision is first resolved.

## Writing them

- **Glossary:** when a term is resolved, update `GLOSSARY.md` right away, in the format in [GLOSSARY-FORMAT.md](GLOSSARY-FORMAT.md). It holds what the words mean in the project's world and nothing else: no numbers, limits, file names or implementation decisions.
- **ADRs:** write one only when the decision is hard to reverse, would surprise a future reader without its context, and came from a real trade-off. If any of the three is missing, skip it. Use the format in [ADR-FORMAT.md](ADR-FORMAT.md).
- **Say what you wrote:** tell the user which file changed and what was added.

## Use the glossary's vocabulary

When your output names a domain concept (in an issue title, a refactor proposal, a hypothesis, a test name), use the term as defined in `GLOSSARY.md`. Don't drift to synonyms the glossary explicitly avoids.

If the concept you need isn't in the glossary yet, that's a signal: either you're inventing language the project doesn't use (reconsider) or there's a real gap (raise it with the user).

## Flag ADR conflicts

If your output contradicts an existing ADR, surface it explicitly rather than silently overriding:

> _Contradicts ADR-0007 (event-sourced orders), but worth reopening because…_
