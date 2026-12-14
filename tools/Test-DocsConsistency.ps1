<#
.SYNOPSIS
    Checks that the numbers the documentation states about the checks and the checklist agree with each other.
.DESCRIPTION
    The count of automated checks and the checklist coverage are written in several places (the README, docs\check-reference.md, the blog post and
    the CHANGELOG), and they drift apart when a check is added. This test reads the sources of truth and fails when a statement disagrees:
      1. every "N checks in 18 areas" or "N automated checks" in README.md and docs\check-reference.md equals the number of rows in
         docs\check-reference.csv;
      2. the checklist coverage ("N of its M items ... (K with -UseAdminModules)") says the same in README.md and docs\blog-post.md, and M is the
         number of items in PPCS-Checklist.csv;
      3. inside each CHANGELOG section a figure is stated one way only: one number of automated checks, one coverage and one number of items,
         so a section cannot say 177 in one entry and 178 in another;
      4. the CHANGELOG headings are headings (a line that starts with ### holds only the heading);
      5. the owner's title in the README, CONTRIBUTING.md, the blog post, the script header and the About card of the report is written one way;
      6. no document describes itself as part of "this pull request";
      7. every script in tools\ is listed in CONTRIBUTING.md, every script other than a test is described in the README, the README describes the tests as a group, and every test
         runs in the CI workflow;
      8. every parameter of the script has .PARAMETER help and a row in the README parameter table, and neither names a parameter that does not exist;
      9. the README says that Start here has as many rows as the script lists, the framework's highest-value checks plus the usage-first rows.
    A CHANGELOG section for an older release keeps the figures that were true for it, so only a figure that contradicts another figure in the same
    section is reported (a figure the text marks as earlier, "when this was written", is history and is not counted). The counts that Export-CheckTable.ps1 keeps
    current sit between <!--n:name--> markers and are read without them. It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.EXAMPLE
    .\tools\Test-DocsConsistency.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$RepoPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $RepoPath) { $RepoPath = Split-Path -Parent $toolsDir }

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}
function Read-RepoText {
    param([string]$Relative)
    # The counts that tools\Export-CheckTable.ps1 keeps current sit between <!--n:name--> and <!--/n--> markers; they are display-neutral, so the statements are read without them.
    [regex]::Replace([IO.File]::ReadAllText((Join-Path $RepoPath $Relative), [Text.Encoding]::UTF8), '<!--/?n(?::\w+)?-->', '')
}

$checkCount = @(Import-Csv -LiteralPath (Join-Path $RepoPath 'docs\check-reference.csv') -Encoding UTF8).Count
$itemCount = @(Import-Csv -LiteralPath (Join-Path $RepoPath 'PPCS-Checklist.csv') -Encoding UTF8).Count
Assert-That ($checkCount -gt 100) "docs\check-reference.csv has $checkCount rows, which is not plausible."
Assert-That ($itemCount -gt 100) "PPCS-Checklist.csv has $itemCount items, which is not plausible."

# 1. The count of automated checks in the documents that show the table.
foreach ($doc in 'README.md', 'docs\check-reference.md') {
    $text = Read-RepoText $doc
    $found = 0
    foreach ($m in [regex]::Matches($text, '\b(\d+) (?:automated )?checks in 18 areas')) {
        $found++
        Assert-That ([int]$m.Groups[1].Value -eq $checkCount) "$doc says $($m.Groups[1].Value) checks in 18 areas, but docs\check-reference.csv has $checkCount rows."
    }
    Assert-That ($found -gt 0) "$doc does not state how many checks the table lists."
}

# 2. The checklist coverage in the README and the blog post.
$coverage = @{}
foreach ($doc in 'README.md', 'docs\blog-post.md') {
    $text = Read-RepoText $doc
    $m = [regex]::Match($text, '(\d+) of its (\d+) items have at least one automated finding[^(]*\((\d+) with `-UseAdminModules`')
    Assert-That $m.Success "$doc does not state the checklist coverage ('N of its M items have at least one automated finding (K with -UseAdminModules').)"
    if ($m.Success) {
        $coverage[$doc] = ('{0}/{1}/{2}' -f $m.Groups[1].Value, $m.Groups[2].Value, $m.Groups[3].Value)
        Assert-That ([int]$m.Groups[2].Value -eq $itemCount) "$doc says the framework has $($m.Groups[2].Value) items, but PPCS-Checklist.csv has $itemCount."
    }
}
if ($coverage.Count -eq 2) { Assert-That ($coverage['README.md'] -eq $coverage['docs\blog-post.md']) "The checklist coverage differs: README.md says $($coverage['README.md']) and docs\blog-post.md says $($coverage['docs\blog-post.md']) (covered/items/with admin modules)." }

# 3 and 4. The CHANGELOG: one figure per section, and real headings.
$changelog = Read-RepoText 'CHANGELOG.md'
$sections = [regex]::Split($changelog, '(?m)^(?=## )')
foreach ($section in $sections) {
    if ($section -notmatch '^## (.+)') { continue }
    $name = $Matches[1].Trim()
    # A figure that the text itself marks as an earlier one ("98 of 167 ... when this was written, ... raised it to 102") is history, not a second statement.
    $section = [regex]::Replace($section, '\([^()]*when this was written[^()]*\)', '')
    $figures = [ordered]@{
        'the number of automated checks'      = @([regex]::Matches($section, '\b(\d+) automated checks') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        'the checklist coverage (items)'      = @([regex]::Matches($section, '\b\d{2,3} of (\d{3})\b') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        'the checklist coverage (covered)'    = @([regex]::Matches($section, '\b(\d{2,3}) of \d{3}\b') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        'the checklist coverage (with admin modules)' = @([regex]::Matches($section, '\b(\d{3}) with `-UseAdminModules`') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    }
    foreach ($key in $figures.Keys) {
        $values = @($figures[$key])
        Assert-That ($values.Count -le 1) "CHANGELOG section '$name' states $key as $($values -join ' and '); one section must state it one way."
    }
}
foreach ($line in ($changelog -split "`r?`n")) {
    if ($line -match '^#{2,3} ') { Assert-That ($line.Length -le 60) "A CHANGELOG heading carries text that belongs in a bullet: '$($line.Substring(0, [Math]::Min(70, $line.Length)))...'" }
}

# 5. The owner's title in contact and author text, and in the report's About card, is written one way.
$ownerTitle = 'Principal Microsoft Cloud Solution Architect'
foreach ($doc in 'README.md', 'CONTRIBUTING.md', 'docs\blog-post.md', 'Invoke-PPCSReview.ps1') {
    $text = (Read-RepoText $doc) -replace '\s*\r?\n#\s*', ' '
    $found = 0
    foreach ($m in [regex]::Matches($text, 'Russ Rimmerman[,:]?\s*\(?((?:[A-Za-z]+ ){0,3}(?:Cloud |Cloud / )?Solution Architect)')) {
        $found++
        Assert-That ($m.Groups[1].Value -ceq $ownerTitle) "$doc gives the owner's title as '$($m.Groups[1].Value)'; it must be '$ownerTitle'."
    }
    if ($doc -ne 'docs\blog-post.md') { Assert-That ($found -gt 0) "$doc does not state the owner's title." }
}
$about = [regex]::Match((Read-RepoText 'Invoke-PPCSReview.ps1'), "class='about-role'>([^<]+)<")
Assert-That ($about.Success -and $about.Groups[1].Value -ceq $ownerTitle) "The About card of the report gives the owner's title as '$($about.Groups[1].Value)'; it must be '$ownerTitle'."

# 6. A document does not describe itself as part of a pull request: that wording is wrong the day the pull request merges.
$prose = @('README.md', 'CONTRIBUTING.md', 'SECURITY.md') + @(Get-ChildItem -LiteralPath (Join-Path $RepoPath 'docs') -Filter *.md | Where-Object Name -ne 'TOP-10-IMPROVEMENTS.md' | ForEach-Object { "docs\$($_.Name)" })
foreach ($doc in $prose) {
    $m = [regex]::Match((Read-RepoText $doc), '(?i)\b(?:in|with|plus) this (?:pull request|PR)\b')
    Assert-That (-not $m.Success) "$doc says '$($m.Value)', which is stale once the pull request is merged; describe what the document covers instead."
}

# 7. Every script in tools\ is described, and every test is a step of the CI workflow, so a new tool is not forgotten. CONTRIBUTING.md lists each tool by name (the tests with the
# command to run them); the README's Repository contents names every other script and describes the tests as one group (tools/Test-*.ps1).
$workflow = Read-RepoText '.github\workflows\validate.yml'
$readmeText = Read-RepoText 'README.md'
$contributingText = Read-RepoText 'CONTRIBUTING.md'
Assert-That ($readmeText.Contains('tools/Test-*.ps1')) 'The README (Repository contents) does not describe the tests as a group (tools/Test-*.ps1).'
foreach ($tool in Get-ChildItem -LiteralPath (Join-Path $RepoPath 'tools') -Filter *.ps1) {
    if ($tool.Name -like 'Test-*') { Assert-That ($workflow.Contains($tool.BaseName)) "tools\$($tool.Name) does not run in .github\workflows\validate.yml." }
    else { Assert-That ($readmeText.Contains($tool.Name)) "tools\$($tool.Name) is not described in the README (Repository contents)." }
    Assert-That ($contributingText.Contains($tool.Name)) "tools\$($tool.Name) is not described in CONTRIBUTING.md."
}

# 8. Every parameter of the script has comment-based help and a row in the README parameter table, and neither names a parameter that does not exist.
$scriptText = Read-RepoText 'Invoke-PPCSReview.ps1'
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($scriptText, [ref]$null, [ref]$parseErrors)
$paramNames = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
Assert-That ($paramNames.Count -gt 40) "The parameter block of the script has $($paramNames.Count) parameters, which is not plausible."
$helped = @([regex]::Matches($scriptText, '(?m)^\s*\.PARAMETER (\w+)\s*$') | ForEach-Object { $_.Groups[1].Value })
$tableLines = @()
$inTable = $false
foreach ($line in ($readmeText -split "`r?`n")) {
    # The README groups the parameters in several tables (Common, Sign-in, Scope and limits, ...), each headed '| Parameter | ...'.
    if ($line -match '^\| Parameter \|') { $inTable = $true; continue }
    if ($inTable) { if ($line -match '^\|') { $tableLines += $line } else { $inTable = $false } }
}
Assert-That ($tableLines.Count -gt 20) "The README parameter table has $($tableLines.Count) rows, which is not plausible."
$documented = @()
foreach ($row in $tableLines) {
    $cells = $row.Split('|')
    if ($cells.Count -gt 2) { $documented += @([regex]::Matches($cells[1], '`-(\w+)`') | ForEach-Object { $_.Groups[1].Value }) }
}
foreach ($name in $paramNames) {
    Assert-That ($helped -contains $name) "Parameter -$name has no .PARAMETER help in Invoke-PPCSReview.ps1."
    Assert-That ($documented -contains $name) "Parameter -$name has no row in the README parameter table."
}
foreach ($name in ($helped | Sort-Object -Unique)) { Assert-That ($paramNames -contains $name) ".PARAMETER $name in Invoke-PPCSReview.ps1 names no parameter." }
foreach ($name in ($documented | Sort-Object -Unique)) { Assert-That ($paramNames -contains $name) "The README parameter table names -$name, which is not a parameter." }

# 9. Start here: the rows in the script are the framework's highest-value checks plus the usage-first rows (area 18), and the README says so.
$startRows = @([regex]::Matches($scriptText, "(?m)^\s+@\{ N = \d+; Check = '[^']+'; Area = (\d+);"))
$usageRows = @($startRows | Where-Object { $_.Groups[1].Value -eq '18' }).Count
Assert-That ($startRows.Count -gt 10 -and $usageRows -gt 0) "The Start here list of the script has $($startRows.Count) rows and $usageRows usage-first rows, which is not plausible."
$coreRows = $startRows.Count - $usageRows
$counted = 0
foreach ($m in [regex]::Matches($readmeText, '(\d+) highest-value checks')) { $counted++; Assert-That ([int]$m.Groups[1].Value -eq $coreRows) "The README says $($m.Groups[1].Value) highest-value checks; the Start here list of the script has $coreRows besides the $usageRows usage-first rows." }
Assert-That ($counted -ge 2) 'The README should say how many highest-value checks Start here has.'
foreach ($line in ($readmeText -split "`r?`n")) {
    if ($line -match '\*\*Start here(?::\*\*|\*\* has) (\d+) rows') { Assert-That ([int]$Matches[1] -eq $startRows.Count) "The README says Start here has $($Matches[1]) rows; the script has $($startRows.Count)." }
}

"Checked $checks statements against $checkCount check rows and $itemCount checklist items."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    Write-Warning "$($failures.Count) of $checks statement(s) failed."
    exit 1
}
'The documentation figures agree.'
