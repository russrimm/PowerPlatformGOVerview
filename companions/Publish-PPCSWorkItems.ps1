<#
.SYNOPSIS
    Publishes the open findings of a finished GOVerview review to Azure DevOps or Jira as work items, and keeps them in step on every later run.

.DESCRIPTION
    The review script (Invoke-PPCSReview.ps1) is read-only and writes workitems-azure-devops.csv and workitems-jira.csv for a person to import by hand. Imported again
    every month, those files create duplicates and never close what was fixed. This companion does the same job without a person: it reads findings.json of a run folder
    and creates, updates, closes and reopens work items so that the tracker always shows the findings that are open now.

    How it stays idempotent. Every item it creates carries two tags (Azure DevOps) or labels (Jira): ppcs-governance (the tool) and a stable key,
    ppcs-key-<tenant>-<check>-<title hash>, for example ppcs-key-5d2f7a1c-9-1-3fa9c1d2. The tenant part is the first eight characters of the tenant ID (or -TenantKey),
    the check part is the finding ID (9.1 becomes 9-1) and the hash is the first eight characters of the SHA-256 of the finding title. On a rerun the script reads the items
    that carry ppcs-governance and matches them to the findings by that key:
      - an open finding with no item: the item is created;
      - an item whose finding is unchanged: nothing is written (the description ends with a content fingerprint, ppcs-fp:<8 characters>);
      - an item whose severity or text changed: its title, priority, description and ppcs tags are updated (your comments, assignee, state and own tags are kept);
      - a finding that is no longer open (Pass, Info, an accepted risk, rolled up under another finding, or no longer reported): the item is moved to its closed
        state, with a comment;
      - a finding that is open again after its item was closed: the item is reopened with a comment (no second item is created).
    It never deletes anything, and it never changes an item that does not carry its tags (and, on Azure DevOps, only if the item is still at the revision that was read). A finding
    that could not be verified (Not verified) leaves its item as it is, and so does every item of a check that has a Not verified row in the run, whatever the title of that row.
    An item is closed because a finding is "no longer reported" only when the run was a complete one (run-summary.json shows a Standard or Deep profile, no skip switch, and an
    outcome of OK): findings that a Quick profile, a skip switch or an INCOMPLETE run left out do not close anything.

    Which findings. The same open findings as the CSV hand-off, in the same priority order, rolled up in the same way (findings that share a RollupKey become one item,
    and the others are listed under "Also counted in"; the finding that stands for the group is the first one that is in scope): status Fail, and with -IncludeWarning also
    Warning, at -MinimumSeverity or above. The scope decides which items are created and reopened; an item that exists is kept up to date and closed whatever the scope is.
    An Azure DevOps item in a state of the Resolved category is still open work: it is kept up to date and closed when its finding passes, and never reopened.

    DRY RUN IS THE DEFAULT. Without -Apply the script prints the plan (the counts of create, update, close, reopen and unchanged items, then one line for each item
    that will change, with the check ID and title; add -Verbose to list the unchanged items too) and makes no write call. To tell what exists, it does make read calls
    (a query for the tagged items and, for Azure DevOps, the states of the work item type) when you have supplied credentials, also in a dry run. Without credentials a dry
    run prints an offline plan that assumes the project holds none of these items. -Apply stops before the first write when the plan has more changes than -MaxChanges.
    -WhatIf with -Apply shows each write without making it, and -Confirm asks before each one.

    Credentials come from environment variables, never from a parameter, and are sent only to the host of -OrganizationUrl or -SiteUrl over https:
      Azure DevOps  PPCS_ADO_PAT    a personal access token (HTTP Basic), scope Work Items: Read & write (vso.work_write); Work Items: Read (vso.work) is enough for a dry run
                    PPCS_ADO_TOKEN  or a Microsoft Entra access token for the Azure DevOps resource 499b84ac-1321-427f-aa17-267ca6975798 (Bearer); it wins when both are set
      Jira Cloud    PPCS_JIRA_USER  the Atlassian account email, with PPCS_JIRA_TOKEN, an API token (HTTP Basic)
      Jira Data Center and Server  PPCS_JIRA_PAT  a personal access token (Bearer; Jira 8.14 or later)
    A redirect is never followed (so a credential cannot be sent to another host), every request has a timeout, and HTTP 429 is retried up to four times after the time named in
    Retry-After (at most two minutes). HTTP 503 is retried the same way for a read or an update; a create, a transition or a comment is reported instead, because it may already
    have been done and a repeat could make it twice (the next run finds what exists by its key).

    Text in a finding can come from a maker in the tenant (names of apps, agents and flows), so it is treated as hostile: it is HTML-encoded for Azure DevOps, built into
    Atlassian Document Format nodes for Jira Cloud (never concatenated markup), escaped for Jira wiki markup on Data Center, stripped of control and bidirectional
    characters and cut on a sentence boundary when it is longer than a field may be (the item says so, the full text stays in findings.json). Links are made only for Microsoft
    Learn pages and for -ReportUrl. A run folder made with -Redact is published as it is, redacted.

    This script is a companion, not part of the review: the review never starts it and never contacts Azure DevOps or Jira. It is written from the vendors' REST references
    and tested against local mock servers only; it has not been run against a live Azure DevOps organization or Jira site. See docs\trackers.md.

.PARAMETER RunFolder
    The folder of a finished review (PPCS-Review-<timestamp>): findings.json is read from it, and run-summary.json (tenant, run date, whether the run was complete) when
    present. A folder that holds several PPCS-Review-* folders, for example <root>\<tenant>, also works: the latest one is used.

.PARAMETER Target
    AzureDevOps or Jira.

.PARAMETER OrganizationUrl
    Azure DevOps: the organization address, https://dev.azure.com/<organization> (https only).

.PARAMETER Project
    Azure DevOps: the project name or ID.

.PARAMETER WorkItemType
    Azure DevOps: the type of the work items to create (default Task). It needs a Description field.

.PARAMETER AreaPath
    Azure DevOps: the area path of new items (default: the project's default). Not changed on an item that exists.

.PARAMETER IterationPath
    Azure DevOps: the iteration path of new items (default: the project's default). Not changed on an item that exists.

.PARAMETER AdoApiVersion
    Azure DevOps: the REST API version to send (default 7.1). Azure DevOps Services is what this was written for; Azure DevOps Server accepts the same requests at its
    own address when it supports the version (Azure DevOps Server 2022 lists 7.0), which has not been verified.

.PARAMETER SiteUrl
    Jira: the site address: https://<site>.atlassian.net for Jira Cloud, https://api.atlassian.com/ex/jira/<cloud ID> for an API token with scopes, or the address of a
    Data Center or Server site (https only).

.PARAMETER ProjectKey
    Jira: the project key, for example GOV.

.PARAMETER IssueType
    Jira: the issue type to create (default Task).

.PARAMETER JiraEdition
    Auto (default: Cloud for atlassian.net and api.atlassian.com, otherwise DataCenter), Cloud (REST API v3, Atlassian Document Format) or DataCenter (REST API v2, wiki
    markup; Jira Data Center and Server).

.PARAMETER Resolution
    Jira: the resolution to set when a closing transition asks for one (default Done).

.PARAMETER ClosedState
    The state or status to move a fixed item to. Azure DevOps: the state name; default the first state of the work item type in the Completed category (Closed, Done).
    Jira: the status name; default the first transition the item offers to a status in the Done category.

.PARAMETER ReopenState
    The state or status to move a regressed item to. Azure DevOps: default the first state in the Proposed category (New, To Do). Jira: default the first transition to a
    status in the To Do category.

.PARAMETER Tag
    Extra tags (Azure DevOps) or labels (Jira) for new items, for example -Tag governance, q4. Spaces and separators are removed. The ppcs tags are always added.

.PARAMETER MinimumSeverity
    The lowest severity to create or reopen items for: Critical, High (default), Medium or Low.

.PARAMETER IncludeWarning
    Also publish Warning findings (partly met). Without it only Fail findings are published.

.PARAMETER ReportUrl
    An https address where the report is published; every item links to it.

.PARAMETER Assign
    A JSON file that maps an owner role to a user or a team, for example { "Power Platform admin": "alice@contoso.com", "Governance lead": { "User": "bob@contoso.com", "AreaPath":
    "Governance\\Leads", "Component": "Governance" } }. A text is a user. An object may hold User, AreaPath (Azure DevOps: the area path of the team that owns the work; it wins over
    -AreaPath for items of that role) and Component (Jira: a component of the project); what a target does not use is ignored, and the plan says so. Used when an item is created.
    A user is what the tracker expects: Azure DevOps a sign-in address or display name; Jira Cloud an account ID; Jira Data Center a user name. The area paths and components must
    already exist. Default: nobody is assigned and no team is set.

.PARAMETER TenantKey
    The tenant part of the key (letters and digits, up to 24). Default: the first eight characters of the tenant ID in run-summary.json. A run folder made with -Redact has the
    same tenant pseudonym as every other redacted run, so -Apply refuses it without this parameter (two tenants would share every key, and one run would close the items of
    the other): pass a short name for the tenant, and use the same one every time. It also keeps one key for redacted and unredacted runs of the same tenant.

.PARAMETER SkipPriority
    Do not set the priority (for a work item type or a Jira create screen that has no Priority field). The severity stays in the description and in a ppcs-severity tag.

.PARAMETER Apply
    Write to the tracker. Without it nothing is written.

.PARAMETER MaxChanges
    The most changes (create, update, close and reopen) one run may make (default 100). A larger plan stops before the first write; raise it after you have read the plan.

.PARAMETER TimeoutSec
    The time limit for one request, in seconds (default 60).

.PARAMETER ResultPath
    Write what was done (and failed) to this JSON file: item keys, tracker IDs and addresses, never a secret. The file is written over nothing or over an earlier result of this
    script, never over another file (findings.json, for example), and not with -WhatIf.

.PARAMETER PassThru
    Return the plan and the result as an object.

.EXAMPLE
    $env:PPCS_ADO_PAT = '<a personal access token>'
    .\companions\Publish-PPCSWorkItems.ps1 -RunFolder .\PPCS-Review-20261214-100000 -Target AzureDevOps -OrganizationUrl https://dev.azure.com/contoso -Project Governance

    Dry run: prints the plan and writes nothing.

.EXAMPLE
    .\companions\Publish-PPCSWorkItems.ps1 -RunFolder .\PPCS-Review-20261214-100000 -Target AzureDevOps -OrganizationUrl https://dev.azure.com/contoso -Project Governance -AreaPath 'Governance\Power Platform' -Apply -MaxChanges 200

    Publishes the plan, up to 200 changes.

.EXAMPLE
    $env:PPCS_JIRA_USER = 'alice@contoso.com'; $env:PPCS_JIRA_TOKEN = '<an API token>'
    .\companions\Publish-PPCSWorkItems.ps1 -RunFolder D:\reviews\contoso -Target Jira -SiteUrl https://contoso.atlassian.net -ProjectKey GOV -IncludeWarning -MinimumSeverity Medium -Apply

    Publishes Fail and Warning findings of severity Medium or above to Jira Cloud, from the latest run under D:\reviews\contoso.

.EXAMPLE
    $env:PPCS_JIRA_PAT = '<a personal access token>'
    .\companions\Publish-PPCSWorkItems.ps1 -RunFolder .\PPCS-Review-20261214-100000 -Target Jira -SiteUrl https://jira.contoso.com -ProjectKey GOV -JiraEdition DataCenter

    Dry run against a Jira Data Center site.

.NOTES
    Permissions. Azure DevOps: the identity behind the credential needs "View work items in this node" and "Edit work items in this node" on the area path, and "Create tag definition"
    on the project to add the ppcs tags (Contributors have all three by default). Jira: Browse projects, Create issues, Edit issues, Transition issues and Add comments in the project
    (classic scopes read:jira-work and write:jira-work for a token with scopes).
    Consistency. Jira search is eventually consistent: an issue created a moment ago may not be found by the next search. After it creates issues the script asks the search for the
    last one, for at most a minute, and says so when the search is still behind: then wait a few minutes before running again.
    Concurrency. An Azure DevOps change is made only if the item is still at the revision that was read. Jira has no such check, so an issue that a person edits in the moments
    between the read and the write can be overwritten.
    Clean up. Everything this script creates carries ppcs-governance (and ppcs-key-<tenant>-...): query that tag or label to find it, and delete it there if the wrong project was used.

.LINK
    docs\trackers.md
#>
#requires -Version 7.0
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [Parameter(Position = 0)]
    [string]$RunFolder,

    [ValidateSet('AzureDevOps', 'Jira')]
    [string]$Target,

    [string]$OrganizationUrl,
    [string]$Project,
    [string]$WorkItemType = 'Task',
    [string]$AreaPath,
    [string]$IterationPath,
    [string]$AdoApiVersion = '7.1',

    [string]$SiteUrl,
    [string]$ProjectKey,
    [string]$IssueType = 'Task',
    [ValidateSet('Auto', 'Cloud', 'DataCenter')]
    [string]$JiraEdition = 'Auto',
    [string]$Resolution = 'Done',

    [string]$ClosedState,
    [string]$ReopenState,
    [Alias('Label')]
    [string[]]$Tag = @(),
    [ValidateSet('Critical', 'High', 'Medium', 'Low')]
    [string]$MinimumSeverity = 'High',
    [switch]$IncludeWarning,
    [string]$ReportUrl,
    [string]$Assign,
    [string]$TenantKey,
    [switch]$SkipPriority,

    [switch]$Apply,
    [ValidateRange(1, 100000)]
    [int]$MaxChanges = 100,
    [ValidateRange(5, 600)]
    [int]$TimeoutSec = 60,
    [string]$ResultPath,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'

# The parameters are read once, here, into one table: everything below takes what it needs from it or from its own parameters.
$script:Opt = [ordered]@{
    RunFolder = $RunFolder; Target = $Target; OrganizationUrl = $OrganizationUrl; Project = $Project; WorkItemType = $WorkItemType; AreaPath = $AreaPath
    IterationPath = $IterationPath; AdoApiVersion = $AdoApiVersion; SiteUrl = $SiteUrl; ProjectKey = $ProjectKey; IssueType = $IssueType; JiraEdition = $JiraEdition
    Resolution = $Resolution; ClosedState = $ClosedState; ReopenState = $ReopenState; Tag = @($Tag)
    # ValidateSet accepts any case and keeps what was typed, so the severity is put in the spelling that the lookups below expect.
    MinimumSeverity = @('Critical', 'High', 'Medium', 'Low' | Where-Object { $_ -ieq $MinimumSeverity })[0]
    IncludeWarning = [bool]$IncludeWarning; ReportUrl = $ReportUrl; Assign = $Assign; TenantKey = $TenantKey; SkipPriority = [bool]$SkipPriority
    Apply = [bool]$Apply; MaxChanges = $MaxChanges; TimeoutSec = $TimeoutSec; ResultPath = $ResultPath; PassThru = [bool]$PassThru
}

# ------------------------------------------------------------------ constants and state
$script:ToolTag = 'ppcs-governance'
$script:ResultGenerator = 'GOVerview work item publisher'
$script:KeyPrefix = 'ppcs-key-'
$script:SeverityOrder = @('Critical', 'High', 'Medium', 'Low')
$script:AdoPriority = @{ Critical = 1; High = 2; Medium = 3; Low = 4 }
$script:JiraPriority = @{ Critical = 'Highest'; High = 'High'; Medium = 'Medium'; Low = 'Low' }
$script:MaxTitle = 255
$script:MaxField = @{ Found = 3000; Recommendation = 3000; Why = 1500; Area = 200; Role = 100; LinkTitle = 150; Comment = 1000 }
$script:MaxRetry = 4
$script:SearchWaitSeconds = 60
$script:SearchPollSeconds = 5
$script:Conn = $null
$script:Secret = @()
$script:CutCount = 0
$script:Notes = New-Object 'System.Collections.Generic.List[string]'
# Tests dot-source or run this script in their own session and set a global variable that allows http for a loopback address. There is no parameter or environment
# variable for it: only code that already runs in this session can set it, so a real run over http to anything else is always refused.
$script:AllowLoopbackHttp = $false
$testSeam = Get-Variable -Name 'PPCSWorkItemTestSeam' -Scope Global -ValueOnly -ErrorAction SilentlyContinue
if ($testSeam -is [hashtable] -and $testSeam['AllowLoopbackHttp'] -eq $true) {
    $script:AllowLoopbackHttp = $true
    # The same variable shortens the wait for Jira search, which a test cannot spend a minute on.
    if ($testSeam['SearchPollSeconds'] -is [int]) { $script:SearchPollSeconds = [int]$testSeam['SearchPollSeconds'] }
    if ($testSeam['SearchWaitSeconds'] -is [int]) { $script:SearchWaitSeconds = [int]$testSeam['SearchWaitSeconds'] }
}
$script:ControlPattern = New-Object System.Text.RegularExpressions.Regex('[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u200B-\u200F\u2028-\u202E\u2060-\u2064\u2066-\u206F\uFEFF]|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]|[\uD800-\uDBFF](?![\uDC00-\uDFFF])')

# ------------------------------------------------------------------ messages and text safety
# An error for a person: what is wrong, and what to do about it. -Status keeps the HTTP status so that the caller can tell a refused credential (stop) from one refused item.
# A secret is removed here, while it is still known: the error is shown after the connection was closed.
function ConvertTo-PublishError {
    param([string]$Message, [string]$Try = '', [int]$Status = 0)
    $Message = Hide-SecretText $Message
    $Try = Hide-SecretText $Try
    $ex = New-Object System.InvalidOperationException($Message)
    $ex.Data['Status'] = $Status
    $er = New-Object System.Management.Automation.ErrorRecord($ex, 'PPCSPublishError', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
    if ($Try) {
        $er.ErrorDetails = New-Object System.Management.Automation.ErrorDetails($Message)
        $er.ErrorDetails.RecommendedAction = $Try
    }
    return $er
}

function Write-PublishLine {
    param([string]$Text = '')
    # Every line passes the secret scrub, also text that the tracker holds (a title, say) and that the plan shows.
    Write-Information -MessageData (Hide-SecretText $Text) -InformationAction Continue
}

function Get-CountText {
    param([int]$Count, [string]$Noun)
    if ($Count -eq 1) { return "1 $Noun" }
    return "$Count ${Noun}s"
}

# Every secret that is known (the token, its Base64 form) is replaced, in any case (a host name is lowercased) and also when it is percent-encoded.
function Hide-SecretText {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $t = $Text
    foreach ($s in @($script:Secret)) {
        if (-not $s -or $s.Length -lt 4) { continue }
        foreach ($form in @($s, [uri]::EscapeDataString($s))) {
            $t = [regex]::Replace($t, [regex]::Escape($form), '***', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        }
    }
    return $t
}

# Text that comes from a service (or an exception) is cut to one line and loses anything that could be a secret before it is shown.
function Protect-PublishText {
    param([string]$Text, [int]$Max = 400)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $t = Hide-SecretText $Text
    $t = [regex]::Replace($t, '[\x00-\x1F\x7F]+', ' ')
    $t = [regex]::Replace($t, '(?i)\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{8,}', '$1 ***')
    $t = [regex]::Replace($t, '\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(\.[A-Za-z0-9_-]*)?', '***')
    $t = [regex]::Replace($t, '(?i)(https?://[^\s?#"''<>]+)[?#][^\s"''<>]*', '$1?***')
    $t = ([regex]::Replace($t, '\s{2,}', ' ')).Trim()
    if ($t.Length -gt $Max) { $t = (Get-TextStart $t ($Max - 3)) + '...' }
    return $t
}

# The first $Length characters of a text, without cutting a surrogate pair (an emoji, say) in two.
function Get-TextStart {
    param([string]$Text, [int]$Length)
    if ($Text.Length -le $Length) { return $Text }
    if ($Length -gt 0 -and [char]::IsHighSurrogate($Text[$Length - 1])) { $Length-- }
    return $Text.Substring(0, $Length)
}

# Finding text can come from a maker: control characters, bidirectional controls, zero-width characters and lone surrogates are removed, line breaks become LF.
function Get-SafeText {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $t = $Text.Replace("`r`n", "`n").Replace("`r", "`n")
    return $script:ControlPattern.Replace($t, '').Trim()
}

# A text longer than the field allows is cut at the end of a sentence (or a line, or a word) and says so; the full text stays in findings.json.
function Limit-Text {
    param([string]$Text, [int]$Max)
    if ($Text.Length -le $Max) { return $Text }
    $mark = ' (shortened; the full text is in findings.json)'
    $room = $Max - $mark.Length
    if ($room -lt 40) { $mark = '...'; $room = [Math]::Max(1, $Max - 3) }
    $cut = $room
    if ([char]::IsHighSurrogate($Text[$cut - 1])) { $cut-- }
    $floor = [int]($cut * 0.4)
    $best = -1
    for ($i = $cut - 1; $i -ge $floor; $i--) {
        $c = $Text[$i]
        if ($c -eq "`n") { $best = $i; break }
        if (($c -eq '.' -or $c -eq '!' -or $c -eq '?') -and [char]::IsWhiteSpace($Text[$i + 1])) { $best = $i + 1; break }
    }
    if ($best -lt 0) {
        for ($i = $cut - 1; $i -ge [int]($cut * 0.75); $i--) { if ([char]::IsWhiteSpace($Text[$i])) { $best = $i; break } }
    }
    if ($best -lt 0) { $best = $cut }
    $script:CutCount++
    return ($Text.Substring(0, $best).TrimEnd() + $mark)
}

function Get-TextField {
    param([string]$Text, [int]$Max)
    return (Limit-Text -Text (Get-SafeText $Text) -Max $Max)
}

function Get-RowText {
    param($Row, [string]$Name)
    if ($null -eq $Row) { return '' }
    $p = $Row.PSObject.Properties[$Name]
    if ($null -eq $p -or $null -eq $p.Value) { return '' }
    if ($p.Value -is [System.Array]) { return (@($p.Value) -join '; ') }
    return [string]$p.Value
}

# An object of a JSON document. A plain "-is [pscustomobject]" is also true for a number or a string that the JSON reader wrapped, so the underlying object is tested.
function Test-JsonObject {
    param($Value)
    return ($null -ne $Value -and $Value.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject])
}

# Tags and labels hold letters, digits and hyphens only (no spaces and no separators), whatever a finding or a parameter says.
function ConvertTo-TagText {
    param([string]$Text, [int]$Max = 60)
    $t = [regex]::Replace(([string]$Text).ToLowerInvariant(), '[^a-z0-9]+', '-').Trim('-')
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max).Trim('-') }
    return $t
}

function Get-Sha256Hex {
    param([string]$Text, [int]$Length = 8)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) }
    finally { $sha.Dispose() }
    return ([System.BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()).Substring(0, $Length)
}

# A link is made only for a Microsoft Learn page (https, the default port, no user name) or for the address the person gave with -ReportUrl.
function Get-LearnUrl {
    param([string]$Text)
    $u = $null
    if ([string]::IsNullOrWhiteSpace($Text) -or $Text.Length -gt 500) { return '' }
    if (-not [uri]::TryCreate($Text.Trim(), [System.UriKind]::Absolute, [ref]$u)) { return '' }
    if ($u.Scheme -ne 'https' -or $u.UserInfo -or $u.Host -ne 'learn.microsoft.com' -or -not $u.IsDefaultPort) { return '' }
    $s = $u.AbsoluteUri
    if ($s -match '[\s"''<>|\]\[{}\\^`]') { return '' }
    return $s
}

function Get-HttpsUrl {
    param([string]$Text)
    $u = $null
    if ([string]::IsNullOrWhiteSpace($Text) -or $Text.Length -gt 500) { return '' }
    if (-not [uri]::TryCreate($Text.Trim(), [System.UriKind]::Absolute, [ref]$u)) { return '' }
    if ($u.Scheme -ne 'https' -or $u.UserInfo) { return '' }
    $s = $u.AbsoluteUri
    if ($s -match '[\s"''<>|\]\[{}\\^`]') { return '' }
    return $s
}

# ------------------------------------------------------------------ the run folder
function Resolve-RunFolder {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw (ConvertTo-PublishError 'No run folder was given.' 'Pass the folder of a finished review with -RunFolder, for example -RunFolder .\PPCS-Review-20261214-100000.')
    }
    $full = $null
    try { $full = [System.IO.Path]::GetFullPath($Path) }
    catch { throw (ConvertTo-PublishError "The run folder path is not valid: $(Protect-PublishText $Path 120)" 'Check -RunFolder.') }
    if (Test-Path -LiteralPath $full -PathType Leaf) {
        if ([System.IO.Path]::GetFileName($full) -ieq 'findings.json') { return (Split-Path -Parent $full) }
        throw (ConvertTo-PublishError '-RunFolder is a file, not a folder.' 'Pass the PPCS-Review-<timestamp> folder (or its findings.json).')
    }
    if (-not (Test-Path -LiteralPath $full -PathType Container)) {
        throw (ConvertTo-PublishError "The run folder was not found: $(Protect-PublishText $full 200)" 'Check -RunFolder: it is the PPCS-Review-<timestamp> folder that Invoke-PPCSReview.ps1 wrote.')
    }
    if (Test-Path -LiteralPath (Join-Path $full 'findings.json') -PathType Leaf) { return $full }
    $latest = @(Get-ChildItem -LiteralPath $full -Directory -Filter 'PPCS-Review-*' -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'findings.json') -PathType Leaf } | Sort-Object Name -Descending)
    if ($latest.Count -gt 0) { return $latest[0].FullName }
    throw (ConvertTo-PublishError "The folder has no findings.json, and no PPCS-Review-* folder in it has one: $(Protect-PublishText $full 200)" 'Pass the folder that Invoke-PPCSReview.ps1 wrote. A review run with -SkipDrift or a different -OutputPath still writes findings.json.')
}

function Read-JsonFile {
    param([string]$Path, [string]$What)
    $text = ''
    try { $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8).TrimStart([char]0xFEFF) }
    catch { throw (ConvertTo-PublishError "$What could not be read: $(Protect-PublishText $_.Exception.Message 200)" 'Check that the file exists and that you may read it.') }
    if ([string]::IsNullOrWhiteSpace($text)) {
        throw (ConvertTo-PublishError "$What is empty." 'Use the file that the review wrote. If the review failed, run it again first.')
    }
    try { return ($text | ConvertFrom-Json -NoEnumerate -ErrorAction Stop) }
    catch { throw (ConvertTo-PublishError "$What is not valid JSON ($(Protect-PublishText $_.Exception.Message 160))." 'Use the file that the review wrote, unedited.') }
}

function Read-RunSummary {
    param([string]$Folder)
    $path = Join-Path $Folder 'run-summary.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    $s = $null
    try { $s = Read-JsonFile -Path $path -What 'run-summary.json' }
    catch {
        $script:Notes.Add('run-summary.json could not be read, so the tenant, the run date and the completeness of the run are unknown.')
        return $null
    }
    if (-not (Test-JsonObject $s)) { $script:Notes.Add('run-summary.json is not an object, so it was ignored.'); return $null }
    return $s
}

# Whether a finding that is missing from findings.json can be read as "fixed": only when the run was a complete one. An outcome other than OK (INCOMPLETE, NOT RELIABLE, FAILED)
# means that part of the tenant was not read, so a check that is missing may simply not have run.
function Get-RunCompleteness {
    param($Summary)
    if ($null -eq $Summary) {
        return [pscustomobject]@{ Complete = $false; Reason = 'there is no readable run-summary.json, so it is not known whether the run was complete' }
    }
    $outcome = ''
    $o = $Summary.PSObject.Properties['Outcome']
    if ($o -and $o.Value) { $outcome = Get-RowText $o.Value 'Class' }
    if ($outcome -ne 'OK') {
        $why = if ($outcome) { "the run outcome was $outcome, not OK" } else { 'run-summary.json has no run outcome' }
        return [pscustomobject]@{ Complete = $false; Reason = $why }
    }
    $p = $Summary.PSObject.Properties['Parameters']
    if (-not $p -or -not $p.Value) {
        return [pscustomobject]@{ Complete = $false; Reason = 'run-summary.json lists no parameters, so it is not known whether the run skipped a step' }
    }
    $prof = Get-RowText $p.Value 'Profile'
    if ($prof -ne 'Standard' -and $prof -ne 'Deep') {
        $why = if ($prof) { "the run used -Profile $prof" } else { 'run-summary.json does not say which profile the run used' }
        return [pscustomobject]@{ Complete = $false; Reason = $why }
    }
    foreach ($skip in 'SkipLegacyApis', 'SkipEntra', 'SkipM365Copilot', 'SkipDataverse', 'SkipUsage', 'SkipDeepScan') {
        if ((Get-RowText $p.Value $skip) -eq 'True') { return [pscustomobject]@{ Complete = $false; Reason = "the run used -$skip" } }
    }
    return [pscustomobject]@{ Complete = $true; Reason = '' }
}

function Get-RunDate {
    param($Summary, [string]$Folder)
    $text = if ($Summary) { Get-RowText $Summary 'GeneratedAt' } else { '' }
    $d = [datetime]::MinValue
    if ($text -and [datetime]::TryParse($text, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$d)) {
        return $d.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
    }
    $m = [regex]::Match([System.IO.Path]::GetFileName($Folder), 'PPCS-Review-(\d{4})(\d{2})(\d{2})-')
    if ($m.Success) { return "$($m.Groups[1].Value)-$($m.Groups[2].Value)-$($m.Groups[3].Value)" }
    return ''
}

function Get-TenantKey {
    param($Summary, [string]$Override)
    if ($Override) {
        $k = $Override.Trim().ToLowerInvariant()
        if ($k -notmatch '^[a-z0-9]{1,24}$') {
            throw (ConvertTo-PublishError '-TenantKey must be 1 to 24 letters or digits.' 'Use a short name such as contoso, or the first characters of the tenant ID.')
        }
        return [pscustomobject]@{ Key = $k; Pseudonym = $false }
    }
    $tenant = if ($Summary) { Get-SafeText (Get-RowText $Summary 'Tenant') } else { '' }
    if (-not $tenant) {
        throw (ConvertTo-PublishError 'The tenant of this run is not known: the run folder has no run-summary.json with a Tenant.' 'Pass -TenantKey with a short name for the tenant, for example -TenantKey contoso. It becomes part of the key of every item.')
    }
    $key = if ($tenant -match '^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$') { $tenant.Substring(0, 8).ToLowerInvariant() } else { Get-Sha256Hex $tenant.ToLowerInvariant() 8 }
    # -Redact gives every tenant the same pseudonym for the tenant ID, so two redacted tenants would share one key.
    $pseudo = ($tenant -match '^[0-9a-fA-F]0000000-0000-0000-0000-[0-9]{12}$')
    return [pscustomobject]@{ Key = $key; Pseudonym = $pseudo }
}

function ConvertTo-Finding {
    param($Row, [int]$Index)
    $id = Get-SafeText (Get-RowText $Row 'Id')
    $title = Get-SafeText (Get-RowText $Row 'Title')
    if (-not $id -or -not $title) {
        throw (ConvertTo-PublishError "Entry $Index of findings.json has no Id or no Title." 'Use the findings.json that the review wrote, unedited.')
    }
    if ($id -notmatch '^[0-9A-Za-z][0-9A-Za-z.\-]{0,19}$') {
        throw (ConvertTo-PublishError "Entry $Index of findings.json has an Id that is not a check ID ($(Protect-PublishText $id 40))." 'Use the findings.json that the review wrote, unedited.')
    }
    $names = @{ fail = 'Fail'; warning = 'Warning'; pass = 'Pass'; info = 'Info'; unavailable = 'Unavailable'; accepted = 'Accepted' }
    $raw = (Get-RowText $Row 'Status').Trim().ToLowerInvariant()
    # A status this script does not know is read as Not verified: it never opens or closes an item.
    $status = if ($names.ContainsKey($raw)) { $names[$raw] } else { 'Unavailable' }
    $sevText = (Get-RowText $Row 'Severity').Trim()
    $severity = @($script:SeverityOrder | Where-Object { $_ -ieq $sevText } | Select-Object -First 1)
    $sev = if ($severity.Count -gt 0) { $severity[0] } else { 'Medium' }
    $topic = 0
    if (-not [int]::TryParse((Get-RowText $Row 'Topic'), [ref]$topic) -or $topic -le 0) { [void][int]::TryParse($id.Split('.')[0], [ref]$topic) }
    $links = New-Object System.Collections.ArrayList
    foreach ($u in ((Get-RowText $Row 'LearnLinks') -split ';\s*')) {
        $l = Get-LearnUrl $u
        if ($l -and -not $links.Contains($l)) { [void]$links.Add($l) }
    }
    $expires = Get-RowText $Row 'AcceptedExpires'
    return [pscustomobject]@{
        Id = $id; Title = $title; Status = $status; Severity = $sev; Topic = $topic; TopicName = (Get-SafeText (Get-RowText $Row 'TopicName'))
        Value = (Get-RowText $Row 'Value'); Detail = (Get-RowText $Row 'Detail'); Recommendation = (Get-RowText $Row 'Recommendation'); Why = (Get-RowText $Row 'Why')
        OwnerRole = (Get-SafeText (Get-RowText $Row 'OwnerRole')); Effort = (Get-SafeText (Get-RowText $Row 'Effort')); RollupKey = (Get-SafeText (Get-RowText $Row 'RollupKey'))
        RowKey = (Get-SafeText (Get-RowText $Row 'Key')); Link = $links.ToArray(); AcceptedExpires = $(if ($expires -match '^\d{4}-\d{2}-\d{2}') { $expires.Substring(0, 10) } else { '' })
    }
}

function Read-FindingFile {
    param([string]$Folder)
    $data = Read-JsonFile -Path (Join-Path $Folder 'findings.json') -What 'findings.json'
    $rows = @($data | Where-Object { $null -ne $_ })
    if ($rows.Count -eq 0) {
        throw (ConvertTo-PublishError 'findings.json holds no findings.' 'Use the findings.json of a finished review. If the review stopped early, run it again first.')
    }
    $list = New-Object System.Collections.ArrayList
    $i = 0
    foreach ($r in $rows) {
        $i++
        if (-not (Test-JsonObject $r)) { throw (ConvertTo-PublishError "Entry $i of findings.json is not an object." 'Use the findings.json that the review wrote, unedited.') }
        [void]$list.Add((ConvertTo-Finding -Row $r -Index $i))
    }
    return , $list.ToArray()
}

# Older runs have no Why, owner, effort or Learn links in findings.json. The Jira hand-off file (plain text) has them, so it fills the gaps; findings.json wins when it has the field.
function Read-HandoffFallback {
    param([string]$Folder)
    $map = @{}
    $idCount = @{}
    $path = Join-Path $Folder 'workitems-jira.csv'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $map }
    $rows = @()
    try {
        $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8).TrimStart([char]0xFEFF)
        $nl = $raw.IndexOf("`n")
        if ($nl -lt 0) { return $map }
        $rows = @($raw.Substring($nl + 1) | ConvertFrom-Csv -Header 'Summary', 'IssueType', 'Priority', 'Description', 'L1', 'L2', 'L3', 'L4')
    }
    catch { return $map }
    foreach ($row in $rows) {
        $m = [regex]::Match([string]$row.Summary, '^PPCS (\d+\.\d+): (.*)$')
        if (-not $m.Success) { continue }
        $d = ([string]$row.Description).Replace("`r`n", "`n")
        $why = [regex]::Match($d, '(?s)(?:^|\n\n)Why: (.*?)(?=\n\n|\z)')
        $own = [regex]::Match($d, '(?m)^Suggested owner: (.*?)  \|  Effort: (.*)$')
        $links = New-Object System.Collections.ArrayList
        foreach ($lm in [regex]::Matches($d, '(?m)^- (.*?): (https://\S+)$')) {
            $u = Get-LearnUrl $lm.Groups[2].Value
            if ($u) { [void]$links.Add([pscustomobject]@{ Title = $lm.Groups[1].Value; Url = $u }) }
        }
        $item = [pscustomobject]@{
            Id = $m.Groups[1].Value; Title = $m.Groups[2].Value; Why = $(if ($why.Success) { $why.Groups[1].Value } else { '' })
            OwnerRole = $(if ($own.Success) { $own.Groups[1].Value.Trim() } else { '' }); Effort = $(if ($own.Success) { $own.Groups[2].Value.Trim() } else { '' }); Link = $links.ToArray()
        }
        $map["$($item.Id)|$(([regex]::Replace($item.Title.ToLowerInvariant(), '\s+', ' ')))"] = $item
        $idCount[$item.Id] = 1 + [int]$idCount[$item.Id]
        if (-not $map.ContainsKey($item.Id)) { $map[$item.Id] = $item }
    }
    # A row that is known by its ID alone (its title is not matched, for example because the hand-off file wrote plain ASCII) is used only when the ID has one row: with several,
    # another finding's owner or links would be taken.
    foreach ($id in @($idCount.Keys)) { if ($idCount[$id] -gt 1) { $map.Remove($id) } }
    return $map
}

# ------------------------------------------------------------------ which findings become items
function Get-PriorityRank {
    param($Finding)
    $sev = switch ($Finding.Severity) { 'Critical' { 0 } 'High' { 1 } 'Medium' { 2 } default { 3 } }
    $st = if ($Finding.Status -eq 'Fail') { 0 } else { 1 }
    return ($sev * 2 + $st)
}

function Get-IdSortKey {
    param([string]$Id)
    $m = [regex]::Match($Id, '^(\d+)\.(\d+)$')
    if ($m.Success) { return ([long]$m.Groups[1].Value * 100000 + [long]$m.Groups[2].Value) }
    return [long]9999999999
}

# The stable key of an item: the tenant, the check ID and a hash of the (normalized) title, as one tag or label.
function Get-ItemKey {
    param([string]$TenantKey, [string]$Id, [string]$Title)
    $norm = [regex]::Replace($Title.Trim().ToLowerInvariant(), '\s+', ' ')
    return "$($script:KeyPrefix)$TenantKey-$(ConvertTo-TagText $Id 20)-$(Get-Sha256Hex $norm 8)"
}

function Get-KeyPart {
    param([string]$Text)
    $m = [regex]::Match($Text, '^ppcs-key-(?<tenant>[a-z0-9]{1,24})-(?<id>[a-z0-9]+(?:-[a-z0-9]+)*)-(?<hash>[0-9a-f]{8})$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { return $null }
    return [pscustomobject]@{ Tenant = $m.Groups['tenant'].Value.ToLowerInvariant(); Id = $m.Groups['id'].Value.ToLowerInvariant(); Hash = $m.Groups['hash'].Value.ToLowerInvariant() }
}

# The position of a severity in the order Critical, High, Medium, Low (any case); an unknown name reads as High.
function Get-SeverityLimit {
    param([string]$Name)
    for ($i = 0; $i -lt $script:SeverityOrder.Count; $i++) { if ($script:SeverityOrder[$i] -ieq $Name) { return $i } }
    return 1
}

# The open findings (Fail and Warning), ranked as the review ranks them, one entry for each root cause: findings that share a RollupKey become one entry and the others are listed
# under "Also counted in". The finding that stands for the group is the first, in rank order, that is in scope (so that a Warning that is not published never hides a Fail that
# is), or the first one when none is. $Rolled maps the key of a finding that was rolled up to the ID it is counted in. A finding that repeats the ID and title of another one has
# the same key, so it shares that item.
function Get-ActionEntry {
    param([object[]]$Finding, [string]$TenantKey, [string]$MinimumSeverity = 'Low', [bool]$IncludeWarning = $true)
    $limit = Get-SeverityLimit $MinimumSeverity
    $open = @($Finding | Where-Object { $_.Status -eq 'Fail' -or $_.Status -eq 'Warning' })
    $ordered = @($open | Sort-Object @{ Expression = { Get-PriorityRank $_ } }, Topic, @{ Expression = { Get-IdSortKey $_.Id } }, @{ Expression = { $_.Title } }, RowKey)
    $groups = [ordered]@{}
    $groupOfKey = @{}
    $repeats = 0
    foreach ($f in $ordered) {
        $key = Get-ItemKey $TenantKey $f.Id $f.Title
        if ($groupOfKey.ContainsKey($key)) { $repeats++ }
        $group = if ($groupOfKey.ContainsKey($key)) { $groupOfKey[$key] } elseif ($f.RollupKey) { 'r:' + $f.RollupKey } else { 'k:' + $key }
        $groupOfKey[$key] = $group
        if (-not $groups.Contains($group)) { $groups[$group] = New-Object System.Collections.ArrayList }
        $inScope = ([array]::IndexOf($script:SeverityOrder, $f.Severity) -le $limit) -and ($f.Status -eq 'Fail' -or ($IncludeWarning -and $f.Status -eq 'Warning'))
        [void]$groups[$group].Add([pscustomobject]@{ Finding = $f; Key = $key; InScope = $inScope })
    }
    if ($repeats -gt 0) { $script:Notes.Add("$(Get-CountText $repeats 'finding') repeat$(if ($repeats -eq 1) { 's' }) the ID and title of another finding, so they share its work item.") }
    $rolled = @{}
    $entries = New-Object System.Collections.ArrayList
    foreach ($members in $groups.Values) {
        $root = @($members | Where-Object { $_.InScope } | Select-Object -First 1)
        $root = if ($root.Count -gt 0) { $root[0] } else { $members[0] }
        $f = $root.Finding
        $entry = [pscustomobject]@{
            Finding = $f; Id = $f.Id; FindingTitle = $f.Title; Title = "PPCS $($f.Id): $($f.Title)"; Key = $root.Key; Severity = $f.Severity; Status = $f.Status
            Rank = (Get-PriorityRank $f); Related = (New-Object System.Collections.ArrayList); InScope = $false; Block = $null; Fingerprint = ''
        }
        foreach ($m in $members) {
            if ($m.Key -eq $root.Key) { continue }
            if ($m.Finding.Id -ne $f.Id -and -not $entry.Related.Contains($m.Finding.Id)) { [void]$entry.Related.Add($m.Finding.Id) }
            $rolled[$m.Key] = $f.Id
        }
        [void]$entries.Add($entry)
    }
    $sorted = @($entries | Sort-Object @{ Expression = { $_.Rank } }, @{ Expression = { $_.Finding.Topic } }, @{ Expression = { Get-IdSortKey $_.Id } }, @{ Expression = { $_.FindingTitle } }, @{ Expression = { $_.Finding.RowKey } })
    return [pscustomobject]@{ Entry = $sorted; Rolled = $rolled }
}

# What is known about a finding that is not open, by its key: Pass, Info, Accepted or Not verified. Pass and Accepted are firm evidence, Info less so, and Not verified wins over
# all of them: when one finding of a key could not be verified, the key is not known to be fixed.
function Get-NonOpenMap {
    param([object[]]$Finding, [string]$TenantKey)
    $weight = @{ Pass = 3; Accepted = 3; Info = 2 }
    $map = @{}
    foreach ($f in $Finding) {
        if ($f.Status -eq 'Fail' -or $f.Status -eq 'Warning') { continue }
        $key = Get-ItemKey $TenantKey $f.Id $f.Title
        $known = $map.ContainsKey($key)
        if ($known -and $map[$key].Status -eq 'Unavailable') { continue }
        if (-not $known -or $f.Status -eq 'Unavailable' -or $weight[$f.Status] -gt $weight[$map[$key].Status]) {
            $map[$key] = [pscustomobject]@{ Status = $f.Status; Id = $f.Id; AcceptedExpires = $f.AcceptedExpires }
        }
    }
    return $map
}

# The check IDs (as they are written in a key) that have a Not verified row in this run: an item of such a check is not closed because its finding is missing.
function Get-UnavailableIdSet {
    param([object[]]$Finding)
    $set = @{}
    foreach ($f in $Finding) { if ($f.Status -eq 'Unavailable') { $set[(ConvertTo-TagText $f.Id 20)] = $true } }
    return $set
}

# ------------------------------------------------------------------ the text of an item
# One neutral description (blocks of labeled text and links) feeds all three renderers (Azure DevOps HTML, Atlassian Document Format, Jira wiki markup), so an item says the
# same on every target, and its content fingerprint does not depend on the target.
function Get-LinkTitle {
    param([string]$Url, $Fallback)
    foreach ($l in @($Fallback.Link)) {
        if ($l.Url -eq $Url -and $l.Title) {
            # The title can be nothing but characters that are removed (zero-width ones), so it is used only when something is left.
            $title = Get-TextField $l.Title $script:MaxField.LinkTitle
            if ($title) { return $title }
        }
    }
    $seg = ($Url -split '[?#]')[0].TrimEnd('/').Split('/')[-1]
    $t = ($seg -replace '[-_]+', ' ').Trim()
    if ($t.Length -ge 3) { return ($t.Substring(0, 1).ToUpperInvariant() + $t.Substring(1)) }
    return $Url
}

# $SoleId says that this is the only open finding with its ID in findings.json: only then may a row of the hand-off file that is known by its ID alone be used for it.
function Initialize-EntryContent {
    param($Entry, $FallbackMap, [string]$ReportUrl, [bool]$SoleId = $false)
    $f = $Entry.Finding
    $fb = $null
    $normTitle = [regex]::Replace($f.Title.ToLowerInvariant(), '\s+', ' ')
    if ($FallbackMap.ContainsKey("$($f.Id)|$normTitle")) { $fb = $FallbackMap["$($f.Id)|$normTitle"] }
    elseif ($SoleId -and $FallbackMap.ContainsKey($f.Id)) { $fb = $FallbackMap[$f.Id] }
    $why = if ($f.Why) { $f.Why } elseif ($fb) { $fb.Why } else { '' }
    $role = if ($f.OwnerRole) { $f.OwnerRole } elseif ($fb) { $fb.OwnerRole } else { '' }
    $effort = if ($f.Effort) { $f.Effort } elseif ($fb) { $fb.Effort } else { '' }
    $urls = @($f.Link)
    if ($urls.Count -eq 0 -and $fb) { $urls = @($fb.Link | ForEach-Object { $_.Url }) }
    $Entry | Add-Member -NotePropertyName OwnerRole -NotePropertyValue (Get-SafeText $role) -Force
    $Entry | Add-Member -NotePropertyName Effort -NotePropertyValue (Get-SafeText $effort) -Force
    $found = if ($f.Value) { $f.Value } else { $f.Detail }
    $blocks = New-Object System.Collections.ArrayList
    $head = @(
        [ordered]@{ Label = 'Severity'; Text = "$($f.Severity) ($($f.Status))" }
        [ordered]@{ Label = 'Check'; Text = $f.Id }
    )
    if ($f.TopicName) { $head += [ordered]@{ Label = 'Area'; Text = (Limit-Text $f.TopicName $script:MaxField.Area) } }
    [void]$blocks.Add([ordered]@{ Kind = 'Pairs'; Item = $head })
    foreach ($field in @(@('What we found', $found, $script:MaxField.Found), @('Recommended action', $f.Recommendation, $script:MaxField.Recommendation), @('Why', $why, $script:MaxField.Why))) {
        $text = Get-TextField $field[1] $field[2]
        if ($text) { [void]$blocks.Add([ordered]@{ Kind = 'Field'; Label = $field[0]; Text = $text }) }
    }
    $who = @()
    if ($Entry.OwnerRole) { $who += [ordered]@{ Label = 'Suggested owner'; Text = (Limit-Text $Entry.OwnerRole $script:MaxField.Role) } }
    if ($Entry.Effort) { $who += [ordered]@{ Label = 'Effort'; Text = (Limit-Text $Entry.Effort $script:MaxField.Role) } }
    if ($who.Count -gt 0) { [void]$blocks.Add([ordered]@{ Kind = 'Pairs'; Item = $who }) }
    $related = @($Entry.Related | Select-Object -Unique | Select-Object -First 20)
    if ($related.Count -gt 0) { [void]$blocks.Add([ordered]@{ Kind = 'Field'; Label = 'Also counted in'; Text = ($related -join ', ') }) }
    $links = @($urls | Select-Object -First 8 | ForEach-Object { [ordered]@{ Title = (Get-LinkTitle $_ $fb); Url = $_ } })
    if ($links.Count -gt 0) { [void]$blocks.Add([ordered]@{ Kind = 'Links'; Label = 'Microsoft Learn'; Item = $links }) }
    if ($ReportUrl) { [void]$blocks.Add([ordered]@{ Kind = 'Link'; Label = 'Report'; Title = 'Open the report'; Url = $ReportUrl }) }
    $Entry.Block = $blocks.ToArray()
    $Entry.Fingerprint = Get-Sha256Hex ("$($Entry.Title)`n" + (ConvertTo-Json -InputObject $Entry.Block -Depth 8 -Compress)) 8
    $Entry | Add-Member -NotePropertyName Area -NotePropertyValue $f.TopicName -Force
    $Entry | Add-Member -NotePropertyName Topic -NotePropertyValue $f.Topic -Force
    $display = $Entry.Title
    if ($display.Length -gt $script:MaxTitle) { $display = (Get-TextStart $display ($script:MaxTitle - 3)).TrimEnd() + '...' }
    $Entry | Add-Member -NotePropertyName ItemTitle -NotePropertyValue $display -Force
}

function Get-FooterText {
    param([string]$Fingerprint)
    return "GOVerview work item. This text is rewritten when the finding changes, so put your notes in comments. ppcs-fp:$Fingerprint"
}

function Get-FingerprintFromText {
    param([string]$Text)
    $m = [regex]::Matches([string]$Text, 'ppcs-fp:([0-9a-f]{8})')
    if ($m.Count -eq 0) { return '' }
    return $m[$m.Count - 1].Groups[1].Value
}

function ConvertTo-HtmlText {
    param([string]$Text)
    return ([System.Net.WebUtility]::HtmlEncode($Text)).Replace("`n", '<br>')
}

function ConvertTo-AdoHtml {
    param([object[]]$Block, [string]$Footer)
    $h = New-Object System.Text.StringBuilder
    foreach ($b in $Block) {
        switch ($b.Kind) {
            'Pairs' {
                $parts = @($b.Item | ForEach-Object { "<b>$(ConvertTo-HtmlText $_.Label):</b> $(ConvertTo-HtmlText $_.Text)" })
                [void]$h.Append('<p>' + ($parts -join ' &middot; ') + '</p>')
            }
            'Field' { [void]$h.Append("<p><b>$(ConvertTo-HtmlText $b.Label):</b> $(ConvertTo-HtmlText $b.Text)</p>") }
            'Links' {
                $li = @($b.Item | ForEach-Object { "<li><a href='$([System.Net.WebUtility]::HtmlEncode($_.Url))'>$(ConvertTo-HtmlText $_.Title)</a></li>" })
                [void]$h.Append("<p><b>$(ConvertTo-HtmlText $b.Label):</b></p><ul>$($li -join '')</ul>")
            }
            'Link' { [void]$h.Append("<p><b>$(ConvertTo-HtmlText $b.Label):</b> <a href='$([System.Net.WebUtility]::HtmlEncode($b.Url))'>$(ConvertTo-HtmlText $b.Title)</a></p>") }
        }
    }
    [void]$h.Append("<p><small>$(ConvertTo-HtmlText $Footer)</small></p>")
    return $h.ToString()
}

# Atlassian Document Format: nodes are built from the text, never from markup. A text node must not be empty, and a line break is a hardBreak node.
function Get-AdfText {
    param([string]$Text, [switch]$Strong, [string]$Href)
    # A text node must not be empty (Jira refuses the document): a link without a title shows its address.
    if ([string]::IsNullOrEmpty($Text)) { $Text = if ($Href) { $Href } else { ' ' } }
    $n = [ordered]@{ type = 'text'; text = $Text }
    $marks = New-Object System.Collections.ArrayList
    if ($Strong) { [void]$marks.Add([ordered]@{ type = 'strong' }) }
    if ($Href) { [void]$marks.Add([ordered]@{ type = 'link'; attrs = [ordered]@{ href = $Href } }) }
    if ($marks.Count -gt 0) { $n['marks'] = $marks.ToArray() }
    return $n
}

function Get-AdfInline {
    param([string]$Text, [switch]$Strong, [string]$Href)
    $out = New-Object System.Collections.ArrayList
    $lines = $Text -split "`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($i -gt 0) { [void]$out.Add([ordered]@{ type = 'hardBreak' }) }
        if ($lines[$i].Length -gt 0) { [void]$out.Add((Get-AdfText -Text $lines[$i] -Strong:$Strong -Href $Href)) }
    }
    return , $out.ToArray()
}

function Get-AdfParagraph {
    param([System.Collections.IEnumerable]$Inline)
    return [ordered]@{ type = 'paragraph'; content = @($Inline) }
}

function ConvertTo-JiraAdf {
    param([object[]]$Block, [string]$Footer)
    $content = New-Object System.Collections.ArrayList
    foreach ($b in $Block) {
        $inline = New-Object System.Collections.ArrayList
        switch ($b.Kind) {
            'Pairs' {
                $first = $true
                foreach ($p in $b.Item) {
                    if (-not $first) { [void]$inline.Add((Get-AdfText -Text '  |  ')) }
                    $first = $false
                    [void]$inline.Add((Get-AdfText -Text "$($p.Label): " -Strong))
                    [void]$inline.AddRange((Get-AdfInline -Text $p.Text))
                }
            }
            'Field' {
                [void]$inline.Add((Get-AdfText -Text "$($b.Label): " -Strong))
                [void]$inline.AddRange((Get-AdfInline -Text $b.Text))
            }
            'Links' {
                [void]$content.Add((Get-AdfParagraph @((Get-AdfText -Text "$($b.Label):" -Strong))))
                $items = @($b.Item | ForEach-Object {
                        [ordered]@{ type = 'listItem'; content = @((Get-AdfParagraph @((Get-AdfText -Text $_.Title -Href $_.Url)))) }
                    })
                [void]$content.Add([ordered]@{ type = 'bulletList'; content = $items })
            }
            'Link' {
                [void]$inline.Add((Get-AdfText -Text "$($b.Label): " -Strong))
                [void]$inline.Add((Get-AdfText -Text $b.Title -Href $b.Url))
            }
        }
        if ($inline.Count -gt 0) { [void]$content.Add((Get-AdfParagraph $inline.ToArray())) }
    }
    [void]$content.Add((Get-AdfParagraph @((Get-AdfText -Text $Footer))))
    return [ordered]@{ version = 1; type = 'doc'; content = $content.ToArray() }
}

# Jira Data Center renders wiki markup, so everything that is markup there is escaped with a backslash (a backslash itself becomes a slash, because two of them are a line break).
function ConvertTo-WikiText {
    param([string]$Text)
    $t = $Text.Replace('\', '/')
    $t = [regex]::Replace($t, '([{}\[\]*_?\-+^~!|#])', '\$1')
    return $t.Replace("`n", ' \\ ')
}

function ConvertTo-JiraWiki {
    param([object[]]$Block, [string]$Footer)
    $lines = New-Object System.Collections.ArrayList
    foreach ($b in $Block) {
        switch ($b.Kind) {
            'Pairs' { [void]$lines.Add((@($b.Item | ForEach-Object { "*$(ConvertTo-WikiText $_.Label):* $(ConvertTo-WikiText $_.Text)" }) -join ' \| ')) }
            'Field' { [void]$lines.Add("*$(ConvertTo-WikiText $b.Label):* $(ConvertTo-WikiText $b.Text)") }
            'Links' {
                [void]$lines.Add("*$(ConvertTo-WikiText $b.Label):*")
                foreach ($l in $b.Item) { [void]$lines.Add("* [$($l.Title -replace '[\[\]|\\{}!]', ' ')|$($l.Url)]") }
            }
            'Link' { [void]$lines.Add("*$(ConvertTo-WikiText $b.Label):* [$($b.Title)|$($b.Url)]") }
        }
    }
    # The footer is the script's own text and a fingerprint of hex digits, so it is written as it is: escaped, the next run could not read the fingerprint back.
    [void]$lines.Add($Footer)
    return ($lines -join "`n`n")
}

# The tags (Azure DevOps) or labels (Jira) the script manages on every item: its own two, and the severity, area, owner and effort for filtering.
function Get-EntryTag {
    param($Entry)
    $tags = New-Object System.Collections.Generic.List[string]
    $tags.Add($script:ToolTag)
    $tags.Add($Entry.Key)
    $tags.Add("ppcs-severity-$($Entry.Severity.ToLowerInvariant())")
    if ($Entry.Topic -gt 0) { $tags.Add("ppcs-area-$($Entry.Topic)") }
    $role = ConvertTo-TagText $Entry.OwnerRole 40
    if ($role) { $tags.Add("ppcs-owner-$role") }
    $effort = ConvertTo-TagText $Entry.Effort 40
    if ($effort) { $tags.Add("ppcs-effort-$effort") }
    return , $tags.ToArray()
}

function Get-ExtraTag {
    param([string[]]$Tag)
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($t in @($Tag)) {
        foreach ($piece in ([string]$t -split '[;,]')) {
            $x = (Get-SafeText $piece) -replace '\s+', '-'
            $x = $x.Trim('-')
            if ($x.Length -gt 100) { $x = $x.Substring(0, 100) }
            # A tag of its own namespace would look like one of ours when the next run reads the item.
            if ($x -and $x -notlike 'ppcs-*' -and -not $out.Contains($x)) { $out.Add($x) }
        }
    }
    return , $out.ToArray()
}

# The comment that goes with a state change or a severity change.
function Get-CommentText {
    param([string]$Kind, [string]$Reason = '', [string]$RunDate, $Entry = $null, [string]$Detail = '')
    $when = if ($RunDate) { "the review of $RunDate" } else { 'the latest review' }
    $text = switch ($Kind) {
        'Close' {
            $why = switch ($Reason) {
                'Pass' { 'this check passes, so the finding is resolved' }
                'Info' { 'this finding is now informational only (no gap)' }
                'Accepted' { "this finding is an accepted risk$(if ($Detail) { " until $Detail" })" }
                'RolledUp' { "this finding is now counted in the item for check $Detail" }
                default { 'the review no longer reports this finding' }
            }
            "Closed by GOVerview: in $when, $why."
        }
        'Reopen' { "Reopened by GOVerview: in $when this finding is open again ($($Entry.Severity), $($Entry.Status)). It was closed before." }
        'Severity' { "GOVerview: in $when the severity changed from $Detail to $($Entry.Severity)." }
        default { '' }
    }
    return (Limit-Text $text $script:MaxField.Comment)
}

# ------------------------------------------------------------------ credentials and the connection
# A secret comes from an environment variable and nowhere else. It is never printed, logged or put in an error: Protect-PublishText removes it from every text that is shown.
function Get-EnvSecret {
    param([string]$Name)
    $v = [System.Environment]::GetEnvironmentVariable($Name)
    if ([string]::IsNullOrWhiteSpace($v)) { return '' }
    $v = $v.Trim()
    if ($v -match '[\x00-\x1F\x7F]') {
        throw (ConvertTo-PublishError "The environment variable $Name holds a line break or a control character." 'Set it again to the token alone, with nothing else in it.')
    }
    return $v
}

function Get-TrackerCredential {
    param([string]$Kind)
    switch ($Kind) {
        'AzureDevOps' {
            $token = Get-EnvSecret 'PPCS_ADO_TOKEN'
            if ($token) { return [pscustomobject]@{ Scheme = 'Bearer'; Value = $token; Source = 'PPCS_ADO_TOKEN'; Secret = @($token) } }
            $pat = Get-EnvSecret 'PPCS_ADO_PAT'
            if ($pat) {
                $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes(":$pat"))
                return [pscustomobject]@{ Scheme = 'Basic'; Value = $b64; Source = 'PPCS_ADO_PAT'; Secret = @($pat, $b64) }
            }
        }
        'JiraCloud' {
            $user = Get-EnvSecret 'PPCS_JIRA_USER'
            $tok = Get-EnvSecret 'PPCS_JIRA_TOKEN'
            if ($user -and $tok) {
                $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("${user}:$tok"))
                return [pscustomobject]@{ Scheme = 'Basic'; Value = $b64; Source = 'PPCS_JIRA_USER and PPCS_JIRA_TOKEN'; Secret = @($tok, $b64) }
            }
        }
        'JiraDataCenter' {
            $pat = Get-EnvSecret 'PPCS_JIRA_PAT'
            if ($pat) { return [pscustomobject]@{ Scheme = 'Bearer'; Value = $pat; Source = 'PPCS_JIRA_PAT'; Secret = @($pat) } }
        }
    }
    return $null
}

function Get-MissingCredentialText {
    param([string]$Kind)
    switch ($Kind) {
        'AzureDevOps' {
            return 'No Azure DevOps credential was found. Set the environment variable PPCS_ADO_PAT to a personal access token (scope Work Items: Read & write; Work Items: Read is enough for a dry run) or PPCS_ADO_TOKEN to a Microsoft Entra access token for the Azure DevOps resource 499b84ac-1321-427f-aa17-267ca6975798. A secret is never taken from a parameter.'
        }
        'JiraCloud' {
            $hint = if ([System.Environment]::GetEnvironmentVariable('PPCS_JIRA_PAT')) { ' PPCS_JIRA_PAT is for Jira Data Center; pass -JiraEdition DataCenter if this is a Data Center site.' } else { '' }
            return "No Jira Cloud credential was found. Set the environment variables PPCS_JIRA_USER (the Atlassian account email) and PPCS_JIRA_TOKEN (an API token). A secret is never taken from a parameter.$hint"
        }
        default {
            $hint = if ([System.Environment]::GetEnvironmentVariable('PPCS_JIRA_TOKEN')) { ' PPCS_JIRA_USER and PPCS_JIRA_TOKEN are for Jira Cloud; pass -JiraEdition Cloud if this is a Cloud site.' } else { '' }
            return "No Jira Data Center credential was found. Set the environment variable PPCS_JIRA_PAT to a personal access token (Jira 8.14 or later). A secret is never taken from a parameter.$hint"
        }
    }
}

# The address of the tracker. Only https is accepted (the test seam adds http for the loopback address), with no user name and no query string.
function Get-TrackerBaseUri {
    param([string]$Url, [string]$ParameterName, [string]$Example)
    $u = $null
    if ([string]::IsNullOrWhiteSpace($Url)) {
        throw (ConvertTo-PublishError "$ParameterName is required for this target." "Pass $ParameterName, for example $ParameterName $Example.")
    }
    if (-not [uri]::TryCreate($Url.Trim(), [System.UriKind]::Absolute, [ref]$u)) {
        throw (ConvertTo-PublishError "$ParameterName is not an address." "Use an https address, for example $Example.")
    }
    $loopback = ($script:AllowLoopbackHttp -and $u.Scheme -eq 'http' -and $u.IsLoopback)
    if ($u.Scheme -ne 'https' -and -not $loopback) {
        throw (ConvertTo-PublishError "$ParameterName must be an https address (it uses $($u.Scheme))." "A credential is sent only over https. Use an address like $Example.")
    }
    if ($u.UserInfo) { throw (ConvertTo-PublishError "$ParameterName must not contain a user name or a password." 'Remove them from the address: credentials come from environment variables.') }
    if ($u.Query -or $u.Fragment) { throw (ConvertTo-PublishError "$ParameterName must not have a query string or a fragment." "Use only the address itself, for example $Example.") }
    return $u
}

function Connect-Tracker {
    param([string]$Kind, [System.Uri]$BaseUri, $Auth, [int]$TimeoutSec)
    $handler = New-Object System.Net.Http.HttpClientHandler
    # A redirect is never followed, so a credential cannot be sent to another host; a cookie is never kept.
    $handler.AllowAutoRedirect = $false
    $handler.UseCookies = $false
    $handler.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
    $client.MaxResponseContentBufferSize = 64MB
    $script:Secret = @($Auth.Secret)
    $script:Conn = [pscustomobject]@{
        Kind = $Kind; Base = $BaseUri; BaseText = $BaseUri.GetLeftPart([System.UriPartial]::Path).TrimEnd('/'); Client = $client; Credential = $Auth
        TimeoutSec = $TimeoutSec; NotBefore = [datetime]::MinValue; Read = 0; Write = 0
    }
}

function Disconnect-Tracker {
    # The secret list stays until the script ends, so that an error that is shown afterwards is still cleaned.
    if ($null -ne $script:Conn) {
        $script:Conn.Client.Dispose()
        $script:Conn = $null
    }
}

# The seconds to wait for a Retry-After header, as seconds or as an HTTP date, never more than $Max; $Default when the header is absent or says nothing useful.
function Get-RetryDelaySecond {
    param([string]$Value, [int]$Default, [int]$Max = 120)
    $secs = 0.0
    $v = ([string]$Value).Trim()
    if ($v -match '^\d{1,9}$') { $secs = [double]$v }
    elseif ($v) {
        $d = [DateTimeOffset]::MinValue
        if ([DateTimeOffset]::TryParse($v, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$d)) { $secs = ($d - [DateTimeOffset]::UtcNow).TotalSeconds }
    }
    if ($secs -le 0) { return $Default }
    return [int][Math]::Min([Math]::Ceiling($secs), $Max)
}

function Get-ServiceMessage {
    param([string]$Text)
    $t = ([string]$Text).Trim()
    if (-not $t) { return '' }
    if ($t.StartsWith('{')) {
        try {
            $j = $t | ConvertFrom-Json -ErrorAction Stop
            $parts = New-Object System.Collections.Generic.List[string]
            $v = Get-RowText $j 'message'
            if ($v) { $parts.Add($v) }
            $em = $j.PSObject.Properties['errorMessages']
            if ($em -and $em.Value) { foreach ($m in @($em.Value)) { if ([string]$m -and $parts -notcontains [string]$m) { $parts.Add([string]$m) } } }
            $er = $j.PSObject.Properties['errors']
            if ($er -and (Test-JsonObject $er.Value)) { foreach ($p in $er.Value.PSObject.Properties) { $parts.Add("$($p.Name): $($p.Value)") } }
            if ($parts.Count -gt 0) { return (Protect-PublishText ($parts -join ' ') 300) }
        }
        catch { Write-Verbose 'The error body is not JSON; the text is used as it is.' }
    }
    if ($t.StartsWith('<')) { $t = [regex]::Replace($t, '(?s)<(script|style)\b.*?</\1>|<[^>]*>', ' ') }
    return (Protect-PublishText $t 300)
}

# What a refused request means for this target, and what to do about it. Nothing here holds a secret or the text of a finding.
function Get-TrackerFailure {
    param([int]$Status, [string]$Text, [string]$What)
    $conn = $script:Conn
    $detail = Get-ServiceMessage $Text
    $more = if ($detail) { " The service said: $detail" } else { '' }
    $adoToken = '499b84ac-1321-427f-aa17-267ca6975798'
    if ($conn.Kind -eq 'AzureDevOps') {
        switch ($Status) {
            401 { return (ConvertTo-PublishError "Azure DevOps did not accept the credential (HTTP 401, $What).$more" "Check that $($conn.Credential.Source) holds a current credential for $($conn.Base.Host): a personal access token (scope Work Items: Read & write) or a Microsoft Entra access token for the Azure DevOps resource $adoToken. A token expires, and it must be for this organization." -Status 401) }
            403 { return (ConvertTo-PublishError "Azure DevOps refused the request (HTTP 403, $What): the credential is accepted but may not do this.$more" 'A personal access token needs the scope Work Items: Read & write (vso.work_write); Work Items: Read (vso.work) is enough for a dry run. The person behind the credential also needs View work items in this node and Edit work items in this node on the area path, and Create tag definition on the project to add the ppcs tags (Contributors have all three by default).' -Status 403) }
            404 { return (ConvertTo-PublishError "Azure DevOps could not find what the request names (HTTP 404, $What).$more" 'Check -OrganizationUrl, -Project, -WorkItemType and -AreaPath.' -Status 404) }
            400 { return (ConvertTo-PublishError "Azure DevOps rejected the request (HTTP 400, $What).$more" 'Check -WorkItemType (it needs a Description field), -AreaPath, -IterationPath, the names and area paths in the -Assign file and -ClosedState. -SkipPriority leaves out the priority.' -Status 400) }
        }
    }
    else {
        switch ($Status) {
            401 {
                $try = if ($conn.Kind -eq 'JiraCloud') { 'Check PPCS_JIRA_USER (the Atlassian account email) and PPCS_JIRA_TOKEN (an API token that has not expired). An API token with scopes works only with https://api.atlassian.com/ex/jira/<cloud ID>: pass that address as -SiteUrl.' } else { 'Check PPCS_JIRA_PAT: a personal access token (Jira 8.14 or later) that has not expired.' }
                return (ConvertTo-PublishError "Jira did not accept the credential (HTTP 401, $What).$more" $try -Status 401)
            }
            403 { return (ConvertTo-PublishError "Jira refused the request (HTTP 403, $What): the credential is accepted but may not do this.$more" 'The account needs the project permissions Browse projects, Create issues, Edit issues, Transition issues and Add comments (a token with scopes: read:jira-work and write:jira-work).' -Status 403) }
            404 { return (ConvertTo-PublishError "Jira could not find the project or the issue (HTTP 404, $What). Jira also answers 404 when the account may not see the project.$more" 'Check -SiteUrl and -ProjectKey.' -Status 404) }
            400 { return (ConvertTo-PublishError "Jira rejected the request (HTTP 400, $What).$more" 'Check -ProjectKey and -IssueType: Summary, Description, Labels, Priority and Components (when the -Assign file names one) must be on the create screen of that issue type (-SkipPriority leaves Priority out), the components must exist in the project, and -ClosedState and -Resolution must exist in the workflow.' -Status 400) }
        }
    }
    if ($Status -eq 409 -or $Status -eq 412) {
        return (ConvertTo-PublishError "The item was changed by someone else after the script read it, or the service reports a conflict (HTTP $Status, $What).$more" 'Run again: the script reads the items again before it writes.' -Status $Status)
    }
    if ($Status -eq 429 -or $Status -eq 503) {
        return (ConvertTo-PublishError "The service is limiting requests (HTTP $Status, $What) and kept doing so after $($script:MaxRetry) retries.$more" 'Wait a few minutes and run again: the script is safe to rerun, it finds what it already did.' -Status $Status)
    }
    return (ConvertTo-PublishError "The service answered HTTP $Status ($What).$more" 'Run again with -Verbose to see the calls (never a secret). If it repeats, check the service status.' -Status $Status)
}

# One request to the tracker. The method is GET, POST, PATCH or PUT (there is no way to delete anything with this script). The address must be on the host that was configured,
# the credential goes in this request only, a redirect is an error, 429 and 503 are retried after the time the service names (Retry-After, at most two minutes), and a
# Retry-After on a good answer slows the next request down.
function Invoke-TrackerRequest {
    param([ValidateSet('GET', 'POST', 'PATCH', 'PUT')][string]$Method, [string]$Path, [string]$Query = '', $Body = $null, [string]$ContentType = 'application/json', [string]$What = 'a request', [switch]$ReadOnly)
    $conn = $script:Conn
    $text = $conn.BaseText + $Path
    if ($Query) { $text += '?' + $Query }
    $uri = $null
    if (-not [uri]::TryCreate($text, [System.UriKind]::Absolute, [ref]$uri)) {
        throw (ConvertTo-PublishError "The address for $What is not valid." 'Check the project name and the address you gave.')
    }
    $b = $conn.Base
    if ($uri.Scheme -ne $b.Scheme -or $uri.Host -ne $b.Host -or $uri.Port -ne $b.Port -or $uri.UserInfo) {
        throw (ConvertTo-PublishError "A request for $What was refused because its address is not on the host you configured ($($b.Host))." 'No credential was sent.')
    }
    if ($Method -eq 'GET' -or $ReadOnly) { $conn.Read++ } else { $conn.Write++ }
    $attempt = 0
    while ($true) {
        $wait = ($conn.NotBefore - [datetime]::UtcNow).TotalSeconds
        if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]([Math]::Min($wait, 120) * 1000)) }
        $status = 0
        $content = ''
        $retryAfter = ''
        $ctype = ''
        $location = ''
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::new($Method), $uri)
        $resp = $null
        try {
            $req.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue($conn.Credential.Scheme, $conn.Credential.Value)
            [void]$req.Headers.Accept.Add((New-Object System.Net.Http.Headers.MediaTypeWithQualityHeaderValue('application/json')))
            [void]$req.Headers.UserAgent.TryParseAdd('GOVerview-WorkItemPublisher')
            if ($null -ne $Body) { $req.Content = New-Object System.Net.Http.StringContent([string]$Body, [System.Text.Encoding]::UTF8, $ContentType) }
            $resp = $conn.Client.SendAsync($req).GetAwaiter().GetResult()
            $status = [int]$resp.StatusCode
            $content = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            $vals = $null
            if ($resp.Headers.TryGetValues('Retry-After', [ref]$vals)) { $retryAfter = [string]@($vals)[0] }
            if ($resp.Content.Headers.ContentType) { $ctype = [string]$resp.Content.Headers.ContentType.MediaType }
            if ($resp.Headers.Location) { $location = $resp.Headers.Location.ToString() }
        }
        catch {
            # PowerShell wraps what GetResult throws, so the real exception is the innermost one.
            $inner = $_.Exception
            $timedOut = $false
            while ($null -ne $inner) {
                if ($inner -is [System.OperationCanceledException]) { $timedOut = $true }
                if ($null -eq $inner.InnerException) { break }
                $inner = $inner.InnerException
            }
            if ($timedOut) {
                throw (ConvertTo-PublishError "$($b.Host) did not answer within $($conn.TimeoutSec) seconds ($What)." 'Check the address and your network, or raise -TimeoutSec, then run again: the script is safe to rerun.')
            }
            throw (ConvertTo-PublishError "There was no answer from $($b.Host) ($What): $(Protect-PublishText $inner.Message 200)" 'Check the address, your network and any proxy, then run again: the script is safe to rerun.')
        }
        finally {
            if ($null -ne $resp) { $resp.Dispose() }
            $req.Dispose()
        }
        Write-Verbose ('{0} {1} -> HTTP {2} ({3} ms)' -f $Method, $uri.AbsolutePath, $status, $watch.ElapsedMilliseconds)
        # HTTP 429 means that the request was not processed, so it is safe to repeat. HTTP 503 can come after the work was done (for example from a gateway), so it is repeated only
        # for a request that does no harm twice: a read, or a change that sets values (PUT, PATCH). A create, a transition or a comment is reported instead of repeated, so that
        # no item or comment is made twice; the next run finds what exists by its key.
        $repeatable = ($status -eq 429) -or ($status -eq 503 -and ($Method -eq 'GET' -or $Method -eq 'PUT' -or $Method -eq 'PATCH' -or $ReadOnly))
        if ($repeatable -and $attempt -lt $script:MaxRetry) {
            $attempt++
            $delay = Get-RetryDelaySecond -Value $retryAfter -Default ([Math]::Min([int][Math]::Pow(2, $attempt), 30))
            Write-Verbose "The service asked for a pause (HTTP $status): waiting $delay seconds before retry $attempt of $($script:MaxRetry)."
            Start-Sleep -Seconds $delay
            continue
        }
        if ($status -eq 503 -and -not $repeatable) {
            throw (ConvertTo-PublishError "The service was unavailable (HTTP 503, $What). The request was not repeated, because it may already have been done." 'Run again: the script finds what exists by its key. On Jira wait a few minutes first, because search can lag behind a create.' -Status 503)
        }
        if ($status -ge 300 -and $status -lt 400) {
            $to = ''
            $lu = $null
            if ($location -and [uri]::TryCreate($location, [System.UriKind]::RelativeOrAbsolute, [ref]$lu)) { $to = if ($lu.IsAbsoluteUri) { " ($($lu.Host))" } else { '' } }
            $try = if ($conn.Kind -eq 'AzureDevOps') { 'Azure DevOps redirects to a sign-in page when it does not accept the credential: check PPCS_ADO_PAT or PPCS_ADO_TOKEN and the organization address (https://dev.azure.com/<organization>).' } else { 'Check -SiteUrl: the site may have moved. Use the address your browser ends up on.' }
            throw (ConvertTo-PublishError "The service answered HTTP $status and asked the client to continue at another address$to ($What). The redirect was not followed, so no credential was sent there." $try -Status $status)
        }
        if ($status -ge 400) { throw (Get-TrackerFailure -Status $status -Text $content -What $What) }
        if ($retryAfter) { $conn.NotBefore = [datetime]::UtcNow.AddSeconds((Get-RetryDelaySecond -Value $retryAfter -Default 0 -Max 120)) }
        $json = $null
        if ($status -ne 204 -and -not [string]::IsNullOrWhiteSpace($content)) {
            if ($ctype -match 'html' -or ($ctype -notmatch 'json' -and $content.TrimStart() -notmatch '^[\[{]')) {
                $why = if ($conn.Kind -eq 'AzureDevOps') { ' This usually means that the credential was not accepted.' } else { '' }
                throw (ConvertTo-PublishError "The service answered with a web page instead of data (HTTP $status, $What).$why" 'Check the address and the credential, then run again.' -Status 401)
            }
            try { $json = $content | ConvertFrom-Json -ErrorAction Stop }
            catch { throw (ConvertTo-PublishError "The service answered with something that is not valid JSON (HTTP $status, $What)." 'Run again with -Verbose; if it repeats, check the service status and the address.' -Status $status) }
        }
        return [pscustomobject]@{ Status = $status; Json = $json }
    }
}

# ------------------------------------------------------------------ Azure DevOps
# REST API 7.1 (Microsoft Learn: rest/api/azure/devops/wit): a work item is created and changed with a JSON Patch document, the tagged items are found with a WIQL query
# (which returns only IDs) and read back in batches of 200, and the states of a work item type, each with its category, say which state is the closed one.
$script:AdoStateCache = @{}

function Get-AdoPath {
    param([string]$Project, [string]$Tail)
    return "/$([uri]::EscapeDataString($Project))/_apis/wit/$Tail"
}

function Get-AdoQuery {
    param($Cfg)
    return "api-version=$($Cfg.ApiVersion)"
}

function Get-PatchOp {
    param([string]$Path, $Value)
    return [ordered]@{ op = 'add'; path = $Path; value = $Value }
}

function Get-AdoStateMap {
    param($Cfg, [string]$Type)
    if ($script:AdoStateCache.ContainsKey($Type)) { return $script:AdoStateCache[$Type] }
    $r = Invoke-TrackerRequest -Method GET -Path (Get-AdoPath $Cfg.Project "workitemtypes/$([uri]::EscapeDataString($Type))/states") -Query (Get-AdoQuery $Cfg) -What "reading the states of the work item type $Type"
    $list = @($r.Json.value | Where-Object { $null -ne $_ })
    if ($list.Count -eq 0) { throw (ConvertTo-PublishError "Azure DevOps returned no states for the work item type '$(Protect-PublishText $Type 60)'." 'Check -WorkItemType.') }
    $category = @{}
    foreach ($s in $list) { $category[[string]$s.name] = [string]$s.category }
    $closed = @($list | Where-Object { $_.category -eq 'Completed' } | Select-Object -First 1)
    $open = @($list | Where-Object { $_.category -eq 'Proposed' } | Select-Object -First 1)
    $map = [pscustomobject]@{
        Category = $category; Closed = $(if ($closed.Count -gt 0) { [string]$closed[0].name } else { '' }); Open = $(if ($open.Count -gt 0) { [string]$open[0].name } else { '' })
        Name = @($list | ForEach-Object { [string]$_.name })
    }
    $script:AdoStateCache[$Type] = $map
    return $map
}

# The state to move an item to: the one the person named (it must exist for the type), or the first state of the Completed (close) or Proposed (reopen) category.
function Get-AdoTargetState {
    param($Cfg, [string]$Type, [string]$Role)
    $map = Get-AdoStateMap -Cfg $Cfg -Type $Type
    $want = if ($Role -eq 'Closed') { $Cfg.ClosedState } else { $Cfg.ReopenState }
    if ($want) {
        $hit = @($map.Name | Where-Object { $_ -ieq $want } | Select-Object -First 1)
        if ($hit.Count -eq 0) {
            throw (ConvertTo-PublishError "The state '$(Protect-PublishText $want 60)' does not exist for the work item type '$(Protect-PublishText $Type 60)' (its states: $(Protect-PublishText ($map.Name -join ', ') 200))." 'Pass -ClosedState or -ReopenState with one of those state names.')
        }
        return $hit[0]
    }
    $default = if ($Role -eq 'Closed') { $map.Closed } else { $map.Open }
    if (-not $default) {
        $category = if ($Role -eq 'Closed') { 'Completed' } else { 'Proposed' }
        throw (ConvertTo-PublishError "The work item type '$(Protect-PublishText $Type 60)' has no state in the $category category." 'Pass -ClosedState (or -ReopenState) with the state name to use.')
    }
    return $default
}

function Get-AdoExistingItem {
    param($Cfg, [string]$TenantKey)
    $wiql = "SELECT [System.Id] FROM WorkItems WHERE [System.TeamProject] = @project AND [System.Tags] CONTAINS '$($script:ToolTag)' ORDER BY [System.Id] ASC"
    $r = Invoke-TrackerRequest -Method POST -Path (Get-AdoPath $Cfg.Project 'wiql') -Query (Get-AdoQuery $Cfg) -Body (ConvertTo-Json -InputObject ([ordered]@{ query = $wiql }) -Compress) -What 'the query for the tagged work items' -ReadOnly
    $ids = New-Object 'System.Collections.Generic.List[int]'
    if ($null -ne $r.Json -and $r.Json.PSObject.Properties['workItems']) {
        foreach ($w in @($r.Json.workItems)) { if ($null -ne $w -and "$($w.id)" -match '^\d{1,10}$') { $ids.Add([int]$w.id) } }
    }
    if ($ids.Count -ge 20000) {
        throw (ConvertTo-PublishError 'The query for the tagged work items returned 20,000 items, which is as many as Azure DevOps returns, so some may be missing and a rerun could create duplicates.' 'Use a project of its own for these items, or remove the old closed ones, then run again.')
    }
    $fields = @('System.Id', 'System.Rev', 'System.State', 'System.Title', 'System.Tags', 'System.Description', 'System.WorkItemType')
    $items = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $ids.Count; $i += 200) {
        $chunk = @($ids.GetRange($i, [Math]::Min(200, $ids.Count - $i)))
        $body = ConvertTo-Json -InputObject ([ordered]@{ ids = $chunk; fields = $fields; errorPolicy = 'Omit' }) -Compress
        $b = Invoke-TrackerRequest -Method POST -Path (Get-AdoPath $Cfg.Project 'workitemsbatch') -Query (Get-AdoQuery $Cfg) -Body $body -What 'reading the tagged work items' -ReadOnly
        $got = @($b.Json.value | Where-Object { $null -ne $_ })
        if ($got.Count -lt $chunk.Count) {
            # An item that the query found but the read did not return could be one of ours; carrying on would create it a second time.
            throw (ConvertTo-PublishError "Azure DevOps returned $($got.Count) of the $($chunk.Count) work items that the query found, so some tagged items could not be read (they may have been deleted a moment ago, or this account may not see them). Nothing was done, so that no work item is created twice." 'Run again. If it repeats, check that the credential has View work items on every area path of the project.')
        }
        foreach ($w in $got) {
            $f = $w.fields
            $tags = @((Get-RowText $f 'System.Tags') -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            if ($tags -notcontains $script:ToolTag) { continue }
            $keys = @($tags | Where-Object { $p = Get-KeyPart $_; $null -ne $p -and $p.Tenant -eq $TenantKey })
            $allKeys = @($tags | Where-Object { $null -ne (Get-KeyPart $_) })
            if ($keys.Count -gt 0 -and $allKeys.Count -gt 1) {
                # Two keys on one item, of one tenant or of two, and no way to tell which finding (or which tenant) owns it: carrying on could change or duplicate it.
                throw (ConvertTo-PublishError "Work item $($w.id) carries more than one key tag ($(Protect-PublishText (@($allKeys | Select-Object -First 3) -join ', ') 200)), so the script cannot tell which finding or tenant it belongs to. Nothing was done." 'Remove all but one of its ppcs-key- tags (or remove its ppcs-governance tag, so that the script leaves it alone), then run again.')
            }
            if ($keys.Count -eq 0) { continue }
            $type = Get-RowText $f 'System.WorkItemType'
            if (-not $type) { $type = $Cfg.WorkItemType }
            $states = Get-AdoStateMap -Cfg $Cfg -Type $type
            $state = Get-RowText $f 'System.State'
            $cat = if ($states.Category.ContainsKey($state)) { $states.Category[$state] } else { '' }
            $rev = 0
            if ($w.PSObject.Properties['rev']) { [void][int]::TryParse([string]$w.rev, [ref]$rev) }
            # Only a state of the Completed category is closed. A Resolved item is still open work: it is kept up to date and closed when its finding passes, not reopened.
            [void]$items.Add([pscustomobject]@{
                    Ref = [string]$w.id; Numeric = [long]$w.id; Key = $keys[0].ToLowerInvariant(); Title = (Get-SafeText (Get-RowText $f 'System.Title')); State = $state
                    IsClosed = ($cat -eq 'Completed'); IsRemoved = ($cat -eq 'Removed'); Tag = $tags; Rev = $rev
                    Fingerprint = (Get-FingerprintFromText (Get-RowText $f 'System.Description')); Type = $type
                    Url = "$($script:Conn.BaseText)/$([uri]::EscapeDataString($Cfg.Project))/_workitems/edit/$($w.id)"
                })
        }
    }
    return , $items.ToArray()
}

function Invoke-AdoCreate {
    param($Cfg, $Entry, [string[]]$Managed, [string[]]$Extra, $Rule = $null)
    $ops = New-Object System.Collections.ArrayList
    [void]$ops.Add((Get-PatchOp '/fields/System.Title' $Entry.ItemTitle))
    [void]$ops.Add((Get-PatchOp '/fields/System.Description' (ConvertTo-AdoHtml -Block $Entry.Block -Footer (Get-FooterText $Entry.Fingerprint))))
    if (-not $Cfg.SkipPriority) { [void]$ops.Add((Get-PatchOp '/fields/Microsoft.VSTS.Common.Priority' $script:AdoPriority[$Entry.Severity])) }
    [void]$ops.Add((Get-PatchOp '/fields/System.Tags' ((@($Managed) + @($Extra)) -join '; ')))
    # The area path of the team for this owner role wins over -AreaPath.
    $area = $Cfg.AreaPath
    if ($null -ne $Rule -and $Rule.AreaPath) { $area = $Rule.AreaPath }
    if ($area) { [void]$ops.Add((Get-PatchOp '/fields/System.AreaPath' $area)) }
    if ($Cfg.IterationPath) { [void]$ops.Add((Get-PatchOp '/fields/System.IterationPath' $Cfg.IterationPath)) }
    if ($null -ne $Rule -and $Rule.User) { [void]$ops.Add((Get-PatchOp '/fields/System.AssignedTo' $Rule.User)) }
    $typeSegment = '$' + [uri]::EscapeDataString($Cfg.WorkItemType)
    $r = Invoke-TrackerRequest -Method POST -Path (Get-AdoPath $Cfg.Project "workitems/$typeSegment") -Query (Get-AdoQuery $Cfg) -Body (ConvertTo-Json -InputObject $ops.ToArray() -Depth 6 -Compress) -ContentType 'application/json-patch+json' -What "creating the work item for check $($Entry.Id)"
    $id = "$($r.Json.id)"
    if ($id -notmatch '^\d{1,10}$') { throw (ConvertTo-PublishError "Azure DevOps created a work item but did not return its ID (check $($Entry.Id))." 'Look for the tag ppcs-governance in the project before you run again.') }
    return [pscustomobject]@{ Ref = $id; Url = "$($script:Conn.BaseText)/$([uri]::EscapeDataString($Cfg.Project))/_workitems/edit/$id" }
}

# Tags and labels that this script owns and rewrites: the tool tag, the severity, area, owner and effort tags and the key of the item. Any other tag (a person's, or the key of
# another tenant) is kept.
function Test-ManagedTag {
    param([string]$Tag, [string]$OwnKey)
    return ($Tag -ieq $script:ToolTag -or $Tag -ieq $OwnKey -or $Tag -match '^ppcs-(severity|area|owner|effort)-')
}

# One PATCH: the content of the item (when $Entry is given), its state (when $State is given) and a comment (the History field). It starts with a test of the revision that was
# read, so the item is changed only if nobody (for example a person who took the ppcs tags off) changed it since.
function Invoke-AdoUpdate {
    param($Cfg, $Existing, $Entry = $null, [string[]]$Managed = @(), [string[]]$Extra = @(), [string]$State = '', [string]$Comment = '')
    $ops = New-Object System.Collections.ArrayList
    if ($Existing.Rev -gt 0) { [void]$ops.Add([ordered]@{ op = 'test'; path = '/rev'; value = [int]$Existing.Rev }) }
    if ($null -ne $Entry) {
        [void]$ops.Add((Get-PatchOp '/fields/System.Title' $Entry.ItemTitle))
        [void]$ops.Add((Get-PatchOp '/fields/System.Description' (ConvertTo-AdoHtml -Block $Entry.Block -Footer (Get-FooterText $Entry.Fingerprint))))
        if (-not $Cfg.SkipPriority) { [void]$ops.Add((Get-PatchOp '/fields/Microsoft.VSTS.Common.Priority' $script:AdoPriority[$Entry.Severity])) }
        $final = New-Object 'System.Collections.Generic.List[string]'
        foreach ($t in (@($Existing.Tag | Where-Object { -not (Test-ManagedTag $_ $Existing.Key) }) + @($Managed))) { if ($t -and -not $final.Contains($t)) { $final.Add($t) } }
        foreach ($t in @($Extra)) { if ($t -and -not (@($final | Where-Object { $_ -ieq $t }).Count)) { $final.Add($t) } }
        [void]$ops.Add((Get-PatchOp '/fields/System.Tags' ($final -join '; ')))
    }
    if ($State) { [void]$ops.Add((Get-PatchOp '/fields/System.State' $State)) }
    if ($Comment) { [void]$ops.Add((Get-PatchOp '/fields/System.History' (ConvertTo-HtmlText $Comment))) }
    [void](Invoke-TrackerRequest -Method PATCH -Path (Get-AdoPath $Cfg.Project "workitems/$($Existing.Ref)") -Query (Get-AdoQuery $Cfg) -Body (ConvertTo-Json -InputObject $ops.ToArray() -Depth 6 -Compress) -ContentType 'application/json-patch+json' -What "changing work item $($Existing.Ref)")
}

# ------------------------------------------------------------------ Jira
# Jira Cloud REST API v3 (developer.atlassian.com/cloud/jira/platform/rest/v3): issues are found with POST /search/jql (a page token, no total) and described in Atlassian
# Document Format. Jira Data Center and Server REST API v2: POST /search (startAt, total) and wiki markup. Both move an issue with GET and POST .../transitions.
function Get-JiraBase {
    param($Cfg)
    if ($Cfg.Kind -eq 'JiraCloud') { return '/rest/api/3' }
    return '/rest/api/2'
}

function Get-JiraDescription {
    param($Cfg, $Entry)
    $footer = Get-FooterText $Entry.Fingerprint
    if ($Cfg.Kind -eq 'JiraCloud') { return (ConvertTo-JiraAdf -Block $Entry.Block -Footer $footer) }
    return (ConvertTo-JiraWiki -Block $Entry.Block -Footer $footer)
}

function Get-JiraCommentBody {
    param($Cfg, [string]$Text)
    if ($Cfg.Kind -eq 'JiraCloud') { return (ConvertTo-JiraAdf -Block @() -Footer $Text) }
    return (ConvertTo-WikiText $Text)
}

function Get-JiraExistingItem {
    param($Cfg, [string]$TenantKey)
    $base = Get-JiraBase $Cfg
    $jql = 'project = "{0}" AND labels = "{1}" ORDER BY created ASC' -f $Cfg.ProjectKey, $script:ToolTag
    $fields = @('summary', 'status', 'labels', 'description')
    $items = New-Object System.Collections.ArrayList
    $token = ''
    $start = 0
    $pages = 0
    $more = $true
    while ($more) {
        $pages++
        if ($pages -gt 200) {
            throw (ConvertTo-PublishError 'The search for the tagged Jira issues has more than 200 pages, so some may be missing and a rerun could create duplicates.' 'Use a Jira project of its own for these issues, or close and archive the old ones, then run again.')
        }
        if ($Cfg.Kind -eq 'JiraCloud') {
            $body = [ordered]@{ jql = $jql; fields = $fields; maxResults = 100 }
            if ($token) { $body['nextPageToken'] = $token }
            $path = "$base/search/jql"
        }
        else {
            $body = [ordered]@{ jql = $jql; fields = $fields; maxResults = 100; startAt = $start }
            $path = "$base/search"
        }
        $r = Invoke-TrackerRequest -Method POST -Path $path -Body (ConvertTo-Json -InputObject $body -Depth 6 -Compress) -What 'the search for the tagged issues' -ReadOnly
        $issues = @($r.Json.issues | Where-Object { $null -ne $_ })
        foreach ($i in $issues) {
            $key = [string]$i.key
            if ($key -notmatch '^[A-Z][A-Z0-9_]*-\d{1,10}$') { continue }
            $f = $i.fields
            $labels = @($f.labels | Where-Object { $_ } | ForEach-Object { [string]$_ })
            if ($labels -notcontains $script:ToolTag) { continue }
            $keys = @($labels | Where-Object { $p = Get-KeyPart $_; $null -ne $p -and $p.Tenant -eq $TenantKey })
            $allKeys = @($labels | Where-Object { $null -ne (Get-KeyPart $_) })
            if ($keys.Count -gt 0 -and $allKeys.Count -gt 1) {
                throw (ConvertTo-PublishError "Issue $key carries more than one key label ($(Protect-PublishText (@($allKeys | Select-Object -First 3) -join ', ') 200)), so the script cannot tell which finding or tenant it belongs to. Nothing was done." 'Remove all but one of its ppcs-key- labels (or remove its ppcs-governance label, so that the script leaves it alone), then run again.')
            }
            if ($keys.Count -eq 0) { continue }
            $cat = ''
            if ($f.status -and $f.status.statusCategory) { $cat = [string]$f.status.statusCategory.key }
            $descText = ''
            if ($f.description) { $descText = if ($f.description -is [string]) { $f.description } else { ConvertTo-Json -InputObject $f.description -Depth 32 -Compress } }
            [void]$items.Add([pscustomobject]@{
                    Ref = $key; Numeric = [long]($key -replace '^.*-', ''); Key = $keys[0].ToLowerInvariant(); Title = (Get-SafeText ([string]$f.summary))
                    State = $(if ($f.status) { [string]$f.status.name } else { '' }); IsClosed = ($cat -eq 'done'); IsRemoved = $false; Tag = $labels
                    Fingerprint = (Get-FingerprintFromText $descText); Type = ''; Url = "$($script:Conn.BaseText)/browse/$key"
                })
        }
        if ($Cfg.Kind -eq 'JiraCloud') {
            $token = Get-RowText $r.Json 'nextPageToken'
            $more = ($token -and (Get-RowText $r.Json 'isLast') -ne 'True')
        }
        else {
            $start += $issues.Count
            $total = 0
            [void][int]::TryParse((Get-RowText $r.Json 'total'), [ref]$total)
            $more = ($issues.Count -gt 0 -and $start -lt $total)
        }
    }
    return , $items.ToArray()
}

# Jira search is eventually consistent: an issue that was just created may not be found for a while, and a run that follows at once would create it again. After issues were
# created, the script waits (at most a minute) until the search finds the last one. It returns whether the search did.
function Wait-JiraSearch {
    param($Cfg, [string]$IssueKey)
    $jql = 'project = "{0}" AND labels = "{1}" AND key = "{2}"' -f $Cfg.ProjectKey, $script:ToolTag, $IssueKey
    $path = if ($Cfg.Kind -eq 'JiraCloud') { "$(Get-JiraBase $Cfg)/search/jql" } else { "$(Get-JiraBase $Cfg)/search" }
    $deadline = [datetime]::UtcNow.AddSeconds($script:SearchWaitSeconds)
    while ($true) {
        $body = [ordered]@{ jql = $jql; fields = @('summary'); maxResults = 1 }
        if ($Cfg.Kind -ne 'JiraCloud') { $body['startAt'] = 0 }
        $r = Invoke-TrackerRequest -Method POST -Path $path -Body (ConvertTo-Json -InputObject $body -Compress) -What 'checking that the search finds the new issues' -ReadOnly
        if (@($r.Json.issues | Where-Object { $null -ne $_ }).Count -gt 0) { return $true }
        if ([datetime]::UtcNow -ge $deadline) { return $false }
        Start-Sleep -Seconds $script:SearchPollSeconds
    }
}

function Invoke-JiraCreate {
    param($Cfg, $Entry, [string[]]$Managed, [string[]]$Extra, $Rule = $null)
    $fields = [ordered]@{
        project = [ordered]@{ key = $Cfg.ProjectKey }
        issuetype = [ordered]@{ name = $Cfg.IssueType }
        summary = $Entry.ItemTitle
        description = (Get-JiraDescription -Cfg $Cfg -Entry $Entry)
        labels = @((@($Managed) + @($Extra)) | Select-Object -Unique)
    }
    if (-not $Cfg.SkipPriority) { $fields['priority'] = [ordered]@{ name = $script:JiraPriority[$Entry.Severity] } }
    if ($null -ne $Rule -and $Rule.User) { $fields['assignee'] = $(if ($Cfg.Kind -eq 'JiraCloud') { [ordered]@{ accountId = $Rule.User } } else { [ordered]@{ name = $Rule.User } }) }
    if ($null -ne $Rule -and $Rule.Component) { $fields['components'] = @([ordered]@{ name = $Rule.Component }) }
    $r = Invoke-TrackerRequest -Method POST -Path "$(Get-JiraBase $Cfg)/issue" -Body (ConvertTo-Json -InputObject ([ordered]@{ fields = $fields }) -Depth 32 -Compress) -What "creating the issue for check $($Entry.Id)"
    $key = [string]$r.Json.key
    if ($key -notmatch '^[A-Z][A-Z0-9_]*-\d{1,10}$') { throw (ConvertTo-PublishError "Jira created an issue but did not return its key (check $($Entry.Id))." 'Look for the label ppcs-governance in the project before you run again.') }
    return [pscustomobject]@{ Ref = $key; Url = "$($script:Conn.BaseText)/browse/$key" }
}

function Invoke-JiraUpdate {
    param($Cfg, $Existing, $Entry, [string[]]$Managed, [string[]]$Extra)
    $fields = [ordered]@{ summary = $Entry.ItemTitle; description = (Get-JiraDescription -Cfg $Cfg -Entry $Entry) }
    if (-not $Cfg.SkipPriority) { $fields['priority'] = [ordered]@{ name = $script:JiraPriority[$Entry.Severity] } }
    $want = @((@($Managed) + @($Extra)) | Select-Object -Unique)
    $ops = New-Object System.Collections.ArrayList
    foreach ($l in $want) { if (@($Existing.Tag | Where-Object { $_ -ceq $l }).Count -eq 0) { [void]$ops.Add([ordered]@{ add = $l }) } }
    foreach ($l in @($Existing.Tag | Where-Object { Test-ManagedTag $_ $Existing.Key })) { if (@($want | Where-Object { $_ -ceq $l }).Count -eq 0) { [void]$ops.Add([ordered]@{ remove = $l }) } }
    $body = [ordered]@{ fields = $fields }
    if ($ops.Count -gt 0) { $body['update'] = [ordered]@{ labels = $ops.ToArray() } }
    [void](Invoke-TrackerRequest -Method PUT -Path "$(Get-JiraBase $Cfg)/issue/$($Existing.Ref)" -Body (ConvertTo-Json -InputObject $body -Depth 32 -Compress) -What "changing issue $($Existing.Ref)")
}

# The transition that moves the issue to the closed (category Done) or the open (category To Do) side, or to the status the person named. A transition that asks for a
# resolution gets -Resolution; one that asks for anything else this script cannot fill is reported.
function Get-JiraTransitionBody {
    param($Cfg, $Existing, [string]$Role)
    $base = Get-JiraBase $Cfg
    $r = Invoke-TrackerRequest -Method GET -Path "$base/issue/$($Existing.Ref)/transitions" -Query 'expand=transitions.fields' -What "reading the transitions of issue $($Existing.Ref)"
    $list = @($r.Json.transitions | Where-Object { $null -ne $_ })
    $want = if ($Role -eq 'Closed') { $Cfg.ClosedState } else { $Cfg.ReopenState }
    $categoryKey = if ($Role -eq 'Closed') { 'done' } else { 'new' }
    $pick = @($list | Where-Object {
            if ($want) { ([string]$_.to.name -ieq $want) -or ([string]$_.name -ieq $want) }
            else { $_.to -and $_.to.statusCategory -and [string]$_.to.statusCategory.key -eq $categoryKey }
        } | Select-Object -First 1)
    if ($pick.Count -eq 0) {
        $target = if ($want) { "the status '$(Protect-PublishText $want 60)'" } elseif ($Role -eq 'Closed') { 'a status in the Done category' } else { 'a status in the To Do category' }
        $offer = (@($list | ForEach-Object { [string]$_.name }) -join ', ')
        $offered = if ($offer) { "it offers: $(Protect-PublishText $offer 200)" } else { 'it offers no transition from there' }
        throw (ConvertTo-PublishError "Jira offers no transition to $target from the status '$(Protect-PublishText $Existing.State 60)' of issue $($Existing.Ref) ($offered)." 'Pass -ClosedState or -ReopenState with the name of a status that the workflow allows from there.')
    }
    $t = $pick[0]
    $body = [ordered]@{ transition = [ordered]@{ id = [string]$t.id } }
    if ($t.fields) {
        $fields = [ordered]@{}
        foreach ($p in $t.fields.PSObject.Properties) {
            $required = ($p.Value -and $p.Value.required -eq $true -and $p.Value.hasDefaultValue -ne $true)
            if (-not $required) { continue }
            if ($p.Name -eq 'resolution') { $fields['resolution'] = [ordered]@{ name = $Cfg.Resolution } }
            else { throw (ConvertTo-PublishError "The transition '$(Protect-PublishText ([string]$t.name) 60)' of issue $($Existing.Ref) requires the field '$(Protect-PublishText $p.Name 60)', which this script cannot fill." 'Change the workflow so that the transition does not require it, or move the issue by hand.') }
        }
        if ($fields.Count -gt 0) { $body['fields'] = $fields }
    }
    return $body
}

function Invoke-JiraTransition {
    param($Cfg, $Existing, [string]$Role, [string]$Comment)
    $body = Get-JiraTransitionBody -Cfg $Cfg -Existing $Existing -Role $Role
    [void](Invoke-TrackerRequest -Method POST -Path "$(Get-JiraBase $Cfg)/issue/$($Existing.Ref)/transitions" -Body (ConvertTo-Json -InputObject $body -Depth 8 -Compress) -What "moving issue $($Existing.Ref)")
    # The comment follows the transition: when the transition is refused no comment is left behind.
    if ($Comment) { Send-JiraComment -Cfg $Cfg -Existing $Existing -Comment $Comment -Done 'moved' }
}

# A comment is a courtesy that follows a change that already happened, so one that fails (a field it cannot take, a hiccup) is noted and does not hide the change. A refused
# credential (401 or 403) is not hidden: it is raised, and the run stops, because every later comment would be refused too.
function Send-JiraComment {
    param($Cfg, $Existing, [string]$Comment, [string]$Done)
    try { [void](Invoke-TrackerRequest -Method POST -Path "$(Get-JiraBase $Cfg)/issue/$($Existing.Ref)/comment" -Body (ConvertTo-Json -InputObject ([ordered]@{ body = (Get-JiraCommentBody -Cfg $Cfg -Text $Comment) }) -Depth 32 -Compress) -What "commenting on issue $($Existing.Ref)") }
    catch {
        $status = 0
        if ($_.Exception.Data.Contains('Status')) { $status = [int]$_.Exception.Data['Status'] }
        if ($status -in 401, 403) {
            throw (ConvertTo-PublishError "The issue $($Existing.Ref) was $Done, but its comment was refused: $(Protect-PublishText $_.Exception.Message 200)" 'The account needs the project permission Add comments (a token with scopes: write:jira-work).' -Status $status)
        }
        $script:Notes.Add("The comment on issue $($Existing.Ref) could not be added ($(Protect-PublishText $_.Exception.Message 160)), but the issue was $Done.")
    }
}

function Invoke-JiraComment {
    param($Cfg, $Existing, [string]$Comment)
    Send-JiraComment -Cfg $Cfg -Existing $Existing -Comment $Comment -Done 'changed'
}

# ------------------------------------------------------------------ one interface for both targets
function Get-ExistingItem {
    param($Cfg, [string]$TenantKey)
    $items = if ($Cfg.Kind -eq 'AzureDevOps') { Get-AdoExistingItem -Cfg $Cfg -TenantKey $TenantKey } else { Get-JiraExistingItem -Cfg $Cfg -TenantKey $TenantKey }
    return , $items
}

function Invoke-ItemCreate {
    param($Cfg, $Entry)
    $managed = Get-EntryTag $Entry
    $rule = $null
    if ($Entry.OwnerRole -and $Cfg.Assign.ContainsKey($Entry.OwnerRole)) { $rule = $Cfg.Assign[$Entry.OwnerRole] }
    if ($Cfg.Kind -eq 'AzureDevOps') { return (Invoke-AdoCreate -Cfg $Cfg -Entry $Entry -Managed $managed -Extra $Cfg.ExtraTag -Rule $rule) }
    return (Invoke-JiraCreate -Cfg $Cfg -Entry $Entry -Managed $managed -Extra $Cfg.ExtraTag -Rule $rule)
}

function Invoke-ItemUpdate {
    param($Cfg, $Entry, $Existing, [string]$Comment)
    $managed = Get-EntryTag $Entry
    if ($Cfg.Kind -eq 'AzureDevOps') { Invoke-AdoUpdate -Cfg $Cfg -Existing $Existing -Entry $Entry -Managed $managed -Extra $Cfg.ExtraTag -Comment $Comment; return }
    Invoke-JiraUpdate -Cfg $Cfg -Existing $Existing -Entry $Entry -Managed $managed -Extra $Cfg.ExtraTag
    if ($Comment) { Invoke-JiraComment -Cfg $Cfg -Existing $Existing -Comment $Comment }
}

function Invoke-ItemClose {
    param($Cfg, $Existing, [string]$Comment)
    if ($Cfg.Kind -eq 'AzureDevOps') {
        $state = Get-AdoTargetState -Cfg $Cfg -Type $Existing.Type -Role 'Closed'
        Invoke-AdoUpdate -Cfg $Cfg -Existing $Existing -State $state -Comment $Comment
        return
    }
    Invoke-JiraTransition -Cfg $Cfg -Existing $Existing -Role 'Closed' -Comment $Comment
}

# $Entry carries the new content when the item changed as well; the comment says why it is open again.
function Invoke-ItemReopen {
    param($Cfg, $Existing, $Entry, [bool]$Content, [string]$Comment)
    $managed = Get-EntryTag $Entry
    if ($Cfg.Kind -eq 'AzureDevOps') {
        $state = Get-AdoTargetState -Cfg $Cfg -Type $Existing.Type -Role 'Open'
        if ($Content) { Invoke-AdoUpdate -Cfg $Cfg -Existing $Existing -Entry $Entry -Managed $managed -Extra $Cfg.ExtraTag -State $state -Comment $Comment }
        else { Invoke-AdoUpdate -Cfg $Cfg -Existing $Existing -State $state -Comment $Comment }
        return
    }
    Invoke-JiraTransition -Cfg $Cfg -Existing $Existing -Role 'Open' -Comment $Comment
    if ($Content) { Invoke-JiraUpdate -Cfg $Cfg -Existing $Existing -Entry $Entry -Managed $managed -Extra $Cfg.ExtraTag }
}

# ------------------------------------------------------------------ what to do
function Get-ValidName {
    param([string]$Text, [string]$ParameterName, [int]$Max = 100, [switch]$Required)
    $t = ([string]$Text).Trim()
    if (-not $t) {
        if ($Required) { throw (ConvertTo-PublishError "$ParameterName is required for this target." "Pass $ParameterName.") }
        return ''
    }
    if ($t.Length -gt $Max -or $t -match '[\x00-\x1F\x7F]') {
        throw (ConvertTo-PublishError "$ParameterName is not valid (up to $Max characters, no control characters)." "Check $ParameterName.")
    }
    return $t
}

# -Assign: a small JSON file that maps an owner role to the user (and the team) a new item goes to. A value that is a text is a user. An object may hold User, AreaPath (Azure
# DevOps: the area path of the team that owns the work) and Component (Jira: the project component); what a target does not use is ignored, and the plan says so.
function Read-AssignMap {
    param([string]$Path)
    $map = @{}
    if (-not $Path) { return $map }
    $example = 'For example { "Power Platform admin": "alice@contoso.com", "Governance lead": { "User": "bob@contoso.com", "AreaPath": "Governance\\Leads", "Component": "Governance" } }.'
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw (ConvertTo-PublishError "The -Assign file was not found: $(Protect-PublishText $Path 200)" "Check the path. The file maps an owner role to a user or a team. $example")
    }
    if ((Get-Item -LiteralPath $Path).Length -gt 65536) { throw (ConvertTo-PublishError 'The -Assign file is larger than 64 KB.' 'It should hold one short line for each owner role.') }
    $j = Read-JsonFile -Path $Path -What 'The -Assign file'
    if (-not (Test-JsonObject $j)) {
        throw (ConvertTo-PublishError 'The -Assign file must be a JSON object that maps an owner role to a user or a team.' $example)
    }
    $limit = @{ User = 256; AreaPath = 400; Component = 256 }
    foreach ($p in $j.PSObject.Properties) {
        $name = Get-SafeText $p.Name
        $label = "The entry '$(Protect-PublishText $name 60)' of the -Assign file"
        $rule = [ordered]@{ User = ''; AreaPath = ''; Component = '' }
        if ($p.Value -is [string]) { $rule['User'] = $p.Value }
        elseif (Test-JsonObject $p.Value) {
            foreach ($q in $p.Value.PSObject.Properties) {
                $known = @($limit.Keys | Where-Object { $_ -ieq $q.Name })
                if ($known.Count -eq 0) { throw (ConvertTo-PublishError "$label has a name that is not User, AreaPath or Component ($(Protect-PublishText $q.Name 40))." $example) }
                if ($q.Value -isnot [string]) { throw (ConvertTo-PublishError "${label}: $($known[0]) must be a text." $example) }
                $rule[$known[0]] = $q.Value
            }
        }
        else { throw (ConvertTo-PublishError "$label is not a user (a text) or a team (an object with User, AreaPath or Component)." $example) }
        $any = $false
        foreach ($k in @($limit.Keys)) {
            $v = ([string]$rule[$k]).Trim()
            if (-not $v) { $rule[$k] = ''; continue }
            if ($v.Length -gt $limit[$k] -or $v -match '[\x00-\x1F\x7F]' -or ($k -ne 'AreaPath' -and $v -match '[;<>]')) {
                throw (ConvertTo-PublishError "${label}: $k is not valid (up to $($limit[$k]) characters, with no control character$(if ($k -ne 'AreaPath') { ', semicolon or angle bracket' }))." 'Azure DevOps: a sign-in address or display name, and an area path. Jira Cloud: an account ID, and a component name. Jira Data Center: a user name, and a component name.')
            }
            $rule[$k] = $v
            $any = $true
        }
        if (-not $any) { throw (ConvertTo-PublishError "${label} names no user and no team." $example) }
        $map[$name] = [pscustomobject]$rule
    }
    return $map
}

# The parameters for the chosen target, checked, with the address parsed (https only) and the kind of credential it needs.
function Get-TargetConfig {
    param($Opt)
    if (-not $Opt.Target) { throw (ConvertTo-PublishError 'No target was chosen.' 'Pass -Target AzureDevOps (with -OrganizationUrl and -Project) or -Target Jira (with -SiteUrl and -ProjectKey).') }
    $cfg = [ordered]@{
        Kind = ''; Label = ''; BaseUri = $null; Project = ''; WorkItemType = ''; AreaPath = ''; IterationPath = ''; ApiVersion = ''; ProjectKey = ''; IssueType = ''; Resolution = ''
        ClosedState = (Get-ValidName $Opt.ClosedState '-ClosedState' 60); ReopenState = (Get-ValidName $Opt.ReopenState '-ReopenState' 60)
        SkipPriority = [bool]$Opt.SkipPriority; ExtraTag = (Get-ExtraTag $Opt.Tag); Assign = (Read-AssignMap $Opt.Assign)
    }
    if ($Opt.Target -eq 'AzureDevOps') {
        $cfg.Kind = 'AzureDevOps'
        $cfg.Label = 'Azure DevOps'
        $cfg.BaseUri = Get-TrackerBaseUri -Url $Opt.OrganizationUrl -ParameterName '-OrganizationUrl' -Example 'https://dev.azure.com/contoso'
        if ($cfg.BaseUri.Host -eq 'dev.azure.com' -and @($cfg.BaseUri.AbsolutePath.Split('/', [System.StringSplitOptions]::RemoveEmptyEntries)).Count -ne 1) {
            throw (ConvertTo-PublishError '-OrganizationUrl must be the organization address, https://dev.azure.com/<organization>, with no project in it.' 'Give the project with -Project.')
        }
        $cfg.Project = Get-ValidName $Opt.Project '-Project' 64 -Required
        $cfg.WorkItemType = Get-ValidName $Opt.WorkItemType '-WorkItemType' 64 -Required
        $cfg.AreaPath = Get-ValidName $Opt.AreaPath '-AreaPath' 400
        $cfg.IterationPath = Get-ValidName $Opt.IterationPath '-IterationPath' 400
        $cfg.ApiVersion = [string]$Opt.AdoApiVersion
        if ($cfg.ApiVersion -notmatch '^\d+\.\d+(-preview(\.\d+)?)?$') { throw (ConvertTo-PublishError '-AdoApiVersion is not an API version.' 'Use a version such as 7.1.') }
    }
    else {
        $base = Get-TrackerBaseUri -Url $Opt.SiteUrl -ParameterName '-SiteUrl' -Example 'https://contoso.atlassian.net'
        $edition = $Opt.JiraEdition
        if ($edition -eq 'Auto') { $edition = if ($base.Host -like '*.atlassian.net' -or $base.Host -eq 'api.atlassian.com') { 'Cloud' } else { 'DataCenter' } }
        $cfg.Kind = if ($edition -eq 'Cloud') { 'JiraCloud' } else { 'JiraDataCenter' }
        $cfg.Label = if ($edition -eq 'Cloud') { 'Jira Cloud' } else { 'Jira Data Center' }
        $cfg.BaseUri = $base
        $key = (Get-ValidName $Opt.ProjectKey '-ProjectKey' 20 -Required).ToUpperInvariant()
        if ($key -notmatch '^[A-Z][A-Z0-9_]{1,19}$') { throw (ConvertTo-PublishError '-ProjectKey is not a Jira project key.' 'A project key is letters, digits and underscores that start with a letter, for example GOV.') }
        $cfg.ProjectKey = $key
        $cfg.Project = $key
        $cfg.IssueType = Get-ValidName $Opt.IssueType '-IssueType' 60 -Required
        $cfg.Resolution = Get-ValidName $Opt.Resolution '-Resolution' 60 -Required
    }
    return [pscustomobject]$cfg
}

function Select-PrimaryItem {
    param([object[]]$Item)
    $open = @($Item | Where-Object { -not $_.IsClosed -and -not $_.IsRemoved } | Sort-Object Numeric)
    if ($open.Count -gt 0) { return $open[0] }
    # Of the items that are not open, a closed one can be reopened, so it comes before one that a person removed.
    $closed = @($Item | Where-Object { $_.IsClosed -and -not $_.IsRemoved } | Sort-Object Numeric -Descending)
    if ($closed.Count -gt 0) { return $closed[0] }
    return @($Item | Sort-Object Numeric -Descending)[0]
}

function Get-SeverityFromTag {
    param([string[]]$Tag)
    foreach ($t in @($Tag)) {
        $m = [regex]::Match($t, '^ppcs-severity-(critical|high|medium|low)$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($m.Success) { $v = $m.Groups[1].Value.ToLowerInvariant(); return $v.Substring(0, 1).ToUpperInvariant() + $v.Substring(1) }
    }
    return ''
}

# Decides, for every key, whether to create, update, close, reopen or leave an item. A finding that is open and in scope has an item; an item whose finding is fixed, accepted,
# informational, rolled up or (in a complete run) gone is closed; a finding that is open again reopens its closed item; what cannot be told (Not verified, a partial run, an item a
# person removed) is left as it is, and said so.
function Get-PublishPlan {
    param([object[]]$Entry, $Rolled, $NonOpen, [object[]]$Existing, $Completeness, [string]$MinimumSeverity, [bool]$IncludeWarning, [string]$RunDate, $UnavailableId = @{})
    $limit = Get-SeverityLimit $MinimumSeverity
    $byKey = @{}
    foreach ($x in $Existing) {
        if (-not $byKey.ContainsKey($x.Key)) { $byKey[$x.Key] = New-Object System.Collections.ArrayList }
        [void]$byKey[$x.Key].Add($x)
    }
    $items = New-Object System.Collections.ArrayList
    $skipped = New-Object System.Collections.ArrayList
    $settled = 0
    $handled = @{}
    $add = {
        param($Action, $Key, $Id, $Title, $Entry, $Existing, $Reason, $Detail, $Rank, $Content, $Comment)
        [void]$items.Add([pscustomobject]@{
                Action = $Action; Key = $Key; Id = $Id; Title = $Title; Entry = $Entry; Existing = $Existing; Reason = $Reason; Detail = $Detail; Rank = $Rank; Content = $Content
                Comment = $Comment; Result = ''; Error = ''; NewRef = $(if ($Existing) { $Existing.Ref } else { '' }); Url = $(if ($Existing) { $Existing.Url } else { '' })
                Tie = $(if ($Entry) { $Entry.Finding.RowKey } else { $Key })
            })
    }
    foreach ($e in $Entry) {
        $e.InScope = ([array]::IndexOf($script:SeverityOrder, $e.Severity) -le $limit) -and ($e.Status -eq 'Fail' -or ($IncludeWarning -and $e.Status -eq 'Warning'))
        $handled[$e.Key] = $true
        $ex = $null
        if ($byKey.ContainsKey($e.Key)) {
            $ex = Select-PrimaryItem $byKey[$e.Key]
            if ($byKey[$e.Key].Count -gt 1) { $script:Notes.Add("$($byKey[$e.Key].Count) items carry the key of check $($e.Id); only $($ex.Ref) is kept up to date.") }
        }
        if ($null -eq $ex) {
            if ($e.InScope) { & $add 'Create' $e.Key $e.Id $e.ItemTitle $e $null '' '' $e.Rank $true '' }
            else { [void]$skipped.Add([pscustomobject]@{ Reason = 'OutOfScope'; Id = $e.Id; Title = $e.ItemTitle }) }
        }
        elseif ($ex.IsRemoved) { [void]$skipped.Add([pscustomobject]@{ Reason = 'Removed'; Id = $e.Id; Title = $e.ItemTitle }) }
        elseif ($ex.IsClosed) {
            if ($e.InScope) { & $add 'Reopen' $e.Key $e.Id $e.ItemTitle $e $ex '' '' $e.Rank ($ex.Fingerprint -ne $e.Fingerprint) (Get-CommentText -Kind 'Reopen' -RunDate $RunDate -Entry $e) }
            else { [void]$skipped.Add([pscustomobject]@{ Reason = 'OutOfScope'; Id = $e.Id; Title = $e.ItemTitle }) }
        }
        elseif ($ex.Fingerprint -eq $e.Fingerprint) { & $add 'Unchanged' $e.Key $e.Id $e.ItemTitle $e $ex '' '' $e.Rank $false '' }
        else {
            $old = Get-SeverityFromTag $ex.Tag
            $comment = if ($old -and $old -ne $e.Severity) { Get-CommentText -Kind 'Severity' -RunDate $RunDate -Entry $e -Detail $old } else { '' }
            $detail = if ($comment) { "severity $old to $($e.Severity)" } else { 'text changed' }
            & $add 'Update' $e.Key $e.Id $e.ItemTitle $e $ex '' $detail $e.Rank $true $comment
        }
    }
    foreach ($key in @($byKey.Keys | Sort-Object)) {
        if ($handled.ContainsKey($key)) { continue }
        # Every open item of the key is settled, not only the one that would be kept up to date, so that a duplicate does not outlive its finding.
        $openItems = @($byKey[$key] | Where-Object { -not $_.IsClosed -and -not $_.IsRemoved } | Sort-Object Numeric)
        if ($openItems.Count -eq 0) { $settled++; continue }
        $part = Get-KeyPart $key
        $id = if ($part) { $part.Id -replace '^(\d+)-(\d+)$', '$1.$2' } else { $key }
        $title = if ($openItems[0].Title) { $openItems[0].Title } else { $key }
        $non = $null
        if ($NonOpen.ContainsKey($key)) { $non = $NonOpen[$key]; $id = $non.Id }
        # What cannot be told is left as it is: a check that could not be verified (also under another title), and a finding that is merely missing from a run that was not complete.
        $skipReason = ''
        if ($non -and $non.Status -eq 'Unavailable') { $skipReason = 'NotVerified' }
        elseif (-not $non -and -not $Rolled.ContainsKey($key)) {
            if (-not $Completeness.Complete) { $skipReason = 'Partial' }
            elseif ($part -and $UnavailableId.ContainsKey($part.Id)) { $skipReason = 'NotVerified' }
        }
        if ($skipReason) { [void]$skipped.Add([pscustomobject]@{ Reason = $skipReason; Id = $id; Title = $title }); continue }
        foreach ($ex in $openItems) {
            $itemTitle = if ($ex.Title) { $ex.Title } else { $key }
            if ($Rolled.ContainsKey($key)) {
                & $add 'Close' $key $id $itemTitle $null $ex 'RolledUp' "counted in check $($Rolled[$key])" 90 $false (Get-CommentText -Kind 'Close' -Reason 'RolledUp' -RunDate $RunDate -Detail $Rolled[$key])
            }
            elseif ($non) {
                $detail = if ($non.Status -eq 'Accepted' -and $non.AcceptedExpires) { $non.AcceptedExpires } else { '' }
                $why = switch ($non.Status) { 'Pass' { 'passes now' } 'Info' { 'informational now' } 'Accepted' { 'accepted risk' } default { $non.Status } }
                & $add 'Close' $key $id $itemTitle $null $ex $non.Status $why 90 $false (Get-CommentText -Kind 'Close' -Reason $non.Status -RunDate $RunDate -Detail $detail)
            }
            else { & $add 'Close' $key $id $itemTitle $null $ex 'Gone' 'no longer reported' 90 $false (Get-CommentText -Kind 'Close' -Reason 'Gone' -RunDate $RunDate) }
        }
    }
    $order = @{ Create = 0; Reopen = 1; Update = 2; Close = 3; Unchanged = 4 }
    $sorted = @($items | Sort-Object @{ Expression = { $order[$_.Action] } }, Rank, @{ Expression = { Get-IdSortKey $_.Id } }, Tie)
    return [pscustomobject]@{ Item = $sorted; Skipped = $skipped.ToArray(); Settled = $settled }
}

function Get-ConsoleTitle {
    param([string]$Text, [int]$Max = 100)
    $t = Get-SafeText $Text
    if ($t.Length -gt $Max) { $t = (Get-TextStart $t ($Max - 3)).TrimEnd() + '...' }
    return ($t -replace '\s+', ' ')
}

function Get-ActionCount {
    param($Plan, [string]$Action)
    return @($Plan.Item | Where-Object { $_.Action -eq $Action }).Count
}

function Write-PublishPlan {
    param($Plan, [bool]$Offline)
    $listAll = ($VerbosePreference -ne 'SilentlyContinue')
    $c = [ordered]@{}
    foreach ($a in 'Create', 'Update', 'Close', 'Reopen', 'Unchanged') { $c[$a] = Get-ActionCount $Plan $a }
    Write-PublishLine ''
    Write-PublishLine "Plan: $($c.Create) create, $($c.Update) update, $($c.Close) close, $($c.Reopen) reopen, $($c.Unchanged) unchanged ($(Get-CountText $Plan.Item.Count 'item'))."
    $notes = New-Object System.Collections.Generic.List[string]
    foreach ($r in @(@('NotVerified', 'not verified (left open)'), @('Partial', 'missing from a partial run (left open)'), @('Removed', 'removed by a person (not reopened)'), @('OutOfScope', 'outside the scope (not created or reopened)'))) {
        $n = @($Plan.Skipped | Where-Object { $_.Reason -eq $r[0] }).Count
        if ($n -gt 0) { $notes.Add("$n $($r[1])") }
    }
    if ($Plan.Settled -gt 0) { $notes.Add("$($Plan.Settled) already closed") }
    if ($notes.Count -gt 0) { Write-PublishLine "Not changed: $($notes -join '; ')." }
    $labels = @{ Create = 'CREATE'; Update = 'UPDATE'; Close = 'CLOSE'; Reopen = 'REOPEN'; Unchanged = 'SAME' }
    foreach ($p in $Plan.Item) {
        if ($p.Action -eq 'Unchanged' -and -not $listAll) { continue }
        $ref = if ($p.Existing) { " [$($p.Existing.Ref)]" } else { '' }
        $why = if ($p.Detail) { " ($($p.Detail))" } else { '' }
        Write-PublishLine ('  {0,-7} {1,-6} {2}{3}{4}' -f $labels[$p.Action], $p.Id, (Get-ConsoleTitle $p.Title), $ref, $why)
    }
    foreach ($s in $Plan.Skipped) {
        if ($s.Reason -eq 'OutOfScope' -and -not $listAll) { continue }
        $label = switch ($s.Reason) { 'NotVerified' { 'KEEP (not verified)' } 'Partial' { 'KEEP (partial run)' } 'Removed' { 'KEEP (removed by a person)' } default { 'SKIP (out of scope)' } }
        Write-PublishLine ('  {0,-7} {1,-6} {2}' -f '', $s.Id, "$(Get-ConsoleTitle $s.Title) - $label")
    }
    if ($Offline) { Write-PublishLine 'This is an offline plan: without credentials nothing was read from the tracker, so it assumes that none of these items exist yet.' }
}

# ------------------------------------------------------------------ the run
# -ResultPath is only ever written over nothing or over an earlier result of this script: never over findings.json, run-summary.json or any other file that is not one.
function Assert-ResultPath {
    param([string]$Full)
    if (Test-Path -LiteralPath $Full -PathType Container) {
        throw (ConvertTo-PublishError '-ResultPath is a folder.' 'Give a file name, for example publish-result.json.')
    }
    if (-not (Test-Path -LiteralPath $Full -PathType Leaf)) { return }
    $ours = $false
    try {
        if ((Get-Item -LiteralPath $Full).Length -lt 4MB) {
            $j = [System.IO.File]::ReadAllText($Full) | ConvertFrom-Json -ErrorAction Stop
            $ours = ((Test-JsonObject $j) -and $null -ne $j.PSObject.Properties['Generator'] -and [string]$j.Generator -ceq $script:ResultGenerator -and $null -ne $j.PSObject.Properties['Planned'])
        }
    }
    catch { $ours = $false }
    if (-not $ours) {
        throw (ConvertTo-PublishError "-ResultPath names a file that exists and is not a result of this script, so it was not overwritten: $(Protect-PublishText $Full 200)" 'Give a new file name (the earlier result of this script can be overwritten), or move the file away yourself.')
    }
}

function Get-ItemRecord {
    param($Plan)
    return @($Plan.Item | ForEach-Object {
            [ordered]@{ Action = $_.Action; Id = $_.Id; Title = (Hide-SecretText (Get-ConsoleTitle $_.Title 200)); Key = $_.Key; Item = $_.NewRef; Url = $_.Url; Result = $_.Result; Error = (Hide-SecretText $_.Error); Detail = $_.Detail }
        })
}

function Invoke-Publish {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param()
    $o = $script:Opt
    $apply = [bool]$o.Apply
    try {
        # ---- what was asked, and what is in the run folder
        $cfg = Get-TargetConfig $o
        $report = ''
        if ($o.ReportUrl) {
            $report = Get-HttpsUrl $o.ReportUrl
            if (-not $report) { throw (ConvertTo-PublishError '-ReportUrl is not an https address.' 'Use the address where the report is published, for example https://reports.contoso.com/ppcs/latest.') }
        }
        if ($o.ResultPath) {
            $resultFull = [System.IO.Path]::GetFullPath($o.ResultPath)
            $dir = Split-Path -Parent $resultFull
            if (-not (Test-Path -LiteralPath $dir -PathType Container)) { throw (ConvertTo-PublishError "The folder for -ResultPath does not exist: $(Protect-PublishText $dir 200)" 'Create it first, or give a path in a folder that exists.') }
            Assert-ResultPath $resultFull
        }
        $folder = Resolve-RunFolder $o.RunFolder
        $summary = Read-RunSummary $folder
        $tenant = Get-TenantKey -Summary $summary -Override $o.TenantKey
        $finding = Read-FindingFile $folder
        $runDate = Get-RunDate -Summary $summary -Folder $folder
        $completeness = Get-RunCompleteness $summary
        $redacted = ($null -ne $summary -and (Get-RowText $summary 'Redacted') -eq 'True')
        $act = Get-ActionEntry -Finding $finding -TenantKey $tenant.Key -MinimumSeverity $o.MinimumSeverity -IncludeWarning $o.IncludeWarning
        $fallback = Read-HandoffFallback $folder
        foreach ($e in $act.Entry) {
            $sole = (@($finding | Where-Object { $_.Id -eq $e.Id -and ($_.Status -eq 'Fail' -or $_.Status -eq 'Warning') }).Count -eq 1)
            Initialize-EntryContent -Entry $e -FallbackMap $fallback -ReportUrl $report -SoleId $sole
        }
        $nonOpen = Get-NonOpenMap -Finding $finding -TenantKey $tenant.Key
        $unavailableId = Get-UnavailableIdSet -Finding $finding
        if ($tenant.Pseudonym) {
            # Every redacted run has the same tenant pseudonym. Two tenants in one project would share keys, and a finding that one run lacks would close the other's item.
            if ($apply) {
                throw (ConvertTo-PublishError 'The run folder was made with -Redact, so its tenant ID is a pseudonym that every redacted run shares: two tenants published to one project would get the same keys, and one run would close or change the items of the other.' 'Pass -TenantKey with a short name for this tenant (for example -TenantKey contoso) and use the same name for every later run. A dry run works without it.')
            }
            $script:Notes.Add('The run folder was made with -Redact, so its tenant ID is a pseudonym that every redacted run shares: two tenants published to one project would get the same keys. -Apply needs -TenantKey to keep them apart.')
        }
        $unusedRole = @($cfg.Assign.Keys | Where-Object { $r = $_; @($act.Entry | Where-Object { $_.OwnerRole -eq $r }).Count -eq 0 })
        if ($unusedRole.Count -gt 0) { $script:Notes.Add("The -Assign file names $(Get-CountText $unusedRole.Count 'role') that no open finding has (names are matched exactly).") }
        $ignoredPart = if ($cfg.Kind -eq 'AzureDevOps') { 'Component' } else { 'AreaPath' }
        foreach ($roleName in @($cfg.Assign.Keys | Sort-Object)) {
            if ($cfg.Assign[$roleName].$ignoredPart) {
                $script:Notes.Add("The -Assign entry for '$(Protect-PublishText $roleName 60)' sets $ignoredPart, which only $(if ($ignoredPart -eq 'Component') { 'Jira' } else { 'Azure DevOps' }) uses, so it is ignored here.")
            }
        }

        # ---- the credential, and what the tracker already holds
        $cred = Get-TrackerCredential $cfg.Kind
        $connected = $false
        if ($null -ne $cred) {
            Connect-Tracker -Kind $cfg.Kind -BaseUri $cfg.BaseUri -Auth $cred -TimeoutSec $o.TimeoutSec
            $connected = $true
        }
        elseif ($apply) {
            throw (ConvertTo-PublishError (Get-MissingCredentialText $cfg.Kind) 'Set the variable in this session (a secret is never a parameter), then run again.')
        }
        $mode = if (-not $apply) { 'DRY RUN - nothing is written (add -Apply to publish)' } elseif ($WhatIfPreference) { 'APPLY with -WhatIf - nothing is written' } else { 'APPLY' }
        $where = if ($cfg.Kind -eq 'AzureDevOps') { "project $($cfg.Project), type $($cfg.WorkItemType)" } else { "project $($cfg.ProjectKey), issue type $($cfg.IssueType)" }
        $scope = if ($o.IncludeWarning) { 'Fail and Warning' } else { 'Fail' }
        Write-PublishLine "GOVerview work item publisher: $mode"
        Write-PublishLine "Run:     $([System.IO.Path]::GetFileName($folder)) (review of $(if ($runDate) { $runDate } else { 'an unknown date' }), tenant key $($tenant.Key)$(if ($redacted) { ', redacted' }))"
        Write-PublishLine "Target:  $($cfg.Label), host $($cfg.BaseUri.Host), $where"
        Write-PublishLine "Scope:   $scope findings of severity $($o.MinimumSeverity) or above (-MinimumSeverity, -IncludeWarning)"
        if ($script:AllowLoopbackHttp) { Write-PublishLine 'Test seam: http is allowed for loopback addresses only (a test set it; a real run never has it).' }
        $existing = @()
        if ($connected) {
            Write-PublishLine "Reading: the existing items, with the credential from $($cred.Source) (read calls are made in a dry run too)"
            if ($cfg.Kind -eq 'AzureDevOps') { [void](Get-AdoStateMap -Cfg $cfg -Type $cfg.WorkItemType) }
            $existing = Get-ExistingItem -Cfg $cfg -TenantKey $tenant.Key
            Write-PublishLine "Found:   $(Get-CountText $existing.Count 'tagged item') for this tenant ($($script:Conn.Read) read calls)"
        }
        else { Write-PublishLine 'Reading: no credential was found, so the tracker is not read (see the offline plan below)' }

        # ---- the plan
        $plan = Get-PublishPlan -Entry $act.Entry -Rolled $act.Rolled -NonOpen $nonOpen -UnavailableId $unavailableId -Existing $existing -Completeness $completeness -MinimumSeverity $o.MinimumSeverity -IncludeWarning $o.IncludeWarning -RunDate $runDate
        if ($connected -and $cfg.Kind -eq 'AzureDevOps') {
            # A state that does not exist for the type is found now, in a dry run too, not on the first item.
            if (@($plan.Item | Where-Object { $_.Action -eq 'Close' }).Count -gt 0) { foreach ($t in @($plan.Item | Where-Object { $_.Action -eq 'Close' } | ForEach-Object { $_.Existing.Type } | Select-Object -Unique)) { [void](Get-AdoTargetState -Cfg $cfg -Type $t -Role 'Closed') } }
            if (@($plan.Item | Where-Object { $_.Action -eq 'Reopen' }).Count -gt 0) { foreach ($t in @($plan.Item | Where-Object { $_.Action -eq 'Reopen' } | ForEach-Object { $_.Existing.Type } | Select-Object -Unique)) { [void](Get-AdoTargetState -Cfg $cfg -Type $t -Role 'Open') } }
        }
        Write-PublishPlan -Plan $plan -Offline (-not $connected)
        if (-not $completeness.Complete -and @($plan.Skipped | Where-Object { $_.Reason -eq 'Partial' }).Count -gt 0) {
            $script:Notes.Add("Items whose finding is missing were left open because $($completeness.Reason).")
        }
        if ($script:CutCount -gt 0) {
            $cut = if ($script:CutCount -eq 1) { '1 text field was' } else { "$($script:CutCount) text fields were" }
            $script:Notes.Add("$cut shortened to fit the limits of a field (the full text stays in findings.json).")
        }
        foreach ($n in $script:Notes) { Write-PublishLine "Note:    $n" }

        $changes = @($plan.Item | Where-Object { $_.Action -ne 'Unchanged' })
        $over = ($changes.Count -gt $o.MaxChanges)
        if ($over -and $apply) {
            throw (ConvertTo-PublishError "The plan has $($changes.Count) changes, more than -MaxChanges $($o.MaxChanges). Nothing was written." "Read the plan above. If it is what you want, run again with -MaxChanges $($changes.Count) (or more).")
        }
        if ($over) { Write-PublishLine "This plan has $($changes.Count) changes, more than -MaxChanges $($o.MaxChanges), so -Apply would stop before it wrote anything. Raise -MaxChanges to publish it." }

        $created = 0; $updated = 0; $closed = 0; $reopened = 0; $failed = 0; $whatIfCount = 0
        if (-not $apply) {
            Write-PublishLine ''
            Write-PublishLine "Dry run: nothing was written. Run again with -Apply to publish these $(Get-CountText $changes.Count 'change')."
        }
        else {
            # ---- apply, in the order of the plan: create, reopen, update, close
            $stopped = $false
            $consecutive = 0
            $hints = New-Object 'System.Collections.Generic.List[string]'
            $lastCreated = ''
            $i = 0
            $verbs = @{ Create = 'created'; Update = 'updated'; Close = 'closed'; Reopen = 'reopened' }
            foreach ($p in $changes) {
                $i++
                Write-Progress -Activity 'Publishing work items' -Status "$i of $($changes.Count)" -PercentComplete ([int](100 * ($i - 1) / [Math]::Max(1, $changes.Count)))
                if ($stopped) { $p.Result = 'NotAttempted'; continue }
                if (-not $PSCmdlet.ShouldProcess("$($cfg.Label), check $($p.Id)", "$($p.Action) '$(Get-ConsoleTitle $p.Title 60)'")) { $p.Result = 'WhatIf'; $whatIfCount++; continue }
                try {
                    switch ($p.Action) {
                        'Create' { $r = Invoke-ItemCreate -Cfg $cfg -Entry $p.Entry; $p.NewRef = $r.Ref; $p.Url = $r.Url; $created++; if ($cfg.Kind -ne 'AzureDevOps') { $lastCreated = $r.Ref } }
                        'Update' { Invoke-ItemUpdate -Cfg $cfg -Entry $p.Entry -Existing $p.Existing -Comment $p.Comment; $updated++ }
                        'Close' { Invoke-ItemClose -Cfg $cfg -Existing $p.Existing -Comment $p.Comment; $closed++ }
                        'Reopen' { Invoke-ItemReopen -Cfg $cfg -Existing $p.Existing -Entry $p.Entry -Content $p.Content -Comment $p.Comment; $reopened++ }
                    }
                    $p.Result = 'Done'
                    $consecutive = 0
                    Write-PublishLine ('  {0,-8} {1,-6} {2}' -f $verbs[$p.Action], $p.Id, $p.NewRef)
                }
                catch {
                    $failed++
                    $consecutive++
                    $p.Result = 'Failed'
                    $known = ($_.FullyQualifiedErrorId -like 'PPCSPublishError*')
                    $p.Error = if ($known) { Protect-PublishText $_.Exception.Message 300 } else { "Unexpected $($_.Exception.GetType().Name): $(Protect-PublishText $_.Exception.Message 200)" }
                    Write-PublishLine ('  {0,-8} {1,-6} {2}' -f 'FAILED', $p.Id, $p.Error)
                    if ($known -and $_.ErrorDetails -and $_.ErrorDetails.RecommendedAction) {
                        $hint = Protect-PublishText $_.ErrorDetails.RecommendedAction 300
                        if (-not $hints.Contains($hint)) { $hints.Add($hint) }
                    }
                    $status = 0
                    if ($_.Exception.Data.Contains('Status')) { $status = [int]$_.Exception.Data['Status'] }
                    if ($status -eq 401 -or $status -eq 403) {
                        $stopped = $true
                        $script:Notes.Add('The service refused the credential, so the run stopped: nothing else was attempted.')
                    }
                    elseif ($consecutive -ge 5) {
                        $stopped = $true
                        $script:Notes.Add('Five changes in a row failed, so the run stopped: nothing else was attempted.')
                    }
                }
            }
            Write-Progress -Activity 'Publishing work items' -Completed
            # Jira search is slow to show a new issue; a run that follows at once would create it again, so the last new issue is waited for.
            if ($lastCreated -and -not $stopped) {
                Write-PublishLine "Waiting: Jira search can be slow to show new issues, so it is asked for $lastCreated (at most $($script:SearchWaitSeconds) seconds)."
                try {
                    if (-not (Wait-JiraSearch -Cfg $cfg -IssueKey $lastCreated)) { $script:Notes.Add("Jira search did not show the new issues within $($script:SearchWaitSeconds) seconds. Wait a few minutes before the next run, or it can create them again.") }
                }
                catch { $script:Notes.Add("Jira search could not be checked after the new issues were created ($(Protect-PublishText $_.Exception.Message 160)). Wait a few minutes before the next run, or it can create them again.") }
            }
            $unchanged = Get-ActionCount $plan 'Unchanged'
            $notDone = @($changes | Where-Object { $_.Result -eq 'NotAttempted' }).Count
            Write-PublishLine ''
            Write-PublishLine "Done: created $created, updated $updated, closed $closed, reopened $reopened, unchanged $unchanged, failed $failed$(if ($notDone -gt 0) { ", not attempted $notDone" })$(if ($whatIfCount -gt 0) { ", skipped by -WhatIf or -Confirm $whatIfCount" }) ($($script:Conn.Read) read and $($script:Conn.Write) write calls)."
            foreach ($n in $script:Notes) { if ($n -like 'The service refused*' -or $n -like 'Five changes*' -or $n -like 'The comment*' -or $n -like 'Jira search*') { Write-PublishLine "Note:    $n" } }
            foreach ($h in $hints) { Write-PublishLine "Try:     $h" }
        }
        $result = [pscustomobject]@{
            Generator = $script:ResultGenerator; SchemaVersion = 1; DryRun = (-not $apply); Target = $cfg.Label; HostName = $cfg.BaseUri.Host; Project = $cfg.Project; TenantKey = $tenant.Key; RunFolder = $folder; RunDate = $runDate
            Planned = [pscustomobject]@{
                Create = (Get-ActionCount $plan 'Create'); Update = (Get-ActionCount $plan 'Update'); Close = (Get-ActionCount $plan 'Close'); Reopen = (Get-ActionCount $plan 'Reopen')
                Unchanged = (Get-ActionCount $plan 'Unchanged'); Skipped = $plan.Skipped.Count; AlreadyClosed = $plan.Settled
            }
            Created = $created; Updated = $updated; Closed = $closed; Reopened = $reopened; Failed = $failed; WhatIf = $whatIfCount
            ReadCalls = $(if ($connected) { $script:Conn.Read } else { 0 }); WriteCalls = $(if ($connected) { $script:Conn.Write } else { 0 })
            Note = $script:Notes.ToArray(); Item = (Get-ItemRecord $plan)
        }
        if ($o.ResultPath) {
            # A write like any other: -WhatIf and -Confirm apply to it.
            if ($PSCmdlet.ShouldProcess($o.ResultPath, 'Write the result file')) {
                [System.IO.File]::WriteAllText([System.IO.Path]::GetFullPath($o.ResultPath), (Hide-SecretText (ConvertTo-Json -InputObject $result -Depth 8)), (New-Object System.Text.UTF8Encoding($false)))
                Write-PublishLine "Result:  written to $($o.ResultPath)"
            }
            else { Write-PublishLine "Result:  not written to $($o.ResultPath) (-WhatIf or -Confirm)" }
        }
        return $result
    }
    finally { Disconnect-Tracker }
}

function Write-PublishFailure {
    param($ErrorRecord)
    $known = ($ErrorRecord.FullyQualifiedErrorId -like 'PPCSPublishError*')
    $msg = Protect-PublishText $ErrorRecord.Exception.Message 600
    $try = ''
    if ($known -and $ErrorRecord.ErrorDetails -and $ErrorRecord.ErrorDetails.RecommendedAction) { $try = Protect-PublishText $ErrorRecord.ErrorDetails.RecommendedAction 600 }
    if (-not $known) {
        $msg = "Unexpected $($ErrorRecord.Exception.GetType().Name): $msg"
        $try = 'Run again with -Verbose. If it repeats, report it with that output (it never holds a secret).'
    }
    $text = "ERROR: $msg"
    if ($try) { $text += "`nTry:   $try" }
    Write-Error -Message $text -ErrorAction Continue
}

# Dot-sourcing the script (with PPCS_DOTSOURCE set) only defines the functions, as the review script does, so that a test can call them.
if (-not $env:PPCS_DOTSOURCE) {
    $script:ExitCode = 0
    try {
        $outcome = Invoke-Publish
        if ($outcome.Failed -gt 0) { $script:ExitCode = 1 }
        if ($script:Opt.PassThru) { $outcome }
    }
    catch {
        Write-PublishFailure $_
        $script:ExitCode = 1
    }
    $script:Secret = @()
    exit $script:ExitCode
}
