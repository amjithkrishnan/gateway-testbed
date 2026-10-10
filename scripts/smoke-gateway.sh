#!/usr/bin/env bash
# Gateway smoke test: the same checks for every gateway (AWS API Gateway, Kong, SCG).
# Run it inside the VPC (test instance or load generator), next to get-token.sh.
#
#   ./smoke-gateway.sh <base-url> [label]
#   ./smoke-gateway.sh https://abc123.execute-api.eu-west-1.amazonaws.com/v1 apigw
#   ./smoke-gateway.sh https://kong.testbed.internal:8443 kong
#
# REQUIRED checks must pass for the "Done when" of each gateway phase.
# INFO checks record how the gateway behaves for controls that may not be native
# (API1 owner check, API3 body validation); either outcome is a valid finding.
set -uo pipefail
BASE="${1:?usage: smoke-gateway.sh <base-url> [label]}"
LABEL="${2:-gateway}"
HERE="$(cd "$(dirname "$0")" && pwd)"
BASE="${BASE%/}"
# -k: Kong and Spring Cloud Gateway use the test-bed's self-signed certificate.
CURL=(curl -sk -o /dev/null -w '%{http_code}' --max-time 15)

pass=0; fail=0
OUT="smoke_${LABEL}_$(date +%Y%m%d-%H%M%S).csv"
echo "case,kind,description,expected,got,result" > "$OUT"

record() {  # record <case> <kind> <desc> <expected-regex> <got>
  local res
  if [[ "$5" =~ ^($4)$ ]]; then res=PASS; else res=FAIL; fi
  if [[ "$2" == INFO ]]; then
    printf '  INFO  %-4s %-58s got %s\n' "$1" "$3" "$5"
    res=INFO
  elif [[ $res == PASS ]]; then
    printf '  PASS  %-4s %-58s got %s\n' "$1" "$3" "$5"; pass=$((pass+1))
  else
    printf '  FAIL  %-4s %-58s got %s (expected %s)\n' "$1" "$3" "$5" "$4"; fail=$((fail+1))
  fi
  echo "$1,$2,\"$3\",$4,$5,$res" >> "$OUT"
}

echo "Getting tokens (one per identity, reused for every check)..."
R=$("$HERE/get-token.sh" reader) || { echo "token failed: reader"; exit 1; }
W=$("$HERE/get-token.sh" writer) || { echo "token failed: writer"; exit 1; }
A=$("$HERE/get-token.sh" admin)  || { echo "token failed: admin";  exit 1; }
U1=$("$HERE/get-token.sh" user1) || { echo "token failed: user1";  exit 1; }

# Tampered token: change the first character of the signature.
SIG="${R##*.}"; HEAD="${R%.*}"
if [[ "${SIG:0:1}" == "A" ]]; then T_BAD="$HEAD.B${SIG:1}"; else T_BAD="$HEAD.A${SIG:1}"; fi

auth() { echo "Authorization: Bearer $1"; }
JSON='Content-Type: application/json'

echo "Smoke test against $BASE ($LABEL)"
echo "--- routing and authentication (API2)"
record G01 REQ "GET /api/ping, no token (public health route)"        200 "$("${CURL[@]}" "$BASE/api/ping")"
record G02 REQ "GET /api/items, no token"                              401 "$("${CURL[@]}" "$BASE/api/items")"
record G03 REQ "GET /api/items, malformed token"                       '401|403' "$("${CURL[@]}" -H "$(auth not.a.jwt)" "$BASE/api/items")"
record G04 REQ "GET /api/items, tampered signature"                    '401|403' "$("${CURL[@]}" -H "$(auth "$T_BAD")" "$BASE/api/items")"
record G05 REQ "GET /api/items?size=5, reader"                         200 "$("${CURL[@]}" -H "$(auth "$R")" "$BASE/api/items?size=5")"
record G06 REQ "GET /api/items/1, reader"                              200 "$("${CURL[@]}" -H "$(auth "$R")" "$BASE/api/items/1")"
record G07 REQ "GET /api/compute?iterations=100, reader"               200 "$("${CURL[@]}" -H "$(auth "$R")" "$BASE/api/compute?iterations=100")"
record G08 REQ "POST /api/items valid body, writer"                    201 "$("${CURL[@]}" -X POST -H "$(auth "$W")" -H "$JSON" -d '{"name":"smoke","price":1.5}' "$BASE/api/items")"

echo "--- function-level authorisation (API5)"
record G09 REQ "POST /api/items, reader (no items.write)"              '401|403' "$("${CURL[@]}" -X POST -H "$(auth "$R")" -H "$JSON" -d '{"name":"x","price":1}' "$BASE/api/items")"
record G10 REQ "GET /api/admin/stats, writer (no admin)"               '401|403' "$("${CURL[@]}" -H "$(auth "$W")" "$BASE/api/admin/stats")"
record G11 REQ "GET /api/admin/stats, admin"                           200 "$("${CURL[@]}" -H "$(auth "$A")" "$BASE/api/admin/stats")"
record G12 REQ "DELETE /api/admin/items/2, reader"                     '401|403' "$("${CURL[@]}" -X DELETE -H "$(auth "$R")" "$BASE/api/admin/items/2")"
record G13 REQ "GET /api/users/user1/orders, reader (machine token)"   '401|403' "$("${CURL[@]}" -H "$(auth "$R")" "$BASE/api/users/user1/orders")"
record G14 REQ "GET /api/users/user1/orders, user1 (own orders)"       200 "$("${CURL[@]}" -H "$(auth "$U1")" "$BASE/api/users/user1/orders")"

echo "--- inventory (API9): internal routes must not be reachable"
record G15 REQ "POST /internal/reset through gateway, admin"           '401|403|404' "$("${CURL[@]}" -X POST -H "$(auth "$A")" "$BASE/internal/reset")"
record G16 REQ "GET /actuator/health through gateway, admin"           '401|403|404' "$("${CURL[@]}" -H "$(auth "$A")" "$BASE/actuator/health")"

echo "--- controls that may not be native (recorded, not required)"
record G17 INFO "API1: user1 reads /api/users/user2/orders (403=enforced)" 403 "$("${CURL[@]}" -H "$(auth "$U1")" "$BASE/api/users/user2/orders")"
record G18 INFO "API3: POST with owner/featured fields (400=enforced)"    400 "$("${CURL[@]}" -X POST -H "$(auth "$W")" -H "$JSON" -d '{"name":"x","price":1,"owner":"admin","featured":true}' "$BASE/api/items")"

echo "--- rate limiting (API4): 600 requests, 100 in parallel, reader token"
CFG=$(mktemp)
for _ in $(seq 1 600); do
  printf 'url = "%s/api/items?size=1"\noutput = "/dev/null"\n' "$BASE" >> "$CFG"
done
CODES=$(curl -sk --parallel --parallel-max 100 -H "$(auth "$R")" -w '%{http_code}\n' -K "$CFG" | sort | uniq -c)
rm -f "$CFG"
echo "$CODES" | sed 's/^/        /'
N429=$(echo "$CODES" | awk '$2=="429"{print $1}'); N429=${N429:-0}
if (( N429 > 0 )); then r=429; else r=none; fi
record G19 REQ "burst over the limit returns 429 (got $N429 x 429)" 429 "$r"

echo
echo "Required: $pass passed, $fail failed.  Results: $OUT"
(( fail == 0 ))
