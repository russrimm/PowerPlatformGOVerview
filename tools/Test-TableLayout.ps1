<#
.SYNOPSIS
    Checks that a table header of the report never covers the rows under it, and that the exception register is laid out cleanly, without a tenant.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE) and checks that:
      1. a sticky table header exists only where it can work. A wrapper that scrolls sideways (every wrapper below 1101 px, and any wrapper the script marks .xs) is also the scroll
         container of its header, so top:var(--navh) pushed the header down over the first rows. The test reads the rules of the stylesheet, works out which wrapper and which header
         rule win at widths from 390 to 1920 px, with and without .xs (media conditions, specificity and source order), and fails when a header is sticky inside a wrapper that scrolls
         or stops being sticky where nothing scrolls. It also fails when a new rule makes a wrapper scroll without being listed here, so the bug cannot come back unnoticed;
      2. the exception register is a table of its own kind (exreg): a narrow Row column, a state, owner, approver and date that never break in the middle, wide cells with a floor
         that lets eight columns fit a laptop, a scrollbar that follows the color scheme, a hint above a table that scrolls, and nothing between the summary line and the table;
      3. Format-HtmlTable writes the markup for those rules (-NoWrapColumns) and writes the same markup as before when the switch is not used.
    The test has no browser. The geometry (no header over a row, no gap above the register, no sideways scroll at 1366 px and wider) was measured in Edge when the rules were written;
    see CHANGELOG.md. It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.

.PARAMETER ScriptPath
    The script to load. Default: Invoke-PPCSReview.ps1 in the repository.

.EXAMPLE
    .\tools\Test-TableLayout.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# The rules of a stylesheet in file order, each with the media conditions it sits in ('' for none). Comments are dropped; an at-rule that is not a media or supports block is skipped.
function Get-CssRule {
    param([string]$Css, [string]$Media = '')
    $text = [regex]::Replace($Css, '(?s)/\*.*?\*/', '')
    $pos = 0
    while ($pos -lt $text.Length) {
        $open = $text.IndexOf('{', $pos)
        if ($open -lt 0) { break }
        $head = $text.Substring($pos, $open - $pos).Trim()
        $depth = 1
        $end = $open + 1
        while ($end -lt $text.Length -and $depth -gt 0) {
            if ($text[$end] -eq '{') { $depth++ }
            elseif ($text[$end] -eq '}') { $depth-- }
            $end++
        }
        $body = $text.Substring($open + 1, $end - $open - 2)
        if ($head -like '@media*' -or $head -like '@supports*') { Get-CssRule -Css $body -Media (($Media + ' ' + $head).Trim()) }
        elseif ($head -notlike '@*') { [pscustomobject]@{ Media = $Media; Selector = $head; Body = $body } }
        $pos = $end
    }
}

function Find-Rule {
    param($Rules, [string]$Selector, [string]$Media = '')
    @($Rules | Where-Object { $_.Selector -eq $Selector -and $_.Media -eq $Media })
}

# Whether the media conditions of a rule hold on a screen of this width: screen, min-width and max-width in px. A condition of another kind (a color scheme, print) is treated as not holding.
function Test-MediaHold {
    param([string]$Media, [int]$Width)
    foreach ($m in [regex]::Matches($Media, '@media ([^@]+)')) {
        $query = $m.Groups[1].Value.Trim()
        foreach ($c in [regex]::Matches($query, '\((min|max)-width:(\d+)px\)')) {
            if ($c.Groups[1].Value -eq 'min' -and $Width -lt [int]$c.Groups[2].Value) { return $false }
            if ($c.Groups[1].Value -eq 'max' -and $Width -gt [int]$c.Groups[2].Value) { return $false }
        }
        $rest = ([regex]::Replace($query, '\((min|max)-width:\d+px\)', '') -replace '\bscreen\b', '' -replace '\band\b', '').Trim()
        if ($rest) { return $false }
    }
    return $true
}

# The value a property ends up with for the one element that the given selectors can match: the matching rules are sorted by specificity, then by place in the file. Only the declarations
# of the property (and of the shorthand, for overflow) are read. Specificity is worked out from the selector the way a browser counts it (ids, classes, then elements).
function Get-FinalValue {
    param($Rules, [hashtable]$Selectors, [string]$State, [int]$Width, [string]$Property)
    $best = $null
    $index = 0
    foreach ($rule in $Rules) {
        $index++
        if (-not (Test-MediaHold $rule.Media $Width)) { continue }
        foreach ($part in ($rule.Selector -split ',')) {
            $sel = $part.Trim()
            if (-not $Selectors.ContainsKey($sel)) { continue }
            if ($Selectors[$sel] -eq 'xs' -and $State -ne 'xs') { continue }
            $classes = ([regex]::Matches($sel, '\.[\w-]+')).Count
            $elements = ([regex]::Matches(($sel -replace '\.[\w-]+', ' '), '[a-z]+')).Count
            $decls = @($rule.Body -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match "^$Property\s*:" -or ($Property -eq 'overflow-x' -and $_ -match '^overflow\s*:') })
            if ($decls.Count -eq 0) { continue }
            $value = ($decls[-1] -split ':', 2)[1].Trim() -split '\s+' | Select-Object -First 1
            $key = ($classes * 1000 + $elements) * 100000 + $index
            if ($null -eq $best -or $key -gt $best.Key) { $best = [pscustomobject]@{ Key = $key; Value = $value } }
        }
    }
    if ($best) { return $best.Value }
    return $null
}

$css = Get-ReportCss
$rules = @(Get-CssRule $css)
$screen = @($rules | Where-Object { $_.Media -notlike '*print*' })

# ---- 1: a sticky header only where nothing scrolls around it
$wrapperSelectors = @{ '.tablewrap' = 'any'; '.tablewrap.xs' = 'xs' }
$headerSelectors = @{ 'table.data thead th' = 'any'; '.tablewrap.xs table.data thead th' = 'xs' }
foreach ($width in 390, 720, 721, 768, 1100, 1101, 1366, 1920) {
    foreach ($state in 'plain', 'xs') {
        $scroll = Get-FinalValue $screen $wrapperSelectors $state $width 'overflow-x'
        $position = Get-FinalValue $screen $headerSelectors $state $width 'position'
        $label = "At $width px, in a wrapper that $(if ($state -eq 'xs') { 'the script marked .xs' } else { 'is not marked' })"
        $scrolls = $scroll -and $scroll -ne 'visible'
        Assert-That (-not ($scrolls -and $position -eq 'sticky')) "$label`: the wrapper scrolls ($scroll) and its header is sticky, so top:var(--navh) pushes the header down over the first rows. A header in a wrapper that scrolls should be position:static."
        Assert-That ($scrolls -or $position -eq 'sticky') "$label`: the wrapper does not scroll, so the header should stay sticky under the navigation bar (it is $position)."
    }
}

# Every rule that makes a wrapper scroll. The page stylesheets of the executive overview and the drift report add one, and their headers are static (Test-InsightPages tests that).
$allCss = $css + (Get-InsightCss)
$scrollers = @(Get-CssRule $allCss | Where-Object { $_.Media -notlike '*print*' -and $_.Selector -match 'tablewrap' -and $_.Body -match '(^|;)overflow(-x)?:(auto|scroll|hidden)(;|$)' } | ForEach-Object { "$($_.Media)|$($_.Selector)" } | Sort-Object -Unique)
$known = @('|.tablewrap', '@media screen|.tablewrap.xs', '@media (min-width:1101px)|.xpair .tablewrap,body.drift .tablewrap') | Sort-Object
Assert-That (($scrollers -join "`n") -eq ($known -join "`n")) "A rule that makes a table wrapper scroll is new or changed ($($scrollers -join '; ')). A header inside it must be position:static too: add it to the plain header rules, to the selectors of this test and to its list."
Assert-That ($allCss.Contains('body.exec table.data thead th,body.drift table.data thead th{position:static}')) 'The executive overview and the drift report scroll their tables inside the wrapper, so their headers should be static.'

# ---- 2: the exception register
$wrapRule = @(Find-Rule $screen '.tablewrap' | Where-Object { $_.Body -match 'scrollbar-color' })
Assert-That ($wrapRule.Count -eq 1 -and $wrapRule[0].Body -match 'scrollbar-color:var\(--c-na\) var\(--soft\)' -and $wrapRule[0].Body -match 'color-scheme:light dark') 'A scrolling table should have a scrollbar that follows the color scheme (color-scheme:light dark and scrollbar-color from the tokens), not a white one on the dark page.'
$hint = @(Find-Rule $screen '.tablewrap.xs::before' '@media screen')
Assert-That ($hint.Count -eq 1 -and $hint[0].Body -match 'content:"Scroll sideways to see every column' -and $hint[0].Body -match 'display:block') 'A table that scrolls sideways should say so above it, on screen only.'
$firstCol = [array]::IndexOf($rules, (Find-Rule $rules 'table.data td:first-child,table.data th:first-child')[0])
$numCol = @(Find-Rule $rules 'table.data td.num:first-child,table.data th.num:first-child')
Assert-That ($numCol.Count -eq 1 -and $numCol[0].Body -eq 'min-width:0' -and [array]::IndexOf($rules, $numCol[0]) -gt $firstCol) 'A numeric first column (Row, #) should not get the 8.5 rem floor of a name column, which leaves an empty gap before the text.'
$noWrap = @(Find-Rule $rules 'table.data td.nw,table.data th.nw')
Assert-That ($noWrap.Count -eq 1 -and $noWrap[0].Body -eq 'white-space:nowrap') 'A cell marked nw (a date, a state, an address) should not break.'
$exWide = @(Find-Rule $rules 'table.data.exreg td.wide')
$exFloor = if ($exWide.Count -eq 1 -and $exWide[0].Body -match 'min-width:([\d.]+)rem') { [double]$Matches[1] } else { 99 }
Assert-That ($exFloor -le 12) 'The wide cells of the exception register should have a floor of 12 rem or less, so that eight columns fit a laptop without a sideways scroll.'

$script:Findings.Clear()
$script:ExceptionRows = @(
    [pscustomobject]@{ Row = 1; Id = '9.1'; Title = 'Agents that do not ask users to sign in up front'; State = 'Active'; Applied = 1; Findings = '9.1 Agents that do not ask users to sign in up front'; Was = 'Warning'; Severity = 'High'; Reason = 'The public outage FAQ agent returns published content only, and it asks for sign-in when a topic needs it.'; Owner = 'marcus.webb@contoso.example'; ApprovedBy = 'Contoso CISO'; Approved = [datetime]'2026-09-14'; Reviewed = [datetime]'2026-11-20'; Expires = [datetime]'2027-03-31'; DaysToExpiry = 100; Notes = @() }
    [pscustomobject]@{ Row = 2; Id = '3.1'; Title = 'Default environment hardening'; State = 'Expiring soon'; Applied = 1; Findings = '3.1 Default environment hardening'; Was = 'Warning'; Severity = 'Critical'; Reason = 'Approved legacy apps stay in the default environment until the migration ends.'; Owner = 'priya.nair@contoso.example'; ApprovedBy = 'Contoso CISO'; Approved = [datetime]'2026-10-01'; Reviewed = $null; Expires = [datetime]'2026-12-31'; DaysToExpiry = 17; Notes = @('Expires in 17 day(s)') }
    [pscustomobject]@{ Row = 3; Id = '4.6'; Title = 'HTTP connector blocked or endpoint-filtered'; State = 'Active'; Applied = 1; Findings = '4.6 HTTP connector blocked or endpoint-filtered'; Was = 'Warning'; Severity = 'Critical'; Reason = 'The SCADA gateway integration needs the HTTP connector until endpoint filtering is in place.'; Owner = 'elena.petrova@contoso.example'; ApprovedBy = 'Contoso CISO'; Approved = [datetime]'2026-08-20'; Reviewed = [datetime]'2026-08-20'; Expires = [datetime]'2027-02-28'; DaysToExpiry = 76; Notes = @('Review due: last approved or reviewed on 2026-08-20') }
    [pscustomobject]@{ Row = 4; Id = '7.4'; Title = 'Apps not modified for over 365 days'; State = 'Expired'; Applied = 0; Findings = '7.4 Apps not modified for over 365 days'; Was = 'Warning'; Severity = 'High'; Reason = 'The legacy apps stay for the audit trail and are archived after the audit closes.'; Owner = 'sofia.rossi@contoso.example'; ApprovedBy = 'Contoso CISO'; Approved = [datetime]'2026-05-04'; Reviewed = [datetime]'2026-08-03'; Expires = [datetime]'2026-11-30'; DaysToExpiry = -14; Notes = @('Expired on 2026-11-30; the finding is open again', 'Review due: last approved or reviewed on 2026-08-03') }
)
$accepted = Get-HtmlAcceptedRisk
$register = [regex]::Match($accepted, "(?s)<details[^>]*><summary>Exception register: every row in the file \(4\)</summary>(.*?)</details>").Groups[1].Value
Assert-That ($register.StartsWith("<div class='tablewrap'><table class='data sortable exreg'>")) 'The exception register should be a table of its own kind (exreg) in a wrapper that follows the summary line directly, with nothing between them.'
foreach ($name in 'State', 'Owner', 'Approved by', 'Expires') {
    Assert-That ($register.Contains("<th scope='col' class='nw'>$name</th>")) "The $name column of the exception register should not break its header."
}
Assert-That ($register.Contains("<th scope='col' class='num'>Row</th>")) 'The Row column of the exception register should be numeric, so it is as narrow as its numbers.'
Assert-That ($register.Contains("<td class='nw'>2026-12-31</td>") -and $register.Contains("<td class='nw'>Expiring soon</td>") -and $register.Contains("<td class='nw'>priya.nair@contoso.example</td>") -and $register.Contains("<td class='nw'>Contoso CISO</td>")) 'A date, a state, an owner and an approver of the exception register should not break across two lines.'
Assert-That (([regex]::Matches($register, "<td class='wide'>")).Count -eq 12) 'Finding, Reason and Notes should be the wide cells of the exception register (three for each of its four rows).'

# ---- 3: Format-HtmlTable
$plain = Format-HtmlTable -Rows @([pscustomobject]@{ Name = 'A'; Day = '2026-12-31'; Count = 3 }) -Columns @('Name', 'Day', 'Count')
Assert-That ($plain -notmatch "class='nw'") 'A table that does not ask for -NoWrapColumns should not get the nw class.'
$kept = Format-HtmlTable -Rows @([pscustomobject]@{ Name = 'A'; Day = '2026-12-31'; Count = 3 }) -Columns @('Name', 'Day', 'Count') -NoWrapColumns @('Day', 'Count')
Assert-That ($kept.Contains("<th scope='col' class='nw'>Day</th>") -and $kept.Contains("<td class='nw'>2026-12-31</td>")) '-NoWrapColumns should mark the header and the cells of the column.'
Assert-That ($kept.Contains("<th scope='col' class='num'>Count</th>") -and $kept.Contains("<td class='num'>3</td>")) 'A numeric column is right-aligned and never breaks, so -NoWrapColumns should leave it as a number column.'

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'A table header never covers a row and the exception register is laid out cleanly, as expected.'
