<#
.SYNOPSIS
    Checks the Data policies page, its CSV files and its Word and PowerPoint sections against made-up tenants.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every web call from a mock and checks that:
      1. the model derives where each policy applies: tenant-wide, all except a list, selected and single-environment data policies, advanced connector policies (ACP)
         assigned to an environment group or to one environment, the group taking precedence, environments with no policy, connectors that policies treat differently,
         and the documented rule that Blocked in any applicable policy blocks the connector;
      2. nothing is claimed that was not read: data policies not read, ACP 403 or 404, assignments not read, no policies at all, a scope that cannot be interpreted;
      3. collecting the ACP data uses the existing API host and token, one optional read each, never retries a server error and adds no finding;
      4. hostile text (script tags, event handlers, entities, quotes, formulas, control characters, emoji, very long values, URL patterns) is encoded or neutralized in
         report.html, the CSV files, report.docx and report.pptx, and the page keeps its Content-Security-Policy hashes and its two inline scripts;
      5. the HTML page works without JavaScript (real tables and open details), every in-page link points at an element, and the page script builds no HTML from data;
      6. -Redact leaves no real policy, environment, group, connector, person or URL pattern in any file, and the post-write redaction check passes;
      7. the numbers agree across the page, the CSV files, the Word report and the PowerPoint deck;
      8. a large tenant (hundreds of environments, dozens of policies, 1,500 connectors) is built in a reasonable time and size.
    It exits with code 1 when anything is wrong. It runs in CI.

.PARAMETER Full
    Builds the large tenant at its full size (500 environments, 36 policies, 1,500 connectors). Without it the large tenant has 300 environments and 24 policies, which keeps CI fast.

.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-DataPolicyPage.ps1
#>
#requires -Version 7.0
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

# ---- the network: the first route whose pattern matches the address answers; everything else answers with an empty list
if (-not ('FakeHttpException' -as [type])) {
    Add-Type -TypeDefinition @'
public class FakeHttpResponse { public int StatusCode; }
public class FakeHttpException : System.Exception {
    public FakeHttpResponse Response;
    public FakeHttpException(int code) : base("HTTP " + code) { Response = new FakeHttpResponse(); Response.StatusCode = code; }
}
'@
}
$script:Routes = New-Object System.Collections.ArrayList
$script:Requests = New-Object System.Collections.ArrayList
function Set-Route {
    param([string]$Match, $Body, [int]$Status = 200)
    $script:Routes.Insert(0, [pscustomobject]@{ Match = $Match; Body = $Body; Status = $Status })
}
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    [void]$script:Requests.Add([pscustomobject]@{ Uri = $Uri; Authorization = [string]$Headers['Authorization'] })
    foreach ($r in $script:Routes) {
        if ($Uri -notmatch $r.Match) { continue }
        if ($r.Status -ne 200) { throw (New-Object FakeHttpException($r.Status)) }
        $json = if ($r.Body -is [string]) { $r.Body } else { ConvertTo-Json -InputObject $r.Body -Depth 20 -Compress }
        return [pscustomobject]@{ StatusCode = 200; Content = $json }
    }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

# ---- builders for made-up policies
function New-Env {
    param([string]$Id, [string]$Name, [string]$Type, [bool]$Managed = $false, [string]$GroupId = '', [string]$Group = '')
    [pscustomobject]@{
        Id = $Id; Name = $Name; Type = $Type; IsManaged = $Managed; GroupId = $GroupId; Group = $Group; CreatedById = ''; CreatedAt = '2025-01-01'; Url = ''; DataverseId = ''; SecurityGroupId = ''
        Apps = 1; Flows = 1; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates'
    }
}
function New-Cls {
    param([string]$Class, [string[]]$Ids)
    [pscustomobject]@{ classification = $Class; connectors = @($Ids | ForEach-Object { [pscustomobject]@{ id = "/providers/Microsoft.PowerApps/apis/$_"; name = $_; type = 'x' } }) }
}
function New-DpRaw {
    param([string]$Name, [string]$Scope, [string[]]$EnvIds = @(), [string]$Default = 'General', $Groups = @(), $Extra = @{})
    $props = [ordered]@{
        displayName = $Name; environmentType = $Scope; defaultConnectorsClassification = $Default
        environments = @($EnvIds | ForEach-Object { [pscustomobject]@{ name = $_ } }); connectorGroups = @($Groups)
    }
    foreach ($k in $Extra.Keys) { $props[$k] = $Extra[$k] }
    [pscustomobject]@{ name = ('pol-' + ($Name -replace '\W', '').ToLower()); properties = [pscustomobject]$props }
}
function New-AcpRaw {
    param([string]$Id, [string]$Name, [object[]]$Allowed, [string]$RuleSet = 'ConnectorManagement')
    [pscustomobject]@{ id = $Id; name = $Name; lastModified = '2026-02-02T00:00:00Z'; ruleSets = @([pscustomobject]@{ id = $RuleSet; version = '1.0'; inputs = [pscustomobject]@{ AllowedConnectorList = @($Allowed) } }) }
}
function New-Allowed {
    param([string]$Connector, [string]$Mode = 'AllAllowed', [string[]]$Actions = @())
    $o = [ordered]@{ AllowedConnector = "/providers/Microsoft.PowerApps/apis/$Connector"; AllowedActionsMode = $Mode; AllowedConnectionTypesMode = 'AllAllowed' }
    if ($Actions.Count -gt 0) { $o.AllowedActions = $Actions }
    [pscustomobject]$o
}
function New-Assignment { param([string]$Policy, [string]$Resource, [string]$Type) [pscustomobject]@{ policyId = $Policy; resourceId = $Resource; resourceType = $Type; ruleSetCount = 1 } }
function New-Catalog {
    param([string[]]$Keys)
    $c = @{}
    foreach ($k in $Keys) { $c[$k] = [pscustomobject]@{ ConnectorId = $k; Publisher = 'Microsoft'; Tier = 'Standard'; Deprecated = $false; Name = $k } }
    return $c
}
function Get-EnvRow { param($Model, [string]$Name) @($Model.Environments | Where-Object { $_.Name -eq $Name })[0] }
function Get-SetFor { param($Model, [string]$EnvName) @($Model.Sets | Where-Object { $_.N -eq (Get-EnvRow $Model $EnvName).Set })[0] }

# ---- 1: where each policy applies
$g1 = '11111111-1111-1111-1111-111111111111'
$g2 = '22222222-2222-2222-2222-222222222222'
$ids = @{ e1 = 'default-aaaaaaaa-0000-0000-0000-000000000001'; e2 = 'e0000000-0000-0000-0000-000000000002'; e3 = 'e0000000-0000-0000-0000-000000000003'; e4 = 'e0000000-0000-0000-0000-000000000004'; e5 = 'e0000000-0000-0000-0000-000000000005'; e6 = 'e0000000-0000-0000-0000-000000000006' }
function New-EnvMap {
    $m = @{}
    foreach ($e in @(
            (New-Env $ids.e1 'Default env' 'Default'), (New-Env $ids.e2 'Prod env' 'Production' $true $g1 'Prod zone'), (New-Env $ids.e3 'Sandbox env' 'Sandbox' $true $g1 'Prod zone'),
            (New-Env $ids.e4 'Dev env' 'Developer'), (New-Env $ids.e5 'Teams env' 'Teams'), (New-Env $ids.e6 'Care env' 'Production' $true $g2 'Care zone'))) { $m[$e.Id] = $e }
    return $m
}
$catalog = New-Catalog @('shared_sharepointonline', 'shared_gmail', 'shared_dropbox', 'shared_http')
$dps = @(
    (New-DpRaw 'Baseline' 'ExceptEnvironments' @($ids.e4, $ids.e5) 'General' @((New-Cls 'Confidential' @('shared_sharepointonline')), (New-Cls 'Blocked' @('shared_dropbox', 'shared_custom_x')), (New-Cls 'General' @('shared_gmail'))))
    (New-DpRaw 'Default lockdown' 'OnlyEnvironments' @('Default-AAAAAAAA-0000-0000-0000-000000000001') 'Blocked' @((New-Cls 'Confidential' @('shared_sharepointonline')), (New-Cls 'Confidential' @('shared_gmail'))))
    (New-DpRaw 'Care only' 'SingleEnvironment' @($ids.e6) 'General' @((New-Cls 'Blocked' @('shared_gmail'))) @{
            customConnectorUrlPatternsDefinition = @([pscustomobject]@{ rules = @([pscustomobject]@{ order = 1; customConnectorRuleClassification = 'Confidential'; pattern = 'https://api.example.com/*' }, [pscustomobject]@{ order = 2; customConnectorRuleClassification = 'Ignore'; pattern = '*' }) })
            connectorConfigurations = [pscustomobject]@{
                endpointConfigurations = @([pscustomobject]@{ connectorId = '/providers/Microsoft.PowerApps/apis/shared_http'; endpointRules = @([pscustomobject]@{ order = 1; endpoint = 'https://ok.example/*'; behavior = 'Allow' }, [pscustomobject]@{ order = 2; endpoint = '*'; behavior = 'Deny' }) })
                connectorActionConfigurations = @([pscustomobject]@{ connectorId = '/providers/Microsoft.PowerApps/apis/shared_sharepointonline'; actionRules = @([pscustomobject]@{ actionId = 'DeleteFile'; behavior = 'Block' }); defaultConnectorActionRuleBehavior = 'Allow' })
            }
        })
)
$acps = @(
    (New-AcpRaw 'acp-1' 'Zone ACP' @((New-Allowed 'shared_sharepointonline' 'SomeAllowed' @('GetItem', 'CreateItem')), (New-Allowed 'shared_dropbox')))
    (New-AcpRaw 'acp-2' 'Care ACP' @((New-Allowed 'shared_sharepointonline')))
    (New-AcpRaw 'acp-3' 'Idle ACP' @((New-Allowed 'shared_sharepointonline')))
    (New-AcpRaw 'rbp-9' 'Sharing rules' @() 'Sharing')
    (New-AcpRaw 'acp-4' 'Direct on prod' @((New-Allowed 'shared_gmail')))
)
$assign = @(
    (New-Assignment 'acp-1' $g1 'EnvironmentGroup'), (New-Assignment 'acp-2' $ids.e6 'Environment'), (New-Assignment 'rbp-9' $g2 'EnvironmentGroup'), (New-Assignment 'acp-4' $ids.e2 'Environment'), (New-Assignment 'acp-1' $ids.e5 'Environment')
)
$m = ConvertTo-PolicyModel -ClassicRows $dps -AcpRows $acps -AssignmentRows $assign -EnvMap (New-EnvMap) -Catalog $catalog -GroupNames @{ $g1 = 'Prod zone'; $g2 = 'Care zone' }
$s = $m.Summary
Assert-That ($s.DataPolicies -eq 3 -and $s.Acps -eq 4 -and $s.OtherRuleBasedPolicies -eq 1) "Counts: 3 data policies, 4 ACPs and 1 other rule-based policy expected (found $($s.DataPolicies), $($s.Acps), $($s.OtherRuleBasedPolicies))."
Assert-That ($s.TenantWide -eq 1 -and $s.EnvironmentScoped -eq 2) 'One tenant-wide (all except) and two environment-scoped (selected, single) data policies expected.'
$p1 = $m.Policies[0]; $p2 = $m.Policies[1]; $p3 = $m.Policies[2]
Assert-That ($p1.ScopeKind -eq 'Except' -and $p1.AppliesCount -eq 4 -and $p1.ExcludedCount -eq 2) "All-except policy: 4 of 6 environments and 2 excluded expected (found $($p1.AppliesCount), $($p1.ExcludedCount))."
Assert-That ($p2.ScopeKind -eq 'Only' -and $p2.AppliesCount -eq 1 -and $p2.Applies.Contains('aaaaaaaa-0000-0000-0000-000000000001')) 'Selected-environments policy should match the default environment through its Default- id.'
Assert-That ($p3.ScopeKind -eq 'Single' -and $p3.AppliesCount -eq 1) 'Single-environment policy should cover one environment.'
Assert-That ($p1.Default -eq 'Non-business' -and $p2.Default -eq 'Blocked') 'Default groups should read Non-business and Blocked (General is Non-business).'
Assert-That ($p1.Classes['Business'] -eq 1 -and $p1.Classes['Blocked'] -eq 2 -and $p1.Classes['Non-business'] -eq 1) 'Connector counts per group should follow the policy (Confidential is Business).'
Assert-That (@($p3.Patterns).Count -eq 2 -and $p3.Patterns[1].Class -eq 'Ignore' -and $p3.PatternsRead) 'Custom connector URL patterns should be read in order with Ignore kept.'
Assert-That (@($p3.Endpoints).Count -eq 2 -and $p3.Endpoints[1].Behavior -eq 'Deny' -and @($p3.Actions).Count -eq 1 -and $p3.Actions[0].Behavior -eq 'Block' -and $p3.ConfigsRead) 'Endpoint and action rules should be read from the connector configurations.'
Assert-That (-not $p1.ConfigsRead -and -not $p1.PatternsRead) 'A policy whose data has no rules should say the rules were not returned, not that there are none.'
# ACP: the group wins over a direct assignment, an environment can have its own ACP, and unassigned ACPs cover nothing
$prod = Get-EnvRow $m 'Prod env'
Assert-That ($prod.Acp.Label -eq 'A1' -and $prod.AcpSource -eq 'Environment group' -and $prod.AcpAlso -match 'A4') 'A rule published on an environment group should take precedence over a direct assignment, and say so.'
$care = Get-EnvRow $m 'Care env'
Assert-That ($care.Acp.Label -eq 'A2' -and $care.AcpSource -eq 'This environment') 'An ACP assigned to one environment should apply to it.'
Assert-That ((Get-EnvRow $m 'Sandbox env').Acp.Label -eq 'A1') 'Every member of the environment group should get the group ACP.'
Assert-That ($m.Acps[2].AppliesCount -eq 0 -and $m.Acps[2].Assignments.Count -eq 0 -and @($m.Callouts | Where-Object { $_.Text -match 'A3 Idle ACP is not assigned' }).Count -eq 1) 'An unassigned ACP should cover nothing and be called out.'
Assert-That ($m.Acps[0].AllowedCount -eq 2 -and $m.Acps[0].SomeCount -eq 1 -and @($m.Acps[0].Allowed[0].Actions).Count -eq 2) 'ACP allowlist: 2 connectors, one limited to 2 actions.'
Assert-That ((Get-EnvRow $m 'Teams env').Acp.Label -eq 'A1' -and (Get-EnvRow $m 'Teams env').StatusKind -eq 'acp') 'An environment covered only by an ACP should read ACP only.'
# status
Assert-That ((Get-EnvRow $m 'Dev env').StatusKind -eq 'none' -and (Get-EnvRow $m 'Dev env').Status -eq 'No policy') 'An environment that no policy covers should read No policy.'
Assert-That ((Get-EnvRow $m 'Default env').Status -eq 'Data policy' -and @((Get-EnvRow $m 'Default env').DataPolicies).Count -eq 2) 'The default environment gets the baseline and the lockdown.'
Assert-That ($prod.Status -eq 'Data policy and ACP' -and $prod.Mode -match 'mixed mode') 'An environment with both should read Data policy and ACP in mixed mode.'
Assert-That ($s.NoPolicy -eq 1 -and $s.Covered -eq 5 -and $s.WithAcp -eq 4) "1 environment without a policy, 5 covered and 4 with an ACP expected (found $($s.NoPolicy), $($s.Covered), $($s.WithAcp))."
# documented combination: Blocked in any applicable policy blocks; an allow does not override a block
$def = Get-SetFor $m 'Default env'
$gmail = @($def.Connectors | Where-Object { $_.ConnectorId -eq 'shared_gmail' })[0]
Assert-That ($gmail.Effective -eq 'Allowed' -and $gmail.Conflict -eq $true) 'Gmail is Non-business in one policy and Business in another on the default environment: allowed, grouped per policy, and flagged as treated differently.'
$careSet = Get-SetFor $m 'Care env'
$gm2 = @($careSet.Connectors | Where-Object { $_.ConnectorId -eq 'shared_gmail' })[0]
Assert-That ($gm2.Effective -eq 'Blocked' -and $gm2.Detail -match 'P3 blocks it' -and $gm2.Conflict) 'A connector that one policy blocks should be Blocked even when another policy lists it as Non-business.'
$prodSet = Get-SetFor $m 'Prod env'
$dbx = @($prodSet.Connectors | Where-Object { $_.ConnectorId -eq 'shared_dropbox' })[0]
Assert-That ($dbx.Effective -eq 'Blocked' -and $dbx.Detail -match 'P1 blocks it' -and $dbx.Detail -match 'A1 allows it') 'ACP allows Dropbox but the data policy blocks it: blocked, and the page says why.'
$gmProd = @($prodSet.Connectors | Where-Object { $_.ConnectorId -eq 'shared_gmail' })[0]
Assert-That ($gmProd.Effective -eq 'Blocked' -and $gmProd.Detail -match 'A1 does not allow it') 'A catalog connector that the ACP does not allow should be blocked by the ACP (default-deny).'
$custom = @($prodSet.Connectors | Where-Object { $_.ConnectorId -eq 'shared_custom_x' })[0]
Assert-That ($custom -and $custom.Detail -notmatch 'does not allow') 'A connector that is not in the catalog (custom) should not be blocked by ACP default-deny.'
$gc = @($m.Connectors | Where-Object { $_.Key -eq 'shared_gmail' })[0]
Assert-That ($gc.Differs -eq 'Blocked vs allowed' -and $gc.ConflictEnvs -ge 1) 'The connector view should flag connectors that policies classify differently and count the environments where they apply together.'
# "Treated differently" has one definition. The summary count (the page tile), the connector view (its column, its data-d flag and its filter) and the Word report all read the same Differs value.
$differing = @($m.Connectors | Where-Object { $_.Differs })
Assert-That ($differing.Count -ge 1 -and $s.Conflicts -eq $differing.Count) "The summary count of connectors that policies treat differently ($($s.Conflicts)) should be the number of connectors the connector view flags ($($differing.Count))."
Assert-That (@($differing | Where-Object { $_.ConflictEnvs -lt 1 }).Count -eq 0) 'A connector is treated differently only where the policies apply to the same environments, so every flagged connector has at least one such environment.'
Assert-That (@($m.Sets | ForEach-Object { @($_.Connectors) } | Where-Object { $_.Conflict } | Select-Object -ExpandProperty ConnectorId -Unique).Count -eq $differing.Count) 'The connectors with a conflict in a policy set should be exactly the connectors flagged as treated differently.'
Assert-That (@($m.Sets | Measure-Object -Property Count -Sum).Sum -eq 6) 'Every environment should be in exactly one policy set.'

# ---- 2: nothing is claimed that was not read
$mc = ConvertTo-PolicyModel -ClassicRows @() -ClassicState 'NotRead' -ClassicNote 'Data policies could not be read (HTTP 403).' -AcpRows @() -AssignmentRows @() -EnvMap (New-EnvMap) -Catalog $catalog
Assert-That (@($mc.Environments | Where-Object { $_.StatusKind -eq 'none' }).Count -eq 0 -and @($mc.Environments | Where-Object { $_.StatusKind -eq 'unknown' }).Count -eq 6) 'With data policies not read, no environment may be called No policy.'
Assert-That (@($mc.Callouts | Where-Object { $_.Tone -eq 'Warning' -and $_.Text -match '403' }).Count -eq 1) 'The page should say that data policies could not be read.'
$ma = ConvertTo-PolicyModel -ClassicRows $dps -AcpRows @() -AssignmentRows @() -AcpState 'NotRead' -AssignState 'NotRead' -AcpNote 'ACP not read (HTTP 404).' -EnvMap (New-EnvMap) -Catalog $catalog
Assert-That (@($ma.Environments | Where-Object { $_.StatusKind -eq 'none' }).Count -eq 0 -and (Get-EnvRow $ma 'Dev env').StatusKind -eq 'unknown') 'With ACP not read, an environment with no data policy may not be called No policy (an ACP could cover it).'
Assert-That ((Get-EnvRow $ma 'Prod env').Status -eq 'Data policy' -and (Get-EnvRow $ma 'Prod env').Mode -match 'not read') 'With ACP not read, a data policy environment should say that ACP was not read.'
$mg = ConvertTo-PolicyModel -ClassicRows $dps -AcpRows $acps -AssignmentRows @() -AssignState 'NotRead' -EnvMap (New-EnvMap) -Catalog $catalog
Assert-That (@($mg.Callouts | Where-Object { $_.Text -match 'assignments were not read' }).Count -eq 1 -and $mg.Acps.Count -eq 4 -and $mg.Summary.WithAcp -eq 0) 'With assignments not read the ACPs are listed but no environment may be said to have one.'
$mn = ConvertTo-PolicyModel -ClassicRows @() -AcpRows @() -AssignmentRows @() -EnvMap (New-EnvMap) -Catalog $catalog
Assert-That ($mn.Summary.NoPolicy -eq 6 -and @($mn.Callouts | Where-Object { $_.Text -match 'No data policy was returned' }).Count -eq 1) 'With no policies at all every environment has no policy, and the page warns.'
$mu = ConvertTo-PolicyModel -ClassicRows @((New-DpRaw 'Odd' 'SomethingNew' @()), (New-DpRaw 'Empty list' 'OnlyEnvironments' @())) -AcpRows @() -AssignmentRows @() -EnvMap (New-EnvMap) -Catalog $catalog
Assert-That (@($mu.Environments | Where-Object { $_.StatusKind -eq 'unknown' }).Count -eq 6 -and @($mu.Callouts | Where-Object { $_.Text -match 'cannot interpret' }).Count -eq 1) 'A scope the script cannot interpret should make environments not determined, never No policy.'
$me = ConvertTo-PolicyModel -ClassicRows $dps -AcpRows $acps -AssignmentRows $assign -EnvMap @{} -Catalog $catalog
Assert-That ($me.Environments.Count -eq 0 -and $me.Policies.Count -eq 3 -and $me.Sets.Count -eq 0) 'With no environments the policies are still listed.'

# ---- 3: collecting the ACP data
function Initialize-State { $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Routes.Clear(); $script:Requests.Clear(); $script:Inventory = $null; $script:PolicyModel = $null; $script:DataPolicyResult = $null }
function New-Result { param($Rows) [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = @($Rows); Truncated = $false } }
Initialize-State
$script:DataPolicyResult = New-Result $dps
Set-Route 'ruleBasedPolicies/assignments' @{ value = $assign }
Set-Route 'ruleBasedPolicies\?' @{ value = $acps }
$before = $script:Findings.Count
$inv = Get-PolicyInventory -EnvMap (New-EnvMap) -Catalog $catalog
Assert-That ($script:Findings.Count -eq $before) 'Reading the policy inventory must not add a finding.'
Assert-That ($inv.Acps.Count -eq 4 -and $inv.Summary.WithAcp -eq 4 -and $inv.AcpState -eq 'Read' -and $inv.AssignState -eq 'Read') 'The ACP list and its assignments should be read.'
Assert-That (@($script:Requests | Where-Object { $_.Uri -notmatch '^https://api\.powerplatform\.com/governance/ruleBasedPolicies' }).Count -eq 0 -and $script:Requests.Count -eq 2) 'Exactly two calls to the Power Platform API host should be made.'
Assert-That (@($script:Requests | Where-Object { $_.Authorization -ne 'Bearer fake-token' }).Count -eq 0 -and @($script:Requests | Where-Object { $_.Uri -match 'api-version=2024-10-01' }).Count -eq 2) 'The calls should use the existing token and the documented API version.'
Assert-That (@($script:ApiLog | Where-Object { $_.Name -like 'Governance: advanced connector*' }).Count -eq 2) 'Both calls should be in the API log.'
foreach ($case in @(@{ S = 403; Name = '403' }, @{ S = 404; Name = '404' })) {
    Initialize-State
    $script:DataPolicyResult = New-Result $dps
    Set-Route 'ruleBasedPolicies' '{}' $case.S
    $inv = Get-PolicyInventory -EnvMap (New-EnvMap) -Catalog $catalog
    Assert-That ($inv.AcpState -eq 'NotRead' -and $inv.Policies.Count -eq 3 -and @($script:Limitations | Where-Object { $_.Area -eq 'Advanced connector policies' -and $_.Text -match $case.Name }).Count -ge 1) "HTTP $($case.Name) on the ACP read should degrade to a limitation and keep the data policies."
    Assert-That (@($inv.Environments | Where-Object { $_.StatusKind -eq 'none' }).Count -eq 0) "HTTP $($case.Name) on the ACP read: no environment may be called No policy."
}
Initialize-State
$script:DataPolicyResult = New-Result $dps
Set-Route 'ruleBasedPolicies/assignments' '{}' 404
Set-Route 'ruleBasedPolicies\?' @{ value = $acps }
$inv = Get-PolicyInventory -EnvMap (New-EnvMap) -Catalog $catalog
Assert-That ($inv.AcpState -eq 'Read' -and $inv.AssignState -eq 'NotRead' -and $inv.Acps.Count -eq 4 -and @($script:Limitations | Where-Object { $_.Text -match 'assignments' }).Count -eq 1) 'Assignments that cannot be read should be a limitation while the ACPs are still listed.'
Initialize-State
$script:DataPolicyResult = New-Result $dps
Set-Route 'ruleBasedPolicies' '{}' 500
$inv = Get-PolicyInventory -EnvMap (New-EnvMap) -Catalog $catalog
Assert-That ($script:Requests.Count -eq 1) "A server error on the optional read should not be retried (made $($script:Requests.Count) call(s))."
Initialize-State
$script:DataPolicyResult = $null
Set-Route 'ruleBasedPolicies' @{ value = @() }
$inv = Get-PolicyInventory -EnvMap (New-EnvMap) -Catalog $catalog
Assert-That ($inv.ClassicState -eq 'NotRead' -and $inv.Policies.Count -eq 0) 'When check 4.1 did not read the data policies the model says so.'
Initialize-State
$SkipLegacyApis = [switch]$true
$script:DataPolicyResult = New-Result $dps
$inv = Get-PolicyInventory -EnvMap (New-EnvMap) -Catalog $catalog
$SkipLegacyApis = [switch]$false
Assert-That ($inv.ClassicState -eq 'Skipped' -and $inv.Policies.Count -eq 0 -and $inv.Callouts[0].Text -match 'SkipLegacyApis') 'With -SkipLegacyApis the data policies are not shown and the page says why.'

# ---- 4 to 7: the outputs, from hostile data
$root = if ($KeepReportPath) { New-Item -ItemType Directory -Force -Path $KeepReportPath | Select-Object -ExpandProperty FullName } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-policy-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$evil = @{
    Script = '<script>window.__pwn=1</script>'; Img = '<img src=x onerror=window.__pwn=2>'; Close = '</script><script>window.__pwn=3</script>'
    Quote = "x' onmouseover='window.__pwn=4' y='"; DQuote = 'x" onfocus="window.__pwn=5" autofocus="'; Svg = '<svg/onload=window.__pwn=7>'; Style = '</style><style>body{display:none}</style>'
}
$payload = (($evil.Keys | Sort-Object | ForEach-Object { $evil[$_] }) -join ' ')
$emoji = [char]::ConvertFromUtf32(0x1F600)
function New-HostileInputs {
    $names = @{ Env = "Env $payload"; Policy = "Policy $payload"; Acp = "ACP $payload =cmd|'/C calc'!A0"; Group = "Group $payload"; Custom = "Custom $payload"; Person = 'Mallory Hostile' }
    $gid = '33333333-3333-3333-3333-333333333333'
    $map = @{}
    foreach ($e in @(
            (New-Env 'e0000000-0000-0000-0000-0000000000a1' $names.Env 'Production' $true $gid $names.Group), (New-Env 'e0000000-0000-0000-0000-0000000000a2' '=HYPERLINK("http://evil.example")' 'Sandbox'),
            (New-Env 'e0000000-0000-0000-0000-0000000000a3' "Plain $emoji env" 'Developer'), (New-Env 'e0000000-0000-0000-0000-0000000000a4' ("Long " + ('LONGTEXT' * 400)) 'Trial'))) { $map[$e.Id] = $e }
    $cls = @((New-Cls 'Confidential' @('shared_sharepointonline')), (New-Cls 'Blocked' @('shared_custom_evil')))
    $cls[1].connectors[0].name = $names.Custom
    $dps2 = @(
        (New-DpRaw $names.Policy 'ExceptEnvironments' @('e0000000-0000-0000-0000-0000000000a2') 'Blocked' $cls @{
                createdBy = [pscustomobject]@{ displayName = $names.Person }; lastModifiedBy = "+1+1 $($names.Person)"
                customConnectorUrlPatternsDefinition = @([pscustomobject]@{ rules = @([pscustomobject]@{ order = 'x'; customConnectorRuleClassification = 'Confidential'; pattern = "https://internal.contoso-hostile.example/$($evil.Script)*" }, [pscustomobject]@{ order = 2; customConnectorRuleClassification = 'Blocked'; pattern = '*' }) })
                connectorConfigurations = [pscustomobject]@{ endpointConfigurations = @([pscustomobject]@{ connectorId = 'shared_http'; endpointRules = @([pscustomobject]@{ order = 1; endpoint = 'https://secret-host.contoso-hostile.example/*'; behavior = 'Allow' }, [pscustomobject]@{ order = 2; endpoint = '*'; behavior = 'Deny' }) }, [pscustomobject]@{ connectorId = 'shared_sql'; endpointRules = @([pscustomobject]@{ order = 1; endpoint = 'srv-hostile.database.windows.net'; behavior = 'Allow' }, [pscustomobject]@{ order = 2; endpoint = '*'; behavior = 'Deny' }) }) }
            })
        (New-DpRaw '=SUM(1+1)' 'OnlyEnvironments' @('e0000000-0000-0000-0000-0000000000a3') 'General' @((New-Cls 'Blocked' @('shared_gmail'))))
        (New-DpRaw "`t@evil $([char]1)ctrl" 'AllEnvironments' @() 'Blocked' @())
    )
    $acps2 = @((New-AcpRaw 'acp-h1' $names.Acp @((New-Allowed 'shared_sharepointonline' 'SomeAllowed' @("Act $payload", '=cmd'))))) 
    $asg2 = @((New-Assignment 'acp-h1' $gid 'EnvironmentGroup'))
    $cat = New-Catalog @('shared_sharepointonline', 'shared_gmail')
    return [pscustomobject]@{ Names = $names; Env = $map; Dp = $dps2; Acp = $acps2; Asg = $asg2; Catalog = $cat; GroupId = $gid }
}
function Initialize-ReportState {
    param($Hostile)
    Initialize-State
    foreach ($t in 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    Add-Finding -Id '4.1' -Title 'Data policy inventory' -Status Info -Value 'inventory'
    $script:EnvMap = $Hostile.Env
    $script:Inventory = @{ Groups = (New-Result @([pscustomobject]@{ name = $Hostile.GroupId; properties = [pscustomobject]@{ displayName = $Hostile.Names.Group } })) }
    $script:PolicyModel = ConvertTo-PolicyModel -ClassicRows $Hostile.Dp -AcpRows $Hostile.Acp -AssignmentRows $Hostile.Asg -EnvMap $Hostile.Env -Catalog $Hostile.Catalog -GroupNames @{ $Hostile.GroupId = $Hostile.Names.Group }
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

$h = New-HostileInputs
Initialize-ReportState $h
$dir = Join-Path $root 'hostile'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$htmlPath = Write-Report -Dir $dir -Started (Get-Date)
$html = [System.IO.File]::ReadAllText($htmlPath)
$mdl = $script:PolicyModel
Assert-That (@($script:Limitations | Where-Object { $_.Area -in @('Word report', 'PowerPoint deck', 'Data policies page') }).Count -eq 0) "No Office or page limitation expected (found: $(@($script:Limitations | ForEach-Object { $_.Area + ': ' + $_.Text }) -join ' | '))."
Assert-That ($mdl.Policies.Count -eq 3 -and $mdl.Acps.Count -eq 1) 'Hostile model: 3 data policies and 1 ACP expected.'
# 4: html
foreach ($k in $evil.Keys) { Assert-That (-not $html.Contains($evil[$k])) "Hostile $k`: the raw payload should not appear in report.html." }
Assert-That ($html.Contains('&lt;script&gt;window.__pwn=1&lt;/script&gt;')) 'Hostile text should be shown, encoded.'
Assert-That ($html -notmatch '(?i)<script[^>]*>\s*window\.__pwn' -and $html -notmatch '(?i)<img\s' -and $html -notmatch '(?i)<svg/') 'No hostile element should be created.'
$tags = @([regex]::Matches($html, '<[A-Za-z][^>]*>') | ForEach-Object { $_.Value -replace "='[^']*'", "=''" -replace '="[^"]*"', '=""' })
Assert-That (@($tags | Where-Object { $_ -match '(?i)\son[a-z]+\s*=' }).Count -eq 0) 'No tag should carry an event handler attribute.'
Assert-That (@($tags | Where-Object { $_ -match "(?i)(href|src|action)\s*=\s*['""]?\s*(javascript|data|vbscript):" }).Count -eq 0) 'No link should use javascript:, data: or vbscript:.'
$pageHtml = [regex]::Match($html, "(?s)<section class='panel' id='policies'>.*?</section>").Value
Assert-That ($pageHtml.Length -gt 5000) 'The Data policies page should be in report.html.'
$hrefs = @([regex]::Matches($pageHtml, "href='([^']*)'") | ForEach-Object { $_.Groups[1].Value })
Assert-That (@($hrefs | Where-Object { $_ -notmatch '^#' -and $_ -notmatch '^https://learn\.microsoft\.com/en-us/power-platform/' }).Count -eq 0) "Links on the page should be in-page or Microsoft Learn only (found: $((@($hrefs | Where-Object { $_ -notmatch '^#' -and $_ -notmatch '^https://learn\.microsoft\.com/' }) | Select-Object -First 3) -join ', '))."
Assert-That ($pageHtml -notmatch 'href=.https?://[^>]*(contoso-hostile|evil\.example)') 'A URL pattern, endpoint or host from the tenant must never become a link.'
Assert-That ($pageHtml -match 'contoso-hostile\.example' -and $pageHtml -match 'secret-host\.contoso-hostile\.example') 'URL patterns and endpoint rules should be shown as text.'
$allIds = @([regex]::Matches($html, " id='([^']+)'") | ForEach-Object { $_.Groups[1].Value })
$missing = @($hrefs | Where-Object { $_ -match '^#' } | ForEach-Object { $_.Substring(1) } | Select-Object -Unique | Where-Object { $allIds -notcontains $_ })
Assert-That ($missing.Count -eq 0) "Every in-page link should point at an element (missing: $($missing -join ', '))."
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
    Assert-That ($csp.Groups[1].Value -notmatch 'unsafe-eval|script-src[^;]*unsafe-inline' -and ([regex]::Matches($csp.Groups[1].Value, "'sha256-")).Count -eq 2) 'The policy should allow only the two scripts by hash.'
}
Assert-That ($inline[1].Groups[1].Value -match "getElementById\('policies'\)") 'The page script should be part of the report script, so the hash covers it.'
$js = Get-PolicyScript
Assert-That ($js -notmatch 'innerHTML|outerHTML|insertAdjacentHTML|document\.write|eval\(|new Function|setTimeout\(["'']|setInterval\(["'']|location\.href\s*=|\.open\(') 'The page script must not build HTML from data or run strings as code.'
Assert-That ($js -notmatch 'querySelector\([^)]*(hash|value)') 'Hash and field values must never be used to build a selector.'
$node = Get-Command node -ErrorAction SilentlyContinue
if ($node) {
    $tmpJs = Join-Path $root 'page.js'
    [System.IO.File]::WriteAllText($tmpJs, $inline[1].Groups[1].Value, (New-Object System.Text.UTF8Encoding($false)))
    $out = & node --check $tmpJs 2>&1
    Assert-That ($LASTEXITCODE -eq 0) "The report script should have valid syntax (node said: $($out | Select-Object -First 2))."
}
# 5: it reads without JavaScript
Assert-That ($pageHtml -match "<details class='pcard' id='pol-1' open" -and $pageHtml -match "<table class='data sortable' id='pol-envtbl'" -and $pageHtml -match "<table class='data sortable' id='pol-ctbl'" -and $pageHtml -match "<table class='data sortable' id='pol-mtx'") 'Policies open and every table is real HTML, so the page reads without JavaScript.'
Assert-That ($pageHtml -match "class='ptools jsonly'" -and $html -match 'html:not\(\.js\) #policies \.jsonly\{display:none\}') 'Controls that need JavaScript should be hidden when it is off.'
Assert-That ($html -match '@media print\{#policies \.jsonly' -and $html -match 'tr\.plim\{display:table-row!important\}') 'Printing should show every row and hide the controls.'
Assert-That ($html -match 'prefers-reduced-motion:reduce\)\{details\.pcard') 'The page should respect reduced motion.'
Assert-That ($pageHtml -match "role='region' aria-label='Environments and the policies that apply to them' tabindex='0'" -and ([regex]::Matches($pageHtml, '<caption class=.sr.>')).Count -ge 4 -and $pageHtml -match "<th scope='row'>") 'Tables should have captions, row headers and labeled scroll regions.'
foreach ($id in 'pol-q', 'pol-env', 'pol-eq', 'pol-cq', 'pol-cmp1') { Assert-That ($pageHtml -match "<label for='$id'>") "The control $id should have a label." }
foreach ($name in @($h.Names.Values | Where-Object { $_ -match '[<>"'']' })) { Assert-That ($html -notmatch [regex]::Escape($name)) "'$($name.Substring(0, [Math]::Min(20, $name.Length)))...' should only appear encoded or cut." }
Assert-That ($pageHtml -notmatch ('LONGTEXT' * 100)) 'A very long value should be cut.'
Assert-That ($pageHtml -match 'Plain (&#128512;|\uD83D\uDE00) env') 'Emoji in a name should survive.'
Assert-That ($pageHtml -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]') 'No control character should reach the page.'
# CSV
$csvNames = @('data-policies.csv', 'data-policy-connectors.csv', 'data-policy-rules.csv', 'data-policy-assignments.csv', 'environment-effective-policies.csv', 'data-policy-effective-connectors.csv')
foreach ($n in $csvNames) { Assert-That (Test-Path -LiteralPath (Join-Path $dir $n)) "$n should be written." }
$pc = Read-CsvCells (Join-Path $dir 'data-policies.csv')
Assert-That ($pc.Rows.Count -eq 4) "data-policies.csv should list every policy and ACP (found $($pc.Rows.Count))."
$ec = Read-CsvCells (Join-Path $dir 'environment-effective-policies.csv')
Assert-That ($ec.Rows.Count -eq 4) "environment-effective-policies.csv should list every environment (found $($ec.Rows.Count))."
foreach ($n in $csvNames) {
    $c = Read-CsvCells (Join-Path $dir $n)
    $bad = @($c.Cells | Where-Object { $_ -match '^[=+\-@\t\r]' -and $_ -notmatch '^-?\d+(\.\d+)?$' })
    Assert-That ($bad.Count -eq 0) "$n`: no cell may start a formula (found $($bad.Count))."
    Assert-That (@($c.Cells | Where-Object { $_ -match '[\x00-\x08\x0B\x0C\x0E-\x1F]' }).Count -eq 0) "$n`: no control character may be written."
}
$rules = Read-CsvCells (Join-Path $dir 'data-policy-rules.csv')
Assert-That (@($rules.Rows | Where-Object { $_.RuleType -eq 'Custom connector URL pattern' }).Count -eq 2 -and @($rules.Rows | Where-Object { $_.RuleType -eq 'Connector endpoint rule' }).Count -eq 4 -and @($rules.Rows | Where-Object { $_.RuleType -eq 'ACP allowed action' }).Count -eq 2) 'The rules file should hold the URL patterns, endpoint rules and allowed ACP actions.'
Assert-That (@(Import-Csv -LiteralPath (Join-Path $dir 'data-policy-assignments.csv') | Where-Object { $_.AssignedTo -eq 'Environment group' }).Count -eq 1) 'The assignments file should hold the ACP environment group assignment.'
# 7: the numbers agree
$sum = $mdl.Summary
foreach ($pair in @(@($sum.DataPolicies, 'data policy', 'data policies'), @($sum.Acps, 'advanced connector policy', 'advanced connector policies'), @($sum.Covered, 'environment covered by a policy', 'environments covered by a policy'), @($sum.NoPolicy, 'environment with no policy', 'environments with no policy'), @($sum.Conflicts, 'connector that policies treat differently', 'connectors that policies treat differently'))) {
    # The tile label follows the count ("1 data policy", "3 data policies").
    $word = if ([int]$pair[0] -eq 1) { $pair[1] } else { $pair[2] }
    Assert-That ($pageHtml -match ("<div class='tile[^']*'><b>$($pair[0])</b><span>$([regex]::Escape($word))</span>")) "The page tile '$word' should show $($pair[0])."
}
Assert-That (([regex]::Matches($pageHtml, "<tr[^>]* data-d='1'")).Count -eq $sum.Conflicts) 'The connector rows that carry the treated-differently flag (the column and the filter) should be the same connectors the tile counts.'
$docxXml = Get-OfficeXml (Join-Path $dir 'report.docx')
$pptxXml = Get-OfficeXml (Join-Path $dir 'report.pptx')
Assert-That ($docxXml -match "All policies \($($pc.Rows.Count)\)") 'The Word report should count the same policies as the CSV.'
Assert-That ($docxXml -match "Environments covered \(of $($ec.Rows.Count)\)" -and $pptxXml -match "Environments covered \(of $($ec.Rows.Count)\)") 'Word and PowerPoint should count the same environments as the CSV.'
Assert-That ($pptxXml -match 'Policies and where they apply' -and $pptxXml -match 'Policy sets: the combined effect' -and $pptxXml -match 'Data policies and advanced connector policies') 'The deck should have the three policy slides.'
foreach ($k in $evil.Keys) { Assert-That (-not $docxXml.Contains($evil[$k]) -and -not $pptxXml.Contains($evil[$k])) "Hostile $k`: the raw payload should not appear in the Office files (it must be escaped)." }
Assert-That ($docxXml -notmatch '(?i)Target="https://[^"]*(evil|contoso-hostile)' -and $pptxXml -notmatch '(?i)Target="https://[^"]*(evil|contoso-hostile)') 'A pattern or address from the tenant should never become a link in an Office file.'
Assert-That ($docxXml -notmatch '(?i)instrText[^>]*>[^<]*(cmd|calc)') 'Tenant text should never become a field instruction.'
Assert-That ($docxXml -notmatch ('LONGTEXT' * 100) -and $pptxXml -notmatch ('LONGTEXT' * 100)) 'A very long value should be cut in the Office files.'
$sj = Get-Content -LiteralPath (Join-Path $dir 'run-summary.json') -Raw | ConvertFrom-Json
Assert-That ($sj.ReportFiles -contains 'report.docx' -and $sj.ReportFiles -contains 'report.pptx') 'The run summary should list the report files.'
Assert-That ($null -ne $sj.PolicyInventory -and $sj.PolicyInventory.DataPolicies -eq 3 -and $sj.PolicyInventory.AdvancedConnectorPolicies -eq 1 -and @($sj.PolicyInventory.Files).Count -eq 6) 'The run summary should describe the policy inventory and its files.'
# -Format is honored
$dirF = Join-Path $root 'format'
New-Item -ItemType Directory -Force -Path $dirF | Out-Null
$Format = @('Docx')
[void](Write-Report -Dir $dirF -Started (Get-Date))
$Format = @('All')
Assert-That ((Test-Path (Join-Path $dirF 'report.docx')) -and -not (Test-Path (Join-Path $dirF 'report.html')) -and -not (Test-Path (Join-Path $dirF 'report.pptx')) -and (Test-Path (Join-Path $dirF 'data-policies.csv'))) '-Format Docx should write the Word report and the CSV files, not the HTML or the deck.'

# 6: -Redact
$h = New-HostileInputs
Initialize-ReportState $h
$script:Redaction.Active = $true
try {
    $dirR = Join-Path $root 'redacted'
    New-Item -ItemType Directory -Force -Path $dirR | Out-Null
    $htmlR = Write-Report -Dir $dirR -Started (Get-Date)
    $files = @(Get-ChildItem -LiteralPath $dirR -Recurse -File)
    $texts = @{}
    foreach ($f in $files) {
        if ($f.Extension -in @('.docx', '.pptx')) { $texts[$f.Name] = (Get-OfficeScanText -Path $f.FullName) }
        elseif ($f.Extension -in @('.html', '.csv', '.json')) { $texts[$f.Name] = [System.IO.File]::ReadAllText($f.FullName) }
    }
    $raw = @('Mallory Hostile', 'internal.contoso-hostile.example', 'secret-host.contoso-hostile.example', 'srv-hostile.database.windows.net', 'Group Mallory', 'e0000000-0000-0000-0000-0000000000a1', '33333333-3333-3333-3333-333333333333', 'acp-h1', 'shared_custom_evil', ('Plain ' + $emoji + ' env'), ('Policy ' + $evil.Script), $h.Names.Policy.Substring(0, 40), $h.Names.Env.Substring(0, 40), $h.Names.Group.Substring(0, 40), $h.Names.Acp.Substring(0, 40))
    foreach ($name in $texts.Keys) {
        $t = $texts[$name]
        $t2 = if ($name -like '*.html') { Convert-HtmlText -Html $t -Scan } else { $t }
        foreach ($needle in $raw) { Assert-That (-not $t2.Contains($needle)) "Redacted $name`: '$needle' should not appear." }
        Assert-That (-not $t2.Contains($h.Names.Env.Substring(0, 12) + ' ' + $evil.Script)) "Redacted $name`: the environment name should be replaced."
    }
    foreach ($n in $csvNames) { Assert-That ($texts.ContainsKey($n)) "Redacted: $n should be written." }
    Assert-That ($texts['data-policies.csv'] -match 'Policy \d{3}' -and $texts['environment-effective-policies.csv'] -match 'Environment \d{3}') 'Redacted CSV files should hold pseudonyms.'
    Assert-That ($texts['report.html'] -match 'Environment \d{3}' -and $texts['report.docx'] -match 'Policy \d{3}' -and $texts['report.pptx'] -match 'Policy \d{3}') 'Redacted outputs should hold pseudonyms.'
    $check = Test-RedactionOutput -Dir $dirR
    Assert-That ($check.Count -eq 0) "The post-write redaction check should find nothing (found $($check.Count) in $(@($check.Survivors | ForEach-Object { $_.File }) -join ', '))."
    # the check must cover the new files: plant a real policy name in a copy of a new CSV
    $planted = Join-Path $dirR 'data-policy-rules.csv'
    [System.IO.File]::AppendAllText($planted, "`n""x"",""y"",""$($h.Names.Person)""", (New-Object System.Text.UTF8Encoding($true)))
    $check2 = Test-RedactionOutput -Dir $dirR
    Assert-That ($check2.Count -gt 0 -and (@($check2.Survivors | ForEach-Object { $_.File }) -contains 'data-policy-rules.csv')) 'The post-write redaction check should read the new CSV files.'
}
finally { $script:Redaction.Active = $false }

# ---- 8: a large tenant
$rand = New-Object System.Random(7)
$envCount = if ($Full) { 500 } else { 300 }
$polCount = if ($Full) { 36 } else { 24 }
$bigEnv = @{}
$bigGroups = @{}
for ($i = 1; $i -le $envCount; $i++) {
    $gi = $i % 25
    $gid = ('{0:D8}-0000-0000-0000-000000000000' -f ($gi + 1))
    $e = New-Env ('b0000000-0000-0000-0000-{0:D12}' -f $i) "Environment $i" @('Production', 'Sandbox', 'Developer', 'Trial')[$i % 4] ($i % 3 -ne 0) $(if ($gi -gt 0) { $gid } else { '' }) $(if ($gi -gt 0) { "Group $gi" } else { '' })
    $bigEnv[$e.Id] = $e
    if ($gi -gt 0) { $bigGroups[$gid] = "Group $gi" }
}
$bigKeys = @(1..1500 | ForEach-Object { 'shared_c{0:D4}' -f $_ })
$bigCat = New-Catalog $bigKeys
$bigDp = New-Object System.Collections.ArrayList
for ($p = 1; $p -le $polCount; $p++) {
    # Policies overlap the way real ones do: a couple cover everything, a few exclude a list, one covers a single environment and the rest cover two environment groups each.
    $slot = $p % 12
    $scope = if ($slot -eq 0) { 'AllEnvironments' } elseif ($slot -eq 1) { 'ExceptEnvironments' } elseif ($slot -eq 2) { 'SingleEnvironment' } else { 'OnlyEnvironments' }
    $envIdList = @()
    if ($scope -eq 'ExceptEnvironments') { $envIdList = @(1..5 | ForEach-Object { 'b0000000-0000-0000-0000-{0:D12}' -f ($_ * 11) }) }
    elseif ($scope -eq 'SingleEnvironment') { $envIdList = @('b0000000-0000-0000-0000-{0:D12}' -f $p) }
    elseif ($scope -eq 'OnlyEnvironments') { $envIdList = @(1..$envCount | Where-Object { ($_ % 25) -in @(($p % 25), (($p + 9) % 25)) } | ForEach-Object { 'b0000000-0000-0000-0000-{0:D12}' -f $_ }) }
    $pick = @($bigKeys | Where-Object { $rand.Next(100) -lt 25 })
    $third = [int][Math]::Floor($pick.Count / 3)
    [void]$bigDp.Add((New-DpRaw "Policy $p" $scope $envIdList 'General' @((New-Cls 'Confidential' @($pick | Select-Object -First $third)), (New-Cls 'General' @($pick | Select-Object -Skip $third -First $third)), (New-Cls 'Blocked' @($pick | Select-Object -Skip (2 * $third))))))
}
$bigAcp = @(1..4 | ForEach-Object { New-AcpRaw "acp-$_" "ACP $_" @($bigKeys | Where-Object { $rand.Next(100) -lt 40 } | ForEach-Object { New-Allowed $_ }) })
$bigAsg = @(foreach ($k in 1..4) { New-Assignment "acp-$k" ('{0:D8}-0000-0000-0000-000000000000' -f ($k + 1)) 'EnvironmentGroup' })
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$bigModel = ConvertTo-PolicyModel -ClassicRows $bigDp.ToArray() -AcpRows $bigAcp -AssignmentRows $bigAsg -EnvMap $bigEnv -Catalog $bigCat -GroupNames $bigGroups
$tModel = $sw.Elapsed.TotalSeconds
Assert-That ($bigModel.Environments.Count -eq $envCount -and $bigModel.Policies.Count -eq $polCount -and $bigModel.Acps.Count -eq 4 -and $bigModel.Connectors.Count -gt 1000) "Large tenant: counts expected ($envCount environments, $polCount policies, 4 ACPs, 1,000+ connectors; found $($bigModel.Environments.Count), $($bigModel.Policies.Count), $($bigModel.Acps.Count), $($bigModel.Connectors.Count))."
Assert-That ($tModel -lt 120) "Large tenant: the model should build in under 120 seconds (took $([int]$tModel))."
$sw.Restart()
$script:PolicyModel = $bigModel
$bigHtml = Get-HtmlPolicyPage @{ Policies = $bigModel }
$tHtml = $sw.Elapsed.TotalSeconds
$sizeMb = [Math]::Round($bigHtml.Length / 1MB, 2)
Assert-That ($bigHtml.Length -lt 12MB) "Large tenant: the page should stay under 12 MB (it is $sizeMb MB)."
Assert-That ($tHtml -lt 120) "Large tenant: the page should build in under 120 seconds (took $([int]$tHtml))."
Assert-That ($bigHtml -match "id='pol-ctbl'" -and $bigHtml -match "id='pol-mtx'" -and $bigHtml -match "id='pol-envtbl'") 'Large tenant: the environment, matrix and connector tables should be written.'
Assert-That ($bigHtml -match "data-plimit='100'") 'Large tenant: tables should carry a row limit (the rows are in the page; JavaScript shows 100 at first).'
Assert-That (@([regex]::Matches($bigHtml, "<tr id='polenv-")).Count -eq $envCount) 'Large tenant: every environment should be in the environments table (nothing is dropped silently).'
$sw.Restart()
$bigDir = Join-Path $root 'big'
New-Item -ItemType Directory -Force -Path $bigDir | Out-Null
[void](Export-PolicyCsv -Dir $bigDir -Model $bigModel)
$tCsv = $sw.Elapsed.TotalSeconds
Assert-That ($tCsv -lt 180) "Large tenant: the CSV files should be written in under 180 seconds (took $([int]$tCsv))."
Write-Host ("  Large tenant ({0} environments, {1} policies): model {2:N1} s, page {3:N1} s ({4} MB), CSV {5:N1} s; {6} sets, {7} connectors." -f $envCount, $polCount, $tModel, $tHtml, $sizeMb, $tCsv, $bigModel.Sets.Count, $bigModel.Connectors.Count)

if (-not $KeepReportPath) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
if ($failures.Count -gt 0) {
    Write-Host "FAILED: $($failures.Count) of $checks check(s)." -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}
Write-Host "OK: $checks check(s) passed." -ForegroundColor Green
