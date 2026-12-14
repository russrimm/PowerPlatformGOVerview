<#
.SYNOPSIS
    Checks that every finding raised by Invoke-PPCSReview.ps1 has an entry in docs\checks.md.

.DESCRIPTION
    Parses the review script, finds each Add-Finding / Add-Unavailable call, and confirms docs\checks.md (the full entry of every
    check) has an entry (a bullet that starts with the finding ID) for the finding's ID and mentions its title. Titles built with variables are matched on
    their fixed leading text. Calls that only
    report a step as Not verified (Add-Unavailable or -Status Unavailable) must have an ID entry but their title is
    not required, because the entries document that fallback once. Run it after adding or renaming a check; it
    exits with code 1 when anything is missing. It needs PowerShell 7 and runs in CI on PowerShell 7.

.PARAMETER ScriptPath
    The review script. Default Invoke-PPCSReview.ps1 in the repository root.

.PARAMETER ChecksPath
    The file with the entry of every check. Default docs\checks.md. The old name -ReadmePath still works.

.EXAMPLE
    .\tools\Test-ReadmeCoverage.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param(
    [string]$ScriptPath,
    [Alias('ReadmePath')][string]$ChecksPath
)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$repoRoot = Split-Path -Parent $(if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path })
if (-not $ScriptPath) { $ScriptPath = Join-Path $repoRoot 'Invoke-PPCSReview.ps1' }
if (-not $ChecksPath) { $ChecksPath = Join-Path $repoRoot 'docs\checks.md' }
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $ScriptPath).Path, [ref]$null, [ref]$errors)
if ($errors.Count) { throw "The script has $($errors.Count) parse error(s)." }
$readme = [IO.File]::ReadAllText((Resolve-Path $ChecksPath).Path)
$rowIds = @{}
foreach ($m in [regex]::Matches($readme, '(?m)^- \*\*(\d+\.\d+)\*\*')) { $rowIds[$m.Groups[1].Value] = $true }
if ($rowIds.Count -eq 0) { Write-Warning "No check entries were found in $ChecksPath (an entry starts with '- **N.N** **Title**')."; exit 1 }

$calls = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in @('Add-Finding', 'Add-Unavailable') }, $true)
$missing = New-Object System.Collections.Generic.List[string]
$checked = 0
foreach ($c in $calls) {
    $els = @($c.CommandElements | Select-Object -Skip 1)
    $id = $null; $title = $null; $positional = @()
    for ($i = 0; $i -lt $els.Count; $i++) {
        $e = $els[$i]
        if ($e -is [System.Management.Automation.Language.CommandParameterAst]) {
            $arg = $e.Argument
            if (-not $arg -and ($i + 1) -lt $els.Count -and $els[$i + 1] -isnot [System.Management.Automation.Language.CommandParameterAst]) { $arg = $els[$i + 1]; $i++ }
            if ($e.ParameterName -eq 'Id') { $id = $arg }
            if ($e.ParameterName -eq 'Title') { $title = $arg }
        }
        else { $positional += $e }
    }
    if ($c.GetCommandName() -eq 'Add-Unavailable') {
        if (-not $id -and $positional.Count -gt 0) { $id = $positional[0] }
        if (-not $title -and $positional.Count -gt 1) { $title = $positional[1] }
    }
    if ($id -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { continue }
    $checked++
    $line = $c.Extent.StartLineNumber
    if (-not $rowIds.ContainsKey($id.Value)) { $missing.Add("Line ${line}: ID $($id.Value) has no entry in docs\checks.md."); continue }
    $text = $null
    $unverifiedOnly = $c.GetCommandName() -eq 'Add-Unavailable' -or $c.Extent.Text -match '-Status\s+Unavailable\b'
    if ($unverifiedOnly) { $title = $null }
    if ($title -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $text = $title.Value }
    elseif ($title -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) { $text = ($title.Value -split '\$|\{')[0] }
    if ($text -and $text.Trim().Length -ge 6 -and $readme.IndexOf($text.Trim(), [StringComparison]::OrdinalIgnoreCase) -lt 0) {
        $missing.Add("Line ${line}: title '$($text.Trim())' (ID $($id.Value)) is not mentioned in docs\checks.md.")
    }
}

"Checked $checked findings in $(@($calls).Count) calls against $($rowIds.Count) check IDs in docs\checks.md."
if ($missing.Count) {
    $missing | Sort-Object -Unique | ForEach-Object { Write-Warning $_ }
    exit 1
}
'docs\checks.md covers every finding.'
