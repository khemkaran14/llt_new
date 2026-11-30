#!/usr/bin/env bash
# Adds (or replaces) your Razorpay keys so premium biodata and invitation
# designs can be bought. Runs ON THE VPS as root:
#
#   bash /root/livelifetricks/deploy/set-razorpay-keys.sh
#
# Get the keys from the Razorpay dashboard: Account & Settings → API Keys.
# Use TEST keys (rzp_test_…) first, then run this again with LIVE keys
# (rzp_live_…) once your Razorpay account is activated.
set -euo pipefail

ENV_FILE="${ENV_FILE:-/root/livelifetricks-api.env}"
fail() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || fail "Run this as root."
[ -f "$ENV_FILE" ] || fail "$ENV_FILE not found. Run deploy/setup-server.sh first."

echo "Razorpay keys are in your dashboard: Account & Settings → API Keys."
read -r -p "Key Id (starts with rzp_test_ or rzp_live_): " KEY_ID
KEY_ID="$(printf '%s' "$KEY_ID" | tr -d '[:space:]')"
[[ "$KEY_ID" =~ ^rzp_(test|live)_[A-Za-z0-9]+$ ]] || fail "That doesn't look like a Razorpay Key Id."
read -r -s -p "Key Secret (hidden as you type): " KEY_SECRET; echo
KEY_SECRET="$(printf '%s' "$KEY_SECRET" | tr -d '[:space:]')"
[[ "$KEY_SECRET" =~ ^[A-Za-z0-9]+$ ]] || fail "The Key Secret should be letters and numbers only."

echo "Checking the keys with Razorpay…"
code="$(curl -s -o /dev/null -w '%{http_code}' -u "$KEY_ID:$KEY_SECRET" 'https://api.razorpay.com/v1/orders?count=1' || true)"
case "$code" in
  200) echo "    Keys work." ;;
  401) fail "Razorpay rejected these keys. Copy them again (regenerate the secret if you lost it)." ;;
  *)   fail "Couldn't reach Razorpay (HTTP $code). Check the VPS internet connection and try again." ;;
esac

echo
echo "Optional: webhook secret. It marks orders as paid even if the buyer closes the page."
echo "Razorpay dashboard → Webhooks → Add: URL https://livelifetricks.com/api/biodata/webhook,"
echo "event payment.captured, and choose a secret. Press Enter to skip for now."
read -r -s -p "Webhook secret (hidden, optional): " HOOK; echo
HOOK="$(printf '%s' "$HOOK" | tr -d '[:space:]')"

# Rewrite the settings file without the old values, then add the new ones
cp "$ENV_FILE" "$ENV_FILE.bak"
tmp="$(mktemp)"
grep -v -E '^(RAZORPAY_KEY_ID|RAZORPAY_KEY_SECRET|DEV_PAYMENTS)=' "$ENV_FILE" | { if [ -n "$HOOK" ]; then grep -v '^RAZORPAY_WEBHOOK_SECRET='; else cat; fi; } > "$tmp" || true
{
  echo "RAZORPAY_KEY_ID=$KEY_ID"
  echo "RAZORPAY_KEY_SECRET=$KEY_SECRET"
  [ -n "$HOOK" ] && echo "RAZORPAY_WEBHOOK_SECRET=$HOOK"
} >> "$tmp"
mv "$tmp" "$ENV_FILE"
chmod 600 "$ENV_FILE"

systemctl restart llt-api
sleep 2
PORT="$(grep -E '^PORT=' "$ENV_FILE" | cut -d= -f2)"; PORT="${PORT:-3077}"
if curl -fsS "http://127.0.0.1:$PORT/api/biodata/config" | grep -q '"payments":true'; then
  echo
  if [[ "$KEY_ID" == rzp_test_* ]]; then
    echo "Done: payments are ON in TEST mode. Try buying a premium design; pay with UPI ID success@razorpay."
    echo "When Razorpay activates your account, run this script again with your rzp_live_ keys."
  else
    echo "Done: payments are LIVE. Buyers can now pay for premium designs."
  fi
else
  journalctl -u llt-api -n 20 --no-pager
  fail "The server restarted but payments aren't on. Old settings saved in $ENV_FILE.bak."
fi
