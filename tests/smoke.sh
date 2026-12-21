#!/usr/bin/env bash
# Simple smoke test for Robot Shop.
# Hits every service through the web (nginx) entry point and fails if any check fails.
#
# Usage:
#   ./tests/smoke.sh                          # defaults to http://localhost:8080
#   ./tests/smoke.sh https://shop.example.com

BASE_URL="${1:-${BASE_URL:-http://localhost:8080}}"
FAILED=0

# check <name> <path> [text the response body must contain]
check() {
  local name="$1" path="$2" expect="$3"
  local body status

  # Retry a few times so the test tolerates services that are still starting
  for attempt in 1 2 3 4 5; do
    body=$(curl -s -m 10 -w '\n%{http_code}' "$BASE_URL$path")
    status="${body##*$'\n'}"
    body="${body%$'\n'*}"
    [[ "$status" == "200" ]] && break
    sleep 3
  done

  if [[ "$status" != "200" ]]; then
    echo "FAIL  $name  ($path) -> HTTP $status"
    FAILED=1
  elif [[ -n "$expect" && "$body" != *"$expect"* ]]; then
    echo "FAIL  $name  ($path) -> response missing '$expect'"
    FAILED=1
  else
    echo "PASS  $name"
  fi
}

echo "Smoke testing $BASE_URL"
echo "-----------------------------------------"
check "web homepage"        "/"                           "<html"
# Node services return 200 even when their DB is down, so check the DB flag too
check "catalogue + mongo"   "/api/catalogue/health"       '"mongo":true'
check "catalogue products"  "/api/catalogue/products"     '"sku"'
check "user + mongo"        "/api/user/health"            '"mongo":true'
check "cart + redis"        "/api/cart/health"            '"redis":true'
check "shipping"            "/api/shipping/health"        "OK"
check "shipping + mysql"    "/api/shipping/codes"         '"code"'
check "payment"             "/api/payment/health"         "OK"
check "ratings + mysql"     "/api/ratings/_health"        '"pdo_connectivity":true'
echo "-----------------------------------------"

if [[ $FAILED -ne 0 ]]; then
  echo "Smoke test FAILED"
  exit 1
fi
echo "Smoke test PASSED"
