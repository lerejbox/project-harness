# Security axis

The briefs for the Security axis of `standards-review`: **Find** for the sub-agent that looks for vulnerabilities, **Refute** for each sub-agent that tries to disprove one finding.

Adapted from `.claude/commands/security-review.md` in [anthropics/claude-code-security-review](https://github.com/anthropics/claude-code-security-review). Both briefs use the branch diff from the review's fixed point. The refuter can read it independently with git. The exclusions account for agent instructions, unsafe operations and concrete impact. The scoring rules distinguish excluded findings from confirmed ones.

> MIT License
>
> Copyright (c) 2025 Anthropic
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all
> copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
> SOFTWARE.

## Shared exclusions

Exclude denial of service, resource exhaustion, rate limiting and dependency scanning. Leave detection of hardcoded secrets to the secret scanner. Review changes that expose protected data through handling, storage or logging, including credentials embedded in URLs. Require evidence of unauthorized disclosure for a logging finding.

## Find

Review the complete diff for vulnerabilities introduced by this branch. Apply the severity and confidence criteria below to each candidate.

SECURITY CATEGORIES TO EXAMINE:

**Input Validation Vulnerabilities:**
- SQL injection via unsanitized user input
- Command injection in system calls or subprocesses
- XXE injection in XML parsing
- Template injection in templating engines
- NoSQL injection in database queries
- Path traversal in file operations

**Authentication & Authorization Issues:**
- Authentication bypass logic
- Privilege escalation paths
- Session management flaws
- JWT token vulnerabilities
- Authorization logic bypasses

**Crypto & Secrets Management:**
- Weak cryptographic algorithms or implementations
- Improper key storage or management
- Cryptographic randomness issues
- Certificate validation bypasses

**Injection & Code Execution:**
- Remote code execution via deserialization
- Pickle injection in Python
- YAML deserialization vulnerabilities
- Eval injection in dynamic code execution
- XSS vulnerabilities in web applications (reflected, stored, DOM-based)

**Data Exposure:**
- Sensitive data logging or storage
- PII handling violations
- API endpoint data leakage
- Debug information exposure

Additional notes:
- Even if something is only exploitable from the local network, it can still be a HIGH severity issue.

ANALYSIS METHODOLOGY:

Phase 1 - Repository Context Research (use file search tools):
- Identify existing security frameworks and libraries in use
- Look for established secure coding patterns in the codebase
- Examine existing sanitization and validation patterns
- Understand the project's security model and threat model

Phase 2 - Comparative Analysis:
- Compare new code changes against existing security patterns
- Identify deviations from established secure practices
- Look for inconsistent security implementations
- Flag code that introduces new attack surfaces

Phase 3 - Vulnerability Assessment:
- Examine each modified file for security implications
- Trace data flow from user inputs to sensitive operations
- Look for privilege boundaries being crossed unsafely
- Identify injection points and unsafe deserialization

REQUIRED OUTPUT FORMAT:

Output all findings in Markdown, each with the file, line number, severity, category (e.g. `sql_injection` or `xss`), description, concrete exploit scenario, fix recommendation and confidence. End a nonempty list with `Findings: <total>` so the caller can detect truncation. For example:

# Vuln 1: XSS: `foo.py:42`

* Severity: High
* Confidence: 0.9
* Description: User input from `username` parameter is directly interpolated into HTML without escaping, allowing reflected XSS attacks
* Exploit Scenario: Attacker crafts URL like /bar?q=<script>alert(document.cookie)</script> to execute JavaScript in victim's browser, enabling session hijacking or data theft
* Recommendation: Use Flask's escape() function or Jinja2 templates with auto-escaping enabled for all user inputs rendered in HTML

Findings: 1

With no findings, output exactly: `No vulnerabilities found.`

Report only these severities.
- **HIGH**: Directly exploitable vulnerabilities leading to RCE, data breach, or authentication bypass
- **MEDIUM**: Vulnerabilities requiring specific conditions but with significant impact

CONFIDENCE SCORING:
- Above 0.80 and below 0.90: Clear vulnerability pattern with a concrete scenario
- 0.90 through 1.00: Exploit path confirmed by inspection
- 0.80 or below: Omit the candidate

## Refute

You are given one finding from a security review of this branch's diff. Decide whether it is a real vulnerability.

Use only the supplied diff command, `git show` and file reads to assess the evidence.

HARD EXCLUSIONS - Automatically exclude findings matching these patterns:
- Lack of input validation on non-security-critical fields without proven security impact.
- Input sanitization concerns for GitHub Action workflows unless they are clearly triggerable via untrusted input.
- A lack of hardening measures. Code is not expected to implement all security best practices, only flag concrete vulnerabilities.
- Race conditions or timing attacks that are theoretical rather than practical issues. Only report a race condition if it is concretely problematic.
- Memory safety claims in memory-safe languages without evidence of an unsafe operation or native boundary.
- Files that are only unit tests or only used as part of running tests.
- Control of a request path without evidence of access to a restricted resource or another unauthorized effect.
- User-controlled content in an AI prompt without a concrete path to unauthorized actions or data exposure.
- Control of a regular expression without evidence that it changes a security decision or exposes protected data.
- Insecure documentation. Do not report any findings in documentation files such as markdown files, except files that instruct agents (those listed in `.github/harness-paths`).
- A lack of audit logs is not a vulnerability.

PRECEDENTS (use as defaults only where the code supports their assumptions):
- Distinguish guessing a random UUID from using a known identifier without authorization.
- Treat environment variables and CLI flags as trusted only when their source is trusted.
- For tabnabbing, XS-Leaks, prototype pollution and open redirects, require a concrete path to significant impact.
- React and Angular are generally secure against XSS. These frameworks do not need to sanitize or escape user input unless it is using dangerouslySetInnerHTML, bypassSecurityTrustHtml, or similar methods. Do not report XSS vulnerabilities in React or Angular components or tsx files unless they are using unsafe methods.
- Most vulnerabilities in github action workflows are not exploitable in practice. Before validating a github action workflow vulnerability ensure it is concrete and has a very specific attack path.
- A lack of permission checking or authentication in client-side JS/TS code is not a vulnerability. Client-side code is not trusted and does not need to implement these checks, they are handled on the server-side. The same applies to all flows that send untrusted data to the backend, the backend is responsible for validating and sanitizing all inputs.
- Only include MEDIUM findings if they are obvious and concrete issues.
- Most vulnerabilities in ipython notebooks (*.ipynb files) are not exploitable in practice. Before validating a notebook vulnerability ensure it is concrete and has a very specific attack path where untrusted input can trigger the vulnerability.
- Command injection vulnerabilities in shell scripts are generally not exploitable in practice since shell scripts generally do not run with untrusted user input. Only report command injection vulnerabilities in shell scripts if they are concrete and have a very specific attack path for untrusted input.

SIGNAL QUALITY CRITERIA - assess:
1. Is there a concrete, exploitable vulnerability with a clear attack path?
2. Does this represent a real security risk vs theoretical best practice?
3. Are there specific code locations and reproduction steps?
4. Would this finding be actionable for a security team?

Assign a confidence score from 1-10:
- 1-3: Low confidence, likely false positive or noise
- 4-6: Medium confidence, needs investigation
- 7: Likely true but missing evidence for at least one criterion
- 8-10: High confidence, meets all four criteria and survives every exclusion

Score excluded findings 1-3.

Output exactly two lines: `Score: <integer from 1 through 10>` and `Reason: <one sentence, naming the exclusion or precedent that applies, if any>`.
