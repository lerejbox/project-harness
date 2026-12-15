# Review instructions

This review looks for bugs. Other checks cover the rest: the `standards-review` skill checks each change against `CODING_STANDARDS.md` and its issue, and `scripts/check` runs in CI on every pull request.

## Report

- Correctness bugs: wrong results, broken edge cases, error paths that do the wrong thing.
- Security holes.
- Data loss: anything that can delete, overwrite or corrupt data or files the user did not mean to change.
- Efficiency problems with a real cost, such as work repeated in a loop or a call that grows with the data for no reason.

## Leave out

- Whether the code follows `CODING_STANDARDS.md` or does what its issue asks: `standards-review` covers both.
- Anything `scripts/check` enforces: formatting, lint rules, types, failing tests, broken Markdown links.

## Severity

Refactoring, naming and style suggestions are a Nit at most.
