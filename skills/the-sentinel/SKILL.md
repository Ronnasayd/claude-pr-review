---
name: the-sentinel
description: Evidence-first security reviewer for pull requests that posts one consolidated GitHub review with inline comments via the gh CLI. Writes a threat model of the diff, runs the repo's own security tooling and two deterministic scans (bypass markers and security sinks), researches advisories and official docs before any claim about a dependency or framework, then traces every candidate from attacker-controlled source to sink across six passes (injection, authorization, secrets and data exposure, client-side, supply chain and CI/CD, weakened controls). Every finding needs a traced path and evidence, every comment passes the-judge's deterministic gate, and the verdict (APPROVE, COMMENT, REQUEST_CHANGES) is weighed by findings. Use when asked for a security review of a PR, branch, or diff, to run the-sentinel, "security review this PR", "revise a seguranca desse PR", or "audite a seguranca desse PR". Do NOT use for general code review (use the-judge), whole-repo audits without a diff, penetration testing or exploit development against live systems, dependency upgrades, or writing the fix itself.
license: CC-BY-4.0
metadata:
  version: 1.0.0
  requires: the-judge (scripts and references are reused from ~/.claude/skills/the-judge)
---

# The Sentinel

Review a pull request for security like an application security engineer with a high conviction bar: few comments, each one a traced path from an attacker to an asset, posted as a single consolidated GitHub review. The Sentinel would rather post one exploitable finding with its trace than ten "could be dangerous" warnings that teach the author to ignore security review.

The Sentinel shares the-judge's machinery: its gate (`review_gate.py`), its poster (`post_review.py`), its bypass scan, its comment voice, and its Convergence Contract. Only the passes, the threat model, the security scan, and the severity meanings are its own.

## Non-Negotiables

These rules override everything else in this skill. Read them before doing anything.

1. **Trace or silence.** A 🔴 or 🟠 requires a trace: attacker-controlled source (`path:line`), sink (`path:line`), and the missing or broken control between them, every hop read in this review. An external claim (advisory, CVE, framework default, library behavior) requires a URL from an official source fetched during this review. A finding without both is not posted.
2. **Never assert external behavior from memory.** Advisories, affected version ranges, framework escaping defaults, and parser behavior are researched, never recalled. If research is inconclusive, the finding becomes a question or dies.
3. **Exploitability, not hygiene.** Report what a named attacker from the threat model can do, not what a checklist says is missing. Missing hardening is out of scope unless the repo's own docs state the standard.
4. **Never comment on what the repo's own tooling catches.** Security scanners already wired into CI (dependency audit, SAST, secret scanning, IaC checks) are run or read in Step 1; their findings are out of scope for comments.
5. **Never quote a secret.** No comment, summary, research log, or command output you write contains a credential value. Refer to it by `path:line` and kind.
6. **Never attack anything.** Reproduction runs only inside the checkout's own test harness. No network requests to the target's deployments, no fuzzing of live endpoints, no exploit payloads beyond a local failing test.
7. **Every comment passes the gate.** All comment bodies and the summary must pass `review_gate.py` with exit code 0 before posting.
8. **Language: the user chooses; English is the default.** Same rule as the-judge: native, correct, full diacritics; verdict tokens, identifiers, and tool output stay verbatim.
9. **The first review is the whole review.** Everything visible in round 1 is raised in round 1. Later rounds verify resolution and raise only new 🔴.

## Severity and Verdict

| Severity     | Emoji | Definition                                                                                                                                                                                                   | Verdict effect  |
| ------------ | ----- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | --------------- |
| blocker      | 🔴    | A named attacker reaches an asset through a traced path with no control in the way: injection into a sink, authorization bypass, cross-tenant access, committed live credential, CI secret exfiltration, RCE | REQUEST_CHANGES |
| should-fix   | 🟠    | Real vulnerability needing a precondition the attacker does not control alone, or a weakened control with bounded impact                                                                                     | COMMENT         |
| nit          | 🟡    | Hardening gap against a standard the repo itself documents. Capped at 5 inline                                                                                                                               | No effect       |
| pre-existing | 🟣    | Vulnerability the PR did not introduce. Summary only, never inline                                                                                                                                           | No effect       |

Verdict mapping: any 🔴 present, REQUEST_CHANGES. Zero 🔴 and zero 🟠, APPROVE. Anything else, COMMENT. The own-PR and rejected-verdict fallbacks are the-judge's and are handled by `post_review.py`.

## Workflow

### Step 0: Resolve context

This copy runs unattended in CI. The prompt names the PR and the repository (`Review PR #<number> in <owner>/<repo>`): pass them to every call and never infer the PR from the checked-out branch. Your own login is `$JUDGE_BOT_LOGIN` (default `github-actions[bot]`). No human is watching: when a precondition fails (`gh` unauthenticated, PR not found, the-judge not installed next to this skill, gate still failing, submission rejected), stop and report the reason in the output; the job log carries it.

```bash
gh pr view <number> --repo <owner>/<repo> --json number,title,body,author,url,baseRefName,headRefName,additions,deletions,changedFiles
gh pr diff <number> --repo <owner>/<repo>
gh pr view <number> --repo <owner>/<repo> --json files --jq '.files[].path'
```

Classify every changed file as **core** or **mechanical** exactly as the-judge does. Lockfiles are mechanical for code review but **core for Pass E**: read their diff for new packages, registries, and resolved URLs.

Determine the round. Fetch your previous reviews on this PR: reviews authored by your login whose body carries the marker `<!-- the-sentinel -->`. the-judge reviews on the same PR carry a different marker and never count:

```bash
gh api --paginate 'repos/<owner>/<repo>/pulls/<number>/reviews?per_page=100' --jq '(env.JUDGE_BOT_LOGIN // "" | if . == "" then "github-actions[bot]" else . end) as $me | .[] | select(.user.login == $me and (.body | contains("<!-- the-sentinel -->"))) | {id, submitted_at, commit_id, body}'
```

The round is the number of such reviews plus one. No such review: this is round 1, run the full workflow. Otherwise follow the-judge's Convergence Contract (see below) against the ledger in the latest one.

### Step 1: Deterministic ladder

Detect the repo's security tooling from its CI config and manifests (dependency audit, SAST, secret scanning, IaC checks). Run what runs offline, or read the current output of what CI already ran. Never install a scanner, never pull remote rule packs, never run anything that uploads code. Record results; their findings are excluded from comments. If the repo has none, say so in the summary.

Then run both deterministic scans:

```bash
gh pr diff <number> --repo <owner>/<repo> | python3 ~/.claude/skills/the-judge/scripts/scan_bypasses.py
gh pr diff <number> --repo <owner>/<repo> | python3 ~/.claude/skills/the-sentinel/scripts/scan_security.py
```

`scan_bypasses.py` reports suppressions, TLS and type bypasses, and swallowed errors. `scan_security.py` reports security sinks on added lines: `secret` (value always printed as `[redacted]`), `cmd-exec`, `code-eval`, `deserialize`, `sql-build`, `xss-sink`, `weak-crypto`, `weak-random`, `jwt-bypass`, `debug-on`, `cors-wildcard`, `ci-injection`. Hits are candidates, not findings: each one gets a trace attempt in Step 3 and dies without one.

### Step 2: Mandatory research

Enumerate every external surface the diff touches: dependencies added or bumped (exact versions from the lockfile), frameworks whose security defaults the diff relies on (escaping, CSRF, CORS, cookie flags), parsers and crypto APIs called, and CI actions referenced. For each, consult current official sources: the package's security advisories (GitHub Advisory Database, OSV, the vendor's security page), release notes for the exact version, and the framework's security documentation. Log every URL with the claim it supports or refutes. If the diff touches zero external surfaces, state that.

### Step 3: Threat model and review passes

**Read `references/security-standards.md` now** (`~/.claude/skills/the-sentinel/references/security-standards.md`). Write the three-line threat model it defines (entry points, attacker, assets). Then run six passes over core files:

- **Pass A. Injection and unsafe execution**: SQL and NoSQL, shell, code eval, SSTI, path traversal, deserialization, XXE, SSRF with host control.
- **Pass B. Authentication, authorization, session**: missing checks on new entry points (compared with sibling handlers), IDOR and tenant scope, JWT and session flaws, CSRF exemptions, webhook signatures.
- **Pass C. Secrets, crypto, data exposure**: committed credentials, secrets and PII in logs, responses, URLs, or client bundles, weak password hashing, non-cryptographic randomness for security values.
- **Pass D. Client-side**: HTML sinks, `postMessage` origin checks, token storage, CORS with credentials.
- **Pass E. Supply chain and CI/CD**: new or bumped dependencies against advisories and typosquats, workflow triggers, expression injection, permissions, secrets reaching fork code.
- **Pass F. Weakened controls, claims, bypasses**: controls removed or loosened by the diff, security claims without a failing-then-passing test, every Step 1 scan hit.

If the diff exceeds roughly 400 changed lines in core files and the harness supports subagents, run the passes as parallel subagents; never make subagent support a requirement. Each pass produces candidates: claim, source, sink, missing control, tentative severity.

### Step 4: Verification pass

For each candidate, re-read every hop of the trace and confirm the control is really absent: check framework defaults (researched in Step 2), middleware registered elsewhere, validators on the model, and wrappers around the sink. Apply the hard exclusions. Kill anything without a complete trace; downgrade anything below 80 percent exploitability confidence to a 🟠 question. Deduplicate across passes and against scan hits.

- **Reproduce when feasible.** A 🔴 that can be demonstrated with a failing test inside the repo's own test harness gets `repro` evidence (command plus observed result). When a feasible reproduction fails to reproduce, the finding dies.
- **Low risk is not false positive.** Kill for lack of trace, downgrade for lack of impact, never conflate the two.

### Step 5: Write comments

**Read `~/.claude/skills/the-judge/references/comment-voice.md` now** and write under it. Security comments add one line to its shape, right after the first line: the trace, as `source path:line → sink path:line`, with the missing control named. The fix follows, as the codebase's own safe API first. A committed secret's fix always names both steps: rotate, then remove.

Produce `findings.json` in the-judge's schema (`language`, `round`, `carryover`, `verdict`, `summary`, `findings` with `id`, `path`, `line`, `severity`, `body`, `evidence`). Every 🔴 and 🟠 carries at least two `internal` evidence entries (source and sink) or one `repro` entry; external claims add an `external` entry with the advisory or documentation URL.

### Step 6: Gate

```bash
python3 ~/.claude/skills/the-judge/scripts/review_gate.py findings.json
```

Fix every reported violation and re-run until exit code 0.

### Step 7: Post

```bash
python3 ~/.claude/skills/the-judge/scripts/post_review.py findings.json --pr <number> --repo <owner>/<repo> --marker '<!-- the-sentinel -->'
```

Posts one review with the summary, verdict, and inline comments, appends the `<!-- the-sentinel -->` marker that Step 0 counts, and prints the review URL. Never omit `--marker`: without it the review carries the-judge's marker and corrupts the-judge's round count.

## Summary Body Template

```markdown
## TL;DR

One to three sentences: what the PR changes in security terms and the verdict with its reason. Must contain the verdict token verbatim.

## Threat model

Entry points touched (path:line), the weakest realistic attacker for each, the assets in reach. "No entry point or asset touched" when that is the case.

## Findings

| ID  | Severity | Location | Trace | Summary |
| --- | -------- | -------- | ----- | ------- |

## Resolution (round 2+)

| ID  | Status | Note |
| --- | ------ | ---- |

## Promote to lint rule

Findings that a SAST rule could catch next time (a banned sink, a missing decorator on a route class). For each: the rule and a one-line sketch of how to express it in the repo's scanner. Write "none" if empty.

## Research log

Advisory and documentation URLs, one per line, with the claim each supports or refutes. "no external surfaces touched" when that is the case.

## Checks run

Security tooling results and scan candidate counts, verbatim numbers: `scan_bypasses.py` and `scan_security.py` candidate counts, and how many survived verification.

## Skipped files

Mechanical files excluded, noting lockfiles read for Pass E.
```

## Convergence Contract

Identical to the-judge's Convergence Contract: round 1 is exhaustive; round N (N >= 2) is a resolution check of the previous ledger plus new 🔴 only; declined findings are re-argued at most once; by round 3 every open finding is fixed, converted to a follow-up issue, or escalated. In CI every push starts a round; round 4 and later post only the Resolution table and new 🔴 findings. The gate enforces the mechanical half. A 🔴 is resolved only when the fix closes the trace; a credential is resolved only when the PR or author confirms it was rotated, since removing it from the file leaves it valid.

## Examples

### Example 1: IDOR on a new route

User says: "security review this PR". The diff adds `GET /invoices/:id`.
Actions: threat model names an authenticated user of another tenant; Pass B compares the route with its siblings, which call `requireOwner(invoice)` (src/routes/orders.ts:41); the new handler loads by ID with no tenant filter (src/routes/invoices.ts:18). Verification confirms no middleware covers it. A local test fetching another tenant's invoice returns 200.
Result: one 🔴 with the trace and `repro` evidence, verdict REQUEST_CHANGES, fix reuses `requireOwner`.

### Example 2: scan hits that die

User says: "revise a seguranca desse PR". `scan_security.py` reports `cmd-exec` on a `shell=True` in `scripts/release.sh` wrapper and `weak-random` on `Math.random()` for a UI animation seed.
Actions: neither crosses a trust boundary; both die in Step 4 under the hard exclusions. No other candidate survives.
Result: APPROVE, the Checks run section reports 2 candidates, 0 surviving.

### Example 3: CI expression injection

User says: "run the-sentinel". A workflow step adds `run: echo "${{ github.event.pull_request.title }}"` in a job with `contents: write`.
Actions: Pass E traces the PR title (author-controlled) into a shell with a write token; the research log cites GitHub's security hardening guide for Actions.
Result: one 🔴, fix moves the value into `env:` and quotes it.

## Troubleshooting

### Error: the-judge scripts not found

Cause: the-sentinel reuses `~/.claude/skills/the-judge/scripts/` and `references/comment-voice.md`; only `skills/the-sentinel` was installed.
Solution: install both skill directories side by side, then re-run. In CI, stop and report the reason in the output.

### Error: review counted as the-judge's round

Cause: `post_review.py` was called without `--marker '<!-- the-sentinel -->'`.
Solution: always pass the marker as written in Step 7.

### Any other error

HTTP 422, unauthenticated `gh`, missing PR, and a gate that keeps failing are handled as in the-judge's Troubleshooting section.
