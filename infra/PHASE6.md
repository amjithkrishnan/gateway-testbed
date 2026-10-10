# Phase 6: Gateway 3, Spring Cloud Gateway

## What this creates

| Resource | Details |
|---|---|
| Image `gateway-testbed-scg:1.0.0` in ECR | Our own Spring Boot gateway app (`gateways/scg`), built by you like the backend |
| SCG host group | 1 × `gateway_instance_type`, ECS attribute `role=scg` |
| SCG service `testbed-scg` | 1 task (2 vCPU, 3 GB): **SCG container** (1.875 vCPU, 2.75 GB, 1 GB heap) plus a **Redis sidecar** (0.125 vCPU, 256 MB, in-memory only). HTTPS on 8443, actuator on 8081 |
| DNS name | `scg.testbed.internal` (same namespace as Kong) |

### Controls (default configuration, `scg_hardened = false`)

| Control | How SCG does it |
|---|---|
| API2: authentication | Spring Security resource server using the Cognito **issuer URI**. It fetches the JWKS itself (no key file, unlike Kong) and checks the signature, `iss`, `exp` and `nbf` |
| API5: function-level authorisation | Real **scope** rules (`SCOPE_testbed/items.read` and so on) per path and method. A wrong scope gets **403** |
| API4: rate limiting | `RequestRateLimiter` with `RedisRateLimiter`: a **token bucket** (`rate_limit_rps` / `rate_limit_burst`) per `client_id`, like AWS's algorithm, applied per client like Kong |
| API9: inventory | Only `/api/**` is routed; anything else gets 404 |
| API1: owner check | Off by default; **on when hardened** (`OwnerAuthorizationManager`, about 20 lines of code) |
| API3: body validation | Off by default; **on when hardened** (`CreateItemValidator`, about 60 lines of code) |

Defaults worth noting for Phase 9:
- **Token placement:** Spring accepts tokens only in the `Authorization` header (no query parameter, unlike Kong).
- **Security headers:** Spring Security adds them by default (`X-Content-Type-Options`, `X-Frame-Options`, `Cache-Control`, and HSTS over HTTPS).
- **Body size:** there's no size limit in the default configuration.

## Before you start: check your vCPU quota

With SCG added, the environment runs 4 instances of 2 vCPUs each (backend, Kong, SCG, test instance), so 8 vCPUs:

```powershell
aws service-quotas get-service-quota --service-code ec2 --quota-code L-1216C47A --query "Quota.Value"
```

If the result is below 8, request an increase (Service Quotas console → EC2 → "Running On-Demand Standard instances"), or temporarily set `enable_test_instance = false` while you're not testing.

## 1. Build and push the image (PowerShell, Docker Desktop running)

Extract `phase6-update.zip` into `C:\Dev\gateway-testbed`, then:

```powershell
$env:AWS_PROFILE = "testbed"
$ACCOUNT  = aws sts get-caller-identity --query Account --output text
$REGISTRY = "$ACCOUNT.dkr.ecr.eu-west-1.amazonaws.com"

aws ecr create-repository --repository-name gateway-testbed-scg `
  --image-scanning-configuration scanOnPush=true --region eu-west-1

cd C:\Dev\gateway-testbed\gateways\scg
docker build -t gateway-testbed-scg:1.0.0 .
```

The first build downloads dependencies, which takes 3–6 minutes. The unit tests run inside the build, and a failure stops it there. Then push:

```powershell
$pw = aws ecr get-login-password --region eu-west-1
docker login --username AWS --password $pw $REGISTRY
docker tag gateway-testbed-scg:1.0.0 "$REGISTRY/gateway-testbed-scg:1.0.0"
docker push "$REGISTRY/gateway-testbed-scg:1.0.0"
```

## 2. Add the image to `terraform.tfvars`

```powershell
cd C:\Dev\gateway-testbed\infra\envs\testbed
Add-Content -Path terraform.tfvars -Value "scg_image = `"$REGISTRY/gateway-testbed-scg:1.0.0`""
Select-String -Path terraform.tfvars -Pattern "image|instance_type"
```

## 3. Rebuild the environment (it was destroyed)

```powershell
terraform init
terraform apply          # 10-12 minutes. It stops at the Kong step with "older user pool": expected
cd C:\Dev\gateway-testbed
.\scripts\make-kong-key.ps1
cd infra\envs\testbed
terraform apply          # now Kong deploys too
terraform output scg_url
```

Wait 3–4 minutes, then check that both gateways are running:

```powershell
aws ecs describe-services --cluster testbed-cluster --services testbed-kong testbed-scg `
  --query "services[].{name:serviceName,running:runningCount}"
```

## 4. Smoke test

```powershell
cd C:\Dev\gateway-testbed
$B    = terraform -chdir=infra/envs/testbed output -raw results_bucket
$TEST = terraform -chdir=infra/envs/testbed output -raw test_instance_id
aws s3 cp scripts "s3://$B/tools/" --recursive --exclude "*" --include "*.sh"
aws ssm start-session --target $TEST
```

In the session (replace `<bucket>`):

```bash
bash
cd ~ && rm -rf tools
aws s3 cp s3://<bucket>/tools/ tools/ --recursive --region eu-west-1
chmod +x tools/*.sh && cd tools
./smoke-gateway.sh https://scg.testbed.internal:8443 scg
```

### Expected on SCG (default)

| Case | Expected |
|---|---|
| G02–G04 | 401 |
| G09, G10, G12, G13 | **403** |
| G15, G16 | 404 |
| G17 (API1, INFO) | 200 (not enforced by default) |
| G18 (API3, INFO) | 201 (not enforced by default) |
| G19 | some 429 (token bucket, similar in size to AWS) |

**Done when:** `Required: 17 passed, 0 failed`.

## 5. (Recommended) Hardened run: shows the framework model's strength

```powershell
cd C:\Dev\gateway-testbed\infra\envs\testbed
Add-Content -Path terraform.tfvars -Value "scg_hardened = true"
terraform apply          # only the SCG task changes; it restarts in about 1 minute
```

Run the smoke test again with the label `scg-hardened`:

```bash
./smoke-gateway.sh https://scg.testbed.internal:8443 scg-hardened
```

Now **G17 should be 403** (owner check) and **G18 should be 400** (body validation). Save both CSVs. This is your evidence that the framework model can close API1 and API3 with a small amount of code, where AWS needs a Lambda and Kong OSS needs Lua.

Then set `scg_hardened = false` in `terraform.tfvars` (edit the line) and apply again, so that the default configuration is what you measure later.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `docker build` fails in `mvn ... package` with test failures | Paste the failing test output to me |
| SCG `running: 0`, task stops | `aws logs tail /ecs/testbed-scg --since 10m`, and paste the first `ERROR` or `Caused by` lines |
| Log: `Unable to resolve the Configuration with the provided Issuer` | The task can't reach Cognito; check the NAT gateway exists. Restart the task: `aws ecs update-service --cluster testbed-cluster --service testbed-scg --force-new-deployment` |
| All authorised calls return 500 / log `RedisConnectionFailure` | The Redis sidecar didn't start. Check the `redis/...` log stream in `/ecs/testbed-scg` |
| G05–G08 return 401 | Issuer mismatch: `terraform output cognito_issuer` must match the token's `iss` |
| ASG error "not eligible for Free Tier" or a vCPU limit | See "Before you start" above |
