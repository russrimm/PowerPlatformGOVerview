<#
.SYNOPSIS
    Checks that evidence tables of owned resources show the owner's friendly name.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers the Microsoft Graph owner lookup with made-up data and checks that:
      1. an evidence table of agents, apps or flows gets an Owner column with the owner's display name (and an OwnerId column in the CSV);
      2. an owner Graph cannot name falls back to the user principal name, and then to the account ID;
      3. evidence that is not a table of owned resources (tenant settings, policies, counts) is left exactly as it was;
      4. the accounts that no earlier step named are looked up in one batched Graph call, and a failed lookup never adds a finding;
      5. the report shows the Owner column, hides OwnerId, and writes OwnerId to the evidence CSV.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.EXAMPLE
    .\tools\Test-EvidenceOwner.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'

$jane = '11111111-1111-1111-1111-111111111111'
$bob = '22222222-2222-2222-2222-222222222222'
$gone = '33333333-3333-3333-3333-333333333333'
$creator = '44444444-4444-4444-4444-444444444444'
$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# The two functions that reach the network. getByIds names Jane (with a display name), Bob (user principal name only) and the creator; the third ID is not found.
$script:GraphCalls = 0
$script:GraphFails = $false
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    if ($TimeoutSec -le 0) { throw 'Expected a positive API request timeout.' }
    $script:GraphCalls++
    if ($script:GraphFails) { throw 'Graph is not available' }
    $ids = @(($Body | ConvertFrom-Json).ids)
    $known = @{
        '11111111-1111-1111-1111-111111111111' = @{ id = '11111111-1111-1111-1111-111111111111'; displayName = 'Jane Doe'; userPrincipalName = 'jane@contoso.com' }
        '22222222-2222-2222-2222-222222222222' = @{ id = '22222222-2222-2222-2222-222222222222'; userPrincipalName = 'bob@contoso.com' }
        '44444444-4444-4444-4444-444444444444' = @{ id = '44444444-4444-4444-4444-444444444444'; displayName = 'Chris Creator'; userPrincipalName = 'chris@contoso.com' }
    }
    $found = @($ids | Where-Object { $known.ContainsKey($_) } | ForEach-Object { $known[$_] })
    [pscustomobject]@{ StatusCode = 200; Content = (@{ value = $found } | ConvertTo-Json -Depth 5) }
}

function Initialize-TestState {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear()
    $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:OwnerLookupFailed = $false; $script:GraphCalls = 0; $script:GraphFails = $false
    $script:EnvMap = @{ 'e1' = [pscustomobject]@{ Id = 'e1'; Name = 'Contoso Prod'; Type = 'Production'; CreatedById = $creator; Url = ''; DataverseId = ''; SecurityGroupId = ''; GroupId = ''; Group = '' } }
    $script:AgentView = @(
        [pscustomobject]@{ Agent = 'HR Bot'; Id = 'a1'; Environment = 'Contoso Prod'; EnvironmentId = 'e1'; Owner = $jane; CreatedIn = ''; Harness = ''; Orchestration = ''; Auth = 'None'; Channels = ''; LastPublished = ''; Created = ''; ViewerUsers = 0; ViewerGroups = 0; EntireTenant = $false; EditorUsers = 0; EditorGroups = 0; WebSearch = $false; Quarantined = $false; IsManagedSolution = $null; Ops = @() }
        [pscustomobject]@{ Agent = 'Twin'; Id = 'a2'; Environment = 'Contoso Prod'; EnvironmentId = 'e1'; Owner = $jane; CreatedIn = ''; Harness = ''; Orchestration = ''; Auth = 'None'; Channels = ''; LastPublished = ''; Created = ''; ViewerUsers = 0; ViewerGroups = 0; EntireTenant = $false; EditorUsers = 0; EditorGroups = 0; WebSearch = $false; Quarantined = $false; IsManagedSolution = $null; Ops = @() }
        [pscustomobject]@{ Agent = 'Twin'; Id = 'a3'; Environment = 'Contoso Prod'; EnvironmentId = 'e1'; Owner = $bob; CreatedIn = ''; Harness = ''; Orchestration = ''; Auth = 'None'; Channels = ''; LastPublished = ''; Created = ''; ViewerUsers = 0; ViewerGroups = 0; EntireTenant = $false; EditorUsers = 0; EditorGroups = 0; WebSearch = $false; Quarantined = $false; IsManagedSolution = $null; Ops = @() }
    )
    $script:Inventory = @{ Flows = [pscustomobject]@{ Ok = $true; Data = @([pscustomobject]@{ name = 'f1'; properties = [pscustomobject]@{ displayName = 'Approvals'; environmentId = 'e1'; ownerId = $bob } }) } }
}
function Get-FindingByTitle { param([string]$Title) @($script:Findings | Where-Object { $_.Title -eq $Title })[0] }

# ---- 1 and 2: owned resources get the owner's name; unresolved owners fall back
Initialize-TestState
$script:OwnerNames[$jane] = 'Jane Doe'
$script:OwnerNames[$bob] = 'bob@contoso.com'
Add-Finding -Id '9.4' -Title 'Agents' -Status Warning -Evidence @([pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Auth = 'None' })
Add-Finding -Id '8.2' -Title 'Flows' -Status Warning -Evidence @([pscustomobject]@{ Flow = 'Approvals'; Environment = 'Contoso Prod'; State = 'On' })
Add-Finding -Id '7.4' -Title 'Apps' -Status Warning -Evidence @(
    [pscustomobject]@{ App = 'Expenses'; Environment = 'Contoso Prod'; Owner = $jane; Type = 'canvas' }
    [pscustomobject]@{ App = 'Legacy'; Environment = 'Contoso Prod'; Owner = $gone; Type = 'canvas' })
Add-Finding -Id '9.4' -Title 'Same name, different owners' -Status Warning -Evidence @([pscustomobject]@{ Agent = 'Twin'; Environment = 'Contoso Prod' })
Add-EvidenceOwner
$agents = (Get-FindingByTitle 'Agents').Evidence[0]
Assert-That ($agents.Owner -eq 'Jane Doe') 'Agent evidence: Owner should be the display name.'
Assert-That ($agents.OwnerId -eq $jane) 'Agent evidence: OwnerId should keep the account ID.'
Assert-That (@($agents.PSObject.Properties.Name)[0..2] -join ',' -eq 'Agent,Environment,Auth') 'Agent evidence: the existing columns should keep their order, with Owner added last.'
$flows = (Get-FindingByTitle 'Flows').Evidence[0]
Assert-That ($flows.Owner -eq 'bob@contoso.com') 'Flow evidence: a user with no display name should show the user principal name.'
$apps = (Get-FindingByTitle 'Apps').Evidence
Assert-That ($apps[0].Owner -eq 'Jane Doe' -and $apps[0].OwnerId -eq $jane) 'App evidence: an Owner column with an account ID should show the display name in place.'
Assert-That ($apps[1].Owner -eq $gone -and $apps[1].OwnerId -eq $gone) 'App evidence: an owner that cannot be named should show the account ID.'
Assert-That (@($apps[0].PSObject.Properties.Name) -join ',' -eq 'App,Environment,Owner,Type,OwnerId') 'App evidence: Owner should stay where it was.'
$twin = (Get-FindingByTitle 'Same name, different owners').Evidence[0]
Assert-That (-not $twin.Owner) 'Two agents with one name and different owners should leave Owner blank rather than guess.'

# ---- 3: evidence that is not a table of owned resources is untouched, and running again changes nothing
Initialize-TestState
$setting = [pscustomobject]@{ Setting = 'Environment creation'; Value = 'Admins only' }
$policy = [pscustomobject]@{ Policy = 'Business data'; Connector = 'SharePoint'; Group = 'Business' }
Add-Finding -Id '2.3' -Title 'Settings' -Status Info -Evidence @($setting)
Add-Finding -Id '4.2' -Title 'Policies' -Status Warning -Evidence @($policy)
Add-EvidenceOwner
Assert-That ([object]::ReferenceEquals((Get-FindingByTitle 'Settings').Evidence[0], $setting)) 'Tenant setting evidence should not be copied or changed.'
Assert-That (-not (Get-FindingByTitle 'Policies').Evidence[0].PSObject.Properties['Owner']) 'Policy evidence should have no Owner column.'
$script:OwnerNames[$jane] = 'Jane Doe'
Add-Finding -Id '9.4' -Title 'Agents' -Status Warning -Evidence @([pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod' })
Add-EvidenceOwner
$once = (Get-FindingByTitle 'Agents').Evidence[0]
Add-EvidenceOwner
$twice = (Get-FindingByTitle 'Agents').Evidence[0]
Assert-That (@($twice.PSObject.Properties.Name) -join ',' -eq (@($once.PSObject.Properties.Name) -join ',')) 'Running Add-EvidenceOwner twice should not add the columns again.'

# ---- 4: one batched Graph call for the accounts nobody named; a failed lookup adds no finding
Initialize-TestState
$script:OwnerNames[$jane] = 'Jane Doe'
Add-Finding -Id '2.4' -Title 'Environments' -Status Warning -Evidence @(
    [pscustomobject]@{ Name = 'Sandbox 1'; Type = 'Sandbox'; CreatedAt = '2026-01-01'; CreatedById = $creator; IsManaged = $false }
    [pscustomobject]@{ Name = 'Sandbox 2'; Type = 'Sandbox'; CreatedAt = '2026-01-02'; CreatedById = $creator; IsManaged = $false })
Add-Finding -Id '7.4' -Title 'Apps' -Status Warning -Evidence @([pscustomobject]@{ App = 'Expenses'; Environment = 'Contoso Prod'; Owner = $jane }, [pscustomobject]@{ App = 'Other'; Environment = 'Contoso Prod'; Owner = $bob })
Resolve-EvidenceOwnerName
Assert-That ($script:GraphCalls -eq 1) "The accounts nobody named should be looked up in one call (made $($script:GraphCalls))."
Add-EvidenceOwner
$env1 = (Get-FindingByTitle 'Environments').Evidence
Assert-That ($env1[0].CreatedBy -eq 'Chris Creator' -and $env1[1].CreatedBy -eq 'Chris Creator') 'Environment creators should show their display name in CreatedBy.'
Assert-That ($env1[0].CreatedById -eq $creator) 'CreatedById should stay as it was.'
Assert-That (-not $env1[0].PSObject.Properties['Owner']) 'An environment lists its creator, not an owner, so it should have no Owner column.'
$apps = (Get-FindingByTitle 'Apps').Evidence
Assert-That ($apps[1].Owner -eq 'bob@contoso.com') 'An account with only a user principal name should show it.'
Initialize-TestState
$script:GraphFails = $true
Add-Finding -Id '2.4' -Title 'Environments' -Status Warning -Evidence @([pscustomobject]@{ Name = 'Sandbox 1'; Type = 'Sandbox'; CreatedAt = '2026-01-01'; CreatedById = $creator; IsManaged = $false })
Resolve-EvidenceOwnerName
Add-EvidenceOwner
Assert-That (@($script:Findings).Count -eq 1) 'A failed owner-name lookup should not add a finding.'
Assert-That (@($script:Limitations | Where-Object { $_.Area -eq 'Ownership' }).Count -eq 1) 'A failed owner-name lookup should add one limitation.'
Assert-That (-not (Get-FindingByTitle 'Environments').Evidence[0].PSObject.Properties['CreatedBy']) 'With no names found, the evidence should be left as it was.'
$script:GraphCalls = 0
Resolve-EvidenceOwnerName
Assert-That ($script:GraphCalls -eq 0) 'After a failed lookup the script should not call Graph again.'

# ---- 5: the report shows Owner, hides OwnerId, and the CSV keeps OwnerId
Initialize-TestState
$script:OwnerNames[$jane] = 'Jane Doe'
Add-Finding -Id '9.4' -Title 'Agents' -Status Warning -Recommendation 'Review.' -Evidence @([pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Auth = 'None' })
$dir = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-evidence-owner-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $dir | Out-Null
try {
    $htmlPath = Write-Report -Dir $dir -Started (Get-Date)
    $html = [System.IO.File]::ReadAllText($htmlPath)
    $csv = @(Import-Csv -LiteralPath (Join-Path $dir 'evidence\F001-9.4-Agents.csv'))
    Assert-That ($csv[0].Owner -eq 'Jane Doe' -and $csv[0].OwnerId -eq $jane) 'The evidence CSV should hold the display name and the account ID.'
    $ev = [regex]::Match($html, "(?s)<details class='ev'>.*?</details>").Value
    Assert-That ($ev -match "<th scope='col'>Owner</th>" -and $ev -match '<td>Jane Doe</td>') 'The report evidence table should show the Owner column with the display name.'
    Assert-That ($ev -notmatch 'OwnerId' -and $ev -notmatch [regex]::Escape($jane)) 'The report evidence table should not show the account ID column.'
}
finally { if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force } }

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'Evidence owner names are shown as expected.'
