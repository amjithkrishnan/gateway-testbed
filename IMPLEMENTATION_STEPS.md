# Rebuilding the API gateway test-bed

This repository holds everything that was used in the MSc research project "Security and Performance Comparison of Cloud API Gateways: AWS API Gateway vs Spring Cloud Gateway vs Kong Gateway". AWS API Gateway, Kong Gateway OSS and Spring Cloud Gateway are placed in front of the same backend on AWS, with equivalent login and rate-limit rules, while a direct route with no gateway is kept as the baseline. The notes below explain how the set-up fits together and in what order it can be rebuilt; the main commands are included in each section below, and the Configuration Manual submitted with the report explains every step in more detail.

## What is in the repository

| Folder | Contents |
|---|---|
| `backend/` | Spring Boot backend (Java 21): items, orders, compute and admin endpoints, OpenAPI file, Dockerfile and unit tests |
| `gateways/scg/` | Spring Cloud Gateway application: routes, Spring Security set-up and the hardened owner and request-body checks |
| `gateways/kong/` | Notes on the Kong set-up; the git-ignored `cognito-key.json` is written here |
| `infra/envs/testbed/` | Root Terraform configuration, with `terraform.tfvars.example` |
| `infra/modules/` | Terraform modules: network, iam, ecs_cluster, ecs_hosts, backend, cognito, apigw, gateway_tls, kong (with the Lua checks), scg, loadgen |
| `load-tests/` | k6 scenarios (`s1_step.js`, `s2_constant.js`, `s3_ratelimit.js`, `lib/common.js`) and the run, campaign and metrics scripts |
| `scripts/` | Helper scripts: `get-token`, `check-cognito`, `make-kong-key.ps1` and `smoke-gateway.sh` |
| `analysis/` | `summarize.py`, `smoke_matrix.py`, `plots.py`, `cost_plot.py` and `pilot_plots.py` |
| `docs/` | Pilot decisions and the recorded versions |

## Before you start

A paid AWS account is needed, as the experiments use compute-optimised c5 instances (a budget alarm is created as part of the Terraform set-up, but keep an eye on the bill anyway). Everything runs in one availability zone of `eu-west-1` (Ireland). On the local computer, the following were used: AWS CLI v2 with the Session Manager plugin, Terraform 1.6 or later, Docker, Java 21 with Maven 3.9+, Python 3.11+ (pandas, Matplotlib, SciPy) and Git. Use an IAM user with MFA rather than the root account.


Set up a named AWS CLI profile and check that it works; then clone the repository and create your own variables file from the example (fill in `budget_email` and keep the file out of Git):

```powershell
PS> aws configure --profile testbed        # region eu-west-1, output json
PS> $env:AWS_PROFILE = "testbed"
PS> aws sts get-caller-identity
PS> git clone https://github.com/amjithkrishnan/gateway-testbed.git C:\Dev\gateway-testbed
PS> cd C:\Dev\gateway-testbed\infra\envs\testbed
PS> copy terraform.tfvars.example terraform.tfvars
```

The instance sizes used in the experiments are set in `terraform.tfvars`:

```hcl
backend_instance_type = "c5.large"
gateway_instance_type = "c5.large"
loadgen_instance_type = "c5.xlarge"
backend_task_count    = 4
backend_host_count    = 2
```

## How the environment is built

Terraform creates the whole environment, apart from the two container images. The backend and Spring Cloud Gateway images are built with Maven and Docker (the unit tests run during the build) and pushed to Amazon ECR, whereas Kong uses its official public image (`kong:3.9.1`). Once the image names are in `terraform.tfvars`, the environment can be applied.

The backend runs as four ECS tasks on two c5.large hosts behind an internal Network Load Balancer. AWS API Gateway is a private REST API, reached through a VPC endpoint; it checks tokens with a Cognito authoriser, validates request bodies and sends traffic through a VPC link to the load balancer. Kong (DB-less, with the JWT, ACL and rate-limiting plugins) and Spring Cloud Gateway (with Spring Security and a Redis sidecar for its rate limiter) each run on their own c5.large host, over HTTPS. Amazon Cognito issues the tokens for the machine clients (reader, writer, admin) and for two test users. The k6 load generator is a c5.xlarge instance in the same zone, reached through Session Manager, so no SSH port or key is needed.

One detail is easy to miss: Kong needs the public key that signs Cognito's access tokens, and that key changes every time a user pool is created. For this reason, the first `terraform apply` creates Cognito along with everything else, `make-kong-key.ps1` then writes the key to `gateways/kong/cognito-key.json`, and a second apply loads it into Kong.

Two rate-limit profiles are set in `terraform.tfvars`. With the performance profile (used for S1 and S2), the limit is set so high that the limiter runs but never triggers; the rate-limit profile (used for S3 and the full security checks) applies the real limit of 100 requests per second. The `kong_hardened` and `scg_hardened` switches turn on the owner check (OWASP API1) and the request-body check (API3) in the two self-hosted gateways: two Lua files in Kong and two Java classes in Spring Cloud Gateway.


Building and pushing the two images (the image names then go into `backend_image` and `scg_image` in `terraform.tfvars`):

```powershell
PS> $ACC = aws sts get-caller-identity --query Account --output text
PS> $REGISTRY = "$ACC.dkr.ecr.eu-west-1.amazonaws.com"
PS> aws ecr create-repository --repository-name gateway-testbed-backend --region eu-west-1
PS> aws ecr create-repository --repository-name gateway-testbed-scg --region eu-west-1
PS> aws ecr get-login-password --region eu-west-1 | docker login --username AWS --password-stdin $REGISTRY

PS> cd C:\Dev\gateway-testbed\backend
PS> docker build -t "$REGISTRY/gateway-testbed-backend:1.0.0" .
PS> docker push "$REGISTRY/gateway-testbed-backend:1.0.0"

PS> cd ..\gateways\scg
PS> docker build -t "$REGISTRY/gateway-testbed-scg:1.0.0" .
PS> docker push "$REGISTRY/gateway-testbed-scg:1.0.0"
```

Creating the environment, with the Kong key step in between the two applies (the script must print "signature verified with this key"):

```powershell
PS> cd C:\Dev\gateway-testbed\infra\envs\testbed
PS> terraform init
PS> terraform apply
PS> cd C:\Dev\gateway-testbed
PS> Unblock-File .\scripts\make-kong-key.ps1
PS> powershell -ExecutionPolicy Bypass -File .\scripts\make-kong-key.ps1
PS> terraform -chdir=infra/envs/testbed apply
PS> terraform -chdir=infra/envs/testbed output
```

The test scripts are copied to the results bucket and picked up by the load generator with `testbed-sync`:

```powershell
PS> $B = terraform -chdir=infra/envs/testbed output -raw results_bucket
PS> aws s3 sync load-tests "s3://$B/load-tests/" --exclude "*.md"
PS> aws s3 sync scripts "s3://$B/tools/" --exclude "*" --include "*.sh"
PS> aws s3 sync analysis "s3://$B/load-tests/analysis/" --exclude "*.md"
PS> aws ssm start-session --target (terraform -chdir=infra/envs/testbed output -raw loadgen_instance_id)
```
```bash
sh-5.2$ bash
$ testbed-sync
$ cd ~/load-tests
```

## Checking the gateways

`scripts/smoke-gateway.sh` sends the same 19 good and bad requests to a gateway and saves the status code of each one. It has to be run against every configuration (apigw, kong, kong-hardened, scg and scg-hardened), and every required check must pass before any measurement is taken. `analysis/smoke_matrix.py` then puts the results together into a security matrix.


```bash
$ cd ~/tools
$ ./smoke-gateway.sh <apigw_invoke_url> apigw
$ ./smoke-gateway.sh <kong_url> kong
$ ./smoke-gateway.sh <scg_url> scg
```

For the hardened results, set `kong_hardened` and `scg_hardened` to `true`, apply again, repeat the test with the labels `kong-hardened` and `scg-hardened`, and then set both switches back to `false`.

## Running the experiments

The load is created by k6 with arrival-rate executors, so each target receives the same number of requests per second, however fast it answers. Three scenarios are used: S1 (step load, to find the capacity of each target), S2 (steady load at 800 requests per second for 10 minutes) and S3 (twice the 100 requests per second limit, from 1, 10, 50, 100 and 300 clients). `run_one.sh` handles a single run: it clears the backend data, restarts the self-hosted gateway, fetches new tokens, runs k6 and uploads the summary to the S3 bucket. `run_campaign.sh` groups the runs into blocks, with every target run once per block in a random order. The final campaign had 136 runs and took about 35 hours; its exact parameters are listed in the Configuration Manual.


A single run, and the two parts of the full campaign (they run detached, so the Session Manager window can be closed):

```bash
$ ./run_one.sh <baseline|apigw|kong|scg> <s1|s2|s3> [KEY=VALUE ...]
$ ./run_one.sh kong s2 RATE=800 DURATION=600s

$ mkdir -p ~/campaign
$ setsid nohup ~/load-tests/campaign_phase1.sh > ~/campaign/phase1.log 2>&1 < /dev/null &
$ ~/load-tests/campaign_status.sh          # progress at any time
# after part 1: switch terraform.tfvars to the rate-limit profile, apply, run testbed-sync, then
$ setsid nohup ~/load-tests/campaign_phase2.sh > ~/campaign/phase2.log 2>&1 < /dev/null &
```

## Analysing the results

The analysis is done on the local computer. Once the results have been downloaded from the bucket, `summarize.py` puts all runs into one table, `smoke_matrix.py` builds the security matrix and `plots.py` produces the statistics (Kruskal–Wallis, Mann–Whitney U with Holm correction, ε² and Cliff's δ) and the figures. The scripts write their output to the folder they are run from, so they should be run from the folder that holds the campaign results.


```powershell
PS> cd C:\Dev\gateway-testbed
PS> aws s3 sync "s3://$B/results/" campaigns\final\
PS> cd campaigns\final
PS> py -m pip install pandas matplotlib scipy
PS> py ..\..\analysis\summarize.py (Get-ChildItem -Directory final_*).Name
PS> py ..\..\analysis\smoke_matrix.py <folder-with-smoke-csv-files>
PS> py ..\..\analysis\plots.py --out figures
PS> py ..\..\analysis\cost_plot.py --out figures
```

## Tearing it down

`terraform destroy` removes everything except the results bucket, which is left in place on purpose (Terraform reports `BucketNotEmpty` for it, which is expected). An idle environment still costs money, so it shouldn't be left running between sessions.


```powershell
PS> terraform -chdir=infra/envs/testbed destroy
```

## Things to keep in mind

- `terraform.tfvars`, the Terraform state, `.terraform/` and `gateways/kong/cognito-key.json` are git-ignored and must never be committed.
- Anything shown in angle brackets, such as `<account-id>` or `<bucket>`, has to be replaced with your own values.
- Redis runs as a sidecar container rather than a managed service, and CloudWatch is the only source of resource metrics, at a 1-minute resolution; both are limitations of this set-up.
