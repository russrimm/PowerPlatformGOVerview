#requires -Version 7.0
<#
.SYNOPSIS
    Checks the objects behind the key numbers: the lists under the numbers of the Summary, the section of the Word report and key-number-objects.csv.

.DESCRIPTION
    Loads Invoke-PPCSReview.ps1 without a tenant (PPCS_DOTSOURCE), fills the state the checks keep (agents, orphaned assets, usage lists, environments) with made-up data, answers
    every web call from a mock and checks that:
      1. the two numbers the Summary used to show only as counts, Published agents that need no sign-in and Apps, flows and agents with no active owner, list the objects behind them,
         with name, type, environment, owner (or why there is none) and why each one is listed;
      2. every list uses the test of its number (a list is as long as its number), the distinct Advisor numbers list distinct objects, the by-name maker credentials number lists
         names, and the two percentages list the environments they do not cover;
      3. a number of zero says that nothing was found, a number whose rows were not kept shows no list, and a list that is not as long as its number says so;
      4. a list says what its source did not cover: an inventory that reached its row cap, the disabled-owner limit, the Dataverse scan and the flow run sample;
      5. a long list shows a bounded part, says Showing N of M and names the file that holds all of it, and key-number-objects.csv holds every row;
      6. a number that counts a whole inventory points to the page and the file that list it (and says which column tells its objects from the rest), and only to a page that exists;
      7. the Word report has the section Objects behind the key numbers, a Word-only run still writes the CSV file, and the appendix names the file;
      8. hostile text (markup, quotes, formulas, control characters, very long names) is encoded in the page, the Word report and the CSV file;
      9. -Redact leaves no real name in the lists in any format and the post-write check passes;
     10. a tenant with thousands of objects builds its lists in seconds and keeps the Summary small.
    It exits with code 1 when anything is wrong. It runs in CI.

.PARAMETER KeepReportPath
    Folder to write the reports to (and keep) so you can open them in a browser. Without it the files are written to a temporary folder and deleted.

.EXAMPLE
    .\tools\Test-KpiObjects.ps1
#>
[CmdletBinding()]
param([string]$ScriptPath, [string]$KeepReportPath)

$ErrorActionPreference = 'Stop'
$toolsDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
if (-not $ScriptPath) { $ScriptPath = Join-Path (Split-Path -Parent $toolsDir) 'Invoke-PPCSReview.ps1' }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$env:PPCS_DOTSOURCE = '1'
. $ScriptPath
$script:Auth.TenantGuid = '5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35'
$script:Auth.User = 'jane.doe@contoso.example'
$script:RunDrift = $false

$failures = New-Object System.Collections.Generic.List[string]
$checks = 0
function Assert-That {
    param([bool]$Condition, [string]$Message)
    $script:checks++
    if (-not $Condition) { $script:failures.Add($Message) }
}

# The two functions that reach the network: every call answers with nothing.
function Get-AccessTokenFor { param([string]$Resource) 'fake-token' }
function Invoke-WebRequest {
    [CmdletBinding()]
    param([string]$Uri, [string]$Method = 'GET', $Headers, [switch]$UseBasicParsing, $Body, $ContentType, [int]$TimeoutSec)
    [pscustomobject]@{ StatusCode = 200; Content = '{"value":[]}' }
}

# ---- helpers
function Get-SummarySection {
    param([string]$Html)
    $i = $Html.IndexOf("<section class='panel' id='summary'>")
    if ($i -lt 0) { return '' }
    $j = $Html.IndexOf("<section class='panel'", $i + 10)
    if ($j -lt 0) { $j = $Html.Length }
    return $Html.Substring($i, $j - $i)
}

function ConvertTo-PlainText {
    param([string]$Html)
    return [System.Net.WebUtility]::HtmlDecode(([regex]::Replace(([regex]::Replace($Html, '<[^>]*>', ' ')), '\s+', ' '))).Trim()
}

function Read-ZipPart {
    param([string]$Path)
    $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
    $parts = [ordered]@{}
    try {
        foreach ($e in $zip.Entries) {
            $sr = New-Object System.IO.StreamReader($e.Open(), [System.Text.Encoding]::UTF8)
            try { $parts[$e.FullName] = $sr.ReadToEnd() } finally { $sr.Dispose() }
        }
    }
    finally { $zip.Dispose() }
    return $parts
}

# Every visible string of an Office file: the text between tags and the values of attributes.
function Get-VisibleText {
    param([string]$Path)
    $sb = New-Object System.Text.StringBuilder
    foreach ($kv in (Read-ZipPart $Path).GetEnumerator()) {
        if ($kv.Key -notmatch '\.(xml|rels)$') { continue }
        $x = [string]$kv.Value
        foreach ($m in [regex]::Matches($x, '\s[\w:.-]+="([^"]*)"')) { [void]$sb.Append([System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value)).Append("`n") }
        [void]$sb.Append([System.Net.WebUtility]::HtmlDecode(([regex]::Replace($x, '<[^>]*>', ' ')))).Append("`n")
    }
    return ([regex]::Replace($sb.ToString(), '[ \t]+', ' '))
}

function Read-CsvFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    return @(Import-Csv -LiteralPath $Path -Encoding UTF8)
}

# The rows of the first table under the summary line of a list ("Show the 4 published agents ..."): the data rows of its tbody.
function Get-ListRowCount {
    param([string]$Html, [string]$Summary)
    $i = $Html.IndexOf("<summary>$Summary</summary>")
    if ($i -lt 0) { return -1 }
    $t = $Html.IndexOf('<tbody>', $i)
    $e = $Html.IndexOf('</tbody>', $t)
    return ([regex]::Matches($Html.Substring($t, $e - $t), '<tr[ >]')).Count
}

# The markup of one list of the page: from its summary line to the end of its details element.
function Get-ListHtml {
    param([string]$Html, [string]$Summary)
    $i = $Html.IndexOf("<summary>$Summary</summary>")
    if ($i -lt 0) { return '' }
    $e = $Html.IndexOf('</details>', $i)
    return $Html.Substring($i, $e - $i)
}

$bad = [ordered]@{
    Script = '<script>alert(1)</script>'
    Marks = 'A & B < C > D "quoted" ''single'''
    Control = "Line1`r`nLine2`t" + [char]1 + [char]0x0B + [char]0x1F + 'end'
    Handler = '<img src=x onerror=alert(1)>'
    Long = ('LONGTEXT' * 800)
    Formula = '=cmd|'' /C calc''!A0'
}

function New-TestEnv {
    param([string]$Id, [string]$Name, [string]$Type, [bool]$Managed, [string]$GroupId = '')
    [pscustomobject]@{ Id = $Id; Name = $Name; Type = $Type; CreatedById = ''; CreatedAt = '2025-01-01'; Url = ''; DataverseId = ''; SecurityGroupId = ''; GroupId = $GroupId; Group = $(if ($GroupId) { 'Prod zone' } else { '' }); IsManaged = $Managed; Apps = 1; Flows = 1; Agents = 0; Sites = 0; Retention = 'P7D'; State = 'Ready'; Geo = 'US'; Location = 'unitedstates' }
}

$personId = { param([int]$n) 'a1111111-1111-4111-8111-{0:D12}' -f $n }
$agentId = { param([int]$n) 'c0000000-0000-4000-8000-{0:D12}' -f $n }

function New-TestAgent {
    param([int]$N, [string]$Name, $Env, [int]$Owner, [string]$Auth = 'Microsoft Entra', [string]$Published = '2026-08-12T00:00:00Z', [string]$Channels = 'Teams', [bool]$Tenant = $false, $Ops = @())
    [pscustomobject]@{
        Agent = $Name; Id = (& $agentId $N); EnvironmentId = $Env.Id; Environment = $Env.Name; Owner = (& $personId $Owner); CreatedIn = 'Copilot Studio'; Harness = 'Standard'; Orchestration = 'Generative'
        Auth = $Auth; Channels = $Channels; LastPublished = $Published; Created = '2025-01-01'; ViewerUsers = 1; ViewerGroups = 0; EntireTenant = $Tenant; EditorUsers = 1; EditorGroups = 0
        WebSearch = $false; Quarantined = $false; IsManagedSolution = $null; Ops = @($Ops); Model = 'gpt-5'; EntraAgentId = ''; CreatedBy = ''; CapabilityOperations = $null; CapabilityConnectors = $null
        ConnectorsReported = $true; ConnectorsListed = @($Ops).Count; ViewersReported = $true; EditorsReported = $true
    }
}

function New-TestOp {
    param([string]$Provider, [string]$UsedAs, [string]$Operation)
    [pscustomobject]@{ Connector = 'shared_sharepointonline'; Operation = $Operation; UsedAs = $UsedAs; Enabled = $true; Consent = $null; When = 'Anytime'; Provider = $Provider; CreatedBy = '' }
}

# The app inventory the way the Power Platform API returns it: the ID is the name and the rest is in properties. Two apps are in managed environments, one is in a developer environment that is
# not managed and one is in a Dataverse for Teams environment, so only the first two belong to the number Apps in managed environments.
function New-TestInventory {
    param($ExtraApps = @(), [bool]$Truncated = $false)
    $app = { param($id, $name, $env, $owner) [pscustomobject]@{ name = $id; type = 'microsoft.powerapps/canvasapps'; properties = [pscustomobject]@{ displayName = $name; environmentId = $env; ownerId = (& $personId $owner); lastModifiedAt = '2026-08-16T00:00:00Z' } } }
    $apps = @(
        (& $app 'a0000000-0000-4000-8000-000000000001' 'Crew App' 'E1' 1)
        (& $app 'a0000000-0000-4000-8000-000000000002' 'Old Survey' 'E3' 2)
        (& $app 'a0000000-0000-4000-8000-000000000003' 'Scratch App' 'E2' 1)
        (& $app 'a0000000-0000-4000-8000-000000000004' 'Hub App' 'E4' 2)
    ) + @($ExtraApps)
    return @{ Apps = [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = @($apps); Truncated = $Truncated } }
}

function Reset-KpiState {
    $script:Findings.Clear(); $script:Limitations.Clear(); $script:ApiLog.Clear(); $script:OwnerNames.Clear(); $script:OwnerUpns.Clear(); $script:OwnerState.Clear()
    $script:OwnerLookupFailed = $false
    $script:Usage.Clear(); $script:AgentView = @(); $script:DeepAgentRows = @(); $script:OrphanedAssets = @(); $script:EnvMap = @{}; $script:EnvFacts = @{}; $script:Inventory = $null
    $script:ExceptionsLoaded = $false; $script:ExceptionRows = @(); $script:Kpi.Clear()
    $script:CoverageRecords.Clear(); $script:CoverageGaps = @()
    $script:OfficeFiles = [ordered]@{}; $script:EmptyInventory = $false; $script:InventoryRefused = 0; $script:InventoryFailed = $false
    $script:RunOutcome = $null; $script:DriftModel = $null; $script:BriefFiles = @(); $script:PolicyModel = $null; $script:Executive = $null
    $script:Redaction.Active = $false
    $script:DeveloperEnvironmentDeadlineDefault = $null
}

function Add-KpiFinding {
    Add-Finding -Id '9.4' -Title 'Agents with no authentication' -Status Fail -Severity Critical -Value '2 agents' -Recommendation 'Require sign-in.'
    Add-Finding -Id '3.2' -Title 'Environment inventory' -Status Info -Value '5 environments'
    foreach ($t in 1, 2, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17) { Add-Finding -Id "$t.1" -Title "Area $t check" -Status Pass }
}

# A small tenant whose numbers are the lengths of its lists: five environments, six agents, three orphaned assets, the usage lists and the rule sets of finding 3.7.
function Add-KpiState {
    $e1 = New-TestEnv 'e1' 'Contoso Prod' 'Production' $true 'g1'
    $e2 = New-TestEnv 'e2' 'Dev One' 'Developer' $false
    $e3 = New-TestEnv 'e3' 'Dev Two' 'Developer' $true 'g1'
    $e4 = New-TestEnv 'e4' 'Teams Hub' 'Teams' $false
    $e5 = New-TestEnv 'e5' 'Sandbox Five' 'Sandbox' $false
    $script:EnvMap = @{ e1 = $e1; e2 = $e2; e3 = $e3; e4 = $e4; e5 = $e5 }
    $names = @{ 1 = 'Jane Doe'; 2 = 'John Roe'; 3 = 'Daniel Brooks (disabled)'; 4 = '(deleted account a1111111)' }
    foreach ($n in $names.Keys) { $script:OwnerNames[(& $personId $n)] = $names[$n] }
    $script:OwnerState[(& $personId 3)] = 'Disabled'
    $script:OwnerState[(& $personId 4)] = 'Deleted'
    $makerPost = New-TestOp 'Maker' 'Action' 'PostMessage'
    $makerKnowledge = New-TestOp 'Maker' 'Knowledge' 'Search'
    $userRead = New-TestOp 'User' 'Action' 'GetItems'
    $makerRead = New-TestOp 'Maker' 'Action' 'GetItems'
    $script:AgentView = @(
        (New-TestAgent 1 'HR Bot' $e1 1 -Auth 'None' -Channels 'Demo website')
        (New-TestAgent 2 'Draft Bot' $e1 2 -Auth 'None' -Published '' -Channels '')
        (New-TestAgent 3 'Wide Bot' $e1 1 -Tenant $true)
        (New-TestAgent 4 'Maker Bot' $e1 2 -Ops @($makerPost, $makerKnowledge, $userRead))
        (New-TestAgent 5 'Maker Bot' $e3 1 -Ops @($makerRead))
        (New-TestAgent 6 'Trigger Bot' $e1 2)
    )
    $script:DeepAgentRows = @(
        [pscustomobject]@{ Agent = 'Trigger Bot'; Environment = 'Contoso Prod'; AgentId = (& $agentId 6); Triggers = 'Recurrence'; Autonomous = $true }
        [pscustomobject]@{ Agent = 'HR Bot'; Environment = 'Contoso Prod'; AgentId = (& $agentId 1); Triggers = ''; Autonomous = $false }
    )
    $script:OrphanedAssets = @(
        [pscustomobject]@{ Kind = 'App'; Name = 'Old App'; Owner = (& $personId 3); Env = 'e1'; Type = 'microsoft.powerapps/canvasapps'; Id = '' }
        [pscustomobject]@{ Kind = 'Flow'; Name = 'Old Flow'; Owner = (& $personId 4); Env = 'e2'; Type = 'microsoft.powerautomate/cloudflows'; Id = '' }
        [pscustomobject]@{ Kind = 'Agent'; Name = 'Old Agent'; Owner = (& $personId 3); Env = 'e1'; Type = 'agent'; Id = (& $agentId 9) }
    )
    $advisor = { param($name, $env, $owner, $accessed) [pscustomobject]@{ Name = $name; Environment = $env; Owner = (& $personId $owner); LastAccessed = $accessed; LastModified = '2026-08-16T00:00:00Z'; Users30d = 0; Recommendation = 'Unused for 60 days: quarantine, notify the owner, then delete' } }
    Add-UsageList 'UnusedApps' 'Apps not used' 'Source: Advisor.' @((& $advisor 'Crew App' 'Contoso Prod' 1 '2026-10-10T00:00:00Z'), (& $advisor 'Crew App' 'Contoso Prod' 1 '2026-10-10T00:00:00Z'), (& $advisor 'Old Survey' 'Dev Two' 2 '2026-10-05T00:00:00Z'), (& $advisor 'Third App' 'Contoso Prod' 2 '2026-09-30T00:00:00Z'))
    Add-UsageList 'UnusedSites' 'Sites without traffic' 'Source: Advisor.' @([pscustomobject]@{ Name = 'Safety Hub'; Environment = 'Sandbox Five'; Owner = (& $personId 1); LastAccessed = '2026-10-04T00:00:00Z'; LastModified = '2026-04-18T00:00:00Z'; Recommendation = 'No traffic in 30 days' })
    Add-UsageList 'UnusedAgents' 'Published agents with no credits' 'Source: inventory.' @(
        [pscustomobject]@{ Agent = 'Wide Bot'; Environment = 'Contoso Prod'; Owner = (& $personId 1); Channels = 'Teams'; LastPublished = '2026-09-09T00:00:00Z'; Auth = 'Microsoft Entra' }
        [pscustomobject]@{ Agent = 'Trigger Bot'; Environment = 'Contoso Prod'; Owner = (& $personId 2); Channels = ''; LastPublished = '2026-09-10T00:00:00Z'; Auth = 'Microsoft Entra' }
    )
    Add-UsageList 'UnusedFlows' 'Flows with no runs' 'Source: flow runs.' @([pscustomobject]@{ Flow = 'Nightly Sync'; Environment = 'Contoso Prod'; Owner = (& $personId 2); Trigger = 'Recurrence'; LastRun = ''; LastModified = '2026-05-28T00:00:00Z' })
    $rules = @(
        [pscustomobject]@{ RuleSetId = 'rs1'; Type = 'Sharing'; AppliesTo = 'apps'; FilterType = 'ids'; Environments = 2; Rules = 'a=1'; LastModified = '2026-01-01' }
        [pscustomobject]@{ RuleSetId = 'rs1'; Type = 'SolutionChecker'; AppliesTo = 'solutions'; FilterType = 'ids'; Environments = 2; Rules = 'b=2'; LastModified = '2026-01-01' }
        [pscustomobject]@{ RuleSetId = 'rs2'; Type = 'Sharing'; AppliesTo = 'apps'; FilterType = 'ids'; Environments = 1; Rules = 'c=3'; LastModified = '2026-01-01' }
    )
    Add-Finding -Id '3.7' -Title 'Environment group rule sets configured' -Status Info -Value '2 rule sets' -Evidence $rules
    $k = $script:Kpi
    $k['Environments'] = 5; $k['Managed environments %'] = 50; $k['Environments in a group %'] = 40; $k['Rule-set types configured'] = 2; $k['Data policies'] = 1
    $k['Agents'] = 6; $k['Agents (published)'] = 5; $k['Agents (not published)'] = 1
    $k['Unauthenticated agents'] = 2; $k['Unauthenticated agents (published)'] = 1
    $k['Agents shared with entire tenant'] = 1; $k['Agents shared with entire tenant (published)'] = 1
    $k['Agents using maker credentials'] = 1; $k['Agents using maker credentials (by agent ID)'] = 2; $k['Autonomous agents'] = 1
    $k['Orphaned assets'] = 3; $k['Apps'] = 168; $k['Flows'] = 249; $k['Apps in managed environments'] = 2
    $script:Inventory = New-TestInventory
    $k['Unused apps (Advisor, 60d)'] = 4; $k['Unused apps (distinct, Advisor 60d)'] = 3; $k['Sites without traffic (30d)'] = 1; $k['Sites without traffic (distinct, 30d)'] = 1
    $k['Published agents with no credit use'] = 2; $k['Flows with no runs (sample)'] = 1
}

function Write-TestReport {
    param([string]$Dir, [string[]]$Formats = @('All'), [datetime]$Started = [datetime]'2026-12-04T15:00:00')
    $script:Format = $Formats
    $script:OfficeFiles = [ordered]@{}
    return (Write-Report -Dir $Dir -Started $Started)
}

$root = if ($KeepReportPath) { $KeepReportPath } else { Join-Path ([System.IO.Path]::GetTempPath()) ('ppcs-kpiobjects-' + [guid]::NewGuid().ToString('N')) }
New-Item -ItemType Directory -Force -Path $root | Out-Null
$BaselinePath = ''
$ExceptionsPath = 'exceptions.csv'
$script:HandoffEnabled = $false
$allPages = @{ summary = $true; agents = $true; estate = $true; environments = $true; usage = $true; spend = $true; policies = $true; accepted = $true }
try {
    # ---- 1 and 2: the lists of the numbers, built from the state the checks keep
    Reset-KpiState
    Add-KpiFinding; Add-KpiState
    $model = Get-KpiObjectModel
    $entries = $model.Items
    $noSignIn = $entries['Unauthenticated agents (published)']
    Assert-That ($noSignIn.State -eq 'Listed' -and $noSignIn.Count -eq 1 -and $noSignIn.Rows[0].Name -ceq 'HR Bot' -and $noSignIn.Rows[0].Type -ceq 'Agent' -and $noSignIn.Rows[0].Environment -ceq 'Contoso Prod') 'Published agents that need no sign-in should list the published agent with name, type and environment.'
    Assert-That ($noSignIn.Rows[0].Owner -ceq 'Jane Doe' -and $noSignIn.Rows[0].Detail -ceq 'Published 2026-08-12; channels: Demo website' -and $noSignIn.Rows[0].ObjectId -eq (& $agentId 1) -and $noSignIn.Rows[0].OwnerId -eq (& $personId 1)) "The owner should be a name, the detail should say why the agent is listed and the CSV columns should hold the IDs (got '$($noSignIn.Rows[0].Detail)')."
    $both = $entries['Unauthenticated agents']
    Assert-That ($both.Count -eq 2 -and (@($both.Rows | ForEach-Object { $_.Name }) -join '|') -ceq 'Draft Bot|HR Bot' -and ($both.Rows | Where-Object Name -eq 'Draft Bot').Detail -ceq 'Never published; no channel reported') 'The number that counts drafts too should list the draft with Never published.'
    $orph = $entries['Orphaned assets']
    Assert-That ($orph.State -eq 'Listed' -and $orph.Count -eq 3 -and (@($orph.Rows | ForEach-Object { $_.Type }) -join ',') -ceq 'Agent,App,Flow') 'Apps, flows and agents with no active owner should list every asset, by type.'
    $oldApp = $orph.Rows | Where-Object Name -eq 'Old App'
    $oldFlow = $orph.Rows | Where-Object Name -eq 'Old Flow'
    Assert-That ($oldApp.Environment -ceq 'Contoso Prod' -and $oldApp.Owner -ceq 'Daniel Brooks (disabled)' -and $oldApp.Detail -ceq 'Owner account disabled') 'An orphaned asset should show its environment, its owner and that the account is disabled.'
    Assert-That ($oldFlow.Owner -ceq '(deleted account a1111111)' -and $oldFlow.Detail -ceq 'Owner not found (deleted)' -and $oldFlow.Environment -ceq 'Dev One') 'An orphaned asset whose owner was deleted should say so.'
    $tenant = $entries['Agents shared with entire tenant (published)']
    Assert-That ($tenant.Count -eq 1 -and $tenant.Rows[0].Name -ceq 'Wide Bot' -and $tenant.Rows[0].Detail -match 'shared with the entire tenant') 'Agents shared with everyone should list the agent and say so.'
    $makerId = $entries['Agents using maker credentials (by agent ID)']
    $makerName = $entries['Agents using maker credentials']
    Assert-That ($makerId.Count -eq 2 -and (@($makerId.Rows | ForEach-Object { $_.Name }) -join '|') -ceq 'Maker Bot|Maker Bot') 'The maker credentials number by agent ID should list each agent.'
    Assert-That (($makerId.Rows | Where-Object Environment -eq 'Contoso Prod').Detail -match '1 tool operation run as the builder \(1 write-like\)') 'The list should count the tool operations that run as the builder, and the write-like ones, without the knowledge source.'
    Assert-That ($makerName.Count -eq 1 -and $makerName.Rows[0].Name -ceq 'Maker Bot' -and $makerName.Rows[0].Environment -match 'Contoso Prod; Dev Two|Dev Two; Contoso Prod' -and $makerName.Rows[0].Detail -match '2 tool operations run as the builder; 2 agents share this name') 'The number by name should list one row for the agents that share a name.'
    Assert-That ((@($makerName.Notes) -join ' ') -match 'counts agents by name') 'The number by name should say it counts names.'
    $auto = $entries['Autonomous agents']
    Assert-That ($auto.Count -eq 1 -and $auto.Rows[0].Name -ceq 'Trigger Bot' -and $auto.Rows[0].Detail -match 'trigger: Recurrence' -and $auto.Rows[0].Owner -ceq 'John Roe') 'Autonomous agents should list the agent with its trigger and owner.'
    $unusedRows = $entries['Unused apps (Advisor, 60d)']
    $unusedApps = $entries['Unused apps (distinct, Advisor 60d)']
    Assert-That ($unusedRows.Count -eq 4 -and $unusedApps.Count -eq 3) 'The Advisor rows number lists every row, and the distinct number lists each app once.'
    Assert-That (($unusedApps.Rows | Where-Object Name -eq 'Crew App').Detail -match 'last accessed 2026-10-10; last modified 2026-08-16; 2 Advisor rows' -and ($unusedApps.Rows | Where-Object Name -eq 'Crew App').Owner -ceq 'Jane Doe') 'A distinct app listed by two Advisor rows should say so.'
    Assert-That ($entries['Sites without traffic (distinct, 30d)'].Rows[0].Type -ceq 'Power Pages site' -and $entries['Published agents with no credit use'].Count -eq 2 -and $entries['Flows with no runs (sample)'].Rows[0].Type -ceq 'Flow') 'The usage numbers should list sites, agents and flows.'
    Assert-That (($entries['Published agents with no credit use'].Rows | Where-Object Name -eq 'Trigger Bot').Detail -match 'no channel reported; sign-in: Microsoft Entra') 'A published agent with no credits should show its channels and sign-in.'
    $unmanaged = $entries['Managed environments %']
    $ungrouped = $entries['Environments in a group %']
    Assert-That ((@($unmanaged.Rows | ForEach-Object { $_.Name }) -join '|') -ceq 'Sandbox Five|Dev One' -and ($unmanaged.Rows | Where-Object Name -eq 'Dev One').Detail -ceq 'Developer environment; Managed Environments is off') 'The managed environments number should list the environments that are not managed (the default, production and sandbox ones first), and leave Dataverse for Teams out.'
    Assert-That ($ungrouped.Count -eq 3 -and (@($ungrouped.Rows | ForEach-Object { $_.Name }) -join '|') -ceq 'Sandbox Five|Dev One|Teams Hub' -and ($ungrouped.Rows | Where-Object Name -eq 'Teams Hub').Detail -ceq 'Teams environment; not in an environment group') 'The environment group number should list the environments that are in no group.'
    $ruleTypes = $entries['Rule-set types configured']
    Assert-That ($ruleTypes.Count -eq 2 -and (@($ruleTypes.Rows | ForEach-Object { $_.Name }) -join '|') -ceq 'Sharing|SolutionChecker' -and ($ruleTypes.Rows | Where-Object Name -eq 'Sharing').Detail -ceq '2 rules in 2 rule sets') 'The kinds of group rules should list each kind with its rules and rule sets.'
    $managedApps = $entries['Apps in managed environments']
    $crewApp = $managedApps.Rows | Where-Object Name -eq 'Crew App'
    Assert-That ($managedApps.State -eq 'Listed' -and $managedApps.Count -eq 2 -and (@($managedApps.Rows | ForEach-Object { $_.Name }) -join '|') -ceq 'Crew App|Old Survey') 'Apps in managed environments should list the apps of the managed environments only, not the app of an environment that is not managed or of a Dataverse for Teams one.'
    Assert-That ($crewApp.Type -ceq 'App' -and $crewApp.Environment -ceq 'Contoso Prod' -and $crewApp.Owner -ceq 'Jane Doe' -and $crewApp.Detail -ceq 'Production environment; last modified 2026-08-16' -and $crewApp.ObjectId -ceq 'a0000000-0000-4000-8000-000000000001' -and $crewApp.OwnerId -eq (& $personId 1)) "An app in a managed environment should show its environment, owner and dates, and the CSV columns should hold the IDs (got '$($crewApp.Detail)')."
    foreach ($e in @($entries.Values | Where-Object { $_.State -eq 'Listed' })) {
        $value = [double]$script:Kpi[$e.Key]
        if ($e.Key -notmatch '%$') { Assert-That ($e.Count -eq [int]$value) "The list of '$($e.Key)' should be as long as its number ($value, got $($e.Count))." }
    }
    Assert-That ($entries['Capacity over entitlement (types)'].State -eq 'Missing' -or -not $entries.Contains('Capacity over entitlement (types)')) 'A number whose source was not given should list nothing.'

    # the Spend model's rows: capacity types over the entitlement and the environments that draw on the shared pool
    $script:Kpi['Capacity over entitlement (types)'] = 1
    $script:Kpi['Environments drawing on the credit tenant pool'] = 2
    $spendModel = [pscustomobject]@{
        Capacity = [pscustomobject]@{ State = 'Read'; Row = @(
                [pscustomobject]@{ Label = 'Database'; Units = 'MB'; Total = 1024000; Used = 1273856; Over = 249856; ServiceStatus = 'Overage' }
                [pscustomobject]@{ Label = 'File'; Units = 'MB'; Total = 2048000; Used = 1000; Over = 0; ServiceStatus = 'Available' })
        }
        Entitlement = [pscustomobject]@{ State = 'Read'; Failed = 1; Pool = @(
                [pscustomobject]@{ Environment = 'Contoso Prod'; EnvironmentId = 'e1'; EnvironmentType = 'Production'; Allocated = 0; Consumed = 1200 }
                [pscustomobject]@{ Environment = 'Dev One'; EnvironmentId = 'e2'; EnvironmentType = 'Developer'; Allocated = $null; Consumed = $null })
        }
    }
    $withSpend = (Get-KpiObjectModel -Spend $spendModel).Items
    $cap = $withSpend['Capacity over entitlement (types)']
    Assert-That ($cap.Count -eq 1 -and $cap.Rows[0].Name -ceq 'Database' -and $cap.Rows[0].Type -ceq 'Capacity type' -and $cap.Rows[0].Detail -ceq '1,244.0 GB used of 1,000.0 GB; 244.0 GB over; service status: Overage') "Capacity over the entitlement should list the type with used, total and over (got '$($cap.Rows[0].Detail)')."
    $pool = $withSpend['Environments drawing on the credit tenant pool']
    Assert-That ($pool.Count -eq 2 -and $pool.Rows[0].Name -ceq 'Contoso Prod' -and $pool.Rows[0].Detail -ceq 'Production environment; 0 credits allocated; 1,200 used' -and $pool.Rows[1].Detail -match 'allocation not read; use not read') 'The environments that draw on the credit pool should list their allocation and use, and say Not read.'
    Assert-That ((@($pool.Notes) -join ' ') -match '1 environment did not return its entitlements') 'An environment that did not answer should be named in the note of the pool list.'
    $script:Kpi.Remove('Capacity over entitlement (types)'); $script:Kpi.Remove('Environments drawing on the credit tenant pool')

    # ---- 3: zero, rows that were not kept, and a list that is not as long as its number
    $script:Kpi['Published agents with no credit use'] = 0
    $script:Usage.Remove('UnusedAgents')
    $script:Kpi['Autonomous agents'] = 2
    $script:DeepAgentRows = @()
    $script:Kpi['Orphaned assets'] = 5
    $edge = (Get-KpiObjectModel).Items
    Assert-That ($edge['Published agents with no credit use'].State -eq 'None') 'A number of zero should be None.'
    $noneHtml = Format-KpiObjectHtml -Entry $edge['Published agents with no credit use'] -Pages $allPages
    Assert-That ($noneHtml -ceq "<p class='small objnone'>Nothing found: no published agents with no metered credit use.</p>") "A number of zero should say that nothing was found, not draw an empty box (got '$noneHtml')."
    Assert-That ($edge['Autonomous agents'].State -eq 'Missing' -and (Format-KpiObjectHtml -Entry $edge['Autonomous agents'] -Pages $allPages) -ceq "<p class='small objmiss'>The objects behind this number were not kept in this run, so they are not listed.</p>") 'A number whose rows were not kept should say so instead of drawing an empty list or nothing.'
    Assert-That ($edge['Orphaned assets'].State -eq 'Listed' -and (@($edge['Orphaned assets'].Notes) -join ' ') -match 'The number above counts 5; this list holds 3, because the two were read separately\.') 'A list that is not as long as its number should say so.'
    $script:Kpi['Managed environments %'] = 100
    $script:EnvMap = @{ e1 = (New-TestEnv 'e1' 'Contoso Prod' 'Production' $true) }
    Assert-That ((Get-KpiObjectModel).Items['Managed environments %'].State -eq 'None') 'A percentage of 100 should be None: every environment is managed.'
    Reset-KpiState
    Add-KpiFinding; Add-KpiState

    # ---- 4: what a list says its source did not cover
    $script:Inventory = @{ Agents = [pscustomobject]@{ Ok = $true; Truncated = $true }; Apps = [pscustomobject]@{ Ok = $true; Truncated = $false }; Flows = [pscustomobject]@{ Ok = $true; Truncated = $false } }
    Add-Limitation 'Ownership' 'Disabled-account checks covered 500 of 700 distinct owners; deleted owners were checked for all of them.'
    Add-Limitation 'Agent deep scan' 'Only the first 200 agents were read in Contoso Prod (page cap).'
    Add-CoverageRecord -Key 'flow-runs' -Step 'Flow run history' -Unit 'cloud flow' -Scanned 100 -Total 387 -Cap 100 -Parameter 'FlowRunSampleLimit' 6>$null
    Add-CoverageRecord -Key 'dataverse' -Step 'Dataverse checks' -Unit 'environment' -Scanned 10 -Total 60 -Cap 10 -Parameter 'MaxDataverseEnvironments' 6>$null
    $covered = (Get-KpiObjectModel).Items
    Assert-That ((@($covered['Unauthenticated agents'].Notes) -join ' ') -match 'The agent inventory reached its row cap, so this list may be missing some\.') 'An agent list should say when the agent inventory reached its row cap.'
    Assert-That ((@($covered['Orphaned assets'].Notes) -join ' ') -match 'The agent inventory reached its row cap' -and (@($covered['Orphaned assets'].Notes) -join ' ') -match 'Disabled-account checks covered 500 of 700 distinct owners') 'The orphaned assets should say what the inventory and the owner lookup did not cover.'
    Assert-That ((@($covered['Autonomous agents'].Notes) -join ' ') -match 'Only part of the Dataverse environments was scanned for triggers\. Showing 10 of 60 environments' -and (@($covered['Autonomous agents'].Notes) -join ' ') -match 'Only the first 200 agents were read in Contoso Prod') 'Autonomous agents should say how much of Dataverse was scanned.'
    Assert-That ((@($covered['Flows with no runs (sample)'].Notes) -join ' ') -match 'Only a sample of the flows was checked for runs\. Showing 100 of 387 cloud flows') 'The flows with no runs should say they come from a sample.'
    Assert-That ((@($covered['Unused apps (distinct, Advisor 60d)'].Notes) -join ' ') -match 'Advisor covers managed environments only\.') 'The Advisor numbers should say that Advisor covers managed environments only.'
    $script:Inventory = New-TestInventory -Truncated $true
    Assert-That ((@((Get-KpiObjectModel).Items['Apps in managed environments'].Notes) -join ' ') -match 'The app inventory reached its row cap, so this list may be missing some\.') 'The apps in managed environments should say when the app inventory reached its row cap.'
    $script:Inventory = @{ Agents = [pscustomobject]@{ Ok = $true; Truncated = $true }; Apps = [pscustomobject]@{ Ok = $true; Truncated = $false }; Flows = [pscustomobject]@{ Ok = $true; Truncated = $false } }
    Assert-That ((Get-KpiObjectModel).Items['Apps in managed environments'].State -eq 'Missing') 'A number whose app inventory kept no rows should show no list rather than an empty one.'
    $notesHtml = Format-KpiObjectHtml -Entry $covered['Orphaned assets'] -Pages $allPages
    Assert-That ($notesHtml -match "<p class='small covnote'><b>Coverage:</b> The agent inventory reached its row cap") 'The coverage note should sit above the table.'
    $script:Inventory = $null
    $script:Limitations.Clear(); $script:CoverageRecords.Clear()

    # ---- 6: a number that counts a whole inventory points to the page and the file that list it
    $pageDir = Join-Path $root 'pagefiles'
    New-Item -ItemType Directory -Force -Path $pageDir | Out-Null
    Set-Content -LiteralPath (Join-Path $pageDir 'agent-risk-register.csv') -Value '"Agent"'
    $whole = (Get-KpiObjectModel -Dir $pageDir).Items
    Assert-That ($whole['Agents'].State -eq 'Page' -and $whole['Agents'].File -ceq 'agent-risk-register.csv' -and $whole['Apps'].File -ceq '' -and $whole['Environments'].State -eq 'Page') 'A number that counts a whole inventory should name its file only when the file exists.'
    $pageHtml = Format-KpiObjectHtml -Entry $whole['Agents'] -Pages $allPages
    Assert-That ($pageHtml -ceq "<p class='small objwhere'>Listed in full on <a href='#agents'>the Agents page</a> and in agent-risk-register.csv.</p>") "A whole inventory should point to its page and its file (got '$pageHtml')."
    $publishedHtml = Format-KpiObjectHtml -Entry $whole['Agents (published)'] -Pages $allPages
    Assert-That ($publishedHtml -ceq "<p class='small objwhere'>Listed in full on <a href='#agents'>the Agents page</a> and in agent-risk-register.csv. The Published column says which agents were published.</p>") "A number that counts part of an inventory should say which column tells its objects from the rest (got '$publishedHtml')."
    Assert-That ((Format-KpiObjectHtml -Entry $whole['Apps'] -Pages $allPages) -ceq "<p class='small objwhere'>Listed in full on <a href='#estate'>the Estate page</a>.</p>" -and (Format-KpiObjectHtml -Entry $whole['Agents'] -Pages @{ summary = $true }) -ceq '') 'A link should go only to a page that exists, and a missing page should leave nothing.'
    $ledger = @(Get-KpiLedgerGroup -Pages $allPages)
    $appsRow = @($ledger | ForEach-Object { $_.Rows } | Where-Object { $_.Key -eq 'Apps' })[0]
    Assert-That ($appsRow.Href -ceq '#estate') 'Apps and Flows should link to the Estate page, which lists them.'
    Remove-Item -LiteralPath $pageDir -Recurse -Force

    # ---- 5, 7 and the two named examples in a whole report: a long list, the CSV file, the Word section and the appendix
    Reset-KpiState
    Add-KpiFinding; Add-KpiState
    $bulk = foreach ($n in 1..127) { [pscustomobject]@{ Kind = $(if ($n % 2) { 'App' } else { 'Flow' }); Name = "Bulk asset $n"; Owner = (& $personId 3); Env = 'e1'; Type = 'x'; Id = '' } }
    $script:OrphanedAssets = @($script:OrphanedAssets) + @($bulk)
    $script:Kpi['Orphaned assets'] = 130
    $dir = Join-Path $root 'report'
    $htmlPath = Write-TestReport -Dir $dir -Formats @('All')
    $html = [System.IO.File]::ReadAllText($htmlPath)
    $sum = Get-SummarySection $html
    $plain = ConvertTo-PlainText $sum
    Assert-That ($sum -match "<a href='#agents'>Published agents that need no sign-in</a></dt><dd class='v'>1</dd>" -and $sum -match "<summary>Show the 1 published agent that needs no sign-in</summary>") 'The Summary should list the agent under Published agents that need no sign-in.'
    Assert-That ($sum -match "<dt>Apps, flows and agents with no active owner</dt><dd class='v'>130</dd>" -and $sum -match '<summary>Show the 130 apps, flows and agents with no active owner</summary>') 'The Summary should list the assets under Apps, flows and agents with no active owner.'
    $orphanSummary = 'Show the 130 apps, flows and agents with no active owner'
    Assert-That ((Get-ListRowCount $sum $orphanSummary) -eq 100) "A long list should show 100 rows on the page (got $(Get-ListRowCount $sum $orphanSummary))."
    Assert-That ($plain -match 'Showing the first 100 of 130\. The full list is in key-number-objects\.csv\.' -and $sum -match "data-more='100' data-label='objects'>Show all 100 objects") 'A long list should say Showing N of M, name the file and offer to show the rows it has.'
    Assert-That ($plain -match 'It is listed here and in key-number-objects\.csv\.' -and $plain -match 'More about each one on the Agents page') 'A short list should say that it is complete and where the file is.'
    $headline = $sum.Substring(0, $sum.IndexOf('<summary>All numbers</summary>'))
    Assert-That ($headline -match "<summary>Show the 1 published agent that needs no sign-in</summary>" -and $headline -match 'Show the 130 apps, flows and agents with no active owner') 'The headline numbers should show their lists without opening All numbers.'
    Assert-That ($sum -match 'Show the 2 agents that need no sign-in' -and $sum -match 'Show the 2 agents whose tools use the builder&#39;s access' -and $sum -match 'Show the 1 agent name whose tools use the builder&#39;s access' -and $sum -match 'Show the 2 apps in managed environments') 'All numbers should list the other numbers too.'
    Assert-That ($sum -notmatch '<script|onclick=|onerror=') 'The lists should add no script and no handler to the page.'
    $csvPath = Join-Path $dir 'key-number-objects.csv'
    $csv = Read-CsvFile $csvPath
    Assert-That (Test-Path -LiteralPath $csvPath) 'key-number-objects.csv should be written.'
    $expectRows = 0
    foreach ($e in @((Get-KpiObjectModel -Dir $dir).Items.Values | Where-Object { $_.State -eq 'Listed' })) { $expectRows += $e.Count }
    Assert-That ($csv.Count -eq $expectRows -and $expectRows -gt 130) "The CSV file should hold every row of every list ($expectRows expected, got $($csv.Count))."
    Assert-That (@($csv | Where-Object { $_.KeyNumber -eq 'Apps, flows and agents with no active owner' }).Count -eq 130 -and @($csv | Where-Object { $_.KeyNumber -eq 'Published agents that need no sign-in' }).Count -eq 1) 'The CSV file should hold the complete list of the long number and of the two named numbers.'
    $header = (Get-Content -LiteralPath $csvPath -TotalCount 1)
    Assert-That ($header -ceq '"KeyNumber","Listed","Type","Name","Environment","Owner","Detail","OwnerId","ObjectId"') "The CSV file should have the documented columns (got $header)."
    $hr = $csv | Where-Object { $_.KeyNumber -eq 'Published agents that need no sign-in' }
    Assert-That ($hr.Name -ceq 'HR Bot' -and $hr.Owner -ceq 'Jane Doe' -and $hr.OwnerId -eq (& $personId 1) -and $hr.ObjectId -eq (& $agentId 1) -and $hr.Type -ceq 'Agent' -and $hr.Listed -ceq 'published agents that need no sign-in') 'The CSV row should hold the name, the owner, both IDs and what the list is.'
    $gap = $csv | Where-Object { $_.KeyNumber -eq 'Managed environments' -and $_.Name -eq 'Dev One' }
    Assert-That ($gap.Listed -ceq 'environments that are not managed' -and $gap.Type -ceq 'Environment') 'A percentage lists what it does not cover, and the Listed column should say so: a row under Managed environments is an environment that is not managed.'
    $json = Get-Content -LiteralPath (Join-Path $dir 'run-summary.json') -Raw | ConvertFrom-Json
    Assert-That (@($json.ReportFiles) -contains 'key-number-objects.csv') 'run-summary.json should list the file.'
    $fileRows = @(Get-ReportFileRow)
    Assert-That (@($fileRows | Where-Object { $_[0] -ceq 'key-number-objects.csv' }).Count -eq 1) 'The appendix should list key-number-objects.csv once.'
    $appendix = $sum.Length -gt 0 -and $html.Contains('<th>key-number-objects.csv</th>')
    Assert-That $appendix 'The Appendix of the page should name the file.'
    $docText = Get-VisibleText (Join-Path $dir 'report.docx')
    Assert-That ($docText -match 'Objects behind the key numbers' -and $docText -match 'Published agents that need no sign-in \(1 listed\)' -and $docText -match 'Apps, flows and agents with no active owner \(130 listed\)') 'The Word report should have the section with the same lists.'
    Assert-That ($docText -match 'Showing the first 10 of 130\. The full list is in key-number-objects\.csv\.' -and $docText -match 'The objects behind these numbers are listed in the section Objects behind the key numbers and in key-number-objects\.csv') 'The Word report should show a bounded part of a long list and name the file.'
    Assert-That ($docText -match 'HR Bot' -and $docText -match 'Daniel Brooks \(disabled\)' -and $docText -match 'Managed environments: 2 environments that are not managed') 'The Word report should list the agent, the owner and the environments that are not managed.'
    Assert-That ($docText -match 'Numbers that count a whole inventory' -and $docText -match 'agent-risk-register\.csv' -and $docText -match 'The Published column says which agents were published\.') 'The Word report should name where an inventory number is listed in full, and which column tells its objects from the rest.'
    Assert-That ($docText -match 'Apps in managed environments \(2 listed\)' -and $docText -match 'Old Survey') 'The Word report should list the apps in managed environments.'
    $deckText = Get-VisibleText (Join-Path $dir 'report.pptx')
    Assert-That ($deckText.Length -gt 1000) 'The deck should still be written.'
    $dirDocx = Join-Path $root 'docx-only'
    $script:DeepAgentRows = @(); $script:Kpi['Autonomous agents'] = 2
    $null = Write-TestReport -Dir $dirDocx -Formats @('Docx')
    $docxOnlyText = Get-VisibleText (Join-Path $dirDocx 'report.docx')
    Assert-That ((Test-Path -LiteralPath (Join-Path $dirDocx 'key-number-objects.csv')) -and -not (Test-Path -LiteralPath (Join-Path $dirDocx 'report.html')) -and $docxOnlyText -match 'Objects behind the key numbers') 'A Word-only run should still write the CSV file and have the section.'
    Assert-That ($docxOnlyText -match 'Not listed, because the objects behind these numbers were not kept in this run: Agents that start from an external trigger\.') 'The Word report should name a number whose objects were not kept, not leave it out silently.'

    # ---- 8: hostile text is inert in all three formats
    Reset-KpiState
    Add-KpiFinding; Add-KpiState
    $hostileEnv = New-TestEnv 'e9' ([string]$bad['Handler']) 'Sandbox' $false
    $script:EnvMap['e9'] = $hostileEnv
    $script:OwnerNames[(& $personId 7)] = [string]$bad['Marks']
    $evil = foreach ($key in $bad.Keys) { $i = $script:AgentView.Count + 1; New-TestAgent (20 + $i) ([string]$bad[$key]) $hostileEnv 7 -Auth 'None' -Channels ([string]$bad['Script']) }
    $script:AgentView = @($script:AgentView) + @($evil)
    $script:Kpi['Unauthenticated agents'] = 2 + @($evil).Count
    $script:Kpi['Unauthenticated agents (published)'] = 1 + @($evil).Count
    $script:OrphanedAssets = @($script:OrphanedAssets) + @([pscustomobject]@{ Kind = 'App'; Name = [string]$bad['Script']; Owner = (& $personId 7); Env = 'e9'; Type = 'x'; Id = '' })
    $script:Kpi['Orphaned assets'] = 4
    $hostileApp = [pscustomobject]@{ name = 'a0000000-0000-4000-8000-000000000009'; type = 'microsoft.powerapps/canvasapps'; properties = [pscustomobject]@{ displayName = [string]$bad['Handler']; environmentId = 'e1'; ownerId = (& $personId 7); lastModifiedAt = '2026-08-16T00:00:00Z' } }
    $script:Inventory = New-TestInventory -ExtraApps @($hostileApp)
    $script:Kpi['Apps in managed environments'] = 3
    $dir = Join-Path $root 'hostile'
    $htmlPath = Write-TestReport -Dir $dir -Formats @('All')
    $html = [System.IO.File]::ReadAllText($htmlPath)
    $sum = Get-SummarySection $html
    Assert-That ($sum -notmatch '<script>alert|<img[\s>]|<[^>]+\sonerror=' -and $sum -match '&lt;script&gt;alert\(1\)&lt;/script&gt;' -and $sum -match '&lt;img src=x onerror=alert\(1\)&gt;') 'Markup in a name, an environment or a channel should be encoded in the lists of the page.'
    Assert-That ($sum -match 'A &amp; B &lt; C &gt; D &quot;quoted&quot; &#39;single&#39;') 'Quotes, ampersands and angle brackets in an owner name should be encoded.'
    $appList = Get-ListHtml $sum 'Show the 3 apps in managed environments'
    Assert-That ($appList -match '&lt;img src=x onerror=alert\(1\)&gt;' -and $appList -match 'A &amp; B &lt; C &gt; D &quot;quoted&quot; &#39;single&#39;' -and $appList -notmatch '<img[\s>]') 'The apps in managed environments should be encoded like every other list: markup in an app name and in an owner name stays text.'
    Assert-That (([regex]::Matches($html, '<script')).Count -eq 2 -and $html -match '<meta http-equiv=.Content-Security-Policy') 'The page should keep its two inline scripts and its Content-Security-Policy.'
    $raw = [System.IO.File]::ReadAllText((Join-Path $dir 'key-number-objects.csv'))
    $cells = @(Import-Csv -LiteralPath (Join-Path $dir 'key-number-objects.csv') -Encoding UTF8 | ForEach-Object { $_.PSObject.Properties | ForEach-Object { [string]$_.Value } })
    Assert-That (@($cells | Where-Object { $_ -match '^[=+\-@]' -and $_ -notmatch '^-?\d+(\.\d+)?$' }).Count -eq 0) 'No cell of the CSV file may start a formula.'
    Assert-That ($raw.Contains("'=cmd|' /C calc'!A0")) 'A name that starts with = should be written with the apostrophe prefix.'
    $docParts = Read-ZipPart (Join-Path $dir 'report.docx')
    $allXml = ($docParts.GetEnumerator() | ForEach-Object { [string]$_.Value }) -join "`n"
    Assert-That ($allXml -notmatch '<script|</script|<img src=x') 'The Word report should hold no markup from the tenant.'
    Assert-That ($allXml -match '&lt;script&gt;alert\(1\)&lt;/script&gt;' -and $allXml -notmatch 'LONGTEXT(LONGTEXT){300}') 'The Word report should show the escaped text and cut a very long name.'
    Assert-That (-not (Select-String -InputObject (Get-VisibleText (Join-Path $dir 'report.docx')) -Pattern '[\u0000-\u0008\u000B\u000C\u000E-\u001F]' -Quiet)) 'Control characters from the tenant should be removed from the Word report.'

    # ---- 9: -Redact
    Reset-KpiState
    Add-KpiFinding; Add-KpiState
    $script:Redaction.Active = $true
    try {
        $dir = Join-Path $root 'redacted'
        $htmlPath = Write-TestReport -Dir $dir -Formats @('All')
        $files = @(Get-ChildItem -LiteralPath $dir -File -Recurse | Where-Object { $_.Extension -in '.csv', '.json', '.html' })
        $text = (($files | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n") + "`n" + (Get-VisibleText (Join-Path $dir 'report.docx')) + "`n" + (Get-VisibleText (Join-Path $dir 'report.pptx'))
        foreach ($needle in 'HR Bot', 'Draft Bot', 'Maker Bot', 'Trigger Bot', 'Old App', 'Old Flow', 'Old Agent', 'Crew App', 'Old Survey', 'Daniel Brooks', 'Jane Doe', 'John Roe', 'Contoso Prod', 'Dev One', 'Sandbox Five', 'Safety Hub', 'Nightly Sync', 'jane.doe@contoso.example', (& $personId 1), (& $agentId 1), 'a0000000-0000-4000-8000-000000000001') {
            Assert-That ($text -notmatch [regex]::Escape($needle)) "Redacted: '$needle' should not appear in the lists of any format."
        }
        Assert-That ((Test-Path -LiteralPath (Join-Path $dir 'key-number-objects.csv')) -and (Read-CsvFile (Join-Path $dir 'key-number-objects.csv')).Count -gt 20) 'The redacted run should still write the file with the same rows.'
        Assert-That ((Get-SummarySection ([System.IO.File]::ReadAllText($htmlPath))) -match 'Show the 1 published agent that needs no sign-in') 'The redacted Summary should still list the agents.'
        $check = Test-RedactionOutput -Dir $dir
        Assert-That ($check.Count -eq 0) "The post-write check should find nothing in the redacted folder (found $($check.Count) in $(@($check.Survivors | ForEach-Object { $_.File }) -join ', '))."
    }
    finally { $script:Redaction.Active = $false }

    # ---- 10: thousands of objects
    Reset-KpiState
    Add-KpiFinding; Add-KpiState
    $many = foreach ($n in 1..6000) { [pscustomobject]@{ Kind = @('App', 'Flow', 'Agent')[$n % 3]; Name = "Asset number $n"; Owner = (& $personId 3); Env = 'e1'; Type = 'x'; Id = '' } }
    $script:OrphanedAssets = @($many)
    $script:Kpi['Orphaned assets'] = 6000
    $manyApps = foreach ($n in 1..6000) { [pscustomobject]@{ name = ('a0000000-0000-4000-8000-{0:D12}' -f (100 + $n)); type = 'microsoft.powerapps/canvasapps'; properties = [pscustomobject]@{ displayName = "Managed app $n"; environmentId = 'e1'; ownerId = (& $personId 1); lastModifiedAt = '2026-08-16T00:00:00Z' } } }
    $script:Inventory = New-TestInventory -ExtraApps @($manyApps)
    $script:Kpi['Apps in managed environments'] = 6002
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $bigModel = Get-KpiObjectModel
    $seconds = $sw.Elapsed.TotalSeconds
    Assert-That ($bigModel.Items['Orphaned assets'].Count -eq 6000 -and $bigModel.Items['Apps in managed environments'].Count -eq 6002 -and $seconds -lt 20) "The lists of a tenant with thousands of orphaned assets and apps should build in seconds (took $([math]::Round($seconds, 1)) s)."
    $sw.Restart()
    $htmlPath = Write-TestReport -Dir (Join-Path $root 'large') -Formats @('Html')
    $sum = Get-SummarySection ([System.IO.File]::ReadAllText($htmlPath))
    Assert-That ($sum.Length -lt 400KB -and $sum -match 'Showing the first 100 of 6,000\.') "The Summary of a large tenant should stay small and say Showing the first 100 of 6,000 (size $([int]($sum.Length / 1KB)) KB)."
    Assert-That ((Read-CsvFile (Join-Path $root 'large\key-number-objects.csv') | Where-Object { $_.KeyNumber -eq 'Apps, flows and agents with no active owner' }).Count -eq 6000 -and (Read-CsvFile (Join-Path $root 'large\key-number-objects.csv') | Where-Object { $_.KeyNumber -eq 'Apps in managed environments' }).Count -eq 6002) 'The CSV file should hold all 6,000 orphaned assets and all 6,002 apps in managed environments.'
    Assert-That ($sw.Elapsed.TotalSeconds -lt 120) "A large tenant should take well under two minutes (took $([int]$sw.Elapsed.TotalSeconds) s)."
}
finally { if (-not $KeepReportPath -and (Test-Path -LiteralPath $root)) { Remove-Item -LiteralPath $root -Recurse -Force } }

"Ran $checks checks."
if ($failures.Count) {
    $failures | Select-Object -First 60 | ForEach-Object { Write-Warning $_ }
    if ($failures.Count -gt 60) { Write-Warning "$($failures.Count - 60) more failure(s) not shown." }
    exit 1
}
'The key numbers list the objects behind them in the Summary, the Word report and key-number-objects.csv, as expected.'
exit 0
