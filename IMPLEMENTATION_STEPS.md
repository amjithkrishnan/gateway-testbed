# Implementation steps: API gateway test-bed

These steps build the test-bed described in Document 1, Sections 4–5, one layer at a time.
**Finish each phase's "Done when" check before starting the next one.**

Region: `eu-west-1` (Ireland). Everything is Terraform except the backend code and the test scripts.

---

## Phase 0: Prerequisites and repository

1. **AWS account:** use the NCI-provisioned account, or your own isolated one.
   - Create an **AWS Budget** alert (for example US$50) before anything else.
   - Use an IAM user or SSO role, never the root account.
2. **Install locally:**
   - Java 21 and Maven 3.9+
   - Docker
   - AWS CLI v2 (`aws configure`, region `eu-west-1`)
   - Terraform ≥ 1.6
   - k6
   - OWASP ZAP (or its Docker image)
   - Python 3.11+
   - Git
3. **Create the repository** with this layout:

```
gateway-testbed/
├── backend/                 # Spring Boot service, openapi.yaml, Dockerfile   (done)
├── infra/                   # Terraform
│   ├── modules/
│   │   ├── network/         # VPC, subnets, NAT, security groups
│   │   ├── backend/         # ECS cluster, backend service, internal NLB
│   │   ├── cognito/         # user pool, resource server, app clients
│   │   ├── apigw/           # AWS API Gateway REST API, VPC link, usage plan
│   │   ├── kong/            # Kong OSS on ECS (DB-less)
│   │   ├── scg/             # Spring Cloud Gateway on ECS + ElastiCache Redis
│   │   ├── loadgen/         # k6 EC2 instance
│   │   └── monitoring/      # Prometheus/Grafana, CloudWatch dashboards
│   └── envs/testbed/        # main.tf wiring the modules together
├── gateways/
│   ├── kong/kong.yaml       # declarative config
│   └── scg/                 # Spring Cloud Gateway application
├── load-tests/              # k6 scripts: patterns + S1, S2, S3
├── security-tests/          # ZAP automation plan + pytest checklist
├── pipeline/                # collect, trim and summarise results
├── analysis/                # notebooks: statistics + charts
└── docs/                    # policy-equivalence matrix, versions, run log
```

4. **Record versions:** start `docs/versions.md` now. Each time you fix a version (Kong, Spring Cloud Gateway, k6, ZAP, Terraform providers), write it down there.

**Done when:** the budget alert exists, `aws sts get-caller-identity` works, and the repository is pushed to GitHub.

---

## Phase 1: Backend application (code provided)

1. `cd backend && mvn test`: all tests pass.
2. `mvn package -DskipTests && java -jar target/backend.jar`
3. In a second terminal, run `./scripts/smoke-backend.sh` and expect `failed: 0`.
4. Build the Docker image and run the smoke test against the container.
5. Create an ECR repository and push the image with a **fixed tag** (`1.0.0`). See `backend/README.md`.

**Done when:** the image is in ECR and the local smoke test passes.

---

## Phase 2: Network and backend on ECS (Terraform: `network`, `backend`)

1. **VPC:** `10.20.0.0/16`
   - 2 public subnets and 2 private subnets, but all test components are placed in **one Availability Zone** (requirement R5).
   - 1 NAT gateway, so private tasks can pull images. Alternatively, use VPC endpoints for ECR, S3 and CloudWatch Logs to save cost.
2. **ECS cluster:** EC2 launch type, with an Auto Scaling group of a fixed size and the **same instance type** for all gateway hosts (start with `c5.large`).
3. **Backend service:**
   - 2 tasks, fixed count, with service autoscaling off.
   - Task size: 1 vCPU and 1 GB.
   - Container ports 8080 (API) and 8081 (actuator).
4. **Internal NLB:**
   - TCP listener on 8080, pointing at the backend target group.
   - Health check: HTTP on port 8081, path `/actuator/health/readiness`.
5. **Security groups:**
   - The backend accepts 8080 only from the NLB, the gateway tasks and the load generator.
   - Port 8081 is reachable only from monitoring and the NLB.

**Done when:** from a temporary EC2 instance in the VPC, `./scripts/smoke-backend.sh http://<nlb-dns>:8080` passes.
(Port 8081 isn't on the NLB listener, so test it against a task IP.)

---

## Phase 3: Identity (Terraform: `cognito`)

1. Create a **user pool** with a **domain**, which is needed for the OAuth token endpoint.
2. Create a **resource server**, identifier `testbed`, with three scopes:
   - `items.read`
   - `items.write`
   - `admin`
3. Create **app clients** that use the client-credentials grant, for machine tokens with scopes:
   - `reader`: `testbed/items.read`
   - `writer`: `testbed/items.read testbed/items.write`
   - `admin`: all three scopes
4. Create a **user client** for the OWASP API1 tests:
   - Enable `ALLOW_USER_PASSWORD_AUTH`.
   - Create users `user1` and `user2`.
   - Their access tokens carry a `username` claim, which the gateway must match against `{userId}` in the path.
   - Custom scopes are **not** issued on this flow, which is fine: the order routes need a valid token and an ownership check, not a scope.
5. Scripts `scripts/get-token.ps1 <client>` (Windows) and `scripts/get-token.sh <client>` (Linux) read ids and secrets from SSM and print an access token; `scripts/check-cognito.ps1` checks the claims. Full steps: `infra/PHASE3.md`.

**Done when:** you can get a token for each client, and decoding one (for example with jwt.io) shows the expected `scope`, `client_id` and `iss` claims.

---

## Phase 4: Gateway 1, AWS API Gateway (Terraform: `apigw`)

1. Create a **REST API** (regional, or private behind an interface VPC endpoint, which keeps all paths inside the VPC; recommended).
2. Create a **VPC link** to the internal NLB.
3. Define routes from `backend/openapi.yaml`. Every route is an HTTP proxy integration through the VPC link to `http://<nlb-dns>:8080/...`.
4. Add a **Cognito authoriser**.
   - Set OAuth scopes per method: `items.read` on GETs, `items.write` on POST, `admin` on `/api/admin/*`.
   - Note: a method with *no* scopes expects the **ID token**; a method *with* scopes expects the **access token**.
5. Turn on **request validation** for the body (the "Validate body" validator using the `CreateItem` model). This is the API3 control.
6. Set up **throttling** with a usage plan or stage throttling (the rate and burst values come from the pilot).
7. Leave **caching off**.
8. **Owner check (API1):** the Cognito authoriser cannot match a claim to a path parameter by itself. Record the default result as **not supported natively**. For the hardened run, the option is a Lambda authoriser, which counts as custom code in your results.

Terraform module: `infra/modules/apigw`. Full steps: `infra/PHASE4.md`. Smoke test (same for all gateways): `scripts/smoke-gateway.sh <base-url> <label>`.

**Done when** the gateway smoke test passes:

| Request | Expected status |
|---|---|
| valid reader token, `GET /api/items` | 200 |
| no token | 401 |
| reader token, `POST /api/items` | 403 |
| reader token, `/api/admin/stats` | 403 |
| burst over the limit | 429 |

---

## Phase 5: Gateway 2, Kong Gateway OSS (Terraform: `kong`, `gateway_tls`; full steps: `infra/PHASE5.md`)

1. Run Kong OSS 3.9.1 on ECS, on its own host of the same instance type as Spring Cloud Gateway: 1 task, `KONG_DATABASE=off`, HTTPS on 8443 with the shared self-signed RSA-2048 certificate, TLS 1.2 minimum.
2. Terraform builds the declarative configuration from its own values (backend NLB, Cognito client ids, rate limit) and passes it as `KONG_DECLARATIVE_CONFIG_STRING`. There is no hand-edited `kong.yaml`; `terraform output kong_declarative_config` prints it for the appendix.
3. Two services: `public` (`/api/ping`, no plugins) and `api` (all other routes).
4. **jwt plugin** on `api`:
   - `key_claim_name: client_id`, so each Cognito app client is a Kong **consumer**;
   - RS256 credentials using the Cognito *access-token* public key, written by `scripts/make-kong-key.ps1` to `gateways/kong/cognito-key.json`;
   - `claims_to_verify: [exp]`.
5. **acl plugin** per route. Groups: `reader`, `writer`, `admin`, `users`.
6. **rate-limiting plugin** on `api`: `second = rate_limit_rps`, `policy: local`, `limit_by: consumer`.
7. Leave **proxy-cache** off and proxy access logs off (parity with API Gateway).
8. **API3 (body validation)** and **API1 (owner check)** aren't native in Kong OSS. Record them as **not supported natively**; the hardened run may use the `pre-function` plugin (Lua), which counts as custom code.

**Done when:** `scripts/smoke-gateway.sh https://kong.testbed.internal:8443 kong` reports 0 required failures.

---

## Phase 6: Gateway 3, Spring Cloud Gateway (Terraform: `scg`, code: `gateways/scg/`; full steps: `infra/PHASE6.md`)

1. A Spring Boot 3.5.6 app with Spring Cloud 2025.0: `spring-cloud-starter-gateway-server-webflux` (reactive, Netty), `spring-boot-starter-oauth2-resource-server` and `spring-boot-starter-data-redis-reactive`.
2. **Routes** (in Java, `RouteConfig`): public `GET /api/ping`, and `/api/**` → `http://<nlb-dns>:8080`.
3. **Security** (`SecurityConfig`):
   - `issuer-uri` set to the Cognito issuer, so Spring fetches the JWKS itself;
   - scope rules per path and method;
   - wrong scope → 403.
4. **Owner check (API1):** `OwnerAuthorizationManager` compares the `username` claim with `{userId}`. It's on only when `scg_hardened = true`. This is native framework code: the framework-based model working as intended.
5. **Body validation (API3):** `CreateItemValidator` rejects unknown or invalid fields on `POST /api/items`. It's also on only when hardened.
6. **Rate limiting:** `RequestRateLimiter` + `RedisRateLimiter` (a token bucket), keyed on `client_id`. Redis runs as a **sidecar container** in the same task (in-memory, same host), not ElastiCache. Note this as a limitation: lower cost and Free-plan friendly, but not a managed Redis.
7. Run it on ECS on the same instance type and task size as Kong: 1 task, 2 vCPU / 3 GB in total, HTTPS on 8443 with the shared self-signed certificate.

**Done when:** `scripts/smoke-gateway.sh https://scg.testbed.internal:8443 scg` reports 0 required failures; the hardened run shows G17 = 403 and G18 = 400.

---

## Phase 7: Monitoring (script: `load-tests/collect_metrics.sh`; full steps: `infra/PHASE7.md`)

1. **Gateway and backend CPU and memory:** ECS Container Insights (already on), per service, 1-minute resolution.
2. **AWS API Gateway:** API-level CloudWatch metrics (Count, Latency, IntegrationLatency, 4XX, 5XX). The managed-service overhead is `Latency − IntegrationLatency`.
3. **Load generator:** `vmstat` per run (Phase 8).
4. `collect_metrics.sh <campaign>` pulls the metrics for each run's time window into `<run_id>.metrics.json`. `run_campaign.sh` calls it automatically at the end.
5. No Prometheus or Grafana server: one external measurement source for every target, nothing extra competing for resources, no added cost. The 1-minute resolution is a stated limitation.

**Done when:** every run of a test campaign has a `.metrics.json` with gateway CPU and memory (kong, scg) or API Gateway overhead (apigw).

---

## Phase 8: Load generator and k6 scripts (Terraform: `loadgen`, code: `load-tests/`; full steps: `infra/PHASE8.md`)

1. Run an EC2 load generator in the **same Availability Zone**: c5.xlarge for the campaign (c7i-flex.large on the Free plan), with k6 v1.8.0 pinned and installed at boot.
2. k6 scripts:
   - `lib/common.js`: LIST, READ, CREATE and COMPUTE; 80:20 GET-to-POST mix (30/30/20/20).
   - `s1_step.js`: `ramping-arrival-rate` in 3-minute steps. Every request is tagged with its step, so the summary gives p95 and errors per step. Capacity is the highest step with p95 < 500 ms and errors < 1 %. Early abort when clearly overloaded.
   - `s2_constant.js`: `constant-arrival-rate` at `RATE` (60 % of the lowest S1 capacity) for 10 minutes after a 1-minute warm-up scenario.
   - `s3_ratelimit.js`: twice the limit from exactly 1, 10, 50, 100 or 300 VUs, 10 minutes each. 429 is expected; allowed / limited / other are counted in the core window (first and last 2 minutes excluded).
   - Inputs: `TARGET`, `BASE_URL` and tokens from the runner. Output: one `summary.json` per run (statistics per step, pattern or window), plus an optional raw CSV (`RAW=1`).
3. `run_one.sh` / `run_campaign.sh`:
   - shuffle the target order within each block;
   - reset the backend on every task and restart Kong or SCG before each run;
   - fetch tokens once per run;
   - log load-generator CPU;
   - upload to S3 and append to `run-log.csv`.
4. Rate-limit **profiles**: performance (S1, S2: 10,000 req/s, so the limiter runs but never triggers) and rate-limit (S3: 100 req/s).
5. Keep the load generator below about 70 % CPU in every run. The runner logs and flags it.

**Done when:** `COOLDOWN=15 ./run_campaign.sh s2 1 RATE=50 DURATION=60s WARMUP=10s` runs against all four targets and writes four summary files.

---

## Phase 9: Security configuration matrix (full steps: `infra/PHASE9.md`)

1. Use the shared smoke test (`scripts/smoke-gateway.sh`, G01–G19) as the repeatable security check. It sends identical requests to every gateway.
2. Test five configurations:
   - `apigw`;
   - `kong` and `kong-hardened` (`kong_hardened = true`: post-function Lua for API1 and API3);
   - `scg` and `scg-hardened` (`scg_hardened = true`: Java for API1 and API3).
3. Record customisation effort as lines of custom code per control. AWS API1 would need a Lambda authoriser: not achievable by configuration.
4. `analysis/smoke_matrix.py` builds `security_matrix.csv` (check × configuration).
5. Optional: wider configuration checks (for example API8) with an established scanner such as OWASP ZAP. Report the tool, version and policy.

**Done when:** `security_matrix.csv` has all five configurations.

---

## Phase 10: Pilot (full steps: `infra/PHASE10.md`; record in `docs/pilot-decisions.md`)

1. Fix the instance types (Paid plan with c5 recommended) and keep them for the campaign.
2. Pilot S1 with 1-minute steps finds each target's capacity. Check that the **backend** (baseline capacity ≥ 1.5 × the highest gateway capacity; otherwise `backend_task_count` / `backend_host_count`) and the **load generator** (< 70 % CPU) aren't the bottleneck.
3. Pilot S2 (3 blocks, 5 minutes) at 60 % of the lowest gateway capacity. Use the coefficient of variation of p95 to justify 10 runs, and check the warm-up length (SCG JIT).
4. Pilot S3 at the chosen limit and a few concurrency levels.
5. `analysis/summarize.py` produces `runs.csv` / `s1_steps.csv` and the API Gateway request cost. Project the campaign's time and cost and reduce the scope if needed.

**Done when:** `docs/pilot-decisions.md` is complete and the projected cost fits the budget.

---

## Phase 11: Measurement campaign

1. Run S1, S2 and S3 **10 times per target**, in randomised blocks.
2. Stop and investigate any run with errors that aren't caused by policy (anything other than 401, 403 or 429); don't silently drop it. Record it in the run log.
3. Measure operational overhead:
   - deployment time (3 × `terraform apply` from empty, per gateway);
   - lines of configuration;
   - time to change the rate limit and see it take effect;
   - cost at three traffic tiers.

**Done when:** every planned run exists in `results/raw/` and in the run log.

---

## Phase 12: Data pipeline and analysis (code: `pipeline/`, `analysis/`)

1. **Pipeline:** load the k6 CSVs, trim the warm-up (and the first and last 2 minutes for S3), and compute per-run values: p50, p95, p99, throughput, error rate, spillover, success rate, rate-limited failure rate and other failure rate. Write the results to `results/runs.csv`.
2. **Analysis notebook:**
   - Kruskal–Wallis, then Dunn's test with Holm correction (scikit-posthocs), plus ε² and bootstrap 95% confidence intervals, for H1 and H2.
   - Cochran's Q, then McNemar with Holm correction (statsmodels), for H3.
3. Produce every table and figure in Document 1, Table 7, and the decision matrix.

**Done when:** the notebook runs top to bottom from raw data and produces all the figures.

---

## Phase 13: Teardown and cost control

- Run `terraform destroy` whenever you're not actively testing. The NAT gateway, NLB, ElastiCache and EC2 instances all cost money while idle.
- Keep the ECR image, `results/` and the Terraform state; everything else can be rebuilt in minutes.

---

## Suggested order and timing

| Week | Phases |
|---|---|
| 1 | 0, 1, 2 |
| 2 | 3, 4 |
| 3 | 5, 6 |
| 4 | 7, 8, 9 |
| 5 | 10, then start 11 |
| 6 | Finish 11, then 12 |
