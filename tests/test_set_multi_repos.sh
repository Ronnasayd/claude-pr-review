# Tests for scripts/set-claude-multi-repos.sh. Sourced by tests/run.sh.

# multi <missing-repo> [branch-exists]: runs the script against a stub gh where only
# <missing-repo> lacks claude-review.yml and only $MISSING_SEC (default none) lacks
# claude-security-review.yml; argv of every gh call lands in $WORK/multi.log.
# The stub serves each caller file as `name: <file>`.
multi() {
  mkdir -p "$WORK/multibin"
  : >"$WORK/multi.log"
  cat >"$WORK/multibin/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$MULTI_LOG"
case "$*" in
  "api repos/Ronnasayd/claude-pr-review/contents/caller/"*) f=${2#*caller/}; echo "name: ${f%%\?*}" ;;
  "api repos/$MISSING/contents/.github/workflows/claude-review.yml"*) exit 1 ;;
  "api repos/$MISSING_SEC/contents/.github/workflows/claude-security-review.yml"*) exit 1 ;;
  "api repos/"*"/branches/"*) [ -n "$BRANCH_EXISTS" ] || exit 1 ;;
  "api repos/"*" --jq .default_branch") echo main ;;
  "api repos/"*"/git/ref/heads/main --jq .object.sha") echo abc123 ;;
  "api -X PUT repos/"*"/actions/permissions/workflow "*) [ -z "$PERM_FAIL" ] || exit 1 ;;
esac
EOF
  chmod +x "$WORK/multibin/gh"
  PATH="$WORK/multibin:$PATH" MULTI_LOG="$WORK/multi.log" MISSING="$1" MISSING_SEC="${MISSING_SEC:-}" BRANCH_EXISTS="${2:-}" PERM_FAIL="${PERM_FAIL:-}" \
    CLAUDE_TOKENS=tok bash "$ROOT/scripts/set-claude-multi-repos.sh"
}

# why: the repo list grows; counting it from the script keeps the per-repo assertions in step with it.
repo_count() { awk '/^repos=\(/ { f = 1; next } f && /^\)/ { exit } f && NF { n++ } END { print n }' "$ROOT/scripts/set-claude-multi-repos.sh"; }

multi_opens_pr_only_where_missing() {
  multi Ronnasayd/dotfiles
  [ "$(grep -c '^secret set CLAUDE_TOKENS --body tok --repo ' "$WORK/multi.log")" -eq "$(repo_count)" ]
  grep -qx 'api repos/Ronnasayd/dotfiles/git/refs -f ref=refs/heads/add-claude-review -f sha=abc123 --silent' "$WORK/multi.log"
  [ "$(grep -c -- '-X PUT repos/.*/contents/' "$WORK/multi.log")" -eq 1 ]
  grep -q -- "-X PUT repos/Ronnasayd/dotfiles/contents/.github/workflows/claude-review.yml .*-f content=$(printf 'name: claude-review.yml\n' | base64 -w0) -f branch=add-claude-review" "$WORK/multi.log"
  [ "$(grep -c '^pr create' "$WORK/multi.log")" -eq 1 ]
  grep -q '^pr create --repo Ronnasayd/dotfiles --base main --head add-claude-review ' "$WORK/multi.log"
}

multi_skips_when_branch_exists() {
  multi Ronnasayd/dotfiles yes
  ! grep -q -- '-X PUT repos/.*/contents/' "$WORK/multi.log"
  ! grep -q '^pr create' "$WORK/multi.log"
}

multi_allows_bot_approvals_on_every_repo() {
  multi Ronnasayd/dotfiles
  [ "$(grep -c '^api -X PUT repos/Ronnasayd/[^/]*/actions/permissions/workflow -F can_approve_pull_request_reviews=true --silent$' "$WORK/multi.log")" -eq "$(repo_count)" ]
}

multi_continues_when_approval_setting_is_rejected() {
  PERM_FAIL=yes multi Ronnasayd/dotfiles 2>"$WORK/multi.err"
  [ "$(grep -c '^secret set CLAUDE_TOKENS' "$WORK/multi.log")" -eq "$(repo_count)" ]
  grep -q '^pr create --repo Ronnasayd/dotfiles ' "$WORK/multi.log"
  [ "$(grep -c 'can_approve_pull_request_reviews' "$WORK/multi.err")" -eq "$(repo_count)" ]
}

multi_installs_security_workflow_where_missing() {
  MISSING_SEC=Ronnasayd/aipp multi Ronnasayd/dotfiles
  [ "$(grep -c '^secret set CLAUDE_TOKENS' "$WORK/multi.log")" -eq "$(repo_count)" ]
  grep -qx 'api repos/Ronnasayd/aipp/git/refs -f ref=refs/heads/add-claude-security-review -f sha=abc123 --silent' "$WORK/multi.log"
  grep -q -- "-X PUT repos/Ronnasayd/aipp/contents/.github/workflows/claude-security-review.yml .*-f content=$(printf 'name: claude-security-review.yml\n' | base64 -w0) -f branch=add-claude-security-review" "$WORK/multi.log"
  grep -q '^pr create --repo Ronnasayd/aipp --base main --head add-claude-security-review --title chore(ci): add Claude security review workflow ' "$WORK/multi.log"
  ! grep -q -- '-X PUT repos/Ronnasayd/aipp/contents/.github/workflows/claude-review.yml' "$WORK/multi.log"
  [ "$(grep -c '^pr create' "$WORK/multi.log")" -eq 2 ]
}

multi_installs_both_workflows_on_one_repo() {
  MISSING_SEC=Ronnasayd/dotfiles multi Ronnasayd/dotfiles
  grep -q '^pr create --repo Ronnasayd/dotfiles --base main --head add-claude-review ' "$WORK/multi.log"
  grep -q '^pr create --repo Ronnasayd/dotfiles --base main --head add-claude-security-review ' "$WORK/multi.log"
  [ "$(grep -c '^pr create' "$WORK/multi.log")" -eq 2 ]
}

t "set_multi_repos: installs security workflow where missing" multi_installs_security_workflow_where_missing
t "set_multi_repos: installs both workflows on one repo as two PRs" multi_installs_both_workflows_on_one_repo
t "set_multi_repos: allows Actions to approve PRs on every repo" multi_allows_bot_approvals_on_every_repo
t "set_multi_repos: keeps going when the approval setting is rejected" multi_continues_when_approval_setting_is_rejected
t "set_multi_repos: opens install PR only where workflow is missing" multi_opens_pr_only_where_missing
t "set_multi_repos: skips repo whose install branch already exists" multi_skips_when_branch_exists
