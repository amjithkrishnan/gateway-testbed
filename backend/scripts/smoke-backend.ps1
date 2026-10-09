# Smoke test for the backend on its own (no gateway, no token). Windows PowerShell 5.1 and PowerShell 7.
# Usage:  powershell -ExecutionPolicy Bypass -File .\scripts\smoke-backend.ps1 [-Base http://localhost:8080] [-Mgmt http://localhost:8081]
param(
    [string]$Base = "http://localhost:8080",
    [string]$Mgmt = "http://localhost:8081"
)

$script:pass = 0
$script:fail = 0

function Get-Status {
    param([string]$Method, [string]$Url, [string]$Body)
    $req = @{ Uri = $Url; Method = $Method; UseBasicParsing = $true; ErrorAction = 'Stop' }
    if ($Body) { $req.Body = $Body; $req.ContentType = 'application/json' }
    try {
        return [int](Invoke-WebRequest @req).StatusCode
    } catch {
        if ($_.Exception.Response) { return [int]$_.Exception.Response.StatusCode }
        return 0   # no response at all: backend not running?
    }
}

function Check {
    param([string]$Name, [int]$Want, [string]$Method, [string]$Url, [string]$Body)
    $got = Get-Status -Method $Method -Url $Url -Body $Body
    if ($got -eq $Want) {
        Write-Host ("PASS  {0,-34} {1}" -f $Name, $got) -ForegroundColor Green
        $script:pass++
    } else {
        Write-Host ("FAIL  {0,-34} expected {1}, got {2}" -f $Name, $Want, $got) -ForegroundColor Red
        $script:fail++
    }
}

$null = Get-Status -Method POST -Url "$Base/internal/reset"

Check "health (management port)"     200 GET  "$Mgmt/actuator/health"
Check "prometheus (management port)" 200 GET  "$Mgmt/actuator/prometheus"
Check "ping"                         200 GET  "$Base/api/ping"
Check "LIST items"                   200 GET  "$Base/api/items?page=0&size=20"
Check "LIST oversized page"          400 GET  "$Base/api/items?size=5000"
Check "READ item"                    200 GET  "$Base/api/items/1"
Check "READ missing item"            404 GET  "$Base/api/items/999999"
Check "CREATE item"                  201 POST "$Base/api/items" '{"name":"Smoke","price":1.50}'
Check "CREATE invalid body"          400 POST "$Base/api/items" '{"price":-1}'
Check "COMPUTE"                      200 GET  "$Base/api/compute?iterations=2000"
Check "orders for user1"             200 GET  "$Base/api/users/user1/orders"
Check "admin stats"                  200 GET  "$Base/api/admin/stats"
Check "unknown route"                404 GET  "$Base/api/v0/legacy"
Check "actuator NOT on API port"     404 GET  "$Base/actuator/health"

try {
    $h = (Invoke-WebRequest -Uri "$Base/api/ping" -UseBasicParsing).Headers
    Write-Host "Backend headers:"
    Write-Host ("  X-Served-By:       {0}" -f $h['X-Served-By'])
    Write-Host ("  X-Backend-Time-Ms: {0}" -f $h['X-Backend-Time-Ms'])
} catch { Write-Host "Could not read headers: $($_.Exception.Message)" }

$null = Get-Status -Method POST -Url "$Base/internal/reset"
Write-Host "----"
Write-Host ("passed: {0}  failed: {1}" -f $script:pass, $script:fail)
if ($script:fail -gt 0) { exit 1 } else { exit 0 }
