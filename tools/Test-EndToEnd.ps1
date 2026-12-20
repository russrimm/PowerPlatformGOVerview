<#
.SYNOPSIS
    Runs the whole review, end to end, against a deterministic mock tenant, with no sign-in and no network.
.DESCRIPTION
    The other tests load functions and call them one at a time. This one starts the real Invoke-PPCSReview.ps1 in separate PowerShell processes (so the real sign-in,
    Invoke-Review, every step, the writers and the exit code gate run, wired together as they are in a real review) against tools\EndToEndMock.ps1, a small made-up
    tenant ("Fabrikam Test Tenant") whose answers do not depend on the date or on random numbers. It checks that:
      1. a run with -Format All writes every file (report.html, executive-overview.html, report.docx, report.pptx, the CSV and JSON files, the hand-off files and an
         evidence file for every finding that lists evidence), that no step stopped with an error ("Check failed"), and that findings.csv, findings.json,
         run-summary.json and api-log.csv agree with each other (counts, IDs, evidence files, API calls and the expected Advisor answer);
      2. the score and the status counts in report.html, report.docx and report.pptx are the ones in run-summary.json, and the Word and PowerPoint files are well-formed
         Office packages;
      3. -FailOn High ends the process with exit code 2 after every file is written, and the console and run-summary.json say so;
      4. -Redact leaves none of the mock tenant's names, accounts, addresses or IDs in any text file or inside the Word and PowerPoint files, changes no result
         (the same IDs, statuses and severities as the run without it) and exits 0 without -FailOn;
      5. a tenant where every call is refused (HTTP 403) is Not verified, not rated and exits with 3 under -FailOn, with the missing permission named in the coverage
         groups, and writes only the formats it was asked for;
      6. the cost, seat and access context reads (the Microsoft 365 Copilot usage report, last month's credits by funding class and the Power Platform role assignments) raise
         their findings, fill licenses.csv, credit-consumption.csv and privileged-access.csv, leave no name or ID of the mock tenant behind under -Redact, and -SkipSeatActivity
         leaves out the usage report and nothing else.
    It prints how long each run took and exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7; the real script is started in the
    same PowerShell that runs the test.
.PARAMETER KeepPath
    Folder to write the run folders to (and keep) so you can open them. Without it they are written to a temporary folder and deleted.
.EXAMPLE
    .\tools\Test-EndToEnd.ps1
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
    # -NonInteractive makes a prompt fail instead of waiting, and a run that takes longer than the timeout is stopped with everything it started.
    $proc = [System.Diagnostics.Process]::Start($psi)
    $stdout = $proc.StandardOutput.ReadToEndAsync()
    $stderr = $proc.StandardError.ReadToEndAsync()
    $timedOut = -not $proc.WaitForExit($TimeoutSeconds * 1000)
    if ($timedOut) { & taskkill.exe /PID $proc.Id /T /F 2>&1 | Out-Null } else { $proc.WaitForExit() }
    [pscustomobject]@{ Code = $(if ($timedOut) { -1 } else { $proc.ExitCode }); Text = ($stdout.Result + $stderr.Result); TimedOut = $timedOut }
}
# One run of the real script against the mock. The arguments travel in an environment variable, so no quoting is needed on the command line.
$quotedMock = $mock.Replace("'", "''")
$quotedScript = $ScriptPath.Replace("'", "''")
function Invoke-Run {
    param([string]$Name, [hashtable]$Arguments, [string]$Scenario = 'standard')
    $dir = Join-Path $script:root $Name
    $Arguments['OutputPath'] = $dir
    $env:PPCS_E2E_ARGS = ($Arguments | ConvertTo-Json -Compress)
    $env:PPCS_E2E_SCENARIO = $Scenario
    Remove-Item Env:\PPCS_DOTSOURCE -ErrorAction SilentlyContinue
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-ChildCommand ". '$quotedMock'; Invoke-E2ERun -Script '$quotedScript'"
    $timer.Stop()
    Assert-That (-not $r.TimedOut) "The run $Name should finish (it was stopped after the timeout). Console: $($r.Text.Substring(0, [Math]::Min(1500, $r.Text.Length)))"
    Write-Host ('  run {0} ({1}): exit {2} in {3:N0} s' -f $Name, $Scenario, $r.Code, $timer.Elapsed.TotalSeconds)
    [pscustomobject]@{ Name = $Name; Dir = $dir; Code = $r.Code; Text = $r.Text; Seconds = $timer.Elapsed.TotalSeconds }
}

# A JSON array is read as a list of items, which are sent on one by one.
function Read-Json { param([string]$Path) $parsed = [System.IO.File]::ReadAllText($Path) | ConvertFrom-Json; foreach ($item in $parsed) { $item } }
function Get-ZipText {
    param([string]$Path)
    $parts = [ordered]@{}
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($e in $zip.Entries) {
            $reader = New-Object System.IO.StreamReader($e.Open(), [System.Text.Encoding]::UTF8)
            try { $parts[$e.FullName] = $reader.ReadToEnd() } finally { $reader.Dispose() }
        }
    }
    finally { $zip.Dispose() }
    return $parts
}
function Get-OfficeText {
    param($Parts)
    $sb = New-Object System.Text.StringBuilder
    foreach ($kv in $Parts.GetEnumerator()) {
        if ($kv.Key -notmatch '\.(xml|rels)$') { continue }
        [void]$sb.Append([System.Net.WebUtility]::HtmlDecode(([regex]::Replace($kv.Value, '<[^>]*>', ' ')))).Append("`n")
    }
    return $sb.ToString()
}
function Test-XmlWellFormed {
    param([string]$Text)
    $settings = New-Object System.Xml.XmlReaderSettings
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $reader = [System.Xml.XmlReader]::Create((New-Object System.IO.StringReader($Text)), $settings)
    try { while ($reader.Read()) { } return $true } catch { return $false } finally { $reader.Dispose() }
}
function Get-Key { param($Finding) '{0}|{1}|{2}' -f $Finding.Id, $Finding.Status, $Finding.Severity }

# The made-up names, accounts and IDs of the mock: -Redact must leave none of them in any file.
$idJson = (Invoke-ChildCommand ". '$quotedMock'; Get-E2EIdentifierJson").Text
$mockGuids = @([regex]::Matches($idJson, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}') | ForEach-Object { $_.Value } | Select-Object -Unique)
Assert-That ($mockGuids.Count -ge 10) "The mock should list its tenant, environment, user and Dataverse IDs (found $($mockGuids.Count))."
$needles = @('fabrikam', 'avery', 'blake', 'ortiz', 'nguyen', 'casey', 'powerappsportals') + $mockGuids

$root = if ($KeepPath) { $KeepPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-e2e-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force $root | Out-Null
try {
    # ---- 1 to 3. the default run: every format, the exit code gate
    $r1 = Invoke-Run 'run-1' @{ Format = @('All'); TenantId = 'fabrikam.example'; CustomerName = 'Contoso review'; PreparedBy = 'Test'; FailOn = 'High' }
    $d1 = $r1.Dir
    Assert-That ($r1.Code -eq 2) "-FailOn High with open gaps should end the process with exit code 2 (got $($r1.Code)). Console: $($r1.Text.Substring(0, [Math]::Min(1500, $r1.Text.Length)))"
    foreach ($pattern in @('(?m)^\s+\d+ findings? in .+: \d+ fail, \d+ warning, \d+ pass, \d+ info, \d+ not verified', '(?m)^\s+Maturity: ', '(?m)^FILES\s+', 'report\.html - open this first', 'report\.docx, report\.pptx - the Word report and the PowerPoint deck', 'executive-overview\.html - one page for leaders', '(?m)^Gate \(-FailOn High\): FAILED\. \d+ open gap\(s\) at High or higher .* Exit code 2\.', '(?m)^\s+Not verified: \d+ findings? in \d+ groups?', 'Advisor does not list resources for this recommendation')) {
        Assert-That ($r1.Text -match $pattern) "The console of the default run should match '$pattern'."
    }
    Assert-That ($r1.Text -notmatch 'E2E RUN FAILED|Unhandled|At line:|Exception') "The default run should end without an error message ($(([regex]::Match($r1.Text, '(?m)^.*(E2E RUN FAILED|Unhandled|At line:|Exception).*$')).Value))."

    $files = 'report.html', 'executive-overview.html', 'report.docx', 'report.pptx', 'findings.csv', 'findings.json', 'findings-register.csv', 'run-summary.json', 'api-log.csv', 'checklist-coverage.csv', 'agent-risk-register.csv', 'environment-profile.csv', 'owner-outreach.csv', 'workitems-azure-devops.csv', 'workitems-jira.csv'
    foreach ($f in $files) { Assert-That ((Test-Path -LiteralPath (Join-Path $d1 $f)) -and (Get-Item -LiteralPath (Join-Path $d1 $f)).Length -gt 0) "The default run should write $f." }
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $d1 'drift-report.html'))) 'A first run has no earlier run to compare with, so it writes no drift report.'

    $summary = Read-Json (Join-Path $d1 'run-summary.json')
    $findings = @(Read-Json (Join-Path $d1 'findings.json'))
    $csv = @(Import-Csv -LiteralPath (Join-Path $d1 'findings.csv'))
    $apiLog = @(Import-Csv -LiteralPath (Join-Path $d1 'api-log.csv'))
    Assert-That ($findings.Count -gt 100 -and $findings.Count -eq $csv.Count -and $findings.Count -eq [int]$summary.Counts.Total) "findings.json ($($findings.Count)), findings.csv ($($csv.Count)) and run-summary.json ($($summary.Counts.Total)) should hold the same number of findings."
    Assert-That ((($findings | ForEach-Object { $_.Key }) -join ',') -ceq (($csv | ForEach-Object { $_.Key }) -join ',') -and (@($findings.Key | Select-Object -Unique)).Count -eq $findings.Count) 'findings.json and findings.csv should list the same unique finding keys in the same order.'
    Assert-That ((($findings | ForEach-Object { Get-Key $_ }) -join ';') -ceq (($csv | ForEach-Object { Get-Key $_ }) -join ';')) 'findings.json and findings.csv should agree on the ID, status and severity of every finding.'
    $sum = 0
    foreach ($s in 'Fail', 'Warning', 'Pass', 'Info', 'Unavailable', 'Accepted') {
        $n = @($csv | Where-Object { $_.Status -eq $s }).Count
        $sum += $n
        Assert-That ($n -eq [int]$summary.Counts.$s) "run-summary.json counts $($summary.Counts.$s) $s findings but findings.csv has $n."
    }
    Assert-That ($sum -eq $csv.Count) 'Every finding should have one of the six statuses.'
    Assert-That (@($findings | Where-Object { $_.Title -like 'Check failed:*' -or $_.Source -ceq 'script' }).Count -eq 0) "No step of the default run should stop with an error (a Check failed finding means a step threw): $((@($findings | Where-Object { $_.Title -like 'Check failed:*' } | ForEach-Object { $_.Title }) -join '; '))."
    Assert-That ($summary.SchemaVersion -eq 1 -and $summary.Redacted -eq $false -and $summary.Parameters.FailOn -eq 'High' -and (@($summary.Parameters.Format) -join ',') -eq 'Html,Docx,Pptx') 'run-summary.json should record the run (schema, not redacted, -FailOn High, all three formats).'
    Assert-That (@('report.html', 'executive-overview.html', 'report.docx', 'report.pptx' | Where-Object { @($summary.ReportFiles) -contains $_ }).Count -eq 4) "run-summary.json should list the report files that were written (got $(@($summary.ReportFiles) -join ', '))."
    Assert-That ($summary.Gate.Enabled -eq $true -and $summary.Gate.Passed -eq $false -and $summary.Gate.ExitCode -eq 2 -and $summary.Gate.OpenGaps -gt 0 -and ($summary.Gate.Critical + $summary.Gate.High) -eq $summary.Gate.OpenGaps) 'run-summary.json should carry the failed gate with its counts.'
    $withEvidence = @($csv | Where-Object { [int]$_.EvidenceCount -gt 0 })
    $missingFile = @($withEvidence | Where-Object { -not $_.EvidenceFile -or -not (Test-Path -LiteralPath (Join-Path $d1 $_.EvidenceFile)) })
    Assert-That ($withEvidence.Count -gt 10 -and $missingFile.Count -eq 0) "Every finding that lists evidence should have its evidence file ($($missingFile.Count) missing of $($withEvidence.Count))."
    Assert-That (@(Get-ChildItem -LiteralPath (Join-Path $d1 'evidence') -Filter '*.csv').Count -eq @($withEvidence | Select-Object -ExpandProperty EvidenceFile -Unique).Count) 'The evidence folder should hold exactly the files the findings point to.'
    $failedCalls = @($apiLog | Where-Object { $_.Ok -eq 'False' })
    Assert-That ($apiLog.Count -eq [int]$summary.Api.Total) "run-summary.json counts $($summary.Api.Total) API calls but api-log.csv has $($apiLog.Count)."
    Assert-That ([int]$summary.Api.Failed -eq ($failedCalls.Count - [int]$summary.Api.Expected) -and [int]$summary.Api.Ok -eq ($apiLog.Count - [int]$summary.Api.Failed)) 'run-summary.json should count a call as failed only when it was not an expected answer.'
    $expected = @($failedCalls | Where-Object { $_.Status -eq '400' -and $_.Error -match 'does not support resource listing' })
    Assert-That ($expected.Count -eq 1 -and [int]$summary.Api.Expected -eq 1 -and [int]$summary.Api.Failed -eq 0) 'The Advisor answer HTTP 400 "does not support resource listing" should be in api-log.csv as answered and counted as expected, not as a failed call.'
    Assert-That (@($apiLog | Where-Object { $_.Endpoint -match '[?]' -or $_.Name -match 'Bearer|e2e-refresh' -or $_.Error -match 'Bearer|e2e-refresh' }).Count -eq 0) 'api-log.csv should hold no query string and no token.'
    $gapTotal = 0; foreach ($g in @($summary.CoverageGaps)) { $gapTotal += [int]$g.Findings }
    Assert-That ($gapTotal -eq [int]$summary.Counts.Unavailable -and $gapTotal -gt 0) "The coverage groups ($gapTotal) should add up to the Not verified findings ($($summary.Counts.Unavailable))."

    # ---- the cost, seat and access context: the mock has one Copilot SKU (5 seats bought, 3 assigned), the usage report (one person active, one idle for 60 days, one with no activity
    # on record), last month's credits by funding class, and Power Platform role assignments (a user, a group and a service principal at the tenant scope, and four more that are listed and not counted)
    $seatF = @($findings | Where-Object { $_.Id -eq '18.9' -and $_.Title -eq 'Microsoft 365 Copilot seat activity' })
    Assert-That ($seatF.Count -eq 1 -and $seatF[0].Status -eq 'Info' -and $seatF[0].Recommendation -match '^Recommended:' -and $seatF[0].Value -match '^At least 2 of 3 assigned seats' -and [int]$seatF[0].EvidenceCount -eq 2) 'The seat activity finding should say that at least 2 of 3 assigned seats had no activity, as Info with a Recommended action, and list the two people.'
    $fundF = @($findings | Where-Object { $_.Id -eq '15.2' -and $_.Title -like 'Copilot Credits used by funding class*' })
    Assert-That ($fundF.Count -eq 1 -and $fundF[0].Status -eq 'Info' -and $fundF[0].Value -match 'Prepaid credits 41,250\.5' -and [int]$fundF[0].EvidenceCount -eq 3) 'The funding class finding should list last month''s credits for the three classes the mock returns.'
    $rbacF = @($findings | Where-Object { $_.Id -eq '2.1' -and $_.Title -like 'Power Platform role-based access control*' })
    Assert-That ($rbacF.Count -eq 1 -and $rbacF[0].Status -eq 'Info' -and $rbacF[0].Recommendation -match '^Recommended:' -and $rbacF[0].Value -match '^3 principals hold' -and [int]$rbacF[0].EvidenceCount -eq 8) 'The role-based access control finding should count 3 principals at the tenant scope (a group among them: Info with a Recommended action) and list the 8 assignments.'
    $priv = @(Import-Csv -LiteralPath (Join-Path $d1 'privileged-access.csv') | Where-Object { $_.SourceCheck -eq '2.1' -and $_.Role -like 'Power Platform *' })
    Assert-That ($priv.Count -eq 3 -and @($priv | Where-Object { $_.Kind -eq 'Group' }).Count -eq 1 -and @($priv | Where-Object { $_.Kind -eq 'Application' }).Count -eq 1 -and @($priv | Where-Object { $_.Role -eq 'Power Platform Owner' -and $_.Principal -eq 'Avery Nguyen' }).Count -eq 1) 'privileged-access.csv should hold the three tenant-wide Power Platform role holders (a user, a group and an application) and none of the assignments that are not counted.'
    $lic = @(Import-Csv -LiteralPath (Join-Path $d1 'licenses.csv'))
    Assert-That ($lic.Count -eq 1 -and $lic[0].CopilotSeatsIdleAtLeast -eq '2' -and $lic[0].CopilotPeopleActive -eq '1' -and $lic[0].CopilotPeopleNoActivity -eq '2' -and $lic[0].CopilotActivityDays -eq '28') 'licenses.csv should carry the seat activity on the Copilot SKU row.'
    $crd = @(Import-Csv -LiteralPath (Join-Path $d1 'credit-consumption.csv') | Where-Object { $_.Dimension -eq 'Funding class (last month)' })
    Assert-That ($crd.Count -eq 3 -and @($crd | Where-Object { $_.Name -eq 'Overage (unbilled)' -and [double]$_.Credits -eq 310 }).Count -eq 1) 'credit-consumption.csv should hold one row for each funding class of last month.'
    foreach ($call in @(@('usage report', 'GET', 'Graph: Microsoft 365 Copilot usage report*'), @('funding report', 'GET', 'Graph: Copilot credits by funding class*'), @('role assignments', 'GET', 'Power Platform: RBAC role assignments*'))) {
        $made = @($apiLog | Where-Object { $_.Name -like $call[2] })
        Assert-That ($made.Count -eq 1 -and $made[0].Method -eq $call[1] -and $made[0].Ok -eq 'True') "The $($call[0]) should be read once, with a $($call[1]), and answer."
    }
    Assert-That (@($apiLog | Where-Object { $_.Method -ne 'GET' -and $_.Name -notmatch 'Inventory|list tenant settings|getByIds|batch' }).Count -eq 0) 'Only the documented reads that need a POST (the inventory query, tenant settings and the Graph lookups) should not be a GET.'

    # ---- 2. the three report formats say what run-summary.json says
    $html = [System.IO.File]::ReadAllText((Join-Path $d1 'report.html'))
    Assert-That ($html.StartsWith('<!DOCTYPE html>') -and $html -match 'http-equiv="Content-Security-Policy"' -and $html -notmatch '(?i)<script[^>]*\ssrc=' -and ([System.IO.File]::ReadAllText((Join-Path $d1 'executive-overview.html')) -match 'http-equiv="Content-Security-Policy"')) 'The HTML pages should start with a doctype and carry a Content-Security-Policy, and report.html should load no script file.'
    $docx = Get-ZipText (Join-Path $d1 'report.docx')
    $pptx = Get-ZipText (Join-Path $d1 'report.pptx')
    foreach ($pkg in @(@('report.docx', $docx, 'word/document.xml'), @('report.pptx', $pptx, 'ppt/presentation.xml'))) {
        Assert-That (@($pkg[1].Keys)[0] -ceq '[Content_Types].xml' -and $pkg[1].Contains($pkg[2]) -and $pkg[1].Contains('docProps/core.xml')) "$($pkg[0]) should be an Office package that starts with [Content_Types].xml and has its main part."
        $bad = @($pkg[1].GetEnumerator() | Where-Object { $_.Key -match '\.(xml|rels)$' -and -not (Test-XmlWellFormed $_.Value) } | ForEach-Object { $_.Key })
        Assert-That ($bad.Count -eq 0) "Every XML part of $($pkg[0]) should be well-formed (not: $($bad -join ', '))."
    }
    $docxText = Get-OfficeText $docx; $pptxText = Get-OfficeText $pptx
    $score = [string]$summary.Scores.Overall; $band = [string]$summary.Scores.Band
    Assert-That ([regex]::Match($html, "class='vscore b-[a-z-]+'><b>(\d+)<small>%</small></b><span class='bandtxt'>$([regex]::Escape($band))</span>").Groups[1].Value -eq $score) "The Summary of the HTML report should show the score of run-summary.json ($score) and its band ($band)."
    Assert-That ($docxText -match ("$score%\s+Overall maturity: $band")) "The Word report should show $score% and the band $band."
    Assert-That ($pptxText -match ("$score%\s+$band")) "The deck should show $score% and the band $band."
    foreach ($s in @(@('Fail', 'Fail', 'The control is absent', 'The control is absent'), @('Warning', 'Warning', 'The control exists', 'Exists, but'), @('Pass', 'Pass', 'The automated test passed', 'The automated test passed'), @('Info', 'Info', 'Context or inventory', 'Context or inventory'), @('Unavailable', 'Not verified', 'The data could not be read', 'Could not be read'))) {
        $n = [string]$summary.Counts.($s[0])
        Assert-That ([regex]::Match($html, "<li><i class='i-[a-z]+'></i><b>(\d+)</b> $($s[1])</li>").Groups[1].Value -eq $n) "The HTML count of $($s[1]) findings should be $n."
        Assert-That ([regex]::Match($docxText, "$($s[1])\s+(\d+)\s+$($s[2])").Groups[1].Value -eq $n) "The Word report count of $($s[1]) findings should be $n."
        Assert-That ([regex]::Match($pptxText, "$($s[1])\s+(\d+)\s+$($s[3])").Groups[1].Value -eq $n) "The deck count of $($s[1]) findings should be $n."
    }

    # ---- 4. -Redact: nothing of the mock tenant survives, no result changes
    $r2 = Invoke-Run 'run-2-redact' @{ Format = @('All'); TenantId = 'fabrikam.example'; CustomerName = 'Contoso review'; Redact = $true }
    $d2 = $r2.Dir
    Assert-That ($r2.Code -eq 0) "A run without -FailOn should exit with 0 (got $($r2.Code))."
    Assert-That ($r2.Text -match 'Redact mode: names, accounts, IDs and URLs will be replaced' -and $r2.Text -match 'Redaction: passed\.') 'The redacted run should say it is redacting and that its own check of the output passed.'
    foreach ($f in $files) { Assert-That (Test-Path -LiteralPath (Join-Path $d2 $f)) "The redacted run should write $f." }
    $leaks = New-Object System.Collections.Generic.List[string]
    foreach ($f in Get-ChildItem -LiteralPath $d2 -Recurse -File) {
        $texts = @()
        if ($f.Extension -in '.docx', '.pptx') { $z = Get-ZipText $f.FullName; foreach ($kv in $z.GetEnumerator()) { $texts += , @("$($f.Name)!$($kv.Key)", $kv.Value) } }
        else { $texts += , @($f.Name, [System.IO.File]::ReadAllText($f.FullName)) }
        foreach ($t in $texts) { foreach ($n in $needles) { if ($t[1].IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $leaks.Add("$($t[0]) holds '$n'") } } }
    }
    Assert-That ($leaks.Count -eq 0) "The redacted run should leave none of the mock tenant's names, accounts, addresses or IDs in any file ($($leaks.Count): $(@($leaks | Select-Object -First 5) -join '; '))."
    $summary2 = Read-Json (Join-Path $d2 'run-summary.json')
    Assert-That ($summary2.Redacted -eq $true -and $summary2.Parameters.FailOn -eq 'None' -and $summary2.Gate.Enabled -eq $false) 'run-summary.json of the redacted run should say it was redacted and had no gate.'
    $findings2 = @(Read-Json (Join-Path $d2 'findings.json'))
    Assert-That ($findings2.Count -eq $findings.Count -and (($findings | ForEach-Object { Get-Key $_ } | Sort-Object) -join ';') -ceq (($findings2 | ForEach-Object { Get-Key $_ } | Sort-Object) -join ';')) 'Redaction and the second run should change no finding: the same IDs, statuses and severities (the mock is deterministic).'
    Assert-That ([string]$summary2.Scores.Overall -eq $score -and $summary2.Counts.Fail -eq $summary.Counts.Fail -and $summary2.Counts.Unavailable -eq $summary.Counts.Unavailable) 'The score and counts of the redacted run should equal those of the first run.'
    Assert-That (Test-Path -LiteralPath (Join-Path $d2 'drift-report.html')) 'The second run finds the first run next to it, so it should write the drift report.'

    # ---- 5. every call refused: Not verified, not rated, exit code 3, only the formats asked for
    $r3 = Invoke-Run 'run-3-denied' @{ Format = @('Html'); FailOn = 'Low'; SkipDrift = $true } 'denied'
    $d3 = $r3.Dir
    Assert-That ($r3.Code -eq 3) "A tenant that could not be rated should exit with 3 under -FailOn (got $($r3.Code)). Console: $($r3.Text.Substring(0, [Math]::Min(1500, $r3.Text.Length)))"
    Assert-That ($r3.Text -match 'Gate \(-FailOn Low\): could not decide\..*Exit code 3\.' -and $r3.Text -match '(?m)^RESULT\s+FAILED' -and $r3.Text -match 'api-log\.csv in the output folder lists every') 'The console should say the run FAILED because every call was refused, say the gate could not decide and point to api-log.csv (the coverage groups and the missing permission are checked in run-summary.json below).'
    foreach ($f in 'report.html', 'executive-overview.html', 'findings.csv', 'run-summary.json', 'api-log.csv') { Assert-That (Test-Path -LiteralPath (Join-Path $d3 $f)) "The refused run should still write $f." }
    Assert-That (-not (Test-Path -LiteralPath (Join-Path $d3 'report.docx')) -and -not (Test-Path -LiteralPath (Join-Path $d3 'report.pptx'))) '-Format Html should not write the Word report or the deck.'
    $summary3 = Read-Json (Join-Path $d3 'run-summary.json')
    Assert-That ($summary3.Gate.ExitCode -eq 3 -and $summary3.Gate.Passed -eq $false -and $null -eq $summary3.Scores.Overall -and [int]$summary3.Counts.Unavailable -gt 0 -and [int]$summary3.Counts.Fail -eq 0) 'run-summary.json should show an unrated tenant with only Not verified results and a gate that exited with 3.'
    $apiLog3 = @(Import-Csv -LiteralPath (Join-Path $d3 'api-log.csv'))
    Assert-That ($apiLog3.Count -gt 3 -and [int]$summary3.Api.Failed -eq @($apiLog3 | Where-Object { $_.Ok -eq 'False' }).Count -and [int]$summary3.Api.Expected -eq 0 -and @($apiLog3 | Where-Object { $_.Status -eq '403' }).Count -gt 0) 'Every refused call should be a failed call in api-log.csv and in run-summary.json.'
    $permissionGroups = @($summary3.CoverageGaps | Where-Object { $_.Cause -match '403' -and $_.Cause -match 'EnvironmentManagement\.Environments\.Read' })
    Assert-That ($permissionGroups.Count -ge 1) 'A coverage group should name the permission the service said was missing.'

    # ---- 6. -SkipSeatActivity: the usage report is not read, nothing else is left out, and the Spend page and the limitations say so
    $r4 = Invoke-Run 'run-4-skip-seat-activity' @{ Format = @('Html'); SkipSeatActivity = $true; SkipDrift = $true }
    $d4 = $r4.Dir
    Assert-That ($r4.Code -eq 0) "A run with -SkipSeatActivity should exit with 0 (got $($r4.Code))."
    $findings4 = @(Read-Json (Join-Path $d4 'findings.json'))
    $apiLog4 = @(Import-Csv -LiteralPath (Join-Path $d4 'api-log.csv'))
    Assert-That (@($apiLog4 | Where-Object { $_.Name -like 'Graph: Microsoft 365 Copilot usage report*' }).Count -eq 0 -and @($findings4 | Where-Object { $_.Title -eq 'Microsoft 365 Copilot seat activity' }).Count -eq 0) '-SkipSeatActivity should neither read the usage report nor raise the seat activity finding.'
    Assert-That (@($findings4 | Where-Object { $_.Title -like 'Microsoft Copilot licenses*' }).Count -eq 1 -and @($findings4 | Where-Object { $_.Title -like 'Copilot Credits used by funding class*' }).Count -eq 1) '-SkipSeatActivity should leave the other Microsoft 365 Copilot reads alone.'
    $html4 = [System.IO.File]::ReadAllText((Join-Path $d4 'report.html'))
    Assert-That ($html4 -match 'seat activity read was skipped \(-SkipSeatActivity\)' -and $html4 -match 'usage report that says which assigned seats had no activity\) was skipped') 'The Spend and capacity page and the limitations should say that the seat activity was skipped.'
}
finally { if (-not $KeepPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue } }

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks end-to-end checks failed."
}
# The child processes above leave their exit code in $LASTEXITCODE. A CI step runs this file inside a wrapper that exits with that variable when it is set, which would fail a passing test.
$global:LASTEXITCODE = 0
Write-Output "PASS: $checks end-to-end checks."
