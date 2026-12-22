#requires -Version 7.0
<#
.SYNOPSIS
    Writes the sample report: a complete GOVerview run for a made-up tenant, "Contoso Energy", with no tenant, no sign-in and no network.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 the way the tests do (PPCS_DOTSOURCE), fills the state that a real run fills (environments, agents, findings, usage lists, data
    policies, accepted risks, the API log, the KPIs) from the made-up data in this file, and calls Write-Report, so every page and file is written by the same code
    that writes a real report. Nothing in it is real: the people, environments, agents, apps and flows are invented, and no data was copied from any tenant.

    The findings use the check IDs and titles of docs\check-reference.csv (the one-row-per-check table), so the sample covers every check the script has. A short list
    of them (Get-SampleStory) carries the story of the tenant: the gaps, the Not verified findings and the optional features. The rest default to Pass or Info, from
    the Recommended column of the table. The Do text of a gap comes from docs\checks.md, so the sample says what the documentation says.

    The run is deterministic. The clock is fixed (Get-Date is shadowed for the run, so the dates, the days-since numbers and the state of each accepted risk are the
    same whenever you run it), nothing is random (the generated names, owners and dates come from a seeded generator), and the same folder comes out every time on the
    same computer (apart from the PowerShell version in run-summary.json and the name of the output folder that drift-history.csv lists). A computer in another time zone
    can differ in a few day counts, because PowerShell converts a date written with a Z to local time. Earlier runs of the same tenant are written first, into a work
    folder, so the drift report and the executive overview have history to show; the work folder is deleted at the end.

    Where to extend it: the state that the Estate, Spend and capacity, and People and access pages read is filled by Set-SampleEstateState, Set-SampleSpendState and
    Set-SamplePeopleState, one function each, called once per run just before the report is written. The Estate state is a made-up inventory (apps, flows, agents and
    Power Pages sites with owners, dates, sharing and connectors) and the owner lookup; the Spend state is what the script's own collection steps (capacity, credit
    entitlements, the Copilot Credit usage report, licenses and spending policies) read from a mock network that answers with made-up figures; the People state is the
    rows that the Entra and Dataverse checks hand over (holders of admin and build roles, teams, application users). When a page reads something new, extend its function
    (see docs\sample-report\README.md).

.PARAMETER OutRoot
    The folder to write the sample report to. Default: docs\sample-report in the repository. The files this tool writes (report.*, executive-overview.html,
    drift-report.html, the CSV and JSON files and the evidence and partial folders) are replaced; other files, such as screenshots and README.md, are left alone.

.PARAMETER Runs
    How many runs to write: the last one into OutRoot and the earlier ones, 30 days apart, into the work folder. Default 3 (the drift report needs two or more).

.PARAMETER ReportFormat
    Which documents to write: All, Html, Docx, Pptx. Default All. The earlier runs are written as HTML only.

.PARAMETER Redact
    Writes the sample with -Redact, to check that the redaction covers every page and file. The result is not meant for the repository.

.PARAMETER WorkPath
    The folder for the earlier runs and the exceptions file. Default: OutRoot with .work added. It is deleted at the end unless -KeepWork is given.

.PARAMETER KeepWork
    Keep the work folder.

.PARAMETER ScriptPath
    The script to load. Default: Invoke-PPCSReview.ps1 in the repository.

.EXAMPLE
    .\tools\New-SampleReport.ps1

.EXAMPLE
    .\tools\New-SampleReport.ps1 -OutRoot C:\Temp\sample -Runs 4 -ReportFormat Html

.EXAMPLE
    .\tools\New-SampleReport.ps1 -OutRoot C:\Temp\sample-redacted -Redact
#>
[CmdletBinding()]
param(
    [string]$OutRoot,
    [ValidateRange(1, 6)][int]$Runs = 3,
    [ValidateSet('All', 'Html', 'Docx', 'Pptx')][string[]]$ReportFormat = 'All',
    [switch]$Redact,
    [string]$WorkPath,
    [switch]$KeepWork,
    [string]$ScriptPath
)

$ErrorActionPreference = 'Stop'
$sampleRepo = Split-Path -Parent $PSScriptRoot
if (-not $ScriptPath) { $ScriptPath = Join-Path $sampleRepo 'Invoke-PPCSReview.ps1' }
if (-not $OutRoot) { $OutRoot = Join-Path $sampleRepo 'docs\sample-report' }
$OutRoot = [IO.Path]::GetFullPath($OutRoot).TrimEnd('\', '/')
if (-not $WorkPath) { $WorkPath = $OutRoot + '.work' }
$WorkPath = [IO.Path]::GetFullPath($WorkPath).TrimEnd('\', '/')
# The script has parameters of its own with some of these names (Redact, Format), and loading it sets them, so what this tool was asked is kept first.
$sampleRedact = [bool]$Redact
$sampleFormat = @($ReportFormat)
$sampleRuns = $Runs
$sampleKeepWork = [bool]$KeepWork
foreach ($p in @($OutRoot, $WorkPath)) {
    if ($p.Length -lt 8 -or $p -ieq $sampleRepo -or $p -ieq (Split-Path -Parent $PSScriptRoot)) { throw "Refusing to use '$p' as a folder to write to." }
}
if ($OutRoot -ieq $WorkPath) { throw 'OutRoot and WorkPath must be different folders.' }
$checkTablePath = Join-Path $sampleRepo 'docs\check-reference.csv'
$checkEntriesPath = Join-Path $sampleRepo 'docs\checks.md'
foreach ($p in @($ScriptPath, $checkTablePath)) { if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "Not found: $p" } }

# ------------------------------------------------------------------ the clock
# Every Get-Date in the script reads this instant, so a run on any day gives the same dates and the same "days since" numbers.
$script:SampleNow = [datetime]::SpecifyKind([datetime]'2026-12-14T10:00:00', [DateTimeKind]::Utc)
# The run date of the latest run; the earlier runs are 30 days apart. It is after the day the Microsoft dates on the Summary were checked (the script's $ImportantDatesChecked),
# so a report never shows a check date that is later than its own run date.
$sampleLatest = $script:SampleNow
function Get-Date {
    [CmdletBinding()]
    param([Parameter(Position = 0, ValueFromPipeline)][datetime]$Date, [string]$Format, [string]$UFormat, [switch]$AsUTC, [int]$Year, [int]$Month, [int]$Day, [int]$Hour, [int]$Minute, [int]$Second, [int]$Millisecond)
    process {
        $a = @{}
        foreach ($k in $PSBoundParameters.Keys) { $a[$k] = $PSBoundParameters[$k] }
        if (-not $a.ContainsKey('Date') -and -not $a.ContainsKey('Year')) { $a['Date'] = $script:SampleNow }
        Microsoft.PowerShell.Utility\Get-Date @a
    }
}

# ------------------------------------------------------------------ load the script (no tenant, no network)
$sampleCustomer = 'Contoso Energy'
$samplePreparedBy = 'jane.doe@contoso.example'
$sampleTenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'
foreach ($p in @($OutRoot, $WorkPath)) { New-Item -ItemType Directory -Force -Path $p | Out-Null }
$sampleExceptionsFile = Join-Path $WorkPath 'exceptions.csv'
$sampleHistory = Join-Path $WorkPath 'earlier-runs'
New-Item -ItemType Directory -Force -Path $sampleHistory | Out-Null
$env:PPCS_DOTSOURCE = '1'
try {
    if ($sampleRedact) { . $ScriptPath -Format $sampleFormat -CustomerName $sampleCustomer -PreparedBy $samplePreparedBy -OutputPath (Join-Path $WorkPath 'x') -HistoryPath $sampleHistory -ExceptionsPath $sampleExceptionsFile -Redact 3>$null }
    else { . $ScriptPath -Format $sampleFormat -CustomerName $sampleCustomer -PreparedBy $samplePreparedBy -OutputPath (Join-Path $WorkPath 'x') -HistoryPath $sampleHistory -ExceptionsPath $sampleExceptionsFile 3>$null }
}
finally { Remove-Item Env:PPCS_DOTSOURCE -ErrorAction SilentlyContinue }
$script:Auth.TenantGuid = $sampleTenantGuid
$script:Auth.User = $samplePreparedBy
# The checklist built into the script, as a run does when no checklist file is next to it: it gives the default severities and the list of manual checks.
foreach ($row in @(Get-BuiltInChecklist)) { $script:Checklist[$row.Id] = $row }
$script:ChecklistSource = 'Built into the script'

# The functions that reach the network or wait for it. Nothing is ever sent: a call answers from the routes that the Spend and capacity state sets for the real collection code (Set-SampleRoute),
# and with an empty list when no route matches. Nothing waits either, so the usage report that the service builds in the background is ready at once.
Add-Type -AssemblyName System.Net.Http
if (-not ('ApiFailException' -as [type])) {
    Add-Type -TypeDefinition @'
public class ApiFailException : System.Exception {
    public object Response;
    public ApiFailException(string message, object response) : base(message) { Response = response; }
}
'@
}
$script:SampleRoutes = New-Object System.Collections.ArrayList
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Start-Sleep { param([int]$Seconds, [int]$Milliseconds) }
# A route answers the calls whose address matches (a regular expression), in the order it was set; Answers are used one after the other and the last one repeats. An answer is a
# hashtable with Body (a value that becomes JSON, or text), Bytes (a file), Status (200 unless set; a status of 400 or more fails the call) and Headers.
function Set-SampleRoute {
    param([string]$Match, $Answers, [string]$Method = '')
    $script:SampleRoutes.Insert(0, [pscustomobject]@{ Match = $Match; Method = $Method; Answers = @($Answers); Next = 0 })
}
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    foreach ($r in $script:SampleRoutes) {
        if ($Uri -notmatch $r.Match) { continue }
        if ($r.Method -and $r.Method -ne $Method) { continue }
        $x = $r.Answers[[Math]::Min($r.Next, $r.Answers.Count - 1)]
        $r.Next++
        $status = if ($x.ContainsKey('Status')) { [int]$x.Status } else { 200 }
        if ($status -ge 400) {
            $resp = New-Object System.Net.Http.HttpResponseMessage([System.Enum]::ToObject([System.Net.HttpStatusCode], $status))
            if ($x.Headers) { foreach ($k in $x.Headers.Keys) { [void]$resp.Headers.TryAddWithoutValidation($k, [string]$x.Headers[$k]) } }
            $er = New-Object System.Management.Automation.ErrorRecord((New-Object ApiFailException("Response status code does not indicate success: $status ($($x.Reason)).", $resp)), 'WebCmdletWebResponseException', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
            if ($x.ContainsKey('ErrorDetails')) { $er.ErrorDetails = New-Object System.Management.Automation.ErrorDetails([string]$x.ErrorDetails) }
            $PSCmdlet.ThrowTerminatingError($er)
        }
        $content = ''
        if ($x.ContainsKey('Bytes')) { $content = $x.Bytes }
        elseif ($x.Body -is [string]) { $content = $x.Body }
        elseif ($null -ne $x.Body) { $content = $x.Body | ConvertTo-Json -Depth 20 -Compress }
        return [pscustomobject]@{ StatusCode = $status; Content = $content; Headers = $x.Headers }
    }
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}'; Headers = $null }
}

# ------------------------------------------------------------------ numbers that are the same everywhere
# Nothing in the sample is random. This is a small linear congruential generator (the constants of the C library), so the same seed gives the same numbers on every machine and on every
# version of PowerShell; Get-Random and System.Random are not used because their sequences are not promised to stay the same.
$script:SampleSeed = [long]1
function Set-SampleSeed { param([long]$Seed) $script:SampleSeed = ($Seed -band 0x7FFFFFFF) }
function Get-SampleNext {
    $script:SampleSeed = (($script:SampleSeed * 1103515245) + 12345) -band 0x7FFFFFFF
    return $script:SampleSeed
}
# A number from 0 up to, but not including, Max.
function Get-SampleInt { param([int]$Max) if ($Max -le 1) { return 0 }; return [int][Math]::Floor((Get-SampleNext) / 2147483648.0 * $Max) }
# A number from 0 up to, but not including, 1.
function Get-SampleUnit { return ((Get-SampleNext) / 2147483648.0) }

# ------------------------------------------------------------------ the made-up people
function Get-SamplePeople {
    $rows = @'
a1111111-1111-4111-8111-000000000001|Jane Doe|jane.doe@contoso.example|Governance lead
a1111111-1111-4111-8111-000000000002|Marcus Webb|marcus.webb@contoso.example|Center of Excellence lead
a1111111-1111-4111-8111-000000000003|Priya Nair|priya.nair@contoso.example|Power Platform administrator
a1111111-1111-4111-8111-000000000004|Tom Okafor|tom.okafor@contoso.example|Finance analyst
a1111111-1111-4111-8111-000000000005|Elena Petrova|elena.petrova@contoso.example|Security architect
a1111111-1111-4111-8111-000000000006|Maya Chen|maya.chen@contoso.example|Field operations
a1111111-1111-4111-8111-000000000007|Luis Herrera|luis.herrera@contoso.example|HR systems
a1111111-1111-4111-8111-000000000008|Sofia Rossi|sofia.rossi@contoso.example|Procurement
a1111111-1111-4111-8111-000000000009|Kenji Watanabe|kenji.watanabe@contoso.example|Grid operations
a1111111-1111-4111-8111-000000000010|Amara Okoye|amara.okoye@contoso.example|Customer care
a1111111-1111-4111-8111-000000000011|Daniel Brooks|daniel.brooks@contoso.example|Left the company (account disabled)
'@
    foreach ($r in ($rows -split "`r?`n" | Where-Object { $_.Trim() })) {
        $p = $r.Split('|')
        [pscustomobject]@{ Id = $p[0]; Name = $p[1]; Upn = $p[2]; Role = $p[3] }
    }
}
function Get-SamplePersonId { param([int]$N) return ('a1111111-1111-4111-8111-{0:D12}' -f $N) }
# An account that no longer exists: the owner of an asset that was never reassigned.
$sampleDeletedOwner = 'a1111111-1111-4111-8111-000000000099'

# ------------------------------------------------------------------ the made-up environments
function Get-SampleEnvironment {
    param([int]$Age)
    $gProd = '11111111-1111-4111-8111-111111111111'
    $gFin = '22222222-2222-4222-8222-222222222222'
    $rows = @'
1|Contoso Production|Production|1|Prod zone|1|1|P28D|2024-03-01|3|58|151|2
2|Contoso Energy (default)|Default|0||1|0|P7D|2023-05-12|3|41|37|0
3|Microsoft 365 Copilot Chat|Production|0||0|0||2025-04-22|0|0|0|0
4|Field Operations Prod|Production|1|Prod zone|1|1|P28D|2024-06-18|3|22|64|0
5|Customer Care Prod|Production|1|Prod zone|1|1|P28D|2024-08-27|3|17|41|1
6|Finance Prod|Production|1|Finance zone|1|1|P28D|2024-09-10|3|12|13|0
7|Contoso Sandbox|Sandbox|1|Prod zone|1|1|P7D|2024-03-05|3|9|11|0
8|Contoso Dev|Developer|1||1|1|P7D|2025-02-03|2|3|0|0
9|Center of Excellence|Production|1|Prod zone|1|1|P28D|2024-02-12|2|20|55|0
10|Pipelines Host|Production|1||1|1|P28D|2024-11-19|2|0|8|0
11|Grid Analytics Dev|Developer|0||1|0|P7D|2025-01-14|9|7|3|0
12|Marcus Webb's Environment|Developer|0||1|0|P7D|2026-02-09|2|5|2|0
13|Procurement Trial|Trial|0||1|0|P7D|2026-10-02|8|0|0|0
14|Safety Training Sandbox|Sandbox|0||1|0|P7D|2026-03-17|9|2|1|0
15|Facilities Team Hub|Teams|0||0|0|P7D|2025-05-02|6|2|1|0
'@
    $keep = @(15, 12, 10)[[Math]::Min($Age, 2)]
    foreach ($r in ($rows -split "`r?`n" | Where-Object { $_.Trim() })) {
        $p = $r.Split('|')
        $n = [int]$p[0]
        if ($n -gt $keep) { continue }
        $type = $p[2]
        $id = if ($type -eq 'Default') { "default-$sampleTenantGuid" } else { ('e0000000-0000-4000-8000-{0:D12}' -f $n) }
        $group = $p[4]
        [pscustomobject]@{
            Id = $id; Name = $p[1]; Type = $type; IsManaged = ($p[3] -eq '1'); GroupId = $(if ($group -eq 'Prod zone') { $gProd } elseif ($group -eq 'Finance zone') { $gFin } else { '' }); Group = $group
            Location = 'unitedstates'; CreatedAt = ($p[8] + 'T09:00:00Z'); LastModifiedAt = '2026-11-20T09:00:00Z'
            SecurityGroupId = $(if ($p[6] -eq '1') { 'b2222222-2222-4222-8222-000000000001' } else { '' }); State = 'Ready'; Geo = 'US'
            Url = $(if ($p[5] -eq '1') { "https://org$n.crm.dynamics.com" } else { '' }); DataverseId = $(if ($p[5] -eq '1') { ('d0000000-0000-4000-8000-{0:D12}' -f $n) } else { '' })
            Retention = $p[7]; Cmk = $false; Vnet = ($n -eq 1); ProtectionLevel = 'Standard'; AzureRegion = 'eastus'
            CreatedById = $(if ($p[9] -ne '0') { Get-SamplePersonId ([int]$p[9]) } else { '' }); CreatedByType = $(if ($p[9] -ne '0') { 'User' } else { '' }); AdminMode = 'Disabled'
            Apps = [int]$p[10]; Flows = [int]$p[11]; Agents = 0; Sites = [int]$p[12]; InMgmtApi = $true
        }
    }
}

# ------------------------------------------------------------------ the made-up agents
# Name|Environment number|Authentication|Channels|Harness|Orchestration|Last published|Owner number|Flags|First seen (0 = new in the latest run, 2 = in every run)
# Flags: tenant (shared with the entire tenant), web (web search), write:<Operation> and read:<Operation> (a tool that runs as the maker).
function Get-SampleAgentRow {
    param([int]$Age, $Environments)
    $rows = @'
HR Policy Assistant|1|E|Teams, Microsoft 365 Copilot|S|G|2026-10-21|7|tenant|2
IT Helpdesk Agent|1|E|Teams, Microsoft 365 Copilot|S|G|2026-11-18|2|tenant,web|2
Benefits Enrollment Guide|1|E|Teams|S|C|2026-03-02|7||2
Travel and Expense Helper|1|E|Teams|S|G|2026-09-09|4|write:SendEmailV2|2
Policy Document Search|1|E|Teams, Microsoft 365 Copilot|S|G|2026-11-02|1|tenant|2
New Hire Onboarding|1|E|Teams|S|C|2025-08-14|7||2
Facilities Request Bot|1|E|Teams|S|C|2025-02-11|8||2
Contract Q&A Assistant|1|E|Teams, Microsoft 365 Copilot|S|G|2026-11-25|8|tenant|2
Training Catalog Assistant|1|E|Teams|S|G|2026-06-30|7||2
Executive Briefing Agent|1|E|Teams, Microsoft 365 Copilot|X|G|2026-12-01|1||2
Procurement Copilot|1|E|Teams|S|G|2026-10-05|8|write:CreateItem|2
Wellness Program FAQ|1|N|Direct Line Channels|S|C|2025-04-03|7||2
My Meeting Notes|2|E|Teams|S|G|2026-02-02|6||2
Quick Answers|2|E|Teams|S|C|2025-06-19|9||2
Team Standup Bot|2|E|Teams|S|C||10||2
Site Visit Checklist|2|E|Teams|S|G|2026-07-01|6|write:CreateItem|2
Lunch Poll|2|E||S|C||10||2
Ask Marcus|2|N|Demo website|S|G|2026-08-12|2|web|1
Invoice Status Lookup|2|E|Teams|S|G|2026-10-30|4|write:SendEmailV2|2
Old Inspection Bot|2|E|Teams|S|C|2024-09-12|11||2
Vendor Contact Finder|2|O|Teams|S|G|2026-05-20|99||2
Field Safety Advisor|4|E|Teams, Microsoft 365 Copilot|H|G|2026-11-29|9|tenant|2
Crew Scheduler|4|E|Teams|S|G|2026-10-08|6|write:CreateItem,write:SendEmailV2|2
Work Order Assistant|4|E|Teams|S|G|2026-11-14|6||2
Hazard Report Intake|4|E|Teams, Direct Line Channels|S|C|2026-09-22|9||2
Substation Inspection Guide|4|E|Teams|S|G|2026-08-17|9||2
Vehicle Check-out Bot|4|E|Teams|S|C|2025-11-03|6||2
Permit Status Bot|4|N|Direct Line Channels|S|C|2026-04-27|9||0
Outage Status Assistant|5|N|Direct Line Channels|S|G|2026-10-12|10||0
Billing Questions Agent|5|E|Teams, Direct Line Channels|S|G|2026-11-21|10|write:SendEmailV2|2
Start-Stop Service Agent|5|E|Teams|S|C|2026-07-15|10||2
Meter Reading Support|5|E|Teams, Microsoft 365 Copilot|S|G|2026-11-30|10|tenant|2
Rate Plan Explainer|5|E|Teams|S|G|2026-09-03|5|web|2
Complaint Triage|5|E|Teams|S|G|2026-10-26|10|write:CreateItem|2
Escalation Router|5|E|Teams|S|C||10||2
Customer FAQ Assistant|5|E|Teams, Direct Line Channels|S|G|2026-12-02|10||2
Month-end Close Assistant|6|E|Teams|S|G|2026-11-27|4||2
Accounts Payable Helper|6|E|Teams|S|G|2026-10-14|4|write:SendEmailV2|2
Budget Variance Explainer|6|E|Teams, Microsoft 365 Copilot|S|G|2026-11-10|4||2
Sandbox Prototype 1|7|E|Teams|S|G||2||2
Sandbox Prototype 2|7|E|Teams|S|G|2026-06-02|2||2
Knowledge Base Trial|7|E|Teams|S|G|2026-05-12|1|web|2
Safety Q&A Pilot|7|E|Teams|S|G|2026-09-30|9||2
Dev Test Agent|8|E|Teams|S|G||2||2
CoE Governance Assistant|9|E|Teams, Microsoft 365 Copilot|S|G|2026-11-05|2|tenant|2
Grid Forecast Explainer|11|E|Teams|S|G|2026-10-19|9||1
Load Data Q&A|11|E|Teams|S|G|2026-11-12|9|web|1
Marcus Scratch Agent|12|E|Teams|S|G||2||1
Test Bot 2|12|E|Teams|S|C||2||1
Demo Day Agent|12|E|Teams|S|G|2026-07-07|2||1
'@
    $auth = @{ E = 'Microsoft Entra'; N = 'None'; O = 'Generic OAuth 2.0' }
    $harness = @{ S = 'Standard'; H = 'GitHub Copilot'; X = 'Copilot Chat' }
    $orch = @{ G = 'Generative'; C = 'Classic' }
    # The environments come in number order and the later runs keep the first ones, so the position is the number.
    $envByNumber = @{}
    for ($k = 1; $k -le @($Environments).Count; $k++) { $envByNumber[$k] = @($Environments)[$k - 1] }
    $i = 0
    foreach ($r in ($rows -split "`r?`n" | Where-Object { $_.Trim() })) {
        $i++
        $p = $r.Split('|')
        if ($Age -gt [int]$p[9]) { continue }
        $envNumber = [int]$p[1]
        $e = $envByNumber[$envNumber]
        if (-not $e) { continue }
        $ops = New-Object System.Collections.ArrayList
        foreach ($f in @($p[8].Split(',') | Where-Object { $_ })) {
            if ($f -like 'write:*') { [void]$ops.Add([pscustomobject]@{ Connector = $(if ($f -like '*SendEmail*') { 'shared_office365' } else { 'shared_sharepointonline' }); Operation = $f.Substring(6); UsedAs = 'Tool'; Enabled = $true; Consent = $false; When = 'Anytime'; Provider = 'Maker'; CreatedBy = '' }) }
        }
        $flags = @($p[8].Split(','))
        $owner = if ([int]$p[7] -eq 99) { $sampleDeletedOwner } else { Get-SamplePersonId ([int]$p[7]) }
        # What the inventory adds about how an agent is built and shared: the model (a classic agent has none), an Entra Agent ID for a few, the creator (often not the owner), and the
        # counts of tool operations and connectors. Some agents do not report their sharing or their connectors, which the pages say as Not reported.
        $model = ''
        if ($p[5] -eq 'G') { $model = @('gpt-4.1', 'gpt-4o', 'gpt-5', 'gpt-4.1')[$i % 4] }
        $entra = if ($p[0] -in 'IT Helpdesk Agent', 'Meter Reading Support', 'Field Safety Advisor', 'Executive Briefing Agent', 'CoE Governance Assistant', 'Contract Q&A Assistant') { ('d0000000-0000-4000-8000-{0:D12}' -f $i) } else { '' }
        $creator = if ($i % 5 -eq 0 -and [int]$p[7] -ne 99) { Get-SamplePersonId (1 + ($i % 10)) } else { $owner }
        $created = [datetime]::ParseExact(('2025-' + ('{0:D2}' -f (1 + ($i % 12))) + '-15'), 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
        # an agent is created before it is first published
        if ($p[6]) { $firstPublish = [datetime]::ParseExact($p[6], 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture); if ($created -ge $firstPublish.AddDays(-14)) { $created = $firstPublish.AddDays(-(30 + ($i % 60))) } }
        [pscustomobject]@{
            Agent = $p[0]; Id = ('c0000000-0000-4000-8000-{0:D12}' -f $i); EnvironmentId = $e.Id; Environment = $e.Name; Owner = $owner; CreatedIn = 'Copilot Studio'
            Harness = $harness[$p[4]]; Orchestration = $orch[$p[5]]; Auth = $auth[$p[2]]; Channels = $p[3]; LastPublished = $(if ($p[6]) { $p[6] + 'T00:00:00Z' } else { '' })
            Created = $created.ToString("yyyy-MM-dd'T'00:00:00'Z'", [System.Globalization.CultureInfo]::InvariantCulture); ViewerUsers = ($i % 9); ViewerGroups = ($i % 3); EntireTenant = ($flags -contains 'tenant'); EditorUsers = ($i % 4); EditorGroups = 0
            WebSearch = ($flags -contains 'web'); Quarantined = $false; IsManagedSolution = $null; Ops = @($ops)
            Model = $model; EntraAgentId = $entra; CreatedBy = $creator
            CapabilityOperations = $(if ($ops.Count -gt 0) { 3 + ($i % 9) } else { $null }); CapabilityConnectors = $(if ($ops.Count -gt 0) { 1 + ($i % 3) } else { $null })
            ConnectorsReported = ($i % 6 -ne 0); ConnectorsListed = ($i % 4); ViewersReported = ($i % 9 -ne 0); EditorsReported = ($i % 9 -ne 0)
        }
    }
}

# ------------------------------------------------------------------ the pages that need data of their own
# Each function below fills the state that the model of one page reads, from the made-up estate and in the shape the script reads in a real run. They are called once per run, just before
# the report is written: the Estate (the inventory, the owner lookup and the connector catalog), the Spend and capacity page (a mock network answers the real collection code) and People
# and access (what the Entra and Dataverse checks hand to the page). Every name, number and date in them is invented.

# The connectors that apps, flows and agents list: Id|Name|Publisher|Tier|Deprecated|Release|Weight (how often assets pick it). Yammer, Office 365 Groups and Text Analytics are deprecated and
# are given to six named assets, so their weight is 0. A connector that is not in this catalog (the custom ones below) is counted as custom.
function Get-SampleConnectorCatalog {
    $rows = @'
shared_sharepointonline|SharePoint|Microsoft|Standard|0|Production|60
shared_office365|Office 365 Outlook|Microsoft|Standard|0|Production|44
shared_teams|Microsoft Teams|Microsoft|Standard|0|Production|24
shared_commondataserviceforapps|Microsoft Dataverse|Microsoft|Standard|0|Production|24
shared_excelonlinebusiness|Excel Online (Business)|Microsoft|Standard|0|Production|18
shared_onedriveforbusiness|OneDrive for Business|Microsoft|Standard|0|Production|14
shared_approvals|Approvals|Microsoft|Standard|0|Production|12
shared_office365users|Office 365 Users|Microsoft|Standard|0|Production|12
shared_sql|SQL Server|Microsoft|Premium|0|Production|10
shared_http|HTTP|Microsoft|Premium|0|Production|6
shared_webcontents|HTTP with Microsoft Entra ID (preauthorized)|Microsoft|Premium|0|Production|4
shared_servicenow|ServiceNow|ServiceNow|Premium|0|Production|4
shared_azureblob|Azure Blob Storage|Microsoft|Standard|0|Production|4
shared_planner|Planner|Microsoft|Standard|0|Production|2
shared_visualstudioteamservices|Azure DevOps|Microsoft|Standard|0|Production|2
shared_kustoazure|Azure Data Explorer|Microsoft|Premium|0|Preview|1
shared_gmail|Gmail|Microsoft|Standard|0|Production|2
shared_dropbox|Dropbox|Microsoft|Standard|0|Production|2
shared_smtp|SMTP|Microsoft|Standard|0|Production|2
shared_twitter|X|Microsoft|Standard|0|Production|1
shared_yammer|Yammer|Microsoft|Standard|1|Production|0
shared_office365groups|Office 365 Groups|Microsoft|Standard|1|Production|0
shared_cognitiveservicestextanalytics|Text Analytics|Microsoft|Premium|1|Production|0
'@
    foreach ($line in ($rows -split "`r?`n" | Where-Object { $_.Trim() })) {
        $p = $line.Split('|')
        [pscustomobject]@{ Id = $p[0]; Name = $p[1]; Publisher = $p[2]; Tier = $p[3]; Deprecated = ($p[4] -eq '1'); Release = $p[5]; Weight = [int]$p[6] }
    }
}
# Made-up connectors that a maker built; they are not in the catalog.
$sampleCustomConnector = 'shared_contoso-5fhr-5fapi-5f1a2b3c4d', 'shared_fabrikam-5forders-5f9d8e7f6a', 'shared_pumpscada-5fgateway-5f4c5d6e7f'
# Connectors that send data to a service outside Microsoft (the list finding 8.6 is about).
$sampleExternalConnector = 'shared_gmail', 'shared_dropbox', 'shared_smtp', 'shared_twitter'

# The people who build: the ten named people first (a few of them own a lot), then made-up makers. The names are common first and last names put together, the domain is the reserved .example.
$sampleFirstName = 'Aisha;Ben;Carla;Dmitri;Esra;Felix;Grace;Hiro;Ines;Jamal;Kira;Liam;Mina;Noah;Olga;Paulo;Quinn;Rosa;Sven;Tara;Uma;Viktor;Wen;Xavier;Yusuf;Zoe'.Split(';')
$sampleLastName = 'Abara;Bianchi;Duarte;Eriksen;Farouk;Gupta;Hansen;Ito;Jovanovic;Khan;Lindqvist;Moreau;Novak;Okoye;Park;Quist;Reyes;Silva;Tanaka;Vance'.Split(';')
$sampleGuestMaker = 'c3333333-3333-4333-8333-000000000001'
$sampleServiceMaker = 'c3333333-3333-4333-8333-000000000005'
function Get-SampleMaker {
    $people = @(Get-SamplePeople)
    $list = New-Object System.Collections.ArrayList
    foreach ($n in 6, 8, 9, 10, 4, 2, 7, 3, 5, 1) { $p = $people[$n - 1]; [void]$list.Add([pscustomobject]@{ Id = $p.Id; Name = $p.Name; Upn = $p.Upn }) }
    for ($i = 1; $i -le 36; $i++) {
        $name = '{0} {1}' -f $sampleFirstName[$i % 26], $sampleLastName[(3 * $i) % 20]
        [void]$list.Add([pscustomobject]@{ Id = ('b2222222-2222-4222-8222-{0:D12}' -f $i); Name = $name; Upn = (($name -replace '\s', '.').ToLower() + '@contoso.example') })
    }
    return @($list)
}

$sampleAppWord = 'Expense;Leave request;Safety observation;Pump inspection;Permit to work;Site visit;Asset tracker;Invoice approval;Fleet;Training;Incident;Shift handover;Meter reading;Contractor onboarding;Procurement;Outage log;Compliance check;Visitor sign-in;Inventory count;Customer survey'.Split(';')
$sampleAppKind = 'app;tracker;portal;checklist;dashboard;form;register;assistant;planner;viewer'.Split(';')
$sampleFlowVerb = 'sync;notify;approval;nightly export;new item alert;archive;digest;reminder'.Split(';')

# One record of the inventory the way the Power Platform API returns it: the ID is the name, the rest is in properties.
function New-SampleInventoryRow {
    param([string]$Id, [string]$Type, [System.Collections.IDictionary]$Property)
    [pscustomobject]@{ name = $Id; type = $Type; properties = [pscustomobject]$Property }
}
function New-SampleResult { param($Rows) [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = @($Rows); Truncated = $false } }

# The inventory of one run: apps, flows, agents and Power Pages sites with their owners, dates and connectors. The assets that the usage lists and the orphan findings name come first, so a
# name on one page is the same asset on the others; the rest are generated from the environment counts (and the counts follow the list, so a page never counts a different number).
function New-SampleEstateInventory {
    param($S, [int]$Age)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $now = $script:SampleNow.Date
    $iso = { param([datetime]$d) $d.ToString("yyyy-MM-dd'T'09:00:00'Z'", $inv) }
    $envs = @($S.Envs)
    $envByName = @{}; foreach ($e in $envs) { $envByName[$e.Name.ToLower()] = $e }
    $makers = @(Get-SampleMaker)
    $catalog = @(Get-SampleConnectorCatalog)
    $weights = @($catalog | Where-Object { $_.Weight -gt 0 })
    $weightTotal = 0; foreach ($c in $weights) { $weightTotal += $c.Weight }
    $pickConnector = {
        param([bool]$AllowCustom)
        if ($AllowCustom -and (Get-SampleInt 40) -eq 0) { return $sampleCustomConnector[(Get-SampleInt $sampleCustomConnector.Count)] }
        $t = Get-SampleInt $weightTotal; $acc = 0
        foreach ($c in $weights) { $acc += $c.Weight; if ($t -lt $acc) { return $c.Id } }
        return $weights[0].Id
    }
    $newConnector = {
        param([int]$Max, [bool]$AllowCustom)
        $n = Get-SampleInt ($Max + 1)
        $seen = @{}
        $out = New-Object System.Collections.ArrayList
        for ($i = 0; $i -lt $n; $i++) {
            $c = & $pickConnector $AllowCustom
            if (-not $seen.ContainsKey($c)) { $seen[$c] = 1; [void]$out.Add([pscustomobject]@{ connectorId = $c; operations = @() }) }
        }
        return , @($out)
    }
    $ownerPick = { $u = Get-SampleUnit; return $makers[[int][Math]::Floor($makers.Count * $u * $u)].Id }
    $date = {
        param([bool]$Stale)
        $age = 45 + (Get-SampleInt 1300)
        $created = $now.AddDays(-$age)
        # a stale asset was last changed more than a year ago (and so is older than that); any other was changed within the year, after it was created
        $ago = if ($Stale -and $age -gt 400) { 366 + (Get-SampleInt ($age - 365)) } else { 5 + (Get-SampleInt ([Math]::Min($age, 365) - 4)) }
        return @($created, $now.AddDays(-$ago))
    }
    # an asset is created before it is last changed (a seeded asset has a fixed change date, so its creation date can need to move back)
    $createdFor = {
        param([datetime]$Created, [string]$Modified)
        $m = [datetime]::ParseExact($Modified.Substring(0, 10), 'yyyy-MM-dd', $inv)
        if ($Created -gt $m) { return $m.AddDays(-(30 + (Get-SampleInt 500))) }
        return $Created
    }

    # ---- the assets that other pages name: the usage lists and the orphaned assets
    $seed = @{ App = (New-Object System.Collections.ArrayList); Flow = (New-Object System.Collections.ArrayList) }
    $seedKey = @{ App = @{}; Flow = @{} }
    $addSeed = {
        param([string]$Kind, [string]$Name, [string]$EnvName, [string]$Owner, [string]$Id = '', $Reach = $null, [string]$Modified = '')
        if (-not $Name -or -not $EnvName -or -not $envByName.ContainsKey($EnvName.ToLower())) { return }
        $k = ($EnvName + '|' + $Name).ToLower()
        if ($seedKey[$Kind].ContainsKey($k)) {
            $x = $seedKey[$Kind][$k]
            if ($Reach -and -not $x.Reach) { $x.Reach = $Reach }
            if ($Modified -and -not $x.Modified) { $x.Modified = $Modified }
            return
        }
        $x = [pscustomobject]@{ Name = $Name; Env = $envByName[$EnvName.ToLower()]; Owner = $Owner; Id = $Id; Reach = $Reach; Modified = $Modified }
        $seedKey[$Kind][$k] = $x
        [void]$seed[$Kind].Add($x)
    }
    foreach ($o in @($S.Orphans | Where-Object { $_.Kind -in 'App', 'Flow' })) {
        $env = @($envs | Where-Object { $_.Id -eq $o.Env })[0]
        & $addSeed $o.Kind $o.Name $env.Name $o.Owner $o.Id $null (& $iso $now.AddDays(-(430 + 37 * $seed[$o.Kind].Count)))
    }
    foreach ($k in 'TopUsedAssets', 'TopSharedApps', 'UnusedApps') {
        if (-not $script:Usage.Contains($k)) { continue }
        foreach ($r in @($script:Usage[$k].Rows)) {
            $name = if ($r.PSObject.Properties['Name']) { $r.Name } else { $r.App }
            $reach = $null
            if ($r.PSObject.Properties['SharedUsers']) { $reach = @([int]$r.SharedUsers, [int]$r.SharedGroups) }
            $mod = if ($r.PSObject.Properties['LastModified']) { [string]$r.LastModified } else { '' }
            & $addSeed 'App' $name $r.Environment $r.Owner '' $reach $mod
        }
    }
    foreach ($k in 'UnusedFlows', 'TopFlows') {
        if (-not $script:Usage.Contains($k)) { continue }
        foreach ($r in @($script:Usage[$k].Rows)) { & $addSeed 'Flow' $r.Flow $r.Environment $r.Owner '' $null ([string]$r.LastModified) }
    }
    # a flow that the Top flows list and the Unused flows list do not name gets no seed; the lists come from the usage builder above

    $apps = New-Object System.Collections.ArrayList; $flows = New-Object System.Collections.ArrayList; $sites = New-Object System.Collections.ArrayList
    $reachRows = New-Object System.Collections.ArrayList
    $appN = 0; $flowN = 0
    $noOwnerLeft = 12
    # a name is used once in the tenant for each kind, so two assets of one owner never tie when a list is sorted by name (a tie would be ordered by the hash order of the process)
    $usedApp = @{}; $usedFlow = @{}
    foreach ($x in $seed.App) { $usedApp[$x.Name.ToLower()] = 1 }
    foreach ($x in $seed.Flow) { $usedFlow[$x.Name.ToLower()] = 1 }
    foreach ($e in $envs) {
        # ---- apps
        $mine = @($seed.App | Where-Object { $_.Env.Id -eq $e.Id })
        $target = [Math]::Max([int]$e.Apps, $mine.Count)
        for ($i = 0; $i -lt $target; $i++) {
            $appN++
            $sd = if ($i -lt $mine.Count) { $mine[$i] } else { $null }
            $stale = ((Get-SampleInt 100) -lt 40)
            $d = & $date $stale
            if ($sd) { $name = $sd.Name; $owner = $sd.Owner }
            else {
                $name = '{0} {1}' -f $sampleAppWord[(Get-SampleInt 20)], $sampleAppKind[(Get-SampleInt 10)]
                $owner = & $ownerPick
                if ($usedApp.ContainsKey($name.ToLower())) { $n = 2; while ($usedApp.ContainsKey(("$name $n").ToLower())) { $n++ }; $name = "$name $n" }
                if ($noOwnerLeft -gt 0 -and $appN % 37 -eq 0) { $owner = ''; $noOwnerLeft-- }
                elseif ($e.Name -eq 'Grid Analytics Dev' -and $i -lt $mine.Count + 3) { $owner = $sampleGuestMaker }
            }
            $usedApp[$name.ToLower()] = 1
            $id = if ($sd -and $sd.Id) { $sd.Id } else { 'd4444444-4444-4444-8444-{0:D12}' -f $appN }
            $modified = if ($sd -and $sd.Modified) { [string]$sd.Modified } else { & $iso $d[1] }
            $r = (Get-SampleInt 100)
            $type = if ($r -lt 85) { 'microsoft.powerapps/canvasapps' } elseif ($r -lt 97) { 'microsoft.powerapps/modeldrivenapps' } else { 'microsoft.powerapps/apps' }
            $p = [ordered]@{ displayName = $name; environmentId = $e.Id; ownerId = $owner; createdAt = (& $iso (& $createdFor $d[0] $modified)); createdBy = $owner; lastModifiedAt = $modified; lastModifiedBy = (& $ownerPick); isQuarantined = $false }
            if ($type -eq 'microsoft.powerapps/apps') { $p['subType'] = $(if ((Get-SampleInt 2) -eq 0) { 'microsoftApp' } else { 'appBuilderApp' }) }
            if ($type -eq 'microsoft.powerapps/canvasapps') { $p['powerPlatformConnectors'] = (& $newConnector 4 $true) }
            if ($sd -and $sd.Id -and $sd.Name -eq 'Old Meter Survey') { $p['powerPlatformConnectors'] = @([pscustomobject]@{ connectorId = 'shared_office365groups'; operations = @() }, [pscustomobject]@{ connectorId = 'shared_sharepointonline'; operations = @() }) }
            elseif ($sd -and $sd.Id -and $sd.Name -eq 'Vendor Scorecard') { $p['powerPlatformConnectors'] = @([pscustomobject]@{ connectorId = 'shared_yammer'; operations = @() }) }
            elseif ($sd -and $sd.Id -and $sd.Name -eq 'Crew Timesheet') { $p['powerPlatformConnectors'] = @([pscustomobject]@{ connectorId = 'shared_office365groups'; operations = @() }, [pscustomobject]@{ connectorId = 'shared_sql'; operations = @() }) }
            [void]$apps.Add((New-SampleInventoryRow $id $type $p))
            if ($sd -and $sd.Reach) { [void]$reachRows.Add([pscustomobject]@{ App = $name; Environment = $e.Name; AppId = $id; SharedUsers = $sd.Reach[0]; SharedGroups = $sd.Reach[1]; LastModified = $modified }) }
            elseif ((Get-SampleInt 100) -lt 65) { [void]$reachRows.Add([pscustomobject]@{ App = $name; Environment = $e.Name; AppId = $id; SharedUsers = [int]((Get-SampleUnit) * (Get-SampleUnit) * 260); SharedGroups = (Get-SampleInt 4); LastModified = $modified }) }
        }
        $e.Apps = $target
        # ---- flows
        $mineF = @($seed.Flow | Where-Object { $_.Env.Id -eq $e.Id })
        $targetF = [Math]::Max([int]$e.Flows, $mineF.Count)
        for ($i = 0; $i -lt $targetF; $i++) {
            $flowN++
            $sd = if ($i -lt $mineF.Count) { $mineF[$i] } else { $null }
            $d = & $date ((Get-SampleInt 100) -lt 40)
            if ($sd) { $name = $sd.Name; $owner = $sd.Owner }
            else {
                $name = '{0} {1}' -f $sampleAppWord[(Get-SampleInt 20)], $sampleFlowVerb[(Get-SampleInt 8)]
                $owner = & $ownerPick
                if ($usedFlow.ContainsKey($name.ToLower())) { $n = 2; while ($usedFlow.ContainsKey(("$name $n").ToLower())) { $n++ }; $name = "$name $n" }
                if ($noOwnerLeft -gt 0 -and $flowN % 41 -eq 0) { $owner = ''; $noOwnerLeft-- }
                elseif ($e.Name -eq 'Pipelines Host') { $owner = $sampleServiceMaker }
            }
            $usedFlow[$name.ToLower()] = 1
            $id = if ($sd -and $sd.Id) { $sd.Id } else { 'f5555555-5555-4555-8555-{0:D12}' -f $flowN }
            $modified = if ($sd -and $sd.Modified) { [string]$sd.Modified } else { & $iso $d[1] }
            $r = (Get-SampleInt 100)
            $type = if ($r -lt 93) { 'microsoft.powerautomate/cloudflows' } elseif ($r -lt 98) { 'microsoft.powerautomate/agentflows' } else { 'microsoft.powerautomate/m365agentflows' }
            $conn = & $newConnector 3 $true
            if (@($conn).Count -eq 0) { $conn = @([pscustomobject]@{ connectorId = 'shared_sharepointonline'; operations = @() }) }
            if ($sd -and $sd.Id -and $sd.Name -eq 'Notify On Permit Change') { $conn = @([pscustomobject]@{ connectorId = 'shared_yammer'; operations = @() }, [pscustomobject]@{ connectorId = 'shared_teams'; operations = @() }) }
            elseif ($sd -and $sd.Id -and $sd.Name -eq 'Sync Vendor List') { $conn = @([pscustomobject]@{ connectorId = 'shared_office365groups'; operations = @() }, [pscustomobject]@{ connectorId = 'shared_sharepointonline'; operations = @() }) }
            elseif ($sd -and $sd.Id -and $sd.Name -eq 'Weekly Outage Digest') { $conn = @([pscustomobject]@{ connectorId = 'shared_cognitiveservicestextanalytics'; operations = @() }, [pscustomobject]@{ connectorId = 'shared_office365'; operations = @() }) }
            $p = [ordered]@{ displayName = $name; environmentId = $e.Id; ownerId = $owner; createdAt = (& $iso (& $createdFor $d[0] $modified)); createdBy = $owner; lastModifiedAt = $modified; lastModifiedBy = (& $ownerPick); isQuarantined = $false; powerPlatformConnectors = $conn }
            [void]$flows.Add((New-SampleInventoryRow $id $type $p))
        }
        $e.Flows = $targetF
    }
    # ---- Power Pages sites: two public portals and an internal hub (the findings name them)
    $siteSpec = @(@('Customer Outage Portal', 'Contoso Production', $true, 10), @('Vendor Portal', 'Contoso Production', $true, 8), @('Safety Hub', 'Customer Care Prod', $false, 10))
    $siteN = 0
    foreach ($x in $siteSpec) {
        $siteN++
        $e = $envByName[$x[1].ToLower()]
        if (-not $e) { continue }
        $owner = Get-SamplePersonId $x[3]
        $d = & $date $false
        $mod = & $iso $now.AddDays($(if ($x[0] -eq 'Safety Hub') { -240 } else { -12 * $siteN }))
        [void]$sites.Add((New-SampleInventoryRow ('a6666666-6666-4666-8666-{0:D12}' -f $siteN) 'microsoft.powerpages/sites' ([ordered]@{ displayName = $x[0]; environmentId = $e.Id; ownerId = $owner; createdAt = (& $iso (& $createdFor $d[0] $mod)); createdBy = $owner; lastModifiedAt = $mod; anonymousAccessAllowed = $x[2]; siteType = 'Production' })))
    }
    foreach ($e in $envs) { $e.Sites = @($sites | Where-Object { $_.properties.environmentId -eq $e.Id }).Count }
    # ---- agents: the agent register of the estate, in the shape of the inventory
    $agents = New-Object System.Collections.ArrayList
    foreach ($a in @($S.Agents)) {
        $conn = New-Object System.Collections.ArrayList
        foreach ($o in @($a.Ops)) { if (-not @($conn | Where-Object { $_.connectorId -eq $o.Connector }).Count) { [void]$conn.Add([pscustomobject]@{ connectorId = $o.Connector; operations = @() }) } }
        foreach ($c in (& $newConnector 2 $false)) { if (-not @($conn | Where-Object { $_.connectorId -eq $c.connectorId }).Count) { [void]$conn.Add($c) } }
        $p = [ordered]@{
            displayName = $a.Agent; environmentId = $a.EnvironmentId; ownerId = $a.Owner; createdAt = $a.Created; createdBy = $a.CreatedBy; harness = $a.Harness; createdIn = $a.CreatedIn
            sharedWithViewers = [pscustomobject]@{ userCount = $a.ViewerUsers; groupCount = $a.ViewerGroups; entireTenant = $a.EntireTenant }; powerPlatformConnectors = @($conn)
        }
        if ($a.LastPublished) { $p['lastPublishedAt'] = $a.LastPublished }
        [void]$agents.Add((New-SampleInventoryRow $a.Id 'microsoft.copilotstudio/agents' $p))
    }
    return [pscustomobject]@{ Apps = @($apps); Flows = @($flows); Sites = @($sites); Agents = @($agents); Catalog = $catalog; Reach = @($reachRows); Makers = $makers }
}

# The Estate page reads the inventory, the owner lookup (names, accounts, what became of each account), the connector catalog, the data policies and the usage lists. The owner lookup of
# a real run asks Microsoft Graph about the owners of the assets: an account that no longer exists is Deleted, a disabled one is Disabled and a guest has #EXT# in its name.
function Set-SampleEstateState {
    param($Estate, [int]$Age)
    $S = $Estate
    Set-SampleSeed (7000 + $Age)
    $g = New-SampleEstateInventory $S $Age
    $S.Inventory = $g
    $catalogRows = @($g.Catalog | ForEach-Object { [pscustomobject]@{ name = $_.Id; displayName = $_.Name; connectorId = $_.Id; publisher = $_.Publisher; tier = $_.Tier; isDeprecated = $_.Deprecated; releaseTag = $_.Release } })
    $script:Inventory = @{ Apps = (New-SampleResult $g.Apps); Flows = (New-SampleResult $g.Flows); Agents = (New-SampleResult $g.Agents); Sites = (New-SampleResult $g.Sites); Connectors = (New-SampleResult $catalogRows) }
    # the makers, the guest, the service account and the two accounts that are gone
    foreach ($m in $g.Makers) { $script:OwnerNames[$m.Id.ToLower()] = $m.Name; $script:OwnerUpns[$m.Id.ToLower()] = $m.Upn }
    $script:OwnerNames[$sampleGuestMaker] = 'Alex Rivera (Fabrikam)'; $script:OwnerUpns[$sampleGuestMaker] = 'alex.rivera_fabrikam.example#EXT#@contoso.onmicrosoft.com'
    $script:OwnerNames[$sampleServiceMaker] = 'Svc Power Platform Pipeline'
    $disabledId = (Get-SamplePersonId 11).ToLower()
    $script:OwnerNames[$disabledId] = 'Daniel Brooks (disabled)'; $script:OwnerState[$disabledId] = 'Disabled'
    $script:OwnerNames[$sampleDeletedOwner] = '(deleted account a1111111)'; $script:OwnerState[$sampleDeletedOwner] = 'Deleted'
    $checked = @{}
    foreach ($id in @($script:OwnerNames.Keys)) { if ($id -ne $sampleServiceMaker -and $id -ne $sampleDeletedOwner) { $checked[$id.ToLower()] = $true } }
    $script:OwnerInfo = @{ Ran = $true; Checked = $checked; Apps = @{ $sampleServiceMaker = $true } }
    $script:AppReach = [pscustomobject]@{ Rows = @($g.Reach); Environments = @($S.Envs).Count; Failed = 0 }
    $script:OwnerCandidates = @(Get-OwnerCandidate -Apps $g.Apps -Flows $g.Flows -EnvMap $script:EnvMap)
    # the numbers that more than one page says, counted from the inventory
    $day = $script:SampleNow.Date
    $stale = { param($rows) @($rows | Where-Object { $d = [datetime]::ParseExact(([string]$_.properties.lastModifiedAt).Substring(0, 10), 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture); (($day - $d).TotalDays) -gt 365 }).Count }
    $envManaged = @{}; foreach ($e in @($S.Envs)) { $envManaged[$e.Id] = $e.IsManaged }
    $custom = @($g.Catalog | Where-Object { $_.Publisher -ne 'Microsoft' } | ForEach-Object { $_.Id }) + $sampleCustomConnector
    $withConnector = { param($rows, $ids) @($rows | Where-Object { $c = @($_.properties.powerPlatformConnectors | ForEach-Object { $_.connectorId }); @($c | Where-Object { $ids -contains $_ }).Count -gt 0 }).Count }
    $allAssets = @($g.Apps) + @($g.Flows)
    $S.EstateStat = [pscustomobject]@{
        StaleApps = (& $stale $g.Apps); StaleFlows = (& $stale $g.Flows); NoOwner = @($allAssets | Where-Object { -not $_.properties.ownerId }).Count
        CloudFlows = @($g.Flows | Where-Object { $_.type -eq 'microsoft.powerautomate/cloudflows' }).Count
        WideStale = @($g.Reach | Where-Object { ($_.SharedUsers + $_.SharedGroups) -ge 10 -and ((($day - [datetime]::ParseExact(([string]$_.LastModified).Substring(0, 10), 'yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)).TotalDays) -gt 365) }).Count
        NonMicrosoft = (& $withConnector $allAssets $custom); External = (& $withConnector $allAssets $sampleExternalConnector)
        ManagedApps = @($g.Apps | Where-Object { $envManaged[$_.properties.environmentId] }).Count
        Makers = @($allAssets + @($g.Agents) + @($g.Sites) | ForEach-Object { $_.properties.ownerId } | Where-Object { $_ } | Sort-Object -Unique).Count
    }
}
function ConvertTo-SampleGzip {
    param([string]$Text)
    $ms = New-Object System.IO.MemoryStream
    $gz = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionMode]::Compress)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes([string][char]0xFEFF + $Text)
    $gz.Write($bytes, 0, $bytes.Length); $gz.Dispose()
    return , $ms.ToArray()
}

# The rows of the Copilot Credit usage report: the credits of each published agent in the window, split by feature, channel and model, billed or not billed, plus what the report
# cannot tie to an agent. The credits of an agent are the ones the Usage page shows, so the two pages agree; an environment's entitlement use below is the sum of its report rows.
function Get-SampleCreditRow {
    param($S, [double]$Scale)
    $rows = New-Object System.Collections.ArrayList
    $envById = @{}; foreach ($e in @($S.Envs)) { $envById[$e.Id] = $e }
    $add = { param($env, $id, $name, $type, $product, $feature, $channel, $model, [double]$billed, [double]$free)
        [void]$rows.Add([ordered]@{ EnvironmentID = $(if ($env) { $env.Id } else { '' }); EnvironmentName = $(if ($env) { $env.Name } else { '' }); EnvironmentType = $(if ($env) { $env.Type } else { '' })
                ResourceID = $id; ResourceName = $name; ResourceType = $type; Product = $product; Feature = $feature; Channel = $channel; LLMModel = $model
                BilledCredits = [Math]::Round($billed, 1); NonBilledCredits = [Math]::Round($free, 1) })
    }
    $channelName = @{ 'Teams' = 'Teams'; 'Microsoft 365 Copilot' = 'Microsoft 365 Copilot'; 'Direct Line Channels' = 'Direct Line'; 'Demo website' = 'Demo website' }
    foreach ($a in @($S.Agents | Where-Object { $S.Credits.ContainsKey($_.Id.ToLower()) } | Sort-Object Id)) {
        $c = [double]$S.Credits[$a.Id.ToLower()] * $Scale
        $env = $envById[$a.EnvironmentId]
        $first = ([string]$a.Channels).Split(',')[0].Trim()
        $channel = if ($channelName.ContainsKey($first)) { $channelName[$first] } else { $first }
        $covered = ([string]$a.Channels) -match 'Microsoft 365 Copilot'
        $split = @(if ($a.Orchestration -eq 'Classic') { , @('Classic answers', 1.0, '') } else { , @('Generative answers', 0.62, $a.Model); , @('Agent actions', 0.28, $a.Model); , @('Classic answers', 0.10, '') })
        foreach ($f in $split) {
            $part = $c * $f[1]
            if ($covered) { & $add $env $a.Id $a.Agent 'Agent' 'Microsoft Copilot Studio' $f[0] $channel $f[2] 0 $part }
            else { & $add $env $a.Id $a.Agent 'Agent' 'Microsoft Copilot Studio' $f[0] $channel $f[2] ($part * 0.94) ($part * 0.06) }
        }
    }
    # what the report cannot tie to one agent (no resource ID), and the credits of exploration environments and of Microsoft 365 Copilot Chat
    $loose = @{ 'Contoso Production' = @(310, 40); 'Customer Care Prod' = @(95, 10); 'Field Operations Prod' = @(60, 8); 'Contoso Sandbox' = @(320, 0); 'Contoso Dev' = @(120, 0); 'Grid Analytics Dev' = @(800, 0); "Marcus Webb's Environment" = @(45, 0) }
    foreach ($e in @($S.Envs | Sort-Object Id)) {
        if (-not $loose.ContainsKey($e.Name)) { continue }
        $v = $loose[$e.Name]
        & $add $e '' '' '' 'Microsoft Copilot Studio' 'Unattributed' '' '' ($v[0] * $Scale) ($v[1] * $Scale)
    }
    $chat = @($S.Envs | Where-Object { $_.Name -eq 'Microsoft 365 Copilot Chat' })[0]
    if ($chat) { & $add $chat 'c9999999-9999-4999-8999-000000000001' 'Microsoft 365 Copilot Chat' 'Agent' 'Microsoft 365 Copilot Chat' 'Agent flow actions' 'Microsoft 365 Copilot' 'gpt-4o' 0 (4000 * $Scale) }
    return $rows
}

# The mock network for the Spend and capacity collection steps: what each service answers, in the shape the real service answers. Every figure is invented. The capacity is the one the
# estate says (the database is above its entitlement in the latest run), the credits come from the report rows, and the environments are the ones of this run.
function Set-SampleSpendRoute {
    param($S, [int]$Age, $CreditRows)
    $script:SampleRoutes.Clear()
    $pp = "https://$PowerPlatformApiHost"
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $envs = @($S.Envs)
    $dbTotal = 1024000
    $dbUsed = [Math]::Round($dbTotal * $S.Cap / 100)
    $summary = if ($S.Cap -gt 100) { @{ status = 'NotAvailable'; statusMessage = 'Database capacity is over its entitlement and no unused capacity of another type covers it.'; statusMessageCode = 'DbOverEntitlement' } } else { @{ status = 'Available'; statusMessage = 'Every capacity type is within its entitlement.'; statusMessageCode = 'WithinEntitlement' } }
    Set-SampleRoute 'licensing/tenantCapacity' @(@{ Body = @{
                tenantId = $sampleTenantGuid; licenseModelType = 'StorageDriven'; capacitySummary = $summary; temporaryLicenseInfo = @{ hasTemporaryLicense = $false }
                tenantCapacities = @(
                    @{ capacityType = 'Database'; capacityUnits = 'MB'; totalCapacity = $dbTotal; consumption = @{ actual = $dbUsed }; status = $(if ($S.Cap -gt 100) { 'NotAvailable' } else { 'Available' })
                        capacityEntitlements = @(@{ capacitySubType = 'DatabaseBase'; capacityType = 'Database'; totalCapacity = 40960 }, @{ capacitySubType = 'DatabaseIncremental'; capacityType = 'Database'; totalCapacity = 880640; maxNextLifecycleDate = '2027-03-01T00:00:00Z' }, @{ capacitySubType = 'DatabaseAddOn'; capacityType = 'Database'; totalCapacity = 102400; maxNextLifecycleDate = '2027-06-30T00:00:00Z' }) }
                    @{ capacityType = 'File'; capacityUnits = 'MB'; totalCapacity = 4096000; consumption = @{ actual = 2498560 }; status = 'Available' }
                    @{ capacityType = 'Log'; capacityUnits = 'MB'; totalCapacity = 102400; consumption = @{ actual = 38912 }; status = 'Available' }
                    @{ capacityType = 'TrialDatabase'; capacityUnits = 'MB'; totalCapacity = 0; consumption = @{ actual = 2048 }; status = 'Available' }
                )
            } })
    Set-SampleRoute 'licensing/storageWarning' @(@{ Body = @{ value = @() } })
    # the pay-as-you-go billing policies and the environments of each
    $byName = @{}; foreach ($e in $envs) { $byName[$e.Name] = $e }
    $linked = { param($names) @($names | Where-Object { $byName.ContainsKey($_) } | ForEach-Object { $byName[$_].Id }) }
    $p1 = 'b1111111-1111-4111-8111-000000000001'; $p2 = 'b1111111-1111-4111-8111-000000000002'
    Set-SampleRoute 'licensing/billingPolicies\?' @(@{ Body = @{ value = @(
                    @{ id = $p1; name = 'Contoso PAYG'; status = 'Enabled'; location = 'unitedstates'; lastModifiedOn = '2026-11-20T10:00:00Z'; billingInstrument = @{ subscriptionId = 'a2222222-2222-4222-8222-000000000009'; resourceGroup = 'rg-copilot-prod' } }
                    @{ id = $p2; name = 'Finance PAYG (retired)'; status = 'Disabled'; location = 'unitedstates'; lastModifiedOn = '2025-05-01T10:00:00Z'; billingInstrument = @{ subscriptionId = 'a2222222-2222-4222-8222-000000000008'; resourceGroup = 'rg-copilot-old' } }) } })
    $env1 = @(& $linked @('Contoso Production', 'Customer Care Prod', 'Contoso Sandbox') | ForEach-Object { @{ billingPolicyId = $p1; environmentId = $(if ($_ -eq $envs[0].Id) { $_.ToUpper() } else { $_ }) } })
    $env2 = @(& $linked @('Grid Analytics Dev') | ForEach-Object { @{ billingPolicyId = $p2; environmentId = $_ } })
    Set-SampleRoute "licensing/billingPolicies/$p1/environments" @(@{ Body = @{ value = $env1 } })
    Set-SampleRoute "licensing/billingPolicies/$p2/environments" @(@{ Body = @{ value = $env2 } })
    # the credits of each environment from the report rows, and what each environment is entitled to
    $used = @{}
    foreach ($r in $CreditRows) { $used[$r.EnvironmentID] = [double]$used[$r.EnvironmentID] + $r.BilledCredits + $r.NonBilledCredits }
    $clean = @{ 'Contoso Production' = 5368709120; 'Field Operations Prod' = 2147483648; 'Customer Care Prod' = 3221225472; 'Contoso Sandbox' = 1073741824; 'Center of Excellence' = 536870912 }
    $pool = @('Contoso Energy (default)', 'Contoso Dev', 'Grid Analytics Dev', "Marcus Webb's Environment", 'Procurement Trial', 'Safety Training Sandbox')
    $payg = @('Contoso Production', 'Customer Care Prod', 'Contoso Sandbox')
    foreach ($e in @($envs | Where-Object { $_.DataverseId })) {
        $u = [Math]::Round([double]$used[$e.Id], 0)
        $isPool = $pool -contains $e.Name
        $alloc = 0
        if (-not $isPool) {
            $alloc = switch ($e.Name) { 'Contoso Production' { [Math]::Floor($u * 0.82 / 100) * 100 } 'Customer Care Prod' { [Math]::Floor($u * 0.80 / 100) * 100 } 'Contoso Sandbox' { [Math]::Ceiling($u * 0.85 / 100) * 100 } default { [Math]::Max(500, [Math]::Ceiling($u * 1.5 / 100) * 100) } }
        }
        $status = if ($alloc -gt 0 -and $u -gt $alloc) { if ($e.Name -eq 'Contoso Sandbox') { 'CoveredOverage' } else { 'Overage' } } else { 'WithinCapacity' }
        $isPayg = $payg -contains $e.Name
        $cleanup = if ($clean.ContainsKey($e.Name)) { $clean[$e.Name] } else { 0 }
        $body = @(
            @{ entitlementId = 'MCSMessages'; environmentId = $e.Id; cleanupOpportunitySize = $cleanup; recommendationCount = $(if ($cleanup -gt 0) { 2 } else { 0 }); addons = @(@{ addonType = 'AI'; allocated = 500; addonUnit = 'Count' })
                entitlement = @{ unit = 'Count'; capacity = @{ allocated = @{ value = $alloc }; consumed = @{ value = $u; consumptionType = 'MonthToDate' }; availableQuantity = [Math]::Max(0, $alloc - $u); status = $status; enforcementRules = @(@{ ruleType = 'PayGo'; enabled = $isPayg }, @{ ruleType = 'TenantPool'; enabled = $isPool }) }; payGo = @{ consumed = @{ value = $(if ($isPayg) { [Math]::Round($u * 0.05) } else { 0 }) } } } }
            @{ entitlementId = 'AI'; environmentId = $e.Id; cleanupOpportunitySize = $cleanup; entitlement = @{ unit = 'Count'; capacity = @{ allocated = @{ value = 500 }; consumed = @{ value = (40 + 7 * [Math]::Min(30, $u % 40)) }; status = 'WithinCapacity' } } }
        )
        Set-SampleRoute "licensing/environments/$($e.Id)/entitlements" @(@{ Body = $body })
    }
    # credit consumption: the older insight is refused, so the script requests the usage report, which is ready at once
    $opUrl = "$pp/copilotstudio/licensing/reports/FeatureDetailsPerResource/operations/11111111-2222-3333-4444-555555555555?api-version=$ApiVersion"
    $name = 'FeatureDetailsPerResource_tenant_{0}_{1}_Summary.json.gz' -f $script:SampleNow.Date.AddDays(-29).ToString('yyyy-MM-dd', $inv), $script:SampleNow.Date.AddDays(-1).ToString('yyyy-MM-dd', $inv)
    $fileUrl = "$pp/copilotstudio/licensing/reports/FeatureDetailsPerResource/files/${name}?api-version=$ApiVersion"
    Set-SampleRoute 'licensing/entitlements/MCSMessages/resources' @(@{ Status = 403; Reason = 'Forbidden' })
    Set-SampleRoute 'copilotstudio/licensing/reports/FeatureDetailsPerResource\?' @(@{ Status = 202; Headers = @{ Location = $opUrl; 'Retry-After' = '5' } }) 'POST'
    Set-SampleRoute '/operations/' @(@{ Body = @{ status = 'Succeeded'; fileName = $name }; Headers = @{ Location = $fileUrl } })
    Set-SampleRoute '/files/' @(@{ Bytes = (ConvertTo-SampleGzip ($CreditRows | ConvertTo-Json -Depth 5 -Compress)) })
    # Microsoft Graph: the license SKUs, the subscriptions behind them, the spending policies and the credit balance (refused, as the finding says)
    $sku = { param($id, $part, $enabled, $assigned, $status, $plans) @{ skuId = $id; skuPartNumber = $part; capabilityStatus = $status; appliesTo = 'User'; prepaidUnits = @{ enabled = $enabled; suspended = 0; warning = $(if ($status -eq 'Warning') { $enabled } else { 0 }) }; consumedUnits = $assigned; servicePlans = @($plans | ForEach-Object { @{ servicePlanName = $_ } }) } }
    $skus = @(
        (& $sku 'f1111111-0000-4000-8000-000000000001' 'Microsoft_365_Copilot' 500 420 'Enabled' @('M365_COPILOT_APPS', 'M365_COPILOT_TEAMS', 'M365_COPILOT_BUSINESS_CHAT'))
        (& $sku 'f1111111-0000-4000-8000-000000000002' 'SPE_E5' 1200 1168 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000003' 'SPE_E3' 800 774 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000004' 'POWERAPPS_PER_USER' 200 90 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000005' 'POWERAPPS_DEV' 4000 316 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000006' 'FLOW_FREE' 10000 1340 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000007' 'POWER_BI_PRO' 50 12 'Warning' @())
        (& $sku 'f1111111-0000-4000-8000-000000000008' 'POWER_BI_STANDARD' 1000000 2210 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000009' 'POWERAUTOMATE_ATTENDED_RPA' 25 8 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000010' 'CCIBOTS_PRIVPREV_VIRAL' 10000 310 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000011' 'AAD_PREMIUM_P2' 1200 1121 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000012' 'DYN365_ENTERPRISE_CUSTOMER_SERVICE' 60 54 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000013' 'WINDOWS_STORE' 100 0 'Enabled' @())
        (& $sku 'f1111111-0000-4000-8000-000000000014' 'EXCHANGEENTERPRISE' 150 141 'Enabled' @())
    )
    Set-SampleRoute 'v1.0/subscribedSkus' @(@{ Body = @{ value = $skus } })
    $soon = $script:SampleNow.ToUniversalTime().AddDays(12).ToString('yyyy-MM-dd', $inv) + 'T00:00:00Z'
    Set-SampleRoute 'v1.0/directory/subscriptions' @(@{ Body = @{ value = @(
                    @{ id = 's1'; skuId = 'f1111111-0000-4000-8000-000000000001'; skuPartNumber = 'Microsoft_365_Copilot'; status = 'Enabled'; isTrial = $false; nextLifecycleDateTime = '2027-02-01T00:00:00Z'; totalLicenses = 500 }
                    @{ id = 's2'; skuId = 'f1111111-0000-4000-8000-000000000004'; skuPartNumber = 'POWERAPPS_PER_USER'; status = 'Enabled'; isTrial = $true; nextLifecycleDateTime = $soon; totalLicenses = 200 }
                    @{ id = 's3'; skuId = 'f1111111-0000-4000-8000-000000000007'; skuPartNumber = 'POWER_BI_PRO'; status = 'Warning'; isTrial = $false; nextLifecycleDateTime = '2026-12-30T00:00:00Z'; totalLicenses = 50 }
                    @{ id = 's4'; skuId = 'f1111111-0000-4000-8000-000000000002'; skuPartNumber = 'SPE_E5'; status = 'Enabled'; isTrial = $false; nextLifecycleDateTime = '2027-06-30T00:00:00Z'; totalLicenses = 1200 }
                    @{ id = 's5'; skuId = 'f1111111-0000-4000-8000-000000000003'; skuPartNumber = 'SPE_E3'; status = 'Enabled'; isTrial = $false; nextLifecycleDateTime = '2027-06-30T00:00:00Z'; totalLicenses = 800 }) } })
    $pol = { param($id, $name, $type, $billing, $monthly, $perUser, $modified)
        @{ id = $id; displayName = $name; status = 'enabled'; '@odata.type' = $type; billingMethods = $billing
            periodLimit = $(if ($monthly) { @{ '@odata.type' = '#microsoft.graph.copilotLimitedQuantity'; value = $monthly } } else { @{ '@odata.type' = '#microsoft.graph.copilotUnlimitedQuantity' } })
            perUserLimit = $(if ($perUser) { @{ '@odata.type' = '#microsoft.graph.copilotLimitedQuantity'; value = $perUser } } else { @{ '@odata.type' = '#microsoft.graph.copilotUnlimitedQuantity' } }); lastModifiedDateTime = $modified } }
    Set-SampleRoute 'beta/copilot/costManagement/spendingPolicies$' @(@{ Body = @{ value = @(
                    (& $pol 'p1' 'Copilot Pilot' '#microsoft.graph.selectedGroupsSpendingPolicy' 'prepaidCredits' 50000 500 '2026-11-02T08:00:00Z')
                    (& $pol 'p2' 'Finance agents' '#microsoft.graph.selectedGroupsSpendingPolicy' 'prepaidCredits' 20000 $null '2026-10-02T08:00:00Z')
                    (& $pol 'p3' 'Operations pay-as-you-go' '#microsoft.graph.allUsersSpendingPolicy' 'payAsYouGo' $null $null '2026-09-14T08:00:00Z')) } })
    Set-SampleRoute 'spendingPolicies/p1/serviceSettings' @(@{ Body = @{ value = @(@{ serviceId = 'cowork'; state = 'enabled' }, @{ serviceId = 'copilotStudio'; state = 'enabled' }) } })
    Set-SampleRoute 'spendingPolicies/p2/serviceSettings' @(@{ Body = @{ value = @(@{ serviceId = 'copilotStudio'; state = 'enabled' }, @{ serviceId = 'cowork'; state = 'disabled' }) } })
    Set-SampleRoute 'spendingPolicies/p3/serviceSettings' @(@{ Body = @{ value = @(@{ serviceId = 'copilotStudio'; state = 'enabled' }, @{ serviceId = 'cowork'; state = 'disabled' }) } })
    Set-SampleRoute 'spendingPolicies/p1/microsoft\.graph\.selectedGroupsSpendingPolicy/assignedGroups' @(@{ Body = @{ value = @(@{ id = 'a3333333-3333-4333-8333-000000000001'; displayName = 'Copilot Pilot' }) } })
    Set-SampleRoute 'spendingPolicies/p2/microsoft\.graph\.selectedGroupsSpendingPolicy/assignedGroups' @(@{ Body = @{ value = @(@{ id = 'a3333333-3333-4333-8333-000000000002'; displayName = 'Finance Copilot users' }) } })
    Set-SampleRoute 'spendingPolicies/p1/emailThresholdSettings' @(@{ Body = @{ isEnabled = $true; thresholds = @(@{ percentage = 80 }) } })
    Set-SampleRoute 'spendingPolicies/p2/emailThresholdSettings' @(@{ Body = @{ isEnabled = $true; thresholds = @(@{ percentage = 80 }) } })
    Set-SampleRoute 'spendingPolicies/p3/emailThresholdSettings' @(@{ Status = 404; Reason = 'Not Found'; ErrorDetails = '{"error":{"code":"itemNotFound","message":"No alert is configured."}}' })
    Set-SampleRoute 'getTenantCreditBalance' @(@{ Status = 403; Reason = 'Forbidden'; ErrorDetails = '{"error":{"code":"Authorization_RequestDenied","message":"Insufficient privileges to complete the operation."}}' })
}

# The Spend and capacity page adds up what the collection steps of the script download, so the sample runs those steps (Test-Capacity, Test-CreditControls, the Copilot Credit usage report,
# Test-CopilotLicense and Test-CopilotSpendingPolicy) against the mock network above. The findings, limitations and API log lines those steps add are dropped again: the findings of the
# sample come from Get-SampleStory, so a number is said once and the log keeps its own list of calls.
function Set-SampleSpendState {
    param($Estate, [int]$Age)
    $S = $Estate
    Initialize-SpendState
    $nF = $script:Findings.Count; $nL = $script:Limitations.Count; $nA = $script:ApiLog.Count; $nC = $script:CoverageRecords.Count
    $rows = Get-SampleCreditRow $S (0.70 + 0.15 * (2 - [Math]::Min($Age, 2)))
    Set-SampleSpendRoute $S $Age $rows
    $script:RunCreditReport = $true
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $null = Test-Capacity 6>$null
    $null = Test-CreditControls -EnvMap $script:EnvMap 6>$null
    $from = $script:SampleNow.Date.AddDays(-30).ToString('yyyy-MM-dd', $inv); $to = $script:SampleNow.Date.ToString('yyyy-MM-dd', $inv)
    $c = Invoke-Api -Name 'Licensing: Copilot credit consumption by resource (MCSMessages)' -Uri "https://$PowerPlatformApiHost/licensing/entitlements/MCSMessages/resources?fromDate=$from&toDate=$to&pageSize=1000&api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged -UseContinuationToken
    $rep = $null
    if (-not $c.Ok -and ($c.Status -eq 401 -or $c.Status -eq 403 -or $c.Status -eq 404)) { $rep = Get-CopilotCreditReport -Days 30 6>$null; if ($rep.Ok) { $from = $rep.From; $to = $rep.To } }
    Save-CreditSource -Insight $c -Report $rep -Item @() -From $from -To $to
    $S.SpendStat = [pscustomobject]@{ Ok = [bool]($rep -and $rep.Ok); From = $(if ($rep) { $rep.From } else { '' }); To = $(if ($rep) { $rep.To } else { '' }) }
    $null = Test-CopilotLicense 6>$null
    $null = Test-CopilotSpendingPolicy 6>$null
    # what the real steps said about the made-up answers, kept for Add-SampleFindings, which uses it in place of the invented text of the same finding
    $said = @{}
    for ($i = $nF; $i -lt $script:Findings.Count; $i++) { $f = $script:Findings[$i]; $said["$($f.Id)|$($f.Title)"] = $f }
    $S.SpendFindings = $said
    while ($script:Findings.Count -gt $nF) { $script:Findings.RemoveAt($script:Findings.Count - 1) }
    while ($script:Limitations.Count -gt $nL) { $script:Limitations.RemoveAt($script:Limitations.Count - 1) }
    while ($script:ApiLog.Count -gt $nA) { $script:ApiLog.RemoveAt($script:ApiLog.Count - 1) }
    while ($script:CoverageRecords.Count -gt $nC) { $script:CoverageRecords.RemoveAt($script:CoverageRecords.Count - 1) }
    $script:SampleRoutes.Clear()
}

# ---- People and access
# The page reads what the checks hand over while they run: the holders of Entra admin roles (2.1 and 2.2), the holders of administrator, build and transcript roles in each environment (6.1,
# 3.3 and 6.5) and the teams that hold a role (the shared team read of the Dataverse checks). The sample hands over the same rows. The application users (5.4) were refused in this tenant, so
# that source is Not read, as the finding says. Everything below is invented: the names are common names, the domains are the reserved .example.
function New-SampleAssignment {
    param([string]$Name, [string]$Upn, [string]$Id, [string]$Type = 'user')
    $odata = switch ($Type) { 'group' { '#microsoft.graph.group' } 'app' { '#microsoft.graph.servicePrincipal' } default { '#microsoft.graph.user' } }
    [pscustomobject]@{ principal = [pscustomobject]@{ '@odata.type' = $odata; id = $Id; displayName = $Name; userPrincipalName = $Upn } }
}
function New-SampleTeam {
    param([string]$Id, [string]$Name, [int]$Type, [string]$GroupId, [string[]]$Role, [int]$Members, [bool]$IsDefault = $false)
    [pscustomobject]@{
        Id = $Id; Name = $Name; Type = $Type; TypeLabel = 'x'; MembershipType = 1; Includes = 'Members'; IsDefault = $IsDefault; GroupId = $GroupId; BusinessUnitId = ''; BusinessUnit = 'Contoso Energy'
        AdministratorId = ''; Administrator = ''; AdministratorDisabled = $null; Roles = @($Role | Where-Object { $_ }); MemberCount = $Members; MemberCountCapped = $false
    }
}
# The platform team: the five named people who administer, then made-up colleagues. Name|account.
function Get-SamplePlatformTeam {
    $people = @(Get-SamplePeople)
    $list = New-Object System.Collections.ArrayList
    foreach ($n in 1, 2, 3, 5, 4) { $p = $people[$n - 1]; [void]$list.Add([pscustomobject]@{ Name = $p.Name; Upn = $p.Upn; Id = $p.Id }) }
    $extra = 'Dana Ruiz', 'Lee Chen', 'Noor Haddad', 'Ivan Petrov', 'Sara Lindgren', 'Victor Alves', 'Mei Takahashi', 'Rahul Menon', 'Tessa Brandt'
    for ($i = 0; $i -lt $extra.Count; $i++) { [void]$list.Add([pscustomobject]@{ Name = $extra[$i]; Upn = (($extra[$i] -replace '\s', '.').ToLower() + '@contoso.example'); Id = ('b4444444-4444-4444-8444-{0:D12}' -f ($i + 1)) }) }
    return @($list)
}
function Set-SamplePeopleState {
    param($Estate, [int]$Age)
    $S = $Estate
    $team = @(Get-SamplePlatformTeam)
    $makers = @(Get-SampleMaker)
    $people = @(Get-SamplePeople)
    # ---- Entra admin roles: standing assignments (they come with their principal) and PIM eligible accounts (they come without a name)
    $gaName = @(@('Jane Doe', 'jane.doe@contoso.example', $people[0].Id), @('Marcus Webb', 'marcus.webb@contoso.example', $people[1].Id), @('Priya Nair', 'priya.nair@contoso.example', $people[2].Id), @('Elena Petrova', 'elena.petrova@contoso.example', $people[4].Id),
        @('Break-glass account 1', 'breakglass1@contoso.example', 'a7777777-7777-4777-8777-000000000001'), @('Break-glass account 2', 'breakglass2@contoso.example', 'a7777777-7777-4777-8777-000000000002'),
        @('Rahul Mehta (guest)', 'rahul.mehta_fabrikam.example#EXT#@contoso.onmicrosoft.com', 'a7777777-7777-4777-8777-000000000003'), @('Ana Costa (consultant)', 'ana.costa_fabrikam.example#EXT#@contoso.onmicrosoft.com', 'a7777777-7777-4777-8777-000000000004'),
        @('Noah Kim (consultant)', 'noah.kim_fabrikam.example#EXT#@contoso.onmicrosoft.com', 'a7777777-7777-4777-8777-000000000005'))
    $ga = @($gaName | Select-Object -First (7 + $Age) | ForEach-Object { New-SampleAssignment $_[0] $_[1] $_[2] })
    $pp = @((New-SampleAssignment 'Priya Nair' 'priya.nair@contoso.example' $people[2].Id), (New-SampleAssignment 'Marcus Webb' 'marcus.webb@contoso.example' $people[1].Id), (New-SampleAssignment 'Jane Doe' 'jane.doe@contoso.example' $people[0].Id), (New-SampleAssignment 'Contoso Provisioning Service' '' 'a8888888-8888-4888-8888-000000000001' 'app'))
    $d365 = @((New-SampleAssignment 'Tom Okafor' 'tom.okafor@contoso.example' $people[3].Id))
    $unnamed = @('a5555555-5555-4555-8555-000000000001', 'a5555555-5555-4555-8555-000000000002')
    Add-EntraAccess -Role 'Global Administrator' -Active $ga -Eligible @([pscustomobject]@{ principalId = $people[2].Id }, [pscustomobject]@{ principalId = $unnamed[0] })
    Add-EntraAccess -Role 'Power Platform Administrator' -Active $pp -Eligible @([pscustomobject]@{ principalId = $unnamed[0] }, [pscustomobject]@{ principalId = $unnamed[1] })
    Add-EntraAccess -Role 'Dynamics 365 Administrator' -Active $d365 -Eligible @([pscustomobject]@{ principalId = $people[1].Id })

    # ---- the roles in each environment
    $dvEnvs = @($S.Envs | Where-Object { $_.DataverseId })
    $makerPool = @(@(6, 7, 8, 9, 10 | ForEach-Object { $people[$_ - 1] } | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Upn = $_.Upn; Id = $_.Id } }) + @($makers[10..18] | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Upn = $_.Upn; Id = $_.Id } }))
    $viewerPool = @(@($team[3], $team[0], $team[2], $team[1]) + @(10, 8 | ForEach-Object { $p = $people[$_ - 1]; [pscustomobject]@{ Name = $p.Name; Upn = $p.Upn; Id = $p.Id } }) + @($makers[20..27] | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Upn = $_.Upn; Id = $_.Id } }))
    $newTeam = { param($n, $t, $g, $r, $m, $d) $script:SampleTeamNumber++; New-SampleTeam ('t0000000-0000-4000-8000-{0:D12}' -f $script:SampleTeamNumber) $n $t $g $r $m $d }
    $script:SampleTeamNumber = 0
    $e = 0
    foreach ($env in $dvEnvs) {
        $e++
        $key = $env.Id.ToLower()
        $admins = [int]$S.Facts[$key].SysAdmins
        $teams = New-Object System.Collections.ArrayList
        # the default team of the environment (the default environment's one holds a build role, which finding 6.2 names)
        $defRoles = @(); if ($env.Type -eq 'Default') { $defRoles = @('Environment Maker') }
        $defMembers = if ($env.Type -eq 'Default') { 143 } else { 8 + ($e * 5) % 40 }
        [void]$teams.Add((& $newTeam $env.Name 0 '' $defRoles $defMembers $true))
        $viaTeam = 0
        if ($env.Name -eq 'Contoso Production') {
            $viaTeam = $admins - 5
            [void]$teams.Add((& $newTeam 'Platform admins' 0 '' @('System Administrator') $viaTeam $false))
            [void]$teams.Add((& $newTeam 'Copilot Studio Makers' 2 'c3333333-3333-4333-8333-000000000011' @('Environment Maker', 'Bot Author') 62 $false))
            [void]$teams.Add((& $newTeam 'Transcript readers' 3 'c3333333-3333-4333-8333-000000000012' @('Bot Transcript Viewer') 6 $false))
        }
        elseif ($env.Name -eq 'Field Operations Prod') { [void]$teams.Add((& $newTeam 'Agent Builders' 2 'c3333333-3333-4333-8333-000000000013' @('Bot Contributor') 9 $false)) }
        elseif ($env.Name -eq 'Customer Care Prod') {
            [void]$teams.Add((& $newTeam 'Care Contractors' 2 'c3333333-3333-4333-8333-000000000014' @('Environment Maker', 'Bot Contributor') 24 $false))
            [void]$teams.Add((& $newTeam 'CX Quality Reviewers' 2 'c3333333-3333-4333-8333-000000000015' @('Bot Transcript Viewer') 8 $false))
        }
        if ($env.SecurityGroupId -and $env.Name -in 'Contoso Production', 'Field Operations Prod', 'Customer Care Prod', 'Finance Prod', 'Center of Excellence') {
            $sgMembers = if ($env.Name -eq 'Contoso Production') { 340 } else { 120 + ($e * 17) % 90 }
            [void]$teams.Add((& $newTeam 'Contoso Power Platform Users' 2 $env.SecurityGroupId @() $sgMembers $false))
        }
        # System Administrators: direct holders first, then the people who hold the role through a team
        $direct = $admins - $viaTeam
        for ($j = 0; $j -lt $direct; $j++) {
            $p = $team[($e + $j) % $team.Count]
            if ($env.Name -eq 'Contoso Production') { $p = $team[$j] }
            Add-AccessRow '6.1' $env $p.Name $p.Upn 'User' 'System Administrator' 'Direct' '' $p.Id
        }
        for ($j = 0; $j -lt $viaTeam; $j++) { $p = $team[5 + $j]; Add-AccessRow '6.1' $env $p.Name $p.Upn 'User' 'System Administrator' 'Via team' 'Platform admins' $p.Id }
        # maker and customizer roles
        $count = 3 + ($e % 3)
        for ($j = 0; $j -lt $count; $j++) { $p = $makerPool[($e * 3 + $j) % $makerPool.Count]; Add-AccessRow '3.3' $env $p.Name $p.Upn 'User' 'Environment Maker' 'Direct' '' $p.Id }
        for ($j = 0; $j -lt (1 + $e % 2); $j++) { $p = $makerPool[($e * 5 + $j + 2) % $makerPool.Count]; Add-AccessRow '3.3' $env $p.Name $p.Upn 'User' 'System Customizer' 'Direct' '' $p.Id }
        if ($env.Name -eq 'Grid Analytics Dev') { Add-AccessRow '3.3' $env 'Alex Rivera (Fabrikam)' 'alex.rivera_fabrikam.example#EXT#@contoso.onmicrosoft.com' 'User' 'Environment Maker' 'Direct' '' $sampleGuestMaker }
        # who can read conversation transcripts
        $viewers = switch ($env.Name) { 'Contoso Production' { 0..7 } 'Customer Care Prod' { 8..13 } 'Center of Excellence' { 0, 1 } 'Field Operations Prod' { 2, 3, 9 } 'Finance Prod' { 1, 4 } default { @() } }
        foreach ($j in $viewers) { $p = $viewerPool[$j]; Add-AccessRow '6.5' $env $p.Name $p.Upn 'User' 'Bot Transcript Viewer' 'Direct' '' $p.Id }
        $script:DvTeams[$key] = [pscustomobject]@{ EnvId = $env.Id; Read = $true; PrivRead = $true; HasMembershipType = $true; Teams = @($teams); TeamsCapped = $false; AccessTeams = 0; AccessTeamsCapped = $false; CountsRead = $true; GuestState = 'Read'; GuestTeams = @{}; GuestsCapped = $false; Problems = @() }
    }
    Add-AccessSource '6.1' -Read $dvEnvs.Count -Total $dvEnvs.Count
    Add-AccessSource '3.3' -Read $dvEnvs.Count -Total $dvEnvs.Count
    Add-AccessSource '5.4' -Read 0 -Total $dvEnvs.Count
    Add-AccessSource '6.5' -Read $dvEnvs.Count -Total $dvEnvs.Count
    # ---- the numbers that findings 3.3, 6.2, 6.5 and 9.8 say too, counted from the rows
    $rows = @($script:AccessRows)
    $prod = @($rows | Where-Object { $_.EnvType -eq 'Production' -and $_.Role -in 'Environment Maker', 'System Customizer' } | ForEach-Object { $_.PrincipalId } | Sort-Object -Unique)
    $allTeams = @($script:DvTeams.Values | ForEach-Object { $_.Teams })
    $priv = @($allTeams | Where-Object { @($_.Roles | Where-Object { (Get-TeamRoleKind $_) }).Count -gt 0 })
    $S.PeopleStat = [pscustomobject]@{
        Makers = $prod.Count; Teams = $allTeams.Count; LargestTeam = [int](($allTeams | Measure-Object MemberCount -Maximum).Maximum); PrivilegedTeams = $priv.Count; DefaultPrivileged = @($priv | Where-Object IsDefault).Count
        BotTeams = @($allTeams | Where-Object { @($_.Roles | Where-Object { $_ -eq 'Bot Contributor' -or $_ -like 'Bot Author*' }).Count -gt 0 }).Count
        TranscriptUsers = @($rows | Where-Object { $_.Role -eq 'Bot Transcript Viewer' } | ForEach-Object { $_.PrincipalId } | Sort-Object -Unique).Count
        TranscriptTeams = @($allTeams | Where-Object { $_.Roles -contains 'Bot Transcript Viewer' }).Count
    }
}

# ------------------------------------------------------------------ what the checks say
# Id|Check|Title|Status|Severity|Value|Detail|Evidence|AlsoCovers|Confidence|Source
# Check is the Check column of docs\check-reference.csv (or its beginning, for a title that has a placeholder in it). Title is the title the script gives the finding, when it
# differs. Status: P Pass, F Fail, W Warning, I Info, N Not verified (Value is then the HTTP status and Detail the service's message). {name} is filled from the estate by
# Get-SampleToken. Severity is left empty to take the one in docs\checks.md (or the checklist). The Do text of a gap comes from docs\checks.md.
# A check of docs\check-reference.csv that is not in this list becomes Pass (or Info, when docs\checks.md rates it Informational).
function Get-SampleStory {
    $rows = @'
1.3|Maker welcome content on managed environments||I||Welcome content is not set in {mng.nogroup} of {mng.nogroup} assessed managed environments (outside environment groups)||||||Recommended: add maker welcome content that explains what the environment is for, which data is allowed and who to ask for help (PPAC > Environments > Edit Managed Environments > Maker welcome content).
1.3|Environment group rule: MakerOnboarding||I||No rule set of this type||||||
1.6|Asset inventory totals||I||{apps} apps, {flows} flows, {agents} agents, {sites} Power Pages sites||||||
1.7|Agent registry from inventory||I||{agents} agents; created in: Copilot Studio={agents}; harness: {harness}||agents|||
1.7|Microsoft 365 agent catalog||N||403|Authorization_RequestDenied: Insufficient privileges to complete the operation. The agent catalog needs a Microsoft Agent 365 license and the CopilotPackages.Read.All permission.|||||graph.microsoft.com v1.0/copilot/admin/catalog/packages
1.7|Microsoft 365 agent packages with pending requests||N||403|Authorization_RequestDenied: Insufficient privileges to complete the operation.|||||graph.microsoft.com v1.0/copilot/admin/catalog/packages
2.1|`<Role>`: active members|Global Administrator: active members|F|Critical|{ga} active user assignment(s) (threshold 5); eligible (PIM) assignments: 2||gadmins|||graph.microsoft.com (Microsoft Graph)
2.1|`<Role>`: active members|Power Platform Administrator: active members|P|Critical|3 active user assignment(s) (threshold 5); eligible (PIM) assignments: 2||ppadmins|||graph.microsoft.com (Microsoft Graph)
2.1|`<Role>`: active members|Dynamics 365 Administrator: active members|P|Critical|1 active user assignment(s) (threshold 5); eligible (PIM) assignments: 1||d365admins|||graph.microsoft.com (Microsoft Graph)
2.2|`<Role>`: PIM just-in-time usage|Global Administrator: PIM just-in-time usage|P|Critical|Active={ga}; eligible=2||||||graph.microsoft.com (Microsoft Graph)
2.2|`<Role>`: PIM just-in-time usage|Power Platform Administrator: PIM just-in-time usage|P|Critical|Active=3; eligible=2||||||graph.microsoft.com (Microsoft Graph)
2.2|`<Role>`: PIM just-in-time usage|Dynamics 365 Administrator: PIM just-in-time usage|P|Critical|Active=1; eligible=1||||||graph.microsoft.com (Microsoft Graph)
2.3|Tenant settings snapshot||I||{settings} settings captured|Full list of tenant settings returned by the service. Compare to your documented baseline.|settings|||api.bap.microsoft.com listtenantsettings
2.3|Microsoft 365 Copilot image generation (Designer)||I||Not configured: users keep access to Designer image generation||||||graph.microsoft.com beta/copilot/admin/policySettings|Recommended: decide whether users may generate images with Designer in Copilot. To block it, turn on the "Control access to Designer Image Generation" Cloud Policy in the Microsoft 365 Apps admin center.
2.3|Microsoft 365 Copilot access to the open file (users without a Copilot license)||I||Not blocked: Copilot can use the file a user has open||||||graph.microsoft.com beta/copilot/admin/policySettings
2.3|Microsoft 365 Copilot Chat pinned in Microsoft 365 apps||I||Pinned for all users||||||graph.microsoft.com beta/copilot/admin/policySettings
2.3|Admin Copilot in the Microsoft 365 admin center||I||Allowed for tenant admins||||||graph.microsoft.com beta/copilot/admin/policySettings
2.3|Microsoft 365 Copilot limited mode in Teams meetings||N||403|Authorization_RequestDenied: Insufficient privileges to complete the operation.|||||graph.microsoft.com v1.0/copilot/admin/settings/limitedMode
2.3|Microsoft Copilot enhanced personalization (memory)||N||403|Authorization_RequestDenied: Insufficient privileges to complete the operation.|||||graph.microsoft.com beta/copilot/settings/people/enhancedpersonalization
2.4|Environment creation limited to admins||F|High|Any user can create production and sandbox environments|||||api.bap.microsoft.com listtenantsettings
2.4|Trial environment creation limited to admins||P||Restricted to admins|||||api.bap.microsoft.com listtenantsettings
2.4|Developer environment creation limited to admins||P||Restricted to admins|||||api.bap.microsoft.com listtenantsettings
2.4|Environments created by non-admins in the last 90 days||P||No environment (other than the default) was created by a non-admin user in the last 90 days|||||api.powerplatform.com environmentmanagement
2.5|Tenant isolation enabled||F|High|Tenant isolation is off: connectors can reach other tenants|||||api.bap.microsoft.com tenant isolation
2.5|Cross-tenant connections observed||W||2 cross-tenant connections in the latest report (3 outbound, 1 inbound)|||crosstenant|||api.bap.microsoft.com tenant isolation
2.6|Advisor recommendation: `<scenario>`|Advisor recommendation: Unused apps in managed environments|W||{unusedapps} resource(s); last refreshed {advisor.day} 04:12 UTC||||||api.advisor.powerplatform.com recommendations
2.6|Advisor recommendation: `<scenario>`|Advisor recommendation: Power Pages sites with no traffic|W||1 resource(s); last refreshed {advisor.day} 04:12 UTC||||||api.advisor.powerplatform.com recommendations
3.1|Default environment hardening||W|Critical|{default.assets} assets live in the default environment (threshold 25)|The default environment is shared by every licensed user, so what lives there is visible to all makers.|defaultassets|||api.powerplatform.com resourcequery
3.1|Default environment renamed to state its purpose||W||Still named Contoso Energy (default)|||||api.powerplatform.com environmentmanagement
3.2|Environment inventory||I||{envs} environments: {envs.prod} production, {envs.sandbox} sandbox, {envs.dev} developer, {envs.trial} trial, 1 default{envs.teams.text}|||envs|||api.powerplatform.com environmentmanagement
3.3|Makers and customizers holding build roles in production||W||{makers} people hold Environment Maker or System Customizer in {envs.prod} production environments|||||Dataverse (per environment) systemusers
3.4|Managed Environments coverage||I|Low|{envs.managed} of {envs.eligible} managed ({envs.pct}%){envs.teams.note}|How far to roll Managed Environments out is each customer's decision.|unmanaged|||api.powerplatform.com environmentmanagement|Recommended: consider Managed Environments for production, default and other environments that hold business-critical assets. How far to roll it out is each customer's decision (PPAC > Security > Overview > Turn on environment management).
3.5|Unmanaged developer environments (deprecation)||F|Critical|{devenvs} unmanaged developer environment(s); Microsoft documents a 15 Dec 2026 deadline ({devdeadline})||devenvs|||api.powerplatform.com environmentmanagement
3.6|Default environment routing enabled||I||Routing is off: makers build in the default environment|||||api.bap.microsoft.com listtenantsettings|Recommended: enable environment routing so new makers build in a personal developer environment rather than the shared default environment. It is a premium governance feature that needs Managed Environments, so each customer decides.
3.7|Environment groups||I||2 environment groups; {envs.grouped} of {envs} environments are in a group|||envgroups|||api.powerplatform.com governance
3.7|Environment group rule sets configured||I||6 rule sets: AdminDigest, CopilotAuth, FlowAutomationRestrictions, Lifecycle, Sharing, SolutionChecker|rulesets||||api.powerplatform.com governance
3.8|Dataverse environments restricted to a security group||F||{nosg} of {envs.dv} Dataverse environments have no security group (including a sandbox)|||nosg|||api.powerplatform.com environmentmanagement
3.9|Environment lifecycle (empty, trial, unhealthy)||W||1 environment with no assets older than 90 days; 1 trial environment||||||api.powerplatform.com environmentmanagement
3.9|Teams environments and environments in admin mode||I||{teams.hub}|||||api.powerplatform.com environmentmanagement
3.9|Assets in trial environments||P||The trial environment holds no apps, flows, agents or sites||||||api.powerplatform.com resourcequery
4.1|Data policy inventory||I||{dp} data policies and {acp} advanced connector policies|||policies|||api.bap.microsoft.com policies
4.1|Tenant-level data policy exists||P||Tenant baseline applies to every environment except 2|||||api.bap.microsoft.com policies
4.2|Consumer / external-service connectors in the Business group||P||No consumer or external-service connector is in the Business group of Tenant baseline|||||api.bap.microsoft.com policies
4.3|Default group for new connectors: `<policy>`|Default group for new connectors: Tenant baseline|W||Default group = General|||||api.bap.microsoft.com policies
4.4|Data policy applies to the default environment||P||Default environment lockdown and Tenant baseline apply|||||api.bap.microsoft.com policies
4.4|Environments with no effective data policy||W||{nopolicy} developer or trial environments are covered by no data policy|||nopolicy|||api.bap.microsoft.com policies
4.5|Restrictive policy (blocked default or many blocked connectors) on default environment||P||Default environment lockdown blocks new connectors by default|||||api.bap.microsoft.com policies
4.6|HTTP connector blocked or endpoint-filtered||W||HTTP is not blocked and has no endpoint filtering rules in Tenant baseline|||||api.bap.microsoft.com policies
4.6|Apps/flows using non-Microsoft or custom connectors||I||{nonms} apps and flows use non-Microsoft or custom connectors||||||api.powerplatform.com resourcequery
4.7|Unauthenticated agent chat connector blocked by a tenant-scoped policy||F||Not blocked by Tenant baseline|||||api.bap.microsoft.com policies
4.8|Copilot Studio channel, skill, trigger and telemetry connector classification||I||11 Copilot Studio connectors classified in Tenant baseline: 2 Business, 5 Non-business, 4 Blocked|||||api.bap.microsoft.com policies
4.12|Desktop flow data policy management enabled||F||Desktop flow data policy management is off|||||api.bap.microsoft.com listtenantsettings
5.1|Conditional Access requires MFA for all apps or targets Power Platform||F|Critical|No enabled policy requires MFA for all users on all apps or on Power Platform apps (2 enabled policies target some users)|||capolicies|||graph.microsoft.com (Microsoft Graph)
5.1|Conditional Access blocks legacy authentication||P||1 enabled policy blocks legacy authentication clients for all users|||||graph.microsoft.com (Microsoft Graph)
5.3|Environment group rule: CopilotAuth||P||Rule set configured|||||api.powerplatform.com governance
5.4|Application users holding System Administrator||N||403|Dataverse: the caller has no security role in 9 of 13 environments (on systemusers).|||||Dataverse (per environment) systemusers
5.4|Application users and the roles they hold||N||403|Dataverse: the caller has no security role in 9 of 13 environments (on systemusers).|||||Dataverse (per environment) systemusers
5.7|Guests cannot create Power Apps||P||Guests cannot create apps|||||api.bap.microsoft.com listtenantsettings
5.7|Guest access to Dataverse restricted per environment||W||Guest access is allowed in {guestenvs} of {envs.dv} Dataverse environments, including production|||guests|||Dataverse (per environment) organizations
5.7|Guest users present in Dataverse environments||P||No enabled guest user holds a role in a production, default or sandbox environment|||||Dataverse (per environment) systemusers
5.8|Orphaned `<apps, flows, agents or assets>` (owner deleted or disabled)|Orphaned assets (owner deleted or disabled)|F||{orph.total} of {assets} assets have a deleted or disabled owner; 12 assets report no owner||orphans|17.1||api.powerplatform.com resourcequery
7.4|Orphaned `<apps, flows, agents or assets>` (owner deleted or disabled)|Orphaned apps (owner deleted or disabled)|F||{orph.apps} of {apps} apps have a deleted or disabled owner; 12 assets report no owner||orphans.apps|||api.powerplatform.com resourcequery
8.1|Orphaned `<apps, flows, agents or assets>` (owner deleted or disabled)|Orphaned flows (owner deleted or disabled)|F||{orph.flows} of {flows} flows have a deleted or disabled owner; 12 assets report no owner||orphans.flows|||api.powerplatform.com resourcequery
9.9|Orphaned `<apps, flows, agents or assets>` (owner deleted or disabled)|Orphaned agents (owner deleted or disabled)|F||{orph.agents} of {agents} agents have a deleted or disabled owner; 12 assets report no owner||orphans.agents|||api.powerplatform.com resourcequery
5.10|Environment variables that may hold secrets as plain text (heuristic)||I||2 environment variables have a name that suggests a secret (heuristic)||||Heuristic|Dataverse (per environment) environmentvariabledefinitions|Recommended: check these variables and move any real secret to a Secret type variable backed by Azure Key Vault, then rotate the value that was stored as plain text.
6.1|Interactive System Administrators per environment||W||Most System Administrators: {sysadmin.max} in Contoso Production; {sysadmin.over5} environments above 5|||sysadmins|||Dataverse (per environment) systemusers
6.2|Dataverse team counts by environment||I||{teams.total} teams in {envs.dv} environments|||||Dataverse (per environment) teams
6.2|Dataverse team membership counts by team||I||The largest team has {teams.largest} members|||||Dataverse (per environment) teams|Recommended: review teams with no members or a disabled administrator, and remove the ones that are no longer used.
6.2|Teams that hold administrator or build roles||W||{teams.priv} teams hold an administrator or build role ({teams.default} is a default team)||6.1||||Dataverse (per environment) teams
6.2|Business unit structure||I||13 environments; every environment has one business unit except Contoso Production (6)|||||Dataverse (per environment) businessunits
6.3|Column security profiles and secured columns||N||403|Dataverse: the caller has no security role in 9 of 13 environments (on fieldsecurityprofiles).|||||Dataverse (per environment) fieldsecurityprofiles
6.4|Dataverse auditing enabled||F||Auditing is off in {dvauditoff} of {envs.dv} Dataverse environments|||dvaudit|||Dataverse (per environment) organizations
6.4|Dataverse audit retention and access logging||I||Retention: forever in 5 environments, 365 days in 4; read logging is off in 13|||16.3|||Dataverse (per environment) organizations|Recommended: in production environments, check that the audit retention period matches your policy and consider turning on user access logging, so sign-ins and changes to sensitive data can be traced.
6.5|Conversation transcript retention||I||Transcripts older than 365 days exist in 3 environments; a deletion job runs in 4|||16.3|||Dataverse (per environment) conversationtranscripts
6.5|Who can read conversation transcripts (Bot Transcript Viewer role)||I||{transcript.users} users and {transcript.teams} teams hold Bot Transcript Viewer||||9.8||Dataverse (per environment) systemusers|Recommended: keep this role to the people who review conversations, assign it through a group team, and review the membership regularly. Transcripts can hold personal data and anything users typed.
6.6|IP firewall on managed production environments||I||Off in all {sec.n} managed production environments (optional)|||sec.firewall|||Dataverse (per environment) organizations|Recommended: consider the IP firewall for managed production environments that hold sensitive data. Try it in a test environment, run audit-only in production for at least a week, then enforce it (PPAC > Security > Identity and access > IP firewall).
6.6|IP address-based cookie binding on managed production environments||P||On in all {sec.n} managed production environments (optional)|||sec.cookie|||Dataverse (per environment) organizations
6.6|Content security policy enforced on production environments||I||Not enforced in {sec.n} production environments (optional)|||sec.csp|||Dataverse (per environment) organizations|Recommended: enforce the content security policy in development and test, run report-only in production, then enforce it in production once no violations are reported (PPAC > environment > Settings > Product > Privacy + Security).
6.6|Session expiration and inactivity timeout on production environments||P||Set in all {sec.n} production environments (optional)|||sec.session|||Dataverse (per environment) organizations
6.6|Storage Shared Access Signature (SAS) IP rule on production environments||P||On in all {sec.n} production environments (optional)|||sec.sasip|||Dataverse (per environment) organizations
6.6|Storage SAS call logging in production environments||P||On in all {sec.n} production environments (optional)|||sec.saslog|||Dataverse (per environment) organizations
6.7|Virtual network (network injection) linked environments||I||1 of {envs} environments uses network injection (Contoso Production)||||||api.powerplatform.com environmentmanagement
6.8|Customer-managed key linked environments||I||No environment uses a customer-managed key||||||api.powerplatform.com environmentmanagement
6.9|Production backup retention||P||All {envs.prod} production environments keep backups 28 days||||||api.powerplatform.com environmentmanagement
7.1|Share with Everyone disabled for Power Apps||P||Sharing with Everyone is disabled|||||api.bap.microsoft.com listtenantsettings
7.1|Environment group rule: Sharing||P||Rule set configured||||||api.powerplatform.com governance
7.1|Sharing limits on the default environment (canvas apps)||I||Not assessed: the default environment is not managed|||7.6;9.4|defaultshare||api.powerplatform.com environmentmanagement|Recommended: limit sharing in the default environment, for example exclude sharing with security groups and cap the number of individuals (the Microsoft example uses 20), so apps do not spread across the tenant unreviewed (PPAC > Environments > Edit Managed Environments > Limit sharing).
7.6|Solution checker enforcement on managed environments||I||Not enforced in {mng.nogroup} managed environments outside environment groups (optional)|||solchecker|||api.powerplatform.com environmentmanagement|Recommended: turn on solution checker enforcement in managed environments, Block in production and default and Warn in sandbox and developer, so solutions with high-severity issues are caught on import (PPAC > Environments > Edit Managed Environments > Solution checker).
7.2|Sharing connections with Everyone disabled||P||Connections cannot be shared with Everyone|||||api.bap.microsoft.com listtenantsettings
7.4|Apps not modified for over `<N>` days|Apps not modified for over 365 days|W||{staleapps} of {apps} apps (last-modified is a proxy; usage analytics are in the Advisor recommendations)||||||api.powerplatform.com resourcequery
7.5|Code apps allowed in environments||I||Allowed in 4 of 13 Dataverse environments||||||api.powerplatform.com environmentmanagement
7.5|Code apps present||P||No code apps in the inventory||||||api.powerplatform.com resourcequery
7.6|Environment group rule: SolutionChecker||P||Rule set configured||||||api.powerplatform.com governance
7.9|Power Pages site creation limited to admins||P||Restricted to admins|||||api.bap.microsoft.com listtenantsettings
7.9|Public non-production Power Pages sites allowed||P||Public sites are not allowed in non-production environments|||||api.powerplatform.com environmentmanagement
7.9|Power Pages sites allowing anonymous access||W||2 of 3 production sites allow anonymous access (Customer Outage Portal, Vendor Portal)|||||api.powerplatform.com powerpages
8.1|Flows living in the default environment||W||{default.flows} of {flows} flows live in the default environment|defaultflows|||||api.powerplatform.com resourcequery
8.1|Environment group rule: FlowAutomationRestrictions||P||Rule set configured||||||api.powerplatform.com governance
8.2|Flow trigger distribution (connector-based triggers only)||I||Recurrence=118; SharePoint item created or modified=96; Manual button=71; Email received=44; Dataverse row changed=31||||||api.powerplatform.com resourcequery
8.2|Flows started by an HTTP request trigger||F||19 HTTP-triggered flows: 7 set to Anyone, 12 restricted|||httpflows|||Dataverse (per environment) workflows
8.3|Possible hard-coded secrets in flow definitions (heuristic)||P||No hard-coded secret found in 148 scanned flow definitions||||Heuristic|Dataverse (per environment) workflows
8.4|Flow run resubmission by other users restricted||P||Restricted (the documented default)|||||api.bap.microsoft.com listtenantsettings
8.5|Secret-reading flow actions without secure outputs (heuristic)||P||No flow reads a secret without secure outputs (heuristic)||||Heuristic|Dataverse (per environment) workflows
8.6|Apps and flows using external-service connectors||W||{external} apps and flows use external-service connectors (for example Gmail, Dropbox and SMTP)||||||api.powerplatform.com resourcequery
8.6|Flows calling external (non-Microsoft) hosts||W||13 flows call 9 external hosts (heuristic)||||Heuristic|Dataverse (per environment) workflows
8.6|Flows calling endpoints over unencrypted HTTP (heuristic)||P||No flow calls an http:// address (heuristic)||||Heuristic|Dataverse (per environment) workflows
8.6|Dataverse service endpoints and webhooks||P||6 service endpoints and webhooks in 4 environments; every destination is hosted by Microsoft||||Heuristic|Dataverse (per environment) serviceendpoints
8.8|Suspended flows||P||No suspended flows||||||Dataverse (per environment) workflows
9.1|Agents configured with No authentication||F|Critical|{agents.noauth} of {agents} agents have no authentication (all published)|Agents without authentication answer anyone who finds the channel.|noauth|5.2;9.5||{src.agents}
9.1|Authentication mode distribution||I||Microsoft Entra={agents.entra}; None={agents.noauth}; Generic OAuth 2.0={agents.oauth}||||||{src.agents}
9.1|Agents reachable from other Microsoft Entra tenants (multitenant access)||W||1 agent allows access from other tenants (Meter Reading Support)||||||Dataverse (per environment) bots
9.1|Agents that do not ask users to sign in up front||W||2 published agents ask for sign-in only when a topic needs it||||||Dataverse (per environment) bots
9.2|Agents published to external or open-web channels||W||{agents.open} published agents are on open channels (Direct Line, Demo website)||||||{src.agents}
9.3|Unauthenticated agents on open channels||F||{agents.openunauth} published agents have no authentication and an open channel|||openauth|||{src.agents}
9.4|Agent sharing scope||F||{agents.tenant} agents are shared with the entire tenant|||tenant|||{src.agents}
9.4|Agent sharing limits on the default environment||I||Not assessed: the default environment is not managed|||defaultshare|||api.powerplatform.com environmentmanagement|Recommended: set agent sharing limits in the default environment: restrict sharing with security groups, cap the number of viewers and decide whether owners may add editors (PPAC > Environments > Edit Managed Environments > Limit sharing > Agent sharing rules).
9.6|Environment group rule: GenerativeAISettings||W||No rule set of this type||||||api.powerplatform.com governance
9.6|Environment group rule: Copilot||I||No rule set of this type||||||api.powerplatform.com governance
9.6|Microsoft 365 Copilot web search policy||I||Web search is allowed for all users||||||graph.microsoft.com beta/copilot/admin/policySettings
9.6|AI feature settings in environments (Power Apps, Dynamics 365 Customer Service, Power Pages)||I||AI feature settings read for 13 environments; generative AI features are on in 9||||||api.powerplatform.com environmentmanagement|Recommended: confirm that each AI feature is on or off on purpose for the data in that environment, and manage them by environment or environment group in the Copilot hub settings of the Power Platform admin center.
9.7|Agents making HTTP requests from topics||F||1 agent builds the URL of an HTTP request at run time; 4 more use fixed URLs||||||Dataverse (per environment) botcomponents
9.7|Possible hard-coded secrets in agent topics (heuristic)||P||No hard-coded secret found in {agents.pub} published agents' topics||||Heuristic|Dataverse (per environment) botcomponents
9.8|Who holds the agent author roles||I||9 users and {teams.bot} teams hold Bot Author or Bot Contributor across 13 environments||||||Dataverse (per environment) systemusers|Recommended: keep System Administrator and System Customizer to a few named people, give makers Environment Maker in development environments only, and assign roles through group teams.
9.9|Agent lifecycle: drafts, stale publishes, quarantine||W||{agents.draft} drafts older than 90 days, {agents.stale} agents last published over 365 days ago, 0 quarantined|||stalepub|||{src.agents}
10.1|Knowledge sources referenced by agents||I||31 agents use knowledge: SharePoint=19, public websites=8, files=11||||||Dataverse (per environment) botcomponents
10.4|Agents grounded on SharePoint without user authentication||P||No agent with SharePoint knowledge allows anonymous use||||||Dataverse (per environment) botcomponents
10.5|Agents with web search enabled as a knowledge source||W||{agents.web} agents have web search enabled|||web|||{src.agents}
10.5|Agents grounded on public websites||W||8 agents reference public websites||||||Dataverse (per environment) botcomponents
10.8|Agents allowed to answer from general model knowledge||I||27 of {agents.pub} published agents allow general model knowledge||||||Dataverse (per environment) botcomponents
11.1|Tool inventory (top agents by operations)||I||25 agents with the most tool operations; busiest: Crew Scheduler=14, Billing Questions Agent=11, Procurement Copilot=9||||||{src.agents}
11.2|Agent tools using maker-provided credentials||W|Critical|{agents.maker} agents have tool operations that run with the maker's connection|||makerops|5.3;9.5||{src.agents}
11.2|Computer use: stored credentials or shared machines allowed||P||No environment allows computer-use credentials or shared machines||||||api.powerplatform.com environmentmanagement
11.3|Write-like tool operations running as the maker||F||{agents.ops} write-like operations run as the maker, in {agents.maker} agents|||makerops||Heuristic|{src.agents}
11.3|Write-like tools available "Anytime" without end-user consent||W||{agents.ops} write-like operations can run Anytime without end-user consent||||Heuristic|{src.agents}
11.4|Autonomous agents (external triggers)||W||2 agents run on event triggers; none uses maker-credential tools||||||Dataverse (per environment) botcomponents
11.5|Agents invoking MCP or external agent actions||W||1 agent invokes an MCP server (Field Safety Advisor)||||||Dataverse (per environment) botcomponents
11.7|Agents calling endpoints over unencrypted HTTP (heuristic)||P||No agent topic calls an http:// address||||Heuristic|Dataverse (per environment) botcomponents
11.8|Connected agents and code interpreter settings||I||Connected agents are allowed in 6 environments; the code interpreter in 2|||connected|||api.powerplatform.com environmentmanagement
11.8|Agents invoking Azure Bot Service skills||W||1 agent invokes a skill (Hazard Report Intake)||||||Dataverse (per environment) botcomponents
12.1|Agents with reduced content moderation||W||2 agents use low content moderation||||||Dataverse (per environment) bots
13.1|Agents delivered in managed solutions (preview field)||W||7 of {agents} agents report that they are not in a managed solution (preview field)||||||{src.agents}
13.1|Production environments use managed solutions only||P||All {envs.prod} production environments use managed solutions only||||||Dataverse (per environment) solutions
13.1|Solutions that use the default publisher||I||7 solutions in 3 environments use the default publisher||||||Dataverse (per environment) solutions|Recommended: create a publisher with your own prefix and create solutions under it, so components can be traced and solutions move between environments cleanly.
14.1|Copilot Studio conversation audit logging enabled||W||Conversation audit logging is off in {convauditoff} of {envs.dv} Dataverse environments (not production)|||convaudit|||Dataverse (per environment) organizations
14.3|Weekly admin digest enabled||P||The weekly digest is on for the tenant||||||api.bap.microsoft.com listtenantsettings
14.3|Environment group rule: AdminDigest||P||Rule set configured||||||api.powerplatform.com governance
15.1|Add-on capacity allocation limited to admins||P||Limited to specific admins|||||api.bap.microsoft.com listtenantsettings
15.2|Pay-as-you-go billing policies||I||2 billing policies link 4 environments to Azure subscriptions||||||api.powerplatform.com licensing/billingPolicies
15.2|Copilot credit boundaries by environment||W||{creditpool} of {envs.dv} Dataverse environments draw on the tenant credit pool with no allocation||||||api.powerplatform.com licensing
15.2|Exploration and test environments consuming credits||I||4 developer, trial or sandbox environments consumed credits in the last 30 days||||||api.powerplatform.com licensing
15.2|Copilot Credits spending policies (Microsoft 365)||I||3 spending policies; 1 selects Copilot Cowork||||||graph.microsoft.com beta/copilot/costManagement/spendingPolicies
15.2|Copilot Cowork access||I||Cowork is available to 1 group (Copilot Pilot, 120 members) through 1 spending policy||||||graph.microsoft.com beta/copilot/costManagement/spendingPolicies
15.2|Spending policies with no monthly limit||W||1 of 3 enabled spending policies has no monthly limit and allows pay-as-you-go||||||graph.microsoft.com beta/copilot/costManagement/spendingPolicies
15.2|Spending policy alerts||I||Threshold alerts are turned on for 2 of 3 enabled spending policy(ies)||||||graph.microsoft.com beta/copilot/costManagement/spendingPolicies|Recommended: turn on a usage threshold alert with recipients on each enabled spending policy, so spending is noticed before the limit is reached (Microsoft 365 admin center > Copilot > Cost Management > Configuration).
15.2|Copilot Credits balance (Microsoft 365)||N||403|Authorization_RequestDenied: Insufficient privileges to complete the operation.|||||graph.microsoft.com beta/copilot/costManagement/getTenantCreditBalance
15.3|Dataverse capacity (database, file, log)||F||Database {cap.db}% of entitlement; file 61%; log 38%|||||api.powerplatform.com licensing/tenantCapacity
15.3|Storage warning thresholds configured||I||Warning thresholds are not configured||||||api.powerplatform.com licensing/tenantCapacity
16.1|Environment geography distribution||I||All {envs.dv} Dataverse environments are in the United States||||||api.powerplatform.com environmentmanagement
16.1|Model data sharing with Microsoft disabled||F||Model data sharing with Microsoft is on|||||api.bap.microsoft.com listtenantsettings
16.1|Environment group rule: CrossGeoCopilotDataMovement||I||No rule set of this type||||||api.powerplatform.com governance
16.6|Agents using external-service connectors||P||No agent tool uses an external-service connector|||||{src.agents}
17.6|Resources using deprecated connectors||W||6 resources use 3 deprecated connectors|||deprecated|||api.powerplatform.com resourcequery
17.7|Quarantined apps and flows||I||0 quarantined apps and flows||||||api.powerplatform.com resourcequery
17.7|Environment group rule: Lifecycle||P||Rule set configured||||||api.powerplatform.com governance
18.1|Usage data sources available||I||Advisor: yes; admin apps API: yes; flow runs: sample of 100; credit consumption: yes||||||script
18.2|High-value apps (heavily used) flagged by Advisor||P||No heavily used app appears in an Advisor recommendation||||Heuristic|api.advisor.powerplatform.com recommendations
18.2|Most-used assets that also carry open recommendations||I||Busiest: Outage Report Form=412 users, Meter Read Capture=377, Field Inspection=351||||||api.advisor.powerplatform.com recommendations
18.2|Widely shared apps (reach)||I||Widest: Outage Report Form (shared with 1,150 users), Safety Observation (840), Field Inspection (610)||||||api.powerplatform.com powerapps
18.3|Unused apps (no use in 60 days)||W||{unusedapps} apps have had no use in 60 days (managed environments)|||15.8|Heuristic|api.advisor.powerplatform.com recommendations
18.3|Widely shared apps not modified for over `<N>` days|Widely shared apps not modified for over 365 days|W||{widestale} app(s) shared with 10 or more users/groups and not modified in 365 days||||||api.powerplatform.com powerapps
18.4|Most-run flows||I||Sample of 100 of {cloudflows} cloud flows (0 call(s) failed). Busiest: Daily Meter Sync=4,812, Outage Notification Fan-out=3,970, Invoice Intake=2,205||topflows||Sample|api.powerplatform.com powerautomate/environments/{id}/flowRuns
18.5|Flows with no runs or mostly failing||W||No runs in 30 days: 14; mostly failing (50% or more of 5+ runs): 3; sampled 100||||Sample|api.powerplatform.com powerautomate/environments/{id}/flowRuns
18.5|Flows not modified for over `<N>` days (proxy for dormant)|Flows not modified for over 365 days (proxy for dormant)|I||{staleflows} flow(s); modification date is not a usage measure||||||api.powerplatform.com resourcequery
18.6|Highest Copilot credit consumers||I|High|{credits.resources} resource(s) with consumption since {credits.from}; {credits.matched} matched to inventory agents.|||topagents|||api.powerplatform.com copilotstudio/licensing/reports/FeatureDetailsPerResource (Copilot Credit usage report, preview)
18.7|Published agents with no consumption||W||{idleagents} of {agents.pub} published agents show no credit consumption since {credits.from}|||idleagents|15.8||api.powerplatform.com copilotstudio/licensing/reports/FeatureDetailsPerResource (Copilot Credit usage report, preview)
18.8|Power Pages sites without traffic||W||1 of 3 Power Pages sites had no traffic in the last 30 days (Safety Hub)||||Heuristic|api.advisor.powerplatform.com recommendations
18.9|Microsoft Copilot licenses (purchased and assigned)||I||Microsoft 365 Copilot: 500 purchased, 420 assigned, 80 not assigned||||||graph.microsoft.com v1.0/subscribedSkus|Recommended: compare the assigned seats with the Microsoft Copilot usage report in the Microsoft 365 admin center and reclaim the seats nobody uses.
'@
    # The first six fields are by position. What follows is told apart by what it looks like (an evidence key, check IDs, a confidence word, a source, or else the detail), so a
    # row needs no empty fields to keep its place.
    $evidenceKeys = '^(agents|noauth|openauth|tenant|makerops|unmanaged|devenvs|sysadmins|gadmins|ppadmins|d365admins|orphans(\.(apps|flows|agents))?|dvaudit|convaudit|nopolicy|stalepub|guests|deprecated|httpflows|envs|web|nosg|topagents|idleagents|topflows|settings|policies|capolicies|crosstenant|envgroups|connected|defaultshare|defaultassets|defaultflows|rulesets|solchecker|sec\.(firewall|cookie|csp|session|sasip|saslog))$'
    foreach ($line in ($rows -split "`r?`n" | Where-Object { $_.Trim() })) {
        $f = $line.Split('|')
        $r = [ordered]@{ Id = $f[0]; Check = $f[1]; Title = $f[2]; S = $f[3]; Sev = $f[4]; Value = $f[5]; Detail = ''; Ev = ''; Also = ''; Conf = ''; Src = ''; Rec = '' }
        for ($i = 6; $i -lt $f.Count; $i++) {
            $x = $f[$i].Trim()
            if (-not $x) { continue }
            if ($x -match $evidenceKeys) { $r.Ev = $x }
            elseif ($x -match '^\d+\.\d+(;\d+\.\d+)*$') { $r.Also = $x }
            elseif ($x -match '^(Heuristic|Sample|Configuration)$') { $r.Conf = $x }
            elseif ($x -match '^(api\.|graph\.|Dataverse \(|script$|\{src\.)') { $r.Src = $x }
            elseif ($x -match '^Recommended: ') { $r.Rec = $x }
            else { $r.Detail = $x }
        }
        [pscustomobject]$r
    }
}

# ------------------------------------------------------------------ what docs\checks.md says about each check
# The Do text becomes the recommendation of a gap, and the Rated line gives the severity, so the sample says what the documentation says.
function Get-SampleEntry {
    $map = @{}
    if (-not (Test-Path -LiteralPath $checkEntriesPath -PathType Leaf)) { return $map }
    $id = $null; $title = $null
    foreach ($l in [IO.File]::ReadAllLines($checkEntriesPath)) {
        if ($l -match '^- \*\*(\d+\.\d+)\*\* \*\*(.+)\*\*\s*$') { $id = $Matches[1]; $title = $Matches[2]; $map["$id|$title"] = @{ Do = ''; Rated = '' }; continue }
        if ($id) {
            if ($l -match '^\s+- \*\*Rated:\*\* (.+)$') { $map["$id|$title"].Rated = $Matches[1] }
            elseif ($l -match '^\s+- \*\*Do:\*\* (.+)$') { $map["$id|$title"].Do = (($Matches[1] -replace '\[([^\]]+)\]\([^)]+\)', '$1') -replace '`', '') }
        }
    }
    return $map
}

# ------------------------------------------------------------------ the estate of one run
# Everything a run reads about the tenant, built once per run: people, environments, agents and the facts about them. Age 0 is the latest run, 1 the one before it.
function Get-SampleEstate {
    param([int]$Age)
    $people = @(Get-SamplePeople)
    $envs = @(Get-SampleEnvironment -Age $Age)
    $agents = @(Get-SampleAgentRow -Age $Age -Environments $envs)
    for ($k = 0; $k -lt $envs.Count; $k++) { $envs[$k].Agents = @($agents | Where-Object { $_.EnvironmentId -eq $envs[$k].Id }).Count }
    # Facts read per Dataverse environment, by the number of the environment. An earlier run had more environments without auditing.
    $dvOff = @(5, 12) + @(if ($Age -ge 1) { 8 }) + @(if ($Age -ge 2) { 10 })
    $convOff = @(2, 11, 12) + @(if ($Age -ge 1) { 8 }) + @(if ($Age -ge 2) { 10 })
    $sysAdmins = @{ 1 = 9 + $Age; 2 = 7; 4 = 4; 5 = 6; 6 = 3; 7 = 5; 8 = 3; 9 = 8; 10 = 2; 11 = 4; 12 = 2; 13 = 2; 14 = 2 }
    $pool = @(2, 8, 11, 12, 13, 14)
    $facts = [ordered]@{}
    for ($k = 0; $k -lt $envs.Count; $k++) {
        $n = $k + 1
        if (-not $envs[$k].DataverseId) { continue }
        $f = @{ ConvAudit = ($convOff -notcontains $n); DvAudit = ($dvOff -notcontains $n); GuestRestricted = (@(2, 5) -notcontains $n); SysAdmins = $sysAdmins[$n] }
        if ($n -eq 2) { $f['DefaultTeamPrivileged'] = $true }
        if ($n -eq 5) { $f['GuestTeamPrivileged'] = $true }
        if ($pool -contains $n) { $f['CreditPool'] = $true; $f['CreditAllocated'] = 0 }
        $facts[$envs[$k].Id.ToLower()] = $f
    }
    # The accounts that own things but are gone: the owner of an old inspection bot left (disabled), and one owner was deleted.
    $orphans = New-Object System.Collections.ArrayList
    foreach ($o in @(
            @('App', 'Old Meter Survey', $envs[1], 11), @('App', 'Vendor Scorecard', $envs[1], 99), @('App', 'Crew Timesheet', $envs[3], 11), @('App', 'Leak Survey v1', $envs[3], 99)
            @('Flow', 'Notify On Permit Change', $envs[1], 11), @('Flow', 'Weekly Outage Digest', $envs[4], 99), @('Flow', 'Sync Vendor List', $envs[1], 11)
        )) {
        [void]$orphans.Add([pscustomobject]@{ Kind = $o[0]; Name = $o[1]; Id = ('f0000000-0000-4000-8000-{0:D12}' -f ($orphans.Count + 1)); Env = $o[2].Id; Owner = $(if ($o[3] -eq 99) { $sampleDeletedOwner } else { Get-SamplePersonId $o[3] }); Disabled = ($o[3] -eq 11) })
    }
    foreach ($a in @($agents | Where-Object { $_.Agent -in @('Old Inspection Bot', 'Vendor Contact Finder') })) {
        [void]$orphans.Add([pscustomobject]@{ Kind = 'Agent'; Name = $a.Agent; Id = $a.Id; Env = $a.EnvironmentId; Owner = $a.Owner; Disabled = ($a.Owner -ne $sampleDeletedOwner) })
    }
    [pscustomobject]@{ Age = $Age; People = $people; Envs = $envs; Agents = $agents; Facts = $facts; Orphans = @($orphans); Policy = $null; Credits = @{}; CreditRows = @(); FlowRows = @(); Cap = @(96.2, 109.8, 124.4)[2 - [Math]::Min($Age, 2)]; Inventory = $null; EstateStat = $null; PeopleStat = $null; SpendStat = $null; SpendFindings = $null }
}

function Test-SampleOpenChannel { param($Channels) return [bool]($Channels -match 'Demo|Custom website|Direct Line|WhatsApp|Facebook|Telephony|Twilio|Slack|Telegram') }

# {name} in the text of a finding: the numbers that appear in more than one place come from the estate, so a number is the same everywhere.
function Get-SampleToken {
    param($S)
    $envs = @($S.Envs); $ag = @($S.Agents)
    $now = $script:SampleNow
    $pub = @($ag | Where-Object { $_.LastPublished })
    $noauth = @($ag | Where-Object { $_.Auth -eq 'None' })
    $openUnauth = @($noauth | Where-Object { $_.LastPublished -and (Test-SampleOpenChannel $_.Channels) })
    $maker = @($ag | Where-Object { @($_.Ops).Count -gt 0 })
    $stale = @($pub | Where-Object { $_.LastPublished -and ((($now) - [datetime]$_.LastPublished).TotalDays -gt 365) })
    $drafts = @($ag | Where-Object { -not $_.LastPublished })
    $dv = @($envs | Where-Object { $_.DataverseId })
    $managed = @($envs | Where-Object { $_.IsManaged })
    $default = @($envs | Where-Object { $_.Type -eq 'Default' })[0]
    $mngNoGroup = @($managed | Where-Object { -not $_.GroupId })
    $devEnvs = @($envs | Where-Object { $_.Type -eq 'Developer' -and -not $_.IsManaged })
    $facts = $S.Facts
    $sa = @($facts.Values | ForEach-Object { [int]$_.SysAdmins })
    $dvOff = @($envs | Where-Object { $facts.Contains($_.Id.ToLower()) -and -not $facts[$_.Id.ToLower()].DvAudit })
    $convOff = @($envs | Where-Object { $facts.Contains($_.Id.ToLower()) -and -not $facts[$_.Id.ToLower()].ConvAudit })
    $nosg = @($dv | Where-Object { -not $_.SecurityGroupId })
    $guestOpen = @($envs | Where-Object { $facts.Contains($_.Id.ToLower()) -and -not $facts[$_.Id.ToLower()].GuestRestricted })
    $pool = @($envs | Where-Object { $k = $_.Id.ToLower(); $facts.Contains($k) -and $facts[$k].ContainsKey('CreditPool') -and [bool]$facts[$k]['CreditPool'] -and $facts[$k].ContainsKey('CreditAllocated') -and [double]$facts[$k]['CreditAllocated'] -eq 0 })
    $teamsEnvs = @($envs | Where-Object { $_.Type -eq 'Teams' })
    $eligible = @($envs | Where-Object { $_.Type -ne 'Teams' })
    $est = $S.EstateStat
    $ppl = $S.PeopleStat
    $assets = 0; foreach ($e in $envs) { $assets += $e.Apps + $e.Flows + $e.Agents + $e.Sites }
    $apps = 0; $flows = 0; $sites = 0; foreach ($e in $envs) { $apps += $e.Apps; $flows += $e.Flows; $sites += $e.Sites }
    $orph = @($S.Orphans)
    $harness = (@($ag | Group-Object Harness | Sort-Object Count -Descending | ForEach-Object { "$($_.Name)=$($_.Count)" })) -join ', '
    $deadlineDays = [int](([datetime]'2026-12-15' - $now.Date).TotalDays)
    $ops = 0; foreach ($a in $maker) { $ops += @($a.Ops).Count }
    $t = [ordered]@{
        'envs' = $envs.Count; 'envs.managed' = $managed.Count; 'envs.eligible' = $eligible.Count; 'envs.pct' = [int][Math]::Round(100 * $managed.Count / [Math]::Max(1, $eligible.Count)); 'envs.dv' = $dv.Count
        'envs.teams' = $teamsEnvs.Count; 'envs.teams.text' = $(if ($teamsEnvs.Count -gt 0) { ", $($teamsEnvs.Count) Dataverse for Teams" } else { '' })
        'envs.teams.note' = $(if ($teamsEnvs.Count -gt 0) { "; $($teamsEnvs.Count) Dataverse for Teams environment(s) not counted (deprecated)" } else { '' })
        'teams.hub' = $(if ($teamsEnvs.Count -gt 0) { "$($teamsEnvs.Count) Dataverse for Teams environment ($($teamsEnvs[0].Name)); none in admin mode" } else { 'No Dataverse for Teams environments; none in admin mode' })
        'envs.prod' = @($envs | Where-Object { $_.Type -eq 'Production' }).Count; 'envs.sandbox' = @($envs | Where-Object { $_.Type -eq 'Sandbox' }).Count
        'envs.dev' = @($envs | Where-Object { $_.Type -eq 'Developer' }).Count; 'envs.trial' = @($envs | Where-Object { $_.Type -eq 'Trial' }).Count
        'envs.grouped' = @($envs | Where-Object { $_.GroupId }).Count; 'mng.nogroup' = $mngNoGroup.Count
        'apps' = $apps; 'flows' = $flows; 'sites' = $sites; 'agents' = $ag.Count; 'assets' = $assets
        'default.assets' = $(if ($default) { $default.Apps + $default.Flows + $default.Agents + $default.Sites } else { 0 }); 'default.flows' = $(if ($default) { $default.Flows } else { 0 })
        'agents.pub' = $pub.Count; 'agents.draft' = $drafts.Count; 'agents.noauth' = $noauth.Count; 'agents.openunauth' = $openUnauth.Count
        'agents.open' = @($pub | Where-Object { Test-SampleOpenChannel $_.Channels }).Count; 'agents.tenant' = @($ag | Where-Object { $_.EntireTenant }).Count
        'agents.web' = @($ag | Where-Object { $_.WebSearch }).Count; 'agents.maker' = $maker.Count; 'agents.ops' = $ops; 'agents.stale' = $stale.Count
        'agents.entra' = @($ag | Where-Object { $_.Auth -eq 'Microsoft Entra' }).Count; 'agents.oauth' = @($ag | Where-Object { $_.Auth -eq 'Generic OAuth 2.0' }).Count
        'harness' = $harness; 'ga' = (7 + $S.Age); 'devenvs' = $devEnvs.Count; 'devdeadline' = $(if ($deadlineDays -gt 0) { "$(Get-PluralText $deadlineDays 'day') from today" } else { 'passed' })
        'sysadmin.max' = ($sa | Measure-Object -Maximum).Maximum; 'sysadmin.over5' = @($sa | Where-Object { $_ -gt 5 }).Count
        'dvauditoff' = $dvOff.Count; 'convauditoff' = $convOff.Count; 'nosg' = $nosg.Count; 'guestenvs' = $guestOpen.Count; 'creditpool' = $pool.Count
        'orph.total' = $orph.Count; 'orph.apps' = @($orph | Where-Object Kind -eq 'App').Count; 'orph.flows' = @($orph | Where-Object Kind -eq 'Flow').Count; 'orph.agents' = @($orph | Where-Object Kind -eq 'Agent').Count
        'makers' = $(if ($ppl) { $ppl.Makers } else { 14 }); 'settings' = 13; 'sec.n' = @($envs | Where-Object { $_.Type -eq 'Production' -and $_.DataverseId }).Count
        'nopolicy' = $(if ($S.Policy) { [int]$S.Policy.Summary.NoPolicy } else { 0 }); 'dp' = $(if ($S.Policy) { [int]$S.Policy.Summary.DataPolicies } else { 0 }); 'acp' = $(if ($S.Policy) { [int]$S.Policy.Summary.Acps } else { 0 })
        'cap.db' = $S.Cap; 'unusedapps' = $(if ($script:Usage.Contains('UnusedApps')) { @($script:Usage['UnusedApps'].Rows).Count } else { 0 }); 'staleapps' = $(if ($est) { $est.StaleApps } else { 0 }); 'staleflows' = $(if ($est) { $est.StaleFlows } else { 0 })
        'noowner' = $(if ($est) { $est.NoOwner } else { 0 }); 'nonms' = $(if ($est) { $est.NonMicrosoft } else { 0 }); 'external' = $(if ($est) { $est.External } else { 0 }); 'managedapps' = $(if ($est) { $est.ManagedApps } else { 0 }); 'widestale' = $(if ($est) { $est.WideStale } else { 0 }); 'cloudflows' = $(if ($script:SampleCloudFlowTotal) { $script:SampleCloudFlowTotal } elseif ($est) { $est.CloudFlows } else { 0 })
        'credits.from' = $script:SampleNow.Date.AddDays(-29).ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture); 'advisor.day' = $script:SampleNow.Date.AddDays(-1).ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
        'teams.total' = $(if ($ppl) { $ppl.Teams } else { 0 }); 'teams.largest' = $(if ($ppl) { $ppl.LargestTeam } else { 0 }); 'teams.priv' = $(if ($ppl) { $ppl.PrivilegedTeams } else { 0 }); 'teams.default' = $(if ($ppl) { $ppl.DefaultPrivileged } else { 0 })
        'teams.bot' = $(if ($ppl) { $ppl.BotTeams } else { 0 }); 'transcript.users' = $(if ($ppl) { $ppl.TranscriptUsers } else { 0 }); 'transcript.teams' = $(if ($ppl) { $ppl.TranscriptTeams } else { 0 })
        'credits.resources' = $S.Credits.Count; 'credits.matched' = $S.Credits.Count
        'idleagents' = @($pub | Where-Object { -not $S.Credits.ContainsKey($_.Id.ToLower()) }).Count
        'src.agents' = 'api.powerplatform.com resourcequery (microsoft.copilotstudio/agents)'
    }
    $out = @{}
    foreach ($k in $t.Keys) { $out[$k] = [string]$t[$k] }
    return $out
}

function Expand-SampleToken {
    param([string]$Text, $Token)
    if (-not $Text) { return '' }
    return [regex]::Replace($Text, '\{([a-z.]+)\}', { param($m) $k = $m.Groups[1].Value; if ($Token.ContainsKey($k)) { $Token[$k] } else { $m.Value } })
}

# ------------------------------------------------------------------ the evidence tables of the findings
function Get-SampleEvidence {
    param([string]$Key, $S)
    $envs = @($S.Envs); $ag = @($S.Agents); $facts = $S.Facts
    switch -Regex ($Key) {
        '^agents$' { return @($ag | ForEach-Object { [pscustomobject]@{ Agent = $_.Agent; Environment = $_.Environment; CreatedIn = $_.CreatedIn; Harness = $_.Harness; Orchestration = $_.Orchestration; Auth = $_.Auth; Channels = $_.Channels; LastPublished = $_.LastPublished; Owner = $_.Owner } }) }
        '^noauth$' { return @($ag | Where-Object { $_.Auth -eq 'None' } | ForEach-Object { [pscustomobject]@{ Agent = $_.Agent; Environment = $_.Environment; Channels = $_.Channels; Published = $(if ($_.LastPublished) { 'Yes' } else { 'No' }); Owner = $_.Owner } }) }
        '^openauth$' { return @($ag | Where-Object { $_.Auth -eq 'None' -and $_.LastPublished -and (Test-SampleOpenChannel $_.Channels) } | ForEach-Object { [pscustomobject]@{ Agent = $_.Agent; Environment = $_.Environment; Channels = $_.Channels; LastPublished = $_.LastPublished; Owner = $_.Owner } }) }
        '^tenant$' { return @($ag | Where-Object { $_.EntireTenant } | ForEach-Object { [pscustomobject]@{ Agent = $_.Agent; Environment = $_.Environment; ViewerUsers = $_.ViewerUsers; ViewerGroups = $_.ViewerGroups; Owner = $_.Owner } }) }
        '^web$' { return @($ag | Where-Object { $_.WebSearch } | ForEach-Object { [pscustomobject]@{ Agent = $_.Agent; Environment = $_.Environment; Owner = $_.Owner } }) }
        '^makerops$' { return @($ag | Where-Object { @($_.Ops).Count -gt 0 } | ForEach-Object { $a = $_; foreach ($o in @($a.Ops)) { [pscustomobject]@{ Agent = $a.Agent; Environment = $a.Environment; Connector = $o.Connector; Operation = $o.Operation; Provider = $o.Provider; Owner = $a.Owner } } }) }
        '^stalepub$' { return @($ag | Where-Object { $_.LastPublished -and ((($script:SampleNow) - [datetime]$_.LastPublished).TotalDays -gt 365) } | ForEach-Object { [pscustomobject]@{ Agent = $_.Agent; Environment = $_.Environment; LastPublished = $_.LastPublished; Owner = $_.Owner } }) }
        '^envs$' { return @($envs | Sort-Object Type, Name | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Id = $_.Id; Type = $_.Type; Managed = $_.IsManaged; Group = $_.Group; SecurityGroup = $(if ($_.SecurityGroupId) { 'Yes' } else { 'No' }); State = $_.State; Geo = $_.Geo; Retention = $_.Retention; Apps = $_.Apps; Flows = $_.Flows; Agents = $_.Agents; Sites = $_.Sites; Created = $_.CreatedAt } }) }
        '^unmanaged$' { return @($envs | Where-Object { -not $_.IsManaged } | Sort-Object Type, Name | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; Apps = $_.Apps; Flows = $_.Flows; Agents = $_.Agents; Created = $_.CreatedAt } }) }
        '^devenvs$' { return @($envs | Where-Object { $_.Type -eq 'Developer' -and -not $_.IsManaged } | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Id = $_.Id; Created = $_.CreatedAt } }) }
        '^nosg$' { return @($envs | Where-Object { $_.DataverseId -and -not $_.SecurityGroupId } | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; SecurityGroup = 'None' } }) }

        '^sysadmins$' { return @($envs | Where-Object { $facts.Contains($_.Id.ToLower()) } | Sort-Object { -[int]$facts[$_.Id.ToLower()].SysAdmins }, Name | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; SystemAdministrators = $facts[$_.Id.ToLower()].SysAdmins } }) }
        '^dvaudit$' { return @($envs | Where-Object { $facts.Contains($_.Id.ToLower()) -and -not $facts[$_.Id.ToLower()].DvAudit } | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; Auditing = 'Off' } }) }
        '^convaudit$' { return @($envs | Where-Object { $facts.Contains($_.Id.ToLower()) -and -not $facts[$_.Id.ToLower()].ConvAudit } | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; ConversationAudit = 'Off' } }) }
        '^guests$' { return @($envs | Where-Object { $facts.Contains($_.Id.ToLower()) -and -not $facts[$_.Id.ToLower()].GuestRestricted } | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; GuestAccess = 'Allowed' } }) }
        '^nopolicy$' { if (-not $S.Policy) { return @() }; return @($S.Policy.Environments | Where-Object { $_.StatusKind -ne 'covered' } | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; Managed = $_.Managed } }) }
        '^gadmins$' {
            $rows = @(@('Jane Doe', 'jane.doe@contoso.example'), @('Marcus Webb', 'marcus.webb@contoso.example'), @('Priya Nair', 'priya.nair@contoso.example'), @('Elena Petrova', 'elena.petrova@contoso.example'), @('Break-glass account 1', 'breakglass1@contoso.example'), @('Break-glass account 2', 'breakglass2@contoso.example'), @('Rahul Mehta (guest)', 'rahul.mehta_fabrikam.example#EXT#@contoso.onmicrosoft.com'), @('Ana Costa (consultant)', 'ana.costa_fabrikam.example#EXT#@contoso.onmicrosoft.com'), @('Noah Kim (consultant)', 'noah.kim_fabrikam.example#EXT#@contoso.onmicrosoft.com'))
            return @($rows | Select-Object -First (7 + $S.Age) | ForEach-Object { [pscustomobject]@{ Role = 'Global Administrator'; User = $_[1]; DisplayName = $_[0] } })
        }
        '^ppadmins$' { return @(@('Priya Nair', 'priya.nair@contoso.example'), @('Marcus Webb', 'marcus.webb@contoso.example'), @('Jane Doe', 'jane.doe@contoso.example') | ForEach-Object { [pscustomobject]@{ Role = 'Power Platform Administrator'; User = $_[1]; DisplayName = $_[0] } }) }
        '^d365admins$' { return @([pscustomobject]@{ Role = 'Dynamics 365 Administrator'; User = 'tom.okafor@contoso.example'; DisplayName = 'Tom Okafor' }) }
        '^settings$' {
            # The tenant settings that findings 2.4, 4.12, 5.7, 7.1, 7.2, 7.9, 8.4, 14.3, 15.1 and 16.1 read. The run before the latest had not yet limited trial and developer environments.
            $limited = [string]($S.Age -eq 0)
            $rows = @(@('disableEnvironmentCreationByNonAdminUsers', 'False'), @('disableTrialEnvironmentCreationByNonAdminUsers', $limited), @('powerPlatform.governance.disableDeveloperEnvironmentCreationByNonAdminUsers', $limited), @('disablePortalsCreationByNonAdminUsers', 'True'), @('powerPlatform.powerApps.disableShareWithEveryone', 'True'), @('powerPlatform.powerApps.DisableConnectionSharingWithEveryone', 'True'), @('powerPlatform.powerApps.enableGuestsToMake', 'False'), @('powerPlatform.governance.enableDefaultEnvironmentRouting', 'False'), @('powerPlatform.governance.disableAdminDigest', 'False'), @('powerPlatform.modelExperimentation.enableModelDataSharing', 'True'), @('powerPlatform.powerAutomate.disableFlowRunResubmission', 'True')            , @('powerPlatform.governance.policy.enableDesktopFlowDataPolicyManagement', 'False'), @('disableCapacityAllocationByEnvironmentAdmins', 'True'))
                        return @($rows | ForEach-Object { [pscustomobject]@{ Setting = $_[0]; Value = $_[1] } })
        }
        '^policies$' {
            $except = @($envs | Where-Object { $_.Name -in 'Grid Analytics Dev', 'Procurement Trial' }).Count
            return @([pscustomobject]@{ Policy = 'Tenant baseline'; Scope = "All environments except $except"; DefaultGroup = 'General' }, [pscustomobject]@{ Policy = 'Default environment lockdown'; Scope = 'Only 1 environment'; DefaultGroup = 'Blocked' })
        }
        '^capolicies$' {
            return @(@('Require MFA for administrators', 'enabled', 'mfa', 'Directory roles', 'All apps'), @('Require MFA for Microsoft 365 apps (pilot group)', 'enabled', 'mfa', 'Group: Copilot Pilot (some users)', 'Office 365'), @('Require MFA for guests', 'enabledForReportingButNotEnforced', 'mfa', 'Guest users', 'All apps') | ForEach-Object { [pscustomobject]@{ Policy = $_[0]; State = $_[1]; Controls = $_[2]; Users = $_[3]; Apps = $_[4] } })
        }
        '^crosstenant$' { return @([pscustomobject]@{ Direction = 'Outbound'; TenantId = 'c1a2b3d4-0001-4000-8000-000000000001'; Connections = 3 }, [pscustomobject]@{ Direction = 'Inbound'; TenantId = 'c1a2b3d4-0002-4000-8000-000000000002'; Connections = 1 }) }
        '^envgroups$' {
            $groups = @($envs | Where-Object { $_.GroupId } | Group-Object GroupId)
            return @($groups | ForEach-Object { [pscustomobject]@{ Id = $_.Name; Name = @($_.Group)[0].Group; Environments = $_.Count } })
        }
        '^connected$' { $i = 0; return @($envs | Where-Object { $_.DataverseId } | ForEach-Object { $i++; [pscustomobject]@{ Id = $_.Id; Environment = $_.Name; ConnectedAgents = $(if ($i % 2 -eq 1) { 'Allowed' } else { 'Blocked' }); CodeInterpreter = $(if ($i -in 1, 4) { 'Allowed' } else { 'Blocked' }) } }) }
        '^defaultshare$' { return @($envs | Where-Object { $_.Type -eq 'Default' } | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Managed = 'No'; SharingLimit = 'Not assessed' } }) }
        '^(defaultassets|defaultflows)$' {
            # What finding 3.1 and finding 8.1 list: the apps, flows, agents and sites (or only the flows) of the default environment, from the inventory the Estate page reads.
            $default = @($envs | Where-Object { $_.Type -eq 'Default' })[0]
            if (-not $default -or -not $S.Inventory) { return @() }
            $kinds = if ($Key -eq 'defaultflows') { @('Flow') } else { @('App', 'Flow', 'Agent', 'Site') }
            $rows = New-Object System.Collections.ArrayList
            foreach ($kind in $kinds) {
                foreach ($a in @($S.Inventory."${kind}s")) {
                    if (([string]$a.properties.environmentId).ToLower() -ne $default.Id.ToLower()) { continue }
                    if ($Key -eq 'defaultflows') { [void]$rows.Add([pscustomobject]@{ Flow = $a.properties.displayName; Environment = $default.Name; Owner = $a.properties.ownerId; LastModified = $a.properties.lastModifiedAt; Type = $a.type }) }
                    else { [void]$rows.Add([pscustomobject]@{ Kind = $kind; Name = $a.properties.displayName; Owner = $a.properties.ownerId; LastModified = $a.properties.lastModifiedAt }) }
                }
            }
            return @($rows)
        }
        '^rulesets$' {
            # One rule set for each kind of group rule in use (finding 3.7); the Rule-set types configured number lists the kinds.
            $grouped = @($envs | Where-Object { $_.GroupId }).Count
            $types = @('AdminDigest', 'CopilotAuth', 'FlowAutomationRestrictions', 'Lifecycle', 'Sharing', 'SolutionChecker')
            $i = 0
            return @($types | ForEach-Object { $i++; [pscustomobject]@{ RuleSetId = ('e2f3a4b5-0007-4000-8000-{0:D12}' -f $i); Type = $_; Environments = $grouped; LastModified = ($script:SampleNow.Date.AddDays(-30 * $i).ToString('yyyy-MM-dd') + 'T00:00:00Z') } })
        }
        '^solchecker$' { return @($envs | Where-Object { $_.IsManaged -and -not $_.GroupId } | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Enforcement = 'None' } }) }
        '^sec\.' {
            $col = switch ($Key) { 'sec.firewall' { 'IpFirewall' } 'sec.cookie' { 'CookieBinding' } 'sec.csp' { 'ContentSecurityPolicy' } 'sec.session' { 'SessionTimeout' } 'sec.sasip' { 'SasIpRule' } 'sec.saslog' { 'SasCallLogging' } }
            $value = switch ($Key) { 'sec.csp' { 'Not enforced' } 'sec.session' { 'Set' } 'sec.firewall' { 'Off' } default { 'On' } }
            return @($envs | Where-Object { $_.Type -eq 'Production' -and $_.DataverseId } | ForEach-Object { $o = [ordered]@{ Environment = $_.Name; Managed = $(if ($_.IsManaged) { 'Yes' } else { 'No' }) }; $o[$col] = $value; [pscustomobject]$o })
        }
        '^orphans' {
            $kind = if ($Key -match '\.(\w+)$') { switch ($Matches[1]) { 'apps' { 'App' } 'flows' { 'Flow' } 'agents' { 'Agent' } } } else { '' }
            $byId = @{}; foreach ($e in $envs) { $byId[$e.Id] = $e.Name }
            return @($S.Orphans | Where-Object { -not $kind -or $_.Kind -eq $kind } | ForEach-Object { [pscustomobject]@{ Kind = $_.Kind; Name = $_.Name; Environment = $byId[$_.Env]; Owner = $_.Owner; Reason = $(if ($_.Disabled) { 'Owner account disabled' } else { 'Owner not found (deleted)' }) } })
        }
        '^httpflows$' {
            $rows = @(@('Permit Webhook Receiver', 1, 'On', 'Anyone'), @('Outage Alert Intake', 5, 'On', 'Anyone'), @('Meter Event Collector', 4, 'On', 'Anyone'), @('Contractor Check-in', 2, 'On', 'Anyone'), @('Weather Feed Receiver', 4, 'On', 'Anyone'), @('Vendor Invoice Hook', 6, 'Suspended', 'Anyone'), @('IoT Gateway Callback', 4, 'On', 'Anyone'), @('Teams Approval Callback', 1, 'On', 'Restricted'), @('Billing Notification Hook', 5, 'On', 'Restricted'))
            return @($rows | ForEach-Object { [pscustomobject]@{ Flow = $_[0]; Environment = $envs[[Math]::Min($_[1], $envs.Count) - 1].Name; State = $_[2]; WhoCanTrigger = $_[3] } })
        }
        '^deprecated$' {
            return @(@('App', 'Old Meter Survey', 2, 'Office 365 Groups (deprecated)'), @('App', 'Vendor Scorecard', 2, 'Yammer (deprecated)'), @('Flow', 'Notify On Permit Change', 2, 'Yammer (deprecated)'), @('Flow', 'Sync Vendor List', 2, 'Office 365 Groups (deprecated)'), @('Flow', 'Weekly Outage Digest', 5, 'Text Analytics (deprecated)'), @('App', 'Crew Timesheet', 4, 'Office 365 Groups (deprecated)') | ForEach-Object { [pscustomobject]@{ Kind = $_[0]; Name = $_[1]; Environment = $envs[$_[2] - 1].Name; Connector = $_[3] } })
        }
        '^topagents$' { return @($S.CreditRows | Select-Object -First 15) }
        '^idleagents$' { return @($ag | Where-Object { $_.LastPublished -and -not $S.Credits.ContainsKey($_.Id.ToLower()) } | ForEach-Object { [pscustomobject]@{ Agent = $_.Agent; Environment = $_.Environment; Owner = $_.Owner; Channels = $_.Channels; LastPublished = $_.LastPublished; Auth = $_.Auth } }) }
        '^topflows$' { return @($S.FlowRows | Select-Object -First 15) }
        default { return @() }
    }
}

# ------------------------------------------------------------------ usage, credits, flows, data policies and the API log
$sampleAppNames = 'Outage Report Form;Meter Read Capture;Field Inspection;Safety Observation;Permit Tracker;Vendor Onboarding;Invoice Approval;Fleet Check-out;Leak Survey;Substation Walkdown;Crew Timesheet;Hazard Reporting;Customer Visit Log;Equipment Request;Training Sign-in;Contractor Badge Request;Asset Tag Lookup;Damage Assessment;Work Order Viewer;Vegetation Inspection;Pole Inspection;Meter Exchange Planner;Safety Moment Library;Incident Report;Shift Handover;Lockout Tagout Checklist;Environmental Sampling;Gas Leak Follow-up;Billing Adjustment Request;Rate Case Tracker;Outage Map Editor;Storm Response Board;Capital Project Intake;Budget Tracker;Travel Request;Parking Permit;Visitor Registration;Training Catalog;Policy Acknowledgement;IT Request Portal;Mobile Device Inventory;Warehouse Pick List;Spare Parts Lookup;Inspection Photo Upload;Easement Tracker'.Split(';')
$sampleFlowNames = 'Daily Meter Sync;Outage Notification Fan-out;Invoice Intake;Permit Status Digest;Crew Schedule Publisher;Work Order Router;Safety Observation Alerts;Vendor Onboarding Approval;Timesheet Reminder;Training Completion Tracker;Hazard Report Escalation;Leak Survey Upload;Storm Response Roster;Weekly KPI Snapshot;Customer Complaint Intake;Billing Adjustment Approval;Equipment Calibration Reminder;Contractor Badge Expiry;Substation Alarm Digest;Fleet Maintenance Due;Inspection Photo Archive;Rate Case Document Sync;Budget Variance Alert;Policy Acknowledgement Reminder;Vacation Calendar Sync;New Hire Provisioning;Meeting Notes Summary;Standup Reminder;Lunch Poll Results;Old Inventory Export'.Split(';')

function Add-SampleUsage {
    param($S)
    $envs = @($S.Envs)
    $prodLike = @(1, 4, 5, 6, 9, 7) | Where-Object { $_ -le $envs.Count }
    $owners = @(6, 8, 9, 10, 4, 2, 7, 3) | ForEach-Object { Get-SamplePersonId $_ }
    $envOf = { param($i) $envs[$prodLike[$i % $prodLike.Count] - 1].Name }
    $ownerOf = { param($i) $owners[$i % $owners.Count] }
    $day = { param($back) $script:SampleNow.Date.AddDays(-$back).ToString('yyyy-MM-dd') + 'T00:00:00Z' }
    # Apps: the most used, the widest shared and the unused ones.
    $top = @(0..14 | ForEach-Object { [pscustomobject]@{ Name = $sampleAppNames[$_]; Environment = (& $envOf $_); Owner = (& $ownerOf $_); Users30d = (412 - 27 * $_); OpenRecommendations = (1 + ($_ % 3)) } })
    Add-UsageList 'TopUsedAssets' 'Most-used assets that also have open recommendations (unique users, last 30 days)' 'Source: Advisor resources (resourceUsage). Only assets named in a recommendation appear, so this ranks what to fix first, not every popular app.' $top -Metric 'Users30d' -Group 'top'
    $reach = @(0..14 | ForEach-Object { $i = $_; [pscustomobject]@{ App = $sampleAppNames[($i * 2) % 45]; Environment = (& $envOf $i); Owner = (& $ownerOf $i); SharedUsers = [int](1150 - 71 * $i); SharedGroups = (1 + ($i % 4)); PremiumConnectors = ($i % 3); CustomConnectors = $(if ($i % 5 -eq 0) { 1 } else { 0 }); LastModified = (& $day (20 + 41 * $i)) } })
    Add-UsageList 'TopSharedApps' 'Apps with the widest sharing (reach, not usage)' 'Source: admin apps API (sharedUsersCount, sharedGroupsCount). Sharing shows potential audience; pair with Advisor usage.' $reach -Metric 'SharedUsers' -Group 'top'
    $suffix = @('', ' v2', ' (old)', ' copy')
    $unused = @(0..63 | ForEach-Object { $i = $_; [pscustomobject]@{ Name = ($sampleAppNames[$i % 45] + $suffix[[Math]::Floor($i / 45) + ($i % 2)]); Environment = (& $envOf ($i + 3)); Owner = (& $ownerOf ($i + 1)); LastAccessed = (& $day (65 + 5 * $i)); LastModified = (& $day (120 + 9 * $i)); Users30d = 0; Recommendation = 'Unused for 60 days: quarantine, notify the owner, then delete' } })
    Add-UsageList 'UnusedApps' 'Apps not used (Advisor: unused in the last 60 days, managed environments)' 'Source: Advisor recommendation; quarantine, notify the owner, then delete.' $unused -Group 'unused'
    $siteEnv = $envs[0].Name
    Add-UsageList 'UnusedSites' 'Power Pages sites with no traffic (Advisor: last 30 days)' 'Source: Advisor recommendation; shut down sites nobody visits.' @([pscustomobject]@{ Name = 'Safety Hub'; Environment = $envs[4].Name; Owner = (Get-SamplePersonId 10); LastAccessed = (& $day 71); LastModified = (& $day 240); Recommendation = 'No traffic in 30 days: shut the site down' }) -Group 'unused'
    # Agents: credits for most of the published agents, none for the rest.
    $pub = @($S.Agents | Where-Object { $_.LastPublished } | Sort-Object Id)
    $rows = New-Object System.Collections.ArrayList
    for ($k = 0; $k -lt $pub.Count; $k++) {
        if ($k % 4 -eq 3) { continue }
        $c = [Math]::Round(3200 * [Math]::Pow(0.86, $rows.Count), 0)
        $S.Credits[$pub[$k].Id.ToLower()] = $c
        $script:AgentCredits[$pub[$k].Id.ToLower()] = [pscustomobject]@{ Consumed = $c }
        [void]$rows.Add([pscustomobject]@{ Agent = $pub[$k].Agent; Environment = $pub[$k].Environment; Owner = $pub[$k].Owner; CreditsConsumed = $c; Unit = 'Copilot Credits'; Feature = $(if ($k % 3 -eq 0) { 'Generative answers' } else { 'Agent actions' }); Product = 'Microsoft Copilot Studio' })
    }
    $S.CreditRows = @($rows)
    Add-UsageList 'TopAgents' 'Agents consuming the most Copilot credits (last 30 days)' 'Source: entitlement consumption (insights), joined to the agent inventory by resource ID.' @($rows | Select-Object -First 15) -Metric 'CreditsConsumed' -Group 'top'
    $idle = @($pub | Where-Object { -not $S.Credits.ContainsKey($_.Id.ToLower()) } | ForEach-Object { [pscustomobject]@{ Agent = $_.Agent; Environment = $_.Environment; Owner = $_.Owner; Channels = $_.Channels; LastPublished = $_.LastPublished; Auth = $_.Auth } })
    Add-UsageList 'UnusedAgents' 'Published agents with no Copilot credit consumption (last 30 days)' 'Source: inventory (published) compared with entitlement consumption. No consumption can also mean usage covered by a license that is not metered here.' $idle -Group 'unused'
    # Flows: a sample of 100 of the cloud flows.
    $triggers = @('Recurrence', 'Manual', 'SharePoint item created or modified', 'Email received', 'Dataverse row changed')
    $fl = @(0..29 | ForEach-Object { $i = $_; [pscustomobject]@{ Flow = $sampleFlowNames[$i]; Environment = (& $envOf $i); Owner = (& $ownerOf ($i + 2)); Trigger = $triggers[$i % 5]; Runs = [int][Math]::Round(4812 * [Math]::Pow(0.82, $i)); Failed = ($i % 7); LastRun = (& $day (1 + $i % 9)); LastModified = (& $day (30 + 23 * $i)) } })
    $S.FlowRows = $fl
    Add-UsageList 'TopFlows' 'Flows with the most runs (last 30 days, sample of 100 of 386)' 'Source: flow runs API for a sample of Dataverse-backed cloud flows (most recently modified first). Run counts come from the first page of run history, so very busy flows are understated.' @($fl | Select-Object -First 15 | Select-Object Flow, Environment, Owner, Trigger, Runs, Failed, LastRun, LastModified) -Metric 'Runs' -Group 'top'
    $idleFlows = @(0..13 | ForEach-Object { $i = $_; [pscustomobject]@{ Flow = ('Unused ' + $sampleFlowNames[($i * 2) % 30]); Environment = (& $envOf ($i + 1)); Owner = (& $ownerOf $i); Trigger = $triggers[$i % 5]; LastRun = ''; LastModified = (& $day (200 + 31 * $i)) } })
    Add-UsageList 'UnusedFlows' 'Flows with no runs (last 30 days, sample)' 'Source: flow runs API. Zero runs can also mean the flow is off or only triggered rarely.' $idleFlows -Group 'unused'
}

# Policies written as the BAP governance API returns them (classic data policies and advanced connector policies), then turned into the model by the script's own code.
function New-SampleConnectorGroup { param([string]$Class, [string[]]$Ids) [pscustomobject]@{ classification = $Class; connectors = @($Ids | ForEach-Object { [pscustomobject]@{ id = "/providers/Microsoft.PowerApps/apis/$_"; name = $_; type = 'x' } }) } }
function New-SampleDataPolicy {
    param([string]$Name, [string]$Scope, [string[]]$EnvIds = @(), [string]$Default = 'General', $Groups = @())
    [pscustomobject]@{ name = ('pol-' + ($Name -replace '\W', '').ToLower()); properties = [pscustomobject]([ordered]@{ displayName = $Name; environmentType = $Scope; defaultConnectorsClassification = $Default; environments = @($EnvIds | ForEach-Object { [pscustomobject]@{ name = $_ } }); connectorGroups = @($Groups) }) }
}
function New-SampleAcp {
    param([string]$Id, [string]$Name, [object[]]$Allowed)
    [pscustomobject]@{ id = $Id; name = $Name; lastModified = '2026-02-02T00:00:00Z'; ruleSets = @([pscustomobject]@{ id = 'ConnectorManagement'; version = '1.0'; inputs = [pscustomobject]@{ AllowedConnectorList = @($Allowed) } }) }
}
function New-SampleAllowed {
    param([string]$Connector, [string]$Mode = 'AllAllowed', [string[]]$Actions = @())
    $o = [ordered]@{ AllowedConnector = "/providers/Microsoft.PowerApps/apis/$Connector"; AllowedActionsMode = $Mode; AllowedConnectionTypesMode = 'AllAllowed' }
    if ($Actions.Count -gt 0) { $o.AllowedActions = $Actions }
    [pscustomobject]$o
}
function Get-SamplePolicyModel {
    param($S)
    $envs = @($S.Envs)
    $envMap = @{}
    foreach ($e in $envs) { $envMap[$e.Id] = $e }
    $catalog = @{}
    foreach ($c in @(Get-SampleConnectorCatalog)) { $catalog[$c.Id] = [pscustomobject]@{ ConnectorId = $c.Id; Publisher = $c.Publisher; Tier = $c.Tier; Deprecated = $c.Deprecated; Name = $c.Name } }
    $except = @($envs | Where-Object { $_.Name -in @('Grid Analytics Dev', 'Procurement Trial') } | ForEach-Object { $_.Id })
    $default = @($envs | Where-Object { $_.Type -eq 'Default' })[0]
    $g1 = $envs[0].GroupId; $g2 = @($envs | Where-Object { $_.Name -eq 'Finance Prod' })[0].GroupId
    $dps = @(
        (New-SampleDataPolicy 'Tenant baseline' 'ExceptEnvironments' $except 'General' @((New-SampleConnectorGroup 'Confidential' @('shared_sharepointonline', 'shared_office365', 'shared_sql', 'shared_teams', 'shared_commondataserviceforapps', 'shared_excelonlinebusiness', 'shared_onedriveforbusiness', 'shared_approvals', 'shared_office365users')), (New-SampleConnectorGroup 'Blocked' @('shared_dropbox', 'shared_twitter', 'shared_yammer')), (New-SampleConnectorGroup 'General' @('shared_gmail', 'shared_servicenow', 'shared_azureblob', 'shared_planner', 'shared_smtp'))))
        (New-SampleDataPolicy 'Default environment lockdown' 'OnlyEnvironments' @("Default-$sampleTenantGuid") 'Blocked' @((New-SampleConnectorGroup 'Confidential' @('shared_sharepointonline', 'shared_office365', 'shared_teams', 'shared_office365users', 'shared_approvals'))))
    )
    $prodAllowed = @((New-SampleAllowed 'shared_sharepointonline' 'SomeAllowed' @('GetItem', 'CreateItem')), (New-SampleAllowed 'shared_office365'), (New-SampleAllowed 'shared_teams'), (New-SampleAllowed 'shared_commondataserviceforapps'), (New-SampleAllowed 'shared_excelonlinebusiness'), (New-SampleAllowed 'shared_onedriveforbusiness'), (New-SampleAllowed 'shared_approvals'), (New-SampleAllowed 'shared_office365users'), (New-SampleAllowed 'shared_sql'), (New-SampleAllowed 'shared_servicenow'), (New-SampleAllowed 'shared_azureblob'), (New-SampleAllowed 'shared_planner'))
    $financeAllowed = @((New-SampleAllowed 'shared_sql'), (New-SampleAllowed 'shared_excelonlinebusiness'), (New-SampleAllowed 'shared_sharepointonline'), (New-SampleAllowed 'shared_office365'), (New-SampleAllowed 'shared_commondataserviceforapps'), (New-SampleAllowed 'shared_approvals'), (New-SampleAllowed 'shared_onedriveforbusiness'), (New-SampleAllowed 'shared_office365users'), (New-SampleAllowed 'shared_teams'))
    $acps = @(
        (New-SampleAcp 'acp-1' 'Prod zone ACP' $prodAllowed)
        (New-SampleAcp 'acp-2' 'Finance ACP' $financeAllowed)
    )
    $assign = @([pscustomobject]@{ policyId = 'acp-1'; resourceId = $g1; resourceType = 'EnvironmentGroup'; ruleSetCount = 1 }, [pscustomobject]@{ policyId = 'acp-2'; resourceId = $g2; resourceType = 'EnvironmentGroup'; ruleSetCount = 1 })
    return ConvertTo-PolicyModel -ClassicRows $dps -AcpRows $acps -AssignmentRows $assign -EnvMap $envMap -Catalog $catalog -GroupNames @{ $g1 = 'Prod zone'; $g2 = 'Finance zone' }
}

# The API log of a run: a table of the calls of the first steps and, for each Dataverse environment, the calls of the Dataverse steps. A refused call has the status and
# message the service gives; the Not verified findings of the run name these calls.
function Add-SampleApiLog {
    param($S)
    $rid = { param($i) [Guid]::new([Security.Cryptography.MD5]::HashData([Text.Encoding]::UTF8.GetBytes("sample-request-$i"))).ToString() }
    $n = 0
    $add = { param($name, $method, $uri, $status, $rows, $err) $script:__n++; $ms = 90 + (($script:__n * 137) % 1900); Add-ApiLog $name $method $uri $status ($status -lt 400) $ms $rows $err (& $rid $script:__n) }
    $script:__n = 0
    $nApps = 0; $nFlows = 0; foreach ($e in @($S.Envs)) { $nApps += $e.Apps; $nFlows += $e.Flows }
    $pp = 'https://api.powerplatform.com'; $bap = 'https://api.bap.microsoft.com'; $graph = 'https://graph.microsoft.com'
    $forbidden = 'Authorization_RequestDenied: Insufficient privileges to complete the operation.'
    $calls = @(
        @('Inventory: environments', 'POST', "$pp/resourcequery/resources/query", 200, @($S.Envs).Count, '')
        @('Inventory: apps', 'POST', "$pp/resourcequery/resources/query", 200, $nApps, '')
        @('Inventory: flows', 'POST', "$pp/resourcequery/resources/query", 200, $nFlows, '')
        @('Inventory: agents', 'POST', "$pp/resourcequery/resources/query", 200, @($S.Agents).Count, '')
        @('Inventory: Power Pages sites', 'POST', "$pp/resourcequery/resources/query", 200, 3, '')
        @('Inventory: connectors', 'GET', "$pp/powerapps/connectors", 200, 1180, '')
        @('Environment management: list', 'GET', "$pp/environmentmanagement/environments", 200, @($S.Envs).Count, '')
        @('Environment groups', 'GET', "$pp/environmentmanagement/environmentGroups", 200, 2, '')
        @('Governance: rule sets', 'GET', "$pp/governance/ruleSets", 200, 6, '')
        @('BAP: list tenant settings', 'POST', "$bap/providers/Microsoft.BusinessAppPlatform/listtenantsettings", 200, 1, '')
        @('BAP: data policies', 'GET', "$bap/providers/PowerPlatform.Governance/v1/policies", 200, 2, '')
        @('BAP: advanced connector policies', 'GET', "$bap/providers/PowerPlatform.Governance/v2/advancedConnectorPolicies", 200, 2, '')
        @('BAP: tenant isolation', 'GET', "$bap/providers/PowerPlatform.Governance/v1/tenantIsolationPolicies", 200, 1, '')
        @('Advisor: recommendations', 'GET', "$pp/advisor/recommendations", 200, 5, '')
        @('Licensing: tenant capacity', 'GET', "$pp/licensing/tenantCapacity", 200, 3, '')
        @('Licensing: billing policies', 'GET', "$pp/licensing/billingPolicies", 200, 2, '')
        @('Insights: credit consumption', 'GET', "$pp/insights/consumption", 200, 41, '')
        @('Graph: role assignments (Global Administrator)', 'GET', "$graph/v1.0/roleManagement/directory/roleAssignments", 200, (7 + $S.Age), '')
        @('Graph: role assignments (Power Platform Administrator)', 'GET', "$graph/v1.0/roleManagement/directory/roleAssignments", 200, 4, '')
        @('Graph: role assignments (Dynamics 365 Administrator)', 'GET', "$graph/v1.0/roleManagement/directory/roleAssignments", 200, 1, '')
        @('Graph: conditional access policies', 'GET', "$graph/v1.0/identity/conditionalAccess/policies", 200, 9, '')
        @('Graph: directoryObjects/getByIds (owners)', 'POST', "$graph/v1.0/directoryObjects/getByIds", 200, 12, '')
        @('Graph: subscribed SKUs', 'GET', "$graph/v1.0/subscribedSkus", 200, 14, '')
        @('Graph: Copilot Cloud Policy settings', 'GET', "$graph/beta/copilot/admin/policySettings", 200, 4, '')
        @('Graph: Copilot spending policies', 'GET', "$graph/beta/copilot/costManagement/spendingPolicies", 200, 3, '')
        @('Graph: Copilot limited mode', 'GET', "$graph/v1.0/copilot/admin/settings/limitedMode", 403, 0, $forbidden)
        @('Graph: Copilot enhanced personalization', 'GET', "$graph/beta/copilot/settings/people/enhancedpersonalization", 403, 0, $forbidden)
        @('Graph: Copilot agent catalog', 'GET', "$graph/v1.0/copilot/admin/catalog/packages", 403, 0, $forbidden)
        @('Graph: Copilot credit balance', 'GET', "$graph/beta/copilot/costManagement/getTenantCreditBalance", 403, 0, $forbidden)
    )
    # Each line above is one call of six values (a line with a single array is unrolled by PowerShell), so the list is read six at a time.
    for ($i = 0; $i -lt $calls.Count; $i += 6) { & $add $calls[$i] $calls[$i + 1] $calls[$i + 2] $calls[$i + 3] $calls[$i + 4] $calls[$i + 5] }
    # Dataverse: one organization record and seven reads for each environment that has a Dataverse URL. The signed-in user holds no security role in nine of them, so the
    # application user and column security reads are refused there (the Not verified findings that say so).
    $refused = @('Grid Analytics Dev', 'Marcus Webb''s Environment', 'Procurement Trial', 'Safety Training Sandbox', 'Contoso Dev', 'Pipelines Host', 'Contoso Energy (default)', 'Contoso Sandbox', 'Finance Prod')
    foreach ($e in @($S.Envs | Where-Object { $_.Url })) {
        & $add "Dataverse: organization ($($e.Name))" 'GET' "$($e.Url)/api/data/v9.2/organizations" 200 1 ''
        foreach ($r in @('systemusers', 'teams', 'roles', 'businessunits', 'conversationtranscripts')) { & $add "Dataverse: $r ($($e.Name))" 'GET' "$($e.Url)/api/data/v9.2/$r" 200 (3 + ($script:__n % 40)) '' }
        foreach ($r in @(@('application users', 'systemusers'), @('column security profiles', 'fieldsecurityprofiles'))) {
            if ($refused -contains $e.Name) { & $add "Dataverse: $($r[0]) ($($e.Name))" 'GET' "$($e.Url)/api/data/v9.2/$($r[1])" 403 0 'The caller has no security role in this environment.' }
            else { & $add "Dataverse: $($r[0]) ($($e.Name))" 'GET' "$($e.Url)/api/data/v9.2/$($r[1])" 200 (1 + ($script:__n % 12)) '' }
        }
    }
}

# What an earlier run said: Id|Title|Status 30 days before the latest run|Status 60 days before|Value that goes with that status. The same findings, rated worse, show up as
# changes in the drift report.
function Get-SampleHistory {
    $rows = @'
2.4|Trial environment creation limited to admins|F|F|Any user can create trial environments
2.4|Developer environment creation limited to admins|F|F|Any user can create developer environments
5.1|Conditional Access blocks legacy authentication|F|F|No enabled policy blocks legacy authentication clients
6.1|Interactive System Administrators per environment|W|F|
7.1|Environment group rule: Sharing|W|W|No rule set of this type
14.1|Copilot Studio conversation audit logging enabled|F|F|Conversation audit logging is off in production and sandbox environments
15.3|Dataverse capacity (database, file, log)|F|W|
'@
    $h = @{}
    foreach ($line in ($rows -split "`r?`n" | Where-Object { $_.Trim() })) { $p = $line.Split('|'); $h["$($p[0])|$($p[1])"] = @($p[2], $p[3], $p[4]) }
    return $h
}

# ------------------------------------------------------------------ the findings of a run
function Get-SampleDefaultSource {
    param([string]$Id)
    $t = [int]($Id.Split('.')[0])
    if ($t -in 2, 4) { return 'api.bap.microsoft.com' }
    if ($t -eq 5) { return 'graph.microsoft.com (Microsoft Graph)' }
    if ($t -in 6, 12, 14) { return 'Dataverse (per environment)' }
    if ($t -in 15, 16) { return 'api.powerplatform.com licensing' }
    return 'api.powerplatform.com resourcequery'
}

function Add-SampleFindings {
    param($S, $Token)
    $story = @(Get-SampleStory)
    $csv = @(Import-Csv -LiteralPath $checkTablePath -Encoding UTF8)
    $entries = Get-SampleEntry
    $history = Get-SampleHistory
    # Checks that this run does not have: the script adds two itself (the accepted risks and the KPIs), two need -UseAdminModules, and five are raised only when a whole read
    # failed or found nothing.
    $leaveOut = @('1.5|Exception register (accepted risks)', '14.8|Governance KPIs (this run)', '2.3|Microsoft 365 Copilot admin settings', '2.3|Microsoft 365 Copilot Cloud Policy settings', '2.3|Microsoft 365 Copilot in Teams meetings and calls (policies)', '15.7|Self-service purchase policy (MSCommerce)', '18.1|Advisor usage data', '18.9|Usage versus licensing recommendations', '18.10|Dormant asset summary')
    $word = @{ P = 'Pass'; F = 'Fail'; W = 'Warning'; I = 'Info'; N = 'Unavailable' }
    $usedStory = New-Object System.Collections.Generic.HashSet[object]
    $defaults = 0; $storyCount = 0
    foreach ($c in $csv) {
        $key = "$($c.Id)|$($c.Check)"
        if ($leaveOut -contains $key) { continue }
        $e = $entries[$key]
        $rows = @($story | Where-Object { ($_.Id -eq $c.Id -or $_.Check -like 'Orphaned *') -and $c.Check.StartsWith($_.Check, [StringComparison]::OrdinalIgnoreCase) })
        if ($rows.Count -eq 0) {
            if ($c.Check -match '`<') { Write-Warning "No story row for '$key', so it is left out."; continue }
            $informational = [bool]($e -and $e.Rated -match '^Informational')
            $rows = @([pscustomobject]@{ Id = $c.Id; Check = $c.Check; Title = ''; S = $(if ($informational) { 'I' } else { 'P' }); Sev = ''; Value = $(if ($informational) { 'Informational' } else { 'Meets the recommendation' }); Detail = ''; Ev = ''; Also = ''; Conf = ''; Src = '' })
            $defaults++
        }
        foreach ($r in $rows) {
            [void]$usedStory.Add($r)
            $storyCount++
            $id = $r.Id
            $title = if ($r.Title) { $r.Title } else { $c.Check }
            # The Spend and capacity steps ran against the made-up answers, so what they said about them is the finding: the text is the real wording and agrees with the Spend page.
            $real = $null
            if ($S.SpendFindings) { $real = $S.SpendFindings["$id|$title"] }
            if ($real) {
                $rp = @{ Id = $real.Id; Title = $real.Title; Status = $real.Status; Value = $real.Value; Detail = $real.Detail; Recommendation = $real.Recommendation; Source = $real.Source; Severity = $real.Severity }
                if (@($real.Evidence).Count -gt 0) { $rp.Evidence = @($real.Evidence) }
                if (@($real.AlsoCovers).Count -gt 0) { $rp.AlsoCovers = @($real.AlsoCovers) }
                if ($real.Confidence -in 'Configuration', 'Sample', 'Heuristic') { $rp.Confidence = $real.Confidence }
                Add-Finding @rp
                continue
            }
            $letter = $r.S
            $value = Expand-SampleToken $r.Value $Token
            $h = $history["$id|$title"]
            if ($S.Age -ge 1 -and $h) {
                $was = $h[[Math]::Min($S.Age, 2) - 1]
                if ($was -ne $letter -and $h[2]) { $value = Expand-SampleToken $h[2] $Token }
                $letter = $was
            }
            $sev = $r.Sev
            if (-not $sev -and $e -and $e.Rated -match '^(Critical|High|Medium|Low)\b') { $sev = $Matches[1] }
            $src = Expand-SampleToken $r.Src $Token
            if (-not $src) { $src = Get-SampleDefaultSource $id }
            $also = @(if ($r.Also) { $r.Also.Split(';') })
            if ($letter -eq 'N') {
                $result = [pscustomobject]@{ Ok = $false; Status = [int]$r.Value; Error = (Expand-SampleToken $r.Detail $Token) }
                $p = @{ Id = $id; Title = $title; ApiResult = $result; Source = $src }
                if ($sev) { $p.Severity = $sev }
                if ($also.Count) { $p.AlsoCovers = $also }
                Add-Unavailable @p
                continue
            }
            $rec = ''
            if ($e -and $letter -in 'F', 'W') { $rec = $e.Do }
            elseif ($e -and $letter -eq 'I' -and $e.Do -and $e.Do -notmatch '^No action') { $rec = $e.Do }
            if ($r.Rec -and $letter -eq 'I') { $rec = $r.Rec }
            $p = @{ Id = $id; Title = $title; Status = $word[$letter]; Value = $value; Detail = (Expand-SampleToken $r.Detail $Token); Recommendation = $rec; Source = $src }
            if ($sev) { $p.Severity = $sev }
            $ev = @(if ($r.Ev) { Get-SampleEvidence $r.Ev $S })
            if ($ev.Count -gt 0) { $p.Evidence = $ev }
            if ($also.Count) { $p.AlsoCovers = $also }
            if ($r.Conf) { $p.Confidence = $r.Conf }
            elseif ($title -match '\(heuristic\)') { $p.Confidence = 'Heuristic' }
            if ($r.Conf -eq 'Sample') { $p.Coverage = (Get-CoverageNote 'flow-runs') }
            Add-Finding @p
        }
    }
    $left = @($story | Where-Object { -not $usedStory.Contains($_) })
    foreach ($r in $left) { Write-Warning "A row of the story matches no check in docs\check-reference.csv: $($r.Id) $($r.Check)" }
    return [pscustomobject]@{ Story = $storyCount - $defaults; Default = $defaults; Unmatched = $left.Count }
}

# The accepted risks: an exceptions file in the work folder, read and applied by the script's own code. One row is active, one expires soon, one is due for a review and one
# expired (so its finding is open again).
function Add-SampleAcceptedRisk {
    $rows = @(
        [pscustomobject]@{ Id = '9.1'; Title = 'Agents that do not ask users to sign in up front'; Reason = 'The public outage FAQ agent returns published content only, and it asks for sign-in when a topic needs it.'; Owner = 'marcus.webb@contoso.example'; ApprovedBy = 'Contoso CISO'; Approved = '2026-09-14'; Reviewed = '2026-11-20'; Expires = '2027-03-31' }
        [pscustomobject]@{ Id = '3.1'; Title = 'Default environment hardening'; Reason = 'Approved legacy apps stay in the default environment until the migration ends.'; Owner = 'priya.nair@contoso.example'; ApprovedBy = 'Contoso CISO'; Approved = '2026-10-01'; Reviewed = ''; Expires = '2026-12-31' }
        [pscustomobject]@{ Id = '4.6'; Title = 'HTTP connector blocked or endpoint-filtered'; Reason = 'The SCADA gateway integration needs the HTTP connector until endpoint filtering is in place.'; Owner = 'elena.petrova@contoso.example'; ApprovedBy = 'Contoso CISO'; Approved = '2026-08-20'; Reviewed = '2026-08-20'; Expires = '2027-02-28' }
        [pscustomobject]@{ Id = '7.4'; Title = 'Apps not modified for over 365 days'; Reason = 'The legacy apps stay for the audit trail and are archived after the audit closes.'; Owner = 'sofia.rossi@contoso.example'; ApprovedBy = 'Contoso CISO'; Approved = '2026-05-04'; Reviewed = '2026-08-03'; Expires = '2026-11-30' }
    )
    $rows | Export-Csv -LiteralPath $sampleExceptionsFile -Encoding UTF8
    $script:ExceptionRows = @(Read-ExceptionFile -Path $sampleExceptionsFile)
    $script:ExceptionsLoaded = $true
    Resolve-AcceptedRisk -Rows $script:ExceptionRows
    $script:Kpi['Accepted risks'] = @($script:Findings | Where-Object { $_.Status -eq 'Accepted' }).Count
    Add-ExceptionFinding -Rows $script:ExceptionRows
}

function Set-SampleKpi {
    param($S, $Token)
    $envs = @($S.Envs); $ag = @($S.Agents)
    $k = $script:Kpi
    $pub = @($ag | Where-Object { $_.LastPublished })
    $none = @($ag | Where-Object { $_.Auth -eq 'None' })
    $tenant = @($ag | Where-Object { $_.EntireTenant })
    # The capacity and credit numbers (Highest Dataverse capacity use %, Highest capacity use: ..., Environments drawing on the credit tenant pool) are set by the Spend collection steps that
    # Set-SampleSpendState runs, and Makers, Capacity over entitlement and Credits consumed are set by the page models when the report is written, so none is set here.
    $k['Environments'] = $envs.Count
    $k['Managed environments %'] = [int]$Token['envs.pct']
    $k['Environments in a group %'] = [int][Math]::Round(100 * [int]$Token['envs.grouped'] / $envs.Count)
    $k['Rule-set types configured'] = 6
    $k['Data policies'] = [int]$Token['dp']
    $k['Agents'] = $ag.Count
    $k['Agents (published)'] = $pub.Count
    $k['Agents (not published)'] = $ag.Count - $pub.Count
    $k['Agents with an Entra Agent ID'] = @($ag | Where-Object { $_.EntraAgentId }).Count
    $k['Unauthenticated agents'] = $none.Count
    $k['Unauthenticated agents (published)'] = @($none | Where-Object { $_.LastPublished }).Count
    $k['Agents shared with entire tenant'] = $tenant.Count
    $k['Agents shared with entire tenant (published)'] = @($tenant | Where-Object { $_.LastPublished }).Count
    $k['Agents using maker credentials'] = [int]$Token['agents.maker']
    $k['Agents using maker credentials (by agent ID)'] = [int]$Token['agents.maker']
    $k['Autonomous agents'] = 2
    $k['Apps'] = [int]$Token['apps']; $k['Flows'] = [int]$Token['flows']
    $k['Unused apps (Advisor, 60d)'] = [int]$Token['unusedapps']
    $k['Unused apps (distinct, Advisor 60d)'] = [int]$Token['unusedapps']
    $k['Apps in managed environments'] = [int]$Token['managedapps']
    $k['Orphaned assets'] = [int]$Token['orph.total']
    $k['Published agents with no credit use'] = [int]$Token['idleagents']
    $k['Flows with no runs (sample)'] = 14
    $k['Sites without traffic (30d)'] = 1
    $k['Sites without traffic (distinct, 30d)'] = 1
}

function Set-SampleCoverage {
    param($Token)
    $dv = [int]$Token['envs.dv']
    # The scan limits default to 0 (no limit), so every step covered everything except the flow run sample, which reads 100 of the cloud flows by design.
    $null = Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Scanned $dv -Total $dv -Cap 0 -Parameter 'MaxDataverseEnvironments' -StepWide 6>$null
    $null = Add-CoverageRecord -Key 'environment-settings' -Step 'Environment settings' -Scanned $dv -Total $dv -Cap 0 -Parameter 'MaxEnvironmentSettingsCalls' 6>$null
    $null = Add-CoverageRecord -Key 'credit-entitlements' -Step 'Copilot credit entitlements' -Scanned $dv -Total $dv -Cap 0 -Parameter 'MaxEntitlementEnvironments' 6>$null
    $null = Add-CoverageRecord -Key 'app-sharing' -Step 'App sharing counts' -Scanned ([int]$Token['envs'] - 2) -Total ([int]$Token['envs'] - 2) -Cap 0 -Parameter 'MaxAppSharingEnvironments' 6>$null
    $null = Add-CoverageRecord -Key 'flow-runs' -Step 'Flow run history' -Unit 'cloud flow' -Scanned 100 -Total ([int]$Token['cloudflows']) -Cap 100 -Parameter 'FlowRunSampleLimit' -Order 'The most recently modified flows come first.' -Action 'To read more of them, raise -FlowRunSampleLimit (each flow is one call).' 6>$null
}

# The number of cloud flows of the latest run, counted before the first run is written. The drift report notes a change of coverage whenever the total of a capped step differs between two
# runs, and the sample is not about that, so every run says the total of the latest one (the environments that came later hold a few flows more than the earlier runs had).
function Get-SampleCloudFlowTotal {
    Reset-SampleState
    $S = Get-SampleEstate -Age 0
    foreach ($e in $S.Envs) { $script:EnvMap[$e.Id.ToLower()] = $e }
    Add-SampleUsage $S
    Set-SampleSeed 7000
    $g = New-SampleEstateInventory $S 0
    Reset-SampleState
    return @($g.Flows | Where-Object { $_.type -eq 'microsoft.powerautomate/cloudflows' }).Count
}

# ------------------------------------------------------------------ one run
function Reset-SampleState {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Usage.Clear(); $script:Kpi.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:EnvFacts = @{}; $script:EnvMap = @{}; $script:OwnerLookupFailed = $false; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @()
    $script:CoverageRecords.Clear(); $script:CoverageGaps = @(); $script:AgentView = @(); $script:DeepAgentRows = @(); $script:AgentAccess = @{}; $script:OrphanedAssets = @(); $script:AgentCredits = @{}
    $script:StepCoverage = ''; $script:StepCoverageNotes = @{}; $script:StepConfidence = 'Configuration'
    $script:PolicyModel = $null; $script:RunGate = $null; $script:DriftModel = $null; $script:Executive = $null; $script:ExtraReports = [ordered]@{}; $script:OfficeFiles = [ordered]@{}
    $script:Inventory = $null; $script:AdvisorData = @{}
    # the state of the pages that need data of their own
    $script:OwnerState = @{}; $script:OwnerInfo = @{ Ran = $false; Checked = @{}; Apps = @{} }; $script:OwnerCandidates = @(); $script:AppReach = $null
    $script:AccessRows.Clear(); $script:AccessSource = @{}; $script:PeopleModel = $null; $script:DvTeams = @{}
    Initialize-SpendState
    $script:SampleRoutes.Clear()
}

# What the environment reads add to an environment beyond its risk signals: who created it, its purpose, the release channel, who holds its keys and the earliest backup. The system
# environment of Microsoft 365 Copilot Chat has no environment management read of its own, and two developer environments have no purpose written down, so those cells say Not read.
function Set-SampleEnvironmentFact {
    param($S)
    $purpose = @{
        'Contoso Production' = 'Production environment for the Contoso Energy solutions.'; 'Contoso Energy (default)' = 'The default environment that every licensed user can build in.'
        'Field Operations Prod' = 'Apps and agents for field crews and inspectors.'; 'Customer Care Prod' = 'Customer care agents and outage communications.'
        'Finance Prod' = 'Finance and procurement apps with restricted access.'; 'Contoso Sandbox' = 'Pre-production testing before release.'; 'Contoso Dev' = 'Developer sandbox for the platform team.'
        'Center of Excellence' = 'Center of Excellence starter kit and governance flows.'; 'Pipelines Host' = 'Host for Power Platform pipelines.'; 'Procurement Trial' = 'Trial of the procurement approval agent.'
        'Safety Training Sandbox' = 'Practice environment for the safety training team.'; 'Facilities Team Hub' = 'Dataverse for Teams environment of the facilities team.'
    }
    $people = @{}; foreach ($p in @($S.People)) { $people[$p.Id.ToLower()] = $p.Name }
    $iso = "yyyy-MM-dd'T'00:00:00'Z'"
    foreach ($e in @($S.Envs)) {
        if ($e.CreatedById) { Add-EnvFact $e.Id 'CreatedByInventory' $e.CreatedById }
        if ($e.DataverseId) {
            $days = if ($e.Retention -eq 'P28D') { 28 } else { 7 }
            Add-EnvFact $e.Id 'BackupsFrom' ($script:SampleNow.Date.AddDays(-$days).ToString($iso, [System.Globalization.CultureInfo]::InvariantCulture))
        }
        if ($e.Name -eq 'Microsoft 365 Copilot Chat') { continue }
        $props = [ordered]@{
            createdBy = [pscustomobject]@{ id = $e.CreatedById; displayName = [string]$people[([string]$e.CreatedById).ToLower()]; type = 'User' }
            createdTime = $e.CreatedAt; lastModifiedTime = $e.LastModifiedAt; updateCadence = [pscustomobject]@{ id = $(if ($e.Type -eq 'Production') { 'Moderate' } else { 'Frequent' }) }
            protectionStatus = [pscustomobject]@{ keyManagedBy = 'Microsoft' }
        }
        if ($purpose.ContainsKey($e.Name)) { $props['description'] = $purpose[$e.Name] }
        Add-BapEnvironmentFact ([pscustomobject]@{ name = $e.Id; properties = [pscustomobject]$props })
    }
}

function Initialize-SampleRun {
    param([int]$Age)
    Reset-SampleState
    $S = Get-SampleEstate -Age $Age
    foreach ($p in $S.People) { $script:OwnerNames[$p.Id.ToLower()] = $p.Name; $script:OwnerUpns[$p.Id.ToLower()] = $p.Upn }
    $script:OwnerNames[$sampleDeletedOwner] = '(deleted account a1111111)'
    foreach ($e in $S.Envs) { $script:EnvMap[$e.Id.ToLower()] = $e }
    foreach ($k in $S.Facts.Keys) { $script:EnvFacts[$k] = $S.Facts[$k] }
    $script:AgentView = @($S.Agents)
    $script:OrphanedAssets = @($S.Orphans)
    $byName = @{}; foreach ($a in $S.Agents) { $byName[$a.Agent] = $a.Id.ToLower() }
    $script:AgentAccess = @{}
    if ($byName['Meter Reading Support']) { $script:AgentAccess[$byName['Meter Reading Support']] = [pscustomobject]@{ MultiTenant = $true; SignInAsNeeded = $false; Published = $true } }
    foreach ($n in 'Billing Questions Agent', 'Customer FAQ Assistant') { if ($byName[$n]) { $script:AgentAccess[$byName[$n]] = [pscustomobject]@{ MultiTenant = $false; SignInAsNeeded = $true; Published = $true } } }
    $deep = @{}
    $newDeep = { param($n) [pscustomobject]@{ AgentId = $byName[$n]; Autonomous = $false; MakerCredentialTools = 0; DynamicHttpUrl = $false; HttpNodes = 0; McpActions = 0; Skills = 0; PublicSites = @(); ClassicPublicSource = $false; ModelKnowledge = $false; SecretComponents = $false; SharePointSites = @(); ContentModeration = '' } }
    foreach ($n in @($byName.Keys)) { $deep[$n] = & $newDeep $n }
    foreach ($n in 'Meter Reading Support', 'Work Order Assistant') { if ($deep[$n]) { $deep[$n].Autonomous = $true } }
    if ($deep['Procurement Copilot']) { $deep['Procurement Copilot'].DynamicHttpUrl = $true; $deep['Procurement Copilot'].HttpNodes = 1 }
    foreach ($n in 'Billing Questions Agent', 'Work Order Assistant', 'Hazard Report Intake', 'Substation Inspection Guide') { if ($deep[$n]) { $deep[$n].HttpNodes = 1 } }
    if ($deep['Field Safety Advisor']) { $deep['Field Safety Advisor'].McpActions = 1 }
    if ($deep['Hazard Report Intake']) { $deep['Hazard Report Intake'].Skills = 1 }
    foreach ($n in 'Rate Plan Explainer', 'Ask Marcus', 'Knowledge Base Trial', 'Load Data Q&A', 'Outage Status Assistant', 'Customer FAQ Assistant', 'Wellness Program FAQ', 'IT Helpdesk Agent') { if ($deep[$n]) { $deep[$n].PublicSites = @('docs.contoso.example') } }
    foreach ($n in 'Quick Answers', 'Ask Marcus') { if ($deep[$n]) { $deep[$n].ContentModeration = 'low' } }
    $published = @($S.Agents | Where-Object { $_.LastPublished } | Sort-Object Id | Select-Object -First 27)
    foreach ($a in $published) { $deep[$a.Agent].ModelKnowledge = $true }
    $script:DeepAgentRows = @($deep.Values)
    $S.Policy = Get-SamplePolicyModel $S
    $script:PolicyModel = $S.Policy
    Add-SampleUsage $S
    # the pages that need data of their own are filled before the numbers are counted, so a token such as {makers} is the same number as on the page
    Set-SampleEnvironmentFact $S
    Set-SampleEstateState $S $Age
    if ($Age -eq 0 -and $S.EstateStat.CloudFlows -ne $script:SampleCloudFlowTotal) { throw "The latest run has $($S.EstateStat.CloudFlows) cloud flows, but $($script:SampleCloudFlowTotal) were counted before the runs; Get-SampleCloudFlowTotal must build the inventory the way Set-SampleEstateState does." }
    $script:Usage['TopFlows'].Title = "Flows with the most runs (last 30 days, sample of 100 of $($script:SampleCloudFlowTotal))"
    Set-SampleSpendState $S $Age
    Set-SamplePeopleState $S $Age
    $token = Get-SampleToken $S
    Set-SampleCoverage $token
    Add-SampleApiLog $S
    $info = Add-SampleFindings $S $token
    if ($Age -eq 0) { Add-SampleAcceptedRisk }
    Set-SampleKpi $S $token
    $kv = ($script:Kpi.Keys | ForEach-Object { "$_=$($script:Kpi[$_])" }) -join '; '
    Add-Finding -Id '14.8' -Title 'Governance KPIs (this run)' -Status Info -Value $kv -Source 'derived from the checks above' -Recommendation 'Track these monthly: managed environment %, unauthenticated agents, orphaned assets, maker-credential agents, tenant-wide shared agents.'
    Add-Limitation 'Dataverse' 'The application user and column security reads were refused in 9 of 13 Dataverse environments (HTTP 403): the signed-in user holds no security role there. Findings 5.4 and 6.3 are Not verified.'
    Add-Limitation 'Usage' "Flow run history was read for 100 of $($token['cloudflows']) cloud flows (-FlowRunSampleLimit 100; most recently modified first)."
    if ($S.SpendStat -and $S.SpendStat.Ok) { Add-Limitation 'Usage' "Copilot credit consumption was read from the Copilot Credit usage report (public preview) because the entitlement insight call was refused (HTTP 403). It covers the complete UTC days from $($S.SpendStat.From) to $($S.SpendStat.To) and counts billed plus non-billed credits." }
    return [pscustomobject]@{ Estate = $S; Token = $token; Info = $info }
}

# ------------------------------------------------------------------ write the runs
# The drift page names the folder that holds the earlier runs; the sample shows a neutral one instead of the work folder of whoever generated it.
$script:RealGetDriftModel = ${function:Get-DriftModel}
function Get-DriftModel {
    param([string]$Dir, $Current)
    $m = & $script:RealGetDriftModel -Dir $Dir -Current $Current
    if ($m.Root) { $m.Root = 'C:\Reviews\Contoso Energy' }
    return $m
}

function Test-SampleLeak {
    param([string]$Root)
    $needles = @($sampleRepo, $WorkPath, $OutRoot, $env:USERPROFILE, $env:TEMP) | Where-Object { $_ -and $_.Length -ge 6 } | Select-Object -Unique
    $hits = New-Object System.Collections.ArrayList
    foreach ($f in @(Get-ChildItem -LiteralPath $Root -Recurse -File)) {
        $text = Get-SampleScanText $f
        if ($null -eq $text) { continue }
        foreach ($n in $needles) {
            if ($text.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or $text.IndexOf($n.Replace('\', '\\'), [StringComparison]::OrdinalIgnoreCase) -ge 0) { [void]$hits.Add("$($f.FullName.Substring($Root.Length + 1)) holds the path $n") }
        }
    }
    return @($hits)
}

# The text of a file the sample holds, for the scans below: the text files as they are and the XML inside a Word or PowerPoint file. Any other file (the screenshots) has none.
function Get-SampleScanText {
    param($File)
    $ext = $File.Extension.ToLowerInvariant()
    if ($ext -in '.html', '.csv', '.json', '.txt') { return [IO.File]::ReadAllText($File.FullName) }
    if ($ext -in '.docx', '.pptx') { return (Get-OfficeScanText -Path $File.FullName) }
    return $null
}

# The script writes "HTTP 403 Forbidden - <message>" itself, so the message of a made-up refusal must not start with the status name again ("HTTP 403 Forbidden - Forbidden - ..."): a real
# report never says it twice. This scans every file for the status name repeated right after the prefix, for every status name the script knows.
function Test-SampleRepeat {
    param([string]$Root)
    $names = @($HttpStatusNames.Values | ForEach-Object { [regex]::Escape([string]$_) } | Select-Object -Unique)
    $pattern = 'HTTP\s+\d{3}\s+(' + ($names -join '|') + ')\s+-\s+\1\b'
    $hits = New-Object System.Collections.ArrayList
    foreach ($f in @(Get-ChildItem -LiteralPath $Root -Recurse -File)) {
        $text = Get-SampleScanText $f
        if ($null -eq $text) { continue }
        $m = [regex]::Match($text, $pattern)
        if ($m.Success) { [void]$hits.Add("$($f.FullName.Substring($Root.Length + 1)) repeats the status name: $($m.Value)") }
    }
    return @($hits)
}

# The files this tool writes are replaced; screenshots, README.md and the old sample are left alone. A folder that holds data files from something else is refused.
$summaryFile = Join-Path $OutRoot 'run-summary.json'
$foreign = @(Get-ChildItem -LiteralPath $OutRoot -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.csv', '.json' })
if ($foreign.Count -gt 0) {
    $mine = $false
    if (Test-Path -LiteralPath $summaryFile -PathType Leaf) { try { $mine = ([string](Get-Content -LiteralPath $summaryFile -Raw | ConvertFrom-Json).Customer -eq $sampleCustomer) } catch { $mine = $false } }
    if (-not $mine) { throw "The folder '$OutRoot' holds CSV or JSON files that this tool did not write. Give it an empty folder, or one that holds an earlier sample report." }
}
if ((Get-ChildItem -LiteralPath $WorkPath -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin 'earlier-runs', 'exceptions.csv', 'x' }).Count -gt 0) { throw "The work folder '$WorkPath' holds files that this tool did not write." }
Get-ChildItem -LiteralPath $sampleHistory -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force

$sampleResult = $null
try {
    $script:SampleCloudFlowTotal = Get-SampleCloudFlowTotal
    for ($run = 1; $run -le $sampleRuns; $run++) {
        $age = $sampleRuns - $run
        $when = $sampleLatest.AddDays(-30 * $age)
        $script:SampleNow = $when
        $latest = ($age -eq 0)
        $dir = if ($latest) { $OutRoot } else { Join-Path $sampleHistory ('PPCS-Review-' + $when.ToString('yyyyMMdd-HHmmss')) }
        if ($latest) {
            foreach ($n in 'report.html', 'report.docx', 'report.pptx', 'executive-overview.html', 'drift-report.html') { Remove-Item -LiteralPath (Join-Path $OutRoot $n) -Force -ErrorAction SilentlyContinue }
            Get-ChildItem -LiteralPath $OutRoot -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.csv', '.json' } | Remove-Item -Force
            foreach ($d in 'evidence', 'partial') { Remove-Item -LiteralPath (Join-Path $OutRoot $d) -Recurse -Force -ErrorAction SilentlyContinue }
        }
        $script:RunDrift = $latest
        $script:Redaction.Active = ($latest -and $sampleRedact)
        $Format = if ($latest) { $sampleFormat } else { @('Html') }
        Write-Host ("Run {0} of {1}: {2:yyyy-MM-dd} -> {3}" -f $run, $sampleRuns, $when, $(if ($latest) { $OutRoot } else { 'work folder' }))
        $state = Initialize-SampleRun -Age $age
        $null = Write-Report -Dir $dir -Started $when 6>$null
        if ($latest) { $sampleResult = $state }
    }
    if ($sampleRedact -and $script:RedactionCheck -and -not $script:RedactionCheck.Passed) { throw 'The redaction check found values that survived in the sample (see the warnings above).' }
    $leaks = @(Test-SampleLeak -Root $OutRoot)
    if ($leaks.Count -gt 0) { throw ("The sample holds paths of this computer:`n  " + ($leaks -join "`n  ")) }
    $repeats = @(Test-SampleRepeat -Root $OutRoot)
    if ($repeats.Count -gt 0) { throw ("The sample repeats the status name after the HTTP prefix (the text of a made-up refusal must not start with it):`n  " + ($repeats -join "`n  ")) }
}
finally {
    if (-not $sampleKeepWork -and (Test-Path -LiteralPath $WorkPath)) { Remove-Item -LiteralPath $WorkPath -Recurse -Force -ErrorAction SilentlyContinue }
}

# ------------------------------------------------------------------ what was written
$files = @(Get-ChildItem -LiteralPath $OutRoot -Recurse -File)
$counts = Get-StatusCounts @($script:Findings)
$overall = Get-OverallStats
''
"Sample report written to $OutRoot"
"  tenant     : $sampleCustomer (made up), $($sampleResult.Token['envs']) environments, $($sampleResult.Token['agents']) agents, $($sampleResult.Token['apps']) apps, $($sampleResult.Token['flows']) flows"
"  findings   : $($script:Findings.Count) ($($counts.Fail) fail, $($counts.Warning) warning, $($counts.Pass) pass, $($counts.Info) info, $($counts.Unavailable) not verified, $($counts.Accepted) accepted)"
"  from story : $($sampleResult.Info.Story) rows of Get-SampleStory, $($sampleResult.Info.Default) checks from docs\check-reference.csv with the default text"
"  maturity   : $($overall.Score)% $($overall.Band.Name)$(if ($overall.Band.Capped) { ' (capped by a Critical gap)' })"
"  files      : $($files.Count), $([Math]::Round(($files | Measure-Object Length -Sum).Sum / 1MB, 1)) MB; open report.html first"
if ($sampleKeepWork) { "  work folder: $WorkPath" }
