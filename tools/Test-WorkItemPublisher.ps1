<#
.SYNOPSIS
    Checks the work item publisher (companions\Publish-PPCSWorkItems.ps1) against mock Azure DevOps and Jira servers on the loopback address.
.DESCRIPTION
    The publisher creates, updates, closes and reopens work items in a tracker, so this test runs the real script, with its real parameter binding, HTTP code and JSON, against
    small mock servers that listen on 127.0.0.1 (nothing leaves the machine, no tenant, no tracker and no credential is used). The mocks keep state, so a rerun really finds what
    the first run created: Azure DevOps (WIQL query, batch read, work item type states, JSON Patch create and update) and Jira Cloud (REST API v3, search/jql with page tokens,
    transitions, Atlassian Document Format) and Jira Data Center (REST API v2, wiki markup, a bearer token). It checks:
      - create, a rerun that makes no write call, update on a change of severity or text (what a person added is kept), close when a finding passes, is accepted, is rolled up or
        is gone from a complete run, reopen when a finding comes back (no second item), and what is left alone (Not verified, a partial run, an item a person removed);
      - an item that does not carry the ppcs tags (or carries another tenant's key) is never read as ours, never changed, and nothing is ever deleted;
      - a dry run (the default) makes no write call, -MaxChanges stops before the first write, -WhatIf writes nothing;
      - HTTP 429 is retried after Retry-After, and so is 503 for a read or an update (never for a create, which could then be made twice), a Retry-After on a good answer slows
        the next request, a redirect is not followed and the Authorization header never reaches another host, a request that is not answered ends at the time limit, https is
        enforced for a real run;
      - the secret never appears in the output, the error text, the verbose text or the result file, also when the server echoes it back (in any case, as a host name);
      - hostile finding text (HTML, Atlassian Document Format and wiki markup, control and bidirectional characters, a very long text) is neutralized in all three formats;
      - a run folder made with -Redact (-Apply needs -TenantKey), a malformed, empty or odd findings.json, and missing credentials give a clear message;
      - the cases that could close, change or duplicate the wrong item: a run that is not complete, a check that could not be verified, a Pass and a Not verified row for one key,
        repeated IDs, roll-up groups, an item with two keys, a read that lost an item, a conflict on update, a Resolved item, the tags and labels of a person or another tenant;
      - a -ResultPath that would overwrite another file, a -WhatIf that would write one;
      - the items are the same ones the CSV hand-off lists, in the same order (the sample report is the oracle).
    The last part writes broken copies of the script (deliberate breakages, for example a followed redirect, no tool tag or label check, no tenant check, no HTML encoding, no secret
    scrub, a dry run that writes, no -MaxChanges stop, a rerun that rewrites, closing items in a partial run or an incomplete one, a create that is repeated after HTTP 503) and
    expects this test to notice each of them, so no check passes by accident. The script itself takes a http address for the loopback host only through a variable that a test
    sets in its own session (see docs\trackers.md).
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.PARAMETER ScriptPath
    The script to test. Default: companions\Publish-PPCSWorkItems.ps1.
.EXAMPLE
    .\tools\Test-WorkItemPublisher.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$repo = Split-Path -Parent $toolsDir
if (-not $ScriptPath) { $ScriptPath = Join-Path $repo 'companions\Publish-PPCSWorkItems.ps1' }
$ScriptPath = (Resolve-Path -LiteralPath $ScriptPath).Path
$pwshExe = (Get-Process -Id $PID).Path

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

$work = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-publisher-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null

# Made-up secrets: long and distinctive, so that a leak is easy to find.
$AdoPat = 'ADOPAT-7f3a91c2e5b84d60-DO-NOT-PRINT'
$AdoPatBase64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes(":$AdoPat"))
$JiraUser = 'alice@contoso.example'
$JiraToken = 'JIRATOKEN-91bd77a0c3e24f5a-DO-NOT-PRINT'
$JiraBasicBase64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("${JiraUser}:$JiraToken"))
$JiraPat = 'JIRAPAT-4c8e12d9a7f0436b-DO-NOT-PRINT'
$AdoToken = 'ADOTOKEN-5d90b3c7a1e84f26-DO-NOT-PRINT'
$AllSecret = @($AdoPat, $AdoPatBase64, $JiraToken, $JiraBasicBase64, $JiraPat, $AdoToken)
$TenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'
$TenantKeyOfRun = '5d2f7a1c'
$AllLog = New-Object System.Collections.ArrayList
$AllText = New-Object System.Collections.ArrayList
$ProbeNote = ''
$WrongPat = 'WRONGPAT-0123456789abcdef-DO-NOT-PRINT'

# ------------------------------------------------------------------ mock servers (state on the main thread, one connection at a time)
function Read-MockRequest {
    param([System.Net.Sockets.TcpClient]$Client)
    $stream = $Client.GetStream()
    $stream.ReadTimeout = 10000
    $latin = [System.Text.Encoding]::Latin1
    $data = New-Object 'System.Collections.Generic.List[byte]'
    $buffer = New-Object byte[] 16384
    $headEnd = -1
    $text = ''
    while ($headEnd -lt 0) {
        $n = $stream.Read($buffer, 0, $buffer.Length)
        if ($n -le 0) { return $null }
        for ($i = 0; $i -lt $n; $i++) { $data.Add($buffer[$i]) }
        $text = $latin.GetString($data.ToArray())
        $headEnd = $text.IndexOf("`r`n`r`n")
    }
    $lines = @($text.Substring(0, $headEnd) -split "`r`n")
    $first = $lines[0] -split ' '
    $headers = @{}
    foreach ($l in @($lines | Select-Object -Skip 1)) {
        $c = $l.IndexOf(':')
        if ($c -gt 0) { $headers[$l.Substring(0, $c).Trim().ToLowerInvariant()] = $l.Substring($c + 1).Trim() }
    }
    $length = 0
    if ($headers.ContainsKey('content-length')) { $length = [int]$headers['content-length'] }
    $bodyStart = $headEnd + 4
    while (($data.Count - $bodyStart) -lt $length) {
        $n = $stream.Read($buffer, 0, $buffer.Length)
        if ($n -le 0) { break }
        for ($i = 0; $i -lt $n; $i++) { $data.Add($buffer[$i]) }
    }
    $bytes = $data.GetRange($bodyStart, [Math]::Min($length, $data.Count - $bodyStart)).ToArray()
    $target = $first[1]
    $q = $target.IndexOf('?')
    $path = if ($q -ge 0) { $target.Substring(0, $q) } else { $target }
    $query = if ($q -ge 0) { $target.Substring($q + 1) } else { '' }
    return [pscustomobject]@{ Method = $first[0]; Path = [uri]::UnescapeDataString($path); Query = $query; Header = $headers; Body = [System.Text.Encoding]::UTF8.GetString($bytes) }
}

function Write-MockResponse {
    param([System.Net.Sockets.TcpClient]$Client, [hashtable]$Response)
    $status = [int]$Response.Status
    $names = @{ 200 = 'OK'; 201 = 'Created'; 203 = 'Non-Authoritative Information'; 204 = 'No Content'; 302 = 'Found'; 400 = 'Bad Request'; 401 = 'Unauthorized'; 403 = 'Forbidden'; 404 = 'Not Found'; 405 = 'Method Not Allowed'; 409 = 'Conflict'; 415 = 'Unsupported Media Type'; 429 = 'Too Many Requests'; 500 = 'Internal Server Error'; 503 = 'Service Unavailable' }
    $body = if ($Response.ContainsKey('Body')) { [string]$Response.Body } else { '' }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($body)
    $head = "HTTP/1.1 $status $($names[$status])`r`n"
    foreach ($h in @($Response.Header)) { if ($h) { $head += "$h`r`n" } }
    $type = if ($Response.ContainsKey('ContentType')) { $Response.ContentType } else { 'application/json; charset=utf-8' }
    if ($status -ne 204) { $head += "Content-Type: $type`r`n" }
    $head += "Content-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n"
    $out = [System.Text.Encoding]::ASCII.GetBytes($head)
    $stream = $Client.GetStream()
    $stream.Write($out, 0, $out.Length)
    if ($bytes.Length -gt 0) { $stream.Write($bytes, 0, $bytes.Length) }
    $stream.Flush()
}

function Open-MockServer {
    param([string]$Kind, [hashtable]$Setting = @{})
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $defaults = @{ Org = 'contoso'; Project = 'Governance'; Process = 'Agile'; Edition = 'Cloud'; Context = ''; PageSize = 100; ContainsMode = 'Tag'; AuthFailure = 'Json' }
    foreach ($k in $Setting.Keys) { $defaults[$k] = $Setting[$k] }
    return [pscustomobject]@{
        Kind = $Kind; Listener = $listener; Port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port; Log = (New-Object System.Collections.ArrayList)
        Inject = (New-Object System.Collections.ArrayList); Error = (New-Object System.Collections.ArrayList); Held = (New-Object System.Collections.ArrayList)
        Item = [ordered]@{}; NextId = 100; Setting = $defaults; Last = @{}
    }
}

function Close-MockServer {
    param($Server)
    foreach ($c in $Server.Held) { try { $c.Close() } catch { Write-Verbose 'A held connection was already closed.' } }
    $Server.Listener.Stop()
    foreach ($l in $Server.Log) { [void]$AllLog.Add($l) }
}

function Get-MockAdoState {
    param($Srv, [string]$Type = '')
    if ($Type -eq 'Bug') {
        return @(@{ name = 'New'; category = 'Proposed' }, @{ name = 'Active'; category = 'InProgress' }, @{ name = 'Resolved'; category = 'Resolved' }, @{ name = 'Closed'; category = 'Completed' }, @{ name = 'Removed'; category = 'Removed' })
    }
    if ($Srv.Setting.Process -eq 'Scrum') {
        return @(@{ name = 'To Do'; category = 'Proposed' }, @{ name = 'In Progress'; category = 'InProgress' }, @{ name = 'Done'; category = 'Completed' }, @{ name = 'Removed'; category = 'Removed' })
    }
    return @(@{ name = 'New'; category = 'Proposed' }, @{ name = 'Active'; category = 'InProgress' }, @{ name = 'Closed'; category = 'Completed' }, @{ name = 'Removed'; category = 'Removed' })
}

function Get-MockAdoItem {
    param($Srv, [int]$Id, [string[]]$Field = @())
    $item = $Srv.Item["$Id"]
    $f = [ordered]@{ 'System.Id' = $Id; 'System.Rev' = $item.rev }
    foreach ($k in $item.fields.Keys) { if ($Field.Count -eq 0 -or $Field -contains $k) { $f[$k] = $item.fields[$k] } }
    return [ordered]@{ id = $Id; rev = $item.rev; fields = $f; url = "http://127.0.0.1:$($Srv.Port)/$($Srv.Setting.Org)/_apis/wit/workItems/$Id" }
}

function Get-MockAdoResponse {
    param($Srv, $Req)
    $s = $Srv.Setting
    $m = [regex]::Match($Req.Path, '^/(?<org>[^/]+)/(?<proj>[^/]+)/_apis/wit/(?<tail>.+)$')
    if (-not $m.Success) { return @{ Status = 404; Body = '{"message":"no such route"}'; Kind = 'other' } }
    $auth = $Req.Header['authorization']
    $expected = ''
    if ($s.ContainsKey('Pat')) { $expected = 'Basic ' + [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes(":$($s.Pat)")) }
    elseif ($s.ContainsKey('Token')) { $expected = 'Bearer ' + $s.Token }
    if ($expected -and $auth -ne $expected) {
        if ($s.AuthFailure -eq 'Html') { return @{ Status = 203; ContentType = 'text/html'; Body = '<html><head><title>Sign In</title></head><body>Sign in to continue</body></html>'; Kind = 'other' } }
        return @{ Status = 401; Body = '{"message":"TF400813: The user is not authorized to access this resource."}'; Kind = 'other' }
    }
    if ($m.Groups['org'].Value -ne $s.Org -or $m.Groups['proj'].Value -ne $s.Project) {
        return @{ Status = 404; Body = '{"message":"TF200016: The following project does not exist: ' + $m.Groups['proj'].Value + '."}'; Kind = 'other' }
    }
    $key = "$($Req.Method) $($m.Groups['tail'].Value)"
    if ($key -eq 'POST wiql') {
        $q = [string]($Req.Body | ConvertFrom-Json).query
        $Srv.Last.Wiql = $q
        $tag = ''
        $tm = [regex]::Match($q, "CONTAINS '([^']+)'")
        if ($tm.Success) { $tag = $tm.Groups[1].Value }
        $hits = New-Object System.Collections.ArrayList
        foreach ($id in $Srv.Item.Keys) {
            $tags = @(([string]$Srv.Item[$id].fields['System.Tags'] -split ';') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            $hit = if ($s.ContainsMode -eq 'Substring') { @($tags | Where-Object { $_ -like "*$tag*" }).Count -gt 0 } else { $tags -contains $tag }
            if ($hit) { [void]$hits.Add([ordered]@{ id = [int]$id; url = "http://127.0.0.1:$($Srv.Port)/x/$id" }) }
        }
        return @{ Status = 200; Body = (ConvertTo-Json -InputObject ([ordered]@{ queryType = 'flat'; workItems = $hits.ToArray() }) -Depth 5 -Compress); Kind = 'read' }
    }
    if ($key -eq 'POST workitemsbatch') {
        $b = $Req.Body | ConvertFrom-Json
        $Srv.Last.BatchSize = @($b.ids).Count
        $out = foreach ($id in @($b.ids)) { if ($Srv.Item.Contains("$id")) { Get-MockAdoItem $Srv ([int]$id) @($b.fields) } }
        return @{ Status = 200; Body = (ConvertTo-Json -InputObject ([ordered]@{ count = @($out).Count; value = @($out) }) -Depth 8 -Compress); Kind = 'read' }
    }
    if ($key -match '^GET workitemtypes/(?<t>[^/]+)/states$') {
        $type = [uri]::UnescapeDataString($Matches.t)
        if ($type -notin 'Task', 'Issue', 'Bug') { return @{ Status = 404; Body = '{"message":"VS402323: The work item type ' + $type + ' does not exist."}'; Kind = 'other' } }
        $list = @(Get-MockAdoState $Srv $type)
        return @{ Status = 200; Body = (ConvertTo-Json -InputObject ([ordered]@{ count = $list.Count; value = $list }) -Depth 5 -Compress); Kind = 'read' }
    }
    if ($key -match '^POST workitems/\$(?<t>.+)$') {
        $type = [uri]::UnescapeDataString($Matches.t)
        if ($type -notin 'Task', 'Issue', 'Bug') { return @{ Status = 404; Body = '{"message":"VS402323: The work item type ' + $type + ' does not exist."}'; Kind = 'other' } }
        if ($s.EchoAuth) {
            $raw = ''
            if ($auth -like 'Basic *') { $raw = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($auth.Substring(6))).TrimStart(':') }
            elseif ($auth -like 'Bearer *') { $raw = $auth.Substring(7) }
            return @{ Status = 400; Body = (ConvertTo-Json -InputObject ([ordered]@{ message = "TF401320: Rule Error. The request headers were Authorization: $auth. The token was $raw." })); Kind = 'write' }
        }
        if ($Req.Header['content-type'] -notlike 'application/json-patch+json*') { return @{ Status = 415; Body = '{"message":"The content type must be application/json-patch+json."}'; Kind = 'write' } }
        $ops = @($Req.Body | ConvertFrom-Json)
        $initial = @(Get-MockAdoState $Srv)[0].name
        $f = [ordered]@{ 'System.WorkItemType' = $type; 'System.TeamProject' = $s.Project; 'System.State' = $initial }
        foreach ($op in $ops) {
            $fm = [regex]::Match([string]$op.path, '^/fields/(.+)$')
            if ($fm.Success) { $f[$fm.Groups[1].Value] = $op.value }
        }
        $id = $Srv.NextId
        $Srv.NextId++
        $Srv.Item["$id"] = @{ id = $id; rev = 1; fields = $f; history = (New-Object System.Collections.ArrayList) }
        return @{ Status = 200; Body = (ConvertTo-Json -InputObject (Get-MockAdoItem $Srv $id) -Depth 8 -Compress); Kind = 'write' }
    }
    if ($key -match '^PATCH workitems/(?<id>\d+)$') {
        $id = [int]$Matches.id
        if (-not $Srv.Item.Contains("$id")) { return @{ Status = 404; Body = '{"message":"TF401232: Work item ' + $id + ' does not exist."}'; Kind = 'write' } }
        $item = $Srv.Item["$id"]
        $patch = @($Req.Body | ConvertFrom-Json)
        $Srv.Last.Patch = $patch
        foreach ($op in $patch) {
            if ($op.op -eq 'test' -and $op.path -eq '/rev' -and [int]$op.value -ne [int]$item.rev) {
                return @{ Status = 409; Body = '{"message":"TF401352: The work item was changed by someone else since it was read (revision ' + $item.rev + ', not ' + $op.value + ')."}'; Kind = 'write' }
            }
        }
        $changed = New-Object System.Collections.ArrayList
        foreach ($op in $patch) {
            $fm = [regex]::Match([string]$op.path, '^/fields/(.+)$')
            if (-not $fm.Success) { continue }
            $name = $fm.Groups[1].Value
            [void]$changed.Add($name)
            if ($name -eq 'System.History') { [void]$item.history.Add([string]$op.value) } else { $item.fields[$name] = $op.value }
        }
        $item.rev++
        $Srv.Last.Changed = $changed.ToArray()
        return @{ Status = 200; Body = (ConvertTo-Json -InputObject (Get-MockAdoItem $Srv $id) -Depth 8 -Compress); Kind = 'write' }
    }
    return @{ Status = 405; Body = '{"message":"method or route not supported by the mock"}'; Kind = 'other' }
}

function Get-MockJiraIssue {
    param($Srv, [string]$Key, [string[]]$Field = @())
    $i = $Srv.Item[$Key]
    $f = [ordered]@{}
    foreach ($n in 'summary', 'labels', 'description', 'priority', 'assignee') { if (($Field.Count -eq 0 -or $Field -contains $n) -and $i.fields.Contains($n)) { $f[$n] = $i.fields[$n] } }
    if ($Field.Count -eq 0 -or $Field -contains 'status') { $f['status'] = [ordered]@{ name = $i.status; statusCategory = [ordered]@{ key = $i.category; name = $i.category } } }
    return [ordered]@{ id = $i.id; key = $Key; self = "http://127.0.0.1:$($Srv.Port)/rest/api/issue/$($i.id)"; fields = $f }
}

function Get-MockJiraResponse {
    param($Srv, $Req)
    $s = $Srv.Setting
    $cloud = ($s.Edition -eq 'Cloud')
    $prefix = $s.Context + $(if ($cloud) { '/rest/api/3' } else { '/rest/api/2' })
    $auth = $Req.Header['authorization']
    $expected = if ($cloud) { 'Basic ' + [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("$($s.User):$($s.Token)")) } else { 'Bearer ' + $s.Pat }
    if ($auth -ne $expected) { return @{ Status = 401; Body = '{"errorMessages":["You are not authenticated. Authentication required to perform this operation."],"errors":{}}'; Kind = 'other' } }
    if (-not $Req.Path.StartsWith($prefix)) { return @{ Status = 404; Body = '{"errorMessages":["no such route"],"errors":{}}'; Kind = 'other' } }
    $tail = $Req.Path.Substring($prefix.Length)
    $key = "$($Req.Method) $tail"
    if (($cloud -and $key -eq 'POST /search/jql') -or (-not $cloud -and $key -eq 'POST /search')) {
        $b = $Req.Body | ConvertFrom-Json
        $Srv.Last.Search = $b
        if ($cloud -and $b.PSObject.Properties['startAt']) { return @{ Status = 400; Body = '{"errorMessages":["startAt is not supported by search/jql"],"errors":{}}'; Kind = 'other' } }
        $project = [regex]::Match([string]$b.jql, 'project = "([^"]+)"').Groups[1].Value
        $label = [regex]::Match([string]$b.jql, 'labels = "([^"]+)"').Groups[1].Value
        $wantKey = [regex]::Match([string]$b.jql, '\bkey = "([^"]+)"').Groups[1].Value
        $hits = @($Srv.Item.Keys | Where-Object {
                $issue = $Srv.Item[$_]
                $labels = @($issue.fields['labels'])
                $same = if ($s.ContainsMode -eq 'Substring') { @($labels | Where-Object { $_ -like "*$label*" }).Count -gt 0 } else { $labels -contains $label }
                # a search that is behind: an issue is found only some seconds after it was created
                $seen = (-not $s.SearchLag) -or (-not $issue.ContainsKey('created')) -or (([DateTime]::UtcNow - $issue.created).TotalSeconds -ge [double]$s.SearchLag)
                $issue.project -eq $project -and $same -and $seen -and (-not $wantKey -or $_ -eq $wantKey)
            })
        $size = [Math]::Min([int]$b.maxResults, [int]$s.PageSize)
        $offset = 0
        if ($cloud -and $b.PSObject.Properties['nextPageToken'] -and $b.nextPageToken) { $offset = [int]([string]$b.nextPageToken -replace '^tok', '') }
        if (-not $cloud) { $offset = [int]$b.startAt }
        $page = @($hits | Select-Object -Skip $offset -First $size)
        $issues = @($page | ForEach-Object { Get-MockJiraIssue $Srv $_ @($b.fields) })
        if ($cloud) {
            $o = [ordered]@{ issues = $issues }
            if (($offset + $size) -lt $hits.Count) { $o['nextPageToken'] = "tok$($offset + $size)"; $o['isLast'] = $false } else { $o['isLast'] = $true }
        }
        else { $o = [ordered]@{ startAt = $offset; maxResults = $size; total = $hits.Count; issues = $issues } }
        return @{ Status = 200; Body = (ConvertTo-Json -InputObject $o -Depth 32 -Compress); Kind = 'read' }
    }
    if ($key -eq 'POST /issue') {
        if ($s.EchoAuth) {
            $raw = ''
            if ($auth -like 'Basic *') { $raw = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($auth.Substring(6))) -replace '^[^:]*:', '' }
            elseif ($auth -like 'Bearer *') { $raw = $auth.Substring(7) }
            return @{ Status = 400; Body = (ConvertTo-Json -InputObject ([ordered]@{ errorMessages = @("Bad request. The request headers were Authorization: $auth. The token was $raw."); errors = [ordered]@{} })); Kind = 'write' }
        }
        $b = $Req.Body | ConvertFrom-Json
        $f = $b.fields
        if ($f.project.key -ne $s.Project) { return @{ Status = 400; Body = '{"errorMessages":[],"errors":{"project":"valid project is required"}}'; Kind = 'write' } }
        if ($f.issuetype.name -notin 'Task', 'Bug') { return @{ Status = 400; Body = '{"errorMessages":[],"errors":{"issuetype":"valid issue type is required"}}'; Kind = 'write' } }
        if ($s.RejectPriority -and $f.PSObject.Properties['priority']) { return @{ Status = 400; Body = '{"errorMessages":[],"errors":{"priority":"Field ''priority'' cannot be set. It is not on the appropriate screen, or unknown."}}'; Kind = 'write' } }
        if ($cloud -and $f.description -is [string]) { return @{ Status = 400; Body = '{"errorMessages":[],"errors":{"description":"Operation value must be an Atlassian Document"}}'; Kind = 'write' } }
        if (-not $cloud -and $f.description -isnot [string]) { return @{ Status = 400; Body = '{"errorMessages":[],"errors":{"description":"Operation value must be a string"}}'; Kind = 'write' } }
        $n = $Srv.NextId
        $Srv.NextId++
        $k = "$($s.Project)-$n"
        $iss = @{ id = "$(10000 + $n)"; project = $s.Project; status = 'To Do'; category = 'new'; created = [DateTime]::UtcNow; comment = (New-Object System.Collections.ArrayList); fields = [ordered]@{ summary = $f.summary; description = $f.description; labels = @($f.labels) } }
        foreach ($n2 in 'priority', 'assignee') { if ($f.PSObject.Properties[$n2]) { $iss.fields[$n2] = $f.$n2 } }
        $Srv.Item[$k] = $iss
        return @{ Status = 201; Body = (ConvertTo-Json -InputObject ([ordered]@{ id = $iss.id; key = $k; self = "http://127.0.0.1:$($Srv.Port)/rest/api/issue/$($iss.id)" })); Kind = 'write' }
    }
    $km = [regex]::Match($key, '^(?<verb>GET|PUT|POST) /issue/(?<k>[A-Z][A-Z0-9_]*-\d+)(?<rest>/transitions|/comment)?$')
    if ($km.Success) {
        $k = $km.Groups['k'].Value
        $rest = $km.Groups['rest'].Value
        $verb = $km.Groups['verb'].Value
        if (-not $Srv.Item.Contains($k)) { return @{ Status = 404; Body = '{"errorMessages":["Issue does not exist or you do not have permission to see it."],"errors":{}}'; Kind = 'other' } }
        $iss = $Srv.Item[$k]
        if ($verb -eq 'PUT' -and -not $rest) {
            $b = $Req.Body | ConvertFrom-Json
            foreach ($p in $b.fields.PSObject.Properties) { $iss.fields[$p.Name] = $p.Value }
            if ($b.PSObject.Properties['update'] -and $b.update.labels) {
                $labels = New-Object System.Collections.ArrayList
                foreach ($l in @($iss.fields['labels'])) { [void]$labels.Add([string]$l) }
                foreach ($op in @($b.update.labels)) {
                    if ($op.PSObject.Properties['add'] -and -not $labels.Contains([string]$op.add)) { [void]$labels.Add([string]$op.add) }
                    if ($op.PSObject.Properties['remove']) { $labels.Remove([string]$op.remove) }
                }
                $iss.fields['labels'] = $labels.ToArray()
            }
            return @{ Status = 204; Kind = 'write' }
        }
        if ($verb -eq 'GET' -and $rest -eq '/transitions') {
            $list = New-Object System.Collections.ArrayList
            if ($iss.category -eq 'done') {
                if ($s.Workflow -ne 'NoReopen') { [void]$list.Add([ordered]@{ id = '11'; name = 'Reopen'; hasScreen = $false; to = [ordered]@{ id = '1'; name = 'To Do'; statusCategory = [ordered]@{ key = 'new'; name = 'To Do' } } }) }
            }
            else {
                [void]$list.Add([ordered]@{ id = '21'; name = 'Start progress'; hasScreen = $false; to = [ordered]@{ id = '2'; name = 'In Progress'; statusCategory = [ordered]@{ key = 'indeterminate'; name = 'In Progress' } } })
                $done = [ordered]@{ id = '31'; name = 'Done'; hasScreen = [bool]$s.RequireResolution; to = [ordered]@{ id = '3'; name = 'Done'; statusCategory = [ordered]@{ key = 'done'; name = 'Done' } } }
                if ($s.RequireResolution -and $Req.Query -like '*transitions.fields*') { $done['fields'] = [ordered]@{ resolution = [ordered]@{ required = $true; name = 'Resolution'; hasDefaultValue = $false } } }
                [void]$list.Add($done)
            }
            return @{ Status = 200; Body = (ConvertTo-Json -InputObject ([ordered]@{ expand = 'transitions'; transitions = $list.ToArray() }) -Depth 12 -Compress); Kind = 'read' }
        }
        if ($verb -eq 'POST' -and $rest -eq '/transitions') {
            $b = $Req.Body | ConvertFrom-Json
            $id = [string]$b.transition.id
            if ($id -eq '31') {
                if ($s.RequireResolution -and -not ($b.PSObject.Properties['fields'] -and $b.fields.resolution.name)) { return @{ Status = 400; Body = '{"errorMessages":[],"errors":{"resolution":"Resolution is required."}}'; Kind = 'write' } }
                $iss.status = 'Done'; $iss.category = 'done'
            }
            elseif ($id -eq '11') { $iss.status = 'To Do'; $iss.category = 'new' }
            elseif ($id -eq '21') { $iss.status = 'In Progress'; $iss.category = 'indeterminate' }
            else { return @{ Status = 400; Body = '{"errorMessages":["Transition is not valid."],"errors":{}}'; Kind = 'write' } }
            return @{ Status = 204; Kind = 'write' }
        }
        if ($verb -eq 'POST' -and $rest -eq '/comment') {
            $b = $Req.Body | ConvertFrom-Json
            [void]$iss.comment.Add($b.body)
            return @{ Status = 201; Body = '{"id":"1"}'; Kind = 'write' }
        }
    }
    return @{ Status = 405; Body = '{"errorMessages":["method or route not supported by the mock"],"errors":{}}'; Kind = 'other' }
}

function Get-MockResponse {
    param($Srv, $Req)
    foreach ($inj in @($Srv.Inject)) {
        if (($inj.Method -eq '*' -or $inj.Method -eq $Req.Method) -and $Req.Path -like $inj.Match -and $inj.Times -gt 0) {
            $inj.Times--
            $r = @{ Status = $inj.Status; Body = $inj.Body; Kind = 'injected'; Header = $inj.Header }
            if ($inj.Hang) { $r['Hang'] = $true }
            return $r
        }
    }
    switch ($Srv.Kind) {
        'Ado' { return (Get-MockAdoResponse $Srv $Req) }
        'Jira' { return (Get-MockJiraResponse $Srv $Req) }
        default { return @{ Status = 200; Body = '{}'; Kind = 'other' } }
    }
}

function Invoke-MockConnection {
    param($Srv)
    $c = $Srv.Listener.AcceptTcpClient()
    $keep = $false
    try {
        $req = Read-MockRequest $c
        if ($null -eq $req) { return }
        $resp = $null
        try { $resp = Get-MockResponse $Srv $req }
        catch { [void]$Srv.Error.Add("$($req.Method) $($req.Path): $($_.Exception.Message)"); $resp = @{ Status = 500; Body = '{"message":"mock failure"}'; Kind = 'other' } }
        [void]$Srv.Log.Add([pscustomobject]@{
                Server = $Srv.Kind; Method = $req.Method; Path = $req.Path; Query = $req.Query; Auth = $req.Header['authorization']; Body = $req.Body; Kind = $resp.Kind
                Status = $resp.Status; Time = [DateTime]::UtcNow; Header = $req.Header
            })
        if ($resp.ContainsKey('Hang')) { [void]$Srv.Held.Add($c); $keep = $true; return }
        Write-MockResponse $c $resp
    }
    catch { [void]$Srv.Error.Add("connection: $($_.Exception.Message)") }
    finally { if (-not $keep) { $c.Close() } }
}

# ------------------------------------------------------------------ running the script under test, in its own runspace, while the main thread answers
function Invoke-Publisher {
    param([hashtable]$Parameter, [object[]]$Server = @(), [hashtable]$Environment = @{}, [switch]$NoSeam, [string]$Script = $ScriptPath, [int]$LimitSec = 120)
    $names = @('PPCS_ADO_PAT', 'PPCS_ADO_TOKEN', 'PPCS_JIRA_USER', 'PPCS_JIRA_TOKEN', 'PPCS_JIRA_PAT', 'PPCS_DOTSOURCE')
    $saved = @{}
    foreach ($n in $names) { $saved[$n] = [System.Environment]::GetEnvironmentVariable($n); [System.Environment]::SetEnvironmentVariable($n, $null) }
    foreach ($k in $Environment.Keys) { [System.Environment]::SetEnvironmentVariable($k, $Environment[$k]) }
    $ps = [powershell]::Create()
    try {
        [void]$ps.AddScript({
                param($ScriptFile, $Splat, $Seam)
                if ($Seam) { Set-Variable -Name 'PPCSWorkItemTestSeam' -Scope Global -Value @{ AllowLoopbackHttp = $true; SearchPollSeconds = 1; SearchWaitSeconds = 12 } }
                $result = $null
                $thrown = ''
                Set-Variable -Name 'LASTEXITCODE' -Scope Global -Value 0
                try { $result = & $ScriptFile @Splat } catch { $thrown = $_.Exception.Message }
                [pscustomobject]@{ Result = $result; Exit = (Get-Variable -Name 'LASTEXITCODE' -Scope Global -ValueOnly); Thrown = $thrown }
            }).AddArgument($Script).AddArgument($Parameter).AddArgument(-not $NoSeam)
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $async = $ps.BeginInvoke()
        while (-not $async.IsCompleted) {
            $served = $false
            foreach ($srv in $Server) {
                if ($srv.Listener.Pending()) { Invoke-MockConnection $srv; $served = $true }
            }
            if (-not $served) { Start-Sleep -Milliseconds 2 }
            if ($watch.Elapsed.TotalSeconds -gt $LimitSec) { $ps.Stop(); throw "The script under test did not finish within $LimitSec seconds." }
        }
        $out = @($ps.EndInvoke($async))
        $last = $out | Select-Object -Last 1
        $info = @($ps.Streams.Information | ForEach-Object { [string]$_.MessageData })
        $err = @($ps.Streams.Error | ForEach-Object { "$($_.Exception.Message) $($_.ErrorDetails.Message) $($_.ErrorDetails.RecommendedAction) $($_.ToString())" })
        $warn = @($ps.Streams.Warning | ForEach-Object { [string]$_.Message })
        $verbose = @($ps.Streams.Verbose | ForEach-Object { [string]$_.Message })
        $resultText = if ($last.Result) { ConvertTo-Json -InputObject $last.Result -Depth 8 } else { '' }
        $all = (@($info) + @($err) + @($warn) + @($verbose) + @($last.Thrown, $resultText)) -join "`n"
        [void]$AllText.Add($all)
        return [pscustomobject]@{
            Result = $last.Result; Exit = $last.Exit; Thrown = $last.Thrown; Information = ($info -join "`n"); Error = ($err -join "`n"); Warning = ($warn -join "`n"); Verbose = ($verbose -join "`n")
            Text = $all; Seconds = $watch.Elapsed.TotalSeconds
        }
    }
    finally {
        $ps.Dispose()
        foreach ($n in $names) { [System.Environment]::SetEnvironmentVariable($n, $saved[$n]) }
    }
}

# Runs a piece of code in a fresh runspace after the script was dot-sourced (PPCS_DOTSOURCE makes it define its functions only), so that single functions can be tested.
function Invoke-ScriptUnit {
    param([string]$Code)
    $saved = [System.Environment]::GetEnvironmentVariable('PPCS_DOTSOURCE')
    [System.Environment]::SetEnvironmentVariable('PPCS_DOTSOURCE', '1')
    $ps = [powershell]::Create()
    try {
        $quoted = $ScriptPath.Replace("'", "''")
        [void]$ps.AddScript(". '$quoted'`n`$ErrorActionPreference = 'Stop'`n$Code")
        $out = @($ps.Invoke())
        if ($ps.HadErrors) { throw "The unit code failed: $(($ps.Streams.Error | ForEach-Object { $_.ToString() }) -join '; ')" }
        return $out | Select-Object -Last 1
    }
    finally {
        $ps.Dispose()
        [System.Environment]::SetEnvironmentVariable('PPCS_DOTSOURCE', $saved)
    }
}

# ------------------------------------------------------------------ made-up runs
$LearnA = 'https://learn.microsoft.com/en-us/power-platform/admin/welcome-content'
$LearnB = 'https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance'

function Get-BaseFinding {
    $f = {
        param($Id, $Title, $Status, $Severity, $Value, $Role = 'Power Platform admin', $Effort = 'Quick win', $Rollup = '')
        $topic = [int]($Id.Split('.')[0])
        [ordered]@{
            Key = ''; Id = $Id; Topic = $topic; TopicName = "Area $topic"; Title = $Title; Status = $Status; Severity = $Severity; Value = $Value; Detail = ''
            Recommendation = "Do the thing for check $Id."; Source = 'api.powerplatform.com'; EvidenceCount = 0; EvidenceFile = ''; Confidence = 'Configuration'; AlsoCovers = ''
            RollupKey = $Rollup; LearnLinks = "$LearnA; $LearnB"; Why = "Because check $Id matters."; AcceptedFrom = ''; AcceptedReason = ''; AcceptedOwner = ''; AcceptedApprovedBy = ''
            AcceptedExpires = ''; OwnerRole = $Role; Effort = $Effort
        }
    }
    $list = @(
        (& $f '9.1' 'Agents that do not ask users to sign in up front' 'Fail' 'High' '3 of 12 agents do not ask for sign-in')
        (& $f '7.4' 'Apps not modified for over 365 days' 'Fail' 'Critical' '40 apps were not modified for a year' 'Governance lead' 'Policy or process change')
        (& $f '3.1' 'Default environment hardening' 'Warning' 'Medium' 'The default environment is not hardened' 'Environment admin')
        (& $f '5.2' 'A low severity thing' 'Fail' 'Low' 'One low thing' 'Security and compliance')
        (& $f '6.1' 'System Administrator count' 'Fail' 'High' '9 people hold System Administrator' 'Environment admin' 'Policy or process change' 'admins')
        (& $f '6.2' 'Teams that hold administrator roles' 'Fail' 'High' '2 teams hold administrator roles' 'Environment admin' 'Policy or process change' 'admins')
        (& $f '2.3' 'Optional setting' 'Info' 'Medium' 'Not set')
        (& $f '8.1' 'Secrets in flows' 'Pass' 'High' 'No secrets found')
        (& $f '10.2' 'Copilot data sharing' 'Unavailable' 'High' '')
        (& $f '12.3' 'Public agent without sign-in' 'Accepted' 'Medium' 'Accepted by the owner')
        (& $f '4.6' 'Environment group rule: <img src=x onerror=alert(1)> [Prod]' 'Fail' 'High' 'HOSTILE')
        (& $f '11.2' 'Very long evidence' 'Fail' 'High' 'LONG')
    )
    $list[9]['AcceptedFrom'] = 'Warning'
    $list[9]['AcceptedExpires'] = '2027-01-31'
    $list[9]['AcceptedOwner'] = 'priya.nair@contoso.example'
    for ($i = 0; $i -lt $list.Count; $i++) { $list[$i]['Key'] = 'F{0:D3}' -f ($i + 1) }
    return , $list
}

# The text a maker can plant in a name: HTML, Atlassian Document Format, wiki markup, bidirectional and control characters, an escape sequence and a very long text.
$Hostile = "<script>alert(1)</script> `"><img src=x onerror=alert(2)> {`"type`":`"doc`",`"version`":1} [~admin] {code}*bold*{code} !http://evil.example/p.png! a|b DOMAIN\user`u{202E}evil`u{0007}bell`e[31mred`u{200B}zero`nsecond line"
$LongText = (('A sentence of evidence that goes on and on, to make a very long finding text. ' * 800) + 'The final sentence.')

function Edit-Finding {
    param([object[]]$Finding, [string]$Id, [hashtable]$Change)
    foreach ($f in $Finding) { if ($f.Id -eq $Id) { foreach ($k in $Change.Keys) { $f[$k] = $Change[$k] } } }
    return , $Finding
}

function Get-BaseSummary {
    return [ordered]@{
        SchemaVersion = 1; ScriptVersion = '2.3.0'; GeneratedAt = '2026-12-14T10:00:00Z'; Customer = 'Contoso Energy'; Tenant = $TenantGuid; Redacted = $false
        Outcome = [ordered]@{ Class = 'OK'; Reasons = @() }
        Parameters = [ordered]@{ Profile = 'Standard'; SkipLegacyApis = $false; SkipEntra = $false; SkipM365Copilot = $false; SkipDataverse = $false; SkipUsage = $false; SkipDeepScan = $false }
    }
}

$runCounter = 0
function Write-RunFolder {
    param([string]$Name, [object[]]$Finding, $Summary = $null, [string]$JiraCsv = '', [string]$RawFindings = '')
    $script:runCounter++
    $dir = Join-Path $work ('{0:D2}-{1}\PPCS-Review-20261214-100000' -f $script:runCounter, $Name)
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $enc = New-Object System.Text.UTF8Encoding($false)
    $json = if ($PSBoundParameters.ContainsKey('RawFindings')) { $RawFindings } else { ConvertTo-Json -InputObject $Finding -Depth 6 }
    [System.IO.File]::WriteAllText((Join-Path $dir 'findings.json'), $json, $enc)
    if ($null -ne $Summary) { [System.IO.File]::WriteAllText((Join-Path $dir 'run-summary.json'), (ConvertTo-Json -InputObject $Summary -Depth 6), $enc) }
    if ($JiraCsv) { [System.IO.File]::WriteAllText((Join-Path $dir 'workitems-jira.csv'), $JiraCsv, (New-Object System.Text.UTF8Encoding($true))) }
    return $dir
}

# The base run with the hostile and the long text filled in.
function Get-RunFinding {
    $f = Get-BaseFinding
    $f = Edit-Finding $f '4.6' @{ Value = $Hostile; Recommendation = "Remove $Hostile" }
    $f = Edit-Finding $f '11.2' @{ Value = $LongText }
    return , $f
}

function Get-AdoParameter {
    param($Srv, [string]$Run, [hashtable]$Extra = @{})
    $p = @{ RunFolder = $Run; Target = 'AzureDevOps'; OrganizationUrl = "http://127.0.0.1:$($Srv.Port)/$($Srv.Setting.Org)"; Project = $Srv.Setting.Project; PassThru = $true }
    foreach ($k in $Extra.Keys) { $p[$k] = $Extra[$k] }
    return $p
}

function Get-JiraParameter {
    param($Srv, [string]$Run, [hashtable]$Extra = @{})
    $p = @{ RunFolder = $Run; Target = 'Jira'; SiteUrl = "http://127.0.0.1:$($Srv.Port)$($Srv.Setting.Context)"; ProjectKey = $Srv.Setting.Project; JiraEdition = $Srv.Setting.Edition; PassThru = $true }
    foreach ($k in $Extra.Keys) { $p[$k] = $Extra[$k] }
    return $p
}

function Get-WriteLog {
    param($Srv, [int]$From = 0)
    return @($Srv.Log | Select-Object -Skip $From | Where-Object { $_.Kind -eq 'write' })
}

function Get-ExpectedKey {
    param([string]$Tenant, [string]$Id, [string]$Title)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $norm = [regex]::Replace($Title.Trim().ToLowerInvariant(), '\s+', ' ')
    $hex = [System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($norm))).Replace('-', '').ToLowerInvariant().Substring(0, 8)
    $sha.Dispose()
    return "ppcs-key-$Tenant-$($Id.Replace('.', '-'))-$hex"
}

function Get-AdoTag {
    param($Srv, [string]$Id)
    foreach ($k in $Srv.Item.Keys) {
        $i = $Srv.Item[$k]
        if ([string]$i.fields['System.Title'] -like "PPCS ${Id}:*") { return @(([string]$i.fields['System.Tags'] -split ';') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    }
    return @()
}

function Get-AdoItemByCheck {
    param($Srv, [string]$Id)
    foreach ($k in @($Srv.Item.Keys)) {
        $i = $Srv.Item[$k]
        if ([string]$i.fields['System.Title'] -like "PPCS ${Id}:*" -and @(([string]$i.fields['System.Tags'] -split ';') | ForEach-Object { $_.Trim() }) -contains 'ppcs-governance') { return $i }
    }
    return $null
}

function Get-PatchValue {
    param($Entry, [string]$Field)
    foreach ($op in @($Entry.Body | ConvertFrom-Json)) { if ($op.path -eq "/fields/$Field") { return $op.value } }
    return $null
}

# An item that a person made: Azure DevOps (a work item in the project) or Jira (an issue with labels).
function Add-AdoSeed {
    param($Srv, [int]$Id, [string]$Title, [string]$Tag, [string]$State = 'New', [string]$Type = 'Task')
    $Srv.Item["$Id"] = @{ id = $Id; rev = 7; fields = [ordered]@{ 'System.WorkItemType' = $Type; 'System.TeamProject' = $Srv.Setting.Project; 'System.State' = $State; 'System.Title' = $Title; 'System.Tags' = $Tag; 'System.Description' = 'hand written' }; history = (New-Object System.Collections.ArrayList) }
}

function Add-JiraSeed {
    param($Srv, [int]$Number, [string]$Summary, [string[]]$Label, [string]$Project = '')
    if (-not $Project) { $Project = $Srv.Setting.Project }
    $Srv.Item["$Project-$Number"] = @{ id = "$(10000 + $Number)"; project = $Project; status = 'To Do'; category = 'new'; comment = (New-Object System.Collections.ArrayList); fields = [ordered]@{ summary = $Summary; description = 'hand written'; labels = @($Label) } }
}

# ------------------------------------------------------------------ rules that must hold, each checked by one scenario against the script it is given
# The end of this test runs them against the real script (the rule must hold) and against copies with one deliberate breakage each (the rule must fail), so that a check which
# can never fail would be noticed.
function Test-RuleRedirect {
    param([string]$Script, [string]$Run)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    $evil = Open-MockServer 'Other'
    try {
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*wiql*'; Status = 302; Header = @("Location: http://127.0.0.1:$($evil.Port)/steal"); Body = ''; Times = 5 })
        $r = Invoke-Publisher -Script $Script -Server @($srv, $evil) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        return ($r.Exit -eq 1 -and $evil.Log.Count -eq 0)
    }
    finally { Close-MockServer $srv; Close-MockServer $evil }
}

function Test-RuleForeignItem {
    param([string]$Script, [string]$Run)
    $key91 = Get-ExpectedKey $TenantKeyOfRun '9.1' 'Agents that do not ask users to sign in up front'
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat; ContainsMode = 'Substring' }
    try {
        Add-AdoSeed $srv 901 'PPCS 9.1: Agents that do not ask users to sign in up front' "ppcs-governance-legacy; $key91"
        Add-AdoSeed $srv 903 'Another tenant' 'ppcs-governance; ppcs-key-aaaaaaaa-9-1-12345678'
        $srv.NextId = 1000
        $snap = ConvertTo-Json -InputObject @($srv.Item['901'], $srv.Item['903']) -Depth 8 -Compress
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        return ($r.Exit -eq 0 -and (ConvertTo-Json -InputObject @($srv.Item['901'], $srv.Item['903']) -Depth 8 -Compress) -ceq $snap)
    }
    finally { Close-MockServer $srv }
}

function Test-RuleForeignJiraIssue {
    param([string]$Script, [string]$Run)
    $key91 = Get-ExpectedKey $TenantKeyOfRun '9.1' 'Agents that do not ask users to sign in up front'
    $srv = Open-MockServer 'Jira' @{ Edition = 'Cloud'; User = $JiraUser; Token = $JiraToken; Project = 'GOV'; ContainsMode = 'Substring' }
    try {
        Add-JiraSeed $srv 901 'PPCS 9.1: Agents that do not ask users to sign in up front' @('ppcs-governance-legacy', $key91)
        Add-JiraSeed $srv 903 'Another tenant' @('ppcs-governance', 'ppcs-key-aaaaaaaa-9-1-12345678')
        $srv.NextId = 1000
        $snap = ConvertTo-Json -InputObject @($srv.Item['GOV-901'], $srv.Item['GOV-903']) -Depth 20 -Compress
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_JIRA_USER = $JiraUser; PPCS_JIRA_TOKEN = $JiraToken } -Parameter (Get-JiraParameter $srv $Run @{ Apply = $true })
        return ($r.Exit -eq 0 -and (ConvertTo-Json -InputObject @($srv.Item['GOV-901'], $srv.Item['GOV-903']) -Depth 20 -Compress) -ceq $snap)
    }
    finally { Close-MockServer $srv }
}

function Test-RuleHtml {
    param([string]$Script, [string]$Run)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        $c46 = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Body -like '*PPCS 4.6:*' })[0]
        $d = [string](Get-PatchValue $c46 'System.Description')
        return ($r.Exit -eq 0 -and $d -notmatch '<script>' -and $d -match '&lt;script&gt;')
    }
    finally { Close-MockServer $srv }
}

function Test-RuleSecret {
    param([string]$Script, [string]$Run)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat; EchoAuth = $true }
    try {
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true; Verbose = $true })
        return ($r.Result.Failed -eq 5 -and @($AllSecret | Where-Object { $r.Text.Contains($_) }).Count -eq 0)
    }
    finally { Close-MockServer $srv }
}

function Test-RuleDryRun {
    param([string]$Script, [string]$Run)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run)
        return ($r.Exit -eq 0 -and (Get-WriteLog $srv).Count -eq 0 -and $srv.Item.Count -eq 0)
    }
    finally { Close-MockServer $srv }
}

function Test-RuleMaxChange {
    param([string]$Script, [string]$Run)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true; MaxChanges = 3 })
        return ($r.Exit -eq 1 -and (Get-WriteLog $srv).Count -eq 0)
    }
    finally { Close-MockServer $srv }
}

function Test-RuleRerun {
    param([string]$Script, [string]$Run)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $first = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        $n0 = $srv.Log.Count
        $again = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        return ($first.Result.Created -eq 5 -and $again.Exit -eq 0 -and (Get-WriteLog $srv $n0).Count -eq 0 -and $srv.Item.Count -eq 5)
    }
    finally { Close-MockServer $srv }
}

function Test-RulePartialRun {
    param([string]$Script, [string]$Run, [string]$Partial)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $first = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        $n0 = $srv.Log.Count
        $again = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Partial @{ Apply = $true })
        return ($first.Result.Created -eq 5 -and $again.Exit -eq 0 -and (Get-WriteLog $srv $n0).Count -eq 0)
    }
    finally { Close-MockServer $srv }
}

function Test-RuleSeverityCase {
    param([string]$Script, [string]$Run)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true; MinimumSeverity = 'low' })
        $script:ProbeNote = "exit $($r.Exit), created $($r.Result.Created): $($r.Information)"
        return ($r.Exit -eq 0 -and $r.Result.Created -eq 6 -and $r.Information -cmatch 'severity Low or above')
    }
    finally { Close-MockServer $srv }
}

function Test-RuleSecretHost {
    param([string]$Script, [string]$Run)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*wiql*'; Status = 302; Header = @("Location: http://$($AdoPat.ToLowerInvariant()).example/x"); Body = ''; Times = 5 })
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        $script:ProbeNote = $r.Error
        return ($r.Exit -eq 1 -and $r.Error -match 'redirect was not followed' -and $r.Text -notmatch [regex]::Escape($AdoPat.Substring(0, 20)))
    }
    finally { Close-MockServer $srv }
}

function Test-RulePseudonym {
    param([string]$Script, [string]$RunRedacted)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $RunRedacted @{ Apply = $true })
        $script:ProbeNote = "exit $($r.Exit), writes $((Get-WriteLog $srv).Count): $($r.Error)"
        return ($r.Exit -eq 1 -and (Get-WriteLog $srv).Count -eq 0)
    }
    finally { Close-MockServer $srv }
}

function Test-RuleIncomplete {
    param([string]$Script, [string]$Run, [string]$RunIncomplete)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $first = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        $n0 = $srv.Log.Count
        $again = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $RunIncomplete @{ Apply = $true })
        $script:ProbeNote = "writes $((Get-WriteLog $srv $n0).Count): $($again.Information)"
        return ($first.Result.Created -eq 5 -and $again.Exit -eq 0 -and (Get-WriteLog $srv $n0).Count -eq 0 -and $again.Information -match 'the run outcome was INCOMPLETE')
    }
    finally { Close-MockServer $srv }
}

function Test-RuleUnavailable {
    param([string]$Script, [string]$Run, [string]$RunUnavailable)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $first = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        $n0 = $srv.Log.Count
        $again = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $RunUnavailable @{ Apply = $true })
        $script:ProbeNote = "writes $((Get-WriteLog $srv $n0).Count): $($again.Information)"
        return ($first.Result.Created -eq 5 -and $again.Exit -eq 0 -and (Get-WriteLog $srv $n0).Count -eq 0)
    }
    finally { Close-MockServer $srv }
}

function Test-RuleCreate503 {
    param([string]$Script, [string]$Run)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*/workitems/*'; Status = 503; Header = @('Retry-After: 1'); Body = '{"message":"Service Unavailable"}'; Times = 1 })
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        $posts = @($srv.Log | Where-Object { $_.Method -eq 'POST' -and $_.Path -like '*/workitems/*' })
        $script:ProbeNote = "posts $($posts.Count), created $($r.Result.Created), failed $($r.Result.Failed)"
        return ($posts.Count -eq 5 -and $r.Result.Created -eq 4 -and $r.Result.Failed -eq 1)
    }
    finally { Close-MockServer $srv }
}

function Test-RuleRevision {
    param([string]$Script, [string]$Run, [string]$RunChanged)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        [void](Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true }))
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $RunChanged @{ Apply = $true })
        $first = @($srv.Last.Patch)[0]
        $script:ProbeNote = "updated $($r.Result.Updated), first operation $($first.op) $($first.path)"
        return ($r.Result.Updated -eq 1 -and $first.op -eq 'test' -and $first.path -eq '/rev')
    }
    finally { Close-MockServer $srv }
}

function Test-RuleForeignTag {
    param([string]$Script, [string]$Run)
    $key91 = Get-ExpectedKey $TenantKeyOfRun '9.1' 'Agents that do not ask users to sign in up front'
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        Add-AdoSeed $srv 950 'PPCS 9.1: Agents that do not ask users to sign in up front' "ppcs-governance; $key91; ppcs-reviewed; ppcs-severity-low; hand-tag"
        $srv.NextId = 1000
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $Run @{ Apply = $true })
        $tags = @(([string]$srv.Item['950'].fields['System.Tags'] -split ';') | ForEach-Object { $_.Trim() })
        $script:ProbeNote = "tags: $($tags -join ', ')"
        return ($r.Exit -eq 0 -and $r.Result.Updated -eq 1 -and $tags -contains 'ppcs-reviewed' -and $tags -contains 'hand-tag' -and $tags -contains 'ppcs-severity-high' -and $tags -notcontains 'ppcs-severity-low')
    }
    finally { Close-MockServer $srv }
}

function Test-RuleRollup {
    param([string]$Script, [string]$RunRollup)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $RunRollup @{ Apply = $true })
        $script:ProbeNote = "created $($r.Result.Created): $($r.Information)"
        return ($r.Exit -eq 0 -and $r.Result.Created -eq 1 -and $null -ne (Get-AdoItemByCheck $srv '6.2') -and $null -eq (Get-AdoItemByCheck $srv '6.1'))
    }
    finally { Close-MockServer $srv }
}

function Test-RuleResultFile {
    param([string]$Script)
    $dir = Write-RunFolder 'result-victim' (Get-RunFinding) (Get-BaseSummary)
    $victim = Join-Path $dir 'findings.json'
    $before = [System.IO.File]::ReadAllText($victim)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Script $Script -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $dir @{ ResultPath = $victim })
        $script:ProbeNote = "exit $($r.Exit): $($r.Error)"
        return ($r.Exit -eq 1 -and [System.IO.File]::ReadAllText($victim) -ceq $before)
    }
    finally { Close-MockServer $srv }
}

function Test-RuleCommentRefused {
    param([string]$Script, [string]$Run, [string]$RunPass)
    $srv = Open-MockServer 'Jira' @{ Edition = 'Cloud'; User = $JiraUser; Token = $JiraToken; Project = 'GOV' }
    try {
        $jiraEnvironment = @{ PPCS_JIRA_USER = $JiraUser; PPCS_JIRA_TOKEN = $JiraToken }
        $first = Invoke-Publisher -Script $Script -Server @($srv) -Environment $jiraEnvironment -Parameter (Get-JiraParameter $srv $Run @{ Apply = $true })
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*/comment'; Status = 403; Body = '{"errorMessages":["You do not have permission to comment on issues in this project."],"errors":{}}'; Times = 5 })
        $again = Invoke-Publisher -Script $Script -Server @($srv) -Environment $jiraEnvironment -Parameter (Get-JiraParameter $srv $RunPass @{ Apply = $true })
        $script:ProbeNote = "exit $($again.Exit), failed $($again.Result.Failed): $($again.Information)"
        return ($first.Result.Created -eq 5 -and $again.Exit -eq 1 -and $again.Result.Failed -eq 1 -and $again.Information -match 'was moved, but its comment was refused')
    }
    finally { Close-MockServer $srv }
}

function Test-RuleSearchLag {
    param([string]$Script, [string]$Run)
    $srv = Open-MockServer 'Jira' @{ Edition = 'Cloud'; User = $JiraUser; Token = $JiraToken; Project = 'GOV'; SearchLag = 3 }
    try {
        $jiraEnvironment = @{ PPCS_JIRA_USER = $JiraUser; PPCS_JIRA_TOKEN = $JiraToken }
        $first = Invoke-Publisher -Script $Script -Server @($srv) -Environment $jiraEnvironment -Parameter (Get-JiraParameter $srv $Run @{ Apply = $true })
        $second = Invoke-Publisher -Script $Script -Server @($srv) -Environment $jiraEnvironment -Parameter (Get-JiraParameter $srv $Run @{ Apply = $true })
        $script:ProbeNote = "first created $($first.Result.Created), second created $($second.Result.Created), issues $($srv.Item.Count)"
        return ($first.Result.Created -eq 5 -and $second.Result.Created -eq 0 -and $srv.Item.Count -eq 5)
    }
    finally { Close-MockServer $srv }
}

# A copy of the script with texts replaced. Each text must be there exactly once, so that a change to the script cannot turn a breakage into a no-op unnoticed. Several pairs break
# a rule that the script keeps in two places.
function Write-MutantScript {
    param([string]$Name, [string[]]$Find, [string[]]$Replace)
    $text = [System.IO.File]::ReadAllText($ScriptPath)
    for ($i = 0; $i -lt $Find.Count; $i++) {
        $at = $text.IndexOf($Find[$i], [System.StringComparison]::Ordinal)
        if ($at -lt 0) { throw "The breakage '$Name' could not find its text in the script: $($Find[$i])" }
        if ($text.IndexOf($Find[$i], $at + 1, [System.StringComparison]::Ordinal) -ge 0) { throw "The breakage '$Name' found its text more than once in the script: $($Find[$i])" }
        $text = $text.Replace($Find[$i], $Replace[$i])
    }
    $path = Join-Path $work "broken-$Name.ps1"
    [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
    return $path
}

try {
    # ================================================================== Azure DevOps: create, rerun, update, close, reopen
    $findings = Get-RunFinding
    $run1 = Write-RunFolder 'ado-create' $findings (Get-BaseSummary)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and $r.Result.Failed -eq 0) "ADO create: expected exit 0 and 5 created, got exit $($r.Exit), created $($r.Result.Created), failed $($r.Result.Failed). Output: $($r.Text)"
        Assert-That ($srv.Item.Count -eq 5) "ADO create: the project should hold 5 items, it holds $($srv.Item.Count)."
        Assert-That ($srv.Error.Count -eq 0) "ADO create: the mock server hit an error: $($srv.Error -join '; ')"
        $expect = @{ '9.1' = 'Agents that do not ask users to sign in up front'; '7.4' = 'Apps not modified for over 365 days'; '6.1' = 'System Administrator count'; '4.6' = 'Environment group rule: <img src=x onerror=alert(1)> [Prod]'; '11.2' = 'Very long evidence' }
        foreach ($id in $expect.Keys) {
            $tags = Get-AdoTag $srv $id
            Assert-That ($tags -contains 'ppcs-governance') "ADO create: the item for $id should carry the tool tag ppcs-governance (tags: $($tags -join ', '))."
            $key = Get-ExpectedKey $TenantKeyOfRun $id $expect[$id]
            Assert-That ($tags -contains $key) "ADO create: the item for $id should carry the key tag $key (tags: $($tags -join ', '))."
        }
        Assert-That ((Get-AdoTag $srv '6.2').Count -eq 0) 'ADO create: 6.2 is rolled up under 6.1 and should not have an item.'
        Assert-That ((Get-AdoTag $srv '3.1').Count -eq 0 -and (Get-AdoTag $srv '5.2').Count -eq 0) 'ADO create: a Warning and a Low severity finding are outside the default scope and should have no item.'
        Assert-That ((Get-AdoTag $srv '10.2').Count -eq 0 -and (Get-AdoTag $srv '12.3').Count -eq 0 -and (Get-AdoTag $srv '8.1').Count -eq 0 -and (Get-AdoTag $srv '2.3').Count -eq 0) 'ADO create: findings that are not open (Not verified, accepted, Pass, Info) should have no item.'
        $t74 = Get-AdoTag $srv '7.4'
        Assert-That ($t74 -contains 'ppcs-severity-critical' -and $t74 -contains 'ppcs-area-7' -and $t74 -contains 'ppcs-owner-governance-lead' -and $t74 -contains 'ppcs-effort-policy-or-process-change') "ADO create: the severity, area, owner and effort tags are missing (tags: $($t74 -join ', '))."
        $creates = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' })
        $c74 = @($creates | Where-Object { $_.Body -like '*PPCS 7.4:*' })[0]
        Assert-That ((Get-PatchValue $c74 'Microsoft.VSTS.Common.Priority') -eq 1) 'ADO create: a Critical finding should have priority 1.'
        Assert-That ((Get-PatchValue $c74 'System.Title') -eq 'PPCS 7.4: Apps not modified for over 365 days') 'ADO create: the title should be "PPCS <id>: <title>", as in the CSV hand-off.'
        $c91 = @($creates | Where-Object { $_.Body -like '*PPCS 9.1:*' })[0]
        Assert-That ((Get-PatchValue $c91 'Microsoft.VSTS.Common.Priority') -eq 2) 'ADO create: a High finding should have priority 2.'
        $d91 = [string](Get-PatchValue $c91 'System.Description')
        Assert-That ($d91 -match 'Suggested owner:</b> Power Platform admin' -and $d91 -match 'learn\.microsoft\.com/en-us/power-platform/admin/welcome-content' -and $d91 -match 'ppcs-fp:[0-9a-f]{8}') "ADO create: the description should hold the owner, the Learn links and the content fingerprint: $d91"
        $d61 = [string](Get-PatchValue (@($creates | Where-Object { $_.Body -like '*PPCS 6.1:*' })[0]) 'System.Description')
        Assert-That ($d61 -match 'Also counted in:</b> 6\.2') "ADO create: the rolled-up item should say Also counted in 6.2: $d61"
        Assert-That (@($srv.Log | Where-Object { $_.Auth -ne "Basic $AdoPatBase64" }).Count -eq 0) 'ADO create: every request should carry the Basic header made from the PAT.'
        Assert-That (@($srv.Log | Where-Object { $_.Query -notlike '*api-version=7.1*' }).Count -eq 0) 'ADO create: every request should carry api-version=7.1.'
        Assert-That ($srv.Last.Wiql -like "*[[]System.Tags] CONTAINS 'ppcs-governance'*" -and $srv.Last.Wiql -like '*@project*') "ADO create: the WIQL query should look for the tool tag in the project: $($srv.Last.Wiql)"
        Assert-That ($r.Information -match 'Plan: 5 create, 0 update, 0 close, 0 reopen, 0 unchanged') "ADO create: the plan line is missing or wrong: $($r.Information)"

        # a rerun finds its items by key: no duplicate, no write
        $before = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 0 -and $r.Result.Updated -eq 0 -and $r.Result.Closed -eq 0 -and $r.Result.Planned.Unchanged -eq 5) "ADO rerun: expected 5 unchanged and nothing else, got $($r.Information)"
        Assert-That ((Get-WriteLog $srv $before).Count -eq 0) 'ADO rerun: a rerun of the same run must make no write call.'
        Assert-That ($srv.Item.Count -eq 5) "ADO rerun: still 5 items expected, found $($srv.Item.Count)."

        # a person works on the items: a tag, an assignee, a comment
        $i74 = Get-AdoItemByCheck $srv '7.4'
        $i74.fields['System.Tags'] = "$($i74.fields['System.Tags']); triaged"
        $i74.fields['System.AssignedTo'] = 'bob@contoso.example'
        [void]$i74.history.Add('Bob: looking at it')

        # severity and text change: update, and keep what the person added
        $f2 = Get-RunFinding
        $f2 = Edit-Finding $f2 '7.4' @{ Severity = 'High' }
        $f2 = Edit-Finding $f2 '9.1' @{ Value = '4 of 12 agents do not ask for sign-in' }
        $run2 = Write-RunFolder 'ado-update' $f2 (Get-BaseSummary)
        $before = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run2 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Updated -eq 2 -and $r.Result.Created -eq 0 -and $r.Result.Planned.Unchanged -eq 3) "ADO update: expected 2 updates and 3 unchanged, got $($r.Information)"
        $i74 = Get-AdoItemByCheck $srv '7.4'
        $tags = @(([string]$i74.fields['System.Tags'] -split ';') | ForEach-Object { $_.Trim() })
        Assert-That ($tags -contains 'triaged' -and $tags -contains 'ppcs-severity-high' -and $tags -notcontains 'ppcs-severity-critical' -and $tags -contains 'ppcs-governance') "ADO update: the managed tags should change and the person's tag stay (tags: $($tags -join ', '))."
        Assert-That ($i74.fields['System.AssignedTo'] -eq 'bob@contoso.example' -and $i74.fields['Microsoft.VSTS.Common.Priority'] -eq 2) 'ADO update: the assignee must stay and the priority follow the severity.'
        Assert-That (@($i74.history | Where-Object { $_ -match 'severity changed from Critical to High' }).Count -eq 1 -and @($i74.history | Where-Object { $_ -like 'Bob:*' }).Count -eq 1) "ADO update: a severity change gets one comment and the person's comment stays (history: $($i74.history -join ' | '))."
        Assert-That ([string](Get-AdoItemByCheck $srv '9.1').fields['System.Description'] -like '*4 of 12 agents*') 'ADO update: the description should carry the new text.'
        Assert-That ($srv.Item.Count -eq 5) 'ADO update: an update must not create an item.'

        # fixed, accepted, rolled up and gone findings: close. 6.2 is alone in its roll-up once 6.1 passes: it gets its own item.
        $f3 = Get-RunFinding
        $f3 = Edit-Finding $f3 '7.4' @{ Status = 'Pass' }
        $f3 = Edit-Finding $f3 '4.6' @{ Status = 'Accepted'; AcceptedFrom = 'Fail'; AcceptedExpires = '2027-03-31' }
        $f3 = Edit-Finding $f3 '6.1' @{ Status = 'Pass' }
        $f3 = @($f3 | Where-Object { $_.Id -ne '9.1' })
        $run3 = Write-RunFolder 'ado-close' $f3 (Get-BaseSummary)
        $before = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run3 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Closed -eq 4 -and $r.Result.Created -eq 1 -and $r.Result.Updated -eq 0 -and $r.Result.Planned.Unchanged -eq 1) "ADO close: expected 4 closed, 1 created and 1 unchanged, got $($r.Information)"
        foreach ($id in '7.4', '9.1', '4.6', '6.1') {
            $i = Get-AdoItemByCheck $srv $id
            Assert-That ($i.fields['System.State'] -eq 'Closed') "ADO close: the item for $id should be Closed (the Completed state of the Agile process), it is '$($i.fields['System.State'])'."
        }
        Assert-That ((Get-AdoItemByCheck $srv '11.2').fields['System.State'] -eq 'New') 'ADO close: an item whose finding is still open must stay open.'
        Assert-That (@((Get-AdoItemByCheck $srv '7.4').history | Where-Object { $_ -match 'Closed by GOVerview.*this check passes' }).Count -eq 1) 'ADO close: a Pass should close with a comment that says the check passes.'
        Assert-That (@((Get-AdoItemByCheck $srv '9.1').history | Where-Object { $_ -match 'no longer reports this finding' }).Count -eq 1) 'ADO close: a finding that is gone from a complete run should close with a comment.'
        Assert-That (@((Get-AdoItemByCheck $srv '4.6').history | Where-Object { $_ -match 'accepted risk until 2027-03-31' }).Count -eq 1) 'ADO close: an accepted risk should close with its expiry date in the comment.'
        Assert-That ($null -ne (Get-AdoItemByCheck $srv '6.2') -and $srv.Item.Count -eq 6) 'ADO close: 6.2 should get an item of its own once 6.1 is no longer open.'
        Assert-That (@(Get-WriteLog $srv $before | Where-Object { $_.Method -eq 'DELETE' }).Count -eq 0) 'ADO close: nothing may be deleted.'

        # a finding that comes back reopens its item (no duplicate); 6.2 is rolled up again and closes
        $f4 = Get-RunFinding
        $run4 = Write-RunFolder 'ado-reopen' $f4 (Get-BaseSummary)
        $before = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run4 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Reopened -eq 4 -and $r.Result.Closed -eq 1 -and $r.Result.Created -eq 0 -and $r.Result.Updated -eq 0 -and $r.Result.Planned.Unchanged -eq 1) "ADO reopen: expected 4 reopened (7.4, 9.1, 4.6 and 6.1), 6.2 closed as rolled up and 11.2 unchanged, got $($r.Information)"
        Assert-That ($srv.Item.Count -eq 6) "ADO reopen: a regression must reopen the old item and not create another (items: $($srv.Item.Count))."
        $i74 = Get-AdoItemByCheck $srv '7.4'
        Assert-That ($i74.fields['System.State'] -eq 'New' -and @($i74.history | Where-Object { $_ -match 'Reopened by GOVerview.*open again' }).Count -eq 1) "ADO reopen: 7.4 should be New again with a comment (state '$($i74.fields['System.State'])')."
        Assert-That ((Get-AdoItemByCheck $srv '6.2').fields['System.State'] -eq 'Closed' -and @((Get-AdoItemByCheck $srv '6.2').history | Where-Object { $_ -match 'counted in the item for check 6.1' }).Count -eq 1) 'ADO reopen: 6.2 is counted under 6.1 again and its item should close with that comment.'

        # Not verified: the data could not be read this time, which says nothing about the fix, so the item is left as it is
        $f5 = Get-RunFinding
        $f5 = Edit-Finding $f5 '7.4' @{ Status = 'Unavailable' }
        $run5 = Write-RunFolder 'ado-notverified' $f5 (Get-BaseSummary)
        $before = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run5 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and (Get-WriteLog $srv $before).Count -eq 0 -and $r.Information -match 'not verified \(left open\)') "ADO not verified: nothing may be written for a finding that could not be verified: $($r.Information)"
        Assert-That ((Get-AdoItemByCheck $srv '7.4').fields['System.State'] -eq 'New') 'ADO not verified: the item must stay open.'

        # a partial run (a Quick profile) cannot say that a missing finding is fixed
        $f6 = @((Get-RunFinding) | Where-Object { $_.Id -ne '11.2' })
        $quick = Get-BaseSummary
        $quick.Parameters.Profile = 'Quick'
        $run6 = Write-RunFolder 'ado-partial' $f6 $quick
        $before = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run6 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and (Get-WriteLog $srv $before).Count -eq 0 -and $r.Information -match 'missing from a partial run' -and $r.Information -match 'the run used -Profile Quick') "ADO partial run: a missing finding must not close its item in a Quick run: $($r.Information)"
        Assert-That ((Get-AdoItemByCheck $srv '11.2').fields['System.State'] -eq 'New') 'ADO partial run: the item for the missing finding must stay open.'
        $noSummary = Write-RunFolder 'ado-nosummary' $f6 $null
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $noSummary @{ Apply = $true; TenantKey = '5d2f7a1c' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Closed -eq 0 -and $r.Information -match 'no readable run-summary.json') "ADO no summary: without run-summary.json completeness is unknown and nothing may be closed as gone: $($r.Information)"
        $unreliable = Get-BaseSummary
        $unreliable.Outcome.Class = 'NOT RELIABLE'
        $run6b = Write-RunFolder 'ado-unreliable' $f6 $unreliable
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run6b @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Closed -eq 0 -and $r.Information -match 'the run outcome was NOT RELIABLE') "ADO unreliable run: a NOT RELIABLE run must not close anything as gone: $($r.Information)"

        # an item that a person removed is not reopened and not recreated
        (Get-AdoItemByCheck $srv '9.1').fields['System.State'] = 'Removed'
        $before = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run4 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and (Get-WriteLog $srv $before).Count -eq 0 -and $r.Information -match 'removed by a person' -and $srv.Item.Count -eq 6) "ADO removed: an item a person removed must be left alone: $($r.Information)"
    }
    finally { Close-MockServer $srv }

    # ================================================================== items the script must never touch
    $runD = Write-RunFolder 'ado-decoy' (Get-RunFinding) (Get-BaseSummary)
    $key91 = Get-ExpectedKey $TenantKeyOfRun '9.1' 'Agents that do not ask users to sign in up front'
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat; ContainsMode = 'Substring' }
    try {
        Add-AdoSeed $srv 900 'Untagged note' ''
        Add-AdoSeed $srv 901 'PPCS 9.1: Agents that do not ask users to sign in up front' "ppcs-governance-legacy; $key91"
        Add-AdoSeed $srv 902 'Tool tag but no key' 'ppcs-governance'
        Add-AdoSeed $srv 903 'Another tenant' 'ppcs-governance; ppcs-key-aaaaaaaa-9-1-12345678'
        Add-AdoSeed $srv 905 'PPCS 9.1: Agents that do not ask users to sign in up front' ''
        Add-AdoSeed $srv 906 'Ours, but its finding is gone' 'ppcs-governance; ppcs-key-5d2f7a1c-1-1-deadbeef'
        $srv.NextId = 1000
        $snapshot = @{}
        foreach ($k in $srv.Item.Keys) { $snapshot[$k] = ConvertTo-Json -InputObject $srv.Item[$k] -Depth 6 -Compress }
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runD @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and $r.Result.Closed -eq 1 -and $r.Result.Failed -eq 0) "ADO decoys: expected 5 created and the one item of ours closed, got $($r.Information)"
        foreach ($id in '900', '901', '902', '903', '905') {
            Assert-That ((ConvertTo-Json -InputObject $srv.Item[$id] -Depth 6 -Compress) -ceq $snapshot[$id]) "ADO decoys: the item $id does not carry the tool tag and our key, so it must not be changed."
        }
        Assert-That ($srv.Item['906'].fields['System.State'] -eq 'Closed') 'ADO decoys: an item with the tool tag and a key of this tenant whose finding is gone should be closed.'
        $written = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'PATCH' } | ForEach-Object { [int]($_.Path -replace '^.*/', '') })
        Assert-That (@($written | Where-Object { $_ -in 900, 901, 902, 903, 905 }).Count -eq 0) "ADO decoys: no write call may name a decoy (PATCH ids: $($written -join ', '))."
        Assert-That (@($srv.Item.Keys | Where-Object { [int]$_ -ge 1000 }).Count -eq 5) 'ADO decoys: the 5 new items should be created next to the decoys (a hand-made item with the same title is not adopted).'
        Assert-That (@($srv.Log | Where-Object { $_.Method -eq 'DELETE' }).Count -eq 0) 'ADO decoys: nothing may be deleted.'
    }
    finally { Close-MockServer $srv }

    # ================================================================== dry run, offline plan, -MaxChanges and -WhatIf
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $runA = Write-RunFolder 'ado-dry-a' (Get-RunFinding) (Get-BaseSummary)
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runA @{ Apply = $true })
        Assert-That ($r.Result.Created -eq 5) 'ADO dry run: the setup run should create 5 items.'
        $fDry = Get-RunFinding
        $fDry = Edit-Finding $fDry '7.4' @{ Status = 'Pass' }
        $fDry = Edit-Finding $fDry '9.1' @{ Value = 'Changed text' }
        $runB = Write-RunFolder 'ado-dry-b' $fDry (Get-BaseSummary)
        $before = $srv.Log.Count
        $snap = ConvertTo-Json -InputObject $srv.Item -Depth 8 -Compress
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runB @{ IncludeWarning = $true; MinimumSeverity = 'Medium' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.DryRun -and $r.Result.Created -eq 0 -and $r.Result.Updated -eq 0 -and $r.Result.Closed -eq 0) "ADO dry run: nothing may be done without -Apply: $($r.Information)"
        Assert-That ((Get-WriteLog $srv $before).Count -eq 0) 'ADO dry run: a dry run must make no write call.'
        Assert-That (@($srv.Log | Select-Object -Skip $before | Where-Object { $_.Kind -eq 'read' }).Count -ge 3) 'ADO dry run: with credentials the existing items are read, also in a dry run.'
        Assert-That ((ConvertTo-Json -InputObject $srv.Item -Depth 8 -Compress) -ceq $snap) 'ADO dry run: the project must be unchanged.'
        Assert-That ($r.Information -match 'DRY RUN' -and $r.Information -match 'read calls are made in a dry run too' -and $r.Information -match 'Plan: 1 create, 1 update, 1 close, 0 reopen, 3 unchanged \(6 items\)' -and $r.Information -match 'Dry run: nothing was written\. Run again with -Apply to publish these 3 changes') "ADO dry run: the plan or its summary is wrong: $($r.Information)"
        Assert-That ($r.Information -match '(?m)^\s+CREATE\s+3\.1\s+PPCS 3\.1: Default environment hardening' -and $r.Information -match '(?m)^\s+UPDATE\s+9\.1\s+PPCS 9\.1: Agents' -and $r.Information -match '(?m)^\s+CLOSE\s+7\.4\s+PPCS 7\.4: Apps not modified') "ADO dry run: there should be one line with the ID and title for each item that changes: $($r.Information)"
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runB @{ IncludeWarning = $true; MinimumSeverity = 'Medium'; Verbose = $true })
        Assert-That ($r.Information -match '(?m)^\s+SAME\s+6\.1\s' -and $r.Verbose -match 'POST /contoso/Governance/_apis/wit/wiql') 'ADO dry run: -Verbose lists the unchanged items and the calls.'
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runB @{ IncludeWarning = $true; MinimumSeverity = 'Medium'; Apply = $true })
        Assert-That ($r.Result.Created -eq 1 -and $r.Result.Updated -eq 1 -and $r.Result.Closed -eq 1 -and $r.Result.Planned.Create -eq 1 -and $r.Result.Planned.Update -eq 1 -and $r.Result.Planned.Close -eq 1) "ADO dry run: -Apply should do exactly what the plan said: $($r.Information)"

        # no credential: an offline plan, no request at all; with -Apply an error that names the variables
        $before = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Parameter (Get-AdoParameter $srv $runA)
        Assert-That ($r.Exit -eq 0 -and $srv.Log.Count -eq $before -and $r.Information -match 'offline plan' -and $r.Information -match 'Plan: 5 create') "ADO offline: without a credential the plan is made offline and no request is sent: $($r.Information)"
        $r = Invoke-Publisher -Server @($srv) -Parameter (Get-AdoParameter $srv $runA @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $srv.Log.Count -eq $before -and $r.Error -match 'PPCS_ADO_PAT' -and $r.Error -match 'PPCS_ADO_TOKEN') "ADO missing credential: -Apply must stop with a message that names the variables: exit $($r.Exit), $($r.Error)"
    }
    finally { Close-MockServer $srv }

    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $runM = Write-RunFolder 'ado-max' (Get-RunFinding) (Get-BaseSummary)
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runM @{ Apply = $true; MaxChanges = 3 })
        Assert-That ($r.Exit -eq 1 -and (Get-WriteLog $srv).Count -eq 0 -and $srv.Item.Count -eq 0 -and $r.Error -match 'The plan has 5 changes, more than -MaxChanges 3\. Nothing was written\.' -and $r.Error -match 'MaxChanges 5') "ADO MaxChanges: a plan over the cap must stop before the first write: exit $($r.Exit), $($r.Error)"
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runM @{ MaxChanges = 3 })
        Assert-That ($r.Exit -eq 0 -and $r.Information -match 'would stop before it wrote anything') 'ADO MaxChanges: a dry run says that -Apply would stop.'
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runM @{ Apply = $true; WhatIf = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.WhatIf -eq 5 -and $r.Result.Created -eq 0 -and (Get-WriteLog $srv).Count -eq 0 -and $srv.Item.Count -eq 0) "ADO WhatIf: -Apply -WhatIf must write nothing: $($r.Information)"
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runM @{ Apply = $true; MaxChanges = 5 })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5) 'ADO MaxChanges: a plan exactly at the cap is published.'
    }
    finally { Close-MockServer $srv }

    # ================================================================== throttling, redirects, refused credentials, timeouts
    $runT = Write-RunFolder 'ado-throttle' (Get-RunFinding) (Get-BaseSummary)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*wiql*'; Status = 429; Header = @('Retry-After: 1'); Body = '{"message":"TF400733: The request has been canceled: Request was blocked due to exceeding usage of resource Work Item Tracking."}'; Times = 1 })
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*/workitems/*'; Status = 503; Header = @('Retry-After: 1'); Body = '{"message":"Service Unavailable"}'; Times = 1 })
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT @{ Apply = $true })
        $wiql = @($srv.Log | Where-Object { $_.Path -like '*wiql*' })
        $posts = @($srv.Log | Where-Object { $_.Method -eq 'POST' -and $_.Path -like '*/workitems/*' })
        Assert-That ($r.Exit -eq 1 -and $r.Result.Created -eq 4 -and $r.Result.Failed -eq 1 -and $wiql.Count -eq 2 -and $wiql[0].Status -eq 429) "ADO 429: the throttled query should be retried and the run should go on: $($r.Information)"
        Assert-That (($wiql[1].Time - $wiql[0].Time).TotalSeconds -ge 0.9) "ADO 429: the retry must wait for Retry-After: 1 (waited $([math]::Round(($wiql[1].Time - $wiql[0].Time).TotalSeconds, 2)) s)."
        Assert-That ($posts.Count -eq 5 -and $posts[0].Status -eq 503 -and $srv.Item.Count -eq 4 -and $r.Information -match 'The request was not repeated' -and $r.Information -match 'Try:\s+Run again') "ADO 503 on a create: it may have been done already, so it is reported and not repeated (a repeat could make the item twice): $($r.Information)"
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 1 -and $r.Result.Planned.Unchanged -eq 4 -and $srv.Item.Count -eq 5) "ADO 503 on a create: the next run finds the four items by their key and creates only the missing one: $($r.Information)"

        # a read and an update do no harm twice, so HTTP 503 is repeated after Retry-After
        $runT2 = Write-RunFolder 'ado-throttle-update' (Edit-Finding (Get-RunFinding) '9.1' @{ Value = 'A changed text' }) (Get-BaseSummary)
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*wiql*'; Status = 503; Header = @('Retry-After: 1'); Body = '{"message":"Service Unavailable"}'; Times = 1 })
        [void]$srv.Inject.Add(@{ Method = 'PATCH'; Match = '*/workitems/*'; Status = 503; Header = @('Retry-After: 1'); Body = '{"message":"Service Unavailable"}'; Times = 1 })
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT2 @{ Apply = $true })
        $wiql2 = @($srv.Log | Select-Object -Skip $n0 | Where-Object { $_.Path -like '*wiql*' })
        $patches = @($srv.Log | Select-Object -Skip $n0 | Where-Object { $_.Method -eq 'PATCH' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Updated -eq 1 -and $wiql2.Count -eq 2 -and $wiql2[0].Status -eq 503 -and $patches.Count -eq 2 -and $patches[0].Status -eq 503 -and $patches[1].Status -eq 200 -and ($patches[1].Time - $patches[0].Time).TotalSeconds -ge 0.9) "ADO 503 on a read and on an update: both are repeated after Retry-After: $($r.Information)"

        # Retry-After on a good answer slows the next request down (Azure DevOps rate limits)
        $srv.Inject.Clear()
        [void]$srv.Inject.Add(@{ Method = 'GET'; Match = '*/states'; Status = 200; Header = @('Retry-After: 2'); Body = '{"count":4,"value":[{"name":"New","category":"Proposed"},{"name":"Active","category":"InProgress"},{"name":"Closed","category":"Completed"},{"name":"Removed","category":"Removed"}]}'; Times = 1 })
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT)
        $calls = @($srv.Log | Select-Object -Skip $n0)
        Assert-That ($r.Exit -eq 0 -and $calls.Count -ge 2 -and $calls[0].Path -like '*/states' -and ($calls[1].Time - $calls[0].Time).TotalSeconds -ge 1.9) "ADO Retry-After on a good answer: the next request must wait for it (waited $([math]::Round(($calls[1].Time - $calls[0].Time).TotalSeconds, 2)) s)."

        # a service that keeps throttling: four retries, then a clear error, and nothing written
        $srv.Inject.Clear()
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*wiql*'; Status = 429; Header = @('Retry-After: 1'); Body = '{"message":"too many requests"}'; Times = 20 })
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'kept doing so after 4 retries' -and @($srv.Log | Select-Object -Skip $n0 | Where-Object { $_.Path -like '*wiql*' }).Count -eq 5 -and $r.Seconds -ge 3.9 -and (Get-WriteLog $srv $n0).Count -eq 0) "ADO 429 forever: expected 5 attempts, a clear error and no write: exit $($r.Exit), $($r.Error)"
    }
    finally { Close-MockServer $srv }

    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    $evil = Open-MockServer 'Other'
    try {
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*wiql*'; Status = 302; Header = @("Location: http://localhost:$($evil.Port)/steal"); Body = ''; Times = 5 })
        $r = Invoke-Publisher -Server @($srv, $evil) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $evil.Log.Count -eq 0 -and $r.Error -match 'redirect was not followed' -and $r.Error -match 'no credential was sent' -and (Get-WriteLog $srv).Count -eq 0) "Redirect to another host: it must not be followed, so the other host sees no request and no Authorization header: exit $($r.Exit), requests at the other host $($evil.Log.Count), $($r.Error)"
        $srv.Inject.Clear()
        [void]$srv.Inject.Add(@{ Method = '*'; Match = '*'; Status = 303; Header = @('Location: /_signin?realm=dev.azure.com'); Body = ''; Times = 5 })
        $r = Invoke-Publisher -Server @($srv, $evil) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT)
        Assert-That ($r.Exit -eq 1 -and $evil.Log.Count -eq 0 -and $r.Error -match 'redirect was not followed' -and $r.Error -match 'sign-in page') "Redirect to a sign-in page: not followed, and the message says what it usually means: $($r.Error)"
    }
    finally { Close-MockServer $srv; Close-MockServer $evil }

    # a credential that is refused says what is needed
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $WrongPat } -Parameter (Get-AdoParameter $srv $runT @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'did not accept the credential \(HTTP 401' -and $r.Error -match 'PPCS_ADO_PAT' -and (Get-WriteLog $srv).Count -eq 0) "ADO 401: the error should say that the credential was not accepted and name the variable: $($r.Error)"
        $srv.Setting.AuthFailure = 'Html'
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $WrongPat } -Parameter (Get-AdoParameter $srv $runT @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'web page instead of data' -and $r.Error -match 'credential was not accepted') "ADO sign-in page (HTTP 203): the error should say that the credential was probably not accepted: $($r.Error)"
        $srv.Setting.AuthFailure = 'Json'
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*wiql*'; Status = 403; Body = '{"message":"TF401444: Please sign-in at least once as a member of the project."}'; Times = 1 })
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'refused the request \(HTTP 403' -and $r.Error -match 'Work Items: Read & write \(vso\.work_write\)' -and $r.Error -match 'Work Items: Read \(vso\.work\)' -and $r.Error -match 'Create tag definition' -and $r.Error -match 'Edit work items in this node') "ADO 403: the error should name the scope and the permissions: $($r.Error)"
        $srv.Inject.Clear()
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*/workitems/*'; Status = 403; Body = '{"message":"TF401027: You need the Create tag definition permission."}'; Times = 1 })
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Result.Failed -eq 1 -and $r.Result.Created -eq 0 -and $r.Information -match 'The service refused the credential, so the run stopped' -and $srv.Item.Count -eq 0) "ADO 403 on a create: the run must stop at the first refusal: created $($r.Result.Created), failed $($r.Result.Failed), $($r.Information)"
    }
    finally { Close-MockServer $srv }

    # a secret that a server echoes back never reaches the output (the PAT, its Base64 form and the Authorization header are all removed)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat; EchoAuth = $true }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT @{ Apply = $true; Verbose = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Result.Failed -eq 5 -and $r.Text -match '\*\*\*') "ADO echo: five creates should fail with the secret replaced by ***: failed $($r.Result.Failed), $($r.Text)"
    }
    finally { Close-MockServer $srv }

    # a request that is not answered ends at the time limit; nothing listening is an error too
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*wiql*'; Status = 200; Body = ''; Times = 1; Hang = $true })
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runT @{ Apply = $true; TimeoutSec = 5 })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'did not answer within 5 seconds' -and $r.Seconds -ge 4.5 -and $r.Seconds -lt 30 -and (Get-WriteLog $srv).Count -eq 0) "ADO timeout: a request that is not answered should end after -TimeoutSec: exit $($r.Exit), $([math]::Round($r.Seconds, 1)) s, $($r.Error)"
    }
    finally { Close-MockServer $srv }
    $dead = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    $deadPort = $dead.Port
    Close-MockServer $dead
    $r = Invoke-Publisher -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter @{ RunFolder = $runT; Target = 'AzureDevOps'; OrganizationUrl = "http://127.0.0.1:$deadPort/contoso"; Project = 'Governance'; Apply = $true; PassThru = $true }
    Assert-That ($r.Exit -eq 1 -and $r.Error -match 'There was no answer from 127\.0\.0\.1') "Nothing listening: the error should say that there was no answer: $($r.Error)"

    # ================================================================== hostile finding text, in all three formats
    function Test-AdfNode {
        param($Node, [System.Collections.ArrayList]$Problem, [System.Collections.ArrayList]$TextOut, [hashtable]$Count, [string[]]$AllowedLink)
        $allowed = 'doc', 'paragraph', 'text', 'hardBreak', 'bulletList', 'listItem'
        if ($Node.type -notin $allowed) { [void]$Problem.Add("node type '$($Node.type)'") }
        if ($Node.type -eq 'doc') { $Count.Doc++ }
        if ($Node.type -eq 'text') {
            if (-not [string]$Node.text) { [void]$Problem.Add('an empty text node') }
            [void]$TextOut.Add([string]$Node.text)
            foreach ($m in @($Node.marks)) {
                if ($null -eq $m) { continue }
                if ($m.type -notin 'strong', 'link') { [void]$Problem.Add("mark '$($m.type)'") }
                if ($m.type -eq 'link') {
                    $href = [string]$m.attrs.href
                    if (@($AllowedLink | Where-Object { $href.StartsWith($_) }).Count -eq 0) { [void]$Problem.Add("a link to '$href'") }
                }
            }
        }
        foreach ($c in @($Node.content)) { if ($null -ne $c) { Test-AdfNode $c $Problem $TextOut $Count $AllowedLink } }
    }

    $runH = Write-RunFolder 'hostile' (Get-RunFinding) (Get-BaseSummary)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runH @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and $r.Information -match '1 text field was shortened') "ADO hostile: the run should succeed and say that one field was shortened: $($r.Information)"
        $c46 = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Body -like '*PPCS 4.6:*' })[0]
        $d46 = [string](Get-PatchValue $c46 'System.Description')
        $stripped = [regex]::Replace($d46, "</?(?:p|b|ul|li|small|br)>|</a>|<a href='https://learn\.microsoft\.com/[^'<>]*'>", '')
        Assert-That ($stripped -notmatch '[<>]') "ADO hostile: after the markup the script writes, no < or > may remain (hostile text must be encoded): $stripped"
        Assert-That ($d46 -match '&lt;script&gt;alert\(1\)&lt;/script&gt;' -and $d46 -match '&lt;img src=x onerror=alert\(2\)&gt;') 'ADO hostile: the HTML in a finding must appear as encoded text.'
        Assert-That ($d46 -notmatch "[\u202E\u0007\u001B\u200B]") 'ADO hostile: bidirectional, control, escape and zero-width characters must be removed.'
        foreach ($m in [regex]::Matches($d46, "href='([^']*)'")) { Assert-That ($m.Groups[1].Value.StartsWith('https://learn.microsoft.com/')) "ADO hostile: a link may only point to Microsoft Learn: $($m.Groups[1].Value)" }
        Assert-That (([string](Get-PatchValue $c46 'System.Title')).Length -le 255) 'ADO hostile: a title is at most 255 characters.'
        $d112 = [string](Get-PatchValue (@(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Body -like '*PPCS 11.2:*' })[0]) 'System.Description')
        Assert-That ($d112.Length -lt 20000 -and $d112 -match 'finding text\. \(shortened; the full text is in findings\.json\)') "ADO hostile: a very long text is cut at the end of a sentence and says so (length $($d112.Length))."
    }
    finally { Close-MockServer $srv }

    $srv = Open-MockServer 'Jira' @{ Edition = 'Cloud'; User = $JiraUser; Token = $JiraToken; Project = 'GOV' }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_JIRA_USER = $JiraUser; PPCS_JIRA_TOKEN = $JiraToken } -Parameter (Get-JiraParameter $srv $runH @{ Apply = $true; ReportUrl = 'https://reports.contoso.example/ppcs/latest' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5) "Jira Cloud hostile: the run should create 5 issues: $($r.Information)"
        foreach ($c in @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Path -like '*/issue' })) {
            $doc = ($c.Body | ConvertFrom-Json).fields.description
            $problem = New-Object System.Collections.ArrayList
            $texts = New-Object System.Collections.ArrayList
            $count = @{ Doc = 0 }
            Test-AdfNode $doc $problem $texts $count @('https://learn.microsoft.com/', 'https://reports.contoso.example/ppcs/latest')
            Assert-That ($problem.Count -eq 0 -and $count.Doc -eq 1 -and $doc.version -eq 1) "Jira Cloud hostile: the description must be built from document nodes only ($($problem -join '; '); doc nodes $($count.Doc))."
            if ($c.Body -like '*PPCS 4.6:*') {
                $joined = $texts -join "`n"
                Assert-That ($joined.Contains('<script>alert(1)</script>') -and $joined.Contains('{"type":"doc","version":1}') -and $joined.Contains('[~admin]')) 'Jira Cloud hostile: markup and document JSON in a finding must be plain text inside text nodes.'
                Assert-That ($joined -notmatch "[\u202E\u0007\u001B\u200B]") 'Jira Cloud hostile: bidirectional and control characters must be removed.'
            }
            if ($c.Body -like '*PPCS 11.2:*') {
                Assert-That ((($texts -join '').Length) -lt 30000 -and ($texts -join '').Contains('(shortened; the full text is in findings.json)')) 'Jira Cloud hostile: a very long text must be cut below the Jira limit and say so.'
            }
            Assert-That ($c.Body.Contains('https://reports.contoso.example/ppcs/latest')) 'Jira Cloud: -ReportUrl should be linked in the description.'
        }
    }
    finally { Close-MockServer $srv }

    $srv = Open-MockServer 'Jira' @{ Edition = 'DataCenter'; Pat = $JiraPat; Project = 'GOV'; Context = '/jira' }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_JIRA_PAT = $JiraPat } -Parameter (Get-JiraParameter $srv $runH @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5) "Jira Data Center hostile: the run should create 5 issues: $($r.Information)"
        $wiki = [string]((@(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Body -like '*PPCS 4.6:*' })[0].Body | ConvertFrom-Json).fields.description)
        Assert-That ($wiki.Contains('\[\~admin\]') -and $wiki.Contains('\{code\}') -and $wiki.Contains('\!http://evil.example/p.png\!') -and $wiki.Contains('\*bold\*') -and $wiki.Contains('DOMAIN/user')) "Jira Data Center hostile: wiki markup in a finding must be escaped: $wiki"
        $noLinks = [regex]::Replace($wiki, '\[[^\[\]|]*\|https://learn\.microsoft\.com/[^\[\]|]*\]', '')
        Assert-That ($noLinks -notmatch '(?<!\\)[\[\]{}!|]') "Jira Data Center hostile: no wiki markup character may be left unescaped outside the links the script writes: $noLinks"
        Assert-That ($wiki -notmatch "[\u202E\u0007\u001B\u200B]") 'Jira Data Center hostile: bidirectional and control characters must be removed.'
    }
    finally { Close-MockServer $srv }

    # ================================================================== a run folder made with -Redact is published as it is
    $fR = Get-BaseFinding
    $fR = Edit-Finding $fR '9.1' @{ Value = 'Agent 001 in Environment 001 (owner User 001) does not ask for sign-in' }
    $sumR = Get-BaseSummary
    $sumR.Tenant = '40000000-0000-0000-0000-000000000001'
    $sumR.Redacted = $true
    $runR = Write-RunFolder 'redacted' $fR $sumR
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        # a dry run reports the pseudonym and says what to do; -Apply refuses to go on without -TenantKey (two redacted tenants would share every key)
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runR)
        Assert-That ($r.Exit -eq 0 -and $r.Information -match 'redacted' -and $r.Information -match 'tenant key 40000000' -and $r.Information -match 'a pseudonym that every redacted run shares' -and $r.Information -match '-Apply needs -TenantKey') "Redacted run: a dry run reports the pseudonymous tenant and what to do: $($r.Information)"
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runR @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and (Get-WriteLog $srv).Count -eq 0 -and $srv.Item.Count -eq 0 -and $r.Error -match 'a pseudonym that every redacted run shares' -and $r.Error -match 'Pass -TenantKey') "Redacted run: -Apply without -TenantKey must stop before any write: $($r.Error)"
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runR @{ Apply = $true; TenantKey = 'contoso' })
        $i91 = Get-AdoItemByCheck $srv '9.1'
        $contosoKey = Get-ExpectedKey 'contoso' '9.1' 'Agents that do not ask users to sign in up front'
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and $r.Information -notmatch 'a pseudonym that every redacted run shares' -and @($srv.Item.Values | Where-Object { [string]$_.fields['System.Tags'] -like "*$contosoKey*" }).Count -eq 1) "Redacted run: -TenantKey gives the items their own key, so two tenants can share a project: $($r.Information)"
        Assert-That ([string]$i91.fields['System.Description'] -like '*Agent 001 in Environment 001 (owner User 001)*') 'Redacted run: the text of the folder is published as it is (the pseudonyms).'
    }
    finally { Close-MockServer $srv }

    # ================================================================== findings.json that is malformed, empty or odd, and addresses that are refused: a clear message before any request
    $bad = @(
        @{ Name = 'malformed'; Raw = '{"Id": "9.1", '; Match = 'findings\.json is not valid JSON' }
        @{ Name = 'blank'; Raw = '   '; Match = 'findings\.json is empty' }
        @{ Name = 'empty-array'; Raw = '[]'; Match = 'findings\.json holds no findings' }
        @{ Name = 'not-objects'; Raw = '[1, 2]'; Match = 'Entry 1 of findings\.json is not an object' }
        @{ Name = 'no-id'; Raw = '[{"Title":"x","Status":"Fail","Severity":"High"}]'; Match = 'Entry 1 of findings\.json has no Id or no Title' }
        @{ Name = 'bad-id'; Raw = '[{"Id":"<script>","Title":"x","Status":"Fail"}]'; Match = 'has an Id that is not a check ID' }
    )
    foreach ($b in $bad) {
        $dir = Write-RunFolder "bad-$($b.Name)" @() (Get-BaseSummary) -RawFindings $b.Raw
        $r = Invoke-Publisher -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter @{ RunFolder = $dir; Target = 'AzureDevOps'; OrganizationUrl = 'http://127.0.0.1:1/contoso'; Project = 'Governance'; Apply = $true; PassThru = $true }
        Assert-That ($r.Exit -eq 1 -and $r.Error -match $b.Match -and $r.Error -match 'Try:') "Bad findings.json ($($b.Name)): expected a clear message matching '$($b.Match)' with a Try line, got exit $($r.Exit): $($r.Error)"
    }
    $r = Invoke-Publisher -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter @{ RunFolder = (Join-Path $work 'nowhere'); Target = 'AzureDevOps'; OrganizationUrl = 'http://127.0.0.1:1/contoso'; Project = 'Governance'; PassThru = $true }
    Assert-That ($r.Exit -eq 1 -and $r.Error -match 'The run folder was not found') "A missing run folder should be reported: $($r.Error)"
    $emptyDir = Join-Path $work 'empty-folder'
    New-Item -ItemType Directory -Force -Path $emptyDir | Out-Null
    $r = Invoke-Publisher -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter @{ RunFolder = $emptyDir; Target = 'AzureDevOps'; OrganizationUrl = 'http://127.0.0.1:1/contoso'; Project = 'Governance'; PassThru = $true }
    Assert-That ($r.Exit -eq 1 -and $r.Error -match 'has no findings\.json') "A folder without findings.json should be reported: $($r.Error)"
    # odd but valid: a byte order mark, a single object instead of a list, a status the script does not know, a folder that holds runs
    $oneDir = Write-RunFolder 'one-object' @() (Get-BaseSummary) -RawFindings (ConvertTo-Json -InputObject (Get-BaseFinding)[0] -Depth 6)
    $r = Invoke-Publisher -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter @{ RunFolder = $oneDir; Target = 'AzureDevOps'; OrganizationUrl = 'http://127.0.0.1:1/contoso'; Project = 'Governance'; PassThru = $true }
    Assert-That ($r.Exit -eq 1 -and $r.Error -match 'There was no answer from 127\.0\.0\.1') 'A findings.json that holds one object (not a list) is read; the script then goes on to the tracker.'
    $weird = Get-BaseFinding
    $weird = Edit-Finding $weird '9.1' @{ Status = 'Weird' }
    $weirdDir = Write-RunFolder 'weird-status' $weird (Get-BaseSummary)
    $bomText = [System.IO.File]::ReadAllText((Join-Path $weirdDir 'findings.json'))
    [System.IO.File]::WriteAllText((Join-Path $weirdDir 'findings.json'), $bomText, (New-Object System.Text.UTF8Encoding($true)))
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $weirdDir @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 4 -and (Get-AdoTag $srv '9.1').Count -eq 0) "A findings.json with a byte order mark and a status the script does not know (read as Not verified) should still publish the others: $($r.Information)"
    }
    finally { Close-MockServer $srv }
    $tenantDir = Join-Path $work 'tenant-folder'
    foreach ($stamp in '20261101-100000', '20261214-100000') {
        $d = Join-Path $tenantDir "PPCS-Review-$stamp"
        New-Item -ItemType Directory -Force -Path $d | Out-Null
        [System.IO.File]::Copy((Join-Path $runA 'findings.json'), (Join-Path $d 'findings.json'), $true)
        [System.IO.File]::Copy((Join-Path $runA 'run-summary.json'), (Join-Path $d 'run-summary.json'), $true)
    }
    $r = Invoke-Publisher -Parameter @{ RunFolder = $tenantDir; Target = 'AzureDevOps'; OrganizationUrl = 'http://127.0.0.1:1/contoso'; Project = 'Governance'; PassThru = $true }
    Assert-That ($r.Exit -eq 0 -and $r.Information -match 'Run:\s+PPCS-Review-20261214-100000' -and $r.Result.Planned.Create -eq 5) "A folder that holds several runs should use the latest one: $($r.Information)"
    $refused = @(
        @{ Name = 'user in the address'; Parameter = @{ Target = 'AzureDevOps'; OrganizationUrl = 'https://user:secret@dev.azure.com/contoso'; Project = 'Governance' }; Match = 'must not contain a user name' }
        @{ Name = 'project in the address'; Parameter = @{ Target = 'AzureDevOps'; OrganizationUrl = 'https://dev.azure.com/contoso/Governance'; Project = 'Governance' }; Match = 'with no project in it' }
        @{ Name = 'query string'; Parameter = @{ Target = 'AzureDevOps'; OrganizationUrl = 'https://dev.azure.com/contoso?x=1'; Project = 'Governance' }; Match = 'must not have a query string' }
        @{ Name = 'no project'; Parameter = @{ Target = 'AzureDevOps'; OrganizationUrl = 'https://dev.azure.com/contoso' }; Match = '-Project is required' }
        @{ Name = 'ftp'; Parameter = @{ Target = 'Jira'; SiteUrl = 'ftp://jira.contoso.example'; ProjectKey = 'GOV' }; Match = 'must be an https address' }
        @{ Name = 'Jira key'; Parameter = @{ Target = 'Jira'; SiteUrl = 'https://contoso.atlassian.net'; ProjectKey = 'g o v' }; Match = 'is not a Jira project key' }
        @{ Name = 'report url'; Parameter = @{ Target = 'AzureDevOps'; OrganizationUrl = 'https://dev.azure.com/contoso'; Project = 'Governance'; ReportUrl = 'http://reports.example' }; Match = '-ReportUrl is not an https address' }
        @{ Name = 'tenant key'; Parameter = @{ Target = 'AzureDevOps'; OrganizationUrl = 'https://dev.azure.com/contoso'; Project = 'Governance'; TenantKey = 'Bad Key!' }; Match = '-TenantKey must be 1 to 24 letters or digits' }
        @{ Name = 'no target'; Parameter = @{}; Match = 'No target was chosen' }
    )
    foreach ($c in $refused) {
        $p = @{ RunFolder = $runA; PassThru = $true }
        foreach ($k in $c.Parameter.Keys) { $p[$k] = $c.Parameter[$k] }
        $r = Invoke-Publisher -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter $p
        Assert-That ($r.Exit -eq 1 -and $r.Error -match $c.Match -and $r.Error -notmatch 'secret') "Refused input ($($c.Name)): expected a message matching '$($c.Match)', got exit $($r.Exit): $($r.Error)"
    }

    # https is enforced for a real run: the test seam is only in the test's own session, so a real process and a run without the seam both refuse http
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -NoSeam -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runA @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'must be an https address \(it uses http\)' -and $srv.Log.Count -eq 0 -and -not $srv.Listener.Pending()) "https: without the test seam an http address must be refused before any request: $($r.Error)"
        $saved = $env:PPCS_ADO_PAT
        $env:PPCS_ADO_PAT = $AdoPat
        try { $child = (& $pwshExe -NoProfile -File $ScriptPath -RunFolder $runA -Target AzureDevOps -OrganizationUrl "http://127.0.0.1:$($srv.Port)/contoso" -Project Governance -Apply 2>&1 | Out-String); $childExit = $LASTEXITCODE }
        finally { $env:PPCS_ADO_PAT = $saved }
        Assert-That ($childExit -eq 1 -and $child -match 'must be an https address' -and $child -notmatch [regex]::Escape($AdoPat) -and $srv.Log.Count -eq 0 -and -not $srv.Listener.Pending()) "https: a real process (pwsh -File) must refuse an http address and send nothing: exit $childExit, $child"
        # the real process, no credential, a real https address: an offline plan on the console, exit code 0
        $env:PPCS_ADO_PAT = $null
        $child = (& $pwshExe -NoProfile -File $ScriptPath $runA -Target AzureDevOps -OrganizationUrl 'https://dev.azure.com/contoso' -Project Governance 2>&1 | Out-String)
        $childExit = $LASTEXITCODE
        $env:PPCS_ADO_PAT = $saved
        Assert-That ($childExit -eq 0 -and $child -match 'DRY RUN' -and $child -match 'offline plan' -and $child -match '(?m)^\s+CREATE\s+7\.4\s' -and $child -match 'Dry run: nothing was written') "A real process without a credential should print the offline plan to the console and exit with 0: exit $childExit, $child"
        $child = (& $pwshExe -NoProfile -File $ScriptPath $runA -Target AzureDevOps -OrganizationUrl 'https://dev.azure.com/contoso' -Project Governance -Apply 2>&1 | Out-String)
        Assert-That ($LASTEXITCODE -eq 1 -and $child -match 'No Azure DevOps credential was found' -and $child -match 'PPCS_ADO_PAT') "A real process with -Apply and no credential should say which variable to set and exit with 1: $child"
    }
    finally { Close-MockServer $srv }

    # ================================================================== Jira Cloud: create, rerun, update, close, reopen (page tokens, transitions, Atlassian Document Format)
    function Get-JiraIssueByCheck {
        param($Srv, [string]$Id)
        foreach ($k in @($Srv.Item.Keys)) {
            $i = $Srv.Item[$k]
            if ([string]$i.fields['summary'] -like "PPCS ${Id}:*" -and @($i.fields['labels']) -contains 'ppcs-governance') { return $i }
        }
        return $null
    }
    function Get-JiraCommentText {
        param($Issue)
        return (@($Issue.comment | ForEach-Object { if ($_ -is [string]) { $_ } else { ConvertTo-Json -InputObject $_ -Depth 20 -Compress } }) -join ' | ')
    }

    $assignFile = Join-Path $work 'assign.json'
    [System.IO.File]::WriteAllText($assignFile, '{ "Environment admin": "5b10a2844c20165700ede21g", "Nobody": "x" }')
    $srv = Open-MockServer 'Jira' @{ Edition = 'Cloud'; User = $JiraUser; Token = $JiraToken; Project = 'GOV'; PageSize = 2; RequireResolution = $true }
    $jiraEnv = @{ PPCS_JIRA_USER = $JiraUser; PPCS_JIRA_TOKEN = $JiraToken }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true; Assign = $assignFile; Tag = @('q4', 'governance team') })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and $r.Result.Failed -eq 0 -and $srv.Item.Count -eq 5 -and $srv.Error.Count -eq 0) "Jira Cloud create: expected 5 issues, got exit $($r.Exit), created $($r.Result.Created): $($r.Text) $($srv.Error -join '; ')"
        Assert-That (@($srv.Log | Where-Object { $_.Auth -ne "Basic $JiraBasicBase64" }).Count -eq 0) 'Jira Cloud: every request should carry the Basic header made from the account email and the API token.'
        $labels74 = @((Get-JiraIssueByCheck $srv '7.4').fields['labels'])
        Assert-That ($labels74 -contains (Get-ExpectedKey $TenantKeyOfRun '7.4' 'Apps not modified for over 365 days') -and $labels74 -contains 'ppcs-severity-critical' -and $labels74 -contains 'q4' -and $labels74 -contains 'governance-team' -and $labels74 -contains 'ppcs-owner-governance-lead') "Jira Cloud create: the labels are wrong: $($labels74 -join ', ')"
        Assert-That ((Get-JiraIssueByCheck $srv '7.4').fields['priority'].name -eq 'Highest' -and (Get-JiraIssueByCheck $srv '9.1').fields['priority'].name -eq 'High') 'Jira Cloud create: Critical is Highest and High is High, as in the CSV hand-off.'
        Assert-That ((Get-JiraIssueByCheck $srv '6.1').fields['assignee'].accountId -eq '5b10a2844c20165700ede21g' -and -not (Get-JiraIssueByCheck $srv '7.4').fields.Contains('assignee')) 'Jira Cloud create: the -Assign file assigns by owner role, and only for a role it names.'
        Assert-That ($r.Information -match 'names 1 role that no open finding has') 'Jira Cloud create: a role in the -Assign file that no finding has should be noted.'
        Assert-That (@($srv.Log | Where-Object { $_.Path -eq '/rest/api/3/issue' -and $_.Method -eq 'POST' }).Count -eq 5) 'Jira Cloud create: five POST /rest/api/3/issue calls.'

        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true; Assign = $assignFile; Tag = @('q4', 'governance team') })
        $searches = @($srv.Log | Select-Object -Skip $n0 | Where-Object { $_.Path -like '*/search/jql' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Planned.Unchanged -eq 5 -and (Get-WriteLog $srv $n0).Count -eq 0 -and $srv.Item.Count -eq 5) "Jira Cloud rerun: a rerun must find its 5 issues and write nothing: $($r.Information)"
        Assert-That ($searches.Count -eq 3 -and ($searches[1].Body | ConvertFrom-Json).nextPageToken -and -not ($searches[0].Body | ConvertFrom-Json).PSObject.Properties['nextPageToken'] -and $searches[0].Body -notlike '*startAt*') "Jira Cloud rerun: five issues at two a page should take three search/jql calls that follow nextPageToken, with no startAt (calls: $($searches.Count))."

        $i74 = Get-JiraIssueByCheck $srv '7.4'
        $i74.fields['labels'] = @($i74.fields['labels']) + 'triaged'
        $f2 = Get-RunFinding
        $f2 = Edit-Finding $f2 '7.4' @{ Severity = 'High' }
        $f2 = Edit-Finding $f2 '9.1' @{ Value = '4 of 12 agents do not ask for sign-in' }
        $run2j = Write-RunFolder 'jira-update' $f2 (Get-BaseSummary)
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run2j @{ Apply = $true; Assign = $assignFile; Tag = @('q4', 'governance team') })
        $labels74 = @((Get-JiraIssueByCheck $srv '7.4').fields['labels'])
        Assert-That ($r.Exit -eq 0 -and $r.Result.Updated -eq 2 -and $r.Result.Planned.Unchanged -eq 3) "Jira Cloud update: expected 2 updates, got $($r.Information)"
        Assert-That ($labels74 -contains 'triaged' -and $labels74 -contains 'ppcs-severity-high' -and $labels74 -notcontains 'ppcs-severity-critical' -and $labels74 -contains 'ppcs-governance') "Jira Cloud update: labels are changed with add and remove, and the person's label stays: $($labels74 -join ', ')"
        Assert-That ((Get-JiraIssueByCheck $srv '7.4').fields['priority'].name -eq 'High' -and (Get-JiraCommentText (Get-JiraIssueByCheck $srv '7.4')) -match 'severity changed from Critical to High') 'Jira Cloud update: the priority follows the severity and a severity change gets a comment.'
        $put = @(Get-WriteLog $srv $n0 | Where-Object { $_.Method -eq 'PUT' -and $_.Body -like '*severity-high*' })[0]
        Assert-That ($null -ne $put -and ($put.Body | ConvertFrom-Json).update.labels.Count -ge 2) 'Jira Cloud update: the labels are changed with update.labels add and remove operations, not replaced.'

        $f3 = Get-RunFinding
        $f3 = Edit-Finding $f3 '7.4' @{ Status = 'Pass' }
        $f3 = Edit-Finding $f3 '4.6' @{ Status = 'Accepted'; AcceptedFrom = 'Fail'; AcceptedExpires = '2027-03-31' }
        $f3 = Edit-Finding $f3 '6.1' @{ Status = 'Pass' }
        $f3 = @($f3 | Where-Object { $_.Id -ne '9.1' })
        $run3j = Write-RunFolder 'jira-close' $f3 (Get-BaseSummary)
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run3j @{ Apply = $true; Assign = $assignFile; Tag = @('q4', 'governance team') })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Closed -eq 4 -and $r.Result.Created -eq 1 -and $srv.Item.Count -eq 6) "Jira Cloud close: expected 4 closed and 6.2 created, got $($r.Information)"
        foreach ($id in '7.4', '9.1', '4.6', '6.1') { Assert-That ((Get-JiraIssueByCheck $srv $id).status -eq 'Done') "Jira Cloud close: the issue for $id should be Done (the transition to the Done category)." }
        $tr = @(Get-WriteLog $srv $n0 | Where-Object { $_.Path -like '*/transitions' })
        Assert-That ($tr.Count -eq 4 -and @($tr | Where-Object { ($_.Body | ConvertFrom-Json).fields.resolution.name -ne 'Done' }).Count -eq 0) 'Jira Cloud close: a transition that asks for a resolution gets -Resolution (Done).'
        Assert-That (@($srv.Log | Select-Object -Skip $n0 | Where-Object { $_.Path -like '*/transitions' -and $_.Method -eq 'GET' -and $_.Query -like '*expand=transitions.fields*' }).Count -eq 4) 'Jira Cloud close: the transitions of each issue are read with expand=transitions.fields.'
        Assert-That ((Get-JiraCommentText (Get-JiraIssueByCheck $srv '4.6')) -match 'accepted risk until 2027-03-31') 'Jira Cloud close: the comment (a document) says that the risk is accepted until its expiry.'

        $run4j = Write-RunFolder 'jira-reopen' (Get-RunFinding) (Get-BaseSummary)
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run4j @{ Apply = $true; Assign = $assignFile; Tag = @('q4', 'governance team') })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Reopened -eq 4 -and $r.Result.Closed -eq 1 -and $r.Result.Created -eq 0 -and $srv.Item.Count -eq 6) "Jira Cloud reopen: a regression must reopen the issue and not create another: $($r.Information)"
        Assert-That ((Get-JiraIssueByCheck $srv '7.4').status -eq 'To Do' -and (Get-JiraCommentText (Get-JiraIssueByCheck $srv '7.4')) -match 'Reopened by GOVerview') 'Jira Cloud reopen: 7.4 should be To Do again, with a comment.'

        # a workflow that has no way back: each reopen fails with a message, the rest of the run goes on
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run3j @{ Apply = $true; Assign = $assignFile; Tag = @('q4', 'governance team') })
        $srv.Setting.Workflow = 'NoReopen'
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run4j @{ Apply = $true; Assign = $assignFile; Tag = @('q4', 'governance team') })
        Assert-That ($r.Exit -eq 1 -and $r.Result.Failed -eq 4 -and $r.Result.Closed -eq 1 -and $r.Information -match 'offers no transition to a status in the To Do category' -and $r.Information -match 'Pass -ClosedState or -ReopenState') "Jira Cloud no way back: each failing reopen is reported with what to do, and the run goes on: exit $($r.Exit), $($r.Information)"
    }
    finally { Close-MockServer $srv }

    # a field that is not on the create screen: the message names it and -SkipPriority is the way out
    $srv = Open-MockServer 'Jira' @{ Edition = 'Cloud'; User = $JiraUser; Token = $JiraToken; Project = 'GOV'; RejectPriority = $true }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Result.Failed -eq 5 -and $r.Information -match "priority: Field 'priority' cannot be set" -and $srv.Item.Count -eq 0 -and $r.Information -match 'five|Five changes in a row failed') "Jira Cloud priority: a refused field is reported (and the run stops after five failures in a row): $($r.Information)"
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true; SkipPriority = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and -not (Get-JiraIssueByCheck $srv '7.4').fields.Contains('priority')) 'Jira Cloud priority: -SkipPriority leaves the priority out.'
    }
    finally { Close-MockServer $srv }

    # wrong credential, and a credential of the other edition
    $srv = Open-MockServer 'Jira' @{ Edition = 'Cloud'; User = $JiraUser; Token = $JiraToken; Project = 'GOV' }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_JIRA_USER = $JiraUser; PPCS_JIRA_TOKEN = $WrongPat } -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'Jira did not accept the credential \(HTTP 401' -and $r.Error -match 'api\.atlassian\.com/ex/jira/<cloud ID>' -and $r.Error -match 'PPCS_JIRA_TOKEN') "Jira 401: the message should name the variables and the address for a token with scopes: $($r.Error)"
        $before = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_JIRA_PAT = $JiraPat } -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $srv.Log.Count -eq $before -and $r.Error -match 'No Jira Cloud credential was found' -and $r.Error -match 'PPCS_JIRA_PAT is for Jira Data Center') "Jira: a Data Center credential for a Cloud site should be explained: $($r.Error)"
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true; JiraEdition = 'DataCenter' })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'No Jira Data Center credential was found' -and $r.Error -match 'PPCS_JIRA_USER and PPCS_JIRA_TOKEN are for Jira Cloud') "Jira: a Cloud credential for a Data Center site should be explained: $($r.Error)"
        $srv.Inject.Clear()
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*/search/jql'; Status = 403; Body = '{"errorMessages":["You do not have permission to browse the project."],"errors":{}}'; Times = 1 })
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'Jira refused the request \(HTTP 403' -and $r.Error -match 'Browse projects, Create issues, Edit issues, Transition issues and Add comments' -and $r.Error -match 'read:jira-work and write:jira-work') "Jira 403: the message should name the permissions and the scopes: $($r.Error)"
        $srv.Inject.Clear()
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*/search/jql'; Status = 429; Header = @('Retry-After: 1'); Body = '{"message":"Rate limit exceeded"}'; Times = 1 })
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and $r.Seconds -ge 0.9) "Jira 429: the search is retried after Retry-After and the run finishes: $($r.Information)"
    }
    finally { Close-MockServer $srv }

    # ================================================================== Jira Data Center: bearer token, REST API v2, startAt paging, wiki markup, a context path
    $srv = Open-MockServer 'Jira' @{ Edition = 'DataCenter'; Pat = $JiraPat; Project = 'GOV'; Context = '/jira'; PageSize = 2 }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_JIRA_PAT = $JiraPat } -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and $srv.Item.Count -eq 5 -and $srv.Error.Count -eq 0) "Jira Data Center create: expected 5 issues: $($r.Text) $($srv.Error -join '; ')"
        Assert-That (@($srv.Log | Where-Object { $_.Auth -ne "Bearer $JiraPat" -or $_.Path -notlike '/jira/rest/api/2/*' }).Count -eq 0) 'Jira Data Center: every request carries the bearer token and goes to /jira/rest/api/2/ (the site address has a context path).'
        Assert-That ((Get-JiraIssueByCheck $srv '7.4').fields['description'] -is [string] -and (Get-JiraIssueByCheck $srv '7.4').fields['description'] -match 'ppcs-fp:[0-9a-f]{8}') 'Jira Data Center create: the description is wiki markup (a string) that ends with the fingerprint, unescaped.'
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_JIRA_PAT = $JiraPat } -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true })
        $searches = @($srv.Log | Select-Object -Skip $n0 | Where-Object { $_.Path -like '*/search' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Planned.Unchanged -eq 5 -and (Get-WriteLog $srv $n0).Count -eq 0 -and $srv.Item.Count -eq 5) "Jira Data Center rerun: the fingerprint must be read back from the wiki text, so a rerun writes nothing: $($r.Information)"
        Assert-That ($searches.Count -eq 3 -and ($searches[2].Body | ConvertFrom-Json).startAt -eq 4) 'Jira Data Center rerun: five issues at two a page take three POST /search calls with startAt 0, 2 and 4.'
        $f3 = Get-RunFinding
        $f3 = Edit-Finding $f3 '7.4' @{ Status = 'Pass' }
        $run3d = Write-RunFolder 'jira-dc-close' $f3 (Get-BaseSummary)
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_JIRA_PAT = $JiraPat } -Parameter (Get-JiraParameter $srv $run3d @{ Apply = $true })
        $i74 = Get-JiraIssueByCheck $srv '7.4'
        Assert-That ($r.Exit -eq 0 -and $r.Result.Closed -eq 1 -and $i74.status -eq 'Done' -and (Get-JiraCommentText $i74) -match 'Closed by GOVerview' -and $i74.comment[0] -is [string]) "Jira Data Center close: transition and a wiki comment: $($r.Information)"
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_JIRA_PAT = $JiraPat } -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Reopened -eq 1 -and $r.Result.Planned.Unchanged -eq 4 -and (Get-JiraIssueByCheck $srv '7.4').status -eq 'To Do' -and $srv.Item.Count -eq 5) "Jira Data Center reopen: $($r.Information)"
    }
    finally { Close-MockServer $srv }

    # ================================================================== Azure DevOps: an Entra token, the Scrum process, area and iteration path, tags, assignees, and a state that does not exist
    $srv = Open-MockServer 'Ado' @{ Token = $AdoToken; Process = 'Scrum' }
    try {
        $env2 = @{ PPCS_ADO_TOKEN = $AdoToken; PPCS_ADO_PAT = $WrongPat }
        $r = Invoke-Publisher -Server @($srv) -Environment $env2 -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true; AreaPath = 'Governance\Power Platform'; IterationPath = 'Governance\Sprint 1'; Tag = @('q4', 'governance team'); Assign = $assignFile })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and @($srv.Log | Where-Object { $_.Auth -ne "Bearer $AdoToken" }).Count -eq 0) "ADO Entra token: PPCS_ADO_TOKEN (Bearer) wins over PPCS_ADO_PAT: $($r.Information)"
        $c61 = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Body -like '*PPCS 6.1:*' })[0]
        $c91 = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Body -like '*PPCS 9.1:*' })[0]
        Assert-That ((Get-PatchValue $c61 'System.AreaPath') -eq 'Governance\Power Platform' -and (Get-PatchValue $c61 'System.IterationPath') -eq 'Governance\Sprint 1' -and (Get-PatchValue $c61 'System.AssignedTo') -eq '5b10a2844c20165700ede21g') 'ADO create: area path, iteration path and the assignee of the role are set on a new item.'
        Assert-That ($null -eq (Get-PatchValue $c91 'System.AssignedTo') -and (Get-PatchValue $c91 'System.Tags') -match '(^|; )q4(;|$)' -and (Get-PatchValue $c91 'System.Tags') -match 'governance-team') 'ADO create: nobody is assigned for a role the -Assign file does not name, and the extra tags are added.'
        Assert-That ((Get-AdoItemByCheck $srv '7.4').fields['System.State'] -eq 'To Do') 'ADO Scrum: a new item starts in the first state of the type.'
        $f3 = Get-RunFinding
        $f3 = Edit-Finding $f3 '7.4' @{ Status = 'Pass' }
        $run3s = Write-RunFolder 'ado-scrum-close' $f3 (Get-BaseSummary)
        $r = Invoke-Publisher -Server @($srv) -Environment $env2 -Parameter (Get-AdoParameter $srv $run3s @{ IncludeWarning = $false })
        Assert-That ($r.Exit -eq 0 -and $r.Information -match 'CLOSE\s+7\.4') 'ADO Scrum: the plan lists the close.'
        $r = Invoke-Publisher -Server @($srv) -Environment $env2 -Parameter (Get-AdoParameter $srv $run3s @{ ClosedState = 'Bogus' })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match "The state 'Bogus' does not exist for the work item type 'Task'" -and $r.Error -match 'To Do, In Progress, Done, Removed' -and $r.Error -match 'Pass -ClosedState') "ADO: a state that does not exist is found in the dry run, with the names that do exist: $($r.Error)"
        $r = Invoke-Publisher -Server @($srv) -Environment $env2 -Parameter (Get-AdoParameter $srv $run3s @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Closed -eq 1 -and (Get-AdoItemByCheck $srv '7.4').fields['System.State'] -eq 'Done') "ADO Scrum: the Completed state of the Scrum process (Done) is found from the states of the type: $($r.Information)"
        $r = Invoke-Publisher -Server @($srv) -Environment $env2 -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Reopened -eq 1 -and (Get-AdoItemByCheck $srv '7.4').fields['System.State'] -eq 'To Do') 'ADO Scrum: a reopened item goes to the Proposed state (To Do).'
        $r = Invoke-Publisher -Server @($srv) -Environment $env2 -Parameter (Get-AdoParameter $srv $run1 @{ WorkItemType = 'Epic' })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'could not find what the request names' -and $r.Error -match 'WorkItemType') "ADO: an unknown work item type should say so: $($r.Error)"
        $r = Invoke-Publisher -Server @($srv) -Environment $env2 -Parameter (Get-AdoParameter $srv $run1 @{ Project = 'Elsewhere' })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'could not find what the request names' -and $r.Error -match 'TF200016') "ADO: an unknown project should say so with the service message: $($r.Error)"
    }
    finally { Close-MockServer $srv }

    # ================================================================== -Assign with a team: an area path (Azure DevOps) or a component (Jira) as well as a user
    $assignTeam = Join-Path $work 'assign-team.json'
    [System.IO.File]::WriteAllText($assignTeam, '{ "Environment admin": { "User": "5b10a2844c20165700ede21g", "AreaPath": "Governance\\Environments", "Component": "Platform team" }, "Governance lead": { "AreaPath": "Governance\\Leads" }, "Power Platform admin": "alice@contoso.com" }')
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true; AreaPath = 'Governance\Power Platform'; Assign = $assignTeam })
        $c61 = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Body -like '*PPCS 6.1:*' })[0]
        $c74 = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Body -like '*PPCS 7.4:*' })[0]
        $c91 = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Body -like '*PPCS 9.1:*' })[0]
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and (Get-PatchValue $c61 'System.AreaPath') -eq 'Governance\Environments' -and (Get-PatchValue $c61 'System.AssignedTo') -eq '5b10a2844c20165700ede21g') "ADO -Assign: a role with a team and a user sets both (the area path of the team wins over -AreaPath): $($r.Information)"
        Assert-That ((Get-PatchValue $c74 'System.AreaPath') -eq 'Governance\Leads' -and $null -eq (Get-PatchValue $c74 'System.AssignedTo')) 'ADO -Assign: a role with only a team sets the area path and assigns nobody.'
        Assert-That ((Get-PatchValue $c91 'System.AreaPath') -eq 'Governance\Power Platform' -and (Get-PatchValue $c91 'System.AssignedTo') -eq 'alice@contoso.com') 'ADO -Assign: a role with only a user keeps the area path of -AreaPath.'
        Assert-That ($r.Information -match "The -Assign entry for 'Environment admin' sets Component, which only Jira uses, so it is ignored here") "ADO -Assign: a Component is said to be ignored: $($r.Information)"
    }
    finally { Close-MockServer $srv }
    $srv = Open-MockServer 'Jira' @{ Edition = 'Cloud'; User = $JiraUser; Token = $JiraToken; Project = 'GOV' }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_JIRA_USER = $JiraUser; PPCS_JIRA_TOKEN = $JiraToken } -Parameter (Get-JiraParameter $srv $run1 @{ Apply = $true; Assign = $assignTeam })
        $posted = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' -and $_.Path -like '*/issue' })
        $f61 = ($posted | Where-Object { $_.Body -like '*PPCS 6.1:*' } | Select-Object -First 1).Body | ConvertFrom-Json
        $f74 = ($posted | Where-Object { $_.Body -like '*PPCS 7.4:*' } | Select-Object -First 1).Body | ConvertFrom-Json
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and @($f61.fields.components).Count -eq 1 -and $f61.fields.components[0].name -eq 'Platform team' -and $f61.fields.assignee.accountId -eq '5b10a2844c20165700ede21g') "Jira -Assign: a role with a team and a user sets the component and the assignee: $($r.Information)"
        Assert-That (-not $f74.fields.PSObject.Properties['components'] -and -not $f74.fields.PSObject.Properties['assignee']) 'Jira -Assign: a role whose entry has no Component and no User sets neither (an AreaPath is not used on Jira).'
        Assert-That ($r.Information -match "The -Assign entry for 'Environment admin' sets AreaPath, which only Azure DevOps uses, so it is ignored here") "Jira -Assign: an AreaPath is said to be ignored: $($r.Information)"
    }
    finally { Close-MockServer $srv }
    $badAssign = @(
        @{ Name = 'a-team-key-that-is-not-known'; Raw = '{ "Governance lead": { "Team": "x" } }'; Match = 'not User, AreaPath or Component' }
        @{ Name = 'a-number'; Raw = '{ "Governance lead": 5 }'; Match = 'is not a user \(a text\) or a team' }
        @{ Name = 'a-user-that-is-a-number'; Raw = '{ "Governance lead": { "User": 5 } }'; Match = 'User must be a text' }
        @{ Name = 'nothing-in-it'; Raw = '{ "Governance lead": {} }'; Match = 'names no user and no team' }
        @{ Name = 'a-markup-user'; Raw = '{ "Governance lead": "<b>bob</b>" }'; Match = 'User is not valid' }
        @{ Name = 'not-an-object'; Raw = '["Governance lead"]'; Match = 'must be a JSON object' }
    )
    foreach ($b in $badAssign) {
        $file = Join-Path $work "assign-bad-$($b.Name).json"
        [System.IO.File]::WriteAllText($file, $b.Raw)
        $r = Invoke-Publisher -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter @{ RunFolder = $run1; Target = 'AzureDevOps'; OrganizationUrl = 'http://127.0.0.1:1/contoso'; Project = 'Governance'; Assign = $file; PassThru = $true }
        Assert-That ($r.Exit -eq 1 -and $r.Error -match $b.Match -and $r.Error -match 'Try:') "A bad -Assign file ($($b.Name)): expected a clear message matching '$($b.Match)' with a Try line, got exit $($r.Exit): $($r.Error)"
    }

    # ================================================================== integrity: ways to close, change or duplicate the wrong item (each case was a gap found when the script was reviewed)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        # the item that is changed is the one that was read: a conflict is reported with what to do, and the next run goes through
        $run9 = Write-RunFolder 'ado-conflict' (Edit-Finding (Get-RunFinding) '9.1' @{ Value = 'Text that changed' }) (Get-BaseSummary)
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true })
        [void]$srv.Inject.Add(@{ Method = 'PATCH'; Match = '*/workitems/*'; Status = 409; Body = '{"message":"TF401352: The work item was changed by someone else since it was read."}'; Times = 1 })
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run9 @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Result.Failed -eq 1 -and $r.Information -match 'changed by someone else' -and $r.Information -match 'Try:\s+Run again') "ADO conflict: an item that changed after it was read is reported, not overwritten: $($r.Information)"
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run9 @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Updated -eq 1 -and $srv.Item.Count -eq 5) "ADO conflict: the next run reads the item again and updates it: $($r.Information)"

        # two items of one key: a closed one can be reopened and a removed one cannot, so the closed one is used even when the removed one is newer
        Add-AdoSeed $srv 960 'PPCS 3.1: Default environment hardening' "ppcs-governance; $(Get-ExpectedKey $TenantKeyOfRun '3.1' 'Default environment hardening')" 'Closed'
        Add-AdoSeed $srv 961 'PPCS 3.1: Default environment hardening' "ppcs-governance; $(Get-ExpectedKey $TenantKeyOfRun '3.1' 'Default environment hardening')" 'Removed'
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run9 @{ Apply = $true; IncludeWarning = $true; MinimumSeverity = 'Medium' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Reopened -eq 1 -and $srv.Item['960'].fields['System.State'] -eq 'New' -and $srv.Item['961'].fields['System.State'] -eq 'Removed') "ADO two items of a key: the closed one is reopened although the removed one is newer: $($r.Information)"

        # the plan cannot be made from a read that lost an item: nothing is done, so no item is made twice
        $n0 = $srv.Log.Count
        [void]$srv.Inject.Add(@{ Method = 'POST'; Match = '*workitemsbatch*'; Status = 200; Body = '{"count":0,"value":[]}'; Times = 1 })
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run9 @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'returned 0 of the \d+ work items that the query found' -and (Get-WriteLog $srv $n0).Count -eq 0) "ADO batch read: a work item that the query found but the read did not return stops the run: $($r.Error)"

        # an item with two keys of this tenant cannot be told apart: nothing is done
        $victim = @($srv.Item.Values | Where-Object { [string]$_.fields['System.Tags'] -like '*ppcs-severity-critical*' })[0]
        $victim.fields['System.Tags'] = [string]$victim.fields['System.Tags'] + '; ppcs-key-5d2f7a1c-9-9-12345678'
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run9 @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'more than one key tag' -and $r.Error -match 'Try:' -and (Get-WriteLog $srv $n0).Count -eq 0) "ADO two keys on one item: the run stops before it writes: $($r.Error)"

        # a key of another tenant on the same item is as ambiguous: the item is adopted by neither
        $victim.fields['System.Tags'] = ([string]$victim.fields['System.Tags']).Replace('; ppcs-key-5d2f7a1c-9-9-12345678', '') + '; ppcs-key-bbbbbbbb-9-9-12345678'
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run9 @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'more than one key tag' -and $r.Error -match 'finding or tenant' -and (Get-WriteLog $srv $n0).Count -eq 0) "ADO keys of two tenants on one item: the run stops before it writes: $($r.Error)"

        # two open items of one key: when the finding passes, both are closed, so a duplicate does not outlive it
        $victim.fields['System.Tags'] = ([string]$victim.fields['System.Tags']).Replace('; ppcs-key-bbbbbbbb-9-9-12345678', '')
        Add-AdoSeed $srv 970 ([string]$victim.fields['System.Title']) ([string]$victim.fields['System.Tags']) 'New'
        $runDup = Write-RunFolder 'ado-duplicate-pass' (Edit-Finding (Get-RunFinding) '7.4' @{ Status = 'Pass' }) (Get-BaseSummary)
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runDup @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Closed -eq 2 -and $victim.fields['System.State'] -eq 'Closed' -and $srv.Item['970'].fields['System.State'] -eq 'Closed') "ADO duplicates: both open items of a key are closed when its finding passes: $($r.Information)"
    }
    finally { Close-MockServer $srv }

    # a tracker holds text of its own (a title): the secret is removed from it wherever it is shown, in the plan, the result file and the returned object
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        Add-AdoSeed $srv 970 "PPCS 1.1: a title with the token $AdoPat in it" 'ppcs-governance; ppcs-key-5d2f7a1c-1-1-deadbeef'
        $srv.NextId = 1000
        $titleResult = Join-Path $work 'title-result.json'
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runD @{ Apply = $true; ResultPath = $titleResult })
        $titleJson = [System.IO.File]::ReadAllText($titleResult)
        [void]$AllText.Add($titleJson)
        $needle = [regex]::Escape($AdoPat.Substring(0, 20))
        Assert-That ($r.Exit -eq 0 -and $r.Result.Closed -eq 1 -and $r.Text -notmatch $needle -and $titleJson -notmatch $needle -and $r.Information -match '\*\*\*') "A secret in a title that the tracker holds: it is removed from the plan, the result file and the returned object: $($r.Information)"
    }
    finally { Close-MockServer $srv }

    # findings that repeat an ID and title share one item; a Pass and a Not verified row for one key leave the item open
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $fRep = Get-RunFinding
        $copy = [ordered]@{}
        foreach ($k in (@($fRep | Where-Object { $_.Id -eq '9.1' })[0]).Keys) { $copy[$k] = (@($fRep | Where-Object { $_.Id -eq '9.1' })[0])[$k] }
        $copy['Key'] = 'F098'
        $copy['RollupKey'] = 'elsewhere'
        $runRep = Write-RunFolder 'ado-repeat' @($fRep + $copy) (Get-BaseSummary)
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runRep @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and $srv.Item.Count -eq 5 -and $r.Information -match '1 finding repeats the ID and title of another finding') "Repeated ID and title: two findings with one key make one item: $($r.Information)"
        $fMix = Get-RunFinding
        $dupUnavailable = [ordered]@{}
        foreach ($k in (@($fMix | Where-Object { $_.Id -eq '7.4' })[0]).Keys) { $dupUnavailable[$k] = (@($fMix | Where-Object { $_.Id -eq '7.4' })[0])[$k] }
        $dupUnavailable['Key'] = 'F097'
        $dupUnavailable['Status'] = 'Unavailable'
        $fMix = Edit-Finding $fMix '7.4' @{ Status = 'Pass' }
        $runMix = Write-RunFolder 'ado-pass-and-unavailable' @($fMix + $dupUnavailable) (Get-BaseSummary)
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runMix @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and (Get-WriteLog $srv $n0).Count -eq 0 -and $r.Information -match 'not verified \(left open\)' -and (Get-AdoItemByCheck $srv '7.4').fields['System.State'] -eq 'New') "A Pass and a Not verified row for one key: the key is not known to be fixed, so the item stays open: $($r.Information)"
    }
    finally { Close-MockServer $srv }

    # a root cause that is rolled up: the finding that stands for it is one that is published, so a Warning that is not published never hides a Fail that is
    $fRoll = Get-BaseFinding
    $fRoll = Edit-Finding $fRoll '6.1' @{ Status = 'Warning'; Severity = 'Critical' }
    $runRoll = Write-RunFolder 'ado-rollup' @($fRoll | Where-Object { $_.Id -in '6.1', '6.2' }) (Get-BaseSummary)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runRoll @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 1 -and $null -ne (Get-AdoItemByCheck $srv '6.2') -and $null -eq (Get-AdoItemByCheck $srv '6.1')) "Roll-up without -IncludeWarning: the Fail (6.2) is published, not hidden behind the Critical Warning (6.1): $($r.Information)"
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runRoll @{ Apply = $true; IncludeWarning = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 1 -and $r.Result.Closed -eq 1 -and $null -ne (Get-AdoItemByCheck $srv '6.1') -and (Get-AdoItemByCheck $srv '6.2').fields['System.State'] -eq 'Closed') "Roll-up with -IncludeWarning: the Critical Warning stands for the group and the item of 6.2 is closed as counted in it: $($r.Information)"
    }
    finally { Close-MockServer $srv }

    # a Resolved item is still open work: it is not reopened, and it is closed when its finding passes
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true; WorkItemType = 'Bug' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and (Get-AdoItemByCheck $srv '7.4').fields['System.WorkItemType'] -eq 'Bug') "ADO Bug: the setup run should create 5 Bugs: $($r.Information)"
        (Get-AdoItemByCheck $srv '7.4').fields['System.State'] = 'Resolved'
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true; WorkItemType = 'Bug' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Reopened -eq 0 -and (Get-WriteLog $srv $n0).Count -eq 0 -and (Get-AdoItemByCheck $srv '7.4').fields['System.State'] -eq 'Resolved') "ADO Resolved: an item in a Resolved state is left as it is, not reopened: $($r.Information)"
        $runPass = Write-RunFolder 'ado-resolved-pass' (Edit-Finding (Get-RunFinding) '7.4' @{ Status = 'Pass' }) (Get-BaseSummary)
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runPass @{ Apply = $true; WorkItemType = 'Bug' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Closed -eq 1 -and (Get-AdoItemByCheck $srv '7.4').fields['System.State'] -eq 'Closed') "ADO Resolved: when the finding passes the item is moved to the Completed state: $($r.Information)"
    }
    finally { Close-MockServer $srv }

    # Jira: two labels of this tenant on one issue stop the run, a label of another tenant survives an update, and the labels of a person stay
    $srv = Open-MockServer 'Jira' @{ Edition = 'Cloud'; User = $JiraUser; Token = $JiraToken; Project = 'GOV' }
    try {
        Add-JiraSeed $srv 950 'PPCS 9.1: Agents that do not ask users to sign in up front' @('ppcs-governance', $key91, 'ppcs-reviewed', 'ppcs-severity-low', 'hand-label')
        $srv.NextId = 1000
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $runD @{ Apply = $true })
        $labels = @($srv.Item['GOV-950'].fields['labels'])
        Assert-That ($r.Exit -eq 0 -and $r.Result.Updated -eq 1 -and $labels -contains 'ppcs-reviewed' -and $labels -contains 'hand-label' -and $labels -contains 'ppcs-severity-high' -and $labels -notcontains 'ppcs-severity-low') "Jira update: only the labels the script manages change; a person's labels stay (also one that starts with ppcs-): $($labels -join ', ')"
        $srv.Item['GOV-950'].fields['labels'] = @($labels) + 'ppcs-key-5d2f7a1c-9-9-12345678'
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $runD @{ Apply = $true })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'more than one key label' -and (Get-WriteLog $srv $n0).Count -eq 0) "Jira two keys on one issue: the run stops before it writes: $($r.Error)"
    }
    finally { Close-MockServer $srv }

    # the result file: never over the review's own files, not written with -WhatIf, and an earlier result of the script is replaced
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $findingsFile = Join-Path $run1 'findings.json'
        $before = [System.IO.File]::ReadAllText($findingsFile)
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ ResultPath = $findingsFile })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'is not a result of this script' -and [System.IO.File]::ReadAllText($findingsFile) -ceq $before) "-ResultPath over findings.json: refused, and the file is unchanged: $($r.Error)"
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ ResultPath = $work })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match '-ResultPath is a folder') "-ResultPath that is a folder: refused: $($r.Error)"
        $fake = Join-Path $work 'fake-result.json'
        $fakeText = '{ "Planned": {}, "DryRun": true, "TenantKey": "x" }'
        [System.IO.File]::WriteAllText($fake, $fakeText)
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ ResultPath = $fake })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'is not a result of this script' -and [System.IO.File]::ReadAllText($fake) -ceq $fakeText) "-ResultPath over another JSON file that only looks like a result: refused: $($r.Error)"
        $whatIfFile = Join-Path $work 'whatif-result.json'
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true; WhatIf = $true; ResultPath = $whatIfFile })
        Assert-That ($r.Exit -eq 0 -and -not (Test-Path -LiteralPath $whatIfFile) -and $r.Information -match 'Result:\s+not written') "-WhatIf: the result file is not written either: $($r.Information)"
        $twice = Join-Path $work 'twice-result.json'
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ ResultPath = $twice })
        $r2 = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true; ResultPath = $twice })
        Assert-That ($r.Exit -eq 0 -and $r2.Exit -eq 0 -and ([System.IO.File]::ReadAllText($twice) | ConvertFrom-Json).DryRun -eq $false) "-ResultPath: an earlier result of the script is replaced by the next one: $($r2.Information)"
    }
    finally { Close-MockServer $srv }

    # ================================================================== the result file, and a run folder from an older version (the Jira hand-off file fills the gaps)
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $resultFile = Join-Path $work 'result.json'
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ Apply = $true; ResultPath = $resultFile })
        $resultText = [System.IO.File]::ReadAllText($resultFile)
        [void]$AllText.Add($resultText)
        $res = $resultText | ConvertFrom-Json
        Assert-That ($r.Exit -eq 0 -and $res.Created -eq 5 -and @($res.Item | Where-Object { $_.Result -eq 'Done' -and $_.Url -like 'http://127.0.0.1:*/_workitems/edit/*' -and $_.Key -like 'ppcs-key-5d2f7a1c-*' }).Count -eq 5) "-ResultPath: the file should list each item with its key, tracker ID and address: $resultText"
        Assert-That ($r.Information -match 'Result:\s+written to') '-ResultPath: the console says where the result was written.'
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $run1 @{ ResultPath = (Join-Path $work 'no-such-folder\result.json') })
        Assert-That ($r.Exit -eq 1 -and $r.Error -match 'The folder for -ResultPath does not exist') '-ResultPath: a folder that does not exist is reported before anything is done.'
    }
    finally { Close-MockServer $srv }

    $sample = Join-Path $repo 'docs\sample-report'
    $sampleFinding = Get-Content -LiteralPath (Join-Path $sample 'findings.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $sampleSummary = Get-Content -LiteralPath (Join-Path $sample 'run-summary.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $csvAdo = @(Import-Csv -LiteralPath (Join-Path $sample 'workitems-azure-devops.csv') -Encoding UTF8)
    $csvJira = [System.IO.File]::ReadAllText((Join-Path $sample 'workitems-jira.csv'))
    $openExpected = @($sampleFinding | Where-Object { $_.Status -in 'Fail', 'Warning' }).Count
    Assert-That ($csvAdo.Count -eq $openExpected -and $csvAdo.Count -gt 40) "The sample report should have one hand-off row for each open finding ($($csvAdo.Count) rows, $openExpected open findings)."
    $runS = Write-RunFolder 'sample' $sampleFinding $sampleSummary
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runS @{ Apply = $true; IncludeWarning = $true; MinimumSeverity = 'Low' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq $csvAdo.Count) "Sample report: the publisher should create one item for each row of workitems-azure-devops.csv ($($csvAdo.Count)), got $($r.Result.Created): $($r.Information)"
        $made = @(Get-WriteLog $srv | Where-Object { $_.Method -eq 'POST' })
        $titles = @($made | ForEach-Object { [string](Get-PatchValue $_ 'System.Title') })
        Assert-That ((($titles -join "`n")) -ceq (($csvAdo | ForEach-Object { $_.Title }) -join "`n")) 'Sample report: the titles and their order should be the ones of the CSV hand-off (the same findings, the same roll-up, the same priority order).'
        $prios = @($made | ForEach-Object { [int](Get-PatchValue $_ 'Microsoft.VSTS.Common.Priority') })
        Assert-That ((($prios -join ',')) -ceq (($csvAdo | ForEach-Object { $_.Priority }) -join ',')) 'Sample report: the priorities should be the ones of the CSV hand-off.'
        $tagMismatch = 0
        for ($i = 0; $i -lt $csvAdo.Count; $i++) {
            $csvTags = @($csvAdo[$i].Tags -split ';' | ForEach-Object { $_.Trim().ToLowerInvariant() })
            $tags = @(([string](Get-PatchValue $made[$i] 'System.Tags') -split ';') | ForEach-Object { $_.Trim() })
            foreach ($t in @($csvTags | Where-Object { $_ -like 'severity-*' -or $_ -like 'area-*' -or $_ -like 'owner-*' -or $_ -like 'effort-*' })) { if ($tags -notcontains "ppcs-$t") { $tagMismatch++ } }
        }
        Assert-That ($tagMismatch -eq 0) "Sample report: severity, area, owner and effort should be the same as in the tags of the CSV hand-off ($tagMismatch differ)."
        $n0 = $srv.Log.Count
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runS @{ Apply = $true; IncludeWarning = $true; MinimumSeverity = 'Low' })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Planned.Unchanged -eq $csvAdo.Count -and (Get-WriteLog $srv $n0).Count -eq 0) "Sample report: a rerun of a real run folder writes nothing: $($r.Information)"
        $sampleAcc = @($sampleFinding | Where-Object { $_.Status -eq 'Accepted' })
        $acceptedTitles = @($sampleAcc | ForEach-Object { "PPCS $($_.Id): $($_.Title)" })
        Assert-That ($sampleAcc.Count -eq 3 -and @($srv.Item.Values | Where-Object { $acceptedTitles -contains [string]$_.fields['System.Title'] }).Count -eq 0) 'Sample report: accepted risks have no item (another finding of the same check can have one).'
    }
    finally { Close-MockServer $srv }

    # a findings.json of an older version has no Why, owner, effort or Learn links: the Jira hand-off file next to it fills the gaps
    $oldFinding = Get-Content -LiteralPath (Join-Path $sample 'findings.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($f in $oldFinding) { foreach ($n in 'Why', 'OwnerRole', 'Effort', 'LearnLinks') { $f.PSObject.Properties.Remove($n) } }
    $runO = Write-RunFolder 'old-version' $oldFinding $sampleSummary -JiraCsv $csvJira
    $runO2 = Write-RunFolder 'old-version-no-csv' $oldFinding $sampleSummary
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runO @{ Apply = $true; IncludeWarning = $true; MinimumSeverity = 'Low' })
        $first = $csvAdo[0]
        $firstId = [regex]::Match($first.Title, '^PPCS (\d+\.\d+):').Groups[1].Value
        $d = [string](Get-AdoItemByCheck $srv $firstId).fields['System.Description']
        $role = [regex]::Match($first.Description, 'Suggested owner:</b> ([^<&]+?) &middot;').Groups[1].Value
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq $csvAdo.Count -and $role -and $d -match [regex]::Escape("Suggested owner:</b> $role") -and $d -match 'Because|<b>Why:</b>' -and $d -match 'learn\.microsoft\.com') "Older run folder: the owner, the why text and the Learn links should come from the Jira hand-off file when findings.json lacks them (role '$role'): $d"
        $tags = Get-AdoTag $srv $firstId
        Assert-That (@($tags | Where-Object { $_ -like 'ppcs-owner-*' }).Count -eq 1 -and @($tags | Where-Object { $_ -like 'ppcs-effort-*' }).Count -eq 1) "Older run folder: the owner and effort tags come from the hand-off file too ($($tags -join ', '))."
    }
    finally { Close-MockServer $srv }
    $srv = Open-MockServer 'Ado' @{ Pat = $AdoPat }
    try {
        $r = Invoke-Publisher -Server @($srv) -Environment @{ PPCS_ADO_PAT = $AdoPat } -Parameter (Get-AdoParameter $srv $runO2 @{ Apply = $true; IncludeWarning = $true; MinimumSeverity = 'Low' })
        $d = [string](Get-AdoItemByCheck $srv $firstId).fields['System.Description']
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq $csvAdo.Count -and $d -notmatch 'Suggested owner' -and $d -match 'Severity:' -and $d -match 'Recommended action') 'Older run folder without a hand-off file: the item is still published, without the lines the data does not have.'
    }
    finally { Close-MockServer $srv }

    # ================================================================== Jira: items the script must never touch (a search that is too broad returns some of them)
    $srv = Open-MockServer 'Jira' @{ Edition = 'Cloud'; User = $JiraUser; Token = $JiraToken; Project = 'GOV'; ContainsMode = 'Substring' }
    try {
        Add-JiraSeed $srv 900 'Untagged note' @()
        Add-JiraSeed $srv 901 'PPCS 9.1: Agents that do not ask users to sign in up front' @('ppcs-governance-legacy', $key91)
        Add-JiraSeed $srv 902 'Tool label but no key' @('ppcs-governance')
        Add-JiraSeed $srv 903 'Another tenant' @('ppcs-governance', 'ppcs-key-aaaaaaaa-9-1-12345678')
        Add-JiraSeed $srv 905 'PPCS 9.1: Agents that do not ask users to sign in up front' @()
        Add-JiraSeed $srv 906 'Ours, but its finding is gone' @('ppcs-governance', 'ppcs-key-5d2f7a1c-1-1-deadbeef')
        Add-JiraSeed $srv 907 'The same labels in another project' @('ppcs-governance', $key91) 'OTHER'
        $srv.NextId = 1000
        $snapshot = @{}
        foreach ($k in $srv.Item.Keys) { $snapshot[$k] = ConvertTo-Json -InputObject $srv.Item[$k] -Depth 20 -Compress }
        $r = Invoke-Publisher -Server @($srv) -Environment $jiraEnv -Parameter (Get-JiraParameter $srv $runD @{ Apply = $true })
        Assert-That ($r.Exit -eq 0 -and $r.Result.Created -eq 5 -and $r.Result.Closed -eq 1 -and $r.Result.Failed -eq 0) "Jira decoys: expected 5 created and the one issue of ours closed: $($r.Information)"
        foreach ($k in 'GOV-900', 'GOV-901', 'GOV-902', 'GOV-903', 'GOV-905', 'OTHER-907') {
            Assert-That ((ConvertTo-Json -InputObject $srv.Item[$k] -Depth 20 -Compress) -ceq $snapshot[$k]) "Jira decoys: the issue $k does not carry the tool label and our key (or is in another project), so it must not be changed."
        }
        Assert-That ($srv.Item['GOV-906'].status -eq 'Done') 'Jira decoys: an issue with the tool label and a key of this tenant whose finding is gone is closed.'
        $named = @($srv.Log | Where-Object { $_.Kind -eq 'write' } | ForEach-Object { $_.Path })
        Assert-That (@($named | Where-Object { $_ -match '/issue/(GOV-(900|901|902|903|905)|OTHER-907)' }).Count -eq 0) "Jira decoys: no write call may name a decoy ($($named -join ', '))."
        Assert-That (@($srv.Item.Keys | Where-Object { $_ -match '^GOV-1\d{3}$' }).Count -eq 5) 'Jira decoys: 5 new issues are created next to the decoys (a hand-made issue with the same title is not adopted).'
    }
    finally { Close-MockServer $srv }

    # ================================================================== single functions of the script (dot-sourced into a runspace of their own)
    $unit = Invoke-ScriptUnit @'
$r = [ordered]@{}
function Get-Err { param([scriptblock]$Body) try { & $Body; return '' } catch { return $_.Exception.Message } }
function Get-Opt {
    param([hashtable]$Over)
    $o = [ordered]@{ Target = 'Jira'; OrganizationUrl = ''; Project = ''; WorkItemType = 'Task'; AreaPath = ''; IterationPath = ''; AdoApiVersion = '7.1'; SiteUrl = ''; ProjectKey = 'GOV'; IssueType = 'Task'; JiraEdition = 'Auto'; Resolution = 'Done'; ClosedState = ''; ReopenState = ''; Tag = @(); Assign = ''; SkipPriority = $false }
    foreach ($k in $Over.Keys) { $o[$k] = $Over[$k] }
    return [pscustomobject]$o
}
$r.Retry7 = Get-RetryDelaySecond '7' 3
$r.RetryDate = Get-RetryDelaySecond ([DateTimeOffset]::UtcNow.AddSeconds(30).ToString('R')) 3
$r.RetryHuge = Get-RetryDelaySecond '99999999' 3 120
$r.RetryZero = Get-RetryDelaySecond '0' 3
$r.RetryWord = Get-RetryDelaySecond 'soon' 3
$r.RetryEmpty = Get-RetryDelaySecond '' 3
$r.RetryPast = Get-RetryDelaySecond ([DateTimeOffset]::UtcNow.AddSeconds(-30).ToString('R')) 3

$mark = ' (shortened; the full text is in findings.json)'
$room = 200 - $mark.Length
$r.Mark = $mark
$r.LimitShort = Limit-Text 'Short text.' 100
$r.LimitSentence = Limit-Text ('Sentence number one is here. ' * 30) 200
$r.LimitNoSpace = Limit-Text ('x' * 500) 100
$r.LimitPair = Limit-Text (('x' * ($room - 1)) + [char]::ConvertFromUtf32(0x1F600) + ('y' * 400)) 200
$r.LimitLines = Limit-Text ((('Line of text without a full stop' + "`n") * 20) + ('z' * 300)) 300

$r.Tag1 = ConvertTo-TagText 'Power Platform admin; (CoE)!'
$r.Tag2 = ConvertTo-TagText ('a' * 100) 20
$r.Tag3 = ConvertTo-TagText '   '

$r.Key1 = Get-ItemKey 'abcd1234' '6.1' 'System Administrator count'
$r.Key2 = Get-ItemKey 'abcd1234' '6.1' "  system   ADMINISTRATOR`tcount "
$r.Key3 = Get-ItemKey 'abcd1234' '6.1' 'System Administrator count!'
$r.Key4 = Get-ItemKey 'ffff0000' '6.1' 'System Administrator count'
$part = Get-KeyPart $r.Key1
$r.PartTenant = $part.Tenant
$r.PartId = $part.Id
$r.PartHash = $part.Hash
$r.PartBad = @((Get-KeyPart 'ppcs-key-x'), (Get-KeyPart 'ppcs-governance'), (Get-KeyPart 'ppcs-key-abcd1234-6-1-ZZZZZZZZ'), (Get-KeyPart '')) | ForEach-Object { $null -eq $_ }

$r.LearnGood = Get-LearnUrl 'https://learn.microsoft.com/en-us/power-platform/admin/welcome-content'
$r.LearnBad = @('http://learn.microsoft.com/en-us/x', 'https://learn.microsoft.com.evil.example/x', 'https://user:pw@learn.microsoft.com/x', 'https://learn.microsoft.com:8443/x', 'javascript:alert(1)', 'https://evil.example/https://learn.microsoft.com/x', '', 'not a url') | ForEach-Object { Get-LearnUrl $_ }
$r.LearnEscaped = @('https://learn.microsoft.com/x"onmouseover="a', "https://learn.microsoft.com/x'y", 'https://learn.microsoft.com/<script>alert(1)</script>') | ForEach-Object { Get-LearnUrl $_ }
$r.HttpsGood = Get-HttpsUrl 'https://reports.contoso.example/ppcs/latest'
$r.HttpsBad = @('http://reports.contoso.example/x', 'ftp://reports.contoso.example/x', 'javascript:alert(1)', 'https://user@reports.contoso.example/x', '') | ForEach-Object { Get-HttpsUrl $_ }

$r.Edition1 = (Get-TargetConfig (Get-Opt @{ SiteUrl = 'https://contoso.atlassian.net' })).Kind
$r.Edition2 = (Get-TargetConfig (Get-Opt @{ SiteUrl = 'https://api.atlassian.com/ex/jira/0123abcd' })).Kind
$r.Edition3 = (Get-TargetConfig (Get-Opt @{ SiteUrl = 'https://jira.contoso.com' })).Kind
$r.Edition4 = (Get-TargetConfig (Get-Opt @{ SiteUrl = 'https://contoso.atlassian.net'; JiraEdition = 'DataCenter' })).Kind
$r.Edition5 = (Get-TargetConfig (Get-Opt @{ SiteUrl = 'https://jira.contoso.com'; JiraEdition = 'Cloud' })).Kind
$r.AdoHost = (Get-TargetConfig (Get-Opt @{ Target = 'AzureDevOps'; OrganizationUrl = 'https://dev.azure.com/contoso'; Project = 'x' })).BaseUri.Host
$r.ErrHttp = Get-Err { Get-TargetConfig (Get-Opt @{ SiteUrl = 'http://contoso.atlassian.net' }) }
$r.ErrLoopback = Get-Err { Get-TargetConfig (Get-Opt @{ SiteUrl = 'http://127.0.0.1:8080' }) }
$r.ErrUser = Get-Err { Get-TargetConfig (Get-Opt @{ SiteUrl = 'https://user:pw@contoso.atlassian.net' }) }
$r.ErrQuery = Get-Err { Get-TargetConfig (Get-Opt @{ SiteUrl = 'https://contoso.atlassian.net/?a=b' }) }
$r.ErrKey = Get-Err { Get-TargetConfig (Get-Opt @{ SiteUrl = 'https://contoso.atlassian.net'; ProjectKey = 'bad key!' }) }
$r.ErrAdoProject = Get-Err { Get-TargetConfig (Get-Opt @{ Target = 'AzureDevOps'; OrganizationUrl = 'https://dev.azure.com/contoso/proj'; Project = 'x' }) }
$r.ErrAdoHttp = Get-Err { Get-TargetConfig (Get-Opt @{ Target = 'AzureDevOps'; OrganizationUrl = 'http://dev.azure.com/contoso'; Project = 'x' }) }
$r.ErrAdoVersion = Get-Err { Get-TargetConfig (Get-Opt @{ Target = 'AzureDevOps'; OrganizationUrl = 'https://dev.azure.com/contoso'; Project = 'x'; AdoApiVersion = 'v7;drop' }) }

$script:Secret = @('SUPERSECRETVALUE')
$r.Scrub1 = Protect-PublishText 'The server said SUPERSECRETVALUE is wrong. Authorization: Bearer abcdefghijklmnop1234 and Basic QWxhZGRpbjpvcGVuc2VzYW1l'
$r.Scrub2 = Protect-PublishText 'See https://example.com/path?token=abc123&x=1 and eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdef-ghij'
$r.Scrub3 = Protect-PublishText ("line1`r`nline2`tTab" + ('x' * 600)) 100
$script:Secret = @()
$r.Safe1 = Get-SafeText ("a`u{202E}b`u{200B}c`u{0007}d`r`ne")
$r.Safe2 = Get-SafeText ('x' + [char]0xD800 + 'y' + [char]0xDC00 + 'z')
$r.Safe3 = Get-SafeText ('ok ' + [char]::ConvertFromUtf32(0x1F600) + ' fine')
$r.Extra = Get-ExtraTag @('q4; governance team', 'ppcs-evil', 'a,b', ('z' * 200))
$r.Delete = Get-Err { Invoke-TrackerRequest -Method DELETE -Path '/x' }

$r.AdfEmpty = (Get-AdfText -Text '' -Href 'https://learn.microsoft.com/x').text
$fb = [pscustomobject]@{ Link = @([pscustomobject]@{ Url = 'https://learn.microsoft.com/en-us/power-platform/admin/welcome-content'; Title = [string][char]0x200B }) }
$r.LinkTitle = Get-LinkTitle 'https://learn.microsoft.com/en-us/power-platform/admin/welcome-content' $fb
$r.TextStart = Get-TextStart (('x' * 9) + [char]::ConvertFromUtf32(0x1F600) + 'yy') 10
$r.SeverityLimit = @((Get-SeverityLimit 'hIgH'), (Get-SeverityLimit 'Low'), (Get-SeverityLimit 'CRITICAL'))
$r.Managed = @((Test-ManagedTag 'ppcs-governance' 'k'), (Test-ManagedTag 'k' 'k'), (Test-ManagedTag 'ppcs-severity-low' 'k'), (Test-ManagedTag 'ppcs-key-other-1-12345678' 'k'), (Test-ManagedTag 'hand' 'k'))
$summaryOk = [pscustomobject]@{ Outcome = [pscustomobject]@{ Class = 'OK' }; Parameters = [pscustomobject]@{ Profile = 'Standard' } }
$summaryIncomplete = [pscustomobject]@{ Outcome = [pscustomobject]@{ Class = 'INCOMPLETE' }; Parameters = [pscustomobject]@{ Profile = 'Standard' } }
$summaryNoOutcome = [pscustomobject]@{ Parameters = [pscustomobject]@{ Profile = 'Standard' } }
$summaryNoProfile = [pscustomobject]@{ Outcome = [pscustomobject]@{ Class = 'OK' }; Parameters = [pscustomobject]@{ SkipEntra = $false } }
$r.Complete = @((Get-RunCompleteness $summaryOk).Complete, (Get-RunCompleteness $summaryIncomplete).Complete, (Get-RunCompleteness $summaryNoOutcome).Complete, (Get-RunCompleteness $summaryNoProfile).Complete)
[pscustomobject]$r
'@
    Assert-That ($unit.Retry7 -eq 7 -and $unit.RetryDate -ge 25 -and $unit.RetryDate -le 31 -and $unit.RetryHuge -eq 120 -and $unit.RetryZero -eq 3 -and $unit.RetryWord -eq 3 -and $unit.RetryEmpty -eq 3 -and $unit.RetryPast -eq 3) "Retry-After: seconds or an HTTP date, never more than the cap, and the default for anything else ($($unit.Retry7), $($unit.RetryDate), $($unit.RetryHuge), $($unit.RetryZero), $($unit.RetryWord), $($unit.RetryEmpty), $($unit.RetryPast))."
    Assert-That ($unit.LimitShort -ceq 'Short text.' -and $unit.LimitSentence.Length -le 200 -and $unit.LimitSentence.EndsWith('here.' + $unit.Mark) -and $unit.LimitNoSpace.Length -le 100 -and $unit.LimitNoSpace.EndsWith($unit.Mark)) "Limit-Text: a short text is kept, a long one is cut at the end of a sentence (or at the limit) and says so: '$($unit.LimitSentence)'"
    Assert-That ($unit.LimitPair.Length -le 200 -and $unit.LimitPair -notmatch '[\uD800-\uDBFF](?![\uDC00-\uDFFF])' -and -not $unit.LimitPair.Contains([char]::ConvertFromUtf32(0x1F600))) 'Limit-Text: a text is never cut in the middle of a surrogate pair.'
    Assert-That ($unit.LimitLines.Length -le 300 -and $unit.LimitLines.EndsWith('without a full stop' + $unit.Mark)) "Limit-Text: with no sentence end, a text is cut at the end of a line: '$($unit.LimitLines)'"
    Assert-That ($unit.Tag1 -ceq 'power-platform-admin-coe' -and $unit.Tag2 -ceq ('a' * 20) -and $unit.Tag3 -ceq '') "Tags and labels hold lowercase letters, digits and hyphens only: '$($unit.Tag1)'."
    Assert-That ($unit.Key1 -ceq $unit.Key2 -and $unit.Key1 -cne $unit.Key3 -and $unit.Key1 -cne $unit.Key4 -and $unit.Key1 -cmatch '^ppcs-key-abcd1234-6-1-[0-9a-f]{8}$') "Key: the same tenant, ID and title (any case and spacing) give one key; another title or tenant gives another: $($unit.Key1), $($unit.Key2), $($unit.Key3), $($unit.Key4)"
    Assert-That ($unit.PartTenant -ceq 'abcd1234' -and $unit.PartId -ceq '6-1' -and $unit.PartHash -ceq $unit.Key1.Substring($unit.Key1.Length - 8) -and @($unit.PartBad | Where-Object { -not $_ }).Count -eq 0) 'Key: it is read back into tenant, ID and hash, and a tag that is not a key is not read as one.'
    $learnBadLeft = @($unit.LearnBad | Where-Object { $_ })
    $learnEscapedBad = @($unit.LearnEscaped | Where-Object { $_ -and $_ -notmatch '^https://learn\.microsoft\.com/[^\s"''<>]*$' })
    Assert-That ($unit.LearnGood -ceq 'https://learn.microsoft.com/en-us/power-platform/admin/welcome-content' -and $learnBadLeft.Count -eq 0 -and $learnEscapedBad.Count -eq 0) "Learn links: only https://learn.microsoft.com (no other host, scheme, port or user name), and nothing a link could break out of (left: $($learnBadLeft -join ' ') $($learnEscapedBad -join ' '))."
    $httpsBadLeft = @($unit.HttpsBad | Where-Object { $_ })
    Assert-That ($unit.HttpsGood -ceq 'https://reports.contoso.example/ppcs/latest' -and $httpsBadLeft.Count -eq 0) "-ReportUrl: only an https address without a user name is linked (left: $($httpsBadLeft -join ' '))."
    Assert-That ($unit.Edition1 -eq 'JiraCloud' -and $unit.Edition2 -eq 'JiraCloud' -and $unit.Edition3 -eq 'JiraDataCenter' -and $unit.Edition4 -eq 'JiraDataCenter' -and $unit.Edition5 -eq 'JiraCloud' -and $unit.AdoHost -eq 'dev.azure.com') "-JiraEdition Auto: atlassian.net and api.atlassian.com are Cloud, other hosts are Data Center, and a person can say so ($($unit.Edition1), $($unit.Edition2), $($unit.Edition3), $($unit.Edition4), $($unit.Edition5))."
    Assert-That ($unit.ErrHttp -match 'must be an https address' -and $unit.ErrLoopback -match 'must be an https address' -and $unit.ErrAdoHttp -match 'must be an https address') "https is enforced: http is refused (also for a loopback address, unless the test seam is set): $($unit.ErrHttp) / $($unit.ErrLoopback) / $($unit.ErrAdoHttp)"
    Assert-That ($unit.ErrUser -match 'must not contain a user name' -and $unit.ErrQuery -match 'must not have a query string' -and $unit.ErrKey -match 'is not a Jira project key' -and $unit.ErrAdoProject -match 'must be the organization address' -and $unit.ErrAdoVersion -match 'is not an API version') "Addresses and names that are not valid are refused with a message: $($unit.ErrUser) / $($unit.ErrQuery) / $($unit.ErrKey) / $($unit.ErrAdoProject) / $($unit.ErrAdoVersion)"
    Assert-That ($unit.Scrub1 -notmatch 'SUPERSECRETVALUE' -and $unit.Scrub1 -notmatch 'abcdefghijklmnop1234' -and $unit.Scrub1 -notmatch 'QWxhZGRpbjpvcGVuc2VzYW1l' -and $unit.Scrub1 -match '\*\*\*') "Protect-PublishText: the secret, a Bearer value and a Basic value are removed: $($unit.Scrub1)"
    Assert-That ($unit.Scrub2 -notmatch 'abc123' -and $unit.Scrub2 -notmatch 'eyJhbGci' -and $unit.Scrub2 -match 'https://example\.com/path\?\*\*\*') "Protect-PublishText: a query string and a token (JWT) are removed: $($unit.Scrub2)"
    Assert-That ($unit.Scrub3 -notmatch '[\r\n\t]' -and $unit.Scrub3.Length -le 100 -and $unit.Scrub3.EndsWith('...')) 'Protect-PublishText: text from a service becomes one line and is cut at the limit.'
    Assert-That ($unit.Safe1 -ceq "abcd`ne" -and $unit.Safe2 -ceq 'xyz' -and $unit.Safe3 -ceq ('ok ' + [char]::ConvertFromUtf32(0x1F600) + ' fine')) "Get-SafeText: control, bidirectional and zero-width characters and lone surrogates go, a real pair stays: '$($unit.Safe1)' '$($unit.Safe2)'"
    Assert-That (($unit.Extra -join '|') -ceq ('q4|governance-team|a|b|' + ('z' * 100))) "-Tag: tags are split at ; and , and made of one word, the ppcs namespace is not allowed, and a tag is at most 100 characters: $($unit.Extra -join '|')"
    Assert-That ($unit.Delete -match 'does not belong to the set') "There is no way to send a DELETE: the request function accepts GET, POST, PATCH and PUT only: $($unit.Delete)"
    Assert-That ($unit.AdfEmpty -ceq 'https://learn.microsoft.com/x' -and $unit.LinkTitle -ceq 'Welcome content' -and $unit.TextStart -ceq ('x' * 9)) "Unicode: a link title that is only removed characters falls back to the address (or the last part of it), and a title is cut before a surrogate pair, not in it ('$($unit.LinkTitle)')."
    Assert-That (($unit.SeverityLimit -join ',') -eq '1,3,0' -and ($unit.Managed -join ',') -eq 'True,True,True,False,False' -and ($unit.Complete -join ',') -eq 'True,False,False,False') "Severity names in any case, the tags the script manages (the tool tag, its own key, severity, area, owner and effort; not another tenant's key) and a run is complete only with the outcome OK and a known profile ($($unit.SeverityLimit -join ','), $($unit.Managed -join ','), $($unit.Complete -join ','))."
    $unitFallback = Invoke-ScriptUnit ("`$map = Read-HandoffFallback '" + (Join-Path $repo 'docs\sample-report').Replace("'", "''") + "'`n[pscustomobject]@{ Keys = @(`$map.Keys) }")
    $idCounts = @($csvAdo | ForEach-Object { [regex]::Match($_.Title, '^PPCS (\d+\.\d+):').Groups[1].Value } | Group-Object)
    $repeatedId = @($idCounts | Where-Object { $_.Count -gt 1 })[0].Name
    $singleId = @($idCounts | Where-Object { $_.Count -eq 1 })[0].Name
    Assert-That ($repeatedId -and $singleId -and @($unitFallback.Keys) -notcontains $repeatedId -and @($unitFallback.Keys) -contains $singleId -and @($unitFallback.Keys | Where-Object { $_ -like "$repeatedId|*" }).Count -ge 2) "Hand-off fallback: a row is known by its ID alone only when the ID has one row, so that another finding's owner and links are never taken (ID $repeatedId has several rows, ID $singleId has one)."

    # ================================================================== across all the runs above, and the script itself
    $secrets = @($AllSecret) + @($WrongPat)
    $leaked = @($secrets | Where-Object { $s = $_; @($AllText | Where-Object { $_.Contains($s) }).Count -gt 0 })
    Assert-That ($AllText.Count -gt 60 -and $leaked.Count -eq 0) "Across all $($AllText.Count) runs: no secret (and no Base64 form of one) may appear in any output, error, verbose text or result file (leaked: $($leaked.Count))."
    $methods = @($AllLog | ForEach-Object { $_.Method } | Sort-Object -Unique)
    Assert-That ($AllLog.Count -gt 300 -and @($methods | Where-Object { $_ -notin 'GET', 'POST', 'PATCH', 'PUT' }).Count -eq 0) "Across all runs: only GET, POST, PATCH and PUT were used, nothing was deleted ($($methods -join ', ') in $($AllLog.Count) requests)."
    Assert-That (@($AllLog | Where-Object { $_.Server -eq 'Other' }).Count -eq 0) 'Across all runs: no request, and so no Authorization header, ever reached a host other than the one configured.'
    $scriptText = [System.IO.File]::ReadAllText($ScriptPath)
    Assert-That ($scriptText -cnotmatch '\bDELETE\b') 'The script never names the DELETE method.'
    Assert-That (-not ($scriptText -match 'Invoke-(WebRequest|RestMethod)' -and $scriptText -match '-Headers')) 'The script sends its requests with one HttpClient that never follows a redirect, not with Invoke-WebRequest or Invoke-RestMethod.'

    # ================================================================== the checks themselves: a rule that cannot fail proves nothing, so each rule is also run against a broken copy
    # (this part comes last because a broken copy leaks and writes on purpose; what it records is not part of the checks above)
    $runProbe = Write-RunFolder 'probe' (Get-RunFinding) (Get-BaseSummary)
    $partialFinding = @((Get-RunFinding) | Where-Object { $_.Id -notin '9.1', '7.4' })
    $partialSummary = Get-BaseSummary
    $partialSummary.Parameters.Profile = 'Quick'
    $runPartial = Write-RunFolder 'probe-partial' $partialFinding $partialSummary
    $incompleteSummary = Get-BaseSummary
    $incompleteSummary.Outcome.Class = 'INCOMPLETE'
    $runIncomplete = Write-RunFolder 'probe-incomplete' $partialFinding $incompleteSummary
    $notVerified = [ordered]@{}
    $base10 = @((Get-BaseFinding) | Where-Object { $_.Id -eq '10.2' })[0]
    foreach ($k in $base10.Keys) { $notVerified[$k] = $base10[$k] }
    $notVerified['Id'] = '11.2'
    $notVerified['Topic'] = 11
    $notVerified['Title'] = 'Evidence could not be read'
    $notVerified['Key'] = 'F099'
    $runUnavailable = Write-RunFolder 'probe-unavailable' @(@((Get-RunFinding) | Where-Object { $_.Id -ne '11.2' }) + $notVerified) (Get-BaseSummary)
    $runChanged = Write-RunFolder 'probe-changed' (Edit-Finding (Get-RunFinding) '9.1' @{ Value = 'A changed text' }) (Get-BaseSummary)
    $runPass74 = Write-RunFolder 'probe-pass-74' (Edit-Finding (Get-RunFinding) '7.4' @{ Status = 'Pass' }) (Get-BaseSummary)
    $rule = [ordered]@{
        'redirect'           = { param($p) Test-RuleRedirect -Script $p -Run $runProbe }
        'foreign-item'       = { param($p) Test-RuleForeignItem -Script $p -Run $runProbe }
        'foreign-jira-issue' = { param($p) Test-RuleForeignJiraIssue -Script $p -Run $runProbe }
        'html'               = { param($p) Test-RuleHtml -Script $p -Run $runProbe }
        'secret'             = { param($p) Test-RuleSecret -Script $p -Run $runProbe }
        'dry-run'            = { param($p) Test-RuleDryRun -Script $p -Run $runProbe }
        'max-changes'        = { param($p) Test-RuleMaxChange -Script $p -Run $runProbe }
        'rerun'              = { param($p) Test-RuleRerun -Script $p -Run $runProbe }
        'partial-run'        = { param($p) Test-RulePartialRun -Script $p -Run $runProbe -Partial $runPartial }
        'severity-case'      = { param($p) Test-RuleSeverityCase -Script $p -Run $runProbe }
        'secret-host'        = { param($p) Test-RuleSecretHost -Script $p -Run $runProbe }
        'pseudonym'          = { param($p) Test-RulePseudonym -Script $p -RunRedacted $runR }
        'incomplete'         = { param($p) Test-RuleIncomplete -Script $p -Run $runProbe -RunIncomplete $runIncomplete }
        'unavailable'        = { param($p) Test-RuleUnavailable -Script $p -Run $runProbe -RunUnavailable $runUnavailable }
        'create-503'         = { param($p) Test-RuleCreate503 -Script $p -Run $runProbe }
        'revision'           = { param($p) Test-RuleRevision -Script $p -Run $runProbe -RunChanged $runChanged }
        'foreign-tag'        = { param($p) Test-RuleForeignTag -Script $p -Run $runProbe }
        'rollup'             = { param($p) Test-RuleRollup -Script $p -RunRollup $runRoll }
        'result-file'        = { param($p) Test-RuleResultFile -Script $p }
        'comment-refused'    = { param($p) Test-RuleCommentRefused -Script $p -Run $runProbe -RunPass $runPass74 }
        'search-lag'         = { param($p) Test-RuleSearchLag -Script $p -Run $runProbe }
    }
    foreach ($name in $rule.Keys) {
        $script:ProbeNote = ''
        $held = [bool](& $rule[$name] $ScriptPath)
        Assert-That $held "Rule '$name': the script must keep it ($ProbeNote)."
    }
    $breakage = @(
        @{ Name = 'followed-redirect'; Rule = 'redirect'; Find = '$handler.AllowAutoRedirect = $false'; Replace = '$handler.AllowAutoRedirect = $true' }
        @{ Name = 'ado-no-tool-tag-check'; Rule = 'foreign-item'; Find = 'if ($tags -notcontains $script:ToolTag) { continue }'; Replace = 'if ($false) { continue }' }
        @{ Name = 'ado-no-tenant-check'; Rule = 'foreign-item'; Find = '$keys = @($tags | Where-Object { $p = Get-KeyPart $_; $null -ne $p -and $p.Tenant -eq $TenantKey })'; Replace = '$keys = @($tags | Where-Object { $p = Get-KeyPart $_; $null -ne $p })' }
        @{ Name = 'jira-no-tool-label-check'; Rule = 'foreign-jira-issue'; Find = 'if ($labels -notcontains $script:ToolTag) { continue }'; Replace = 'if ($false) { continue }' }
        @{ Name = 'jira-no-tenant-check'; Rule = 'foreign-jira-issue'; Find = '$keys = @($labels | Where-Object { $p = Get-KeyPart $_; $null -ne $p -and $p.Tenant -eq $TenantKey })'; Replace = '$keys = @($labels | Where-Object { $p = Get-KeyPart $_; $null -ne $p })' }
        @{ Name = 'no-html-encoding'; Rule = 'html'; Find = '([System.Net.WebUtility]::HtmlEncode($Text)).Replace('; Replace = '($Text).Replace(' }
        @{ Name = 'no-secret-scrub'; Rule = 'secret'; Find = 'foreach ($s in @($script:Secret)) {'; Replace = 'foreach ($s in @()) {' }
        @{ Name = 'dry-run-writes'; Rule = 'dry-run'; Find = '$apply = [bool]$o.Apply'; Replace = '$apply = $true' }
        @{ Name = 'no-max-changes'; Rule = 'max-changes'; Find = 'if ($over -and $apply) {'; Replace = 'if ($false -and $apply) {' }
        @{ Name = 'rerun-rewrites'; Rule = 'rerun'; Find = 'elseif ($ex.Fingerprint -eq $e.Fingerprint) {'; Replace = 'elseif ($false) {' }
        @{ Name = 'close-in-partial-run'; Rule = 'partial-run'; Find = 'if (-not $Completeness.Complete) { $skipReason = ''Partial'' }'; Replace = 'if ($false) { $skipReason = ''Partial'' }' }
        @{ Name = 'severity-case-sensitive'; Rule = 'severity-case'; Find = @('MinimumSeverity = @(''Critical'', ''High'', ''Medium'', ''Low'' | Where-Object { $_ -ieq $MinimumSeverity })[0]', 'if ($script:SeverityOrder[$i] -ieq $Name) { return $i }'); Replace = @('MinimumSeverity = $MinimumSeverity', 'if ($script:SeverityOrder[$i] -ceq $Name) { return $i }') }
        @{ Name = 'secret-case-sensitive'; Rule = 'secret-host'; Find = '[regex]::Escape($form), ''***'', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)'; Replace = '[regex]::Escape($form), ''***'', [System.Text.RegularExpressions.RegexOptions]::None)' }
        @{ Name = 'redacted-run-applies'; Rule = 'pseudonym'; Find = 'if ($tenant.Pseudonym) {'; Replace = 'if ($false) {' }
        @{ Name = 'incomplete-run-closes'; Rule = 'incomplete'; Find = 'if ($outcome -ne ''OK'') {'; Replace = 'if ($outcome -eq ''FAILED'') {' }
        @{ Name = 'not-verified-check-closes'; Rule = 'unavailable'; Find = 'elseif ($part -and $UnavailableId.ContainsKey($part.Id)) { $skipReason = ''NotVerified'' }'; Replace = 'elseif ($false) { $skipReason = ''NotVerified'' }' }
        @{ Name = 'create-repeated-on-503'; Rule = 'create-503'; Find = '($status -eq 503 -and ($Method -eq ''GET'' -or $Method -eq ''PUT'' -or $Method -eq ''PATCH'' -or $ReadOnly))'; Replace = '($status -eq 503)' }
        @{ Name = 'no-revision-test'; Rule = 'revision'; Find = 'if ($Existing.Rev -gt 0) {'; Replace = 'if ($false) {' }
        @{ Name = 'person-ppcs-tags-removed'; Rule = 'foreign-tag'; Find = 'return ($Tag -ieq $script:ToolTag -or $Tag -ieq $OwnKey -or $Tag -match ''^ppcs-(severity|area|owner|effort)-'')'; Replace = 'return ($Tag -like ''ppcs-*'')' }
        @{ Name = 'rollup-hides-the-fail'; Rule = 'rollup'; Find = '$root = @($members | Where-Object { $_.InScope } | Select-Object -First 1)'; Replace = '$root = @()' }
        @{ Name = 'result-over-the-input'; Rule = 'result-file'; Find = 'Assert-ResultPath $resultFull'; Replace = '[void]$resultFull' }
        @{ Name = 'refused-comment-hidden'; Rule = 'comment-refused'; Find = 'if ($status -in 401, 403) {'; Replace = 'if ($false) {' }
        @{ Name = 'new-issues-not-awaited'; Rule = 'search-lag'; Find = 'if (-not (Wait-JiraSearch -Cfg $cfg -IssueKey $lastCreated)) {'; Replace = 'if ($false) {' }
    )
    foreach ($b in $breakage) {
        $broken = Write-MutantScript -Name $b.Name -Find $b.Find -Replace $b.Replace
        $held = [bool](& $rule[$b.Rule] $broken)
        Assert-That (-not $held) "Breakage '$($b.Name)': the rule '$($b.Rule)' must fail on a script broken this way (otherwise this check could never fail)."
    }
    $mutantCount = $breakage.Count
}
catch {
    # A script that is broken badly enough can leave the test with nothing to look at: that is a failure too, and it is reported with the checks that failed before it.
    $failures.Add("The test stopped at line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)")
    $mutantCount = 0
}
finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks work item publisher checks failed."
}
Write-Output "PASS: $checks work item publisher checks ($mutantCount deliberate breakages of the script were noticed)."
exit 0
