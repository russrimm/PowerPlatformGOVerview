#requires -Version 7.0
<#
.SYNOPSIS
    Checks the Summary: the verdict, the dates that matter, the decisions for you, the key numbers and their dictionary, in the HTML report, the Word report and the deck.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every web call from a mock and checks that:
      1. the verdict sentence is worked out from the fix summary with the right plurals, says "Not rated" (and why) when the tenant is not rated or the run cannot be relied on,
         and keeps the verdict beside a trust note when the run is only incomplete; the trust note follows the run outcome;
      2. the dates that matter are counted from the run date (never the clock), come with a Microsoft Learn page and the day each was checked, count your own environments,
         say "could not tell" when the inventory was not read, and carry the expiry of each accepted risk;
      3. the decisions are the optional settings the review already reads (adopted, not adopted, to review, not read), never a gap, never in the score;
      4. the key numbers say what they are out of: states come from rate-aware rules, a number is never shown next to a total it exceeds, the capacity number names its type and
         shows used and total, an optional number carries no state, and every KPI key of earlier runs is still in run-summary.json;
      5. the HTML Summary has the verdict first, the three columns, the doors (only to pages that exist), the dates, the decisions, the key numbers and the folds, works without
         JavaScript and links to nothing that is missing; the Appendix holds Terms and numbers;
      6. the Word report and the deck say the same thing: the same verdict, trust note, change since the last run, dates (Microsoft Learn links only) and decisions;
      7. the change since the last run is right with earlier runs, with -SkipDrift, on a first run and without a score;
      8. a run that is not rated, not reliable, incomplete or empty still writes every file and says so everywhere;
      9. hostile text (scripts, markup, formulas, control characters, emoji, long values) is encoded in all three formats and in important-dates.csv and decisions.csv;
     10. -Redact leaves no real name in the Summary, the CSV files, the Word report or the deck, and the post-write check passes;
     11. a large tenant (hundreds of environments and decisions) keeps the page small and the model fast.
    It exits with code 1 when anything is wrong. It runs in CI.

.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-SummaryBrief.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$script:Auth.TenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'
$script:Auth.User = 'jane.doe@contoso.example'
$script:RunDrift = $false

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

# ---- helpers
$bad = [ordered]@{
    Script = '<script>alert(1)</script>'
    Marks = 'A & B < C > D "quoted" ''single'''
    Control = "Line1`r`nLine2`t" + [char]1 + [char]0x0B + [char]0x1F + 'end'
    Emoji = 'Smile ' + [char]::ConvertFromUtf32(0x1F600) + ' done'
    Handler = '<img src=x onerror=alert(1)>'
    Long = ('LONGTEXT' * 800)
    Formula = '=cmd|'' /C calc''!A0'
    Link = 'https://evil.example/learn.microsoft.com'
}

function Get-SummarySection {
    param([string]$Html)
    $i = $Html.IndexOf("<section class='panel' id='summary'>")
    if ($i -lt 0) { return '' }
    $j = $Html.IndexOf("<section class='panel'", $i + 10)
    if ($j -lt 0) { $j = $Html.Length }
    return $Html.Substring($i, $j - $i)
}

function ConvertTo-PlainText {
    param([string]$Html)
    return [System.Net.WebUtility]::HtmlDecode(([regex]::Replace(([regex]::Replace($Html, '<[^>]*>', ' ')), '\s+', ' '))).Trim()
}

function Read-ZipPart {
    param([string]$Path)
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    $parts = [ordered]@{}
    try {
        foreach ($e in $zip.Entries) {
            $sr = New-Object System.IO.StreamReader($e.Open(), [System.Text.Encoding]::UTF8)
            try { $parts[$e.FullName] = $sr.ReadToEnd() } finally { $sr.Dispose() }
        }
    }
    finally { $zip.Dispose() }
    return $parts
}

# Every visible string of an Office file: the text between tags and the values of attributes.
function Get-VisibleText {
    param([string]$Path)
    $sb = New-Object System.Text.StringBuilder
    foreach ($kv in (Read-ZipPart $Path).GetEnumerator()) {
        if ($kv.Key -notmatch '\.(xml|rels)$') { continue }
        $x = [string]$kv.Value
        foreach ($m in [regex]::Matches($x, '\s[\w:.-]+="([^"]*)"')) { [void]$sb.Append([System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value)).Append("`n") }
        [void]$sb.Append([System.Net.WebUtility]::HtmlDecode(([regex]::Replace($x, '<[^>]*>', ' ')))).Append("`n")
    }
    return ([regex]::Replace($sb.ToString(), '[ \t]+', ' '))
}

# The text of one slide of the deck, with its speaker notes.
function Get-SlideText {
    param([hashtable]$Parts, [string]$Title)
    foreach ($n in @($Parts.Keys | Where-Object { $_ -match '^ppt/slides/slide(\d+)\.xml$' })) {
        $x = [string]$Parts[$n]
        $t = [regex]::Match($x, '(?s)<p:ph type="(?:title|ctrTitle)"/>.*?<a:t>(.*?)</a:t>').Groups[1].Value
        if ([System.Net.WebUtility]::HtmlDecode($t) -ne $Title) { continue }
        $num = [regex]::Match($n, '(\d+)\.xml$').Groups[1].Value
        $notes = [string]$Parts["ppt/notesSlides/notesSlide$num.xml"]
        $withBreaks = [regex]::Replace($x, '</a:p>', ' ')
        $slideText = [System.Net.WebUtility]::HtmlDecode(([regex]::Replace([regex]::Replace($withBreaks, '<[^>]*>', ' '), '\s+', ' ')))
        $notesText = [System.Net.WebUtility]::HtmlDecode(([regex]::Replace([regex]::Replace($notes, '<[^>]*>', ' '), '\s+', ' ')))
        return [pscustomobject]@{ Name = $n; Xml = $x; Text = $slideText; Notes = $notesText }
    }
    return $null
}

function New-TestEnv {
    param([string]$Id, [string]$Name, [string]$Type, [bool]$Managed)
    [pscustomobject]@{ Id = $Id; Name = $Name; Type = $Type; CreatedById = ''; CreatedAt = '2025-01-01'; Url = ''; DataverseId = ''; SecurityGroupId = ''; GroupId = ''; Group = ''; IsManaged = $Managed; Apps = 1; Flows = 1; Agents = 0; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates' }
}

function Reset-BriefState {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:OwnerLookupFailed = $false
    $script:Usage.Clear(); $script:AgentView = @(); $script:EnvMap = @{}; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @(); $script:Kpi.Clear()
    $script:CoverageRecords.Clear(); $script:CoverageGaps = @()
    $script:OfficeFiles = [ordered]@{}; $script:EmptyInventory = $false; $script:InventoryRefused = 0; $script:InventoryFailed = $false
    $script:RunOutcome = $null; $script:DriftModel = $null; $script:BriefFiles = @(); $script:PolicyModel = $null; $script:Executive = $null
    $script:Redaction.Active = $false
    $script:DeveloperEnvironmentDeadlineDefault = $null
}

# Findings with real check titles. -Worse adds two more failing controls (an earlier run of the same tenant), so the change since then is an improvement.
function Add-BriefFinding {
    param([switch]$Worse, [switch]$Decision, [switch]$Unverified)
    Add-Finding -Id '9.4' -Title 'Agents with no authentication' -Status Fail -Severity Critical -Value '2 agents: HR Bot (Jane Doe)' -Recommendation 'Require sign-in.'
    Add-Finding -Id '3.1' -Title 'Default environment hardening' -Status Fail -Severity Critical -Value 'Not managed' -Recommendation 'Enable Managed Environments on the default environment.'
    Add-Finding -Id '4.3' -Title 'Default group for new connectors: Business' -Status Warning -Severity High -Recommendation 'Move the default group to Non-business.' -Detail 'Contoso Prod uses the default group.'
    Add-Finding -Id '6.4' -Title 'Dataverse auditing' -Status Fail -Severity High -Value 'Off in Contoso Prod' -Recommendation 'Turn auditing on.'
    Add-Finding -Id '3.2' -Title 'Environment inventory' -Status Info -Value '4 environments'
    Add-Finding -Id '18.6' -Title 'Usage report' -Status Unavailable -Severity Medium -Detail 'HTTP 403: denied'
    if ($Unverified) { Add-Finding -Id '5.1' -Title 'Conditional Access' -Status Unavailable -Severity High -Detail 'HTTP 403: denied' }
    foreach ($t in 1, 2, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    if ($Worse) {
        Add-Finding -Id '2.4' -Title 'Environment creation' -Status Fail -Severity Critical -Value 'Everyone can create environments' -Recommendation 'Limit it to administrators.'
        Add-Finding -Id '4.1' -Title 'Tenant-level data policy exists' -Status Fail -Severity Critical -Value 'None' -Recommendation 'Create a tenant baseline policy.'
    }
    if ($Decision) {
        Add-Finding -Id '6.6' -Title 'IP firewall on managed production environments' -Status Info -Severity Medium -Value '0 of 4 managed production environments have the IP firewall on (Contoso Prod, owner Jane Doe)' -Recommendation 'Recommended: turn on the IP firewall for managed production environments. Each customer decides.'
        Add-Finding -Id '6.6' -Title 'IP address-based cookie binding on managed production environments' -Status Pass -Severity Medium -Value '4 of 4 managed production environments bind cookies to the sign-in IP address'
        Add-Finding -Id '6.6' -Title 'Content security policy enforced on production environments' -Status Unavailable -Severity Medium -Detail 'HTTP 403: denied'
        Add-Finding -Id '1.7' -Title 'Microsoft 365 agent catalog' -Status Info -Severity Low -Value '14 agent packages; 3 are available to everyone' -Recommendation 'Recommended: review the agents that are available to everyone in the tenant.'
        Add-Finding -Id '3.4' -Title 'Managed Environments coverage' -Status Info -Severity Medium -Value '3 of 4 environments are managed'
        Add-Finding -Id '7.6' -Title 'Solution checker enforcement on managed environments' -Status Warning -Severity Medium -Value 'Off' -Recommendation 'Recommended: enforce solution checker.'
        Add-Finding -Id '9.9' -Title 'A brand new optional setting' -Status Info -Severity Low -Value 'Off' -Recommendation 'Recommended: decide whether to turn it on.'
    }
}

function Add-BriefState {
    $script:EnvMap = @{
        e1 = (New-TestEnv 'e1' 'Contoso Prod' 'Production' $true); e2 = (New-TestEnv 'e2' 'Dev One' 'Developer' $false)
        e3 = (New-TestEnv 'e3' 'Dev Two' 'Developer' $true); e4 = (New-TestEnv 'e4' 'Teams Hub' 'Teams' $false)
    }
    $k = $script:Kpi
    $k['Environments'] = 4; $k['Managed environments %'] = 50; $k['Environments in a group %'] = 0; $k['Rule-set types configured'] = 0; $k['Data policies'] = 1
    $k['Agents'] = 40; $k['Agents (published)'] = 30; $k['Agents (not published)'] = 10
    $k['Unauthenticated agents'] = 6; $k['Unauthenticated agents (published)'] = 3
    $k['Agents shared with entire tenant'] = 2; $k['Agents shared with entire tenant (published)'] = 1
    $k['Agents using maker credentials'] = 4; $k['Agents using maker credentials (by agent ID)'] = 4
    $k['Orphaned assets'] = 2; $k['Apps'] = 168; $k['Flows'] = 249
    $k['Apps in managed environments'] = 62; $k['Unused apps (Advisor, 60d)'] = 288; $k['Unused apps (distinct, Advisor 60d)'] = 41
    $k['Highest Dataverse capacity use %'] = 124.4
    $k['Highest capacity use: type'] = 'Database'; $k['Highest capacity use: used'] = 124.4; $k['Highest capacity use: total'] = 100
    $k['Highest capacity use: unit'] = 'GB'; $k['Highest capacity use: over entitlement'] = 24.4
}

function Write-TestReport {
    param([string]$Dir, [string[]]$Formats = @('All'), [datetime]$Started = [datetime]'2026-12-04T15:00:00')
    $script:Format = $Formats
    $script:OfficeFiles = [ordered]@{}
    return (Write-Report -Dir $Dir -Started $Started)
}

# What the report shows for the verdict and the trust note: the model, read after the report was written (the run outcome and the executive model are those of that run).
function Get-ModelOfLastRun {
    return [pscustomobject]@{ Overall = (Get-OverallStats); Exec = $script:Executive; Actions = @(Get-ActionList); Drift = $script:DriftModel; Diff = $null; Dates = $null; Decisions = $null; Started = [datetime]'2026-12-04T15:00:00' }
}

function Read-CsvFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    return @(Import-Csv -LiteralPath $Path -Encoding UTF8)
}

$root = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-brief-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$BaselinePath = ''
$ExceptionsPath = 'exceptions.csv'
$script:HandoffEnabled = $false
try {
    # ---- 1: the verdict sentence and the trust note
    $overallRated = [pscustomobject]@{ Rated = $true; Scored = 40; Provisional = $false; Unverified = 0; UnverifiedAll = 0; EmptyInventory = $false }
    function New-VerdictModel {
        param([string]$Level, [int]$Urgent, [int]$High, [int]$Fixes, [int]$QuickUrgent = 0, [int]$QuickHigh = 0, $Overall = $overallRated)
        $hot = New-Object System.Collections.ArrayList
        for ($i = 0; $i -lt $QuickUrgent; $i++) { [void]$hot.Add([pscustomobject]@{ Severity = 'Critical'; Effort = 'Quick win' }) }
        for ($i = 0; $i -lt $QuickHigh; $i++) { [void]$hot.Add([pscustomobject]@{ Severity = 'High'; Effort = 'Quick win' }) }
        [pscustomobject]@{ Overall = $Overall; Exec = [pscustomobject]@{ Fix = [pscustomobject]@{ Level = $Level; Urgent = $Urgent; High = $High; Fixes = $Fixes; Verify = 0 }; Hot = $hot.ToArray() } }
    }
    $script:RunOutcome = $null
    $cases = @(
        @{ M = (New-VerdictModel 'Critical' 1 0 1 1 0); T = 'Critical risk: 1 urgent fix cannot wait, and it is a quick win.'; L = 'critical' }
        @{ M = (New-VerdictModel 'Critical' 3 2 9 3 0); T = 'Critical risk: 3 urgent fixes cannot wait, and all of them are quick wins.'; L = 'critical' }
        @{ M = (New-VerdictModel 'Critical' 4 0 5 1 0); T = 'Critical risk: 4 urgent fixes cannot wait, 1 of them is a quick win.'; L = 'critical' }
        @{ M = (New-VerdictModel 'Critical' 13 6 40 3 1); T = 'Critical risk: 13 urgent fixes cannot wait, 3 of them are quick wins.'; L = 'critical' }
        @{ M = (New-VerdictModel 'Critical' 5 0 5); T = 'Critical risk: 5 urgent fixes cannot wait.'; L = 'critical' }
        @{ M = (New-VerdictModel 'High' 0 1 4 0 1); T = 'High risk: 1 fix to finish within 60 days, and it is a quick win.'; L = 'high' }
        @{ M = (New-VerdictModel 'High' 1 3 6 2 0); T = 'High risk: 4 fixes to finish within 60 days, 2 of them are quick wins.'; L = 'high' }
        @{ M = (New-VerdictModel 'Moderate' 0 0 1); T = 'Moderate risk: 1 fix to work through within 90 days, none of them urgent.'; L = 'moderate' }
        @{ M = (New-VerdictModel 'Moderate' 0 0 7); T = 'Moderate risk: 7 fixes to work through within 90 days, none of them urgent.'; L = 'moderate' }
        @{ M = (New-VerdictModel 'Low' 0 0 0); T = 'Low risk: the automated checks found no open gap.'; L = 'low' }
        @{ M = (New-VerdictModel 'Low' 0 0 1); T = 'Low risk: no urgent or high-risk fix is open, and 1 lower-priority fix remains.'; L = 'low' }
        @{ M = (New-VerdictModel 'Low' 0 0 3); T = 'Low risk: no urgent or high-risk fix is open, and 3 lower-priority fixes remain.'; L = 'low' }
    )
    foreach ($c in $cases) {
        $v = Get-VerdictSentence $c.M
        Assert-That ($v.Text -ceq $c.T -and $v.Rated -and $v.Level -eq $c.L) "The verdict should read '$($c.T)' (got '$($v.Text)', level $($v.Level))."
    }
    $unrated = [pscustomobject]@{ Overall = [pscustomobject]@{ Rated = $false; Scored = 4; Provisional = $false; Unverified = 0; UnverifiedAll = 0; EmptyInventory = $false }; Exec = [pscustomobject]@{ Fix = [pscustomobject]@{ Level = 'Unrated'; Urgent = 0; High = 0; Fixes = 0; Verify = 0 }; Hot = @() } }
    $v = Get-VerdictSentence $unrated
    Assert-That ($v.Text -ceq 'Not rated: only 4 automated checks returned a result (at least 10 are needed), so no risk level is given.' -and -not $v.Rated -and $v.Level -eq 'none') "A tenant with too few checks should be Not rated with the reason (got '$($v.Text)')."
    $v1 = Get-VerdictSentence ([pscustomobject]@{ Overall = [pscustomobject]@{ Rated = $false; Scored = 1; EmptyInventory = $false }; Exec = $unrated.Exec })
    Assert-That ($v1.Text -match 'only 1 automated check returned') "The reason should use the singular for one check (got '$($v1.Text)')."
    $okModel = New-VerdictModel 'Critical' 2 0 2 1 0
    $script:RunOutcome = [pscustomobject]@{ Class = 'OK'; Reasons = @() }
    Assert-That ($null -eq (Get-RunTrustNote $okModel.Overall)) 'An OK run should have no trust note.'
    $script:RunOutcome = [pscustomobject]@{ Class = 'NOT RELIABLE'; Reasons = @('the inventory was empty, so most checks had nothing to look at') }
    $v = Get-VerdictSentence $okModel
    $tn = Get-RunTrustNote $okModel.Overall
    Assert-That ($v.Text -ceq 'Not rated: the inventory was empty, so most checks had nothing to look at.' -and -not $v.Rated) "A NOT RELIABLE run should be Not rated with its reason (got '$($v.Text)')."
    Assert-That ($tn.Class -eq 'NOT RELIABLE' -and $tn.Label -eq 'Not reliable.' -and $tn.Text -match 'score is for reference only') 'A NOT RELIABLE run should say the score is for reference only.'
    $script:RunOutcome = [pscustomobject]@{ Class = 'FAILED'; Reasons = @('9 of 10 calls got no answer: check your internet connection') }
    $v = Get-VerdictSentence $okModel
    $tn = Get-RunTrustNote $okModel.Overall
    Assert-That ($v.Text -match '^Not rated: 9 of 10 calls' -and -not $v.Rated -and $tn.Label -eq 'Failed.' -and $tn.Text -match 'nothing was read') "A FAILED run should be Not rated and say nothing was read (got '$($v.Text)')."
    $script:RunOutcome = [pscustomobject]@{ Class = 'INCOMPLETE'; Reasons = @('2 Critical or High checks could not be verified') }
    $incomplete = New-VerdictModel 'Critical' 2 0 2 1 0 ([pscustomobject]@{ Rated = $true; Scored = 40; Provisional = $false; Unverified = 2; UnverifiedAll = 2; EmptyInventory = $false })
    $v = Get-VerdictSentence $incomplete
    $tn = Get-RunTrustNote $incomplete.Overall
    Assert-That ($v.Rated -and $v.Text -match '^Critical risk: 2 urgent fixes') "An INCOMPLETE run should keep the verdict (a lower bound), got '$($v.Text)'."
    Assert-That ($tn.Class -eq 'INCOMPLETE' -and $tn.Label -eq 'Incomplete.' -and $tn.Text -match '^2 Critical or High checks could not be verified\.' -and $tn.Text -match 'real risk could be higher') "An INCOMPLETE run should explain itself in the trust note (got '$($tn.Text)')."
    $script:RunOutcome = $null
    $fallback = Get-RunTrustNote ([pscustomobject]@{ Rated = $true; Scored = 40; Provisional = $true; Unverified = 0; UnverifiedAll = 20; EmptyInventory = $false })
    Assert-That ($fallback.Class -eq 'INCOMPLETE' -and $fallback.Text -match '^20 of 60 checks could not be verified\.') 'Without a run outcome the trust note should fall back to what the rating says.'
    $fallback = Get-RunTrustNote ([pscustomobject]@{ Rated = $true; Scored = 40; Provisional = $true; Unverified = 0; UnverifiedAll = 0; EmptyInventory = $true })
    Assert-That ($fallback.Class -eq 'NOT RELIABLE' -and $fallback.Text -match 'inventory was empty') 'An empty inventory should be named in the trust note.'

    # ---- 2: the dates that matter
    Reset-BriefState
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    Add-BriefState
    $started = [datetime]'2026-12-04T15:00:00'
    $dates = @(Get-ImportantDateRow -Started $started)
    $again = @(Get-ImportantDateRow -Started $started)
    Assert-That (($dates | ConvertTo-Json -Depth 3 -Compress) -ceq ($again | ConvertTo-Json -Depth 3 -Compress)) 'The dates should be the same every time for the same run date (counted from the run date, not the clock).'
    Assert-That ($dates.Count -eq 7) "There should be the seven dated Microsoft changes when no risk is accepted (got $($dates.Count))."
    $expect = @{
        '2026-11-15' = 'Passed'; '2026-12-01' = 'Passed'; '2026-12-15' = 'Upcoming'; '2027-01-15' = 'Upcoming'; '2027-09-15' = 'Later'; '2027-10-30' = 'Later'
    }
    foreach ($r in $dates) {
        $days = [int]($r.Date - $started.Date).TotalDays
        Assert-That ($r.Days -eq $days) "The days from the run date for $($r.DateText) should be $days (got $($r.Days))."
        Assert-That ($expect[$r.DateText] -eq $r.State) "The state of $($r.DateText) should be $($expect[$r.DateText]) on $($started.ToString('yyyy-MM-dd')) (got $($r.State))."
        Assert-That ($r.Source -match '^https://learn\.microsoft\.com/en-us/power-platform/' -and (Test-OfficeLinkUrl $r.Source)) "Each Microsoft date should name its Microsoft Learn page ($($r.DateText): '$($r.Source)')."
        Assert-That ($r.Verified -match '^\d{4}-\d{2}-\d{2}$' -and $r.Event -and $r.Hits -and $r.Kind -eq 'Microsoft') "Each Microsoft date should say when it was checked and what it hits ($($r.DateText))."
    }
    $dev = @($dates | Where-Object { $_.Date -eq [datetime]'2026-12-15' })[0]
    Assert-That ($dev.InYourTenant -ceq '1 of your 4 environments is an unmanaged developer environment.') "The suspension date should count your unmanaged developer environments (got '$($dev.InYourTenant)')."
    Assert-That ($dev.When -eq 'in 11 days' -and (@($dates | Where-Object { $_.Date -eq [datetime]'2026-12-01' })[0].When) -eq '3 days ago') "Days should be said in words (got '$($dev.When)')."
    $teams = @($dates | Where-Object { $_.Date -eq [datetime]'2027-09-15' })[0]
    Assert-That ($teams.InYourTenant -ceq '1 of your 4 environments is a Dataverse for Teams environment.') "The Teams dates should count your Dataverse for Teams environments (got '$($teams.InYourTenant)')."
    $later = @(Get-ImportantDateRow -Started ([datetime]'2027-06-20'))
    Assert-That (@($later | Where-Object { $_.State -eq 'Past' }).Count -eq 5 -and @($later | Where-Object { $_.State -eq 'Upcoming' }).Count -eq 2) 'Dates that are long past should be marked Past and left off the page.'
    Assert-That (@(Get-ImportantDateRow -Started $null).Count -eq 0) 'Without a run date no date is listed.'
    $script:EnvMap = @{}
    $unread = @(Get-ImportantDateRow -Started $started)
    Assert-That (@($unread | Where-Object { $_.InYourTenant -match '^we could not tell, because the environment inventory was not read' }).Count -eq 6) 'When the inventory was not read the dates should say so instead of counting zero.'
    Assert-That (@($unread | Where-Object { $_.InYourTenant -match '^None of the environments' }).Count -eq 0) 'An unread inventory must never be reported as none of your environments.'
    $script:EnvMap = @{ e1 = (New-TestEnv 'e1' 'Contoso Prod' 'Production' $true) }
    Assert-That (@(Get-ImportantDateRow -Started $started | Where-Object { $_.InYourTenant -match '^None of the environments we read is' }).Count -eq 6) 'When no environment is hit the dates should say none of the environments we read is.'
    $savedDeadline = $DeveloperEnvironmentDeadline
    $DeveloperEnvironmentDeadline = [datetime]'2027-02-10'
    try {
        $moved = @(Get-ImportantDateRow -Started $started | Where-Object { $_.Kind -eq 'Microsoft' -and $_.Note })
        Assert-That ($moved.Count -eq 2 -and $moved[0].DateText -eq '2027-01-15' -and $moved[1].DateText -eq '2027-02-10' -and $moved[1].Note -match 'Date set with -DeveloperEnvironmentDeadline') '-DeveloperEnvironmentDeadline should move the suspension date and say so.'
    }
    finally { $DeveloperEnvironmentDeadline = $savedDeadline }
    $script:ExceptionsLoaded = $true
    $script:ExceptionRows = @(
        [pscustomobject]@{ Row = 2; Id = '4.3'; Title = ''; State = 'Active'; Applied = 1; Expires = [datetime]'2027-01-20' }
        [pscustomobject]@{ Row = 3; Id = '6.4'; Title = ''; State = 'Expired'; Applied = 0; Expires = [datetime]'2026-12-01' }
        [pscustomobject]@{ Row = 4; Id = '9.1'; Title = ''; State = 'Invalid'; Applied = 0; Expires = $null }
    )
    $withRisk = @(Get-ImportantDateRow -Started $started | Where-Object { $_.Kind -eq 'Accepted risk' })
    Assert-That ($withRisk.Count -eq 2 -and $withRisk[0].DateText -eq '2026-12-01' -and $withRisk[0].State -eq 'Passed' -and $withRisk[1].DateText -eq '2027-01-20' -and $withRisk[1].State -eq 'Upcoming') 'The expiry of each accepted risk should be a dated row (an invalid row has no date).'
    Assert-That ($withRisk[1].Event -match 'check 4\.3 expires' -and $withRisk[1].Hits -match '1 finding accepted' -and -not $withRisk[1].Source) 'An accepted risk should name its check and no Microsoft Learn page.'
    Assert-That ($withRisk[0].Event -match 'expired\. Its finding is open again') 'An expired accepted risk should say its finding is open again.'
    Reset-BriefState

    # ---- 3: the decisions
    Add-BriefFinding -Decision
    $before = ($script:Findings | ConvertTo-Json -Depth 4 -Compress)
    $scoreBefore = (Get-OverallStats).Score
    $actionsBefore = @(Get-ActionList).Count
    $decisions = @(Get-DecisionRow)
    $sort = @($decisions | ForEach-Object { $_.State })
    Assert-That ($decisions.Count -eq 6) "There should be six decisions (got $($decisions.Count): $(($decisions | ForEach-Object { $_.Decision }) -join ' | '))."
    Assert-That (($sort -join ',') -ceq 'Not adopted,To review,To review,Not read,Adopted,Adopted') "Decisions should be sorted Not adopted, To review, Not read, Adopted (got $($sort -join ','))."
    $byId = @{}
    foreach ($d in $decisions) { $byId[($d.CheckId + '|' + $d.Finding)] = $d }
    Assert-That ($byId['6.6|IP firewall on managed production environments'].State -eq 'Not adopted') 'An optional setting that asks for a Recommended action is Not adopted.'
    Assert-That ($byId['6.6|IP address-based cookie binding on managed production environments'].State -eq 'Adopted') 'A passing optional setting is Adopted.'
    Assert-That ($byId['6.6|Content security policy enforced on production environments'].State -eq 'Not read') 'A setting that could not be read is Not read, never Not adopted.'
    Assert-That ($byId['1.7|Microsoft 365 agent catalog'].State -eq 'To review') 'A periodic look is To review.'
    Assert-That ($byId['3.4|Managed Environments coverage'].State -eq 'Adopted') 'An Info result with no recommendation is Adopted only where the catalog says so.'
    Assert-That ($byId['9.9|A brand new optional setting'].State -eq 'To review' -and $byId['9.9|A brand new optional setting'].Decision -eq 'A brand new optional setting') 'An optional finding that is not in the catalog should still be listed, as To review.'
    Assert-That (@($decisions | Where-Object { $_.Finding -match 'Solution checker enforcement' }).Count -eq 0) 'A gap (Warning or Fail) is not a decision: the fix lists already carry it.'
    Assert-That ($decisions[0].Owner -and $decisions[0].Effort -and $decisions[0].Key) 'Each decision should carry the suggested owner, the effort and the finding it reads.'
    Assert-That ((($script:Findings | ConvertTo-Json -Depth 4 -Compress) -ceq $before) -and (Get-OverallStats).Score -eq $scoreBefore -and @(Get-ActionList).Count -eq $actionsBefore) 'The decisions are information: they must not change a finding, the score or the fix lists.'
    $catalogIds = @($DecisionCatalog | ForEach-Object { $_.Id + '|' + $_.Title })
    Assert-That (@($catalogIds | Select-Object -Unique).Count -eq $catalogIds.Count -and $DecisionCatalog.Count -ge 30) 'The decision catalog should have about 35 distinct decisions.'
    Assert-That (@($DecisionCatalog | Where-Object { -not $_.Decision -or $_.Decision.Length -gt 130 }).Count -eq 0) 'Every decision should be a short sentence.'
    Reset-BriefState

    # ---- 4: the key numbers and the dictionary
    Add-BriefState
    $k = $script:Kpi
    $k['Agents (published)'] = 40; $k['Unauthenticated agents (published)'] = 8
    Assert-That ((Get-KpiClass 'Unauthenticated agents (published)' 8) -eq 'bad') '8 of 40 agents without sign-in should need action (20 percent).'
    $k['Agents (published)'] = 5000; $k['Unauthenticated agents (published)'] = 1
    Assert-That ((Get-KpiClass 'Unauthenticated agents (published)' 1) -eq 'warn') '1 of 5,000 agents without sign-in should be a watch item, not red.'
    Assert-That ((Get-KpiClass 'Unauthenticated agents (published)' 0) -eq 'good') 'Zero should be fine.'
    $k.Remove('Agents (published)')
    Assert-That ((Get-KpiClass 'Unauthenticated agents (published)' 3) -eq 'warn') 'When the group size is unknown a number can only be a watch item.'
    Assert-That ((Get-KpiClass 'Managed environments %' 10) -eq 'neutral' -and (Get-KpiGoodDirection 'Managed environments %') -eq '') 'Managed Environments is a choice: it carries no state and no good direction.'
    Assert-That ((Get-KpiClass 'Environments in a group %' 0) -eq 'neutral' -and (Get-KpiGoodDirection 'Environments in a group %') -eq 'up') 'Environments in a group carries no state but keeps its direction for the trend.'
    Add-BriefState
    $row = Get-KpiRow -Name 'Highest Dataverse capacity use %'
    Assert-That ($row.Basis -ceq 'Database: 124.4 of 100 GB used; 24.4 GB over the entitlement' -and $row.State -eq 'Needs action' -and $row.Value -eq '124.4%') "The capacity number should name its type and show used and total (got '$($row.Basis)')."
    $k.Remove('Highest capacity use: total')
    Assert-That ((Get-KpiRow -Name 'Highest Dataverse capacity use %').Basis -eq '') 'A capacity basis with a part that was not read should be left out, not printed half.'
    Add-BriefState
    Assert-That ((Get-KpiRow -Name 'Unused apps (distinct, Advisor 60d)').Basis -ceq 'of 62 apps in managed environments (Advisor)') 'Unused apps should be out of the apps in managed environments, not out of all apps.'
    $k['Unused apps (distinct, Advisor 60d)'] = 143
    Assert-That ((Get-KpiRow -Name 'Unused apps (distinct, Advisor 60d)').Basis -match '^more than the 62 the inventory counts') 'A number larger than the total it is out of should say the sources disagree instead of showing an impossible pair.'
    $k['Environments in a group %'] = 31
    Assert-That ((Get-KpiRow -Name 'Environments in a group %').Basis -ceq 'of 4 environments') 'A percentage is not compared with the total it is a share of.'
    Assert-That ((Get-KpiRow -Name 'Unused apps (Advisor, 60d)').Basis -match 'rows, not apps') 'The row count of Advisor should say it counts rows.'
    $k['Hostile key'] = 'x'
    $groups = @(Get-KpiLedgerGroup -Pages @{})
    $titles = @($groups | ForEach-Object { $_.Title })
    Assert-That (($titles -join ',') -ceq 'Estate,Exposure,Capacity and usage,Other') "The ledger should list Estate, Exposure, Capacity and usage, then Other (got $($titles -join ','))."
    $labels = @($groups | ForEach-Object { @($_.Rows) | ForEach-Object { $_.Label } })
    Assert-That ($labels -contains 'Hostile key' -and $labels -notcontains 'Capacity type with the highest use') 'A number that no page describes is listed under Other, and a number that only completes another one is not listed on its own.'
    $infoLabels = @($KpiInfo.Values | ForEach-Object { $_.Label })
    Assert-That (@($infoLabels | Select-Object -Unique).Count -eq $infoLabels.Count) 'Every number should have its own label.'
    foreach ($ruleKey in $KpiRules.Keys) { Assert-That ($KpiInfo.ContainsKey($ruleKey)) "The number '$ruleKey' has a state rule, so the dictionary should describe it." }
    foreach ($key in $KpiInfo.Keys) { Assert-That ($KpiInfo[$key].Support -or $KpiInfo[$key].Definition) "The number '$key' should have a definition." }
    $dictionary = @(Get-KpiDictionaryRow)
    Assert-That ($dictionary.Count -eq @($KpiInfo.Values | Where-Object { -not $_.Support }).Count -and @($dictionary | Where-Object { -not $_.Counts -or -not $_.Rule }).Count -eq 0) 'The dictionary should hold every number that is shown, each with what it counts and its state rule.'
    Assert-That ((Get-KpiRuleText 'Managed environments %') -match 'optional' -and (Get-KpiRuleText 'Orphaned assets') -match 'Needs action from 5 percent') 'The state rule should be said in words.'
    $glossaryTerms = @($Glossary | ForEach-Object { $_.Term })
    Assert-That (@($glossaryTerms | Select-Object -Unique).Count -eq $glossaryTerms.Count -and $Glossary.Count -ge 40) "The glossary should have about 40 distinct terms (got $($Glossary.Count))."
    foreach ($g in $Glossary) { Assert-That ($g.Meaning -and $g.Meaning.Length -le 300 -and $g.Meaning -notmatch '[<>]' -and $g.Term -notmatch '[<>]') "The glossary entry '$($g.Term)' should be one short plain line." }
    foreach ($need in 'Maturity', 'Severity', 'Not verified', 'Accepted risk', 'Managed Environments', 'Managed solution', 'Environment group', 'Data policy (DLP)', 'Advanced connector policy (ACP)', 'Maker credentials', 'Orphaned', 'Quarantined', 'Advisor', 'Tenant pool', 'PIM', 'MCP', 'Harness', 'Cowork', 'Spending policy') {
        Assert-That ($glossaryTerms -contains $need) "The glossary should define '$need'."
    }
    Reset-BriefState

    # ---- 5: the doors and the change since the last run
    $all = @{ summary = $true; starthere = $true; roadmap = $true; scorecard = $true; findings = $true; manual = $true; appendix = $true; 'brief-dates' = $true; 'brief-decisions' = $true; 'brief-numbers' = $true; changes = $true; accepted = $true; environments = $true; agents = $true; policies = $true; usage = $true; estate = $true; people = $true; spend = $true }
    $doors = @(Get-BriefDoor $all)
    Assert-That ($doors.Count -eq 7 -and @($doors | Where-Object { $_.More }).Count -eq 2 -and (@($doors | Where-Object { $_.More } | ForEach-Object { $_.Id }) -join ',') -eq 'servicedesk,architect') 'There should be five doors and two more behind the More disclosure.'
    foreach ($d in $doors) { Assert-That ($d.Question -match '\?$' -and @($d.Links).Count -ge 1 -and @($d.Links).Count -le 5) "The door '$($d.Title)' should name its question and have one to five links." }
    $partial = @{ summary = $true; starthere = $true; roadmap = $true; findings = $true; scorecard = $true; 'brief-dates' = $true; 'brief-numbers' = $true; appendix = $true }
    $doors = @(Get-BriefDoor $partial)
    $links = @($doors | ForEach-Object { @($_.Links) | ForEach-Object { $_.Href.TrimStart('#') } })
    Assert-That (@($links | Where-Object { -not $partial[$_] }).Count -eq 0) 'A door should link only to pages that exist in this run.'
    Assert-That (@($doors | Where-Object { $_.Id -eq 'cost' }).Count -eq 1 -and (@($doors | Where-Object { $_.Id -eq 'cost' })[0].Links.Count -ge 1)) 'A door keeps the links that exist.'
    Assert-That (@(Get-BriefDoor @{}).Count -eq 0) 'With no page at all there is no door.'

    $o60 = [pscustomobject]@{ Score = 60 }
    $m1 = [pscustomobject]@{ Overall = $o60; Drift = [pscustomobject]@{ Used = 2; Previous = [pscustomobject]@{ Score = 52; When = [datetime]'2026-11-04T15:00:00' } }; Diff = $null }
    $d1 = Get-BriefDelta $m1
    Assert-That ($d1.Kind -eq 'delta' -and $d1.Points -eq 8 -and $d1.Text -match '^\+8 points since 2026-11-0[34]$') "Earlier runs should give the change in points (got '$($d1.Text)')."
    $m1.Drift.Previous.Score = 59
    Assert-That ((Get-BriefDelta $m1).Text -match '^\+1 point since') 'One point is singular.'
    $m1.Drift.Previous.Score = 60
    Assert-That ((Get-BriefDelta $m1).Text -match '^No change since') 'No change should say so.'
    $m1.Drift.Previous.Score = 71
    Assert-That ((Get-BriefDelta $m1).Text -match '^-11 points since' -and (Get-BriefDelta $m1).Points -eq -11) 'A worse score should show a minus.'
    $m2 = [pscustomobject]@{ Overall = $o60; Drift = $null; Diff = [pscustomobject]@{ BeforeScore = 50; When = '2026-10-01 10:00' } }
    Assert-That ((Get-BriefDelta $m2).Text -ceq '+10 points since 2026-10-01') 'The baseline (-BaselinePath) should give the change when there is no earlier run.'
    $m3 = [pscustomobject]@{ Overall = [pscustomobject]@{ Score = $null }; Drift = [pscustomobject]@{ Used = 1; Previous = [pscustomobject]@{ Score = 52; When = [datetime]'2026-11-04' } }; Diff = $null }
    Assert-That ((Get-BriefDelta $m3).Kind -eq 'none') 'Without a score there is no change to show.'
    $m4 = [pscustomobject]@{ Overall = $o60; Drift = $null; Diff = $null }
    $script:RunDrift = $false
    Assert-That ((Get-BriefDelta $m4).Kind -eq 'off' -and (Get-BriefDelta $m4).Text -match '-SkipDrift') 'With -SkipDrift the change should say it is not tracked.'
    $script:RunDrift = $true; $script:DriftModel = $null
    Assert-That ((Get-BriefDelta $m4).Kind -eq 'failed') 'A drift model that could not be built should say so.'
    $script:DriftModel = [pscustomobject]@{ Used = 0 }
    Assert-That ((Get-BriefDelta $m4).Kind -eq 'first' -and (Get-BriefDelta $m4).Text -match '^First run for this tenant') 'The first run should say so.'
    $script:RunDrift = $false; $script:DriftModel = $null

    # ---- 6: a normal run, with an earlier run of the same tenant (the drift model), in all three formats
    $driftRoot = Join-Path $root 'drift'
    New-Item -ItemType Directory -Force -Path $driftRoot | Out-Null
    Reset-BriefState
    Add-BriefState; Add-BriefFinding -Worse
    $earlier = Join-Path $driftRoot 'PPCS-Review-20261104-150000'
    [void](Write-TestReport -Dir $earlier -Formats @('Html') -Started ([datetime]'2026-11-04T15:00:00'))
    Reset-BriefState
    Add-BriefState; Add-BriefFinding -Decision
    $script:ExceptionsLoaded = $true
    $script:ExceptionRows = @([pscustomobject]@{ Row = 2; Id = '4.3'; Title = ''; State = 'Active'; Applied = 1; Findings = '4.3 Default group'; Was = 'Warning'; Severity = 'High'; Reason = 'Business decision'; Owner = 'Jane Doe'; ApprovedBy = 'John Roe'; Approved = $null; Reviewed = $null; Expires = [datetime]'2027-01-20'; DaysToExpiry = 47; Notes = @() })
    $script:RunDrift = $true
    $dir = Join-Path $driftRoot 'PPCS-Review-20261204-150000'
    try { $htmlPath = Write-TestReport -Dir $dir -Formats @('All') } finally { $script:RunDrift = $false }
    $model = Get-ModelOfLastRun
    $model.Drift = $script:DriftModel
    $verdict = Get-VerdictSentence $model
    $html = [System.IO.File]::ReadAllText($htmlPath)
    $sum = Get-SummarySection $html
    $plain = ConvertTo-PlainText $sum
    Assert-That ($sum.Length -gt 0 -and ([regex]::Matches($html, "<section class='panel' id='summary'>").Count -eq 1)) 'The Summary should keep its page id.'
    Assert-That ($verdict.Rated -and $verdict.Text -match '^Critical risk: 2 urgent fixes cannot wait') "The test run should be Critical with two urgent fixes (got '$($verdict.Text)')."
    Assert-That ($plain.Contains($verdict.Text)) "The Summary should open with the verdict sentence '$($verdict.Text)'."
    Assert-That (([regex]::Matches($sum, '<h2>')).Count -eq 1 -and $sum -match '<h2>Summary</h2>') 'The Summary should have one heading.'
    $markers = @("class='vband'", "class='cols3'", '<h3>Start with your question</h3>', "id='brief-dates'", "id='brief-decisions'", "id='brief-numbers'", "id='brief-working'", "id='brief-notseen'", "id='brief-scope'")
    $pos = @($markers | ForEach-Object { $sum.IndexOf($_) })
    $ordered = (@($pos | Where-Object { $_ -lt 0 }).Count -eq 0)
    for ($i = 1; $i -lt $pos.Count; $i++) { if ($pos[$i] -le $pos[$i - 1]) { $ordered = $false } }
    Assert-That $ordered "The Summary should answer first: verdict, three columns, doors, dates, decisions, numbers, folds (positions $($pos -join ', '))."
    Assert-That ($sum -match "<div class='band' role='img' aria-label='Maturity \d+ percent, [^']*Bands: At risk below 40") 'The maturity should be a banded scale with an accessible name.'
    $ov = Get-OverallStats
    Assert-That ($sum -match "aria-label='Maturity $($ov.Score) percent, $($ov.Band.Name)") "The scale should show the model score $($ov.Score)."
    Assert-That ($plain -match 'Overall risk' -and $plain -match 'Maturity' -and $plain -match 'Share of tested controls fully met \(partly met counts half\); not a compliance score') 'The two instruments should be named: Overall risk and Maturity.'
    Assert-That ($sum -match "<span class='chip dchip dc-(up|down|flat)'>[^<]*[+-]?\d+ points? since 2026-11-0[34]</span>") 'With an earlier run the maturity should show the change as a chip.'
    Assert-That ($plain -match 'How are we doing' -and $plain -match 'What do I do' -and $plain -match 'Who does it') 'The three columns should have their headings.'
    Assert-That ($sum -match "<ol class='fixlist'>" -and ([regex]::Matches($sum, "<li><span class='n'>\d+</span>")).Count -le 5) 'What do I do should list at most five fixes.'
    Assert-That ($sum -match "<ul class='legend-line' aria-label='What the status words mean'>" -and $sum -match "<ul class='legend'>" -and $sum -notmatch "class='tiles'" -and $sum -notmatch "class='ring'") 'The Summary should keep the status key and the per-status counts, and the old tiles and ring are gone.'
    Assert-That ($sum -notmatch '<script|onclick=|onerror=|onload=') 'The Summary should work without JavaScript and hold no script or handler.'
    Assert-That ($sum -match 'Dates that matter' -and ([regex]::Matches($sum, "<li class='(upcoming|passed)'>")).Count -eq 6) 'The dates strip should show the next 180 days and the last 30 (six rows on 4 Dec 2026: three coming, three passed, with the accepted risk).'
    Assert-That ($sum.IndexOf("<li class='upcoming'>") -ge 0 -and $sum.IndexOf("<li class='upcoming'>") -lt $sum.IndexOf("<li class='passed'>") -and $sum.LastIndexOf("<li class='upcoming'>") -lt $sum.IndexOf("<li class='passed'>")) 'What is coming should be listed before what already took effect.'
    Assert-That ($sum -match "<a href='https://learn\.microsoft\.com/en-us/power-platform/important-changes-coming#[a-z-]+' target='_blank' rel='noopener noreferrer'>Microsoft Learn" -and $plain -match 'Checked 2026-12-\d\d') 'Each Microsoft date should link to Microsoft Learn and say when it was checked.'
    Assert-That ($plain -match 'In your tenant: 1 of your 4 environments is an unmanaged developer environment') 'The dates should count your own environments.'
    Assert-That ($plain -match 'The accepted risk for check 4\.3 expires' -and $plain -match 'Your exceptions file') 'The expiry of an accepted risk should be a dated row.'
    Assert-That ($sum -match "<h3 id='brief-decisions'>Decisions for you</h3>" -and $sum -match "id='decisions-register'" -and $plain -match 'Optional choices that each customer makes: 2 adopted, 1 not adopted, 2 to review, 1 not read') "The decisions should say where the tenant stands (got: $([regex]::Match($plain, 'Optional choices[^.]*').Value))."
    Assert-That ($sum -match "<span class='stx s-Info'>Not adopted</span>" -and $sum -match "<span class='stx s-Pass'>Adopted</span>" -and $sum -match "<span class='stx s-Unavailable'>Not read</span>" -and $sum -match "<span class='stx s-Manual'>To review</span>") 'Each decision state should be a word with its glyph.'
    $numbers = $sum.Substring($sum.IndexOf("id='brief-numbers'"))
    $headline = $numbers.Substring(0, $numbers.IndexOf('<summary>All numbers</summary>'))
    Assert-That (([regex]::Matches($headline, "<div class='lgrow'>")).Count -eq 6 -and $headline -match 'Estate' -and $headline -match 'Exposure' -and $headline -match 'Capacity and usage') 'The key numbers should be six headline numbers in three groups.'
    Assert-That ($plain -match 'Database: 124\.4 of 100 GB used; 24\.4 GB over the entitlement') 'The capacity number should name its type and show used and total.'
    Assert-That ($plain -match 'of 62 apps in managed environments \(Advisor\)' -and $plain -notmatch 'Apps not used in 60 days 41 of 168') 'Unused apps should be out of the apps Advisor can judge, never of all apps.'
    Assert-That ($plain -match 'Published agents that need no sign-in 3 of 30 published agents' -and $plain -match 'Needs action') 'Counts should be by published agents with their state word.'
    Assert-That ($plain -match 'Managed environments 50% of 3 environments that can be managed \(Dataverse for Teams is not counted\) No rule') 'Managed Environments should carry no state.'
    $allNumbers = $numbers.Substring($numbers.IndexOf('<summary>All numbers</summary>'))
    Assert-That ($allNumbers -match 'Orphaned|no active owner' -and $allNumbers -match 'Flows' -and $allNumbers -match 'Agents never published') 'All numbers should hold every number of the run.'
    Assert-That ($sum -match "<details class='fold' id='brief-working'><summary>What is working" -and $sum -match "<details class='fold' id='brief-notseen'><summary>What we could not see" -and $sum -match "<details class='fold' id='brief-scope'><summary>Scope and confidence") 'What is working, what we could not see and Scope and confidence should be folded.'
    Assert-That ($sum -match "<div class='mbar nr' title='Not read'></div><b>not read</b>" -or $sum -match "class='mbar'><i style='width:\d+%'></i></div><b>\d+ / \d+</b>") 'A meter over nothing should say not read.'
    # every in-page link on the Summary points at an element of the page
    $ids = @([regex]::Matches($html, "\sid='([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    $missing = @([regex]::Matches($sum, "href='#([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Where-Object { $ids -notcontains $_ } | Select-Object -Unique)
    Assert-That ($missing.Count -eq 0) "Every in-page link of the Summary should point at an element (missing: $($missing -join ', '))."
    # the Appendix
    Assert-That ($html -match "<h3 id='terms'>Terms and numbers</h3>" -and $html -match "id='kpi-dictionary'" -and $html -match "id='glossary'") 'The Appendix should hold Terms and numbers.'
    $appendix = $html.Substring($html.IndexOf("<section class='panel' id='appendix'>"))
    Assert-That ($appendix -match 'Managed Environments' -and $appendix -match 'Name in run-summary\.json' -and $appendix -match "<th>important-dates\.csv</th>" -and $appendix -match "<th>decisions\.csv</th>") 'The Appendix should list the new files and define the terms.'
    Assert-That ($appendix -match "<ul class='legend-line'") 'The Appendix should keep the status legend.'
    # the executive overview
    $exec = [System.IO.File]::ReadAllText((Join-Path $dir 'executive-overview.html'))
    Assert-That ((ConvertTo-PlainText $exec).Contains($verdict.Text)) 'The executive overview should show the same verdict sentence.'
    # the files
    $dateRows = Read-CsvFile (Join-Path $dir 'important-dates.csv')
    $decisionRows = Read-CsvFile (Join-Path $dir 'decisions.csv')
    Assert-That ((Get-Content -LiteralPath (Join-Path $dir 'important-dates.csv') -TotalCount 1) -ceq '"Date","State","DaysFromRun","Event","Affects","InYourTenant","Kind","Source","VerifiedOn","Note"') 'important-dates.csv should have its columns.'
    Assert-That ((Get-Content -LiteralPath (Join-Path $dir 'decisions.csv') -TotalCount 1) -ceq '"Decision","WhereWeStand","SuggestedOwner","Effort","CheckId","Finding","WhatWeFound"') 'decisions.csv should have its columns.'
    Assert-That ($dateRows.Count -eq 8 -and $decisionRows.Count -eq 6) "The files should hold every date (8 with the accepted risk) and every decision (6): got $($dateRows.Count) and $($decisionRows.Count)."
    Assert-That (@($dateRows | Where-Object { $_.Kind -eq 'Microsoft' -and $_.Source -notmatch '^https://learn\.microsoft\.com/' }).Count -eq 0 -and @($dateRows | Where-Object { $_.State -eq 'Later' }).Count -eq 2) 'important-dates.csv should hold the later dates too, each with its Microsoft Learn page.'
    Assert-That (($decisionRows | ForEach-Object { $_.WhereWeStand } | Select-Object -First 1) -eq 'Not adopted') 'decisions.csv should list what is not adopted first.'
    $summaryJson = Get-Content -LiteralPath (Join-Path $dir 'run-summary.json') -Raw | ConvertFrom-Json
    Assert-That (@($summaryJson.ReportFiles) -contains 'important-dates.csv' -and @($summaryJson.ReportFiles) -contains 'decisions.csv' -and $summaryJson.Outcome.Class -eq 'OK') 'run-summary.json should list the two new files and the outcome.'
    foreach ($old in 'Unauthenticated agents', 'Agents', 'Agents shared with entire tenant', 'Agents using maker credentials', 'Orphaned assets', 'Unused apps (Advisor, 60d)', 'Highest Dataverse capacity use %', 'Managed environments %') {
        Assert-That ($null -ne $summaryJson.Kpis.PSObject.Properties[$old]) "run-summary.json should keep the KPI '$old' (the change since earlier runs matches by name)."
    }
    Assert-That ($null -ne $summaryJson.Kpis.PSObject.Properties['Unauthenticated agents (published)'] -and $null -ne $summaryJson.Kpis.PSObject.Properties['Highest capacity use: type']) 'New numbers are added beside the old ones.'
    foreach ($f in $script:Limitations) { Assert-That ($f.Area -notin @('Summary', 'Word report', 'PowerPoint deck')) "No limitation about the Summary, the Word report or the deck should be recorded ($($f.Area): $($f.Text))." }

    # Word
    $docText = Get-VisibleText (Join-Path $dir 'report.docx')
    $docParts = Read-ZipPart (Join-Path $dir 'report.docx')
    $docXml = [string]$docParts['word/document.xml']
    Assert-That ($docText.Contains($verdict.Text)) 'The Word report should show the same verdict sentence.'
    Assert-That ($docText -match 'Maturity change: [+-]?\d+ points? since 2026-11-0[34]\.') 'The Word report should show the change since the last run.'
    Assert-That ($docXml -match '<w:pStyle w:val="Heading1"/></w:pPr><w:bookmarkStart[^>]*/><w:r><w:t xml:space="preserve">Dates that matter<' -and $docXml -match '<w:pStyle w:val="Heading1"/></w:pPr><w:bookmarkStart[^>]*/><w:r><w:t xml:space="preserve">Decisions for you<') 'The Word report should have a Dates that matter and a Decisions for you section.'
    $h1 = @([regex]::Matches($docXml, '<w:pStyle w:val="Heading1"/></w:pPr><w:bookmarkStart[^>]*/><w:r><w:t xml:space="preserve">([^<]*)<') | ForEach-Object { $_.Groups[1].Value })
    Assert-That ($h1.IndexOf('Executive summary') -ge 0 -and $h1.IndexOf('Dates that matter') -eq ($h1.IndexOf('Executive summary') + 1) -and $h1.IndexOf('Decisions for you') -eq ($h1.IndexOf('Executive summary') + 2)) "The two sections should follow the summary (sections: $($h1 -join ', '))."
    foreach ($need in 'Existing unmanaged developer environments are suspended', 'Suspended unmanaged developer environments are deleted', 'In your tenant: 1 of your 4 environments is an unmanaged developer environment', 'The accepted risk for check 4.3 expires', 'IP firewall for managed production environments', 'Not adopted', 'Where we stand', 'Key numbers', 'Database: 124.4 of 100 GB used; 24.4 GB over the entitlement', 'Terms and numbers', 'Managed Environments') {
        Assert-That ($docText.Contains($need)) "The Word report should say '$need'."
    }
    $docRels = [string]$docParts['word/_rels/document.xml.rels']
    $learnTargets = @([regex]::Matches($docRels, 'Target="(https://learn\.microsoft\.com/en-us/power-platform/important-changes-coming#[^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    Assert-That ($learnTargets.Count -ge 2) "The dates in the Word report should link to Microsoft Learn (found $($learnTargets.Count))."
    Assert-That (@([regex]::Matches($docRels, 'Target="(https://[^"]+)"') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups[1].Value) } | Where-Object { -not (Test-OfficeLinkUrl $_) }).Count -eq 0 -and $docRels -notmatch 'Target="http:') 'The Word report should link only to Microsoft Learn (and the related tool).'
    $docSummaryText = $docText.Substring($docText.IndexOf('How we are doing, what to do first and who does it'))
    $stop = @('Tenant configuration drift', 'Start here: the highest-value checks') | ForEach-Object { $docSummaryText.IndexOf($_) } | Where-Object { $_ -gt 0 } | Sort-Object | Select-Object -First 1
    $docSummaryText = $docSummaryText.Substring(0, $stop)
    $plurals = @([regex]::Matches($docSummaryText, '\w+\((s|es)\)|Provisional\.') | ForEach-Object { $_.Value })
    Assert-That ($plurals.Count -eq 0) "The Word summary should work out its plurals instead of writing (s) (found: $($plurals -join ', '))."

    # deck
    $deckParts = Read-ZipPart (Join-Path $dir 'report.pptx')
    $deckSummary = Get-SlideText $deckParts 'Executive summary'
    $deckDates = Get-SlideText $deckParts 'Dates that matter'
    $deckDecisions = Get-SlideText $deckParts 'Decisions for you'
    Assert-That ($null -ne $deckSummary -and $null -ne $deckDates -and $null -ne $deckDecisions) 'The deck should have the Executive summary, Dates that matter and Decisions for you slides.'
    if ($null -ne $deckSummary -and $null -ne $deckDates -and $null -ne $deckDecisions) {
        Assert-That ($deckSummary.Text.Contains($verdict.Text) -and $deckSummary.Notes.Contains($verdict.Text)) 'The deck summary should show the same verdict sentence on the slide and in the speaker notes.'
        Assert-That ($deckSummary.Text -match 'Change: [+-]?\d+ points? since 2026-11-0[34]' -and $deckSummary.Text -match "$($ov.Score)%\s+$($ov.Band.Name)") 'The deck summary should show the score, the band and the change.'
        Assert-That ($deckDates.Text -match 'existing unmanaged developer environments are suspended' -and $deckDates.Text -match 'Microsoft Learn' -and $deckDates.Notes -match 'nearest one is 15 December 2026') 'The dates slide should name the dates, link to Microsoft Learn and have speaker notes.'
        Assert-That ($deckDecisions.Text -match 'Not adopted' -and $deckDecisions.Text -match 'IP firewall' -and $deckDecisions.Text -match '2 adopted, 1 not adopted, 2 to review, 1 not read' -and $deckDecisions.Notes.Length -gt 100) 'The decisions slide should show where the tenant stands and have speaker notes.'
        Assert-That ($deckDates.Xml -match 'hlinkClick' -and [string]$deckParts[('ppt/slides/_rels/' + [System.IO.Path]::GetFileName($deckDates.Name) + '.rels')] -match 'Target="https://learn\.microsoft\.com/') 'The dates slide should hold real Microsoft Learn hyperlinks.'
        Assert-That ($deckDates.Xml -notmatch '<a:rPr[^>]*sz="(?:[1-9]\d{0,2})"' -and $deckDecisions.Xml -notmatch '<a:rPr[^>]*sz="(?:[1-9]\d{0,2})"') 'The new slides should use at least 10 pt text.'
        Assert-That ((Get-VisibleText (Join-Path $dir 'report.pptx')) -match 'Dates that matter' -and ($deckParts['ppt/slides/slide2.xml'] -match 'Dates that matter') -and ($deckParts['ppt/slides/slide2.xml'] -match 'Decisions for you')) 'The agenda should list the two new slides.'
    }

    # ---- 7: -SkipDrift, a first run and a baseline
    Reset-BriefState
    Add-BriefState; Add-BriefFinding -Decision
    $script:RunDrift = $false
    $dirNoDrift = Join-Path $root 'nodrift'
    $html = [System.IO.File]::ReadAllText((Write-TestReport -Dir $dirNoDrift -Formats @('Html')))
    $sum = Get-SummarySection $html
    Assert-That ($sum -match "<p class='small vdelta'>Change since the last run is not tracked \(-SkipDrift\)\.</p>" -and $sum -notmatch 'dchip') 'With -SkipDrift the Summary should say the change is not tracked.'
    Assert-That ((Test-Path -LiteralPath (Join-Path $dirNoDrift 'important-dates.csv')) -and (Test-Path -LiteralPath (Join-Path $dirNoDrift 'decisions.csv')) -and -not (Test-Path -LiteralPath (Join-Path $dirNoDrift 'report.docx')) -and -not (Test-Path -LiteralPath (Join-Path $dirNoDrift 'report.pptx'))) '-Format Html should write the two CSV files and no Office file.'
    $dirDocx = Join-Path $root 'docx-only'
    $none = Write-TestReport -Dir $dirDocx -Formats @('Docx')
    Assert-That ($null -eq $none -and -not (Test-Path -LiteralPath (Join-Path $dirDocx 'report.html')) -and (Test-Path -LiteralPath (Join-Path $dirDocx 'report.docx')) -and (Test-Path -LiteralPath (Join-Path $dirDocx 'important-dates.csv')) -and (Test-Path -LiteralPath (Join-Path $dirDocx 'decisions.csv'))) '-Format Docx should still write the two CSV files and no HTML.'
    $docxOnly = Get-VisibleText (Join-Path $dirDocx 'report.docx')
    Assert-That ($docxOnly -match 'Dates that matter' -and $docxOnly -match 'Decisions for you' -and $docxOnly -match 'important-dates\.csv') 'A Word-only run should still hold the dates and the decisions and name the CSV files.'
    $sumJson = Get-Content -LiteralPath (Join-Path $dirDocx 'run-summary.json') -Raw | ConvertFrom-Json
    Assert-That (@($sumJson.ReportFiles) -contains 'important-dates.csv' -and @($sumJson.ReportFiles) -contains 'decisions.csv' -and @($sumJson.ReportFiles) -notcontains 'report.html') 'run-summary.json should list the CSV files whatever the format.'
    $script:RunDrift = $true
    try { $html = [System.IO.File]::ReadAllText((Write-TestReport -Dir (Join-Path $root 'first\PPCS-Review-20261204-150000') -Formats @('Html'))) } finally { $script:RunDrift = $false }
    $sum = Get-SummarySection $html
    Assert-That ($sum -match 'First run for this tenant: keep this folder next to the next run to track change\.' -and $sum -notmatch 'dchip') 'A first run should say how to track change.'

    # ---- 8: not rated, not reliable, incomplete and empty
    $variants = @(
        @{ Name = 'notrated'; Setup = { Add-Finding -Id '9.4' -Title 'Agents with no authentication' -Status Fail -Severity Critical -Value '2 agents' -Recommendation 'Require sign-in.'; foreach ($t in 1..3) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass } }; Class = 'INCOMPLETE'; Verdict = '^Not rated: only 4 automated checks returned a result'; Note = 'Incomplete\.' }
        @{ Name = 'notreliable'; Setup = { Add-BriefFinding -Decision; $script:EmptyInventory = $true }; Class = 'NOT RELIABLE'; Verdict = '^Not rated: the inventory was empty, so most checks had nothing to look at\.$'; Note = 'Not reliable\.' }
        @{ Name = 'incomplete'; Setup = { Add-BriefFinding -Decision -Unverified; Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Unit 'environment' -Scanned 10 -Total 60 -Cap 10 -Parameter 'MaxDataverseEnvironments' 6>$null }; Class = 'INCOMPLETE'; Verdict = '^Critical risk: 2 urgent fixes cannot wait'; Note = 'Incomplete\.' }
        @{ Name = 'empty'; Setup = { }; Class = 'INCOMPLETE'; Verdict = '^Not rated: only 0 automated checks returned a result'; Note = 'Incomplete\.' }
    )
    foreach ($v in $variants) {
        Reset-BriefState
        Add-BriefState
        & $v.Setup
        if ($v.Name -eq 'empty') { $script:Kpi.Clear(); $script:EnvMap = @{} }
        $dir = Join-Path $root $v.Name
        $htmlPath = Write-TestReport -Dir $dir -Formats @('All')
        $label = $v.Name
        $outcome = (Get-Content -LiteralPath (Join-Path $dir 'run-summary.json') -Raw | ConvertFrom-Json -AsHashtable).Outcome
        Assert-That ($outcome.Class -eq $v.Class) "$label`: the run outcome should be $($v.Class) (got $($outcome.Class): $(@($outcome.Reasons) -join '; '))."
        $model = Get-ModelOfLastRun
        $verdict = Get-VerdictSentence $model
        $trust = Get-RunTrustNote $model.Overall
        Assert-That ($verdict.Text -match $v.Verdict) "$label`: the verdict should match $($v.Verdict) (got '$($verdict.Text)')."
        Assert-That ($null -ne $trust -and $trust.Label -match $v.Note) "$label`: the trust note should say $($v.Note)."
        $html = [System.IO.File]::ReadAllText($htmlPath)
        $sum = Get-SummarySection $html
        $plain = ConvertTo-PlainText $sum
        Assert-That ($plain.Contains($verdict.Text)) "$label`: the Summary should show the verdict sentence."
        Assert-That ($sum -match "<div class='callout k-warn' role='note'><b class='ct'>$([regex]::Escape($trust.Label))</b>") "$label`: the Summary should show the trust note."
        Assert-That ($plain -notmatch 'Provisional:') "$label`: the old Provisional wording should be gone."
        $execPlain = ConvertTo-PlainText ([System.IO.File]::ReadAllText((Join-Path $dir 'executive-overview.html')))
        Assert-That ($execPlain.Contains($verdict.Text) -and $execPlain -match [regex]::Escape($trust.Label + ' ' + $trust.Text.Substring(0, [Math]::Min(30, $trust.Text.Length)))) "$label`: the executive overview should show the same verdict and trust note."
        $docText = Get-VisibleText (Join-Path $dir 'report.docx')
        Assert-That ($docText.Contains($verdict.Text) -and $docText.Contains($trust.Label)) "$label`: the Word report should show the verdict and the trust note."
        $deckParts = Read-ZipPart (Join-Path $dir 'report.pptx')
        $deckSummary = Get-SlideText $deckParts 'Executive summary'
        Assert-That ($null -ne $deckSummary -and $deckSummary.Text.Contains($verdict.Text) -and $deckSummary.Text.Contains($trust.Label)) "$label`: the deck should show the verdict and the trust note."
        Assert-That ($docText -notmatch 'Provisional\.' -and $deckSummary.Text -notmatch 'Provisional\.') "$label`: the old Provisional note should be gone from the Word report and the deck."
        foreach ($f in 'report.html', 'executive-overview.html', 'report.docx', 'report.pptx', 'findings.csv', 'findings.json', 'run-summary.json', 'important-dates.csv') { Assert-That (Test-Path -LiteralPath (Join-Path $dir $f)) "$label`: $f should still be written." }
        if (-not $verdict.Rated) {
            Assert-That ($sum -notmatch "aria-label='Maturity \d+ percent" -and $sum -match "class='band none'" -and $plain -match 'Not rated') "$label`: a run that is not rated should show no maturity percent."
            Assert-That ($deckSummary.Text -match 'not rated' -and $docText -match 'Overall maturity: not rated|n/a') "$label`: the Word report and the deck should say not rated."
        }
        if ($v.Name -eq 'notreliable') {
            Assert-That ($plain -match 'For reference only: \d+%' -and $deckSummary.Text -match 'For reference only: \d+%' -and $docText -match 'for reference only: \d+%') "$label`: the score of a run that cannot be relied on should be marked for reference only."
        }
        if ($v.Name -eq 'incomplete') {
            Assert-That ($sum -match "aria-label='Maturity \d+ percent" -and $plain -match 'The real risk could be higher until those checks are verified') "$label`: an incomplete run keeps its score and says the real risk could be higher."
            $at = $sum.IndexOf("<div class='note covnote'")
            Assert-That ($at -gt $sum.IndexOf("class='vband'") -and $at -lt $sum.IndexOf("<ul class='legend-line'") -and $plain -match 'Dataverse checks covered 10 of 60 environments') "$label`: the scan limit notice should follow the verdict, not come before it."
            Assert-That ($docText -match 'Coverage\. Dataverse checks covered 10 of 60 environments' -and $deckSummary.Text -match 'Coverage\. Dataverse checks covered 10 of 60 environments') "$label`: the Word report and the deck should carry the scan limit notice."
        }
        if ($v.Name -eq 'empty') {
            Assert-That ($plain -match 'No optional decision was evaluated in this run' -and $plain -match 'No governance number was counted in this run' -and -not (Test-Path -LiteralPath (Join-Path $dir 'decisions.csv'))) "$label`: an empty tenant should say what is missing instead of drawing empty tables."
            Assert-That ($plain -match 'we could not tell, because the environment inventory was not read' -and (Get-VisibleText (Join-Path $dir 'report.docx')) -match 'No optional decision was evaluated') "$label`: the dates should say the inventory was not read."
            Assert-That ((Get-SlideText (Read-ZipPart (Join-Path $dir 'report.pptx')) 'Decisions for you').Text -match 'No optional decision was evaluated') "$label`: the deck should say no decision was evaluated."
        }
    }
    $script:RunOutcome = [pscustomobject]@{ Class = 'FAILED'; Reasons = @('9 of 10 calls got no answer') }
    Reset-BriefState
    Add-BriefState; Add-BriefFinding
    $script:RunOutcome = $null
    Assert-That ((Get-RunTrustNote (Get-OverallStats)) -eq $null) 'A normal run has no trust note.'

    # ---- 9: hostile text stays inert in all three formats and the CSV files
    Reset-BriefState
    Add-BriefState; Add-BriefFinding -Decision
    $i = 0
    foreach ($key in $bad.Keys) {
        $i++
        $val = [string]$bad[$key]
        Add-Finding -Id "9.$(10 + $i)" -Title "Hostile decision $key $val" -Status Info -Severity Low -Value $val -Detail $val -Recommendation "Recommended: $val"
    }
    $script:Kpi[[string]$bad['Marks']] = [string]$bad['Script']
    $script:Kpi[[string]$bad['Handler']] = [string]$bad['Marks']
    $script:ExceptionsLoaded = $true
    $script:ExceptionRows = @([pscustomobject]@{ Row = 2; Id = '4.3'; Title = ''; State = 'Active'; Applied = 1; Findings = ''; Was = 'Warning'; Severity = 'High'; Reason = [string]$bad['Script']; Owner = [string]$bad['Marks']; ApprovedBy = ''; Approved = $null; Reviewed = $null; Expires = [datetime]'2027-01-20'; DaysToExpiry = 47; Notes = @() })
    $dir = Join-Path $root 'hostile'
    $htmlPath = Write-TestReport -Dir $dir -Formats @('All')
    $html = [System.IO.File]::ReadAllText($htmlPath)
    $sum = Get-SummarySection $html
    Assert-That ($sum -notmatch '<script>alert|<img[\s>]|<[^>]+\sonerror=' -and $sum -match '&lt;script&gt;alert\(1\)&lt;/script&gt;') 'Markup from the tenant should be encoded on the Summary.'
    Assert-That ($sum -match '&lt;img src=x onerror=alert\(1\)&gt;' -and $sum -notmatch 'LONGTEXT(LONGTEXT){300}') 'A tag with a handler should be shown as text and a very long value should be cut.'
    Assert-That ($sum -match 'A &amp; B &lt; C &gt; D &quot;quoted&quot; &#39;single&#39;') 'Quotes, ampersands and angle brackets should be encoded.'
    Assert-That (([regex]::Matches($html, '<script')).Count -eq 2 -and $html -match '<meta http-equiv=.Content-Security-Policy') 'The page should keep its two inline scripts and its Content-Security-Policy.'
    Assert-That ($html -notmatch "href='https://evil\.example" -and $html -notmatch 'href=.javascript:') 'No address from the tenant should become a link.'
    foreach ($name in 'important-dates.csv', 'decisions.csv') {
        $raw = [System.IO.File]::ReadAllText((Join-Path $dir $name))
        $bare = @(Import-Csv -LiteralPath (Join-Path $dir $name) -Encoding UTF8 | ForEach-Object { $_.PSObject.Properties | ForEach-Object { [string]$_.Value } })
        Assert-That (@($bare | Where-Object { $_ -match '^[=+\-@]' -and $_ -notmatch '^-?\d+(\.\d+)?$' }).Count -eq 0) "$name`: no cell may start a formula."
        Assert-That ($raw -notmatch 'LONGTEXT(LONGTEXT){300}' -or $name -eq 'important-dates.csv') "$name`: a very long value should be cut."
    }
    $dec = Read-CsvFile (Join-Path $dir 'decisions.csv')
    Assert-That (@($dec | Where-Object { $_.Decision -like "'=cmd*" -or $_.Decision -like "Hostile decision Formula '=*" -or $_.WhatWeFound -like "'=cmd*" }).Count -ge 1 -or @($dec | Where-Object { $_.WhatWeFound -match "^'=cmd" }).Count -ge 1) 'A decision whose text starts with = should be written with the apostrophe prefix.'
    $docParts = Read-ZipPart (Join-Path $dir 'report.docx')
    $deckParts = Read-ZipPart (Join-Path $dir 'report.pptx')
    foreach ($kind in @(@('Word', $docParts), @('deck', $deckParts))) {
        $allXml = ($kind[1].GetEnumerator() | ForEach-Object { [string]$_.Value }) -join "`n"
        Assert-That ($allXml -notmatch '<script|</script|<img src=x') "The $($kind[0]) should hold no markup from the tenant."
        Assert-That ($allXml -match '&lt;script&gt;alert\(1\)&lt;/script&gt;' -and $allXml -match 'onerror=alert\(1\)&gt;') "The $($kind[0]) should show the escaped text."
        Assert-That ($allXml -notmatch 'LONGTEXT(LONGTEXT){300}') "The $($kind[0]) should cut a very long value."
        Assert-That ($allXml -notmatch '(?i)Target="(javascript|file|data|http):' -and $allXml -notmatch '(?i)Target="https://[^"]*evil') "The $($kind[0]) should link to no address from the tenant."
    }
    Assert-That (-not (Select-String -InputObject ((Get-VisibleText (Join-Path $dir 'report.docx'))) -Pattern '[\u0000-\u0008\u000B\u000C\u000E-\u001F]' -Quiet)) 'Control characters from the tenant should be removed from the Word report.'

    # ---- 10: -Redact
    Reset-BriefState
    Add-BriefState; Add-BriefFinding -Decision
    $script:OwnerNames['11111111-2222-3333-4444-555555555555'] = 'Jane Doe'
    $script:ExceptionsLoaded = $true
    $script:ExceptionRows = @([pscustomobject]@{ Row = 2; Id = '4.3'; Title = ''; State = 'Active'; Applied = 1; Findings = '4.3 Default group'; Was = 'Warning'; Severity = 'High'; Reason = 'Business decision'; Owner = 'Jane Doe'; ApprovedBy = 'John Roe'; Approved = $null; Reviewed = $null; Expires = [datetime]'2027-01-20'; DaysToExpiry = 47; Notes = @() })
    $script:Redaction.Active = $true
    try {
        $dir = Join-Path $root 'redacted'
        $htmlPath = Write-TestReport -Dir $dir -Formats @('All')
        $files = @(Get-ChildItem -LiteralPath $dir -File -Recurse | Where-Object { $_.Extension -in '.csv', '.json', '.html' })
        $text = (($files | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n") + "`n" + (Get-VisibleText (Join-Path $dir 'report.docx')) + "`n" + (Get-VisibleText (Join-Path $dir 'report.pptx'))
        foreach ($needle in 'Contoso Prod', 'Jane Doe', 'jane.doe@contoso.example', '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35', 'John Roe', 'Dev One', 'Teams Hub') {
            Assert-That ($text -notmatch [regex]::Escape($needle)) "Redacted: '$needle' should not appear in the Summary, the CSV files, the Word report or the deck."
        }
        $sum = Get-SummarySection ([System.IO.File]::ReadAllText($htmlPath))
        Assert-That ($sum.Length -gt 0 -and (ConvertTo-PlainText $sum) -match 'Decisions for you') 'The redacted Summary should still be written.'
        Assert-That ((Read-CsvFile (Join-Path $dir 'decisions.csv')).Count -eq 6 -and (Read-CsvFile (Join-Path $dir 'important-dates.csv')).Count -eq 8) 'The redacted files should hold the same rows.'
        $check = Test-RedactionOutput -Dir $dir
        Assert-That ($check.Count -eq 0) "The post-write check should find nothing in the redacted folder (found $($check.Count) in $(@($check.Survivors | ForEach-Object { $_.File }) -join ', '))."
    }
    finally { $script:Redaction.Active = $false }

    # ---- 11: a large tenant
    Reset-BriefState
    Add-BriefFinding
    foreach ($n in 1..300) { $script:EnvMap["big$n"] = New-TestEnv "big$n" "Environment $n" $(@('Production', 'Developer', 'Sandbox', 'Teams')[$n % 4]) ($n % 3 -eq 0) }
    foreach ($n in 1..120) { Add-Finding -Id "$(1 + ($n % 18)).$(30 + $n)" -Title "Optional setting number $n" -Status Info -Severity Low -Value "Value $n" -Recommendation "Recommended: decide about setting $n." }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $bigDates = @(Get-ImportantDateRow -Started $started)
    $bigDecisions = @(Get-DecisionRow)
    $modelSeconds = $sw.Elapsed.TotalSeconds
    Assert-That ($bigDecisions.Count -eq 120 -and @($bigDecisions | Where-Object { $_.State -eq 'To review' }).Count -eq 120) 'Every optional finding that asks for a Recommended action should be listed.'
    Assert-That ($bigDates[2].InYourTenant -match '^75 of your 300 environments are unmanaged developer environments\.$' -or $bigDates[0].InYourTenant -match 'of your 300 environments') 'The dates should count a large tenant.'
    Assert-That ($modelSeconds -lt 5) "The dates and decisions of a large tenant should take seconds (took $([math]::Round($modelSeconds, 1)) s)."
    $sw.Restart()
    $htmlPath = Write-TestReport -Dir (Join-Path $root 'large') -Formats @('Html')
    $sum = Get-SummarySection ([System.IO.File]::ReadAllText($htmlPath))
    Assert-That ($sum.Length -lt 250KB -and $sum -match "data-more='120'" -and $sum -match 'Show all 120 decisions') "The Summary of a large tenant should stay small and offer to show all decisions (size $([int]($sum.Length / 1KB)) KB)."
    Assert-That ($sw.Elapsed.TotalSeconds -lt 120) "A large tenant should take well under two minutes (took $([int]$sw.Elapsed.TotalSeconds) s)."
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force } }

"Ran $checks checks."
if ($failures.Count) {
    $failures | Select-Object -First 60 | ForEach-Object { Write-Warning $_ }
    if ($failures.Count -gt 60) { Write-Warning "$($failures.Count - 60) more failure(s) not shown." }
    exit 1
}
'The Summary leads with the verdict, dates and decisions, and the Word report and the deck say the same, as expected.'
exit 0
