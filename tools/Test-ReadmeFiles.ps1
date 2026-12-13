<#
.SYNOPSIS
    Checks that the "Output files" section of README.md says what the appendix of the report says about the files, word for word.

.DESCRIPTION
    The appendix of report.html and report.docx lists the files of the run under "Files in this folder". Invoke-PPCSReview.ps1 builds that list in Get-ReportFileRow, with one
    helper for each page that adds files (Get-EstateFileRow, Get-SpendFileRow, Get-PeopleFileRow and so on). This test reads the purpose of every file from the syntax tree of
    the script (the script is not run, so it needs no tenant and works on Windows PowerShell 5.1 and PowerShell 7) and fails when:
      1. a purpose is not in README.md, word for word (code formatting with backticks and line breaks in the README are ignored), so the README and the appendix cannot say
         different things about a file;
      2. a file that the appendix names is not named in README.md;
      3. a helper that Get-ReportFileRow calls was not found, so a renamed function cannot make the test pass by checking less.
    When a page is added or a purpose is reworded in the script, copy the new sentence into the Output files section of README.md.

.PARAMETER ScriptPath
    The review script. Default: Invoke-PPCSReview.ps1 in the folder above this one.

.PARAMETER ReadmePath
    The README to check. Default: README.md in the folder above this one.

.PARAMETER Show
    List every file row that was read from the script and checked.

.EXAMPLE
    .\tools\Test-ReadmeFiles.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$ReadmePath, [switch]$Show)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$repoRoot = Split-Path -Parent $toolsDir
if (-not $ScriptPath) { $ScriptPath = Join-Path $repoRoot 'Invoke-PPCSReview.ps1' }
if (-not $ReadmePath) { $ReadmePath = Join-Path $repoRoot 'README.md' }

$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $ScriptPath).Path, [ref]$tokens, [ref]$parseErrors)
if (@($parseErrors).Count -gt 0) { Write-Error "$(Split-Path -Leaf $ScriptPath) does not parse: $($parseErrors[0].Message)"; exit 1 }

$failures = New-Object System.Collections.Generic.List[string]
$functions = @{}
foreach ($f in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $functions[$f.Name] = $f }
if (-not $functions.ContainsKey('Get-ReportFileRow')) { Write-Error 'Get-ReportFileRow was not found in the script.'; exit 1 }

# The helpers that Get-ReportFileRow calls for the files of a page: every command whose name ends with FileRow.
$sources = New-Object System.Collections.Generic.List[string]
$sources.Add('Get-ReportFileRow')
$calls = $functions['Get-ReportFileRow'].Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
foreach ($c in $calls) {
    $name = $c.GetCommandName()
    if ($name -and $name -like 'Get-*FileRow' -and $name -ne 'Get-ReportFileRow' -and -not $sources.Contains($name)) { $sources.Add($name) }
}
foreach ($name in $sources) { if (-not $functions.ContainsKey($name)) { $failures.Add("$name is called by Get-ReportFileRow but was not found in the script.") } }

# The text a person reads: no backticks, one space between words.
function ConvertTo-PlainText {
    param([string]$Text)
    return ([regex]::Replace(($Text -replace '`', ''), '\s+', ' ')).Trim()
}
$readme = ConvertTo-PlainText ([IO.File]::ReadAllText((Resolve-Path -LiteralPath $ReadmePath).Path))

$fileName = '(?i)\.(csv|json|html|docx|pptx)\b|^usage-|^evidence'
$rows = New-Object System.Collections.Generic.List[object]
foreach ($name in $sources) {
    if (-not $functions.ContainsKey($name)) { continue }
    $body = $functions[$name].Body
    # A row is @('file names', 'what the files hold'): the names can be built at run time, the purpose is always a string.
    foreach ($a in $body.FindAll({ param($n) $n -is [System.Management.Automation.Language.ArrayLiteralAst] -and $n.Elements.Count -eq 2 }, $true)) {
        $purpose = $a.Elements[1]
        if ($purpose -isnot [System.Management.Automation.Language.StringConstantExpressionAst] -or $purpose.Value.Length -lt 30) { continue }
        $names = if ($a.Elements[0] -is [System.Management.Automation.Language.StringConstantExpressionAst]) { $a.Elements[0].Value } else { '' }
        $rows.Add([pscustomobject]@{ Source = $name; Names = $names; Purpose = $purpose.Value })
    }
    # A table of purposes by file name, as Get-SpendFileRow has. The value of a hashtable entry is a statement, so its expression is taken out of it.
    foreach ($h in $body.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)) {
        foreach ($pair in $h.KeyValuePairs) {
            $value = $pair.Item2
            if ($value -is [System.Management.Automation.Language.PipelineAst] -and $value.PipelineElements.Count -eq 1 -and $value.PipelineElements[0] -is [System.Management.Automation.Language.CommandExpressionAst]) { $value = $value.PipelineElements[0].Expression }
            if ($pair.Item1 -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $value -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $pair.Item1.Value -match $fileName -and $value.Value.Length -ge 30) {
                $rows.Add([pscustomobject]@{ Source = $name; Names = $pair.Item1.Value; Purpose = $value.Value })
            }
        }
    }
}
if ($rows.Count -eq 0) { $failures.Add('No file purpose was found in Get-ReportFileRow and its helpers, so there is nothing to check.') }
if ($Show) { foreach ($r in $rows) { '{0,-18} {1,-60} {2}' -f $r.Source.Replace('Get-', '').Replace('FileRow', ''), $(if ($r.Names) { $r.Names } else { '(names built at run time)' }), $r.Purpose.Substring(0, [Math]::Min(50, $r.Purpose.Length)) } }

$checks = 0
foreach ($r in $rows) {
    $checks++
    $purpose = ConvertTo-PlainText $r.Purpose
    $label = if ($r.Names) { $r.Names } else { "a row of $($r.Source)" }
    if (-not $readme.Contains($purpose)) {
        $failures.Add("README.md does not say what the appendix says about $label ($($r.Source)): '$($purpose.Substring(0, [Math]::Min(90, $purpose.Length)))...'")
    }
    foreach ($n in @($r.Names -split ',\s*' | Where-Object { $_ })) {
        $checks++
        if (-not $readme.Contains($n)) { $failures.Add("README.md does not name the file '$n' that the appendix lists ($($r.Source)).") }
    }
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Host "FAIL: $_" -ForegroundColor Red }
    Write-Host "$($failures.Count) problem(s). Copy the appendix wording into the Output files section of README.md." -ForegroundColor Red
    exit 1
}
"PASS: README.md says what the appendix says about $($rows.Count) file rows ($checks checks) from $($sources -join ', ')."
exit 0
