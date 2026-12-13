#requires -Version 7.0
<#
.SYNOPSIS
    Checks the Estate page, its CSV files and its Word and PowerPoint sections against made-up tenants.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers the Microsoft Graph owner lookup from a mock and checks that:
      1. the model counts what the inventory holds: environments by type, distinct makers, assets by type and connectors (standard, premium, custom, deprecated), each
         connector once per asset, and the data policy class of each connector in the environments where it is used;
      2. nothing is claimed that was not read: a missing owner lookup is Not read and never Active or "0 disabled", an owner the lookup did not cover is Unknown, a source that
         failed is named, a field the inventory does not return says Not read, a type of asset that does not report connectors does not say 0, and with no catalog no
         connector is called custom;
      3. the register flags (no owner, deleted or disabled owner, quarantined, not modified, never published, not used) and the sharing column say what they should;
      4. the real Test-Owners keeps what the Estate page needs (the lookup ran, which accounts were checked, which owners are applications), including when the disabled-account
         check is capped at 500 owners, and the connector catalog read asks for the release stage;
      5. hostile text (script tags, event handlers, quotes, formulas, control characters, emoji, very long values) is encoded or neutralized in report.html, the CSV files,
         report.docx and report.pptx, and the page keeps its Content-Security-Policy hashes and its two inline scripts;
      6. the page reads without JavaScript, every in-page link points at an element, the Makers KPI is added to the run, and the files and run-summary.json agree with the page;
      7. -Redact leaves no real asset, maker, environment, connector or account ID in any file and the post-write redaction check passes;
      8. -Format is honored (the CSV files are written even when only the Word report is);
      9. a large tenant (5,000 assets) builds in a reasonable time and a 100,000-row CSV file is written line by line.
    It exits with code 1 when anything is wrong. It runs in CI.

.PARAMETER Full
    Builds the large tenant with 100,000 assets instead of 5,000.

.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-EstatePage.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath, [switch]$Full)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# ---- the network: only the Microsoft Graph owner lookup is answered, from a made-up directory
if (-not ('FakeHttpException' -as [type])) {
    Add-Type -TypeDefinition @'
public class FakeHttpResponse { public int StatusCode; }
public class FakeHttpException : System.Exception {
    public FakeHttpResponse Response;
    public FakeHttpException(int code) : base("HTTP " + code) { Response = new FakeHttpResponse(); Response.StatusCode = code; }
}
'@
}
$script:GraphMode = 'ok'
$script:GraphKnown = @{}
$script:GraphDisabled = @{}
$script:Requests = New-Object System.Collections.ArrayList
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    [void]$script:Requests.Add([pscustomobject]@{ Uri = $Uri; Body = [string]$Body })
    if ($Uri -like '*directoryObjects/getByIds') {
        if ($script:GraphMode -eq 'fail') { throw (New-Object FakeHttpException(403)) }
        $ids = @(($Body | ConvertFrom-Json).ids)
        $found = @($ids | Where-Object { $script:GraphKnown.ContainsKey($_) } | ForEach-Object { $script:GraphKnown[$_] })
        return [pscustomobject]@{ StatusCode = 200; Content = (ConvertTo-Json -InputObject @{ value = $found } -Depth 6 -Compress) }
    }
    if ($Uri -like '*$batch') {
        if ($script:GraphMode -eq 'batchfail') { throw (New-Object FakeHttpException(403)) }
        $reqs = @(($Body | ConvertFrom-Json).requests)
        $resp = @($reqs | ForEach-Object { $uid = ([regex]::Match($_.url, '/users/([^?]+)')).Groups[1].Value; @{ id = $_.id; status = 200; body = @{ id = $uid; accountEnabled = (-not $script:GraphDisabled.ContainsKey($uid)) } } })
        return [pscustomobject]@{ StatusCode = 200; Content = (ConvertTo-Json -InputObject @{ responses = $resp } -Depth 6 -Compress) }
    }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

# ---- builders for made-up tenants
function New-Result { param($Rows, [bool]$Ok = $true, [int]$Status = 200, [bool]$Truncated = $false) [pscustomobject]@{ Ok = $Ok; Status = $Status; Error = $null; Data = @($Rows); Truncated = $Truncated } }
function New-Env {
    param([string]$Id, [string]$Name, [string]$Type, [bool]$Managed = $false, [string]$GroupId = '', [string]$Group = '')
    [pscustomobject]@{
        Id = $Id; Name = $Name; Type = $Type; IsManaged = $Managed; GroupId = $GroupId; Group = $Group; CreatedById = ''; CreatedAt = '2025-01-01'; Url = ''; DataverseId = ''; SecurityGroupId = ''
        Apps = 1; Flows = 1; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates'
    }
}
function New-Asset {
    param([string]$Id, [string]$Type, $Props)
    [pscustomobject]@{ name = $Id; type = $Type; properties = [pscustomobject]$Props }
}
function New-Conn { param([string[]]$Ids) @($Ids | ForEach-Object { [pscustomobject]@{ connectorId = $_; operations = @() } }) }
function New-Catalog {
    param($Rows)
    New-Result @($Rows | ForEach-Object { [pscustomobject]@{ name = $_[0]; displayName = $_[1]; connectorId = $_[0]; publisher = $_[2]; tier = $_[3]; isDeprecated = $_[4]; releaseTag = $_[5] } })
}
function New-Owners {
    param([bool]$Ran = $true, $Names = @{}, $Upns = @{}, $State = @{}, $Checked = @{}, $Apps = @{})
    [pscustomobject]@{ Ran = $Ran; Names = $Names; Upns = $Upns; State = $State; Checked = $Checked; Apps = $Apps; Reason = 'the owner lookup did not run' }
}
function New-Cls {
    param([string]$Class, [string[]]$Ids)
    [pscustomobject]@{ classification = $Class; connectors = @($Ids | ForEach-Object { [pscustomobject]@{ id = "/providers/Microsoft.PowerApps/apis/$_"; name = $_; type = 'x' } }) }
}
function New-DpRaw {
    param([string]$Name, [string]$Scope, [string[]]$EnvIds = @(), [string]$Default = 'General', $Groups = @())
    $props = [ordered]@{
        displayName = $Name; environmentType = $Scope; defaultConnectorsClassification = $Default
        environments = @($EnvIds | ForEach-Object { [pscustomobject]@{ name = $_ } }); connectorGroups = @($Groups)
    }
    [pscustomobject]@{ name = ('pol-' + ($Name -replace '\W', '').ToLower()); properties = [pscustomobject]$props }
}
function New-AcpRaw {
    param([string]$Id, [string]$Name, [string[]]$Allowed)
    $list = @($Allowed | ForEach-Object { [pscustomobject]@{ AllowedConnector = "/providers/Microsoft.PowerApps/apis/$_"; AllowedActionsMode = 'AllAllowed'; AllowedConnectionTypesMode = 'AllAllowed' } })
    [pscustomobject]@{ id = $Id; name = $Name; lastModified = '2026-02-02T00:00:00Z'; ruleSets = @([pscustomobject]@{ id = 'ConnectorManagement'; version = '1.0'; inputs = [pscustomobject]@{ AllowedConnectorList = $list } }) }
}
function New-Assignment { param([string]$Policy, [string]$Resource, [string]$Type) [pscustomobject]@{ policyId = $Policy; resourceId = $Resource; resourceType = $Type; ruleSetCount = 1 } }
function Get-Row { param($Model, [string]$Name) @($Model.Assets.Rows | Where-Object { $_[2] -eq $Name })[0] }
function Get-Maker { param($Model, [string]$Name) @($Model.Makers.Rows | Where-Object { $_.Maker -eq $Name })[0] }
function Get-Connector { param($Model, [string]$Id) @($Model.Connectors.Rows | Where-Object { $_.ConnectorId -eq $Id })[0] }
function Get-Ledger { param($Model, [string]$Key) @($Model.Ledger | Where-Object { $_.Key -eq $Key })[0] }
function Get-Source { param($Model, [string]$Name) @($Model.Sources | Where-Object { $_.Name -eq $Name })[0] }
# The text of one cell of a register of the page, found by the register ID, the name in the row and the start of the column heading.
function Get-RegisterCell {
    param([string]$Html, [string]$RegisterId, [string]$RowName, [string]$Column)
    $reg = [regex]::Match($Html, "(?s)<div class='register' id='$RegisterId'.*?</table>").Value
    $head = [regex]::Match($reg, '(?s)<thead>.*?</thead>').Value
    $titles = @([regex]::Matches($head, '(?s)<th\b[^>]*>(.*?)</th>') | ForEach-Object { ([regex]::Replace($_.Groups[1].Value, '<[^>]*>', '')).Trim() })
    $at = -1
    for ($i = 0; $i -lt $titles.Count; $i++) { if ($titles[$i] -like "$Column*") { $at = $i; break } }
    $row = [regex]::Match($reg, "(?s)<tr\b[^>]*>(?:(?!</tr>).)*?>$([regex]::Escape($RowName))<(?:(?!</tr>).)*?</tr>").Value
    $cells = @([regex]::Matches($row, '(?s)<td\b[^>]*>(.*?)</td>') | ForEach-Object { ([System.Net.WebUtility]::HtmlDecode(([regex]::Replace($_.Groups[1].Value, '<[^>]*>', '')))).Trim() })
    if ($at -lt 0 -or $at -ge $cells.Count) { return $null }
    return $cells[$at]
}
$col = @{}
for ($i = 0; $i -lt $script:EstateAssetColumn.Count; $i++) { $col[$script:EstateAssetColumn[$i]] = $i }

# ---- 1: the model counts what the inventory holds
$e1 = 'e0000000-0000-0000-0000-000000000001'; $e2 = 'e0000000-0000-0000-0000-000000000002'; $e3 = 'e0000000-0000-0000-0000-000000000003'; $g1 = '11111111-1111-1111-1111-111111111111'
$u1 = 'a1111111-1111-1111-1111-000000000001'; $u2 = 'a1111111-1111-1111-1111-000000000002'; $u3 = 'a1111111-1111-1111-1111-000000000003'; $u4 = 'a1111111-1111-1111-1111-000000000004'; $u5 = 'a1111111-1111-1111-1111-000000000005'; $u6 = 'a1111111-1111-1111-1111-000000000006'
$today = [datetime]'2026-12-12'
function New-BaseEnvMap {
    $m = @{}
    foreach ($e in @((New-Env $e1 'Contoso Production' 'Production' $true $g1 'Prod zone'), (New-Env $e2 'Personal Productivity' 'Default'), (New-Env $e3 'Dev one' 'Developer'))) { $m[$e.Id] = $e }
    return $m
}
function New-BaseInventory {
    $apps = @(
        (New-Asset 'app-1' 'microsoft.powerapps/canvasapps' @{ displayName = 'Expense App'; environmentId = $e1; ownerId = $u1; createdAt = '2024-01-02T10:00:00Z'; createdBy = $u1; lastModifiedAt = '2026-11-01T10:00:00Z'; lastModifiedBy = $u2; powerPlatformConnectors = (New-Conn @('shared_sharepointonline', 'SHARED_SHAREPOINTONLINE', 'shared_sql')) })
        (New-Asset 'app-2' 'microsoft.powerapps/canvasapps' @{ displayName = 'Old App'; environmentId = $e2; ownerId = $u2; createdAt = '2020-01-02T10:00:00Z'; lastModifiedAt = '2023-01-01T10:00:00Z'; powerPlatformConnectors = (New-Conn @('shared_contoso-5fapi')) })
        (New-Asset 'app-3' 'microsoft.powerapps/codeapps' @{ displayName = 'Code App'; environmentId = $e1; ownerId = $u3; isQuarantined = $true })
        (New-Asset 'app-4' 'microsoft.powerapps/canvasapps' @{ displayName = 'No connectors app'; environmentId = $e3; ownerId = $u1; lastModifiedAt = '2026-12-11T10:00:00Z' })
    )
    $flows = @(
        (New-Asset 'flow-1' 'microsoft.powerautomate/cloudflows' @{ displayName = 'Notify'; environmentId = $e1; ownerId = $u1; powerPlatformConnectors = (New-Conn @('shared_office365', 'shared_sharepointonline')) })
        (New-Asset 'flow-2' 'microsoft.powerautomate/cloudflows' @{ displayName = 'Flow with no owner'; environmentId = $e3; ownerId = ''; powerPlatformConnectors = (New-Conn @('shared_office365')) })
    )
    $agents = @(
        (New-Asset 'ag-1' 'microsoft.copilotstudio/agents' @{ displayName = 'Helper'; environmentId = $e1; ownerId = $u4; createdAt = '2025-05-01T00:00:00Z'; lastPublishedAt = '2026-01-01T00:00:00Z'; harness = 'Standard'; createdIn = 'Copilot Studio'; sharedWithViewers = [pscustomobject]@{ userCount = 3; groupCount = 1; entireTenant = $false } })
        (New-Asset 'ag-2' 'microsoft.copilotstudio/agents' @{ displayName = 'Draft'; environmentId = $e1; ownerId = $u1; createdAt = '2025-01-01T00:00:00Z'; harness = 'GitHub Copilot'; createdIn = 'Copilot Studio'; sharedWithViewers = [pscustomobject]@{ entireTenant = $true } })
        (New-Asset 'ag-3' 'microsoft.copilotstudio/agents' @{ displayName = 'Fresh draft'; environmentId = $e1; ownerId = $u1; createdAt = '2026-12-01T00:00:00Z'; harness = 'Standard' })
    )
    $sites = @((New-Asset 'site-1' 'microsoft.powerpages/sites' @{ displayName = 'Portal'; environmentId = $e1; ownerId = $u1; anonymousAccessAllowed = $true; siteType = 'Production' }))
    @{
        Apps = (New-Result $apps); Flows = (New-Result $flows); Agents = (New-Result $agents); Sites = (New-Result $sites)
        Connectors = (New-Catalog @(
                , @('shared_sharepointonline', 'SharePoint', 'Microsoft', 'Standard', $false, 'Production')
                , @('shared_sql', 'SQL Server', 'Microsoft', 'Premium', $false, 'Production')
                , @('shared_office365', 'Office 365 Outlook', 'Microsoft', 'Standard', $true, 'Preview')))
    }
}
function New-BaseOwners {
    New-Owners -Ran $true -Names @{ $u1 = 'Jane Doe'; $u2 = 'Marcus Webb (disabled)'; $u3 = '(deleted account a1111111)'; $u4 = 'Svc Pipeline'; $u5 = 'Guest Gus'; $u6 = 'Unchecked Una' } `
        -Upns @{ $u1 = 'jane@contoso.example'; $u2 = 'marcus@contoso.example'; $u5 = 'gus_fabrikam.com#EXT#@contoso.onmicrosoft.com'; $u6 = 'una@contoso.example' } -State @{ $u2 = 'Disabled'; $u3 = 'Deleted' } -Checked @{ $u1 = $true; $u2 = $true; $u5 = $true } -Apps @{ $u4 = $true }
}
$inv = New-BaseInventory
$m = ConvertTo-EstateModel -Inventory $inv -EnvMap (New-BaseEnvMap) -Owners (New-BaseOwners) -PolicyModel $null -Usage @{} -AgentCredits @{} -AppReach $null -StaleAfter 365 -Today $today
Assert-That ($null -ne $m) 'A tenant with an inventory should have an Estate model.'
Assert-That ($m.Assets.Total -eq 10 -and $m.Assets.Apps -eq 4 -and $m.Assets.Flows -eq 2 -and $m.Assets.Agents -eq 3 -and $m.Assets.Sites -eq 1) "Assets: 4 apps, 2 flows, 3 agents and 1 site expected (found $($m.Assets.Apps), $($m.Assets.Flows), $($m.Assets.Agents), $($m.Assets.Sites))."
Assert-That ($m.Environments.Total -eq 3 -and (@($m.Environments.ByType | ForEach-Object { "$($_.Type)=$($_.Count)" }) -join ',') -eq 'Production=1,Developer=1,Default=1') 'Environments should be counted by type, production first.'
Assert-That ($m.Makers.Total -eq 4 -and $m.Makers.KpiReady) 'Makers are the distinct owners of at least one asset (Jane, Marcus, the deleted account and the pipeline); the flow with no owner adds none.'
Assert-That ($m.Assets.NoOwner -eq 1) 'One asset has no owner reported.'
$jane = Get-Maker $m 'Jane Doe'
Assert-That ($jane.Apps -eq 2 -and $jane.Flows -eq 1 -and $jane.Agents -eq 2 -and $jane.Sites -eq 1 -and $jane.Total -eq 6 -and $jane.Environments -eq 2) 'Jane owns 2 apps, 1 flow, 2 agents and 1 site in 2 environments.'
Assert-That ($jane.LastChange -eq '2026-12-11') "A maker's last change is the newest created, modified or published date of their assets (found '$($jane.LastChange)')."
Assert-That ($m.Makers.Rows[0].Maker -eq 'Jane Doe') 'Makers should be sorted by the number of assets.'
$cn = $m.Connectors
Assert-That ($cn.Total -eq 4 -and $cn.Standard -eq 2 -and $cn.Premium -eq 1 -and $cn.Custom -eq 1 -and $cn.Deprecated -eq 1 -and $cn.Preview -eq 1) "Connectors in use: 4 (2 standard, 1 premium, 1 custom, 1 deprecated, 1 preview); found total $($cn.Total), standard $($cn.Standard), premium $($cn.Premium), custom $($cn.Custom), deprecated $($cn.Deprecated)."
$sp = Get-Connector $m 'shared_sharepointonline'
Assert-That ($sp.Assets -eq 2 -and $sp.Apps -eq 1 -and $sp.Flows -eq 1 -and $sp.Owners -eq 1 -and $sp.Environments -eq 1) 'A connector listed twice by one asset (any letter case) counts the asset once; SharePoint is used by one app and one flow of one owner in one environment.'
$custom = Get-Connector $m 'shared_contoso-5fapi'
Assert-That ($custom.Tier -eq 'Custom' -and $custom.Notes -match 'catalog') 'A connector that is not in the catalog is counted as custom.'
Assert-That ((Get-Connector $m 'shared_office365').Notes -eq 'Deprecated; Preview') 'The catalog says Office 365 Outlook is deprecated and in preview.'
Assert-That ((Get-Ledger $m 'Connectors').Basis -eq '2 standard, 1 premium, 1 custom, 1 deprecated') 'The connector ledger row should give its basis.'
Assert-That ((Get-Ledger $m 'Assets').Value -eq '10' -and (Get-Ledger $m 'Makers').Value -eq '4' -and (Get-Ledger $m 'Environments').Value -eq '3') 'The ledger should lead with the numbers of the model.'

$odd = New-BaseInventory
$odd.Apps = New-Result @((New-Asset 'odd-1' 'microsoft.powerapps/canvasapps' @{ displayName = 'Odd'; environmentId = 'Count'; ownerId = 'Keys'; powerPlatformConnectors = (New-Conn @('Count', 'Values')) }), (New-Asset 'odd-2' 'microsoft.powerapps/canvasapps' @{ displayName = 'Odd two'; environmentId = 'Values'; ownerId = 'Values'; powerPlatformConnectors = (New-Conn @('Values')) }))
$mo = ConvertTo-EstateModel -Inventory $odd -EnvMap (New-BaseEnvMap) -Owners (New-BaseOwners) -PolicyModel $null -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
Assert-That ((Get-Maker $mo 'Keys').Environments -eq 1 -and (Get-Maker $mo 'Values').Total -eq 1 -and (Get-Connector $mo 'Count').Environments -eq 1 -and (Get-Connector $mo 'Count').Owners -eq 1 -and (Get-Connector $mo 'Values').Assets -eq 2 -and (Get-Connector $mo 'Values').Environments -eq 2) 'An ID that a maker chose and that is named like a member of a table (Count, Keys, Values) does not change the counts.'

# register rows: dates, connectors, flags and sharing
$r = Get-Row $m 'Expense App'
Assert-That ($r[$col.Type] -eq 'App' -and $r[$col.Subtype] -eq 'Canvas app' -and $r[$col.Created] -eq '2024-01-02' -and $r[$col.LastChange] -eq '2026-11-01' -and $r[$col.LastChangeBasis] -eq 'Modified' -and $r[$col.Connectors] -eq '2') 'An app row should have its dates, its subtype and its distinct connector count.'
Assert-That ($r[$col.CreatedBy] -eq 'Jane Doe' -and $r[$col.LastModifiedBy] -eq 'Marcus Webb' -and $r[$col.OwnerId] -eq $u1) 'Creator and last modifier show a friendly name when the owner lookup knows the account.'
Assert-That ($r[$col.Flags] -eq '') 'A healthy asset has no flag.'
$r = Get-Row $m 'Old App'
Assert-That ($r[$col.Flags] -eq 'Owner disabled; Not modified for 1441 days') "An asset whose owner is disabled and that was not modified for years is flagged with the day count (found '$($r[$col.Flags])')."
$r = Get-Row $m 'Code App'
Assert-That ($r[$col.Flags] -eq 'Owner deleted; Quarantined' -and $r[$col.Created] -eq '' -and $r[$col.LastChange] -eq '' -and $r[$col.Connectors] -eq '') 'A deleted owner and a quarantined asset are flagged; a code app has no dates here and does not report connectors (empty, never 0).'
Assert-That ((Get-Row $m 'No connectors app')[$col.Connectors] -eq '0') 'A canvas app that reports connectors and lists none says 0.'
Assert-That ((Get-Row $m 'Flow with no owner')[$col.Flags] -eq 'No owner reported' -and (Get-Row $m 'Flow with no owner')[$col.OwnerStatus] -eq 'No owner') 'A flow with no owner is flagged and has the status No owner.'
Assert-That ((Get-Row $m 'Helper')[$col.SharedWith] -eq '3 users, 1 group' -and (Get-Row $m 'Draft')[$col.SharedWith] -eq 'Entire tenant' -and (Get-Row $m 'Fresh draft')[$col.SharedWith] -eq '') 'Agent sharing comes from the inventory; an agent that reports none says Not read, not 0.'
Assert-That ((Get-Row $m 'Helper')[$col.LastChangeBasis] -eq 'Published' -and (Get-Row $m 'Helper')[$col.LastChange] -eq '2026-01-01') 'An agent has no modified date, so its last change is the last published date, and the basis column says so.'
Assert-That ((Get-Row $m 'Draft')[$col.Flags] -eq 'Never published' -and (Get-Row $m 'Fresh draft')[$col.Flags] -eq '') 'An agent older than 90 days that was never published is flagged; a new draft is not.'
Assert-That ((Get-Row $m 'Draft')[$col.Connectors] -eq '' -and (Get-Row $m 'Helper')[$col.Connectors] -eq '0') 'An agent on a harness that does not report connectors is not given 0; one on the standard harness is.'
Assert-That ((Get-Row $m 'Portal')[$col.SharedWith] -eq 'Anonymous visitors allowed' -and (Get-Row $m 'Portal')[$col.Subtype] -eq 'Power Pages site') 'A site says whether anonymous visitors are allowed.'
$flagCounts = @($m.Assets.Rows | ForEach-Object { if ($_[$col.Flags]) { @($_[$col.Flags] -split '; ').Count } else { 0 } })
$sortedDown = $true
for ($i = 1; $i -lt $flagCounts.Count; $i++) { if ($flagCounts[$i] -gt $flagCounts[$i - 1]) { $sortedDown = $false } }
Assert-That ($sortedDown -and $m.Assets.Rows[0][$col.Name] -eq 'Code App' -and $m.Assets.Rows[1][$col.Name] -eq 'Old App' -and $m.Assets.Flagged -eq @($flagCounts | Where-Object { $_ -gt 0 }).Count) 'Assets with the most flags come first, unflagged assets last, and the page counts the flagged ones.'
# an ISO date string, a DateTime, a placeholder and a bad value
Assert-That ((ConvertTo-EstateDate ([datetime]'2025-03-04T05:06:07Z')) -eq '2025-03-04' -and (ConvertTo-EstateDate '2025-03-04T05:06:07Z') -eq '2025-03-04' -and (ConvertTo-EstateDate '0001-01-01T00:00:00Z') -eq '' -and (ConvertTo-EstateDate 'soon') -eq '' -and (ConvertTo-EstateDate $null) -eq '') 'Dates should read from a DateTime and from text, and placeholders and junk should be empty (Not read).'

# the Connectors cell: the number of connectors the inventory lists for the asset (an empty list is 0); a type that always reports them (a canvas app, a flow) says 0 when it returns no list;
# a type that does not report them, or rarely does (a code app, an App Builder app, a model-driven app, a Power Pages site), says Not read, because no list is not the same as no connector
$cnInv = New-BaseInventory
$cnInv.Apps = New-Result @(
    (New-Asset 'md-1' 'microsoft.powerapps/modeldrivenapps' @{ displayName = 'MD no list'; environmentId = $e1; ownerId = $u1 })
    (New-Asset 'md-2' 'microsoft.powerapps/modeldrivenapps' @{ displayName = 'MD empty list'; environmentId = $e1; ownerId = $u1; powerPlatformConnectors = @() })
    (New-Asset 'md-3' 'microsoft.powerapps/modeldrivenapps' @{ displayName = 'MD two'; environmentId = $e1; ownerId = $u1; powerPlatformConnectors = (New-Conn @('shared_sharepointonline', 'shared_sql')) })
    (New-Asset 'cv-1' 'microsoft.powerapps/canvasapps' @{ displayName = 'Canvas no list'; environmentId = $e1; ownerId = $u1 })
    (New-Asset 'cv-2' 'microsoft.powerapps/canvasapps' @{ displayName = 'Canvas empty list'; environmentId = $e1; ownerId = $u1; powerPlatformConnectors = @() })
    (New-Asset 'cd-1' 'microsoft.powerapps/codeapps' @{ displayName = 'Code no list'; environmentId = $e1; ownerId = $u1 })
    (New-Asset 'ab-1' 'microsoft.powerapps/apps' @{ displayName = 'Builder no list'; environmentId = $e1; ownerId = $u1; subType = 'appBuilderApp' })
)
$cnInv.Flows = New-Result @((New-Asset 'fl-1' 'microsoft.powerautomate/cloudflows' @{ displayName = 'Flow no list'; environmentId = $e1; ownerId = $u1 }))
$mc = ConvertTo-EstateModel -Inventory $cnInv -EnvMap (New-BaseEnvMap) -Owners (New-BaseOwners) -PolicyModel $null -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
$cnWant = [ordered]@{ 'MD no list' = ''; 'MD empty list' = '0'; 'MD two' = '2'; 'Canvas no list' = '0'; 'Canvas empty list' = '0'; 'Code no list' = ''; 'Builder no list' = ''; 'Flow no list' = '0'; 'Portal' = '' }
foreach ($n in $cnWant.Keys) { Assert-That ((Get-Row $mc $n)[$col.Connectors] -eq $cnWant[$n]) "Connectors of '$n': expected '$($cnWant[$n])' ('' is Not read), found '$((Get-Row $mc $n)[$col.Connectors])'." }
$dirCn = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-estate-cn-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $dirCn | Out-Null
[void](Export-EstateFile -Dir $dirCn -Model $mc)
$cnCsv = @(Import-Csv -LiteralPath (Join-Path $dirCn 'asset-register.csv'))
$cnPage = Get-HtmlEstate @{ Estate = $mc; EnvProfile = @(); Policies = $null }
foreach ($n in $cnWant.Keys) {
    $wantText = if ($cnWant[$n] -eq '') { 'Not read' } else { $cnWant[$n] }
    Assert-That (@($cnCsv | Where-Object { $_.Name -eq $n })[0].Connectors -eq $wantText) "asset-register.csv, Connectors of '$n': expected '$wantText'."
    Assert-That ((Get-RegisterCell $cnPage 'estate-assets-reg' $n 'Connectors') -eq $wantText) "The page, Connectors of '$n': expected '$wantText' (found '$(Get-RegisterCell $cnPage 'estate-assets-reg' $n 'Connectors')')."
}
Remove-Item -LiteralPath $dirCn -Recurse -Force -ErrorAction SilentlyContinue
# the text says what the cells do: these types say Not read unless the inventory returned a list, and an empty list is 0
$cnLimit = (@($mc.Limits) -join ' ')
Assert-That ($cnLimit -match 'model-driven apps rarely' -and $cnLimit -match 'Not read unless the inventory returned a list' -and $cnLimit -match 'empty list is 0') 'The limitation text should say that a model-driven app, a code app, an App Builder app and a site say Not read unless the inventory returned a list, and that an empty list is 0.'
Assert-That ($cnPage -match 'Not read unless the inventory returned a list') 'The page should carry the limitation text.'

# ---- 2: nothing is claimed that was not read
$status = { param($model, $name) (Get-Row $model $name)[$col.OwnerStatus] }
$s = @{}
foreach ($pair in @(@('Expense App', 'Active'), @('Old App', 'Disabled'), @('Code App', 'Deleted'), @('Helper', 'Application'))) { $s[$pair[0]] = (& $status $m $pair[0]) }
Assert-That ($s['Expense App'] -eq 'Active' -and $s['Old App'] -eq 'Disabled' -and $s['Code App'] -eq 'Deleted' -and $s['Helper'] -eq 'Application') "Owner status: Active, Disabled, Deleted and Application expected (found $($s.Values -join ', '))."
$guestOwners = New-Owners -Ran $true -Names @{ $u5 = 'Guest Gus'; $u6 = 'Unchecked Una' } -Upns @{ $u5 = 'gus_fabrikam.com#EXT#@contoso.onmicrosoft.com'; $u6 = 'una@contoso.example' } -Checked @{ $u5 = $true }
Assert-That ((Get-EstateOwnerState $u5 $guestOwners) -eq 'Guest' -and (Get-EstateOwnerState $u6 $guestOwners) -eq 'Unknown' -and (Get-EstateOwnerState $u1 $guestOwners) -eq 'Unknown' -and (Get-EstateOwnerState '' $guestOwners) -eq 'No owner') 'A guest has #EXT# in the user principal name; an owner the lookup did not cover is Unknown, never Active.'
$notRun = ConvertTo-EstateModel -Inventory (New-BaseInventory) -EnvMap (New-BaseEnvMap) -Owners (New-Owners -Ran $false) -PolicyModel $null -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
Assert-That (@($notRun.Makers.Rows | Where-Object { $_.Status -ne 'Not read' }).Count -eq 0 -and $notRun.Makers.Status['Active'] -eq 0 -and $notRun.Makers.Status['Disabled'] -eq 0 -and $notRun.Makers.Lookup -eq 'Not read') 'With no owner lookup every maker is Not read: never Active, and never "0 disabled".'
Assert-That ((Get-Ledger $notRun 'Makers').State -eq 'Watch' -and (Get-Ledger $notRun 'Makers').Basis -match 'status not read' -and (Get-Source $notRun 'Owners').State -eq 'Not read') 'The ledger and the sources should say the owner lookup was not read.'
Assert-That (@($notRun.Makers.Rows | Where-Object { $_.Maker -eq $u1 }).Count -eq 1) 'Without names a maker shows the account ID.'
$htmlNotRun = Get-HtmlEstate @{ Estate = $notRun; EnvProfile = @(); Policies = $null }
Assert-That ($htmlNotRun -match 'Owners: not read\.' -and $htmlNotRun -notmatch '>Active<' -and $htmlNotRun -notmatch '(?i)\b0 (disabled|deleted)' -and $htmlNotRun -match 'Not read') 'With no owner lookup the page says Not read and never shows Active or a count of 0 disabled owners.'
$partial = ConvertTo-EstateModel -Inventory (New-BaseInventory) -EnvMap (New-BaseEnvMap) -Owners (New-Owners -Ran $true -Names @{ $u1 = 'Jane Doe'; $u2 = 'Marcus Webb' } -Upns @{ $u1 = 'jane@contoso.example'; $u2 = 'marcus@contoso.example' } -Checked @{ $u1 = $true }) -PolicyModel $null -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
Assert-That ((Get-Maker $partial 'Jane Doe').Status -eq 'Active' -and (Get-Maker $partial 'Marcus Webb').Status -eq 'Unknown' -and $partial.Makers.Lookup -eq 'Partly read' -and (Get-Ledger $partial 'Makers').State -eq 'Watch') 'An owner the disabled-account check did not cover is Unknown and the lookup is Partly read.'
# a source that failed, a catalog that is empty and no data policies
$bad = New-BaseInventory
$bad.Flows = New-Result @() $false 403
$bad.Connectors = New-Result @()
$part = ConvertTo-EstateModel -Inventory $bad -EnvMap (New-BaseEnvMap) -Owners (New-BaseOwners) -PolicyModel $null -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
Assert-That ($part.Assets.Flows -eq 0 -and $part.Assets.Total -eq 8 -and -not $part.Makers.KpiReady -and $part.InventoryState -eq 'Partly read') 'A flow inventory that was not read adds no flows, is said, and keeps the Makers KPI out of the drift snapshot.'
Assert-That ((Get-Ledger $part 'Assets').Basis -match 'flows not read' -and (Get-Ledger $part 'Assets').State -eq 'Watch' -and (Get-Source $part 'Inventory').Text -match 'flows were not read \(HTTP 403\)') 'The ledger and the sources should name the source that was not read and why.'
Assert-That ($part.Connectors.CatalogRead -eq $false -and $part.Connectors.Custom -eq 0 -and (Get-Connector $part 'shared_sql').Tier -eq 'Not read' -and (Get-Connector $part 'shared_contoso-5fapi').Tier -eq 'Not read') 'With no connector catalog nothing is called custom and the tier is Not read.'
Assert-That ((Get-Ledger $part 'Connectors').Basis -match 'not read' -and (Get-Connector $part 'shared_sql').PolicyClass -eq 'Not read') 'With no catalog and no data policies the connector basis and the data policy class say Not read.'
$sumPart = Get-EstateSummary $part
Assert-That ($null -eq $sumPart.Assets.Flows -and $sumPart.Assets.Apps -eq 4 -and $sumPart.ConnectorsInUse.Total -eq 3 -and $null -eq $sumPart.ConnectorsInUse.Custom -and $null -eq $sumPart.ConnectorsInUse.Standard -and $sumPart.InventoryRead['Flows'] -eq 'Not read' -and $sumPart.ConnectorCatalogRead -eq $false) 'The run summary holds null, never 0, for what was not read, and says which sources were read.'
$truncated = New-BaseInventory
$truncated.Apps = New-Result $truncated.Apps.Data $true 200 $true
$tm = ConvertTo-EstateModel -Inventory $truncated -EnvMap (New-BaseEnvMap) -Owners (New-BaseOwners) -PolicyModel $null -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
Assert-That ((Get-Ledger $tm 'Assets').Basis -match 'row cap' -and (Get-Ledger $tm 'Assets').State -eq 'Watch') 'An inventory that reached its row cap is a minimum, and the page says so.'
Assert-That ($null -eq (ConvertTo-EstateModel -Inventory @{ Apps = (New-Result @() $false 403); Flows = $null } -EnvMap @{} -Owners $null -PolicyModel $null -Usage $null -AgentCredits $null -AppReach $null)) 'With no inventory source read there is no Estate model, so there is no page.'
Assert-That ($null -eq (ConvertTo-EstateModel -Inventory @{ Apps = (New-Result @()); Flows = (New-Result @()) } -EnvMap @{} -Owners $null -PolicyModel $null -Usage $null -AgentCredits $null -AppReach $null)) 'An inventory with no environment and no asset says nothing honest, so there is no page.'
$empty = ConvertTo-EstateModel -Inventory @{ Apps = (New-Result @()); Flows = (New-Result @()) } -EnvMap (New-BaseEnvMap) -Owners $null -PolicyModel $null -Usage $null -AgentCredits $null -AppReach $null -Today $today
Assert-That ($null -ne $empty -and $empty.Assets.Total -eq 0 -and $empty.Makers.Total -eq 0 -and (Get-Ledger $empty 'Connectors').Value -eq '0') 'Environments with no asset still give a page that says 0 assets.'
Assert-That ((Get-HtmlEstate @{ Estate = $null }) -eq '' -and (Get-DocxEstate @{ Estate = $null }) -eq '') 'A $null model gives no page and no Word section.'

# ---- 3: usage flags, sharing from the admin apps API, the data policy class
$usage = [ordered]@{
    UnusedApps = [pscustomobject]@{ Key = 'UnusedApps'; Rows = @([pscustomobject]@{ Name = 'expense app'; Environment = 'CONTOSO PRODUCTION'; Owner = '' }, [pscustomobject]@{ Name = 'Ghost app'; Environment = 'Nowhere'; Owner = '' }) }
    UnusedAgents = [pscustomobject]@{ Key = 'UnusedAgents'; Rows = @([pscustomobject]@{ Agent = 'Helper' }) }
}
$reach = [pscustomobject]@{ Rows = @([pscustomobject]@{ App = 'Expense App'; AppId = 'APP-1'; SharedUsers = 12; SharedGroups = 1 }); Environments = 1; Failed = 0 }
$mu = ConvertTo-EstateModel -Inventory (New-BaseInventory) -EnvMap (New-BaseEnvMap) -Owners (New-BaseOwners) -PolicyModel $null -Usage $usage -AgentCredits @{ 'someone-else' = 1 } -AppReach $reach -Today $today
Assert-That ((Get-Row $mu 'Expense App')[$col.Flags] -eq 'Not used' -and (Get-Row $mu 'Expense App')[$col.SharedWith] -eq '12 users, 1 group') 'An app the Advisor list names (by name and environment, any letter case) is flagged Not used, and its sharing comes from the admin apps API by app ID.'
Assert-That ((Get-Row $mu 'Helper')[$col.Flags] -match 'Not used' -and (Get-Row $mu 'Draft')[$col.Flags] -notmatch 'Not used') 'A published agent with no credit use is Not used; an unpublished one is not.'
Assert-That ((Get-Source $mu 'Not used flag').Text -match 'apps \(Advisor\): 2 listed, 1 matched' -and (Get-Source $mu 'Not used flag').State -eq 'Partly read' -and (Get-Source $mu 'Sharing').State -eq 'Partly read') 'The page says how many listed assets could be matched, and that the usage lists and sharing were partly read.'
Assert-That ((Get-Row $mu 'Old App')[$col.SharedWith] -eq '' -and (Get-Row $m 'Expense App')[$col.SharedWith] -eq '') 'An app with no sharing count says Not read.'
Assert-That ((Get-Row $m 'Expense App')[$col.Flags] -notmatch 'Not used' -and (Get-Source $m 'Not used flag').State -eq 'Not read') 'With no usage list nothing is flagged Not used, and the page says the lists were not read.'

$envMap = New-BaseEnvMap
$dp = @(
    (New-DpRaw 'Baseline' 'ExceptEnvironments' @($e3) 'General' @((New-Cls 'Confidential' @('shared_sharepointonline', 'shared_sql')), (New-Cls 'Blocked' @('shared_office365'))))
    (New-DpRaw 'Default lockdown' 'OnlyEnvironments' @($e2) 'Blocked' @((New-Cls 'Confidential' @('shared_sharepointonline'))))
)
$catalogObjects = @{}
foreach ($c in @($inv.Connectors.Data)) { $catalogObjects[$c.connectorId] = [pscustomobject]@{ ConnectorId = $c.connectorId; Publisher = $c.publisher; Tier = $c.tier; Deprecated = $c.isDeprecated; Name = $c.displayName } }
$pm = ConvertTo-PolicyModel -ClassicRows $dp -AcpRows @() -AssignmentRows @() -EnvMap $envMap -Catalog $catalogObjects
$mp = ConvertTo-EstateModel -Inventory (New-BaseInventory) -EnvMap $envMap -Owners (New-BaseOwners) -PolicyModel $pm -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
Assert-That ((Get-Connector $mp 'shared_sql').PolicyClass -eq 'Business' -and (Get-Connector $mp 'shared_sharepointonline').PolicyClass -eq 'Business') 'SQL Server and SharePoint are Business in the baseline policy, which covers the environment where they are used.'
Assert-That ((Get-Connector $mp 'shared_office365').PolicyClass -eq 'Varies' -and (Get-Connector $mp 'shared_office365').Notes -match 'Blocked in 1 of 2 environments') 'Office 365 Outlook is blocked by the baseline where one flow uses it and has no policy where the other does, so it varies and the page says where it is blocked.'
Assert-That ((Get-Connector $mp 'shared_contoso-5fapi').PolicyClass -eq 'Blocked') 'A connector no policy lists takes the default group of each policy that applies, and the default lockdown blocks it.'
Assert-That ((Get-Source $mp 'Data policies').State -eq 'Read' -and $mp.Connectors.PolicyRead) 'With data policies read the source is Read.'
$noPolicyEnv = @{}
foreach ($e in @((New-Env $e1 'Contoso Production' 'Production'))) { $noPolicyEnv[$e.Id] = $e }
$pmNone = ConvertTo-PolicyModel -ClassicRows @() -AcpRows @() -AssignmentRows @() -EnvMap $noPolicyEnv -Catalog $catalogObjects
$mn = ConvertTo-EstateModel -Inventory (New-BaseInventory) -EnvMap $noPolicyEnv -Owners (New-BaseOwners) -PolicyModel $pmNone -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
Assert-That ((Get-Connector $mn 'shared_sql').PolicyClass -eq 'No policy') 'A connector used only where no data policy applies has the class No policy.'
$pmNotRead = ConvertTo-PolicyModel -ClassicRows @() -ClassicState 'NotRead' -AcpRows @() -AssignmentRows @() -EnvMap $envMap -Catalog $catalogObjects
$mnr = ConvertTo-EstateModel -Inventory (New-BaseInventory) -EnvMap $envMap -Owners (New-BaseOwners) -PolicyModel $pmNotRead -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
Assert-That (@($mnr.Connectors.Rows | Where-Object { $_.PolicyClass -ne 'Not read' }).Count -eq 0 -and (Get-Source $mnr 'Data policies').State -eq 'Not read') 'With the data policies not read every connector says Not read.'
$acpModel = ConvertTo-PolicyModel -ClassicRows @() -AcpRows @((New-AcpRaw 'acp-1' 'Prod ACP' @('shared_sql'))) -AssignmentRows @((New-Assignment 'acp-1' $e1 'Environment')) -EnvMap $noPolicyEnv -Catalog $catalogObjects
$ma = ConvertTo-EstateModel -Inventory (New-BaseInventory) -EnvMap $noPolicyEnv -Owners (New-BaseOwners) -PolicyModel $acpModel -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
Assert-That ((Get-Connector $ma 'shared_sql').PolicyClass -eq 'Allowed' -and (Get-Connector $ma 'shared_sharepointonline').PolicyClass -eq 'Blocked') 'An advanced connector policy allows the connector it lists and blocks a catalog connector it does not.'

# ---- 4: what the real collection code keeps
function Reset-Collection {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Requests.Clear()
    $script:OwnerNames.Clear(); $script:OwnerUpns.Clear(); $script:OwnerState.Clear(); $script:OwnerLookupFailed = $false
    $script:OwnerInfo = @{ Ran = $false; Checked = @{}; Apps = @{} }
    $script:GraphMode = 'ok'; $script:GraphKnown = @{}; $script:GraphDisabled = @{}
}
Reset-Collection
$bigApps = New-Object System.Collections.ArrayList
$owners520 = @(1..520 | ForEach-Object { 'f0000000-0000-0000-0000-{0:D12}' -f $_ })
foreach ($i in 1..520) { [void]$bigApps.Add((New-Asset ('big-' + $i) 'microsoft.powerapps/canvasapps' @{ displayName = "Big app $i"; environmentId = $e1; ownerId = $owners520[$i - 1]; lastModifiedAt = '2026-12-01T00:00:00Z' })) }
foreach ($i in 1..520) {
    $id = $owners520[$i - 1]
    if ($i -eq 3) { continue }
    $o = @{ id = $id; '@odata.type' = '#microsoft.graph.user'; displayName = "Owner $i"; userPrincipalName = "owner$i@contoso.example" }
    if ($i -eq 2) { $o = @{ id = $id; '@odata.type' = '#microsoft.graph.servicePrincipal'; displayName = 'Pipeline app' } }
    $script:GraphKnown[$id] = $o
}
$script:GraphDisabled[$owners520[4]] = $true
$invBig = @{ Apps = (New-Result $bigApps); Flows = (New-Result @()); Agents = (New-Result @()); Sites = (New-Result @()); Connectors = (New-Result @()) }
Test-Owners -Inv $invBig -EnvMap (New-BaseEnvMap) -AgentView @()
Assert-That ($script:OwnerInfo.Ran -eq $true -and $script:OwnerInfo.Checked.Count -eq 500 -and $script:OwnerInfo.Apps.ContainsKey($owners520[1]) -and $script:OwnerInfo.Apps.Count -eq 1) "Test-Owners should record that the lookup ran, the 500 users it checked (found $($script:OwnerInfo.Checked.Count)) and the owner that is an application."
$script:Inventory = $invBig; $script:EnvMap = New-BaseEnvMap; $script:PolicyModel = $null; $script:Usage.Clear(); $script:AppReach = $null; $script:AgentCredits = @{}
$mb = Get-EstateModel
$bs = $mb.Makers.Status
Assert-That ($mb.Makers.Total -eq 520 -and $bs['Active'] -eq 499 -and $bs['Disabled'] -eq 1 -and $bs['Deleted'] -eq 1 -and $bs['Application'] -eq 1 -and $bs['Unknown'] -eq 18 -and $mb.Makers.Lookup -eq 'Partly read') "A lookup capped at 500 owners: 499 active, 1 disabled, 1 deleted, 1 application and the 18 owners it did not cover Unknown (found $($bs['Active']), $($bs['Disabled']), $($bs['Deleted']), $($bs['Application']), $($bs['Unknown']))."
$script:Kpi.Clear()
$mb = Get-EstateModel
Assert-That ($script:Kpi['Makers'] -eq 520 -and $script:Kpi.Count -eq 1) 'Get-EstateModel adds the one KPI, Makers, with the number of distinct owners.'
Reset-Collection
$script:GraphMode = 'fail'
Test-Owners -Inv $invBig -EnvMap (New-BaseEnvMap) -AgentView @()
$mf = Get-EstateModel
Assert-That ($script:OwnerInfo.Ran -eq $false -and $script:OwnerLookupFailed -and @($mf.Makers.Rows | Where-Object { $_.Status -ne 'Not read' }).Count -eq 0 -and (Get-Source $mf 'Owners').Text -match 'failed') 'A failed owner lookup leaves every maker Not read (no Active, no Disabled) and names the failure.'
Reset-Collection
$script:GraphMode = 'batchfail'
foreach ($k in $owners520[0..9]) { if (-not $script:GraphKnown.ContainsKey($k)) { $script:GraphKnown[$k] = @{ id = $k; '@odata.type' = '#microsoft.graph.user'; displayName = 'x'; userPrincipalName = 'x@contoso.example' } } }
Test-Owners -Inv @{ Apps = (New-Result @($bigApps[0..9])); Flows = (New-Result @()) } -EnvMap (New-BaseEnvMap) -AgentView @()
Assert-That ($script:OwnerInfo.Ran -eq $true -and $script:OwnerInfo.Checked.Count -eq 0) 'When the call that checks disabled accounts fails, the lookup ran but no account was checked, so none is called Active.'
$script:Inventory = $null
Assert-That ($null -eq (Get-EstateModel)) 'Without an inventory Get-EstateModel returns nothing.'
$script:Inventory = @{ Apps = (New-Result @($bigApps[0..9])); Flows = (New-Result @() $false 403); Agents = (New-Result @()) }
$script:Kpi.Clear()
$mk = Get-EstateModel
Assert-That ($null -ne $mk -and -not $script:Kpi.Contains('Makers')) 'With the flow inventory not read the Makers count would read as a change in the tenant, so it is not added to the KPIs.'
$script:Inventory = $null
Reset-Collection
$script:Requests.Clear()
$null = Get-Inventory
$catalogCall = @($script:Requests | Where-Object { $_.Body -match 'microsoft\.powerplatformconnector/connectors' })
Assert-That ($catalogCall.Count -eq 1 -and $catalogCall[0].Body.Contains('releaseTag = tostring(properties.releaseTag)')) 'The connector catalog read asks for the release stage (releaseTag) in the same call, so the page can say Preview.'
Assert-That (@($script:Requests | Where-Object { $_.Body -match 'microsoft\.powerplatformconnector/connectors' }).Count -eq 1 -and $script:Requests.Count -le 12) 'Reading the inventory should not make a new call for the Estate page.'

# ---- 5 to 8: the outputs, from hostile data
$root = if ($KeepReportPath) { New-Item -ItemType Directory -Force -Path $KeepReportPath | Select-Object -ExpandProperty FullName } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-estate-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$evil = @{
    Script = '<script>window.__pwn=1</script>'; Img = '<img src=x onerror=window.__pwn=2>'; Close = '</script><script>window.__pwn=3</script>'
    Quote = "x' onmouseover='window.__pwn=4' y='"; DQuote = 'x" onfocus="window.__pwn=5" autofocus="'; Svg = '<svg/onload=window.__pwn=7>'; Style = '</style><style>body{display:none}</style>'
}
$payload = (($evil.Keys | Sort-Object | ForEach-Object { $evil[$_] }) -join ' ')
$emoji = [char]::ConvertFromUtf32(0x1F600)
$hostile = @{
    Env = "Env $payload"; App = "App $payload"; Formula = '=HYPERLINK("http://evil.example","x")'; Plus = '+1+1 cmd'; Flow = "Flow $emoji $([char]1)ctrl"; Long = ('LONGTEXT' * 400); Maker = "Maker $payload"; Maker2 = '@SUM(1+1) Mallory Hostile'
    Agent = "Agent $payload"; Site = "Site $payload"; Conn = "shared_evil-5f$($evil.Img)-5fapi"
}
$cE1 = 'e1111111-0000-0000-0000-0000000000a1'; $cE2 = 'e1111111-0000-0000-0000-0000000000a2'
$cU1 = 'a9999999-0000-0000-0000-0000000000a1'; $cU2 = 'a9999999-0000-0000-0000-0000000000a2'; $cU3 = 'a9999999-0000-0000-0000-0000000000a3'; $cU4 = 'a9999999-0000-0000-0000-0000000000a4'
function New-HostileTenant {
    $envs = @{}
    foreach ($e in @((New-Env $cE1 $hostile.Env 'Production' $true $g1 'Hostile group'), (New-Env $cE2 $hostile.Formula 'Sandbox'))) { $envs[$e.Id] = $e }
    $apps = @(
        (New-Asset 'h-app-1' 'microsoft.powerapps/canvasapps' @{ displayName = $hostile.App; environmentId = $cE1; ownerId = $cU1; createdAt = '2024-01-02T10:00:00Z'; createdBy = $cU3; lastModifiedAt = '2023-01-01T10:00:00Z'; lastModifiedBy = $cU4; powerPlatformConnectors = (New-Conn @($hostile.Conn, 'shared_sharepointonline')) })
        (New-Asset 'h-app-2' 'microsoft.powerapps/canvasapps' @{ displayName = $hostile.Formula; environmentId = $cE2; ownerId = $cU2; lastModifiedAt = '2026-12-01T10:00:00Z' })
        (New-Asset 'h-app-3' 'microsoft.powerapps/canvasapps' @{ displayName = $hostile.Plus; environmentId = $cE2; ownerId = $cU2; lastModifiedAt = '2026-12-01T10:00:00Z' })
    )
    $flows = @(
        (New-Asset 'h-flow-1' 'microsoft.powerautomate/cloudflows' @{ displayName = $hostile.Flow; environmentId = $cE1; ownerId = $cU1; powerPlatformConnectors = (New-Conn @($hostile.Conn)) })
        (New-Asset 'h-flow-2' 'microsoft.powerautomate/cloudflows' @{ displayName = $hostile.Long; environmentId = $cE1; ownerId = $cU2 })
    )
    $agents = @((New-Asset 'h-ag-1' 'microsoft.copilotstudio/agents' @{ displayName = $hostile.Agent; environmentId = $cE1; ownerId = $cU2; harness = 'Standard'; sharedWithViewers = [pscustomobject]@{ userCount = 1; groupCount = 0; entireTenant = $false } }))
    $sites = @((New-Asset 'h-site-1' 'microsoft.powerpages/sites' @{ displayName = $hostile.Site; environmentId = $cE1; ownerId = $cU1; anonymousAccessAllowed = $false }))
    $catalog = New-Catalog @(, @('shared_sharepointonline', 'SharePoint', 'Microsoft', 'Standard', $false, 'Production'))
    $owners = New-Owners -Ran $true -Names @{ $cU1 = $hostile.Maker; $cU2 = $hostile.Maker2; $cU3 = 'Creator Hostile'; $cU4 = 'Modifier Hostile' } -Upns @{ $cU1 = 'maker.hostile@tenantcorp.test'; $cU2 = 'mallory.hostile@tenantcorp.test' } -Checked @{ $cU1 = $true; $cU2 = $true }
    $cat = @{ shared_sharepointonline = [pscustomobject]@{ ConnectorId = 'shared_sharepointonline'; Publisher = 'Microsoft'; Tier = 'Standard'; Deprecated = $false; Name = 'SharePoint' } }
    $dpRaw = @([pscustomobject]@{ name = 'pol-1'; properties = [pscustomobject]@{ displayName = "Policy $payload"; environmentType = 'AllEnvironments'; defaultConnectorsClassification = 'General'; environments = @(); connectorGroups = @() } })
    [pscustomobject]@{ Envs = $envs; Inv = @{ Apps = (New-Result $apps); Flows = (New-Result $flows); Agents = (New-Result $agents); Sites = (New-Result $sites); Connectors = $catalog }; Owners = $owners; Policy = (ConvertTo-PolicyModel -ClassicRows $dpRaw -AcpRows @() -AssignmentRows @() -EnvMap $envs -Catalog $cat) }
}
function Initialize-ReportState {
    param($Tenant)
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Kpi.Clear(); $script:Usage.Clear()
    foreach ($t in 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    Add-Finding -Id '5.8' -Title 'Orphaned assets (owner deleted or disabled)' -Status Info -Value '0 of 7 assets have a deleted or disabled owner'
    Add-Finding -Id '4.6' -Title 'HTTP connector blocked or endpoint-filtered' -Status Info -Value 'not the finding the page links to'
    Add-Finding -Id '4.6' -Title 'Apps/flows using non-Microsoft or custom connectors' -Status Info -Value '1 usage'
    Add-Finding -Id '17.6' -Title 'Resources using deprecated connectors' -Status Warning -Value '1 usage' -Recommendation 'Move to the replacement connector.'
    $script:EnvMap = $Tenant.Envs; $script:Inventory = $Tenant.Inv; $script:PolicyModel = $Tenant.Policy
    $script:OwnerNames.Clear(); $script:OwnerUpns.Clear(); $script:OwnerState.Clear()
    foreach ($k in $Tenant.Owners.Names.Keys) { $script:OwnerNames[$k] = $Tenant.Owners.Names[$k] }
    foreach ($k in $Tenant.Owners.Upns.Keys) { $script:OwnerUpns[$k] = $Tenant.Owners.Upns[$k] }
    $script:OwnerInfo = @{ Ran = $Tenant.Owners.Ran; Checked = $Tenant.Owners.Checked; Apps = $Tenant.Owners.Apps }; $script:OwnerLookupFailed = $false
    $script:AppReach = $null; $script:AgentCredits = @{}; $script:AgentView = @(); $script:OrphanedAssets = @(); $script:DataPolicyResult = $null
    $script:Auth.User = 'tester@tenantcorp.test'
}
function Get-OfficeXml {
    param([string]$Path)
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $sb = New-Object System.Text.StringBuilder
        foreach ($e in $zip.Entries) { if ($e.FullName -match '\.(xml|rels)$') { $r = New-Object System.IO.StreamReader($e.Open(), [System.Text.Encoding]::UTF8); [void]$sb.Append($r.ReadToEnd()); $r.Dispose() } }
        return $sb.ToString()
    }
    finally { $zip.Dispose() }
}
function Read-CsvCells {
    param([string]$Path)
    $rows = @(Import-Csv -LiteralPath $Path)
    $cells = New-Object System.Collections.Generic.List[string]
    foreach ($r in $rows) { foreach ($p in $r.PSObject.Properties) { [void]$cells.Add([string]$p.Value) } }
    return [pscustomobject]@{ Rows = $rows; Cells = $cells }
}

$tenant = New-HostileTenant
Initialize-ReportState $tenant
$dir = Join-Path $root 'hostile'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$htmlPath = Write-Report -Dir $dir -Started (Get-Date)
$html = [System.IO.File]::ReadAllText($htmlPath)
$model = Get-EstateModel
Assert-That (@($script:Limitations | Where-Object { $_.Area -in @('Word report', 'PowerPoint deck', 'Estate page') }).Count -eq 0) "No Office or page limitation expected (found: $(@($script:Limitations | ForEach-Object { $_.Area + ': ' + $_.Text }) -join ' | '))."
Assert-That ($model.Assets.Total -eq 7 -and $model.Makers.Total -eq 2) 'The hostile tenant has 7 assets and 2 makers.'
Assert-That ($script:Kpi['Makers'] -eq 2) 'The Makers KPI should be in the run (and so in the drift snapshot and run-summary.json).'
foreach ($k in $evil.Keys) { Assert-That (-not $html.Contains($evil[$k])) "Hostile $k`: the raw payload should not appear in report.html." }
Assert-That ($html.Contains('&lt;script&gt;window.__pwn=1&lt;/script&gt;')) 'Hostile text should be shown, encoded.'
Assert-That ($html -notmatch '(?i)<script[^>]*>\s*window\.__pwn' -and $html -notmatch '(?i)<img\s' -and $html -notmatch '(?i)<svg/') 'No hostile element should be created.'
$tags = @([regex]::Matches($html, '<[A-Za-z][^>]*>') | ForEach-Object { $_.Value -replace "='[^']*'", "=''" -replace '="[^"]*"', '=""' })
Assert-That (@($tags | Where-Object { $_ -match '(?i)\son[a-z]+\s*=' }).Count -eq 0) 'No tag should carry an event handler attribute.'
Assert-That (@($tags | Where-Object { $_ -match "(?i)(href|src|action)\s*=\s*['""]?\s*(javascript|data|vbscript):" }).Count -eq 0) 'No link should use javascript:, data: or vbscript:.'
$page = [regex]::Match($html, "(?s)<section class='panel' id='estate'>(.*?)</section><nav").Groups[1].Value
Assert-That ($page.Length -gt 3000) 'The Estate page should be in report.html.'
$hrefs = @([regex]::Matches($page, "href='([^']*)'") | ForEach-Object { $_.Groups[1].Value })
Assert-That (@($hrefs | Where-Object { $_ -notmatch '^#' -and $_ -notmatch '^https://learn\.microsoft\.com/en-us/power-platform/' }).Count -eq 0) "Links on the page should be in-page or Microsoft Learn only (found: $((@($hrefs | Where-Object { $_ -notmatch '^#' -and $_ -notmatch '^https://learn\.microsoft\.com/' }) | Select-Object -First 3) -join ', '))."
$allIds = @([regex]::Matches($html, " id='([^']+)'") | ForEach-Object { $_.Groups[1].Value })
$missing = @($hrefs | Where-Object { $_ -match '^#' } | ForEach-Object { $_.Substring(1) } | Select-Object -Unique | Where-Object { $allIds -notcontains $_ })
Assert-That ($missing.Count -eq 0) "Every in-page link should point at an element (missing: $($missing -join ', '))."
Assert-That (@($allIds | Group-Object | Where-Object { $_.Count -gt 1 }).Count -eq 0) "No id should appear twice (duplicates: $(@($allIds | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name }) -join ', '))."
$inline = @([regex]::Matches($html, '(?is)<script\b[^>]*>(.*?)</script>'))
Assert-That ($inline.Count -eq 2) "report.html should keep exactly two inline scripts (found $($inline.Count))."
$csp = [regex]::Match($html, '<meta http-equiv="Content-Security-Policy" content="([^"]*)">')
Assert-That $csp.Success 'report.html should carry a Content-Security-Policy.'
if ($csp.Success) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    foreach ($sc in $inline) {
        $norm = $sc.Groups[1].Value.Replace("`r`n", "`n").Replace("`r", "`n")
        $hash = "'sha256-" + [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($norm))) + "'"
        Assert-That $csp.Groups[1].Value.Contains($hash) "The policy should hold the hash of every inline script ($hash)."
    }
    $sha.Dispose()
}
# the page is real HTML that reads without JavaScript
Assert-That ($page -match "<h3 id='estate-makers'>Makers</h3>" -and $page -match "<h3 id='estate-assets'>Assets</h3>" -and $page -match "<h3 id='estate-connectors'>Connectors</h3>" -and $page -match "id='estate-read'") 'The page should have its three sections and the What this page read footnote.'
Assert-That ($page -match "<details class='callout k-info howto'><summary>How to read this page</summary>" -and $page -notmatch "<details class='callout k-info howto' open") 'How to read this page should be a collapsed callout.'
Assert-That ($page -match "<table class='data sortable '" -and ([regex]::Matches($page, "<div class='register' id='estate-(makers|assets|connectors)-reg'")).Count -eq 3) 'Makers, assets and connectors should be three registers with real tables.'
Assert-That (([regex]::Matches($page, "class='lgrow'")).Count -eq 4) 'The ledger should have four numbers.'
Assert-That ($page -match 'All 7 assets are listed here and in asset-register\.csv' -and $page -match 'All 2 makers are listed here and in makers\.csv') 'The page should say how many rows it lists and where the full lists are.'
Assert-That ($page -match 'What this page cannot see' -and $page -match 'A built-in action is not a connector') 'The page should say what the connector map cannot see.'
Assert-That ($page -notmatch ('LONGTEXT' * 100) -and $page -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]') 'A very long value is cut and no control character reaches the page.'
Assert-That ($page -match 'Flow (&#128512;|\uD83D\uDE00)\s+ctrl') 'Emoji in a name should survive and the control character should go.'
Assert-That ($html -match '\.readnote\{' -and $html -match 'details\.howto\{') 'The page styles should be in the report stylesheet.'
# CSV
$csvNames = @('asset-register.csv', 'makers.csv', 'connector-usage.csv')
foreach ($n in $csvNames) { Assert-That (Test-Path -LiteralPath (Join-Path $dir $n)) "$n should be written." }
$ac = Read-CsvCells (Join-Path $dir 'asset-register.csv')
Assert-That ($ac.Rows.Count -eq 7) "asset-register.csv should have every asset (found $($ac.Rows.Count))."
Assert-That (@($ac.Rows[0].PSObject.Properties.Name) -join ',' -eq ($script:EstateAssetColumn -join ',')) 'asset-register.csv should have the documented columns in order.'
Assert-That (@(Read-CsvCells (Join-Path $dir 'makers.csv')).Count -ge 1 -and (Read-CsvCells (Join-Path $dir 'makers.csv')).Rows.Count -eq 2 -and (Read-CsvCells (Join-Path $dir 'connector-usage.csv')).Rows.Count -eq 2) 'makers.csv should have every maker and connector-usage.csv every connector.'
foreach ($n in $csvNames) {
    $c = Read-CsvCells (Join-Path $dir $n)
    $bad = @($c.Cells | Where-Object { $_ -match '^[=+\-@\t\r]' -and $_ -notmatch '^-?\d+(\.\d+)?$' })
    Assert-That ($bad.Count -eq 0) "$n`: no cell may start a formula (found $($bad.Count))."
    Assert-That (@($c.Cells | Where-Object { $_ -match '[\x00-\x08\x0B\x0C\x0E-\x1F]' }).Count -eq 0) "$n`: no control character may be written."
}
Assert-That (@($ac.Cells | Where-Object { $_ -eq "'=HYPERLINK(""http://evil.example"",""x"")" }).Count -ge 1 -and @($ac.Cells | Where-Object { $_ -eq "'+1+1 cmd" }).Count -ge 1) 'A formula in a name should be written with a leading apostrophe.'
Assert-That (@($ac.Rows | Where-Object { $_.Created -eq 'Not read' -or $_.LastChange -eq 'Not read' }).Count -ge 1 -and @($ac.Rows | Where-Object { $_.Name -eq $hostile.Long }).Count -eq 0) 'A field the inventory did not return says Not read in the CSV file, and a very long name is cut.'
Assert-That (@($ac.Rows | Where-Object { $_.Type -eq 'Site' })[0].Connectors -eq 'Not read') 'A site does not report connectors, so the CSV says Not read, not 0.'
# Word and PowerPoint
$docxXml = Get-OfficeXml (Join-Path $dir 'report.docx')
$pptxXml = Get-OfficeXml (Join-Path $dir 'report.pptx')
Assert-That ($docxXml -match 'Estate: assets, makers and connectors' -and $pptxXml -match 'Estate: assets, makers and connectors') 'The Word report and the deck should have the Estate section and slide.'
Assert-That ($docxXml -match 'Assets \(7\)' -and $docxXml -match 'Makers \(the 2 with the most assets, of 2\)') 'Word should count the same assets and makers as the CSV files.'
foreach ($k in $evil.Keys) { Assert-That (-not $docxXml.Contains($evil[$k]) -and -not $pptxXml.Contains($evil[$k])) "Hostile $k`: the raw payload should not appear in the Office files (it must be escaped)." }
Assert-That ($docxXml -notmatch ('LONGTEXT' * 100) -and $pptxXml -notmatch ('LONGTEXT' * 100)) 'A very long value should be cut in the Office files.'
Assert-That ($docxXml -notmatch '(?i)Target="https://[^"]*(evil)' -and $pptxXml -notmatch '(?i)Target="https://[^"]*(evil)') 'A name from the tenant should never become a link in an Office file.'
$docxNotRun = Get-DocxEstate @{ Estate = $notRun }
Assert-That ($docxNotRun -match 'Owners not read\.' -and $docxNotRun -notmatch '<w:t[^>]*>Active</w:t>' -and $docxNotRun -notmatch '(?i)\b0 (disabled|deleted)') 'With no owner lookup the Word section says Not read as well, and never shows Active or a count of 0 disabled owners.'
Assert-That ((Get-DocxEstate @{ Estate = $mc }) -match 'Not read unless the inventory returned a list') 'The Word section should carry the same limitation text about the Connectors cell as the page.'
$zip = [System.IO.Compression.ZipFile]::OpenRead((Join-Path $dir 'report.pptx'))
try {
    $slide = $null
    foreach ($entry in @($zip.Entries | Where-Object { $_.FullName -match '^ppt/slides/slide\d+\.xml$' })) {
        $rd = New-Object System.IO.StreamReader($entry.Open(), [System.Text.Encoding]::UTF8); $xml = $rd.ReadToEnd(); $rd.Dispose()
        if ($xml -match 'Estate: assets, makers and connectors') { $slide = $xml }
    }
    Assert-That ($null -ne $slide) 'The deck should have one Estate slide.'
    if ($slide) { Assert-That (@([regex]::Matches($slide, ' sz="(\d+)"') | Where-Object { [int]$_.Groups[1].Value -lt 1000 }).Count -eq 0) 'Text on the Estate slide should be 10 pt or larger.' }
}
finally { $zip.Dispose() }
# run summary, files and the appendix
$sj = Get-Content -LiteralPath (Join-Path $dir 'run-summary.json') -Raw | ConvertFrom-Json
Assert-That ($null -ne $sj.Estate -and $sj.Estate.Assets.Total -eq 7 -and $sj.Estate.Makers -eq 2 -and @($sj.Estate.Files).Count -eq 3 -and $sj.Kpis.Makers -eq 2) 'run-summary.json should have the Estate block, the three files and the Makers KPI.'
Assert-That (@('asset-register.csv', 'makers.csv', 'connector-usage.csv') | Where-Object { $sj.ReportFiles -notcontains $_ } | Measure-Object | Select-Object -ExpandProperty Count | ForEach-Object { $_ -eq 0 }) 'run-summary.json should list the Estate files.'
$fileRow = @(Get-ReportFileRow | Where-Object { $_[0] -match 'asset-register\.csv' })
Assert-That ($fileRow.Count -eq 1 -and $fileRow[0][0] -eq 'asset-register.csv, makers.csv, connector-usage.csv' -and $docxXml.Contains('asset-register.csv, makers.csv, connector-usage.csv')) 'The appendix (Word) should list the Estate files.'
Assert-That (-not ($sj.Estate | ConvertTo-Json -Depth 5).Contains('Hostile')) 'The Estate block of run-summary.json should hold counts only, never a name.'
Assert-That ($html -match '<nav class=.top.' -and $html -match "<a href='#estate'>Estate</a>") 'The report navigation should have the Estate page.'
# -Format is honored: the CSV files are written even when only the Word report is
$dirF = Join-Path $root 'format'
New-Item -ItemType Directory -Force -Path $dirF | Out-Null
$Format = @('Docx')
[void](Write-Report -Dir $dirF -Started (Get-Date))
$Format = @('All')
Assert-That ((Test-Path (Join-Path $dirF 'report.docx')) -and -not (Test-Path (Join-Path $dirF 'report.html')) -and -not (Test-Path (Join-Path $dirF 'report.pptx')) -and (Test-Path (Join-Path $dirF 'asset-register.csv')) -and (Test-Path (Join-Path $dirF 'makers.csv'))) '-Format Docx should write the Word report and the CSV files, not the HTML or the deck.'
$Format = @('Html')
$dirH = Join-Path $root 'html-only'
New-Item -ItemType Directory -Force -Path $dirH | Out-Null
[void](Write-Report -Dir $dirH -Started (Get-Date))
$Format = @('All')
Assert-That ((Test-Path (Join-Path $dirH 'report.html')) -and -not (Test-Path (Join-Path $dirH 'report.docx')) -and (Test-Path (Join-Path $dirH 'connector-usage.csv'))) '-Format Html should write the report and still write the CSV files.'
# a model that cannot be built leaves the page out and says so
Initialize-ReportState $tenant
$script:Inventory = @{ Apps = (New-Result @() $false 403); Flows = (New-Result @() $false 403) }
$dirN = Join-Path $root 'none'
New-Item -ItemType Directory -Force -Path $dirN | Out-Null
$htmlN = [System.IO.File]::ReadAllText((Write-Report -Dir $dirN -Started (Get-Date)))
Assert-That ($htmlN -notmatch "id='estate'" -and -not (Test-Path (Join-Path $dirN 'makers.csv')) -and ((Get-Content (Join-Path $dirN 'run-summary.json') -Raw | ConvertFrom-Json).PSObject.Properties.Name -notcontains 'Estate')) 'With no inventory read there is no Estate page, no file and no summary block.'

# ---- 7: -Redact
Initialize-ReportState (New-HostileTenant)
$script:Redaction.Active = $true
try {
    $dirR = Join-Path $root 'redacted'
    New-Item -ItemType Directory -Force -Path $dirR | Out-Null
    $htmlR = Write-Report -Dir $dirR -Started (Get-Date)
    $texts = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath $dirR -Recurse -File)) {
        if ($f.Extension -in @('.docx', '.pptx')) { $texts[$f.Name] = (Get-OfficeScanText -Path $f.FullName) }
        elseif ($f.Extension -in @('.html', '.csv', '.json')) { $texts[$f.Name] = [System.IO.File]::ReadAllText($f.FullName) }
    }
    $raw = @('Mallory Hostile', 'Creator Hostile', 'Modifier Hostile', 'maker.hostile@tenantcorp.test', $cU1, $cU2, $cU3, $cU4, $cE1, 'h-app-1', 'h-ag-1', 'shared_evil', $hostile.Env.Substring(0, 30), $hostile.App.Substring(0, 30), $hostile.Agent.Substring(0, 30), $hostile.Site.Substring(0, 30), $hostile.Maker.Substring(0, 30), ('Flow ' + $emoji))
    foreach ($name in $texts.Keys) {
        $t = $texts[$name]
        $t2 = if ($name -like '*.html') { Convert-HtmlText -Html $t -Scan } else { $t }
        foreach ($needle in $raw) { Assert-That (-not $t2.Contains($needle)) "Redacted $name`: '$needle' should not appear." }
    }
    foreach ($n in $csvNames) { Assert-That ($texts.ContainsKey($n)) "Redacted: $n should be written." }
    Assert-That ($texts['asset-register.csv'] -match 'App \d{3}' -and $texts['asset-register.csv'] -match 'Environment \d{3}' -and $texts['makers.csv'] -match 'User \d{3}' -and $texts['connector-usage.csv'] -match 'Item \d{3}') 'Redacted CSV files should hold pseudonyms for assets, environments, makers and custom connectors.'
    Assert-That ($texts['report.html'] -match 'App \d{3}' -and $texts['report.docx'] -match 'User \d{3}' -and $texts['report.pptx'] -match 'User \d{3}') 'Redacted outputs should hold pseudonyms.'
    $check = Test-RedactionOutput -Dir $dirR
    Assert-That ($check.Count -eq 0) "The post-write redaction check should find nothing (found $($check.Count) in $(@($check.Survivors | ForEach-Object { $_.File }) -join ', '))."
    $planted = Join-Path $dirR 'asset-register.csv'
    [System.IO.File]::AppendAllText($planted, "`n""x"",""y"",""Creator Hostile""", (New-Object System.Text.UTF8Encoding($true)))
    $check2 = Test-RedactionOutput -Dir $dirR
    Assert-That ($check2.Count -gt 0 -and (@($check2.Survivors | ForEach-Object { $_.File }) -contains 'asset-register.csv')) 'The post-write redaction check should read the new CSV files.'
}
finally { $script:Redaction.Active = $false }
Assert-That ($script:RedactionUserColumns -contains 'Maker' -and $script:RedactionUserColumns -contains 'LastModifiedBy' -and $script:RedactionUserColumns -contains 'CreatedBy') 'The maker and modifier columns should be registered as people for -Redact.'

# ---- 7b: -Redact when the connector catalog was not read
# The ID of a custom connector holds the name its maker chose (shared_contoso-5fhr-5fpayroll-5f1a2b3c4d5e). A connector that is not in the catalog is registered for -Redact as a custom connector,
# but with the catalog unread the page lists every connector by its ID and none can be told from a custom one, so every connector ID on an asset has to be registered. Otherwise the name of a custom
# connector is written in the clear in connector-usage.csv, the page, the Word report and the deck, and the check after writing still says it passed.
$ccId = [ordered]@{
    Plain = 'shared_contoso-5fhr-5fpayroll-5f1a2b3c4d5e'
    Path = '/providers/Microsoft.PowerApps/apis/shared_fabrikam-5forders-5f9d8e7f6a1b'
}
$ccControl = "shared_northwind-5fdesk$([char]1)name-5f7e6d5c4b3a"
$ccNeedle = @('contoso-5fhr-5fpayroll', 'fabrikam-5forders', '5f1a2b3c4d5e', '5f9d8e7f6a1b')
$ccControlNeedle = @('northwind-5fdesk', '5f7e6d5c4b3a')
function New-ConnectorTenant {
    param([ValidateSet('Read', 'Failed')][string]$Catalog = 'Read')
    $envs = @{}
    foreach ($e in @((New-Env $cE1 'Plant Operations' 'Production' $true), (New-Env $cE2 'Field Services' 'Sandbox'))) { $envs[$e.Id] = $e }
    $apps = @(
        (New-Asset 'cc-app-1' 'microsoft.powerapps/canvasapps' @{ displayName = 'Shift planner'; environmentId = $cE1; ownerId = $cU1; lastModifiedAt = '2026-11-01T10:00:00Z'; powerPlatformConnectors = (New-Conn @($ccId.Plain, 'shared_sharepointonline')) })
        (New-Asset 'cc-app-2' 'microsoft.powerapps/canvasapps' @{ displayName = 'Order desk'; environmentId = $cE2; ownerId = $cU2; lastModifiedAt = '2026-11-02T10:00:00Z'; powerPlatformConnectors = (New-Conn @($ccControl, $ccId.Plain)) })
    )
    $flows = @((New-Asset 'cc-flow-1' 'microsoft.powerautomate/cloudflows' @{ displayName = 'Sync orders'; environmentId = $cE1; ownerId = $cU1; powerPlatformConnectors = (New-Conn @($ccId.Path, 'shared_sql')) }))
    $agents = @((New-Asset 'cc-ag-1' 'microsoft.copilotstudio/agents' @{ displayName = 'Desk helper'; environmentId = $cE2; ownerId = $cU2; harness = 'Standard'; powerPlatformConnectors = (New-Conn @($ccId.Path)) }))
    $policyCatalog = @{}
    $catalogResult = New-Result @() $false 403
    if ($Catalog -eq 'Read') {
        $catalogResult = New-Catalog @(
            , @('shared_sharepointonline', 'SharePoint', 'Microsoft', 'Standard', $false, 'Production')
            , @('shared_sql', 'SQL Server', 'Microsoft', 'Premium', $false, 'Production'))
        $policyCatalog['shared_sharepointonline'] = [pscustomobject]@{ ConnectorId = 'shared_sharepointonline'; Publisher = 'Microsoft'; Tier = 'Standard'; Deprecated = $false; Name = 'SharePoint' }
        $policyCatalog['shared_sql'] = [pscustomobject]@{ ConnectorId = 'shared_sql'; Publisher = 'Microsoft'; Tier = 'Premium'; Deprecated = $false; Name = 'SQL Server' }
    }
    $owners = New-Owners -Ran $true -Names @{ $cU1 = 'Priya Shah'; $cU2 = 'Omar Haddad' } -Upns @{ $cU1 = 'priya.shah@tenantcorp.test'; $cU2 = 'omar.haddad@tenantcorp.test' } -Checked @{ $cU1 = $true; $cU2 = $true }
    [pscustomobject]@{
        Envs = $envs; Owners = $owners; Policy = (ConvertTo-PolicyModel -ClassicRows @() -AcpRows @() -AssignmentRows @() -EnvMap $envs -Catalog $policyCatalog)
        Inv = @{ Apps = (New-Result $apps); Flows = (New-Result $flows); Agents = (New-Result $agents); Sites = (New-Result @()); Connectors = $catalogResult }
    }
}
function Read-OutputText {
    param([string]$Dir)
    $texts = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Recurse -File)) {
        if ($f.Extension -in @('.docx', '.pptx')) { $texts[$f.Name] = (Get-OfficeScanText -Path $f.FullName) }
        elseif ($f.Extension -eq '.html') { $texts[$f.Name] = (Convert-HtmlText -Html ([System.IO.File]::ReadAllText($f.FullName)) -Scan) }
        elseif ($f.Extension -in @('.csv', '.json')) { $texts[$f.Name] = [System.IO.File]::ReadAllText($f.FullName) }
    }
    return $texts
}
# the registry itself: with the catalog unread (the read failed, or it returned nothing) every connector ID on an asset is registered, with its last path segment and the text the page shows
foreach ($case in 'Failed', 'Empty') {
    $t = New-ConnectorTenant 'Failed'
    if ($case -eq 'Empty') { $t.Inv.Connectors = New-Result @() }
    Initialize-ReportState $t
    $script:Redaction.Active = $true
    try {
        Initialize-Redaction
        $shown = @($ccId.Plain, $ccId.Path, (ConvertTo-PolicyText $ccControl 0), $ccControl, 'shared_fabrikam-5forders-5f9d8e7f6a1b', 'shared_sharepointonline', 'shared_sql')
        $open = @($shown | Where-Object { (Protect-Text $_) -notmatch '^Item \d{3}$' })
        Assert-That ($open.Count -eq 0) "Catalog $case, -Redact: every connector ID on an asset should be registered, the text the page shows too (not registered: $($open -join ', '))."
    }
    finally { $script:Redaction.Active = $false }
}
# the catalog read: only a connector that is not in it is registered, so a Microsoft connector keeps its name (this is how it always worked)
Initialize-ReportState (New-ConnectorTenant 'Read')
$script:Redaction.Active = $true
try {
    Initialize-Redaction
    Assert-That ((Protect-Text 'shared_sharepointonline') -eq 'shared_sharepointonline' -and (Protect-Text 'shared_sql') -eq 'shared_sql') 'Catalog read, -Redact: a connector that is in the catalog keeps its ID.'
    $open = @(@($ccId.Plain, $ccId.Path) | Where-Object { (Protect-Text $_) -notmatch '^Item \d{3}$' })
    Assert-That ($open.Count -eq 0) "Catalog read, -Redact: a connector that is not in the catalog is replaced (not replaced: $($open -join ', '))."
    Assert-That ((Protect-Text (ConvertTo-PolicyText $ccControl 0)) -match '^Item \d{3}$') 'Catalog read, -Redact: a custom connector ID is replaced also as the page shows it, without its control character.'
}
finally { $script:Redaction.Active = $false }
# the files, from the whole run
foreach ($mode in 'Failed', 'Read') {
    Initialize-ReportState (New-ConnectorTenant $mode)
    $script:Redaction.Active = $true
    try {
        $dirC = Join-Path $root "redacted-catalog-$($mode.ToLowerInvariant())"
        New-Item -ItemType Directory -Force -Path $dirC | Out-Null
        [void](Write-Report -Dir $dirC -Started (Get-Date))
        $texts = Read-OutputText $dirC
        foreach ($n in $csvNames) { Assert-That ($texts.ContainsKey($n)) "Catalog $mode, redacted: $n should be written." }
        Assert-That ($texts.ContainsKey('report.html') -and $texts.ContainsKey('report.docx') -and $texts.ContainsKey('report.pptx')) "Catalog $mode, redacted: the report, the Word report and the deck should be written."
        foreach ($name in @($texts.Keys | Sort-Object)) {
            $found = @($ccNeedle | Where-Object { $texts[$name].IndexOf($_, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 })
            Assert-That ($found.Count -eq 0) "Catalog $mode, redacted $name`: no custom connector name or ID may appear (found $($found -join ', '))."
            $found = @($ccControlNeedle | Where-Object { $texts[$name].IndexOf($_, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 })
            Assert-That ($found.Count -eq 0) "Catalog $mode, redacted $name`: no custom connector ID with a control character may appear (found $($found -join ', '))."
        }
        $cuRows = @(Import-Csv -LiteralPath (Join-Path $dirC 'connector-usage.csv'))
        Assert-That ($cuRows.Count -eq 5) "Catalog $mode, redacted connector-usage.csv: 5 connectors expected (found $($cuRows.Count))."
        $ar = @(Import-Csv -LiteralPath (Join-Path $dirC 'asset-register.csv'))
        Assert-That ($ar.Count -eq 4 -and @($ar | Where-Object { $_.Connectors -notmatch '^\d+$' }).Count -eq 0) "Catalog $mode, redacted asset-register.csv: every asset should give its number of connectors."
        $check = Test-RedactionOutput -Dir $dirC
        Assert-That ($check.Count -eq 0) "Catalog $mode, redacted: the check after writing should find nothing (found $($check.Count) in $(@($check.Survivors | ForEach-Object { $_.File }) -join ', '))."
        # the check after writing only knows what was registered: a custom connector ID written into a file must be found
        $plantedC = Join-Path $dirC 'planted.csv'
        [System.IO.File]::WriteAllText($plantedC, "`"x`",`"$($ccId.Plain)`"`r`n", (New-Object System.Text.UTF8Encoding($true)))
        $check2 = Test-RedactionOutput -Dir $dirC
        Assert-That ($check2.Count -gt 0 -and (@($check2.Survivors | ForEach-Object { $_.File }) -contains 'planted.csv')) "Catalog $mode, redacted: the check after writing should know a custom connector ID, so it finds one in a file."
        Remove-Item -LiteralPath $plantedC -Force
        if ($mode -eq 'Failed') {
            Assert-That (@($cuRows | Where-Object { $_.Connector -notmatch '^Item \d{3}$' -or $_.ConnectorId -notmatch '^Item \d{3}$' }).Count -eq 0) 'Catalog failed, redacted connector-usage.csv: every connector is shown by a pseudonym, because without the catalog none can be told from a custom one.'
            Assert-That (@($cuRows | Where-Object { $_.Tier -ne 'Not read' }).Count -eq 0) 'Catalog failed, redacted connector-usage.csv: the tier of every connector is Not read.'
            Assert-That ($texts['report.html'] -match 'every connector is shown by a pseudonym' -and $texts['report.docx'] -match 'every connector is shown by a pseudonym') 'Catalog failed, redacted: the page and the Word report say why every connector is a pseudonym.'
        }
        else {
            $sp = @($cuRows | Where-Object { $_.ConnectorId -eq 'shared_sharepointonline' })
            Assert-That ($sp.Count -eq 1 -and $sp[0].Connector -eq 'SharePoint' -and $sp[0].Tier -eq 'Standard' -and $sp[0].Publisher -eq 'Microsoft') 'Catalog read, redacted connector-usage.csv: a connector in the catalog keeps its name, tier and publisher.'
            Assert-That (@($cuRows | Where-Object { $_.Tier -eq 'Custom' }).Count -eq 3 -and @($cuRows | Where-Object { $_.Tier -eq 'Custom' -and $_.Connector -match '^Item \d{3}$' -and $_.ConnectorId -match '^Item \d{3}$' }).Count -ge 2) 'Catalog read, redacted connector-usage.csv: the connectors that are not in the catalog are counted as custom and are pseudonyms.'
            Assert-That (@($cuRows | Where-Object { $_.Tier -eq 'Custom' -and $_.Connector -match '^Item \d{3}$' -and $_.ConnectorId -match '^Item \d{3}$' }).Count -eq 3) 'Catalog read, redacted connector-usage.csv: all 3 custom connectors, also the one with a control character in its ID, are pseudonyms.'
            Assert-That ($texts['report.html'] -notmatch 'every connector is shown by a pseudonym' -and $texts['report.html'] -match 'connectors in the catalog') 'Catalog read, redacted: the page does not say that every connector is a pseudonym.'
            Assert-That ($texts['report.html'] -match 'SharePoint' -and $texts['report.docx'] -match 'SharePoint' -and $texts['report.pptx'] -match 'SharePoint') 'Catalog read, redacted: the page, the Word report and the deck still show a Microsoft connector by name.'
        }
    }
    finally { $script:Redaction.Active = $false }
}

# ---- 8: one of each: a count of 1 reads right in every output
# A count of 1 takes the singular noun and the singular verb ("1 asset has", "1 connector is in use"), a pair of brackets is never empty, and the plural is written as before.
function Get-PlainText {
    param([string]$Markup)
    return (([System.Net.WebUtility]::HtmlDecode(([regex]::Replace($Markup, '<[^>]*>', ' ')))) -replace '\s+', ' ').Trim()
}
$sE1 = 'e5555555-0000-0000-0000-000000000001'; $sU1 = 'a5555555-0000-0000-0000-000000000001'
function New-SingularTenant {
    $envs = @{}
    $e = New-Env $sE1 'Lone Environment' 'Production'
    $envs[$e.Id] = $e
    $apps = @((New-Asset 'one-app' 'microsoft.powerapps/canvasapps' @{ displayName = 'Lone App'; environmentId = $sE1; ownerId = $sU1; isQuarantined = $true; lastModifiedAt = '2026-12-01T10:00:00Z'; powerPlatformConnectors = (New-Conn @('shared_sharepointonline')) }))
    $owners = New-Owners -Ran $true -Names @{ $sU1 = 'Lone Maker' } -Upns @{ $sU1 = 'lone.maker@tenantcorp.test' } -Checked @{}
    [pscustomobject]@{
        Envs = $envs; Owners = $owners; Policy = $null
        Inv = @{ Apps = (New-Result $apps); Flows = (New-Result @()); Agents = (New-Result @()); Sites = (New-Result @()); Connectors = (New-Catalog @(, @('shared_sharepointonline', 'SharePoint', 'Microsoft', 'Standard', $false, 'Production'))) }
    }
}
$badCount = '(?<![\w.,/-])1 (?:assets|makers|connectors|environments|rows|agents|apps|flows|sites|Power Pages sites|users|groups|days|owners|policies)\b'
$badVerb = '\b1 (?:asset|maker|connector|environment|agent or app|app|flow|site|row|owner) (?:have|are|were|show|report)\b'
Initialize-ReportState (New-SingularTenant)
$script:AppReach = [pscustomobject]@{ Rows = @([pscustomobject]@{ App = 'Lone App'; AppId = 'one-app'; SharedUsers = 1; SharedGroups = 0 }); Environments = 1; Failed = 0 }
$dirS = Join-Path $root 'singular'
New-Item -ItemType Directory -Force -Path $dirS | Out-Null
$htmlS = [System.IO.File]::ReadAllText((Write-Report -Dir $dirS -Started (Get-Date)))
$modelS = Get-EstateModel
Assert-That ($modelS.Assets.Total -eq 1 -and $modelS.Makers.Total -eq 1 -and $modelS.Connectors.Total -eq 1 -and $modelS.Environments.Total -eq 1 -and $modelS.Assets.Flagged -eq 1) 'One of each: the tenant has 1 environment, 1 asset, 1 maker, 1 connector and 1 flagged asset.'
$pageS = Get-PlainText ([regex]::Match($htmlS, "(?s)<section class='panel' id='estate'>(.*?)</section><nav").Groups[1].Value)
$wordS = Get-PlainText (Get-DocxEstate @{ Estate = $modelS })
$pptS = [regex]::Match((Get-OfficeXml (Join-Path $dirS 'report.pptx')), 'The inventory returned[^<]*').Value
foreach ($pair in @(@('page', $pageS), @('Word section', $wordS), @('deck notes', $pptS))) {
    Assert-That ($pair[1].Length -gt 100) "One of each: the text of the $($pair[0]) should be found."
    Assert-That ($pair[1] -notmatch $badCount) "One of each: the $($pair[0]) writes a count of 1 with a plural noun ('$([regex]::Match($pair[1], $badCount).Value)')."
    Assert-That ($pair[1] -notmatch $badVerb) "One of each: the $($pair[0]) writes a count of 1 with a plural verb ('$([regex]::Match($pair[1], $badVerb).Value)')."
    Assert-That ($pair[1] -notmatch '\(\)') "One of each: the $($pair[0]) has an empty pair of brackets."
}
Assert-That ($pageS -match 'The only maker is listed here and in makers\.csv\.' -and $pageS -match 'The only asset is listed here and in asset-register\.csv' -and $pageS -match 'The only connector is listed here and in connector-usage\.csv\.') 'One of each: the page says that the only maker, asset and connector is listed.'
Assert-That ($pageS -match '1 asset has at least one flag\.' -and $wordS -match '1 asset has at least one flag\.') 'One of each: the page and the Word section say "1 asset has at least one flag".'
Assert-That ($pageS -match '1 connector in the catalog' -and $wordS -match '1 connector in the catalog') 'One of each: the connector catalog line says "1 connector in the catalog".'
Assert-That ($pageS -match '0 of 1 maker has a known status' -and $wordS -match '0 of 1 maker has a known status') 'One of each: the owner line says "0 of 1 maker has a known status".'
Assert-That ($pageS -match '1 of 1 agent or app reports it' -and $wordS -match '1 of 1 agent or app reports it') 'One of each: the sharing line says "1 of 1 agent or app reports it".'
Assert-That ($wordS -match 'Every maker is in makers\.csv \(1 row\)\.' -and $wordS -match 'Every connector is in connector-usage\.csv \(1 row\)\.') 'One of each: the Word section says "(1 row)".'
Assert-That ($pptS -eq 'The inventory returned 1 asset (apps, flows, agents and Power Pages sites), owned by 1 maker, across 1 environment. 1 connector is in use.') "One of each: the notes of the slide should read in the singular (found '$pptS')."
Assert-That ($htmlS -match "class='regcount'[^>]*>1 maker<" -and $htmlS -match "class='regcount'[^>]*>1 asset<" -and $htmlS -match "class='regcount'[^>]*>1 connector<") 'One of each: the count above each register says 1 maker, 1 asset and 1 connector.'
# the plural is written as before, with the noun and the thousands separator
$flaggedText = if ($model.Assets.Flagged -eq 1) { '1 asset has at least one flag.' } else { "$(Format-EstateNumber $model.Assets.Flagged) assets have at least one flag." }
Assert-That ($page.Contains($flaggedText)) "The page should say '$flaggedText'."
Assert-That ($page -match 'All 7 assets are listed here and in asset-register\.csv' -and $page -match 'All 2 makers are listed here and in makers\.csv\.' -and $page -match 'All 2 connectors are listed here and in connector-usage\.csv\.') 'The plural is written as before: All 7 assets, All 2 makers, All 2 connectors.'
# a stale limit of 1 day (-StaleDays 1) reads in the singular too
$staleHtml = Get-PlainText (Get-HtmlEstate @{ Estate = (ConvertTo-EstateModel -Inventory (New-BaseInventory) -EnvMap (New-BaseEnvMap) -Owners (New-BaseOwners) -PolicyModel $null -Usage @{} -AgentCredits @{} -AppReach $null -StaleAfter 1 -Today $today); EnvProfile = @(); Policies = $null })
Assert-That ($staleHtml -match 'older than 1 day\b' -and $staleHtml -match 'more than 1 day ago' -and $staleHtml -notmatch $badCount) 'With -StaleDays 1 the page says "older than 1 day".'

# ---- 9: a large tenant
$rand = New-Object System.Random(11)
$assetCount = if ($Full) { 100000 } else { 5000 }
$envCount = if ($Full) { 200 } else { 50 }
$makerCount = if ($Full) { 4000 } else { 400 }
$bigEnv = @{}
for ($i = 1; $i -le $envCount; $i++) { $e = New-Env ('b0000000-0000-0000-0000-{0:D12}' -f $i) "Environment $i" @('Production', 'Sandbox', 'Developer', 'Trial')[$i % 4] ($i % 3 -ne 0); $bigEnv[$e.Id] = $e }
$connIds = @(1..60 | ForEach-Object { 'shared_c{0:D3}' -f $_ })
$bigCatalog = New-Catalog @($connIds | ForEach-Object { , @($_, "Connector $_", 'Microsoft', $(if ($_ -match '[05]$') { 'Premium' } else { 'Standard' }), ($_ -match '9$'), 'Production') })
$bigPeople = @{}
$bigUp = @{}
for ($i = 1; $i -le $makerCount; $i++) { $id = 'c0000000-0000-0000-0000-{0:D12}' -f $i; $bigPeople[$id] = "Maker $i"; $bigUp[$id] = "maker$i@contoso.example" }
$bigIds = @($bigPeople.Keys)
$bigApps = New-Object System.Collections.ArrayList; $bigFlows = New-Object System.Collections.ArrayList; $bigAgents = New-Object System.Collections.ArrayList
$envIds = @($bigEnv.Keys)
for ($i = 1; $i -le $assetCount; $i++) {
    $conn = New-Conn @(1..$rand.Next(0, 4) | ForEach-Object { $connIds[$rand.Next($connIds.Count)] })
    $props = @{ displayName = "Asset $i"; environmentId = $envIds[$rand.Next($envIds.Count)]; ownerId = $bigIds[$rand.Next($bigIds.Count)]; createdAt = '2024-05-06T07:08:09Z'; lastModifiedAt = (Get-Date '2022-01-01').AddDays($rand.Next(0, 1800)).ToString('yyyy-MM-dd"T"10:00:00"Z"'); powerPlatformConnectors = $conn }
    if ($i % 10 -eq 0) { $props.Remove('powerPlatformConnectors'); [void]$bigAgents.Add((New-Asset ('big-ag-' + $i) 'microsoft.copilotstudio/agents' $props)) }
    elseif ($i % 2 -eq 0) { [void]$bigFlows.Add((New-Asset ('big-flow-' + $i) 'microsoft.powerautomate/cloudflows' $props)) }
    else { [void]$bigApps.Add((New-Asset ('big-app-' + $i) 'microsoft.powerapps/canvasapps' $props)) }
}
$bigInv = @{ Apps = (New-Result $bigApps); Flows = (New-Result $bigFlows); Agents = (New-Result $bigAgents); Sites = (New-Result @()); Connectors = $bigCatalog }
$bigOwners = New-Owners -Ran $true -Names $bigPeople -Upns $bigUp -Checked @{}
foreach ($k in $bigIds) { $bigOwners.Checked[$k] = $true }
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$bigModel = ConvertTo-EstateModel -Inventory $bigInv -EnvMap $bigEnv -Owners $bigOwners -PolicyModel $null -Usage @{} -AgentCredits @{} -AppReach $null -Today $today
$tModel = $sw.Elapsed.TotalSeconds
Assert-That ($bigModel.Assets.Total -eq $assetCount -and $bigModel.Makers.Total -le $makerCount -and $bigModel.Makers.Total -gt ($makerCount * 0.9) -and $bigModel.Connectors.Total -le 60 -and $bigModel.Environments.Total -eq $envCount) "Large tenant: counts expected ($assetCount assets; found $($bigModel.Assets.Total), $($bigModel.Makers.Total) makers, $($bigModel.Connectors.Total) connectors)."
Assert-That ($tModel -lt $(if ($Full) { 600 } else { 60 })) "Large tenant: the model should build in a reasonable time (took $([int]$tModel) s)."
$sw.Restart()
$bigHtml = Get-HtmlEstate @{ Estate = $bigModel; EnvProfile = @(); Policies = $null }
$tHtml = $sw.Elapsed.TotalSeconds
$sizeMb = [Math]::Round($bigHtml.Length / 1MB, 2)
Assert-That ($bigHtml.Length -lt 3MB -and $tHtml -lt 30) "Large tenant: the page should be small and quick (it is $sizeMb MB and took $([int]$tHtml) s)."
Assert-That (([regex]::Matches($bigHtml, "<tr( class='xrow')?><td")).Count -ge 600 -and $bigHtml -match "data-limit='100'" -and $bigHtml -match 'This page lists the first 500 of') 'Large tenant: the page lists 500 assets, shows 100 and says how many there are.'
$sw.Restart()
$bigDocx = Get-DocxEstate @{ Estate = $bigModel }
$bigDocxFiles = $sw.Elapsed.TotalSeconds
Assert-That ($bigDocx.Length -gt 2000 -and $bigDocxFiles -lt 30) 'Large tenant: the Word section should build quickly and hold only the top rows.'
$bigDir = Join-Path $root 'big'
New-Item -ItemType Directory -Force -Path $bigDir | Out-Null
$sw.Restart()
$written = Export-EstateFile -Dir $bigDir -Model $bigModel
$tFiles = $sw.Elapsed.TotalSeconds
Assert-That (@($written).Count -eq 3 -and (@(Get-Content -LiteralPath (Join-Path $bigDir 'asset-register.csv')).Count -eq ($assetCount + 1))) 'Large tenant: asset-register.csv should have every asset and a header.'
# a 100,000-row file is written line by line
$rows = New-Object 'System.Collections.Generic.List[string[]]'
$template = $bigModel.Assets.Rows
for ($i = 0; $i -lt 100000; $i++) { $row = [string[]]($template[$i % $template.Count].Clone()); $row[15] = 'id-' + $i; [void]$rows.Add($row) }
$hugePath = Join-Path $bigDir 'huge.csv'
$sw.Restart()
Write-EstateCsv -Path $hugePath -Columns $script:EstateAssetColumn -Rows $rows -FreeText @('Name', 'Environment', 'Owner', 'CreatedBy', 'LastModifiedBy', 'AssetId', 'OwnerId', 'EnvironmentId') -NotRead @('Created', 'CreatedBy', 'LastChange', 'LastModifiedBy', 'SharedWith', 'Connectors') -Plain @('Type', 'Subtype', 'OwnerStatus', 'Created', 'LastChange', 'LastChangeBasis', 'SharedWith', 'Connectors', 'Flags')
$tHuge = $sw.Elapsed.TotalSeconds
$hugeInfo = Get-Item -LiteralPath $hugePath
$hugeLines = 0
foreach ($ln in [System.IO.File]::ReadLines($hugePath)) { $hugeLines++ }
Assert-That ($hugeLines -eq 100001 -and $hugeInfo.Length -gt 10MB) "A 100,000-row CSV file should have 100,001 lines (found $hugeLines)."
Assert-That ($tHuge -lt 120) "A 100,000-row CSV file should be written in under 120 seconds (took $([int]$tHuge) s)."
$writerSource = (Get-Command Write-EstateCsv).ScriptBlock.Ast.Extent.Text
Assert-That ($writerSource -match 'StreamWriter' -and $writerSource -notmatch 'WriteAllText|WriteAllLines|ConvertTo-Csv|Export-Csv') 'The CSV writer should stream: a StreamWriter, never the whole file in one string.'
Write-Host ("  Large tenant ({0} assets, {1} makers): model {2:N1} s, page {3:N1} s ({4} MB), the three files {5:N1} s; 100,000-row CSV {6:N1} s ({7} MB)." -f $assetCount, $bigModel.Makers.Total, $tModel, $tHtml, $sizeMb, $tFiles, $tHuge, [Math]::Round($hugeInfo.Length / 1MB, 1))

if (-not $KeepReportPath) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
if ($failures.Count -gt 0) {
    Write-Host "FAILED: $($failures.Count) of $checks check(s)." -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}
Write-Host "OK: $checks check(s) passed." -ForegroundColor Green
