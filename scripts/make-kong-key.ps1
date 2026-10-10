<#
.SYNOPSIS
  Writes gateways/kong/cognito-key.json: the public key (PEM) that signs this user pool's
  access tokens. Terraform puts it into Kong's jwt credentials.

.DESCRIPTION
  Kong OSS's jwt plugin checks RS256 signatures against one fixed PEM key per credential;
  it cannot read a JWKS URL. Cognito publishes two keys (one signs ID tokens, the other
  access tokens), so this script:
    1. gets a real access token (reader) and reads its "kid" header,
    2. downloads the user pool's JWKS and picks the key with that kid,
    3. converts the JWK (modulus n, exponent e) to a PEM public key,
    4. verifies the token's signature with that key (self-check),
    5. writes {user_pool_id, kid, pem} to gateways/kong/cognito-key.json.
  Run it again whenever Cognito is rebuilt (after terraform destroy / apply).
#>
param(
  [string]$Region = $(if ($env:AWS_REGION) { $env:AWS_REGION } else { "eu-west-1" }),
  [string]$Prefix = "testbed"
)
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here

function ConvertFrom-Base64UrlBytes([string]$s) {
  $s = $s.Replace('-', '+').Replace('_', '/')
  switch ($s.Length % 4) { 2 { $s += "==" } 3 { $s += "=" } }
  return [Convert]::FromBase64String($s)
}

# ---- minimal DER encoder (enough for an RSA SubjectPublicKeyInfo)
function Get-DerLength([int]$len) {
  if ($len -lt 0x80) { return [byte[]]@($len) }
  $bytes = @()
  while ($len -gt 0) { $bytes = @([byte]($len -band 0xFF)) + $bytes; $len = $len -shr 8 }
  return [byte[]](@([byte](0x80 -bor $bytes.Count)) + $bytes)
}
function New-DerTlv([byte]$tag, [byte[]]$value) {
  return [byte[]](@($tag) + (Get-DerLength $value.Length) + $value)
}
function New-DerInteger([byte[]]$unsigned) {
  # strip leading zeros, then add one back if the high bit is set (keeps the number positive)
  $i = 0; while ($i -lt $unsigned.Length - 1 -and $unsigned[$i] -eq 0) { $i++ }
  $v = [byte[]]$unsigned[$i..($unsigned.Length - 1)]
  if ($v[0] -band 0x80) { $v = [byte[]](@([byte]0) + $v) }
  return New-DerTlv 0x02 $v
}
function ConvertTo-RsaPublicPem([byte[]]$n, [byte[]]$e) {
  $rsaPublicKey = New-DerTlv 0x30 ([byte[]]((New-DerInteger $n) + (New-DerInteger $e)))
  # AlgorithmIdentifier: OID 1.2.840.113549.1.1.1 (rsaEncryption) + NULL
  $algId = [byte[]](0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00)
  $bitString = New-DerTlv 0x03 ([byte[]](@([byte]0) + $rsaPublicKey))
  $spki = New-DerTlv 0x30 ([byte[]]($algId + $bitString))
  $b64 = [Convert]::ToBase64String($spki)
  $lines = for ($i = 0; $i -lt $b64.Length; $i += 64) { $b64.Substring($i, [Math]::Min(64, $b64.Length - $i)) }
  return "-----BEGIN PUBLIC KEY-----`n" + ($lines -join "`n") + "`n-----END PUBLIC KEY-----`n"
}

# ---- 1. token and kid
Write-Host "Getting a reader access token..."
$token = & "$here\get-token.ps1" reader -Region $Region -Prefix $Prefix
$parts = $token.Split('.')
$header = [Text.Encoding]::UTF8.GetString((ConvertFrom-Base64UrlBytes $parts[0])) | ConvertFrom-Json
$kid = $header.kid
Write-Host "  access-token kid: $kid"

# ---- 2. JWKS
$poolId  = (aws ssm get-parameter --region $Region --name "/$Prefix/cognito/user_pool_id" --query Parameter.Value --output text).Trim()
$jwksUri = (aws ssm get-parameter --region $Region --name "/$Prefix/cognito/jwks_uri" --query Parameter.Value --output text).Trim()
if ($LASTEXITCODE -ne 0 -or -not $jwksUri) { throw "Could not read Cognito parameters from SSM." }
$jwks = Invoke-RestMethod -Uri $jwksUri
if ($jwks -is [string]) { $jwks = $jwks | ConvertFrom-Json }
$jwk = $jwks.keys | Where-Object { $_.kid -eq $kid }
if (-not $jwk) { throw "No key with kid $kid in $jwksUri" }

# ---- 3. JWK -> PEM
$n = ConvertFrom-Base64UrlBytes $jwk.n
$e = ConvertFrom-Base64UrlBytes $jwk.e
$pem = ConvertTo-RsaPublicPem $n $e

# ---- 4. self-check: the token's signature must verify with (n, e)
$rsa = [Security.Cryptography.RSA]::Create()
$p = New-Object Security.Cryptography.RSAParameters
$p.Modulus = $n; $p.Exponent = $e
$rsa.ImportParameters($p)
$data = [Text.Encoding]::ASCII.GetBytes("$($parts[0]).$($parts[1])")
$sig  = ConvertFrom-Base64UrlBytes $parts[2]
$ok = $rsa.VerifyData($data, $sig, [Security.Cryptography.HashAlgorithmName]::SHA256,
                      [Security.Cryptography.RSASignaturePadding]::Pkcs1)
if (-not $ok) { throw "Signature check FAILED with key $kid - not writing the file." }
Write-Host "  signature verified with this key"

# ---- 5. write (UTF-8 without BOM, so Terraform can read it)
$outDir = Join-Path $root "gateways\kong"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$out = Join-Path $outDir "cognito-key.json"
$json = [ordered]@{ user_pool_id = $poolId; kid = $kid; pem = $pem } | ConvertTo-Json
[IO.File]::WriteAllText($out, $json, (New-Object Text.UTF8Encoding $false))
Write-Host "Wrote $out (user pool $poolId)" -ForegroundColor Green
