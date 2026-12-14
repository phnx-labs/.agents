#!/usr/bin/env bash
# Asserts the injected catalog: every bundle name, never a description or a value,
# no harness worker bundles, and silence when there is nothing to report.
# `secrets` and `browser` are PATH stubs. The real CLI must not run here: on macOS
# it writes to the login keychain whatever HOME and SECRETS_HOME say, so this test
# used to leave a fake stripe.com bundle in the owner's own store.
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/../10-inject-credentials-catalog.py"
SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
pass=0 fail=0
check() {
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); echo "ok   - $1"
  else fail=$((fail + 1)); echo "FAIL - $1: expected [$3], got [$2]"; fi
}
has() { case "$1" in *"$2"*) echo yes ;; *) echo no ;; esac; }

mkdir -p "$SANDBOX/bin"
cat > "$SANDBOX/bin/secrets" <<'STUB'
#!/usr/bin/env bash
[ "$*" = "list --json" ] && printf '%s\n' "$STUB_BUNDLES"
STUB
printf '#!/usr/bin/env bash\necho "[]"\n' > "$SANDBOX/bin/browser"
chmod +x "$SANDBOX/bin/secrets" "$SANDBOX/bin/browser"
export PATH="$SANDBOX/bin:$PATH" STUB_BUNDLES='[]'

out=$(python3 "$HOOK" </dev/null); rc=$?
check "empty store -> exit 0" "$rc" "0"
check "empty store -> silent" "$out" ""

export STUB_BUNDLES='[{"name":"stripe.com","keys":2,"description":"Stripe test account","value":"placeholder"},{"name":"linear.app","keys":0,"description":null},{"name":"__codex__","keys":1}]'

out=$(python3 "$HOOK" </dev/null); rc=$?
check "exit 0" "$rc" "0"
check "header present" "$(has "$out" "## Credentials you can reach")" "yes"
check "bundles listed by name" "$(has "$out" "linear.app, stripe.com")" "yes"
check "descriptions left out" "$(has "$out" "Stripe test account")" "no"
check "harness worker bundle omitted" "$(has "$out" "__codex__")" "no"
check "no value leaks" "$(has "$out" "placeholder")" "no"
check "tells the agent how to use it" "$(has "$out" "secrets exec <bundle> -- <cmd>")" "yes"

# No cap: the last of 120 bundles is as findable as the first.
r=$(python3 -c '
import importlib.util
spec = importlib.util.spec_from_file_location("inj", "'"$HOOK"'")
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(m.render({"bundles": [{"name": f"b{i}.com", "keys": 1, "description": ""} for i in range(120)], "logins": []}, "box"))
')
check "every bundle is named" "$(has "$r" "b119.com")" "yes"

# Signed-in browser profiles render as profile: service as account (pure logic;
# the live source is `browser profiles logins --json`).
r=$(python3 -c '
import importlib.util
spec = importlib.util.spec_from_file_location("inj", "'"$HOOK"'")
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(m.render({"bundles": [], "logins": [
  {"profile": "work", "service": "github", "account": "octo"},
  {"profile": "work", "service": "google", "account": ""}]}, "box"))
')
check "browser logins grouped per profile" \
  "$(has "$r" "- work: github as octo, google")" "yes"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
