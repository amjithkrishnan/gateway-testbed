#!/usr/bin/env bash
# Linux version of get-token.ps1, for the test instance / load generator.
# Needs: aws CLI, curl, python3 (all present on Amazon Linux 2023).
# Usage: ./get-token.sh reader|writer|admin|user1|user2
# Cognito charges per machine token request: get one token per run and reuse it.
set -euo pipefail
CLIENT="${1:?usage: get-token.sh reader|writer|admin|user1|user2}"
REGION="${AWS_REGION:-eu-west-1}"
PREFIX="${PREFIX:-testbed}"

param() {  # param <name> [secure]
  aws ssm get-parameter --region "$REGION" --name "/$PREFIX/cognito/$1" \
    ${2:+--with-decryption} --query Parameter.Value --output text
}

case "$CLIENT" in
  user*)
    CID=$(param clients/user/id)
    PW=$(param "users/$CLIENT/password" secure)
    curl -sf -X POST "https://cognito-idp.$REGION.amazonaws.com/" \
      -H 'X-Amz-Target: AWSCognitoIdentityProviderService.InitiateAuth' \
      -H 'Content-Type: application/x-amz-json-1.1' \
      -d "{\"AuthFlow\":\"USER_PASSWORD_AUTH\",\"ClientId\":\"$CID\",\"AuthParameters\":{\"USERNAME\":\"$CLIENT\",\"PASSWORD\":\"$PW\"}}" \
    | python3 -c 'import sys,json; print(json.load(sys.stdin)["AuthenticationResult"]["AccessToken"])'
    ;;
  reader|writer|admin)
    EP=$(param token_endpoint)
    CID=$(param "clients/$CLIENT/id")
    SEC=$(param "clients/$CLIENT/secret" secure)
    curl -sf -X POST "$EP" -u "$CID:$SEC" \
      -H 'Content-Type: application/x-www-form-urlencoded' \
      -d 'grant_type=client_credentials' \
    | python3 -c 'import sys,json; print(json.load(sys.stdin)["access_token"])'
    ;;
  *) echo "unknown client: $CLIENT" >&2; exit 2 ;;
esac
