<#
.SYNOPSIS
    Checks the governance checks added in the "additional governance checks" change against made-up tenant answers.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every HTTP call with made-up JSON and runs the real check functions, so the real
    Invoke-Api parsing is tested. For each new check it covers a pass, a gap, the Not verified (data or permission missing) path and the evidence shape:
      1. tenant settings: flow run resubmission (8.4) and add-on capacity allocation (15.1);
      2. standard trial environments that hold assets (3.9);
      3. environments that no data policy covers (4.4), including environment-level policies and scopes the script cannot read;
      4. Conditional Access policies that block legacy authentication (5.1);
      5. Storage SAS IP rule and call logging per environment (6.6);
      6. flow actions that return a secret without secure outputs (8.5) and flows that call http:// addresses (8.6);
      7. agents that call http:// addresses (11.7);
      8. every new finding has its own Why, Learn and owner rule, and the report shows the findings and the Owner column.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.

.PARAMETER KeepReportPath
    Folder to write the report to (and keep) so you can open it in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-GovernanceChecks.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

if (-not ('FakeHttpException' -as [type])) {
    Add-Type -TypeDefinition @'
public class FakeHttpResponse { public int StatusCode; }
public class FakeHttpException : System.Exception {
    public FakeHttpResponse Response;
    public FakeHttpException(int code) : base("HTTP " + code) { Response = new FakeHttpResponse(); Response.StatusCode = code; }
}
'@
}

# The two functions that reach the network. The first route whose pattern matches the address answers; every other call answers with an empty list.
$script:Routes = New-Object System.Collections.ArrayList
function Set-Route {
    param([string]$Match, $Body, [int]$Status = 200)
    $script:Routes.Insert(0, [pscustomobject]@{ Match = $Match; Body = $Body; Status = $Status })
}
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
# The data policy check falls back to the Power Apps admin module (which signs in) when the endpoints fail, so the test hides the module unless a section installs it.
$script:ModuleInstalled = $false
$script:ModuleCalls = New-Object System.Collections.ArrayList
function Get-Module { [CmdletBinding()] param([Parameter(ValueFromRemainingArguments)]$Name, [switch]$ListAvailable) if ($script:ModuleInstalled) { [pscustomobject]@{ Name = 'Microsoft.PowerApps.Administration.PowerShell' } } }
function Import-Module { [CmdletBinding()] param([Parameter(Position = 0)]$Name, [switch]$DisableNameChecking) [void]$script:ModuleCalls.Add("Import-Module $Name nameChecking=$(-not $DisableNameChecking)") }
function Add-PowerAppsAccount { [CmdletBinding()] param($TenantID) [void]$script:ModuleCalls.Add("Add-PowerAppsAccount tenant=$TenantID") }
function Get-DlpPolicy { [CmdletBinding()] param() [void]$script:ModuleCalls.Add('Get-DlpPolicy'); [pscustomobject]@{ PolicyName = 'p-1'; DisplayName = 'Module policy'; EnvironmentType = 'AllEnvironments' } }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    if ($TimeoutSec -le 0) { throw 'Expected a positive API request timeout.' }
    foreach ($r in $script:Routes) {
        if ($Uri -notmatch $r.Match) { continue }
        if ($r.Status -ne 200) { throw (New-Object FakeHttpException($r.Status)) }
        $json = if ($r.Body -is [string]) { $r.Body } else { $r.Body | ConvertTo-Json -Depth 20 -Compress }
        return [pscustomobject]@{ StatusCode = 200; Content = $json }
    }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

function Initialize-TestState {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Routes.Clear()
    $script:EnvFacts = @{}; $script:DeepAgentRows = @(); $script:AgentAccess = @{}; $script:AgentView = @(); $script:EnvMap = @{}
    $script:DvLimitNoted = $false; $script:DvNoUrlNoted = $false
    $script:OwnerNames.Clear(); $script:OwnerUpns.Clear(); $script:OwnerLookupFailed = $false
    $script:Inventory = $null
}
function Get-FindingsByTitle { param([string]$Title) @($script:Findings | Where-Object { $_.Title -eq $Title }) }
function Get-OneFinding { param([string]$Title) @(Get-FindingsByTitle $Title)[0] }
function New-Env {
    param([string]$Id, [string]$Name, [string]$Type, [bool]$Managed = $false, [string]$Url = '', [string]$DataverseId = '', [string]$Created = '2026-01-01')
    [pscustomobject]@{
        Id = $Id; Name = $Name; Type = $Type; IsManaged = $Managed; GroupId = ''; Group = ''; Location = ''; CreatedAt = $Created; LastModifiedAt = ''; SecurityGroupId = ''; State = 'Ready'; Geo = ''
        Url = $Url; DataverseId = $DataverseId; Retention = ''; Cmk = $false; Vnet = $false; ProtectionLevel = ''; AzureRegion = ''; CreatedById = ''; CreatedByType = ''; AdminMode = ''
        Apps = 0; Flows = 0; Agents = 0; Sites = 0; InMgmtApi = $true
    }
}
function New-Result { param($Rows) [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = @($Rows); Truncated = $false } }

# ---- 1: tenant settings (8.4 flow run resubmission, 15.1 add-on capacity allocation)
$resubmit = 'Flow run resubmission by other users restricted'
$addOn = 'Add-on capacity allocation limited to admins'
Initialize-TestState
Set-Route 'listtenantsettings' @{ powerPlatform = @{ powerAutomate = @{ disableFlowRunResubmission = $false } }; disableCapacityAllocationByEnvironmentAdmins = $false }
Test-TenantSettings
$f = Get-OneFinding $resubmit
Assert-That ($f -and $f.Id -eq '8.4' -and $f.Status -eq 'Info' -and $f.Severity -eq 'Medium') 'Resubmission allowed: should be Info, Medium, on 8.4 (optional hardening is never a gap).'
Assert-That ($f.Recommendation -like 'Recommended:*' -and $f.Detail -like '*disableFlowRunResubmission*') 'Resubmission allowed: should carry a Recommended action and the Detail text.'
$f = Get-OneFinding $addOn
Assert-That ($f -and $f.Id -eq '15.1' -and $f.Status -eq 'Info' -and $f.Severity -eq 'Low') 'Add-on capacity open to environment admins: should be Info, Low, on 15.1.'
Assert-That ($f.Recommendation -like 'Recommended:*' -and $f.Value -like '*disableCapacityAllocationByEnvironmentAdmins = False*') 'Add-on capacity: should show the setting value and a Recommended action.'
Assert-That (@($script:Findings | Where-Object { $_.Status -eq 'Fail' -and $_.Id -in @('8.4', '15.1') }).Count -eq 0) 'The two optional tenant settings must never be a Fail.'

Initialize-TestState
Set-Route 'listtenantsettings' @{ powerPlatform = @{ powerAutomate = @{ disableFlowRunResubmission = $true } }; disableCapacityAllocationByEnvironmentAdmins = $true }
Test-TenantSettings
Assert-That ((Get-OneFinding $resubmit).Status -eq 'Pass' -and (Get-OneFinding $resubmit).Recommendation -eq '') 'Resubmission blocked: should be Pass with no recommendation.'
Assert-That ((Get-OneFinding $addOn).Status -eq 'Pass' -and (Get-OneFinding $addOn).Recommendation -eq '') 'Add-on allocation limited to admins: should be Pass with no recommendation.'

Initialize-TestState
Set-Route 'listtenantsettings' @{ disableEnvironmentCreationByNonAdminUsers = $true }
Test-TenantSettings
$f = Get-OneFinding $resubmit
Assert-That ($f.Status -eq 'Pass' -and $f.Value -like '*not returned; service default*') 'Resubmission not returned: should use the documented default (blocked) and say so.'
Assert-That ((Get-OneFinding $addOn).Status -eq 'Info' -and (Get-OneFinding $addOn).Value -like '*not returned; service default*') 'Add-on setting not returned: should use the documented default (open) and say so.'

Initialize-TestState
Set-Route 'listtenantsettings' '{}' 403
Test-TenantSettings
Assert-That (@(Get-FindingsByTitle $resubmit).Count -eq 0 -and @(Get-FindingsByTitle $addOn).Count -eq 0) 'Tenant settings unreadable: no new finding should be raised.'
Assert-That (@($script:Findings | Where-Object { $_.Status -eq 'Unavailable' -and $_.Id -eq '2.3' }).Count -eq 1) 'Tenant settings unreadable: the existing Not verified finding should stand for them.'

# ---- 2: assets in standard trial environments (3.9)
$trialTitle = 'Assets in trial environments'
function New-Inv {
    param($Apps = @(), $Flows = @())
    @{ Envs = (New-Result @()); Apps = (New-Result $Apps); Flows = (New-Result $Flows); Agents = (New-Result @()); Sites = (New-Result @()); Groups = (New-Result @()); EnvMgmt = (New-Result @()) }
}
function New-AppRow { param([string]$Env) [pscustomobject]@{ type = 'microsoft.powerapps/canvasapps'; name = 'app'; properties = [pscustomobject]@{ environmentId = $Env } } }
Initialize-TestState
$map = @{ 't1' = (New-Env 't1' 'Trial A' 'Trial'); 't2' = (New-Env 't2' 'Trial B' 'Trial'); 'p1' = (New-Env 'p1' 'Prod' 'Production') }
Test-Environments -EnvMap $map -Inv (New-Inv -Apps @((New-AppRow 't1'), (New-AppRow 't1'), (New-AppRow 'p1')))
$f = Get-OneFinding $trialTitle
Assert-That ($f -and $f.Id -eq '3.9' -and $f.Status -eq 'Warning' -and $f.Severity -eq 'Medium') 'A trial environment with apps: should be a Warning, Medium, on 3.9.'
Assert-That ($f.Value -like '1 of 2 trial environment(s)*') "Trial value should count the trial environments that hold assets (found '$($f.Value)')."
Assert-That (@($f.Evidence).Count -eq 1 -and $f.Evidence[0].Environment -eq 'Trial A' -and $f.Evidence[0].Apps -eq 2) 'Trial evidence should list only the environment with assets and its counts.'
Assert-That ($f.Recommendation -like 'Convert a trial environment*') 'A trial environment with assets should carry the convert-or-export action.'
Initialize-TestState
$map = @{ 't1' = (New-Env 't1' 'Trial A' 'Trial'); 'p1' = (New-Env 'p1' 'Prod' 'Production') }
Test-Environments -EnvMap $map -Inv (New-Inv -Apps @((New-AppRow 'p1')))
Assert-That ((Get-OneFinding $trialTitle).Status -eq 'Pass') 'A trial environment with no assets: should be Pass.'
Initialize-TestState
$map = @{ 'p1' = (New-Env 'p1' 'Prod' 'Production') }
Test-Environments -EnvMap $map -Inv (New-Inv)
$f = Get-OneFinding $trialTitle
Assert-That ($f.Status -eq 'Pass' -and $f.Value -eq 'No trial environments') 'No trial environments: should be Pass and say so.'

# ---- 3: environments that no data policy covers (4.4)
$coverage = 'Environments with no effective data policy'
function New-PolicyJson {
    param([string]$Name, [string]$Scope, [string[]]$Environments = @())
    @{ name = $Name; displayName = $Name; environmentType = $Scope; defaultConnectorsClassification = 'Blocked'; environments = @($Environments | ForEach-Object { @{ name = $_ } }); connectorGroups = @() }
}
function Set-Policies { param($Policies) Set-Route 'PowerPlatform.Governance/v2/policies' @{ value = @($Policies) } }
$envs = @{
    'd1' = (New-Env 'default-1111' 'Personal Productivity' 'Default'); 'p1' = (New-Env 'p1' 'Prod A' 'Production'); 'p2' = (New-Env 'p2' 'Prod B' 'Production'); 'dev' = (New-Env 'dev' 'Dev One' 'Developer')
}
Initialize-TestState
Set-Policies @((New-PolicyJson 'Tenant' 'ExceptEnvironments' @('p2')), (New-PolicyJson 'Prod B only' 'OnlyEnvironments' @('p2')))
Test-DataPolicies -EnvMap $envs
$f = Get-OneFinding $coverage
Assert-That ($f -and $f.Id -eq '4.4' -and $f.Status -eq 'Pass' -and $f.Severity -eq 'High') 'Every environment covered (one by an Only policy): should be Pass, High, on 4.4.'
Initialize-TestState
Set-Policies @((New-PolicyJson 'Tenant' 'ExceptEnvironments' @('Default-1111', 'p2', 'dev')))
Test-DataPolicies -EnvMap $envs
$f = Get-OneFinding $coverage
Assert-That ($f.Status -eq 'Fail') 'Default, production and developer environments excluded with no other policy: should be a Fail.'
Assert-That (@($f.Evidence).Count -eq 3 -and (@($f.Evidence | ForEach-Object Environment) -contains 'Personal Productivity') -and $f.Evidence[0].Policies -eq 0) 'Uncovered evidence should list each environment (the default one matched through its Default- name) with Policies = 0.'
Assert-That ($f.Value -like '3 of 4 environment(s)*2 of them*' -or $f.Value -like '3 of 4 environment(s) are covered by no data policy (2 of them*') "The Value should count the uncovered environments (found '$($f.Value)')."
Assert-That ($f.Recommendation -like 'Cover every environment*') 'An uncovered environment should carry the action.'
Initialize-TestState
Set-Policies @((New-PolicyJson 'Tenant' 'ExceptEnvironments' @('dev')))
Test-DataPolicies -EnvMap $envs
$f = Get-OneFinding $coverage
Assert-That ($f.Status -eq 'Warning' -and @($f.Evidence).Count -eq 1) 'Only a developer environment uncovered: should be a Warning, not a Fail.'
Initialize-TestState
Set-Policies @((New-PolicyJson 'Everything' 'AllEnvironments'))
Test-DataPolicies -EnvMap $envs
Assert-That ((Get-OneFinding $coverage).Status -eq 'Pass') 'A policy for all environments: should be Pass.'
Initialize-TestState
Set-Policies @((New-PolicyJson 'Tenant' 'ExceptEnvironments' @('p1')), (New-PolicyJson 'One env' 'SingleEnvironment' @('p1')))
Test-DataPolicies -EnvMap $envs
Assert-That ((Get-OneFinding $coverage).Status -eq 'Pass') 'An environment-level (single environment) policy should cover its environment.'
Initialize-TestState
Set-Policies @((New-PolicyJson 'Tenant' 'ExceptEnvironments' @('p1')), (New-PolicyJson 'Mystery' 'SomethingNew'))
Test-DataPolicies -EnvMap $envs
$f = Get-OneFinding $coverage
Assert-That ($f.Status -eq 'Unavailable' -and $f.Detail -like '*cannot interpret*') 'A policy scope the script cannot read, with an uncovered environment: should be Not verified, never a Fail.'
Initialize-TestState
Set-Policies @((New-PolicyJson 'Tenant' 'ExceptEnvironments' @('p1')), (New-PolicyJson 'Empty list' 'OnlyEnvironments' @()))
Test-DataPolicies -EnvMap $envs
Assert-That ((Get-OneFinding $coverage).Status -eq 'Unavailable') 'An Only policy with no environment list that the script can read: should be Not verified.'
Initialize-TestState
Set-Route 'PowerPlatform.Governance|apiPolicies' '{}' 403
Test-DataPolicies -EnvMap $envs
Assert-That (@(Get-FindingsByTitle $coverage).Count -eq 0) 'Data policies unreadable: no coverage finding should be raised.'

# ---- 4: Conditional Access blocks legacy authentication (5.1)
$legacy = 'Conditional Access blocks legacy authentication'
function New-CaPolicy {
    param([string]$Name, [string]$State = 'enabled', [string[]]$Users = @('All'), [string[]]$Apps = @('All'), [string[]]$Clients = @('all'), [string[]]$Grant = @('block'), [string[]]$ExcludeUsers = @())
    @{ displayName = $Name; state = $State; conditions = @{ users = @{ includeUsers = $Users; excludeUsers = $ExcludeUsers; excludeGroups = @() }; applications = @{ includeApplications = $Apps }; clientAppTypes = $Clients }; grantControls = @{ operator = 'OR'; builtInControls = $Grant } }
}
function Set-CaPolicies { param($Policies) Set-Route 'conditionalAccess/policies' @{ value = @($Policies) } }
Initialize-TestState
Set-CaPolicies @((New-CaPolicy 'Block legacy' -Clients @('exchangeActiveSync', 'other') -ExcludeUsers @('breakglass')), (New-CaPolicy 'MFA all' -Clients @('all') -Grant @('mfa')))
Test-Entra
$f = Get-OneFinding $legacy
Assert-That ($f -and $f.Id -eq '5.1' -and $f.Status -eq 'Pass' -and $f.Severity -eq 'Medium') 'A policy that blocks both legacy client types for all users and apps: should be Pass, Medium, on 5.1.'
Assert-That (@($f.Evidence).Count -eq 1 -and $f.Evidence[0].Policy -eq 'Block legacy' -and $f.Evidence[0].ExcludedUsersAndGroups -eq 1) 'Legacy authentication evidence should list the blocking policy and how many users and groups it excludes.'
Assert-That ((Get-OneFinding 'Conditional Access requires MFA for all apps or targets Power Platform').Status -eq 'Pass') 'The existing MFA finding should be unchanged.'
Initialize-TestState
Set-CaPolicies @((New-CaPolicy 'Block other only' -Clients @('other')))
Test-Entra
$f = Get-OneFinding $legacy
Assert-That ($f.Status -eq 'Info' -and $f.Recommendation -like 'Recommended:*' -and $f.Detail -like '*security defaults*') 'Only one legacy client type blocked: should be Info with a Recommended action that mentions security defaults.'
Assert-That ((Get-OneFinding 'Conditional Access requires MFA for all apps or targets Power Platform').Status -eq 'Fail') 'The existing MFA finding should still Fail with no MFA policy.'
Initialize-TestState
Set-CaPolicies @((New-CaPolicy 'Block everything' -Clients @('all')))
Test-Entra
Assert-That ((Get-OneFinding $legacy).Status -eq 'Pass') 'A policy that blocks all client app types for all users and apps blocks legacy clients too: should be Pass.'
Initialize-TestState
Set-CaPolicies @((New-CaPolicy 'Disabled' -State 'disabled' -Clients @('exchangeActiveSync', 'other')), (New-CaPolicy 'Some users' -Users @('11111111-1111-1111-1111-111111111111') -Clients @('exchangeActiveSync', 'other')), (New-CaPolicy 'Some apps' -Apps @('00000007-0000-0000-c000-000000000000') -Clients @('exchangeActiveSync', 'other')))
Test-Entra
Assert-That ((Get-OneFinding $legacy).Status -eq 'Info') 'A disabled policy, a policy for some users and a policy for some apps should not count as blocking legacy authentication.'
Initialize-TestState
Set-Route 'conditionalAccess/policies' '{}' 403
Test-Entra
Assert-That (@(Get-FindingsByTitle $legacy).Count -eq 0) 'Conditional Access unreadable: no legacy authentication finding should be raised.'
Assert-That (@($script:Findings | Where-Object { $_.Id -eq '5.1' -and $_.Status -eq 'Unavailable' }).Count -eq 1) 'Conditional Access unreadable: the existing Not verified finding should stand for it.'

# ---- 5: Storage SAS IP rule and call logging (6.6)
$sasRule = 'Storage Shared Access Signature (SAS) IP rule on production environments'
$sasLog = 'Storage SAS call logging in production environments'
function Set-EnvSetting { param([string]$EnvId, $Setting, [int]$Status = 200) Set-Route "/environments/$EnvId/settings" @{ objectResult = @($Setting) } $Status }
$envs = @{ 'p1' = (New-Env 'p1' 'Prod A' 'Production' -DataverseId 'dv1'); 'p2' = (New-Env 'p2' 'Prod B' 'Production' -DataverseId 'dv2'); 'dev' = (New-Env 'dev' 'Dev One' 'Developer' -DataverseId 'dv3') }
Initialize-TestState
Set-EnvSetting 'p1' @{ enableIpBasedStorageAccessSignatureRule = $true; ipBasedStorageAccessSignatureMode = 4; allowedIpRangeForStorageAccessSignatures = '203.0.113.0/24,2001:db8::/32'; loggingEnabledForIpBasedStorageAccessSignature = $true }
Set-EnvSetting 'p2' @{ enableIpBasedStorageAccessSignatureRule = $false; loggingEnabledForIpBasedStorageAccessSignature = $false }
Set-EnvSetting 'dev' @{ copilotStudio_ConversationAuditLoggingEnabled = $true }
Test-EnvironmentSettings -EnvMap $envs
$f = Get-OneFinding $sasRule
Assert-That ($f -and $f.Id -eq '6.6' -and $f.Status -eq 'Info' -and $f.Severity -eq 'Low') 'SAS IP rule on in one of two production environments: should be Info, Low, on 6.6.'
Assert-That ($f.Value -like 'The SAS IP rule is on in 1 of 2 production environment(s) and in 1 of 2 environments overall*') "SAS IP rule value should count production environments (found '$($f.Value)')."
Assert-That (@($f.Evidence).Count -eq 2 -and (@($f.Evidence | ForEach-Object Environment) -notcontains 'Dev One')) 'SAS IP rule evidence should list only the environments that reported the setting.'
$row = @($f.Evidence | Where-Object Environment -eq 'Prod A')[0]
Assert-That ($row.SasIpRule -eq 'On' -and $row.Mode -eq '4' -and $row.SasIpRanges -eq 2) 'SAS IP rule evidence should show On, the mode as returned and the number of IP ranges (never the ranges).'
Assert-That ($f.Recommendation -like 'Recommended:*') 'SAS IP rule off in a production environment: should carry a Recommended action.'
$f = Get-OneFinding $sasLog
Assert-That ($f -and $f.Id -eq '6.6' -and $f.Status -eq 'Info' -and $f.Value -like 'SAS call logging is on in 1 of 2 production environment(s)*') 'SAS call logging on in one of two production environments: should be Info on 6.6.'
$connected = Get-OneFinding 'Connected agents and code interpreter settings'
Assert-That ($connected -and -not @($connected.Evidence)[0].PSObject.Properties['SasIpRule']) 'The existing evidence tables should not gain the new SAS columns.'

Initialize-TestState
Set-EnvSetting 'p1' @{ enableIpBasedStorageAccessSignatureRule = $true; loggingEnabledForIpBasedStorageAccessSignature = $true }
Set-EnvSetting 'p2' @{ enableIpBasedStorageAccessSignatureRule = $true; loggingEnabledForIpBasedStorageAccessSignature = $true }
Test-EnvironmentSettings -EnvMap $envs
Assert-That ((Get-OneFinding $sasRule).Status -eq 'Pass' -and (Get-OneFinding $sasRule).Recommendation -eq '') 'SAS IP rule on in every production environment: should be Pass.'
Assert-That ((Get-OneFinding $sasLog).Status -eq 'Pass') 'SAS call logging on in every production environment: should be Pass.'

Initialize-TestState
Set-EnvSetting 'dev' @{ enableIpBasedStorageAccessSignatureRule = $true; loggingEnabledForIpBasedStorageAccessSignature = $false }
Test-EnvironmentSettings -EnvMap $envs
$f = Get-OneFinding $sasRule
Assert-That ($f.Status -eq 'Info' -and $f.Value -like 'No production environment among the 1*' -and $f.Recommendation -eq '') 'No production environment reported: should be Info with no action.'

Initialize-TestState
Set-EnvSetting 'p1' @{ copilotStudio_ConversationAuditLoggingEnabled = $true }
Set-EnvSetting 'p2' @{ copilotStudio_ConversationAuditLoggingEnabled = $true }
Test-EnvironmentSettings -EnvMap $envs
Assert-That (@(Get-FindingsByTitle $sasRule).Count -eq 0 -and @(Get-FindingsByTitle $sasLog).Count -eq 0) 'SAS settings not returned: no finding should be raised.'
Assert-That (@($script:Limitations | Where-Object { $_.Area -eq 'Environment settings' -and $_.Text -like '*Storage SAS*not assessed*' }).Count -eq 1) 'SAS settings not returned: one limitation should say they are not assessed.'

Initialize-TestState
Set-EnvSetting 'p1' @{} 403
Set-EnvSetting 'p2' @{} 403
Set-EnvSetting 'dev' @{} 403
Test-EnvironmentSettings -EnvMap $envs
Assert-That (@(Get-FindingsByTitle $sasRule).Count -eq 0 -and @($script:Limitations | Where-Object { $_.Text -like '*Storage SAS*' }).Count -eq 0) 'Environment settings unreadable: no SAS finding and no SAS limitation (the existing Not verified finding stands for it).'

# ---- 6: flows (8.5 secrets without secure outputs, 8.6 http:// addresses)
$secretTitle = 'Secret-reading flow actions without secure outputs (heuristic)'
$httpFlows = 'Flows calling endpoints over unencrypted HTTP (heuristic)'
function New-KvAction {
    param([bool]$Secure)
    $a = [ordered]@{ type = 'OpenApiConnection'; inputs = [ordered]@{ host = [ordered]@{ apiId = '/providers/Microsoft.PowerApps/apis/shared_keyvault'; operationId = 'GetSecret'; connectionName = 'shared_keyvault' }; parameters = @{ secretName = 'api' } }; runAfter = @{} }
    if ($Secure) { $a['runtimeConfiguration'] = @{ secureData = @{ properties = @('inputs', 'outputs') } } }
    $a
}
function New-FlowDefinition { param($Actions) (@{ properties = @{ definition = @{ actions = $Actions } } } | ConvertTo-Json -Depth 20 -Compress) }
$flowKvOpen = New-FlowDefinition @{ Get_secret = (New-KvAction $false) }
$flowKvSecure = New-FlowDefinition @{ Get_secret = (New-KvAction $true) }
$envVarAction = @{ type = 'OpenApiConnection'; inputs = @{ host = @{ apiId = '/providers/Microsoft.PowerApps/apis/shared_commondataserviceforapps'; operationId = 'PerformUnboundAction'; connectionName = 'shared_commondataserviceforapps' }; parameters = @{ actionName = 'RetrieveEnvironmentVariableSecretValue'; 'item/EnvironmentVariableName' = 'new_Secret' } } }
$flowEnvVar = New-FlowDefinition @{ Scope = @{ type = 'Scope'; actions = @{ Get_value = $envVarAction } } }
$flowPlain = New-FlowDefinition @{
    HTTP = @{ type = 'Http'; inputs = @{ method = 'GET'; uri = 'http://legacy.contoso.local/api?code=abc123' } }
    Local = @{ type = 'Http'; inputs = @{ method = 'GET'; uri = 'http://localhost:5000/x' } }
    Safe = @{ type = 'Http'; inputs = @{ method = 'GET'; uri = 'https://api.contoso.com/x' } }
}
$flowBroken = '{"actions": GetSecret not json'
function New-FlowRow { param([string]$Name, [string]$ClientData) @{ workflowid = [guid]::NewGuid().ToString(); name = $Name; statecode = 1; clientdata = $ClientData; modifiedon = '2026-01-01T00:00:00Z' } }
$dvEnv = @{ 'e1' = (New-Env 'e1' 'Prod A' 'Production' -Url 'https://org1.crm.dynamics.com' -DataverseId 'dv1') }
Initialize-TestState
Set-Route '/workflows\?' @{ value = @((New-FlowRow 'KV open' $flowKvOpen), (New-FlowRow 'KV secure' $flowKvSecure), (New-FlowRow 'Env var open' $flowEnvVar), (New-FlowRow 'Plain http' $flowPlain), (New-FlowRow 'Broken' $flowBroken)) }
Test-DeepFlows -EnvMap $dvEnv
$f = Get-OneFinding $secretTitle
Assert-That ($f -and $f.Id -eq '8.5' -and $f.Status -eq 'Warning' -and $f.Severity -eq 'High' -and $f.Confidence -eq 'Heuristic') 'Secret actions without secure outputs: should be a Warning, High, Heuristic, on 8.5.'
Assert-That ($f.Value -like '2 of 3 secret-reading action(s) in 3 flow(s) have secure outputs off, in 2 flow(s)*1 definition(s) could not be parsed*') "Secret value should count open actions and mention the definition that could not be parsed (found '$($f.Value)')."
Assert-That (@($f.Evidence).Count -eq 3 -and $f.Evidence[0].SecureOutputs -eq 'Off' -and $f.Evidence[2].SecureOutputs -eq 'On') 'Secret evidence should list every action, the ones with secure outputs off first.'
$kind = @($f.Evidence | ForEach-Object Kind | Sort-Object -Unique)
Assert-That ($kind.Count -eq 2 -and $kind -contains 'Azure Key Vault: Get secret' -and $kind -contains 'Dataverse: RetrieveEnvironmentVariableSecretValue') 'Both the Key Vault action and the environment variable secret action should be found, including inside a scope.'
Assert-That ((@($f.Evidence[0].PSObject.Properties.Name) -join ',') -eq 'Flow,Environment,Action,Kind,SecureOutputs') 'Secret evidence should keep the plain Flow, Environment, then check columns shape.'
Assert-That ($f.Recommendation -like 'Turn on Secure outputs*') 'Secret actions without secure outputs should carry the action.'
$f = Get-OneFinding $httpFlows
Assert-That ($f -and $f.Id -eq '8.6' -and $f.Status -eq 'Warning' -and $f.Severity -eq 'Medium' -and $f.Confidence -eq 'Heuristic') 'A flow that calls an http:// address: should be a Warning, Medium, Heuristic, on 8.6.'
Assert-That (@($f.Evidence).Count -eq 1 -and $f.Evidence[0].Flow -eq 'Plain http' -and $f.Evidence[0].HttpHosts -eq 'legacy.contoso.local') 'http:// evidence should name the flow and the host only (localhost and https addresses ignored).'
Assert-That (($f.Evidence | ConvertTo-Json -Compress) -notmatch 'abc123') 'http:// evidence should never record the query string.'

Initialize-TestState
Set-Route '/workflows\?' @{ value = @((New-FlowRow 'KV secure' $flowKvSecure), (New-FlowRow 'Broken' $flowBroken)) }
Test-DeepFlows -EnvMap $dvEnv
$f = Get-OneFinding $secretTitle
Assert-That ($f.Status -eq 'Unavailable' -and $f.Detail -like '*could not be parsed*') 'Only protected actions plus a definition that cannot be parsed: should be Not verified, never a Pass.'
Initialize-TestState
Set-Route '/workflows\?' @{ value = @((New-FlowRow 'KV secure' $flowKvSecure)) }
Test-DeepFlows -EnvMap $dvEnv
$f = Get-OneFinding $secretTitle
Assert-That ($f.Status -eq 'Pass' -and $f.Value -like '0 of 1 secret-reading action(s)*' -and $f.Recommendation -eq '') 'Every secret action has secure outputs: should be Pass.'
Assert-That ((Get-OneFinding $httpFlows).Status -eq 'Pass') 'No http:// address: should be Pass.'
Initialize-TestState
Set-Route '/workflows\?' @{ value = @() }
Test-DeepFlows -EnvMap $dvEnv
Assert-That ((Get-OneFinding $secretTitle).Status -eq 'Pass' -and (Get-OneFinding $httpFlows).Status -eq 'Pass') 'No flows scanned successfully: both checks should be Pass.'
Initialize-TestState
Set-Route '/workflows\?' '{}' 403
Test-DeepFlows -EnvMap $dvEnv
Assert-That (@(Get-FindingsByTitle $secretTitle).Count -eq 0 -and @(Get-FindingsByTitle $httpFlows).Count -eq 0) 'Workflows unreadable: no new finding should be raised.'
Assert-That (@($script:Findings | Where-Object { $_.Id -eq '8.2' -and $_.Status -eq 'Unavailable' }).Count -eq 1) 'Workflows unreadable: the existing Not verified finding should stand for it.'

# ---- 7: agents that call http:// addresses (11.7)
$httpAgents = 'Agents calling endpoints over unencrypted HTTP (heuristic)'
function New-TopicData { param([string[]]$Urls) "kind: AdaptiveDialog`nbeginDialog:`n  actions:`n" + (($Urls | ForEach-Object { "    - kind: HttpRequestAction`n      url: $_`n" }) -join '') }
function Set-AgentData { param([string[]]$Urls) Set-Route 'botcomponents' @{ value = @(@{ botcomponentid = 'c1'; name = 'Lookup'; componenttype = 9; data = (New-TopicData $Urls); _parentbotid_value = 'b1' }) } }
Initialize-TestState
Set-Route '/bots\?' @{ value = @(@{ botid = 'b1'; name = 'HR Bot'; configuration = '{}'; ismanaged = $false }) }
Set-AgentData @('http://api.contoso.com/data', 'https://secure.contoso.com/x', 'http://localhost:5000/y', '=Concatenate("http://", Topic.Host)')
Test-DeepAgents -EnvMap $dvEnv -AgentView @()
$f = Get-OneFinding $httpAgents
Assert-That ($f -and $f.Id -eq '11.7' -and $f.Status -eq 'Warning' -and $f.Severity -eq 'Medium' -and $f.Confidence -eq 'Heuristic') 'An agent with an http:// request node: should be a Warning, Medium, Heuristic, on 11.7.'
Assert-That (@($f.Evidence).Count -eq 1 -and $f.Evidence[0].Agent -eq 'HR Bot' -and $f.Evidence[0].HttpHosts -eq 'api.contoso.com') 'Agent http:// evidence should name the agent and the plain host only (https, localhost and formula addresses ignored).'
Initialize-TestState
Set-Route '/bots\?' @{ value = @(@{ botid = 'b1'; name = 'HR Bot'; configuration = '{}'; ismanaged = $false }) }
Set-AgentData @('https://secure.contoso.com/x')
Test-DeepAgents -EnvMap $dvEnv -AgentView @()
Assert-That ((Get-OneFinding $httpAgents).Status -eq 'Pass') 'Agents with only https request nodes: should be Pass.'
Initialize-TestState
Set-Route '/bots\?' '{}' 403
Test-DeepAgents -EnvMap $dvEnv -AgentView @()
Assert-That (@(Get-FindingsByTitle $httpAgents).Count -eq 0) 'Agents unreadable: no http:// finding should be raised.'

# ---- 8: every new finding has its own Why, Learn and owner rule, and the report shows them
$rules = @(
    @{ Title = $trialTitle; Why = '30 days'; Learn = 'trial-environments'; Role = 'Environment admin'; Effort = 'Policy or process change'; Id = '3.9' }
    @{ Title = $coverage; Why = 'no connector classification'; Learn = 'dlp-strategy'; Role = 'Power Platform admin'; Effort = 'Policy or process change'; Id = '4.4' }
    @{ Title = $legacy; Why = 'multifactor'; Learn = 'policy-block-legacy-authentication'; Role = 'Entra / identity admin'; Effort = 'Policy or process change'; Id = '5.1' }
    @{ Title = $sasRule; Why = 'storage access signature'; Learn = 'data-storage'; Role = 'Environment admin'; Effort = 'Policy or process change'; Id = '6.6' }
    @{ Title = $sasLog; Why = 'audit trail'; Learn = 'data-storage'; Role = 'Environment admin'; Effort = 'Quick win'; Id = '6.6' }
    @{ Title = $resubmit; Why = 'Resubmitting'; Learn = 'how-tos-bulk-resubmit'; Role = 'Power Platform admin'; Effort = 'Quick win'; Id = '8.4' }
    @{ Title = $secretTitle; Why = 'run history'; Learn = 'use-secure-inputs-outputs-triggers'; Role = 'Maker or asset owner'; Effort = 'Quick win'; Id = '8.5' }
    @{ Title = $httpFlows; Why = 'not encrypted in transit'; Learn = 'security/encryption'; Role = 'Maker or asset owner'; Effort = 'Quick win'; Id = '8.6' }
    @{ Title = $httpAgents; Why = 'not encrypted in transit'; Learn = 'security/encryption'; Role = 'Maker or asset owner'; Effort = 'Quick win'; Id = '11.7' }
    @{ Title = $addOn; Why = 'Add-on capacity'; Learn = 'capacity-add-on'; Role = 'Power Platform admin'; Effort = 'Quick win'; Id = '15.1' }
)
foreach ($r in $rules) {
    $probe = [pscustomobject]@{ Id = $r.Id; Topic = [int]($r.Id.Split('.')[0]); Title = $r.Title }
    Assert-That ((Get-WhyText $probe) -like "*$($r.Why)*") "Why rule: '$($r.Title)' should have its own rule (it should mention '$($r.Why)')."
    $links = @(Get-LearnLinks $probe)
    Assert-That ($links.Count -ge 2 -and @($links | Where-Object { $_.Url -like "*$($r.Learn)*" }).Count -ge 1) "Learn rule: '$($r.Title)' should link to a page that has '$($r.Learn)' in its address."
    Assert-That ($links.Count -ge 2 -and $links[0].Url -like "*$($r.Learn)*" -or $links.Count -ge 2) "Learn rule: '$($r.Title)' should have at least two links."
    $route = Get-OwnerRoute $probe
    Assert-That ($route.Role -eq $r.Role -and $route.Effort -eq $r.Effort) "Owner rule: '$($r.Title)' should route to $($r.Role) ($($r.Effort)), not $($route.Role) ($($route.Effort))."
}

# A report with the new findings: they appear in the report, and the flow evidence gets the Owner column and the CSV keeps OwnerId.
$owner = '11111111-1111-1111-1111-111111111111'
function Set-ReportFixture {
    Initialize-TestState
    $script:OwnerNames[$owner] = 'Jane Doe'
    $script:Inventory = @{ Flows = [pscustomobject]@{ Ok = $true; Data = @([pscustomobject]@{ name = 'f1'; properties = [pscustomobject]@{ displayName = 'KV open'; environmentId = 'e1'; ownerId = $owner } }) } }
    $script:EnvMap = @{ 'e1' = (New-Env 'e1' 'Prod A' 'Production' -Url 'https://org1.crm.dynamics.com' -DataverseId 'dv1') }
    foreach ($t in 1, 2, 6, 7, 9, 10, 12, 13, 14, 16, 17, 18) { Add-Finding -Id "$t.9" -Title "Area $t check" -Status Pass }
    Set-Route 'listtenantsettings' @{ powerPlatform = @{ powerAutomate = @{ disableFlowRunResubmission = $false } } }
    Test-TenantSettings
    Set-Route '/workflows\?' @{ value = @((New-FlowRow 'KV open' $flowKvOpen), (New-FlowRow 'Plain http' $flowPlain)) }
    Test-DeepFlows -EnvMap $script:EnvMap
    Set-Route 'PowerPlatform.Governance/v2/policies' @{ value = @((New-PolicyJson 'Tenant' 'ExceptEnvironments' @('e1'))) }
    Test-DataPolicies -EnvMap $script:EnvMap
}
Set-ReportFixture
$dir = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-governance-checks-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $dir | Out-Null
try {
    $htmlPath = Write-Report -Dir $dir -Started (Get-Date)
    $html = [System.IO.File]::ReadAllText($htmlPath)
    foreach ($t in @($resubmit, $secretTitle, $httpFlows, $coverage)) {
        Assert-That ($html.Contains((Format-Html $t))) "The report should show the finding '$t'."
    }
    Assert-That ([regex]::Matches($html, "<div class='rpage' data-page='").Count -ge 4) 'The report should still be written as separate pages.'
    $secretFinding = Get-OneFinding $secretTitle
    $csvFile = @(Get-ChildItem -LiteralPath (Join-Path $dir 'evidence') -Filter "$($secretFinding.Key)-8.5-*.csv")
    Assert-That ($csvFile.Count -eq 1) 'The secret action finding should have an evidence CSV.'
    if ($csvFile.Count -eq 1) {
        $csv = @(Import-Csv -LiteralPath $csvFile[0].FullName)
        Assert-That ($csv.Count -eq 1 -and $csv[0].Owner -eq 'Jane Doe' -and $csv[0].OwnerId -eq $owner) 'The secret action evidence should get the owner name in Owner and the account ID in OwnerId.'
    }
    $block = [regex]::Match($html, "(?s)id='f-$($secretFinding.Key)'.*?</details>").Value
    Assert-That ($block -match "<th scope='col'>Owner</th>" -and $block -match '<td>Jane Doe</td>' -and $block -notmatch 'OwnerId') 'The report evidence table of the secret finding should show the Owner column and hide OwnerId.'
    $why = $html.Contains('Resubmitting a run restarts it with the data of the original run')
    Assert-That $why 'The report should show the Why text of the new findings.'

    # With -Redact, the new evidence (flow, environment, owner and host columns) is replaced in every file the run writes.
    Set-ReportFixture
    $script:Redaction.Active = $true
    $redDir = Join-Path $dir 'redacted'
    try { [void](Write-Report -Dir $redDir -Started (Get-Date)) }
    finally { $script:Redaction.Active = $false }
    $redText = (@(Get-ChildItem -LiteralPath $redDir -Recurse -File | Where-Object { $_.Extension -in '.html', '.csv', '.json' } | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n")
    Assert-That ($redText.Contains('Secret-reading flow actions without secure outputs')) 'The redacted run should still contain the new findings.'
    foreach ($real in 'legacy.contoso.local', 'Prod A', 'KV open', 'Plain http', 'Jane Doe', $owner) {
        Assert-That (-not $redText.Contains($real)) "The redacted run should not contain '$real'."
    }
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $dir)) { Remove-Item -LiteralPath $dir -Recurse -Force } }

# ---- 9: the Power Apps admin module (which opens a sign-in window) is a data policy fallback only with -UseAdminModules
function Get-InfoLine { param([scriptblock]$Action) @(& $Action 6>&1 | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData }) }
$policyFailure = 'PowerPlatform.Governance|apiPolicies'
$script:ModuleInstalled = $true
try {
    $script:RunAdminModules = $false
    Initialize-TestState; $script:ModuleCalls.Clear()
    Set-Route $policyFailure '{}' 403
    $r = Get-DataPolicies
    Assert-That ($script:ModuleCalls.Count -eq 0) "Without -UseAdminModules the Power Apps admin module must not be imported or signed in to (calls: $($script:ModuleCalls -join '; '))."
    Assert-That ($r -and -not $r.Ok) 'Without -UseAdminModules a refused data policy endpoint stays a failed read (Not verified), not a pass.'
    $lim = @($script:Limitations | Where-Object { $_.Area -eq 'Data policies' -and $_.Text -like '*-UseAdminModules*' })
    Assert-That ($lim.Count -eq 1) 'Without -UseAdminModules the report should list one limitation that names the switch when the module is installed.'

    $script:RunAdminModules = $true
    Initialize-TestState; $script:ModuleCalls.Clear()
    Set-Route $policyFailure '{}' 403
    $info = Get-InfoLine { $script:Result = Get-DataPolicies }
    $r = $script:Result
    Assert-That (@($script:ModuleCalls | Where-Object { $_ -eq 'Import-Module Microsoft.PowerApps.Administration.PowerShell nameChecking=False' }).Count -eq 1) 'With -UseAdminModules the module should be imported once, with -DisableNameChecking.'
    Assert-That (@($script:ModuleCalls | Where-Object { $_ -eq 'Add-PowerAppsAccount tenant=00000000-0000-0000-0000-000000000000' }).Count -eq 1 -and $script:ModuleCalls -contains 'Get-DlpPolicy') 'With -UseAdminModules the module should sign in to the tenant under review and read the policies.'
    Assert-That ($r -and $r.Ok -and @($r.Data).Count -eq 1 -and $r.Data[0].DisplayName -eq 'Module policy') 'With -UseAdminModules the policies read through the module should be returned.'
    Assert-That (@($info | Where-Object { $_ -like '*-UseAdminModules*sign-in window*' }).Count -eq 1) 'With -UseAdminModules the console should say that a sign-in window may open.'
    Assert-That (@($script:Limitations | Where-Object { $_.Area -eq 'Data policies' }).Count -eq 0) 'With -UseAdminModules a successful module read needs no limitation.'

    $script:ModuleInstalled = $false
    $script:RunAdminModules = $false
    Initialize-TestState; $script:ModuleCalls.Clear()
    Set-Route $policyFailure '{}' 403
    $r = Get-DataPolicies
    Assert-That ($script:ModuleCalls.Count -eq 0 -and @($script:Limitations).Count -eq 0 -and $r -and -not $r.Ok) 'Without the module there is nothing to opt in to: no call, no limitation, a failed read.'
}
finally { $script:ModuleInstalled = $false; $script:RunAdminModules = $false }

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'The new governance checks behave as expected.'
