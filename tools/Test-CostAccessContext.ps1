#requires -Version 7.0
<#
.SYNOPSIS
    Checks the cost, seat and access context reads (Microsoft 365 Copilot seat activity, Copilot credits by funding class, Power Platform role-based access control) against made-up tenants.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every web call from a mock and runs the real steps (Test-CopilotLicense, Test-CopilotSeatActivity,
    Test-CopilotFundingUsage, Test-PowerPlatformRbac), then checks that:
      1. seat activity (finding 18.9): the usage report is read once with a GET, for the period asked for (-SeatActivityDays), as CSV (Microsoft Graph v1.0) or JSON (beta); a person is
         active when the last activity is fewer than that many days before the report date; the idle seats are a lower bound; idle seats are Info with a "Recommended" action and never a
         Fail; the people with no activity are the evidence, and a tenant that conceals names gets counts only; the cap on evidence rows (-EvidenceRowLimit) is honored and said;
      2. nothing is claimed that was not read: a refused call (401, 403, 404, 429, 500, 503) and an answer in the wrong shape (a web page, an empty body, a missing column, a bad date, no
         person at all although seats are assigned, invalid JSON) are Not verified with the reason and the exact consent action, never "none", and the Spend page says Not read;
      3. the read is made only when finding 18.9 counted assigned Microsoft 365 Copilot seats, and -SkipSeatActivity, -SkipM365Copilot and -SkipEntra are honored;
      4. credits by funding class (finding 15.2): last month's report is read once, a class that was not returned is absent and never zero, no price and no policy-level figure is
         claimed, and a refused or malformed answer is Not verified;
      5. Power Platform role-based access control (finding 2.1, preview): a user, a group or an application that holds Owner, Contributor or RBAC Administrator at the tenant scope is
         counted once; more than 5 principals is a Warning and a group is Info with a "Recommended" action; assignments that are virtual, narrower than the tenant, expired, read-only or
         for another role are listed and not counted; an empty list is "returned none", never a Pass; paging, a next link to another host and a list that is cut are handled; names come
         from Microsoft Graph when allowed and rows show the account ID otherwise; the role holders reach the People and access page and privileged-access.csv, but not the count of
         standing Entra assignments;
      6. none of these reads loops over environments (the number of calls does not depend on how many environments the tenant has), so no scan limit applies, and no call is made but a
         GET (and the one Microsoft Graph name lookup, a POST the service requires);
      7. the Spend and capacity page, licenses.csv, credit-consumption.csv, run-summary.json, the Word report and the deck show the new figures, say what was not read and why, append their
         columns and keys after the existing ones, and no statement about them is out of date;
      8. hostile text (script tags, formulas, control characters, emoji, very long values) is encoded or neutralized in every output, and -Redact leaves no user name or account.
    It exits with code 1 when anything is wrong. It runs in CI.

.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-CostAccessContext.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$repoRoot = Split-Path -Parent $toolsDir
if (-not $ScriptPath) { $ScriptPath = Join-Path $repoRoot 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath 3>$null
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Net.Http

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# ---- the network: the first route whose pattern matches the address answers (later routes win); an answer is a hashtable with Body (text, or an object that is sent as JSON), Status,
# Headers or ErrorDetails. The last answer of a route repeats. Everything else answers with an empty list. The two commands the script calls are replaced by aliases of the functions below.
if (-not ('CostFailException' -as [type])) {
    Add-Type -TypeDefinition @'
public class CostFailException : System.Exception {
    public object Response;
    public CostFailException(string message, object response) : base(message) { Response = response; }
}
'@
}
$script:Routes = New-Object System.Collections.ArrayList
$script:Calls = New-Object System.Collections.ArrayList
function Get-AccessTokenFor { param([string]$Resource) $null = $Resource; return 'fake-token' }
function Invoke-NoSleep { param([int]$Seconds, [int]$Milliseconds) $null = $Seconds, $Milliseconds }
function Add-Route {
    param([string]$Match, $Answers, [string]$Method = '')
    $script:Routes.Insert(0, [pscustomobject]@{ Match = $Match; Method = $Method; Answers = @($Answers); Next = 0 })
}
function Invoke-MockRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    $null = $UseBasicParsing, $ContentType, $TimeoutSec
    [void]$script:Calls.Add([pscustomobject]@{ Uri = $Uri; Method = $Method; Authorization = [string]$Headers['Authorization']; Accept = [string]$Headers['Accept']; Body = $Body })
    foreach ($r in $script:Routes) {
        if ($Uri -notmatch $r.Match) { continue }
        if ($r.Method -and $r.Method -ne $Method) { continue }
        $i = [Math]::Min($r.Next, $r.Answers.Count - 1)
        $r.Next++
        $x = $r.Answers[$i]
        $status = if ($x.ContainsKey('Status')) { [int]$x.Status } else { 200 }
        if ($status -ge 400) {
            $resp = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], $status))
            if ($x.Headers) { foreach ($k in $x.Headers.Keys) { [void]$resp.Headers.TryAddWithoutValidation($k, [string]$x.Headers[$k]) } }
            $er = New-Object System.Management.Automation.ErrorRecord((New-Object CostFailException("Response status code does not indicate success: $status ($($x.Reason)).", $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
            if ($x.ContainsKey('ErrorDetails')) { $er.ErrorDetails = New-Object System.Management.Automation.ErrorDetails([string]$x.ErrorDetails) }
            $PSCmdlet.ThrowTerminatingError($er)
        }
        $content = ''
        if ($x.Body -is [string]) { $content = $x.Body }
        elseif ($null -ne $x.Body) { $content = $x.Body | ConvertTo-Json -Depth 20 -Compress }
        return [pscustomobject]@{ StatusCode = $status; Content = $content; Headers = $x.Headers }
    }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}'; Headers = $null }
}
Set-Alias -Name Invoke-WebRequest -Value Invoke-MockRequest -Scope Script
Set-Alias -Name Start-Sleep -Value Invoke-NoSleep -Scope Script
function Get-CallCount { param([string]$Match, [string]$Method = '') @($script:Calls | Where-Object { $_.Uri -match $Match -and (-not $Method -or $_.Method -eq $Method) }).Count }

# ---- a made-up tenant
$pp = "https://$PowerPlatformApiHost"
$tid = 'abcdef12-2222-4333-8444-555555555555'
$ownerRole = '0cb07c69-1631-4725-ab35-e59e001c51ea'; $contributorRole = 'ff954d61-a89a-4fbe-ace9-01c367b89f87'; $readerRole = 'c886ad2e-27f7-4874-8381-5849b8d8a090'; $rbacAdminRole = '95e94555-018c-447b-8691-bdac8e12211e'
$seatTitle = 'Microsoft 365 Copilot seat activity'
$fundTitle = 'Copilot Credits used by funding class (Microsoft 365)'
$rbacTitle = 'Power Platform role-based access control: tenant-wide privileged roles'
$refreshDate = '2026-12-14'
$usageRoute = 'getMicrosoft365CopilotUsageUserDetail'
$fundRoute = 'usageReports/fundingUsageRecords'
function Get-TestEnv {
    param([int]$N, [string]$Name, [string]$Type)
    [pscustomobject]@{
        Id = ('e0000000-0000-4000-8000-{0:D12}' -f $N); Name = $Name; Type = $Type; IsManaged = $true; GroupId = ''; Group = ''; CreatedById = ''; CreatedAt = '2025-01-01'
        Url = ''; DataverseId = ''; SecurityGroupId = ''; Apps = 1; Flows = 1; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates'
    }
}
function Get-TestEnvMap {
    param([int]$Extra = 0)
    $m = @{}
    foreach ($e in @((Get-TestEnv 1 'Contoso Production' 'Production'), (Get-TestEnv 2 'Contoso Sandbox' 'Sandbox'), (Get-TestEnv 3 'Contoso Dev' 'Developer'))) { $m[$e.Id] = $e }
    for ($i = 0; $i -lt $Extra; $i++) { $e = Get-TestEnv (1000 + $i) "Extra $i" 'Sandbox'; $m[$e.Id] = $e }
    return $m
}
function Get-AssignedSku {
    param([int]$Purchased = 10, [int]$Assigned = 6, [string[]]$Plans = @('M365_COPILOT_APPS'))
    @{ value = @(@{ skuId = 'f1111111-0000-4000-8000-000000000001'; skuPartNumber = 'Microsoft_365_Copilot'; capabilityStatus = 'Enabled'; appliesTo = 'User'; prepaidUnits = @{ enabled = $Purchased; suspended = 0; warning = 0 }; consumedUnits = $Assigned; servicePlans = @($Plans | ForEach-Object { @{ servicePlanName = $_ } }) }) }
}
function Get-Person { param([string]$Name, $Ago, [string]$Upn = '') if (-not $Upn) { $Upn = (($Name -replace '[^A-Za-z]', '').ToLower() + '@contoso.test') }; [pscustomobject]@{ Name = $Name; Upn = $Upn; Ago = $Ago } }
# A usage report as CSV (Microsoft Graph v1.0): one row for each person, with the days before the report date of the last activity (null = none on record).
function Get-UsageCsv {
    param([object[]]$Person, [string[]]$Header = @('Report Refresh Date', 'User Principal Name', 'Display Name', 'Last Activity Date', 'Microsoft Teams Copilot Last Activity Date', 'Report Period'))
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($Header -join ',')
    foreach ($p in $Person) {
        $last = ''
        if ($null -ne $p.Ago) { $last = ([datetime]$refreshDate).AddDays(-[int]$p.Ago).ToString('yyyy-MM-dd') }
        $cells = @{ 'Report Refresh Date' = $refreshDate; 'User Principal Name' = $p.Upn; 'Display Name' = ('"' + ([string]$p.Name).Replace('"', '""') + '"'); 'Last Activity Date' = $last; 'Microsoft Teams Copilot Last Activity Date' = $last; 'Report Period' = 'D28' }
        [void]$lines.Add((($Header | ForEach-Object { if ($cells.ContainsKey($_)) { $cells[$_] } else { '' } }) -join ','))
    }
    return ($lines -join "`r`n")
}
# four people at the edges of a 28 day period: 2 and 27 days before the report date are active, 28 days and no activity at all are not
function Get-EdgePerson { @((Get-Person 'Ada Active' 2), (Get-Person 'Ben Border' 27), (Get-Person 'Cy Cutoff' 28), (Get-Person 'Dee Never' $null)) }
function Get-FundRow { param([string]$Class, $Qty) @{ id = $Class; fundingClass = $Class; consumedQuantity = $Qty; unit = 'copilotCredit'; dataStatus = @{ latestSourceDateTime = '2026-12-13T09:30:00Z' } } }

function Initialize-State {
    param([hashtable]$Env)
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Kpi.Clear(); $script:Usage.Clear(); $script:EnvFacts = @{}
    $script:EnvMap = $(if ($Env) { $Env } else { Get-TestEnvMap })
    $script:OwnerNames.Clear(); $script:OwnerUpns.Clear(); $script:OwnerLookupFailed = $false; $script:CoverageRecords.Clear()
    $script:AgentView = @(); $script:DeepAgentRows = @(); $script:AgentAccess = @{}; $script:OrphanedAssets = @(); $script:AgentCredits = @{}
    $script:PolicyModel = $null; $script:Inventory = $null; $script:DataPolicyResult = $null; $script:AdminPrincipalIds = @{}
    $script:AccessRows.Clear(); $script:AccessSource = @{}; $script:AccessEnvRead = @{}; $script:AccessLevelOf = @{}; $script:PeopleModel = $null; $script:DvTeams = @{}; $script:DvTeamMembers = @{}; $script:DvMemberFailures = @{}
    $script:Redaction.Active = $false
    $script:SeatActivityDays = 28; $script:EvidenceRowLimit = 500; $script:SkipSeatActivity = $false; $script:SkipM365Copilot = $false; $script:SkipEntra = $false
    $script:StepConfidence = ''
    Initialize-SpendState
    $script:Routes.Clear(); $script:Calls.Clear()
    Add-Route 'v1\.0/directory/subscriptions' @(@{ Body = @{ value = @(@{ id = 's1'; skuId = 'f1111111-0000-4000-8000-000000000001'; skuPartNumber = 'Microsoft_365_Copilot'; status = 'Enabled'; isTrial = $false; nextLifecycleDateTime = '2027-02-01T00:00:00Z'; totalLicenses = 10 }) } })
    Add-Route 'v1\.0/subscribedSkus' @(@{ Body = (Get-AssignedSku) })
}
function Invoke-Seat { $null = & { Test-CopilotLicense; Test-CopilotSeatActivity } 6>$null }
function Invoke-Fund { $null = & { Test-CopilotLicense; Test-CopilotFundingUsage } 6>$null }
function Invoke-Rbac { $null = & { Test-PowerPlatformRbac } 6>$null }
function Get-ActivityModel { Get-SpendActivityModel (Get-SpendLicenseModel) }
function Get-F { param([string]$Id, [string]$Title) @($script:Findings | Where-Object { $_.Id -eq $Id -and $_.Title -like $Title })[0] }
function Add-UsageAnswer { param($Answer) Add-Route $usageRoute @($Answer) }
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
function Read-CsvTable {
    param([string]$Path)
    $rows = @(Import-Csv -LiteralPath $Path)
    $cells = New-Object System.Collections.Generic.List[string]
    foreach ($r in $rows) { foreach ($p in $r.PSObject.Properties) { [void]$cells.Add([string]$p.Value) } }
    return [pscustomobject]@{ Rows = $rows; Cells = $cells }
}
function Get-HtmlPlainText {
    param([string]$Html)
    $t = [regex]::Replace($Html, '(?is)<script.*?</script>|<style.*?</style>', ' ')
    $t = [regex]::Replace($t, '<[^>]+>', ' ')
    return ([System.Net.WebUtility]::HtmlDecode($t) -replace '\s+', ' ')
}
# The syntax tree of a function of the script, as text, so a test can read what a step does and does not do.
$scriptAst = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$null)
function Get-FunctionText {
    param([string]$Name)
    $wanted = $Name
    $fn = $scriptAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $wanted }, $true)
    if ($null -eq $fn) { return '' }
    return $fn.Extent.Text
}

# ==================================================================== 1. seat activity: the answer is read and counted
Initialize-State
Add-UsageAnswer @{ Body = (Get-UsageCsv (Get-EdgePerson)) }
Invoke-Seat
$f = Get-F '18.9' $seatTitle
Assert-That ($null -ne $f -and $f.Status -eq 'Info' -and $f.Recommendation -match '^Recommended:' -and $f.Severity -ne 'Critical') 'Idle seats are Info with a "Recommended:" action: wasted cost is not a security risk.'
Assert-That ($f.Value -ceq 'At least 4 of 6 assigned seats had no Microsoft 365 Copilot activity in the last 28 days: 2 people were active, and the usage report lists 4 people, 2 of them with no activity; 1 of the people with no activity has none on record') "The value should count 6 assigned seats, 2 active people (27 days before the report date is active, 28 is not) and 4 idle seats at least (found: $($f.Value))."
Assert-That ($f.Detail -match 'lower bound' -and $f.Detail -match '48 hours' -and $f.Detail -match '2026-12-14') 'The detail should say that the idle seats are a lower bound, that the report is up to 48 hours behind, and give its date.'
Assert-That (@($f.Evidence).Count -eq 2 -and ((@($f.Evidence[0].PSObject.Properties.Name) -join ',') -ceq 'User,DisplayName,LastActivity,DaysSinceActivity')) 'The evidence is the people with no activity, with the user, name, last activity and days since.'
Assert-That ($f.Evidence[0].DisplayName -eq 'Dee Never' -and $f.Evidence[0].LastActivity -eq 'None on record' -and $f.Evidence[1].DisplayName -eq 'Cy Cutoff' -and $f.Evidence[1].LastActivity -eq '2026-11-16' -and $f.Evidence[1].DaysSinceActivity -eq 28) 'The evidence lists those with no activity on record first, then the longest idle, with the days before the report date.'
$seatCalls = @($script:Calls | Where-Object { $_.Uri -match $usageRoute })
Assert-That ($seatCalls.Count -eq 1 -and $seatCalls[0].Method -eq 'GET' -and $seatCalls[0].Uri -ceq "https://$GraphHost/v1.0/copilot/reports/getMicrosoft365CopilotUsageUserDetail(period='D28')") "The usage report is requested once, with a GET, from Microsoft Graph v1.0 for D28 (got $($seatCalls.Uri))."
Assert-That ($seatCalls[0].Authorization -eq 'Bearer fake-token' -and $seatCalls[0].Accept -eq '*/*') 'The call uses the sign-in already in use and accepts a file as well as JSON (the answer is a CSV file).'
$act = $script:Spend.SeatActivity
Assert-That ($act.Ran -and $act.Ok -and $act.Days -eq 28 -and $act.Refresh -eq $refreshDate -and $act.Listed -eq 4 -and $act.Active -eq 2 -and $act.NoActivity -eq 2 -and $act.Never -eq 1 -and -not $act.Concealed) 'The counts are kept for the Spend page.'
Assert-That (-not (($act | ConvertTo-Json -Depth 4) -match 'Ada|Dee|contoso\.test')) 'No person is kept in the Spend state.'
$m = Get-SpendModel
Assert-That ($m.Activity.State -eq 'Read' -and $m.Activity.IdleAtLeast -eq 4 -and $m.Activity.Assigned -eq 6) 'The Spend model has the idle seats (at least 4 of 6).'
$idle = @($m.Ledger | ForEach-Object { @($_.Rows) } | Where-Object { $_.Label -eq 'Microsoft 365 Copilot seats idle (28 days)' })[0]
Assert-That ($idle.Value -eq '4+' -and $idle.Short -eq 'Copilot seats idle (28 d)' -and $idle.Basis -match 'of 6 assigned' -and $idle.State -eq 'No rule' -and $idle.Definition -match 'lower bound') 'The ledger row says 4+ idle seats, with its basis and a definition that says lower bound, and no rule judges it.'
Assert-That (@($m.Ledger[2].Rows).Count -eq 4 -and @($m.Ledger[2].Rows)[1].Label -match 'seats idle') 'The idle seats are the second number of the seats and billing group.'

# ---- all active: Pass, no recommendation
Initialize-State
Add-UsageAnswer @{ Body = (Get-UsageCsv @((Get-Person 'Ada Active' 1), (Get-Person 'Ben Border' 3), (Get-Person 'Cy Close' 10), (Get-Person 'Di Daily' 0), (Get-Person 'Ed Early' 5), (Get-Person 'Flo Fresh' 20))) }
Invoke-Seat
$f = Get-F '18.9' $seatTitle
Assert-That ($f.Status -eq 'Pass' -and -not $f.Recommendation -and @($f.Evidence).Count -eq 0 -and $f.Value -ceq 'Every one of the 6 people in the usage report had Microsoft 365 Copilot activity in the last 28 days (6 seats assigned)') "When every seat has an active person the finding passes (found: $($f.Status), $($f.Value))."
$m = Get-SpendModel
Assert-That ((@($m.Ledger | ForEach-Object { @($_.Rows) } | Where-Object { $_.Label -like '*seats idle*' })[0]).Value -eq '0') 'No idle seat can be shown: the ledger says 0.'

# ---- more people with activity than seats: no idle seat can be proved, but the people with no activity are still listed
Initialize-State
Add-Route 'v1\.0/subscribedSkus' @(@{ Body = (Get-AssignedSku -Purchased 3 -Assigned 2) })
Add-UsageAnswer @{ Body = (Get-UsageCsv @((Get-Person 'Ada Active' 1), (Get-Person 'Ben Border' 3), (Get-Person 'Cy Close' 10), (Get-Person 'Lee Left' 90))) }
Invoke-Seat
$f = Get-F '18.9' $seatTitle
Assert-That ($f.Status -eq 'Info' -and $f.Recommendation -match '^Recommended:' -and @($f.Evidence).Count -eq 1 -and $f.Value -ceq '1 of the 4 people in the usage report had no Microsoft 365 Copilot activity in the last 28 days, but 3 people were active, more than the 2 seats assigned') "A person who no longer holds a seat can have no activity: the finding says that the seats cannot be proved idle (found: $($f.Value))."
$m = Get-SpendModel
$idle = @($m.Ledger | ForEach-Object { @($_.Rows) } | Where-Object { $_.Label -like '*seats idle*' })[0]
Assert-That ($m.Activity.IdleAtLeast -eq 0 -and $idle.Value -eq '0') 'The idle seats are 0 (never negative).'

# ---- the period: 7, 90 and 180 days are asked for in the address and used to judge the activity
foreach ($days in 7, 90, 180) {
    Initialize-State
    $script:SeatActivityDays = $days
    Add-UsageAnswer @{ Body = (Get-UsageCsv @((Get-Person 'Ada Active' 6), (Get-Person 'Ben Border' ($days - 1)), (Get-Person 'Cy Cutoff' $days), (Get-Person 'Dee Never' $null))) }
    Invoke-Seat
    $f = Get-F '18.9' $seatTitle
    Assert-That (@($script:Calls | Where-Object { $_.Uri -ceq "https://$GraphHost/v1.0/copilot/reports/getMicrosoft365CopilotUsageUserDetail(period='D$days')" }).Count -eq 1) "-SeatActivityDays $days should ask for period D$days."
    Assert-That ($script:Spend.SeatActivity.Active -eq 2 -and $script:Spend.SeatActivity.NoActivity -eq 2 -and $f.Value -match "in the last $days days") "With $days days the person $($days - 1) days idle is active and the one $days days idle is not."
}

# ---- JSON (the beta version of the API), a root array and an array of one item
Initialize-State
$json = @{ value = @(
        @{ reportRefreshDate = $refreshDate; userPrincipalName = 'ada@contoso.test'; displayName = 'Ada Active'; lastActivityDate = '2026-12-12' }
        @{ reportRefreshDate = $refreshDate; userPrincipalName = 'cy@contoso.test'; displayName = 'Cy Cutoff'; lastActivityDate = '2026-11-16' }
        @{ reportRefreshDate = $refreshDate; userPrincipalName = 'dee@contoso.test'; displayName = 'Dee Never'; lastActivityDate = $null }) }
Add-UsageAnswer @{ Body = $json }
Invoke-Seat
$f = Get-F '18.9' $seatTitle
Assert-That ($f.Status -eq 'Info' -and $script:Spend.SeatActivity.Active -eq 1 -and $script:Spend.SeatActivity.NoActivity -eq 2 -and @($f.Evidence).Count -eq 2) 'A JSON answer with a value list is read the same way as the CSV file.'
Initialize-State
Add-UsageAnswer @{ Body = ('[' + (($json.value | ForEach-Object { $_ | ConvertTo-Json -Compress }) -join ',') + ']') }
Invoke-Seat
Assert-That ((Get-F '18.9' $seatTitle).Status -eq 'Info' -and $script:Spend.SeatActivity.Listed -eq 3) 'A JSON root array is read as well.'
Initialize-State
Add-UsageAnswer @{ Body = ('[' + ($json.value[0] | ConvertTo-Json -Compress) + ']') }
Invoke-Seat
Assert-That ($script:Spend.SeatActivity.Ok -and $script:Spend.SeatActivity.Listed -eq 1) 'A JSON array of one item stays a list.'

# ---- concealed names: counts only
Initialize-State
$hash = { param($n) ('{0:x32}' -f (1000003 * $n)) }
Add-UsageAnswer @{ Body = (Get-UsageCsv @((Get-Person 'a' 2 (& $hash 1)), (Get-Person 'b' 40 (& $hash 2)), (Get-Person 'c' $null (& $hash 3)))) }
Invoke-Seat
$f = Get-F '18.9' $seatTitle
Assert-That ($f.Status -eq 'Info' -and @($f.Evidence).Count -eq 0 -and $f.Detail -match 'conceals user names' -and $f.Detail -match 'counts only' -and $script:Spend.SeatActivity.Concealed) 'When the tenant conceals names the finding reports counts only, lists no one and says why.'
Assert-That ($f.Value -match '^At least 5 of 6 assigned seats') 'The counts are still worked out when the names are concealed.'
$m = Get-SpendModel
$htmlC = Get-HtmlSpend @{ Spend = $m }
Assert-That ($htmlC -match 'User names are concealed\.' -and $htmlC -match 'conceals user, group and site names') 'The Spend page says that the names are concealed by the tenant report privacy setting.'
Assert-That ($m.Activity.Concealed -and (Get-SpendSummary $m).CopilotUsageReportNamesConcealed -eq $true) 'The summary records that the names are concealed.'

# ==================================================================== 2. nothing is claimed that was not read
$wrongShape = @(
    @{ Label = 'a web page'; Body = '<html><body>Bad gateway</body></html>' }
    @{ Label = 'an empty body'; Body = '' }
    @{ Label = 'a CSV with no last activity column'; Body = "Report Refresh Date,User Principal Name,Display Name`r`n2026-12-14,a@contoso.test,A" }
    @{ Label = 'a CSV with no user column'; Body = "Report Refresh Date,Display Name,Last Activity Date`r`n2026-12-14,A,2026-12-01" }
    @{ Label = 'a CSV with a header and no person'; Body = 'Report Refresh Date,User Principal Name,Display Name,Last Activity Date,Report Period' }
    @{ Label = 'a CSV with a date that is not a date'; Body = "Report Refresh Date,User Principal Name,Display Name,Last Activity Date`r`n2026-12-14,a@contoso.test,A,yesterday" }
    @{ Label = 'a CSV with no refresh date'; Body = "Report Refresh Date,User Principal Name,Display Name,Last Activity Date`r`n,a@contoso.test,A,2026-12-01" }
    @{ Label = 'invalid JSON'; Body = '{"value":[{"userPrincipalName":' }
    @{ Label = 'JSON with no value list'; Body = '{"error":"x"}' }
    @{ Label = 'JSON with a value that is not a list'; Body = '{"value":"x"}' }
    @{ Label = 'an empty JSON list'; Body = '{"value":[]}' }
    @{ Label = 'JSON items with no user or date'; Body = '{"value":[{"displayName":"A"}]}' }
)
foreach ($case in $wrongShape) {
    Initialize-State
    Add-UsageAnswer @{ Body = $case.Body }
    Invoke-Seat
    $f = Get-F '18.9' $seatTitle
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Detail -match '^The service answered, but not in the documented shape' -and $f.Confidence -eq 'NotVerified') "Seat activity ($($case.Label)): an answer in the wrong shape is Not verified, never none (found $($f.Status): $($f.Detail))."
    Assert-That ($f.Recommendation -match 'api-log\.csv' -and $f.Source -like "$GraphHost*") "Seat activity ($($case.Label)): the finding names the host and says where to look."
    Assert-That ($script:Spend.SeatActivity.Ran -and -not $script:Spend.SeatActivity.Ok) "Seat activity ($($case.Label)): the Spend state records the failure."
    $a = Get-ActivityModel
    $m = Get-SpendModel
    $row = @($m.Ledger | ForEach-Object { @($_.Rows) } | Where-Object { $_.Label -like '*seats idle*' })[0]
    Assert-That ($a.State -eq 'Not read' -and $row.Value -eq 'Not read' -and $null -eq $a.IdleAtLeast -and (($a.Reason, $a.Next) -join ' ') -match 'documented shape') "Seat activity ($($case.Label)): the Spend page says Not read and no number is invented."
}
foreach ($case in @(@{ S = 401; Reason = 'Unauthorized' }, @{ S = 403; Reason = 'Forbidden' }, @{ S = 404; Reason = 'Not Found' }, @{ S = 429; Reason = 'Too Many Requests' }, @{ S = 500; Reason = 'Internal Server Error' }, @{ S = 503; Reason = 'Service Unavailable' })) {
    Initialize-State
    Add-UsageAnswer @{ Status = $case.S; Reason = $case.Reason; ErrorDetails = '{"error":{"code":"Nope","message":"Not for you."}}' }
    Invoke-Seat
    $f = Get-F '18.9' $seatTitle
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Detail -match "^HTTP $($case.S)" -and $f.Confidence -eq 'NotVerified') "Seat activity (HTTP $($case.S)): the finding is Not verified and says why."
    $made = Get-CallCount $usageRoute
    $expect = $(if ($case.S -eq 429) { 5 } else { 1 })
    Assert-That ($made -eq $expect) "Seat activity (HTTP $($case.S)): $expect call(s) expected; only a throttled answer is retried (made $made)."
    $a = Get-ActivityModel
    Assert-That ($a.State -eq 'Not read' -and $a.Reason -match "HTTP $($case.S)") "Seat activity (HTTP $($case.S)): the Spend page says Not read with the status."
    if ($case.S -eq 401 -or $case.S -eq 403) {
        Assert-That ($f.Recommendation -match 'Reports\.Read\.All' -and $f.Recommendation -match 'admin consent' -and $f.Recommendation -match 'Reports Reader' -and $f.Recommendation -match '-ClientId' -and $f.Recommendation -match 'default sign-in client may not carry' -and $f.Recommendation -match '-SkipSeatActivity') "Seat activity (HTTP $($case.S)): the exact consent action is named: the permission, admin consent, the roles, -ClientId and the switch."
        Assert-That ($a.Next -match 'Reports\.Read\.All' -and $a.Next -match '-SkipSeatActivity') "Seat activity (HTTP $($case.S)): the Spend page says what to do."
    }
    if ($case.S -eq 404) { Assert-That ($f.Recommendation -match 'endpoint was not found' -and $f.Recommendation -match 'may not be available in this cloud') 'Seat activity (HTTP 404): the finding says the endpoint may not be available in this cloud.' }
    if ($case.S -ge 429) { Assert-That ($f.Recommendation -match 'throttled or unavailable') "Seat activity (HTTP $($case.S)): the finding says the service was busy." }
}

# ==================================================================== 3. when the read is made
foreach ($case in @(
        @{ Label = 'the license read was refused'; Route = @{ Status = 403; Reason = 'Forbidden' }; Reason = 'did not read the license SKUs' }
        @{ Label = 'no SKU includes Microsoft 365 Copilot'; Route = @{ Body = (Get-AssignedSku -Plans @('OTHER_PLAN')) }; Reason = 'No license SKU includes Microsoft 365 Copilot' }
        @{ Label = 'no seat is assigned'; Route = @{ Body = (Get-AssignedSku -Purchased 5 -Assigned 0) }; Reason = 'No Microsoft 365 Copilot seat is assigned' })) {
    Initialize-State
    Add-Route 'v1\.0/subscribedSkus' @($case.Route)
    Add-UsageAnswer @{ Body = (Get-UsageCsv (Get-EdgePerson)) }
    Invoke-Seat
    Assert-That ((Get-CallCount $usageRoute) -eq 0 -and $null -eq (Get-F '18.9' $seatTitle)) "Gate ($($case.Label)): the usage report is not requested and no finding is raised."
    $a = Get-ActivityModel
    Assert-That ($a.State -eq 'Not read' -and $a.Reason -match $case.Reason) "Gate ($($case.Label)): the Spend page says Not read and why."
}
Initialize-State
$null = & { Test-CopilotSeatActivity } 6>$null
Assert-That ((Get-CallCount $usageRoute) -eq 0 -and $script:Spend.SeatActivity.Ran -eq $false -and $script:Spend.SeatActivity.Reason -match 'licenses step \(finding 18\.9\) did not run') 'Without the license step the usage report is not requested.'
# the switches name themselves when the page says Not read
$noLicense = [pscustomobject]@{ State = 'Not read'; Copilot = [pscustomobject]@{ Known = $false } }
Initialize-State
$script:SkipSeatActivity = $true
Assert-That ((Get-SpendActivityModel $noLicense).Reason -ceq 'The seat activity read was skipped (-SkipSeatActivity).') 'A skipped seat activity read says which switch skipped it.'
$script:SkipSeatActivity = $false
$script:SkipM365Copilot = $true
Assert-That ((Get-SpendActivityModel $noLicense).Reason -match '-SkipM365Copilot') 'With -SkipM365Copilot the reason names that switch.'
$script:SkipM365Copilot = $false
$script:SkipEntra = $true
Assert-That ((Get-SpendActivityModel $noLicense).Reason -match '-SkipEntra') 'With -SkipEntra the reason names that switch.'
$script:SkipEntra = $false
# the wiring in Invoke-Review: the seat activity step needs the other Copilot reads and is left out by its own switch; every new read is a step of its own
$review = Get-FunctionText 'Invoke-Review'
Assert-That ($review.Length -gt 1000) 'Invoke-Review should be found in the script.'
Assert-That ($review -match 'if \(\$script:RunSeatActivity\) \{ Add-ReviewStep ''Copilot seat activity \(Graph\)'' ''18\.9'' \{ Test-CopilotSeatActivity \} \}') 'The seat activity step is wired behind $script:RunSeatActivity.'
Assert-That ([System.IO.File]::ReadAllText($ScriptPath) -match '\$script:RunSeatActivity = \$script:RunM365Copilot -and \(-not \$SkipSeatActivity\)') 'The seat activity step runs only with the other Microsoft 365 Copilot reads and not with -SkipSeatActivity.'
Assert-That ($review -match 'Add-ReviewStep ''Copilot credit use by funding class \(Graph\)'' ''15\.2'' \{ Test-CopilotFundingUsage \}' -and $review -match 'Add-ReviewStep ''Power Platform role assignments \(RBAC\)'' ''2\.1'' \{ Test-PowerPlatformRbac \}') 'The funding class and role assignment steps are steps of their own.'
$usageStep = Get-FunctionText 'Test-Usage'
Assert-That ($usageStep.Length -gt 1000 -and $usageStep -notmatch 'getMicrosoft365CopilotUsageUserDetail|fundingUsageRecords|authorization/roleAssignments|Test-CopilotSeatActivity|Test-CopilotFundingUsage|Test-PowerPlatformRbac') 'Test-Usage makes none of the new reads: Test-ApiFailures and Test-SpendPage call it directly and fail on any other POST.'

# ---- a large report: thousands of people are counted and the evidence stops at the cap
Initialize-State
Add-Route 'v1\.0/subscribedSkus' @(@{ Body = (Get-AssignedSku -Purchased 6000 -Assigned 5000) })
$crowd = @(1..4000 | ForEach-Object { Get-Person "Person $_" $(if ($_ % 4 -eq 0) { 90 } else { 3 }) "p$_@contoso.test" })
Add-UsageAnswer @{ Body = (Get-UsageCsv $crowd) }
$script:EvidenceRowLimit = 25
$timer = [Diagnostics.Stopwatch]::StartNew()
Invoke-Seat
$timer.Stop()
$f = Get-F '18.9' $seatTitle
Assert-That ($script:Spend.SeatActivity.Listed -eq 4000 -and $script:Spend.SeatActivity.NoActivity -eq 1000 -and @($f.Evidence).Count -eq 25 -and $f.Detail -match 'It shows 25 of 1000; -EvidenceRowLimit raises that\.') "4,000 people are counted and the evidence stops at -EvidenceRowLimit and says so (found $(@($f.Evidence).Count) rows)."
Assert-That ($timer.Elapsed.TotalSeconds -lt 30) "4,000 people should be read in a reasonable time (took $([math]::Round($timer.Elapsed.TotalSeconds, 1)) s)."

# ==================================================================== 4. credits by funding class
$expectMonth = ([datetime]::UtcNow.Date.AddDays(1 - [datetime]::UtcNow.Day).AddMonths(-1)).ToString('yyyy-MM')
Initialize-State
Add-Route $fundRoute @(@{ Body = @{ value = @((Get-FundRow 'prepaid' 40000.25), (Get-FundRow 'payAsYouGo' 1200), (Get-FundRow 'overage' 310.25), (Get-FundRow 'nonBillable' 0)) } })
Invoke-Fund
$f = Get-F '15.2' $fundTitle
Assert-That ($null -ne $f -and $f.Status -eq 'Info' -and $f.Severity -eq 'Low' -and @($f.Evidence).Count -eq 4 -and $f.Value -match "^${expectMonth}: 41,510\.5 credits in all \(Prepaid credits 40,000\.25, Pay-as-you-go 1,200, Overage \(unbilled\) 310\.25, Non-billable 0\)") "Last month's credits by class are listed in the order prepaid, pay-as-you-go, overage, non-billable (found: $($f.Value))."
Assert-That ($f.Detail -match 'no currency, invoice, price or settlement amounts' -and $f.Detail -match 'never by spending policy' -and $f.Detail -match 'not read as zero') 'The finding says that no price and no policy-level figure exists, and that a class that was not returned is not zero.'
Assert-That ($f.Evidence[0].'Funding class' -eq 'Prepaid credits' -and $f.Evidence[0].'Share of the month' -eq '96.4%' -and $f.Evidence[2].'Funding class' -eq 'Overage (unbilled)') 'The evidence has the share of the month for each class.'
$c = @($script:Calls | Where-Object { $_.Uri -match $fundRoute })
Assert-That ($c.Count -eq 1 -and $c[0].Method -eq 'GET' -and $c[0].Uri -ceq "https://$GraphHost/beta/copilot/costManagement/usageReports/fundingUsageRecords?month=$expectMonth") "The report of the last complete UTC calendar month ($expectMonth) is requested once with a GET from the beta API (got $($c.Uri))."
$m = Get-SpendModel
Assert-That ($m.Funding.State -eq 'Read' -and $m.Funding.Month -eq $expectMonth -and @($m.Funding.Row).Count -eq 4 -and $m.Funding.Total -eq 41510.5) 'The Spend model keeps one row for each class that came back.'
$m.Policies = [pscustomobject]@{ State = 'Read'; Note = ''; Row = @([pscustomobject]@{ Policy = 'Everyone'; Status = 'enabled'; Audience = 'All users'; Billing = 'prepaid credits'; MonthlyLimitKind = 'Limited'; MonthlyLimit = 100000; PerUserLimitKind = 'Unlimited'; PerUserLimit = $null; Cowork = $true; ServicesNote = ''; Groups = $null; Alerts = 'On' }) }
$textF = Get-HtmlPlainText (Get-HtmlSpend @{ Spend = $m })
Assert-That ($textF -match "Credits used in $expectMonth by funding class" -and $textF -match 'Prepaid credits 40,000 96\.4 % credits' -and $textF -match 'Overage \(unbilled\) 310 0\.7 % credits' -and $textF -match 'not an invoiced charge') 'The Spend page shows the funding classes, whole credits and the share.'
Assert-That ($textF -match 'How much of each spending policy''s limit was used is not read: no usage report is split by spending policy' -and $textF -match 'How much of each limit was used is not read: the Cost Management usage reports are never split by spending policy' -and $textF -notmatch 'used against its limit') 'The page says, in the funding block and in the spending policies block, that the use of each limit is not read and why, and shows no figure for it.'
Assert-That ((Get-HtmlSpend @{ Spend = $m }) -notmatch '(?i)\$\s?\d|\bUSD\b|\bEUR\b|\bGBP\b|price per|per credit') 'The page speaks of credits only, never of money.'
$sum = Get-SpendSummary $m
Assert-That ($sum.CreditsByFundingMonth -eq $expectMonth -and $sum.CreditsByFundingClass['prepaid'] -eq 40000.25 -and $sum.CreditsByFundingClass['nonBillable'] -eq 0 -and $sum.CreditsByFundingClass.Count -eq 4) 'run-summary.json has the month and each class.'
$csvRows = Get-SpendCsvRow $m
$fr = @($csvRows.Credit | Where-Object { $_.Dimension -eq 'Funding class (last month)' })
Assert-That ($fr.Count -eq 4 -and $fr[0].Name -eq 'Prepaid credits' -and $fr[0].Credits -eq 40000.25 -and $fr[0].From -eq "$expectMonth-01" -and $null -eq $fr[0].Billed) 'credit-consumption.csv has a row for each class, exact to two decimals, with the month as the window.'

# a class that did not come back is absent, never zero; an unknown class keeps its name
Initialize-State
Add-Route $fundRoute @(@{ Body = @{ value = @((Get-FundRow 'prepaid' 10), (Get-FundRow 'unknownFutureValue' 5)) } })
Invoke-Fund
$f = Get-F '15.2' $fundTitle
$m = Get-SpendModel
Assert-That ($f.Value -match 'Prepaid credits 10, unknownFutureValue 5' -and $f.Value -notmatch 'Pay-as-you-go|Overage' -and @($m.Funding.Row).Count -eq 2) 'Only the classes the service returned are shown; the others are absent, not zero.'
# an empty answer: no number
Initialize-State
Add-Route $fundRoute @(@{ Body = @{ value = @() } })
Invoke-Fund
$f = Get-F '15.2' $fundTitle
$m = Get-SpendModel
Assert-That ($f.Status -eq 'Info' -and $f.Value -ceq "The service returned no funding rows for $expectMonth" -and $f.Detail -match '^An empty answer is not proof that no credits were used' -and $m.Funding.State -eq 'Read' -and @($m.Funding.Row).Count -eq 0 -and $null -eq $m.Funding.Total) 'An empty answer says so and shows no total (never 0 credits).'
Assert-That ((Get-HtmlPlainText (Get-HtmlSpend @{ Spend = $m })) -match "The service returned no funding rows for $expectMonth" -and @((Get-SpendCsvRow $m).Credit | Where-Object { $_.Dimension -like 'Funding*' }).Count -eq 0) 'The page says that the service returned no rows and writes no funding row.'
# wrong shapes
foreach ($case in @(
        @{ Label = 'a web page'; Body = '<html>gateway</html>' }
        @{ Label = 'a row with no funding class'; Body = @{ value = @(@{ consumedQuantity = 5 }) } }
        @{ Label = 'a quantity that is not a number'; Body = @{ value = @(@{ fundingClass = 'prepaid'; consumedQuantity = 'many' }) } }
        @{ Label = 'a missing quantity'; Body = @{ value = @(@{ fundingClass = 'prepaid' }) } }
        @{ Label = 'the same class twice'; Body = @{ value = @((Get-FundRow 'prepaid' 1), (Get-FundRow 'prepaid' 2)) } }
        @{ Label = 'a value that is not a list'; Body = @{ value = 'x' } }
        @{ Label = 'a body with no value'; Body = @{ error = 'x' } })) {
    Initialize-State
    Add-Route $fundRoute @(@{ Body = $case.Body })
    Invoke-Fund
    $f = Get-F '15.2' $fundTitle
    $fm = Get-SpendFundingModel
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Detail -match '^The service answered, but not in the documented shape|^HTTP 200' -and $f.Confidence -eq 'NotVerified') "Funding ($($case.Label)): an answer in the wrong shape is Not verified (found $($f.Status): $($f.Detail))."
    Assert-That ($fm.State -eq 'Not read' -and @($fm.Row).Count -eq 0 -and $null -eq $fm.Total) "Funding ($($case.Label)): the Spend page says Not read and shows no credits."
}
foreach ($case in @(@{ S = 401; Reason = 'Unauthorized' }, @{ S = 403; Reason = 'Forbidden' }, @{ S = 404; Reason = 'Not Found' }, @{ S = 500; Reason = 'Internal Server Error' })) {
    Initialize-State
    Add-Route $fundRoute @(@{ Status = $case.S; Reason = $case.Reason; ErrorDetails = '{"error":{"code":"Nope","message":"Not for you."}}' })
    Invoke-Fund
    $f = Get-F '15.2' $fundTitle
    $fm = Get-SpendFundingModel
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Detail -match "^HTTP $($case.S)" -and (Get-CallCount $fundRoute) -eq 1) "Funding (HTTP $($case.S)): Not verified, with the status, after one call."
    Assert-That ($fm.State -eq 'Not read' -and $fm.Reason -match "HTTP $($case.S)") "Funding (HTTP $($case.S)): the Spend page says Not read with the status."
    if ($case.S -eq 401 -or $case.S -eq 403) {
        Assert-That ($f.Recommendation -match 'CopilotCostManagement-Reports\.Read\.All' -and $f.Recommendation -match 'admin consent' -and $f.Recommendation -match '-ClientId' -and $f.Recommendation -match 'default sign-in client may not carry') "Funding (HTTP $($case.S)): the exact consent action is named."
        Assert-That ($fm.Next -match 'CopilotCostManagement-Reports\.Read\.All' -and $fm.Next -match '-ClientId') "Funding (HTTP $($case.S)): the Spend page says what to do."
    }
}

# ==================================================================== 5. Power Platform role-based access control
function Get-Assignment {
    param([int]$N, [string]$Role, [string]$Type, [string]$Who, [string]$Scope = "/tenants/$tid", [hashtable]$Extra = @{})
    $a = [ordered]@{ roleAssignmentId = ('77777777-0000-4000-8000-{0:D12}' -f $N); scope = $Scope; principalType = $Type; principalObjectId = $Who; roleDefinitionId = $Role
        createdByPrincipalType = 'User'; createdByPrincipalObjectId = $Who; createdOn = '2026-09-01T10:00:00Z'; expiresOn = $null; source = 'Direct'; entraRoleName = $null; dataverseRoleName = $null }
    foreach ($k in $Extra.Keys) { $a[$k] = $Extra[$k] }
    return $a
}
$u1 = 'a1111111-1111-4111-8111-000000000001'; $u2 = 'a1111111-1111-4111-8111-000000000002'; $u3 = 'a1111111-1111-4111-8111-000000000003'
$g1 = 'c3333333-3333-4333-8333-000000000001'; $sp1 = 'a3333333-3333-4333-8333-000000000001'
function Add-DirectoryAnswer {
    Add-Route 'directoryObjects/getByIds' @(@{ Body = @{ value = @(
                    @{ '@odata.type' = '#microsoft.graph.user'; id = $u1; displayName = 'Una Owner'; userPrincipalName = 'una@contoso.test' }
                    @{ '@odata.type' = '#microsoft.graph.user'; id = $u2; displayName = 'Ray Reader'; userPrincipalName = 'ray@contoso.test' }
                    @{ '@odata.type' = '#microsoft.graph.user'; id = $u3; displayName = 'Vic Virtual'; userPrincipalName = 'vic@contoso.test' }
                    @{ '@odata.type' = '#microsoft.graph.group'; id = $g1; displayName = 'Platform Admins' }
                    @{ '@odata.type' = '#microsoft.graph.servicePrincipal'; id = $sp1; displayName = 'Deploy Pipeline' }) } }) 'POST'
}
$definitions = @(
    @{ roleDefinitionId = $rbacAdminRole; roleDefinitionName = 'Power Platform Role Based Access Control Administrator' }, @{ roleDefinitionId = $readerRole; roleDefinitionName = 'Power Platform Reader' }
    @{ roleDefinitionId = $contributorRole; roleDefinitionName = 'Power Platform Contributor' }, @{ roleDefinitionId = $ownerRole; roleDefinitionName = 'Power Platform Owner' }
    @{ roleDefinitionId = 'b0b0b0b0-0000-4000-8000-000000000001'; roleDefinitionName = 'Power Platform Backup Reader' })
function Add-RbacAnswer {
    param($Item)
    Add-Route 'authorization/roleAssignments' @(@{ Body = @{ value = @($Item) } })
    Add-Route 'authorization/roleDefinitions' @(@{ Body = @{ value = @($definitions) } })
}
function Add-ManyAssignment {
    param([int]$N, [string]$Type = 'User')
    Add-RbacAnswer @(1..$N | ForEach-Object { Get-Assignment $_ $contributorRole $Type ('a9999999-9999-4999-8999-{0:D12}' -f $_) })
}
$mixed = @(
    (Get-Assignment 1 $ownerRole 'User' $u1)
    (Get-Assignment 2 $contributorRole 'Group' $g1)
    (Get-Assignment 3 $contributorRole 'ApplicationUser' $sp1)
    (Get-Assignment 4 $readerRole 'User' $u2)
    (Get-Assignment 5 $contributorRole 'User' $u2 -Scope "/tenants/$tid/environments/e0000000-0000-4000-8000-000000000001")
    (Get-Assignment 6 $ownerRole 'User' $u2 -Extra @{ expiresOn = '2026-01-01T00:00:00Z' })
    (Get-Assignment 7 $ownerRole 'User' $u3 -Extra @{ source = 'EntraRole'; entraRoleName = 'Global Administrator' })
    (Get-Assignment 8 'b0b0b0b0-0000-4000-8000-000000000001' 'User' $u2)
    (Get-Assignment 9 $contributorRole 'Group' $g1 -Scope "/tenants/$tid/environmentgroups/d0d0d0d0-0000-4000-8000-000000000001")
    (Get-Assignment 10 $rbacAdminRole 'User' $u1))
Initialize-State
Add-DirectoryAnswer
Add-RbacAnswer $mixed
Invoke-Rbac
$f = Get-F '2.1' $rbacTitle
Assert-That ($null -ne $f -and $f.Status -eq 'Info' -and $f.Severity -eq 'High' -and $f.Recommendation -match '^Recommended:.*members of each group' -and $f.Confidence -eq 'Configuration') 'A group among the principals makes the finding Info with a Recommended action.'
Assert-That ($f.Value -ceq '3 principals hold Power Platform Owner, Contributor or RBAC Administrator at tenant scope (2 Contributor assignments, 1 Owner assignment, 1 RBAC Administrator assignment; 1 user, 1 group, 1 application); threshold 5') "Three principals are counted once each however many roles they hold (found: $($f.Value))."
Assert-That (@($f.Evidence).Count -eq 10 -and ((@($f.Evidence[0].PSObject.Properties.Name) -join ',') -ceq 'Role,Scope,Principal,Kind,Account,PrincipalId,Granted,Expires,Note')) 'Every assignment is listed in the evidence, with the roles counted first.'
$notes = @($f.Evidence | Where-Object { $_.Note } | ForEach-Object { $_.Note })
Assert-That (@($notes | Where-Object { $_ -eq 'Read-only role' }).Count -eq 1 -and @($notes | Where-Object { $_ -match 'Entra or Dataverse role' }).Count -eq 1 -and @($notes | Where-Object { $_ -eq 'Expired' }).Count -eq 1 -and @($notes | Where-Object { $_ -eq 'Scope narrower than the tenant' }).Count -eq 2 -and @($notes | Where-Object { $_ -eq 'Not one of the roles counted here' }).Count -eq 1) 'The read-only role, the virtual grant, the expired assignment, the two narrower scopes and the other role are listed and not counted, each with its reason.'
$envRow = @($f.Evidence | Where-Object { $_.Scope -like 'Environment:*' })
Assert-That ($envRow.Count -eq 1 -and $envRow[0].Scope -eq 'Environment: Contoso Production' -and @($f.Evidence | Where-Object { $_.Scope -like 'Environment group: d0d0d0d0*' }).Count -eq 1) 'A narrower scope is shown by the environment name or the environment group ID.'
Assert-That (@($f.Evidence | Where-Object { $_.Principal -eq 'Platform Admins' -and $_.Kind -eq 'Group' -and $_.Role -eq 'Power Platform Contributor' }).Count -eq 2 -and @($f.Evidence | Where-Object { $_.Principal -eq 'Una Owner' -and $_.Account -eq 'una@contoso.test' }).Count -eq 2) 'Names and accounts come from Microsoft Graph.'
$made = @($script:Calls)
Assert-That ((Get-CallCount 'authorization/roleAssignments' 'GET') -eq 1 -and (Get-CallCount 'authorization/roleDefinitions' 'GET') -eq 1 -and (Get-CallCount 'directoryObjects/getByIds' 'POST') -eq 1 -and $made.Count -eq 3) 'Three calls: the assignments, the role definitions and one batched name lookup.'
Assert-That (@($made | Where-Object { $_.Method -ne 'GET' -and $_.Uri -notmatch 'directoryObjects/getByIds' }).Count -eq 0) 'Nothing but a GET is sent to the Power Platform API; the Graph lookup is the one POST.'
Assert-That ($made[0].Uri -ceq "$pp/authorization/roleAssignments?api-version=$ApiVersion" -and $made[0].Authorization -eq 'Bearer fake-token') 'The assignments are read from the documented address and api-version with the sign-in in use.'
$lookup = ($made | Where-Object { $_.Uri -match 'getByIds' })[0].Body | ConvertFrom-Json
Assert-That (@($lookup.ids).Count -eq 5 -and @($lookup.types) -contains 'group' -and @($lookup.types) -contains 'servicePrincipal' -and @($lookup.types) -contains 'user') 'Each of the 5 principals is looked up once, as a user, a service principal or a group.'
$rows = @($script:AccessRows | Where-Object { $_.Source -eq '2.1' })
Assert-That ($rows.Count -eq 4 -and @($rows | Where-Object { $_.Scope -ne 'Tenant' }).Count -eq 0 -and @($rows | Where-Object { $_.Role -eq 'Power Platform RBAC Administrator' -and $_.Principal -eq 'Una Owner' }).Count -eq 1 -and @($rows | Where-Object { $_.Level -ne 'Admin' }).Count -eq 0) 'The People and access page gets the four tenant-wide assignments that are counted, at the tenant place, as administrators.'
Assert-That ($script:AccessSource['rbac'].Read -eq 1 -and $script:AccessSource['rbac'].Total -eq 1 -and $script:AccessSource['rbac'].Partial -eq 0) 'The source of the page is recorded as read.'
$pm = Get-PeopleModel
Assert-That ($null -ne $pm -and @($pm.Sources | Where-Object { $_.Id -eq 'rbac' -and $_.State -eq 'Read' }).Count -eq 1) 'The People model lists the role-based access control source as read.'
Assert-That (@($pm.Rows | Where-Object { $_.Source -eq '2.1' }).Count -eq 4 -and $pm.Numbers.TenantWide -eq 1 -and $pm.Numbers.AppUsers -eq 1 -and $pm.Numbers.TeamGroup -eq 1 -and $pm.Numbers.Standing -eq 0) 'One person, one application and one group hold the tenant-wide roles; they are not counted as standing Entra admin assignments.'
$ph = Get-HtmlPeople ([pscustomobject]@{ People = $pm })
Assert-That ($ph -match 'Power Platform Owner' -and $ph -match 'Deploy Pipeline' -and $ph -match 'Power Platform role-based access control \(preview\)' -and $ph -match 'Not covered: Power Platform role-based access control assignments at an environment group or environment scope') 'The page lists the holders, names the source and says what is not covered.'
Assert-That ($ph -match "href='#f-F\d+'>2\.1<") 'A row links to the finding of check 2.1.'

# ---- thresholds
Initialize-State
Add-ManyAssignment 5
Invoke-Rbac
$f = Get-F '2.1' $rbacTitle
Assert-That ($f.Status -eq 'Pass' -and -not $f.Recommendation) 'Five principals with no group is within the threshold: Pass.'
Initialize-State
Add-ManyAssignment 6
Invoke-Rbac
$f = Get-F '2.1' $rbacTitle
Assert-That ($f.Status -eq 'Warning' -and $f.Recommendation -match 'Review each principal in the evidence' -and $f.Value -match '^6 principals hold' -and $f.Detail -match 'this script''s own' -and $f.Detail -match 'Microsoft publishes none') 'More than 5 principals is a Warning, and the threshold is said to be the script''s own.'
Initialize-State
Add-ManyAssignment 3 'ApplicationUser'
Invoke-Rbac
Assert-That ((Get-F '2.1' $rbacTitle).Status -eq 'Pass') 'A few applications pass: Microsoft documents service principals as the focus of this preview feature.'
Initialize-State
Add-RbacAnswer @((Get-Assignment 1 $readerRole 'User' $u2), (Get-Assignment 2 $contributorRole 'User' $u2 -Scope "/tenants/$tid/environments/e0000000-0000-4000-8000-000000000001"))
Invoke-Rbac
$f = Get-F '2.1' $rbacTitle
Assert-That ($f.Status -eq 'Pass' -and $f.Value -match '^No principal holds Power Platform Owner, Contributor or RBAC Administrator at tenant scope in the 2 assignments the service returned' -and @($script:AccessRows | Where-Object { $_.Source -eq '2.1' }).Count -eq 0) 'Assignments of a read-only role and at a narrower scope are listed, not counted, and give no People row.'
# an empty list is never a Pass
Initialize-State
Add-RbacAnswer @()
Invoke-Rbac
$f = Get-F '2.1' $rbacTitle
Assert-That ($f.Status -eq 'Info' -and $f.Value -ceq 'The service returned no Power Platform role assignments' -and $f.Detail -match '^An empty list is not proof that nobody holds these roles' -and $script:AccessSource['rbac'].Read -eq 1) 'An empty list says that the service returned none, and is not a Pass.'
# a role ID and a scope in capitals, a type the script does not know
Initialize-State
Add-DirectoryAnswer
Add-RbacAnswer @((Get-Assignment 1 $ownerRole.ToUpper() 'user' $u1 -Scope ("/tenants/$tid/").ToUpper().Replace('/TENANTS/', '/tenants/')), (Get-Assignment 2 $contributorRole 'Robot' 'a8888888-8888-4888-8888-000000000001'))
Invoke-Rbac
$f = Get-F '2.1' $rbacTitle
$odd = @($f.Evidence | Where-Object { $_.PrincipalId -eq 'a8888888-8888-4888-8888-000000000001' })
Assert-That ($f.Value -match '^2 principals hold' -and $odd.Count -eq 1 -and $odd[0].Kind -eq 'Not read' -and @($f.Evidence | Where-Object { $_.Role -eq 'Power Platform Owner' -and $_.Scope -eq 'Tenant' }).Count -eq 1) 'A role ID or a scope in another case is recognized; a principal type the script does not know is counted and listed as Not read.'

# ---- wrong shapes and refusals are Not verified, and the People page says Not read
foreach ($case in @(
        @{ Label = 'a web page'; Body = '<html>gateway</html>' }
        @{ Label = 'a value that is not a list'; Body = @{ value = 'x' } }
        @{ Label = 'items with no principal'; Body = @{ value = @(@{ roleAssignmentId = 'x'; scope = "/tenants/$tid"; roleDefinitionId = $ownerRole }) } }
        @{ Label = 'items with no scope'; Body = @{ value = @(@{ principalObjectId = $u1; roleDefinitionId = $ownerRole }) } }
        @{ Label = 'an item that is a number'; Body = @{ value = @(1, 2) } })) {
    Initialize-State
    Add-Route 'authorization/roleAssignments' @(@{ Body = $case.Body })
    Invoke-Rbac
    $f = Get-F '2.1' $rbacTitle
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Severity -eq 'Medium' -and $f.Confidence -eq 'NotVerified' -and $f.Detail -match '^HTTP 200') "Role assignments ($($case.Label)): an answer in the wrong shape is Not verified (found $($f.Status): $($f.Detail))."
    Assert-That ($script:AccessSource['rbac'].Read -eq 0 -and @($script:AccessRows | Where-Object { $_.Source -eq '2.1' }).Count -eq 0) "Role assignments ($($case.Label)): the People source is Not read and no holder is invented."
}
foreach ($case in @(@{ S = 401; Reason = 'Unauthorized' }, @{ S = 403; Reason = 'Forbidden' }, @{ S = 404; Reason = 'Not Found' }, @{ S = 500; Reason = 'Internal Server Error' })) {
    Initialize-State
    Add-Route 'authorization/roleAssignments' @(@{ Status = $case.S; Reason = $case.Reason; ErrorDetails = '{"error":{"code":"InsufficientDelegatedPermissions","message":"Application missing required delegated permissions: Authorization.Read"}}' })
    Invoke-Rbac
    $f = Get-F '2.1' $rbacTitle
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Severity -eq 'Medium' -and $f.Detail -match "^HTTP $($case.S)" -and $f.Source -like "$PowerPlatformApiHost*") "Role assignments (HTTP $($case.S)): Not verified, with the status and the host."
    Assert-That ((Get-CallCount 'authorization/roleAssignments') -eq 1 -and (Get-CallCount 'authorization/roleDefinitions') -eq 0 -and (Get-CallCount 'getByIds') -eq 0) "Role assignments (HTTP $($case.S)): one call, and no role definition or name lookup after a failure."
    if ($case.S -eq 401 -or $case.S -eq 403) {
        Assert-That ($f.Recommendation -match 'Authorization\.Read' -and $f.Recommendation -match 'Authorization\.RoleAssignments\.Read' -and $f.Recommendation -match '/tenants/\{tenantId\}' -and $f.Recommendation -match 'admin consent') "Role assignments (HTTP $($case.S)): the permission, the RBAC permission and the scope are named."
    }
    $pm = Get-PeopleModel
    $src = @($pm.Sources | Where-Object { $_.Id -eq 'rbac' })[0]
    Assert-That ($src.State -eq 'Not read' -and $src.Why -match "HTTP $($case.S)") "Role assignments (HTTP $($case.S)): the People page lists the source as Not read with the reason."
    Assert-That ((Get-HtmlPeople ([pscustomobject]@{ People = $pm })) -match 'Power Platform role-based access control \(preview\)') "Role assignments (HTTP $($case.S)): the page names the source that was not read."
}
# a run that did not read role assignments shows the page as before
Initialize-State
Add-AccessSource '6.1' -Read 1 -Total 1
Add-AccessRow '6.1' (@($script:EnvMap.Values)[0]) 'Una Owner' 'una@contoso.test' 'User' 'System Administrator' 'Direct'
$pm = Get-PeopleModel
Assert-That (@($pm.Sources | Where-Object { $_.Id -eq 'rbac' }).Count -eq 0) 'A run that did not read role assignments shows the page exactly as before (no rbac source).'

# ---- an application sign-in: the refusal advice names the application permission or the role, never a delegated permission or an Entra role for a person
$script:Auth.AppOnly = $true
try {
    Initialize-State
    Add-UsageAnswer @{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"Nope","message":"Not for you."}}' }
    Invoke-Seat
    $f = Get-F '18.9' $seatTitle
    $a = Get-ActivityModel
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Recommendation -match 'application permission Reports\.Read\.All' -and $f.Recommendation -match 'admin consent' -and $f.Recommendation -match '-SkipSeatActivity' -and $f.Recommendation -notmatch 'delegated|Reports Reader|default sign-in client') 'App-only seat activity (HTTP 403): the finding names the application permission, not a delegated permission or a role for a person.'
    Assert-That ($a.Next -match 'application permission Reports\.Read\.All' -and $a.Next -match '-SkipSeatActivity' -and $a.Next -notmatch 'delegated|Reports Reader|default sign-in client') 'App-only seat activity (HTTP 403): the Spend page says the same.'
    Initialize-State
    Add-Route $fundRoute @(@{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"Nope","message":"Not for you."}}' })
    Invoke-Fund
    $f = Get-F '15.2' $fundTitle
    $fm = Get-SpendFundingModel
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Recommendation -match 'application permission CopilotCostManagement-Reports\.Read\.All' -and $f.Recommendation -notmatch 'delegated|default sign-in client') 'App-only funding (HTTP 403): the finding names the application permission.'
    Assert-That ($fm.Next -match 'application permission CopilotCostManagement-Reports\.Read\.All' -and $fm.Next -notmatch 'delegated|default sign-in client') 'App-only funding (HTTP 403): the Spend page says the same.'
    Initialize-State
    Add-Route 'authorization/roleAssignments' @(@{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"Nope","message":"Not for you."}}' })
    Invoke-Rbac
    $f = Get-F '2.1' $rbacTitle
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Recommendation -match 'Power Platform reader role' -and $f.Recommendation -match 'service principal' -and $f.Recommendation -notmatch 'delegated Power Platform API permission') 'App-only role assignments (HTTP 403): the finding names the Power Platform reader role, not a delegated permission.'
}
finally { $script:Auth.AppOnly = $false }
Initialize-State
Add-UsageAnswer @{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"Nope","message":"Not for you."}}' }
Invoke-Seat
Assert-That ((Get-F '18.9' $seatTitle).Recommendation -match 'delegated Microsoft Graph permission Reports\.Read\.All') 'A signed-in user is still told about the delegated permission (the app-only wording does not leak).'

# ---- names: when they cannot be read the rows show the account ID
Initialize-State
Add-Route 'directoryObjects/getByIds' @(@{ Status = 403; Reason = 'Forbidden' }) 'POST'
Add-RbacAnswer @((Get-Assignment 1 $ownerRole 'User' $u1))
Invoke-Rbac
$f = Get-F '2.1' $rbacTitle
Assert-That ($f.Status -eq 'Pass' -and $f.Evidence[0].Principal -eq $u1 -and $f.Evidence[0].Account -eq '' -and @($script:Limitations | Where-Object { $_.Area -eq 'Ownership' -and $_.Text -match 'Power Platform role assignments could not be read from Microsoft Graph \(HTTP 403\)' }).Count -eq 1 -and $script:OwnerLookupFailed) 'When Microsoft Graph refuses the name lookup the finding still works, shows the account ID and a limitation says so.'
Initialize-State
$script:SkipEntra = $true
Add-RbacAnswer @((Get-Assignment 1 $ownerRole 'User' $u1))
Invoke-Rbac
Assert-That ((Get-CallCount 'getByIds') -eq 0 -and (Get-F '2.1' $rbacTitle).Status -eq 'Pass') 'With -SkipEntra the role assignments are still read (they come from the Power Platform API) and no Graph lookup is made.'
$script:SkipEntra = $false
Initialize-State
$script:OwnerLookupFailed = $true
Add-RbacAnswer @((Get-Assignment 1 $ownerRole 'User' $u1))
Invoke-Rbac
Assert-That ((Get-CallCount 'getByIds') -eq 0) 'After an earlier name lookup failed no more lookups are made.'
Initialize-State
$script:OwnerNames[$u1] = 'Una Owner'; $script:OwnerUpns[$u1] = 'una@contoso.test'
Add-RbacAnswer @((Get-Assignment 1 $ownerRole 'User' $u1))
Invoke-Rbac
Assert-That ((Get-CallCount 'getByIds') -eq 0 -and (Get-F '2.1' $rbacTitle).Evidence[0].Principal -eq 'Una Owner') 'A principal already named by an earlier step is not looked up again.'
Initialize-State
Add-Route 'directoryObjects/getByIds' @(@{ Body = @{ value = @() } }) 'POST'
Add-RbacAnswer @(1..1500 | ForEach-Object { Get-Assignment $_ $contributorRole 'User' ('a7777777-7777-4777-8777-{0:D12}' -f $_) })
Invoke-Rbac
Assert-That ((Get-CallCount 'getByIds' 'POST') -eq 2) 'Names are looked up in batches of 1,000 (1,500 principals, two calls).'

# ---- paging
Initialize-State
Add-Route 'authorization/roleAssignments' @(
    @{ Body = @{ value = @((Get-Assignment 1 $ownerRole 'User' $u1)); '@odata.nextLink' = "$pp/authorization/roleAssignments?api-version=$ApiVersion&skiptoken=p2" } }
    @{ Body = @{ value = @((Get-Assignment 2 $contributorRole 'User' $u2)); nextLink = "$pp/authorization/roleAssignments?api-version=$ApiVersion&skiptoken=p3" } }
    @{ Body = @{ value = @((Get-Assignment 3 $contributorRole 'User' $u3)) } })
Add-Route 'authorization/roleDefinitions' @(@{ Body = @{ value = @($definitions) } })
Invoke-Rbac
$f = Get-F '2.1' $rbacTitle
Assert-That ((Get-CallCount 'authorization/roleAssignments') -eq 3 -and $f.Value -match '^3 principals hold' -and $f.Confidence -eq 'Configuration' -and @($script:Limitations | Where-Object { $_.Area -eq 'Power Platform API' }).Count -eq 0) 'Three pages are followed, and all the assignments are counted.'
Initialize-State
Add-Route 'authorization/roleAssignments' @(@{ Body = @{ value = @((Get-Assignment 1 $ownerRole 'User' $u1)); '@odata.nextLink' = 'https://evil.example/authorization/roleAssignments?api-version=2024-10-01' } })
Invoke-Rbac
Assert-That (@($script:Calls | Where-Object { $_.Uri -match 'evil\.example' }).Count -eq 0 -and @($script:Limitations | Where-Object { $_.Area -eq 'Security' -and $_.Text -match 'different host' -and $_.Text -match 'No access token was sent' }).Count -eq 1) 'A next link to another host is not followed, no token is sent to it and a limitation says so.'
Initialize-State
Add-Route 'authorization/roleAssignments' @(@{ Body = @{ value = @((Get-Assignment 1 $ownerRole 'User' $u1)); '@odata.nextLink' = "$pp/authorization/roleAssignments?api-version=$ApiVersion&skiptoken=again" } })
Invoke-Rbac
$f = Get-F '2.1' $rbacTitle
Assert-That ((Get-CallCount 'authorization/roleAssignments') -eq 100 -and $f.Value -match '^At least 1 principal holds' -and $f.Confidence -eq 'Sample' -and $f.Detail -match 'more pages than the script reads' -and @($script:Limitations | Where-Object { $_.Area -eq 'Power Platform API' -and $_.Text -match 'floor' }).Count -eq 1 -and $script:AccessSource['rbac'].Partial -eq 1) 'A list that never ends is cut after 100 pages: the counts are a floor, the confidence is Sample and a limitation says so.'
$pmCut = Get-PeopleModel
Assert-That (@($pmCut.Sources | Where-Object { $_.Id -eq 'rbac' -and $_.State -eq 'Partly read' }).Count -eq 1) 'A cut list makes the People source Partly read.'

# ==================================================================== 6. no scan limit applies: none of the reads loops over environments
$counts = @()
foreach ($extra in 0, 400) {
    Initialize-State (Get-TestEnvMap -Extra $extra)
    Add-DirectoryAnswer
    Add-RbacAnswer $mixed
    Add-UsageAnswer @{ Body = (Get-UsageCsv (Get-EdgePerson)) }
    Add-Route $fundRoute @(@{ Body = @{ value = @((Get-FundRow 'prepaid' 10)) } })
    $null = & { Test-CopilotLicense; Test-CopilotSeatActivity; Test-CopilotFundingUsage; Test-PowerPlatformRbac } 6>$null
    $counts += [pscustomobject]@{ Environments = $script:EnvMap.Count; Calls = $script:Calls.Count; Coverage = @($script:CoverageRecords).Count }
}
Assert-That ($counts[0].Calls -eq $counts[1].Calls -and $counts[1].Environments -gt 400 -and $counts[0].Coverage -eq 0 -and $counts[1].Coverage -eq 0) "The new reads make the same number of calls for $($counts[0].Environments) and $($counts[1].Environments) environments, so no scan limit applies and no coverage record is needed (calls: $($counts[0].Calls) and $($counts[1].Calls))."
Assert-That (@($script:Calls | Where-Object { $_.Method -ne 'GET' -and $_.Uri -notmatch 'directoryObjects/getByIds' }).Count -eq 0 -and @($script:Calls | Where-Object { $_.Uri -notmatch "^https://($([regex]::Escape($GraphHost))|$([regex]::Escape($PowerPlatformApiHost)))/" }).Count -eq 0) 'Only Microsoft Graph and the Power Platform API are called, and only with GET (and the one name lookup).'

# ==================================================================== 7 and 8. the outputs, from hostile data
$evil = @{
    Script = '<script>window.__pwn=1</script>'; Img = '<img src=x onerror=window.__pwn=2>'; Close = '</script><script>window.__pwn=3</script>'
    Quote = "x' onmouseover='window.__pwn=4' y='"; DQuote = 'x" onfocus="window.__pwn=5" autofocus="'; Svg = '<svg/onload=window.__pwn=7>'
}
$payload = (($evil.Keys | Sort-Object | ForEach-Object { $evil[$_] }) -join ' ')
$emoji = [char]::ConvertFromUtf32(0x1F600)
$hostileName = @{
    Seat1 = "Secret Person $payload"; Seat2 = '=HYPERLINK("http://evil.example","x")'; Seat3 = "+cmd|'/C calc'!A0 $emoji"; Seat4 = ('Long ' + ('LONGTEXT' * 400)); Seat5 = "Ctl $([char]1)name"
    Rbac1 = "Secret Group $payload"; Rbac2 = "=cmd|'/C calc'!A1"; Env = "Secret Env $payload"
}
function Initialize-ReportState {
    Initialize-State
    $env1 = Get-TestEnv 1 $hostileName.Env 'Production'
    $script:EnvMap = @{ $env1.Id = $env1 }
    foreach ($t in 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    Add-Route 'v1\.0/subscribedSkus' @(@{ Body = (Get-AssignedSku -Purchased 10 -Assigned 7) })
    Add-UsageAnswer @{ Body = (Get-UsageCsv @((Get-Person $hostileName.Seat1 5 'secret.person@evil.example'), (Get-Person $hostileName.Seat2 40 'secret.formula@evil.example'), (Get-Person $hostileName.Seat3 90 'secret.plus@evil.example'),
                (Get-Person $hostileName.Seat4 $null 'secret.long@evil.example'), (Get-Person $hostileName.Seat5 100 'secret.ctrl@evil.example'))) }
    Add-Route $fundRoute @(@{ Body = @{ value = @((Get-FundRow 'prepaid' 100), (Get-FundRow '<img src=x onerror=window.__pwn=2>' 5)) } })
    Add-Route 'directoryObjects/getByIds' @(@{ Body = @{ value = @(
                    @{ '@odata.type' = '#microsoft.graph.group'; id = $g1; displayName = $hostileName.Rbac1 }
                    @{ '@odata.type' = '#microsoft.graph.user'; id = $u1; displayName = $hostileName.Rbac2; userPrincipalName = 'secret.rbac@evil.example' }) } }) 'POST'
    Add-RbacAnswer @((Get-Assignment 1 $ownerRole 'User' $u1), (Get-Assignment 2 $contributorRole 'Group' $g1), (Get-Assignment 3 $contributorRole 'User' $u1 -Scope "/tenants/$tid/environments/$($env1.Id)"))
    $null = & { Test-CopilotLicense; Test-CopilotSeatActivity; Test-CopilotFundingUsage; Test-PowerPlatformRbac } 6>$null
    $script:Auth.User = 'tester@tenantcorp.test'
}
$root = if ($KeepReportPath) { New-Item -ItemType Directory -Force -Path $KeepReportPath | Select-Object -ExpandProperty FullName } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-cost-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
try {
    Initialize-ReportState
    $dir = Join-Path $root 'hostile'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $findingCount = $script:Findings.Count
    $htmlPath = Write-Report -Dir $dir -Started (Get-Date)
    $html = [System.IO.File]::ReadAllText($htmlPath)
    $m = Get-SpendModel
    Assert-That (@($script:Limitations | Where-Object { $_.Area -in @('Word report', 'PowerPoint deck', 'Spend and capacity page', 'People and access page') }).Count -eq 0) "No page, Word or PowerPoint limitation expected (found: $(@($script:Limitations | ForEach-Object { $_.Area + ': ' + $_.Text }) -join ' | '))."
    Assert-That ($script:Findings.Count -eq $findingCount) 'Writing the report must not add a finding.'
    foreach ($k in $evil.Keys) { Assert-That (-not $html.Contains($evil[$k])) "Hostile $k`: the raw payload should not appear in report.html." }
    Assert-That ($html.Contains('&lt;script&gt;window.__pwn=1&lt;/script&gt;')) 'Hostile text should be shown, encoded.'
    Assert-That ($html -notmatch '(?i)<script[^>]*>\s*window\.__pwn' -and $html -notmatch '(?i)<img\s' -and $html -notmatch '(?i)<svg/') 'No hostile element should be created.'
    $tags = @([regex]::Matches($html, '<[A-Za-z][^>]*>') | ForEach-Object { $_.Value -replace "='[^']*'", "=''" -replace '="[^"]*"', '=""' })
    Assert-That (@($tags | Where-Object { $_ -match '(?i)\son[a-z]+\s*=' }).Count -eq 0) 'No tag should carry an event handler attribute.'
    Assert-That ($html -notmatch ('LONGTEXT' * 100) -and $html -notmatch '[\x00-\x08\x0B\x0C\x0E-\x1F]') 'A very long value is cut and no control character reaches the page.'
    $spendHtml = Get-HtmlSpend @{ Spend = $m }
    Assert-That ($spendHtml -match 'Seats assigned vs active' -and $spendHtml -match 'by funding class') 'The Spend page has both new blocks.'
    # the evidence files hold the tenant text through Export-SafeCsv: no cell starts a formula
    $evFiles = @(Get-ChildItem -LiteralPath (Join-Path $dir 'evidence') -Filter '*.csv' -ErrorAction SilentlyContinue)
    Assert-That ($evFiles.Count -gt 0) 'The evidence files should be written.'
    foreach ($ef in $evFiles) {
        $cv = Read-CsvTable $ef.FullName
        $badCells = @($cv.Cells | Where-Object { $_ -match '^[=+\-@\t\r]' -and $_ -notmatch '^-?\d+(\.\d+)?$' })
        Assert-That ($badCells.Count -eq 0) "$($ef.Name): no cell may start a formula (found $($badCells.Count): $((@($badCells) | Select-Object -First 2) -join ' | '))."
    }
    foreach ($n in 'licenses.csv', 'credit-consumption.csv', 'privileged-access.csv') {
        Assert-That (Test-Path -LiteralPath (Join-Path $dir $n)) "$n should be written."
        $cv = Read-CsvTable (Join-Path $dir $n)
        $badCells = @($cv.Cells | Where-Object { $_ -match '^[=+\-@\t\r]' -and $_ -notmatch '^-?\d+(\.\d+)?$' })
        Assert-That ($badCells.Count -eq 0) "$n`: no cell may start a formula (found $($badCells.Count): $((@($badCells) | Select-Object -First 2) -join ' | '))."
    }
    # licenses.csv: the existing columns first and unchanged, the new ones appended at the end, on the Copilot SKU row
    $lic = Read-CsvTable (Join-Path $dir 'licenses.csv')
    $names = @($lic.Rows[0].PSObject.Properties.Name)
    $old = @('Sku', 'Area', 'IncludesMicrosoft365Copilot', 'Status', 'AppliesTo', 'Purchased', 'Assigned', 'NotAssigned', 'PercentAssigned', 'Suspended', 'Warning', 'LockedOut', 'Subscriptions', 'Trial', 'NextChange', 'SubscriptionStatus')
    Assert-That (($names[0..15] -join ',') -ceq ($old -join ',') -and (($names[16..($names.Count - 1)] -join ',') -ceq 'CopilotActivityDays,CopilotPeopleActive,CopilotPeopleNoActivity,CopilotSeatsIdleAtLeast,CopilotActivityNote')) "licenses.csv should keep its columns and append the five new ones (found: $($names -join ','))."
    $row = $lic.Rows[0]
    Assert-That ($row.CopilotActivityDays -eq '28' -and $row.CopilotPeopleActive -eq '1' -and $row.CopilotPeopleNoActivity -eq '4' -and $row.CopilotSeatsIdleAtLeast -eq '6' -and $row.CopilotActivityNote -match 'Tenant-wide for all SKUs that include Microsoft 365 Copilot together') 'licenses.csv: the seat activity is on the Copilot SKU row with a note that it is tenant-wide.'
    # the Word report and the deck
    $docx = Get-OfficeXml (Join-Path $dir 'report.docx')
    $pptx = Get-OfficeXml (Join-Path $dir 'report.pptx')
    Assert-That ($docx -match 'Seats assigned vs active' -and $docx -match 'by funding class') 'The Word report has the seat activity and the funding class sections.'
    Assert-That ($pptx -match 'Credits used in' -and $pptx -match 'had no activity in the last 28 days') 'The deck has the seat activity and the funding class lines.'
    foreach ($k in $evil.Keys) { Assert-That (-not $docx.Contains($evil[$k]) -and -not $pptx.Contains($evil[$k])) "Hostile $k`: the raw payload should not appear in the Office files." }
    Assert-That ($docx -match 'through a tenant-wide Power Platform role' -and $pptx -match 'through a tenant-wide Power Platform role') 'The Word report and the deck say that the People and access page covers a tenant-wide Power Platform role.'
    $summaryJson = Get-SpendSummary $m | ConvertTo-Json -Depth 6
    Assert-That ($summaryJson -notmatch 'Secret|evil\.example') 'run-summary.json carries no name from the tenant.'

    # ---- -Redact
    Initialize-ReportState
    $script:Redaction.Active = $true
    $dirR = Join-Path $root 'redacted'
    New-Item -ItemType Directory -Force -Path $dirR | Out-Null
    $null = Write-Report -Dir $dirR -Started (Get-Date)
    $texts = @{}
    foreach ($file in @(Get-ChildItem -LiteralPath $dirR -Recurse -File)) {
        if ($file.Extension -in @('.docx', '.pptx')) { $texts[$file.Name] = (Get-OfficeScanText -Path $file.FullName) }
        elseif ($file.Extension -in @('.html', '.csv', '.json')) { $texts["$($file.Directory.Name)/$($file.Name)"] = [System.IO.File]::ReadAllText($file.FullName) }
    }
    $raw = @('Secret Person', 'Secret Group', 'Secret Env', 'secret.person@evil.example', 'secret.formula@evil.example', 'secret.plus@evil.example', 'secret.long@evil.example', 'secret.ctrl@evil.example', 'secret.rbac@evil.example', 'tester@tenantcorp.test', $u1, $g1, 'e0000000-0000-4000-8000-000000000001')
    foreach ($name in $texts.Keys) {
        $t2 = if ($name -like '*.html') { Convert-HtmlText -Html $texts[$name] -Scan } else { $texts[$name] }
        foreach ($needle in $raw) { Assert-That (-not $t2.Contains($needle)) "Redacted $name`: '$needle' should not appear." }
        Assert-That ($t2 -notmatch '(?i)[A-Za-z0-9._%+-]+@evil\.example') "Redacted $name`: no user principal name of the tenant should survive."
    }
    $seatEvidence = @($texts.Keys | Where-Object { $_ -like 'evidence/*seat-activity*' })
    Assert-That ($seatEvidence.Count -eq 1 -and $texts[$seatEvidence[0]] -match 'user\d{3}@redacted\.example' -and $texts[$seatEvidence[0]] -match 'User \d{3}') 'The idle seat evidence holds pseudonyms for the user and the name.'
    $check = Test-RedactionOutput -Dir $dirR
    Assert-That ($check.Count -eq 0) "The post-write redaction check should find nothing (found $($check.Count) in $(@($check.Survivors | ForEach-Object { $_.File }) -join ', '))."
}
finally {
    $script:Redaction.Active = $false
    if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
}

# ==================================================================== 7. no statement is out of date
$staleScript = [System.IO.File]::ReadAllText($ScriptPath)
foreach ($stale in @('Seats in use is not read here', 'needs a usage report permission this review does not ask for', 'which needs a permission this review does not ask for')) {
    Assert-That ($staleScript -notmatch $stale) "The script should no longer say: $stale"
}
foreach ($doc in @('README.md', 'docs\reading-guide.md', 'docs\glossary.md', 'docs\after-the-run.md', 'docs\troubleshooting.md', 'docs\checks.md', 'docs\security.md')) {
    $p = Join-Path $repoRoot $doc
    if (-not (Test-Path -LiteralPath $p)) { continue }
    $t = [System.IO.File]::ReadAllText($p)
    Assert-That ($t -notmatch 'Whether an assigned seat is used is not read' -and $t -notmatch 'Seats in use is not read' -and $t -notmatch 'whether a license is used is not read' -and $t -notmatch 'Not covered: custom Dataverse roles, Entra roles other than the three above, Azure roles, Power Platform role-based access control, who owns') "$doc should not say that the use of a seat or Power Platform role-based access control is not read."
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks cost, seat and access context checks failed."
}
Write-Output "OK: $checks check(s) passed."
