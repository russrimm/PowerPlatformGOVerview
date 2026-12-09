<#
.SYNOPSIS
    Checks that unavailable history evidence never becomes configuration drift.
.DESCRIPTION
    Runs the real history reader and comparison functions without a tenant. Uses
    local CSVs and an exclusive file lock for deterministic unreadable evidence.
    Needs PowerShell 7 and runs in CI on PowerShell 7; exits 1 on failure.
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
$oldDotSource = $env:PPCS_DOTSOURCE
$env:PPCS_DOTSOURCE = '1'
. $ScriptPath

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}
function Get-TestFinding {
    param([string]$Relative, $Rows = @(), [string]$Status = 'Info')
    [pscustomobject]@{
        Key = 'F001'; Id = '2.3'; Topic = 2; Title = 'Tenant settings snapshot'
        Status = $Status; Severity = 'Low'; Value = ''; RollupKey = ''
        EvidenceFile = $Relative; Evidence = $Rows
    }
}
function Get-TestRun {
    param($Tables, [bool]$Current = $false)
    [pscustomobject]@{ Tables = $Tables; IsCurrent = $Current; When = [datetime]'2026-12-01' }
}
function Get-TestEvent {
    param($Before, $After)
    $events = New-Object System.Collections.ArrayList
    $pair = [pscustomobject]@{ Index = 1; From = (Get-TestRun $Before); To = (Get-TestRun $After $true) }
    Compare-TableSet -Pair $pair -List $events
    return $events.ToArray()
}

$temp = Join-Path ([IO.Path]::GetTempPath()) ('PPCS-HistoryEvidence-' + [guid]::NewGuid().ToString('N'))
$root = Join-Path $temp 'SecretTenant-history'
$outside = Join-Path $temp 'SecretTenant-history-other'
$locked = $null

try {
    [void][IO.Directory]::CreateDirectory((Join-Path $root 'evidence'))
    [void][IO.Directory]::CreateDirectory($outside)
    $utf8 = New-Object Text.UTF8Encoding($true)
    [IO.File]::WriteAllText((Join-Path $root 'evidence\old.csv'), "`"Setting`",`"Value`"`r`n`"Alpha`",`"Off`"`r`n`"Removed`",`"On`"`r`n", $utf8)
    [IO.File]::WriteAllText((Join-Path $root 'evidence\new.csv'), "`"Setting`",`"Value`"`r`n`"Alpha`",`"On`"`r`n`"Added`",`"On`"`r`n", $utf8)
    [IO.File]::WriteAllText((Join-Path $root 'evidence\empty.csv'), "`"Setting`",`"Value`"`r`n", $utf8)
    [IO.File]::WriteAllText((Join-Path $root 'evidence\zero.csv'), '', $utf8)
    [IO.File]::WriteAllText((Join-Path $outside 'outside.csv'), "`"Setting`",`"Value`"`r`n`"Outside`",`"On`"`r`n", $utf8)
    $unreadablePath = Join-Path $root 'evidence\SecretTenant-unreadable.csv'
    [IO.File]::WriteAllText($unreadablePath, "`"Setting`",`"Value`"`r`n`"Alpha`",`"On`"`r`n", $utf8)
    $locked = [IO.File]::Open($unreadablePath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)

    $old = Get-RunTableSet -Findings @(Get-TestFinding 'evidence\old.csv') -Dir $root
    $new = Get-RunTableSet -Findings @(Get-TestFinding 'evidence\new.csv') -Dir $root
    $events = @(Get-TestEvent $old $new)
    Assert-That ($events.Count -eq 3) 'Complete history must still produce three real changes.'
    Assert-That (@($events | Where-Object { $_.Change -eq 'Changed' -and $_.Item -eq 'Alpha' -and $_.Before -eq 'Off' -and $_.After -eq 'On' }).Count -eq 1) 'Complete history must preserve the changed row and values.'
    Assert-That (@($events | Where-Object { $_.Change -eq 'Added' -and $_.Item -eq 'Added' }).Count -eq 1) 'Complete history must preserve a real addition.'
    Assert-That (@($events | Where-Object { $_.Change -eq 'Removed' -and $_.Item -eq 'Removed' }).Count -eq 1) 'Complete history must preserve a real removal.'
    Assert-That (@(Get-TestEvent $old $old).Count -eq 0) 'Identical complete tables must have no drift.'

    foreach ($relative in @('evidence\empty.csv', 'evidence\zero.csv')) {
        $empty = Get-RunTableSet -Findings @(Get-TestFinding $relative) -Dir $root
        Assert-That ($empty.Count -eq 1) "$relative must remain a verified empty table."
        Assert-That (@(Get-TestEvent $empty $old | Where-Object { $_.Change -eq 'Added' }).Count -eq 2) "$relative to populated must report actual additions."
        Assert-That (@(Get-TestEvent $old $empty | Where-Object { $_.Change -eq 'Removed' }).Count -eq 2) "Populated to $relative must report actual removals."
        Assert-That (@(Get-TestEvent $empty $empty).Count -eq 0) 'Verified empty tables must compare without drift.'
    }
    $memoryEmpty = Get-RunTableSet -Findings @(Get-TestFinding '') -Memory
    Assert-That (@(Get-TestEvent $old $memoryEmpty | Where-Object { $_.Change -eq 'Removed' }).Count -eq 2) 'Current verified empty evidence needs no CSV reference.'
    $memory = Get-RunTableSet -Findings @(Get-TestFinding '' @([pscustomobject]@{ Setting = 'Alpha'; Value = 'Off' }, [pscustomobject]@{ Setting = 'Removed'; Value = 'On' })) -Memory
    Assert-That (@(Get-TestEvent $old $memory).Count -eq 0) 'In-memory evidence must still match the CSV round trip.'

    $read = Read-EvidenceCsv -Dir $root -Relative 'evidence\old.csv'
    Assert-That ($read.Available -and @($read.Rows).Count -eq 2) 'The evidence reader must retain complete rows as available.'
    $read = Read-EvidenceCsv -Dir $root -Relative 'evidence\empty.csv'
    Assert-That ($read.Available -and @($read.Rows).Count -eq 0) 'The evidence reader must distinguish verified empty rows from unavailable evidence.'
    $cases = @(
        @{ Relative = ''; Reason = 'reference was recorded' }
        @{ Relative = 'evidence\SecretTenant-missing.csv'; Reason = 'missing' }
        @{ Relative = 'evidence\SecretTenant-unreadable.csv'; Reason = 'could not be read' }
        @{ Relative = '..\SecretTenant-history-other\outside.csv'; Reason = 'outside' }
        @{ Relative = (Join-Path $outside 'outside.csv'); Reason = 'outside' }
    )
    foreach ($redacted in @($false, $true)) {
        $script:Redaction.Active = $redacted
        foreach ($case in $cases) {
            $read = Read-EvidenceCsv -Dir $root -Relative $case.Relative
            Assert-That (-not $read.Available -and $read.Reason -match $case.Reason) 'Unavailable reads must retain an explicit, accurate coverage reason.'
            $script:Limitations.Clear()
            $messages = @()
            $VerbosePreference = 'Continue'
            $unavailable = Get-RunTableSet -Findings @(Get-TestFinding $case.Relative) -Dir $root 4>&1 |
                ForEach-Object { if ($_ -is [System.Management.Automation.VerboseRecord]) { $messages += $_.Message } else { $_ } }
            $VerbosePreference = 'SilentlyContinue'
            Assert-That ($unavailable.Count -eq 0) 'Unavailable evidence must be excluded from the comparable table set.'
            Assert-That (@(Get-TestEvent $unavailable $old).Count -eq 0) 'Unavailable old evidence must not fabricate additions.'
            Assert-That (@(Get-TestEvent $old $unavailable).Count -eq 0) 'Unavailable new evidence must not fabricate removals.'
            Assert-That ($script:Limitations.Count -gt 0) 'Every unavailable evidence read must produce a visible limitation.'
            $text = (@($script:Limitations | ForEach-Object { "$($_.Area): $($_.Text)" }) + $messages) -join ' '
            Assert-That ($text -match 'drift' -and $text -match '2\.3') 'The limitation must identify the affected check and drift coverage.'
            Assert-That ($text -notmatch 'SecretTenant') 'Limitations and verbose messages must not expose tenant names or paths.'
        }
    }
    $script:Redaction.Active = $false
    $script:Limitations.Clear()
    $noReference = Get-TestFinding ''
    $noReference.PSObject.Properties.Remove('EvidenceFile')
    $absent = Get-RunTableSet -Findings @($noReference) -Dir $root
    Assert-That ($absent.Count -eq 0 -and $script:Limitations.Count -eq 1) 'Older findings with no EvidenceFile property must be unavailable, not verified empty.'
    $script:Redaction.Active = $true
    $named = Get-TestFinding 'evidence\SecretTenant-missing.csv'
    $named.Id = '2.1'; $named.Title = 'SecretTenant admin: active members'
    [void](Get-RunTableSet -Findings @($named) -Dir $root)
    Assert-That ((($script:Limitations | ConvertTo-Json) -notmatch 'SecretTenant')) 'A tenant-bearing finding title must not leak into the limitation.'
    $script:Redaction.Active = $false
    $script:Limitations.Clear()
    $notVerified = Get-RunTableSet -Findings @(Get-TestFinding 'evidence\old.csv' @() 'Unavailable') -Dir $root
    Assert-That ($notVerified.Count -eq 0 -and @(Get-TestEvent $old $notVerified).Count -eq 0) 'Not verified findings must remain excluded from comparisons.'

    # Exercise the persisted snapshot caller and the full drift model without
    # changing findings.json, run-summary.json, or their evidence references.
    $finding = Get-TestFinding 'evidence\SecretTenant-missing.csv'
    [IO.File]::WriteAllText((Join-Path $root 'findings.json'), (ConvertTo-Json -InputObject @($finding) -Depth 5), $utf8)
    $summary = [pscustomobject]@{ GeneratedAt = '2026-12-01T00:00:00Z'; Tenant = 'tenant-test'; ScriptVersion = 'existing'; Counts = @{ Info = 1 }; Kpis = @{} }
    [IO.File]::WriteAllText((Join-Path $root 'run-summary.json'), ($summary | ConvertTo-Json -Depth 5), $utf8)
    $candidate = [pscustomobject]@{ Dir = $root; Name = 'SecretTenant-history'; When = [datetime]'2026-12-01'; Tenant = 'tenant-test'; Summary = $summary }
    $read = Read-RunSnapshot -Candidate $candidate
    Assert-That ($null -ne $read.Snapshot -and $read.Problem -eq '') 'Missing configuration evidence must not discard an otherwise usable snapshot.'
    Assert-That ($read.Snapshot.Findings.Count -eq 1 -and $read.Snapshot.Tables.Count -eq 0) 'Snapshot findings must survive while unavailable tables are excluded.'
    $currentDir = Join-Path $temp 'current'
    [void][IO.Directory]::CreateDirectory($currentDir)
    $script:HistoryFolder = $temp
    $current = ConvertTo-RunSnapshot -Name 'current' -When ([datetime]'2026-12-02') -Version 'existing' -Tenant 'tenant-test' -Customer '' -Redacted $false `
        -Findings @(Get-TestFinding '' @([pscustomobject]@{ Setting = 'Alpha'; Value = 'On' })) -Kpis @{} -ApiTotal 0 -ApiOk 0 -Scope 'Full' `
        -Envs @() -Agents @() -Tables $new -IsCurrent $true
    $model = Get-DriftModel -Dir $currentDir -Current $current
    Assert-That ($model.Used -eq 1) 'The history run must remain usable for finding and score history.'
    Assert-That (@($model.Events | Where-Object { $_.Kind -eq 'Tenant setting' }).Count -eq 0) 'The full drift model must not manufacture configuration changes.'
    Assert-That (@($model.Tables | Where-Object { $_.Table -eq 'Tenant setting' -and $_.Compared -eq 0 }).Count -eq 1) 'The coverage summary must not claim unavailable tables were compared.'
    $script:Redaction.Active = $true
    $html = Get-HtmlSummary ([pscustomobject]@{
        Overall = (Get-OverallStats -Findings @($finding)); Pages = @(); Diff = $null
        Actions = @(); Coverage = @(); Health = [pscustomobject]@{ Total = 0; Ok = 0 }
    })
    Assert-That ($html -match 'History evidence: Configuration drift for check 2\.3') 'The history evidence limitation must be visible in the rendered report.'
    Assert-That ($html -notmatch 'SecretTenant') 'The rendered limitation must not expose a tenant name in redacted mode.'
}
finally {
    $env:PPCS_DOTSOURCE = $oldDotSource
    if ($null -ne $locked) { $locked.Dispose() }
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force }
}
if ($failures.Count) {
    foreach ($failure in $failures) { Write-Error $failure -ErrorAction Continue }
    Write-Output "$($failures.Count) of $checks history evidence checks failed."
    exit 1
}
Write-Output "All $checks history evidence checks passed on PowerShell $($PSVersionTable.PSVersion)."
