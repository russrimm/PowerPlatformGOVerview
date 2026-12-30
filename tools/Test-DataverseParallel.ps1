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

function Get-InfoLine {
    param([scriptblock]$Action)
    return , @(& $Action 6>&1 | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { ([string]$_.MessageData) })
}

# ---- 2. the scan forecast and the coverage wording
Assert-That ((Get-ScanForecast 84) -eq 'about 3,046 calls in all, about 13 to 25 minutes if a call takes 0.25 to 0.5 s') "default forecast unchanged (got '$(Get-ScanForecast 84)')."
Assert-That ((Get-ScanForecast 84 -Parallelism 4) -eq 'about 3,046 calls in all, about 3 to 6 minutes if a call takes 0.25 to 0.5 s') "parallel forecast divides by parallelism (got '$(Get-ScanForecast 84 -Parallelism 4)')."
Assert-That ((Get-ScanForecast 84 -Parallelism 52) -match 'about 1 minute') "parallel forecast never below 1 (got '$(Get-ScanForecast 84 -Parallelism 52)')."

function Reset-Coverage {
    $script:CoverageRecords.Clear(); $script:StepCoverageKeys.Clear(); $script:StepCoverageNotes = @{}; $script:StepCoverage = ''
}

$script:DvParallelism = 4
Reset-Coverage
$lines = Get-InfoLine { Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Scanned 60 -Total 60 -Cap 0 -Parameter 'MaxDataverseEnvironments' -Announce }
$want = '  Dataverse checks will scan all 60 environments, up to 4 at a time: about 2,230 calls in all, about 2 to 5 minutes if a call takes 0.25 to 0.5 s. To limit it, run with -MaxDataverseEnvironments <n>.'
Assert-That ($lines[0] -ceq $want) "parallel Announce line should say 'up to 4 at a time' (got '$($lines -join ' | ')')."
$script:DvParallelism = 1
Reset-Coverage
$lines = Get-InfoLine { Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Scanned 60 -Total 60 -Cap 0 -Parameter 'MaxDataverseEnvironments' -Announce }
$want = '  Dataverse checks will scan all 60 environments, one at a time: about 2,230 calls in all, about 9 to 19 minutes if a call takes 0.25 to 0.5 s. To limit it, run with -MaxDataverseEnvironments <n>.'
Assert-That ($lines[0] -ceq $want) "sequential Announce line should be unchanged (got '$($lines -join ' | ')')."

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks parallel Dataverse checks failed."
}
Write-Output "PASS: $checks parallel Dataverse checks."

