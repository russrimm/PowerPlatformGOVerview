<#
.SYNOPSIS
    Checks that response headers (Retry-After, request IDs, Location, error hints) are read on PowerShell 7 and on Windows PowerShell 5.1.
.DESCRIPTION
    Windows PowerShell 5.1 does not load System.Net.Http, so naming one of its types in the script threw there and the code that read
    Retry-After, request IDs and Location headers swallowed the error and returned nothing. This test sends real HTTP requests to a
    server on the loopback address (nothing leaves the machine), so the responses are the real objects of the edition that runs the test:
    HttpWebResponse and Dictionary headers on Windows PowerShell 5.1, HttpResponseMessage on PowerShell 7. It does not load System.Net.Http
    itself, which would hide the problem. The header helpers are called directly, and the real Invoke-Api reads a throttled answer and
    waits for the time the service named. Only the token, the sleep and the address of the service are replaced.
    It exits with code 1 when anything is wrong. It is one of the Windows PowerShell 5.1 smoke tests: it deliberately has no #requires line and runs on PowerShell 7 and on
    Windows PowerShell 5.1 in CI, because only the real HttpWebResponse objects of Windows PowerShell 5.1 exercise the header code that exists for that edition.
.EXAMPLE
    .\tools\Test-ResponseHeaders.ps1
#>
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

if (-not ('HeaderLoopbackServer' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
// Answers every request on 127.0.0.1 from its query string: code=<status>&h=<Name: value>|<Name: value>.
public class HeaderLoopbackServer {
    private TcpListener listener;
    public int Port;
    public HeaderLoopbackServer() {
        listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        Port = ((IPEndPoint)listener.LocalEndpoint).Port;
        Thread t = new Thread(Serve);
        t.IsBackground = true;
        t.Start();
    }
    public void Stop() { try { listener.Stop(); } catch (Exception) { } }
    private void Serve() {
        while (true) {
            TcpClient c;
            try { c = listener.AcceptTcpClient(); } catch (Exception) { return; }
            try { Handle(c); } catch (Exception) { } finally { c.Close(); }
        }
    }
    private void Handle(TcpClient c) {
        NetworkStream s = c.GetStream();
        byte[] buf = new byte[8192];
        int n = s.Read(buf, 0, buf.Length);
        string first = Encoding.ASCII.GetString(buf, 0, n).Split('\n')[0];
        string target = first.Split(' ')[1];
        int q = target.IndexOf('?');
        string query = q >= 0 ? target.Substring(q + 1) : "";
        int code = 200;
        string headers = "";
        foreach (string pair in query.Split('&')) {
            int e = pair.IndexOf('=');
            if (e < 0) continue;
            string k = pair.Substring(0, e);
            string v = Uri.UnescapeDataString(pair.Substring(e + 1));
            if (k == "code") code = int.Parse(v);
            else if (k == "h") headers = v;
        }
        string body = "{\"value\":[]}";
        StringBuilder sb = new StringBuilder();
        sb.Append("HTTP/1.1 " + code + " Status\r\n");
        foreach (string h in headers.Split('|')) { if (h.Length > 0) sb.Append(h + "\r\n"); }
        sb.Append("Content-Type: application/json\r\nContent-Length: " + body.Length + "\r\nConnection: close\r\n\r\n" + body);
        byte[] o = Encoding.UTF8.GetBytes(sb.ToString());
        s.Write(o, 0, o.Length);
        s.Flush();
    }
}
'@
}

$server = New-Object HeaderLoopbackServer
$netHttpLoaded = @([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'System.Net.Http' }).Count -gt 0
if ($PSVersionTable.PSEdition -eq 'Desktop') {
    Write-Output "Windows PowerShell: System.Net.Http loaded before the requests: $netHttpLoaded (the failure this test guards against needs it not loaded)."
}

function Get-LoopbackUrl {
    param([int]$Code, [string[]]$Header = @())
    $h = [uri]::EscapeDataString(($Header -join '|'))
    "http://127.0.0.1:$($server.Port)/answer?code=$Code&h=$h"
}

# The real response of the running edition: a failed call as the error record that Invoke-WebRequest throws, a successful one as the response.
function Get-FailedCall {
    param([int]$Code, [string[]]$Header = @())
    try { Invoke-WebRequest -Uri (Get-LoopbackUrl $Code $Header) -UseBasicParsing -ErrorAction Stop | Out-Null }
    catch { return $_ }
    throw "The loopback server answered $Code without an error."
}
function Get-Answer {
    param([int]$Code, [string[]]$Header = @())
    Invoke-WebRequest -Uri (Get-LoopbackUrl $Code $Header) -UseBasicParsing -ErrorAction Stop
}

try {
    # ---- Retry-After on a throttled answer
    $fail = Get-FailedCall 429 @('Retry-After: 17')
    Assert-That ((Get-HttpStatus $fail) -eq 429) 'The loopback 429 should be read as HTTP 429.'
    Assert-That ((Get-RetryAfterSeconds $fail 3) -eq 17) "Retry-After: 17 should wait 17 seconds, not the default (got $(Get-RetryAfterSeconds $fail 3))."
    Assert-That ((Get-RetryAfterSeconds (Get-FailedCall 429 @('Retry-After: 900')) 3) -eq 120) 'A long Retry-After should be capped at 120 seconds.'
    Assert-That ((Get-RetryAfterSeconds (Get-FailedCall 429) 5) -eq 5) 'Without a Retry-After header the default wait applies.'
    Assert-That ((Get-RetryAfterSeconds (Get-FailedCall 429 @('Retry-After: soon')) 5) -eq 5) 'A Retry-After that is neither seconds nor a date uses the default wait.'
    Assert-That ((Get-RetryAfterSeconds (Get-FailedCall 429 @('Retry-After: 0')) 5) -eq 5) 'Retry-After: 0 uses the default wait.'
    $inFortyFive = [DateTimeOffset]::UtcNow.AddSeconds(45).ToString('r', [System.Globalization.CultureInfo]::InvariantCulture)
    $viaDate = Get-RetryAfterSeconds (Get-FailedCall 503 @("Retry-After: $inFortyFive")) 3
    Assert-That ($viaDate -ge 30 -and $viaDate -le 46) "Retry-After given as an HTTP date 45 seconds ahead should wait about 45 seconds (got $viaDate)."
    $inThePast = [DateTimeOffset]::UtcNow.AddSeconds(-60).ToString('r', [System.Globalization.CultureInfo]::InvariantCulture)
    Assert-That ((Get-RetryAfterSeconds (Get-FailedCall 429 @("Retry-After: $inThePast")) 4) -eq 4) 'A Retry-After date in the past uses the default wait.'

    # ---- request IDs and error hints on a failed answer
    $ids = @('x-ms-correlation-request-id', 'request-id', 'x-ms-request-id', 'x-ms-correlation-id')
    $failIds = Get-FailedCall 503 @('x-ms-request-id: req-xms', 'request-id: req-plain')
    Assert-That ((Get-HeaderValue $failIds.Exception.Response.Headers $ids) -eq 'req-plain') 'The request ID should be read, in the order of the names asked for.'
    $failCorr = Get-FailedCall 500 @('X-MS-Correlation-Request-Id: corr-1', 'request-id: req-plain')
    Assert-That ((Get-HeaderValue $failCorr.Exception.Response.Headers $ids) -eq 'corr-1') 'The correlation request ID comes first and header names are not case sensitive.'
    Assert-That ((Get-HeaderValue (Get-FailedCall 500).Exception.Response.Headers $ids) -eq '') 'A response without a request ID should give an empty text.'
    $hint = Get-HttpErrorHint (Get-FailedCall 401 @('x-ms-error-code: AuthorizationFailure', 'WWW-Authenticate: Bearer error="insufficient_claims", claims="abc"'))
    Assert-That ($hint -match 'x-ms-error-code: AuthorizationFailure') "The x-ms-error-code header should be in the hint (got '$hint')."
    Assert-That ($hint -match 'WWW-Authenticate error: insufficient_claims' -and $hint -notmatch 'abc') "The challenge error, never its claims, should be in the hint (got '$hint')."

    # ---- headers of a successful answer (the Copilot Credit usage report reads Location and Retry-After from these)
    $ok = Get-Answer 202 @('Location: https://api.powerplatform.com/copilotstudio/licensing/reports/FeatureDetailsPerResource/operations/abc', 'Retry-After: 9')
    Assert-That ((Get-HeaderValue $ok.Headers @('Location')) -eq 'https://api.powerplatform.com/copilotstudio/licensing/reports/FeatureDetailsPerResource/operations/abc') 'The Location header of a successful answer should be read.'
    Assert-That ((Get-HeaderValue $ok.Headers @('Retry-After')) -eq '9') 'The Retry-After header of a successful answer should be read.'
    Assert-That ((Get-HeaderValue $ok.Headers @('x-ms-missing', 'Retry-After')) -eq '9') 'The next name is tried when the first header is absent.'
    Assert-That ((Get-HeaderValue $ok.Headers @('x-ms-missing')) -eq '') 'An absent header should give an empty text.'

    # ---- shapes that the other tests use to stand in for a response
    Assert-That ((Get-HeaderValue @{ 'Retry-After' = '7' } @('Retry-After')) -eq '7') 'A plain dictionary of headers should still be read.'
    Assert-That ((Get-HeaderValue $null @('Retry-After')) -eq '') 'No headers should give an empty text.'

    # ---- the real Invoke-Api reads a throttled answer: it waits as long as the service said and keeps the request ID
    function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
    $script:Slept = 0
    function Start-Sleep { param([int]$Seconds, [int]$Milliseconds) $script:Slept += $Seconds }
    function Invoke-WebRequest {
        [CmdletBinding()]
        param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
        # The service address is replaced by the loopback server; the query string says how it answers.
        $local = $Uri -replace '^https://[^/]+', "http://127.0.0.1:$($server.Port)"
        Microsoft.PowerShell.Utility\Invoke-WebRequest -Uri $local -Method $Method -UseBasicParsing -ErrorAction Stop -TimeoutSec 30
    }
    $throttled = Get-LoopbackUrl 429 @('Retry-After: 7', 'x-ms-request-id: req-throttled')
    $throttled = $throttled -replace '^http://127.0.0.1:\d+', "https://$PowerPlatformApiHost"
    $script:ApiLog.Clear()
    $r = Invoke-Api -Name 'throttled call' -Uri $throttled -Resource "https://$PowerPlatformApiHost"
    Assert-That (-not $r.Ok -and $r.Status -eq 429) 'The throttled call should end as a failure with HTTP 429 after its retries.'
    Assert-That ($script:Slept -eq 28) "Four retries should each wait the 7 seconds the service asked for (waited $($script:Slept) s in total)."
    $logged = @($script:ApiLog | Where-Object { $_.Name -eq 'throttled call' })
    Assert-That ($logged.Count -eq 1 -and $logged[0].RequestId -eq 'req-throttled') "The request ID of the failed call should be in the API log (got '$($logged[0].RequestId)')."
}
finally { $server.Stop() }

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks response header checks failed."
}
Write-Output "PASS: $checks response header checks."
