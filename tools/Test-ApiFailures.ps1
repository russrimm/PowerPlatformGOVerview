<#
.SYNOPSIS
    Checks how failed Power Platform API calls are reported (finding 18.6 and the other Not verified findings), against made-up service answers.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every HTTP call with a made-up answer and runs the real Invoke-Api and Test-Usage. It covers:
      1. a refused call (HTTP 403) with an InsufficientDelegatedPermissions body names the missing permission in the finding and says what to change on the app
         registration, with the body read from ErrorDetails and from an HttpResponseMessage;
      2. a role failure, an empty body (with and without safe header details), JSON, OAuth, problem document, HTML and plain text bodies;
      3. 429 and 5xx answers keep their retry behavior and their generic recommendation;
      4. a token, a signed address or a control character in an error body never reaches a finding, the API log, the console or a limitation, and -Redact still
         replaces names in every file;
      5. finding 18.6 when the entitlement insight call is refused: the Copilot Credit usage report is requested once, waited for, downloaded and read; a refused,
         unavailable, throttled, failed, malformed or never finished report is Not verified with the answer of each route; -SkipCreditReport requests nothing;
         the older call that works is read as before; and a report address on another host is never followed;
      6. the permissions of the token are listed once when calls were refused, and the findings that do not depend on the failed call keep their results.
      7. each HTTP request has a finite timeout (default, run-level and per-call overrides), and timeout failures are logged, leave dependent findings Not verified,
         let unrelated checks continue and never submit the same credit report twice.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.

.PARAMETER ScriptPath
    The script to test. Default: Invoke-PPCSReview.ps1 in the folder above this one.

.EXAMPLE
    .\tools\Test-ApiFailures.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath -ApiTimeoutSec 900
$configuredApiTimeoutSec = $script:ApiTimeoutSeconds
. $ScriptPath
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

if (-not ('ApiFailException' -as [type])) {
    Add-Type -TypeDefinition @'
public class ApiFailException : System.Exception {
    public object Response;
    public ApiFailException(string message, object response) : base(message) { Response = response; }
}
'@
}

# ---- the two functions that reach the network, and the clock
$secretToken = 'tok-SECRET-0123456789'
$script:Routes = New-Object System.Collections.ArrayList
$script:Calls = New-Object System.Collections.ArrayList
$script:Slept = 0
function Get-AccessTokenFor { param([string]$Resource) $secretToken }
function Start-Sleep { param([int]$Seconds, [int]$Milliseconds) $script:Slept += $Seconds }
# One route is a pattern for the address (and optionally a method) plus a list of answers; every call takes the next answer and the last one repeats.
function Set-Route {
    param([string]$Match, $Answers, [string]$Method = '')
    $script:Routes.Insert(0, [pscustomobject]@{ Match = $Match; Method = $Method; Answers = @($Answers); Next = 0 })
}
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    [void]$script:Calls.Add([pscustomobject]@{ Uri = $Uri; Method = $Method; Auth = [string]$Headers.Authorization; Body = $Body; TimeoutSec = $TimeoutSec })
    foreach ($r in $script:Routes) {
        if ($Uri -notmatch $r.Match) { continue }
        if ($r.Method -and $r.Method -ne $Method) { continue }
        $i = [Math]::Min($r.Next, $r.Answers.Count - 1)
        $r.Next++
        $x = $r.Answers[$i]
        if ($x.Timeout) {
            $exception = if ($x.Timeout -eq 'Web') {
                New-Object System.Net.WebException('The operation has timed out.', [System.Net.WebExceptionStatus]::Timeout)
            }
            else { New-Object System.Threading.Tasks.TaskCanceledException('The request was canceled due to the configured timeout.') }
            $er = New-Object System.Management.Automation.ErrorRecord($exception, 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::OperationTimeout, $null)
            $PSCmdlet.ThrowTerminatingError($er)
        }
        $status = if ($x.ContainsKey('Status')) { [int]$x.Status } else { 200 }
        if ($status -ge 400) {
            $resp = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], $status))
            if ($x.ContainsKey('StreamBody')) { $resp.Content = New-Object System.Net.Http.StringContent([string]$x.StreamBody) }
            if ($x.Headers) { foreach ($k in $x.Headers.Keys) { [void]$resp.Headers.TryAddWithoutValidation($k, [string]$x.Headers[$k]) } }
            $message = "Response status code does not indicate success: $status ($($x.Reason))."
            $er = New-Object System.Management.Automation.ErrorRecord((New-Object ApiFailException($message, $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
            if ($x.ContainsKey('ErrorDetails')) { $er.ErrorDetails = New-Object System.Management.Automation.ErrorDetails([string]$x.ErrorDetails) }
            $PSCmdlet.ThrowTerminatingError($er)
        }
        $content = ''
        if ($x.ContainsKey('Bytes')) { $content = $x.Bytes }
        elseif ($x.Body -is [string]) { $content = $x.Body }
        elseif ($null -ne $x.Body) { $content = $x.Body | ConvertTo-Json -Depth 20 -Compress }
        return [pscustomobject]@{ StatusCode = $status; Content = $content; Headers = $x.Headers }
    }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}'; Headers = $null }
}

function Reset-State {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Routes.Clear(); $script:Calls.Clear(); $script:Slept = 0
    $script:Usage.Clear(); $script:Kpi.Clear(); $script:AgentCredits = @{}; $script:AdvisorData = @{}
    $script:Auth.Tokens = @{}; $script:Redaction.Active = $false
    $script:RunCreditReport = $true
}
function Get-OneFinding { param([string]$Id) @($script:Findings | Where-Object { $_.Id -eq $Id })[0] }
function Get-Gz {
    param([string]$Text, [switch]$Bom)
    $src = [System.Text.Encoding]::UTF8.GetBytes($(if ($Bom) { [string][char]0xFEFF + $Text } else { $Text }))
    $ms = New-Object System.IO.MemoryStream
    $gz = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionMode]::Compress, $true)
    $gz.Write($src, 0, $src.Length); $gz.Dispose()
    return , $ms.ToArray()
}
function Invoke-One {
    param([string]$Name, [string]$Path = 'licensing/entitlements/MCSMessages/resources', [switch]$NoServerRetry, [switch]$NoRetry)
    Invoke-Api -Name $Name -Uri "https://$PowerPlatformApiHost/${Path}?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -NoServerRetry:$NoServerRetry -NoRetry:$NoRetry
}
function Test-AnyText {
    param([string]$Needle)
    $hay = @($script:Findings | ForEach-Object { "$($_.Detail) $($_.Recommendation) $($_.Value)" }) + @($script:ApiLog | ForEach-Object { [string]$_.Error }) + @($script:Limitations | ForEach-Object { [string]$_.Text })
    return (@($hay | Where-Object { $_ -and $_.Contains($Needle) }).Count -gt 0)
}

$ppApi = 'api.powerplatform.com environmentmanagement/environments'
$permBody = '{"error":{"code":"Forbidden","message":"Caller is not authorized","innererror":{"code":"InsufficientDelegatedPermissions","message":"Application missing required delegated permissions: EnvironmentManagement.Environments.Read"}}}'

# ---- timeouts: one finite bound for every request, with run-level and per-call overrides
Reset-State
$r = Invoke-One 'Default timeout'
Assert-That ($r.Ok -and $script:Calls.Count -eq 1 -and $script:Calls[0].TimeoutSec -eq 300) 'The default API request timeout should be 300 seconds.'
$savedTimeout = $script:ApiTimeoutSeconds
try {
    $script:ApiTimeoutSeconds = $configuredApiTimeoutSec
    $r = Invoke-One 'Run-level timeout'
    Assert-That ($r.Ok -and $script:Calls[1].TimeoutSec -eq 900) '-ApiTimeoutSec should configure the default timeout of Invoke-Api.'
}
finally { $script:ApiTimeoutSeconds = $savedTimeout }
Reset-State
$pageUri = "https://$PowerPlatformApiHost/environmentmanagement/environments"
Set-Route '/environments$' @(
    @{ Status = 503; Reason = 'Service Unavailable' }
    @{ Body = @{ value = @(@{ id = 1 }); nextLink = "$pageUri/next" } }
)
Set-Route '/environments/next$' @(@{ Body = @{ value = @(@{ id = 2 }) } })
$r = Invoke-Api -Name 'Per-call timeout' -Uri $pageUri -Resource "https://$PowerPlatformApiHost" -Paged -TimeoutSec 1200
Assert-That ($r.Ok -and @($r.Data).Count -eq 2 -and $script:Calls.Count -eq 3 -and @($script:Calls | Where-Object { $_.TimeoutSec -ne 1200 }).Count -eq 0) 'A per-call override should apply to every page and retry attempt.'
foreach ($invalid in 0, -1) {
    $before = $script:Calls.Count
    $rejected = $false
    try { [void](Invoke-Api -Name 'Invalid timeout' -Uri $pageUri -Resource "https://$PowerPlatformApiHost" -TimeoutSec $invalid) }
    catch [System.Management.Automation.ParameterBindingException] { $rejected = $true }
    Assert-That ($rejected -and $script:Calls.Count -eq $before) "TimeoutSec $invalid should be rejected before any HTTP request."
    $rejected = $false
    try { & $ScriptPath -ApiTimeoutSec $invalid }
    catch [System.Management.Automation.ParameterBindingException] { $rejected = $true }
    Assert-That ($rejected -and $script:Calls.Count -eq $before) "ApiTimeoutSec $invalid should be rejected before the review starts."
}
foreach ($kind in 'Web', 'Task') {
    Reset-State
    Set-Route 'environmentmanagement/environments' @(@{ Timeout = $kind })
    $r = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments'
    Assert-That (-not $r.Ok -and $r.Status -eq 0 -and $null -eq $r.Data -and -not $r.Truncated -and $r.Error -like '*time*out*') "$kind timeout should return an explicit failure without an HTTP response."
    Assert-That ($script:Calls.Count -eq 1 -and $script:Slept -eq 0 -and $script:ApiLog.Count -eq 1 -and -not $script:ApiLog[0].Ok -and $script:ApiLog[0].Status -eq 0 -and $script:ApiLog[0].Error -eq $r.Error) "$kind timeout should be logged once and never retried."
    Add-Unavailable '3.8' 'Environment security groups' $r $ppApi
    $f = Get-OneFinding '3.8'
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Confidence -eq 'NotVerified' -and $f.Detail -eq $r.Error) "$kind timeout should leave the dependent finding Not verified with the failure detail."
    $r = Invoke-One 'Licensing: tenant capacity' 'licensing/tenantCapacity'
    Assert-That ($r.Ok -and $script:Calls.Count -eq 2 -and $script:ApiLog[1].Ok) "$kind timeout should not prevent an unrelated API read."
}
Reset-State
Set-Route '/environments$' @(@{ Body = @{ value = @(@{ id = 1 }); nextLink = "$pageUri/next" } })
Set-Route '/environments/next$' @(@{ Timeout = 'Web' })
$r = Invoke-Api -Name 'Timeout on next page' -Uri $pageUri -Resource "https://$PowerPlatformApiHost" -Paged
Assert-That (-not $r.Ok -and $null -eq $r.Data -and $script:Calls.Count -eq 2 -and $script:ApiLog.Count -eq 1 -and -not $script:ApiLog[0].Ok -and $script:ApiLog[0].Rows -eq 1) 'A timeout on a later page must not return partial data as a successful read.'

# ---- 1: a missing delegated permission is named, on every way a body can arrive
$bodyShapes = @(
    @{ Label = 'ErrorDetails'; Answer = @{ Status = 403; Reason = 'Forbidden'; ErrorDetails = $permBody } }
    @{ Label = 'HttpResponseMessage content'; Answer = @{ Status = 403; Reason = 'Forbidden'; StreamBody = $permBody } }
)
foreach ($shape in $bodyShapes) {
    Reset-State
    Set-Route 'environmentmanagement/environments' @($shape.Answer)
    $r = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments'
    Add-Unavailable '3.8' 'Environment security groups' $r $ppApi
    $f = Get-OneFinding '3.8'
    $l = $shape.Label
    Assert-That (-not $r.Ok -and $r.Status -eq 403) "$l`: the call should fail with status 403."
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Confidence -eq 'NotVerified') "$l`: the finding should stay Unavailable with confidence NotVerified."
    Assert-That ($f.Detail -eq 'HTTP 403 Forbidden - InsufficientDelegatedPermissions: Caller is not authorized. Application missing required delegated permissions: EnvironmentManagement.Environments.Read') "$l`: the detail should hold the status, the specific code and the server's message (got: $($f.Detail))."
    Assert-That ($f.Recommendation -like '*delegated permission EnvironmentManagement.Environments.Read*' -and $f.Recommendation -like '*Power Platform API*8578e004-a5c6-46e7-913e-12f58912df43*Delegated permissions*Grant admin consent*run the script again*') "$l`: the recommendation should name the permission and the steps."
    Assert-That ($f.Recommendation -like '*default sign-in client (Azure PowerShell)*-ClientId*') "$l`: with the default client the recommendation should say to supply your own app registration."
    Assert-That ($script:ApiLog.Count -eq 1 -and $script:ApiLog[0].Error -like '*EnvironmentManagement.Environments.Read*' -and $script:ApiLog[0].Status -eq 403) "$l`: the API log Error column should hold the message."
}
# The advice follows how the run signs in.
Reset-State
Set-Route 'environmentmanagement/environments' @(@{ Status = 403; Reason = 'Forbidden'; ErrorDetails = $permBody })
$r = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments'
$savedClient = $ClientId; $savedMethod = $script:Auth.Method
try {
    $ClientId = '11111111-2222-3333-4444-555555555555'
    $own = Get-ApiFailureAdvice $r $ppApi
    Assert-That ($own -like '*In your app registration add it*' -and $own -notlike '*default sign-in client*' -and $own -like '*az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43*') 'With your own client the recommendation should say to add the permission to that app registration and how to create the service principal.'
    $script:Auth.Method = 'Az'
    Assert-That ((Get-ApiFailureAdvice $r $ppApi) -like '*-AuthMethod Az signs in with the Azure PowerShell client*-AuthMethod DeviceCode*') 'With -AuthMethod Az the recommendation should say to use device code with your own app registration.'
    $script:Auth.Method = 'Token'
    Assert-That ((Get-ApiFailureAdvice $r $ppApi) -like '*The token you supplied does not carry the delegated permission*') 'With -AuthMethod Token the recommendation should be about the supplied token.'
}
finally { $ClientId = $savedClient; $script:Auth.Method = $savedMethod }

# ---- 2: other bodies
$cases = @(
    @{ Label = 'role failure'; Answer = @{ Status = 403; Reason = 'Forbidden'; ErrorDetails = "{`r`n  `"error`": {`r`n    `"code`": `"AuthorizationFailed`",`r`n    `"message`": `"The caller must be a Power Platform administrator.`"`r`n  }`r`n}" }
       Detail = 'HTTP 403 Forbidden - AuthorizationFailed: The caller must be a Power Platform administrator.'; Advice = '*did not name a missing permission*Power Platform Administrator or Global Administrator role assigned directly*' }
    @{ Label = 'empty body'; Answer = @{ Status = 403; Reason = 'Forbidden' }
       Detail = 'HTTP 403 Forbidden - The service returned no error details.'; Advice = '*did not name a missing permission*My app registration still gets 403*' }
    @{ Label = 'empty body with safe headers'; Answer = @{ Status = 403; Reason = 'Forbidden'; Headers = @{ 'x-ms-error-code' = 'AuthorizationFailure'; 'WWW-Authenticate' = 'Bearer authorization_uri="https://login.windows.net/tenant/oauth2/authorize", error="insufficient_claims", claims="eyJhY2Nlc3NfdG9rZW4iOnsibmJmIjp7ImVzc2VudGlhbCI6dHJ1ZX19fQ=="' } }
       Detail = 'HTTP 403 Forbidden - The service returned no error details. x-ms-error-code: AuthorizationFailure WWW-Authenticate error: insufficient_claims'; Advice = '*did not name a missing permission*' }
    @{ Label = 'Microsoft Graph error'; Answer = @{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"Authorization_RequestDenied","message":"Insufficient privileges to complete the operation.","innerError":{"date":"2026-11-30T10:00:00","request-id":"abc"}}}' }
       Detail = 'HTTP 403 Forbidden - Authorization_RequestDenied: Insufficient privileges to complete the operation.'; Advice = '*' }
    @{ Label = 'Microsoft Entra ID OAuth error'; Answer = @{ Status = 400; Reason = 'Bad Request'; ErrorDetails = '{"error":"invalid_grant","error_description":"AADSTS70000: The grant is not valid.\r\nTrace ID: 11111111-2222-3333-4444-555555555555\r\nCorrelation ID: 66666666-7777-8888-9999-000000000000\r\nTimestamp: 2026-11-30 10:00:00Z","error_codes":[70000]}' }
       Detail = 'HTTP 400 Bad Request - invalid_grant: AADSTS70000: The grant is not valid.'; Advice = '*' }
    @{ Label = 'problem document'; Answer = @{ Status = 404; Reason = 'Not Found'; ErrorDetails = '{"type":"about:blank","title":"Not Found","status":404,"detail":"The report is not available."}' }
       Detail = 'HTTP 404 Not Found - Not Found. The report is not available.'; Advice = '*' }
    @{ Label = 'Dataverse error'; Answer = @{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"0x80072560","message":"The user is not a member of the organization."}}' }
       Detail = 'HTTP 403 Forbidden - 0x80072560: The user is not a member of the organization.'; Advice = '*' }
    @{ Label = 'HTML body'; Answer = @{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '<html><head><style>p{}</style></head><body><h1>Access Denied</h1><script>alert(1)</script><p>Blocked by the gateway.</p></body></html>' }
       Detail = 'HTTP 403 Forbidden - Access Denied Blocked by the gateway.'; Advice = '*' }
    @{ Label = 'plain text'; Answer = @{ Status = 502; Reason = 'Bad Gateway'; ErrorDetails = 'upstream connect error' }
       Detail = 'HTTP 502 Bad Gateway - upstream connect error'; Advice = 'Check permissions or endpoint availability, then verify this item manually.' }
)
foreach ($c in $cases) {
    Reset-State
    Set-Route 'environmentmanagement/environments' @($c.Answer)
    $r = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments' -NoServerRetry
    Add-Unavailable '3.8' 'Environment security groups' $r $ppApi
    $f = Get-OneFinding '3.8'
    Assert-That ($f.Detail -eq $c.Detail) "$($c.Label): the detail should be '$($c.Detail)' (got: $($f.Detail))."
    Assert-That ($f.Recommendation -like $c.Advice) "$($c.Label): the recommendation should match '$($c.Advice)' (got: $($f.Recommendation))."
    Assert-That ($f.Status -eq 'Unavailable' -and $f.Confidence -eq 'NotVerified') "$($c.Label): the finding should stay Unavailable."
    Assert-That ($f.Detail -notmatch '[\x00-\x1F]' -and $f.Detail.Length -le 460) "$($c.Label): the detail should be one short line."
}
$errText = Get-HttpErrorText ([System.Management.Automation.ErrorRecord]::new([System.Exception]::new('The operation has timed out.'), 'x', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null))
Assert-That ($errText -eq 'The operation has timed out.') 'Without an HTTP response the exception message should be used.'
Assert-That ((Get-MissingPermission 'Application missing required delegated permissions: A.B.C, D.E.F. Contact your admin.') -join ',' -eq 'A.B.C,D.E.F') 'Get-MissingPermission should read every permission the message names.'
Assert-That (@(Get-MissingPermission 'The user is not an administrator.').Count -eq 0) 'Get-MissingPermission should return nothing when the message names none.'

# ---- 2b: a 200 answer in a wrong shape is not a permissions problem
Reset-State
Set-Route 'environmentmanagement/environments' @(@{ Body = @{ value = 'not an array' } })
$r = Invoke-Api -Name 'EnvironmentManagement: list environments' -Uri "https://$PowerPlatformApiHost/environmentmanagement/environments?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged -NoServerRetry
Add-Unavailable '3.8' 'Environment security groups' $r $ppApi
$f = Get-OneFinding '3.8'
Assert-That (-not $r.Ok -and $r.Status -eq 200 -and $f.Status -eq 'Unavailable' -and $f.Confidence -eq 'NotVerified') 'A 200 answer that is not in the documented shape should leave the finding Unavailable with confidence NotVerified.'
Assert-That ($f.Detail -like 'HTTP 200 OK - *must contain a value or objectResult array*') "The detail should show the HTTP 200 and the reason the script gave (got: $($f.Detail))."
Assert-That ($f.Recommendation -like 'The service answered, but not in the shape this script expects*' -and $f.Recommendation -like '*not a permission or availability problem*' -and $f.Recommendation -like '*api-log.csv*' -and $f.Recommendation -like '*verify this item manually.*') "A 200 wrong-shape answer should get its own advice, saying the service answered (got: $($f.Recommendation))."
Assert-That ($f.Recommendation -notlike '*Check permissions or endpoint availability*' -and $f.Recommendation -notlike '*Grant admin consent*') 'The advice must not blame permissions or endpoint availability.'
Assert-That ($script:ApiLog.Count -eq 1 -and -not $script:ApiLog[0].Ok -and $script:ApiLog[0].Status -eq 200) 'The API log should hold the shape failure as a failed 200 call.'
Reset-State
Set-Route 'environmentmanagement/environments' @(@{ Body = @{ value = @('not an object') } })
$r = Invoke-Api -Name 'EnvironmentManagement: list environments' -Uri "https://$PowerPlatformApiHost/environmentmanagement/environments?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged -NoServerRetry
Add-Unavailable '3.8' 'Environment security groups' $r $ppApi
$f = Get-OneFinding '3.8'
Assert-That ($f.Detail -like 'HTTP 200 OK - *item that is not an object*' -and $f.Recommendation -like 'The service answered, but not in the shape this script expects*') "A paged answer with a non-object item is a shape failure with the same advice (got: $($f.Detail) / $($f.Recommendation))."
Assert-That ((Get-ApiFailureAdvice $r $ppApi) -like 'The service answered, but not in the shape this script expects*') 'Get-ApiFailureAdvice should give the shape advice for a 200 failure, whatever the source.'
Assert-That ((Get-ApiFailureAdvice (Get-ShapeFailure 'x') 'example') -like 'The service answered, but not in the shape this script expects*') 'Get-ShapeFailure results should get the shape advice.'
Reset-State
Set-Route 'environmentmanagement/environments' @(@{ Status = 404; Reason = 'Not Found'; ErrorDetails = '{"error":{"code":"NotFound","message":"No such thing."}}' })
$r = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments' -NoServerRetry
Assert-That ((Get-ApiFailureAdvice $r $ppApi) -eq 'Check permissions or endpoint availability, then verify this item manually.') 'Other statuses should keep the generic recommendation.'


# ---- 3: 429 and 5xx keep their behavior
Reset-State
Set-Route 'environmentmanagement/environments' @(@{ Status = 503; Reason = 'Service Unavailable'; ErrorDetails = '{"error":{"code":"ServiceUnavailable","message":"Try again."}}' })
$r = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments' -NoServerRetry
Assert-That ($script:Calls.Count -eq 1 -and $r.Status -eq 503) 'A 5xx with -NoServerRetry should fail at once, with one call.'
Add-Unavailable '3.8' 'Environment security groups' $r $ppApi
Assert-That ((Get-OneFinding '3.8').Recommendation -eq 'Check permissions or endpoint availability, then verify this item manually.' -and (Get-OneFinding '3.8').Detail -eq 'HTTP 503 Service Unavailable - ServiceUnavailable: Try again.') 'A 5xx should keep the generic recommendation.'
Reset-State
Set-Route 'environmentmanagement/environments' @(@{ Status = 429; Reason = 'Too Many Requests'; Headers = @{ 'Retry-After' = '7' }; ErrorDetails = '{"error":{"code":"TooManyRequests","message":"Slow down."}}' })
$info = @(& { $script:r429 = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments' } 6>&1 | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData })
Assert-That ($script:Calls.Count -eq 5 -and $script:r429.Status -eq 429 -and $script:Slept -eq 28) "A 429 should be retried four times and honor Retry-After (calls $($script:Calls.Count), waited $($script:Slept) s)."
Assert-That (@($info | Where-Object { $_ -like '*HTTP 429, the service is throttling requests; waiting 7 s before retry 1 of 4.' }).Count -eq 1) 'The retry wait message should be unchanged.'
Reset-State
Set-Route 'environmentmanagement/environments' @(@{ Status = 429; Reason = 'Too Many Requests'; Headers = @{ 'Retry-After' = '7' } })
$r = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments' -NoRetry
Assert-That ($script:Calls.Count -eq 1 -and $script:Slept -eq 0 -and $r.Status -eq 429) '-NoRetry should send the request once and not wait.'
Reset-State
Set-Route 'environmentmanagement/environments' @(@{ Status = 500; Reason = 'Internal Server Error'; ErrorDetails = '{"error":{"code":"Oops","message":"Broken."}}' }, @{ Status = 200; Body = @{ value = @() } })
$r = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments'
Assert-That ($r.Ok -and $script:Calls.Count -eq 2) 'A 5xx without -NoServerRetry should still be retried and can recover.'

# ---- 4: nothing secret is shown, and -Redact still applies
Reset-State
$jwt = 'eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc123def456ghi789'
$leaky = "Denied for Bearer $secretToken and $jwt at https://api.powerplatform.com/x?sig=SECRETSIG&sv=2020-08-04 password=hunter2 {`"access_token`":`"AAAA.BBBB`"}`r`n`tline two"
Set-Route 'environmentmanagement/environments' @(@{ Status = 403; Reason = 'Forbidden'; ErrorDetails = $leaky })
$info = @(& { $script:rLeak = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments' } 6>&1 | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData })
Add-Unavailable '3.8' 'Environment security groups' $script:rLeak $ppApi
Add-Limitation 'Test' "x $((Get-OneFinding '3.8').Detail)"
foreach ($secret in $secretToken, $jwt, 'SECRETSIG', 'hunter2', 'AAAA.BBBB', 'sv=2020-08-04', "`r", "`t") {
    Assert-That (-not (Test-AnyText $secret) -and -not ($info -join '|').Contains($secret)) "A secret or control character ('$($secret -replace '[\r\n\t]', '?')') should not appear in a finding, the API log, a limitation or the console."
}
Assert-That ((Get-OneFinding '3.8').Detail -like '*Bearer ****' -or (Get-OneFinding '3.8').Detail -like '*Bearer ***') 'The Bearer token should be replaced.'
Assert-That (@($script:Calls | Where-Object { $_.Auth -ne "Bearer $secretToken" }).Count -eq 0) 'The token is only ever sent in the Authorization header.'
Assert-That ((Protect-ErrorText ('a' * 5000)).Length -eq 400) 'An error text should be cut to 400 characters.'

function Set-ReportFixture {
    Reset-State
    $script:EnvMap = @{ 'env-prod' = [pscustomobject]@{ Id = 'env-prod'; Name = 'Contoso Prod'; Type = 'Production'; IsManaged = $false; GroupId = ''; Group = ''; Location = ''; CreatedAt = '2026-01-01'; LastModifiedAt = ''; SecurityGroupId = ''; State = 'Ready'; Geo = ''; Url = 'https://contosoprod.crm.dynamics.com'; DataverseId = 'dv-prod'; Retention = ''; Cmk = $false; Vnet = $false; ProtectionLevel = ''; AzureRegion = ''; CreatedById = ''; CreatedByType = ''; AdminMode = ''; Apps = 0; Flows = 0; Agents = 0; Sites = 0; InMgmtApi = $true } }
    $script:AgentView = @(); $script:DeepAgentRows = @(); $script:AgentAccess = @{}; $script:EnvFacts = @{}; $script:Inventory = $null
    $script:OwnerNames.Clear(); $script:OwnerUpns.Clear(); $script:OwnerLookupFailed = $false
    foreach ($t in 1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.9" -Title "Area $t check" -Status Pass }
    Set-Route 'environmentmanagement/environments' @(@{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"Forbidden","message":"User maker@contoso.com cannot list the environments of Contoso Prod (tenant 5e1f2c3d-1111-2222-3333-444455556666)."}}' })
    $r = Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments'
    Add-Unavailable '3.8' 'Environment security groups' $r $ppApi
}
Set-ReportFixture
$Format = 'Html'
$dir = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-api-failures-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $dir | Out-Null
try {
    [void](Write-Report -Dir $dir -Started (Get-Date))
    $plain = (@(Get-ChildItem -LiteralPath $dir -Recurse -File | Where-Object { $_.Extension -in '.html', '.csv', '.json' } | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n")
    Assert-That ($plain.Contains('cannot list the environments of Contoso Prod') -and $plain.Contains('maker@contoso.com')) 'Without -Redact the server message should be in the report files.'
    Assert-That (((Import-Csv -LiteralPath (Join-Path $dir 'api-log.csv') | Where-Object { $_.Status -eq '403' })[0].Error) -like '*cannot list the environments*') 'The api-log.csv Error column should hold the server message.'
    Set-ReportFixture
    $script:Redaction.Active = $true
    $redDir = Join-Path $dir 'redacted'
    try { [void](Write-Report -Dir $redDir -Started (Get-Date)) }
    finally { $script:Redaction.Active = $false }
    $redText = (@(Get-ChildItem -LiteralPath $redDir -Recurse -File | Where-Object { $_.Extension -in '.html', '.csv', '.json' } | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n")
    Assert-That ($redText.Contains('cannot list the environments of')) 'The redacted report should keep the wording of the message.'
    foreach ($real in 'maker@contoso.com', 'Contoso Prod', '5e1f2c3d-1111-2222-3333-444455556666') {
        Assert-That (-not $redText.Contains($real)) "The redacted report should not contain '$real'."
    }
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $dir)) { Remove-Item -LiteralPath $dir -Recurse -Force } }

# ---- 5: finding 18.6
$agentId = '8a1f2c3d-aaaa-bbbb-cccc-000000000001'
$otherAgentId = '8a1f2c3d-aaaa-bbbb-cccc-000000000002'
$agents = @(
    [pscustomobject]@{ Id = $agentId; Agent = 'Billing bot'; Environment = 'Contoso Prod'; Owner = ''; Channels = ''; LastPublished = '2026-11-01'; Auth = 'Entra' }
    [pscustomobject]@{ Id = '8a1f2c3d-aaaa-bbbb-cccc-000000000099'; Agent = 'Idle bot'; Environment = 'Contoso Prod'; Owner = ''; Channels = ''; LastPublished = '2026-11-01'; Auth = 'None' }
)
$usageInv = [pscustomobject]@{ Flows = [pscustomobject]@{ Ok = $true; Data = @() }; Apps = [pscustomobject]@{ Ok = $true; Data = @() } }
$FlowRunSampleLimit = 0
$opUrl = "https://$PowerPlatformApiHost/copilotstudio/licensing/reports/FeatureDetailsPerResource/operations/11111111-2222-3333-4444-555555555555?api-version=$ApiVersion"
$fileUrl = "https://$PowerPlatformApiHost/copilotstudio/licensing/reports/FeatureDetailsPerResource/files/FeatureDetailsPerResource_tenant_2026-11-01_2026-11-29_Summary.json.gz?api-version=$ApiVersion"
$reportRows = @(
    @{ ResourceID = $agentId; ResourceName = 'Billing bot'; EnvironmentID = 'env-prod'; EnvironmentName = 'Contoso Prod'; Product = 'Copilot Studio'; Feature = 'Generative answers'; Channel = 'Teams'; BilledCredits = 1200.5; NonBilledCredits = 0 }
    @{ ResourceID = $agentId; ResourceName = 'Billing bot'; EnvironmentID = 'env-prod'; EnvironmentName = 'Contoso Prod'; Product = 'Copilot Studio'; Feature = 'Classic answers'; Channel = 'Teams'; BilledCredits = 100; NonBilledCredits = 50 }
    @{ ResourceID = $otherAgentId; ResourceName = 'Other bot'; EnvironmentID = 'env-prod'; EnvironmentName = 'Contoso Prod'; Product = 'Copilot Studio'; Feature = 'Generative answers'; Channel = 'Web'; BilledCredits = 10; NonBilledCredits = 5 }
    @{ ResourceID = ''; ResourceName = ''; EnvironmentID = 'env-prod'; Product = 'Copilot Studio'; Feature = 'Unattributed'; BilledCredits = 1; NonBilledCredits = 1 }
)
$reportJson = $reportRows | ConvertTo-Json -Depth 5 -Compress
$legacyDenied = @{ Status = 403; Reason = 'Forbidden' }
function Set-ReportRoutes {
    param([hashtable]$Submit, $Poll, $File)
    Set-Route 'copilotstudio/licensing/reports/FeatureDetailsPerResource\?' @($Submit) 'POST'
    Set-Route '/operations/' @($Poll) 'GET'
    Set-Route '/files/' @($File) 'GET'
}
function Invoke-Usage {
    $script:UsageInfo = @(& { Test-Usage -Inv $usageInv -EnvMap @{} -AgentView $agents } 6>&1 | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData })
}
$posts = { @($script:Calls | Where-Object { $_.Method -eq 'POST' }) }

# A: refused, then the report: gzip bytes with a byte order mark, as the live service sends them
Reset-State
Set-Route 'licensing/entitlements/MCSMessages/resources' @($legacyDenied)
Set-ReportRoutes @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '300' } } @(@{ Status = 200; Body = @{ status = 'Running' }; Headers = @{ 'Retry-After' = '30' } }, @{ Status = 200; Body = @{ status = 'Succeeded'; fileName = 'FeatureDetailsPerResource_tenant_2026-11-01_2026-11-29_Summary.json.gz' }; Headers = @{ Location = $fileUrl } }) @{ Status = 200; Bytes = (Get-Gz $reportJson -Bom) }
Invoke-Usage
$f6 = Get-OneFinding '18.6'
Assert-That ($f6.Status -eq 'Info' -and $f6.Title -eq 'Highest Copilot credit consumers') "A: 18.6 should be Info once the report is read (got $($f6.Status): $($f6.Detail))."
Assert-That ($f6.Value -like '2 resource(s) with consumption since *; 1 matched to inventory agents.*') "A: the value should count the two agents with consumption (got: $($f6.Value))."
Assert-That ($f6.Source -like '*copilotstudio/licensing/reports/FeatureDetailsPerResource*preview*') 'A: the source should name the usage report.'
$ev = @($f6.Evidence)
Assert-That ($ev.Count -eq 2 -and $ev[0].Agent -eq 'Billing bot' -and $ev[0].CreditsConsumed -eq 1350.5 -and $ev[0].Feature -eq 'Generative answers' -and $ev[0].Product -eq 'Copilot Studio' -and $ev[0].Unit -eq 'Credits') "A: the first evidence row should be the agent with 1350.5 credits (billed plus non-billed), highest first (got: $($ev[0] | ConvertTo-Json -Compress))."
Assert-That ($ev.Count -eq 2 -and $ev[1].Agent -like '(not matched to an agent) *' -and $ev[1].CreditsConsumed -eq 15) 'A: an agent that is not in the inventory should be listed with its ID.'
$f7 = Get-OneFinding '18.7'
Assert-That ($f7.Status -eq 'Warning' -and $f7.Value -like '1 of 2 published agents show no credit consumption since *') "A: 18.7 should find the idle agent (got: $($f7.Status) $($f7.Value))."
Assert-That (@($script:Limitations | Where-Object { $_.Area -eq 'Usage' -and $_.Text -like '*Copilot Credit usage report (public preview)*entitlement insight call was refused (HTTP 403)*billed plus non-billed*' }).Count -eq 1) 'A: one limitation should say the report was used and why.'
$sub = @(& $posts)
Assert-That ($sub.Count -eq 1) "A: the report should be requested exactly once (got $($sub.Count))."
$subBody = if ($sub.Count -eq 1) { $sub[0].Body | ConvertFrom-Json } else { $null }
Assert-That ($subBody -and $subBody.granularity -eq 'Summary' -and $subBody.format -eq 'json' -and $subBody.startDate -match '^\d{4}-\d{2}-\d{2}$' -and $subBody.endDate -match '^\d{4}-\d{2}-\d{2}$' -and [datetime]$subBody.startDate -lt [datetime]$subBody.endDate) 'A: the request should hold a start and end date, Summary and json.'
Assert-That ($script:Slept -eq 330) "A: the run should wait for the interval the service asked for (300 s, then 30 s; waited $($script:Slept) s)."
Assert-That (@($script:Calls | Where-Object { $_.Uri -notlike "https://$PowerPlatformApiHost/*" }).Count -eq 0 -and @($script:Calls | Where-Object { $_.Auth -ne "Bearer $secretToken" }).Count -eq 0) 'A: every call, including the report address from the service, should go to the Power Platform API host with the one token.'
Assert-That (@($script:UsageInfo | Where-Object { $_ -like '*Copilot Credit usage report*' }).Count -ge 3 -and @($script:UsageInfo | Where-Object { $_ -like '*waiting*' }).Count -ge 1) 'A: the console should say what it is waiting for.'
Assert-That ($script:AgentCredits.ContainsKey($agentId) -and $script:AgentCredits[$agentId].Consumed -eq 1350.5) 'A: the agent risk register should get the credits per agent.'
Assert-That (@($script:Usage['TopAgents'].Rows).Count -eq 2 -and $script:Usage['TopAgents'].Note -like '*Copilot Credit usage report*') 'A: the top agents list should be filled and name its source.'
$stateA = @($script:Findings | Where-Object { $_.Id -notin '18.6', '18.7' } | ForEach-Object { "$($_.Id)|$($_.Status)|$($_.Title)" }) -join "`n"

# B: plain JSON string (a text content type), one row, and the older call in a different state
foreach ($variant in @(
        @{ Label = 'one row'; Json = (ConvertTo-Json -InputObject @($reportRows[0]) -Compress); Count = 1 }
        @{ Label = 'no rows'; Json = '[]'; Count = 0 }
    )) {
    Reset-State
    Set-Route 'licensing/entitlements/MCSMessages/resources' @($legacyDenied)
    Set-ReportRoutes @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } } @(@{ Status = 200; Body = @{ status = 'Succeeded'; fileName = 'FeatureDetailsPerResource_tenant_a_b_Summary.json.gz' } }) @{ Status = 200; Body = ([string][char]0xFEFF + $variant.Json) }
    Invoke-Usage
    $f6 = Get-OneFinding '18.6'
    Assert-That ($f6.Status -eq 'Info' -and $f6.Value -like "$($variant.Count) resource(s) with consumption since *") "B ($($variant.Label)): the report should be read (got $($f6.Status): $($f6.Detail) $($f6.Value))."
    Assert-That (@($script:Calls | Where-Object { $_.Uri -like '*/files/FeatureDetailsPerResource_tenant_a_b_Summary.json.gz?*' }).Count -eq 1) "B ($($variant.Label)): without a Location header the documented file address should be built from the file name."
}

# C: refused twice
Reset-State
Set-Route 'licensing/entitlements/MCSMessages/resources' @($legacyDenied)
Set-Route 'copilotstudio/licensing/reports/' @(@{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"InsufficientPermissions","message":"The caller must be a Global, Dynamics 365, or Power Platform administrator."}}' }) 'POST'
Invoke-Usage
$f6 = Get-OneFinding '18.6'
Assert-That ($f6.Status -eq 'Unavailable' -and $f6.Confidence -eq 'NotVerified' -and $f6.Title -eq 'Copilot credit consumption by agent') "C: 18.6 should be Not verified when both routes are refused (got $($f6.Status))."
Assert-That ($f6.Detail -eq 'Entitlement insight (GET licensing/entitlements/MCSMessages/resources): HTTP 403 Forbidden - The service returned no error details. Copilot Credit usage report (request, POST copilotstudio/licensing/reports/FeatureDetailsPerResource): HTTP 403 Forbidden - InsufficientPermissions: The caller must be a Global, Dynamics 365, or Power Platform administrator.') "C: the detail should hold the answer of each route (got: $($f6.Detail))."
Assert-That ($f6.Recommendation -like '*public preview*not a service principal*Global Administrator, Power Platform Administrator or Dynamics 365 Administrator role*deprecated*no delegated permission*Licensing > Copilot Studio*' -and $f6.Recommendation -like '*My app registration still gets 403*') 'C: the recommendation should name the preview status, the roles, the deprecated older call and the admin center fallback.'
Assert-That ((@(& $posts)).Count -eq 1 -and $script:Slept -eq 0) 'C: a refused report request should be sent once and not waited for.'
Assert-That ((Get-OneFinding '18.7').Status -eq 'Unavailable') 'C: 18.7 should be Not verified too.'
Assert-That (@($script:Findings | Where-Object { $_.Id -notin '18.6', '18.7' } | ForEach-Object { "$($_.Id)|$($_.Status)|$($_.Title)" }) -join "`n" -eq $stateA) 'C: no other finding of the usage step should change.'
Assert-That (@($script:Limitations | Where-Object { $_.Text -like '*usage report*' }).Count -eq 0) 'C: no limitation should claim the report was used.'

# D: refused to be skipped
Reset-State
$script:RunCreditReport = $false
Set-Route 'licensing/entitlements/MCSMessages/resources' @($legacyDenied)
Invoke-Usage
$f6 = Get-OneFinding '18.6'
Assert-That ($f6.Status -eq 'Unavailable' -and $f6.Detail -like '*The Copilot Credit usage report was not requested (-SkipCreditReport).' -and $f6.Recommendation -like 'Run without -SkipCreditReport*') 'D: with -SkipCreditReport the finding should say the report was not requested.'
Assert-That ((@(& $posts)).Count -eq 0) 'D: with -SkipCreditReport nothing should be requested.'

# E: the older call works; the report is not requested and the finding is what it was
Reset-State
Set-Route 'licensing/entitlements/MCSMessages/resources' @(@{ Status = 200; Body = @{ value = @(@{ resources = @(@{ resourceId = $agentId; environmentId = 'env-prod'; consumed = 42.5; unit = 'Count'; metadata = @{ Feature = 'Generative answers'; ProductName = 'Copilot Studio' } }) }); continuationtoken = '' } })
Invoke-Usage
$f6 = Get-OneFinding '18.6'
Assert-That ($f6.Status -eq 'Info' -and $f6.Value -like '1 resource(s) with consumption since *; 1 matched to inventory agents.' -and $f6.Source -eq 'api.powerplatform.com licensing/entitlements/MCSMessages/resources (entitlement insight)') "E: the older call should be read as before (got: $($f6.Status) $($f6.Value))."
Assert-That (@($f6.Evidence)[0].CreditsConsumed -eq 42.5 -and @($f6.Evidence)[0].Unit -eq 'Count' -and $script:Usage['TopAgents'].Note -eq 'Source: licensing entitlement insight, entitlement MCSMessages. Credits are billing consumption, a proxy for agent usage.') 'E: the evidence and the list note should be unchanged.'
Assert-That ((@(& $posts)).Count -eq 0 -and @($script:Limitations | Where-Object { $_.Area -eq 'Usage' }).Count -eq 0) 'E: no report should be requested and no limitation added.'
Assert-That (@($script:Findings | Where-Object { $_.Id -notin '18.6', '18.7' } | ForEach-Object { "$($_.Id)|$($_.Status)|$($_.Title)" }) -join "`n" -eq $stateA) 'E: the other findings of the usage step should be the same as with the report.'

# F: throttled or broken older call: no fallback
foreach ($st in 429, 500) {
    Reset-State
    Set-Route 'licensing/entitlements/MCSMessages/resources' @(@{ Status = $st; Reason = 'x'; ErrorDetails = '{"error":{"code":"Busy","message":"Later."}}' })
    Invoke-Usage
    $f6 = Get-OneFinding '18.6'
    Assert-That ($f6.Status -eq 'Unavailable' -and (@(& $posts)).Count -eq 0 -and $f6.Detail -like "*HTTP $st*Busy: Later.*" -and $f6.Recommendation -like 'Check permissions or endpoint availability, then verify this item manually.*') "F ($st): the older call failing for another reason should not request a report and should keep its recommendation (got: $($f6.Detail) / $($f6.Recommendation))."
}

# G: report answers
$scenarios = @(
    @{ Label = 'Web timeout on submit'; Submit = @{ Timeout = 'Web' }; Poll = @{ Body = @{} }; File = @{ Body = '[]' }
       Detail = '*(request, POST*): The operation has timed out.'; Advice = '*did not finish (request)*'; TimeoutStage = 'submit' }
    @{ Label = 'Task timeout on submit'; Submit = @{ Timeout = 'Task' }; Poll = @{ Body = @{} }; File = @{ Body = '[]' }
       Detail = '*(request, POST*): The request was canceled due to the configured timeout.'; Advice = '*did not finish (request)*'; TimeoutStage = 'submit' }
    @{ Label = 'timeout on poll'; Submit = @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } }; Poll = @{ Timeout = 'Task' }; File = @{ Body = '[]' }
       Detail = '*(status check, POST*): The request was canceled due to the configured timeout.'; Advice = '*did not finish (status check)*'; TimeoutStage = 'poll' }
    @{ Label = 'timeout on download'; Submit = @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } }; Poll = @{ Body = @{ status = 'Succeeded' }; Headers = @{ Location = $fileUrl } }; File = @{ Timeout = 'Web' }
       Detail = '*(download, POST*): The operation has timed out.'; Advice = '*did not finish (download)*'; TimeoutStage = 'download' }
    @{ Label = '404 on submit'; Submit = @{ Status = 404; Reason = 'Not Found'; ErrorDetails = '{"error":{"code":"NotFound","message":"Licensing reports are not available for the tenant."}}' }; Poll = @{ Status = 200; Body = @{} }; File = @{ Status = 200; Body = '[]' }
       Detail = '*Copilot Credit usage report (request, POST*): HTTP 404 Not Found - NotFound: Licensing reports are not available for the tenant.'; Advice = '*not available for this tenant or cloud*sovereign clouds*' }
    @{ Label = '429 on submit'; Submit = @{ Status = 429; Reason = 'Too Many Requests'; Headers = @{ 'Retry-After' = '120' }; ErrorDetails = '{"error":{"code":"TooManyRequests","message":"Limit reached."}}' }; Poll = @{ Status = 200; Body = @{} }; File = @{ Status = 200; Body = '[]' }
       Detail = '*(request, POST*): HTTP 429 Too Many Requests - TooManyRequests: Limit reached. Retry-After: 120 seconds.'; Advice = '*limits how often reports can be requested*Run the script again later*'; Posts = 1 }
    @{ Label = 'no Location'; Submit = @{ Status = 202; Headers = @{ 'Retry-After' = '5' } }; Poll = @{ Status = 200; Body = @{} }; File = @{ Status = 200; Body = '[]' }
       Detail = '*(request, POST*): HTTP 202 Accepted - The service accepted the report request but did not return a usable report operation address*'; Advice = '*did not finish (request)*' }
    @{ Label = 'Location on another host'; Submit = @{ Status = 202; Headers = @{ Location = 'https://evil.example.net/copilotstudio/licensing/reports/FeatureDetailsPerResource/operations/abc'; 'Retry-After' = '5' } }; Poll = @{ Status = 200; Body = @{} }; File = @{ Status = 200; Body = '[]' }
       Detail = '*usable report operation address*'; Advice = '*did not finish (request)*'; NoHost = 'evil.example.net' }
    @{ Label = 'Location with a credential'; Submit = @{ Status = 202; Headers = @{ Location = "https://user:pw@$PowerPlatformApiHost/copilotstudio/licensing/reports/FeatureDetailsPerResource/operations/abc"; 'Retry-After' = '5' } }; Poll = @{ Status = 200; Body = @{} }; File = @{ Status = 200; Body = '[]' }
       Detail = '*usable report operation address*'; Advice = '*did not finish (request)*' }
    @{ Label = 'Location on another path'; Submit = @{ Status = 202; Headers = @{ Location = "https://$PowerPlatformApiHost/licensing/billingPolicies"; 'Retry-After' = '5' } }; Poll = @{ Status = 200; Body = @{} }; File = @{ Status = 200; Body = '[]' }
       Detail = '*usable report operation address*'; Advice = '*did not finish (request)*' }
    @{ Label = 'operation Failed'; Submit = @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } }; Poll = @{ Status = 200; Body = @{ status = 'Failed'; error = 'Internal problem.' } }; File = @{ Status = 200; Body = '[]' }
       Detail = '*(status check, POST*): HTTP 200 OK - The service could not generate the report: Internal problem.'; Advice = '*did not finish (status check)*' }
    @{ Label = 'unexpected status'; Submit = @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } }; Poll = @{ Status = 200; Body = @{ status = 'Weird' } }; File = @{ Status = 200; Body = '[]' }
       Detail = "*The report operation returned an unexpected status ('Weird')*"; Advice = '*did not finish (status check)*' }
    @{ Label = 'poll 404'; Submit = @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } }; Poll = @{ Status = 404; Reason = 'Not Found'; ErrorDetails = '{"error":{"code":"NotFound","message":"The operation expired."}}' }; File = @{ Status = 200; Body = '[]' }
       Detail = '*(status check, POST*): HTTP 404 Not Found - NotFound: The operation expired.'; Advice = '*not available for this tenant or cloud*' }
    @{ Label = 'never finishes'; Submit = @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '300' } }; Poll = @{ Status = 200; Body = @{ status = 'Running' }; Headers = @{ 'Retry-After' = '300' } }; File = @{ Status = 200; Body = '[]' }
       Detail = '*The report was still being generated after 900 s, so the run stopped waiting (limit 900 s). Run the script again later.'; Advice = '*did not finish (status check)*'; Slept = 900 }
    @{ Label = 'file refused'; Submit = @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } }; Poll = @{ Status = 200; Body = @{ status = 'Succeeded'; fileName = 'a.json.gz' }; Headers = @{ Location = $fileUrl } }; File = @{ Status = 403; Reason = 'Forbidden' }
       Detail = '*(download, POST*): HTTP 403 Forbidden - The service returned no error details.'; Advice = '*Global Administrator, Power Platform Administrator or Dynamics 365 Administrator role*' }
    @{ Label = 'credits missing'; Submit = @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } }; Poll = @{ Status = 200; Body = @{ status = 'Succeeded'; fileName = 'a.json.gz' }; Headers = @{ Location = $fileUrl } }; File = @{ Status = 200; Body = '[{"ResourceID":"x","BilledCredits":1,"NonBilledCredits":"n/a"}]' }
       Detail = '*row 1 has no numeric BilledCredits and NonBilledCredits, so no consumption was read.'; Advice = '*did not finish (download)*' }
    @{ Label = 'not a list'; Submit = @{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } }; Poll = @{ Status = 200; Body = @{ status = 'Succeeded'; fileName = 'a.json.gz' }; Headers = @{ Location = $fileUrl } }; File = @{ Status = 200; Body = '{"error":"nope"}' }
       Detail = '*row 1 has no numeric BilledCredits and NonBilledCredits*'; Advice = '*did not finish (download)*' }
)
foreach ($s in $scenarios) {
    Reset-State
    Set-Route 'licensing/entitlements/MCSMessages/resources' @($legacyDenied)
    Set-ReportRoutes $s.Submit @($s.Poll) $s.File
    Invoke-Usage
    $f6 = Get-OneFinding '18.6'
    Assert-That ($f6.Status -eq 'Unavailable' -and $f6.Confidence -eq 'NotVerified') "G ($($s.Label)): 18.6 should be Not verified (got $($f6.Status): $($f6.Value))."
    Assert-That ($f6.Detail -like $s.Detail) "G ($($s.Label)): the detail should match '$($s.Detail)' (got: $($f6.Detail))."
    Assert-That ($f6.Recommendation -like $s.Advice) "G ($($s.Label)): the recommendation should match '$($s.Advice)' (got: $($f6.Recommendation))."
    Assert-That ((@(& $posts)).Count -eq 1) "G ($($s.Label)): the report should be requested once, never again."
    if ($s.TimeoutStage) {
        $failed = @($script:ApiLog | Where-Object { $_.Status -eq 0 -and -not $_.Ok })
        Assert-That ($failed.Count -eq 1 -and $failed[0].Error -like '*time*out*') "G ($($s.Label)): the timeout should be explicitly logged once."
        Assert-That (@($script:Calls | Where-Object { $_.TimeoutSec -ne 300 }).Count -eq 0) "G ($($s.Label)): every report request should use the configured finite timeout."
        if ($s.TimeoutStage -eq 'submit') { Assert-That ($script:Calls.Count -eq 2 -and $script:Slept -eq 0) "G ($($s.Label)): a submission timeout must not poll, download, retry or wait." }
    }
    if ($s.NoHost) { Assert-That (@($script:Calls | Where-Object { $_.Uri -like "*$($s.NoHost)*" }).Count -eq 0) "G ($($s.Label)): no call, and so no token, should go to $($s.NoHost)." }
    if ($s.Slept) { Assert-That ($script:Slept -eq $s.Slept) "G ($($s.Label)): the run should wait $($s.Slept) s and stop (waited $($script:Slept) s)." }
    Assert-That (@($script:Findings | Where-Object { $_.Id -notin '18.6', '18.7' } | ForEach-Object { "$($_.Id)|$($_.Status)|$($_.Title)" }) -join "`n" -eq $stateA) "G ($($s.Label)): no other finding of the usage step should change."
    Assert-That ((Get-OneFinding '18.7').Status -eq 'Unavailable' -and $script:AgentCredits.Count -eq 0) "G ($($s.Label)): 18.7 should be Not verified and no credits recorded."
}

# ---- 6: the permissions of the token
Reset-State
$payload = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes('{"scp":"ResourceQuery.Resources.Read Licensing.Allocations.Read","tid":"t"}')).TrimEnd('=').Replace('+', '-').Replace('/', '_')
$script:Auth.Tokens[("https://$PowerPlatformApiHost").ToLower()] = @{ Token = "eyJhbGciOiJub25lIn0.$payload.sig"; Expires = (Get-Date).AddHours(1) }
Add-TokenScopeLimitation
Assert-That ($script:Limitations.Count -eq 0) 'The token permissions should not be listed when no call was refused.'
Set-Route 'environmentmanagement/environments' @(@{ Status = 403; Reason = 'Forbidden' })
Set-Route 'licensing/tenantCapacity' @(@{ Status = 401; Reason = 'Unauthorized' })
Set-Route 'resourcequery' @(@{ Status = 500; Reason = 'Internal Server Error' })
[void](Invoke-One 'EnvironmentManagement: list environments' 'environmentmanagement/environments')
[void](Invoke-One 'Licensing: tenant capacity' 'licensing/tenantCapacity')
[void](Invoke-One 'Resource query' 'resourcequery/resources/query' -NoServerRetry)
Add-TokenScopeLimitation
$lim = @($script:Limitations | Where-Object { $_.Area -eq 'Power Platform API' })
Assert-That ($lim.Count -eq 1 -and $lim[0].Text -like '2 call(s) to api.powerplatform.com were refused (HTTP 401 or 403). The access token of this run for api.powerplatform.com carries 2 delegated permission(s): Licensing.Allocations.Read, ResourceQuery.Resources.Read. *api-log.csv*') "The token permissions should be listed once, counting only the refused calls (got: $($lim[0].Text))."
Assert-That (-not $lim[0].Text.Contains('eyJhbGciOiJub25lIn0')) 'The token itself should never be listed.'
$hint = Get-FailureHint 'api.powerplatform.com' 403 $permBody
Assert-That ($hint -like 'The token lacks the delegated permission EnvironmentManagement.Environments.Read.*') 'The data collection health hint should name the missing permission.'
Assert-That ((Get-FailureHint 'api.powerplatform.com' 403 '') -like 'Needs the Power Platform Administrator role (or equivalent) in the tenant.*') 'The data collection health hint should keep the role text.'

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'Failed Power Platform API calls are reported with the service message and an actionable recommendation.'
