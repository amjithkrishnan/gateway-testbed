# Infrastructure: IAM and account set-up (personal AWS account)

## Step 1: Secure the root account (console, once)

Sign in as the **root user** (your account email).

1. **Turn on MFA for root:** account menu (top right) → Security credentials → Assign MFA device. An authenticator app is fine.
2. **Let IAM users see billing:** account menu → Account → "IAM user and role access to Billing information" → Edit → **Activate**. Without this, your admin user can't see the budget you create in Step 4.
3. Sign out. **Don't use root again** except for account-level emergencies.

## Step 2: Create your admin user (console, once)

Still as root, or later as any admin:

1. Go to IAM → Users → **Create user**.
   - User name: `<admin-user>`
   - Tick "Provide user access to the AWS Management Console". Choose "I want to create an IAM user" and set a custom password.
2. Permissions: **Attach policies directly** → `AdministratorAccess`.
3. Create the user and note the console sign-in URL (`https://<account-id>.signin.aws.amazon.com/console`).
4. Sign in as `<admin-user>`, then go to IAM → Users → `<admin-user>` → Security credentials and **assign MFA**.
5. In the same place, choose **Create access key** → "Command Line Interface (CLI)". Copy the key ID and secret; the secret is shown only once.

## Step 3: Configure the AWS CLI on your machine

```bash
aws configure --profile testbed
#   AWS Access Key ID:     <from step 2.5>
#   AWS Secret Access Key: <from step 2.5>
#   Default region name:   eu-west-1
#   Default output format: json

export AWS_PROFILE=testbed            # add to ~/.bashrc or ~/.zshrc
aws sts get-caller-identity           # Arn must end in :user/<admin-user>
```

Keys live in `~/.aws/credentials` and never go into the repository. If a key is ever exposed, deactivate it in IAM immediately and create a new one.

## Step 4: Create the budget, results bucket and IAM roles with Terraform

```bash
cd infra/envs/testbed
cp terraform.tfvars.example terraform.tfvars    # set budget_email
terraform init
terraform plan        # review: 1 budget, 1 S3 bucket (+ settings), 4 roles, 3 instance profiles, API GW account setting
terraform apply
```

This creates:

| Resource | Purpose |
|---|---|
| `testbed-monthly` budget | Emails at 50% and 80% of actual spend and 100% of forecast |
| `testbed-results-<account>-eu-west-1` bucket | Raw k6 and security results (private, versioned, kept on destroy) |
| `testbed-ecs-task-execution` role | Every ECS task: pull images from ECR, write logs |
| `testbed-ecs-instance` role + profile | EC2 hosts of the ECS cluster (ECS agent + Session Manager) |
| `testbed-loadgen` role + profile | k6 instance: Session Manager + read/write to the results bucket only |
| `testbed-monitoring` role + profile | Prometheus/Grafana: ECS/EC2 discovery + CloudWatch read |
| `testbed-apigw-cloudwatch` role | Lets API Gateway write access logs (account-level setting) |

## Step 5: Verify

```bash
terraform output
aws iam get-role --role-name testbed-ecs-task-execution --query 'Role.Arn'
aws budgets describe-budgets --account-id $(aws sts get-caller-identity --query Account --output text) \
  --query 'Budgets[].BudgetName'
```

## Notes

- **Least privilege:** the gateways and backend call no AWS APIs, so they get no task role. The load generator can reach only the results bucket.
- **No SSH keys:** connect to any instance with `aws ssm start-session --target <instance-id>`. This needs the Session Manager plugin for the AWS CLI installed locally.
- **State:** `terraform.tfstate` is local and git-ignored. Back it up (for example to a private folder); losing it means deleting resources by hand.
- **Teardown:** `terraform destroy` removes everything except the results bucket (`force_destroy = false`) and the account-level API Gateway logging setting.
