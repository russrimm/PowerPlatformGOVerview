<#
.SYNOPSIS
    Checks paged API response shapes without a tenant on PowerShell 7.
.DESCRIPTION
    Exercises the real Invoke-Api with mocked HTTP answers, including empty and
    singleton arrays, malformed later pages, continuation links, and catalog findings.
.PARAMETER ScriptPath
    The review script. Defaults to Invoke-PPCSReview.ps1 above this tools folder.
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
$savedDotsource = $env:PPCS_DOTSOURCE
$env:PPCS_DOTSOURCE = '1'
try { . $ScriptPath }
finally { $env:PPCS_DOTSOURCE = $savedDotsource }

$script:Failures = New-Object System.Collections.Generic.List[string]
$script:Checks = 0
$script:Answers = @()
$script:Calls = New-Object System.Collections.ArrayList
$script:RetryWaits = New-Object System.Collections.ArrayList
$script:PagingUri = "https://$GraphHost/v1.0/copilot/admin/catalog/packages"
$script:PagingResource = "https://$GraphHost"

function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:Checks++
    if (-not $Condition) { $script:Failures.Add($Message) }
}
function Get-AccessTokenFor {
    param([string]$Resource)
    if ($Resource -ne $script:PagingResource) { throw 'Unexpected token resource.' }
    return 'paging-test-token'
}
function Wait-ApiRetry {
    param($Seconds, $Attempt, $MaxAttempts, $Status, $Activity)
    [void]$script:RetryWaits.Add([pscustomobject]@{ Seconds = $Seconds; Attempt = $Attempt; MaxAttempts = $MaxAttempts; Status = $Status; Activity = $Activity })
}
if (-not ('PagingTestException' -as [type])) {
    Add-Type -TypeDefinition @'
public class PagingTestException : System.Exception {
    public object Response;
    public PagingTestException(object response) : base("Mock paging HTTP failure") {
        Response = response;
    }
}
'@
}
function Invoke-WebRequest {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'The test must replace HTTP calls while exercising the real Invoke-Api.')]
    [CmdletBinding()]
    param([string]$Uri, [string]$Method, $Headers, [switch]$UseBasicParsing, [int]$TimeoutSec)
    if ($Method -ne 'GET' -or -not $UseBasicParsing -or $Headers.Authorization -ne 'Bearer paging-test-token') {
        throw 'Unexpected HTTP request options.'
    }
    if ($PSBoundParameters.ContainsKey('TimeoutSec') -and $TimeoutSec -le 0) { throw 'Unexpected HTTP timeout.' }
    $index = $script:Calls.Count
    [void]$script:Calls.Add($Uri)
    if ($index -ge $script:Answers.Count) { throw 'Unexpected HTTP request.' }
    $answer = $script:Answers[$index]
    if ($answer -is [int]) {
        $response = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], $answer))
        [void]$response.Headers.TryAddWithoutValidation('Retry-After', '1')
        $exception = New-Object PagingTestException -ArgumentList $response
        $record = New-Object System.Management.Automation.ErrorRecord($exception, 'PagingTestHttpFailure', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
        $PSCmdlet.ThrowTerminatingError($record)
    }
    return [pscustomobject]@{ StatusCode = 200; Content = $answer; Headers = @{ 'request-id' = 'paging-test-request' } }
}
function Initialize-Paging {
    param([object[]]$Responses)
    $script:Answers = $Responses
    $script:Calls.Clear(); $script:RetryWaits.Clear()
    $script:ApiLog.Clear(); $script:Findings.Clear(); $script:Limitations.Clear()
}
function Invoke-Paging {
    param([switch]$UseContinuationToken, [int]$MaxPages = 100, [switch]$NoServerRetry, [switch]$NoRetry)
    Invoke-Api -Name 'Paging shape test' -Uri $script:PagingUri -Resource $script:PagingResource -Paged -UseContinuationToken:$UseContinuationToken -MaxPages $MaxPages -NoServerRetry:$NoServerRetry -NoRetry:$NoRetry
}
function Assert-ShapeFailure {
    param($Result, [string]$Label, [int]$Page, [int]$Rows = 0)
    Assert-That (-not $Result.Ok -and $Result.Status -eq 200 -and $null -eq $Result.Data -and -not $Result.Truncated) "$Label must fail without returning partial data."
    Assert-That ($Result.Error -like "Page $Page *") "$Label must identify the malformed page."
    Assert-That ($script:ApiLog.Count -eq 1 -and -not $script:ApiLog[0].Ok -and $script:ApiLog[0].Status -eq 200 -and $script:ApiLog[0].Error -eq $Result.Error -and $script:ApiLog[0].Rows -eq $Rows) "$Label must log an explicit failed read."
    Assert-That ($script:RetryWaits.Count -eq 0) "$Label must not retry an HTTP-200 shape failure."
}

# Raw JSON is intentional: serializing a PowerShell array can hide enumeration bugs.
$arrays = @(
    @{ Json = '[]'; Count = 0 }
    @{ Json = '[{"id":"one","displayName":"One"}]'; Count = 1 }
    @{ Json = '[{"id":"one","displayName":"One"},{"id":"two","displayName":"Two"}]'; Count = 2 }
)
foreach ($envelope in @('root', 'value', 'objectResult')) {
    foreach ($array in $arrays) {
        $body = if ($envelope -eq 'root') { $array.Json } else { '{"' + $envelope + '":' + $array.Json + '}' }
        Initialize-Paging @($body)
        $r = Invoke-Paging
        $label = "$envelope with $($array.Count) rows"
        Assert-That ($r.Ok -and $r.Status -eq 200 -and $r.Data -is [System.Array] -and $r.Data.Count -eq $array.Count -and -not $r.Truncated) "$label must preserve its array and count."
        if ($array.Count -gt 0) { Assert-That ($r.Data[0].id -eq 'one') "$label must preserve the first item." }
        if ($array.Count -gt 1) { Assert-That ($r.Data[1].id -eq 'two') "$label must preserve item order." }
        Assert-That ($script:Calls.Count -eq 1 -and $script:ApiLog.Count -eq 1 -and $script:ApiLog[0].Ok -and $script:ApiLog[0].Rows -eq $array.Count) "$label must log the right row count."
    }
}

$invalid = @(
    '', ' ', 'null', '{}', '{"unexpected":"shape"}',
    '"scalar"', '1', 'true',
    '{"value":null}', '{"value":"scalar"}', '{"value":1}', '{"value":true}', '{"value":{}}',
    '{"objectResult":null}', '{"objectResult":"scalar"}', '{"objectResult":1}', '{"objectResult":true}', '{"objectResult":{}}',
    '{"value":null,"objectResult":[]}', '{"value":{},"objectResult":[]}',
    '[null]', '["scalar"]', '[1]', '[true]', '[[]]',
    '{"value":[null]}', '{"objectResult":[{"id":"one"},false]}',
    '{"value":[{"id":"one"},[]]}', '{"value":[', '{"unexpected":',
    '[],"other":[]', '[],"page":[{"id":"injected"}]'
)
foreach ($body in $invalid) {
    Initialize-Paging @($body)
    $r = Invoke-Paging
    Assert-ShapeFailure $r "Invalid first page ($body)" 1
    Assert-That ($script:Calls.Count -eq 1) 'An invalid first page must stop at once.'

    Initialize-Paging @(('{"value":[{"id":"one","displayName":"One"}],"@odata.nextLink":"' + $script:PagingUri + '?page=2"}'), $body)
    $r = Invoke-Paging
    Assert-ShapeFailure $r "Invalid second page ($body)" 2 1
    Assert-That ($script:Calls.Count -eq 2) 'An invalid second page must stop without another request.'
}

foreach ($linkName in @('@odata.nextLink', 'nextLink')) {
    Initialize-Paging @(('{"value":[],"' + $linkName + '":"' + $script:PagingUri + '?page=2"}'), '{"objectResult":[{"id":"two"}]}')
    $r = Invoke-Paging
    Assert-That ($r.Ok -and $r.Data.Count -eq 1 -and $r.Data[0].id -eq 'two' -and $script:Calls.Count -eq 2 -and $script:Calls[1] -eq ($script:PagingUri + '?page=2')) "$linkName must continue after an empty collection."
}
foreach ($tokenName in @('continuationtoken', 'continuationToken')) {
    Initialize-Paging @(('{"value":[{"id":"one"}],"' + $tokenName + '":"a+b /?"}'), '[{"id":"two"}]')
    $r = Invoke-Paging -UseContinuationToken
    Assert-That ($r.Ok -and $r.Data.Count -eq 2 -and $script:Calls.Count -eq 2 -and $script:Calls[1] -eq ($script:PagingUri + '?continuationToken=a%2Bb%20%2F%3F')) "$tokenName must keep the existing escaped token route."
}
$savedUri = $script:PagingUri
try {
    $script:PagingUri += '?api-version=test'
    Initialize-Paging @('{"objectResult":[],"continuationToken":"next"}', '{"value":[]}')
    $r = Invoke-Paging -UseContinuationToken
    Assert-That ($r.Ok -and $r.Data.Count -eq 0 -and $script:Calls[1] -eq ($script:PagingUri + '&continuationToken=next')) 'Continuation tokens must preserve existing query parameters.'
}
finally { $script:PagingUri = $savedUri }
Initialize-Paging @('{"value":[],"continuationToken":"next"}')
$r = Invoke-Paging
Assert-That ($r.Ok -and $script:Calls.Count -eq 1) 'Continuation tokens must remain opt-in.'

foreach ($unsafeLink in @('https://attacker.example/packages', "http://$GraphHost/packages", "https://user@$GraphHost/packages", "https://${GraphHost}:444/packages")) {
    Initialize-Paging @(('{"value":[{"id":"one"}],"nextLink":"' + $unsafeLink + '"}'))
    $r = Invoke-Paging
    Assert-That ($r.Ok -and $r.Truncated -and $r.Data.Count -eq 1 -and $script:Calls.Count -eq 1 -and $script:Limitations.Count -eq 1) 'Unsafe links must remain unfollowed and results explicitly incomplete.'
}
Initialize-Paging @(('{"value":[{"id":"one"}],"nextLink":"' + $script:PagingUri + '?page=2"}'))
$r = Invoke-Paging -MaxPages 1
Assert-That ($r.Ok -and $r.Truncated -and $script:Calls.Count -eq 1) 'The page cap must retain its existing truncation behavior.'

foreach ($status in @(429, 503)) {
    Initialize-Paging @($status, '{"value":[{"id":"one"}]}')
    $r = Invoke-Paging
    Assert-That ($r.Ok -and $r.Data.Count -eq 1 -and $script:Calls.Count -eq 2 -and $script:RetryWaits.Count -eq 1 -and $script:RetryWaits[0].Status -eq $status) "HTTP $status must retain retry behavior."
}
Initialize-Paging @(503)
$r = Invoke-Paging -NoServerRetry
Assert-That (-not $r.Ok -and $r.Status -eq 503 -and $script:Calls.Count -eq 1 -and $script:RetryWaits.Count -eq 0) 'NoServerRetry must still skip server retries.'
Initialize-Paging @(429, '{"value":[]}')
$r = Invoke-Paging -NoServerRetry
Assert-That ($r.Ok -and $script:Calls.Count -eq 2 -and $script:RetryWaits.Count -eq 1) 'NoServerRetry must still allow throttle retries.'
Initialize-Paging @(429)
$r = Invoke-Paging -NoRetry
Assert-That (-not $r.Ok -and $r.Status -eq 429 -and $script:Calls.Count -eq 1 -and $script:RetryWaits.Count -eq 0) 'NoRetry must still prevent a second request.'

Initialize-Paging @('{"unexpected":"shape"}')
$r = Invoke-Api -Name 'Nonpaged object test' -Uri $script:PagingUri -Resource $script:PagingResource
Assert-That ($r.Ok -and $r.Data.unexpected -eq 'shape') 'Nonpaged responses must not acquire collection validation.'

foreach ($responses in @(
    @{ Answers = @('{"unexpected":"shape"}'); Page = 1 }
    @{ Answers = @(('{"value":[{"id":"one","displayName":"One"}],"nextLink":"' + $script:PagingUri + '?page=2"}'), '{"value":null}'); Page = 2 }
)) {
    Initialize-Paging $responses.Answers
    Test-M365AgentCatalog
    Assert-That ($script:Findings.Count -eq 1 -and $script:Findings[0].Title -eq 'Microsoft 365 agent catalog' -and $script:Findings[0].Status -eq 'Unavailable' -and $script:Findings[0].Confidence -eq 'NotVerified') 'A malformed catalog must be Not verified, not an empty catalog.'
    Assert-That ($script:Findings[0].Detail -like '*not in the documented shape*' -and $script:Findings[0].Detail -like "*Page $($responses.Page) *" -and $script:Findings[0].Value -notlike '*no agent packages*') 'The catalog finding must explain the shape failure.'
    Assert-That ($script:Calls.Count -eq $responses.Page) 'A malformed catalog must not request pending packages.'
}
Initialize-Paging @('{"value":[]}', '{"value":[]}')
Test-M365AgentCatalog
Assert-That ($script:Findings.Count -eq 2 -and $script:Findings[0].Status -eq 'Info' -and $script:Findings[0].Value -eq 'The catalog returned no agent packages') 'A genuinely empty catalog must retain its informational finding.'

if ($script:Failures.Count -gt 0) {
    foreach ($failure in $script:Failures) { Write-Error $failure -ErrorAction Continue }
    throw "$($script:Failures.Count) of $script:Checks paging checks failed."
}
Write-Output "$script:Checks paging checks passed on PowerShell $($PSVersionTable.PSVersion)."
