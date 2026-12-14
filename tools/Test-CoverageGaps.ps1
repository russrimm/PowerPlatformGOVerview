<#
.SYNOPSIS
    Checks the "getting more coverage" summary: Not verified findings grouped by what blocked them, with one thing to do for each group.
.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE) and checks, with made-up findings and API log rows, that:
      1. Not verified findings are grouped by service and cause (permission denied with the permission the service named, not available, skipped by a switch,
         no token, a check that stopped), that a finding that only says "could not be read" takes the cause of the refused calls of its service, that the group
         that adds the most coverage comes first and that every group names one thing to do;
      2. other statuses are ignored, and text from a response or a finding never reaches the summary except as a permission name;
      3. the console prints the five groups that add the most, a line for the rest and the pointer to the report, and nothing when nothing is Not verified;
      4. the HTML appendix, the Word appendix and run-summary.json (CoverageGaps) carry the same groups, with and without -Redact, and carry none
         when every check could be verified;
      5. an answer the service documents (the Advisor HTTP 400 for a recommendation with no resource list) stays in api-log.csv exactly as answered, with the
         same nine columns, but run-summary.json (Api.Expected), the HTML and Word Data collection health text explain it instead of counting it as failed.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them. Without it the files are written to a temporary folder and deleted.
.EXAMPLE
    .\tools\Test-CoverageGaps.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath -SkipDrift -Format 'Html', 'Docx' 3>$null
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# The two functions that reach the network: every call answers with nothing.
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

function New-Refusal {
    param([int]$Status, [string]$Message = '')
    [pscustomobject]@{ Ok = $false; Status = $Status; Error = $Message; Data = $null; Truncated = $false }
}
function Add-FailedCall {
    param([string]$Endpoint, [int]$Status, [string]$Message = 'The service returned no error details.')
    [void]$script:ApiLog.Add([pscustomobject]@{ Name = 'call'; Method = 'GET'; Endpoint = $Endpoint; Status = $Status; Ok = $false; Ms = 5; Rows = 0; Error = $Message; RequestId = '' })
}
function Reset-State {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Usage.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:OwnerLookupFailed = $false; $script:AgentView = @(); $script:EnvMap = @{}; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @(); $script:CoverageGaps = @()
}
function Add-AreaFindings {
    # The Start here and Scorecard sections link to the findings of each area, so every area needs one.
    foreach ($t in 1, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.9" -Title "Area $t check" -Status Pass }
}

$pp = $PowerPlatformApiHost
$graphSrc = "$GraphHost (Microsoft Graph)"

# ---- 1. grouping, cause, one action and order
Reset-State
Add-Unavailable '2.5' 'Cross-tenant connection reports' (New-Refusal 403 'InsufficientDelegatedPermissions: Application missing required delegated permissions: Governance.CrossTenantConnectionReports.Read') "$pp governance/crossTenantConnectionReports"
Add-Unavailable '3.8' 'Environment security groups' (New-Refusal 403 'InsufficientDelegatedPermissions: Application missing required delegated permissions: EnvironmentManagement.Environments.Read') "$pp resourcequery + environmentmanagement"
Add-Unavailable '2.1' 'Admin role members' (New-Refusal 403) $graphSrc
Add-Unavailable '5.8' 'Owner lookup (orphaned assets)' (New-Refusal 403) "$GraphHost directoryObjects/getByIds (owner lookup)"
Add-Unavailable '18.6' 'Copilot credit consumption by agent' (New-Refusal 404 'NotFound: The route was not found.') "$pp licensing/entitlements/MCSMessages/resources (entitlement insight)"
Add-Unavailable '1.7' 'Microsoft 365 agent catalog' (New-Refusal 0 "No access token for https://$GraphHost") "$GraphHost /v1.0/copilot/admin/catalog/packages (Microsoft Graph)"
Add-Finding -Id '4.1' -Title 'Data policies' -Status Unavailable -Detail 'Skipped (-SkipLegacyApis).' -Source "$BapApiHost data policies (best effort; no api.powerplatform.com equivalent)"
Add-Finding -Id '2.3' -Title 'Tenant settings' -Status Unavailable -Detail 'Skipped (-SkipLegacyApis). No api.powerplatform.com endpoint exists for tenant settings.' -Source $BapApiHost
Add-Finding -Id '7.4' -Title 'Check failed: apps, flows, Power Pages' -Status Unavailable -Detail 'Something broke.' -Source 'script'
Add-Finding -Id '18.1' -Title 'Advisor usage data' -Status Unavailable -Detail 'No advisor recommendation data was returned.' -Source "$pp analytics/advisorRecommendations (usage-based scenarios)"
foreach ($d in @(@('6.1', 'Interactive System Administrators per environment'), @('5.4', 'Application users and the roles they hold'), @('8.6', 'Dataverse service endpoints and webhooks'))) {
    Add-Finding -Id $d[0] -Title $d[1] -Status Unavailable -Source 'Dataverse Web API per environment (needs access to each environment)' -Detail 'The data could not be read in any of the 3 accessible environment(s). Needs a Dataverse role that can read it.'
}
Add-FailedCall 'https://contoso.crm.dynamics.com/api/data/v9.2/roles' 403
Add-FailedCall 'https://fabrikam.crm.dynamics.com/api/data/v9.2/roles' 403
Add-FailedCall 'https://fabrikam.crm.dynamics.com/api/data/v9.2/systemusers' 500
# Statuses that are not Not verified are ignored.
Add-Finding -Id '9.1' -Title 'Agents' -Status Fail -Detail 'HTTP 403 Forbidden - not a refusal'
Add-Finding -Id '9.2' -Title 'Agents' -Status Warning
Add-Finding -Id '9.3' -Title 'Agents' -Status Info
Add-AreaFindings

$unavailable = @($script:Findings | Where-Object { $_.Status -eq 'Unavailable' }).Count
$gaps = @(Get-CoverageGap)
Assert-That ($gaps.Count -eq 9) "Expected 9 groups of Not verified findings; got $($gaps.Count): $(@($gaps | ForEach-Object { "$($_.Service) / $($_.Cause)" }) -join ' | ')."
$sum = 0; foreach ($g in $gaps) { $sum += [int]$g.Findings }
Assert-That ($sum -eq $unavailable) "Every Not verified finding should be in exactly one group (groups hold $sum of $unavailable)."
Assert-That (@($gaps | ForEach-Object { $_.Rank }) -join ',' -eq (1..$gaps.Count -join ',')) 'Ranks should be 1, 2, 3 and so on.'
$counts = @($gaps | ForEach-Object { [int]$_.Findings })
Assert-That (@($counts | Sort-Object -Descending) -join ',' -eq ($counts -join ',')) "The group that adds the most coverage should come first (counts $($counts -join ', '))."
foreach ($g in $gaps) { Assert-That ([bool]$g.WhatToDo -and [bool]$g.Cause -and [bool]$g.Service -and $g.CheckIds.Count -ge 1) "Group $($g.Rank) needs a service, a cause, a single action and the checks it affects." }

$dv = @($gaps | Where-Object { $_.Service -eq 'Dataverse (per environment)' })
Assert-That ($dv.Count -eq 1 -and $dv[0].Rank -eq 1 -and $dv[0].Findings -eq 3) 'The three Dataverse findings should be one group, and the largest one comes first.'
if ($dv.Count -eq 1) {
    Assert-That ($dv[0].Cause -ceq 'Permission denied (403)') "A Dataverse finding that only says it could not be read should take the status of the refused Dataverse calls (got '$($dv[0].Cause)')."
    Assert-That (($dv[0].CheckIds -join ',') -ceq '5.4,6.1,8.6') "Check IDs should be sorted as numbers (got $($dv[0].CheckIds -join ',')); the Checks text should list them."
    Assert-That ($dv[0].Checks -ceq '5.4, 6.1, 8.6') "The Checks text should be '5.4, 6.1, 8.6' (got '$($dv[0].Checks)')."
    Assert-That ($dv[0].WhatToDo -like '*security role*') 'The Dataverse action should say to add a security role.'
}
$ct = @($gaps | Where-Object { $_.Cause -like '*Governance.CrossTenantConnectionReports.Read*' })
$em = @($gaps | Where-Object { $_.Cause -like '*EnvironmentManagement.Environments.Read*' })
Assert-That ($ct.Count -eq 1 -and $em.Count -eq 1 -and $ct[0].Rank -ne $em[0].Rank) 'Two refusals that name different permissions are two groups, each naming its permission.'
if ($ct.Count -eq 1) {
    Assert-That ($ct[0].Service -ceq 'Power Platform API' -and $ct[0].WhatToDo -like '*Governance.CrossTenantConnectionReports.Read*' -and $ct[0].WhatToDo -like '*admin consent*') 'The action for a named permission should name it and say to grant consent.'
    Assert-That (($ct[0].CheckIds -join ',') -eq '2.5') 'The cross-tenant group should list check 2.5.'
}
$graph = @($gaps | Where-Object { $_.Service -eq 'Microsoft Graph' -and $_.Cause -ceq 'Permission denied (403)' })
Assert-That ($graph.Count -eq 1 -and $graph[0].Findings -eq 2 -and (($graph[0].CheckIds -join ',') -ceq '2.1,5.8') -and $graph[0].WhatToDo -like '*directory read rights*') 'Two Graph refusals without a named permission should be one group with the Graph action.'
$skip = @($gaps | Where-Object { $_.Service -eq 'Skipped by a switch' })
Assert-That ($skip.Count -eq 1 -and $skip[0].Findings -eq 2 -and $skip[0].Cause -ceq 'Skipped with -SkipLegacyApis' -and $skip[0].WhatToDo -like '*without -SkipLegacyApis*') 'Findings skipped by a switch should be one group that says which switch to leave out.'
$nf = @($gaps | Where-Object { $_.Cause -like 'Endpoint or feature not available (404)*' })
Assert-That ($nf.Count -eq 1 -and $nf[0].WhatToDo -like '*Preview endpoint*' -and $nf[0].CheckIds -contains '18.6') 'A 404 should be its own group with the preview endpoint action.'
$nt = @($gaps | Where-Object { $_.Cause -like 'No access token*' })
Assert-That ($nt.Count -eq 1 -and $nt[0].Service -ceq 'Microsoft Graph' -and $nt[0].WhatToDo -like '*No token for this resource*') 'A service with no token should be its own group.'
$sc = @($gaps | Where-Object { $_.Service -ceq 'The script' })
Assert-That ($sc.Count -eq 1 -and $sc[0].Cause -ceq 'A check stopped with an error' -and $sc[0].WhatToDo -like '*api-log.csv*') 'A check that stopped is its own group.'
$other = @($gaps | Where-Object { $_.Cause -like 'Not available (see each finding)*' })
Assert-That ($other.Count -eq 1 -and $other[0].Service -ceq 'Power Platform API' -and $other[0].WhatToDo -like 'Read the Detail*') 'A finding with no refused call behind it should say to read its Detail.'

# ---- 2. text from a response or a finding never reaches the summary, except as a permission name
Reset-State
Add-Finding -Id '9.4' -Title 'Hostile' -Status Unavailable -Source "$pp resourcequery" -Detail 'HTTP 403 Forbidden - <script>alert(1)</script> missing required delegated permissions: Evil.Perm "><img src=x onerror=alert(1)>'
Add-Finding -Id '9.5' -Title 'Hostile' -Status Unavailable -Source "$graphSrc <script>x</script>" -Detail "HTTP 500 Internal Server Error - <b>contoso-secret-name</b> tok-SECRET-123"
Add-AreaFindings
$hostile = @(Get-CoverageGap)
$text = ($hostile | ForEach-Object { "$($_.Service) $($_.Cause) $($_.Checks) $($_.WhatToDo)" }) -join "`n"
Assert-That ($text -notmatch '[<>]|onerror|contoso-secret-name|tok-SECRET') "Text of a finding must not reach the summary (got: $text)."
Assert-That ($text -match 'Evil\.Perm') 'A permission name in the service message is allowed in the summary.'

# ---- 3. the console
Reset-State
$services = @('Power Platform API', 'Microsoft Graph', 'Business Application Platform (BAP)')
$i = 0
foreach ($status in 401, 403, 404, 429, 500, 503, 400) {
    $i++
    Add-Unavailable "1.$i" "Check 1.$i" (New-Refusal $status "message $status") "$pp resourcequery"
}
Add-FailedCall "https://$pp/resourcequery/x" 403
Add-AreaFindings
$many = @(Get-CoverageGap)
Assert-That ($many.Count -eq 7) "Seven different statuses should be seven groups (got $($many.Count))."
$lines = @(Write-CoverageGapSummary $many 6>&1 | ForEach-Object { [string]$_ })
$numbered = @($lines | Where-Object { $_ -match '^\s+\d+\. ' })
Assert-That ($numbered.Count -eq 5) "The console should print five groups, each starting on a numbered line (got $($numbered.Count) of $($lines.Count) lines)."
Assert-That ($lines[0] -ceq '  Not verified: 7 findings in 7 groups. Fixing the first ones adds the most coverage:') "The heading should count the findings and the groups, in the plural (got '$($lines[0])')."
Assert-That ($numbered[0] -match '^\s+1\. Power Platform API, ' -and $numbered[4] -match '^\s+5\. ') 'The five groups that add the most should be numbered.'
Assert-That (@($lines | Where-Object { $_ -ceq '    ... and 2 more groups.' }).Count -eq 1) "The rest should be one line (got '$($lines -join ' | ')')."
Assert-That ((($lines[-2..-1]) -join ' ') -match 'Appendix > Getting more coverage' -and (($lines[-2..-1]) -join ' ') -match 'CoverageGaps') 'The last lines should say where the full list is.'
Assert-That (@($lines | Where-Object { $_.Length -gt 100 }).Count -eq 0) "Every line should fit in 100 columns (longest: $(($lines | Measure-Object -Property Length -Maximum).Maximum))."
Assert-That (($lines -join "`n") -notmatch 'https?://|Bearer|tok-|finding\(s\)|reason\(s\)|Unavailable') 'The console summary must not print an address, a token, a (s) plural or the word Unavailable.'
Assert-That ((($lines -join ' ') -replace '\s+', ' ') -notmatch '\(\d+\.\d+(, \d+\.\d+)*\)') 'The console summary should not list check IDs; they are in the report and in run-summary.json.'
Assert-That (@(Write-CoverageGapSummary @() 6>&1).Count -eq 0) 'Nothing is printed when nothing is Not verified.'
Assert-That (@(Write-CoverageGapSummary $null 6>&1).Count -eq 0) 'Nothing is printed for a null list.'

# ---- 4. the reports: HTML appendix, Word appendix and run-summary.json
function Read-ZipText {
    param([string]$Path, [string]$Entry)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try { $e = $zip.GetEntry($Entry); $r = New-Object System.IO.StreamReader($e.Open()); try { $r.ReadToEnd() } finally { $r.Dispose() } }
    finally { $zip.Dispose() }
}
$root = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-gaps-' + [guid]::NewGuid().ToString('N')) }
try {
    foreach ($redact in $false, $true) {
        Reset-State
        Add-Unavailable '2.5' 'Cross-tenant connection reports' (New-Refusal 403 'InsufficientDelegatedPermissions: Application missing required delegated permissions: Governance.CrossTenantConnectionReports.Read') "$pp governance/crossTenantConnectionReports"
        Add-Unavailable '2.1' 'Admin role members: Contoso Global Admins' (New-Refusal 403) $graphSrc
        Add-Finding -Id '4.1' -Title 'Data policies' -Status Unavailable -Detail 'Skipped (-SkipLegacyApis).' -Source "$BapApiHost data policies"
        Add-AreaFindings
        $expected = @(Get-CoverageGap)
        $script:Redaction.Active = $redact
        try { $dir = Join-Path $root "run-$redact"; $html = Write-Report -Dir $dir -Started (Get-Date) } finally { $script:Redaction.Active = $false }
        $label = "redaction $redact"
        $summary = [System.IO.File]::ReadAllText((Join-Path $dir 'run-summary.json')) | ConvertFrom-Json
        $gapJson = @($summary.CoverageGaps)
        Assert-That ($gapJson.Count -eq $expected.Count -and $expected.Count -eq 3) "run-summary.json should carry the 3 groups ($label; got $($gapJson.Count))."
        $jsonSum = 0; foreach ($g in $gapJson) { $jsonSum += [int]$g.Findings }
        Assert-That ($jsonSum -eq [int]$summary.Counts.Unavailable) "The groups should add up to the Not verified count in run-summary.json ($label; $jsonSum vs $($summary.Counts.Unavailable))."
        Assert-That ($gapJson[0].PSObject.Properties.Name -join ',' -ceq 'Rank,Service,Cause,Findings,CheckIds,WhatToDo') "A group in run-summary.json should have Rank, Service, Cause, Findings, CheckIds and WhatToDo ($label)."
        Assert-That (@($gapJson | Where-Object { @($_.CheckIds).Count -ge 1 }).Count -eq 3) "Every group in run-summary.json should list its check IDs ($label)."
        if ($redact) { Assert-That ($summary.Redacted -eq $true) 'The redacted run should say so.' }
        $page = [System.IO.File]::ReadAllText($html)
        Assert-That ($page -match '<h3>Getting more coverage</h3>' -and $page -match 'Governance\.CrossTenantConnectionReports\.Read' -and $page -match 'without -SkipLegacyApis') "The HTML appendix should have the Getting more coverage table ($label)."
        Assert-That ($page.IndexOf('<h3>Getting more coverage</h3>') -ge 0 -and $page.IndexOf('<h3>Getting more coverage</h3>') -lt $page.IndexOf('<h3>Data collection health</h3>')) "Getting more coverage should come before Data collection health ($label)."
        $doc = Read-ZipText (Join-Path $dir 'report.docx') 'word/document.xml'
        Assert-That ($doc -match 'Getting more coverage' -and $doc -match 'Governance\.CrossTenantConnectionReports\.Read') "The Word appendix should have the same table ($label)."
        Assert-That ($doc -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]') "The Word text should hold no control characters ($label)."
    }

    Reset-State
    Add-Finding -Id '2.5' -Title 'Cross-tenant connection reports' -Status Pass
    Add-AreaFindings
    $script:Redaction.Active = $false
    $dir = Join-Path $root 'none'
    $html = Write-Report -Dir $dir -Started (Get-Date)
    $summary = [System.IO.File]::ReadAllText((Join-Path $dir 'run-summary.json')) | ConvertFrom-Json
    Assert-That (@($summary.CoverageGaps).Count -eq 0 -and [System.IO.File]::ReadAllText((Join-Path $dir 'run-summary.json')) -match '"CoverageGaps":\s*\[\s*\]') 'run-summary.json should have an empty CoverageGaps list when every check could be verified.'
    Assert-That (-not ([System.IO.File]::ReadAllText($html) -match 'Getting more coverage')) 'The appendix should have no coverage section when every check could be verified.'
    Assert-That (-not ((Read-ZipText (Join-Path $dir 'report.docx') 'word/document.xml') -match 'Getting more coverage')) 'The Word appendix should have no coverage section when every check could be verified.'
    Assert-That ($summary.Api.Expected -eq 0 -and -not ([System.IO.File]::ReadAllText($html) -match 'the service documents')) 'Without an expected answer the health text and Api.Expected should say so (0, no note).'

    # ---- 5. an answer the service documents (Advisor's HTTP 400 for a recommendation with no resource list) is explained, not counted as failed; api-log.csv still lists it as answered
    Reset-State
    Add-AreaFindings
    Add-ApiLog 'Analytics: resources for A' 'GET' "https://$pp/analytics/advisorRecommendations/A/resources" 400 $false 5 0 'BadRequest: Recommendation A does not support resource listing.'
    Add-ExpectedApiAnswer 'Analytics: resources for A'
    Add-ApiLog 'Analytics: advisor recommendations' 'GET' "https://$pp/analytics/advisorRecommendations" 200 $true 5 2 ''
    Add-ApiLog 'Graph: roles' 'GET' "https://$GraphHost/v1.0/roleManagement/directory/roleAssignments" 403 $false 5 0 'Forbidden'
    $dir = Join-Path $root 'expected'
    $html = Write-Report -Dir $dir -Started (Get-Date)
    $summary = [System.IO.File]::ReadAllText((Join-Path $dir 'run-summary.json')) | ConvertFrom-Json
    Assert-That ($summary.Api.Total -eq 3 -and $summary.Api.Ok -eq 2 -and $summary.Api.Failed -eq 1 -and $summary.Api.Expected -eq 1) "run-summary.json should show 3 calls, 2 ok, 1 failed and 1 expected answer (got $($summary.Api.Total), $($summary.Api.Ok), $($summary.Api.Failed), $($summary.Api.Expected))."
    $csv = @([System.IO.File]::ReadAllLines((Join-Path $dir 'api-log.csv')))
    Assert-That ($csv[0] -ceq '"Name","Method","Endpoint","Status","Ok","Ms","Rows","Error","RequestId"') "api-log.csv should keep its nine columns and no Expected column (got $($csv[0]))."
    $rows = @(Import-Csv -LiteralPath (Join-Path $dir 'api-log.csv'))
    $a = @($rows | Where-Object { $_.Name -eq 'Analytics: resources for A' })
    Assert-That ($rows.Count -eq 3 -and $a.Count -eq 1 -and $a[0].Status -eq '400' -and $a[0].Ok -eq 'False' -and $a[0].Error -match 'does not support resource listing') 'api-log.csv should still list the expected 400 as answered, with the service message.'
    $page = [System.IO.File]::ReadAllText($html)
    Assert-That ($page -match '2 of 3 API calls succeeded\. 1 of them is an answer the service documents \(Advisor answers HTTP 400') 'The HTML health text should say 2 of 3 succeeded and explain the expected answer.'
    Assert-That ($page -match 'Graph: roles') 'The refused Graph call should still be listed in the call log.'
    $doc = Read-ZipText (Join-Path $dir 'report.docx') 'word/document.xml'
    Assert-That ($doc -match '2 of 3 API calls succeeded\. 1 of them is an answer the service documents') 'The Word health text should say the same.'

    # ---- 6. an answer that is not in the documented shape is its own group, not "HTTP 200" or "Not available"
    Reset-State
    Add-Unavailable '7.1' 'Sharing limits for managed environments' (New-Refusal 200 'The environment response did not include governanceConfiguration settings.') "$pp environments"
    Add-Finding -Id '1.7' -Title 'Microsoft 365 agent catalog' -Status Unavailable -Detail 'The service answered, but not in the documented shape: the response has no value list.' -Source "$GraphHost /v1.0/copilot/admin/catalog/packages (Microsoft Graph)"
    Add-Finding -Id '1.8' -Title 'Microsoft 365 agent settings' -Status Unavailable -Detail 'The service answered, but not in the documented shape: the response has no settings.' -Source "$GraphHost /v1.0/copilot/admin/settings (Microsoft Graph)"
    Add-Unavailable '2.1' 'Admin role members' (New-Refusal 403) $graphSrc
    Add-AreaFindings
    $shape = @(Get-CoverageGap)
    $shapeGaps = @($shape | Where-Object { $_.Cause -ceq 'Answered, but not in the documented shape' })
    Assert-That ($shape.Count -eq 3 -and $shapeGaps.Count -eq 2) "The two answers in the wrong shape should be separate from the refusal, one group per service (got $(@($shape | ForEach-Object { "$($_.Service) / $($_.Cause)" }) -join ' | '))."
    Assert-That (@($shape | Where-Object { $_.Cause -match '^HTTP 200$|^Not available' }).Count -eq 0) 'No group should be called "HTTP 200" or "Not available (see each finding)".'
    $graphShape = @($shapeGaps | Where-Object { $_.Service -ceq 'Microsoft Graph' })
    Assert-That ($graphShape.Count -eq 1 -and $graphShape[0].Findings -eq 2 -and (($graphShape[0].CheckIds -join ',') -ceq '1.7,1.8')) 'The two Graph answers in the wrong shape should be one group listing both checks.'
    foreach ($g in $shapeGaps) { Assert-That ($g.WhatToDo -like 'The service answered*' -and $g.WhatToDo -like '*api-log.csv*' -and $g.WhatToDo -notlike '*permission*') "The action for a wrong shape should not blame permissions (got '$($g.WhatToDo)')." }
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force } }

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks coverage gap checks failed."
}
Write-Output "PASS: $checks coverage gap checks."
