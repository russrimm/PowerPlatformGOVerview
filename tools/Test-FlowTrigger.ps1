<#
.SYNOPSIS
    Checks flow trigger summaries and usage evidence without tenant access.
.DESCRIPTION
    Exercises the real inventory checks and flow run reader with string, object,
    mixed and missing triggers. Only token acquisition and HTTP are mocked.
    Needs PowerShell 7 and runs in CI on PowerShell 7.
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

function Get-AccessTokenFor {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'The token mock accepts the production signature.')]
    [CmdletBinding()]
    param([string]$Resource)
    'fake-token'
}
function Invoke-WebRequest {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'The HTTP mock accepts the production request signature.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Only the network boundary is mocked for tenant-free tests.')]
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    if ($Method -ne 'GET' -or $Uri -notmatch '/powerautomate/environments/env-test/flowRuns\?workflowId=flow-\d+&api-version=') {
        throw "Unexpected mocked request: $Method $Uri"
    }
    $json = @{ value = @(@{ startTime = (Get-Date).ToUniversalTime().ToString('o'); status = 'Succeeded' }) } | ConvertTo-Json -Depth 5 -Compress
    [pscustomobject]@{ StatusCode = 200; Content = $json }
}

$envMap = @{ 'env-test' = [pscustomobject]@{ Name = 'Test environment'; Type = 'Production'; DataverseId = 'dv-test' } }
$cases = @(
    @{ Name = 'strings'; Triggers = @('Recurrence', 'Recurrence', 'Request'); Summary = @('Recurrence=2', 'Request=1'); Usage = @('Recurrence', 'Recurrence', 'Request') }
    @{ Name = 'objects'; Triggers = @(
            [pscustomobject]@{ connectorId = 'shared_sharepointonline'; operationId = 'GetOnNewItems' },
            [pscustomobject]@{ connectorId = 'shared_sharepointonline'; operationId = 'GetOnNewItems' },
            [pscustomobject]@{ displayName = 'When a row is added'; type = 'OpenApiConnection' }
        ); Summary = @('shared_sharepointonline / GetOnNewItems=2', 'When a row is added=1'); Usage = @('shared_sharepointonline / GetOnNewItems', 'shared_sharepointonline / GetOnNewItems', 'When a row is added') }
    @{ Name = 'mixed'; Triggers = @('Recurrence', [pscustomobject]@{ type = 'Recurrence' }, [pscustomobject]@{ name = 'Request' });
        Summary = @('Recurrence=2', 'Request=1'); Usage = @('Recurrence', 'Recurrence', 'Request') }
    @{ Name = 'missing'; Triggers = @($null, '', '   '); Summary = @('(built-in/manual/schedule)=3'); Usage = @('', '', '') }
    @{ Name = 'unknown shapes'; Triggers = @(
            [pscustomobject]@{ unexpected = 'Do not expose arbitrary payloads' },
            [pscustomobject]@{ connectorId = [pscustomobject]@{ value = 'not a label' }; type = 'OpenApiConnection' },
            42, @('Request', 'Recurrence')
        ); Summary = @('(unknown trigger)=3', 'OpenApiConnection=1'); Usage = @('(unknown trigger)', 'OpenApiConnection', '(unknown trigger)', '(unknown trigger)') }
    @{ Name = 'partial objects'; Triggers = @(
            @{ connectorId = 'shared_office365' }, @{ operationId = 'OnNewEmail' },
            [pscustomobject]@{}, [pscustomobject]@{ displayName = ''; name = 'Manual' }
        ); Summary = @('shared_office365=1', 'OnNewEmail=1', '(unknown trigger)=1', 'Manual=1'); Usage = @('shared_office365', 'OnNewEmail', '(unknown trigger)', 'Manual') }
)

foreach ($case in $cases) {
    $script:Findings.Clear()
    $script:ApiLog.Clear()
    $flows = @(
        for ($i = 0; $i -lt $case.Triggers.Count; $i++) {
            $props = @{
                displayName = "Flow $i"; environmentId = 'env-test'; workflowEntityId = "flow-$i"
                ownerId = ''; lastModifiedAt = '2026-01-01'; powerPlatformConnectors = @()
            }
            if ($null -ne $case.Triggers[$i]) { $props.trigger = $case.Triggers[$i] }
            [pscustomobject]@{ name = "flow-$i"; type = 'microsoft.powerautomate/cloudflows'; properties = [pscustomobject]$props }
        }
    )
    $inv = @{
        Apps = @{ Ok = $true; Data = @() }; Flows = @{ Ok = $true; Data = $flows }
        Sites = @{ Ok = $true; Data = @([pscustomobject]@{
                    name = 'site-test'; properties = @{ displayName = 'Test site'; environmentId = 'env-test'; siteType = 'Production'; anonymousAccessAllowed = $true }
                }) }
    }
    try { $null = Test-AppsFlowsSites -Inv $inv -EnvMap $envMap -Catalog @{} }
    catch { Assert-That $false "$($case.Name): inventory checks threw: $($_.Exception.Message)" }
    $summary = @($script:Findings | Where-Object Id -eq '8.2')
    Assert-That ($summary.Count -eq 1 -and $summary[0].Status -eq 'Info') "$($case.Name): expected one informational 8.2 finding."
    if ($summary.Count -eq 1) {
        # Count ties have no guaranteed ordering on Windows PowerShell 5.1.
        $actual = @($summary[0].Value -split ', ' | Sort-Object) -join '|'
        $expected = @($case.Summary | Sort-Object) -join '|'
        Assert-That ($actual -eq $expected) "$($case.Name): summary expected $expected; got $actual."
    }
    $site = @($script:Findings | Where-Object { $_.Id -eq '7.9' -and $_.Title -eq 'Power Pages sites allowing anonymous access' })
    Assert-That ($site.Count -eq 1 -and $site[0].Status -eq 'Warning' -and $site[0].Value -eq '1 of 1 sites allow anonymous access (1 production)') "$($case.Name): subsequent Power Pages finding was lost or changed."

    $usage = Get-FlowRunStats -Inv $inv -EnvMap $envMap
    Assert-That ($usage.Total -eq $flows.Count -and $usage.Sampled -eq $flows.Count -and $usage.Errors -eq 0 -and @($usage.Stats).Count -eq $flows.Count) "$($case.Name): flow run sampling failed."
    for ($i = 0; $i -lt $flows.Count; $i++) {
        $row = @($usage.Stats | Where-Object Flow -eq "Flow $i")
        Assert-That ($row.Count -eq 1 -and $row[0].Trigger -ceq $case.Usage[$i] -and $row[0].Runs -eq 1) "$($case.Name): Flow $i should have readable Trigger '$($case.Usage[$i])' and one run; got '$($row[0].Trigger)'."
    }
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks flow trigger checks failed."
}
Write-Output "PASS: $checks flow trigger checks."
