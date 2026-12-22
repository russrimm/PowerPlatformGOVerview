<#
.SYNOPSIS
    Tests the scheduling and alerting companions: the alert decision, alert.json and alert.md, the webhook delivery, the Task Scheduler registration and the templates.
.DESCRIPTION
    Needs no tenant, no internet and no real service. It checks that:
      1. Send-PPCSAlert.ps1 decides as documented for each of its five rules (outcome, gate, new findings, score drop, age), with fixtures built from docs\sample-report that vary the
         outcome, the gate, the new findings (drift-changes.csv), the score change (the previous run next to it, or drift-history.csv) and the age; finds the previous run the way the
         drift feature does (same tenant, not redacted, dated before); and exits with 0, 10 or 1;
      2. alert.json and alert.md hold counts, finding IDs and cleaned titles only (no customer name unless asked, no account, no tenant ID, no policy name, no markup, no webhook address)
         and are written also when nothing needs an alert, but not with -WhatIf;
      3. the webhook delivery works against a server on the loopback address: the real script and the real Invoke-WebRequest run, only the address is rewritten from https to the loopback
         server (the production code never posts to http: it refuses it before any request), and Start-Sleep is replaced so that no test waits. It covers the Teams, Slack and generic
         payloads, a throttled and a failed answer with Retry-After (at most two retries), a redirect that is not followed, a timeout, https only, a dry run that connects nowhere, and an
         address that never appears in any output;
      4. Register-PPCSSchedule.ps1 builds the documented Task Scheduler XML (weekly, monthly, escaped, no secret), quotes command lines the way Windows splits them, refuses bad input,
         registers nothing with -WhatIf and, when Task Scheduler allows it, registers and removes a real task in a scratch folder;
      5. the GitHub Actions and Azure DevOps templates are structurally sound (pinned actions, read-only permissions, secrets only as environment mappings, short artifact retention, the
         tenant data warning, pwsh everywhere) and are not under .github\workflows, and the same checks catch made-up violations;
      6. the companions parse, are ASCII, have help and no Write-Host and (when PSScriptAnalyzer is installed) no lint warning, and docs\scheduling.md names every parameter and exit code and
         its links work;
      7. the command lines that Register-PPCSSchedule.ps1 builds (Certificate with a thumbprint, Certificate with a file, ClientSecret and Az, in the plan and in the task XML) and that the two
         templates contain use only parameters of Invoke-PPCSReview.ps1 and Send-PPCSAlert.ps1, only values those scripts accept for -AuthMethod, -FailOn and the other ValidateSet
         parameters, and the sign-in combinations the review accepts. The parameter blocks are read with the PowerShell parser, so a renamed or removed parameter fails this test.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7.
.PARAMETER RepoPath
    The repository to test. Default: the folder above this one.
.PARAMETER WorkPath
    Keep the scratch folders (run fixtures and alert files) here instead of a temporary folder that is deleted at the end.
.PARAMETER SkipTaskScheduler
    Do not register a real task in a scratch folder of Task Scheduler (it is removed again at once). The checks of the plan and of -WhatIf still run. Use it on a computer where you must not touch Task Scheduler.
.EXAMPLE
    .\tools\Test-ScheduledRuns.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$RepoPath, [string]$WorkPath, [switch]$SkipTaskScheduler)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $RepoPath) { $RepoPath = Split-Path -Parent $toolsDir }
$alertScript = Join-Path $RepoPath 'companions\Send-PPCSAlert.ps1'
$registerScript = Join-Path $RepoPath 'companions\Register-PPCSSchedule.ps1'
$templateDir = Join-Path $RepoPath 'companions\templates'
$sampleDir = Join-Path $RepoPath 'docs\sample-report'
$pwshExe = (Get-Process -Id $PID).Path
$webhookSecret = 'SECRETSEGMENT0123456789'
$savedWebhook = $env:PPCS_ALERT_WEBHOOK
$env:PPCS_ALERT_WEBHOOK = ''

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
$skipped = New-Object System.Collections.Generic.List[string]
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

$work = if ($WorkPath) { $WorkPath } else { Join-Path ([IO.Path]::GetTempPath()) ('ppcs-scheduled-' + [guid]::NewGuid().ToString('N').Substring(0, 8)) }
New-Item -ItemType Directory -Path $work -Force | Out-Null
$caseNumber = 0

# ---- a server on the loopback address that answers from a script, and one that only counts connections (nothing leaves the machine)
if (-not ('ScheduledRunsHook' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;
// Answers every request on 127.0.0.1 from a queue of replies: "<status line>|<Header: value;Header: value>|<body>", or "HANG" (never answers). Keeps every request it saw.
public class ScheduledRunsHook {
    private TcpListener listener;
    public int Port;
    public List<string> Requests = new List<string>();
    public Queue<string> Replies = new Queue<string>();
    public ScheduledRunsHook() {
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
        s.ReadTimeout = 3000;
        System.IO.MemoryStream ms = new System.IO.MemoryStream();
        byte[] buf = new byte[8192];
        int headerEnd = -1;
        int contentLength = 0;
        while (true) {
            int n;
            try { n = s.Read(buf, 0, buf.Length); } catch (Exception) { break; }
            if (n <= 0) break;
            ms.Write(buf, 0, n);
            string text = Encoding.UTF8.GetString(ms.ToArray());
            if (headerEnd < 0) {
                int i = text.IndexOf("\r\n\r\n");
                if (i >= 0) {
                    headerEnd = i + 4;
                    System.Text.RegularExpressions.Match m = System.Text.RegularExpressions.Regex.Match(text.Substring(0, i), "(?im)^content-length:\\s*(\\d+)");
                    contentLength = m.Success ? int.Parse(m.Groups[1].Value) : 0;
                }
            }
            if (headerEnd >= 0 && Encoding.UTF8.GetByteCount(text.Substring(headerEnd)) >= contentLength) break;
        }
        lock (Requests) { Requests.Add(Encoding.UTF8.GetString(ms.ToArray())); }
        string reply = "200 OK||ok";
        lock (Replies) { if (Replies.Count > 0) reply = Replies.Dequeue(); }
        if (reply.StartsWith("HANG")) { Thread.Sleep(6000); return; }
        string[] parts = reply.Split('|');
        string headers = "";
        if (parts.Length > 1 && parts[1].Length > 0) { foreach (string h in parts[1].Split(';')) headers += h.Trim() + "\r\n"; }
        string body = parts.Length > 2 ? parts[2] : "";
        byte[] bodyBytes = Encoding.UTF8.GetBytes(body);
        string head = "HTTP/1.1 " + parts[0] + "\r\n" + headers + "Content-Type: text/plain\r\nContent-Length: " + bodyBytes.Length + "\r\nConnection: close\r\n\r\n";
        byte[] headBytes = Encoding.UTF8.GetBytes(head);
        s.Write(headBytes, 0, headBytes.Length);
        s.Write(bodyBytes, 0, bodyBytes.Length);
        s.Flush();
    }
}
// Counts the connections made to it and closes each at once.
public class ScheduledRunsCounter {
    private TcpListener listener;
    public int Port;
    public int Count;
    public ScheduledRunsCounter() {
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
            Interlocked.Increment(ref Count);
            try { c.Close(); } catch (Exception) { }
        }
    }
}
'@
}

# ---- running the scripts
# A child process, started the way the policy asks (the PowerShell that runs this test), for what the exit code and the error stream show.
function Invoke-Child {
    param([string]$Path, [string[]]$Argument = @(), [hashtable]$Environment = @{})
    $psi = [Diagnostics.ProcessStartInfo]::new($pwshExe)
    foreach ($a in @('-NoProfile', '-File', $Path) + $Argument) { $psi.ArgumentList.Add($a) }
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    foreach ($k in $Environment.Keys) { $psi.Environment[$k] = [string]$Environment[$k] }
    $p = [Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEndAsync()
    $err = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(180000)) { $p.Kill($true); throw "A child process of $Path did not finish within 3 minutes." }
    return [pscustomobject]@{ Exit = $p.ExitCode; Out = $out.Result; Err = $err.Result; All = ($out.Result + "`n" + $err.Result) }
}

# ---- fixtures built from docs\sample-report: only the four files the alert reads
$asOfDefault = [datetime]::new(2026, 12, 20, 12, 0, 0, [DateTimeKind]::Utc)
function Add-Tenant {
    $script:caseNumber++
    $dir = Join-Path $work ('case{0:D3}' -f $script:caseNumber)
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    return $dir
}
function Edit-RunSummary {
    param([string]$Dir, [scriptblock]$Edit, [object[]]$Argument = @())
    $path = Join-Path $Dir 'run-summary.json'
    $text = [IO.File]::ReadAllText($path)
    $generated = [regex]::Match($text, '"GeneratedAt":\s*"([^"]+)"').Groups[1].Value
    $s = $text | ConvertFrom-Json
    & $Edit $s @Argument
    if ($s.GeneratedAt -isnot [string]) { $s.GeneratedAt = $generated }   # ConvertFrom-Json turns the date text into a date
    [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $s -Depth 12))
}
function Edit-Finding {
    param([string]$Dir, [scriptblock]$Edit, [object[]]$Argument = @())
    $path = Join-Path $Dir 'findings.json'
    $f = @([IO.File]::ReadAllText($path) | ConvertFrom-Json)
    $f = @(& $Edit $f @Argument)
    [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $f -Depth 12))
}
function Add-Run {
    param([string]$Tenant, [string]$Folder = 'PPCS-Review-20261214-100000', [scriptblock]$Summary, [switch]$NoDriftFiles, [string[]]$DriftRow)
    $dir = Join-Path $Tenant $Folder
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $files = @('run-summary.json', 'findings.json')
    if (-not $NoDriftFiles) { $files += @('drift-changes.csv', 'drift-history.csv') }
    foreach ($f in $files) { Copy-Item -LiteralPath (Join-Path $sampleDir $f) -Destination (Join-Path $dir $f) }
    if ($Summary) { Edit-RunSummary -Dir $dir -Edit $Summary }
    if ($DriftRow) {
        $csvPath = Join-Path $dir 'drift-changes.csv'
        $csv = [IO.File]::ReadAllText($csvPath)
        if (-not $csv.EndsWith("`n")) { $csv += "`r`n" }
        [IO.File]::WriteAllText($csvPath, $csv + (($DriftRow -join "`r`n") + "`r`n"))
    }
    return $dir
}
# A row of drift-changes.csv for the latest comparison of the sample (2026-11-14 to 2026-12-14).
function Get-DriftRow {
    param([string]$Id, [string]$Title, [string]$Change, [string]$Direction, [string]$Severity, [string]$Run = '2026-12-14 10:00 UTC', [string]$ComparedWith = '2026-11-14 10:00 UTC')
    return ('"{0}","{1}","Control","{2}","{2} {3}","{4}","{5}","{6}","",""' -f $Run, $ComparedWith, $Id, $Title, $Change, $Direction, $Severity)
}

# In process (fast): the real script, with the shadowed Invoke-WebRequest and Start-Sleep below visible to it. It returns the exit code, what the console showed and alert.json.
# The shadows are called from inside the alert script, where $script: means the scope of that script, so they keep their state in $Probe (found by name through the call stack).
$Probe = [pscustomobject]@{ Port = 0; Hook = $null; Calls = 0; Slept = [System.Collections.Generic.List[int]]::new(); Violations = [System.Collections.Generic.List[string]]::new() }
function Start-Sleep {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'The test seam: the alert script runs with its wait only recorded.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'It only records the wait.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'The real cmdlet takes the parameter, so the replacement must accept it.')]
    param([int]$Seconds, [int]$Milliseconds)
    $Probe.Slept.Add($Seconds)
}
function Invoke-WebRequest {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'The test seam: only the address is changed (https to the loopback server) after the script has checked it.')]
    [CmdletBinding()]
    param([uri]$Uri, [string]$Method, $Body, [string]$ContentType, [int]$MaximumRedirection, [switch]$SkipHttpErrorCheck, [int]$TimeoutSec)
    $Probe.Calls++
    if ($Uri.Scheme -ne 'https') { $Probe.Violations.Add("a request to a non-https address ($($Uri.Scheme))") }
    $PSBoundParameters['Uri'] = [uri]"http://127.0.0.1:$($Probe.Port)$($Uri.PathAndQuery)"
    Microsoft.PowerShell.Utility\Invoke-WebRequest @PSBoundParameters
}
function Invoke-Alert {
    param([string]$Run, [hashtable]$Parameter = @{}, [hashtable]$Env = @{})
    $p = @{ RunPath = $Run; AsOf = $asOfDefault }
    foreach ($k in $Parameter.Keys) { $p[$k] = $Parameter[$k] }
    $saved = @{}
    foreach ($k in $Env.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, [string]$Env[$k]) }
    $Probe.Slept.Clear()
    $Probe.Calls = 0
    $Probe.Violations.Clear()
    $errorsBefore = $Error.Count
    $global:LASTEXITCODE = -1
    try { $stream = @(& $alertScript @p 6>&1) }
    finally { foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) } }
    $exit = $LASTEXITCODE
    $text = (@($stream | ForEach-Object { if ($_ -is [System.Management.Automation.InformationRecord]) { [string]$_.MessageData } else { [string]$_ } }) -join "`n")
    # alert.json goes to -OutputPath, else to the run folder (the newest run of a tenant folder), else to the folder itself.
    $outDir = $Run
    if ($p.ContainsKey('OutputPath')) { $outDir = $p['OutputPath'] }
    elseif (-not (Test-Path -LiteralPath (Join-Path $Run 'run-summary.json'))) {
        $child = @(Get-ChildItem -LiteralPath $Run -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'alert.json') })
        if ($child.Count -gt 0) { $outDir = $child[0].FullName }
    }
    $jsonPath = Join-Path $outDir 'alert.json'
    $record = $null
    $raw = ''
    if (Test-Path -LiteralPath $jsonPath) { $raw = [IO.File]::ReadAllText($jsonPath); $record = $raw | ConvertFrom-Json }
    $mdPath = Join-Path $outDir 'alert.md'
    $md = if (Test-Path -LiteralPath $mdPath) { [IO.File]::ReadAllText($mdPath) } else { $null }
    $errorText = (@($Error | Select-Object -First ($Error.Count - $errorsBefore) | ForEach-Object { $_ | Out-String }) -join "`n")
    foreach ($v in $Probe.Violations) { Assert-That $false "The production code made $v." }
    return [pscustomobject]@{ Exit = $exit; Text = $text; Record = $record; Json = $raw; Markdown = $md; Dir = $outDir; ErrorText = $errorText }
}
function Get-RuleStatus {
    param($Result, [string]$Rule)
    return [string](@($Result.Record.Rules | Where-Object { $_.Rule -eq $Rule })[0].Status)
}
function Assert-Decision {
    param([string]$Name, $Result, [int]$Exit, [string[]]$Fired, [hashtable]$Status = @{})
    Assert-That ($Result.Exit -eq $Exit) "$Name`: exit code $($Result.Exit), expected $Exit. Console: $($Result.Text.Substring(0, [Math]::Min(300, $Result.Text.Length)))"
    if ($null -eq $Result.Record) { Assert-That $false "$Name`: alert.json was not written."; return }
    $got = @($Result.Record.Rules | Where-Object { $_.Status -eq 'Fired' } | ForEach-Object { $_.Rule } | Sort-Object)
    Assert-That ((($got -join ',') -eq (($Fired | Sort-Object) -join ','))) "$Name`: fired rules were '$($got -join ',')', expected '$(($Fired | Sort-Object) -join ',')'."
    foreach ($k in $Status.Keys) { Assert-That ((Get-RuleStatus $Result $k) -eq $Status[$k]) "$Name`: rule $k was '$(Get-RuleStatus $Result $k)', expected '$($Status[$k])'." }
    Assert-That ([bool]$Result.Record.Alert -eq ($Exit -eq 10)) "$Name`: Alert in alert.json does not follow the exit code."
}

$env:PPCS_ALERT_DOTSOURCE = '1'
. $alertScript
Remove-Item Env:PPCS_ALERT_DOTSOURCE

try {
# ======================================================================== 1. the decision of the five rules
$okSummary = { param($s) $s.Outcome.Class = 'OK'; $s.Outcome.Reasons = @() }
$generated = [datetime]::new(2026, 12, 14, 10, 0, 0, [DateTimeKind]::Utc)
# An earlier run of the same tenant next to the current one, with its own date and score (the files the alert reads from it: run-summary.json and findings.json).
function Add-Earlier {
    param([string]$Tenant, [string]$When = '2026-11-14', [double]$Score = 70, [scriptblock]$Summary)
    $dir = Add-Run -Tenant $Tenant -Folder ('PPCS-Review-' + $When.Replace('-', '') + '-100000') -NoDriftFiles
    Edit-RunSummary -Dir $dir -Argument @(($When + 'T10:00:00Z'), $Score, $Summary) -Edit {
        param($s, $stamp, $score, $extra)
        $s.GeneratedAt = $stamp
        $s.Scores.Overall = $score
        $s.Outcome.Class = 'OK'
        $s.Outcome.Reasons = @()
        if ($extra) { & $extra $s }
    }
    return $dir
}
# Finding 2.1 "Global Administrator: active members" is a Critical Fail in the sample. These edit its copy in the previous run.
$adminTitle = 'Global Administrator: active members'
$without = { param($f) @($f | Where-Object { -not ($_.Id -eq '2.1' -and $_.Title -eq $adminTitle) }) }
$withStatus = { param($f, $status) foreach ($x in $f) { if ($x.Id -eq '2.1' -and $x.Title -eq $adminTitle) { $x.Status = $status } }; $f }
$gateFailed = { param($s) & $okSummary $s; $s.Gate.Enabled = $true; $s.Gate.FailOn = 'High'; $s.Gate.Passed = $false; $s.Gate.OpenGaps = 3; $s.Gate.Critical = 1; $s.Gate.High = 2 }
$gatePassed = { param($s) & $okSummary $s; $s.Gate.Enabled = $true; $s.Gate.FailOn = 'High'; $s.Gate.Passed = $true }
$gateOff = { param($s) & $okSummary $s; $s.Gate.Enabled = $false; $s.Gate.FailOn = 'High'; $s.Gate.Passed = $false }
$criticalRow = Get-DriftRow -Id '5.9' -Title 'Test control that is new' -Change 'New problem' -Direction 'worse' -Severity 'Critical'

$matrix = @(
    # ---- the outcome
    @{ Name = 'outcome OK: nothing fires'; Summary = $okSummary; Exit = 0; Status = @{ Outcome = 'Passed'; Gate = 'NotEvaluated'; NewFindings = 'Passed'; ScoreDrop = 'Passed'; Age = 'Passed' } }
    @{ Name = 'outcome INCOMPLETE (the sample as it is)'; Exit = 10; Fired = 'Outcome'; Status = @{ Gate = 'NotEvaluated'; NewFindings = 'Passed'; ScoreDrop = 'Passed'; Age = 'Passed' } }
    @{ Name = 'outcome FAILED'; Summary = { param($s) $s.Outcome.Class = 'FAILED' }; Exit = 10; Fired = 'Outcome' }
    @{ Name = 'outcome NOT RELIABLE'; Summary = { param($s) $s.Outcome.Class = 'NOT RELIABLE' }; Exit = 10; Fired = 'Outcome' }
    @{ Name = '-OutcomeLevel Unreliable ignores INCOMPLETE'; Param = @{ OutcomeLevel = 'Unreliable' }; Exit = 0; Status = @{ Outcome = 'Passed' } }
    @{ Name = '-OutcomeLevel Unreliable fires on FAILED'; Summary = { param($s) $s.Outcome.Class = 'FAILED' }; Param = @{ OutcomeLevel = 'Unreliable' }; Exit = 10; Fired = 'Outcome' }
    @{ Name = '-OutcomeLevel Unreliable fires on NOT RELIABLE'; Summary = { param($s) $s.Outcome.Class = 'NOT RELIABLE' }; Param = @{ OutcomeLevel = 'Unreliable' }; Exit = 10; Fired = 'Outcome' }
    @{ Name = 'no Outcome block (older script) is not evaluated, and never counts as a pass'; Summary = { param($s) $s.PSObject.Properties.Remove('Outcome') }; Exit = 0; Status = @{ Outcome = 'NotEvaluated' } }
    # ---- the -FailOn gate
    @{ Name = 'gate failed'; Summary = $gateFailed; Exit = 10; Fired = 'Gate'; Expect = { param($r) Assert-That ($r.Record.Reasons[0] -eq 'The -FailOn High gate failed: 3 open gaps at that level or higher (1 Critical, 2 High).') "gate failed: the reason was '$($r.Record.Reasons[0])'." } }
    @{ Name = 'gate passed'; Summary = $gatePassed; Exit = 0; Status = @{ Gate = 'Passed' } }
    @{ Name = 'gate off in the review (-FailOn not used) is not evaluated even if Passed is false'; Summary = $gateOff; Exit = 0; Status = @{ Gate = 'NotEvaluated' } }
    @{ Name = 'no Gate block is not evaluated'; Summary = { param($s) & $okSummary $s; $s.PSObject.Properties.Remove('Gate') }; Exit = 0; Status = @{ Gate = 'NotEvaluated' } }
    # ---- new findings, from the latest comparison in drift-changes.csv
    @{ Name = 'a Critical control problem in the latest comparison'; Summary = $okSummary; Drift = @($criticalRow); Exit = 10; Fired = 'NewFindings'
        Expect = { param($r) Assert-That ($r.Record.Counts.NewFindings -eq 1 -and $r.Record.TopFindings[0].Id -eq '5.9' -and $r.Record.TopFindings[0].New -eq $true -and $r.Record.TopFindings[0].Title -eq 'Test control that is new') 'a new Critical control: it should be the first top finding, marked new.' } }
    @{ Name = 'a High control that got worse'; Summary = $okSummary; Drift = @(Get-DriftRow -Id '5.8' -Title 'Worse control' -Change 'Got worse' -Direction 'worse' -Severity 'High'); Exit = 10; Fired = 'NewFindings' }
    @{ Name = 'a High control whose acceptance lapsed'; Summary = $okSummary; Drift = @(Get-DriftRow -Id '5.7' -Title 'Lapsed control' -Change 'Acceptance lapsed' -Direction 'worse' -Severity 'High'); Exit = 10; Fired = 'NewFindings' }
    @{ Name = 'two worse controls are two new findings'; Summary = $okSummary; Drift = @($criticalRow, (Get-DriftRow -Id '5.8' -Title 'Worse control' -Change 'Got worse' -Direction 'worse' -Severity 'High')); Exit = 10; Fired = 'NewFindings'
        Expect = { param($r) Assert-That ($r.Record.Counts.NewFindings -eq 2) "two worse controls: Counts.NewFindings was $($r.Record.Counts.NewFindings)." } }
    @{ Name = 'a Medium problem is not new at the default severities (the sample row)'; Summary = $okSummary; Exit = 0; Status = @{ NewFindings = 'Passed' } }
    @{ Name = '-NewFindingSeverity Medium counts the Medium row'; Summary = $okSummary; Param = @{ NewFindingSeverity = @('Critical', 'High', 'Medium') }; Exit = 10; Fired = 'NewFindings'
        Expect = { param($r) Assert-That ($r.Record.Counts.NewFindings -eq 1) "Medium severity: Counts.NewFindings was $($r.Record.Counts.NewFindings)." } }
    @{ Name = 'a Critical row that is an improvement is not new'; Summary = $okSummary; Drift = @(Get-DriftRow -Id '5.6' -Title 'Better control' -Change 'Improved' -Direction 'better' -Severity 'Critical'); Exit = 0; Status = @{ NewFindings = 'Passed' } }
    @{ Name = 'a Critical row of an older comparison is not new'; Summary = $okSummary; Drift = @(Get-DriftRow -Id '5.5' -Title 'Old control' -Change 'New problem' -Direction 'worse' -Severity 'Critical' -Run '2026-11-14 10:00 UTC' -ComparedWith '2026-10-15 10:00 UTC'); Exit = 0; Status = @{ NewFindings = 'Passed' } }
    @{ Name = 'drift-changes.csv of another run is not used (no previous run to compare with)'; Summary = { param($s) & $okSummary $s; $s.GeneratedAt = '2026-12-15T10:00:00Z' }; Exit = 0; Status = @{ NewFindings = 'NotEvaluated' } }
    # ---- new findings, from the findings of the two runs (no drift files)
    @{ Name = 'same findings in the previous run: nothing is new'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 62 }; Exit = 0; Status = @{ NewFindings = 'Passed'; ScoreDrop = 'Passed' } }
    @{ Name = 'a Critical Fail missing in the previous run is new'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 62; Drop = $true }; Exit = 10; Fired = 'NewFindings'
        Expect = { param($r) Assert-That ($r.Record.Counts.NewFindings -eq 1 -and $r.Record.TopFindings[0].Id -eq '2.1' -and $r.Record.TopFindings[0].New -eq $true) 'a finding missing in the previous run should be the first top finding, marked new.'; Assert-That ($r.Record.ComparedWith -eq '2026-11-14') "compared with '$($r.Record.ComparedWith)'." } }
    @{ Name = 'Warning in the previous run, Fail now: got worse'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 62; Status = 'Warning' }; Exit = 10; Fired = 'NewFindings' }
    @{ Name = 'Accepted in the previous run, Fail now: acceptance lapsed'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 62; Status = 'Accepted' }; Exit = 10; Fired = 'NewFindings' }
    @{ Name = 'Pass in the previous run, Fail now: got worse'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 62; Status = 'Pass' }; Exit = 10; Fired = 'NewFindings' }
    @{ Name = 'Unavailable in the previous run, Fail now: new problem'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 62; Status = 'Unavailable' }; Exit = 10; Fired = 'NewFindings' }
    @{ Name = 'a redacted run is not compared by findings (the titles are pseudonyms)'; Summary = { param($s) & $okSummary $s; $s.Redacted = $true }; NoDrift = $true; Earlier = @{ Score = 62; Drop = $true }; Exit = 0; Status = @{ NewFindings = 'NotEvaluated' } }
    # ---- the maturity score
    @{ Name = 'score 70 to 62 (minus 8) fires at the default of 5'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 70 }; Exit = 10; Fired = 'ScoreDrop'
        Expect = { param($r) Assert-That ($r.Record.ScoreChange -eq -8 -and $r.Record.PreviousScore -eq 70 -and $r.Record.Score -eq 62 -and $r.Record.ComparedWith -eq '2026-11-14') "score 70 to 62: change $($r.Record.ScoreChange), before $($r.Record.PreviousScore), now $($r.Record.Score), compared with '$($r.Record.ComparedWith)'." } }
    @{ Name = 'score minus 4 does not fire'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 66 }; Exit = 0; Status = @{ ScoreDrop = 'Passed' } }
    @{ Name = 'score minus 5 (exactly the limit) fires'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 67 }; Exit = 10; Fired = 'ScoreDrop' }
    @{ Name = 'score minus 5.5 fires'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 67.5 }; Exit = 10; Fired = 'ScoreDrop' }
    @{ Name = '-ScoreDropPoints 10 lets minus 8 pass'; Summary = $okSummary; NoDrift = $true; Param = @{ ScoreDropPoints = 10 }; Earlier = @{ Score = 70 }; Exit = 0; Status = @{ ScoreDrop = 'Passed' } }
    @{ Name = '-ScoreDropPoints 3 fires on minus 4'; Summary = $okSummary; NoDrift = $true; Param = @{ ScoreDropPoints = 3 }; Earlier = @{ Score = 66 }; Exit = 10; Fired = 'ScoreDrop' }
    @{ Name = 'a better score never fires'; Summary = $okSummary; NoDrift = $true; Earlier = @{ Score = 40 }; Exit = 0; Status = @{ ScoreDrop = 'Passed' } }
    @{ Name = 'a run that was not rated has no score to compare'; Summary = { param($s) & $okSummary $s; $s.Scores.Overall = $null }; NoDrift = $true; Earlier = @{ Score = 70 }; Exit = 0; Status = @{ ScoreDrop = 'NotEvaluated' } }
    @{ Name = 'without a previous run, drift-history.csv (58 before this run, 62 now) is used'; Summary = $okSummary; Exit = 0; Status = @{ ScoreDrop = 'Passed' }
        Expect = { param($r) Assert-That ($r.Record.ScoreChange -eq 4 -and $r.Record.PreviousScore -eq 58) "drift-history.csv: change $($r.Record.ScoreChange), before $($r.Record.PreviousScore)." } }
    @{ Name = 'drift-history.csv with 75 before this run fires'; Summary = $okSummary; Before = { param($r) $p = Join-Path $r 'drift-history.csv'; [IO.File]::WriteAllText($p, ([IO.File]::ReadAllText($p) -replace '(?m)^("2026-11-14 10:00 UTC","[^"]*","[^"]*",)"58"', '$1"75"')) }; Exit = 10; Fired = 'ScoreDrop' }
    @{ Name = 'no previous run and no drift-history.csv: nothing to compare'; Summary = $okSummary; NoDrift = $true; Exit = 0; Status = @{ ScoreDrop = 'NotEvaluated'; NewFindings = 'NotEvaluated' } }
    # ---- the age of the run (the watchdog)
    @{ Name = 'age: exactly 35 days is not older than 35 days'; Summary = $okSummary; Param = @{ AsOf = $generated.AddDays(35) }; Exit = 0; Status = @{ Age = 'Passed' } }
    @{ Name = 'age: one minute over 35 days fires'; Summary = $okSummary; Param = @{ AsOf = $generated.AddDays(35).AddMinutes(1) }; Exit = 10; Fired = 'Age' }
    @{ Name = 'age: -MaxRunAgeDays 10 fires at 10.5 days'; Summary = $okSummary; Param = @{ MaxRunAgeDays = 10; AsOf = $generated.AddDays(10.5) }; Exit = 10; Fired = 'Age' }
    @{ Name = 'age: -MaxRunAgeDays 10 passes at 9.9 days'; Summary = $okSummary; Param = @{ MaxRunAgeDays = 10; AsOf = $generated.AddDays(9.9) }; Exit = 0; Status = @{ Age = 'Passed' } }
    # ---- choosing the rules
    @{ Name = '-Rule Outcome only'; Param = @{ Rule = @('Outcome') }; Exit = 10; Fired = 'Outcome'; Status = @{ Gate = 'Off'; NewFindings = 'Off'; ScoreDrop = 'Off'; Age = 'Off' } }
    @{ Name = '-Rule Gate,Age leaves the INCOMPLETE outcome alone'; Param = @{ Rule = @('Gate', 'Age') }; Exit = 0; Status = @{ Outcome = 'Off'; Gate = 'NotEvaluated'; Age = 'Passed' } }
    @{ Name = '-Rule Age only fires on an old run and nothing else'; Param = @{ Rule = @('Age'); AsOf = $generated.AddDays(40) }; Exit = 10; Fired = 'Age'; Status = @{ Outcome = 'Off' } }
)
foreach ($m in $matrix) {
    $tenantDir = Add-Tenant
    $runDir = Add-Run -Tenant $tenantDir -Summary $m.Summary -DriftRow $m.Drift -NoDriftFiles:([bool]$m.NoDrift)
    if ($m.Earlier) {
        $earlierDir = Add-Earlier -Tenant $tenantDir -Score $m.Earlier.Score
        if ($m.Earlier.Drop) { Edit-Finding -Dir $earlierDir -Edit $without }
        if ($m.Earlier.Status) { Edit-Finding -Dir $earlierDir -Edit $withStatus -Argument @($m.Earlier.Status) }
    }
    if ($m.Before) { & $m.Before $runDir }
    $result = Invoke-Alert -Run $runDir -Parameter $(if ($m.Param) { $m.Param } else { @{} })
    Assert-Decision -Name $m.Name -Result $result -Exit $m.Exit -Fired $(if ($m.Fired) { @($m.Fired) } else { @() }) -Status $(if ($m.Status) { $m.Status } else { @{} })
    $firstLine = if ($null -ne $result.Markdown) { ($result.Markdown -split "`n")[0] } else { '(no alert.md)' }
    Assert-That ($firstLine -eq $(if ($m.Exit -eq 10) { 'GOVerview alert: ALERT' } else { 'GOVerview alert check: no alert' })) "$($m.Name): the first line of alert.md is '$firstLine'."
    if ($m.Expect -and $null -ne $result.Record) { & $m.Expect $result }
}

# ======================================================================== 2. the previous run next to the run, folders, and bad input
$otherTenant = '11111111-2222-3333-4444-555555555555'
$siblingCases = @(
    @{ Name = 'a run of another tenant next to it is not the previous run'; Sibling = @(@{ Score = 90; Summary = { param($s) $s.Tenant = $otherTenant } }); Exit = 0; Status = @{ ScoreDrop = 'NotEvaluated'; NewFindings = 'NotEvaluated' } }
    @{ Name = 'the tenant ID is compared without regard to case'; Sibling = @(@{ Score = 70; Summary = { param($s) $s.Tenant = $s.Tenant.ToUpperInvariant() } }); Exit = 10; Fired = 'ScoreDrop' }
    @{ Name = 'a run made with -Redact is not the previous run'; Sibling = @(@{ Score = 70; Summary = { param($s) $s.Redacted = $true } }); Exit = 0; Status = @{ ScoreDrop = 'NotEvaluated' } }
    @{ Name = 'a run dated after the run is not the previous run'; Sibling = @(@{ When = '2027-01-14'; Score = 70 }); Exit = 0; Status = @{ ScoreDrop = 'NotEvaluated' } }
    @{ Name = 'the nearest earlier run is used when there are two'; Sibling = @(@{ When = '2026-10-14'; Score = 50 }, @{ When = '2026-11-14'; Score = 70 }); Exit = 10; Fired = 'ScoreDrop'
        Expect = { param($r) Assert-That ($r.Record.PreviousScore -eq 70 -and $r.Record.ComparedWith -eq '2026-11-14') "two earlier runs: compared with '$($r.Record.ComparedWith)' (score $($r.Record.PreviousScore))." } }
    @{ Name = 'a folder with another kind of run-summary.json is skipped'; Sibling = @(@{ Raw = '{"Foo":1}'; When = '2026-11-20' }, @{ Score = 70 }); Exit = 10; Fired = 'ScoreDrop' }
    @{ Name = 'a folder with a broken run-summary.json is skipped'; Sibling = @(@{ Raw = 'this is not json'; When = '2026-11-20' }, @{ Score = 70 }); Exit = 10; Fired = 'ScoreDrop' }
)
foreach ($c in $siblingCases) {
    $tenantDir = Add-Tenant
    $runDir = Add-Run -Tenant $tenantDir -Summary $okSummary -NoDriftFiles
    foreach ($sib in $c.Sibling) {
        $when = if ($sib.When) { $sib.When } else { '2026-11-14' }
        if ($sib.Raw) {
            $rawDir = Join-Path $tenantDir ('PPCS-Review-' + $when.Replace('-', '') + '-100000')
            New-Item -ItemType Directory -Path $rawDir -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $rawDir 'run-summary.json'), $sib.Raw)
        }
        else { [void](Add-Earlier -Tenant $tenantDir -When $when -Score $sib.Score -Summary $sib.Summary) }
    }
    $result = Invoke-Alert -Run $runDir
    Assert-Decision -Name $c.Name -Result $result -Exit $c.Exit -Fired $(if ($c.Fired) { @($c.Fired) } else { @() }) -Status $(if ($c.Status) { $c.Status } else { @{} })
    if ($c.Expect -and $null -ne $result.Record) { & $c.Expect $result }
}

$tenantDir = Add-Tenant
$runDir = Add-Run -Tenant $tenantDir -Summary $okSummary -NoDriftFiles
$away = Add-Earlier -Tenant (Join-Path $work 'elsewhere') -Score 70
Assert-Decision -Name '-PreviousRunPath outside the folder' -Result (Invoke-Alert -Run $runDir -Parameter @{ PreviousRunPath = $away }) -Exit 10 -Fired @('ScoreDrop')
Assert-Decision -Name '-HistoryPath names the folder to look in' -Result (Invoke-Alert -Run $runDir -Parameter @{ HistoryPath = (Split-Path -Parent $away) }) -Exit 10 -Fired @('ScoreDrop')

# A tenant folder: the newest run is judged, and the files go into it.
$tenantDir = Add-Tenant
[void](Add-Earlier -Tenant $tenantDir -Score 62)
[void](Add-Run -Tenant $tenantDir)
$result = Invoke-Alert -Run $tenantDir
Assert-Decision -Name 'a tenant folder: the newest of two runs' -Result $result -Exit 10 -Fired @('Outcome')
Assert-That ($result.Json.Contains('"GeneratedAt": "2026-12-14T10:00:00Z"') -and $result.Dir -like '*PPCS-Review-20261214-100000') "A tenant folder: the newest run should be judged and hold the files (files in $($result.Dir))."
$tenantDir = Add-Tenant
[void](Add-Run -Tenant $tenantDir -Summary $okSummary)
[void](Add-Earlier -Tenant $tenantDir -When '2026-11-20' -Score 62 -Summary { param($s) $s.Tenant = $otherTenant })
$result = Invoke-Alert -Run $tenantDir
Assert-That (@($result.Record.Notes | Where-Object { $_ -like '*more than one tenant*' }).Count -eq 1) "A folder with runs of two tenants should say so in the notes (notes: $(@($result.Record.Notes) -join ' | '))."

# A folder with no run at all is itself the alert of the watchdog.
$emptyDir = Join-Path $work 'no-run-yet'
New-Item -ItemType Directory -Path $emptyDir -Force | Out-Null
$result = Invoke-Alert -Run $emptyDir
Assert-Decision -Name 'a folder with no run' -Result $result -Exit 10 -Fired @('Age') -Status @{ Outcome = 'NotEvaluated'; Gate = 'NotEvaluated'; NewFindings = 'NotEvaluated'; ScoreDrop = 'NotEvaluated' }
Assert-That ($result.Record.Verdict -eq 'No review run was found.' -and $result.Record.Outcome -eq 'No run' -and $null -eq $result.Record.Run) 'A folder with no run: the record should say that no run was found.'
Assert-Decision -Name 'a folder with no run, without the Age rule' -Result (Invoke-Alert -Run $emptyDir -Parameter @{ Rule = @('Outcome') }) -Exit 0 -Fired @() -Status @{ Outcome = 'NotEvaluated' }

# Findings that cannot be read, and a change of coverage, are said in the notes.
$tenantDir = Add-Tenant
$runDir = Add-Run -Tenant $tenantDir -Summary { param($s) $s.Drift.CoverageChanged = $true } -DriftRow @($criticalRow)
Remove-Item -LiteralPath (Join-Path $runDir 'findings.json')
$result = Invoke-Alert -Run $runDir
Assert-Decision -Name 'findings.json missing, new finding from drift-changes.csv' -Result $result -Exit 10 -Fired @('Outcome', 'NewFindings')
Assert-That (@($result.Record.TopFindings).Count -eq 1 -and $result.Record.TopFindings[0].Id -eq '5.9') 'Without findings.json the new finding of drift-changes.csv should still be listed.'
Assert-That (@($result.Record.Notes | Where-Object { $_ -like '*findings.json could not be read*' }).Count -eq 1 -and @($result.Record.Notes | Where-Object { $_ -like '*coverage changed*' }).Count -eq 1) "The notes should say that findings.json is missing and that coverage changed (notes: $(@($result.Record.Notes) -join ' | '))."

# Bad input ends with exit code 1 and a message with what to do, and writes nothing.
$tenantDir = Add-Tenant
$runDir = Add-Run -Tenant $tenantDir -Summary $okSummary
$brokenDir = Add-Run -Tenant (Add-Tenant) -Folder 'broken'
[IO.File]::WriteAllText((Join-Path $brokenDir 'run-summary.json'), 'this is not json')
$wrongDir = Add-Run -Tenant (Add-Tenant) -Folder 'wrong'
[IO.File]::WriteAllText((Join-Path $wrongDir 'run-summary.json'), '{"Foo":1}')
$emptyRun = Join-Path $work 'not-a-run'
New-Item -ItemType Directory -Path $emptyRun -Force | Out-Null
$badInput = @(
    @{ Name = 'a run folder that does not exist'; Argument = @('-RunPath', (Join-Path $work 'does-not-exist')); Error = 'ERROR: The run folder was not found' }
    @{ Name = 'no -RunPath'; Argument = @(); Error = 'ERROR: No run folder was given' }
    @{ Name = 'a run-summary.json that is not JSON'; Argument = @('-RunPath', $brokenDir); Error = 'ERROR: The run folder cannot be used: run-summary.json is not valid JSON' }
    @{ Name = 'a run-summary.json that is not a review summary'; Argument = @('-RunPath', $wrongDir); Error = 'ERROR: The run folder cannot be used: run-summary.json is not the summary of a review run' }
    @{ Name = '-PreviousRunPath of another tenant'; Argument = @('-RunPath', $runDir, '-PreviousRunPath', (Add-Earlier -Tenant (Join-Path $work 'other-tenant-runs') -Summary { param($s) $s.Tenant = $otherTenant })); Error = 'ERROR: The previous run belongs to another tenant' }
    @{ Name = '-PreviousRunPath that is not a run'; Argument = @('-RunPath', $runDir, '-PreviousRunPath', $emptyRun); Error = 'ERROR: The previous run cannot be used' }
    @{ Name = '-HistoryPath that does not exist'; Argument = @('-RunPath', $runDir, '-HistoryPath', (Join-Path $work 'no-history')); Error = 'ERROR: The history folder was not found' }
    @{ Name = '-ReportUrl with http'; Argument = @('-RunPath', $runDir, '-ReportUrl', 'http://reports.example.com/x'); Error = 'ERROR: -ReportUrl must be an absolute https address' }
    @{ Name = '-ReportUrl with a password in it'; Argument = @('-RunPath', $runDir, '-ReportUrl', 'https://user:secret@reports.example.com/x'); Error = 'ERROR: -ReportUrl must be an absolute https address' }
    @{ Name = '-ReportUrl that is not an address'; Argument = @('-RunPath', $runDir, '-ReportUrl', 'the report'); Error = 'ERROR: -ReportUrl must be an absolute https address' }
    @{ Name = '-Target Email (email is not built in)'; Argument = @('-RunPath', $runDir, '-Target', 'Email'); Error = 'Generic,Teams,Slack' }
)
foreach ($b in $badInput) {
    $child = Invoke-Child -Path $alertScript -Argument $b.Argument
    Assert-That ($child.Exit -eq 1) "$($b.Name): exit code $($child.Exit), expected 1."
    Assert-That ($child.All.Contains($b.Error)) "$($b.Name): the message should hold '$($b.Error)' (got: $($child.All.Trim()))."
    if ($b.Error -like 'ERROR:*') { Assert-That ($child.Err -match '(?m)^Try: ') "$($b.Name): the message should say what to do (a Try line)." }
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $runDir 'alert.json'))) "$($b.Name): no file should be written for a bad input."
    Assert-That (-not $child.All.Contains('secret@')) "$($b.Name): the password of the address was printed."
}

# ======================================================================== 3. what alert.json and alert.md hold
# A run that is full of things that must not leave the folder: a customer name, accounts, a tenant ID, names of objects, and markup in titles.
$bt = [char]96
$hostileTitle = '<script>alert(1)</script> [click](https://evil.example/x) *bold* _it_ ' + $bt + 'code' + $bt + ' a@b.example 11111111-2222-3333-4444-555555555555 pipe | back\slash' + "`n" + 'second line' + [char]0x202E + ' rtl & more'
$hostileRow = Get-DriftRow -Id '5.9' -Title $hostileTitle -Change 'New problem' -Direction 'worse' -Severity 'Critical'
$canary = 'CANARY-OBJECT-NAME'
$loaded = {
    param($s)
    $s.Outcome.Reasons = @('<b>bad</b> https://evil.example/y a@b.example', 'a scan limit cut 1 step short')
    $s.Customer = '*Contoso* <b>Energy</b> https://c.example'
}
$tenantDir = Add-Tenant
$runDir = Add-Run -Tenant $tenantDir -Summary $loaded -DriftRow @($hostileRow)
Edit-Finding -Dir $runDir -Edit { param($f) foreach ($x in $f) { $x.Value = $canary; $x.Detail = $canary; $x.Source = $canary; $x.AcceptedOwner = "$canary@contoso.example"; $x.AcceptedReason = $canary }; $f }
$result = Invoke-Alert -Run $runDir
Assert-Decision -Name 'hostile run' -Result $result -Exit 10 -Fired @('Outcome', 'NewFindings')
$secretsOfTheRun = @('Contoso', 'jane.doe', '5d2f7a1c', 'contoso.example', 'ana.costa', 'fabrikam', 'Outage Status Assistant', 'Permit Status Bot', $canary, 'http', '@', 'evil.example', 'PPCS-Review-', $work)
foreach ($pair in @(@('alert.json', $result.Json), @('alert.md', $result.Markdown), @('the console', $result.Text))) {
    foreach ($needle in $secretsOfTheRun) {
        if ($pair[0] -eq 'the console' -and ($needle -eq 'PPCS-Review-' -or $needle -eq $work)) { continue }   # the console names the folder it wrote the files to
        Assert-That (-not ([string]$pair[1]).Contains($needle)) "$($pair[0]) should not hold '$needle'."
    }
}
$title = [string]$result.Record.TopFindings[0].Title
Assert-That ($result.Record.TopFindings[0].Id -eq '5.9' -and $title.Length -le 110) "The hostile title should be the first finding and at most 110 characters ('$title')."
Assert-That ($title -notmatch '[<>\[\]*_`|\\]' -and $title -notmatch '\p{C}' -and $title -notmatch 'http|@|\d{8}-\d{4}') "The hostile title should lose markup, control characters, the address, the account and the ID ('$title')."
Assert-That ($title.Contains('a link') -and $title.Contains('an account') -and $title.Contains('an id') -and $title.Contains(' and more')) "The hostile title should say what was taken out ('$title')."
Assert-That ($result.Record.Reasons[0] -notmatch '[<>]|http|@') "A reason with markup, an address and an account should be cleaned ('$($result.Record.Reasons[0])')."
Assert-That ($null -eq $result.Record.Run.PSObject.Properties['Customer']) 'The customer name should not be in alert.json unless it is asked for.'

# only these keys, so that nothing is added by accident
$topKeys = (@($result.Record.PSObject.Properties.Name) | Sort-Object) -join ','
Assert-That ($topKeys -eq ((@('SchemaVersion', 'CheckedAt', 'Alert', 'ExitCode', 'Run', 'Verdict', 'Outcome', 'Score', 'PreviousScore', 'ScoreChange', 'ComparedWith', 'Counts', 'Rules', 'Reasons', 'TopFindings', 'Notes', 'Delivery') | Sort-Object) -join ',')) "alert.json should hold only the documented keys (got $topKeys)."
Assert-That (((@($result.Record.Run.PSObject.Properties.Name) | Sort-Object) -join ',') -eq 'AgeDays,GeneratedAt,ScriptVersion') 'The Run block should hold only the date, the age and the script version.'
Assert-That (((@($result.Record.TopFindings[0].PSObject.Properties.Name) | Sort-Object) -join ',') -eq 'Id,New,Severity,Status,Title') 'A top finding should hold only its ID, title, severity, status and whether it is new.'
Assert-That (@($result.Record.TopFindings).Count -eq 5) "The top findings should be five (got $(@($result.Record.TopFindings).Count))."
Assert-That ($result.Record.SchemaVersion -eq 1 -and $result.Json.Contains('"CheckedAt": "2026-12-20T12:00:00Z"') -and $result.Record.Counts.UrgentFixes -eq 15 -and $result.Record.Counts.HighRiskFixes -eq 28 -and $result.Record.Counts.NewFindings -eq 1) 'The schema version, the check time and the counts should be in alert.json.'
Assert-That ($result.Record.Delivery.Status -eq 'NotRequested' -and $result.Record.Delivery.Requested -eq $false) 'Without -Send the delivery should be recorded as not requested.'
$bytes = [IO.File]::ReadAllBytes((Join-Path $runDir 'alert.json'))
Assert-That ($bytes[0] -eq [byte][char]'{') 'alert.json should be UTF-8 without a byte order mark.'
Assert-That (-not ($result.Markdown -cmatch '[^\x09\x0A\x20-\x7E]') -and $result.Markdown.EndsWith("`n") -and -not $result.Markdown.Contains('**') -and -not $result.Markdown.Contains('](')) 'alert.md should be plain ASCII text without markup that ends with a line break.'
foreach ($line in @('GOVerview alert: ALERT', 'Verdict: Critical risk: 15 urgent fixes and 28 high-risk fixes are open.', 'Outcome: INCOMPLETE', 'Maturity score: 62 (+4 since 2026-11-14)', 'Urgent fixes: 15', 'High-risk fixes: 28', 'New findings (new or got worse since the previous run): 1', 'Top findings')) {
    Assert-That ((($result.Markdown -split "`n") -contains $line)) "alert.md should hold the line '$line'."
}
Assert-That ($result.Markdown -match '(?m)^- 5\.9 .* \(Critical, new\)$' -and $result.Markdown -match '(?m)^- 2\.1 Global Administrator: active members \(Critical\)$') 'alert.md should list the finding IDs with their titles and severities.'

# the customer name, only when asked for (and cleaned like everything else)
$result = Invoke-Alert -Run $runDir -Parameter @{ IncludeCustomerName = $true }
Assert-That ($result.Record.Run.Customer -match 'Contoso' -and $result.Record.Run.Customer -notmatch '[<>*]|http' -and $result.Markdown -match '(?m)^Customer: .*Contoso') 'With -IncludeCustomerName the cleaned customer name should be in alert.json and alert.md.'
Assert-That (-not $result.Json.Contains('jane.doe') -and -not $result.Json.Contains('5d2f7a1c')) '-IncludeCustomerName should add the customer name only, never the account or the tenant ID.'

# a link only when it is asked for
$result = Invoke-Alert -Run $runDir -Parameter @{ ReportUrl = 'https://reports.example.com/ppcs/latest' }
Assert-That ($result.Record.ReportUrl -eq 'https://reports.example.com/ppcs/latest' -and $result.Markdown.Contains('Report: https://reports.example.com/ppcs/latest')) 'With -ReportUrl the link should be in alert.json and alert.md.'
$result = Invoke-Alert -Run $runDir -Parameter @{ ReportUrl = 'https://reports.example.com/ppcs/latest'; Target = 'Teams' }
Assert-That ($result.Text.Contains('"type": "Action.OpenUrl"') -and $result.Text.Contains('"url": "https://reports.example.com/ppcs/latest"')) 'With -ReportUrl the Teams card should have an Open the report action.'

# where the files go
$outFolder = Join-Path $work 'alert-files'
$tenantDir = Add-Tenant
$runDir = Add-Run -Tenant $tenantDir
$result = Invoke-Alert -Run $runDir -Parameter @{ OutputPath = $outFolder }
Assert-That ((Test-Path -LiteralPath (Join-Path $outFolder 'alert.json')) -and (Test-Path -LiteralPath (Join-Path $outFolder 'alert.md')) -and -not (Test-Path -LiteralPath (Join-Path $runDir 'alert.json'))) '-OutputPath should receive the files (and be created), and the run folder should stay unchanged.'
$whatIf = Invoke-Child -Path $alertScript -Argument @('-RunPath', $runDir, '-OutputPath', (Join-Path $work 'never-written'), '-AsOf', '2026-12-20T12:00:00Z', '-WhatIf')
Assert-That ($whatIf.Exit -eq 10 -and -not (Test-Path -LiteralPath (Join-Path $work 'never-written')) -and $whatIf.Out.Contains('-WhatIf: alert.json and alert.md were not written.')) "-WhatIf should write nothing and still exit with the decision (10). Exit $($whatIf.Exit): $($whatIf.All.Trim())"
$result = Invoke-Alert -Run $runDir
Assert-That ($result.Exit -eq 10 -and (Test-Path -LiteralPath (Join-Path $runDir 'alert.json'))) 'Without -OutputPath the files go to the run folder.'
$okRun = Add-Run -Tenant (Add-Tenant) -Summary $okSummary
$result = Invoke-Alert -Run $okRun
Assert-That ($result.Exit -eq 0 -and $null -ne $result.Record -and $null -ne $result.Markdown -and $result.Record.Alert -eq $false -and $result.Record.ExitCode -eq 0 -and @($result.Record.Reasons).Count -eq 0) 'When nothing needs an alert the files are still written, with no reasons.'

# the text helpers on their own
Assert-That ((Get-SafeTitle 'Default group for new connectors: Contoso private policy') -eq 'Default group for new connectors') 'Finding 4.3 names a policy of the customer: only the fixed part of its title should be kept.'
Assert-That ((Get-SafeTitle ('x' * 300)).Length -eq 110 -and (Get-SafeTitle ('x' * 300)).EndsWith('...')) 'A long title should be cut to 110 characters with three dots.'
Assert-That ((Format-AlertText 'Tom & Jerry <b>x</b>') -eq 'Tom and Jerry bx/b') 'Format-AlertText should drop markup characters and spell out an ampersand.'
Assert-That ((Get-RetryWaitSecond '7' 1 120) -eq 7 -and (Get-RetryWaitSecond '' 1 120) -eq 2 -and (Get-RetryWaitSecond '' 2 120) -eq 4 -and (Get-RetryWaitSecond '99999' 1 120) -eq 120 -and (Get-RetryWaitSecond 'soon' 2 120) -eq 4 -and (Get-RetryWaitSecond '-5' 1 120) -eq 2) 'The wait before a retry should be the Retry-After seconds, 2 then 4 seconds without one, and never more than 120.'
$later = ([DateTimeOffset]::UtcNow.AddSeconds(30)).ToString('r', [Globalization.CultureInfo]::InvariantCulture)
$waited = Get-RetryWaitSecond $later 1 120
Assert-That ($waited -ge 27 -and $waited -le 31) "A Retry-After given as a date 30 seconds ahead should wait about 30 seconds (waited $waited)."

# ======================================================================== 4. the webhook: the real script and the real Invoke-WebRequest, a loopback server in place of the service
# The only test seam is the pair of functions above: the address is rewritten from https://<service> to the loopback server after the production code has checked it,
# and Start-Sleep only records the wait. Production code never accepts http:, and these tests prove it (the shadow fails the test when it is called with another scheme).
$hookPath = "/services/T000/B000/$webhookSecret"
$hookUrl = "https://hooks.example.test$hookPath"
$alertRun = Add-Run -Tenant (Add-Tenant) -DriftRow @($criticalRow)
$quietRun = Add-Run -Tenant (Add-Tenant) -Summary $okSummary
function Invoke-Delivery {
    param([string]$Run, [string[]]$Reply = @(), [hashtable]$Parameter = @{}, [string]$Url = $hookUrl)
    $Probe.Hook.Requests.Clear()
    $Probe.Hook.Replies.Clear()
    foreach ($line in $Reply) { $Probe.Hook.Replies.Enqueue($line) }
    $p = @{ Send = $true }
    foreach ($k in $Parameter.Keys) { $p[$k] = $Parameter[$k] }
    $result = Invoke-Alert -Run $Run -Parameter $p -Env @{ PPCS_ALERT_WEBHOOK = $Url }
    return [pscustomobject]@{ Result = $result; Request = @($Probe.Hook.Requests.ToArray()); Slept = @($Probe.Slept.ToArray()); Calls = $Probe.Calls }
}
function Get-HookRequest {
    param([string]$Raw)
    $i = $Raw.IndexOf("`r`n`r`n")
    if ($i -lt 0) { return [pscustomobject]@{ Line = '(no complete request was recorded)'; Header = ''; Body = '' } }
    $head = $Raw.Substring(0, $i)
    return [pscustomobject]@{ Line = ($head -split "`r`n")[0]; Header = $head; Body = $Raw.Substring($i + 4) }
}
function Assert-NoSecret {
    param([string]$Name, $Result)
    foreach ($pair in @(@('console', $Result.Text), @('alert.json', $Result.Json), @('alert.md', $Result.Markdown), @('error records', $Result.ErrorText))) {
        Assert-That (-not ([string]$pair[1]).Contains($webhookSecret) -and -not ([string]$pair[1]).Contains('/services/T000') -and -not ([string]$pair[1]).Contains('hooks.example.test/')) "$Name`: the $($pair[0]) shows the webhook address."
    }
}

$hook = [ScheduledRunsHook]::new()
$Probe.Hook = $hook
$Probe.Port = $hook.Port
try {
    # ---- what is posted, for each target
    $d = Invoke-Delivery -Run $alertRun
    Assert-That ($d.Result.Exit -eq 10 -and $d.Request.Count -eq 1 -and $d.Slept.Count -eq 0) "Generic: one post, no wait, exit 10 (exit $($d.Result.Exit), $($d.Request.Count) requests)."
    $req = Get-HookRequest $d.Request[0]
    Assert-That ($req.Line -eq "POST $hookPath HTTP/1.1" -and $req.Header -match '(?im)^Content-Type: application/json; charset=utf-8') "Generic: a POST of JSON to the path of the webhook (got '$($req.Line)')."
    $body = $req.Body | ConvertFrom-Json
    Assert-That ($body.Source -eq 'GOVerview' -and $body.Alert -eq $true -and $body.Outcome -eq 'INCOMPLETE' -and $body.Score -eq 62 -and $body.ScoreChange -eq 4 -and $body.Counts.UrgentFixes -eq 15 -and $body.Counts.HighRiskFixes -eq 28 -and $body.Counts.NewFindings -eq 1) 'Generic: the message should hold the verdict, outcome, score and its change, and the counts.'
    Assert-That (@($body.TopFindings).Count -eq 5 -and $body.TopFindings[0].Id -eq '5.9' -and $null -eq $body.PSObject.Properties['Customer'] -and $null -eq $body.PSObject.Properties['ReportUrl']) 'Generic: five findings, no customer name and no link by default.'
    Assert-That (-not $req.Body.Contains('Contoso') -and -not $req.Body.Contains('jane.doe') -and -not $req.Body.Contains('5d2f7a1c') -and -not $req.Body.Contains('http')) 'Generic: no customer, account, tenant ID or address in the message.'
    Assert-That ($d.Result.Record.Delivery.Status -eq 'Sent' -and $d.Result.Record.Delivery.Attempts -eq 1 -and $d.Result.Record.Delivery.HttpStatus -eq 200 -and $d.Result.Record.Delivery.Requested -eq $true) 'Generic: alert.json should record a sent delivery.'
    Assert-That ($d.Result.Text.Contains('Delivery: sent to hooks.example.test (HTTP 200, 1 attempt).')) "Generic: the console should say where it was sent (only the host). Console: $($d.Result.Text)"
    Assert-NoSecret 'Generic' $d.Result

    $d = Invoke-Delivery -Run $alertRun -Parameter @{ IncludeCustomerName = $true; ReportUrl = 'https://reports.example.com/ppcs/latest' }
    $body = (Get-HookRequest $d.Request[0]).Body | ConvertFrom-Json
    Assert-That ($body.Customer -match 'Contoso' -and $body.ReportUrl -eq 'https://reports.example.com/ppcs/latest') 'Generic: the customer name and the link only when asked for.'

    $d = Invoke-Delivery -Run $alertRun -Parameter @{ Target = 'Teams' }
    $req = Get-HookRequest $d.Request[0]
    $card = $req.Body | ConvertFrom-Json
    Assert-That ($card.type -eq 'message' -and @($card.attachments).Count -eq 1 -and $card.attachments[0].contentType -eq 'application/vnd.microsoft.card.adaptive' -and $card.attachments[0].content.type -eq 'AdaptiveCard' -and $card.attachments[0].content.version -eq '1.2') 'Teams: a message with one Adaptive Card attachment (version 1.2).'
    Assert-That (@($card.attachments[0].content.body | Where-Object { $_.type -eq 'FactSet' }).Count -eq 1 -and $null -eq $card.attachments[0].content.PSObject.Properties['actions'] -and -not $req.Body.Contains('Action.Submit') -and -not $req.Body.Contains('MessageCard')) 'Teams: a fact set, no action without -ReportUrl, and no Action.Submit (Workflows does not support it).'
    Assert-That ([Text.Encoding]::UTF8.GetByteCount($req.Body) -lt 28KB -and $d.Result.Exit -eq 10) 'Teams: the message must stay under the 28 KB limit.'
    Assert-That (-not $req.Body.Contains('Contoso') -and -not $req.Body.Contains('jane.doe')) 'Teams: no customer name or account in the card.'
    $d = Invoke-Delivery -Run $alertRun -Parameter @{ Target = 'Teams'; ReportUrl = 'https://reports.example.com/ppcs/latest' }
    $card = (Get-HookRequest $d.Request[0]).Body | ConvertFrom-Json
    Assert-That ($card.attachments[0].content.actions[0].type -eq 'Action.OpenUrl' -and $card.attachments[0].content.actions[0].url -eq 'https://reports.example.com/ppcs/latest') 'Teams: with -ReportUrl an Action.OpenUrl button.'

    $d = Invoke-Delivery -Run $alertRun -Parameter @{ Target = 'Slack' }
    $req = Get-HookRequest $d.Request[0]
    $slack = $req.Body | ConvertFrom-Json
    Assert-That ((@($slack.PSObject.Properties.Name) -join ',') -eq 'text' -and $slack.text.StartsWith(':rotating_light: *GOVerview alert*') -and $slack.text -match '(?m)^- 5\.9 .* \(Critical, new\)$' -and -not $slack.text.Contains('<http')) 'Slack: a JSON object with a text field only, with the findings and no link by default.'
    $d = Invoke-Delivery -Run $alertRun -Parameter @{ Target = 'Slack'; ReportUrl = 'https://reports.example.com/ppcs/latest' }
    Assert-That (((Get-HookRequest $d.Request[0]).Body | ConvertFrom-Json).text.Contains('<https://reports.example.com/ppcs/latest|Open the report>')) 'Slack: with -ReportUrl a link in Slack form.'

    # ---- the watchdog: a tenant folder whose newest run is old, and a folder with no run at all
    $staleTenant = Add-Tenant
    [void](Add-Run -Tenant $staleTenant -Summary $okSummary)
    $d = Invoke-Delivery -Run $staleTenant -Parameter @{ Rule = @('Age'); MaxRunAgeDays = 10; AsOf = $generated.AddDays(12); Target = 'Slack' }
    $slack = (Get-HookRequest $d.Request[0]).Body | ConvertFrom-Json
    Assert-That ($d.Result.Exit -eq 10 -and $slack.text.Contains('The newest run is 12.0 days old (the limit is 10): the schedule may have stopped.')) "Watchdog: an old run should be reported (exit $($d.Result.Exit))."
    $d = Invoke-Delivery -Run (Join-Path $work 'no-run-yet') -Parameter @{ Rule = @('Age') }
    Assert-That ($d.Result.Exit -eq 10 -and $d.Request.Count -eq 1 -and ((Get-HookRequest $d.Request[0]).Body | ConvertFrom-Json).Verdict -eq 'No review run was found.') 'Watchdog: a folder with no run should be reported.'
    $d = Invoke-Delivery -Run $staleTenant -Parameter @{ Rule = @('Age'); MaxRunAgeDays = 10; AsOf = $generated.AddDays(2) }
    Assert-That ($d.Result.Exit -eq 0 -and $d.Request.Count -eq 0 -and $d.Result.Record.Delivery.Status -eq 'NotNeeded') 'Watchdog: a young run should send nothing.'

    # ---- nothing to alert: nothing is sent
    $d = Invoke-Delivery -Run $quietRun
    Assert-That ($d.Result.Exit -eq 0 -and $d.Request.Count -eq 0 -and $d.Calls -eq 0 -and $d.Result.Record.Delivery.Status -eq 'NotNeeded') '-Send with no rule fired should send nothing and exit 0.'

    # ---- throttled and failed answers: at most two retries, waiting as long as Retry-After says
    $d = Invoke-Delivery -Run $alertRun -Reply @('429 Too Many Requests|Retry-After: 7|slow down', '200 OK||ok')
    Assert-That ($d.Request.Count -eq 2 -and ($d.Slept -join ',') -eq '7' -and $d.Result.Exit -eq 10 -and $d.Result.Record.Delivery.Status -eq 'Sent' -and $d.Result.Record.Delivery.Attempts -eq 2) "429 with Retry-After 7: one retry after 7 seconds (requests $($d.Request.Count), waited '$($d.Slept -join ',')')."
    $d = Invoke-Delivery -Run $alertRun -Reply @('503 Service Unavailable||', '503 Service Unavailable||', '200 OK||ok')
    Assert-That ($d.Request.Count -eq 3 -and ($d.Slept -join ',') -eq '2,4' -and $d.Result.Exit -eq 10 -and $d.Result.Record.Delivery.Attempts -eq 3) "503 twice then 200: two retries after 2 and 4 seconds (requests $($d.Request.Count), waited '$($d.Slept -join ',')')."
    $d = Invoke-Delivery -Run $alertRun -Reply @('503 Service Unavailable|Retry-After: 5|', '500 Internal Server Error||', '503 Service Unavailable||', '200 OK||ok')
    Assert-That ($d.Request.Count -eq 3 -and ($d.Slept -join ',') -eq '5,4' -and $d.Result.Exit -eq 1 -and $d.Result.Record.Delivery.Status -eq 'Failed' -and $d.Result.Record.Delivery.HttpStatus -eq 503) "Three failures: never a third retry, exit 1 (requests $($d.Request.Count), waited '$($d.Slept -join ',')')."
    Assert-That ($d.Result.Record.Delivery.Message -eq 'The service failed (HTTP 503). Tried 3 times.' -and $d.Result.Text.Contains('Delivery: failed (host hooks.example.test). The service failed (HTTP 503). Tried 3 times.') -and $d.Result.Record.Alert -eq $true) "A failed delivery should say what failed, still record the alert and name only the host (message '$($d.Result.Record.Delivery.Message)')."
    $d = Invoke-Delivery -Run $alertRun -Reply @('429 Too Many Requests|Retry-After: 99999|', '429 Too Many Requests|Retry-After: 99999|', '429 Too Many Requests|Retry-After: 99999|')
    Assert-That ((($d.Slept -join ',') -eq '120,120') -and $d.Request.Count -eq 3 -and $d.Result.Exit -eq 1) "A huge Retry-After is cut to 120 seconds (waited '$($d.Slept -join ',')')."
    $when = ([DateTimeOffset]::UtcNow.AddSeconds(30)).ToString('r', [Globalization.CultureInfo]::InvariantCulture)
    $d = Invoke-Delivery -Run $alertRun -Reply @("429 Too Many Requests|Retry-After: $when|", '200 OK||ok')
    Assert-That ($d.Slept.Count -eq 1 -and $d.Slept[0] -ge 27 -and $d.Slept[0] -le 31 -and $d.Result.Exit -eq 10) "Retry-After as a date is honored (waited '$($d.Slept -join ',')')."
    foreach ($status in '400 Bad Request', '401 Unauthorized', '403 Forbidden', '404 Not Found', '410 Gone') {
        $d = Invoke-Delivery -Run $alertRun -Reply @("$status||nope", '200 OK||ok')
        Assert-That ($d.Request.Count -eq 1 -and $d.Slept.Count -eq 0 -and $d.Result.Exit -eq 1 -and $d.Result.Record.Delivery.Attempts -eq 1) "$status is not retried (requests $($d.Request.Count))."
        Assert-NoSecret $status $d.Result
    }
    $d = Invoke-Delivery -Run $alertRun -Reply @('404 Not Found||no_service') -Parameter @{ Target = 'Slack' }
    Assert-That ($d.Result.Record.Delivery.Message -like '*was not found (HTTP 404)*Slack says: no_service.') "A Slack error code should be shown (message '$($d.Result.Record.Delivery.Message)')."

    # ---- a redirect is never followed
    foreach ($status in '301 Moved Permanently', '302 Found', '307 Temporary Redirect', '308 Permanent Redirect') {
        $d = Invoke-Delivery -Run $alertRun -Reply @("$status|Location: http://127.0.0.1:$($hook.Port)/elsewhere|", '200 OK||ok')
        Assert-That ($d.Request.Count -eq 1 -and $d.Request[0].StartsWith("POST $hookPath ") -and $d.Result.Exit -eq 1 -and $d.Result.Record.Delivery.Message -like '*redirect*not followed*') "$status must not be followed (requests $($d.Request.Count): $($d.Request -join ' | '))."
        Assert-NoSecret $status $d.Result
    }

    # ---- https only, and the address checked before any request
    $badUrls = [ordered]@{
        'an http address' = 'http://hooks.example.test/services/x'
        'an ftp address' = 'ftp://hooks.example.test/services/x'
        'a file address' = 'file:///C:/hook'
        'text that is not an address' = 'not an address'
        'an address with a user name and a password' = 'https://user:pw12345678@hooks.example.test/services/x'
        'an address with no host' = 'https:///services/x'
        'an address of 5000 characters' = ('https://hooks.example.test/' + ('a' * 5000))
        'nothing at all' = ''
    }
    foreach ($key in $badUrls.Keys) {
        $d = Invoke-Delivery -Run $alertRun -Url $badUrls[$key]
        Assert-That ($d.Result.Exit -eq 1 -and $d.Calls -eq 0 -and $d.Request.Count -eq 0 -and $d.Result.Record.Delivery.Status -eq 'Failed' -and $d.Result.Record.Delivery.Message -like 'PPCS_ALERT_WEBHOOK *') "$key in PPCS_ALERT_WEBHOOK: exit 1 and no request (exit $($d.Result.Exit), calls $($d.Calls), message '$($d.Result.Record.Delivery.Message)')."
        foreach ($text in @($d.Result.Text, $d.Result.Json, $d.Result.Markdown)) { Assert-That (-not ([string]$text).Contains('pw12345678') -and -not ([string]$text).Contains('hooks.example.test/services/x') -and -not ([string]$text).Contains('aaaaaaaaaa')) "$key`: the value of PPCS_ALERT_WEBHOOK must not be shown." }
    }
    $d = Invoke-Delivery -Run $alertRun -Url ''
    Assert-That ($d.Result.Record.Delivery.Message -eq 'PPCS_ALERT_WEBHOOK is not set.') "An unset variable should be said so (message '$($d.Result.Record.Delivery.Message)')."

    # ---- a dry run posts nothing and shows no address
    $Probe.Hook.Requests.Clear()
    $result = Invoke-Alert -Run $alertRun -Env @{ PPCS_ALERT_WEBHOOK = $hookUrl }
    Assert-That ($result.Exit -eq 10 -and $Probe.Calls -eq 0 -and $Probe.Hook.Requests.Count -eq 0 -and $result.Record.Delivery.Status -eq 'NotRequested') 'A dry run should send nothing and exit with the decision.'
    Assert-That ($result.Text.Contains('Delivery: dry run, nothing was sent (add -Send to post it). Target Generic. PPCS_ALERT_WEBHOOK is set (host hooks.example.test).') -and $result.Text.Contains('Payload that -Send would post (Generic):')) "A dry run should print the decision, the payload and the host of the webhook only. Console: $($result.Text)"
    Assert-NoSecret 'dry run' $result

    # ---- the address is not shown even with -Verbose, -Debug or an error stream
    $Probe.Hook.Replies.Clear(); foreach ($n in 1..3) { $Probe.Hook.Replies.Enqueue('503 Service Unavailable||') }
    $env:PPCS_ALERT_WEBHOOK = $hookUrl
    try { $everything = (@(& $alertScript -RunPath $alertRun -AsOf $asOfDefault -Send -Verbose *>&1) | ForEach-Object { [string]$_ }) -join "`n" }
    finally { $env:PPCS_ALERT_WEBHOOK = '' }
    Assert-That (-not $everything.Contains($webhookSecret) -and -not $everything.Contains('/services/T000') -and $everything.Contains('Delivery: failed')) 'With -Verbose, no stream of the script should show the webhook address.'
    Assert-That (-not ($Error | Out-String).Contains($webhookSecret)) 'No error record should hold the webhook address.'

    # ---- a timeout is not retried (this one waits the shortest time the parameter allows)
    $d = Invoke-Delivery -Run $alertRun -Reply @('HANG') -Parameter @{ TimeoutSec = 5 }
    Assert-That ($d.Request.Count -eq 1 -and $d.Slept.Count -eq 0 -and $d.Result.Exit -eq 1 -and $d.Result.Record.Delivery.Message -eq 'The request timed out after 5 seconds.') "A timeout should end the delivery without a retry (requests $($d.Request.Count), message '$($d.Result.Record.Delivery.Message)')."
    Assert-NoSecret 'timeout' $d.Result
}
finally { $hook.Stop(); $Probe.Hook = $null }

# ======================================================================== 5. the real network path, on the loopback address only: the script runs as it is in a child process
$counter = [ScheduledRunsCounter]::new()
try {
    $realUrl = "https://127.0.0.1:$($counter.Port)$hookPath"
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $closedPort = ([Net.IPEndPoint]$listener.LocalEndpoint).Port
    $listener.Stop()
    $childFixture = Add-Run -Tenant (Add-Tenant) -DriftRow @($criticalRow)
    $quietFixture = Add-Run -Tenant (Add-Tenant) -Summary $okSummary
    $realCases = @(
        @{ Name = 'a dry run'; Run = $childFixture; Extra = @(); Url = $realUrl; Exit = 10; Connects = $false; Say = 'Delivery: dry run, nothing was sent (add -Send to post it). Target Generic. PPCS_ALERT_WEBHOOK is set (host 127.0.0.1).' }
        @{ Name = '-Send -WhatIf'; Run = $childFixture; Extra = @('-Send', '-WhatIf'); Url = $realUrl; Exit = 10; Connects = $false; Say = 'Delivery: -WhatIf: nothing was posted.' }
        @{ Name = '-Send with nothing to alert'; Run = $quietFixture; Extra = @('-Send'); Url = $realUrl; Exit = 0; Connects = $false; Say = 'Delivery: No rule fired, so nothing was sent.' }
        @{ Name = '-Send to a server that closes the connection'; Run = $childFixture; Extra = @('-Send', '-TimeoutSec', '5'); Url = $realUrl; Exit = 1; Connects = $true; Say = 'Delivery: failed (host 127.0.0.1).' }
        @{ Name = '-Send to a port nobody listens on'; Run = $childFixture; Extra = @('-Send', '-TimeoutSec', '5'); Url = "https://127.0.0.1:$closedPort$hookPath"; Exit = 1; Connects = $false; Say = 'Delivery: failed (host 127.0.0.1). The host could not be reached' }
    )
    foreach ($c in $realCases) {
        $before = $counter.Count
        $child = Invoke-Child -Path $alertScript -Argument (@('-RunPath', $c.Run, '-AsOf', '2026-12-20T12:00:00Z') + $c.Extra) -Environment @{ PPCS_ALERT_WEBHOOK = $c.Url }
        [Threading.Thread]::Sleep(300)
        $connections = $counter.Count - $before
        Assert-That ($child.Exit -eq $c.Exit) "$($c.Name): exit code $($child.Exit), expected $($c.Exit). Output: $($child.All.Trim())"
        Assert-That ($child.Out.Contains($c.Say)) "$($c.Name): the console should say '$($c.Say)'. Output: $($child.Out.Trim())"
        if ($c.Connects) { Assert-That ($connections -ge 1) "$($c.Name): the script should have tried to connect." }
        elseif ($c.Url -eq $realUrl) { Assert-That ($connections -eq 0) "$($c.Name): the script connected $connections times, and should not have connected at all." }
        Assert-That (-not $child.All.Contains($webhookSecret) -and -not $child.All.Contains('/services/T000')) "$($c.Name): the webhook address must not appear in the output or the error stream."
    }
}
finally { $counter.Stop() }

# ======================================================================== the real parameters: what the registrar and the templates put on a script must be declared by that script
# The parameters of a script from its own parameter block (the PowerShell parser, so no module is needed), with the values of a ValidateSet and whether a parameter is a switch.
function Get-DeclaredParameter {
    param([string]$Path)
    $declared = @{}
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$parseErrors)
    foreach ($p in $ast.ParamBlock.Parameters) {
        $set = $null
        foreach ($a in @($p.Attributes | Where-Object { $_ -is [System.Management.Automation.Language.AttributeAst] -and $_.TypeName.Name -eq 'ValidateSet' })) { $set = @($a.PositionalArguments | ForEach-Object { [string]$_.Value }) }
        $declared[$p.Name.VariablePath.UserPath] = [pscustomobject]@{ Switch = ($p.StaticType -eq [switch]); Set = $set }
    }
    return $declared
}
# The parameters that a list of command line words puts on a script: a word that starts with - is a name, and the word after it is its value unless the parameter is a switch.
function Get-ParameterUse {
    param([string[]]$Word, $Declared)
    $use = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $Word.Count; $i++) {
        if ($Word[$i] -notmatch '^-([A-Za-z][A-Za-z0-9]*)$') { continue }
        $name = $Matches[1]
        $value = $null
        if ($Declared.ContainsKey($name) -and -not $Declared[$name].Switch -and $i + 1 -lt $Word.Count -and $Word[$i + 1] -notmatch '^-[A-Za-z]') { $value = $Word[$i + 1]; $i++ }
        $use.Add([pscustomobject]@{ Name = $name; Value = $value })
    }
    return $use.ToArray()
}
# What is wrong with those parameters: one the script does not declare, a value that is not in its ValidateSet, or no value for a parameter that has a ValidateSet. A value that is a variable is not checked.
function Get-ParameterProblem {
    param($Use, $Declared)
    foreach ($u in @($Use)) {
        if (-not $Declared.ContainsKey($u.Name)) { "-$($u.Name) is not a parameter of the script"; continue }
        $d = $Declared[$u.Name]
        if ($d.Set -and $null -eq $u.Value) { "-$($u.Name) has no value"; continue }
        if ($d.Set -and $u.Value -notmatch '^\$' -and $u.Value -notin $d.Set) { "-$($u.Name) $($u.Value) is not one of $($d.Set -join ', ')" }
    }
}
# The sign-in rules of the review (Test-AuthSetting in Invoke-PPCSReview.ps1) for a command line: an application needs -TenantId and -ClientId, Certificate takes exactly one certificate source,
# and the other methods take none.
function Get-SignInProblem {
    param($Use)
    $names = @($Use | ForEach-Object { $_.Name })
    $method = [string]@($Use | Where-Object { $_.Name -eq 'AuthMethod' })[0].Value
    $sources = @($names | Where-Object { $_ -in 'CertificateThumbprint', 'CertificatePath' }).Count
    if ($method -in 'ClientSecret', 'Certificate') { foreach ($n in 'TenantId', 'ClientId') { if ($names -notcontains $n) { "-AuthMethod $method needs -$n" } } }
    if ($method -eq 'Certificate' -and $sources -ne 1) { "-AuthMethod Certificate takes exactly one of -CertificateThumbprint and -CertificatePath (found $sources)" }
    if ($method -ne 'Certificate' -and $sources -gt 0) { "-CertificateThumbprint and -CertificatePath belong to -AuthMethod Certificate, not to -AuthMethod $method" }
}
# The words of a command line after the script that pwsh starts with -File <script>.
function Get-WordAfterScript {
    param([string[]]$Word)
    $at = [array]::IndexOf(@($Word | ForEach-Object { $_.ToLowerInvariant() }), '-file')
    if ($at -lt 0 -or $at + 2 -ge $Word.Count) { return @() }
    return @($Word[($at + 2)..($Word.Count - 1)])
}
$reviewScript = Join-Path $RepoPath 'Invoke-PPCSReview.ps1'
$reviewParams = Get-DeclaredParameter $reviewScript
$alertParams = Get-DeclaredParameter $alertScript
$registerParams = Get-DeclaredParameter $registerScript
Assert-That ($reviewParams.Count -gt 40 -and $reviewParams.ContainsKey('AuthMethod') -and $null -ne $reviewParams['AuthMethod'].Set -and $reviewParams['Quiet'].Switch) 'The parameter block of Invoke-PPCSReview.ps1 should be readable: more than 40 parameters, -AuthMethod with a ValidateSet and -Quiet as a switch.'
foreach ($method in 'Certificate', 'ClientSecret', 'Az') { Assert-That ($reviewParams['AuthMethod'].Set -contains $method) "Invoke-PPCSReview.ps1 should accept -AuthMethod $method (the registrar, the templates and the guide use it)." }
foreach ($name in 'TenantId', 'ClientId', 'CertificateThumbprint', 'CertificatePath', 'FailOn', 'Quiet', 'OutputPath') { Assert-That ($reviewParams.ContainsKey($name)) "Invoke-PPCSReview.ps1 should have -$name (the registrar and the templates use it)." }
# A value that the registrar offers and passes on has to be one that the script it starts accepts.
foreach ($pair in @(@('AuthMethod', 'AuthMethod', $reviewParams), @('FailOn', 'FailOn', $reviewParams), @('AlertTarget', 'Target', $alertParams))) {
    $offers = @($registerParams[$pair[0]].Set)
    $accepts = @($pair[2][$pair[1]].Set)
    Assert-That ($offers.Count -gt 0 -and $accepts.Count -gt 0 -and @($offers | Where-Object { $accepts -notcontains $_ }).Count -eq 0) "-$($pair[0]) of Register-PPCSSchedule.ps1 should offer only values that -$($pair[1]) of the script it starts accepts (offers: $($offers -join ', '); accepts: $($accepts -join ', '))."
}
# The check itself, against a command line that is wrong in each way it should notice.
$wrongUse = @(Get-ParameterUse -Word @('-TenantId', 'contoso.onmicrosoft.com', '-AuthMethod', 'Password', '-ClientSecretX', 'abc', '-Quiet', '-FailOn') -Declared $reviewParams)
$wrongProblem = @(Get-ParameterProblem $wrongUse $reviewParams) -join ' | '
Assert-That ($wrongProblem.Contains('-ClientSecretX is not a parameter of the script') -and $wrongProblem.Contains('-AuthMethod Password is not one of') -and $wrongProblem.Contains('-FailOn has no value')) "The check of parameters should find a parameter that does not exist, a value outside the ValidateSet and a missing value (it found: $wrongProblem)."
$wrongSignIn = @(Get-SignInProblem @(Get-ParameterUse -Word @('-AuthMethod', 'Certificate', '-CertificateThumbprint', 'AB', '-CertificatePath', 'x.pfx') -Declared $reviewParams)) -join ' | '
Assert-That ($wrongSignIn.Contains('needs -TenantId') -and $wrongSignIn.Contains('needs -ClientId') -and $wrongSignIn.Contains('exactly one of')) "The check of the sign-in should find a missing tenant, a missing client and two certificate sources (it found: $wrongSignIn)."

# ======================================================================== 6. Register-PPCSSchedule.ps1 (Windows only)
if (-not $IsWindows) { $skipped.Add('Register-PPCSSchedule.ps1: Task Scheduler is a Windows feature, so the registration checks were skipped on this platform.') }
else {
    $stubReview = Join-Path $work 'Invoke-PPCSReview.ps1'
    [IO.File]::WriteAllText($stubReview, "exit 0`r`n")
    $reviewsRoot = Join-Path $work 'reviews'
    $clientCanary = 'CLIENT-SECRET-CANARY-0123456789'
    $savedClientSecret = $env:PPCS_CLIENT_SECRET
    $env:PPCS_CLIENT_SECRET = $clientCanary
    $env:PPCS_ALERT_WEBHOOK = $hookUrl
    try {
        & {
            # the functions of the script, in a scope of their own so that their names and variables do not mix with this test (its mandatory parameters need a value even for this)
            $env:PPCS_SCHEDULE_DOTSOURCE = '1'
            . $registerScript -TenantId 'dot-source.onmicrosoft.com' -AuthMethod Az -OutputRoot $work
            Remove-Item Env:PPCS_SCHEDULE_DOTSOURCE
            Add-Type -Namespace PpcsScheduledTest -Name Native -MemberDefinition @'
[DllImport("shell32.dll", SetLastError = true)] public static extern IntPtr CommandLineToArgvW([MarshalAs(UnmanagedType.LPWStr)] string commandLine, out int count);
[DllImport("kernel32.dll")] public static extern IntPtr LocalFree(IntPtr memory);
'@ -ErrorAction SilentlyContinue
            # How Windows itself splits a command line: what the task will pass to PowerShell.
            function Split-CommandLine {
                param([string]$Line)
                $n = 0
                $ptr = [PpcsScheduledTest.Native]::CommandLineToArgvW('x ' + $Line, [ref]$n)
                try { return @(1..($n - 1) | ForEach-Object { [Runtime.InteropServices.Marshal]::PtrToStringUni([Runtime.InteropServices.Marshal]::ReadIntPtr($ptr, $_ * [IntPtr]::Size)) }) }
                finally { [void][PpcsScheduledTest.Native]::LocalFree($ptr) }
            }
            function Get-ScheduleOption {
                param([hashtable]$Override = @{})
                $o = [ordered]@{
                    TenantId = 'contoso.onmicrosoft.com'; AuthMethod = 'Certificate'; ClientId = '11111111-2222-3333-4444-555555555555'; CertificateThumbprint = ('AB' * 20); CertificatePath = $null
                    OutputRoot = $reviewsRoot; Slug = $null; Frequency = 'Monthly'; DayOfMonth = '1'; DayOfWeek = [DayOfWeek]::Monday; At = '06:00'; RandomDelayMinutes = 0; TimeLimitHours = 4
                    FailOn = 'None'; ReviewArgument = @(); Alert = $false; AlertTarget = $null; AlertArgument = @(); WatchdogDays = 0; WatchdogAt = '08:00'
                    LogonType = 'Interactive'; Credential = $null; ScriptPath = $stubReview; PwshPath = $pwshExe; TaskName = $null; TaskPath = '\GOVerview\'; Unregister = $false
                }
                foreach ($k in $Override.Keys) { $o[$k] = $Override[$k] }
                return $o
            }
            function Get-PlanError {
                param([hashtable]$Override)
                try { [void](Get-SchedulePlan -Option (Get-ScheduleOption $Override)); return '(no error)' } catch { return $_.Exception.Message }
            }

            # ---- names and command lines
            Assert-That ((Get-TenantSlug 'contoso.onmicrosoft.com') -eq 'contoso' -and (Get-TenantSlug 'Contoso.OnMicrosoft.com') -eq 'contoso' -and (Get-TenantSlug 'contoso.com') -eq 'contoso-com' -and (Get-TenantSlug '5D2F7A1C-3B84-4E6D-9A10-C47E8B2F6D35') -eq '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35') 'The tenant folder name should be the first label of a .onmicrosoft.com domain, or the whole name in lower case with hyphens.'
            $longSlug = Get-TenantSlug ('a' * 35 + '-' + 'b' * 30 + '.example.com')
            Assert-That ($longSlug.Length -le 40 -and -not $longSlug.EndsWith('-') -and $longSlug -match '^[a-z0-9][a-z0-9\-]*$') "A long tenant name should give a folder name of at most 40 characters ($longSlug)."
            $hard = @('plain', 'with space', 'C:\Program Files\PowerShell\7\pwsh.exe', 'quote"inside', 'trailing backslash\', 'trailing\\two\\', 'a "quoted" word', 'C:\path with space\dir\', '', 'special & | < > ^ %PATH% $env:X', "tab`there", ('accent ' + [char]0x00E9), '-NoProfile', '\\server\share\folder name\')
            foreach ($v in $hard) {
                $parts = @(Split-CommandLine ('first ' + (ConvertTo-ArgumentText $v) + ' last'))
                Assert-That ($parts.Count -eq 3 -and $parts[1] -ceq $v) "Windows should split the quoted argument '$v' back into itself (got $($parts.Count) parts: $($parts -join ' | '))."
            }

            # ---- the task XML
            $action = [pscustomobject]@{ Command = 'C:\Program Files\PowerShell\7\pwsh.exe'; Arguments = '-File "C:\a & b\x.ps1" -Name <y>'; WorkingDirectory = 'D:\Reviews & more\contoso' }
            $x = [xml](Get-TaskXml -Description 'Review of <contoso> & more' -Start ([datetime]'2027-01-01T06:00:00') -Kind 'Monthly' -Day 'Last' -Weekday ([DayOfWeek]::Monday) -RandomDelayMinute 15 -UserId 'CONTOSO\ana' -Logon 'Interactive' -TimeLimitHour 4 -Action @($action))
            $ns = [System.Xml.XmlNamespaceManager]::new($x.NameTable)
            $ns.AddNamespace('t', 'http://schemas.microsoft.com/windows/2004/02/mit/task')
            $node = { param($path) $x.SelectSingleNode($path, $ns) }
            Assert-That ($x.Task.version -eq '1.2' -and (& $node '//t:CalendarTrigger/t:StartBoundary').InnerText -eq '2027-01-01T06:00:00' -and (& $node '//t:CalendarTrigger/t:RandomDelay').InnerText -eq 'PT15M') 'The XML should have a start time without an offset and the random delay.'
            Assert-That ((& $node '//t:ScheduleByMonth/t:DaysOfMonth/t:Day').InnerText -eq 'Last' -and (& $node '//t:ScheduleByMonth/t:Months').ChildNodes.Count -eq 12) 'A monthly task should run on the chosen day in all twelve months.'
            Assert-That ((& $node '//t:Principal/t:UserId').InnerText -eq 'CONTOSO\ana' -and (& $node '//t:Principal/t:LogonType').InnerText -eq 'InteractiveToken' -and (& $node '//t:Principal/t:RunLevel').InnerText -eq 'LeastPrivilege') 'The task should run as the user with the least privilege.'
            Assert-That ((& $node '//t:Settings/t:ExecutionTimeLimit').InnerText -eq 'PT4H' -and (& $node '//t:Settings/t:StartWhenAvailable').InnerText -eq 'true' -and (& $node '//t:Settings/t:MultipleInstancesPolicy').InnerText -eq 'IgnoreNew') 'The task should have a time limit, run when it was missed, and never start twice.'
            Assert-That ((& $node '//t:Exec/t:Command').InnerText -eq $action.Command -and (& $node '//t:Exec/t:Arguments').InnerText -eq $action.Arguments -and (& $node '//t:Exec/t:WorkingDirectory').InnerText -eq $action.WorkingDirectory -and (& $node '//t:RegistrationInfo/t:Description').InnerText -eq 'Review of <contoso> & more') 'Characters that XML escapes should come back unchanged.'
            $x = [xml](Get-TaskXml -Description 'd' -Start ([datetime]'2027-01-01T07:30:00') -Kind 'Weekly' -Day '1' -Weekday ([DayOfWeek]::Friday) -RandomDelayMinute 0 -UserId 'U' -Logon 'S4U' -TimeLimitHour 1 -Action @($action))
            Assert-That ((& $node '//t:ScheduleByWeek/t:DaysOfWeek/t:Friday') -ne $null -and (& $node '//t:ScheduleByWeek/t:WeeksInterval').InnerText -eq '1' -and (& $node '//t:Principal/t:LogonType').InnerText -eq 'S4U' -and $null -eq (& $node '//t:RandomDelay')) 'A weekly task on Friday that runs when the user is not logged on (S4U), with no random delay.'
            $x = [xml](Get-TaskXml -Description 'd' -Start ([datetime]'2027-01-01T08:00:00') -Kind 'Daily' -Day '1' -Weekday ([DayOfWeek]::Monday) -RandomDelayMinute 0 -UserId 'U' -Logon 'Password' -TimeLimitHour 1 -Action @($action))
            Assert-That ($null -ne (& $node '//t:ScheduleByDay/t:DaysInterval') -and (& $node '//t:Principal/t:LogonType').InnerText -eq 'Password') 'A daily task for the watchdog.'

            # ---- the plan
            $plan = Get-SchedulePlan -Option (Get-ScheduleOption)
            Assert-That ($plan.Slug -eq 'contoso' -and $plan.TaskName -eq 'GOVerview review - contoso' -and $plan.TaskPath -eq '\GOVerview\' -and $plan.RunFolder -eq (Join-Path $reviewsRoot 'contoso') -and $plan.LogonType -eq 'Interactive' -and @($plan.Actions).Count -eq 1) 'The default plan: one task in \GOVerview\ that runs in <OutputRoot>\<slug> as the current user.'
            $px = [xml]$plan.Xml
            $arguments = @(Split-CommandLine ($px.GetElementsByTagName('Arguments')[0].InnerText))
            $expected = @('-NoProfile', '-NonInteractive', '-File', $stubReview, '-TenantId', 'contoso.onmicrosoft.com', '-AuthMethod', 'Certificate', '-ClientId', '11111111-2222-3333-4444-555555555555', '-CertificateThumbprint', ('AB' * 20), '-Quiet')
            Assert-That (($arguments -join ' | ') -ceq ($expected -join ' | ')) "The review command line is wrong. Got: $($arguments -join ' | ')"
            Assert-That ($px.GetElementsByTagName('WorkingDirectory')[0].InnerText -eq $plan.RunFolder -and $px.GetElementsByTagName('Command')[0].InnerText -eq $pwshExe) 'The task should start PowerShell in the tenant folder, so each run folder is created next to the earlier ones.'
            $everything = ($plan | ConvertTo-Json -Depth 5) + (Out-String -InputObject $plan.Warnings)
            Assert-That (-not $everything.Contains($clientCanary) -and -not $everything.Contains($webhookSecret) -and $px.OuterXml -notmatch '(?i)<password>') 'No secret may be in the task definition, even when the environment holds one.'
            Assert-That ((@($plan.Warnings) -match 'only while this user is logged on').Count -eq 1) 'The plan should remind that an Interactive task needs the user to be logged on.'
            Assert-That ((Get-ScheduleOption).Keys.Count -eq (Get-Command $registerScript).Parameters.Keys.Where({ $_ -notin [Management.Automation.PSCmdlet]::CommonParameters -and $_ -notin [Management.Automation.PSCmdlet]::OptionalCommonParameters -and $_ -ne 'PassThru' }).Count) 'The options of this test should be the parameters of the script (a new parameter needs a case here).'

            $plan = Get-SchedulePlan -Option (Get-ScheduleOption @{ FailOn = 'High'; Frequency = 'Weekly'; DayOfWeek = [DayOfWeek]::Friday; At = '07:30'; RandomDelayMinutes = 20; TimeLimitHours = 6; ReviewArgument = @('-Profile', 'Quick', 'two words') })
            $arguments = @(Split-CommandLine (([xml]$plan.Xml).GetElementsByTagName('Arguments')[0].InnerText))
            Assert-That (($arguments -join ' ') -like '*-CertificateThumbprint * -FailOn High -Quiet -Profile Quick two words' -and $arguments[-1] -eq 'two words') "-FailOn goes before -Quiet and extra arguments after it (got $($arguments -join ' | '))."
            Assert-That ($plan.Schedule -eq 'weekly on Friday at 07:30 local time, plus a random delay of up to 20 minutes' -and ([xml]$plan.Xml).GetElementsByTagName('Friday').Count -eq 1 -and ([xml]$plan.Xml).GetElementsByTagName('ExecutionTimeLimit')[0].InnerText -eq 'PT6H' -and ([datetime]$plan.FirstRun).DayOfWeek -eq [DayOfWeek]::Friday -and [datetime]$plan.FirstRun -gt (Get-Date).Date) "The weekly plan should say when it runs (schedule '$($plan.Schedule)', first run $($plan.FirstRun))."
            $plan = Get-SchedulePlan -Option (Get-ScheduleOption @{ DayOfMonth = '15' })
            Assert-That ($plan.Schedule -eq 'monthly on day 15 of the month at 06:00 local time' -and ([datetime]$plan.FirstRun).Day -eq 15 -and [datetime]$plan.FirstRun -gt (Get-Date).Date) "The monthly plan should say when it runs first (first run $($plan.FirstRun))."
            $plan = Get-SchedulePlan -Option (Get-ScheduleOption @{ DayOfMonth = 'Last' })
            Assert-That ($plan.Schedule -like 'monthly on the last day*' -and ([datetime]$plan.FirstRun).AddDays(1).Day -eq 1) "A monthly plan for the last day should start on the last day of a month (first run $($plan.FirstRun))."

            $plan = Get-SchedulePlan -Option (Get-ScheduleOption @{ Alert = $true; AlertTarget = 'Teams'; AlertArgument = @('-ScoreDropPoints', '3'); WatchdogDays = 40 })
            Assert-That (@($plan.Actions).Count -eq 2 -and $plan.Actions[0] -notlike '*Send-PPCSAlert*') 'With -Alert the review is the first action and the alert the second.'
            $alertLine = @(Split-CommandLine ($plan.Actions[1].Substring($plan.Actions[1].IndexOf(' -NoProfile') + 1)))
            Assert-That (($alertLine -join ' ') -ceq "-NoProfile -NonInteractive -File $alertScript -RunPath $(Join-Path $reviewsRoot 'contoso') -Target Teams -Send -MaxRunAgeDays 1 -ScoreDropPoints 3") "The alert command line is wrong. Got: $($alertLine -join ' ')"
            $plan2 = Get-SchedulePlan -Option (Get-ScheduleOption @{ Alert = $true; AlertTarget = 'Slack'; AlertArgument = @('-MaxRunAgeDays', '3') })
            Assert-That ($plan2.Actions[1] -like '*-MaxRunAgeDays 3*' -and $plan2.Actions[1] -notlike '*-MaxRunAgeDays 1*') 'An age limit given by the user should replace the default of one day.'
            Assert-That ($plan.WatchdogName -eq 'GOVerview review - contoso (watchdog)' -and $plan.WatchdogActions[0] -like '*Send-PPCSAlert.ps1* -RunPath * -Rule Age -MaxRunAgeDays 40 -Target Teams -Send' -and ([xml]$plan.WatchdogXml).GetElementsByTagName('ScheduleByDay').Count -eq 1) 'The watchdog is a daily task that runs the Age rule only.'
            Assert-That (-not $plan.Xml.Contains($webhookSecret) -and -not $plan.WatchdogXml.Contains($webhookSecret) -and -not ($plan.Actions -join ' ').Contains('hooks.example.test')) 'The webhook address may not be in any task.'

            $plan = Get-SchedulePlan -Option (Get-ScheduleOption @{ OutputRoot = (Join-Path $work 'folder with spaces'); AuthMethod = 'ClientSecret'; CertificateThumbprint = $null })
            $arguments = @(Split-CommandLine (([xml]$plan.Xml).GetElementsByTagName('Arguments')[0].InnerText))
            Assert-That ($plan.RunFolder -eq (Join-Path (Join-Path $work 'folder with spaces') 'contoso') -and $arguments -contains 'ClientSecret' -and $arguments -notcontains '-CertificateThumbprint') 'A client secret needs no certificate, and a folder with spaces is fine.'
            Assert-That (-not $plan.Xml.Contains($clientCanary) -and $plan.Xml -notmatch 'PPCS_CLIENT_SECRET' -and -not ($plan.Actions -join ' ').Contains($clientCanary)) 'The client secret may not be in the task, and the command line does not name the variable either.'
            $plan = Get-SchedulePlan -Option (Get-ScheduleOption @{ AuthMethod = 'Az'; ClientId = $null; CertificateThumbprint = $null; LogonType = 'S4U' })
            Assert-That (([xml]$plan.Xml).GetElementsByTagName('LogonType')[0].InnerText -eq 'S4U' -and $plan.LogonType -eq 'S4U' -and (@($plan.Warnings) -match 'only while this user is logged on').Count -eq 0) 'An S4U task has no password and no reminder to stay logged on.'

            # ---- the command lines against the real parameters: the review, the alert and the watchdog as the task starts them (in the task XML and in the plan that is printed)
            $startCases = @(
                @{ Name = 'Certificate with a thumbprint'; Method = 'Certificate'; Override = @{ FailOn = 'High'; ReviewArgument = @('-Profile', 'Quick') } }
                @{ Name = 'Certificate with a file'; Method = 'Certificate'; Override = @{ CertificateThumbprint = $null; CertificatePath = (Join-Path $work 'goverview.pfx') } }
                @{ Name = 'ClientSecret'; Method = 'ClientSecret'; Override = @{ AuthMethod = 'ClientSecret'; CertificateThumbprint = $null; FailOn = 'Critical' } }
                @{ Name = 'Az'; Method = 'Az'; Override = @{ AuthMethod = 'Az'; ClientId = $null; CertificateThumbprint = $null } }
            )
            foreach ($start in $startCases) {
                $override = @{ Alert = $true; AlertTarget = 'Teams'; AlertArgument = @('-ScoreDropPoints', '3'); WatchdogDays = 40 }
                foreach ($key in $start.Override.Keys) { $override[$key] = $start.Override[$key] }
                $plan = Get-SchedulePlan -Option (Get-ScheduleOption $override)
                $exec = @(([xml]$plan.Xml).GetElementsByTagName('Arguments'))
                $watchdogExec = @(([xml]$plan.WatchdogXml).GetElementsByTagName('Arguments'))
                $reviewWords = @(Split-CommandLine ($exec[0].InnerText))
                $planWords = @(Split-CommandLine ($plan.Actions[0].Substring($plan.Actions[0].IndexOf(' -NoProfile') + 1)))
                $reviewUse = @(Get-ParameterUse (Get-WordAfterScript $reviewWords) $reviewParams)
                $reviewProblem = @(Get-ParameterProblem $reviewUse $reviewParams) + @(Get-SignInProblem $reviewUse)
                Assert-That ($reviewUse.Count -ge 3 -and $reviewProblem.Count -eq 0 -and [string]@($reviewUse | Where-Object { $_.Name -eq 'AuthMethod' })[0].Value -eq $start.Method) "$($start.Name): the review command line should use only what Invoke-PPCSReview.ps1 declares and accepts (read $($reviewUse.Count) parameters; problems: $($reviewProblem -join '; '))."
                Assert-That (($planWords -join '|') -ceq ($reviewWords -join '|')) "$($start.Name): the plan on the screen and the task XML should hold the same review command line."
                $alertUse = @(Get-ParameterUse (Get-WordAfterScript @(Split-CommandLine ($exec[1].InnerText))) $alertParams)
                $alertProblem = @(Get-ParameterProblem $alertUse $alertParams)
                $watchdogUse = @(Get-ParameterUse (Get-WordAfterScript @(Split-CommandLine ($watchdogExec[0].InnerText))) $alertParams)
                $watchdogProblem = @(Get-ParameterProblem $watchdogUse $alertParams)
                Assert-That ($alertUse.Count -ge 4 -and $alertProblem.Count -eq 0 -and $watchdogUse.Count -ge 4 -and $watchdogProblem.Count -eq 0) "$($start.Name): the alert and the watchdog command lines should use only what Send-PPCSAlert.ps1 declares and accepts (problems: $(($alertProblem + $watchdogProblem) -join '; '))."
            }

            # ---- input that is refused
            $refused = @(
                @{ Name = 'Certificate without a certificate'; Override = @{ CertificateThumbprint = $null }; Text = '-AuthMethod Certificate needs a certificate.' }
                @{ Name = 'a thumbprint and a path'; Override = @{ CertificatePath = 'C:\x.pfx' }; Text = 'Both -CertificateThumbprint and -CertificatePath were given.' }
                @{ Name = 'a certificate with ClientSecret'; Override = @{ AuthMethod = 'ClientSecret' }; Text = '-CertificateThumbprint and -CertificatePath belong to -AuthMethod Certificate.' }
                @{ Name = 'no client ID'; Override = @{ ClientId = $null }; Text = '-AuthMethod Certificate needs -ClientId.' }
                @{ Name = 'the tenant organizations with a certificate'; Override = @{ TenantId = 'organizations' }; Text = "-TenantId 'organizations' is not a tenant an application can sign in to" }
                @{ Name = 'the tenant common with a client secret'; Override = @{ TenantId = 'common'; AuthMethod = 'ClientSecret'; CertificateThumbprint = $null }; Text = "-TenantId 'common' is not a tenant an application can sign in to" }
                @{ Name = 'a tenant name without a dot'; Override = @{ TenantId = 'contoso' }; Text = "-TenantId 'contoso' is not a tenant an application can sign in to" }
                @{ Name = 'a client ID with Az'; Override = @{ AuthMethod = 'Az'; CertificateThumbprint = $null }; Text = '-ClientId does not belong to -AuthMethod Az' }
                @{ Name = 'Password without a credential'; Override = @{ LogonType = 'Password' }; Text = '-LogonType Password needs -Credential.' }
                @{ Name = 'a credential with Interactive'; Override = @{ Credential = [pscredential]::new('CONTOSO\svc', [securestring]::new()) }; Text = '-Credential does not go with -LogonType Interactive' }
                @{ Name = '-Alert without a target'; Override = @{ Alert = $true }; Text = 'The alert needs to know where it goes.' }
                @{ Name = 'a watchdog without a target'; Override = @{ WatchdogDays = 10 }; Text = 'The alert needs to know where it goes.' }
                @{ Name = 'a target without an alert'; Override = @{ AlertTarget = 'Teams' }; Text = '-AlertTarget does nothing without -Alert or -WatchdogDays.' }
                @{ Name = 'alert arguments without an alert'; Override = @{ WatchdogDays = 10; AlertTarget = 'Teams'; AlertArgument = @('-Send') }; Text = '-AlertArgument does nothing without -Alert.' }
                @{ Name = 'a line break in the output folder'; Override = @{ OutputRoot = "D:\a`nb" }; Text = 'OutputRoot holds a control character or a line break.' }
                @{ Name = 'a line break in an extra argument'; Override = @{ ReviewArgument = @("-x`ny") }; Text = 'An extra argument holds a control character or a line break.' }
                @{ Name = 'a review script that does not exist'; Override = @{ ScriptPath = (Join-Path $work 'missing.ps1') }; Text = 'The review script was not found' }
                @{ Name = 'a PowerShell that does not exist'; Override = @{ PwshPath = (Join-Path $work 'missing-pwsh.exe') }; Text = 'PowerShell 7 was not found' }
            )
            foreach ($r in $refused) { $message = Get-PlanError $r.Override; Assert-That ($message.Contains($r.Text)) "$($r.Name): the message should hold '$($r.Text)' (got '$message')." }
            foreach ($tenant in '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35', 'contoso.com', 'contoso.onmicrosoft.com') {
                foreach ($method in 'Certificate', 'ClientSecret') {
                    $override = @{ TenantId = $tenant; AuthMethod = $method }
                    if ($method -eq 'ClientSecret') { $override['CertificateThumbprint'] = $null }
                    $message = Get-PlanError $override
                    Assert-That ($message -eq '(no error)') "A tenant ID or a domain name ($tenant) is a tenant an application can sign in to with -AuthMethod $method (got '$message')."
                }
            }
        }

        # ---- the script itself, as the Task Scheduler user would start it
        $common = @('-TenantId', 'contoso.onmicrosoft.com', '-AuthMethod', 'Certificate', '-ClientId', '11111111-2222-3333-4444-555555555555', '-CertificateThumbprint', ('AB' * 20), '-OutputRoot', $reviewsRoot, '-ScriptPath', $stubReview, '-PwshPath', $pwshExe)
        $scratch = '\GOVerviewTest-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '\'
        $dry = Invoke-Child -Path $registerScript -Argument ($common + @('-TaskPath', $scratch, '-Alert', '-AlertTarget', 'Teams', '-WatchdogDays', '40', '-WhatIf'))
        Assert-That ($dry.Exit -eq 0 -and $dry.Out.Contains("Task:       $($scratch)GOVerview review - contoso") -and $dry.Out.Contains('Action 1:') -and $dry.Out.Contains('Action 2:') -and $dry.Out.Contains('Watchdog:') -and $dry.Out.Contains('-WhatIf: nothing was registered and no folder was created.')) "-WhatIf should show the plan and end with exit code 0. Output: $($dry.All.Trim())"
        Assert-That (-not (Test-Path -LiteralPath (Join-Path $reviewsRoot 'contoso')) -and -not (Get-ScheduledTask -TaskPath $scratch -ErrorAction SilentlyContinue)) '-WhatIf should register nothing and create no folder.'
        Assert-That (-not $dry.All.Contains($clientCanary) -and -not $dry.All.Contains($webhookSecret)) 'The plan on the screen must not hold a secret.'
        $bad = Invoke-Child -Path $registerScript -Argument @('-TenantId', 'contoso.onmicrosoft.com', '-AuthMethod', 'Certificate', '-OutputRoot', $reviewsRoot, '-ScriptPath', $stubReview, '-WhatIf')
        Assert-That ($bad.Exit -eq 1 -and $bad.Err.Contains('ERROR: -AuthMethod Certificate needs -ClientId.') -and $bad.Err -match '(?m)^Try: ') "A refused input should end with exit code 1 and an error with a Try line. Output: $($bad.All.Trim())"
        $bad = Invoke-Child -Path $registerScript -Argument ($common + @('-DayOfMonth', '31', '-WhatIf'))
        Assert-That ($bad.Exit -eq 1 -and $bad.All -match 'DayOfMonth') "-DayOfMonth 31 should be refused (1 to 28 or Last). Output: $($bad.All.Trim())"
        $gone = Invoke-Child -Path $registerScript -Argument @('-Unregister', '-Slug', 'contoso', '-TaskPath', $scratch, '-WhatIf')
        Assert-That ($gone.Exit -eq 0 -and $gone.Out.Contains('Not found, nothing to remove') -and $gone.Out.Contains('Run folders were not touched.')) "-Unregister of a task that does not exist should say so. Output: $($gone.All.Trim())"
        $gone = Invoke-Child -Path $registerScript -Argument @('-Unregister')
        Assert-That ($gone.Exit -eq 1 -and $gone.Err.Contains('ERROR: -Unregister needs to know which task.')) "-Unregister without a name should be refused. Output: $($gone.All.Trim())"

        if ($SkipTaskScheduler) { $skipped.Add('Register-PPCSSchedule.ps1: the registration of a real task in a scratch folder of Task Scheduler was skipped (-SkipTaskScheduler).') }
        else {
            try {
                $reg = Invoke-Child -Path $registerScript -Argument ($common + @('-TaskPath', $scratch, '-Alert', '-AlertTarget', 'Generic', '-WatchdogDays', '40'))
                if ($reg.Exit -ne 0 -and $reg.All -match 'Access is denied|0x80070005|not have permission|not allowed') { $skipped.Add("Register-PPCSSchedule.ps1: this account may not register tasks, so the real registration was skipped ($($reg.Err.Trim()))") }
                else {
                    Assert-That ($reg.Exit -eq 0 -and $reg.Out.Contains('Registered.') -and $reg.Out.Contains('Registered the watchdog:')) "The registration should succeed. Output: $($reg.All.Trim())"
                    $tasks = @(Get-ScheduledTask -TaskPath $scratch -ErrorAction SilentlyContinue)
                    Assert-That ($tasks.Count -eq 2 -and (@($tasks.TaskName) -contains 'GOVerview review - contoso') -and (@($tasks.TaskName) -contains 'GOVerview review - contoso (watchdog)')) "Two tasks should be registered (found: $(@($tasks.TaskName) -join ', '))."
                    $main = $tasks | Where-Object { $_.TaskName -eq 'GOVerview review - contoso' }
                    if ($main) {
                        Assert-That (@($main.Actions).Count -eq 2 -and $main.Actions[0].Execute -eq $pwshExe -and $main.Actions[0].Arguments -like '*-File*-TenantId contoso.onmicrosoft.com*' -and $main.Actions[0].WorkingDirectory -eq (Join-Path $reviewsRoot 'contoso') -and $main.Actions[1].Arguments -like '*Send-PPCSAlert.ps1*-Send*') 'The registered task should run the review and then the alert in the tenant folder.'
                        Assert-That (@($main.Triggers).Count -eq 1 -and $main.Settings.ExecutionTimeLimit -eq 'PT4H' -and $main.Principal.RunLevel -eq 'Limited') 'The registered task should have one trigger, a time limit of 4 hours and no elevation.'
                        $exported = Export-ScheduledTask -TaskName $main.TaskName -TaskPath $scratch
                        Assert-That ($exported -notmatch '(?i)<Password>' -and -not $exported.Contains($clientCanary) -and -not $exported.Contains($webhookSecret)) 'The exported task should hold no password and no secret.'
                    }
                    Assert-That (Test-Path -LiteralPath (Join-Path $reviewsRoot 'contoso') -PathType Container) 'The tenant folder for the run folders should exist after the registration.'
                    [IO.File]::WriteAllText((Join-Path (Join-Path $reviewsRoot 'contoso') 'earlier-run.txt'), 'keep me')
                    $off = Invoke-Child -Path $registerScript -Argument @('-Unregister', '-Slug', 'contoso', '-TaskPath', $scratch)
                    Assert-That ($off.Exit -eq 0 -and $off.Out.Contains('Removed:') -and -not (Get-ScheduledTask -TaskPath $scratch -ErrorAction SilentlyContinue)) "-Unregister should remove both tasks. Output: $($off.All.Trim())"
                    Assert-That (Test-Path -LiteralPath (Join-Path (Join-Path $reviewsRoot 'contoso') 'earlier-run.txt')) '-Unregister must never delete a run folder.'
                }
            }
            finally {
                Get-ScheduledTask -TaskPath $scratch -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false -ErrorAction SilentlyContinue
                try { $service = New-Object -ComObject 'Schedule.Service'; $service.Connect(); $service.GetFolder('\').DeleteFolder($scratch.Trim('\'), 0) } catch { Write-Verbose "The scratch folder of Task Scheduler was not there to delete: $($_.Exception.Message)" }
            }
        }
    }
    finally { $env:PPCS_CLIENT_SECRET = $savedClientSecret; $env:PPCS_ALERT_WEBHOOK = '' }
}

# ======================================================================== 7. the templates: a small check that needs no YAML module (line by line, for what matters in a template that runs with a secret)
$ghTemplate = Join-Path $templateDir 'goverview-review.github-actions.yml.template'
$adoTemplate = Join-Path $templateDir 'goverview-review.azure-pipelines.yml.template'
$secretKey = '(?i)(?:secret|password|passwd|token|api-?key|api_key|private-?key|credential|webhook|pfx)'
$literalSecrets = @(
    @{ Name = 'a GitHub token'; Pattern = '\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}' }
    @{ Name = 'a Slack token or webhook address'; Pattern = '\bxox[abprs]-[A-Za-z0-9-]{10,}|hooks\.slack\.com/services/T[A-Z0-9]+/B[A-Z0-9]+/[A-Za-z0-9]+' }
    @{ Name = 'a Teams or Power Automate webhook address'; Pattern = 'logic\.azure\.com\S*sig=|webhook\.office\.com/webhookb2/|api\.powerplatform\.com\S*sig=' }
    @{ Name = 'a private key'; Pattern = '-----BEGIN [A-Z ]*PRIVATE KEY-----' }
    @{ Name = 'a long base64 text'; Pattern = '[A-Za-z0-9+/]{80,}={0,2}' }
    @{ Name = 'a cloud access key'; Pattern = '\bAKIA[0-9A-Z]{16}\b' }
)
# The lines that are inside a script (a run: or pwsh: block, comment lines of the script included).
function Get-ScriptLine {
    param([string[]]$Line)
    $inBlock = $false
    $keyIndent = 0
    for ($i = 0; $i -lt $Line.Count; $i++) {
        $text = $Line[$i]
        $indent = $text.Length - $text.TrimStart().Length
        if ($inBlock) {
            if ($text.Trim() -eq '' -or $indent -gt $keyIndent) { [pscustomobject]@{ Number = $i + 1; Text = $text }; continue }
            $inBlock = $false
        }
        if ($text -match '^(\s*)(-\s+)?(run|pwsh|powershell|script|bash):\s*[|>][-+]?\s*$') {
            $inBlock = $true
            $keyIndent = $Matches[1].Length + $(if ($Matches[2]) { $Matches[2].Length } else { 0 })
        }
        elseif ($text -match '^\s*(?:-\s+)?(?:run|pwsh|powershell|script|bash):\s*([^|>#\s].*)$') { [pscustomobject]@{ Number = $i + 1; Text = $Matches[1] } }
    }
}
# The steps of the job: the text of each "- ..." item under steps:
function Get-StepText {
    param([string[]]$Line)
    $start = -1
    for ($i = 0; $i -lt $Line.Count; $i++) { if ($Line[$i] -match '^(\s*)steps:\s*$') { $start = $i; $stepsIndent = $Matches[1].Length; break } }
    if ($start -lt 0) { return }
    $current = $null
    for ($i = $start + 1; $i -lt $Line.Count; $i++) {
        $text = $Line[$i]
        $indent = $text.Length - $text.TrimStart().Length
        if ($text.Trim() -ne '' -and $text.TrimStart()[0] -ne '#' -and $indent -le $stepsIndent) { break }
        if ($text -match "^\s{$($stepsIndent + 2)}-\s") { if ($null -ne $current) { $current }; $current = $text; continue }
        if ($null -ne $current) { $current += "`n" + $text }
    }
    if ($null -ne $current) { $current }
}
function Get-TemplateFinding {
    param([string]$Text, [ValidateSet('GitHub', 'Azure')][string]$Kind)
    $found = New-Object System.Collections.Generic.List[string]
    $lines = @($Text -split "`r?`n")
    $code = @(for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -notmatch '^\s*(#.*)?$') { [pscustomobject]@{ Number = $i + 1; Indent = ($lines[$i].Length - $lines[$i].TrimStart().Length); Text = $lines[$i] } } })
    $comments = @($lines | Where-Object { $_ -match '^\s*#' })
    $script = @(Get-ScriptLine $lines)
    $steps = @(Get-StepText $lines)
    $all = ($lines -join "`n")

    # ---- for both: no secret in the text, and nothing that runs what it downloads
    foreach ($p in $literalSecrets) { if ($all -match $p.Pattern) { $found.Add("holds $($p.Name)") } }
    foreach ($c in $code) {
        if ($c.Text -match "^\s*(?:-\s+)?([A-Za-z0-9_.-]*$secretKey[A-Za-z0-9_.-]*)\s*:\s*(\S.*)$") {
            $value = $Matches[2].Trim().Trim('"', "'")
            if ($value -notmatch '^(?:\$\{\{|\$\(|true$|false$|none$)') { $found.Add("line $($c.Number): $($Matches[1]) has a literal value (a secret must come from secrets.* or a secret variable)") }
        }
    }
    foreach ($s in $script) {
        if ($s.Text -match '(?i)\b(?:iex|Invoke-Expression)\b|Set-ExecutionPolicy|\|\s*(?:sh|bash)\b|DownloadString') { $found.Add("line $($s.Number): a script runs text it fetched or changes the execution policy (dangerous command)") }
        if ($s.Text -match "(?i)\b(?:Write-Output|Write-Host|echo|Out-Host)\b.*\`$env:\w*$secretKey") { $found.Add("line $($s.Number): a script prints a secret") }
    }
    if ($all -notmatch '(?i)tenant data') { $found.Add('does not warn that the artifact holds tenant data') }
    if (-not (@($comments | Where-Object { $_ -match '(?i)access-controlled' }).Count -gt 0 -and @($comments | Where-Object { $_ -match '^\s*#\s*-\s+(?:name|task|pwsh):' }).Count -gt 0)) { $found.Add('has no commented step that publishes to an access-controlled location') }
    if (@($code | Where-Object { $_.Text -match 'Send-PPCSAlert\.ps1' }).Count -eq 0) { $found.Add('has no alert step (Send-PPCSAlert.ps1)') }
    if ($all -notmatch 'docs/service-principal\.md') { $found.Add('does not point to docs/service-principal.md') }
    if (@($code | Where-Object { $_.Text -match '-AuthMethod Certificate' }).Count -eq 0 -or $all -notmatch 'ClientSecret' -or $all -notmatch '-AuthMethod Az') { $found.Add('should use -AuthMethod Certificate and mention ClientSecret and Az') }
    if ($all -notmatch '(?m)^\s+if \(\$code -eq 1\) \{ exit 1 \}\r?\n\s+exit 0') { $found.Add('the review step must end with an explicit exit 0 after the exit for code 1 (the shell would end the step with the exit code of the review)') }
    $commit = @()
    for ($i = 0; $i -lt $code.Count; $i++) {
        if ($code[$i].Text -match '^\s*ref:\s*(\S+)\s*$') { $commit += $Matches[1] }
        if ($code[$i].Text -match '^\s*-\s+name:\s*GOVERVIEW_COMMIT\s*$' -and $i + 1 -lt $code.Count -and $code[$i + 1].Text -match '^\s*value:\s*(\S+)\s*$') { $commit += $Matches[1] }
    }
    if ($commit.Count -eq 0 -or @($commit | Where-Object { $_ -notmatch '^(?:[0-9a-f]{40}|REPLACE_WITH_THE_FULL_COMMIT_SHA_YOU_HAVE_REVIEWED)$' }).Count -gt 0) { $found.Add('the commit of the review script is not a full commit SHA (or the placeholder for one)') }
    # the warning has to be next to the step that stores the data, not only at the top of the file
    $storing = @($steps | Where-Object { $_ -match 'actions/upload-artifact@|PublishPipelineArtifact@1' } | Select-Object -First 1)
    if ($storing.Count -eq 1) {
        $first = ($storing[0] -split "`n")[0]
        $at = [array]::IndexOf($lines, $first)
        $above = @(for ($j = $at - 1; $j -ge 0 -and $lines[$j] -match '^\s*#'; $j--) { $lines[$j] })
        if (@($above | Where-Object { $_ -match '(?i)tenant data' }).Count -eq 0) { $found.Add('the step that stores the run folder is not preceded by a warning that the artifact holds tenant data') }
    }

    if ($Kind -eq 'GitHub') {
        foreach ($key in 'name', 'on', 'permissions', 'jobs') { if (@($code | Where-Object { $_.Indent -eq 0 -and $_.Text -match "^${key}:" }).Count -eq 0) { $found.Add("has no top-level $key") } }
        $on = @($code | Where-Object { $_.Indent -eq 0 -and $_.Text -match '^on:' } | Select-Object -First 1)
        if ($on.Count -eq 1) {
            $onBlock = @()
            foreach ($next in @($code | Where-Object { $_.Number -gt $on[0].Number })) { if ($next.Indent -eq 0) { break }; $onBlock += $next }
            if (@($onBlock | Where-Object { $_.Text -match '^\s+schedule:' }).Count -eq 0) { $found.Add('does not run on a schedule') }
            if (@($onBlock | Where-Object { $_.Text -match '^\s+workflow_dispatch:' }).Count -eq 0) { $found.Add('cannot be started by hand (workflow_dispatch)') }
            foreach ($t in $onBlock) { if ($t.Indent -eq 2 -and $t.Text -match '^\s+(push|pull_request|pull_request_target|workflow_run|issue_comment|issues|release|fork|watch):') { $found.Add("line $($t.Number): trigger $($Matches[1]) can run for people who should not use the secrets (only schedule and workflow_dispatch)") } }
            $cron = @($onBlock | Where-Object { $_.Text -match '-\s*cron:\s*[''"]([^''"]+)[''"]' } | ForEach-Object { $Matches[1] })
            if ($cron.Count -eq 0) { $found.Add('has no cron expression') }
            foreach ($e in $cron) { if (@($e.Trim() -split '\s+').Count -ne 5) { $found.Add("the cron expression '$e' needs five fields") } }
        }
        $perm = @($code | Where-Object { $_.Indent -eq 0 -and $_.Text -match '^permissions:' } | Select-Object -First 1)
        if ($perm.Count -eq 1 -and $perm[0].Text -match '^permissions:\s*\S') { $found.Add('permissions must list each scope (contents: read), not a shorthand') }
        if (@($code | Where-Object { $_.Text -match '^\s+contents:\s*read\s*$' }).Count -eq 0) { $found.Add('does not grant contents: read') }
        foreach ($c in $code) { if ($c.Text -match '^\s+[a-z-]+:\s*write\s*$' -or $c.Text -match '^\s*permissions:\s*write-all') { $found.Add("line $($c.Number): a write permission (the workflow must only read)") } }
        foreach ($c in $code) {
            if ($c.Text -match '^\s*(?:-\s+)?uses:\s*(\S+)') {
                $use = $Matches[1]
                if ($use -notmatch '^\./' -and $use -notmatch '^[\w.-]+/[\w.-]+(?:/[\w./-]+)?@[0-9a-f]{40}$') { $found.Add("line $($c.Number): $use is not pinned to a full commit SHA") }
            }
            if ($c.Text -match 'secrets\.' -and $c.Text -notmatch '^\s+[A-Za-z_][A-Za-z0-9_-]*:\s*\$\{\{\s*secrets\.[A-Za-z0-9_]+\s*\}\}\s*$') { $found.Add("line $($c.Number): a secret is used other than as the whole value of an environment variable or an input") }
        }
        foreach ($s in $script) { if ($s.Text -match '\$\{\{') { $found.Add("line $($s.Number): an expression inside a script (pass it through env: instead; it can be injected and it can leak a secret)") } }
        foreach ($step in $steps) {
            if ($step -match '(?m)^\s+(?:-\s+)?run:' -and $step -notmatch '(?m)^\s+(?:-\s+)?shell:\s*pwsh\s*$') { $found.Add("the step '$((($step -split "`n")[0]).Trim())' runs a script without shell: pwsh") }
            if ($step -match 'actions/upload-artifact@') {
                if ($step -notmatch '(?m)^\s+retention-days:\s*(\d+)\s*$') { $found.Add('the artifact has no retention-days (the repository default is 90 days)') }
                elseif ([int]$Matches[1] -lt 1 -or [int]$Matches[1] -gt 14) { $found.Add("retention-days is $($Matches[1]); an artifact with tenant data should be kept 14 days at most") }
            }
        }
        if (@($steps | Where-Object { $_ -match 'actions/upload-artifact@' }).Count -eq 0) { $found.Add('has no upload-artifact step') }
        if (@($code | Where-Object { $_.Text -match '^\s+timeout-minutes:\s*\d+' }).Count -eq 0) { $found.Add('has no timeout-minutes') }
    }
    else {
        if (@($code | Where-Object { $_.Indent -eq 0 -and $_.Text -match '^trigger:\s*none\s*$' }).Count -eq 0) { $found.Add('needs trigger: none (otherwise every push runs the review)') }
        if (@($code | Where-Object { $_.Indent -eq 0 -and $_.Text -match '^pr:\s*none\s*$' }).Count -eq 0) { $found.Add('needs pr: none (otherwise a pull request runs the review with the secrets)') }
        if (@($code | Where-Object { $_.Text -match '^\s*-\s+cron:' }).Count -eq 0) { $found.Add('has no schedule (cron)') }
        foreach ($c in $code) { if ($c.Text -match '-\s*cron:\s*[''"]([^''"]+)[''"]' -and @($Matches[1].Trim() -split '\s+').Count -ne 5) { $found.Add("the cron expression '$($Matches[1])' needs five fields") } }
        if (@($code | Where-Object { $_.Text -match '^\s+include:' }).Count -eq 0) { $found.Add('the schedule does not name its branches') }
        if (@($code | Where-Object { $_.Text -match '^\s+always:\s*true\s*$' }).Count -eq 0) { $found.Add('the schedule needs always: true (the review must run although no code changed)') }
        if (@($code | Where-Object { $_.Text -match '^\s+vmImage:' }).Count -eq 0) { $found.Add('has no pool with a vmImage') }
        if (@($code | Where-Object { $_.Text -match '^\s+-\s+group:\s*\S' }).Count -eq 0) { $found.Add('takes its settings from no variable group') }
        if (@($steps | Where-Object { $_ -match 'PublishPipelineArtifact@1' -and $_ -match 'targetPath:' -and $_ -match 'artifact:' }).Count -eq 0) { $found.Add('has no PublishPipelineArtifact@1 step with a targetPath and an artifact name') }
        if ($all -notmatch '(?i)retention') { $found.Add('does not explain that retention is a project setting') }
        if (@($code | Where-Object { $_.Text -match '^\s+timeoutInMinutes:\s*\d+' }).Count -eq 0) { $found.Add('has no timeoutInMinutes') }
        foreach ($c in $code) { if ($c.Text -match '^\s*-\s+(?:powershell|script|bash|sh|cmd):') { $found.Add("line $($c.Number): a step does not use pwsh") } }
        foreach ($s in $script) { if ($s.Text -match "\`$\([A-Za-z0-9_.]*$secretKey[A-Za-z0-9_.]*\)") { $found.Add("line $($s.Number): the macro of a secret inside a script (map it through env: instead)") } }
    }
    return $found.ToArray()
}
function Test-TemplatePath {
    param([string]$Path)
    $full = $Path.Replace('/', '\')
    if ($full -match '\\\.github\\workflows\\' -or $full -match '(?i)\\azure-pipelines\.ya?ml$') { return "$Path is a place where a workflow or a pipeline runs by itself" }
    if ($full -notmatch '\.template$') { return "$Path should end with .template so that nothing runs it" }
    return ''
}

$ghText = [IO.File]::ReadAllText($ghTemplate)
$adoText = [IO.File]::ReadAllText($adoTemplate)
foreach ($t in @(@('GitHub Actions', $ghText, 'GitHub'), @('Azure DevOps', $adoText, 'Azure'))) {
    $findings = @(Get-TemplateFinding -Text $t[1] -Kind $t[2])
    Assert-That ($findings.Count -eq 0) "The $($t[0]) template has problems: $($findings -join '; ')"
}
foreach ($f in @($ghTemplate, $adoTemplate)) { Assert-That ((Test-TemplatePath $f) -eq '') "The template $f is in the wrong place or has the wrong name: $(Test-TemplatePath $f)" }
$workflowFolder = Join-Path $RepoPath '.github\workflows'
Assert-That (@(Get-ChildItem -LiteralPath $templateDir -File | Where-Object { $_.Name -notmatch '\.template$' }).Count -eq 0) 'Every file in companions\templates should end with .template, so that no service runs it.'
Assert-That (@(Get-ChildItem -LiteralPath $workflowFolder -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'goverview-review*' }).Count -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $RepoPath 'azure-pipelines.yml'))) 'The templates must not be copied where GitHub or Azure DevOps would run them in this repository.'
Assert-That ((Test-TemplatePath (Join-Path $RepoPath '.github\workflows\goverview-review.yml')) -ne '' -and (Test-TemplatePath (Join-Path $RepoPath 'companions\templates\x.yml')) -ne '' -and (Test-TemplatePath (Join-Path $RepoPath 'azure-pipelines.yml')) -ne '') 'A workflow in .github\workflows, a file without .template and an azure-pipelines.yml should be refused.'
# the workflow of this repository follows the same rules the template does for permissions and pinning, so the template is no looser than what runs here
$validate = [IO.File]::ReadAllText((Join-Path $workflowFolder 'validate.yml'))
$ghCheckout = [regex]::Match($ghText, '(?m)^.*uses: actions/checkout@([0-9a-f]{40})\r?$')
$validateCheckout = [regex]::Match($validate, '(?m)^.*uses: actions/checkout@([0-9a-f]{40})\r?$')
Assert-That ($validate -match '(?m)^permissions:\s*\r?\n\s+contents: read' -and $ghCheckout.Success -and $validateCheckout.Success -and $ghCheckout.Groups[1].Value -eq $validateCheckout.Groups[1].Value) 'The template should pin actions/checkout to the same commit as validate.yml and read only, like validate.yml.'

# ---- the command lines of the templates against the real parameters, and every -AuthMethod value they name (their comments included)
# The words that a PowerShell script puts after the script that pwsh starts with -File <script> (the parser reads quoting, variables and line continuations).
function Get-CommandWord {
    param([string]$Code, [string]$Script)
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Code, [ref]$null, [ref]$null)
    foreach ($command in @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true))) {
        $element = @($command.CommandElements)
        $at = -1
        for ($i = 1; $i -lt $element.Count; $i++) { if ($element[$i].Extent.Text -like "*$Script*" -and $element[$i - 1].Extent.Text -ieq '-File') { $at = $i; break } }
        if ($at -ge 0) { , @(for ($j = $at + 1; $j -lt $element.Count; $j++) { $element[$j].Extent.Text.Trim('"', "'") }) }
    }
}
foreach ($t in @(@('GitHub Actions', $ghText), @('Azure DevOps', $adoText))) {
    $scriptText = (@(Get-ScriptLine @($t[1] -split "`r?`n") | ForEach-Object { $_.Text }) -join "`n")
    $scriptErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($scriptText, [ref]$null, [ref]$scriptErrors)
    Assert-That ($scriptErrors.Count -eq 0) "The scripts of the $($t[0]) template should parse as PowerShell ($(@($scriptErrors | ForEach-Object { $_.Message })[0]))."
    $reviewCommand = @(Get-CommandWord $scriptText 'Invoke-PPCSReview.ps1')
    $alertCommand = @(Get-CommandWord $scriptText 'Send-PPCSAlert.ps1')
    Assert-That ($reviewCommand.Count -eq 1 -and $alertCommand.Count -eq 1) "The $($t[0]) template should start the review once and the alert once (found $($reviewCommand.Count) and $($alertCommand.Count))."
    foreach ($words in $reviewCommand) {
        $use = @(Get-ParameterUse $words $reviewParams)
        $problem = @(Get-ParameterProblem $use $reviewParams) + @(Get-SignInProblem $use)
        Assert-That ($use.Count -ge 5 -and $problem.Count -eq 0) "The review command line of the $($t[0]) template should use only what Invoke-PPCSReview.ps1 declares and accepts (read $($use.Count) parameters; problems: $($problem -join '; '))."
    }
    foreach ($words in $alertCommand) {
        $use = @(Get-ParameterUse $words $alertParams)
        $problem = @(Get-ParameterProblem $use $alertParams)
        Assert-That ($use.Count -ge 3 -and $problem.Count -eq 0) "The alert command line of the $($t[0]) template should use only what Send-PPCSAlert.ps1 declares and accepts (read $($use.Count) parameters; problems: $($problem -join '; '))."
    }
    foreach ($m in [regex]::Matches($t[1], '-AuthMethod\s+([A-Za-z]+)')) { Assert-That ($reviewParams['AuthMethod'].Set -contains $m.Groups[1].Value) "The $($t[0]) template names -AuthMethod $($m.Groups[1].Value), which Invoke-PPCSReview.ps1 does not accept." }
}

# ---- each rule, against a made-up violation
function Assert-Finding {
    param([string]$Name, [string]$Kind, [string]$Original, [string]$Pattern, [string]$Replacement, [string]$Expected)
    $changed = [regex]::Replace($Original, $Pattern, $Replacement)
    Assert-That ($changed -cne $Original) "$Name`: the made-up violation did not change the template (pattern $Pattern)."
    $problems = @(Get-TemplateFinding -Text $changed -Kind $Kind) -join ' | '
    Assert-That ($problems.Contains($Expected)) "$Name`: the check should report '$Expected' (it reported: $problems)."
}
$gh = @(
    @('an action pinned to a tag', 'actions/checkout@[0-9a-f]{40}', 'actions/checkout@v4', 'is not pinned to a full commit SHA')
    @('an action pinned to a short SHA', 'actions/upload-artifact@[0-9a-f]{40}', 'actions/upload-artifact@cf430e0', 'is not pinned to a full commit SHA')
    @('a write permission', '(?m)^(\s+)contents: read', '${1}contents: write', 'a write permission')
    @('a shorthand permission', '(?m)^permissions:\s*\r?\n\s+contents: read', 'permissions: read-all', 'permissions must list each scope')
    @('no artifact retention', '(?m)^\s+retention-days: 7\r?\n', '', 'the artifact has no retention-days')
    @('a retention of 90 days', 'retention-days: 7', 'retention-days: 90', 'should be kept 14 days at most')
    @('a literal password', 'PPCS_CERTIFICATE_PASSWORD: \$\{\{ secrets\.PPCS_CERTIFICATE_PASSWORD \}\}', 'PPCS_CERTIFICATE_PASSWORD: hunter2-hunter2', 'has a literal value')
    @('a secret that is not a whole value', 'PPCS_ALERT_WEBHOOK: \$\{\{ secrets\.PPCS_ALERT_WEBHOOK \}\}', 'PPCS_ALERT_WEBHOOK: x$${{ secrets.PPCS_ALERT_WEBHOOK }}', 'a secret is used other than as the whole value')
    @('an expression in a script', '-Target Teams -Send -MaxRunAgeDays 1\r?\n', ('-Target Teams -Send -MaxRunAgeDays 1 -Note $${{ github.event.head_commit.message }}' + "`n"), 'an expression inside a script')
    @('a script without shell: pwsh', '(?m)^        shell: pwsh\r?\n        run: Remove-Item', '        run: Remove-Item', 'runs a script without shell: pwsh')
    @('a trigger on pull requests from forks', '(?m)^  workflow_dispatch:', "  workflow_dispatch:`n  pull_request_target:", 'trigger pull_request_target')
    @('a branch instead of a commit', 'ref: REPLACE_WITH_THE_FULL_COMMIT_SHA_YOU_HAVE_REVIEWED', 'ref: main', 'is not a full commit SHA')
    @('no way to start it by hand', '(?m)^  workflow_dispatch:\r?\n', '', 'cannot be started by hand')
    @('a cron expression with four fields', '''23 5 1 \* \*''', '''23 5 1 *''', 'needs five fields')
    @('no tenant data warning at the artifact', 'the artifact holds tenant data', 'the artifact holds some data', 'is not preceded by a warning that the artifact holds tenant data')
    @('a script that runs what it downloads', 'run: Remove-Item -LiteralPath', 'run: iex (Invoke-WebRequest https://example.com/x.ps1).Content; Remove-Item -LiteralPath', 'dangerous command')
    @('a script that prints a secret', '& pwsh -NoProfile -File "\$env:GITHUB_WORKSPACE\\goverview\\companions', 'Write-Output $$env:PPCS_ALERT_WEBHOOK; & pwsh -NoProfile -File "$$env:GITHUB_WORKSPACE\goverview\companions', 'prints a secret')
    @('a review step that ends with the exit code of the review', '(?m)^\s+exit 0\r?\n', '', 'explicit exit 0')
    @('no timeout', '(?m)^\s+timeout-minutes: 240\r?\n', '', 'no timeout-minutes')
    @('no alert', 'Send-PPCSAlert\.ps1', 'Send-Other.ps1', 'no alert step')
    @('a Slack webhook address in the text', 'REPLACE_WITH_THE_FULL_COMMIT_SHA_YOU_HAVE_REVIEWED', 'https://hooks.slack.com/services/T01234567/B01234567/abcdefghijklmnop', 'holds a Slack token or webhook address')
)
Assert-That ($gh.Count % 4 -eq 0) 'Each GitHub case is four strings: a name, a pattern, its replacement and the finding that should be reported.'
for ($n = 0; $n -lt $gh.Count; $n += 4) { Assert-Finding -Name "GitHub: $($gh[$n])" -Kind 'GitHub' -Original $ghText -Pattern $gh[$n + 1] -Replacement $gh[$n + 2] -Expected $gh[$n + 3] }
$ado = @(
    @('no trigger: none', '(?m)^trigger: none\r?\n', '', 'needs trigger: none')
    @('a pull request trigger', '(?m)^pr: none', 'pr: [main]', 'needs pr: none')
    @('a schedule that does not run without a code change', '(?m)^\s+always: true\r?\n', '', 'needs always: true')
    @('a cron expression with six fields', '''23 5 1 \* \*''', '''0 23 5 1 * *''', 'needs five fields')
    @('a literal webhook', 'PPCS_ALERT_WEBHOOK: \$\(PPCS_ALERT_WEBHOOK\)', 'PPCS_ALERT_WEBHOOK: https://example.com/hook', 'has a literal value')
    @('a secret macro in a script', '-Target Teams -Send -MaxRunAgeDays 1\r?\n', ('-Target Teams -Send -MaxRunAgeDays 1 -Note $$(PPCS_ALERT_WEBHOOK)' + "`n"), 'the macro of a secret inside a script')
    @('no artifact step', 'PublishPipelineArtifact@1', 'CopyFiles@2', 'has no PublishPipelineArtifact@1 step')
    @('Windows PowerShell', '- pwsh: \|', '- powershell: |', 'does not use pwsh')
    @('no tenant data warning at the artifact', 'the artifact holds tenant data', 'the artifact holds some data', 'is not preceded by a warning that the artifact holds tenant data')
    @('no timeout', '(?m)^\s+timeoutInMinutes: 240\r?\n', '', 'no timeoutInMinutes')
    @('a branch instead of a commit', 'REPLACE_WITH_THE_FULL_COMMIT_SHA_YOU_HAVE_REVIEWED', 'main', 'not a full commit SHA')
    @('a review step that ends with the exit code of the review', '(?m)^\s+exit 0\r?\n', '', 'explicit exit 0')
)
Assert-That ($ado.Count % 4 -eq 0) 'Each Azure DevOps case is four strings: a name, a pattern, its replacement and the finding that should be reported.'
for ($n = 0; $n -lt $ado.Count; $n += 4) { Assert-Finding -Name "Azure DevOps: $($ado[$n])" -Kind 'Azure' -Original $adoText -Pattern $ado[$n + 1] -Replacement $ado[$n + 2] -Expected $ado[$n + 3] }
# ======================================================================== 8. the companions themselves
$commonParameter = @([Management.Automation.PSCmdlet]::CommonParameters) + @([Management.Automation.PSCmdlet]::OptionalCommonParameters)
foreach ($companion in @($alertScript, $registerScript)) {
    $name = Split-Path -Leaf $companion
    $text = [IO.File]::ReadAllText($companion)
    $parseErrors = $null
    $parseTokens = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($companion, [ref]$parseTokens, [ref]$parseErrors)
    Assert-That ($parseErrors.Count -eq 0) "$name should parse without errors."
    Assert-That ($text -match '(?s)^\s*<#.*?\.SYNOPSIS.*?\.DESCRIPTION.*?\.EXAMPLE.*?#>') "$name should start with comment-based help (SYNOPSIS, DESCRIPTION and EXAMPLE)."
    Assert-That ($text -match '(?m)^#requires -Version 7\.0\s*$' -and $text -match '(?m)^\[CmdletBinding\(.*SupportsShouldProcess') "$name needs #requires -Version 7.0 and [CmdletBinding(SupportsShouldProcess)]."
    Assert-That (-not ([IO.File]::ReadAllBytes($companion) | Where-Object { $_ -gt 127 })) "$name should be ASCII only."
    Assert-That ($text -notmatch '(?i)\bWrite-Host\b|\bInvoke-Expression\b|\biex\b') "$name should not use Write-Host or Invoke-Expression."
    Assert-That ($text -notmatch '(?i)-SkipCertificateCheck|-AllowInsecureRedirect|-SkipHeaderValidation|ServerCertificateValidationCallback') "$name must not turn off certificate or redirect checks."
    foreach ($declared in $ast.ParamBlock.Parameters) {
        $declaredName = $declared.Name.VariablePath.UserPath
        Assert-That ($text -match "(?m)^\.PARAMETER $declaredName\s*$") "$name`: the parameter $declaredName has no .PARAMETER help."
    }
}
$alertText = [IO.File]::ReadAllText($alertScript)
$alertParameters = @((Get-Command $alertScript).Parameters.Keys | Where-Object { $_ -notin $commonParameter })
Assert-That ((@($alertParameters | Where-Object { $_ -match '(?i)webhook|^uri$|^url$|secret|token' })).Count -eq 0) "The webhook address must not be a parameter, only the environment variable (parameters: $($alertParameters -join ', '))."
Assert-That ($alertText.Contains("`$WebhookVariable = 'PPCS_ALERT_WEBHOOK'") -and $alertText.Contains('[Environment]::GetEnvironmentVariable($WebhookVariable)')) 'The webhook address should be read from PPCS_ALERT_WEBHOOK.'
Assert-That (@($alertText -split "`r?`n" | Where-Object { $_ -match 'http://' -and $_ -notmatch 'adaptivecards\.io' }).Count -eq 0) 'The alert script should not hold an http: address (the Adaptive Card schema is the only one).'
Assert-That ($alertText -match '-MaximumRedirection 0 -SkipHttpErrorCheck' -and $alertText -match '\$MaxRetry = 2\b' -and $alertText -match '\$MaxRetryWaitSec = 120\b' -and $alertText -match '-Verbose:\$false') 'The post should not follow redirects, should retry at most twice, wait at most 120 seconds and not print the address with -Verbose.'
Assert-That ($alertText -notmatch '(?i)Send-MailMessage|smtp') 'Email is not built in: a pipeline uses alert.md with its own mail task.'
Assert-That ($alertText -notmatch '(?i)graph\.microsoft\.com|login\.microsoftonline|api\.powerplatform|Connect-MgGraph|Connect-AzAccount|Get-AzAccessToken') 'The alert script should never talk to a Microsoft service or sign in.'
Assert-That (([regex]::Matches($alertText, '\[IO\.File\]::WriteAllText')).Count -eq 2) 'The alert script should write only alert.json and alert.md.'
$registerText = [IO.File]::ReadAllText($registerScript)
Assert-That ($registerText -notmatch '(?i)\bRemove-Item\b|<Password>') 'The registration script must never delete a folder and never write a password into a task.'
Assert-That ($registerText -match 'Register-ScheduledTask -TaskName \$plan\.TaskName -TaskPath \$plan\.TaskPath -Xml \$plan\.Xml' -and $registerText -match 'Unregister-ScheduledTask') 'The registration script should use Register-ScheduledTask -Xml and Unregister-ScheduledTask.'
if (Get-Module -ListAvailable -Name PSScriptAnalyzer) {
    Import-Module PSScriptAnalyzer
    foreach ($companion in @($alertScript, $registerScript)) {
        $lint = @(Invoke-ScriptAnalyzer -Path $companion -Severity Error, Warning)
        Assert-That ($lint.Count -eq 0) "$(Split-Path -Leaf $companion) has $($lint.Count) lint findings: $(($lint | ForEach-Object { "$($_.RuleName) line $($_.Line)" }) -join '; ')"
    }
}
else { $skipped.Add('PSScriptAnalyzer is not installed, so the companions were not linted (Install-Module PSScriptAnalyzer -Scope CurrentUser).') }

# ======================================================================== 9. the documentation says what the companions do, and its links work
function Get-HeadingSlug {
    param([string]$Heading)
    $s = $Heading.Trim().ToLowerInvariant().Replace('`', '')
    $s = [regex]::Replace($s, '[^\p{L}\p{N}\s_-]', '')
    return ($s -replace '\s', '-')
}
function Get-MarkdownAnchor {
    param([string]$Text)
    $seen = @{}
    $inFence = $false
    foreach ($line in ($Text -split "`r?`n")) {
        if ($line -match '^\s*```') { $inFence = -not $inFence; continue }
        if ($inFence -or $line -notmatch '^#{1,6}\s+(.+?)\s*#*\s*$') { continue }
        $slug = Get-HeadingSlug $Matches[1]
        if ($seen.ContainsKey($slug)) { $seen[$slug]++; $slug = "$slug-$($seen[$slug] - 1)" } else { $seen[$slug] = 1 }
        $slug
    }
}
# Every link of a document that points at a file of this repository or at a heading must work. -Only limits the check to the links that match (the other documents have many links of their own).
function Get-BrokenLink {
    param([string]$Relative, [string]$Only = '.')
    $file = Join-Path $RepoPath $Relative
    $text = [IO.File]::ReadAllText($file)
    $folder = Split-Path -Parent $file
    $anchors = @{}
    foreach ($m in [regex]::Matches($text, '\]\(([^)\s]+)\)')) {
        $target = $m.Groups[1].Value
        if ($target -match '^(https?:|mailto:)' -or $target -notmatch $Only) { continue }
        $path, $anchor = $target.Split('#', 2)
        $targetFile = if ($path) { [IO.Path]::GetFullPath((Join-Path $folder $path)) } else { $file }
        if (-not (Test-Path -LiteralPath $targetFile)) { "$Relative links to $target, which does not exist"; continue }
        if ($anchor -and $targetFile -like '*.md') {
            if (-not $anchors.ContainsKey($targetFile)) { $anchors[$targetFile] = @(Get-MarkdownAnchor ([IO.File]::ReadAllText($targetFile))) }
            if ($anchors[$targetFile] -notcontains $anchor) { "$Relative links to $target, but that file has no such heading" }
        }
    }
}
$schedulingDoc = Join-Path $RepoPath 'docs\scheduling.md'
Assert-That (Test-Path -LiteralPath $schedulingDoc) 'docs\scheduling.md should exist.'
$doc = if (Test-Path -LiteralPath $schedulingDoc) { [IO.File]::ReadAllText($schedulingDoc) } else { '' }
$bt = [char]96
foreach ($m in [regex]::Matches($doc, '-AuthMethod\s+([A-Za-z]+)')) { Assert-That ($reviewParams['AuthMethod'].Set -contains $m.Groups[1].Value) "docs\scheduling.md names -AuthMethod $($m.Groups[1].Value), which Invoke-PPCSReview.ps1 does not accept." }
Assert-That ($doc.Contains('(service-principal.md)') -and (Test-Path -LiteralPath (Join-Path $RepoPath 'docs\service-principal.md'))) 'docs\scheduling.md should link to docs\service-principal.md, and that guide should exist (the link check below enforces it).'
foreach ($companion in @($alertScript, $registerScript)) {
    foreach ($declared in @((Get-Command $companion).Parameters.Keys | Where-Object { $_ -notin $commonParameter })) {
        Assert-That ($doc -match "(?m)^\| $bt-$declared$bt \|") "docs\scheduling.md should have a row for -$declared of $(Split-Path -Leaf $companion) in its parameter reference."
    }
}
Assert-That ($doc -match "(?m)^\| $bt-WhatIf$bt \|") 'docs\scheduling.md should explain -WhatIf.'
foreach ($code in '0', '10', '1', '2', '3') { Assert-That ($doc -match "(?m)^\| $bt$code$bt \|") "docs\scheduling.md should explain exit code $code." }
foreach ($rule in 'Outcome', 'Gate', 'NewFindings', 'ScoreDrop', 'Age') { Assert-That ($doc -match "(?m)^\| $bt$rule$bt \|") "docs\scheduling.md should explain the $rule rule." }
foreach ($phrase in 'PPCS_ALERT_WEBHOOK', 'PPCS_CLIENT_SECRET', 'PPCS_CERTIFICATE_PASSWORD', 'Workflows', 'Office 365 connector', 'retired in May 2026', 'alert.md', 'alert.json', 'service-principal.md', 'goverview-review.github-actions.yml.template', 'goverview-review.azure-pipelines.yml.template', 'Last Run Result', 'S4U', 'watchdog', 'LoadCredential', 'OnCalendar', 'access-controlled', 'dry run', 'Retry-After', 'mail task') {
    Assert-That ($doc.Contains($phrase)) "docs\scheduling.md should mention '$phrase'."
}
Assert-That ($doc -notmatch '(?i)\b(?:colour|behaviour|organisation|organise|authorise|licence|centre|recognise|favour|catalogue|programme|whilst)\b' -and $doc -notmatch '(?i)\b(?:in|with|plus) this (?:pull request|PR)\b') 'docs\scheduling.md should be in US English and should not describe itself as part of a pull request.'
Assert-That ($doc -notmatch '[^\x09\x0A\x0D\x20-\x7E]') 'docs\scheduling.md should use plain ASCII characters.'
$broken = @(Get-BrokenLink 'docs\scheduling.md')
$broken += @(foreach ($relative in 'docs\troubleshooting.md', 'docs\after-the-run.md', 'README.md') { Get-BrokenLink $relative -Only 'scheduling\.md|^#running-on-a-schedule' })
Assert-That ($broken.Count -eq 0) "Links that do not work: $($broken -join '; ')"
$readme = [IO.File]::ReadAllText((Join-Path $RepoPath 'README.md'))
Assert-That ($readme.Contains('(docs/scheduling.md)') -and $readme -match '(?m)^### Running on a schedule\s*$' -and $readme.Contains('(#running-on-a-schedule)')) 'The README should have the section "Running on a schedule", link to docs/scheduling.md and link to the section from "Running in a pipeline".'
foreach ($path in 'companions/Send-PPCSAlert.ps1', 'companions/Register-PPCSSchedule.ps1', 'companions/templates/', 'docs/scheduling.md') { Assert-That ($readme.Contains($path)) "The README (Repository contents) should name $path." }
Assert-That ([IO.File]::ReadAllText((Join-Path $RepoPath 'CONTRIBUTING.md')).Contains('.\tools\Test-ScheduledRuns.ps1')) 'CONTRIBUTING.md should list tools\Test-ScheduledRuns.ps1 with its command.'
$workflowText = [IO.File]::ReadAllText((Join-Path $RepoPath '.github\workflows\validate.yml'))
Assert-That ($workflowText -match '(?s)- name: [^\r\n]+\r?\n\s+shell: pwsh\r?\n(?:\s+timeout-minutes: \d+\r?\n)?\s+run: \.\\tools\\Test-ScheduledRuns\.ps1') 'validate.yml should run tools\Test-ScheduledRuns.ps1 in a step with shell: pwsh.'
$changelog = [IO.File]::ReadAllText((Join-Path $RepoPath 'CHANGELOG.md'))
$unreleased = $changelog.Substring($changelog.IndexOf('## 2.3.0'))
$unreleased = $unreleased.Substring(0, $unreleased.IndexOf('## 2.2.0'))
foreach ($name in 'Send-PPCSAlert.ps1', 'Register-PPCSSchedule.ps1', 'Test-ScheduledRuns.ps1', 'docs/scheduling.md') { Assert-That ($unreleased.Contains($name)) "The CHANGELOG (2.3.0) should mention $name." }
Assert-That ([IO.File]::ReadAllText((Join-Path $RepoPath 'docs\after-the-run.md')).Contains('(scheduling.md)') -and [IO.File]::ReadAllText((Join-Path $RepoPath 'docs\troubleshooting.md')).Contains('(scheduling.md#')) 'docs\after-the-run.md (step 7) and docs\troubleshooting.md should link to docs\scheduling.md.'
}
finally {
    $env:PPCS_ALERT_WEBHOOK = $savedWebhook
    if (-not $WorkPath) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}

foreach ($s in $skipped) { Write-Output "SKIP: $s" }
if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks scheduled run checks failed."
}
# The alert script runs in this session and leaves its exit code in $LASTEXITCODE. A CI step runs this file inside a wrapper that exits with that variable when it is set, which would fail a passing test.
$global:LASTEXITCODE = 0
Write-Output "PASS: $checks scheduled run checks (alert decision, alert files, webhook delivery, task registration, templates, companions and docs)."
