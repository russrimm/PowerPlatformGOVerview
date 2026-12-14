<#
.SYNOPSIS
    Checks that the per-environment checks cover every environment by default, and that a scan limit that still applies cannot be missed.
.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every HTTP call with a made-up answer for a tenant of 60 environments and runs the real
    steps and the real Invoke-Api. It checks that:
      1. the four environment limits (-MaxDataverseEnvironments, -MaxEnvironmentSettingsCalls, -MaxEntitlementEnvironments, -MaxAppSharingEnvironments) default to 0,
         which means no limit, the limits that work per environment or per flow keep their values, and a negative value is refused;
      2. by default all 60 environments are scanned in the Default, Production, Sandbox, then other order, the console says up front that many environments will be
         scanned, the progress lines count 60, and a 403, a 5xx and a timeout on three environments are recorded for those environments only: every other environment is
         still scanned, no step stops, and an environment that could not be opened is not asked again by the later steps;
      3. a limit that bites (10 Dataverse environments, 25 settings calls, 7 app sharing environments) scans the Default, Production and Sandbox environments first, says so on
         the console at the start and the end, in the limitation, on every finding of the step ("Showing 10 of 60 environments"), under Getting more coverage with the one
         parameter to change, and a limit that does not bite (0, or larger than the tenant) says nothing, so a small tenant looks exactly as before;
      4. the HTML report (summary notice, appendix table, finding and evidence note), the Word report and the PowerPoint deck carry the notice, encoded, with and without
         -Redact, and run-summary.json records the coverage of every step;
      5. a capped scan changes no exit code (it is a coverage gap, not a gap in the tenant) and the gate says so on the console;
      6. the drift report says when coverage changed between two runs, also for an earlier run summary that has no coverage block, and does not break without one.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them. Without it the files are written to a temporary folder and deleted.
.EXAMPLE
    .\tools\Test-EnvironmentCoverage.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
$hostExe = (Get-Process -Id $PID).Path

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath -SkipDrift -Format 'Html', 'Docx', 'Pptx' 3>$null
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

# ---- 1. the defaults, before anything is changed
Assert-That ($MaxDataverseEnvironments -eq 0 -and $MaxEnvironmentSettingsCalls -eq 0 -and $MaxEntitlementEnvironments -eq 0 -and $MaxAppSharingEnvironments -eq 0) "The four environment limits should default to 0 (no limit); got $MaxDataverseEnvironments, $MaxEnvironmentSettingsCalls, $MaxEntitlementEnvironments, $MaxAppSharingEnvironments."
Assert-That ($MaxAgentComponentsPerEnvironment -eq 2000 -and $MaxFlowDefinitionsPerEnvironment -eq 300 -and $MaxTeamsPerEnvironment -eq 500 -and $FlowRunSampleLimit -eq 100 -and $EvidenceRowLimit -eq 500) 'The limits that work per environment or per flow should keep their defaults.'
$quoted = $ScriptPath.Replace("'", "''")
$ErrorActionPreference = 'Continue'
$neg = & $hostExe -NoProfile -Command "`$env:PPCS_DOTSOURCE = '1'; . '$quoted' -MaxDataverseEnvironments -1 3>`$null" 2>&1 | Out-String
$ErrorActionPreference = 'Stop'
Assert-That ($neg -match 'MaxDataverseEnvironments') "A negative -MaxDataverseEnvironments should be refused (got: $neg)."

# ---- the code that closes a step and the main flow, found in the syntax tree
$tokens = $null; $parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$tokens, [ref]$parseErrors)
$invokeStep = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Step' }, $true))
Assert-That ($invokeStep.Count -eq 1 -and $invokeStep[0].Extent.Text -match 'Clear-StepCoverage' -and $invokeStep[0].Extent.Text -match 'Write-StepCoverageEnd') 'Invoke-Step should clear the coverage of the step and print its closing line.'
$review = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-Review' }, $true))
Assert-That ($review.Count -eq 1 -and $review[0].Extent.Text -match "Write-CoverageEnd 'dataverse' -Announce") 'The main flow should close the Dataverse checks with one line after the last of them.'

# ---- the mock tenant: 60 environments, one Default, 10 Production, 20 Sandbox, 29 Developer
if (-not ('CoverageFailException' -as [type])) {
    Add-Type -TypeDefinition @'
public class CoverageFailException : System.Exception {
    public object Response;
    public CoverageFailException(string message, object response) : base(message) { Response = response; }
}
'@
}
function Get-TestEnvironmentType { param([int]$N) if ($N -eq 1) { 'Default' } elseif ($N -le 11) { 'Production' } elseif ($N -le 31) { 'Sandbox' } else { 'Developer' } }
function New-TestEnvironment {
    param([int]$N)
    $type = Get-TestEnvironmentType $N
    $name = switch ($type) { 'Default' { 'Z Default' } 'Production' { 'P Prod {0:D2}' -f $N } 'Sandbox' { 'S Sandbox {0:D2}' -f $N } default { 'A Dev {0:D2}' -f $N } }
    [pscustomobject]@{
        Id = ('00000000-0000-0000-0000-{0:D12}' -f $N); Name = $name; Type = $type; CreatedById = ''; CreatedAt = '2025-01-01'; Url = "https://org$N.crm.dynamics.com"
        DataverseId = "dv-$N"; SecurityGroupId = ''; GroupId = ''; Group = ''; IsManaged = $true; Apps = 1; Flows = 1; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates'
    }
}
function New-TestTenant {
    param([int]$Count)
    $map = @{}
    foreach ($n in 1..$Count) { $e = New-TestEnvironment $n; $map[$e.Id] = $e }
    return $map
}

$script:Behavior = @{}
$script:HostCalls = @{}
$script:SettingsHosts = New-Object System.Collections.ArrayList
$script:AppCalls = 0
$script:GuestFlood = $false
$script:GuestCalls = 0
$script:Slept = 0
function Get-AccessTokenFor { param([string]$Resource) 'tok-SECRET-0123456789' }
function Start-Sleep { param([int]$Seconds, [int]$Milliseconds) $script:Slept += $Seconds }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    $m = [regex]::Match($Uri, '^https://org(\d+)\.crm\.dynamics\.com')
    if ($m.Success) {
        $n = [int]$m.Groups[1].Value
        $script:HostCalls[$n] = 1 + [int]$script:HostCalls[$n]
        $how = [string]$script:Behavior[$n]
        if ($how -eq 'timeout') {
            $er = New-Object System.Management.Automation.ErrorRecord((New-Object System.Net.WebException('The operation has timed out.', [System.Net.WebExceptionStatus]::Timeout)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::OperationTimeout, $null)
            $PSCmdlet.ThrowTerminatingError($er)
        }
        if ($how -eq '403' -or $how -eq '500') {
            $resp = [pscustomobject]@{ StatusCode = [int]$how; Headers = $null }
            $er = New-Object System.Management.Automation.ErrorRecord((New-Object CoverageFailException("Response status code does not indicate success: $how.", $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
            $PSCmdlet.ThrowTerminatingError($er)
        }
        if ($script:GuestFlood -and $n -eq 2 -and $Uri -match 'systemusers\?.*(EXT|skiptoken)') {
            $kind = if ($Uri -match 'select=fullname|who=users') { 'users' } else { 'teams' }
            if ($kind -eq 'users') { $script:GuestCalls++ }
            $page = if ($Uri -match 'skiptoken=2') { 2 } else { 1 }
            $rows = @(1..100 | ForEach-Object { @{ fullname = "Guest $page-$_"; domainname = "guest$page-$_#EXT#@example.net" } })
            $next = "https://org2.crm.dynamics.com/api/data/v9.2/systemusers?`$skiptoken=$($page + 1)&who=$kind"
            return [pscustomobject]@{ StatusCode = 200; Content = (@{ value = $rows; '@odata.nextLink' = $next } | ConvertTo-Json -Depth 5 -Compress) }
        }
        if ($Uri -match '/organizations\?') {
            $audit = if ($n % 3 -ne 0) { 'true' } else { 'false' }
            return [pscustomobject]@{ StatusCode = 200; Content = "{`"value`":[{`"name`":`"org$n`",`"isauditenabled`":$audit,`"isuseraccessauditenabled`":true,`"isreadauditenabled`":false,`"auditretentionperiodv2`":-1}]}" }
        }
        return [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
    }
    $s = [regex]::Match($Uri, 'environmentmanagement/environments/([^/]+)/settings')
    if ($s.Success) {
        [void]$script:SettingsHosts.Add([int]$s.Groups[1].Value.Substring(24))
        return [pscustomobject]@{ StatusCode = 200; Content = '{"objectResult":[{"copilotStudio_ConversationAuditLoggingEnabled":true}]}' }
    }
    if ($Uri -match '/powerapps/environments/') { $script:AppCalls++ }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

function Reset-State {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Usage.Clear(); $script:Kpi.Clear(); $script:EnvFacts = @{}; $script:EnvMap = @{}
    $script:DvLimitNoted = $false; $script:DvNoUrlNoted = $false; $script:DvTeams = @{}; $script:DvTeamMembers = @{}; $script:DvMemberFailures = @{}
    $script:CoverageRecords.Clear(); Clear-StepCoverage; $script:CoverageGaps = @(); $script:AgentView = @(); $script:DeepAgentRows = @(); $script:AgentAccess = @{}
    $script:OwnerNames.Clear(); $script:OwnerUpns.Clear(); $script:OwnerLookupFailed = $false; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @()
    $script:Behavior = @{}; $script:HostCalls = @{}; $script:SettingsHosts.Clear(); $script:AppCalls = 0; $script:Slept = 0
    $script:Redaction.Active = $false
    $script:MaxDataverseEnvironments = 0; $script:MaxEnvironmentSettingsCalls = 0; $script:MaxEntitlementEnvironments = 0; $script:MaxAppSharingEnvironments = 0
}
function Add-AreaFindings {
    # The Start here and Scorecard sections link to the findings of each area, so every area needs one.
    foreach ($t in 1, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.9" -Title "Area $t check" -Status Pass }
}

# The same steps as the main flow, in the same order, each wrapped like Invoke-Step (checked against the syntax tree above).
function Invoke-TestStep {
    param([string]$Label, [string]$FailId, [scriptblock]$Action)
    $script:StepConfidence = 'Configuration'
    Clear-StepCoverage
    try { & $Action }
    catch { Add-Finding -Id $FailId -Title "Check failed: $Label" -Status Unavailable -Detail $_.Exception.Message -Source 'script' }
    Write-StepCoverageEnd
    Clear-StepCoverage
    $script:StepConfidence = 'Configuration'
}
function Invoke-AllSteps {
    param($EnvMap)
    Invoke-TestStep 'Environment settings' '14.1' { Test-EnvironmentSettings -EnvMap $EnvMap }
    Invoke-TestStep 'Managed Environment settings' '7.1' { Test-ManagedEnvironmentConfiguration -EnvMap $EnvMap }
    Invoke-TestStep 'Copilot credit controls' '15.2' { Test-CreditControls -EnvMap $EnvMap }
    Invoke-TestStep 'Dataverse (per environment)' '6.4' { Test-Dataverse -EnvMap $EnvMap }
    Invoke-TestStep 'Dataverse environment security settings' '6.6' { Test-DataverseEnvironmentSecurity -EnvMap $EnvMap }
    Invoke-TestStep 'Dataverse access review' '3.3' { Test-DataverseAccess -EnvMap $EnvMap }
    Invoke-TestStep 'Dataverse teams and team membership' '6.2' { Test-DataverseTeam -EnvMap $EnvMap }
    Invoke-TestStep 'Dataverse business units and column security' '6.3' { Test-DataverseStructure -EnvMap $EnvMap }
    Invoke-TestStep 'agent author roles (Dataverse)' '9.8' { Test-DataverseAuthorRole -EnvMap $EnvMap }
    Invoke-TestStep 'application users (Dataverse)' '5.4' { Test-DataverseApplicationUser -EnvMap $EnvMap }
    Invoke-TestStep 'service endpoints, environment variables and publishers (Dataverse)' '8.6' { Test-DataverseIntegration -EnvMap $EnvMap }
    Invoke-TestStep 'agent topics, knowledge and triggers (Dataverse)' '9.7' { Test-DeepAgents -EnvMap $EnvMap -AgentView @() }
    Invoke-TestStep 'flow definitions (Dataverse)' '8.2' { Test-DeepFlows -EnvMap $EnvMap }
    Invoke-TestStep 'agent access control and sign-in (Dataverse)' '9.1' { Test-AgentAccessControl -EnvMap $EnvMap -AgentView @() }
    Write-CoverageEnd 'dataverse' -Announce
}
function Get-OneFinding {
    param([string]$Id, [string]$Title = '')
    @($script:Findings | Where-Object { $_.Id -eq $Id -and (-not $Title -or $_.Title -eq $Title) })[0]
}

# ---- 2. by default every environment is scanned, in order, and three failing environments do not stop anything
Reset-State
$tenant = New-TestTenant 60
$script:EnvMap = $tenant
$targets = @(Get-DataverseTargets $tenant)
$expectedOrder = @('Default') + @(1..10 | ForEach-Object { 'Production' }) + @(1..20 | ForEach-Object { 'Sandbox' }) + @(1..29 | ForEach-Object { 'Developer' })
Assert-That ($targets.Count -eq 60) "By default all 60 environments should be targets (got $($targets.Count))."
Assert-That ((@($targets | ForEach-Object { $_.Type }) -join ',') -ceq ($expectedOrder -join ',')) 'The Default environment should come first, then Production, Sandbox and the rest, even when other names sort earlier.'
Assert-That ($targets[1].Name -ceq 'P Prod 02' -and $targets[11].Name -ceq 'S Sandbox 12') 'Each group should be in name order.'
Assert-That ($script:Limitations.Count -eq 0 -and $script:StepConfidence -eq 'Configuration') 'Scanning everything should add no limitation and leave the confidence alone.'
$dvRecord = @($script:CoverageRecords | Where-Object { $_.Key -eq 'dataverse' })[0]
Assert-That ($dvRecord -and $dvRecord.Scanned -eq 60 -and $dvRecord.Total -eq 60 -and $dvRecord.Cap -eq 0 -and -not $dvRecord.Truncated -and $dvRecord.Parameter -ceq 'MaxDataverseEnvironments') 'The coverage record should say 60 of 60, no cap.'

Reset-State
$tenant = New-TestTenant 60
$script:EnvMap = $tenant
$script:ProgressSeconds = 0
$script:Behavior[7] = '403'; $script:Behavior[9] = 'timeout'; $script:Behavior[11] = '500'
$lines = @()
$err = $null
try { $lines = Get-InfoLine { Invoke-AllSteps $tenant } } catch { $err = $_.Exception.Message }
Assert-That ($null -eq $err) "Running every step against 60 environments should not throw: $err"
Assert-That (@($script:Findings | Where-Object { $_.Title -like 'Check failed*' }).Count -eq 0) "No step should stop because three environments fail (got: $(@($script:Findings | Where-Object { $_.Title -like 'Check failed*' } | ForEach-Object { $_.Id + ' ' + $_.Detail }) -join ' | '))."
$up = @($lines | Where-Object { $_ -like '  Dataverse checks will scan all*' })
Assert-That ($up.Count -eq 1 -and $up[0] -ceq '  Dataverse checks will scan all 60 environments, one at a time: about 2,230 calls in all, about 9 to 19 minutes if a call takes 0.25 to 0.5 s. To limit it, run with -MaxDataverseEnvironments <n>.') "The console should say up front, with the README's estimate, that all 60 environments will be scanned, once (got: $($up -join ' | '))."
Assert-That (@($lines | Where-Object { $_ -ceq '  Dataverse checks covered all 60 environments.' }).Count -eq 1) 'The console should close the Dataverse checks with one line.'
$refusedLine = @($lines | Where-Object { $_ -like '  Dataverse checks read 57 of 60 environments; 3 refused or did not answer (*), so those environments are not covered.' })
Assert-That ($refusedLine.Count -eq 1 -and $refusedLine[0] -like '*HTTP 403 x1*' -and $refusedLine[0] -like '*HTTP 500 x1*' -and $refusedLine[0] -like '*no response x1*') "The closing lines should count the environments that refused, not only the cap, by status and never by name (got: $($refusedLine -join ' | '))."
Assert-That (@($lines | Where-Object { $_ -match 'will cover|Showing|-MaxDataverseEnvironments 0' }).Count -eq 0) 'Nothing about a limit should be printed when there is none.'
$prog = @($lines | Where-Object { $_ -like '  Dataverse (per environment): *' })
Assert-That ($prog.Count -eq 59 -and $prog[0] -like '  Dataverse (per environment): 1 of 60 environments done, *' -and $prog[58] -like '  Dataverse (per environment): 59 of 60 environments done, *') "The progress lines should count 60 environments (got $($prog.Count): first '$($prog[0])', last '$($prog[-1])')."
Assert-That (@($lines | Where-Object { $_ -match 'org\d+|crm\.dynamics|tok-SECRET|P Prod|S Sandbox|A Dev' }).Count -eq 0) 'No environment name, address or token should reach the console.'
$audit = Get-OneFinding '6.4' 'Dataverse auditing enabled'
Assert-That ($audit -and @($audit.Evidence).Count -eq 57 -and $audit.Value -like '*of 57 environments (60 environment(s) targeted; 3 not accessible)') "The audit finding should cover the 57 environments that answered and say that 3 did not (got '$($audit.Value)' with $(@($audit.Evidence).Count) rows)."
Assert-That (@($script:Limitations | Where-Object { $_.Area -eq 'Dataverse' -and $_.Text -ceq '3 of 60 targeted environments were not accessible to the signed-in user, so auditing, admin counts, transcripts and solutions are unknown for them.' }).Count -eq 1) 'The three environments should be recorded once, as a limitation.'
Assert-That (@($script:Findings | Where-Object { $_.Coverage }).Count -eq 0) 'No finding should carry a coverage note when everything was scanned.'
Assert-That ($script:HostCalls[7] -eq 2 -and $script:HostCalls[9] -eq 2) "An environment that answers 403 or times out should cost two calls in all, not two per step (403: $($script:HostCalls[7]), timeout: $($script:HostCalls[9]))."
Assert-That ($script:HostCalls[11] -eq 10) "An environment that answers 500 should cost the retries of two calls and no more (got $($script:HostCalls[11]))."
Assert-That ($script:HostCalls[30] -gt 20 -and $script:HostCalls[60] -gt 20 -and $script:HostCalls[2] -gt 20) 'Every other environment should be read by every step.'
Assert-That ((@(1..60 | Where-Object { $_ -notin 7, 9, 11 -and [int]$script:HostCalls[$_] -lt 20 })).Count -eq 0) 'No healthy environment should be skipped.'
Assert-That ($script:SettingsHosts.Count -eq 60 -and $script:SettingsHosts[0] -eq 1) "Settings should be read for all 60 environments, the Default environment first (got $($script:SettingsHosts.Count), first $($script:SettingsHosts[0]))."
$gaps = @(Get-CoverageGap)
Assert-That (@($gaps | Where-Object { $_.Kind -eq 'Scan limit' }).Count -eq 0) 'A scan with no limit should add nothing to Getting more coverage.'
$script:ProgressSeconds = 15

# ---- guest users are read two pages of 100 (Dataverse ignores $top when a page size is set, so $top=200 used to cut the list at 100 without a word)
Reset-State
$tenant3 = New-TestTenant 3
$script:EnvMap = $tenant3
$script:GuestFlood = $true; $script:GuestCalls = 0
Invoke-TestStep 'Dataverse access review' '3.3' { Test-DataverseAccess -EnvMap $tenant3 }
$guestFinding = Get-OneFinding '5.7'
Assert-That ($guestFinding -and @($guestFinding.Evidence).Count -eq 200 -and $guestFinding.Value -like '200 enabled guest user(s)*') "The guest list should hold two pages of 100 (got $(@($guestFinding.Evidence).Count))."
Assert-That ($script:GuestCalls -eq 2) "The guest list should be read in two calls, not one (got $($script:GuestCalls))."
Assert-That (@($script:Limitations | Where-Object { $_.Text -ceq 'The guest user list was cut at 200 users in 1 environment(s), so the guest count there is a lower bound.' }).Count -eq 1) 'A guest list that was cut should say so.'
$snap = [pscustomobject]@{ GuestState = 'NotRead'; GuestTeams = @{}; GuestsCapped = $false }
Add-DataverseGuestTeam -Env $tenant3[('00000000-0000-0000-0000-000000000002')] -Snapshot $snap
Assert-That ($snap.GuestState -eq 'Read' -and $snap.GuestsCapped -eq $true) 'The guest team memberships should be marked as cut when there are more guests than were read.'
$script:GuestFlood = $false

# ---- 3. a limit that bites
Reset-State
$tenant = New-TestTenant 60
$script:EnvMap = $tenant
$script:MaxDataverseEnvironments = 10
$script:MaxEnvironmentSettingsCalls = 25
$script:MaxEntitlementEnvironments = 20
$script:ProgressSeconds = 900
$lines = Get-InfoLine { Invoke-AllSteps $tenant }
$script:ProgressSeconds = 15
$dvTargets = @(Get-DataverseTargets $tenant)
Assert-That ($dvTargets.Count -eq 10 -and $dvTargets[0].Type -eq 'Default' -and @($dvTargets | Where-Object { $_.Type -eq 'Production' }).Count -eq 9 -and $dvTargets[9].Name -ceq 'P Prod 10') 'A cap of 10 should scan the Default environment, then Production environments in name order.'
Assert-That ((@(1..60 | Where-Object { [int]$script:HostCalls[$_] -gt 0 })).Count -eq 10 -and [int]$script:HostCalls[11] -eq 0 -and [int]$script:HostCalls[1] -gt 20) 'Only the 10 chosen environments should be called.'
$start = '  Dataverse checks will cover 10 of 60 environments (-MaxDataverseEnvironments 10). Default, production and sandbox environments come first. To scan all of them, run with -MaxDataverseEnvironments 0.'
$end = '  Dataverse checks covered 10 of 60 environments (-MaxDataverseEnvironments 10). To scan all of them, run with -MaxDataverseEnvironments 0.'
Assert-That (@($lines | Where-Object { $_ -ceq $start }).Count -eq 1) "The console should say at the start that 10 of 60 environments will be covered, once (got: $(@($lines | Where-Object { $_ -like '  Dataverse checks*' }) -join ' | '))."
Assert-That (@($lines | Where-Object { $_ -ceq $end }).Count -eq 1) 'The console should say at the end that 10 of 60 environments were covered, with the parameter and value to use.'
Assert-That (@($lines | Where-Object { $_ -ceq '  Environment settings will cover 25 of 60 environments (-MaxEnvironmentSettingsCalls 25). Default, production and sandbox environments come first. To scan all of them, run with -MaxEnvironmentSettingsCalls 0.' }).Count -eq 1 -and @($lines | Where-Object { $_ -ceq '  Environment settings covered 25 of 60 environments (-MaxEnvironmentSettingsCalls 25). To scan all of them, run with -MaxEnvironmentSettingsCalls 0.' }).Count -eq 1) 'The settings step should say the same at its start and end.'
Assert-That ($script:SettingsHosts.Count -eq 25 -and $script:SettingsHosts[0] -eq 1 -and $script:SettingsHosts[1] -eq 2) "A settings cap of 25 should read 25 environments, the Default environment first (got $($script:SettingsHosts.Count))."
Assert-That (@($script:Limitations | Where-Object { $_.Text -ceq 'Dataverse checks ran on 10 of 60 environments that have a Dataverse URL (-MaxDataverseEnvironments 10). Default, production and sandbox environments are scanned first. To scan all of them, run with -MaxDataverseEnvironments 0.' }).Count -eq 1) 'The Dataverse limitation should say what ran and what to change, once.'
Assert-That (@($script:Limitations | Where-Object { $_.Text -ceq 'Settings were read for 25 of 60 Dataverse environments (-MaxEnvironmentSettingsCalls 25). To read all of them, run with -MaxEnvironmentSettingsCalls 0.' }).Count -eq 1) 'The settings limitation should say what ran and what to change.'
Assert-That (@($script:Limitations | Where-Object { $_.Text -ceq 'Managed Environment settings were read for 25 of 60 managed environments (-MaxEnvironmentSettingsCalls 25). To read all of them, run with -MaxEnvironmentSettingsCalls 0.' }).Count -eq 1) 'The Managed Environment settings limitation should say what ran and what to change.'
Assert-That (@($script:Limitations | Where-Object { $_.Text -ceq 'Credit entitlements were read for 20 of 60 Dataverse environments (-MaxEntitlementEnvironments 20). To read all of them, run with -MaxEntitlementEnvironments 0.' }).Count -eq 1) 'The credit entitlement limitation should say what ran and what to change.'
$note = 'Showing 10 of 60 environments (-MaxDataverseEnvironments 10).'
$dvIds = '6.4', '6.1', '6.5', '13.1', '6.6', '3.3', '5.7', '5.4'
$mine = @($script:Findings | Where-Object { $_.Id -in $dvIds -and $_.Status -ne 'Unavailable' })
Assert-That ($mine.Count -ge 6 -and @($mine | Where-Object { $_.Coverage -ceq $note }).Count -eq $mine.Count) "Every finding of the Dataverse steps should carry '$note' (got $(@($mine | Where-Object { $_.Coverage -ceq $note }).Count) of $($mine.Count))."
Assert-That ((Get-OneFinding '6.4' 'Dataverse auditing enabled').Confidence -eq 'Sample') 'A capped step should still label its findings Sample.'
$setting = @($script:Findings | Where-Object { $_.Id -eq '14.1' -and $_.Status -ne 'Unavailable' })
Assert-That ($setting.Count -ge 1 -and @($setting | Where-Object { $_.Coverage -ceq 'Showing 25 of 60 environments (-MaxEnvironmentSettingsCalls 25).' }).Count -eq $setting.Count) 'Findings of the settings step should carry their own note, not the Dataverse one.'
$records = @($script:CoverageRecords | Where-Object { $_.Truncated } | ForEach-Object { $_.Key } | Sort-Object)
Assert-That (($records -join ',') -ceq 'credit-entitlements,dataverse,environment-settings,managed-environment-settings') "Four steps were capped (got $($records -join ','))."

# app sharing: one call for each environment with apps
$apps = @(1..60 | ForEach-Object { [pscustomobject]@{ name = "app-$_"; properties = [pscustomobject]@{ displayName = "App $_"; environmentId = ('00000000-0000-0000-0000-{0:D12}' -f $_) } } })
$script:AppCalls = 0; $script:MaxAppSharingEnvironments = 7
$ar = Get-AppReach -Inv @{ Apps = @{ Ok = $true; Data = $apps } } -EnvMap $tenant
Assert-That ($ar.Environments -eq 7 -and $script:AppCalls -eq 7) "An app sharing cap of 7 should read 7 environments (got $($ar.Environments), $($script:AppCalls) calls)."
$appRecord = @($script:CoverageRecords | Where-Object { $_.Key -eq 'app-sharing' })[0]
Assert-That ($appRecord -and $appRecord.Truncated -and $appRecord.Scanned -eq 7 -and $appRecord.Total -eq 60 -and $appRecord.WhatToDo -ceq 'To scan all of them, run with -MaxAppSharingEnvironments 0.') 'The app sharing record should say 7 of 60 and what to change.'
Assert-That ((Get-CoverageNote 'app-sharing') -ceq 'Showing 7 of 60 environments (-MaxAppSharingEnvironments 7).') 'The app sharing note should be the one the findings of that part carry.'
$script:AppCalls = 0; $script:MaxAppSharingEnvironments = 0
$ar = Get-AppReach -Inv @{ Apps = @{ Ok = $true; Data = $apps } } -EnvMap $tenant
Assert-That ($ar.Environments -eq 60 -and $script:AppCalls -eq 60 -and -not (@($script:CoverageRecords | Where-Object { $_.Key -eq 'app-sharing' })[0]).Truncated) 'No app sharing cap should read all 60 environments.'
$script:MaxAppSharingEnvironments = 7
$null = Get-AppReach -Inv @{ Apps = @{ Ok = $true; Data = $apps } } -EnvMap $tenant
# a cap larger than the tenant is not a cap
$script:MaxDataverseEnvironments = 100
$big = Get-InfoLine { $null = Get-DataverseTargets $tenant }
$bigRecord = @($script:CoverageRecords | Where-Object { $_.Key -eq 'dataverse' })[0]
Assert-That (-not $bigRecord.Truncated -and $bigRecord.Scanned -eq 60 -and $bigRecord.Cap -eq 100 -and $bigRecord.WhatToDo -ceq '') 'A cap of 100 on 60 environments should not be a limit.'
$script:MaxDataverseEnvironments = 10
$null = Get-DataverseTargets $tenant

# Getting more coverage
$gaps = @(Get-CoverageGap)
$dvGap = @($gaps | Where-Object { $_.Cause -like 'Capped by -MaxDataverseEnvironments 10*' })
Assert-That ($dvGap.Count -eq 1 -and $dvGap[0].Kind -ceq 'Scan limit' -and $dvGap[0].Service -ceq 'Scan limit' -and $dvGap[0].Cause -ceq 'Capped by -MaxDataverseEnvironments 10: Dataverse checks covered 10 of 60 environments' -and $dvGap[0].WhatToDo -ceq 'To scan all of them, run with -MaxDataverseEnvironments 0.') "Getting more coverage should name the cap, what was covered and the one parameter to change (got: $($dvGap | ForEach-Object { $_.Cause }))."
Assert-That ($dvGap[0].Findings -ge 6 -and $dvGap[0].CheckIds -contains '6.4' -and $dvGap[0].CheckIds -contains '3.3') 'The cap should list the findings of the capped steps.'
Assert-That (@($gaps | Where-Object { $_.Kind -eq 'Scan limit' }).Count -eq 5 -and (@($gaps | ForEach-Object { $_.Rank }) -join ',') -eq (1..$gaps.Count -join ',')) "Every limit that bit should be one group, ranked with the others (got $(@($gaps | Where-Object { $_.Kind -eq 'Scan limit' }).Count))."
$sum = @(Get-InfoLine { Write-CoverageGapSummary $gaps })
$sumFlat = ($sum -join ' ') -replace '\s+', ' '
Assert-That ($sum[0] -like '  Not verified: * more finding* cover only part of the tenant because of a scan limit*' -or $sum[0] -like '  Scan limits: * finding* cover only part of the tenant*') "The console summary should name the scan limit in its heading (got: $($sum[0]))."
Assert-That ($sumFlat -match 'Scan limit, capped by -MaxDataverseEnvironments 10: Dataverse checks covered 10 of 60 environments: \d+ findings\. To scan all of them, run with -MaxDataverseEnvironments 0\.') "The console summary should list the limit and its action, wrapped under the number (got: $($sum -join ' | '))."
Assert-That (@($sum | Where-Object { $_.Length -gt 100 }).Count -eq 0) 'The console summary should wrap its lines at 100 columns.'

# a capped scan is a coverage gap only: the gate does not change
Add-AreaFindings
$withCap = Get-RunGate -Level 'High' -Overall (Get-OverallStats)
$savedRecords = @($script:CoverageRecords)
$script:CoverageRecords.Clear()
$withoutCap = Get-RunGate -Level 'High' -Overall (Get-OverallStats)
foreach ($r in $savedRecords) { [void]$script:CoverageRecords.Add($r) }
Assert-That ($withCap.ExitCode -eq $withoutCap.ExitCode -and $withCap.Reason -ceq $withoutCap.Reason -and $withCap.OpenGaps -eq $withoutCap.OpenGaps) 'A scan limit should not change the gate result or its exit code.'
$gateText = "`$env:PPCS_DOTSOURCE = '1'; . '$quoted' -SkipDrift -FailOn High 3>`$null; foreach (`$t in 1,6,7,8,10,11,12,13,14,15,16,17,18) { Add-Finding -Id (`$t.ToString() + '.9') -Title 'ok' -Status Pass }; Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Scanned 10 -Total 60 -Cap 10 -Parameter 'MaxDataverseEnvironments' 6>`$null; `$script:RunGate = Get-RunGate -Level 'High' -Overall (Get-OverallStats); Exit-RunGate `$script:RunGate; 'AFTER EXIT'"
$ErrorActionPreference = 'Continue'
$gate = & $hostExe -NoProfile -Command $gateText 2>&1 | Out-String
$gateCode = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
Assert-That ($gateCode -eq 0 -and $gate -like '*Gate (-FailOn High): passed. No open gap at High or higher. Exit code 0.*' -and $gate -like '*Gate note: 1 scan limit(s) were reached, so the verdict covers only what was scanned*' -and $gate -notlike '*AFTER EXIT*') "A capped run that passes should still exit with 0 and say the verdict covers only what was scanned (code $gateCode): $gate"
# $LASTEXITCODE is left at the child's exit code, which a CI step would pass on; this test passes on its own result.
$global:LASTEXITCODE = 0

# ---- 4. the reports and run-summary.json, with and without -Redact
function Read-ZipText {
    param([string]$Path, [string]$Entry)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try { $e = $zip.GetEntry($Entry); $r = New-Object System.IO.StreamReader($e.Open()); try { $r.ReadToEnd() } finally { $r.Dispose() } }
    finally { $zip.Dispose() }
}
function Read-ZipPattern {
    param([string]$Path, [string]$Pattern)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $text = New-Object System.Text.StringBuilder
        foreach ($e in $zip.Entries) {
            if ($e.FullName -notmatch $Pattern) { continue }
            $r = New-Object System.IO.StreamReader($e.Open())
            try { [void]$text.Append($r.ReadToEnd()) } finally { $r.Dispose() }
        }
        $text.ToString()
    }
    finally { $zip.Dispose() }
}
$root = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-coverage-' + [guid]::NewGuid().ToString('N')) }
$hostile = 'Evil <img src=x onerror=alert(1)> step'
try {
    # The findings of the capped steps are in memory; one more limit with a hostile name makes sure the notice is encoded everywhere.
    Add-CoverageRecord -Key 'hostile' -Step $hostile -Unit 'environment' -Scanned 1 -Total 3 -Cap 1 -Parameter 'MaxAppSharingEnvironments' 6>$null
    Add-Finding -Id '18.2' -Title 'Widely shared apps (reach)' -Status Info -Coverage (Get-CoverageNote 'hostile') -Value 'x'
    foreach ($redact in $false, $true) {
        $label = "redaction $redact"
        $script:Redaction.Active = $redact
        try { $dir = Join-Path $root "run-$redact"; $html = Write-Report -Dir $dir -Started (Get-Date) } finally { $script:Redaction.Active = $false }
        $page = [System.IO.File]::ReadAllText($html)
        $summary = [System.IO.File]::ReadAllText((Join-Path $dir 'run-summary.json')) | ConvertFrom-Json
        $cov = @($summary.Coverage)
        $dvCov = @($cov | Where-Object { $_.Key -eq 'dataverse' })[0]
        Assert-That ($cov.Count -eq 6 -and $dvCov.Scanned -eq 10 -and $dvCov.Total -eq 60 -and $dvCov.Cap -eq 10 -and $dvCov.Parameter -ceq 'MaxDataverseEnvironments' -and $dvCov.Truncated -eq $true -and $dvCov.Unit -ceq 'environment' -and $dvCov.WhatToDo -ceq 'To scan all of them, run with -MaxDataverseEnvironments 0.') "run-summary.json should record the coverage of every capped step ($label; got $($cov.Count) records)."
        Assert-That (@($summary.CoverageGaps | Where-Object { $_.Cause -like 'Capped by -MaxDataverseEnvironments 10*' }).Count -eq 1 -and $summary.Parameters.MaxDataverseEnvironments -eq 10) "run-summary.json should list the cap under CoverageGaps and keep the parameter ($label)."
        Assert-That ($summary.Gate.ExitCode -eq 0) "The cap should not change the gate in run-summary.json ($label)."
        $sumStart = $page.IndexOf("<section class='panel' id='summary'>")
        $summaryHtml = $page.Substring($sumStart, $page.IndexOf("<section class='panel'", $sumStart + 10) - $sumStart)
        Assert-That ($summaryHtml -match "<div class='note covnote' role='note'><b>Coverage:</b>" -and $summaryHtml -match 'Dataverse checks covered 10 of 60 environments \(-MaxDataverseEnvironments 10\)\. To scan all of them, run with -MaxDataverseEnvironments 0\.') "The summary page should carry a Coverage notice ($label)."
        Assert-That ($page -match '<h3>Scan coverage</h3>' -and $page -match 'Capped by -MaxDataverseEnvironments 10: Dataverse checks covered 10 of 60 environments' -and $page -match '<th scope=.col.[^>]*>Findings</th>') "The appendix should have the Scan coverage table and the Getting more coverage row ($label)."
        Assert-That ($page.IndexOf('<h3>Scan coverage</h3>') -lt $page.IndexOf('<h3>Getting more coverage</h3>') -and $page.IndexOf('<h3>Getting more coverage</h3>') -lt $page.IndexOf('<h3>Data collection health</h3>')) "Scan coverage should come before Getting more coverage ($label)."
        Assert-That ($page -match "(?s)<details class='ev'><summary>Evidence: \d+ rows?</summary>.*?<b>Showing 10 of 60 environments \(-MaxDataverseEnvironments 10\)\.</b>" -and $page -match "<p class='small covnote'><b>Coverage:</b> Showing 10 of 60 environments") "A finding of a capped step should say 'Showing 10 of 60 environments' above its evidence and in what we found ($label)."
        Assert-That ($page -notmatch '<img src=x' -and $page -match 'Evil &lt;img src=x onerror=alert\(1\)&gt; step') "Text in the notice should be encoded in the HTML ($label)."
        Assert-That ($page -match "Dataverse environments scanned \(max\)</td><td>10</td>" -or $page -match 'Dataverse environments scanned \(max\)</td><td[^>]*>10</td>') "The run parameters should show the cap ($label)."
        if ($redact) {
            Assert-That ($summary.Redacted -eq $true -and $page -notmatch 'P Prod 0|S Sandbox 1|A Dev 3|Z Default') 'The redacted report should hold no environment name.'
            Assert-That ($page -match 'Dataverse checks covered 10 of 60 environments') 'The redacted report should still say how many environments were covered.'
        }
        $doc = Read-ZipText (Join-Path $dir 'report.docx') 'word/document.xml'
        Assert-That ($doc -match 'Coverage\.' -and $doc -match 'Dataverse checks covered 10 of 60 environments' -and $doc -match 'Scan coverage' -and $doc -match 'Showing 10 of 60 environments') "The Word report should carry the notice, the table and the finding note ($label)."
        Assert-That ($doc -notmatch '<img src=x' -and $doc -match 'Evil &lt;img src=x onerror=alert\(1\)&gt; step') "Text in the notice should be encoded in the Word report ($label)."
        $deck = Read-ZipPattern (Join-Path $dir 'report.pptx') '^ppt/slides/slide\d+\.xml$'
        Assert-That ($deck -match 'Coverage[.:] ' -and $deck -match 'Dataverse checks covered 10 of 60 environments') "The PowerPoint deck should carry the notice ($label)."
        Assert-That ($deck -notmatch '<img src=x') "Text in the notice should be encoded in the deck ($label)."
        if ($redact) { Assert-That ($doc -notmatch 'P Prod 0|S Sandbox 1|A Dev 3|Z Default' -and $deck -notmatch 'P Prod 0|S Sandbox 1|A Dev 3|Z Default') 'The redacted Word report and deck should hold no environment name.' }
    }

    # ---- a small tenant looks exactly as before
    Reset-State
    $small = New-TestTenant 5
    $script:EnvMap = $small
    $lines = Get-InfoLine { Invoke-AllSteps $small }
    Add-AreaFindings
    Assert-That (@($lines | Where-Object { $_ -match 'will cover|will scan|covered|Showing' }).Count -eq 0) "A small tenant should print no coverage line (got: $(@($lines | Where-Object { $_ -match 'will cover|will scan|covered|Showing' }) -join ' | '))."
    Assert-That (@($script:Limitations | Where-Object { $_.Area -in @('Dataverse', 'Environment settings', 'Managed Environments', 'Copilot credits') -and $_.Text -match '-Max[A-Za-z]+ \d+' }).Count -eq 0) "A small tenant should have no limitation about limits (got: $(@($script:Limitations | Where-Object { $_.Area -in @('Dataverse', 'Environment settings', 'Managed Environments', 'Copilot credits') } | ForEach-Object { $_.Text }) -join ' | '))."
    Assert-That (@($script:Findings | Where-Object { $_.Coverage }).Count -eq 0 -and @($script:CoverageRecords | Where-Object { $_.Truncated }).Count -eq 0 -and @(Get-CoverageGap | Where-Object { $_.Kind -eq 'Scan limit' }).Count -eq 0) 'A small tenant should have no coverage note and no scan limit.'
    $script:Redaction.Active = $false
    $dir = Join-Path $root 'small'
    $html = Write-Report -Dir $dir -Started (Get-Date)
    $page = [System.IO.File]::ReadAllText($html)
    $summary = [System.IO.File]::ReadAllText((Join-Path $dir 'run-summary.json')) | ConvertFrom-Json
    Assert-That ($page -notmatch 'covnote|Scan coverage|Capped by' -and (@($summary.Coverage | Where-Object { $_.Truncated }).Count -eq 0) -and @($summary.Coverage).Count -ge 3 -and @($summary.CoverageGaps | Where-Object { $_.Service -eq 'Scan limit' }).Count -eq 0) 'A small tenant should have no coverage notice in the report, and run-summary.json should still record what each step covered.'
    $json = [System.IO.File]::ReadAllText((Join-Path $dir 'findings.json'))
    Assert-That ($json -notmatch '"Coverage"') 'findings.json should keep its columns.'
    Assert-That ((Get-Content -LiteralPath (Join-Path $dir 'findings.csv') -TotalCount 1) -notmatch 'Coverage') 'findings.csv should keep its columns.'
    Assert-That ((Read-ZipText (Join-Path $dir 'report.docx') 'word/document.xml') -notmatch 'Scan coverage') 'A small tenant should have no coverage section in the Word report.'

    # ---- 6. drift: coverage changed between two runs
    function Write-HistoryRun {
        param([string]$Root, [string]$Name, [datetime]$When, [int]$Scanned, [int]$Total, [int]$Cap)
        Reset-State
        $e = New-TestTenant 3
        $script:EnvMap = $e
        Add-AreaFindings
        Add-Finding -Id '6.4' -Title 'Dataverse auditing enabled' -Status Pass -Value "Scanned $Scanned"
        $null = Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Scanned $Scanned -Total $Total -Cap $Cap -Parameter 'MaxDataverseEnvironments' 6>$null
        $script:RunDrift = $Name -ne 'first'
        $script:HistoryFolder = $Root
        Write-Report -Dir (Join-Path $Root $Name) -Started $When
    }
    $script:Format = 'Html', 'Docx', 'Pptx'
    $histRoot = Join-Path $root 'history'
    $null = Write-HistoryRun $histRoot 'first' (Get-Date).AddDays(-3) 10 60 10
    $null = Write-HistoryRun $histRoot 'second' (Get-Date) 60 60 0
    $drift = [System.IO.File]::ReadAllText((Join-Path $histRoot 'second\drift-report.html'))
    $change = 'Coverage changed between runs: Dataverse checks covered 10 of 60 environments in the previous run and 60 of 60 environments now, so findings from environments that only one of the runs scanned show up as new problems or as no longer reported. That is a difference in coverage, not drift.'
    Assert-That ($drift.Contains("<div class='note covnote' role='note'><b>Coverage:</b><ul><li>$change</li></ul></div>") -and $drift.IndexOf('covnote') -lt $drift.IndexOf("id='trend'")) 'The drift page should say at its top that coverage changed between runs.'
    Assert-That ($drift.Contains("<li>$change</li>") -and $drift -match "id='notes'") 'The About this comparison list should carry the note too.'
    $sum2 = [System.IO.File]::ReadAllText((Join-Path $histRoot 'second\run-summary.json')) | ConvertFrom-Json
    Assert-That ($sum2.Drift.CoverageChanged -eq $true) 'run-summary.json should say that coverage changed.'
    Assert-That ((Read-ZipText (Join-Path $histRoot 'second\report.docx') 'word/document.xml') -match 'Coverage changed between runs: Dataverse checks covered 10 of 60') 'The Word drift section should carry the note.'
    Assert-That ((Read-ZipPattern (Join-Path $histRoot 'second\report.pptx') '^ppt/slides/slide\d+\.xml$') -match 'Coverage changed between runs: Dataverse checks covered 10 of 60') 'The PowerPoint drift slide should carry the note.'

    # the same coverage in both runs: no note
    $null = Write-HistoryRun $histRoot 'third' (Get-Date).AddDays(1) 60 60 0
    $sum3 = [System.IO.File]::ReadAllText((Join-Path $histRoot 'third\run-summary.json')) | ConvertFrom-Json
    Assert-That ($sum3.Drift.CoverageChanged -eq $false -and ([System.IO.File]::ReadAllText((Join-Path $histRoot 'third\drift-report.html'))) -notmatch 'Coverage changed between runs') 'The same coverage in both runs should say nothing.'

    # an earlier run summary from before coverage was recorded: its caps are all there is, and it must not break the report
    $oldRoot = Join-Path $root 'old-history'
    New-Item -ItemType Directory -Force -Path $oldRoot | Out-Null
    $null = Write-HistoryRun $oldRoot 'first' (Get-Date).AddDays(-3) 10 60 10
    $legacy = Join-Path $oldRoot 'first\run-summary.json'
    $j = [System.IO.File]::ReadAllText($legacy) | ConvertFrom-Json
    $j.PSObject.Properties.Remove('Coverage')
    $j.Parameters.MaxDataverseEnvironments = 10
    ConvertTo-Json -InputObject $j -Depth 8 | Out-File -FilePath $legacy -Encoding UTF8
    $null = Write-HistoryRun $oldRoot 'second' (Get-Date) 60 60 0
    $dOld = [System.IO.File]::ReadAllText((Join-Path $oldRoot 'second\drift-report.html'))
    Assert-That ($dOld.Contains('Coverage changed between runs: the previous run limited this step to 10 environments (-MaxDataverseEnvironments 10) and this run covered 60 of 60, so findings from the additional environments show up as new problems. That is a difference in coverage, not drift. Step: Dataverse checks.')) 'An earlier run summary without a Coverage block should be read from its caps.'
    $oldRoot2 = Join-Path $root 'old-history-2'
    New-Item -ItemType Directory -Force -Path $oldRoot2 | Out-Null
    $null = Write-HistoryRun $oldRoot2 'first' (Get-Date).AddDays(-3) 10 60 10
    $legacy = Join-Path $oldRoot2 'first\run-summary.json'
    $j = [System.IO.File]::ReadAllText($legacy) | ConvertFrom-Json
    $j.PSObject.Properties.Remove('Coverage')
    $j.PSObject.Properties.Remove('Parameters')
    ConvertTo-Json -InputObject $j -Depth 8 | Out-File -FilePath $legacy -Encoding UTF8
    $null = Write-HistoryRun $oldRoot2 'second' (Get-Date) 60 60 0
    $dNone = [System.IO.File]::ReadAllText((Join-Path $oldRoot2 'second\drift-report.html'))
    $sumNone = [System.IO.File]::ReadAllText((Join-Path $oldRoot2 'second\run-summary.json')) | ConvertFrom-Json
    Assert-That ($dNone -match "id='glance'" -and $dNone -notmatch 'Coverage changed between runs' -and $sumNone.Drift.CoverageChanged -eq $false -and @($script:Limitations | Where-Object { $_.Area -eq 'Drift report' }).Count -eq 0) 'An earlier run summary with no coverage data at all should not break the drift report or invent a note.'
}
finally {
    $script:RunDrift = $false
    if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force }
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks environment coverage checks failed."
}
Write-Output "PASS: $checks environment coverage checks."
