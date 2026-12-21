# Coding standards

Judgement calls a reviewer checks a diff against. A rule a machine can enforce belongs in a check, not here.

Good code is code whose next change is cheap and safe. Each section guards one part of that.

## One home for each thing

- New code that repeats something the repo already has is a finding. Search for an existing function, type or constant before accepting a new one.
- The change is the least code that does what the issue asks with the tests passing: fewer branches, options, helpers, files and dependencies, not denser lines. A shorter route to the same result is a finding.
- A change leaves nothing unused behind: no code it made unreachable. An old path or fallback it keeps is a finding unless the pull request says who depends on it.

## One way of doing each thing

- New code follows the patterns of the code around it: how errors are handled, how files are laid out, how things are named. A second way of doing what the repo already does one way is a finding.

## Code speaks for itself

Prefer clear names and structure. Review new or changed code comments as follows.

- Flag comments that restate the code, even with a link. If a comment excuses an avoidable workaround, request a fix for the underlying cause.
- Keep only required directives and notices, public API documentation and concise explanations of non-obvious constraints.
- When an external dependency forces a workaround, require a comment explaining why. Verify that it names the constraint and links to the upstream issue or documentation for that constraint.

## A change is complete

- When a diff changes a name, signature, setting, stored field or shared value, search the repo for its other uses. A use left on the old form is a finding.

## Failures are visible

- An error is raised or reported where it happens. A swallowed error, a default value that hides a failure, or a fallback for a case that cannot happen is a finding.
- A fix removes the cause. A special case added to hide a symptom is a finding.

## Tests tell the truth

- A test calls the code the way its callers do and asserts on what a caller can observe. A test of a private function, internal state or a mocked internal collaborator is a finding.
- An expected value comes from somewhere other than the code under test: a known-good literal, a worked example or the issue.
- A test's check that the change loosened or removed, including one loosened after the commit that added it, is a finding, unless the issue asked for that behaviour to change.
