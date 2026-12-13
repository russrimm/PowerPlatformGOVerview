#requires -Version 7.0
<#
.SYNOPSIS
    Checks the global behavior of the report: print, find in page, accessibility, copying and the hero, without a tenant.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), writes reports from made-up findings (one of them with hostile text) and checks that:
      1. find in page: an inactive page is hidden until found by the script (never display:none), a match (beforematch) shows its page, the markup of a page is never hidden
         (so without JavaScript every page is stacked) and the report keeps exactly two inline scripts, each covered by the Content-Security-Policy, in every file;
      2. print: @page margins (no fixed paper size) and the page number in the margin, black on white, no navigation, controls, pager or search boxes, repeating table headers,
         break rules, no sticky positioning, one identity line per page, Print this page and Print everything only with JavaScript, details opened for print and restored afterwards;
      3. accessibility: one focus ring (3 px, 2 px offset) and no other, filter chips that are toggle buttons with a named group, "Showing N of M" in a status region, forced-colors
         and prefers-contrast rules, reduced motion still honored;
      4. copying: a visible "Copied" and an announcement, Copy link and Copy as ticket on every finding and on the top fixes, the ticket text built only from text the page holds
         (never markup, no network), hostile text that stays text, and the selectable fallback when copying is refused;
      5. keyboard: / goes to the search box of the page and Escape clears it, nothing else;
      6. the hero is a kicker, the customer name and one meta line, with the short tenant ID (never a piece of a real ID in a redacted run), and the executive overview and the drift
         report carry the same hero, tokens and print rules.
    It runs the generated JavaScript in Node.js (a small DOM stand-in, no packages, no network) when Node.js is installed. It exits with code 1 when anything is wrong. It runs in CI.

.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-ReportPolish.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$tenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'
$script:Auth.TenantGuid = $tenantGuid
$script:Auth.User = 'jane.doe@contoso.example'
$CustomerName = 'Contoso Energy'
$PreparedBy = 'jane.doe@contoso.example'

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

$hostileTitle = '<script>alert(1)</script> "quoted" & ''single'''
$hostileValue = '<img src=x onerror=alert(2)> Anyone can create environments'
$hostileAction = 'Limit it. "><svg onload=alert(3)> Second sentence.'
function Initialize-TestState {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:OwnerLookupFailed = $false
    $script:Usage.Clear(); $script:AgentView = @(); $script:EnvMap = @{}; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @()
    Add-Finding -Id '2.4' -Title $hostileTitle -Status Fail -Severity Critical -Value $hostileValue -Recommendation $hostileAction -Evidence @([pscustomobject]@{ Setting = '<b>Environment creation</b>'; Value = 'Everyone' })
    Add-Finding -Id '4.3' -Title 'Default group for new connectors: Business' -Status Warning -Severity High -Recommendation 'Move the default group to Non-business.'
    Add-Finding -Id '9.4' -Title 'Agents with no authentication' -Status Warning -Severity High -Recommendation 'Require sign-in.' -Evidence @([pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; Auth = 'None' })
    Add-Finding -Id '5.1' -Title 'Conditional Access' -Status Unavailable -Severity High -Detail 'HTTP 403: denied'
    Add-Finding -Id '3.2' -Title 'Environment inventory' -Status Info -Value '3 environments'
    foreach ($t in 1, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    $script:AgentView = @([pscustomobject]@{ Agent = 'HR Bot'; Id = 'a1'; Environment = 'Contoso Prod'; EnvironmentId = 'e1'; Owner = ''; CreatedIn = ''; Harness = ''; Orchestration = ''; Auth = 'None'; Channels = 'Demo website'; LastPublished = '2026-01-01'; Created = ''; ViewerUsers = 0; ViewerGroups = 0; EntireTenant = $true; EditorUsers = 0; EditorGroups = 0; WebSearch = $false; Quarantined = $false; IsManagedSolution = $null; Ops = @() })
    $script:EnvMap = @{ 'e1' = [pscustomobject]@{ Id = 'e1'; Name = 'Contoso Prod'; Type = 'Production'; CreatedById = ''; CreatedAt = '2025-01-01'; Url = ''; DataverseId = ''; SecurityGroupId = ''; GroupId = ''; Group = ''; IsManaged = $false; Apps = 3; Flows = 5; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates' } }
    Add-UsageList -Key 'UnusedApps' -Title 'Apps nobody opened' -Note 'No use in the look-back period.' -Rows @([pscustomobject]@{ Name = 'Old app'; Environment = 'Contoso Prod'; Owner = 'Jane Doe'; LastAccessed = '2025-01-01'; Users30d = 0 }) -Metric 'Users30d' -Group 'unused'
}

$root = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-polish-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
try {
    # ---- the reports: two runs side by side (so the drift report and the executive overview exist), then a redacted run
    $BaselinePath = ''
    $ExceptionsPath = ''
    Initialize-TestState
    $first = Join-Path $root 'run-1'
    [void](Write-Report -Dir $first -Started (Get-Date).AddDays(-1))
    Initialize-TestState
    $full = Join-Path $root 'run-2'
    $htmlPath = Write-Report -Dir $full -Started (Get-Date)
    $html = [System.IO.File]::ReadAllText($htmlPath)
    $docs = [ordered]@{ 'report.html' = $html }
    foreach ($name in 'executive-overview.html', 'drift-report.html') {
        $p = Join-Path $full $name
        Assert-That (Test-Path -LiteralPath $p) "$name should be written next to report.html."
        if (Test-Path -LiteralPath $p) { $docs[$name] = [System.IO.File]::ReadAllText($p) }
    }
    $css = [regex]::Match($html, '(?s)<style>(.*?)</style>').Groups[1].Value
    $js = Get-ReportJs

    # ---- 1. find in page and the two scripts
    Assert-That ($js.Contains("p.setAttribute('hidden','until-found')") -and $js.Contains("p.removeAttribute('hidden')")) 'The script should hide an inactive page with hidden=until-found and show the active one.'
    Assert-That ($js.Contains("addEventListener('beforematch'")) 'A page hidden until found should be shown when the browser finds text on it (beforematch).'
    Assert-That ($js.Contains("history.replaceState(null,'','#'+p.getAttribute('data-page'))")) 'A match on another page should write that page to the address, as a link would.'
    Assert-That ($html -notmatch "class='rpage'[^>]*hidden" -and $html.Contains('html:not(.js) .jsonly{display:none}')) 'The markup of a page is never hidden, so without JavaScript every page is stacked and the controls that need JavaScript are not shown.'
    Assert-That ($css -notmatch '\.rpage\[hidden[^\]]*\]\{[^}]*display:none') 'No rule should turn a page hidden until found into display:none, which Ctrl+F cannot search.'
    Assert-That ($js.Contains("var pending=null") -and $js.Contains('pending===pg')) 'A link to another page should scroll and focus after the page is shown, not be taken over by the find handler.'
    foreach ($name in $docs.Keys) {
        $t = $docs[$name]
        $inline = @([regex]::Matches($t, '(?is)<script\b[^>]*>(.*?)</script>'))
        # report.html has the marker script and the report script; the executive overview and the drift report have the report script only (they do not switch pages).
        $expected = if ($name -eq 'report.html') { 2 } else { 1 }
        Assert-That ($inline.Count -eq $expected) "$name should keep exactly $expected inline script(s) (found $($inline.Count))."
        $csp = [regex]::Match($t, '<meta http-equiv="Content-Security-Policy" content="([^"]*)">')
        Assert-That $csp.Success "$name should carry a Content-Security-Policy."
        if ($csp.Success) {
            $sha = [System.Security.Cryptography.SHA256]::Create()
            foreach ($sc in $inline) {
                $norm = $sc.Groups[1].Value.Replace("`r`n", "`n").Replace("`r", "`n")
                $hash = "'sha256-" + [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($norm))) + "'"
                Assert-That $csp.Groups[1].Value.Contains($hash) "$name`: the policy should hold the hash of every inline script ($hash)."
            }
            $sha.Dispose()
            Assert-That ($csp.Groups[1].Value -match "default-src 'none'" -and $csp.Groups[1].Value -notmatch 'unsafe-eval|script-src[^;]*unsafe-inline|connect-src') "$name`: the policy should block everything but the two scripts."
        }
        Assert-That ($t -notmatch '(?i)\son[a-z]+\s*=\s*["'']') "$name`: no tag should carry an event handler attribute."
    }

    # ---- 2. print
    Assert-That ($css -match '@page\{margin:\d+mm') 'The report should set page margins with @page.'
    Assert-That ($css -notmatch '@page\{[^}]*size:') 'No fixed paper size: the page size is the reader''s choice (Letter or A4).'
    Assert-That ($css.Contains('@bottom-right{content:"Page " counter(page) " of " counter(pages)')) 'Each printed sheet should say its page number (margin box, ignored by a browser that does not draw it).'
    $print = [regex]::Match($css, '(?s)@media print\{.*?\}\}').Value
    Assert-That ($print.Contains('--ink:#000') -and $print.Contains('--bg:#fff') -and $print.Contains('--hero:#fff')) 'Print should be black on white (the tokens are set again, so a dark color scheme never prints dark).'
    Assert-That ($print.Contains('.skip,nav.pager,.jsonly,.tools,') -and $print.Contains('.filters') -and $print.Contains('.regq') -and $print.Contains('.acts')) 'Print should hide the skip link, the pager, the controls, the search boxes and the copy buttons.'
    Assert-That ($print.Contains('table.data thead{display:table-header-group}') -and $print.Contains('table.data thead th{position:static')) 'Table headers should repeat on every sheet and never be sticky in print.'
    Assert-That ($print.Contains('nav.top{position:static') -and $print -notmatch 'position:sticky') 'Nothing should be sticky in print.'
    Assert-That ($print.Contains('h2,h3,h4,.lg-title') -and $print.Contains('break-after:avoid')) 'Headings should stay with what follows them.'
    Assert-That ($print.Contains('.lgrow') -and $print.Contains('.f-top') -and $print.Contains('.callout') -and $print.Contains('.stack,.mbar') -and $print.Contains('break-inside:avoid') -and $print.Contains('table.data tr{break-inside:avoid}')) 'Ledger rows, finding headers, callouts, bars and table rows should not break across sheets.'
    Assert-That ($print.Contains('body[data-print=page] .rpage:not(.on){display:none!important}')) 'Print this page should print only the page that is shown.'
    Assert-That ($print.Contains('.rpage[hidden]{display:block!important;content-visibility:visible!important')) 'Print everything should show a page that is hidden until found.'
    Assert-That ($print -match '\.printid\{display:block' -and $css -match '(?m)^\.printid\{display:none\}') 'The identity line is hidden on screen and shown in print.'
    Assert-That ($print.Contains('button.more:after{content:"Showing the first rows only.')) 'A table that print shows in part should say so.'
    Assert-That ($print.Contains('table.data td.wide,table.data td.brk{overflow-wrap:anywhere}')) 'A cell with a long unbreakable word should break it in print (a table wider than the sheet shrinks the whole printed report).'
    $brkTable = Format-HtmlTable -Rows @([pscustomobject]@{ Name = 'Short'; Op = 'ExecutePassThroughNativeQuery_V2'; Note = '<img src=x onerror=alert(5)> some_unbroken_identifier' }) -Columns @('Name', 'Op', 'Note')
    Assert-That ($brkTable.Contains('<td>Short</td>') -and $brkTable.Contains("<td class='brk'>ExecutePassThroughNativeQuery_V2</td>") -and $brkTable.Contains("<td class='brk'>&lt;img") -and $brkTable -notmatch '<img') 'Only a cell with a word of 14 characters or more is marked to break, and its text stays encoded.'
    Assert-That ($print.Contains('.cols3>.col:nth-child(2){grid-column:1/-1;grid-row:2')) 'The three Summary columns should print as two side by side with the list of fixes full width under them.'
    Assert-That ($print -notmatch 'font-size:\s*[\d.]+(px)' -and $print -notmatch 'font-size:\s*\.[0-7]\d*rem') 'Print type should come from the type scale (8.5 pt at the smallest), never a fixed small size.'
    $pages = @([regex]::Matches($html, "<div class='rpage' data-page='([^']+)'>(.{0,40})"))
    Assert-That ($pages.Count -ge 5 -and @($pages | Where-Object { $_.Groups[2].Value -like '<p class=''printid''>*' }).Count -eq $pages.Count) 'Every page should start with its identity line.'
    $printId = [regex]::Match($html, "<p class='printid'>(.*?)</p>").Groups[1].Value
    Assert-That ($printId -match 'Contoso Energy' -and $printId -match 'Tenant <span title=''5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35''>5d2f7a1c</span>' -and $printId -match 'Run \d{4}-\d{2}-\d{2} \d{2}:\d{2}' -and $printId -match "v$([regex]::Escape($ScriptVersion))" -and $printId -match 'Confidential') 'The identity line should name the customer, the short tenant ID, the run date, the script version and Confidential.'
    $tools = [regex]::Match($html, "<div class='tools' hidden>.*?</div>").Value
    Assert-That ($tools.Contains("id='printPageBtn'>Print this page</button>") -and $tools.Contains("id='printBtn'>Print everything</button>")) 'The header should offer Print this page and Print everything, and only with JavaScript (hidden in the markup, shown by the script).'
    Assert-That ($css.Contains('nav.top .tools[hidden]{display:none}') -and $js.Contains('$$(''.tools[hidden]'').forEach(function(t){t.hidden=false})')) 'Without JavaScript the print buttons should not be shown (the browser''s own Print prints everything).'
    Assert-That ($js.Contains("printAs('page')") -and $js.Contains("printAs('all')") -and $js.Contains("document.body.setAttribute('data-print',mode)") -and $js.Contains("document.body.removeAttribute('data-print')")) 'The print buttons should set data-print on the body and afterprint should clear it.'
    Assert-That ($js.Contains("pb.textContent='Print'") -and $js.Contains('if(!pages.length)')) 'A file that is one page (the executive overview, the drift report) should have a single Print.'
    Assert-That ($js.Contains("details.ctl,dd.def>details") -and $js.Contains("addEventListener('beforeprint'") -and $js.Contains("addEventListener('afterprint'")) 'Details should be opened for print (except the definitions that repeat the Appendix) and restored afterwards.'

    # ---- 3. accessibility
    $ring = [regex]::Matches($css, ':where\(a,button,input,select,textarea,summary,\[tabindex\]\):focus-visible\{outline:3px solid var\(--focus\);outline-offset:2px\}')
    Assert-That ($ring.Count -eq 1) 'There should be one focus ring for everything focusable: 3 px, 2 px offset.'
    $outlines = @([regex]::Matches($css, '(?<sel>[^{}]+)\{[^{}]*?\boutline(?:-width)?\s*:\s*(?<val>[^;}]+)') | Where-Object { $_.Groups['val'].Value.Trim() -ne 'none' -and $_.Groups['sel'].Value -notmatch 'tr\.sel|:focus-visible' })
    Assert-That ($outlines.Count -eq 0) "No other rule should draw its own focus outline (found $((@($outlines | ForEach-Object { $_.Groups['sel'].Value.Trim() }) | Select-Object -First 3) -join ' | '))."
    Assert-That ($js.Contains("x.setAttribute('aria-pressed',on?'true':'false')") -and $js.Contains("setAttribute('role','group')") -and $js.Contains("setAttribute('aria-label',l.textContent.trim())")) 'The filter chips should be toggle buttons (aria-pressed) in named groups.'
    Assert-That ($html -match "<span class='regcount' id='[^']+' role='status'>" -and $js.Contains('$$(''.pcount,#visCount'').forEach(function(c){c.setAttribute(''role'',''status'')})')) 'Showing N of M should be a status region.'
    Assert-That ($html.Contains("id='pageStatus' role='status' aria-live='polite'") -and $js.Contains("a.setAttribute('aria-current','page')")) 'The current page should be announced and marked.'
    Assert-That ($js.Contains('focusOn($(''h2'',pg))')) 'The heading of a new page should take focus.'
    $forced = [regex]::Match($css, '(?s)@media \(forced-colors:active\)\{.*?\}\}').Value
    Assert-That ($forced.Contains('Highlight') -and $forced.Contains('CanvasText') -and $forced.Contains('GrayText') -and $forced.Contains('forced-color-adjust:none') -and $forced.Contains('.chipbtn[aria-pressed=true]') -and $forced.Contains('.band') -and $forced.Contains('.stack')) 'A forced-colors block should keep chips, toggles, bars and the maturity scale distinguishable with system colors.'
    Assert-That ($css.Contains('@media (prefers-contrast:more){') -and $css -match '@media \(prefers-contrast:more\) and \(prefers-color-scheme:dark\)') 'A prefers-contrast block should strengthen borders and text in both color schemes.'
    Assert-That ($css -match '@media \(prefers-reduced-motion:reduce\)\{html\{scroll-behavior:auto\}') 'Reduced motion should still be honored.'
    Assert-That ($css.Contains('.chipbtn[aria-pressed=true]:before{content:"\2713"')) 'A pressed toggle should say so with a glyph, not only with a color.'

    # ---- 4. copying: markup
    $cards = @([regex]::Matches($html, "<article class='finding [^']*' id='(f-F\d+)'.*?</header>"))
    Assert-That ($cards.Count -ge 10) 'The test report should hold findings.'
    $bad = @($cards | Where-Object { $_.Value -notmatch "<a class='perma ghost' href='#$($_.Groups[1].Value)'" -or $_.Value -notmatch "<button type='button' class='ghost ticket' data-ticket='$($_.Groups[1].Value)'" })
    Assert-That ($bad.Count -eq 0) 'Every finding should have Copy link and Copy as ticket for itself.'
    Assert-That (@([regex]::Matches($html, "class='acts jsonly'")).Count -ge $cards.Count -and $html -notmatch "data-ticket='(?!f-F\d+')") 'The copy controls need JavaScript, and a ticket button points at a finding by its key only.'
    $labels = @([regex]::Matches($html, "aria-label='Copy (?:as ticket|link to finding)[^']*'") | ForEach-Object { $_.Value })
    Assert-That ($labels.Count -ge 2 * $cards.Count -and @($labels | Where-Object { $_ -notmatch "^aria-label='Copy (as ticket: finding|link to finding) [\d.]+'$" }).Count -eq 0) 'The accessible name of a copy control should hold its visible words and the check ID only.'
    $fix = [regex]::Match($html, "<ol class='fixlist'>.*?</ol>").Value
    $fixButtons = @([regex]::Matches($fix, "<button type='button' class='ghost ticket' data-ticket='f-F\d+'"))
    $fixItems = @([regex]::Matches($fix, '<li>'))
    Assert-That ($fixItems.Count -ge 1 -and $fixItems.Count -le 5 -and $fixButtons.Count -eq $fixItems.Count) 'Each of the top fixes on the Summary should have Copy as ticket.'
    Assert-That ($html -match "<p class='rec'>" -and $html -match "data-owner='[^']*' data-effort='[^']*'") 'A finding should carry its action, owner and effort where the ticket can read them.'
    # hostile text stays text
    Assert-That ($html -notmatch '<script>alert' -and $html -notmatch '<img src=x onerror' -and $html -notmatch '<svg onload' -and $html -notmatch '<b>Environment creation</b>') 'Hostile text should never reach the markup as markup.'
    Assert-That ($html.Contains('&lt;script&gt;alert(1)&lt;/script&gt;')) 'Hostile text should be shown encoded.'
    $dataAttrs = @([regex]::Matches($html, "\sdata-[a-z-]+='([^']*)'") | ForEach-Object { $_.Groups[1].Value })
    Assert-That (@($dataAttrs | Where-Object { $_ -match '[<>"&]' -and $_ -notmatch '&amp;|&lt;|&gt;|&quot;|&#' }).Count -eq 0 -and @($dataAttrs | Where-Object { $_ -match 'alert|onerror|onload' }).Count -eq 0) 'A data attribute should hold no tenant text that was not encoded (the copy controls read the card''s text, not an attribute).'
    Assert-That ($js -notmatch 'innerHTML|outerHTML|insertAdjacentHTML|document\.write|eval\(|new Function|setTimeout\(["'']|setInterval\(["'']') 'The report script must not build HTML from data or run strings as code.'
    Assert-That ($js -notmatch 'fetch\(|XMLHttpRequest|sendBeacon|WebSocket|importScripts|new Image|\.src\s*=') 'Copying must not use the network.'
    Assert-That ($js.Contains("flash(b,'Copied')") -and $js.Contains("flash(a,'Copied')") -and $js.Contains("flash(b,'Copy failed - select the text')") -and $js.Contains('function say(t)')) 'Every copy should show Copied for a moment and announce it, and a refused copy should say so.'

    # ---- 6. the hero
    $hero = [regex]::Match($html, "(?s)<header class='hero'>.*?</header>").Value
    Assert-That ($hero -match "<p class='sub'><b>GOVerview</b> <span class='kd'>" -and $hero -match '<h1>Contoso Energy</h1>' -and @([regex]::Matches($hero, "<div class='meta'>")).Count -eq 1) 'The hero should be a kicker, the customer name and one meta line.'
    $meta = [regex]::Match($hero, "(?s)<div class='meta'>.*?</div>").Value
    Assert-That ($meta -match '<b>Run</b>\d{4}-\d{2}-\d{2} \d{2}:\d{2}' -and $meta -match '<b>Prepared by</b>jane\.doe@contoso\.example' -and $meta -match "<b>Script</b>v$([regex]::Escape($ScriptVersion))" -and $meta -match "<b>Tenant</b><span class='tid' title='$tenantGuid'>5d2f7a1c<span class='tidx'>-3b84-4e6d-9a10-c47e8b2f6d35</span></span>") 'The meta line should hold the run date, who prepared the report, the script version and the short tenant ID with the whole ID in the tooltip.'
    Assert-That ($css.Contains('.hero h1{margin:2px 0;font-size:var(--t-lg)') -and $css.Contains('.hero{background:var(--hero);color:#e8f0fa;padding:var(--s-3) 0}')) 'The hero should be compact (24 px name, 12 px padding).'
    Assert-That ($hero -match "<div class='conf'>Confidential: " -and $meta -match "<span class='pill cf' aria-hidden='true'>Confidential</span>") 'The notice should be a box on a wide screen and a badge on a narrow one.'
    foreach ($name in 'executive-overview.html', 'drift-report.html') {
        if (-not $docs.Contains($name)) { continue }
        $t = $docs[$name]
        $h = [regex]::Match($t, "(?s)<header class='hero'>.*?</header>").Value
        Assert-That ($h -match "<div class='meta'><span><b>Run</b>" -and $h -match "<span class='tid' title='$tenantGuid'>5d2f7a1c" -and $h -notmatch 'Access</b>') "$name should have the same compact hero."
        $c = [regex]::Match($t, '(?s)<style>(.*?)</style>').Groups[1].Value
        Assert-That ($c.Contains($ring[0].Value) -and $c.Contains('@media (forced-colors:active){') -and $c.Contains('@media (prefers-contrast:more){') -and $c.Contains('@page{margin:') -and $c.Contains('@media print{')) "$name should carry the same focus ring, forced-colors, contrast and print rules."
        Assert-That ($t.Contains("id='printBtn'") -and $t.Contains("id='printPageBtn'") -and $t -match "<div class='tools' hidden>" -and $t -notmatch "class='rpage'") "$name is one page with a single Print (the script drops Print this page) and no page switching."
        Assert-That ($t.Contains(':where(a,button,input,select,textarea,summary,[tabindex]):focus-visible')) "$name should use the one focus ring."
    }

    # ---- a redacted run: the short tenant ID comes from the pseudonym, never from the real ID
    Initialize-TestState
    $script:Redaction.Active = $true
    try {
        $red = Join-Path $root 'run-redacted'
        $redHtml = [System.IO.File]::ReadAllText((Write-Report -Dir $red -Started (Get-Date)))
    }
    finally { $script:Redaction.Active = $false }
    Assert-That ($redHtml -notmatch '5d2f7a1c' -and $redHtml -notmatch 'c47e8b2f6d35' -and $redHtml -notmatch 'Contoso Energy' -and $redHtml -notmatch '(?i)jane\.doe@contoso') 'A redacted report should hold no piece of the real tenant ID, the customer name or the signed-in account, in the hero, the tooltip or the identity lines.'
    $redHero = [regex]::Match($redHtml, "(?s)<header class='hero'>.*?</header>").Value
    Assert-That ($redHero -match "<span class='pill red'>Redacted</span>" -and $redHero -match "<div class='conf red'><b>Redacted for sharing\.</b>" -and $redHero -match "<span class='tid' title='[^']+'>[A-Za-z0-9]{8}<span class='tidx'>") 'A redacted report should say Redacted in the hero and shorten the pseudonym.'
    Assert-That ($redHtml -match "<p class='printid'>.*Redacted for sharing" ) 'A printed page of a redacted report should say it is redacted.'

    # ---- the script in a small DOM: copy as ticket, find in page is covered by Test-FindingLinks
    $node = Get-Command node -ErrorAction SilentlyContinue
    if ($node) {
        $harness = @'
const assert = require('node:assert/strict');
const vm = require('node:vm');
let checks = 0;
function eq(actual, expected, message) { assert.equal(actual, expected, message); checks++; }
function el(tag, attrs = {}, text = '') {
    const a = Object.assign({}, attrs), classes = new Set((a.class || '').split(' ')), listeners = {};
    const e = {
        tagName: tag.toUpperCase(), attrs: a, textContent: text, children: [], parentNode: null, style: {}, qs: {}, value: '', flags: [],
        classList: {
            contains: c => classes.has(c), add: c => classes.add(c), remove: c => classes.delete(c),
            toggle(c, v) { const on = v === undefined ? !classes.has(c) : v; on ? classes.add(c) : classes.delete(c); return on; }
        },
        getAttribute(k) { return a[k] === undefined ? null : a[k]; }, setAttribute(k, v) { a[k] = v; }, removeAttribute(k) { delete a[k]; }, hasAttribute(k) { return a[k] !== undefined; },
        addEventListener(k, fn) { (listeners[k] = listeners[k] || []).push(fn); },
        dispatch(k, evt = {}) { (listeners[k] || []).forEach(fn => fn(evt)); },
        dispatchEvent(evt) { this.dispatched = (this.dispatched || []).concat([evt.type]); (listeners[evt.type] || []).forEach(fn => fn(evt)); },
        querySelector(s) { return this.qs[s] || null; }, querySelectorAll() { return []; },
        closest(s) { return this.closestMap && this.closestMap[s] ? this.closestMap[s] : null; },
        matches(s) { return this.flags.includes('ref'); },
        insertBefore(n, ref) { n.parentNode = this; this.children.push(n); }, removeChild(n) { this.children = this.children.filter(c => c !== n); n.parentNode = null; },
        appendChild(n) { n.parentNode = this; this.children.push(n); return n; },
        focus() { this.focused = true; }, select() { this.selected = true; }, getBoundingClientRect() { return {width: 120}; }
    };
    Object.defineProperty(e, 'className', { get() { return [...classes].join(' '); }, set(v) { classes.clear(); String(v).split(' ').forEach(c => c && classes.add(c)); } });
    Object.defineProperty(e, 'id', { get() { return a.id === undefined ? '' : a.id; }, set(v) { a.id = v; } });
    return e;
}
function build(options = {}) {
    const handlers = {}, timers = [], copied = [], created = [];
    const live = el('div', { id: 'pageStatus' });
    const holder = el('header', { class: 'f-top' }); const host = el('article', { class: 'finding', id: 'f-F002' });
    holder.parentNode = host; host.children.push(holder);
    const area = el('details', { class: 'area' }); area.qs = { '.anum': el('span', {}, '4'), '.aname': el('span', {}, 'Data policies') };
    const card = el('article', { id: 'f-F002', 'data-sev': 'High', 'data-owner': 'Power Platform admin', 'data-effort': 'Quick win' });
    card.qs = {
        '.fid': el('span', {}, ' 4.3 '), '.ft': el('h3', {}, options.title || 'Default group for new connectors'), '.stx': el('span', {}, 'Warning'),
        '.why': el('p', {}, 'Why: The default group decides how every new connector is treated. A second sentence that is not copied.'),
        '.rec': el('p', {}, options.action || 'Move the default group to Non-business.')
    };
    card.closestMap = { 'details.area': area };
    const button = el('button', { class: 'ghost ticket', 'data-ticket': 'f-F002' }, 'Copy as ticket');
    holder.qs = {}; button.closestMap = { '.f-top': holder };
    const search = el('input', { type: 'search', id: 'q' }); search.type = 'search'; search.offsetParent = {};
    const details = [el('details'), el('details'), el('details')]; details[0].open = false; details[1].open = true; details[2].open = false; details[2].flags = ['ref'];
    const table = el('table', { 'data-limit': '12' }); table.tBodies = [{ querySelectorAll: () => [] }];
    const body = el('body');
    const document = {
        title: 'Report', documentElement: el('html'), body,
        getElementById: id => id === 'f-F002' ? card : null,
        addEventListener(k, fn) { handlers['document-' + k] = fn; },
        querySelector: s => s === '#pageStatus' ? live : null,
        querySelectorAll: s => s === 'button.ticket' ? [button] : s === 'input[type=search]' ? [search] : s === 'details' ? details : s === 'table[data-limit]' ? [table] : [],
        createElement(tag) { const t = el(tag); t.value = ''; created.push(t); return t; }
    };
    body.appendChild = n => n; body.removeChild = n => n;
    const navigator = {};
    if (options.clipboard !== 'absent') navigator.clipboard = { writeText(t) { copied.push(t); return options.clipboard === 'denied' ? Promise.reject(new Error('Denied')) : Promise.resolve(); } };
    const context = {
        document, navigator, location: { href: 'https://example.test/report.html#summary', hash: '' }, history: {}, Date, getComputedStyle: () => ({ position: 'static' }),
        setTimeout: fn => timers.push(fn), clearTimeout: () => {}, Event: class { constructor(type, init) { this.type = type; } },
        window: { scrollY: 0, addEventListener(k, fn) { handlers[k] = fn; }, print() { context.printed = (context.printed || 0) + 1; } }
    };
    document.execCommand = () => false;
    vm.runInNewContext(reportJs, context);
    return { handlers, timers, copied, created, live, button, card, search, details, table, body, holder, host, document };
}
const flush = () => new Promise(r => setImmediate(r));
(async () => {
    // Copy as ticket: plain text from the card's own text; hostile text is only text
    const hostile = '<script>alert(1)</script> "quoted" & \'single\'';
    let t = build({ title: hostile, action: 'Limit it. "><svg onload=alert(3)> Second sentence.' });
    t.button.dispatch('click'); await flush();
    const lines = t.copied[0].split('\n');
    eq(lines[0], 'PPCS 4.3: ' + hostile, 'ticket: the title line is the text, as it is');
    eq(lines[1], 'Severity: High | Status: Warning', 'ticket: severity and status');
    eq(lines[2], 'Area: 4. Data policies', 'ticket: area');
    eq(lines[3], 'Why it matters: The default group decides how every new connector is treated.', 'ticket: one sentence of why');
    eq(lines[4], 'Action: Limit it. "><svg onload=alert(3)> Second sentence.', 'ticket: the action');
    eq(lines[5], 'Suggested owner: Power Platform admin | Effort: Quick win', 'ticket: owner and effort');
    eq(lines[6], 'Report: https://example.test/report.html#f-F002', 'ticket: the report link');
    eq(lines.length, 7, 'ticket: nothing else');
    eq(t.button.textContent, 'Copied', 'ticket: visible feedback');
    eq(t.live.textContent.includes('Ticket text copied'), true, 'ticket: announced');
    t.timers.forEach(fn => fn());
    eq(t.button.textContent, 'Copy as ticket', 'ticket: the label comes back');
    eq(t.button.style.minWidth, '', 'ticket: the width is released');
    // copy refused: the text is shown selected, so it can be copied by hand
    t = build({ clipboard: 'denied' });
    t.button.dispatch('click'); await flush(); await flush();
    eq(t.button.textContent, 'Copy failed - select the text', 'ticket: a refused copy says so');
    const box = t.created.filter(x => x.className === 'ticketbox')[0];
    eq(!!box && box.value.startsWith('PPCS 4.3: ') && box.readOnly === true && box.selected === true && box.focused === true, true, 'ticket: the text is shown, read-only, selected and focused');
    eq(t.live.textContent.includes('Copy failed'), true, 'ticket: the failure is announced');
    box.dispatch('blur');
    eq(box.parentNode, null, 'ticket: the text box goes away when it loses focus');
    // no clipboard at all: the legacy path fails too, with the same result
    t = build({ clipboard: 'absent' });
    t.button.dispatch('click'); await flush();
    eq(t.button.textContent, 'Copy failed - select the text', 'ticket: no clipboard is a refused copy');
    // keyboard: / goes to the search box (unless typing), Escape clears it
    t = build();
    let prevented = false;
    t.handlers['document-keydown']({ key: '/', target: t.body, preventDefault() { prevented = true; } });
    eq(prevented && t.search.focused === true && t.search.selected === true, true, 'keys: / focuses the search box');
    prevented = false; t.search.focused = false;
    t.handlers['document-keydown']({ key: '/', target: t.search, preventDefault() { prevented = true; } });
    eq(prevented || t.search.focused === true, false, 'keys: / is typed when you are typing');
    t.handlers['document-keydown']({ key: '/', ctrlKey: true, target: t.body, preventDefault() { prevented = true; } });
    eq(prevented, false, 'keys: Ctrl+/ is left alone');
    t.search.value = 'admin';
    t.handlers['document-keydown']({ key: 'Escape', target: t.search, preventDefault() { prevented = true; } });
    eq(t.search.value === '' && (t.search.dispatched || []).includes('input'), true, 'keys: Escape clears the search box and tells it');
    t.search.value = '';
    prevented = false;
    t.handlers['document-keydown']({ key: 'Escape', target: t.search, preventDefault() { prevented = true; } });
    eq(prevented, false, 'keys: Escape in an empty search box does nothing');
    t.handlers['document-keydown']({ key: 'a', target: t.body, preventDefault() { prevented = true; } });
    eq(prevented, false, 'keys: no other key is taken');
    // print: details open (not the definitions), tables open only for Print this page, everything restored afterwards
    t = build();
    t.body.setAttribute('data-print', 'all');
    t.handlers.beforeprint();
    eq(t.details.map(d => d.open).join(), 'true,true,false', 'print: details open, a definition stays shut');
    eq(t.table.classList.contains('open'), false, 'print: Print everything shows the rows the page shows');
    t.handlers.afterprint();
    eq(t.details.map(d => d.open).join(), 'false,true,false', 'print: the state the reader had is restored');
    eq(t.body.getAttribute('data-print'), null, 'print: data-print is cleared');
    t.body.setAttribute('data-print', 'page');
    t.handlers.beforeprint();
    eq(t.table.classList.contains('open'), true, 'print: Print this page shows every row');
    t.handlers.afterprint();
    eq(t.table.classList.contains('open'), false, 'print: the table is limited again afterwards');
    t.handlers.beforeprint(); t.handlers.beforeprint(); t.handlers.afterprint();
    eq(t.details.map(d => d.open).join(), 'false,true,false', 'print: a second beforeprint does not overwrite the state to restore');
    console.log(`Polish script checks: ${checks} assertions passed.`);
})().catch(error => { console.error(error); process.exitCode = 1; });
'@
        $file = Join-Path $root 'polish.js'
        [System.IO.File]::WriteAllText($file, ('const reportJs = ' + (ConvertTo-Json -InputObject $js -Compress) + ";`r`n" + $harness), (New-Object System.Text.UTF8Encoding($false)))
        $out = & $node.Source $file 2>&1
        Assert-That ($LASTEXITCODE -eq 0) "The copy, keyboard and print code should behave in a small DOM: $(@($out | Select-Object -First 4) -join ' ')"
        $null = $out
    }
    else { Write-Warning 'Node.js was not found, so the script behavior checks were skipped.' }
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force } }

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'Print, find in page, accessibility, copying and the hero behave as expected.'
