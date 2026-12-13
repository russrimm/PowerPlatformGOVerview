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
    same whenever you run it), nothing is random, and the same folder comes out every time (apart from the PowerShell version in run-summary.json). Earlier runs of
    the same tenant are written first, into a work folder, so the drift report and the executive overview have history to show; the work folder is deleted at the end.

    Where to extend it: the state that the Estate, Spend and capacity, and People and access pages read is filled by Set-SampleEstateState, Set-SampleSpendState and
    Set-SamplePeopleState, one function each, called once per run just before the report is written. They are still empty: the pages exist in
    Invoke-PPCSReview.ps1, but a sample has none of them until each function fills the made-up data its model reads (see docs\sample-report\README.md).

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
$script:SampleNow = [datetime]'2026-12-08T10:00:00'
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

# The two functions that reach the network: nothing is ever sent, and every call answers with an empty list.
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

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
'@
    $keep = @(14, 12, 10)[[Math]::Min($Age, 2)]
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
        [pscustomobject]@{
            Agent = $p[0]; Id = ('c0000000-0000-4000-8000-{0:D12}' -f $i); EnvironmentId = $e.Id; Environment = $e.Name; Owner = $owner; CreatedIn = 'Copilot Studio'
            Harness = $harness[$p[4]]; Orchestration = $orch[$p[5]]; Auth = $auth[$p[2]]; Channels = $p[3]; LastPublished = $(if ($p[6]) { $p[6] + 'T00:00:00Z' } else { '' })
            Created = ('2025-' + ('{0:D2}' -f (1 + ($i % 12))) + '-15T00:00:00Z'); ViewerUsers = ($i % 9); ViewerGroups = ($i % 3); EntireTenant = ($flags -contains 'tenant'); EditorUsers = ($i % 4); EditorGroups = 0
            WebSearch = ($flags -contains 'web'); Quarantined = $false; IsManagedSolution = $null; Ops = @($ops)
        }
    }
}

# Pages that need data of their own. Each function fills the state that the page's model reads and is called once per run, just before the report is written.
# They do nothing yet: the Estate, Spend and capacity, and People and access pages (Get-EstateModel, Get-SpendModel and Get-PeopleModel in Invoke-PPCSReview.ps1)
# return nothing until their data exists. Fill them with made-up data only, in the same shape the script reads (docs\sample-report\README.md says where to look).
function Set-SampleEstateState { param($Estate, [int]$Age) }
function Set-SampleSpendState { param($Estate, [int]$Age) }
function Set-SamplePeopleState { param($Estate, [int]$Age) }

# ------------------------------------------------------------------ what the checks say
# Id|Check|Title|Status|Severity|Value|Detail|Evidence|AlsoCovers|Confidence|Source
# Check is the Check column of docs\check-reference.csv (or its beginning, for a title that has a placeholder in it). Title is the title the script gives the finding, when it
# differs. Status: P Pass, F Fail, W Warning, I Info, N Not verified (Value is then the HTTP status and Detail the service's message). {name} is filled from the estate by
# Get-SampleToken. Severity is left empty to take the one in docs\checks.md (or the checklist). The Do text of a gap comes from docs\checks.md.
# A check of docs\check-reference.csv that is not in this list becomes Pass (or Info, when docs\checks.md rates it Informational).
function Get-SampleStory {
    $rows = @'
1.3|Maker welcome content on managed environments||I||Welcome content is not set in {mng.nogroup} of {mng.nogroup} assessed managed environments (outside environment groups)||||||
1.3|Environment group rule: MakerOnboarding||I||No rule set of this type||||||
1.6|Asset inventory totals||I||{apps} apps, {flows} flows, {agents} agents, {sites} Power Pages sites||||||
1.7|Agent registry from inventory||I||{agents} agents; created in: Copilot Studio={agents}; harness: {harness}||agents|||
1.7|Microsoft 365 agent catalog||N||403|Forbidden - Authorization_RequestDenied: Insufficient privileges to complete the operation. The agent catalog needs a Microsoft Agent 365 license and the CopilotPackages.Read.All permission.|||||graph.microsoft.com v1.0/copilot/admin/catalog/packages
1.7|Microsoft 365 agent packages with pending requests||N||403|Forbidden - Authorization_RequestDenied: Insufficient privileges to complete the operation.|||||graph.microsoft.com v1.0/copilot/admin/catalog/packages
2.1|`<Role>`: active members|Global Administrator: active members|F|Critical|{ga} active user assignment(s) (threshold 5); eligible (PIM) assignments: 2||gadmins|||graph.microsoft.com (Microsoft Graph)
2.1|`<Role>`: active members|Power Platform Administrator: active members|P|Critical|3 active user assignment(s) (threshold 5); eligible (PIM) assignments: 2||ppadmins|||graph.microsoft.com (Microsoft Graph)
2.1|`<Role>`: active members|Dynamics 365 Administrator: active members|P|Critical|1 active user assignment(s) (threshold 5); eligible (PIM) assignments: 1||d365admins|||graph.microsoft.com (Microsoft Graph)
2.2|`<Role>`: PIM just-in-time usage|Global Administrator: PIM just-in-time usage|P|Critical|Active={ga}; eligible=2||||||graph.microsoft.com (Microsoft Graph)
2.2|`<Role>`: PIM just-in-time usage|Power Platform Administrator: PIM just-in-time usage|P|Critical|Active=3; eligible=2||||||graph.microsoft.com (Microsoft Graph)
2.2|`<Role>`: PIM just-in-time usage|Dynamics 365 Administrator: PIM just-in-time usage|P|Critical|Active=1; eligible=1||||||graph.microsoft.com (Microsoft Graph)
2.3|Tenant settings snapshot||I||{settings} settings captured|Full list of tenant settings returned by the service. Compare to your documented baseline.|settings|||api.bap.microsoft.com listtenantsettings
2.3|Microsoft 365 Copilot image generation (Designer)||I||Enabled (Designer can generate images)||||||graph.microsoft.com beta/copilot/admin/policySettings
2.3|Microsoft 365 Copilot access to the open file (users without a Copilot license)||I||Not blocked: Copilot can use the file a user has open||||||graph.microsoft.com beta/copilot/admin/policySettings
2.3|Microsoft 365 Copilot Chat pinned in Microsoft 365 apps||I||Pinned for all users||||||graph.microsoft.com beta/copilot/admin/policySettings
2.3|Admin Copilot in the Microsoft 365 admin center||I||Allowed for tenant admins||||||graph.microsoft.com beta/copilot/admin/policySettings
2.3|Microsoft 365 Copilot limited mode in Teams meetings||N||403|Forbidden - Authorization_RequestDenied: Insufficient privileges to complete the operation.|||||graph.microsoft.com v1.0/copilot/admin/settings/limitedMode
2.3|Microsoft Copilot enhanced personalization (memory)||N||403|Forbidden - Authorization_RequestDenied: Insufficient privileges to complete the operation.|||||graph.microsoft.com beta/copilot/settings/people/enhancedpersonalization
2.4|Environment creation limited to admins||F|High|Any user can create production and sandbox environments|||||api.bap.microsoft.com listtenantsettings
2.4|Trial environment creation limited to admins||P||Restricted to admins|||||api.bap.microsoft.com listtenantsettings
2.4|Developer environment creation limited to admins||P||Restricted to admins|||||api.bap.microsoft.com listtenantsettings
2.4|Environments created by non-admins in the last 90 days||P||No environment (other than the default) was created by a non-admin user in the last 90 days|||||api.powerplatform.com environmentmanagement
2.5|Tenant isolation enabled||F|High|Tenant isolation is off: connectors can reach other tenants|||||api.bap.microsoft.com tenant isolation
2.5|Cross-tenant connections observed||W||2 cross-tenant connections in the latest report (3 outbound, 1 inbound)|||crosstenant|||api.bap.microsoft.com tenant isolation
2.6|Advisor recommendation: `<scenario>`|Advisor recommendation: Unused apps in managed environments|W||{unusedapps} resource(s); last refreshed 2026-12-07 04:12 UTC||||||api.advisor.powerplatform.com recommendations
2.6|Advisor recommendation: `<scenario>`|Advisor recommendation: Power Pages sites with no traffic|W||1 resource(s); last refreshed 2026-12-07 04:12 UTC||||||api.advisor.powerplatform.com recommendations
3.1|Default environment hardening||W|Critical|{default.assets} assets live in the default environment (threshold 25)|The default environment is shared by every licensed user, so what lives there is visible to all makers.||||api.powerplatform.com resourcequery
3.1|Default environment renamed to state its purpose||W||Still named Contoso Energy (default)|||||api.powerplatform.com environmentmanagement
3.2|Environment inventory||I||{envs} environments: {envs.prod} production, {envs.sandbox} sandbox, {envs.dev} developer, {envs.trial} trial, 1 default|||envs|||api.powerplatform.com environmentmanagement
3.3|Makers and customizers holding build roles in production||W||{makers} people hold Environment Maker or System Customizer in {envs.prod} production environments|||||Dataverse (per environment) systemusers
3.4|Managed Environments coverage||I|Low|{envs.managed} of {envs} environments are managed ({envs.pct}%)|How far to roll Managed Environments out is each customer's decision.|unmanaged|||api.powerplatform.com environmentmanagement
3.5|Unmanaged developer environments (deprecation)||F|Critical|{devenvs} unmanaged developer environment(s); Microsoft documents a 15 Dec 2026 deadline ({devdeadline})||devenvs|||api.powerplatform.com environmentmanagement
3.6|Default environment routing enabled||I||Routing is off: makers build in the default environment|||||api.bap.microsoft.com listtenantsettings
3.7|Environment groups||I||2 environment groups; {envs.grouped} of {envs} environments are in a group|||envgroups|||api.powerplatform.com governance
3.7|Environment group rule sets configured||I||6 rule sets: AdminDigest, CopilotAuth, FlowAutomationRestrictions, Lifecycle, Sharing, SolutionChecker|||||api.powerplatform.com governance
3.8|Dataverse environments restricted to a security group||F||{nosg} of {envs.dv} Dataverse environments have no security group (including a sandbox)|||nosg|||api.powerplatform.com environmentmanagement
3.9|Environment lifecycle (empty, trial, unhealthy)||W||1 environment with no assets older than 90 days; 1 trial environment||||||api.powerplatform.com environmentmanagement
3.9|Teams environments and environments in admin mode||I||No Dataverse for Teams environments; none in admin mode|||||api.powerplatform.com environmentmanagement
3.9|Assets in trial environments||P||The trial environment holds no apps, flows, agents or sites||||||api.powerplatform.com resourcequery
4.1|Data policy inventory||I||{dp} data policies and {acp} advanced connector policies|||policies|||api.bap.microsoft.com policies
4.1|Tenant-level data policy exists||P||Tenant baseline applies to every environment except 2|||||api.bap.microsoft.com policies
4.2|Consumer / external-service connectors in the Business group||P||No consumer or external-service connector is in the Business group of Tenant baseline|||||api.bap.microsoft.com policies
4.3|Default group for new connectors: `<policy>`|Default group for new connectors: Tenant baseline|W||Default group = General|||||api.bap.microsoft.com policies
4.4|Data policy applies to the default environment||P||Default environment lockdown and Tenant baseline apply|||||api.bap.microsoft.com policies
4.4|Environments with no effective data policy||W||{nopolicy} developer or trial environments are covered by no data policy|||nopolicy|||api.bap.microsoft.com policies
4.5|Restrictive policy (blocked default or many blocked connectors) on default environment||P||Default environment lockdown blocks new connectors by default|||||api.bap.microsoft.com policies
4.6|HTTP connector blocked or endpoint-filtered||W||HTTP is not blocked and has no endpoint filtering rules in Tenant baseline|||||api.bap.microsoft.com policies
4.6|Apps/flows using non-Microsoft or custom connectors||I||46 apps and flows use non-Microsoft or custom connectors||||||api.powerplatform.com resourcequery
4.7|Unauthenticated agent chat connector blocked by a tenant-scoped policy||F||Not blocked by Tenant baseline|||||api.bap.microsoft.com policies
4.8|Copilot Studio channel, skill, trigger and telemetry connector classification||I||11 Copilot Studio connectors classified in Tenant baseline: 2 Business, 5 Non-business, 4 Blocked|||||api.bap.microsoft.com policies
4.12|Desktop flow data policy management enabled||F||Desktop flow data policy management is off|||||api.bap.microsoft.com listtenantsettings
5.1|Conditional Access requires MFA for all apps or targets Power Platform||F|Critical|No enabled policy requires MFA for all users on all apps or on Power Platform apps (2 enabled policies target some users)|||capolicies|||graph.microsoft.com (Microsoft Graph)
5.1|Conditional Access blocks legacy authentication||P||1 enabled policy blocks legacy authentication clients for all users|||||graph.microsoft.com (Microsoft Graph)
5.3|Environment group rule: CopilotAuth||P||Rule set configured|||||api.powerplatform.com governance
5.4|Application users holding System Administrator||N||403|Forbidden - Dataverse: the caller has no security role in 9 of 13 environments (HTTP 403 on systemusers).|||||Dataverse (per environment) systemusers
5.4|Application users and the roles they hold||N||403|Forbidden - Dataverse: the caller has no security role in 9 of 13 environments (HTTP 403 on systemusers).|||||Dataverse (per environment) systemusers
5.7|Guests cannot create Power Apps||P||Guests cannot create apps|||||api.bap.microsoft.com listtenantsettings
5.7|Guest access to Dataverse restricted per environment||W||Guest access is allowed in {guestenvs} of {envs.dv} Dataverse environments, including production|||guests|||Dataverse (per environment) organizations
5.7|Guest users present in Dataverse environments||P||No enabled guest user holds a role in a production, default or sandbox environment|||||Dataverse (per environment) systemusers
5.8|Orphaned `<apps, flows, agents or assets>` (owner deleted or disabled)|Orphaned assets (owner deleted or disabled)|F||{orph.total} of {assets} assets have a deleted or disabled owner; 12 assets report no owner||orphans|17.1||api.powerplatform.com resourcequery
7.4|Orphaned `<apps, flows, agents or assets>` (owner deleted or disabled)|Orphaned apps (owner deleted or disabled)|F||{orph.apps} of {apps} apps have a deleted or disabled owner; 12 assets report no owner||orphans.apps|||api.powerplatform.com resourcequery
8.1|Orphaned `<apps, flows, agents or assets>` (owner deleted or disabled)|Orphaned flows (owner deleted or disabled)|F||{orph.flows} of {flows} flows have a deleted or disabled owner; 12 assets report no owner||orphans.flows|||api.powerplatform.com resourcequery
9.9|Orphaned `<apps, flows, agents or assets>` (owner deleted or disabled)|Orphaned agents (owner deleted or disabled)|F||{orph.agents} of {agents} agents have a deleted or disabled owner; 12 assets report no owner||orphans.agents|||api.powerplatform.com resourcequery
5.10|Environment variables that may hold secrets as plain text (heuristic)||I||2 environment variables have a name that suggests a secret (heuristic)||||Heuristic|Dataverse (per environment) environmentvariabledefinitions
6.1|Interactive System Administrators per environment||W||Most System Administrators: {sysadmin.max} in Contoso Production; {sysadmin.over5} environments above 5|||sysadmins|||Dataverse (per environment) systemusers
6.2|Dataverse team counts by environment||I||47 teams in 13 environments|||||Dataverse (per environment) teams
6.2|Dataverse team membership counts by team||I||The largest team has 143 members|||||Dataverse (per environment) teams
6.2|Teams that hold administrator or build roles||W||2 teams hold an administrator or build role (1 is a default team)||6.1||||Dataverse (per environment) teams
6.2|Business unit structure||I||13 environments; every environment has one business unit except Contoso Production (6)|||||Dataverse (per environment) businessunits
6.3|Column security profiles and secured columns||N||403|Forbidden - Dataverse: the caller has no security role in 9 of 13 environments (HTTP 403 on fieldsecurityprofiles).|||||Dataverse (per environment) fieldsecurityprofiles
6.4|Dataverse auditing enabled||F||Auditing is off in {dvauditoff} of {envs.dv} Dataverse environments|||dvaudit|||Dataverse (per environment) organizations
6.4|Dataverse audit retention and access logging||I||Retention: forever in 5 environments, 365 days in 4; read logging is off in 13|||16.3|||Dataverse (per environment) organizations
6.5|Conversation transcript retention||I||Transcripts older than 365 days exist in 3 environments; a deletion job runs in 4|||16.3|||Dataverse (per environment) conversationtranscripts
6.5|Who can read conversation transcripts (Bot Transcript Viewer role)||I||14 users and 2 teams hold Bot Transcript Viewer||||9.8||Dataverse (per environment) systemusers
6.6|IP firewall on managed production environments||I||Off in all {sec.n} managed production environments (optional)|||sec.firewall|||Dataverse (per environment) organizations
6.6|IP address-based cookie binding on managed production environments||I||Off in all {sec.n} managed production environments (optional)|||sec.cookie|||Dataverse (per environment) organizations
6.6|Content security policy enforced on production environments||I||Not enforced in {sec.n} production environments (optional)|||sec.csp|||Dataverse (per environment) organizations
6.6|Session expiration and inactivity timeout on production environments||I||Off in {sec.n} production environments (optional)|||sec.session|||Dataverse (per environment) organizations
6.6|Storage Shared Access Signature (SAS) IP rule on production environments||I||Off in {sec.n} production environments (optional)|||sec.sasip|||Dataverse (per environment) organizations
6.6|Storage SAS call logging in production environments||I||Off in {sec.n} production environments (optional)|||sec.saslog|||Dataverse (per environment) organizations
6.7|Virtual network (network injection) linked environments||I||1 of {envs} environments uses network injection (Contoso Production)||||||api.powerplatform.com environmentmanagement
6.8|Customer-managed key linked environments||I||No environment uses a customer-managed key||||||api.powerplatform.com environmentmanagement
6.9|Production backup retention||P||All {envs.prod} production environments keep backups 28 days||||||api.powerplatform.com environmentmanagement
7.1|Share with Everyone disabled for Power Apps||P||Sharing with Everyone is disabled|||||api.bap.microsoft.com listtenantsettings
7.1|Environment group rule: Sharing||P||Rule set configured||||||api.powerplatform.com governance
7.1|Sharing limits on the default environment (canvas apps)||I||Not assessed: the default environment is not managed|||7.6;9.4|defaultshare||api.powerplatform.com environmentmanagement
7.6|Solution checker enforcement on managed environments||I||Not enforced in {mng.nogroup} managed environments outside environment groups (optional)|||solchecker|||api.powerplatform.com environmentmanagement
7.2|Sharing connections with Everyone disabled||P||Connections cannot be shared with Everyone|||||api.bap.microsoft.com listtenantsettings
7.4|Apps not modified for over `<N>` days|Apps not modified for over 365 days|W||{staleapps} of {apps} apps (last-modified is a proxy; usage analytics are in the Advisor recommendations)||||||api.powerplatform.com resourcequery
7.5|Code apps allowed in environments||I||Allowed in 4 of 13 Dataverse environments||||||api.powerplatform.com environmentmanagement
7.5|Code apps present||P||No code apps in the inventory||||||api.powerplatform.com resourcequery
7.6|Environment group rule: SolutionChecker||P||Rule set configured||||||api.powerplatform.com governance
7.9|Power Pages site creation limited to admins||P||Restricted to admins|||||api.bap.microsoft.com listtenantsettings
7.9|Public non-production Power Pages sites allowed||P||Public sites are not allowed in non-production environments|||||api.powerplatform.com environmentmanagement
7.9|Power Pages sites allowing anonymous access||W||2 of 3 production sites allow anonymous access (Customer Outage Portal, Vendor Portal)|||||api.powerplatform.com powerpages
8.1|Flows living in the default environment||W||{default.flows} of {flows} flows live in the default environment||||||api.powerplatform.com resourcequery
8.1|Environment group rule: FlowAutomationRestrictions||P||Rule set configured||||||api.powerplatform.com governance
8.2|Flow trigger distribution (connector-based triggers only)||I||Recurrence=118; SharePoint item created or modified=96; Manual button=71; Email received=44; Dataverse row changed=31||||||api.powerplatform.com resourcequery
8.2|Flows started by an HTTP request trigger||F||19 HTTP-triggered flows: 7 set to Anyone, 12 restricted|||httpflows|||Dataverse (per environment) workflows
8.3|Possible hard-coded secrets in flow definitions (heuristic)||P||No hard-coded secret found in 148 scanned flow definitions||||Heuristic|Dataverse (per environment) workflows
8.4|Flow run resubmission by other users restricted||P||Restricted (the documented default)|||||api.bap.microsoft.com listtenantsettings
8.5|Secret-reading flow actions without secure outputs (heuristic)||P||No flow reads a secret without secure outputs (heuristic)||||Heuristic|Dataverse (per environment) workflows
8.6|Apps and flows using external-service connectors||W||31 apps and flows use external-service connectors (Gmail, Dropbox, SMTP)||||||api.powerplatform.com resourcequery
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
9.4|Agent sharing limits on the default environment||I||Not assessed: the default environment is not managed|||defaultshare|||api.powerplatform.com environmentmanagement
9.6|Environment group rule: GenerativeAISettings||W||No rule set of this type||||||api.powerplatform.com governance
9.6|Environment group rule: Copilot||I||No rule set of this type||||||api.powerplatform.com governance
9.6|Microsoft 365 Copilot web search policy||I||Web search is allowed for all users||||||graph.microsoft.com beta/copilot/admin/policySettings
9.6|AI feature settings in environments (Power Apps, Dynamics 365 Customer Service, Power Pages)||I||AI feature settings read for 13 environments; generative AI features are on in 9||||||api.powerplatform.com environmentmanagement
9.7|Agents making HTTP requests from topics||F||1 agent builds the URL of an HTTP request at run time; 4 more use fixed URLs||||||Dataverse (per environment) botcomponents
9.7|Possible hard-coded secrets in agent topics (heuristic)||P||No hard-coded secret found in {agents.pub} published agents' topics||||Heuristic|Dataverse (per environment) botcomponents
9.8|Who holds the agent author roles||I||9 users and 3 teams hold Bot Author or Bot Contributor across 13 environments||||||Dataverse (per environment) systemusers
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
13.1|Solutions that use the default publisher||I||7 solutions in 3 environments use the default publisher||||||Dataverse (per environment) solutions
14.1|Copilot Studio conversation audit logging enabled||W||Conversation audit logging is off in {convauditoff} of {envs.dv} Dataverse environments (not production)|||convaudit|||Dataverse (per environment) organizations
14.3|Weekly admin digest enabled||I||The digest is not enabled for the tenant||||||api.bap.microsoft.com listtenantsettings
14.3|Environment group rule: AdminDigest||P||Rule set configured||||||api.powerplatform.com governance
15.1|Add-on capacity allocation limited to admins||P||Limited to specific admins|||||api.bap.microsoft.com listtenantsettings
15.2|Pay-as-you-go billing policies||I||2 billing policies link 4 environments to Azure subscriptions||||||api.powerplatform.com licensing/billingPolicies
15.2|Copilot credit boundaries by environment||W||{creditpool} of {envs.dv} Dataverse environments draw on the tenant credit pool with no allocation||||||api.powerplatform.com licensing
15.2|Exploration and test environments consuming credits||I||4 developer, trial or sandbox environments consumed credits in the last 30 days||||||api.powerplatform.com licensing
15.2|Copilot Credits spending policies (Microsoft 365)||I||3 spending policies; 1 selects Copilot Cowork||||||graph.microsoft.com beta/copilot/costManagement/spendingPolicies
15.2|Copilot Cowork access||I||Cowork is available to 1 group (Copilot Pilot, 120 members) through 1 spending policy||||||graph.microsoft.com beta/copilot/costManagement/spendingPolicies
15.2|Spending policies with no monthly limit||W||1 of 3 enabled spending policies has no monthly limit and allows pay-as-you-go||||||graph.microsoft.com beta/copilot/costManagement/spendingPolicies
15.2|Spending policy alerts||I||2 of 3 enabled policies send an alert at 80%||||||graph.microsoft.com beta/copilot/costManagement/spendingPolicies
15.2|Copilot Credits balance (Microsoft 365)||N||403|Forbidden - Authorization_RequestDenied: Insufficient privileges to complete the operation.|||||graph.microsoft.com beta/copilot/costManagement/getTenantCreditBalance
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
18.3|Widely shared apps not modified for over `<N>` days|Widely shared apps not modified for over 365 days|W||9 app(s) shared with 10 or more users/groups and not modified in 365 days||||||api.powerplatform.com powerapps
18.4|Most-run flows||I||Sample of 100 of {flows} cloud flows (0 call(s) failed). Busiest: Daily Meter Sync=4,812, Outage Notification Fan-out=3,970, Invoice Intake=2,205||topflows||Sample|api.powerplatform.com powerautomate/environments/{id}/flowRuns
18.5|Flows with no runs or mostly failing||W||No runs in 30 days: 14; mostly failing (50% or more of 5+ runs): 3; sampled 100||||Sample|api.powerplatform.com powerautomate/environments/{id}/flowRuns
18.5|Flows not modified for over `<N>` days (proxy for dormant)|Flows not modified for over 365 days (proxy for dormant)|I||112 flow(s); modification date is not a usage measure||||||api.powerplatform.com resourcequery
18.6|Highest Copilot credit consumers||I|High|{credits.resources} resource(s) with consumption since 2026-11-08; {credits.matched} matched to inventory agents.|||topagents|||api.powerplatform.com insights/consumption
18.7|Published agents with no consumption||W||{idleagents} of {agents.pub} published agents show no credit consumption since 2026-11-08|||idleagents|15.8||api.powerplatform.com insights/consumption
18.8|Power Pages sites without traffic||W||1 of 3 Power Pages sites had no traffic in the last 30 days (Safety Hub)||||Heuristic|api.advisor.powerplatform.com recommendations
18.9|Microsoft Copilot licenses (purchased and assigned)||I||Microsoft 365 Copilot: 500 purchased, 420 assigned, 80 not assigned||||||graph.microsoft.com v1.0/subscribedSkus
'@
    # The first six fields are by position. What follows is told apart by what it looks like (an evidence key, check IDs, a confidence word, a source, or else the detail), so a
    # row needs no empty fields to keep its place.
    $evidenceKeys = '^(agents|noauth|openauth|tenant|makerops|unmanaged|devenvs|sysadmins|gadmins|ppadmins|d365admins|orphans(\.(apps|flows|agents))?|dvaudit|convaudit|nopolicy|stalepub|guests|deprecated|httpflows|envs|web|nosg|topagents|idleagents|topflows|settings|policies|capolicies|crosstenant|envgroups|connected|defaultshare|solchecker|sec\.(firewall|cookie|csp|session|sasip|saslog))$'
    foreach ($line in ($rows -split "`r?`n" | Where-Object { $_.Trim() })) {
        $f = $line.Split('|')
        $r = [ordered]@{ Id = $f[0]; Check = $f[1]; Title = $f[2]; S = $f[3]; Sev = $f[4]; Value = $f[5]; Detail = ''; Ev = ''; Also = ''; Conf = ''; Src = '' }
        for ($i = 6; $i -lt $f.Count; $i++) {
            $x = $f[$i].Trim()
            if (-not $x) { continue }
            if ($x -match $evidenceKeys) { $r.Ev = $x }
            elseif ($x -match '^\d+\.\d+(;\d+\.\d+)*$') { $r.Also = $x }
            elseif ($x -match '^(Heuristic|Sample|Configuration)$') { $r.Conf = $x }
            elseif ($x -match '^(api\.|graph\.|Dataverse|script$|\{src\.)') { $r.Src = $x }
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
    [pscustomobject]@{ Age = $Age; People = $people; Envs = $envs; Agents = $agents; Facts = $facts; Orphans = @($orphans); Policy = $null; Credits = @{}; CreditRows = @(); FlowRows = @(); Cap = @(96.2, 109.8, 124.4)[2 - [Math]::Min($Age, 2)] }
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
    $pool = @($envs | Where-Object { $facts.Contains($_.Id.ToLower()) -and $facts[$_.Id.ToLower()].ContainsKey('CreditPool') })
    $assets = 0; foreach ($e in $envs) { $assets += $e.Apps + $e.Flows + $e.Agents + $e.Sites }
    $apps = 0; $flows = 0; $sites = 0; foreach ($e in $envs) { $apps += $e.Apps; $flows += $e.Flows; $sites += $e.Sites }
    $orph = @($S.Orphans)
    $harness = (@($ag | Group-Object Harness | Sort-Object Count -Descending | ForEach-Object { "$($_.Name)=$($_.Count)" })) -join ', '
    $deadlineDays = [int](([datetime]'2026-12-15' - $now.Date).TotalDays)
    $ops = 0; foreach ($a in $maker) { $ops += @($a.Ops).Count }
    $t = [ordered]@{
        'envs' = $envs.Count; 'envs.managed' = $managed.Count; 'envs.pct' = [int][Math]::Round(100 * $managed.Count / $envs.Count); 'envs.dv' = $dv.Count
        'envs.prod' = @($envs | Where-Object { $_.Type -eq 'Production' }).Count; 'envs.sandbox' = @($envs | Where-Object { $_.Type -eq 'Sandbox' }).Count
        'envs.dev' = @($envs | Where-Object { $_.Type -eq 'Developer' }).Count; 'envs.trial' = @($envs | Where-Object { $_.Type -eq 'Trial' }).Count
        'envs.grouped' = @($envs | Where-Object { $_.GroupId }).Count; 'mng.nogroup' = $mngNoGroup.Count
        'apps' = $apps; 'flows' = $flows; 'sites' = $sites; 'agents' = $ag.Count; 'assets' = $assets
        'default.assets' = $(if ($default) { $default.Apps + $default.Flows + $default.Agents + $default.Sites } else { 0 }); 'default.flows' = $(if ($default) { $default.Flows } else { 0 })
        'agents.pub' = $pub.Count; 'agents.draft' = $drafts.Count; 'agents.noauth' = $noauth.Count; 'agents.openunauth' = $openUnauth.Count
        'agents.open' = @($pub | Where-Object { Test-SampleOpenChannel $_.Channels }).Count; 'agents.tenant' = @($ag | Where-Object { $_.EntireTenant }).Count
        'agents.web' = @($ag | Where-Object { $_.WebSearch }).Count; 'agents.maker' = $maker.Count; 'agents.ops' = $ops; 'agents.stale' = $stale.Count
        'agents.entra' = @($ag | Where-Object { $_.Auth -eq 'Microsoft Entra' }).Count; 'agents.oauth' = @($ag | Where-Object { $_.Auth -eq 'Generic OAuth 2.0' }).Count
        'harness' = $harness; 'ga' = (7 + $S.Age); 'devenvs' = $devEnvs.Count; 'devdeadline' = $(if ($deadlineDays -gt 0) { "in $deadlineDays days" } else { 'passed' })
        'sysadmin.max' = ($sa | Measure-Object -Maximum).Maximum; 'sysadmin.over5' = @($sa | Where-Object { $_ -gt 5 }).Count
        'dvauditoff' = $dvOff.Count; 'convauditoff' = $convOff.Count; 'nosg' = $nosg.Count; 'guestenvs' = $guestOpen.Count; 'creditpool' = $pool.Count
        'orph.total' = $orph.Count; 'orph.apps' = @($orph | Where-Object Kind -eq 'App').Count; 'orph.flows' = @($orph | Where-Object Kind -eq 'Flow').Count; 'orph.agents' = @($orph | Where-Object Kind -eq 'Agent').Count
        'makers' = 14; 'settings' = 13; 'sec.n' = @($envs | Where-Object { $_.Type -eq 'Production' -and $_.DataverseId }).Count
        'nopolicy' = $(if ($S.Policy) { [int]$S.Policy.Summary.NoPolicy } else { 0 }); 'dp' = $(if ($S.Policy) { [int]$S.Policy.Summary.DataPolicies } else { 0 }); 'acp' = $(if ($S.Policy) { [int]$S.Policy.Summary.Acps } else { 0 })
        'cap.db' = $S.Cap; 'unusedapps' = 64; 'staleapps' = 61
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
            $rows = @(@('Jane Doe', 'jane.doe@contoso.example'), @('Marcus Webb', 'marcus.webb@contoso.example'), @('Priya Nair', 'priya.nair@contoso.example'), @('Elena Petrova', 'elena.petrova@contoso.example'), @('Break-glass account 1', 'breakglass1@contoso.example'), @('Break-glass account 2', 'breakglass2@contoso.example'), @('Rahul Mehta (guest)', 'rahul.mehta@fabrikam.example'), @('Ana Costa (consultant)', 'ana.costa@fabrikam.example'), @('Noah Kim (consultant)', 'noah.kim@fabrikam.example'))
            return @($rows | Select-Object -First (7 + $S.Age) | ForEach-Object { [pscustomobject]@{ Role = 'Global Administrator'; User = $_[1]; DisplayName = $_[0] } })
        }
        '^ppadmins$' { return @(@('Priya Nair', 'priya.nair@contoso.example'), @('Marcus Webb', 'marcus.webb@contoso.example'), @('Jane Doe', 'jane.doe@contoso.example') | ForEach-Object { [pscustomobject]@{ Role = 'Power Platform Administrator'; User = $_[1]; DisplayName = $_[0] } }) }
        '^d365admins$' { return @([pscustomobject]@{ Role = 'Dynamics 365 Administrator'; User = 'tom.okafor@contoso.example'; DisplayName = 'Tom Okafor' }) }
        '^settings$' {
            # The tenant settings that findings 2.4, 4.12, 5.7, 7.1, 7.2, 7.9, 8.4, 14.3, 15.1 and 16.1 read. The run before the latest had not yet limited trial and developer environments.
            $limited = [string]($S.Age -eq 0)
            $rows = @(@('disableEnvironmentCreationByNonAdminUsers', 'False'), @('disableTrialEnvironmentCreationByNonAdminUsers', $limited), @('powerPlatform.governance.disableDeveloperEnvironmentCreationByNonAdminUsers', $limited), @('disablePortalsCreationByNonAdminUsers', 'True'), @('powerPlatform.powerApps.disableShareWithEveryone', 'True'), @('powerPlatform.powerApps.DisableConnectionSharingWithEveryone', 'True'), @('powerPlatform.powerApps.enableGuestsToMake', 'False'), @('powerPlatform.governance.enableDefaultEnvironmentRouting', 'False'), @('powerPlatform.governance.disableAdminDigest', 'True'), @('powerPlatform.modelExperimentation.enableModelDataSharing', 'True'), @('powerPlatform.powerAutomate.disableFlowRunResubmission', 'True')            , @('powerPlatform.governance.policy.enableDesktopFlowDataPolicyManagement', 'False'), @('disableCapacityAllocationByEnvironmentAdmins', 'True'))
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
        '^solchecker$' { return @($envs | Where-Object { $_.IsManaged -and -not $_.GroupId } | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Enforcement = 'None' } }) }
        '^sec\.' {
            $col = switch ($Key) { 'sec.firewall' { 'IpFirewall' } 'sec.cookie' { 'CookieBinding' } 'sec.csp' { 'ContentSecurityPolicy' } 'sec.session' { 'SessionTimeout' } 'sec.sasip' { 'SasIpRule' } 'sec.saslog' { 'SasCallLogging' } }
            return @($envs | Where-Object { $_.Type -eq 'Production' -and $_.DataverseId } | ForEach-Object { $o = [ordered]@{ Environment = $_.Name; Managed = $(if ($_.IsManaged) { 'Yes' } else { 'No' }) }; $o[$col] = $(if ($Key -eq 'sec.csp') { 'Not enforced' } else { 'Off' }); [pscustomobject]$o })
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
            return @(@('App', 'Old Meter Survey', 2, 'Office 365 Groups (deprecated)'), @('App', 'Vendor Scorecard', 2, 'Yammer (deprecated)'), @('Flow', 'Notify On Permit Change', 2, 'Yammer (deprecated)'), @('Flow', 'Sync Vendor List', 2, 'Office 365 Groups (deprecated)'), @('Flow', 'Weekly Outage Digest', 5, 'Yammer (deprecated)'), @('App', 'Crew Timesheet', 4, 'Office 365 Groups (deprecated)') | ForEach-Object { [pscustomobject]@{ Kind = $_[0]; Name = $_[1]; Environment = $envs[$_[2] - 1].Name; Connector = $_[3] } })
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
    $prodLike = @(1, 4, 5, 2, 6, 9) | Where-Object { $_ -le $envs.Count }
    $owners = @(6, 8, 9, 10, 4, 2, 7, 11) | ForEach-Object { Get-SamplePersonId $_ }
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
    foreach ($k in 'shared_sharepointonline', 'shared_office365', 'shared_gmail', 'shared_dropbox', 'shared_http', 'shared_sql', 'shared_twitter', 'shared_servicenow') { $catalog[$k] = [pscustomobject]@{ ConnectorId = $k; Publisher = 'Microsoft'; Tier = 'Standard'; Deprecated = $false; Name = $k } }
    $except = @($envs | Where-Object { $_.Name -in @('Grid Analytics Dev', 'Procurement Trial') } | ForEach-Object { $_.Id })
    $default = @($envs | Where-Object { $_.Type -eq 'Default' })[0]
    $g1 = $envs[0].GroupId; $g2 = @($envs | Where-Object { $_.Name -eq 'Finance Prod' })[0].GroupId
    $dps = @(
        (New-SampleDataPolicy 'Tenant baseline' 'ExceptEnvironments' $except 'General' @((New-SampleConnectorGroup 'Confidential' @('shared_sharepointonline', 'shared_office365', 'shared_sql')), (New-SampleConnectorGroup 'Blocked' @('shared_dropbox', 'shared_twitter')), (New-SampleConnectorGroup 'General' @('shared_gmail', 'shared_servicenow'))))
        (New-SampleDataPolicy 'Default environment lockdown' 'OnlyEnvironments' @("Default-$sampleTenantGuid") 'Blocked' @((New-SampleConnectorGroup 'Confidential' @('shared_sharepointonline', 'shared_office365'))))
    )
    $acps = @(
        (New-SampleAcp 'acp-1' 'Prod zone ACP' @((New-SampleAllowed 'shared_sharepointonline' 'SomeAllowed' @('GetItem', 'CreateItem')), (New-SampleAllowed 'shared_office365')))
        (New-SampleAcp 'acp-2' 'Finance ACP' @((New-SampleAllowed 'shared_sql')))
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
    $pp = 'https://api.powerplatform.com'; $bap = 'https://api.bap.microsoft.com'; $graph = 'https://graph.microsoft.com'
    $forbidden = 'Authorization_RequestDenied: Insufficient privileges to complete the operation.'
    $calls = @(
        @('Inventory: environments', 'POST', "$pp/resourcequery/resources/query", 200, @($S.Envs).Count, '')
        @('Inventory: apps', 'POST', "$pp/resourcequery/resources/query", 200, 197, '')
        @('Inventory: flows', 'POST', "$pp/resourcequery/resources/query", 200, 386, '')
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
            if ($refused -contains $e.Name) { & $add "Dataverse: $($r[0]) ($($e.Name))" 'GET' "$($e.Url)/api/data/v9.2/$($r[1])" 403 0 'Forbidden - the caller has no security role in this environment.' }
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
    $k['Environments'] = $envs.Count
    $k['Managed environments %'] = [int]$Token['envs.pct']
    $k['Environments in a group %'] = [int][Math]::Round(100 * [int]$Token['envs.grouped'] / $envs.Count)
    $k['Rule-set types configured'] = 6
    $k['Highest Dataverse capacity use %'] = $S.Cap
    $k['Data policies'] = [int]$Token['dp']
    $k['Agents'] = $ag.Count
    $k['Unauthenticated agents'] = [int]$Token['agents.noauth']
    $k['Agents shared with entire tenant'] = [int]$Token['agents.tenant']
    $k['Agents using maker credentials'] = [int]$Token['agents.maker']
    $k['Autonomous agents'] = 2
    $k['Apps'] = [int]$Token['apps']; $k['Flows'] = [int]$Token['flows']
    $k['Unused apps (Advisor, 60d)'] = [int]$Token['unusedapps']
    $k['Orphaned assets'] = [int]$Token['orph.total']
    $k['Published agents with no credit use'] = [int]$Token['idleagents']
    $k['Flows with no runs (sample)'] = 14
    $k['Sites without traffic (30d)'] = 1
    $k['Environments drawing on the credit tenant pool'] = [int]$Token['creditpool']
}

function Set-SampleCoverage {
    param($Token)
    $dv = [int]$Token['envs.dv']
    # The scan limits default to 0 (no limit), so every step covered everything except the flow run sample, which reads 100 of the cloud flows by design.
    $null = Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Scanned $dv -Total $dv -Cap 0 -Parameter 'MaxDataverseEnvironments' -StepWide 6>$null
    $null = Add-CoverageRecord -Key 'environment-settings' -Step 'Environment settings' -Scanned $dv -Total $dv -Cap 0 -Parameter 'MaxEnvironmentSettingsCalls' 6>$null
    $null = Add-CoverageRecord -Key 'credit-entitlements' -Step 'Copilot credit entitlements' -Scanned $dv -Total $dv -Cap 0 -Parameter 'MaxEntitlementEnvironments' 6>$null
    $null = Add-CoverageRecord -Key 'app-sharing' -Step 'App sharing counts' -Scanned ([int]$Token['envs'] - 2) -Total ([int]$Token['envs'] - 2) -Cap 0 -Parameter 'MaxAppSharingEnvironments' 6>$null
    $null = Add-CoverageRecord -Key 'flow-runs' -Step 'Flow run history' -Unit 'cloud flow' -Scanned 100 -Total 386 -Cap 100 -Parameter 'FlowRunSampleLimit' -Order 'The most recently modified flows come first.' -Action 'To read more of them, raise -FlowRunSampleLimit (each flow is one call).' 6>$null
}

# ------------------------------------------------------------------ one run
function Reset-SampleState {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:Usage.Clear(); $script:Kpi.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear()
    $script:EnvFacts = @{}; $script:EnvMap = @{}; $script:OwnerLookupFailed = $false; $script:ExceptionsLoaded = $false; $script:ExceptionRows = @()
    $script:CoverageRecords.Clear(); $script:CoverageGaps = @(); $script:AgentView = @(); $script:DeepAgentRows = @(); $script:AgentAccess = @{}; $script:OrphanedAssets = @(); $script:AgentCredits = @{}
    $script:StepCoverage = ''; $script:StepCoverageNotes = @{}; $script:StepConfidence = 'Configuration'
    $script:PolicyModel = $null; $script:RunGate = $null; $script:DriftModel = $null; $script:Executive = $null; $script:ExtraReports = [ordered]@{}; $script:OfficeFiles = [ordered]@{}
    $script:Inventory = $null; $script:AdvisorData = @{}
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
    $token = Get-SampleToken $S
    Set-SampleCoverage $token
    Set-SampleEstateState $S $Age
    Set-SampleSpendState $S $Age
    Set-SamplePeopleState $S $Age
    Add-SampleApiLog $S
    $info = Add-SampleFindings $S $token
    if ($Age -eq 0) { Add-SampleAcceptedRisk }
    Set-SampleKpi $S $token
    $kv = ($script:Kpi.Keys | ForEach-Object { "$_=$($script:Kpi[$_])" }) -join '; '
    Add-Finding -Id '14.8' -Title 'Governance KPIs (this run)' -Status Info -Value $kv -Source 'derived from the checks above' -Recommendation 'Track these monthly: managed environment %, unauthenticated agents, orphaned assets, maker-credential agents, tenant-wide shared agents.'
    Add-Limitation 'Dataverse' 'The application user and column security reads were refused in 9 of 13 Dataverse environments (HTTP 403): the signed-in user holds no security role there. Findings 5.4 and 6.3 are Not verified.'
    Add-Limitation 'Usage' 'Flow run history was read for 100 of 386 cloud flows (-FlowRunSampleLimit 100; most recently modified first).'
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
        $ext = $f.Extension.ToLowerInvariant()
        if ($ext -in '.html', '.csv', '.json', '.txt') { $text = [IO.File]::ReadAllText($f.FullName) }
        elseif ($ext -in '.docx', '.pptx') { $text = Get-OfficeScanText -Path $f.FullName }
        else { continue }
        foreach ($n in $needles) {
            if ($text.IndexOf($n, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or $text.IndexOf($n.Replace('\', '\\'), [StringComparison]::OrdinalIgnoreCase) -ge 0) { [void]$hits.Add("$($f.FullName.Substring($Root.Length + 1)) holds the path $n") }
        }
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
    for ($run = 1; $run -le $sampleRuns; $run++) {
        $age = $sampleRuns - $run
        $when = ([datetime]'2026-12-08T10:00:00').AddDays(-30 * $age)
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
