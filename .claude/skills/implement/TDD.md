# Test-Driven Development

TDD is the red → green loop: a failing test first, then the least code that makes it pass. This file is the reference that makes that loop produce tests worth keeping. Every section applies on every cycle: consult them before and during the loop, not after.

## What a good test is

A good test follows "Tests tell the truth" in `CODING_STANDARDS.md`. It reads like a specification: "user can checkout with valid cart" tells you exactly what capability exists, and it survives refactors because it doesn't care about internal structure. See [mocking.md](mocking.md) for when to mock.

## Interfaces: where tests go

Tests call a module through its **interface** (`docs/agents/codebase-design.md`): a function other modules call, a route, a command. They observe behaviour from there and reach no further in.

**The issue's to-dos are the agreed behaviors.** Before writing any test, map each to-do to the interface its callers use, and state the mapping. Prefer interfaces that already exist, and the highest one that can observe the behavior: the fewer, the better. If a to-do says nothing a test could check, ask the user, in their words, what should be true once it is done; a sub-agent reports this to its coordinator instead.

When the shape of that interface is itself in question (how deep the module is, where the seam belongs, what the interface should expose), read `docs/agents/codebase-design.md` for the vocabulary. It is a reference to consult, not a session to run.

## Rules of the loop

- **Red before green.** Write the failing test first, then only enough code to pass it.
- **Commit the red test before the code.** Commit the failing test on its own, then the code that passes it, so any later change to the test shows in the diff.
- **Change the code, not the test.** Once a test is red, make it pass by changing the code. Change the test only if it misread the issue.
- **A bug's red reproduces the bug.** The test runs against the existing code and fails on the wrong behavior, not on a function that doesn't exist yet.
- **One vertical slice at a time.** One interface, one test, one minimal implementation per cycle, each test a **tracer bullet** that responds to what the last cycle taught you. Tests written in bulk ahead of the code check _imagined_ behaviour: the shape of things rather than what callers see.
- **Green ticks the to-do.** Once a to-do's tests pass, tick it and fill its Details as `docs/agents/issue-tracker.md` describes.
- **Refactoring waits for review.** It happens when fixing `standards-review`'s findings, not inside the red → green cycle.
