<#
.SYNOPSIS
    Checks that the Advisor step tells the console what it is doing, so a long run never looks stuck.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), answers every call with made-up Advisor data (nothing is sent anywhere, and Start-Sleep
    is replaced so no test waits) and checks that:
      1. a paged Advisor run prints a start note, the number of recommendations, one line per recommendation with a counter and running total, a line per
         extra page, and a completion line with the counts and the elapsed time;
      2. a throttled call (HTTP 429 with Retry-After) says how long it waits, waits in slices of at most 10 seconds and prints a line for each slice, and a
         server error without Retry-After uses the same wording without a step name;
      3. a refused resource call, a refused recommendations call (401 or 403), an empty result and a list that is cut at the page limit each print a clear
         message that says the run continues;
      4. nothing printed holds a token, a query string or a URL, and text from the service is stripped of control characters and shortened;
      5. the findings, their evidence, the Advisor data and the API log are exactly what the Advisor step produced before the console output was added;
      6. a recommendation whose resources call answers HTTP 400 "does not support resource listing" (a tenant-level recommendation, with the apostrophes
         JSON-escaped as \u0027 as the service sends them) is not a failure: it prints one calm line, keeps its finding (with the Actions page as the place
         to act), is counted apart in the completion line, adds no limitation, and leaves the other recommendations alone, while any other 400, a 403 and a
         500 are still reported as failed resource calls;
      7. that documented answer is also not a failed call in Data collection health (the totals, the host row and the failure causes) or when a Not verified
         finding looks for the refused calls behind it, while api-log.csv still lists it as answered (the report tests in Test-CoverageGaps.ps1 check the files).
    It exits with code 1 when anything is wrong. It runs in CI.

.PARAMETER Show
    Prints the console lines of the main scenario, so you can read what a person sees.

.EXAMPLE
    .\tools\Test-AdvisorProgress.ps1 -Show
#>
[CmdletBinding()]
param([string]$ScriptPath, [switch]$Show)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath

# Get-RetryAfterSeconds names System.Net.Http types, which a fresh Windows PowerShell 5.1 session has not loaded (a session that signed in with Az has). Load it so
# the made-up Retry-After header is read the same way on both editions.
Add-Type -AssemblyName System.Net.Http

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

if (-not ('FakeAdvisorHttpException' -as [type])) {
    Add-Type -TypeDefinition @'
public class FakeAdvisorResponse { public int StatusCode; public System.Collections.Hashtable Headers; }
public class FakeAdvisorHttpException : System.Exception {
    public FakeAdvisorResponse Response;
    public FakeAdvisorHttpException(int code, string retryAfter) : base("HTTP " + code) {
        Response = new FakeAdvisorResponse();
        Response.StatusCode = code;
        Response.Headers = new System.Collections.Hashtable();
        if (retryAfter != null) { Response.Headers["Retry-After"] = retryAfter; }
    }
}
'@
}

# ---- the network: the only two functions that leave the script
$script:Mode = 'full'
$script:Throttled = $false
$script:Slept = New-Object System.Collections.Generic.List[int]
$script:Flaky = 0
$esc = [string][char]27
$longName = "High usage $esc[31mapps" + ('x' * 100)
# The body exactly as the service sends it: the apostrophes are JSON-escaped as \u0027 (single quotes keep the backslashes literal).
$noListBody = '{"error":{"code":"BadRequest","message":"Recommendation \u0027MissingCatchAllEnvironmentRoutingRuleForPPAC\u0027 does not support resource listing."}}'
function Get-MockRecommendation {
    param([string]$Scenario, [int]$Count)
    @{ scenario = $Scenario; details = @{ resourceCount = $Count; lastRefreshedTimestamp = '2026-01-02T03:04:05Z' } }
}
function Get-AccessTokenFor { param([string]$Resource) 'fake-token-TOPSECRET' }
function Start-Sleep { [CmdletBinding()] param([int]$Seconds, [int]$Milliseconds) $script:Slept.Add($Seconds) }
function Get-MockResponse {
    param([string]$Path, [string]$Query)
    $base = 'https://api.powerplatform.com/analytics/advisorRecommendations'
    if ($Path -match '/advisorRecommendations/scenarios$') {
        if ($script:Mode -eq 'denied') { return @{ Status = 403 } }
        return @{ Body = @{ value = @(
                    @{ scenario = 'UnusedApps'; scenarioName = 'Unused apps' }
                    @{ scenario = 'HighUsageApps'; scenarioName = $longName }
                    @{ scenario = 'BrokenScenario'; scenarioName = 'Broken scenario' }
                    @{ scenario = 'TenantWide'; scenarioName = 'Tenant routing rule' }
                    @{ scenario = 'TenantWideTwo'; scenarioName = 'Tenant setting' }
                    @{ scenario = 'OtherBadRequest'; scenarioName = 'Other bad request' }
                    @{ scenario = 'ForbiddenWithText'; scenarioName = 'Forbidden scenario' }
                    @{ scenario = 'ServerBroken'; scenarioName = 'Server broken' }
                ) } }
    }
    if ($Path -match '/advisorRecommendations/(?<s>[^/]+)/resources$') {
        switch ($Matches.s) {
            'UnusedApps' {
                if ($Query -match 'SECRETSKIP2') { return @{ Body = @{ value = @(@{ resourceName = 'App C'; resourceType = 'canvasapp'; environmentName = 'Env 1'; resourceUsage = 0 }) } } }
                return @{ Body = @{ value = @(@{ resourceName = 'App A'; resourceType = 'canvasapp'; environmentName = 'Env 1'; resourceUsage = 0 }, @{ resourceName = 'App B'; resourceType = 'canvasapp'; environmentName = 'Env 2'; resourceUsage = 1 }); nextLink = "${base}/UnusedApps/resources?api-version=2024-10-01&skipToken=SECRETSKIP2" } }
            }
            'HighUsageApps' {
                if (-not $script:Throttled) { $script:Throttled = $true; return @{ Status = 429; RetryAfter = '25' } }
                return @{ Body = @{ value = @(@{ resourceName = 'App D'; resourceType = 'canvasapp'; environmentName = 'Env 1'; resourceUsage = 900 }, @{ resourceName = 'App E'; resourceType = 'canvasapp'; environmentName = 'Env 1'; resourceUsage = 800 }) } }
            }
            'BrokenScenario' { return @{ Status = 403 } }
            'TenantWide' { return @{ Status = 400; ErrorBody = $noListBody } }
            'TenantWideTwo' { return @{ Status = 400; ErrorBody = $noListBody.Replace('MissingCatchAllEnvironmentRoutingRuleForPPAC', 'AnotherTenantScenario') } }
            'OtherBadRequest' { return @{ Status = 400; ErrorBody = '{"error":{"code":"BadRequest","message":"The scenario value is not valid."}}' } }
            'ForbiddenWithText' { return @{ Status = 403; ErrorBody = $noListBody } }
            'ServerBroken' { return @{ Status = 500 } }
            'Endless' {
                $n = 1; if ($Query -match '[&?]n=(\d+)') { $n = [int]$Matches[1] + 1 }
                return @{ Body = @{ value = @(@{ resourceName = "App $n"; resourceType = 'canvasapp'; environmentName = 'Env 1'; resourceUsage = 1 }); nextLink = "${base}/Endless/resources?api-version=2024-10-01&n=$n" } }
            }
        }
    }
    if ($Path -match '/advisorRecommendations$') {
        if ($script:Mode -eq 'denied') { return @{ Status = 403 } }
        if ($script:Mode -eq 'empty') { return @{ Body = @{ value = @() } } }
        if ($script:Mode -eq 'tenant') {
            return @{ Body = @{ value = @((Get-MockRecommendation 'UnusedApps' 2), (Get-MockRecommendation 'TenantWide' 1), (Get-MockRecommendation 'NoActivity' 0)) } }
        }
        if ($script:Mode -eq 'mixed') {
            return @{ Body = @{ value = @((Get-MockRecommendation 'TenantWide' 1), (Get-MockRecommendation 'OtherBadRequest' 1), (Get-MockRecommendation 'ForbiddenWithText' 3), (Get-MockRecommendation 'ServerBroken' 2), (Get-MockRecommendation 'TenantWideTwo' 4), (Get-MockRecommendation 'UnusedApps' 2)) } }
        }
        if ($script:Mode -eq 'endless') { return @{ Body = @{ value = @(@{ scenario = 'Endless'; details = @{ resourceCount = 5000; lastRefreshedTimestamp = '2026-01-02T03:04:05Z' } }) } } }
        if ($Query -match 'SECRETSKIP1') {
            return @{ Body = @{ value = @(
                        @{ scenario = 'NoActivity'; details = @{ resourceCount = 0; lastRefreshedTimestamp = '2026-01-02T03:04:05Z' } }
                        @{ scenario = 'BrokenScenario'; details = @{ resourceCount = 4; lastRefreshedTimestamp = '2026-01-02T03:04:05Z' } }
                    ) } }
        }
        return @{ Body = @{ value = @(
                    @{ scenario = 'UnusedApps'; details = @{ resourceCount = 3; lastRefreshedTimestamp = '2026-01-02T03:04:05Z' } }
                    @{ scenario = 'HighUsageApps'; details = @{ resourceCount = 2; lastRefreshedTimestamp = '2026-01-02T03:04:05Z' } }
                ); nextLink = "${base}?api-version=2024-10-01&skipToken=SECRETSKIP1" } }
    }
    return @{ Status = 404 }
}
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    if ($TimeoutSec -le 0) { throw 'Expected a positive API request timeout.' }
    $u = [uri]$Uri
    if ($script:Flaky -gt 0) { $script:Flaky--; throw (New-Object FakeAdvisorHttpException(503, $null)) }
    $r = Get-MockResponse $u.AbsolutePath $u.Query
    if ($r.Status -and $r.Status -ne 200) {
        $ex = New-Object FakeAdvisorHttpException($r.Status, $r.RetryAfter)
        if ($r.ErrorBody) {
            # The response body reaches the script as ErrorDetails.Message, as it does from the real cmdlet.
            $er = New-Object System.Management.Automation.ErrorRecord($ex, 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $Uri)
            $er.ErrorDetails = New-Object System.Management.Automation.ErrorDetails($r.ErrorBody)
            $PSCmdlet.ThrowTerminatingError($er)
        }
        throw $ex
    }
    [pscustomobject]@{ StatusCode = 200; Content = ($r.Body | ConvertTo-Json -Depth 10 -Compress) }
}

function Initialize-TestState {
    param([string]$Mode)
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:AdvisorData.Clear()
    $script:Mode = $Mode; $script:Throttled = $false; $script:Slept.Clear(); $script:Flaky = 0
}
function Get-ConsoleLine {
    param([scriptblock]$Action)
    @(& $Action 6>&1 | ForEach-Object { "$_" })
}
function Test-Line {
    param([string[]]$Lines, [string]$Pattern)
    @($Lines | Where-Object { $_ -match $Pattern }).Count -gt 0
}
function Assert-NoSecret {
    param([string[]]$Lines, [string]$Where)
    foreach ($l in $Lines) {
        Assert-That ($l -notmatch 'fake-token|TOPSECRET|Bearer|SECRETSKIP|skipToken|api-version|https?://|powerplatform\.com') "$Where : a console line holds a token, query string or URL: $l"
        Assert-That ($l -notmatch '[\x00-\x08\x0B-\x1F\x7F]') "$Where : a console line holds a control character: $l"
    }
}

# ---- 1 to 5: a full run with paging, throttling and a refused resource call
Initialize-TestState 'full'
$lines = Get-ConsoleLine { Test-AdvisorRecommendations }
if ($Show) { Write-Host "`n--- console lines of the full scenario ---"; $lines | ForEach-Object { Write-Host $_ }; Write-Host "--- sleeps: $($script:Slept -join ', ') ---`n" }

Assert-That (Test-Line $lines '^  Advisor: reading recommendations\. This can take several minutes in a large tenant or when the service throttles requests; the script is still working\.$') 'The start note is missing'
Assert-That (Test-Line $lines '^  Advisor: reading scenario names\.\.\.$') 'The scenario names note is missing'
Assert-That (Test-Line $lines '^  Advisor: recommendations: reading page 2, 2 row\(s\) so far') 'The page line for the recommendations list is missing'
Assert-That (Test-Line $lines '^  Advisor: found 4 recommendation\(s\); reading the resources behind each one\.\.\.$') 'The recommendation count line is missing'
Assert-That (Test-Line $lines '^  Advisor: recommendation 1 of 4 \(Unused apps\): reading 3 resource\(s\); 0 read so far, \d+ s elapsed\.\.\.$') 'The line for recommendation 1 (counter, resource count, running total) is missing'
Assert-That (Test-Line $lines '^  Advisor: recommendation 1 of 4 \(Unused apps\): reading page 2, 2 row\(s\) so far, \d+ s on this call\.\.\.$') 'The page line for the resources of recommendation 1 is missing'
Assert-That (Test-Line $lines '^  Advisor: recommendation 2 of 4 \(High usage  \[31mappsx{37}\.\.\.\): reading 2 resource\(s\); 3 read so far') 'Recommendation 2 should show the running total of 3 and a shortened service name'
Assert-That (-not (Test-Line $lines 'recommendation 3 of 4')) 'A recommendation with no resources makes no call and should print no line'
Assert-That (Test-Line $lines '^  Advisor: recommendation 4 of 4 \(Broken scenario\): the resource call failed \(HTTP 403\); this recommendation is reported without its resource list and the run continues\.$') 'The refused resource call message is missing'
Assert-That (Test-Line $lines '^  Advisor: collected 5 resource\(s\) across 4 recommendation\(s\) in (\d+ s|\d+m \d\ds); 1 resource call\(s\) failed\.$') 'The completion line (counts, elapsed time, failures) is missing'

# The 429 wait: announced with the step name and counter, then 10 + 10 + 5 seconds with a line for each remaining slice.
Assert-That (Test-Line $lines 'recommendation 2 of 4 \(High usage  \[31mappsx{37}\.\.\.\): HTTP 429, the service is throttling requests; waiting 25 s before retry 1 of 4\.$') 'The throttling wait message is missing'
Assert-That (Test-Line $lines 'still waiting, 15 s left before retry 1 of 4\.$') 'The first heartbeat of the 25 second wait is missing'
Assert-That (Test-Line $lines 'still waiting, 5 s left before retry 1 of 4\.$') 'The second heartbeat of the 25 second wait is missing'
Assert-That (($script:Slept -join ',') -eq '10,10,5') "A 25 second wait should sleep in slices 10,10,5 (got $($script:Slept -join ','))"
Assert-That ((@($lines | Where-Object { $_ -match 'still waiting' }).Count) -eq 2) 'There should be exactly two heartbeat lines for the 25 second wait'

Assert-NoSecret $lines 'full scenario'
Assert-That (-not (Test-Line $lines ([regex]::Escape($esc)))) 'The service name must not reach the console with its escape character'

# What the step produced: unchanged by the console output.
$f = @($script:Findings)
Assert-That ($f.Count -eq 4) "Expected 4 findings, got $($f.Count)"
Assert-That (@($f | Where-Object { $_.Id -ne '2.6' }).Count -eq 0) 'Every Advisor finding keeps ID 2.6'
$byTitle = @{}; foreach ($x in $f) { $byTitle[$x.Title] = $x }
$u = $byTitle['Advisor recommendation: Unused apps']
Assert-That ($u -and $u.Status -eq 'Warning' -and $u.Value -eq '3 resource(s); last refreshed 2026-01-02 03:04 UTC' -and $u.EvidenceCount -eq 3) 'Finding for Unused apps changed'
$h = $byTitle["Advisor recommendation: $longName"]
Assert-That ($h -and $h.Status -eq 'Warning' -and $h.Value -like '2 resource(s)*' -and $h.EvidenceCount -eq 2) 'Finding for the throttled recommendation changed (it must still collect its 2 resources after the retry)'
$n = $byTitle['Advisor recommendation: NoActivity']
Assert-That ($n -and $n.Status -eq 'Pass' -and $n.Value -like '0 resource(s)*' -and $n.EvidenceCount -eq 0) 'Finding for a recommendation with no resources changed (the title falls back to the scenario ID)'
$b = $byTitle['Advisor recommendation: Broken scenario']
Assert-That ($b -and $b.Status -eq 'Warning' -and $b.Value -like '4 resource(s)*' -and $b.EvidenceCount -eq 0) 'Finding for the refused resource call changed'
Assert-That ($script:AdvisorData.Count -eq 4 -and @($script:AdvisorData['UnusedApps'].Resources).Count -eq 3 -and @($script:AdvisorData['HighUsageApps'].Resources).Count -eq 2) 'AdvisorData changed'
$log = @($script:ApiLog)
Assert-That ($log.Count -eq 5) "Expected 5 API log rows (recommendations, scenarios, 3 resource reads, 1 of them failed), got $($log.Count)"
Assert-That (@($log | Where-Object { -not $_.Ok }).Count -eq 1 -and @($log | Where-Object { $_.Endpoint -match '\?' }).Count -eq 0) 'The API log should hold one failed call and no query strings'
Assert-That ((@($script:Limitations).Count) -eq 0) 'The progress lines must not add limitations'

# ---- 3: the recommendations call is refused
Initialize-TestState 'denied'
$lines = Get-ConsoleLine { Test-AdvisorRecommendations }
Assert-That (Test-Line $lines '^  Advisor: scenario names could not be read \(HTTP 403\); scenario IDs are used instead\.$') 'The scenario names failure message is missing'
Assert-That (Test-Line $lines '^  Advisor: the recommendations call failed \(HTTP 403\)\. Access was denied; the signed-in account needs the Power Platform Administrator role\. The Advisor findings will be Not verified and the run continues\.$') 'The denied message is missing'
Assert-That (-not (Test-Line $lines 'collected')) 'A refused run must not print a completion line'
Assert-NoSecret $lines 'denied'
Assert-That (@($script:Findings).Count -eq 1 -and $script:Findings[0].Id -eq '2.6' -and $script:Findings[0].Status -eq 'Unavailable') 'A refused recommendations call should still give one Not verified 2.6 finding'

# ---- 3: nothing to read
Initialize-TestState 'empty'
$lines = Get-ConsoleLine { Test-AdvisorRecommendations }
Assert-That (Test-Line $lines '^  Advisor: no active recommendations \(checked in (\d+ s|\d+m \d\ds)\)\.$') 'The no recommendations message is missing'
Assert-That (@($script:Findings).Count -eq 1 -and $script:Findings[0].Status -eq 'Pass' -and $script:Findings[0].Title -eq 'Advisor recommendations') 'The empty result should still give one Pass finding'

# ---- 3: a resource list that hits the page limit says it is incomplete
Initialize-TestState 'endless'
$lines = Get-ConsoleLine { Test-AdvisorRecommendations }
Assert-That (Test-Line $lines 'recommendation 1 of 1 \(Endless\): reading page 100, 99 row\(s\) so far') 'The last page line is missing'
Assert-That (Test-Line $lines 'recommendation 1 of 1 \(Endless\): the resource list was cut short after 100 resource\(s\), so it is incomplete\.$') 'The cut-short message is missing'
Assert-That (Test-Line $lines '^  Advisor: collected 100 resource\(s\) across 1 recommendation\(s\) in ') 'The completion line after a cut-short list is missing'
Assert-NoSecret $lines 'endless'

# ---- 6: a tenant-level recommendation has no resource list; that is expected, not a failure
function Get-MockApiResult { param([int]$Status, [string]$Text) [pscustomobject]@{ Ok = $false; Status = $Status; Error = $Text; Data = $null; Truncated = $false } }
Initialize-TestState 'tenant'
$lines = Get-ConsoleLine { Test-AdvisorRecommendations }
if ($Show) { "`n--- console lines with a tenant-level recommendation ---" | Out-Host; $lines | Out-Host; '---' | Out-Host }
Assert-That (Test-Line $lines '^  Advisor: recommendation 2 of 3 \(Tenant routing rule\): Advisor does not list resources for this recommendation, which is expected for a tenant-level recommendation; nothing more to read\.$') 'The calm line for a recommendation without a resource list is missing'
Assert-That (-not (Test-Line $lines 'failed|denied|error')) 'A recommendation without a resource list must not print a failure-like line'
Assert-That (Test-Line $lines '^  Advisor: collected 3 resource\(s\) across 3 recommendation\(s\) in (\d+ s|\d+m \d\ds); 1 recommendation has no resource list\.$') 'The completion line should count the recommendation without a resource list apart and report no failure'
Assert-NoSecret $lines 'tenant-level'
$f = @($script:Findings)
$byTitle = @{}; foreach ($x in $f) { $byTitle[$x.Title] = $x }
Assert-That ($f.Count -eq 3 -and @($f | Where-Object { $_.Id -ne '2.6' }).Count -eq 0) "A tenant-level recommendation keeps its 2.6 finding (expected 3 findings, got $($f.Count))"
$t = $byTitle['Advisor recommendation: Tenant routing rule']
Assert-That ($t -and $t.Status -eq 'Warning' -and $t.Value -eq '1 resource(s); last refreshed 2026-01-02 03:04 UTC' -and $t.EvidenceCount -eq 0) 'The tenant-level finding should stay a Warning with the count Advisor reported and no evidence rows'
Assert-That ($t -and $t.Confidence -ne 'NotVerified' -and $t.Status -ne 'Unavailable') 'A tenant-level recommendation was read successfully, so its finding must not be Not verified'
Assert-That ($t -and $t.Recommendation -match 'Actions page in the Power Platform admin center' -and $t.Recommendation -match 'no per-resource list' -and $t.Recommendation -notmatch 'managed environments') 'The tenant-level finding should point to the Actions page and not use the managed environments sentence'
Assert-That ($t -and $t.Detail -match 'does not list resources for this recommendation' -and $t.Detail -match 'whole tenant') 'The tenant-level finding should explain why there is no resource list'
$u = $byTitle['Advisor recommendation: Unused apps']
Assert-That ($u -and $u.Status -eq 'Warning' -and $u.EvidenceCount -eq 3 -and $u.Detail -eq '' -and $u.Recommendation -eq 'Open the Actions page in PPAC and remediate the listed resources (managed environments only).') 'A resource-based recommendation next to it must be unchanged'
$n = $byTitle['Advisor recommendation: NoActivity']
Assert-That ($n -and $n.Status -eq 'Pass' -and $n.Detail -eq '' -and $n.Recommendation -eq '') 'A recommendation with no resources must be unchanged'
Assert-That ($script:AdvisorData.Count -eq 3 -and @($script:AdvisorData['UnusedApps'].Resources).Count -eq 3) 'The resources of the other recommendation were not collected'
$td = $script:AdvisorData['TenantWide']
Assert-That ($td -and $td.Count -eq 1 -and $td.Name -eq 'Tenant routing rule' -and $td.Resources -is [array] -and $td.Resources.Count -eq 0) 'AdvisorData should hold the tenant-level recommendation with an empty Resources array'
Assert-That ((@($td.PSObject.Properties.Name) -join ',') -eq (@($script:AdvisorData['UnusedApps'].PSObject.Properties.Name) -join ',') -and (@($td.PSObject.Properties.Name) -join ',') -eq 'Scenario,Name,Count,Resources') 'AdvisorData entries should keep the same shape'
# The usage code reads AdvisorData like this; an empty Resources array must be safe.
Assert-That (@($script:AdvisorData.Keys | Where-Object { @($script:AdvisorData[$_].Resources).Count -gt 0 }).Count -eq 1 -and @($script:AdvisorData.Values | ForEach-Object { @($_.Resources) }).Count -eq 3) 'Consumers of AdvisorData should cope with an empty Resources array'
$log = @($script:ApiLog)
Assert-That ($log.Count -eq 4) "Expected 4 API log rows (recommendations, scenarios, 2 resource reads), got $($log.Count)"
$bad = @($log | Where-Object { -not $_.Ok })
Assert-That ($bad.Count -eq 1 -and $bad[0].Status -eq 400 -and $bad[0].Name -eq 'Analytics: resources for TenantWide' -and $bad[0].Error -match 'does not support resource listing') 'The API log should still record the HTTP 400 call, with the service message'
Assert-That (@($script:Limitations).Count -eq 0) 'A recommendation without a resource list must not add a limitation'
# The usage analysis reads AdvisorData; it must run on it as before, with the same unused-app result as the resource-based recommendation alone.
$noInventory = @{}; foreach ($k in 'Apps', 'Flows', 'Agents', 'Sites', 'Envs') { $noInventory[$k] = Get-MockApiResult 403 'not read in this test' }
$usageError = $null
try { $null = Get-ConsoleLine { Test-Usage -Inv $noInventory -EnvMap @{} -AgentView $null } } catch { $usageError = $_.Exception.Message }
Assert-That (-not $usageError) "Test-Usage should cope with a recommendation that has no resources (got: $usageError)"
$f183 = @($script:Findings | Where-Object { $_.Id -eq '18.3' })
Assert-That ($f183.Count -eq 1 -and $f183[0].Value -eq '3 unused app(s) in managed environments') 'The unused app result must not change because of a recommendation without a resource list'

# ---- 6: any other 400, a 403 (even with the same text) and a 500 are still failures, counted and printed as before
Initialize-TestState 'mixed'
$lines = Get-ConsoleLine { Test-AdvisorRecommendations }
$failTail = '; this recommendation is reported without its resource list and the run continues\.$'
Assert-That (Test-Line $lines "^  Advisor: recommendation 1 of 6 \(Tenant routing rule\): Advisor does not list resources for this recommendation, which is expected for a tenant-level recommendation; nothing more to read\.$") 'The calm line for the first tenant-level recommendation is missing'
Assert-That (Test-Line $lines "^  Advisor: recommendation 5 of 6 \(Tenant setting\): Advisor does not list resources for this recommendation, which is expected for a tenant-level recommendation; nothing more to read\.$") 'The calm line for the second tenant-level recommendation is missing'
Assert-That (@($lines | Where-Object { $_ -match 'expected for a tenant-level recommendation' }).Count -eq 2) 'Only the two recommendations without a resource list should print the calm line'
Assert-That (Test-Line $lines "^  Advisor: recommendation 2 of 6 \(Other bad request\): the resource call failed \(HTTP 400\)$failTail") 'A 400 with a different message must still be reported as a failed resource call'
Assert-That (Test-Line $lines "^  Advisor: recommendation 3 of 6 \(Forbidden scenario\): the resource call failed \(HTTP 403\)$failTail") 'A 403 must still be reported as a failed resource call, whatever its text'
Assert-That (Test-Line $lines "^  Advisor: recommendation 4 of 6 \(Server broken\): the resource call failed \(HTTP 500\)$failTail") 'A 500 must still be reported as a failed resource call'
Assert-That (Test-Line $lines '^  Advisor: collected 3 resource\(s\) across 6 recommendation\(s\) in (\d+ s|\d+m \d\ds); 3 resource call\(s\) failed; 2 recommendations have no resource list\.$') 'The completion line should count 3 real failures and 2 recommendations without a resource list apart'
Assert-NoSecret $lines 'mixed'
$f = @($script:Findings)
$byTitle = @{}; foreach ($x in $f) { $byTitle[$x.Title] = $x }
Assert-That ($f.Count -eq 6 -and @($f | Where-Object { $_.Status -ne 'Warning' }).Count -eq 0) 'Every recommendation with resources keeps a Warning finding'
foreach ($title in 'Other bad request', 'Forbidden scenario', 'Server broken', 'Unused apps') {
    $x = $byTitle["Advisor recommendation: $title"]
    Assert-That ($x -and $x.Detail -eq '' -and $x.Recommendation -eq 'Open the Actions page in PPAC and remediate the listed resources (managed environments only).') "The finding for '$title' must keep the managed environments recommendation and have no detail"
}
foreach ($title in 'Tenant routing rule', 'Tenant setting') {
    $x = $byTitle["Advisor recommendation: $title"]
    Assert-That ($x -and $x.Detail -match 'does not list resources' -and $x.Recommendation -match 'no per-resource list') "The finding for '$title' should explain that it has no resource list"
}
Assert-That ($byTitle['Advisor recommendation: Tenant setting'].Value -like '4 resource(s)*') 'The count Advisor reported is kept for a tenant-level recommendation'
Assert-That (@($script:AdvisorData['UnusedApps'].Resources).Count -eq 3 -and @($script:AdvisorData['TenantWideTwo'].Resources).Count -eq 0) 'Resources of the recommendation that has them are still collected'
$log = @($script:ApiLog)
Assert-That ($log.Count -eq 8 -and @($log | Where-Object { -not $_.Ok }).Count -eq 5) 'The API log should hold every call, 5 of them not successful (2 tenant-level 400s, a 400, a 403 and a 500)'
Assert-That (@($script:Limitations).Count -eq 0) 'Failed resource calls and tenant-level recommendations add no limitation'

# ---- 6: how a resources answer is told apart (HTTP 400 and the documented message, after decoding the JSON escapes)
Assert-That (Test-AdvisorNoResourceList (Get-MockApiResult 400 $noListBody)) 'The JSON-escaped (\u0027) body should be recognized'
Assert-That (Test-AdvisorNoResourceList (Get-MockApiResult 400 "Recommendation 'Anything' does not support resource listing.")) 'The decoded message should be recognized'
Assert-That (Test-AdvisorNoResourceList (Get-MockApiResult 400 'RECOMMENDATION X DOES NOT SUPPORT RESOURCE LISTING.')) 'The match should not depend on case'
Assert-That (-not (Test-AdvisorNoResourceList (Get-MockApiResult 403 $noListBody))) 'A 403 with the same text is not a recommendation without a resource list'
Assert-That (-not (Test-AdvisorNoResourceList (Get-MockApiResult 404 'does not support resource listing'))) 'A 404 is not a recommendation without a resource list'
Assert-That (-not (Test-AdvisorNoResourceList (Get-MockApiResult 400 'The scenario value is not valid.'))) 'A 400 with another message is a failure'
Assert-That (-not (Test-AdvisorNoResourceList (Get-MockApiResult 400 'Response status code does not indicate success: 400 (Bad Request).'))) 'A 400 without the documented message is a failure'
Assert-That (-not (Test-AdvisorNoResourceList (Get-MockApiResult 400 ''))) 'A 400 with no body is a failure'
Assert-That (-not (Test-AdvisorNoResourceList (Get-MockApiResult 0 $null))) 'No response is a failure'

# ---- 7: the answer Advisor documents is not a failed call in Data collection health or in the Not verified groups, but api-log.csv still has it as it was answered
Initialize-TestState 'mixed'
$null = Get-ConsoleLine { Test-AdvisorRecommendations }
$health = Get-ApiHealth
Assert-That ($health.Total -eq 8 -and $health.Failed -eq 3 -and $health.Expected -eq 2 -and $health.Ok -eq 5) "Data collection health should count 3 failed calls and 2 expected answers of 8 (got total $($health.Total), failed $($health.Failed), expected $($health.Expected), ok $($health.Ok))"
$hostRow = @($health.Hosts)
Assert-That ($hostRow.Count -eq 1 -and $hostRow[0].Calls -eq 8 -and $hostRow[0].Failed -eq 3 -and $hostRow[0].Succeeded -eq 5 -and $hostRow[0].SuccessRate -eq [int][math]::Round(100 * 5 / 8, 0)) 'The host row should show 3 failed calls of 8 and the success rate that follows'
Assert-That (@($health.Causes).Count -eq 3 -and @($health.Causes | Where-Object { $_.Calls -ne 1 }).Count -eq 0) 'The failure causes should list the other 400, the 403 and the 500 once each, without the two expected 400s'
Assert-That (@($script:ApiLog | Where-Object { -not $_.Ok -and $_.Expected }).Count -eq 2 -and @($script:ApiLog | Where-Object { -not $_.Ok -and $_.Expected -and $_.Status -ne 400 }).Count -eq 0) 'Only the two documented HTTP 400 calls should be marked as expected'
Assert-That ((Get-ExpectedAnswerNote $health) -match '^ 2 of them are answers the service documents') 'The health text should say how many answers were expected'
Assert-That ((Get-ExpectedAnswerNote ([pscustomobject]@{ Expected = 0 })) -eq '' -and (Get-ExpectedAnswerNote ([pscustomobject]@{ Expected = 1 })) -match '^ 1 of them is an answer') 'The health text should be empty without expected answers and singular for one'
# A Not verified finding names the status of the calls that were really refused: two expected 400s must not outvote one 403.
$script:ApiLog.Clear(); $script:Findings.Clear()
Add-ApiLog 'Analytics: resources for A' 'GET' "https://$PowerPlatformApiHost/analytics/advisorRecommendations/A/resources" 400 $false 5 0 'Recommendation A does not support resource listing.'
Add-ExpectedApiAnswer 'Analytics: resources for A'
Add-ApiLog 'Analytics: resources for B' 'GET' "https://$PowerPlatformApiHost/analytics/advisorRecommendations/B/resources" 400 $false 5 0 'Recommendation B does not support resource listing.'
Add-ExpectedApiAnswer 'Analytics: resources for B'
Add-ApiLog 'Analytics: advisor recommendations' 'GET' "https://$PowerPlatformApiHost/analytics/advisorRecommendations" 403 $false 5 0 'Forbidden'
Add-Finding -Id '18.1' -Title 'Advisor usage data' -Status Unavailable -Detail 'No advisor recommendation data was returned.' -Source "$PowerPlatformApiHost analytics/advisorRecommendations (usage-based scenarios)"
$gaps = @(Get-CoverageGap)
Assert-That ($gaps.Count -eq 1 -and $gaps[0].Cause -match '403') "The Not verified group should name the refused call (403), not the expected 400s (got: $($gaps | ForEach-Object { $_.Cause }))"
# A call that is not marked, or one that succeeded, is never treated as expected.
$script:ApiLog.Clear()
Add-ApiLog 'Analytics: resources for C' 'GET' "https://$PowerPlatformApiHost/analytics/advisorRecommendations/C/resources" 400 $false 5 0 'Bad request'
Add-ApiLog 'Analytics: resources for D' 'GET' "https://$PowerPlatformApiHost/analytics/advisorRecommendations/D/resources" 200 $true 5 3 ''
Add-ExpectedApiAnswer 'Analytics: resources for D'
Add-ExpectedApiAnswer 'Analytics: no such call'
$health = Get-ApiHealth
Assert-That ($health.Failed -eq 1 -and $health.Expected -eq 0 -and $health.Ok -eq 1 -and @($script:ApiLog | Where-Object { $_.Expected }).Count -eq 0) 'An unmarked failure and a successful call must not become expected answers'

# ---- 2: a server error on any call (no step name) waits with the same wording
Initialize-TestState 'full'
$script:Flaky = 2
$lines = Get-ConsoleLine { $null = Invoke-Api -Name 'Test: any call' -Uri 'https://api.powerplatform.com/analytics/advisorRecommendations/scenarios?api-version=2024-10-01' -Resource 'https://api.powerplatform.com' -Paged }
Assert-That (Test-Line $lines '^  HTTP 503, the service returned a server error; waiting 3 s before retry 1 of 4\.$') 'The generic server error wait message (retry 1) is missing'
Assert-That (Test-Line $lines '^  HTTP 503, the service returned a server error; waiting 5 s before retry 2 of 4\.$') 'The generic server error wait message (retry 2) is missing'
Assert-That (($script:Slept -join ',') -eq '3,5') "Server error waits should be 3 then 5 seconds (got $($script:Slept -join ','))"
Assert-NoSecret $lines 'server error'
# A call that is not asked for progress prints nothing for pages.
Initialize-TestState 'endless'
$lines = Get-ConsoleLine { $null = Invoke-Api -Name 'Test: quiet' -Uri 'https://api.powerplatform.com/analytics/advisorRecommendations/Endless/resources?api-version=2024-10-01' -Resource 'https://api.powerplatform.com' -Paged -MaxPages 3 }
Assert-That ($lines.Count -eq 0) 'A paged call without -Activity should print no page lines'

# ---- the small helpers
Assert-That ((Format-Elapsed ([TimeSpan]::FromSeconds(41.9))) -eq '41 s') 'Format-Elapsed under a minute'
Assert-That ((Format-Elapsed ([TimeSpan]::FromSeconds(161))) -eq '2m 41s') 'Format-Elapsed over a minute'
Assert-That ((ConvertTo-ConsoleText "a$([char]7)b$esc[0m`r`nc" 60) -eq 'a b [0m  c') 'ConvertTo-ConsoleText should replace control characters'
Assert-That ((ConvertTo-ConsoleText ('y' * 100) 10) -eq 'yyyyyyy...') 'ConvertTo-ConsoleText should shorten long text'

if ($failures.Count -gt 0) {
    Write-Host "FAILED: $($failures.Count) of $checks checks" -ForegroundColor Red
    $failures | ForEach-Object { Write-Host " - $_" -ForegroundColor Red }
    exit 1
}
Write-Host "Advisor progress feedback: $checks checks passed." -ForegroundColor Green
