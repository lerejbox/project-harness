# Optional profile: separately operated environments

Adopt this profile only when an application is installed in an environment the coding agent cannot directly exercise, such as a user-operated on-prem system. It adds an integration/delivery boundary; it does not prescribe a platform, database layout or Dev/Main topology.

- Record the reported installed baseline, prepared source and material unknowns in Current state. Git branches, local tests and generated files do not establish installation or acceptance. Preserve each actual target's imports, configuration, identity, permissions and resources.
- Resolve only material installation gaps with focused questions and sanitized evidence. Continue independent local work. Do not request secrets or infer a successful operation from silence.
- Keep installation-dependent issues open after local completion, using an agreed stage such as `ready-to-port`, then `awaiting-on-prem-validation` after installation. Close after the required evidence is reported; stage labels do not deploy anything.
- Prepare a delivery record only when the user selects an actual delivery. Include explicit target/baseline, individual transfer files, chronological install commands, prerequisites, expected output and rollback. Preserve working destination values; do not import template placeholders over live configuration.
- Include automated remote checks only for a named port-relevant integration gap that cannot be resolved locally. State the missing local capability and what the case establishes. Ordinary code uncertainty belongs in local tests; zero remote cases is valid.
- Prefer a small self-contained runner over transferring a local suite. Identify the real execution identity, reads/writes, provider calls, disposable data, cleanup and PASS/FAIL/SKIPPED results. A skipped case remains unverified. Retain human checks where interaction, appearance or quality requires them.
- Back up and scope consequential writes, preserve saved work on failure/cancellation, and verify rollback requirements before destructive actions. A source backup does not establish that live data is recoverable.

The adopting project's delivery record owns exact commands and artifacts. This optional profile contains no application bindings and does not authorize live changes by itself.
