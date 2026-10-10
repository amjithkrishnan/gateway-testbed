# Phase 4: Gateway 1, AWS API Gateway

## What this creates

| Resource | Details |
|---|---|
| Interface VPC endpoint `execute-api` | In the primary private subnet, private DNS on. The API is reachable **only from inside the VPC** |
| VPC link `testbed-apigw-link` | Connects API Gateway to the internal backend NLB |
| Private REST API `testbed-apigw`, stage `v1` | 9 routes from `backend/openapi.yaml`, each an `HTTP_PROXY` integration through the VPC link |
| Resource policy | Allows calls only through this test-bed's VPC endpoint |
| Cognito authoriser | On every route except `GET /api/ping` |
| Request validator plus `CreateItem` model | Rejects unknown fields on `POST /api/items` (API3) |
| Stage throttling | `rate_limit_rps` / `rate_limit_burst` (default 100 / 100) |

### Route and control map

| Route | Required scope | Notes |
|---|---|---|
| `GET /api/ping` | none | public health route |
| `GET /api/items`, `GET /api/items/{id}`, `GET /api/compute` | `testbed/items.read` | |
| `POST /api/items` | `testbed/items.write` | body validated against `CreateItem` |
| `GET /api/users/{userId}/orders[/{orderId}]` | `aws.cognito.signin.user.admin` | accepts **user** access tokens only. There is **no owner check**: API1 isn't native |
| `GET /api/admin/stats`, `DELETE /api/admin/items/{id}` | `testbed/admin` | |
| `/internal/*`, `/actuator/*` | (not routed) | API9: unknown paths are refused by API Gateway |

Caching is off. Execution logging is off because it adds latency. Access logs are optional (`apigw_access_logs`).

## Cost (please read)

| Item | Approximate cost |
|---|---|
| Interface endpoint | about US$0.011 per hour (about US$0.26 per day) plus US$0.01 per GB |
| REST API requests | **about US$3.50 per million requests** |

The request charge only matters during load tests, but it adds up fast. For example, 1,000 requests per second for 10 minutes is 600,000 requests, about US$2.10. **The pilot (Phase 10) must count the total request volume of the campaign before it starts.** Check AWS Billing for what your credits and free tier actually cover.

## 1. Apply

```powershell
$env:AWS_PROFILE = "testbed"
cd C:\Dev\gateway-testbed\infra\envs\testbed
terraform init        # installs the new apigw module
terraform plan        # about 45 resources to add
terraform apply       # type: yes. The VPC link takes 5-10 minutes; this is normal
terraform output apigw_invoke_url
```

## 2. Copy the scripts to the test instance

Upload them through the results bucket. From the project root:

```powershell
cd C:\Dev\gateway-testbed
$B = terraform -chdir=infra/envs/testbed output -raw results_bucket
aws s3 cp scripts "s3://$B/tools/" --recursive --exclude "*" --include "*.sh"
terraform -chdir=infra/envs/testbed output -raw apigw_invoke_url   # copy this value
$TEST = terraform -chdir=infra/envs/testbed output -raw test_instance_id
aws ssm start-session --target $TEST
```

In the Session Manager shell (Linux), replace `<bucket>` and `<invoke-url>`:

```bash
bash
cd ~
aws s3 cp s3://<bucket>/tools/ tools/ --recursive --region eu-west-1
chmod +x tools/*.sh
cd tools
./smoke-gateway.sh <invoke-url> apigw
```

Then upload the result file (the CSV) for your records:

```bash
aws s3 cp smoke_apigw_*.csv s3://<bucket>/smoke/ --region eu-west-1
exit
```

## 3. What you should see

**REQUIRED checks (G01–G16 and G19):** all PASS.

| Case | Meaning | Expected on AWS |
|---|---|---|
| G02–G04 | no, malformed or tampered token | 401 |
| G05–G08 | valid token with the correct scope | 200 / 201 |
| G09, G10, G12, G13 | valid token, **wrong scope** (API5) | 401 or 403. **Write down which one.** API Gateway's Cognito authoriser is known to answer 401 rather than 403 for a missing scope; that is itself a result for your discussion chapter |
| G14 | user1 reads own orders | 200 |
| G15, G16 | internal routes | 403 ("Missing Authentication Token", which is how API Gateway answers unknown routes) |
| G19 | 600 requests, 100 in parallel | some 429s |

**INFO checks (recorded, not required):**

| Case | Expected on AWS | Meaning |
|---|---|---|
| G17 (API1) | **200** | user1 can read user2's orders: no native owner check |
| G18 (API3) | **400** | the request validator blocks the unknown `owner` and `featured` fields |

**Done when:** "Required: 17 passed, 0 failed".

## 4. Your notes for the methodology and results chapters

- **Configuration effort.** Count what was needed: 1 authoriser, 9 methods, 1 model, 1 validator, 1 stage setting, all in Terraform with no custom code. API1 would need a Lambda authoriser, which is custom code.
- **Status codes.** Record the actual codes from the CSV (`smoke_apigw_*.csv`) for G09–G13.
- **Rate-limit scope.** Stage throttling is a *stage-wide* limit, not per client. Kong and Spring Cloud Gateway will limit per `client_id`. With one client per test this is equivalent; say so in your threats to validity.
- **TLS.** The private API is HTTPS only (AWS-managed certificate). Decide in Phase 5 whether Kong and Spring Cloud Gateway also terminate TLS. If they run plain HTTP, the TLS handshake cost is a known difference that you must mention.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `curl: (6) Could not resolve host ...execute-api...` | The endpoint's private DNS takes a minute or two. Make sure you're inside the VPC (test instance), not on your PC |
| Every call returns 403 `{"Message":"User: anonymous is not authorized..."}` | The resource policy wasn't part of the deployment. Run `terraform apply` again (it redeploys) |
| G05–G08 return 401 with valid tokens | The authoriser rejected the `Bearer ` prefix. Tell me; the fix is a one-line change in the smoke and k6 headers |
| 500 / 504 on valid calls | VPC link isn't `AVAILABLE` yet, or backend targets are unhealthy. Check `aws apigateway get-vpc-links` and the target health from Phase 2 |
| No 429 in G19 | The test instance couldn't send fast enough. Run it again, or set `rate_limit_rps = 20` and `rate_limit_burst = 20` temporarily, apply, and re-test |

## Stopping costs

Run `terraform destroy` when you finish. It also removes the endpoint, the VPC link and the API. The next `apply` gives the API a **new id**, so always take the URL from `terraform output apigw_invoke_url`.
