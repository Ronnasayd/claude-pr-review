# Tests for skills/the-sentinel/SKILL.md. Sourced by tests/run.sh.

# sentinel_reviews_fixture: a the-judge bot review, two the-sentinel bot reviews, one the-sentinel review by another user.
sentinel_reviews_fixture() {
  cat <<'JSON'
[{"id": 1, "submitted_at": "2026-01-01T00:00:00Z", "commit_id": "aaa", "user": {"login": "github-actions[bot]"}, "body": "r1\n\n<!-- the-sentinel -->"},
 {"id": 2, "submitted_at": "2026-01-02T00:00:00Z", "commit_id": "bbb", "user": {"login": "github-actions[bot]"}, "body": "judge\n\n<!-- the-judge -->"},
 {"id": 3, "submitted_at": "2026-01-03T00:00:00Z", "commit_id": "ccc", "user": {"login": "alice"}, "body": "<!-- the-sentinel -->"},
 {"id": 4, "submitted_at": "2026-01-04T00:00:00Z", "commit_id": "ddd", "user": {"login": "github-actions[bot]"}, "body": "r2\n\n<!-- the-sentinel -->"}]
JSON
}

SENTINEL_MD=$ROOT/skills/the-sentinel/SKILL.md

sentinel_frontmatter() {
  [ "$(sed -n 1p "$SENTINEL_MD")" = --- ]
  grep -qx 'name: the-sentinel' "$SENTINEL_MD"
  grep -q '^description: .*Use when' "$SENTINEL_MD"
  grep -q '^description: .*Do NOT use' "$SENTINEL_MD"
}

# sentinel_round_filter: the jq filter Step 0 passes to `gh api --paginate ... --jq`.
sentinel_round_filter() { sed -n "s/^gh api --paginate .* --jq '\(.*\)'$/\1/p" "$SENTINEL_MD"; }

sentinel_round_counts_only_its_marker() {
  local flt
  flt=$(sentinel_round_filter)
  [ -n "$flt" ]
  # why: a the-judge review on the same PR must not advance the-sentinel's round.
  [ -z "$(sentinel_reviews_fixture | jq '[.[] | select(.id == 2)]' | env -u JUDGE_BOT_LOGIN jq -c "$flt")" ]
  [ "$(sentinel_reviews_fixture | env -u JUDGE_BOT_LOGIN jq -c "$flt" | jq -r .commit_id | tr '\n' ' ')" = "aaa ddd " ]
  [ "$(sentinel_reviews_fixture | JUDGE_BOT_LOGIN=alice jq -c "$flt" | jq -r .commit_id)" = ccc ]
  grep -qF 'The round is the number of such reviews plus one.' "$SENTINEL_MD"
}

sentinel_scripts_absolute_and_marked() {
  ! grep -q 'python3 scripts/' "$SENTINEL_MD"
  grep -qF '| python3 ~/.claude/skills/the-judge/scripts/scan_bypasses.py' "$SENTINEL_MD"
  grep -qF '| python3 ~/.claude/skills/the-sentinel/scripts/scan_security.py' "$SENTINEL_MD"
  grep -qF 'python3 ~/.claude/skills/the-judge/scripts/review_gate.py findings.json' "$SENTINEL_MD"
  grep -qF "python3 ~/.claude/skills/the-judge/scripts/post_review.py findings.json --pr <number> --repo <owner>/<repo> --marker '<!-- the-sentinel -->'" "$SENTINEL_MD"
  [ "$(grep -c '^gh pr ' "$SENTINEL_MD")" -eq "$(grep -c '^gh pr .*--repo <owner>/<repo>' "$SENTINEL_MD")" ]
}

sentinel_unattended() {
  ! grep -qi 'ask the user' "$SENTINEL_MD"
  ! grep -q 'gh api user' "$SENTINEL_MD"
  grep -qF 'stop and report the reason in the output; the job log carries it' "$SENTINEL_MD"
}

# sentinel_referenced_files_exist: every ~/.claude/skills/<skill>/<path> the skill names exists in this repo.
sentinel_referenced_files_exist() {
  local ref n=0
  while read -r ref; do
    [ -f "$ROOT/skills/${ref#\~/.claude/skills/}" ] || { echo "missing: $ref"; return 1; }
    n=$((n + 1))
  done < <(grep -oE '~/\.claude/skills/[a-z-]+/[a-z/_-]+\.(md|py)' "$SENTINEL_MD" | sort -u)
  [ "$n" -ge 6 ]
  [ -f "$ROOT/skills/the-sentinel/references/security-standards.md" ]
}

t "sentinel: frontmatter names skill and triggers" sentinel_frontmatter
t "sentinel: round counts only the-sentinel marker" sentinel_round_counts_only_its_marker
t "sentinel: scripts by absolute path, post passes marker" sentinel_scripts_absolute_and_marked
t "sentinel: runs unattended" sentinel_unattended
t "sentinel: referenced skill files exist" sentinel_referenced_files_exist
