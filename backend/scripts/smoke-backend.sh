#!/usr/bin/env bash
# Smoke test for the backend on its own (no gateway, no token).
# Usage: ./scripts/smoke-backend.sh [base-url] [management-url]
#   defaults: http://localhost:8080  http://localhost:8081
set -u
BASE="${1:-http://localhost:8080}"
MGMT="${2:-http://localhost:8081}"
pass=0; fail=0

check() { # name expected-status method url [json-body]
  local name="$1" want="$2" method="$3" url="$4" body="${5:-}"
  local got
  if [ -n "$body" ]; then
    got=$(curl -s -o /dev/null -w '%{http_code}' -X "$method" -H 'Content-Type: application/json' -d "$body" "$url")
  else
    got=$(curl -s -o /dev/null -w '%{http_code}' -X "$method" "$url")
  fi
  if [ "$got" = "$want" ]; then
    printf 'PASS  %-34s %s\n' "$name" "$got"; pass=$((pass + 1))
  else
    printf 'FAIL  %-34s expected %s, got %s\n' "$name" "$want" "$got"; fail=$((fail + 1))
  fi
}

curl -s -X POST "$BASE/internal/reset" > /dev/null

check "health (management port)"       200 GET    "$MGMT/actuator/health"
check "prometheus (management port)"   200 GET    "$MGMT/actuator/prometheus"
check "ping"                           200 GET    "$BASE/api/ping"
check "LIST items"                     200 GET    "$BASE/api/items?page=0&size=20"
check "LIST oversized page"            400 GET    "$BASE/api/items?size=5000"
check "READ item"                      200 GET    "$BASE/api/items/1"
check "READ missing item"              404 GET    "$BASE/api/items/999999"
check "CREATE item"                    201 POST   "$BASE/api/items" '{"name":"Smoke","price":1.50}'
check "CREATE invalid body"            400 POST   "$BASE/api/items" '{"price":-1}'
check "COMPUTE"                        200 GET    "$BASE/api/compute?iterations=2000"
check "orders for user1"               200 GET    "$BASE/api/users/user1/orders"
check "admin stats"                    200 GET    "$BASE/api/admin/stats"
check "unknown route"                  404 GET    "$BASE/api/v0/legacy"
check "actuator NOT on API port"       404 GET    "$BASE/actuator/health"

echo "Backend headers:"
curl -s -D - -o /dev/null "$BASE/api/ping" | grep -i -E '^x-(served-by|backend-time-ms)'

curl -s -X POST "$BASE/internal/reset" > /dev/null
echo "----"
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
