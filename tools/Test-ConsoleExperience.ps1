#requires -Version 7.0
<#
.SYNOPSIS
    Checks what the console shows: one voice, a step counter, a result and a files block, friendly errors, the output folder guard, a partial save and the modes.
.DESCRIPTION
    Needs no tenant and no network. It runs the real Invoke-PPCSReview.ps1 in separate PowerShell 7 processes against a mocked network (the sign-in endpoints and every
    API call answer from a script written to a scratch folder), reads what the console printed, the exit code and the files, and loads the script without a tenant
    (PPCS_DOTSOURCE) to check the functions behind the console. It checks that:
      1. a normal run starts with the banner and the sign-in steps, prints "[n/N]" step lines with findings, Not verified counts and time, and ends with a RESULT
         block (100 columns at most) and a FILES block with relative names and report.html first; the console never holds the name of an environment, an agent, an
         app or a flow, an address other than your own, or a token, and it speaks with one vocabulary (Not verified, never Unavailable; no "finding(s)");
      2. an empty inventory is NOT RELIABLE, a run in which most calls failed is FAILED and shows no score, a rejected token (401) and a missing role (403) get
         different advice, and a run in a log or CI is never asked a question;
      3. a failed sign-in, a bad -TenantId or token, a missing parent folder and an output folder that already holds files each print ERROR, Try and Details without
         a call stack, a service response or a token, and exit with 1; -Force reuses the folder;
      4. an error after the findings exist saves what the run found under partial (redacted with -Redact, nothing at all when the redaction cannot be prepared)
         and still exits with 1;
      5. -Profile, -Format as a comma list through -File, the ranges, the friendly validation messages and PositionalBinding = $false;
      6. -Quiet, -Verbose, -OpenReport (a failure keeps the -FailOn exit code), and the gate lines for GitHub Actions and Azure DevOps.
    It exits with code 1 when anything is wrong. The child processes are PowerShell 7 too, so it runs in CI on that edition only.
.PARAMETER ScriptPath
    The script to test. The default is Invoke-PPCSReview.ps1 in the folder above this one.
.PARAMETER WorkPath
    A scratch folder to keep (with the transcripts and output folders of every run) for a look after a failure. The default is a folder in the temp path that is removed.
.EXAMPLE
    .\tools\Test-ConsoleExperience.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$WorkPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
$ScriptPath = (Resolve-Path -LiteralPath $ScriptPath).Path
$keepWork = [bool]$WorkPath
if (-not $WorkPath) { $WorkPath = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-console-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $WorkPath | Out-Null
$WorkPath = (Resolve-Path -LiteralPath $WorkPath).Path
$hostExe = (Get-Process -Id $PID).Path
$sep = [System.IO.Path]::DirectorySeparatorChar

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}
function Get-Snippet {
    param([string]$Text, [int]$Max = 600)
    $t = ($Text -replace '\s*\n\s*', ' | ').Trim()
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max) + '...' }
    return $t
}
function Get-Flat { param([string]$Text) return ([regex]::Replace($Text, '\s+', ' ')).Trim() }
function Assert-Present {
    param([string]$Name, [string]$Text, [string]$Pattern, [string]$What)
    Assert-That ([regex]::IsMatch($Text, $Pattern)) "$Name`: $What. Pattern: $Pattern. Output: $(Get-Snippet $Text)"
}
function Assert-Absent {
    param([string]$Name, [string]$Text, [string]$Pattern, [string]$What)
    $m = [regex]::Match($Text, $Pattern)
    Assert-That (-not $m.Success) "$Name`: $What (found '$($m.Value)')."
}

# ---- what a console line may never hold, and the made-up tenant data of the mocked network
$leakPattern = 'eyJ[A-Za-z0-9_-]{8,}|Bearer\s|mock-device-code|mock-refresh|error_description|Trace ID|Correlation ID|at <ScriptBlock>|ScriptStackTrace|System\.[A-Za-z.]*Exception|\{"|\x1b\['
$mockNames = @('Finance Prod', 'HR Prod', 'Alice Dev', 'Bob Dev', 'Finance Test', 'Contoso (default)', 'HR Helpdesk Agent', 'Public FAQ Bot', 'Finance Copilot', 'Expense Tracker', 'Site Inspections', 'Approval router', '11111111-0000-', 'a0000000-0000-', '22222222-0000-', 'p0000000-0000-', 'f0000000-0000-')
$account = 'admin@contoso.onmicrosoft.com'

# ---- the mocked network: the real script runs as a whole against it (Invoke-RestMethod answers the sign-in, Invoke-WebRequest every API call, Start-Process is recorded)
$harness = @'
[CmdletBinding()]
param(
    [string]$ScriptPath,
    [ValidateSet('pure', 'rich', 'forbidden', 'unauthorized', 'offline-api')][string]$Scenario = 'pure',
    [string]$ParamsFile,
    [int]$PendingPolls = 0,
    [string]$ThrowIn = '',
    [switch]$BreakRedaction
)
$ErrorActionPreference = 'Stop'
$global:MockScenario = $Scenario
$global:MockOpened = New-Object System.Collections.ArrayList
$global:MockPollsSeen = 0
$global:MockPendingPolls = $PendingPolls
$global:MockCalls = 0

function ConvertTo-Base64Url([string]$Text) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Text)).TrimEnd('=').Replace('+', '-').Replace('/', '_') }
function New-FakeJwt {
    $payload = '{"tid":"5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35","upn":"admin@contoso.onmicrosoft.com","scp":"ResourceQuery.Resources.Read EnvironmentManagement.Environments.Read EnvironmentManagement.Settings.Read Analytics.AdvisorRecommendations.Read Licensing.BillingPolicies.Read"}'
    return ('{0}.{1}.{2}' -f (ConvertTo-Base64Url '{"alg":"none"}'), (ConvertTo-Base64Url $payload), 'c2ln')
}

function Throw-HttpError {
    param($Cmdlet, [int]$Status, [string]$Body, [hashtable]$Headers = @{})
    if (-not ('MockHttpException' -as [type])) {
        Add-Type -TypeDefinition 'public class MockHttpException : System.Exception { public object Response; public MockHttpException(string m, object r) : base(m) { Response = r; } }'
    }
    $resp = [pscustomobject]@{ StatusCode = $Status; Headers = $Headers }
    $msg = "Response status code does not indicate success: $Status."
    $er = New-Object System.Management.Automation.ErrorRecord((New-Object MockHttpException($msg, $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
    if ($Body) { $er.ErrorDetails = New-Object System.Management.Automation.ErrorDetails($Body) }
    $Cmdlet.ThrowTerminatingError($er)
}

function Invoke-RestMethod {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Body, $Headers, $ContentType, [int]$TimeoutSec)
    $signin = $env:MOCK_SIGNIN
    if ($Uri -match '/devicecode$') {
        if ($signin -eq 'nointernet') {
            $er = New-Object System.Management.Automation.ErrorRecord((New-Object System.Net.Http.HttpRequestException('No such host is known. (login.microsoftonline.com:443)')), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::ConnectionError, $null)
            $PSCmdlet.ThrowTerminatingError($er)
        }
        if ($signin -eq 'wrongtenant') {
            Throw-HttpError $PSCmdlet 400 '{"error":"invalid_request","error_description":"AADSTS90002: Tenant ''not-a-real-tenant.example'' not found. Check to make sure you have the correct tenant ID and are signing into the correct cloud. Trace ID: 0b5a7d1e-0000-0000-0000-000000000000 Correlation ID: 4f1c1f0e-0000-0000-0000-000000000000 Timestamp: 2026-12-11 22:59:00Z","error_codes":[90002],"timestamp":"2026-12-11 22:59:00Z","trace_id":"0b5a7d1e-0000-0000-0000-000000000000","correlation_id":"4f1c1f0e-0000-0000-0000-000000000000","error_uri":"https://login.microsoftonline.com/error?code=90002"}'
        }
        return [pscustomobject]@{
            user_code = 'H7QK9XZ2F'; device_code = 'mock-device-code'; verification_uri = 'https://microsoft.com/devicelogin'; expires_in = $(if ($signin -eq 'expired') { 2 } else { 900 }); interval = 2
            message = 'To sign in, use a web browser to open the page https://microsoft.com/devicelogin and enter the code H7QK9XZ2F to authenticate.'
        }
    }
    if ($Uri -match '/token$') {
        if ($Body.grant_type -like '*device_code' -and $signin -eq 'declined') {
            Throw-HttpError $PSCmdlet 400 '{"error":"authorization_declined","error_description":"AADSTS70000: The user denied the authorization request. Trace ID: 0b5a7d1e-0000-0000-0000-000000000000 Correlation ID: 4f1c1f0e-0000-0000-0000-000000000000 Timestamp: 2026-12-11 22:59:00Z","error_codes":[70000]}'
        }
        if ($Body.grant_type -like '*device_code' -and $signin -eq 'expired') {
            Throw-HttpError $PSCmdlet 400 '{"error":"authorization_pending","error_description":"AADSTS70016: OAuth 2.0 device flow error. Authorization is pending. Continue polling."}'
        }
        if ($Body.grant_type -like '*device_code' -and $global:MockPollsSeen -lt $global:MockPendingPolls) {
            $global:MockPollsSeen++
            Throw-HttpError $PSCmdlet 400 '{"error":"authorization_pending","error_description":"AADSTS70016: OAuth 2.0 device flow error. Authorization is pending. Continue polling."}'
        }
        return [pscustomobject]@{ access_token = (New-FakeJwt); refresh_token = 'mock-refresh'; expires_in = 3600 }
    }
    throw "Unexpected Invoke-RestMethod call: $Uri"
}

function New-Ok { param($Json) [pscustomobject]@{ StatusCode = 200; Content = $(if ($Json -is [string]) { $Json } else { $Json | ConvertTo-Json -Depth 8 -Compress }); Headers = @{} } }

$global:MockEnvRows = @(
    @{ n = 1; id = '11111111-0000-0000-0000-000000000001'; name = 'Contoso (default)'; type = 'Default'; managed = $false }
    @{ n = 2; id = '11111111-0000-0000-0000-000000000002'; name = 'Finance Prod'; type = 'Production'; managed = $true }
    @{ n = 3; id = '11111111-0000-0000-0000-000000000003'; name = 'HR Prod'; type = 'Production'; managed = $true }
    @{ n = 4; id = '11111111-0000-0000-0000-000000000004'; name = 'Finance Test'; type = 'Sandbox'; managed = $false }
    @{ n = 5; id = '11111111-0000-0000-0000-000000000005'; name = 'Alice Dev'; type = 'Developer'; managed = $false }
    @{ n = 6; id = '11111111-0000-0000-0000-000000000006'; name = 'Bob Dev'; type = 'Developer'; managed = $false }
)
function Get-InventoryRows {
    param([string[]]$Types)
    $joined = ($Types -join ' ').ToLower()
    $envs = $global:MockEnvRows
    if ($joined -match 'powerplatform/environments' -and $joined -notmatch 'environmentgroups') {
        return @($envs | ForEach-Object { @{ name = $_.id; type = 'microsoft.powerplatform/environments'; location = 'unitedstates'; properties = @{ displayName = $_.name; environmentType = $_.type; isManaged = $_.managed; createdAt = '2025-03-01T10:00:00Z'; lastModifiedAt = '2026-10-01T10:00:00Z' } } })
    }
    if ($joined -match 'copilotstudio/agents') {
        return @(
            @{ name = 'a0000000-0000-0000-0000-000000000001'; type = 'microsoft.copilotstudio/agents'; properties = @{ displayName = 'HR Helpdesk Agent'; environmentId = $envs[2].id; ownerId = '22222222-0000-0000-0000-000000000001'; createdIn = 'Copilot Studio'; authentication = 'Authenticate with Microsoft'; channels = @('Microsoft Teams'); lastPublishedAt = '2026-11-20T09:00:00Z'; createdAt = '2026-02-01T09:00:00Z' } }
            @{ name = 'a0000000-0000-0000-0000-000000000002'; type = 'microsoft.copilotstudio/agents'; properties = @{ displayName = 'Public FAQ Bot'; environmentId = $envs[0].id; ownerId = '22222222-0000-0000-0000-000000000002'; createdIn = 'Copilot Studio'; authentication = 'None'; channels = @('Custom website', 'Demo website'); lastPublishedAt = '2026-09-02T09:00:00Z'; createdAt = '2026-01-10T09:00:00Z' } }
            @{ name = 'a0000000-0000-0000-0000-000000000003'; type = 'microsoft.copilotstudio/agents'; properties = @{ displayName = 'Finance Copilot'; environmentId = $envs[1].id; ownerId = '22222222-0000-0000-0000-000000000003'; createdIn = 'Copilot Studio'; authentication = 'Manual (Microsoft Entra ID)'; channels = @('Microsoft Teams', 'Microsoft 365 Copilot'); lastPublishedAt = '2026-12-01T09:00:00Z'; createdAt = '2026-04-01T09:00:00Z' } }
        )
    }
    if ($joined -match 'canvasapps') {
        return @(
            @{ name = 'p0000000-0000-0000-0000-000000000001'; type = 'microsoft.powerapps/canvasapps'; properties = @{ displayName = 'Expense Tracker'; environmentId = $envs[0].id; ownerId = '22222222-0000-0000-0000-000000000002'; lastModifiedAt = '2024-01-05T09:00:00Z' } }
            @{ name = 'p0000000-0000-0000-0000-000000000002'; type = 'microsoft.powerapps/canvasapps'; properties = @{ displayName = 'Site Inspections'; environmentId = $envs[1].id; ownerId = '22222222-0000-0000-0000-000000000003'; lastModifiedAt = '2026-11-05T09:00:00Z' } }
        )
    }
    if ($joined -match 'cloudflows') {
        return @(
            @{ name = 'f0000000-0000-0000-0000-000000000001'; type = 'microsoft.powerautomate/cloudflows'; properties = @{ displayName = 'Approval router'; environmentId = $envs[1].id; ownerId = '22222222-0000-0000-0000-000000000003'; lastModifiedAt = '2026-10-05T09:00:00Z'; workflowEntityId = 'w1' } }
        )
    }
    return @()
}

function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    $global:MockCalls++
    $sc = $global:MockScenario
    if ($sc -eq 'pure') { return (New-Ok '{"value":[]}') }
    $rich = ($sc -eq 'rich')
    $isDv = $Uri -match '^https://org(\d+)\.crm\.dynamics\.com'
    if ($sc -eq 'forbidden' -and $Uri -match 'api\.powerplatform\.com') { Throw-HttpError $PSCmdlet 403 '{"error":{"code":"Forbidden","message":"The caller does not have permission to perform the action. Trace ID: 6f1c1f0e-0000-0000-0000-000000000000"}}' }
    if ($sc -eq 'unauthorized' -and $Uri -match 'api\.powerplatform\.com') { Throw-HttpError $PSCmdlet 401 '{"error":{"code":"InvalidAuthenticationToken","message":"Access token has expired or is not yet valid."}}' }
    if ($sc -eq 'offline-api') {
        $er = New-Object System.Management.Automation.ErrorRecord((New-Object System.Net.Http.HttpRequestException('No such host is known. (api.powerplatform.com:443)')), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::ConnectionError, $null)
        $PSCmdlet.ThrowTerminatingError($er)
    }
    if ($Uri -match 'resourcequery/resources/query') {
        $types = @([regex]::Matches([string]$Body, 'microsoft\.[a-z.]+/[a-z]+') | ForEach-Object { $_.Value })
        $rows = if ($rich) { @(Get-InventoryRows $types) } else { @() }
        return New-Ok @{ data = $rows; skipToken = $null }
    }
    if ($Uri -match 'environmentmanagement/environments\?') {
        if ($rich) {
            return New-Ok @{ value = @($global:MockEnvRows | ForEach-Object { @{ id = $_.id; displayName = $_.name; type = $_.type; url = "https://org$($_.n).crm.dynamics.com"; dataverseId = "dv-$($_.n)"; securityGroupId = ''; state = 'Ready'; geo = 'US'; createdBy = @{ id = '22222222-0000-0000-0000-000000000001'; type = 'User' } } }) }
        }
        return New-Ok '{"value":[]}'
    }
    if ($Uri -match 'environmentmanagement/environments/([^/]+)/settings') { return New-Ok '{"objectResult":[{"copilotStudio_ConversationAuditLoggingEnabled":true}]}' }
    if ($Uri -match 'licensing/entitlements/MCSMessages') { Throw-HttpError $PSCmdlet 403 '' }
    if ($Uri -match 'copilotstudio/licensing/reports') { Throw-HttpError $PSCmdlet 404 '{"error":{"code":"NotFound","message":"The requested resource was not found."}}' }
    if ($Uri -match 'graph\.microsoft\.com' -and $rich -and $Uri -match 'copilot|subscribedSkus|peopleSettings|agentRegistry|catalog') {
        Throw-HttpError $PSCmdlet 403 '{"error":{"code":"Authorization_RequestDenied","message":"Insufficient privileges to complete the operation.","innerError":{"request-id":"a1b2c3d4-0000-0000-0000-000000000000"}}}'
    }
    if ($isDv) {
        $n = [int]([regex]::Match($Uri, '^https://org(\d+)\.').Groups[1].Value)
        if ($rich -and $n -eq 5) { Throw-HttpError $PSCmdlet 403 '{"error":{"code":"0x80072560","message":"The user is not a member of the organization."}}' }
        if ($Uri -match '/organizations\?') { return New-Ok '{"value":[{"name":"org","isauditenabled":false,"isuseraccessauditenabled":false,"isreadauditenabled":false,"auditretentionperiodv2":-1}]}' }
    }
    return New-Ok '{"value":[]}'
}

function Start-Sleep { param([int]$Seconds, [int]$Milliseconds) }
function Start-Process {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$FilePath, [Parameter(ValueFromRemainingArguments)]$Rest)
    if ($env:MOCK_OPEN -eq 'fail') { throw 'No application is associated with the specified file for this operation (harness).' }
    [void]$global:MockOpened.Add($FilePath)
}

# ---- run the real script as one run with the parameters of -ParamsFile
$parsed = Get-Content -LiteralPath $ParamsFile -Raw | ConvertFrom-Json
$splat = @{}
foreach ($p in $parsed.PSObject.Properties) { $splat[$p.Name] = $(if ($p.Value -is [bool]) { [System.Management.Automation.SwitchParameter]$p.Value } else { $p.Value }) }
if ($ThrowIn) {
    # The script is loaded without running it, one function is made to fail, and the guarded run starts: an error after the findings exist.
    $env:PPCS_DOTSOURCE = '1'
    . $ScriptPath @splat
    Set-Item -Path "function:$ThrowIn" -Value ([scriptblock]::Create("throw 'Simulated failure in $ThrowIn'"))
    if ($BreakRedaction) { Set-Item -Path 'function:Initialize-Redaction' -Value { if (@($script:Findings).Count -gt 0) { throw 'Simulated redaction failure' } } }
    Invoke-ReviewGuarded
    exit 0
}
$env:PPCS_DOTSOURCE = ''
$global:LASTEXITCODE = $null
& $ScriptPath @splat
$code = $LASTEXITCODE
if ($global:MockOpened.Count -gt 0) {
    Write-Output '---- harness: Start-Process was called (and not run) with:'
    foreach ($o in $global:MockOpened) { Write-Output "     $o" }
}
Write-Output "---- harness: the script returned; `$LASTEXITCODE = [$code]; mocked API calls made: $($global:MockCalls)"
if ($code -is [int]) { exit $code }
'@

# ---- a probe for the parameters (every case loads the script again in its own scope), the gate lines, and a prompt driver
$probe = @'
param([string]$ScriptPath)
$ErrorActionPreference = 'Stop'
$env:PPCS_DOTSOURCE = '1'
function Test-Probe {
    param([string]$Name, [hashtable]$Arguments = @{}, [string]$Positional = '')
    $result = [ordered]@{ Name = $Name; Ok = $true; Message = ''; State = $null }
    try {
        $result.State = & {
            param($Path, $Splat, $Extra)
            if ($Extra) { . $Path $Extra @Splat 3>$null } else { . $Path @Splat 3>$null }
            [pscustomobject]@{
                Profile = $Profile; SkipDataverse = [bool]$SkipDataverse; SkipDeepScan = [bool]$SkipDeepScan; SkipUsage = [bool]$SkipUsage; SkipHandoff = [bool]$SkipHandoff
                UseAdminModules = [bool]$UseAdminModules; Format = @($Format); EvidenceRowLimit = $EvidenceRowLimit; Quiet = [bool]$Quiet; Force = [bool]$Force
            }
        } $ScriptPath $Arguments $Positional
    }
    catch { $result.Ok = $false; $result.Message = $_.Exception.Message }
    [pscustomobject]$result | ConvertTo-Json -Compress -Depth 4
}
Test-Probe 'default'
Test-Probe 'quick' @{ Profile = 'Quick' }
Test-Probe 'quick-explicit' @{ Profile = 'Quick'; SkipUsage = $false; SkipHandoff = $false; Format = 'Html,Docx' }
Test-Probe 'deep' @{ Profile = 'Deep' }
Test-Probe 'deep-explicit' @{ Profile = 'Deep'; EvidenceRowLimit = 100; UseAdminModules = $false }
Test-Probe 'format-list' @{ Format = 'Html, Docx' }
Test-Probe 'format-array' @{ Format = @('Html', 'Pptx') }
Test-Probe 'format-pdf' @{ Format = 'Html, Pdf' }
Test-Probe 'format-all-pdf' @{ Format = @('All', 'Pdf') }
Test-Probe 'format-bad' @{ Format = 'Html,Rtf' }
Test-Probe 'pdf-size-bad' @{ PdfPageSize = 'Legal' }
Test-Probe 'pdf-timeout-bad' @{ PdfTimeoutSec = 5 }
Test-Probe 'tenant-email' @{ TenantId = 'admin@contoso.com' }
Test-Probe 'tenant-url' @{ TenantId = 'https://login.microsoftonline.com/contoso.com' }
Test-Probe 'tenant-domain' @{ TenantId = 'contoso.onmicrosoft.com' }
Test-Probe 'tenant-guid' @{ TenantId = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35' }
Test-Probe 'client-bad' @{ ClientId = 'not-a-guid' }
Test-Probe 'client-ok' @{ ClientId = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35' }
foreach ($n in 'TopN', 'StaleDays', 'UsageLookbackDays', 'MaxAgentComponentsPerEnvironment', 'MaxFlowDefinitionsPerEnvironment', 'MaxTeamsPerEnvironment', 'EvidenceRowLimit', 'ApiTimeoutSec') { Test-Probe "zero-$n" @{ $n = 0 } }
foreach ($n in 'MaxDataverseEnvironments', 'MaxEnvironmentSettingsCalls', 'MaxEntitlementEnvironments', 'MaxAppSharingEnvironments', 'FlowRunSampleLimit', 'DefaultEnvironmentAssetWarnThreshold') { Test-Probe "zero-$n" @{ $n = 0 } }
Test-Probe 'negative' @{ MaxDataverseEnvironments = -1 }
Test-Probe 'failon-bad' @{ FailOn = 'Bogus' }
Test-Probe 'profile-bad' @{ Profile = 'Fast' }
Test-Probe 'positional' @{} -Positional 'somefolder'
'@

$gateDriver = @'
param([string]$ScriptPath, [int]$Gaps = 7)
$env:PPCS_DOTSOURCE = '1'
. $ScriptPath -SkipDrift -FailOn High 3>$null
foreach ($t in 1, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.9" -Title 'Area check' -Status Pass }
for ($i = 1; $i -le $Gaps; $i++) { Add-Finding -Id "9.$i" -Title "Gap number $i" -Status Fail -Severity $(if ($i -le 2) { 'Critical' } else { 'High' }) }
$script:RunGate = Get-RunGate -Level 'High' -Overall (Get-OverallStats)
Exit-RunGate $script:RunGate
'@

# A person at a terminal is asked "Continue anyway?" when the inventory cannot be read; the driver answers for the person.
$askDriver = @'
param([string]$ScriptPath, [string]$Answer, [string]$Kind = '403')
$env:PPCS_DOTSOURCE = '1'
. $ScriptPath -SkipDrift 3>$null
$script:Ui.Interactive = $true
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'
$script:DriverAnswer = $Answer
function Read-Host { param($Prompt) [Console]::Out.WriteLine("PROMPT: $Prompt"); return $script:DriverAnswer }
$ok = ($Kind -eq 'empty')
$inv = @{ Envs = [pscustomobject]@{ Ok = $ok; Status = $(if ($ok) { 200 } else { [int]$Kind }) } }
Test-InventoryAccess -Inventory $inv -EnvMap @{}
Write-Output 'CONTINUED'
'@

$utf8 = New-Object System.Text.UTF8Encoding($false)
$harnessPath = Join-Path $WorkPath 'mock-run.ps1'
$probePath = Join-Path $WorkPath 'probe.ps1'
$gatePath = Join-Path $WorkPath 'gate-driver.ps1'
$askPath = Join-Path $WorkPath 'ask-driver.ps1'
[System.IO.File]::WriteAllText($harnessPath, $harness, $utf8)
[System.IO.File]::WriteAllText($probePath, $probe, $utf8)
[System.IO.File]::WriteAllText($gatePath, $gateDriver, $utf8)
[System.IO.File]::WriteAllText($askPath, $askDriver, $utf8)

# ---- the runs: every one is a separate process in a folder of its own (so a history folder, an output folder and PPCS-error.log never mix), started a few at a time.
# Standard input is closed, so a prompt could never wait for a keyboard, and the CI variables of the machine that runs this test are removed.
function Start-ChildRun {
    param($Spec)
    $dir = Join-Path $WorkPath $Spec.Name
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    if ($Spec.Setup) { & $Spec.Setup $dir }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $hostExe
    foreach ($a in @($Spec.Arguments)) { [void]$psi.ArgumentList.Add([string]$a) }
    $psi.WorkingDirectory = $dir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    foreach ($n in 'CI', 'TF_BUILD', 'GITHUB_ACTIONS', 'NO_COLOR', 'PPCS_DOTSOURCE', 'PPCS_ACCESS_TOKEN', 'MOCK_SIGNIN', 'MOCK_OPEN') { [void]$psi.Environment.Remove($n) }
    foreach ($k in @($Spec.Env.Keys)) { $psi.Environment[[string]$k] = [string]$Spec.Env[$k] }
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    return [pscustomobject]@{ Spec = $Spec; Process = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync(); Started = [DateTime]::UtcNow }
}

function Invoke-ChildRuns {
    param($Specs, [int]$Throttle, [int]$TimeoutSeconds = 300)
    $queue = New-Object System.Collections.Generic.Queue[object]
    foreach ($s in $Specs) { $queue.Enqueue($s) }
    $running = New-Object System.Collections.Generic.List[object]
    $done = @{}
    while ($queue.Count -gt 0 -or $running.Count -gt 0) {
        while ($queue.Count -gt 0 -and $running.Count -lt $Throttle) { $running.Add((Start-ChildRun $queue.Dequeue())) }
        foreach ($r in @($running.ToArray())) {
            $timedOut = (([DateTime]::UtcNow - $r.Started).TotalSeconds -gt $TimeoutSeconds)
            if ($timedOut -and -not $r.Process.HasExited) { try { $r.Process.Kill($true) } catch { Write-Verbose "Could not stop $($r.Spec.Name): $($_.Exception.Message)" } }
            if ($r.Process.HasExited -and $r.Out.IsCompleted -and $r.Err.IsCompleted) {
                $done[$r.Spec.Name] = [pscustomobject]@{
                    Name = $r.Spec.Name; Code = $r.Process.ExitCode; TimedOut = $timedOut; Seconds = [int]([DateTime]::UtcNow - $r.Started).TotalSeconds
                    Out = ([string]$r.Out.Result).Replace("`r`n", "`n"); Err = ([string]$r.Err.Result).Replace("`r`n", "`n"); Dir = (Join-Path $WorkPath $r.Spec.Name)
                }
                $r.Process.Dispose()
                if ($keepWork) {
                    [System.IO.File]::WriteAllText((Join-Path $done[$r.Spec.Name].Dir 'stdout.txt'), $done[$r.Spec.Name].Out)
                    [System.IO.File]::WriteAllText((Join-Path $done[$r.Spec.Name].Dir 'stderr.txt'), $done[$r.Spec.Name].Err)
                }
                [void]$running.Remove($r)
            }
        }
        [System.Threading.Thread]::Sleep(100)
    }
    return $done
}

$specs = New-Object System.Collections.ArrayList
function Add-Spec {
    param([string]$Name, [string[]]$Arguments, [hashtable]$Env = @{}, [scriptblock]$Setup)
    [void]$script:specs.Add(@{ Name = $Name; Arguments = $Arguments; Env = $Env; Setup = $Setup })
}
# A run of the whole script against the mocked network. -ThrowIn makes one function fail after the script is loaded; -BreakRedaction makes the redaction fail once findings exist.
function Add-MockRun {
    param([string]$Name, [string]$Scenario = 'pure', [hashtable]$Params = @{}, [hashtable]$Env = @{}, [string]$ThrowIn = '', [switch]$BreakRedaction, [int]$PendingPolls = 0, [scriptblock]$Setup)
    $json = $Params | ConvertTo-Json -Compress
    $userSetup = $Setup
    $encoding = $utf8
    $prepare = { param($dir) [System.IO.File]::WriteAllText((Join-Path $dir 'params.json'), $json, $encoding); if ($userSetup) { & $userSetup $dir } }.GetNewClosure()
    $arguments = @('-NoProfile', '-File', $harnessPath, '-ScriptPath', $ScriptPath, '-Scenario', $Scenario, '-ParamsFile', 'params.json', '-PendingPolls', "$PendingPolls")
    if ($ThrowIn) { $arguments += @('-ThrowIn', $ThrowIn) }
    if ($BreakRedaction) { $arguments += '-BreakRedaction' }
    Add-Spec -Name $Name -Arguments $arguments -Env $Env -Setup $prepare
}
function New-TestJwt {
    param([hashtable]$Claims)
    $b64 = { param([string]$t) [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($t)).TrimEnd('=').Replace('+', '-').Replace('/', '_') }
    return ('{0}.{1}.{2}' -f (& $b64 '{"alg":"none"}'), (& $b64 ($Claims | ConvertTo-Json -Compress)), 'c2ln')
}

$small = @{ OutputPath = 'run'; SkipDrift = $true; Format = 'Html' }
$oldFile = { param($dir) $d = Join-Path $dir 'run'; New-Item -ItemType Directory -Force -Path $d | Out-Null; [System.IO.File]::WriteAllText((Join-Path $d 'old.txt'), 'keep me', $utf8) }.GetNewClosure()
$jwtExpired = New-TestJwt @{ aud = 'https://api.powerplatform.com'; exp = 1; upn = $account; tid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35' }
$jwtOther = New-TestJwt @{ aud = 'https://graph.microsoft.com'; exp = 4102444800; upn = $account; tid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35' }
$direct = @('-NoProfile', '-File', $ScriptPath)

# a whole run with every format, the Dataverse checks and a history folder that holds nothing else
Add-MockRun 'rich' -Scenario rich -PendingPolls 1 -Params @{ OutputPath = 'run' }
# the outcomes
Add-MockRun 'pure' -Params $small
Add-MockRun 'offline' -Scenario offline-api -Params $small
Add-MockRun 'forbidden' -Scenario forbidden -Params $small
Add-MockRun 'unauthorized' -Scenario unauthorized -Params $small
# the modes and switches
Add-MockRun 'quiet' -Params ($small + @{ Quiet = $true; TenantId = '00000000-1111-2222-3333-444444444444' })
Add-MockRun 'verbose' -Params ($small + @{ Verbose = $true })
Add-MockRun 'quick' -Scenario rich -Params @{ OutputPath = 'run'; SkipDrift = $true; Profile = 'Quick'; FailOn = 'Low'; OpenReport = $true } -Env @{ MOCK_OPEN = 'fail' }
Add-MockRun 'open' -Scenario rich -Params @{ OutputPath = 'run'; SkipDrift = $true; Profile = 'Quick'; Format = 'Html,Docx'; OpenReport = $true }
# the sign-in failures
foreach ($mode in 'declined', 'wrongtenant', 'nointernet', 'expired') { Add-MockRun "signin-$mode" -Params $small -Env @{ MOCK_SIGNIN = $mode } }
# the output folder guard
Add-MockRun 'guard' -Params $small -Setup $oldFile
Add-MockRun 'force' -Params ($small + @{ Force = $true }) -Setup $oldFile
# an error after the findings exist
Add-MockRun 'throw-plain' -Scenario rich -ThrowIn 'Write-Report' -Params @{ OutputPath = 'run'; SkipDrift = $true; Profile = 'Quick' }
Add-MockRun 'throw-redact' -Scenario rich -ThrowIn 'Write-Report' -Params @{ OutputPath = 'run'; SkipDrift = $true; Profile = 'Quick'; Redact = $true }
Add-MockRun 'throw-broken' -Scenario rich -ThrowIn 'Write-Report' -BreakRedaction -Params @{ OutputPath = 'run'; SkipDrift = $true; Profile = 'Quick'; Redact = $true }
# the script itself, with no mock: what is refused before any call is made
Add-Spec 'bad-parent' -Arguments ($direct + @('-Format', 'Html,Docx', '-OutputPath', (Join-Path 'missing-parent' 'run'), '-SkipDrift'))
Add-Spec 'positional' -Arguments ($direct + @('somefolder'))
Add-Spec 'bad-tenant' -Arguments ($direct + @('-TenantId', 'admin@contoso.com', '-OutputPath', 'run'))
Add-Spec 'token-bad' -Arguments ($direct + @('-AuthMethod', 'Token', '-AccessToken', 'not-a-token-xyz', '-OutputPath', 'run', '-SkipDrift', '-Format', 'Html'))
Add-Spec 'map-without-redact' -Arguments ($direct + @('-RedactionMapPath', 'map.csv', '-OutputPath', 'run', '-SkipDrift', '-Format', 'Html'))
Add-Spec 'token-expired' -Arguments ($direct + @('-AuthMethod', 'Token', '-OutputPath', 'run', '-SkipDrift', '-Format', 'Html')) -Env @{ PPCS_ACCESS_TOKEN = $jwtExpired }
Add-Spec 'token-audience' -Arguments ($direct + @('-AuthMethod', 'Token', '-OutputPath', 'run', '-SkipDrift', '-Format', 'Html')) -Env @{ PPCS_ACCESS_TOKEN = $jwtOther }
# parameters, the gate lines and the question
Add-Spec 'probe' -Arguments @('-NoProfile', '-File', $probePath, '-ScriptPath', $ScriptPath)
Add-Spec 'gate-github' -Arguments @('-NoProfile', '-File', $gatePath, '-ScriptPath', $ScriptPath) -Env @{ GITHUB_ACTIONS = 'true' }
Add-Spec 'gate-devops' -Arguments @('-NoProfile', '-File', $gatePath, '-ScriptPath', $ScriptPath) -Env @{ TF_BUILD = 'True' }
Add-Spec 'gate-plain' -Arguments @('-NoProfile', '-File', $gatePath, '-ScriptPath', $ScriptPath)
Add-Spec 'ask-no' -Arguments @('-NoProfile', '-File', $askPath, '-ScriptPath', $ScriptPath, '-Answer', 'n', '-Kind', '403')
Add-Spec 'ask-enter' -Arguments @('-NoProfile', '-File', $askPath, '-ScriptPath', $ScriptPath, '-Answer', '', '-Kind', '403')
Add-Spec 'ask-yes' -Arguments @('-NoProfile', '-File', $askPath, '-ScriptPath', $ScriptPath, '-Answer', 'y', '-Kind', 'empty')

$throttle = [Math]::Max(1, [Math]::Min(4, [Environment]::ProcessorCount))
try {
    $runs = Invoke-ChildRuns -Specs $specs -Throttle $throttle

    # ---- what every run must have in common
    function Get-ConsoleText {
        param($Run)
        $i = $Run.Out.IndexOf('---- harness:')
        if ($i -ge 0) { return $Run.Out.Substring(0, $i) }
        return $Run.Out
    }
    function Find-Line {
        param([string[]]$Lines, [string]$Pattern)
        for ($i = 0; $i -lt $Lines.Count; $i++) { if ($Lines[$i] -match $Pattern) { return $i } }
        return -1
    }
    function Read-Summary {
        param($Run)
        $path = Join-Path $Run.Dir 'run\run-summary.json'
        if (-not (Test-Path -LiteralPath $path)) { return $null }
        return ([System.IO.File]::ReadAllText($path) | ConvertFrom-Json)
    }
    $driverRuns = 'probe', 'gate-github', 'gate-devops', 'gate-plain', 'ask-no', 'ask-enter', 'ask-yes'
    $bindingErrors = 'positional', 'bad-tenant'
    Assert-That ($runs.Count -eq $specs.Count) "Every run should have finished ($($runs.Count) of $($specs.Count))."
    foreach ($name in @($runs.Keys | Sort-Object)) {
        $r = $runs[$name]
        Assert-That (-not $r.TimedOut) "$name`: the run timed out."
        if ($name -in $driverRuns) { continue }
        # PowerShell's own refusal of a parameter (an error before the script starts) is colored by the host when it can; the script cannot change that.
        $text = $r.Out + "`n" + $r.Err
        if ($name -in $bindingErrors) { $text = [regex]::Replace($text, '\x1b\[[0-9;]*m', '') }
        Assert-Absent $name $text $leakPattern 'The console must hold no token, service response, call stack or color code'
        foreach ($n in $mockNames) { Assert-That ($text.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -lt 0) "$name`: the console must not hold '$n' (the name or ID of an environment, agent, app, flow or person)." }
        foreach ($m in [regex]::Matches($text, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}')) { Assert-That ($m.Value -eq $account) "$name`: the console may show only the account you signed in as, not '$($m.Value)'." }
        Assert-Absent $name $text '(?<!Service )\bUnavailable\b' 'One vocabulary: Not verified, never Unavailable'
        Assert-Absent $name $text '(?m)^\s*Done\.' 'A finished run says RESULT, not "Done."'
        Assert-Absent $name $text '(?m)^(?!Gate)[^\n]*\b(finding|check|fix|file|group|environment|agent|app|flow|step|call|gap)\(s\)' 'Plurals are written out, never "(s)"'
        Assert-Absent $name $text 'HTTP 200' 'An HTTP 200 is not a cause'
        if ($name -notin $bindingErrors) { Assert-That ($r.Err.Trim().Length -eq 0) "$name`: nothing should reach the error stream (got: $(Get-Snippet $r.Err))." }
        # The banner comes first in every run except -Quiet (which hides it), a refusal by PowerShell itself (the script has not started) and the throw-* runs (they load the script
        # without its first statement, the banner, and start the guarded run themselves).
        if ($name -notin $bindingErrors -and $name -ne 'quiet' -and -not $name.StartsWith('throw-')) {
            $first = @($r.Out -split "`n")
            Assert-That ($first[0] -match '^Invoke-PPCSReview \d+\.\d+\.\d+ - read-only review of Power Platform and Copilot Studio\.$') "$name`: the first line should be the banner (got '$($first[0])')."
            Assert-That ($first[1] -ceq 'It never changes your tenant. Not an official Microsoft product.') "$name`: the second line should say that the script never changes the tenant (got '$($first[1])')."
            Assert-That ($first[2] -match '^Started \d{2}:\d{2} \| PowerShell \S+( \| Profile: \w+)? \| Output: \S+') "$name`: the third line should give the start time, the PowerShell version and the output folder (got '$($first[2])')."
        }
        # A line that explains a choice or an error is wrapped to 100 columns. A step note can be longer (it is one sentence of the script), so only the blocks are held to it.
        foreach ($start in '^RESULT  ', '^FILES   ') {
            $blockLines = @($r.Out -split "`n")
            $i = Find-Line $blockLines $start
            if ($i -ge 0) {
                # The block ends where a warning, the gate lines or the harness lines begin (those are not part of it).
                $block = New-Object System.Collections.Generic.List[string]
                foreach ($l in $blockLines[$i..($blockLines.Count - 1)]) { if ($l -match '^(WARNING: |Gate |::error|##vso|---- harness:)') { break }; $block.Add($l) }
                Assert-That (@($block | Where-Object { $_.Length -gt 100 }).Count -eq 0) "$name`: no line from $($start.Trim('^ ')) on should be longer than 100 columns (longest: $((($block | Measure-Object -Property Length -Maximum).Maximum)))."
            }
        }
    }

    # ---- a whole run, with every format and the Dataverse checks
    $rich = $runs['rich']
    $t = $rich.Out
    $lines = @($t -split "`n")
    Assert-That ($rich.Code -eq 0) "rich: a review without -FailOn should exit with 0 (got $($rich.Code))."
    Assert-Present 'rich' $t "(?m)^Started \d{2}:\d{2} \| PowerShell \S+ \| Output: \.$([regex]::Escape($sep))run$" 'The Started line should name the output folder as the person typed it'
    Assert-Absent 'rich' $t '(?m)^  Using the checklist' 'The checklist line is for a checklist that you chose or changed, not for the one built in'
    Assert-Present 'rich' $t '(?m)^\nSign in\n  1\. Open   https://microsoft\.com/devicelogin\n  2\. Enter  H7QK9XZ2F\n  3\. Sign in as an administrator of the tenant you want to review\.\n  The code expires at \d{2}:\d{2}\. Press Ctrl\+C to cancel\.\n  Signed in as admin@contoso\.onmicrosoft\.com\n  Tenant    contoso\.onmicrosoft\.com \(5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35\)\n' 'The sign-in block: three steps, the expiry time, who signed in and the tenant'
    Assert-Present 'rich' $t '(?m)^  Found 6 environments, 3 agents, 2 apps, 1 flow, 0 Power Pages sites \(\d+\.\d s\)$' 'The inventory line should give counts and time, with the plural right'
    $plan = [regex]::Match($t, '(?m)^  Plan: (\d+) steps\. Skipped by switch: none\.$')
    Assert-That $plan.Success "rich: the plan line should give the number of steps and what a switch left out. Output: $(Get-Snippet $t)"
    $total = if ($plan.Success) { [int]$plan.Groups[1].Value } else { 0 }
    $stepLines = @($lines | Where-Object { $_ -match '^\[\s*\d+/\d+\] ' })
    Assert-That ($stepLines.Count -eq $total -and $total -ge 25) "rich: the plan says $total steps and $($stepLines.Count) step lines were printed."
    $number = 0
    foreach ($l in $stepLines) {
        $number++
        $m = [regex]::Match($l, '^\[\s*(\d+)/(\d+)\] ([A-Z]\S.*?) \.\.\. (no findings|\d+ findings?)(, \d+ not verified)?, (\d+\.\d s|\d+ s|\d+m \d{2}s)$')
        Assert-That ($m.Success -and [int]$m.Groups[1].Value -eq $number -and [int]$m.Groups[2].Value -eq $total) "rich: step line $number should read '[n/$total] Label ... k findings, m not verified, time' (got '$l')."
    }
    Assert-That ($stepLines.Count -gt 0 -and $stepLines[0] -match '^\[ 1/\d+\] ') 'rich: the step numbers should be padded to the width of the total.'
    Assert-Present 'rich' $t '(?m)^\[ ?\d+/\d+\] Managed Environment settings \.\.\. 1 finding, 1 not verified, ' 'A step with one finding says "1 finding" and counts what was not verified'
    Assert-Present 'rich' $t '(?m)^  \d+ of \d+ calls? failed: [^\n]+\.$' 'A step in which calls failed says how many and why, in one line'
    Assert-Present 'rich' $t 'Permission denied \(403\) x\d+' 'The failed-call line names the cause with a count'
    Assert-Present 'rich' $t 'Dataverse checks read 5 of 6 environments; 1 refused or did not answer \(HTTP 403 x1\), so that environment is not covered\.' 'The Dataverse closing line should count the environments that refused'
    Assert-Present 'rich' $t '(?m)^  \d+ findings in [^:\n]+: \d+ fail, \d+ warning, \d+ pass, \d+ info, \d+ not verified\.$' 'The totals line after the steps'
    Assert-Present 'rich' $t '(?m)^  Word report written: about \d+ pages?, \d+ tables?, \d+ KB, in \d+ s\.$' 'The Word line says what was written'
    Assert-Present 'rich' $t '(?m)^  PowerPoint deck written: \d+ slides?, \d+ tables?, \d+ KB, in \d+ s\.$' 'The PowerPoint line says what was written'
    $resultIndex = Find-Line $lines '^RESULT  '
    Assert-That ($resultIndex -ge 0 -and $lines[$resultIndex] -match '^RESULT  INCOMPLETE - ') "rich: a run with Critical or High checks that were not verified should say INCOMPLETE (got '$(if ($resultIndex -ge 0) { $lines[$resultIndex] })')."
    Assert-Present 'rich' $t '(?m)^        Maturity: [A-Za-z ]+ \(\d+%\)' 'The result gives the maturity'
    Assert-Present 'rich' $t "(?m)^        Output folder: \.$([regex]::Escape($sep))run$" 'The result names the output folder once'
    Assert-Present 'rich' $t '(?m)^  Most urgent\n    (Critical|High|Medium|Low) +\d+\.\d+ +\S[^\n]*\n    (Critical|High|Medium|Low) +\d+\.\d+ +\S[^\n]*\n    (Critical|High|Medium|Low) +\d+\.\d+ +\S' 'Most urgent lists three gaps by severity, ID and title'
    Assert-Present 'rich' $t '(?m)^  Not verified: \d+ findings? in \d+ groups?\. [^\n]+\n    1\. [^\n]+' 'The Not verified groups are numbered, each with its cause and an action'
    $filesIndex = Find-Line $lines '^FILES   '
    Assert-That ($filesIndex -gt $resultIndex) 'rich: the FILES block follows the RESULT block.'
    Assert-Present 'rich' $t "(?m)^FILES   \.$([regex]::Escape($sep))run    \(finished in [^)]+\)$" 'The FILES header names the folder once and the time'
    if ($filesIndex -ge 0) {
        $files = Get-Flat ((@($lines[$filesIndex..($lines.Count - 1)]) | Where-Object { $_ -notmatch '^---- harness:' }) -join "`n")
        $position = -1
        foreach ($item in 'report.html - open this first', 'executive-overview.html - one page for leaders', 'report.docx, report.pptx - the Word report and the PowerPoint deck', 'workitems-azure-devops.csv, workitems-jira.csv, owner-outreach.csv - hand-off', 'findings.csv, findings.json, run-summary.json, api-log.csv - the data behind the report', "evidence$sep - one CSV", 'History: first run for this tenant', 'This folder holds tenant data') {
            $at = $files.IndexOf($item, [StringComparison]::Ordinal)
            Assert-That ($at -gt $position) "rich: the FILES block should list '$item' after the entry before it."
            if ($at -gt $position) { $position = $at }
        }
        Assert-That ($files.Contains('Share only a copy made with -Redact')) 'rich: the FILES block should say that the folder holds tenant data and how to share a copy.'
    }
    foreach ($f in 'report.html', 'executive-overview.html', 'report.docx', 'report.pptx', 'findings.csv', 'findings.json', 'run-summary.json', 'api-log.csv') { Assert-That (Test-Path -LiteralPath (Join-Path $rich.Dir "run$sep$f")) "rich: the FILES block names $f, so it should exist." }
    $summary = Read-Summary $rich
    Assert-That ($summary -and $summary.Outcome.Class -eq 'INCOMPLETE' -and @($summary.Outcome.Reasons).Count -gt 0) 'rich: run-summary.json should record the outcome (INCOMPLETE) with its reasons.'
    Assert-That ($summary -and $summary.Parameters.Profile -eq 'Standard') 'rich: run-summary.json should record the profile (Standard).'
    Assert-That ($summary -and $summary.Gate.PSObject.Properties.Name -contains 'Findings' -and @($summary.Gate.Findings).Count -eq 0 -and -not $summary.Gate.Enabled) 'rich: the Gate block should carry an empty Findings array when -FailOn is off.'
    $report = [System.IO.File]::ReadAllText((Join-Path $rich.Dir "run${sep}report.html"))
    Assert-That ($report -match '<td>Profile</td>\s*<td>Standard</td>') 'rich: the report should list the profile under Run parameters.'

    # ---- the outcomes
    $r = $runs['pure']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 0) "pure: an empty tenant exits with 0 without -FailOn (got $($r.Code))."
    Assert-Present 'pure' $t '(?m)^WARNING: The inventory is empty \(0 environments\), so most checks have nothing to look at\. Usual causes:$' 'An empty inventory should print a WARNING block'
    Assert-That ($flat.Contains('The account lacks the Power Platform Administrator role, or the role is eligible through PIM and not activated yet')) 'pure: the empty-inventory warning should name the role and PIM.'
    Assert-That ($flat.Contains('run again with -TenantId <domain>')) 'pure: the empty-inventory warning should name the wrong-tenant cause and -TenantId.'
    Assert-Absent 'pure' $t 'Continue anyway\?' 'A run that is not at a terminal is never asked a question'
    Assert-Present 'pure' $t '(?m)^RESULT  NOT RELIABLE - the inventory was empty' 'An empty inventory makes the result NOT RELIABLE'
    Assert-Present 'pure' $t '(?m)^        Score for reference only: ' 'The score of an unreliable result is for reference only'
    $summary = Read-Summary $r
    Assert-That ($summary -and $summary.Outcome.Class -eq 'NOT RELIABLE' -and $summary.Scores.Provisional -eq $true) 'pure: run-summary.json should say NOT RELIABLE and the score should be provisional.'

    $r = $runs['offline']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 0) "offline: the exit code does not change with the outcome (got $($r.Code))."
    Assert-That ($flat -match 'RESULT FAILED - \d+ of \d+ calls got no answer: check your internet connection, proxy or VPN') 'offline: a run in which most calls got no answer is FAILED and says to check the connection.'
    Assert-Absent 'offline' $t '(?m)^        (Maturity|Score for reference only):' 'A run that read nothing shows no score'
    Assert-That ($flat.Contains('No score is shown because nothing was read.')) 'offline: the result should say why there is no score.'
    Assert-That ((Read-Summary $r).Outcome.Class -eq 'FAILED') 'offline: run-summary.json should say FAILED.'

    $r = $runs['forbidden']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 0) "forbidden: the exit code does not change with the outcome (got $($r.Code))."
    Assert-That ($flat.Contains('WARNING: Cannot read the Power Platform inventory (HTTP 403).')) 'forbidden: a refused inventory should print the 403 warning.'
    Assert-That ($flat.Contains('Power Platform Administrator role, assigned to the user directly') -and $flat.Contains('Privileged Identity Management (PIM), activate it') -and $flat.Contains('Check that this is the tenant you meant: contoso.onmicrosoft.com (5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35).')) 'forbidden: the 403 advice should name the role, the PIM activation and the tenant.'
    Assert-That ($flat -match 'RESULT NOT RELIABLE - the Power Platform inventory was refused \(HTTP 403\)') 'forbidden: the result should be NOT RELIABLE.'
    Assert-Absent 'forbidden' $t 'rejected the sign-in token' 'A missing role is not a rejected token'
    Assert-Absent 'forbidden' $t 'Continue anyway\?' 'A run that is not at a terminal is never asked a question'

    $r = $runs['unauthorized']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($flat.Contains('WARNING: The Power Platform API rejected the sign-in token (HTTP 401)')) 'unauthorized: a rejected token should print the 401 warning.'
    Assert-That ($flat.Contains('sign in with an account of the tenant you want to review (-TenantId)')) 'unauthorized: the 401 advice is to sign in again with an account of the tenant.'
    Assert-Absent 'unauthorized' $t 'Privileged Identity Management|PIM' 'A rejected token is not a role problem, so the 401 advice does not talk about roles'
    Assert-That ($flat -match 'RESULT NOT RELIABLE - the Power Platform inventory was refused \(HTTP 401\)') 'unauthorized: the result should be NOT RELIABLE.'

    # ---- the modes and switches
    $r = $runs['quiet']; $t = $r.Out
    Assert-That ($r.Code -eq 0) "quiet: exit code 0 expected (got $($r.Code))."
    Assert-Present 'quiet' $t '(?m)^  1\. Open   https://microsoft\.com/devicelogin$' 'The sign-in steps are shown with -Quiet: the run cannot go on without them'
    Assert-Present 'quiet' $t '(?m)^  2\. Enter  H7QK9XZ2F$' 'The sign-in code is shown with -Quiet'
    Assert-Present 'quiet' $t '(?m)^WARNING: You asked for tenant 00000000-1111-2222-3333-444444444444, but this sign-in is for tenant 5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35\.' 'A tenant that is not the one you asked for is a warning, shown with -Quiet'
    Assert-Present 'quiet' $t '(?m)^WARNING: The inventory is empty' 'Warnings are shown with -Quiet'
    Assert-Present 'quiet' $t '(?m)^RESULT  NOT RELIABLE - ' 'The result is shown with -Quiet'
    Assert-Present 'quiet' $t "(?m)^        Output folder: \.$([regex]::Escape($sep))run$" 'The output folder is shown with -Quiet'
    foreach ($p in '^Invoke-PPCSReview ', '^Started ', '^Sign in$', 'Signed in as', '^Read the tenant$', '^  Found ', '^  Plan:', '^Run the checks$', '^\[\s*\d+/\d+\]', '^FILES ', '^Write the reports$', '  Writing ') { Assert-Absent 'quiet' $t "(?m)$p" '-Quiet should print only warnings, errors, the sign-in steps and the result' }

    $r = $runs['verbose']; $t = $r.Out
    $callLines = @(@($t -split "`n") | Where-Object { $_ -match '^VERBOSE: (GET|POST|PUT|PATCH|DELETE) [a-z0-9.-]+/\S* (\d{3}|no response) \d+ ms$' })
    $logRows = @(Import-Csv -LiteralPath (Join-Path $r.Dir "run${sep}api-log.csv"))
    Assert-That ($callLines.Count -gt 10 -and $callLines.Count -eq $logRows.Count) "verbose: -Verbose should print one line for every API call ($($callLines.Count) lines for $($logRows.Count) calls in api-log.csv)."
    Assert-That (@($callLines | Where-Object { $_ -match '\?|api-version|skiptoken' }).Count -eq 0) 'verbose: a -Verbose call line carries no query string.'

    $r = $runs['quick']; $t = $r.Out; $flat = Get-Flat $t; $lines = @($t -split "`n")
    Assert-That ($r.Code -eq 2) "quick: -FailOn Low with open gaps should exit with 2 although the report could not be opened (got $($r.Code))."
    Assert-Present 'quick' $t "(?m)^Started \d{2}:\d{2} \| PowerShell \S+ \| Profile: Quick \| Output: \.$([regex]::Escape($sep))run$" 'The Started line shows a profile that is not Standard'
    Assert-Present 'quick' $t '(?m)^  Plan: \d+ steps \(profile Quick\)\. Skipped by switch: -SkipDataverse, -SkipDeepScan, -SkipUsage, -SkipHandoff, -SkipDrift\.$' 'The plan line shows the profile and every switch that left something out (the profile ones and the one given)'
    Assert-Absent 'quick' $t '(?m)^\[\s*\d+/\d+\] (Dataverse|Usage and adoption)' 'The Quick profile skips the Dataverse and usage steps'
    Assert-That ((Test-Path -LiteralPath (Join-Path $r.Dir "run${sep}report.html")) -and -not (Test-Path -LiteralPath (Join-Path $r.Dir "run${sep}report.docx")) -and -not (Test-Path -LiteralPath (Join-Path $r.Dir "run${sep}report.pptx")) -and -not (Test-Path -LiteralPath (Join-Path $r.Dir "run${sep}workitems-jira.csv"))) 'quick: the Quick profile writes the HTML report only, and no hand-off files.'
    Assert-Present 'quick' $t '(?m)^WARNING: The report could not be opened: ' 'A report that cannot be opened is a warning, not an error'
    $gateAt = Find-Line $lines '^Gate \(-FailOn Low\): FAILED\. \d+ open gap\(s\) at Low or higher'
    Assert-That ($gateAt -ge 0) "quick: the gate line should say FAILED. Output: $(Get-Snippet $t)"
    if ($gateAt -ge 0) {
        $gapLines = @($lines[($gateAt + 1)..($lines.Count - 1)] | Where-Object { $_ -match '^  (Critical|High|Medium|Low) +\d+\.\d+ +\S' })
        Assert-That ($gapLines.Count -eq 5) "quick: the gate line should be followed by the 5 most urgent gaps (got $($gapLines.Count))."
        Assert-Present 'quick' $t '(?m)^  \.\.\. and \d+ more \(see the report, and Gate in run-summary\.json\)\.$' 'The gate lines say how many more gaps there are'
    }
    $summary = Read-Summary $r
    Assert-That ($summary -and $summary.Parameters.Profile -eq 'Quick') 'quick: run-summary.json should record the profile (Quick).'
    Assert-That ($summary -and @($summary.Gate.Findings).Count -eq $summary.Gate.OpenGaps -and $summary.Gate.OpenGaps -gt 5 -and $summary.Gate.Findings[0].Id -and $summary.Gate.Findings[0].Severity -and $summary.Gate.Findings[0].Title) 'quick: Gate.Findings in run-summary.json should list every gap that counted, with ID, severity and title.'

    $r = $runs['open']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 0) "open: exit code 0 expected (got $($r.Code))."
    $opened = @(@($t -split "`n") | Where-Object { $_ -match '^     \S' })
    Assert-That ($opened.Count -eq 1 -and $opened[0].Trim().EndsWith("report.html")) "open: -OpenReport opens report.html only, not every file (opened: $($opened -join ', '))."
    Assert-That ((Test-Path -LiteralPath (Join-Path $r.Dir "run${sep}report.docx")) -and -not (Test-Path -LiteralPath (Join-Path $r.Dir "run${sep}report.pptx"))) 'open: an explicit -Format wins over the Quick profile.'
    Assert-That ($flat.Contains('report.docx - the Word report, to edit')) 'open: the FILES block lists the Word report.'

    # ---- the sign-in failures: ERROR, Try and Details, no stack, no response, no token
    $signinCases = [ordered]@{
        'signin-declined'    = @('The sign-in was declined or not completed.', 'choose Continue when Microsoft asks you to approve the sign-in')
        'signin-wrongtenant' = @('Microsoft sign-in could not find the tenant.', '-TenantId must be a domain such as contoso.onmicrosoft.com or a tenant ID (a GUID), not an e-mail address or a URL.')
        'signin-nointernet'  = @('Cannot reach login.microsoftonline.com or the Power Platform API.', 'Check your internet connection, proxy and VPN, then run the script again.')
        'signin-expired'     = @('The sign-in code expired before the sign-in was finished.', 'finish the sign-in within the time it shows')
    }
    foreach ($name in $signinCases.Keys) {
        $r = $runs[$name]; $t = $r.Out; $flat = Get-Flat $t
        Assert-That ($r.Code -eq 1) "$name`: a failed sign-in exits with 1 (got $($r.Code))."
        Assert-That ($flat.Contains("ERROR $($signinCases[$name][0])")) "$name`: the ERROR line should say '$($signinCases[$name][0])'. Output: $(Get-Snippet $t)"
        Assert-That ($flat.Contains($signinCases[$name][1])) "$name`: the Try line should say '$($signinCases[$name][1])'."
        Assert-Present $name $t '(?m)^Try     \S' 'The Try line'
        $errorAt = Find-Line @($t -split "`n") '^ERROR   '
        Assert-That ($errorAt -ge 0 -and @(@($t -split "`n")[$errorAt..(@($t -split "`n").Count - 1)] | Where-Object { $_.Length -gt 100 }).Count -eq 0) "$name`: the ERROR, Try and Details lines should fit in 100 columns."
        Assert-That ($flat -match 'Details Run the script again with -Verbose to see where it stopped\. The call stack is in \.[\\/]PPCS-error\.log\.') "$name`: the Details line should point to -Verbose and to the log. Output: $(Get-Snippet $t)"
        Assert-Absent $name $t '(?m)^(RESULT|FILES)' 'A run that stopped has no result'
        Assert-That (-not (Test-Path -LiteralPath (Join-Path $r.Dir 'run'))) "$name`: the empty output folder that this run created should be removed again."
        $log = Join-Path $r.Dir 'PPCS-error.log'
        Assert-That ((Test-Path -LiteralPath $log) -and ([System.IO.File]::ReadAllText($log) -match 'Call stack:')) "$name`: the call stack should be in PPCS-error.log."
        if (Test-Path -LiteralPath $log) { Assert-Absent $name ([System.IO.File]::ReadAllText($log)) 'eyJ[A-Za-z0-9_-]{8,}|mock-device-code|error_description|Trace ID' 'PPCS-error.log must hold no token or service response' }
    }

    # ---- the output folder guard
    $r = $runs['guard']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 1) "guard: a folder that already holds files is refused with exit code 1 (got $($r.Code))."
    Assert-That ($flat.Contains('ERROR The output folder already contains 1 file. Use a new folder, or -Force to reuse it (files from an earlier run may remain).')) "guard: the message should name the count and -Force. Output: $(Get-Snippet $t)"
    Assert-That ($flat.Contains('Try Give -OutputPath a folder that does not exist yet, or add -Force.')) 'guard: the Try line should say what to do.'
    Assert-That ($flat.Contains('Details This is a mistake in the input, so there is no call stack to read. Your tenant was not changed.')) 'guard: the Details line should say that this is a mistake in the input.'
    Assert-That ((@(Get-ChildItem -LiteralPath (Join-Path $r.Dir 'run') -Recurse -File).Count -eq 1) -and ([System.IO.File]::ReadAllText((Join-Path $r.Dir "run${sep}old.txt")) -eq 'keep me')) 'guard: nothing is written to the folder that was refused, and its file is untouched.'
    Assert-Absent 'guard' $t 'Sign in|device' 'The guard comes before the sign-in, so a mistyped folder costs no sign-in'
    Assert-Absent 'guard' $t 'PPCS-error\.log' 'A mistake in an input needs no call stack, so there is no log'
    $r = $runs['force']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 0) "force: -Force reuses the folder (exit code $($r.Code))."
    Assert-That ($flat.Contains("WARNING: Reusing the output folder (-Force): it already holds 1 file, and they stay.")) "force: -Force should warn that the files of an earlier run stay. Output: $(Get-Snippet $t)"
    Assert-That ((Test-Path -LiteralPath (Join-Path $r.Dir "run${sep}old.txt")) -and (Test-Path -LiteralPath (Join-Path $r.Dir "run${sep}report.html"))) 'force: the earlier file stays and the run writes its report next to it.'

    # ---- an error after the findings exist: what the run found is saved, and the exit code is 1
    $r = $runs['throw-plain']; $t = $r.Out; $flat = Get-Flat $t
    $partial = Join-Path $r.Dir "run${sep}partial"
    Assert-That ($r.Code -eq 1) "throw-plain: an error that stops the run exits with 1 (got $($r.Code))."
    Assert-That ($flat.Contains('ERROR Simulated failure in Write-Report')) "throw-plain: the ERROR line should give the cause. Output: $(Get-Snippet $t)"
    $saved = [regex]::Match($t, "(?m)^Interrupted: (\d+) findings saved to \.$([regex]::Escape($sep))run$([regex]::Escape($sep))partial$")
    Assert-That $saved.Success "throw-plain: a stopped run should say 'Interrupted: N findings saved to <folder>\partial'. Output: $(Get-Snippet $t)"
    foreach ($f in 'api-log.csv', 'findings-partial.json', 'INCOMPLETE.txt') { Assert-That (Test-Path -LiteralPath (Join-Path $partial $f)) "throw-plain: $f should be saved under partial." }
    $partialJson = if (Test-Path -LiteralPath (Join-Path $partial 'findings-partial.json')) { [System.IO.File]::ReadAllText((Join-Path $partial 'findings-partial.json')) } else { '' }
    if ($saved.Success -and $partialJson) { Assert-That (@($partialJson | ConvertFrom-Json).Count -eq [int]$saved.Groups[1].Value) 'throw-plain: the number in the Interrupted line should be the number of findings saved.' }
    Assert-That ($partialJson -match 'Finance Prod|HR Prod|Alice Dev|Contoso \(default\)|11111111-0000') 'throw-plain: an unredacted partial save keeps the names (so the -Redact check below means something).'
    $note = if (Test-Path -LiteralPath (Join-Path $partial 'INCOMPLETE.txt')) { [System.IO.File]::ReadAllText((Join-Path $partial 'INCOMPLETE.txt')) } else { '' }
    Assert-That ($note -match 'did not finish' -and $note -match 'Redacted: no' -and $note -match 'do not use them for a decision') 'throw-plain: INCOMPLETE.txt should say the folder is incomplete.'
    Assert-That (Test-Path -LiteralPath (Join-Path $r.Dir "run${sep}PPCS-error.log")) 'throw-plain: with findings in the output folder, the error log is written next to them.'

    $r = $runs['throw-redact']; $t = $r.Out
    $partial = Join-Path $r.Dir "run${sep}partial"
    Assert-That ($r.Code -eq 1) "throw-redact: exit code 1 expected (got $($r.Code))."
    Assert-Present 'throw-redact' $t '(?m)^Interrupted: \d+ findings saved to ' 'throw-redact: the redacted partial save should be announced'
    foreach ($f in 'api-log.csv', 'findings-partial.json', 'INCOMPLETE.txt') {
        $p = Join-Path $partial $f
        Assert-That (Test-Path -LiteralPath $p) "throw-redact: $f should be saved under partial."
        if (Test-Path -LiteralPath $p) {
            $content = [System.IO.File]::ReadAllText($p)
            foreach ($n in $mockNames + @($account)) { Assert-That ($content.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -lt 0) "throw-redact: $f under partial must not hold '$n' when -Redact is on." }
        }
    }
    Assert-That ((Test-Path -LiteralPath (Join-Path $partial 'INCOMPLETE.txt')) -and ([System.IO.File]::ReadAllText((Join-Path $partial 'INCOMPLETE.txt')) -match 'Redacted: yes')) 'throw-redact: INCOMPLETE.txt should say the files are redacted.'
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $r.Dir "run${sep}PPCS-error.log")) -and (Test-Path -LiteralPath (Join-Path $r.Dir 'PPCS-error.log'))) 'throw-redact: with -Redact the error log stays out of the output folder that is meant to be shared.'

    $r = $runs['throw-broken']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 1) "throw-broken: exit code 1 expected (got $($r.Code))."
    Assert-That ($flat.Contains('WARNING: The partial results could not be saved: Simulated redaction failure')) "throw-broken: when the redaction cannot be prepared the console says so. Output: $(Get-Snippet $t)"
    Assert-That (@(Get-ChildItem -LiteralPath (Join-Path $r.Dir 'run') -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'PPCS-error.log' }).Count -eq 0) 'throw-broken: with -Redact nothing unredacted is written when the redaction cannot be prepared.'

    # ---- the script itself, with nothing mocked: what is refused before any call is made
    $r = $runs['bad-parent']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 1) "bad-parent: exit code 1 expected (got $($r.Code))."
    Assert-That ($flat -match 'ERROR The parent folder of -OutputPath was not found: ') "bad-parent: a missing parent folder is named. Output: $(Get-Snippet $t)"
    Assert-That ($flat.Contains('Try Create that folder first')) 'bad-parent: the Try line should say what to do.'
    Assert-That ((@($t -split "`n")[0]) -match '^Invoke-PPCSReview ' -and -not (Test-Path -LiteralPath (Join-Path $r.Dir 'missing-parent'))) 'bad-parent: -Format Html,Docx is accepted through -File, the banner comes first and no folder is created.'

    $r = $runs['positional']; $t = $r.Out + $r.Err
    Assert-That ($r.Code -ne 0 -and $t -match 'positional parameter cannot be found that accepts argument ''somefolder''') "positional: an unnamed argument is refused (PositionalBinding = `$false), not taken as a parameter. Output: $(Get-Snippet $t)"
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $r.Dir 'somefolder')) -and @(Get-ChildItem -LiteralPath $r.Dir -Directory).Count -eq 0) 'positional: nothing is created.'

    $r = $runs['bad-tenant']; $t = $r.Out + $r.Err; $flat = Get-Flat $t
    Assert-That ($r.Code -ne 0 -and $flat.Contains('-TenantId takes a domain such as contoso.onmicrosoft.com or a tenant ID (a GUID), not an e-mail address.')) "bad-tenant: an e-mail address as -TenantId is refused with a sentence. Output: $(Get-Snippet $t)"
    Assert-Absent 'bad-tenant' $t 'admin@contoso\.com|ValidationMetadataException|ParameterBindingValidationException' 'The refusal does not echo the value or show a type name'
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $r.Dir 'run'))) 'bad-tenant: nothing is created.'

    $r = $runs['map-without-redact']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 1 -and $flat.Contains('ERROR -RedactionMapPath needs -Redact.') -and $flat.Contains('Try Run again with -Redact, or leave -RedactionMapPath out.')) "map-without-redact: a mistake in -RedactionMapPath is a sentence and an action, found before the sign-in. Output: $(Get-Snippet $t)"
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $r.Dir 'PPCS-error.log')) -and $t -notmatch 'Sign in') 'map-without-redact: an input mistake needs no log, and comes before the sign-in.'
    $r = $runs['token-bad']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 1 -and $flat.Contains('ERROR The access token is not valid: a token is a JWT, three parts separated by dots.')) "token-bad: a token that is not a JWT is refused before any call. Output: $(Get-Snippet $t)"
    Assert-That ($flat.Contains('Try Get a new token for https://api.powerplatform.com')) 'token-bad: the Try line says how to get a token.'
    Assert-Absent 'token-bad' $t 'not-a-token-xyz' 'The token is never printed'
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $r.Dir 'PPCS-error.log'))) 'token-bad: a mistake in an input needs no log.'
    $r = $runs['token-expired']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 1 -and $flat.Contains('ERROR The access token has expired (it was valid until 1970-01-01 00:00 UTC).')) "token-expired: an expired token is refused with the time it was valid until. Output: $(Get-Snippet $t)"
    Assert-That (-not $t.Contains($jwtExpired)) 'token-expired: the token is never printed.'
    $r = $runs['token-audience']; $t = $r.Out; $flat = Get-Flat $t
    Assert-That ($r.Code -eq 1 -and $flat.Contains('ERROR The access token is for another service (audience https://graph.microsoft.com), not for the Power Platform API (api.powerplatform.com).')) "token-audience: a token for another service is refused. Output: $(Get-Snippet $t)"
    Assert-That (-not $t.Contains($jwtOther)) 'token-audience: the token is never printed.'

    # ---- parameters: profiles, the list for -Format, the ranges and the validation messages
    $probeRows = @{}
    foreach ($l in @($runs['probe'].Out -split "`n" | Where-Object { $_.StartsWith('{') })) { $o = $l | ConvertFrom-Json; $probeRows[$o.Name] = $o }
    Assert-That ($probeRows.Count -ge 30) "probe: every parameter case should report (got $($probeRows.Count)). Output: $(Get-Snippet $runs['probe'].Out)"
    $state = { param($n) $probeRows[$n].State }
    $d = & $state 'default'
    Assert-That ($d.Profile -eq 'Standard' -and -not $d.SkipDataverse -and -not $d.SkipUsage -and -not $d.UseAdminModules -and $d.EvidenceRowLimit -eq 500 -and (@($d.Format) -join ',') -eq 'All') 'probe: the Standard profile changes nothing.'
    $q = & $state 'quick'
    Assert-That ($q.Profile -eq 'Quick' -and $q.SkipDataverse -and $q.SkipDeepScan -and $q.SkipUsage -and $q.SkipHandoff -and (@($q.Format) -join ',') -eq 'Html' -and -not $q.UseAdminModules) 'probe: Quick = -SkipDataverse -SkipDeepScan -SkipUsage -SkipHandoff -Format Html.'
    $qe = & $state 'quick-explicit'
    Assert-That ($qe.SkipDataverse -and -not $qe.SkipUsage -and -not $qe.SkipHandoff -and (@($qe.Format) -join ',') -eq 'Html,Docx') 'probe: a parameter you give always wins over the profile (-SkipUsage:$false, -SkipHandoff:$false, -Format Html,Docx).'
    $dp = & $state 'deep'
    Assert-That ($dp.Profile -eq 'Deep' -and $dp.UseAdminModules -and $dp.EvidenceRowLimit -eq 2000 -and -not $dp.SkipDataverse) 'probe: Deep = Standard plus -UseAdminModules and -EvidenceRowLimit 2000.'
    $de = & $state 'deep-explicit'
    Assert-That ($de.EvidenceRowLimit -eq 100 -and -not $de.UseAdminModules) 'probe: -EvidenceRowLimit and -UseAdminModules:$false win over the Deep profile.'
    Assert-That ((@((& $state 'format-list').Format) -join ',') -eq 'Html,Docx' -and (@((& $state 'format-array').Format) -join ',') -eq 'Html,Pptx') 'probe: -Format takes a comma list (as -File passes it) and an array.'
    Assert-That ((@((& $state 'format-pdf').Format) -join ',') -eq 'Html,Pdf' -and (@((& $state 'format-all-pdf').Format) -join ',') -eq 'All,Pdf') 'probe: -Format takes Pdf, alone or with the other formats (it is opt-in).'
    Assert-That (-not $probeRows['format-bad'].Ok -and $probeRows['format-bad'].Message -match "-Format takes All, Html, Docx, Pptx or Pdf.*'Rtf' is not one of them") 'probe: a format that does not exist is refused with the allowed values, Pdf included.'
    Assert-That (-not $probeRows['pdf-size-bad'].Ok -and $probeRows['pdf-size-bad'].Message -match 'PdfPageSize' -and -not $probeRows['pdf-timeout-bad'].Ok -and $probeRows['pdf-timeout-bad'].Message -match 'PdfTimeoutSec') 'probe: -PdfPageSize takes Letter or A4 and -PdfTimeoutSec takes 10 to 86400 seconds.'
    Assert-That (-not $probeRows['tenant-email'].Ok -and $probeRows['tenant-email'].Message -match 'not an e-mail address\. Use the part after the @\.' -and -not $probeRows['tenant-url'].Ok -and $probeRows['tenant-url'].Message -match 'not a URL\.') 'probe: -TenantId refuses an e-mail address and a URL with a sentence that says what to give.'
    Assert-That ($probeRows['tenant-domain'].Ok -and $probeRows['tenant-guid'].Ok) 'probe: -TenantId takes a domain and a GUID.'
    Assert-That (-not $probeRows['client-bad'].Ok -and $probeRows['client-bad'].Message -match '-ClientId takes the application \(client\) ID of an app registration: a GUID' -and $probeRows['client-ok'].Ok) 'probe: -ClientId takes a GUID and refuses anything else with a sentence.'
    foreach ($n in 'TopN', 'StaleDays', 'UsageLookbackDays', 'MaxAgentComponentsPerEnvironment', 'MaxFlowDefinitionsPerEnvironment', 'MaxTeamsPerEnvironment', 'EvidenceRowLimit', 'ApiTimeoutSec') {
        Assert-That (-not $probeRows["zero-$n"].Ok -and $probeRows["zero-$n"].Message -match "parameter '$n'") "probe: -$n 0 would read nothing or wait for nothing, so it is refused."
    }
    foreach ($n in 'MaxDataverseEnvironments', 'MaxEnvironmentSettingsCalls', 'MaxEntitlementEnvironments', 'MaxAppSharingEnvironments', 'FlowRunSampleLimit', 'DefaultEnvironmentAssetWarnThreshold') {
        Assert-That ($probeRows["zero-$n"].Ok) "probe: -$n 0 means no limit (or none), so it is accepted."
    }
    Assert-That (-not $probeRows['negative'].Ok -and -not $probeRows['failon-bad'].Ok -and -not $probeRows['profile-bad'].Ok) 'probe: a negative limit, an unknown -FailOn and an unknown -Profile are refused.'
    Assert-That (-not $probeRows['positional'].Ok -and $probeRows['positional'].Message -match 'positional parameter cannot be found') 'probe: PositionalBinding is off.'

    # ---- the gate lines, and the question
    $gateCases = [ordered]@{ 'gate-github' = '::error title=GOVerview gate::'; 'gate-devops' = '##vso[task.logissue type=error;]'; 'gate-plain' = '' }
    foreach ($name in $gateCases.Keys) {
        $r = $runs[$name]; $t = $r.Out; $g = @($t -split "`n")
        Assert-That ($r.Code -eq 2) "$name`: the gate exits with 2 (got $($r.Code))."
        Assert-That ($g[0] -match '^Gate \(-FailOn High\): FAILED\. 7 open gap\(s\) at High or higher \(2 Critical, 5 High\)\. Exit code 2\.$') "$name`: the gate line (got '$($g[0])')."
        Assert-That (($g[1] -match '^  Critical  9\.1    Gap number 1$') -and ($g[5] -match '^  High      9\.5    Gap number 5$') -and ($g[6] -eq '  ... and 2 more (see the report, and Gate in run-summary.json).')) "$name`: the gate line is followed by the 5 most urgent gaps and a count of the rest (got: $(Get-Snippet $t))."
        $marker = $gateCases[$name]
        $annotations = @($g | Where-Object { $marker -and $_.StartsWith($marker) })
        if ($marker) { Assert-That ($annotations.Count -eq 6 -and $annotations[0].Contains('Exit code 2.') -and $annotations[1].EndsWith('Critical 9.1: Gap number 1')) "$name`: $($marker.Substring(0, 7)) lines should repeat the gate line and the 5 gaps (got $($annotations.Count))." }
        else { Assert-Absent $name $t '::error|##vso' 'Without GITHUB_ACTIONS or TF_BUILD the console writes no annotation lines' }
    }
    $r = $runs['ask-no']; $t = $r.Out
    Assert-That ($r.Code -eq 1 -and $t -match '(?m)^PROMPT: Continue anyway\? \[y/N\]$' -and $t -match '(?m)^Stopped at your request\. Nothing was written\.$' -and $t -notmatch 'CONTINUED') 'ask-no: a person at a terminal is asked "Continue anyway? [y/N]" and n stops the run.'
    $r = $runs['ask-enter']
    Assert-That ($r.Code -eq 1 -and $r.Out -match 'Stopped at your request' -and $r.Out -notmatch 'CONTINUED') 'ask-enter: Enter alone is No.'
    $r = $runs['ask-yes']; $t = $r.Out
    Assert-That ($r.Code -eq 0 -and $t -match '(?m)^PROMPT: Continue anyway\? \[y/N\]$' -and $t -match '(?m)^CONTINUED$' -and $t -match 'The inventory is empty \(0 environments\)') 'ask-yes: y goes on, and the empty inventory is still said.'

    # ---- the script file: encoding, and one place that writes to the host
    $bytes = [System.IO.File]::ReadAllBytes($ScriptPath)
    Assert-That ($bytes.Length -gt 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) 'The script must be UTF-8 with a byte order mark (Windows PowerShell 5.1 reads it as UTF-8 only then).'
    $source = [System.Text.Encoding]::UTF8.GetString($bytes, 3, $bytes.Length - 3)
    Assert-That (-not [regex]::IsMatch($source, '[^\x00-\x7F]')) 'The script must be ASCII only (use - and straight quotes), so it reads the same on both editions.'
    Assert-That (-not [regex]::IsMatch($source, '(?<!\r)\n')) 'The script must use CRLF line endings only.'
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$parseErrors)
    Assert-That ($parseErrors.Count -eq 0) 'The script must parse.'
    $hostCalls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -in 'Write-Host', 'Write-Information' }, $true))
    $strays = @($hostCalls | Where-Object {
            $p = $_.Parent
            while ($p -and $p -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $p = $p.Parent }
            -not $p -or $p.Name -ne 'Write-UiLine'
        })
    Assert-That ($hostCalls.Count -ge 1 -and $strays.Count -eq 0) "Only Write-UiLine may write to the console host, so color, -Quiet and the plain mode of a log are decided in one place ($($strays.Count) other call(s), first at line $(if ($strays.Count) { $strays[0].Extent.StartLineNumber }))."
    $labels = @([regex]::Matches($source, "Add-ReviewStep '([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    Assert-That ($labels.Count -ge 25) "The plan should list the steps with Add-ReviewStep (found $($labels.Count))."
    Assert-That (@($labels | Where-Object { $_ -cnotmatch '^[A-Z][a-z0-9]' -or $_.EndsWith('.') -or $_.Length -gt 60 }).Count -eq 0) "A step label is a short sentence-case phrase: a capital first letter, no final period, at most 60 characters (check: $(@($labels | Where-Object { $_ -cnotmatch '^[A-Z][a-z0-9]' -or $_.EndsWith('.') -or $_.Length -gt 60 }) -join '; '))."

    # ---- the console layer and the functions behind it, loaded without a tenant
    $env:PPCS_DOTSOURCE = '1'
    . $ScriptPath -SkipDrift -Format 'Html' 3>$null
    $script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'
    function Get-HostLine {
        param([scriptblock]$Body)
        # The comma keeps a single line an array for the caller.
        return , @(& $Body 6>&1 3>&1 | ForEach-Object { "$_" })
    }
    function Get-Thrown {
        param([scriptblock]$Body)
        try { & $Body 3>$null 6>$null | Out-Null; return $null } catch { return $_ }
    }
    function Reset-State {
        $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:CoverageRecords.Clear(); $script:CoverageGaps = @()
        $script:EmptyInventory = $false; $script:InventoryRefused = 0; $script:InventoryFailed = $false; $script:Executive = $null
    }
    function Add-FakeCall {
        param([int]$Status, [int]$Count = 1)
        for ($i = 0; $i -lt $Count; $i++) { [void]$script:ApiLog.Add([pscustomobject]@{ Name = 'a call'; Method = 'GET'; Endpoint = 'https://api.powerplatform.com/x'; Status = $Status; Ok = ($Status -ge 200 -and $Status -lt 300); Ms = 1; Rows = 0; Error = ''; RequestId = '' }) }
    }
    function New-Overall {
        param([bool]$Rated = $true, [int]$Scored = 40, [bool]$Provisional = $false, [int]$Unverified = 0, [int]$UnverifiedAll = 0)
        return [pscustomobject]@{ Rated = $Rated; Scored = $Scored; Provisional = $Provisional; Unverified = $Unverified; UnverifiedAll = $UnverifiedAll }
    }

    # plurals, counts and times
    foreach ($case in @(@('finding', 'findings'), @('fix', 'fixes'), @('group', 'groups'), @('entry', 'entries'), @('Power Pages site', 'Power Pages sites'), @('day', 'days'), @('gap', 'gaps'))) {
        Assert-That ((Get-PluralNoun $case[0]) -ceq $case[1]) "Get-PluralNoun '$($case[0])' should be '$($case[1])'."
    }
    Assert-That (((Format-Count 1 'finding') -ceq '1 finding') -and ((Format-Count 0 'finding') -ceq '0 findings') -and ((Format-Count 1234 'file') -ceq '1,234 files') -and ((Format-Count 2 'fix') -ceq '2 fixes') -and ((Format-Count 2 'person' 'people') -ceq '2 people')) 'Format-Count gives the count with the noun in the right number.'
    Assert-That (((Format-StepTime ([TimeSpan]::FromSeconds(0.34))) -ceq '0.3 s') -and ((Format-StepTime ([TimeSpan]::FromSeconds(4.2))) -ceq '4.2 s') -and ((Format-StepTime ([TimeSpan]::FromSeconds(12.7))) -ceq '12 s') -and ((Format-StepTime ([TimeSpan]::FromSeconds(192))) -ceq '3m 12s')) 'Format-StepTime: tenths of a second under 10 s, then whole seconds, then minutes.'
    $text = (1..60 | ForEach-Object { "word$_" }) -join ' '
    $wrapped = @(Format-UiWrap -Text $text -Width 40 -FirstIndent '> ' -NextIndent '    ')
    Assert-That ($wrapped.Count -gt 5 -and @($wrapped | Where-Object { $_.Length -gt 40 }).Count -eq 0 -and $wrapped[0].StartsWith('> ') -and @($wrapped | Select-Object -Skip 1 | Where-Object { -not $_.StartsWith('    ') }).Count -eq 0 -and ((@($wrapped | ForEach-Object { $_.Trim().TrimStart('>').Trim() }) -join ' ') -ceq $text)) 'Format-UiWrap breaks at word boundaries within the width, with a hanging indent, and loses no word.'
    Assert-That ((@(Format-UiWrap -Text 'a supercalifragilisticexpialidocious b' -Width 10)) -contains 'supercalifragilisticexpialidocious') 'Format-UiWrap keeps a word that is longer than the line whole.'
    Assert-That (((Get-UiSentence 'First sentence is here. Second sentence follows it. Third one is much longer and goes on and on.' 60) -ceq 'First sentence is here. Second sentence follows it.') -and ((Get-UiSentence 'One two three four five six seven eight nine ten. Eleven twelve.' 20) -ceq 'One two three four five six seven eight nine ten.')) 'Get-UiSentence cuts only at the end of a sentence, and always keeps the first one.'

    # modes: interactive, quiet
    $script:Asked = 0; $script:Answer = 'y'
    function Read-Host { param($Prompt) $script:Asked++; if ($script:Answer -eq 'throw') { throw 'no console' }; return $script:Answer }
    $script:Ui.Interactive = $false
    Assert-That ((Confirm-UiContinue) -eq $true -and $script:Asked -eq 0) 'A run that is not at a terminal is never asked a question.'
    $script:Ui.Interactive = $true
    foreach ($case in @(@('y', $true), @('Y', $true), @('yes', $true), @('n', $false), @('', $false), @('maybe', $false))) {
        $script:Answer = $case[0]
        Assert-That ((Confirm-UiContinue) -eq $case[1]) "Confirm-UiContinue: the answer '$($case[0])' should be $($case[1])."
    }
    $script:Answer = 'throw'
    Assert-That ((Confirm-UiContinue) -eq $true) 'A prompt that cannot be shown must not stop the run.'
    $script:Ui.Interactive = $false
    foreach ($n in 'CI', 'TF_BUILD', 'GITHUB_ACTIONS') {
        $old = [Environment]::GetEnvironmentVariable($n)
        [Environment]::SetEnvironmentVariable($n, 'true')
        $interactive = Test-UiInteractive
        [Environment]::SetEnvironmentVariable($n, $old)
        Assert-That (-not $interactive) "With $n set the run is in a pipeline, so it is never interactive."
    }
    $script:Ui.Quiet = $true
    $quietLines = Get-HostLine { Write-UiLine 'hidden'; Write-UiNote 'hidden too'; Write-UiLine 'shown' -Always; Write-UiWarn 'a warning' -Detail 'its detail' }
    $script:Ui.Quiet = $false
    Assert-That (($quietLines -join '|') -ceq 'shown|a warning|  its detail') "-Quiet hides everything but what is marked -Always and warnings (got '$($quietLines -join '|')')."

    # step lines
    $out = Get-HostLine { Write-UiStep -Index 3 -Total 31 -Label 'Managed Environment settings' -Findings 1 -NotVerified 1 -Elapsed ([TimeSpan]::FromSeconds(0.14)) -FailureText '1 of 5 calls failed: Permission denied (403) x1.' }
    Assert-That ($out.Count -eq 2 -and $out[0] -ceq '[ 3/31] Managed Environment settings ... 1 finding, 1 not verified, 0.1 s' -and $out[1] -ceq '  1 of 5 calls failed: Permission denied (403) x1.') "A step line: '[ 3/31] Label ... 1 finding, 1 not verified, 0.1 s' and a failed-call line (got '$($out -join '|')')."
    $out = Get-HostLine { Write-UiStep -Index 12 -Total 12 -Label 'Tenant isolation' -Findings 0 -NotVerified 0 -Elapsed ([TimeSpan]::FromSeconds(75)) }
    Assert-That ($out.Count -eq 1 -and $out[0] -ceq '[12/12] Tenant isolation ... no findings, 1m 15s') "A step without findings says 'no findings' (got '$($out -join '|')')."
    $out = Get-HostLine { Write-UiStep -Index 1 -Total 9 -Label 'Environments' -Findings 3 -NotVerified 0 -Elapsed ([TimeSpan]::FromSeconds(2)) -Stopped }
    Assert-That ($out.Count -eq 1 -and $out[0] -ceq '[1/9] Environments ... the check stopped with an error (the finding says why), 2.0 s') "A step that stopped with an error says so (got '$($out -join '|')')."

    # the sign-in block never prints an empty value
    $out = Get-HostLine { Write-UiSignInPrompt ([pscustomobject]@{ verification_uri = 'https://microsoft.com/devicelogin'; user_code = 'ABCD1234'; expires_in = 900; message = 'unused' }) }
    Assert-That ($out.Count -eq 4 -and $out[0] -ceq '  1. Open   https://microsoft.com/devicelogin' -and $out[1] -ceq '  2. Enter  ABCD1234' -and $out[2] -ceq '  3. Sign in as an administrator of the tenant you want to review.' -and $out[3] -match '^  The code expires at \d{2}:\d{2}\. Press Ctrl\+C to cancel\.$') "The sign-in block has three steps and the expiry time (got '$($out -join '|')')."
    $out = Get-HostLine { Write-UiSignInPrompt ([pscustomobject]@{ verification_uri = ''; user_code = ''; expires_in = 900; message = 'Use the page X and the code Y.' }) }
    Assert-That ($out.Count -eq 1 -and $out[0] -ceq '  Use the page X and the code Y.') "Without a page and a code the sign-in message of the service is shown (got '$($out -join '|')')."
    $script:Auth.User = ''; $script:Auth.TenantGuid = ''
    $out = Get-HostLine { Write-UiSignedIn }
    Assert-That ($out.Count -eq 2 -and $out[0] -match '^  Signed in \(account unknown' -and $out[1] -match '^  Tenant    unknown') "Who signed in and which tenant are never printed empty (got '$($out -join '|')')."
    $script:Auth.User = $account
    $out = Get-HostLine { Write-UiSignedIn }
    Assert-That ($out.Count -eq 2 -and $out[0] -ceq "  Signed in as $account" -and $out[1] -ceq '  Tenant    contoso.onmicrosoft.com') "A tenant domain from the account is shown without an empty ID (got '$($out -join '|')')."
    $script:Auth.User = $null; $script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'

    # friendly errors: a cause and an action for the usual ones, nothing from a service response or a token for the others
    function New-TestError {
        param([string]$Message)
        return New-Object System.Management.Automation.ErrorRecord((New-Object System.InvalidOperationException($Message)), 'TestError', [System.Management.Automation.ErrorCategory]::NotSpecified, $null)
    }
    $friendly = @(
        @{ Message = "Device code sign-in failed: invalid_request: AADSTS90002: Tenant 'x' not found."; Cause = 'could not find the tenant'; Try = '-TenantId must be a domain' }
        @{ Message = 'Device code sign-in failed: AADSTS50020: User account from an external identity provider does not exist in the tenant.'; Cause = 'does not belong to the tenant'; Try = 'Sign in with an account of that tenant' }
        @{ Message = 'Device code sign-in failed: AADSTS53003: Access has been blocked by Conditional Access policies.'; Cause = 'Conditional Access'; Try = 'identity administrator' }
        @{ Message = 'Device code sign-in failed: AADSTS65001: The user or administrator has not consented to use the application.'; Cause = 'has not been approved'; Try = 'admin consent' }
        @{ Message = 'Device code sign-in failed: AADSTS70000: The user denied the authorization request.'; Cause = 'declined'; Try = 'choose Continue' }
        @{ Message = 'Device code sign-in failed: AADSTS700016: Application with identifier was not found in the directory.'; Cause = 'was not found in the tenant'; Try = 'Check -ClientId' }
        @{ Message = 'Device code sign-in failed: AADSTS70008: The provided authorization code or refresh token has expired.'; Cause = 'expired'; Try = 'finish the sign-in' }
        @{ Message = 'Device code sign-in timed out.'; Cause = 'expired'; Try = 'finish the sign-in' }
        @{ Message = 'Sign-in could not start: No such host is known. (login.microsoftonline.com:443)'; Cause = 'Cannot reach'; Try = 'internet connection, proxy and VPN' }
        @{ Message = 'Sign-in could not start: The proxy tunnel request failed with status code 407.'; Cause = 'Cannot reach'; Try = 'proxy' }
        @{ Message = 'Device code sign-in failed: authorization_declined: The user denied the authorization request.'; Cause = 'declined'; Try = 'choose Continue' }
    )
    foreach ($case in $friendly) {
        $f = Get-FriendlyError (New-TestError $case.Message)
        Assert-That ($f.Cause -like "*$($case.Cause)*" -and $f.Try -like "*$($case.Try)*") "Get-FriendlyError '$($case.Message)' should give a cause with '$($case.Cause)' and advice with '$($case.Try)' (got '$($f.Cause)' / '$($f.Try)')."
        Assert-That ($f.Cause -notmatch 'AADSTS|\{|Exception' -and $f.Try -notmatch 'AADSTS|\{|Exception') "Get-FriendlyError '$($case.Message)' must not show a code, a response or a type name."
    }
    $jwt = 'eyJhbGciOiJub25lIn0.eyJzdWIiOiJ4In0.c2lnbmF0dXJl'
    $f = Get-FriendlyError (New-TestError "Something odd happened with Bearer abc123.def456 and token=SECRETVALUE and $jwt")
    Assert-That ($f.Cause -match '^Something odd happened' -and $f.Cause -notmatch 'abc123|SECRETVALUE|eyJ' -and $f.Try -ceq 'Fix what the message says and run the script again.') "An error that is not known shows its message without a token, and says what to do (got '$($f.Cause)' / '$($f.Try)')."
    $userError = ConvertTo-UserError 'A message.' 'Do this.'
    $f = Get-FriendlyError $userError
    Assert-That ($userError.FullyQualifiedErrorId -eq 'PPCSUserError' -and $userError.ErrorDetails.RecommendedAction -eq 'Do this.' -and $f.Cause -ceq 'A message.' -and $f.Try -ceq 'Do this.') 'ConvertTo-UserError carries the message and the action to the top-level handler.'
    Push-Location $WorkPath
    try { $out = Get-HostLine { Write-UiFatal (ConvertTo-UserError 'The thing is wrong. Really.' 'Fix the thing.') } }
    finally { Pop-Location }
    Assert-That (($out -contains 'ERROR   The thing is wrong. Really.') -and ($out -contains 'Try     Fix the thing.') -and (Get-Flat ($out -join ' ')).Contains('Details This is a mistake in the input, so there is no call stack to read. Your tenant was not changed.') -and -not (Test-Path -LiteralPath (Join-Path $WorkPath 'PPCS-error.log'))) "Write-UiFatal prints ERROR, Try and Details, and a mistake in an input needs no log (got '$($out -join '|')')."

    # causes and advice for failed calls
    Assert-That ((Get-FailureCause 200) -ceq 'Answered, but not in the documented shape' -and (Get-FailureCause 0) -ceq 'No token or no response') 'A failed call never gets an HTTP 200 as its cause.'
    $h401 = Get-FailureHint 'api.powerplatform.com' 401 ''
    $h403 = Get-FailureHint 'api.powerplatform.com' 403 ''
    Assert-That ($h401 -ne $h403 -and $h401 -match 'rejected the token' -and $h401 -notmatch 'role' -and $h403 -match 'Power Platform Administrator role') '401 (a rejected token: sign in again) and 403 (a missing role) get different advice.'
    Reset-State
    Add-FakeCall 200 3; Add-FakeCall 403 2; Add-FakeCall 404 1
    Assert-That ((Get-StepFailureText 0) -ceq '3 of 6 calls failed: Permission denied (403) x2, Endpoint or feature not available (404) x1.') "Get-StepFailureText gives counts and causes (got '$(Get-StepFailureText 0)')."
    Assert-That ((Get-StepFailureText 3) -ceq '3 of 3 calls failed: Permission denied (403) x2, Endpoint or feature not available (404) x1.' -and (Get-StepFailureText 6) -ceq '') 'Get-StepFailureText counts only the calls of the step, and says nothing when none failed.'
    Reset-State
    Add-FakeCall 0 1
    Assert-That ((Get-StepFailureText 0) -ceq '1 of 1 call failed: No token or no response x1.') 'Get-StepFailureText uses the singular for one call.'

    # the outcome of a run: OK, INCOMPLETE, FAILED, NOT RELIABLE
    Reset-State; Add-FakeCall 200 10
    $o = Get-RunOutcome -Overall (New-Overall)
    Assert-That ($o.Class -eq 'OK' -and @($o.Reasons).Count -eq 0) "A run in which everything was verified is OK (got $($o.Class))."
    $o = Get-RunOutcome -Overall (New-Overall -Unverified 2 -UnverifiedAll 2)
    Assert-That ($o.Class -eq 'INCOMPLETE' -and ($o.Reasons -join ' ') -match '2 Critical or High checks could not be verified') "Critical or High checks that were not verified make the run INCOMPLETE (got $($o.Class): $($o.Reasons -join ' '))."
    $o = Get-RunOutcome -Overall (New-Overall -Provisional $true -UnverifiedAll 15)
    Assert-That ($o.Class -eq 'INCOMPLETE' -and ($o.Reasons -join ' ') -match '15 of 55 checks could not be verified') "A provisional rating is INCOMPLETE (got $($o.Class): $($o.Reasons -join ' '))."
    $o = Get-RunOutcome -Overall (New-Overall -Rated $false -Scored 4)
    Assert-That ($o.Class -eq 'INCOMPLETE' -and ($o.Reasons -join ' ') -match 'only 4 of the checks returned a result') "A tenant that could not be rated is INCOMPLETE (got $($o.Class): $($o.Reasons -join ' '))."
    [void]$script:CoverageRecords.Add([pscustomobject]@{ Key = 'dataverse'; Truncated = $true })
    $o = Get-RunOutcome -Overall (New-Overall)
    Assert-That ($o.Class -eq 'INCOMPLETE' -and ($o.Reasons -join ' ') -match 'a scan limit cut 1 step short') "A scan limit that bit makes the run INCOMPLETE (got $($o.Class): $($o.Reasons -join ' '))."
    $script:CoverageRecords.Clear()
    Reset-State; Add-FakeCall 200 3; Add-FakeCall 0 7
    $o = Get-RunOutcome -Overall (New-Overall)
    Assert-That ($o.Class -eq 'FAILED' -and ($o.Reasons -join ' ') -match '7 of 10 calls got no answer: check your internet connection, proxy or VPN') "A run in which most calls got no answer is FAILED (got $($o.Class): $($o.Reasons -join ' '))."
    Reset-State; Add-FakeCall 200 3; Add-FakeCall 403 7
    $o = Get-RunOutcome -Overall (New-Overall)
    Assert-That ($o.Class -eq 'FAILED' -and ($o.Reasons -join ' ') -match 'were refused \(HTTP 401 or 403\): check the account, its role') "A run in which most calls were refused is FAILED with advice about the role and the tenant (got $($o.Class): $($o.Reasons -join ' '))."
    Reset-State; Add-FakeCall 200 5; Add-FakeCall 0 5
    Assert-That ((Get-RunOutcome -Overall (New-Overall)).Class -ne 'FAILED') 'Half of the calls failing is not yet FAILED (more than half is).'
    Reset-State; Add-FakeCall 0 3
    Assert-That ((Get-RunOutcome -Overall (New-Overall)).Class -ne 'FAILED') 'Fewer than 4 calls are too few to call a run FAILED.'
    Reset-State; Add-FakeCall 200 10; $script:EmptyInventory = $true
    $o = Get-RunOutcome -Overall (New-Overall)
    Assert-That ($o.Class -eq 'NOT RELIABLE' -and ($o.Reasons -join ' ') -match 'the inventory was empty') "An empty inventory makes the run NOT RELIABLE (got $($o.Class): $($o.Reasons -join ' '))."
    Reset-State; Add-FakeCall 200 10; $script:InventoryRefused = 403
    $o = Get-RunOutcome -Overall (New-Overall)
    Assert-That ($o.Class -eq 'NOT RELIABLE' -and ($o.Reasons -join ' ') -match 'refused \(HTTP 403\)') "A refused inventory makes the run NOT RELIABLE (got $($o.Class): $($o.Reasons -join ' '))."
    Reset-State; Add-FakeCall 200 3; Add-FakeCall 0 7; $script:EmptyInventory = $true
    Assert-That ((Get-RunOutcome -Overall (New-Overall)).Class -eq 'FAILED') 'When most calls failed the run is FAILED, not only NOT RELIABLE.'
    # the empty inventory is a Provisional reason of its own and changes no score
    Reset-State
    foreach ($t in 1, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.9" -Title "Area $t check" -Status Pass }
    $normal = Get-OverallStats
    $script:EmptyInventory = $true
    $emptyStats = Get-OverallStats
    $earlier = Get-OverallStats -Findings @($script:Findings)
    Assert-That ($normal.Rated -and -not $normal.Provisional -and $emptyStats.Provisional -and $emptyStats.EmptyInventory -and $emptyStats.Score -eq $normal.Score -and $emptyStats.Band.Name -eq $normal.Band.Name -and -not $earlier.Provisional) 'An empty inventory makes this run Provisional without changing the score, and the findings of an earlier run are not affected.'
    Reset-State
    foreach ($t in 1, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.9" -Title "Area $t check" -Status Pass }
    Add-Finding -Id '9.1' -Title 'First gap' -Status Fail -Severity Critical
    Add-Finding -Id '9.2' -Title 'Second gap' -Status Warning -Severity High
    Add-Finding -Id '9.3' -Title 'Third gap' -Status Fail -Severity High
    $g = Get-RunGate -Level 'High' -Overall (Get-OverallStats)
    Assert-That ($g.OpenGaps -eq 3 -and @($g.Findings).Count -eq 3 -and $g.Findings[0].Id -eq '9.1' -and $g.Findings[0].Severity -eq 'Critical' -and $g.Findings[0].Title -ceq 'First gap' -and (@($g.Findings[0].PSObject.Properties.Name) -join ',') -eq 'Id,Severity,Status,Title') 'Get-RunGate lists the gaps that counted, most urgent first, with ID, severity, status and title only.'
    Assert-That (@((Get-RunGate -Level 'None' -Overall (Get-OverallStats)).Findings).Count -eq 0) 'A gate that is off lists no gap.'
    Reset-State

    # settings that are checked before the run signs in
    $setting = Join-Path $WorkPath 'settings'
    New-Item -ItemType Directory -Force -Path $setting | Out-Null
    $savedChecklist = $ChecklistPath
    $script:Bound = @()
    $OutputPath = Join-Path $setting 'new-run'
    Assert-That ($null -eq (Get-Thrown { Test-ReviewSetting })) 'An output folder that does not exist yet (in a folder that does) is fine.'
    $OutputPath = Join-Path $setting 'nope\sub\run'
    $e = Get-Thrown { Test-ReviewSetting }
    Assert-That ($e -and $e.FullyQualifiedErrorId -eq 'PPCSUserError' -and $e.Exception.Message -like 'The parent folder of -OutputPath was not found: *' -and $e.ErrorDetails.RecommendedAction -match 'Create that folder first') 'A missing parent folder of -OutputPath is refused with a sentence and an action.'
    $filePath = Join-Path $setting 'a-file.txt'
    [System.IO.File]::WriteAllText($filePath, 'x')
    $OutputPath = $filePath
    $e = Get-Thrown { Test-ReviewSetting }
    Assert-That ($e -and $e.Exception.Message -like '-OutputPath is a file, not a folder: *') 'An -OutputPath that is a file is refused.'
    $busy = Join-Path $setting 'busy'
    New-Item -ItemType Directory -Force -Path (Join-Path $busy 'sub') | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $busy 'one.txt'), 'x')
    [System.IO.File]::WriteAllText((Join-Path $busy 'sub\two.txt'), 'x')
    $OutputPath = $busy
    $e = Get-Thrown { Test-ReviewSetting }
    Assert-That ($e -and $e.Exception.Message -ceq 'The output folder already contains 2 files. Use a new folder, or -Force to reuse it (files from an earlier run may remain).') "A folder that holds files is refused with the count and -Force (got '$(if ($e) { $e.Exception.Message })')."
    $Force = [switch]$true
    $lines = Get-HostLine { Test-ReviewSetting }
    $Force = [switch]$false
    Assert-That ($lines.Count -eq 1 -and $lines[0] -ceq "Reusing the output folder (-Force): it already holds 2 files, and they stay. Results of an earlier run can be mixed with this run's.") "-Force reuses a folder that holds files and warns (got '$($lines -join '|')')."
    $empty = Join-Path $setting 'empty'
    New-Item -ItemType Directory -Force -Path $empty | Out-Null
    $OutputPath = $empty
    Assert-That ($null -eq (Get-Thrown { Test-ReviewSetting })) 'An empty folder that exists is fine.'
    $OutputPath = Join-Path $setting 'fine'
    $BaselinePath = Join-Path $setting 'no-baseline'
    $e = Get-Thrown { Test-ReviewSetting }
    Assert-That ($e -and $e.Exception.Message -like 'The baseline was not found: *') 'A -BaselinePath that does not exist is refused at the start.'
    $BaselinePath = $null
    $HistoryPath = Join-Path $setting 'no-history'
    $e = Get-Thrown { Test-ReviewSetting }
    Assert-That ($e -and $e.Exception.Message -like 'The history folder was not found: *') 'A -HistoryPath that does not exist is refused at the start.'
    $HistoryPath = $null
    $ExceptionsPath = Join-Path $setting 'no-exceptions.csv'
    $e = Get-Thrown { Test-ReviewSetting }
    Assert-That ($e -and $e.Exception.Message -like 'The exceptions file was not found: *') 'An -ExceptionsPath that does not exist is refused at the start.'
    $ExceptionsPath = $null
    $script:Bound = @('ChecklistPath')
    $ChecklistPath = Join-Path $setting 'no-checklist.csv'
    $e = Get-Thrown { Test-ReviewSetting }
    Assert-That ($e -and $e.Exception.Message -like 'The checklist file was not found: *') 'A -ChecklistPath that was given and does not exist is refused at the start.'
    $script:Bound = @()
    $ChecklistPath = $savedChecklist
    $OutputPath = Join-Path $setting 'fine'

    # the redaction check after the files are written: five files by name, then a count, and the files that this run did not write
    $survivors = @(1..8 | ForEach-Object { [pscustomobject]@{ File = "file$_.csv"; Count = 1; Kinds = 'email' } })
    $check = [pscustomobject]@{ Files = 20; Survivors = $survivors; Count = 8 }
    Assert-That ((Get-RedactionSurvivorText -Check $check -Dir $setting -Started (Get-Date)) -ceq 'file1.csv, file2.csv, file3.csv, file4.csv, file5.csv and 3 more') 'The redaction warning names five files and then says "and N more".'
    $redactDir = Join-Path $setting 'redact'
    New-Item -ItemType Directory -Force -Path $redactDir | Out-Null
    foreach ($n in 'a.csv', 'b.csv', 'c.csv') { [System.IO.File]::WriteAllText((Join-Path $redactDir $n), 'x') }
    foreach ($n in 'a.csv', 'b.csv') { [System.IO.File]::SetLastWriteTime((Join-Path $redactDir $n), (Get-Date).AddHours(-1)) }
    $older = [pscustomobject]@{ Files = 3; Survivors = @('a.csv', 'b.csv', 'c.csv' | ForEach-Object { [pscustomobject]@{ File = $_; Count = 2; Kinds = 'guid' } }); Count = 6 }
    Assert-That ((Get-RedactionSurvivorText -Check $older -Dir $redactDir -Started (Get-Date)) -ceq 'a.csv, b.csv, c.csv (2 of them not written by this run: left over from an earlier run in the same folder)') 'The redaction warning says how many files were left over from an earlier run.'
    $warnings = Get-HostLine { Write-RedactionCheckResult -Check $check -Dir $setting -Started (Get-Date) }
    Assert-That ($warnings.Count -eq 6 -and @($warnings | Where-Object { $_ -match '^Redaction check: 1 value survived in file[1-5]\.csv \(email\)\.' }).Count -eq 5 -and $warnings[5] -match '^Redaction check: 3 more files hold values that survived \(not listed\)') "The post-write redaction warnings are capped at five files and then one line for the rest (got $($warnings.Count) lines)."
    Assert-That ($script:RedactionCheck -and -not $script:RedactionCheck.Passed -and $script:RedactionCheck.Survivors -eq 8) 'The redaction check leaves its result for the RESULT block.'
    $script:RedactionCheck = $null

    # -Verbose: one line for every call, without the query string
    $script:ApiLog.Clear()
    $VerbosePreference = 'Continue'
    $verboseLines = @(& {
            Add-ApiLog 'n' 'GET' 'https://api.powerplatform.com/a/b?api-version=1&$skiptoken=SECRET' 200 $true 12 3 '' ''
            Add-ApiLog 'n' 'POST' 'https://org1.crm.dynamics.com/api/data/v9.2/x' 0 $false 5 0 'x' ''
        } 4>&1 | ForEach-Object { "$_" })
    $VerbosePreference = 'SilentlyContinue'
    Assert-That ($verboseLines.Count -eq 2 -and $verboseLines[0] -ceq 'GET api.powerplatform.com/a/b 200 12 ms' -and $verboseLines[1] -ceq 'POST org1.crm.dynamics.com/api/data/v9.2/x no response 5 ms' -and $script:ApiLog[0].Endpoint -ceq 'https://api.powerplatform.com/a/b') "-Verbose prints method, host and path, status and time, never the query string (got '$($verboseLines -join '|')')."
    $script:ApiLog.Clear()

    # a throttled call says which step is waiting, and says when it gives up
    if (-not ('ConsoleTestHttpException' -as [type])) { Add-Type -TypeDefinition 'public class ConsoleTestHttpException : System.Exception { public object Response; public ConsoleTestHttpException(string m, object r) : base(m) { Response = r; } }' }
    function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
    function Start-Sleep { param([int]$Seconds, [int]$Milliseconds) }
    function Invoke-WebRequest {
        [CmdletBinding()]
        param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
        $resp = New-Object System.Net.Http.HttpResponseMessage([System.Net.HttpStatusCode]429)
        [void]$resp.Headers.TryAddWithoutValidation('Retry-After', '2')
        $er = New-Object System.Management.Automation.ErrorRecord((New-Object ConsoleTestHttpException('Response status code does not indicate success: 429.', $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
        $PSCmdlet.ThrowTerminatingError($er)
    }
    $script:CurrentStep = 'Tenant isolation'
    $throttled = Get-HostLine { [void](Invoke-Api -Name 'test' -Uri "https://$PowerPlatformApiHost/x/y?api-version=1" -Resource "https://$PowerPlatformApiHost") }
    Assert-That ($throttled.Count -eq 5 -and $throttled[0] -ceq '  Tenant isolation: HTTP 429, the service is throttling requests; waiting 2 s before retry 1 of 4.' -and $throttled[3] -ceq '  Tenant isolation: HTTP 429, the service is throttling requests; waiting 2 s before retry 4 of 4.' -and $throttled[4] -ceq '  Tenant isolation: giving up after 4 retries (HTTP 429); this read will be Not verified.') "A wait line carries the step that waits and the last one says the retries are used up (got '$($throttled -join '|')')."
    $script:CurrentStep = ''
    $named = Get-HostLine { [void](Invoke-Api -Name 'test' -Uri "https://$PowerPlatformApiHost/x/y?api-version=1" -Resource "https://$PowerPlatformApiHost" -Activity 'Advisor') }
    Assert-That ($named[0] -ceq '  Advisor: HTTP 429, the service is throttling requests; waiting 2 s before retry 1 of 4.') 'An -Activity names the wait line too.'
    $plain = Get-HostLine { [void](Invoke-Api -Name 'test' -Uri "https://$PowerPlatformApiHost/x/y?api-version=1" -Resource "https://$PowerPlatformApiHost") }
    Assert-That ($plain[0] -ceq '  HTTP 429, the service is throttling requests; waiting 2 s before retry 1 of 4.') 'Without a step or an activity the wait line has no prefix.'
    $script:ApiLog.Clear()

    # a failed inventory read: the guidance, and no question when nobody can answer
    $script:Ui.Interactive = $false
    Reset-State
    $lines = Get-HostLine { Test-InventoryAccess -Inventory @{ Envs = [pscustomobject]@{ Ok = $false; Status = 403 } } -EnvMap @{} }
    Assert-That ($script:InventoryRefused -eq 403 -and ($lines -join ' ') -match 'Cannot read the Power Platform inventory \(HTTP 403\)' -and ($lines -join ' ') -notmatch 'Continue anyway' -and @($script:Limitations | Where-Object { $_.Area -eq 'Inventory' }).Count -eq 1) 'A refused inventory (403) prints the guidance, records a limitation and asks nothing.'
    Reset-State
    $lines = Get-HostLine { Test-InventoryAccess -Inventory @{ Envs = [pscustomobject]@{ Ok = $false; Status = 401 } } -EnvMap @{} }
    Assert-That ($script:InventoryRefused -eq 401 -and ($lines -join ' ') -match 'rejected the sign-in token \(HTTP 401\)') 'A rejected token (401) prints different guidance.'
    Reset-State
    $lines = Get-HostLine { Test-InventoryAccess -Inventory @{ Envs = [pscustomobject]@{ Ok = $false; Status = 0 } } -EnvMap @{} }
    Assert-That ($script:EmptyInventory -and $script:InventoryFailed -and ($lines -join ' ') -match 'did not answer \(no HTTP response\)' -and ($lines -join ' ') -match 'internet connection, proxy and VPN') 'An inventory that got no answer says to check the connection.'
    Reset-State
    $lines = Get-HostLine { Test-InventoryAccess -Inventory @{ Envs = [pscustomobject]@{ Ok = $true; Status = 200 } } -EnvMap @{ 'one' = 1 } }
    Assert-That ($lines.Count -eq 0 -and -not $script:EmptyInventory -and $script:InventoryRefused -eq 0) 'A tenant with environments prints nothing and changes nothing.'
    Reset-State
    Remove-Item Env:\PPCS_DOTSOURCE -ErrorAction SilentlyContinue
}
finally {
    if (-not $keepWork -and (Test-Path -LiteralPath $WorkPath)) { Remove-Item -LiteralPath $WorkPath -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    if ($keepWork) { Write-Output "The transcripts and output folders of every run are in $WorkPath." }
    throw "$($failures.Count) of $checks console experience checks failed."
}
# The child processes leave their exit codes behind in a pipeline that runs this file; a CI step exits with $LASTEXITCODE when it is set, which would fail a passing test.
$global:LASTEXITCODE = 0
Write-Output "PASS: $checks console experience checks."
