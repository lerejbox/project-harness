# Review instructions

This review looks for bugs. Other checks cover the rest of a change.

## Report

- Correctness bugs: wrong results, broken edge cases, error paths that do the wrong thing.
- Data loss: anything that can delete, overwrite or corrupt data or files the user did not mean to change.
- Efficiency problems with a real cost, such as work repeated in a loop or a call that grows with the data for no reason.

## Leave out

- Security concerns. The independent Security review covers them.
- Whether the code follows `CODING_STANDARDS.md` or does what its issue asks: the `standards-review` skill covers both.
- Anything `scripts/check` enforces: it runs in CI on every pull request.

## Severity

Refactoring, naming and style suggestions are a Nit at most.
