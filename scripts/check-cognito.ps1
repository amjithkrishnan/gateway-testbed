<#
.SYNOPSIS
  Phase 3 "Done when" check: gets a token for every client and test user and checks
  the claims the gateways will rely on (alg, iss, client_id, token_use, scope, username).
#>
param(
  [string]$Region = $(if ($env:AWS_REGION) { $env:AWS_REGION } else { "eu-west-1" }),
  [string]$Prefix = "testbed"
)
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path

function ConvertFrom-Base64Url([string]$s) {
  $s = $s.Replace('-', '+').Replace('_', '/')
  switch ($s.Length % 4) { 2 { $s += "==" } 3 { $s += "=" } }
  return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($s))
}

$issuer = (aws ssm get-parameter --region $Region --name "/$Prefix/cognito/issuer" --query Parameter.Value --output text).Trim()

$expected = [ordered]@{
  reader = @{ scope = "testbed/items.read" }
  writer = @{ scope = "testbed/items.read testbed/items.write" }
  admin  = @{ scope = "testbed/admin testbed/items.read testbed/items.write" }
  user1  = @{ username = "user1" }
  user2  = @{ username = "user2" }
}

$pass = 0; $fail = 0
function Check($ok, $msg) {
  if ($ok) { Write-Host "  PASS  $msg" -ForegroundColor Green; $script:pass++ }
  else     { Write-Host "  FAIL  $msg" -ForegroundColor Red;   $script:fail++ }
}

foreach ($name in $expected.Keys) {
  Write-Host "[$name]"
  try {
    $t = & "$here\get-token.ps1" $name -Region $Region -Prefix $Prefix
    $p = $t.Split('.')
    $h = ConvertFrom-Base64Url $p[0] | ConvertFrom-Json
    $c = ConvertFrom-Base64Url $p[1] | ConvertFrom-Json
    Check ($h.alg -eq "RS256")           "alg = RS256"
    Check ($c.iss -eq $issuer)           "iss = issuer"
    Check ($c.token_use -eq "access")    "token_use = access"
    Check ([bool]$c.client_id)           "client_id present"
    if ($expected[$name].scope) {
      # Cognito may order scopes differently, so compare as sets
      $got  = ($c.scope -split ' ' | Sort-Object) -join ' '
      $want = ($expected[$name].scope -split ' ' | Sort-Object) -join ' '
      Check ($got -eq $want) "scope = $want (got: $($c.scope))"
    }
    if ($expected[$name].username) {
      Check ($c.username -eq $expected[$name].username) "username = $($expected[$name].username)"
    }
  }
  catch { Check $false "token request failed: $($_.Exception.Message)" }
}

Write-Host ""
Write-Host "Passed: $pass  Failed: $fail"
if ($fail -gt 0) { exit 1 }
