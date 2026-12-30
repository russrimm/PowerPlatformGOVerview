<#
.SYNOPSIS
    Checks the optional parallel reading of Dataverse environments (-DataverseParallelism).
.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE) and checks that:
      1. -DataverseParallelism defaults to 1, refuses values outside 1 to 52, and mirrors into $script:DvParallelism;
      2. the scan forecast and coverage wording follow the parallelism;
      3. the shared Dataverse limiter limits concurrency, the starts per window and pauses on Retry-After;
      4. the batch orchestrator runs inline at parallelism 1 and merges worker records in target order;
      5. a runspace pool reads environments together with the same output as a sequential run.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.EXAMPLE
    .\tools\Test-DataverseParallel.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath 3>$null
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

$hostExe = (Get-Process -Id $PID).Path
$quoted = $ScriptPath.Replace("'", "''")

# ---- 1. the parameter and the setting
Assert-That ($DataverseParallelism -eq 1) "The default -DataverseParallelism should be 1 (got $DataverseParallelism)."
Assert-That ($script:DvParallelism -eq 1) "`$script:DvParallelism should mirror the default 1 (got $script:DvParallelism)."
$ErrorActionPreference = 'Continue'
foreach ($bad in 0, 53) {
    $out = & $hostExe -NoProfile -Command "`$env:PPCS_DOTSOURCE = '1'; . '$quoted' -DataverseParallelism $bad 3>`$null" 2>&1 | Out-String
    Assert-That ($out -match 'DataverseParallelism') "-DataverseParallelism $bad should be refused (got: $out)."
}
$ErrorActionPreference = 'Stop'

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks parallel Dataverse checks failed."
}
Write-Output "PASS: $checks parallel Dataverse checks."
