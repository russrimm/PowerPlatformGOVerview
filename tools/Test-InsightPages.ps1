#requires -Version 7.0
<#
.SYNOPSIS
    Checks the Scorecard ledger, the executive overview, the drift report and the reflow rules of report.html.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), writes reports from made-up findings and checks that:
      1. the Scorecard is one ranked list: a row for each of the 18 areas, lowest score first and an area with no score last, each with its score, its place on the shared
         0 to 100 scale, the number of Fail, Warning, Pass, Not verified and Info checks (and Accepted when there are any), the biggest open gap and the suggested owner; every
         number matches the findings, every area with checks links to its findings and every gap links to its finding;
      2. the sort control (score, name, area order) is written for JavaScript only, its script sorts by the numbers written in each row, and the rows read in rank order
         without it;
      3. the executive overview and the drift report are documents: a title block with the run date, a map of the three documents, the verdict band of the Summary, one inline script under the
         Content-Security-Policy, and every number they showed before; the executive overview shows the dates and decisions strips of the Summary, lists up to ten fixes and says how many more there
         are, and is marked for the one-page print layout when it has six fixes or fewer; the drift report opens with its own verdict sentence and a ledger of its seven numbers;
      4. every document carries the design tokens, draws no side stripe wider than 1px, sets no text under 13 px on screen and no repeating gradient, and the executive overview and
         the drift report have print rules of their own (@page margins, a layout scoped to each page, a cap on the rows of a long table and a line that says how many print);
      5. the findings filters, the Manual checks page and the Appendix legend tables reflow at 320 px (wrapping rules and a scroll wrapper for the legend tables), a
         score-less area is a solid bar that says Not scored, and nothing a tenant controls is written unencoded in any of the three documents.
    It exits with code 1 when anything is wrong. It runs in CI and needs PowerShell 7 (Node.js is used, when installed, to run the sort script against made-up rows).

.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-InsightPages.ps1

.EXAMPLE
    .\tools\Test-InsightPages.ps1 -KeepReportPath C:\Temp\insight
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$script:Auth.TenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'
$script:Auth.User = 'jane.doe@contoso.example'
$script:RunDrift = $false
$CustomerName = 'Contoso Energy'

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
$evil = [ordered]@{
    Script = '<script>window.__pwn=1</script>'
    Marks = 'A & B < C > D "quoted" ''single'''
    Handler = '<img src=x onerror=alert(1)>'
}

function ConvertTo-PlainText {
    param([string]$Html)
    return [System.Net.WebUtility]::HtmlDecode(([regex]::Replace(([regex]::Replace($Html, '<[^>]*>', ' ')), '\s+', ' '))).Trim()
}

function New-TestEnv {
    param([string]$Id, [string]$Name, [string]$Type, [bool]$Managed)
    [pscustomobject]@{ Id = $Id; Name = $Name; Type = $Type; CreatedById = ''; CreatedAt = '2025-01-01'; Url = ''; DataverseId = ''; SecurityGroupId = ''; GroupId = ''; Group = ''; IsManaged = $Managed; Apps = 1; Flows = 1; Agents = 0; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates' }
}

function Reset-InsightState {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:OwnerLookupFailed = $false
    $script:Usage.Clear(); $script:AgentView = @(); $script:EnvMap = @{}; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @(); $script:Kpi.Clear()
    $script:CoverageRecords.Clear(); $script:CoverageGaps = @()
    $script:OfficeFiles = [ordered]@{}; $script:EmptyInventory = $false; $script:InventoryRefused = 0; $script:InventoryFailed = $false
    $script:RunOutcome = $null; $script:DriftModel = $null; $script:BriefFiles = @(); $script:PolicyModel = $null; $script:Executive = $null
    $script:Redaction.Active = $false
    $script:DeveloperEnvironmentDeadlineDefault = $null
}

function Add-InsightState {
    $script:EnvMap = @{
        e1 = (New-TestEnv 'e1' 'Contoso Prod' 'Production' $true); e2 = (New-TestEnv 'e2' 'Dev One' 'Developer' $false)
        e3 = (New-TestEnv 'e3' 'Dev Two' 'Developer' $true); e4 = (New-TestEnv 'e4' 'Teams Hub' 'Teams' $false)
    }
    $k = $script:Kpi
    $k['Environments'] = 4; $k['Managed environments %'] = 50; $k['Agents'] = 40; $k['Agents (published)'] = 30; $k['Unauthenticated agents'] = 6; $k['Unauthenticated agents (published)'] = 3
    $k['Apps'] = 168; $k['Flows'] = 249; $k['Orphaned assets'] = 2
}

# Findings with real check titles. -Better makes two of the failing controls (9.4 and 6.4) pass, which is what a later run of the same tenant looks like after a fix, -Extra adds that many more
# high-risk fixes to the four a run has (at most seven), -Decision adds the optional choices of the decisions list, -Hostile puts hostile text into the titles of the three biggest gaps, and -Churn
# adds that many controls whose result stays the same while their value changes between two runs (ChurnValue tells the runs apart): the drift report lists them as Value changed.
function Add-InsightFinding {
    param([switch]$Better, [ValidateRange(0, 7)][int]$Extra = 0, [switch]$Decision, [switch]$Hostile, [int]$Churn = 0, [string]$ChurnValue = 'before')
    $t94 = if ($Hostile) { $evil.Script } else { 'Agents with no authentication' }
    $t31 = if ($Hostile) { $evil.Marks } else { 'Default environment hardening' }
    $t43 = if ($Hostile) { $evil.Handler } else { 'Default group for new connectors: Business' }
    $flipped = if ($Better) { 'Pass' } else { 'Fail' }
    Add-Finding -Id '9.4' -Title $t94 -Status $flipped -Severity Critical -Value '2 agents: HR Bot (Jane Doe)' -Recommendation 'Require sign-in.'
    Add-Finding -Id '3.1' -Title $t31 -Status Fail -Severity Critical -Value 'Not managed' -Recommendation 'Enable Managed Environments on the default environment.'
    Add-Finding -Id '4.3' -Title $t43 -Status Warning -Severity High -Recommendation 'Move the default group to Non-business.' -Detail 'Contoso Prod uses the default group.'
    Add-Finding -Id '6.4' -Title 'Dataverse auditing' -Status $flipped -Severity High -Value 'Off in Contoso Prod' -Recommendation 'Turn auditing on.'
    Add-Finding -Id '3.2' -Title 'Environment inventory' -Status Info -Value '4 environments'
    Add-Finding -Id '18.6' -Title 'Usage report' -Status Unavailable -Severity Medium -Detail 'HTTP 403: denied'
    foreach ($t in 1, 2, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    foreach ($t in @(10, 11, 12, 13, 14, 15, 16 | Select-Object -First $Extra)) { Add-Finding -Id "$t.2" -Title "Area $t second check" -Status Fail -Severity High -Value 'Off' -Recommendation 'Turn it on.' }
    if ($Churn -gt 0) { foreach ($i in 1..$Churn) { Add-Finding -Id "13.$($i + 10)" -Title "Setting $i of the pipeline" -Status Pass -Severity Low -Value "Value $ChurnValue $i" } }
    if ($Decision) {
        Add-Finding -Id '6.6' -Title 'IP firewall on managed production environments' -Status Info -Severity Medium -Value '0 of 4 managed production environments have the IP firewall on (Contoso Prod, owner Jane Doe)' -Recommendation 'Recommended: turn on the IP firewall for managed production environments. Each customer decides.'
        Add-Finding -Id '6.6' -Title 'IP address-based cookie binding on managed production environments' -Status Pass -Severity Medium -Value '4 of 4 managed production environments bind cookies to the sign-in IP address'
        Add-Finding -Id '1.7' -Title 'Microsoft 365 agent catalog' -Status Info -Severity Low -Value '14 agent packages; 3 are available to everyone' -Recommendation 'Recommended: review the agents that are available to everyone in the tenant.'
        Add-Finding -Id '3.4' -Title 'Managed Environments coverage' -Status Info -Severity Medium -Value '3 of 4 environments are managed'
        Add-Finding -Id '7.6' -Title 'Solution checker enforcement on managed environments' -Status Warning -Severity Medium -Value 'Off' -Recommendation 'Recommended: enforce solution checker.'
        Add-Finding -Id '9.9' -Title 'A brand new optional setting' -Status Info -Severity Low -Value 'Off' -Recommendation 'Recommended: decide whether to turn it on.'
    }
}

function Write-InsightRun {
    param([string]$Dir, [datetime]$Started)
    $script:Format = @('Html')
    $script:OfficeFiles = [ordered]@{}
    return (Write-Report -Dir $Dir -Started $Started)
}

# What an area row says, read back from the markup.
function Get-ScorecardRow {
    param([string]$Html)
    $list = [regex]::Match($Html, "(?s)<ol class='sc-list' id='sc-list'>(.*?)</ol>").Groups[1].Value
    foreach ($m in [regex]::Matches($list, "(?s)<li class='sc-row b-([a-z]+)' data-rank='(\d+)' data-area='(\d+)' data-name='([^']*)'>(.*?)</li>")) {
        $body = $m.Groups[5].Value
        $score = [regex]::Match($body, "<div class='sc-score'><b>(\d+)<small>%</small></b>")
        $counts = @{}
        foreach ($c in [regex]::Matches($body, "<span class='sc-n stx s-(\w+)( z)?'><b>(\d+)</b>")) { $counts[$c.Groups[1].Value] = [int]$c.Groups[3].Value }
        [pscustomobject]@{
            Band = $m.Groups[1].Value; Rank = [int]$m.Groups[2].Value; Area = [int]$m.Groups[3].Value; Name = [System.Net.WebUtility]::HtmlDecode($m.Groups[4].Value)
            Score = $(if ($score.Success) { [int]$score.Groups[1].Value } else { $null }); Counts = $counts
            Gap = [regex]::Match($body, "(?s)<p class='sc-gap'>(.*?)</p>").Groups[1].Value; Owner = [regex]::Match($body, "(?s)<p class='sc-owner'>(.*?)</p>").Groups[1].Value
            Zero = @([regex]::Matches($body, "<span class='sc-n stx s-(\w+) z'>") | ForEach-Object { $_.Groups[1].Value }); Html = $body
        }
    }
}

# The stripe and small-text scan of Test-ReportPaging, for any document. Print type is set in points, so it may be smaller than 13 px but never under 8 pt.
function Get-CssProblem {
    param([string]$Css)
    $found = New-Object System.Collections.Generic.List[string]
    foreach ($rule in [regex]::Matches($Css, '(?<sel>[^{}]+)\{(?<body>[^{}]*)\}')) {
        foreach ($d in [regex]::Matches($rule.Groups['body'].Value, '(?<prop>border-(?:left|right|inline-start|inline-end|top)(?:-width)?|box-shadow)\s*:\s*(?<val>[^;]+)')) {
            $val = $d.Groups['val'].Value
            $wide = $false
            if ($d.Groups['prop'].Value -eq 'box-shadow') { $wide = ($val -match '(?i)inset\s+-?([2-9]|\d{2,})(\.\d+)?px\s+0(px)?\s+0') }
            else { foreach ($n in [regex]::Matches($val, '(\d+(?:\.\d+)?)px')) { if ([double]$n.Groups[1].Value -gt 1) { $wide = $true } } }
            if ($wide) { $found.Add("stripe: $($rule.Groups['sel'].Value.Trim()){$($d.Groups['prop'].Value):$val}") }
        }
    }
    foreach ($m in [regex]::Matches($Css, 'font-size:\s*([\d.]+)(px|rem|em)\b')) {
        if ($m.Groups[2].Value -eq 'px' -or ($m.Groups[2].Value -eq 'rem' -and [double]$m.Groups[1].Value -lt 0.8125) -or ($m.Groups[2].Value -eq 'em' -and [double]$m.Groups[1].Value -lt 1)) { $found.Add("small text: $($m.Value)") }
    }
    foreach ($m in [regex]::Matches($Css, 'font-size:\s*([\d.]+)pt\b')) { if ([double]$m.Groups[1].Value -lt 8) { $found.Add("print text under 8 pt: $($m.Value)") } }
    if ($Css -match 'repeating-(linear|radial|conic)-gradient') { $found.Add('a repeating gradient') }
    return @($found)
}

# The label and the value of each row of a ledger (its numbers).
function Get-LedgerValue {
    param([string]$Html)
    $out = [ordered]@{}
    foreach ($m in [regex]::Matches($Html, "<div class='lgrow'><dt>(?:<a [^>]*>)?([^<]+)(?:</a>)?</dt><dd class='v'>([^<]*)</dd>")) { $out[[System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value)] = [System.Net.WebUtility]::HtmlDecode($m.Groups[2].Value) }
    return $out
}

function Get-InlineScript {
    param([string]$Html)
    return @([regex]::Matches($Html, '(?is)<script\b[^>]*>(.*?)</script>') | ForEach-Object { $_.Groups[1].Value })
}

$root = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-insight-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$BaselinePath = ''
$ExceptionsPath = 'exceptions.csv'
$script:HandoffEnabled = $false
try {
    # ---- 1: the Scorecard from a model that has a case for every sentence of the "Biggest gap" column
    Reset-InsightState
    foreach ($i in 1..3) { Add-Finding -Id "1.$i" -Title "Area one check $i" -Status Pass }
    Add-Finding -Id '2.1' -Title 'Critical control that fails' -Status Fail -Severity Critical -Recommendation 'Fix it.'
    foreach ($i in 2..10) { Add-Finding -Id "2.$i" -Title "Area two check $i" -Status Pass }
    Add-Finding -Id '4.2' -Title 'Medium control only partly met' -Status Warning -Severity Medium -Recommendation 'Finish it.'
    Add-Finding -Id '4.1' -Title 'High control only partly met' -Status Warning -Severity High -Recommendation 'Finish it.'
    Add-Finding -Id '4.9' -Title 'Control that passes' -Status Pass
    Add-Finding -Id '5.1' -Title 'Control that could not be read' -Status Unavailable -Severity High -Detail 'HTTP 403: denied'
    Add-Finding -Id '5.2' -Title 'Context only' -Status Info
    Add-Finding -Id '6.1' -Title 'Control that passes' -Status Pass
    Add-Finding -Id '6.2' -Title 'Control that passes too' -Status Pass
    Add-Finding -Id '6.3' -Title 'Another control that could not be read' -Status Unavailable -Severity Medium -Detail 'HTTP 403: denied'
    Add-Finding -Id '7.1' -Title 'Context only' -Status Info
    Add-Finding -Id '8.1' -Title 'Medium control that fails' -Status Fail -Severity Medium -Recommendation 'Fix it.'
    Add-Finding -Id '8.2' -Title 'High control that fails' -Status Fail -Severity High -Recommendation 'Fix it.'
    Add-Finding -Id '9.1' -Title 'Critical control only partly met' -Status Warning -Severity Critical -Recommendation 'Finish it.'
    Add-Finding -Id '9.2' -Title $evil.Script -Status Fail -Severity Critical -Recommendation 'Fix it.'
    Add-Finding -Id '10.1' -Title 'Control that passes' -Status Pass
    Add-Finding -Id '10.2' -Title 'Control that is an accepted risk' -Status Warning -Severity Medium -Recommendation 'Finish it.'
    foreach ($t in 11..18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    $accepted = $script:Findings | Where-Object { $_.Id -eq '10.2' }
    $accepted.Status = 'Accepted'
    $script:PolicyModel = [pscustomobject]@{ Marker = 'a model exists' }
    $areas = @(Get-AreaStats)
    $model = [pscustomobject]@{ Areas = $areas; Manual = @([pscustomobject]@{ Topic = 3 }, [pscustomobject]@{ Topic = 3 }) }
    $card = Get-HtmlScorecard $model
    $rows = @(Get-ScorecardRow $card)
    $byArea = @{}
    foreach ($r in $rows) { $byArea[$r.Area] = $r }

    Assert-That ($rows.Count -eq 18 -and (@($rows | ForEach-Object { $_.Area } | Sort-Object) -join ',') -eq ((1..18) -join ',')) "The Scorecard should have one row for each of the 18 areas (found $($rows.Count))."
    # Everything below reads those rows, so without them there is nothing more to check.
    if ($rows.Count -ne 18) { $failures | ForEach-Object { Write-Warning $_ }; exit 1 }
    Assert-That ((@($rows | ForEach-Object { $_.Rank }) -join ',') -eq ((1..18) -join ',')) 'The rows should be numbered 1 to 18 in the order they are written (data-rank).'
    $scored = @($rows | Where-Object { $null -ne $_.Score })
    $notScored = @($rows | Where-Object { $null -eq $_.Score })
    Assert-That ($notScored.Count -gt 0 -and ($rows | Select-Object -Last $notScored.Count | Where-Object { $null -ne $_.Score }).Count -eq 0) 'An area with no score should come after every scored area.'
    $ascending = $true
    for ($i = 1; $i -lt $scored.Count; $i++) { if ($scored[$i].Score -lt $scored[$i - 1].Score) { $ascending = $false } }
    Assert-That $ascending "The scored areas should run from the lowest score to the highest (found $((@($scored | ForEach-Object { $_.Score })) -join ', '))."
    Assert-That ($card -match "<ol class='sc-list' id='sc-list'>" -and $card -notmatch "class='acard'|class='cards'") 'The Scorecard should be one list, not a grid of cards.'

    # every number is the one the findings give, and a zero is marked as one
    $statusOf = @{ Fail = 'Fail'; Warning = 'Warning'; Pass = 'Pass'; Unavailable = 'Unavailable'; Info = 'Info'; Accepted = 'Accepted' }
    foreach ($a in $areas) {
        $r = $byArea[[int]$a.Topic]
        $fs = @($script:Findings | Where-Object { $_.Topic -eq $a.Topic })
        foreach ($st in $statusOf.Keys) {
            $expected = @($fs | Where-Object { $_.Status -eq $st }).Count
            if ($st -eq 'Accepted' -and -not $r.Counts.ContainsKey('Accepted')) { continue }
            Assert-That ($r.Counts[$st] -eq $expected) "Area $($a.Topic): the $st count should be $expected (found $($r.Counts[$st]))."
            if ($r.Counts.ContainsKey($st)) { Assert-That (($r.Zero -contains $st) -eq ($expected -eq 0)) "Area $($a.Topic): only a zero count should be muted ($st)." }
        }
        $p = @($fs | Where-Object { $_.Status -eq 'Pass' }).Count; $w = @($fs | Where-Object { $_.Status -eq 'Warning' }).Count; $x = @($fs | Where-Object { $_.Status -eq 'Fail' }).Count
        $expectedScore = if ($p + $w + $x -gt 0) { [int][math]::Round(100 * ($p + 0.5 * $w) / ($p + $w + $x), 0) } else { $null }
        Assert-That ($r.Score -eq $expectedScore) "Area $($a.Topic): the score should be $expectedScore (found $($r.Score))."
        Assert-That ($r.Name -ceq $TopicNames[[int]$a.Topic] -and $r.Html -match "<span class='sc-num'>$($a.Topic)</span>") "Area $($a.Topic): the row should carry its number and name."
        if ($a.Total -gt 0) { Assert-That ($r.Html.Contains("<a href='#area-$($a.Topic)'>")) "Area $($a.Topic): the name should link to the findings of the area." }
        else { Assert-That ($r.Html -notmatch "href='#area-") "Area $($a.Topic): an area with no checks should not link to findings." }
        Assert-That ($r.Gap.Contains('Biggest gap:') -and $r.Owner -match 'Suggested owner:</span> [A-Z]') "Area $($a.Topic): the row should say its biggest gap and a suggested owner."
        Assert-That ($r.Html -match "role='img' aria-label='Maturity \d+ percent, [A-Za-z ]+[.(]|aria-label='Maturity: not scored") "Area $($a.Topic): the place on the scale should have an accessible name."
    }
    Assert-That ($rows[0].Html.Contains("<div class='sc-meter'>") -and ([regex]::Matches($card, "<div class='band compact")).Count -eq 18) 'Every area should show its place on the one shared 0 to 100 scale.'
    Assert-That ($card -match "<span class='stx s-Accepted'>Accepted</span>" -and $card.Contains("class='scledger sc-acc'")) 'An area with an accepted risk should add the Accepted column.'
    Assert-That ($card -match "<span class='stx s-Fail'>Fail</span><span class='stx s-Warning'>Warning</span><span class='stx s-Pass'>Pass</span><span class='stx s-Unavailable'>Not verified</span><span class='stx s-Info'>Info</span>") 'The column heads should be the status words, in the order of the counts.'

    # the biggest gap is the first of Fix these first, and each sentence of the column is said where it belongs
    $gapOf = { param($t) $r = $byArea[$t]; $txt = [regex]::Replace($r.Gap, '<[^>]*>', '') -replace '\s+', ' '; [System.Net.WebUtility]::HtmlDecode($txt) }
    $f82 = $script:Findings | Where-Object { $_.Id -eq '8.2' }
    $f92 = $script:Findings | Where-Object { $_.Id -eq '9.2' }
    $f41 = $script:Findings | Where-Object { $_.Id -eq '4.1' }
    Assert-That ($byArea[8].Gap.Contains("<a href='#f-$($f82.Key)'>") -and (& $gapOf 8) -match 'and 1 more open gap\.$') 'Area 8: the biggest gap is the High failure, ahead of the Medium one, and the row counts the other.'
    Assert-That ($byArea[9].Gap.Contains("<a href='#f-$($f92.Key)'>")) 'Area 9: a failing control comes before a partly met one of the same severity.'
    Assert-That ($byArea[4].Gap.Contains("<a href='#f-$($f41.Key)'>") -and (& $gapOf 4) -match 'Warning, High severity\) and 1 more open gap\.$') 'Area 4: the biggest gap is the High partly met control.'
    Assert-That ((& $gapOf 1) -match 'none: every scored check passes\.$') 'Area 1: all checks pass.'
    Assert-That ((& $gapOf 6) -match 'none found; 1 check could not be verified, so treat it as unknown\.$') 'Area 6: a check that could not be read is unknown, not passed.'
    Assert-That ((& $gapOf 10) -match 'none open; 1 accepted risk is left out of the score\.$') 'Area 10: an accepted risk is named.'
    Assert-That ((& $gapOf 5) -match 'not scored: 1 check could not be verified and the rest are context only\.$' -and $null -eq $byArea[5].Score) 'Area 5: nothing was verified, so there is no score.'
    Assert-That ((& $gapOf 7) -match 'not scored: the automated checks here are context only\.$') 'Area 7: context only.'
    Assert-That ((& $gapOf 3) -match 'not scored: no automated check covers this area\. 2 manual checks open\.$' -and $byArea[3].Gap.Contains("<a href='#manual'>2 manual checks open</a>") -and $byArea[3].Html -match 'no automated checks') 'Area 3: no checks, so the way forward is the manual checks, linked.'
    Assert-That ($byArea[2].Html.Contains('held by a Critical gap') -and $byArea[2].Html.Contains('held at Developing while a Critical gap is open') -and $byArea[2].Band -eq 'developing') 'Area 2: a high score is held at Developing while a Critical gap is open, and the row says so.'
    Assert-That ($byArea[4].Html.Contains("<a href='#policies'>Open the Data policies page</a>") -and $byArea[8].Html -notmatch "href='#policies'") 'Area 4 keeps its link to the Data policies page.'
    Assert-That ($card -match "<h3 class='sc-h'>By section</h3>" -and (@($SectionOrder | Where-Object { $card.Contains("<dt>$(Format-Html $_)</dt>") }).Count -eq @($SectionOrder).Count)) 'The score of each section should still be there, under the list.'
    Assert-That ($card -match "<p class='sc-tally'><b>18 areas:</b>" -and $card -match 'Not scored 3') 'The tally above the list should count the areas by band, with the areas that have no score.'
    # a hostile title is encoded
    Assert-That (-not $card.Contains($evil.Script) -and $byArea[9].Gap.Contains('&lt;script&gt;window.__pwn=1&lt;/script&gt;')) 'A finding title in the Biggest gap column should be encoded.'

    # the sort control: three real buttons for JavaScript, one of them pressed, and a status line
    $sortGroup = [regex]::Match($card, "(?s)<div class='sc-sort jsonly' role='group' aria-label='Sort the areas'>.*?</div>").Value
    $buttons = @([regex]::Matches($sortGroup, "<button type='button' class='chipbtn( on)?' aria-pressed='(true|false)' data-sc-sort='(score|name|order)'>([^<]+)</button>"))
    Assert-That ($buttons.Count -eq 3 -and (($buttons | ForEach-Object { $_.Groups[3].Value }) -join ',') -eq 'score,name,order') 'The sort control should be three buttons: score, name and area order.'
    Assert-That (@($buttons | Where-Object { $_.Groups[2].Value -eq 'true' }).Count -eq 1 -and $buttons[0].Groups[2].Value -eq 'true' -and $buttons[0].Groups[1].Value -eq ' on') 'The list starts sorted by score, so that button is pressed.'
    Assert-That ($card.Contains("<span class='sr' id='sc-status' role='status' aria-live='polite'></span>")) 'The sorted order should be announced in a polite status line.'
    Assert-That ($sortGroup -and ($card.IndexOf("class='sc-sort jsonly'") -lt $card.IndexOf("<ol class='sc-list'"))) 'The sort control belongs above the list, and only JavaScript can use it.'
    Assert-That ((Get-ReportCss).Contains('html:not(.js) .jsonly{display:none}') -and (Get-ReportCss).Contains('.sc-sort{display:none')) 'Without JavaScript the sort control is hidden and the rows read in rank order.'

    # no score at all, no accepted risk, no Data policies model: the smaller shape of the same list
    $script:PolicyModel = $null
    $accepted.Status = 'Warning'
    $plain = Get-HtmlScorecard ([pscustomobject]@{ Areas = @(Get-AreaStats); Manual = @() })
    Assert-That ($plain -notmatch 'sc-acc|s-Accepted' -and $plain -notmatch "href='#policies'" -and $plain -notmatch "href='#manual'") 'Without an accepted risk, a policy model or a manual check, the list has no Accepted column and no such links.'
    Assert-That ((Get-HtmlBand -Score $null -Compact -Brief) -match "<div class='bnone'>Not scored</div>" -and (Get-ReportCss) -notmatch 'repeating-linear-gradient') 'An area with no score is a solid bar that says Not scored, never a hatched one.'

    # ---- 2: the script sorts by the numbers written in each row
    $js = [regex]::Match((Get-ReportJs), "(?s)var scl=\$\('#sc-list'\).*?(?=\r?\n\$\$\('button\.more'\))").Value
    Assert-That ($js.Length -gt 100 -and $js.Contains("data-rank") -and $js.Contains("data-area") -and $js.Contains("data-name") -and $js.Contains("aria-pressed") -and $js.Contains('sc-status') -and $js -notmatch 'innerHTML') 'The sort script should read the data attributes, set aria-pressed, say what it did and never write markup.'
    $node = Get-Command node -ErrorAction SilentlyContinue
    if ($node) {
        $harness = @'
const rows = [
  { a: { 'data-rank': '1', 'data-area': '15', 'data-name': 'Capacity and cost' } },
  { a: { 'data-rank': '2', 'data-area': '8', 'data-name': 'Power Automate' } },
  { a: { 'data-rank': '3', 'data-area': '11', 'data-name': 'agent tools' } },
  { a: { 'data-rank': '4', 'data-area': '2', 'data-name': 'Environments' } },
];
rows.forEach((r) => { r.getAttribute = (k) => r.a[k]; });
const list = { kids: rows.slice(), appendChild(r) { this.kids = this.kids.filter((x) => x !== r); this.kids.push(r); } };
const mk = (k, on) => { const b = { v: k, pressed: on ? 'true' : 'false', cls: on ? ['on'] : [], getAttribute(n) { return n === 'data-sc-sort' ? this.v : this.pressed; }, setAttribute(n, v) { this.pressed = v; }, classList: { toggle: (c, f) => { b.cls = f ? [c] : []; } }, addEventListener(e, fn) { this.click = fn; } }; return b; };
const buttons = [mk('score', true), mk('name', false), mk('order', false)];
const status = { textContent: '' };
const $ = (s) => (s === '#sc-list' ? list : s === '#sc-status' ? status : null);
const $$ = (s, ctx) => (s === 'button[data-sc-sort]' ? buttons : s === 'li.sc-row' ? ctx.kids.slice() : []);
__SCRIPT__
const ids = () => list.kids.map((r) => r.a['data-area']).join(',');
const out = {};
buttons[1].click(); out.name = ids() + '|' + status.textContent + '|' + buttons.map((b) => b.pressed).join(',');
buttons[2].click(); out.order = ids() + '|' + status.textContent + '|' + buttons.map((b) => b.pressed).join(',');
buttons[0].click(); out.score = ids() + '|' + status.textContent + '|' + buttons.map((b) => b.pressed).join(',');
console.log(JSON.stringify(out));
'@.Replace('__SCRIPT__', $js)
        $harnessFile = Join-Path $root 'sort-check.js'
        [System.IO.File]::WriteAllText($harnessFile, $harness, (New-Object System.Text.UTF8Encoding($false)))
        $answer = (& $node.Source $harnessFile 2>&1 | Out-String).Trim()
        $ok = $LASTEXITCODE -eq 0
        Assert-That $ok "The sort script should run against rows: $answer"
        if ($ok) {
            $got = $answer | ConvertFrom-Json
            Assert-That ($got.name -eq '11,15,2,8|Areas sorted by name|false,true,false') "Sorted by name (ignoring case) the areas should read 11,15,2,8 and say so (got $($got.name))."
            Assert-That ($got.order -eq '2,8,11,15|Areas sorted by area order|false,false,true') "Sorted by area order the areas should read 2,8,11,15 (got $($got.order))."
            Assert-That ($got.score -eq '15,8,11,2|Areas sorted by score, lowest first|true,false,false') "Sorted by score the areas should be back in rank order (got $($got.score))."
        }
    }
    else { Write-Warning 'Node.js was not found, so the sort script was not run.' }

    # ---- 3: the executive overview and the drift report, from an earlier run and this one
    $hist = Join-Path $root 'history'
    New-Item -ItemType Directory -Force -Path $hist | Out-Null
    Reset-InsightState; Add-InsightState; Add-InsightFinding -Decision
    [void](Write-InsightRun -Dir (Join-Path $hist 'PPCS-Review-20261104-150000') -Started ([datetime]'2026-11-04T15:00:00'))
    Reset-InsightState; Add-InsightState; Add-InsightFinding -Better -Decision
    $script:RunDrift = $true
    $nowDir = Join-Path $hist 'PPCS-Review-20261204-150000'
    try { [void](Write-InsightRun -Dir $nowDir -Started ([datetime]'2026-12-04T15:00:00')) } finally { $script:RunDrift = $false }
    $exec = [System.IO.File]::ReadAllText((Join-Path $nowDir 'executive-overview.html'))
    $drift = [System.IO.File]::ReadAllText((Join-Path $nowDir 'drift-report.html'))
    $report = [System.IO.File]::ReadAllText((Join-Path $nowDir 'report.html'))
    $x = $script:Executive
    $overall = Get-OverallStats
    $dateRows = @(Get-ImportantDateRow -Started ([datetime]'2026-12-04T15:00:00') | Where-Object { $_.State -in @('Upcoming', 'Passed') })
    $openDecisions = @(Get-DecisionRow | Where-Object { [string]$_.State -ne 'Adopted' })

    foreach ($doc in @(@{ N = 'Executive overview'; H = $exec; Cur = 'executive-overview.html'; Title = 'Executive overview for Contoso Energy'; Others = @('report.html', 'drift-report.html') }, @{ N = 'Drift report'; H = $drift; Cur = 'drift-report.html'; Title = 'Tenant configuration drift for Contoso Energy'; Others = @('report.html', 'executive-overview.html') })) {
        $n = $doc.N; $h = $doc.H
        Assert-That ($h.Contains("<header class='dochead'><div class='dh-id'><p class='dh-title'>$($doc.Title)</p><p class='dh-meta'>Run on 4 December 2026 at 15:00 &middot; read-only snapshot<span class='pr-only'>")) "$n`: the title block should name the document, the customer and the run date."
        Assert-That ($h -match "<span class='pr-only'> &middot; Tenant 5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35 &middot; Prepared by jane\.doe@contoso\.example &middot; GOVerview v[\d.]+ &middot; An independent project, not an official Microsoft product</span>") "$n`: the identity line for print should name the tenant, the author and the version."
        $map = [regex]::Match($h, "(?s)<nav class='docmap' aria-label='The documents of this review'>.*?</nav>").Value
        Assert-That ($map.Length -gt 0 -and $h.IndexOf("<nav class='docmap'") -gt $h.IndexOf("<header class='dochead'>") -and $h.IndexOf("<nav class='docmap'") -lt $h.IndexOf("<section class='panel'")) "$n`: the map of the three documents belongs in the title block, before the first section."
        Assert-That (([regex]::Matches($map, "aria-current='page'")).Count -eq 1 -and $map -match "<li class='cur' aria-current='page'><b>[^<]+</b><span>This page: ") "$n`: the map should mark this document, once, as the current page."
        foreach ($other in $doc.Others) { Assert-That ($map.Contains("<a href='$other'>")) "$n`: the map should link to $other." }
        Assert-That (-not $map.Contains("<a href='$($doc.Cur)'>") -and ([regex]::Matches($map, '<a href=')).Count -eq 2) "$n`: the map should not link the page to itself."
        Assert-That (([regex]::Matches($h, '<h1>')).Count -eq 1 -and $h.Contains("<a class='skip' href='#main'>") -and $h.Contains("<main class='wrap' id='main' tabindex='-1'>")) "$n`: one h1, a skip link and a main landmark."
        Assert-That ($h -match "<div class='vband'><div class='vtext lv-[a-z]+'><p class='vkey'>" -and $h -match "<p class='vscore b-[a-z]+'><b>$($overall.Score)<small>%</small></b>" -and $h -match "aria-label='Maturity $($overall.Score) percent, [^']*Bands: At risk below 40") "$n`: the verdict band should be the Summary's, with the banded maturity scale at the score of the run ($($overall.Score))."
        $scripts = @(Get-InlineScript $h)
        $csp = [regex]::Match($h, '<meta http-equiv="Content-Security-Policy" content="([^"]*)">').Groups[1].Value
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $hash = if ($scripts.Count -eq 1) { "'sha256-" + [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($scripts[0].Replace("`r`n", "`n").Replace("`r", "`n")))) + "'" } else { '' }
        $sha.Dispose()
        Assert-That ($scripts.Count -eq 1 -and $csp.Contains("default-src 'none'") -and $hash -and $csp.Contains($hash)) "$n`: one inline script, pinned by its hash in the Content-Security-Policy, and the page reads without it."
        $main = $h.Substring($h.IndexOf('<main'), $h.IndexOf('</main>') - $h.IndexOf('<main'))
        Assert-That ($h -notmatch '<script[^>]*\ssrc=' -and $main -notmatch "\sstyle='[^']*(padding|margin|gap)[^']*\d+px") "$n`: no external script, and no inline pixel spacing in the page."
        Assert-That ($h -notmatch "class='tiles'|class='riskhero'|class='riskbadge'|class='ringbox'|class='acard'") "$n`: the tile grids of the old template should be gone."
    }

    # the executive overview: the same verdict and the same numbers, the strips, the one-page marker
    $execText = ConvertTo-PlainText $exec
    $verdict = Get-VerdictSentence ([pscustomobject]@{ Overall = $overall; Exec = $x; Actions = @(Get-ActionList); Drift = $script:DriftModel; Diff = $null; Dates = $null; Decisions = $null; Started = [datetime]'2026-12-04T15:00:00' })
    Assert-That ($execText.Contains($verdict.Text)) "The executive overview should show the verdict sentence '$($verdict.Text)'."
    $numbers = Get-LedgerValue ([regex]::Match($exec, "(?s)<section class='panel' id='overview'>.*?</section>").Value)
    $expect = [ordered]@{ 'Urgent fixes (Critical)' = $x.Fix.Urgent; 'High-risk fixes (High)' = $x.Fix.High; 'Recommended fixes in total' = $x.Fix.Fixes; 'Urgent or high-risk quick wins' = $x.QuickWins; 'Critical or High checks not verified' = $x.Fix.Verify }
    foreach ($label in $expect.Keys) { Assert-That ($numbers.Contains($label) -and $numbers[$label] -eq [string]$expect[$label]) "The executive overview should list '$label' as $($expect[$label]) (found '$($numbers[$label])')." }
    Assert-That ($exec -match "\+?-?\d+ points? since 2026-11-04|since 2026-11-04") 'The key numbers should say how far they moved since the previous run.'
    foreach ($id in 'overview', 'top', 'fixes', 'owners', 'dates', 'decisions', 'areas', 'plan', 'trend', 'scope') { Assert-That ($exec.Contains("<section class='panel' id='$id'>")) "The executive overview should keep its section $id." }
    $ids = @([regex]::Matches($exec, "<nav class='top'.*?</nav>", 'Singleline')[0].Value | ForEach-Object { [regex]::Matches($_, "<a href='#([^']+)'>") } | ForEach-Object { $_.Groups[1].Value })
    Assert-That (($ids -join ',') -eq 'overview,top,fixes,dates,owners,decisions,areas,plan,trend,scope') "The navigation bar of the executive overview should list its sections in the order of the page (found $($ids -join ', '))."
    $datesShown = @([regex]::Matches([regex]::Match($exec, "(?s)<section class='panel' id='dates'>.*?</section>").Value, "<li class='(?:upcoming|passed)[^']*'>")).Count
    $datesLeft = $dateRows.Count - [math]::Min(3, $dateRows.Count)
    Assert-That ($datesShown -eq [math]::Min(3, $dateRows.Count) -and $datesShown -ge 1 -and (($exec -match "<p class='small bnote'>$datesLeft more dates? (is|are) in the <a href='report\.html#brief-dates'>Summary of the full report</a>\.</p>") -eq ($datesLeft -gt 0))) "The dates strip should show the first $([math]::Min(3, $dateRows.Count)) of $($dateRows.Count) dates and link to the $datesLeft others in the Summary of the full report."
    $decisionsShown = @([regex]::Matches([regex]::Match($exec, "(?s)<section class='panel' id='decisions'>.*?</section>").Value, "<li(?: class='pxrow')?><span class='stx s-(Info|Manual|Unavailable)'>(Not adopted|To review|Not read)</span><span class='dc-what'>")).Count
    $decisionsLeft = $openDecisions.Count - [math]::Min(5, $openDecisions.Count)
    Assert-That ($decisionsShown -eq [math]::Min(5, $openDecisions.Count) -and $decisionsShown -ge 1 -and $exec -match "<ul class='dec-strip'>" -and $exec -notmatch "id='decisions-register'" -and (($exec -match "<a href='report\.html#brief-decisions'>Summary of the full report</a>") -eq ($decisionsLeft -gt 0))) "The decisions strip should list the $([math]::Min(5, $openDecisions.Count)) decisions that still ask something (of $($openDecisions.Count)), each with its state word, and say where the rest is."
    Assert-That ($exec -notmatch "href='#(f-|accepted|roadmap|scorecard|brief-)" -and $exec -match "href='report\.html#f-F\d+'") 'A link from the executive overview into the report should name report.html.'
    Assert-That (@($x.Top).Count -le 6 -and $exec.Contains("<body class='exec fx-few'>")) "The executive overview of a run with $(@($x.Top).Count) fixes should be marked for the one-page layout (fx-few)."
    # On one sheet the printed page keeps the first two dates and three decisions and says how many there are; the screen keeps what it had.
    $dateSection = [regex]::Match($exec, "(?s)<section class='panel' id='dates'>.*?</section>").Value
    $decisionSection = [regex]::Match($exec, "(?s)<section class='panel' id='decisions'>.*?</section>").Value
    Assert-That (([regex]::Matches($dateSection, "<li class='(?:upcoming|passed)'>")).Count -eq 2 -and ([regex]::Matches($dateSection, "<li class='(?:upcoming|passed) pxrow'>")).Count -eq [math]::Min(3, $dateRows.Count) - 2 -and $dateSection.Contains("<p class='small prnote'>Showing 2 of $($dateRows.Count) dates; the full list is in report.html.</p>")) 'With six fixes or fewer the printed page should keep two dates, mark the others and say how many dates there are.'
    Assert-That (([regex]::Matches($decisionSection, "<li><span class='stx")).Count -eq [math]::Min(3, $openDecisions.Count) -and ($openDecisions.Count -le 3 -or $decisionSection.Contains("<p class='small prnote'>Showing 3 of $($openDecisions.Count) open decisions; the full list is in report.html.</p>"))) 'With six fixes or fewer the printed page should keep three decisions and say how many there are.'

    # the strips come from the Summary's own functions: a maximum, no heading, and a link to the rest
    $rowsOfDates = @(1..5 | ForEach-Object { [pscustomobject]@{ State = $(if ($_ -le 3) { 'Upcoming' } else { 'Passed' }); Date = ([datetime]'2026-12-04').AddDays($_ * 10 - 25); When = "in $($_ * 10) days"; Event = "Event $_ $($evil.Script)"; Hits = 'Everything'; InYourTenant = ''; Note = ''; Kind = 'Microsoft'; Source = 'https://learn.microsoft.com/en-us/power-platform/admin/'; Verified = '2026-12-01' } })
    $stripDates = Get-HtmlBriefDate ([pscustomobject]@{ Dates = $rowsOfDates; Started = [datetime]'2026-12-04' }) -Max 2 -NoHeading
    $fullDates = Get-HtmlBriefDate ([pscustomobject]@{ Dates = $rowsOfDates; Started = [datetime]'2026-12-04' })
    Assert-That (([regex]::Matches($stripDates, "<li class='(upcoming|passed)'>")).Count -eq 2 -and $stripDates -notmatch '<h3' -and $stripDates.Contains("<p class='small bnote'>3 more dates are in the <a href='report.html#brief-dates'>Summary of the full report</a>.</p>") -and -not $stripDates.Contains($evil.Script)) 'The dates helper should show the first dates only, leave its heading out, link to the rest and encode the text.'
    Assert-That (([regex]::Matches($fullDates, "<li class='(upcoming|passed)'>")).Count -eq 5 -and $fullDates.Contains("<h3 id='brief-dates'>Dates that matter</h3>") -and $fullDates -notmatch 'more dates? (is|are) in the') 'Without a maximum the dates helper should write the Summary list as it always did.'
    $rowsOfDecisions = @(1..7 | ForEach-Object { [pscustomobject]@{ Key = "F00$_"; CheckId = "6.$_"; Decision = "Decision $_ $($evil.Handler)"; State = $(if ($_ -eq 1) { 'Adopted' } elseif ($_ -le 4) { 'Not adopted' } else { 'To review' }); Owner = 'Power Platform admin'; Effort = 'Quick win'; Found = 'Off' } })
    $stripDecisions = Get-HtmlBriefDecision ([pscustomobject]@{ Decisions = $rowsOfDecisions }) -Max 4 -NoHeading
    $fullDecisions = Get-HtmlBriefDecision ([pscustomobject]@{ Decisions = $rowsOfDecisions })
    Assert-That (([regex]::Matches($stripDecisions, "<li><span class='stx s-")).Count -eq 4 -and $stripDecisions -notmatch '<h3' -and $stripDecisions.Contains("<p class='small bnote'>2 more decisions are in the <a href='report.html#brief-decisions'>Summary of the full report</a>.</p>") -and -not $stripDecisions.Contains($evil.Handler) -and $stripDecisions -notmatch 'Decision 1 ') 'The decisions helper should list the decisions that still ask something, leave out the adopted one and the heading, link to the rest and encode the text.'
    Assert-That ($fullDecisions.Contains("<h3 id='brief-decisions'>Decisions for you</h3>") -and $fullDecisions.Contains("id='decisions-register'") -and $fullDecisions -notmatch "dec-strip") 'Without a maximum the decisions helper should write the register as it always did.'
    # -PrintMax: the rows after the first N stay on the screen and are marked as left out of the printed page, with a line that says how many there are
    $printDates = Get-HtmlBriefDate ([pscustomobject]@{ Dates = $rowsOfDates; Started = [datetime]'2026-12-04' }) -Max 4 -NoHeading -PrintMax 2
    Assert-That (([regex]::Matches($printDates, "<li class='(upcoming|passed)'>")).Count -eq 2 -and ([regex]::Matches($printDates, "<li class='(upcoming|passed) pxrow'>")).Count -eq 2 -and $printDates.Contains("<p class='small prnote'>Showing 2 of 5 dates; the full list is in report.html.</p>") -and $printDates.Contains("<p class='small bnote'>1 more date is in the <a href='report.html#brief-dates'>Summary of the full report</a>.</p>")) 'With -PrintMax the dates after the first two should be marked for the printed page and its line should name how many there are; the screen line is as it was.'
    Assert-That ((Get-HtmlBriefDate ([pscustomobject]@{ Dates = $rowsOfDates; Started = [datetime]'2026-12-04' }) -Max 5 -NoHeading -PrintMax 5) -notmatch 'prnote|pxrow') 'When every date is printed there is nothing to say and nothing is marked.'
    $printDecisions = Get-HtmlBriefDecision ([pscustomobject]@{ Decisions = $rowsOfDecisions }) -Max 6 -NoHeading -PrintMax 2
    Assert-That (([regex]::Matches($printDecisions, "<li><span class='stx")).Count -eq 2 -and ([regex]::Matches($printDecisions, "<li class='pxrow'><span class='stx")).Count -eq 4 -and $printDecisions.Contains("<p class='small prnote'>Showing 2 of 6 open decisions; the full list is in report.html.</p>")) 'With -PrintMax the decisions after the first two should be marked for the printed page and its line should name how many open decisions there are.'
    # the line under a capped table of the drift report: the smaller of the table's own limit and the print limit, and nothing when every row prints
    $capped = Get-HtmlPrintNote -Total ($DriftPrintRows + 5) -Limit 25 -Noun 'changes' -Where 'the full list is on screen.'
    Assert-That ($capped -ceq "<p class='small prnote'>Showing the first $DriftPrintRows of $($DriftPrintRows + 5) changes; the full list is on screen.</p>" -and (Get-HtmlPrintNote -Total $DriftPrintRows -Limit 25 -Noun 'changes' -Where 'x') -eq '' -and (Get-HtmlPrintNote -Total 13 -Limit 12 -Noun 'runs' -Where 'x') -ceq "<p class='small prnote'>Showing the first 12 of 13 runs; x</p>") 'The print line of a long table should say how many rows print of how many, up to the smaller of its limit and the print limit.'
    Assert-That ((Get-HtmlPrintNote -Total 99 -Limit 99 -Noun $evil.Script -Where $evil.Handler) -notmatch '<script|<img') 'The print line should encode the text it is given.'

    # the drift report: the verdict sentence, the seven numbers, the notes it had
    $driftText = ConvertTo-PlainText $drift
    Assert-That ($drift -match "<div class='vband'>" -and $driftText.Contains('Since the previous run') -and $driftText -match 'Improving: 2 controls improved or were resolved since 2026-11-04, and none got worse\.') 'The drift report should open with its verdict: two controls were resolved since the previous run and none got worse.'
    $driftLabels = @('Maturity score', 'Urgent and high-risk fixes', 'Controls that got worse', 'Controls improved or resolved', 'Tenant configuration changes', 'Environments added / removed / changed', 'Agents added / removed / changed')
    $driftNumbers = Get-LedgerValue ([regex]::Match($drift, "(?s)<section class='panel' id='glance'>.*?</section>").Value)
    Assert-That ((@($driftLabels | Where-Object { $driftNumbers.Contains($_) }).Count -eq 7) -and $driftNumbers['Maturity score'] -eq "$($overall.Score)%" -and $driftNumbers['Controls improved or resolved'] -eq '2' -and $driftNumbers['Controls that got worse'] -eq '0') "The drift report should list its seven numbers (found $($driftNumbers.Keys -join ', '))."
    foreach ($id in 'glance', 'trend', 'controls', 'config', 'environments', 'agents', 'kpis', 'areas', 'history', 'notes') { Assert-That ($drift.Contains("<section class='panel' id='$id'>")) "The drift report should keep its section $id." }
    Assert-That ($drift -match "<ul class='legend row'>" -and $drift -notmatch "class='legend' style=" -and $drift -notmatch "class='tiles'") 'The trend legend should be a class, not an inline style, and the tiles are gone.'
    Assert-That ($drift -match "<a href='report\.html#accepted'>" -or $drift -notmatch "href='#accepted'") 'A link from the drift report into the report should name report.html.'
    foreach ($case in @(@{ W = 2; B = 3; C = 1; T = '^Mixed: 2 controls got worse and 3 improved or were resolved since X; 1 tenant configuration change also showed up\.$'; L = 'high' }, @{ W = 1; B = 0; C = 0; T = '^Getting worse: 1 control got worse since X\.$'; L = 'critical' }, @{ W = 0; B = 1; C = 0; T = '^Improving: 1 control improved or was resolved since X, and none got worse\.$'; L = 'low' }, @{ W = 0; B = 0; C = 2; T = '^Changed: 2 tenant configuration changes since X, and no control got better or worse\.$'; L = 'moderate' }, @{ W = 0; B = 0; C = 0; T = '^No drift: no control and no tenant configuration changed since X\.$'; L = 'none' })) {
        $v = Get-DriftVerdict -Worse $case.W -Better $case.B -Config $case.C -Since 'X'
        Assert-That ($v.Text -match $case.T -and $v.Level -eq $case.L -and $v.Text.StartsWith("$($v.Label):")) "The drift verdict for $($case.W) worse, $($case.B) better and $($case.C) configuration changes should read as the case says (got '$($v.Text)' at level $($v.Level))."
    }

    # no earlier run: the executive overview does not point at a drift report that does not exist; six fixes still print on one sheet, seven do not, and more than ten are cut to ten with a line that says so
    $first = Join-Path $root 'first-run'
    New-Item -ItemType Directory -Force -Path $first | Out-Null
    foreach ($extra in 2, 3, 7) {
        $dir = Join-Path $first "extra$extra\PPCS-Review-20261204-150000"
        Reset-InsightState; Add-InsightState; Add-InsightFinding -Extra $extra
        [void](Write-InsightRun -Dir $dir -Started ([datetime]'2026-12-04T15:00:00'))
        $one = [System.IO.File]::ReadAllText((Join-Path $dir 'executive-overview.html'))
        $fixCount = @($script:Executive.Top).Count
        $allFixes = @($script:Executive.Hot).Count
        Assert-That (-not (Test-Path (Join-Path $dir 'drift-report.html'))) 'A first run has no drift report.'
        Assert-That ($allFixes -eq 4 + $extra -and $fixCount -eq [math]::Min(10, 4 + $extra)) "The test run should have $(4 + $extra) urgent or high-risk fixes and list $([math]::Min(10, 4 + $extra)) of them (found $allFixes and $fixCount)."
        Assert-That (($fixCount -le 6 -and $one.Contains("<body class='exec fx-few'>")) -or ($fixCount -gt 6 -and $one.Contains("<body class='exec'>") -and -not $one.Contains("<body class='exec fx-few'>"))) "A run with $fixCount fixes should $(if ($fixCount -le 6) { 'be' } else { 'not be' }) marked for the one-page layout."
        $topSection = [regex]::Match($one, "(?s)<section class='panel' id='top'>.*?</section>").Value
        $showing = "<p class='small'>Showing $fixCount of $allFixes urgent or high-risk fixes; the full list is in the <a href='report.html#roadmap'>roadmap of the full report</a> (report.html).</p>"
        Assert-That (([regex]::Matches($topSection, "<li><span class='n'>")).Count -eq $fixCount -and ($topSection.Contains($showing) -eq ($allFixes -gt $fixCount))) "The fix list of a run with $allFixes fixes should show $fixCount$(if ($allFixes -gt $fixCount) { ' and say Showing ' + $fixCount + ' of ' + $allFixes + ', and where the full list is' } else { ' and say nothing about a rest' })."
        $oneMap = [regex]::Match($one, "(?s)<nav class='docmap'.*?</nav>").Value
        Assert-That ($oneMap.Contains("<a href='report.html'>") -and -not $oneMap.Contains('drift-report.html') -and $one -notmatch "id='trend'" -and $one -notmatch "href='drift-report\.html'") 'The first run should link only to the full report from the map and show no trend.'
        $oneDates = [regex]::Match($one, "(?s)<section class='panel' id='dates'>.*?</section>").Value
        $printed = if ($fixCount -le 6) { 2 } else { 3 }
        Assert-That ($oneDates.Contains("<p class='small prnote'>Showing $printed of $($dateRows.Count) dates;") -and ([regex]::Matches($oneDates, "<li class='(?:upcoming|passed)'>")).Count -eq $printed) "A run with $fixCount fixes should print $printed dates."
    }

    # a drift report with many changes: a long table says on the printed page how many of its rows print
    $churnRoot = Join-Path $root 'churn'
    New-Item -ItemType Directory -Force -Path $churnRoot | Out-Null
    Reset-InsightState; Add-InsightState; Add-InsightFinding -Churn 20 -ChurnValue 'before'
    [void](Write-InsightRun -Dir (Join-Path $churnRoot 'PPCS-Review-20261104-150000') -Started ([datetime]'2026-11-04T15:00:00'))
    Reset-InsightState; Add-InsightState; Add-InsightFinding -Churn 20 -ChurnValue 'after'
    $script:RunDrift = $true
    $churnNow = Join-Path $churnRoot 'PPCS-Review-20261204-150000'
    try { [void](Write-InsightRun -Dir $churnNow -Started ([datetime]'2026-12-04T15:00:00')) } finally { $script:RunDrift = $false }
    $churn = [System.IO.File]::ReadAllText((Join-Path $churnNow 'drift-report.html'))
    $valueChanged = [regex]::Match($churn, "(?s)<details class='sub'><summary>Value changed[^<]*\((\d+)\)</summary>.*?</details>")
    Assert-That ($valueChanged.Success -and $valueChanged.Groups[1].Value -eq '20') 'The drift report of the test should list 20 controls whose value changed.'
    Assert-That ($valueChanged.Value.Contains("<p class='small prnote'>Showing the first $DriftPrintRows of 20 changes; the full list is on screen (Show all) and in drift-changes.csv.</p>") -and ([regex]::Matches($valueChanged.Value, "<tr class='xrow'>")).Count -eq 5) 'A table of 20 rows should print its first rows only and say so: the rows after the limit are marked, the printed page says how many print.'
    $historySection = [regex]::Match($churn, "(?s)<section class='panel' id='history'>.*?</section>").Value
    Assert-That ($historySection -match "<p class='small prnote'>Showing the first $DriftPrintRows of \d+ changes; all of them are in drift-changes\.csv\.</p>") 'The list of every change should say how many of its rows print and where all of them are.'
    Assert-That ($drift -notmatch "<p class='small prnote'>") 'A drift report whose tables all print in full should have no print line.'

    # ---- 4: the design system, and the print rules of each document
    $insightCss = Get-InsightCss
    $docs = [ordered]@{ 'report.html' = $report; 'executive-overview.html' = $exec; 'drift-report.html' = $drift }
    foreach ($name in $docs.Keys) {
        $h = $docs[$name]
        $css = [regex]::Match($h, '(?s)<style>(.*?)</style>').Groups[1].Value
        Assert-That ($css.Contains('--t-xs:.8125rem') -and $css.Contains('--s-1:4px') -and $css.Contains('--s-4:16px') -and $css.Contains('--r-panel:10px') -and $css.Contains('--font-ui:')) "$name`: the stylesheet should carry the design tokens."
        $problems = @(Get-CssProblem $css)
        Assert-That ($problems.Count -eq 0) "$name`: no side stripe, no text under 13 px on screen, no repeating gradient (found $($problems -join ' | '))."
        Assert-That ($css.Contains('@media (prefers-color-scheme:dark)') -and $css.Contains('.chip') -and $css.Contains('.vband')) "$name`: it should keep the dark scheme and the Summary components."
    }
    foreach ($name in 'executive-overview.html', 'drift-report.html') {
        $css = [regex]::Match($docs[$name], '(?s)<style>(.*?)</style>').Groups[1].Value
        Assert-That ($css.Contains($insightCss.Trim()) -and $css -match '@page\{margin:\d+mm \d+mm\}') "$name`: the page-specific stylesheet and the @page margins should be written."
        $print = [regex]::Match($insightCss, '(?s)@media print\{.*$').Value
        Assert-That ($print.Length -gt 0) 'The insight stylesheet should have a print block.'
    }
    $print = [regex]::Match($insightCss, '(?s)@media print\{.*$').Value
    Assert-That ($print -match 'body\.exec,body\.drift\{--t-xs:[\d.]+pt;--t-sm:[\d.]+pt;--t-base:[\d.]+pt' -and $print.Contains('background:#fff;color:#000')) 'Print should be black on white with its own type scale in points, set once for the two documents.'
    Assert-That ($print -match 'body\.exec nav\.top[^{]*\{display:none!important\}' -and $print -match 'body\.drift nav\.top[^{]*\{display:none!important\}' -and $print.Contains('.docmap') -and $print.Contains('.jsonly')) 'Print should leave out the navigation bar, the map of documents and the controls.'
    Assert-That ($print.Contains('body.exec .pr-only,body.drift .pr-only{display:inline}') -and $print.Contains('body.exec .dh-id,body.drift .dh-id{display:block}')) 'Print should show the identity line that the screen leaves to the page header.'
    Assert-That ($print.Contains('body.exec .xrest{column-count:2') -and $print.Contains('body.exec.fx-few #owners .ledger') -and $print.Contains('body.exec.fx-few #trend') -and $print.Contains('body.exec.fx-few #areas')) 'The executive overview should print in two columns and, with six fixes or fewer, leave out the secondary blocks (fx-few) to fit one sheet.'
    Assert-That ($print -match 'body\.exec \.lgrow,body\.drift \.lgrow\{[^}]*break-inside:avoid' -and $print -match 'table\.data tr[^{]*\{break-inside:avoid') 'Rows of a ledger and of a table should not split across sheets.'
    Assert-That ($print -notmatch 'body\.(exec|drift)[^{]*\{[^}]*position:\s*(sticky|fixed)' -and $print.Contains('body.exec table.data thead th,body.drift table.data thead th{position:static}')) 'Nothing should be sticky in print.'
    # one sheet for six fixes or fewer and two for up to ten: no footer line that could land alone on a sheet, and a new sheet for the second block when the run has more fixes
    Assert-That ($print.Contains('body.exec footer.page{display:none}') -and $print.Contains('body.exec:not(.fx-few) .xrest{break-before:page}')) 'The executive overview should print without its footer line (the identity line at the top says the same) and, with more than six fixes, start the second block on a new sheet.'
    Assert-That ($print -match 'body\.exec \.sevwhen[^{]*\.vform\{display:none\}' -and $print.Contains('body.exec .pxrow{display:none!important}') -and $print -match 'body\.exec \.prnote,body\.drift \.prnote\{display:block' -and $insightCss.Contains('.prnote{display:none}') -and $insightCss.IndexOf('.prnote{display:none}') -lt $insightCss.IndexOf('@media print')) 'The lines that say how much of a list prints are for the printed page only, and a row marked pxrow is left out of it however a later rule lays the list out.'
    Assert-That ($print -match 'body\.exec\.fx-few\{--t-xs:8pt;--t-sm:8\.5pt;--t-base:9pt;[^}]*line-height:1\.22\}') 'With six fixes or fewer the printed page should set its type a little smaller (never under 8 pt) and its leading a little tighter so that everything fits on one sheet.'
    Assert-That ($print.Contains('body.exec.fx-few #scope{margin:var(--s-2) 0 0;padding-top:var(--s-1)}')) 'With six fixes or fewer the scope line that closes the page should sit close under the last block (a long title or two must not push it onto a second sheet alone).'
    $nextRow = $DriftPrintRows + 1
    Assert-That ($print.Contains("body.drift table.data[data-limit] tbody tr:nth-child(n+$nextRow){display:none}") -and $print.Contains('body.drift table.data tr.xrow{display:none}') -and -not $insightCss.Contains('<<rows>>')) "The drift report should print the first $DriftPrintRows rows of a long table (the rule and the print line use the same number)."
    Assert-That ($print.Contains('body.drift section.panel>.lead{display:none}body.drift #glance>.lead{display:block}') -and $print.Contains('body.drift .tablewrap:not(:has(tbody tr:nth-child(n+9))){break-inside:avoid}') -and $print.Contains('body.exec .aboutcard,body.drift .aboutcard{display:none}')) 'The drift report should print compactly: the explanations left out except the first, short tables kept in one piece and no About card.'
    Assert-That ($print.Contains('body.drift td.wide{min-width:4.5rem}')) 'A wide cell of a printed drift table should keep a floor (the screen rule of 16rem is too wide for paper, and none lets the table squeeze a short word such as Warning into two lines).'
    Assert-That ($insightCss -match '(?s)\.xpair\{display:grid;grid-template-columns:minmax\(0,1fr\)\}' -and $insightCss.Contains('@media (min-width:1101px){') -and $insightCss.Contains('#top .fixlist{display:block;column-count:2')) 'On screen the executive overview should be one column and use two from 1101 px (the fix list needs display:block, because the base list is a grid and a grid ignores columns).'
    Assert-That ($insightCss.Contains('.xpair .tablewrap,body.drift .tablewrap{overflow-x:auto}')) 'A table in one of the two columns of the executive overview, and any table of the drift report, should scroll inside its wrapper: from 1101 px the base stylesheet stops clipping a table (for its sticky header), and a wide table would widen the page.'
    $screenCss = [regex]::Replace($insightCss, '(?s)@media print\{.*$', '')
    $literal = @([regex]::Matches($screenCss, '(?<prop>(?:padding|margin|gap|row-gap|column-gap)(?:-(?:top|right|bottom|left))?)\s*:\s*(?<val>[^;}]+)') | Where-Object { $_.Groups['val'].Value -match '(?<![\w-])\d+px' } | ForEach-Object { $_.Value })
    Assert-That ($literal.Count -eq 0) "The screen rules of the page stylesheet should space with the tokens, not pixel values (found $($literal -join ' | '))."

    # ---- 5: reflow at 320 px, and a long unbroken name
    $css = [regex]::Match($report, '(?s)<style>(.*?)</style>').Groups[1].Value
    Assert-That ($css.Contains('.filters>div{min-width:0;max-width:100%}') -and $css.Contains('.filters select{max-width:100%;text-overflow:ellipsis}') -and $css -match '@media \(max-width:480px\)\{\.filters>div\{flex:1 1 100%\}') 'The findings filters should be able to shrink and, below 480 px, stack one to a row.'
    Assert-That ($css -match '\.tablewrap\{position:relative;[^}]*overflow-x:auto\}') 'A scrolling table wrapper should be a positioned box, or its sticky header makes the page scroll sideways.'
    $appendix = $report.Substring($report.IndexOf("<section class='panel' id='appendix'>"))
    $legendTables = @([regex]::Matches($appendix, '<table class=.legendtbl(?: scoring-legend)?.'))
    $wrapped = @([regex]::Matches($appendix, "<div class=.tablewrap.><table class=.legendtbl(?: scoring-legend)?."))
    Assert-That ($legendTables.Count -ge 3 -and $wrapped.Count -eq $legendTables.Count) "Every legend table of the Appendix should sit in a scroll wrapper (found $($wrapped.Count) of $($legendTables.Count))."
    Assert-That ($css -match '\.legendtbl td,\.legendtbl th\{[^}]*overflow-wrap:anywhere' -and $css.Contains('.band .bnames{display:flex;justify-content:space-between;gap:var(--s-2)}')) 'The legend cells should wrap long words and the band names should fit a narrow screen.'
    $scoringLegend = [regex]::Match($appendix, '(?s)<h3>Severity, confidence and scoring</h3>\s*<div class="tablewrap"><table class="legendtbl scoring-legend"><tbody>(.*?)</tbody></table>').Groups[1].Value
    $scoringLabels = @([regex]::Matches($scoringLegend, '<th>(.*?)</th>') | ForEach-Object { $_.Groups[1].Value })
    Assert-That (($scoringLabels -join '|') -eq 'Severity|Confidence|Score|Risk ratings') 'Only the scoring legend should opt into whole-word label wrapping, including Risk ratings.'
    Assert-That ($css.Contains('.legendtbl.scoring-legend th{overflow-wrap:normal;word-break:normal}')) 'Scoring labels should retain their whole-word minimum width and wrap between words; descriptions retain anywhere wrapping.'
    foreach ($name in @('report.html', 'executive-overview.html', 'drift-report.html')) {
        $samplePath = Join-Path (Split-Path -Parent $toolsDir) "docs\sample-report\$name"
        $sampleHtml = [IO.File]::ReadAllText($samplePath)
        Assert-That ($sampleHtml.Contains('.legendtbl.scoring-legend th{overflow-wrap:normal;word-break:normal}')) "The published synthetic $name should carry the same scoring-label rule as the generator."
        if ($name -eq 'report.html') {
            Assert-That ($sampleHtml.Contains('<table class="legendtbl scoring-legend"><tbody>')) 'The published sample should apply the scoring-label rule to its scoring legend.'
        }
    }
    Assert-That ($css -match '\.sc-gap,\.sc-owner\{[^}]*overflow-wrap:anywhere' -and $insightCss -match '\.dh-title\{[^}]*overflow-wrap:anywhere') 'A long unbroken name should wrap in the Biggest gap column and in the title block.'
    $manualTable = [regex]::Match($report, "(?s)<section class='panel' id='manual'>.*?</section>").Value
    Assert-That ($manualTable.Contains("<div class='tablewrap'") -or $manualTable -notmatch '<table') 'A table on the Manual checks page should scroll inside its own wrapper.'

    # ---- hostile text in every document: the customer, the author and the titles of the biggest gaps
    $savedCustomer = $CustomerName; $savedBy = $PreparedBy
    try {
        $CustomerName = $evil.Script
        $PreparedBy = $evil.Handler
        $evilHist = Join-Path $root 'hostile'
        New-Item -ItemType Directory -Force -Path $evilHist | Out-Null
        Reset-InsightState; Add-InsightState; Add-InsightFinding -Hostile -Decision
        [void](Write-InsightRun -Dir (Join-Path $evilHist 'PPCS-Review-20261104-150000') -Started ([datetime]'2026-11-04T15:00:00'))
        Reset-InsightState; Add-InsightState; Add-InsightFinding -Better -Hostile -Decision
        $script:RunDrift = $true
        $evilNow = Join-Path $evilHist 'PPCS-Review-20261204-150000'
        try { [void](Write-InsightRun -Dir $evilNow -Started ([datetime]'2026-12-04T15:00:00')) } finally { $script:RunDrift = $false }
    }
    finally { $CustomerName = $savedCustomer; $PreparedBy = $savedBy }
    foreach ($file in 'report.html', 'executive-overview.html', 'drift-report.html') {
        $text = [System.IO.File]::ReadAllText((Join-Path $evilNow $file))
        foreach ($k in $evil.Keys) { Assert-That (-not $text.Contains($evil[$k])) "$file`: the raw $k payload should not appear." }
        Assert-That ($text -notmatch '(?i)<img\s' -and $text -notmatch '(?i)<script[^>]*>\s*window\.__pwn' -and @([regex]::Matches($text, '(?i)<[a-z][^>]*\son[a-z]+\s*=')).Count -eq 0) "$file`: no hostile element or event handler should be created."
        Assert-That (@(Get-InlineScript $text).Count -eq $(if ($file -eq 'report.html') { 2 } else { 1 })) "$file`: the number of inline scripts should be as it is for a clean run."
        Assert-That ($text.Contains('&lt;script&gt;window.__pwn=1&lt;/script&gt;')) "$file`: the hostile text should be shown, encoded."
    }
    $evilExec = [System.IO.File]::ReadAllText((Join-Path $evilNow 'executive-overview.html'))
    $evilDrift = [System.IO.File]::ReadAllText((Join-Path $evilNow 'drift-report.html'))
    Assert-That ($evilExec.Contains('<p class=''dh-title''>Executive overview for &lt;script&gt;window.__pwn=1&lt;/script&gt;</p>') -and $evilDrift.Contains('<p class=''dh-title''>Tenant configuration drift for &lt;script&gt;window.__pwn=1&lt;/script&gt;</p>')) 'The customer name in the title block should be encoded.'
    Assert-That ($evilExec.Contains('Prepared by &lt;img src=x onerror=alert(1)&gt;')) 'The author in the identity line should be encoded.'
    $evilReport = [System.IO.File]::ReadAllText((Join-Path $evilNow 'report.html'))
    Assert-That ($evilReport.Contains('&#39; onmouseover') -eq $false -and (@(Get-ScorecardRow $evilReport | Where-Object { $_.Gap.Contains('&lt;') }).Count -ge 1)) 'The titles of the biggest gaps should be encoded in the report.'
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force } }

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'The Scorecard, the executive overview and the drift report are laid out as expected.'
