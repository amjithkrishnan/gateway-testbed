# Phase 5: Gateway 2, Kong Gateway OSS (DB-less)

## What this creates

| Resource | Details |
|---|---|
| Cloud Map namespace `testbed.internal` | Private DNS for the self-hosted gateways (`kong.testbed.internal`, later `scg.testbed.internal`) |
| Gateway TLS certificate | Self-signed RSA-2048 for `kong.` and `scg.testbed.internal`. The private key is stored in SSM as a SecureString and injected into the container by ECS |
| Kong host group | 1 × `gateway_instance_type`, ECS attribute `role=kong` |
| Kong service `testbed-kong` | 1 task (2 vCPU, 3 GB), image `kong:3.9.1` (OSS), DB-less, HTTPS on **8443**, status API on 8100 |

### Kong configuration under test (built by Terraform; no hand-edited file)

| Control | How Kong does it (bundled OSS plugins only) |
|---|---|
| API2: authentication | `jwt` plugin, RS256. The credential key is the token's `client_id`, the secret is Cognito's access-token public key, and `exp` is checked |
| API5: function-level authorisation | Each Cognito app client is a Kong **consumer** in a group: `reader`, `writer`, `admin` or `users`. The `acl` plugin on each route allows only the right groups |
| API4: rate limiting | `rate-limiting` plugin, **per consumer**, a fixed 1-second window of `rate_limit_rps`, local counter (exact, since there is one task) |
| API9: inventory | Only documented routes exist; anything else gets **404** from Kong |
| API1: owner check | **Not native.** The `users` group may read any user's orders |
| API3: body validation | **Not native.** Kong OSS has no request validator, so unknown fields reach the backend |

Kong defaults kept as part of the default configuration, to be tested in Phase 9:
- the jwt plugin also accepts a token in the `?jwt=` query parameter;
- `iss` and `aud` are not checked;
- Kong adds `Server`, `Via` and `X-Kong-*` response headers;
- there is no request-body size limit.

**Scopes and groups:** Kong OSS can't read the `scope` claim, so authorisation is by *client identity → group*. The effect is the same here, because each client has a fixed scope set. Note this difference in your methodology.

## Cost

This adds a gateway host (about the same as the backend host), plus US$0.50 per month for the private DNS zone. The whole environment now costs **about US$0.35 per hour**. Destroy it when you aren't working.

## 1. Extract and set the instance type

1. Extract `phase5-update.zip` into `C:\Dev\gateway-testbed`.
2. Open `infra\envs\testbed\terraform.tfvars` and add this line. While you're on the Free plan it must be the same type as the backend:

```hcl
gateway_instance_type = "c7i-flex.large"
```

## 2. Create the Kong key file

Kong OSS can't read Cognito's key list (JWKS) itself, so this script picks the key that signs access tokens, converts it to PEM and checks it against a real token:

```powershell
$env:AWS_PROFILE = "testbed"
cd C:\Dev\gateway-testbed
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\scripts\make-kong-key.ps1
```

You should see `signature verified with this key` and `Wrote ...\gateways\kong\cognito-key.json`.

## 3. Apply

```powershell
cd infra\envs\testbed
terraform init        # installs the "tls" provider and the new modules
terraform plan        # about 15 to add; check that nothing is being destroyed
terraform apply       # type: yes
terraform output kong_url
```

Wait 2–4 minutes for the host to join and Kong to start, then check:

```powershell
aws ecs describe-services --cluster testbed-cluster --services testbed-kong `
  --query "services[0].{desired:desiredCount,running:runningCount,event:events[0].message}"
```

`running` should be 1. Save the exact configuration for your appendix:

```powershell
New-Item -ItemType Directory -Force ..\..\..\docs | Out-Null
terraform output -raw kong_declarative_config | Out-File -Encoding utf8 ..\..\..\docs\kong-config.yaml
```

## 4. Smoke test (the same script as for AWS)

The smoke script has changed (it now accepts the self-signed certificate), so upload it again:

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
cd ~
aws s3 cp s3://<bucket>/tools/ tools/ --recursive --region eu-west-1
chmod +x tools/*.sh
cd tools
./smoke-gateway.sh https://kong.testbed.internal:8443 kong
aws s3 cp . s3://<bucket>/smoke/ --recursive --exclude '*' --include 'smoke_*.csv' --region eu-west-1
```

### Expected on Kong

| Case | Expected | Note |
|---|---|---|
| G02–G04 | 401 | Kong answers 401 for a missing, malformed or wrongly signed token |
| G09, G10, G12, G13 | **403** | the acl plugin denies the request, with the correct code per RFC 6750 (AWS gave 401) |
| G15, G16 | **404** | no route matches (AWS gave 403) |
| G17 (API1, INFO) | 200 | not enforced, the same as AWS |
| G18 (API3, INFO) | **201** | not enforced: the extra fields reach the backend (AWS blocked them with 400) |
| G19 | some 429 | per-consumer limit |

**Done when:** `Required: 17 passed, 0 failed`.

## After every rebuild (destroy, then apply)

A rebuilt user pool has a new signing key, so Kong's key file goes stale. Terraform detects this and stops with *"cognito-key.json belongs to an older user pool"*. Then:

```powershell
terraform apply                  # creates everything else; the Kong task definition step stops with that message
cd ..\..\..
.\scripts\make-kong-key.ps1
cd infra\envs\testbed
terraform apply                  # now Kong deploys
```

## Troubleshooting

| Symptom | Fix |
|---|---|
| `running: 0`, event "no container instance met all of its requirements" | The Kong host hasn't joined yet; wait 3 minutes. If the ASG shows an error, look at its scaling activities. A vCPU quota or Free-plan instance-type limit shows up there |
| Task stops: `CannotPullContainerError` | Set `kong_image = "kong:3.9.1"` in `terraform.tfvars` (Docker Hub instead of ECR Public) and apply |
| Task stops: `ResourceInitializationError ... ssm` | The execution role can't read `/testbed/tls/gateway_key`. Run `terraform apply` again (the IAM change may not have been applied yet) |
| Kong log: `declarative config is invalid` | Send me the log line: CloudWatch → `/ecs/testbed-kong` |
| G05–G08 return 401 `No credentials found for given 'iss'` or `Invalid signature` | The key file is stale or wrong. Run `make-kong-key.ps1` and apply |
| `Could not resolve host: kong.testbed.internal` | Kong isn't running yet, or the DNS record is still new. Wait a minute |
