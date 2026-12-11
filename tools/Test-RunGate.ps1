<#
.SYNOPSIS
    Checks the exit code gate (-FailOn): which findings count, the exit codes, run-summary.json and the console line.
.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE) and checks, with made-up findings, that:
      1. without -FailOn nothing changes: no gate, exit code 0, nothing printed;
      2. with -FailOn only open gaps (Fail and Warning that are not accepted risks) at the level or higher count, and Not verified, Info, Pass and Accepted
         findings never do, for every level;
      3. the exit code is 2 for a gap at the level, 3 when there is none but the tenant could not be rated, and 0 otherwise, and 2 wins over 3;
      4. the real script exits with those codes in a separate PowerShell process (the code that runs at the end of a review), prints the verdict and
         refuses a level that is not allowed before it does anything else;
      5. run-summary.json carries the Gate block and Parameters.FailOn, and the appendix of the HTML and Word reports show the gate.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7; the separate process it starts is the same PowerShell.
.EXAMPLE
    .\tools\Test-RunGate.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
$hostExe = (Get-Process -Id $PID).Path

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath -SkipDrift -Format 'Html', 'Docx' -FailOn High 3>$null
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
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

function Reset-State {
    param([int]$Passing = 12)
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Usage.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:OwnerLookupFailed = $false; $script:AgentView = @(); $script:EnvMap = @{}; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @(); $script:CoverageGaps = @(); $script:RunGate = $null
    # The Start here and Scorecard sections link to the findings of each area, so every area needs one; passing checks also make the tenant rated (10 or more scored checks).
    $n = 0
    foreach ($t in 1, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { $n++; if ($n -le $Passing) { Add-Finding -Id "$t.9" -Title "Area $t check" -Status Pass } else { Add-Finding -Id "$t.9" -Title "Area $t check" -Status Info } }
}
function Get-Gate {
    param([string]$Level)
    Get-RunGate -Level $Level -Overall (Get-OverallStats)
}

# ---- 1. no -FailOn
Reset-State
Add-Finding -Id '9.1' -Title 'Critical failure' -Status Fail -Severity Critical
foreach ($level in 'None', '', $null) {
    $g = Get-Gate $level
    Assert-That (-not $g.Enabled -and $g.ExitCode -eq 0 -and $g.Passed -and $g.FailOn -eq 'None' -and $g.OpenGaps -eq 0) "Without -FailOn ('$level') the gate is off, passes and counts nothing even with a Critical Fail."
}
Assert-That (@(Exit-RunGate (Get-Gate 'None') 6>&1).Count -eq 0) 'Exit-RunGate prints nothing and does not exit when the gate is off.'
Assert-That (@(Exit-RunGate $null 6>&1).Count -eq 0) 'Exit-RunGate ignores a missing gate.'

# ---- 2 and 3. what counts and the exit codes
Reset-State
Add-Finding -Id '9.2' -Title 'c-fail' -Status Fail -Severity Critical
Add-Finding -Id '9.3' -Title 'h-warn' -Status Warning -Severity High
Add-Finding -Id '9.4' -Title 'h-warn-2' -Status Warning -Severity High
Add-Finding -Id '9.5' -Title 'm-fail' -Status Fail -Severity Medium
Add-Finding -Id '9.6' -Title 'l-warn' -Status Warning -Severity Low
# These never count: Not verified, Info, Pass and an accepted risk, whatever their severity.
foreach ($status in 'Unavailable', 'Info', 'Pass', 'Accepted') {
    foreach ($sev in 'Critical', 'High') {
        # An accepted risk is a Fail or Warning that Resolve-AcceptedRisk turned into Accepted, so the status is changed after the finding exists.
        Add-Finding -Id '9.7' -Title "$status $sev" -Status $(if ($status -eq 'Accepted') { 'Fail' } else { $status }) -Severity $sev
        if ($status -eq 'Accepted') { $script:Findings[$script:Findings.Count - 1].Status = 'Accepted' }
    }
}
$expected = @{ Critical = 1; High = 3; Medium = 4; Low = 5 }
foreach ($level in 'Critical', 'High', 'Medium', 'Low') {
    $g = Get-Gate $level
    Assert-That ($g.Enabled -and $g.FailOn -eq $level) "-FailOn $level should turn the gate on."
    Assert-That ($g.OpenGaps -eq $expected[$level]) "-FailOn $level should count $($expected[$level]) open gap(s) (got $($g.OpenGaps))."
    Assert-That ($g.ExitCode -eq 2 -and -not $g.Passed) "-FailOn $level should exit with 2 when a gap reaches the level (got $($g.ExitCode))."
    Assert-That ($g.Reason -like "$($expected[$level]) open gap(s) at $level or higher (*") "The reason for -FailOn $level should count the gaps (got '$($g.Reason)')."
}
$g = Get-Gate 'High'
Assert-That ($g.Critical -eq 1 -and $g.High -eq 2 -and $g.Medium -eq 0 -and $g.Low -eq 0 -and $g.Reason -like '*(1 Critical, 2 High).') "The gate should split the gaps by severity (got $($g.Critical)/$($g.High)/$($g.Medium)/$($g.Low): $($g.Reason))."

Reset-State
Add-Finding -Id '9.2' -Title 'medium gap' -Status Fail -Severity Medium
Add-Finding -Id '9.3' -Title 'low gap' -Status Warning -Severity Low
foreach ($level in 'Critical', 'High') {
    $g = Get-Gate $level
    Assert-That ($g.ExitCode -eq 0 -and $g.Passed -and $g.OpenGaps -eq 0 -and $g.Reason -like "No open gap at $level or higher.") "-FailOn $level should pass when the only gaps are below the level (got $($g.ExitCode): $($g.Reason))."
}
Assert-That ((Get-Gate 'Medium').ExitCode -eq 2) '-FailOn Medium should fail on a Medium gap.'

Reset-State -Passing 3
Add-Finding -Id '9.2' -Title 'unrated' -Status Unavailable -Severity Critical
$g = Get-Gate 'High'
Assert-That ($g.ExitCode -eq 3 -and -not $g.Passed -and $g.OpenGaps -eq 0) "A tenant that could not be rated should exit with 3, not pass (got $($g.ExitCode))."
Assert-That ($g.Reason -like 'The tenant could not be rated: only 3 check(s) returned a result*') "The reason should say how few checks returned a result (got '$($g.Reason)')."
Add-Finding -Id '9.3' -Title 'gap while unrated' -Status Fail -Severity High
Assert-That ((Get-Gate 'High').ExitCode -eq 2) 'A gap at the level is exit code 2 even when the tenant could not be rated.'
Assert-That ((Get-Gate 'None').ExitCode -eq 0) 'Without -FailOn an unrated tenant still exits with 0.'

# ---- 4. the real exit code, in a separate process
function Invoke-Child {
    param([string]$Command)
    # Windows PowerShell 5.1 turns a line on the error stream of a native command into an error when the preference is Stop.
    $ErrorActionPreference = 'Continue'
    $out = & $hostExe -NoProfile -Command $Command 2>&1 | Out-String
    [pscustomobject]@{ Code = $LASTEXITCODE; Text = $out }
}
$quoted = $ScriptPath.Replace("'", "''")
$prelude = "`$env:PPCS_DOTSOURCE = '1'; . '$quoted' -SkipDrift -FailOn @@LEVEL@@ 3>`$null; "
$addFindings = "foreach (`$t in 1,6,7,8,10,11,12,13,14,15,16,17,18) { Add-Finding -Id (`$t.ToString() + '.9') -Title 'ok' -Status Pass }; @@EXTRA@@; `$script:RunGate = Get-RunGate -Level '@@LEVEL@@' -Overall (Get-OverallStats); Exit-RunGate `$script:RunGate; 'AFTER EXIT'"
$cases = @(
    @{ Level = 'High'; Extra = "Add-Finding -Id '9.1' -Title 'gap' -Status Fail -Severity Critical"; Code = 2; Like = '*Gate (-FailOn High): FAILED. 1 open gap(s) at High or higher (1 Critical). Exit code 2.*' }
    @{ Level = 'High'; Extra = "Add-Finding -Id '9.1' -Title 'gap' -Status Warning -Severity Low"; Code = 0; Like = '*Gate (-FailOn High): passed. No open gap at High or higher. Exit code 0.*' }
    @{ Level = 'None'; Extra = "Add-Finding -Id '9.1' -Title 'gap' -Status Fail -Severity Critical"; Code = 0; Like = '*AFTER EXIT*' }
)
foreach ($case in $cases) {
    $cmd = (($prelude + $addFindings).Replace('@@LEVEL@@', $case.Level)).Replace('@@EXTRA@@', $case.Extra)
    $r = Invoke-Child $cmd
    Assert-That ($r.Code -eq $case.Code) "The process should exit with $($case.Code) for -FailOn $($case.Level) ($($case.Extra)); got $($r.Code). Output: $($r.Text)"
    Assert-That ($r.Text -like $case.Like) "The console should say '$($case.Like)'; got: $($r.Text)"
    # With the gate on the script ends at the gate, whatever the code; with -FailOn None it carries on as it always did.
    Assert-That (($case.Level -eq 'None') -eq ($r.Text -like '*AFTER EXIT*')) "The script should end at the gate when -FailOn is $($case.Level) and carry on when it is None."
}
$unrated = Invoke-Child ((($prelude.Replace('@@LEVEL@@', 'Critical'))) + "Add-Finding -Id '9.1' -Title 'one' -Status Pass; `$script:RunGate = Get-RunGate -Level 'Critical' -Overall (Get-OverallStats); Exit-RunGate `$script:RunGate; 'AFTER EXIT'")
Assert-That ($unrated.Code -eq 3 -and $unrated.Text -like '*Gate (-FailOn Critical): could not decide.*Exit code 3.*') "An unrated tenant should exit with 3 and say it could not decide (got $($unrated.Code): $($unrated.Text))."

# A level that is not allowed is refused before the script does anything else (no sign-in, no output folder).
$bogusDir = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-gate-' + [guid]::NewGuid().ToString('N'))
$bad = Invoke-Child "`$env:PPCS_DOTSOURCE = ''; & '$quoted' -FailOn Bogus -OutputPath '$($bogusDir.Replace("'", "''"))'"
Assert-That ($bad.Code -ne 0 -and $bad.Text -match 'FailOn' -and $bad.Text -match '(?s)None.*Critical.*High.*Medium.*Low') "An invalid -FailOn should be refused with the allowed values (exit $($bad.Code)): $($bad.Text)"
Assert-That (-not (Test-Path -LiteralPath $bogusDir)) 'An invalid -FailOn should be refused before the output folder is created.'

# ---- 5. run-summary.json and the appendices
function Read-ZipText {
    param([string]$Path, [string]$Entry)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try { $e = $zip.GetEntry($Entry); $r = New-Object System.IO.StreamReader($e.Open()); try { $r.ReadToEnd() } finally { $r.Dispose() } }
    finally { $zip.Dispose() }
}
$root = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-gate-run-' + [guid]::NewGuid().ToString('N'))
try {
    Reset-State
    Add-Finding -Id '9.1' -Title 'Critical gap' -Status Fail -Severity Critical
    Add-Finding -Id '9.2' -Title 'High gap' -Status Warning -Severity High
    $dir = Join-Path $root 'high'
    $html = Write-Report -Dir $dir -Started (Get-Date)
    $summary = [System.IO.File]::ReadAllText((Join-Path $dir 'run-summary.json')) | ConvertFrom-Json
    $gate = $summary.Gate
    Assert-That ($gate.FailOn -eq 'High' -and $gate.Enabled -eq $true -and $gate.Passed -eq $false -and $gate.ExitCode -eq 2 -and $gate.OpenGaps -eq 2 -and $gate.Critical -eq 1 -and $gate.High -eq 1) "run-summary.json should carry the gate (got $($gate | ConvertTo-Json -Compress))."
    Assert-That ($summary.Parameters.FailOn -eq 'High') 'run-summary.json should record -FailOn under Parameters.'
    Assert-That ($script:RunGate.ExitCode -eq 2) 'Write-Report should leave the gate for the end of the run.'
    $page = [System.IO.File]::ReadAllText($html)
    Assert-That ($page -match 'Exit code gate \(-FailOn\)' -and $page -match '2 open gap\(s\) at High or higher') 'The HTML appendix should show the gate.'
    $doc = Read-ZipText (Join-Path $dir 'report.docx') 'word/document.xml'
    Assert-That ($doc -match 'Exit code gate \(-FailOn\)' -and $doc -match '2 open gap') 'The Word appendix should show the gate.'
}
finally { if (Test-Path -LiteralPath $root) { Remove-Item -LiteralPath $root -Recurse -Force } }

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks exit code gate checks failed."
}
# The child processes above leave their exit code in $LASTEXITCODE. A CI step runs this file inside a wrapper that exits with that variable when it is set, which would fail a passing test.
$global:LASTEXITCODE = 0
Write-Output "PASS: $checks exit code gate checks."
