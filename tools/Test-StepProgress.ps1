<#
.SYNOPSIS
    Checks that the long loops over environments tell the console how far they are, and stay quiet when they are fast.
.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE) and checks that:
      1. Get-LoopProgress and Step-LoopProgress print "<step>: n of N <noun>(s) done, <time> elapsed..." only when the interval has passed since the loop started
         or since its last line, never in the first pass, and never a name or an address;
      2. every loop in the script that makes calls for each Dataverse environment, each environment, each flow or each app environment starts its pass with
         Step-LoopProgress and has its own Get-LoopProgress (found in the syntax tree, so a new loop that is written without one is caught);
      3. the real steps print their lines (Dataverse, security settings, agent topics, agent access control, flow definitions, access review, teams, business units,
         author roles, application users, service endpoints, Copilot credit controls, environment settings, Managed Environment settings, flow runs, app sharing,
         and the inventory pages), print nothing at the default interval for a fast run, and print no environment name, address or token.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.EXAMPLE
    .\tools\Test-StepProgress.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath 3>$null
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

function Get-InfoLine {
    param([scriptblock]$Action)
    @(& $Action 6>&1 | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { ([string]$_.MessageData) })
}

# ---- 1. the helpers
$script:ProgressSeconds = 0
$p = Get-LoopProgress 'Demo step' 3
$lines = Get-InfoLine { foreach ($i in 1..3) { Step-LoopProgress $p } }
Assert-That ($lines.Count -eq 2) "Three passes at interval 0 should print two lines, none in the first pass (got $($lines.Count))."
Assert-That ($lines[0] -match '^  Demo step: 1 of 3 environment\(s\) done, \d+ s elapsed\.\.\.$') "The first line should count the done passes (got '$($lines[0])')."
Assert-That ($lines[1] -match '^  Demo step: 2 of 3 environment\(s\) done, ') "The second line should say 2 of 3 (got '$($lines[1])')."
$p = Get-LoopProgress 'Flows' 2 'flow'
Assert-That (@(Get-InfoLine { foreach ($i in 1..2) { Step-LoopProgress $p } })[0] -like '  Flows: 1 of 2 flow(s) done,*') 'The noun should be the one given.'
$p = Get-LoopProgress 'Single' 1
Assert-That ((Get-InfoLine { Step-LoopProgress $p }).Count -eq 0) 'A loop with one pass prints nothing.'

$script:ProgressSeconds = 900
$p = Get-LoopProgress 'Quiet' 50
Assert-That ((Get-InfoLine { foreach ($i in 1..50) { Step-LoopProgress $p } }).Count -eq 0) 'A fast loop stays quiet at the default kind of interval.'

$script:ProgressSeconds = 1
$p = Get-LoopProgress 'Slow' 5
$lines = Get-InfoLine {
    Step-LoopProgress $p
    Start-Sleep -Milliseconds 1200
    Step-LoopProgress $p
    Step-LoopProgress $p
    Start-Sleep -Milliseconds 1200
    Step-LoopProgress $p
    Step-LoopProgress $p
}
Assert-That ($lines.Count -eq 2) "With a 1 s interval and two waits there should be two lines, not one for every pass (got $($lines.Count): $($lines -join ' | '))."
Assert-That ($lines.Count -eq 2 -and $lines[0] -like '*: 1 of 5 *' -and $lines[1] -like '*: 3 of 5 *') 'The lines should count the passes that are done when they are printed.'
Assert-That ($script:ProgressSeconds -eq 1) 'The tests change the interval; the script default is checked below.'

# ---- 2. every per-environment loop reports its progress (syntax tree of the script)
$tokens = $null; $parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$tokens, [ref]$parseErrors)
$loops = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.ForEachStatementAst] }, $true))
$targetLoops = @($loops | Where-Object { $_.Condition.Extent.Text -match '^(\$targets|\$cand|\$envIds|\(\$missing \| Select-Object -First \$MaxEnvironmentSettingsCalls\))$' })
Assert-That ($targetLoops.Count -ge 16) "Expected at least 16 loops over environments, flows or app environments; found $($targetLoops.Count)."
foreach ($loop in $targetLoops) {
    $first = $loop.Body.Statements | Select-Object -First 1
    $starts = $first -and $first.Extent.Text -match '^Step-LoopProgress \$progress$'
    Assert-That ([bool]$starts) "The loop over $($loop.Condition.Extent.Text) at line $($loop.Extent.StartLineNumber) should call Step-LoopProgress first in each pass."
    $fn = $loop.Parent; while ($fn -and $fn -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $fn = $fn.Parent }
    $assigned = @($fn.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$progress' -and $n.Right.Extent.Text -match '^Get-LoopProgress ' }, $true)).Count
    Assert-That ($assigned -ge 1) "The loop at line $($loop.Extent.StartLineNumber) needs a `$progress from Get-LoopProgress in the same function."
}
$calls = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Step-LoopProgress' }, $true)).Count
Assert-That ($calls -eq $targetLoops.Count) "Every Step-LoopProgress call should belong to one of those loops (calls $calls, loops $($targetLoops.Count))."

# ---- 3. the real steps
$secretName = 'Contoso-Secret-Environment'
function Get-AccessTokenFor { param([string]$Resource) 'tok-SECRET-0123456789' }
$script:PostCalls = 0
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    if ($Uri -match 'resourcequery/resources/query') {
        $script:PostCalls++
        $page = @{ data = @(@{ name = "row$($script:PostCalls)" }) }
        if ($script:PostCalls -lt 3) { $page.skipToken = "t$($script:PostCalls)" }
        return [pscustomobject]@{ StatusCode = 200; Content = ($page | ConvertTo-Json -Compress -Depth 5) }
    }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}
function Reset-State {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Usage.Clear(); $script:EnvFacts = @{}; $script:EnvMap = @{}
    $script:DvLimitNoted = $false; $script:DvNoUrlNoted = $false; $script:DvTeams = @{}; $script:DvTeamMembers = @{}; $script:DvMemberFailures = @{}
}
function New-TestEnvironment {
    param([int]$N)
    [pscustomobject]@{
        Id = "00000000-0000-0000-0000-00000000000$N"; Name = "$secretName $N"; Type = 'Production'; CreatedById = ''; CreatedAt = '2025-01-01'; Url = "https://org$N.crm.dynamics.com"
        DataverseId = "dv-$N"; SecurityGroupId = ''; GroupId = ''; Group = ''; IsManaged = $true; Apps = 1; Flows = 1; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates'
    }
}
$testEnvs = @{}
foreach ($n in 1..4) { $e = New-TestEnvironment $n; $testEnvs[$e.Id] = $e }

$steps = @(
    @{ Label = 'Dataverse (per environment)'; Run = { Test-Dataverse -EnvMap $testEnvs } }
    @{ Label = 'Dataverse security settings'; Run = { Test-DataverseEnvironmentSecurity -EnvMap $testEnvs } }
    @{ Label = 'Agent topics and knowledge'; Run = { Test-DeepAgents -EnvMap $testEnvs -AgentView @() } }
    @{ Label = 'Agent access control'; Run = { Test-AgentAccessControl -EnvMap $testEnvs -AgentView @() } }
    @{ Label = 'Flow definitions'; Run = { Test-DeepFlows -EnvMap $testEnvs } }
    @{ Label = 'Dataverse access review'; Run = { Test-DataverseAccess -EnvMap $testEnvs } }
    @{ Label = 'Dataverse teams'; Run = { Test-DataverseTeam -EnvMap $testEnvs } }
    @{ Label = 'Business units and column security'; Run = { Test-DataverseStructure -EnvMap $testEnvs } }
    @{ Label = 'Agent author roles'; Run = { Test-DataverseAuthorRole -EnvMap $testEnvs } }
    @{ Label = 'Application users'; Run = { Test-DataverseApplicationUser -EnvMap $testEnvs } }
    @{ Label = 'Service endpoints and variables'; Run = { Test-DataverseIntegration -EnvMap $testEnvs } }
    @{ Label = 'Copilot credit controls'; Run = { Test-CreditControls -EnvMap $testEnvs } }
    @{ Label = 'Environment settings'; Run = { Test-EnvironmentSettings -EnvMap $testEnvs } }
    @{ Label = 'Managed Environment settings'; Run = { Test-ManagedEnvironmentConfiguration -EnvMap $testEnvs } }
)
foreach ($step in $steps) {
    foreach ($interval in 0, 900) {
        $script:ProgressSeconds = $interval
        Reset-State
        $script:EnvMap = $testEnvs
        $err = $null
        $lines = @()
        try { $lines = Get-InfoLine $step.Run } catch { $err = $_.Exception.Message }
        Assert-That ($null -eq $err) "$($step.Label) should run against empty answers (interval $interval): $err"
        $mine = @($lines | Where-Object { $_ -like "  $($step.Label): *" })
        if ($interval -eq 0) {
            Assert-That ($mine.Count -eq 3) "$($step.Label) should print 3 lines for 4 environments at interval 0 (got $($mine.Count) of $($lines.Count) lines)."
            Assert-That ($mine.Count -ge 1 -and $mine[0] -like "  $($step.Label): 1 of 4 environment(s) done, *") "$($step.Label) should start with '1 of 4 environment(s) done' (got '$($mine[0])')."
        }
        else { Assert-That ($mine.Count -eq 0) "$($step.Label) should print nothing for a fast run (got $($mine.Count))." }
        Assert-That (($lines -join "`n") -notmatch 'Contoso|crm\.dynamics|https?://|tok-SECRET|org\d') "$($step.Label) must not print an environment name, an address or a token (interval $interval)."
    }
}

# Flow runs and app sharing loop over resources of the inventory.
$script:ProgressSeconds = 0
Reset-State
$script:EnvMap = $testEnvs
$flows = @(1..4 | ForEach-Object { [pscustomobject]@{ name = "flow-$_"; type = 'microsoft.powerautomate/cloudflows'; properties = [pscustomobject]@{ displayName = "Flow $_"; environmentId = "00000000-0000-0000-0000-000000000001"; workflowEntityId = "wf-$_"; ownerId = ''; lastModifiedAt = '2026-01-01' } } })
$mine = @(Get-InfoLine { $null = Get-FlowRunStats -Inv @{ Flows = @{ Ok = $true; Data = $flows } } -EnvMap $testEnvs } | Where-Object { $_ -like '  Flow runs: *' })
Assert-That ($mine.Count -eq 3 -and $mine[0] -like '  Flow runs: 1 of 4 flow(s) done, *') "Flow run sampling should count flows (got $($mine.Count): $($mine -join ' | '))."
$apps = @(1..4 | ForEach-Object { [pscustomobject]@{ name = "app-$_"; properties = [pscustomobject]@{ displayName = "App $_"; environmentId = "00000000-0000-0000-0000-00000000000$_" } } })
$mine = @(Get-InfoLine { $null = Get-AppReach -Inv @{ Apps = @{ Ok = $true; Data = $apps } } -EnvMap $testEnvs } | Where-Object { $_ -like '  App sharing: *' })
Assert-That ($mine.Count -eq 3 -and $mine[0] -like '  App sharing: 1 of 4 environment(s) done, *') "App sharing should count environments (got $($mine.Count): $($mine -join ' | '))."

# The inventory says how far a query with more pages is, and is quiet for a query with one page.
$script:PostCalls = 0
$lines = Get-InfoLine { $r = Invoke-InventoryQuery 'Inventory: apps' @() }
Assert-That ($lines.Count -eq 2 -and $lines[0] -match '^  Inventory: apps: 1 row\(s\) read so far, \d+ s elapsed\.\.\.$' -and $lines[1] -like '  Inventory: apps: 2 row(s) read so far, *') "A query with three pages should print a line after the first two (got $($lines -join ' | '))."
$script:PostCalls = 5
Assert-That ((Get-InfoLine { $r = Invoke-InventoryQuery 'Inventory: flows' @() }).Count -eq 0) 'A query with one page prints nothing.'

# ---- the default interval is the one the README names
$fresh = & { $env:PPCS_DOTSOURCE = '1'; . $ScriptPath 3>$null; $script:ProgressSeconds }
Assert-That ($fresh -eq 15) "The default interval should be 15 seconds (got $fresh)."

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks step progress checks failed."
}
Write-Output "PASS: $checks step progress checks."
