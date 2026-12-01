# Tests for skills/the-sentinel/scripts/scan_security.py. Sourced by tests/run.sh.
SENTINEL=$ROOT/skills/the-sentinel
# why: the fake key is spliced in by sed so the repo's own secret scanner does not flag this fixture.
FAKE_KEY=abcd1234efgh5678ijkl

# security_diff: one added line per category, plus removed and context lines that must not hit.
security_diff() {
  sed "s/@@KEY@@/$FAKE_KEY/" <<'DIFF'
diff --git a/app/views.py b/app/views.py
--- a/app/views.py
+++ b/app/views.py
@@ -10,3 +10,14 @@ def handler(request):
 context = 1
-subprocess.run(cmd, shell=True)
+subprocess.run(cmd, shell=True)
+result = eval(request.GET["expr"])
+obj = pickle.loads(request.body)
+cursor.execute(f"SELECT * FROM users WHERE id = {uid}")
+return mark_safe(request.GET["name"])
+digest = hashlib.md5(password.encode()).hexdigest()
+API_KEY = "@@KEY@@"
+token = jwt.decode(raw, options={"verify_signature": False})
+DEBUG = True
+match = pattern.exec(text)
+safe = yaml.safe_load(body)
diff --git a/.github/workflows/ci.yml b/.github/workflows/ci.yml
--- a/.github/workflows/ci.yml
+++ b/.github/workflows/ci.yml
@@ -1,1 +1,3 @@
 name: ci
+on: pull_request_target
+      - run: echo "${{ github.event.pull_request.title }}"
diff --git a/web/app.js b/web/app.js
--- a/web/app.js
+++ b/web/app.js
@@ -5,0 +5,3 @@
+el.innerHTML = location.hash;
+const id = Math.random().toString(36);
+res.setHeader("Access-Control-Allow-Origin", "*");
DIFF
}

scan() { security_diff | python3 "$SENTINEL/scripts/scan_security.py" 2>"$WORK/scan.err"; }

scan_security_categories_and_lines() {
  local out
  out=$(scan)
  echo "$out" | grep -qP '^app/views.py:11\tcmd-exec\t'
  echo "$out" | grep -qP '^app/views.py:12\tcode-eval\t'
  echo "$out" | grep -qP '^app/views.py:13\tdeserialize\t'
  echo "$out" | grep -qP '^app/views.py:14\tsql-build\t'
  echo "$out" | grep -qP '^app/views.py:15\txss-sink\t'
  echo "$out" | grep -qP '^app/views.py:16\tweak-crypto\t'
  echo "$out" | grep -qP '^app/views.py:17\tsecret\t'
  echo "$out" | grep -qP '^app/views.py:18\tjwt-bypass\t'
  echo "$out" | grep -qP '^app/views.py:19\tdebug-on\t'
  echo "$out" | grep -qP '^.github/workflows/ci.yml:2\tci-injection\t'
  echo "$out" | grep -qP '^.github/workflows/ci.yml:3\tci-injection\t'
  echo "$out" | grep -qP '^web/app.js:5\txss-sink\t'
  echo "$out" | grep -qP '^web/app.js:6\tweak-random\t'
  echo "$out" | grep -qP '^web/app.js:7\tcors-wildcard\t'
  [ "$(echo "$out" | wc -l)" -eq 14 ]
  grep -qx 'scan: 14 candidate(s)' "$WORK/scan.err"
}

scan_security_redacts_secrets() {
  local out
  out=$(scan)
  ! echo "$out" | grep -qF "$FAKE_KEY"
  echo "$out" | grep -qP '^app/views.py:17\tsecret\t\[redacted\]$'
}

scan_security_empty_diff_exits_0() {
  [ -z "$(python3 "$SENTINEL/scripts/scan_security.py" </dev/null 2>"$WORK/scan.err")" ]
  grep -qx 'scan: 0 candidate(s)' "$WORK/scan.err"
}

t "scan_security: one hit per category on added lines only" scan_security_categories_and_lines
t "scan_security: secret values never printed" scan_security_redacts_secrets
t "scan_security: empty diff prints nothing and exits 0" scan_security_empty_diff_exits_0
