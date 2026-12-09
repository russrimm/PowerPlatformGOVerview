<#
.SYNOPSIS
    Checks that the tests and the CI workflow keep to the test policy: tests run on PowerShell 7, and only a small smoke set also runs on Windows PowerShell 5.1.
.DESCRIPTION
    Invoke-PPCSReview.ps1 supports PowerShell 7 and Windows PowerShell 5.1, but the tests under tools\ are written for PowerShell 7. A small, explicit set of tests
    (the Windows PowerShell 5.1 smoke set, listed in $SmokeTests below and in CONTRIBUTING.md) also runs on Windows PowerShell 5.1, in its own CI job, because
    together they cover the code that exists only for that edition. This test reads tools\*.ps1 and .github\workflows\validate.yml and fails when:
      1. a tools\Test-*.ps1 has no "#requires -Version 7.0" line and is not in the smoke set;
      2. a tools script that is not in the smoke set starts Windows PowerShell (the name powershell or powershell.exe as a command, a process file name or a path);
      3. a workflow step that runs a command has no "shell:", uses a shell other than pwsh, uses "shell: powershell" without being a step named
         "Windows PowerShell 5.1 smoke: ..." that runs only smoke tests, or starts Windows PowerShell from a pwsh step;
      4. a smoke test (or the helper it loads) has a "#requires -Version 7" line, so it could no longer start on Windows PowerShell 5.1;
      5. a test is not run by a "shell: pwsh" step, a smoke test is not also run by a smoke step, or the smoke set names a file that does not exist.
    Every rule is also tested against a made-up violation of the real files (in memory, nothing is written), so this test fails when a rule stops catching it.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.PARAMETER RepoPath
    The repository to check. Default: the folder above this one.
.EXAMPLE
    .\tools\Test-TestPolicy.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$RepoPath)

$ErrorActionPreference = 'Stop'
if (-not $RepoPath) { $RepoPath = Split-Path -Parent $PSScriptRoot }

# The Windows PowerShell 5.1 smoke set. A test belongs here only when it is the sole coverage of code that exists for Windows PowerShell 5.1 (see "The Windows PowerShell 5.1
# smoke set" in CONTRIBUTING.md). These files must not carry a #requires line for PowerShell 7, and a child process they start must use the edition that runs them.
$SmokeTests = @('Test-EndToEnd.ps1', 'Test-ResponseHeaders.ps1', 'Test-Checkpoint.ps1')
$SmokeHelpers = @('EndToEndMock.ps1')
$SmokePrefix = 'Windows PowerShell 5.1 smoke:'
$Requires7 = '"#requires -Version 7.0" after the comment-based help block (before [CmdletBinding()])'

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}
function Assert-NoFailure {
    if ($failures.Count -gt 0) {
        $failures | ForEach-Object { Write-Output "FAIL: $_" }
        throw "$($failures.Count) of $checks test policy checks failed."
    }
}

$AstCache = @{}
function Get-ScriptAst {
    param([string]$Text)
    if (-not $AstCache.ContainsKey($Text)) {
        $errors = $null
        $AstCache[$Text] = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$null, [ref]$errors)
    }
    return $AstCache[$Text]
}

$LaunchCache = @{}
function Test-RequiresPowerShell7 {
    param([string]$Text)
    $requirements = (Get-ScriptAst $Text).ScriptRequirements
    return [bool]($requirements -and $requirements.RequiredPSVersion -and $requirements.RequiredPSVersion -ge [version]'7.0')
}

# The lines where a script names Windows PowerShell as something to start: powershell, powershell.exe or a path that ends in either, as a command, an argument or a file name.
# A comparison (-eq, -ne) only tests a name, so its operands do not count.
function Get-WindowsPowerShellLaunch {
    param([string]$Text)
    if (-not $LaunchCache.ContainsKey($Text)) {
        $found = (Get-ScriptAst $Text).FindAll({
                param($node)
                ($node -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $node -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) -and
                $node.Value -match '(?i)(^|[\\/])powershell(\.exe)?$' -and
                -not ($node.Parent -is [System.Management.Automation.Language.BinaryExpressionAst] -and $node.Parent.Operator.ToString() -match '^[IC]?(eq|ne)$')
            }, $true)
        $LaunchCache[$Text] = @($found | ForEach-Object { $_.Extent.StartLineNumber })
    }
    return $LaunchCache[$Text]
}

# The steps of the workflow with the job they belong to, their name, shell and command. This reads the plain layout the workflow uses (a list under "steps:", one key per line,
# "run:" as one line or a block), which is all the policy needs.
function Get-WorkflowStep {
    param([string]$Text)
    $steps = New-Object System.Collections.Generic.List[object]
    $job = ''
    $inJobs = $false
    $current = $null
    $keyIndent = 0
    $inRun = $false
    foreach ($raw in ($Text -split "`r?`n")) {
        $line = $raw.TrimEnd()
        if ($line -eq '') { if ($inRun) { $current.Run += "`n" }; continue }
        $body = $line.TrimStart()
        $indent = $line.Length - $body.Length
        if ($inRun) {
            if ($indent -gt $keyIndent) { $current.Run += $body + "`n"; continue }
            $inRun = $false
        }
        if ($body.StartsWith('#')) { continue }
        if ($indent -eq 0) { $inJobs = ($body -eq 'jobs:'); $current = $null; continue }
        if ($inJobs -and $indent -eq 2 -and $body -match '^([A-Za-z0-9_-]+):\s*$') { $job = $Matches[1]; $current = $null; continue }
        if ($body.StartsWith('- ')) {
            $current = [pscustomobject]@{ Job = $job; Name = ''; Shell = ''; Run = '' }
            $steps.Add($current)
            $keyIndent = $indent + 2
            $body = $body.Substring(2)
        }
        elseif (-not $current -or $indent -ne $keyIndent) { continue }
        if ($body -match '^([A-Za-z0-9_-]+):\s*(.*)$') {
            $value = $Matches[2].Trim()
            switch ($Matches[1]) {
                'name' { $current.Name = $value.Trim([char]39, [char]34) }
                'shell' { $current.Shell = $value }
                'run' { if ($value -match '^[|>][+-]?$') { $inRun = $true } else { $current.Run = $value } }
            }
        }
    }
    return $steps.ToArray()
}

function Test-ScriptReference {
    param([string]$Text, [string]$FileName)
    return [regex]::IsMatch($Text, '(?<![\w-])' + [regex]::Escape([IO.Path]::GetFileNameWithoutExtension($FileName)) + '(?:\.ps1)?(?![\w-])')
}

# Every way the files and the workflow break the policy, each as a sentence that says what to do.
function Get-PolicyProblem {
    param([hashtable]$Tool, [string]$Workflow)
    $problems = New-Object System.Collections.Generic.List[string]
    $steps = @(Get-WorkflowStep $Workflow)
    $names = @($Tool.Keys | Sort-Object)
    $smoke = @($SmokeTests) + @($SmokeHelpers)
    $smokeList = ($SmokeTests -join ', ')

    foreach ($n in $smoke) {
        if (-not $Tool.ContainsKey($n)) { $problems.Add("The smoke set in tools\Test-TestPolicy.ps1 names tools\$n, which does not exist. Remove it from the smoke set (here, in CONTRIBUTING.md and in the smoke job of .github\workflows\validate.yml) or restore the file.") }
    }
    foreach ($n in $names) {
        $isSmoke = $smoke -contains $n
        $hasRequires = Test-RequiresPowerShell7 $Tool[$n]
        if ($n -like 'Test-*' -and -not $isSmoke -and -not $hasRequires) {
            $problems.Add("tools\$n has no '#requires -Version 7.0' line. Tests run on PowerShell 7 only: add $Requires7, run it with pwsh, and give its workflow step 'shell: pwsh'. Only the Windows PowerShell 5.1 smoke tests ($smokeList) may leave it out.")
        }
        if ($isSmoke -and $hasRequires) {
            $problems.Add("tools\$n is in the Windows PowerShell 5.1 smoke set but has a '#requires -Version 7' line, so the smoke job could not start it. Remove the line (the file must run on PowerShell 7 and on Windows PowerShell 5.1), or take it out of the smoke set in tools\Test-TestPolicy.ps1, CONTRIBUTING.md and .github\workflows\validate.yml if it no longer covers code that exists only for Windows PowerShell 5.1.")
        }
        if (-not $isSmoke) {
            foreach ($line in (Get-WindowsPowerShellLaunch $Tool[$n])) {
                $problems.Add("tools\$n (line $line) starts Windows PowerShell. Start the process that runs the test instead: use (Get-Process -Id `$PID).Path for a child process, so it is pwsh when the test runs on PowerShell 7. Only the smoke tests ($smokeList) run on Windows PowerShell 5.1.")
            }
        }
    }

    foreach ($s in $steps) {
        if (-not $s.Run) { continue }
        $label = if ($s.Name) { "'$($s.Name)'" } else { "the step that runs '$($s.Run.Trim())'" }
        if (-not $s.Shell) { $problems.Add("Step $label has no 'shell:'. Add 'shell: pwsh' so the step does not depend on the runner default.") }
        elseif ($s.Shell -ne 'pwsh' -and $s.Shell -ne 'powershell') { $problems.Add("Step $label uses 'shell: $($s.Shell)'. Use 'shell: pwsh'.") }
        elseif ($s.Shell -eq 'powershell') {
            if (-not $s.Name.StartsWith($SmokePrefix)) {
                $problems.Add("Step $label uses 'shell: powershell' but is not a Windows PowerShell 5.1 smoke step. Use 'shell: pwsh'. Only steps named '$SmokePrefix ...' in the smoke job, which run only $smokeList, may use Windows PowerShell 5.1.")
            }
            foreach ($n in $names) {
                if ($smoke -notcontains $n -and (Test-ScriptReference $s.Run $n)) {
                    $problems.Add("Step $label runs tools\$n on Windows PowerShell 5.1, but it is not in the smoke set ($smokeList). Use 'shell: pwsh', or add the test to the smoke set only when it is the sole coverage of code that exists for Windows PowerShell 5.1.")
                }
            }
        }
        elseif ($s.Run -match '(?im)(^|[\s&;|(''"])powershell(\.exe)?[''"]?\s+-(File|Command|NoProfile|NonInteractive|ExecutionPolicy|EncodedCommand)\b|Start-Process\s+[''"]?powershell\b') {
            $problems.Add("Step $label starts Windows PowerShell from a pwsh step. Run the script directly (it is already running on PowerShell 7), or move it to the smoke job if it is a smoke test.")
        }
    }

    foreach ($n in @($names | Where-Object { $_ -like 'Test-*.ps1' })) {
        if (-not @($steps | Where-Object { $_.Shell -eq 'pwsh' -and (Test-ScriptReference $_.Run $n) })) {
            $problems.Add("tools\$n is not run by a 'shell: pwsh' step in .github\workflows\validate.yml. Add a step with 'shell: pwsh' that runs it.")
        }
    }
    foreach ($n in $SmokeTests) {
        if (-not @($steps | Where-Object { $_.Shell -eq 'powershell' -and $_.Name.StartsWith($SmokePrefix) -and (Test-ScriptReference $_.Run $n) })) {
            $problems.Add("tools\$n is in the smoke set but no '$SmokePrefix ...' step with 'shell: powershell' runs it. Add one to the smoke job in .github\workflows\validate.yml, or take the test out of the smoke set.")
        }
    }
    return $problems.ToArray()
}

# ---- the real files
$tools = @{}
foreach ($f in Get-ChildItem -LiteralPath (Join-Path $RepoPath 'tools') -Filter *.ps1) { $tools[$f.Name] = [IO.File]::ReadAllText($f.FullName) }
$workflow = [IO.File]::ReadAllText((Join-Path $RepoPath '.github\workflows\validate.yml')) -replace "`r`n", "`n"
Assert-That ($tools.Count -gt 20) "tools\ holds $($tools.Count) scripts, which is not plausible."
Assert-That (@(Get-WorkflowStep $workflow | Where-Object { $_.Run }).Count -gt 20) 'The workflow should list more than 20 steps that run a command.'
Assert-That (@(Get-WorkflowStep $workflow | Where-Object { $_.Shell -eq 'powershell' }).Count -ge 2) 'The workflow should have a Windows PowerShell 5.1 smoke job with its steps.'
foreach ($problem in (Get-PolicyProblem $tools $workflow)) { Assert-That $false $problem }
# The made-up violations below start from the real files, so they only make sense when the real files are in order.
Assert-NoFailure

# ---- each rule against a made-up violation of the real files
function Copy-ToolSet {
    $copy = @{}
    foreach ($k in $tools.Keys) { $copy[$k] = $tools[$k] }
    return $copy
}
function Edit-Text {
    param([string]$Text, [string]$Pattern, [string]$Replacement)
    $new = [regex]::Replace($Text, $Pattern, $Replacement)
    if ($new -ceq $Text) { throw "A negative case of tools\Test-TestPolicy.ps1 did not change the text (pattern $Pattern), so it proves nothing. Update the case to the current files." }
    return $new
}
function Assert-Violation {
    param([string]$Name, [hashtable]$Tool, [string]$Flow, [string]$Pattern)
    $found = @(Get-PolicyProblem $Tool $Flow)
    Assert-That (@($found | Where-Object { $_ -match $Pattern }).Count -gt 0) "Negative case '$Name' should be reported (matching '$Pattern'); got: $(if ($found.Count) { $found -join ' | ' } else { 'nothing' })."
}
function Assert-Clean {
    param([string]$Name, [hashtable]$Tool, [string]$Flow)
    $found = @(Get-PolicyProblem $Tool $Flow)
    Assert-That ($found.Count -eq 0) "Positive case '$Name' should be allowed; got: $($found -join ' | ')."
}
$extraSmokeStep = "`n      - name: '$SmokePrefix security'`n        shell: powershell`n        run: .\tools\Test-Security.ps1`n"

# 1. a test without the #requires line, a test that asks for an older version, and a new test that is not in the workflow
$t = Copy-ToolSet; $t['Test-Security.ps1'] = Edit-Text $t['Test-Security.ps1'] '(?m)^#requires -Version 7\.0\r?\n' ''
Assert-Violation 'a test without #requires' $t $workflow "Test-Security\.ps1 has no '#requires -Version 7\.0' line.*add .*#requires -Version 7\.0"
$t = Copy-ToolSet; $t['Test-RunGate.ps1'] = Edit-Text $t['Test-RunGate.ps1'] '(?m)^#requires -Version 7\.0' '#requires -Version 5.1'
Assert-Violation 'a test that asks for Windows PowerShell 5.1' $t $workflow "Test-RunGate\.ps1 has no '#requires -Version 7\.0' line"
$t = Copy-ToolSet; $t['Test-NewThing.ps1'] = "[CmdletBinding()]`nparam()`n'ok'`n"
Assert-Violation 'a new test without #requires' $t $workflow "Test-NewThing\.ps1 has no '#requires -Version 7\.0' line"
Assert-Violation 'a new test that no step runs' $t $workflow "Test-NewThing\.ps1 is not run by a 'shell: pwsh' step"

# 2. a tools script that starts Windows PowerShell
$t = Copy-ToolSet; $t['Test-RunGate.ps1'] += "`n& powershell.exe -NoProfile -Command 1`n"
Assert-Violation 'a test that runs powershell.exe' $t $workflow 'Test-RunGate\.ps1 \(line \d+\) starts Windows PowerShell.*\(Get-Process -Id \$PID\)\.Path'
$t = Copy-ToolSet; $t['Test-OfficeReports.ps1'] += "`n`$exe = if (`$PSVersionTable.PSEdition -eq 'Core') { 'pwsh' } else { 'powershell' }`n"
Assert-Violation 'an edition-branching child process' $t $workflow 'Test-OfficeReports\.ps1 \(line \d+\) starts Windows PowerShell'
$t = Copy-ToolSet; $t['Export-CheckTable.ps1'] += "`n`$p = Join-Path `$env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'`n"
Assert-Violation 'a helper that names the powershell.exe path' $t $workflow 'Export-CheckTable\.ps1 \(line \d+\) starts Windows PowerShell'
$t = Copy-ToolSet; $t['Test-StepProgress.ps1'] += "`nStart-Process powershell -ArgumentList '-File x.ps1'`n"
Assert-Violation 'a test that uses Start-Process powershell' $t $workflow 'Test-StepProgress\.ps1 \(line \d+\) starts Windows PowerShell'
$t = Copy-ToolSet; $t['Test-EndToEnd.ps1'] += "`n`$x = 'powershell'`n"
Assert-Clean 'a smoke test may name the edition it starts' $t $workflow

# 3. workflow steps
$flow = Edit-Text $workflow '(?m)^        shell: pwsh\n(\s+run: \.\\tools\\Test-RunGate\.ps1)' "        shell: powershell`n`$1"
Assert-Violation 'a test step on Windows PowerShell 5.1' $tools $flow "gate counts the right findings.*uses 'shell: powershell' but is not a Windows PowerShell 5\.1 smoke step"
Assert-Violation 'a test on Windows PowerShell 5.1 outside the smoke set' $tools $flow 'runs tools\\Test-RunGate\.ps1 on Windows PowerShell 5\.1, but it is not in the smoke set'
$flow = Edit-Text $workflow '(?m)^        shell: pwsh\n(\s+run: \.\\tools\\Test-StepProgress\.ps1)' '$1'
Assert-Violation 'a step without a shell' $tools $flow "The long per-environment steps.*has no 'shell:'\. Add 'shell: pwsh'"
$flow = Edit-Text $workflow '(?m)^        shell: pwsh\n(\s+run: \.\\tools\\Test-StepProgress\.ps1)' "        shell: cmd`n`$1"
Assert-Violation 'a step with another shell' $tools $flow "uses 'shell: cmd'\. Use 'shell: pwsh'"
Assert-Violation 'a smoke step that runs a test outside the smoke set' $tools ($workflow + $extraSmokeStep) 'security.*runs tools\\Test-Security\.ps1 on Windows PowerShell 5\.1, but it is not in the smoke set'
$flow = $workflow + "`n      - name: Another check`n        shell: powershell`n        run: .\tools\Test-EndToEnd.ps1`n"
Assert-Violation 'an unlabeled Windows PowerShell 5.1 step' $tools $flow "'Another check' uses 'shell: powershell' but is not a Windows PowerShell 5\.1 smoke step"
$flow = $workflow + "`n      - name: Start the old way`n        shell: pwsh`n        run: powershell -NoProfile -File .\tools\Test-EndToEnd.ps1`n"
Assert-Violation 'a pwsh step that starts powershell' $tools $flow "'Start the old way' starts Windows PowerShell from a pwsh step"
$flow = $workflow + "`n      - name: Start the old way`n        shell: pwsh`n        run: |`n          & 'powershell.exe' -NoProfile -File .\tools\Test-EndToEnd.ps1`n"
Assert-Violation 'a pwsh block that starts powershell.exe' $tools $flow "'Start the old way' starts Windows PowerShell from a pwsh step"
Assert-Clean 'a pwsh step may mention Windows PowerShell in text' $tools ($workflow + "`n      - name: Say it`n        shell: pwsh`n        run: 'Windows PowerShell 5.1 runs only the smoke tests'`n")

# 4. a smoke test or its helper with a #requires line for PowerShell 7
$t = Copy-ToolSet; $t['Test-ResponseHeaders.ps1'] = "#requires -Version 7.0`n" + $t['Test-ResponseHeaders.ps1']
Assert-Violation 'a smoke test with #requires' $t $workflow "Test-ResponseHeaders\.ps1 is in the Windows PowerShell 5\.1 smoke set but has a '#requires -Version 7' line.*Remove the line"
$t = Copy-ToolSet; $t['EndToEndMock.ps1'] = "#requires -Version 7.0`n" + $t['EndToEndMock.ps1']
Assert-Violation 'the smoke helper with #requires' $t $workflow 'EndToEndMock\.ps1 is in the Windows PowerShell 5\.1 smoke set but has a'

# 5. coverage: a test that no pwsh step runs, a smoke test that no smoke step runs, a smoke set that names a missing file
$flow = Edit-Text $workflow '(?m)^(\s+run: )\.\\tools\\Test-StepProgress\.ps1' '$1.\tools\Test-Other.ps1'
Assert-Violation 'a test that no step runs' $tools $flow "Test-StepProgress\.ps1 is not run by a 'shell: pwsh' step"
$flow = Edit-Text $workflow '(?m)^        shell: powershell\n(\s+timeout-minutes: 15\n\s+run: \.\\tools\\Test-Checkpoint\.ps1)' "        shell: pwsh`n`$1"
Assert-Violation 'a smoke test that only runs on PowerShell 7' $tools $flow "Test-Checkpoint\.ps1 is in the smoke set but no 'Windows PowerShell 5\.1 smoke: \.\.\.' step"
$t = Copy-ToolSet; $t.Remove('EndToEndMock.ps1')
Assert-Violation 'a smoke set that names a missing file' $t $workflow 'names tools\\EndToEndMock\.ps1, which does not exist'

Assert-NoFailure
Write-Output "PASS: $checks test policy checks ($($tools.Count) scripts, the workflow and each rule against made-up violations)."
