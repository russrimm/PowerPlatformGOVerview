<#
.SYNOPSIS
    Checks that report.html shows each section as its own page with a Next topic link.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), writes reports from made-up findings and checks that:
      1. every section of the report is wrapped in its own page, in the same order as the navigation bar, and every optional section
         (Since last run, Accepted risks, Usage, Agents, Environments) is in the navigation bar and the pages only when it has content;
      2. every page except the first links to the previous page, every page except the last links to the next page in navigation order,
         and the last page has no Next link;
      3. every in-page link (finding links, area links, section links) points to an element that is inside one of the pages;
      4. the pages are hidden only when JavaScript is running (the page stays stacked without it), printing shows every page and hides
         the Previous and Next links, and the page respects reduced motion;
      5. the script in the report has valid syntax (when Node.js is installed);
      6. a report written with redaction on keeps the same pages.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.

.PARAMETER KeepReportPath
    Folder to write the full report to (and keep) so you can open it in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-ReportPaging.ps1

.EXAMPLE
    .\tools\Test-ReportPaging.ps1 -KeepReportPath C:\Temp\paging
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

# The two functions that reach the network: every call answers with nothing.
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    if ($TimeoutSec -le 0) { throw 'Expected a positive API request timeout.' }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

function Get-AgentRow {
    param([string]$Name, [string]$Id)
    [pscustomobject]@{ Agent = $Name; Id = $Id; Environment = 'Contoso Prod'; EnvironmentId = 'e1'; Owner = ''; CreatedIn = ''; Harness = ''; Orchestration = ''; Auth = 'None'; Channels = 'Demo website'; LastPublished = '2026-01-01'; Created = ''; ViewerUsers = 0; ViewerGroups = 0; EntireTenant = $true; EditorUsers = 0; EditorGroups = 0; WebSearch = $false; Quarantined = $false; IsManagedSolution = $null; Ops = @() }
}

# $Full fills every optional section of the report; without it only the sections every run has are written.
function Initialize-TestState {
    param([switch]$Full, [string]$Variant = 'A')
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:OwnerLookupFailed = $false
    $script:Usage.Clear(); $script:AgentView = @(); $script:EnvMap = @{}; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @()
    $dv = if ($Variant -eq 'A') { 'Pass' } else { 'Fail' }
    Add-Finding -Id '2.4' -Title 'Environment creation' -Status $dv -Severity Critical -Value 'Anyone can create environments' -Recommendation 'Limit environment creation to administrators.' -Evidence @([pscustomobject]@{ Setting = 'Environment creation'; Value = 'Everyone' })
    Add-Finding -Id '4.3' -Title 'Default group for new connectors: Business' -Status Warning -Severity High -Recommendation 'Move the default group to Non-business.'
    Add-Finding -Id '9.4' -Title 'Agents with no authentication' -Status Warning -Severity High -Recommendation 'Require sign-in.' -Evidence @([pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Auth = 'None' })
    Add-Finding -Id '5.1' -Title 'Conditional Access' -Status Unavailable -Severity High -Detail 'HTTP 403: denied'
    Add-Finding -Id '3.2' -Title 'Environment inventory' -Status Info -Value '3 environments'
    # The Start here and Scorecard sections link to the findings of each area, so every area needs one.
    foreach ($t in 1, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    if (-not $Full) { return }
    $script:AgentView = @(Get-AgentRow 'HR Bot' 'a1')
    $script:EnvMap = @{ 'e1' = [pscustomobject]@{ Id = 'e1'; Name = 'Contoso Prod'; Type = 'Production'; CreatedById = ''; CreatedAt = '2025-01-01'; Url = ''; DataverseId = ''; SecurityGroupId = ''; GroupId = ''; Group = ''; IsManaged = $false; Apps = 3; Flows = 5; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates' } }
    Add-UsageList -Key 'TopAgents' -Title 'Most used agents' -Note 'By Copilot credits.' -Rows @([pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Owner = 'Jane Doe'; CreditsConsumed = 120 }) -Metric 'CreditsConsumed' -Group 'top'
    Add-UsageList -Key 'UnusedApps' -Title 'Apps nobody opened' -Note 'No use in the look-back period.' -Rows @([pscustomobject]@{ Name = 'Old app'; Environment = 'Contoso Prod'; Owner = 'Jane Doe'; LastAccessed = '2025-01-01'; Users30d = 0 }) -Metric 'Users30d' -Group 'unused'
    $script:ExceptionsLoaded = $true
}

function Get-PageInfo {
    param([string]$Html)
    $marks = @([regex]::Matches($Html, "<div class='rpage' data-page='([^']+)'>"))
    $end = $Html.IndexOf('</main>')
    $pages = @()
    for ($i = 0; $i -lt $marks.Count; $i++) {
        $to = if ($i -lt $marks.Count - 1) { $marks[$i + 1].Index } else { $end }
        $pages += [pscustomobject]@{ Id = $marks[$i].Groups[1].Value; Html = $Html.Substring($marks[$i].Index, $to - $marks[$i].Index) }
    }
    $nav = [regex]::Match($Html, "(?s)<nav class='top'.*?</nav>").Value
    $navLinks = @([regex]::Matches($nav, "<a href='#([^']+)'>([^<]*)</a>") | ForEach-Object { [pscustomobject]@{ Id = $_.Groups[1].Value; Label = $_.Groups[2].Value } })
    [pscustomobject]@{ Pages = $pages; Nav = $navLinks; Main = $Html.Substring($Html.IndexOf('<main'), $end - $Html.IndexOf('<main')) }
}

function Test-PagedReport {
    param([string]$Name, [string]$Html, [string[]]$Expected)
    $info = Get-PageInfo $Html
    $pageIds = @($info.Pages | ForEach-Object { $_.Id })
    $navIds = @($info.Nav | ForEach-Object { $_.Id })
    Assert-That ($pageIds -join ',' -eq ($Expected -join ',')) "$Name`: the pages should be $($Expected -join ', ') in this order (found $($pageIds -join ', '))."
    Assert-That ($navIds -join ',' -eq ($pageIds -join ',')) "$Name`: the navigation bar links ($($navIds -join ', ')) should be the pages in the same order ($($pageIds -join ', '))."
    for ($i = 0; $i -lt $info.Pages.Count; $i++) {
        $p = $info.Pages[$i]
        Assert-That ([regex]::Matches($p.Html, "<section class='panel' id='$($p.Id)'>").Count -eq 1) "$Name`: page $($p.Id) should hold exactly one section with the same ID."
        $nextLinks = @([regex]::Matches($p.Html, "<a class='pager-next' rel='next' href='#([^']+)'><span class='k'>Next topic</span><span class='t'>([^<]*)"))
        $prevLinks = @([regex]::Matches($p.Html, "<a class='pager-prev' rel='prev' href='#([^']+)'><span class='k'>Previous topic</span>"))
        if ($i -lt $info.Pages.Count - 1) {
            Assert-That ($nextLinks.Count -eq 1 -and $nextLinks[0].Groups[1].Value -eq $info.Pages[$i + 1].Id) "$Name`: page $($p.Id) should have one Next link to $($info.Pages[$i + 1].Id)."
            Assert-That ($nextLinks.Count -eq 1 -and $nextLinks[0].Groups[2].Value -eq $info.Nav[$i + 1].Label) "$Name`: the Next link on $($p.Id) should name the topic the navigation bar calls $($info.Nav[$i + 1].Label)."
        }
        else { Assert-That ($nextLinks.Count -eq 0) "$Name`: the last page ($($p.Id)) should have no Next link." }
        if ($i -gt 0) { Assert-That ($prevLinks.Count -eq 1 -and $prevLinks[0].Groups[1].Value -eq $info.Pages[$i - 1].Id) "$Name`: page $($p.Id) should have one Previous link to $($info.Pages[$i - 1].Id)." }
        else { Assert-That ($prevLinks.Count -eq 0) "$Name`: the first page ($($p.Id)) should have no Previous link." }
        Assert-That ($p.Html -notmatch "class='rpage'[^>]*hidden") "$Name`: page $($p.Id) should not be hidden in the markup, so the page stays readable without JavaScript."
    }
    # Every in-page link must reach an element inside a page, so the report can switch to that page first.
    $ids = @([regex]::Matches($info.Main, " id='([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    $targets = @([regex]::Matches($info.Main, "href='#([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    $missing = @($targets | Where-Object { $ids -notcontains $_ })
    Assert-That ($missing.Count -eq 0) "$Name`: these in-page links point to nothing inside the pages: $($missing -join ', ')."
    Assert-That ($targets.Count -gt 0) "$Name`: the report should contain in-page links to check."
    return $info
}

$root = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-paging-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
try {
    # ---- 1 to 4: a full report (with an earlier run to compare with, usage, agents, environments and accepted risks)
    $BaselinePath = ''
    $ExceptionsPath = 'exceptions.csv'
    Initialize-TestState -Full -Variant A
    $first = Join-Path $root 'run-1'
    [void](Write-Report -Dir $first -Started (Get-Date).AddDays(-1))
    Initialize-TestState -Full -Variant B
    $BaselinePath = $first
    $full = Join-Path $root 'run-2'
    $htmlPath = Write-Report -Dir $full -Started (Get-Date)
    $BaselinePath = ''
    $html = [System.IO.File]::ReadAllText($htmlPath)
    $order = @('summary', 'changes', 'starthere', 'roadmap', 'accepted', 'scorecard', 'usage', 'agents', 'environments', 'findings', 'manual', 'appendix')
    $info = Test-PagedReport -Name 'Full report' -Html $html -Expected $order
    Assert-That (@($info.Nav).Count -eq $order.Count) 'The navigation bar should list only the pages, not the other report files.'
    $extra = [regex]::Matches([regex]::Match($html, "(?s)<nav class='top'.*?</nav>").Value, "<a class='pg' href='([^']+\.html)'") | ForEach-Object { $_.Groups[1].Value }
    Assert-That ($extra -contains 'executive-overview.html') 'The navigation bar should still link to the executive overview.'
    Assert-That ($html -notmatch "pager-next' rel='next' href='[^#]") 'The Next link should never leave the report (the other report files are not part of the page order).'

    Assert-That ($html -match [regex]::Escape("<script>document.documentElement.className+=' js'</script>")) 'The head should mark the page as JavaScript-enabled before the first paint.'
    Assert-That ($html.Contains('html.js .rpage{display:none}') -and $html.Contains('html.js .rpage.on{display:block}')) 'Pages should be hidden only when the js class is set.'
    Assert-That ($html -notmatch '(?<!html\.js )\.rpage\{display:none') 'A page should never be hidden without the js class.'
    Assert-That ($html.Contains('html:not(.js) nav.pager{display:none}')) 'Without JavaScript the Previous and Next links should be hidden.'
    $print = [regex]::Match($html, '(?s)@media print\{.*?\}\}').Value
    Assert-That ($print.Contains('html.js .rpage{display:block!important}')) 'Printing should show every page.'
    Assert-That ($print.Contains('nav.pager{display:none!important}') -and $print.Contains('nav.top,')) 'Printing should hide the navigation bar and the Previous and Next links.'
    Assert-That ($html -match '@media \(prefers-reduced-motion:reduce\)\{html\{scroll-behavior:auto\}') 'The report should turn smooth scrolling off for reduced motion.'
    Assert-That ($html.Contains("aria-current") -and $html.Contains("id='pageStatus' role='status' aria-live='polite'")) 'The active link should get aria-current and a polite status region should announce the page.'
    Assert-That ($html.Contains("<nav class='top' aria-label='Report sections'>")) 'The navigation bar should be a labelled landmark.'
    Assert-That ($html.Contains("addEventListener('hashchange'") -and $html.Contains("history.scrollRestoration='manual'")) 'The script should follow the URL hash (Back, Forward, reload) and scroll to the top of the new page itself.'
    Assert-That ($html -match "id='visCount'" -and ([regex]::Match($info.Pages[9].Html, "id='q'").Success)) 'Search and filters should live on the All findings page, where every finding is.'

    # ---- 5: the script is valid JavaScript
    $node = Get-Command node -ErrorAction SilentlyContinue
    if ($node) {
        $scripts = @([regex]::Matches($html, '(?s)<script>(.*?)</script>') | ForEach-Object { $_.Groups[1].Value })
        $jsFile = Join-Path $root 'report.js'
        [System.IO.File]::WriteAllText($jsFile, $scripts[$scripts.Count - 1], (New-Object System.Text.UTF8Encoding($false)))
        $out = & $node.Source --check $jsFile 2>&1
        Assert-That ($LASTEXITCODE -eq 0) "The report script should be valid JavaScript: $out"
    }
    else { Write-Warning 'Node.js was not found, so the JavaScript syntax check was skipped.' }

    # ---- 1 again: a run with no optional section still pages the sections that exist
    Initialize-TestState -Variant A
    $min = Join-Path $root 'run-minimal'
    $minHtml = [System.IO.File]::ReadAllText((Write-Report -Dir $min -Started (Get-Date)))
    [void](Test-PagedReport -Name 'Minimal report' -Html $minHtml -Expected @('summary', 'starthere', 'roadmap', 'scorecard', 'findings', 'manual', 'appendix'))

    # ---- 6: redaction keeps the pages
    Initialize-TestState -Full -Variant A
    $script:Redaction.Active = $true
    try {
        $red = Join-Path $root 'run-redacted'
        $redHtml = [System.IO.File]::ReadAllText((Write-Report -Dir $red -Started (Get-Date)))
    }
    finally { $script:Redaction.Active = $false }
    [void](Test-PagedReport -Name 'Redacted report' -Html $redHtml -Expected @('summary', 'starthere', 'roadmap', 'accepted', 'scorecard', 'usage', 'agents', 'environments', 'findings', 'manual', 'appendix'))
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force } }

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'The report shows each section as its own page, as expected.'
