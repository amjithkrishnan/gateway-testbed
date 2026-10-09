<#
.SYNOPSIS
  Gets an access token from the test-bed's Cognito user pool and prints it.

.DESCRIPTION
  Machine clients (reader, writer, admin) use the OAuth client-credentials grant.
  Test users (user1, user2) use USER_PASSWORD_AUTH through the user client.
  All ids, secrets and passwords are read from SSM Parameter Store (/testbed/cognito/...),
  so nothing has to be copied by hand.

  Cognito charges per machine token request, so get one token and reuse it until it
  expires (60 minutes). Never fetch a token per API call.

.EXAMPLE
  .\scripts\get-token.ps1 reader
  $T = .\scripts\get-token.ps1 writer          # keep it in a variable
  .\scripts\get-token.ps1 user1 -Decode        # print the claims instead of the token
#>
param(
  [Parameter(Mandatory = $true, Position = 0)]
  [ValidateSet("reader", "writer", "admin", "user1", "user2")]
  [string]$Client,

  [switch]$Decode,

  [string]$Region = $(if ($env:AWS_REGION) { $env:AWS_REGION } else { "eu-west-1" }),
  [string]$Prefix = "testbed"
)

$ErrorActionPreference = "Stop"

function Get-Param([string]$Name, [switch]$Secure) {
  $cliArgs = @("ssm", "get-parameter", "--region", $Region, "--name", "/$Prefix/cognito/$Name",
            "--query", "Parameter.Value", "--output", "text")
  if ($Secure) { $cliArgs += "--with-decryption" }
  $v = & aws @cliArgs
  if ($LASTEXITCODE -ne 0 -or -not $v) { throw "Could not read SSM parameter /$Prefix/cognito/$Name (is AWS_PROFILE set and Phase 3 applied?)" }
  return $v.Trim()
}

function ConvertFrom-Base64Url([string]$s) {
  $s = $s.Replace('-', '+').Replace('_', '/')
  switch ($s.Length % 4) { 2 { $s += "==" } 3 { $s += "=" } }
  return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($s))
}

if ($Client -like "user*") {
  # ---- user token: InitiateAuth (USER_PASSWORD_AUTH) against the public Cognito API
  $clientId = Get-Param "clients/user/id"
  $password = Get-Param "users/$Client/password" -Secure
  $body = @{
    AuthFlow       = "USER_PASSWORD_AUTH"
    ClientId       = $clientId
    AuthParameters = @{ USERNAME = $Client; PASSWORD = $password }
  } | ConvertTo-Json -Depth 3
  $resp = Invoke-RestMethod -Method Post -Uri "https://cognito-idp.$Region.amazonaws.com/" `
            -Headers @{ "X-Amz-Target" = "AWSCognitoIdentityProviderService.InitiateAuth" } `
            -ContentType "application/x-amz-json-1.1" -Body $body
  if ($resp -is [string]) { $resp = $resp | ConvertFrom-Json }
  $token = $resp.AuthenticationResult.AccessToken
}
else {
  # ---- machine token: OAuth2 client-credentials grant at the user pool domain
  $endpoint = Get-Param "token_endpoint"
  $clientId = Get-Param "clients/$Client/id"
  $secret   = Get-Param "clients/$Client/secret" -Secure
  $basic    = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("${clientId}:${secret}"))
  $resp = Invoke-RestMethod -Method Post -Uri $endpoint `
            -Headers @{ Authorization = "Basic $basic" } `
            -ContentType "application/x-www-form-urlencoded" `
            -Body "grant_type=client_credentials"
  $token = $resp.access_token
}

if (-not $token) { throw "No access token returned for '$Client'." }

if ($Decode) {
  $parts  = $token.Split('.')
  $header = ConvertFrom-Base64Url $parts[0] | ConvertFrom-Json
  $claims = ConvertFrom-Base64Url $parts[1] | ConvertFrom-Json
  Write-Host "--- header" -ForegroundColor Cyan
  $header | Format-List | Out-String | Write-Host
  Write-Host "--- claims" -ForegroundColor Cyan
  $claims | Format-List | Out-String | Write-Host
  $exp = [DateTimeOffset]::FromUnixTimeSeconds([long]$claims.exp).LocalDateTime
  Write-Host "expires: $exp"
}
else {
  Write-Output $token
}
