# Kong Gateway OSS

The Kong configuration is built by Terraform (`infra/modules/kong/main.tf`, `local.declarative`)
and passed to Kong as `KONG_DECLARATIVE_CONFIG_STRING`. Print the exact configuration under test:

    terraform -chdir=infra/envs/testbed output -raw kong_declarative_config

`cognito-key.json` (git-ignored) is written by `scripts/make-kong-key.ps1`. It holds the public key
that signs the current Cognito user pool's access tokens. Re-run the script after every Cognito rebuild.
