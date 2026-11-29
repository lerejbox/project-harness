# Test-Driven Development

TDD is the red → green loop: a failing test first, then the least code that makes it pass. This file is the reference that makes that loop produce tests worth keeping. Every section applies on every cycle: consult them before and during the loop, not after.

## What a good test is

A good test follows "Tests tell the truth" in `CODING_STANDARDS.md`. It reads like a specification: "user can checkout with valid cart" tells you exactly what capability exists, and it survives refactors because it doesn't care about internal structure. See [mocking.md](mocking.md) for when to mock.

## Seams: where tests go

A **seam** is the public entry point a test calls, where you observe behavior without reaching inside: a function other modules call, a route, a command. Tests live at seams, never against internals.

**The issue's to-dos are the agreed behaviors.** Before writing any test, map each to-do to the seam its callers use, and state the mapping. Prefer seams that already exist, and the highest one that can observe the behavior: the fewer seams, the better. If a to-do says nothing a test could check, ask the user, in their words, what should be true once it is done; a sub-agent reports this to its coordinator instead.

When the shape of that interface is itself in question (how deep the module is, where the seam belongs, what the interface should expose), read `docs/agents/codebase-design.md` for the vocabulary. It is a reference to consult, not a session to run.

## Anti-patterns

- **Horizontal slicing**: writing all tests first, then all implementation. Bulk tests verify _imagined_ behavior: you test the _shape_ of things rather than user-facing behavior, the tests go insensitive to real changes, and you commit to test structure before understanding the implementation. Work in **vertical slices** instead: one test → one implementation → repeat, each test a **tracer bullet** that responds to what the last cycle taught you.

## Rules of the loop

- **Red before green.** Write the failing test first, then only enough code to pass it. Don't anticipate future tests or add speculative features.
- **Commit the red test before the code.** Commit the failing test on its own, then the code that passes it, so any later change to the test shows in the diff.
- **Change the code, not the test.** Once a test is red, make it pass by changing the code. Change the test only if it misread the issue.
- **A bug's red reproduces the bug.** The test runs against the existing code and fails on the wrong behavior, not on a function that doesn't exist yet.
- **One slice at a time.** One seam, one test, one minimal implementation per cycle.
- **Green ticks the to-do.** Once a to-do's tests pass, tick it and fill its Details as `docs/agents/issue-tracker.md` describes.
- **Refactoring waits for review.** It happens when fixing `code-review`'s findings, not inside the red → green cycle.
