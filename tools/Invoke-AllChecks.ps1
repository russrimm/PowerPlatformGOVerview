#requires -Version 7.0
<#
.SYNOPSIS
    Runs every check of the repository and prints one table, with a non-zero exit code when anything fails.

.DESCRIPTION
    Runs the list in CONTRIBUTING.md ("Checks to run before a pull request") in one go:

      1. the parse of Invoke-PPCSReview.ps1, of every script in tools\ and of every script in companions\ on PowerShell 7 (tools\Test-PowerShell7Required.ps1 checks that
         Windows PowerShell 5.1 can parse the script, so that it can refuse to run),
      2. the lint (PSScriptAnalyzer, when the module is installed; errors fail, warnings are counted) of Invoke-PPCSReview.ps1 and of each script in companions\,
      3. the check tables and the counts the docs quote (tools\Export-CheckTable.ps1 -Check),
      4. every tools\Test-*.ps1, each in its own PowerShell 7 process (only tools\Test-PowerShell7Required.ps1 starts Windows PowerShell 5.1, to prove the refusal).

    No test needs a tenant. The whole list takes about 15 minutes; -Quick runs only the documentation checks (the check tables and
    the glossary, tools\Test-ReadmeCoverage.ps1, tools\Test-ReadmeFiles.ps1 and tools\Test-Checklist.ps1) in a few seconds. A step that fails prints the end of its output
    after the table, and -LogPath keeps the full output of every step.

.PARAMETER Only
    Run only the tests whose name contains one of these words (for example -Only RunGate, Console). The parse, lint and
    check table steps are skipped.

.PARAMETER Quick
    Run only the documentation checks.

.PARAMETER SkipLint
    Leave out the lint step (it takes a few minutes).

.PARAMETER MaxLintWarnings
    Fail when the lint finds more warnings than this. Default: do not check the count.

.PARAMETER LogPath
    A folder for the full output of every step (one .log file each).

.EXAMPLE
    .\tools\Invoke-AllChecks.ps1

.EXAMPLE
    .\tools\Invoke-AllChecks.ps1 -Quick

.EXAMPLE
    .\tools\Invoke-AllChecks.ps1 -Only RunGate, CoverageGaps -SkipLint
#>
[CmdletBinding()]
param(
    [string[]]$Only = @(),
    [switch]$Quick,
    [switch]$SkipLint,
    [int]$MaxLintWarnings = -1,
    [string]$LogPath
)

$ErrorActionPreference = 'Continue'
# pwsh -File passes -Only RunGate,CoverageGaps as one string, so a comma list is split here (it works as an array in a session as well).
$Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$repo = Split-Path -Parent $PSScriptRoot
$scriptPath = Join-Path $repo 'Invoke-PPCSReview.ps1'
$toolsDir = Join-Path $repo 'tools'
$companionsDir = Join-Path $repo 'companions'
$pwshExe = (Get-Process -Id $PID).Path
if ($LogPath) { New-Item -ItemType Directory -Force -Path $LogPath | Out-Null }

$results = New-Object System.Collections.Generic.List[object]
$failedOutput = New-Object System.Collections.Generic.List[object]

function Get-Note {
    param([string]$Text, [int]$Lines = 2, [int]$Width = 110)
    $parts = @($Text -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last $Lines | ForEach-Object { $_.Trim() })
    $note = $parts -join ' | '
    if ($note.Length -gt $Width) { $note = $note.Substring(0, $Width - 3) + '...' }
    return $note
}

function Add-Result {
    param([string]$Name, [string]$Edition, [string]$Result, [double]$Seconds, [string]$Note, [string]$Output = '')
    $results.Add([pscustomobject]@{ Step = $Name; Edition = $Edition; Result = $Result; Seconds = [math]::Round($Seconds, 1); Note = $Note })
    $color = switch ($Result) { 'PASS' { 'Green' } 'FAIL' { 'Red' } default { 'Yellow' } }
    Write-Host ('{0,-34} {1,-6} ' -f $Name, $Edition) -NoNewline
    Write-Host ('{0,-5}' -f $Result) -ForegroundColor $color -NoNewline
    Write-Host (' {0,7}s  {1}' -f [math]::Round($Seconds, 1), $Note)
    if ($Result -eq 'FAIL' -and $Output) { $failedOutput.Add([pscustomobject]@{ Step = "$Name ($Edition)"; Output = $Output }) }
    if ($LogPath -and $Output) {
        $safe = ($Name -replace '[^A-Za-z0-9._-]', '_') + '-' + ($Edition -replace '[^A-Za-z0-9._-]', '_') + '.log'
        [IO.File]::WriteAllText((Join-Path $LogPath $safe), $Output)
    }
}

function Invoke-Child {
    param([string]$Exe, [string[]]$ArgumentList)
    $out = & $Exe @ArgumentList 2>&1 | Out-String
    return [pscustomobject]@{ Exit = $LASTEXITCODE; Output = $out }
}

function Invoke-ParseStep {
    param([string]$Name, [string]$Exe, [string]$Edition, [string]$File)
    $quoted = $File.Replace("'", "''")
    $command = "`$e = `$null; [void][System.Management.Automation.Language.Parser]::ParseFile('$quoted', [ref]`$null, [ref]`$e); if (`$e.Count) { `$e | ForEach-Object { Write-Output ('{0}:{1} {2}' -f `$_.Extent.StartLineNumber, `$_.Extent.StartColumnNumber, `$_.Message) }; exit 1 }; Write-Output 'no parse errors'"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Child $Exe @('-NoProfile', '-Command', $command)
    $ok = ($r.Exit -eq 0)
    Add-Result $Name $Edition $(if ($ok) { 'PASS' } else { 'FAIL' }) $sw.Elapsed.TotalSeconds (Get-Note $r.Output 1) $r.Output
}

$total = [Diagnostics.Stopwatch]::StartNew()
$tests = @(Get-ChildItem -LiteralPath $toolsDir -Filter 'Test-*.ps1' -File | Sort-Object Name)
$docTests = @('Test-ReadmeCoverage', 'Test-ReadmeFiles', 'Test-Checklist')

if ($Only.Count -gt 0) {
    $tests = @($tests | Where-Object { $n = $_.BaseName; @($Only | Where-Object { $n -like "*$_*" }).Count -gt 0 })
    if ($tests.Count -eq 0) { Write-Error "No tests match: $($Only -join ', ')"; exit 1 }
}
elseif ($Quick) {
    $tests = @($tests | Where-Object { $docTests -contains $_.BaseName })
}

if ($Only.Count -eq 0) {
    # ---- 1. parse
    Invoke-ParseStep 'parse Invoke-PPCSReview.ps1' $pwshExe 'pwsh' $scriptPath
    if (-not $Quick) {
        foreach ($t in @(Get-ChildItem -LiteralPath $toolsDir -Filter '*.ps1' -File | Sort-Object Name)) {
            Invoke-ParseStep "parse tools\$($t.Name)" $pwshExe 'pwsh' $t.FullName
        }
        # The companion scripts (companions\) work on a finished run folder and are not part of the read-only review.
        foreach ($c in @(Get-ChildItem -LiteralPath $companionsDir -Filter '*.ps1' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
            Invoke-ParseStep "parse companions\$($c.Name)" $pwshExe 'pwsh' $c.FullName
        }
    }

    # ---- 2. lint
    if (-not $Quick -and -not $SkipLint) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        if (Get-Module -ListAvailable -Name PSScriptAnalyzer) {
            Import-Module PSScriptAnalyzer
            $found = @(Invoke-ScriptAnalyzer -Path $scriptPath -Severity Error, Warning)
            $errorCount = @($found | Where-Object { $_.Severity -eq 'Error' }).Count
            $warnCount = @($found | Where-Object { $_.Severity -eq 'Warning' }).Count
            $ok = ($errorCount -eq 0) -and ($MaxLintWarnings -lt 0 -or $warnCount -le $MaxLintWarnings)
            $text = ($found | Where-Object { $_.Severity -eq 'Error' } | ForEach-Object { "$($_.RuleName) line $($_.Line): $($_.Message)" }) -join "`n"
            Add-Result 'lint (errors, warnings)' 'pwsh' $(if ($ok) { 'PASS' } else { 'FAIL' }) $sw.Elapsed.TotalSeconds "errors=$errorCount warnings=$warnCount" $text
            # Each companion script is linted on its own: errors fail, warnings are counted.
            foreach ($c in @(Get-ChildItem -LiteralPath $companionsDir -Filter '*.ps1' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
                $sw = [Diagnostics.Stopwatch]::StartNew()
                $companionFound = @(Invoke-ScriptAnalyzer -Path $c.FullName -Severity Error, Warning)
                $companionErrors = @($companionFound | Where-Object { $_.Severity -eq 'Error' }).Count
                $companionWarnings = @($companionFound | Where-Object { $_.Severity -eq 'Warning' }).Count
                $companionText = ($companionFound | Where-Object { $_.Severity -eq 'Error' } | ForEach-Object { "$($_.RuleName) line $($_.Line): $($_.Message)" }) -join "`n"
                Add-Result "lint companions\$($c.Name)" 'pwsh' $(if ($companionErrors -eq 0) { 'PASS' } else { 'FAIL' }) $sw.Elapsed.TotalSeconds "errors=$companionErrors warnings=$companionWarnings" $companionText
            }
        }
        else { Add-Result 'lint (errors, warnings)' 'pwsh' 'SKIP' 0 'PSScriptAnalyzer is not installed (Install-Module PSScriptAnalyzer -Scope CurrentUser)' }
    }

    # ---- 3. the check tables and the counts the docs quote
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Child $pwshExe @('-NoProfile', '-File', (Join-Path $toolsDir 'Export-CheckTable.ps1'), '-Check')
    Add-Result 'Export-CheckTable -Check' 'pwsh' $(if ($r.Exit -eq 0) { 'PASS' } else { 'FAIL' }) $sw.Elapsed.TotalSeconds (Get-Note $r.Output 1) $r.Output
}

# ---- 4. every test
foreach ($t in $tests) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Child $pwshExe @('-NoProfile', '-File', $t.FullName)
    Add-Result $t.BaseName 'pwsh' $(if ($r.Exit -eq 0) { 'PASS' } else { 'FAIL' }) $sw.Elapsed.TotalSeconds (Get-Note $r.Output) $r.Output
}

# ---- summary
$failed = @($results | Where-Object { $_.Result -eq 'FAIL' })
$skipped = @($results | Where-Object { $_.Result -eq 'SKIP' })
''
$results | Format-Table Step, Edition, Result, Seconds -AutoSize | Out-String -Width 200 | Write-Host
foreach ($f in $failedOutput) {
    Write-Host "---- $($f.Step): the end of its output" -ForegroundColor Red
    (($f.Output -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 15) -join "`n") | Write-Host
}
$summary = "$(@($results | Where-Object { $_.Result -eq 'PASS' }).Count) passed, $($failed.Count) failed, $($skipped.Count) skipped in $([math]::Round($total.Elapsed.TotalMinutes, 1)) minutes."
if ($failed.Count) {
    Write-Host "Failed: $(($failed | ForEach-Object { "$($_.Step) ($($_.Edition))" }) -join ', ')" -ForegroundColor Red
    Write-Host $summary -ForegroundColor Red
    exit 1
}
if ($skipped.Count) { Write-Host "Skipped: $(($skipped | ForEach-Object { "$($_.Step) ($($_.Edition))" }) -join ', ')" -ForegroundColor Yellow }
Write-Host $summary -ForegroundColor Green
exit 0
