<#
.SYNOPSIS
    Checks the optional parallel reading of Dataverse environments (-DataverseParallelism).
.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE) and checks that:
      1. -DataverseParallelism defaults to 1, refuses values outside 1 to 52, and mirrors into $script:DvParallelism;
      2. the scan forecast and coverage wording follow the parallelism;
      3. the shared Dataverse limiter limits concurrency, the starts per window and pauses on Retry-After;
      4. the batch orchestrator runs inline at parallelism 1 and merges worker records in target order;
      5. a runspace pool reads environments together with the same output as a sequential run.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.EXAMPLE
    .\tools\Test-DataverseParallel.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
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

$hostExe = (Get-Process -Id $PID).Path
$quoted = $ScriptPath.Replace("'", "''")

# ---- 1. the parameter and the setting
Assert-That ($DataverseParallelism -eq 1) "The default -DataverseParallelism should be 1 (got $DataverseParallelism)."
Assert-That ($script:DvParallelism -eq 1) "`$script:DvParallelism should mirror the default 1 (got $script:DvParallelism)."
$ErrorActionPreference = 'Continue'
foreach ($bad in 0, 53) {
    $out = & $hostExe -NoProfile -Command "`$env:PPCS_DOTSOURCE = '1'; . '$quoted' -DataverseParallelism $bad 3>`$null" 2>&1 | Out-String
    Assert-That ($out -match 'DataverseParallelism') "-DataverseParallelism $bad should be refused (got: $out)."
}
$ErrorActionPreference = 'Stop'

function Get-InfoLine {
    param([scriptblock]$Action)
    return , @(& $Action 6>&1 | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { ([string]$_.MessageData) })
}

# ---- 2. the scan forecast and the coverage wording
Assert-That ((Get-ScanForecast 84) -eq 'about 3,046 calls in all, about 13 to 25 minutes if a call takes 0.25 to 0.5 s') "default forecast unchanged (got '$(Get-ScanForecast 84)')."
Assert-That ((Get-ScanForecast 84 -Parallelism 4) -eq 'about 3,046 calls in all, about 3 to 6 minutes if a call takes 0.25 to 0.5 s') "parallel forecast divides by parallelism (got '$(Get-ScanForecast 84 -Parallelism 4)')."
Assert-That ((Get-ScanForecast 84 -Parallelism 52) -match 'about 1 minute') "parallel forecast never below 1 (got '$(Get-ScanForecast 84 -Parallelism 52)')."

function Reset-Coverage {
    $script:CoverageRecords.Clear(); $script:StepCoverageKeys.Clear(); $script:StepCoverageNotes = @{}; $script:StepCoverage = ''
}

$script:DvParallelism = 4
Reset-Coverage
$lines = Get-InfoLine { Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Scanned 60 -Total 60 -Cap 0 -Parameter 'MaxDataverseEnvironments' -Announce }
$want = '  Dataverse checks will scan all 60 environments, up to 4 at a time: about 2,230 calls in all, about 2 to 5 minutes if a call takes 0.25 to 0.5 s. To limit it, run with -MaxDataverseEnvironments <n>.'
Assert-That ($lines[0] -ceq $want) "parallel Announce line should say 'up to 4 at a time' (got '$($lines -join ' | ')')."
$script:DvParallelism = 1
Reset-Coverage
$lines = Get-InfoLine { Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Scanned 60 -Total 60 -Cap 0 -Parameter 'MaxDataverseEnvironments' -Announce }
$want = '  Dataverse checks will scan all 60 environments, one at a time: about 2,230 calls in all, about 9 to 19 minutes if a call takes 0.25 to 0.5 s. To limit it, run with -MaxDataverseEnvironments <n>.'
Assert-That ($lines[0] -ceq $want) "sequential Announce line should be unchanged (got '$($lines -join ' | ')')."

# ---- 3. the shared limiter and the Invoke-Api slot
$l = New-DvLimiter -MaxConcurrent 1 -Limit 3 -WindowSeconds 1
Assert-That ($l -is [hashtable] -and $l.IsSynchronized) "limiter is a synchronized hashtable"
Wait-DvLimiterSlot $l
# A scriptblock on a thread-pool thread has no runspace, so the waiter runs in its own PowerShell instance.
$waitDef = "function Wait-DvLimiterSlot { $((Get-Command Wait-DvLimiterSlot).Definition) }"
$ps = [powershell]::Create()
[void]$ps.AddScript("param(`$lim)`n$waitDef`nWait-DvLimiterSlot `$lim").AddArgument($l)
$h = $ps.BeginInvoke()
$slotTaken = $h.AsyncWaitHandle.WaitOne(150)
Assert-That ($slotTaken -eq $false) "second slot waits for the first release"
Close-DvLimiterSlot $l
try { $slotTaken = $h.AsyncWaitHandle.WaitOne(3000) } finally { if ($slotTaken) { [void]$ps.EndInvoke($h) } }
Assert-That ($slotTaken -and $l.InFlight -eq 1) "waiting slot proceeds after release"
Close-DvLimiterSlot $l
Close-DvLimiterSlot $l -RetryAfter 1
$sw = [Diagnostics.Stopwatch]::StartNew(); Wait-DvLimiterSlot $l; Close-DvLimiterSlot $l
Assert-That ($sw.Elapsed.TotalMilliseconds -ge 800) "Retry-After pauses the next slot (waited $([int]$sw.Elapsed.TotalMilliseconds) ms)."

$w = New-DvLimiter -MaxConcurrent 10 -Limit 2 -WindowSeconds 1
$sw = [Diagnostics.Stopwatch]::StartNew()
Wait-DvLimiterSlot $w; Close-DvLimiterSlot $w
Wait-DvLimiterSlot $w; Close-DvLimiterSlot $w
$firstTwo = $sw.Elapsed.TotalMilliseconds
$sw.Restart(); Wait-DvLimiterSlot $w; Close-DvLimiterSlot $w
$third = $sw.Elapsed.TotalMilliseconds
Assert-That ($firstTwo -lt 500) "two starts within the window are immediate (took $([int]$firstTwo) ms)."
Assert-That ($third -ge 800) "a start over the window limit waits for the window (waited $([int]$third) ms)."

# A waiter on a paused limiter sleeps until the pause ends; it does not wake every 50 ms for the whole Retry-After.
$p = New-DvLimiter -MaxConcurrent 5
Close-DvLimiterSlot $p -RetryAfter 1.5
$script:SleepCalls = New-Object System.Collections.Generic.List[int]
$sw = [Diagnostics.Stopwatch]::StartNew()
& {
    function Start-Sleep { param([int]$Milliseconds) $script:SleepCalls.Add($Milliseconds); Microsoft.PowerShell.Utility\Start-Sleep -Milliseconds $Milliseconds }
    Wait-DvLimiterSlot $p
}
$sw.Stop()
Close-DvLimiterSlot $p
Assert-That ($sw.Elapsed.TotalMilliseconds -ge 1300 -and $sw.Elapsed.TotalMilliseconds -lt 2500) "a waiter is released when the pause ends (waited $([int]$sw.Elapsed.TotalMilliseconds) ms for a 1,500 ms pause)."
Assert-That ($script:SleepCalls.Count -le 5) "a waiter on a paused limiter sleeps in a few long slices, not every 50 ms (slept $($script:SleepCalls.Count) times)."

if (-not ('ApiFailException' -as [type])) {
    Add-Type -TypeDefinition @'
public class ApiFailException : System.Exception {
    public object Response;
    public ApiFailException(string message, object response) : base(message) { Response = response; }
}
'@
}
$script:ApiMockAnswers = @('429', 'ok')
$script:ApiMockCalls = 0
$script:ApiMockSlept = 0
function Get-AccessTokenFor { param([string]$Resource) 'tok-test' }
function Start-Sleep { param([int]$Seconds, [int]$Milliseconds) $script:ApiMockSlept += $Seconds }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    $script:ApiMockCalls++
    $next = $script:ApiMockAnswers[[Math]::Min($script:ApiMockCalls - 1, $script:ApiMockAnswers.Count - 1)]
    if ($next -eq '429') {
        $resp = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], 429))
        [void]$resp.Headers.TryAddWithoutValidation('Retry-After', '1')
        $er = New-Object System.Management.Automation.ErrorRecord((New-Object ApiFailException('Response status code does not indicate success: 429 (Too Many Requests).', $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
        $PSCmdlet.ThrowTerminatingError($er)
    }
    return [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}'; Headers = $null }
}

$script:DvLimiter = New-DvLimiter -MaxConcurrent 1 -Limit 6000 -WindowSeconds 300
$dvLim = $script:DvLimiter
$script:CurrentStep = ''
$callSw = [Diagnostics.Stopwatch]::StartNew()
$lines = Get-InfoLine { Invoke-Api -Name probe -Uri 'https://org.crm.dynamics.com/api/data/v9.2/roles' -Resource 'https://org.crm.dynamics.com' }
$callMs = $callSw.Elapsed.TotalMilliseconds
$inFlightAfter = $dvLim.InFlight
$script:DvLimiter = $null
Assert-That (@($lines | Where-Object { $_ -ceq '  HTTP 429, the service is throttling requests; waiting 1 s before retry 1 of 4.' }).Count -eq 1) "the retry message is still printed (got '$($lines -join ' | ')')."
Assert-That ($script:ApiMockCalls -eq 2) "the call retried once after the 429 (made $script:ApiMockCalls calls)."
Assert-That ($script:ApiMockSlept -eq 1) "the retry still asked for the 1 s wait (slept $script:ApiMockSlept s)."
Assert-That ($inFlightAfter -eq 0) "the slot is released after the call (InFlight is $inFlightAfter)."
Assert-That ($callMs -ge 800) "a 429 Retry-After pauses the next slot until the pause passes (the call took $([int]$callMs) ms)."

# ---- 4. the batch orchestrator: inline mode, token snapshot, merge and the fake runner hook
function Get-DvProbeRead { param($Env, $Context) return [pscustomobject]@{ Tag = $Env.Name } }

function Reset-DvState {
    $script:Findings.Clear(); $script:ApiLog.Clear(); $script:Limitations.Clear(); $script:AccessRows.Clear(); $script:CoverageRecords.Clear()
    $script:Kpi.Clear()
    $script:AccessSource = @{}; $script:AccessEnvRead = @{}; $script:AccessLevelOf = @{}
    $script:EnvFacts = @{}; $script:DvTeams = @{}; $script:DvTeamMembers = @{}; $script:DvMemberFailures = @{}
    $script:DeepAgentRows = @(); $script:AgentAccess = @{}; $script:AgentView = @()
    $script:DvLimitNoted = $false; $script:DvNoUrlNoted = $false
}

function Get-DvStateSignature {
    param([string[]]$Names = @('Findings', 'ApiLog', 'Limitations', 'AccessRows', 'AccessSource', 'EnvFacts', 'DvTeams', 'DvTeamMembers', 'DvMemberFailures', 'DeepAgentRows', 'AgentAccess', 'Kpi'))
    $state = [ordered]@{}
    foreach ($n in $Names) { $state[$n] = (Get-Variable -Name $n -Scope Script -ValueOnly) }
    return ($state | ConvertTo-Json -Compress -Depth 8)
}

# The network mock for the main runspace: a test sets $global:DvMockResponse to a response object (StatusCode, Content, Headers) or a scriptblock that returns one.
$global:DvMockResponse = $null
function Invoke-DvMockWebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    $r = $global:DvMockResponse
    if ($r -is [scriptblock]) { $r = & $r $Uri $Method }
    if ($null -eq $r) { return [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}'; Headers = $null } }
    $status = 200
    if ($r.StatusCode) { $status = [int]$r.StatusCode }
    if ($status -ge 400) {
        $resp = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], $status))
        if ($r.Headers) { foreach ($k in $r.Headers.Keys) { [void]$resp.Headers.TryAddWithoutValidation($k, [string]$r.Headers[$k]) } }
        $er = New-Object System.Management.Automation.ErrorRecord((New-Object ApiFailException("Response status code does not indicate success: $status.", $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
        $PSCmdlet.ThrowTerminatingError($er)
    }
    return [pscustomobject]@{ StatusCode = $status; Content = [string]$r.Content; Headers = $r.Headers }
}
function Invoke-WebRequest { [CmdletBinding()] param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec) Invoke-DvMockWebRequest @PSBoundParameters }
function global:Invoke-WebRequest { [CmdletBinding()] param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec) Invoke-DvMockWebRequest @PSBoundParameters }

$script:TokenCalls = New-Object System.Collections.Generic.List[string]
$script:TokenByHost = @{}
function Get-AccessTokenFor {
    param([string]$Resource)
    [void]$script:TokenCalls.Add($Resource)
    $h = ''
    try { $h = ([uri]$Resource).Host.ToLower() } catch { $h = '' }
    if ($script:TokenByHost.ContainsKey($h)) { return $script:TokenByHost[$h] }
    return "tok-$h"
}

Assert-That ($null -ne (Get-Variable -Name 'DvWorkerRunner' -Scope Script -ErrorAction SilentlyContinue)) "`$script:DvWorkerRunner is set at script scope"
Assert-That ($null -ne (Get-Variable -Name 'DvWorkerPrelude' -Scope Script -ErrorAction SilentlyContinue)) "`$script:DvWorkerPrelude is set at script scope"

$e1 = [pscustomobject]@{ Id = 'id-1'; Name = 'e1'; Url = 'https://a.crm.dynamics.com'; Type = 'Production' }
$e2 = [pscustomobject]@{ Id = 'id-2'; Name = 'e2'; Url = 'https://b.crm.dynamics.com'; Type = 'Production' }
$e3 = [pscustomobject]@{ Id = 'id-3'; Name = 'e3'; Url = 'https://a.crm.dynamics.com'; Type = 'Production' }

# inline mode: collector runs on the main thread, no token snapshot, no limiter, no merge
Reset-DvState
$script:TokenCalls.Clear()
$script:DvParallelism = 1
$batch = Start-DvBatch -Targets @($e1) -Collector 'Get-DvProbeRead' -Context @{}
Assert-That ($batch.Mode -eq 'Inline') "default batch is inline"
Assert-That ($null -eq $batch.Tokens -and $null -eq $batch.Limiter -and $null -eq $batch.Pool) "an inline batch starts no token snapshot, limiter or pool"
Assert-That ($script:TokenCalls.Count -eq 0) "an inline batch asks for no token (asked for $($script:TokenCalls.Count))"
Assert-That ($batch.Collector -eq 'Get-DvProbeRead' -and $batch.Context -is [hashtable]) "inline batch keeps the collector name and context"
Assert-That ((Receive-DvResult $batch $e1).Tag -eq 'e1') "inline collector result returned"
Stop-DvBatch $batch; Stop-DvBatch $batch
Assert-That ($script:ApiLog.Count -eq 0 -and $script:EnvFacts.Count -eq 0) "inline mode merges nothing"

# parallel with fake runner: out-of-order records merged in target order
Reset-DvState
$script:DvParallelism = 4
$script:RunnerSaw = $null
$script:DvWorkerRunner = { param($Targets, $Collector, $Limiter, $Tokens, $Context)
    $script:RunnerSaw = @{ Targets = @($Targets | ForEach-Object { $_.Name }); Collector = $Collector; Limiter = $Limiter; Tokens = $Tokens; Context = $Context }
    @{
        'id-3' = @{ EnvId = 'id-3'; Payload = [pscustomobject]@{ Tag = 'e3' }; Error = $null; ApiLog = @([pscustomobject]@{ Name = '3' }); Limitations = @([pscustomobject]@{ Area = 'Dataverse'; Text = 'L3' }); AccessRows = @(); AccessEnvRead = @(); AgentAccess = @{}; DvTeams = @{}; DvTeamMembers = @{}; DvMemberFailures = @{}; EnvFacts = @{ F3 = 'v3' } }
        'id-1' = @{ EnvId = 'id-1'; Payload = [pscustomobject]@{ Tag = 'e1' }; Error = $null; ApiLog = @([pscustomobject]@{ Name = '1' }); Limitations = @([pscustomobject]@{ Area = 'Dataverse'; Text = 'L1' }); AccessRows = @([pscustomobject]@{ Source = '3.3'; Principal = 'p1' }); AccessEnvRead = @('3.3|id-1'); AgentAccess = @{ a1 = @{ MultiTenant = $false; SignInAsNeeded = $false; Published = $true } }; DvTeams = @{ 'id-1' = [pscustomobject]@{ EnvId = 'id-1'; Read = $true } }; DvTeamMembers = @{ t1 = [pscustomobject]@{ Ok = $true } }; DvMemberFailures = @{}; EnvFacts = @{ F3 = 'v1' } }
        'id-2' = @{ EnvId = 'id-2'; Payload = [pscustomobject]@{ Tag = 'e2' }; Error = $null; ApiLog = @([pscustomobject]@{ Name = '2' }); Limitations = @([pscustomobject]@{ Area = 'Dataverse'; Text = 'L2' }); AccessRows = @(); AccessEnvRead = @(); AgentAccess = @{}; DvTeams = @{}; DvTeamMembers = @{}; DvMemberFailures = @{}; EnvFacts = @{ F3 = 'v2' } }
    }
}
$batch = Start-DvBatch -Targets @($e1, $e2, $e3) -Collector 'Get-DvProbeRead' -Context @{ AgentView = @('av') }
Assert-That ($batch.Mode -eq 'Parallel') "parallel batch is Parallel at parallelism 4"
Assert-That ($script:DvLimiter -eq $null) "the main runspace keeps its limiter unset"
Assert-That ($null -ne $script:RunnerSaw) "the fake runner was called"
Assert-That (($script:RunnerSaw.Targets -join ',') -eq 'e1,e2,e3') "runner receives the targets in order (got '$($script:RunnerSaw.Targets -join ',')')"
Assert-That ($script:RunnerSaw.Collector -eq 'Get-DvProbeRead') "runner receives the collector name"
Assert-That ($script:RunnerSaw.Limiter -is [hashtable] -and $script:RunnerSaw.Limiter.IsSynchronized -and $script:RunnerSaw.Limiter.Max -eq 4) "runner receives a shared limiter sized to the parallelism"
Assert-That ($script:RunnerSaw.Tokens.Keys.Count -eq 2) "one token per distinct host"
Assert-That ($script:RunnerSaw.Tokens['a.crm.dynamics.com'] -eq 'tok-a.crm.dynamics.com' -and $script:RunnerSaw.Tokens['b.crm.dynamics.com'] -eq 'tok-b.crm.dynamics.com') "token snapshot maps each host to its token"
Assert-That ($script:RunnerSaw.Context['AgentView'][0] -eq 'av') "runner receives the context"
Assert-That ($batch.Pool -eq $null -and @($batch.Workers).Count -eq 0) "the fake runner starts no runspaces"
Assert-That ($batch.Results.ContainsKey('id-3') -and $batch.Results.ContainsKey('id-1') -and $batch.Results.ContainsKey('id-2')) "runner records are stored in Results by environment id"
$tags = foreach ($e in @($e1, $e2, $e3)) { (Receive-DvResult $batch $e).Tag }
Assert-That (($tags -join ',') -eq 'e1,e2,e3') "payloads returned in target order (got '$($tags -join ',')')"
Stop-DvBatch $batch
Assert-That ($batch.Stopped -eq $true -and $batch.Stop.Value -eq $true) "Stop-DvBatch marks the batch stopped"
Stop-DvBatch $batch
$logNames = (@($script:ApiLog | ForEach-Object { $_.Name })) -join ','
Assert-That ($logNames -eq '1,2,3') "ApiLog merged in target order (got '$logNames')"
Assert-That ($script:Limitations.Count -eq 3 -and (@($script:Limitations | ForEach-Object { $_.Text }) -join ',') -eq 'L1,L2,L3') "limitations merged in target order"
Assert-That ($script:AccessRows.Count -eq 1 -and $script:AccessRows[0].Source -eq '3.3') "access rows merged"
Assert-That ($script:AccessEnvRead['3.3|id-1'] -eq $true) "access environment read keys merged"
Assert-That ($script:AgentAccess['a1'].Published -eq $true -and $script:AgentAccess['a1'].MultiTenant -eq $false) "agent access merged"
Assert-That ($script:DvTeams.ContainsKey('id-1') -and $script:DvTeams['id-1'].Read -eq $true) "team snapshot merged"
Assert-That ($script:DvTeamMembers.ContainsKey('t1') -and $script:DvTeamMembers['t1'].Ok -eq $true) "team members merged"
Assert-That ($script:EnvFacts['id-1']['F3'] -eq 'v1') "own env facts merged (id-1 keeps its own v1)"
Assert-That ($script:EnvFacts['id-2']['F3'] -eq 'v2' -and $script:EnvFacts['id-3']['F3'] -eq 'v3') "each environment keeps its own facts"

# a worker error: partial entries are merged, then the error is re-thrown
Reset-DvState
$script:DvParallelism = 4
$script:DvWorkerRunner = { param($Targets, $Collector, $Limiter, $Tokens, $Context)
    @{ 'id-2' = @{ EnvId = 'id-2'; Payload = $null; Error = 'boom'; ApiLog = @([pscustomobject]@{ Name = '2-failed' }); Limitations = @([pscustomobject]@{ Area = 'Dataverse'; Text = 'L2' }); EnvFacts = @{ Failed = $true } } } }
$batch = Start-DvBatch -Targets @($e1, $e2) -Collector 'Get-DvProbeRead' -Context @{}
$caught = $null
try { $null = Receive-DvResult $batch $e2 } catch { $caught = $_ }
Stop-DvBatch $batch
Assert-That ($null -ne $caught -and $caught.Exception.Message -eq 'boom') "an error record re-throws the worker error (got '$($caught.Exception.Message)')"
Assert-That ($null -ne $caught -and $caught.Exception -is [System.Management.Automation.RuntimeException]) "the re-thrown error is a RuntimeException"
Assert-That ($script:ApiLog.Count -eq 1 -and $script:ApiLog[0].Name -eq '2-failed') "the failed worker's partial ApiLog entries are still merged"
Assert-That ($script:Limitations.Count -eq 1 -and $script:EnvFacts['id-2']['Failed'] -eq $true) "the failed worker's partial limitations and facts are still merged"

# a runner that omits an environment: Receive-DvResult names the environment
Reset-DvState
$script:DvParallelism = 4
$script:DvWorkerRunner = { param($Targets, $Collector, $Limiter, $Tokens, $Context)
    @{ 'id-1' = @{ EnvId = 'id-1'; Payload = [pscustomobject]@{ Tag = 'e1' }; Error = $null; ApiLog = @(); Limitations = @(); EnvFacts = @{} } } }
$batch = Start-DvBatch -Targets @($e1, $e2) -Collector 'Get-DvProbeRead' -Context @{}
$caught = $null
try { $null = Receive-DvResult $batch $e2 } catch { $caught = $_ }
Stop-DvBatch $batch
Assert-That ($null -ne $caught -and $caught.Exception.Message -eq "No result for environment 'e2' was produced by the batch runner.") "a missing worker result names the environment (got '$($caught.Exception.Message)')"

# merge keeps facts earlier steps set, replaces the snapshot of this environment with the worker's final copy, and ignores foreign keys
Reset-DvState
$script:DvParallelism = 4
$script:EnvFacts['id-1'] = @{ Pre = 'keep' }
$mainSnap = [pscustomobject]@{ EnvId = 'id-1'; Read = $false }
$script:DvTeams['id-1'] = $mainSnap
$script:DvWorkerRunner = { param($Targets, $Collector, $Limiter, $Tokens, $Context)
    @{ 'id-1' = @{ EnvId = 'id-1'; Payload = [pscustomobject]@{ Tag = 'e1' }; Error = $null; ApiLog = @(); Limitations = @(); AccessRows = @(); AccessEnvRead = @{ '5.4|id-1' = $true }; AgentAccess = @{}; DvTeams = @{ 'id-9' = [pscustomobject]@{ EnvId = 'id-9'; Read = $true }; 'id-1' = [pscustomobject]@{ EnvId = 'id-1'; Read = $true } }; DvTeamMembers = @{ 't2' = [pscustomobject]@{ Ok = $false } }; DvMemberFailures = @{ 'id-1' = 2 }; EnvFacts = @{ Pre = 'new'; F9 = 'v9'; other = @{ X = '1' }; 'id-9' = @{ other = 'x' } } } } }
$batch = Start-DvBatch -Targets @($e1) -Collector 'Get-DvProbeRead' -Context @{}
$null = Receive-DvResult $batch $e1
Stop-DvBatch $batch
Assert-That ($script:EnvFacts['id-1']['Pre'] -eq 'keep') "a fact set by an earlier step is not overwritten by a worker record"
Assert-That ($script:EnvFacts['id-1']['F9'] -eq 'v9') "a new fact for the record's own environment is merged"
Assert-That (-not $script:EnvFacts['id-1'].Contains('other') -and -not $script:EnvFacts.ContainsKey('id-9')) "foreign EnvFacts entries are ignored"
Assert-That ($script:DvTeams.ContainsKey('id-1') -and $script:DvTeams['id-1'].Read -eq $true -and -not [object]::ReferenceEquals($script:DvTeams['id-1'], $mainSnap)) "the worker's final snapshot of its own environment replaces the one the main runspace held"
Assert-That (-not $script:DvTeams.ContainsKey('id-9')) "a team snapshot for another environment is ignored"
Assert-That ($script:DvTeamMembers.ContainsKey('t2') -and $script:DvMemberFailures['id-1'] -eq 2) "team member rows and member failures are merged"
Assert-That ($script:AccessEnvRead['5.4|id-1'] -eq $true) "AccessEnvRead given as a hashtable has its keys merged"

# environment facts keep the order they were added in, through Copy-DvValue and through a worker record
Reset-DvState
$factNames = @('DvAccess', 'DvAudit', 'SysAdmins', 'GuestRestricted', 'ConvAudit', 'CreditPool', 'CreditAllocated', 'DefaultTeamPrivileged')
foreach ($name in $factNames) { Add-EnvFact 'id-1' $name $true }
$factOrder = (@($script:EnvFacts['id-1'].Keys) -join ',')
Assert-That ($factOrder -eq ($factNames -join ',')) "environment facts keep the order they were added in (got '$factOrder')"
$factJson = ConvertTo-Json -InputObject $script:EnvFacts['id-1'] -Compress
Assert-That ($factJson -eq ('{' + (($factNames | ForEach-Object { '"' + $_ + '":true' }) -join ',') + '}')) "environment facts serialize in the order they were added in (got '$factJson')"
$factCopy = Copy-DvValue $script:EnvFacts
$copyOrder = (@($factCopy['id-1'].Keys) -join ',')
Assert-That ($copyOrder -eq ($factNames -join ',')) "Copy-DvValue keeps the order of environment facts (got '$copyOrder')"
$factCopy['id-1']['DvAudit'] = $false
Assert-That ($script:EnvFacts['id-1']['DvAudit'] -eq $true) "Copy-DvValue copies environment facts rather than sharing them"
$script:DvParallelism = 4
$script:DvWorkerRunner = { param($Targets, $Collector, $Limiter, $Tokens, $Context)
    $facts = [ordered]@{}
    foreach ($name in @('WorkerFirst', 'DvAudit', 'WorkerSecond')) { $facts[$name] = $true }
    @{ 'id-1' = @{ EnvId = 'id-1'; Payload = [pscustomobject]@{ Tag = 'e1' }; Error = $null; ApiLog = @(); Limitations = @(); AccessRows = @(); AccessEnvRead = @{}; AgentAccess = @{}; DvTeams = @{}; DvTeamMembers = @{}; DvMemberFailures = @{}; EnvFacts = @{ 'id-1' = $facts } } } }
$batch = Start-DvBatch -Targets @($e1) -Collector 'Get-DvProbeRead' -Context @{}
$null = Receive-DvResult $batch $e1
Stop-DvBatch $batch
$mergedOrder = (@($script:EnvFacts['id-1'].Keys) -join ',')
Assert-That ($mergedOrder -eq (($factNames + @('WorkerFirst', 'WorkerSecond')) -join ',')) "merged worker facts are added after the earlier facts in the worker's order (got '$mergedOrder')"


# the token snapshot asks for one token per distinct host, in target order, skips empty URLs, and keeps a missing token as $null
$script:TokenCalls.Clear()
$script:TokenByHost = @{ 'c.crm.dynamics.com' = $null }
$snap = Get-DvTokenSnapshot -Targets @(
    [pscustomobject]@{ Url = 'https://a.crm.dynamics.com' }
    [pscustomobject]@{ Url = '' }
    [pscustomobject]@{ Url = 'https://b.crm.dynamics.com' }
    [pscustomobject]@{ Url = 'https://a.crm.dynamics.com' }
    [pscustomobject]@{ Url = 'https://C.crm.dynamics.com' }
    [pscustomobject]@{ Url = $null }
    [pscustomobject]@{ Id = 'no-url' }
)
Assert-That (($script:TokenCalls -join ',') -eq 'https://a.crm.dynamics.com,https://b.crm.dynamics.com,https://c.crm.dynamics.com') "Get-DvTokenSnapshot asks once per distinct host in target order (asked for '$($script:TokenCalls -join ',')')"
Assert-That (@($snap.Keys).Count -eq 3) "one snapshot entry per distinct host (got $(@($snap.Keys).Count))"
Assert-That ($snap['a.crm.dynamics.com'] -eq 'tok-a.crm.dynamics.com' -and $snap['b.crm.dynamics.com'] -eq 'tok-b.crm.dynamics.com') "the snapshot holds each host's token"
Assert-That ($snap.ContainsKey('c.crm.dynamics.com') -and $null -eq $snap['c.crm.dynamics.com']) "a host with no token maps to `$null and stays in the snapshot"

# ---- 5. the runspace pool: workers read environments with the same output as a sequential run
$script:DvPreludeFiles = New-Object System.Collections.Generic.List[string]
function Set-DvWorkerMock {
    param([int]$SleepSeconds = 0, [string]$ResponseContent = '{"value":[]}')
    $preludeText = @'
$global:DvWorkerSleepSeconds = __SLEEP__
$global:DvWorkerResponseContent = '__CONTENT__'
function Invoke-DvWorkerWebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    if ($global:DvWorkerSleepSeconds -gt 0) { Start-Sleep -Seconds $global:DvWorkerSleepSeconds }
    return [pscustomobject]@{ StatusCode = 200; Content = $global:DvWorkerResponseContent; Headers = $null }
}
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    Invoke-DvWorkerWebRequest @PSBoundParameters
}
function Get-DvProbeRead {
    param($Env, $Context)
    Write-UiLine 'worker note that must stay quiet'
    $r = Invoke-Api -Name "probe $($Env.Name)" -Uri "$($Env.Url)/api/data/v9.2/roles" -Resource $Env.Url
    return [pscustomobject]@{ Tag = $Env.Name; TokenSeen = (Get-AccessTokenFor $Env.Url); Ok = [bool]$r.Ok; Rows = @($r.Data.value).Count }
}
'@
    $preludeText = $preludeText.Replace('__SLEEP__', [string]$SleepSeconds).Replace('__CONTENT__', $ResponseContent.Replace("'", "''"))
    $path = Join-Path ([System.IO.Path]::GetTempPath()) ("ppcs-dv-prelude-{0}.ps1" -f [guid]::NewGuid().ToString('N'))
    Set-Content -LiteralPath $path -Value $preludeText -Encoding UTF8
    $script:DvPreludeFiles.Add($path)
    return $path
}

$p1 = [pscustomobject]@{ Id = 'id-1'; Name = 'e1'; Url = 'https://a.crm.dynamics.com'; Type = 'Production' }
$p2 = [pscustomobject]@{ Id = 'id-2'; Name = 'e2'; Url = 'https://b.crm.dynamics.com'; Type = 'Production' }
$p3 = [pscustomobject]@{ Id = 'id-3'; Name = 'e3'; Url = 'https://c.crm.dynamics.com'; Type = 'Production' }
$p4 = [pscustomobject]@{ Id = 'id-4'; Name = 'e4'; Url = 'https://d.crm.dynamics.com'; Type = 'Production' }

# 4 targets at parallelism 4: four runspaces, each environment's payload, token and log entry in target order
Reset-DvState
$script:DvWorkerRunner = $null
$script:DvParallelism = 4
$script:DvWorkerPrelude = Set-DvWorkerMock
$script:TokenCalls.Clear()
$script:TokenByHost = @{}
$script:DvLimiter = $null
$script:PoolBatch = $null
$script:PoolPayloads = @()
$mainInfo = Get-InfoLine {
    $script:PoolBatch = Start-DvBatch -Targets @($p1, $p2, $p3, $p4) -Collector 'Get-DvProbeRead' -Context @{ AgentView = @() }
    $script:PoolPayloads = @(foreach ($e in @($p1, $p2, $p3, $p4)) { Receive-DvResult $script:PoolBatch $e })
}
$batch = $script:PoolBatch
$payloads = @($script:PoolPayloads)
Assert-That ($batch.Mode -eq 'Parallel' -and $null -ne $batch.Pool) "a batch without a fake runner creates a runspace pool"
Assert-That ($batch.Pool.GetMaxRunspaces() -eq 4) "the pool has one runspace per target up to the parallelism (got $($batch.Pool.GetMaxRunspaces()))"
Assert-That (@($batch.Workers).Count -eq 4) "four workers are started (got $(@($batch.Workers).Count))"
Assert-That (($payloads | ForEach-Object { $_.Tag }) -join ',' -eq 'e1,e2,e3,e4') "payloads come back in target order (got '$(($payloads | ForEach-Object { $_.Tag }) -join ',')')"
Assert-That ($payloads[0].TokenSeen -eq 'tok-a.crm.dynamics.com' -and $payloads[1].TokenSeen -eq 'tok-b.crm.dynamics.com' -and $payloads[2].TokenSeen -eq 'tok-c.crm.dynamics.com' -and $payloads[3].TokenSeen -eq 'tok-d.crm.dynamics.com') "workers see the snapshot token for their host (got '$(($payloads | ForEach-Object { $_.TokenSeen }) -join ',')')"
Assert-That (@($payloads | Where-Object { -not $_.Ok }).Count -eq 0) "each worker's API call succeeds"
Assert-That (($script:TokenCalls -join ',') -eq 'https://a.crm.dynamics.com,https://b.crm.dynamics.com,https://c.crm.dynamics.com,https://d.crm.dynamics.com') "tokens are asked for once per host on the main thread (asked for '$($script:TokenCalls -join ',')')"
$poolLogNames = (@($script:ApiLog | ForEach-Object { $_.Name })) -join ','
Assert-That ($poolLogNames -eq 'probe e1,probe e2,probe e3,probe e4') "ApiLog entries are merged in target order (got '$poolLogNames')"
Assert-That ($null -eq $script:DvLimiter) "the main runspace keeps its limiter unset when the pool runs"
Assert-That (@($mainInfo).Count -eq 0) "the pool emits nothing on the information stream in the main runspace (got '$(@($mainInfo) -join ' | ')')"
$chatty = @($batch.Workers | Where-Object { $_.Streams.Information.Count -gt 0 })
Assert-That ($chatty.Count -eq 0) "workers emit nothing on their information stream (count $($chatty.Count))"
Stop-DvBatch $batch
Assert-That ($batch.Stopped -eq $true -and $batch.Stop.Value -eq $true) "Stop-DvBatch marks the pool batch stopped"
Assert-That ([string]$batch.Pool.RunspacePoolStateInfo.State -eq 'Closed') "Stop-DvBatch closes the pool (state $([string]$batch.Pool.RunspacePoolStateInfo.State))"
$notDisposed = @($batch.Workers | Where-Object { $null -ne $_.Runspace -or -not (@('Completed', 'Failed', 'Stopped') -contains [string]$_.InvocationStateInfo.State) })
Assert-That ($notDisposed.Count -eq 0) "Stop-DvBatch stops and disposes every worker (count $($notDisposed.Count))"
$secondErr = $null
try { Stop-DvBatch $batch } catch { $secondErr = $_ }
Assert-That ($null -eq $secondErr) "a second Stop-DvBatch on a stopped pool batch does not throw"

# 2 targets at parallelism 52: the pool is capped at the target count
Reset-DvState
$script:DvParallelism = 52
$batch2 = Start-DvBatch -Targets @($p1, $p2) -Collector 'Get-DvProbeRead' -Context @{ AgentView = @() }
Assert-That ($batch2.Pool.GetMaxRunspaces() -eq 2 -and @($batch2.Workers).Count -eq 2) "the pool caps runspaces at the target count (max $($batch2.Pool.GetMaxRunspaces()), workers $(@($batch2.Workers).Count))"
$tags2 = @(foreach ($e in @($p1, $p2)) { (Receive-DvResult $batch2 $e).Tag })
Assert-That (($tags2 -join ',') -eq 'e1,e2') "both environments read in parallel (got '$($tags2 -join ',')')"
Stop-DvBatch $batch2

# 1 target at parallelism 4: one runspace, never zero
Reset-DvState
$script:DvParallelism = 4
$batch3 = Start-DvBatch -Targets @($p1) -Collector 'Get-DvProbeRead' -Context @{ AgentView = @() }
Assert-That ($batch3.Pool.GetMaxRunspaces() -eq 1 -and @($batch3.Workers).Count -eq 1) "a single target gets one runspace (max $($batch3.Pool.GetMaxRunspaces()), workers $(@($batch3.Workers).Count))"
Assert-That ((Receive-DvResult $batch3 $p1).Tag -eq 'e1') "the single environment's payload is returned"
Stop-DvBatch $batch3

# a worker blocked in the prelude: Stop-DvBatch returns quickly, stops the worker and is safe to call again
Reset-DvState
$script:DvParallelism = 2
$script:DvWorkerPrelude = Set-DvWorkerMock -SleepSeconds 6
$batch4 = Start-DvBatch -Targets @($p1, $p2) -Collector 'Get-DvProbeRead' -Context @{ AgentView = @() }
Start-Sleep -Milliseconds 800
$stopWatch = [Diagnostics.Stopwatch]::StartNew()
Stop-DvBatch $batch4
$stopWatch.Stop()
Assert-That ($stopWatch.Elapsed.TotalSeconds -lt 3) "Stop-DvBatch returns within a few seconds while a worker is blocked (took $([Math]::Round($stopWatch.Elapsed.TotalSeconds, 2)) s)"
Assert-That (@($batch4.Workers | Where-Object { [string]$_.InvocationStateInfo.State -eq 'Running' }).Count -eq 0) "no worker is still running after Stop-DvBatch"
Assert-That ([string]$batch4.Pool.RunspacePoolStateInfo.State -eq 'Closed') "the pool is closed after stopping a blocked batch"
$caught = $null
try { $null = Receive-DvResult $batch4 $p1 } catch { $caught = $_ }
Assert-That ($null -ne $caught -and $caught.Exception.Message -eq "Environment 'e1' did not produce a result.") "a stopped batch's missing result names the environment (got '$($caught.Exception.Message)')"
$secondErr = $null
try { Stop-DvBatch $batch4 } catch { $secondErr = $_ }
Assert-That ($null -eq $secondErr -and $batch4.Stopped -eq $true) "a second Stop-DvBatch on a stopped blocked batch does not throw"

# ---- 6. step parity: a Dataverse step gives the same findings and API log sequentially and in the pool
# The standard parity mock: one service endpoint to a non-Microsoft host, one Secret-type variable and one solution under the default publisher.
$script:DvParityJson = @{
    serviceendpoints = '{"value":[{"serviceendpointid":"11111111-1111-1111-1111-111111111111","name":"ep1","contract":"1","authtype":"5","url":"https://hooks.contoso.example.com/hook","ismanaged":false}]}'
    environmentvariabledefinitions = '{"value":[{"schemaname":"contoso_Secret","displayname":"Secret","type":"100000005","ismanaged":false}]}'
    solutions = '{"value":[{"uniquename":"contoso_Core","friendlyname":"Core","ismanaged":false,"publisherid":{"publisherid":"d21aab71-79e7-11dd-8874-00188b01e34f","uniquename":"DefaultPublisher","friendlyname":"Default Publisher","customizationprefix":"new"}},{"uniquename":"contoso_Managed","friendlyname":"Managed","ismanaged":true,"publisherid":{"publisherid":"d21aab71-79e7-11dd-8874-00188b01e34f","uniquename":"DefaultPublisher","friendlyname":"Default Publisher","customizationprefix":"new"}}]}'
    organizations = '{"value":[{"name":"org","isauditenabled":true,"isuseraccessauditenabled":true,"isreadauditenabled":false,"auditretentionperiodv2":-1}]}'
    systemusers = '{"value":[{"systemuserid":"22222222-2222-2222-2222-222222222222","fullname":"svc-flow","applicationid":"app-1","isdisabled":false,"accessmode":0,"systemuserroles_association":[{"name":"System Administrator"}]}]}'
    bots = '{"value":[{"botid":"bot-1","name":"Agent One","accesscontrolpolicy":1,"authenticationmode":2,"authenticationtrigger":1,"publishedon":"2026-01-02T03:04:05Z"}]}'
    botcomponents = '{"value":[{"botcomponentid":"c1","name":"Topic1","componenttype":9,"data":"kind: AdaptiveDialog\nbeginDialog:\n  actions:\n    - kind: HttpRequestAction\n      url: https://api.contoso.com/data\n","_parentbotid_value":"bot-1"}]}'
    dataverseorgs = '{"value":[{"name":"org","isauditenabled":true,"isuseraccessauditenabled":true,"isreadauditenabled":false,"auditretentionperiodv2":-1}]}'
    dvadmins = '{"value":[{"name":"System Administrator","systemuserroles_association":[{"fullname":"Ada Admin","domainname":"ada@contoso.com","isdisabled":false,"accessmode":0,"applicationid":null}]}]}'
    dvprivileged = '{"value":[{"name":"Environment Maker","systemuserroles_association":[{"fullname":"Mia Maker","domainname":"mia@contoso.com","isdisabled":false,"accessmode":0,"applicationid":null}]},{"name":"System Administrator","systemuserroles_association":[{"fullname":"svc-admin","domainname":"svc-admin@contoso.com","isdisabled":false,"accessmode":4,"applicationid":"app-admin"}]}]}'
    dvviewers = '{"value":[{"name":"Bot Transcript Viewer","systemuserroles_association":[{"fullname":"Vera Viewer","domainname":"vera@contoso.com","isdisabled":false,"accessmode":0,"applicationid":null}],"teamroles_association":[{"teamid":"__TEAMID__","name":"Admins Team","teamtype":0,"azureactivedirectoryobjectid":null}]}]}'
    dvguests = '{"value":[{"fullname":"Guest One","domainname":"guest1_contoso.com#EXT#@contoso.onmicrosoft.com"},{"fullname":"Guest Two","domainname":"guest2_contoso.com#EXT#@contoso.onmicrosoft.com"}]}'
    dvteams = '{"value":[{"teamid":"__TEAMID__","name":"Admins Team","teamtype":0,"membershiptype":0,"isdefault":false,"azureactivedirectoryobjectid":null,"teamroles_association":[{"name":"System Administrator"},{"name":"Environment Maker"}]}]}'
    dvteamcounts = '{"value":[{"t":"__TEAMID__","n":1}]}'
    dvteamsrich = '{"value":[{"teamid":"__TEAMID__","name":"Default Team","teamtype":0,"isdefault":true,"azureactivedirectoryobjectid":null,"teamroles_association":[{"name":"System Administrator"}]},{"teamid":"__TEAMIDB__","name":"Guest Team","teamtype":2,"membershiptype":1,"isdefault":false,"azureactivedirectoryobjectid":"grp-2","teamroles_association":[{"name":"Environment Maker"}]}]}'
    dvguestsrich = '{"value":[{"fullname":"Guest One","domainname":"guest1_contoso.com#EXT#@contoso.onmicrosoft.com","teammembership_association":[{"teamid":"__TEAMIDB__"}]},{"fullname":"Guest Two","domainname":"guest2_contoso.com#EXT#@contoso.onmicrosoft.com"}]}'
    dvteamcountsrich = '{"value":[{"t":"__TEAMID__","n":1},{"t":"__TEAMIDB__","n":2}]}'
    dvteammembers = '{"value":[{"systemuserid":"44444444-4444-4444-4444-444444444444","fullname":"Team Admin","domainname":"team@contoso.com","isdisabled":false,"accessmode":0,"applicationid":null}]}'
    dvtranscripts = '{"@odata.count":7,"value":[{"createdon":"2024-01-01T00:00:00Z"}]}'
    dvorgsec = '{"value":[{"enableipbasedfirewallrule":true,"enableipbasedfirewallruleinauditmode":false,"allowediprangeforfirewall":"10.0.0.0/8, 192.168.0.0/16","enableipbasedcookiebinding":true,"restrictGuestUserAccess":true,"iscontentsecuritypolicyenabled":true,"iscontentsecuritypolicyenabledforcanvas":true,"contentsecuritypolicyreporturi":"","sessiontimeoutenabled":true,"sessiontimeoutinmins":480,"inactivitytimeoutenabled":true,"inactivitytimeoutinmins":30}]}'
    workflows = '{"value":[{"workflowid":"wf-1","name":"Flow One","statecode":1,"modifiedon":"2026-01-02T03:04:05Z","clientdata":"{\"definition\":{\"triggers\":{\"manual\":{\"kind\":\"Http\",\"triggerAuthenticationType\":\"All\"}},\"actions\":{\"Call\":{\"type\":\"Http\",\"inputs\":{\"uri\":\"http://api.contoso.com/data\"}}}}}"},{"workflowid":"wf-2","name":"Flow Two","statecode":2,"modifiedon":"2026-01-03T04:05:06Z","clientdata":"{\"definition\":{\"triggers\":{\"manual\":{\"kind\":\"Request\",\"triggerAuthenticationType\":\"Tenant\"}},\"actions\":{\"Post\":{\"type\":\"Http\",\"inputs\":{\"uri\":\"https://hooks.contoso.example.net/callback\"}}}}}"}],"@odata.nextLink":"__BASE__/api/data/v9.2/workflows?$skiptoken=2"}'
    dvbu = '{"value":[{"businessunitid":"bu-root","name":"Root BU","_parentbusinessunitid_value":null,"isdisabled":false},{"businessunitid":"bu-child","name":"Child BU","_parentbusinessunitid_value":"bu-root","isdisabled":false}]}'
    dvbucounts = '{"value":[{"bu":"bu-root","n":1},{"bu":"bu-child","n":3}]}'
    dvteamsstruct = '{"value":[{"teamid":"__TEAMID__","name":"Support Team","teamtype":0,"membershiptype":1,"isdefault":false,"azureactivedirectoryobjectid":null,"_businessunitid_value":"bu-child","teamroles_association":[{"name":"System Administrator"}]}]}'
    dvfsprofile = '{"value":[{"fieldsecurityprofileid":"55555555-5555-5555-5555-555555555555","name":"Salary Profile"}]}'
    dvfieldperms = '{"value":[{"_fieldsecurityprofileid_value":"55555555-5555-5555-5555-555555555555","entityname":"contact","attributelogicalname":"salary"}]}'
    dvarauthsa = '{"@odata.count":6,"value":[]}'
    dvarauthmaker = '{"@odata.count":7,"value":[]}'
    dvarauthbotauthor = '{"@odata.count":5000,"value":[]}'
}
$script:DvParityDenyHost = 'none'
$script:DvParityTeamRich = $false
$script:DvParityDenyTeams = 'none'
$script:DvParityStruct = $false
$script:DvParityAuthorRole = $false
$script:DvParitySeqMock = {
    param($Uri, $Method)
    $content = '{"value":[]}'
    if ($Uri -like '*serviceendpoints*') { $content = $script:DvParityJson.serviceendpoints }
    elseif ($Uri -like '*environmentvariabledefinitions*') { $content = $script:DvParityJson.environmentvariabledefinitions }
    elseif ($Uri -like '*solutions*') { $content = $script:DvParityJson.solutions }
    elseif ($Uri -like '*organizations*') { if ($Uri -like '*enableipbasedfirewallrule*') { $content = $script:DvParityJson.dvorgsec } else { if ($script:DvParityDenyHost -ne 'none' -and ($Uri -like 'https://org1.crm.dynamics.com/*' -or $Uri -like 'https://org3.crm.dynamics.com/*')) { return [pscustomobject]@{ StatusCode = 403; Content = '{"error":{"code":"0x80040220","message":"Principal user is missing prvReadOrganization privilege"}}'; Headers = $null } }; $content = $script:DvParityJson.dataverseorgs } }
    elseif ($Uri -like '*/teams(*/teammembership_association*') { $content = $script:DvParityJson.dvteammembers }
    elseif ($Uri -like '*/teams?*') {
        $teamNo = [regex]::Match($Uri, '^https://org(\d)\.').Groups[1].Value
        if ($script:DvParityStruct) { if ($Uri -like '*teamtype eq 1*') { $content = '{"@odata.count":0}' } else { $content = $script:DvParityJson.dvteamsstruct.Replace('__TEAMID__', "33333333-3333-3333-3333-33333333333$teamNo") } }
        elseif ($script:DvParityTeamRich) {
            $rich = $script:DvParityJson.dvteamsrich.Replace('__TEAMID__', "33333333-3333-3333-3333-33333333333$teamNo").Replace('__TEAMIDB__', "44444444-4444-4444-4444-44444444444$teamNo")
            if ($Uri -like '*teamroles_association/any*') { $content = $rich }
            elseif ($Uri -like '*teamtype ne 1*') {
                if ($script:DvParityDenyTeams -eq 'org3' -and $Uri -like 'https://org3.crm.dynamics.com/*') { return [pscustomobject]@{ StatusCode = 403; Content = '{"error":{"code":"0x80040220","message":"Principal user is missing prvReadTeam privilege"}}'; Headers = $null } }
                $content = $rich
            }
            elseif ($Uri -like '*teamtype eq 1*') { $content = '{"@odata.count":0}' }
            else { $content = $rich }
        }
        else { $content = $script:DvParityJson.dvteams.Replace('__TEAMID__', "33333333-3333-3333-3333-33333333333$teamNo") }
    }
    elseif ($Uri -like '*teammemberships?fetchXml=*') {
        $teamNo = [regex]::Match($Uri, '^https://org(\d)\.').Groups[1].Value
        if ($script:DvParityTeamRich) { $content = $script:DvParityJson.dvteamcountsrich.Replace('__TEAMID__', "33333333-3333-3333-3333-33333333333$teamNo").Replace('__TEAMIDB__', "44444444-4444-4444-4444-44444444444$teamNo") }
        else { $content = $script:DvParityJson.dvteamcounts.Replace('__TEAMID__', "33333333-3333-3333-3333-33333333333$teamNo") }
    }
    elseif ($Uri -like '*/roles?*') {
        if ($Uri -like '*Bot Transcript Viewer*') { $teamNo = [regex]::Match($Uri, '^https://org(\d)\.').Groups[1].Value; $content = $script:DvParityJson.dvviewers.Replace('__TEAMID__', "33333333-3333-3333-3333-33333333333$teamNo") }
        elseif ($Uri -like '*Environment Maker*') { $content = $script:DvParityJson.dvprivileged }
        else { $content = $script:DvParityJson.dvadmins }
    }
    elseif ($Uri -like '*conversationtranscripts*') { $content = $script:DvParityJson.dvtranscripts }
    elseif ($script:DvParityStruct -and $Uri -like '*businessunits*') { $content = $script:DvParityJson.dvbu }
    elseif ($script:DvParityStruct -and $Uri -like '*systemusers?fetchXml=*') { $content = $script:DvParityJson.dvbucounts }
    elseif ($script:DvParityStruct -and $Uri -like '*fieldsecurityprofiles*') {
        if ($Uri -like '*systemuserprofiles_association*') { return [pscustomobject]@{ StatusCode = 400; Content = '{"error":{"code":"0x80040216","message":"An unexpected error occurred."}}'; Headers = $null } }
        $content = $script:DvParityJson.dvfsprofile
    }
    elseif ($script:DvParityStruct -and $Uri -like '*fieldpermissions*') { $content = $script:DvParityJson.dvfieldperms }
    elseif ($script:DvParityAuthorRole -and $Uri -like '*systemuserroles_association/any*') { if ($Uri -like '*Environment Maker*') { $content = $script:DvParityJson.dvarauthmaker } elseif ($Uri -like '*Bot Author*') { $content = $script:DvParityJson.dvarauthbotauthor } elseif ($Uri -like '*System Administrator*') { $content = $script:DvParityJson.dvarauthsa } else { $content = '{"value":[]}' } }
    elseif ($Uri -like '*systemusers*') { if ($Uri -like '*EXT*') { if ($script:DvParityTeamRich) { $content = $script:DvParityJson.dvguestsrich.Replace('__TEAMIDB__', "44444444-4444-4444-4444-44444444444" + [regex]::Match($Uri, '^https://org(\d)\.').Groups[1].Value) } else { $content = $script:DvParityJson.dvguests } } else { $content = $script:DvParityJson.systemusers } }
    elseif ($Uri -like '*botcomponents*') { $content = $script:DvParityJson.botcomponents }
    elseif ($Uri -like '*bots*') { $content = $script:DvParityJson.bots }
    elseif ($Uri -like '*workflows*') { $content = $script:DvParityJson.workflows.Replace('__BASE__', [regex]::Match($Uri, '^https://[^/]+').Value) }
    return [pscustomobject]@{ StatusCode = 200; Content = $content; Headers = $null }
}
function Set-DvParityWorkerMock {
    $preludeText = @'
function Invoke-DvParityWebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    $content = '{"value":[]}'
    if ($Uri -like '*serviceendpoints*') { $content = '__SERVICEENDPOINTS__' }
    elseif ($Uri -like '*environmentvariabledefinitions*') { $content = '__ENVIRONMENTVARIABLEDEFINITIONS__' }
    elseif ($Uri -like '*solutions*') { $content = '__SOLUTIONS__' }
    elseif ($Uri -like '*/teams(*/teammembership_association*') { $content = '__DVTEAMMEMBERS__' }
    elseif ($Uri -like '*/teams?*') {
        if ('__STRUCT__' -eq 'true') { if ($Uri -like '*teamtype eq 1*') { $content = '{"@odata.count":0}' } else { $content = '__DVTEAMSSTRUCT__' } }
        elseif ('__TEAMRICH__' -eq 'true') {
            if ($Uri -like '*teamroles_association/any*') { $content = '__DVTEAMSRICH__' }
            elseif ($Uri -like '*teamtype ne 1*') {
                if ('__DENYTEAMS__' -eq 'org3' -and $Uri -like 'https://org3.crm.dynamics.com/*') {
                    $resp = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], 403))
                    $er = New-Object System.Management.Automation.ErrorRecord((New-Object ApiFailException('Response status code does not indicate success: 403 (Forbidden).', $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
                    $PSCmdlet.ThrowTerminatingError($er)
                }
                $content = '__DVTEAMSRICH__'
            }
            elseif ($Uri -like '*teamtype eq 1*') { $content = '{"@odata.count":0}' }
            else { $content = '__DVTEAMSRICH__' }
        }
        else { $content = '__DVTEAMS__' }
    }
    elseif ($Uri -like '*teammemberships?fetchXml=*') { if ('__TEAMRICH__' -eq 'true') { $content = '__DVTEAMCOUNTSRICH__' } else { $content = '__DVTEAMCOUNTS__' } }
    elseif ($Uri -like '*/roles?*') {
        if ($Uri -like '*Bot Transcript Viewer*') { $content = '__DVVIEWERS__' }
        elseif ($Uri -like '*Environment Maker*') { $content = '__DVPRIVILEGED__' }
        else { $content = '__DVADMINS__' }
    }
    elseif ($Uri -like '*conversationtranscripts*') { $content = '__DVTRANSCRIPTS__' }
    elseif ($Uri -like '*organizations*') {
        if ('__DENYORG__' -eq 'true' -and ($Uri -like 'https://org1.crm.dynamics.com/*' -or $Uri -like 'https://org3.crm.dynamics.com/*')) {
            $resp = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], 403))
            $er = New-Object System.Management.Automation.ErrorRecord((New-Object ApiFailException('Response status code does not indicate success: 403 (Forbidden).', $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
            $PSCmdlet.ThrowTerminatingError($er)
        }
        if ($Uri -like '*enableipbasedfirewallrule*') { $content = '__DVORGSEC__' } else { $content = '__DVORGS__' }
    }
    elseif ('__STRUCT__' -eq 'true' -and $Uri -like '*businessunits*') { $content = '__DVBUS__' }
    elseif ('__STRUCT__' -eq 'true' -and $Uri -like '*systemusers?fetchXml=*') { $content = '__DVBUCOUNTS__' }
    elseif ('__STRUCT__' -eq 'true' -and $Uri -like '*fieldsecurityprofiles*') {
        if ($Uri -like '*systemuserprofiles_association*') {
            $resp = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], 400))
            $er = New-Object System.Management.Automation.ErrorRecord((New-Object ApiFailException('Response status code does not indicate success: 400 (Bad Request).', $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
            $PSCmdlet.ThrowTerminatingError($er)
        }
        $content = '__DVFSPROFILE__'
    }
    elseif ('__STRUCT__' -eq 'true' -and $Uri -like '*fieldpermissions*') { $content = '__DVFIELDSPERMS__' }
    elseif ('__AUTHORROLE__' -eq 'true' -and $Uri -like '*systemuserroles_association/any*') { if ($Uri -like '*Environment Maker*') { $content = '__DVARAUTHMAKER__' } elseif ($Uri -like '*Bot Author*') { $content = '__DVARAUTHBOTAUTHOR__' } elseif ($Uri -like '*System Administrator*') { $content = '__DVARAUTHSA__' } else { $content = '{"value":[]}' } }
    elseif ($Uri -like '*systemusers*') { if ($Uri -like '*EXT*') { if ('__TEAMRICH__' -eq 'true') { $content = '__DVGUESTSRICH__' } else { $content = '__DVGUESTS__' } } else { $content = '__SYSTEMUSERS__' } }
    elseif ($Uri -like '*botcomponents*') { $content = '__BOTCOMPONENTS__' }
    elseif ($Uri -like '*bots*') { $content = '__BOTS__' }
    elseif ($Uri -like '*workflows*') { $content = '__WORKFLOWS__' }
    if ($content.Contains('__TEAMID__')) { $teamNo = [regex]::Match($Uri, '^https://org(\d)\.').Groups[1].Value
        $content = $content.Replace('__TEAMID__', "33333333-3333-3333-3333-33333333333$teamNo") }
    if ($content.Contains('__TEAMIDB__')) { $teamNo = [regex]::Match($Uri, '^https://org(\d)\.').Groups[1].Value
        $content = $content.Replace('__TEAMIDB__', "44444444-4444-4444-4444-44444444444$teamNo") }
    $content = $content.Replace('__BASE__', [regex]::Match($Uri, '^https://[^/]+').Value)
    return [pscustomobject]@{ StatusCode = 200; Content = $content; Headers = $null }
}
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    Invoke-DvParityWebRequest @PSBoundParameters
}
'@
    $preludeText = $preludeText.Replace('__SERVICEENDPOINTS__', $script:DvParityJson.serviceendpoints).Replace('__ENVIRONMENTVARIABLEDEFINITIONS__', $script:DvParityJson.environmentvariabledefinitions).Replace('__SOLUTIONS__', $script:DvParityJson.solutions).Replace('__ORGANIZATIONS__', $script:DvParityJson.organizations).Replace('__DVORGS__', $script:DvParityJson.dataverseorgs).Replace('__DVORGSEC__', $script:DvParityJson.dvorgsec).Replace('__DVADMINS__', $script:DvParityJson.dvadmins).Replace('__DVPRIVILEGED__', $script:DvParityJson.dvprivileged).Replace('__DVVIEWERS__', $script:DvParityJson.dvviewers).Replace('__DVGUESTS__', $script:DvParityJson.dvguests).Replace('__DVTEAMCOUNTS__', $script:DvParityJson.dvteamcounts).Replace('__DVTEAMS__', $script:DvParityJson.dvteams).Replace('__DVTEAMMEMBERS__', $script:DvParityJson.dvteammembers).Replace('__DVTRANSCRIPTS__', $script:DvParityJson.dvtranscripts).Replace('__SYSTEMUSERS__', $script:DvParityJson.systemusers).Replace('__BOTS__', $script:DvParityJson.bots).Replace('__BOTCOMPONENTS__', $script:DvParityJson.botcomponents).Replace('__WORKFLOWS__', $script:DvParityJson.workflows).Replace('__DVTEAMSRICH__', $script:DvParityJson.dvteamsrich).Replace('__DVGUESTSRICH__', $script:DvParityJson.dvguestsrich).Replace('__DVTEAMCOUNTSRICH__', $script:DvParityJson.dvteamcountsrich).Replace('__DVTEAMSSTRUCT__', $script:DvParityJson.dvteamsstruct).Replace('__DVBUS__', $script:DvParityJson.dvbu).Replace('__DVBUCOUNTS__', $script:DvParityJson.dvbucounts).Replace('__DVFSPROFILE__', $script:DvParityJson.dvfsprofile).Replace('__DVFIELDSPERMS__', $script:DvParityJson.dvfieldperms).Replace("'__STRUCT__'", $(if ($script:DvParityStruct) { "'true'" } else { "'false'" })).Replace("'__TEAMRICH__'", $(if ($script:DvParityTeamRich) { "'true'" } else { "'false'" })).Replace("'__DENYTEAMS__'", "'$($script:DvParityDenyTeams)'").Replace('__DVARAUTHSA__', $script:DvParityJson.dvarauthsa).Replace('__DVARAUTHMAKER__', $script:DvParityJson.dvarauthmaker).Replace('__DVARAUTHBOTAUTHOR__', $script:DvParityJson.dvarauthbotauthor).Replace("'__DENYORG__'", $(if ($script:DvParityDenyHost -ne 'none') { "'true'" } else { "'false'" })).Replace("'__AUTHORROLE__'", $(if ($script:DvParityAuthorRole) { "'true'" } else { "'false'" }))
    $path = Join-Path ([System.IO.Path]::GetTempPath()) ("ppcs-dv-parity-{0}.ps1" -f [guid]::NewGuid().ToString('N'))
    Set-Content -LiteralPath $path -Value $preludeText -Encoding UTF8
    $script:DvPreludeFiles.Add($path)
    return $path
}
$testEnvs = @{}
foreach ($n in 1..4) {
    $id = "00000000-0000-0000-0000-00000000000$n"
    $testEnvs[$id] = [pscustomobject]@{ Id = $id; Name = "e$n"; Type = 'Production'; Url = "https://org$n.crm.dynamics.com"; DataverseId = "dv-$n" }
}

# Runs one step at parallelism 1 (inline, main-runspace mock) and 4 (pool, worker prelude mock) from the same clean state and returns both outcomes.
# ApiLog is compared on the fields a run controls (Name, Method, Endpoint, Status, Ok, Rows, Error) because Ms is a timing and RequestId comes from the service.
function Test-DvParity {
    param([scriptblock]$Action, [string[]]$Exclude = @('ApiLog'))
    $names = @('Findings', 'ApiLog', 'Limitations', 'AccessRows', 'AccessSource', 'EnvFacts', 'DvTeams', 'DvTeamMembers', 'DvMemberFailures', 'DeepAgentRows', 'AgentAccess', 'Kpi')
    $sigNames = @($names | Where-Object { $Exclude -notcontains $_ })
    $out = @{}
    foreach ($mode in @('Inline', 'Parallel')) {
        Reset-DvState
        $script:StepConfidence = 'Configuration'
        $script:StepCoverage = ''
        $script:StepCoverageKeys.Clear()
        $script:StepCoverageNotes = @{}
        $script:TokenByHost = @{}
        $script:TokenCalls.Clear()
        $script:DvLimiter = $null
        $script:StepIndex = 0
        $script:StepTotal = 0
        $script:DvWorkerRunner = $null
        $err = $null
        if ($mode -eq 'Inline') {
            $script:DvParallelism = 1
            $script:DvWorkerPrelude = $null
            $global:DvMockResponse = $script:DvParitySeqMock
        }
        else {
            $script:DvParallelism = 4
            $script:DvWorkerPrelude = Set-DvParityWorkerMock
            $global:DvMockResponse = $null
        }
        try { $null = & $Action }
        catch { $err = $_.Exception.Message }
        finally {
            $script:DvParallelism = 1
            $script:DvWorkerPrelude = $null
            $script:DvWorkerRunner = $null
            $global:DvMockResponse = $null
        }
        $log = @($script:ApiLog | ForEach-Object { "$($_.Name)|$($_.Method)|$($_.Endpoint)|$($_.Status)|$($_.Ok)|$($_.Rows)|$($_.Error)" })
        $out[$mode] = @{
            Signature = Get-DvStateSignature -Names $sigNames
            ApiLog = ($log -join "`n")
            ApiCount = $log.Count
            LogNames = ((@($script:ApiLog | ForEach-Object { "$($_.Name)[$($_.Rows)]" })) -join ',')
            Findings = @($script:Findings).Count
            FindingIds = ((@($script:Findings | ForEach-Object { "$($_.Id)=$($_.Status)" })) -join ',')
            AccessRows = @($script:AccessRows).Count
            TokenCalls = ($script:TokenCalls -join ',')
            AgentAccess = $script:AgentAccess
            Teams = ((@($script:DvTeams.Keys | Sort-Object) | ForEach-Object { $s = $script:DvTeams[$_]; "$_[counts=$($s.CountsRead);guests=$($s.GuestState)]:" + ((@($s.Teams) | ForEach-Object { "$($_.Name)=$($_.MemberCount)" }) -join ',') }) -join ' ; ')
            Err = $err
        }
    }
    return $out
}

$parity = Test-DvParity -Action { Test-DataverseIntegration -EnvMap $testEnvs }
Assert-That ($null -eq $parity.Inline.Err) "Test-DataverseIntegration inline completes without an error (got '$($parity.Inline.Err)')"
Assert-That ($null -eq $parity.Parallel.Err) "Test-DataverseIntegration in the pool completes without an error (got '$($parity.Parallel.Err)')"
Assert-That ($null -ne (Get-Command Get-DvIntegrationRead -ErrorAction SilentlyContinue)) "Get-DvIntegrationRead exists"
Assert-That ($parity.Inline.Findings -gt 0) "Test-DataverseIntegration adds findings sequentially (got $($parity.Inline.Findings))"
Assert-That ($parity.Inline.Signature -ceq $parity.Parallel.Signature) "Test-DataverseIntegration findings and state are identical sequentially and in the pool (inline: $($parity.Inline.FindingIds); pool: $($parity.Parallel.FindingIds))"
Assert-That ($parity.Inline.ApiLog -ceq $parity.Parallel.ApiLog) "Test-DataverseIntegration API log is identical sequentially and in the pool (inline: $($parity.Inline.LogNames); pool: $($parity.Parallel.LogNames))"
Assert-That ($parity.Inline.ApiCount -gt 0 -and $parity.Parallel.ApiCount -eq $parity.Inline.ApiCount) "Test-DataverseIntegration makes the same API calls in both modes (inline $($parity.Inline.ApiCount), pool $($parity.Parallel.ApiCount))"
$inlineHosts = (@($parity.Inline.TokenCalls -split ',' | Sort-Object -Unique) -join ',')
$poolHosts = (@($parity.Parallel.TokenCalls -split ',' | Sort-Object -Unique) -join ',')
$poolTokenCalls = @($parity.Parallel.TokenCalls -split ',').Count
Assert-That ($inlineHosts -ceq $poolHosts -and $poolTokenCalls -eq 4) "Test-DataverseIntegration asks the main thread for one token per environment and for the same hosts as a sequential run (inline '$($parity.Inline.TokenCalls)', pool '$($parity.Parallel.TokenCalls)')"

# Section 7: application users and the roles they hold (5.4).
$app = Test-DvParity -Action { Test-DataverseApplicationUser -EnvMap $testEnvs }
Assert-That ($null -eq $app.Inline.Err) "Test-DataverseApplicationUser inline completes without an error (got '$($app.Inline.Err)')"
Assert-That ($null -eq $app.Parallel.Err) "Test-DataverseApplicationUser in the pool completes without an error (got '$($app.Parallel.Err)')"
Assert-That ($null -ne (Get-Command Get-DvApplicationUserRead -ErrorAction SilentlyContinue)) "Get-DvApplicationUserRead exists"
Assert-That ($app.Inline.AccessRows -gt 0) "Test-DataverseApplicationUser adds access rows sequentially (got $($app.Inline.AccessRows))"
Assert-That ($app.Inline.AccessRows -eq $app.Parallel.AccessRows) "Test-DataverseApplicationUser adds the same access rows sequentially and in the pool (inline $($app.Inline.AccessRows), pool $($app.Parallel.AccessRows))"
Assert-That ($app.Inline.Signature -ceq $app.Parallel.Signature) "Test-DataverseApplicationUser findings, access rows and state are identical sequentially and in the pool (inline: $($app.Inline.FindingIds); pool: $($app.Parallel.FindingIds))"
Assert-That ($app.Inline.ApiLog -ceq $app.Parallel.ApiLog -and $app.Inline.ApiCount -gt 0) "Test-DataverseApplicationUser API log is identical sequentially and in the pool (inline: $($app.Inline.LogNames); pool: $($app.Parallel.LogNames))"

# Section 8: agent access control and sign-in (9.1).
$agent = Test-DvParity -Action { Test-AgentAccessControl -EnvMap $testEnvs -AgentView @() }
Assert-That ($null -eq $agent.Inline.Err) "Test-AgentAccessControl inline completes without an error (got '$($agent.Inline.Err)')"
Assert-That ($null -eq $agent.Parallel.Err) "Test-AgentAccessControl in the pool completes without an error (got '$($agent.Parallel.Err)')"
Assert-That ($null -ne (Get-Command Get-DvAgentAccessRead -ErrorAction SilentlyContinue)) "Get-DvAgentAccessRead exists"
Assert-That ($agent.Inline.Signature -ceq $agent.Parallel.Signature) "Test-AgentAccessControl findings and state are identical sequentially and in the pool (inline: $($agent.Inline.FindingIds); pool: $($agent.Parallel.FindingIds))"
Assert-That ($agent.Inline.ApiLog -ceq $agent.Parallel.ApiLog -and $agent.Inline.ApiCount -gt 0) "Test-AgentAccessControl API log is identical sequentially and in the pool (inline: $($agent.Inline.LogNames); pool: $($agent.Parallel.LogNames))"
Assert-That ($agent.Inline.AgentAccess['bot-1'].MultiTenant -eq $false) "Test-AgentAccessControl records AgentAccess for bot-1 sequentially (got '$($agent.Inline.AgentAccess['bot-1'].MultiTenant)')"
Assert-That ($agent.Parallel.AgentAccess['bot-1'].MultiTenant -eq $false) "Test-AgentAccessControl records AgentAccess for bot-1 in the pool (got '$($agent.Parallel.AgentAccess['bot-1'].MultiTenant)')"
Assert-That ($agent.Inline.AgentAccess['bot-1'].Published -eq $true -and $agent.Inline.AgentAccess['bot-1'].SignInAsNeeded -eq $false) "Test-AgentAccessControl records published and sign-in flags for bot-1"

# Section 9: agent deep scan (9.7-11.8).
$deep = Test-DvParity -Action { Test-DeepAgents -EnvMap $testEnvs -AgentView @() }
Assert-That ($null -eq $deep.Inline.Err) "Test-DeepAgents inline completes without an error (got '$($deep.Inline.Err)')"
Assert-That ($null -eq $deep.Parallel.Err) "Test-DeepAgents in the pool completes without an error (got '$($deep.Parallel.Err)')"
Assert-That ($null -ne (Get-Command Get-DvAgentRead -ErrorAction SilentlyContinue)) "Get-DvAgentRead exists"
Assert-That ($deep.Inline.Signature -ceq $deep.Parallel.Signature) "Test-DeepAgents findings and state are identical sequentially and in the pool (inline: $($deep.Inline.FindingIds); pool: $($deep.Parallel.FindingIds))"
Assert-That ($deep.Inline.ApiLog -ceq $deep.Parallel.ApiLog -and $deep.Inline.ApiCount -gt 0) "Test-DeepAgents API log is identical sequentially and in the pool (inline: $($deep.Inline.LogNames); pool: $($deep.Parallel.LogNames))"
Assert-That ($script:DeepAgentRows.Count -eq $testEnvs.Count) "Test-DeepAgents records one agent row per environment (got $($script:DeepAgentRows.Count))"
Assert-That (@($script:DeepAgentRows | Where-Object { $_.Agent -eq 'Agent One' -and $_.HttpNodes -eq 1 -and $_.HttpHosts -eq 'api.contoso.com' -and -not $_.McpActions -and $_.Triggers -eq '' }).Count -eq $testEnvs.Count) "Test-DeepAgents rows carry the bot name and its HTTP node host (got '@($script:DeepAgentRows | ForEach-Object { "$($_.Agent)/$($_.HttpNodes)/$($_.HttpHosts)" })')"

# Section 10: flow definitions (8.2-8.8).
$flow = Test-DvParity -Action { Test-DeepFlows -EnvMap $testEnvs }
Assert-That ($null -eq $flow.Inline.Err) "Test-DeepFlows inline completes without an error (got '$($flow.Inline.Err)')"
Assert-That ($null -eq $flow.Parallel.Err) "Test-DeepFlows in the pool completes without an error (got '$($flow.Parallel.Err)')"
Assert-That ($null -ne (Get-Command Get-DvFlowRead -ErrorAction SilentlyContinue)) "Get-DvFlowRead exists"
Assert-That ($flow.Inline.Signature -ceq $flow.Parallel.Signature) "Test-DeepFlows findings and state are identical sequentially and in the pool (inline: $($flow.Inline.FindingIds); pool: $($flow.Parallel.FindingIds))"
Assert-That ($flow.Inline.ApiLog -ceq $flow.Parallel.ApiLog -and $flow.Inline.ApiCount -gt 0) "Test-DeepFlows API log is identical sequentially and in the pool (inline: $($flow.Inline.LogNames); pool: $($flow.Parallel.LogNames))"
$capped = @($script:Limitations | Where-Object { $_.Area -eq 'Flow definition scan' -and $_.Text -match 'capped at about \d+ \(-MaxFlowDefinitionsPerEnvironment\)' })
Assert-That ($capped.Count -eq $testEnvs.Count) "a truncated flow page adds the capped limitation for each environment (got $($capped.Count))"
Assert-That (@($script:Findings | Where-Object { $_.Id -eq '8.2' -and $_.Status -eq 'Fail' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '8.6' -and $_.Status -eq 'Warning' }).Count -eq 2 -and @($script:Findings | Where-Object { $_.Id -eq '8.8' -and $_.Status -eq 'Warning' }).Count -eq 1) "flow findings reflect the open trigger, external host, plain HTTP action and suspended flow (got $($flow.Parallel.FindingIds))"

# ---- 11. organization, administrators, transcripts and solutions: Test-Dataverse in both modes, and one environment refused
$org = Test-DvParity -Action { Test-Dataverse -EnvMap $testEnvs }
Assert-That ($null -eq $org.Inline.Err) "Test-Dataverse inline completes without an error (got '$($org.Inline.Err)')"
Assert-That ($null -eq $org.Parallel.Err) "Test-Dataverse in the pool completes without an error (got '$($org.Parallel.Err)')"
Assert-That ($null -ne (Get-Command Get-DvOrganizationRead -ErrorAction SilentlyContinue)) "Get-DvOrganizationRead exists"
Assert-That ($org.Inline.Signature -ceq $org.Parallel.Signature) "Test-Dataverse findings and state are identical sequentially and in the pool (inline: $($org.Inline.FindingIds); pool: $($org.Parallel.FindingIds))"
Assert-That ($org.Inline.ApiLog -ceq $org.Parallel.ApiLog -and $org.Inline.ApiCount -gt 0) "Test-Dataverse API log is identical sequentially and in the pool (inline: $($org.Inline.LogNames); pool: $($org.Parallel.LogNames))"
Assert-That ($org.Inline.AccessRows -eq $testEnvs.Count * 2) "Test-Dataverse adds the direct and team System Administrator access rows for each environment (got $($org.Inline.AccessRows))"
Assert-That (@($script:AccessRows | Where-Object { $_.Source -eq '6.1' -and $_.How -eq 'Direct' }).Count -eq $testEnvs.Count -and @($script:AccessRows | Where-Object { $_.Source -eq '6.1' -and $_.How -eq 'Via team' -and $_.Team -eq 'Admins Team' }).Count -eq $testEnvs.Count) "the 6.1 access rows record the direct holder and the team holder (got $(@($script:AccessRows | ForEach-Object { "$($_.How):$($_.Principal)" }) -join '; '))"
$factsOk = $true
foreach ($e in $testEnvs.Values) {
    $f = $script:EnvFacts[[string]$e.Id]
    if ($null -eq $f -or $f['DvAccess'] -ne $true -or $f['DvAudit'] -ne $true -or [int]$f['SysAdmins'] -ne 2) { $factsOk = $false }
}
Assert-That $factsOk "every environment records DvAccess, DvAudit and two System Administrators in both modes (got '$($script:EnvFacts | ConvertTo-Json -Compress -Depth 4)')"
Assert-That (@($script:Findings | Where-Object { $_.Id -eq '6.4' -and $_.Status -eq 'Pass' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '6.4' -and $_.Status -eq 'Info' -and $_.AlsoCovers -contains '16.3' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '6.1' -and $_.Status -eq 'Pass' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '6.5' -and $_.Status -eq 'Warning' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '13.1' -and $_.Status -eq 'Warning' }).Count -eq 1) "Test-Dataverse reports auditing, retention, administrators, transcript retention and solutions (got $($org.Parallel.FindingIds))"
Assert-That ([int]$script:AccessSource['6.1'].Read -eq $testEnvs.Count -and [int]$script:AccessSource['6.1'].Total -eq $testEnvs.Count -and [int]$script:AccessSource['6.1'].Partial -eq 0 -and [int]$script:Limitations.Count -eq 0) "the 6.1 access source counts every environment as fully read (Read '$($script:AccessSource['6.1'].Read)', Partial $($script:AccessSource['6.1'].Partial), limitations $($script:Limitations.Count))"

$script:DvParityDenyHost = 'org1,org3'
$denied = Test-DvParity -Action { Test-Dataverse -EnvMap $testEnvs }
$script:DvParityDenyHost = 'none'
Assert-That ($null -eq $denied.Inline.Err -and $null -eq $denied.Parallel.Err) "Test-Dataverse with one refused environment completes in both modes (inline '$($denied.Inline.Err)', pool '$($denied.Parallel.Err)')"
Assert-That ($denied.Inline.Signature -ceq $denied.Parallel.Signature) "a refused environment gives the same findings, access rows and facts sequentially and in the pool (inline: $($denied.Inline.FindingIds); pool: $($denied.Parallel.FindingIds))"
Assert-That ($denied.Inline.ApiLog -ceq $denied.Parallel.ApiLog) "a refused environment gives the same API log sequentially and in the pool (inline: $($denied.Inline.LogNames); pool: $($denied.Parallel.LogNames))"
$deniedFact = $script:EnvFacts['00000000-0000-0000-0000-000000000001']
Assert-That ($null -ne $deniedFact -and $deniedFact.Contains('DvAccess') -and $deniedFact['DvAccess'] -eq $false -and -not $deniedFact.Contains('DvAudit') -and -not $deniedFact.Contains('SysAdmins')) "the refused environment records DvAccess false and no audit or admin facts (got '$($deniedFact | ConvertTo-Json -Compress)')"
Assert-That ($script:EnvFacts['00000000-0000-0000-0000-000000000002']['DvAccess'] -eq $true -and [int]$script:EnvFacts['00000000-0000-0000-0000-000000000002']['SysAdmins'] -eq 2 -and $script:EnvFacts['00000000-0000-0000-0000-000000000003']['DvAccess'] -eq $false -and $script:EnvFacts['00000000-0000-0000-0000-000000000004']['DvAccess'] -eq $true) "only the refused environments are blocked (got '$($script:EnvFacts | ConvertTo-Json -Compress -Depth 4)')"
$blockedNote = @($script:Limitations | Where-Object { $_.Area -eq 'Dataverse' -and $_.Text -match '^2 of 4 targeted environments were not accessible to .+, so auditing, admin counts, transcripts and solutions are unknown for them\.$' })
Assert-That ($blockedNote.Count -eq 1) "two refused environments add one blocked limitation naming the count (got '$(@($script:Limitations | ForEach-Object { $_.Text }) -join ' | ')')"
$refusals = @($script:ApiLog | Where-Object { $_.Name -match '^Dataverse: organization( basic)? \((e1|e3)\)$' -and -not $_.Ok })
Assert-That ($refusals.Count -eq 4 -and @($refusals | Where-Object { $_.Status -eq 403 -and $_.Error -eq 'The service returned no error details.' }).Count -eq 4) "each refused environment logs the two failed organization reads with HTTP 403 (got $(@($refusals | ForEach-Object { "$($_.Name)=$($_.Status):$($_.Error)" }) -join ' | '))"
Assert-That ([int]$script:AccessSource['6.1'].Read -eq 2 -and [int]$script:AccessSource['6.1'].Total -eq 2 -and @($script:Findings | Where-Object { $_.Id -eq '6.1' -and $_.Status -eq 'Pass' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '13.1' -and $_.Status -eq 'Warning' -and $_.Value -match '^2 production environment' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '6.5' -and $_.Status -eq 'Warning' }).Count -eq 1) "the accessible environments still report administrators and solutions (got $($denied.Parallel.FindingIds))"

# ---- 12. environment security settings: Test-DataverseEnvironmentSecurity in both modes, and environments that could not be read are skipped
$sec = Test-DvParity -Action { Test-DataverseEnvironmentSecurity -EnvMap $testEnvs }
Assert-That ($null -eq $sec.Inline.Err) "Test-DataverseEnvironmentSecurity inline completes without an error (got '$($sec.Inline.Err)')"
Assert-That ($null -eq $sec.Parallel.Err) "Test-DataverseEnvironmentSecurity in the pool completes without an error (got '$($sec.Parallel.Err)')"
Assert-That ($null -ne (Get-Command Get-DvEnvironmentSecurityRead -ErrorAction SilentlyContinue)) "Get-DvEnvironmentSecurityRead exists"
Assert-That ($sec.Inline.Findings -gt 0) "Test-DataverseEnvironmentSecurity adds findings sequentially (got $($sec.Inline.Findings))"
Assert-That ($sec.Inline.Signature -ceq $sec.Parallel.Signature) "Test-DataverseEnvironmentSecurity findings, facts and state are identical sequentially and in the pool (inline: $($sec.Inline.FindingIds); pool: $($sec.Parallel.FindingIds))"
Assert-That ($sec.Inline.ApiLog -ceq $sec.Parallel.ApiLog -and $sec.Inline.ApiCount -gt 0) "Test-DataverseEnvironmentSecurity API log is identical sequentially and in the pool (inline: $($sec.Inline.LogNames); pool: $($sec.Parallel.LogNames))"
Assert-That (@($script:Findings | Where-Object { $_.Id -eq '6.6' -and $_.Value -match '; 4 environment\(s\) read$' }).Count -eq 4 -and @($script:Findings | Where-Object { $_.Id -eq '5.7' -and $_.Status -eq 'Pass' -and $_.Value -match 'allowed in 0 of 4 environments' -and $_.Value -match '; 4 environment\(s\) read$' }).Count -eq 1) "environment security reports the four read environments in its 6.6 and 5.7 findings (got $($sec.Parallel.FindingIds))"
$secFactsOk = $true
foreach ($e in $testEnvs.Values) {
    $f = $script:EnvFacts[[string]$e.Id]
    if ($null -eq $f -or $f['GuestRestricted'] -ne $true) { $secFactsOk = $false }
}
Assert-That $secFactsOk "every environment records GuestRestricted true in both modes (got '$($script:EnvFacts | ConvertTo-Json -Compress -Depth 4)')"

$secSkip = Test-DvParity -Action {
    Add-EnvFact '00000000-0000-0000-0000-000000000001' 'DvAccess' $false
    Add-EnvFact '00000000-0000-0000-0000-000000000003' 'DvAccess' $false
    Test-DataverseEnvironmentSecurity -EnvMap $testEnvs
}
Assert-That ($null -eq $secSkip.Inline.Err -and $null -eq $secSkip.Parallel.Err) "Test-DataverseEnvironmentSecurity with unreadable environments completes in both modes (inline '$($secSkip.Inline.Err)', pool '$($secSkip.Parallel.Err)')"
Assert-That ($secSkip.Inline.Signature -ceq $secSkip.Parallel.Signature) "environments without Dataverse access are skipped identically sequentially and in the pool (inline: $($secSkip.Inline.FindingIds); pool: $($secSkip.Parallel.FindingIds))"
Assert-That ($secSkip.Inline.ApiLog -ceq $secSkip.Parallel.ApiLog -and $secSkip.Inline.ApiCount -eq 2) "only the two accessible environments make a security settings call in either mode (inline: $($secSkip.Inline.LogNames); pool: $($secSkip.Parallel.LogNames))"
Assert-That (@($script:Findings | Where-Object { $_.Value -match '; 2 environment\(s\) read; 2 not accessible$' }).Count -eq 5 -and @($script:Findings | Where-Object { $_.Id -eq '5.7' -and $_.Value -match 'allowed in 0 of 2 environments' }).Count -eq 1) "the security findings name two read and two skipped environments (got $($secSkip.Parallel.FindingIds))"

# ---- 13. access roles, guests and transcript viewers: Test-DataverseAccess in both modes
$acc = Test-DvParity -Action { Test-DataverseAccess -EnvMap $testEnvs }
Assert-That ($null -eq $acc.Inline.Err) "Test-DataverseAccess inline completes without an error (got '$($acc.Inline.Err)')"
Assert-That ($null -eq $acc.Parallel.Err) "Test-DataverseAccess in the pool completes without an error (got '$($acc.Parallel.Err)')"
Assert-That ($null -ne (Get-Command Get-DvAccessRead -ErrorAction SilentlyContinue)) "Get-DvAccessRead exists"
Assert-That ($acc.Inline.Findings -gt 0) "Test-DataverseAccess adds findings sequentially (got $($acc.Inline.Findings))"
Assert-That ($acc.Inline.Signature -ceq $acc.Parallel.Signature) "Test-DataverseAccess findings, access rows and state are identical sequentially and in the pool (inline: $($acc.Inline.FindingIds); pool: $($acc.Parallel.FindingIds))"
Assert-That ($acc.Inline.ApiLog -ceq $acc.Parallel.ApiLog -and $acc.Inline.ApiCount -gt 0) "Test-DataverseAccess API log is identical sequentially and in the pool (inline: $($acc.Inline.LogNames); pool: $($acc.Parallel.LogNames))"
$accOk = $true
foreach ($e in $testEnvs.Values) { if ($script:AccessEnvRead["3.3|$([string]$e.Id)"] -ne $true) { $accOk = $false } }
Assert-That $accOk "each environment is recorded as read for access source 3.3 (got '$((@($script:AccessEnvRead.Keys)) -join ', ')')"
$accSources = @($script:AccessRows | ForEach-Object { [string]$_.Source } | Sort-Object -Unique)
Assert-That ((@('3.3', '5.4', '6.5') | Where-Object { $accSources -notcontains $_ }).Count -eq 0) "access rows are recorded for sources 3.3, 5.4 and 6.5 (got '$($accSources -join ',')')"
Assert-That (@($testEnvs.Keys | Where-Object { -not $script:DvTeams.ContainsKey($_) }).Count -eq 0) "every environment has a team snapshot for the transcript viewer teams (got '$((@($script:DvTeams.Keys)) -join ', ')')"
Assert-That (@($script:AccessRows | Where-Object { $_.Source -eq '3.3' -and $_.How -eq 'Via team' -and $_.Team -eq 'Admins Team' }).Count -eq $testEnvs.Count -and @($script:AccessRows | Where-Object { $_.Source -eq '5.4' -and $_.Kind -eq 'Application' -and $_.Role -eq 'System Administrator' }).Count -eq $testEnvs.Count -and @($script:AccessRows | Where-Object { $_.Source -eq '6.5' -and $_.Principal -in @('Vera Viewer', 'Admins Team') }).Count -eq $testEnvs.Count * 2) "the access rows record the maker via team, the application administrator and both transcript viewers (got '$((@($script:AccessRows | Where-Object { $_.Source -ne '6.1' } | ForEach-Object { "$($_.Source):$($_.How):$($_.Principal)" })) -join '; ')')"
Assert-That (@($script:Findings | Where-Object { $_.Id -eq '3.3' -and $_.Status -eq 'Warning' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '3.3' -and $_.Value -match '^8 user/role assignment\(s\)' -and $_.Value -match '4 of them through a team' -and $_.Value -match 'direct assignments only: 4' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '5.4' -and $_.Status -eq 'Warning' -and $_.Value -match '^4 application user\(s\)' -and @($_.Evidence).Count -eq 4 -and $_.Evidence[0].ApplicationUser -eq 'svc-admin' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '5.7' -and $_.Status -eq 'Warning' -and $_.Value -match '^8 enabled guest user\(s\)' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '6.5' -and $_.Status -eq 'Info' -and $_.Value -match '^4 user\(s\) and 4 team\(s\)' -and $_.Value -match '4 team membership\(s\) in total' }).Count -eq 1) "access findings report makers, application administrators, guests and transcript viewers (got $($acc.Parallel.FindingIds))"
Assert-That ([int]$script:AccessSource['3.3'].Read -eq $testEnvs.Count -and [int]$script:AccessSource['3.3'].Partial -eq 0 -and [int]$script:AccessSource['6.5'].Read -eq $testEnvs.Count -and [int]$script:AccessSource['6.5'].Total -eq $testEnvs.Count) "sources 3.3 and 6.5 count every environment as fully read (3.3 read '$($script:AccessSource['3.3'].Read)' partial '$($script:AccessSource['3.3'].Partial)'; 6.5 read '$($script:AccessSource['6.5'].Read)')"

# ---- 14. teams and team membership: Test-DataverseTeam in both modes
$script:TeamLimits = @{}
$script:DvParityTeamRich = $true
$script:DvParityDenyTeams = 'none'
$team = Test-DvParity -Action {
    Test-DataverseTeam -EnvMap $testEnvs
    $script:TeamLimits[$script:DvParallelism] = (@($script:Limitations | ForEach-Object { "$($_.Area)|$($_.Text)" }) -join "`n")
}
Assert-That ($null -ne (Get-Command Get-DvTeamRead -ErrorAction SilentlyContinue)) "Get-DvTeamRead exists"
Assert-That ($null -eq $team.Inline.Err -and $null -eq $team.Parallel.Err) "Test-DataverseTeam completes in both modes (inline '$($team.Inline.Err)', pool '$($team.Parallel.Err)')"
Assert-That ($team.Inline.Findings -gt 0) "Test-DataverseTeam adds findings sequentially (got $($team.Inline.Findings))"
Assert-That ($team.Inline.Signature -ceq $team.Parallel.Signature) "Test-DataverseTeam findings, team snapshots and facts are identical sequentially and in the pool (inline: $($team.Inline.FindingIds); pool: $($team.Parallel.FindingIds))"
Assert-That ($team.Inline.ApiLog -ceq $team.Parallel.ApiLog -and $team.Inline.ApiCount -eq 20) "Test-DataverseTeam API log is identical sequentially and in the pool (inline: $($team.Inline.ApiCount) calls: $($team.Inline.LogNames); pool: $($team.Parallel.LogNames))"
$teamFactsOk = $true
foreach ($e in $testEnvs.Values) {
    $f = $script:EnvFacts[[string]$e.Id]
    $snap = $script:DvTeams[[string]$e.Id]
    if ($null -eq $f -or $f['DefaultTeamPrivileged'] -ne $true -or $f['GuestTeamPrivileged'] -ne $true -or $null -eq $snap -or $snap.CountsRead -ne $true -or $snap.GuestState -ne 'Read' -or $snap.Read -ne $true) { $teamFactsOk = $false }
}
Assert-That $teamFactsOk "each environment records its team counts, guest state and privileged team facts in both modes (got '$($script:EnvFacts | ConvertTo-Json -Compress -Depth 4)')"
$teamCounts = @($script:Findings | Where-Object { $_.Id -eq '6.2' -and $_.Status -eq 'Info' -and $_.Title -eq 'Dataverse team counts by environment' })
Assert-That ($teamCounts.Count -eq 1 -and $teamCounts[0].Value -eq '8 team(s) (not counting access teams) in 4 of 4 accessible environment(s); 0 with no members; the largest has 2 member(s)' -and @($teamCounts[0].Evidence).Count -eq 4 -and $teamCounts[0].Evidence[0].OwnerTeams -eq '0' -and $teamCounts[0].Evidence[0].SecurityGroupTeams -eq '1' -and $teamCounts[0].Evidence[0].Microsoft365GroupTeams -eq '0' -and $teamCounts[0].Evidence[0].AccessTeams -eq '0' -and $teamCounts[0].Evidence[0].DefaultTeams -eq '1' -and $teamCounts[0].Evidence[0].TeamMemberships -eq '3' -and $teamCounts[0].Evidence[0].EmptyTeams -eq '0' -and $teamCounts[0].Evidence[0].LargestTeam -eq '2') "team counts finding reports the teams of every environment (got '$(if ($teamCounts.Count -gt 0) { $teamCounts[0].Value } else { 'no finding' })')"
$teamMembers = @($script:Findings | Where-Object { $_.Id -eq '6.2' -and $_.Status -eq 'Info' -and $_.Title -eq 'Dataverse team membership counts by team' })
$teamMemberEv = @($teamMembers[0].Evidence)
Assert-That ($teamMembers.Count -eq 1 -and $teamMembers[0].Value -eq '8 team(s) listed with their member counts (largest first; 0 with no members)' -and $teamMemberEv.Count -eq 8 -and $teamMemberEv[0].Environment -eq 'e1' -and $teamMemberEv[0].Team -eq 'Guest Team' -and $teamMemberEv[0].TeamType -eq 'Entra security group' -and $teamMemberEv[0].Includes -eq 'Members' -and $teamMemberEv[0].Members -eq '2' -and $teamMemberEv[0].Roles -eq 'Environment Maker' -and $teamMemberEv[0].OtherRoles -eq 0 -and $teamMemberEv[0].DefaultTeam -eq 'No' -and $teamMemberEv[0].EntraGroupId -eq 'grp-2' -and $teamMemberEv[4].Team -eq 'Default Team' -and $teamMemberEv[4].TeamType -eq 'Owner' -and $teamMemberEv[4].Includes -eq '' -and $teamMemberEv[4].Members -eq '1' -and $teamMemberEv[4].Roles -eq 'System Administrator' -and $teamMemberEv[4].DefaultTeam -eq 'Yes') "team membership finding lists teams largest first with their membership type and roles (got '$(if ($teamMembers.Count -gt 0) { $teamMembers[0].Value } else { 'no finding' })')"
$teamPriv = @($script:Findings | Where-Object { $_.Id -eq '6.2' -and $_.Status -eq 'Fail' -and $_.AlsoCovers -contains '6.1' -and $_.Title -eq 'Teams that hold administrator or build roles' })
$teamPrivEv = @($teamPriv[0].Evidence)
Assert-That ($teamPriv.Count -eq 1 -and $teamPriv[0].Value -eq '8 team(s) hold an administrator or build role: 4 rated Fail, 4 rated Warning' -and $teamPrivEv.Count -eq 8 -and $teamPrivEv[0].Team -eq 'Default Team' -and $teamPrivEv[0].Rating -eq 'Fail' -and $teamPrivEv[0].Concern -eq 'The default team holds System Administrator, so every user in its business unit is an administrator' -and $teamPrivEv[0].GuestMembers -eq '0' -and $teamPrivEv[4].Team -eq 'Guest Team' -and $teamPrivEv[4].Rating -eq 'Warning' -and $teamPrivEv[4].Concern -eq 'A team with guest members holds a build role' -and $teamPrivEv[4].GuestMembers -eq '1' -and $teamPrivEv[4].Includes -eq 'Members') "privileged teams are rated Fail for the default team and Warning for the guest team (got '$(if ($teamPriv.Count -gt 0) { $teamPriv[0].Value } else { 'no finding' })')"
Assert-That ($script:TeamLimits[1] -ceq $script:TeamLimits[4]) "Test-DataverseTeam limitations are identical sequentially and in the pool (inline '$($script:TeamLimits[1])'; pool '$($script:TeamLimits[4])')"
Assert-That (-not ($script:TeamLimits[1] -match 'could not be read')) "a fully read team list adds no limitation (got '$($script:TeamLimits[1])')"

$script:DvParityDenyTeams = 'org3'
$denied = Test-DvParity -Action {
    Test-DataverseTeam -EnvMap $testEnvs
    $script:TeamLimits[$script:DvParallelism] = (@($script:Limitations | ForEach-Object { "$($_.Area)|$($_.Text)" }) -join "`n")
}
Assert-That ($null -eq $denied.Inline.Err -and $null -eq $denied.Parallel.Err) "Test-DataverseTeam with an unreadable team list completes in both modes (inline '$($denied.Inline.Err)', pool '$($denied.Parallel.Err)')"
Assert-That ($denied.Inline.Signature -ceq $denied.Parallel.Signature) "an environment whose team list is denied is reported identically sequentially and in the pool (inline: $($denied.Inline.FindingIds); pool: $($denied.Parallel.FindingIds))"
Assert-That ($denied.Inline.ApiLog -ceq $denied.Parallel.ApiLog -and $denied.Inline.ApiCount -eq 20) "the denied team list makes the same calls in both modes (inline: $($denied.Inline.LogNames); pool: $($denied.Parallel.LogNames))"
Assert-That ($script:TeamLimits[1] -ceq $script:TeamLimits[4] -and $script:TeamLimits[1] -eq "Dataverse teams|The team list could not be read in 1 of 4 accessible environment(s), so team counts are missing there (teams: HTTP 403). The API call log shows which calls failed.") "the unread team list limitation is identical sequentially and in the pool (inline '$($script:TeamLimits[1])'; pool '$($script:TeamLimits[4])')"
Assert-That (@($script:Findings | Where-Object { $_.Id -eq '6.2' -and $_.Status -eq 'Info' -and $_.Title -eq 'Dataverse team counts by environment' -and $_.Value -eq '6 team(s) (not counting access teams) in 3 of 4 accessible environment(s); 0 with no members; the largest has 2 member(s)' -and @($_.Evidence)[3].Environment -eq 'e4' -and @($_.Evidence)[2].OwnerTeams -eq 'Not read' -and @($_.Evidence)[2].AccessTeams -eq '0' }).Count -eq 1 -and @($script:Findings | Where-Object { $_.Id -eq '6.2' -and $_.Status -eq 'Fail' -and $_.Value -eq '8 team(s) hold an administrator or build role: 4 rated Fail, 4 rated Warning' }).Count -eq 1) "the unread team list lowers the environment counts but keeps privileged teams from every environment (got $($denied.Parallel.FindingIds))"
$script:DvParityTeamRich = $false
$script:DvParityDenyTeams = 'none'

# ---- 15. business units and column security: Test-DataverseStructure in both modes
$script:DvParityStruct = $true
$struct = Test-DvParity -Action { Test-DataverseStructure -EnvMap $testEnvs }
Assert-That ($null -ne (Get-Command Get-DvStructureRead -ErrorAction SilentlyContinue)) "Get-DvStructureRead exists"
Assert-That ($null -eq $struct.Inline.Err -and $null -eq $struct.Parallel.Err) "Test-DataverseStructure completes in both modes (inline '$($struct.Inline.Err)', pool '$($struct.Parallel.Err)')"
Assert-That ($struct.Inline.Findings -gt 0) "Test-DataverseStructure adds findings sequentially (got $($struct.Inline.Findings))"
Assert-That ($struct.Inline.Signature -ceq $struct.Parallel.Signature) "Test-DataverseStructure findings, team snapshots and facts are identical sequentially and in the pool (inline: $($struct.Inline.FindingIds); pool: $($struct.Parallel.FindingIds))"
Assert-That ($struct.Inline.ApiLog -ceq $struct.Parallel.ApiLog -and $struct.Inline.ApiCount -eq 32) "Test-DataverseStructure API log is identical sequentially and in the pool (inline: $($struct.Inline.ApiCount) calls: $($struct.Inline.LogNames); pool: $($struct.Parallel.LogNames))"
$structTeamsOk = $true
foreach ($e in $testEnvs.Values) {
    $snap = $script:DvTeams[[string]$e.Id]
    if ($null -eq $snap -or $snap.Read -ne $true -or $snap.HasMembershipType -ne $true) { $structTeamsOk = $false }
}
Assert-That $structTeamsOk "each environment records its team snapshot in both modes (got '$((@($script:DvTeams.Keys)) -join ', ')')"
$structBu = @($script:Findings | Where-Object { $_.Id -eq '6.2' -and $_.Status -eq 'Info' -and $_.Title -eq 'Business unit structure' })
$structBuEv = @($structBu[0].Evidence)
Assert-That ($structBu.Count -eq 1 -and $structBu[0].Value -eq '8 business unit(s) in 4 of 4 accessible environment(s); production environments with only the root business unit: 0 of 4' -and $structBuEv.Count -eq 8 -and $structBuEv[0].Environment -eq 'e1' -and $structBuEv[0].Type -eq 'Production' -and $structBuEv[0].BusinessUnit -eq 'Child BU' -and $structBuEv[0].ParentBusinessUnit -eq 'Root BU' -and $structBuEv[0].Level -eq 2 -and $structBuEv[0].Disabled -eq 'No' -and $structBuEv[0].Users -eq '3' -and $structBuEv[0].Teams -eq '1' -and $structBuEv[1].BusinessUnit -eq 'Root BU' -and $structBuEv[1].ParentBusinessUnit -eq '' -and $structBuEv[1].Level -eq 1 -and $structBuEv[1].Users -eq '1' -and $structBuEv[1].Teams -eq '0') "business unit finding reports grouped user counts, levels and teams (got '$(if ($structBu.Count -gt 0) { $structBu[0].Value } else { 'no finding' })'; first row users '$($structBuEv[0].Users)', teams '$($structBuEv[0].Teams)')"
$structCs = @($script:Findings | Where-Object { $_.Id -eq '6.3' -and $_.Status -eq 'Info' -and $_.Title -eq 'Column security profiles and secured columns' })
$structCsEv = @($structCs[0].Evidence)
Assert-That ($structCs.Count -eq 1 -and $structCs[0].Value -eq '4 column security profile(s) protect 4 column(s) in 4 table(s) in 4 of 4 accessible environment(s); production environments with no profile: 0 of 4' -and $structCsEv.Count -eq 4 -and $structCsEv[0].Environment -eq 'e1' -and $structCsEv[0].Profile -eq 'Salary Profile' -and $structCsEv[0].SecuredColumns -eq '1' -and $structCsEv[0].Tables -eq '1' -and $structCsEv[0].Users -eq 'Not read' -and $structCsEv[0].Teams -eq 'Not read' -and $structCsEv[3].Environment -eq 'e4') "column security finding counts secured columns and tables from the basic profile fallback (got '$(if ($structCs.Count -gt 0) { $structCs[0].Value } else { 'no finding' })'; row '$($structCsEv[0].Profile)' columns '$($structCsEv[0].SecuredColumns)' users '$($structCsEv[0].Users)')"
Assert-That (@($script:Limitations).Count -eq 0) "Test-DataverseStructure adds no limitation when the profile fallback succeeds (got '$((@($script:Limitations | ForEach-Object { $_.Text })) -join ' | ')')"
Reset-DvState
$script:TokenCalls.Clear()
$script:DvParallelism = 1
$global:DvMockResponse = $script:DvParitySeqMock
try { $structInfo = Get-InfoLine { Test-DataverseStructure -EnvMap $testEnvs } } finally { $global:DvMockResponse = $null }
Assert-That (@($structInfo).Count -eq 0) "Test-DataverseStructure writes nothing to the information stream (got '$($structInfo -join ' | ')')"
$script:DvParallelism = 4
$script:DvWorkerPrelude = Set-DvParityWorkerMock
$workerInfo = Get-InfoLine { Test-DataverseStructure -EnvMap $testEnvs }
Assert-That (@($workerInfo).Count -eq 0) "Test-DataverseStructure in the pool writes nothing to the main information stream (got '$($workerInfo -join ' | ')')"
Assert-That (@($script:Limitations).Count -eq 0) "Test-DataverseStructure in the pool adds no limitation (got '$((@($script:Limitations | ForEach-Object { $_.Text })) -join ' | ')')"
$script:DvParallelism = 1
$script:DvWorkerPrelude = $null
$script:DvWorkerRunner = $null
$script:DvParityStruct = $false

# ---- 16. agent author roles: Test-DataverseAuthorRole in both modes
$script:DvParityAuthorRole = $true
$script:DvParityTeamRich = $true
$author = Test-DvParity -Action { Test-DataverseAuthorRole -EnvMap $testEnvs }
Assert-That ($null -ne (Get-Command Get-DvAuthorRoleRead -ErrorAction SilentlyContinue)) "Get-DvAuthorRoleRead exists"
Assert-That ($null -eq $author.Inline.Err -and $null -eq $author.Parallel.Err) "Test-DataverseAuthorRole completes in both modes (inline '$($author.Inline.Err)', pool '$($author.Parallel.Err)')"
Assert-That ($author.Inline.Findings -gt 0) "Test-DataverseAuthorRole adds findings sequentially (got $($author.Inline.Findings))"
Assert-That ($author.Inline.Signature -ceq $author.Parallel.Signature) "Test-DataverseAuthorRole findings, team snapshots and facts are identical sequentially and in the pool (inline: $($author.Inline.FindingIds); pool: $($author.Parallel.FindingIds))"
Assert-That ($author.Inline.ApiLog -ceq $author.Parallel.ApiLog -and $author.Inline.ApiCount -eq 36) "Test-DataverseAuthorRole API log is identical sequentially and in the pool (inline: $($author.Inline.ApiCount) calls: $($author.Inline.LogNames); pool: $($author.Parallel.LogNames))"
$authorFinding = @($script:Findings | Where-Object { $_.Id -eq '9.8' -and $_.Title -eq 'Who holds the agent author roles' })
$authorEv = @($authorFinding[0].Evidence)
Assert-That ($authorFinding.Count -eq 1 -and $authorFinding[0].Status -eq 'Info' -and $authorFinding[0].Value -eq 'Highest number of users holding a role in one environment: Environment Maker 7, System Administrator 6; 4 accessible environment(s) checked' -and $authorFinding[0].Recommendation -like 'Recommended: keep System Administrator*' -and $authorEv.Count -eq 20 -and $authorEv[0].Environment -eq 'e1' -and $authorEv[0].Type -eq 'Production' -and $authorEv[0].Role -eq 'System Administrator' -and $authorEv[0].UsersWithRole -eq '6' -and $authorEv[0].TeamsWithRole -eq '1' -and $authorEv[0].TeamMemberships -eq '1' -and $authorEv[1].Role -eq 'System Customizer' -and $authorEv[1].UsersWithRole -eq 'Not read' -and $authorEv[1].TeamsWithRole -eq '0' -and $authorEv[1].TeamMemberships -eq '0' -and $authorEv[2].Role -eq 'Environment Maker' -and $authorEv[2].UsersWithRole -eq '7' -and $authorEv[2].TeamsWithRole -eq '1' -and $authorEv[2].TeamMemberships -eq '2' -and $authorEv[3].Role -eq 'Bot Author (deprecated)' -and $authorEv[3].UsersWithRole -eq '5000+' -and $authorEv[3].TeamsWithRole -eq '0' -and $authorEv[3].TeamMemberships -eq '0' -and $authorEv[4].Role -eq 'Bot Contributor' -and $authorEv[4].UsersWithRole -eq 'Not read' -and $authorEv[19].Environment -eq 'e4') "author role finding reports the highest counts per role and the rows for each environment (got '$(if ($authorFinding.Count -gt 0) { $authorFinding[0].Value } else { 'no finding' })'; rows $($authorEv.Count))"
Reset-DvState
$script:TokenCalls.Clear()
$script:DvLimiter = $null
$script:DvParallelism = 1
$global:DvMockResponse = $script:DvParitySeqMock
try { $authorRead = Get-DvAuthorRoleRead -Env $testEnvs['00000000-0000-0000-0000-000000000001'] -Context @{ AgentView = @() } } finally { $global:DvMockResponse = $null }
Assert-That ($null -ne $authorRead -and @($authorRead.Rows).Count -eq 5 -and [int]$authorRead.Read -eq 5 -and [int]$authorRead.Highest['System Administrator'] -eq 6 -and [int]$authorRead.Highest['Environment Maker'] -eq 7 -and [int]$authorRead.Highest['Bot Author (deprecated)'] -eq 5000 -and -not $authorRead.Highest.ContainsKey('Bot Contributor')) "Get-DvAuthorRoleRead returns the rows, read count and highest users per role for one environment (got '$($authorRead | ConvertTo-Json -Compress -Depth 4)')"
Reset-DvState
$script:DvParityAuthorRole = $false
$script:DvParityTeamRich = $false

# ---- 17. what the review of the branch found: settings, state changes, worker failures, tokens and process state
function Set-DvPreludeText {
    param([string]$Text)
    $path = Join-Path ([System.IO.Path]::GetTempPath()) ("ppcs-dv-prelude-{0}.ps1" -f [guid]::NewGuid().ToString('N'))
    Set-Content -LiteralPath $path -Value $Text -Encoding UTF8
    $script:DvPreludeFiles.Add($path)
    return $path
}

# 17a. Every parameter and script variable a collector can reach is passed to the workers or owned by them; a collector that reads a new one fails here until the workers get it.
$astTokens = $null
$astErrors = $null
$scriptAst = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$astTokens, [ref]$astErrors)
$paramNames = @($scriptAst.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
$funcAsts = @{}
foreach ($f in $scriptAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { if (-not $funcAsts.ContainsKey($f.Name)) { $funcAsts[$f.Name] = $f } }
$reach = New-Object System.Collections.Generic.HashSet[string]
$todo = New-Object System.Collections.Queue
foreach ($n in @($funcAsts.Keys | Where-Object { $_ -match '^Get-Dv.*Read$' })) { [void]$reach.Add($n); $todo.Enqueue($n) }
while ($todo.Count -gt 0) {
    $n = $todo.Dequeue()
    foreach ($c in $funcAsts[$n].FindAll({ param($x) $x -is [System.Management.Automation.Language.CommandAst] }, $true)) {
        $cn = $c.GetCommandName()
        if ($cn -and $funcAsts.ContainsKey($cn) -and $cn -ne 'Get-AccessTokenFor' -and $reach.Add($cn)) { $todo.Enqueue($cn) }
    }
}
$readParams = New-Object System.Collections.Generic.HashSet[string]
$readScript = New-Object System.Collections.Generic.HashSet[string]
$readAuth = New-Object System.Collections.Generic.HashSet[string]
foreach ($n in $reach) {
    foreach ($v in $funcAsts[$n].FindAll({ param($x) $x -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)) {
        $vp = $v.VariablePath
        if ($vp.IsScript) { [void]$readScript.Add(($vp.UserPath -replace '^script:', '')) }
        elseif ($vp.IsUnqualified -and ($paramNames -contains $vp.UserPath)) { [void]$readParams.Add($vp.UserPath) }
    }
    foreach ($m in $funcAsts[$n].FindAll({ param($x) $x -is [System.Management.Automation.Language.MemberExpressionAst] -and $x.Expression -is [System.Management.Automation.Language.VariableExpressionAst] -and $x.Expression.VariablePath.UserPath -eq 'script:Auth' }, $true)) { [void]$readAuth.Add([string]$m.Member.Value) }
}
$knownParams = @('MaxAgentComponentsPerEnvironment', 'MaxFlowDefinitionsPerEnvironment', 'PowerPlatformApiHost', 'BapApiHost', 'GraphHost')
$knownScript = @('AccessEnvRead', 'AccessLevelOf', 'AccessRows', 'AgentAccess', 'ApiLog', 'ApiTimeoutSeconds', 'Auth', 'CurrentStep', 'DeepAgentRows', 'DvLimiter', 'DvMemberFailures', 'DvTeamMembers', 'DvTeams', 'EnvFacts', 'GetPropPaths', 'Limitations', 'TeamReadCap', 'Ui')
Assert-That ($reach.Count -gt 50 -and $readScript.Count -gt 10) "the reach of the collectors is found (functions $($reach.Count), script variables $($readScript.Count))"
$unknownParams = @($readParams | Where-Object { $knownParams -notcontains $_ })
Assert-That ($unknownParams.Count -eq 0) "a collector reads a parameter the workers do not receive: $($unknownParams -join ', ') (pass it in Get-DvWorkerSetting and set it in the worker)"
$unknownScript = @($readScript | Where-Object { $knownScript -notcontains $_ })
Assert-That ($unknownScript.Count -eq 0) "a collector reads a script variable the workers do not own or receive: $($unknownScript -join ', ') (pass it in Get-DvWorkerSetting and set it in the worker)"
$unknownAuth = @($readAuth | Where-Object { $_ -ne 'Secrets' })
Assert-That ($unknownAuth.Count -eq 0) "a collector reads a sign-in member the workers do not receive: $($unknownAuth -join ', ')"

# 17b. Later steps change the team snapshot and the failure count an earlier step made; the worker changes its own copy, so its record carries the final ones back.
Reset-DvState
$script:DvParallelism = 4
$olderSnap = [pscustomobject]@{ EnvId = 'id-1'; Read = $true; CountsRead = $false }
$script:DvTeams['id-1'] = $olderSnap
$script:DvMemberFailures['id-1'] = 1
$script:DvWorkerRunner = { param($Targets, $Collector, $Limiter, $Tokens, $Context)
    @{ 'id-1' = @{ EnvId = 'id-1'; Payload = [pscustomobject]@{ Tag = 'e1' }; Error = $null; ApiLog = @(); Limitations = @(); AccessRows = @(); AccessEnvRead = @{}; AgentAccess = @{}; DvTeams = @{ 'id-1' = [pscustomobject]@{ EnvId = 'id-1'; Read = $true; CountsRead = $true } }; DvTeamMembers = @{}; DvMemberFailures = @{ 'id-1' = 2 }; EnvFacts = @{} } } }
$batch = Start-DvBatch -Targets @($e1) -Collector 'Get-DvProbeRead' -Context @{}
$null = Receive-DvResult $batch $e1
Stop-DvBatch $batch
$script:DvWorkerRunner = $null
Assert-That ($script:DvTeams['id-1'].CountsRead -eq $true) "a team snapshot that a later step changed replaces the older one (CountsRead is '$($script:DvTeams['id-1'].CountsRead)')"
Assert-That ($script:DvMemberFailures['id-1'] -eq 2) "a failure count that a later step changed replaces the older one (got '$($script:DvMemberFailures['id-1'])')"

$script:DvParityTeamRich = $true
$multi = Test-DvParity -Action { Test-Dataverse -EnvMap $testEnvs; Test-DataverseAccess -EnvMap $testEnvs; Test-DataverseTeam -EnvMap $testEnvs }
$script:DvParityTeamRich = $false
function Get-FirstDifference {
    param([string]$A, [string]$B)
    $n = [Math]::Min($A.Length, $B.Length)
    $i = 0
    while ($i -lt $n -and $A[$i] -ceq $B[$i]) { $i++ }
    $from = [Math]::Max(0, $i - 80)
    return "at $i of $($A.Length)/$($B.Length): '$($A.Substring($from, [Math]::Min(220, $A.Length - $from)))' versus '$($B.Substring($from, [Math]::Min(220, $B.Length - $from)))'"
}
Assert-That ($null -eq $multi.Inline.Err -and $null -eq $multi.Parallel.Err) "three Dataverse steps in a row complete in both modes (inline '$($multi.Inline.Err)', pool '$($multi.Parallel.Err)')"
Assert-That ($multi.Inline.Signature -ceq $multi.Parallel.Signature) "three Dataverse steps in a row leave the same findings and state sequentially and in the pool (first difference $(Get-FirstDifference $multi.Inline.Signature $multi.Parallel.Signature); teams inline: $($multi.Inline.Teams); pool: $($multi.Parallel.Teams))"
Assert-That ($multi.Inline.ApiLog -ceq $multi.Parallel.ApiLog -and $multi.Inline.ApiCount -gt 0) "three Dataverse steps in a row make the same calls in both modes (inline $($multi.Inline.ApiCount), pool $($multi.Parallel.ApiCount); first difference $(Get-FirstDifference $multi.Inline.ApiLog $multi.Parallel.ApiLog))"

# 17c. The caps, the timeout, the hosts and the secrets of the run reach the workers.
$savedSettings = @{ Agent = $MaxAgentComponentsPerEnvironment; Flow = $MaxFlowDefinitionsPerEnvironment; Team = $script:TeamReadCap; Timeout = $script:ApiTimeoutSeconds; Secrets = $script:Auth.Secrets; Pp = $PowerPlatformApiHost; Bap = $BapApiHost; Graph = $GraphHost }
$MaxAgentComponentsPerEnvironment = 13; $MaxFlowDefinitionsPerEnvironment = 11; $script:TeamReadCap = 7; $script:ApiTimeoutSeconds = 17
$script:Auth.Secrets = @('secret-value-1'); $PowerPlatformApiHost = 'api.powerplatform.us'; $BapApiHost = 'api.bap.appsplatform.us'; $GraphHost = 'graph.microsoft.us'
$script:DvWorkerPrelude = Set-DvPreludeText @'
function Get-DvSettingsProbeRead {
    param($Env, $Context)
    return [pscustomobject]@{ Agent = $MaxAgentComponentsPerEnvironment; Flow = $MaxFlowDefinitionsPerEnvironment; Team = $script:TeamReadCap; Timeout = $script:ApiTimeoutSeconds; Secrets = (@($script:Auth.Secrets) -join ','); Hosts = "$PowerPlatformApiHost|$BapApiHost|$GraphHost" }
}
'@
Reset-DvState
$script:DvParallelism = 2
$settingsBatch = $null
$seen = $null
try {
    $settingsBatch = Start-DvBatch -Targets @($p1, $p2) -Collector 'Get-DvSettingsProbeRead' -Context @{ AgentView = @() }
    $seen = Receive-DvResult $settingsBatch $p1
}
finally {
    Stop-DvBatch $settingsBatch
    $MaxAgentComponentsPerEnvironment = $savedSettings.Agent; $MaxFlowDefinitionsPerEnvironment = $savedSettings.Flow; $script:TeamReadCap = $savedSettings.Team; $script:ApiTimeoutSeconds = $savedSettings.Timeout
    $script:Auth.Secrets = $savedSettings.Secrets; $PowerPlatformApiHost = $savedSettings.Pp; $BapApiHost = $savedSettings.Bap; $GraphHost = $savedSettings.Graph
}
Assert-That ($null -ne $seen -and $seen.Agent -eq 13 -and $seen.Flow -eq 11) "a worker reads with the agent component and flow definition caps of the run (saw agent '$($seen.Agent)', flow '$($seen.Flow)')"
Assert-That ($null -ne $seen -and $seen.Team -eq 7) "a worker reads with the team cap of the run (saw '$($seen.Team)')"
Assert-That ($null -ne $seen -and $seen.Timeout -eq 17) "a worker uses the request timeout of the run (saw '$($seen.Timeout)')"
Assert-That ($null -ne $seen -and $seen.Secrets -ceq 'secret-value-1') "a worker removes the secrets of the run from error text (saw '$($seen.Secrets)')"
Assert-That ($null -ne $seen -and $seen.Hosts -ceq 'api.powerplatform.us|api.bap.appsplatform.us|graph.microsoft.us') "a worker knows the hosts of the run (saw '$($seen.Hosts)')"

# 17d. Starting workers leaves PPCS_DOTSOURCE as it was: a second run in the same session must not skip its review.
$savedDot = $env:PPCS_DOTSOURCE
Remove-Item Env:PPCS_DOTSOURCE -ErrorAction SilentlyContinue
$script:DvWorkerPrelude = Set-DvWorkerMock
$script:DvParallelism = 2
Reset-DvState
$dotBatch = $null
$dotTag = $null
$dotAfter = $null
try {
    $dotBatch = Start-DvBatch -Targets @($p1, $p2) -Collector 'Get-DvProbeRead' -Context @{ AgentView = @() }
    $dotTag = (Receive-DvResult $dotBatch $p1).Tag
    $dotAfter = $env:PPCS_DOTSOURCE
}
finally {
    Stop-DvBatch $dotBatch
    if ($null -ne $savedDot) { $env:PPCS_DOTSOURCE = $savedDot }
}
Assert-That ($dotTag -eq 'e1') "workers load the script and read without PPCS_DOTSOURCE set in the process (got '$dotTag')"
Assert-That ([string]::IsNullOrEmpty($dotAfter)) "starting workers does not set PPCS_DOTSOURCE in the process (it is '$dotAfter')"

# 17e. A worker that cannot start leaves no one waiting: the caller gets an error that names the environment and the cause.
$script:DvWorkerPrelude = Set-DvPreludeText "throw 'prelude boom'"
$script:DvParallelism = 2
Reset-DvState
$deadBatch = Start-DvBatch -Targets @($p1, $p2) -Collector 'Get-DvProbeRead' -Context @{ AgentView = @() }
$watchdog = [powershell]::Create()
[void]$watchdog.AddScript({ param($stopFlag) Start-Sleep -Seconds 12; $stopFlag.Value = $true }).AddArgument($deadBatch.Stop)
$null = $watchdog.BeginInvoke()
$deadWatch = [Diagnostics.Stopwatch]::StartNew()
$deadErr = $null
try { $null = Receive-DvResult $deadBatch $p1 } catch { $deadErr = $_ }
$deadWatch.Stop()
$watchdog.Stop()
$watchdog.Dispose()
Stop-DvBatch $deadBatch
Assert-That ($deadWatch.Elapsed.TotalSeconds -lt 8) "Receive-DvResult does not wait for a worker that failed to start (waited $([Math]::Round($deadWatch.Elapsed.TotalSeconds, 1)) s)"
Assert-That ($null -ne $deadErr -and $deadErr.Exception.Message -match "Environment 'e1' did not produce a result" -and $deadErr.Exception.Message -match 'prelude boom') "the error names the environment and why the workers ended (got '$(if ($deadErr) { $deadErr.Exception.Message } else { 'no error' })')"

# 17f. The token snapshot is asked again while the main thread waits, so a batch that outlasts a token keeps a valid one.
Assert-That ($null -ne (Get-Command Sync-DvTokenSnapshot -ErrorAction SilentlyContinue)) "Sync-DvTokenSnapshot exists"
if (Get-Command Sync-DvTokenSnapshot -ErrorAction SilentlyContinue) {
    $script:DvTokenRefreshSeconds = 0
    $script:TokenCalls.Clear()
    $script:TokenByHost = @{ 'a.crm.dynamics.com' = 'tok-new' }
    $tokBatch = @{ Tokens = [hashtable]::Synchronized(@{ 'a.crm.dynamics.com' = 'tok-old'; 'z.crm.dynamics.com' = $null }); TokensCheckedAt = [DateTime]::UtcNow.AddMinutes(-1) }
    Sync-DvTokenSnapshot $tokBatch
    Assert-That ($tokBatch.Tokens['a.crm.dynamics.com'] -eq 'tok-new') "a renewed token replaces the one in the snapshot (got '$($tokBatch.Tokens['a.crm.dynamics.com'])')"
    Assert-That (($script:TokenCalls -join ',') -eq 'https://a.crm.dynamics.com') "only a host that has a token is asked again (asked for '$($script:TokenCalls -join ',')')"
    $script:DvTokenRefreshSeconds = 30
    $script:TokenCalls.Clear()
    Sync-DvTokenSnapshot $tokBatch
    Assert-That ($script:TokenCalls.Count -eq 0) "the snapshot is refreshed at most once in the refresh interval (asked $($script:TokenCalls.Count) times)"

    $script:DvTokenRefreshSeconds = 0.3
    $script:TokenByHost = @{ 'a.crm.dynamics.com' = 'tok-1' }
    $script:DvWorkerPrelude = Set-DvPreludeText @'
function Get-DvTokenProbeRead {
    param($Env, $Context)
    Start-Sleep -Milliseconds 2500
    return [pscustomobject]@{ Tag = $Env.Name; TokenSeen = (Get-AccessTokenFor $Env.Url) }
}
'@
    $script:DvParallelism = 2
    Reset-DvState
    $tokPool = $null
    $tokSeen = $null
    try {
        $tokPool = Start-DvBatch -Targets @($p1) -Collector 'Get-DvTokenProbeRead' -Context @{ AgentView = @() }
        $script:TokenByHost['a.crm.dynamics.com'] = 'tok-2'
        $tokSeen = (Receive-DvResult $tokPool $p1).TokenSeen
    }
    finally { Stop-DvBatch $tokPool }
    Assert-That ($tokSeen -eq 'tok-2') "a worker that is still reading when a token is renewed uses the new token (saw '$tokSeen')"
    $script:DvTokenRefreshSeconds = 30
}

# 17h. A worker's copy of the state earlier steps built must be a private one. Copies that several workers make at once from the same objects lose members (PowerShell builds
# the member list of an object on first use, which is not safe across threads), so the main thread makes one copy per environment and hands it to the worker that reads it.
$script:DvPreludeSeed = Set-DvPreludeText @'
function Get-DvSeedProbeRead {
    param($Env, $Context)
    $key = ([string]$Env.Id).ToLower()
    $snap = $script:DvTeams[$key]
    $rows = @($snap.Teams)
    return [pscustomobject]@{ Tag = $Env.Name; Snap = $snap; Teams = $rows.Count; Members = @($rows[0].PSObject.Properties).Count; Props = @($snap.PSObject.Properties).Count; Facts = @($script:EnvFacts[$key].Keys).Count; ForeignKeys = @($script:DvTeams.Keys | Where-Object { $_ -ne $key }).Count }
}
'@
$seedTargets = @(foreach ($n in 1..16) { [pscustomobject]@{ Id = "seed-$n"; Name = "s$n"; Url = "https://s$n.crm.dynamics.com"; Type = 'Production' } })
$seedBad = New-Object System.Collections.Generic.List[string]
$seedShared = 0
$seedForeign = 0
foreach ($round in 1..3) {
    Reset-DvState
    $script:DvParallelism = 8
    $script:DvWorkerPrelude = $script:DvPreludeSeed
    $mainSnaps = @{}
    foreach ($t in $seedTargets) {
        $teamList = New-Object System.Collections.ArrayList
        foreach ($i in 1..25) { [void]$teamList.Add([pscustomobject]@{ Id = "$($t.Id)-t$i"; Name = "Team $i"; Type = 0; TypeLabel = 'Owner'; MembershipType = 0; Includes = 'Members'; IsDefault = $false; Roles = @('System Administrator'); MemberCount = $i; MemberCountCapped = $false }) }
        $mainSnaps[$t.Id] = [pscustomobject]@{ EnvId = $t.Id; Read = $true; PrivRead = $true; HasMembershipType = $true; Teams = @($teamList); TeamsCapped = $false; CountsRead = $true; GuestState = 'Read'; GuestTeams = @{}; Problems = @() }
        $script:DvTeams[$t.Id] = $mainSnaps[$t.Id]
        Add-EnvFact $t.Id 'DvAccess' $true
    }
    $seedBatch = $null
    try {
        $seedBatch = Start-DvBatch -Targets $seedTargets -Collector 'Get-DvSeedProbeRead' -Context @{ AgentView = @() }
        foreach ($t in $seedTargets) {
            $r = Receive-DvResult $seedBatch $t
            if ($r.Teams -ne 25 -or $r.Members -ne 10 -or $r.Props -ne 10 -or $r.Facts -ne 1) { $seedBad.Add("round $round $($t.Name): teams $($r.Teams), team properties $($r.Members), snapshot properties $($r.Props), facts $($r.Facts)") }
            $seedForeign += [int]$r.ForeignKeys
            if ([object]::ReferenceEquals($r.Snap, $mainSnaps[$t.Id])) { $seedShared++ }
        }
    }
    finally { Stop-DvBatch $seedBatch }
}
Assert-That ($seedBad.Count -eq 0) "every worker reads a complete copy of its own environment's snapshot ($($seedBad.Count) of 48 were not: $(@($seedBad | Select-Object -First 3) -join ' | '))"
Assert-That ($seedShared -eq 0) "a worker changes a copy of the snapshot, never the object the main runspace holds ($seedShared of 48 were shared)"
Assert-That ($seedForeign -eq 0) "a worker is seeded with the entries of its own environment only, not a copy of every environment's ($seedForeign entries of other environments seen)"

# 17g. A call that fails returns its limiter slot whatever the status.
foreach ($failStatus in 404, 500) {
    $slotLimiter = New-DvLimiter -MaxConcurrent 1
    $script:DvLimiter = $slotLimiter
    $global:DvMockResponse = [pscustomobject]@{ StatusCode = $failStatus; Content = ''; Headers = $null }
    $slotResult = $null
    try { $slotResult = Invoke-Api -Name probe -Uri 'https://org.crm.dynamics.com/api/data/v9.2/roles' -Resource 'https://org.crm.dynamics.com' -NoServerRetry }
    finally { $script:DvLimiter = $null; $global:DvMockResponse = $null }
    Assert-That ($null -ne $slotResult -and $slotResult.Ok -eq $false -and $slotResult.Status -eq $failStatus -and $slotLimiter.InFlight -eq 0) "a call that fails with HTTP $failStatus returns its slot (status '$($slotResult.Status)', in flight $($slotLimiter.InFlight))"
}
Reset-DvState
$script:DvParallelism = 1
$script:DvWorkerPrelude = $null
$script:DvWorkerRunner = $null

foreach ($p in $script:DvPreludeFiles) { Remove-Item -LiteralPath $p -ErrorAction SilentlyContinue }
$script:DvWorkerRunner = $null
$script:DvWorkerPrelude = $null
$script:DvParallelism = 1
$script:TokenByHost = @{}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks parallel Dataverse checks failed."
}
# The child processes above leave their exit code in $LASTEXITCODE. A CI step runs this file inside a wrapper that exits with that variable when it is set, which would fail a passing test.
$global:LASTEXITCODE = 0
Write-Output "PASS: $checks parallel Dataverse checks."

