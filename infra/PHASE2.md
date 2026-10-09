# Phase 2: Network, ECS cluster and backend service

## What this creates

| Resource | Details |
|---|---|
| VPC `10.20.0.0/16` | 2 public and 2 private subnets in two AZs. **All test components run in the first (primary) AZ** |
| NAT gateway (1) | Lets private instances reach ECR, CloudWatch and SSM |
| S3 gateway endpoint | Free; ECR image layers are pulled without NAT charges |
| ECS cluster `testbed-cluster` | Container Insights on (CPU and memory per task) |
| Backend host group | 1 × `c5.large`, ECS-optimised Amazon Linux 2023, attribute `role=backend` |
| Backend service `testbed-backend` | 2 tasks (1 vCPU / 1 GB each) of your ECR image, fixed count |
| Internal NLB `testbed-backend-nlb` | TCP 8080 → tasks; health check HTTP `:8081/actuator/health/readiness` |
| Test instance | 1 × `t3.micro` in the private subnet, reached with Session Manager, for checks only |

**Approximate cost while running: about US$0.20 per hour (around US$5 per day).** Most of that is the NAT gateway, the NLB and the c5.large. Destroy the environment when you're not working (see the end of this file).

## Before you start

- Phase 1 is done: the image is in ECR with tag `1.0.0`.
- The Session Manager plugin is installed. Check with `session-manager-plugin --version`; if it's missing, run `winget install -e --id Amazon.SessionManagerPlugin`.

## 1. Add the Phase 2 values to `terraform.tfvars`

Open `infra\envs\testbed\terraform.tfvars` and add the lines below, using your own account ID:

```hcl
backend_image         = "<account-id>.dkr.ecr.eu-west-1.amazonaws.com/gateway-testbed-backend:1.0.0"
backend_instance_type = "c5.large"
enable_test_instance  = true
```

## 2. Apply

```powershell
$env:AWS_PROFILE = "testbed"
cd C:\Dev\gateway-testbed\infra\envs\testbed
terraform init        # needed again because new modules were added
terraform plan        # review: roughly 30 resources to add
terraform apply       # type: yes  (takes about 5–8 minutes; the NAT gateway and NLB are slowest)
terraform output
```

## 3. Check the backend service is healthy

Allow 2–3 minutes after `apply` for the host to join the cluster and the tasks to start.

```powershell
# Desired and running task counts should both be 2
aws ecs describe-services --cluster testbed-cluster --services testbed-backend `
  --query "services[0].{desired:desiredCount,running:runningCount,events:events[0].message}"

# Both targets should be "healthy"
$TG = aws elbv2 describe-target-groups --names testbed-backend-api --query "TargetGroups[0].TargetGroupArn" --output text
aws elbv2 describe-target-health --target-group-arn $TG --query "TargetHealthDescriptions[].TargetHealth.State"
```

## 4. Call the backend through the NLB from inside the VPC

```powershell
$TEST = terraform output -raw test_instance_id
$NLB  = terraform output -raw backend_nlb_dns
$NLB                                              # copy this value
aws ssm start-session --target $TEST
```

Inside the session, which is a Linux shell, paste the commands below, replacing `<NLB>` with the value you copied:

```bash
NLB=<NLB>
curl -s http://$NLB:8080/api/ping; echo
curl -s "http://$NLB:8080/api/items?size=3"; echo
curl -s -X POST -H 'Content-Type: application/json' -d '{"name":"cloud","price":2}' http://$NLB:8080/api/items; echo
curl -s "http://$NLB:8080/api/compute?iterations=2000"; echo
# Both tasks should answer: run this a few times and look for two different X-Served-By values
for i in 1 2 3 4 5 6; do curl -s -D - -o /dev/null http://$NLB:8080/api/ping | grep -i x-served-by; done
exit
```

**Done when:** the service shows 2 of 2 tasks running, both targets are healthy, the curls return JSON, and two different `X-Served-By` values appear.

## Troubleshooting

| Symptom | Where to look / fix |
|---|---|
| `running: 0`, event says "no container instance met all of its requirements" | The host hasn't joined yet. Wait 3 minutes. Then check: `aws ecs list-container-instances --cluster testbed-cluster` |
| Tasks start and then stop | Logs: CloudWatch → Log groups → `/ecs/testbed-backend`. Also `aws ecs describe-tasks` → `stoppedReason` |
| `CannotPullContainerError` | Check that the image URI and tag in `terraform.tfvars` exactly match ECR |
| Targets `unhealthy` | The app takes about 20 s to start; wait. If it stays unhealthy, check the logs and that `/actuator/health/readiness` returns 200 on 8081 |
| `start-session` fails with "TargetNotConnected" | Wait 2–3 minutes after the instance launches; check that the Session Manager plugin is installed |

## Stopping costs between sessions

```powershell
terraform destroy      # type: yes
```

This removes everything, including the network and ECS. The S3 results bucket is kept by design: if it holds files, the destroy reports an error for the bucket only, and everything else is still removed. Running `terraform apply` again rebuilds the whole environment in about 8 minutes.
