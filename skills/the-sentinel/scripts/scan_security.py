#!/usr/bin/env python3
"""Print security-sink candidates found on lines a unified diff adds.

Usage: gh pr diff N --repo owner/repo | scan_security.py
Output: one `path:line<TAB>category<TAB>content` per hit; the count goes to stderr.
"""

# invariant: hits are candidates for the review passes, never findings; always
# exit 0 so a detector cannot block the review.

# hazard: CI logs are public on public repositories, so a hit in a REDACTED
# category prints [redacted], never the matched line.

# why: the diff walk is not shared with the-judge's scan_bypasses.py because
# that file is pinned byte-for-byte to the upstream skill.
from collections.abc import Iterable, Iterator
import re
import sys

REDACTED = ("secret",)
SINKS = [
    (
        "secret",
        re.compile(
            r"(?i)\b[\w-]*(api[_-]?key|secret|passw(or)?d|token|private[_-]?key)[\w-]*[\"']?\s*[:=]\s*[\"'][^\"'\s]{8,}[\"']"
            r"|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----"
            r"|\bgh[pousr]_[A-Za-z0-9]{36,}|\bxox[abprs]-[A-Za-z0-9-]{10,}|\bsk-[A-Za-z0-9_-]{20,}"
        ),
    ),
    (
        "cmd-exec",
        re.compile(
            r"shell\s*=\s*True|shell:\s*true|\bos\.(system|popen)\s*\(|\bchild_process\b"
            r"|\bexecSync\s*\(|Runtime\.getRuntime\(\)\.exec"
        ),
    ),
    ("code-eval", re.compile(r"(?<![.\w])(eval|exec)\s*\(|\bnew\s+Function\s*\(")),
    (
        "deserialize",
        re.compile(
            r"\b(c?[Pp]ickle|marshal)\.loads?\s*\(|\byaml\.(load|unsafe_load)\s*\(|\btorch\.load\s*\("
            r"|\bObjectInputStream\b|\bunserialize\s*\(|\bBinaryFormatter\b"
        ),
    ),
    (
        "sql-build",
        re.compile(
            r"\.(execute|executemany|raw|query|exec_driver_sql)\s*\(\s*"
            r"(f[\"']|[\"'][^\"']*[\"']\s*(%|\+|\.format)|`[^`]*\$\{)"
            r"|\btext\s*\(\s*f[\"']"
        ),
    ),
    (
        "xss-sink",
        re.compile(
            r"\.(innerHTML|outerHTML)\s*\+?=|\bdocument\.write(ln)?\s*\(|\binsertAdjacentHTML\s*\("
            r"|\bv-html\b|\|\s*safe\b|\bmark_safe\s*\(|\bMarkup\s*\(|\{\{\{"
        ),
    ),
    (
        "weak-crypto",
        re.compile(
            r"\bhashlib\.(md5|sha1)\s*\(|createHash\s*\(\s*[\"'](md5|sha1)[\"']|\bMODE_ECB\b|\bRC4\b"
            r"|MessageDigest\.getInstance\s*\(\s*[\"'](MD5|SHA-?1)[\"']"
        ),
    ),
    (
        "weak-random",
        re.compile(
            r"\bMath\.random\s*\(|\brandom\.(random|randint|randrange|choice|choices|getrandbits)\s*\(|\"math/rand\""
        ),
    ),
    (
        "jwt-bypass",
        re.compile(
            r"verify_signature[\"']?\s*:\s*False|algorithms\s*[=:]\s*\[?\s*[\"']none[\"']|ignoreExpiration\s*:\s*true"
        ),
    ),
    ("debug-on", re.compile(r"^\s*DEBUG\s*=\s*True\b|\.run\([^)]*\bdebug\s*=\s*True")),
    (
        "cors-wildcard",
        re.compile(
            r"Access-Control-Allow-Origin[\"']?\s*[,:]\s*[\"']\*[\"']|allow_origins\s*=\s*\[\s*[\"']\*[\"']"
            r"|\borigin\s*:\s*[\"']\*[\"']"
        ),
    ),
    (
        "ci-injection",
        re.compile(
            r"\bpull_request_target\b|permissions:\s*write-all"
            r"|\$\{\{\s*github\.(head_ref|event\.[\w.]*\.(title|body|head_ref|ref|label|message|name|email|default_branch))\s*\}\}"
        ),
    ),
]

FILE_RE = re.compile(r"^\+\+\+ b/(.+)$")
HUNK_RE = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@")


def added_lines(diff: Iterable[str]) -> Iterator[tuple[str, int, str]]:
    """Yield every line a unified diff adds.

    Args:
        diff: Lines of a unified diff.

    Yields:
        The new-side path, the new-side line number and the added content.
    """
    path, line_no = None, 0
    for raw in diff:
        line = raw.rstrip("\n")
        if m := FILE_RE.match(line):
            path = m.group(1)
        elif m := HUNK_RE.match(line):
            line_no = int(m.group(1))
        elif path is None or line.startswith(("-", "\\")):
            continue
        elif line.startswith("+"):
            yield path, line_no, line[1:]
            line_no += 1
        else:
            line_no += 1


def classify(content: str) -> str | None:
    """Return the first sink category whose pattern matches, if any.

    Args:
        content: One added source line.

    Returns:
        The category name, or None when nothing matches.
    """
    return next((cat for cat, rx in SINKS if rx.search(content)), None)


def main() -> int:
    """Scan the diff on stdin and print one line per candidate.

    Returns:
        Always 0, so a detector cannot block the review.
    """
    hits = 0
    for path, line_no, content in added_lines(sys.stdin):
        category = classify(content)
        if category is None:
            continue
        shown = "[redacted]" if category in REDACTED else content.strip()[:160]
        sys.stdout.write(f"{path}:{line_no}\t{category}\t{shown}\n")
        hits += 1
    sys.stderr.write(f"scan: {hits} candidate(s)\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
