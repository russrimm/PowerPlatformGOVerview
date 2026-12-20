#requires -Version 7.0
<#
.SYNOPSIS
    Ranks the newest review of every tenant on one page, and can run the reviews for many tenants first.

.DESCRIPTION
    A companion to Invoke-PPCSReview.ps1 for a consultant or a Center of Excellence that reviews many customers or business units. One review covers one tenant and the drift report compares runs
    of one tenant, so nothing shows which tenants are worst, which got better or worse, which run is stale and which run failed. This script reads the run folders of all of them and writes one portfolio.
    It is not part of the review: the review script never starts it.

    AGGREGATE MODE (the default) needs no network and no sign-in. It reads run-summary.json in every review run folder under -Path (a run folder is a folder that holds run-summary.json: the layout
    <root>\<tenant-slug>\PPCS-Review-<timestamp>, or a flat folder of run folders), groups the runs by the tenant ID they record, takes the newest run of each tenant as its current state and the one
    before it as its previous state, and writes portfolio.html, portfolio.csv and portfolio.json to -OutputPath. It reads nothing else of a run (never findings.json), changes no run folder, reads no
    token and makes no network call. One row per tenant: customer, short tenant ID, run date, age in days (Stale after -StaleAfterDays), script version, outcome (OK, INCOMPLETE, FAILED, NOT RELIABLE),
    maturity score and band, the change in points since the previous run, risk level, urgent and high-risk fix counts, Not verified checks, accepted risks, links to the report files and a score history.
    Rows are ranked worst first: a run that could not be read, a tenant with no run, a failed or not reliable run and a tenant that was not rated come before the rated tenants, which are ordered by risk
    level, urgent fixes and maturity score. A tenant that is not rated, or whose run failed or could not be read, is shown, never hidden.

    RUN MODE (-ConfigPath) first starts Invoke-PPCSReview.ps1 for every tenant of a tenants.json or tenants.csv file, each in its own pwsh -NoProfile -NonInteractive -File process (the PowerShell 7 that runs
    this script, never Windows PowerShell), with the output in <root>\<tenant-slug>\PPCS-Review-<timestamp> so that the drift feature of the review finds the earlier runs of the same tenant. It captures the exit
    code and a log file for every tenant, carries on when one tenant fails, stops a review that runs longer than -TenantTimeoutMinutes, and then aggregates. A review signs in on its own: use a sign-in that
    needs no person (a service principal with a certificate or a secret, or an Az session that is already signed in). The config file never holds a secret: it names sign-in parameters, and a secret comes from
    the environment of this process, which every review inherits. A config that holds a value that looks like a secret is rejected before anything starts.

    SENSITIVE DATA. portfolio.* names customers and tenants, and the run folders it links to hold the full reports. Keep them in an access-controlled place and use -Redact for anything that leaves the
    organization (see docs\publishing.md). The console and the log files of run mode are not redacted: a log holds what the review printed, such as the signed-in account, the tenant and the titles of the
    most urgent findings. Logs stay in the _logs folder of -OutputPath; do not publish it.

.PARAMETER Path
    The folder or folders that hold the review runs. Several folders: an array, or one string separated by semicolons (a pwsh -File call cannot pass an array). In run mode the first folder is the root that
    receives <tenant-slug>\PPCS-Review-<timestamp> for every tenant.

.PARAMETER OutputPath
    The folder for portfolio.html, portfolio.csv and portfolio.json (created when missing). Default: the first -Path. It cannot be a run folder. The files are replaced on every run.

.PARAMETER ConfigPath
    Run mode: a tenants.json or tenants.csv file. JSON is an array of tenant objects, or an object with Tenants (the array) and optional Defaults (ReviewArguments and TimeoutMinutes for every tenant). A tenant has
    TenantId (required), CustomerName, Slug (letters, digits and dashes; default made from the customer name), OutputRoot (the folder that holds this tenant's runs instead of <root>\<slug>),
    ReviewArguments (an array of extra parameters for Invoke-PPCSReview.ps1, for example -AuthMethod Certificate -ClientId <guid> -Profile Quick), TimeoutMinutes and Enabled. In CSV the arguments are one cell,
    separated by spaces (double quotes group a value that holds spaces). See docs\portfolio.md.

.PARAMETER ReviewScriptPath
    The review script to start. Default: ..\Invoke-PPCSReview.ps1 (next to the companions folder). Tests use a stub.

.PARAMETER StaleAfterDays
    A run is Stale when it is older than this many days. Default 35.

.PARAMETER Sort
    The order of the rows in portfolio.html: Worst (the default), Customer, Score (lowest first), Change (the biggest drop first) or Age (the oldest run first). The Rank column is always the worst-first rank.

.PARAMETER TopN
    Show only the first N rows in portfolio.html (after -Sort) and say so on the page. 0, the default, shows every row. portfolio.csv, portfolio.json and the totals always cover every tenant.

.PARAMETER Redact
    Replace customer names and tenant IDs in portfolio.html, portfolio.csv and portfolio.json with consistent pseudonyms (Tenant 01, tenant-01), leave out the outcome reasons, the run folder names and the
    links to the run folders (they would show folder names, and the folders hold the unredacted reports), and name a run folder that could not be read Unreadable run 01. The pseudonyms are numbered in the order
    of the tenant IDs and stay stable when -RedactionMapPath is used.

.PARAMETER RedactionMapPath
    With -Redact: a CSV file (Pseudonym, Original, Kind) that is written, and read the next time so that a tenant keeps its pseudonym when tenants are added. It holds the real names and tenant IDs: keep it
    private. A path inside -OutputPath is refused.

.PARAMETER MaxParallel
    Run mode: how many reviews run at the same time. Default 1. A review already makes thousands of calls (about 530 for 10 environments and 7,000 for 200), so more than 1 multiplies the load on Microsoft
    services and can trigger throttling (HTTP 429); the script warns when you raise it.

.PARAMETER TenantTimeoutMinutes
    Run mode: stop a review that runs longer than this many minutes (the whole process tree is stopped) and carry on with the next tenant. Default 240. A tenant entry can set its own TimeoutMinutes.

.PARAMETER AsOf
    The date and time (UTC) that ages are measured from. Default: now. Use it to reproduce a page.

.PARAMETER PassThru
    Return the rows as objects (one per row of portfolio.csv) in addition to writing the files.

.EXAMPLE
    .\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs

    Reads every run folder under D:\ppcs and writes portfolio.html, portfolio.csv and portfolio.json next to the tenant folders.

.EXAMPLE
    .\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs -OutputPath D:\ppcs-shared -Redact -RedactionMapPath D:\private\portfolio-map.csv

    A copy with pseudonyms for someone outside the organization; the map that undoes them stays in D:\private.

.EXAMPLE
    .\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs -ConfigPath .\tenants.json -WhatIf

    Prints the plan (the command line of every review) and starts nothing. Without -WhatIf it reviews every tenant, then writes the portfolio.

.NOTES
    Exit codes: 0 when the portfolio was written (and, in run mode, every review finished: a review that exits with 0, 2 or 3 finished), 2 when the portfolio was written but a review failed, timed out or could
    not start, 1 for a mistake in an input or an error. Not an official Microsoft product. See docs\portfolio.md and docs\publishing.md.

.LINK
    https://github.com/russrimm/PowerPlatformGOVerview
#>
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low', PositionalBinding = $false)]
param(
    [string[]]$Path,
    [string]$OutputPath,
    [string]$ConfigPath,
    [string]$ReviewScriptPath,
    [ValidateRange(1, 3650)][int]$StaleAfterDays = 35,
    [ValidateSet('Worst', 'Customer', 'Score', 'Change', 'Age')][string]$Sort = 'Worst',
    [ValidateRange(0, 1000000)][int]$TopN = 0,
    [switch]$Redact,
    [string]$RedactionMapPath,
    [ValidateRange(1, 16)][int]$MaxParallel = 1,
    [ValidateRange(0.05, 2880)][double]$TenantTimeoutMinutes = 240,
    [datetime]$AsOf,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
# Status lines go to the information stream, which is shown unless the caller passes -InformationAction SilentlyContinue.
if (-not $PSBoundParameters.ContainsKey('InformationAction')) { $InformationPreference = 'Continue' }

# The parameters are read through script variables, so the functions below do not depend on the order they are called in.
$script:PathParameter = @($Path)
$script:OutputParameter = $OutputPath
$script:ConfigParameter = $ConfigPath
$script:ReviewParameter = $ReviewScriptPath
$script:StaleDays = $StaleAfterDays
$script:SortMode = $Sort
$script:RowLimit = $TopN
$script:RedactOn = [bool]$Redact
$script:MapParameter = $RedactionMapPath
$script:ParallelLimit = $MaxParallel
$script:DefaultTimeoutMinutes = $TenantTimeoutMinutes
$script:ReturnRows = [bool]$PassThru
$script:Now = [datetime]::UtcNow
if ($PSBoundParameters.ContainsKey('AsOf')) {
    $script:Now = if ($AsOf.Kind -eq [System.DateTimeKind]::Unspecified) { [datetime]::SpecifyKind($AsOf, [System.DateTimeKind]::Utc) } else { $AsOf.ToUniversalTime() }
}

# ---------------------------------------------------------------- limits and vocabularies
$script:PortfolioSchema = 1
$script:MaxSummaryBytes = 8MB
$script:MaxAttemptBytes = 64KB
$script:MaxConfigBytes = 1MB
$script:MaxLogBytes = 64MB
$script:HistoryPoints = 12
$script:ScanDepth = 3
$script:FutureToleranceDays = 2
$script:OutcomeWord = @('OK', 'INCOMPLETE', 'FAILED', 'NOT RELIABLE')
$script:BandWord = @('At risk', 'Developing', 'Established', 'Leading', 'Not rated')
$script:RiskWord = @('Critical', 'High', 'Moderate', 'Low', 'Unrated')
$script:ProfileWord = @('Quick', 'Standard', 'Deep')
$script:AttemptWord = @('Finished', 'Failed', 'Timed out', 'Not started')
$script:SummaryName = 'run-summary.json'
$script:AttemptName = 'last-attempt.json'

# ---------------------------------------------------------------- text, HTML and CSV helpers
# Tenant text is attacker controlled: a maker or anyone who can write a run folder can put anything in a name. Control characters, bidirectional controls and lone surrogates are removed from every
# text before it is used, and every text is encoded with Format-Html where HTML is built (never in a script, an href, a src or a class name).
$script:UnsafeChar = [regex]::new('[\u0000-\u001F\u007F-\u009F\u061C\u200B-\u200F\u2028-\u202E\u2060-\u206F\uFEFF\uFFFD]|[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$script:SpaceRun = [regex]::new('\s+', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$script:TenantText = [regex]::new('^[A-Za-z0-9][A-Za-z0-9.-]{0,252}$', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$script:VersionText = [regex]::new('^[0-9A-Za-z][0-9A-Za-z.+-]{0,31}$', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$script:Invariant = [System.Globalization.CultureInfo]::InvariantCulture

function Format-Html { param($s) return [System.Net.WebUtility]::HtmlEncode([string]$s) }

# "1 tenant", "3 tenants": the count with the right form of the word.
function Get-PluralText {
    param([int]$Count, [string]$Singular, [string]$Plural = '')
    $word = if ($Count -eq 1) { $Singular } elseif ($Plural) { $Plural } else { $Singular + 's' }
    return ('{0} {1}' -f $Count.ToString('N0', $script:Invariant), $word)
}

function Write-Status {
    param([string]$Text)
    Write-Information $Text
}

# An error for a person: the message says what is wrong and $Try what to do about it. The end of the script prints both and exits with 1.
function ConvertTo-UserError {
    param([string]$Message, [string]$Try = '')
    $er = [System.Management.Automation.ErrorRecord]::new([System.InvalidOperationException]::new($Message), 'PortfolioUserError', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
    if ($Try) {
        $er.ErrorDetails = [System.Management.Automation.ErrorDetails]::new($Message)
        $er.ErrorDetails.RecommendedAction = $Try
    }
    return $er
}

# A text from a file, cleaned and cut to $Max characters (cut at a whole character, never in the middle of a surrogate pair).
function ConvertTo-CleanText {
    param($Value, [int]$Max = 200)
    if ($null -eq $Value) { return '' }
    $s = $script:UnsafeChar.Replace([string]$Value, ' ')
    $s = $script:SpaceRun.Replace($s, ' ').Trim()
    if ($s.Length -gt $Max) {
        $s = $s.Substring(0, $Max - 3)
        if ($s.Length -gt 0 -and [char]::IsHighSurrogate($s[$s.Length - 1])) { $s = $s.Substring(0, $s.Length - 1) }
        $s = $s.TrimEnd() + '...'
    }
    return $s
}

# CSV cells that start with = + - @ (or a tab or a carriage return) can run as formulas when a spreadsheet opens the file. This is the rule of Export-SafeCsv in the review script: such a text cell
# gets a leading apostrophe, which is part of the cell in the file. Numbers and dates are not changed.
function ConvertTo-SafeCsvCell {
    param($Value)
    if ($Value -is [string] -and $Value.Length -gt 0) {
        $c = $Value[0]
        if ($c -eq '=' -or $c -eq '+' -or $c -eq '-' -or $c -eq '@' -or $c -eq "`t" -or $c -eq "`r") { return "'" + $Value }
    }
    return $Value
}

# A tenant ID is a GUID or a domain, as in the review's -TenantId. A GUID is normalized to lower case with dashes; anything else that does not match is not a tenant ID ('').
function ConvertTo-TenantKey {
    param([string]$Text)
    $t = ([string]$Text).Trim()
    if (-not $script:TenantText.IsMatch($t)) { return '' }
    $g = [guid]::Empty
    if ([guid]::TryParseExact($t, 'D', [ref]$g)) { return $g.ToString('D') }
    return $t.ToLowerInvariant()
}

# The first group of a GUID, as the report's hero shows it; a domain is shown whole.
function Get-ShortTenant {
    param([string]$Key)
    if ($Key -match '^([0-9a-f]{8})-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') { return $Matches[1] }
    return $Key
}

function ConvertTo-UtcDate {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $o = [datetimeoffset]::MinValue
    if (-not [datetimeoffset]::TryParse($Text, $script:Invariant, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$o)) { return $null }
    $d = $o.UtcDateTime
    if ($d.Year -lt 2000 -or $d.Year -gt 2200) { return $null }
    return $d
}

function Format-IsoDate {
    param($When)
    if ($null -eq $When) { return '' }
    return ([datetime]$When).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", $script:Invariant)
}

# ---------------------------------------------------------------- reading run-summary.json (System.Text.Json: fast, bounded depth, no objects built for what is not read)
function Get-JsonChild {
    param($Element, [string]$Name)
    if ($null -eq $Element) { return $null }
    if ($Element.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) { return $null }
    $child = [System.Text.Json.JsonElement]::new()
    if ($Element.TryGetProperty($Name, [ref]$child)) { return $child }
    return $null
}

function Get-JsonPath {
    param($Element, [string[]]$Name)
    $cur = $Element
    foreach ($n in $Name) {
        $cur = Get-JsonChild $cur $n
        if ($null -eq $cur) { return $null }
    }
    return $cur
}

# A string value, cleaned and cut, or $null when the value is missing, not a string or cannot be read as text.
function Get-JsonText {
    param($Element, [int]$Max = 200)
    if ($null -eq $Element -or $Element.ValueKind -ne [System.Text.Json.JsonValueKind]::String) { return $null }
    try { $s = $Element.GetString() } catch { Write-Verbose "A text value could not be read: $($_.Exception.Message)"; return $null }
    return (ConvertTo-CleanText $s $Max)
}

# A number value inside a range, as an integer, or $null (a missing value, a string, a number out of range or one that is not finite).
function Get-JsonInt {
    param($Element, [double]$Min = 0, [double]$Max = 100000000)
    if ($null -eq $Element -or $Element.ValueKind -ne [System.Text.Json.JsonValueKind]::Number) { return $null }
    $d = 0.0
    if (-not $Element.TryGetDouble([ref]$d)) { return $null }
    if ([double]::IsNaN($d) -or [double]::IsInfinity($d) -or $d -lt $Min -or $d -gt $Max) { return $null }
    return [int][math]::Round($d, 0, [System.MidpointRounding]::AwayFromZero)
}

function Get-JsonFlag {
    param($Element)
    if ($null -eq $Element) { return $null }
    if ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::True) { return $true }
    if ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::False) { return $false }
    return $null
}

# A word that must be one of a fixed set (the outcome, the band, the risk level, the profile), compared without regard to case. Anything else is $null: a file cannot put its own text there.
function Get-JsonWord {
    param($Element, [string[]]$Allowed)
    $t = Get-JsonText $Element 40
    if ($null -eq $t) { return $null }
    foreach ($a in $Allowed) { if ([string]::Equals($a, $t, [System.StringComparison]::OrdinalIgnoreCase)) { return $a } }
    return $null
}

function Open-JsonFile {
    # Returns @{ Document; Problem }. The caller disposes the document. A file larger than $MaxBytes, an empty file and a file that is not JSON are a Problem, not an exception.
    param([string]$File, [long]$MaxBytes)
    $result = @{ Document = $null; Problem = '' }
    try {
        $info = [System.IO.FileInfo]::new($File)
        if ($info.Length -gt $MaxBytes) { $result.Problem = "$([System.IO.Path]::GetFileName($File)) is larger than $([int]($MaxBytes / 1MB)) MB"; return $result }
        $bytes = [System.IO.File]::ReadAllBytes($File)
    }
    catch { $result.Problem = "$([System.IO.Path]::GetFileName($File)) could not be opened"; return $result }
    # A file written by Windows PowerShell 5.1 starts with a byte order mark, which the JSON reader does not accept.
    $start = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $start = 3 }
    if ($bytes.Length - $start -le 0) { $result.Problem = "$([System.IO.Path]::GetFileName($File)) is empty"; return $result }
    try {
        $opts = [System.Text.Json.JsonDocumentOptions]::new()
        $opts.MaxDepth = 64
        $opts.AllowTrailingCommas = $true
        $opts.CommentHandling = [System.Text.Json.JsonCommentHandling]::Skip
        $result.Document = [System.Text.Json.JsonDocument]::Parse([System.ReadOnlyMemory[byte]]::new($bytes, $start, $bytes.Length - $start), $opts)
    }
    catch { $result.Problem = "$([System.IO.Path]::GetFileName($File)) is not valid JSON" }
    return $result
}

# One review run: only the fields the portfolio shows are read, and only from run-summary.json. A missing field stays $null (never 0) and an older or partial schema is read as far as it goes.
function Read-RunSummary {
    param([string]$Dir, [string]$Root)
    $trimmed = $Dir.TrimEnd('\', '/')
    $rec = [pscustomobject]@{
        Dir = $trimmed; Leaf = [System.IO.Path]::GetFileName($trimmed); Parent = [System.IO.Path]::GetDirectoryName($trimmed); Root = $Root
        Readable = $false; Problem = ''; When = $null
        TenantKey = ''; Customer = ''; Redacted = $false; SchemaVersion = $null; ScriptVersion = ''; Profile = ''
        Outcome = ''; Reason = ''; Score = $null; Band = ''; Risk = ''; Urgent = $null; High = $null; NotVerifiedCriticalHigh = $null; NotVerified = $null; Accepted = $null
        Notes = [System.Collections.Generic.List[string]]::new()
    }
    $file = Join-Path $trimmed $script:SummaryName
    $open = Open-JsonFile $file $script:MaxSummaryBytes
    if ($open.Problem) { $rec.Problem = $open.Problem; return $rec }
    $doc = $open.Document
    try {
        $top = $doc.RootElement
        if ($top.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) { $rec.Problem = 'run-summary.json is not a JSON object'; return $rec }
        $scores = Get-JsonChild $top 'Scores'
        $counts = Get-JsonChild $top 'Counts'
        # A run summary always carries its scores and counts: anything else with this file name is not a review run.
        if ($null -eq $scores -and $null -eq $counts) { $rec.Problem = 'run-summary.json is not a review run summary (no Scores or Counts)'; return $rec }

        $stamp = Get-JsonText (Get-JsonChild $top 'GeneratedAt') 40
        $when = ConvertTo-UtcDate $stamp
        if ($null -eq $when) {
            try { $when = ([System.IO.FileInfo]::new($file)).LastWriteTimeUtc } catch { Write-Verbose "The file time of $file could not be read: $($_.Exception.Message)" }
            if ($null -ne $when) { $rec.Notes.Add('The run date is the file time, because GeneratedAt is missing or not a date.') }
        }
        if ($null -eq $when) { $rec.Problem = 'run-summary.json has no usable run date'; return $rec }
        if (($when - $script:Now).TotalDays -gt $script:FutureToleranceDays) { $rec.Problem = 'The run date is in the future (a clock that is ahead?)'; return $rec }
        $rec.When = $when

        $tenantText = Get-JsonText (Get-JsonChild $top 'Tenant') 260
        $rec.TenantKey = ConvertTo-TenantKey $tenantText
        $rec.Customer = [string](Get-JsonText (Get-JsonChild $top 'Customer') 120)
        $rec.Redacted = [bool](Get-JsonFlag (Get-JsonChild $top 'Redacted'))
        $rec.SchemaVersion = Get-JsonInt (Get-JsonChild $top 'SchemaVersion') 0 1000
        if ($null -ne $rec.SchemaVersion -and $rec.SchemaVersion -gt 1) { $rec.Notes.Add("The run summary has a newer schema (version $($rec.SchemaVersion)) than this script knows; the fields it knows were read.") }
        $version = Get-JsonText (Get-JsonChild $top 'ScriptVersion') 40
        if ($version -and $script:VersionText.IsMatch($version)) { $rec.ScriptVersion = $version }
        $rec.Profile = [string](Get-JsonWord (Get-JsonPath $top @('Parameters', 'Profile')) $script:ProfileWord)

        $rec.Score = Get-JsonInt (Get-JsonChild $scores 'Overall') 0 100
        $rec.Band = [string](Get-JsonWord (Get-JsonChild $scores 'Band') $script:BandWord)
        $outcome = Get-JsonChild $top 'Outcome'
        $rec.Outcome = [string](Get-JsonWord (Get-JsonChild $outcome 'Class') $script:OutcomeWord)
        $reasons = Get-JsonChild $outcome 'Reasons'
        if ($null -ne $reasons -and $reasons.ValueKind -eq [System.Text.Json.JsonValueKind]::Array -and $reasons.GetArrayLength() -gt 0) { $rec.Reason = [string](Get-JsonText $reasons[0] 140) }

        $risk = Get-JsonChild $top 'Risk'
        $rec.Risk = [string](Get-JsonWord (Get-JsonChild $risk 'Level') $script:RiskWord)
        $rec.Urgent = Get-JsonInt (Get-JsonChild $risk 'UrgentFixes')
        $rec.High = Get-JsonInt (Get-JsonChild $risk 'HighRiskFixes')
        $rec.NotVerifiedCriticalHigh = Get-JsonInt (Get-JsonChild $risk 'NotVerifiedCriticalHigh')
        $rec.NotVerified = Get-JsonInt (Get-JsonChild $counts 'Unavailable')
        $rec.Accepted = Get-JsonInt (Get-JsonChild $counts 'Accepted')
        if ($null -eq $rec.Accepted) { $rec.Accepted = Get-JsonInt (Get-JsonPath $top @('Exceptions', 'AcceptedFindings')) }
        if ($tenantText -and -not $rec.TenantKey) { $rec.Notes.Add('The tenant ID in the run summary is not a GUID or a domain, so the run is grouped by its folder.') }
        $rec.Readable = $true
    }
    catch {
        $rec.Readable = $false
        $rec.Problem = 'run-summary.json could not be read'
        Write-Verbose "Reading $file failed: $($_.Exception.Message)"
    }
    finally { $doc.Dispose() }
    return $rec
}

# ---------------------------------------------------------------- finding the run folders
# A run folder is a folder that holds run-summary.json. The scan goes at most $ScanDepth levels below a root, never into a run folder (its evidence and partial folders hold nothing it needs) and never
# through a link (a junction or a symbolic link), so it cannot be steered out of the root. A folder that cannot be listed is counted and reported, not skipped silently.
function Find-RunFolder {
    param([string[]]$Root)
    $runs = [System.Collections.Generic.List[object]]::new()
    $tenantFolders = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $denied = 0
    foreach ($r in $Root) {
        $full = [System.IO.Path]::GetFullPath($r).TrimEnd('\', '/')
        $stack = [System.Collections.Generic.Stack[object]]::new()
        $stack.Push(@($full, 0))
        while ($stack.Count -gt 0) {
            $item = $stack.Pop()
            $dir = [string]$item[0]
            $depth = [int]$item[1]
            if (-not $seen.Add($dir)) { continue }
            if ([System.IO.File]::Exists((Join-Path $dir $script:SummaryName))) {
                $runs.Add([pscustomobject]@{ Dir = $dir; Root = $full })
                continue
            }
            if ([System.IO.File]::Exists((Join-Path $dir $script:AttemptName))) { $tenantFolders.Add($dir) }
            if ($depth -ge $script:ScanDepth) { continue }
            try {
                foreach ($sub in [System.IO.DirectoryInfo]::new($dir).EnumerateDirectories()) {
                    if (($sub.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    $stack.Push(@($sub.FullName.TrimEnd('\', '/'), ($depth + 1)))
                }
            }
            catch { $denied++; Write-Verbose "A folder could not be listed: $($_.Exception.Message)" }
        }
    }
    return [pscustomobject]@{ Runs = $runs; TenantFolders = $tenantFolders; Denied = $denied }
}

# What run mode wrote about its last attempt for a tenant (last-attempt.json in the tenant folder). It is read as untrusted input: a size limit, fixed words and validated fields.
function Read-Attempt {
    param([string]$Dir)
    $open = Open-JsonFile (Join-Path $Dir $script:AttemptName) $script:MaxAttemptBytes
    if ($open.Problem) { return $null }
    $doc = $open.Document
    try {
        $root = $doc.RootElement
        if ($root.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) { return $null }
        $key = ConvertTo-TenantKey ([string](Get-JsonText (Get-JsonChild $root 'TenantId') 260))
        $result = Get-JsonWord (Get-JsonChild $root 'Result') $script:AttemptWord
        $started = ConvertTo-UtcDate ([string](Get-JsonText (Get-JsonChild $root 'StartedAt') 40))
        if (-not $key -or -not $result -or $null -eq $started) { return $null }
        return [pscustomobject]@{
            Dir = $Dir; TenantKey = $key; Customer = [string](Get-JsonText (Get-JsonChild $root 'CustomerName') 120)
            Result = $result; ExitCode = (Get-JsonInt (Get-JsonChild $root 'ExitCode') -2147483648 2147483647); Started = $started
        }
    }
    catch { Write-Verbose "An attempt file could not be read: $($_.Exception.Message)"; return $null }
    finally { $doc.Dispose() }
}

# ---------------------------------------------------------------- the rows
# A link from the output folder to a file of a run folder: forward slashes and every segment escaped, so a folder name cannot change the meaning of the address. '' when the two are on different
# drives (no relative address exists).
function Get-RelativeLink {
    param([string]$FromDir, [string]$Target)
    $rel = [System.IO.Path]::GetRelativePath($FromDir, $Target)
    if ([System.IO.Path]::IsPathRooted($rel)) { return '' }
    $parts = foreach ($p in ($rel -split '[\\/]')) { if ($p -eq '..' -or $p -eq '.') { $p } else { [System.Uri]::EscapeDataString($p) } }
    return ($parts -join '/')
}

function Get-RelativeText {
    param([string]$FromDir, [string]$Target)
    $rel = [System.IO.Path]::GetRelativePath($FromDir, $Target)
    if ([System.IO.Path]::IsPathRooted($rel)) { return '' }
    return (ConvertTo-CleanText ($rel -replace '\\', '/') 260)
}

function Get-RiskRank {
    param([string]$Level)
    switch ($Level) { 'Critical' { return 0 } 'High' { return 1 } 'Moderate' { return 2 } 'Low' { return 3 } default { return 4 } }
}

# Every row has the same properties, so a consumer never meets a missing one. Internal properties (Key, History, ChangeKind, Tier, RiskRank, RunDateValue) are not written to the CSV file.
function Get-BlankRow {
    param([string]$Kind)
    return [pscustomobject]@{
        Rank = 0; Kind = $Kind; Key = ''; Customer = ''; TenantId = ''; TenantShort = ''; RunDate = ''; AgeDays = $null; Stale = $false; ScriptVersion = ''; Profile = ''
        Outcome = ''; OutcomeReason = ''; Score = $null; Band = 'Not rated'; Change = $null; PreviousScore = $null; PreviousRunDate = ''; RiskLevel = 'Unrated'
        UrgentFixes = $null; HighRiskFixes = $null; NotVerified = $null; NotVerifiedCriticalHigh = $null; AcceptedRisks = $null; Runs = 0; ScoreHistory = ''
        LastAttempt = ''; LastAttemptDate = ''; RunFolder = ''; ReportLink = ''; ExecutiveOverviewLink = ''; DriftReportLink = ''; Notes = [System.Collections.Generic.List[string]]::new()
        History = @(); ChangeKind = 'none'; LastAttemptFailed = $false; Tier = 5; RiskRank = 4; RunDateValue = $null
    }
}

function Get-AttemptText {
    param($Attempt)
    if ($Attempt.Result -eq 'Failed' -and $null -ne $Attempt.ExitCode) { return "Failed (exit code $($Attempt.ExitCode))" }
    return [string]$Attempt.Result
}

# One tenant: its newest readable run is the current state and the one before it the previous state. $Runs holds only readable runs, newest first.
function Get-TenantRow {
    param($Runs, $Attempt, [string]$OutputDir, [string]$FolderLabel, [string]$Key)
    $cur = $Runs[0]
    $prev = if ($Runs.Count -gt 1) { $Runs[1] } else { $null }
    $row = Get-BlankRow 'Tenant'
    $row.Key = $Key
    # A run made with -Redact carries a pseudonym for a tenant ID, the same one for every tenant, so it identifies nothing.
    $row.TenantId = if ($cur.Redacted) { '' } else { $cur.TenantKey }
    $row.TenantShort = Get-ShortTenant $row.TenantId
    $row.Customer = if ($cur.Redacted) { $FolderLabel } elseif ($cur.Customer) { $cur.Customer } else { '' }
    $row.RunDateValue = $cur.When
    $row.RunDate = Format-IsoDate $cur.When
    $age = [int][math]::Floor(($script:Now - $cur.When).TotalDays)
    $row.AgeDays = [math]::Max(0, $age)
    $row.Stale = ($row.AgeDays -gt $script:StaleDays)
    $row.ScriptVersion = $cur.ScriptVersion
    $row.Profile = $cur.Profile
    $row.Runs = $Runs.Count

    # A FAILED or NOT RELIABLE run has no verdict: the report itself says Not rated for it, so the portfolio does the same and never ranks or averages its score.
    $blocked = ($cur.Outcome -eq 'FAILED' -or $cur.Outcome -eq 'NOT RELIABLE')
    $row.Outcome = if ($cur.Outcome) { $cur.Outcome } else { 'NOT RECORDED' }
    $row.OutcomeReason = $cur.Reason
    if (-not $blocked) { $row.Score = $cur.Score }
    if ($null -ne $row.Score) { $row.Band = if ($cur.Band -and $cur.Band -ne 'Not rated') { $cur.Band } else { 'Not recorded' } }
    if ($null -eq $row.Score) { $row.RiskLevel = 'Unrated' } elseif ($cur.Risk) { $row.RiskLevel = $cur.Risk } else { $row.RiskLevel = 'Not recorded' }
    if (-not $blocked) { $row.UrgentFixes = $cur.Urgent; $row.HighRiskFixes = $cur.High }
    $row.NotVerified = $cur.NotVerified
    $row.NotVerifiedCriticalHigh = $cur.NotVerifiedCriticalHigh
    $row.AcceptedRisks = $cur.Accepted
    foreach ($n in $cur.Notes) { $row.Notes.Add($n) }

    if ($null -ne $prev) {
        $row.PreviousRunDate = Format-IsoDate $prev.When
        $prevBlocked = ($prev.Outcome -eq 'FAILED' -or $prev.Outcome -eq 'NOT RELIABLE')
        if (-not $prevBlocked) { $row.PreviousScore = $prev.Score }
    }
    if ($null -ne $row.Score -and $null -ne $row.PreviousScore) {
        $row.Change = $row.Score - $row.PreviousScore
        $row.ChangeKind = if ($row.Change -gt 0) { 'up' } elseif ($row.Change -lt 0) { 'down' } else { 'same' }
        $versionDiffers = ($cur.ScriptVersion -and $prev.ScriptVersion -and $cur.ScriptVersion -ne $prev.ScriptVersion)
        $profileDiffers = ($cur.Profile -and $prev.Profile -and $cur.Profile -ne $prev.Profile)
        if ($versionDiffers -or $profileDiffers) { $row.Notes.Add('The previous run used a different script version or profile, so the change is not a like-for-like comparison.') }
    }
    elseif ($null -eq $prev) { $row.ChangeKind = 'first' }

    # The score history: up to the last runs of this tenant, oldest first. A run with no verdict is a gap, never a 0.
    $ascending = @($Runs | Sort-Object -Property @{ Expression = 'When'; Descending = $false }, @{ Expression = 'Leaf'; Descending = $false })
    $history = foreach ($r in @($ascending | Select-Object -Last $script:HistoryPoints)) {
        $rBlocked = ($r.Outcome -eq 'FAILED' -or $r.Outcome -eq 'NOT RELIABLE')
        [pscustomobject]@{ Run = (Format-IsoDate $r.When); Score = $(if ($rBlocked) { $null } else { $r.Score }) }
    }
    $row.History = @($history)
    $row.ScoreHistory = (@($row.History | ForEach-Object { if ($null -eq $_.Score) { 'n/a' } else { [string]$_.Score } }) -join ' ')

    if ($null -ne $Attempt) {
        $row.LastAttempt = Get-AttemptText $Attempt
        $row.LastAttemptDate = Format-IsoDate $Attempt.Started
        $row.LastAttemptFailed = ($Attempt.Result -ne 'Finished' -and $Attempt.Started -gt $cur.When)
    }

    $row.RunFolder = Get-RelativeText $OutputDir $cur.Dir
    foreach ($pair in @(@('ReportLink', 'report.html'), @('ExecutiveOverviewLink', 'executive-overview.html'), @('DriftReportLink', 'drift-report.html'))) {
        $target = Join-Path $cur.Dir $pair[1]
        if ([System.IO.File]::Exists($target)) { $row.($pair[0]) = Get-RelativeLink $OutputDir $target }
    }
    if (-not $row.ReportLink -and -not $row.ExecutiveOverviewLink -and -not $row.DriftReportLink -and $row.RunFolder -eq '') {
        $row.Notes.Add('No link to the run folder can be made, because it is on another drive than the output folder.')
    }
    return $row
}

# A run folder whose run-summary.json cannot be read: it is listed, with the reason, and needs a person to look at it.
function Get-UnreadableRow {
    param($Record, [string]$OutputDir)
    $row = Get-BlankRow 'Unreadable'
    $row.Key = 'unreadable:' + $Record.Dir.ToLowerInvariant()
    $parentLeaf = if ($Record.Parent -and $Record.Parent -ne $Record.Root) { [System.IO.Path]::GetFileName($Record.Parent) } else { '' }
    $row.Customer = ConvertTo-CleanText ($(if ($parentLeaf) { "$parentLeaf/$($Record.Leaf)" } else { $Record.Leaf })) 200
    $row.Outcome = 'COULD NOT READ'
    $row.OutcomeReason = $Record.Problem
    $row.RunFolder = Get-RelativeText $OutputDir $Record.Dir
    $row.Tier = 0
    return $row
}

# A tenant that the runner tried but that has no readable run at all (for example a sign-in that failed on the first attempt) is still a tenant.
function Get-NoRunRow {
    param($Attempt)
    $row = Get-BlankRow 'NoRun'
    $row.Key = 'tenant:' + $Attempt.TenantKey
    $row.Customer = $Attempt.Customer
    $row.TenantId = $Attempt.TenantKey
    $row.TenantShort = Get-ShortTenant $Attempt.TenantKey
    $row.Outcome = 'NO RUN'
    $row.OutcomeReason = "No run folder was found. The last attempt: $(Get-AttemptText $Attempt)."
    $row.LastAttempt = Get-AttemptText $Attempt
    $row.LastAttemptDate = Format-IsoDate $Attempt.Started
    $row.LastAttemptFailed = ($Attempt.Result -ne 'Finished')
    $row.Tier = 1
    return $row
}

# ---------------------------------------------------------------- ranking, sorting and totals
function Resolve-RowTier {
    # Needs a person first (a run that could not be read, no run, a failed run, a run that is not reliable, a tenant that is not rated), then the rated tenants by risk.
    param($Row)
    if ($Row.Kind -eq 'Unreadable') { $Row.Tier = 0 }
    elseif ($Row.Kind -eq 'NoRun') { $Row.Tier = 1 }
    elseif ($Row.Outcome -eq 'FAILED') { $Row.Tier = 2 }
    elseif ($Row.Outcome -eq 'NOT RELIABLE') { $Row.Tier = 3 }
    elseif ($null -eq $Row.Score) { $Row.Tier = 4 }
    else { $Row.Tier = 5 }
    $Row.RiskRank = if ($Row.Tier -eq 5) { Get-RiskRank $Row.RiskLevel } else { 9 }
}

function Get-WorstKey {
    param($Row)
    $urgent = if ($null -ne $Row.UrgentFixes) { [int]$Row.UrgentFixes } else { 0 }
    $high = if ($null -ne $Row.HighRiskFixes) { [int]$Row.HighRiskFixes } else { 0 }
    $score = if ($null -ne $Row.Score) { [int]$Row.Score } else { 1000 }
    return @([int]$Row.Tier, [int]$Row.RiskRank, (-$urgent), (-$high), $score, ([string]$Row.Customer).ToLowerInvariant(), [string]$Row.Key)
}

function Compare-KeyArray {
    param([object[]]$A, [object[]]$B)
    for ($i = 0; $i -lt $A.Count; $i++) {
        $x = $A[$i]
        $y = $B[$i]
        $c = if ($x -is [string]) { [string]::CompareOrdinal($x, [string]$y) } else { $x.CompareTo($y) }
        if ($c -ne 0) { return $c }
    }
    return 0
}

function Get-SortedRow {
    # $Mode picks the order; every order ends in the worst-first key, so it is total and the same on every run.
    param($Rows, [string]$Mode)
    $keyed = foreach ($r in $Rows) {
        $worst = Get-WorstKey $r
        $lead = @()
        if ($Mode -eq 'Customer') { $lead = @($(if ([string]$r.Customer) { 0 } else { 1 }), ([string]$r.Customer).ToLowerInvariant()) }
        elseif ($Mode -eq 'Score') { $lead = @($(if ($null -ne $r.Score) { [int]$r.Score } else { 1000 })) }
        elseif ($Mode -eq 'Change') { $lead = @($(if ($null -ne $r.Change) { [int]$r.Change } else { 1000 })) }
        elseif ($Mode -eq 'Age') { $lead = @($(if ($null -ne $r.AgeDays) { -[int]$r.AgeDays } else { 1 })) }
        [pscustomobject]@{ Row = $r; Key = @($lead + $worst) }
    }
    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($k in $keyed) { $list.Add($k) }
    $list.Sort([System.Comparison[object]] { param($x, $y) Compare-KeyArray $x.Key $y.Key })
    return @($list | ForEach-Object { $_.Row })
}

function Get-PortfolioTotal {
    param($Rows, [int]$RunCount, [int]$Denied)
    $tenants = @($Rows | Where-Object { $_.Kind -ne 'Unreadable' })
    $rated = @($tenants | Where-Object { $null -ne $_.Score })
    $average = $null
    if ($rated.Count -gt 0) { $average = [int][math]::Round((($rated | Measure-Object -Property Score -Average).Average), 0, [System.MidpointRounding]::AwayFromZero) }
    return [ordered]@{
        Tenants = $tenants.Count
        RunFolders = $RunCount
        Rated = $rated.Count
        CriticalOrHigh = @($rated | Where-Object { $_.RiskLevel -eq 'Critical' -or $_.RiskLevel -eq 'High' }).Count
        AverageScore = $average
        GotWorse = @($tenants | Where-Object { $null -ne $_.Change -and $_.Change -lt 0 }).Count
        Improved = @($tenants | Where-Object { $null -ne $_.Change -and $_.Change -gt 0 }).Count
        Unchanged = @($tenants | Where-Object { $null -ne $_.Change -and $_.Change -eq 0 }).Count
        Stale = @($tenants | Where-Object { $_.Stale }).Count
        Incomplete = @($tenants | Where-Object { $_.Outcome -eq 'INCOMPLETE' }).Count
        FailedOrNotReliable = @($tenants | Where-Object { $_.Outcome -eq 'FAILED' -or $_.Outcome -eq 'NOT RELIABLE' -or $_.Outcome -eq 'NO RUN' }).Count
        LastAttemptFailed = @($tenants | Where-Object { $_.LastAttemptFailed }).Count
        CouldNotRead = @($Rows | Where-Object { $_.Kind -eq 'Unreadable' }).Count
        FoldersNotListed = $Denied
        StaleAfterDays = $script:StaleDays
    }
}

# Reads every run folder under the roots and returns the rows (one per tenant, one per run folder that could not be read, one per tenant that has only a failed attempt), not yet ranked.
function Get-PortfolioModel {
    param([string[]]$Root, [string]$OutputDir)
    $found = Find-RunFolder $Root
    if ($found.Runs.Count -gt 200) { Write-Status "Reading $(Get-PluralText $found.Runs.Count 'run folder')..." }
    if ($found.Denied -gt 0) { Write-Warning "$(Get-PluralText $found.Denied 'folder') could not be listed (access denied or a read error), so runs inside may be missing." }
    $records = [System.Collections.Generic.List[object]]::new()
    foreach ($f in $found.Runs) { $records.Add((Read-RunSummary $f.Dir $f.Root)) }

    $attempts = @{}
    foreach ($d in $found.TenantFolders) {
        $a = Read-Attempt $d
        if ($null -ne $a) { $attempts[$d.ToLowerInvariant()] = $a }
    }

    # Runs are grouped by the tenant ID they record. A run made with -Redact (its tenant ID is a pseudonym that is the same for every tenant) or with no usable tenant ID cannot be matched to a
    # tenant, so it is grouped by its folder: the tenant folder when it sits in one, else the run folder itself.
    $groups = [ordered]@{}
    $labels = @{}
    $unreadable = [System.Collections.Generic.List[object]]::new()
    foreach ($r in $records) {
        if (-not $r.Readable) { $unreadable.Add($r); continue }
        if ($r.Redacted -or -not $r.TenantKey) {
            $inTenantFolder = ($r.Parent -and $r.Parent -ne $r.Root)
            $key = 'folder:' + $(if ($inTenantFolder) { $r.Parent.ToLowerInvariant() } else { $r.Dir.ToLowerInvariant() })
            $labels[$key] = ConvertTo-CleanText ($(if ($inTenantFolder) { [System.IO.Path]::GetFileName($r.Parent) } else { $r.Leaf })) 120
            if ($r.Redacted) { $r.Notes.Add('Made with -Redact: the tenant cannot be matched, so the run is grouped by its folder.') }
        }
        else { $key = 'tenant:' + $r.TenantKey }
        if (-not $groups.Contains($key)) { $groups[$key] = [System.Collections.Generic.List[object]]::new() }
        $groups[$key].Add($r)
    }

    $rows = [System.Collections.Generic.List[object]]::new()
    $dirsWithRuns = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($r in $records) { if ($r.Parent) { [void]$dirsWithRuns.Add($r.Parent) } }
    foreach ($key in $groups.Keys) {
        $newestFirst = @($groups[$key] | Sort-Object -Property @{ Expression = 'When'; Descending = $true }, @{ Expression = 'Leaf'; Descending = $true })
        # The runner writes last-attempt.json into the tenant folder, so the attempt that belongs to a tenant is the one in the folder of its newest run (the tenant ID in the config can be a
        # domain while the run summary records the GUID).
        $attempt = $null
        $parent = [string]$newestFirst[0].Parent
        if ($parent -and $attempts.ContainsKey($parent.ToLowerInvariant())) { $attempt = $attempts[$parent.ToLowerInvariant()] }
        $rows.Add((Get-TenantRow $newestFirst $attempt $OutputDir ([string]$labels[$key]) $key))
    }
    foreach ($dir in $attempts.Keys) {
        if (-not $dirsWithRuns.Contains($dir)) { $rows.Add((Get-NoRunRow $attempts[$dir])) }
    }
    foreach ($u in $unreadable) { $rows.Add((Get-UnreadableRow $u $OutputDir)) }
    foreach ($r in $rows) { Resolve-RowTier $r }
    return [pscustomobject]@{ Rows = @($rows); RunsFound = $records.Count; FoldersNotListed = $found.Denied }
}

# The worst-first rank of every row. It is worked out after -Redact has replaced the names, so a pseudonym and not a real name breaks a tie.
function Resolve-PortfolioRank {
    param($Rows)
    $n = 0
    foreach ($r in (Get-SortedRow $Rows 'Worst')) { $n++; $r.Rank = $n }
}

# ---------------------------------------------------------------- -Redact: pseudonyms for the names and tenant IDs
function Get-OrdinalSorted {
    param([string[]]$Value)
    $copy = [string[]]@($Value)
    [System.Array]::Sort($copy, [System.StringComparer]::Ordinal)
    return $copy
}

# The pseudonyms of an earlier run (-RedactionMapPath), so that a tenant keeps its number when tenants are added: tenant ID -> number.
function Read-RedactionMap {
    param([string]$File)
    $map = @{}
    if (-not [System.IO.File]::Exists($File)) { return $map }
    try { $lines = @(Import-Csv -LiteralPath $File -Encoding UTF8) }
    catch { throw (ConvertTo-UserError "The redaction map $File could not be read." 'Fix the file, or delete it to start a new numbering.') }
    foreach ($l in $lines) {
        if ([string]$l.Kind -ne 'TenantId') { continue }
        $m = [regex]::Match([string]$l.Pseudonym, '^tenant-(\d{2,6})$')
        $original = ([string]$l.Original).Trim().TrimStart([char]39).ToLowerInvariant()
        if ($m.Success -and $original) { $map[$original] = [int]$m.Groups[1].Value }
    }
    return $map
}

# Replaces every customer name, tenant ID and folder name with a pseudonym, in the rows that all three files are written from. The numbers follow the order of the tenant IDs, so the same tenant
# gets the same pseudonym in every file. The outcome reasons and the folder names are left out, and so are the links (a link shows the folder names, and the folders hold the unredacted reports).
function Protect-PortfolioRow {
    param($Rows, [hashtable]$Assigned)
    $used = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($v in $Assigned.Values) { [void]$used.Add([int]$v) }
    $next = 1
    $number = @{}
    $tenantRows = @($Rows | Where-Object { $_.Kind -ne 'Unreadable' })
    $ids = Get-OrdinalSorted @($tenantRows | Where-Object { $_.TenantId } | ForEach-Object { $_.TenantId })
    foreach ($id in $ids) {
        if ($Assigned.ContainsKey($id)) { $number[$id] = [int]$Assigned[$id]; continue }
        while ($used.Contains($next)) { $next++ }
        $number[$id] = $next
        [void]$used.Add($next)
    }
    # Tenants that cannot be told apart by an ID (runs made with -Redact) are numbered after the others, in the order of their folders.
    $keys = Get-OrdinalSorted @($tenantRows | Where-Object { -not $_.TenantId } | ForEach-Object { $_.Key })
    foreach ($k in $keys) {
        while ($used.Contains($next)) { $next++ }
        $number["key:$k"] = $next
        [void]$used.Add($next)
    }
    $unreadableKeys = Get-OrdinalSorted @($Rows | Where-Object { $_.Kind -eq 'Unreadable' } | ForEach-Object { $_.Key })
    $unreadableNumber = @{}
    $u = 0
    foreach ($k in $unreadableKeys) { $u++; $unreadableNumber[$k] = $u }
    # What each pseudonym stands for, for the map file that undoes the redaction.
    $entries = [System.Collections.Generic.List[object]]::new()
    foreach ($r in $Rows) {
        if ($r.Kind -eq 'Unreadable') {
            $pseudonym = 'Unreadable run {0:D2}' -f $unreadableNumber[$r.Key]
            $entries.Add([pscustomobject]@{ Pseudonym = $pseudonym; Original = $r.Customer; Kind = 'Folder' })
            $r.Customer = $pseudonym
            $r.TenantId = ''
            $r.TenantShort = ''
        }
        else {
            $n = if ($r.TenantId) { $number[$r.TenantId] } else { $number["key:$($r.Key)"] }
            $pseudonym = 'Tenant {0:D2}' -f $n
            $idPseudonym = 'tenant-{0:D2}' -f $n
            $entries.Add([pscustomobject]@{ Pseudonym = $pseudonym; Original = $r.Customer; Kind = 'Customer' })
            if ($r.TenantId) { $entries.Add([pscustomobject]@{ Pseudonym = $idPseudonym; Original = $r.TenantId; Kind = 'TenantId' }) }
            else { $entries.Add([pscustomobject]@{ Pseudonym = $idPseudonym; Original = $r.Key; Kind = 'Folder' }) }
            $r.Customer = $pseudonym
            $r.TenantId = $idPseudonym
            $r.TenantShort = $idPseudonym
        }
        $r.OutcomeReason = ''
        $r.RunFolder = ''
        $r.ReportLink = ''
        $r.ExecutiveOverviewLink = ''
        $r.DriftReportLink = ''
    }
    return $entries
}

# ---------------------------------------------------------------- the files: CSV and JSON
$script:CsvColumn = @(
    'Rank', 'Kind', 'Customer', 'TenantId', 'TenantShort', 'RunDate', 'AgeDays', 'Stale', 'ScriptVersion', 'Profile', 'Outcome', 'OutcomeReason', 'Score', 'Band', 'Change', 'PreviousScore',
    'PreviousRunDate', 'RiskLevel', 'UrgentFixes', 'HighRiskFixes', 'NotVerified', 'NotVerifiedCriticalHigh', 'AcceptedRisks', 'Runs', 'ScoreHistory', 'LastAttempt', 'LastAttemptDate',
    'RunFolder', 'ReportLink', 'ExecutiveOverviewLink', 'DriftReportLink', 'Notes'
)

function ConvertTo-OutputRow {
    param($Row)
    $o = [ordered]@{}
    foreach ($c in $script:CsvColumn) { $o[$c] = $Row.$c }
    return $o
}

function ConvertTo-CsvCellText {
    param($Value)
    if ($null -eq $Value) { return '""' }
    if ($Value -is [bool]) { return $(if ($Value) { '"Yes"' } else { '"No"' }) }
    if ($Value -is [int] -or $Value -is [long]) { return ([long]$Value).ToString($script:Invariant) }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) { $Value = (@($Value) -join ' ') }
    $s = [string](ConvertTo-SafeCsvCell ([string]$Value))
    return '"' + $s.Replace('"', '""') + '"'
}

# The same quoting and the same formula protection as Export-SafeCsv in the review script: a text cell that starts with = + - @ (or a tab or a carriage return) gets a leading apostrophe.
function Get-PortfolioCsv {
    param($Rows)
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append((($script:CsvColumn | ForEach-Object { '"' + $_ + '"' }) -join ',')).Append("`r`n")
    foreach ($r in $Rows) {
        $o = ConvertTo-OutputRow $r
        $cells = foreach ($c in $script:CsvColumn) { ConvertTo-CsvCellText $o[$c] }
        [void]$sb.Append(($cells -join ',')).Append("`r`n")
    }
    return $sb.ToString()
}

function Get-PortfolioJson {
    param($Rows, $Total, [bool]$Redacted)
    $tenants = foreach ($r in $Rows) {
        $o = ConvertTo-OutputRow $r
        $o['Notes'] = @($r.Notes)
        $o['History'] = @($r.History | ForEach-Object { [ordered]@{ Run = $_.Run; Score = $_.Score } })
        $o
    }
    $doc = [ordered]@{
        SchemaVersion = $script:PortfolioSchema
        Tool = 'Invoke-PPCSPortfolio.ps1'
        GeneratedAt = (Format-IsoDate $script:Now)
        Redacted = $Redacted
        Sort = $script:SortMode
        Totals = $Total
        Tenants = @($tenants)
    }
    $text = ConvertTo-Json -InputObject $doc -Depth 8
    # Angle brackets, ampersands and apostrophes only occur inside strings, so escaping them keeps the file the same data and makes it safe to put inside a page.
    return $text.Replace('<', '\u003c').Replace('>', '\u003e').Replace('&', '\u0026').Replace("'", '\u0027')
}

# ---------------------------------------------------------------- portfolio.html
# One file with nothing remote, no script and no event handler. The style is the report's design system (the same tokens, status chips with a glyph and a word, the dark theme, the print layout and the
# forced-colors rules), cut down to what this page uses. The Content-Security-Policy allows the one style element by its hash and nothing else, so even an inline style attribute would be blocked.
function Get-PortfolioCss {
    return @'
:root{--font-ui:"Segoe UI Variable Text","Segoe UI",system-ui,-apple-system,Roboto,Helvetica,Arial,sans-serif;--font-display:"Segoe UI Variable Display","Segoe UI",system-ui,-apple-system,Roboto,Helvetica,Arial,sans-serif;--font-mono:ui-monospace,"Cascadia Mono",Consolas,monospace;
--t-xs:.8125rem;--t-sm:.875rem;--t-base:.9375rem;--t-md:1.1875rem;--t-lg:1.5rem;--t-xl:1.875rem;
--s-1:4px;--s-2:8px;--s-3:12px;--s-4:16px;--s-5:24px;--s-6:32px;--s-7:48px;--r-ctl:6px;
--bg:#f6f8fb;--card:#fbfcfe;--ink:#14202e;--muted:#4a586a;--line:#d9e1ea;--soft:#edf2f8;--brand:#0f5fa8;--hero:#0b2a4a;--focus:#0f5fa8;
--fail:#b42318;--fail-bg:#fdecea;--fail-line:#f0b8b2;--warn:#8f4300;--warn-bg:#fdf0d8;--warn-line:#e9c98f;--pass:#05683f;--pass-bg:#dbf3e5;--pass-line:#a4d8bc;--na:#475467;--na-bg:#e9edf3;--na-line:#c4ccd8;
--high:#8f4300;--med:#475467;--crit:#b42318;--crit-ink:#fff}
@media (prefers-color-scheme:dark){:root{--bg:#0b1522;--card:#111d2e;--ink:#e6eef8;--muted:#9fb1c5;--line:#263a52;--soft:#172a40;--brand:#6cb6ff;--hero:#10263f;--focus:#6cb6ff;
--fail:#ff9a90;--fail-bg:#3a1714;--fail-line:#6e2a25;--warn:#ffbc66;--warn-bg:#36280f;--warn-line:#6b4d1c;--pass:#6fdca0;--pass-bg:#0f2f1f;--pass-line:#235b3d;--na:#b3bccb;--na-bg:#212a38;--na-line:#3a475a;
--high:#ffbc66;--med:#b3bccb;--crit:#ff9a90;--crit-ink:#2a0b08}}
*{box-sizing:border-box}
html{scroll-padding-top:var(--s-4)}
body{margin:0;background:var(--bg);color:var(--ink);font:var(--t-base)/1.55 var(--font-ui);font-variant-numeric:tabular-nums;-webkit-text-size-adjust:100%}
a{color:var(--brand);text-underline-offset:.18em}
h1,h2,h3{margin:0;font-family:var(--font-display);line-height:1.25}
.wrap{max-width:1360px;margin:0 auto;padding:0 var(--s-6)}
.sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}
.skip{position:absolute;left:var(--s-3);top:-5rem;z-index:100;padding:var(--s-2) var(--s-4);border:2px solid var(--brand);border-radius:var(--r-ctl);background:var(--card);color:var(--ink);font-weight:650;text-decoration:none}
.skip:focus{top:var(--s-3)}
.hero{background:var(--hero);color:#e8f0fa;padding:var(--s-4) 0}
.hero .sub{margin:0;font-size:var(--t-xs);line-height:1.3;font-weight:600;letter-spacing:.06em;text-transform:uppercase;color:#bcd2ea}
.hero .sub b{margin-right:var(--s-2);letter-spacing:.16em;color:#fff}
.hero h1{margin:2px 0 var(--s-2);font-size:var(--t-xl);font-weight:650;line-height:1.2;letter-spacing:-.01em;color:#fff}
.hero .meta{display:flex;flex-wrap:wrap;align-items:center;gap:var(--s-1) var(--s-5);margin:0;font-size:var(--t-xs);line-height:1.4;color:#cfe0f3}
.hero .meta b{margin-right:var(--s-1);font-weight:600;color:#fff}
.pill{padding:0 var(--s-2);border:1px solid rgba(255,255,255,.45);border-radius:999px;font-weight:600;color:#fff}
.pill.red{border-color:#f5c542;background:#fff3c4;color:#4a3500}
main.wrap{padding-top:var(--s-6);padding-bottom:var(--s-7)}
section.panel{margin:0 0 var(--s-7)}
section.panel>h2{margin:0 0 var(--s-2);font-size:var(--t-lg);font-weight:700;letter-spacing:-.01em}
.lead{margin:0 0 var(--s-4);max-width:72ch;color:var(--muted);overflow-wrap:anywhere}
.small{color:var(--muted);font-size:var(--t-xs)}
.callout{margin:0 0 var(--s-5);padding:var(--s-3) var(--s-4);border:1px solid var(--na-line);border-radius:var(--r-ctl);background:var(--na-bg);color:var(--ink);font-size:var(--t-sm);max-width:80ch}
.callout.k-warn{border-color:var(--warn-line);background:var(--warn-bg)}
.callout b{font-weight:650}
.tiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(12.5rem,1fr));gap:var(--s-5);margin:var(--s-5) 0 0;padding:0;list-style:none}
@media (max-width:720px){.tiles{grid-template-columns:repeat(2,minmax(0,1fr));gap:var(--s-4)}.wrap{padding:0 var(--s-4)}}
.tile{display:flex;flex-direction:column;padding-top:var(--s-3);border-top:1px solid var(--line)}
.tile b{order:1;font-size:var(--t-lg);line-height:1.15;font-weight:650}
.tile>span{order:2;margin-top:var(--s-2);font-size:var(--t-sm);color:var(--muted)}
.tile .ts{order:3;margin-top:var(--s-1)}
.tile small{order:4;margin-top:var(--s-1);font-size:var(--t-xs);color:var(--muted)}
.ts{display:inline-flex;align-items:center;gap:.4em;font-size:var(--t-xs);font-style:normal;font-weight:650}
.ts:before,.chip:before{font-weight:700;line-height:1}
.ts.bad{color:var(--fail)}.ts.bad:before{content:"\2715";content:"\2715" / ""}
.ts.warn{color:var(--warn)}.ts.warn:before{content:"\25B2";content:"\25B2" / ""}
.ts.good{color:var(--pass)}.ts.good:before{content:"\2713";content:"\2713" / ""}
.chip{display:inline-flex;align-items:center;gap:.4em;padding:0 var(--s-2);border:1px solid var(--line);border-radius:999px;font-size:var(--t-xs);font-weight:650;line-height:1.6;white-space:nowrap;color:var(--ink)}
.chip.s-Fail{color:var(--fail);background:var(--fail-bg);border-color:var(--fail-line)}
.chip.s-Warning{color:var(--warn);background:var(--warn-bg);border-color:var(--warn-line)}
.chip.s-Pass{color:var(--pass);background:var(--pass-bg);border-color:var(--pass-line)}
.chip.s-Info{color:var(--na);background:var(--na-bg);border-color:var(--na-line)}
.chip.s-Fail:before{content:"\2715";content:"\2715" / ""}
.chip.s-Warning:before{content:"\25B2";content:"\25B2" / ""}
.chip.s-Pass:before{content:"\2713";content:"\2713" / ""}
.chip.s-Info:before{content:"\2022";content:"\2022" / ""}
.chip.r-Critical{background:var(--crit);border-color:var(--crit);color:var(--crit-ink)}
.chip.r-High{background:var(--warn-bg);border-color:var(--warn-line);color:var(--high)}
.chip.r-Moderate{background:var(--na-bg);border-color:var(--na-line);color:var(--med)}
.chip.r-Low{background:var(--pass-bg);border-color:var(--pass-line);color:var(--pass)}
.chip.r-Unrated,.chip.r-Unknown{background:transparent;border-style:dashed;color:var(--na)}
.chip.r-Critical:before{content:"\2715";content:"\2715" / ""}
.chip.r-High:before{content:"\25B2";content:"\25B2" / ""}
.chip.r-Moderate:before{content:"\25C6";content:"\25C6" / ""}
.chip.r-Low:before{content:"\2713";content:"\2713" / ""}
.chip.r-Unrated:before,.chip.r-Unknown:before{content:"\25CB";content:"\25CB" / ""}
.chip.b-atrisk{color:var(--fail);background:var(--fail-bg);border-color:var(--fail-line)}
.chip.b-developing{color:var(--warn);background:var(--warn-bg);border-color:var(--warn-line)}
.chip.b-established,.chip.b-leading{color:var(--pass);background:var(--pass-bg);border-color:var(--pass-line)}
.chip.b-none{color:var(--na);background:transparent;border-style:dashed}
.chip.b-atrisk:before{content:"\2715";content:"\2715" / ""}
.chip.b-developing:before{content:"\25B2";content:"\25B2" / ""}
.chip.b-established:before,.chip.b-leading:before{content:"\2713";content:"\2713" / ""}
.chip.b-none:before{content:"\25CB";content:"\25CB" / ""}
.chip.c-up{color:var(--pass);background:var(--pass-bg);border-color:var(--pass-line)}
.chip.c-down{color:var(--fail);background:var(--fail-bg);border-color:var(--fail-line)}
.chip.c-same,.chip.c-none{color:var(--na);background:var(--na-bg);border-color:var(--na-line)}
.chip.c-up:before{content:"\25B2";content:"\25B2" / ""}
.chip.c-down:before{content:"\25BC";content:"\25BC" / ""}
.chip.c-same:before,.chip.c-none:before{content:"\2022";content:"\2022" / ""}
.tablewrap{position:relative;margin-top:var(--s-3);overflow-x:auto}
@media (min-width:1101px){.tablewrap{overflow:visible}}
table.data{width:100%;border-collapse:separate;border-spacing:0;font-size:var(--t-xs);line-height:1.45}
table.data thead th{position:sticky;top:0;z-index:2;padding:var(--s-2);border-bottom:2px solid var(--ink);background:var(--soft);color:var(--ink);font-weight:650;text-align:left;vertical-align:bottom}
table.data td,table.data tbody th{padding:var(--s-2);border-bottom:1px solid var(--line);vertical-align:top;overflow-wrap:anywhere;text-align:left;font-weight:400}
table.data th.num,table.data td.num{text-align:right}
table.data tbody tr:hover td,table.data tbody tr:hover th{background:var(--soft)}
table.data th.tn{min-width:8.5rem;max-width:20rem}
td.nr{color:var(--muted);font-style:italic;white-space:nowrap}
.cn{display:block;font-size:var(--t-sm);font-weight:650;overflow-wrap:anywhere}
.tid{display:block;font-family:var(--font-mono);font-size:var(--t-xs);color:var(--muted)}
.dim{color:var(--muted)}
.blk{display:block}
td.sc b{display:block;font-size:var(--t-md);font-weight:700;line-height:1.2}
td.tr .blk{margin-top:var(--s-1)}
td.run span{display:block}
td.run .chip{display:inline-flex}
td.rep a{white-space:nowrap}
svg.spark{display:block;width:120px;height:32px}
svg.spark .gl{stroke:var(--line);stroke-width:1;stroke-dasharray:2 3}
svg.spark .ln{fill:none;stroke:var(--brand);stroke-width:2;stroke-linejoin:round;stroke-linecap:round}
svg.spark .pt{fill:var(--card);stroke:var(--brand);stroke-width:2}
svg.spark .pt.now{fill:var(--brand)}
dl.how{display:grid;grid-template-columns:minmax(9rem,14rem) minmax(0,1fr);gap:var(--s-2) var(--s-5);margin:var(--s-3) 0 0;max-width:100ch}
dl.how dt{font-weight:650}
dl.how dd{margin:0;color:var(--muted);font-size:var(--t-sm);overflow-wrap:anywhere}
@media (max-width:720px){dl.how{grid-template-columns:minmax(0,1fr)}}
footer.page{margin:0;padding:var(--s-4) 0 var(--s-6);border-top:1px solid var(--line);font-size:var(--t-xs);color:var(--muted)}
:where(a,[tabindex]):focus-visible{outline:3px solid var(--focus);outline-offset:2px}
@media (prefers-contrast:more){
:root{--line:#6f7d8f;--muted:#27384a;--na-line:#566376;--fail-line:#b42318;--warn-line:#8f4300;--pass-line:#05683f}
a{text-decoration-thickness:2px}
.chip,.callout{border-width:2px}
table.data td,table.data tbody th{border-bottom-color:var(--muted)}}
@media (prefers-contrast:more) and (prefers-color-scheme:dark){:root{--line:#8da2bb;--muted:#d6e2f0;--na-line:#a8b8cc;--fail-line:#ff9a90;--warn-line:#ffbc66;--pass-line:#6fdca0}}
@media (forced-colors:active){
:root{--focus:Highlight}
.chip,.pill{border:1px solid CanvasText}
.chip.r-Critical{border-width:3px;font-weight:800}
.chip.r-Unrated,.chip.r-Unknown,.chip.b-none{border-style:dashed}
table.data thead th{border-bottom:2px solid CanvasText}
table.data td,table.data tbody th{border-bottom:1px solid GrayText}
.callout,.tile{border:1px solid CanvasText}
svg.spark{forced-color-adjust:none}
svg.spark .ln{stroke:Highlight}
svg.spark .pt{fill:Canvas;stroke:Highlight}
svg.spark .pt.now{fill:Highlight}
svg.spark .gl{stroke:GrayText}
.ts:before,.chip:before{forced-color-adjust:auto}}
@page{size:landscape;margin:12mm}
@media print{
:root{--bg:#fff;--card:#fff;--ink:#000;--muted:#333;--line:#b9b9b9;--soft:#fff;--brand:#000;--focus:#000;--hero:#fff;--fail:#a01a10;--warn:#7a3a00;--pass:#045c37;--na:#333;--na-line:#8a8a8a;--na-bg:#fff;--fail-bg:#fff;--warn-bg:#fff;--pass-bg:#fff;--fail-line:#a01a10;--warn-line:#7a3a00;--pass-line:#045c37;--high:#7a3a00;--med:#333;--crit:#fff;--crit-ink:#000;--s-5:12px;--s-6:14px;--s-7:18px}
html{font-size:87.5%}
body{background:#fff;color:#000;line-height:1.4}
*{-webkit-print-color-adjust:exact;print-color-adjust:exact}
.wrap,main.wrap{max-width:none;padding:0}
.skip{display:none!important}
.hero{margin:0 0 var(--s-4);padding:0 0 var(--s-2);border-bottom:1.5pt solid #000;background:none;color:#000}
.hero .sub,.hero .sub b,.hero .meta,.hero .meta b,.hero h1{color:#000}
.pill,.pill.red{border:.5pt solid #000;background:none;color:#000}
a{color:#000;text-decoration:none}
.tablewrap{margin-top:var(--s-1);overflow:visible}
table.data thead{display:table-header-group}
table.data thead th{position:static;padding:1pt 2pt;border-bottom:1pt solid #000;background:none}
table.data td,table.data tbody th{padding:1pt 2pt;border-bottom:.5pt solid #ccc}
table.data tr{break-inside:avoid}
table.data tbody tr:hover td,table.data tbody tr:hover th{background:none}
th.rep,td.rep{display:none}
.chip{padding:0 4pt;border:.5pt solid #777}
.chip.r-Critical{border:1.25pt solid #000;color:#000;font-weight:800}
.tiles{grid-template-columns:repeat(4,minmax(0,1fr));gap:var(--s-3)}
.tile,.callout,dl.how{break-inside:avoid}
section.panel{margin:0 0 var(--s-4)}}
'@
}

# The SHA-256 hash of the style element as a browser computes it (line endings normalized), for the style-src of the Content-Security-Policy.
function Get-StyleHash {
    param([string]$Css)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return 'sha256-' + [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Css))) }
    finally { $sha.Dispose() }
}

function Get-OutcomeHtml {
    param($Row)
    $words = @{
        'OK' = @('s-Pass', 'OK'); 'INCOMPLETE' = @('s-Warning', 'Incomplete'); 'FAILED' = @('s-Fail', 'Failed'); 'NOT RELIABLE' = @('s-Fail', 'Not reliable')
        'NOT RECORDED' = @('s-Info', 'Not recorded'); 'NO RUN' = @('s-Fail', 'No run'); 'COULD NOT READ' = @('s-Fail', 'Could not read')
    }
    $w = $words[[string]$Row.Outcome]
    if ($null -eq $w) { $w = @('s-Info', 'Not recorded') }
    $html = "<span class='chip $($w[0])'>$(Format-Html $w[1])</span>"
    if ($Row.OutcomeReason) { $html += "<span class='blk dim'>$(Format-Html $Row.OutcomeReason)</span>" }
    return $html
}

function Get-BandHtml {
    param($Row)
    $class = switch ($Row.Band) { 'At risk' { 'b-atrisk' } 'Developing' { 'b-developing' } 'Established' { 'b-established' } 'Leading' { 'b-leading' } default { 'b-none' } }
    return "<span class='chip $class'>$(Format-Html $Row.Band)</span>"
}

function Get-RiskHtml {
    param($Row)
    $class = switch ($Row.RiskLevel) { 'Critical' { 'r-Critical' } 'High' { 'r-High' } 'Moderate' { 'r-Moderate' } 'Low' { 'r-Low' } 'Unrated' { 'r-Unrated' } default { 'r-Unknown' } }
    $text = switch ($Row.RiskLevel) { 'Unrated' { 'Not rated' } 'Not recorded' { 'Not recorded' } default { "$($Row.RiskLevel) risk" } }
    return "<span class='chip $class'>$(Format-Html $text)</span>"
}

function Get-ChangeHtml {
    param($Row)
    switch ($Row.ChangeKind) {
        'up' { return "<span class='chip c-up'>Up $(Get-PluralText ([int]$Row.Change) 'point')</span>" }
        'down' { return "<span class='chip c-down'>Down $(Get-PluralText ([int][math]::Abs($Row.Change)) 'point')</span>" }
        'same' { return "<span class='chip c-same'>No change</span>" }
        'first' { return "<span class='chip c-none'>First run</span>" }
        default { return "<span class='chip c-none'>Not comparable</span><span class='blk dim'>One of the two runs has no score.</span>" }
    }
}

# The score history as an inline SVG (no script): a line through the scored runs, oldest to newest, on a fixed 0 to 100 scale so tenants can be compared, with faint lines at 40 and 70, the band
# edges. A run with no score breaks the line. The accessible name lists the scores, so the picture is never the only way to read them.
function Get-SparklineHtml {
    param($History)
    $points = @($History)
    $scored = @($points | Where-Object { $null -ne $_.Score })
    if ($scored.Count -eq 0) { return "<span class='dim'>No score history</span>" }
    $w = 120.0; $h = 32.0; $px = 5.0; $py = 4.0
    $n = $points.Count
    # Each line is drawn to its own scale: the range of its scores with a margin, and never narrower than 30 points, so a change of a few points is visible without a single point looking like a cliff.
    $lo = ($scored | Measure-Object -Property Score -Minimum).Minimum - 5.0
    $hi = ($scored | Measure-Object -Property Score -Maximum).Maximum + 5.0
    if ($hi - $lo -lt 30.0) { $mid = ($lo + $hi) / 2.0; $lo = $mid - 15.0; $hi = $mid + 15.0 }
    if ($lo -lt 0.0) { $hi -= $lo; $lo = 0.0 }
    if ($hi -gt 100.0) { $lo = [math]::Max(0.0, $lo - ($hi - 100.0)); $hi = 100.0 }
    $span = $hi - $lo
    $fmt = '0.#'
    $segments = [System.Collections.Generic.List[object]]::new()
    $current = [System.Collections.Generic.List[string]]::new()
    $lastX = 0.0; $lastY = 0.0; $lastScored = $false
    for ($i = 0; $i -lt $n; $i++) {
        $s = $points[$i].Score
        if ($null -eq $s) {
            if ($current.Count -gt 0) { $segments.Add($current.ToArray()); $current = [System.Collections.Generic.List[string]]::new() }
            $lastScored = $false
            continue
        }
        $x = if ($n -eq 1) { $w / 2.0 } else { $px + $i * ($w - 2.0 * $px) / ($n - 1) }
        $y = $h - $py - (([double]$s - $lo) / $span) * ($h - 2.0 * $py)
        $current.Add($x.ToString($fmt, $script:Invariant) + ',' + $y.ToString($fmt, $script:Invariant))
        $lastX = $x; $lastY = $y; $lastScored = $true
    }
    if ($current.Count -gt 0) { $segments.Add($current.ToArray()) }
    $words = foreach ($p in $points) { if ($null -eq $p.Score) { 'not rated' } else { [string]$p.Score } }
    $label = 'Maturity score history, oldest to newest: ' + ($words -join ', ')
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("<svg class='spark' viewBox='0 0 120 32' width='120' height='32' role='img' aria-label='$(Format-Html $label)'><title>$(Format-Html $label)</title>")
    foreach ($edge in 40, 70) {
        if ($edge -le $lo -or $edge -ge $hi) { continue }
        $gy = ($h - $py - (($edge - $lo) / $span) * ($h - 2.0 * $py)).ToString($fmt, $script:Invariant)
        [void]$sb.Append("<line class='gl' x1='0' y1='$gy' x2='120' y2='$gy'/>")
    }
    foreach ($seg in $segments) {
        if ($seg.Count -ge 2) { [void]$sb.Append("<polyline class='ln' points='$($seg -join ' ')'/>") }
        else { $xy = $seg[0] -split ','; [void]$sb.Append("<circle class='pt' cx='$($xy[0])' cy='$($xy[1])' r='3'/>") }
    }
    if ($lastScored) { [void]$sb.Append("<circle class='pt now' cx='$($lastX.ToString($fmt, $script:Invariant))' cy='$($lastY.ToString($fmt, $script:Invariant))' r='3'/>") }
    [void]$sb.Append('</svg>')
    return $sb.ToString()
}

# A count cell: the number, or "n/a" with the words "Not recorded" for a screen reader, so a value the run summary does not hold is never shown as 0.
function Get-CountCell {
    param($Value, [string]$ExtraHtml = '')
    if ($null -eq $Value) { return "<td class='num nr'><span aria-hidden='true'>n/a</span><span class='sr'>Not recorded</span></td>" }
    return "<td class='num'>$([int]$Value)$ExtraHtml</td>"
}

function Get-RunCellHtml {
    param($Row)
    $parts = [System.Collections.Generic.List[string]]::new()
    if ($Row.RunDate) {
        $parts.Add("<span><time datetime='$(Format-Html $Row.RunDate)'>$(Format-Html $Row.RunDate.Substring(0, 10))</time></span>")
        if ($Row.Stale) { $parts.Add("<span><span class='chip s-Warning'>Stale: $(Get-PluralText ([int]$Row.AgeDays) 'day') old</span></span>") }
        else { $parts.Add("<span class='dim'>$(Get-PluralText ([int]$Row.AgeDays) 'day') old</span>") }
        $detail = @($Row.ScriptVersion, $(if ($Row.Profile) { "$($Row.Profile) profile" } else { '' })) | Where-Object { $_ }
        if (@($detail).Count -gt 0) { $parts.Add("<span class='dim'>$(Format-Html ($detail -join ', '))</span>") }
    }
    if ($Row.LastAttempt) {
        $when = if ($Row.LastAttemptDate) { $Row.LastAttemptDate.Substring(0, 10) } else { '' }
        if ($Row.LastAttemptFailed) { $parts.Add("<span><span class='chip s-Fail'>Last attempt: $(Format-Html $Row.LastAttempt)</span></span>") }
        else { $parts.Add("<span class='dim'>Last attempt: $(Format-Html $Row.LastAttempt)</span>") }
        if ($when) { $parts.Add("<span class='dim'>on $(Format-Html $when)</span>") }
    }
    $shown = @($Row.Notes | Select-Object -First 2)
    foreach ($note in $shown) { $parts.Add("<span class='dim'>$(Format-Html $note)</span>") }
    if ($Row.Notes.Count -gt 2) { $parts.Add("<span class='dim'>and $($Row.Notes.Count - 2) more $(if ($Row.Notes.Count - 2 -eq 1) { 'note' } else { 'notes' }) in portfolio.json</span>") }
    if ($parts.Count -eq 0) { return "<td class='run nr'>n/a</td>" }
    return "<td class='run'>$($parts -join '')</td>"
}

function Get-RowHtml {
    param($Row)
    $name = if ($Row.Customer) { "<span class='cn'>$(Format-Html $Row.Customer)</span>" } else { "<span class='cn dim'>No customer name</span>" }
    $id = if ($Row.TenantShort) { "<span class='tid' title='$(Format-Html $Row.TenantId)'>$(Format-Html $Row.TenantShort)</span>" } else { '' }
    $score = if ($null -ne $Row.Score) { "<b>$([int]$Row.Score)</b>" } else { '' }
    $links = [System.Collections.Generic.List[string]]::new()
    foreach ($pair in @(@('ReportLink', 'Report'), @('ExecutiveOverviewLink', 'Executive overview'), @('DriftReportLink', 'Drift report'))) {
        $href = [string]$Row.($pair[0])
        if ($href) { $links.Add("<a href='$(Format-Html $href)'>$(Format-Html $pair[1])</a>") }
    }
    $separator = "<span class='sr'>, </span><br>"
    $reports = if ($links.Count -gt 0) { "<td class='rep'>$($links -join $separator)</td>" } else { "<td class='rep nr'>No links</td>" }
    $isTenant = ($Row.Kind -eq 'Tenant')
    # The change chip sits under the score history, so "which got better or worse" reads in one place.
    $trend = if ($isTenant) { "<td class='tr'>$(Get-SparklineHtml $Row.History)<span class='blk'>$(Get-ChangeHtml $Row)</span></td>" } else { "<td class='nr'>n/a</td>" }
    $fixes = [System.Collections.Generic.List[string]]::new()
    if ($null -ne $Row.UrgentFixes) { $fixes.Add("<span class='blk dim'>$([int]$Row.UrgentFixes) urgent</span>") }
    if ($null -ne $Row.HighRiskFixes) { $fixes.Add("<span class='blk dim'>$([int]$Row.HighRiskFixes) high-risk</span>") }
    if ($fixes.Count -eq 0 -and $isTenant -and $Row.RiskLevel -ne 'Unrated') { $fixes.Add("<span class='blk dim'>Fix counts not recorded</span>") }
    $notVerified = if ($null -eq $Row.NotVerified) { Get-CountCell $null } else {
        $extra = if ($null -ne $Row.NotVerifiedCriticalHigh) { "<span class='blk dim'>$([int]$Row.NotVerifiedCriticalHigh) Critical or High</span>" } else { '' }
        "<td class='num nv'>$([int]$Row.NotVerified)$extra</td>"
    }
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append('<tr>')
    [void]$sb.Append("<td class='num'>$([int]$Row.Rank)</td>")
    [void]$sb.Append("<th scope='row' class='tn'>$name$id</th>")
    [void]$sb.Append("<td>$(Get-OutcomeHtml $Row)</td>")
    [void]$sb.Append("<td class='sc'>$score$(Get-BandHtml $Row)</td>")
    [void]$sb.Append($trend)
    [void]$sb.Append("<td>$(Get-RiskHtml $Row)$($fixes -join '')</td>")
    [void]$sb.Append($notVerified)
    [void]$sb.Append((Get-CountCell $Row.AcceptedRisks))
    [void]$sb.Append((Get-RunCellHtml $Row))
    [void]$sb.Append($reports)
    [void]$sb.Append('</tr>')
    return $sb.ToString()
}

# One number with its label and, when a rule judged it, the state as a glyph and a word (the report's tiles), so the state never rests on color.
function Get-TileHtml {
    param([string]$Value, [string]$Label, [string]$State = '', [string]$Detail = '')
    $word = switch ($State) { 'good' { 'OK' } 'warn' { 'Watch' } 'bad' { 'Needs action' } default { '' } }
    $stateHtml = if ($word) { "<i class='ts $State'>$word</i>" } else { '' }
    $detailHtml = if ($Detail) { "<small>$(Format-Html $Detail)</small>" } else { '' }
    return "<li class='tile'><b>$(Format-Html $Value)</b><span>$(Format-Html $Label)</span>$stateHtml$detailHtml</li>"
}

function Get-StateFor {
    param([int]$Count, [string]$WhenOpen)
    if ($Count -eq 0) { return 'good' }
    return $WhenOpen
}

# The one sentence that answers "how is the portfolio doing", with every plural worked out.
function Get-PortfolioLead {
    param($Total)
    $t = [int]$Total.Tenants
    if ($t -eq 0) { return 'No tenant was found.' }
    $parts = [System.Collections.Generic.List[string]]::new()
    if ($Total.Rated -gt 0) {
        $c = [int]$Total.CriticalOrHigh
        $verb = if ($c -eq 1 -or $Total.Rated -eq 1) { 'is' } else { 'are' }
        $parts.Add("$c of $(Get-PluralText $Total.Rated 'rated tenant') $verb at Critical or High risk.")
    }
    else { $parts.Add('No tenant is rated yet.') }
    $notes = [System.Collections.Generic.List[string]]::new()
    if ($Total.Stale -gt 0) { $notes.Add("$(Get-PluralText $Total.Stale 'run') $(if ($Total.Stale -eq 1) { 'is' } else { 'are' }) stale") }
    if ($Total.Incomplete -gt 0) { $notes.Add("$(Get-PluralText $Total.Incomplete 'run') $(if ($Total.Incomplete -eq 1) { 'is' } else { 'are' }) incomplete") }
    if ($Total.FailedOrNotReliable -gt 0) { $notes.Add("$(Get-PluralText $Total.FailedOrNotReliable 'tenant') $(if ($Total.FailedOrNotReliable -eq 1) { 'has' } else { 'have' }) no usable result (failed, not reliable or no run)") }
    if ($Total.CouldNotRead -gt 0) { $notes.Add("$(Get-PluralText $Total.CouldNotRead 'run folder') could not be read") }
    if ($notes.Count -gt 0) {
        $joined = (@($notes) -join '; ') + '.'
        $parts.Add($joined.Substring(0, 1).ToUpperInvariant() + $joined.Substring(1))
    }
    return ($parts -join ' ')
}

function Get-HowToReadHtml {
    $items = @(
        @('Rank', 'Worst first. A run folder that could not be read, a tenant with no run, a failed run, a run that is not reliable and a tenant that was not rated come before the rated tenants. Rated tenants follow by risk level (Critical first), then urgent fixes, high-risk fixes and the lowest maturity score.'),
        @('Outcome', 'How far to trust the newest run. OK; Incomplete (Critical or High checks could not be verified, or a scan limit cut a step short); Failed (most calls failed, so there is no score); Not reliable (the inventory was empty or refused); Not recorded (an older run summary without an outcome); No run (the runner tried and no run folder exists); Could not read (run-summary.json cannot be read).'),
        @('Maturity', 'The overall score of the newest run, 0 to 100, with its band: At risk below 40, Developing 40 to 69, Established 70 to 89, Leading 90 and above. A Critical gap keeps the band at Developing. Not rated means too few checks returned a result, or the run failed or is not reliable.'),
        @('Change and history', 'The line is the maturity score of up to the last 12 runs, oldest to newest, drawn to its own scale (never narrower than 30 points, so a small change shows; the faint lines mark 40 and 70 when they are in range). A run with no score leaves a gap, and the picture has the scores as its text. The chip under it is the change in points since the previous run of the same tenant (newest minus previous), when both runs have a score. A run made with a different script version or profile is not a like-for-like comparison, and the row says so.'),
        @('Risk and fixes', 'The overall risk level of the newest run and how many open fixes are urgent (Critical) or high risk (High), counted as the executive overview counts them.'),
        @('Not verified', 'Checks the review could not read. Not verified is never a pass. The second line says how many of them are Critical or High.'),
        @('Accepted risks', 'Gaps the customer accepted on purpose with an exceptions file. They are left out of the score.'),
        @('Run', 'The date of the newest run (UTC), its age, the script version and the profile. A run is Stale when it is older than the limit named under the table. Last attempt appears when the runner of this script tried a tenant after its newest run and the attempt did not finish.'),
        @('Reports', 'Links to the report, the executive overview and the drift report of the newest run, when the files exist. The links are relative, so they work while this page and the run folders keep their layout.')
    )
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("<dl class='how'>")
    foreach ($i in $items) { [void]$sb.Append("<dt>$(Format-Html $i[0])</dt><dd>$(Format-Html $i[1])</dd>") }
    [void]$sb.Append('</dl>')
    return $sb.ToString()
}

function Get-PortfolioHtml {
    param($Rows, $Shown, $Total, [bool]$Redacted)
    $css = (Get-PortfolioCss).Replace("`r`n", "`n").Replace("`r", "`n")
    $csp = "default-src 'none'; style-src '$(Get-StyleHash $css)'; base-uri 'none'; form-action 'none'"
    $generated = ([datetime]$script:Now).ToString("yyyy-MM-dd HH:mm 'UTC'", $script:Invariant)
    $pill = if ($Redacted) { "<span class='pill red'>Redacted</span>" } else { "<span class='pill'>Confidential</span>" }
    $notice = if ($Redacted) { "<div class='callout k-warn' role='note'><b>Redacted for sharing.</b> Customer names and tenant IDs are pseudonyms, and the outcome reasons, the folder names and the links to the run folders are left out. Read the files before you share them.</div>" }
    else { "<div class='callout' role='note'><b>Confidential.</b> This page names customers and tenants, and its links open the full reports. Keep it in an access-controlled place; use -Redact for a copy that leaves the organization.</div>" }
    $t = $Total
    $tiles = [System.Collections.Generic.List[string]]::new()
    $tiles.Add((Get-TileHtml ($t.Tenants.ToString('N0', $script:Invariant)) 'Tenants' '' "$(Get-PluralText $t.RunFolders 'run folder') read"))
    $tiles.Add((Get-TileHtml ($t.CriticalOrHigh.ToString('N0', $script:Invariant)) 'At Critical or High risk' (Get-StateFor $t.CriticalOrHigh 'bad') "of $(Get-PluralText $t.Rated 'rated tenant')"))
    $avg = if ($null -ne $t.AverageScore) { [string]$t.AverageScore } else { 'Not rated' }
    $tiles.Add((Get-TileHtml $avg 'Average maturity score' '' "$(Get-PluralText $t.Rated 'tenant') rated of $($t.Tenants)"))
    $tiles.Add((Get-TileHtml ($t.GotWorse.ToString('N0', $script:Invariant)) 'Got worse since the previous run' (Get-StateFor $t.GotWorse 'warn') "$($t.Improved) improved, $($t.Unchanged) unchanged"))
    $tiles.Add((Get-TileHtml ($t.Stale.ToString('N0', $script:Invariant)) "Runs older than $(Get-PluralText $t.StaleAfterDays 'day')" (Get-StateFor $t.Stale 'warn')))
    $tiles.Add((Get-TileHtml ($t.Incomplete.ToString('N0', $script:Invariant)) 'Incomplete runs' (Get-StateFor $t.Incomplete 'warn')))
    $tiles.Add((Get-TileHtml ($t.FailedOrNotReliable.ToString('N0', $script:Invariant)) 'Failed, not reliable or no run' (Get-StateFor $t.FailedOrNotReliable 'bad')))
    $tiles.Add((Get-TileHtml ($t.CouldNotRead.ToString('N0', $script:Invariant)) 'Run folders that could not be read' (Get-StateFor $t.CouldNotRead 'bad')))

    $head = [System.Text.StringBuilder]::new()
    [void]$head.Append("<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'><meta http-equiv=""Content-Security-Policy"" content=""$csp""><meta name='viewport' content='width=device-width,initial-scale=1'>")
    [void]$head.Append("<meta name='robots' content='noindex,nofollow'><meta name='referrer' content='no-referrer'><meta name='color-scheme' content='light dark'><title>Review portfolio - GOVerview</title><style>$css</style></head>")

    $body = [System.Text.StringBuilder]::new()
    [void]$body.Append("<body><a class='skip' href='#main'>Skip to the portfolio</a>")
    [void]$body.Append("<header class='hero'><div class='wrap'><p class='sub'><b>GOVerview</b> Power Platform and Copilot Studio governance review</p><h1>Review portfolio</h1>")
    [void]$body.Append("<p class='meta'><span><b>Generated</b> $(Format-Html $generated)</span><span><b>Tenants</b> $($t.Tenants)</span><span><b>Source</b> the newest run of each tenant</span>$pill</p></div></header>")
    [void]$body.Append("<main class='wrap' id='main' tabindex='-1'>")
    [void]$body.Append("<section class='panel' id='glance'><h2>Portfolio at a glance</h2><p class='lead'>$(Format-Html (Get-PortfolioLead $t))</p>$notice<ul class='tiles'>$($tiles -join '')</ul></section>")

    $rowList = @($Shown)
    $ordered = switch ($script:SortMode) { 'Customer' { 'by customer name' } 'Score' { 'by maturity score, lowest first' } 'Change' { 'by change, the biggest drop first' } 'Age' { 'by age, the oldest run first' } default { 'worst first' } }
    [void]$body.Append("<section class='panel' id='tenants'><h2>Tenants, $ordered</h2>")
    [void]$body.Append("<p class='lead'>The newest run of each tenant. The Rank column is always the worst-first rank. Select a link in Reports to open the full report of that run.</p>")
    if ($rowList.Count -lt @($Rows).Count) {
        [void]$body.Append("<p class='small' role='status'>Showing $($rowList.Count.ToString('N0', $script:Invariant)) of $(@($Rows).Count.ToString('N0', $script:Invariant)) rows (-TopN $($script:RowLimit)). Every row is in portfolio.csv and portfolio.json, and the totals above cover every tenant.</p>")
    }
    [void]$body.Append("<div class='tablewrap' role='region' aria-label='Tenants' tabindex='0'><table class='data'><caption class='sr'>The newest review of each tenant, $ordered</caption><thead><tr>")
    $headers = @(@('Rank', 'num'), @('Tenant', ''), @('Outcome', ''), @('Maturity', ''), @('Change and history', ''), @('Risk and fixes', ''), @('Not verified', 'num'), @('Accepted risks', 'num'), @('Run', ''), @('Reports', 'rep'))
    foreach ($h in $headers) { [void]$body.Append($(if ($h[1]) { "<th scope='col' class='$($h[1])'>$($h[0])</th>" } else { "<th scope='col'>$($h[0])</th>" })) }
    [void]$body.Append('</tr></thead><tbody>')
    foreach ($r in $rowList) { [void]$body.Append((Get-RowHtml $r)) }
    [void]$body.Append('</tbody></table></div>')
    [void]$body.Append("<p class='small'>Stale means the newest run is older than $(Get-PluralText $t.StaleAfterDays 'day') (-StaleAfterDays). Ages are counted from $(Format-Html $generated).")
    if ($t.FoldersNotListed -gt 0) { [void]$body.Append(" $(Get-PluralText $t.FoldersNotListed 'folder') could not be listed, so runs inside may be missing.") }
    [void]$body.Append('</p></section>')
    [void]$body.Append("<section class='panel' id='how'><h2>How to read this page</h2><p class='lead'>Every number comes from run-summary.json of a run. Nothing is checked again here, so a run is as old as its date, and a score from a different script version, profile or scan limit is not strictly comparable.</p>$(Get-HowToReadHtml)</section>")
    [void]$body.Append("</main><footer class='page'><div class='wrap'>Made by companions\Invoke-PPCSPortfolio.ps1 from run-summary.json files, with no network and no sign-in. Not an official Microsoft product. Findings are point-in-time guidance, not a guarantee.</div></footer></body></html>")
    return $head.ToString() + $body.ToString()
}

# ---------------------------------------------------------------- writing the files
# A file is written to a temporary name in its own folder and moved into place, so a reader never sees half a file. -WhatIf writes nothing.
function Write-PortfolioFile {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([string]$Dir, [string]$Name, [string]$Text, [bool]$Bom = $false)
    $dest = Join-Path $Dir $Name
    if (-not $PSCmdlet.ShouldProcess($dest, 'Write')) { return $false }
    $tmp = Join-Path $Dir ('.' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [System.IO.File]::WriteAllText($tmp, $Text, [System.Text.UTF8Encoding]::new($Bom))
        [System.IO.File]::Move($tmp, $dest, $true)
    }
    finally { if ([System.IO.File]::Exists($tmp)) { [System.IO.File]::Delete($tmp) } }
    return $true
}

# The map that undoes -Redact. It holds the real names and tenant IDs on purpose, so it is written outside the output folder. Entries of tenants that are not in this run are kept, so a number is
# never given to two tenants.
function Write-RedactionMap {
    param($Entry, [string]$File)
    $kept = [System.Collections.Generic.List[object]]::new()
    $current = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($e in $Entry) { [void]$current.Add([string]$e.Pseudonym) }
    if ([System.IO.File]::Exists($File)) {
        foreach ($old in @(Import-Csv -LiteralPath $File -Encoding UTF8)) {
            $p = [string]$old.Pseudonym
            if ($p -and -not $current.Contains($p) -and $p -notlike 'Unreadable run*') { $kept.Add([pscustomobject]@{ Pseudonym = $p; Original = [string]$old.Original; Kind = [string]$old.Kind }) }
        }
    }
    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append('"Pseudonym","Original","Kind"').Append("`r`n")
    foreach ($e in @($Entry) + @($kept)) {
        [void]$sb.Append((@($e.Pseudonym, $e.Original, $e.Kind | ForEach-Object { ConvertTo-CsvCellText ([string]$_) }) -join ',')).Append("`r`n")
    }
    $dir = [System.IO.Path]::GetDirectoryName($File)
    if (-not [System.IO.Directory]::Exists($dir)) { [void][System.IO.Directory]::CreateDirectory($dir) }
    return (Write-PortfolioFile $dir ([System.IO.Path]::GetFileName($File)) $sb.ToString() $true)
}

# Builds the three files from the rows. -Redact replaces the names first, then ranks, then sorts, so no real name decides an order.
function Write-PortfolioOutput {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param($Model, [string]$OutputDir)
    $rows = @($Model.Rows)
    $entries = @()
    if ($script:RedactOn) {
        $assigned = if ($script:MapFile) { Read-RedactionMap $script:MapFile } else { @{} }
        $entries = @(Protect-PortfolioRow $rows $assigned)
    }
    Resolve-PortfolioRank $rows
    $total = Get-PortfolioTotal $rows $Model.RunsFound $Model.FoldersNotListed
    $sorted = @(Get-SortedRow $rows $script:SortMode)
    $shown = if ($script:RowLimit -gt 0) { @($sorted | Select-Object -First $script:RowLimit) } else { $sorted }

    if (-not [System.IO.Directory]::Exists($OutputDir) -and $PSCmdlet.ShouldProcess($OutputDir, 'Create the output folder')) { [void][System.IO.Directory]::CreateDirectory($OutputDir) }
    $written = [System.Collections.Generic.List[string]]::new()
    if (Write-PortfolioFile $OutputDir 'portfolio.html' (Get-PortfolioHtml $sorted $shown $total $script:RedactOn) $false) { $written.Add('portfolio.html') }
    if (Write-PortfolioFile $OutputDir 'portfolio.csv' (Get-PortfolioCsv $sorted) $true) { $written.Add('portfolio.csv') }
    if (Write-PortfolioFile $OutputDir 'portfolio.json' (Get-PortfolioJson $sorted $total $script:RedactOn) $false) { $written.Add('portfolio.json') }
    if ($script:RedactOn -and $script:MapFile) {
        if (Write-RedactionMap $entries $script:MapFile) {
            Write-Warning 'The redaction map holds the real names and tenant IDs. Keep it private and outside any folder you share.'
        }
    }
    return [pscustomobject]@{ Rows = $sorted; Total = $total; Written = @($written) }
}

# ---------------------------------------------------------------- run mode: the tenant file
# The tenant file never holds a secret. A field that is named like a secret is refused whatever its value, a value that looks like a token, a key or a password is refused, and the message never
# repeats the value. Secrets reach a review through the environment of this process, which every review inherits.
$script:SecretName = [regex]::new('(?i)secret|passw|pwd|token|api[-_]?key|credential|bearer|private[-_]?key|^pat$', [System.Text.RegularExpressions.RegexOptions]::Compiled)
$script:SecretValue = @(
    [regex]::new('^eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(\.[A-Za-z0-9_-]*)?$'),
    [regex]::new('[A-Za-z0-9_.-]{3}[0-9]Q~[A-Za-z0-9_.~-]{20,}'),
    [regex]::new('^(Bearer|Basic)\s+\S{8,}', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase),
    [regex]::new('://[^/\s:@]+:[^/\s@]+@'),
    [regex]::new('[?&;](sig|access_token|client_secret|token|key|password|pwd)=[^&\s]{6,}', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase),
    [regex]::new('-----BEGIN [A-Z ]*PRIVATE KEY-----')
)
# Parameters that the runner sets for each tenant, or that belong to one tenant only, so they cannot be shared by a list of tenants.
$script:ControlledArgument = @('OutputPath', 'TenantId', 'CustomerName', 'OpenReport', 'BaselinePath', 'CheckpointPath', 'ResumeFrom', 'RedactionMapPath')
$script:EntryField = [System.Collections.Generic.HashSet[string]]::new([string[]]@('TenantId', 'CustomerName', 'Slug', 'OutputRoot', 'ReviewArguments', 'TimeoutMinutes', 'Enabled'), [System.StringComparer]::OrdinalIgnoreCase)
$script:DefaultField = [System.Collections.Generic.HashSet[string]]::new([string[]]@('ReviewArguments', 'TimeoutMinutes'), [System.StringComparer]::OrdinalIgnoreCase)
$script:SecretAdvice = 'The tenant file never holds a secret. Name the sign-in parameters that are not secret (for example -AuthMethod Certificate -ClientId <guid> -CertificateThumbprint <thumbprint>) and put a secret in an environment variable of the process that runs this script (PPCS_CLIENT_SECRET or PPCS_CERTIFICATE_PASSWORD), which every review inherits.'

# A long random-looking token (a key, a secret, a base64 blob): at least 32 characters of one word with lower case, upper case and digits. A GUID, a thumbprint, a path and a plain word are not.
function Test-OpaqueValue {
    param([string]$Text)
    if ($Text.Length -lt 32) { return $false }
    if ($Text -match '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$') { return $false }
    if ($Text -match '^([0-9a-fA-F]{40}|[0-9a-fA-F]{64})$') { return $false }
    if ($Text -notmatch '^[A-Za-z0-9+/=_~.-]+$') { return $false }
    return ($Text -cmatch '[a-z]' -and $Text -cmatch '[A-Z]' -and $Text -match '[0-9]')
}

function Test-SecretValue {
    param([string]$Text, [switch]$Argument)
    foreach ($p in $script:SecretValue) { if ($p.IsMatch($Text)) { return $true } }
    if ($Argument) { return (Test-OpaqueValue $Text) }
    return $false
}

# The CSV file holds the arguments in one cell: a JSON array, or words separated by spaces with double quotes around a word that holds spaces.
function ConvertTo-ArgumentList {
    param([string]$Text, [string]$Label, $Problems)
    $t = $Text.Trim()
    if (-not $t) { return @() }
    if ($t.StartsWith('[')) {
        try { return @(ConvertFrom-Json -InputObject $t -NoEnumerate | ForEach-Object { $_ }) }
        catch { $Problems.Add("${Label}: ReviewArguments is not a valid JSON array."); return @() }
    }
    $tokens = [System.Collections.Generic.List[string]]::new()
    $sb = [System.Text.StringBuilder]::new()
    $quoted = $false
    $has = $false
    foreach ($ch in $t.ToCharArray()) {
        if ($ch -eq [char]34) { $quoted = -not $quoted; $has = $true; continue }
        if (-not $quoted -and [char]::IsWhiteSpace($ch)) {
            if ($has) { $tokens.Add($sb.ToString()); [void]$sb.Clear(); $has = $false }
            continue
        }
        [void]$sb.Append($ch)
        $has = $true
    }
    if ($quoted) { $Problems.Add("${Label}: ReviewArguments has a double quote that is not closed."); return @() }
    if ($has) { $tokens.Add($sb.ToString()) }
    return $tokens.ToArray()
}

# Checks the extra parameters of one tenant. Returns the names it saw, so a parameter that is given twice (in the defaults and in the entry) is found.
function Test-ReviewArgument {
    param($Token, [string]$Label, $Problems)
    $names = [System.Collections.Generic.List[string]]::new()
    if ($null -eq $Token) { return $names.ToArray() }
    $i = 0
    foreach ($raw in @($Token)) {
        $i++
        if ($raw -isnot [string] -and $raw -isnot [int] -and $raw -isnot [long] -and $raw -isnot [double]) { $Problems.Add("${Label}: ReviewArguments item $i is not text."); continue }
        $t = [string]$raw
        if ($t.Length -eq 0) { $Problems.Add("${Label}: ReviewArguments item $i is empty."); continue }
        if ($t.Length -gt 2048) { $Problems.Add("${Label}: ReviewArguments item $i is longer than 2,048 characters."); continue }
        if ($script:UnsafeChar.IsMatch($t)) { $Problems.Add("${Label}: ReviewArguments item $i holds a control character."); continue }
        $m = [regex]::Match($t, '^-{1,2}([A-Za-z][A-Za-z0-9]*)(?::(.*))?$')
        if ($m.Success) {
            $name = $m.Groups[1].Value
            $names.Add($name.ToLowerInvariant())
            if ($script:SecretName.IsMatch($name)) { $Problems.Add("${Label}: the parameter -$name looks like a secret. $($script:SecretAdvice)"); continue }
            $controlled = $false
            foreach ($c in $script:ControlledArgument) {
                if ($c -ieq $name -or ($name.Length -ge 3 -and $name -ine 'Redact' -and $c.StartsWith($name, [System.StringComparison]::OrdinalIgnoreCase))) { $controlled = $true }
            }
            if ($controlled) { $Problems.Add("${Label}: -$name is not allowed in ReviewArguments. The runner sets -TenantId, -OutputPath and -CustomerName from the tenant entry, and -OpenReport, -BaselinePath, -CheckpointPath, -ResumeFrom and -RedactionMapPath belong to one tenant at a time.") }
            if ($m.Groups[2].Success -and (Test-SecretValue $m.Groups[2].Value -Argument)) { $Problems.Add("${Label}: the value of -$name looks like a secret (a token, a key or a password). $($script:SecretAdvice)") }
        }
        elseif ($t.StartsWith('-') -and $t -notmatch '^-[0-9]') { $Problems.Add("${Label}: ReviewArguments item $i is not a valid parameter name.") }
        elseif (Test-SecretValue $t -Argument) { $Problems.Add("${Label}: ReviewArguments item $i looks like a secret (a token, a key or a password). $($script:SecretAdvice)") }
    }
    return $names.ToArray()
}

# A folder name for a tenant: lower-case letters, digits and dashes, made from the customer name (or the tenant ID), never from raw tenant text.
function ConvertTo-Slug {
    param([string]$Text)
    $normal = $Text.Normalize([System.Text.NormalizationForm]::FormD)
    $sb = [System.Text.StringBuilder]::new()
    foreach ($ch in $normal.ToCharArray()) {
        if ([System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) { [void]$sb.Append($ch) }
    }
    $slug = ([regex]::Replace($sb.ToString().ToLowerInvariant(), '[^a-z0-9]+', '-')).Trim('-')
    if ($slug.Length -gt 40) { $slug = $slug.Substring(0, 40).TrimEnd('-') }
    return $slug
}

function Test-SlugText {
    param([string]$Slug)
    if ($Slug -notmatch '^[a-z0-9][a-z0-9-]{0,62}$') { return $false }
    # Windows reserves these names for devices, and a folder with one of them cannot be created.
    if ($Slug -match '^(con|prn|aux|nul|com[0-9]|lpt[0-9])$') { return $false }
    return $true
}

function ConvertTo-FieldTable {
    param($Object, [string]$Label, $Problems)
    $table = @{}
    foreach ($p in $Object.PSObject.Properties) {
        if ($table.ContainsKey($p.Name)) { $Problems.Add("${Label}: the field '$(ConvertTo-CleanText $p.Name 40)' is given twice."); continue }
        $table[$p.Name] = $p.Value
    }
    return $table
}

function Test-FieldName {
    param($Table, $Allowed, [string]$Label, [string]$AllowedText, $Problems)
    foreach ($name in @($Table.Keys)) {
        if ($Allowed.Contains($name)) { continue }
        $shown = ConvertTo-CleanText $name 40
        if ($script:SecretName.IsMatch($name)) { $Problems.Add("${Label}: the field '$shown' looks like a secret. $($script:SecretAdvice)") }
        else { $Problems.Add("${Label}: the field '$shown' is not known. The fields are $AllowedText.") }
    }
}

function ConvertTo-FlagValue {
    param($Value, [string]$Label, $Problems)
    if ($null -eq $Value -or "$Value" -eq '') { return $true }
    if ($Value -is [bool]) { return $Value }
    if ("$Value" -match '^(true|yes|y|1)$') { return $true }
    if ("$Value" -match '^(false|no|n|0)$') { return $false }
    $Problems.Add("${Label}: Enabled must be true or false.")
    return $true
}

function ConvertTo-TimeoutValue {
    param($Value, [string]$Label, $Problems)
    if ($null -eq $Value -or "$Value" -eq '') { return $null }
    $d = 0.0
    if (-not [double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float, $script:Invariant, [ref]$d) -or $d -lt 0.05 -or $d -gt 2880) {
        $Problems.Add("${Label}: TimeoutMinutes must be a number from 0.05 to 2880.")
        return $null
    }
    return $d
}

# Reads and checks the whole tenant file and returns the plan, or throws one error that lists every problem, so nothing starts on a half-valid file.
function Read-TenantPlan {
    param([string]$File, [string]$Root)
    $problems = [System.Collections.Generic.List[string]]::new()
    if (-not [System.IO.File]::Exists($File)) { throw (ConvertTo-UserError "The tenant file $File does not exist." 'Give the path of a tenants.json or tenants.csv file with -ConfigPath.') }
    if (([System.IO.FileInfo]::new($File)).Length -gt $script:MaxConfigBytes) { throw (ConvertTo-UserError "The tenant file $File is larger than 1 MB." 'A list of tenants is much smaller. Check that it is the right file.') }
    $extension = [System.IO.Path]::GetExtension($File).ToLowerInvariant()
    $defaults = @{}
    $entries = [System.Collections.Generic.List[object]]::new()
    if ($extension -eq '.json') {
        try { $items = @(ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($File)) -Depth 8) }
        catch { throw (ConvertTo-UserError "The tenant file $File is not valid JSON." 'Fix the file. It is an array of tenant objects, or an object with Tenants and optional Defaults.') }
        $list = $items
        # Every value is a PSObject to PowerShell, so a JSON object is told from a string or a number by its own type.
        if ($items.Count -eq 1 -and $items[0] -is [System.Management.Automation.PSCustomObject] -and ($items[0].PSObject.Properties.Name -contains 'Tenants' -or $items[0].PSObject.Properties.Name -contains 'Defaults')) {
            $top = ConvertTo-FieldTable $items[0] 'The tenant file' $problems
            $allowedTop = [System.Collections.Generic.HashSet[string]]::new([string[]]@('Defaults', 'Tenants'), [System.StringComparer]::OrdinalIgnoreCase)
            Test-FieldName $top $allowedTop 'The tenant file' 'Defaults and Tenants' $problems
            if ($top.ContainsKey('Defaults') -and $null -ne $top['Defaults']) {
                if ($top['Defaults'] -is [System.Management.Automation.PSCustomObject]) {
                    $defaults = ConvertTo-FieldTable $top['Defaults'] 'Defaults' $problems
                    Test-FieldName $defaults $script:DefaultField 'Defaults' 'ReviewArguments and TimeoutMinutes' $problems
                }
                else { $problems.Add('Defaults: must be an object with ReviewArguments and TimeoutMinutes.') }
            }
            if ($null -eq $top['Tenants']) { $problems.Add('The tenant file: Tenants (the array of tenants) is missing.'); $list = @() }
            else { $list = @($top['Tenants']) }
        }
        foreach ($item in $list) {
            if ($null -eq $item -or $item -isnot [System.Management.Automation.PSCustomObject]) { $problems.Add("Tenant $($entries.Count + 1): an entry must be an object."); $entries.Add(@{}); continue }
            $entries.Add((ConvertTo-FieldTable $item "Tenant $($entries.Count + 1)" $problems))
        }
    }
    elseif ($extension -eq '.csv') {
        try { $rows = @(Import-Csv -LiteralPath $File -Encoding UTF8) }
        catch { throw (ConvertTo-UserError "The tenant file $File is not a valid CSV file." 'The columns are TenantId, CustomerName, Slug, OutputRoot, ReviewArguments, TimeoutMinutes and Enabled.') }
        foreach ($row in $rows) { $entries.Add((ConvertTo-FieldTable $row "Tenant $($entries.Count + 1)" $problems)) }
    }
    else { throw (ConvertTo-UserError "The tenant file $File is not a .json or .csv file." 'Name the file tenants.json or tenants.csv.') }
    if ($entries.Count -eq 0 -and $problems.Count -eq 0) { throw (ConvertTo-UserError "The tenant file $File lists no tenant." 'Add at least one tenant with a TenantId.') }

    $defaultArgs = @()
    if ($defaults.ContainsKey('ReviewArguments')) {
        $defaultArgs = @(if ($defaults['ReviewArguments'] -is [string]) { ConvertTo-ArgumentList $defaults['ReviewArguments'] 'Defaults' $problems } else { $defaults['ReviewArguments'] })
    }
    $defaultNames = @(Test-ReviewArgument $defaultArgs 'Defaults' $problems)
    $defaultTimeout = if ($defaults.ContainsKey('TimeoutMinutes')) { ConvertTo-TimeoutValue $defaults['TimeoutMinutes'] 'Defaults' $problems } else { $null }

    # Explicit slugs are reserved first, so a slug made from a name never takes one that another entry asks for.
    $takenSlug = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $takenKey = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $takenFolder = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($e in $entries) { if ($e.ContainsKey('Slug') -and [string]$e['Slug'] -and (Test-SlugText ([string]$e['Slug']))) { [void]$takenSlug.Add([string]$e['Slug']) } }

    $plan = [System.Collections.Generic.List[object]]::new()
    $index = 0
    foreach ($e in $entries) {
        $index++
        $label = "Tenant $index"
        Test-FieldName $e $script:EntryField $label 'TenantId, CustomerName, Slug, OutputRoot, ReviewArguments, TimeoutMinutes and Enabled' $problems
        $tenantText = if ($e.ContainsKey('TenantId')) { ([string]$e['TenantId']).Trim() } else { '' }
        $key = ''
        if (-not $tenantText) { $problems.Add("${label}: TenantId is required (a domain such as contoso.onmicrosoft.com or a tenant ID, a GUID).") }
        else {
            $key = ConvertTo-TenantKey $tenantText
            if (-not $key) { $problems.Add("${label}: TenantId takes a domain such as contoso.onmicrosoft.com or a tenant ID (a GUID), not an e-mail address, a URL or other text.") }
            elseif (Test-SecretValue $tenantText) { $problems.Add("${label}: TenantId looks like a secret. $($script:SecretAdvice)") }
            elseif (-not $takenKey.Add($key)) { $problems.Add("${label}: TenantId is listed twice.") }
        }
        $customer = if ($e.ContainsKey('CustomerName')) { ConvertTo-CleanText $e['CustomerName'] 200 } else { '' }
        if ($customer -and (Test-SecretValue $customer)) { $problems.Add("${label}: CustomerName looks like a secret. $($script:SecretAdvice)") }

        $slug = if ($e.ContainsKey('Slug')) { ([string]$e['Slug']).Trim() } else { '' }
        if ($slug) {
            if (-not (Test-SlugText $slug)) { $problems.Add("${label}: Slug takes lower-case letters, digits and dashes (up to 63 characters, starting with a letter or digit), and not a device name such as con or nul.") }
        }
        else {
            $base = ConvertTo-Slug $(if ($customer) { $customer } else { $tenantText })
            if (-not $base -or -not (Test-SlugText $base)) { $base = 'tenant' }
            $slug = $base
            $n = 1
            while ($takenSlug.Contains($slug)) { $n++; $slug = "$base-$n" }
            [void]$takenSlug.Add($slug)
        }

        $folder = ''
        $rootGiven = $false
        if ($e.ContainsKey('OutputRoot') -and [string]$e['OutputRoot']) {
            $given = ([string]$e['OutputRoot']).Trim()
            if ($script:UnsafeChar.IsMatch($given)) { $problems.Add("${label}: OutputRoot holds a control character.") }
            elseif (Test-SecretValue $given) { $problems.Add("${label}: OutputRoot looks like a secret. $($script:SecretAdvice)") }
            else { $folder = Resolve-FullPath $given -Lenient; $rootGiven = $true }
        }
        elseif ($slug -and (Test-SlugText $slug)) { $folder = Join-Path $Root $slug }
        if ($folder) {
            if (-not $takenFolder.Add($folder)) { $problems.Add("${label}: its folder is the folder of another tenant, so their runs would be mixed. Give each tenant its own Slug or OutputRoot.") }
            elseif ([System.IO.File]::Exists($folder)) { $problems.Add("${label}: its folder is a file.") }
        }

        # An array that is the result of an if expression would be unrolled, and a one-item array would become a string, so the value is assigned plainly.
        $argumentValue = @()
        if ($e.ContainsKey('ReviewArguments')) { $argumentValue = $e['ReviewArguments'] }
        $entryArgs = @(if ($argumentValue -is [string]) { ConvertTo-ArgumentList $argumentValue $label $problems } else { $argumentValue })
        $entryNames = @(Test-ReviewArgument $entryArgs $label $problems)
        foreach ($dn in $defaultNames) { if ($entryNames -contains $dn) { $problems.Add("${label}: -$dn is given in Defaults and in the entry. Give it once.") } }
        $seen = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($nm in $entryNames) { if (-not $seen.Add($nm)) { $problems.Add("${label}: -$nm is given twice.") } }

        $timeout = if ($e.ContainsKey('TimeoutMinutes')) { ConvertTo-TimeoutValue $e['TimeoutMinutes'] $label $problems } else { $null }
        if ($null -eq $timeout) { $timeout = $defaultTimeout }
        if ($null -eq $timeout) { $timeout = $script:DefaultTimeoutMinutes }
        $enabled = if ($e.ContainsKey('Enabled')) { ConvertTo-FlagValue $e['Enabled'] $label $problems } else { $true }
        # A tenant that is switched off may name a drive that is not here now; one that will run may not.
        if ($enabled -and $rootGiven -and -not (Test-DriveAvailable $folder)) { $problems.Add("${label}: OutputRoot is on a drive that does not exist on this computer.") }

        $plan.Add([pscustomobject]@{
                Index = $index; Slug = $slug; TenantId = $tenantText; TenantKey = $key; Customer = $customer; Folder = $folder; OutputRootGiven = $rootGiven
                Arguments = [string[]]@(@($defaultArgs | ForEach-Object { [string]$_ }) + @($entryArgs | ForEach-Object { [string]$_ })); TimeoutMinutes = [double]$timeout; Enabled = $enabled
            })
    }
    if ($problems.Count -gt 0) {
        $shown = @($problems | Select-Object -First 30)
        $more = if ($problems.Count -gt 30) { "`n  ... and $($problems.Count - 30) more." } else { '' }
        throw (ConvertTo-UserError "The tenant file has $(Get-PluralText $problems.Count 'problem'), so nothing was started:`n  - $($shown -join "`n  - ")$more" 'Fix the file and run again. Use -WhatIf to see the plan without starting anything.')
    }
    return $plan.ToArray()
}

# ---------------------------------------------------------------- run mode: starting the reviews
# The reviews run in the PowerShell 7 that runs this script: its own executable, never the name powershell. When this process is not pwsh (a host that embeds PowerShell), the pwsh in $PSHOME is used.
function Get-ReviewHost {
    $exe = $null
    try { $exe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName } catch { Write-Verbose "The executable of this process could not be read: $($_.Exception.Message)" }
    if ($exe -and [System.IO.Path]::GetFileNameWithoutExtension($exe) -ieq 'pwsh') { return $exe }
    $candidate = Join-Path $PSHOME $(if ($IsWindows) { 'pwsh.exe' } else { 'pwsh' })
    if ([System.IO.File]::Exists($candidate)) { return $candidate }
    throw (ConvertTo-UserError 'PowerShell 7 (pwsh) could not be found from this process.' 'Start this script with pwsh.')
}

function Format-Argument {
    param([string]$Text)
    if ($Text.Length -eq 0 -or $Text -match '[\s"]') { return '"' + $Text.Replace('"', '\"') + '"' }
    return $Text
}

function Format-Duration {
    param([int]$Seconds)
    if ($Seconds -ge 60) { return ('{0} min {1:D2} s' -f [math]::Floor($Seconds / 60), ($Seconds % 60)) }
    return "$Seconds s"
}

# The arguments of one review: the runner sets the tenant, the output folder and the customer name; everything else is the entry's own list, which was checked to hold no secret.
function Get-ReviewArgumentList {
    param($Entry, [string]$ReviewScript, [string]$RunDir)
    $list = [System.Collections.Generic.List[string]]::new()
    foreach ($a in @('-NoProfile', '-NonInteractive', '-File', $ReviewScript, '-TenantId', $Entry.TenantId, '-OutputPath', $RunDir)) { $list.Add([string]$a) }
    if ($Entry.Customer) { $list.Add('-CustomerName'); $list.Add([string]$Entry.Customer) }
    foreach ($a in $Entry.Arguments) { $list.Add([string]$a) }
    return $list.ToArray()
}

function Write-Plan {
    param($Plan, [string]$ReviewScript, [string]$LogDir, [string]$Exe)
    $enabled = @($Plan | Where-Object { $_.Enabled })
    Write-Status "Plan: $(Get-PluralText $enabled.Count 'review') for $(Get-PluralText @($Plan).Count 'tenant'), $(Get-PluralText $script:ParallelLimit 'at a time' 'at a time'). Logs go to $LogDir (they are not redacted)."
    foreach ($p in $Plan) {
        $state = if ($p.Enabled) { '' } else { ' (disabled: Enabled is false)' }
        Write-Status "  [$($p.Index)] $($p.Slug)$state"
        Write-Status "      Folder:  $($p.Folder)"
        if ($p.Enabled) {
            $arguments = Get-ReviewArgumentList $p $ReviewScript (Join-Path $p.Folder 'PPCS-Review-<timestamp>')
            Write-Status "      Command: $(Format-Argument $Exe) $((@($arguments) | ForEach-Object { Format-Argument $_ }) -join ' ')"
            Write-Status "      Timeout: $($p.TimeoutMinutes.ToString('0.##', $script:Invariant)) minutes"
        }
    }
}

function Write-JobLog {
    param($Job, [string]$Line)
    if ($null -eq $Job.Log) { return }
    if ($Job.LogBytes -gt $script:MaxLogBytes) {
        if (-not $Job.LogCapped) {
            $Job.Log.WriteLine("[The log is cut here: it passed $([int]($script:MaxLogBytes / 1MB)) MB. The review keeps running and the rest of its output is dropped.]")
            $Job.LogCapped = $true
        }
        return
    }
    $Job.Log.WriteLine($Line)
    $Job.LogBytes += ($Line.Length + 2)
}

# Starts one review in its own pwsh -NoProfile -NonInteractive -File process, with output and errors redirected to a log file in the _logs folder. The process gets no input (its standard input is
# closed at once), so a question cannot stop it, and it does not inherit PPCS_DOTSOURCE (a review started with it set would only load its functions).
function Invoke-ReviewProcess {
    param($Entry, [string]$ReviewScript, [string]$Exe, [string]$LogDir)
    $stamp = [datetime]::Now.ToString('yyyyMMdd-HHmmss', $script:Invariant)
    $job = [pscustomobject]@{
        Entry = $Entry; Process = $null; Streams = @(); Log = $null; LogPath = ''; LogBytes = [long]0; LogCapped = $false; Started = [datetime]::UtcNow
        TimedOut = $false; ExitedAt = $null; RunDir = ''; StartError = ''
    }
    try {
        [void][System.IO.Directory]::CreateDirectory($Entry.Folder)
        $runDir = Join-Path $Entry.Folder "PPCS-Review-$stamp"
        $suffix = 1
        while ([System.IO.Directory]::Exists($runDir)) { $suffix++; $runDir = Join-Path $Entry.Folder "PPCS-Review-$stamp-$suffix" }
        $logPath = Join-Path $LogDir "$($Entry.Slug)-$stamp.log"
        $suffix = 1
        while ([System.IO.File]::Exists($logPath)) { $suffix++; $logPath = Join-Path $LogDir "$($Entry.Slug)-$stamp-$suffix.log" }
        $job.RunDir = $runDir
        $job.LogPath = $logPath
        $job.Log = [System.IO.StreamWriter]::new($logPath, $false, [System.Text.UTF8Encoding]::new($false))
        $job.Log.AutoFlush = $true
        $arguments = Get-ReviewArgumentList $Entry $ReviewScript $runDir
        Write-JobLog $job 'Portfolio runner log. It is NOT redacted: it holds what the review printed (the signed-in account, the tenant and finding titles). Keep it private and do not publish it.'
        Write-JobLog $job "Tenant folder: $($Entry.Slug)"
        Write-JobLog $job "Started (UTC): $(Format-IsoDate $job.Started)"
        Write-JobLog $job "Command: $(Format-Argument $Exe) $((@($arguments) | ForEach-Object { Format-Argument $_ }) -join ' ')"
        Write-JobLog $job "Timeout: $($Entry.TimeoutMinutes.ToString('0.##', $script:Invariant)) minutes"
        Write-JobLog $job '----'

        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $Exe
        foreach ($a in $arguments) { $psi.ArgumentList.Add($a) }
        $psi.WorkingDirectory = $Entry.Folder
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardInput = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
        $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
        [void]$psi.Environment.Remove('PPCS_DOTSOURCE')
        $proc = [System.Diagnostics.Process]::new()
        $proc.StartInfo = $psi
        [void]$proc.Start()
        $proc.StandardInput.Close()
        $job.Process = $proc
        $job.Started = [datetime]::UtcNow
        $job.Streams = @(
            [pscustomobject]@{ Reader = $proc.StandardOutput; Task = $proc.StandardOutput.ReadLineAsync(); Done = $false; Prefix = '' }
            [pscustomobject]@{ Reader = $proc.StandardError; Task = $proc.StandardError.ReadLineAsync(); Done = $false; Prefix = '[stderr] ' }
        )
    }
    catch {
        $job.StartError = "The review could not be started: $($_.Exception.Message)"
        Write-JobLog $job $job.StartError
    }
    return $job
}

# Copies what the review printed to its log, line by line, on this thread (nothing else writes the log, so lines never mix).
function Read-ReviewOutput {
    param($Job)
    foreach ($s in $Job.Streams) {
        $count = 0
        while (-not $s.Done -and $s.Task.IsCompleted -and $count -lt 2000) {
            $count++
            try { $line = $s.Task.Result } catch { Write-Verbose "A stream of a review ended with an error: $($_.Exception.Message)"; $s.Done = $true; break }
            if ($null -eq $line) { $s.Done = $true; break }
            Write-JobLog $Job ($s.Prefix + $line)
            try { $s.Task = $s.Reader.ReadLineAsync() } catch { Write-Verbose "A stream of a review could not be read again: $($_.Exception.Message)"; $s.Done = $true }
        }
    }
}

# What this run mode knew about its last try at a tenant, for the next aggregate (which may run on its own): last-attempt.json in the tenant folder. It holds no secret and no output of the review.
function Write-Attempt {
    param($Record)
    $e = $Record.Entry
    $doc = [ordered]@{
        SchemaVersion = 1; TenantId = $e.TenantId; CustomerName = $e.Customer; Slug = $e.Slug
        StartedAt = (Format-IsoDate $Record.Started); FinishedAt = (Format-IsoDate $Record.Finished); ExitCode = $Record.ExitCode; Result = $Record.Result
        RunFolder = $Record.RunFolder; Log = $Record.Log; DurationSeconds = $Record.Seconds
    }
    try { [void](Write-PortfolioFile $e.Folder $script:AttemptName (ConvertTo-Json -InputObject $doc) $false) }
    catch { Write-Warning "The attempt of $($e.Slug) could not be saved: $($_.Exception.Message)" }
}

function Complete-ReviewJob {
    param($Job)
    $proc = $Job.Process
    $code = $null
    if ($null -ne $proc) {
        [void]$proc.WaitForExit(5000)
        if ($proc.HasExited) { $code = $proc.ExitCode }
    }
    # The review exits with 0 (finished), 2 (the -FailOn gate found gaps) or 3 (the tenant could not be rated) after it has written its run folder; any other code is a failure.
    $result = 'Failed'
    if ($Job.StartError) { $result = 'Not started' }
    elseif ($Job.TimedOut) { $result = 'Timed out' }
    elseif ($null -ne $code -and ($code -eq 0 -or $code -eq 2 -or $code -eq 3)) { $result = 'Finished' }
    $finished = [datetime]::UtcNow
    $seconds = [int][math]::Round(($finished - $Job.Started).TotalSeconds)
    Write-JobLog $Job '----'
    Write-JobLog $Job "Finished (UTC): $(Format-IsoDate $finished). Exit code: $(if ($null -ne $code) { $code } else { 'none' }). Result: $result. Duration: $seconds s."
    if ($null -ne $Job.Log) { $Job.Log.Dispose() }
    if ($null -ne $proc) { $proc.Dispose() }
    $record = [pscustomobject]@{
        Entry = $Job.Entry; Result = $result; ExitCode = $code; Seconds = $seconds; Started = $Job.Started; Finished = $finished
        Log = $(if ($Job.LogPath) { [System.IO.Path]::GetFileName($Job.LogPath) } else { '' }); RunFolder = $(if ($Job.RunDir) { [System.IO.Path]::GetFileName($Job.RunDir) } else { '' }); Message = $Job.StartError
    }
    if ($Job.RunDir) { Write-Attempt $record }
    return $record
}

function Get-ResultLine {
    param($Record, [int]$Done, [int]$Total)
    $slug = $Record.Entry.Slug
    $time = Format-Duration $Record.Seconds
    switch ($Record.Result) {
        'Finished' {
            $note = switch ($Record.ExitCode) { 2 { ' (the -FailOn gate found open gaps)' } 3 { ' (the tenant could not be rated)' } default { '' } }
            return "[$Done/$Total] ${slug}: finished, exit code $($Record.ExitCode)$note, $time."
        }
        'Failed' { return "[$Done/$Total] ${slug}: FAILED, exit code $($Record.ExitCode), after $time. The log in the _logs folder says why." }
        'Timed out' { return "[$Done/$Total] ${slug}: TIMED OUT after $time. The review and everything it started were stopped." }
        default { return "[$Done/$Total] ${slug}: NOT STARTED. $($Record.Message)" }
    }
}

# Runs the reviews, at most -MaxParallel at a time, on this thread: it starts a review when a slot is free, copies the output of every running review to its log, stops a review that is over its
# timeout (the whole process tree), and carries on when one fails.
function Invoke-TenantRunSet {
    param($Plan, [string]$ReviewScript, [string]$Exe, [string]$LogDir)
    $queue = [System.Collections.Generic.Queue[object]]::new()
    foreach ($p in $Plan) {
        if ($p.Enabled) { $queue.Enqueue($p) } else { Write-Status "[$($p.Index)] $($p.Slug): skipped, Enabled is false." }
    }
    $total = $queue.Count
    $running = [System.Collections.Generic.List[object]]::new()
    $results = [System.Collections.Generic.List[object]]::new()
    while ($queue.Count -gt 0 -or $running.Count -gt 0) {
        while ($queue.Count -gt 0 -and $running.Count -lt $script:ParallelLimit) {
            $entry = $queue.Dequeue()
            Write-Status "Starting $($entry.Slug) ($($results.Count + $running.Count + 1) of $total)..."
            $job = Invoke-ReviewProcess $entry $ReviewScript $Exe $LogDir
            if ($job.StartError) {
                $record = Complete-ReviewJob $job
                $results.Add($record)
                Write-Status (Get-ResultLine $record $results.Count $total)
            }
            else { $running.Add($job) }
        }
        foreach ($job in @($running)) {
            Read-ReviewOutput $job
            $elapsedMinutes = ([datetime]::UtcNow - $job.Started).TotalMinutes
            if (-not $job.TimedOut -and $elapsedMinutes -gt $job.Entry.TimeoutMinutes) {
                $job.TimedOut = $true
                Write-JobLog $job "[The portfolio runner stopped this review after $($job.Entry.TimeoutMinutes.ToString('0.##', $script:Invariant)) minutes, the timeout.]"
                try { $job.Process.Kill($true) } catch { Write-Verbose "The review could not be stopped: $($_.Exception.Message)" }
            }
            if ($job.Process.HasExited) {
                if ($null -eq $job.ExitedAt) { $job.ExitedAt = [datetime]::UtcNow }
                $drained = (@($job.Streams | Where-Object { -not $_.Done }).Count -eq 0)
                # A process that the review started can hold the pipes open after the review ends, so the output is waited for a few seconds only.
                if ($drained -or ([datetime]::UtcNow - $job.ExitedAt).TotalSeconds -gt 5) {
                    $record = Complete-ReviewJob $job
                    [void]$running.Remove($job)
                    $results.Add($record)
                    Write-Status (Get-ResultLine $record $results.Count $total)
                }
            }
        }
        if ($running.Count -gt 0) { Start-Sleep -Milliseconds 100 }
    }
    return $results.ToArray()
}

# ---------------------------------------------------------------- the run
function Test-DriveAvailable {
    # A path on a drive letter that does not exist on this computer cannot be used. A share is not tested: reaching one can take a long time.
    param([string]$Path)
    $m = [regex]::Match($Path, '^([A-Za-z]):[\\/]')
    if (-not $m.Success) { return $true }
    return [System.IO.Directory]::Exists($m.Groups[1].Value + ':\')
}

function Resolve-FullPath {
    param([string]$Text, [switch]$Lenient)
    $clean = $Text.Trim().Trim([char]34)
    try { $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($clean) }
    catch {
        # PowerShell refuses a path on a drive that it does not know; the drive is checked below, where a refusal can say so.
        if (-not [System.IO.Path]::IsPathRooted($clean)) { throw (ConvertTo-UserError "The path $clean cannot be used: $($_.Exception.Message)" 'Check the spelling of the path.') }
        $full = [System.IO.Path]::GetFullPath($clean)
    }
    $full = $full.TrimEnd('\', '/')
    if (-not $Lenient -and -not (Test-DriveAvailable $full)) { throw (ConvertTo-UserError "The path $full is on a drive that does not exist on this computer." 'Check the drive letter, or give a path on another drive.') }
    return $full
}

function Get-PortfolioSummaryLine {
    param($Total)
    $average = if ($null -ne $Total.AverageScore) { "average maturity $($Total.AverageScore) ($($Total.Rated) rated)" } else { 'no tenant rated' }
    return ("Portfolio: $(Get-PluralText $Total.Tenants 'tenant'), $($Total.CriticalOrHigh) at Critical or High risk, $($Total.Stale) stale, $($Total.Incomplete) incomplete, " +
        "$($Total.FailedOrNotReliable) failed, not reliable or without a run, $($Total.CouldNotRead) run $(if ($Total.CouldNotRead -eq 1) { 'folder' } else { 'folders' }) could not be read; $average; $($Total.GotWorse) got worse, $($Total.Improved) improved.")
}

function Invoke-PortfolioMain {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()
    $roots = [System.Collections.Generic.List[string]]::new()
    foreach ($p in $script:PathParameter) {
        foreach ($piece in ([string]$p -split ';')) { if ($piece.Trim().Trim([char]34)) { $roots.Add((Resolve-FullPath $piece)) } }
    }
    if ($roots.Count -eq 0) { throw (ConvertTo-UserError '-Path is required.' 'Give the folder that holds the review runs, for example -Path D:\ppcs.') }
    $runMode = [bool]$script:ConfigParameter
    $out = if ($script:OutputParameter) { Resolve-FullPath $script:OutputParameter } else { $roots[0] }
    if ([System.IO.File]::Exists($out)) { throw (ConvertTo-UserError "The output path $out is a file." 'Give a folder with -OutputPath.') }
    if ([System.IO.File]::Exists((Join-Path $out $script:SummaryName))) { throw (ConvertTo-UserError "The output path $out is a review run folder." 'Give another folder with -OutputPath. The portfolio files do not belong in a run folder.') }

    $script:MapFile = ''
    if ($script:MapParameter) {
        if (-not $script:RedactOn) { Write-Warning '-RedactionMapPath is ignored without -Redact.' }
        else {
            $map = Resolve-FullPath $script:MapParameter
            if ([System.IO.Directory]::Exists($map)) { throw (ConvertTo-UserError "The redaction map path $map is a folder." 'Give a file name, for example D:\private\portfolio-map.csv.') }
            if ([System.IO.Path]::GetRelativePath($out, $map) -notmatch '^\.\.([\\/]|$)' -and -not [System.IO.Path]::IsPathRooted([System.IO.Path]::GetRelativePath($out, $map))) {
                throw (ConvertTo-UserError "The redaction map $map is inside the output folder, which is the part you share." 'Keep the map outside the output folder, for example in D:\private.')
            }
            $script:MapFile = $map
        }
    }

    $scanRoots = [System.Collections.Generic.List[string]]::new()
    foreach ($r in $roots) { $scanRoots.Add($r) }
    if ($runMode) {
        $plan = @(Read-TenantPlan (Resolve-FullPath $script:ConfigParameter) $roots[0])
        $review = if ($script:ReviewParameter) { Resolve-FullPath $script:ReviewParameter } else { Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-PPCSReview.ps1' }
        if (-not [System.IO.File]::Exists($review)) { throw (ConvertTo-UserError "The review script $review does not exist." 'Run this script from the repository (companions\Invoke-PPCSPortfolio.ps1 next to Invoke-PPCSReview.ps1), or give -ReviewScriptPath.') }
        $exe = Get-ReviewHost
        $logDir = Join-Path $out '_logs'
        Write-Plan $plan $review $logDir $exe
        if ($script:ParallelLimit -gt 1) {
            Write-Warning "-MaxParallel $($script:ParallelLimit): each review already makes thousands of calls (about 530 for 10 environments and 7,000 for 200, one after the other). $($script:ParallelLimit) at once send $($script:ParallelLimit) times as many calls to Microsoft at the same time, and throttling (HTTP 429) can slow or fail the reviews. Start with 1 or 2 and read api-log.csv of a run."
        }
        if ($WhatIfPreference) {
            foreach ($p in $plan) { if ($p.Enabled) { [void]$PSCmdlet.ShouldProcess("tenant $($p.Slug)", 'Start Invoke-PPCSReview.ps1 in its own pwsh process') } }
            Write-Status 'Nothing was started and nothing was written (-WhatIf).'
            return
        }
        [void][System.IO.Directory]::CreateDirectory($roots[0])
        [void][System.IO.Directory]::CreateDirectory($logDir)
        $results = @(Invoke-TenantRunSet $plan $review $exe $logDir)
        $notDone = @($results | Where-Object { $_.Result -ne 'Finished' })
        Write-Status "Reviews: $(Get-PluralText @($results).Count 'tenant') run, $(@($results | Where-Object { $_.Result -eq 'Finished' }).Count) finished, $($notDone.Count) failed, timed out or not started."
        if ($notDone.Count -gt 0) { $script:ExitCode = 2 }
        foreach ($p in $plan) { if ($p.OutputRootGiven) { $scanRoots.Add($p.Folder) } }
    }
    else {
        foreach ($r in $roots) { if (-not [System.IO.Directory]::Exists($r)) { throw (ConvertTo-UserError "The folder $r does not exist." 'Give the folder that holds the review runs with -Path.') } }
    }

    Write-Status "Reading the review runs under $(Get-PluralText $scanRoots.Count 'folder')..."
    $model = Get-PortfolioModel $scanRoots.ToArray() $out
    if (@($model.Rows).Count -eq 0) {
        throw (ConvertTo-UserError "No review run was found under $($scanRoots -join '; ')." 'A run folder is a folder that holds run-summary.json, directly under the folder or in a folder for each tenant (<folder>\<tenant>\PPCS-Review-<timestamp>). Check -Path.')
    }
    $output = Write-PortfolioOutput $model $out
    Write-Status (Get-PortfolioSummaryLine $output.Total)
    if ($output.Written.Count -gt 0) { Write-Status "Wrote $($output.Written -join ', ') to $out." }
    else { Write-Status 'Nothing was written (-WhatIf).' }
    if ($script:ReturnRows) { foreach ($r in $output.Rows) { [pscustomobject](ConvertTo-OutputRow $r) } }
}

$script:ExitCode = 0
$script:MapFile = ''
try { Invoke-PortfolioMain }
catch {
    $failure = $_
    [Console]::Error.WriteLine("ERROR: $($failure.Exception.Message)")
    if ($failure.FullyQualifiedErrorId -eq 'PortfolioUserError') {
        if ($failure.ErrorDetails -and $failure.ErrorDetails.RecommendedAction) { [Console]::Error.WriteLine("Try: $($failure.ErrorDetails.RecommendedAction)") }
    }
    else { [Console]::Error.WriteLine("Details: unexpected error at line $($failure.InvocationInfo.ScriptLineNumber). Run again with -Verbose for more.") }
    $script:ExitCode = 1
}
exit $script:ExitCode
