<#
.SYNOPSIS
    Decides whether a finished GOVerview run needs an alert, writes alert.json and alert.md, and can post a short message to a Teams, Slack or generic webhook.
.DESCRIPTION
    This is a companion of Invoke-PPCSReview.ps1, not part of the review. It only reads a run folder, writes alert.json and alert.md, and (with -Send) posts one short message.
    It never signs in, never calls a Microsoft service and never changes anything in a tenant.

    It reads one run folder written by the review (run-summary.json, findings.json, drift-changes.csv and drift-history.csv) and the previous run of the same tenant, which it finds
    next to it the way the drift feature does (a folder with a run-summary.json for the same tenant, not made with -Redact, dated before this run). Up to five rules decide:

      Outcome      The run outcome is not OK (INCOMPLETE, FAILED or NOT RELIABLE). -OutcomeLevel Unreliable ignores INCOMPLETE.
      Gate         The -FailOn gate of the review failed. Needs -FailOn in the review command.
      NewFindings  New findings at the severities of -NewFindingSeverity (default Critical and High), or findings that got worse, since the previous run.
      ScoreDrop    The maturity score dropped by at least -ScoreDropPoints points since the previous run.
      Age          The newest run is older than -MaxRunAgeDays days. This is the watchdog for "the schedule stopped": run it on its own schedule with -Rule Age.

    The alert is raised when any selected rule fires. A rule that cannot be evaluated (no earlier run, a review started without -FailOn, an older script version) is listed as
    not evaluated and never counts as a pass.

    Output. alert.json and alert.md are always written to -OutputPath (default: the run folder), also when nothing needs an alert. alert.md is plain text with counts, finding
    IDs and finding titles only, so a pipeline can use its own mail task for it. Neither file holds an object name, an account name, a tenant ID, a path or the webhook address,
    and the customer name only with -IncludeCustomerName.

    Exit codes: 0 = nothing to alert, 10 = alert raised, 1 = error (a bad input, an unreadable run folder or a delivery that failed). They follow the decision also in a dry run.

    Delivery is a dry run unless you pass -Send: the decision and the payload are printed and nothing is posted. The webhook address is a secret. It is read only from the
    environment variable PPCS_ALERT_WEBHOOK (never from a parameter), must be https, is never printed (only its host), and a redirect is never followed. A throttled (429) or
    failed (5xx) answer is retried at most twice, waiting for the time of its Retry-After header (at most 120 seconds). Microsoft Teams needs a workflow with the trigger
    "When a Teams webhook request is received" (Workflows app templates "Send webhook alerts to a channel" or "Send webhook alerts to a chat", set to accept anyone with the link)
    and gets an Adaptive Card; the retired Office 365 connector webhooks are not supported. Slack gets an incoming webhook message. Generic gets the minimal JSON object.
    The payload holds the verdict, the outcome, the score and its change, the counts of urgent and high-risk fixes and of new findings, why the alert was raised, and up to
    five finding IDs with their titles. A link to the report is added only with -ReportUrl.

    Email is not built in: use the exit code and alert.md with the mail task of your pipeline or scheduler.
.PARAMETER RunPath
    A run folder (PPCS-Review-<timestamp>), or the folder that holds the runs of one tenant (the newest run in it is used, and a folder with no run at all is itself an alert for the
    Age rule). With -Rule Age and a tenant folder this is the watchdog.
.PARAMETER OutputPath
    Folder for alert.json and alert.md. Default: the run folder.
.PARAMETER HistoryPath
    The folder to look in for the previous run. Default: the folder that contains the run folder.
.PARAMETER PreviousRunPath
    The previous run folder, instead of looking for it. It must belong to the same tenant.
.PARAMETER Rule
    The rules to apply: Outcome, Gate, NewFindings, ScoreDrop, Age. Default: all five.
.PARAMETER OutcomeLevel
    NotOk (default) fires the Outcome rule for INCOMPLETE, FAILED and NOT RELIABLE. Unreliable fires it only for FAILED and NOT RELIABLE, for a tenant whose access you cannot widen.
.PARAMETER NewFindingSeverity
    The severities that count as new findings. Default: Critical and High.
.PARAMETER ScoreDropPoints
    Fire the ScoreDrop rule when the maturity score fell by at least this many points. Default 5.
.PARAMETER MaxRunAgeDays
    Fire the Age rule when the newest run is older than this many days. Default 35, which suits a monthly schedule (use about 10 for a weekly one). Can be fractional.
.PARAMETER AsOf
    The time the age is measured at (UTC unless it has an offset). Default: now.
.PARAMETER Target
    The shape of the payload: Generic (default, a JSON object), Teams (an Adaptive Card for a Workflows webhook) or Slack (an incoming webhook message).
.PARAMETER Send
    Post the alert to the webhook in the environment variable PPCS_ALERT_WEBHOOK. Without it nothing is posted.
.PARAMETER ReportUrl
    An https address to add to the message as a link to the report. Leave it out for no link. Do not put a token or a signed address in it.
.PARAMETER IncludeCustomerName
    Add the customer name of the run to the files and the message. By default no tenant name is included.
.PARAMETER TimeoutSec
    Seconds to wait for the webhook to answer. Default 30. A timeout is not retried.
.EXAMPLE
    .\companions\Send-PPCSAlert.ps1 -RunPath D:\Reviews\contoso\PPCS-Review-20261214-100000
    Dry run: prints the decision and the payload, writes alert.json and alert.md, posts nothing. The exit code is 0 or 10.
.EXAMPLE
    $env:PPCS_ALERT_WEBHOOK = Read-Host 'Webhook address'
    .\companions\Send-PPCSAlert.ps1 -RunPath D:\Reviews\contoso -Target Teams -Send -ScoreDropPoints 3
    Uses the newest run of the tenant folder and posts an Adaptive Card when a rule fires.
.EXAMPLE
    .\companions\Send-PPCSAlert.ps1 -RunPath D:\Reviews\contoso -Rule Age -MaxRunAgeDays 10 -Target Slack -Send
    The watchdog for a weekly schedule: alerts only when the newest run is more than 10 days old.
#>
#requires -Version 7.0
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$RunPath,
    [string]$OutputPath,
    [string]$HistoryPath,
    [string]$PreviousRunPath,
    [ValidateSet('Outcome', 'Gate', 'NewFindings', 'ScoreDrop', 'Age')]
    [string[]]$Rule = @('Outcome', 'Gate', 'NewFindings', 'ScoreDrop', 'Age'),
    [ValidateSet('NotOk', 'Unreliable')]
    [string]$OutcomeLevel = 'NotOk',
    [ValidateSet('Critical', 'High', 'Medium', 'Low')]
    [string[]]$NewFindingSeverity = @('Critical', 'High'),
    [ValidateRange(1, 100)]
    [int]$ScoreDropPoints = 5,
    [ValidateRange(0.01, 3650)]
    [double]$MaxRunAgeDays = 35,
    [datetime]$AsOf,
    [ValidateSet('Generic', 'Teams', 'Slack')]
    [string]$Target = 'Generic',
    [switch]$Send,
    [string]$ReportUrl,
    [switch]$IncludeCustomerName,
    [ValidateRange(5, 300)]
    [int]$TimeoutSec = 30
)

$ErrorActionPreference = 'Stop'
$AlertSchemaVersion = 1
$WebhookVariable = 'PPCS_ALERT_WEBHOOK'
$MaxFileBytes = 64MB
$MaxRetry = 2
$MaxRetryWaitSec = 120
$RuleOrder = @('Outcome', 'Gate', 'NewFindings', 'ScoreDrop', 'Age')
$SeverityRank = @{ Critical = 0; High = 1; Medium = 2; Low = 3 }
$Invariant = [Globalization.CultureInfo]::InvariantCulture

# ---------------------------------------------------------------- small helpers
function Write-AlertLine {
    param([string]$Text = '')
    Write-Information -MessageData $Text -InformationAction Continue
}

# An error with two parts, what is wrong and what to do, like the review script prints.
function ConvertTo-AlertError {
    param([string]$What, [string]$Try)
    $e = [System.InvalidOperationException]::new($What)
    $e.Data['Try'] = $Try
    return $e
}

# Removes the webhook address (and any other address) from a text before it is printed.
function Protect-AlertText {
    param([string]$Text, [string]$Secret)
    $t = [string]$Text
    if ($Secret -and $Secret.Length -ge 8) { $t = $t.Replace($Secret, '<webhook>') }
    return [regex]::Replace($t, '(?i)\b[a-z][a-z0-9+.\-]*://\S+', '<address>')
}

function Get-AlertProp {
    param($Object, [string]$Path, $Default = $null)
    $cur = $Object
    foreach ($name in $Path.Split('.')) {
        if ($null -eq $cur) { return $Default }
        $p = $cur.PSObject.Properties[$name]
        if ($null -eq $p) { return $Default }
        $cur = $p.Value
    }
    if ($null -eq $cur) { return $Default }
    return $cur
}

function Format-AlertCount {
    param([int]$Count, [string]$One, [string]$Many)
    if ($Count -eq 1) { return "1 $One" }
    return "$Count $Many"
}

function Format-AlertSigned {
    param([double]$Value)
    $text = [math]::Round($Value, 1).ToString('0.#', $Invariant)
    if ($Value -gt 0) { return "+$text" }
    return $text
}

# A score that is a whole number is written as one (62, not 62.0) in the JSON file and the message.
function ConvertTo-AlertNumber {
    param([double]$Value)
    $r = [math]::Round($Value, 1)
    if ($r -eq [math]::Floor($r)) { return [int]$r }
    return $r
}

function Format-AlertDate {
    param([datetime]$Date, [switch]$Time)
    if ($Time) { return $Date.ToUniversalTime().ToString('yyyy-MM-dd HH:mm', $Invariant) + ' UTC' }
    return $Date.ToUniversalTime().ToString('yyyy-MM-dd', $Invariant)
}

# Text from a run folder can hold anything a maker typed, so it is cleaned before it goes into a file or a message: control and bidirectional characters, markup characters,
# addresses, account names and IDs are removed, and a long text is cut with three dots.
function Format-AlertText {
    param([string]$Text, [int]$Max = 140)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $t = [regex]::Replace($Text, '[\p{Cc}\p{Cf}\u2028\u2029]', ' ')
    $t = [regex]::Replace($t, '[\[\]*_`~<>|\\]', '')
    $t = $t.Replace('&', ' and ')
    $t = [regex]::Replace($t, '\b[a-z][a-z0-9+.\-]*://\S+', 'a link', 'IgnoreCase')
    $t = [regex]::Replace($t, '[^\s@]+@[^\s@]+\.[A-Za-z]{2,}', 'an account')
    $t = [regex]::Replace($t, '\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b', 'an id')
    $t = [regex]::Replace($t, '\s+', ' ').Trim()
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max - 3).TrimEnd() + '...' }
    return $t
}

# Finding 4.3 names the data policy in its title. The name belongs to the customer, so only the fixed part of the title is kept.
function Get-SafeTitle {
    param([string]$Title)
    $t = [string]$Title
    if ($t -match '^(Default group for new connectors):\s*.+$') { $t = $Matches[1] }
    return (Format-AlertText $t 110)
}

function ConvertTo-AlertDate {
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) {
        if ($Value.Kind -eq 'Unspecified') { return [datetime]::SpecifyKind($Value, [DateTimeKind]::Utc) }
        return $Value.ToUniversalTime()
    }
    $d = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse([string]$Value, $Invariant, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$d)) { return $d.UtcDateTime }
    return $null
}

function ConvertTo-IdVersion {
    param([string]$Id)
    $v = [version]'0.0'
    if (-not [version]::TryParse(($Id + '.0'), [ref]$v)) { return [version]'999.0' }
    return $v
}

# ---------------------------------------------------------------- reading a run folder
# A file in a run folder is read as untrusted input: it has a size limit and a bad file is a reason, never a crash.
function Read-AlertJson {
    param([string]$Path)
    $r = [pscustomobject]@{ Ok = $false; Value = $null; Problem = '' }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { $r.Problem = 'is missing'; return $r }
    if ((Get-Item -LiteralPath $Path).Length -gt $MaxFileBytes) { $r.Problem = 'is larger than 64 MB'; return $r }
    try { $r.Value = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json; $r.Ok = $true }
    catch { $r.Problem = 'is not valid JSON' }
    return $r
}

function Read-AlertCsv {
    param([string]$Path)
    $r = [pscustomobject]@{ Ok = $false; Rows = @(); Problem = '' }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { $r.Problem = 'is missing'; return $r }
    if ((Get-Item -LiteralPath $Path).Length -gt $MaxFileBytes) { $r.Problem = 'is larger than 64 MB'; return $r }
    try { $r.Rows = @(Import-Csv -LiteralPath $Path -Encoding UTF8); $r.Ok = $true }
    catch { $r.Problem = 'could not be read as CSV' }
    return $r
}

# The summary of one run folder, the same candidate the drift feature builds: a folder is a run when its run-summary.json has the scores or the counts of a review.
function Read-RunSummary {
    param([string]$Dir)
    $c = [pscustomobject]@{ Dir = $Dir; Summary = $null; When = $null; Tenant = ''; Redacted = $false; Problem = '' }
    $file = Join-Path $Dir 'run-summary.json'
    $r = Read-AlertJson $file
    if (-not $r.Ok) { $c.Problem = "run-summary.json $($r.Problem)"; return $c }
    $s = $r.Value
    if ($null -eq $s -or ($null -eq (Get-AlertProp $s 'Scores') -and $null -eq (Get-AlertProp $s 'Counts'))) { $c.Problem = 'run-summary.json is not the summary of a review run'; return $c }
    $c.Summary = $s
    $c.When = ConvertTo-AlertDate (Get-AlertProp $s 'GeneratedAt')
    if ($null -eq $c.When) { $c.When = (Get-Item -LiteralPath $file).LastWriteTimeUtc }
    $c.Tenant = [string](Get-AlertProp $s 'Tenant' '')
    $c.Redacted = [bool](Get-AlertProp $s 'Redacted' $false)
    return $c
}

function Get-RunCandidate {
    param([string]$Root)
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        if (Test-Path -LiteralPath (Join-Path $d.FullName 'run-summary.json') -PathType Leaf) { Read-RunSummary $d.FullName }
    }
}

# The run to judge: the folder itself when it is a run, otherwise the newest run inside it. Run is null when the folder holds no run at all.
function Resolve-AlertRun {
    param([string]$Path)
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path).TrimEnd('\', '/')
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { throw (ConvertTo-AlertError "The run folder was not found: $Path" 'Check the path of -RunPath.') }
    $result = [pscustomobject]@{ Folder = $full; Run = $null; MixedTenants = $false }
    if (Test-Path -LiteralPath (Join-Path $full 'run-summary.json') -PathType Leaf) {
        $c = Read-RunSummary $full
        if ($c.Problem) { throw (ConvertTo-AlertError "The run folder cannot be used: $($c.Problem).$(if ($c.Problem -like '*not the summary*') { '' })" 'Give -RunPath a folder that Invoke-PPCSReview.ps1 finished writing.') }
        $result.Run = $c
        return $result
    }
    $found = @(Get-RunCandidate -Root $full | Where-Object { -not $_.Problem })
    if ($found.Count -gt 0) {
        $result.Run = @($found | Sort-Object When -Descending)[0]
        $result.MixedTenants = (@($found | ForEach-Object { $_.Tenant.ToLowerInvariant() } | Sort-Object -Unique).Count -gt 1)
    }
    return $result
}

# The previous run the way the drift feature finds it: a sibling run of the same tenant, not made with -Redact (its pseudonyms change from run to run), dated before this run.
function Find-PreviousRun {
    param($Run, [string]$Root)
    $best = $null
    foreach ($c in @(Get-RunCandidate -Root $Root)) {
        if ($c.Dir.TrimEnd('\', '/') -ieq $Run.Dir.TrimEnd('\', '/')) { continue }
        if ($c.Problem -or $c.Redacted) { continue }
        if (-not $Run.Tenant -or $c.Tenant -ine $Run.Tenant) { continue }
        if ($c.When -ge $Run.When) { continue }
        if ($null -eq $best -or $c.When -gt $best.When) { $best = $c }
    }
    return $best
}

function Read-FindingSet {
    param([string]$Dir)
    $r = Read-AlertJson (Join-Path $Dir 'findings.json')
    if (-not $r.Ok) { return $null }
    return @($r.Value | Where-Object { $null -ne $_ })
}

# ---------------------------------------------------------------- the rules
function Get-RuleResult {
    param([string]$Rule, [string]$Status, [string]$Text = '')
    return [pscustomobject]@{ Rule = $Rule; Status = $Status; Text = $Text }
}

function Test-OutcomeRule {
    param($Summary, [string]$Level)
    $class = Format-AlertText ([string](Get-AlertProp $Summary 'Outcome.Class' '')) 20
    if (-not $class) { return (Get-RuleResult 'Outcome' 'NotEvaluated' 'run-summary.json has no Outcome block (it was written by an older version of the script).') }
    $reasons = @(@(Get-AlertProp $Summary 'Outcome.Reasons' @()) | ForEach-Object { Format-AlertText ([string]$_) 160 } | Where-Object { $_ })
    $fires = if ($Level -eq 'Unreliable') { $class -in @('FAILED', 'NOT RELIABLE') } else { $class -ne 'OK' }
    $detail = if ($reasons.Count -gt 0) { " ($($reasons -join '; '))" } else { '' }
    if ($fires) { return (Get-RuleResult 'Outcome' 'Fired' "The run outcome is $class$detail.") }
    return (Get-RuleResult 'Outcome' 'Passed' "The run outcome is $class.")
}

function Test-GateRule {
    param($Summary)
    $gate = Get-AlertProp $Summary 'Gate'
    if ($null -eq $gate) { return (Get-RuleResult 'Gate' 'NotEvaluated' 'run-summary.json has no Gate block (it was written by an older version of the script).') }
    if (-not [bool](Get-AlertProp $gate 'Enabled' $false)) {
        return (Get-RuleResult 'Gate' 'NotEvaluated' 'The review was started without -FailOn, so there is no gate to read. Add -FailOn High (or another level) to the review command to use this rule.')
    }
    $level = Format-AlertText ([string](Get-AlertProp $gate 'FailOn' '')) 20
    if ([bool](Get-AlertProp $gate 'Passed' $true)) { return (Get-RuleResult 'Gate' 'Passed' "The -FailOn $level gate passed.") }
    $parts = @(foreach ($s in 'Critical', 'High', 'Medium', 'Low') { $n = [int](Get-AlertProp $gate $s 0); if ($n -gt 0) { "$n $s" } })
    $open = [int](Get-AlertProp $gate 'OpenGaps' 0)
    $split = if ($parts.Count -gt 0) { " ($($parts -join ', '))" } else { '' }
    return (Get-RuleResult 'Gate' 'Fired' "The -FailOn $level gate failed: $(Format-AlertCount $open 'open gap' 'open gaps') at that level or higher$split.")
}

# New findings: the findings of the latest comparison in drift-changes.csv that are controls which got worse (a new problem, a risk that is no longer accepted, a control that
# got worse). Without that file the findings of the two runs are compared the same way. Item holds the finding ID, its (cleaned) title, its severity and what changed.
function Get-NewFindingSet {
    param($Run, $Previous, $Finding, [string[]]$Severity)
    $out = [pscustomobject]@{ Evaluated = $false; Source = ''; Since = ''; Item = @(); Reason = '' }
    $csv = Join-Path $Run.Dir 'drift-changes.csv'
    if (Test-Path -LiteralPath $csv -PathType Leaf) {
        $r = Read-AlertCsv $csv
        if ($r.Ok) {
            $rows = @($r.Rows)
            $latest = @($rows | ForEach-Object { [string]$_.Run } | Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1)
            $expected = $Run.When.ToString('yyyy-MM-dd HH:mm', $Invariant)
            if ($rows.Count -eq 0 -or ($latest.Count -gt 0 -and $latest[0].Length -ge 16 -and $latest[0].Substring(0, 16) -eq $expected)) {
                $mine = @($rows | Where-Object { $_.Run -eq $(if ($latest.Count -gt 0) { $latest[0] } else { '' }) -and $_.Type -eq 'Control' -and $_.Direction -eq 'worse' -and $_.Severity -in $Severity })
                $out.Evaluated = $true
                $out.Source = 'drift-changes.csv'
                if ($mine.Count -gt 0) { $out.Since = [string]$mine[0].ComparedWith } elseif ($rows.Count -gt 0) { $out.Since = [string]$rows[0].ComparedWith }
                $out.Item = @($mine | ForEach-Object {
                        $id = [string]$_.CheckId
                        $raw = ([string]$_.Item) -replace ('^' + [regex]::Escape($id) + '\s+'), ''
                        [pscustomobject]@{ Key = "$id|$raw"; Id = $id; Title = (Get-SafeTitle $raw); Severity = [string]$_.Severity; Change = [string]$_.Change }
                    })
                if ($out.Since.Length -ge 10) { $out.Since = $out.Since.Substring(0, 10) }
                return $out
            }
        }
    }
    if ($null -ne $Previous -and $null -ne $Finding -and -not $Run.Redacted) {
        $before = Read-FindingSet $Previous.Dir
        if ($null -ne $before) {
            $was = @{}
            foreach ($f in $before) { $was["$($f.Id)|$($f.Title)"] = [string]$f.Status }
            $open = @('Fail', 'Warning')
            $items = New-Object System.Collections.ArrayList
            foreach ($f in $Finding) {
                if ([string]$f.Status -notin $open -or [string]$f.Severity -notin $Severity) { continue }
                $k = "$($f.Id)|$($f.Title)"
                $change = ''
                if (-not $was.ContainsKey($k) -or $was[$k] -eq 'Unavailable') { $change = 'New problem' }
                elseif ($was[$k] -eq 'Accepted') { $change = 'Acceptance lapsed' }
                elseif ($was[$k] -notin $open -or ($was[$k] -eq 'Warning' -and [string]$f.Status -eq 'Fail')) { $change = 'Got worse' }
                if ($change) { [void]$items.Add([pscustomobject]@{ Key = $k; Id = [string]$f.Id; Title = (Get-SafeTitle ([string]$f.Title)); Severity = [string]$f.Severity; Change = $change }) }
            }
            $out.Evaluated = $true
            $out.Source = 'findings.json of the two runs'
            $out.Since = Format-AlertDate $Previous.When
            $out.Item = $items.ToArray()
            return $out
        }
    }
    $out.Reason = 'There is no drift-changes.csv for this run and no earlier run of this tenant was found next to it, so new findings cannot be told from old ones. Keep the run folders of one tenant side by side (see docs\scheduling.md).'
    return $out
}

# The maturity score now and before: from the previous run, or from the row before this run in drift-history.csv.
function Get-ScoreChange {
    param($Run, $Previous)
    $out = [pscustomobject]@{ Evaluated = $false; Current = $null; Before = $null; Change = $null; Since = ''; Reason = '' }
    $out.Current = Get-AlertProp $Run.Summary 'Scores.Overall'
    if ($null -eq $out.Current) { $out.Reason = 'This run was not rated (too few checks returned a result), so there is no score to compare.'; return $out }
    if ($null -ne $Previous) {
        $out.Before = Get-AlertProp $Previous.Summary 'Scores.Overall'
        $out.Since = Format-AlertDate $Previous.When
    }
    else {
        $r = Read-AlertCsv (Join-Path $Run.Dir 'drift-history.csv')
        if ($r.Ok) {
            $rows = @($r.Rows)
            for ($i = 1; $i -lt $rows.Count; $i++) {
                if ([string]$rows[$i].ThisRun -eq 'Yes') {
                    $v = 0.0
                    if ([double]::TryParse([string]$rows[$i - 1].Maturity, [Globalization.NumberStyles]::Float, $Invariant, [ref]$v)) { $out.Before = $v; $out.Since = ([string]$rows[$i - 1].Run).Split(' ')[0] }
                }
            }
        }
    }
    if ($null -eq $out.Before) {
        $out.Reason = 'There is no earlier rated run of this tenant to compare the score with (no previous run next to this one and no earlier row in drift-history.csv).'
        return $out
    }
    $out.Change = [double]$out.Current - [double]$out.Before
    $out.Evaluated = $true
    return $out
}

function Get-AlertRuleResult {
    param($Run, $NewSet, $Score, $Option, [datetime]$Now)
    $selected = @($Option.Rule)
    $set = @(foreach ($name in $RuleOrder) {
            if ($selected -notcontains $name) { Get-RuleResult $name 'Off' 'Not selected with -Rule.'; continue }
            switch ($name) {
                'Outcome' { if ($null -eq $Run) { Get-RuleResult $name 'NotEvaluated' 'There is no run to read.' } else { Test-OutcomeRule $Run.Summary $Option.OutcomeLevel } }
                'Gate' { if ($null -eq $Run) { Get-RuleResult $name 'NotEvaluated' 'There is no run to read.' } else { Test-GateRule $Run.Summary } }
                'NewFindings' {
                    $sev = (@($Option.NewFindingSeverity) -join ' or ')
                    $since = if ($null -ne $NewSet -and $NewSet.Since) { $NewSet.Since } else { 'the previous run' }
                    if ($null -eq $Run) { Get-RuleResult $name 'NotEvaluated' 'There is no run to read.' }
                    elseif (-not $NewSet.Evaluated) { Get-RuleResult $name 'NotEvaluated' $NewSet.Reason }
                    elseif (@($NewSet.Item).Count -gt 0) {
                        $n = @($NewSet.Item).Count
                        Get-RuleResult $name 'Fired' "$(Format-AlertCount $n "$sev finding is" "$sev findings are") new or got worse since $since."
                    }
                    else { Get-RuleResult $name 'Passed' "No $sev finding is new or got worse since $since." }
                }
                'ScoreDrop' {
                    if ($null -eq $Run) { Get-RuleResult $name 'NotEvaluated' 'There is no run to read.' }
                    elseif (-not $Score.Evaluated) { Get-RuleResult $name 'NotEvaluated' $Score.Reason }
                    elseif ($Score.Change -le (-1 * $Option.ScoreDropPoints)) {
                        Get-RuleResult $name 'Fired' "The maturity score dropped by $(Format-AlertCount ([int][math]::Round(-1 * $Score.Change)) 'point' 'points') since $($Score.Since) (from $($Score.Before) to $($Score.Current))."
                    }
                    else { Get-RuleResult $name 'Passed' "The maturity score is $($Score.Current) ($(Format-AlertSigned $Score.Change) since $($Score.Since)); the rule fires at a drop of $($Option.ScoreDropPoints)." }
                }
                'Age' {
                    if ($null -eq $Run) { Get-RuleResult $name 'Fired' 'No review run was found in the folder: the schedule may never have run, or it may have stopped.' }
                    else {
                        $age = ($Now - $Run.When).TotalDays
                        $ageText = [math]::Round($age, 1).ToString('0.0', $Invariant)
                        $limit = $Option.MaxRunAgeDays.ToString('0.##', $Invariant)
                        if ($age -gt $Option.MaxRunAgeDays) { Get-RuleResult $name 'Fired' "The newest run is $ageText days old (the limit is $limit): the schedule may have stopped." }
                        else { Get-RuleResult $name 'Passed' "The newest run is $ageText days old (the limit is $limit)." }
                    }
                }
            }
        })
    return $set
}

# ---------------------------------------------------------------- what the message says
function Get-VerdictText {
    param($Summary)
    $score = Get-AlertProp $Summary 'Scores.Overall'
    $level = Format-AlertText ([string](Get-AlertProp $Summary 'Risk.Level' '')) 20
    if ($null -eq $score) { return 'Not rated: too few checks returned a result to give a risk level.' }
    if (-not $level -or $level -eq 'Unrated') { return 'No risk level is in run-summary.json (it was written by an older version of the script).' }
    $u = [int](Get-AlertProp $Summary 'Risk.UrgentFixes' 0)
    $h = [int](Get-AlertProp $Summary 'Risk.HighRiskFixes' 0)
    if (($u + $h) -eq 0) { return "$level risk: no urgent or high-risk fix is open." }
    return "$level risk: $(Format-AlertCount $u 'urgent fix' 'urgent fixes') and $(Format-AlertCount $h 'high-risk fix' 'high-risk fixes') are open."
}

# Up to five findings: the new ones first, then the most urgent open gaps (Critical before High, Fail before Warning). Findings that share a root cause count once.
function Get-TopFinding {
    param($Finding, $NewItem, [int]$Count = 5)
    $new = @{}
    $items = @($NewItem | Where-Object { $null -ne $_ })
    foreach ($n in $items) { $new[$n.Key] = $true }
    $list = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($n in @($items | Sort-Object @{ Expression = { $SeverityRank[$_.Severity] } }, @{ Expression = { ConvertTo-IdVersion $_.Id } })) {
        [void]$list.Add([pscustomobject]@{ Id = $n.Id; Title = $n.Title; Severity = $n.Severity; Status = ''; New = $true })
        $seen[$n.Key] = $true
    }
    $open = @($Finding | Where-Object { [string]$_.Status -in @('Fail', 'Warning') -and $SeverityRank.ContainsKey([string]$_.Severity) })
    $ranked = @($open | Sort-Object @{ Expression = { $SeverityRank[[string]$_.Severity] * 2 + $(if ([string]$_.Status -eq 'Fail') { 0 } else { 1 }) } }, @{ Expression = { [int](Get-AlertProp $_ 'Topic' 99) } }, @{ Expression = { ConvertTo-IdVersion ([string]$_.Id) } })
    $rolled = @{}
    foreach ($f in $ranked) {
        $k = "$($f.Id)|$($f.Title)"
        $group = [string](Get-AlertProp $f 'RollupKey' '')
        if ($group) { if ($rolled.ContainsKey($group)) { continue }; $rolled[$group] = $true }
        if ($seen.ContainsKey($k)) {
            $hit = @($list | Where-Object { $_.Id -eq [string]$f.Id -and $_.Title -eq (Get-SafeTitle ([string]$f.Title)) })
            if ($hit.Count -gt 0) { $hit[0].Status = [string]$f.Status }
            continue
        }
        [void]$list.Add([pscustomobject]@{ Id = [string]$f.Id; Title = (Get-SafeTitle ([string]$f.Title)); Severity = [string]$f.Severity; Status = [string]$f.Status; New = $new.ContainsKey($k) })
        $seen[$k] = $true
    }
    return @($list | Select-Object -First $Count)
}

# The decision and everything the files and the message are made of. Nothing here holds an object name, an account, a tenant ID or a path.
function Get-AlertRecord {
    param($Run, $Finding, $NewSet, $Score, $Rules, $Option, [datetime]$Now, [bool]$MixedTenants)
    $fired = @($Rules | Where-Object { $_.Status -eq 'Fired' })
    $alert = ($fired.Count -gt 0)
    $summary = if ($null -ne $Run) { $Run.Summary } else { $null }
    $notes = New-Object System.Collections.ArrayList
    if ($null -ne $Run) {
        if ([bool](Get-AlertProp $summary 'Drift.CoverageChanged' $false)) { [void]$notes.Add('Scan coverage changed between this run and the previous one, so some new findings can come from a change in coverage and not from a change in the tenant.') }
        if ($null -eq $Finding) { [void]$notes.Add('findings.json could not be read, so no finding titles are listed.') }
        if ($MixedTenants) { [void]$notes.Add('The folder holds runs of more than one tenant. Keep one folder for each tenant (<root>\<tenant>\PPCS-Review-<timestamp>); the newest run was used.') }
    }
    $items = @(if ($null -ne $NewSet -and $NewSet.Evaluated) { $NewSet.Item })
    $record = [ordered]@{
        SchemaVersion = $AlertSchemaVersion
        CheckedAt = $Now.ToString('yyyy-MM-ddTHH:mm:ss', $Invariant) + 'Z'
        Alert = $alert
        ExitCode = $(if ($alert) { 10 } else { 0 })
    }
    if ($null -ne $Run) {
        $run = [ordered]@{ GeneratedAt = (($Run.When.ToString('yyyy-MM-ddTHH:mm:ss', $Invariant)) + 'Z'); AgeDays = [math]::Round(($Now - $Run.When).TotalDays, 1); ScriptVersion = (Format-AlertText ([string](Get-AlertProp $summary 'ScriptVersion' '')) 20) }
        if ($Option.IncludeCustomerName -and (Get-AlertProp $summary 'Customer' '')) { $run['Customer'] = Format-AlertText ([string](Get-AlertProp $summary 'Customer' '')) 80 }
        $record['Run'] = $run
        $record['Verdict'] = Get-VerdictText $summary
        $record['Outcome'] = $(if (Get-AlertProp $summary 'Outcome.Class' '') { Format-AlertText ([string](Get-AlertProp $summary 'Outcome.Class' '')) 20 } else { 'Unknown' })
        $record['Score'] = $(if ($null -ne $Score.Current) { ConvertTo-AlertNumber $Score.Current } else { $null })
        $record['PreviousScore'] = $(if ($null -ne $Score.Before) { ConvertTo-AlertNumber $Score.Before } else { $null })
        $record['ScoreChange'] = $(if ($null -ne $Score.Change) { ConvertTo-AlertNumber $Score.Change } else { $null })
        $record['ComparedWith'] = $(if ($Score.Evaluated) { $Score.Since } elseif ($null -ne $NewSet -and $NewSet.Evaluated) { $NewSet.Since } else { '' })
        $record['Counts'] = [ordered]@{
            UrgentFixes = Get-AlertProp $summary 'Risk.UrgentFixes'
            HighRiskFixes = Get-AlertProp $summary 'Risk.HighRiskFixes'
            NewFindings = $(if ($null -ne $NewSet -and $NewSet.Evaluated) { $items.Count } else { $null })
        }
    }
    else {
        $record['Verdict'] = 'No review run was found.'
        $record['Outcome'] = 'No run'
    }
    $record['Rules'] = @($Rules | ForEach-Object { [ordered]@{ Rule = $_.Rule; Status = $_.Status; Text = $_.Text } })
    $record['Reasons'] = @($fired | ForEach-Object { $_.Text })
    $record['TopFindings'] = @(if ($null -ne $Run -and ($null -ne $Finding -or $items.Count -gt 0)) { Get-TopFinding $Finding $items 5 | ForEach-Object { [ordered]@{ Id = $_.Id; Title = $_.Title; Severity = $_.Severity; Status = $_.Status; New = $_.New } } })
    $record['Notes'] = $notes.ToArray()
    if ($Option.ReportUrl) { $record['ReportUrl'] = $Option.ReportUrl }
    $record['Delivery'] = [ordered]@{ Requested = [bool]$Option.Send; Target = $Option.Target; Status = 'NotRequested'; HttpStatus = $null; Attempts = 0; Message = '' }
    return $record
}

function ConvertTo-AlertMarkdown {
    param($Record)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add($(if ($Record.Alert) { 'GOVerview alert: ALERT' } else { 'GOVerview alert check: no alert' }))
    [void]$lines.Add('')
    if ($Record.Contains('Run')) {
        if ($Record.Run.Contains('Customer')) { [void]$lines.Add("Customer: $($Record.Run.Customer)") }
        [void]$lines.Add("Run: generated $(Format-AlertDate (ConvertTo-AlertDate $Record.Run.GeneratedAt) -Time), $($Record.Run.AgeDays.ToString('0.0', $Invariant)) days before this check")
    }
    [void]$lines.Add("Verdict: $($Record.Verdict)")
    [void]$lines.Add("Outcome: $($Record.Outcome)")
    if ($Record.Contains('Score') -and $null -ne $Record.Score) {
        $change = if ($null -ne $Record.ScoreChange) { " ($(Format-AlertSigned $Record.ScoreChange) since $($Record.ComparedWith))" } else { '' }
        [void]$lines.Add("Maturity score: $($Record.Score)$change")
    }
    if ($Record.Contains('Counts')) {
        if ($null -ne $Record.Counts.UrgentFixes) { [void]$lines.Add("Urgent fixes: $($Record.Counts.UrgentFixes)") }
        if ($null -ne $Record.Counts.HighRiskFixes) { [void]$lines.Add("High-risk fixes: $($Record.Counts.HighRiskFixes)") }
        if ($null -ne $Record.Counts.NewFindings) { [void]$lines.Add("New findings (new or got worse since the previous run): $($Record.Counts.NewFindings)") }
    }
    if (@($Record.Reasons).Count -gt 0) {
        [void]$lines.Add('')
        [void]$lines.Add('Why this alert')
        foreach ($r in @($Record.Reasons)) { [void]$lines.Add("- $r") }
    }
    $skipped = @($Record.Rules | Where-Object { $_.Status -eq 'NotEvaluated' })
    if ($skipped.Count -gt 0) {
        [void]$lines.Add('')
        [void]$lines.Add('Not evaluated')
        foreach ($r in $skipped) { [void]$lines.Add("- $($r.Rule): $($r.Text)") }
    }
    if (@($Record.TopFindings).Count -gt 0) {
        [void]$lines.Add('')
        [void]$lines.Add('Top findings')
        foreach ($f in @($Record.TopFindings)) {
            $tags = @($f.Severity) + @($(if ($f.New) { 'new' }))
            [void]$lines.Add("- $($f.Id) $($f.Title) ($($tags -join ', '))")
        }
    }
    if (@($Record.Notes).Count -gt 0) {
        [void]$lines.Add('')
        [void]$lines.Add('Notes')
        foreach ($n in @($Record.Notes)) { [void]$lines.Add("- $n") }
    }
    if ($Record.Contains('ReportUrl')) { [void]$lines.Add(''); [void]$lines.Add("Report: $($Record.ReportUrl)") }
    return (($lines -join "`n") + "`n")
}

# ---------------------------------------------------------------- payloads
# The smallest message: what a person needs to decide whether to look. The same object is the generic payload.
function Get-AlertMessage {
    param($Record)
    $m = [ordered]@{ Source = 'GOVerview'; Alert = $Record.Alert; Verdict = $Record.Verdict; Outcome = $Record.Outcome }
    if ($Record.Contains('Run') -and $Record.Run.Contains('Customer')) { $m['Customer'] = $Record.Run.Customer }
    if ($Record.Contains('Score') -and $null -ne $Record.Score) { $m['Score'] = $Record.Score; $m['ScoreChange'] = $Record.ScoreChange }
    if ($Record.Contains('Counts')) { $m['Counts'] = $Record.Counts }
    $m['Reasons'] = @($Record.Reasons)
    $m['TopFindings'] = @($Record.TopFindings | ForEach-Object { [ordered]@{ Id = $_.Id; Title = $_.Title; Severity = $_.Severity; New = $_.New } })
    if ($Record.Contains('ReportUrl')) { $m['ReportUrl'] = $Record.ReportUrl }
    return $m
}

function Get-FactList {
    param($Record)
    $facts = New-Object System.Collections.ArrayList
    [void]$facts.Add(@('Outcome', [string]$Record.Outcome))
    if ($Record.Contains('Score') -and $null -ne $Record.Score) {
        $v = [string]$Record.Score
        if ($null -ne $Record.ScoreChange) { $v += " ($(Format-AlertSigned $Record.ScoreChange))" }
        [void]$facts.Add(@('Maturity score', $v))
    }
    if ($Record.Contains('Counts')) {
        if ($null -ne $Record.Counts.UrgentFixes) { [void]$facts.Add(@('Urgent fixes', [string]$Record.Counts.UrgentFixes)) }
        if ($null -ne $Record.Counts.HighRiskFixes) { [void]$facts.Add(@('High-risk fixes', [string]$Record.Counts.HighRiskFixes)) }
        if ($null -ne $Record.Counts.NewFindings) { [void]$facts.Add(@('New findings', [string]$Record.Counts.NewFindings)) }
    }
    return $facts.ToArray()
}

# A Teams Workflows webhook ("When a Teams webhook request is received") takes a message with an Adaptive Card attachment. Version 1.2 is the one Microsoft Learn shows.
function ConvertTo-TeamsPayload {
    param($Record)
    $body = New-Object System.Collections.ArrayList
    [void]$body.Add([ordered]@{ type = 'TextBlock'; text = 'GOVerview alert'; weight = 'Bolder'; size = 'Medium'; color = 'Attention'; wrap = $true })
    [void]$body.Add([ordered]@{ type = 'TextBlock'; text = [string]$Record.Verdict; wrap = $true })
    if ($Record.Contains('Run') -and $Record.Run.Contains('Customer')) { [void]$body.Add([ordered]@{ type = 'TextBlock'; text = "Customer: $($Record.Run.Customer)"; wrap = $true; isSubtle = $true }) }
    [void]$body.Add([ordered]@{ type = 'FactSet'; facts = @(Get-FactList $Record | ForEach-Object { [ordered]@{ title = $_[0]; value = $_[1] } }) })
    if (@($Record.Reasons).Count -gt 0) {
        [void]$body.Add([ordered]@{ type = 'TextBlock'; text = 'Why this alert'; weight = 'Bolder'; wrap = $true; spacing = 'Medium' })
        foreach ($r in @($Record.Reasons)) { [void]$body.Add([ordered]@{ type = 'TextBlock'; text = "- $r"; wrap = $true; spacing = 'None' }) }
    }
    if (@($Record.TopFindings).Count -gt 0) {
        [void]$body.Add([ordered]@{ type = 'TextBlock'; text = 'Top findings'; weight = 'Bolder'; wrap = $true; spacing = 'Medium' })
        foreach ($f in @($Record.TopFindings)) {
            $tag = if ($f.New) { "$($f.Severity), new" } else { [string]$f.Severity }
            [void]$body.Add([ordered]@{ type = 'TextBlock'; text = "- $($f.Id) $($f.Title) ($tag)"; wrap = $true; spacing = 'None' })
        }
    }
    $card = [ordered]@{ '$schema' = 'http://adaptivecards.io/schemas/adaptive-card.json'; type = 'AdaptiveCard'; version = '1.2'; body = $body.ToArray() }
    if ($Record.Contains('ReportUrl')) { $card['actions'] = @([ordered]@{ type = 'Action.OpenUrl'; title = 'Open the report'; url = [string]$Record.ReportUrl }) }
    return [ordered]@{ type = 'message'; attachments = @([ordered]@{ contentType = 'application/vnd.microsoft.card.adaptive'; contentUrl = $null; content = $card }) }
}

# A Slack incoming webhook takes a JSON object with a text field (Slack mrkdwn). The text was cleaned of markup characters, so only the labels are formatted.
function ConvertTo-SlackPayload {
    param($Record)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add(":rotating_light: *GOVerview alert*: $($Record.Verdict)")
    [void]$lines.Add((@(Get-FactList $Record | ForEach-Object { "*$($_[0]):* $($_[1])" }) -join '  |  '))
    if (@($Record.Reasons).Count -gt 0) {
        [void]$lines.Add('*Why this alert*')
        foreach ($r in @($Record.Reasons)) { [void]$lines.Add("- $r") }
    }
    if (@($Record.TopFindings).Count -gt 0) {
        [void]$lines.Add('*Top findings*')
        foreach ($f in @($Record.TopFindings)) {
            $tag = if ($f.New) { "$($f.Severity), new" } else { [string]$f.Severity }
            [void]$lines.Add("- $($f.Id) $($f.Title) ($tag)")
        }
    }
    if ($Record.Contains('ReportUrl')) { [void]$lines.Add("<$($Record.ReportUrl)|Open the report>") }
    return [ordered]@{ text = ($lines -join "`n") }
}

function Get-AlertPayload {
    param($Record, [string]$Kind)
    switch ($Kind) {
        'Teams' { return (ConvertTo-TeamsPayload $Record) }
        'Slack' { return (ConvertTo-SlackPayload $Record) }
        default { return (Get-AlertMessage $Record) }
    }
}

# ---------------------------------------------------------------- the webhook
# The address is a secret: it is checked here and never written anywhere. A problem is described without the value.
function Test-AlertWebhookUrl {
    param([string]$Text)
    $r = [pscustomobject]@{ Ok = $false; Uri = $null; Host = ''; Problem = '' }
    $t = ([string]$Text).Trim()
    if (-not $t) { $r.Problem = 'is empty'; return $r }
    if ($t.Length -gt 4096) { $r.Problem = 'is longer than 4096 characters'; return $r }
    $u = $null
    if (-not [uri]::TryCreate($t, [UriKind]::Absolute, [ref]$u)) { $r.Problem = 'is not an absolute address'; return $r }
    if ($u.Scheme -ne 'https') { $r.Problem = 'must start with https:// (any other scheme is refused)'; return $r }
    if ($u.UserInfo) { $r.Problem = 'must not hold a user name or a password'; return $r }
    if (-not $u.Host) { $r.Problem = 'has no host name'; return $r }
    $r.Ok = $true
    $r.Uri = $u
    $r.Host = $u.Host
    return $r
}

function Get-AlertFailureText {
    param($ErrorRecord, [int]$Seconds)
    for ($x = $ErrorRecord.Exception; $null -ne $x; $x = $x.InnerException) {
        if ($x -is [System.TimeoutException] -or $x -is [System.Threading.Tasks.TaskCanceledException]) { return "The request timed out after $Seconds seconds." }
        if ($x -is [System.Security.Authentication.AuthenticationException]) { return 'The TLS handshake failed, so the connection could not be secured.' }
        if ($x -is [System.Net.Sockets.SocketException]) { return 'The host could not be reached (the name did not resolve or the connection failed).' }
    }
    return 'The request failed before the service answered.'
}

# One POST. It never throws, never follows a redirect, and leaves no trace of the address: no verbose line (Invoke-WebRequest prints the address with -Verbose), no error record
# (its target holds the request) and no progress bar.
function Invoke-AlertPost {
    param([uri]$Uri, [byte[]]$Body, [int]$Seconds)
    $res = [pscustomobject]@{ Status = 0; RetryAfter = ''; Body = ''; Failure = '' }
    $before = $Error.Count
    $saved = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        $r = Invoke-WebRequest -Uri $Uri -Method Post -Body $Body -ContentType 'application/json; charset=utf-8' -MaximumRedirection 0 -SkipHttpErrorCheck -TimeoutSec $Seconds -ErrorAction SilentlyContinue -Verbose:$false -Debug:$false
        if ($null -ne $r) {
            $res.Status = [int]$r.StatusCode
            $h = $r.Headers['Retry-After']
            if ($null -ne $h) { $res.RetryAfter = [string]@($h)[0] }
            if ($res.Status -ge 400) {
                $text = if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($r.Content) } else { [string]$r.Content }
                $res.Body = $text.Trim()
            }
        }
        else { $res.Failure = 'The request produced no answer.' }
    }
    catch { $res.Failure = Get-AlertFailureText $_ $Seconds }
    finally {
        $ProgressPreference = $saved
        while ($Error.Count -gt $before) { $Error.RemoveAt(0) }
    }
    return $res
}

function Get-RetryWaitSecond {
    param([string]$RetryAfter, [int]$Attempt, [int]$MaxWait)
    $wait = 0
    $n = [int64]0
    if ($RetryAfter -and [int64]::TryParse($RetryAfter.Trim(), [Globalization.NumberStyles]::None, $Invariant, [ref]$n)) { $wait = [int][math]::Min($n, 100000) }
    elseif ($RetryAfter) {
        $d = [DateTimeOffset]::MinValue
        if ([DateTimeOffset]::TryParse($RetryAfter, $Invariant, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$d)) { $wait = [int][math]::Ceiling(($d - [DateTimeOffset]::UtcNow).TotalSeconds) }
    }
    if ($wait -le 0) { $wait = 2 * $Attempt }
    return [int][math]::Min($wait, $MaxWait)
}

function Get-DeliveryMessage {
    param([int]$Status, [string]$Failure, [string]$Body, [string]$Kind, [int]$Attempts)
    $text = switch ($true) {
        ($Status -eq 0) { $Failure; break }
        ($Status -ge 300 -and $Status -lt 400) { "The webhook answered with a redirect (HTTP $Status). Redirects are not followed, so check the address in $WebhookVariable."; break }
        ($Status -eq 400) { 'The service rejected the message (HTTP 400).'; break }
        ($Status -eq 401 -or $Status -eq 403) { "The service refused the message (HTTP $Status). Check that the webhook still accepts this sender."; break }
        ($Status -eq 404 -or $Status -eq 410) { "The webhook address was not found (HTTP $Status): it may have been deleted, disabled or revoked. Create a new webhook."; break }
        ($Status -eq 429) { 'The service is throttling requests (HTTP 429).'; break }
        ($Status -ge 500) { "The service failed (HTTP $Status)."; break }
        default { "The service answered HTTP $Status." }
    }
    if ($Kind -eq 'Slack' -and $Status -ge 400 -and $Body -match '^[a-z_]{3,40}$') { $text += " Slack says: $Body." }
    if ($Attempts -gt 1) { $text += " Tried $Attempts times." }
    return $text
}

function Send-AlertWebhook {
    param([uri]$Uri, [string]$Json, [string]$Kind, [int]$Seconds)
    $bytes = [Text.Encoding]::UTF8.GetBytes($Json)
    $out = [pscustomobject]@{ Ok = $false; Status = 0; Attempts = 0; Message = '' }
    for ($attempt = 1; $attempt -le ($MaxRetry + 1); $attempt++) {
        $out.Attempts = $attempt
        $res = Invoke-AlertPost -Uri $Uri -Body $bytes -Seconds $Seconds
        $out.Status = $res.Status
        if ($res.Status -ge 200 -and $res.Status -lt 300) { $out.Ok = $true; $out.Message = "HTTP $($res.Status)"; return $out }
        $out.Message = Get-DeliveryMessage -Status $res.Status -Failure $res.Failure -Body $res.Body -Kind $Kind -Attempts $attempt
        $retry = ($res.Status -eq 429) -or ($res.Status -ge 500 -and $res.Status -le 599)
        if (-not $retry -or $attempt -gt $MaxRetry) { break }
        Start-Sleep -Seconds (Get-RetryWaitSecond $res.RetryAfter $attempt $MaxRetryWaitSec)
    }
    return $out
}

# ---------------------------------------------------------------- the check
function Invoke-AlertCheck {
    [CmdletBinding(SupportsShouldProcess)]
    param([System.Collections.IDictionary]$Option)

    if (-not $Option.RunPath) { throw (ConvertTo-AlertError 'No run folder was given.' 'Pass -RunPath with a run folder (PPCS-Review-<timestamp>) or the folder that holds the runs of one tenant.') }
    $now = [datetime]::UtcNow
    if ($Option.Contains('AsOf') -and $null -ne $Option.AsOf) { $now = ConvertTo-AlertDate $Option.AsOf }
    if ($Option.ReportUrl) {
        $u = $null
        if (-not [uri]::TryCreate([string]$Option.ReportUrl, [UriKind]::Absolute, [ref]$u) -or $u.Scheme -ne 'https' -or $u.UserInfo) {
            throw (ConvertTo-AlertError '-ReportUrl must be an absolute https address without a user name or password.' 'Give the address of the report, or leave -ReportUrl out for a message with no link.')
        }
    }

    $resolved = Resolve-AlertRun -Path $Option.RunPath
    $run = $resolved.Run
    $outDir = if ($Option.OutputPath) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath([string]$Option.OutputPath) } elseif ($null -ne $run) { $run.Dir } else { $resolved.Folder }

    $previous = $null
    $finding = $null
    $newSet = $null
    $score = $null
    if ($null -ne $run) {
        if ($Option.PreviousRunPath) {
            $p = Read-RunSummary ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath([string]$Option.PreviousRunPath))
            if ($p.Problem) { throw (ConvertTo-AlertError "The previous run cannot be used: $($p.Problem)." 'Check -PreviousRunPath: it must be a finished run folder of the same tenant.') }
            if ($run.Tenant -and $p.Tenant -and $p.Tenant -ine $run.Tenant) { throw (ConvertTo-AlertError 'The previous run belongs to another tenant.' 'Give -PreviousRunPath an earlier run of the same tenant, or leave it out.') }
            $previous = $p
        }
        else {
            $root = if ($Option.HistoryPath) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath([string]$Option.HistoryPath) } else { Split-Path -Parent $run.Dir }
            if ($root -and (Test-Path -LiteralPath $root -PathType Container)) { $previous = Find-PreviousRun $run $root }
            elseif ($Option.HistoryPath) { throw (ConvertTo-AlertError "The history folder was not found: $($Option.HistoryPath)" 'Check the path of -HistoryPath, or leave it out.') }
        }
        $finding = Read-FindingSet $run.Dir
        $newSet = Get-NewFindingSet -Run $run -Previous $previous -Finding $finding -Severity @($Option.NewFindingSeverity)
        $score = Get-ScoreChange -Run $run -Previous $previous
    }
    else {
        $score = [pscustomobject]@{ Evaluated = $false; Current = $null; Before = $null; Change = $null; Since = ''; Reason = '' }
    }

    $rules = Get-AlertRuleResult -Run $run -NewSet $newSet -Score $score -Option $Option -Now $now
    $record = Get-AlertRecord -Run $run -Finding $finding -NewSet $newSet -Score $score -Rules $rules -Option $Option -Now $now -MixedTenants $resolved.MixedTenants
    $exit = [int]$record.ExitCode

    # ---- the delivery, or the dry run
    $hook = Test-AlertWebhookUrl ([Environment]::GetEnvironmentVariable($WebhookVariable))
    $hookSet = [bool][Environment]::GetEnvironmentVariable($WebhookVariable)
    $payload = Get-AlertPayload -Record $record -Kind $Option.Target
    $json = ConvertTo-Json -InputObject $payload -Depth 20
    $delivery = $record['Delivery']
    if (-not $Option.Send) { $delivery.Status = 'NotRequested' }
    elseif (-not $record.Alert) { $delivery.Status = 'NotNeeded'; $delivery.Message = 'No rule fired, so nothing was sent.' }
    elseif (-not $hook.Ok) {
        $why = if ($hookSet) { "$WebhookVariable $($hook.Problem)." } else { "$WebhookVariable is not set." }
        $delivery.Status = 'Failed'
        $delivery.Message = $why
        $exit = 1
    }
    elseif ($PSCmdlet.ShouldProcess($hook.Host, "Post the $($Option.Target) alert")) {
        $sent = Send-AlertWebhook -Uri $hook.Uri -Json (ConvertTo-Json -InputObject $payload -Depth 20 -Compress) -Kind $Option.Target -Seconds $Option.TimeoutSec
        $delivery.Attempts = $sent.Attempts
        $delivery.HttpStatus = $(if ($sent.Status -gt 0) { $sent.Status } else { $null })
        $delivery.Message = $sent.Message
        if ($sent.Ok) { $delivery.Status = 'Sent' } else { $delivery.Status = 'Failed'; $exit = 1 }
    }
    else { $delivery.Status = 'Skipped'; $delivery.Message = '-WhatIf: nothing was posted.' }

    # ---- the files (always, also when nothing needs an alert)
    $written = $false
    if ($PSCmdlet.ShouldProcess($outDir, 'Write alert.json and alert.md')) {
        if (-not (Test-Path -LiteralPath $outDir -PathType Container)) { [void](New-Item -ItemType Directory -Path $outDir -Force) }
        $utf8 = [Text.UTF8Encoding]::new($false)
        [IO.File]::WriteAllText((Join-Path $outDir 'alert.json'), (ConvertTo-Json -InputObject $record -Depth 20) + "`n", $utf8)
        [IO.File]::WriteAllText((Join-Path $outDir 'alert.md'), (ConvertTo-AlertMarkdown $record), $utf8)
        $written = $true
    }

    # ---- what the console shows (counts, IDs and titles only; the webhook address never)
    Write-AlertLine 'GOVerview alert check'
    if ($null -ne $run) { Write-AlertLine "Run: generated $(Format-AlertDate $run.When -Time), $($record.Run.AgeDays.ToString('0.0', $Invariant)) days before this check." }
    else { Write-AlertLine 'Run: none found.' }
    Write-AlertLine "Decision: $(if ($record.Alert) { 'ALERT' } else { 'no alert' }) (exit code $($record.ExitCode))"
    Write-AlertLine "Verdict: $($record.Verdict)"
    Write-AlertLine ''
    foreach ($r in $rules) {
        $label = switch ($r.Status) { 'Fired' { 'FIRED' } 'Passed' { 'ok' } 'NotEvaluated' { 'not evaluated' } default { 'off' } }
        Write-AlertLine ("  {0}  {1}  {2}" -f $r.Rule.PadRight(11), $label.PadRight(13), $r.Text)
    }
    foreach ($n in @($record.Notes)) { Write-AlertLine "  Note: $n" }
    if (@($record.TopFindings).Count -gt 0) {
        Write-AlertLine ''
        Write-AlertLine 'Top findings'
        foreach ($f in @($record.TopFindings)) { Write-AlertLine "  $($f.Id) $($f.Title) ($($f.Severity)$(if ($f.New) { ', new' }))" }
    }
    Write-AlertLine ''
    $hookNote = if ($hook.Ok) { "$WebhookVariable is set (host $($hook.Host))" } elseif ($hookSet) { "$WebhookVariable is set but $($hook.Problem)" } else { "$WebhookVariable is not set" }
    switch ($delivery.Status) {
        'NotRequested' { Write-AlertLine "Delivery: dry run, nothing was sent (add -Send to post it). Target $($Option.Target). $hookNote." }
        'NotNeeded' { Write-AlertLine "Delivery: $($delivery.Message)" }
        'Skipped' { Write-AlertLine "Delivery: $($delivery.Message) Target $($Option.Target). $hookNote." }
        'Sent' { Write-AlertLine "Delivery: sent to $($hook.Host) ($($delivery.Message), $(Format-AlertCount $delivery.Attempts 'attempt' 'attempts'))." }
        default {
            $where = if ($hook.Ok) { " (host $($hook.Host))" } else { '' }
            Write-AlertLine "Delivery: failed$where. $($delivery.Message)"
        }
    }
    if (-not $Option.Send) {
        Write-AlertLine ''
        Write-AlertLine "Payload that -Send would post ($($Option.Target)):"
        Write-AlertLine $json
    }
    Write-AlertLine ''
    if ($written) { Write-AlertLine "Wrote alert.json and alert.md to $outDir" }
    else { Write-AlertLine '-WhatIf: alert.json and alert.md were not written.' }
    return $exit
}

# ---------------------------------------------------------------- run
$Option = [ordered]@{
    RunPath = $RunPath; OutputPath = $OutputPath; HistoryPath = $HistoryPath; PreviousRunPath = $PreviousRunPath
    Rule = @($Rule); OutcomeLevel = $OutcomeLevel; NewFindingSeverity = @($NewFindingSeverity); ScoreDropPoints = $ScoreDropPoints; MaxRunAgeDays = $MaxRunAgeDays
    AsOf = $(if ($PSBoundParameters.ContainsKey('AsOf')) { $AsOf } else { $null })
    Target = $Target; Send = [bool]$Send; ReportUrl = $ReportUrl; IncludeCustomerName = [bool]$IncludeCustomerName; TimeoutSec = $TimeoutSec
}

if (-not $env:PPCS_ALERT_DOTSOURCE) {
    $exitCode = 1
    try { $exitCode = Invoke-AlertCheck -Option $Option }
    catch {
        $secret = [string][Environment]::GetEnvironmentVariable($WebhookVariable)
        [Console]::Error.WriteLine('ERROR: ' + (Protect-AlertText $_.Exception.Message $secret))
        $tryText = [string]$_.Exception.Data['Try']
        if ($tryText) { [Console]::Error.WriteLine('Try: ' + (Protect-AlertText $tryText $secret)) }
        $exitCode = 1
    }
    exit $exitCode
}
