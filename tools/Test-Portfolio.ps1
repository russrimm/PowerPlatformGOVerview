<#
.SYNOPSIS
    Checks the portfolio companion (companions\Invoke-PPCSPortfolio.ps1): the ranking, the totals, the change since the previous run, hostile text, -Redact, the page's policy, the links, large portfolios and run mode.
.DESCRIPTION
    Needs no tenant, no sign-in and no network. It builds review run folders from the real shape of docs\sample-report\run-summary.json (with another customer, tenant ID, date, score and outcome), runs
    the companion in separate PowerShell 7 processes and reads what it wrote. It checks that:
      1. the script parses, is ASCII with CRLF line endings, documents every parameter, makes no network call, reads no token or environment variable, never reads findings.json and never starts Windows PowerShell;
      2. aggregate mode ranks worst first (a run that could not be read, a failed run, a run that is not reliable and a tenant that is not rated come before the rated tenants, which follow by risk level,
         urgent fixes, high-risk fixes and score), totals the portfolio (tenants, Critical or High risk, stale, incomplete, failed, average score, got worse and improved) and shows every tenant;
      3. the change is the newest score minus the previous run's, and only when both runs have one; a run with no score, a failed run and a run that is not reliable are never a number;
      4. a run is Stale after -StaleAfterDays (and not at the limit), a failed run and a folder that cannot be read are listed, an older or partial schema, a file with a byte order mark, a wrong type, a number
         out of range, a date in the future and a file that is too large are read as far as they go and never stop the run;
      5. hostile text (script, a formula, quotes, controls, a lone surrogate and a very long name) is encoded in the page, guarded in the CSV file and cut in all three files;
      6. -Redact leaves no customer name, tenant ID, folder name or outcome reason in portfolio.html, portfolio.csv or portfolio.json, keeps one pseudonym per tenant in all three, drops the links, keeps
         the numbering with -RedactionMapPath and refuses a map inside the output folder;
      7. portfolio.html is one file with a Content-Security-Policy that allows only its own style element by hash, no script, no event handler, no style attribute and nothing remote, and every link is a
         relative address that resolves to a file that exists (a folder name with spaces and symbols included);
      8. -Sort, -TopN, several roots, a flat root, links that are not followed, -WhatIf and a refused output folder behave as documented;
      9. 1, 10 and 500 tenants work, in a time and a memory that stay bounded;
     10. run mode, against a stub review script, starts every tenant in its own PowerShell 7 process (not Windows PowerShell) with the tenant, the output folder and the customer name, passes the extra
         parameters (a hostile customer name, a one-item array, a CSV tenant file), keeps going when a tenant fails (exit codes 0, 1, 2 and 3), stops a review that runs too long together with everything it
         started, does not wait for a process that a review leaves behind, writes a log and an attempt file for each tenant, runs at most -MaxParallel at once, does not pass PPCS_DOTSOURCE on, lets the review
         inherit a secret from the environment without ever writing it anywhere, shows a tenant whose review failed (the attempt file, read as untrusted input), and with -WhatIf prints the plan and starts nothing;
     11. a tenant file that holds a secret (a field, a parameter, an inline value, a token, a key, a URL with a password), a parameter that the runner owns and any other mistake is refused before anything
         starts, with every problem listed once and no value repeated, while every real parameter of the review script except those is accepted;
     12. the documentation names every parameter with the right default, its sample tenants.json is accepted by the script, and the JSON and XML examples of docs\publishing.md are valid.
    It exits with code 1 when anything is wrong. It needs PowerShell 7 and runs in CI on PowerShell 7 (about 5 minutes).
.PARAMETER ScriptPath
    The companion to test. Default: companions\Invoke-PPCSPortfolio.ps1 (a broken copy proves that the test fails).
.PARAMETER WorkPath
    A folder to keep the fixtures and the output in. Default: a new folder under the temp folder, deleted at the end.
.EXAMPLE
    .\tools\Test-Portfolio.ps1
#>
#requires -Version 7.0
[CmdletBinding()]
param([string]$ScriptPath, [string]$WorkPath)

$ErrorActionPreference = 'Stop'
# $PSScriptRoot is not set yet while parameter defaults are evaluated on Windows PowerShell 5.1, so defaults are resolved here.
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$repo = Split-Path -Parent $toolsDir
if (-not $ScriptPath) { $ScriptPath = Join-Path $repo 'companions\Invoke-PPCSPortfolio.ps1' }
$keep = [bool]$WorkPath
if (-not $WorkPath) { $WorkPath = Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-portfolio-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $WorkPath | Out-Null
$hostExe = (Get-Process -Id $PID).Path
$asOf = '2026-12-20T12:00:00Z'

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# ---------------------------------------------------------------- running the companion
# The companion runs in its own process, as a person or a scheduled task would run it: the exit code, the console and the error stream are what they read.
function Invoke-Companion {
    param([string[]]$Argument, [hashtable]$Environment = @{}, [int]$TimeoutSeconds = 240, [string]$Script = $ScriptPath)
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $hostExe
    foreach ($a in (@('-NoProfile', '-NonInteractive', '-File', $Script) + @($Argument))) { $psi.ArgumentList.Add([string]$a) }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    foreach ($k in $Environment.Keys) { if ($null -eq $Environment[$k]) { [void]$psi.Environment.Remove($k) } else { $psi.Environment[$k] = [string]$Environment[$k] } }
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $p = [System.Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    $peak = [long]0
    while (-not $p.WaitForExit(200)) {
        try { $peak = [math]::Max($peak, $p.PeakWorkingSet64) } catch { Write-Verbose "The memory of the process could not be read: $($_.Exception.Message)" }
        if ($watch.Elapsed.TotalSeconds -gt $TimeoutSeconds) { $p.Kill($true); throw "The companion did not finish in $TimeoutSeconds seconds." }
    }
    $p.WaitForExit()
    $watch.Stop()
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $outTask.Result; Err = $errTask.Result; Seconds = $watch.Elapsed.TotalSeconds; PeakBytes = $peak }
}

# ---------------------------------------------------------------- fixtures: run folders from the real shape of run-summary.json
$sampleText = [System.IO.File]::ReadAllText((Join-Path $repo 'docs\sample-report\run-summary.json'))
function Set-JsonBlock {
    # Replaces the pretty-printed top-level block "Name": { ... } of the sample, and fails when the sample no longer has that shape.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'It only returns a changed copy of a string; nothing outside the function changes.')]
    param([string]$Text, [string]$Name, [string]$Json)
    $rx = [regex]::new('(?s)"' + $Name + '": \{.*?\n  \}')
    if (-not $rx.IsMatch($Text)) { throw "The sample run-summary.json has no top-level block '$Name', so the fixtures cannot be built from it." }
    return $rx.Replace($Text, ('"' + $Name + '": ' + $Json), 1)
}
function Set-JsonValue {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'It only returns a changed copy of a string; nothing outside the function changes.')]
    param([string]$Text, [string]$Name, [string]$Json)
    $rx = [regex]::new('"' + $Name + '": [^\r\n,]*,')
    if (-not $rx.IsMatch($Text)) { throw "The sample run-summary.json has no top-level value '$Name'." }
    return $rx.Replace($Text, ('"' + $Name + '": ' + $Json + ','), 1)
}
function Get-BandFor {
    param($Score)
    if ($null -eq $Score) { return 'Not rated' }
    if ($Score -ge 90) { return 'Leading' }
    if ($Score -ge 70) { return 'Established' }
    if ($Score -ge 40) { return 'Developing' }
    return 'At risk'
}
function ConvertTo-JsonText {
    param($Value)
    return (ConvertTo-Json -InputObject $Value -Compress)
}
# One run folder. $Spec holds only what differs from a clean OK run: Slug, Leaf, Customer (or CustomerJson, the raw JSON of the value), Tenant, When, Score, Outcome, Risk, Urgent, High, Unverified,
# UnverifiedCH, Accepted, Version, Profile, Redacted, Reason, Files (write the three report files) and Raw (the whole file text, for a broken or odd file).
function Add-Run {
    param([string]$Root, [hashtable]$Spec)
    $slug = if ($Spec.ContainsKey('Slug')) { $Spec.Slug } else { '' }
    $dir = if ($slug) { Join-Path (Join-Path $Root $slug) $Spec.Leaf } else { Join-Path $Root $Spec.Leaf }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    if ($Spec.ContainsKey('Raw')) {
        if ($Spec.Raw -is [byte[]]) { [System.IO.File]::WriteAllBytes((Join-Path $dir 'run-summary.json'), $Spec.Raw) } else { [System.IO.File]::WriteAllText((Join-Path $dir 'run-summary.json'), [string]$Spec.Raw) }
        return $dir
    }
    $score = if ($Spec.ContainsKey('Score')) { $Spec.Score } else { 70 }
    $outcome = if ($Spec.ContainsKey('Outcome')) { $Spec.Outcome } else { 'OK' }
    $risk = if ($Spec.ContainsKey('Risk')) { $Spec.Risk } else { 'Low' }
    $reason = if ($Spec.ContainsKey('Reason')) { $Spec.Reason } else { '' }
    $t = $sampleText
    $customerJson = if ($Spec.ContainsKey('CustomerJson')) { $Spec.CustomerJson } else { ConvertTo-JsonText ([string]$Spec.Customer) }
    $t = Set-JsonValue $t 'Customer' $customerJson
    $t = Set-JsonValue $t 'Tenant' (ConvertTo-JsonText ([string]$Spec.Tenant))
    $t = Set-JsonValue $t 'GeneratedAt' (ConvertTo-JsonText ([string]$Spec.When))
    $t = Set-JsonValue $t 'ScriptVersion' (ConvertTo-JsonText $(if ($Spec.ContainsKey('Version')) { $Spec.Version } else { '2.3.0' }))
    $t = Set-JsonValue $t 'Redacted' $(if ($Spec.ContainsKey('Redacted') -and $Spec.Redacted) { 'true' } else { 'false' })
    $scoreJson = if ($null -eq $score) { 'null' } else { [string]$score }
    $t = Set-JsonBlock $t 'Scores' "{`n    `"Overall`": $scoreJson,`n    `"Band`": $(ConvertTo-JsonText (Get-BandFor $score)),`n    `"Capped`": false,`n    `"Provisional`": false,`n    `"ScoredChecks`": 107,`n    `"CriticalGaps`": 0`n  }"
    $unverified = if ($Spec.ContainsKey('Unverified')) { $Spec.Unverified } else { 2 }
    $accepted = if ($Spec.ContainsKey('Accepted')) { $Spec.Accepted } else { 0 }
    $t = Set-JsonBlock $t 'Counts' "{`n    `"Total`": 179,`n    `"Fail`": 1,`n    `"Warning`": 2,`n    `"Pass`": 3,`n    `"Info`": 4,`n    `"Unavailable`": $unverified,`n    `"Accepted`": $accepted`n  }"
    $urgent = if ($Spec.ContainsKey('Urgent')) { $Spec.Urgent } else { 0 }
    $high = if ($Spec.ContainsKey('High')) { $Spec.High } else { 0 }
    $nvch = if ($Spec.ContainsKey('UnverifiedCH')) { $Spec.UnverifiedCH } else { 0 }
    $t = Set-JsonBlock $t 'Risk' "{`n    `"Level`": $(ConvertTo-JsonText $risk),`n    `"UrgentFixes`": $urgent,`n    `"HighRiskFixes`": $high,`n    `"RecommendedFixes`": 9,`n    `"UrgentOrHighPercent`": 10,`n    `"NotVerifiedCriticalHigh`": $nvch,`n    `"QuickWinsAmongUrgentOrHigh`": 0`n  }"
    $reasons = if ($reason) { "[`n      $(ConvertTo-JsonText $reason)`n    ]" } else { '[]' }
    $t = Set-JsonBlock $t 'Outcome' "{`n    `"Class`": $(ConvertTo-JsonText $outcome),`n    `"Reasons`": $reasons`n  }"
    if ($Spec.ContainsKey('Profile')) { $t = [regex]::new('"Profile": "[^"]*"').Replace($t, '"Profile": ' + (ConvertTo-JsonText $Spec.Profile), 1) }
    [System.IO.File]::WriteAllText((Join-Path $dir 'run-summary.json'), $t)
    if ($Spec.ContainsKey('Files') -and $Spec.Files) {
        $names = if ($Spec.Files -is [array]) { $Spec.Files } else { @('report.html', 'executive-overview.html', 'drift-report.html') }
        foreach ($f in $names) { [System.IO.File]::WriteAllText((Join-Path $dir $f), '<!DOCTYPE html><title>fixture</title>') }
    }
    return $dir
}
function New-Root {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'It makes an empty folder inside the temporary folder of this test.')]
    param([string]$Name)
    $p = Join-Path $WorkPath $Name
    if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $p | Out-Null
    return $p
}
function Read-Rows {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'It reads all the rows of portfolio.csv.')]
    param([string]$Dir)
    return @(Import-Csv -LiteralPath (Join-Path $Dir 'portfolio.csv') -Encoding UTF8)
}
function Read-PortfolioJson {
    param([string]$Dir)
    return (Get-Content -LiteralPath (Join-Path $Dir 'portfolio.json') -Raw -Encoding UTF8 | ConvertFrom-Json)
}
# ConvertFrom-Json turns an ISO date string into a date, so the text it was written as is rebuilt here.
function ConvertTo-IsoUtc {
    param($Value)
    if ($Value -is [datetime]) { return $Value.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", [System.Globalization.CultureInfo]::InvariantCulture) }
    return [string]$Value
}
function Read-Text {
    param([string]$File)
    return [System.IO.File]::ReadAllText($File, [System.Text.Encoding]::UTF8)
}

# Tenant IDs of the fixtures: valid GUIDs that differ in their first group.
function Get-TenantGuid {
    param([int]$Number)
    return ('{0:x8}-1111-4222-8333-444444444444' -f $Number)
}

try {
# ---- 1. the script itself
$scriptText = [System.IO.File]::ReadAllText($ScriptPath)
$scriptBytes = [System.IO.File]::ReadAllBytes($ScriptPath)
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseInput($scriptText, [ref]$null, [ref]$parseErrors)
Assert-That ($parseErrors.Count -eq 0) "The companion has $($parseErrors.Count) parse error(s): $(@($parseErrors | Select-Object -First 3 | ForEach-Object { $_.Message }) -join ' | ')"
Assert-That (@($scriptBytes | Where-Object { $_ -gt 127 }).Count -eq 0) 'The companion must be ASCII only.'
$bareLf = 0
for ($i = 0; $i -lt $scriptBytes.Length; $i++) { if ($scriptBytes[$i] -eq 10 -and ($i -eq 0 -or $scriptBytes[$i - 1] -ne 13)) { $bareLf++ } }
Assert-That ($bareLf -eq 0) "The companion must use CRLF line endings ($bareLf line(s) end with a bare LF)."
Assert-That ($null -ne $ast.ScriptRequirements -and $ast.ScriptRequirements.RequiredPSVersion -ge [version]'7.0') 'The companion must start with #requires -Version 7.0.'
$paramNames = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
$helped = @([regex]::Matches($scriptText, '(?m)^\s*\.PARAMETER (\w+)\s*$') | ForEach-Object { $_.Groups[1].Value })
foreach ($n in $paramNames) { Assert-That ($helped -contains $n) "Parameter -$n has no .PARAMETER help in the companion." }
foreach ($n in $helped) { Assert-That ($paramNames -contains $n) ".PARAMETER $n names no parameter of the companion." }
Assert-That ($paramNames.Count -ge 12) "The companion has $($paramNames.Count) parameters, which is not plausible."
Assert-That ($scriptText -match '(?s)\[CmdletBinding\([^)]*SupportsShouldProcess') 'The companion must support -WhatIf (SupportsShouldProcess).'
# The lint: a companion starts with no finding at all (PSScriptAnalyzer, Error and Warning) and keeps it that way. Skipped when the module is not installed, as in tools\Invoke-AllChecks.ps1.
if (Get-Module -ListAvailable -Name PSScriptAnalyzer) {
    Import-Module PSScriptAnalyzer
    $lint = @(Invoke-ScriptAnalyzer -Path $ScriptPath -Severity Error, Warning)
    Assert-That ($lint.Count -eq 0) "The companion should have no PSScriptAnalyzer finding, and has $($lint.Count): $(@($lint | Select-Object -First 3 | ForEach-Object { "$($_.RuleName) at line $($_.Line)" }) -join '; ')"
}

# No network, no token and no environment variable, and findings.json is never read. This reads the syntax tree: the help text and the comments may name them.
$commands = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ } | Sort-Object -Unique)
foreach ($forbidden in 'Invoke-WebRequest', 'Invoke-RestMethod', 'Invoke-Expression', 'Start-Process', 'Connect-AzAccount', 'Get-AzAccessToken', 'Invoke-Command', 'Send-MailMessage', 'New-PSSession') {
    Assert-That ($commands -notcontains $forbidden) "The companion calls $forbidden."
}
$typeNames = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.TypeExpressionAst] -or $n -is [System.Management.Automation.Language.TypeConstraintAst] }, $true) | ForEach-Object { $_.TypeName.FullName })
foreach ($t in $typeNames) { Assert-That ($t -notmatch '(?i)System\.Net\.(Http|Sockets|WebClient|WebRequest|Mail)|^Net\.|WebClient|HttpClient|TcpClient|Socket') "The companion uses the network type $t." }
$envReads = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.VariablePath.DriveName -eq 'env' }, $true))
Assert-That ($envReads.Count -eq 0) 'The companion reads an environment variable with $env:. It reads no token and no environment variable at all.'
$members = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true) | ForEach-Object { $_.Member.Extent.Text })
Assert-That ($members -notcontains 'GetEnvironmentVariable') 'The companion calls GetEnvironmentVariable.'
$strings = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst] }, $true) | ForEach-Object { $_.Value })
Assert-That (@($strings | Where-Object { $_ -match '(?i)findings\.(json|csv)|findings-register' }).Count -eq 0) 'The companion names findings.json or findings.csv in code. It reads only run-summary.json and last-attempt.json of a run.'
Assert-That (@($strings | Where-Object { $_ -match '(?i)(^|[\\/])powershell(\.exe)?$' }).Count -eq 0) 'The companion names Windows PowerShell as a process to start. Run mode starts the pwsh that runs it.'
Assert-That (@($strings | Where-Object { $_ -match '(?i)^Authorization$|^Bearer ' }).Count -eq 0) 'The companion builds an Authorization header.'
# The one environment variable it touches is removed from the child, never read.
Assert-That ($scriptText -match "Environment\.Remove\('PPCS_DOTSOURCE'\)") 'Run mode must not pass PPCS_DOTSOURCE to a review.'

# ---- 2. aggregate: ranking, totals and rows
$agg = New-Root 'agg'
$null = Add-Run $agg @{ Slug = 'contoso'; Leaf = 'PPCS-Review-20261015-100000'; Customer = 'Contoso Energy'; Tenant = (Get-TenantGuid 1); When = '2026-10-15T10:00:00Z'; Score = 55; Outcome = 'INCOMPLETE'; Risk = 'Critical'; Urgent = 15; High = 28 }
$null = Add-Run $agg @{ Slug = 'contoso'; Leaf = 'PPCS-Review-20261114-100000'; Customer = 'Contoso Energy'; Tenant = (Get-TenantGuid 1); When = '2026-11-14T10:00:00Z'; Score = 58; Outcome = 'INCOMPLETE'; Risk = 'Critical'; Urgent = 15; High = 28 }
$contosoDir = Add-Run $agg @{ Slug = 'contoso'; Leaf = 'PPCS-Review-20261214-100000'; Customer = 'Contoso Energy'; Tenant = (Get-TenantGuid 1); When = '2026-12-14T10:00:00Z'; Score = 62; Outcome = 'INCOMPLETE'; Risk = 'Critical'; Urgent = 15; High = 28; Unverified = 8; UnverifiedCH = 5; Accepted = 3; Reason = '5 Critical or High checks could not be verified'; Files = $true }
$null = Add-Run $agg @{ Slug = 'fabrikam'; Leaf = 'PPCS-Review-20261116-100000'; Customer = 'Fabrikam Test'; Tenant = (Get-TenantGuid 2); When = '2026-11-16T10:00:00Z'; Score = 78; Risk = 'Moderate'; Urgent = 0; High = 0 }
$null = Add-Run $agg @{ Slug = 'fabrikam'; Leaf = 'PPCS-Review-20261216-100000'; Customer = 'Fabrikam Test'; Tenant = (Get-TenantGuid 2); When = '2026-12-16T10:00:00Z'; Score = 74; Risk = 'Moderate'; Urgent = 0; High = 2; Files = @('report.html', 'executive-overview.html') }
$null = Add-Run $agg @{ Slug = 'alpha'; Leaf = 'PPCS-Review-20261210-100000'; Customer = 'Alpha Co'; Tenant = (Get-TenantGuid 3); When = '2026-12-10T10:00:00Z'; Score = 50; Risk = 'High'; Urgent = 0; High = 3 }
$null = Add-Run $agg @{ Slug = 'beta'; Leaf = 'PPCS-Review-20261211-100000'; Customer = 'Beta Co'; Tenant = (Get-TenantGuid 4); When = '2026-12-11T10:00:00Z'; Score = 45; Risk = 'High'; Urgent = 0; High = 3 }
$null = Add-Run $agg @{ Slug = 'gamma'; Leaf = 'PPCS-Review-20261212-100000'; Customer = 'Gamma Co'; Tenant = (Get-TenantGuid 5); When = '2026-12-12T10:00:00Z'; Score = 55; Risk = 'High'; Urgent = 2; High = 1 }
$null = Add-Run $agg @{ Slug = 'stale'; Leaf = 'PPCS-Review-20261001-100000'; Customer = 'Old Stale Inc'; Tenant = (Get-TenantGuid 6); When = '2026-10-01T10:00:00Z'; Score = 91; Risk = 'Low'; Files = $true }
# A failed run and a run that is not reliable carry a score the portfolio must ignore, and a risk level it must not trust.
$null = Add-Run $agg @{ Slug = 'failing'; Leaf = 'PPCS-Review-20261218-100000'; Customer = 'Failing Co'; Tenant = (Get-TenantGuid 7); When = '2026-12-18T10:00:00Z'; Score = 40; Outcome = 'FAILED'; Risk = 'Low'; Reason = 'most calls failed' }
$null = Add-Run $agg @{ Slug = 'unreliable'; Leaf = 'PPCS-Review-20261217-100000'; Customer = 'Unreliable Co'; Tenant = (Get-TenantGuid 8); When = '2026-12-17T10:00:00Z'; Score = 71; Outcome = 'NOT RELIABLE'; Risk = 'Low' }
$null = Add-Run $agg @{ Slug = 'unrated'; Leaf = 'PPCS-Review-20261219-100000'; Customer = 'Unrated Co'; Tenant = (Get-TenantGuid 9); When = '2026-12-19T10:00:00Z'; Score = $null; Outcome = 'INCOMPLETE'; Risk = 'Unrated' }
$null = Add-Run $agg @{ Slug = 'broken'; Leaf = 'PPCS-Review-20261201-100000'; Raw = '{ this is not json' }
$r = Invoke-Companion @('-Path', $agg, '-AsOf', $asOf)
Assert-That ($r.Code -eq 0) "Aggregate mode should exit with 0 (got $($r.Code)). Error: $($r.Err) Out: $($r.Out)"
Assert-That ($r.Err -eq '') "Aggregate mode should print nothing on the error stream (got: $($r.Err))."
$expectedFiles = 'portfolio.html', 'portfolio.csv', 'portfolio.json'
foreach ($f in $expectedFiles) { Assert-That (Test-Path -LiteralPath (Join-Path $agg $f)) "$f should be written to the root by default." }
Assert-That (@(Get-ChildItem -LiteralPath $agg -File).Count -eq 3) 'Aggregate mode should write exactly the three portfolio files (and no temporary file) next to the tenant folders.'
$rows = Read-Rows $agg
$order = @($rows | ForEach-Object { if ($_.Kind -eq 'Unreadable') { 'unreadable' } else { $_.Customer } })
$expectedOrder = @('unreadable', 'Failing Co', 'Unreliable Co', 'Unrated Co', 'Contoso Energy', 'Gamma Co', 'Beta Co', 'Alpha Co', 'Fabrikam Test', 'Old Stale Inc')
Assert-That (($order -join '|') -eq ($expectedOrder -join '|')) "The rows should be ranked worst first: $($expectedOrder -join ', ') (got $($order -join ', '))."
Assert-That (((@($rows | ForEach-Object { [int]$_.Rank }) -join ',') -eq '1,2,3,4,5,6,7,8,9,10')) 'The Rank column should be 1 to 10 in the order of the rows.'
$by = @{}
foreach ($row in $rows) { $by[$(if ($row.Kind -eq 'Unreadable') { 'unreadable' } else { $row.Customer })] = $row }
$c = $by['Contoso Energy']
Assert-That ($c.Kind -eq 'Tenant' -and $c.Score -eq '62' -and $c.Band -eq 'Developing' -and $c.Outcome -eq 'INCOMPLETE' -and $c.RiskLevel -eq 'Critical') "Contoso should show its newest run (62, Developing, INCOMPLETE, Critical): $($c | ConvertTo-Json -Compress)"
Assert-That ($c.Change -eq '4' -and $c.PreviousScore -eq '58' -and $c.PreviousRunDate -eq '2026-11-14T10:00:00Z') "Contoso should be 4 points up on the previous run (58): change '$($c.Change)', previous '$($c.PreviousScore)' on '$($c.PreviousRunDate)'."
Assert-That ($c.UrgentFixes -eq '15' -and $c.HighRiskFixes -eq '28' -and $c.NotVerified -eq '8' -and $c.NotVerifiedCriticalHigh -eq '5' -and $c.AcceptedRisks -eq '3') 'Contoso should carry its urgent, high-risk, Not verified, Critical or High Not verified and accepted counts.'
Assert-That ($c.Runs -eq '3' -and $c.ScoreHistory -eq '55 58 62') "Contoso should list its three runs and the history '55 58 62' (got $($c.Runs) runs, '$($c.ScoreHistory)')."
Assert-That ($c.RunDate -eq '2026-12-14T10:00:00Z' -and $c.AgeDays -eq '6' -and $c.Stale -eq 'No' -and $c.ScriptVersion -eq '2.3.0') "Contoso's run date, age (6 days at the reference time), Stale and version are wrong: $($c.RunDate), $($c.AgeDays), $($c.Stale), $($c.ScriptVersion)."
Assert-That ($c.TenantId -eq (Get-TenantGuid 1) -and $c.TenantShort -eq '00000001') "The tenant ID and its first group should be shown (got $($c.TenantId), $($c.TenantShort))."
Assert-That ($c.OutcomeReason -eq '5 Critical or High checks could not be verified') 'The first reason of the outcome should be shown.'
Assert-That ($c.RunFolder -eq 'contoso/PPCS-Review-20261214-100000' -and $c.ReportLink -eq 'contoso/PPCS-Review-20261214-100000/report.html' -and $c.ExecutiveOverviewLink -eq 'contoso/PPCS-Review-20261214-100000/executive-overview.html' -and $c.DriftReportLink -eq 'contoso/PPCS-Review-20261214-100000/drift-report.html') "Contoso's links to the run folder and its three files should be relative to the output folder: $($c.RunFolder), $($c.ReportLink)."
Assert-That ($by['Fabrikam Test'].Change -eq '-4' -and $by['Fabrikam Test'].DriftReportLink -eq '' -and $by['Fabrikam Test'].ReportLink -ne '') 'Fabrikam is 4 points down, and has links only to the files that exist (no drift report).'
Assert-That ($by['Alpha Co'].Change -eq '' -and $by['Alpha Co'].PreviousScore -eq '' -and $by['Alpha Co'].ScoreHistory -eq '50' -and $by['Alpha Co'].ReportLink -eq '') 'A tenant with one run has no change and no previous score, and no link to a file that does not exist.'
foreach ($name in 'Failing Co', 'Unreliable Co') {
    $x = $by[$name]
    Assert-That ($x.Score -eq '' -and $x.Band -eq 'Not rated' -and $x.RiskLevel -eq 'Unrated' -and $x.UrgentFixes -eq '' -and $x.ScoreHistory -eq 'n/a') "$name has no verdict, so its score and risk level must not be shown (score '$($x.Score)', band '$($x.Band)', risk '$($x.RiskLevel)', history '$($x.ScoreHistory)')."
}
Assert-That ($by['Failing Co'].Outcome -eq 'FAILED' -and $by['Unreliable Co'].Outcome -eq 'NOT RELIABLE') 'The outcomes FAILED and NOT RELIABLE should be kept.'
Assert-That ($by['Unrated Co'].Score -eq '' -and $by['Unrated Co'].Band -eq 'Not rated' -and $by['Unrated Co'].Outcome -eq 'INCOMPLETE') 'A tenant that was not rated is shown as Not rated with its outcome.'
Assert-That ($by['Old Stale Inc'].AgeDays -eq '80' -and $by['Old Stale Inc'].Stale -eq 'Yes') "A run from 2026-10-01 is 80 days old and Stale at the reference time (got $($by['Old Stale Inc'].AgeDays), $($by['Old Stale Inc'].Stale))."
$u = $by['unreadable']
Assert-That ($u.Kind -eq 'Unreadable' -and $u.Outcome -eq 'COULD NOT READ' -and $u.OutcomeReason -eq 'run-summary.json is not valid JSON' -and $u.Customer -eq 'broken/PPCS-Review-20261201-100000') "A folder that cannot be read is listed with the reason and its folder: $($u | ConvertTo-Json -Compress)"

$json = Read-PortfolioJson $agg
$t = $json.Totals
Assert-That ($json.SchemaVersion -eq 1 -and $json.Tool -eq 'Invoke-PPCSPortfolio.ps1' -and $json.Redacted -eq $false -and (ConvertTo-IsoUtc $json.GeneratedAt) -eq '2026-12-20T12:00:00Z') 'portfolio.json should carry its schema, tool, redaction flag and the reference time.'
Assert-That (@($json.Tenants).Count -eq 10) "portfolio.json should hold 10 rows (got $(@($json.Tenants).Count))."
Assert-That ($t.Tenants -eq 9 -and $t.RunFolders -eq 13 -and $t.Rated -eq 6 -and $t.CriticalOrHigh -eq 4 -and $t.AverageScore -eq 63) "Totals: 9 tenants, 13 run folders, 6 rated, 4 at Critical or High risk, average 63 (got $($t | ConvertTo-Json -Compress))."
Assert-That ($t.GotWorse -eq 1 -and $t.Improved -eq 1 -and $t.Unchanged -eq 0 -and $t.Stale -eq 1 -and $t.Incomplete -eq 2 -and $t.FailedOrNotReliable -eq 2 -and $t.CouldNotRead -eq 1 -and $t.StaleAfterDays -eq 35) "Totals: 1 worse, 1 improved, 1 stale, 2 incomplete, 2 failed or not reliable, 1 could not be read (got $($t | ConvertTo-Json -Compress))."
$jc = @($json.Tenants | Where-Object { $_.Customer -eq 'Contoso Energy' })[0]
Assert-That (@($jc.History).Count -eq 3 -and $jc.History[0].Score -eq 55 -and $jc.History[2].Score -eq 62 -and (ConvertTo-IsoUtc $jc.History[2].Run) -eq '2026-12-14T10:00:00Z') 'portfolio.json should hold the score history as a list of runs.'
Assert-That ($jc.Change -eq 4 -and $jc.Stale -eq $false -and ($jc.Score -is [long] -or $jc.Score -is [int]) -and @($jc.Notes).Count -eq 0) 'portfolio.json should keep numbers and flags as numbers and flags.'
Assert-That ($null -eq @($json.Tenants | Where-Object { $_.Customer -eq 'Failing Co' })[0].Score) 'A failed run has a null score in portfolio.json.'

$html = Read-Text (Join-Path $agg 'portfolio.html')
foreach ($name in 'Contoso Energy', 'Fabrikam Test', 'Alpha Co', 'Beta Co', 'Gamma Co', 'Old Stale Inc', 'Failing Co', 'Unreliable Co', 'Unrated Co') { Assert-That ($html.Contains($name)) "The page should show $name." }
Assert-That ([regex]::Matches($html, '<tr><td class=.num.>\d+</td><th scope=.row.').Count -eq 10) 'The page should have one row for each of the 10 rows.'
Assert-That ($html -match "Stale: 80 days old") 'The page should mark the stale run with the word Stale and its age.'
Assert-That ($html -match 'Up 4 points' -and $html -match 'Down 4 points' -and $html -match 'First run') 'The page should say how many points a tenant went up or down, and that a tenant has a first run.'
Assert-That ($html -match '4 of 6 rated tenants are at Critical or High risk' -and $html -match '<b>9</b><span>Tenants</span>') 'The page should lead with how many of the rated tenants are at Critical or High risk and how many tenants there are.'
Assert-That ($html -match "<svg class='spark'[^>]*aria-label='Maturity score history, oldest to newest: 55, 58, 62'") 'The sparkline should carry its scores as its accessible name.'
Assert-That ($html -match "<svg class='spark'[^>]*aria-label='Maturity score history, oldest to newest: 62'" -eq $false) 'Only a tenant with one run has a one-point history.'

# Deterministic: the same input and the same reference time write the same bytes.
$again = Invoke-Companion @('-Path', $agg, '-AsOf', $asOf)
Assert-That ($again.Code -eq 0) 'A second run should succeed.'
$firstBytes = @{}
foreach ($f in $expectedFiles) { $firstBytes[$f] = [System.IO.File]::ReadAllBytes((Join-Path $agg $f)) }
$third = Invoke-Companion @('-Path', $agg, '-AsOf', $asOf)
foreach ($f in $expectedFiles) { Assert-That ([System.Linq.Enumerable]::SequenceEqual([byte[]]$firstBytes[$f], [byte[]][System.IO.File]::ReadAllBytes((Join-Path $agg $f)))) "$f should be identical on every run with the same input and -AsOf." }
Assert-That ($third.Out -match 'Portfolio: 9 tenants, 4 at Critical or High risk, 1 stale, 2 incomplete, 2 failed, not reliable or without a run, 1 run folder could not be read; average maturity 63 \(6 rated\); 1 got worse, 1 improved\.') "The console should summarize the portfolio in one line (got: $($third.Out))."
Assert-That ($third.Out -match 'Wrote portfolio\.html, portfolio\.csv, portfolio\.json to ') 'The console should name the files it wrote.'

# ---- 3. the change since the previous run
$delta = New-Root 'delta'
function Add-Tenant {
    # Runs of one tenant: each entry is @(date, score, outcome (optional), extra spec (optional)). The folder names do not follow the dates, so the date decides what is newest.
    param([string]$Root, [string]$Slug, [string]$Customer, [int]$Guid, $Runs)
    $i = 0
    foreach ($run in $Runs) {
        $i++
        $spec = @{ Slug = $Slug; Leaf = ('PPCS-Review-{0:D2}-z{1}' -f $i, $Slug); Customer = $Customer; Tenant = (Get-TenantGuid $Guid); When = $run[0]; Score = $run[1]; Risk = 'Low' }
        if ($run.Count -gt 2 -and $run[2]) { $spec.Outcome = $run[2] }
        if ($run.Count -gt 3 -and $run[3]) { foreach ($k in $run[3].Keys) { $spec[$k] = $run[3][$k] } }
        $null = Add-Run $Root $spec
    }
}
Add-Tenant $delta 'same' 'Same' 1 @(@('2026-11-01T10:00:00Z', 60), @('2026-12-01T10:00:00Z', 60))
Add-Tenant $delta 'prevunrated' 'PrevUnrated' 2 @(@('2026-11-01T10:00:00Z', $null), @('2026-12-01T10:00:00Z', 70))
Add-Tenant $delta 'prevnotreliable' 'PrevNotReliable' 3 @(@('2026-11-01T10:00:00Z', 30, 'NOT RELIABLE'), @('2026-12-01T10:00:00Z', 70))
Add-Tenant $delta 'prevfailed' 'PrevFailed' 4 @(@('2026-11-01T10:00:00Z', 30, 'FAILED'), @('2026-12-01T10:00:00Z', 70))
Add-Tenant $delta 'first' 'First' 5 @(, @('2026-12-01T10:00:00Z', 70))
Add-Tenant $delta 'curunrated' 'CurUnrated' 6 @(@('2026-11-01T10:00:00Z', 70), @('2026-12-01T10:00:00Z', $null))
# The newest run by date has the folder name that sorts first, and the one before it by date is the previous run, not the one before it by name.
$null = Add-Run $delta @{ Slug = 'bydate'; Leaf = 'a-newest-by-date'; Customer = 'ByDate'; Tenant = (Get-TenantGuid 7); When = '2026-12-05T10:00:00Z'; Score = 50 }
$null = Add-Run $delta @{ Slug = 'bydate'; Leaf = 'z-middle-by-date'; Customer = 'ByDate'; Tenant = (Get-TenantGuid 7); When = '2026-11-05T10:00:00Z'; Score = 40 }
$null = Add-Run $delta @{ Slug = 'bydate'; Leaf = 'm-oldest-by-date'; Customer = 'ByDate'; Tenant = (Get-TenantGuid 7); When = '2026-10-05T10:00:00Z'; Score = 90 }
# Two runs with the same time: the folder name decides, the same way every time.
$null = Add-Run $delta @{ Slug = 'tie'; Leaf = 'PPCS-Review-b'; Customer = 'Tie'; Tenant = (Get-TenantGuid 8); When = '2026-12-02T10:00:00Z'; Score = 66 }
$null = Add-Run $delta @{ Slug = 'tie'; Leaf = 'PPCS-Review-a'; Customer = 'Tie'; Tenant = (Get-TenantGuid 8); When = '2026-12-02T10:00:00Z'; Score = 61 }
Add-Tenant $delta 'versions' 'Versions' 9 @(@('2026-11-01T10:00:00Z', 60, '', @{ Version = '2.2.0'; Profile = 'Quick' }), @('2026-12-01T10:00:00Z', 66, '', @{ Version = '2.3.0'; Profile = 'Standard' }))
$r = Invoke-Companion @('-Path', $delta, '-AsOf', $asOf)
Assert-That ($r.Code -eq 0) "The delta fixtures should aggregate (exit $($r.Code)): $($r.Err)"
$d = @{}
foreach ($row in (Read-Rows $delta)) { $d[$row.Customer] = $row }
Assert-That ($d['Same'].Change -eq '0') "An unchanged score is a change of 0 (got '$($d['Same'].Change)')."
foreach ($name in 'PrevUnrated', 'PrevNotReliable', 'PrevFailed', 'First', 'CurUnrated') {
    Assert-That ($d[$name].Change -eq '') "$name has no change: a missing score, a failed run and a run that is not reliable are never compared (got '$($d[$name].Change)')."
}
Assert-That ($d['PrevNotReliable'].PreviousScore -eq '' -and $d['PrevFailed'].PreviousScore -eq '' -and $d['PrevUnrated'].PreviousScore -eq '') 'A previous run with no verdict has no previous score.'
Assert-That ($d['PrevNotReliable'].PreviousRunDate -eq '2026-11-01T10:00:00Z') 'The previous run date is still shown when the previous run has no score.'
Assert-That ($d['PrevNotReliable'].ScoreHistory -eq 'n/a 70' -and $d['PrevUnrated'].ScoreHistory -eq 'n/a 70') "A run with no verdict is a gap (n/a) in the history, never 0 (got '$($d['PrevNotReliable'].ScoreHistory)')."
Assert-That ($d['ByDate'].Score -eq '50' -and $d['ByDate'].Change -eq '10' -and $d['ByDate'].PreviousScore -eq '40' -and $d['ByDate'].ScoreHistory -eq '90 40 50') "The newest run is decided by date, not by folder name: current 50, previous 40, change 10, history '90 40 50' (got $($d['ByDate'].Score), $($d['ByDate'].PreviousScore), $($d['ByDate'].Change), '$($d['ByDate'].ScoreHistory)')."
Assert-That ($d['Tie'].Score -eq '66' -and $d['Tie'].Change -eq '5') "With the same time the folder name that sorts last is the newest (got $($d['Tie'].Score), change $($d['Tie'].Change))."
Assert-That ($d['Versions'].Notes -match 'different script version or profile' -and $d['Same'].Notes -eq '') 'A change between runs of different script versions or profiles carries a note, and a like-for-like change does not.'
Assert-That ($d['Versions'].Profile -eq 'Standard' -and $d['Versions'].ScriptVersion -eq '2.3.0') 'The profile and script version of the newest run are shown.'
$deltaHtml = Read-Text (Join-Path $delta 'portfolio.html')
Assert-That ($deltaHtml -match 'No change' -and $deltaHtml -match 'Not comparable' -and $deltaHtml -match 'First run') 'The page should say No change, Not comparable and First run.'
$dj = Read-PortfolioJson $delta
Assert-That ($dj.Totals.GotWorse -eq 0 -and $dj.Totals.Improved -eq 3 -and $dj.Totals.Unchanged -eq 1) "Totals of the change: 0 worse, 3 improved (ByDate, Tie, Versions), 1 unchanged (got $($dj.Totals | ConvertTo-Json -Compress))."

# ---- 4. Stale
$stale = New-Root 'stale'
# At 12:00 on 2026-12-20: 35 whole days old is not Stale, 36 is.
$null = Add-Run $stale @{ Slug = 's35'; Leaf = 'r'; Customer = 'Age35'; Tenant = (Get-TenantGuid 1); When = '2026-11-15T12:00:00Z'; Score = 70 }
$null = Add-Run $stale @{ Slug = 's35b'; Leaf = 'r'; Customer = 'Age35b'; Tenant = (Get-TenantGuid 2); When = '2026-11-15T11:00:00Z'; Score = 70 }
$null = Add-Run $stale @{ Slug = 's36'; Leaf = 'r'; Customer = 'Age36'; Tenant = (Get-TenantGuid 3); When = '2026-11-14T12:00:00Z'; Score = 70 }
$null = Add-Run $stale @{ Slug = 's0'; Leaf = 'r'; Customer = 'Age0'; Tenant = (Get-TenantGuid 4); When = '2026-12-20T11:00:00Z'; Score = 70 }
$null = Invoke-Companion @('-Path', $stale, '-AsOf', $asOf)
$s = @{}
foreach ($row in (Read-Rows $stale)) { $s[$row.Customer] = $row }
Assert-That ($s['Age35'].AgeDays -eq '35' -and $s['Age35'].Stale -eq 'No') "35 whole days is not Stale at the default of 35 (got $($s['Age35'].AgeDays), $($s['Age35'].Stale))."
Assert-That ($s['Age35b'].AgeDays -eq '35' -and $s['Age35b'].Stale -eq 'No') 'A run 35 days and an hour old is 35 whole days old: not Stale.'
Assert-That ($s['Age36'].AgeDays -eq '36' -and $s['Age36'].Stale -eq 'Yes') "36 whole days is Stale at the default of 35 (got $($s['Age36'].AgeDays), $($s['Age36'].Stale))."
Assert-That ($s['Age0'].AgeDays -eq '0' -and $s['Age0'].Stale -eq 'No') 'A run from this morning is 0 days old.'
$null = Invoke-Companion @('-Path', $stale, '-AsOf', $asOf, '-StaleAfterDays', '40')
$s = @{}
foreach ($row in (Read-Rows $stale)) { $s[$row.Customer] = $row }
Assert-That ($s['Age36'].Stale -eq 'No') '-StaleAfterDays 40 should make a 36-day-old run not Stale.'
$null = Invoke-Companion @('-Path', $stale, '-AsOf', $asOf, '-StaleAfterDays', '10')
$s = @{}
foreach ($row in (Read-Rows $stale)) { $s[$row.Customer] = $row }
Assert-That ($s['Age35'].Stale -eq 'Yes' -and $s['Age0'].Stale -eq 'No') '-StaleAfterDays 10 should make a 35-day-old run Stale.'
Assert-That ((Read-Text (Join-Path $stale 'portfolio.html')) -match 'Runs older than 10 days') 'The page should name the limit it used.'
$bad = Invoke-Companion @('-Path', $stale, '-StaleAfterDays', '0')
Assert-That ($bad.Code -ne 0) '-StaleAfterDays 0 should be refused.'

# ---- 5. older and partial schemas, odd files and files that cannot be read
$schema = New-Root 'schema'
$guid1 = Get-TenantGuid 1
$oldText = '{"SchemaVersion":1,"ScriptVersion":"2.1.0","GeneratedAt":"2026-11-01T10:00:00Z","Customer":"Old Schema Co","Tenant":"' + $guid1 + '","Scores":{"Overall":45,"Band":"Developing"},"Counts":{"Total":10,"Fail":1}}'
$null = Add-Run $schema @{ Slug = 'old'; Leaf = 'r'; Raw = $oldText }
$null = Add-Run $schema @{ Slug = 'counts'; Leaf = 'r'; Raw = ('{"Customer":"Counts Only","Tenant":"' + (Get-TenantGuid 2) + '","GeneratedAt":"2026-12-01T10:00:00Z","Counts":{"Unavailable":3}}') }
$bom = [byte[]]([byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes($oldText.Replace('Old Schema Co', 'Bom Co').Replace($guid1, (Get-TenantGuid 3))))
$null = Add-Run $schema @{ Slug = 'bom'; Leaf = 'r'; Raw = $bom }
$noDate = Add-Run $schema @{ Slug = 'nodate'; Leaf = 'r'; Raw = ('{"Customer":"No Date Co","Tenant":"' + (Get-TenantGuid 4) + '","Scores":{"Overall":50}}') }
[System.IO.File]::SetLastWriteTimeUtc((Join-Path $noDate 'run-summary.json'), [datetime]::SpecifyKind([datetime]'2026-12-10T08:00:00', [System.DateTimeKind]::Utc))
$null = Add-Run $schema @{ Slug = 'newer'; Leaf = 'r'; Raw = ('{"SchemaVersion":2,"Customer":"Newer Schema Co","Tenant":"' + (Get-TenantGuid 5) + '","GeneratedAt":"2026-12-01T10:00:00Z","Scores":{"Overall":55,"Band":"Developing"},"Brand":{"New":"block"}}') }
$null = Add-Run $schema @{ Slug = 'types'; Leaf = 'r'; Raw = '{"Customer":123,"Tenant":["x"],"GeneratedAt":"2026-12-01T10:00:00Z","Scores":{"Overall":"62","Band":5},"Counts":{"Unavailable":"8"},"Risk":{"Level":"Nonsense","UrgentFixes":-3,"HighRiskFixes":1e12}}' }
$null = Add-Run $schema @{ Slug = 'float'; Leaf = 'r'; Raw = ('{"Customer":"Float Co","Tenant":"' + (Get-TenantGuid 6) + '","GeneratedAt":"2026-12-01T10:00:00Z","Scores":{"Overall":61.5,"Band":"Developing"},"Counts":{}}') }
$null = Add-Run $schema @{ Slug = 'range'; Leaf = 'r'; Raw = ('{"Customer":"Range Co","Tenant":"' + (Get-TenantGuid 7) + '","GeneratedAt":"2026-12-01T10:00:00Z","Scores":{"Overall":150,"Band":"Leading"},"Counts":{}}') }
$null = Add-Run $schema @{ Slug = 'soon'; Leaf = 'r'; Raw = ('{"Customer":"Soon Co","Tenant":"' + (Get-TenantGuid 8) + '","GeneratedAt":"2026-12-21T10:00:00Z","Scores":{"Overall":70},"Counts":{}}') }
$null = Add-Run $schema @{ Slug = 'future'; Leaf = 'r'; Raw = ('{"Customer":"Future Co","Tenant":"' + (Get-TenantGuid 9) + '","GeneratedAt":"2027-02-01T10:00:00Z","Scores":{"Overall":70},"Counts":{}}') }
$null = Add-Run $schema @{ Slug = 'huge'; Leaf = 'r'; Raw = ('{"Scores":{},"Pad":"' + ('x' * 9MB) + '"}') }
$null = Add-Run $schema @{ Slug = 'empty'; Leaf = 'r'; Raw = '' }
$null = Add-Run $schema @{ Slug = 'array'; Leaf = 'r'; Raw = '[1,2,3]' }
$null = Add-Run $schema @{ Slug = 'noscores'; Leaf = 'r'; Raw = '{"Customer":"Not A Run","Tenant":"x"}' }
$null = Add-Run $schema @{ Slug = 'deep'; Leaf = 'r'; Raw = ('{"Scores":' + ('[' * 100) + (']' * 100) + '}') }
$badWhen = Add-Run $schema @{ Slug = 'badwhen'; Leaf = 'r'; Raw = ('{"Customer":"Bad When Co","Tenant":"' + (Get-TenantGuid 10) + '","GeneratedAt":"not a date","Scores":{"Overall":65},"Counts":{}}') }
# Pinned like nodate: an unpinned file carries the real clock, which is more than 2 days after -AsOf once the real date passes 2026-12-22, and the folder would then be listed as unreadable.
[System.IO.File]::SetLastWriteTimeUtc((Join-Path $badWhen 'run-summary.json'), [datetime]::SpecifyKind([datetime]'2026-12-10T09:00:00', [System.DateTimeKind]::Utc))
$r = Invoke-Companion @('-Path', $schema, '-AsOf', $asOf)
Assert-That ($r.Code -eq 0) "Odd, old and unreadable files must never stop the run (exit $($r.Code)): $($r.Err) $($r.Out)"
$x = @{}
foreach ($row in (Read-Rows $schema)) { $x[$(if ($row.Kind -eq 'Unreadable') { $row.Customer } else { $row.Customer })] = $row }
$o = $x['Old Schema Co']
Assert-That ($o.Kind -eq 'Tenant' -and $o.Score -eq '45' -and $o.Band -eq 'Developing' -and $o.Outcome -eq 'NOT RECORDED' -and $o.RiskLevel -eq 'Not recorded' -and $o.UrgentFixes -eq '' -and $o.HighRiskFixes -eq '' -and $o.NotVerified -eq '' -and $o.AcceptedRisks -eq '' -and $o.ScriptVersion -eq '2.1.0') "An older schema is read as far as it goes: no outcome, risk or counts is invented: $($o | ConvertTo-Json -Compress)"
$c = $x['Counts Only']
Assert-That ($c.Score -eq '' -and $c.Band -eq 'Not rated' -and $c.NotVerified -eq '3' -and $c.Outcome -eq 'NOT RECORDED') 'A partial summary (counts only) is a tenant that is not rated, with the counts it has.'
Assert-That ($x['Bom Co'].Score -eq '45' -and $x['Bom Co'].Kind -eq 'Tenant') 'A run summary written with a byte order mark (Windows PowerShell 5.1) should be read.'
Assert-That ($x['No Date Co'].RunDate -eq '2026-12-10T08:00:00Z' -and $x['No Date Co'].Notes -match 'file time') "A missing run date falls back to the file time and says so (got '$($x['No Date Co'].RunDate)', notes '$($x['No Date Co'].Notes)')."
Assert-That ($x['Bad When Co'].RunDate -eq '2026-12-10T09:00:00Z' -and $x['Bad When Co'].Notes -match 'file time') "A run date that is not a date falls back to the file time and says so (got '$($x['Bad When Co'].RunDate)', notes '$($x['Bad When Co'].Notes)')."
Assert-That ($x['Newer Schema Co'].Notes -match 'newer schema \(version 2\)' -and $x['Newer Schema Co'].Score -eq '55') 'A newer schema is read for the fields it knows, with a note.'
$ty = @($x.Values | Where-Object { $_.Kind -eq 'Tenant' -and $_.Customer -eq '' })
Assert-That ($ty.Count -eq 1 -and $ty[0].Score -eq '' -and $ty[0].RiskLevel -eq 'Unrated' -and $ty[0].UrgentFixes -eq '' -and $ty[0].HighRiskFixes -eq '' -and $ty[0].NotVerified -eq '' -and $ty[0].TenantId -eq '') "Values of the wrong type or out of range are not recorded: no score, no counts, no tenant: $($ty | ConvertTo-Json -Compress)"
Assert-That ($x['Float Co'].Score -eq '62') 'A score of 61.5 is rounded to 62.'
Assert-That ($x['Range Co'].Score -eq '' -and $x['Range Co'].Band -eq 'Not rated') 'A score above 100 is not recorded.'
Assert-That ($x['Soon Co'].Kind -eq 'Tenant' -and $x['Soon Co'].AgeDays -eq '0') 'A run dated a day ahead (clock skew) is read and is 0 days old.'
$unreadable = @($x.Values | Where-Object { $_.Kind -eq 'Unreadable' })
$reasons = @{}
foreach ($u in $unreadable) { $reasons[($u.Customer -split '/')[0]] = $u.OutcomeReason }
Assert-That ($reasons['future'] -match 'in the future') "A run dated far in the future is listed as unreadable (got '$($reasons['future'])')."
Assert-That ($reasons['huge'] -match 'larger than 8 MB') "A file over 8 MB is listed as unreadable, not read (got '$($reasons['huge'])')."
Assert-That ($reasons['empty'] -match 'is empty') "An empty file is listed as unreadable (got '$($reasons['empty'])')."
Assert-That ($reasons['array'] -match 'not a JSON object') "A JSON array is listed as unreadable (got '$($reasons['array'])')."
Assert-That ($reasons['noscores'] -match 'not a review run summary') "A JSON object without Scores and Counts is not a run summary (got '$($reasons['noscores'])')."
Assert-That ($reasons['deep'] -match 'not valid JSON') "A file nested deeper than the limit is listed as unreadable (got '$($reasons['deep'])')."
Assert-That ($unreadable.Count -eq 6) "Six folders should be listed as unreadable (got $($unreadable.Count): $(@($unreadable | ForEach-Object { $_.Customer }) -join ', '))."
$sj = Read-PortfolioJson $schema
Assert-That ($sj.Totals.CouldNotRead -eq 6 -and $sj.Totals.RunFolders -eq 16) "All 16 run folders should be counted, 6 of them unreadable (got $($sj.Totals | ConvertTo-Json -Compress))."

# A tenant whose newest run cannot be read is still shown by its older run, and the broken folder is listed too (nothing is skipped silently).
$mixed = New-Root 'mixed'
$null = Add-Run $mixed @{ Slug = 'both'; Leaf = 'PPCS-Review-20261101-100000'; Customer = 'Both Co'; Tenant = (Get-TenantGuid 1); When = '2026-11-01T10:00:00Z'; Score = 70 }
$null = Add-Run $mixed @{ Slug = 'both'; Leaf = 'PPCS-Review-20261201-100000'; Raw = '{' }
$null = Invoke-Companion @('-Path', $mixed, '-AsOf', $asOf)
$mx = Read-Rows $mixed
Assert-That ($mx.Count -eq 2 -and @($mx | Where-Object { $_.Kind -eq 'Unreadable' }).Count -eq 1 -and @($mx | Where-Object { $_.Customer -eq 'Both Co' -and $_.Runs -eq '1' }).Count -eq 1) 'An older run of a tenant whose newest run is broken is shown, and the broken run is listed as well.'

# ---- 6. hostile text
$hostile = New-Root 'hostile'
$long = 'A' * 5000
$names = [ordered]@{
    script = '<script>alert(1)</script>'
    formula = "=cmd|' /C calc'!A0"
    plus = '+1+1'
    minus = '-2+3'
    at = '@SUM(1+1)'
    quotes = 'Quote " and '' and &amp; <b>x</b>'
    long = $long
    controls = "Tab`tNL`nCR`rNUL$([char]0)RLO$([char]0x202E)end"
    style = '</style><script>alert(2)</script>'
    js = 'javascript:alert(3) <img src=x onerror=alert(4)>'
    sql = "'; DROP TABLE tenants; --"
}
$n = 0
foreach ($key in $names.Keys) {
    $n++
    $null = Add-Run $hostile @{ Slug = "h$n"; Leaf = 'r'; Customer = $names[$key]; Tenant = (Get-TenantGuid $n); When = '2026-12-10T10:00:00Z'; Score = 50; Outcome = 'INCOMPLETE'; Reason = $(if ($key -eq 'script') { '<script>x</script>' } else { '' }) }
}
$null = Add-Run $hostile @{ Slug = 'lone'; Leaf = 'r'; CustomerJson = '"\ud800 lone"'; Tenant = (Get-TenantGuid 40); When = '2026-12-10T10:00:00Z'; Score = 50 }
$null = Add-Run $hostile @{ Slug = 'tenant'; Leaf = 'r'; Customer = 'Hostile Tenant Co'; Tenant = '"><script>alert(5)</script>'; When = '2026-12-10T10:00:00Z'; Score = 50 }
$r = Invoke-Companion @('-Path', $hostile, '-AsOf', $asOf)
Assert-That ($r.Code -eq 0) "Hostile names must not stop the run (exit $($r.Code)): $($r.Err)"
$hostileHtml = Read-Text (Join-Path $hostile 'portfolio.html')
$hostileCsv = Read-Text (Join-Path $hostile 'portfolio.csv')
$hostileJson = Read-Text (Join-Path $hostile 'portfolio.json')
Assert-That ($hostileHtml -notmatch '(?i)<script') 'The page must hold no script element, whatever the names say.'
Assert-That ($hostileHtml -notmatch '(?is)</style>\s*<script|<img|<iframe|<object|<embed|<form|<link|<base') 'Hostile text must not open an element.'
Assert-That ($hostileHtml -match [regex]::Escape('&lt;script&gt;alert(1)&lt;/script&gt;') -and $hostileHtml -match [regex]::Escape('&lt;script&gt;x&lt;/script&gt;')) 'A name and an outcome reason with a script are encoded as text.'
Assert-That ($hostileHtml -match [regex]::Escape('&lt;/style&gt;&lt;script&gt;alert(2)&lt;/script&gt;')) 'A name that closes the style element is encoded as text.'
Assert-That ($hostileHtml -match [regex]::Escape('Quote &quot; and &#39; and &amp;amp; &lt;b&gt;x&lt;/b&gt;')) 'Quotes, ampersands and tags in a name are encoded.'
Assert-That ($hostileHtml -match [regex]::Escape('javascript:alert(3) &lt;img src=x onerror=alert(4)&gt;')) 'A javascript: name and an image tag with a handler are text, not markup.'
Assert-That ($hostileHtml -notmatch '(?is)<[a-z][^>]*\son[a-z]+\s*=') 'No element may carry an event handler attribute.'
Assert-That ($hostileHtml -notmatch '(?is)<[a-z][^>]*\sstyle\s*=') 'No element may carry a style attribute (the Content-Security-Policy would block it).'
Assert-That ($hostileHtml -notmatch 'A{200}') 'A name of 5,000 characters is cut, so the page never holds it.'
Assert-That ($hostileHtml -match ('A{117}\.\.\.')) 'A long name is cut at 120 characters with an ellipsis.'
Assert-That (-not ($hostileHtml.Contains([char]0x202E)) -and -not ($hostileCsv.Contains([char]0x202E)) -and -not ($hostileJson.Contains([char]0x202E))) 'A bidirectional control must be removed from the page, the CSV file and the JSON file.'
Assert-That (-not ($hostileHtml.Contains([char]0)) -and -not ($hostileCsv.Contains([char]0)) -and -not ($hostileJson.Contains([char]0))) 'A NUL character must be removed.'
Assert-That ($hostileJson -notmatch '(?i)<script') 'portfolio.json escapes angle brackets, so it can be embedded in a page without becoming markup.'
$hr = Read-Rows $hostile
$hostileByKey = @{}
foreach ($row in $hr) { $hostileByKey[$row.Customer] = $row }
Assert-That ($hostileByKey.ContainsKey("'=cmd|' /C calc'!A0") -and $hostileByKey.ContainsKey("'+1+1") -and $hostileByKey.ContainsKey("'-2+3") -and $hostileByKey.ContainsKey("'@SUM(1+1)")) "A name that starts with = + - or @ must get a leading apostrophe in the CSV file (got: $(($hr | ForEach-Object { $_.Customer.Substring(0, [math]::Min(12, $_.Customer.Length)) }) -join ' | '))."
Assert-That ($hostileByKey.ContainsKey("Tab NL CR NUL RLO end")) 'Control characters in a name become spaces.'
Assert-That (@($hr | Where-Object { $_.Customer.Length -eq 120 -and $_.Customer.EndsWith('...') }).Count -eq 1) 'A long name is cut to 120 characters in the CSV file.'
$formulaCells = 0
foreach ($line in ($hostileCsv -split "`r`n")) {
    foreach ($m in [regex]::Matches($line, '"((?:[^"]|"")*)"')) {
        $first = if ($m.Groups[1].Value.Length -gt 0) { $m.Groups[1].Value[0] } else { [char]'x' }
        if ($first -eq '=' -or $first -eq '+' -or $first -eq '-' -or $first -eq '@' -or $first -eq "`t" -or $first -eq "`r") { $formulaCells++ }
    }
}
Assert-That ($formulaCells -eq 0) "No text cell of the CSV file may start with = + - @ a tab or a carriage return ($formulaCells do)."
Assert-That (@($hr | Where-Object { $_.Kind -eq 'Tenant' -and $_.Customer -eq '' }).Count -eq 1) 'A name that is a lone surrogate cannot be read as text and is left empty, and the tenant is still shown.'
$ht = @($hr | Where-Object { $_.Customer -eq 'Hostile Tenant Co' })
Assert-That ($ht.Count -eq 1 -and $ht[0].TenantId -eq '' -and $ht[0].Notes -match 'not a GUID or a domain') 'A tenant ID that is not a GUID or a domain is not shown and not trusted for grouping.'
Assert-That ($hr.Count -eq 13) "Every hostile run is a row (got $($hr.Count))."
$hj = Read-PortfolioJson $hostile
Assert-That (@($hj.Tenants).Count -eq 13) 'portfolio.json parses and holds every row.'
Assert-That (@($hj.Tenants | Where-Object { $_.Customer -eq '<script>alert(1)</script>' }).Count -eq 1) 'portfolio.json keeps the cleaned name as data.'

# ---- 7. the page: one file, a strict Content-Security-Policy, no script, nothing remote
function Test-PagePolicy {
    param([string]$Page, [string]$Label, [int]$ExpectedRows = -1)
    $csp = [regex]::Match($Page, '<meta http-equiv="Content-Security-Policy" content="([^"]*)">')
    Assert-That $csp.Success "$Label has no Content-Security-Policy meta tag."
    if ($csp.Success) {
        $policy = $csp.Groups[1].Value
        Assert-That ($policy -match "^default-src 'none'; style-src 'sha256-[A-Za-z0-9+/]+=*'; base-uri 'none'; form-action 'none'$") "The policy of $Label should allow nothing but its own style element by hash (got: $policy)."
        Assert-That ($policy -notmatch "unsafe-|script-src|https?:|\*|data:") "The policy of $Label must not allow scripts, unsafe inline code, a remote host, a wildcard or data: addresses (got: $policy)."
        $style = [regex]::Match($Page, '(?s)<style>(.*?)</style>')
        Assert-That ($style.Success -and [regex]::Matches($Page, '(?i)<style').Count -eq 1) "$Label should have exactly one style element."
        if ($style.Success) {
            $sha = [System.Security.Cryptography.SHA256]::Create()
            try { $hash = 'sha256-' + [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($style.Groups[1].Value.Replace("`r`n", "`n")))) } finally { $sha.Dispose() }
            Assert-That ($policy.Contains("'$hash'")) "The style-src of $Label should be the hash of its style element ($hash)."
        }
        Assert-That ($Page.IndexOf($csp.Value, [System.StringComparison]::Ordinal) -lt $Page.IndexOf('<style>', [System.StringComparison]::Ordinal)) "The policy of $Label must come before the style element."
    }
    Assert-That ($Page -notmatch '(?i)<script|</script') "$Label has a script element."
    Assert-That ($Page -notmatch '(?is)<[a-z][^>]*\son[a-z]+\s*=') "$Label has an event handler attribute."
    Assert-That ($Page -notmatch '(?is)<[a-z][^>]*\sstyle\s*=') "$Label has a style attribute."
    Assert-That ($Page -notmatch '(?is)<[a-z][^>]*\s(href|src|action|formaction|data|poster|xlink:href)\s*=\s*[''"]?\s*(javascript|vbscript|data):' -and $Page -notmatch '(?is)<[a-z][^>]*\ssrcdoc\s*=') "$Label has a script address in an attribute."
    Assert-That ($Page -notmatch '(?i)https?://|\s(src|href|action|formaction|data|poster|srcset)\s*=\s*[''"]?\s*//') "$Label loads or links something from a host."
    Assert-That ($Page -notmatch '(?i)<(link|img|iframe|frame|object|embed|form|input|button|audio|video|source|base|meta http-equiv=.refresh)\b') "$Label has an element that loads or submits something."
    Assert-That ($Page -match "(?s)^<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'>") "$Label should declare its language and encoding."
    $h1 = [regex]::Matches($Page, '(?i)<h1\b').Count
    Assert-That ($h1 -eq 1) "$Label should have exactly one h1 (got $h1)."
    $idList = @([regex]::Matches($Page, "\sid='([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    Assert-That (@($idList | Sort-Object -Unique).Count -eq $idList.Count) "$Label uses an id twice."
    Assert-That ($Page -match "<a class='skip' href='#main'>" -and $Page -match "<main class='wrap' id='main'") "$Label should have a skip link to its main content."
    $headers = [regex]::Matches($Page, "<th scope='col'").Count
    Assert-That ($headers -eq 10) "$Label should have 10 column headers (got $headers)."
    $bodyRows = [regex]::Matches($Page, '(?s)<tbody>(.*)</tbody>')
    if ($bodyRows.Count -eq 1) {
        $trs = [regex]::Matches($bodyRows[0].Groups[1].Value, '(?s)<tr>(.*?)</tr>')
        if ($ExpectedRows -ge 0) { Assert-That ($trs.Count -eq $ExpectedRows) "$Label should have $ExpectedRows table rows (got $($trs.Count))." }
        $bad = @($trs | Where-Object { [regex]::Matches($_.Groups[1].Value, '<t[dh]\b').Count -ne 10 }).Count
        Assert-That ($bad -eq 0) "$Label has $bad row(s) that do not have 10 cells."
    }
    else { Assert-That $false "$Label should have one table body." }
    # Every status is a word (the glyph comes from the stylesheet), and a table that scrolls is a region a keyboard can reach.
    Assert-That ($Page -match "class='tablewrap' role='region' aria-label='Tenants' tabindex='0'") "$Label should make its table a focusable region."
    Assert-That ($Page -match '<caption class=.sr.>') "$Label should give its table a caption."
    Assert-That ($Page -match '@media print' -and $Page -match '@media \(prefers-color-scheme:dark\)' -and $Page -match '@media \(forced-colors:active\)') "$Label should have the dark theme, print and forced-colors rules of the report."
}
Test-PagePolicy $html 'the portfolio page' 10
Test-PagePolicy $hostileHtml 'the page of hostile names' 13
Test-PagePolicy $deltaHtml 'the delta page' 9

# ---- 8. -Redact
$red = New-Root 'red'
$redGuid1 = Get-TenantGuid 0x1a2b3c4d
$redGuid2 = Get-TenantGuid 0x2a000001
$null = Add-Run $red @{ Slug = 'zq-alpha-folder'; Leaf = 'PPCS-Review-20261101-100000'; Customer = 'Zyxwv Holdings'; Tenant = $redGuid1; When = '2026-11-01T10:00:00Z'; Score = 40; Risk = 'High'; Urgent = 0; High = 2 }
$null = Add-Run $red @{ Slug = 'zq-alpha-folder'; Leaf = 'PPCS-Review-20261201-100000'; Customer = 'Zyxwv Holdings'; Tenant = $redGuid1; When = '2026-12-01T10:00:00Z'; Score = 52; Outcome = 'INCOMPLETE'; Risk = 'High'; Urgent = 0; High = 2; Reason = 'LEAK-REASON-ALPHA'; Files = $true }
$null = Add-Run $red @{ Slug = 'zq-bravo-folder'; Leaf = 'PPCS-Review-20261205-100000'; Customer = 'Qwertyuiop Utilities'; Tenant = $redGuid2; When = '2026-12-05T10:00:00Z'; Score = $null; Outcome = 'FAILED'; Risk = 'Unrated'; Reason = 'LEAK-REASON-BRAVO'; Files = $true }
$null = Add-Run $red @{ Slug = 'zq-charlie-folder'; Leaf = 'PPCS-Review-20261206-100000'; Customer = 'Customer'; Tenant = '40000000-0000-0000-0000-000000000001'; When = '2026-12-06T10:00:00Z'; Score = 66; Redacted = $true; Files = $true }
$null = Add-Run $red @{ Slug = 'zq-delta-folder'; Leaf = 'PPCS-Review-20261107-090000'; Raw = 'garbage' }
$echoDir = Join-Path $red 'zq-echo-folder'
New-Item -ItemType Directory -Force -Path $echoDir | Out-Null
[System.IO.File]::WriteAllText((Join-Path $echoDir 'last-attempt.json'), '{"SchemaVersion":1,"TenantId":"echo.zqtenant.example","CustomerName":"Echo Zq Customer","Slug":"zq-echo-folder","StartedAt":"2026-12-19T10:00:00Z","FinishedAt":"2026-12-19T10:00:05Z","ExitCode":1,"Result":"Failed","RunFolder":"PPCS-Review-20261219-100000","Log":"zq-echo-folder-20261219-100000.log","DurationSeconds":5}')
$redOut = Join-Path $WorkPath 'red-out'
$mapDir = Join-Path $WorkPath 'red-private'
$mapFile = Join-Path $mapDir 'map.csv'
$r = Invoke-Companion @('-Path', $red, '-OutputPath', $redOut, '-Redact', '-RedactionMapPath', $mapFile, '-AsOf', $asOf)
Assert-That ($r.Code -eq 0) "-Redact should succeed (exit $($r.Code)): $($r.Err) $($r.Out)"
$redFiles = @{}
foreach ($f in $expectedFiles) { $redFiles[$f] = Read-Text (Join-Path $redOut $f) }
$leaks = @('Zyxwv', 'Qwertyuiop', '1a2b3c4d', $redGuid1, $redGuid2, '2a000001', 'zq-', 'zqtenant', 'Echo Zq', 'LEAK-REASON', 'PPCS-Review-', '40000000-0000', 'garbage')
foreach ($f in $expectedFiles) {
    foreach ($leak in $leaks) { Assert-That (-not $redFiles[$f].Contains($leak, [System.StringComparison]::OrdinalIgnoreCase)) "$f made with -Redact still holds '$leak'." }
}
$redRows = Read-Rows $redOut
$redNames = @($redRows | ForEach-Object { $_.Customer } | Sort-Object)
Assert-That (($redNames -join '|') -eq 'Tenant 01|Tenant 02|Tenant 03|Tenant 04|Unreadable run 01') "-Redact should name the tenants Tenant 01 to Tenant 04 (in the order of their tenant IDs, then the tenant that cannot be told apart) and the broken folder Unreadable run 01 (got $($redNames -join ', '))."
$redById = @{}
foreach ($row in $redRows) { $redById[$row.Customer] = $row }
Assert-That ($redById['Tenant 01'].Outcome -eq 'INCOMPLETE' -and $redById['Tenant 01'].Score -eq '52' -and $redById['Tenant 01'].Change -eq '12' -and $redById['Tenant 01'].TenantId -eq 'tenant-01' -and $redById['Tenant 01'].TenantShort -eq 'tenant-01') '-Redact must keep every number: Tenant 01 is the first tenant ID, 52 points, 12 up.'
Assert-That ($redById['Tenant 02'].Outcome -eq 'FAILED' -and $redById['Tenant 03'].Outcome -eq 'NO RUN' -and $redById['Tenant 04'].Score -eq '66' -and $redById['Tenant 04'].Notes -match 'Made with -Redact') 'The pseudonyms follow the tenant IDs: a failed tenant, a tenant with only a failed attempt, and a run that was itself redacted.'
Assert-That (@($redRows | Where-Object { $_.OutcomeReason -ne '' -or $_.ReportLink -ne '' -or $_.ExecutiveOverviewLink -ne '' -or $_.DriftReportLink -ne '' -or $_.RunFolder -ne '' }).Count -eq 0) '-Redact leaves out the outcome reasons, the run folders and the links.'
$redJson = Read-PortfolioJson $redOut
Assert-That ($redJson.Redacted -eq $true -and (@($redJson.Tenants | ForEach-Object { $_.Customer } | Sort-Object) -join '|') -eq ($redNames -join '|')) 'portfolio.json should say it is redacted and use the same pseudonyms as the CSV file.'
foreach ($name in $redNames) { Assert-That ($redFiles['portfolio.html'].Contains($name)) "The page made with -Redact should show $name." }
Assert-That ($redFiles['portfolio.html'] -match 'Redacted for sharing' -and $redFiles['portfolio.html'] -match "<span class='pill red'>Redacted</span>") 'The page should say that it is redacted.'
Assert-That ((@([regex]::Matches($redFiles['portfolio.html'], "href='([^']*)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique) -join ',') -eq '#main') 'A redacted page has no link to a run folder: its only link is the skip link.'
Test-PagePolicy $redFiles['portfolio.html'] 'the redacted page' 5
Assert-That (Test-Path -LiteralPath $mapFile) 'The redaction map should be written where -RedactionMapPath says.'
$mapText = Read-Text $mapFile
Assert-That ($mapText -match 'Zyxwv Holdings' -and $mapText.Contains($redGuid1) -and $mapText -match '"Tenant 01","Zyxwv Holdings","Customer"' -and $mapText -match '"tenant-01","1a2b3c4d') 'The map holds each pseudonym with the real name and tenant ID.'
Assert-That (-not (Test-Path -LiteralPath (Join-Path $redOut 'redaction-map.csv')) -and @(Get-ChildItem -LiteralPath $redOut -File).Count -eq 3) 'The map must not be written into the output folder.'
Assert-That ($r.Out -match 'redaction map holds the real names') 'Writing the map should warn that it holds the real names.'
# The same input gives the same files.
$null = Invoke-Companion @('-Path', $red, '-OutputPath', $redOut, '-Redact', '-RedactionMapPath', $mapFile, '-AsOf', $asOf)
foreach ($f in $expectedFiles) { Assert-That ((Read-Text (Join-Path $redOut $f)) -ceq $redFiles[$f]) "$f made with -Redact should be the same on every run." }
# A new tenant whose ID sorts first does not take a pseudonym that exists: the map keeps the numbers.
$null = Add-Run $red @{ Slug = 'zq-newcomer-folder'; Leaf = 'PPCS-Review-20261208-100000'; Customer = 'Newcomer Ltd'; Tenant = (Get-TenantGuid 1); When = '2026-12-08T10:00:00Z'; Score = 80 }
$null = Invoke-Companion @('-Path', $red, '-OutputPath', $redOut, '-Redact', '-RedactionMapPath', $mapFile, '-AsOf', $asOf)
$kept = @{}
foreach ($row in (Read-Rows $redOut)) { $kept[$row.Customer] = $row }
Assert-That ($kept['Tenant 01'].Score -eq '52' -and $kept['Tenant 02'].Outcome -eq 'FAILED' -and $kept['Tenant 03'].Outcome -eq 'NO RUN' -and $kept['Tenant 04'].Score -eq '80') 'With the map, a tenant keeps its pseudonym when a tenant is added: the newcomer gets the next number.'
Assert-That ((Read-Text $mapFile) -match 'Newcomer Ltd') 'The map should gain the new tenant.'
$noMap = Join-Path $WorkPath 'red-out-nomap'
$null = Invoke-Companion @('-Path', $red, '-OutputPath', $noMap, '-Redact', '-AsOf', $asOf)
$fresh = @{}
foreach ($row in (Read-Rows $noMap)) { $fresh[$row.Customer] = $row }
Assert-That ($fresh['Tenant 01'].Score -eq '80') 'Without a map the numbering follows the tenant IDs of this run (the newcomer is first).'
$inside = Invoke-Companion @('-Path', $red, '-OutputPath', $redOut, '-Redact', '-RedactionMapPath', (Join-Path $redOut 'map.csv'), '-AsOf', $asOf)
Assert-That ($inside.Code -eq 1 -and $inside.Err -match 'inside the output folder') "A map inside the output folder is refused (exit $($inside.Code)): $($inside.Err)"
Assert-That (-not (Test-Path -LiteralPath (Join-Path $redOut 'map.csv'))) 'A refused map must not be written.'
$ignored = Invoke-Companion @('-Path', $red, '-OutputPath', (Join-Path $WorkPath 'red-ignored'), '-RedactionMapPath', (Join-Path $mapDir 'unused.csv'), '-AsOf', $asOf)
Assert-That ($ignored.Code -eq 0 -and $ignored.Out -match '-RedactionMapPath is ignored without -Redact' -and -not (Test-Path -LiteralPath (Join-Path $mapDir 'unused.csv'))) '-RedactionMapPath without -Redact is ignored with a warning and writes nothing.'
# Without -Redact the same fixtures show the names (so the checks above are not vacuous).
$plain = Join-Path $WorkPath 'red-plain'
$null = Invoke-Companion @('-Path', $red, '-OutputPath', $plain, '-AsOf', $asOf)
Assert-That ((Read-Text (Join-Path $plain 'portfolio.csv')).Contains('Zyxwv Holdings') -and (Read-Text (Join-Path $plain 'portfolio.html')).Contains('LEAK-REASON-ALPHA')) 'Without -Redact the names and reasons are shown.'

# ---- 9. links: relative, escaped and pointing at files that exist
$links = New-Root 'links'
$weird = 'Contoso & Co #1 (100%)'
$null = Add-Run $links @{ Slug = $weird; Leaf = 'PPCS-Review-20261201-100000'; Customer = 'Weird Folder Co'; Tenant = (Get-TenantGuid 1); When = '2026-12-01T10:00:00Z'; Score = 70; Files = $true }
$uni = ([char]0x00DC) + 'n' + ([char]0x00EF) + 'code T' + ([char]0x00EB) + 'nant'
$null = Add-Run $links @{ Slug = $uni; Leaf = 'PPCS-Review-20261202-100000'; Customer = 'Unicode Folder Co'; Tenant = (Get-TenantGuid 2); When = '2026-12-02T10:00:00Z'; Score = 71; Files = @('report.html') }
$linksOut = Join-Path $WorkPath 'links-out'
$r = Invoke-Companion @('-Path', $links, '-OutputPath', $linksOut, '-AsOf', $asOf)
Assert-That ($r.Code -eq 0) "Aggregating folders with odd names should succeed: $($r.Err)"
$linkHtml = Read-Text (Join-Path $linksOut 'portfolio.html')
$hrefs = @([regex]::Matches($linkHtml, "<a href='([^']*)'>(Report|Executive overview|Drift report)</a>") | ForEach-Object { $_.Groups[1].Value })
Assert-That ($hrefs.Count -eq 4) "The page should link the four report files that exist (got $($hrefs.Count))."
foreach ($href in $hrefs) {
    Assert-That ($href -match '^\.\./links/[A-Za-z0-9._~%/-]+$' -and $href -notmatch '%2F|\.\./\.\./') "A link should be relative, with every character that is not a letter, digit or one of ._~- escaped (got $href)."
    $resolved = [System.IO.Path]::GetFullPath((Join-Path $linksOut ([System.Uri]::UnescapeDataString($href).Replace('/', '\'))))
    Assert-That (Test-Path -LiteralPath $resolved -PathType Leaf) "The link $href should resolve to a file that exists (resolved to $resolved)."
}
Assert-That ($linkHtml -match [regex]::Escape('Contoso%20%26%20Co%20%231%20%28100%25%29')) 'A space, an ampersand, a hash, parentheses and a percent sign in a folder name are escaped.'
$lr = Read-Rows $linksOut
Assert-That ((@($lr | ForEach-Object { $_.ReportLink } | Where-Object { $_ }).Count) -eq 2 -and @($lr | Where-Object { $_.ReportLink -like '../links/Contoso*' }).Count -eq 1) 'The CSV file should carry the same relative links.'
Assert-That ((@($lr | Where-Object { $_.Customer -eq 'Weird Folder Co' })[0].RunFolder) -eq '../links/Contoso & Co #1 (100%)/PPCS-Review-20261201-100000') 'The run folder column should show the readable relative path.'
Test-PagePolicy $linkHtml 'the page with odd folder names' 2

# ---- 10. -Sort, -TopN, several roots, a flat root, links that are not followed, -WhatIf and refusals
function Get-OrderOf {
    param([string]$Dir)
    return (@(Read-Rows $Dir | ForEach-Object { if ($_.Kind -eq 'Unreadable') { 'unreadable' } else { $_.Customer } }) -join ', ')
}
$sortCases = [ordered]@{
    Worst = 'unreadable, Failing Co, Unreliable Co, Unrated Co, Contoso Energy, Gamma Co, Beta Co, Alpha Co, Fabrikam Test, Old Stale Inc'
    Customer = 'Alpha Co, Beta Co, unreadable, Contoso Energy, Fabrikam Test, Failing Co, Gamma Co, Old Stale Inc, Unrated Co, Unreliable Co'
    Score = 'Beta Co, Alpha Co, Gamma Co, Contoso Energy, Fabrikam Test, Old Stale Inc, unreadable, Failing Co, Unreliable Co, Unrated Co'
    Change = 'Fabrikam Test, Contoso Energy, unreadable, Failing Co, Unreliable Co, Unrated Co, Gamma Co, Beta Co, Alpha Co, Old Stale Inc'
    Age = 'Old Stale Inc, Alpha Co, Beta Co, Gamma Co, Contoso Energy, Fabrikam Test, Unreliable Co, Failing Co, Unrated Co, unreadable'
}
foreach ($mode in $sortCases.Keys) {
    $out = Join-Path $WorkPath "sort-$mode"
    $r = Invoke-Companion @('-Path', $agg, '-OutputPath', $out, '-Sort', $mode, '-AsOf', $asOf)
    Assert-That ($r.Code -eq 0) "-Sort $mode should succeed: $($r.Err)"
    Assert-That ((Get-OrderOf $out) -eq $sortCases[$mode]) "-Sort $mode should order the rows $($sortCases[$mode]) (got $(Get-OrderOf $out))."
    $ranks = @(Read-Rows $out | ForEach-Object { [int]$_.Rank })
    Assert-That (@($ranks | Sort-Object -Unique).Count -eq 10 -and $ranks.Count -eq 10) "-Sort $mode keeps the worst-first rank in the Rank column."
    $page = Read-Text (Join-Path $out 'portfolio.html')
    $pageOrder = @([regex]::Matches($page, "<tr><td class='num'>(\d+)</td>") | ForEach-Object { [int]$_.Groups[1].Value })
    Assert-That (($pageOrder -join ',') -eq ($ranks -join ',')) "-Sort $mode orders the page the same way as the CSV file."
    Assert-That ($page -match $(switch ($mode) { 'Worst' { '<h2>Tenants, worst first</h2>' } 'Customer' { '<h2>Tenants, by customer name</h2>' } 'Score' { '<h2>Tenants, by maturity score, lowest first</h2>' } 'Change' { '<h2>Tenants, by change, the biggest drop first</h2>' } 'Age' { '<h2>Tenants, by age, the oldest run first</h2>' } })) "The heading of the page should say how -Sort $mode orders the rows."
}
$badSort = Invoke-Companion @('-Path', $agg, '-Sort', 'Nonsense')
Assert-That ($badSort.Code -ne 0 -and $badSort.Err -match 'Sort') 'An unknown -Sort should be refused.'
$topOut = Join-Path $WorkPath 'topn'
$r = Invoke-Companion @('-Path', $agg, '-OutputPath', $topOut, '-TopN', '3', '-AsOf', $asOf)
$topHtml = Read-Text (Join-Path $topOut 'portfolio.html')
Assert-That ($r.Code -eq 0 -and [regex]::Matches($topHtml, "<tr><td class='num'>\d+</td>").Count -eq 3) '-TopN 3 should show three rows on the page.'
Assert-That ($topHtml -match 'Showing 3 of 10 rows \(-TopN 3\)\. Every row is in portfolio\.csv and portfolio\.json, and the totals above cover every tenant') 'The page should say that it shows 3 of 10 rows, never cut them silently.'
Assert-That ((Read-Rows $topOut).Count -eq 10 -and @((Read-PortfolioJson $topOut).Tenants).Count -eq 10 -and (Read-PortfolioJson $topOut).Totals.Tenants -eq 9) '-TopN limits only the page: the CSV and JSON files and the totals cover every row.'
Test-PagePolicy $topHtml 'the page with -TopN' 3

$rootA = New-Root 'multi-a'
$rootB = New-Root 'multi-b'
$null = Add-Run $rootA @{ Slug = 'one'; Leaf = 'PPCS-Review-1'; Customer = 'Root A Tenant'; Tenant = (Get-TenantGuid 1); When = '2026-12-01T10:00:00Z'; Score = 60 }
$null = Add-Run $rootB @{ Slug = 'two'; Leaf = 'PPCS-Review-1'; Customer = 'Root B Tenant'; Tenant = (Get-TenantGuid 2); When = '2026-12-02T10:00:00Z'; Score = 61 }
$multiOut = Join-Path $WorkPath 'multi-out'
$r = Invoke-Companion @('-Path', "$rootA;$rootB;$rootA", '-OutputPath', $multiOut, '-AsOf', $asOf)
$mr = Read-Rows $multiOut
Assert-That ($r.Code -eq 0 -and $mr.Count -eq 2 -and (@($mr | ForEach-Object { $_.Customer } | Sort-Object) -join ',') -eq 'Root A Tenant,Root B Tenant') "Several roots separated by semicolons are read together, and a root named twice is read once (got $(($mr | ForEach-Object { $_.Customer }) -join ','))."
Assert-That (@($mr | Where-Object { $_.RunFolder -like '../multi-*/*' }).Count -eq 2) 'Run folders under several roots are linked relative to the output folder.'

$flat = New-Root 'flat'
$null = Add-Run $flat @{ Leaf = 'PPCS-Review-20261101-100000'; Customer = 'Flat Co'; Tenant = (Get-TenantGuid 1); When = '2026-11-01T10:00:00Z'; Score = 50 }
$null = Add-Run $flat @{ Leaf = 'PPCS-Review-20261201-100000'; Customer = 'Flat Co'; Tenant = (Get-TenantGuid 1); When = '2026-12-01T10:00:00Z'; Score = 58 }
$null = Add-Run $flat @{ Leaf = 'PPCS-Review-20261202-100000'; Customer = 'Other Flat Co'; Tenant = (Get-TenantGuid 2); When = '2026-12-02T10:00:00Z'; Score = 70 }
$null = Invoke-Companion @('-Path', $flat, '-AsOf', $asOf)
$fr = @{}
foreach ($row in (Read-Rows $flat)) { $fr[$row.Customer] = $row }
Assert-That ($fr.Count -eq 2 -and $fr['Flat Co'].Runs -eq '2' -and $fr['Flat Co'].Change -eq '8') 'A flat folder of run folders is grouped by tenant ID: two runs of Flat Co, 8 points up.'
$self = New-Root 'selfrun'
Copy-Item -LiteralPath (Join-Path $contosoDir 'run-summary.json') -Destination (Join-Path $self 'run-summary.json')
$selfOut = Join-Path $WorkPath 'selfrun-out'
$r = Invoke-Companion @('-Path', $self, '-OutputPath', $selfOut, '-AsOf', $asOf)
Assert-That ($r.Code -eq 0 -and (Read-Rows $selfOut).Count -eq 1) 'A path that is itself a run folder is one run.'
$sameAsRun = Invoke-Companion @('-Path', $self, '-AsOf', $asOf)
Assert-That ($sameAsRun.Code -eq 1 -and $sameAsRun.Err -match 'is a review run folder') "The portfolio files do not belong in a run folder (exit $($sameAsRun.Code)): $($sameAsRun.Err)"
Assert-That (@(Get-ChildItem -LiteralPath $self -File).Count -eq 1) 'A refused output folder is not written to.'

# The scan goes three folders below a root, and a junction is not followed.
$deep = New-Root 'depth'
$null = Add-Run $deep @{ Slug = 'a\b'; Leaf = 'PPCS-Review-1'; Customer = 'Three Deep'; Tenant = (Get-TenantGuid 1); When = '2026-12-01T10:00:00Z'; Score = 60 }
$null = Add-Run $deep @{ Slug = 'a\b\c'; Leaf = 'PPCS-Review-1'; Customer = 'Four Deep'; Tenant = (Get-TenantGuid 2); When = '2026-12-01T10:00:00Z'; Score = 60 }
$null = Invoke-Companion @('-Path', $deep, '-AsOf', $asOf)
Assert-That ((@(Read-Rows $deep | ForEach-Object { $_.Customer }) -join ',') -eq 'Three Deep') 'A run folder three levels below the root is found; one four levels down is not (the documented limit).'
$jroot = New-Root 'junction'
$jother = New-Root 'junction-other'
$null = Add-Run $jroot @{ Slug = 'real'; Leaf = 'PPCS-Review-1'; Customer = 'Real Tenant'; Tenant = (Get-TenantGuid 1); When = '2026-12-01T10:00:00Z'; Score = 60 }
$null = Add-Run $jother @{ Slug = 'elsewhere'; Leaf = 'PPCS-Review-1'; Customer = 'Behind A Link'; Tenant = (Get-TenantGuid 2); When = '2026-12-01T10:00:00Z'; Score = 60 }
$linkMade = $false
try { $null = New-Item -ItemType Junction -Path (Join-Path $jroot 'link') -Target $jother; $linkMade = $true } catch { Write-Verbose "No junction could be made here: $($_.Exception.Message)" }
if ($linkMade) {
    $null = Invoke-Companion @('-Path', $jroot, '-AsOf', $asOf)
    Assert-That ((@(Read-Rows $jroot | ForEach-Object { $_.Customer }) -join ',') -eq 'Real Tenant') 'A junction under the root is not followed, so a link cannot pull in a folder from elsewhere.'
    (Get-Item -LiteralPath (Join-Path $jroot 'link')).Delete()
}

# -WhatIf writes nothing, and the refusals say what is wrong.
$whatIfOut = Join-Path $WorkPath 'whatif-out'
$r = Invoke-Companion @('-Path', $agg, '-OutputPath', $whatIfOut, '-WhatIf', '-AsOf', $asOf)
Assert-That ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $whatIfOut) -and $r.Out -match 'What if: Performing the operation "Write" on target' -and $r.Out -match 'Nothing was written \(-WhatIf\)') "-WhatIf should write nothing and not even create the output folder (exit $($r.Code)): $($r.Out)"
$missing = Invoke-Companion @('-Path', (Join-Path $WorkPath 'no-such-folder'))
Assert-That ($missing.Code -eq 1 -and $missing.Err -match 'ERROR: The folder .* does not exist\.' -and $missing.Err -match 'Try: ') "A missing -Path is a mistake in an input: ERROR and Try, exit 1 (got $($missing.Code): $($missing.Err))."
$empty = New-Root 'nothing'
$none = Invoke-Companion @('-Path', $empty)
Assert-That ($none.Code -eq 1 -and $none.Err -match 'No review run was found' -and @(Get-ChildItem -LiteralPath $empty).Count -eq 0) 'A folder with no run in it is refused and nothing is written.'
$noPath = Invoke-Companion @()
Assert-That ($noPath.Code -eq 1 -and $noPath.Err -match '-Path is required') 'Starting with no -Path is refused with what to do.'
$aFile = Join-Path $WorkPath 'a-file.txt'
[System.IO.File]::WriteAllText($aFile, 'x')
$fileOut = Invoke-Companion @('-Path', $agg, '-OutputPath', $aFile)
Assert-That ($fileOut.Code -eq 1 -and $fileOut.Err -match 'is a file') 'An -OutputPath that is a file is refused.'

# ---- 11. 1, 10 and 500 tenants: the page works, and the time and the memory stay bounded
$perfBase = $sampleText
foreach ($needle in '"Customer": "Contoso Energy",', '"Tenant": "5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35",', '"GeneratedAt": "2026-12-14T10:00:00Z",', '"Overall": 62,') {
    if (-not $perfBase.Contains($needle)) { throw "The sample run-summary.json no longer holds $needle, so the large fixtures cannot be built from it." }
}
function Add-FastRuns {
    # Three runs for each of $Count tenants, written with .NET calls (1,500 files); the text is the real sample with another customer, tenant, date and score.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'It adds the runs of many tenants at once.')]
    param([string]$Root, [int]$Count)
    for ($i = 1; $i -le $Count; $i++) {
        $slug = 'tenant-{0:D4}' -f $i
        foreach ($run in @(@('20261015', '2026-10-15T10:00:00Z', 0), @('20261114', '2026-11-14T10:00:00Z', 3), @('20261214', '2026-12-14T10:00:00Z', 8))) {
            $dir = Join-Path (Join-Path $Root $slug) "PPCS-Review-$($run[0])-100000"
            [void][System.IO.Directory]::CreateDirectory($dir)
            $score = 20 + (($i * 7 + $run[2]) % 75)
            $t = $perfBase.Replace('"Customer": "Contoso Energy",', ('"Customer": "Tenant Fixture {0:D4}",' -f $i)).Replace('"Tenant": "5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35",', ('"Tenant": "{0}",' -f (Get-TenantGuid $i))).Replace('"GeneratedAt": "2026-12-14T10:00:00Z",', ('"GeneratedAt": "{0}",' -f $run[1])).Replace('"Overall": 62,', ('"Overall": {0},' -f $score))
            [System.IO.File]::WriteAllText((Join-Path $dir 'run-summary.json'), $t)
        }
    }
}
foreach ($count in 1, 10, 500) {
    $big = New-Root "perf-$count"
    Add-FastRuns $big $count
    $r = Invoke-Companion @('-Path', $big, '-AsOf', $asOf) -TimeoutSeconds 280
    $limitSeconds = if ($count -ge 500) { 150 } else { 40 }
    Assert-That ($r.Code -eq 0 -and $r.Err -eq '') "$count tenant(s) should aggregate (exit $($r.Code)): $($r.Err)"
    Assert-That ($r.Seconds -lt $limitSeconds) "$count tenant(s) should take less than $limitSeconds seconds (took $([int]$r.Seconds))."
    Assert-That ($r.PeakBytes -lt 800MB) "$count tenant(s) should stay under 800 MB of memory (peak $([int]($r.PeakBytes / 1MB)) MB): findings.json and the evidence files are never read, and no run is kept after its row is built."
    Write-Output ("INFO: {0} tenant(s), {1} run folders: {2:N1} s, peak {3} MB" -f $count, ($count * 3), $r.Seconds, [int]($r.PeakBytes / 1MB))
    $bigRows = Read-Rows $big
    Assert-That ($bigRows.Count -eq $count -and (@($bigRows | ForEach-Object { [int]$_.Rank } | Sort-Object -Unique).Count -eq $count)) "$count tenant(s) should give $count rows with distinct ranks."
    Assert-That (@($bigRows | Where-Object { $_.Runs -eq '3' -and $_.ScoreHistory -match '^\d+ \d+ \d+$' }).Count -eq $count) 'Every tenant should show its three runs and a history of three scores.'
    $bigJson = Read-PortfolioJson $big
    Assert-That (@($bigJson.Tenants).Count -eq $count -and $bigJson.Totals.Tenants -eq $count -and $bigJson.Totals.RunFolders -eq ($count * 3)) "portfolio.json should hold $count tenants and count $($count * 3) run folders."
    $bigPage = Read-Text (Join-Path $big 'portfolio.html')
    Test-PagePolicy $bigPage "the page of $count tenant(s)" $count
    if ($count -ge 500) {
        Assert-That ($bigPage.Length -lt 6MB) "The page of 500 tenants should stay under 6 MB (it is $([int]($bigPage.Length / 1KB)) KB)."
        $order = @($bigRows | ForEach-Object { [int]$_.Rank })
        Assert-That (($order -join ',') -eq ((1..$count) -join ',')) 'The rows of a large portfolio are in rank order.'
        $r2 = Invoke-Companion @('-Path', $big, '-OutputPath', (Join-Path $WorkPath 'perf-500-top'), '-TopN', '50', '-AsOf', $asOf) -TimeoutSeconds 280
        Assert-That ($r2.Code -eq 0 -and [regex]::Matches((Read-Text (Join-Path $WorkPath 'perf-500-top\portfolio.html')), "<tr><td class='num'>\d+</td>").Count -eq 50) '-TopN 50 should show 50 rows of 500.'
    }
}

# ---- 12. run mode against a stub review script: the plan, -WhatIf and the tenant file
# The stub stands in for Invoke-PPCSReview.ps1. It records what it was given and what its environment looked like (one trace file per process), writes a run folder like a review would, and exits as told.
$stubText = @'
# Stand-in for Invoke-PPCSReview.ps1, started by tools\Test-Portfolio.ps1. Not a review.
$received = @($args | ForEach-Object { [string]$_ })
$opt = @{}
for ($i = 0; $i -lt $received.Count; $i++) {
    if ($received[$i] -match '^-([A-Za-z]+)$') {
        $name = $Matches[1]
        if (($i + 1) -lt $received.Count -and $received[$i + 1] -notmatch '^-[A-Za-z]') { $opt[$name] = $received[$i + 1]; $i++ } else { $opt[$name] = $true }
    }
}
$traceDir = [System.Environment]::GetEnvironmentVariable('PPCS_STUB_TRACE')
$trace = [ordered]@{
    Pid = $PID
    Args = $received
    Edition = $PSVersionTable.PSEdition
    HostName = [System.IO.Path]::GetFileNameWithoutExtension((Get-Process -Id $PID).Path)
    CommandLine = @([System.Environment]::GetCommandLineArgs())
    Cwd = (Get-Location).Path
    DotSource = ($null -ne [System.Environment]::GetEnvironmentVariable('PPCS_DOTSOURCE'))
    SecretLength = ([string][System.Environment]::GetEnvironmentVariable('PPCS_CLIENT_SECRET')).Length
    StartTicks = [datetime]::UtcNow.Ticks
    EndTicks = 0
    GrandchildPid = 0
    StdinEof = $null
}
function Save-Trace {
    if ($traceDir) { [System.IO.File]::WriteAllText((Join-Path $traceDir "$PID.json"), (ConvertTo-Json -InputObject $trace -Depth 4)) }
}
Save-Trace
if ($opt.ContainsKey('StubReadInput')) {
    $line = [System.Console]::In.ReadLine()
    $trace.StdinEof = ($null -eq $line)
    Save-Trace
}
if ($opt.ContainsKey('StubChild')) {
    $childSeconds = if ($opt.ContainsKey('StubChildSeconds')) { [int]$opt['StubChildSeconds'] } else { 30 }
    $psi = [System.Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
    foreach ($a in @('-NoProfile', '-NonInteractive', '-Command', "Start-Sleep -Seconds $childSeconds")) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $child = [System.Diagnostics.Process]::Start($psi)
    $trace.GrandchildPid = $child.Id
    Save-Trace
}
[System.Console]::Out.WriteLine("STUB-STDOUT-MARKER tenant=$($opt['TenantId'])")
[System.Console]::Error.WriteLine('STUB-STDERR-MARKER')
if ($opt.ContainsKey('StubSleep')) { Start-Sleep -Milliseconds ([int]([double]$opt['StubSleep'] * 1000)) }
if (-not $opt.ContainsKey('StubNoRun')) {
    $sample = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'sample-run-summary.json'))
    $tenant = [string]$opt['TenantId']
    $guid = if ($tenant -match '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$') { $tenant.ToLowerInvariant() } else { ([guid]::new([System.Security.Cryptography.MD5]::HashData([System.Text.Encoding]::UTF8.GetBytes($tenant.ToLowerInvariant())))).ToString() }
    $score = if ($opt.ContainsKey('StubScore')) { [int]$opt['StubScore'] } else { 70 }
    $class = if ($opt.ContainsKey('StubOutcome')) { [string]$opt['StubOutcome'] } else { 'OK' }
    $text = $sample.Replace('"Customer": "Contoso Energy",', ('"Customer": ' + (ConvertTo-Json -InputObject ([string]$opt['CustomerName']) -Compress) + ','))
    $text = $text.Replace('"Tenant": "5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35",', ('"Tenant": "' + $guid + '",'))
    $text = $text.Replace('"GeneratedAt": "2026-12-14T10:00:00Z",', ('"GeneratedAt": "' + [datetime]::UtcNow.ToString('s') + 'Z",'))
    $text = $text.Replace('"Overall": 62,', ('"Overall": ' + $score + ','))
    $text = [regex]::Replace($text, '(?s)"Outcome": \{.*?\n  \}', ('"Outcome": { "Class": "' + $class + '", "Reasons": [] }'), 1)
    [void][System.IO.Directory]::CreateDirectory($opt['OutputPath'])
    [System.IO.File]::WriteAllText((Join-Path $opt['OutputPath'] 'run-summary.json'), $text)
}
$trace.EndTicks = [datetime]::UtcNow.Ticks
Save-Trace
exit $(if ($opt.ContainsKey('StubExit')) { [int]$opt['StubExit'] } else { 0 })
'@
$stubErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($stubText, [ref]$null, [ref]$stubErrors)
Assert-That ($stubErrors.Count -eq 0) "The stub review script has $($stubErrors.Count) parse error(s): $(@($stubErrors | Select-Object -First 2 | ForEach-Object { $_.Message }) -join ' | ')"
$stubDir = Join-Path $WorkPath 'stub'
New-Item -ItemType Directory -Force -Path $stubDir | Out-Null
$stubPath = Join-Path $stubDir 'Invoke-PPCSReview.ps1'
[System.IO.File]::WriteAllText($stubPath, $stubText)
[System.IO.File]::WriteAllText((Join-Path $stubDir 'sample-run-summary.json'), $sampleText)

$secretValue = 'PPCS-TEST-SECRET-' + [guid]::NewGuid().ToString('N')
$clientGuid = '7c1b2a3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d'
$thumb = 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678'
$sha256 = ('0123456789abcdef' * 4)

function Write-ConfigFile {
    param([string]$Name, [string]$Text)
    $dir = Join-Path $WorkPath 'configs'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $p = Join-Path $dir $Name
    [System.IO.File]::WriteAllText($p, $Text, [System.Text.UTF8Encoding]::new($false))
    return $p
}
# Runs the companion in run mode with the stub. The environment has the trace folder, so every started review leaves a trace file there.
function Invoke-RunMode {
    param([string]$Name, [string]$ConfigFile, [string[]]$Extra = @(), [hashtable]$Environment = @{}, [string]$Root = '', [int]$TimeoutSeconds = 150, [string]$Review = $stubPath)
    if (-not $Root) { $Root = New-Root "run-$Name" }
    $traceDir = Join-Path $WorkPath "trace-$Name"
    if (-not (Test-Path -LiteralPath $traceDir)) { New-Item -ItemType Directory -Force -Path $traceDir | Out-Null }
    $childEnvironment = @{ PPCS_STUB_TRACE = $traceDir } + $Environment
    $r = Invoke-Companion (@('-Path', $Root, '-ConfigPath', $ConfigFile, '-ReviewScriptPath', $Review) + $Extra) -Environment $childEnvironment -TimeoutSeconds $TimeoutSeconds
    return [pscustomobject]@{ Root = $Root; Trace = $traceDir; Config = $ConfigFile; Result = $r; Text = ($r.Out + "`n" + $r.Err) }
}
function Read-JsonFile {
    param([string]$File)
    return (Get-Content -LiteralPath $File -Raw -Encoding UTF8 | ConvertFrom-Json)
}
# The traces of one run, by the name of the folder that holds the run folder (the slug).
function Get-TraceMap {
    param([string]$Dir)
    $map = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Filter '*.json' -ErrorAction SilentlyContinue)) {
        $t = Read-JsonFile $f.FullName
        $a = @($t.Args)
        $i = [array]::IndexOf($a, '-OutputPath')
        if ($i -lt 0) { continue }
        $map[(Split-Path -Leaf (Split-Path -Parent ([string]$a[$i + 1])))] = $t
    }
    return $map
}
function Test-ProcessGone {
    param([int]$ProcessId)
    try { $p = [System.Diagnostics.Process]::GetProcessById($ProcessId) } catch { return $true }
    try { return $p.HasExited } finally { $p.Dispose() }
}
function Assert-Rejected {
    param([string]$Label, [string]$ConfigFile, [string[]]$Expect = @(), [string[]]$Absent = @(), [string[]]$Extra = @())
    $slug = ($Label -replace '[^A-Za-z0-9]+', '-').Trim('-').ToLowerInvariant()
    $run = Invoke-RunMode "bad-$slug" $ConfigFile (@('-WhatIf') + $Extra) -Environment @{ PPCS_CLIENT_SECRET = $secretValue }
    $r = $run.Result
    Assert-That ($r.Code -eq 1) "$Label should be refused with exit code 1 (exit $($r.Code))."
    Assert-That ($r.Err -match '(?m)^ERROR: ') "$Label should print ERROR: on the error stream: $($r.Err)"
    Assert-That ($r.Err -match '(?m)^Try: ') "$Label should print a Try: line."
    foreach ($e in $Expect) { Assert-That ($r.Err -match $e) "$Label should say '$e': $($r.Err)" }
    foreach ($a in $Absent) { Assert-That (-not $run.Text.Contains($a)) "$Label must never repeat the value '$a'." }
    Assert-That (-not $run.Text.Contains($secretValue)) "$Label must never print the secret of the environment."
    Assert-That (@(Get-ChildItem -LiteralPath $run.Trace -ErrorAction SilentlyContinue).Count -eq 0) "$Label must start no review."
    Assert-That (@(Get-ChildItem -LiteralPath $run.Root -Force).Count -eq 0) "$Label must create nothing in the root."
    return $run
}

# ---- 12.1 a valid tenant file: the plan, and -WhatIf starts and writes nothing
$customRoot = Join-Path $WorkPath 'custom-root'
$validJson = @"
{
  "Defaults": { "TimeoutMinutes": 90, "ReviewArguments": ["-ClientId", "$clientGuid", "-Profile", "Quick"] },
  "Tenants": [
    { "TenantId": "contoso.onmicrosoft.com", "CustomerName": "Contoso", "ReviewArguments": ["-AuthMethod", "Certificate", "-CertificateThumbprint", "$thumb", "-Redact"] },
    { "TenantId": "$(Get-TenantGuid 2)", "CustomerName": "Contoso", "TimeoutMinutes": 0.5, "ReviewArguments": ["-AuthMethod", "ClientSecret", "-Source", "https://graph.microsoft.com/v1.0/organization", "-Digest", "$sha256", "-CertificatePath", "C:\\ppcs\\certs\\contoso-production-certificate-2026.pfx"] },
    { "TenantId": "$(Get-TenantGuid 3)", "CustomerName": "Soci\u00e9t\u00e9 G\u00e9n\u00e9rale", "Slug": "sg-prod", "OutputRoot": "$($customRoot.Replace('\', '\\'))" },
    { "TenantId": "$(Get-TenantGuid 4)", "CustomerName": "\u65e5\u672c\u8a9e", "ReviewArguments": ["-AuthMethod", "Az"] },
    { "TenantId": "$(Get-TenantGuid 5)", "Enabled": false }
  ]
}
"@
$validFile = Write-ConfigFile 'valid.json' $validJson
$plan = Invoke-RunMode 'plan' $validFile @('-WhatIf', '-MaxParallel', '3') -Environment @{ PPCS_CLIENT_SECRET = $secretValue }
$pr = $plan.Result
Assert-That ($pr.Code -eq 0 -and $pr.Err -eq '') "A valid tenant file with -WhatIf should exit with 0 and print no error (exit $($pr.Code)): $($pr.Err)"
Assert-That ($plan.Text -match 'Plan: 4 reviews for 5 tenants, 3 at a time\.') "The plan should count 4 reviews for 5 tenants: $($plan.Text)"
$slugLines = @([regex]::Matches($plan.Text, '(?m)^\s*\[(\d)\] (\S+)(.*)$') | ForEach-Object { "$($_.Groups[1].Value)=$($_.Groups[2].Value)" })
Assert-That ((($slugLines | Select-Object -First 4) -join ',') -eq '1=contoso,2=contoso-2,3=sg-prod,4=tenant') "The slugs should be made from the names (a second Contoso gets -2, a name with no letters becomes 'tenant', a given Slug is kept): $($slugLines -join ',')"
Assert-That ($plan.Text -match '(?m)^\s*\[5\] \S+ \(disabled: Enabled is false\)') 'A tenant with Enabled false should be listed as disabled.'
Assert-That ($plan.Text.Contains("Folder:  $($plan.Root)\contoso") -and $plan.Text.Contains("Folder:  $customRoot")) 'The plan should show the folder of every tenant (OutputRoot where it is given).'
# The command is printed the way the runner quotes an argument: in double quotes when it holds a space or a double quote.
function ConvertTo-CommandText {
    param([string[]]$Argument)
    return ((@($Argument) | ForEach-Object { if ($_.Length -eq 0 -or $_ -match '[\s"]') { '"' + $_.Replace('"', '\"') + '"' } else { $_ } }) -join ' ')
}
$expectedCommand = ConvertTo-CommandText @('-NoProfile', '-NonInteractive', '-File', $stubPath, '-TenantId', 'contoso.onmicrosoft.com', '-OutputPath', "$($plan.Root)\contoso\PPCS-Review-<timestamp>", '-CustomerName', 'Contoso', '-ClientId', $clientGuid, '-Profile', 'Quick', '-AuthMethod', 'Certificate', '-CertificateThumbprint', $thumb, '-Redact')
Assert-That ($plan.Text.Contains($expectedCommand)) "The plan should print the whole command: pwsh -NoProfile -NonInteractive -File, the tenant, the output folder, the customer name, then the defaults and the entry's own parameters. Wanted: $expectedCommand"
Assert-That ($plan.Text -match '(?m)^\s*Command:\s+"?[^\r\n]*pwsh(\.exe)?"? -NoProfile') 'The command should start the pwsh executable.'
Assert-That ($plan.Text -notmatch '(?i)powershell\.exe') 'The plan should never name Windows PowerShell.'
Assert-That ($plan.Text -match 'Timeout: 90 minutes' -and $plan.Text -match 'Timeout: 0\.5 minutes') 'The plan should show the timeout of every review (the default from Defaults and the entry''s own).'
Assert-That ($plan.Text -match 'thousands of calls' -and $plan.Text -match '-MaxParallel 3') '-MaxParallel above 1 should warn that every review already makes thousands of calls.'
Assert-That ($plan.Text -match 'Nothing was started and nothing was written \(-WhatIf\)') '-WhatIf should say that nothing was started.'
Assert-That ([regex]::Matches($plan.Text, 'What if: Performing the operation').Count -eq 4) '-WhatIf should report one operation for each of the 4 enabled tenants.'
Assert-That (-not $plan.Text.Contains($secretValue)) 'The plan must not print the secret of the environment.'
Assert-That (@(Get-ChildItem -LiteralPath $plan.Trace).Count -eq 0) '-WhatIf must start no review.'
Assert-That (@(Get-ChildItem -LiteralPath $plan.Root -Force).Count -eq 0) '-WhatIf must create nothing (no tenant folder, no _logs folder, no portfolio file).'
Assert-That (-not (Test-Path -LiteralPath $customRoot)) '-WhatIf must not create the OutputRoot folder of a tenant.'
$serial = Invoke-RunMode 'plan-serial' $validFile @('-WhatIf')
Assert-That ($serial.Result.Code -eq 0 -and $serial.Text -match 'Plan: 4 reviews for 5 tenants, 1 at a time\.' -and $serial.Text -notmatch 'thousands of calls') 'One review at a time (the default) should not warn.'
# A drive that does not exist here is refused with a clear message when it is used (an enabled tenant, -Path, -OutputPath), not with an unexpected error; a tenant that is switched off may name one.
if ($IsWindows) {
    $freeDrive = @('Z', 'Y', 'X', 'W', 'V', 'U', 'T') | Where-Object { -not (Test-Path -LiteralPath "$($_):\") } | Select-Object -First 1
    if ($freeDrive) {
        $driveEntry = { param($Enabled) ConvertTo-Json -InputObject @([ordered]@{ TenantId = 'drive.onmicrosoft.com'; CustomerName = 'Drive'; OutputRoot = "${freeDrive}:\reviews\drive"; Enabled = $Enabled }) -Depth 4 }
        $driveRun = Assert-Rejected 'an OutputRoot on a drive that does not exist' (Write-ConfigFile 'missing-drive.json' (& $driveEntry $true)) @('Tenant 1: OutputRoot is on a drive that does not exist on this computer')
        Assert-That (-not $driveRun.Text.Contains('unexpected error')) 'A drive that does not exist should not end in an unexpected error.'
        $driveOff = Invoke-RunMode 'missing-drive-off' (Write-ConfigFile 'missing-drive-off.json' (& $driveEntry $false)) @('-WhatIf')
        Assert-That ($driveOff.Result.Code -eq 0 -and $driveOff.Text -match 'Plan: 0 reviews for 1 tenant') "A tenant that is switched off may name a drive that does not exist here (exit $($driveOff.Result.Code)): $($driveOff.Result.Err)"
        $driveOut = Invoke-Companion @('-Path', $plan.Root, '-OutputPath', "${freeDrive}:\out")
        Assert-That ($driveOut.Code -eq 1 -and $driveOut.Err -match 'is on a drive that does not exist on this computer' -and $driveOut.Err -notmatch 'unexpected error') "An -OutputPath on a drive that does not exist should be refused with a clear message (exit $($driveOut.Code)): $($driveOut.Err)"
        $drivePath = Invoke-Companion @('-Path', "${freeDrive}:\runs")
        Assert-That ($drivePath.Code -eq 1 -and $drivePath.Err -match 'is on a drive that does not exist on this computer') "A -Path on a drive that does not exist should be refused with a clear message (exit $($drivePath.Code)): $($drivePath.Err)"
    }
}
$noPathRun = Invoke-Companion @('-ConfigPath', $validFile, '-ReviewScriptPath', $stubPath, '-WhatIf')
Assert-That ($noPathRun.Code -eq 1 -and $noPathRun.Err -match '-Path is required') 'Run mode without -Path should say that -Path is required.'
$missingReview = Invoke-RunMode 'missing-review' $validFile @('-WhatIf') -Review (Join-Path $WorkPath 'no-such-review.ps1')
Assert-That ($missingReview.Result.Code -eq 1 -and $missingReview.Result.Err -match 'The review script .* does not exist') 'A review script that does not exist should be refused with a clear message.'
# Without -ReviewScriptPath the review script is the one next to the companions folder (only checkable for the real companion, not for a copy).
$repoReview = Join-Path (Split-Path -Parent (Split-Path -Parent $ScriptPath)) 'Invoke-PPCSReview.ps1'
if (Test-Path -LiteralPath $repoReview) {
    $defaultRoot = New-Root 'run-default-review'
    $d = Invoke-Companion @('-Path', $defaultRoot, '-ConfigPath', $validFile, '-WhatIf')
    Assert-That ($d.Code -eq 0 -and ($d.Out + $d.Err).Contains("-File $repoReview ")) "The default -ReviewScriptPath should be Invoke-PPCSReview.ps1 next to the companions folder ($repoReview): $($d.Err)"
}

# ---- 12.2 a tenant file that holds a secret, or any other mistake, is refused before anything starts, and the message never repeats the value
$jwt = 'eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.c2lnbmF0dXJlLXZhbHVlLWhlcmU'
$entraSecret = 'abc8Q~Xy7Zt3Lm9Pq2Rs5Uv8Wx1Yz4Ab6Cd0Ef'
$opaque = 'Zk3Yq9Lm2Xv7Bn5Tr8Wc4Hd6Jf1Ps0Ga'
$secretCase = @(
    @{ Id = 't01.onmicrosoft.com'; Extra = @{ ClientSecret = 'hunter2hunter2' }; Expect = "Tenant 1: the field 'ClientSecret' looks like a secret" }
    @{ Id = 't02.onmicrosoft.com'; Args = @('-ClientSecret', 'hunter2-two'); Expect = 'Tenant 2: the parameter -ClientSecret looks like a secret' }
    @{ Id = 't03.onmicrosoft.com'; Args = @('-Password:hunter2-three'); Expect = 'Tenant 3: the parameter -Password looks like a secret' }
    @{ Id = 't04.onmicrosoft.com'; Args = @('-Note', $jwt); Expect = 'Tenant 4: ReviewArguments item 2 looks like a secret' }
    @{ Id = 't05.onmicrosoft.com'; Args = @("-Note:$jwt"); Expect = 'Tenant 5: the value of -Note looks like a secret' }
    @{ Id = 't06.onmicrosoft.com'; Args = @('-Hint', $entraSecret); Expect = 'Tenant 6: ReviewArguments item 2 looks like a secret' }
    @{ Id = 't07.onmicrosoft.com'; Args = @('-Header', 'Bearer abcdefghijklmnop'); Expect = 'Tenant 7: ReviewArguments item 2 looks like a secret' }
    @{ Id = 't08.onmicrosoft.com'; Args = @('-Source', 'https://svc:Pa55w0rdValue@example.com/x'); Expect = 'Tenant 8: ReviewArguments item 2 looks like a secret' }
    @{ Id = 't09.onmicrosoft.com'; Args = @('-AccessToken', 'abc'); Expect = 'Tenant 9: the parameter -AccessToken looks like a secret' }
    @{ Id = 't10.onmicrosoft.com'; Args = @('-AccessToken:abcdef-ten'); Expect = 'Tenant 10: the parameter -AccessToken looks like a secret' }
    @{ Id = 't11.onmicrosoft.com'; Args = @('-Note', $opaque); Expect = 'Tenant 11: ReviewArguments item 2 looks like a secret' }
    @{ Id = 't12.onmicrosoft.com'; Args = @('-Query', 'https://example.com/x?sig=AbCdEfGhIjKlMnOp'); Expect = 'Tenant 12: ReviewArguments item 2 looks like a secret' }
    @{ Id = 't13.onmicrosoft.com'; Extra = @{ CustomerName = '-----BEGIN PRIVATE KEY----- abc' }; Expect = 'Tenant 13: CustomerName looks like a secret' }
    @{ Id = $jwt; Expect = 'Tenant 14: TenantId looks like a secret' }
    @{ Id = 't15.onmicrosoft.com'; Extra = [ordered]@{ Password = 'pw-fifteen-a'; ApiKey = 'key-fifteen-b'; pat = 'pat-fifteen-c' }; Expect = @("Tenant 15: the field 'Password' looks like a secret", "Tenant 15: the field 'ApiKey' looks like a secret", "Tenant 15: the field 'pat' looks like a secret") }
)
$secretEntries = foreach ($c in $secretCase) {
    $e = [ordered]@{ TenantId = $c.Id }
    if ($c.ContainsKey('Args')) { $e['ReviewArguments'] = $c.Args }
    if ($c.ContainsKey('Extra')) { foreach ($k in $c.Extra.Keys) { $e[$k] = $c.Extra[$k] } }
    $e
}
$secretFile = Write-ConfigFile 'secrets.json' (ConvertTo-Json -InputObject @($secretEntries) -Depth 6)
$absent = @('hunter2hunter2', 'hunter2-two', 'hunter2-three', $jwt, 'c2lnbmF0dXJlLXZhbHVlLWhlcmU', $entraSecret, 'abcdefghijklmnop', 'Pa55w0rdValue', 'abcdef-ten', $opaque, 'AbCdEfGhIjKlMnOp', 'BEGIN PRIVATE KEY', 'pw-fifteen-a', 'key-fifteen-b', 'pat-fifteen-c')
$secretRun = Assert-Rejected 'secrets in the tenant file' $secretFile (@($secretCase | ForEach-Object { $_.Expect }) + @('has 17 problems', 'so nothing was started')) $absent
Assert-That ($secretRun.Result.Err -match 'PPCS_CLIENT_SECRET') 'The message about a secret should say where a secret belongs (the environment variable).'
Assert-That ($secretRun.Result.Err -match '(?m)^Try: Fix the file') 'The Try line should tell the user to fix the file.'
# A secret in the defaults, and the same mistakes in a CSV file.
$defaultsSecret = Write-ConfigFile 'defaults-secret.json' (ConvertTo-Json -InputObject ([ordered]@{ Defaults = [ordered]@{ ReviewArguments = @('-ClientSecret', 'hunter2-defaults') }; Tenants = @([ordered]@{ TenantId = 'd1.onmicrosoft.com' }) }) -Depth 6)
[void](Assert-Rejected 'a secret in Defaults' $defaultsSecret @('Defaults: the parameter -ClientSecret looks like a secret') @('hunter2-defaults'))
$csvSecret = Write-ConfigFile 'secret-column.csv' "TenantId,CustomerName,ClientSecret`r`nc1.onmicrosoft.com,Contoso,hunter2-csv`r`n"
[void](Assert-Rejected 'a secret column in a CSV file' $csvSecret @("Tenant 1: the field 'ClientSecret' looks like a secret") @('hunter2-csv'))
$csvArgs = Write-ConfigFile 'secret-args.csv' ("TenantId,ReviewArguments`r`n" + "a1.onmicrosoft.com,-ClientSecret hunter2-csv-a`r`n" + "a2.onmicrosoft.com,`"-Profile `"`"Quick`"`r`n" + "a3.onmicrosoft.com,[not json`r`n" + "a4.onmicrosoft.com,-Note $opaque`r`n" + "a5.onmicrosoft.com,`"-Customer ""Quoted Name""`"`r`n")
[void](Assert-Rejected 'secret and broken arguments in a CSV file' $csvArgs @('Tenant 1: the parameter -ClientSecret looks like a secret', 'Tenant 2: ReviewArguments has a double quote that is not closed', 'Tenant 3: ReviewArguments is not a valid JSON array', 'Tenant 4: ReviewArguments item 2 looks like a secret', 'Tenant 5: -Customer is not allowed') @('hunter2-csv-a', $opaque))

# The runner sets the tenant, the folder and the customer name itself, so the file cannot give them (nor an abbreviation of them); -Redact is allowed.
$controlledCase = @(@('-OutputPath', 'x'), @('-TenantId', 'x'), @('-CustomerName', 'x'), @('-OpenReport'), @('-Output', 'x'), @('-Out', 'x'), @('-BaselinePath', 'x'), @('-CheckpointPath', 'x'), @('-ResumeFrom', 'x'), @('-RedactionMapPath', 'x'), @('-Resume', 'x'), @('-Cust', 'x'), @('-Open'), @('-Ten', 'x'))
$controlledEntries = @(for ($i = 0; $i -lt $controlledCase.Count; $i++) { [ordered]@{ TenantId = ('c{0:D2}.onmicrosoft.com' -f ($i + 1)); ReviewArguments = $controlledCase[$i] } })
$controlledEntries += [ordered]@{ TenantId = 'c15.onmicrosoft.com'; ReviewArguments = @('-Redact') }
$controlledFile = Write-ConfigFile 'controlled.json' (ConvertTo-Json -InputObject $controlledEntries -Depth 6)
$expectControlled = @(for ($i = 0; $i -lt $controlledCase.Count; $i++) { "Tenant $($i + 1): $($controlledCase[$i][0]) is not allowed in ReviewArguments" }) + @('has 14 problems')
$controlledRun = Assert-Rejected 'parameters the runner owns' $controlledFile $expectControlled
Assert-That ($controlledRun.Result.Err -notmatch 'Tenant 15') '-Redact is allowed in ReviewArguments (it is the one controlled name that a tenant may use).'
# Every real parameter of the review script is accepted, except the ones the runner owns and -AccessToken (a secret has no place in a file).
$reviewText = [System.IO.File]::ReadAllText((Join-Path $repo 'Invoke-PPCSReview.ps1'))
$reviewAst = [System.Management.Automation.Language.Parser]::ParseInput($reviewText, [ref]$null, [ref]$null)
$realParams = @($reviewAst.ParamBlock.Parameters)
$realEntries = @(for ($i = 0; $i -lt $realParams.Count; $i++) {
        $p = $realParams[$i]
        $isSwitch = ($p.StaticType -eq [switch])
        [ordered]@{ TenantId = (Get-TenantGuid (100 + $i)); ReviewArguments = $(if ($isSwitch) { @("-$($p.Name.VariablePath.UserPath)") } else { @("-$($p.Name.VariablePath.UserPath)", '1') }) }
    })
$realFile = Write-ConfigFile 'real-parameters.json' (ConvertTo-Json -InputObject $realEntries -Depth 6)
$realRun = Invoke-RunMode 'real-parameters' $realFile @('-WhatIf')
$flagged = @([regex]::Matches($realRun.Result.Err, '-([A-Za-z]+) is not allowed in ReviewArguments|the parameter -([A-Za-z]+) looks like a secret') | ForEach-Object { if ($_.Groups[1].Success) { $_.Groups[1].Value } else { $_.Groups[2].Value } } | Sort-Object -Unique)
$expectedFlagged = @('AccessToken', 'BaselinePath', 'CheckpointPath', 'CustomerName', 'OpenReport', 'OutputPath', 'RedactionMapPath', 'ResumeFrom', 'TenantId') | Sort-Object
Assert-That ($realParams.Count -ge 40) "The review script should have its 40 or more parameters ($($realParams.Count) found)."
Assert-That (($flagged -join ',') -eq ($expectedFlagged -join ',')) "A tenant file should refuse only the parameters the runner owns and -AccessToken, and accept every other parameter of the review script. Refused: $($flagged -join ', ')"

# Mistakes in the structure: a duplicate tenant, folder or slug, a name that cannot be a folder, an unknown field, a bad timeout, an entry that is not an object. Every problem is listed at once.
$shared = Join-Path $WorkPath 'shared-folder'
$structure = @(
    [ordered]@{ TenantId = 'dup.onmicrosoft.com' }
    [ordered]@{ TenantId = 'DUP.onmicrosoft.com' }
    [ordered]@{ TenantId = 'a1.onmicrosoft.com'; Slug = 'same' }
    [ordered]@{ TenantId = 'a2.onmicrosoft.com'; Slug = 'same' }
    [ordered]@{ TenantId = 'a3.onmicrosoft.com'; OutputRoot = $shared }
    [ordered]@{ TenantId = 'a4.onmicrosoft.com'; OutputRoot = $shared }
    [ordered]@{ TenantId = 'b1.onmicrosoft.com'; Slug = 'con' }
    [ordered]@{ TenantId = 'b2.onmicrosoft.com'; Slug = 'A B' }
    [ordered]@{ TenantId = 'b3.onmicrosoft.com'; Slug = '../x' }
    [ordered]@{ TenantId = 'b4.onmicrosoft.com'; Slug = '-abc' }
    [ordered]@{ TenantId = 'b5.onmicrosoft.com'; Foo = 1 }
    [ordered]@{ CustomerName = 'No tenant' }
    [ordered]@{ TenantId = 'admin@contoso.com' }
    [ordered]@{ TenantId = 'https://login.microsoftonline.com/x' }
    [ordered]@{ TenantId = 'bad tenant' }
    [ordered]@{ TenantId = 'e1.onmicrosoft.com'; TimeoutMinutes = 0 }
    [ordered]@{ TenantId = 'e2.onmicrosoft.com'; TimeoutMinutes = 'abc' }
    [ordered]@{ TenantId = 'e3.onmicrosoft.com'; TimeoutMinutes = 5000 }
    [ordered]@{ TenantId = 'e4.onmicrosoft.com'; Enabled = 'maybe' }
    'just text'
    5
    $null
)
$structureFile = Write-ConfigFile 'structure.json' (ConvertTo-Json -InputObject $structure -Depth 6)
$expectStructure = @('Tenant 2: TenantId is listed twice', 'Tenant 4: its folder is the folder of another tenant', 'Tenant 6: its folder is the folder of another tenant', 'Tenant 7: Slug takes lower-case letters', 'Tenant 8: Slug takes lower-case letters',
    'Tenant 9: Slug takes lower-case letters', 'Tenant 10: Slug takes lower-case letters', "Tenant 11: the field 'Foo' is not known", 'Tenant 12: TenantId is required', 'Tenant 13: TenantId takes a domain', 'Tenant 14: TenantId takes a domain',
    'Tenant 15: TenantId takes a domain', 'Tenant 16: TimeoutMinutes must be a number from 0\.05 to 2880', 'Tenant 17: TimeoutMinutes must be a number', 'Tenant 18: TimeoutMinutes must be a number', 'Tenant 19: Enabled must be true or false',
    'Tenant 20: an entry must be an object', 'Tenant 21: an entry must be an object', 'Tenant 22: an entry must be an object', 'has 22 problems')
[void](Assert-Rejected 'mistakes in the structure of the tenant file' $structureFile $expectStructure)

# Mistakes in the extra parameters and in the defaults.
$argumentConfig = [ordered]@{
    Defaults = [ordered]@{ ReviewArguments = @('-Profile', 'Quick'); TimeoutMinutes = 'x'; Foo = 1 }
    Tenants = @(
        [ordered]@{ TenantId = 'g1.onmicrosoft.com'; ReviewArguments = @('-Profile', 'Deep') }
        [ordered]@{ TenantId = 'g2.onmicrosoft.com'; ReviewArguments = @('-Redact', '-Redact') }
        [ordered]@{ TenantId = 'g3.onmicrosoft.com'; ReviewArguments = @([ordered]@{ a = 1 }) }
        [ordered]@{ TenantId = 'g4.onmicrosoft.com'; ReviewArguments = @('') }
        [ordered]@{ TenantId = 'g5.onmicrosoft.com'; ReviewArguments = @("-A$([char]7)") }
        [ordered]@{ TenantId = 'g6.onmicrosoft.com'; ReviewArguments = '-Profile "Quick' }
        [ordered]@{ TenantId = 'g7.onmicrosoft.com'; ReviewArguments = '[not json' }
        [ordered]@{ TenantId = 'g8.onmicrosoft.com'; ReviewArguments = '-Fast --Quick -Level 3' }
        [ordered]@{ TenantId = 'g9.onmicrosoft.com'; ReviewArguments = @('-') }
    )
    Extra = 1
}
$argumentFile = Write-ConfigFile 'arguments.json' (ConvertTo-Json -InputObject $argumentConfig -Depth 6)
$argumentRun = Assert-Rejected 'mistakes in the parameters and the defaults' $argumentFile @("The tenant file: the field 'Extra' is not known", "Defaults: the field 'Foo' is not known", 'Defaults: TimeoutMinutes must be a number', 'Tenant 1: -profile is given in Defaults and in the entry',
    'Tenant 2: -redact is given twice', 'Tenant 3: ReviewArguments item 1 is not text', 'Tenant 4: ReviewArguments item 1 is empty', 'Tenant 5: ReviewArguments item 1 holds a control character', 'Tenant 6: ReviewArguments has a double quote that is not closed',
    'Tenant 7: ReviewArguments is not a valid JSON array', 'Tenant 9: ReviewArguments item 1 is not a valid parameter name', 'has 11 problems')
Assert-That ($argumentRun.Result.Err -notmatch 'Tenant 8') 'A list of parameters written as one string (-Fast --Quick -Level 3) is accepted.'

# Mistakes at the level of the file, and a CSV file with an unknown column.
[void](Assert-Rejected 'a tenant file that is not there' (Join-Path $WorkPath 'configs\no-such-file.json') @('The tenant file .* does not exist'))
[void](Assert-Rejected 'a tenant file that is not JSON' (Write-ConfigFile 'broken.json' '{{{ not json') @('is not valid JSON'))
[void](Assert-Rejected 'a tenant file with another extension' (Write-ConfigFile 'tenants.txt' '[]') @('is not a \.json or \.csv file'))
[void](Assert-Rejected 'an empty list of tenants' (Write-ConfigFile 'empty.json' '[]') @('lists no tenant'))
[void](Assert-Rejected 'a CSV file with a header only' (Write-ConfigFile 'header-only.csv' "TenantId,CustomerName`r`n") @('lists no tenant'))
[void](Assert-Rejected 'a CSV file with an unknown column' (Write-ConfigFile 'unknown-column.csv' "TenantId,Colour`r`nu1.onmicrosoft.com,blue`r`n") @("Tenant 1: the field 'Colour' is not known"))
[void](Assert-Rejected 'Defaults that is not an object' (Write-ConfigFile 'defaults-text.json' '{ "Defaults": "text", "Tenants": [ { "TenantId": "d9.onmicrosoft.com" } ] }') @('Defaults: must be an object'))
[void](Assert-Rejected 'a tenant file with no Tenants' (Write-ConfigFile 'no-tenants.json' '{ "Defaults": { "TimeoutMinutes": 5 } }') @('Tenants \(the array of tenants\) is missing'))
[void](Assert-Rejected 'a tenant file over 1 MB' (Write-ConfigFile 'huge.json' ('[' + (' ' * 1100000) + ']')) @('larger than 1 MB'))
$manyFile = Write-ConfigFile 'many.json' (ConvertTo-Json -InputObject @(1..35 | ForEach-Object { [ordered]@{ CustomerName = "n$_" } }) -Depth 4)
$manyRun = Assert-Rejected 'many problems' $manyFile @('has 35 problems', 'and 5 more')
Assert-That ([regex]::Matches($manyRun.Result.Err, '(?m)^  - Tenant ').Count -eq 30) 'At most 30 problems are listed, and the message says how many more there are.'

# ---- 12.3 real runs against the stub: exit codes 0, 1, 2 and 3, the logs, the attempt files, a second run and the portfolio that follows
function Get-AllText {
    # Every file under a folder as text, to look for a value that must never be written anywhere.
    param([string]$Dir)
    $sb = [System.Text.StringBuilder]::new()
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        if ($f.Length -lt 20MB) { [void]$sb.Append([System.IO.File]::ReadAllText($f.FullName)).Append("`n") }
    }
    return $sb.ToString()
}
function Get-MaxOverlap {
    # The most reviews that ran at the same moment, from the start and end the stubs recorded.
    param($Trace)
    $max = 0
    foreach ($t in @($Trace)) {
        $n = @(@($Trace) | Where-Object { $_.StartTicks -le $t.StartTicks -and $_.EndTicks -gt $t.StartTicks }).Count
        if ($n -gt $max) { $max = $n }
    }
    return $max
}
function Get-StubEntry {
    param([string]$Id, [string]$Name, [string]$Slug, [string[]]$Argument = @(), [hashtable]$Extra = @{})
    $e = [ordered]@{ TenantId = $Id; CustomerName = $Name; Slug = $Slug; ReviewArguments = @($Argument) }
    foreach ($k in $Extra.Keys) { $e[$k] = $Extra[$k] }
    return $e
}
function Get-RowByName {
    param($Rows, [string]$Name)
    return @($Rows | Where-Object { $_.Customer -eq $Name })[0]
}
$logEnvironment = @{ PPCS_CLIENT_SECRET = $secretValue; PPCS_DOTSOURCE = '1' }

$r1Config = [ordered]@{
    Defaults = [ordered]@{ TimeoutMinutes = 2; ReviewArguments = @('-StubReadInput') }
    Tenants = @(
        (Get-StubEntry 'ok0.onmicrosoft.com' 'Ok Zero' 'ok0' @('-StubExit', '0', '-StubScore', '80'))
        (Get-StubEntry (Get-TenantGuid 12) 'Gate Two' 'gate2' @('-StubExit', '2', '-StubScore', '55'))
        (Get-StubEntry (Get-TenantGuid 13) 'Unrated Three' 'unrated3' @('-StubExit', '3', '-StubOutcome', 'NOT RELIABLE'))
        (Get-StubEntry (Get-TenantGuid 14) 'Fail One' 'fail1' @('-StubNoRun', '-StubExit', '1'))
        (Get-StubEntry (Get-TenantGuid 15) 'Skipped' 'skipped' @() @{ Enabled = $false })
    )
}
$r1 = Invoke-RunMode 'exit-codes' (Write-ConfigFile 'exit-codes.json' (ConvertTo-Json -InputObject $r1Config -Depth 6)) @() -Environment $logEnvironment
$o = $r1.Result
Assert-That ($o.Code -eq 2) "A review that fails should make the exit code 2, after the portfolio is written (exit $($o.Code)): $($o.Err)"
Assert-That ($o.Err -eq '') "A failed review is not an error of the runner, so nothing is written to the error stream: $($o.Err)"
Assert-That ($r1.Text -match '\[1/4\] ok0: finished, exit code 0, ') 'Exit code 0 is a finished review.'
Assert-That ($r1.Text -match '\[2/4\] gate2: finished, exit code 2 \(the -FailOn gate found open gaps\)') 'Exit code 2 (the -FailOn gate found gaps) is a finished review: the run folder was written.'
Assert-That ($r1.Text -match '\[3/4\] unrated3: finished, exit code 3 \(the tenant could not be rated\)') 'Exit code 3 (the tenant could not be rated) is a finished review: the run folder was written.'
Assert-That ($r1.Text -match '\[4/4\] fail1: FAILED, exit code 1, after ') 'Exit code 1 is a failed review, and the runner carries on after it (it was the last one here, but the portfolio is still written).'
Assert-That ($r1.Text -match '\[5\] skipped: skipped, Enabled is false') 'A tenant with Enabled false is skipped.'
Assert-That ($r1.Text -match 'Reviews: 4 tenants run, 3 finished, 1 failed, timed out or not started\.') 'The runner should sum up the reviews.'
Assert-That ($r1.Text -notmatch 'thousands of calls') 'One review at a time (the default) should not warn about the load.'
$traces = Get-TraceMap $r1.Trace
Assert-That ($traces.Count -eq 4 -and -not $traces.ContainsKey('skipped')) "Four reviews should start and the disabled tenant none (got $($traces.Keys -join ', '))."
$expect = [ordered]@{
    ok0 = @{ Id = 'ok0.onmicrosoft.com'; Name = 'Ok Zero'; Code = 0; Result = 'Finished'; Tail = '-StubReadInput -StubExit 0 -StubScore 80' }
    gate2 = @{ Id = (Get-TenantGuid 12); Name = 'Gate Two'; Code = 2; Result = 'Finished'; Tail = '-StubReadInput -StubExit 2 -StubScore 55' }
    unrated3 = @{ Id = (Get-TenantGuid 13); Name = 'Unrated Three'; Code = 3; Result = 'Finished'; Tail = '-StubReadInput -StubExit 3 -StubOutcome NOT RELIABLE' }
    fail1 = @{ Id = (Get-TenantGuid 14); Name = 'Fail One'; Code = 1; Result = 'Failed'; Tail = '-StubReadInput -StubNoRun -StubExit 1' }
}
$logFiles = @(Get-ChildItem -LiteralPath (Join-Path $r1.Root '_logs') -Filter '*.log' -ErrorAction SilentlyContinue)
Assert-That ($logFiles.Count -eq 4) "Every review that started should have a log in the _logs folder of the output (found $($logFiles.Count))."
foreach ($slug in $expect.Keys) {
    $x = $expect[$slug]
    $tr = $traces[$slug]
    if ($null -eq $tr) { Assert-That $false "No review of $slug was started."; continue }
    Assert-That ($tr.Edition -eq 'Core' -and $tr.HostName -eq 'pwsh') "The review of $slug should run in PowerShell 7 (pwsh), not Windows PowerShell (got $($tr.Edition), $($tr.HostName))."
    foreach ($flag in '-NoProfile', '-NonInteractive', '-File') { Assert-That (@($tr.CommandLine) -contains $flag) "The review of $slug should start with $flag." }
    Assert-That ($tr.DotSource -eq $false) "The review of $slug must not inherit PPCS_DOTSOURCE (it would only load the functions and do nothing)."
    Assert-That ($tr.SecretLength -eq $secretValue.Length) "The review of $slug should inherit the secret of the environment (length $($tr.SecretLength) of $($secretValue.Length))."
    Assert-That ($tr.StdinEof -eq $true) "The review of $slug should find its standard input closed, so a question cannot stop it."
    Assert-That ([string]::Equals(([string]$tr.Cwd).TrimEnd('\'), (Join-Path $r1.Root $slug), [System.StringComparison]::OrdinalIgnoreCase)) "The review of $slug should start in the folder of the tenant (got $($tr.Cwd))."
    $a = @($tr.Args)
    $runPattern = '^' + [regex]::Escape((Join-Path $r1.Root $slug)) + '\\PPCS-Review-\d{8}-\d{6}(-\d+)?$'
    Assert-That ($a.Count -ge 7 -and $a[0] -eq '-TenantId' -and $a[1] -eq $x.Id -and $a[2] -eq '-OutputPath' -and $a[3] -match $runPattern -and $a[4] -eq '-CustomerName' -and $a[5] -eq $x.Name) "The review of $slug should get -TenantId, -OutputPath (a new PPCS-Review-<timestamp> folder in the tenant folder) and -CustomerName first (got: $($a -join ' | '))."
    Assert-That ((@($a | Select-Object -Skip 6) -join ' ') -eq $x.Tail) "The review of $slug should get the defaults and its own parameters after that (got: $((@($a | Select-Object -Skip 6)) -join ' '))."
    $att = Read-JsonFile (Join-Path $r1.Root "$slug\last-attempt.json")
    Assert-That ($att.Slug -eq $slug -and $att.TenantId -eq $x.Id -and $att.CustomerName -eq $x.Name -and $att.ExitCode -eq $x.Code -and $att.Result -eq $x.Result) "The attempt file of $slug should hold the tenant, the exit code $($x.Code) and the result $($x.Result) (got $($att.Result), $($att.ExitCode))."
    Assert-That ($att.DurationSeconds -ge 0 -and $att.RunFolder -match '^PPCS-Review-\d{8}-\d{6}' -and $att.Log -like "$slug-*.log") "The attempt file of $slug should name the run folder and the log (got $($att.RunFolder), $($att.Log))."
    $log = @($logFiles | Where-Object { $_.Name -eq $att.Log })[0]
    if ($null -eq $log) { Assert-That $false "The log $($att.Log) of $slug is not in the _logs folder."; continue }
    $logText = [System.IO.File]::ReadAllText($log.FullName)
    Assert-That ($logText -match '(?m)^Portfolio runner log\. It is NOT redacted') "The log of $slug should say that it is not redacted."
    Assert-That ($logText -match '(?m)^Command: .*-NoProfile -NonInteractive -File ') "The log of $slug should hold the command."
    Assert-That ($logText.Contains("STUB-STDOUT-MARKER tenant=$($x.Id)")) "The log of $slug should hold what the review printed."
    Assert-That ($logText -match '(?m)^\[stderr\] STUB-STDERR-MARKER\r?$') "The log of $slug should hold what the review wrote to the error stream, marked as such."
    Assert-That ($logText -match "(?m)^Finished \(UTC\): \S+\. Exit code: $($x.Code)\. Result: $($x.Result)\. Duration: \d+ s\.") "The log of $slug should end with the exit code and the result."
    Assert-That (-not $logText.Contains($secretValue)) "The log of $slug must not hold the secret of the environment."
}
Assert-That (-not (Test-Path -LiteralPath (Join-Path $r1.Root 'skipped'))) 'A disabled tenant gets no folder.'
Assert-That (-not $r1.Text.Contains($secretValue) -and -not (Get-AllText $r1.Root).Contains($secretValue)) 'The secret of the environment must be in no file the runner wrote and not in its console output.'
foreach ($n in 'portfolio.html', 'portfolio.csv', 'portfolio.json') { Assert-That (Test-Path -LiteralPath (Join-Path $r1.Root $n)) "$n should be written to the root after the reviews." }
$rows1 = Read-Rows $r1.Root
Assert-That (($rows1 | ForEach-Object { $_.Customer }) -join '|' -eq 'Fail One|Unrated Three|Gate Two|Ok Zero') "The portfolio should rank the tenant with no run first, then the one that is not reliable, then the rated tenants lowest score first (got $(($rows1 | ForEach-Object { $_.Customer }) -join '|'))."
$failRow = Get-RowByName $rows1 'Fail One'
Assert-That ($failRow.Outcome -eq 'NO RUN' -and $failRow.LastAttempt -eq 'Failed (exit code 1)' -and $failRow.Kind -eq 'NoRun') "A tenant whose review failed before it wrote a run is a NO RUN row with the last attempt (got $($failRow.Outcome), $($failRow.LastAttempt))."
$okRow = Get-RowByName $rows1 'Ok Zero'
Assert-That ($okRow.Outcome -eq 'OK' -and $okRow.Score -eq '80' -and $okRow.Kind -eq 'Tenant' -and $okRow.LastAttempt -eq 'Finished') "Ok Zero should be an OK run with the score 80 (got $($okRow.Outcome), $($okRow.Score), $($okRow.LastAttempt))."
Assert-That ((Get-RowByName $rows1 'Unrated Three').Outcome -eq 'NOT RELIABLE' -and (Get-RowByName $rows1 'Unrated Three').Score -eq '') 'A run that exited with 3 and says NOT RELIABLE is shown as not reliable, with no score.'
Assert-That ((Get-RowByName $rows1 'Gate Two').Score -eq '55') 'Gate Two should have the score 55.'
$json1 = Read-PortfolioJson $r1.Root
Assert-That ($json1.Totals.Tenants -eq 4) "The portfolio should count 4 tenants (the disabled one has no run and no attempt): $($json1.Totals.Tenants)."
Test-PagePolicy (Read-Text (Join-Path $r1.Root 'portfolio.html')) 'the page after a run' 4

# A second run of the same tenants: the earlier run is the previous state, the exit code is 0 when every review finished, and the tenant that was not run keeps its row.
Start-Sleep -Seconds 1
$r2Config = [ordered]@{
    Defaults = [ordered]@{ TimeoutMinutes = 2; ReviewArguments = @('-StubReadInput') }
    Tenants = @(
        (Get-StubEntry 'ok0.onmicrosoft.com' 'Ok Zero' 'ok0' @('-StubExit', '0', '-StubScore', '90'))
        (Get-StubEntry (Get-TenantGuid 12) 'Gate Two' 'gate2' @('-StubExit', '2', '-StubScore', '40'))
        (Get-StubEntry (Get-TenantGuid 13) 'Unrated Three' 'unrated3' @('-StubExit', '3', '-StubOutcome', 'NOT RELIABLE'))
    )
}
$r2 = Invoke-RunMode 'exit-codes-second' (Write-ConfigFile 'second.json' (ConvertTo-Json -InputObject $r2Config -Depth 6)) @() -Root $r1.Root -Environment $logEnvironment
Assert-That ($r2.Result.Code -eq 0 -and $r2.Text -match 'Reviews: 3 tenants run, 3 finished, 0 failed, timed out or not started\.') "When every review finished (exit codes 0, 2 and 3) the exit code should be 0 (exit $($r2.Result.Code)): $($r2.Result.Err)"
$rows2 = Read-Rows $r1.Root
Assert-That ($rows2.Count -eq 4 -and (($rows2 | ForEach-Object { $_.Customer }) -join '|') -eq 'Fail One|Unrated Three|Gate Two|Ok Zero') 'The tenants keep their rows and the order follows the new scores.'
$ok2 = Get-RowByName $rows2 'Ok Zero'
Assert-That ($ok2.Score -eq '90' -and $ok2.PreviousScore -eq '80' -and $ok2.Change -eq '10' -and $ok2.Runs -eq '2' -and $ok2.ScoreHistory -eq '80 90') "Ok Zero should show +10 since the previous run and the history 80 90 (got $($ok2.Score), $($ok2.Change), $($ok2.ScoreHistory))."
$gate2 = Get-RowByName $rows2 'Gate Two'
Assert-That ($gate2.Score -eq '40' -and $gate2.Change -eq '-15' -and $gate2.ScoreHistory -eq '55 40') "Gate Two should show -15 and the history 55 40 (got $($gate2.Score), $($gate2.Change), $($gate2.ScoreHistory))."
Assert-That ((Get-RowByName $rows2 'Unrated Three').Change -eq '' -and (Get-RowByName $rows2 'Unrated Three').ScoreHistory -eq 'n/a n/a') 'A run with no verdict is a gap in the history and has no change.'
Assert-That ((Get-RowByName $rows2 'Fail One').LastAttempt -eq 'Failed (exit code 1)') 'The attempt of a tenant that was not run again stays in its row.'
Assert-That (@(Get-ChildItem -LiteralPath (Join-Path $r1.Root '_logs') -Filter 'ok0-*.log').Count -eq 2) 'Every run writes a new log; the old one stays.'
Assert-That (-not (Get-AllText $r1.Root).Contains($secretValue)) 'The secret must still be in no file after the second run.'

# A review that fails after an earlier success: the row keeps the earlier run (the tenant is matched by its folder, although the file names a domain and the run records a GUID) and says that the last attempt failed.
Start-Sleep -Seconds 2
$r3Config = [ordered]@{ Tenants = @((Get-StubEntry 'ok0.onmicrosoft.com' 'Ok Zero' 'ok0' @('-StubNoRun', '-StubExit', '1'))) }
$r3 = Invoke-RunMode 'failed-again' (Write-ConfigFile 'failed-again.json' (ConvertTo-Json -InputObject $r3Config -Depth 6)) @() -Root $r1.Root -Environment $logEnvironment
Assert-That ($r3.Result.Code -eq 2) 'A failed review makes the exit code 2.'
$rows3 = Read-Rows $r1.Root
$ok3 = Get-RowByName $rows3 'Ok Zero'
Assert-That ($rows3.Count -eq 4 -and $ok3.Score -eq '90' -and $ok3.LastAttempt -eq 'Failed (exit code 1)' -and $ok3.Kind -eq 'Tenant') "The tenant should keep its earlier run and show the failed attempt, and no extra row is made for the domain in the tenant file (got $($rows3.Count) rows, $($ok3.Score), $($ok3.LastAttempt))."
$page3 = Read-Text (Join-Path $r1.Root 'portfolio.html')
Assert-That ([regex]::Matches($page3, 'Last attempt: Failed \(exit code 1\)').Count -eq 2) 'The page should show a failed last attempt for the tenant with an earlier run and for the tenant with no run.'
# An aggregate on its own later still shows it (the attempt file is what carries it).
$later = Invoke-Companion @('-Path', $r1.Root)
$rows4 = Read-Rows $r1.Root
Assert-That ($later.Code -eq 0 -and ((($rows4 | ForEach-Object { "$($_.Customer):$($_.Outcome):$($_.Score):$($_.LastAttempt)" }) -join '|') -eq (($rows3 | ForEach-Object { "$($_.Customer):$($_.Outcome):$($_.Score):$($_.LastAttempt)" }) -join '|'))) 'An aggregate on its own, later, should show the same rows, with the failed last attempt.'

# ---- 12.4 a review that runs too long is stopped with everything it started, and the next tenant still runs; at most -MaxParallel reviews run at once
$slowConfig = [ordered]@{
    Tenants = @(
        (Get-StubEntry 'slow1.onmicrosoft.com' 'Slow One' 'slow1' @('-StubChild', '-StubSleep', '90') @{ TimeoutMinutes = 0.1 })
        (Get-StubEntry 'slow2.onmicrosoft.com' 'Slow Two' 'slow2' @('-StubSleep', '90'))
        (Get-StubEntry 'quick.onmicrosoft.com' 'Quick One' 'quick' @('-StubScore', '66') @{ TimeoutMinutes = 2 })
    )
}
$slow = Invoke-RunMode 'timeout' (Write-ConfigFile 'timeout.json' (ConvertTo-Json -InputObject $slowConfig -Depth 6)) @('-MaxParallel', '2', '-TenantTimeoutMinutes', '0.1') -Environment $logEnvironment
Assert-That ($slow.Result.Code -eq 2) "A review that times out should make the exit code 2 (exit $($slow.Result.Code)): $($slow.Result.Err)"
Assert-That ($slow.Result.Seconds -lt 80) "The slow reviews sleep for 90 seconds, so the runner should stop them at their timeout (the run took $([int]$slow.Result.Seconds) s)."
Assert-That ($slow.Text -match 'slow1: TIMED OUT after' -and $slow.Text -match 'slow2: TIMED OUT after') 'Both slow reviews should be reported as timed out (one by its own TimeoutMinutes, one by -TenantTimeoutMinutes).'
Assert-That ($slow.Text -match 'quick: finished, exit code 0') 'The next tenant should still run after a timeout.'
Assert-That ($slow.Text -match 'thousands of calls') '-MaxParallel 2 should warn about the load.'
$slowTraces = Get-TraceMap $slow.Trace
Assert-That ($slowTraces.Count -eq 3) "Three reviews should have started (got $($slowTraces.Count))."
foreach ($slug in 'slow1', 'slow2') {
    $st = $slowTraces[$slug]
    if ($null -eq $st) { Assert-That $false "The review of $slug did not start."; continue }
    Assert-That (Test-ProcessGone ([int]$st.Pid)) "The review of $slug should be stopped after the timeout."
    $att = Read-JsonFile (Join-Path $slow.Root "$slug\last-attempt.json")
    Assert-That ($att.Result -eq 'Timed out') "The attempt file of $slug should say Timed out (got $($att.Result))."
    $logText = [System.IO.File]::ReadAllText((Join-Path $slow.Root "_logs\$($att.Log)"))
    Assert-That ($logText -match 'stopped this review after 0\.1 minutes, the timeout' -and $logText -match 'Result: Timed out\.') "The log of $slug should say that the runner stopped it."
}
Assert-That ($slowTraces['slow1'].GrandchildPid -gt 0 -and (Test-ProcessGone ([int]$slowTraces['slow1'].GrandchildPid))) 'A timeout should stop the whole process tree: the process that the review started is gone too.'
$slowRows = Read-Rows $slow.Root
Assert-That ((Get-RowByName $slowRows 'Slow One').Outcome -eq 'NO RUN' -and (Get-RowByName $slowRows 'Slow One').LastAttempt -eq 'Timed out' -and (Get-RowByName $slowRows 'Slow Two').LastAttempt -eq 'Timed out') 'A tenant whose review timed out and that has no run is a NO RUN row that says Timed out.'
Assert-That ((Get-RowByName $slowRows 'Quick One').Score -eq '66') 'The tenant after the timeouts should have its run in the portfolio.'

$serialConfig = [ordered]@{ Tenants = @(1..2 | ForEach-Object { Get-StubEntry "s$_.onmicrosoft.com" "Serial $_" "s$_" @('-StubSleep', '1') }) }
$serialRun = Invoke-RunMode 'serial' (Write-ConfigFile 'serial.json' (ConvertTo-Json -InputObject $serialConfig -Depth 6)) @()
$serialTraces = @((Get-TraceMap $serialRun.Trace).Values)
Assert-That ($serialRun.Result.Code -eq 0 -and $serialTraces.Count -eq 2 -and (Get-MaxOverlap $serialTraces) -eq 1) "By default one review runs at a time (overlap $(Get-MaxOverlap $serialTraces), exit $($serialRun.Result.Code))."
$parallelConfig = [ordered]@{ Tenants = @(1..4 | ForEach-Object { Get-StubEntry "p$_.onmicrosoft.com" "Parallel $_" "p$_" @('-StubSleep', '2.5') }) }
$parallelRun = Invoke-RunMode 'parallel' (Write-ConfigFile 'parallel.json' (ConvertTo-Json -InputObject $parallelConfig -Depth 6)) @('-MaxParallel', '2')
$parallelTraces = @((Get-TraceMap $parallelRun.Trace).Values)
Assert-That ($parallelRun.Result.Code -eq 0 -and $parallelTraces.Count -eq 4 -and (Get-MaxOverlap $parallelTraces) -eq 2) "-MaxParallel 2 should run two reviews at a time, never more and never fewer while two are waiting (overlap $(Get-MaxOverlap $parallelTraces), exit $($parallelRun.Result.Code))."
Assert-That ($parallelRun.Text -match 'Reviews: 4 tenants run, 4 finished, 0 failed') 'All four parallel reviews should finish.'

# A review that leaves a process behind that holds its output open must not hold the runner for as long as that process lives. The leftover process inherits the output of the runner too, so the caller sees the end of
# the output only when it ends: the time is read from the log of the runner (the review's duration), and the leftover process lives for 20 seconds.
$lingerConfig = [ordered]@{ Tenants = @((Get-StubEntry 'linger.onmicrosoft.com' 'Linger' 'linger' @('-StubChild', '-StubChildSeconds', '20'))) }
$linger = Invoke-RunMode 'linger' (Write-ConfigFile 'linger.json' (ConvertTo-Json -InputObject $lingerConfig -Depth 6)) @()
$lingerTrace = (Get-TraceMap $linger.Trace)['linger']
Assert-That ($null -ne $lingerTrace -and $lingerTrace.GrandchildPid -gt 0) 'The stub should have started a process that outlives it.'
$lingerLog = @(Get-ChildItem -LiteralPath (Join-Path $linger.Root '_logs') -Filter 'linger-*.log' -ErrorAction SilentlyContinue)
$lingerSeconds = if ($lingerLog.Count -eq 1) { [int]([regex]::Match([System.IO.File]::ReadAllText($lingerLog[0].FullName), 'Duration: (\d+) s\.').Groups[1].Value) } else { -1 }
Assert-That ($linger.Result.Code -eq 0 -and $linger.Text -match 'linger: finished, exit code 0' -and $lingerSeconds -ge 0 -and $lingerSeconds -lt 14) "The runner should not wait for a process that the review left behind: it should stop waiting for the output a few seconds after the review ends (the review took $lingerSeconds s by the log; the leftover process lives for 20 s)."

# ---- 12.5 names, quoting, folders and a tenant file in CSV
$hostileName = 'Back\slash "quoted" & <b>x</b> end\'
$customRoot2 = Join-Path $WorkPath 'custom-root2'
$namesConfig = [ordered]@{
    Tenants = @(
        (Get-StubEntry 'names.onmicrosoft.com' $hostileName 'names' @('Two words here'))
        (Get-StubEntry (Get-TenantGuid 31) 'Custom Root' 'custom' @('-StubScore', '62') @{ OutputRoot = $customRoot2; TimeoutMinutes = 1.5 })
        (Get-StubEntry (Get-TenantGuid 32) 'Off' 'off' @() @{ Enabled = 'no' })
    )
}
$namesOut = Join-Path $WorkPath 'run-names-out'
$names = Invoke-RunMode 'names' (Write-ConfigFile 'names.json' (ConvertTo-Json -InputObject $namesConfig -Depth 6)) @('-OutputPath', $namesOut)
Assert-That ($names.Result.Code -eq 0) "Reviews with hostile names and their own folders should run (exit $($names.Result.Code)): $($names.Text)"
$namesTraces = Get-TraceMap $names.Trace
Assert-That ($namesTraces.Count -eq 2 -and $namesTraces.ContainsKey('names') -and $namesTraces.ContainsKey('custom-root2')) "Two reviews should start: the tenant folder and the OutputRoot are where the run folders go (got $($namesTraces.Keys -join ', '))."
$na = @($namesTraces['names'].Args)
Assert-That ($na[5] -eq $hostileName) "A customer name with quotes, a backslash, an ampersand and angle brackets should reach the review exactly (got: $($na[5]))."
Assert-That ($na.Count -eq 7 -and $na[6] -eq 'Two words here') "A one-item array of parameters is one parameter, not a list split at the spaces (got: $($na -join ' | '))."
Assert-That ($namesTraces['custom-root2'].Args[3] -match ('^' + [regex]::Escape($customRoot2) + '\\PPCS-Review-\d{8}-\d{6}') -and [string]::Equals(([string]$namesTraces['custom-root2'].Cwd).TrimEnd('\'), $customRoot2, [System.StringComparison]::OrdinalIgnoreCase)) 'A tenant with an OutputRoot should get its run folder in that folder, and start there.'
Assert-That (-not (Test-Path -LiteralPath (Join-Path $names.Root '_logs')) -and @(Get-ChildItem -LiteralPath (Join-Path $namesOut '_logs') -Filter '*.log').Count -eq 2) 'The logs belong to the output folder (-OutputPath), not to the root of the tenants.'
Assert-That ((Test-Path -LiteralPath (Join-Path $namesOut 'portfolio.html')) -and -not (Test-Path -LiteralPath (Join-Path $names.Root 'portfolio.html'))) 'The portfolio belongs to the output folder.'
Assert-That ((Test-Path -LiteralPath (Join-Path $names.Root 'names\last-attempt.json')) -and (Test-Path -LiteralPath (Join-Path $customRoot2 'last-attempt.json'))) 'The attempt file is written next to the runs of the tenant.'
$namesRows = Read-Rows $namesOut
Assert-That ($namesRows.Count -eq 2 -and $null -ne (Get-RowByName $namesRows $hostileName) -and (Get-RowByName $namesRows 'Custom Root').RunFolder -match '^\.\./custom-root2/PPCS-Review-') 'The portfolio should hold the tenant with its own folder (found through OutputRoot) and the hostile name unchanged in the CSV.'
$namesPage = Read-Text (Join-Path $namesOut 'portfolio.html')
Assert-That ($namesPage.Contains('&lt;b&gt;x&lt;/b&gt;') -and -not $namesPage.Contains('<b>x</b>') -and $namesPage.Contains('&quot;quoted&quot;') -and $namesPage.Contains('&amp;')) 'The hostile name should be encoded in the page.'
Assert-That ((Read-Text (Join-Path $namesOut 'portfolio.json')).Contains('\u003cb\u003ex\u003c/b\u003e')) 'The hostile name should be escaped in the JSON file.'
Test-PagePolicy $namesPage 'the page of the hostile names' 2
Assert-That ((Get-ChildItem -LiteralPath (Join-Path $namesOut '_logs') -Filter 'custom-*.log' | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -match 'Timeout: 1\.5 minutes') 'The log should show the timeout of the tenant.'

$csvRows = @(
    [pscustomobject]@{ TenantId = 'csva.onmicrosoft.com'; CustomerName = 'Csv A'; Slug = 'csva'; OutputRoot = ''; ReviewArguments = '-StubScore 71 -Note "two words"'; TimeoutMinutes = ''; Enabled = '' }
    [pscustomobject]@{ TenantId = (Get-TenantGuid 41); CustomerName = 'Csv B'; Slug = 'csvb'; OutputRoot = ''; ReviewArguments = '["-StubScore","72"]'; TimeoutMinutes = '1.5'; Enabled = 'TRUE' }
    [pscustomobject]@{ TenantId = (Get-TenantGuid 42); CustomerName = 'Csv Off'; Slug = 'csvoff'; OutputRoot = ''; ReviewArguments = ''; TimeoutMinutes = ''; Enabled = 'no' }
)
$csvFile = Write-ConfigFile 'tenants.csv' ((($csvRows | ConvertTo-Csv) -join "`r`n") + "`r`n")
$csvRun = Invoke-RunMode 'csv' $csvFile @()
$csvTraces = Get-TraceMap $csvRun.Trace
Assert-That ($csvRun.Result.Code -eq 0 -and $csvTraces.Count -eq 2 -and -not $csvTraces.ContainsKey('csvoff')) "A tenant file in CSV should run the enabled tenants (exit $($csvRun.Result.Code))."
Assert-That ((@(@($csvTraces['csva'].Args) | Select-Object -Skip 6) -join '|') -eq '-StubScore|71|-Note|two words') 'In CSV the parameters are words separated by spaces, and double quotes group a value that holds spaces.'
Assert-That ((@(@($csvTraces['csvb'].Args) | Select-Object -Skip 6) -join '|') -eq '-StubScore|72') 'In CSV the parameters can also be a JSON array.'
$csvPortfolio = Read-Rows $csvRun.Root
Assert-That ((Get-RowByName $csvPortfolio 'Csv A').Score -eq '71' -and (Get-RowByName $csvPortfolio 'Csv B').Score -eq '72') 'The portfolio should hold the reviews of the CSV file.'

# ---- 12.6 an attempt file is untrusted input: only a valid one counts, and its text is encoded like any other
$attemptRoot = New-Root 'attempts'
function Write-AttemptFile {
    param([string]$Slug, [string]$Text)
    $dir = Join-Path $attemptRoot $Slug
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $dir 'last-attempt.json'), $Text)
}
function Get-AttemptJson {
    param([string]$Tenant, [string]$Customer, [string]$Result, $ExitCode, [string]$Started = ([datetime]::UtcNow.ToString('s') + 'Z'))
    return (ConvertTo-Json -InputObject ([ordered]@{ SchemaVersion = 1; TenantId = $Tenant; CustomerName = $Customer; Slug = 'x'; StartedAt = $Started; FinishedAt = $Started; ExitCode = $ExitCode; Result = $Result; RunFolder = 'PPCS-Review-20261201-100000'; Log = 'x.log'; DurationSeconds = 3 }))
}
Write-AttemptFile 'a1' (Get-AttemptJson 'a1.onmicrosoft.com' '<script>alert(1)</script>' 'Failed' 7)
Write-AttemptFile 'a2' (Get-AttemptJson 'a2.onmicrosoft.com' "=cmd|' /C calc'!A0" 'Timed out' $null)
Write-AttemptFile 'a3' 'not json {'
Write-AttemptFile 'a4' (Get-AttemptJson 'a4.onmicrosoft.com' 'Pwned Corp' 'Pwned' 1)
Write-AttemptFile 'a5' ((' ' * 70000) + (Get-AttemptJson 'a5.onmicrosoft.com' 'Too Big' 'Failed' 1))
Write-AttemptFile 'a6' (Get-AttemptJson '<img src=x onerror=alert(1)>' 'Hostile Tenant' 'Failed' 1)
Write-AttemptFile 'a7' (Get-AttemptJson 'a7.onmicrosoft.com' 'Bad Date' 'Failed' 1 'yesterday')
$attemptRun = Invoke-Companion @('-Path', $attemptRoot)
Assert-That ($attemptRun.Code -eq 0 -and $attemptRun.Err -eq '') "An aggregate over attempt files, some of them broken, should still work (exit $($attemptRun.Code)): $($attemptRun.Err)"
$attemptRows = Read-Rows $attemptRoot
Assert-That ($attemptRows.Count -eq 2) "Only the two valid attempt files should make rows (a file that is not JSON, too big, with an unknown result, a hostile tenant ID or a bad date does not): $(($attemptRows | ForEach-Object { $_.Customer }) -join ', ')"
$a1 = Get-RowByName $attemptRows '<script>alert(1)</script>'
Assert-That ($null -ne $a1 -and $a1.Outcome -eq 'NO RUN' -and $a1.LastAttempt -eq 'Failed (exit code 7)') 'A valid attempt file without a run is a NO RUN row.'
Assert-That ((Get-RowByName $attemptRows "'=cmd|' /C calc'!A0").LastAttempt -eq 'Timed out') 'A customer name that starts with = gets the apostrophe guard in the CSV file.'
$attemptPage = Read-Text (Join-Path $attemptRoot 'portfolio.html')
Assert-That ($attemptPage.Contains('&lt;script&gt;alert(1)&lt;/script&gt;') -and -not $attemptPage.Contains('<script>alert(1)')) 'A customer name from an attempt file should be encoded in the page.'
Test-PagePolicy $attemptPage 'the page of the attempt files' 2

# ---- 13. the documentation says what the script does
$portfolioDoc = [System.IO.File]::ReadAllText((Join-Path $repo 'docs\portfolio.md'))
$publishDoc = [System.IO.File]::ReadAllText((Join-Path $repo 'docs\publishing.md'))
$readmeText = [System.IO.File]::ReadAllText((Join-Path $repo 'README.md'))
$docAst = [System.Management.Automation.Language.Parser]::ParseInput([System.IO.File]::ReadAllText($ScriptPath), [ref]$null, [ref]$null)
$paramDefault = @{}
foreach ($p in $docAst.ParamBlock.Parameters) {
    $n = $p.Name.VariablePath.UserPath
    Assert-That ($portfolioDoc.Contains("-$n")) "docs\portfolio.md should name the parameter -$n."
    if ($p.DefaultValue) { $paramDefault[$n] = $p.DefaultValue.Extent.Text }
}
Assert-That ($paramDefault['StaleAfterDays'] -eq '35' -and $portfolioDoc.Contains('| `-StaleAfterDays` | `35` |')) "docs\portfolio.md should give the same default for -StaleAfterDays as the script (the script says $($paramDefault['StaleAfterDays']))."
Assert-That ($paramDefault['MaxParallel'] -eq '1' -and $portfolioDoc -match 'MaxParallel N. \(1 to 16, default 1\)') "docs\portfolio.md should give the same default for -MaxParallel as the script (the script says $($paramDefault['MaxParallel']), from 1 to 16)."
Assert-That ($paramDefault['TenantTimeoutMinutes'] -eq '240' -and $portfolioDoc -match 'TenantTimeoutMinutes` \(240\)') "docs\portfolio.md should give the same default for -TenantTimeoutMinutes as the script (the script says $($paramDefault['TenantTimeoutMinutes']))."
Assert-That ($portfolioDoc -match 'PPCS_CLIENT_SECRET' -and $portfolioDoc -match 'The tenant file never holds a secret' -and $portfolioDoc -match 'not redacted') 'docs\portfolio.md should say that a secret comes from the environment, that the tenant file holds none and that the logs are not redacted.'
Assert-That ($publishDoc -match 'Never publish a run folder or a portfolio on a public site' -and $publishDoc -match '-Redact' -and $publishDoc -match '_logs') 'docs\publishing.md should say never to publish on a public site, to use -Redact and to leave _logs out.'
Assert-That (@([regex]::Matches($publishDoc + $portfolioDoc, 'https://learn\.microsoft\.com/(?!en-us/)\S+')).Count -eq 0) 'Learn links in the two docs should use the /en-us/ address (a locale-less link answers with a redirect).'
Assert-That ($readmeText -match '(?m)^### Reviewing many tenants\r?$' -and $readmeText.Contains('docs/portfolio.md') -and $readmeText.Contains('docs/publishing.md') -and $readmeText -match '\| `companions/Invoke-PPCSPortfolio\.ps1`') 'README.md should have the section Reviewing many tenants with links to both pages and a row in Repository contents.'
# The examples in the docs are real: the sample tenants.json is accepted by the script, and the sample configuration files and the IIS rule are valid JSON and XML.
$sampleBlock = [regex]::Match($portfolioDoc, '(?s)```json\r?\n(.*?)\r?\n\s*```')
Assert-That $sampleBlock.Success 'docs\portfolio.md should have a sample tenants.json.'
if ($sampleBlock.Success) {
    $docRun = Invoke-RunMode 'doc-sample' (Write-ConfigFile 'doc-sample.json' $sampleBlock.Groups[1].Value) @('-WhatIf')
    Assert-That ($docRun.Result.Code -eq 0 -and $docRun.Text -match 'Plan: 2 reviews for 3 tenants') "The sample tenants.json of docs\portfolio.md should be accepted and plan 2 reviews for 3 tenants (exit $($docRun.Result.Code)): $($docRun.Result.Err)"
}
foreach ($m in [regex]::Matches($publishDoc, '(?s)```json\r?\n(.*?)\r?\n\s*```')) {
    $isValid = $true
    try { [void](ConvertFrom-Json -InputObject $m.Groups[1].Value) } catch { $isValid = $false }
    Assert-That $isValid "A JSON example in docs\publishing.md is not valid JSON: $($m.Groups[1].Value.Substring(0, [math]::Min(60, $m.Groups[1].Value.Length)))"
}
$xmlBlock = [regex]::Match($publishDoc, '(?s)```xml\r?\n(.*?)\r?\n\s*```')
$xmlValid = $false
if ($xmlBlock.Success) { try { [void][xml]$xmlBlock.Groups[1].Value; $xmlValid = $true } catch { Write-Verbose "The XML example is not valid: $($_.Exception.Message)" } }
Assert-That $xmlValid 'The IIS example in docs\publishing.md should be valid XML.'

# <APPEND-MARKER>
}
finally {
    if (-not $keep -and (Test-Path -LiteralPath $WorkPath)) { Remove-Item -LiteralPath $WorkPath -Recurse -Force -ErrorAction SilentlyContinue }
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    throw "$($failures.Count) of $checks portfolio checks failed."
}
# The child processes above leave their exit code in $LASTEXITCODE. A CI step runs this file inside a wrapper that exits with that variable when it is set, which would fail a passing test.
$global:LASTEXITCODE = 0
Write-Output "PASS: $checks portfolio checks."
