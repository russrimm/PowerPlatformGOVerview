<#
.SYNOPSIS
    Checks that Windows PowerShell 5.1 is refused with a clear message and an exit code, and that the script still parses there so the message can be reached.
.DESCRIPTION
    Invoke-PPCSReview.ps1 supports PowerShell 7 and later only. Someone who starts it in Windows PowerShell 5.1 must see a short message with the install command, not a
    parser error and not the generic message a #requires line gives, and the script must end with exit code 1 before it does any work. This test runs on PowerShell 7 and
    starts powershell.exe (Windows PowerShell 5.1), which is the only test that does (tools\Test-TestPolicy.ps1 allows it here and nowhere else). It checks that:
      1. the script parses in Windows PowerShell 5.1 with no error: a parse error (syntax that only PowerShell 7 understands, such as a ternary, ??, ?. or &&) would
         replace the message, because 5.1 reads the whole file before it runs the first line;
      2. powershell.exe -File .\Invoke-PPCSReview.ps1 ends with exit code 1 and says that PowerShell 7 is needed, which version this is, the winget command, the Microsoft
         Learn page for the MSI and ZIP packages and the pwsh command, and says nothing else (no parser error, no sign-in, no output folder);
      3. the same holds with parameters (-Format, -OutputPath, -FailOn), and no output folder is created;
      4. dot-sourcing the script in Windows PowerShell 5.1 shows the message and leaves the session alive (it does not close the window).
    Windows PowerShell exists only on Windows, so on another system the test says so and passes. It exits with code 1 when anything is wrong and runs in CI on PowerShell 7.
.PARAMETER ScriptPath
    The script to test. Default: Invoke-PPCSReview.ps1 in the folder above this one.
.EXAMPLE
    .\tools\Test-PowerShell7Required.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-PPCSReview.ps1' }
$ScriptPath = (Resolve-Path -LiteralPath $ScriptPath).Path

if (-not $IsWindows) {
    Write-Output 'PASS: nothing to check on this system (Windows PowerShell 5.1 exists only on Windows).'
    return
}
$windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $windowsPowerShell)) { throw "Windows PowerShell was not found at $windowsPowerShell." }

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# Runs Windows PowerShell with the arguments, waits for it (the refusal must be immediate, so a minute is generous) and returns what it printed and its exit code.
function Invoke-WindowsPowerShell {
    param([string[]]$Argument)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $windowsPowerShell
    foreach ($a in @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass') + $Argument) { [void]$psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $stdout = $proc.StandardOutput.ReadToEndAsync()
    $stderr = $proc.StandardError.ReadToEndAsync()
    $timedOut = -not $proc.WaitForExit(60000)
    if ($timedOut) { & taskkill.exe /PID $proc.Id /T /F 2>&1 | Out-Null } else { $proc.WaitForExit() }
    [pscustomobject]@{ Code = $(if ($timedOut) { -1 } else { $proc.ExitCode }); Text = ($stdout.Result + $stderr.Result); TimedOut = $timedOut }
}

$quoted = $ScriptPath.Replace("'", "''")

# ---- 1. the whole file parses in Windows PowerShell 5.1
function Get-WindowsPowerShellParseError {
    param([string]$Path)
    $quotedPath = $Path.Replace("'", "''")
    $parse = Invoke-WindowsPowerShell @('-Command', "`$e = `$null; [void][System.Management.Automation.Language.Parser]::ParseFile('$quotedPath', [ref]`$null, [ref]`$e); `$e.Count; `$e | ForEach-Object { `$_.Message }")
    $lines = @($parse.Text -split "`r?`n" | Where-Object { $_ -ne '' })
    if ($parse.Code -ne 0 -or $lines.Count -eq 0) { return @('Windows PowerShell did not answer') }
    return @($lines | Select-Object -Skip 1)
}
$parseErrors = @(Get-WindowsPowerShellParseError $ScriptPath)
Assert-That ($parseErrors.Count -eq 0) "The script should parse in Windows PowerShell 5.1 without an error, or its message is never reached (errors: $($parseErrors -join ' | '))."
# The check must see the kind of syntax it guards against: a small script with a ternary operator is not accepted.
$copyFolder = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-parse-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $copyFolder | Out-Null
try {
    $copy = Join-Path $copyFolder 'ternary.ps1'
    [System.IO.File]::WriteAllText($copy, "`$x = `$true ? 1 : 2`r`n", (New-Object System.Text.UTF8Encoding($true)))
    Assert-That (@(Get-WindowsPowerShellParseError $copy).Count -gt 0) 'A script with a ternary operator should not parse in Windows PowerShell 5.1, so this check would catch it.'
}
finally { Remove-Item -LiteralPath $copyFolder -Recurse -Force -ErrorAction SilentlyContinue }

# ---- 2. and 3. started in Windows PowerShell 5.1, it refuses at once with the install command
$outputFolder = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-refusal-' + [guid]::NewGuid().ToString('N'))
$starts = @(
    @{ Name = 'no parameters'; Argument = @('-File', $ScriptPath) }
    @{ Name = 'with parameters'; Argument = @('-File', $ScriptPath, '-Format', 'Html', '-FailOn', 'High', '-OutputPath', $outputFolder) }
)
foreach ($s in $starts) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $run = Invoke-WindowsPowerShell $s.Argument
    $timer.Stop()
    $name = $s.Name
    Assert-That (-not $run.TimedOut -and $run.Code -eq 1) "Started in Windows PowerShell 5.1 ($name), the script should end with exit code 1 (got $($run.Code))."
    Assert-That ($run.Text -match 'needs PowerShell 7 or later' -and $run.Text -match 'This session is Windows PowerShell 5\.1\.\d+') "Started in Windows PowerShell 5.1 ($name), the message should say that PowerShell 7 is needed and which Windows PowerShell this is."
    Assert-That ($run.Text.Contains('winget install --id Microsoft.PowerShell --source winget')) "The message ($name) should give the winget command."
    Assert-That ($run.Text.Contains('https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows')) "The message ($name) should give the Microsoft Learn page for the MSI and ZIP packages."
    Assert-That ($run.Text.Contains('pwsh -File .\Invoke-PPCSReview.ps1')) "The message ($name) should say how to start the script with PowerShell 7."
    Assert-That ($run.Text -notmatch 'ParserError|UnexpectedToken|#requires|cannot be run because|Unexpected token') "The message ($name) should not be a parser error or the generic #requires message (got: $($run.Text.Trim()))."
    Assert-That ($run.Text -notmatch 'Checking:|device code|devicelogin|Signing in|Warning') "The refusal ($name) should happen before any work, sign-in or warning (got: $($run.Text.Trim()))."
    Assert-That ($timer.Elapsed.TotalSeconds -lt 30) "The refusal ($name) should be immediate (it took $([int]$timer.Elapsed.TotalSeconds) s)."
}
Assert-That (-not (Test-Path -LiteralPath $outputFolder)) 'The refusal should not create the output folder.'

# ---- 4. dot-sourcing it in Windows PowerShell 5.1 does not close the session
$dot = Invoke-WindowsPowerShell @('-Command', ". '$quoted'; 'SESSION STILL OPEN'")
Assert-That ($dot.Code -eq 0 -and $dot.Text -match 'SESSION STILL OPEN' -and $dot.Text -match 'needs PowerShell 7 or later') 'Dot-sourcing the script in Windows PowerShell 5.1 should show the message and leave the session open.'

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks PowerShell 7 requirement checks failed."
}
Write-Output "PASS: $checks PowerShell 7 requirement checks (the script parses in Windows PowerShell 5.1 and is refused there with the install command and exit code 1)."
