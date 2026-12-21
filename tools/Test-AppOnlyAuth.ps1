<#
.SYNOPSIS
    Checks the sign-in as an application (-AuthMethod ClientSecret and Certificate) against a mocked token endpoint and a made-up tenant, with no sign-in and no network.

.DESCRIPTION
    Part 1 loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every token request with a made-up answer and runs the real functions. It covers:
      1. the token request for a client secret and for a certificate (its address, form fields and time limit); the client assertion is decoded (header and claims) and its
         signature is verified with the public key of the certificate, and fails with another key; a 429 or a server error is tried again, a refusal is not;
      2. tokens: one for each resource, reused while valid, asked for again once the one held is within five minutes of its end (expires_in is respected, a missing one
         counts as ten minutes), a resource whose request failed is named once and not asked again for a minute, and a later success clears that;
      3. every check made before any call: -ClientId (and not the default client), -TenantId (a domain or an ID, never organizations, common or consumers), exactly one
         certificate source, a secret in PPCS_CLIENT_SECRET, a certificate that opens, has an RSA private key and is inside its validity period (a warning when it ends within
         30 days), a certificate found by its thumbprint in the certificate store, and -UseAdminModules and -AccessToken refused, each with what is wrong and what to do;
      4. the identity: the claims of an application token (a v1 and a v2 token, with and without idtyp) and of a user token; Initialize-Auth for each method (the tenant from
         the token or from the OpenID configuration document, a refused secret, an Az session and a token that belong to a service principal); the tokens that an app-only
         Az run asks for at the start (Microsoft Graph and each Dataverse environment, once each, and nothing for a person or for a secret or certificate run); the console
         line, the run identity, the method text and the scope text;
      5. the wording: the permission advice, the failure hints, the Copilot read advice, the Limitations text and the coverage groups say application permission, role or
         application user, with the Copilot reads that accept a signed-in user only as a group of their own, and the wording for a person is unchanged; the sign-in errors, at
         the start and during the run (AADSTS700024 and AADSTS50196 say what to do);
      6. the secret: Protect-ErrorText, Get-HttpErrorText, the API log, the error log, the partial results and the console never hold the client secret or the PFX password,
         also when the service echoes the secret back.
    Part 2 starts the real script in separate PowerShell processes against tools\EndToEndMock.ps1, whose token endpoint checks the secret or the signed client assertion:
      7. a whole review with a client secret (every format, -FailOn): the identity on every cover, run-summary.json, the Not verified groups, no credit usage report request,
         one token request for each resource, and the secret in no console line and no file (also inside the Word and PowerPoint files), although the mocked service echoes it;
      8. the same review with tokens that are always about to expire: every token is asked for again, the findings are the same and a drift report follows;
      9. a review with a certificate in a PFX file and -Redact: the mocked service verifies the signature of the assertion, and the application ID and the PFX password are in
         no file;
     10. a review that is stopped and resumed (the checkpoint holds no credential and is tied to -ClientId), a resource whose token cannot be had (named once, not asked for
         again at every call), an inventory that is refused, and a refused secret, certificate, application or missing secret (an ERROR with the cause and what to do, and no call);
     11. -Profile Deep does not turn on the admin modules for an application sign-in;
     12. a whole review through an Az session that belongs to an application (-AuthMethod Az, the Az.Accounts commands answered by the mock): it runs as an app-only run, and its
         Microsoft Graph and Dataverse tokens are asked for before the first call to those services, once each.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.

.PARAMETER ScriptPath
    The script to test. Default: Invoke-PPCSReview.ps1 in the folder above this one.

.PARAMETER KeepPath
    Folder to write the run folders to (and keep) so you can open them. Without it they are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-AppOnlyAuth.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
$ScriptPath = (Resolve-Path -LiteralPath $ScriptPath).Path
$mock = Join-Path $toolsDir 'EndToEndMock.ps1'
$hostExe = (Get-Process -Id $PID).Path

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# The made-up application, tenant and credentials. A secret and a password that nobody else knows, so a match anywhere is a leak.
$appId = '11111111-2222-4333-8444-555555555555'
$otherAppId = '99999999-8888-4777-8666-555555555555'
$tenantDomain = 'contoso.onmicrosoft.com'
$tenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'
$spObject = '0d8c1f52-6a3e-4b79-8f21-a4b6c3d9e870'
$secret = 'zQ8~' + [guid]::NewGuid().ToString('N') + '_Xk'
$pfxPassword = 'Pw-' + [guid]::NewGuid().ToString('N')
$defaultClient = '1950a258-227b-4e31-a9cf-717495945fc2'
$envNames = @('PPCS_CLIENT_SECRET', 'PPCS_CERTIFICATE_PASSWORD', 'PPCS_E2E_ARGS', 'PPCS_E2E_SCENARIO', 'PPCS_E2E_AUTH', 'PPCS_E2E_CLIENT_ID', 'PPCS_E2E_TOKEN_LOG', 'PPCS_E2E_EXPECT_SECRET',
    'PPCS_E2E_AZ', 'PPCS_E2E_AZ_LOG',
    'PPCS_E2E_CERT_B64', 'PPCS_E2E_ECHO_SECRET', 'PPCS_E2E_EXPIRES_IN', 'PPCS_E2E_FAIL_RESOURCE', 'PPCS_E2E_KILL_AT', 'PPCS_E2E_TENANT', 'PPCS_ACCESS_TOKEN')

$root = if ($KeepPath) { $KeepPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-apponly-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force $root | Out-Null

foreach ($n in $envNames) { Remove-Item "Env:\$n" -ErrorAction SilentlyContinue }
$env:PPCS_DOTSOURCE = '1'
. $ScriptPath -TenantId $tenantDomain -AuthMethod ClientSecret -ClientId $appId -OutputPath (Join-Path $root 'dot-source-output') -SkipDrift 3>$null

# ---- the functions that reach the network, and the clock
if (-not ('AppAuthTestException' -as [type])) {
    Add-Type -TypeDefinition @'
public class AppAuthTestException : System.Exception {
    public object Response;
    public AppAuthTestException(string message, object response) : base(message) { Response = response; }
}
'@
}
$script:RestCalls = New-Object System.Collections.ArrayList
$script:RestHandler = { throw 'This test set no answer for the token endpoint.' }
$script:Slept = 0
$script:TokenCounter = 0
function Start-Sleep { param([int]$Seconds, [int]$Milliseconds) $script:Slept += $Seconds }
function Invoke-RestMethod {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Body, $Headers, $ContentType, $TimeoutSec, [Parameter(ValueFromRemainingArguments)]$Rest)
    $copy = @{}
    if ($Body -is [System.Collections.IDictionary]) { foreach ($k in $Body.Keys) { $copy[[string]$k] = [string]$Body[$k] } }
    $call = [pscustomobject]@{ Uri = $Uri; Method = $Method; Body = $copy; ContentType = [string]$ContentType; TimeoutSec = $TimeoutSec }
    [void]$script:RestCalls.Add($call)
    $result = & $script:RestHandler $call
    if ($result -is [System.Management.Automation.ErrorRecord]) { $PSCmdlet.ThrowTerminatingError($result) }
    return $result
}
$script:WebCalls = New-Object System.Collections.ArrayList
$script:WebHandler = { [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' } }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, $TimeoutSec)
    $call = [pscustomobject]@{ Uri = $Uri; Method = $Method; Authorization = [string]$Headers.Authorization }
    [void]$script:WebCalls.Add($call)
    $result = & $script:WebHandler $call
    if ($result -is [System.Management.Automation.ErrorRecord]) { $PSCmdlet.ThrowTerminatingError($result) }
    return $result
}

function Build-TestJwt {
    param([System.Collections.IDictionary]$Claims)
    $enc = { param([string]$Text) [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Text)).TrimEnd('=').Replace('+', '-').Replace('/', '_') }
    return (& $enc '{"alg":"none","typ":"JWT"}') + '.' + (& $enc ($Claims | ConvertTo-Json -Compress)) + '.sig'
}
# What the token endpoint answers for a good request: an app-only token for the resource (a new one each time, so a reused token can be told from a new one).
function Build-TokenAnswer {
    param([string]$Resource, [int]$ExpiresIn = 3599, [hashtable]$Claims = @{}, [switch]$NoExpiry)
    $script:TokenCounter++
    $c = [ordered]@{ tid = $tenantGuid; appid = $appId; oid = $spObject; idtyp = 'app'; aud = $Resource; jti = "token-$($script:TokenCounter)" }
    foreach ($k in $Claims.Keys) { if ($null -eq $Claims[$k]) { $c.Remove($k) } else { $c[$k] = $Claims[$k] } }
    $answer = [ordered]@{ token_type = 'Bearer'; access_token = (Build-TestJwt $c) }
    if (-not $NoExpiry) { $answer.expires_in = $ExpiresIn; $answer.ext_expires_in = $ExpiresIn }
    return [pscustomobject]$answer
}
# What the endpoint answers for a refused request: an HTTP error with a JSON body.
function Build-ErrorAnswer {
    param([int]$Status, [string]$Body)
    $resp = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], $Status))
    $resp.Content = New-Object System.Net.Http.StringContent($Body)
    $ex = New-Object AppAuthTestException("Response status code does not indicate success: $Status.", $resp)
    $er = New-Object System.Management.Automation.ErrorRecord($ex, 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
    $er.ErrorDetails = New-Object System.Management.Automation.ErrorDetails($Body)
    return $er
}
function Build-OAuthBody {
    param([string]$Code, [string]$Text, [string]$Echo = '')
    return (@{ error = 'invalid_client'; error_description = "AADSTS${Code}: $Text$Echo Trace ID: 0b5a7d1e Correlation ID: 4f1c1f0e Timestamp: 2026-12-20 12:00:00Z"; error_codes = @([int]$Code) } | ConvertTo-Json -Compress)
}
function Get-ResourceOf { param($Call) ([string]$Call.Body['scope']) -replace '/\.default$', '' }

function Get-Thrown {
    param([scriptblock]$Action)
    try { & $Action | Out-Null; return $null } catch { return $_ }
}
function Assert-UserError {
    param([string]$Name, [scriptblock]$Action, [string]$Pattern)
    $before = $script:RestCalls.Count
    $e = Get-Thrown $Action
    Assert-That ($null -ne $e -and $e.FullyQualifiedErrorId -ceq 'PPCSUserError') "$Name should be refused with a message for a person (got $(if ($e) { $e.FullyQualifiedErrorId } else { 'no error' }))."
    if ($e) {
        $text = "$($e.Exception.Message) $($e.ErrorDetails.RecommendedAction)"
        Assert-That ($e.Exception.Message -like $Pattern) "$Name should say what is wrong (message: $($e.Exception.Message))."
        Assert-That (-not [string]::IsNullOrWhiteSpace([string]$e.ErrorDetails.RecommendedAction)) "$Name should say what to do."
        Assert-That (-not $text.Contains($secret) -and -not $text.Contains($pfxPassword)) "$Name must not show the secret or the password."
    }
    Assert-That ($script:RestCalls.Count -eq $before) "$Name should be refused before any call is made."
}

# One case of the sign-in state: the method, the tenant, the parameters that were given and nothing left over from the case before.
function Initialize-Case {
    param([string]$Method = 'ClientSecret', [string]$Tenant = $tenantDomain, [string]$Client = $appId, [string[]]$Bound = @('TenantId', 'AuthMethod', 'ClientId'), [string]$Thumbprint = '', [string]$CertPath = '')
    $a = $script:Auth
    $a.Method = $Method; $a.Tenant = $Tenant; $a.TenantGuid = ''; $a.User = ''; $a.AppOnly = $false; $a.AppId = ''
    $a.Tokens = @{}; $a.TokenFailedAt = @{}; $a.ClientSecret = $null; $a.Certificate = $null; $a.Secrets = @(); $a.Refresh = $null; $a.StaticToken = $null
    $script:TokenFailureNoted = @{}
    Set-Variable -Name ClientId -Value $Client -Scope Script
    # The parameter refuses an e-mail address, a URL and the like when it is bound; the checks of Test-AuthSetting read the tenant of the sign-in state, which is set below.
    try { Set-Variable -Name TenantId -Value $Tenant -Scope Script -ErrorAction Stop } catch { Write-Verbose 'The parameter does not take this value.' }
    Set-Variable -Name AuthMethod -Value $Method -Scope Script
    Set-Variable -Name CertificateThumbprint -Value $Thumbprint -Scope Script
    Set-Variable -Name CertificatePath -Value $CertPath -Scope Script
    Set-Variable -Name UseAdminModules -Value ([switch]$false) -Scope Script
    $script:Bound = $Bound
    $script:RunCreditReport = $true
    $script:RestCalls.Clear(); $script:WebCalls.Clear()
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear()
    $script:Slept = 0
    $script:Redaction.Active = $false
    $script:RestHandler = { throw 'This test set no answer for the token endpoint.' }
    $script:WebHandler = { [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' } }
}
function Get-ConsoleText {
    param([scriptblock]$Action)
    return ((& $Action *>&1 | Out-String))
}

# ---- throwaway certificates: one that the mocked tenant knows, one that it does not, and the ones with a defect
function Build-TestCertificate {
    param([string]$Subject = 'CN=GOVerview test', [int]$DaysBefore = 2, [int]$DaysAfter = 365, [switch]$Ec)
    $hash = [System.Security.Cryptography.HashAlgorithmName]::SHA256
    if ($Ec) {
        $key = [System.Security.Cryptography.ECDsa]::Create([System.Security.Cryptography.ECCurve]::CreateFromFriendlyName('nistP256'))
        $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new($Subject, $key, $hash)
    }
    else {
        $key = [System.Security.Cryptography.RSA]::Create(2048)
        $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new($Subject, $key, $hash, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    }
    return $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddDays(-$DaysBefore), [DateTimeOffset]::UtcNow.AddDays($DaysAfter))
}
function Save-TestPfx {
    param($Certificate, [string]$Path, [string]$FileSecret = '')
    $type = [System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx
    $bytes = if ($FileSecret) { $Certificate.Export($type, $FileSecret) } else { $Certificate.Export($type) }
    [System.IO.File]::WriteAllBytes($Path, $bytes)
    return $Path
}
function ConvertFrom-TestBase64Url {
    param([string]$Text)
    $s = $Text.Replace('-', '+').Replace('_', '/')
    switch ($s.Length % 4) { 2 { $s += '==' } 3 { $s += '=' } }
    return [Convert]::FromBase64String($s)
}
function Test-AssertionSignature {
    param([string]$Assertion, $Certificate)
    $p = $Assertion.Split('.')
    $rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPublicKey($Certificate)
    return $rsa.VerifyData([System.Text.Encoding]::ASCII.GetBytes("$($p[0]).$($p[1])"), (ConvertFrom-TestBase64Url $p[2]), [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pss)
}

$certA = Build-TestCertificate 'CN=GOVerview test A'
$certB = Build-TestCertificate 'CN=GOVerview test B'
$certDir = Join-Path $root 'certs'
New-Item -ItemType Directory -Force $certDir | Out-Null
$pfxA = Save-TestPfx $certA (Join-Path $certDir 'a.pfx') $pfxPassword
$pfxANoPassword = Save-TestPfx $certA (Join-Path $certDir 'a-nopassword.pfx')
$pfxB = Save-TestPfx $certB (Join-Path $certDir 'b.pfx') $pfxPassword
$cerA = Join-Path $certDir 'a.cer'
[System.IO.File]::WriteAllBytes($cerA, $certA.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert))
$pfxExpired = Save-TestPfx (Build-TestCertificate 'CN=expired' -DaysBefore 400 -DaysAfter -1) (Join-Path $certDir 'expired.pfx')
$pfxFuture = Save-TestPfx (Build-TestCertificate 'CN=future' -DaysBefore -10 -DaysAfter 375) (Join-Path $certDir 'future.pfx')
$pfxSoon = Save-TestPfx (Build-TestCertificate 'CN=soon' -DaysBefore 300 -DaysAfter 10) (Join-Path $certDir 'soon.pfx')
$pfxEc = Save-TestPfx (Build-TestCertificate 'CN=ec' -Ec) (Join-Path $certDir 'ec.pfx')
$notPfx = Join-Path $certDir 'not-a-certificate.pfx'
[System.IO.File]::WriteAllText($notPfx, 'this is not a certificate')

$sha = [System.Security.Cryptography.SHA256]::Create()
$thumbA256 = ([Convert]::ToBase64String($sha.ComputeHash($certA.RawData))).TrimEnd('=').Replace('+', '-').Replace('/', '_')

$store = $null
try {
    # ======================================================================== part 1
    # ---- 1. the client assertion
    $aud = "https://login.microsoftonline.com/$tenantDomain/oauth2/v2.0/token"
    $assertion = Get-ClientAssertion -Certificate $certA -Application $appId -Audience $aud
    $parts = $assertion.Split('.')
    Assert-That ($parts.Count -eq 3 -and $assertion -match '^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$') 'A client assertion should be three base64url parts.'
    $header = [System.Text.Encoding]::UTF8.GetString((ConvertFrom-TestBase64Url $parts[0])) | ConvertFrom-Json
    $claims = [System.Text.Encoding]::UTF8.GetString((ConvertFrom-TestBase64Url $parts[1])) | ConvertFrom-Json
    Assert-That ($header.alg -ceq 'PS256' -and $header.typ -ceq 'JWT' -and $header.'x5t#S256' -ceq $thumbA256 -and @($header.PSObject.Properties).Count -eq 3) "The header should be alg PS256, typ JWT and x5t#S256 (the SHA-256 thumbprint of the certificate): $($header | ConvertTo-Json -Compress)."
    Assert-That ($claims.aud -ceq $aud -and $claims.iss -ceq $appId -and $claims.sub -ceq $appId) 'The audience is the token endpoint, and the issuer and the subject are the application.'
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    Assert-That ([long]$claims.exp - [long]$claims.nbf -eq 600 -and [Math]::Abs($now - [long]$claims.nbf) -le 60 -and [long]$claims.iat -eq [long]$claims.nbf) 'The assertion should be valid for ten minutes from now (exp, nbf and iat).'
    Assert-That ([guid]::TryParse([string]$claims.jti, [ref][guid]::Empty)) 'The jti should be a GUID.'
    Assert-That (Test-AssertionSignature $assertion $certA) 'The signature should verify with the public key of the certificate (RSA, PSS padding, SHA-256).'
    Assert-That (-not (Test-AssertionSignature $assertion $certB)) 'The signature should not verify with the key of another certificate.'
    $tampered = $parts[0] + '.' + ((ConvertTo-Json -InputObject ([ordered]@{ aud = $aud; iss = $otherAppId; sub = $otherAppId }) -Compress | ForEach-Object { [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($_)).TrimEnd('=').Replace('+', '-').Replace('/', '_') })) + '.' + $parts[2]
    Assert-That (-not (Test-AssertionSignature $tampered $certA)) 'A changed claim should break the signature.'
    $second = Get-ClientAssertion -Certificate $certA -Application $appId -Audience $aud
    $claims2 = [System.Text.Encoding]::UTF8.GetString((ConvertFrom-TestBase64Url $second.Split('.')[1])) | ConvertFrom-Json
    Assert-That ($claims2.jti -cne $claims.jti) 'Every assertion should have its own jti.'

    # ---- 2. the token request
    Initialize-Case -Method ClientSecret
    $env:PPCS_CLIENT_SECRET = $secret
    Test-AuthSetting
    $script:RestHandler = { param($Call) Build-TokenAnswer (Get-ResourceOf $Call) }
    $tokenAnswer = Request-AppToken -Resource 'https://api.powerplatform.com'
    $call = $script:RestCalls[0]
    Assert-That ($script:RestCalls.Count -eq 1 -and $call.Method -eq 'Post' -and $call.Uri -ceq $aud) "The secret request should be a POST to the token endpoint of the tenant (got $($call.Method) $($call.Uri))."
    Assert-That ($call.ContentType -ceq 'application/x-www-form-urlencoded' -and [int]$call.TimeoutSec -gt 0 -and [int]$call.TimeoutSec -le 120) 'The request should be form encoded and have a time limit.'
    Assert-That ((@($call.Body.Keys | Sort-Object) -join ',') -ceq 'client_id,client_secret,grant_type,scope') "The secret request should hold client_id, client_secret, grant_type and scope and nothing else (got $((@($call.Body.Keys | Sort-Object)) -join ','))."
    Assert-That ($call.Body['grant_type'] -ceq 'client_credentials' -and $call.Body['client_id'] -ceq $appId -and $call.Body['scope'] -ceq 'https://api.powerplatform.com/.default' -and $call.Body['client_secret'] -ceq $secret) 'The secret request should use the client credentials grant with the .default scope of the resource and the secret.'
    Assert-That ($tokenAnswer.access_token -and -not $tokenAnswer.PSObject.Properties['refresh_token']) 'The client credentials flow gives no refresh token.'
    $null = Request-AppToken -Resource 'https://service.powerapps.com/'
    Assert-That ($script:RestCalls[1].Body['scope'] -ceq 'https://service.powerapps.com/.default') 'A resource with a trailing slash should still ask for <resource>/.default.'

    Initialize-Case -Method Certificate
    $script:Auth.Certificate = $certA
    $script:RestHandler = { param($Call) Build-TokenAnswer (Get-ResourceOf $Call) }
    $null = Request-AppToken -Resource 'https://graph.microsoft.com'
    $call = $script:RestCalls[0]
    Assert-That ((@($call.Body.Keys | Sort-Object) -join ',') -ceq 'client_assertion,client_assertion_type,client_id,grant_type,scope') "The certificate request should hold client_assertion, client_assertion_type, client_id, grant_type and scope and no secret (got $((@($call.Body.Keys | Sort-Object)) -join ','))."
    Assert-That ($call.Body['client_assertion_type'] -ceq 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer' -and $call.Body['grant_type'] -ceq 'client_credentials' -and $call.Body['scope'] -ceq 'https://graph.microsoft.com/.default') 'The certificate request should use the JWT bearer assertion type with the .default scope.'
    $sent = [string]$call.Body['client_assertion']
    $sentClaims = [System.Text.Encoding]::UTF8.GetString((ConvertFrom-TestBase64Url $sent.Split('.')[1])) | ConvertFrom-Json
    Assert-That ($sentClaims.aud -ceq $call.Uri -and $sentClaims.iss -ceq $appId -and (Test-AssertionSignature $sent $certA)) 'The assertion that is sent should be for the address it is sent to, name the application and verify with the certificate.'

    # a 429 or a server error is tried again (twice), anything else is not
    foreach ($case in @(
            @{ Name = '429 then a token'; Statuses = @(429, 200); Calls = 2; Fails = $false }
            @{ Name = '500 twice then a token'; Statuses = @(500, 500, 200); Calls = 3; Fails = $false }
            @{ Name = '500 three times'; Statuses = @(500, 500, 500); Calls = 3; Fails = $true }
            @{ Name = '401'; Statuses = @(401); Calls = 1; Fails = $true }
            @{ Name = '400'; Statuses = @(400); Calls = 1; Fails = $true }
        )) {
        Initialize-Case -Method ClientSecret
        $script:Auth.ClientSecret = $secret; $script:Auth.Secrets = @($secret)
        $script:Statuses = [System.Collections.Queue]::new(@($case.Statuses))
        $script:RestHandler = {
            param($Call)
            $s = if ($script:Statuses.Count -gt 1) { $script:Statuses.Dequeue() } else { $script:Statuses.Peek() }
            if ($s -eq 200) { return (Build-TokenAnswer (Get-ResourceOf $Call)) }
            return (Build-ErrorAnswer $s (Build-OAuthBody '70000' 'The request failed.'))
        }
        $outcome = Get-Thrown { Request-AppToken -Resource 'https://graph.microsoft.com' 6>$null }
        Assert-That ($script:RestCalls.Count -eq $case.Calls -and (($null -ne $outcome) -eq $case.Fails)) "$($case.Name): expected $($case.Calls) request(s) and $(if ($case.Fails) { 'a failure' } else { 'a token' }) (got $($script:RestCalls.Count) request(s) and $(if ($outcome) { 'a failure' } else { 'a token' }))."
    }

    # ---- 3. tokens: one for each resource, reused, renewed before they expire
    Initialize-Case -Method ClientSecret
    $script:Auth.ClientSecret = $secret; $script:Auth.Secrets = @($secret)
    $script:RestHandler = { param($Call) Build-TokenAnswer (Get-ResourceOf $Call) }
    $graph = 'https://graph.microsoft.com'; $pp = 'https://api.powerplatform.com'
    $g1 = Get-AccessTokenFor $graph
    $g2 = Get-AccessTokenFor $graph
    $g3 = Get-AccessTokenFor "$graph/"
    Assert-That ($g1 -and $g1 -ceq $g2 -and $g1 -ceq $g3 -and $script:RestCalls.Count -eq 1) "A token that is valid should be reused, also for the same address with a slash (requests: $($script:RestCalls.Count))."
    $p1 = Get-AccessTokenFor $pp
    Assert-That ($p1 -cne $g1 -and $script:RestCalls.Count -eq 2 -and (ConvertFrom-Jwt $p1).aud -ceq $pp -and (ConvertFrom-Jwt $g1).aud -ceq $graph) 'Each resource should have a token of its own, issued for that resource.'
    $script:Auth.Tokens[$graph].Expires = (Get-Date).AddMinutes(4)
    $g4 = Get-AccessTokenFor $graph
    Assert-That ($g4 -cne $g1 -and $script:RestCalls.Count -eq 3) 'A token within five minutes of its end should be asked for again.'
    $script:Auth.Tokens[$graph].Expires = (Get-Date).AddMinutes(6)
    $g5 = Get-AccessTokenFor $graph
    Assert-That ($g5 -ceq $g4 -and $script:RestCalls.Count -eq 3) 'A token with more than five minutes left should be reused.'
    Assert-That ((Get-AccessTokenFor $pp) -ceq $p1 -and $script:RestCalls.Count -eq 3) 'Renewing the token of one resource should leave the others alone.'
    $script:RestHandler = { param($Call) Build-TokenAnswer (Get-ResourceOf $Call) -ExpiresIn 360 }
    $bap = 'https://service.powerapps.com'
    $null = Get-AccessTokenFor $bap
    $left = ($script:Auth.Tokens[$bap].Expires - (Get-Date)).TotalSeconds
    Assert-That ($left -gt 330 -and $left -lt 361) "expires_in should set when the token ends (360 s asked, $([int]$left) s kept)."
    $script:RestHandler = { param($Call) Build-TokenAnswer (Get-ResourceOf $Call) -NoExpiry }
    $dv = 'https://fabrikam.crm.dynamics.com'
    $null = Get-AccessTokenFor $dv
    $left = ($script:Auth.Tokens[$dv].Expires - (Get-Date)).TotalSeconds
    Assert-That ($left -gt 570 -and $left -lt 601) "An answer with no expires_in should count as ten minutes ($([int]$left) s kept)."

    # a resource whose request fails: named once, not asked again for a minute, and a later success clears it
    Initialize-Case -Method ClientSecret
    $script:Auth.ClientSecret = $secret; $script:Auth.Secrets = @($secret)
    $script:RestHandler = { Build-ErrorAnswer 401 (Build-OAuthBody '7000222' 'The provided client secret keys are expired.' " Received: $secret.") }
    $text = Get-ConsoleText { $script:Failed1 = Get-AccessTokenFor $graph }
    Assert-That ($null -eq $script:Failed1 -and $script:RestCalls.Count -eq 1) 'A failed token request should give no token.'
    Assert-That (@([regex]::Matches($text, 'Could not get a token for graph\.microsoft\.com \(AADSTS7000222\)')).Count -eq 1) "The failure should be named once, with its AADSTS code (console: $($text.Trim()))."
    Assert-That (-not $text.Contains($secret) -and $text -notmatch 'Trace ID') 'The note about the failed token should not hold the secret or the response.'
    $text2 = Get-ConsoleText { $script:Failed2 = Get-AccessTokenFor $graph }
    Assert-That ($null -eq $script:Failed2 -and $script:RestCalls.Count -eq 1 -and -not $text2.Trim()) "A resource whose request just failed should not be asked again at every call (requests: $($script:RestCalls.Count))."
    $script:Auth.TokenFailedAt[$graph] = (Get-Date).AddSeconds(-61)
    $text3 = Get-ConsoleText { $script:Failed3 = Get-AccessTokenFor $graph }
    Assert-That ($null -eq $script:Failed3 -and $script:RestCalls.Count -eq 2 -and -not $text3.Trim()) 'After a minute the resource should be asked again, and the failure is not named a second time.'
    $script:Auth.TokenFailedAt[$graph] = (Get-Date).AddSeconds(-61)
    $script:RestHandler = { param($Call) Build-TokenAnswer (Get-ResourceOf $Call) }
    $recovered = Get-AccessTokenFor $graph
    Assert-That ($recovered -and -not $script:Auth.TokenFailedAt.ContainsKey($graph)) 'A token that is had after a failure should clear the failure.'
    $other = Get-AccessTokenFor $pp
    Assert-That ($other -and $script:RestCalls.Count -eq 4) 'A failure for one resource should not stop the others.'

    # ---- 4. every check is made before any call
    $env:PPCS_CLIENT_SECRET = $secret
    Remove-Item Env:\PPCS_CERTIFICATE_PASSWORD -ErrorAction SilentlyContinue
    Initialize-Case -Bound @('TenantId', 'AuthMethod')
    Assert-UserError 'A missing -ClientId' { Test-AuthSetting } '*-ClientId*'
    Initialize-Case -Client $defaultClient
    Assert-UserError 'The default client' { Test-AuthSetting } '*public client*'
    Initialize-Case -Method Certificate -Client $defaultClient
    Assert-UserError 'The default client with a certificate' { Test-AuthSetting } '*-ClientId*'
    Initialize-Case -Tenant ''
    Assert-UserError 'A missing -TenantId' { Test-AuthSetting } '*-TenantId*'
    foreach ($tenant in 'organizations', 'common', 'consumers', 'Organizations', 'user@contoso.com', 'localhost', 'not a domain', 'https://contoso.com') {
        Initialize-Case -Tenant $tenant
        Assert-UserError "-TenantId '$tenant'" { Test-AuthSetting } '*not a tenant an application can sign in to*'
    }
    foreach ($tenant in $tenantGuid, $tenantDomain, 'a-b.example.co.uk') {
        Initialize-Case -Tenant $tenant
        $e = Get-Thrown { Test-AuthSetting }
        Assert-That ($null -eq $e) "-TenantId '$tenant' should be accepted ($(if ($e) { $e.Exception.Message }))."
    }
    Initialize-Case -Bound @('TenantId', 'AuthMethod', 'ClientId', 'AccessToken')
    Assert-UserError 'An access token with an application sign-in' { Test-AuthSetting } '*-AccessToken*'
    Initialize-Case -Bound @('TenantId', 'AuthMethod', 'ClientId', 'UseAdminModules')
    Set-Variable -Name UseAdminModules -Value ([switch]$true) -Scope Script
    Assert-UserError '-UseAdminModules with an application sign-in' { Test-AuthSetting } '*-UseAdminModules*'
    Initialize-Case -Method Certificate -Bound @('TenantId', 'AuthMethod', 'ClientId', 'UseAdminModules', 'CertificatePath') -CertPath $pfxANoPassword
    Set-Variable -Name UseAdminModules -Value ([switch]$true) -Scope Script
    Assert-UserError '-UseAdminModules with a certificate' { Test-AuthSetting } '*-UseAdminModules*'
    Initialize-Case
    Remove-Item Env:\PPCS_CLIENT_SECRET
    Assert-UserError 'A missing secret' { Test-AuthSetting } '*PPCS_CLIENT_SECRET*'
    $env:PPCS_CLIENT_SECRET = '   '
    Assert-UserError 'A blank secret' { Test-AuthSetting } '*PPCS_CLIENT_SECRET*'
    $env:PPCS_CLIENT_SECRET = $secret
    Initialize-Case -Bound @('TenantId', 'AuthMethod', 'ClientId', 'CertificateThumbprint') -Thumbprint ('A' * 40)
    Assert-UserError 'A thumbprint with a client secret' { Test-AuthSetting } '*applies only to -AuthMethod Certificate*'
    Initialize-Case -Bound @('TenantId', 'AuthMethod', 'ClientId')
    $e = Get-Thrown { Test-AuthSetting }
    Assert-That ($null -eq $e -and $script:Auth.ClientSecret -ceq $secret -and @($script:Auth.Secrets) -contains $secret) 'A secret in PPCS_CLIENT_SECRET should be loaded and registered for removal from every text.'
    $env:PPCS_CLIENT_SECRET = "  $secret  "
    Initialize-Case
    $null = Get-Thrown { Test-AuthSetting }
    Assert-That ($script:Auth.ClientSecret -ceq $secret) 'The spaces around a secret should be dropped.'
    $env:PPCS_CLIENT_SECRET = $secret
    foreach ($method in 'DeviceCode', 'Az', 'Token') {
        Initialize-Case -Method $method -Bound @('AuthMethod', 'CertificatePath')
        Assert-UserError "-CertificatePath with -AuthMethod $method" { Test-AuthSetting } '*applies only to -AuthMethod Certificate*'
        Initialize-Case -Method $method -Client $defaultClient -Tenant 'organizations' -Bound @('AuthMethod')
        $e = Get-Thrown { Test-AuthSetting }
        Assert-That ($null -eq $e -and $script:RestCalls.Count -eq 0) "-AuthMethod $method asks nothing of an application (-ClientId, -TenantId) and is not refused."
    }

    # certificates
    $certBound = @('TenantId', 'AuthMethod', 'ClientId', 'CertificatePath')
    Initialize-Case -Method Certificate
    Assert-UserError 'No certificate source' { Test-AuthSetting } '*needs the certificate*'
    Initialize-Case -Method Certificate -Bound @('TenantId', 'AuthMethod', 'ClientId', 'CertificatePath', 'CertificateThumbprint') -CertPath $pfxA -Thumbprint $certA.Thumbprint
    Assert-UserError 'Two certificate sources' { Test-AuthSetting } '*exactly one certificate source*'
    Initialize-Case -Method Certificate -Bound @('TenantId', 'AuthMethod', 'ClientId', 'CertificateThumbprint') -Thumbprint 'xyz'
    Assert-UserError 'A malformed thumbprint' { Test-AuthSetting } '*40 hexadecimal*'
    Initialize-Case -Method Certificate -Bound @('TenantId', 'AuthMethod', 'ClientId', 'CertificateThumbprint') -Thumbprint ('0123456789ABCDEF0123456789ABCDEF01234567')
    Assert-UserError 'A thumbprint that is not in a store' { Test-AuthSetting } '*No certificate with that thumbprint*'
    Initialize-Case -Method Certificate -Bound $certBound -CertPath (Join-Path $certDir 'missing.pfx')
    Assert-UserError 'A missing PFX file' { Test-AuthSetting } '*was not found*'
    Initialize-Case -Method Certificate -Bound $certBound -CertPath $notPfx
    Assert-UserError 'A file that is not a certificate' { Test-AuthSetting } '*could not be opened*'
    Initialize-Case -Method Certificate -Bound $certBound -CertPath $pfxA
    Assert-UserError 'A PFX file with a password and no password given' { Test-AuthSetting } '*could not be opened*'
    $env:PPCS_CERTIFICATE_PASSWORD = 'not-the-password'
    Initialize-Case -Method Certificate -Bound $certBound -CertPath $pfxA
    Assert-UserError 'A PFX file with the wrong password' { Test-AuthSetting } '*could not be opened*'
    Remove-Item Env:\PPCS_CERTIFICATE_PASSWORD
    Initialize-Case -Method Certificate -Bound $certBound -CertPath $cerA
    Assert-UserError 'A certificate with no private key' { Test-AuthSetting } '*no usable RSA private key*'
    Initialize-Case -Method Certificate -Bound $certBound -CertPath $pfxEc
    Assert-UserError 'A certificate with an EC key' { Test-AuthSetting } '*no usable RSA private key*'
    Initialize-Case -Method Certificate -Bound $certBound -CertPath $pfxExpired
    Assert-UserError 'An expired certificate' { Test-AuthSetting } '*expired*'
    Initialize-Case -Method Certificate -Bound $certBound -CertPath $pfxFuture
    Assert-UserError 'A certificate that is not valid yet' { Test-AuthSetting } '*not valid until*'
    Initialize-Case -Method Certificate -Bound $certBound -CertPath $pfxSoon
    $text = Get-ConsoleText { Test-AuthSetting }
    Assert-That ($script:Auth.Certificate -and $text -match 'The certificate expires on \d{4}-\d{2}-\d{2}, in \d+ days') "A certificate that ends within 30 days should be accepted with a warning (console: $($text.Trim()))."
    Initialize-Case -Method Certificate -Bound $certBound -CertPath $pfxANoPassword
    $text = Get-ConsoleText { Test-AuthSetting }
    Assert-That ($script:Auth.Certificate.Thumbprint -ceq $certA.Thumbprint -and $text -notmatch 'expires') 'A PFX file with no password and a long life should be loaded without a warning.'
    $env:PPCS_CERTIFICATE_PASSWORD = $pfxPassword
    Initialize-Case -Method Certificate -Bound $certBound -CertPath $pfxA
    $null = Get-ConsoleText { Test-AuthSetting }
    Assert-That ($script:Auth.Certificate.Thumbprint -ceq $certA.Thumbprint -and @($script:Auth.Secrets) -contains $pfxPassword) 'A PFX file should be opened with the password of PPCS_CERTIFICATE_PASSWORD, which is then registered for removal from every text.'
    Assert-That ($script:RestCalls.Count -eq 0) 'Loading a certificate should make no call.'
    $env:PPCS_CERTIFICATE_PASSWORD = $pfxPassword
    $script:Auth.ClientSecret = $secret
    Clear-AuthSecret
    Assert-That ($null -eq $script:Auth.Certificate -and $null -eq $script:Auth.ClientSecret -and @($script:Auth.Secrets).Count -eq 0) 'Clear-AuthSecret should drop the certificate, the secret and the list of secrets.'

    # a certificate in the certificate store, found by its thumbprint (CurrentUser\My; LocalMachine\My needs an administrator to write, so it is not tried here)
    $imported = $null
    try {
        $store = New-Object System.Security.Cryptography.X509Certificates.X509Store('My', 'CurrentUser')
        $store.Open('ReadWrite')
        $imported = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($pfxANoPassword, '', [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::PersistKeySet)
        $store.Add($imported)
    }
    catch { Write-Host "  note: the certificate store of the current user could not be written ($($_.Exception.Message)), so the store lookup was not tested." }
    if ($imported -and $store) {
        foreach ($form in @($imported.Thumbprint, $imported.Thumbprint.ToLower(), (($imported.Thumbprint.ToLower() -replace '(..)', '$1 ').Trim()), (($imported.Thumbprint -replace '(..)', '$1:').TrimEnd(':')))) {
            Initialize-Case -Method Certificate -Bound @('TenantId', 'AuthMethod', 'ClientId', 'CertificateThumbprint') -Thumbprint $form
            $e = Get-Thrown { Test-AuthSetting 6>$null }
            Assert-That ($null -eq $e -and $script:Auth.Certificate -and $script:Auth.Certificate.Thumbprint -ceq $imported.Thumbprint) "A certificate in CurrentUser\My should be found by its thumbprint written as '$form' ($(if ($e) { $e.Exception.Message }))."
        }
        $script:RestHandler = { param($Call) Build-TokenAnswer (Get-ResourceOf $Call) }
        $null = Request-AppToken -Resource 'https://api.powerplatform.com'
        $viaStore = [string]$script:RestCalls[0].Body['client_assertion']
        Assert-That ($viaStore -and (Test-AssertionSignature $viaStore $imported)) 'A certificate from the store should sign the assertion.'
    }

    # ---- 5. the identity
    $identityCases = @(
        @{ Name = 'a v1 application token'; Claims = @{ tid = $tenantGuid; appid = $appId; idtyp = 'app'; oid = $spObject }; AppOnly = $true; App = $appId; User = '' }
        @{ Name = 'a v2 application token'; Claims = @{ tid = $tenantGuid; azp = $appId; azpacr = '1'; ver = '2.0'; oid = $spObject }; AppOnly = $true; App = $appId; User = '' }
        @{ Name = 'an application token that says app but has a scope claim'; Claims = @{ tid = $tenantGuid; appid = $appId; idtyp = 'app'; scp = 'x' }; AppOnly = $true; App = $appId; User = '' }
        @{ Name = 'a v1 user token'; Claims = @{ tid = $tenantGuid; appid = $defaultClient; upn = 'avery@contoso.example'; scp = 'user_impersonation' }; AppOnly = $false; App = $defaultClient; User = 'avery@contoso.example' }
        @{ Name = 'a v2 user token'; Claims = @{ tid = $tenantGuid; azp = $defaultClient; preferred_username = 'avery@contoso.example'; scp = 'user_impersonation' }; AppOnly = $false; App = $defaultClient; User = 'avery@contoso.example' }
        @{ Name = 'a user token that says user'; Claims = @{ tid = $tenantGuid; appid = $defaultClient; idtyp = 'user'; upn = 'avery@contoso.example' }; AppOnly = $false; App = $defaultClient; User = 'avery@contoso.example' }
        @{ Name = 'a token with no claims that tell who it is for'; Claims = @{ tid = $tenantGuid }; AppOnly = $false; App = ''; User = '' }
    )
    foreach ($c in $identityCases) {
        $id = Get-TokenIdentity ([pscustomobject]$c.Claims)
        Assert-That ([bool]$id.AppOnly -eq $c.AppOnly -and [string]$id.AppId -ceq $c.App -and [string]$id.User -ceq $c.User -and $id.Tid -ceq $tenantGuid) "Get-TokenIdentity: $($c.Name) should be app-only $($c.AppOnly), application '$($c.App)' and user '$($c.User)' (got $($id | ConvertTo-Json -Compress))."
    }

    # Initialize-Auth for a client secret: the tenant from the token
    Initialize-Case -Method ClientSecret
    $env:PPCS_CLIENT_SECRET = $secret
    $script:RestHandler = { param($Call) Build-TokenAnswer (Get-ResourceOf $Call) }
    Initialize-Auth
    Assert-That ($script:Auth.AppOnly -and $script:Auth.AppId -ceq $appId -and $script:Auth.User -ceq '' -and $script:Auth.TenantGuid -ceq $tenantGuid -and $script:Auth.Tenant -ceq $tenantGuid) 'Initialize-Auth should make the run app-only, with the application, no user and the tenant of the token.'
    Assert-That (-not (Test-CreditReportAllowed)) 'The Copilot Credit usage report accepts a signed-in user only, so an application sign-in does not request it.'
    Assert-That ($script:RestCalls.Count -eq 1 -and $script:Auth.Tokens.ContainsKey($pp) -and (Get-AccessTokenFor $pp) -ceq $script:Auth.Tokens[$pp].Token -and $script:RestCalls.Count -eq 1) 'The first token should be for the Power Platform API and be reused.'
    Assert-That ((Get-RunIdentity) -ceq "application $appId" -and (Get-AuthMethodText) -ceq "ClientSecret (application $appId)") "The run identity and the method text should name the application (got '$(Get-RunIdentity)' and '$(Get-AuthMethodText)')."
    Assert-That ((Get-ScopeText @{} 'ClientSecret' $true) -ceq 'App-only sign-in' -and (Get-ScopeText @{ SkipEntra = $true } 'Certificate' $false) -ceq 'App-only sign-in, SkipEntra' -and (Get-ScopeText @{} 'DeviceCode' $false) -ceq 'Full') 'The scope text should say App-only sign-in for an application and Full for a person.'
    $text = Get-ConsoleText { Write-UiSignedIn }
    Assert-That ($text -match "Signed in as application $appId" -and $text -match "Tenant\s+$([regex]::Escape($tenantDomain)) \($tenantGuid\)" -and $text -match 'App-only run: it reads what this application was given' -and $text -match 'docs\\service-principal\.md') "The console should say who signed in and that this is an app-only run (got: $($text.Trim()))."
    Assert-That ($text -notmatch 'Signed in as\s*$') 'The console should never print an empty account.'

    # the tenant from the OpenID configuration document when the token has none, and none when that fails too
    Initialize-Case -Method ClientSecret
    $script:RestHandler = {
        param($Call)
        if ($Call.Uri -match 'openid-configuration$') { return [pscustomobject]@{ issuer = "https://login.microsoftonline.com/$tenantGuid/v2.0" } }
        return (Build-TokenAnswer (Get-ResourceOf $Call) -Claims @{ tid = $null })
    }
    Initialize-Auth
    Assert-That ($script:Auth.TenantGuid -ceq $tenantGuid -and $script:Auth.Tenant -ceq $tenantGuid -and ($script:RestCalls | Where-Object { $_.Uri -match 'openid-configuration$' -and $_.Method -eq 'Get' }).Count -eq 1) 'A token with no tid claim should take the tenant ID from the OpenID configuration document, with a GET and nothing sent.'
    Initialize-Case -Method ClientSecret
    $script:RestHandler = {
        param($Call)
        if ($Call.Uri -match 'openid-configuration$') { return (Build-ErrorAnswer 404 '{}') }
        return (Build-TokenAnswer (Get-ResourceOf $Call) -Claims @{ tid = $null })
    }
    Initialize-Auth
    $text = Get-ConsoleText { Write-UiSignedIn }
    Assert-That ($script:Auth.TenantGuid -ceq '' -and $script:Auth.AppOnly -and $text -match "(?m)^\s+Tenant\s+$([regex]::Escape($tenantDomain))\s*$" -and $text -notmatch '\(\)') "A tenant that cannot be resolved should show the domain only, never empty brackets (got: $($text.Trim()))."

    # Initialize-Auth with a refused secret: a message for a person, with no secret and no response in it
    Initialize-Case -Method ClientSecret
    $script:RestHandler = { Build-ErrorAnswer 401 (Build-OAuthBody '7000215' 'Invalid client secret provided. Ensure the secret being sent in the request is the client secret value, not the client secret ID.' " Received: $secret.") }
    $e = Get-Thrown { Initialize-Auth }
    $friendly = if ($e) { Get-FriendlyError $e } else { $null }
    Assert-That ($e -and $e.FullyQualifiedErrorId -ceq 'PPCSUserError' -and $friendly.Cause -ceq 'Microsoft Entra ID refused the client secret: it is not valid.' -and $friendly.Try -like '*PPCS_CLIENT_SECRET*') "A refused secret should say so and what to do (got: $($friendly.Cause))."
    $all = "$($e.Exception.Message) $($e.ErrorDetails.RecommendedAction) $($friendly.Cause) $($friendly.Try)"
    Assert-That (-not $all.Contains($secret) -and $all -notmatch 'Trace ID|Correlation ID') 'The error for a refused secret should hold neither the secret nor the response of the service.'
    Assert-That ($script:RestCalls.Count -eq 1 -and -not $script:Auth.Tokens.ContainsKey($pp)) 'A refused secret should be tried once and leave no token.'

    # the AADSTS table, for an application
    $script:Auth.AppOnly = $true
    foreach ($case in @(
            @{ Code = '7000215'; Cause = '*refused the client secret*'; Try = '*PPCS_CLIENT_SECRET*' }
            @{ Code = '7000222'; Cause = '*client secret has expired*'; Try = '*new client secret*' }
            @{ Code = '700027'; Cause = '*signature*certificate*'; Try = '*Upload this certificate*' }
            @{ Code = '50012'; Cause = '*could not authenticate the application with this certificate*'; Try = '*Upload this certificate*' }
            @{ Code = '700024'; Cause = '*not within its valid time range*'; Try = '*certificate has not expired*clock*' }
            @{ Code = '700016'; Cause = '*was not found in the tenant*'; Try = '*-ClientId*-TenantId*' }
            @{ Code = '90002'; Cause = '*could not find the tenant*'; Try = '*owns its app registration*' }
            @{ Code = '700025'; Cause = '*public client*'; Try = '*Allow public client flows*' }
            @{ Code = '7000112'; Cause = '*disabled*'; Try = '*enable the application*' }
            @{ Code = '500011'; Cause = '*no service principal in this tenant*'; Try = '*8578e004-a5c6-46e7-913e-12f58912df43*' }
        )) {
        $er = New-Object System.Management.Automation.ErrorRecord((New-Object System.InvalidOperationException("Sign-in as the application failed: AADSTS$($case.Code): something. Received: $secret.")), 'x', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
        $f = Get-FriendlyError $er
        Assert-That ($f.Cause -like $case.Cause -and $f.Try -like $case.Try) "AADSTS$($case.Code) should have its own cause and action (got '$($f.Cause)' / '$($f.Try)')."
    }
    $script:Auth.AppOnly = $false
    $f = Get-FriendlyError (New-Object System.Management.Automation.ErrorRecord((New-Object System.InvalidOperationException('AADSTS90002: tenant')), 'x', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null))
    Assert-That ($f.Try -like '*leave -TenantId out to use your home tenant*') 'The advice for a person should not change.'
    $script:Auth.Method = 'Az'
    $f = Get-FriendlyError (New-Object System.Management.Automation.ErrorRecord((New-Object System.InvalidOperationException('AADSTS700024: Client assertion is not within its valid time range.')), 'x', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null))
    Assert-That ($f.Try -like '*federated token*about 10 minutes*-AuthMethod Certificate*managed identity*') "AADSTS700024 in an Az session should say that a pipeline's federated token is short-lived and what to use instead (got '$($f.Try)')."

    # a token request that fails during the run with a code that has something to do about it: the note says so, once, and only for those codes
    foreach ($case in @(
            @{ Method = 'Az'; Code = 'AADSTS700024'; Pattern = 'federated token can be exchanged.*about 10 minutes.*-AuthMethod Certificate, or a managed identity' }
            @{ Method = 'Certificate'; Code = 'AADSTS700024'; Pattern = 'certificate has not expired.*time zone' }
            @{ Method = 'ClientSecret'; Code = 'AADSTS50196'; Pattern = 'throttling the token requests' }
            @{ Method = 'ClientSecret'; Code = 'AADSTS7000222'; Pattern = '' }
        )) {
        Initialize-Case -Method $case.Method
        $er = New-Object System.Management.Automation.ErrorRecord((New-Object System.InvalidOperationException("$($case.Code): something happened. Trace ID: 0b5a7d1e")), 'x', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
        $flat = (Get-ConsoleText { Write-TokenFailure $graph $er }) -replace '\s+', ' '
        Assert-That ($flat -match "Could not get a token for graph\.microsoft\.com \($($case.Code)\)\. The checks that need it will be Not verified\.") "A failed token request should be named with its code (got: $($flat.Trim()))."
        if ($case.Pattern) { Assert-That ($flat -match $case.Pattern) "$($case.Code) in a $($case.Method) run should say what to do (got: $($flat.Trim()))." }
        else { Assert-That ($flat -notmatch 'valid time range|federated|throttling') "$($case.Code) has nothing more to say than its code (got: $($flat.Trim()))." }
        Assert-That ($flat -notmatch 'Trace ID|0b5a7d1e') 'The note should not repeat the response of the service.'
    }

    # an Az session that belongs to a service principal, and one that belongs to a person
    function Get-Module { [CmdletBinding()] param([Parameter(Position = 0)][string]$Name, [switch]$ListAvailable, [Parameter(ValueFromRemainingArguments)]$Rest) if ($Name -eq 'Az.Accounts') { return [pscustomobject]@{ Name = 'Az.Accounts' } } Microsoft.PowerShell.Core\Get-Module @PSBoundParameters }
    function Import-Module { [CmdletBinding()] param([Parameter(Position = 0)][string]$Name, [Parameter(ValueFromRemainingArguments)]$Rest) }
    function Get-AzContext { [pscustomobject]@{ Account = 'session' } }
    function Get-AzAccessToken { [CmdletBinding()] param([string]$ResourceUrl, [Parameter(ValueFromRemainingArguments)]$Rest) [void]$script:AzRequests.Add($ResourceUrl); [pscustomobject]@{ Token = (Build-TestJwt $script:AzClaims); ExpiresOn = [DateTimeOffset]::UtcNow.AddMinutes(60) } }
    $script:AzRequests = New-Object System.Collections.ArrayList
    try {
        Initialize-Case -Method Az -Bound @('AuthMethod')
        $script:AzClaims = [ordered]@{ tid = $tenantGuid; appid = $appId; idtyp = 'app'; aud = $pp }
        Initialize-Auth
        Assert-That ($script:Auth.AppOnly -and $script:Auth.AppId -ceq $appId -and (Get-RunIdentity) -ceq "application $appId" -and -not (Test-CreditReportAllowed)) 'An Az session that belongs to a service principal should make an app-only run.'
        Assert-That ($script:RestCalls.Count -eq 0) 'An Az session asks Az.Accounts for the token and sends nothing to the token endpoint.'
        Initialize-Case -Method Az -Bound @('AuthMethod')
        $script:AzClaims = [ordered]@{ tid = $tenantGuid; appid = $defaultClient; upn = 'avery@contoso.example'; scp = 'user_impersonation'; aud = $pp }
        Initialize-Auth
        Assert-That (-not $script:Auth.AppOnly -and $script:Auth.User -ceq 'avery@contoso.example' -and (Get-RunIdentity) -ceq 'avery@contoso.example' -and (Test-CreditReportAllowed) -and (Get-AuthMethodText) -ceq 'Az') 'An Az session that belongs to a person should be unchanged.'
        $script:RunCreditReport = $false
        Assert-That (-not (Test-CreditReportAllowed)) '-SkipCreditReport should still keep the usage report from being requested for a person.'

        # an app-only Az run (a federated session) asks for the tokens it will need at the start, while a new token can still be had: Microsoft Graph and each Dataverse
        # environment, once each, and only for an application that signed in through Az
        $dvTargets = @([pscustomobject]@{ Url = 'https://alpha.crm.dynamics.com/' }, [pscustomobject]@{ Url = 'https://beta.crm.dynamics.com' }, [pscustomobject]@{ Url = 'https://alpha.crm.dynamics.com' })
        Initialize-Case -Method Az -Bound @('AuthMethod')
        $script:AzClaims = [ordered]@{ tid = $tenantGuid; appid = $appId; idtyp = 'app'; aud = $pp }
        Initialize-Auth
        $script:AzRequests.Clear()
        $flat = (Get-ConsoleText { Request-EarlyToken -Target $dvTargets }) -replace '\s+', ' '
        $asked = @($script:AzRequests | Sort-Object)
        Assert-That (($asked -join ',') -ceq 'https://alpha.crm.dynamics.com,https://beta.crm.dynamics.com,https://graph.microsoft.com') "An app-only Az run should ask for Microsoft Graph and each Dataverse environment once, at the start (asked for: $($asked -join ', '))."
        Assert-That ($flat -match 'Asking for the 3 tokens the run will need now') "The run should say that it asks for the tokens now (console: $($flat.Trim()))."
        $null = Get-ConsoleText { Request-EarlyToken -Target $dvTargets }
        Assert-That ($script:AzRequests.Count -eq 3) "A token that is in hand should not be asked for again (requests: $($script:AzRequests.Count))."
        $saveProgress = $script:ProgressSeconds
        $script:ProgressSeconds = 0
        try {
            $flatProgress = (Get-ConsoleText { Request-EarlyToken -Target $dvTargets }) -replace '\s+', ' '
            Assert-That ($flatProgress -match 'Tokens: 1 of 3 done' -and $flatProgress -match 'Tokens: 2 of 3 done' -and $flatProgress -notmatch 'Tokens: 3 of 3') "A long wait for the tokens should be reported as the steps report theirs (console: $($flatProgress.Trim()))."
        }
        finally { $script:ProgressSeconds = $saveProgress }
        Set-Variable -Name SkipEntra -Value ([switch]$true) -Scope Script
        try {
            Initialize-Case -Method Az -Bound @('AuthMethod')
            $script:AzClaims = [ordered]@{ tid = $tenantGuid; appid = $appId; idtyp = 'app'; aud = $pp }
            Initialize-Auth
            $script:AzRequests.Clear()
            $null = Get-ConsoleText { Request-EarlyToken -Target $dvTargets }
            Assert-That (@($script:AzRequests | Where-Object { $_ -like '*graph.microsoft.com*' }).Count -eq 0 -and $script:AzRequests.Count -eq 2) '-SkipEntra should leave Microsoft Graph out of the tokens asked for at the start.'
        }
        finally { Set-Variable -Name SkipEntra -Value ([switch]$false) -Scope Script }
        Initialize-Case -Method Az -Bound @('AuthMethod')
        $script:AzClaims = [ordered]@{ tid = $tenantGuid; appid = $defaultClient; upn = 'avery@contoso.example'; scp = 'user_impersonation'; aud = $pp }
        Initialize-Auth
        $script:AzRequests.Clear()
        $null = Get-ConsoleText { Request-EarlyToken -Target $dvTargets }
        Assert-That ($script:AzRequests.Count -eq 0) 'A person who signed in through Az should get no early requests: the run is unchanged for a person.'
        Initialize-Case -Method ClientSecret
        $script:Auth.AppOnly = $true
        $script:AzRequests.Clear()
        $null = Get-ConsoleText { Request-EarlyToken -Target $dvTargets }
        Assert-That ($script:AzRequests.Count -eq 0 -and $script:RestCalls.Count -eq 0) 'A client secret or certificate run renews its own tokens, so it asks for nothing early.'
    }
    finally { foreach ($n in 'Get-Module', 'Import-Module', 'Get-AzContext', 'Get-AzAccessToken') { Remove-Item "Function:\$n" -ErrorAction SilentlyContinue } }
    Initialize-Case -Method Token -Bound @('AuthMethod')
    $script:Auth.StaticToken = Build-TestJwt ([ordered]@{ tid = $tenantGuid; appid = $appId; idtyp = 'app'; aud = 'https://api.powerplatform.com'; exp = ([DateTimeOffset]::UtcNow.AddHours(1).ToUnixTimeSeconds()) })
    Initialize-Auth
    Assert-That ($script:Auth.AppOnly -and (Get-RunIdentity) -ceq "application $appId") 'A token that belongs to an application should make an app-only run with -AuthMethod Token too.'

    # ---- 6. the wording
    $script:Auth.AppOnly = $true
    $a403 = Get-PowerPlatformApiAdvice 403 'Forbidden'
    $a401 = Get-PowerPlatformApiAdvice 401 ''
    Assert-That ($a403 -like '*Power Platform reader role*' -and $a403 -like '*not from API permissions*' -and $a403 -like '*docs\service-principal.md*' -and $a403 -notlike '*delegated permission $*') "The advice for a refused application should be the Power Platform reader role (got: $a403)."
    Assert-That ($a401 -like '*application token*' -and $a401 -like '*-ClientId*') 'The advice for a rejected application token should name -TenantId and -ClientId.'
    foreach ($case in @(
            @{ Host = 'api.powerplatform.com'; Status = 403; Like = '*Power Platform reader role*' }
            @{ Host = 'api.powerplatform.com'; Status = 401; Like = '*application token*' }
            @{ Host = 'graph.microsoft.com'; Status = 403; Like = '*Graph application permissions*admin consent*' }
            @{ Host = 'Dataverse (per environment)'; Status = 403; Like = '*application user*' }
            @{ Host = 'api.bap.microsoft.com'; Status = 403; Like = '*not read-only*' }
            @{ Host = 'graph.microsoft.com'; Status = 0; Like = '*token request failed*' }
        )) {
        $hint = Get-FailureHint $case.Host $case.Status ''
        Assert-That ($hint -like $case.Like) "Get-FailureHint for an application: $($case.Host) $($case.Status) should say '$($case.Like)' (got: $hint)."
    }
    Assert-That ((Get-FailureHint 'graph.microsoft.com' 403 '') -like '*Cloud Policy settings and limited mode accept a signed-in user only*') 'The Graph hint for an application should say which reads accept a signed-in user only.'
    $d1 = Get-CopilotReadAdvice ([pscustomobject]@{ Status = 403; Error = 'denied' }) 'PeopleSettings.Read.All'
    $d2 = Get-CopilotReadAdvice ([pscustomobject]@{ Status = 403; Error = 'denied' }) 'CopilotPolicySettings.Read' -DelegatedOnly
    Assert-That ($d1.Recommendation -like '*Microsoft Graph application permission PeopleSettings.Read.All with admin consent*' -and $d1.Recommendation -notlike '*delegated*') "An application should be told to add the application permission (got: $($d1.Recommendation))."
    Assert-That ($d2.Recommendation -like '*lists no application permission*' -and $d2.Recommendation -like '*user sign-in*') "A read that accepts a signed-in user only should say that no setup helps an application (got: $($d2.Recommendation))."
    $limitation = Get-AppOnlyLimitation
    foreach ($phrase in 'Power Platform reader role', 'application permissions', 'application user', 'BAP API', 'not read-only', 'usage report', 'Cloud Policy', 'docs\service-principal.md') {
        Assert-That ($limitation -like "*$phrase*") "The Limitations text of an app-only run should mention '$phrase'."
    }
    Assert-That ((Get-DataverseReader) -like '*application user*') 'The Dataverse advice should name the application user for an application.'
    Add-ApiLog 'x' 'GET' "https://$PowerPlatformApiHost/x" 403 $false 1 0 'Forbidden' ''
    Add-TokenScopeLimitation
    Assert-That (@($script:Limitations | Where-Object { $_.Text -like '*application token*Power Platform reader role*' }).Count -eq 1) 'Refused Power Platform calls should be explained for an application, not as a missing delegated permission.'
    $script:Auth.AppOnly = $false
    Assert-That ((Get-PowerPlatformApiAdvice 403 'Forbidden') -like '*Power Platform Administrator or Global Administrator*' -and (Get-FailureHint 'graph.microsoft.com' 403 '') -like '*Needs directory read rights*' -and (Get-DataverseReader) -ceq 'the signed-in user') 'The wording for a person should be unchanged.'

    # the coverage groups
    function Get-GapReset { $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:CoverageRecords = @() }
    function Add-GapFinding {
        param([string]$Id, [string]$Title, [string]$SourceText, [string]$Detail)
        Add-Finding -Id $Id -Title $Title -Status Unavailable -Severity 'Medium' -Source $SourceText -Detail $Detail
    }
    $graphSource = "$GraphHost /copilot/admin and /copilot/settings (Microsoft Graph, mostly beta)"
    Get-GapReset
    Add-GapFinding '2.3' 'Microsoft 365 Copilot Cloud Policy settings' $graphSource 'None of the 5 Cloud Policy settings could be read. HTTP 403: Authorization_RequestDenied'
    Add-GapFinding '2.3' 'Microsoft 365 Copilot limited mode in Teams meetings' $graphSource 'HTTP 403: Authorization_RequestDenied'
    Add-GapFinding '5.8' 'Owner lookup (orphaned assets)' "$GraphHost directoryObjects/getByIds (owner lookup)" 'HTTP 403 Forbidden - Authorization_RequestDenied: Insufficient privileges'
    Add-GapFinding '7.1' 'Managed Environment settings' "$BapApiHost environments (best effort; no api.powerplatform.com equivalent)" 'HTTP 403 Forbidden - Forbidden: The application is not registered.'
    Add-GapFinding '3.8' 'Environment security groups' "$PowerPlatformApiHost resourcequery + environmentmanagement" 'HTTP 403 Forbidden'
    Add-GapFinding '6.4' 'Dataverse checks' 'Dataverse Web API per environment (needs access to each environment)' 'HTTP 403 Forbidden'
    $script:Auth.AppOnly = $true
    $gaps = @(Get-CoverageGap)
    $byService = { param($Service) @($gaps | Where-Object { $_.Service -ceq $Service }) }
    $delegated = & $byService 'Microsoft Graph, signed-in user only'
    Assert-That ($delegated.Count -eq 1 -and $delegated[0].Findings -eq 2 -and $delegated[0].WhatToDo -like '*accept a signed-in user only*no application permission*user sign-in*' -and $delegated[0].Cause -ceq 'Permission denied (403)') 'For an application, the Copilot reads that accept a signed-in user only should be a group of their own that says no setup helps.'
    $graphGroup = & $byService 'Microsoft Graph'
    Assert-That ($graphGroup.Count -eq 1 -and $graphGroup[0].Findings -eq 1 -and $graphGroup[0].WhatToDo -like '*Graph application permissions*admin consent*' -and @($graphGroup[0].CheckIds) -contains '5.8') 'The other Graph refusals should say to grant application permissions with admin consent.'
    $bapGroup = & $byService 'Business Application Platform (BAP)'
    Assert-That ($bapGroup.Count -eq 1 -and $bapGroup[0].WhatToDo -like '*not read-only*does not ask for it*') 'The BAP refusal should say why the review does not ask for the registration.'
    $ppGroup = & $byService 'Power Platform API'
    Assert-That ($ppGroup.Count -eq 1 -and $ppGroup[0].WhatToDo -like '*Power Platform reader role*') 'A Power Platform API refusal should say to assign the Power Platform reader role.'
    $dvGroup = & $byService 'Dataverse (per environment)'
    Assert-That ($dvGroup.Count -eq 1 -and $dvGroup[0].WhatToDo -like '*application user*') 'A Dataverse refusal should say to create an application user.'
    $script:Auth.AppOnly = $false
    $gaps = @(Get-CoverageGap)
    $graphGroup = & $byService 'Microsoft Graph'
    Assert-That ($graphGroup.Count -eq 1 -and $graphGroup[0].Findings -eq 3 -and (& $byService 'Microsoft Graph, signed-in user only').Count -eq 0 -and $graphGroup[0].WhatToDo -like '*directory read rights*') 'For a person, the Graph refusals should stay one group with the advice they have always had.'
    $ppGroup = & $byService 'Power Platform API'
    Assert-That ($ppGroup.Count -eq 1 -and $ppGroup[0].WhatToDo -notlike '*reader role*') 'For a person, the Power Platform API advice should not mention the application role.'
    Get-GapReset

    # ---- 7. the secret is never shown or written
    Initialize-Case -Method ClientSecret
    $script:Auth.ClientSecret = $secret; $script:Auth.Secrets = @($secret, $pfxPassword)
    $echo = "AADSTS7000215: Invalid client secret. Received: $secret. And again $secret, with the PFX password $pfxPassword; client_secret=$secret; ""client_secret"":""$secret"""
    foreach ($form in @($echo, "xx${secret}yy", "($secret)", $secret.ToUpper() + $secret)) {
        $clean = Protect-ErrorText $form
        Assert-That (-not $clean.Contains($secret) -and -not $clean.Contains($pfxPassword)) "Protect-ErrorText should remove the secret and the password wherever they are (got: $clean)."
    }
    Assert-That ((Protect-ErrorText 'Nothing to remove here, and a plain word like pass stays.') -ceq 'Nothing to remove here, and a plain word like pass stays.') 'Text that holds no secret should not change.'
    $er = Build-ErrorAnswer 403 (@{ error = @{ code = 'Forbidden'; message = "Denied for $secret and $pfxPassword" } } | ConvertTo-Json -Compress)
    $line = Get-HttpErrorText $er
    Assert-That ($line -like '*Forbidden*' -and -not $line.Contains($secret) -and -not $line.Contains($pfxPassword)) "Get-HttpErrorText should keep the secret out of a service error (got: $line)."
    $script:WebHandler = { Build-ErrorAnswer 403 (@{ error = @{ code = 'Forbidden'; message = "Denied for $secret and $pfxPassword" } } | ConvertTo-Json -Compress) }
    $script:RestHandler = { param($Call) Build-TokenAnswer (Get-ResourceOf $Call) }
    $r = Invoke-Api -Name 'Graph: test' -Uri "https://$GraphHost/v1.0/test" -Resource "https://$GraphHost"
    $apiRow = $script:ApiLog[-1]
    Assert-That (-not $r.Ok -and $r.Status -eq 403 -and -not ([string]$r.Error).Contains($secret) -and -not ([string]$apiRow.Error).Contains($secret) -and -not ([string]$apiRow.Error).Contains($pfxPassword) -and [string]$apiRow.Error -like '*Forbidden*') 'A service answer that holds the secret should reach neither the result of the call nor the API log.'
    Assert-That ($script:WebCalls.Count -eq 1 -and $script:WebCalls[0].Authorization -like 'Bearer *' -and (ConvertFrom-Jwt ($script:WebCalls[0].Authorization -replace '^Bearer ', '')).aud -ceq "https://$GraphHost") 'The Graph call should carry the token that was issued for Graph, and only that.'
    $r = Invoke-Api -Name 'BAP: test' -Uri "https://$BapApiHost/x" -Resource 'https://service.powerapps.com'
    Assert-That ((ConvertFrom-Jwt ($script:WebCalls[-1].Authorization -replace '^Bearer ', '')).aud -ceq 'https://service.powerapps.com') 'Each resource should get the token issued for it.'

    $errorDir = Join-Path $root 'error-log'
    New-Item -ItemType Directory -Force $errorDir | Out-Null
    Push-Location $errorDir
    try {
        $thrown = New-Object System.Management.Automation.ErrorRecord((New-Object System.InvalidOperationException("The sign-in failed: Received $secret and $pfxPassword")), 'x', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
        $logPath = Write-ErrorLog $thrown
        $logText = [System.IO.File]::ReadAllText($logPath)
        Assert-That ($logText -like '*The sign-in failed*' -and -not $logText.Contains($secret) -and -not $logText.Contains($pfxPassword)) 'PPCS-error.log should hold the error with the secret and the password removed.'
        $fatal = Get-ConsoleText { Write-UiFatal $thrown }
        Assert-That ($fatal -match 'ERROR' -and -not $fatal.Contains($secret) -and -not $fatal.Contains($pfxPassword)) 'The error on the console should not hold the secret or the password.'
    }
    finally { Pop-Location }
    $partialRoot = Join-Path $root 'partial-run'
    Initialize-Case -Method ClientSecret
    $script:Auth.ClientSecret = $secret; $script:Auth.Secrets = @($secret, $pfxPassword)
    Set-Variable -Name OutputPath -Value $partialRoot -Scope Script
    Add-Unavailable '2.1' 'Admin role members' ([pscustomobject]@{ Ok = $false; Status = 403; Error = (Get-HttpErrorText $er); Data = $null; Truncated = $false }) "$GraphHost (Microsoft Graph)"
    Add-ApiLog 'Graph: test' 'GET' "https://$GraphHost/v1.0/test" 403 $false 1 0 (Get-HttpErrorText $er) ''
    $null = Get-ConsoleText { Save-PartialRun }
    $partialText = (@(Get-ChildItem -LiteralPath (Join-Path $partialRoot 'partial') -File | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n")
    Assert-That ($partialText.Length -gt 0 -and $partialText -like '*Forbidden*' -and -not $partialText.Contains($secret) -and -not $partialText.Contains($pfxPassword)) 'The partial results should hold the findings and the API log with the secret and the password removed.'

    # ======================================================================== part 2: the whole review, against the mock tenant
    $script:Auth.Secrets = @()
    foreach ($n in $envNames) { Remove-Item "Env:\$n" -ErrorAction SilentlyContinue }
    Remove-Item Env:\PPCS_DOTSOURCE -ErrorAction SilentlyContinue
    $runRoot = Join-Path $root 'runs'
    New-Item -ItemType Directory -Force (Join-Path $runRoot 'drift') | Out-Null
    $quotedMock = $mock.Replace("'", "''")
    $quotedScript = $ScriptPath.Replace("'", "''")
    function Invoke-ChildCommand {
        param([string]$Command, [int]$TimeoutSeconds = 900)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $hostExe
        # The command holds no double quote, so it can be wrapped in one.
        $psi.Arguments = '-NoProfile -NonInteractive -Command "' + $Command + '"'
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $stdout = $proc.StandardOutput.ReadToEndAsync()
        $stderr = $proc.StandardError.ReadToEndAsync()
        $timedOut = -not $proc.WaitForExit($TimeoutSeconds * 1000)
        if ($timedOut) { $proc.Kill($true) } else { $proc.WaitForExit() }
        [pscustomobject]@{ Code = $(if ($timedOut) { -1 } else { $proc.ExitCode }); Text = ($stdout.Result + $stderr.Result); TimedOut = $timedOut }
    }
    # A run of the real script against the mock tenant, started without waiting for it, so independent runs go on at the same time. The arguments, the credential and the settings of
    # the mock travel in the environment of that process only (this process's own environment is not touched, and the child starts without PPCS_DOTSOURCE).
    function Submit-Run {
        param([string]$Name, [hashtable]$Arguments, [hashtable]$Environment = @{}, [string]$Scenario = 'standard', [string]$SubFolder = '')
        $dir = if ($SubFolder) { Join-Path (Join-Path $runRoot $SubFolder) $Name } else { Join-Path $runRoot $Name }
        $Arguments['OutputPath'] = $dir
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $hostExe
        $psi.Arguments = '-NoProfile -NonInteractive -Command ". ''' + $quotedMock + '''; Invoke-E2ERun -Script ''' + $quotedScript + '''"'
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        foreach ($n in $envNames + @('PPCS_DOTSOURCE')) { [void]$psi.Environment.Remove($n) }
        $psi.Environment['PPCS_E2E_ARGS'] = ($Arguments | ConvertTo-Json -Compress)
        $psi.Environment['PPCS_E2E_SCENARIO'] = $Scenario
        $psi.Environment['PPCS_E2E_AUTH'] = 'app'
        $psi.Environment['PPCS_E2E_CLIENT_ID'] = $appId
        $psi.Environment['PPCS_E2E_TOKEN_LOG'] = Join-Path $runRoot "$Name-tokens.log"
        $psi.Environment['PPCS_E2E_AZ_LOG'] = Join-Path $runRoot "$Name-az.log"
        foreach ($k in $Environment.Keys) { $psi.Environment[$k] = [string]$Environment[$k] }
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $proc = [System.Diagnostics.Process]::Start($psi)
        return [pscustomobject]@{ Name = $Name; Dir = $dir; Process = $proc; Out = $proc.StandardOutput.ReadToEndAsync(); Err = $proc.StandardError.ReadToEndAsync(); Timer = $timer }
    }
    # Waits for a run (a run that takes longer than the timeout is stopped) and reads what it did: its exit code, its console and the token requests it made.
    function Receive-Run {
        param($Handle, [int]$TimeoutSeconds = 900)
        $proc = $Handle.Process
        $timedOut = -not $proc.WaitForExit($TimeoutSeconds * 1000)
        if ($timedOut) { $proc.Kill($true) } else { $proc.WaitForExit() }
        $text = $Handle.Out.Result + $Handle.Err.Result
        $code = if ($timedOut) { -1 } else { $proc.ExitCode }
        $calls = [regex]::Match($text, 'E2E CALLS: (\d+)').Groups[1].Value
        Assert-That (-not $timedOut) "The run $($Handle.Name) should finish (it was stopped after the timeout). Console: $($text.Substring(0, [Math]::Min(1500, $text.Length)))"
        Write-Host ('  run {0}: exit {1} in {2:N0} s' -f $Handle.Name, $code, $Handle.Timer.Elapsed.TotalSeconds)
        return [pscustomobject]@{ Name = $Handle.Name; Dir = $Handle.Dir; Code = $code; Text = $text; Flat = ($text -replace '\s+', ' '); Calls = $(if ($calls) { [int]$calls } else { -1 }); Tokens = (Read-TokenLog $Handle.Name); AzLog = (Read-AzLog $Handle.Name) }
    }
    # What an Az session did, in order: one entry for each token asked for and each call to a service, with its position in the run.
    function Read-AzLog {
        param([string]$Name)
        $p = Join-Path $runRoot "$Name-az.log"
        if (-not (Test-Path -LiteralPath $p)) { return @() }
        $i = 0
        return @(Get-Content -LiteralPath $p | Where-Object { $_ } | ForEach-Object { $f = $_.Split('|'); [pscustomobject]@{ Index = $i++; Kind = $f[0]; Value = $f[1] } })
    }
    function Read-TokenLog {
        param([string]$Name)
        $p = Join-Path $runRoot "$Name-tokens.log"
        if (-not (Test-Path -LiteralPath $p)) { return @() }
        return @(Get-Content -LiteralPath $p | Where-Object { $_ } | ForEach-Object { $f = $_.Split('|'); [pscustomobject]@{ Resource = $f[0]; Kind = $f[1]; Result = $f[2] } })
    }
    function Get-ZipTextOf {
        param([string]$Path)
        if (-not (Test-Path -LiteralPath $Path)) { return '' }
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
        try {
            foreach ($entry in $zip.Entries) {
                $reader = New-Object System.IO.StreamReader($entry.Open(), [System.Text.Encoding]::UTF8)
                try { $reader.ReadToEnd() } finally { $reader.Dispose() }
            }
        }
        finally { $zip.Dispose() }
    }
    # What a run wrote, or nothing when it wrote nothing (the checks that need it then fail on their own, with the console of the run in the message).
    function Read-RunText { param([string]$Dir, [string]$Name) $p = Join-Path $Dir $Name; if (Test-Path -LiteralPath $p) { [System.IO.File]::ReadAllText($p) } else { '' } }
    function Read-RunCsv { param([string]$Dir, [string]$Name) $p = Join-Path $Dir $Name; if (Test-Path -LiteralPath $p) { @(Import-Csv -LiteralPath $p) } else { @() } }
    # Every file under a folder (and every part of a Word or PowerPoint file) that holds one of the values, as "file: label". The values are looked for as they are, URL encoded and as base64.
    function Find-ValueInFile {
        param([string]$Folder, [hashtable]$Values)
        $hits = New-Object System.Collections.Generic.List[string]
        if (-not (Test-Path -LiteralPath $Folder)) { return @() }
        foreach ($file in Get-ChildItem -LiteralPath $Folder -Recurse -File) {
            $texts = @([System.IO.File]::ReadAllText($file.FullName))
            if ($file.Extension -in '.docx', '.pptx') { $texts += @(Get-ZipTextOf $file.FullName) }
            foreach ($label in $Values.Keys) {
                $v = [string]$Values[$label]
                $forms = @($v, [uri]::EscapeDataString($v), [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($v)))
                foreach ($t in $texts) { foreach ($form in $forms) { if ($t.Contains($form)) { $hits.Add("$($file.Name): $label"); break } } }
            }
        }
        return @($hits | Select-Object -Unique)
    }
    function Get-RunSummary { param([string]$Dir) $p = Join-Path $Dir 'run-summary.json'; if (Test-Path -LiteralPath $p) { Get-Content -LiteralPath $p -Raw | ConvertFrom-Json } else { $null } }
    # A copy of a set of arguments with some of them replaced (a hashtable cannot be added to when the key is there already).
    function Merge-Argument {
        param([hashtable]$Base, [hashtable]$Override)
        $merged = $Base.Clone()
        foreach ($k in $Override.Keys) { $merged[$k] = $Override[$k] }
        return $merged
    }
    function Get-FindingKey {
        param([string]$Dir)
        (@(Read-RunCsv $Dir 'findings.csv' | ForEach-Object { '{0}|{1}|{2}|{3}' -f $_.Id, $_.Title, $_.Status, $_.Severity } | Sort-Object)) -join "`n"
    }
    $leakValues = @{ 'the client secret' = $secret; 'the PFX password' = $pfxPassword }
    $certB64 = [Convert]::ToBase64String($certA.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Cert))
    $baseSecret = @{ TenantId = 'fabrikam.example'; AuthMethod = 'ClientSecret'; ClientId = $appId }
    $secretEnvironment = @{ PPCS_CLIENT_SECRET = $secret; PPCS_E2E_EXPECT_SECRET = $secret; PPCS_E2E_ECHO_SECRET = '1' }

    # ---- the runs: independent ones go on at the same time, in two waves (a drift report needs the run before it, a resume needs its checkpoint)
    $map = Join-Path $root 'redaction-map.csv'
    $cp = Join-Path $root 'checkpoint'
    $wrongSecret = 'zQ8~' + [guid]::NewGuid().ToString('N') + '_Wrong'
    $certEnvironment = @{ PPCS_CERTIFICATE_PASSWORD = $pfxPassword; PPCS_E2E_CERT_B64 = $certB64 }
    $certArguments = @{ TenantId = 'fabrikam.example'; AuthMethod = 'Certificate'; ClientId = $appId; CertificatePath = $pfxA; Format = @('Html'); SkipDrift = $true }
    $handles = [ordered]@{}
    $r = @{}
    $handles.secret = Submit-Run 'secret' (Merge-Argument $baseSecret @{ Format = @('All'); FailOn = 'High'; CustomerName = 'Contoso review' }) $secretEnvironment -SubFolder 'drift'
    $handles.certificate = Submit-Run 'certificate' @{ TenantId = 'fabrikam.example'; AuthMethod = 'Certificate'; ClientId = $appId; CertificatePath = $pfxA; Format = @('All'); Redact = $true; RedactionMapPath = $map; SkipDrift = $true } $certEnvironment
    $handles.cpStopped = Submit-Run 'cp-stopped' (Merge-Argument $certArguments @{ CheckpointPath = $cp }) (Merge-Argument $certEnvironment @{ PPCS_E2E_KILL_AT = '60' })
    $handles.graphFails = Submit-Run 'graph-token-fails' (Merge-Argument $baseSecret @{ Format = @('Html'); SkipDrift = $true }) (Merge-Argument $secretEnvironment @{ PPCS_E2E_FAIL_RESOURCE = 'graph.microsoft.com' })
    $handles.denied = Submit-Run 'denied' (Merge-Argument $baseSecret @{ Format = @('Html'); FailOn = 'High'; SkipDrift = $true }) @{ PPCS_CLIENT_SECRET = $secret; PPCS_E2E_EXPECT_SECRET = $secret } 'denied'
    $r.secret = Receive-Run $handles.secret
    $handles.renewal = Submit-Run 'secret-renewal' (Merge-Argument $baseSecret @{ Format = @('Html'); FailOn = 'High' }) (Merge-Argument $secretEnvironment @{ PPCS_E2E_EXPIRES_IN = '299' }) -SubFolder 'drift'
    $r.cpStopped = Receive-Run $handles.cpStopped
    # The checkpoint is deleted when the resumed run has written its reports, so what it holds is looked at now.
    $checkpointWritten = Test-Path -LiteralPath (Join-Path $cp 'ppcs-checkpoint.json')
    $checkpointHits = @(Find-ValueInFile $cp $leakValues)
    $handles.cpOther = Submit-Run 'cp-other-client' (Merge-Argument $certArguments @{ ResumeFrom = $cp; ClientId = $otherAppId }) $certEnvironment
    $r.cpOther = Receive-Run $handles.cpOther
    $handles.cpResumed = Submit-Run 'cp-resumed' (Merge-Argument $certArguments @{ ResumeFrom = $cp }) $certEnvironment
    $handles.refusedSecret = Submit-Run 'refused-secret' (Merge-Argument $baseSecret @{ Format = @('Html') }) @{ PPCS_CLIENT_SECRET = $wrongSecret; PPCS_E2E_EXPECT_SECRET = $secret; PPCS_E2E_ECHO_SECRET = '1' }
    $handles.refusedCertificate = Submit-Run 'refused-certificate' (Merge-Argument $certArguments @{ CertificatePath = $pfxB }) $certEnvironment
    $handles.unknownApp = Submit-Run 'unknown-application' (Merge-Argument $baseSecret @{ ClientId = $otherAppId; Format = @('Html') }) $secretEnvironment
    $handles.noSecret = Submit-Run 'no-secret' (Merge-Argument $baseSecret @{ Format = @('Html') }) @{ PPCS_E2E_EXPECT_SECRET = $secret }
    $handles.noClient = Submit-Run 'no-client' @{ TenantId = 'fabrikam.example'; AuthMethod = 'ClientSecret'; Format = @('Html') } $secretEnvironment
    $handles.adminModules = Submit-Run 'admin-modules' (Merge-Argument $baseSecret @{ Format = @('Html'); UseAdminModules = $true }) $secretEnvironment
    $handles.azApp = Submit-Run 'az-application' @{ TenantId = 'fabrikam.example'; AuthMethod = 'Az'; Format = @('Html'); FailOn = 'High'; SkipDrift = $true } @{ PPCS_E2E_AZ = '1' }
    foreach ($key in @($handles.Keys)) { if (-not $r.ContainsKey($key)) { $r[$key] = Receive-Run $handles[$key] } }

    # ---- 7. a whole review with a client secret
    $a = $r.secret
    Assert-That ($a.Code -eq 2) "-FailOn High with open gaps should end an application run with exit code 2 (got $($a.Code)). Console: $($a.Text.Substring(0, [Math]::Min(1500, $a.Text.Length)))"
    Assert-That ($a.Text -match "(?m)^\s+Signed in as application $appId\s*$" -and $a.Text -match 'App-only run: it reads what this application was given') 'The console should say that the run signed in as the application.'
    Assert-That ($a.Text -notmatch 'E2E RUN FAILED|Check failed|Unhandled|At line:|Exception') 'An application run should end without an error message.'
    Assert-That ($a.Text -match '(?m)^Gate \(-FailOn High\): FAILED\.' -and $a.Text -match '(?m)^\s+Not verified: \d+ findings? in \d+ groups?' -and $a.Text -match 'Business Application Platform \(BAP\), permission denied \(403\)') 'The console should end with the gate and the Not verified groups, BAP among them.'
    foreach ($f in 'report.html', 'executive-overview.html', 'report.docx', 'report.pptx', 'findings.csv', 'findings.json', 'run-summary.json', 'api-log.csv') {
        Assert-That ((Test-Path -LiteralPath (Join-Path $a.Dir $f)) -and (Get-Item -LiteralPath (Join-Path $a.Dir $f)).Length -gt 0) "The application run should write $f."
    }
    if (Test-Path -LiteralPath (Join-Path $a.Dir 'run-summary.json')) {
        $s = Get-RunSummary $a.Dir
        Assert-That ($s.RunBy -ceq "application $appId" -and $s.Parameters.AuthMethod -ceq 'ClientSecret' -and $s.Parameters.ClientId -ceq $appId -and $s.Parameters.AppOnly -eq $true) 'run-summary.json should name the application (RunBy, Parameters.AuthMethod, ClientId and AppOnly).'
        $badNames = @($s.Parameters.PSObject.Properties.Name | Where-Object { $_ -match 'Secret|Password|Assertion|Thumbprint|CertificatePath|Token' })
        Assert-That ($badNames.Count -eq 0) "The parameters in run-summary.json should hold no credential (found $($badNames -join ', '))."
        Assert-That (@($s.Limitations | Where-Object { $_.Area -ceq 'Authentication' -and $_.Text -like '*app-only*Power Platform reader role*' }).Count -eq 1) 'The Limitations should say what an app-only run is expected to miss.'
        $bapGap = @($s.CoverageGaps | Where-Object { $_.Service -ceq 'Business Application Platform (BAP)' })
        Assert-That ($bapGap.Count -eq 1 -and $bapGap[0].WhatToDo -like '*not read-only*') 'The BAP checks should be a Not verified group that says why the review does not ask for the registration.'
        Assert-That ($s.Gate.Enabled -eq $true -and $s.Gate.ExitCode -eq 2) 'The gate should be in run-summary.json.'
    }
    $rows = @(Read-RunCsv $a.Dir 'findings.csv')
    $bapIds = @($rows | Where-Object { $_.Status -eq 'Unavailable' -and $_.Source -like '*api.bap.microsoft.com*' } | ForEach-Object { $_.Id } | Sort-Object -Unique)
    Assert-That (($bapIds -join ',') -ceq '2.3,2.5,4.1,7.1') "The checks that come from the BAP API should be Not verified for an application, not passed (got $($bapIds -join ','))."
    Assert-That (@($rows | Where-Object { $_.Title -like 'Microsoft 365 Copilot Cloud Policy settings*' -and $_.Status -eq 'Unavailable' }).Count -le 1) 'The Cloud Policy settings should be Not verified (one finding), never passed.'
    $apiRows = @(Read-RunCsv $a.Dir 'api-log.csv')
    Assert-That (@($apiRows | Where-Object { $_.Name -like 'Licensing: Copilot Credit usage report*' }).Count -eq 0) 'An application sign-in should not request the Copilot Credit usage report (its API accepts a signed-in user only).'
    Assert-That (@($apiRows | Where-Object { $_.Ok -eq 'True' }).Count -gt 50) 'The reads that the application may do should work (the mocked tenant answers them).'
    $html = Read-RunText $a.Dir 'report.html'
    Assert-That ($html -match "Prepared by</b>application $appId" -and $html -match "ClientSecret \(application $appId\)") 'The report cover and the Run parameters should name the application.'
    Assert-That ((Read-RunText $a.Dir 'executive-overview.html') -match "application $appId") 'The executive overview should name the application.'
    $docx = (@(Get-ZipTextOf (Join-Path $a.Dir 'report.docx')) -join "`n"); $pptx = (@(Get-ZipTextOf (Join-Path $a.Dir 'report.pptx')) -join "`n")
    Assert-That ($docx -match "application $appId" -and $docx -match "ClientSecret \(application $appId\)") 'The Word report should name the application on the cover, in the properties and in Run parameters.'
    Assert-That ($pptx -match "application $appId" -and $pptx -match 'Anything the application could not read') 'The deck should name the application and say what it could not read.'
    $tokensA = $a.Tokens
    $tokenKinds = @($tokensA | ForEach-Object { "$($_.Kind)|$($_.Result)" } | Sort-Object -Unique)
    Assert-That (($tokenKinds -join ',') -ceq 'secret|accepted') "Every token request of the run should carry the secret and be accepted (got $($tokenKinds -join ','))."
    $perResource = @($tokensA | Group-Object Resource)
    Assert-That (@($perResource | Where-Object { $_.Name -ceq 'https://api.powerplatform.com' }).Count -eq 1 -and @($perResource | Where-Object { $_.Name -ceq 'https://graph.microsoft.com' }).Count -eq 1 -and @($perResource | Where-Object { $_.Name -ceq 'https://service.powerapps.com' }).Count -eq 1 -and @($perResource | Where-Object { $_.Name -like '*.crm*.dynamics.com' }).Count -ge 1) "The run should ask for a token for the Power Platform API, Graph, BAP and each Dataverse environment (got $(($perResource | ForEach-Object { $_.Name }) -join ', '))."
    Assert-That (@($perResource | Where-Object { $_.Count -ne 1 }).Count -eq 0) "A token that is valid for an hour should be asked for once for each resource (got $(($perResource | ForEach-Object { "$($_.Name) x$($_.Count)" }) -join ', '))."
    $hits = @(Find-ValueInFile $a.Dir $leakValues)
    Assert-That ($hits.Count -eq 0) "The secret should be in no file of the run, although the mocked service echoes it (found in: $($hits -join '; '))."
    Assert-That (-not $a.Text.Contains($secret)) 'The secret should be in no console line.'

    # ---- 8. tokens that are always about to expire, and the drift report
    $a2 = $r.renewal
    Assert-That ($a2.Code -eq 2 -and $a2.Text -notmatch 'E2E RUN FAILED|Check failed|Could not get a token') "A run whose tokens are always within five minutes of their end should ask again and finish (exit $($a2.Code)). Console: $($a2.Text.Substring(0, [Math]::Min(1200, $a2.Text.Length)))"
    $ppRequests = @($a2.Tokens | Where-Object { $_.Resource -ceq 'https://api.powerplatform.com' }).Count
    Assert-That ($ppRequests -gt 20 -and @($a2.Tokens | Where-Object { $_.Result -ne 'accepted' }).Count -eq 0) "Every call should ask for a new token (Power Platform API requests: $ppRequests)."
    Assert-That ((Get-FindingKey $a.Dir) -ceq (Get-FindingKey $a2.Dir) -and (Get-FindingKey $a.Dir)) 'Renewing every token should not change a finding.'
    Assert-That ((Read-RunText $a2.Dir 'drift-report.html') -match "application $appId") 'The drift report of an application run should name the application.'
    Assert-That (@(Find-ValueInFile $a2.Dir $leakValues).Count -eq 0 -and -not $a2.Text.Contains($secret)) 'The secret should be nowhere in the run with renewed tokens.'

    # ---- 9. a certificate in a PFX file, and -Redact
    $b = $r.certificate
    Assert-That ($b.Code -eq 0) "A certificate run should finish (exit $($b.Code)). Console: $($b.Text.Substring(0, [Math]::Min(1500, $b.Text.Length)))"
    Assert-That ($b.Text -match "Signed in as application $appId" -and $b.Text -match 'Redaction: passed') 'The certificate run should say who signed in and that the redaction check passed.'
    $kinds = @($b.Tokens | ForEach-Object { "$($_.Kind)|$($_.Result)" } | Sort-Object -Unique)
    Assert-That (($kinds -join ',') -ceq 'certificate|accepted' -and $b.Tokens.Count -ge 4) "The mocked tenant should have verified the signed assertion of every request and accepted it (got $($kinds -join ','), $($b.Tokens.Count) requests)."
    if (Test-Path -LiteralPath (Join-Path $b.Dir 'run-summary.json')) {
        $sb = Get-RunSummary $b.Dir
        Assert-That ($sb.Parameters.AuthMethod -ceq 'Certificate' -and $sb.Redacted -eq $true -and [string]$sb.RunBy -notmatch $appId) 'A redacted certificate run should record the method, say it is redacted and not name the application.'
    }
    $hitsB = @(Find-ValueInFile $b.Dir (@{ 'the application ID' = $appId } + $leakValues))
    Assert-That ($hitsB.Count -eq 0) "-Redact should remove the application ID, and the PFX password should be nowhere (found in: $($hitsB -join '; '))."
    Assert-That (-not $b.Text.Contains($pfxPassword)) 'The PFX password should be in no console line.'

    # ---- 10. a stopped and resumed run, a resource that fails, an inventory that is refused, and refusals before any call
    $stopped = $r.cpStopped
    Assert-That ($stopped.Code -eq 137 -and $checkpointWritten) "A stopped application run should leave a checkpoint (exit $($stopped.Code))."
    Assert-That ($checkpointHits.Count -eq 0) "A checkpoint should hold no credential (found in: $($checkpointHits -join '; '))."
    $other = $r.cpOther
    Assert-That ($other.Code -ne 0 -and $other.Flat -match 'other scope or limit parameters' -and $other.Flat -match '-ClientId' -and -not (Test-Path -LiteralPath (Join-Path $other.Dir 'report.html'))) "A checkpoint of another application should be refused before anything is read (exit $($other.Code))."
    $resumed = $r.cpResumed
    Assert-That ($resumed.Code -eq 0 -and $resumed.Text -match "Signed in as application $appId" -and $resumed.Text -match 'Resuming from the checkpoint' -and (Test-Path -LiteralPath (Join-Path $resumed.Dir 'report.html'))) "The same application should be able to resume (exit $($resumed.Code))."
    Assert-That (@(Find-ValueInFile $resumed.Dir $leakValues).Count -eq 0) 'A resumed run should hold no credential either.'

    $graphFails = $r.graphFails
    Assert-That ($graphFails.Code -eq 0 -and $graphFails.Text -notmatch 'E2E RUN FAILED|Check failed') "A resource whose token cannot be had should not stop the run (exit $($graphFails.Code))."
    Assert-That (@([regex]::Matches($graphFails.Text, 'Could not get a token for graph\.microsoft\.com \(AADSTS7000222\)')).Count -eq 1) 'The failure should be named once.'
    $graphRequests = @($graphFails.Tokens | Where-Object { $_.Resource -like '*graph.microsoft.com' })
    $graphLogRows = @(Read-RunCsv $graphFails.Dir 'api-log.csv' | Where-Object { $_.Error -like 'No access token for https://graph.microsoft.com*' })
    Assert-That ($graphLogRows.Count -ge 5 -and $graphRequests.Count -ge 1 -and $graphRequests.Count -le 2) "The Graph calls should be refused without a token, and the token should not be asked for at every call (Graph calls: $($graphLogRows.Count), token requests: $($graphRequests.Count))."
    $sg = Get-RunSummary $graphFails.Dir
    Assert-That (@($sg.CoverageGaps | Where-Object { $_.Service -ceq 'Microsoft Graph' -and $_.WhatToDo -like '*token request failed*' }).Count -ge 1) 'The Not verified list should say that the token request failed.'
    Assert-That (@(Find-ValueInFile $graphFails.Dir $leakValues).Count -eq 0 -and -not $graphFails.Text.Contains($secret)) 'The secret should be nowhere when a token request fails with an answer that echoes it.'

    $denied = $r.denied
    Assert-That ($denied.Code -eq 3 -and $denied.Flat -match 'Cannot read the Power Platform inventory \(HTTP 403\)' -and $denied.Flat -match 'Assign the Power Platform reader role' -and $denied.Text -match '(?m)^RESULT\s+FAILED' -and $denied.Flat -match 'Exit code 3') "A refused inventory should say to assign the Power Platform reader role, and the run is FAILED and not rated (exit $($denied.Code))."

    $refusedSecret = $r.refusedSecret
    Assert-That ($refusedSecret.Code -eq 1 -and $refusedSecret.Flat -match 'ERROR Microsoft Entra ID refused the client secret' -and $refusedSecret.Flat -match 'PPCS_CLIENT_SECRET' -and $refusedSecret.Tokens.Count -eq 1 -and $refusedSecret.Tokens[0].Result -ceq 'rejected') "A refused secret should end with ERROR, the cause and what to do after one request (exit $($refusedSecret.Code))."
    Assert-That (-not $refusedSecret.Text.Contains($wrongSecret) -and -not $refusedSecret.Text.Contains($secret) -and $refusedSecret.Text -notmatch 'Trace ID|Correlation ID') 'The refusal should show neither the secret that was sent nor the response.'
    $wrongCertificate = $r.refusedCertificate
    Assert-That ($wrongCertificate.Code -eq 1 -and $wrongCertificate.Flat -match 'could not validate the signature of the certificate' -and $wrongCertificate.Flat -match 'Upload this certificate' -and $wrongCertificate.Tokens.Count -eq 1 -and $wrongCertificate.Tokens[0].Kind -ceq 'certificate' -and $wrongCertificate.Tokens[0].Result -ceq 'rejected') "A certificate that the application does not have should end with ERROR and what to do (exit $($wrongCertificate.Code))."
    Assert-That (-not $wrongCertificate.Text.Contains($pfxPassword)) 'The PFX password should not be shown.'
    $unknownApp = $r.unknownApp
    Assert-That ($unknownApp.Code -eq 1 -and $unknownApp.Flat -match 'The application \(-ClientId\) was not found in the tenant' -and $unknownApp.Flat -match 'application \(client\) ID of the app registration') "An application that the tenant does not know should say so (exit $($unknownApp.Code))."
    $noSecret = $r.noSecret
    Assert-That ($noSecret.Code -eq 1 -and $noSecret.Flat -match 'ERROR -AuthMethod ClientSecret reads the client secret from the environment variable PPCS_CLIENT_SECRET' -and $noSecret.Tokens.Count -eq 0 -and $noSecret.Calls -eq 0) "A missing secret should be refused before any call (exit $($noSecret.Code), $($noSecret.Calls) calls, $($noSecret.Tokens.Count) token requests). Console: $($noSecret.Flat.Substring(0, [Math]::Min(700, $noSecret.Flat.Length)))"
    $noClient = $r.noClient
    Assert-That ($noClient.Code -eq 1 -and $noClient.Flat -match 'ERROR -AuthMethod ClientSecret needs -ClientId' -and $noClient.Tokens.Count -eq 0 -and $noClient.Calls -eq 0) "A missing -ClientId should be refused before any call (exit $($noClient.Code))."
    $adminModules = $r.adminModules
    Assert-That ($adminModules.Code -eq 1 -and $adminModules.Flat -match '-UseAdminModules is not for -AuthMethod ClientSecret' -and $adminModules.Tokens.Count -eq 0) "-UseAdminModules with an application sign-in should be refused before any call (exit $($adminModules.Code))."

    # ---- 11. -Profile Deep
    $env:PPCS_DOTSOURCE = '1'
    try {
        foreach ($case in @(
                @{ Args = '-AuthMethod ClientSecret -TenantId contoso.onmicrosoft.com -ClientId 11111111-2222-4333-8444-555555555555'; Expect = 'ADMIN_OFF'; Name = 'an application sign-in with ClientSecret' }
                @{ Args = '-AuthMethod Certificate -TenantId contoso.onmicrosoft.com -ClientId 11111111-2222-4333-8444-555555555555'; Expect = 'ADMIN_OFF'; Name = 'an application sign-in with Certificate' }
                @{ Args = ''; Expect = 'ADMIN_ON'; Name = 'the default sign-in' }
                @{ Args = '-AuthMethod Az'; Expect = 'ADMIN_ON'; Name = 'an Az session' }
            )) {
            $child = Invoke-ChildCommand (". '$quotedScript' -Profile Deep $($case.Args) 3>`$null; if (`$script:RunAdminModules) { 'ADMIN_ON' } else { 'ADMIN_OFF' }") 120
            Assert-That ($child.Text -match "(?m)^$($case.Expect)\s*$") "-Profile Deep with $($case.Name) should give $($case.Expect) (got: $($child.Text.Trim()))."
        }
    }
    finally { Remove-Item Env:\PPCS_DOTSOURCE -ErrorAction SilentlyContinue }

    # ---- 12. a whole review through an Az session that belongs to an application: the tokens it will need are asked for at the start
    $z = $r.azApp
    $zSummary = Get-RunSummary $z.Dir
    Assert-That ($z.Code -eq 2 -and $z.Text -match "Signed in as application $appId" -and $z.Text -notmatch 'E2E RUN FAILED|Check failed') "An Az session of an application should run as an app-only run (exit $($z.Code)). Console: $($z.Text.Substring(0, [Math]::Min(1500, $z.Text.Length)))"
    Assert-That ($null -ne $zSummary -and $zSummary.Parameters.AuthMethod -ceq 'Az' -and $zSummary.Parameters.AppOnly -eq $true -and [string]$zSummary.RunBy -ceq "application $appId") 'The summary of an Az run of an application should name the method, say it is app-only and name the application.'
    Assert-That ($z.Flat -match 'Asking for the \d+ tokens the run will need now') "An app-only Az run should say that it asks for its tokens at the start (console: $($z.Flat.Substring(0, [Math]::Min(1500, $z.Flat.Length))))."
    $zEarly = @($z.AzLog | Where-Object { $_.Kind -eq 'token' -and ($_.Value -like '*graph.microsoft.com' -or $_.Value -like '*.dynamics.com') })
    $zFirstCall = @($z.AzLog | Where-Object { $_.Kind -eq 'call' -and ($_.Value -eq 'graph.microsoft.com' -or $_.Value -like '*.dynamics.com') } | Select-Object -First 1)
    Assert-That ($zEarly.Count -ge 2 -and $zFirstCall.Count -eq 1 -and @($zEarly | Where-Object { $_.Index -gt $zFirstCall[0].Index }).Count -eq 0) "Every Graph and Dataverse token should be asked for before the first call to Graph or Dataverse (tokens: $($zEarly.Count), first call at $(@($zFirstCall | ForEach-Object { $_.Index }) -join ''))."
    $zTwice = @($z.AzLog | Where-Object { $_.Kind -eq 'token' } | Group-Object Value | Where-Object { $_.Count -gt 1 })
    Assert-That ($zTwice.Count -eq 0) "A token that is in hand should not be asked for again (asked twice: $(($zTwice | ForEach-Object { $_.Name }) -join ', '))."
}
finally {
    if ($imported -and $store) {
        try {
            $rsaKey = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($imported)
            $store.Remove($imported)
            if ($rsaKey -is [System.Security.Cryptography.RSACng]) { $rsaKey.Key.Delete() }
        }
        catch { Write-Verbose "The test certificate could not be removed from the store: $($_.Exception.Message)" }
    }
    if ($store) { $store.Close() }
    foreach ($n in $envNames) { Remove-Item "Env:\$n" -ErrorAction SilentlyContinue }
    Remove-Item Env:\PPCS_DOTSOURCE -ErrorAction SilentlyContinue
    if (-not $KeepPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) {
    Write-Host "FAILED: $($failures.Count) of $checks checks" -ForegroundColor Red
    $failures | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}
Write-Host "PASSED: $checks checks" -ForegroundColor Green
