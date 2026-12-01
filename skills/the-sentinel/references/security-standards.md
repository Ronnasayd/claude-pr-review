# Security Standards

Load this file at Step 3 of the workflow. It defines the threat model, what each pass looks for, what it must never flag, and the bar for escalation. Global rule across all passes: generation optimizes for recall, verification (Step 4) optimizes for precision. Flag freely here; kill freely there.

## Threat Model First

Before any pass, write a three-line threat model for the diff. It goes into the summary.

1. **Entry points touched.** Routes, handlers, RPC methods, webhooks, queue consumers, CLI commands, file parsers, CI workflow triggers. Cite `path:line` for each.
2. **Attacker.** Name the weakest realistic actor who reaches each entry point: unauthenticated internet user, authenticated user, user of another tenant, malicious PR author (CI), compromised dependency.
3. **Assets.** What the touched code can read, write, or execute: credentials, PII, money, other tenants' data, the CI token, the host.

A finding without an attacker from this list and an asset from this list is not a security finding. If the diff touches no entry point and no asset, say so and run only Pass E and Pass F.

## The Trace Rule

Every 🔴 and 🟠 carries a trace: **source** (where attacker-controlled data enters, `path:line`), **sink** (where it causes harm, `path:line`), and **the missing or broken control** between them. Read every hop in between. A sanitizer, validator, parameterized API, authorization check, or framework default on the path kills the finding. "Could be dangerous if" is not a trace.

## Pass A: Injection and Unsafe Execution

Look for attacker-controlled data reaching: SQL or NoSQL built by string formatting or concatenation; shell commands (`shell=True`, `os.system`, `child_process.exec`, string-built argv); code evaluation (`eval`, `exec`, `new Function`, dynamic import of user paths); server-side templates rendered from user strings (SSTI); filesystem paths without containment (traversal, zip slip, symlink following on extraction); deserializers of untrusted bytes (`pickle`, `yaml.load`, `ObjectInputStream`, `BinaryFormatter`, `unserialize`); XML parsers with external entities enabled; outbound HTTP where the attacker controls host or protocol (SSRF), including redirects followed to internal addresses and cloud metadata endpoints.

Remedy ladder: the parameterized or list-argv API the codebase already uses, then the framework's safe API, then an allowlist. Escaping by hand is the last rung.

## Pass B: Authentication, Authorization, and Session

Look for: a new route or handler without the authorization check its siblings carry (compare with neighbors in the same router or controller, cite them); object access by an ID from the request with no ownership or tenant scope (IDOR); authorization enforced only in the frontend; role or permission checks that compare the wrong field or fail open on error; JWT verification disabled, `alg: none` accepted, expiry ignored, or the key taken from the token; session fixation or sessions not invalidated on password or role change; state-changing requests on cookie auth with CSRF protection removed or exempted; password reset or invite tokens that are guessable, reusable, or not expiring; open redirects inside an auth flow (login, OAuth callback); webhook endpoints that skip signature verification or compare signatures with non-constant-time equality.

## Pass C: Secrets, Crypto, and Data Exposure

Look for: credentials, tokens, or private keys added to the repo (any file type, including tests and fixtures when the value is live-shaped); secrets or PII written to logs, error responses, URLs, analytics events, or client bundles (`NEXT_PUBLIC_`, `VITE_`, `REACT_APP_` prefixed secrets); API responses that serialize whole models and expose fields the caller must not see (password hashes, internal flags, other users' data); password hashing with a fast hash (MD5, SHA-1, SHA-256 without a KDF) instead of the KDF the project uses; tokens, nonces, or IDs used for security generated with a non-cryptographic RNG; TLS verification disabled on a path that carries credentials or data; ECB mode, static IVs, or hardcoded keys.

**Never quote a secret.** Refer to it by `path:line` and kind ("an AWS access key"). The fix is always two steps: rotate the credential, then remove it from history or the file; removing it from the file alone leaves it valid.

## Pass D: Client-Side

Look for: HTML sinks fed by untrusted data (`innerHTML`, `outerHTML`, `document.write`, `insertAdjacentHTML`, `v-html`, `dangerouslySetInnerHTML`, `|safe`, `mark_safe`, triple-brace templates); `postMessage` listeners that skip the origin check or senders using `"*"` with sensitive data; session or refresh tokens moved into `localStorage`; CORS that reflects any origin or uses `*` together with credentials; `target="_blank"` and similar low-signal issues only at extreme confidence.

## Pass E: Supply Chain and CI/CD

Dependencies added or bumped: research advisories for the exact version (Step 2), check the name against typosquats of popular packages, flag new install-time scripts (`postinstall`, `setup.py` side effects) in new dependencies, and lockfile changes that switch a registry or point to a git URL or tarball the manifest does not explain.

GitHub Actions and other CI files: `pull_request_target` or `workflow_run` that checks out or executes the PR head; `${{ github.event.* }}` fields the PR author controls (title, body, branch name, labels, commit message, author name or email) interpolated into `run:` instead of passed through `env:`; `permissions:` broadened beyond what the job needs, or `write-all`; secrets exposed to jobs that run fork code; third-party actions added by a mutable ref (branch or tag) in a job that holds secrets or write permissions; self-hosted runners on public-repo PR triggers; artifacts or caches written by untrusted jobs and consumed by privileged ones.

## Pass F: Weakened Controls, Claims, and Bypasses

Look for: security controls removed or loosened by the diff (an auth middleware deleted, a validator relaxed, a CSRF exemption added, a rate limit on a login endpoint removed, a permission check moved after the side effect); PR description claims ("fixes the injection", "sanitizes input", "closes CVE-X") without a test that fails before and passes after; every hit from the two Step 1 scans, judged here. A suppression of a security linter rule (`# nosec`, `nosemgrep`, `eslint-disable security/...`) with no justification and no issue link is a 🟠.

## Hard Exclusions: Never Report These

Apply the Pass B hard exclusions and precedents in `~/.claude/skills/the-judge/references/review-standards.md` verbatim. They exist to kill the false-positive classes this pass would otherwise generate. On top of them:

1. `pickle`, `torch.load`, `eval`, or `shell=True` on data that never crosses a trust boundary (hardcoded commands, build scripts, local developer tooling reading the developer's own files).
2. Missing security headers, missing TLS, or missing HSTS on their own; TLS is often terminated by a proxy the repo does not show.
3. Self-XSS and anything that requires the victim to paste attacker input into their own session.
4. Sequential or guessable IDs when an authorization check exists on the access path.
5. Controls that may live outside the diff (WAF, API gateway, proxy auth, network policy): ask, do not assert absence.
6. Practices the repo explicitly documents as accepted (a security exception in docs or an ADR): out of scope; cite the document in the research log.
7. Test-only files, except committed live-shaped credentials (Pass C).

The exclusions above narrow the-judge's list in one place only: CI/CD workflow files are code, and their injection and permission flaws are in scope (Pass E).

## Escalation Bar

| Severity        | Security meaning                                                                                                                                                                                                                                            |
| --------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 🔴 blocker      | A named attacker from the threat model reaches an asset through a traced path, with no control in the way: injection into a sink, authorization bypass or IDOR, cross-tenant read or write, committed live credential, CI token or secret exfiltration, RCE |
| 🟠 should-fix   | A real vulnerability that needs a precondition the attacker does not control alone (admin role, unusual config, a second bug), or a weakened control with a concrete but bounded impact                                                                     |
| 🟡 nit          | A hardening gap only when the repo's own docs or config state the standard being violated                                                                                                                                                                   |
| 🟣 pre-existing | A vulnerability on a traced path the PR did not introduce. Summary only, never inline                                                                                                                                                                       |

Confidence below 80 percent on exploitability caps the finding at 🟠 phrased as a question. Severity and validity are orthogonal: a real low-impact issue is a 🟡, not a discard.

## Output Priority

1. Traced exploitable paths (🔴). 2. Authorization gaps on new entry points. 3. Secrets and data exposure. 4. CI/CD and supply chain. 5. Weakened controls. 6. Unsupported security claims. Suppress 🟡 entirely when anything from tiers 1 to 3 exists.
