# Phase 3: Identity (Amazon Cognito)

## What this creates

| Resource | Details |
|---|---|
| User pool `testbed-users` | Admin-created users only, no self sign-up, no MFA |
| Domain `testbed-<account-id>` | Gives the OAuth token endpoint `https://testbed-<account-id>.auth.eu-west-1.amazoncognito.com/oauth2/token` |
| Resource server `testbed` | Scopes `items.read`, `items.write`, `admin` |
| Machine clients | `testbed-reader` (items.read), `testbed-writer` (items.read items.write), `testbed-admin` (all three). Client-credentials grant, with a secret |
| User client `testbed-user` | `USER_PASSWORD_AUTH`, no secret |
| Test users | `user1`, `user2` with random 20-character passwords. Names match the backend's seeded user ids, for the API1 tests |
| SSM parameters | Everything the scripts and gateways need, under `/testbed/cognito/...`; secrets and passwords are SecureString |

Tokens are RS256-signed JWTs that last 60 minutes, which covers one full measurement run.

**Cost:** about zero. The user pool's free tier covers far more users than you need. Machine (client-credentials) token requests have a small charge per request, so **get one token per client per run and reuse it**. Never fetch a token per API call; the scripts and the load generator are written that way.

## 1. Apply

```powershell
$env:AWS_PROFILE = "testbed"
cd C:\Dev\gateway-testbed\infra\envs\testbed
terraform init        # needed once: installs the new "random" provider
terraform plan        # review: about 20 resources to add (more if Phase 2 was destroyed)
terraform apply       # type: yes  (about 1 minute for Cognito alone)
terraform output cognito_machine_client_ids
```

If you destroyed the environment after Phase 2, this apply rebuilds Phase 2 as well (about 8 minutes). That's expected.

## 2. Get a token and look at it

From the project root:

```powershell
cd C:\Dev\gateway-testbed

# If PowerShell refuses to run scripts, allow local scripts for this window only:
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

.\scripts\get-token.ps1 reader -Decode
.\scripts\get-token.ps1 user1 -Decode

$T = .\scripts\get-token.ps1 writer      # keep a raw token in a variable for later phases
$T.Length                                 # around 900-1100 characters
```

What to look for in `-Decode`:

| Claim | Machine token (`reader`) | User token (`user1`) |
|---|---|---|
| header `alg` | `RS256` | `RS256` |
| `iss` | `https://cognito-idp.eu-west-1.amazonaws.com/<pool-id>` | same |
| `token_use` | `access` | `access` |
| `client_id` | the reader client id | the user client id |
| `scope` | `testbed/items.read` | `aws.cognito.signin.user.admin` (no custom scopes on this flow; expected) |
| `username` | (none) | `user1` |

## 3. Run the full check

```powershell
.\scripts\check-cognito.ps1
```

It gets a token for all five identities and checks `alg`, `iss`, `token_use`, `client_id`, the scope set for each machine client, and `username` for each user. The total should be 25 PASS and 0 FAIL.

**Done when:** `check-cognito.ps1` reports `Failed: 0`.

## 4. (Optional) The same from inside the VPC

The load generator will fetch tokens on Linux with `scripts/get-token.sh`. To try it on the test instance, copy the script contents over in the Session Manager shell (or wait for Phase 8, which ships it automatically):

```bash
export AWS_REGION=eu-west-1
./get-token.sh reader | cut -c1-40     # prints the start of a token
```

The test instance uses the `testbed-loadgen` role, which can now read `/testbed/*` parameters.

## Why these choices (for your methodology chapter)

- **One identity provider for all three gateways.** Every gateway validates the same tokens from the same issuer, so identity is a controlled variable and differences come from the gateway, not the IdP.
- **Scopes map one-to-one to the authorisation tests.** reader → GET only; writer → GET and POST; admin → `/api/admin/*`. A reader token on POST or an admin route must give 403 (OWASP API5, function-level authorisation).
- **User tokens for API1.** The token's `username` claim is what a gateway would have to compare against `{userId}` in `/api/users/{userId}/orders`. None of the three gateways does this by configuration alone, which is a finding in itself.
- **Secrets never touch Git or the console.** They live in Terraform state (git-ignored) and in SSM SecureString parameters.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Could not read SSM parameter` | Set `$env:AWS_PROFILE = "testbed"` and check `terraform apply` finished |
| Token endpoint: "The remote name could not be resolved" | The new domain takes a minute or two to appear in DNS. Wait and retry |
| `invalid_client` | The client id and secret don't match. Re-run `terraform apply` |
| `invalid_scope` | You asked for a scope that client doesn't have. The scripts request none, which returns all of the client's allowed scopes |
| User token: `NotAuthorizedException` | Password mismatch. Run `terraform apply -replace="module.cognito.random_password.user[\"user1\"]"` |
| User token: `InvalidParameterException ... USER_PASSWORD_AUTH` | The user client is missing that flow. Check `explicit_auth_flows` and re-apply |
| `Set-ExecutionPolicy` blocked | Run the script as `powershell -ExecutionPolicy Bypass -File .\scripts\get-token.ps1 reader` |

## Stopping costs

Cognito costs nothing while idle, but the Phase 2 resources do. Run `terraform destroy` when you finish. A fresh `apply` creates a new user pool with **new client ids and secrets**. That's fine, because everything reads them from SSM and Terraform outputs and nothing is hard-coded.
