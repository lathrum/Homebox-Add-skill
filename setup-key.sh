#!/usr/bin/env bash
# Mint a Homebox API key for the homebox-add skill and write it to ~/.claude/homebox.key.
# Prompts for credentials; nothing is echoed, logged, or passed on the command line.
# Re-run this when the key expires (the skill reports a 401).
set -euo pipefail

# Instance root, without /api/v1. Taken from HOMEBOX_URL (which carries the
# /api/v1 suffix), else from homebox_local.py, else prompted for.
BASE="${HOMEBOX_URL:-}"
BASE="${BASE%/}"; BASE="${BASE%/api/v1}"
if [[ -z "$BASE" && -f "$(dirname "$0")/homebox_local.py" ]]; then
  BASE=$(python3 -c '
import os, sys, re
sys.path.insert(0, os.path.dirname(os.path.abspath(sys.argv[1])))
from homebox_local import BASE
print(re.sub(r"/api/v1/?$", "", BASE.rstrip("/")))
' "$0" 2>/dev/null || true)
fi
[[ -n "$BASE" ]] || read -rp "Homebox base URL (e.g. https://homebox.example.com): " BASE
BASE="${BASE%/}"

KEYFILE="$HOME/.claude/homebox.key"
KEYNAME="${HOMEBOX_KEY_NAME:-claude-code}"

read -rp  "Homebox username (email): " HB_USER
read -rsp "Homebox password: " HB_PASS; echo

# Login. Credentials go through the environment, not argv, so they stay out of ps.
TOKEN=$(HB_USER="$HB_USER" HB_PASS="$HB_PASS" BASE="$BASE" python3 -c '
import json, os, urllib.request
body = json.dumps({"username": os.environ["HB_USER"],
                   "password": os.environ["HB_PASS"],
                   "stayLoggedIn": False}).encode()
req = urllib.request.Request(os.environ["BASE"] + "/api/v1/users/login", data=body,
                             headers={"Content-Type": "application/json"})
print(json.load(urllib.request.urlopen(req))["token"])
' 2>/dev/null) || { echo "Login failed - check username/password." >&2; exit 1; }
unset HB_PASS

# Homebox has returned the token both bare and "Bearer "-prefixed across versions.
AUTH="$TOKEN"
[[ "$AUTH" == Bearer* ]] || AUTH="Bearer $TOKEN"

EXPIRES=$(date -u -d '+10 years' +%Y-%m-%dT%H:%M:%SZ)

umask 077
mkdir -p "$(dirname "$KEYFILE")"
curl -fsS -X POST "$BASE/api/v1/users/self/api-keys" \
     -H "Authorization: $AUTH" -H "Content-Type: application/json" \
     -d "{\"name\":\"$KEYNAME\",\"expiresAt\":\"$EXPIRES\"}" \
  | python3 -c 'import json,sys; sys.stdout.write(json.load(sys.stdin)["token"])' > "$KEYFILE"
chmod 600 "$KEYFILE"

[[ -s "$KEYFILE" ]] || { echo "No token written - check the response above." >&2; exit 1; }

STATUS=$(curl -s -o /dev/null -w '%{http_code}' \
  -H "Authorization: Bearer $(cat "$KEYFILE")" "$BASE/api/v1/entities")
if [[ "$STATUS" == "200" ]]; then
  echo "OK - key written to $KEYFILE (mode 600, expires $EXPIRES) and verified against /entities."
else
  echo "Key written but /entities returned HTTP $STATUS - not usable yet." >&2
  exit 1
fi
