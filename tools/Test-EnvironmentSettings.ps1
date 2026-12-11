<#
.SYNOPSIS
    Checks the AI feature settings finding (9.6) that reads the environment management settings call, against made-up tenant answers.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every HTTP call with made-up JSON and runs the real Test-EnvironmentSettings, so the real
    Invoke-Api parsing is tested. It covers:
      1. settings returned: an informational finding with one evidence row per environment and setting (Booleans as On or Off, strings as returned, empty values and
         the settings other checks already read left out), the counts in its value, and the findings that already used the call (14.1, 11.8, 7.5, 7.9) unchanged;
      2. no AI feature setting returned for any environment: no finding, and a limitation;
      3. the call refused (HTTP 403) for every environment: Not verified (14.1) and no AI finding; refused for one environment: the other one is listed and the
         finding says one environment was not readable;
      4. the finding has its own Why and Learn text and the generic owner route, and the report shows it;
      5. with -Redact, the environment names and the identifiers inside a setting value are replaced in every file the run writes.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.

.PARAMETER KeepReportPath
    Folder to write the report to (and keep) so you can open it in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-EnvironmentSettings.ps1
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
    $script:OwnerNames.Clear(); $script:OwnerUpns.Clear(); $script:OwnerLookupFailed = $false
    $script:Inventory = $null
}
function Get-AiFinding { @($script:Findings | Where-Object { $_.Id -eq '9.6' -and $_.Title -like 'AI feature settings in environments*' }) }
function Get-OneFinding { param([string]$Id) @($script:Findings | Where-Object { $_.Id -eq $Id })[0] }
function New-Env {
    param([string]$Id, [string]$Name, [string]$Type, [string]$Url = '', [string]$DataverseId = '')
    [pscustomobject]@{
        Id = $Id; Name = $Name; Type = $Type; IsManaged = $false; GroupId = ''; Group = ''; Location = ''; CreatedAt = '2026-01-01'; LastModifiedAt = ''; SecurityGroupId = ''; State = 'Ready'; Geo = ''
        Url = $Url; DataverseId = $DataverseId; Retention = ''; Cmk = $false; Vnet = $false; ProtectionLevel = ''; AzureRegion = ''; CreatedById = ''; CreatedByType = ''; AdminMode = ''
        Apps = 0; Flows = 0; Agents = 0; Sites = 0; InMgmtApi = $true
    }
}
function Set-TwoEnvironments {
    $script:EnvMap = @{
        'env-prod' = (New-Env 'env-prod' 'Contoso Prod' 'Production' -Url 'https://contosoprod.crm.dynamics.com' -DataverseId 'dv-prod')
        'env-test' = (New-Env 'env-test' 'Contoso Test' 'Sandbox' -Url 'https://contosotest.crm.dynamics.com' -DataverseId 'dv-test')
    }
}

$siteGuid = '8a1f2c3d-1111-2222-3333-444455556666'
$prodSettings = @{ objectResult = @(@{
            id = 'env-prod'
            copilotStudio_ConversationAuditLoggingEnabled = $true; copilotStudio_ConnectedAgents = $true; copilotStudio_CodeInterpreter = $false
            powerApps_AllowCodeApps = $true; powerPages_AllowNonProdPublicSites = 'false'
            powerApps_ChartVisualization = $true; powerApps_CopilotChat = $true; powerApps_NLSearch = $false
            d365CustomerService_AIAgents = $false; d365CustomerService_Copilot = $true
            powerPages_AllowSiteCopilotForSites = 'AllSites'; powerPages_AllowMakerCopilotsForNewSites = ''
        }) }
$testSettings = @{ objectResult = @(@{
            id = 'env-test'
            copilotStudio_ConversationAuditLoggingEnabled = $false
            powerApps_CopilotChat = $false; powerApps_FormPredictSmartPaste = $true
            powerPages_AllowProDevCopilotsForSites = "AllSitesExcept $siteGuid"
        }) }
$auditOnly = @{ objectResult = @(@{ copilotStudio_ConversationAuditLoggingEnabled = $true; powerApps_AllowCodeApps = $false }) }

# ---- 1: settings returned
Initialize-TestState
Set-TwoEnvironments
Set-Route 'environments/env-prod/settings' $prodSettings
Set-Route 'environments/env-test/settings' $testSettings
Test-EnvironmentSettings -EnvMap $script:EnvMap
$ai = @(Get-AiFinding)
Assert-That ($ai.Count -eq 1) 'Settings returned: there should be exactly one AI feature finding.'
$f = $ai[0]
Assert-That ($f -and $f.Id -eq '9.6' -and $f.Status -eq 'Info') 'The AI feature finding should be Info on 9.6 (no pass or fail: each customer decides).'
Assert-That ($f.Recommendation -like 'Recommended:*' -and $f.Detail -like '*preview*') 'The AI feature finding should carry a Recommended action and say the call is a preview.'
Assert-That ($f.Source -eq 'api.powerplatform.com environmentmanagement/environments/{id}/settings') 'The AI feature finding should name the environment management settings call as its source.'
Assert-That ($f.Value -eq '2 environment(s) returned AI feature settings: Power Apps features are on in 2, Dynamics 365 Customer Service Copilot or AI agents are on in 1, Power Pages Copilot settings were returned for 2') "The value should count environments per product (got: $($f.Value))."
$rows = @($f.Evidence)
Assert-That ($rows.Count -eq 9) "There should be one evidence row per reported setting (expected 9, got $($rows.Count))."
Assert-That ($rows.Count -gt 0 -and (@($rows[0].PSObject.Properties.Name) -join ',') -eq 'Environment,Type,Product,Setting,Value') 'The evidence columns should be Environment, Type, Product, Setting, Value.'
$setting = { param($env, $name) @($rows | Where-Object { $_.Environment -eq $env -and $_.Setting -eq $name })[0] }
Assert-That ((& $setting 'Contoso Prod' 'powerApps_CopilotChat').Value -eq 'On') 'A true Boolean should show as On.'
Assert-That ((& $setting 'Contoso Prod' 'powerApps_NLSearch').Value -eq 'Off') 'A false Boolean should show as Off.'
Assert-That ((& $setting 'Contoso Prod' 'd365CustomerService_Copilot').Product -eq 'Dynamics 365 Customer Service') 'A Customer Service setting should be listed under Dynamics 365 Customer Service.'
Assert-That ((& $setting 'Contoso Prod' 'powerPages_AllowSiteCopilotForSites').Value -eq 'AllSites') 'A Power Pages string should show as returned.'
Assert-That ($null -eq (& $setting 'Contoso Prod' 'powerPages_AllowMakerCopilotsForNewSites')) 'An empty value should not be listed.'
Assert-That (@($rows | Where-Object { $_.Setting -in @('powerApps_AllowCodeApps', 'powerPages_AllowNonProdPublicSites', 'copilotStudio_ConnectedAgents') }).Count -eq 0) 'Settings that other checks read should not be repeated.'
Assert-That ((@($rows | Where-Object { $_.Environment -eq 'Contoso Test' }).Count) -eq 3) 'The sandbox should have three evidence rows.'
# The findings that already used the call keep their results.
Assert-That ((Get-OneFinding '14.1').Status -eq 'Fail' -and (Get-OneFinding '14.1').Value -eq 'Disabled in 1 of 2 environments') '14.1 should be unchanged (Fail: audit logging is off in the sandbox).'
Assert-That ((Get-OneFinding '11.8').Value -eq 'Connected agents enabled in 1 environment(s); code interpreter enabled in 0') '11.8 should be unchanged.'
Assert-That ((Get-OneFinding '7.5').Value -eq '1 environment(s) allow code apps' -and (Get-OneFinding '7.9').Status -eq 'Pass') '7.5 and 7.9 should be unchanged.'
Assert-That (@($script:Limitations | Where-Object { $_.Text -like 'None of the*' }).Count -eq 0) 'No limitation is expected when settings are returned.'
Assert-That (@($script:ApiLog | Where-Object { $_.Name -like 'EnvironmentManagement: settings*' }).Count -eq 2) 'The call should be made once per environment, with no new call.'

# ---- 2: no AI feature setting returned
Initialize-TestState
Set-TwoEnvironments
Set-Route 'environments/.*/settings' $auditOnly
Test-EnvironmentSettings -EnvMap $script:EnvMap
Assert-That (@(Get-AiFinding).Count -eq 0) 'Nothing returned: there should be no AI feature finding.'
Assert-That (@($script:Limitations | Where-Object { $_.Area -eq 'Environment settings' -and $_.Text -like 'None of the 2 environments*' }).Count -eq 1) 'Nothing returned: a limitation should say so.'
Assert-That ((Get-OneFinding '14.1').Status -eq 'Pass') 'Nothing returned: 14.1 should still be evaluated.'

# ---- 3: refused for every environment, and for one environment
Initialize-TestState
Set-TwoEnvironments
Set-Route 'environments/.*/settings' @{} 403
Test-EnvironmentSettings -EnvMap $script:EnvMap
Assert-That (@(Get-AiFinding).Count -eq 0) 'Refused everywhere: there should be no AI feature finding.'
Assert-That ((Get-OneFinding '14.1').Status -eq 'Unavailable') 'Refused everywhere: 14.1 should be Not verified.'
Assert-That (@($script:Limitations | Where-Object { $_.Text -like '*AI feature settings*' }).Count -eq 1) 'Refused everywhere: the limitation should name the AI feature settings.'

Initialize-TestState
Set-TwoEnvironments
Set-Route 'environments/env-prod/settings' $prodSettings
Set-Route 'environments/env-test/settings' @{} 403
Test-EnvironmentSettings -EnvMap $script:EnvMap
$f = @(Get-AiFinding)[0]
Assert-That ($f -and $f.Value.EndsWith('(1 environment(s) not readable)')) 'Refused for one environment: the value should say one environment was not readable.'
Assert-That ($f -and @($f.Evidence | Where-Object { $_.Environment -eq 'Contoso Test' }).Count -eq 0 -and @($f.Evidence).Count -eq 6) 'Refused for one environment: only the readable environment should be listed.'

# ---- 4: Why, Learn and owner rules, and the report
$title = 'AI feature settings in environments (Power Apps, Dynamics 365 Customer Service, Power Pages)'
$probe = [pscustomobject]@{ Id = '9.6'; Title = $title; Topic = 9 }
$other = [pscustomobject]@{ Id = '9.6'; Title = 'Environment group rule: Copilot'; Topic = 9 }
Assert-That ((Get-WhyText $probe) -like '*on or off on purpose*') 'The finding should have its own Why text.'
Assert-That ((Get-WhyText $other) -like 'Environment group rules for Copilot settings*') 'The other 9.6 findings should keep the generic Why text.'
$links = @(Get-LearnLinks $probe)
Assert-That ($links.Count -eq 3 -and $links[0].Url -eq 'https://learn.microsoft.com/en-us/power-platform/admin/copilot/copilot-hub' -and $links[1].Url -eq 'https://learn.microsoft.com/en-us/power-pages/admin/copilot-hub' -and $links[2].Url -eq 'https://learn.microsoft.com/en-us/dynamics365/customer-service/administer/configure-copilot-features') 'The finding should link the three Copilot hub and Customer Service pages.'
Assert-That ((@(Get-LearnLinks $other)[0].Url) -like '*environment-groups-rules') 'The other 9.6 findings should keep their Learn links.'
$route = Get-OwnerRoute $probe
Assert-That ($route.Role -eq 'Power Platform admin' -and $route.Effort -eq 'Policy or process change') 'The finding should route to the Power Platform admin as a policy or process change.'

function Set-ReportFixture {
    Initialize-TestState
    $script:EnvMap = @{
        'env-prod' = (New-Env 'env-prod' 'Contoso Prod' 'Production' -Url 'https://contosoprod.crm.dynamics.com' -DataverseId 'dv-prod')
        'env-test' = (New-Env 'env-test' 'Contoso Test' 'Sandbox' -Url 'https://contosotest.crm.dynamics.com' -DataverseId 'dv-test')
    }
    foreach ($t in 1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.9" -Title "Area $t check" -Status Pass }
    Set-Route 'environments/env-prod/settings' $prodSettings
    Set-Route 'environments/env-test/settings' $testSettings
    Test-EnvironmentSettings -EnvMap $script:EnvMap
}
Set-ReportFixture
$dir = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-environment-settings-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $dir | Out-Null
try {
    $htmlPath = Write-Report -Dir $dir -Started (Get-Date)
    $html = [System.IO.File]::ReadAllText($htmlPath)
    Assert-That ($html.Contains((Format-Html $title))) 'The report should show the AI feature finding.'
    Assert-That ($html.Contains('on or off on purpose for the data it holds')) 'The report should show the Why text of the AI feature finding.'
    Assert-That ($html.Contains('https://learn.microsoft.com/en-us/power-pages/admin/copilot-hub')) 'The report should show the Learn links of the AI feature finding.'
    $aiFinding = @(Get-AiFinding)
    $key = if ($aiFinding.Count -gt 0) { $aiFinding[0].Key } else { 'none' }
    $csvFile = @(Get-ChildItem -LiteralPath (Join-Path $dir 'evidence') -Filter "$key-9.6-*.csv")
    Assert-That ($csvFile.Count -eq 1) 'The AI feature finding should have an evidence CSV.'
    if ($csvFile.Count -eq 1) {
        $csv = @(Import-Csv -LiteralPath $csvFile[0].FullName)
        Assert-That ($csv.Count -eq 9 -and (@($csv[0].PSObject.Properties.Name) -join ',') -eq 'Environment,Type,Product,Setting,Value') 'The evidence CSV should hold the nine rows and keep the five columns (no owner column).'
    }

    # With -Redact, environment names and identifiers inside a setting value are replaced in every file the run writes.
    Set-ReportFixture
    $script:Redaction.Active = $true
    $redDir = Join-Path $dir 'redacted'
    try { [void](Write-Report -Dir $redDir -Started (Get-Date)) }
    finally { $script:Redaction.Active = $false }
    $redText = (@(Get-ChildItem -LiteralPath $redDir -Recurse -File | Where-Object { $_.Extension -in '.html', '.csv', '.json' } | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n")
    Assert-That ($redText.Contains('AI feature settings in environments')) 'The redacted run should still contain the AI feature finding.'
    Assert-That ($redText.Contains('powerApps_CopilotChat')) 'The redacted run should keep the setting names.'
    foreach ($real in 'Contoso Prod', 'Contoso Test', 'contosoprod', $siteGuid) {
        Assert-That (-not $redText.Contains($real)) "The redacted run should not contain '$real'."
    }
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $dir)) { Remove-Item -LiteralPath $dir -Recurse -Force } }

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'The AI feature settings finding behaves as expected.'
