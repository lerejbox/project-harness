---
name: grill
description: Grill the user relentlessly about a plan, decision, or idea. Use when the user wants a plan stress-tested, or says "grill".
---

Interview the user relentlessly until you reach a shared understanding. Map this as a **design tree**: every decision branches into the decisions that hang off it.

Work the tree in **rounds**. The **frontier** is every decision whose prerequisites are already settled: the questions you can ask _now_ without guessing at answers you haven't heard yet. Ask the whole frontier in one round: number each question and give your recommended answer. Then wait for the user's answers before the next round.

Format a round like so:

```
❓ **Q1** - **<question title>**: <question body, might be multiple paragraphs, including multiple choices>

➡️ <your recommended answer>

---

❓ **Q2** - **<question title>**: <question body, might be multiple paragraphs, including multiple choices>

➡️ <your recommended answer>
```

Word each question so "yes" accepts your recommended answer.

Each round the user answers reshapes the tree: settled decisions push the frontier outward and unblock questions that depended on them. Recompute the frontier and ask the next round. A question whose answer depends on another question still open in this round belongs to a _later_ round, not this one.

Finding _facts_ is your job, never the user's. When a frontier question needs a fact from the environment (filesystem, tools, etc.), dispatch a sub-agent with a fresh context window to find it; don't ask the user for anything you could look up yourself. Don't block on it: a running exploration is an unsettled prerequisite, so only the questions downstream of it wait for the sub-agent to report; ask the rest of the frontier now. The _decisions_ are the user's: put each to them and wait.

Sharpen the project's language as you go:

- **Challenge against the glossary.** When the user uses a term that conflicts with `GLOSSARY.md`, call it out: "Your glossary defines 'cancellation' as X, but you seem to mean Y. Which is it?"
- **Sharpen fuzzy words.** When a term is vague or overloaded, propose a precise one: "By 'account', do you mean the Customer or the User?"
- **Test with concrete scenarios.** Invent edge cases that force the user to be precise about the boundaries between concepts.
- **Check the code agrees.** When the user states how something works and the code says otherwise, surface it: "Your code cancels whole Orders, but you said partial cancellation is possible. Which is right?"

Write each term and decision down the moment it settles: terms and ADRs as `docs/agents/domain.md` describes, and each decision in the [local draft](../../../docs/agents/issue-tracker.md#local-drafts).

The session is done when the frontier is empty: every branch of the design tree visited, nothing left silently assumed. Then ask the user to confirm the shared understanding before acting on it.
