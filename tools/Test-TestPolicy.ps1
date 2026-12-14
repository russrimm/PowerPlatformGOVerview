<#
.SYNOPSIS
    Checks that the tests and the CI workflow keep to the PowerShell 7 policy: everything runs on PowerShell 7, and only the refusal test starts Windows PowerShell 5.1.
.DESCRIPTION
    Invoke-PPCSReview.ps1 needs PowerShell 7 and ends at once with a message in Windows PowerShell 5.1 (tools\Test-PowerShell7Required.ps1 tests that message). So every test
    under tools\ is written for PowerShell 7, and the CI workflow runs every step with pwsh. This test reads tools\*.ps1 and .github\workflows\validate.yml and fails when:
      1. a tools\Test-*.ps1 has no "#requires -Version 7.0" line;
      2. a tools script other than the refusal test (Test-PowerShell7Required.ps1, the one test that starts powershell.exe to prove the refusal) starts Windows PowerShell
         (the name powershell or powershell.exe as a command, a process file name or a path);
      3. a workflow step that runs a command has no "shell:", uses a shell other than pwsh (this includes "shell: powershell"), or starts Windows PowerShell in its command;
      4. a test is not run by a "shell: pwsh" step, or the refusal test is missing.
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

# The one test that starts Windows PowerShell 5.1 (as a child process of PowerShell 7) to prove that the script refuses it.
$RefusalTest = 'Test-PowerShell7Required.ps1'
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

    if (-not $Tool.ContainsKey($RefusalTest)) { $problems.Add("tools\$RefusalTest does not exist. It proves that Windows PowerShell 5.1 is refused with the install command, so the refusal has no test without it. Restore the file.") }
    foreach ($n in $names) {
        if ($n -like 'Test-*' -and -not (Test-RequiresPowerShell7 $Tool[$n])) {
            $problems.Add("tools\$n has no '#requires -Version 7.0' line. Tests run on PowerShell 7 only: add $Requires7, run it with pwsh, and give its workflow step 'shell: pwsh'.")
        }
        if ($n -ne $RefusalTest) {
            foreach ($line in (Get-WindowsPowerShellLaunch $Tool[$n])) {
                $problems.Add("tools\$n (line $line) starts Windows PowerShell. Start the process that runs the test instead: use (Get-Process -Id `$PID).Path for a child process, so it is pwsh. Only tools\$RefusalTest starts Windows PowerShell 5.1, to prove the refusal.")
            }
        }
    }

    foreach ($s in $steps) {
        if (-not $s.Run) { continue }
        $label = if ($s.Name) { "'$($s.Name)'" } else { "the step that runs '$($s.Run.Trim())'" }
        if (-not $s.Shell) { $problems.Add("Step $label has no 'shell:'. Add 'shell: pwsh' so the step does not depend on the runner default.") }
        elseif ($s.Shell -ne 'pwsh') { $problems.Add("Step $label uses 'shell: $($s.Shell)'. Use 'shell: pwsh': nothing in CI runs on Windows PowerShell 5.1 except the child process of tools\$RefusalTest.") }
        elseif ($s.Run -match '(?im)(^|[\s&;|(''"])powershell(\.exe)?[''"]?\s+-(File|Command|NoProfile|NonInteractive|ExecutionPolicy|EncodedCommand)\b|Start-Process\s+[''"]?powershell\b') {
            $problems.Add("Step $label starts Windows PowerShell from a pwsh step. Run the script directly (it is already running on PowerShell 7); only tools\$RefusalTest starts Windows PowerShell 5.1.")
        }
    }

    foreach ($n in @($names | Where-Object { $_ -like 'Test-*.ps1' })) {
        if (-not @($steps | Where-Object { $_.Shell -eq 'pwsh' -and (Test-ScriptReference $_.Run $n) })) {
            $problems.Add("tools\$n is not run by a 'shell: pwsh' step in .github\workflows\validate.yml. Add a step with 'shell: pwsh' that runs it.")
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

# 1. a test without the #requires line, a test that asks for an older version, a new test that is not in the workflow, and a missing refusal test
$t = Copy-ToolSet; $t['Test-Security.ps1'] = Edit-Text $t['Test-Security.ps1'] '(?m)^#requires -Version 7\.0\r?\n' ''
Assert-Violation 'a test without #requires' $t $workflow "Test-Security\.ps1 has no '#requires -Version 7\.0' line.*add .*#requires -Version 7\.0"
$t = Copy-ToolSet; $t['Test-RunGate.ps1'] = Edit-Text $t['Test-RunGate.ps1'] '(?m)^#requires -Version 7\.0' '#requires -Version 5.1'
Assert-Violation 'a test that asks for Windows PowerShell 5.1' $t $workflow "Test-RunGate\.ps1 has no '#requires -Version 7\.0' line"
$t = Copy-ToolSet; $t['Test-NewThing.ps1'] = "[CmdletBinding()]`nparam()`n'ok'`n"
Assert-Violation 'a new test without #requires' $t $workflow "Test-NewThing\.ps1 has no '#requires -Version 7\.0' line"
Assert-Violation 'a new test that no step runs' $t $workflow "Test-NewThing\.ps1 is not run by a 'shell: pwsh' step"
$t = Copy-ToolSet; $t.Remove($RefusalTest)
Assert-Violation 'a missing refusal test' $t $workflow "tools\\$([regex]::Escape($RefusalTest)) does not exist"
$t = Copy-ToolSet; $t['Test-RunGate.ps1'] = Edit-Text $t['Test-RunGate.ps1'] '(?m)^#requires -Version 7\.0' '#requires -Version 7.4'
Assert-Clean 'a test may ask for a later PowerShell 7 version' $t $workflow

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
Assert-Violation 'a test that names the edition it starts' $t $workflow 'Test-EndToEnd\.ps1 \(line \d+\) starts Windows PowerShell'
$t = Copy-ToolSet; $t['Test-EndToEnd.ps1'] += "`nif (`$name -eq 'powershell') { 1 }`n"
Assert-Clean 'a comparison with the name is not a launch' $t $workflow
Assert-Clean 'the refusal test may start powershell.exe' $tools $workflow

# 3. workflow steps
$flow = Edit-Text $workflow '(?m)^        shell: pwsh\n(\s+run: \.\\tools\\Test-RunGate\.ps1)' "        shell: powershell`n`$1"
Assert-Violation 'a test step on Windows PowerShell 5.1' $tools $flow "gate counts the right findings.*uses 'shell: powershell'\. Use 'shell: pwsh'"
$flow = Edit-Text $workflow '(?m)^        shell: pwsh\n(\s+run: \.\\tools\\Test-StepProgress\.ps1)' '$1'
Assert-Violation 'a step without a shell' $tools $flow "The long per-environment steps.*has no 'shell:'\. Add 'shell: pwsh'"
$flow = Edit-Text $workflow '(?m)^        shell: pwsh\n(\s+run: \.\\tools\\Test-StepProgress\.ps1)' "        shell: cmd`n`$1"
Assert-Violation 'a step with another shell' $tools $flow "uses 'shell: cmd'\. Use 'shell: pwsh'"
$flow = $workflow + "`n      - name: Windows PowerShell 5.1 smoke: the old job`n        shell: powershell`n        run: .\tools\Test-EndToEnd.ps1`n"
Assert-Violation 'a Windows PowerShell 5.1 smoke step comes back' $tools $flow "'Windows PowerShell 5\.1 smoke: the old job' uses 'shell: powershell'"
$flow = $workflow + "`n      - name: Start the old way`n        shell: pwsh`n        run: powershell -NoProfile -File .\tools\Test-EndToEnd.ps1`n"
Assert-Violation 'a pwsh step that starts powershell' $tools $flow "'Start the old way' starts Windows PowerShell from a pwsh step"
$flow = $workflow + "`n      - name: Start the old way`n        shell: pwsh`n        run: |`n          & 'powershell.exe' -NoProfile -File .\tools\Test-EndToEnd.ps1`n"
Assert-Violation 'a pwsh block that starts powershell.exe' $tools $flow "'Start the old way' starts Windows PowerShell from a pwsh step"
Assert-Clean 'a pwsh step may mention Windows PowerShell in text' $tools ($workflow + "`n      - name: Say it`n        shell: pwsh`n        run: 'Windows PowerShell 5.1 is refused by the script'`n")

# 4. coverage: a test that no pwsh step runs, the refusal test among them
$flow = Edit-Text $workflow '(?m)^(\s+run: )\.\\tools\\Test-StepProgress\.ps1' '$1.\tools\Test-Other.ps1'
Assert-Violation 'a test that no step runs' $tools $flow "Test-StepProgress\.ps1 is not run by a 'shell: pwsh' step"
$flow = Edit-Text $workflow "(?m)^(\s+run: )\.\\tools\\$([regex]::Escape($RefusalTest))" '$1.\tools\Test-Other.ps1'
Assert-Violation 'a refusal test that no step runs' $tools $flow "$([regex]::Escape($RefusalTest)) is not run by a 'shell: pwsh' step"

Assert-NoFailure
Write-Output "PASS: $checks test policy checks ($($tools.Count) scripts, the workflow and each rule against made-up violations)."
