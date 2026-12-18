<#
.SYNOPSIS
    Checks the findings added to match what the Power Platform 360 sample evaluates (see docs\power-platform-360-parity.md) against made-up tenant answers.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every HTTP call with made-up JSON and runs the real check functions, so the real
    Invoke-Api parsing is tested. For each new check it covers a pass, a gap, an informational result, the Not verified paths (HTTP 403 and 404, an answer that is not in
    the documented shape), the evidence shape, hostile text (markup, quotes, control characters, emoji, very long text) through the HTML and CSV writers, and -Redact:
      1. licenses in a warning or suspended state (15.4), temporary licenses that end soon (15.4) and the capacity availability status (15.3), all read from the tenant
         capacity answer the script already requests;
      2. every new finding has its own Why, Learn and owner rule.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.

.EXAMPLE
    .\tools\Test-PowerPlatform360Parity.ps1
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
    $script:EnvFacts = @{}; $script:EnvMap = @{}; $script:Inventory = $null
    $script:OwnerNames.Clear(); $script:OwnerUpns.Clear(); $script:OwnerLookupFailed = $false
    $script:Spend = @{ Capacity = $null; Billing = $null }
}
function Get-FindingsByTitle { param([string]$Title) @($script:Findings | Where-Object { $_.Title -eq $Title }) }
function Get-OneFinding { param([string]$Title) @(Get-FindingsByTitle $Title)[0] }

# ---- 1: licenses and capacity status from the tenant capacity answer (15.3 and 15.4)
$licTitle = 'Licenses in warning or suspended state'
$tempTitle = 'Temporary licenses ending soon'
$availTitle = 'Capacity availability status reported by the service'
$dvTitle = 'Dataverse capacity (database, file, log)'
function Get-IsoIn { param([int]$Days) [datetime]::UtcNow.Date.AddDays($Days).ToString('yyyy-MM-ddTHH:mm:ssZ') }
function New-License {
    param([string]$Name, [string]$Sku = ([guid]::NewGuid().ToString()), [int]$Enabled = 10, [int]$Warning = 0, [int]$Suspended = 0, [string]$Status = 'Enabled', [string]$TempEnds = '', [string]$Plan = '00000000-0000-0000-0000-0000000000aa')
    $l = [ordered]@{ displayName = $Name; skuId = $Sku; servicePlanId = $Plan; entitlementCode = "code-$Name"; capabilityStatus = $Status; paid = [ordered]@{ enabled = $Enabled; warning = $Warning; suspended = $Suspended }; trial = [ordered]@{ enabled = 0; warning = 0; suspended = 0 }; isTemporaryLicense = [bool]$TempEnds }
    if ($TempEnds) { $l['temporaryLicenseExpiryDate'] = $TempEnds }
    $l
}
function New-CapacityType {
    param([string]$Type, [string]$Status = 'Available', [double]$Total = 100, [double]$Used = 40, $Licenses = @())
    [ordered]@{ capacityType = $Type; capacityUnits = 'MB'; totalCapacity = $Total; consumption = [ordered]@{ actual = $Used }; status = $Status; capacityEntitlements = @([ordered]@{ capacitySubType = "${Type}Base"; capacityType = $Type; totalCapacity = $Total; licenses = @($Licenses) }) }
}
function Set-Capacity {
    param($Types, [string]$Summary = 'Available', [string]$Message = 'All capacity is available.', $Temporary = $null)
    $body = [ordered]@{ tenantId = '00000000-0000-0000-0000-000000000000'; licenseModelType = 'StorageDriven'; capacitySummary = [ordered]@{ status = $Summary; statusMessage = $Message }; tenantCapacities = @($Types) }
    if ($Temporary) { $body['temporaryLicenseInfo'] = $Temporary }
    Set-Route 'licensing/tenantCapacity' $body
}

# Pass: everything available, every license enabled, one temporary license that ends in 200 days.
Initialize-TestState
$premium = New-License 'Power Apps Premium' -Enabled 250
$temp = New-License 'Copilot Studio messages' -Enabled 5 -TempEnds (Get-IsoIn 200)
Set-Capacity @((New-CapacityType 'Database' -Licenses @($premium, $temp)), (New-CapacityType 'File' -Licenses @($premium)), (New-CapacityType 'Log' -Licenses @($premium)))
Test-Capacity
$f = Get-OneFinding $availTitle
Assert-That ($f -and $f.Id -eq '15.3' -and $f.Status -eq 'Pass' -and $f.Severity -eq 'Medium') 'All capacity types available: the availability finding should be Pass, Medium, on 15.3.'
Assert-That ($f.Recommendation -eq '' -and $f.Value -like '*Tenant status: Available*' -and $f.Evidence.Count -eq 3) 'Availability Pass: no recommendation, the tenant status in the Value and one evidence row per capacity type.'
$f = Get-OneFinding $licTitle
Assert-That ($f -and $f.Id -eq '15.4' -and $f.Status -eq 'Pass' -and $f.Severity -eq 'Medium' -and $f.Recommendation -eq '') 'Healthy licenses: Pass, Medium, no recommendation, on 15.4.'
Assert-That ($f.Value -like '2 license(s) listed; 0 in a warning*') 'A license that backs three capacity types must be counted once (2 licenses, not 4).'
$f = Get-OneFinding $tempTitle
Assert-That ($f -and $f.Status -eq 'Pass' -and $f.Value -like '1 temporary license(s)*0 end within 90 days*') 'A temporary license that ends in 200 days: Pass, and the Value counts none ending soon.'
Assert-That ($f.Evidence.Count -eq 1 -and $f.Evidence[0].State -eq 'Active' -and $f.Evidence[0].DaysLeft -ge 199 -and $f.Evidence[0].DaysLeft -le 200) 'A temporary license that ends in 200 days: the evidence row should say Active with the days left.'
$dv = Get-OneFinding $dvTitle
Assert-That ($dv -and $dv.Status -eq 'Pass' -and $dv.Value -like '*40%*') 'The existing Dataverse capacity finding must be unchanged by the new ones (40% used, Pass).'
Assert-That (@($script:Findings | Where-Object { $_.Status -eq 'Unavailable' }).Count -eq 0) 'A healthy tenant must raise no Not verified finding.'

# Gap: one license in warning, one suspended, a temporary license that ends in 24 days, one ended, and a capacity type that is not available.
Initialize-TestState
$warn = New-License 'Power Automate Premium' -Enabled 116 -Warning 4 -Status 'Warning'
$susp = New-License 'Copilot Studio messages' -Enabled 4 -Suspended 1 -Status 'Suspended'
$soon = New-License 'Dataverse capacity extension' -Enabled 1 -TempEnds (Get-IsoIn 24)
$gone = New-License 'Older extension' -Enabled 1 -TempEnds (Get-IsoIn -5)
Set-Capacity @((New-CapacityType 'Database' -Status 'NotAvailable' -Total 100 -Used 130 -Licenses @($warn, $susp, $soon, $gone)), (New-CapacityType 'File' -Status 'AvailableByOverflow' -Total 100 -Used 120), (New-CapacityType 'Log' -Status 'Available' -Total 100 -Used 10)) `
    -Summary 'NotAvailable' -Message 'Database capacity is over its entitlement.'
Test-Capacity
$f = Get-OneFinding $availTitle
Assert-That ($f.Status -eq 'Warning' -and $f.Severity -eq 'High' -and $f.Recommendation -like '*Free up storage*') 'A capacity type that is NotAvailable: Warning, High, with a recommendation.'
Assert-That ($f.Evidence[0].CapacityType -eq 'Database' -and $f.Evidence[0].Status -eq 'NotAvailable' -and $f.Value -like '*service message: Database capacity is over*') 'NotAvailable is listed first in the evidence and the service message is in the Value.'
$f = Get-OneFinding $licTitle
Assert-That ($f.Status -eq 'Warning' -and $f.Severity -eq 'High' -and $f.Value -like '4 license(s) listed; 2 in a warning or suspended state (1 with suspended units)') 'One warning and one suspended license: Warning, High (a suspended unit exists), counted as 2 of 4.'
Assert-That ($f.Evidence[0].License -eq 'Copilot Studio messages' -and $f.Evidence[0].Suspended -eq 1 -and $f.Evidence[1].License -eq 'Power Automate Premium' -and $f.Evidence[1].Warning -eq 4) 'Suspended licenses come first in the evidence, then licenses in warning.'
Assert-That ($f.Recommendation -like 'Renew or replace the licenses*') 'A license gap should carry the Renew or replace recommendation.'
$f = Get-OneFinding $tempTitle
Assert-That ($f.Status -eq 'Warning' -and $f.Value -like '2 temporary license(s) with an end date; 1 end within 90 days') 'A temporary license that ends in 24 days: Warning; an ended one is not counted as ending soon.'
Assert-That (($f.Evidence | Where-Object License -eq 'Dataverse capacity extension').State -eq 'Ends soon' -and ($f.Evidence | Where-Object License -eq 'Older extension').State -eq 'Ended') 'The temporary license evidence says Ends soon and Ended.'
Assert-That ($f.Evidence[0].DaysLeft -lt $f.Evidence[1].DaysLeft) 'Temporary licenses are listed with the earliest end first.'
$dv = Get-OneFinding $dvTitle
Assert-That ($dv.Status -eq 'Fail' -and $dv.Value -like '*130*') 'The existing Dataverse capacity finding keeps rating by percentage (130% is still Fail) whatever the service status says.'

# Informational: the service says a type is covered by overflow.
Initialize-TestState
Set-Capacity @((New-CapacityType 'Database' -Status 'Available' -Total 100 -Used 50), (New-CapacityType 'File' -Status 'AvailableByOverflow' -Total 100 -Used 120)) -Summary 'AvailableByOverflow'
Test-Capacity
$f = Get-OneFinding $availTitle
Assert-That ($f.Status -eq 'Info' -and $f.Severity -eq 'Medium' -and $f.Recommendation -eq '') 'A type covered by overflow is Info with no recommendation.'

# A tenant-level temporary license with no per-license entry is still listed, once.
Initialize-TestState
Set-Capacity @((New-CapacityType 'Database' -Licenses @((New-License 'Power Apps Premium')))) -Temporary ([ordered]@{ hasTemporaryLicense = $true; temporaryLicenseExpiryDate = (Get-IsoIn 10) })
Test-Capacity
$f = Get-OneFinding $tempTitle
Assert-That ($f.Status -eq 'Warning' -and $f.Evidence.Count -eq 1 -and $f.Evidence[0].License -eq '(tenant-level temporary license)') 'The tenant-level temporary license is listed and counts as ending soon.'

# No license details: Info, not Pass; no status at all: no availability finding.
Initialize-TestState
Set-Capacity @([ordered]@{ capacityType = 'Database'; capacityUnits = 'MB'; totalCapacity = 100; consumption = [ordered]@{ actual = 10 } }) -Summary 'None'
Test-Capacity
$f = Get-OneFinding $licTitle
Assert-That ($f.Status -eq 'Info' -and $f.Value -like '*lists no license details*') 'No license details in the answer: Info, never a false Pass.'
Assert-That (@(Get-FindingsByTitle $tempTitle).Count -eq 0 -and @(Get-FindingsByTitle $availTitle).Count -eq 0) 'No license list and no status: the temporary license and availability findings are not raised.'

# Not verified: refused (401, 403), not found (404) and an answer that is not in the documented shape.
foreach ($code in 401, 403, 404) {
    Initialize-TestState
    Set-Route 'licensing/tenantCapacity' '{}' $code
    Test-Capacity
    $f = Get-OneFinding $licTitle
    Assert-That ($f -and $f.Status -eq 'Unavailable' -and $f.Id -eq '15.4' -and $f.Detail -like "*$code*") "HTTP ${code}: license states should be Not verified and say the status."
    Assert-That (@(Get-FindingsByTitle $availTitle).Count -eq 0 -and @($script:Findings | Where-Object { $_.Id -eq '15.3' -and $_.Status -eq 'Unavailable' }).Count -eq 1) "HTTP ${code}: only the existing 15.3 Not verified finding stands for capacity."
}
Initialize-TestState
Set-Route 'licensing/tenantCapacity' @{ value = @(@{ unexpected = 'shape' }) }
Test-Capacity
$f = Get-OneFinding $licTitle
Assert-That ($f.Status -eq 'Unavailable' -and $f.Detail -like '*not in the documented shape*') 'An answer without tenantCapacities: Not verified, with the documented-shape wording.'

# Hostile text in a license name goes through the HTML, CSV and JSON writers, and -Redact still writes valid files.
$hostile = "<script>alert(1)</script> ""quote"" 'single' & `u{1F4A5} `u{0007}bell =HYPERLINK(""http://x"") " + ('long ' * 400)
function Set-HostileFixture {
    Initialize-TestState
    $bad = New-License $hostile -Enabled 3 -Warning 2 -Status 'Warning'
    Set-Capacity @((New-CapacityType 'Database' -Licenses @($bad)))
    foreach ($t in 1, 2, 3, 6, 7, 9, 10, 12, 13, 14, 16, 17, 18) { Add-Finding -Id "$t.9" -Title "Area $t check" -Status Pass }
    Test-Capacity
}
Set-HostileFixture
$f = @($script:Findings | Where-Object { $_.Id -eq '15.4' -and $_.Title -eq $licTitle })[0]
Assert-That ($f.Status -eq 'Warning' -and $f.Evidence[0].License.StartsWith('<script>')) 'A hostile license name is kept as data in the finding.'
$dir = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-pp360-parity-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $dir | Out-Null
try {
    $htmlPath = Write-Report -Dir $dir -Started (Get-Date)
    $html = [System.IO.File]::ReadAllText($htmlPath)
    Assert-That ($html.Contains((Format-Html $licTitle))) 'The report should show the license finding.'
    Assert-That (-not $html.Contains('<script>alert(1)</script>') -and $html.Contains('&lt;script&gt;alert(1)&lt;/script&gt;')) 'The report must escape a hostile license name.'
    Assert-That ($html -notmatch '<script>alert') 'No executable markup from the license name may reach report.html.'
    $csv = @(Get-ChildItem -LiteralPath (Join-Path $dir 'evidence') -Filter "$($f.Key)-15.4-*.csv")
    Assert-That ($csv.Count -eq 1) 'The license finding should have an evidence CSV.'
    if ($csv.Count -eq 1) {
        $rows = @(Import-Csv -LiteralPath $csv[0].FullName)
        Assert-That ($rows.Count -eq 1 -and $rows[0].License -notmatch '^[=+\-@]') 'The evidence CSV must keep the license row and must not start a cell with a formula character.'
    }
    $json = [System.IO.File]::ReadAllText((Join-Path $dir 'findings.json'))
    Assert-That ($null -ne ($json | ConvertFrom-Json)) 'findings.json should stay valid JSON with a hostile license name.'

    Set-HostileFixture
    $script:Redaction.Active = $true
    $redDir = Join-Path $dir 'redacted'
    try { [void](Write-Report -Dir $redDir -Started (Get-Date)) }
    finally { $script:Redaction.Active = $false }
    $redText = (@(Get-ChildItem -LiteralPath $redDir -Recurse -File | Where-Object { $_.Extension -in '.html', '.csv', '.json' } | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n")
    $redHtml = (@(Get-ChildItem -LiteralPath $redDir -Recurse -File -Filter '*.html' | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n")
    Assert-That ($redText.Contains($licTitle)) 'The redacted run should still contain the license finding.'
    Assert-That ($redHtml.Length -gt 0 -and -not $redHtml.Contains('<script>alert(1)</script>')) 'The redacted HTML must not contain executable markup from the license name.'
}
finally { if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force } }

# ---- 2: every new finding has its own Why, Learn and owner rule
$rules = @(
    @{ Title = $licTitle; Why = 'no longer fully active'; Learn = 'what-if-my-subscription-expires'; Role = 'Microsoft 365 / AI admin'; Effort = 'Policy or process change'; Id = '15.4' }
    @{ Title = $tempTitle; Why = 'fixed date'; Learn = 'extend-capacity'; Role = 'Power Platform admin'; Effort = 'Policy or process change'; Id = '15.4' }
    @{ Title = $availTitle; Why = 'is covered'; Learn = 'extend-capacity'; Role = 'Power Platform admin'; Effort = 'Policy or process change'; Id = '15.3' }
)
foreach ($r in $rules) {
    $probe = [pscustomobject]@{ Id = $r.Id; Topic = [int]($r.Id.Split('.')[0]); Title = $r.Title }
    Assert-That ((Get-WhyText $probe) -like "*$($r.Why)*") "Why rule: '$($r.Title)' should have its own rule (it should mention '$($r.Why)')."
    $links = @(Get-LearnLinks $probe)
    Assert-That ($links.Count -ge 2 -and @($links | Where-Object { $_.Url -like "*$($r.Learn)*" }).Count -ge 1) "Learn rule: '$($r.Title)' should link to a page that has '$($r.Learn)' in its address."
    $route = Get-OwnerRoute $probe
    Assert-That ($route.Role -eq $r.Role -and $route.Effort -eq $r.Effort) "Owner rule: '$($r.Title)' should route to $($r.Role) ($($r.Effort)), not $($route.Role) ($($route.Effort))."
}

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'The Power Platform 360 parity checks behave as expected.'
