<#
.SYNOPSIS
    Security regression tests: hostile tenant data, credentials in URLs, token host checks, regex run time and report hardening.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE) and answers every web call from a mock, so nothing leaves the machine. It checks that:
      1. text a maker controls (names, descriptions, reasons, owners, titles, with <script>, event handler attributes, </script>, quotes and javascript: addresses)
         is HTML-encoded in report.html, executive-overview.html and drift-report.html, in a normal run and in a -Redact run, and that no script other than the
         report's own runs;
      2. every HTML file carries a Content-Security-Policy whose script hashes match the inline scripts, and the policy loads nothing from outside;
      3. every CSV the run writes starts no cell with = + - @ (tab and carriage return too) without the apostrophe prefix;
      4. the access token goes only to the expected hosts: a next link on another host, over http, or with a user name is not followed, and a Dataverse
         address on another domain gets no token;
      5. a user name, password, token or query string in a URL never reaches the evidence (agent HTTP nodes, knowledge sources and flows), and hosts that only
         contain the word azure or teams are not treated as Microsoft hosts;
      6. the regular expressions that scan maker-written topic YAML finish quickly on blank-line floods (they took minutes before);
      7. the output file names are built from the finding ID and a sanitized slug, never from tenant text;
      8. the report page and the search still work, when Node.js is installed (the script syntax is checked);
      9. the links to the third-party Agent Governance Navigator, in the report (normal and -Redact) and in the README and documents, go only to the fixed addresses
         the script defines (no query string, nothing from the run), open in a new tab with rel noopener noreferrer, and sit in a sentence that says the site is an
         independent third-party tool that is not part of the script and not a Microsoft product.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.

.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-Security.ps1

.EXAMPLE
    .\tools\Test-Security.ps1 -KeepReportPath C:\Temp\hostile
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$script:Auth.TenantGuid = '00000000-0000-0000-0000-000000000000'
$realInvokeApi = (Get-Item -Path Function:\Invoke-Api).ScriptBlock

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# The hostile text. Each piece is something a maker can type into a name or a description.
$evil = @{
    Script  = "<script>window.__pwn=1</script>"
    Img     = "<img src=x onerror=window.__pwn=2>"
    Close   = "</script><script>window.__pwn=3</script>"
    Quote   = "x' onmouseover='window.__pwn=4' y='"
    DQuote  = 'x" onfocus="window.__pwn=5" autofocus="'
    JsHref  = 'javascript:window.__pwn=6'
    Svg     = "<svg/onload=window.__pwn=7>"
    Style   = "</style><style>body{display:none}</style>"
    Comment = "--><script>window.__pwn=8</script><!--"
}
$payload = ($evil.Values -join ' ')
$formula = @("=cmd|' /C calc'!A0", '@SUM(1+1)', '+1+1', '-2+3', "`t=1+1", "`r=1+1")

# ---- the two functions that reach the network: they record what would have been sent
$script:Sent = New-Object System.Collections.ArrayList
$script:TokenCalls = New-Object System.Collections.ArrayList
$script:WebAnswers = @{}
function Get-AccessTokenFor { param([string]$Resource) [void]$script:TokenCalls.Add($Resource); 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    if ($TimeoutSec -le 0) { throw 'Expected a positive API request timeout.' }
    [void]$script:Sent.Add([pscustomobject]@{ Uri = $Uri; Authorization = [string]$Headers['Authorization'] })
    $answer = $script:WebAnswers[$Uri]
    if ($null -eq $answer) { $answer = '{"value":[]}' }
    [pscustomobject]@{ StatusCode = 200; Content = $answer }
}

# ---- 4. the token only goes to expected hosts
$script:Limitations.Clear()
$script:WebAnswers = @{
    'https://graph.microsoft.com/v1.0/things'  = '{"value":[{"id":1}],"@odata.nextLink":"https://attacker.example/steal?x=1"}'
    'https://graph.microsoft.com/v1.0/http'    = '{"value":[{"id":1}],"@odata.nextLink":"http://graph.microsoft.com/v1.0/http2"}'
    'https://graph.microsoft.com/v1.0/user'    = '{"value":[{"id":1}],"@odata.nextLink":"https://graph.microsoft.com@attacker.example/steal"}'
    'https://graph.microsoft.com/v1.0/port'    = '{"value":[{"id":1}],"@odata.nextLink":"https://graph.microsoft.com:8443/v1.0/port2"}'
    'https://graph.microsoft.com/v1.0/relative' = '{"value":[{"id":1}],"@odata.nextLink":"/v1.0/relative2"}'
    'https://graph.microsoft.com/v1.0/good'    = '{"value":[{"id":1}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/good2"}'
    'https://graph.microsoft.com/v1.0/good2'   = '{"value":[{"id":2}]}'
    'https://api.powerplatform.com/x?api-version=1' = '{"value":[{"id":1}],"nextLink":"https://api.powerplatform.com.attacker.example/x"}'
}
foreach ($t in @(
        @{ Path = 'things'; What = 'a next link on another host' }
        @{ Path = 'http'; What = 'a next link downgraded to http' }
        @{ Path = 'user'; What = 'a next link that hides another host behind a user name' }
        @{ Path = 'port'; What = 'a next link on another port' }
        @{ Path = 'relative'; What = 'a relative next link' })) {
    $script:Sent.Clear(); $script:Limitations.Clear()
    $r = Invoke-Api -Name "T $($t.Path)" -Uri "https://graph.microsoft.com/v1.0/$($t.Path)" -Resource 'https://graph.microsoft.com' -Paged
    Assert-That ($script:Sent.Count -eq 1) "Invoke-Api should stop at $($t.What), but it made $($script:Sent.Count) requests."
    Assert-That (@($script:Sent | Where-Object { $_.Uri -notmatch '^https://graph\.microsoft\.com/v1\.0/' }).Count -eq 0) "No request should leave graph.microsoft.com for $($t.What)."
    Assert-That ($r.Ok -and $r.Truncated -and @($r.Data).Count -eq 1) "Results read before $($t.What) should be kept and marked as truncated."
    Assert-That (@($script:Limitations | Where-Object { $_.Area -eq 'Security' }).Count -eq 1) "Ignoring $($t.What) should add one Security limitation."
}
$script:Sent.Clear()
$r = Invoke-Api -Name 'T good' -Uri 'https://graph.microsoft.com/v1.0/good' -Resource 'https://graph.microsoft.com' -Paged
Assert-That ($script:Sent.Count -eq 2 -and @($r.Data).Count -eq 2 -and -not $r.Truncated) 'A next link on the same host over https should still be followed.'
$script:Sent.Clear()
$r = Invoke-Api -Name 'T ppapi' -Uri 'https://api.powerplatform.com/x?api-version=1' -Resource 'https://api.powerplatform.com' -Paged
Assert-That ($script:Sent.Count -eq 1) 'A next link on a host that only starts with the right name (api.powerplatform.com.attacker.example) should not be followed.'

foreach ($bad in @('https://attacker.example/api/data/v9.2/x', 'https://org.crm.dynamics.com.attacker.example/api', 'https://evildynamics.com/api', 'http://org.crm.dynamics.com/api', 'https://user:pw@org.crm.dynamics.com/api', 'https://graph.microsoft.com.attacker.example/v1.0/x', 'file:///c:/secret', 'not a url')) {
    $script:Sent.Clear(); $script:TokenCalls.Clear()
    $r = Invoke-Api -Name 'T host' -Uri $bad -Resource 'https://org.crm.dynamics.com'
    Assert-That (-not $r.Ok -and $script:Sent.Count -eq 0 -and $script:TokenCalls.Count -eq 0) "No token should be requested or sent to $bad."
}
foreach ($good in @('https://org1.crm.dynamics.com/api/data/v9.2/x', 'https://org1.crm9.dynamics.com/api', 'https://org1.crm.microsoftdynamics.us/api', 'https://org1.crm.appsplatform.us/api', 'https://org1.crm.dynamics.cn/api', 'https://graph.microsoft.com/v1.0/me', 'https://api.powerplatform.com/x', 'https://api.bap.microsoft.com/x')) {
    $script:Sent.Clear()
    $r = Invoke-Api -Name 'T host' -Uri $good -Resource 'https://x'
    Assert-That ($r.Ok -and $script:Sent.Count -eq 1 -and $script:Sent[0].Authorization -eq 'Bearer fake-token') "$good is an expected host and should get the request."
}
$GraphHost = 'graph.microsoft.us'
$script:Sent.Clear()
$r = Invoke-Api -Name 'T gov' -Uri 'https://graph.microsoft.us/v1.0/x' -Resource 'https://graph.microsoft.us'
Assert-That ($r.Ok -and $script:Sent.Count -eq 1) 'The host given with -GraphHost should get the request.'
$GraphHost = 'graph.microsoft.com'
$script:Sent.Clear()
$r = Invoke-Api -Name 'T gov' -Uri 'https://graph.microsoft.us/v1.0/x' -Resource 'https://graph.microsoft.us'
Assert-That (-not $r.Ok -and $script:Sent.Count -eq 0) 'A Graph host that was not given with -GraphHost should get no token.'
Assert-That (@($script:ApiLog | Where-Object { $_.Error -like 'Refused:*' }).Count -ge 8) 'A refused request should be written to the API log.'

# ---- 5. credentials in URLs never reach the evidence
$leak = @{
    'http://admin:S3cr3tPw@legacy.partner.example/api?code=QueryCode1' = 'legacy.partner.example'
    'https://TokenInUser9@host.example/x'                               = 'host.example'
    'http://host.example?apikey=QueryKey2'                              = 'host.example'
    'https://host.example#frag=Frag3'                                   = 'host.example'
    'https://Host.Example:8443/path?x=1'                                = 'host.example:8443'
    'http://user:pa/ssWord4@host.example/'                              = 'user'
    'https://{Topic.Host}.example.com/x'                                = '{topic.host}.example.com'
}
foreach ($k in $leak.Keys) {
    $h = Get-HostFromUrl $k
    Assert-That ($h -eq $leak[$k]) "Get-HostFromUrl '$k' should return '$($leak[$k])' (returned '$h')."
    Assert-That ($h -notmatch 'S3cr3tPw|TokenInUser9|QueryKey2|QueryCode1|Frag3|ssWord4') "Get-HostFromUrl '$k' leaked a secret: $h."
}
Assert-That ((Get-UrlHostName 'http://admin:S3cr3tPw@legacy.partner.example/api') -eq 'legacy.partner.example') 'Get-UrlHostName should return the host only.'

$botId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
$yaml = @'
kind: AdaptiveDialog
beginDialog:
  actions:
    - kind: HttpRequestAction
      url: http://svc:S3cr3tPw@legacy.partner.example/api?code=QueryCode1
    - kind: HttpRequestAction
      url: https://TokenInUser9@api.partner.example/x
    - kind: HttpRequestAction
      url: https://q.partner.example?key=QueryKey2
'@
$knowledge = @'
kind: KnowledgeSourceConfiguration
source:
  site: https://user:S3cr3tPw@contoso.sharepoint.com/sites/hr?e=QueryCode1
  web: https://aka.ms.attacker.example/page
  schema: https://schema.attacker.example/x
  fake: https://evilsharepoint.com/sites/x
  real: https://json-schema.org/draft/2020-12/schema
'@
$script:EnvMap = @{ 'e1' = [pscustomobject]@{ Id = 'e1'; Name = 'Prod'; Type = 'Production'; Url = 'https://org1.crm.dynamics.com'; DataverseId = 'dv1'; State = 'Ready' } }
function Invoke-Api {
    param([string]$Name, [string]$Uri, [string]$Method = 'GET', $Body = $null, [string]$Resource, [switch]$Paged, [int]$MaxPages = 100, [hashtable]$ExtraHeaders, [switch]$UseContinuationToken, [switch]$NoServerRetry)
    $data = @()
    if ($Name -like 'Dataverse: bots (*') { $data = @([pscustomobject]@{ botid = $botId; name = 'Leaky bot'; configuration = '{}' }) }
    elseif ($Name -like 'Dataverse: botcomponents*') {
        $data = @(
            [pscustomobject]@{ botcomponentid = 'c1'; name = 'Topic'; componenttype = '9'; data = $yaml; _parentbotid_value = $botId }
            [pscustomobject]@{ botcomponentid = 'c2'; name = 'Knowledge'; componenttype = '16'; data = $knowledge; _parentbotid_value = $botId })
    }
    elseif ($Name -like 'Dataverse: cloud flow definitions*') {
        $uris = '{"actions":{"A":{"inputs":{"uri":"https://svc:S3cr3tPw@api.partner.example/x?code=QueryCode1"}},"B":{"inputs":{"uri":"https://azure-exfil.attacker.example/x"}},"C":{"inputs":{"uri":"https://teams.attacker.example/x"}},"D":{"inputs":{"uri":"https://graph.microsoft.com/v1.0/me"}},"E":{"inputs":{"uri":"https://login.windows.net/x"}},"F":{"inputs":{"uri":"https://graph.microsoft.us/v1.0/me"}},"G":{"inputs":{"uri":"https://logic-apis-westus.azure-apim.net/x"}},"H":{"inputs":{"uri":"https://contoso.sharepoint.us/sites/x"}},"I":{"inputs":{"uri":"https://login.microsoftonline.us/x"}}}}'
        $data = @([pscustomobject]@{ workflowid = 'w1'; name = 'Leaky flow'; statecode = 1; clientdata = $uris; modifiedon = '2026-01-01' })
    }
    [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = $data; Truncated = $false }
}
$script:Findings.Clear()
Test-DeepAgents -EnvMap $script:EnvMap -AgentView @()
Test-DeepFlows -EnvMap $script:EnvMap
$dump = ($script:Findings | ConvertTo-Json -Depth 8) + ($script:DeepAgentRows | ConvertTo-Json -Depth 5)
Assert-That ($script:Findings.Count -gt 0) 'The agent and flow scans should have produced findings.'
Assert-That ($dump -notmatch 'S3cr3tPw|TokenInUser9|QueryKey2|QueryCode1|ssWord4') 'A password, token or query string in a URL reached the findings.'
Assert-That ($dump -match 'legacy\.partner\.example' -and $dump -match 'api\.partner\.example' -and $dump -match 'q\.partner\.example') 'The hosts of the HTTP request nodes should still be reported.'
$knowRow = $script:DeepAgentRows | Select-Object -First 1
Assert-That ($knowRow.SharePointSites -eq 'https://contoso.sharepoint.com/sites/hr') "The SharePoint site should be listed without the user name and query (found '$($knowRow.SharePointSites)')."
Assert-That ($knowRow.PublicSites -match 'aka\.ms\.attacker\.example' -and $knowRow.PublicSites -match 'schema\.attacker\.example' -and $knowRow.PublicSites -match 'evilsharepoint\.com') "Look-alike hosts should be reported as public sites (found '$($knowRow.PublicSites)')."
Assert-That ($knowRow.PublicSites -notmatch 'json-schema\.org') 'A schema host should not be reported as a public site.'
$ext = @($script:Findings | Where-Object { $_.Id -eq '8.6' -and $_.Title -like 'Flows calling external*' })[0]
$extHosts = if ($ext) { (@($ext.Evidence) | ForEach-Object { $_.ExternalHosts }) -join ',' } else { '' }
Assert-That ($extHosts -match 'azure-exfil\.attacker\.example' -and $extHosts -match 'teams\.attacker\.example' -and $extHosts -match 'api\.partner\.example') "Look-alike hosts should count as external (found '$extHosts')."
Assert-That ($extHosts -notmatch 'graph\.microsoft\.com|login\.windows\.net|microsoft\.us|azure-apim\.net|sharepoint\.us|microsoftonline\.us') "Microsoft hosts, including US government cloud hosts, should not count as external (found '$extHosts')."
Set-Item -Path Function:\Invoke-Api -Value $realInvokeApi

# ---- 6. maker-written YAML cannot stall the scan
$limit = [TimeSpan]::FromSeconds(10)
$floods = @{
    'blank lines'       = ("`n" * 60000)
    'spaced blank lines' = ((' ' * 3 + "`n") * 30000)
    'carriage returns'  = ("`r`n" * 30000)
    'no-break spaces'   = (([string][char]0xA0 + "`n") * 30000)
    'tabs'              = (("`t" * 5 + "`n") * 20000)
    'key then blanks'   = ('password:' + ("`n" * 60000))
    'dashes'            = ('- ' * 60000)
}
foreach ($name in $floods.Keys) {
    foreach ($spec in @(@{ N = 'SecretYaml'; P = $SecretYaml }, @{ N = 'YamlUrlLine'; P = $YamlUrlLine }, @{ N = 'SecretJson'; P = $SecretJson })) {
        $rx = New-Object System.Text.RegularExpressions.Regex($spec.P, [System.Text.RegularExpressions.RegexOptions]::None, $limit)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $timedOut = $false
        try { [void]$rx.IsMatch($floods[$name]) } catch [System.Text.RegularExpressions.RegexMatchTimeoutException] { $timedOut = $true }
        $sw.Stop()
        Assert-That (-not $timedOut -and $sw.Elapsed.TotalSeconds -lt 3) "$($spec.N) on a flood of $name took $([int]$sw.Elapsed.TotalSeconds) s (timed out: $timedOut). It should finish in under 3 s."
    }
}
Assert-That (("api_key: abcdefghijklmnop1234`n" -match $SecretYaml) -and ("  - password: 'Abcdefghijklmnop12'" -match $SecretYaml) -and ('"client_secret":"abcdefghijklmnop12"' -match $SecretJson)) 'The secret patterns should still find real secrets.'
Assert-That (("key: =Topic.Value`npassword: Topic.Secret0123456789" -notmatch $SecretYaml)) 'The secret patterns should still skip variable references.'
Assert-That (("   url: https://a.example/x`n" -match $YamlUrlLine) -and $Matches[1] -eq 'https://a.example/x') 'The URL pattern should still read an indented url line.'

# ---- 3 and 7. CSV neutralization and file names
foreach ($f in $formula) { Assert-That ((ConvertTo-SafeCsvCell $f) -eq ("'" + $f)) "A cell that starts with '$($f.Substring(0, [Math]::Min(6, $f.Length)).Replace("`t", '\t').Replace("`r", '\r'))' should get an apostrophe prefix." }
Assert-That ((ConvertTo-SafeCsvCell 'Contoso') -eq 'Contoso' -and (ConvertTo-SafeCsvCell 42) -eq 42) 'Ordinary text and numbers should be written as they are.'

function Get-AgentRow {
    param([string]$Name, [string]$Id, [string]$Owner)
    [pscustomobject]@{ Agent = $Name; Id = $Id; Environment = $payload; EnvironmentId = 'e1'; Owner = $Owner; CreatedIn = ''; Harness = ''; Orchestration = ''; Auth = 'None'; Channels = $payload; LastPublished = '2026-01-01'; Created = ''; ViewerUsers = 0; ViewerGroups = 0; EntireTenant = $true; EditorUsers = 0; EditorGroups = 0; WebSearch = $false; Quarantined = $false; IsManagedSolution = $null; Ops = @() }
}

function Initialize-HostileState {
    param([string]$Variant = 'A')
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:OwnerLookupFailed = $false
    $script:Usage.Clear(); $script:Kpi.Clear()
    $st = if ($Variant -eq 'A') { 'Pass' } else { 'Fail' }
    $ownerId = '11111111-1111-1111-1111-111111111111'
    $script:OwnerNames[$ownerId] = $payload
    $script:OwnerUpns[$ownerId] = 'maker@contoso.example'
    $rows = @(
        [pscustomobject]@{ Agent = $payload; Environment = $payload; Auth = $formula[0]; Owner = $ownerId; Note = $formula[1]; Plus = $formula[2]; Minus = $formula[3]; Tab = $formula[4]; Cr = $formula[5]; Js = $evil.JsHref }
        [pscustomobject]@{ Agent = $formula[0]; Environment = $formula[1]; Auth = $formula[2]; Owner = $formula[3]; Note = $evil.Close; Plus = $evil.Quote; Minus = $evil.DQuote; Tab = $evil.Comment; Cr = $evil.Style; Js = $evil.Svg })
    Add-Finding -Id '2.4' -Title "Environment creation $payload" -Status $st -Severity Critical -Value $payload -Detail $payload -Recommendation $payload -Source $payload -Evidence $rows
    Add-Finding -Id '9.4' -Title 'Agents with no authentication' -Status Warning -Severity High -Value 'Hostile names' -Recommendation 'Require sign-in.' -Evidence $rows
    Add-Finding -Id '5.1' -Title $formula[0] -Status Unavailable -Severity High -Detail $payload
    Add-Finding -Id '3.2' -Title 'Environment inventory' -Status Info -Value $payload
    foreach ($t in 1, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 18) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
    $script:AgentView = @((Get-AgentRow $payload 'a1' $ownerId), (Get-AgentRow $formula[0] 'a2' $formula[3]), (Get-AgentRow 'script-src' 'a3' $ownerId))
    $script:EnvMap = @{ 'e1' = [pscustomobject]@{ Id = 'e1'; Name = $payload; Type = 'Production'; CreatedById = $ownerId; CreatedAt = '2025-01-01'; Url = ''; DataverseId = ''; SecurityGroupId = ''; GroupId = ''; Group = $payload; IsManaged = $false; Apps = 3; Flows = 5; Agents = 1; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates' } }
    Add-UsageList -Key 'TopAgents' -Title $payload -Note $payload -Rows @([pscustomobject]@{ Agent = $payload; Environment = $formula[0]; Owner = $payload; CreditsConsumed = 120 }) -Metric 'CreditsConsumed' -Group 'top'
    Add-UsageList -Key 'UnusedApps' -Title 'Apps nobody opened' -Note $payload -Rows @([pscustomobject]@{ Name = $payload; Environment = $formula[1]; Owner = $formula[2]; LastAccessed = '2025-01-01'; Users30d = 0 }) -Metric 'Users30d' -Group 'unused'
    Add-Limitation $payload $payload
    Add-ApiLog $payload 'GET' "https://api.powerplatform.com/x/$($evil.Script)?token=SECRETQUERY" 500 $false 1 0 $payload
    $script:Kpi[$payload] = $payload
    $script:ExceptionsLoaded = $true
    $script:ExceptionRows = @([pscustomobject]@{ Row = 1; Id = '2.4'; Title = $payload; State = 'Active'; Applied = 0; Findings = ''; Was = ''; Severity = ''; Reason = $payload; Owner = $payload; ApprovedBy = $payload; Approved = $null; Reviewed = $null; Expires = $null; DaysToExpiry = 10; Notes = @($payload) })
}

function Get-TagList { param([string]$Html) @([regex]::Matches($Html, '<[A-Za-z][^>]*>') | ForEach-Object { $_.Value }) }

# The report links to the third-party navigator only at fixed addresses, in a new tab, in a sentence that says what the site is.
function Test-NavigatorLink {
    param([string]$Name, [string]$Html, [string[]]$Pages = @('Home', 'Who'))
    $base = [string]$script:NavigatorUrl
    $allowed = @($script:NavigatorPage.Values | ForEach-Object { $base + $_ })
    foreach ($u in $allowed) {
        $uri = [Uri]$u
        Assert-That ($uri.Scheme -eq 'https' -and ($script:OfficeLinkHost -contains $uri.Host) -and -not $uri.UserInfo -and -not $uri.Query -and $uri.IsDefaultPort) "$Name`: the navigator address $u should be a plain https address on an allowed host with no query string."
    }
    $anchors = @([regex]::Matches($Html, "(?s)<a href='(https://akadrno\.github\.io[^']*)'([^>]*)>"))
    Assert-That ($anchors.Count -gt 0) "$Name`: the report should link to the navigator."
    foreach ($a in $anchors) {
        Assert-That ($allowed -contains $a.Groups[1].Value) "$Name`: a link to the navigator goes to $($a.Groups[1].Value), which is not one of its fixed addresses."
        Assert-That ($a.Groups[2].Value.Contains("target='_blank'") -and $a.Groups[2].Value.Contains("rel='noopener noreferrer'")) "$Name`: the link to $($a.Groups[1].Value) should open in a new tab with rel noopener noreferrer."
    }
    foreach ($page in $Pages) {
        $url = [regex]::Escape($base + $script:NavigatorPage[$page])
        Assert-That ($Html -match "(?s)<p class='small'>[^<]*<a href='$url'[^>]*>.*?</a>[^<]*It is an independent third-party web tool by GitHub user akadrno, not part of this script and not a Microsoft product; nothing in this report is fetched from it\.</p>") "$Name`: the note that links to the navigator page '$page' should say that it is an independent third-party tool, not part of the script and not from Microsoft."
    }
}

# The README and the documents name the navigator at the same fixed addresses, so one address change in the script is the only one to make.
function Test-NavigatorDocLink {
    $repo = Split-Path -Parent $toolsDir
    $allowed = @($script:NavigatorPage.Values | ForEach-Object { [string]$script:NavigatorUrl + $_ })
    $files = @(Get-Item -LiteralPath (Join-Path $repo 'README.md'), (Join-Path $repo 'CHANGELOG.md')) + @(Get-ChildItem -LiteralPath (Join-Path $repo 'docs') -Filter '*.md' -File -Recurse)
    $found = 0
    foreach ($f in $files) {
        foreach ($m in [regex]::Matches([System.IO.File]::ReadAllText($f.FullName), "https://akadrno\.github\.io[^\s)>'""``\]]*")) {
            $found++
            Assert-That ($allowed -contains $m.Value) "$($f.Name) links to the navigator at $($m.Value), which is not one of the fixed addresses the script defines."
        }
    }
    Assert-That ($found -ge 5) "The README and the documents should link to the navigator (found $found links)."
}

# Every cell of a CSV text (RFC 4180 quoting). The Jira file repeats the Labels header, which ConvertFrom-Csv refuses, so the cells are read by hand.
function Read-CsvCell {
    param([string]$Text)
    $cells = New-Object System.Collections.Generic.List[string]
    $sb = New-Object System.Text.StringBuilder
    $inQuote = $false
    $atStart = $true
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $ch = $Text[$i]
        if ($inQuote) {
            if ($ch -eq '"') { if ($i + 1 -lt $Text.Length -and $Text[$i + 1] -eq '"') { [void]$sb.Append('"'); $i++ } else { $inQuote = $false } }
            else { [void]$sb.Append($ch) }
        }
        elseif ($ch -eq '"' -and $atStart) { $inQuote = $true; $atStart = $false }
        elseif ($ch -eq ',') { $cells.Add($sb.ToString()); [void]$sb.Clear(); $atStart = $true }
        elseif ($ch -eq "`n" -or $ch -eq "`r") { if ($ch -eq "`r" -and $i + 1 -lt $Text.Length -and $Text[$i + 1] -eq "`n") { $i++ }; $cells.Add($sb.ToString()); [void]$sb.Clear(); $atStart = $true }
        else { [void]$sb.Append($ch); $atStart = $false }
    }
    if ($sb.Length -gt 0) { $cells.Add($sb.ToString()) }
    return $cells.ToArray()
}

function Test-HostileOutput {
    param([string]$Name, [string]$Dir)
    $htmlFiles = @(Get-ChildItem -LiteralPath $Dir -Filter '*.html')
    Assert-That ($htmlFiles.Name -contains 'report.html' -and $htmlFiles.Name -contains 'executive-overview.html') "$Name`: report.html and executive-overview.html should be written."
    foreach ($f in $htmlFiles) {
        $text = [System.IO.File]::ReadAllText($f.FullName)
        $tag = "$Name $($f.Name)"
        foreach ($k in $evil.Keys) {
            # A javascript: address is harmless as plain text; it only matters in a link, which the tag checks below cover.
            if ($k -eq 'JsHref') { continue }
            Assert-That (-not $text.Contains($evil[$k])) "$tag`: the raw $k payload should not appear in the HTML."
        }
        Assert-That ($text -notmatch '(?i)<script[^>]*>\s*window\.__pwn' -and $text -notmatch '(?i)<img\s' -and $text -notmatch '(?i)<svg/') "$tag`: no hostile element should be created."
        $tags = Get-TagList $text
        Assert-That (@($tags | Where-Object { $_ -match '(?i)\son[a-z]+\s*=' }).Count -eq 0) "$tag`: no tag should carry an event handler attribute."
        Assert-That (@($tags | Where-Object { $_ -match "(?i)(href|src|action|formaction|xlink:href)\s*=\s*['""]?\s*(javascript|data|vbscript):" }).Count -eq 0) "$tag`: no link or source should use javascript:, data: or vbscript:."
        $inline = @([regex]::Matches($text, '(?is)<script\b[^>]*>(.*?)</script>'))
        $expected = if ($f.Name -eq 'report.html') { 2 } else { 1 }
        Assert-That ($inline.Count -eq $expected) "$tag`: expected $expected inline script(s) and found $($inline.Count)."
        Assert-That ($text -notmatch '(?i)<script[^>]*\ssrc\s*=' -and $text -notmatch '(?i)<(iframe|object|embed|link|form|base)\b') "$tag`: no external script, frame, object, link, form or base element should exist."
        # The Content-Security-Policy lists exactly the hashes of the inline scripts, so a script that is not the report's own cannot run.
        $csp = [regex]::Match($text, '<meta http-equiv="Content-Security-Policy" content="([^"]*)">')
        Assert-That $csp.Success "$tag`: the page should carry a Content-Security-Policy meta tag."
        if ($csp.Success) {
            $policy = $csp.Groups[1].Value
            Assert-That ($policy.Contains("default-src 'none'") -and $policy.Contains("base-uri 'none'") -and $policy.Contains("form-action 'none'") -and $policy -notmatch 'unsafe-eval|script-src[^;]*unsafe-inline|http:|https:|\*') "$tag`: the policy should block everything it does not need (found: $policy)."
            $sha = [System.Security.Cryptography.SHA256]::Create()
            foreach ($s in $inline) {
                $norm = $s.Groups[1].Value.Replace("`r`n", "`n").Replace("`r", "`n")
                $h = "'sha256-" + [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($norm))) + "'"
                Assert-That $policy.Contains($h) "$tag`: the policy should hold the hash of every inline script ($h)."
            }
            Assert-That (([regex]::Matches($policy, "'sha256-")).Count -eq $inline.Count -or $f.Name -ne 'report.html') "$tag`: the policy should not allow more scripts than the page has."
            $sha.Dispose()
        }
        $head = $text.Substring(0, [Math]::Min(2000, $text.Length))
        Assert-That ($head.IndexOf('Content-Security-Policy') -ge 0 -and $head.IndexOf('Content-Security-Policy') -lt $head.IndexOf('<style>')) "$tag`: the policy should come before the styles and scripts."
        if ($f.Name -eq 'report.html' -and $Name -notmatch 'redact') {
            Assert-That ($text.Contains('&lt;script&gt;window.__pwn=1&lt;/script&gt;')) "$tag`: the hostile text should be shown, encoded."
            Assert-That ($text.Contains('&#39; onmouseover=&#39;')) "$tag`: single quotes should be encoded."
        }
    }
    # Every CSV: no cell may start a formula.
    $csvs = @(Get-ChildItem -LiteralPath $Dir -Filter '*.csv' -Recurse)
    Assert-That ($csvs.Count -gt 5) "$Name`: the run should have written CSV files (found $($csvs.Count))."
    $dangerous = 0
    $prefixed = 0
    foreach ($c in $csvs) {
        $raw = [System.IO.File]::ReadAllText($c.FullName)
        foreach ($v in @(Read-CsvCell $raw)) {
            if ($v -match '^[=+\-@\t\r]' -and $v -notmatch '^-?\d+(\.\d+)?$') { $dangerous++; $script:failures.Add("$Name`: $($c.Name) has a cell that starts a formula: $($v.Substring(0, [Math]::Min(20, $v.Length)))") }
            if ($v.StartsWith("'=") -or $v.StartsWith("'@") -or $v.StartsWith("'+") -or $v.StartsWith("'-")) { $prefixed++ }
        }
    }
    $script:checks++
    Assert-That ($prefixed -gt 0) "$Name`: some formula-like cells should have been written with the apostrophe prefix."
    # File names come from the finding key, ID and a sanitized slug.
    $bad = @(Get-ChildItem -LiteralPath $Dir -Recurse -File | Where-Object { $_.Name -notmatch '^[A-Za-z0-9._-]+$' })
    Assert-That ($bad.Count -eq 0) "$Name`: every file name should hold only letters, digits, dot, dash and underscore (found: $(($bad.Name) -join ', '))."
    $evi = @(Get-ChildItem -LiteralPath (Join-Path $Dir 'evidence') -File | Where-Object { $_.Name -notmatch '^F\d{3}-\d+\.\d+-[A-Za-z0-9-]{0,50}\.csv$' })
    Assert-That ($evi.Count -eq 0) "$Name`: evidence file names should be Fnnn-ID-slug.csv (found: $(($evi.Name) -join ', '))."
}

$root = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-security-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
try {
    $CustomerName = $payload
    $PreparedBy = $payload
    $BaselinePath = ''
    $ExceptionsPath = 'exceptions.csv'
    Initialize-HostileState -Variant A
    $first = Join-Path $root 'run-1'
    [void](Write-Report -Dir $first -Started (Get-Date).AddDays(-1))
    Initialize-HostileState -Variant B
    $BaselinePath = $first
    $full = Join-Path $root 'run-2'
    [void](Write-Report -Dir $full -Started (Get-Date))
    $BaselinePath = ''
    Assert-That (Test-Path (Join-Path $full 'drift-report.html')) 'The second run should write the drift report, so its hostile data is tested too.'
    Test-HostileOutput -Name 'normal run' -Dir $full
    $html = [System.IO.File]::ReadAllText((Join-Path $full 'report.html'))
    Assert-That ($html -match "id='changes'") 'The report should include the Since the last run page, so its hostile data is tested too.'
    $drift = [System.IO.File]::ReadAllText((Join-Path $full 'drift-report.html'))
    Assert-That ($drift.Contains('&lt;script&gt;')) 'The drift report should show the hostile control names, encoded.'
    Test-NavigatorLink -Name 'normal run' -Html $html
    Test-NavigatorDocLink
    # The Manual checks page points to the RACI builder next to the governance charter and RACI item, and only there.
    $manualRow = { param($id, $topic, $feature) [pscustomobject]@{ Id = $id; Topic = $topic; Feature = $feature; Check = $payload; Verify = $payload; Target = $payload; Priority = 'High'; Coverage = 'Manual' } }
    $withRaci = Get-HtmlManual ([pscustomobject]@{ Coverage = @(1); Manual = @((& $manualRow '1.1' 1 'Governance charter and RACI'), (& $manualRow '2.9' 2 'Tenant setting')) })
    Test-NavigatorLink -Name 'manual page' -Html $withRaci -Pages 'Raci'
    Assert-That (([regex]::Matches($withRaci, 'akadrno\.github\.io')).Count -eq 1) 'The Manual checks page should link to the navigator once, for the governance charter and RACI item only.'
    $withoutRaci = Get-HtmlManual ([pscustomobject]@{ Coverage = @(1); Manual = @(& $manualRow '2.9' 2 'Tenant setting') })
    Assert-That (-not $withoutRaci.Contains('akadrno.github.io')) 'The Manual checks page should not link to the navigator when no item is about a RACI.'

    # The report script still has valid syntax and the page still works.
    $node = Get-Command node -ErrorAction SilentlyContinue
    if ($node) {
        $scripts = @([regex]::Matches($html, '(?s)<script>(.*?)</script>') | ForEach-Object { $_.Groups[1].Value })
        $jsFile = Join-Path $root 'report.js'
        [System.IO.File]::WriteAllText($jsFile, $scripts[$scripts.Count - 1], (New-Object System.Text.UTF8Encoding($false)))
        $out = & $node.Source --check $jsFile 2>&1
        Assert-That ($LASTEXITCODE -eq 0) "The report script should be valid JavaScript: $out"
    }
    else { Write-Warning 'Node.js was not found, so the JavaScript syntax check was skipped.' }

    # A redacted run: names are replaced, and what is left is still encoded and still under the policy.
    Initialize-HostileState -Variant A
    $script:Redaction.Active = $true
    try {
        $red = Join-Path $root 'run-redacted'
        [void](Write-Report -Dir $red -Started (Get-Date))
    }
    finally { $script:Redaction.Active = $false }
    Test-HostileOutput -Name 'redacted run' -Dir $red
    $redText = [System.IO.File]::ReadAllText((Join-Path $red 'report.html'))
    Assert-That ($redText.Contains('Content-Security-Policy')) 'The redacted report should carry the policy, added after redaction.'
    Test-NavigatorLink -Name 'redacted run' -Html $redText
    # An agent named like a word of the policy (script-src) must not make the post-write redaction check complain about the policy itself.
    $redCheck = Test-RedactionOutput -Dir $red
    Assert-That (@($redCheck.Survivors | Where-Object { $_.File -like '*.html' }).Count -eq 0) "The post-write redaction check should not report the policy as a survivor (survivors: $((@($redCheck.Survivors | ForEach-Object { $_.File })) -join ', '))."

    # An ExternalHosts column is a name column for redaction.
    Assert-That (@($script:RedactionColumns | Where-Object { $_.Name -eq 'ExternalHosts' }).Count -eq 1) '-Redact should treat the ExternalHosts evidence column as host names.'

    # A guest sign-in name (name_domain#EXT#@tenant) is one email address for the catch-all pattern: the # must not leave the name and the domain of the guest in the text.
    $guestUpn = 'alex_fabrikam.com#EXT#@contoso.onmicrosoft.com'
    $guestHit = [regex]::Match("left the role: $guestUpn today", $script:RedactionPattern, 'IgnoreCase')
    Assert-That ($guestHit.Success -and $guestHit.Value -eq $guestUpn) "The catch-all redaction pattern should match a whole guest sign-in name, but it matched '$($guestHit.Value)'."

    # The API log never holds a query string, and a token is never written anywhere.
    $apiLog = [System.IO.File]::ReadAllText((Join-Path $full 'api-log.csv'))
    Assert-That (-not $apiLog.Contains('SECRETQUERY')) 'The API log should not hold query strings.'
    $allText = (Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object { $_.Extension -in '.csv', '.json', '.html' } | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n"
    Assert-That (-not $allText.Contains('fake-token') -and $allText -notmatch 'Bearer ') 'No file should hold an access token or an Authorization header.'
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force } }

"Ran $checks checks."
if ($failures.Count) {
    $failures | ForEach-Object { Write-Warning $_ }
    exit 1
}
'The security checks passed.'
