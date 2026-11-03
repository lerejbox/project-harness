# Current state

Updated 4 November 2026.

This private GitHub template is maintained on `main`, extracted from the established review/hook tooling referenced in [README](../README.md). The core has no application, deployment target or on-prem dependency; the [on-prem profile](../profiles/on-prem.md) is optional.

The core includes generic instructions/records, mechanical hooks, explicit CLI reviewer selection, one-pass agent resolution and automatic local monitoring. **57 local tests pass** on Windows/Python 3.12 using fake providers: 22 runner, 20 real-Git hook/check and 15 standalone monitor cases. These establish orchestration/counting behavior, not model accuracy. Source/CI and review completion evidence belongs in [issue #1](https://github.com/lerejbox/project-harness/issues/1).

Initial role/record bootstrap `998b92f` was explicitly committed with AI unconfigured/off; no AI approval is claimed for it. The selected local reviewer is Claude Opus 5.5 / xhigh through the existing CLI account. Its complete review found one valid POSIX executable-mode defect, corrected with Git-mode checks and clean-install/pre-push counterexamples. Recommendations on provenance, mechanical evidence, superseded dispositions and malformed event imports were assessed and addressed. Final corrections use agent resolution without another AI call and are not labelled AI-reviewed. The original report and timings remain private local events. Monitoring invents no historical timings; no application or on-prem installation is involved.

An adopting project must replace this snapshot with its actual baseline, selected work, pending delivery and material unknowns. Copying the template does not install hooks, configure a reviewer, copy private logs or establish acceptance.
