# Phase 9: Security configuration matrix (default vs hardened)

## Purpose

Compare **which OWASP API Security controls each gateway enforces**, and **at what customisation cost**, using one repeatable test: `scripts/smoke-gateway.sh` (19 checks, G01–G19). Each gateway is tested in its *default* configuration (what the gateway does with standard configuration only) and, where a control is missing, in a *hardened* configuration (the minimum custom work that closes the gap).

| Configuration | How to select it | Adds |
|---|---|---|
| `apigw` | always | Native: Cognito authoriser, scopes, request validator, throttling |
| `kong` | `kong_hardened = false` | Native OSS plugins: jwt, acl, rate-limiting |
| `kong-hardened` | `kong_hardened = true` | `post-function` plugin with Lua: owner check (API1), body validation (API3) |
| `scg` | `scg_hardened = false` | Spring Security scopes, RedisRateLimiter |
| `scg-hardened` | `scg_hardened = true` | Java: `OwnerAuthorizationManager` (API1), `CreateItemValidator` (API3) |

AWS API Gateway has no hardened variant in this study. Its only gap (API1) needs a Lambda authoriser, which replaces the Cognito authoriser with your own token-checking code. Record it as **"not achievable by configuration; requires custom code (Lambda)"**.

### Customisation effort (lines of code, excluding comments and blank lines)

| Control | AWS API Gateway | Kong OSS | Spring Cloud Gateway |
|---|---|---|---|
| API3 body validation | 0 (model + validator are configuration) | 25 (Lua) | 60 (Java) |
| API1 owner check | Lambda authoriser (not built) | 33 (Lua) | 29 (Java) |

## Steps

The environment must be up, with all three gateways passing their default smoke tests (Phases 4–6).

1. **Kong hardened.** In `infra\envs\testbed\terraform.tfvars`, set `kong_hardened = true`, then run `terraform apply`. Only Kong's task changes; it restarts in about 2 minutes.
2. On the load generator (it has the smoke script in `~/tools` after `testbed-sync`):
   ```bash
   cd ~/tools
   ./smoke-gateway.sh https://kong.testbed.internal:8443 kong-hardened
   ```
   Expect **G17 = 403** and **G18 = 400**, with 17/17 required checks still passing.
3. Set `kong_hardened = false` again and apply.
4. If you don't already have them from Phases 4–6, run the default configurations once more on the same day, for a clean matrix (`apigw`, `kong`, `scg`, plus `scg-hardened` with `scg_hardened = true`).
5. Build the matrix on the load generator, where the smoke CSVs are:
   ```bash
   cd ~/tools
   python3 ~/load-tests/analysis/smoke_matrix.py .
   aws s3 cp . s3://<bucket>/smoke/ --recursive --exclude '*' --include 'smoke_*.csv' --include 'security_matrix.csv' --region eu-west-1
   ```
   Then download it to your PC with `aws s3 sync s3://<bucket>/smoke/ results\smoke\`. If Python is installed on your PC, you can also run `py analysis\smoke_matrix.py results\smoke` there.

   This writes `security_matrix.csv`: one row per check, one column per configuration, with the status code and ✓ or ✗.

**Done when:** `security_matrix.csv` has five columns (`apigw`, `kong`, `kong-hardened`, `scg`, `scg-hardened`), and the hardened columns show ✓ for G17 and G18.

## Scope note for the methodology chapter

The matrix covers authentication (API2), function-level authorisation (API5), object-level authorisation (API1), property-level validation (API3), rate limiting (API4) and inventory exposure (API9) with identical requests against every gateway. Wider configuration checks from Table 3 (for example TLS settings and response headers, API8) can be added with an established scanner such as OWASP ZAP run against the same three private endpoints; report the tool, version and scan policy if you do.
