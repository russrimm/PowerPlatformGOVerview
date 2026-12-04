# ------------------------------------------------------------------------------------------------
# NOT AN OFFICIAL MICROSOFT PRODUCT. This script is a personal creation of Russ Rimmerman, Cloud
# Solution Architect, to help customers evaluate the current state of their overall Power Platform
# governance. It is not supported by Microsoft.
#
# DISCLAIMER
# This Sample Code is provided for the purpose of illustration only and is not intended to be used
# in a production environment. THIS SAMPLE CODE AND ANY RELATED INFORMATION ARE PROVIDED "AS IS"
# WITHOUT WARRANTY OF ANY KIND, EITHER EXPRESSED OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
# IMPLIED WARRANTIES OF MERCHANTABILITY AND/OR FITNESS FOR A PARTICULAR PURPOSE. We grant You a
# nonexclusive, royalty-free right to use and modify the Sample Code and to reproduce and
# distribute the object code form of the Sample Code, provided that You agree: (i) to not use Our
# name, logo, or trademarks to market Your software product in which the Sample Code is embedded;
# (ii) to include a valid copyright notice on Your software product in which the Sample Code is
# embedded; and (iii) to indemnify, hold harmless, and defend Us and Our suppliers from and against
# any claims or lawsuits, including attorneys' fees, that arise or result from the use or
# distribution of the Sample Code.
# ------------------------------------------------------------------------------------------------

# SUPPLEMENTAL PROJECT NOTICES (the disclaimer and licensing terms above are unchanged)
# This is a personal project, not an official Microsoft product. It is not supported or endorsed by Microsoft.
#
# The script, reports, and related information are provided 'as is', without warranty of any kind,
# express or implied, including warranties of merchantability or fitness for a particular purpose.
# Findings are point-in-time informational guidance, not a guarantee of security or compliance.
# Validate findings against current Microsoft documentation before acting on them.
#
# Microsoft and the names of Microsoft products and services referenced here are trademarks or
# registered trademarks of Microsoft Corporation. Other trademarks are the property of their
# respective owners. Use of these names does not imply endorsement or grant rights to use trademarks or logos.

<#
.SYNOPSIS
    Automated Power Platform and Copilot Studio security / best-practice review.

.DESCRIPTION
    Runs read-only checks against a tenant and writes an HTML, CSV and JSON report with
    Pass / Fail / Warning / Info results mapped to the review checklist (PPCS-Checklist.csv).
    Checks that cannot be automated are listed as "Manual" so nothing is silently skipped.

    Includes a usage lens: highest-used and not-used apps, flows, agents and sites, using Advisor usage
    recommendations, Copilot credit consumption (entitlement insight), flow runs and app sharing counts.

    The HTML report follows the assessment framework: executive summary with maturity band, the "start here"
    checks, a 30/60/90-day roadmap, a scorecard by area, the usage lens, an agent risk register, an
    environment profile, every finding with evidence, the checklist items that still need a manual review and
    a data-quality appendix that explains what could not be read and why. Use -BaselinePath to add a
    "since the last run" comparison.

    Every run also writes an executive overview (executive-overview.html): a short page with the overall risk level and how many of
    the recommended fixes are urgent (Critical) or high risk (High). At the end of each run the script then looks for earlier
    runs of the same tenant next to the output folder (see -HistoryPath) and, when it finds one or more, combines their statistics
    with this run's and writes a tenant configuration drift report (drift-report.html): score and risk trends, controls that got
    worse, tenant setting, data policy, admin role, environment and agent changes, and KPI and area trends.

    Primary data source : Power Platform API (https://api.powerplatform.com)
        - Inventory (Resource Query)            apps, flows, agents, sites, environments, connectors
        - Environment Management                environments, settings, environment groups, backups
        - Governance                            rule-based policies, rule sets, cross-tenant connection reports
        - Analytics / Advisor recommendations   security recommendations (actions page)
        - Licensing                             tenant capacity, storage warnings, billing policies
    Fallback sources (only where no api.powerplatform.com endpoint exists)
        - api.bap.microsoft.com                 tenant settings, data policies (DLP), tenant isolation,
                                                  Managed Environment settings (sharing limits, solution checker)
        - Microsoft Graph                       admin roles, PIM, Conditional Access, owner lookup, Microsoft 365 Copilot admin
                                                  settings (cloud policies, Teams limited mode, enhanced personalization),
                                                  Copilot Credits spending policies and credit balance (the Cowork access
                                                  control), the agent catalog and Copilot licenses
        - PowerShell modules (opt-in)           -UseAdminModules: MSCommerce self-service purchase policy and the Copilot
                                                  policies of Teams meetings and calls (read with Get- cmdlets only)
        - Dataverse Web API (per environment)   System Administrator count (direct and through teams), auditing and
                                                  audit retention, transcripts and their deletion jobs, solutions and
                                                  publishers, teams and team membership counts, business units, column
                                                  security profiles, environment security settings (IP firewall, cookie
                                                  binding, guest access, content security policy, session timeouts),
                                                  agent access control and sign-in settings, agent topic/knowledge/
                                                  trigger scan, flow definition scan, production roles, guests,
                                                  application users, agent author roles, service endpoints and webhooks,
                                                  environment variable definitions and Bot Transcript Viewer role holders

    The script never changes anything in the tenant.

.PARAMETER AuthMethod
    DeviceCode (default, no modules needed), Az (uses Az.Accounts), or Token (supply -AccessToken for the
    Power Platform API only; Graph/BAP/Dataverse checks are then skipped).
    The inventory API supports delegated user sign-in only (service principals get 403).

.PARAMETER AccessToken
    Bearer token for https://api.powerplatform.com (AuthMethod Token). If omitted, the PPCS_ACCESS_TOKEN
    environment variable is used, which keeps the token out of the command line and shell history.

.PARAMETER BaselinePath
    A previous run folder (or its findings.json). Adds a "Since the last run" section that lists new,
    resolved, improved and regressed findings and the change in the governance KPIs.

.PARAMETER HistoryPath
    The folder that holds earlier review runs. At the end of every run the script looks in it for earlier runs of the same
    tenant. The default is the folder that contains the output folder, so PPCS-Review-<timestamp> folders that sit side by
    side are found automatically. When the script finds one or more, it combines their statistics with this run's and writes
    drift-report.html (the tenant configuration drift report), drift-history.csv and drift-changes.csv. Runs made with
    -Redact, runs of another tenant and folders without a findings.json are not used. Earlier runs are only read.

.PARAMETER MaxHistoryRuns
    The most recent earlier runs to include in the drift report. Default 24.

.PARAMETER SkipDrift
    Do not look for earlier runs and do not write the drift report. The executive overview is still written.

.PARAMETER ExceptionsPath
    A CSV or JSON file of accepted risks (framework item 1.5). Columns: Id (required, the check ID such as 9.1), Title
    (optional, the finding title; blank matches every finding with that Id, * and ? are wildcards), Reason (required),
    Owner, ApprovedBy, Approved, Reviewed, Expires (dates as yyyy-MM-dd). A finding that is a Fail or Warning and matches
    an unexpired row becomes Accepted: it is left out of the score, Fix these first and the roadmap, and stays visible in
    the Accepted risks section and in accepted-risks.csv. An expired row no longer applies, so its finding is open again.
    A row with no owner, no expiry date or no review for more than 90 days makes finding 1.5 a Warning. See
    docs\exceptions-template.csv.

.PARAMETER CustomerName
    Shown on the report cover and written to run-summary.json.

.PARAMETER PreparedBy
    Shown on the report cover. Defaults to the signed-in user.

.PARAMETER Redact
    Share-safe mode. Replaces names, accounts, GUIDs and URLs from the tenant with consistent pseudonyms (Environment 001,
    Agent 001, App 001, Flow 001, Site 001, Policy 001, User 001, user001@redacted.example and similar) in every file the run
    writes: report.html, all CSV, findings.json, run-summary.json, api-log.csv, usage-*.csv and evidence\*.csv. The same real
    value always gets the same pseudonym, and counts, scores, rankings and charts do not change, because the checks run on the
    real values and only the output is redacted. After writing, the script scans the output folder for any value it registered
    and warns (and records a limitation) if one survived. Names that are common words (for example Production or Test) are not
    replaced. Redaction is best effort: review the files before you share them. Do not use a redacted run as the -BaselinePath
    for an unredacted run (finding titles are matched by ID and title). A redacted run can use an unredacted baseline.

.PARAMETER RedactionMapPath
    With -Redact, writes a CSV (Pseudonym, Original, Kind) that maps each pseudonym back to the real value so you can
    un-redact later. The file contains the real names: keep it private. The script refuses a path inside the output folder,
    which is meant to be shared. No map is written unless you supply this parameter.

.PARAMETER StaleDays
    Age in days after which an app, flow, published agent or widely shared app counts as dormant when it has
    not been modified. Default 365.

.PARAMETER DeveloperEnvironmentDeadline
    Date by which unmanaged developer environments must be managed or removed. Default 15 Dec 2026 (confirm the
    current date on Microsoft Learn, Managed environments overview).

.PARAMETER TenantId
    Tenant domain or ID to sign in to. Defaults to the home tenant of the signed-in user.

.PARAMETER ClientId
    Optional. Public client used for device code sign-in; -AuthMethod Az and Token do not use it. Default is the
    Microsoft Azure PowerShell client. If the Graph checks return 403 (the Microsoft 365 Copilot checks need
    permissions that client may not have), supply your own public-client app registration or use -AuthMethod Az.
    The app needs "Allow public client flows" turned on and delegated permissions, with admin consent, on every
    resource you want read: the sign-in asks for the Power Platform API first, then for Microsoft Graph, the BAP API
    and each Dataverse environment, always as <resource>/.default. See "Using your own app registration" in the README.

.PARAMETER OutputPath
    Folder for the report and exports. Default .\PPCS-Review-<timestamp>.

.PARAMETER ChecklistPath
    The framework checklist CSV (Id, Topic, Feature, Check, Verify, Target, Priority). Default PPCS-Checklist.csv
    next to the script. When present, items that are not automated are listed as Manual and coverage is calculated.
    If the file is not found, the copy built into the script is used (it is generated from the framework document by
    tools\Export-Checklist.ps1). A CSV next to the script wins, so it can be customized.
    Findings that do not set their own severity take the checklist priority.

.PARAMETER PowerPlatformApiHost
    Power Platform API host. Default api.powerplatform.com.

.PARAMETER BapApiHost
    Business Application Platform API host. Default api.bap.microsoft.com.

.PARAMETER GraphHost
    Microsoft Graph host. Default graph.microsoft.com.

.PARAMETER BapResource
    Token audience for the BAP API. Default https://service.powerapps.com.

.PARAMETER SkipLegacyApis
    Skip everything read from api.bap.microsoft.com: tenant settings, tenant isolation, data policies and
    Managed Environment settings.

.PARAMETER SkipEntra
    Skip the Microsoft Graph checks: admin roles, PIM, Conditional Access, owner lookup and the Microsoft 365 Copilot checks.

.PARAMETER SkipM365Copilot
    Skip the Microsoft 365 Copilot and Cowork checks (Copilot admin settings, Copilot Credits spending policies, the
    agent catalog and Copilot licenses). They read Microsoft Graph beta and v1.0 endpoints that need Copilot-specific
    delegated permissions, so on a sign-in without that consent they are reported as Not verified. Use this switch to
    skip them instead.

.PARAMETER UseAdminModules
    Opt in to checks that only a PowerShell module can read: the self-service purchase policy (MSCommerce module) and the
    Copilot policies of Teams meetings and calls (MicrosoftTeams module). Each module must already be installed. The
    script signs in to each one explicitly, which prompts you, and reports a check that cannot run as Not verified.
    Read-only: it only calls Get- cmdlets.

.PARAMETER SkipDataverse
    Skip every per-environment Dataverse check.

.PARAMETER SkipDeepScan
    Skip the agent topic, knowledge and trigger scan and the flow definition scan. The agent access settings
    check still runs.

.PARAMETER SkipHandoff
    Skip the hand-off files: owner-outreach.csv, workitems-azure-devops.csv and workitems-jira.csv. The suggested owner and
    effort columns in findings.csv, findings.json and findings-register.csv, and in the report, are still written.

.PARAMETER SkipUsage
    Skip the usage and adoption analysis.

.PARAMETER SkipCreditReport
    Do not request the Copilot Credit usage report. The usage analysis reads credit consumption by agent from the
    entitlement insight call and, when the service refuses that call (HTTP 401, 403 or 404), falls back to the
    documented Copilot Credit usage report API (public preview). Requesting a report is a POST that the service
    answers asynchronously (often after about five minutes); it reads consumption and changes nothing in the tenant,
    but report requests count toward service protection limits. Use this switch to skip the fallback; findings 18.6
    and 18.7 are then Not verified when the entitlement insight call is refused.

.PARAMETER MaxAgentComponentsPerEnvironment
    Agent components (topics, knowledge, triggers) read per environment. Default 2000.

.PARAMETER MaxFlowDefinitionsPerEnvironment
    Cloud flow definitions read per environment. Default 300.

.PARAMETER MaxTeamsPerEnvironment
    Dataverse owner and Microsoft Entra group teams listed per environment for the team counts. Teams that hold an
    administrator, maker or transcript role are always read in full, and access teams are only counted. Default 500.

.PARAMETER MaxEntitlementEnvironments
    Environments whose Copilot credit entitlements are read. Default 100.

.PARAMETER UsageLookbackDays
    Look-back in days for credit consumption and flow runs. Default 30.

.PARAMETER FlowRunSampleLimit
    Cloud flows sampled for run history. Default 100. Use 0 to skip run history.

.PARAMETER MaxAppSharingEnvironments
    Environments (those with the most apps) whose app sharing counts are read. Default 25.

.PARAMETER TopN
    Rows in each top-N list. Default 15.

.PARAMETER MaxDataverseEnvironments
    Environments scanned in Dataverse, default then production then sandbox first. Default 10. A capped scan is
    labeled Sample.

.PARAMETER MaxEnvironmentSettingsCalls
    Environments whose management settings and Managed Environment settings are read. Default 200.

.PARAMETER DefaultEnvironmentAssetWarnThreshold
    Number of apps, flows, agents and sites in the default environment above which it is flagged. Default 25.

.PARAMETER EvidenceRowLimit
    Evidence rows written per finding CSV. Default 500. The report shows the first 50.

.PARAMETER OpenReport
    Open the report when the run finishes.

.EXAMPLE
    .\Invoke-PPCSReview.ps1 -OpenReport

.EXAMPLE
    .\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -SkipDataverse -SkipEntra

.EXAMPLE
    .\Invoke-PPCSReview.ps1 -Redact -RedactionMapPath D:\private\contoso-redaction-map.csv

.EXAMPLE
    .\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -ClientId 00000000-0000-0000-0000-000000000000

.EXAMPLE
    .\Invoke-PPCSReview.ps1 -UseAdminModules

.NOTES
    Output (in -OutputPath, default .\PPCS-Review-<timestamp>):
        report.html, findings.csv, findings.json, findings-register.csv (framework template, owner/date blank),
        agent-risk-register.csv, environment-profile.csv, run-summary.json, checklist-coverage.csv, api-log.csv,
        usage-*.csv, evidence\*.csv, accepted-risks.csv (only with -ExceptionsPath)
        Hand-off (off with -SkipHandoff): owner-outreach.csv (one row per asset owner with the assets to fix and the recommended
        action), workitems-azure-devops.csv and workitems-jira.csv (open Fail and Warning findings for CSV import into a tracker)

    The output folder contains tenant data (users, environments, agent names). Store and share it accordingly.
    Use -Redact to produce a copy that is safer to share (see -Redact for what is replaced and what is not).
    CSV cells that start with = + - @ are prefixed with an apostrophe so a maker-chosen name cannot run as a
    spreadsheet formula.

    Run it with PowerShell 7 or later (Windows PowerShell 5.1 can fail on large inventory responses).

    Access needed (read only): a user who can see the tenant in the Power Platform admin center
    (Power Platform Administrator or equivalent). Graph checks need directory read rights
    (role assignments, Conditional Access); Dataverse checks need a role in each target environment.
    The Microsoft 365 Copilot checks need Copilot-specific delegated Graph permissions (CopilotPolicySettings.Read,
    CopilotSettings-LimitedMode.Read, PeopleSettings.Read.All, CopilotCostManagement-Policy.Read.All,
    CopilotCostManagement-Assignment.Read.All, CopilotCostManagement.Read.All, CopilotPackages.Read.All and
    LicenseAssignment.Read.All) and an admin role such as AI Administrator or Global Reader; the agent catalog also needs a
    Microsoft Agent 365 license. The default sign-in client may not carry that consent. If these checks return 403, supply
    your own public-client app registration with those permissions consented using -ClientId, or skip them with
    -SkipM365Copilot.
    Anything the signed-in user cannot read is reported as "Not verified" (status Unavailable in the CSV and JSON files) rather than guessed.

    Endpoint maturity: several api.powerplatform.com operations used here are preview
    (inventory, governance rule sets, advisor recommendations). The BAP tenant-settings, data-policy and
    tenant-isolation calls are best-effort fallbacks because api.powerplatform.com has no equivalent yet.
    Most Microsoft 365 Copilot admin endpoints are Microsoft Graph beta and can change.
    Review api-log.csv after the first run to see which calls worked in your tenant.

    Place PPCS-Checklist.csv next to this script to customize the checklist. Without it the script uses a built-in copy
    (generated from the framework document by tools\Export-Checklist.ps1), so a script copied on its own still lists
    the framework items that automation cannot cover.
#>
[CmdletBinding()]
param(
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9.-]*$')][string]$TenantId,
    [ValidateSet('DeviceCode', 'Az', 'Token')][string]$AuthMethod = 'DeviceCode',
    [ValidatePattern('^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')][string]$ClientId = '1950a258-227b-4e31-a9cf-717495945fc2',
    [string]$AccessToken,
    [string]$OutputPath,
    [string]$ChecklistPath,
    [string]$PowerPlatformApiHost = 'api.powerplatform.com',
    [string]$BapApiHost = 'api.bap.microsoft.com',
    [string]$GraphHost = 'graph.microsoft.com',
    [string]$BapResource = 'https://service.powerapps.com',
    [switch]$SkipLegacyApis,
    [switch]$SkipEntra,
    [switch]$SkipM365Copilot,
    [switch]$UseAdminModules,
    [switch]$SkipDataverse,
    [switch]$SkipUsage,
    [switch]$SkipCreditReport,
    [switch]$SkipDeepScan,
    [switch]$SkipHandoff,
    [int]$MaxAgentComponentsPerEnvironment = 2000,
    [int]$MaxFlowDefinitionsPerEnvironment = 300,
    [int]$MaxTeamsPerEnvironment = 500,
    [int]$MaxEntitlementEnvironments = 100,
    [int]$UsageLookbackDays = 30,
    [int]$FlowRunSampleLimit = 100,
    [int]$MaxAppSharingEnvironments = 25,
    [int]$TopN = 15,
    [int]$MaxDataverseEnvironments = 10,
    [int]$MaxEnvironmentSettingsCalls = 200,
    [int]$StaleDays = 365,
    [int]$DefaultEnvironmentAssetWarnThreshold = 25,
    [int]$EvidenceRowLimit = 500,
    [datetime]$DeveloperEnvironmentDeadline = [datetime]'2026-12-15',
    [string]$BaselinePath,
    [string]$HistoryPath,
    [ValidateRange(1, 1000)][int]$MaxHistoryRuns = 24,
    [switch]$SkipDrift,
    [string]$ExceptionsPath,
    [string]$CustomerName,
    [string]$PreparedBy,
    [switch]$Redact,
    [string]$RedactionMapPath,
    [switch]$OpenReport
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$ScriptVersion = '2.2.0'
if ($PSVersionTable.PSVersion.Major -lt 7) { Write-Warning 'PowerShell 7 or later is recommended. Windows PowerShell 5.1 can fail on large inventory responses.' }
if (-not $AccessToken -and $env:PPCS_ACCESS_TOKEN) { $AccessToken = $env:PPCS_ACCESS_TOKEN }
if ($MyInvocation.BoundParameters.ContainsKey('AccessToken')) { Write-Warning 'A token passed with -AccessToken is visible in the shell history and in process listings. Set the PPCS_ACCESS_TOKEN environment variable instead.' }
if (-not $OutputPath) { $OutputPath = Join-Path (Get-Location).Path ('PPCS-Review-' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
if (-not $ChecklistPath) { $ChecklistPath = Join-Path $scriptDir 'PPCS-Checklist.csv' }
$ApiVersion = '2024-10-01'
$HtmlEvidenceRows = 50
$MinScoredChecks = 10
$ExceptionReviewDays = 90
$ExceptionExpiringDays = 30

$script:Findings = New-Object System.Collections.ArrayList
$script:ApiLog = New-Object System.Collections.ArrayList
$script:Checklist = @{}
$script:ChecklistSource = 'Not available'
$script:Kpi = [ordered]@{}
$script:Limitations = New-Object System.Collections.ArrayList
$script:StepConfidence = 'Configuration'
$script:DvLimitNoted = $false
$script:DvNoUrlNoted = $false
$script:EnvFacts = @{}
$script:EnvMap = @{}
$script:AgentView = @()
$script:DeepAgentRows = @()
$script:AgentAccess = @{}
$script:OrphanedAssets = @()
$script:AgentCredits = @{}
$script:OwnerNames = @{}
$script:OwnerLookupFailed = $false
$script:ExceptionRows = @()
$script:ExceptionsLoaded = $false
$script:Inventory = $null
$script:Redaction = @{ Active = [bool]$Redact; MapPath = [string]$RedactionMapPath; Ready = $false }
$script:Auth = @{ Method = $AuthMethod; Tenant = $TenantId; Refresh = $null; Tokens = @{}; StaticToken = $AccessToken; TenantGuid = $null; User = $null }
# The Microsoft 365 Copilot Graph checks need a Graph token (not -AuthMethod Token) and are part of the Graph checks that -SkipEntra turns off. The admin modules are opt-in.
$script:RunM365Copilot = (-not $SkipEntra) -and (-not $SkipM365Copilot) -and $AuthMethod -ne 'Token'
$script:RunAdminModules = [bool]$UseAdminModules
# Credit consumption by agent falls back to the Copilot Credit usage report API when the entitlement insight call is refused, unless -SkipCreditReport says not to.
$script:RunCreditReport = -not $SkipCreditReport
# The drift report settings, read once here so the functions that build it do not depend on the parameter variables.
$script:RunDrift = -not $SkipDrift
$script:HistoryFolder = $HistoryPath
$script:HistoryRunLimit = $MaxHistoryRuns
# The tenant configuration drift model (earlier runs plus this one) and the extra report pages this run wrote (path by name).
$script:DriftModel = $null
$script:Executive = $null
$script:ExtraReports = [ordered]@{}

$TopicNames = @{
    1 = 'Governance and ownership'; 2 = 'Tenant settings and admin access'; 3 = 'Environments and Managed Environments'
    4 = 'Data policies and connectors'; 5 = 'Identity and authentication'; 6 = 'Dataverse and data protection'
    7 = 'Power Apps and Power Pages'; 8 = 'Power Automate'; 9 = 'Copilot Studio: configuration and publishing'
    10 = 'Copilot Studio: knowledge'; 11 = 'Copilot Studio: tools, MCP and autonomy'; 12 = 'Responsible AI and quality'
    13 = 'ALM and DevOps'; 14 = 'Monitoring and response'; 15 = 'Capacity and cost'; 16 = 'Compliance and privacy'
    17 = 'Resilience and lifecycle'; 18 = 'Usage and adoption (highest used, not used)'
}

# Framework reference data (from the assessment framework document) used by the report.
$TopicSection = @{
    1 = 'Foundation'; 2 = 'Foundation'; 3 = 'Foundation'; 4 = 'Data and identity'; 5 = 'Data and identity'; 6 = 'Data and identity'
    7 = 'Build platforms'; 8 = 'Build platforms'; 9 = 'Copilot Studio'; 10 = 'Copilot Studio'; 11 = 'Copilot Studio'; 12 = 'Copilot Studio'
    13 = 'Operate'; 14 = 'Operate'; 15 = 'Operate'; 16 = 'Operate'; 17 = 'Operate'; 18 = 'Usage'
}
$SectionOrder = @('Foundation', 'Data and identity', 'Build platforms', 'Copilot Studio', 'Operate', 'Usage')
$TopicWhy = @{
    1 = 'Technology controls fail without clear ownership. A defined operating model decides who can build what, where, with which data, and who answers when something goes wrong.'
    2 = 'Tenant-level switches and admin roles set the ceiling for everything below them. A few over-privileged or standing admin accounts can undo every other control.'
    3 = 'Environments are the security, data and lifecycle boundary for Power Platform and Copilot Studio. Weak separation means weak controls everywhere else.'
    4 = 'Data policies are the main preventive control against data exfiltration through connectors, HTTP calls, channels and knowledge sources.'
    5 = 'Most incidents trace back to who an asset runs as and who can reach it: shared connections, maker credentials, anonymous access and orphaned owners.'
    6 = 'Dataverse holds business data and, for Copilot Studio, agent definitions and conversation transcripts. Its security roles and environment controls decide who can read or change them.'
    7 = 'Apps are easy to build and easy to overshare. Risk concentrates in sharing scope, borrowed connections, personal ownership and exposed external sites.'
    8 = 'Flows move data between systems with the identity that created the connection. Poorly scoped triggers, secrets in actions and orphaned owners create silent, high-impact risk.'
    9 = 'An agent is an externally reachable application. How it authenticates users, where it is published and who can edit it determines its exposure.'
    10 = 'Agents surface whatever their knowledge sources let them reach. Oversharing in SharePoint and other sources becomes immediately discoverable once an agent can search it.'
    11 = 'Tools let an agent take actions. Combined with autonomy and untrusted input, they turn a chat risk into an action risk, so credential mode, scope and approval matter most.'
    12 = 'Security controls prevent unauthorized access; responsible-AI controls prevent harmful, wrong or manipulated answers. Both are needed before agents influence decisions.'
    13 = 'Repeatable, reviewed deployment is both a quality and a security control. Manual production changes bypass review, break traceability and cause drift.'
    14 = 'You can only defend what you can see. Audit trails, alerting and rehearsed response shorten detection and containment time for misuse or compromise.'
    15 = 'Unmetered consumption becomes a security and operational risk: autonomous agents can exhaust credits, and license gaps push work into shadow tenants.'
    16 = 'Regulators and customers ask where data lives, how long it stays, who processes it and how a person''s data is found or deleted. Agents add new places where personal data can accumulate.'
    17 = 'Business processes depend on apps, flows and agents long after their makers move on. Ownership, support and retirement planning prevent outages and abandoned risk.'
    18 = 'Usage shows where risk is concentrated and where it is wasted. The assets used most deserve the strongest controls; assets nobody uses add exposure and cost with no benefit.'
}
$StartHere = @(
    @{ N = 1; Check = 'Admin roles and PIM'; Area = 2; Ids = @('2.1', '2.2'); Question = 'How many standing Global, Power Platform and Dynamics 365 admins exist? Any shared admin accounts?' }
    @{ N = 2; Check = 'Tenant data policy'; Area = 4; Ids = @('4.1', '4.3', '4.6', '4.7'); Question = 'Is there a tenant-wide data policy with the default group blocked or deliberate? Are HTTP, custom connectors and unauthenticated chat controlled?' }
    @{ N = 3; Check = 'Default environment'; Area = 3; Ids = @('3.1', '3.6'); Question = 'Is the default environment hardened, managed, routed and free of production workloads?' }
    @{ N = 4; Check = 'Managed Environments and developer environments'; Area = 3; Ids = @('3.4', '3.5'); Question = 'What percent of environments are managed? Which unmanaged developer environments need action before the deadline?' }
    @{ N = 5; Check = 'Unauthenticated agents'; Area = 9; Ids = @('9.1', '9.2', '9.3'); Question = 'Are any agents set to No authentication or published to open web channels?' }
    @{ N = 6; Check = 'Maker-provided credentials'; Area = 5; Ids = @('5.3', '11.2'); Question = 'Which agents and flows run as their maker? Is Control maker credential options configured?' }
    @{ N = 7; Check = 'Sharing with Everyone'; Area = 7; Ids = @('7.1', '9.4'); Question = 'Are apps, flows or agents shared tenant-wide (which includes guests)?' }
    @{ N = 8; Check = 'HTTP triggers and secrets'; Area = 8; Ids = @('8.2', '8.3', '9.7'); Question = 'Which flows can be called anonymously? Are there secrets in flow definitions, topics or variables?' }
    @{ N = 9; Check = 'Knowledge oversharing'; Area = 10; Ids = @('10.2', '10.4', '10.5'); Question = 'Are agents grounded on SharePoint sites with broad permissions or unlabeled sensitive content?' }
    @{ N = 10; Check = 'Write tools and autonomy'; Area = 11; Ids = @('11.3', '11.4'); Question = 'Which agents can send, update or delete, or run on triggers, and under what identity?' }
    @{ N = 11; Check = 'Audit and detection'; Area = 14; Ids = @('14.1', '6.4', '14.2'); Question = 'Is Purview and Dataverse auditing on? Are there detections for risky agent and policy changes?' }
    @{ N = 12; Check = 'Ownership and orphaned assets'; Area = 5; Ids = @('5.8', '17.1'); Question = 'Who owns the production assets? How many depend on departed users or personal connections?' }
    @{ N = 13; Check = 'Transcripts'; Area = 6; Ids = @('6.5'); Question = 'Who can read conversation transcripts and how long are they kept?' }
    @{ N = 14; Check = 'Spend controls'; Area = 15; Ids = @('15.2'); Question = 'Are pay-as-you-go caps, budgets and alerts in place for Copilot Studio?' }
    @{ N = 15; Check = 'Most-used assets'; Area = 18; Ids = @('18.2', '18.4', '18.6'); Question = 'Which apps, flows and agents are used most, and do they have owners, managed environments, authentication and ALM?' }
    @{ N = 16; Check = 'Unused assets'; Area = 18; Ids = @('18.3', '18.5', '18.7', '18.8'); Question = 'Which apps, flows, agents and sites have had no recent use and can be quarantined and retired?' }
)
$SeverityOrder = @('Critical', 'High', 'Medium', 'Low')

# ------------------------------------------------------------------ helpers
function Get-Prop {
    param($Obj, [string]$Path, $Default = $null)
    $cur = $Obj
    $Path = $Path.Replace('@odata.', '@odata~')
    foreach ($seg0 in $Path.Split('.')) {
        $seg = $seg0.Replace('@odata~', '@odata.')
        if ($null -eq $cur) { return $Default }
        if ($cur -is [System.Collections.IDictionary]) {
            if ($cur.Contains($seg)) { $cur = $cur[$seg] } else { return $Default }
        }
        else {
            $p = $cur.PSObject.Properties[$seg]
            if ($null -eq $p) { return $Default }
            $cur = $p.Value
        }
    }
    if ($null -eq $cur) { return $Default }
    return $cur
}

function ConvertFrom-Jwt {
    param([string]$Jwt)
    try {
        $p = $Jwt.Split('.')[1].Replace('-', '+').Replace('_', '/')
        switch ($p.Length % 4) { 2 { $p += '==' } 3 { $p += '=' } }
        return ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p)) | ConvertFrom-Json)
    }
    catch { return $null }
}

function Get-HttpStatus {
    param($ErrorRecord)
    try {
        $r = $ErrorRecord.Exception.Response
        if ($r) { return [int]$r.StatusCode }
    }
    catch { Write-Verbose "Could not read the HTTP status: $($_.Exception.Message)" }
    return 0
}

$HttpStatusNames = @{
    200 = 'OK'; 202 = 'Accepted'; 204 = 'No Content'; 400 = 'Bad Request'; 401 = 'Unauthorized'; 403 = 'Forbidden'; 404 = 'Not Found'; 405 = 'Method Not Allowed'; 408 = 'Request Timeout'
    409 = 'Conflict'; 410 = 'Gone'; 412 = 'Precondition Failed'; 422 = 'Unprocessable Entity'; 429 = 'Too Many Requests'; 500 = 'Internal Server Error'; 502 = 'Bad Gateway'
    503 = 'Service Unavailable'; 504 = 'Gateway Timeout'
}

# Text that comes from a service response is untrusted. It is cut to one line of limited length, and anything that looks like a token or a signed address is replaced
# before the text is shown, written to the API log or put in a finding.
function Protect-ErrorText {
    param([string]$Text, [int]$Max = 400)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $t = [regex]::Replace($Text, '[\x00-\x1F\x7F]+', ' ')
    $t = [regex]::Replace($t, '(?i)\bBearer\s+[A-Za-z0-9._~+/=-]+', 'Bearer ***')
    $t = [regex]::Replace($t, '\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(\.[A-Za-z0-9_-]*)?', '***')
    $t = [regex]::Replace($t, '(?i)(https?://[^\s?#"''<>]+)[?#][^\s"''<>]*', '$1?***')
    $t = [regex]::Replace($t, '(?i)\b(sig|sv|sas|access_token|refresh_token|id_token|client_secret|client_assertion|password|secret|token)\s*=\s*[^\s&"'',;]+', '$1=***')
    $t = [regex]::Replace($t, '(?i)("(?:access_token|refresh_token|id_token|client_secret|client_assertion|password)"\s*:\s*)"[^"]*"', '$1"***"')
    $t = ([regex]::Replace($t, '\s{2,}', ' ')).Trim()
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max - 3) + '...' }
    return $t
}

# One readable line from an error body: the error code and message that the service sent, whichever of the usual shapes it uses (Power Platform API, Microsoft Graph,
# Dataverse, Microsoft Entra ID or a problem document), or the plain text when the body is not JSON.
function ConvertTo-ErrorSummary {
    param([string]$Body, [string]$StatusName = '')
    $b = ([string]$Body).Trim().TrimStart([char]0xFEFF).Trim()
    if (-not $b) { return '' }
    if ($b.StartsWith('{') -or $b.StartsWith('[')) {
        $j = $null
        try { $j = $b | ConvertFrom-Json } catch { Write-Verbose 'The error body is not valid JSON; the text is used as it is.' }
        if ($j -is [System.Array]) { $j = @($j)[0] }
        if ($null -ne $j -and $j -isnot [string]) {
            $codes = New-Object System.Collections.ArrayList
            $messages = New-Object System.Collections.ArrayList
            $addCode = { param($v) $s = [string]$v; if ($s -and $s -notin $codes) { [void]$codes.Add($s) } }
            $addMessage = { param($v) $s = [string]$v; if ($s -and $s -notin $messages) { [void]$messages.Add($s) } }
            $err = Get-Prop $j 'error'
            if ($err -is [string]) { & $addCode $err; & $addMessage (Get-Prop $j 'error_description') }
            elseif ($null -ne $err) {
                & $addCode (Get-Prop $err 'code'); & $addMessage (Get-Prop $err 'message')
                foreach ($inner in @((Get-Prop $err 'innererror'), (Get-Prop $err 'innerError'), (Get-Prop $err 'inner'))) {
                    if ($null -ne $inner -and $inner -isnot [string]) { & $addCode (Get-Prop $inner 'code'); & $addMessage (Get-Prop $inner 'message') }
                }
                foreach ($d in @(Get-Prop $err 'details' @())) { if ($null -ne $d -and $d -isnot [string]) { & $addCode (Get-Prop $d 'code'); & $addMessage (Get-Prop $d 'message') } }
            }
            foreach ($k in 'code', 'errorCode') { & $addCode (Get-Prop $j $k) }
            foreach ($k in 'message', 'Message', 'errorMessage', 'detail', 'title') { & $addMessage (Get-Prop $j $k) }
            # The code that only repeats the HTTP status adds nothing next to a more specific one.
            $specific = @($codes | Where-Object { $_ -ne $StatusName })
            if ($specific.Count -gt 0) { $codes = $specific }
            $joined = ''
            foreach ($m in $messages) { $joined = if ($joined) { $(if ($joined -match '[.!?]$') { "$joined $m" } else { "$joined. $m" }) } else { [string]$m } }
            $msg = ([regex]::Replace($joined, '(?is)\s*Trace ID:.*$', '')).Trim()
            $code = @($codes) -join '/'
            if ($code -and $msg) { return "${code}: $msg" }
            if ($code -or $msg) { return "$code$msg" }
        }
    }
    if ($b.StartsWith('<')) { $b = [regex]::Replace($b, '(?s)<(script|style)\b.*?</\1>|<[^>]*>', ' ') }
    return $b
}

# The body of a failed response. PowerShell 7 puts it in ErrorDetails; Windows PowerShell 5.1 does the same when the body is not empty, and the response itself
# (a WebResponse stream or an HttpResponseMessage) is read as a second source so a body is not lost on either edition.
function Read-HttpErrorBody {
    param($ErrorRecord)
    $t = $null
    try { $t = $ErrorRecord.ErrorDetails.Message } catch { Write-Verbose "No error details: $($_.Exception.Message)" }
    if ($t) { return [string]$t }
    $r = $null
    try { $r = $ErrorRecord.Exception.Response } catch { Write-Verbose "No response on the exception: $($_.Exception.Message)" }
    if (-not $r) { return '' }
    try {
        if ($r.PSObject.Methods['GetResponseStream']) {
            $s = $r.GetResponseStream()
            if ($s -and $s.CanRead) {
                if ($s.CanSeek) { [void]$s.Seek(0, [System.IO.SeekOrigin]::Begin) }
                $reader = New-Object System.IO.StreamReader($s)
                try { $buf = New-Object char[] 4096; $n = $reader.Read($buf, 0, $buf.Length); if ($n -gt 0) { return [string]::new($buf, 0, $n) } }
                finally { $reader.Dispose() }
            }
        }
        elseif ($r.PSObject.Properties['Content'] -and $r.Content -and $r.Content.PSObject.Methods['ReadAsStringAsync']) {
            $s = [string]$r.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            if ($s.Length -gt 4096) { $s = $s.Substring(0, 4096) }
            return $s
        }
    }
    catch { Write-Verbose "The response body could not be read: $($_.Exception.Message)" }
    return ''
}

# Small, safe details from the headers of a refused response that has no body: the error code header and the error of a WWW-Authenticate challenge (never its claims).
function Get-HttpErrorHint {
    param($ErrorRecord)
    $h = $null
    try { $h = $ErrorRecord.Exception.Response.Headers } catch { Write-Verbose "No response headers: $($_.Exception.Message)" }
    if (-not $h) { return '' }
    $parts = New-Object System.Collections.ArrayList
    $code = Get-HeaderValue $h @('x-ms-error-code')
    if ($code) { [void]$parts.Add("x-ms-error-code: $code") }
    $auth = Get-HeaderValue $h @('WWW-Authenticate')
    if ($auth) {
        $e = [regex]::Match($auth, '(?i)\berror="([^"]{1,80})"')
        $d = [regex]::Match($auth, '(?i)\berror_description="([^"]{1,200})"')
        if ($e.Success) { [void]$parts.Add("WWW-Authenticate error: $($e.Groups[1].Value)") }
        if ($d.Success) { [void]$parts.Add("($($d.Groups[1].Value))") }
    }
    return ($parts -join ' ')
}

# What the service said about a failed call, as one safe line: its error code and message, or an explicit statement when the body is empty. Without an HTTP response
# (no connection, no host) the exception message is the only information there is.
function Get-HttpErrorText {
    param($ErrorRecord)
    $status = Get-HttpStatus $ErrorRecord
    $name = if ($HttpStatusNames.ContainsKey($status)) { $HttpStatusNames[$status] -replace ' ', '' } else { '' }
    $text = ConvertTo-ErrorSummary (Read-HttpErrorBody $ErrorRecord) $name
    if (-not $text) {
        if ($status -gt 0) {
            $text = 'The service returned no error details.'
            $hint = Get-HttpErrorHint $ErrorRecord
            if ($hint) { $text = "$text $hint" }
        }
        else { $text = [string]$ErrorRecord.Exception.Message }
    }
    return (Protect-ErrorText $text)
}

# "HTTP 403 Forbidden - InsufficientDelegatedPermissions: Application missing required delegated permissions: ..." for a failed call result.
function Format-ApiFailure {
    param($Result)
    if (-not $Result) { return 'Not run' }
    $s = [int]$Result.Status
    $err = [string]$Result.Error
    if ($s -le 0) { if ($err) { return $err } else { return 'No HTTP response' } }
    $head = if ($HttpStatusNames.ContainsKey($s)) { "HTTP $s $($HttpStatusNames[$s])" } else { "HTTP $s" }
    if ($err) { return "$head - $err" }
    return $head
}

# The delegated permission names that an error message says the token is missing, for example "Application missing required delegated permissions: A.B.C".
function Get-MissingPermission {
    param([string]$Text)
    $m = [regex]::Match([string]$Text, '(?i)missing required (?:delegated )?permissions?\b[^A-Za-z0-9]*(.{0,200})')
    if (-not $m.Success) { return @() }
    $names = foreach ($x in [regex]::Matches($m.Groups[1].Value, '[A-Za-z][A-Za-z0-9-]*(?:\.[A-Za-z][A-Za-z0-9-]*){1,3}')) { $x.Value }
    return @($names | Select-Object -Unique -First 6)
}

function Get-HeaderValue {
    param($Headers, [string[]]$Names)
    if (-not $Headers) { return '' }
    foreach ($n in $Names) {
        try {
            $v = $null
            if ($Headers -is [System.Net.Http.Headers.HttpHeaders]) { $vals = $null; if ($Headers.TryGetValues($n, [ref]$vals)) { $v = @($vals)[0] } }
            else { $x = $Headers[$n]; if ($x) { $v = @($x)[0] } }
            if ($v) { return [string]$v }
        }
        catch { Write-Verbose "Header '$n' could not be read: $($_.Exception.Message)" }
    }
    return ''
}

function Get-RetryAfterSeconds {
    # Honors Retry-After on PowerShell 7 (HttpResponseHeaders) and Windows PowerShell 5.1 (WebHeaderCollection); capped at 2 minutes.
    param($ErrorRecord, [int]$Default)
    try {
        $h = $ErrorRecord.Exception.Response.Headers
        if ($h) {
            $ra = 0
            if ($h -is [System.Net.Http.Headers.HttpResponseHeaders]) {
                if ($h.RetryAfter -and $h.RetryAfter.Delta) { $ra = [int][Math]::Ceiling($h.RetryAfter.Delta.TotalSeconds) }
                elseif ($h.RetryAfter -and $h.RetryAfter.Date) { $ra = [int][Math]::Ceiling(($h.RetryAfter.Date - [DateTimeOffset]::UtcNow).TotalSeconds) }
            }
            else { $v = Get-HeaderValue $h @('Retry-After'); if ($v) { $ra = [int]$v } }
            if ($ra -gt 0) { return [Math]::Min($ra, 120) }
        }
    }
    catch { Write-Verbose "Retry-After could not be read: $($_.Exception.Message)" }
    return $Default
}

# Progress lines for long steps. $ProgressPreference is silent in this script, so these are plain lines that also read well in a transcript or a pipeline log.
function Write-StepNote {
    param([string]$Text)
    Write-Information "  $Text" -InformationAction Continue
}

function Format-Elapsed {
    param([TimeSpan]$Span)
    if ($Span.TotalMinutes -ge 1) { return ('{0}m {1:00}s' -f [int][Math]::Floor($Span.TotalMinutes), $Span.Seconds) }
    return ('{0} s' -f [int][Math]::Floor($Span.TotalSeconds))
}

function Format-ApiStatus {
    param($Result)
    if ($Result.Status) { return "HTTP $($Result.Status)" }
    return 'no HTTP response'
}

# Text that comes from a service response is shortened and stripped of control characters before it reaches the console.
function ConvertTo-ConsoleText {
    param([string]$Text, [int]$Max = 60)
    $t = ($Text -replace '[\x00-\x1F\x7F]', ' ').Trim()
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max - 3) + '...' }
    return $t
}

# Waits out a throttling or server-error retry in slices of up to 10 seconds and says what it is waiting for, so a long Retry-After never looks like a hang.
function Wait-ApiRetry {
    param([int]$Seconds, [int]$Attempt, [int]$MaxAttempts, [int]$Status, [string]$Activity)
    $prefix = if ($Activity) { "${Activity}: " } else { '' }
    $why = if ($Status -eq 429) { 'the service is throttling requests' } else { 'the service returned a server error' }
    Write-StepNote "${prefix}HTTP $Status, $why; waiting $Seconds s before retry $Attempt of $MaxAttempts."
    $left = $Seconds
    while ($left -gt 0) {
        $slice = [Math]::Min($left, 10)
        Start-Sleep -Seconds $slice
        $left -= $slice
        if ($left -gt 0) { Write-StepNote "${prefix}still waiting, $left s left before retry $Attempt of $MaxAttempts." }
    }
}

function Add-ApiLog {
    param($Name, $Method, $Uri, $Status, $Ok, $Ms, $Rows, $Err, $RequestId = '')
    $safe = ($Uri -replace '\?.*$', '')
    [void]$script:ApiLog.Add([pscustomobject]@{ Name = $Name; Method = $Method; Endpoint = $safe; Status = $Status; Ok = $Ok; Ms = $Ms; Rows = $Rows; Error = $Err; RequestId = $RequestId })
}

function Add-Limitation {
    param([string]$Area, [string]$Text)
    [void]$script:Limitations.Add([pscustomobject]@{ Area = $Area; Text = $Text })
}

function Add-EnvFact {
    param([string]$EnvId, [string]$Name, $Value)
    $k = ([string]$EnvId).ToLower()
    if (-not $script:EnvFacts.ContainsKey($k)) { $script:EnvFacts[$k] = @{} }
    $script:EnvFacts[$k][$Name] = $Value
}

# CSV cells that start with = + - @ (or a control character) can run as formulas when opened in a spreadsheet.
# Names of apps, flows and agents are chosen by makers, so every exported string cell is neutralized.
function ConvertTo-SafeCsvCell {
    param($Value)
    # DateTime values arrive on PowerShell 7 only; write them as ISO-8601 UTC so the CSV does not depend on the machine's culture.
    if ($Value -is [datetime]) { return $(if ($Value.Kind -eq [DateTimeKind]::Unspecified) { $Value } else { $Value.ToUniversalTime() }).ToString('yyyy-MM-dd HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture) }
    if ($Value -is [string] -and $Value.Length -gt 0) {
        if ($Value -match '^[=+\-@\t\r]') { return "'" + $Value }
        return (ConvertTo-IsoText $Value)
    }
    return $Value
}

function Export-SafeCsv {
    param($Rows, [string]$Path, [switch]$Raw)
    # -Raw skips redaction; only the redaction map (which holds the real values on purpose) uses it.
    $redact = ($script:Redaction.Active -and -not $Raw)
    $safe = foreach ($r in @($Rows)) {
        $o = [ordered]@{}
        foreach ($p in $r.PSObject.Properties) {
            $cell = $p.Value
            if ($redact -and ($cell -is [string] -or $cell -is [guid] -or $cell -is [uri])) { $cell = Protect-Text ([string]$cell) }
            $o[$p.Name] = ConvertTo-SafeCsvCell $cell
        }
        [pscustomobject]$o
    }
    # Windows PowerShell 5.1 needs -NoTypeInformation (otherwise a #TYPE line is written); PowerShell 7 never writes it and warns that the switch is obsolete.
    $csvParam = if ($PSVersionTable.PSVersion.Major -lt 6) { @{ NoTypeInformation = $true } } else { @{} }
    $lines = @($safe | ConvertTo-Csv @csvParam)
    [System.IO.File]::WriteAllLines($Path, $lines, (New-Object System.Text.UTF8Encoding($true)))
}

# ------------------------------------------------------------------ authentication
function Get-TokenEndpoint { "https://login.microsoftonline.com/$($script:Auth.Tenant)/oauth2/v2.0" }

function Initialize-Auth {
    if ($script:Auth.Method -eq 'Token') {
        if (-not $script:Auth.StaticToken) { throw 'AuthMethod Token requires -AccessToken (a token for https://api.powerplatform.com).' }
        $claims = ConvertFrom-Jwt $script:Auth.StaticToken
        if ($claims) { $script:Auth.TenantGuid = $claims.tid; $script:Auth.User = $claims.upn }
        return
    }
    if ($script:Auth.Method -eq 'Az') {
        if (-not (Get-Module -ListAvailable Az.Accounts)) { throw 'Az.Accounts module not found. Install-Module Az.Accounts or use -AuthMethod DeviceCode.' }
        Import-Module Az.Accounts -ErrorAction Stop
        if (-not (Get-AzContext)) {
            if ($TenantId) { Connect-AzAccount -Tenant $TenantId | Out-Null } else { Connect-AzAccount | Out-Null }
        }
        $tok = Get-AccessTokenFor "https://$PowerPlatformApiHost"
        $claims = ConvertFrom-Jwt $tok
        if ($claims) { $script:Auth.TenantGuid = $claims.tid; $script:Auth.User = $claims.upn }
        return
    }
    if (-not $script:Auth.Tenant) { $script:Auth.Tenant = 'organizations' }
    $scope = "https://$PowerPlatformApiHost/.default offline_access"
    $dc = Invoke-RestMethod -Method Post -Uri "$(Get-TokenEndpoint)/devicecode" -Body @{ client_id = $ClientId; scope = $scope }
    Write-Host ''
    Write-Host $dc.message -ForegroundColor Yellow
    $interval = [int]$dc.interval
    if ($interval -lt 2) { $interval = 5 }
    $deadline = (Get-Date).AddSeconds([int]$dc.expires_in)
    $tok = $null
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds $interval
        try {
            $tok = Invoke-RestMethod -Method Post -Uri "$(Get-TokenEndpoint)/token" -Body @{
                grant_type = 'urn:ietf:params:oauth:grant-type:device_code'; client_id = $ClientId; device_code = $dc.device_code
            }
            break
        }
        catch {
            $b = $null
            try { $b = $_.ErrorDetails.Message | ConvertFrom-Json } catch { Write-Verbose 'Device code response was not JSON.' }
            if ($b -and $b.error -eq 'authorization_pending') { continue }
            if ($b -and $b.error -eq 'slow_down') { $interval += 5; continue }
            throw "Device code sign-in failed: $(Get-HttpErrorText $_)"
        }
    }
    if (-not $tok) { throw 'Device code sign-in timed out.' }
    $script:Auth.Refresh = $tok.refresh_token
    $claims = ConvertFrom-Jwt $tok.access_token
    if ($claims) { $script:Auth.TenantGuid = $claims.tid; $script:Auth.User = $claims.upn; $script:Auth.Tenant = $claims.tid }
    $script:Auth.Tokens[("https://$PowerPlatformApiHost").ToLower()] = @{ Token = $tok.access_token; Expires = (Get-Date).AddSeconds([int]$tok.expires_in) }
}

function Get-AccessTokenFor {
    param([string]$Resource)
    $key = $Resource.TrimEnd('/').ToLower()
    $c = $script:Auth.Tokens[$key]
    if ($c -and $c.Expires -gt (Get-Date).AddMinutes(5)) { return $c.Token }
    $token = $null
    switch ($script:Auth.Method) {
        'Token' {
            if ($key -eq ("https://$PowerPlatformApiHost").ToLower()) { return $script:Auth.StaticToken }
            return $null
        }
        'Az' {
            try {
                $r = Get-AzAccessToken -ResourceUrl $Resource -ErrorAction Stop
                $token = $r.Token
                if ($token -is [securestring]) { $token = [System.Net.NetworkCredential]::new('', $token).Password }
                $script:Auth.Tokens[$key] = @{ Token = $token; Expires = $r.ExpiresOn.LocalDateTime }
            }
            catch { return $null }
        }
        'DeviceCode' {
            if (-not $script:Auth.Refresh) { return $null }
            try {
                $r = Invoke-RestMethod -Method Post -Uri "$(Get-TokenEndpoint)/token" -Body @{
                    grant_type = 'refresh_token'; client_id = $ClientId; refresh_token = $script:Auth.Refresh
                    scope = "$($Resource.TrimEnd('/'))/.default offline_access"
                }
                if ($r.refresh_token) { $script:Auth.Refresh = $r.refresh_token }
                $token = $r.access_token
                $script:Auth.Tokens[$key] = @{ Token = $token; Expires = (Get-Date).AddSeconds([int]$r.expires_in) }
            }
            catch { return $null }
        }
    }
    return $token
}

# ------------------------------------------------------------------ HTTP
# A bearer token may only be sent to the hosts this run was set up for: the Power Platform API, BAP and Graph hosts, and Dataverse. The Dataverse URL of an
# environment and every next link come from API responses, so they are checked here instead of being trusted.
$DataverseHostPattern = '(^|\.)(dynamics\.com|dynamics\.cn|microsoftdynamics\.us|microsoftdynamics\.de|appsplatform\.us|eaglex\.ic\.gov|microsoft\.scloud)$'
function Test-TokenHost {
    param([string]$Url)
    $u = $null
    if ([string]::IsNullOrWhiteSpace($Url) -or -not [uri]::TryCreate($Url, [System.UriKind]::Absolute, [ref]$u) -or $u.Scheme -ne 'https' -or $u.UserInfo) { return $false }
    $h = $u.DnsSafeHost.ToLower()
    foreach ($known in @($PowerPlatformApiHost, $BapApiHost, $GraphHost)) { if ($known -and $h -eq ([string]$known).ToLower()) { return $true } }
    return ($h -match $DataverseHostPattern)
}

# A next link is followed only when it stays on the host of the request that returned it (over https), so a response can never send the token elsewhere.
function Test-NextLink {
    param([string]$Link, [string]$From)
    $a = $null; $b = $null
    if (-not [uri]::TryCreate($Link, [System.UriKind]::Absolute, [ref]$a) -or -not [uri]::TryCreate($From, [System.UriKind]::Absolute, [ref]$b)) { return $false }
    return ($a.Scheme -eq 'https' -and -not $a.UserInfo -and $a.Port -eq $b.Port -and $a.DnsSafeHost -eq $b.DnsSafeHost)
}

# The text of a response body. A string is used as it is. Bytes (a non-text content type) are decompressed when they are gzip and read as UTF-8. A leading byte
# order mark is dropped, because ConvertFrom-Json rejects it (the Copilot Credit usage report file starts with one).
function ConvertTo-ResponseText {
    param($Content)
    $t = $Content
    if ($Content -is [byte[]]) {
        $bytes = $Content
        if ($bytes.Length -ge 2 -and $bytes[0] -eq 0x1F -and $bytes[1] -eq 0x8B) {
            $src = New-Object System.IO.MemoryStream(, $bytes)
            $gzip = New-Object System.IO.Compression.GZipStream($src, [System.IO.Compression.CompressionMode]::Decompress)
            $dst = New-Object System.IO.MemoryStream
            try { $gzip.CopyTo($dst); $bytes = $dst.ToArray() }
            finally { $gzip.Dispose(); $src.Dispose(); $dst.Dispose() }
        }
        $t = [System.Text.Encoding]::UTF8.GetString($bytes)
    }
    return ([string]$t).TrimStart([char]0xFEFF)
}

function Invoke-Api {
    param(
        [string]$Name, [string]$Uri, [string]$Method = 'GET', $Body = $null,
        [string]$Resource, [switch]$Paged, [int]$MaxPages = 100, [hashtable]$ExtraHeaders, [switch]$UseContinuationToken, [switch]$NoServerRetry,
        [string]$Activity, [switch]$NoRetry
    )
    $sw = [Diagnostics.Stopwatch]::StartNew()
    if (-not (Test-TokenHost $Uri)) {
        $refused = 'Refused: the address is not an https address on a Power Platform, Graph or Dataverse host this run is set up for, so no access token was sent.'
        Add-ApiLog $Name $Method $Uri 0 $false 0 0 $refused
        return [pscustomobject]@{ Ok = $false; Status = 0; Error = $refused; Data = $null; Truncated = $false }
    }
    $token = Get-AccessTokenFor $Resource
    if (-not $token) {
        Add-ApiLog $Name $Method $Uri 0 $false 0 0 "No access token for $Resource"
        return [pscustomobject]@{ Ok = $false; Status = 0; Error = "No access token for $Resource"; Data = $null; Truncated = $false }
    }
    $headers = @{ Authorization = "Bearer $token"; Accept = 'application/json' }
    if ($ExtraHeaders) { foreach ($k in $ExtraHeaders.Keys) { $headers[$k] = $ExtraHeaders[$k] } }
    $items = New-Object System.Collections.ArrayList
    $next = $Uri
    $pages = 0
    $single = $null
    $maxRetries = 4
    $lastHeaders = $null
    $httpStatus = 200
    do {
        # -Activity names the step for the console: a long paged read says which page it is on and how many rows it has so far.
        if ($Activity -and $pages -gt 0) { Write-StepNote "${Activity}: reading page $($pages + 1), $($items.Count) row(s) so far, $(Format-Elapsed $sw.Elapsed) on this call..." }
        $attempt = 0
        $json = $null
        while ($true) {
            try {
                $req = @{ Uri = $next; Method = $Method; Headers = $headers; UseBasicParsing = $true; ErrorAction = 'Stop' }
                if ($null -ne $Body -and $Method -ne 'GET') { $req.Body = ($Body | ConvertTo-Json -Depth 20 -Compress); $req.ContentType = 'application/json' }
                $resp = Invoke-WebRequest @req
                $lastHeaders = $resp.Headers
                $code = 0
                try { $code = [int]$resp.StatusCode } catch { Write-Verbose "No status code on the response: $($_.Exception.Message)" }
                if ($code -gt 0) { $httpStatus = $code }
                $text = ConvertTo-ResponseText $resp.Content
                if ($text) { $json = $text | ConvertFrom-Json }
                break
            }
            catch {
                $status = Get-HttpStatus $_
                # -NoServerRetry is for optional reads that have a fallback: a 5xx there should fall back at once, not wait through four retries.
                # -NoRetry is for a request that must not be sent twice (a report submission): the caller reads the refusal itself.
                if (-not $NoRetry -and ($status -eq 429 -or ($status -ge 500 -and -not $NoServerRetry)) -and $attempt -lt $maxRetries) {
                    $attempt++
                    $wait = Get-RetryAfterSeconds $_ ([Math]::Pow(2, $attempt) + 1)
                    Wait-ApiRetry -Seconds $wait -Attempt $attempt -MaxAttempts $maxRetries -Status $status -Activity $Activity
                    continue
                }
                $msg = Get-HttpErrorText $_
                $rid = ''
                $failHeaders = $null
                try { $failHeaders = $_.Exception.Response.Headers; $rid = Get-HeaderValue $failHeaders @('x-ms-correlation-request-id', 'request-id', 'x-ms-request-id', 'x-ms-correlation-id') } catch { Write-Verbose "Request id not available: $($_.Exception.Message)" }
                Add-ApiLog $Name $Method $Uri $status $false $sw.ElapsedMilliseconds $items.Count $msg $rid
                return [pscustomobject]@{ Ok = $false; Status = $status; Error = $msg; Data = $null; Truncated = $false; Headers = $failHeaders }
            }
        }
        $pages++
        if ($Paged) {
            $v = Get-Prop $json 'value'
            if ($null -eq $v) { $v = Get-Prop $json 'objectResult' }
            if ($null -eq $v -and $json -is [System.Array]) { $v = $json }
            if ($null -ne $v) { foreach ($i in @($v)) { [void]$items.Add($i) } }
            $next = Get-Prop $json '@odata.nextLink'
            if (-not $next) { $next = Get-Prop $json 'nextLink' }
            if (-not $next -and $UseContinuationToken) {
                $ct = Get-Prop $json 'continuationtoken'
                if (-not $ct) { $ct = Get-Prop $json 'continuationToken' }
                if ($ct) { $sep = if ($Uri.Contains('?')) { '&' } else { '?' }; $next = $Uri + $sep + 'continuationToken=' + [uri]::EscapeDataString([string]$ct) }
            }
            if ($next -and -not (Test-NextLink ([string]$next) $Uri)) {
                Add-Limitation 'Security' "A next link that pointed to a different host, or not over https, was ignored for '$Name', so its results are incomplete. No access token was sent to it."
                break
            }
        }
        else { $single = $json; $next = $null }
    } while ($next -and $pages -lt $MaxPages)
    $rows = if ($Paged) { $items.Count } else { 1 }
    Add-ApiLog $Name $Method $Uri $httpStatus $true $sw.ElapsedMilliseconds $rows ''
    $data = if ($Paged) { , $items.ToArray() } else { $single }
    return [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = $data; Truncated = [bool]$next; Headers = $lastHeaders; HttpStatus = $httpStatus }
}

function Invoke-InventoryQuery {
    param([string]$Name, [object[]]$Clauses, [int]$PageSize = 1000, [int]$MaxRows = 100000)
    $rows = New-Object System.Collections.ArrayList
    $skipToken = $null
    do {
        $opts = @{ Top = $PageSize }
        if ($skipToken) { $opts.SkipToken = $skipToken } else { $opts.Skip = 0 }
        $body = @{ TableName = 'PowerPlatformResources'; Clauses = $Clauses; Options = $opts }
        $r = Invoke-Api -Name $Name -Method POST -Uri "https://$PowerPlatformApiHost/resourcequery/resources/query?api-version=$ApiVersion" -Body $body -Resource "https://$PowerPlatformApiHost"
        if (-not $r.Ok) { return $r }
        foreach ($d in @(Get-Prop $r.Data 'data' @())) { [void]$rows.Add($d) }
        $skipToken = Get-Prop $r.Data 'skipToken'
    } while ($skipToken -and $rows.Count -lt $MaxRows)
    return [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = $rows.ToArray(); Truncated = [bool]$skipToken }
}

function New-TypeClause {
    param([string[]]$Types)
    $vals = @($Types | ForEach-Object { "'$_'" })
    # The Resource Query service rejects a clause unless $type is its first property ("KQLOM format is wrong"), and a plain hashtable does not keep its key order,
    # so this one is ordered. Without it a run on PowerShell 7 failed at random and one on Windows PowerShell 5.1 always failed.
    return ,@([ordered]@{ '$type' = 'where'; FieldName = 'type'; Operator = 'in~'; Values = $vals })
}

# ------------------------------------------------------------------ findings
function Add-Finding {
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][ValidateSet('Pass', 'Fail', 'Warning', 'Info', 'Unavailable')][string]$Status,
        [string]$Value = '', [string]$Detail = '', [string]$Recommendation = '', [string]$Source = '',
        [string]$Severity, [object[]]$Evidence = @(), [string[]]$AlsoCovers = @(),
        [ValidateSet('', 'Configuration', 'Sample', 'Heuristic')][string]$Confidence = '', [string]$RollupKey = ''
    )
    $topic = 0
    [void][int]::TryParse(($Id.Split('.')[0]), [ref]$topic)
    $sev = $Severity
    if (-not $sev) {
        $cl = $script:Checklist[$Id]
        $sev = if ($cl) { $cl.Priority } else { 'Medium' }
    }
    if ($sev -notin $SeverityOrder) { $sev = 'Medium' }
    # Evidence confidence uses the framework labels: configuration read, sample, heuristic, not verified.
    $conf = $Confidence
    if ($Status -eq 'Unavailable') { $conf = 'NotVerified' }
    elseif (-not $conf) { $conf = if ($script:StepConfidence) { $script:StepConfidence } else { 'Configuration' } }
    $f = [pscustomobject]@{
        Key = ('F{0:D3}' -f ($script:Findings.Count + 1)); Id = $Id; Topic = $topic
        TopicName = $TopicNames[$topic]; Title = $Title; Status = $Status; Severity = $sev
        AlsoCovers = @($AlsoCovers); Value = $Value; Detail = $Detail; Recommendation = $Recommendation; Source = $Source
        EvidenceCount = @($Evidence | Where-Object { $null -ne $_ }).Count; EvidenceFile = ''; Evidence = @($Evidence | Where-Object { $null -ne $_ })
        Confidence = $conf; RollupKey = $RollupKey; AcceptedFrom = ''; Acceptance = $null
    }
    [void]$script:Findings.Add($f)
}

function Get-TokenScope {
    $key = ("https://$PowerPlatformApiHost").ToLower()
    $tok = $null
    if ($script:Auth.Method -eq 'Token') { $tok = $script:Auth.StaticToken }
    elseif ($script:Auth.Tokens.ContainsKey($key)) { $tok = $script:Auth.Tokens[$key].Token }
    if (-not $tok) { return @() }
    $claims = ConvertFrom-Jwt $tok
    return @(([string](Get-Prop $claims 'scp' '')).Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries) | Sort-Object)
}

# What to do about a refused Power Platform API call, from what the service said: a permission the token lacks is fixed on the app registration, a refusal that names
# nothing is checked against the role and the consent. The permission and consent steps are the ones Microsoft Learn describes for a Power Platform API client app.
function Get-PowerPlatformApiAdvice {
    param([int]$Status, [string]$ErrorText)
    if ($Status -eq 401) { return 'The Power Platform API rejected the token (HTTP 401). Run the script again to sign in, with a user account of the tenant you are reviewing (-TenantId).' }
    $perm = @(Get-MissingPermission $ErrorText)
    if ($perm.Count -eq 0 -and $ErrorText -notmatch 'InsufficientDelegatedPermissions') {
        return 'The service refused the call and did not name a missing permission. Check that the signed-in user has the Power Platform Administrator or Global Administrator role assigned directly (a role that comes from a group does not count, and a Privileged Identity Management role must be activated), and, if you use your own app registration (-ClientId), that its Power Platform API delegated permissions have admin consent and that you signed in again after granting them. See "My app registration still gets 403" in the README.'
    }
    $name = if ($perm.Count -gt 0) { $perm -join ', ' } else { 'that the service reports as missing' }
    $where = 'API permissions > Add a permission > APIs my organization uses > Power Platform API (application ID 8578e004-a5c6-46e7-913e-12f58912df43) > Delegated permissions'
    $tail = 'select Grant admin consent, then run the script again so that it signs in again and gets a new token.'
    if ($script:Auth.Method -eq 'Az') { return "The token does not carry the delegated permission $name. -AuthMethod Az signs in with the Azure PowerShell client, whose permissions you cannot change, so use -AuthMethod DeviceCode with your own app registration (-ClientId) that has it ($where), $tail" }
    if ($script:Auth.Method -eq 'Token') { return "The token you supplied does not carry the delegated permission $name. Get a new token for an app registration that has it ($where) and has admin consent." }
    if ($ClientId -eq '1950a258-227b-4e31-a9cf-717495945fc2') { return "The token does not carry the delegated permission $name. The default sign-in client (Azure PowerShell) is a Microsoft app whose permissions you cannot change, so supply your own app registration with -ClientId and add the permission to it ($where), $tail" }
    return "The token does not carry the delegated permission $name. In your app registration add it ($where), $tail If Power Platform API is not in the list, create its service principal first (az ad sp create --id 8578e004-a5c6-46e7-913e-12f58912df43)."
}

function Get-ApiFailureAdvice {
    param($Result, [string]$Source = '')
    $default = 'Check permissions or endpoint availability, then verify this item manually.'
    if (-not $Result) { return $default }
    $s = [int]$Result.Status
    if (($s -eq 401 -or $s -eq 403) -and $Source -like "$PowerPlatformApiHost*") { return "$(Get-PowerPlatformApiAdvice $s ([string]$Result.Error)) Then verify this item manually." }
    return $default
}

function Add-Unavailable {
    param([string]$Id, [string]$Title, $ApiResult, [string]$Source, [string]$Severity, [string[]]$AlsoCovers = @())
    $why = Format-ApiFailure $ApiResult
    Add-Finding -Id $Id -Title $Title -Status Unavailable -Detail $why -Source $Source -Severity $Severity -AlsoCovers $AlsoCovers `
        -Recommendation (Get-ApiFailureAdvice $ApiResult $Source)
}

# When calls to the Power Platform API were refused, the permissions that the token of this run carries are listed once in the limitations, so a permission that is
# missing, or not yet consented when the run started, is visible at a glance. Permission names are not secrets; the token itself is never shown.
function Add-TokenScopeLimitation {
    $refused = @($script:ApiLog | Where-Object { -not $_.Ok -and ([int]$_.Status -eq 401 -or [int]$_.Status -eq 403) -and ([string]$_.Endpoint) -like "https://$PowerPlatformApiHost/*" })
    if ($refused.Count -eq 0) { return }
    $scopes = @(Get-TokenScope)
    if ($scopes.Count -gt 0) {
        $shown = (@($scopes | Select-Object -First 25) -join ', ')
        if ($scopes.Count -gt 25) { $shown += ', ...' }
        $text = "The access token of this run for $PowerPlatformApiHost carries $($scopes.Count) delegated permission(s): $shown."
    }
    else { $text = "The delegated permissions of the access token for $PowerPlatformApiHost could not be read (the token has no scp claim)." }
    Add-Limitation 'Power Platform API' "$($refused.Count) call(s) to $PowerPlatformApiHost were refused (HTTP 401 or 403). $text When the service names the permission a call needs, its message is in the Error column of api-log.csv."
}

function Get-DaysSince {
    param($Date)
    if (-not $Date) { return $null }
    try { return [int]((Get-Date) - [datetime]$Date).TotalDays } catch { return $null }
}

# PowerShell 7 turns ISO timestamps into DateTime; Windows PowerShell 5.1 leaves strings. Show both the same way (UTC).
function Format-IsoDate {
    param($Value)
    if ($null -eq $Value -or "$Value" -eq '') { return '' }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $d = $null
    if ($Value -is [datetime]) { $d = $(if ($Value.Kind -eq [DateTimeKind]::Unspecified) { $Value } else { $Value.ToUniversalTime() }) }
    elseif ($Value -is [datetimeoffset]) { $d = $Value.UtcDateTime }
    else {
        $s = [string]$Value
        $o = [datetimeoffset]::MinValue
        if ($s -notmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}' -or -not [datetimeoffset]::TryParse($s, $inv, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$o)) { return $s }
        $d = $o.UtcDateTime
    }
    return $d.ToString("yyyy-MM-dd HH:mm 'UTC'", $inv)
}

# On PowerShell 7 a DateTime cast to a string reads MM/dd/yyyy HH:mm:ss, which is ambiguous and sorts badly; rewrite that shape as ISO 8601.
function ConvertTo-IsoText {
    param([string]$Text)
    if ($Text -match '^(\d{2})/(\d{2})/(\d{4}) (\d{2}:\d{2}:\d{2})$') { return "$($Matches[3])-$($Matches[1])-$($Matches[2]) $($Matches[4])" }
    return $Text
}

function ConvertTo-SortableDate {
    param($Value)
    if ($Value) { try { return [datetime]$Value } catch { Write-Verbose "Unrecognized date '$Value'" } }
    return [datetime]::MinValue
}

# ------------------------------------------------------------------ data loading
$ExternalDataConnectors = @{
    shared_smtp = 'SMTP'; shared_sftp = 'SFTP'; shared_sftpwithssh = 'SFTP-SSH'; shared_ftp = 'FTP'; shared_gmail = 'Gmail'
    shared_dropbox = 'Dropbox'; shared_googledrive = 'Google Drive'; shared_box = 'Box'; shared_twitter = 'Twitter/X'
    shared_facebook = 'Facebook'; shared_instagram = 'Instagram'; shared_linkedin = 'LinkedIn'; shared_onedrive = 'OneDrive (consumer)'
    shared_outlook = 'Outlook.com (consumer)'; shared_googlecalendar = 'Google Calendar'; shared_googlecontacts = 'Google Contacts'
    shared_webcontents = 'HTTP with Microsoft Entra ID (preauthorized)'; shared_azureblob = 'Azure Blob Storage'
}
$WriteLikeOperation = '^(Post|Send|Create|Update|Delete|Add|Remove|Patch|Run|Set|Move|Insert|Upsert|Reply|Forward|Share|Copy|Append|Write|Approve|Cancel|Invoke|Execute)'

function Get-Inventory {
    $inv = @{}
    $envClauses = New-TypeClause @('microsoft.powerplatform/environments')
    $inv.Envs = Invoke-InventoryQuery 'Inventory: environments' $envClauses
    $inv.Groups = Invoke-InventoryQuery 'Inventory: environment groups' (New-TypeClause @('microsoft.powerplatform/environmentgroups'))
    $inv.Agents = Invoke-InventoryQuery 'Inventory: Copilot Studio agents' (New-TypeClause @('microsoft.copilotstudio/agents'))
    $inv.Apps = Invoke-InventoryQuery 'Inventory: apps' (New-TypeClause @('microsoft.powerapps/canvasapps', 'microsoft.powerapps/modeldrivenapps', 'microsoft.powerapps/codeapps', 'microsoft.powerapps/apps'))
    $inv.Flows = Invoke-InventoryQuery 'Inventory: flows' (New-TypeClause @('microsoft.powerautomate/cloudflows', 'microsoft.powerautomate/agentflows', 'microsoft.powerautomate/m365agentflows'))
    $inv.Sites = Invoke-InventoryQuery 'Inventory: Power Pages sites' (New-TypeClause @('microsoft.powerpages/sites'))
    $inv.Connectors = Invoke-InventoryQuery 'Inventory: connector catalog' ((New-TypeClause @('microsoft.powerplatformconnector/connectors')) + @([ordered]@{ '$type' = 'project'; FieldList = @('name', 'displayName = tostring(properties.displayName)', 'connectorId = tostring(properties.connectorId)', 'publisher = tostring(properties.publisher)', 'tier = tostring(properties.tier)', 'isDeprecated = tobool(properties.isDeprecated)') })) -MaxRows 20000
    $inv.EnvMgmt = Invoke-Api -Name 'EnvironmentManagement: list environments' -Uri "https://$PowerPlatformApiHost/environmentmanagement/environments?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged
    # The environment management API is the main source of each environment's Dataverse URL. Some sign-ins are refused there (403), which would switch off every
    # Dataverse check without a word, so the BAP environment list, which carries the same URL, is read as a fallback. Only the URL is taken from it.
    $inv.BapEnvs = $null
    $haveUrl = @(Get-OkRows $inv.EnvMgmt | Where-Object { Get-Prop $_ 'url' '' }).Count -gt 0
    if (-not $haveUrl -and -not $SkipLegacyApis -and -not $SkipDataverse -and $AuthMethod -ne 'Token') {
        $inv.BapEnvs = Invoke-Api -Name 'BAP: environments (Dataverse URLs)' -Uri "https://$BapApiHost/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments?api-version=2021-04-01" -Resource $BapResource -Paged
    }
    foreach ($k in @('Envs', 'Groups', 'Agents', 'Apps', 'Flows', 'Sites', 'Connectors', 'EnvMgmt')) {
        if ($inv[$k] -and $inv[$k].Ok -and $inv[$k].Truncated) { Add-Limitation 'Inventory' "The $k inventory reached its row or page cap, so counts below may be understated." }
    }
    return $inv
}

function Get-OkRows {
    param($Result)
    if ($Result -and $Result.Ok -and $null -ne $Result.Data) { return @($Result.Data) }
    return @()
}

function Merge-Environments {
    param($Inv)
    $map = @{}
    foreach ($r in (Get-OkRows $Inv.Envs)) {
        $id = ([string]$r.name).ToLower()
        $map[$id] = [pscustomobject]@{
            Id = $id; Name = (Get-Prop $r 'properties.displayName' $id); Type = (Get-Prop $r 'properties.environmentType' '')
            IsManaged = [bool](Get-Prop $r 'properties.isManaged' $false); GroupId = (Get-Prop $r 'properties.environmentGroupId' '')
            Group = (Get-Prop $r 'properties.environmentGroup' ''); Location = $r.location; CreatedAt = (Get-Prop $r 'properties.createdAt' '')
            LastModifiedAt = (Get-Prop $r 'properties.lastModifiedAt' ''); SecurityGroupId = ''; State = ''; Geo = ''; Url = ''
            DataverseId = ''; Retention = ''; Cmk = $false; Vnet = $false; ProtectionLevel = ''; AzureRegion = ''
            CreatedById = ''; CreatedByType = ''; AdminMode = ''; Apps = 0; Flows = 0; Agents = 0; Sites = 0; InMgmtApi = $false
        }
    }
    foreach ($e in (Get-OkRows $Inv.EnvMgmt)) {
        $id = ([string]$e.id).ToLower()
        if (-not $map.ContainsKey($id)) {
            $map[$id] = [pscustomobject]@{
                Id = $id; Name = $e.displayName; Type = $e.type; IsManaged = $false; GroupId = ''; Group = ''; Location = ''; CreatedAt = ''
                LastModifiedAt = ''; SecurityGroupId = ''; State = ''; Geo = ''; Url = ''; DataverseId = ''; Retention = ''; Cmk = $false
                Vnet = $false; ProtectionLevel = ''; AzureRegion = ''; CreatedById = ''; CreatedByType = ''; AdminMode = ''; Apps = 0; Flows = 0; Agents = 0; Sites = 0; InMgmtApi = $false
            }
        }
        $m = $map[$id]
        $m.InMgmtApi = $true
        if ($e.displayName) { $m.Name = $e.displayName }
        if ($e.type -and -not $m.Type) { $m.Type = $e.type }
        $m.SecurityGroupId = [string](Get-Prop $e 'securityGroupId' '')
        $m.State = [string](Get-Prop $e 'state' '')
        $m.Geo = [string](Get-Prop $e 'geo' '')
        $m.Url = [string](Get-Prop $e 'url' '')
        $m.DataverseId = [string](Get-Prop $e 'dataverseId' '')
        $m.Retention = [string](Get-Prop $e 'retentionDetails.retentionPeriod' '')
        $m.ProtectionLevel = [string](Get-Prop $e 'protectionLevel' '')
        $m.AzureRegion = [string](Get-Prop $e 'azureRegion' '')
        $m.CreatedById = [string](Get-Prop $e 'createdBy.id' '')
        $m.CreatedByType = [string](Get-Prop $e 'createdBy.type' '')
        $m.AdminMode = [string](Get-Prop $e 'adminMode' '')
        $m.Cmk = [bool](Get-Prop $e 'enterprisePolicies.encryption.id' $false)
        $m.Vnet = [bool](Get-Prop $e 'enterprisePolicies.networkInjection.id' $false)
        if (-not $m.GroupId -and (Get-Prop $e 'environmentGroupId')) { $m.GroupId = [string]$e.environmentGroupId }
        if (-not $m.CreatedAt -and (Get-Prop $e 'createdDateTime')) { $m.CreatedAt = [string]$e.createdDateTime }
    }
    # Only the Dataverse URL is taken from the BAP list (see Get-Inventory). DataverseId and the security group stay empty, because the checks that read them
    # cannot tell an environment without Dataverse from one the environment management API did not report.
    $viaBap = 0
    foreach ($b in (Get-OkRows $Inv.BapEnvs)) {
        $bid = ([string](Get-Prop $b 'name' '')).ToLower()
        $burl = [string](Get-Prop $b 'properties.linkedEnvironmentMetadata.instanceUrl' '')
        if ($bid -and $burl -and $map.ContainsKey($bid) -and -not $map[$bid].Url) { $map[$bid].Url = $burl; $viaBap++ }
    }
    if ($viaBap -gt 0) { Add-Limitation 'Dataverse' "The environment management API did not return Dataverse URLs for this sign-in, so $viaBap URL(s) were read from the BAP environment list instead. Details that only the environment management API returns, such as the security group, stay unknown." }
    return $map
}

function Get-EnvLabel {
    param($Map, $EnvId)
    if (-not $EnvId) { return '' }
    $k = ([string]$EnvId).ToLower()
    if ($Map.ContainsKey($k)) { return $Map[$k].Name }
    return [string]$EnvId
}

# ------------------------------------------------------------------ checks: tenant settings (BAP)
function Test-TenantSettings {
    if ($SkipLegacyApis) {
        Add-Finding -Id '2.3' -Title 'Tenant settings' -Status Unavailable -Detail 'Skipped (-SkipLegacyApis). No api.powerplatform.com endpoint exists for tenant settings.' -Source 'api.bap.microsoft.com'
        return
    }
    $r = Invoke-Api -Name 'BAP: list tenant settings' -Method POST -Uri "https://$BapApiHost/providers/Microsoft.BusinessAppPlatform/listtenantsettings?api-version=2020-10-01" -Resource $BapResource
    if (-not $r.Ok) { Add-Unavailable '2.3' 'Tenant settings (Power Platform admin center > Settings)' $r "$BapApiHost listtenantsettings"; return }
    $s = $r.Data
    $src = "$BapApiHost listtenantsettings (no api.powerplatform.com equivalent)"
    $all = New-Object System.Collections.ArrayList
    function Flatten($o, $prefix) {
        foreach ($p in $o.PSObject.Properties) {
            if ($p.Value -is [System.Management.Automation.PSCustomObject]) { Flatten $p.Value ($prefix + $p.Name + '.') }
            else { [void]$all.Add([pscustomobject]@{ Setting = ($prefix + $p.Name); Value = [string]$p.Value }) }
        }
    }
    Flatten $s ''
    Add-Finding -Id '2.3' -Title 'Tenant settings snapshot' -Status Info -Value "$($all.Count) settings captured" -Source $src -Evidence $all.ToArray() `
        -Detail 'Full list of tenant settings returned by the service. Compare to your documented baseline.'

    $rows = @(
        @{ Id = '2.4'; Title = 'Environment creation limited to admins'; Path = 'disableEnvironmentCreationByNonAdminUsers'; Want = $true; Default = $false; Sev = 'High'
            Rec = 'Set "Who can create production and sandbox environments" to Only specific admins in PPAC > Settings.' }
        @{ Id = '2.4'; Title = 'Trial environment creation limited to admins'; Path = 'disableTrialEnvironmentCreationByNonAdminUsers'; Want = $true; Default = $false; Sev = 'High'
            Rec = 'Restrict trial environment creation to admins to prevent unmanaged shadow environments.' }
        @{ Id = '2.4'; Title = 'Developer environment creation limited to admins'; Path = 'powerPlatform.governance.disableDeveloperEnvironmentCreationByNonAdminUsers'; Want = $true; Default = $false; Sev = 'Medium'
            Rec = 'Restrict developer environment creation if default environment routing is not used.' }
        @{ Id = '7.9'; Title = 'Power Pages site creation limited to admins'; Path = 'disablePortalsCreationByNonAdminUsers'; Want = $true; Default = $false; Sev = 'High'
            Rec = 'Restrict portal creation to admins so external-facing sites go through review.' }
        @{ Id = '7.1'; Title = 'Share with Everyone disabled for Power Apps'; Path = 'powerPlatform.powerApps.disableShareWithEveryone'; Want = $true; Default = $true; Sev = 'Critical'
            Rec = 'Keep Share with Everyone disabled (Everyone includes guests). Use security groups instead.' }
        @{ Id = '7.2'; Title = 'Sharing connections with Everyone disabled'; Path = 'powerPlatform.powerApps.DisableConnectionSharingWithEveryone'; Want = $true; Default = $false; Sev = 'High'
            Rec = 'Set DisableConnectionSharingWithEveryone to true so makers cannot share a connection tenant-wide.' }
        @{ Id = '5.7'; Title = 'Guests cannot create Power Apps'; Path = 'powerPlatform.powerApps.enableGuestsToMake'; Want = $false; Default = $false; Sev = 'High'
            Rec = 'Keep enableGuestsToMake false unless a reviewed business case exists.' }
        @{ Id = '3.6'; Title = 'Default environment routing enabled'; Path = 'powerPlatform.governance.enableDefaultEnvironmentRouting'; Want = $true; Default = $false; Sev = 'High'; Optional = $true
            Rec = 'Recommended: enable environment routing so new makers build in a personal developer environment rather than the shared default environment. It is a premium governance feature that needs Managed Environments, so each customer decides.' }
        @{ Id = '4.12'; Title = 'Desktop flow data policy management enabled'; Path = 'powerPlatform.governance.policy.enableDesktopFlowDataPolicyManagement'; Want = $true; Default = $false; Sev = 'Medium'
            Rec = 'Enable desktop flow data policy management so RPA actions fall under data policies.' }
        @{ Id = '14.3'; Title = 'Weekly admin digest enabled'; Path = 'powerPlatform.governance.disableAdminDigest'; Want = $false; Default = $false; Sev = 'Medium'; Optional = $true
            Rec = 'Recommended: keep the admin digest on so managed environment usage and recommendations reach admins. The digest is a Managed Environments feature, so each customer decides.' }
        @{ Id = '16.1'; Title = 'Model data sharing with Microsoft disabled'; Path = 'powerPlatform.modelExperimentation.enableModelDataSharing'; Want = $false; Default = $false; Sev = 'Medium'
            Rec = 'Leave Power Automate Copilot data sharing off unless approved by privacy and legal.' }
        @{ Id = '8.4'; Title = 'Flow run resubmission by other users restricted'; Path = 'powerPlatform.powerAutomate.disableFlowRunResubmission'; Want = $true; Default = $true; Sev = 'Medium'; Optional = $true
            Detail = 'When resubmission is allowed, users can resubmit other users'' runs of flows that start with an instant trigger, and a resubmitted run might use the data of the original run. Users can always resubmit their own runs. This reads disableFlowRunResubmission, which Microsoft documents as the Power Automate flow run resubmission tenant setting; true (the default) blocks it.'
            Rec = 'Recommended: keep flow run resubmission blocked unless people need to resubmit other users'' runs, because a resubmission can use data from the original run (PPAC > Settings > Tenant settings > Power Automate flow run resubmission). Each customer decides.' }
        @{ Id = '15.1'; Title = 'Add-on capacity allocation limited to admins'; Path = 'disableCapacityAllocationByEnvironmentAdmins'; Want = $true; Default = $false; Sev = 'Low'; Optional = $true
            Detail = 'This reads disableCapacityAllocationByEnvironmentAdmins, which matches the Add-on capacity assignments tenant setting. When it is true, only specific admins (Power Platform administrators and Dynamics 365 administrators) can allocate purchased add-on capacity to an environment. Dataverse storage add-ons are not allocated to environments, so this setting does not affect them.'
            Rec = 'Recommended: restrict who can allocate add-on capacity to Only specific admins, so purchased capacity such as AI Builder credits, app passes and portal page views is assigned on purpose (PPAC > Settings > Tenant settings > Add-on capacity assignments). Each customer decides.' }
    )
    foreach ($row in $rows) {
        $v = Get-Prop $s $row.Path $null
        $explicit = ($null -ne $v)
        if (-not $explicit) { $v = $row.Default }
        $ok = ([bool]$v -eq [bool]$row.Want)
        $st = if ($ok) { 'Pass' } elseif ($row.Optional) { 'Info' } else { 'Fail' }
        $val = "$($row.Path) = $v" + $(if (-not $explicit) { ' (not returned; service default)' } else { '' })
        Add-Finding -Id $row.Id -Title $row.Title -Status $st -Value $val -Severity $row.Sev -Source $src -Recommendation $(if (-not $ok) { $row.Rec } else { '' }) -Detail $(if ($row.ContainsKey('Detail')) { $row.Detail } else { '' })
    }
}

function Test-TenantIsolation {
    if ($SkipLegacyApis -or -not $script:Auth.TenantGuid) { return }
    $uri = "https://$BapApiHost/providers/PowerPlatform.Governance/v1/tenants/$($script:Auth.TenantGuid)/tenantIsolationPolicy?api-version=2020-06-01"
    $r = Invoke-Api -Name 'BAP: tenant isolation policy' -Uri $uri -Resource $BapResource
    $src = "$BapApiHost tenantIsolationPolicy (best effort; no api.powerplatform.com equivalent)"
    if ($r.Ok) {
        $props = Get-Prop $r.Data 'properties' $r.Data
        $state = Get-Prop $props 'isDisabled' $null
        $allowed = @(Get-Prop $props 'allowedTenants' @())
        if ($null -ne $state -and -not [bool]$state) {
            Add-Finding -Id '2.5' -Title 'Tenant isolation enabled' -Status Pass -Value "Enabled; $($allowed.Count) allowed tenant rule(s)" -Source $src -Evidence $allowed
        }
        elseif ($null -ne $state) {
            Add-Finding -Id '2.5' -Title 'Tenant isolation enabled' -Status Fail -Value 'Tenant isolation is off' -Source $src `
                -Recommendation 'Turn on tenant isolation and allow-list only required tenants (PPAC > Security > Identity and access).'
        }
        else {
            Add-Finding -Id '2.5' -Title 'Tenant isolation' -Status Info -Value 'Policy returned but state could not be interpreted' -Source $src -Evidence @($r.Data)
        }
    }
    else { Add-Unavailable '2.5' 'Tenant isolation' $r $src }

    $c = Invoke-Api -Name 'Governance: cross-tenant connection reports' -Uri "https://$PowerPlatformApiHost/governance/crossTenantConnectionReports?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged
    if ($c.Ok) {
        $reports = @($c.Data)
        if ($reports.Count -eq 0) {
            Add-Finding -Id '2.5' -Title 'Cross-tenant connection report' -Status Info -Value 'No reports generated yet' -Source 'api.powerplatform.com governance/crossTenantConnectionReports' `
                -Recommendation 'Generate a cross-tenant connection report (POST governance/crossTenantConnectionReports) to see inbound/outbound tenants.'
        }
        else {
            $latest = $reports | Sort-Object { [datetime](Get-Prop $_ 'requestDate' '1970-01-01') } -Descending | Select-Object -First 1
            $conns = @(Get-Prop $latest 'connections' @())
            $ev = $conns | ForEach-Object { [pscustomobject]@{ Direction = $_.connectionType; TenantId = $_.tenantId } }
            $st = if ($conns.Count -gt 0) { 'Warning' } else { 'Pass' }
            Add-Finding -Id '2.5' -Title 'Cross-tenant connections observed' -Status $st -Value "$($conns.Count) cross-tenant connection(s) in latest report ($($latest.startDate) to $($latest.endDate))" `
                -Source 'api.powerplatform.com governance/crossTenantConnectionReports' -Evidence $ev `
                -Recommendation 'Review each tenant; if not required, enable tenant isolation and block it.'
        }
    }
    else { Add-Unavailable '2.5' 'Cross-tenant connection reports' $c 'api.powerplatform.com governance/crossTenantConnectionReports' }
}

function Test-AdvisorRecommendations {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    Write-StepNote 'Advisor: reading recommendations. This can take several minutes in a large tenant or when the service throttles requests; the script is still working.'
    $r = Invoke-Api -Name 'Analytics: advisor recommendations' -Uri "https://$PowerPlatformApiHost/analytics/advisorRecommendations?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged -Activity 'Advisor: recommendations'
    $src = 'api.powerplatform.com analytics/advisorRecommendations (PPAC Actions page)'
    $names = @{}
    Write-StepNote 'Advisor: reading scenario names...'
    $sc = Invoke-Api -Name 'Analytics: advisor scenarios' -Uri "https://$PowerPlatformApiHost/analytics/advisorRecommendations/scenarios?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged -Activity 'Advisor: scenario names'
    if ($sc.Ok) { foreach ($x in @($sc.Data)) { $names[[string](Get-Prop $x 'scenario' '')] = [string](Get-Prop $x 'scenarioName' '') } }
    else { Write-StepNote "Advisor: scenario names could not be read ($(Format-ApiStatus $sc)); scenario IDs are used instead." }
    if (-not $r.Ok) {
        $denied = if ($r.Status -eq 401 -or $r.Status -eq 403) { ' Access was denied; the signed-in account needs the Power Platform Administrator role.' } else { '' }
        Write-StepNote "Advisor: the recommendations call failed ($(Format-ApiStatus $r)).$denied The Advisor findings will be Not verified and the run continues."
        Add-Unavailable '2.6' 'Advisor (actions page) recommendations' $r $src; return
    }
    $recs = @($r.Data)
    if ($r.Truncated) { Write-StepNote "Advisor: the recommendation list was cut short after $($recs.Count) item(s), so later recommendations are not included." }
    if ($recs.Count -eq 0) {
        Write-StepNote "Advisor: no active recommendations (checked in $(Format-Elapsed $timer.Elapsed))."
        Add-Finding -Id '2.6' -Title 'Advisor recommendations' -Status Pass -Value 'No active recommendations' -Source $src; return
    }
    Write-StepNote "Advisor: found $($recs.Count) recommendation(s); reading the resources behind each one..."
    $index = 0; $read = 0; $failed = 0
    foreach ($rec in $recs) {
        $index++
        $count = [int](Get-Prop $rec 'details.resourceCount' 0)
        $scen = [string](Get-Prop $rec 'scenario' 'unknown')
        $raw = @()
        if ($count -gt 0) {
            $where = "Advisor: recommendation $index of $($recs.Count) ($(ConvertTo-ConsoleText $(if ($names[$scen]) { $names[$scen] } else { $scen })))"
            Write-StepNote "${where}: reading $count resource(s); $read read so far, $(Format-Elapsed $timer.Elapsed) elapsed..."
            $res = Invoke-Api -Name "Analytics: resources for $scen" -Uri "https://$PowerPlatformApiHost/analytics/advisorRecommendations/$([uri]::EscapeDataString($scen))/resources?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged -Activity $where
            if ($res.Ok) {
                $raw = @($res.Data)
                $read += $raw.Count
                if ($res.Truncated) { Write-StepNote "${where}: the resource list was cut short after $($raw.Count) resource(s), so it is incomplete." }
            }
            else {
                $failed++
                Write-StepNote "${where}: the resource call failed ($(Format-ApiStatus $res)); this recommendation is reported without its resource list and the run continues."
            }
        }
        $script:AdvisorData[$scen] = [pscustomobject]@{ Scenario = $scen; Name = [string]$names[$scen]; Count = $count; Resources = $raw }
        $ev = @($raw | Select-Object -First $EvidenceRowLimit | ForEach-Object {
                [pscustomobject]@{ Resource = $_.resourceName; Type = $_.resourceType; Environment = $_.environmentName; Owner = $_.resourceOwner; Users30d = $_.resourceUsage; LastAccessed = $_.lastAccessedDate; LastModified = $_.lastModifiedDate; ActionStatus = $_.resourceActionStatus }
            })
        $title = if ($names[$scen]) { $names[$scen] } else { $scen }
        $st = if ($count -gt 0) { 'Warning' } else { 'Pass' }
        $refreshed = Format-IsoDate (Get-Prop $rec 'details.lastRefreshedTimestamp' '')
        Add-Finding -Id '2.6' -Title "Advisor recommendation: $title" -Status $st -Value "$count resource(s); last refreshed $(if ($refreshed) { $refreshed } else { 'n/a' })" `
            -Source $src -Evidence $ev -Recommendation $(if ($count -gt 0) { 'Open the Actions page in PPAC and remediate the listed resources (managed environments only).' } else { '' })
    }
    Write-StepNote "Advisor: collected $read resource(s) across $($recs.Count) recommendation(s) in $(Format-Elapsed $timer.Elapsed)$(if ($failed) { "; $failed resource call(s) failed" })."
}
function Test-Environments {
    param($EnvMap, $Inv)
    $src = 'api.powerplatform.com resourcequery + environmentmanagement'
    $envs = @($EnvMap.Values)
    if ($envs.Count -eq 0) { Add-Unavailable '3.2' 'Environment inventory' $Inv.Envs $src; return }

    foreach ($a in (Get-OkRows $Inv.Apps)) { $k = ([string](Get-Prop $a 'properties.environmentId' '')).ToLower(); if ($EnvMap.ContainsKey($k)) { $EnvMap[$k].Apps++ } }
    foreach ($a in (Get-OkRows $Inv.Flows)) { $k = ([string](Get-Prop $a 'properties.environmentId' '')).ToLower(); if ($EnvMap.ContainsKey($k)) { $EnvMap[$k].Flows++ } }
    foreach ($a in (Get-OkRows $Inv.Agents)) { $k = ([string](Get-Prop $a 'properties.environmentId' '')).ToLower(); if ($EnvMap.ContainsKey($k)) { $EnvMap[$k].Agents++ } }
    foreach ($a in (Get-OkRows $Inv.Sites)) { $k = ([string](Get-Prop $a 'properties.environmentId' '')).ToLower(); if ($EnvMap.ContainsKey($k)) { $EnvMap[$k].Sites++ } }

    $evAll = $envs | Sort-Object Type, Name | ForEach-Object {
        [pscustomobject]@{ Environment = $_.Name; Id = $_.Id; Type = $_.Type; Managed = $_.IsManaged; Group = $_.Group; SecurityGroup = $(if ($_.SecurityGroupId) { 'Yes' } else { 'No' })
            State = $_.State; Geo = $_.Geo; Retention = $_.Retention; Apps = $_.Apps; Flows = $_.Flows; Agents = $_.Agents; Sites = $_.Sites; Created = $_.CreatedAt }
    }
    $byType = ($envs | Group-Object Type | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '
    Add-Finding -Id '3.2' -Title 'Environment inventory' -Status Info -Value "$($envs.Count) environments ($byType)" -Source $src -Evidence $evAll
    $script:Kpi['Environments'] = $envs.Count

    # 3.1 default environment
    $def = @($envs | Where-Object { $_.Type -eq 'Default' })
    if ($def.Count -gt 0) {
        $d = $def[0]
        $assets = $d.Apps + $d.Flows + $d.Agents + $d.Sites
        $st = if ($assets -gt $DefaultEnvironmentAssetWarnThreshold) { 'Warning' } elseif (-not $d.IsManaged) { 'Info' } else { 'Pass' }
        $rec = ''
        if ($assets -gt $DefaultEnvironmentAssetWarnThreshold) {
            $rec = 'Move business-critical apps, flows and agents out of the default environment into governed environments.'
            if (-not $d.IsManaged) { $rec += ' Managed Environments on the default environment is also recommended; each customer decides.' }
        }
        elseif (-not $d.IsManaged) { $rec = 'Recommended: consider Managed Environments on the default environment, then apply sharing limits, a restrictive data policy and maker welcome content. How far to roll it out is each customer''s decision.' }
        Add-Finding -Id '3.1' -Title 'Default environment hardening' -Status $st -Severity 'Critical' -Source $src -Recommendation $rec `
            -Value "Managed=$($d.IsManaged); name='$($d.Name)'; apps=$($d.Apps), flows=$($d.Flows), agents=$($d.Agents), sites=$($d.Sites) (warn above $DefaultEnvironmentAssetWarnThreshold)"
        if ($d.Name -match '\(default\)$') {
            Add-Finding -Id '3.1' -Title 'Default environment renamed to state its purpose' -Status Warning -Severity 'Medium' -Source $src `
                -Value "Name is still '$($d.Name)'" -Recommendation 'Rename to something like "Personal Productivity" to communicate intent.'
        }
    }
    else { Add-Finding -Id '3.1' -Title 'Default environment hardening' -Status Unavailable -Detail 'Default environment not found in inventory.' -Source $src }

    # 3.4 managed coverage (Dataverse for Teams environments are deprecated and not eligible, so they are listed but not counted)
    $teamsEnvs = @($envs | Where-Object { $_.Type -eq 'Teams' })
    $eligible = @($envs | Where-Object { $_.Type -ne 'Teams' })
    $managed = @($eligible | Where-Object { $_.IsManaged })
    $pct = if ($eligible.Count -gt 0) { [math]::Round(100 * $managed.Count / $eligible.Count, 0) } else { 0 }
    $script:Kpi['Managed environments %'] = $pct
    $unmanagedProd = @($eligible | Where-Object { -not $_.IsManaged -and $_.Type -in @('Production', 'Default') })
    $unmanagedOther = @($eligible | Where-Object { -not $_.IsManaged -and $_.Type -notin @('Production', 'Default') })
    # Managed Environments is a recommendation: each customer decides how far to roll it out, so coverage is informational and not scored.
    $st = 'Info'
    $ev = @(($unmanagedProd + $unmanagedOther) | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; Id = $_.Id } })
    $teamsNote = if ($teamsEnvs.Count -gt 0) { "; $($teamsEnvs.Count) Dataverse for Teams environment(s) not counted (deprecated)" } else { '' }
    Add-Finding -Id '3.4' -Title 'Managed Environments coverage' -Status $st -Severity 'Low' -Source $src -Evidence $ev `
        -Value "$($managed.Count) of $($eligible.Count) managed ($pct%); unmanaged production/default: $($unmanagedProd.Count); unmanaged other: $($unmanagedOther.Count)$teamsNote" `
        -Recommendation $(if ($unmanagedProd.Count + $unmanagedOther.Count -gt 0) { 'Recommended: consider Managed Environments for production, default and other environments that hold business-critical assets. How far to roll it out is each customer''s decision (PPAC > Security > Overview > Turn on environment management).' } else { '' })

    # 3.5 developer environment deprecation
    $devUnmanaged = @($envs | Where-Object { $_.Type -eq 'Developer' -and -not $_.IsManaged })
    $days = [int][math]::Floor(($DeveloperEnvironmentDeadline.Date - (Get-Date).Date).TotalDays)
    $when = if ($days -ge 0) { "$days days from today" } else { "passed $([math]::Abs($days)) days ago" }
    if ($devUnmanaged.Count -gt 0) {
        Add-Finding -Id '3.5' -Title 'Unmanaged developer environments (deprecation)' -Status Fail -Severity 'Critical' -Source $src `
            -Value "$($devUnmanaged.Count) unmanaged developer environment(s); Microsoft documents a $($DeveloperEnvironmentDeadline.ToString('d MMM yyyy')) deadline ($when)" `
            -Evidence @($devUnmanaged | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Id = $_.Id; Created = $_.CreatedAt } }) `
            -Recommendation 'Enable Managed Environments on developer environments you want to keep, or delete them. Confirm the latest date on Microsoft Learn (Managed environments overview).'
    }
    else {
        $devAll = @($envs | Where-Object { $_.Type -eq 'Developer' })
        Add-Finding -Id '3.5' -Title 'Unmanaged developer environments (deprecation)' -Status Pass -Value "$($devAll.Count) developer environment(s); none unmanaged" -Source $src
    }

    # 3.7 environment groups
    $groups = @(Get-OkRows $Inv.Groups)
    $inGroup = @($envs | Where-Object { $_.GroupId })
    $st = if ($groups.Count -eq 0) { 'Warning' } else { 'Info' }
    Add-Finding -Id '3.7' -Title 'Environment groups' -Status $st -Source $src `
        -Value "$($groups.Count) group(s); $($inGroup.Count) of $($envs.Count) environments assigned" `
        -Evidence @($groups | ForEach-Object { [pscustomobject]@{ Group = (Get-Prop $_ 'properties.displayName' $_.name); Id = $_.name; Description = (Get-Prop $_ 'properties.description' '') } }) `
        -Recommendation $(if ($groups.Count -eq 0) { 'Create environment groups per governance zone so sharing, solution-checker and maker-credential rules apply at scale.' } else { '' })
    $script:Kpi['Environments in a group %'] = [math]::Round(100 * $inGroup.Count / $envs.Count, 0)

    # 3.8 security groups
    $needSg = @($envs | Where-Object { $_.DataverseId -and $_.Type -in @('Production', 'Sandbox') -and -not $_.SecurityGroupId })
    $nonSgOther = @($envs | Where-Object { $_.DataverseId -and $_.Type -eq 'Trial' -and -not $_.SecurityGroupId })
    $withMgmt = @($envs | Where-Object { $_.InMgmtApi })
    if ($withMgmt.Count -gt 0) {
        $st = if ($needSg.Count -gt 0) { 'Fail' } elseif ($nonSgOther.Count -gt 0) { 'Warning' } else { 'Pass' }
        Add-Finding -Id '3.8' -Title 'Dataverse environments restricted to a security group' -Status $st -Source $src `
            -Value "Production/sandbox without security group: $($needSg.Count); trial without: $($nonSgOther.Count) (developer environments are not counted: they are for one person, and Microsoft's security group guidance covers other environment types)" `
            -Evidence @(($needSg + $nonSgOther) | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; Id = $_.Id } }) `
            -Recommendation $(if ($st -ne 'Pass') { 'Associate an Entra security group with each Dataverse environment so only licensed, intended users can enter.' } else { '' })
    }
    else { Add-Unavailable '3.8' 'Environment security groups' $Inv.EnvMgmt $src }

    # 3.9 lifecycle
    $empty = @($envs | Where-Object { $_.Type -in @('Production', 'Sandbox', 'Trial') -and ($_.Apps + $_.Flows + $_.Agents + $_.Sites) -eq 0 -and (Get-DaysSince $_.CreatedAt) -gt 90 })
    $trial = @($envs | Where-Object { $_.Type -eq 'Trial' })
    $badState = @($envs | Where-Object { $_.State -and $_.State -notin @('Ready', 'Succeeded', 'Enabled') })
    $st = if ($empty.Count -gt 0 -or $badState.Count -gt 0) { 'Warning' } else { 'Pass' }
    Add-Finding -Id '3.9' -Title 'Environment lifecycle (empty, trial, unhealthy)' -Status $st -Source $src `
        -Value "Empty production/sandbox/trial environments older than 90 days: $($empty.Count); trial environments: $($trial.Count); environments not Ready: $($badState.Count)" `
        -Evidence @(($empty + $badState) | Select-Object -Unique | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; State = $_.State; Created = $_.CreatedAt } }) `
        -Recommendation $(if ($st -ne 'Pass') { 'Retire environments with no apps, flows or agents and investigate environments that are not Ready.' } else { '' })

    # 3.9 standard trial environments are disabled and deleted after 30 days and cannot be backed up, so anything built there is on borrowed time.
    $trialWithAssets = @($trial | Where-Object { ($_.Apps + $_.Flows + $_.Agents + $_.Sites) -gt 0 })
    $trialValue = if ($trial.Count -eq 0) { 'No trial environments' } else { "$($trialWithAssets.Count) of $($trial.Count) trial environment(s) hold apps, flows, agents or Power Pages sites" }
    Add-Finding -Id '3.9' -Title 'Assets in trial environments' -Status $(if ($trialWithAssets.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'Medium' -Source $src `
        -Value $trialValue `
        -Evidence @($trialWithAssets | Sort-Object Name | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; Created = $_.CreatedAt; DaysSinceCreated = (Get-DaysSince $_.CreatedAt); Apps = $_.Apps; Flows = $_.Flows; Agents = $_.Agents; Sites = $_.Sites } }) `
        -Detail 'Microsoft documents that a trial (standard) environment is disabled and deleted after 30 days (one 30-day extension is allowed), that trials cannot be backed up, restored or copied, and that converting one to production keeps it. Trial (subscription-based) environments follow their subscription instead and are not counted here.' `
        -Recommendation $(if ($trialWithAssets.Count -gt 0) { 'Convert a trial environment that holds work you want to keep to production, or export its apps and flows to a governed environment, before the trial ends. Delete the ones nobody needs.' } else { '' })

    # 6.8 CMK / VNet
    $cmk = @($envs | Where-Object { $_.Cmk }); $vnet = @($envs | Where-Object { $_.Vnet })
    if ($withMgmt.Count -gt 0) {
        Add-Finding -Id '6.8' -Title 'Customer-managed key linked environments' -Status Info -Source $src `
            -Value "$($cmk.Count) of $($envs.Count) environments have an encryption enterprise policy linked" `
            -Recommendation 'If regulated data requires CMK, confirm it covers Copilot Studio data and that key recovery is tested.'
        Add-Finding -Id '6.7' -Title 'Virtual network (network injection) linked environments' -Status Info -Source $src `
            -Value "$($vnet.Count) of $($envs.Count) environments have a network injection enterprise policy linked"
    }

    # 6.9 backup retention
    $prod = @($envs | Where-Object { $_.Type -eq 'Production' -and $_.Retention })
    if ($prod.Count -gt 0) {
        $short = @($prod | Where-Object { $_.Retention -eq 'P7D' })
        $st = if ($short.Count -gt 0) { 'Warning' } else { 'Pass' }
        Add-Finding -Id '6.9' -Title 'Production backup retention' -Status $st -Source $src `
            -Value "$($short.Count) of $($prod.Count) production environments use the 7-day default retention (P7D)" `
            -Evidence @($prod | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Retention = $_.Retention } }) `
            -Recommendation $(if ($st -ne 'Pass') { 'Extend backup retention (up to 28 days in managed environments) for production and take manual backups before changes.' } else { '' })
    }

    # 16.1 residency
    $geo = $envs | Where-Object { $_.Geo -or $_.Location } | Group-Object { if ($_.Geo) { $_.Geo } else { $_.Location } } | Sort-Object Name
    Add-Finding -Id '16.1' -Title 'Environment geography distribution' -Status Info -Source $src -Value (($geo | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', ') `
        -Recommendation 'Confirm every geography is approved for the data it holds and review cross-geo generative AI data movement.'
}

# Copilot and AI feature settings of the environment management settings call, named as on the Microsoft Learn API page. The properties that other checks read are not repeated here.
$script:AiFeatureProperties = @(
    @{ Product = 'Power Apps'; Names = @('powerApps_ChartVisualization', 'powerApps_CopilotChat', 'powerApps_EnableFormInsights', 'powerApps_FormPredictAutomatic', 'powerApps_FormPredictSmartPaste', 'powerApps_NLSearch') }
    @{ Product = 'Dynamics 365 Customer Service'; Names = @('d365CustomerService_AIAgents', 'd365CustomerService_Copilot') }
    @{ Product = 'Power Pages'; Names = @('powerPages_AllowIntelligentFormsCopilotForSites', 'powerPages_AllowListSummaryCopilotForSites', 'powerPages_AllowMakerCopilotsForExistingSites', 'powerPages_AllowMakerCopilotsForNewSites', 'powerPages_AllowProDevCopilotsForEnvironment', 'powerPages_AllowProDevCopilotsForSites', 'powerPages_AllowSearchSummaryCopilotForSites', 'powerPages_AllowSiteCopilotForSites', 'powerPages_AllowSummarizationAPICopilotForSites') }
)

# One row per AI feature setting that the service returned for the environment. Booleans show as On or Off; the Power Pages values are strings that Learn does not list, so they show as returned.
function Get-AiFeatureSettingRow {
    param($Environment, $Settings)
    foreach ($g in $script:AiFeatureProperties) {
        foreach ($n in $g.Names) {
            $v = Get-Prop $Settings $n $null
            if ($null -eq $v -or ([string]$v).Trim() -eq '') { continue }
            $shown = if ($v -is [bool]) { if ($v) { 'On' } else { 'Off' } } else { ([string]$v).Trim() }
            if ($shown.Length -gt 120) { $shown = $shown.Substring(0, 120) + '...' }
            [pscustomobject]@{ EnvironmentId = $Environment.Id; Environment = $Environment.Name; Type = $Environment.Type; Product = $g.Product; Setting = $n; Value = $shown }
        }
    }
}

function Test-EnvironmentSettings {
    param($EnvMap)
    $allDv = @($EnvMap.Values | Where-Object { $_.DataverseId })
    $targets = @($allDv | Select-Object -First $MaxEnvironmentSettingsCalls)
    if ($targets.Count -eq 0) { return }
    $aiRows = New-Object System.Collections.ArrayList
    if ($allDv.Count -gt $targets.Count) {
        Add-Limitation 'Environment settings' "Settings were read for $($targets.Count) of $($allDv.Count) Dataverse environments (-MaxEnvironmentSettingsCalls $MaxEnvironmentSettingsCalls)."
        $script:StepConfidence = 'Sample'
    }
    $rows = New-Object System.Collections.ArrayList
    $sasRows = New-Object System.Collections.ArrayList
    $failures = 0
    foreach ($e in $targets) {
        $r = Invoke-Api -Name "EnvironmentManagement: settings ($($e.Name))" -Uri "https://$PowerPlatformApiHost/environmentmanagement/environments/$($e.Id)/settings?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost"
        if (-not $r.Ok) { $failures++; continue }
        $s = @(Get-Prop $r.Data 'objectResult' @())
        if ($s.Count -eq 0) { $s = @($r.Data) }
        $x = $s[0]
        foreach ($ai in @(Get-AiFeatureSettingRow $e $x)) { [void]$aiRows.Add($ai) }
        Add-EnvFact $e.Id 'ConvAudit' (Get-Prop $x 'copilotStudio_ConversationAuditLoggingEnabled' $null)
        $sasRule = Get-Prop $x 'enableIpBasedStorageAccessSignatureRule' $null
        $sasLog = Get-Prop $x 'loggingEnabledForIpBasedStorageAccessSignature' $null
        $sasRanges = Get-Prop $x 'allowedIpRangeForStorageAccessSignatures' $null
        [void]$sasRows.Add([pscustomobject]@{
                Environment = $e.Name; Type = $e.Type
                SasIpRule = $(if ($null -eq $sasRule) { 'Not reported' } elseif ([bool]$sasRule) { 'On' } else { 'Off' })
                Mode = $(if ($null -eq (Get-Prop $x 'ipBasedStorageAccessSignatureMode' $null)) { 'Not reported' } else { [string](Get-Prop $x 'ipBasedStorageAccessSignatureMode' '') })
                SasIpRanges = $(if ([string]::IsNullOrWhiteSpace([string]$sasRanges)) { 0 } else { @(([string]$sasRanges) -split ',' | Where-Object { $_.Trim() }).Count })
                SasLogging = $(if ($null -eq $sasLog) { 'Not reported' } elseif ([bool]$sasLog) { 'On' } else { 'Off' })
            })
        [void]$rows.Add([pscustomobject]@{
                Environment = $e.Name; Type = $e.Type; Id = $e.Id
                ConversationAuditLogging = Get-Prop $x 'copilotStudio_ConversationAuditLoggingEnabled' $null
                ConnectedAgents = Get-Prop $x 'copilotStudio_ConnectedAgents' $null
                CodeInterpreter = Get-Prop $x 'copilotStudio_CodeInterpreter' $null
                ComputerUseCredentialsAllowed = Get-Prop $x 'copilotStudio_ComputerUseCredentialsAllowed' $null
                ComputerUseSharedMachines = Get-Prop $x 'copilotStudio_ComputerUseSharedMachines' $null
                AllowCodeApps = Get-Prop $x 'powerApps_AllowCodeApps' $null
                PagesNonProdPublicSites = Get-Prop $x 'powerPages_AllowNonProdPublicSites' $null
            })
    }
    $src = 'api.powerplatform.com environmentmanagement/environments/{id}/settings'
    if ($failures -gt 0) { Add-Limitation 'Environment settings' "$failures of $($targets.Count) environment settings calls failed, so those environments are not assessed for audit logging, computer use, code apps or AI feature settings." }
    if ($rows.Count -eq 0) {
        Add-Finding -Id '14.1' -Title 'Environment management settings' -Status Unavailable -Detail "Settings call failed for all $($targets.Count) environments (see API log)." -Source $src
        return
    }
    $note = if ($failures -gt 0) { " ($failures environment(s) not readable)" } else { '' }
    $off = @($rows | Where-Object { $null -ne $_.ConversationAuditLogging -and -not [bool]$_.ConversationAuditLogging })
    $known = @($rows | Where-Object { $null -ne $_.ConversationAuditLogging })
    if ($known.Count -gt 0) {
        $offProd = @($off | Where-Object { $_.Type -in @('Production', 'Default', 'Sandbox') })
        $st = if ($offProd.Count -gt 0) { 'Fail' } elseif ($off.Count -gt 0) { 'Warning' } else { 'Pass' }
        Add-Finding -Id '14.1' -Title 'Copilot Studio conversation audit logging enabled' -Status $st -Severity 'Critical' -Source $src `
            -Value "Disabled in $($off.Count) of $($known.Count) environments$note" -Evidence @($off) `
            -Recommendation $(if ($st -ne 'Pass') { 'Enable conversation audit logging (environment management settings) so agent conversations reach Purview audit.' } else { '' })
    }
    $cu = @($rows | Where-Object { $_.ComputerUseCredentialsAllowed -eq $true -or $_.ComputerUseSharedMachines -eq $true })
    if (@($rows | Where-Object { $null -ne $_.ComputerUseCredentialsAllowed -or $null -ne $_.ComputerUseSharedMachines }).Count -gt 0) {
        Add-Finding -Id '11.2' -Title 'Computer use: stored credentials or shared machines allowed' -Status $(if ($cu.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'High' -Source $src `
            -AlsoCovers @('5.10') -Value "$($cu.Count) environment(s) allow computer-use credentials or shared machines" -Evidence @($cu) `
            -Recommendation $(if ($cu.Count -gt 0) { 'Disable computer-use credential and shared-machine settings unless a reviewed scenario needs them.' } else { '' })
    }
    $ci = @($rows | Where-Object { $_.CodeInterpreter -eq $true })
    $ca = @($rows | Where-Object { $_.ConnectedAgents -eq $true })
    Add-Finding -Id '11.8' -Title 'Connected agents and code interpreter settings' -Status Info -Source $src `
        -Value "Connected agents enabled in $($ca.Count) environment(s); code interpreter enabled in $($ci.Count)$note" -Evidence @($rows) `
        -Recommendation 'Enable agent-to-agent calls and code execution only in environments where the permission boundaries have been reviewed.'
    $cd = @($rows | Where-Object { $_.AllowCodeApps -eq $true })
    if (@($rows | Where-Object { $null -ne $_.AllowCodeApps }).Count -gt 0) {
        Add-Finding -Id '7.5' -Title 'Code apps allowed in environments' -Status Info -Source $src -Value "$($cd.Count) environment(s) allow code apps" `
            -Recommendation 'Allow code apps only in governed environments with a review process for custom code.'
    }
    if ($aiRows.Count -gt 0) {
        $aiEnvCount = @($aiRows | ForEach-Object { $_.EnvironmentId } | Select-Object -Unique).Count
        $paOn = @($aiRows | Where-Object { $_.Product -eq 'Power Apps' -and $_.Value -eq 'On' } | ForEach-Object { $_.EnvironmentId } | Select-Object -Unique).Count
        $csOn = @($aiRows | Where-Object { $_.Product -eq 'Dynamics 365 Customer Service' -and $_.Value -eq 'On' } | ForEach-Object { $_.EnvironmentId } | Select-Object -Unique).Count
        $ppSet = @($aiRows | Where-Object { $_.Product -eq 'Power Pages' } | ForEach-Object { $_.EnvironmentId } | Select-Object -Unique).Count
        Add-Finding -Id '9.6' -Title 'AI feature settings in environments (Power Apps, Dynamics 365 Customer Service, Power Pages)' -Status Info -Source $src `
            -Value "$aiEnvCount environment(s) returned AI feature settings: Power Apps features are on in $paOn, Dynamics 365 Customer Service Copilot or AI agents are on in $csOn, Power Pages Copilot settings were returned for $ppSet$note" `
            -Evidence @($aiRows | Sort-Object Environment, Product, Setting | Select-Object Environment, Type, Product, Setting, Value) `
            -Detail 'Read from the environment management settings call of the Power Platform API (preview), the same call as the audit logging and computer use checks. Setting names are the API property names. On and Off are the Boolean values returned; the Power Pages values are strings that Microsoft Learn does not list, so they are shown as returned. A setting the service does not return for an environment is not listed. This is an inventory with no pass or fail, because each customer decides which AI features to turn on.' `
            -Recommendation 'Recommended: confirm that each AI feature is on or off on purpose for the data in that environment, and manage them by environment or environment group in the Copilot hub settings of the Power Platform admin center.'
    }
    else { Add-Limitation 'Environment settings' "None of the $($rows.Count) environments whose settings were read returned a Power Apps, Dynamics 365 Customer Service or Power Pages AI feature setting, so those settings are not listed." }
    $pp = @($rows | Where-Object { "$($_.PagesNonProdPublicSites)" -match '^(true|enabled|allow)' })
    if (@($rows | Where-Object { $null -ne $_.PagesNonProdPublicSites }).Count -gt 0) {
        Add-Finding -Id '7.9' -Title 'Public non-production Power Pages sites allowed' -Status $(if ($pp.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src `
            -Value "$($pp.Count) environment(s) allow public non-production sites" -Evidence @($pp) `
            -Recommendation $(if ($pp.Count -gt 0) { 'Disallow public non-production sites to reduce unreviewed exposure.' } else { '' })
    }

    # Storage Shared Access Signature (SAS) IP rule and call logging. Both are optional hardening, so the result is Pass when production is covered and Info otherwise.
    $sasKnown = @($sasRows | Where-Object { $_.SasIpRule -ne 'Not reported' })
    $sasProd = @($sasKnown | Where-Object Type -eq 'Production')
    if ($sasKnown.Count -gt 0) {
        $sasOn = @($sasProd | Where-Object SasIpRule -eq 'On')
        $sasAllOn = @($sasKnown | Where-Object SasIpRule -eq 'On')
        $st = if ($sasProd.Count -gt 0 -and $sasOn.Count -eq $sasProd.Count) { 'Pass' } else { 'Info' }
        $val = if ($sasProd.Count -eq 0) { "No production environment among the $($sasKnown.Count) that reported the setting; the SAS IP rule is on in $($sasAllOn.Count)" }
        else { "The SAS IP rule is on in $($sasOn.Count) of $($sasProd.Count) production environment(s) and in $($sasAllOn.Count) of $($sasKnown.Count) environments overall" }
        Add-Finding -Id '6.6' -Title 'Storage Shared Access Signature (SAS) IP rule on production environments' -Status $st -Severity 'Low' -Source $src -Value "$val$note" `
            -Evidence @($sasKnown | Select-Object Environment, Type, SasIpRule, Mode, SasIpRanges) `
            -Detail 'This is optional and each customer decides. The rule limits which IP addresses can use the enterprise SAS tokens that Dataverse, Power Automate, custom connectors and Power Apps hand out. Mode is the number the service returns for the option chosen (IP binding, IP firewall, both, or either); Microsoft documents the four options but not the numbers, so it is shown as returned. IP binding does not work behind NAT, proxy pools or reverse proxies, and the firewall options need both IPv4 and IPv6 ranges.' `
            -Recommendation $(if ($st -ne 'Pass' -and $sasProd.Count -gt 0) { 'Recommended: consider the Storage SAS IP rule for production environments that hold sensitive data. Allow *.api.powerplatformusercontent.com first, prefer the IP firewall options when users sit behind NAT or proxies, and test in a non-production environment (PPAC > environment > Settings > Product > Privacy + Security).' } else { '' })
    }
    $logKnown = @($sasRows | Where-Object { $_.SasLogging -ne 'Not reported' })
    if ($logKnown.Count -gt 0) {
        $logProd = @($logKnown | Where-Object Type -eq 'Production')
        $logOn = @($logProd | Where-Object SasLogging -eq 'On')
        $logAll = @($logKnown | Where-Object SasLogging -eq 'On')
        $st = if ($logProd.Count -gt 0 -and $logOn.Count -eq $logProd.Count) { 'Pass' } else { 'Info' }
        $val = if ($logProd.Count -eq 0) { "No production environment among the $($logKnown.Count) that reported the setting; SAS call logging is on in $($logAll.Count)" }
        else { "SAS call logging is on in $($logOn.Count) of $($logProd.Count) production environment(s) and in $($logAll.Count) of $($logKnown.Count) environments overall" }
        Add-Finding -Id '6.6' -Title 'Storage SAS call logging in production environments' -Status $st -Severity 'Low' -Source $src -Value "$val$note" `
            -Evidence @($logKnown | Select-Object Environment, Type, SasLogging) `
            -Detail 'This is optional and each customer decides. When on, the creation and use of SAS tokens is logged to Microsoft Purview, with the metadata of each event. It can be turned on without the SAS IP rule. Microsoft says Power Platform services were onboarding SAS call logging in 2024, so coverage can differ by service.' `
            -Recommendation $(if ($st -ne 'Pass' -and $logProd.Count -gt 0) { 'Recommended: turn on logging of SAS calls for production environments so the creation and use of storage access tokens appears in Microsoft Purview audit (PPAC > environment > Settings > Product > Privacy + Security).' } else { '' })
    }
    if ($sasKnown.Count -eq 0 -and $logKnown.Count -eq 0) { Add-Limitation 'Environment settings' "The Storage SAS IP rule and call logging settings were not returned for any of the $($rows.Count) environments whose settings were read, so they are not assessed." }
}

# ------------------------------------------------------------------ Managed Environment configuration (sharing limits, solution checker)
# Reads properties.governanceConfiguration.settings.extendedSettings from the Business Application Platform environment, the same data
# Get-AdminPowerAppEnvironment returns. The Microsoft example settings (Implement reactive governance controls) are the yardstick.
function Get-SharingLimit {
    param($Mode, $MaxIndividuals, $GroupSharingDisabled = $null)
    $m = ([string]$Mode).Trim()
    $limited = $false
    $text = 'No limit'
    if ($m -eq 'disableSharing') { $limited = $true; $text = 'Sharing blocked' }
    elseif ($m -eq 'excludeSharingToSecurityGroups' -or (-not $m -and "$GroupSharingDisabled" -eq 'true')) {
        $limited = $true
        $text = 'No security groups'
        $n = 0
        if ([int]::TryParse(([string]$MaxIndividuals), [ref]$n) -and $n -ge 0) { $text += ", up to $n individuals" }
    }
    return [pscustomobject]@{ Limited = $limited; Text = $text }
}

function Test-ManagedEnvironmentConfiguration {
    param($EnvMap)
    if ($EnvMap.Count -eq 0) { return }
    $src = "$BapApiHost environments, governanceConfiguration (best effort; no api.powerplatform.com equivalent)"
    $title = 'Managed Environment sharing limits and solution checker'
    if ($SkipLegacyApis) {
        Add-Finding -Id '7.1' -AlsoCovers @('7.6', '9.4') -Title $title -Status Unavailable -Severity 'Medium' -Source $src -Detail 'Skipped (-SkipLegacyApis). Managed Environment settings are read from api.bap.microsoft.com.'
        return
    }
    $managed = @($EnvMap.Values | Where-Object { $_.IsManaged -and $_.Type -ne 'Teams' } | Sort-Object Type, Name)
    if ($managed.Count -eq 0) {
        Add-Finding -Id '7.1' -AlsoCovers @('7.6', '9.4') -Title $title -Status Info -Source $src -Value 'No managed environments, so sharing limits and solution checker enforcement do not apply.'
        return
    }
    $cfg = @{}
    $last = $null
    $bapVersion = '2023-06-01'
    $list = Invoke-Api -Name 'BAP: environments (managed environment configuration)' -Uri "https://$BapApiHost/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments?api-version=$bapVersion" -Resource $BapResource -Paged
    if ($list.Ok) {
        foreach ($x in @($list.Data)) {
            $k = ([string](Get-Prop $x 'name' '')).ToLower()
            $gc = Get-Prop $x 'properties.governanceConfiguration' $null
            if ($k -and $null -ne $gc) { $cfg[$k] = $gc }
        }
    }
    else { $last = $list }
    # The list may leave out the settings; fall back to reading each managed environment on its own.
    $missing = @($managed | Where-Object { -not $cfg.ContainsKey($_.Id) -or $null -eq (Get-Prop $cfg[$_.Id] 'settings.extendedSettings' $null) })
    if ($missing.Count -gt $MaxEnvironmentSettingsCalls) { Add-Limitation 'Managed Environments' "Managed Environment settings were read for $MaxEnvironmentSettingsCalls of $($missing.Count) managed environments (-MaxEnvironmentSettingsCalls $MaxEnvironmentSettingsCalls)." }
    foreach ($e in ($missing | Select-Object -First $MaxEnvironmentSettingsCalls)) {
        $d = Invoke-Api -Name "BAP: environment ($($e.Name))" -Uri "https://$BapApiHost/providers/Microsoft.BusinessAppPlatform/scopes/admin/environments/$($e.Id)?api-version=$bapVersion" -Resource $BapResource
        if (-not $d.Ok) { $last = $d; continue }
        $gc = Get-Prop $d.Data 'properties.governanceConfiguration' $null
        if ($null -ne $gc) { $cfg[$e.Id] = $gc }
    }
    $rows = New-Object System.Collections.ArrayList
    foreach ($e in $managed) {
        $x = Get-Prop $cfg[$e.Id] 'settings.extendedSettings' $null
        if ($null -eq $x) {
            [void]$rows.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Group = $e.Group; Assessed = 'Not readable'; AppSharing = ''; AgentSharing = ''; SolutionChecker = ''; AppLimited = $false; AgentLimited = $false; Checker = ''; WelcomeKnown = $false; WelcomeSet = $false })
            continue
        }
        $app = Get-SharingLimit (Get-Prop $x 'limitSharingMode' '') (Get-Prop $x 'maxLimitUserSharing' '') (Get-Prop $x 'isGroupSharingDisabled' $null)
        $bot = Get-SharingLimit (Get-Prop $x 'bot-limitSharingMode' '') (Get-Prop $x 'bot-maxLimitUserSharing' '')
        $noEditors = ("$(Get-Prop $x 'bot-authoringSharingDisabled' '')" -eq 'true')
        $agentText = if ($bot.Limited -and $noEditors) { "$($bot.Text); editors cannot be added by sharing" } elseif ($noEditors) { 'Editors cannot be added by sharing' } else { $bot.Text }
        $checker = ([string](Get-Prop $x 'solutionCheckerMode' '')).ToLower()
        if (-not $checker) { $checker = 'none' }
        $url = Get-Prop $x 'makerOnboardingUrl' $null
        $markdown = Get-Prop $x 'makerOnboardingMarkdown' $null
        [void]$rows.Add([pscustomobject]@{
                Environment = $e.Name; Type = $e.Type; Group = $e.Group; Assessed = $(if ($e.GroupId) { 'Group rules' } else { 'Yes' })
                AppSharing = $app.Text; AgentSharing = $agentText; SolutionChecker = ($checker.Substring(0, 1).ToUpperInvariant() + $checker.Substring(1))
                AppLimited = $app.Limited; AgentLimited = ($bot.Limited -or $noEditors); Checker = $checker
                WelcomeKnown = ($null -ne $url -or $null -ne $markdown)
                WelcomeSet = (-not [string]::IsNullOrWhiteSpace([string]$url) -or -not [string]::IsNullOrWhiteSpace([string]$markdown))
            })
    }
    $assessed = @($rows | Where-Object { $_.Assessed -eq 'Yes' })
    $inGroup = @($rows | Where-Object { $_.Assessed -eq 'Group rules' })
    $unread = @($rows | Where-Object { $_.Assessed -eq 'Not readable' })
    $scope = "$($rows.Count) managed environment(s): $($assessed.Count) assessed here, $($inGroup.Count) in an environment group (covered by the group rule checks), $($unread.Count) not readable"
    if ($assessed.Count -eq 0) {
        if ($unread.Count -eq $rows.Count) {
            if (-not $last) { $last = [pscustomobject]@{ Status = 200; Error = 'The environment response did not include governanceConfiguration settings.' } }
            Add-Unavailable '7.1' $title $last $src -Severity 'Medium' -AlsoCovers @('7.6', '9.4')
        }
        else { Add-Finding -Id '7.1' -AlsoCovers @('7.6', '9.4') -Title $title -Status Info -Source $src -Value "$scope. Settings of environments in a group are set by the group rules." }
        return
    }
    $optional = 'This is optional and each customer decides. '

    # The Microsoft example limits sharing on the default environment only; other environment types are left without limits.
    $def = @($assessed | Where-Object Type -eq 'Default')
    if ($def.Count -gt 0) {
        $d0 = $def[0]
        $st = if ($d0.AppLimited) { 'Pass' } else { 'Info' }
        Add-Finding -Id '7.1' -Title 'Sharing limits on the default environment (canvas apps)' -Status $st -Severity 'Medium' -Source $src `
            -Value "Default environment '$($d0.Environment)': $($d0.AppSharing)" -Evidence @($rows | Select-Object Environment, Type, Group, Assessed, AppSharing) `
            -Detail ($optional + 'The Microsoft example settings limit sharing in the default environment and leave other environment types without limits. ' + $scope) `
            -Recommendation $(if ($st -ne 'Pass') { 'Recommended: limit sharing in the default environment, for example exclude sharing with security groups and cap the number of individuals (the Microsoft example uses 20), so apps do not spread across the tenant unreviewed (PPAC > Environments > Edit Managed Environments > Limit sharing).' } else { '' })
        $st = if ($d0.AgentLimited) { 'Pass' } else { 'Info' }
        Add-Finding -Id '9.4' -Title 'Agent sharing limits on the default environment' -Status $st -Severity 'Medium' -Source $src `
            -Value "Default environment '$($d0.Environment)': $($d0.AgentSharing)" -Evidence @($rows | Select-Object Environment, Type, Group, Assessed, AgentSharing) `
            -Detail ($optional + 'Agent sharing rules can stop owners from sharing with security groups or adding editors, and cap the number of viewers. ' + $scope) `
            -Recommendation $(if ($st -ne 'Pass') { 'Recommended: set agent sharing limits in the default environment: restrict sharing with security groups, cap the number of viewers and decide whether owners may add editors (PPAC > Environments > Edit Managed Environments > Limit sharing > Agent sharing rules).' } else { '' })
    }

    # Solution checker: Block in production and default, Warn or Block in sandbox and developer, per the Microsoft example.
    $scRows = @($assessed | Where-Object { $_.Type -in @('Production', 'Default', 'Sandbox', 'Developer') })
    if ($scRows.Count -gt 0) {
        $sc = @($scRows | ForEach-Object {
                $strict = $_.Type -in @('Production', 'Default')
                $met = if ($strict) { $_.Checker -eq 'block' } else { $_.Checker -in @('warn', 'block') }
                [pscustomobject]@{ Environment = $_.Environment; Type = $_.Type; SolutionChecker = $_.SolutionChecker; Recommended = $(if ($strict) { 'Block' } else { 'Warn or Block' }); Meets = $(if ($met) { 'Yes' } else { 'No' }) }
            })
        $meets = @($sc | Where-Object Meets -eq 'Yes')
        $dist = (($scRows | Group-Object SolutionChecker | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', ')
        $st = if ($meets.Count -eq $sc.Count) { 'Pass' } else { 'Info' }
        Add-Finding -Id '7.6' -Title 'Solution checker enforcement on managed environments' -Status $st -Severity 'Medium' -Source $src `
            -Value "$($meets.Count) of $($sc.Count) assessed managed environment(s) match the Microsoft example (Block in production and default, Warn or Block in sandbox and developer). Modes: $dist" `
            -Evidence $sc -Detail ($optional + $scope) `
            -Recommendation $(if ($st -ne 'Pass') { 'Recommended: turn on solution checker enforcement in managed environments, Block in production and default and Warn in sandbox and developer, so solutions with high-severity issues are caught on import (PPAC > Environments > Edit Managed Environments > Solution checker).' } else { '' })
    }

    # Maker welcome content is only judged when the environment response includes it, so a missing field is never reported as not set.
    $known = @($assessed | Where-Object WelcomeKnown)
    if ($known.Count -gt 0) {
        $set = @($known | Where-Object WelcomeSet)
        $st = if ($set.Count -eq $known.Count) { 'Pass' } else { 'Info' }
        Add-Finding -Id '1.3' -Title 'Maker welcome content on managed environments' -Status $st -Severity 'Medium' -Source $src `
            -Value "Maker welcome content is set in $($set.Count) of $($known.Count) assessed managed environment(s)" `
            -Evidence @($known | Select-Object Environment, Type, @{ Name = 'WelcomeContent'; Expression = { if ($_.WelcomeSet) { 'Set' } else { 'Not set' } } }) `
            -Detail ($optional + $scope) `
            -Recommendation $(if ($st -ne 'Pass') { 'Recommended: add maker welcome content that explains what the environment is for, which data is allowed and who to ask for help (PPAC > Environments > Edit Managed Environments > Maker welcome content).' } else { '' })
    }
}

function Test-RuleSets {
    $r = Invoke-Api -Name 'Governance: rule sets for tenant' -Uri "https://$PowerPlatformApiHost/governance/ruleSets?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged
    $src = 'api.powerplatform.com governance/ruleSets (environment group rules)'
    if (-not $r.Ok) { Add-Unavailable '3.7' 'Environment group rules' $r $src; return }
    $sets = @($r.Data)
    $ev = New-Object System.Collections.ArrayList
    $types = @{}
    foreach ($s in $sets) {
        $flt = Get-Prop $s 'environmentFilter'
        foreach ($p in @(Get-Prop $s 'parameters' @())) {
            $t = [string](Get-Prop $p 'type' 'Unknown')
            $types[$t] = 1 + [int]$types[$t]
            $rules = (@(Get-Prop $p 'value' @()) | ForEach-Object { "$($_.id)=$($_.value)" }) -join '; '
            [void]$ev.Add([pscustomobject]@{ RuleSetId = $s.id; Type = $t; AppliesTo = [string](Get-Prop $p 'resourceType' ''); FilterType = [string](Get-Prop $flt 'type' ''); Environments = @(Get-Prop $flt 'values' @()).Count; Rules = $rules; LastModified = $s.lastModified })
        }
    }
    $wanted = [ordered]@{
        Sharing = @{ Id = '7.1'; Why = 'limits how broadly apps, flows and agents can be shared' }
        CopilotAuth = @{ Id = '5.3'; Why = 'controls maker-provided credentials for agent tools' }
        GenerativeAISettings = @{ Id = '9.6'; Why = 'controls generative AI features in Copilot Studio' }
        CrossGeoCopilotDataMovement = @{ Id = '16.1'; Why = 'controls cross-geo data movement for generative AI' }
        SolutionChecker = @{ Id = '7.6'; Why = 'enforces solution checker on solution import' }
        MakerOnboarding = @{ Id = '1.3'; Why = 'shows maker welcome content and policies' }
        Lifecycle = @{ Id = '17.7'; Why = 'manages inactive and unused resources' }
        Copilot = @{ Id = '9.6'; Why = 'controls Copilot features for the group' }
        AdminDigest = @{ Id = '14.3'; Why = 'sends the weekly admin digest' }
        FlowAutomationRestrictions = @{ Id = '8.1'; Why = 'restricts flow automation behaviors' }
    }
    Add-Finding -Id '3.7' -Title 'Environment group rule sets configured' -Status Info -Source $src -Evidence $ev.ToArray() `
        -Value "$($sets.Count) rule set(s); types: $((($types.Keys | Sort-Object) -join ', '))"
    foreach ($k in $wanted.Keys) {
        $has = $types.ContainsKey($k)
        $imp = $wanted[$k]
        $isCore = $k -in @('Sharing', 'CopilotAuth', 'GenerativeAISettings', 'SolutionChecker')
        $st = if ($has) { 'Pass' } elseif ($isCore) { 'Warning' } else { 'Info' }
        Add-Finding -Id $imp.Id -Title "Environment group rule: $k" -Status $st -Source $src `
            -Value $(if ($has) { "$($types[$k]) rule set(s) configured" } else { 'No rule set of this type found' }) `
            -Recommendation $(if (-not $has -and $isCore) { "Configure the $k rule on environment groups; it $($imp.Why)." } else { '' })
    }
    $script:Kpi['Rule-set types configured'] = $types.Count
}

# ------------------------------------------------------------------ checks: data policies (DLP)
function ConvertTo-NormalizedPolicy {
    param($P)
    $props = Get-Prop $P 'properties' $P
    $name = [string](Get-Prop $props 'displayName' (Get-Prop $P 'displayName' (Get-Prop $P 'DisplayName' (Get-Prop $P 'name' ''))))
    $envType = [string](Get-Prop $props 'environmentType' (Get-Prop $P 'environmentType' (Get-Prop $P 'EnvironmentType' '')))
    $default = [string](Get-Prop $props 'defaultConnectorsClassification' (Get-Prop $P 'defaultConnectorsClassification' ''))
    $envs = @(Get-Prop $props 'environments' (Get-Prop $P 'environments' @()))
    $groups = @(Get-Prop $props 'connectorGroups' (Get-Prop $P 'connectorGroups' (Get-Prop $P 'ConnectorGroups' @())))
    $map = @{ Confidential = 'Business'; General = 'Non-business'; Blocked = 'Blocked'; Business = 'Business'; 'Non-business' = 'Non-business'; NonBusiness = 'Non-business' }
    $connectors = New-Object System.Collections.ArrayList
    foreach ($g in $groups) {
        $cls = [string](Get-Prop $g 'classification' (Get-Prop $g 'Classification' ''))
        $grp = if ($map.ContainsKey($cls)) { $map[$cls] } else { $cls }
        foreach ($c in @(Get-Prop $g 'connectors' (Get-Prop $g 'Connectors' @()))) {
            [void]$connectors.Add([pscustomobject]@{ Group = $grp; Id = [string](Get-Prop $c 'id' ''); Name = [string](Get-Prop $c 'name' '') })
        }
    }
    $envIds = @($envs | ForEach-Object { ([string](Get-Prop $_ 'name' (Get-Prop $_ 'id' $_))).ToLower() })
    # Connector endpoint filtering (Allow/Deny URL patterns per connector) is separate from the custom connector URL patterns. It is read only when the policy data includes it.
    $endpointCfg = @(Get-Prop $props 'connectorConfigurations.endpointConfigurations' (Get-Prop $P 'connectorConfigurations.endpointConfigurations' (Get-Prop $props 'endpointConfigurations' @())))
    $httpRules = 0; $httpDenyAll = $false
    foreach ($ec in $endpointCfg) {
        if ([string](Get-Prop $ec 'connectorId' '') -notmatch '(^|/)(http|shared_http\w*|shared_webcontents|shared_webhook\w*)$') { continue }
        foreach ($rule in @(Get-Prop $ec 'endpointRules' @())) {
            $httpRules++
            if ([string](Get-Prop $rule 'endpoint' '') -eq '*' -and [string](Get-Prop $rule 'behavior' '') -eq 'Deny') { $httpDenyAll = $true }
        }
    }
    return [pscustomobject]@{
        Name = $name; EnvironmentType = $envType; Default = $(if ($map.ContainsKey($default)) { $map[$default] } else { $default })
        EnvironmentIds = $envIds; Connectors = $connectors.ToArray()
        CustomPatterns = @(Get-Prop $props 'customConnectorUrlPatternsDefinition' (Get-Prop $P 'customConnectorUrlPatternsDefinition' @())).Count
        HttpEndpointRules = $httpRules; HttpEndpointDenyByDefault = $httpDenyAll
    }
}

function Get-DataPolicies {
    $candidates = @(
        "https://$BapApiHost/providers/PowerPlatform.Governance/v2/policies?api-version=2016-11-01",
        "https://$BapApiHost/providers/Microsoft.BusinessAppPlatform/scopes/admin/v2/apiPolicies?api-version=2016-11-01",
        "https://$BapApiHost/providers/Microsoft.BusinessAppPlatform/scopes/admin/apiPolicies?api-version=2016-11-01"
    )
    $last = $null
    $emptyOk = $null
    foreach ($u in $candidates) {
        $r = Invoke-Api -Name 'BAP: data policies' -Uri $u -Resource $BapResource -Paged
        if ($r.Ok -and @($r.Data).Count -gt 0) { return $r }
        # A successful but empty answer is remembered, then the next endpoint is tried before concluding there are no policies.
        if ($r.Ok -and -not $emptyOk) { $emptyOk = $r }
        if (-not $r.Ok) { $last = $r }
    }
    if ($emptyOk) { return $emptyOk }
    if (Get-Module -ListAvailable Microsoft.PowerApps.Administration.PowerShell) {
        Write-Host '  Data policy endpoints did not answer; trying the Power Apps admin module (it may ask you to sign in again).'
        try {
            Import-Module Microsoft.PowerApps.Administration.PowerShell -ErrorAction Stop
            if ($script:Auth.TenantGuid) { Add-PowerAppsAccount -TenantID $script:Auth.TenantGuid | Out-Null } else { Add-PowerAppsAccount | Out-Null }
            $pol = @(Get-DlpPolicy)
            $json = $pol | ConvertTo-Json -Depth 12 | ConvertFrom-Json
            Add-ApiLog 'Admin module: Get-DlpPolicy' 'PS' 'Get-DlpPolicy' 200 $true 0 @($json).Count ''
            return [pscustomobject]@{ Ok = $true; Status = 200; Error = $null; Data = @($json) }
        }
        catch { Add-ApiLog 'Admin module: Get-DlpPolicy' 'PS' 'Get-DlpPolicy' 0 $false 0 0 $_.Exception.Message }
    }
    return $last
}

function Test-PolicyScope {
    param($Policy, [string]$EnvId)
    $key = { param($s) ([string]$s).ToLower() -replace '^default-', '' }
    $scope = [string]$Policy.EnvironmentType
    $ids = @($Policy.EnvironmentIds | ForEach-Object { & $key $_ })
    if ($scope -match 'AllEnvironments') { return $true }
    if ($scope -match 'ExceptEnvironments') { return ($ids -notcontains (& $key $EnvId)) }
    if ($scope -match 'OnlyEnvironments|SingleEnvironment') {
        if ($ids.Count -eq 0) { return $null }
        return ($ids -contains (& $key $EnvId))
    }
    return $null
}

function Test-DataPolicies {
    param($EnvMap)
    $src = "$BapApiHost data policies (best effort; no api.powerplatform.com equivalent) or Get-DlpPolicy"
    if ($SkipLegacyApis) { Add-Finding -Id '4.1' -Title 'Data policies' -Status Unavailable -Detail 'Skipped (-SkipLegacyApis).' -Source $src; return }
    $r = Get-DataPolicies
    if (-not $r -or -not $r.Ok) { Add-Unavailable '4.1' 'Data policies (DLP)' $r $src; return }
    $policies = @(@($r.Data) | ForEach-Object { ConvertTo-NormalizedPolicy $_ })
    if ($policies.Count -eq 0) {
        Add-Finding -Id '4.1' -Title 'Tenant-level data policy exists' -Status Fail -Severity 'Critical' -Source $src -Value 'No data policies returned' `
            -Recommendation 'Create a tenant-scoped baseline data policy; set the default connector group to Blocked where practical.'
        return
    }
    $evPol = $policies | ForEach-Object { [pscustomobject]@{ Policy = $_.Name; Scope = $_.EnvironmentType; DefaultGroup = $_.Default; Business = @($_.Connectors | Where-Object Group -eq 'Business').Count; NonBusiness = @($_.Connectors | Where-Object Group -eq 'Non-business').Count; Blocked = @($_.Connectors | Where-Object Group -eq 'Blocked').Count; Environments = $_.EnvironmentIds.Count } }
    Add-Finding -Id '4.1' -Title 'Data policy inventory' -Status Info -Source $src -Value "$($policies.Count) data policy/policies" -Evidence $evPol

    $tenantScoped = @($policies | Where-Object { $_.EnvironmentType -match 'AllEnvironments|ExceptEnvironments' })
    if ($tenantScoped.Count -eq 0) {
        Add-Finding -Id '4.1' -Title 'Tenant-level data policy exists' -Status Fail -Severity 'Critical' -Source $src `
            -Value 'No policy with scope AllEnvironments / ExceptEnvironments' -Recommendation 'Create a tenant-scoped baseline policy so new environments are covered automatically.'
    }
    else {
        Add-Finding -Id '4.1' -Title 'Tenant-level data policy exists' -Status Pass -Severity 'Critical' -Source $src -Value (($tenantScoped | ForEach-Object { "$($_.Name) [$($_.EnvironmentType)]" }) -join '; ')
    }

    # default group of tenant-scoped policies
    foreach ($p in $tenantScoped) {
        $st = switch ($p.Default) { 'Blocked' { 'Pass' } 'Non-business' { 'Warning' } 'Business' { 'Fail' } default { 'Info' } }
        Add-Finding -Id '4.3' -Title "Default group for new connectors: $($p.Name)" -Status $st -Source $src -Value "Default group = $($p.Default)" `
            -Recommendation $(if ($st -in @('Warning', 'Fail')) { 'Set the default group to Blocked (at least for the default-environment policy) so new connectors stay unusable until reviewed.' } else { '' })
    }

    # effective policy for default environment
    $defEnv = @($EnvMap.Values | Where-Object { $_.Type -eq 'Default' } | Select-Object -First 1)
    if ($defEnv.Count -gt 0) {
        $did = $defEnv[0].Id
        $eff = @($policies | Where-Object { $_.EnvironmentType -match 'AllEnvironments' -or ($_.EnvironmentType -match 'ExceptEnvironments' -and $_.EnvironmentIds -notcontains $did) -or ($_.EnvironmentType -match 'OnlyEnvironments' -and $_.EnvironmentIds -contains $did) })
        Add-Finding -Id '4.4' -Title 'Data policy applies to the default environment' -Status $(if ($eff.Count -gt 0) { 'Pass' } else { 'Fail' }) -Severity 'Critical' -Source $src `
            -Value "$($eff.Count) effective polic(ies): $(($eff | ForEach-Object Name) -join '; ')" `
            -Recommendation $(if ($eff.Count -eq 0) { 'Apply a restrictive data policy to the default environment.' } else { '' })
        $strict = @($eff | Where-Object { $_.Default -eq 'Blocked' -or @($_.Connectors | Where-Object Group -eq 'Blocked').Count -ge 50 })
        if ($eff.Count -gt 0) {
            Add-Finding -Id '4.5' -Title 'Restrictive policy (blocked default or many blocked connectors) on default environment' -Status $(if ($strict.Count -gt 0) { 'Pass' } else { 'Warning' }) -Source $src `
                -Value "$($strict.Count) of $($eff.Count) effective polic(ies) are restrictive" `
                -Recommendation $(if ($strict.Count -eq 0) { 'Use advanced connector policies (managed) or block new connectors by default for the default environment.' } else { '' })
        }
    }

    # 4.4 for every environment: an environment that no data policy covers has no connector classification or blocking at all.
    $allEnvs = @($EnvMap.Values)
    if ($allEnvs.Count -gt 0) {
        $unclear = @($policies | Where-Object { $_.EnvironmentType -notmatch 'AllEnvironments|ExceptEnvironments|OnlyEnvironments|SingleEnvironment' -or ($_.EnvironmentType -match 'OnlyEnvironments|SingleEnvironment' -and @($_.EnvironmentIds).Count -eq 0) })
        $uncovered = @($allEnvs | Where-Object { $e0 = $_; @($policies | Where-Object { (Test-PolicyScope $_ $e0.Id) -eq $true }).Count -eq 0 } | Sort-Object Type, Name)
        $uncoveredCore = @($uncovered | Where-Object { $_.Type -in @('Production', 'Sandbox', 'Default') })
        $scopeDetail = 'A policy covers an environment when its scope is all environments, all environments except a list that does not name it, or a list that names it. Policies that the signed-in user cannot see are not counted, and a tenant administrator sees all of them.'
        if ($uncovered.Count -gt 0 -and $unclear.Count -gt 0) {
            Add-Finding -Id '4.4' -Title 'Environments with no effective data policy' -Status Unavailable -Severity 'High' -Source $src `
                -Detail "$($unclear.Count) data policy/policies have a scope or environment list that this script cannot interpret, so it cannot tell whether the $($uncovered.Count) environment(s) without a recognized policy are covered. Check them in the Power Platform admin center (Security > Data and privacy > Data policy)."
        }
        else {
            $st = if ($uncoveredCore.Count -gt 0) { 'Fail' } elseif ($uncovered.Count -gt 0) { 'Warning' } else { 'Pass' }
            Add-Finding -Id '4.4' -Title 'Environments with no effective data policy' -Status $st -Severity 'High' -Source $src `
                -Value "$($uncovered.Count) of $($allEnvs.Count) environment(s) are covered by no data policy ($($uncoveredCore.Count) of them production, sandbox or default)" `
                -Evidence @($uncovered | ForEach-Object { [pscustomobject]@{ Environment = $_.Name; Type = $_.Type; Managed = $(if ($_.IsManaged) { 'Yes' } else { 'No' }); Policies = 0 } }) `
                -Detail $scopeDetail `
                -Recommendation $(if ($st -ne 'Pass') { 'Cover every environment with a data policy: add the listed environments to a policy, or remove them from the exclusions of a tenant-wide policy. A policy for all environments except a short, reviewed list is the usual baseline.' } else { '' })
        }
    }

    # connector classification for Copilot Studio related connectors across tenant-scoped policies
    $csConnectors = @(
        @{ Label = 'Chat without Microsoft Entra ID authentication in Copilot Studio'; Pattern = 'Chat without (Microsoft Entra ID|Azure AD)'; Id = '4.7'; MustBlock = $true; Sev = 'Critical'; Why = 'allows agents to be published without sign-in' }
        @{ Label = 'HTTP'; Pattern = '^HTTP$'; Id = '4.6'; MustBlock = $true; Sev = 'High'; Why = 'allows HTTP request nodes and flows to call any endpoint (use endpoint filtering if it must stay open)' }
        @{ Label = 'Skills with Copilot Studio'; Pattern = 'Skills with Copilot Studio'; Id = '4.8'; MustBlock = $false; Sev = 'Medium'; Why = 'Azure Bot Service skills extend agents' }
        @{ Label = 'Microsoft Copilot Studio (event triggers, evaluations)'; Pattern = '^Microsoft Copilot Studio$'; Id = '4.8'; MustBlock = $false; Sev = 'Medium'; Why = 'enables event triggers and automated evaluations' }
        @{ Label = 'Application Insights in Copilot Studio'; Pattern = 'Application Insights in Copilot Studio'; Id = '4.8'; MustBlock = $false; Sev = 'Low'; Why = 'telemetry export from agents' }
        @{ Label = 'Direct Line channels in Copilot Studio'; Pattern = 'Direct Line channels'; Id = '4.8'; MustBlock = $false; Sev = 'High'; Why = 'allows web, mobile and custom channels (allowed by default)' }
        @{ Label = 'Facebook channel in Copilot Studio'; Pattern = 'Facebook channel'; Id = '4.8'; MustBlock = $false; Sev = 'Medium'; Why = 'external social channel' }
        @{ Label = 'WhatsApp channel in Copilot Studio'; Pattern = 'WhatsApp channel'; Id = '4.8'; MustBlock = $false; Sev = 'Medium'; Why = 'external messaging channel' }
        @{ Label = 'Omnichannel in Copilot Studio'; Pattern = 'Omnichannel'; Id = '4.8'; MustBlock = $false; Sev = 'Low'; Why = 'Dynamics 365 Customer Service channel' }
        @{ Label = 'SharePoint channel in Copilot Studio'; Pattern = 'SharePoint channel'; Id = '4.8'; MustBlock = $false; Sev = 'Low'; Why = 'SharePoint channel' }
        @{ Label = 'Microsoft Teams + Microsoft 365 Channel in Copilot Studio'; Pattern = 'Teams \+ (Microsoft )?365 Channel'; Id = '4.8'; MustBlock = $false; Sev = 'Low'; Why = 'Teams and Microsoft 365 channel' }
    )
    if ($tenantScoped.Count -gt 0) {
        $table = New-Object System.Collections.ArrayList
        foreach ($cs in $csConnectors) {
            foreach ($p in $tenantScoped) {
                $hit = @($p.Connectors | Where-Object { $_.Name -match $cs.Pattern } | Select-Object -First 1)
                $cls = if ($hit.Count -gt 0) { $hit[0].Group } else { "Default group ($($p.Default))" }
                [void]$table.Add([pscustomobject]@{ Connector = $cs.Label; Policy = $p.Name; Classification = $cls; Purpose = $cs.Why })
            }
        }
        $unauth = @($table | Where-Object { $_.Connector -like 'Chat without*' })
        # A connector that is not listed in a policy takes the policy's default group, so a Blocked default group blocks it too.
        $isBlocked = { param($row) $row.Classification -eq 'Blocked' -or $row.Classification -eq 'Default group (Blocked)' }
        $unauthBlocked = @($unauth | Where-Object { & $isBlocked $_ })
        $st = if ($unauthBlocked.Count -gt 0) { 'Pass' } else { 'Fail' }
        Add-Finding -Id '4.7' -Title 'Unauthenticated agent chat connector blocked by a tenant-scoped policy' -Status $st -Severity 'Critical' -Source $src `
            -Value (($unauth | ForEach-Object { "$($_.Policy): $($_.Classification)" }) -join '; ') -Evidence @($table) `
            -Recommendation $(if ($st -eq 'Fail') { 'Block "Chat without Microsoft Entra ID authentication in Copilot Studio" in a data policy so agents must authenticate users.' } else { '' })
        $http = @($table | Where-Object { $_.Connector -eq 'HTTP' })
        $httpBlocked = @($http | Where-Object { & $isBlocked $_ })
        $custom = ($policies | Measure-Object -Property CustomPatterns -Sum).Sum
        $epRules = ($tenantScoped | Measure-Object -Property HttpEndpointRules -Sum).Sum
        $epDenyAll = @($tenantScoped | Where-Object HttpEndpointDenyByDefault).Count
        # Endpoint filtering rules may not be returned by the policy API, so an unblocked HTTP connector with no visible rules is a Warning to verify, not a Fail.
        $st = if ($httpBlocked.Count -gt 0 -or $epDenyAll -gt 0) { 'Pass' } else { 'Warning' }
        $httpValue = (($http | ForEach-Object { "$($_.Policy): $($_.Classification)" }) -join '; ') + "; HTTP endpoint filtering rules seen: $epRules ($epDenyAll tenant-scoped policy/policies end with Deny *); custom connector URL pattern rules (these apply to custom connectors, not the HTTP connector): $custom"
        Add-Finding -Id '4.6' -Title 'HTTP connector blocked or endpoint-filtered' -Status $st -Source $src `
            -Value $httpValue `
            -Detail 'Connector endpoint filtering (Configure connector > Connector endpoints in a data policy) limits the URLs the HTTP connector can call. This script reads those rules only when the policy data includes them, so no rules seen does not prove none exist.' `
            -Recommendation $(if ($st -ne 'Pass') { 'Block the HTTP connector or configure connector endpoint filtering that ends with Deny * so agents and flows can only reach approved endpoints. If you already filter endpoints, confirm the rules in the data policy.' } else { '' })
        Add-Finding -Id '4.8' -Title 'Copilot Studio channel, skill, trigger and telemetry connector classification' -Status Info -Source $src -Evidence @($table) `
            -Value "$($csConnectors.Count) Copilot Studio connectors evaluated across $($tenantScoped.Count) tenant-scoped polic(ies)" `
            -Recommendation 'Block channels and capabilities you do not use. Direct Line channels are allowed by default.'
    }

    # risky connectors in Business group
    $risky = '(Dropbox|Google|Gmail|Twitter|Facebook|Instagram|LinkedIn|Box$|FTP|SMTP|Outlook\.com|WhatsApp)'
    $bad = New-Object System.Collections.ArrayList
    foreach ($p in $policies) { foreach ($c in @($p.Connectors | Where-Object { $_.Group -eq 'Business' -and $_.Name -match $risky })) { [void]$bad.Add([pscustomobject]@{ Policy = $p.Name; Connector = $c.Name; Group = $c.Group }) } }
    Add-Finding -Id '4.2' -Title 'Consumer / external-service connectors in the Business group' -Status $(if ($bad.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'Critical' -Source $src -Confidence Heuristic `
        -Value "$($bad.Count) risky connector classification(s) in Business groups" -Evidence $bad.ToArray() `
        -Recommendation $(if ($bad.Count -gt 0) { 'Move consumer and external-service connectors out of the Business group, or block them.' } else { '' })
    $script:Kpi['Data policies'] = $policies.Count
}

# ------------------------------------------------------------------ checks: agents
function Test-Agents {
    param($Inv, $EnvMap)
    $src = 'api.powerplatform.com resourcequery (microsoft.copilotstudio/agents)'
    if (-not $Inv.Agents.Ok) { Add-Unavailable '9.1' 'Copilot Studio agent inventory' $Inv.Agents $src; return }
    $rows = @($Inv.Agents.Data)
    $script:Kpi['Agents'] = $rows.Count
    $view = foreach ($a in $rows) {
        $p = $a.properties
        $conn = @(Get-Prop $p 'powerPlatformConnectors' @())
        $ops = foreach ($c in $conn) { foreach ($o in @(Get-Prop $c 'operations' @())) { [pscustomobject]@{ Connector = [string]$c.connectorId; Operation = [string](Get-Prop $o 'operationId' (Get-Prop $o 'OperationId' '')); UsedAs = [string](Get-Prop $o 'usedAs' ''); Enabled = Get-Prop $o 'isEnabled' $true; Consent = Get-Prop $o 'requiresEndUserConsent' $null; When = [string](Get-Prop $o 'whenCanBeUsed' ''); Provider = [string](Get-Prop $o 'connectionProvider' ''); CreatedBy = [string](Get-Prop $o 'createdBy' '') } } }
        [pscustomobject]@{
            Agent = [string](Get-Prop $p 'displayName' $a.name); Id = [string]$a.name; EnvironmentId = [string](Get-Prop $p 'environmentId' ''); Environment = (Get-EnvLabel $EnvMap (Get-Prop $p 'environmentId' ''))
            Owner = [string](Get-Prop $p 'ownerId' ''); CreatedIn = [string](Get-Prop $p 'createdIn' ''); Harness = [string](Get-Prop $p 'harness' ''); Orchestration = [string](Get-Prop $p 'orchestration' '')
            Auth = [string](Get-Prop $p 'authentication' ''); Channels = (@(Get-Prop $p 'channels' @()) -join ', '); LastPublished = [string](Get-Prop $p 'lastPublishedAt' ''); Created = [string](Get-Prop $p 'createdAt' '')
            ViewerUsers = [int](Get-Prop $p 'sharedWithViewers.userCount' 0); ViewerGroups = [int](Get-Prop $p 'sharedWithViewers.groupCount' 0); EntireTenant = [bool](Get-Prop $p 'sharedWithViewers.entireTenant' $false)
            EditorUsers = [int](Get-Prop $p 'sharedWithEditors.userCount' 0); EditorGroups = [int](Get-Prop $p 'sharedWithEditors.groupCount' 0)
            WebSearch = [bool](Get-Prop $p 'IsWebSearchEnabledForKnowledge' (Get-Prop $p 'isWebSearchEnabledForKnowledge' $false)); Quarantined = [bool](Get-Prop $p 'isQuarantined' $false)
            IsManagedSolution = Get-Prop $p 'isManaged' $null; Ops = @($ops)
        }
    }
    $view = @($view)
    if ($view.Count -eq 0) {
        Add-Finding -Id '9.1' -Title 'Copilot Studio agents' -Status Info -Value 'No agents in inventory' -Source $src
        return
    }
    # 1.7 registry
    $byIn = ($view | Group-Object CreatedIn | ForEach-Object { "$(if ($_.Name) { $_.Name } else { 'unknown' })=$($_.Count)" }) -join ', '
    $byHarness = ($view | Group-Object Harness | ForEach-Object { "$(if ($_.Name) { $_.Name } else { 'unknown' })=$($_.Count)" }) -join ', '
    Add-Finding -Id '1.7' -Title 'Agent registry from inventory' -Status Info -Source $src -Value "$($view.Count) agents; created in: $byIn; harness: $byHarness" `
        -Evidence @($view | Select-Object Agent, Environment, CreatedIn, Harness, Orchestration, Auth, Channels, LastPublished, Owner | Select-Object -First $EvidenceRowLimit) `
        -Recommendation 'Reconcile this registry with Microsoft 365 admin center Agents and any Foundry agents; every agent needs an owner and lifecycle state.'

    # 9.1 / 5.2 authentication
    $none = @($view | Where-Object { $_.Auth -match '^None$|No authentication' })
    $unknown = @($view | Where-Object { -not $_.Auth })
    $noneLive = @($none | Where-Object { $_.LastPublished })
    $st = if ($noneLive.Count -gt 0) { 'Fail' } elseif ($none.Count -gt 0) { 'Warning' } else { 'Pass' }
    $ev = @($none | Select-Object Agent, Environment, Channels, LastPublished, EntireTenant, Owner)
    foreach ($id in @('9.1')) {
        Add-Finding -Id $id -AlsoCovers @('5.2', '9.5') -Title 'Agents configured with No authentication' -Status $st -Severity 'Critical' -Source $src -Evidence $ev `
            -Value "$($none.Count) agent(s) with no authentication ($($noneLive.Count) published); authentication not reported for $($unknown.Count)" `
            -Recommendation $(if ($st -ne 'Pass') { 'Switch to Authenticate with Microsoft or manual Entra ID, and block the unauthenticated chat connector in a data policy.' } else { '' })
    }
    $script:Kpi['Unauthenticated agents'] = $none.Count
    $authDist = ($view | Group-Object Auth | ForEach-Object { "$(if ($_.Name) { $_.Name } else { 'n/a' })=$($_.Count)" }) -join ', '
    Add-Finding -Id '9.1' -Title 'Authentication mode distribution' -Status Info -Source $src -Value $authDist

    # 9.2 channels
    $exposed = @($view | Where-Object { $_.Channels -match 'Demo|Custom website|Direct Line|WhatsApp|Facebook|Telephony|Twilio|Slack|Telegram|\bLine\b|GroupMe' })
    $chDist = @($view | ForEach-Object { @($_.Channels -split ',\s*' | Where-Object { $_ }) } | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '
    Add-Finding -Id '9.2' -Title 'Agents published to external or open-web channels' -Status $(if ($exposed.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'Critical' -Source $src `
        -Value "$($exposed.Count) agent(s) on web/external channels. Channel distribution: $chDist" -Evidence @($exposed | Select-Object Agent, Environment, Auth, Channels, LastPublished) `
        -Recommendation $(if ($exposed.Count -gt 0) { 'Confirm each web/external agent requires authentication, uses secured web channel access and is intentionally public.' } else { '' })
    $noneExposed = @($none | Where-Object { $_.Channels -match 'Demo|Custom website|Direct Line|WhatsApp|Facebook' })
    if ($noneExposed.Count -gt 0) {
        Add-Finding -Id '9.3' -Title 'Unauthenticated agents on open channels' -Status Fail -Severity 'Critical' -Source $src -Value "$($noneExposed.Count) agent(s)" `
            -Evidence @($noneExposed | Select-Object Agent, Environment, Channels, LastPublished) -Recommendation 'Highest priority: require authentication or unpublish these agents.'
    }

    # 9.4 sharing
    $tenantShared = @($view | Where-Object { $_.EntireTenant })
    $manyEditors = @($view | Where-Object { ($_.EditorUsers + $_.EditorGroups) -gt 5 })
    $manyViewers = @($view | Where-Object { $_.ViewerUsers -gt 100 })
    $st = if ($tenantShared.Count -gt 0) { 'Fail' } elseif ($manyEditors.Count -gt 0 -or $manyViewers.Count -gt 0) { 'Warning' } else { 'Pass' }
    Add-Finding -Id '9.4' -Title 'Agent sharing scope' -Status $st -Source $src `
        -Value "Shared with entire tenant: $($tenantShared.Count); more than 5 editors: $($manyEditors.Count); more than 100 individual viewers: $($manyViewers.Count)" `
        -Evidence @(($tenantShared + $manyEditors + $manyViewers) | Select-Object -Unique | Select-Object Agent, Environment, EntireTenant, ViewerUsers, ViewerGroups, EditorUsers, EditorGroups) `
        -Recommendation $(if ($st -ne 'Pass') { 'Share by security group, reduce co-authors, and require review for tenant-wide sharing (Sharing and CopilotAuth rules in environment groups).' } else { '' })
    $script:Kpi['Agents shared with entire tenant'] = $tenantShared.Count

    # 9.9 lifecycle
    $neverPub = @($view | Where-Object { -not $_.LastPublished -and (Get-DaysSince $_.Created) -gt 90 })
    $stalePub = @($view | Where-Object { $_.LastPublished -and (Get-DaysSince $_.LastPublished) -gt $StaleDays })
    $quar = @($view | Where-Object { $_.Quarantined })
    Add-Finding -Id '9.9' -Title 'Agent lifecycle: drafts, stale publishes, quarantine' -Status $(if (($neverPub.Count + $stalePub.Count) -gt 0) { 'Warning' } else { 'Pass' }) -Source $src `
        -Value "Never published and older than 90 days: $($neverPub.Count); last published over $StaleDays days ago: $($stalePub.Count); quarantined: $($quar.Count)" `
        -Evidence @(($neverPub + $stalePub + $quar) | Select-Object -Unique | Select-Object Agent, Environment, Created, LastPublished, Quarantined) `
        -Recommendation $(if (($neverPub.Count + $stalePub.Count) -gt 0) { 'Delete or archive abandoned agents and review stale published agents with their owners.' } else { '' })

    # 10.5 web knowledge
    $web = @($view | Where-Object { $_.WebSearch })
    Add-Finding -Id '10.5' -Title 'Agents with web search enabled as a knowledge source' -Status $(if ($web.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src `
        -Value "$($web.Count) of $($view.Count) agents" -Evidence @($web | Select-Object Agent, Environment, Auth, Channels) `
        -Recommendation $(if ($web.Count -gt 0) { 'Limit public-web grounding to approved sites with endpoint filtering and disable it where agents handle internal data.' } else { '' })

    # tools / credentials
    $allOps = New-Object System.Collections.ArrayList
    foreach ($a in $view) { foreach ($o in $a.Ops) { [void]$allOps.Add([pscustomobject]@{ Agent = $a.Agent; Environment = $a.Environment; Auth = $a.Auth; Connector = $o.Connector; Operation = $o.Operation; UsedAs = $o.UsedAs; Enabled = $o.Enabled; Provider = $o.Provider; Consent = $o.Consent; When = $o.When }) } }
    $maker = @($allOps | Where-Object { $_.Provider -eq 'Maker' -and $_.UsedAs -ne 'Knowledge' })
    $makerAgents = @($maker | Select-Object -ExpandProperty Agent -Unique)
    $st = if ($maker.Count -gt 0) { 'Warning' } else { 'Pass' }
    foreach ($id in @('11.2')) {
        Add-Finding -Id $id -AlsoCovers @('5.3', '9.5') -Title 'Agent tools using maker-provided credentials' -Status $st -Severity 'Critical' -Source $src `
            -Value "$($maker.Count) tool operation(s) across $($makerAgents.Count) agent(s) use the maker's connection" -Evidence @($maker | Select-Object -First $EvidenceRowLimit) `
            -Recommendation $(if ($st -ne 'Pass') { "Move tools to end-user credentials (PPAC > environment/group > Control maker credential options) or document each exception. Note: enforcing end-user credentials breaks scheduled/autonomous agents." } else { '' })
    }
    $script:Kpi['Agents using maker credentials'] = $makerAgents.Count
    $riskyCombo = @($maker | Where-Object { $_.Operation -match $WriteLikeOperation })
    Add-Finding -Id '11.3' -Title 'Write-like tool operations running as the maker' -Status $(if ($riskyCombo.Count -gt 0) { 'Fail' } else { 'Pass' }) -Severity 'Critical' -Source $src -Confidence Heuristic `
        -Value "$($riskyCombo.Count) operation(s) whose name looks like a write/send/delete action use maker credentials (heuristic on operationId)" -Evidence @($riskyCombo | Select-Object -First $EvidenceRowLimit) `
        -Recommendation $(if ($riskyCombo.Count -gt 0) { 'Require end-user credentials or user confirmation for these actions; confirm the maker account is least privilege.' } else { '' })
    $noConsent = @($allOps | Where-Object { $_.Consent -eq $false -and $_.Operation -match $WriteLikeOperation -and $_.When -eq 'Anytime' })
    if ($allOps.Count -gt 0) {
        Add-Finding -Id '11.3' -Title 'Write-like tools available "Anytime" without end-user consent' -Status $(if ($noConsent.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src -Confidence Heuristic `
            -Value "$($noConsent.Count) operation(s)" -Evidence @($noConsent | Select-Object -First $EvidenceRowLimit) `
            -Recommendation $(if ($noConsent.Count -gt 0) { 'Set whenCanBeUsed to specific topics or add confirmation for impactful actions.' } else { '' })
    }
    $tools = @($view | Sort-Object { $_.Ops.Count } -Descending | Select-Object -First 25 | ForEach-Object { [pscustomobject]@{ Agent = $_.Agent; Environment = $_.Environment; ToolOperations = $_.Ops.Count; Connectors = @($_.Ops | Select-Object -ExpandProperty Connector -Unique).Count; Auth = $_.Auth } })
    Add-Finding -Id '11.1' -Title 'Tool inventory (top agents by operations)' -Status Info -Source $src -Value "$($allOps.Count) tool/knowledge operations across $($view.Count) agents" -Evidence $tools

    $ext = @($allOps | Where-Object { $ExternalDataConnectors.ContainsKey($_.Connector) })
    Add-Finding -Id '16.6' -Title 'Agents using external-service connectors' -Status $(if ($ext.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src `
        -Value "$($ext.Count) operation(s) use connectors such as SMTP, SFTP, Gmail, Dropbox or HTTP with Entra ID" `
        -Evidence @($ext | Select-Object -First $EvidenceRowLimit) -Recommendation $(if ($ext.Count -gt 0) { 'Confirm each external connector is approved by data policy and reviewed for data exfiltration risk.' } else { '' })

    # 13.1 managed solution
    $withFlag = @($view | Where-Object { $null -ne $_.IsManagedSolution })
    if ($withFlag.Count -gt 0) {
        $unmanaged = @($withFlag | Where-Object { -not [bool]$_.IsManagedSolution })
        Add-Finding -Id '13.1' -Title 'Agents delivered in managed solutions (preview field)' -Status $(if ($unmanaged.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src `
            -Value "$($unmanaged.Count) of $($withFlag.Count) agents are not part of a managed solution" -Evidence @($unmanaged | Select-Object Agent, Environment, Owner, LastPublished) `
            -Recommendation $(if ($unmanaged.Count -gt 0) { 'Package production agents in solutions and deploy through pipelines.' } else { '' })
    }
    return $view
}

# ------------------------------------------------------------------ checks: apps, flows, sites
function Test-AppsFlowsSites {
    param($Inv, $EnvMap, $Catalog)
    $src = 'api.powerplatform.com resourcequery (apps, flows, sites)'
    $apps = @(Get-OkRows $Inv.Apps); $flows = @(Get-OkRows $Inv.Flows); $sites = @(Get-OkRows $Inv.Sites)
    $script:OwnerCandidates = @(Get-OwnerCandidate -Apps $apps -Flows $flows -EnvMap $EnvMap)
    if (-not $Inv.Apps.Ok) { Add-Unavailable '7.4' 'Power Apps inventory' $Inv.Apps $src }
    if (-not $Inv.Flows.Ok) { Add-Unavailable '8.1' 'Power Automate inventory' $Inv.Flows $src }
    if ($Inv.Apps.Ok) { $script:Kpi['Apps'] = $apps.Count }
    if ($Inv.Flows.Ok) { $script:Kpi['Flows'] = $flows.Count }
    $byType = ($apps | Group-Object type | ForEach-Object { "$($_.Name.Split('/')[1])=$($_.Count)" }) -join ', '
    $fByType = ($flows | Group-Object type | ForEach-Object { "$($_.Name.Split('/')[1])=$($_.Count)" }) -join ', '
    $na = 'not available'
    $invText = @(
        "Apps: $(if ($Inv.Apps.Ok) { "$($apps.Count) ($byType)" } else { $na })"
        "flows: $(if ($Inv.Flows.Ok) { "$($flows.Count) ($fByType)" } else { $na })"
        "agents: $(if ($script:Kpi.Contains('Agents')) { $script:Kpi['Agents'] } else { $na })"
        "Power Pages sites: $(if ($Inv.Sites.Ok) { $sites.Count } else { $na })"
    ) -join '; '
    if ($Inv.Apps.Ok -or $Inv.Flows.Ok -or $Inv.Sites.Ok) { Add-Finding -Id '1.6' -Title 'Asset inventory totals' -Status Info -Source $src -Value $invText }

    # stale apps / flows
    $staleApps = @($apps | Where-Object { (Get-DaysSince (Get-Prop $_ 'properties.lastModifiedAt' '')) -gt $StaleDays })
    if ($apps.Count -gt 0) {
        Add-Finding -Id '7.4' -Title "Apps not modified for over $StaleDays days" -Status $(if ($staleApps.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src `
            -Value "$($staleApps.Count) of $($apps.Count) apps (last-modified is a proxy; usage analytics are in the Advisor recommendations)" `
            -Evidence @($staleApps | Select-Object -First $EvidenceRowLimit | ForEach-Object { [pscustomobject]@{ App = (Get-Prop $_ 'properties.displayName' $_.name); Environment = (Get-EnvLabel $EnvMap (Get-Prop $_ 'properties.environmentId' '')); Owner = (Get-Prop $_ 'properties.ownerId' ''); LastModified = (Get-Prop $_ 'properties.lastModifiedAt' ''); Type = $_.type } }) `
            -Recommendation $(if ($staleApps.Count -gt 0) { 'Archive or reassign dormant apps; they keep live connections and licenses.' } else { '' })
    }
    $q = @($apps | Where-Object { [bool](Get-Prop $_ 'properties.isQuarantined' $false) }) + @($flows | Where-Object { [bool](Get-Prop $_ 'properties.isQuarantined' $false) })
    # A count from an inventory that could not be read would be a false zero, so these results only appear when apps or flows were read.
    $haveAssets = ($Inv.Apps.Ok -or $Inv.Flows.Ok)
    $partialNote = if ($Inv.Apps.Ok -and $Inv.Flows.Ok) { '' } elseif ($Inv.Apps.Ok) { ' (flow inventory not available)' } else { ' (app inventory not available)' }
    if ($haveAssets) { Add-Finding -Id '17.7' -Title 'Quarantined apps and flows' -Status Info -Source $src -Value "$($q.Count) quarantined resource(s)$partialNote" }

    # code apps
    $code = @($apps | Where-Object { $_.type -eq 'microsoft.powerapps/codeapps' })
    if ($code.Count -gt 0) {
        Add-Finding -Id '7.5' -Title 'Code apps present' -Status Warning -Source $src -Value "$($code.Count) code app(s) ($((@($code | Group-Object { Get-Prop $_ 'properties.subType' 'unknown' } | ForEach-Object { "$($_.Name)=$($_.Count)" })) -join ', '))" `
            -Evidence @($code | ForEach-Object { [pscustomobject]@{ App = (Get-Prop $_ 'properties.displayName' $_.name); Environment = (Get-EnvLabel $EnvMap (Get-Prop $_ 'properties.environmentId' '')); Owner = (Get-Prop $_ 'properties.ownerId' ''); SubType = (Get-Prop $_ 'properties.subType' '') } }) `
            -Recommendation 'Require code review and an allow-list for code apps and confirm they are only enabled in governed environments.'
    }

    # connector usage hotspots
    $use = New-Object System.Collections.ArrayList
    foreach ($r in ($apps + $flows)) {
        foreach ($c in @(Get-Prop $r 'properties.powerPlatformConnectors' @())) {
            $cid = [string]$c.connectorId
            [void]$use.Add([pscustomobject]@{ Resource = (Get-Prop $r 'properties.displayName' $r.name); Type = $r.type.Split('/')[1]; Environment = (Get-EnvLabel $EnvMap (Get-Prop $r 'properties.environmentId' '')); Owner = (Get-Prop $r 'properties.ownerId' ''); Connector = $cid; External = $ExternalDataConnectors.ContainsKey($cid) })
        }
    }
    $extUse = @($use | Where-Object External)
    if ($haveAssets) {
        Add-Finding -Id '8.6' -Title 'Apps and flows using external-service connectors' -Status $(if ($extUse.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src `
            -Value "$($extUse.Count) usage(s) across $(@($extUse | Select-Object -ExpandProperty Resource -Unique).Count) resource(s): $((($extUse | Group-Object Connector | Sort-Object Count -Descending | Select-Object -First 8 | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '))$partialNote" `
            -Evidence @($extUse | Select-Object -First $EvidenceRowLimit) `
            -Recommendation $(if ($extUse.Count -gt 0) { 'Review the data leaving the tenant through these connectors and confirm they are allowed by data policy.' } else { '' })
    }

    if ($haveAssets -and $Catalog.Count -gt 0) {
        $customIds = @{}
        foreach ($c in $Catalog.Values) { if ($c.Publisher -and $c.Publisher -notmatch '^Microsoft') { $customIds[$c.ConnectorId] = $c } }
        $thirdParty = @($use | Where-Object { $customIds.ContainsKey($_.Connector) })
        $deprecated = @($use | Where-Object { $Catalog.ContainsKey($_.Connector) -and $Catalog[$_.Connector].Deprecated })
        Add-Finding -Id '4.6' -Title 'Apps/flows using non-Microsoft or custom connectors' -Status $(if ($thirdParty.Count -gt 0) { 'Info' } else { 'Pass' }) -Source $src `
            -Value "$($thirdParty.Count) usage(s) of connectors published by someone other than Microsoft (includes custom connectors)" `
            -Evidence @($thirdParty | Select-Object -First $EvidenceRowLimit) -Recommendation 'Review custom connectors for authentication, ownership and endpoint restrictions.'
        if ($deprecated.Count -gt 0) {
            Add-Finding -Id '17.6' -Title 'Resources using deprecated connectors' -Status Warning -Source $src -Value "$($deprecated.Count) usage(s)" -Evidence @($deprecated | Select-Object -First $EvidenceRowLimit) `
                -Recommendation 'Plan migration away from deprecated connectors before retirement.'
        }
    }

    # flows
    $inDefault = @($flows | Where-Object { $e = ([string](Get-Prop $_ 'properties.environmentId' '')).ToLower(); $EnvMap.ContainsKey($e) -and $EnvMap[$e].Type -eq 'Default' })
    if ($flows.Count -gt 0) {
        Add-Finding -Id '8.1' -Title 'Flows living in the default environment' -Status $(if ($inDefault.Count -gt $DefaultEnvironmentAssetWarnThreshold) { 'Warning' } else { 'Info' }) -Source $src `
            -Value "$($inDefault.Count) of $($flows.Count) flows are in the default environment" -Recommendation 'Move business-critical flows to solution-aware production environments with service identities.'
        $trig = ($flows | Group-Object { Get-Prop $_ 'properties.trigger' '(built-in/manual/schedule)' } | Sort-Object Count -Descending | Select-Object -First 8 | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '
        Add-Finding -Id '8.2' -Title 'Flow trigger distribution (connector-based triggers only)' -Status Info -Source $src -Value $trig `
            -Recommendation 'The inventory does not expose HTTP request triggers. The finding Flows started by an HTTP request trigger covers them when the Dataverse flow definition scan runs; otherwise review flows with "When an HTTP request is received" manually.'
    }

    # sites
    if ($sites.Count -gt 0) {
        $anon = @($sites | Where-Object { [bool](Get-Prop $_ 'properties.anonymousAccessAllowed' $false) })
        $anonProd = @($anon | Where-Object { (Get-Prop $_ 'properties.siteType' '') -eq 'Production' })
        $st = if ($anonProd.Count -gt 0) { 'Warning' } else { 'Pass' }
        Add-Finding -Id '7.9' -Title 'Power Pages sites allowing anonymous access' -Status $st -Severity 'Critical' -Source $src `
            -Value "$($anon.Count) of $($sites.Count) sites allow anonymous access ($($anonProd.Count) production)" `
            -Evidence @($sites | ForEach-Object { [pscustomobject]@{ Site = (Get-Prop $_ 'properties.displayName' $_.name); Environment = (Get-EnvLabel $EnvMap (Get-Prop $_ 'properties.environmentId' '')); SiteType = (Get-Prop $_ 'properties.siteType' ''); Visibility = (Get-Prop $_ 'properties.siteVisibility' ''); Anonymous = (Get-Prop $_ 'properties.anonymousAccessAllowed' ''); Status = (Get-Prop $_ 'properties.status' ''); Url = (Get-Prop $_ 'properties.siteUrl' '') } }) `
            -Recommendation $(if ($st -ne 'Pass') { 'Review table permissions, web roles and form/list exposure on every anonymous site; enable WAF for production sites.' } else { '' })
    }
    return $use
}

# ------------------------------------------------------------------ owners via Microsoft Graph
function Test-Owners {
    param($Inv, $EnvMap, $AgentView)
    $src = "$GraphHost directoryObjects/getByIds (owner lookup)"
    $res = New-Object System.Collections.ArrayList
    foreach ($r in (Get-OkRows $Inv.Apps)) { [void]$res.Add([pscustomobject]@{ Kind = 'App'; Name = (Get-Prop $r 'properties.displayName' $r.name); Owner = [string](Get-Prop $r 'properties.ownerId' ''); Env = [string](Get-Prop $r 'properties.environmentId' ''); Type = $r.type }) }
    foreach ($r in (Get-OkRows $Inv.Flows)) { [void]$res.Add([pscustomobject]@{ Kind = 'Flow'; Name = (Get-Prop $r 'properties.displayName' $r.name); Owner = [string](Get-Prop $r 'properties.ownerId' ''); Env = [string](Get-Prop $r 'properties.environmentId' ''); Type = $r.type }) }
    foreach ($a in @($AgentView)) { [void]$res.Add([pscustomobject]@{ Kind = 'Agent'; Name = $a.Agent; Owner = $a.Owner; Env = $a.EnvironmentId; Type = 'agent'; Id = $a.Id }) }
    $noOwner = @($res | Where-Object { -not $_.Owner })
    $ids = @($res | Where-Object { $_.Owner } | Select-Object -ExpandProperty Owner -Unique)
    if ($ids.Count -eq 0) { return }
    $found = @{}
    for ($i = 0; $i -lt $ids.Count; $i += 1000) {
        $chunk = @($ids[$i..([Math]::Min($i + 999, $ids.Count - 1))])
        $r = Invoke-Api -Name 'Graph: directoryObjects/getByIds' -Method POST -Uri "https://$GraphHost/v1.0/directoryObjects/getByIds" -Body @{ ids = $chunk; types = @('user', 'servicePrincipal') } -Resource "https://$GraphHost"
        if (-not $r.Ok) { $script:OwnerLookupFailed = $true; Add-Unavailable '5.8' 'Owner lookup (orphaned assets)' $r $src; return }
        foreach ($o in @(Get-Prop $r.Data 'value' @())) {
            $found[[string]$o.id] = $o
            $nm = [string](Get-Prop $o 'displayName' '')
            if (-not $nm) { $nm = [string](Get-Prop $o 'userPrincipalName' '') }
            if ($nm) { $script:OwnerNames[([string]$o.id).ToLower()] = $nm }
            $upn = [string](Get-Prop $o 'userPrincipalName' '')
            if ($upn) { $script:OwnerUpns[([string]$o.id).ToLower()] = $upn }
        }
    }
    $missing = @($ids | Where-Object { -not $found.ContainsKey($_) })
    $missingSet = @{}
    foreach ($m0 in $missing) { $missingSet[$m0] = $true; $script:OwnerState[([string]$m0).ToLower()] = 'Deleted'; $script:OwnerNames[([string]$m0).ToLower()] = "(deleted account $(([string]$m0).Substring(0, [Math]::Min(8, ([string]$m0).Length))))" }
    # disabled users (batched, capped)
    $disabled = @{}
    $allUsers = @($ids | Where-Object { $found.ContainsKey($_) -and ((Get-Prop $found[$_] '@odata.type' '') -match 'user') })
    $users = @($allUsers | Select-Object -First 500)
    if ($allUsers.Count -gt $users.Count) { Add-Limitation 'Ownership' "Disabled-account checks covered $($users.Count) of $($allUsers.Count) distinct owners; deleted owners were checked for all of them." }
    for ($i = 0; $i -lt $users.Count; $i += 20) {
        $chunk = @($users[$i..([Math]::Min($i + 19, $users.Count - 1))])
        $reqs = @(); $n = 0
        foreach ($u in $chunk) { $n++; $reqs += @{ id = "$n"; method = 'GET'; url = "/users/$u`?`$select=id,accountEnabled" } }
        $b = Invoke-Api -Name 'Graph: $batch user accountEnabled' -Method POST -Uri "https://$GraphHost/v1.0/`$batch" -Body @{ requests = $reqs } -Resource "https://$GraphHost"
        if (-not $b.Ok) { break }
        foreach ($resp in @(Get-Prop $b.Data 'responses' @())) {
            if ($resp.status -eq 200 -and (Get-Prop $resp 'body.accountEnabled' $true) -eq $false) { $disabled[[string]$resp.body.id] = $true }
        }
    }
    foreach ($dk in @($disabled.Keys)) {
        $nm0 = $script:OwnerNames[([string]$dk).ToLower()]
        $script:OwnerState[([string]$dk).ToLower()] = 'Disabled'
        $script:OwnerNames[([string]$dk).ToLower()] = $(if ($nm0) { "$nm0 (disabled)" } else { '(disabled account)' })
    }
    $orphans = @($res | Where-Object { $_.Owner -and ($missingSet.ContainsKey($_.Owner) -or $disabled.ContainsKey($_.Owner)) })
    $script:OrphanedAssets = $orphans
    $ev = @($orphans | Select-Object -First $EvidenceRowLimit | ForEach-Object { [pscustomobject]@{ Kind = $_.Kind; Name = $_.Name; Environment = (Get-EnvLabel $EnvMap $_.Env); Owner = $_.Owner; Reason = $(if ($disabled.ContainsKey($_.Owner)) { 'Owner account disabled' } else { 'Owner not found (deleted)' }) } })
    $script:Kpi['Orphaned assets'] = $orphans.Count
    foreach ($m in @(@{ Id = '5.8'; K = $null; Also = @('17.1') }, @{ Id = '7.4'; K = 'App'; Also = @() }, @{ Id = '8.1'; K = 'Flow'; Also = @() }, @{ Id = '9.9'; K = 'Agent'; Also = @() })) {
        $subset = @(if ($m.K) { $orphans | Where-Object Kind -eq $m.K } else { $orphans })
        $tot = if ($m.K) { @($res | Where-Object Kind -eq $m.K).Count } else { $res.Count }
        $evSub = @(if ($m.K) { $ev | Where-Object Kind -eq $m.K } else { $ev })
        $label = if ($m.K) { "$($m.K.ToLower())s" } else { 'assets' }
        Add-Finding -Id $m.Id -AlsoCovers $m.Also -Title "Orphaned $label (owner deleted or disabled)" -Status $(if ($subset.Count -gt 0) { 'Fail' } else { 'Pass' }) -Source $src -RollupKey 'orphaned-assets' `
            -Value "$($subset.Count) of $tot $label have a deleted or disabled owner; $($noOwner.Count) assets report no owner" -Evidence $evSub `
            -Recommendation $(if ($subset.Count -gt 0) { 'Reassign ownership (PPAC, Reassign Copilot Agent API, or admin cmdlets) and add a leaver step to offboarding.' } else { '' })
    }
}

# ------------------------------------------------------------------ Entra / Graph
function Test-Entra {
    $src = "$GraphHost (Microsoft Graph)"
    $roles = @(
        @{ Name = 'Global Administrator'; Id = '62e90394-69f5-4237-9190-012177145e10'; Max = 5 }
        @{ Name = 'Power Platform Administrator'; Id = '11648597-926c-4cf3-9c36-bcebb0ba8dcc'; Max = 5 }
        @{ Name = 'Dynamics 365 Administrator'; Id = '44367163-eba1-44c3-98af-f5787879f96a'; Max = 5 }
    )
    foreach ($ro in $roles) {
        $a = Invoke-Api -Name "Graph: role assignments ($($ro.Name))" -Uri "https://$GraphHost/v1.0/roleManagement/directory/roleAssignments?`$filter=roleDefinitionId eq '$($ro.Id)'&`$expand=principal" -Resource "https://$GraphHost" -Paged
        if (-not $a.Ok) { Add-Unavailable '2.1' "Admin role members: $($ro.Name)" $a $src; continue }
        $active = @($a.Data)
        $e = Invoke-Api -Name "Graph: eligible assignments ($($ro.Name))" -Uri "https://$GraphHost/v1.0/roleManagement/directory/roleEligibilitySchedules?`$filter=roleDefinitionId eq '$($ro.Id)'" -Resource "https://$GraphHost" -Paged
        $elig = if ($e.Ok) { @($e.Data).Count } else { -1 }
        $users = @($active | Where-Object { (Get-Prop $_ 'principal.@odata.type' '') -match 'user' })
        foreach ($u in $users) { $pid_ = [string](Get-Prop $u 'principal.id' ''); if ($pid_) { $script:AdminPrincipalIds[$pid_] = $ro.Name } }
        $st = if ($users.Count -gt $ro.Max) { 'Fail' } elseif ($users.Count -gt 3 -and $ro.Name -ne 'Global Administrator') { 'Warning' } else { 'Pass' }
        Add-Finding -Id '2.1' -Title "$($ro.Name): active members" -Status $st -Severity 'Critical' -Source $src `
            -Value "$($users.Count) active user assignment(s) (threshold $($ro.Max)); eligible (PIM) assignments: $(if ($elig -ge 0) { $elig } else { 'not readable' })" `
            -Evidence @($users | ForEach-Object { [pscustomobject]@{ Role = $ro.Name; User = (Get-Prop $_ 'principal.userPrincipalName' ''); DisplayName = (Get-Prop $_ 'principal.displayName' '') } }) `
            -Recommendation $(if ($st -ne 'Pass') { 'Reduce standing assignments; use Environment Admin or System Administrator where possible and make the rest PIM-eligible.' } else { '' })
        if ($elig -ge 0) {
            $st2 = if ($users.Count -gt 0 -and $elig -eq 0) { 'Warning' } else { 'Pass' }
            Add-Finding -Id '2.2' -Title "$($ro.Name): PIM just-in-time usage" -Status $st2 -Severity 'Critical' -Source $src `
                -Value "Active=$($users.Count); eligible=$elig" `
                -Recommendation $(if ($st2 -ne 'Pass') { 'No eligible assignments found; convert standing assignments to PIM-eligible with MFA and approval.' } else { '' })
        }
    }
    $ca = Invoke-Api -Name 'Graph: conditional access policies' -Uri "https://$GraphHost/v1.0/identity/conditionalAccess/policies" -Resource "https://$GraphHost" -Paged
    if ($ca.Ok) {
        $pol = @($ca.Data | Where-Object { $_.state -eq 'enabled' })
        # A policy only counts when it actually requires MFA (built-in control or an authentication strength).
        $requiresMfa = { param($p) (@(Get-Prop $p 'grantControls.builtInControls' @()) -contains 'mfa') -or ($null -ne (Get-Prop $p 'grantControls.authenticationStrength')) }
        $coversAllUsers = { param($p) @(Get-Prop $p 'conditions.users.includeUsers' @()) -contains 'All' }
        $ppApps = @('475226c6-020e-4fb2-8a90-7a972cbfc1d4', '00000007-0000-0000-c000-000000000000', '7df0a125-d3be-4c96-aa54-591f83ff541c')
        $mfaAll = @($pol | Where-Object { @(Get-Prop $_ 'conditions.applications.includeApplications' @()) -contains 'All' -and (& $requiresMfa $_) })
        $ppTargeted = @($pol | Where-Object { (@(Get-Prop $_ 'conditions.applications.includeApplications' @()) | Where-Object { $ppApps -contains $_ }) -and (& $requiresMfa $_) })
        $mfaAllUsers = @($mfaAll | Where-Object { & $coversAllUsers $_ })
        $ppAllUsers = @($ppTargeted | Where-Object { & $coversAllUsers $_ })
        $st = if ($mfaAllUsers.Count -gt 0 -or $ppAllUsers.Count -gt 0) { 'Pass' } elseif ($mfaAll.Count -gt 0 -or $ppTargeted.Count -gt 0) { 'Warning' } else { 'Fail' }
        Add-Finding -Id '5.1' -Title 'Conditional Access requires MFA for all apps or targets Power Platform' -Status $st -Severity 'Critical' -Source $src `
            -Value "Enabled policies: $($pol.Count); MFA on all cloud apps: $($mfaAll.Count) ($($mfaAllUsers.Count) for all users); MFA targeting Power Apps/Dataverse/Flow service: $($ppTargeted.Count) ($($ppAllUsers.Count) for all users)" `
            -Evidence @(($mfaAll + $ppTargeted) | Select-Object -Unique | ForEach-Object { [pscustomobject]@{ Policy = $_.displayName; State = $_.state; AllUsers = [bool](& $coversAllUsers $_) } }) `
            -Recommendation $(switch ($st) {
                'Fail' { 'Create Conditional Access policies (MFA, compliant device) covering makers, admins and agent end users.' }
                'Warning' { 'MFA policies exist but only cover selected users or roles. Extend them to all users, or document who is intentionally excluded.' }
                default { 'Also verify exclusions, device compliance and legacy auth blocking manually.' }
            })
        # Legacy authentication (Exchange ActiveSync and other legacy clients) cannot do MFA. The Microsoft template blocks both client types for all users and all cloud apps.
        $blocks = { param($p) @(Get-Prop $p 'grantControls.builtInControls' @()) -contains 'block' }
        $allApps = { param($p) @(Get-Prop $p 'conditions.applications.includeApplications' @()) -contains 'All' }
        $blockAll = @($pol | Where-Object { (& $blocks $_) -and (& $allApps $_) -and (& $coversAllUsers $_) })
        $clientTypes = @($blockAll | ForEach-Object { @(Get-Prop $_ 'conditions.clientAppTypes' @()) } | ForEach-Object { ([string]$_).ToLower() } | Select-Object -Unique)
        $legacyTypes = @($clientTypes | Where-Object { $_ -in @('exchangeactivesync', 'other', 'all') })
        $legacyBlocked = ($clientTypes -contains 'all') -or (($clientTypes -contains 'exchangeactivesync') -and ($clientTypes -contains 'other'))
        $legacyPolicies = @($blockAll | Where-Object { @(Get-Prop $_ 'conditions.clientAppTypes' @()) | Where-Object { ([string]$_).ToLower() -in @('exchangeactivesync', 'other', 'all') } })
        Add-Finding -Id '5.1' -Title 'Conditional Access blocks legacy authentication' -Status $(if ($legacyBlocked) { 'Pass' } else { 'Info' }) -Severity 'Medium' -Source $src `
            -Value "Enabled policies that block access for all users and all cloud apps: $($blockAll.Count); legacy client types they cover: $(if ($legacyTypes.Count -gt 0) { $legacyTypes -join ', ' } else { 'none' })" `
            -Evidence @($legacyPolicies | ForEach-Object { [pscustomobject]@{ Policy = $_.displayName; State = $_.state; ClientAppTypes = (@(Get-Prop $_ 'conditions.clientAppTypes' @()) -join ', '); ExcludedUsersAndGroups = (@(Get-Prop $_ 'conditions.users.excludeUsers' @()).Count + @(Get-Prop $_ 'conditions.users.excludeGroups' @()).Count) } }) `
            -Detail 'Legacy authentication protocols do not support multifactor authentication, so Microsoft recommends blocking them with a Conditional Access policy for all users and all cloud apps that covers Exchange ActiveSync and other legacy clients (a break-glass account is usually excluded). Microsoft Entra security defaults also block legacy authentication, and this script does not read them, so an Info result is not proof that legacy authentication is allowed.' `
            -Recommendation $(if (-not $legacyBlocked) { 'Recommended: block legacy authentication with a Conditional Access policy (all users, all cloud apps, client apps Exchange ActiveSync and other clients, grant Block), or confirm that security defaults are on. Microsoft has also deprecated the legacy Office365 authentication type for Dataverse.' } else { '' })
    }
    else { Add-Unavailable '5.1' 'Conditional Access policies' $ca $src }
}

# ------------------------------------------------------------------ Dataverse
function Test-Dataverse {
    param($EnvMap)
    $targets = @(Get-DataverseTargets $EnvMap)
    if ($targets.Count -eq 0) { return }
    $admins = New-Object System.Collections.ArrayList; $audit = New-Object System.Collections.ArrayList
    $tx = New-Object System.Collections.ArrayList; $sol = New-Object System.Collections.ArrayList; $blocked = 0; $adminRead = 0; $viaTeam = 0; $teamPartial = 0
    foreach ($e in $targets) {
        $base = $e.Url.TrimEnd('/')
        $h = @{ 'OData-MaxVersion' = '4.0'; 'OData-Version' = '4.0' }
        $o = Invoke-Api -Name "Dataverse: organization ($($e.Name))" -Uri "$base/api/data/v9.2/organizations?`$select=name,isauditenabled,isuseraccessauditenabled,isreadauditenabled,auditretentionperiodv2" -Resource $base -ExtraHeaders $h
        if (-not $o.Ok) {
            $o = Invoke-Api -Name "Dataverse: organization basic ($($e.Name))" -Uri "$base/api/data/v9.2/organizations?`$select=name,isauditenabled" -Resource $base -ExtraHeaders $h
        }
        if (-not $o.Ok) { Add-EnvFact $e.Id 'DvAccess' $false; $blocked++; continue }
        Add-EnvFact $e.Id 'DvAccess' $true
        $org = @(Get-Prop $o.Data 'value' @()) | Select-Object -First 1
        [void]$audit.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; AuditEnabled = [bool](Get-Prop $org 'isauditenabled' $false); UserAccessAudit = Get-Prop $org 'isuseraccessauditenabled' $null; ReadAudit = Get-Prop $org 'isreadauditenabled' $null; RetentionDays = Get-Prop $org 'auditretentionperiodv2' $null })
        Add-EnvFact $e.Id 'DvAudit' ([bool](Get-Prop $org 'isauditenabled' $false))
        $r = Invoke-Api -Name "Dataverse: System Administrators ($($e.Name))" -Uri "$base/api/data/v9.2/roles?`$select=name&`$filter=name eq 'System Administrator'&`$expand=systemuserroles_association(`$select=fullname,domainname,isdisabled,accessmode,applicationid)" -Resource $base -ExtraHeaders $h
        if ($r.Ok) {
            $adminRead++
            $seen = @{}
            foreach ($role in @(Get-Prop $r.Data 'value' @())) {
                foreach ($u in @(Get-Prop $role 'systemuserroles_association' @())) {
                    if ($u.isdisabled -or $u.applicationid -or $u.accessmode -eq 4) { continue }
                    $key = [string]$u.domainname; if (-not $key) { $key = [string]$u.fullname }
                    if (-not $seen.ContainsKey($key)) { $seen[$key] = 1; [void]$admins.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; User = $u.fullname; Upn = $u.domainname; Via = 'Direct'; Team = '' }) }
                }
            }
            Add-EnvFact $e.Id 'SysAdmins' $seen.Count
            # People who hold the role only through a team. A failure here leaves the direct count as it is and marks the environment as partly read.
            try {
                $th = Get-TeamRoleHolder $e @('System Administrator')
                if (-not $th.Complete) { $teamPartial++ }
                foreach ($x in @($th.Rows)) {
                    $key = $x.Upn; if (-not $key) { $key = $x.User }
                    if ($seen.ContainsKey($key)) { continue }
                    $seen[$key] = 1; $viaTeam++
                    [void]$admins.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; User = $x.User; Upn = $x.Upn; Via = 'Team'; Team = $x.Team })
                }
                Add-EnvFact $e.Id 'SysAdmins' $seen.Count
            }
            catch { $teamPartial++; Write-Verbose "Administrators who hold the role through a team could not be added in $($e.Name): $($_.Exception.Message)" }
        }
        $t = Invoke-Api -Name "Dataverse: conversation transcripts ($($e.Name))" -Uri "$base/api/data/v9.2/conversationtranscripts?`$select=createdon&`$orderby=createdon asc&`$top=1&`$count=true" -Resource $base -ExtraHeaders $h
        if ($t.Ok) {
            $oldest = @(Get-Prop $t.Data 'value' @()) | Select-Object -First 1
            [void]$tx.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Count = [int](Get-Prop $t.Data '@odata.count' 0); Oldest = [string](Get-Prop $oldest 'createdon' ''); OldestAgeDays = (Get-DaysSince (Get-Prop $oldest 'createdon' '')); DeletionJob = (Get-TranscriptDeletionJob $e) })
        }
        $s = Invoke-Api -Name "Dataverse: solutions ($($e.Name))" -Uri "$base/api/data/v9.2/solutions?`$select=uniquename,friendlyname,ismanaged&`$filter=isvisible eq true" -Resource $base -Paged -ExtraHeaders $h
        if ($s.Ok) {
            $custom = @($s.Data | Where-Object { $_.uniquename -notin @('Default', 'Active', 'Basic', 'System') })
            [void]$sol.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Managed = @($custom | Where-Object ismanaged).Count; Unmanaged = @($custom | Where-Object { -not $_.ismanaged }).Count })
        }
    }
    $src = 'Dataverse Web API per environment (needs access to each environment)'
    $note = "$($targets.Count) environment(s) targeted" + $(if ($blocked -gt 0) { "; $blocked not accessible" } else { '' })
    if ($blocked -gt 0) { Add-Limitation 'Dataverse' "$blocked of $($targets.Count) targeted environments were not accessible to the signed-in user, so auditing, admin counts, transcripts and solutions are unknown for them." }
    if ($audit.Count -eq 0) { Add-Finding -Id '6.4' -Title 'Dataverse checks' -Status Unavailable -Detail "No environment was accessible ($note). Sign in with a user that has a role in the target environments." -Source $src; return }
    $offAudit = @($audit | Where-Object { -not $_.AuditEnabled })
    Add-Finding -Id '6.4' -Title 'Dataverse auditing enabled' -Status $(if ($offAudit.Count -gt 0) { 'Fail' } else { 'Pass' }) -Source $src -Value "Disabled in $($offAudit.Count) of $($audit.Count) environments ($note)" -Evidence @($audit) `
        -Recommendation $(if ($offAudit.Count -gt 0) { 'Turn on auditing and define retention (environment Settings > Audit settings).' } else { '' })
    # Retention and access logging in plain words, from the organization columns read above. Each customer decides these, so the finding is informational.
    try {
        $retRows = @($audit | ForEach-Object {
                $days = $_.RetentionDays
                # The two audit switches come from the same read as the retention period, so when either is present the read worked and a null period means none is stored.
                $orgRead = ($null -ne $_.UserAccessAudit) -or ($null -ne $_.ReadAudit)
                [pscustomobject]@{
                    Environment = $_.Environment; Type = $_.Type; Auditing = $(if ($_.AuditEnabled) { 'On' } else { 'Off' })
                    AccessLogging = $(if ($null -eq $_.UserAccessAudit) { 'Not read' } elseif ([bool]$_.UserAccessAudit) { 'On' } else { 'Off' })
                    ReadLogging = $(if ($null -eq $_.ReadAudit) { 'Not read' } elseif ([bool]$_.ReadAudit) { 'On' } else { 'Off' })
                    Retention = $(if ($null -ne $days) { $(if ([int]$days -lt 0) { 'Forever' } else { "$([int]$days) days" }) } elseif ($orgRead) { 'Not set' } else { 'Not read' })
                }
            })
        $forever = @($retRows | Where-Object Retention -eq 'Forever').Count
        $notSet = @($retRows | Where-Object Retention -eq 'Not set').Count
        $unread = @($retRows | Where-Object Retention -eq 'Not read').Count
        $access = @($retRows | Where-Object AccessLogging -eq 'On').Count
        $prod = @($audit | Where-Object { $_.Type -eq 'Production' -and $_.AuditEnabled })
        $noAccess = @($prod | Where-Object { $null -ne $_.UserAccessAudit -and -not [bool]$_.UserAccessAudit })
        $short = @($prod | Where-Object { $null -ne $_.RetentionDays -and [int]$_.RetentionDays -ge 0 -and [int]$_.RetentionDays -lt 365 })
        $retNote = "Audit data is kept forever in $forever of $($retRows.Count) environments and for a set number of days in $($retRows.Count - $forever - $notSet - $unread); no retention period is set in $notSet$(if ($unread -gt 0) { " and it was not read in $unread" }); user access logging is on in $access"
        Add-Finding -Id '6.4' -AlsoCovers @('16.3') -Title 'Dataverse audit retention and access logging' -Status Info -Source $src `
            -Value $retNote -Evidence $retRows `
            -Detail 'Retention is the organization audit retention period: a number of days, or forever. Not set means no period is stored for the environment, so the platform default applies; Audit settings in the Power Platform admin center show the period in effect. Access logging records when people sign in to Dataverse. Read logging records who reads records and can create a large volume of audit data. Each customer decides these settings, so this finding is informational.' `
            -Recommendation $(if ($noAccess.Count -gt 0 -or $short.Count -gt 0) { 'Recommended: in production environments, check that the audit retention period matches your policy and consider turning on user access logging, so sign-ins and changes to sensitive data can be traced.' } else { '' })
    }
    catch { Write-Verbose "Audit retention could not be summarized: $($_.Exception.Message)" }
    if ($adminRead -gt 0) {
        $perEnv = $admins | Group-Object Environment
        $worst = if ($perEnv) { ($perEnv | Measure-Object Count -Maximum).Maximum } else { 0 }
        $st = if ($worst -gt 10) { 'Fail' } elseif ($worst -gt 5) { 'Warning' } else { 'Pass' }
        $teamNote = ''
        if ($viaTeam -gt 0) { $teamNote += "; $viaTeam of the administrators hold the role only through a team" }
        if ($teamPartial -gt 0) { $teamNote += "; teams and their members could not be read in full in $teamPartial environment(s), so administrators who hold the role through a team may be missing" }
        # A clean result needs the team data too. Without it the count is a floor, so it is reported as not verified instead of passing.
        if ($st -eq 'Pass' -and $teamPartial -gt 0) { $st = 'Unavailable' }
        Add-Finding -Id '6.1' -Title 'Interactive System Administrators per environment' -Status $st -Severity 'Critical' -Source $src `
            -Value "Highest count: $(if ($teamPartial -gt 0) { 'at least ' })$worst (warn above 5, fail above 10); System Administrators read in $adminRead of $($audit.Count) accessible environment(s)$teamNote; $note" -Evidence @($admins | Select-Object -First $EvidenceRowLimit) `
            -Detail ('The Power Platform admin center administrator privileges recommendation (managed environments, preview) currently lists environments with more than 20 System Administrators. The thresholds here are stricter and are this script''s own. ' +
                'Each person is counted once: direct role assignments plus the members of teams that hold the role. Members of a Microsoft Entra group team are the people recorded in Dataverse, which are those who have signed in to the environment, so the real group can be larger and a person removed from the group can stay listed until their next sign-in.') `
            -Recommendation $(if ($st -eq 'Unavailable') { 'Make sure the signed-in user can read teams and team members in each environment, then run the review again.' } elseif ($st -ne 'Pass') { 'Replace System Administrator with least-privilege custom roles and review who holds the role in each environment listed in the evidence, including the teams that hold it.' } else { '' })
    }
    else { Add-Finding -Id '6.1' -Title 'Interactive System Administrators per environment' -Status Unavailable -Severity 'Critical' -Source $src -Detail "The System Administrator role members could not be read in any of the $($audit.Count) accessible environment(s). Needs a Dataverse role that can read security roles and users." }
    if ($tx.Count -gt 0) {
        $old = @($tx | Where-Object { $_.OldestAgeDays -gt 365 })
        $jobs = @($tx | Where-Object { $_.DeletionJob -ne 'No recurring job found' -and $_.DeletionJob -ne 'Not read' })
        $jobsUnread = @($tx | Where-Object { $_.DeletionJob -eq 'Not read' })
        $jobNote = "; a recurring bulk delete job for transcripts was found in $($jobs.Count) of $($tx.Count) environments" + $(if ($jobsUnread.Count -gt 0) { " ($($jobsUnread.Count) not readable)" } else { '' })
        Add-Finding -Id '6.5' -AlsoCovers @('16.3') -Title 'Conversation transcript retention' -Status $(if ($old.Count -gt 0) { 'Warning' } else { 'Info' }) -Severity 'Critical' -Source $src `
            -Value "Environments holding transcripts older than 365 days: $($old.Count) (counts are capped at 5000 by the API)$jobNote" -Evidence @($tx) `
            -Detail 'Retention only happens when something deletes old transcripts. The DeletionJob column shows recurring bulk delete jobs that target conversation transcripts: their state, what they delete and when they run next. A job that exists is not proof that it runs or removes everything, so check its history in the Power Platform admin center (Settings > Data management > Bulk deletion).' `
            -Recommendation 'Define and enforce transcript retention, restrict read access to the Conversation Transcript table and review for PII.'
    }
    if ($sol.Count -gt 0) {
        $bad = @($sol | Where-Object { $_.Type -eq 'Production' -and ($_.Unmanaged -gt 0 -or $_.Managed -eq 0) })
        Add-Finding -Id '13.1' -Title 'Production environments use managed solutions only' -Status $(if ($bad.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src `
            -Value "$($bad.Count) production environment(s) have unmanaged solutions or no managed solutions" -Evidence @($sol) `
            -Recommendation $(if ($bad.Count -gt 0) { 'Deploy managed solutions through pipelines; do not build directly in production.' } else { '' })
    }
}

# ------------------------------------------------------------------ Dataverse environment security settings
# The organization columns behind PPAC > environment > Settings > Product > Privacy + Security, plus the guest access setting.
# Column names are the Dataverse logical names (restrictGuestUserAccess really is camel case).
function Get-DataverseOrgSecurity {
    param([string]$Base, [string]$EnvName, [hashtable]$Headers)
    $groups = [ordered]@{
        Network = @('enableipbasedfirewallrule', 'enableipbasedfirewallruleinauditmode', 'allowediprangeforfirewall', 'enableipbasedcookiebinding')
        Guest = @('restrictGuestUserAccess')
        Web = @('iscontentsecuritypolicyenabled', 'iscontentsecuritypolicyenabledforcanvas', 'contentsecuritypolicyreporturi', 'sessiontimeoutenabled', 'sessiontimeoutinmins', 'inactivitytimeoutenabled', 'inactivitytimeoutinmins')
    }
    $values = @{}
    $read = New-Object System.Collections.ArrayList
    $all = @($groups.Values | ForEach-Object { $_ })
    $r = Invoke-Api -Name "Dataverse: security settings ($EnvName)" -Uri "$Base/api/data/v9.2/organizations?`$select=$($all -join ',')" -Resource $Base -ExtraHeaders $Headers
    if ($r.Ok) {
        $org = @(Get-Prop $r.Data 'value' @()) | Select-Object -First 1
        foreach ($c in $all) { $values[$c] = Get-Prop $org $c $null }
        foreach ($g in $groups.Keys) { [void]$read.Add($g) }
    }
    elseif ($r.Status -eq 400) {
        # The service rejected a column it does not know, so ask for each group alone and lose only that group.
        foreach ($g in $groups.Keys) {
            $rg = Invoke-Api -Name "Dataverse: security settings, $g ($EnvName)" -Uri "$Base/api/data/v9.2/organizations?`$select=$($groups[$g] -join ',')" -Resource $Base -ExtraHeaders $Headers
            if (-not $rg.Ok) { continue }
            $org = @(Get-Prop $rg.Data 'value' @()) | Select-Object -First 1
            foreach ($c in $groups[$g]) { $values[$c] = Get-Prop $org $c $null }
            [void]$read.Add($g)
        }
    }
    return [pscustomobject]@{ Values = $values; Read = @($read) }
}

function Test-DataverseEnvironmentSecurity {
    param($EnvMap)
    $targets = @(Get-DataverseTargets $EnvMap)
    if ($targets.Count -eq 0) { return }
    $src = 'Dataverse organization table per environment (needs access to each environment)'
    $rows = New-Object System.Collections.ArrayList
    $readBy = @{ Network = 0; Guest = 0; Web = 0 }
    $skipped = 0
    $onOff = { param($x) if ($null -eq $x) { 'Not reported' } elseif ([bool]$x) { 'On' } else { 'Off' } }
    $csp = { param($enforced, $reporting) if ($null -eq $enforced) { 'Not reported' } elseif ([bool]$enforced) { 'Enforced' } elseif ($reporting) { 'Report-only' } else { 'Off' } }
    $timeout = { param($on, $mins) if ($null -eq $on) { 'Not reported' } elseif ([bool]$on) { $(if ($mins) { "On ($mins min)" } else { 'On' }) } else { 'Off' } }
    foreach ($e in $targets) {
        $facts = $script:EnvFacts[([string]$e.Id).ToLower()]
        if ($null -ne $facts -and $facts.ContainsKey('DvAccess') -and -not [bool]$facts['DvAccess']) { $skipped++; continue }
        $s = Get-DataverseOrgSecurity -Base $e.Url.TrimEnd('/') -EnvName $e.Name -Headers (Get-DataverseHeaders)
        if ($s.Read.Count -eq 0) { $skipped++; continue }
        foreach ($g in $s.Read) { $readBy[$g]++ }
        $v = $s.Values
        $firewall = 'Not reported'
        $enabled = $v['enableipbasedfirewallrule']
        $auditOnly = $v['enableipbasedfirewallruleinauditmode']
        if ($null -ne $enabled) {
            $firewall = if (-not [bool]$enabled) { 'Off' } elseif ($null -eq $auditOnly) { 'On' } elseif ([bool]$auditOnly) { 'Audit-only' } else { 'Enforced' }
        }
        $ranges = $null
        if ($null -ne $v['allowediprangeforfirewall']) { $ranges = @(([string]$v['allowediprangeforfirewall']) -split ',' | Where-Object { $_.Trim() }).Count }
        $guest = 'Not reported'
        if ($null -ne $v['restrictGuestUserAccess']) {
            $guest = if ([bool]$v['restrictGuestUserAccess']) { 'Restricted' } else { 'Allowed' }
            Add-EnvFact $e.Id 'GuestRestricted' ([bool]$v['restrictGuestUserAccess'])
        }
        $reporting = -not [string]::IsNullOrWhiteSpace([string]$v['contentsecuritypolicyreporturi'])
        [void]$rows.Add([pscustomobject]@{
                Environment = $e.Name; Type = $e.Type; Managed = $(if ($e.IsManaged) { 'Yes' } else { 'No' })
                IpFirewall = $firewall; AllowedIpRanges = $ranges; IpCookieBinding = (& $onOff $v['enableipbasedcookiebinding']); GuestAccess = $guest
                CspModelDriven = (& $csp $v['iscontentsecuritypolicyenabled'] $reporting); CspCanvas = (& $csp $v['iscontentsecuritypolicyenabledforcanvas'] $reporting)
                SessionTimeout = (& $timeout $v['sessiontimeoutenabled'] $v['sessiontimeoutinmins']); InactivityTimeout = (& $timeout $v['inactivitytimeoutenabled'] $v['inactivitytimeoutinmins'])
            })
    }
    if ($rows.Count -eq 0) {
        $why = "No targeted environment could be read ($skipped not accessible). Sign in with a user that has a role in the target environments."
        Add-Finding -Id '6.6' -Title 'IP firewall, cookie binding, content security policy and session settings' -Status Unavailable -Severity 'Medium' -Source $src -Detail $why
        Add-Finding -Id '5.7' -Title 'Guest access to Dataverse restricted per environment' -Status Unavailable -Severity 'Medium' -Source $src -Detail $why
        return
    }
    $note = "$($rows.Count) environment(s) read" + $(if ($skipped -gt 0) { "; $skipped not accessible" } else { '' })
    $optional = 'This is optional and each customer decides. '

    # 5.7 guest access: Microsoft restricts it by default for new environments, so only older ones usually differ.
    if ($readBy.Guest -gt 0) {
        $g = @($rows | Where-Object { $_.GuestAccess -ne 'Not reported' })
        $open = @($g | Where-Object GuestAccess -eq 'Allowed')
        $openCore = @($open | Where-Object { $_.Type -in @('Production', 'Default') })
        $st = if ($openCore.Count -gt 0) { 'Warning' } elseif ($open.Count -gt 0) { 'Info' } else { 'Pass' }
        Add-Finding -Id '5.7' -Title 'Guest access to Dataverse restricted per environment' -Status $st -Severity 'Medium' -Source $src `
            -Value "Guest access is allowed in $($open.Count) of $($g.Count) environments ($($openCore.Count) of them production or default); $note" `
            -Evidence @($g | Select-Object Environment, Type, GuestAccess) `
            -Detail 'The setting (restrictGuestUserAccess) only controls guest access to Dataverse. It does not override Microsoft Entra external collaboration settings or Conditional Access.' `
            -Recommendation $(if ($st -ne 'Pass') { 'Recommended: restrict guest access to Dataverse in production and default environments unless guests need it there (PPAC > Security > Identity and access > Guest access). Allowing it in development or test environments for partner collaboration is a supported pattern.' } else { '' })
    }
    else { Add-Finding -Id '5.7' -Title 'Guest access to Dataverse restricted per environment' -Status Unavailable -Severity 'Medium' -Source $src -Detail 'The restrictGuestUserAccess column could not be read in any environment.' }

    # 6.6 IP firewall and cookie binding: both are Managed Environments features, so only managed production environments are measured.
    if ($readBy.Network -gt 0) {
        $n = @($rows | Where-Object { $_.IpFirewall -ne 'Not reported' })
        if ($n.Count -gt 0) {
            $mp = @($n | Where-Object { $_.Type -eq 'Production' -and $_.Managed -eq 'Yes' })
            $enf = @($mp | Where-Object IpFirewall -eq 'Enforced')
            $aud = @($mp | Where-Object IpFirewall -eq 'Audit-only')
            $enfAll = @($n | Where-Object IpFirewall -eq 'Enforced')
            $st = if ($mp.Count -gt 0 -and $enf.Count -eq $mp.Count) { 'Pass' } else { 'Info' }
            $val = if ($mp.Count -eq 0) { "No managed production environment among the $($n.Count) read, and the IP firewall needs Managed Environments; enforced in $($enfAll.Count) of $($n.Count) environments" }
            else { "Enforced in $($enf.Count) of $($mp.Count) managed production environment(s) ($($aud.Count) audit-only); enforced in $($enfAll.Count) of $($n.Count) environments overall" }
            Add-Finding -Id '6.6' -Title 'IP firewall on managed production environments' -Status $st -Severity 'Medium' -Source $src -Value "$val; $note" `
                -Evidence @($n | Select-Object Environment, Type, Managed, IpFirewall, AllowedIpRanges) `
                -Detail ($optional + 'The IP firewall is a Managed Environments feature, and users in a protected environment also need specific Microsoft 365 licenses.') `
                -Recommendation $(if ($st -ne 'Pass' -and $mp.Count -gt 0) { 'Recommended: consider the IP firewall for managed production environments that hold sensitive data. Try it in a test environment, run audit-only in production for at least a week, then enforce it (PPAC > Security > Identity and access > IP firewall).' } else { '' })
        }
        $c = @($rows | Where-Object { $_.IpCookieBinding -ne 'Not reported' })
        if ($c.Count -gt 0) {
            $cp = @($c | Where-Object { $_.Type -eq 'Production' -and $_.Managed -eq 'Yes' })
            $cOn = @($cp | Where-Object IpCookieBinding -eq 'On')
            $cAll = @($c | Where-Object IpCookieBinding -eq 'On')
            $st = if ($cp.Count -gt 0 -and $cOn.Count -eq $cp.Count) { 'Pass' } else { 'Info' }
            $val = if ($cp.Count -eq 0) { "No managed production environment among the $($c.Count) read, and cookie binding needs Managed Environments; on in $($cAll.Count) of $($c.Count) environments" }
            else { "On in $($cOn.Count) of $($cp.Count) managed production environment(s); on in $($cAll.Count) of $($c.Count) environments overall" }
            Add-Finding -Id '6.6' -Title 'IP address-based cookie binding on managed production environments' -Status $st -Severity 'Medium' -Source $src -Value "$val; $note" `
                -Evidence @($c | Select-Object Environment, Type, Managed, IpCookieBinding) `
                -Detail ($optional + 'Cookie binding is a Managed Environments feature. Users sign in again when their IP address changes, for example when a VPN turns on or off.') `
                -Recommendation $(if ($st -ne 'Pass' -and $cp.Count -gt 0) { 'Recommended: consider IP address-based cookie binding for managed production environments so a stolen session cookie cannot be replayed from another network (PPAC > environment > Settings > Product > Privacy + Security).' } else { '' })
        }
    }
    else { Add-Finding -Id '6.6' -Title 'IP firewall and cookie binding on managed production environments' -Status Unavailable -Severity 'Medium' -Source $src -Detail 'The IP firewall and cookie binding columns could not be read in any environment.' }

    # 6.6 content security policy and session timeouts: measured on production environments, managed or not.
    if ($readBy.Web -gt 0) {
        $w = @($rows | Where-Object { $_.CspModelDriven -ne 'Not reported' })
        if ($w.Count -gt 0) {
            $wp = @($w | Where-Object Type -eq 'Production')
            $md = @($wp | Where-Object CspModelDriven -eq 'Enforced')
            $cv = @($wp | Where-Object CspCanvas -eq 'Enforced')
            $ro = @($wp | Where-Object { $_.CspModelDriven -eq 'Report-only' -or $_.CspCanvas -eq 'Report-only' })
            $full = @($wp | Where-Object { $_.CspModelDriven -eq 'Enforced' -and $_.CspCanvas -eq 'Enforced' })
            $st = if ($wp.Count -gt 0 -and $full.Count -eq $wp.Count) { 'Pass' } else { 'Info' }
            $val = if ($wp.Count -eq 0) { "No production environment among the $($w.Count) read" }
            else { "Enforced for model-driven apps in $($md.Count) and for canvas apps in $($cv.Count) of $($wp.Count) production environment(s); $($ro.Count) in report-only mode" }
            Add-Finding -Id '6.6' -Title 'Content security policy enforced on production environments' -Status $st -Severity 'Medium' -Source $src -Value "$val; $note" `
                -Evidence @($w | Select-Object Environment, Type, CspModelDriven, CspCanvas) `
                -Detail ($optional + 'Enforcing a policy can block scenarios that violate it, so Microsoft suggests enforcing in development or test first, report-only in production, then enforcing in production.') `
                -Recommendation $(if ($st -ne 'Pass' -and $wp.Count -gt 0) { 'Recommended: enforce the content security policy in development and test, run report-only in production, then enforce it in production once no violations are reported (PPAC > environment > Settings > Product > Privacy + Security).' } else { '' })
        }
        $t = @($rows | Where-Object { $_.SessionTimeout -ne 'Not reported' })
        if ($t.Count -gt 0) {
            $tp = @($t | Where-Object Type -eq 'Production')
            $sOn = @($tp | Where-Object { $_.SessionTimeout -like 'On*' })
            $iOn = @($tp | Where-Object { $_.InactivityTimeout -like 'On*' })
            $st = if ($tp.Count -gt 0 -and $sOn.Count -eq $tp.Count -and $iOn.Count -eq $tp.Count) { 'Pass' } else { 'Info' }
            $val = if ($tp.Count -eq 0) { "No production environment among the $($t.Count) read" }
            else { "Session expiration on in $($sOn.Count) and inactivity timeout on in $($iOn.Count) of $($tp.Count) production environment(s)" }
            Add-Finding -Id '6.6' -Title 'Session expiration and inactivity timeout on production environments' -Status $st -Severity 'Medium' -Source $src -Value "$val; $note" `
                -Evidence @($t | Select-Object Environment, Type, SessionTimeout, InactivityTimeout) `
                -Detail ($optional + 'By default the Microsoft Entra session policy governs sessions and there is no inactivity timeout. These settings do not apply to canvas apps.') `
                -Recommendation $(if ($st -ne 'Pass' -and $tp.Count -gt 0) { 'Recommended: consider a session length and an inactivity timeout for production environments that hold sensitive data (PPAC > environment > Settings > Product > Privacy + Security).' } else { '' })
        }
    }
    else { Add-Finding -Id '6.6' -Title 'Content security policy and session timeouts on production environments' -Status Unavailable -Severity 'Medium' -Source $src -Detail 'The content security policy and session timeout columns could not be read in any environment.' }
}

# ------------------------------------------------------------------ capacity and licensing
function Test-Capacity {
    $src = 'api.powerplatform.com licensing/tenantCapacity'
    $r = Invoke-Api -Name 'Licensing: tenant capacity' -Uri "https://$PowerPlatformApiHost/licensing/tenantCapacity?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost"
    if ($r.Ok) {
        $caps = @(Get-Prop $r.Data 'tenantCapacities' @())
        $ev = New-Object System.Collections.ArrayList
        $worst = 0
        foreach ($c in $caps) {
            $total = [double](Get-Prop $c 'totalCapacity' 0); $used = [double](Get-Prop $c 'consumption.actual' 0)
            $pct = if ($total -gt 0) { [math]::Round(100 * $used / $total, 1) } else { $null }
            if ($null -ne $pct -and $pct -gt $worst -and [string]$c.capacityType -in @('Database', 'File', 'Log')) { $worst = $pct }
            [void]$ev.Add([pscustomobject]@{ CapacityType = [string]$c.capacityType; Units = [string]$c.capacityUnits; Total = $total; Consumed = $used; PercentUsed = $pct; Status = [string]$c.status })
        }
        $st = if ($worst -gt 100) { 'Fail' } elseif ($worst -gt 85) { 'Warning' } else { 'Pass' }
        Add-Finding -Id '15.3' -Title 'Dataverse capacity (database, file, log)' -Status $st -Source $src -Value "Highest consumption of database/file/log capacity: $worst%" -Evidence $ev.ToArray() `
            -Recommendation $(if ($st -ne 'Pass') { 'Reclaim storage (transcripts, audit, attachments) or purchase capacity; over-capacity can block backups and environment operations.' } else { '' })
        $script:Kpi['Highest Dataverse capacity use %'] = $worst
    }
    else { Add-Unavailable '15.3' 'Tenant capacity' $r $src }
    $w = Invoke-Api -Name 'Licensing: storage warnings' -Uri "https://$PowerPlatformApiHost/licensing/storageWarning/getAllStorageWarnings?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost"
    if ($w.Ok) {
        $docs = @(Get-Prop $w.Data 'value' @($w.Data))
        Add-Finding -Id '15.3' -Title 'Storage warning thresholds configured' -Status Info -Source 'api.powerplatform.com licensing/storageWarning' -Value "$($docs.Count) threshold document(s) returned"
    }
    $b = Invoke-Api -Name 'Licensing: billing policies' -Uri "https://$PowerPlatformApiHost/licensing/billingPolicies?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged
    if ($b.Ok) {
        $pol = @($b.Data)
        $off = @($pol | Where-Object { $_.status -eq 'Disabled' })
        Add-Finding -Id '15.2' -Title 'Pay-as-you-go billing policies' -Status Info -Source 'api.powerplatform.com licensing/billingPolicies' `
            -Value "$($pol.Count) billing polic(ies); $($off.Count) disabled" -Evidence @($pol | ForEach-Object { [pscustomobject]@{ Name = $_.name; Id = $_.id; Status = $_.status; Location = $_.location; Subscription = (Get-Prop $_ 'billingInstrument.subscriptionId' ''); LastModified = $_.lastModifiedOn } }) `
            -Recommendation 'Confirm budgets, caps and alerts exist for each linked Azure subscription (Azure Cost Management) and for Copilot Studio credits; caps are not readable through this API.'
    }
    else { Add-Unavailable '15.2' 'Billing policies' $b 'api.powerplatform.com licensing/billingPolicies' }
}


# ------------------------------------------------------------------ usage and adoption (highest used / not used)
$script:Usage = [ordered]@{}
$script:AdvisorData = @{}

function Add-UsageList {
    param([string]$Key, [string]$Title, [string]$Note, [object[]]$Rows, [string]$Metric = '', [string]$Group = '')
    $clean = @($Rows | Where-Object { $null -ne $_ })
    $script:Usage[$Key] = [pscustomobject]@{ Key = $Key; Title = $Title; Note = $Note; Rows = $clean; Metric = $Metric; Group = $Group }
}

function Get-ResourceKind {
    param([string]$Type)
    if ($Type -match 'flow|workflow|automation') { return 'Flow' }
    if ($Type -match 'site|portal|website') { return 'Site' }
    if ($Type -match 'bot|agent|copilot') { return 'Agent' }
    if ($Type -match 'app') { return 'App' }
    if ($Type) { return $Type }
    return 'Other'
}

function Get-RunStart {
    param($Run)
    foreach ($p in 'startTime', 'start', 'createdOn', 'createdon', 'properties.startTime', 'properties.start', 'triggerTime') {
        $v = Get-Prop $Run $p
        if ($v) { try { return [datetime]$v } catch { Write-Verbose "Unrecognized run time '$v'" } }
    }
    return $null
}

function ConvertTo-RunList {
    param($Data)
    if ($null -eq $Data) { return @() }
    if ($Data -is [array]) { return @($Data) }
    foreach ($p in 'value', 'runs', 'objectResult') {
        $v = Get-Prop $Data $p
        if ($null -ne $v) { return @($v) }
    }
    if ($null -ne (Get-RunStart $Data)) { return @($Data) }
    return @()
}

function Get-FlowRunStats {
    param($Inv, $EnvMap)
    $flows = @(Get-OkRows $Inv.Flows | Where-Object { $_.type -eq 'microsoft.powerautomate/cloudflows' -and (Get-Prop $_ 'properties.workflowEntityId') })
    $total = $flows.Count
    $cand = @($flows | Where-Object {
            $k = ([string](Get-Prop $_ 'properties.environmentId' '')).ToLower()
            $EnvMap.ContainsKey($k) -and $EnvMap[$k].DataverseId
        } | Sort-Object { ConvertTo-SortableDate (Get-Prop $_ 'properties.lastModifiedAt' '') } -Descending | Select-Object -First $FlowRunSampleLimit)
    $stats = New-Object System.Collections.ArrayList
    $errors = 0; $consecutive = 0; $first = $null
    $since = (Get-Date).AddDays(-$UsageLookbackDays)
    foreach ($f in $cand) {
        $envId = [string](Get-Prop $f 'properties.environmentId' '')
        $wid = [string](Get-Prop $f 'properties.workflowEntityId' '')
        $r = Invoke-Api -Name "PowerAutomate: flow runs ($($f.name))" -Uri "https://$PowerPlatformApiHost/powerautomate/environments/$envId/flowRuns?workflowId=$wid&api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost"
        if (-not $r.Ok) {
            $errors++; $consecutive++
            if (-not $first) { $first = $r }
            if ($consecutive -ge 8) { break }
            continue
        }
        $consecutive = 0
        $runs = @(ConvertTo-RunList $r.Data)
        $inWindow = @($runs | Where-Object { $s = Get-RunStart $_; $s -and $s -ge $since })
        $failed = @($inWindow | Where-Object { "$(Get-Prop $_ 'status' (Get-Prop $_ 'properties.status' (Get-Prop $_ 'result' '')))" -match 'Fail' })
        $last = $null
        foreach ($x in $runs) { $s = Get-RunStart $x; if ($s -and (-not $last -or $s -gt $last)) { $last = $s } }
        [void]$stats.Add([pscustomobject]@{
                Flow = [string](Get-Prop $f 'properties.displayName' $f.name); Environment = (Get-EnvLabel $EnvMap $envId); Owner = [string](Get-Prop $f 'properties.ownerId' '')
                Trigger = [string](Get-Prop $f 'properties.trigger' ''); Runs = $inWindow.Count; Failed = $failed.Count; LastRun = $last; LastModified = [string](Get-Prop $f 'properties.lastModifiedAt' '')
            })
    }
    return [pscustomobject]@{ Stats = $stats.ToArray(); Total = $total; Sampled = $cand.Count; Errors = $errors; FirstError = $first }
}

function Get-AppReach {
    param($Inv, $EnvMap)
    $rows = New-Object System.Collections.ArrayList
    $envIds = @(Get-OkRows $Inv.Apps | Group-Object { ([string](Get-Prop $_ 'properties.environmentId' '')).ToLower() } | Sort-Object Count -Descending | Select-Object -First $MaxAppSharingEnvironments | ForEach-Object Name)
    $fails = 0
    foreach ($e in $envIds) {
        if (-not $e) { continue }
        $r = Invoke-Api -Name "PowerApps: admin apps ($(Get-EnvLabel $EnvMap $e))" -Uri "https://$PowerPlatformApiHost/powerapps/environments/$e/apps?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged
        if (-not $r.Ok) { $fails++; continue }
        foreach ($a in @($r.Data)) {
            $p = Get-Prop $a 'properties'
            $conns = @(Get-Prop $p 'connectionReferences' @())
            [void]$rows.Add([pscustomobject]@{
                    App = [string](Get-Prop $p 'displayName' $a.name); Environment = (Get-EnvLabel $EnvMap $e); Owner = [string](Get-Prop $p 'owner.displayName' ''); OwnerUpn = [string](Get-Prop $p 'owner.userPrincipalName' '')
                    SharedUsers = [int](Get-Prop $p 'sharedUsersCount' 0); SharedGroups = [int](Get-Prop $p 'sharedGroupsCount' 0)
                    PremiumConnectors = @($conns | Where-Object { (Get-Prop $_ 'apiTier' '') -eq 'Premium' }).Count; CustomConnectors = @($conns | Where-Object { [bool](Get-Prop $_ 'isCustomApiConnection' $false) }).Count
                    LastModified = [string](Get-Prop $p 'lastModifiedTime' ''); Created = [string](Get-Prop $p 'createdTime' '')
                })
        }
    }
    return [pscustomobject]@{ Rows = $rows.ToArray(); Environments = $envIds.Count; Failed = $fails }
}

# ---- Copilot credit consumption by agent: the Copilot Credit usage report (public preview)
# The older entitlement insight call (GET licensing/entitlements/MCSMessages/resources) is marked deprecated in the Power Platform API reference, lists no delegated
# permission, and can answer HTTP 403 with no message to a sign-in that Microsoft Learn says should work. Microsoft Learn documents the usage report API for this data
# ("Tutorial: Download Copilot Credit usage reports programmatically"): submit a report (202 with Location and Retry-After), poll the operation until it succeeded,
# download the JSON file. It is a POST only because the service builds the report asynchronously; it reads consumption and changes nothing in the tenant. It needs a
# signed-in user with the Global Administrator, Power Platform Administrator or Dynamics 365 Administrator role, so it is the fallback when the older call is refused.
function New-CreditReportResult {
    param([bool]$Ok, [int]$Status = 0, [string]$Message = '', [string]$Stage = '', $Items = @(), [string]$From = '', [string]$To = '', [int]$Rows = 0)
    return [pscustomobject]@{ Ok = $Ok; Status = $Status; Error = $Message; Stage = $Stage; Data = $Items; Items = $Items; From = $From; To = $To; Rows = $Rows; Truncated = $false }
}

# The operation and file addresses come from the service, so a token is sent only to an https address on the Power Platform API host that is a report operation or file.
function Resolve-CreditReportUrl {
    param([string]$Location, [string]$Kind)
    if ([string]::IsNullOrWhiteSpace($Location)) { return $null }
    $l = $Location.Trim()
    if ($l.StartsWith('/')) { $l = "https://$PowerPlatformApiHost$l" }
    $u = $null
    if (-not [uri]::TryCreate($l, [System.UriKind]::Absolute, [ref]$u)) { return $null }
    if ($u.Scheme -ne 'https' -or $u.UserInfo -or $u.Fragment -or $u.Port -ne 443 -or $u.DnsSafeHost -ne ([string]$PowerPlatformApiHost).ToLower()) { return $null }
    if ($u.AbsolutePath -notmatch "^/copilotstudio/licensing/reports/[A-Za-z]+/$Kind/[A-Za-z0-9._-]+$") { return $null }
    return $u.AbsoluteUri
}

function Get-ReportWait {
    param($Headers, [int]$Default = 60)
    $v = Get-HeaderValue $Headers @('Retry-After')
    $n = 0
    if ($v -and [int]::TryParse($v, [ref]$n) -and $n -ge 1) { return [Math]::Min($n, 900) }
    return $Default
}

# Waits in slices of up to 10 seconds and says what it waits for, so a wait of several minutes never looks like a hang.
function Wait-CreditReport {
    param([int]$Seconds)
    Write-StepNote "Copilot Credit usage report: the service builds it in the background and asks to be checked again in $Seconds s; waiting."
    $left = $Seconds
    while ($left -gt 0) {
        $slice = [Math]::Min($left, 10)
        Start-Sleep -Seconds $slice
        $left -= $slice
        if ($left -gt 0) { Write-StepNote "Copilot Credit usage report: still waiting, $left s left." }
    }
}

# Returns Ok with Items shaped like the rows of the older call (resourceId, environmentId, unit, consumed, metadata.Feature and metadata.ProductName), highest first,
# or the stage that failed with the service's own status and message. Credits are the billed plus the non-billed credits of each row.
function Get-CopilotCreditReport {
    param([int]$Days)
    $res = "https://$PowerPlatformApiHost"
    $base = "$res/copilotstudio/licensing/reports/FeatureDetailsPerResource"
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $today = (Get-Date).ToUniversalTime().Date
    # The service reports complete UTC days and keeps 30 days; 29 stays clear of the edge of that window.
    $from = $today.AddDays(-[Math]::Max(1, [Math]::Min($Days, 29))).ToString('yyyy-MM-dd', $inv)
    $to = $today.AddDays(-1).ToString('yyyy-MM-dd', $inv)
    $sub = Invoke-Api -Name 'Licensing: Copilot Credit usage report, submit (FeatureDetailsPerResource)' -Method POST -Uri "${base}?api-version=$ApiVersion" -Body @{ startDate = $from; endDate = $to; granularity = 'Summary'; format = 'json' } -Resource $res -NoRetry
    if (-not $sub.Ok) {
        $msg = $sub.Error
        if ($sub.Status -eq 429) { $ra = Get-HeaderValue $sub.Headers @('Retry-After'); if ($ra) { $msg = "$msg Retry-After: $(Protect-ErrorText $ra 20) seconds." } }
        return (New-CreditReportResult $false $sub.Status $msg 'submit' -From $from -To $to)
    }
    $opUrl = Resolve-CreditReportUrl (Get-HeaderValue $sub.Headers @('Location')) 'operations'
    if (-not $opUrl) { return (New-CreditReportResult $false 202 'The service accepted the report request but did not return a usable report operation address (Location header), so the report cannot be followed.' 'submit' -From $from -To $to) }
    $wait = Get-ReportWait $sub.Headers
    $waited = 0
    $budget = 900
    $done = $null
    while ($null -eq $done) {
        if ($waited + $wait -gt $budget) { return (New-CreditReportResult $false 0 "The report was still being generated after $waited s, so the run stopped waiting (limit $budget s). Run the script again later." 'poll' -From $from -To $to) }
        Wait-CreditReport $wait
        $waited += $wait
        $p = Invoke-Api -Name 'Licensing: Copilot Credit usage report, status (FeatureDetailsPerResource)' -Uri $opUrl -Resource $res
        if (-not $p.Ok) { return (New-CreditReportResult $false $p.Status $p.Error 'poll' -From $from -To $to) }
        $state = [string](Get-Prop $p.Data 'status' '')
        if ($state -eq 'Running') { $wait = Get-ReportWait $p.Headers; continue }
        if ($state -eq 'Succeeded') { $done = $p; continue }
        if ($state -eq 'Failed') { return (New-CreditReportResult $false 200 "The service could not generate the report: $(Protect-ErrorText ([string](Get-Prop $p.Data 'error' 'no reason given')) 200)" 'poll' -From $from -To $to) }
        return (New-CreditReportResult $false 200 "The report operation returned an unexpected status ('$(Protect-ErrorText $state 40)')." 'poll' -From $from -To $to)
    }
    $fileName = [string](Get-Prop $done.Data 'fileName' '')
    $fileUrl = Resolve-CreditReportUrl (Get-HeaderValue $done.Headers @('Location')) 'files'
    if (-not $fileUrl -and $fileName -match '^[A-Za-z0-9._-]{1,200}$') { $fileUrl = "$base/files/${fileName}?api-version=$ApiVersion" }
    if (-not $fileUrl) { return (New-CreditReportResult $false 200 'The report finished but the service returned no usable file address or file name.' 'download' -From $from -To $to) }
    $d = Invoke-Api -Name 'Licensing: Copilot Credit usage report, download (FeatureDetailsPerResource)' -Uri $fileUrl -Resource $res
    if (-not $d.Ok) { return (New-CreditReportResult $false $d.Status $d.Error 'download' -From $from -To $to) }
    $rows = if ($null -eq $d.Data) { @() } else { @($d.Data) }
    $items = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($r in $rows) {
        $n++
        $billed = 0.0; $free = 0.0
        $numeric = [double]::TryParse([string](Get-Prop $r 'BilledCredits' ''), [System.Globalization.NumberStyles]::Float, $inv, [ref]$billed) -and [double]::TryParse([string](Get-Prop $r 'NonBilledCredits' ''), [System.Globalization.NumberStyles]::Float, $inv, [ref]$free)
        # A row without numeric credits is never read as zero: the whole file is refused.
        if (-not $numeric) { return (New-CreditReportResult $false 200 "The report file does not have the documented shape: row $n has no numeric BilledCredits and NonBilledCredits, so no consumption was read." 'download' -From $from -To $to) }
        $rid = [string](Get-Prop $r 'ResourceID' '')
        if (-not $rid) { continue }
        [void]$items.Add([pscustomobject]@{ resourceId = $rid; environmentId = [string](Get-Prop $r 'EnvironmentID' ''); unit = 'Credits'; consumed = ($billed + $free); metadata = [pscustomobject]@{ Feature = [string](Get-Prop $r 'Feature' ''); ProductName = [string](Get-Prop $r 'Product' '') } })
    }
    return (New-CreditReportResult $true 200 '' 'download' @($items | Sort-Object consumed -Descending) $from $to $n)
}

# The Not verified finding for 18.6 when the credit consumption could not be read: what each route answered, and what to do, from Microsoft Learn.
function Add-CreditConsumptionUnavailable {
    param($Insight, $Report, [bool]$ReportSkipped, [string]$Source)
    $stageText = @{ submit = 'request'; poll = 'status check'; download = 'download' }
    $insightText = Format-ApiFailure $Insight
    if ($insightText -notmatch '[.!?]$') { $insightText += '.' }
    $detail = "Entitlement insight (GET licensing/entitlements/MCSMessages/resources): $insightText"
    if ($Report) {
        $reportText = Format-ApiFailure $Report
        if ($reportText -notmatch '[.!?]$') { $reportText += '.' }
        $detail += " Copilot Credit usage report ($($stageText[$Report.Stage]), POST copilotstudio/licensing/reports/FeatureDetailsPerResource): $reportText"
    }
    elseif ($ReportSkipped) { $detail += ' The Copilot Credit usage report was not requested (-SkipCreditReport).' }
    $role = 'The usage report API is the route Microsoft Learn documents for Copilot credit consumption by agent. It is in public preview, needs a signed-in user (not a service principal) with the Global Administrator, Power Platform Administrator or Dynamics 365 Administrator role, and is not available in sovereign clouds.'
    $old = 'The older entitlement insight call is marked deprecated in the Power Platform API reference and Microsoft Learn lists no delegated permission for it, so adding permissions to an app registration is not documented to change its result.'
    $admin = 'Meanwhile, the same data is in the Power Platform admin center under Licensing > Copilot Studio.'
    $rs = if ($Report) { [int]$Report.Status } else { 0 }
    if ($Report -and $rs -eq 404) { $rec = "The Copilot Credit usage report is not available for this tenant or cloud (public preview; sovereign clouds are not supported). $old $admin" }
    elseif ($Report -and $rs -eq 429) { $rec = "The service limits how often reports can be requested. Run the script again later, after the interval the service asked for. $admin" }
    elseif ($Report -and ($rs -eq 401 -or $rs -eq 403)) { $rec = "$role Sign in as such a user and run the script again; if you already are one, see `"My app registration still gets 403`" in the README. $old $admin" }
    elseif ($Report) { $rec = "The report did not finish ($($stageText[$Report.Stage])). Run the script again later and check api-log.csv for the details. $old $admin" }
    elseif ($ReportSkipped) { $rec = "Run without -SkipCreditReport so the script can request the Copilot Credit usage report. $role $old $admin" }
    else { $rec = "$(Get-ApiFailureAdvice $Insight $Source) $admin" }
    Add-Finding -Id '18.6' -Title 'Copilot credit consumption by agent' -Status Unavailable -Detail $detail -Source $Source -Recommendation $rec
}

function Test-Usage {
    param($Inv, $EnvMap, $AgentView)
    $unusedPattern = 'unused|inactive|idle|not used|dormant|no traffic|without any traffic|without traffic'
    $highPattern = 'high.?value|highly used|heavily used|most used|used by over'
    $src = 'api.powerplatform.com analytics/advisorRecommendations (usage-based scenarios)'
    $since = (Get-Date).AddDays(-$UsageLookbackDays)
    $sourceNotes = New-Object System.Collections.ArrayList

    # ---- Advisor: usage-based recommendations
    $all = New-Object System.Collections.ArrayList
    foreach ($k in @($script:AdvisorData.Keys)) {
        $d = $script:AdvisorData[$k]
        $label = "$($d.Scenario) $($d.Name)"
        foreach ($r in @($d.Resources)) {
            [void]$all.Add([pscustomobject]@{
                    Kind = (Get-ResourceKind ([string](Get-Prop $r 'resourceType' ''))); Name = [string](Get-Prop $r 'resourceName' ''); Environment = [string](Get-Prop $r 'environmentName' ''); Owner = [string](Get-Prop $r 'resourceOwner' '')
                    Users30d = Get-Prop $r 'resourceUsage' $null; LastAccessed = [string](Get-Prop $r 'lastAccessedDate' ''); LastModified = [string](Get-Prop $r 'lastModifiedDate' '')
                    Recommendation = $(if ($d.Name) { $d.Name } else { $d.Scenario }); ResourceId = [string](Get-Prop $r 'resourceId' ''); Unused = ($label -match $unusedPattern); HighValue = ($label -match $highPattern); Licensing = ($label -match 'licens|compliance')
                })
        }
    }
    [void]$sourceNotes.Add("Advisor scenarios with data: $(@($script:AdvisorData.Keys | Where-Object { @($script:AdvisorData[$_].Resources).Count -gt 0 }).Count) of $($script:AdvisorData.Count)")
    $unusedAll = @($all | Where-Object Unused)
    $unusedApps = @($unusedAll | Where-Object Kind -eq 'App')
    $unusedSites = @($unusedAll | Where-Object Kind -eq 'Site')
    $high = @($all | Where-Object HighValue)
    # A zero count is only a pass when Advisor actually returned a scenario of that kind; otherwise it is unknown.
    $unusedScenarios = @($script:AdvisorData.Values | Where-Object { "$($_.Scenario) $($_.Name)" -match $unusedPattern })
    $unusedAppScenario = @($unusedScenarios | Where-Object { "$($_.Scenario) $($_.Name)" -notmatch 'site|portal|website' }).Count -gt 0
    $unusedSiteScenario = @($unusedScenarios | Where-Object { "$($_.Scenario) $($_.Name)" -match 'site|portal|website' }).Count -gt 0
    $hasAdvisor = ($script:AdvisorData.Count -gt 0)
    if ($hasAdvisor) { Add-UsageList 'UnusedApps' "Apps not used (Advisor: unused in the last 60 days, managed environments)" 'Source: Advisor recommendation; quarantine, notify the owner, then delete.' @($unusedApps | Select-Object Name, Environment, Owner, LastAccessed, LastModified, Users30d, Recommendation) -Group 'unused' }
    if ($hasAdvisor) { Add-UsageList 'UnusedSites' 'Power Pages sites with no traffic (Advisor: last 30 days)' 'Source: Advisor recommendation; shut down sites nobody visits.' @($unusedSites | Select-Object Name, Environment, Owner, LastAccessed, LastModified, Recommendation) -Group 'unused' }
    $withId = @($all | Where-Object { $null -ne $_.Users30d })
    $top = @($withId | Group-Object { if ($_.ResourceId) { $_.ResourceId } else { $_.Name } } | ForEach-Object {
            $g = @($_.Group)
            [pscustomobject]@{ Kind = $g[0].Kind; Name = $g[0].Name; Environment = $g[0].Environment; Owner = $g[0].Owner; Users30d = [double](($g | Measure-Object Users30d -Maximum).Maximum); OpenRecommendations = (($g | ForEach-Object Recommendation | Sort-Object -Unique) -join '; ') }
        } | Sort-Object Users30d -Descending | Select-Object -First $TopN)
    if ($hasAdvisor) { Add-UsageList 'TopUsedAssets' 'Most-used assets that also have open recommendations (unique users, last 30 days)' 'Source: Advisor resources (resourceUsage). Only assets named in a recommendation appear, so this ranks what to fix first, not every popular app.' $top -Metric 'Users30d' -Group 'top' }

    $anyAdvisor = ($script:AdvisorData.Count -gt 0)
    if (-not $anyAdvisor) {
        Add-Finding -Id '18.1' -Title 'Advisor usage data' -Status Unavailable -Source $src -Detail 'No advisor recommendation data was returned. Usage-based recommendations cover managed environments only and need tenant-wide analytics turned on.' `
            -Recommendation 'Turn on tenant-wide analytics and convert environments to Managed Environments, then re-run (data can take up to 72 hours).'
    }
    else {
        $hvDefault = @($high | Where-Object { $_.Environment -match 'default' })
        Add-Finding -Id '18.2' -Title 'High-value apps (heavily used) flagged by Advisor' -Status $(if ($high.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'High' -Source $src -Confidence Heuristic `
            -Value "$($high.Count) high-value app(s); $($hvDefault.Count) in an environment named default" -Evidence @($high | Select-Object Name, Environment, Owner, Users30d, LastAccessed, Recommendation) `
            -Recommendation $(if ($high.Count -gt 0) { 'Move heavily used apps out of the default environment into managed, solution-based environments with ALM, an owner and a backup owner.' } else { '' })
        Add-Finding -Id '18.2' -Title 'Most-used assets that also carry open recommendations' -Status Info -Source $src -Value "$($top.Count) asset(s) listed (top by unique users in the last 30 days)" -Evidence $top `
            -Recommendation 'Fix these first: high usage multiplies the impact of any security or ownership gap.'
        $st183 = if (-not $unusedAppScenario) { 'Info' } elseif ($unusedApps.Count -gt 0) { 'Warning' } else { 'Pass' }
        $val183 = if (-not $unusedAppScenario) { "No unused-app scenario was recognized among the $($script:AdvisorData.Count) Advisor scenario(s) returned (Advisor reports managed environments with usage analytics only)" } else { "$($unusedApps.Count) unused app(s) in managed environments" }
        Add-Finding -Id '18.3' -AlsoCovers @('15.8') -Title 'Unused apps (no use in 60 days)' -Status $st183 -Severity 'High' -Source $src -Confidence Heuristic `
            -Value $val183 -Evidence @($unusedApps | Select-Object Name, Environment, Owner, LastAccessed, LastModified) `
            -Recommendation $(if ($unusedApps.Count -gt 0) { 'Notify owners, quarantine, and delete after a grace period; unused apps keep live connections and shared access.' } elseif (-not $unusedAppScenario) { 'Convert environments to Managed Environments and turn on tenant-wide analytics so Advisor can report unused apps, or review usage in PPAC analytics.' } else { '' })
        $st188 = if (-not $unusedSiteScenario) { 'Info' } elseif ($unusedSites.Count -gt 0) { 'Warning' } else { 'Pass' }
        $val188 = if (-not $unusedSiteScenario) { "No Power Pages traffic scenario was recognized among the $($script:AdvisorData.Count) Advisor scenario(s) returned" } else { "$($unusedSites.Count) site(s) with no traffic in the last 30 days" }
        Add-Finding -Id '18.8' -Title 'Power Pages sites without traffic' -Status $st188 -Source $src -Confidence Heuristic `
            -Value $val188 -Evidence @($unusedSites | Select-Object Name, Environment, Owner, LastAccessed) `
            -Recommendation $(if ($unusedSites.Count -gt 0) { 'Shut down or retire sites nobody visits; each one is an exposed endpoint.' } else { '' })
        $lic = @($all | Where-Object Licensing)
        if ($lic.Count -gt 0) {
            Add-Finding -Id '18.9' -Title 'Usage versus licensing recommendations' -Status Warning -Source $src -Confidence Heuristic -Value "$($lic.Count) resource row(s) in licensing-related recommendations" `
                -Evidence @($lic | Select-Object Kind, Name, Environment, Owner, Users30d, Recommendation) -Recommendation 'Review users and apps running without the required license in managed environments and reclaim idle licenses.'
        }
    }
    if ($unusedAppScenario) { $script:Kpi['Unused apps (Advisor, 60d)'] = $unusedApps.Count }
    if ($unusedSiteScenario) { $script:Kpi['Sites without traffic (30d)'] = $unusedSites.Count }

    # ---- Copilot credit consumption by agent
    $from = $since.ToString('yyyy-MM-dd'); $to = (Get-Date).ToString('yyyy-MM-dd')
    $c = Invoke-Api -Name 'Licensing: Copilot credit consumption by resource (MCSMessages)' -Uri "https://$PowerPlatformApiHost/licensing/entitlements/MCSMessages/resources?fromDate=$from&toDate=$to&pageSize=1000&api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost" -Paged -UseContinuationToken
    $srcC = 'api.powerplatform.com licensing/entitlements/MCSMessages/resources (entitlement insight)'
    $usageSrc = 'Source: licensing entitlement insight, entitlement MCSMessages. Credits are billing consumption, a proxy for agent usage.'
    $rep = $null
    $insight = $c
    # A refused or missing entitlement insight call falls back to the documented Copilot Credit usage report; any other failure (throttling, a server error) does not.
    if (-not $c.Ok -and $script:RunCreditReport -and ($c.Status -eq 401 -or $c.Status -eq 403 -or $c.Status -eq 404)) {
        Write-StepNote "Copilot credits: the entitlement insight call was refused ($(Format-ApiStatus $c)); requesting the Copilot Credit usage report instead. The service builds it in the background, so this can take several minutes."
        $rep = Get-CopilotCreditReport -Days $UsageLookbackDays
        if ($rep.Ok) {
            $c = $rep
            $from = $rep.From
            $srcC = 'api.powerplatform.com copilotstudio/licensing/reports/FeatureDetailsPerResource (Copilot Credit usage report, preview)'
            $usageSrc = 'Source: Copilot Credit usage report (FeatureDetailsPerResource, public preview); credits are the billed plus the non-billed credits of each report row. Credits are billing consumption, a proxy for agent usage.'
            Add-Limitation 'Usage' "Copilot credit consumption was read from the Copilot Credit usage report (public preview) because the entitlement insight call was refused ($(Format-ApiStatus $insight)). It covers the complete UTC days from $($rep.From) to $($rep.To) and counts billed plus non-billed credits."
        }
        else { Write-StepNote "Copilot credits: the usage report did not finish at the $($rep.Stage) step ($(Format-ApiStatus $rep)). The run continues and finding 18.6 will be Not verified." }
    }
    if ($c.Ok) {
        $items = New-Object System.Collections.ArrayList
        foreach ($i in @($c.Data)) {
            $inner = Get-Prop $i 'resources'
            if ($null -ne $inner) { foreach ($x in @($inner)) { [void]$items.Add($x) } } else { [void]$items.Add($i) }
        }
        $byRes = @{}
        foreach ($i in $items) {
            $rid = ([string](Get-Prop $i 'resourceId' '')).ToLower()
            if (-not $rid) { continue }
            if (-not $byRes.ContainsKey($rid)) { $byRes[$rid] = [pscustomobject]@{ ResourceId = $rid; Consumed = 0.0; EnvironmentId = [string](Get-Prop $i 'environmentId' ''); Unit = [string](Get-Prop $i 'unit' ''); Feature = [string](Get-Prop $i 'metadata.Feature' (Get-Prop $i 'metadata.feature' '')); Product = [string](Get-Prop $i 'metadata.ProductName' (Get-Prop $i 'metadata.productName' '')) } }
            $byRes[$rid].Consumed += [double](Get-Prop $i 'consumed' 0)
        }
        $agentById = @{}
        foreach ($a in @($AgentView)) { if ($a.Id) { $agentById[([string]$a.Id).ToLower()] = $a } }
        $joined = @($byRes.Keys | Where-Object { $agentById.ContainsKey($_) })
        $rowsC = @($byRes.Values | Sort-Object Consumed -Descending | ForEach-Object {
                $ag = $agentById[$_.ResourceId]
                [pscustomobject]@{ Agent = $(if ($ag) { $ag.Agent } else { '(not matched to an agent) ' + $_.ResourceId }); Environment = $(if ($ag) { $ag.Environment } else { Get-EnvLabel $EnvMap $_.EnvironmentId }); Owner = $(if ($ag) { $ag.Owner } else { '' }); CreditsConsumed = [math]::Round($_.Consumed, 1); Unit = $_.Unit; Feature = $_.Feature; Product = $_.Product }
            })
        $script:AgentCredits = $byRes
        Add-UsageList 'TopAgents' "Agents consuming the most Copilot credits (last $UsageLookbackDays days)" $usageSrc @($rowsC | Select-Object -First $TopN) -Metric 'CreditsConsumed' -Group 'top'
        $note = if ($items.Count -gt 0 -and $joined.Count -eq 0 -and @($AgentView).Count -gt 0) { ' None of the consumption resource IDs matched inventory agent IDs; confirm the ID mapping before trusting unused-agent results.' } else { '' }
        Add-Finding -Id '18.6' -Title 'Highest Copilot credit consumers' -Status Info -Severity 'High' -Source $srcC -Value "$($byRes.Count) resource(s) with consumption since $from; $($joined.Count) matched to inventory agents.$note" -Evidence @($rowsC | Select-Object -First $EvidenceRowLimit) `
            -Recommendation 'Confirm each top consumer has an owner, a cost center, authentication, an agent-level limit and a funded environment.'
        if ($joined.Count -gt 0) {
            $live = @($AgentView | Where-Object { $_.LastPublished })
            $idle = @($live | Where-Object { -not $byRes.ContainsKey(([string]$_.Id).ToLower()) })
            Add-UsageList 'UnusedAgents' "Published agents with no Copilot credit consumption (last $UsageLookbackDays days)" 'Source: inventory (published) compared with entitlement consumption. No consumption can also mean usage covered by a license that is not metered here.' @($idle | Select-Object Agent, Environment, Owner, Channels, LastPublished, Auth) -Group 'unused'
            Add-Finding -Id '18.7' -AlsoCovers @('15.8') -Title 'Published agents with no consumption' -Status $(if ($idle.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'High' -Source $srcC `
                -Value "$($idle.Count) of $($live.Count) published agents show no credit consumption since $from" -Evidence @($idle | Select-Object Agent, Environment, Owner, Channels, LastPublished, Auth) `
                -Recommendation $(if ($idle.Count -gt 0) { 'Confirm with owners, then unpublish or delete idle agents (especially any with open channels or no authentication).' } else { '' })
            $script:Kpi['Published agents with no credit use'] = $idle.Count
        }
        [void]$sourceNotes.Add("Credit consumption rows: $($items.Count)")
    }
    else {
        Add-CreditConsumptionUnavailable -Insight $insight -Report $rep -ReportSkipped ((-not $script:RunCreditReport) -and ($insight.Status -eq 401 -or $insight.Status -eq 403 -or $insight.Status -eq 404)) -Source $srcC
        Add-Finding -Id '18.7' -Title 'Published agents with no consumption' -Status Unavailable -Source $srcC -Detail 'Consumption data was not available, so idle agents could not be determined. Fall back to Copilot Studio analytics or the PPAC Copilot Studio consumption report.'
    }

    # ---- Flow runs
    if ($FlowRunSampleLimit -gt 0) {
        $fr = Get-FlowRunStats -Inv $Inv -EnvMap $EnvMap
        $srcF = 'api.powerplatform.com powerautomate/environments/{id}/flowRuns?workflowId='
        if ($fr.Sampled -gt 0 -and $fr.Stats.Count -eq 0 -and $fr.FirstError) {
            Add-Unavailable '18.4' 'Flow run history' $fr.FirstError $srcF
        }
        elseif ($fr.Stats.Count -gt 0) {
            $topF = @($fr.Stats | Sort-Object Runs -Descending | Select-Object -First $TopN | Select-Object Flow, Environment, Owner, Trigger, Runs, Failed, LastRun, LastModified)
            $idleF = @($fr.Stats | Where-Object { $_.Runs -eq 0 })
            $failing = @($fr.Stats | Where-Object { $_.Runs -ge 5 -and ($_.Failed / [double]$_.Runs) -ge 0.5 })
            Add-UsageList 'TopFlows' "Flows with the most runs (last $UsageLookbackDays days, sample of $($fr.Stats.Count) of $($fr.Total))" 'Source: flow runs API for a sample of Dataverse-backed cloud flows (most recently modified first). Run counts come from the first page of run history, so very busy flows are understated.' $topF -Metric 'Runs' -Group 'top'
            Add-UsageList 'UnusedFlows' "Flows with no runs (last $UsageLookbackDays days, sample)" 'Source: flow runs API. Zero runs can also mean the flow is off or only triggered rarely.' @($idleF | Select-Object Flow, Environment, Owner, Trigger, LastRun, LastModified) -Group 'unused'
            if ($fr.Total -gt $fr.Stats.Count) { Add-Limitation 'Usage' "Flow run history was read for $($fr.Stats.Count) of $($fr.Total) cloud flows (-FlowRunSampleLimit $FlowRunSampleLimit; most recently modified first)." }
            Add-Finding -Id '18.4' -Title 'Most-run flows' -Status Info -Severity 'High' -Source $srcF -Confidence Sample -Value "Sample of $($fr.Stats.Count) of $($fr.Total) cloud flows ($($fr.Errors) call(s) failed). Busiest: $(($topF | Select-Object -First 3 | ForEach-Object { "$($_.Flow)=$($_.Runs)" }) -join ', ')" -Evidence $topF `
                -Recommendation 'For the busiest flows confirm solution-based delivery, a service identity, run-only access, error handling and licensing.'
            Add-Finding -Id '18.5' -Title 'Flows with no runs or mostly failing' -Status $(if ($idleF.Count -gt 0 -or $failing.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'Medium' -Source $srcF -Confidence Sample `
                -Value "No runs in $UsageLookbackDays days: $($idleF.Count); mostly failing (50% or more of 5+ runs): $($failing.Count); sampled $($fr.Stats.Count)" -Evidence @(($idleF + $failing) | Select-Object -Unique | Select-Object Flow, Environment, Owner, Runs, Failed, LastRun, LastModified) `
                -Recommendation $(if ($idleF.Count -gt 0 -or $failing.Count -gt 0) { 'Retire flows nobody triggers and fix or turn off flows that fail repeatedly; both leave connections and credentials active.' } else { '' })
            $script:Kpi['Flows with no runs (sample)'] = $idleF.Count
            [void]$sourceNotes.Add("Flow run sample: $($fr.Stats.Count) of $($fr.Total)")
        }
        elseif ($fr.Total -gt 0) {
            Add-Finding -Id '18.4' -Title 'Flow run history' -Status Info -Source $srcF -Value "No Dataverse-backed cloud flows were available to sample (flows found: $($fr.Total))."
        }
    }
    else {
        Add-Finding -Id '18.4' -Title 'Flow run history' -Status Info -Detail 'Skipped (-FlowRunSampleLimit 0).' -Source 'script'
    }
    $flowsStale = @(Get-OkRows $Inv.Flows | Where-Object { (Get-DaysSince (Get-Prop $_ 'properties.lastModifiedAt' '')) -gt $StaleDays })
    if ($flowsStale.Count -gt 0) {
        Add-Finding -Id '18.5' -Title "Flows not modified for over $StaleDays days (proxy for dormant)" -Status Info -Source 'api.powerplatform.com resourcequery' -Value "$($flowsStale.Count) flow(s); modification date is not a usage measure"
    }

    # ---- App reach (sharing) from the admin apps API
    $ar = Get-AppReach -Inv $Inv -EnvMap $EnvMap
    $srcA = 'api.powerplatform.com powerapps/environments/{id}/apps (sharing counts)'
    if ($ar.Rows.Count -gt 0) {
        $reach = @($ar.Rows | Sort-Object { $_.SharedUsers + 25 * $_.SharedGroups } -Descending | Select-Object -First $TopN | Select-Object App, Environment, Owner, SharedUsers, SharedGroups, PremiumConnectors, CustomConnectors, LastModified)
        Add-UsageList 'TopSharedApps' 'Apps with the widest sharing (reach, not usage)' 'Source: admin apps API (sharedUsersCount, sharedGroupsCount). Sharing shows potential audience; pair with Advisor usage.' $reach -Metric 'SharedUsers' -Group 'top'
        $staleShared = @($ar.Rows | Where-Object { ($_.SharedUsers + $_.SharedGroups) -ge 10 -and (Get-DaysSince $_.LastModified) -gt $StaleDays })
        $appEnvTotal = @(Get-OkRows $Inv.Apps | Group-Object { ([string](Get-Prop $_ 'properties.environmentId' '')).ToLower() }).Count
        $arConf = if ($appEnvTotal -gt $ar.Environments) { 'Sample' } else { 'Configuration' }
        if ($appEnvTotal -gt $ar.Environments) { Add-Limitation 'Usage' "App sharing counts were read for the $($ar.Environments) environments with the most apps, out of $appEnvTotal (-MaxAppSharingEnvironments $MaxAppSharingEnvironments)." }
        Add-Finding -Id '18.2' -Title 'Widely shared apps (reach)' -Status Info -Source $srcA -Confidence $arConf -Value "$($ar.Rows.Count) apps read from $($ar.Environments - $ar.Failed) environment(s). Widest: $(($reach | Select-Object -First 3 | ForEach-Object { "$($_.App)=$($_.SharedUsers)u/$($_.SharedGroups)g" }) -join ', ')" -Evidence $reach `
            -Recommendation 'Treat widely shared apps as high-value: confirm ownership, managed environment, ALM and premium licensing.'
        Add-Finding -Id '18.3' -Title "Widely shared apps not modified for over $StaleDays days" -Status $(if ($staleShared.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $srcA -Confidence $arConf -Value "$($staleShared.Count) app(s) shared with 10 or more users/groups and not modified in $StaleDays days" `
            -Evidence @($staleShared | Select-Object App, Environment, Owner, SharedUsers, SharedGroups, LastModified) -Recommendation $(if ($staleShared.Count -gt 0) { 'Confirm these are still used (Advisor or PPAC analytics) before leaving broad access in place.' } else { '' })
        [void]$sourceNotes.Add("Admin apps read: $($ar.Rows.Count)")
    }
    elseif ($ar.Environments -gt 0) {
        Add-Finding -Id '18.2' -Title 'Widely shared apps (reach)' -Status Unavailable -Source $srcA -Detail "Admin apps API returned no rows for $($ar.Environments) environment(s) ($($ar.Failed) failed)."
    }

    # ---- summary
    Add-Finding -Id '18.1' -Title 'Usage data sources available' -Status Info -Source 'derived' -Value ($sourceNotes -join '; ') `
        -Detail "Highest-used and unused lists are in the Usage and adoption section of the report and in usage-*.csv. Look-back: $UsageLookbackDays days." `
        -Recommendation 'Complement with PPAC analytics (Power Apps, Power Automate, Copilot Studio) for full per-app usage; the API exposes usage through Advisor, credit consumption and flow runs.'
    $totalUnused = $unusedApps.Count + $unusedSites.Count
    $nm = 'not measured'
    $dormantValue = "Unused apps: $(if ($unusedAppScenario) { $unusedApps.Count } else { $nm }); sites without traffic: $(if ($unusedSiteScenario) { $unusedSites.Count } else { $nm }); flows with no runs (sample): $(if ($script:Kpi.Contains('Flows with no runs (sample)')) { $script:Kpi['Flows with no runs (sample)'] } else { $nm }); agents with no credit use: $(if ($script:Kpi.Contains('Published agents with no credit use')) { $script:Kpi['Published agents with no credit use'] } else { $nm })"
    Add-Finding -Id '18.10' -Title 'Dormant asset summary' -Status $(if ($totalUnused -gt 0) { 'Warning' } else { 'Info' }) -Source 'derived' -Value $dormantValue `
        -Recommendation 'Run a monthly usage review: top 10 and bottom 10 per asset type, owner notification, quarantine, then retirement.'
}

# ------------------------------------------------------------------ deeper best-practice checks
$script:AdminPrincipalIds = @{}

$SecretJson = '(?i)"(api[-_ ]?key|apikey|secret|client[-_]?secret|password|pwd|ocp-apim-subscription-key|x-api-key|authorization|access[-_]?token)"\s*:\s*"(?![@\[])(?:Bearer\s+|Basic\s+)?[A-Za-z0-9\-_\.\/+=]{16,}"'
$SecretYaml = '(?im)^[ \t]*(?:-[ \t]*)?(api[-_ ]?key|apikey|secret|client[-_]?secret|password|pwd|ocp-apim-subscription-key|x-api-key|authorization|access[-_]?token)\s*:\s*["'']?(?!=)(?!Topic\.|Global\.|System\.|Env\.)(?:Bearer\s+|Basic\s+)?[A-Za-z0-9\-_\.\/+=]{16,}'
# Topic YAML is written by makers, so these patterns only let whitespace run on one line: a leading \s* would try every blank line again from every line start (minutes for 10,000 blank lines).
$YamlUrlLine = '(?im)^[ \t]*url:[ \t]*(.+)$'
# Matched on whole domain labels (and an optional port), so azure-exfil.example.net and teams.example.net do not count as Microsoft hosts. The list covers the commercial, US government and China clouds.
$MicrosoftHostPattern = '(^|\.)(microsoft\.com|microsoft\.us|microsoftonline\.com|microsoftonline\.us|microsoftonline\.cn|office\.com|office\.net|office\.us|office365\.com|office365\.us|outlook\.com|dynamics\.com|dynamics\.cn|microsoftdynamics\.us|appsplatform\.us|sharepoint\.com|sharepoint\.us|sharepoint\.cn|powerapps\.com|powerapps\.us|powerautomate\.com|powerplatform\.com|powerplatform\.us|powerbi\.com|windows\.net|azure\.com|azure\.us|azure\.cn|azure\.net|azure-api\.net|azure-apim\.net|azurewebsites\.net|azurefd\.net|azureedge\.net|usgovcloudapi\.net|chinacloudapi\.cn|live\.com|bing\.com|msn\.com|skype\.com)(:\d+)?$'
# Hosts that only name a schema or a short link, so a knowledge-source scan does not count them as websites.
$SchemaHostPattern = '(^|\.)(aka\.ms|json-schema\.org|schema\.org|schemas\.microsoft\.com|schema\.management\.azure\.com|schemas\.openxmlformats\.org|schemas\.xmlsoap\.org|w3\.org)(:\d+)?$'

function Get-DataverseTargets {
    param($EnvMap)
    $all = @($EnvMap.Values | Where-Object { $_.Url })
    if ($all.Count -eq 0 -and $EnvMap.Count -gt 0 -and -not $script:DvNoUrlNoted) {
        $script:DvNoUrlNoted = $true
        Add-Limitation 'Dataverse' 'No environment reported a Dataverse URL (neither the environment management API nor the BAP environment list returned one), so the Dataverse checks for auditing, administrators, teams, transcripts, solutions and the rest did not run. That is expected when no environment has a Dataverse database; otherwise the signed-in user may lack access to those APIs.'
    }
    $targets = @($all | Sort-Object @{ Expression = { switch ($_.Type) { 'Default' { 0 } 'Production' { 1 } 'Sandbox' { 2 } default { 3 } } } }, Name | Select-Object -First $MaxDataverseEnvironments)
    if ($all.Count -gt $targets.Count) {
        $script:StepConfidence = 'Sample'
        if (-not $script:DvLimitNoted) {
            $script:DvLimitNoted = $true
            Add-Limitation 'Dataverse' "Dataverse checks ran on $($targets.Count) of $($all.Count) environments that have a Dataverse URL (-MaxDataverseEnvironments $MaxDataverseEnvironments). Default, production and sandbox environments are scanned first."
        }
    }
    return $targets
}

function Get-DataverseHeaders {
    param([switch]$Annotated)
    $prefer = 'odata.maxpagesize=100'
    # Formatted values (for example the name behind a lookup) only come back when asked for.
    if ($Annotated) { $prefer += ',odata.include-annotations="OData.Community.Display.V1.FormattedValue"' }
    return @{ 'OData-MaxVersion' = '4.0'; 'OData-Version' = '4.0'; Prefer = $prefer }
}

# The formatted value of a column, for example _businessunitid_value gives the business unit name. Get-Prop cannot read these because their names contain dots.
function Get-DataverseAnnotation {
    param($Row, [string]$Column)
    $p = $Row.PSObject.Properties[$Column + '@OData.Community.Display.V1.FormattedValue']
    if ($p -and $null -ne $p.Value) { return [string]$p.Value }
    return ''
}

function Get-HostFromUrl {
    param([string]$Url)
    $m = [regex]::Match($Url, 'https?://([^/\s"''\)\]]+)')
    if (-not $m.Success) { return '' }
    # The user name, password, query and fragment can hold secrets (https://user:pw@host or https://host?code=...), so only the host and port are returned.
    $h = ($m.Groups[1].Value -replace '[?#].*$', '')
    $h = $h.Substring($h.LastIndexOf('@') + 1).ToLower()
    # A colon that is not followed by a port is the end of a user name whose password had a slash in it (the match stops at the slash).
    if ($h -notmatch '^\[' -and $h -match ':(?!\d{1,5}$)') { $h = $h.Substring(0, $h.IndexOf(':')) }
    return $h
}

# The host name of a URL and nothing else: the user name, password, path and query can hold secrets (for example ?code=...).
function Get-UrlHostName {
    param([string]$Url)
    $u = $null
    if (-not [string]::IsNullOrWhiteSpace($Url) -and [uri]::TryCreate($Url.Trim(), [System.UriKind]::Absolute, [ref]$u) -and $u.Host) { return $u.Host.ToLower() }
    return ''
}

# Microsoft and Azure service domains, matched on whole domain labels so microsoft.com.example.net and graph.example.com do not count.
$MicrosoftDomainPattern = '(^|\.)(microsoft\.com|microsoftonline\.com|windows\.net|azure\.com|azure\.net|azure-api\.net|azurewebsites\.net|azurefd\.net|azureedge\.net|dynamics\.com|office\.com|office365\.com|sharepoint\.com|powerapps\.com|powerautomate\.com|powerplatform\.com)$'
function Test-MicrosoftHostName {
    param([string]$HostName)
    return [bool]($HostName -and ($HostName -match $MicrosoftDomainPattern))
}

# ---- Dataverse teams: one cached read per environment, shared by the System Administrator count, production least privilege and the team findings
$script:DvTeams = @{}
$script:DvTeamMembers = @{}
$script:DvMemberFailures = @{}
$script:TeamReadCap = [math]::Max(1, $MaxTeamsPerEnvironment)
$TeamMemberPages = 5
$TeamTypeLabel = @{ 0 = 'Owner'; 1 = 'Access'; 2 = 'Entra security group'; 3 = 'Microsoft 365 group' }
$TeamIncludesLabel = @{ 0 = 'Members and guests'; 1 = 'Members'; 2 = 'Owners'; 3 = 'Guests' }
$TeamRoleNames = @('System Administrator', 'System Customizer', 'Environment Maker', 'Bot Contributor', 'Bot Transcript Viewer')
# The same role test written for the roles table (name) and for a team's roles (o/name inside any()). Bot Author has the suffix "(deprecated)" in some places.
$TeamRoleFilter = (@($TeamRoleNames | ForEach-Object { "name eq '$_'" }) + "startswith(name,'Bot Author')") -join ' or '
$TeamRoleLambda = (@($TeamRoleNames | ForEach-Object { "o/name eq '$_'" }) + "startswith(o/name,'Bot Author')") -join ' or '

# Admin roles can change the environment; build roles let someone create and edit apps and agents. Returns Admin, Build or an empty string.
function Get-TeamRoleKind {
    param([string]$Role)
    if ($Role -eq 'System Administrator' -or $Role -eq 'System Customizer') { return 'Admin' }
    if ($Role -eq 'Environment Maker' -or $Role -eq 'Bot Contributor' -or $Role -like 'Bot Author*') { return 'Build' }
    return ''
}

# An enabled, interactive person: not disabled and not an application or non-interactive user.
function Test-InteractiveUser {
    param($User)
    if ($null -eq $User -or $User.isdisabled) { return $false }
    if ($User.applicationid -or $User.accessmode -eq 4) { return $false }
    return $true
}

function ConvertTo-DataverseTeam {
    param($Row)
    $t = Get-Prop $Row 'teamtype' $null
    $type = if ($null -ne $t) { [int]$t } else { -1 }
    $mt = Get-Prop $Row 'membershiptype' $null
    $def = Get-Prop $Row 'isdefault' $null
    $roles = New-Object System.Collections.ArrayList
    foreach ($ro in @(Get-Prop $Row 'teamroles_association' @())) { $rn = [string](Get-Prop $ro 'name' ''); if ($rn) { [void]$roles.Add($rn) } }
    return [pscustomobject]@{
        Id = ([string](Get-Prop $Row 'teamid' '')).ToLower(); Name = [string](Get-Prop $Row 'name' ''); Type = $type
        TypeLabel = $(if ($TeamTypeLabel.ContainsKey($type)) { $TeamTypeLabel[$type] } else { 'Unknown' })
        MembershipType = $(if ($null -ne $mt) { [int]$mt } else { $null })
        Includes = $(if ($null -ne $mt -and $TeamIncludesLabel.ContainsKey([int]$mt)) { $TeamIncludesLabel[[int]$mt] } else { '' })
        IsDefault = $(if ($null -ne $def) { [bool]$def } else { $null })
        GroupId = [string](Get-Prop $Row 'azureactivedirectoryobjectid' '')
        BusinessUnitId = [string](Get-Prop $Row '_businessunitid_value' ''); BusinessUnit = (Get-DataverseAnnotation $Row '_businessunitid_value')
        AdministratorId = [string](Get-Prop $Row '_administratorid_value' ''); Administrator = (Get-DataverseAnnotation $Row '_administratorid_value'); AdministratorDisabled = $null
        Roles = @($roles); MemberCount = $null; MemberCountCapped = $false
    }
}

# Reads the teams of one environment once. Teams that hold an admin, maker or transcript role come from the roles table and are never cut
# by -MaxTeamsPerEnvironment; the general list (owner and Microsoft Entra group teams) is capped; access teams are only counted. Never throws:
# PrivRead says whether the roles were read (enough for the administrator and maker counts) and Read whether the general list was.
function Get-DataverseTeamSnapshot {
    param($Env)
    $key = ([string]$Env.Id).ToLower()
    if ($script:DvTeams.ContainsKey($key)) { return $script:DvTeams[$key] }
    $snap = [pscustomobject]@{
        EnvId = $Env.Id; Read = $false; PrivRead = $false; HasMembershipType = $true; Teams = @(); TeamsCapped = $false
        AccessTeams = $null; AccessTeamsCapped = $false; CountsRead = $false; GuestState = 'NotRead'; GuestTeams = @{}; GuestsCapped = $false; Problems = @()
    }
    $script:DvTeams[$key] = $snap
    $problems = New-Object System.Collections.ArrayList
    try {
        $base = ([string]$Env.Url).TrimEnd('/')
        $h = Get-DataverseHeaders -Annotated
        $cols = 'teamid,name,teamtype,membershiptype,isdefault,azureactivedirectoryobjectid,_businessunitid_value,_administratorid_value'
        $minCols = 'teamid,name,teamtype,azureactivedirectoryobjectid'
        $byId = @{}
        $usedFull = $false
        # Teams that hold one of the roles this script cares about: asked from the team side (a filter on the team's roles) first, then from the
        # role side. Either answer is complete, so it is never cut by -MaxTeamsPerEnvironment.
        $teamSide = "$base/api/data/v9.2/teams?`$select={0}&`$filter=teamroles_association/any(o:$TeamRoleLambda)&`$expand=teamroles_association(`$select=name)&`$orderby=name asc,teamid asc"
        $roleSide = "$base/api/data/v9.2/roles?`$select=name&`$filter=$TeamRoleFilter&`$expand=teamroles_association(`$select={0})"
        $reads = @(
            @{ Shape = 'Team'; Name = "Dataverse: teams that hold roles ($($Env.Name))"; Uri = $teamSide }
            @{ Shape = 'Role'; Name = "Dataverse: teams that hold roles, by role ($($Env.Name))"; Uri = $roleSide }
        )
        foreach ($rd in $reads) {
            if ($snap.PrivRead) { break }
            foreach ($c in @($cols, $minCols)) {
                # Each shape has a fallback, so a server error falls through to the next one at once instead of waiting through four retries.
                $r = Invoke-Api -Name $rd.Name -Uri ($rd.Uri -f $c) -Resource $base -Paged -MaxPages 20 -ExtraHeaders $h -NoServerRetry
                if (-not $r.Ok) {
                    # Only a rejected column or filter (HTTP 400) is worth another try with fewer columns or the other shape.
                    [void]$problems.Add("teams that hold roles: HTTP $($r.Status)")
                    if ($r.Status -ne 400) { break }
                    continue
                }
                if ($r.Truncated) { [void]$problems.Add('teams that hold roles: more than 2000 rows'); break }
                if ($c -eq $cols) { $usedFull = $true }
                $snap.PrivRead = $true
                foreach ($row in @($r.Data)) {
                    if ($rd.Shape -eq 'Team') {
                        $obj = ConvertTo-DataverseTeam $row
                        if (-not $obj.Id) { continue }
                        if (-not $byId.ContainsKey($obj.Id)) { $byId[$obj.Id] = $obj; continue }
                        foreach ($rn in $obj.Roles) { if ($byId[$obj.Id].Roles -notcontains $rn) { $byId[$obj.Id].Roles = @($byId[$obj.Id].Roles) + $rn } }
                        continue
                    }
                    $rn = [string](Get-Prop $row 'name' '')
                    foreach ($tm in @(Get-Prop $row 'teamroles_association' @())) {
                        $id = ([string](Get-Prop $tm 'teamid' '')).ToLower()
                        if (-not $id) { continue }
                        if (-not $byId.ContainsKey($id)) { $byId[$id] = ConvertTo-DataverseTeam $tm }
                        if ($rn -and $byId[$id].Roles -notcontains $rn) { $byId[$id].Roles = @($byId[$id].Roles) + $rn }
                    }
                }
                break
            }
        }

        $pages = [int][math]::Ceiling($script:TeamReadCap / 100.0)
        $listUri = "$base/api/data/v9.2/teams?`$select={0}&`$filter=teamtype ne 1&`$expand=teamroles_association(`$select=name)&`$orderby=name asc,teamid asc"
        foreach ($c in @($cols, $minCols)) {
            $g = Invoke-Api -Name "Dataverse: teams ($($Env.Name))" -Uri ($listUri -f $c) -Resource $base -Paged -MaxPages $pages -ExtraHeaders $h -NoServerRetry
            if ($g.Ok -or $g.Status -ne 400) { if ($g.Ok -and $c -eq $cols) { $usedFull = $true }; break }
        }
        if ($g.Ok) {
            $snap.Read = $true
            $added = 0
            foreach ($row in @($g.Data)) {
                $obj = ConvertTo-DataverseTeam $row
                if (-not $obj.Id) { continue }
                if ($byId.ContainsKey($obj.Id)) {
                    foreach ($rn in $obj.Roles) { if ($byId[$obj.Id].Roles -notcontains $rn) { $byId[$obj.Id].Roles = @($byId[$obj.Id].Roles) + $rn } }
                    continue
                }
                if ($added -ge $script:TeamReadCap) { $snap.TeamsCapped = $true; break }
                $byId[$obj.Id] = $obj
                $added++
            }
            if ($g.Truncated) { $snap.TeamsCapped = $true }
            # The full list also says which roles each team holds, so when it is complete it answers the role question on its own.
            if (-not $snap.PrivRead -and -not $snap.TeamsCapped) { $snap.PrivRead = $true }
        }
        else { [void]$problems.Add("teams: HTTP $($g.Status)") }
        $snap.HasMembershipType = $usedFull
        $snap.Teams = @($byId.Values | Sort-Object Name, Id)

        $a = Invoke-Api -Name "Dataverse: access team count ($($Env.Name))" -Uri "$base/api/data/v9.2/teams?`$select=teamid&`$filter=teamtype eq 1&`$top=1&`$count=true" -Resource $base -ExtraHeaders $h -NoServerRetry
        if ($a.Ok) {
            $n = Get-Prop $a.Data '@odata.count' $null
            if ($null -ne $n) { $snap.AccessTeams = [int]$n; $snap.AccessTeamsCapped = ([int]$n -ge 5000) }
        }
    }
    catch { [void]$problems.Add("unexpected error: $($_.Exception.Message)"); Write-Verbose "Teams could not be read: $($_.Exception.Message)" }
    $snap.Problems = @($problems)
    return $snap
}

# Member counts for the teams in a snapshot: one grouped FetchXML count per 50 teams. When that is refused (it scans at most 50,000 rows) the
# environment switches to one count per team (capped at 5,000 by the service), and after 3 failures in a row counting stops, leaving the rest unknown.
function Add-DataverseTeamMemberCount {
    param($Env, $Snapshot)
    if ($Snapshot.CountsRead) { return }
    $Snapshot.CountsRead = $true
    $teams = @($Snapshot.Teams | Where-Object { $_.Type -ne 1 })
    if ($teams.Count -eq 0) { return }
    $base = ([string]$Env.Url).TrimEnd('/')
    $h = Get-DataverseHeaders
    $perTeam = $false
    $failures = 0
    try {
        for ($i = 0; $i -lt $teams.Count -and $failures -lt 3; $i += 50) {
            $slice = @($teams | Select-Object -Skip $i -First 50)
            if (-not $perTeam) {
                $values = ($slice | ForEach-Object { "<value>$($_.Id)</value>" }) -join ''
                $fx = '<fetch aggregate="true"><entity name="teammembership"><attribute name="systemuserid" alias="n" aggregate="count"/><attribute name="teamid" alias="t" groupby="true"/><filter><condition attribute="teamid" operator="in">' + $values + '</condition></filter></entity></fetch>'
                $r = Invoke-Api -Name "Dataverse: team member counts ($($Env.Name))" -Uri "$base/api/data/v9.2/teammemberships?fetchXml=$([uri]::EscapeDataString($fx))" -Resource $base -ExtraHeaders $h -NoServerRetry
                if ($r.Ok) {
                    $counts = @{}
                    foreach ($row in @(Get-Prop $r.Data 'value' @())) { $counts[([string](Get-Prop $row 't' '')).ToLower()] = [int](Get-Prop $row 'n' 0) }
                    foreach ($t in $slice) { $t.MemberCount = $(if ($counts.ContainsKey($t.Id)) { $counts[$t.Id] } else { 0 }) }
                    continue
                }
                $perTeam = $true
            }
            foreach ($t in $slice) {
                if ($failures -ge 3) { break }
                $c = Invoke-Api -Name "Dataverse: team member count ($($Env.Name))" -Uri "$base/api/data/v9.2/systemusers?`$select=systemuserid&`$top=1&`$count=true&`$filter=teammembership_association/any(o:o/teamid eq $($t.Id))" -Resource $base -ExtraHeaders $h -NoServerRetry
                if ($c.Ok) {
                    $n = Get-Prop $c.Data '@odata.count' $null
                    if ($null -ne $n) { $t.MemberCount = [int]$n; $t.MemberCountCapped = ([int]$n -ge 5000) }
                    $failures = 0
                }
                else { $failures++ }
            }
        }
    }
    catch { Write-Verbose "Team member counts could not be read: $($_.Exception.Message)" }
}

# Which teams have an enabled guest as a member, from one read of the guest users and their team memberships (the first 200 guests).
function Add-DataverseGuestTeam {
    param($Env, $Snapshot)
    if ($Snapshot.GuestState -ne 'NotRead') { return }
    $Snapshot.GuestState = 'Failed'
    try {
        $base = ([string]$Env.Url).TrimEnd('/')
        $uri = "$base/api/data/v9.2/systemusers?`$select=systemuserid&`$filter=isdisabled eq false and contains(domainname,'" + [uri]::EscapeDataString('#EXT#') + "')&`$expand=teammembership_association(`$select=teamid)&`$top=200"
        $r = Invoke-Api -Name "Dataverse: guest team memberships ($($Env.Name))" -Uri $uri -Resource $base -ExtraHeaders (Get-DataverseHeaders) -NoServerRetry
        if (-not $r.Ok) { return }
        $guests = @(Get-Prop $r.Data 'value' @())
        foreach ($u in $guests) {
            foreach ($tm in @(Get-Prop $u 'teammembership_association' @())) {
                $id = ([string](Get-Prop $tm 'teamid' '')).ToLower()
                if ($id) { $Snapshot.GuestTeams[$id] = 1 + [int]$Snapshot.GuestTeams[$id] }
            }
        }
        $Snapshot.GuestsCapped = ($guests.Count -ge 200)
        $Snapshot.GuestState = 'Read'
    }
    catch { Write-Verbose "Guest team memberships could not be read: $($_.Exception.Message)" }
}

# The members of one team (up to 100 x $TeamMemberPages), cached by team. Capped says the list was cut, so any count from it is "at least".
# After 2 failed reads in a row in one environment the rest are skipped (and reported as not read), so a failing service is not asked again and again.
function Get-DataverseTeamMember {
    param($Env, [string]$TeamId)
    $k = $TeamId.ToLower()
    if ($script:DvTeamMembers.ContainsKey($k)) { return $script:DvTeamMembers[$k] }
    $res = [pscustomobject]@{ Ok = $false; Capped = $false; Rows = @() }
    $script:DvTeamMembers[$k] = $res
    $eid = ([string]$Env.Id).ToLower()
    if ([int]$script:DvMemberFailures[$eid] -ge 2) { return $res }
    try {
        $base = ([string]$Env.Url).TrimEnd('/')
        $r = Invoke-Api -Name "Dataverse: team members ($($Env.Name))" -Uri "$base/api/data/v9.2/teams($k)/teammembership_association?`$select=systemuserid,fullname,domainname,isdisabled,accessmode,applicationid" -Resource $base -Paged -MaxPages $TeamMemberPages -ExtraHeaders (Get-DataverseHeaders)
        if ($r.Ok) { $res.Ok = $true; $res.Rows = @($r.Data); $res.Capped = [bool]$r.Truncated; $script:DvMemberFailures[$eid] = 0 }
        else { $script:DvMemberFailures[$eid] = 1 + [int]$script:DvMemberFailures[$eid] }
    }
    catch { Write-Verbose "Team members could not be read: $($_.Exception.Message)" }
    return $res
}

# The member count of a team as text: the number (with + when the service cut the count at 5,000), or Not read.
function Get-TeamMemberText {
    param($Snapshot, [string]$TeamId)
    if ($null -eq $Snapshot -or -not $TeamId) { return 'Not read' }
    $t = @($Snapshot.Teams | Where-Object { $_.Id -eq $TeamId.ToLower() }) | Select-Object -First 1
    if ($null -eq $t -or $null -eq $t.MemberCount) { return 'Not read' }
    if ($t.MemberCountCapped) { return "$($t.MemberCount)+" }
    return [string]$t.MemberCount
}

# The enabled people who hold one of the given roles through a team (every member of every team that holds the role). Read says the roles of the
# teams were read; Complete adds that every member list was read in full, so a false Complete means people may be missing from Rows.
function Get-TeamRoleHolder {
    param($Env, [string[]]$Roles)
    $res = [pscustomobject]@{ Read = $false; Complete = $false; Rows = @() }
    $snap = Get-DataverseTeamSnapshot $Env
    if (-not $snap.PrivRead) { return $res }
    $res.Read = $true
    $res.Complete = $true
    $rows = New-Object System.Collections.ArrayList
    foreach ($t in @($snap.Teams)) {
        $held = @($t.Roles | Where-Object { $Roles -contains $_ })
        if ($held.Count -eq 0) { continue }
        $m = Get-DataverseTeamMember $Env $t.Id
        if (-not $m.Ok -or $m.Capped) { $res.Complete = $false }
        if (-not $m.Ok) { continue }
        foreach ($u in @($m.Rows)) {
            if (-not (Test-InteractiveUser $u)) { continue }
            foreach ($role in $held) { [void]$rows.Add([pscustomobject]@{ Team = $t.Name; TeamId = $t.Id; Role = $role; User = [string]$u.fullname; Upn = [string]$u.domainname }) }
        }
    }
    $res.Rows = @($rows)
    return $res
}

# Describes the recurring bulk delete jobs that target the conversation transcript table: state, what they delete and when they run next.
# The job name is left out on purpose (it is free text a person typed). A job is not proof that transcripts are really deleted.
function Get-TranscriptDeletionJob {
    param($Env)
    try {
        $base = ([string]$Env.Url).TrimEnd('/')
        $h = Get-DataverseHeaders -Annotated
        $uri = "$base/api/data/v9.2/bulkdeleteoperations?`$select=isrecurring,statecode,nextrun,orderedquerysetxml"
        $r = Invoke-Api -Name "Dataverse: recurring bulk delete jobs ($($Env.Name))" -Uri ($uri + '&$filter=isrecurring eq true') -Resource $base -Paged -MaxPages 5 -ExtraHeaders $h -NoServerRetry
        if (-not $r.Ok -and $r.Status -eq 400) { $r = Invoke-Api -Name "Dataverse: bulk delete jobs ($($Env.Name))" -Uri $uri -Resource $base -Paged -MaxPages 5 -ExtraHeaders $h -NoServerRetry }
        if (-not $r.Ok) { return 'Not read' }
        $parts = New-Object System.Collections.ArrayList
        foreach ($j in @($r.Data | Where-Object { $_.isrecurring })) {
            $xml = [System.Net.WebUtility]::HtmlDecode([string](Get-Prop $j 'orderedquerysetxml' ''))
            if ($xml -notmatch 'conversationtranscript') { continue }
            $cm = [regex]::Match($xml, '<condition\b[^>]*operator\s*=\s*"olderthan-x-(minutes|hours|days|weeks|months|years)"[^>]*>')
            $vm = if ($cm.Success) { [regex]::Match($cm.Value, 'value\s*=\s*"(\d+)"') } else { $null }
            $rule = if ($vm -and $vm.Success) { "deletes records older than $($vm.Groups[1].Value) $($cm.Groups[1].Value)" } else { 'criteria not recognized' }
            $state = Get-DataverseAnnotation $j 'statecode'
            if (-not $state) { $state = 'state not reported' }
            $next = Format-IsoDate (Get-Prop $j 'nextrun' '')
            [void]$parts.Add($state + ', ' + $rule + $(if ($next) { ', next run ' + $next } else { '' }))
        }
        if ($parts.Count -eq 0) { return 'No recurring job found' }
        return ($parts -join ' | ')
    }
    catch { Write-Verbose "Bulk delete jobs could not be read: $($_.Exception.Message)"; return 'Not read' }
}

# ---- agents: topic, knowledge, trigger and tool scan (Dataverse bot and botcomponent tables)
function Test-DeepAgents {
    param($EnvMap, $AgentView)
    $targets = @(Get-DataverseTargets $EnvMap)
    if ($targets.Count -eq 0) { return }
    $src = 'Dataverse bot and botcomponent tables (detection rules per Copilot Studio agent inventory documentation)'
    $rows = New-Object System.Collections.ArrayList
    $secretRows = New-Object System.Collections.ArrayList
    $failed = 0; $scanned = 0
    $pageCap = [int][math]::Ceiling($MaxAgentComponentsPerEnvironment / 100.0)
    foreach ($e in $targets) {
        $base = $e.Url.TrimEnd('/')
        $h = Get-DataverseHeaders
        $b = Invoke-Api -Name "Dataverse: bots ($($e.Name))" -Uri "$base/api/data/v9.2/bots?`$select=botid,name,configuration,ismanaged" -Resource $base -Paged -MaxPages 20 -ExtraHeaders $h
        if (-not $b.Ok) { $b = Invoke-Api -Name "Dataverse: bots basic ($($e.Name))" -Uri "$base/api/data/v9.2/bots?`$select=botid,name" -Resource $base -Paged -MaxPages 20 -ExtraHeaders $h }
        if (-not $b.Ok) { $failed++; continue }
        $bots = @($b.Data)
        if ($b.Truncated) { Add-Limitation 'Agent deep scan' "Only the first $($bots.Count) agents were read in $($e.Name) (page cap)." }
        if ($bots.Count -eq 0) { continue }
        $c = Invoke-Api -Name "Dataverse: botcomponents ($($e.Name))" -Uri "$base/api/data/v9.2/botcomponents?`$select=botcomponentid,name,componenttype,data,_parentbotid_value" -Resource $base -Paged -MaxPages $pageCap -ExtraHeaders $h
        if (-not $c.Ok) { $failed++; continue }
        if ($c.Truncated) { Add-Limitation 'Agent deep scan' "Agent components in $($e.Name) were capped at about $MaxAgentComponentsPerEnvironment rows (-MaxAgentComponentsPerEnvironment), so some topics and knowledge sources were not scanned." }
        $scanned++
        $byBot = @{}
        foreach ($comp in @($c.Data)) { $k = ([string](Get-Prop $comp '_parentbotid_value' '')).ToLower(); if (-not $byBot.ContainsKey($k)) { $byBot[$k] = New-Object System.Collections.ArrayList }; [void]$byBot[$k].Add($comp) }
        foreach ($bot in $bots) {
            $id = ([string]$bot.botid).ToLower()
            $cfg = $null
            try { if ($bot.configuration) { $cfg = $bot.configuration | ConvertFrom-Json } } catch { Write-Verbose "Agent configuration for $id is not valid JSON." }
            $comps = if ($byBot.ContainsKey($id)) { @($byBot[$id]) } else { @() }
            $http = 0; $hosts = @{}; $plainHosts = @{}; $dynamic = $false; $mcp = 0; $skills = 0; $triggers = @(); $sp = @{}; $pub = @{}; $classicPublic = $false; $secretComps = @()
            foreach ($comp in $comps) {
                $data = [string](Get-Prop $comp 'data' '')
                if (-not $data) { continue }
                if ($data -match 'HttpRequestAction') {
                    $http += ([regex]::Matches($data, 'HttpRequestAction')).Count
                    foreach ($m in [regex]::Matches($data, $YamlUrlLine)) {
                        $u = $m.Groups[1].Value.Trim().Trim('"', "'")
                        if ($u.StartsWith('=')) { $dynamic = $true } else { $hh = Get-HostFromUrl $u; if ($hh) { $hosts[$hh] = 1; if ($u -match '(?i)^http://' -and $hh -notmatch '^(localhost|127\.0\.0\.1)(:\d+)?$') { $plainHosts[$hh] = 1 } } else { $dynamic = $true } }
                    }
                }
                if ($data -match 'InvokeExternalAgentTaskAction') { $mcp += ([regex]::Matches($data, 'InvokeExternalAgentTaskAction')).Count }
                if ($data -match 'InvokeSkillAction') { $skills += ([regex]::Matches($data, 'InvokeSkillAction')).Count }
                if ([string](Get-Prop $comp 'componenttype' '') -eq '17') {
                    $tt = [regex]::Match($data, '(?im)triggerConnectionType:\s*(\S+)')
                    $triggers += $(if ($tt.Success) { $tt.Groups[1].Value } else { 'external trigger' })
                }
                if ($data -match 'KnowledgeSourceConfiguration|publicdatasource|sharePointSearchDataSource|SearchAndSummarizeContent|searchAndSummarizeContent') {
                    if ($data -match 'publicdatasource') { $classicPublic = $true }
                    foreach ($m in [regex]::Matches($data, 'https?://[^\s"''\)\]]+')) {
                        $hh = Get-HostFromUrl $m.Value
                        if (-not $hh -or $hh -match $SchemaHostPattern) { continue }
                        $hostOnly = $hh -replace ':\d+$', ''
                        if ($hostOnly -eq 'sharepoint.com' -or $hostOnly.EndsWith('.sharepoint.com')) { $sp[(($m.Value -replace '^(https?://)[^/]*@', '$1') -replace '[\?#].*$', '')] = 1 } else { $pub[$hh] = 1 }
                    }
                }
                if ($data -match $SecretYaml -or $data -match $SecretJson) { $secretComps += [string](Get-Prop $comp 'name' 'component') }
            }
            $view = $AgentView | Where-Object { ([string]$_.Id).ToLower() -eq $id } | Select-Object -First 1
            # AI settings are nested under aISettings in the bot configuration JSON; older shapes kept them at the root.
            $ai = Get-Prop $cfg 'aISettings'
            [void]$rows.Add([pscustomobject]@{
                    Agent = [string]$bot.name; Environment = $e.Name; AgentId = $id
                    HttpNodes = $http; HttpHosts = (($hosts.Keys | Sort-Object) -join ', '); DynamicHttpUrl = $dynamic; PlainHttpHosts = (($plainHosts.Keys | Sort-Object) -join ', ')
                    McpActions = $mcp; Skills = $skills; Triggers = (($triggers | Sort-Object -Unique) -join ', '); Autonomous = ($triggers.Count -gt 0)
                    SharePointSites = (($sp.Keys | Sort-Object) -join '; '); PublicSites = (($pub.Keys | Sort-Object) -join ', '); ClassicPublicSource = $classicPublic
                    ModelKnowledge = [bool](Get-Prop $ai 'useModelKnowledge' (Get-Prop $cfg 'useModelKnowledge' $false)); FileAnalysis = [bool](Get-Prop $ai 'isFileAnalysisEnabled' (Get-Prop $cfg 'isFileAnalysisEnabled' $false))
                    ContentModeration = [string](Get-Prop $ai 'contentModeration' (Get-Prop $cfg 'contentModeration' ''))
                    MakerCredentialTools = $(if ($view) { @($view.Ops | Where-Object { $_.Provider -eq 'Maker' }).Count } else { 0 }); Auth = $(if ($view) { $view.Auth } else { '' })
                    SecretComponents = ($secretComps -join '; ')
                })
            if ($secretComps.Count -gt 0) { [void]$secretRows.Add([pscustomobject]@{ Agent = [string]$bot.name; Environment = $e.Name; Components = ($secretComps -join '; ') }) }
        }
    }
    $script:DeepAgentRows = $rows.ToArray()
    if ($rows.Count -eq 0) {
        Add-Finding -Id '9.7' -Title 'Agent deep scan (topics, knowledge, triggers)' -Status Unavailable -Source $src -Detail "No agents could be read from $($targets.Count) environment(s) ($failed failed). Needs a Dataverse role that can read the bot and botcomponent tables."
        return
    }
    $note = "$($rows.Count) agents in $scanned environment(s)" + $(if ($failed -gt 0) { "; $failed environment(s) not readable" } else { '' })
    $http = @($rows | Where-Object { $_.HttpNodes -gt 0 })
    $st = if (@($http | Where-Object DynamicHttpUrl).Count -gt 0) { 'Fail' } elseif ($http.Count -gt 0) { 'Warning' } else { 'Pass' }
    Add-Finding -Id '9.7' -Title 'Agents making HTTP requests from topics' -Status $st -Severity 'High' -Source $src -Value "$($http.Count) agent(s) with HTTP request nodes; $(@($http | Where-Object DynamicHttpUrl).Count) with a dynamic (unreviewable) URL; $note" `
        -Evidence @($http | Select-Object Agent, Environment, HttpNodes, HttpHosts, DynamicHttpUrl, Auth) -Recommendation $(if ($st -ne 'Pass') { 'Allow-list endpoints with connector endpoint filtering or block the HTTP connector; avoid URLs built from user input.' } else { '' })
    Add-Finding -Id '9.7' -Title 'Possible hard-coded secrets in agent topics (heuristic)' -Status $(if ($secretRows.Count -gt 0) { 'Fail' } else { 'Pass' }) -Severity 'Critical' -Source $src -Confidence Heuristic `
        -Value "$($secretRows.Count) agent(s) with a key, token or password-like literal in topic YAML (values are not recorded)" -Evidence $secretRows.ToArray() `
        -Recommendation $(if ($secretRows.Count -gt 0) { 'Move secrets to Azure Key Vault-backed environment variables or managed identity and rotate the exposed values.' } else { '' })
    $plainA = @($rows | Where-Object PlainHttpHosts)
    Add-Finding -Id '11.7' -Title 'Agents calling endpoints over unencrypted HTTP (heuristic)' -Status $(if ($plainA.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'Medium' -Source $src -Confidence Heuristic `
        -Value "$($plainA.Count) agent(s) with an HTTP request node that has a static http:// address (localhost is ignored); $note" `
        -Evidence @($plainA | Select-Object Agent, Environment, @{ Name = 'HttpHosts'; Expression = { $_.PlainHttpHosts } }, Auth) `
        -Detail 'Only addresses written into a topic are found, so an address built at run time (a variable or a formula) is not seen. Only the host is recorded, never the full address.' `
        -Recommendation $(if ($plainA.Count -gt 0) { 'Use an https:// address for each HTTP request node so the request and its data are encrypted in transit, or ask the owner of the endpoint to offer HTTPS.' } else { '' })
    $know = @($rows | Where-Object { $_.SharePointSites -or $_.PublicSites -or $_.ClassicPublicSource })
    Add-Finding -Id '10.1' -Title 'Knowledge sources referenced by agents' -Status Info -Source $src -Value "$($know.Count) of $($rows.Count) agents reference SharePoint or public websites" `
        -Evidence @($know | Select-Object Agent, Environment, SharePointSites, PublicSites, ClassicPublicSource) -Recommendation 'Review permissions and sensitivity labels on each referenced SharePoint site before agents can search it.'
    # 10.4: without sign-in, retrieval cannot be trimmed to the signed-in user, so the agent exposes whatever its connection can read.
    $unauthKnow = @($rows | Where-Object { $_.Auth -match '^None$|No authentication' -and $_.SharePointSites })
    Add-Finding -Id '10.4' -Title 'Agents grounded on SharePoint without user authentication' -Status $(if ($unauthKnow.Count -gt 0) { 'Fail' } else { 'Pass' }) -Severity 'Critical' -Source $src `
        -Value "$($unauthKnow.Count) agent(s) use SharePoint knowledge but do not require sign-in, so results cannot be trimmed to the user's permissions" `
        -Evidence @($unauthKnow | Select-Object Agent, Environment, Auth, SharePointSites) `
        -Recommendation $(if ($unauthKnow.Count -gt 0) { 'Require authentication on these agents, or remove the SharePoint knowledge source until sign-in is enforced.' } else { '' })
    $pubA = @($rows | Where-Object { $_.PublicSites -or $_.ClassicPublicSource })
    Add-Finding -Id '10.5' -Title 'Agents grounded on public websites' -Status $(if ($pubA.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'High' -Source $src -Value "$($pubA.Count) agent(s) reference public sites or the classic public data source" `
        -Evidence @($pubA | Select-Object Agent, Environment, PublicSites, ClassicPublicSource) -Recommendation $(if ($pubA.Count -gt 0) { 'Limit public grounding to approved domains with endpoint filtering and confirm answers are acceptable for the audience.' } else { '' })
    $mk = @($rows | Where-Object ModelKnowledge)
    Add-Finding -Id '10.8' -Title 'Agents allowed to answer from general model knowledge' -Status $(if ($mk.Count -gt 0) { 'Info' } else { 'Pass' }) -Source $src -Value "$($mk.Count) of $($rows.Count) agents have general AI knowledge enabled" `
        -Evidence @($mk | Select-Object Agent, Environment, Auth) -Recommendation 'For regulated or policy-bound scenarios, restrict answers to approved knowledge and require citations.'
    # 12.1: moderation level is only stored when it differs from the default, so "not set" means the platform default.
    $modLow = @($rows | Where-Object { $_.ContentModeration -match '^(low|minimal)$' })
    $modDist = ($rows | Group-Object { if ($_.ContentModeration) { $_.ContentModeration } else { 'default (not set)' } } | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '
    Add-Finding -Id '12.1' -Title 'Agents with reduced content moderation' -Status $(if ($modLow.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src `
        -Value "$($modLow.Count) of $($rows.Count) agents use a low moderation level. Distribution: $modDist" -Evidence @($modLow | Select-Object Agent, Environment, ContentModeration, Auth, Channels) `
        -Recommendation $(if ($modLow.Count -gt 0) { 'Confirm a reduced moderation level is intended for the audience and use case, especially on agents with open channels.' } else { '' })
    $auto = @($rows | Where-Object Autonomous)
    $autoMaker = @($auto | Where-Object { $_.MakerCredentialTools -gt 0 })
    $st = if ($autoMaker.Count -gt 0) { 'Fail' } elseif ($auto.Count -gt 0) { 'Warning' } else { 'Pass' }
    Add-Finding -Id '11.4' -Title 'Autonomous agents (external triggers)' -Status $st -Severity 'Critical' -Source $src `
        -Value "$($auto.Count) agent(s) run on external triggers; $($autoMaker.Count) of them also use maker-provided credentials" -Evidence @($auto | Select-Object Agent, Environment, Triggers, MakerCredentialTools, Auth) `
        -Recommendation $(if ($st -ne 'Pass') { 'Give autonomous agents a reviewed service identity, least-privilege tools, volume limits and monitoring; avoid maker credentials with broad access.' } else { '' })
    $script:Kpi['Autonomous agents'] = $auto.Count
    $mcp = @($rows | Where-Object { $_.McpActions -gt 0 })
    Add-Finding -Id '11.5' -Title 'Agents invoking MCP or external agent actions' -Status $(if ($mcp.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src -Value "$($mcp.Count) agent(s) with MCP / external agent task actions" `
        -Evidence @($mcp | Select-Object Agent, Environment, McpActions, Auth) -Recommendation $(if ($mcp.Count -gt 0) { 'Confirm each MCP server is approved, owned and authenticated; blocking Power Platform connectors by data policy also blocks MCP tools.' } else { '' })
    $sk = @($rows | Where-Object { $_.Skills -gt 0 })
    Add-Finding -Id '11.8' -Title 'Agents invoking Azure Bot Service skills' -Status $(if ($sk.Count -gt 0) { 'Warning' } else { 'Pass' }) -Source $src -Value "$($sk.Count) agent(s)" -Evidence @($sk | Select-Object Agent, Environment, Skills) `
        -Recommendation $(if ($sk.Count -gt 0) { 'Allow-list skills or block the Skills with Copilot Studio connector.' } else { '' })
}

# ---- agents: who may chat (access control policy) and when sign-in is asked for (Dataverse bot table)
function Test-AgentAccessControl {
    param($EnvMap, $AgentView)
    $targets = @(Get-DataverseTargets $EnvMap)
    if ($targets.Count -eq 0) { return }
    $src = 'Dataverse bot table (accesscontrolpolicy, authenticationmode, authenticationtrigger)'
    $policyName = @{ 0 = 'Any'; 1 = 'Agent readers'; 2 = 'Group membership'; 3 = 'Any (multi-tenant)' }
    $modeName = @{ 0 = 'Unspecified'; 1 = 'None'; 2 = 'Integrated'; 3 = 'Custom Entra ID'; 4 = 'Generic OAuth2' }
    $triggerName = @{ 0 = 'As needed'; 1 = 'Always' }
    $label = { param($map, $code) if ($null -ne $code -and $map.ContainsKey([int]$code)) { $map[[int]$code] } else { 'Not reported' } }
    $view = @{}
    foreach ($a in @($AgentView)) { $view[([string]$a.Id).ToLower()] = $a }
    $deep = @{}
    foreach ($d in @($script:DeepAgentRows)) { $deep[([string]$d.AgentId).ToLower()] = $d }
    $rows = New-Object System.Collections.ArrayList
    $failed = 0; $read = 0
    foreach ($e in $targets) {
        $facts = $script:EnvFacts[([string]$e.Id).ToLower()]
        if ($null -ne $facts -and $facts.ContainsKey('DvAccess') -and -not [bool]$facts['DvAccess']) { continue }
        $base = $e.Url.TrimEnd('/')
        $b = Invoke-Api -Name "Dataverse: agent access settings ($($e.Name))" -Uri "$base/api/data/v9.2/bots?`$select=botid,name,accesscontrolpolicy,authenticationmode,authenticationtrigger,publishedon" -Resource $base -Paged -MaxPages 20 -ExtraHeaders (Get-DataverseHeaders)
        if (-not $b.Ok) { $failed++; continue }
        $read++
        foreach ($bot in @($b.Data)) {
            $id = ([string]$bot.botid).ToLower()
            $av = $view[$id]
            $dp = $deep[$id]
            $pol = Get-Prop $bot 'accesscontrolpolicy' $null
            $mode = Get-Prop $bot 'authenticationmode' $null
            $trg = Get-Prop $bot 'authenticationtrigger' $null
            $published = [bool](Get-Prop $bot 'publishedon' $null)
            if (-not $published -and $av -and $av.LastPublished) { $published = $true }
            $makerTools = if ($av) { @($av.Ops | Where-Object { $_.Provider -eq 'Maker' -and $_.UsedAs -ne 'Knowledge' }).Count } else { 0 }
            $spKnowledge = [bool]($dp -and $dp.SharePointSites)
            $multi = ($null -ne $pol -and [int]$pol -eq 3)
            $manual = ($null -ne $mode -and [int]$mode -in @(3, 4))
            $asNeeded = ($manual -and $null -ne $trg -and [int]$trg -eq 0)
            [void]$rows.Add([pscustomobject]@{
                    Agent = [string]$bot.name; Environment = $e.Name; AgentId = $id; Published = $(if ($published) { 'Yes' } else { 'No' })
                    AccessPolicy = (& $label $policyName $pol); Authentication = (& $label $modeName $mode); SignIn = (& $label $triggerName $trg)
                    Channels = $(if ($av) { [string]$av.Channels } else { '' }); MakerCredentialTools = $makerTools; SharePointKnowledge = $(if ($spKnowledge) { 'Yes' } else { 'No' })
                    HasPolicy = ($null -ne $pol); MultiTenant = $multi; ManualAuth = $manual; SignInAsNeeded = $asNeeded
                })
            $script:AgentAccess[$id] = @{ MultiTenant = $multi; SignInAsNeeded = $asNeeded; Published = $published }
        }
    }
    if ($rows.Count -eq 0) {
        if ($read -eq 0 -and $failed -gt 0) {
            Add-Finding -Id '9.1' -Title 'Agent access control and sign-in settings' -Status Unavailable -Severity 'Medium' -Source $src `
                -Detail "The bot table could not be read in $failed environment(s). Needs a Dataverse role that can read agents."
        }
        return
    }
    $note = "$($rows.Count) agents in $read environment(s)" + $(if ($failed -gt 0) { "; $failed environment(s) not readable" } else { '' })

    # Access control policy: Any (multi-tenant) is the policy behind Copilot Studio multitenant mode (preview).
    $withPolicy = @($rows | Where-Object HasPolicy)
    if ($withPolicy.Count -gt 0) {
        $multiRows = @($withPolicy | Where-Object MultiTenant)
        $dist = (($withPolicy | Group-Object AccessPolicy | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', ')
        $st = if ($multiRows.Count -gt 0) { 'Warning' } else { 'Pass' }
        Add-Finding -Id '9.1' -Title 'Agents reachable from other Microsoft Entra tenants (multitenant access)' -Status $st -Severity 'High' -Source $src `
            -Value "$($multiRows.Count) of $($withPolicy.Count) agent(s) use the access control policy Any (multi-tenant). All agents: $dist; $note" `
            -Evidence @($multiRows | Select-Object Agent, Environment, Published, Authentication, Channels) `
            -Detail 'The access control policy defines which users may chat with an agent. Any (multi-tenant) matches Copilot Studio multitenant mode (preview), where users from other Microsoft Entra tenants can use an agent hosted in this tenant.' `
            -Recommendation $(if ($st -ne 'Pass') { 'Confirm each of these agents is meant to be used from other Microsoft Entra tenants and turn multitenant mode off where it is not. Turning on tenant isolation (PPAC > Security > Identity and access) also blocks multitenant use.' } else { '' })
    }

    # Sign-in trigger: with manual authentication and Require users to sign in off, the agent only asks for sign-in when a topic needs it.
    $manualRows = @($rows | Where-Object { $_.ManualAuth -and $_.SignIn -ne 'Not reported' })
    if ($manualRows.Count -gt 0) {
        $live = @($manualRows | Where-Object { $_.Published -eq 'Yes' })
        $late = @($live | Where-Object SignInAsNeeded)
        $exposed = @($late | Where-Object { $_.MakerCredentialTools -gt 0 -or $_.SharePointKnowledge -eq 'Yes' })
        $st = if ($exposed.Count -gt 0) { 'Warning' } elseif ($late.Count -gt 0) { 'Info' } else { 'Pass' }
        Add-Finding -Id '9.1' -Title 'Agents that do not ask users to sign in up front' -Status $st -Severity 'High' -Source $src `
            -Value "$($late.Count) of $($live.Count) published agent(s) with manual authentication do not ask users to sign in until a topic needs it. Among those, agents that also use maker credentials or SharePoint knowledge: $($exposed.Count); $note" `
            -Evidence @($late | Select-Object Agent, Environment, Authentication, SignIn, Channels, MakerCredentialTools, SharePointKnowledge) `
            -Detail 'With manual authentication and Require users to sign in turned off, an agent does not ask users to sign in until it reaches a topic that requires it. That suits public content but not agents that reach sensitive or restricted information.' `
            -Recommendation $(if ($st -ne 'Pass') { 'Turn on Require users to sign in for agents that reach sensitive or restricted information (Copilot Studio > Settings > Security > Authentication). Leave it off only for agents that are meant to be public.' } else { '' })
    }
}

# ---- flows: definition scan (Dataverse workflows)
# Collects the actions of a flow definition that return a secret (Azure Key Vault Get secret, or the Dataverse unbound action RetrieveEnvironmentVariableSecretValue)
# and whether their outputs are hidden from the run history (runtimeConfiguration.secureData.properties lists outputs).
function Find-SecretAction {
    param($Node, [string]$Name, [System.Collections.ArrayList]$Found)
    if ($null -eq $Node -or $Node -is [string] -or $Node -is [ValueType]) { return }
    if ($Node -is [System.Collections.IEnumerable] -and $Node -isnot [System.Management.Automation.PSCustomObject]) {
        foreach ($i in $Node) { Find-SecretAction $i $Name $Found }
        return
    }
    $inputs = Get-Prop $Node 'inputs'
    if ($null -ne $inputs -and $null -ne (Get-Prop $Node 'type')) {
        $op = [string](Get-Prop $inputs 'host.operationId' '')
        $api = ([string](Get-Prop $inputs 'host.apiId' '')) + ' ' + ([string](Get-Prop $inputs 'host.connectionName' ''))
        $kind = ''
        if ($op -eq 'GetSecret' -and $api -match 'keyvault') { $kind = 'Azure Key Vault: Get secret' }
        elseif ($op -match 'PerformUnboundAction' -and ((ConvertTo-Json $inputs -Depth 6 -Compress) -match 'RetrieveEnvironmentVariableSecretValue')) { $kind = 'Dataverse: RetrieveEnvironmentVariableSecretValue' }
        if ($kind) {
            $secure = @(Get-Prop $Node 'runtimeConfiguration.secureData.properties' @())
            [void]$Found.Add([pscustomobject]@{ Action = $Name; Kind = $kind; SecureOutputs = ($secure -contains 'outputs') })
        }
    }
    foreach ($p in $Node.PSObject.Properties) { Find-SecretAction $p.Value $p.Name $Found }
}
function Test-DeepFlows {
    param($EnvMap)
    $targets = @(Get-DataverseTargets $EnvMap)
    if ($targets.Count -eq 0) { return }
    $src = 'Dataverse workflows table (cloud flow definitions)'
    $httpTrig = New-Object System.Collections.ArrayList; $secrets = New-Object System.Collections.ArrayList; $ext = New-Object System.Collections.ArrayList; $susp = New-Object System.Collections.ArrayList
    $secretActions = New-Object System.Collections.ArrayList; $plainHttp = New-Object System.Collections.ArrayList; $secretUnread = 0
    $scanned = 0; $total = 0; $failed = 0
    $pageCap = [int][math]::Ceiling($MaxFlowDefinitionsPerEnvironment / 50.0)
    foreach ($e in $targets) {
        $base = $e.Url.TrimEnd('/')
        $h = Get-DataverseHeaders; $h['Prefer'] = 'odata.maxpagesize=50'
        $r = Invoke-Api -Name "Dataverse: cloud flow definitions ($($e.Name))" -Uri "$base/api/data/v9.2/workflows?`$select=workflowid,name,statecode,clientdata,modifiedon&`$filter=category eq 5 and type eq 1" -Resource $base -Paged -MaxPages $pageCap -ExtraHeaders $h
        if (-not $r.Ok) { $failed++; continue }
        if ($r.Truncated) { Add-Limitation 'Flow definition scan' "Flow definitions in $($e.Name) were capped at about $MaxFlowDefinitionsPerEnvironment (-MaxFlowDefinitionsPerEnvironment), so some flows were not scanned." }
        $scanned++
        foreach ($f in @($r.Data)) {
            $total++
            $cd = [string](Get-Prop $f 'clientdata' '')
            $name = [string](Get-Prop $f 'name' '')
            if ([string](Get-Prop $f 'statecode' '') -eq '2') { [void]$susp.Add([pscustomobject]@{ Flow = $name; Environment = $e.Name; Modified = [string](Get-Prop $f 'modifiedon' '') }) }
            if (-not $cd) { continue }
            if ($cd -match '"kind"\s*:\s*"Http"') {
                $am = [regex]::Match($cd, '"triggerAuthenticationType"\s*:\s*"(\w+)"')
                $setting = if ($am.Success) { $am.Groups[1].Value } else { '' }
                $who = switch -Regex ($setting) { '^$' { 'Not stated in the definition' } '^(All|Anonymous|Anyone)$' { 'Anyone' } '^Tenant$' { 'Any user in my tenant' } default { $setting } }
                $flowState = switch ([string](Get-Prop $f 'statecode' '')) { '0' { 'Off' } '1' { 'On' } '2' { 'Suspended' } default { '' } }
                [void]$httpTrig.Add([pscustomobject]@{ Flow = $name; Environment = $e.Name; State = $flowState; WhoCanTrigger = $who; Setting = $setting })
            }
            if ($cd -match $SecretJson) { [void]$secrets.Add([pscustomobject]@{ Flow = $name; Environment = $e.Name }) }
            $hosts = @{}
            foreach ($m in [regex]::Matches($cd, '"uri"\s*:\s*"(https?://[^"/]+)')) {
                $hh = Get-HostFromUrl $m.Groups[1].Value
                if ($hh -and $hh -notmatch $MicrosoftHostPattern) { $hosts[$hh] = 1 }
            }
            if ($hosts.Count -gt 0) { [void]$ext.Add([pscustomobject]@{ Flow = $name; Environment = $e.Name; ExternalHosts = (($hosts.Keys | Sort-Object) -join ', ') }) }
            $plain = @{}
            foreach ($m in [regex]::Matches($cd, '(?i)"uri"\s*:\s*"http://([^"/:?#]+)')) {
                $hh = $m.Groups[1].Value.ToLower()
                if ($hh -and $hh -notmatch '^(localhost|127\.0\.0\.1|\[::1\])$') { $plain[$hh] = 1 }
            }
            if ($plain.Count -gt 0) { [void]$plainHttp.Add([pscustomobject]@{ Flow = $name; Environment = $e.Name; HttpHosts = (($plain.Keys | Sort-Object) -join ', ') }) }
            # The definition is parsed only when it names an action that returns a secret.
            if ($cd -match 'GetSecret|RetrieveEnvironmentVariableSecretValue') {
                try {
                    $found = New-Object System.Collections.ArrayList
                    Find-SecretAction ($cd | ConvertFrom-Json) '' $found
                    foreach ($a in $found) { [void]$secretActions.Add([pscustomobject]@{ Flow = $name; Environment = $e.Name; Action = $a.Action; Kind = $a.Kind; SecureOutputs = $(if ($a.SecureOutputs) { 'On' } else { 'Off' }) }) }
                }
                catch { $secretUnread++; Write-Verbose "The definition of flow '$name' could not be parsed: $($_.Exception.Message)" }
            }
        }
    }
    if ($scanned -eq 0) {
        Add-Finding -Id '8.2' -Title 'Flow definition scan' -Status Unavailable -Source $src -Detail "Workflows could not be read in any of $($targets.Count) environment(s). Needs a Dataverse role that can read the workflow table."
        return
    }
    $note = "$total flow(s) scanned in $scanned environment(s) (cap $MaxFlowDefinitionsPerEnvironment per environment)" + $(if ($failed -gt 0) { "; $failed not readable" } else { '' })
    $open = @($httpTrig | Where-Object { $_.Setting -match '^(All|Anonymous|Anyone)$' })
    $restricted = @($httpTrig | Where-Object { $_.Setting -match '^(Tenant|Specific)$' })
    $unconfirmed = @($httpTrig | Where-Object { $_.Setting -notmatch '^(All|Anonymous|Anyone|Tenant|Specific)$' })
    $st = if ($open.Count -gt 0) { 'Fail' } elseif ($unconfirmed.Count -gt 0) { 'Warning' } else { 'Pass' }
    $httpSorted = @($httpTrig | Sort-Object @{ Expression = { switch -Regex ($_.Setting) { '^(All|Anonymous|Anyone)$' { 0 } '^(Tenant|Specific)$' { 2 } default { 1 } } } }, Environment, Flow)
    Add-Finding -Id '8.2' -Title 'Flows started by an HTTP request trigger' -Status $st -Severity 'Critical' -Source $src `
        -Value "$($httpTrig.Count) flow(s) with an HTTP request trigger: $($open.Count) set to Anyone, $($unconfirmed.Count) with no recognized setting (verify in the designer), $($restricted.Count) restricted to signed-in tenant users; $note" -Evidence $httpSorted `
        -Detail 'The setting Who can trigger the flow? is stored as triggerAuthenticationType in the flow definition (All is Anyone, Tenant is Any user in my tenant). Microsoft documents Anyone as the legacy setting: anyone who has the URL can call the flow. When the setting is missing from a definition this script cannot confirm what the designer shows, so those flows are listed to verify rather than counted as open or restricted. Flows that are Off cannot be triggered; the State column shows which flows are on.' `
        -Recommendation $(if ($st -ne 'Pass') { 'Set Who can trigger the flow? to Any user in my tenant or Specific users in my tenant on each flow, validate the input and treat the URL as a secret; review flows set to Anyone first.' } else { '' })
    Add-Finding -Id '8.3' -Title 'Possible hard-coded secrets in flow definitions (heuristic)' -Status $(if ($secrets.Count -gt 0) { 'Fail' } else { 'Pass' }) -Severity 'Critical' -Source $src -Confidence Heuristic -Value "$($secrets.Count) flow(s); values are not recorded" -Evidence $secrets.ToArray() `
        -Recommendation $(if ($secrets.Count -gt 0) { 'Move secrets to Key Vault-backed environment variables or managed identity and rotate exposed values.' } else { '' })
    Add-Finding -Id '8.6' -Title 'Flows calling external (non-Microsoft) hosts' -Status $(if ($ext.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'High' -Source $src -Confidence Heuristic -Value "$($ext.Count) flow(s) with a URI to a non-Microsoft host" -Evidence @($ext | Select-Object -First $EvidenceRowLimit) `
        -Recommendation $(if ($ext.Count -gt 0) { 'Confirm each destination is approved and covered by connector endpoint filtering.' } else { '' })
    Add-Finding -Id '8.8' -Title 'Suspended flows' -Status $(if ($susp.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'Medium' -Source $src -Value "$($susp.Count) suspended flow(s)" -Evidence $susp.ToArray() `
        -Recommendation $(if ($susp.Count -gt 0) { 'Fix or retire suspended flows; Power Automate suspends flows after repeated failures.' } else { '' })

    # 8.5 an action that returns a secret shows it in the run history unless its secure outputs setting is on.
    $exposed = @($secretActions | Where-Object SecureOutputs -eq 'Off')
    if ($exposed.Count -eq 0 -and $secretUnread -gt 0) {
        Add-Finding -Id '8.5' -Title 'Secret-reading flow actions without secure outputs (heuristic)' -Status Unavailable -Severity 'High' -Source $src `
            -Detail "$secretUnread flow definition(s) that mention a secret-reading action could not be parsed, so this script cannot tell whether their outputs are hidden from the run history. $note"
    }
    else {
        $secretFlows = @($secretActions | Select-Object -ExpandProperty Flow -Unique).Count
        $exposedFlows = @($exposed | Select-Object -ExpandProperty Flow -Unique).Count
        Add-Finding -Id '8.5' -Title 'Secret-reading flow actions without secure outputs (heuristic)' -Status $(if ($exposed.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'High' -Source $src -Confidence Heuristic `
            -Value "$($exposed.Count) of $($secretActions.Count) secret-reading action(s) in $secretFlows flow(s) have secure outputs off, in $exposedFlows flow(s) (secret values are never read or recorded); $note$(if ($secretUnread -gt 0) { "; $secretUnread definition(s) could not be parsed" })" `
            -Evidence @($secretActions | Sort-Object SecureOutputs, Environment, Flow | Select-Object -First $EvidenceRowLimit) `
            -Detail 'The actions checked are the Azure Key Vault Get secret action and the Dataverse unbound action RetrieveEnvironmentVariableSecretValue, which Microsoft documents for secrets in environment variables. Without Secure outputs, the secret appears in the run history and in the audit logs for anyone who can open the run. Secure inputs on the action that then uses the secret is also recommended; this script does not test it. Only actions that appear in the flow definition are found.' `
            -Recommendation $(if ($exposed.Count -gt 0) { 'Turn on Secure outputs (and Secure inputs on the action that uses the secret) for every action that returns a secret: open the action, select Settings, and turn on the toggles under Security.' } else { '' })
    }

    # 8.6 a static http:// address sends the request without transport encryption.
    Add-Finding -Id '8.6' -Title 'Flows calling endpoints over unencrypted HTTP (heuristic)' -Status $(if ($plainHttp.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'Medium' -Source $src -Confidence Heuristic `
        -Value "$($plainHttp.Count) flow(s) with a static http:// address (localhost is ignored); $note" -Evidence @($plainHttp | Select-Object -First $EvidenceRowLimit) `
        -Detail 'Only addresses written into the flow definition are found, so an address built at run time or read from a variable is not seen. Only the host is recorded, never the full address.' `
        -Recommendation $(if ($plainHttp.Count -gt 0) { 'Use an https:// address for each destination so the request and its data are encrypted in transit, or ask the owner of the endpoint to offer HTTPS.' } else { '' })
}

# ---- production least privilege
function Test-DataverseAccess {
    param($EnvMap)
    $targets = @(Get-DataverseTargets $EnvMap)
    if ($targets.Count -eq 0) { return }
    $src = 'Dataverse security roles and users per environment'
    $makers = New-Object System.Collections.ArrayList; $guests = New-Object System.Collections.ArrayList; $appAdmins = New-Object System.Collections.ArrayList
    $viewers = New-Object System.Collections.ArrayList
    $ok = 0; $viewersRead = 0; $viewersNoTeams = 0; $makerTeamPartial = 0
    $tvUsers = 'systemuserroles_association($select=fullname,domainname,isdisabled,accessmode,applicationid)'
    $tvTeams = 'teamroles_association($select=teamid,name,teamtype,azureactivedirectoryobjectid)'
    foreach ($e in $targets) {
        $base = $e.Url.TrimEnd('/'); $h = Get-DataverseHeaders
        $uri = "$base/api/data/v9.2/roles?`$select=name&`$filter=name eq 'Environment Maker' or name eq 'System Customizer' or name eq 'System Administrator'&`$expand=systemuserroles_association(`$select=fullname,domainname,isdisabled,accessmode,applicationid)"
        $r = Invoke-Api -Name "Dataverse: privileged role members ($($e.Name))" -Uri $uri -Resource $base -ExtraHeaders $h
        if ($r.Ok) {
            $ok++
            $have = @{}
            foreach ($role in @(Get-Prop $r.Data 'value' @())) {
                foreach ($u in @(Get-Prop $role 'systemuserroles_association' @())) {
                    if ($u.isdisabled) { continue }
                    $isApp = ($u.applicationid -or $u.accessmode -eq 4)
                    if ($role.name -eq 'System Administrator' -and $isApp) { [void]$appAdmins.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; ApplicationUser = $u.fullname; ApplicationId = [string]$u.applicationid }) }
                    elseif ($role.name -in @('Environment Maker', 'System Customizer') -and -not $isApp) {
                        [void]$makers.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Role = $role.name; User = $u.fullname; Upn = $u.domainname; Via = 'Direct'; Team = '' })
                        $have["$($role.name)|$(if ($u.domainname) { $u.domainname } else { $u.fullname })"] = 1
                    }
                }
            }
            # Production only: people who hold a build role through a team. A failure here leaves the direct list as it is and marks the environment as partly read.
            if ($e.Type -eq 'Production') {
                try {
                    $th = Get-TeamRoleHolder $e @('Environment Maker', 'System Customizer')
                    if (-not $th.Complete) { $makerTeamPartial++ }
                    foreach ($x in @($th.Rows)) {
                        $k = "$($x.Role)|$(if ($x.Upn) { $x.Upn } else { $x.User })"
                        if ($have.ContainsKey($k)) { continue }
                        $have[$k] = 1
                        [void]$makers.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Role = $x.Role; User = $x.User; Upn = $x.Upn; Via = 'Team'; Team = $x.Team })
                    }
                }
                catch { $makerTeamPartial++; Write-Verbose "Build roles held through a team could not be added in $($e.Name): $($_.Exception.Message)" }
            }
        }
        $g = Invoke-Api -Name "Dataverse: guest users ($($e.Name))" -Uri ("$base/api/data/v9.2/systemusers?`$select=fullname,domainname&`$filter=isdisabled eq false and contains(domainname,'" + [uri]::EscapeDataString('#EXT#') + "')&`$top=200") -Resource $base -ExtraHeaders $h
        if ($g.Ok) { foreach ($u in @(Get-Prop $g.Data 'value' @())) { [void]$guests.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Guest = $u.fullname; Upn = $u.domainname }) } }
        # Users and teams that hold the Bot Transcript Viewer role. Teams are expanded because role assignment through group teams is the recommended practice.
        $tv = Invoke-Api -Name "Dataverse: transcript viewers ($($e.Name))" -Uri "$base/api/data/v9.2/roles?`$select=name&`$filter=name eq 'Bot Transcript Viewer'&`$expand=$tvUsers,$tvTeams" -Resource $base -ExtraHeaders $h
        $teamsRead = $true
        if (-not $tv.Ok -and $tv.Status -eq 400) {
            $teamsRead = $false
            $tv = Invoke-Api -Name "Dataverse: transcript viewers, users only ($($e.Name))" -Uri "$base/api/data/v9.2/roles?`$select=name&`$filter=name eq 'Bot Transcript Viewer'&`$expand=$tvUsers" -Resource $base -ExtraHeaders $h
        }
        if ($tv.Ok) {
            $viewersRead++
            if (-not $teamsRead) { $viewersNoTeams++ }
            $seen = @{}
            $viewerSnap = $null; $countsTried = $false
            foreach ($role in @(Get-Prop $tv.Data 'value' @())) {
                foreach ($u in @(Get-Prop $role 'systemuserroles_association' @())) {
                    if ($null -eq $u -or $u.isdisabled) { continue }
                    $key = [string]$u.domainname; if (-not $key) { $key = [string]$u.fullname }
                    if ($seen.ContainsKey("U|$key")) { continue }
                    $seen["U|$key"] = 1
                    $holder = if ($u.applicationid -or $u.accessmode -eq 4) { 'Application user' } else { 'User' }
                    [void]$viewers.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Holder = $holder; Name = [string]$u.fullname; Account = [string]$u.domainname; Members = '' })
                }
                foreach ($tm in @(Get-Prop $role 'teamroles_association' @())) {
                    if ($null -eq $tm) { continue }
                    $tid = ([string](Get-Prop $tm 'teamid' '')).ToLower()
                    $key = if ($tid) { $tid } else { [string]$tm.name }
                    if ($seen.ContainsKey("T|$key")) { continue }
                    $seen["T|$key"] = 1
                    $kind = switch ([string]$tm.teamtype) { '0' { 'Owner team' } '1' { 'Access team' } '2' { 'Entra security group team' } '3' { 'Entra Microsoft 365 group team' } default { 'Team' } }
                    # The team member counts come from the shared team read, which can fail without affecting this list.
                    if (-not $countsTried) {
                        $countsTried = $true
                        try { $viewerSnap = Get-DataverseTeamSnapshot $e; Add-DataverseTeamMemberCount $e $viewerSnap }
                        catch { $viewerSnap = $null; Write-Verbose "Transcript viewer team counts could not be read in $($e.Name): $($_.Exception.Message)" }
                    }
                    [void]$viewers.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Holder = $kind; Name = [string]$tm.name; Account = [string]$tm.azureactivedirectoryobjectid; Members = (Get-TeamMemberText $viewerSnap $tid) })
                }
            }
        }
    }
    if ($viewersRead -gt 0) {
        $viewerUsers = @($viewers | Where-Object { $_.Holder -in @('User', 'Application user') })
        $viewerTeams = @($viewers | Where-Object { $_.Holder -notin @('User', 'Application user') })
        $teamNote = if ($viewersNoTeams -gt 0) { " Team assignments could not be read in $viewersNoTeams environment(s), so only direct user assignments are listed there." } else { '' }
        $counted = @($viewerTeams | Where-Object { $_.Members -match '^\d+\+?$' })
        $memberSum = 0; foreach ($c in $counted) { $memberSum += [int]($c.Members -replace '\+$', '') }
        $memberNote = ''
        if ($counted.Count -gt 0) { $memberNote = "; those teams have $(if ($counted.Count -lt $viewerTeams.Count -or @($counted | Where-Object { $_.Members -like '*+' }).Count -gt 0) { 'at least ' })$memberSum team membership(s) in total" }
        Add-Finding -Id '6.5' -AlsoCovers @('9.8') -Title 'Who can read conversation transcripts (Bot Transcript Viewer role)' -Status $(if ($viewers.Count -gt 0) { 'Info' } else { 'Pass' }) -Severity 'Medium' -Source $src `
            -Value "$($viewerUsers.Count) user(s) and $($viewerTeams.Count) team(s) hold the Bot Transcript Viewer role in $viewersRead environment(s) read$memberNote" `
            -Evidence @($viewers | Select-Object -First $EvidenceRowLimit) `
            -Detail ('The role lets its holders read conversation transcripts. System Administrators can also read every transcript (see the System Administrator count in 6.1). The Members column is the number of people recorded in Dataverse for each team; a person in two teams is counted in both, and a Microsoft Entra group team lists only people who have signed in to the environment.' + $teamNote) `
            -Recommendation $(if ($viewers.Count -gt 0) { 'Recommended: keep this role to the people who review conversations, assign it through a group team, and review the membership regularly. Transcripts can hold personal data and anything users typed.' } else { '' })
    }
    if ($ok -eq 0) { Add-Finding -Id '3.3' -Title 'Production least privilege' -Status Unavailable -Source $src -Detail 'Role membership could not be read in any target environment.'; return }
    $prodMakers = @($makers | Where-Object Type -eq 'Production')
    $prodViaTeam = @($prodMakers | Where-Object Via -eq 'Team')
    $makerNote = if ($prodViaTeam.Count -gt 0) { ", $($prodViaTeam.Count) of them through a team" } else { '' }
    if ($makerTeamPartial -gt 0) { $makerNote += "; teams and their members could not be read in full in $makerTeamPartial production environment(s), so people who hold a build role through a team may be missing" }
    # A clean result needs the team data too. Without it the list is a floor, so it is reported as not verified instead of passing.
    $makerStatus = if ($prodMakers.Count -gt 0) { 'Warning' } elseif ($makerTeamPartial -gt 0) { 'Unavailable' } else { 'Pass' }
    Add-Finding -Id '3.3' -Title 'Makers and customizers holding build roles in production' -Status $makerStatus -Severity 'High' -Source $src `
        -Value "$($prodMakers.Count) user/role assignment(s) of Environment Maker or System Customizer in production environments$makerNote (all targeted environments, direct assignments only: $(@($makers | Where-Object Via -eq 'Direct').Count))" -Evidence @($prodMakers | Select-Object -First $EvidenceRowLimit) `
        -Detail 'In production environments the list also includes the members of teams that hold these roles. A Microsoft Entra group team lists only the people recorded in Dataverse, which are those who have signed in to the environment.' `
        -Recommendation $(if ($makerStatus -eq 'Warning') { 'Remove build roles from production, including from teams; makers should work in development environments and deploy through pipelines.' } elseif ($makerStatus -eq 'Unavailable') { 'Make sure the signed-in user can read teams and team members in production environments, then run the review again.' } else { '' })
    $prodGuests = @($guests | Where-Object { $_.Type -in @('Production', 'Default', 'Sandbox') })
    Add-Finding -Id '5.7' -Title 'Guest users present in Dataverse environments' -Status $(if ($prodGuests.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'High' -Source $src `
        -Value "$($guests.Count) enabled guest user(s) in targeted environments ($($prodGuests.Count) in production, sandbox or default; list capped at 200 per environment)" -Evidence @($guests | Select-Object -First $EvidenceRowLimit) `
        -Recommendation $(if ($guests.Count -gt 0) { 'Review guest access with the business owner and restrict guest access on the environment.' } else { '' })
    Add-Finding -Id '5.4' -Title 'Application users holding System Administrator' -Status $(if ($appAdmins.Count -gt 0) { 'Warning' } else { 'Pass' }) -Severity 'Critical' -Source $src `
        -Value "$($appAdmins.Count) application user(s) with System Administrator" -Evidence $appAdmins.ToArray() `
        -Recommendation $(if ($appAdmins.Count -gt 0) { 'Replace with a least-privilege custom role; check each app registration for owners and secret or certificate expiry.' } else { '' })
}

# ---- Dataverse teams (6.2): counts per environment, members per team, and teams that hold administrator or build roles
# The Dataverse environments the earlier steps could open. One that was not reachable is left out; one that was never tried is attempted.
function Get-DataverseReadableTarget {
    param($EnvMap)
    $out = New-Object System.Collections.ArrayList
    foreach ($e in @(Get-DataverseTargets $EnvMap)) {
        $f = $script:EnvFacts[([string]$e.Id).ToLower()]
        if ($null -ne $f -and $f.ContainsKey('DvAccess') -and -not [bool]$f['DvAccess']) { continue }
        [void]$out.Add($e)
    }
    return @($out)
}

# A count that is only a floor is written with a plus sign (5000+ when the service cuts a count).
function Format-AtLeast {
    param($Number, [bool]$AtLeast)
    if ($AtLeast) { return "$Number+" }
    return [string]$Number
}

# The roles of a team that this script follows (admin, maker and transcript roles).
function Get-TeamTrackedRole {
    param($Team)
    return @($Team.Roles | Where-Object { $TeamRoleNames -contains $_ -or $_ -like 'Bot Author*' } | Sort-Object)
}

# Whether each team's administrator is a disabled person: one read per 40 administrators. The built-in SYSTEM and INTEGRATION accounts are always disabled and
# have no directory account, and application users are not people, so only a disabled account backed by a directory user counts. A failed read leaves the remaining teams without a status.
function Add-DataverseTeamAdministratorState {
    param($Env, $Snapshot)
    try {
        $ids = @($Snapshot.Teams | Where-Object { $_.AdministratorId } | ForEach-Object { $_.AdministratorId.ToLower() } | Select-Object -Unique | Select-Object -First 200)
        if ($ids.Count -eq 0) { return }
        $base = ([string]$Env.Url).TrimEnd('/')
        $state = @{}
        for ($i = 0; $i -lt $ids.Count; $i += 40) {
            $filter = (@($ids | Select-Object -Skip $i -First 40 | ForEach-Object { "systemuserid eq $_" })) -join ' or '
            $r = Invoke-Api -Name "Dataverse: team administrators ($($Env.Name))" -Uri "$base/api/data/v9.2/systemusers?`$select=systemuserid,isdisabled,accessmode,azureactivedirectoryobjectid&`$filter=$filter" -Resource $base -ExtraHeaders (Get-DataverseHeaders) -NoServerRetry
            if (-not $r.Ok) { break }
            foreach ($u in @(Get-Prop $r.Data 'value' @())) {
                $person = ([int](Get-Prop $u 'accessmode' 0) -ne 4) -and [bool](Get-Prop $u 'azureactivedirectoryobjectid' '')
                $state[([string]$u.systemuserid).ToLower()] = ([bool]$u.isdisabled -and $person)
            }
        }
        foreach ($t in @($Snapshot.Teams)) { if ($t.AdministratorId -and $state.ContainsKey($t.AdministratorId.ToLower())) { $t.AdministratorDisabled = $state[$t.AdministratorId.ToLower()] } }
    }
    catch { Write-Verbose "Team administrators could not be checked: $($_.Exception.Message)" }
}

# How a team that holds an administrator or build role is rated. The default team of a business unit has every user of that unit as a member,
# so a role on it reaches all of them. A team that includes guests can hold guest accounts. Anything else is listed for review only.
function Get-PrivilegedTeamRating {
    param([string]$EnvType, $Team, [string[]]$Roles, [bool]$HasGuest)
    $prodLike = ($EnvType -eq 'Production' -or $EnvType -eq 'Default')
    $prod = ($EnvType -eq 'Production')
    $admin = @($Roles | Where-Object { (Get-TeamRoleKind $_) -eq 'Admin' }).Count -gt 0
    $build = @($Roles | Where-Object { (Get-TeamRoleKind $_) -eq 'Build' }).Count -gt 0
    $isDefault = ($Team.IsDefault -eq $true)
    if ($isDefault -and $Roles -contains 'System Administrator') { return [pscustomobject]@{ Rating = $(if ($prodLike) { 'Fail' } else { 'Warning' }); Concern = 'The default team holds System Administrator, so every user in its business unit is an administrator' } }
    if ($isDefault -and $Roles -contains 'System Customizer') { return [pscustomobject]@{ Rating = $(if ($prodLike) { 'Warning' } else { 'Info' }); Concern = 'The default team holds System Customizer, so every user in its business unit can change the environment' } }
    if ($isDefault -and $build) { return [pscustomobject]@{ Rating = $(if ($prod) { 'Warning' } else { 'Info' }); Concern = 'The default team holds a build role, so every user in its business unit can build' } }
    if ($HasGuest -and $admin) { return [pscustomobject]@{ Rating = $(if ($prodLike) { 'Warning' } else { 'Info' }); Concern = 'A team with guest members holds an administrator role' } }
    if ($HasGuest -and $build) { return [pscustomobject]@{ Rating = $(if ($prod) { 'Warning' } else { 'Info' }); Concern = 'A team with guest members holds a build role' } }
    if ($admin) { return [pscustomobject]@{ Rating = 'Info'; Concern = 'Holds an administrator role' } }
    return [pscustomobject]@{ Rating = 'Info'; Concern = 'Holds a build role' }
}

function Test-DataverseTeam {
    param($EnvMap)
    $targets = @(Get-DataverseReadableTarget $EnvMap)
    if ($targets.Count -eq 0) { return }
    $src = 'Dataverse teams, team members and security roles per environment (needs access to each environment)'
    $envRows = New-Object System.Collections.ArrayList; $teamRows = New-Object System.Collections.ArrayList; $privRows = New-Object System.Collections.ArrayList
    $listRead = 0; $listCapped = 0; $privUnread = 0; $guestUnread = 0; $teamTotal = 0; $emptyTotal = 0; $adminOff = 0; $largest = 0; $partialAny = $false; $knownTotal = 0; $unknownTotal = 0; $countGaps = 0
    $notRead = 'Not read'
    foreach ($e in $targets) {
        $snap = Get-DataverseTeamSnapshot $e
        if (-not $snap.PrivRead) { $privUnread++ }
        try {
            if (@($snap.Teams).Count -gt 0) { Add-DataverseTeamMemberCount $e $snap; Add-DataverseTeamAdministratorState $e $snap }
            $listOk = [bool]$snap.Read
            $cap = [bool]$snap.TeamsCapped
            if ($listOk) { $listRead++; if ($cap) { $listCapped++ } }
            $nonAccess = @($snap.Teams | Where-Object { $_.Type -ne 1 })
            $known = @($nonAccess | Where-Object { $null -ne $_.MemberCount })
            $sum = 0; foreach ($t in $known) { $sum += [int]$t.MemberCount }
            $partial = $cap -or ($known.Count -lt $nonAccess.Count) -or (@($known | Where-Object MemberCountCapped).Count -gt 0)
            if ($listOk -and $partial) { $partialAny = $true }
            if ($listOk -and $known.Count -lt $nonAccess.Count) { $countGaps++ }
            $biggest = @($known | Sort-Object MemberCount -Descending | Select-Object -First 1)
            $nOwner = @($nonAccess | Where-Object { $_.Type -eq 0 -and $_.IsDefault -ne $true }).Count
            $nGroup = @($nonAccess | Where-Object { $_.Type -eq 2 }).Count
            $nM365 = @($nonAccess | Where-Object { $_.Type -eq 3 }).Count
            $nDefault = @($nonAccess | Where-Object { $_.IsDefault -eq $true }).Count
            $nEmpty = @($known | Where-Object { $_.MemberCount -eq 0 }).Count
            if ($listOk) {
                $teamTotal += $nonAccess.Count; $emptyTotal += $nEmpty; $knownTotal += $known.Count; $unknownTotal += ($nonAccess.Count - $known.Count)
                if ($biggest.Count -gt 0 -and [int]$biggest[0].MemberCount -gt $largest) { $largest = [int]$biggest[0].MemberCount }
                $adminOff += @($nonAccess | Where-Object { $_.AdministratorDisabled -eq $true }).Count
            }
            [void]$envRows.Add([pscustomobject]@{
                    Environment = $e.Name; Type = $e.Type
                    OwnerTeams = $(if ($listOk) { Format-AtLeast $nOwner $cap } else { $notRead })
                    SecurityGroupTeams = $(if ($listOk) { Format-AtLeast $nGroup $cap } else { $notRead })
                    Microsoft365GroupTeams = $(if ($listOk) { Format-AtLeast $nM365 $cap } else { $notRead })
                    AccessTeams = $(if ($null -ne $snap.AccessTeams) { Format-AtLeast $snap.AccessTeams $snap.AccessTeamsCapped } else { $notRead })
                    DefaultTeams = $(if ($listOk -and $snap.HasMembershipType) { Format-AtLeast $nDefault $cap } else { $notRead })
                    TeamMemberships = $(if (-not $listOk) { $notRead } elseif ($nonAccess.Count -eq 0) { '0' } elseif ($known.Count -eq 0) { $notRead } else { Format-AtLeast $sum $partial })
                    EmptyTeams = $(if (-not $listOk -or $known.Count -eq 0) { $notRead } else { Format-AtLeast $nEmpty $partial })
                    LargestTeam = $(if (-not $listOk -or $biggest.Count -eq 0) { $notRead } else { Format-AtLeast ([int]$biggest[0].MemberCount) ($partial -or [bool]$biggest[0].MemberCountCapped) })
                })
            foreach ($t in $nonAccess) {
                $tracked = @(Get-TeamTrackedRole $t)
                [void]$teamRows.Add([pscustomobject]@{
                        Sort = $(if ($null -ne $t.MemberCount) { [int]$t.MemberCount } else { -1 })
                        Row = [pscustomobject]@{
                            Environment = $e.Name; Type = $e.Type; Team = $t.Name; TeamType = $t.TypeLabel
                            Includes = $(if ($t.Type -eq 2 -or $t.Type -eq 3) { $t.Includes } else { '' })
                            Members = (Get-TeamMemberText $snap $t.Id)
                            Roles = ($tracked -join ', '); OtherRoles = (@($t.Roles).Count - $tracked.Count)
                            BusinessUnit = $t.BusinessUnit
                            Administrator = $(if ($t.Administrator -and $t.AdministratorDisabled -eq $true) { "$($t.Administrator) (disabled)" } else { $t.Administrator })
                            DefaultTeam = $(if ($null -eq $t.IsDefault) { '' } elseif ($t.IsDefault) { 'Yes' } else { 'No' })
                            EntraGroupId = $t.GroupId
                        }
                    })
            }
            # Teams that hold an administrator or build role, with the guests among their members.
            $priv = @($snap.Teams | Where-Object { @($_.Roles | Where-Object { Get-TeamRoleKind $_ }).Count -gt 0 })
            if ($priv.Count -gt 0) {
                Add-DataverseGuestTeam $e $snap
                if ($snap.GuestState -ne 'Read') { $guestUnread++ }
            }
            foreach ($t in $priv) {
                $held = @($t.Roles | Where-Object { Get-TeamRoleKind $_ } | Sort-Object)
                $guestN = $null
                if ($snap.GuestState -eq 'Read') { $guestN = $(if ($snap.GuestTeams.ContainsKey($t.Id)) { [int]$snap.GuestTeams[$t.Id] } else { 0 }) }
                $rate = Get-PrivilegedTeamRating -EnvType $e.Type -Team $t -Roles $held -HasGuest ($guestN -gt 0)
                if ($rate.Rating -ne 'Info') {
                    if ($t.IsDefault -eq $true) { Add-EnvFact $e.Id 'DefaultTeamPrivileged' $true }
                    elseif ($guestN -gt 0) { Add-EnvFact $e.Id 'GuestTeamPrivileged' $true }
                }
                [void]$privRows.Add([pscustomobject]@{
                        Environment = $e.Name; Type = $e.Type; Team = $t.Name; TeamType = $t.TypeLabel
                        Includes = $(if ($t.Type -eq 2 -or $t.Type -eq 3) { $t.Includes } else { '' })
                        Members = (Get-TeamMemberText $snap $t.Id)
                        GuestMembers = $(if ($null -eq $guestN) { $notRead } else { Format-AtLeast $guestN $snap.GuestsCapped })
                        Roles = ($held -join ', '); Rating = $rate.Rating; Concern = $rate.Concern
                    })
            }
        }
        catch { Write-Verbose "Teams in $($e.Name) could not be summarized: $($_.Exception.Message)" }
    }
    if ($listCapped -gt 0) {
        Add-Limitation 'Dataverse teams' "The team list was cut at $MaxTeamsPerEnvironment teams in $listCapped environment(s) (-MaxTeamsPerEnvironment), so team counts there are lower bounds. Teams that hold administrator, maker or transcript roles are always included."
    }
    if ($countGaps -gt 0) { Add-Limitation 'Dataverse teams' "Team member counts could not be read in full in $countGaps environment(s), so counts there are missing or lower bounds. The API call log shows which calls failed." }
    $unreadSnaps = @($targets | ForEach-Object { Get-DataverseTeamSnapshot $_ } | Where-Object { -not $_.Read })
    if ($unreadSnaps.Count -gt 0 -and $listRead -gt 0) {
        $sample = @($unreadSnaps | ForEach-Object { $_.Problems } | Where-Object { $_ } | Select-Object -First 1)
        Add-Limitation 'Dataverse teams' "The team list could not be read in $($unreadSnaps.Count) of $($targets.Count) accessible environment(s), so team counts are missing there$(if ($sample.Count -gt 0) { " ($($sample[0]))" }). The API call log shows which calls failed."
    }

    if ($listRead -eq 0) {
        $why = "Teams could not be read in any of the $($targets.Count) accessible environment(s). Needs a Dataverse role that can read the Team table."
        Add-Finding -Id '6.2' -Title 'Dataverse team counts by environment' -Status Unavailable -Source $src -Detail $why
        Add-Finding -Id '6.2' -Title 'Dataverse team membership counts by team' -Status Unavailable -Source $src -Detail $why
    }
    else {
        $conf = if ($listCapped -gt 0) { 'Sample' } else { '' }
        $sumNote = $(if ($partialAny) { 'Counts marked + are lower bounds (a count was cut, a team list was capped or a read failed). ' } else { '' })
        # Member counts can be missing (the grouped count and the per-team counts both failed); say so instead of showing zero.
        $countNote = if ($knownTotal -eq 0) { 'member counts could not be read' } else { "$emptyTotal with no members; the largest has $largest member(s)" + $(if ($unknownTotal -gt 0) { "; member counts are missing for $unknownTotal team(s)" } else { '' }) }
        $teamDetail = 'Counts are the people recorded in Dataverse for each team. A Microsoft Entra group team lists only people who have signed in to the environment, so it can be smaller than the group, and it can still list a person removed from the group until their next sign-in. Access teams are created per record, so they are only counted. Owner teams exclude the default team of each business unit, which is counted on its own.'
        Add-Finding -Id '6.2' -Title 'Dataverse team counts by environment' -Status Info -Source $src -Confidence $conf `
            -Value "$teamTotal team(s) (not counting access teams) in $listRead of $($targets.Count) accessible environment(s); $countNote" `
            -Evidence @($envRows | Select-Object -First $EvidenceRowLimit) -Detail ($sumNote + $teamDetail)
        $byTeam = @($teamRows | Sort-Object @{ Expression = 'Sort'; Descending = $true }, @{ Expression = { $_.Row.Environment } }, @{ Expression = { $_.Row.Team } } | ForEach-Object { $_.Row })
        $adminNote = if ($adminOff -gt 0) { "; $adminOff team(s) have a disabled administrator account" } else { '' }
        $byTeamCount = if ($knownTotal -eq 0) { 'member counts could not be read' } else { "largest first; $emptyTotal with no members" + $(if ($unknownTotal -gt 0) { "; member counts are missing for $unknownTotal team(s)" } else { '' }) }
        Add-Finding -Id '6.2' -Title 'Dataverse team membership counts by team' -Status Info -Source $src -Confidence $conf `
            -Value "$teamTotal team(s) listed with their member counts ($byTeamCount)$adminNote" `
            -Evidence @($byTeam | Select-Object -First $EvidenceRowLimit) -Detail ($sumNote + $teamDetail + ' A team with no members, or whose administrator account is disabled, is a candidate for cleanup. Roles lists the admin, maker and transcript roles the team holds and OtherRoles counts its other roles.') `
            -Recommendation $(if ($emptyTotal -gt 0 -or $adminOff -gt 0) { 'Recommended: review teams with no members or a disabled administrator, and remove the ones that are no longer used.' } else { '' })
    }

    $nFail = @($privRows | Where-Object Rating -eq 'Fail').Count
    $nWarn = @($privRows | Where-Object Rating -eq 'Warning').Count
    $privSt = if ($nFail -gt 0) { 'Fail' } elseif ($nWarn -gt 0) { 'Warning' } elseif ($privRows.Count -gt 0) { 'Info' } elseif ($privUnread -gt 0) { 'Unavailable' } else { 'Pass' }
    $privNote = ''
    if ($privUnread -gt 0) { $privNote += "; the roles of teams could not be read in $privUnread of $($targets.Count) accessible environment(s)" }
    if ($guestUnread -gt 0) { $privNote += "; guest members could not be read in $guestUnread environment(s), so a team with guests may be rated lower than it should be" }
    $privSorted = @($privRows | Sort-Object @{ Expression = { switch ($_.Rating) { 'Fail' { 0 } 'Warning' { 1 } default { 2 } } } }, Environment, Team)
    Add-Finding -Id '6.2' -AlsoCovers @('6.1') -Title 'Teams that hold administrator or build roles' -Status $privSt -Severity 'High' -Source $src `
        -Value "$($privRows.Count) team(s) hold an administrator or build role: $nFail rated Fail, $nWarn rated Warning$privNote" -Evidence @($privSorted | Select-Object -First $EvidenceRowLimit) `
        -Detail ('Administrator roles are System Administrator and System Customizer; build roles are Environment Maker, Bot Contributor and Bot Author. A role held by a team reaches every member of the team. The default team of a business unit has every user in that unit as a member, so a role on it reaches all of them: it is rated Fail when it holds System Administrator in a production or default environment. A team counts as having guests only when an enabled guest user was found among its members (the first 200 guests of each environment are read). Teams with neither concern are listed as Info for review. Members counts people recorded in Dataverse; a Microsoft Entra group team lists only people who have signed in.') `
        -Recommendation $(if ($privSt -eq 'Fail' -or $privSt -eq 'Warning') { 'Remove the administrator or build role from the default team and from teams that include guests. Give these roles to named teams with a small, reviewed membership and keep guest accounts out of them.' } elseif ($privSt -eq 'Unavailable') { 'Make sure the signed-in user can read teams and their roles in each environment, then run the review again.' } else { '' })
}

# ---- Dataverse structure: business units (6.2) and column security (6.3)
function Test-DataverseStructure {
    param($EnvMap)
    $targets = @(Get-DataverseReadableTarget $EnvMap)
    if ($targets.Count -eq 0) { return }
    $src = 'Dataverse business units and column security per environment (needs access to each environment)'
    $buRows = New-Object System.Collections.ArrayList; $csRows = New-Object System.Collections.ArrayList
    $buRead = 0; $prodRead = 0; $prodRootOnly = 0; $unitTotal = 0
    $csRead = 0; $prodCsRead = 0; $prodNoProfile = 0; $profileTotal = 0; $columns = @{}; $tables = @{}; $permCut = 0
    foreach ($e in $targets) {
        $base = ([string]$e.Url).TrimEnd('/'); $h = Get-DataverseHeaders
        try {
            $b = Invoke-Api -Name "Dataverse: business units ($($e.Name))" -Uri "$base/api/data/v9.2/businessunits?`$select=businessunitid,name,_parentbusinessunitid_value,isdisabled" -Resource $base -Paged -MaxPages 10 -ExtraHeaders $h
            if ($b.Ok) {
                $buRead++
                $units = @($b.Data)
                $unitTotal += $units.Count
                if ($e.Type -eq 'Production') { $prodRead++; if (@($units | Where-Object { -not $_.isdisabled }).Count -le 1) { $prodRootOnly++ } }
                $byId = @{}
                foreach ($u in $units) { $byId[([string]$u.businessunitid).ToLower()] = $u }
                # Users per business unit come from one grouped FetchXML count (it scans at most 50,000 rows); if the service refuses it the column reads Not read.
                $userCounts = @{}; $usersRead = $false
                $fx = '<fetch aggregate="true"><entity name="systemuser"><attribute name="systemuserid" alias="n" aggregate="count"/><attribute name="businessunitid" alias="bu" groupby="true"/><filter><condition attribute="isdisabled" operator="eq" value="0"/><condition attribute="accessmode" operator="ne" value="4"/></filter></entity></fetch>'
                $ua = Invoke-Api -Name "Dataverse: users per business unit ($($e.Name))" -Uri "$base/api/data/v9.2/systemusers?fetchXml=$([uri]::EscapeDataString($fx))" -Resource $base -ExtraHeaders $h -NoServerRetry
                if ($ua.Ok) {
                    $usersRead = $true
                    foreach ($row in @(Get-Prop $ua.Data 'value' @())) { $userCounts[([string](Get-Prop $row 'bu' '')).ToLower()] = [int](Get-Prop $row 'n' 0) }
                }
                $snap = Get-DataverseTeamSnapshot $e
                $teamsKnown = ($snap.Read -and $snap.HasMembershipType)
                foreach ($u in @($units | Sort-Object { [string]$_.name })) {
                    $id = ([string]$u.businessunitid).ToLower()
                    $parentId = ([string]$u._parentbusinessunitid_value).ToLower()
                    $level = 1; $walk = $parentId; $guard = 0
                    while ($walk -and $byId.ContainsKey($walk) -and $guard -lt 25) { $level++; $walk = ([string]$byId[$walk]._parentbusinessunitid_value).ToLower(); $guard++ }
                    [void]$buRows.Add([pscustomobject]@{
                            Environment = $e.Name; Type = $e.Type; BusinessUnit = [string]$u.name
                            ParentBusinessUnit = $(if ($parentId -and $byId.ContainsKey($parentId)) { [string]$byId[$parentId].name } else { '' })
                            Level = $level; Disabled = $(if ($u.isdisabled) { 'Yes' } else { 'No' })
                            Users = $(if ($usersRead) { $(if ($userCounts.ContainsKey($id)) { $userCounts[$id] } else { 0 }) } else { 'Not read' })
                            Teams = $(if ($teamsKnown) { Format-AtLeast @($snap.Teams | Where-Object { $_.BusinessUnitId.ToLower() -eq $id -and $_.Type -ne 1 }).Count $snap.TeamsCapped } else { 'Not read' })
                        })
                }
            }
        }
        catch { Write-Verbose "Business units in $($e.Name) could not be summarized: $($_.Exception.Message)" }
        try {
            $expand = "&`$expand=systemuserprofiles_association(`$select=systemuserid),teamprofiles_association(`$select=teamid)"
            $fp = Invoke-Api -Name "Dataverse: column security profiles ($($e.Name))" -Uri "$base/api/data/v9.2/fieldsecurityprofiles?`$select=fieldsecurityprofileid,name$expand" -Resource $base -Paged -MaxPages 5 -ExtraHeaders $h -NoServerRetry
            $withMembers = $true
            if (-not $fp.Ok -and $fp.Status -eq 400) {
                $withMembers = $false
                $fp = Invoke-Api -Name "Dataverse: column security profiles, basic ($($e.Name))" -Uri "$base/api/data/v9.2/fieldsecurityprofiles?`$select=fieldsecurityprofileid,name" -Resource $base -Paged -MaxPages 5 -ExtraHeaders $h -NoServerRetry
            }
            if ($fp.Ok) {
                $csRead++
                if ($e.Type -eq 'Production') { $prodCsRead++; if (@($fp.Data).Count -eq 0) { $prodNoProfile++ } }
                $perm = Invoke-Api -Name "Dataverse: secured columns ($($e.Name))" -Uri "$base/api/data/v9.2/fieldpermissions?`$select=_fieldsecurityprofileid_value,entityname,attributelogicalname" -Resource $base -Paged -MaxPages 20 -ExtraHeaders $h -NoServerRetry
                $perProfile = @{}; $permOk = [bool]$perm.Ok
                if ($permOk) {
                    if ($perm.Truncated) { $permCut++ }
                    foreach ($p in @($perm.Data)) {
                        $pk = ([string](Get-Prop $p '_fieldsecurityprofileid_value' '')).ToLower()
                        if (-not $perProfile.ContainsKey($pk)) { $perProfile[$pk] = New-Object System.Collections.ArrayList }
                        [void]$perProfile[$pk].Add($p)
                        $columns["$($e.Id)|$($p.entityname)|$($p.attributelogicalname)"] = 1
                        $tables["$($e.Id)|$($p.entityname)"] = 1
                    }
                }
                foreach ($pr in @($fp.Data | Sort-Object { [string]$_.name })) {
                    $profileTotal++
                    $pk = ([string]$pr.fieldsecurityprofileid).ToLower()
                    $list = @($perProfile[$pk])
                    [void]$csRows.Add([pscustomobject]@{
                            Environment = $e.Name; Type = $e.Type; Profile = [string]$pr.name
                            SecuredColumns = $(if ($permOk) { $list.Count } else { 'Not read' })
                            Tables = $(if ($permOk) { @($list | ForEach-Object { [string]$_.entityname } | Select-Object -Unique).Count } else { 'Not read' })
                            Users = $(if ($withMembers) { @(Get-Prop $pr 'systemuserprofiles_association' @()).Count } else { 'Not read' })
                            Teams = $(if ($withMembers) { @(Get-Prop $pr 'teamprofiles_association' @()).Count } else { 'Not read' })
                        })
                }
            }
        }
        catch { Write-Verbose "Column security in $($e.Name) could not be summarized: $($_.Exception.Message)" }
    }

    if ($buRead -eq 0) { Add-Finding -Id '6.2' -Title 'Business unit structure' -Status Unavailable -Source $src -Detail "Business units could not be read in any of the $($targets.Count) accessible environment(s). Needs a Dataverse role that can read the Business Unit table." }
    else {
        Add-Finding -Id '6.2' -Title 'Business unit structure' -Status Info -Source $src `
            -Value "$unitTotal business unit(s) in $buRead of $($targets.Count) accessible environment(s); production environments with only the root business unit: $prodRootOnly of $prodRead" -Evidence @($buRows | Select-Object -First $EvidenceRowLimit) `
            -Detail 'Business units are the data boundary in Dataverse: a role with business unit depth sees records owned by that unit and the units below it, and a role with organization depth sees everything. An environment with only the root business unit has no boundary other than roles, teams and column security. That can be right for a single team, so this finding is informational. Users counts enabled, interactive users and Teams counts owner and group teams (access teams are not counted).'
    }
    if ($csRead -eq 0) { Add-Finding -Id '6.3' -Title 'Column security profiles and secured columns' -Status Unavailable -Source $src -Detail "Column security profiles could not be read in any of the $($targets.Count) accessible environment(s). Needs a Dataverse role that can read column security profiles." }
    else {
        $cutNote = if ($permCut -gt 0) { "; the secured column list was cut in $permCut environment(s), so those counts are lower bounds" } else { '' }
        Add-Finding -Id '6.3' -Title 'Column security profiles and secured columns' -Status Info -Source $src `
            -Value "$profileTotal column security profile(s) protect $($columns.Count) column(s) in $($tables.Count) table(s) in $csRead of $($targets.Count) accessible environment(s); production environments with no profile: $prodNoProfile of $prodCsRead$cutNote" -Evidence @($csRows | Select-Object -First $EvidenceRowLimit) `
            -Detail 'Column security hides or locks single columns (for example a national ID or a salary) from users who would otherwise see them through their table role. This script cannot tell which columns hold sensitive data, so it reports what is protected and leaves the judgment to you. Users and Teams count the people and teams that are members of each profile.' `
            -Recommendation $(if ($prodNoProfile -gt 0) { 'Recommended: if production tables hold personal, financial or health data, protect those columns with column security profiles and give each profile a small, reviewed membership.' } else { '' })
    }
}

# ---- who holds the roles that let people build agents (9.8)
function Test-DataverseAuthorRole {
    param($EnvMap)
    $targets = @(Get-DataverseReadableTarget $EnvMap)
    if ($targets.Count -eq 0) { return }
    $src = 'Dataverse users, teams and security roles per environment (needs access to each environment)'
    $roles = @(
        @{ Label = 'System Administrator'; Test = "o/name eq 'System Administrator'"; Like = 'System Administrator' }
        @{ Label = 'System Customizer'; Test = "o/name eq 'System Customizer'"; Like = 'System Customizer' }
        @{ Label = 'Environment Maker'; Test = "o/name eq 'Environment Maker'"; Like = 'Environment Maker' }
        @{ Label = 'Bot Author (deprecated)'; Test = "startswith(o/name,'Bot Author')"; Like = 'Bot Author*' }
        @{ Label = 'Bot Contributor'; Test = "o/name eq 'Bot Contributor'"; Like = 'Bot Contributor' }
    )
    $rows = New-Object System.Collections.ArrayList
    $read = 0; $highest = @{}; $notRead = 'Not read'
    foreach ($e in $targets) {
        $base = ([string]$e.Url).TrimEnd('/'); $h = Get-DataverseHeaders
        $snap = Get-DataverseTeamSnapshot $e
        if ($snap.PrivRead -and @($snap.Teams).Count -gt 0) { try { Add-DataverseTeamMemberCount $e $snap } catch { Write-Verbose "Team member counts could not be read in $($e.Name): $($_.Exception.Message)" } }
        foreach ($ro in $roles) {
            try {
                $users = $notRead
                $u = Invoke-Api -Name "Dataverse: users with $($ro.Label) ($($e.Name))" -Uri "$base/api/data/v9.2/systemusers?`$select=systemuserid&`$filter=isdisabled eq false and accessmode ne 4 and systemuserroles_association/any(o:$($ro.Test))&`$top=1&`$count=true" -Resource $base -ExtraHeaders $h -NoServerRetry
                if ($u.Ok) {
                    $n = Get-Prop $u.Data '@odata.count' $null
                    if ($null -ne $n) {
                        $users = Format-AtLeast ([int]$n) ([int]$n -ge 5000)
                        if (-not $highest.ContainsKey($ro.Label) -or [int]$n -gt $highest[$ro.Label]) { $highest[$ro.Label] = [int]$n }
                    }
                }
                $teamsText = $notRead; $memberText = $notRead
                if ($snap.PrivRead) {
                    $held = @($snap.Teams | Where-Object { @($_.Roles | Where-Object { $_ -like $ro.Like }).Count -gt 0 })
                    $known = @($held | Where-Object { $null -ne $_.MemberCount })
                    $sum = 0; foreach ($t in $known) { $sum += [int]$t.MemberCount }
                    $teamsText = [string]$held.Count
                    if ($held.Count -eq 0) { $memberText = '0' }
                    elseif ($known.Count -gt 0) { $memberText = Format-AtLeast $sum (($known.Count -lt $held.Count) -or (@($known | Where-Object MemberCountCapped).Count -gt 0)) }
                }
                if ($u.Ok -or $snap.PrivRead) { $read++ }
                [void]$rows.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Role = $ro.Label; UsersWithRole = $users; TeamsWithRole = $teamsText; TeamMemberships = $memberText })
            }
            catch { Write-Verbose "Role $($ro.Label) in $($e.Name) could not be counted: $($_.Exception.Message)" }
        }
    }
    if ($read -eq 0) { Add-Finding -Id '9.8' -Title 'Who holds the agent author roles' -Status Unavailable -Source $src -Detail "Users and teams with the author roles could not be read in any of the $($targets.Count) accessible environment(s). Needs a Dataverse role that can read users, teams and security roles."; return }
    $top = (@('Environment Maker', 'System Customizer', 'System Administrator') | ForEach-Object { if ($highest.ContainsKey($_)) { "$_ $($highest[$_])" } } | Where-Object { $_ }) -join ', '
    $manyAdmins = (@('System Administrator', 'System Customizer') | Where-Object { $highest.ContainsKey($_) -and $highest[$_] -gt 5 }).Count -gt 0
    Add-Finding -Id '9.8' -Title 'Who holds the agent author roles' -Status Info -Source $src `
        -Value "Highest number of users holding a role in one environment: $(if ($top) { $top } else { 'not read' }); $($targets.Count) accessible environment(s) checked" -Evidence @($rows | Select-Object -First $EvidenceRowLimit) `
        -Detail 'These roles let people create and change agents: System Administrator, System Customizer, Environment Maker, Bot Contributor and Bot Author (deprecated). Users who hold several roles are counted in each. Counts are enabled, interactive users who hold the role directly, and stop at 5000; TeamsWithRole and TeamMemberships show the teams that hold it, and each team member is a person who holds the role through the team (a person in two teams counts twice). Custom roles with the same privileges are not evaluated, and role names are matched in English.' `
        -Recommendation $(if ($manyAdmins) { 'Recommended: keep System Administrator and System Customizer to a few named people, give makers Environment Maker in development environments only, and assign roles through group teams.' } else { '' })
}

# ---- application users and the roles they hold (5.4)
function Test-DataverseApplicationUser {
    param($EnvMap)
    $targets = @(Get-DataverseReadableTarget $EnvMap)
    if ($targets.Count -eq 0) { return }
    $src = 'Dataverse application users and their security roles per environment (needs access to each environment)'
    $rows = New-Object System.Collections.ArrayList
    $read = 0; $cut = 0; $noRoles = 0
    foreach ($e in $targets) {
        $base = ([string]$e.Url).TrimEnd('/'); $h = Get-DataverseHeaders
        try {
            $uri = "$base/api/data/v9.2/systemusers?`$select=systemuserid,fullname,applicationid,isdisabled,accessmode&`$filter=applicationid ne null or accessmode eq 4"
            $r = Invoke-Api -Name "Dataverse: application users ($($e.Name))" -Uri ($uri + "&`$expand=systemuserroles_association(`$select=name)") -Resource $base -Paged -MaxPages 10 -ExtraHeaders $h -NoServerRetry
            $withRoles = $true
            if (-not $r.Ok -and $r.Status -eq 400) { $withRoles = $false; $r = Invoke-Api -Name "Dataverse: application users, without roles ($($e.Name))" -Uri $uri -Resource $base -Paged -MaxPages 10 -ExtraHeaders $h -NoServerRetry }
            if (-not $r.Ok) { continue }
            $read++
            if ($r.Truncated) { $cut++ }
            foreach ($u in @($r.Data)) {
                $names = @(@(Get-Prop $u 'systemuserroles_association' @()) | ForEach-Object { [string]$_.name } | Where-Object { $_ } | Sort-Object)
                if ($withRoles -and $names.Count -eq 0 -and -not $u.isdisabled) { $noRoles++ }
                [void]$rows.Add([pscustomobject]@{
                        Environment = $e.Name; Type = $e.Type; ApplicationUser = [string]$u.fullname; ApplicationId = [string]$u.applicationid
                        Disabled = $(if ($u.isdisabled) { 'Yes' } else { 'No' }); Roles = $(if ($withRoles) { $names -join ', ' } else { 'Not read' })
                    })
            }
        }
        catch { Write-Verbose "Application users in $($e.Name) could not be read: $($_.Exception.Message)" }
    }
    if ($read -eq 0) { Add-Finding -Id '5.4' -Title 'Application users and the roles they hold' -Status Unavailable -Source $src -Detail "Application users could not be read in any of the $($targets.Count) accessible environment(s). Needs a Dataverse role that can read users and security roles."; return }
    $enabled = @($rows | Where-Object Disabled -eq 'No')
    $admin = @($enabled | Where-Object { $_.Roles -match '(^|, )System Administrator(,|$)' })
    $sorted = @($rows | Sort-Object @{ Expression = { if ($_.Disabled -eq 'No' -and $_.Roles -match '(^|, )System Administrator(,|$)') { 0 } elseif ($_.Disabled -eq 'No') { 1 } else { 2 } } }, Environment, ApplicationUser)
    $cutNote = if ($cut -gt 0) { "; the list was cut in $cut environment(s), so counts there are lower bounds" } else { '' }
    Add-Finding -Id '5.4' -Title 'Application users and the roles they hold' -Status Info -Source $src `
        -Value "$($rows.Count) application user(s) in $read of $($targets.Count) accessible environment(s): $($enabled.Count) enabled, $($admin.Count) of them with System Administrator, $noRoles enabled with no role$cutNote" -Evidence @($sorted | Select-Object -First $EvidenceRowLimit) `
        -Detail 'Application users are the service principals (app registrations) that call Dataverse, for example from flows, connections and pipelines. The list includes users that Microsoft creates for its own services. Roles are the roles assigned to the user directly; roles given through a team are not listed. The existing System Administrator check above stays a separate Warning.' `
        -Recommendation $(if ($enabled.Count -gt 0) { 'Recommended: confirm each enabled application user is still needed, give it a least-privilege role, and check its app registration owners and secret or certificate expiry in Microsoft Entra ID.' } else { '' })
}

# ---- Dataverse service endpoints, secret-like environment variables and default publisher use (8.6, 5.10, 13.1)
function Test-DataverseIntegration {
    param($EnvMap)
    $targets = @(Get-DataverseReadableTarget $EnvMap)
    if ($targets.Count -eq 0) { return }
    $src = 'Dataverse service endpoints, environment variables and solutions per environment (needs access to each environment)'
    $ep = New-Object System.Collections.ArrayList; $ev = New-Object System.Collections.ArrayList; $dp = New-Object System.Collections.ArrayList
    $epRead = 0; $evRead = 0; $evTotal = 0; $evSecret = 0; $dpRead = 0
    $secretName = '(?i)(secret|passw|pwd|api[-_ ]?key|apikey|token|credential|connection[-_ ]?string|private[-_ ]?key|bearer|sas[-_ ]?(key|token)|subscription[-_ ]?key|access[-_ ]?key)'
    # A name that ends in a word like endpoint, url or id describes where a secret lives or which one it is, not the secret itself ("Token Endpoint").
    $notTheSecret = '(?i)(^|[^a-z0-9])(endpoint|url|uri|address|name|id|header|path|expiry|expiration|version|type|lifetime)\s*$'
    foreach ($e in $targets) {
        $base = ([string]$e.Url).TrimEnd('/'); $h = Get-DataverseHeaders; $ha = Get-DataverseHeaders -Annotated
        try {
            $r = Invoke-Api -Name "Dataverse: service endpoints ($($e.Name))" -Uri "$base/api/data/v9.2/serviceendpoints?`$select=serviceendpointid,name,contract,authtype,url,namespaceaddress,ismanaged" -Resource $base -Paged -MaxPages 5 -ExtraHeaders $ha -NoServerRetry
            if ($r.Ok) {
                $epRead++
                foreach ($s in @($r.Data)) {
                    # Only the host is kept: the URL, its query string and any key in it are never written to the results.
                    $hostName = Get-UrlHostName ([string](Get-Prop $s 'url' ''))
                    if (-not $hostName) { $hostName = Get-UrlHostName ([string](Get-Prop $s 'namespaceaddress' '')) }
                    $contract = Get-DataverseAnnotation $s 'contract'; if (-not $contract) { $contract = [string](Get-Prop $s 'contract' '') }
                    $auth = Get-DataverseAnnotation $s 'authtype'; if (-not $auth) { $auth = [string](Get-Prop $s 'authtype' '') }
                    # The platform creates a Managed Data Lake endpoint (contract 10) in every environment. It has no address and is not something a customer registered.
                    $isPlatform = (-not $hostName) -and (([string](Get-Prop $s 'contract' '') -eq '10') -or $contract -eq 'Managed Data Lake')
                    [void]$ep.Add([pscustomobject]@{
                            Environment = $e.Name; Type = $e.Type; Endpoint = [string](Get-Prop $s 'name' ''); Contract = $contract; Authentication = $auth
                            DestinationHost = $hostName; Hosting = $(if ($isPlatform) { 'Microsoft platform' } elseif (-not $hostName) { 'Unknown' } elseif (Test-MicrosoftHostName $hostName) { 'Microsoft or Azure' } else { 'Other' })
                            Managed = $(if ((Get-Prop $s 'ismanaged' $false)) { 'Yes' } else { 'No' })
                        })
                }
            }
        }
        catch { Write-Verbose "Service endpoints in $($e.Name) could not be read: $($_.Exception.Message)" }
        try {
            $r = Invoke-Api -Name "Dataverse: environment variable definitions ($($e.Name))" -Uri "$base/api/data/v9.2/environmentvariabledefinitions?`$select=schemaname,displayname,type,ismanaged" -Resource $base -Paged -MaxPages 10 -ExtraHeaders $ha -NoServerRetry
            if ($r.Ok) {
                $evRead++
                foreach ($d in @($r.Data)) {
                    $evTotal++
                    $label = [string](Get-Prop $d 'displayname' ''); if (-not $label) { $label = [string](Get-Prop $d 'schemaname' '') }
                    $isSecretType = ([string](Get-Prop $d 'type' '') -eq '100000005')
                    if ($isSecretType) { $evSecret++; continue }
                    $schema = [string](Get-Prop $d 'schemaname' '')
                    $matched = @($label, $schema) | Where-Object { $_ -and $_ -match $secretName } | Select-Object -First 1
                    if (-not $matched) { continue }
                    if (($matched -creplace '([a-z0-9])([A-Z])', '$1 $2') -match $notTheSecret) { continue }
                    $typeLabel = Get-DataverseAnnotation $d 'type'; if (-not $typeLabel) { $typeLabel = [string](Get-Prop $d 'type' '') }
                    [void]$ev.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Variable = $label; VariableType = $typeLabel; Managed = $(if ((Get-Prop $d 'ismanaged' $false)) { 'Yes' } else { 'No' }) })
                }
            }
        }
        catch { Write-Verbose "Environment variables in $($e.Name) could not be read: $($_.Exception.Message)" }
        try {
            $r = Invoke-Api -Name "Dataverse: solution publishers ($($e.Name))" -Uri "$base/api/data/v9.2/solutions?`$select=uniquename,friendlyname,ismanaged&`$filter=isvisible eq true&`$expand=publisherid(`$select=publisherid,uniquename,friendlyname,customizationprefix)" -Resource $base -Paged -MaxPages 10 -ExtraHeaders $h -NoServerRetry
            if ($r.Ok) {
                $dpRead++
                foreach ($s in @($r.Data | Where-Object { $_.uniquename -notin @('Default', 'Active', 'Basic', 'System') })) {
                    $pub = Get-Prop $s 'publisherid' $null
                    if ($null -eq $pub) { continue }
                    $pubId = ([string](Get-Prop $pub 'publisherid' '')).ToLower()
                    if ($pubId -ne 'd21aab71-79e7-11dd-8874-00188b01e34f' -and ([string](Get-Prop $pub 'uniquename' '')) -notmatch '(?i)^(cds)?defaultpublisher') { continue }
                    $solName = [string](Get-Prop $s 'friendlyname' ''); if (-not $solName) { $solName = [string](Get-Prop $s 'uniquename' '') }
                    [void]$dp.Add([pscustomobject]@{ Environment = $e.Name; Type = $e.Type; Solution = $solName; Publisher = [string](Get-Prop $pub 'friendlyname' ''); Prefix = [string](Get-Prop $pub 'customizationprefix' ''); Managed = $(if ((Get-Prop $s 'ismanaged' $false)) { 'Yes' } else { 'No' }) })
                }
            }
        }
        catch { Write-Verbose "Solution publishers in $($e.Name) could not be read: $($_.Exception.Message)" }
    }

    if ($epRead -eq 0) { Add-Finding -Id '8.6' -Title 'Dataverse service endpoints and webhooks' -Status Unavailable -Severity 'High' -Source $src -Detail "Service endpoints could not be read in any of the $($targets.Count) accessible environment(s). Needs a Dataverse role that can read the Service Endpoint table." }
    else {
        # Endpoints the platform creates for its own features are listed but are not customer destinations, so they are neither counted nor rated.
        $own = @($ep | Where-Object { $_.Hosting -ne 'Microsoft platform' })
        $platformCount = $ep.Count - $own.Count
        $outside = @($own | Where-Object { $_.Hosting -ne 'Microsoft or Azure' })
        $epSt = if ($outside.Count -gt 0) { 'Warning' } elseif ($own.Count -gt 0) { 'Info' } else { 'Pass' }
        $epSorted = @($ep | Sort-Object @{ Expression = { if ($_.Hosting -eq 'Other') { 0 } elseif ($_.Hosting -eq 'Unknown') { 1 } elseif ($_.Hosting -eq 'Microsoft or Azure') { 2 } else { 3 } } }, Environment, Endpoint)
        Add-Finding -Id '8.6' -Title 'Dataverse service endpoints and webhooks' -Status $epSt -Severity 'High' -Source $src -Confidence Heuristic `
            -Value "$($own.Count) service endpoint(s) and webhook(s) in $epRead of $($targets.Count) accessible environment(s); $($outside.Count) not confirmed as hosted by Microsoft or Azure$(if ($platformCount -gt 0) { "; $platformCount Microsoft-managed platform endpoint(s) not counted" })" -Evidence @($epSorted | Select-Object -First $EvidenceRowLimit) `
            -Detail 'Service endpoints and webhooks let Dataverse send record data to another system when something happens. The destination host is read from the endpoint address and compared with Microsoft and Azure domains; this is a heuristic, a customer-owned app on Azure still counts as Azure-hosted, and being on Azure does not mean the destination is approved. Endpoints the platform creates for its own features, such as Managed Data Lake, have no address; they are listed as Microsoft platform and are not counted. Only the host is shown: the address, its query string and any key in it are never recorded. Authentication shows how Dataverse signs in (a key in the HTTP query string sits in the address itself).' `
            -Recommendation $(if ($epSt -eq 'Warning') { 'Confirm each destination outside Microsoft and Azure is approved and covered by your data policies, prefer an authentication type that keeps the key out of the address, and remove endpoints that are no longer used.' } else { '' })
    }
    if ($evRead -eq 0) { Add-Finding -Id '5.10' -Title 'Environment variables that may hold secrets as plain text (heuristic)' -Status Unavailable -Severity 'High' -Source $src -Confidence Heuristic -Detail "Environment variable definitions could not be read in any of the $($targets.Count) accessible environment(s). Needs a Dataverse role that can read environment variable definitions." }
    else {
        Add-Finding -Id '5.10' -Title 'Environment variables that may hold secrets as plain text (heuristic)' -Status $(if ($ev.Count -gt 0) { 'Info' } else { 'Pass' }) -Severity 'High' -Source $src -Confidence Heuristic `
            -Value "$($ev.Count) of $evTotal environment variable(s) in $evRead of $($targets.Count) accessible environment(s) have a name that suggests a secret but are not the Secret type; $evSecret use the Secret type" -Evidence @($ev | Select-Object -First $EvidenceRowLimit) `
            -Detail 'The check looks at the names of environment variable definitions (words such as password, secret, token, key or connection string) and at their type. A Secret type variable keeps its value in Azure Key Vault. The values themselves are never read, so a name can match without any secret being stored, and a secret stored under a harmless name is not found.' `
            -Recommendation $(if ($ev.Count -gt 0) { 'Recommended: check these variables and move any real secret to a Secret type variable backed by Azure Key Vault, then rotate the value that was stored as plain text.' } else { '' })
    }
    if ($dpRead -eq 0) { Add-Finding -Id '13.1' -Title 'Solutions that use the default publisher' -Status Unavailable -Source $src -Detail "Solutions and their publishers could not be read in any of the $($targets.Count) accessible environment(s)." }
    else {
        Add-Finding -Id '13.1' -Title 'Solutions that use the default publisher' -Status $(if ($dp.Count -gt 0) { 'Info' } else { 'Pass' }) -Source $src `
            -Value "$($dp.Count) solution(s) use the default publisher in $dpRead of $($targets.Count) accessible environment(s)" -Evidence @($dp | Select-Object -First $EvidenceRowLimit) `
            -Detail 'Every environment has a default publisher. A solution that uses it gets a generic customization prefix, so its components cannot be traced to a team or product. The built-in Default, Active, Basic and System solutions are left out. The default publisher is recognized by its unique name (DefaultPublisher or CDSDefaultPublisher) or its fixed identifier.' `
            -Recommendation $(if ($dp.Count -gt 0) { 'Recommended: create a publisher with your own prefix and create solutions under it, so components can be traced and solutions move between environments cleanly.' } else { '' })
    }
}

# ---- Copilot credit allocation and overage controls per environment
function Test-CreditControls {
    param($EnvMap)
    $allDv = @($EnvMap.Values | Where-Object { $_.DataverseId })
    $targets = @($allDv | Select-Object -First $MaxEntitlementEnvironments)
    if ($targets.Count -eq 0) { return }
    if ($allDv.Count -gt $targets.Count) {
        Add-Limitation 'Copilot credits' "Credit entitlements were read for $($targets.Count) of $($allDv.Count) Dataverse environments (-MaxEntitlementEnvironments $MaxEntitlementEnvironments)."
        $script:StepConfidence = 'Sample'
    }
    $src = 'api.powerplatform.com licensing/environments/{id}/entitlements (MCSMessages = Copilot credits)'
    $rows = New-Object System.Collections.ArrayList; $failed = 0
    foreach ($e in $targets) {
        $r = Invoke-Api -Name "Licensing: environment entitlements ($($e.Name))" -Uri "https://$PowerPlatformApiHost/licensing/environments/$($e.Id)/entitlements?api-version=$ApiVersion" -Resource "https://$PowerPlatformApiHost"
        if (-not $r.Ok) { $failed++; continue }
        $list = if ($r.Data -is [array]) { @($r.Data) } else { @(Get-Prop $r.Data 'value' @($r.Data)) }
        $m = @($list | Where-Object { [string](Get-Prop $_ 'entitlementId' '') -eq 'MCSMessages' } | Select-Object -First 1)
        if ($m.Count -eq 0) { continue }
        $cap = Get-Prop $m[0] 'entitlement.capacity'
        $rules = @(Get-Prop $cap 'enforcementRules' @())
        $tp = @($rules | Where-Object { [string]$_.ruleType -eq 'TenantPool' -and [bool]$_.enabled }).Count -gt 0
        $pg = (@($rules | Where-Object { [string]$_.ruleType -eq 'PayGo' -and [bool]$_.enabled }).Count -gt 0) -or ([double](Get-Prop $m[0] 'entitlement.payGo.consumed.value' 0) -gt 0)
        Add-EnvFact $e.Id 'CreditPool' $tp
        Add-EnvFact $e.Id 'CreditAllocated' ([double](Get-Prop $cap 'allocated.value' 0))
        [void]$rows.Add([pscustomobject]@{
                Environment = $e.Name; Type = $e.Type; Allocated = [double](Get-Prop $cap 'allocated.value' 0); Consumed = [double](Get-Prop $cap 'consumed.value' 0)
                DrawsFromTenantPool = $tp; PayAsYouGo = $pg; Status = [string](Get-Prop $cap 'status' ''); Rules = (($rules | ForEach-Object { "$($_.ruleType)=$($_.enabled)" }) -join '; ')
            })
    }
    if ($rows.Count -eq 0) {
        Add-Finding -Id '15.2' -Title 'Copilot credit controls per environment' -Status Unavailable -Source $src -Detail "No MCSMessages entitlement returned ($failed call(s) failed). The environment entitlements endpoint may be unavailable for this tenant or role."
        return
    }
    $pool = @($rows | Where-Object DrawsFromTenantPool)
    $explore = @($rows | Where-Object { $_.Type -in @('Developer', 'Trial', 'Sandbox') -and $_.Consumed -gt 0 })
    $over = @($rows | Where-Object { $_.Status -match 'Overage' })
    $pg = @($rows | Where-Object PayAsYouGo)
    $unbounded = @($rows | Where-Object { $_.DrawsFromTenantPool -and $_.Allocated -eq 0 -and $_.Type -in @('Developer', 'Trial', 'Sandbox', 'Default') })
    $st = if ($over.Count -gt 0 -or $unbounded.Count -gt 0) { 'Warning' } else { 'Pass' }
    Add-Finding -Id '15.2' -Title 'Copilot credit boundaries by environment' -Status $st -Severity 'High' -Source $src `
        -Value "$($rows.Count) environments with a credit entitlement: drawing from tenant pool $($pool.Count); pay-as-you-go $($pg.Count); in overage $($over.Count); non-production drawing from the pool with no allocation $($unbounded.Count)" -Evidence @($rows | Sort-Object Consumed -Descending | Select-Object -First $EvidenceRowLimit) `
        -Recommendation $(if ($st -ne 'Pass') { 'Allocate defined credits to exploration and test environments and turn off tenant-pool draw; use agent-level limits where a hard stop is needed.' } else { '' })
    Add-Finding -Id '15.2' -Title 'Exploration and test environments consuming credits' -Status $(if ($explore.Count -gt 0) { 'Info' } else { 'Pass' }) -Source $src -Value "$($explore.Count) developer, trial or sandbox environment(s) have consumed credits" -Evidence @($explore | Select-Object Environment, Type, Allocated, Consumed, DrawsFromTenantPool, PayAsYouGo)
    $script:Kpi['Environments drawing on the credit tenant pool'] = $pool.Count
}

# ---- shadow environments: who created environments recently
function Test-ShadowEnvironments {
    param($EnvMap)
    $src = 'api.powerplatform.com environmentmanagement (createdBy, state, adminMode)'
    $envs = @($EnvMap.Values | Where-Object { $_.InMgmtApi })
    if ($envs.Count -eq 0) { return }
    $recent = @($envs | Where-Object { $null -ne (Get-DaysSince $_.CreatedAt) -and (Get-DaysSince $_.CreatedAt) -le 90 -and $_.Type -notin @('Default') })
    $haveAdmins = ($script:AdminPrincipalIds.Count -gt 0)
    $byUser = @($recent | Where-Object { $_.CreatedByType -match 'User' -and $_.CreatedById })
    $nonAdmin = if ($haveAdmins) { @($byUser | Where-Object { -not $script:AdminPrincipalIds.ContainsKey($_.CreatedById) }) } else { @() }
    $nonDev = @($byUser | Where-Object { $_.Type -notin @('Developer') })
    $subject = @(if ($haveAdmins) { $nonAdmin } else { $nonDev })
    $st = if ($subject.Count -gt 0) { 'Warning' } else { 'Pass' }
    $basis = if ($haveAdmins) { 'created by a user who does not currently hold an active Global, Power Platform or Dynamics 365 Administrator assignment (an admin who is only PIM-eligible and has not activated the role is listed too)' } else { 'created by a user (admin roles not read; run without -SkipEntra to filter admins)' }
    Add-Finding -Id '2.4' -Title 'Environments created by non-admins in the last 90 days' -Status $st -Severity 'High' -Source $src `
        -Value "$($subject.Count) environment(s) $basis; $($recent.Count) environment(s) created in the last 90 days in total" `
        -Evidence @($subject | Select-Object Name, Type, CreatedAt, CreatedById, IsManaged | Select-Object -First $EvidenceRowLimit) `
        -Recommendation $(if ($st -ne 'Pass') { 'Restrict environment creation to admins and route new environments through your request process; investigate how these were created.' } else { '' })
    $teams = @($envs | Where-Object Type -eq 'Teams')
    $adm = @($envs | Where-Object { $_.AdminMode -match '^(Enabled|true)$' })
    Add-Finding -Id '3.9' -Title 'Teams environments and environments in admin mode' -Status $(if ($adm.Count -gt 0) { 'Warning' } else { 'Info' }) -Source $src -Value "Teams environments: $($teams.Count); admin mode enabled: $($adm.Count)" `
        -Evidence @(($teams + $adm) | Select-Object -Unique | Select-Object Name, Type, State, AdminMode) -Recommendation 'Review Dataverse for Teams environments for upgrade or retirement, and confirm why any environment is left in admin mode.'
}

# ------------------------------------------------------------------ Microsoft 365 Copilot and Cowork (Microsoft Graph)
# These checks read what Microsoft 365 admin center > Copilot shows: the Copilot cloud policies, Teams limited mode, enhanced personalization (memory), the
# Copilot Credits spending policies (the access control for Cowork), the agent catalog and the Copilot licenses. Most of the endpoints are Microsoft Graph
# beta and need Copilot-specific delegated permissions that the default sign-in client does not carry, so each answer is validated before it is believed,
# anything that cannot be read is Not verified, and one data source gives one Not verified finding. Each setting is a decision the customer makes, so a
# result is Info (with a "Recommended:" action when nothing is configured) and never counts toward the score. The only Warning is a spending policy that
# bills pay-as-you-go and has no monthly limit.
# One entry per Cloud Policy setting that GET beta/copilot/admin/policySettings/{id} can return; a new setting is one more entry.
$CopilotPolicySettings = @(
    @{
        Key = 'microsoft.copilot.allowwebsearch'; Id = '9.6'; Title = 'Microsoft 365 Copilot web search policy'
        Values = @{
            '0' = 'web search is enabled in Microsoft 365 Copilot and Copilot Chat'
            '1' = 'web search is disabled in Microsoft 365 Copilot and Copilot Chat'
            '2' = 'web search is disabled in Copilot Work mode (including Researcher and Cowork) and enabled in Web mode and Copilot Chat'
        }
        Unset = 'Not configured: no tenant-level value for the "Allow web search in Copilot" policy'
        UnsetDetail = 'Without a value, web search is available to users unless the policy "Allow the use of additional optional connected experiences in Office" is Disabled or a group-level policy turns it off. In US government clouds it stays off until this policy turns it on.'
        Detail = 'When web search is available, users can still turn it off for themselves. Microsoft Learn says web search data is handled under Bing consumer terms, separately from Microsoft 365 data handling terms.'
        Recommend = 'Recommended: decide on purpose whether Copilot may use public web content, and set the "Allow web search in Copilot" Cloud Policy in the Microsoft 365 Apps admin center (Enabled, Disabled, or Disabled in Copilot Work mode only).'
    }
    @{
        Key = 'microsoft.copilot.imagegeneration'; Id = '2.3'; Title = 'Microsoft 365 Copilot image generation (Designer)'
        Values = @{ '0' = 'the block is off, so users keep access to Designer image generation'; '1' = 'the block is on, so access to Designer image generation is blocked' }
        Unset = 'Not configured: users keep access to Designer image generation'
        Detail = 'Covers Designer image generation in Copilot Chat, Copilot Visual Creator and compliant web Copilot experiences. Turning the policy on blocks access; leaving it off or not configured keeps access.'
        Recommend = 'Recommended: decide whether users may generate images with Designer in Copilot. To block it, turn on the "Control access to Designer Image Generation" Cloud Policy in the Microsoft 365 Apps admin center.'
    }
    @{
        Key = 'microsoft.copilot.blockaccesstoopenfiles'; Id = '2.3'; Title = 'Microsoft 365 Copilot access to the open file (users without a Copilot license)'
        Values = @{ '0' = 'the block is off, so Copilot can use the file a user has open'; '1' = 'the block is on, so Copilot cannot use the file a user has open' }
        Unset = 'Not configured: Copilot can use the file a user has open'
        Detail = 'The "Block Copilot Access to Open Content" policy applies only to users without a Microsoft 365 Copilot license. In Outlook, blocking access also removes every entry point to Copilot Chat.'
        Recommend = 'Recommended: decide whether users without a Copilot license may ask Copilot about the file they have open, and set the "Block Copilot Access to Open Content" Cloud Policy in the Microsoft 365 Apps admin center to match.'
    }
    @{
        Key = 'microsoft.copilot.copilotchatpinning'; Id = '2.3'; Title = 'Microsoft 365 Copilot Chat pinned in Microsoft 365 apps'
        Values = @{ '0' = 'Copilot Chat is not pinned in Microsoft 365 apps'; '1' = 'Copilot Chat is pinned in Microsoft 365 apps' }
        Unset = 'Not configured: the service default applies'
        Detail = 'Microsoft Learn: as of January 20, 2026 this policy no longer governs the Microsoft Copilot app.'
    }
    @{
        Key = 'microsoft.copilot.allowinadmincenters'; Id = '2.3'; Title = 'Admin Copilot in the Microsoft 365 admin center'
        Values = @{ '0' = 'tenant admins cannot use Admin Copilot in the Microsoft 365 admin center'; '1' = 'tenant admins can use Admin Copilot in the Microsoft 365 admin center' }
        Unset = 'Not configured: the service default applies'
        Detail = 'Controls whether eligible admins can use Copilot in the admin centers (the Microsoft 365 Admin agent).'
    }
)

# A successful answer that does not have the documented shape is treated like a failed read, so a changed beta contract is never mistaken for "not configured".
function Get-ShapeFailure {
    param([string]$Message)
    return [pscustomobject]@{ Ok = $false; Status = 200; Error = $Message; Data = $null; Truncated = $false }
}

# Why a Microsoft 365 Copilot read failed and what to do about it. Permission names are the delegated Microsoft Graph permissions Microsoft Learn lists.
function Get-CopilotReadAdvice {
    param($Result, [string]$Permission, [string]$NotFound = 'This feature may not be available in this tenant or region yet.')
    $s = [int]$Result.Status
    $err = [string]$Result.Error
    if ($s -eq 200) {
        return [pscustomobject]@{ Detail = "The service answered, but not in the documented shape: $err"; Recommendation = 'Check api-log.csv, then verify this setting in the Microsoft 365 admin center. Preview Microsoft Graph contracts can change.' }
    }
    $rec = 'Check permissions or endpoint availability, then verify this setting in the Microsoft 365 admin center.'
    if ($s -eq 0) { $rec = 'No Microsoft Graph token or no response. Sign in with a method that can reach Microsoft Graph (not -AuthMethod Token), or skip these checks with -SkipM365Copilot.' }
    elseif ($s -eq 401 -or $s -eq 403) { $rec = "The sign-in needs the delegated Microsoft Graph permission $Permission with admin consent, and a role such as AI Administrator or Global Reader. The default sign-in client may not carry it, so supply your own public-client app registration with -ClientId, or skip these checks with -SkipM365Copilot." }
    elseif ($s -eq 404) { $rec = "The endpoint was not found. $NotFound Verify the setting in the Microsoft 365 admin center." }
    elseif ($s -eq 429 -or $s -ge 500) { $rec = 'The service was throttled or unavailable. Re-run later, or verify the setting in the Microsoft 365 admin center.' }
    return [pscustomobject]@{ Detail = "HTTP ${s}: $err"; Recommendation = $rec }
}

# Advice for one failed Cloud Policy read. A group-scoped setting (HTTP 422) and too many group policies (HTTP 502) are about that setting; anything else is about access to the endpoint.
function Get-CopilotPolicyReadAdvice {
    param($Result)
    if ([int]$Result.Status -eq 422) {
        return [pscustomobject]@{ Detail = 'This setting is configured in a group-level Cloud Policy, which the Microsoft Graph endpoint cannot read.'; Recommendation = 'Check the setting in the Microsoft 365 Apps admin center (Cloud Policy). A group-level policy applies only to the members of that group.' }
    }
    if ([string]$Result.Error -match 'tooManyGroupPolicies') {
        return [pscustomobject]@{ Detail = 'The tenant has more group-level Cloud Policies than this preview endpoint supports.'; Recommendation = 'Check the setting in the Microsoft 365 Apps admin center (Cloud Policy).' }
    }
    return (Get-CopilotReadAdvice $Result 'CopilotPolicySettings.Read')
}

# A spending policy quantity is either limited (with a value) or unlimited; the type name decides, and "unlimited" contains "limited", so test it first.
function Get-CopilotLimit {
    param($Quantity)
    if ($null -eq $Quantity) { return [pscustomobject]@{ Kind = 'Unknown'; Value = $null; Text = 'Not returned' } }
    $type = [string](Get-Prop $Quantity '@odata.type' '')
    $v = Get-Prop $Quantity 'value' $null
    if ($type -match 'unlimited') { return [pscustomobject]@{ Kind = 'Unlimited'; Value = $null; Text = 'Unlimited' } }
    if ($null -ne $v) {
        $n = 0.0
        if ([double]::TryParse([string]$v, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n)) {
            return [pscustomobject]@{ Kind = 'Limited'; Value = $n; Text = ($n.ToString('#,##0.##', [System.Globalization.CultureInfo]::InvariantCulture) + $(if ($n -eq 1) { ' credit' } else { ' credits' })) }
        }
    }
    return [pscustomobject]@{ Kind = 'Unknown'; Value = $null; Text = 'Not returned' }
}

function Test-M365CopilotSetting {
    $res = "https://$GraphHost"
    $src = "$GraphHost /copilot/admin and /copilot/settings (Microsoft Graph, mostly beta)"
    $items = New-Object System.Collections.ArrayList
    foreach ($d in $CopilotPolicySettings) {
        $r = Invoke-Api -Name "Graph: Copilot policy setting ($($d.Key))" -Uri "$res/beta/copilot/admin/policySettings/$($d.Key)" -Resource $res -NoServerRetry
        if ($r.Ok -and ($null -eq $r.Data -or $null -eq $r.Data.PSObject.Properties['value'])) { $r = Get-ShapeFailure "The answer for $($d.Key) has no value property." }
        [void]$items.Add([pscustomobject]@{ Kind = 'Policy'; Def = $d; Id = $d.Id; Title = $d.Title; Permission = 'CopilotPolicySettings.Read'; Result = $r; Payload = $r.Data })
    }
    $lm = Invoke-Api -Name 'Graph: Copilot limited mode for Teams meetings' -Uri "$res/v1.0/copilot/admin/settings/limitedMode" -Resource $res -NoServerRetry
    if ($lm.Ok -and ($null -eq $lm.Data -or $null -eq $lm.Data.PSObject.Properties['isEnabledForGroup'])) { $lm = Get-ShapeFailure 'The answer has no isEnabledForGroup property.' }
    [void]$items.Add([pscustomobject]@{ Kind = 'Limited'; Def = $null; Id = '2.3'; Title = 'Microsoft 365 Copilot limited mode in Teams meetings'; Permission = 'CopilotSettings-LimitedMode.Read'; Result = $lm; Payload = $lm.Data })
    # Microsoft Learn shows this answer wrapped in a value property in one place and unwrapped in another, so both shapes are accepted.
    $pz = Invoke-Api -Name 'Graph: Copilot enhanced personalization' -Uri "$res/beta/copilot/settings/people/enhancedpersonalization" -Resource $res -NoServerRetry
    $pzData = $null
    if ($pz.Ok) {
        $pzData = $pz.Data
        if ($null -ne $pzData -and $null -eq $pzData.PSObject.Properties['isEnabledInOrganization'] -and $null -ne $pzData.PSObject.Properties['value']) { $pzData = $pzData.value }
        if ($null -eq $pzData -or $null -eq $pzData.PSObject.Properties['isEnabledInOrganization']) { $pz = Get-ShapeFailure 'The answer has no isEnabledInOrganization property.'; $pzData = $null }
    }
    [void]$items.Add([pscustomobject]@{ Kind = 'Personalization'; Def = $null; Id = '2.3'; Title = 'Microsoft Copilot enhanced personalization (memory)'; Permission = 'PeopleSettings.Read.All'; Result = $pz; Payload = $pzData })

    $failed = @($items | Where-Object { -not $_.Result.Ok })
    # Optional settings can never be a gap, so an unreadable one is Medium and stays out of Fix these first; the Detail names the permission that is missing.
    if ($failed.Count -eq $items.Count) {
        $codes = (@($failed | Group-Object { [int]$_.Result.Status } | Sort-Object Count -Descending | ForEach-Object { "HTTP $($_.Name) in $($_.Count)" }) -join '; ')
        $adv = Get-CopilotReadAdvice $failed[0].Result 'CopilotPolicySettings.Read, CopilotSettings-LimitedMode.Read and PeopleSettings.Read.All'
        Add-Finding -Id '2.3' -Title 'Microsoft 365 Copilot admin settings' -Status Unavailable -Severity 'Medium' -Source $src `
            -Detail "None of the $($items.Count) Microsoft 365 Copilot admin setting reads succeeded ($codes). $($adv.Detail)" -Recommendation $adv.Recommendation
        return
    }
    $polAll = @($items | Where-Object { $_.Kind -eq 'Policy' })
    $polFailed = @($polAll | Where-Object { -not $_.Result.Ok })
    $collapsePolicy = $polFailed.Count -gt 1 -and $polFailed.Count -eq $polAll.Count -and @($polFailed | ForEach-Object { [int]$_.Result.Status } | Select-Object -Unique).Count -eq 1
    if ($collapsePolicy) {
        $adv = Get-CopilotPolicyReadAdvice $polFailed[0].Result
        $keys = (@($polFailed | ForEach-Object { $_.Def.Key }) -join ', ')
        Add-Finding -Id '2.3' -Title 'Microsoft 365 Copilot Cloud Policy settings' -Status Unavailable -Severity 'Medium' -Source $src -AlsoCovers @('9.6') `
            -Detail "None of the $($polFailed.Count) Cloud Policy settings could be read ($keys). $($adv.Detail)" -Recommendation $adv.Recommendation
    }
    foreach ($it in $items) {
        $r = $it.Result
        # When every Cloud Policy read fails the same way, the one finding above stands for all of them, so the five settings do not each repeat it.
        if ($collapsePolicy -and $it.Kind -eq 'Policy') { continue }
        if (-not $r.Ok) {
            $adv = if ($it.Kind -eq 'Policy') { Get-CopilotPolicyReadAdvice $r } else { Get-CopilotReadAdvice $r $it.Permission }
            Add-Finding -Id $it.Id -Title $it.Title -Status Unavailable -Severity 'Medium' -Source $src -Detail $adv.Detail -Recommendation $adv.Recommendation
            continue
        }
        if ($it.Kind -eq 'Policy') {
            $d = $it.Def
            $val = $it.Payload.value
            if ($null -ne $val -and [string]$val -ne '') {
                $key = [string]$val
                $text = if ($d.Values.ContainsKey($key)) { $d.Values[$key] } else { 'a value that Microsoft does not document' }
                Add-Finding -Id $d.Id -Title $d.Title -Status Info -Source $src -Value "Configured: $text (value $key)" -Detail $d.Detail
            }
            else {
                Add-Finding -Id $d.Id -Title $d.Title -Status Info -Source $src -Value $d.Unset -Detail ((@($d.UnsetDetail, $d.Detail) | Where-Object { $_ }) -join ' ') `
                    -Recommendation $(if ($d.ContainsKey('Recommend')) { $d.Recommend } else { '' })
            }
        }
        elseif ($it.Kind -eq 'Limited') {
            $gid = [string](Get-Prop $it.Payload 'groupId' '')
            if ([bool]$it.Payload.isEnabledForGroup) {
                Add-Finding -Id $it.Id -Title $it.Title -Status Info -Source $src -Value 'On for the members of one Microsoft Entra group: Copilot in Teams meetings does not answer prompts that infer emotions, behavior or judgments about people' `
                    -Detail 'Limited mode applies only to the members of that group (the group ID is in the evidence). Copilot in Teams meetings honors this setting.' `
                    -Evidence @([pscustomobject]@{ Setting = 'Limited mode'; EnabledForGroup = 'Yes'; GroupId = $gid })
            }
            else {
                Add-Finding -Id $it.Id -Title $it.Title -Status Info -Source $src -Value 'Off: Copilot in Teams meetings answers prompts that infer emotions, behavior or judgments about people' `
                    -Detail 'Limited mode is off by default. When it is on for a group, those people can still ask any question, but Copilot does not answer that kind of prompt.' `
                    -Recommendation 'Recommended: decide whether Copilot in Teams meetings may answer prompts that infer emotions, behavior or judgments about people. A Global Administrator can turn on limited mode for a Microsoft Entra group.'
            }
        }
        else {
            $grp = [string](Get-Prop $it.Payload 'disabledForGroup' '')
            $note = 'Copilot personalization and memory are in preview (Microsoft Learn). When the control is off at the admin level, details inferred from chat history are deleted after 30 days.'
            if (-not [bool]$it.Payload.isEnabledInOrganization) {
                Add-Finding -Id $it.Id -Title $it.Title -Status Info -Source $src -Value 'Off for the organization: Copilot memory and the other personalization features are not used' -Detail $note
            }
            elseif ($grp) {
                Add-Finding -Id $it.Id -Title $it.Title -Status Info -Source $src -Value 'On, but turned off for the members of one Microsoft Entra group' -Detail "$note The group ID is in the evidence." `
                    -Evidence @([pscustomobject]@{ Setting = 'Enhanced personalization'; EnabledInOrganization = 'Yes'; DisabledForGroupId = $grp })
            }
            else {
                Add-Finding -Id $it.Id -Title $it.Title -Status Info -Source $src -Value 'On for everyone (the default)' -Detail $note `
                    -Recommendation 'Recommended: decide on purpose whether Copilot may personalize responses and remember details about users. It is on by default; a tenant administrator can turn it off for the organization or for a group with the enhanced personalization control.'
            }
        }
    }
}

# A number from the Cost Management API with thousands separators. A missing value is n/a, never zero.
function Format-CopilotQuantity {
    param($Value)
    if ($null -eq $Value -or "$Value" -eq '') { return 'n/a' }
    $n = 0.0
    if ([double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { return $n.ToString('#,##0.##', [System.Globalization.CultureInfo]::InvariantCulture) }
    return [string]$Value
}

# billingMethods is a flags value such as "prepaidCredits,payAsYouGo". Microsoft Graph sends it as text, and the documented numeric values (1 prepaid, 2 pay-as-you-go) are accepted too so that pay-as-you-go is never missed.
function Get-CopilotBilling {
    param($Policy)
    $m = ([string](Get-Prop $Policy 'billingMethods' '')).Trim()
    $prepaid = [bool]($m -match 'prepaidCredits')
    $payg = [bool]($m -match 'payAsYouGo')
    if ($m -match '^\d+$') { $flags = [int]$m; $prepaid = ($flags -band 1) -ne 0; $payg = ($flags -band 2) -ne 0 }
    $parts = New-Object System.Collections.ArrayList
    if ($prepaid) { [void]$parts.Add('prepaid credits') }
    if ($payg) { [void]$parts.Add('pay-as-you-go') }
    $text = if ($parts.Count -gt 0) { $parts -join ' and ' } elseif ($m -and $m -ne 'notSpecified' -and $m -ne '0') { $m } else { 'not specified' }
    return [pscustomobject]@{ Text = $text; PayAsYouGo = $payg }
}

# The audience type comes from the @odata.type of the policy: all users, or selected groups.
function Get-CopilotAudience {
    param($Policy)
    $t = [string](Get-Prop $Policy '@odata.type' '')
    if ($t -match 'allUsers') { return 'All users' }
    if ($t -match 'selectedGroups') { return 'Selected groups' }
    return 'Not returned'
}

# The alert setting of one policy. Microsoft Learn says a policy with no alert configuration answers 404 itemNotFound, so that is "none configured"; any other failure is not read.
function Get-CopilotAlertState {
    param($Result)
    if ($Result.Ok) {
        $d = $Result.Data
        if ($null -eq $d -or $null -eq $d.PSObject.Properties['isEnabled']) {
            return [pscustomobject]@{ State = 'Unread'; Text = 'Not read (unexpected answer)'; Failure = (Get-ShapeFailure 'The alert settings answer has no isEnabled property.') }
        }
        $n = @($d.thresholds | Where-Object { $null -ne $_ }).Count
        if ([bool]$d.isEnabled -and $n -gt 0) { return [pscustomobject]@{ State = 'On'; Text = "On, $n threshold(s)"; Failure = $null } }
        if ([bool]$d.isEnabled) { return [pscustomobject]@{ State = 'Off'; Text = 'On, but no thresholds are set'; Failure = $null } }
        return [pscustomobject]@{ State = 'Off'; Text = 'Configured but turned off'; Failure = $null }
    }
    if ([int]$Result.Status -eq 404 -and [string]$Result.Error -match 'itemNotFound') {
        return [pscustomobject]@{ State = 'Off'; Text = 'None configured'; Failure = $null }
    }
    # Any other failure, including a different 404 (a renamed route or a feature that is not available), says nothing about whether an alert exists.
    return [pscustomobject]@{ State = 'Unread'; Text = "Not read (HTTP $($Result.Status))"; Failure = $Result }
}

# The services of one spending policy. A row without serviceId and state, or an empty list, is an unexpected answer and is never read as "Cowork is off".
function Get-CopilotServiceSetting {
    param($Result)
    if (-not $Result.Ok) { return [pscustomobject]@{ Rows = @(); Failure = $Result } }
    $rows = @($Result.Data | Where-Object { $null -ne $_ })
    if ($rows.Count -eq 0) { return [pscustomobject]@{ Rows = @(); Failure = (Get-ShapeFailure 'The policy returned no service settings, but a policy must keep at least one service enabled.') } }
    $bad = @($rows | Where-Object { $null -eq $_.PSObject.Properties['serviceId'] -or $null -eq $_.PSObject.Properties['state'] })
    if ($bad.Count -gt 0) { return [pscustomobject]@{ Rows = @(); Failure = (Get-ShapeFailure "$($bad.Count) of $($rows.Count) service setting(s) have no serviceId or state.") } }
    return [pscustomobject]@{ Rows = $rows; Failure = $null }
}

# Microsoft Copilot licenses by service plan, so a bundle that includes Microsoft 365 Copilot is counted as well as the stand-alone license.
function Test-CopilotLicense {
    $res = "https://$GraphHost"
    $src = "$GraphHost /v1.0/subscribedSkus (Microsoft Graph)"
    $title = 'Microsoft Copilot licenses (purchased and assigned)'
    $r = Invoke-Api -Name 'Graph: subscribed SKUs (Copilot licenses)' -Uri "$res/v1.0/subscribedSkus" -Resource $res -Paged -NoServerRetry
    $skus = @()
    if ($r.Ok) {
        $skus = @($r.Data | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['skuPartNumber'] })
        if ($skus.Count -eq 0) { $r = Get-ShapeFailure 'The service returned no subscribed SKUs.' }
    }
    if (-not $r.Ok) {
        $adv = Get-CopilotReadAdvice $r 'LicenseAssignment.Read.All or Directory.Read.All'
        Add-Finding -Id '18.9' -Title $title -Status Unavailable -Source $src -Detail $adv.Detail -Recommendation $adv.Recommendation
        return
    }
    $planNames = @('M365_COPILOT_APPS', 'M365_COPILOT_TEAMS', 'M365_COPILOT_BUSINESS_CHAT')
    $rows = New-Object System.Collections.ArrayList
    foreach ($s in $skus) {
        $plans = @(@(Get-Prop $s 'servicePlans' @()) | ForEach-Object { [string](Get-Prop $_ 'servicePlanName' '') })
        if (@($plans | Where-Object { $planNames -contains $_ }).Count -eq 0) { continue }
        $bought = [int](Get-Prop $s 'prepaidUnits.enabled' 0)
        $used = [int](Get-Prop $s 'consumedUnits' 0)
        [void]$rows.Add([pscustomobject]@{
                SKU = [string]$s.skuPartNumber; Status = [string](Get-Prop $s 'capabilityStatus' ''); Purchased = $bought; Assigned = $used
                Unassigned = [Math]::Max(0, $bought - $used); Suspended = [int](Get-Prop $s 'prepaidUnits.suspended' 0); Warning = [int](Get-Prop $s 'prepaidUnits.warning' 0)
            })
    }
    if ($rows.Count -eq 0) {
        Add-Finding -Id '18.9' -Title $title -Status Info -Source $src -Value "None of the $($skus.Count) license SKU(s) in the tenant include the Microsoft 365 Copilot service plans" `
            -Detail 'A SKU counts when it includes the service plan M365_COPILOT_APPS, M365_COPILOT_TEAMS or M365_COPILOT_BUSINESS_CHAT, so bundles that include Microsoft 365 Copilot are found as well as the stand-alone license.'
        return
    }
    $bought = [int](($rows | Measure-Object -Property Purchased -Sum).Sum)
    $used = [int](($rows | Measure-Object -Property Assigned -Sum).Sum)
    $free = [int](($rows | Measure-Object -Property Unassigned -Sum).Sum)
    $notOn = @($rows | Where-Object { $_.Status -and $_.Status -ne 'Enabled' })
    $detail = 'Counts are seats per SKU from Microsoft Graph, so a person who holds two of these SKUs is counted twice, and a bundle that includes Microsoft 365 Copilot (Microsoft 365 E7, for example) counts every seat in the bundle. Assigned is not the same as used.'
    if ($notOn.Count -gt 0) { $detail += " $($notOn.Count) SKU(s) are not in Enabled status (see the Status column)." }
    Add-Finding -Id '18.9' -Title $title -Status Info -Source $src -Value "$($rows.Count) SKU(s) include Microsoft 365 Copilot: $bought purchased, $used assigned, $free not assigned" -Detail $detail `
        -Recommendation 'Recommended: compare the assigned seats with the Microsoft Copilot usage report in the Microsoft 365 admin center and reclaim the seats nobody uses.' -Evidence @($rows)
}

# Spending policies (the access control for Cowork), their limits and alerts. The policy list carries the limits; services, groups and alerts are read for each enabled policy.
function Add-CopilotPolicyFinding {
    param($ListResult, [object[]]$Policies, [string]$Source)
    $res = "https://$GraphHost"
    $base = "$res/beta/copilot/costManagement/spendingPolicies"
    $perm = 'CopilotCostManagement-Policy.Read.All and CopilotCostManagement-Assignment.Read.All'
    $where = 'Microsoft 365 admin center > Copilot > Cost Management > Configuration'
    $polTitle = 'Copilot Credits spending policies (Microsoft 365)'
    $maxRead = 100
    $enabled = @($Policies | Where-Object { [string]$_.status -eq 'enabled' })
    $readSet = @($enabled | Select-Object -First $maxRead)
    $skipped = $enabled.Count - $readSet.Count
    if ($ListResult.Truncated) { Add-Limitation 'Microsoft 365 Copilot' 'The spending policy list has more pages than the script reads, so the policy counts are a floor.' }
    if ($skipped -gt 0) { Add-Limitation 'Microsoft 365 Copilot' "Only the first $maxRead of $($enabled.Count) enabled spending policies were read for services, groups and alerts, so the Copilot Cowork result and the alert counts are a floor." }

    # A policy that is not enabled is not enforced, so it is listed but not read further. One denied group read stops the rest of the group reads.
    $details = @{}
    $groupDenied = $null
    foreach ($p in $readSet) {
        $pid2 = [string]$p.id
        $pb = "$base/$pid2"
        $sr = Invoke-Api -Name 'Graph: Copilot spending policy services' -Uri "$pb/serviceSettings" -Resource $res -Paged -NoServerRetry
        $gr = $null
        if ((Get-CopilotAudience $p) -eq 'Selected groups') {
            if ($groupDenied) { $gr = $groupDenied }
            else {
                $gr = Invoke-Api -Name 'Graph: Copilot spending policy groups' -Uri "$pb/microsoft.graph.selectedGroupsSpendingPolicy/assignedGroups" -Resource $res -Paged -NoServerRetry
                if (-not $gr.Ok -and ([int]$gr.Status -eq 401 -or [int]$gr.Status -eq 403)) { $groupDenied = $gr }
            }
        }
        $ar = Invoke-Api -Name 'Graph: Copilot spending policy alerts' -Uri "$pb/emailThresholdSettings" -Resource $res -NoServerRetry
        $details[$pid2] = [pscustomobject]@{ Services = $sr; Groups = $gr; Alerts = $ar }
    }

    # ---- inventory
    $invRows = New-Object System.Collections.ArrayList
    foreach ($p in @($Policies | Sort-Object { [string]$_.displayName })) {
        $bill = Get-CopilotBilling $p
        $mon = Get-CopilotLimit (Get-Prop $p 'periodLimit' $null)
        $usr = Get-CopilotLimit (Get-Prop $p 'perUserLimit' $null)
        $d = $details[[string]$p.id]
        $svc = 'Not read (policy is not enabled)'
        $grp = ''
        if ($d) {
            $sv = Get-CopilotServiceSetting $d.Services
            if ($sv.Failure) { $svc = if ([int]$sv.Failure.Status -eq 200) { 'Not read (unexpected answer)' } else { "Not read (HTTP $($sv.Failure.Status))" } }
            else {
                $svc = (@($sv.Rows | Where-Object { [string]$_.state -eq 'enabled' } | ForEach-Object { [string]$_.serviceId }) -join ', ')
                if (-not $svc) { $svc = 'None enabled' }
            }
            if ($d.Groups) { $grp = if ($d.Groups.Ok) { [string](@($d.Groups.Data | Where-Object { $null -ne $_ }).Count) } else { "Not read (HTTP $($d.Groups.Status))" } }
        }
        elseif ([string]$p.status -eq 'enabled') { $svc = "Not read (more than $maxRead enabled policies)" }
        [void]$invRows.Add([pscustomobject]@{
                Policy = [string]$p.displayName; Status = [string]$p.status; Audience = (Get-CopilotAudience $p); Billing = $bill.Text; 'Monthly limit' = $mon.Text; 'Per-user limit' = $usr.Text
                'Services (enabled)' = $svc; 'Groups assigned' = $grp; Modified = (Format-IsoDate (Get-Prop $p 'lastModifiedDateTime' ''))
            })
    }
    $other = $Policies.Count - $enabled.Count
    $invValue = if ($Policies.Count -eq 0) { 'The service returned no spending policies' } else { "$(Format-AtLeast $Policies.Count ([bool]$ListResult.Truncated)) spending policy(ies): $($enabled.Count) enabled, $other not enforced (disabled, provisioning or failed)" }
    $invConf = if ($ListResult.Truncated) { 'Sample' } else { '' }
    Add-Finding -Id '15.2' -Title $polTitle -Status Info -Source $Source -Confidence $invConf -Value $invValue -Evidence @($invRows | Select-Object -First $EvidenceRowLimit) `
        -Detail 'A spending policy sets who can use a Copilot Credits service, how many credits they can use in a UTC calendar month and how the credits are billed. Only enabled policies are enforced, so services, groups and alerts are read for those only. The evidence lists every policy.'

    # ---- Cowork: a spending policy that selects Cowork is what grants access to it
    $coTitle = 'Copilot Cowork access'
    $cw = New-Object System.Collections.ArrayList
    $cwRows = New-Object System.Collections.ArrayList
    $groupSet = @{}
    $unreadSvc = 0
    $unreadGrp = 0
    $firstFail = $null
    foreach ($p in $readSet) {
        $d = $details[[string]$p.id]
        $sv = Get-CopilotServiceSetting $d.Services
        if ($sv.Failure) { $unreadSvc++; if (-not $firstFail) { $firstFail = $sv.Failure }; continue }
        $selected = @($sv.Rows | Where-Object { [string]$_.serviceId -eq 'cowork' -and [string]$_.state -eq 'enabled' })
        if ($selected.Count -eq 0) { continue }
        $aud = Get-CopilotAudience $p
        [void]$cw.Add($aud)
        $grpList = @()
        if ($aud -eq 'Selected groups' -and $d.Groups -and $d.Groups.Ok) { $grpList = @($d.Groups.Data | Where-Object { $null -ne $_ }) }
        if ($grpList.Count -gt 0) {
            foreach ($g in $grpList) {
                $gn = [string](Get-Prop $g 'displayName' '')
                if (-not $gn) { $gn = [string](Get-Prop $g 'id' '') }
                [void]$cwRows.Add([pscustomobject]@{ Policy = [string]$p.displayName; Audience = $aud; 'Security group' = $gn })
                $groupSet[$gn.ToLower()] = $true
            }
        }
        else {
            if ($aud -eq 'Selected groups') { $unreadGrp++ }
            [void]$cwRows.Add([pscustomobject]@{ Policy = [string]$p.displayName; Audience = $aud; 'Security group' = '' })
        }
    }
    $allUsersN = @($cw | Where-Object { $_ -eq 'All users' }).Count
    $groupsN = @($cw | Where-Object { $_ -eq 'Selected groups' }).Count
    $unknownN = $cw.Count - $allUsersN - $groupsN
    $bits = New-Object System.Collections.ArrayList
    if ($unreadSvc -gt 0) { [void]$bits.Add("the services of $unreadSvc enabled policy(ies) could not be read") }
    if ($unreadGrp -gt 0) { [void]$bits.Add("the groups of $unreadGrp policy(ies) were not returned") }
    if ($skipped -gt 0) { [void]$bits.Add("$skipped enabled policy(ies) were not read (limit of $maxRead)") }
    if ($unknownN -gt 0) { [void]$bits.Add("the audience of $unknownN policy(ies) was not returned") }
    if ($ListResult.Truncated) { [void]$bits.Add('the policy list was cut') }
    $partial = $bits.Count -gt 0
    $partialNote = if ($partial) { ' This may be incomplete: ' + ($bits -join '; ') + '.' } else { '' }
    $coConf = if ($partial) { 'Sample' } else { '' }
    $coAside = ' Cowork Browsing and Auto-apply new services are admin center settings that the API does not return.'
    if ($readSet.Count -gt 0 -and $unreadSvc -eq $readSet.Count) {
        $adv = Get-CopilotReadAdvice $firstFail $perm
        Add-Finding -Id '15.2' -Title $coTitle -Status Unavailable -Source $Source -Detail "The services of the $unreadSvc enabled spending policy(ies) could not be read, so it is not known which policy selects Cowork. $($adv.Detail)" -Recommendation $adv.Recommendation
    }
    elseif ($allUsersN -gt 0) {
        Add-Finding -Id '15.2' -Title $coTitle -Status Info -Source $Source -Confidence $coConf -Value 'Available to every user in the tenant: an enabled all-users spending policy selects Cowork' -Evidence @($cwRows | Select-Object -First $EvidenceRowLimit) `
            -Detail ('Microsoft Learn: a spending policy is an access control, not only a budget. A user in the scope of an enabled policy that selects Cowork can use it, however small the credit limit is. Group-scoped policies that select Cowork are listed in the evidence.' + $partialNote + $coAside) `
            -Recommendation "Recommended: confirm that every user should be able to use Cowork. To limit it to selected people, remove Cowork from the all-users spending policy and select it only in a group-scoped policy ($where). A low credit limit does not block access."
    }
    elseif ($groupsN -gt 0) {
        $coValue = if ($groupSet.Count -gt 0) { "Available to the members of $($groupSet.Count) security group(s) through $groupsN group-scoped spending policy(ies)" } else { "Selected in $groupsN group-scoped spending policy(ies); the groups were not returned" }
        Add-Finding -Id '15.2' -Title $coTitle -Status Info -Source $Source -Confidence $coConf -Value $coValue -Evidence @($cwRows | Select-Object -First $EvidenceRowLimit) `
            -Detail ('Microsoft Learn: users in the scope of an enabled spending policy that selects Cowork can use it, and users outside every such policy cannot. A group can contain everyone (a dynamic group, for example), so confirm the membership of each group in the evidence.' + $partialNote + $coAside)
    }
    elseif ($unknownN -gt 0) {
        Add-Finding -Id '15.2' -Title $coTitle -Status Info -Source $Source -Confidence 'Sample' -Value "$unknownN enabled spending policy(ies) select Cowork, but their audience was not returned" -Evidence @($cwRows | Select-Object -First $EvidenceRowLimit) `
            -Detail ('Microsoft Learn: users in the scope of an enabled spending policy that selects Cowork can use it. Who is in scope is not known here.' + $partialNote)
    }
    else {
        if ($readSet.Count -eq 0) {
            $coValue = 'The service returned no enabled spending policy, so none selects Cowork'
            $coDetail = 'Microsoft Learn: access to Copilot Cowork is granted only through an enabled spending policy that selects Cowork. If you expected policies, confirm that the sign-in can read them: an empty answer is not proof that none exist.'
        }
        else {
            $coValue = if ($partial) { 'No enabled spending policy that could be read selects Cowork' } else { 'No enabled spending policy selects Cowork' }
            $coDetail = 'Microsoft Learn: access to Copilot Cowork is granted only through an enabled spending policy that selects Cowork.'
            if (-not $partial) { $coDetail += ' So no user has access to Cowork through a policy.' }
        }
        Add-Finding -Id '15.2' -Title $coTitle -Status Info -Source $Source -Confidence $coConf -Value $coValue -Detail ($coDetail + $partialNote)
    }

    # ---- limits: a policy that can bill pay-as-you-go and has no monthly limit is the one uncapped case
    if ($enabled.Count -gt 0) {
        $nlRows = New-Object System.Collections.ArrayList
        $nlPayg = 0
        $nlOther = 0
        $nlUnknown = 0
        foreach ($p in @($enabled | Sort-Object { [string]$_.displayName })) {
            $mon = Get-CopilotLimit (Get-Prop $p 'periodLimit' $null)
            if ($mon.Kind -eq 'Unknown') { $nlUnknown++; continue }
            if ($mon.Kind -ne 'Unlimited') { continue }
            $bill = Get-CopilotBilling $p
            $usr = Get-CopilotLimit (Get-Prop $p 'perUserLimit' $null)
            if ($bill.PayAsYouGo) { $nlPayg++ } else { $nlOther++ }
            [void]$nlRows.Add([pscustomobject]@{ Policy = [string]$p.displayName; Audience = (Get-CopilotAudience $p); Billing = $bill.Text; 'Monthly limit' = $mon.Text; 'Per-user limit' = $usr.Text })
        }
        $nlStatus = if ($nlPayg -gt 0) { 'Warning' } else { 'Info' }
        $nlValue = if ($nlPayg -gt 0) { "$nlPayg enabled spending policy(ies) can bill pay-as-you-go with no monthly limit" + $(if ($nlOther -gt 0) { "; policies with no monthly limit and no pay-as-you-go billing: $nlOther" }) }
        elseif ($nlOther -gt 0) { "$nlOther enabled spending policy(ies) have no monthly limit; none bills pay-as-you-go" }
        else { 'Every enabled spending policy with a recognized limit has a monthly limit' }
        if ($nlUnknown -gt 0) { $nlValue += "; the limit of $nlUnknown policy(ies) was not recognized" }
        Add-Finding -Id '15.2' -Title 'Spending policies with no monthly limit' -Status $nlStatus -Source $Source -Value $nlValue -Evidence @($nlRows | Select-Object -First $EvidenceRowLimit) `
            -Detail 'The monthly limit caps what a policy can use in a UTC calendar month. Pay-as-you-go use is billed on demand with no prepaid pool, so a policy that bills pay-as-you-go and has no monthly limit sets no cap of its own other than the per-user limit, if one is set (see the evidence). Limits are a spending safeguard that is evaluated asynchronously, and alerts only notify.' `
            -Recommendation $(if ($nlPayg -gt 0) { "Set a monthly limit on each policy in the evidence ($where, edit the policy, Spending limits), and turn on a threshold alert so admins are told before the limit is reached." } else { '' })
    }

    # ---- alerts: notify-only thresholds on the enabled policies
    if ($readSet.Count -gt 0) {
        $alRows = New-Object System.Collections.ArrayList
        $alOn = 0
        $alOff = 0
        $alUnread = 0
        $alFail = $null
        foreach ($p in $readSet) {
            $d = $details[[string]$p.id]
            $a = Get-CopilotAlertState -Result $d.Alerts
            if ($a.State -eq 'On') { $alOn++; continue }
            if ($a.State -eq 'Unread') { $alUnread++; if (-not $alFail) { $alFail = $a.Failure } } else { $alOff++ }
            [void]$alRows.Add([pscustomobject]@{ Policy = [string]$p.displayName; Alerts = $a.Text })
        }
        if ($alUnread -eq $readSet.Count) {
            $adv = Get-CopilotReadAdvice $alFail $perm
            Add-Finding -Id '15.2' -Title 'Spending policy alerts' -Status Unavailable -Source $Source -Detail "The alert settings of the $alUnread enabled spending policy(ies) could not be read. $($adv.Detail)" -Recommendation $adv.Recommendation
        }
        else {
            $alNote = if ($alUnread -gt 0) { "; $alUnread could not be read" } else { '' }
            Add-Finding -Id '15.2' -Title 'Spending policy alerts' -Status Info -Source $Source -Confidence $(if ($alUnread -gt 0 -or $skipped -gt 0) { 'Sample' } else { '' }) `
                -Value "Threshold alerts are turned on for $alOn of $($readSet.Count) enabled spending policy(ies)$alNote" -Evidence @($alRows | Select-Object -First $EvidenceRowLimit) `
                -Detail 'Alerts are notify-only: Microsoft Learn says thresholds notify recipients but do not increase limits or authorize consumption. The evidence lists the policies without a working alert and the ones whose alert could not be read.' `
                -Recommendation $(if ($alOff -gt 0) { "Recommended: turn on a usage threshold alert with recipients on each enabled spending policy, so spending is noticed before the limit is reached ($where)." } else { '' })
        }
    }
}

function Test-CopilotSpendingPolicy {
    $res = "https://$GraphHost"
    $base = "$res/beta/copilot/costManagement"
    $src = "$GraphHost /beta/copilot/costManagement (Microsoft Graph beta)"
    $polTitle = 'Copilot Credits spending policies (Microsoft 365)'
    $balTitle = 'Copilot Credits balance (Microsoft 365)'
    $polPerm = 'CopilotCostManagement-Policy.Read.All and CopilotCostManagement-Assignment.Read.All'
    $balPerm = 'CopilotCostManagement.Read.All'
    $allPerm = 'CopilotCostManagement-Policy.Read.All, CopilotCostManagement-Assignment.Read.All and CopilotCostManagement.Read.All'
    $pr = Invoke-Api -Name 'Graph: Copilot spending policies' -Uri "$base/spendingPolicies" -Resource $res -Paged -NoServerRetry
    $policies = @()
    if ($pr.Ok) {
        $policies = @($pr.Data | Where-Object { $null -ne $_ })
        $bad = @($policies | Where-Object { $null -eq $_.PSObject.Properties['id'] -or $null -eq $_.PSObject.Properties['status'] })
        if ($bad.Count -gt 0) { $pr = Get-ShapeFailure "$($bad.Count) item(s) in the spending policy list have no id or status."; $policies = @() }
    }
    $br = Invoke-Api -Name 'Graph: Copilot tenant credit balance' -Uri "$base/getTenantCreditBalance" -Resource $res -NoServerRetry
    if ($br.Ok -and ($null -eq $br.Data -or $null -eq $br.Data.PSObject.Properties['billingMethodBalances'])) { $br = Get-ShapeFailure 'The answer has no billingMethodBalances property.' }
    if (-not $pr.Ok -and -not $br.Ok) {
        $both = Get-CopilotReadAdvice $pr $allPerm
        $balAdv = Get-CopilotReadAdvice $br $balPerm
        Add-Finding -Id '15.2' -Title $polTitle -Status Unavailable -Source $src -Recommendation $both.Recommendation `
            -Detail "Spending policies: $($both.Detail.TrimEnd('.')); credit balance: $($balAdv.Detail.TrimEnd('.')). Copilot Cowork access, the spending limits and the credit balance could not be checked either."
        return
    }
    if ($pr.Ok) { Add-CopilotPolicyFinding -ListResult $pr -Policies $policies -Source $src }
    else {
        $adv = Get-CopilotReadAdvice $pr $polPerm
        Add-Finding -Id '15.2' -Title $polTitle -Status Unavailable -Source $src -Detail "$($adv.Detail.TrimEnd('.')). Copilot Cowork access and the spending limits could not be checked either." -Recommendation $adv.Recommendation
    }
    if (-not $br.Ok) {
        $adv = Get-CopilotReadAdvice $br $balPerm
        Add-Finding -Id '15.2' -Title $balTitle -Status Unavailable -Source $src -Detail $adv.Detail -Recommendation $adv.Recommendation
        return
    }
    $balRows = New-Object System.Collections.ArrayList
    foreach ($b in @($br.Data.billingMethodBalances | Where-Object { $null -ne $_ })) {
        [void]$balRows.Add([pscustomobject]@{
                'Billing method' = [string]$b.billingMethod; Purchased = (Format-CopilotQuantity $b.purchasedQuantity); Consumed = (Format-CopilotQuantity $b.consumedQuantity)
                Remaining = (Format-CopilotQuantity $b.remainingQuantity); Unit = [string]$b.unit; 'As of' = (Format-IsoDate (Get-Prop $b 'dataStatus.lastModifiedDateTime' ''))
            })
    }
    # Microsoft Learn: purchasedQuantity is omitted when there is no purchased pool (pay-as-you-go) and remainingQuantity when there is no finite pool, so only the quantities that came back are shown.
    $balValue = if ($balRows.Count -gt 0) {
        (@($balRows | ForEach-Object {
                    $row = $_
                    $label = switch ([string]$row.'Billing method') { 'prepaidCredits' { 'Prepaid credits' } 'payAsYouGo' { 'Pay-as-you-go' } '' { 'Billing method not returned' } default { [string]$row.'Billing method' } }
                    $unit = if ([string]$row.Unit -and [string]$row.Unit -ne 'copilotCredit') { " $($row.Unit)" } else { '' }
                    $q = New-Object System.Collections.ArrayList
                    if ($row.Remaining -ne 'n/a') { [void]$q.Add("$($row.Remaining)$unit remaining") }
                    if ($row.Consumed -ne 'n/a') { [void]$q.Add("$($row.Consumed)$unit consumed") }
                    if ($row.Purchased -ne 'n/a') { [void]$q.Add("$($row.Purchased)$unit purchased") }
                    "${label}: $(if ($q.Count -gt 0) { $q -join ', ' } else { 'no quantities returned' })"
                }) -join '; ')
    }
    else { 'The service returned no balance rows' }
    Add-Finding -Id '15.2' -Title $balTitle -Status Info -Source $src -Value $balValue -Evidence @($balRows) `
        -Detail 'A snapshot from the Microsoft 365 Copilot Cost Management API, one row per billing method. It returns credits only, with no prices or invoices, and the as-of time in the evidence shows how fresh it is.'
}

# The agent catalog behind the Agents page of the Microsoft 365 admin center. Only packages that contain an agent are returned by default.
function Test-M365AgentCatalog {
    $res = "https://$GraphHost"
    $src = "$GraphHost /v1.0/copilot/admin/catalog/packages (Microsoft Graph)"
    $title = 'Microsoft 365 agent catalog'
    $pendTitle = 'Microsoft 365 agent packages with pending requests'
    $perm = 'CopilotPackages.Read.All'
    $licenseHint = 'The Package Management API needs a Microsoft Agent 365 license.'
    $pageCap = 50
    $where = 'Microsoft 365 admin center > Agents (the Agent Registry)'
    $r = Invoke-Api -Name 'Graph: Microsoft 365 agent catalog' -Uri "$res/v1.0/copilot/admin/catalog/packages" -Resource $res -Paged -MaxPages $pageCap -NoServerRetry
    $pk = @()
    if ($r.Ok) {
        $pk = @($r.Data | Where-Object { $null -ne $_ })
        $bad = @($pk | Where-Object { $null -eq $_.PSObject.Properties['id'] -or $null -eq $_.PSObject.Properties['displayName'] })
        if ($bad.Count -gt 0) { $r = Get-ShapeFailure "$($bad.Count) item(s) in the agent catalog have no id or displayName."; $pk = @() }
    }
    if (-not $r.Ok) {
        $adv = Get-CopilotReadAdvice $r $perm $licenseHint
        Add-Finding -Id '1.7' -Title $title -Status Unavailable -Source $src -Detail "$($adv.Detail.TrimEnd('.')). The pending agent requests were not read either." -Recommendation $adv.Recommendation
        return
    }
    $scopeOf = { param($v) $t = [string]$v; if ($t -match 'all$') { 'All' } elseif ($t -match 'some$') { 'Some' } elseif ($t -match 'none$') { 'None' } elseif ($t) { $t } else { 'Not returned' } }
    $byType = @($pk | Group-Object { [string]$_.type } | Sort-Object Name)
    $mix = (@($byType | ForEach-Object { "$($_.Count) $(if ($_.Name) { $_.Name } else { 'of unknown type' })" }) -join ', ')
    $blocked = @($pk | Where-Object { $_.isBlocked -eq $true }).Count
    # Only packages that a customer or partner built are listed by name; Microsoft-built agents are counted, so their names are not treated as tenant names.
    $own = @($pk | Where-Object { @('external', 'shared', 'custom') -contains [string]$_.type })
    $ownRows = @($own | ForEach-Object {
            $avail = & $scopeOf $_.availableTo
            $deploy = & $scopeOf $_.deployedTo
            $rank = if ($deploy -eq 'All') { 0 } elseif ($avail -eq 'All') { 1 } elseif ($deploy -eq 'Some' -or $avail -eq 'Some') { 2 } else { 3 }
            [pscustomobject]@{
                Rank = $rank; Agent = [string]$_.displayName; Publisher = [string](Get-Prop $_ 'publisher' ''); Type = [string]$_.type; Platform = [string](Get-Prop $_ 'platform' '')
                Blocked = [string][bool](Get-Prop $_ 'isBlocked' $false); 'Available to' = $avail; 'Deployed to' = $deploy; 'Last modified' = (Format-IsoDate (Get-Prop $_ 'lastModifiedDateTime' ''))
            }
        })
    $wide = @($ownRows | Where-Object { $_.'Available to' -eq 'All' }).Count
    $deployedAll = @($ownRows | Where-Object { $_.'Deployed to' -eq 'All' }).Count
    $evidence = @($ownRows | Sort-Object Rank, Agent | Select-Object -Property Agent, Publisher, Type, Platform, Blocked, 'Available to', 'Deployed to', 'Last modified' | Select-Object -First $EvidenceRowLimit)
    $atLeast = [bool]$r.Truncated
    if ($atLeast) { Add-Limitation 'Microsoft 365 Copilot' "The agent catalog has more than $pageCap pages of packages, so its counts are a floor." }
    $value = if ($pk.Count -eq 0) { 'The catalog returned no agent packages' } else { "$(Format-AtLeast $pk.Count $atLeast) agent package(s) ($mix); $blocked blocked. External, shared and custom packages available to all users: $wide, deployed to all users: $deployedAll (of $($own.Count))" }
    Add-Finding -Id '1.7' -Title $title -Status Info -Source $src -Confidence $(if ($atLeast) { 'Sample' } else { '' }) -Value $value -Evidence $evidence `
        -Detail "Only packages that contain an agent are counted, not tools such as plugins, MCP servers and skills. $licenseHint The evidence lists external, shared and custom packages with the widest reach first; the same list is in $where." `
        -Recommendation $(if ($wide + $deployedAll -gt 0) { "Recommended: review the external, shared and custom agents that are available or deployed to all users, and confirm that each has an owner and a reason to be tenant-wide ($where)." } else { '' })

    $q = Invoke-Api -Name 'Graph: Microsoft 365 agent catalog (pending requests)' -Uri "$res/v1.0/copilot/admin/catalog/packages?`$filter=requestStatus eq 'pending'" -Resource $res -Paged -MaxPages 10 -NoServerRetry
    if (-not $q.Ok) {
        $adv = Get-CopilotReadAdvice $q $perm $licenseHint
        Add-Finding -Id '1.7' -Title $pendTitle -Status Unavailable -Source $src -Detail $adv.Detail -Recommendation $adv.Recommendation
        return
    }
    $pend = @($q.Data | Where-Object { $null -ne $_ })
    $pendRows = @($pend | Sort-Object { [string]$_.displayName } | ForEach-Object {
            [pscustomobject]@{ Agent = [string]$_.displayName; Publisher = [string](Get-Prop $_ 'publisher' ''); Type = [string]$_.type; 'Request type' = [string](Get-Prop $_ 'requestType' ''); 'Last modified' = (Format-IsoDate (Get-Prop $_ 'lastModifiedDateTime' '')) }
        })
    $latest = ''
    $stamps = @($pend | ForEach-Object { Get-Prop $_ 'lastModifiedDateTime' '' } | Where-Object { $_ } | ForEach-Object { Format-IsoDate $_ } | Sort-Object)
    if ($stamps.Count -gt 0) { $latest = $stamps[$stamps.Count - 1] }
    $byReq = (@($pend | Group-Object { [string](Get-Prop $_ 'requestType' '') } | Sort-Object Name | ForEach-Object { "$($_.Count) $(if ($_.Name) { $_.Name } else { 'of unknown kind' })" }) -join ', ')
    $pendValue = if ($pend.Count -eq 0) { 'The catalog returned no packages with a pending request' } else { "Agent packages with a pending request: $(Format-AtLeast $pend.Count ([bool]$q.Truncated)) ($byReq); most recent package update $latest" }
    if ($q.Truncated) { Add-Limitation 'Microsoft 365 Copilot' 'The list of agent packages with a pending request has more pages than the script reads, so its count is a floor.' }
    Add-Finding -Id '1.7' -Title $pendTitle -Status Info -Source $src -Confidence $(if ($q.Truncated) { 'Sample' } else { '' }) -Value $pendValue -Evidence @($pendRows | Select-Object -First $EvidenceRowLimit) `
        -Detail 'A pending request is one a user submitted that an administrator has not approved or rejected yet. The dates are when each package was last modified, which is not necessarily when the request was submitted.' `
        -Recommendation $(if ($pend.Count -gt 0) { "Recommended: review the pending agent requests so that people are not left waiting and nothing is approved unseen ($where)." } else { '' })
}

# ------------------------------------------------------------------ opt-in: PowerShell admin modules (-UseAdminModules)
# Self-service purchase and the Copilot policies in Teams have no Microsoft Graph endpoint, only a PowerShell module. A module signs in on its own (a browser prompt), so these
# checks run only with -UseAdminModules. The script imports a module that is already installed; it never installs one, changes a setting or signs a session out.
function Add-AdminModuleUnavailable {
    param([string]$Id, [string]$Title, [string]$Source, [string]$Detail, [string]$Recommendation, [string[]]$AlsoCovers = @(), [string]$Severity = '')
    Add-Finding -Id $Id -Title $Title -Status Unavailable -Source $Source -Detail $Detail -Recommendation $Recommendation -AlsoCovers $AlsoCovers -Severity $Severity
}

function Test-SelfServicePurchase {
    $title = 'Self-service purchase policy (MSCommerce)'
    $src = 'MSCommerce PowerShell module (Get-MSCommerceProductPolicies)'
    $also = @('2.7')
    $portal = 'Settings > Org settings > Services > Self-service trials and purchases in the Microsoft 365 admin center'
    if ($env:OS -ne 'Windows_NT') {
        Add-AdminModuleUnavailable -Id '15.7' -Title $title -Source $src -AlsoCovers $also -Detail 'The MSCommerce module runs on Windows only (Microsoft Learn).' -Recommendation "Check $portal."
        return
    }
    if (-not (Get-Module -ListAvailable -Name MSCommerce)) {
        Add-AdminModuleUnavailable -Id '15.7' -Title $title -Source $src -AlsoCovers $also -Detail 'The MSCommerce PowerShell module is not installed on this computer.' `
            -Recommendation "Install it once with Install-Module -Name MSCommerce -Scope CurrentUser and run the review again with -UseAdminModules, or check $portal."
        return
    }
    $rows = @()
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        Import-Module -Name MSCommerce -ErrorAction Stop
        Write-Information '  Signing in to the MSCommerce module (a sign-in window may open). The script does not sign it out afterward.' -InformationAction Continue
        Connect-MSCommerce -ErrorAction Stop | Out-Null
        $rows = @(Get-MSCommerceProductPolicies -PolicyId AllowSelfServicePurchase -ErrorAction Stop)
        Add-ApiLog 'Admin module: Get-MSCommerceProductPolicies' 'PS' 'Get-MSCommerceProductPolicies' 200 $true $sw.ElapsedMilliseconds $rows.Count ''
    }
    catch {
        Add-ApiLog 'Admin module: Get-MSCommerceProductPolicies' 'PS' 'Get-MSCommerceProductPolicies' 0 $false $sw.ElapsedMilliseconds 0 $_.Exception.Message
        Add-AdminModuleUnavailable -Id '15.7' -Title $title -Source $src -AlsoCovers $also -Detail "The MSCommerce module could not be used: $($_.Exception.Message)" `
            -Recommendation "Sign in to the module with an account that has the Global Reader, Billing Administrator or Global Administrator role, or check $portal."
        return
    }
    # The module has its own sign-in and no tenant parameter, so the tenant it answered for cannot be checked here.
    Add-Limitation 'Admin modules' 'The MSCommerce module has its own sign-in and no tenant parameter, so the self-service purchase result is for the tenant of the account that signed in to it. Confirm that is the tenant under review.'
    $valid = @($rows | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['PolicyValue'] -and $null -ne $_.PSObject.Properties['ProductName'] })
    if ($valid.Count -eq 0) {
        Add-AdminModuleUnavailable -Id '15.7' -Title $title -Source $src -AlsoCovers $also -Detail 'The module returned no product policy rows in the documented shape (ProductName and PolicyValue).' -Recommendation "Check $portal."
        return
    }
    # Copilot and Power Platform products by their MSCommerce product ids (Microsoft Learn) or by name, because the ids are updated from time to time.
    $ids = @('CFQ7TTC0MM8R', 'CFQ7TTC0LH2H', 'CFQ7TTC0LH3L', 'CFQ7TTC0LSGZ')
    $rel = @($valid | Where-Object { $ids -contains [string]$_.ProductId -or [string]$_.ProductName -match 'Copilot|Power Apps|Power Automate' })
    if ($rel.Count -eq 0) {
        Add-Finding -Id '15.7' -Title $title -Status Info -Source $src -AlsoCovers $also -Value "The module returned $($valid.Count) product(s), none of them a Copilot or Power Platform product" `
            -Detail 'The check looks at Microsoft Copilot, Power Apps per user, Power Automate per user and Power Automate RPA.'
        return
    }
    $open = @($rel | Where-Object { [string]$_.PolicyValue -eq 'Enabled' })
    $blocked = @($rel | Where-Object { @('Disabled', 'OnlyTrialsWithoutPaymentMethod') -contains [string]$_.PolicyValue })
    $unknown = $rel.Count - $open.Count - $blocked.Count
    $st = if ($open.Count -eq 0 -and $unknown -eq 0) { 'Pass' } else { 'Info' }
    $evidence = @($rel | Sort-Object { [string]$_.ProductName } | ForEach-Object { [pscustomobject]@{ Product = [string]$_.ProductName; 'Product ID' = [string]$_.ProductId; 'Policy value' = [string]$_.PolicyValue } })
    Add-Finding -Id '15.7' -Title $title -Status $st -Source $src -AlsoCovers $also -Evidence @($evidence | Select-Object -First $EvidenceRowLimit) `
        -Value "$($open.Count) of $($rel.Count) Copilot and Power Platform product(s) allow self-service purchase; $($blocked.Count) do not$(if ($unknown -gt 0) { "; $unknown have a value that is not recognized" })" `
        -Detail 'Self-service purchase is set per product and there is no single tenant-wide switch; new products default to allowing it (Microsoft Learn). Disabled stops purchases and trials, OnlyTrialsWithoutPaymentMethod stops purchases but allows trials that need no payment method, and Enabled allows both.' `
        -Recommendation $(if ($st -ne 'Pass') { "Recommended: decide per product whether people may buy or try it without IT. To stop it, set AllowSelfServicePurchase to Disabled (or OnlyTrialsWithoutPaymentMethod) for the products in the evidence with Update-MSCommerceProductPolicy, or in $portal." } else { '' })
}

function Test-TeamsCopilotPolicy {
    $title = 'Microsoft 365 Copilot in Teams meetings and calls (policies)'
    $src = 'MicrosoftTeams PowerShell module (Get-CsTeamsMeetingPolicy, Get-CsTeamsCallingPolicy)'
    $portal = 'the Teams admin center (Meetings > Meeting policies, and the calling policies)'
    # An optional setting is never a gap, so a Not verified result is Medium here and stays out of Fix these first, like the Graph settings under 2.3.
    if (-not (Get-Module -ListAvailable -Name MicrosoftTeams)) {
        Add-AdminModuleUnavailable -Id '2.3' -Title $title -Source $src -Severity 'Medium' -Detail 'The MicrosoftTeams PowerShell module is not installed on this computer.' `
            -Recommendation "Install it once with Install-Module -Name MicrosoftTeams -Scope CurrentUser and run the review again with -UseAdminModules, or check $portal."
        return
    }
    $tenant = ([string]$script:Auth.TenantGuid).Trim()
    if (-not $tenant) {
        Add-AdminModuleUnavailable -Id '2.3' -Title $title -Source $src -Severity 'Medium' -Detail 'The tenant of this review is not known, so a Microsoft Teams session could not be matched to it and its answer was not used.' `
            -Recommendation "Sign in with a method that reports the tenant (the default device code sign-in does), or check $portal."
        return
    }
    $meeting = @()
    $calling = @()
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        Import-Module -Name MicrosoftTeams -ErrorAction Stop
        # Use a session that is already connected to this tenant; otherwise sign in to it.
        $current = $null
        try { $current = Get-CsTenant -ErrorAction Stop } catch { Write-Verbose "No Microsoft Teams session yet: $($_.Exception.Message)" }
        if ($null -eq $current -or ([string]$current.TenantId) -ne $tenant) {
            Write-Information '  Signing in to the Microsoft Teams module (a sign-in window may open). The script does not sign it out afterward.' -InformationAction Continue
            Connect-MicrosoftTeams -TenantId $tenant -ErrorAction Stop | Out-Null
            $current = Get-CsTenant -ErrorAction Stop
        }
        if (([string]$current.TenantId) -ne $tenant) {
            Add-ApiLog 'Admin module: Get-CsTenant' 'PS' 'Get-CsTenant' 0 $false $sw.ElapsedMilliseconds 0 'The Microsoft Teams session is for a different tenant than this review.'
            Add-AdminModuleUnavailable -Id '2.3' -Title $title -Source $src -Severity 'Medium' -Detail 'The Microsoft Teams module is signed in to a different tenant than this review, so its answer was not used.' `
                -Recommendation "Run Connect-MicrosoftTeams -TenantId with the tenant under review and run the review again with -UseAdminModules, or check $portal."
            return
        }
        $meeting = @(Get-CsTeamsMeetingPolicy -ErrorAction Stop)
        $calling = @(Get-CsTeamsCallingPolicy -ErrorAction Stop)
        Add-ApiLog 'Admin module: Get-CsTeamsMeetingPolicy and Get-CsTeamsCallingPolicy' 'PS' 'Get-CsTeamsMeetingPolicy' 200 $true $sw.ElapsedMilliseconds ($meeting.Count + $calling.Count) ''
    }
    catch {
        Add-ApiLog 'Admin module: Get-CsTeamsMeetingPolicy and Get-CsTeamsCallingPolicy' 'PS' 'Get-CsTeamsMeetingPolicy' 0 $false $sw.ElapsedMilliseconds 0 $_.Exception.Message
        Add-AdminModuleUnavailable -Id '2.3' -Title $title -Source $src -Severity 'Medium' -Detail "The MicrosoftTeams module could not be used: $($_.Exception.Message)" `
            -Recommendation "Sign in to the module with an account that can read Teams policies (for example a Teams Administrator), or check $portal."
        return
    }
    $all = @(@($meeting | ForEach-Object { [pscustomobject]@{ Type = 'Meeting'; P = $_ } }) + @($calling | ForEach-Object { [pscustomobject]@{ Type = 'Calling'; P = $_ } }))
    $withValue = @($all | Where-Object { $null -ne $_.P -and $null -ne $_.P.PSObject.Properties['Identity'] -and $null -ne $_.P.PSObject.Properties['Copilot'] })
    if ($withValue.Count -eq 0) {
        Add-AdminModuleUnavailable -Id '2.3' -Title $title -Source $src -Severity 'Medium' -Detail 'The policies did not carry a Copilot value. The installed MicrosoftTeams module may be too old to return it.' `
            -Recommendation "Update the MicrosoftTeams module (Update-Module -Name MicrosoftTeams) and run the review again with -UseAdminModules, or check $portal."
        return
    }
    $rows = @($withValue | Sort-Object Type, { [string]$_.P.Identity } | ForEach-Object { [pscustomobject]@{ Policy = [string]$_.P.Identity; Type = $_.Type; Copilot = $(if ([string]$_.P.Copilot) { [string]$_.P.Copilot } else { 'Not returned' }) } })
    $parts = New-Object System.Collections.ArrayList
    $gaps = New-Object System.Collections.ArrayList
    foreach ($t in 'Meeting', 'Calling') {
        # A module version can return the Copilot value for one kind of policy and not the other (it reached calling policies later), so each kind is accounted for.
        $returned = @($all | Where-Object { $_.Type -eq $t -and $null -ne $_.P })
        $set = @($rows | Where-Object { $_.Type -eq $t })
        if ($returned.Count -eq 0) { [void]$parts.Add("$t policies: none returned"); [void]$gaps.Add("no $($t.ToLower()) policies were returned"); continue }
        if ($set.Count -eq 0) { [void]$parts.Add("$t policies: this module version did not return the Copilot value"); [void]$gaps.Add("the $($t.ToLower()) policies carried no Copilot value"); continue }
        $glob = @($set | Where-Object { $_.Policy -eq 'Global' } | Select-Object -First 1)
        $rest = @($set | Where-Object { $_.Policy -ne 'Global' })
        $mix = (@($rest | Group-Object Copilot | Sort-Object Name | ForEach-Object { "$($_.Count) $($_.Name)" }) -join ', ')
        $first = if ($glob.Count -gt 0) { "the Global policy is $($glob[0].Copilot)" } else { 'no Global policy was returned' }
        $part = "$t policies: $first" + $(if ($rest.Count -gt 0) { "; $($rest.Count) other policy(ies): $mix" } else { '; no other policies' })
        $noValue = $returned.Count - $set.Count
        if ($noValue -gt 0) { $part += "; $noValue of $($returned.Count) carried no Copilot value"; [void]$gaps.Add("$noValue of $($returned.Count) $($t.ToLower()) policies carried no Copilot value") }
        [void]$parts.Add($part)
    }
    if ($gaps.Count -gt 0) { Add-Limitation 'Admin modules' "The Copilot policies in Teams are only partly read: $($gaps -join '; '). Update the MicrosoftTeams module (Update-Module -Name MicrosoftTeams) or check the Teams admin center for the rest." }
    Add-Finding -Id '2.3' -Title $title -Status Info -Source $src -Confidence $(if ($gaps.Count -gt 0) { 'Sample' } else { '' }) -Value ($parts -join '. ') -Evidence @($rows | Select-Object -First $EvidenceRowLimit) `
        -Detail 'Teams meeting policies control Copilot in meetings and events, and calling policies control it in one-to-one and group calls. In a meeting policy, EnabledWithTranscript (the default) keeps Copilot on during and after the meeting with a saved transcript, Enabled and EnabledWithTranscriptDefaultOn let organizers choose, and Disabled makes Copilot off by default while organizers can still turn it on for a meeting (Microsoft Learn). Policies apply to the users and groups they are assigned to.'
}

# ------------------------------------------------------------------ report
# ------------------------------------------------------------------ accepted risks (exceptions file)
# A customer can accept a risk on purpose (framework item 1.5). Each accepted risk needs a reason, and should have an owner and an
# expiry date. A finding that is a Fail or Warning and matches an unexpired row becomes Accepted: it leaves the score, Fix these first
# and the roadmap, and stays visible in its own report section. Rows match on Id and Title because the finding Key is not stable between runs.
function ConvertTo-ExceptionDate {
    param($Value, [string]$Column, $Problems)
    if ($null -eq $Value) { return $null }
    if ($Value -is [datetime]) { return $Value.Date }
    $t = ([string]$Value).Trim()
    if (-not $t) { return $null }
    $fmt = $null
    if ($t -match '^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T ].*)?$') { $t = "$($Matches[1])-$($Matches[2])-$($Matches[3])"; $fmt = 'yyyy-M-d' }
    elseif ($t -match '^\d{1,2}/\d{1,2}/\d{4}$') { $fmt = 'M/d/yyyy' }
    $d = [datetime]::MinValue
    if ($fmt -and [datetime]::TryParseExact($t, $fmt, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $d.Date }
    [void]$Problems.Add("$Column '$t' is not a date; use yyyy-MM-dd")
    return $null
}

function Format-ExceptionDate {
    param($Date)
    if ($null -eq $Date) { return '' }
    return $Date.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture)
}

function Test-ExceptionTitle {
    param([string]$Title, [string]$Pattern)
    if (-not $Pattern) { return $true }
    if ($Pattern -match '[*?]') { return ($Title -like $Pattern) }
    return ($Title -eq $Pattern)
}

# Reads the exceptions file (CSV, or JSON when the extension is .json) and validates each row. Nothing is applied here.
function Read-ExceptionFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "The exceptions file was not found: $Path" }
    $raw = New-Object System.Collections.ArrayList
    try {
        if ([System.IO.Path]::GetExtension($Path).ToLowerInvariant() -eq '.json') {
            $parsed = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($x in $parsed) { if ($null -ne $x) { [void]$raw.Add($x) } }
        }
        else { foreach ($x in @(Import-Csv -LiteralPath $Path -Encoding UTF8)) { [void]$raw.Add($x) } }
    }
    catch { throw "The exceptions file could not be read ($Path): $($_.Exception.Message)" }
    $rows = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($r in $raw) {
        if (-not (@($r.PSObject.Properties | Where-Object { ([string]$_.Value).Trim() -ne '' }).Count)) { continue }
        $n++
        $problems = New-Object System.Collections.ArrayList
        $id = ([string](Get-Prop $r 'Id' '')).Trim()
        $reason = ([string](Get-Prop $r 'Reason' '')).Trim()
        if ($id -notmatch '^\d+\.\d+$') { [void]$problems.Add("Id '$id' is not a check ID such as 9.1") }
        if (-not $reason) { [void]$problems.Add('Reason is required') }
        [void]$rows.Add([pscustomobject]@{
                Row = $n; Id = $id; Title = ([string](Get-Prop $r 'Title' '')).Trim(); Reason = $reason
                Owner = ([string](Get-Prop $r 'Owner' '')).Trim(); ApprovedBy = ([string](Get-Prop $r 'ApprovedBy' '')).Trim()
                Approved = (ConvertTo-ExceptionDate (Get-Prop $r 'Approved' $null) 'Approved' $problems)
                Reviewed = (ConvertTo-ExceptionDate (Get-Prop $r 'Reviewed' $null) 'Reviewed' $problems)
                Expires = (ConvertTo-ExceptionDate (Get-Prop $r 'Expires' $null) 'Expires' $problems)
                Problems = @($problems); State = ''; Notes = @(); Applied = 0; ReviewDue = $false; DaysToExpiry = $null
                Findings = ''; Was = ''; Severity = ''
            })
    }
    return $rows.ToArray()
}

# Matches each row to this run's findings and marks the open ones (Fail or Warning) as Accepted. Expired and invalid rows are never applied.
function Resolve-AcceptedRisk {
    param($Rows)
    $today = (Get-Date).Date
    foreach ($ex in @($Rows)) {
        if (@($ex.Problems).Count -gt 0) { $ex.State = 'Invalid'; $ex.Notes = @($ex.Problems); continue }
        $notes = New-Object System.Collections.ArrayList
        $found = @($script:Findings | Where-Object { $_.Id -eq $ex.Id -and (Test-ExceptionTitle $_.Title $ex.Title) })
        $open = @($found | Where-Object { $_.Status -in @('Fail', 'Warning') })
        $expired = ($null -ne $ex.Expires -and $ex.Expires -lt $today)
        if ($null -ne $ex.Expires) { $ex.DaysToExpiry = [int]($ex.Expires - $today).TotalDays }
        $ref = if ($null -ne $ex.Reviewed) { $ex.Reviewed } else { $ex.Approved }
        if ($null -eq $ref) { [void]$notes.Add('No approval or review date') }
        elseif (($today - $ref).TotalDays -gt $ExceptionReviewDays) { $ex.ReviewDue = $true; [void]$notes.Add("Review due: last approved or reviewed on $(Format-ExceptionDate $ref)") }
        if (-not $ex.Owner) { [void]$notes.Add('No owner') }
        if ($null -eq $ex.Expires) { [void]$notes.Add('No expiry date (permanent)') }
        $ex.Findings = (@($found | ForEach-Object { "$($_.Id) $($_.Title)" }) -join ' | ')
        $ex.Was = (@($open | ForEach-Object { $_.Status } | Select-Object -Unique) -join ', ')
        $ex.Severity = (@($open | ForEach-Object { $_.Severity } | Select-Object -Unique) -join ', ')
        if ($expired) {
            $ex.State = 'Expired'
            [void]$notes.Insert(0, "Expired on $(Format-ExceptionDate $ex.Expires)" + $(if ($open.Count -gt 0) { '; the finding is open again' } else { '' }))
        }
        elseif ($found.Count -eq 0) {
            $ex.State = 'No match'
            [void]$notes.Insert(0, 'No finding in this run has this Id and title (fixed, not run or mistyped)')
        }
        elseif ($open.Count -eq 0) {
            $ex.State = 'Nothing to accept'
            $first = $found | Select-Object -First 1
            [void]$notes.Insert(0, $(if ($first.Status -eq 'Accepted') { 'Already covered by an earlier row' } else { "The matching finding is $($first.Status), so there is no open gap to accept" }))
        }
        else {
            $ex.State = 'Active'
            if ($null -ne $ex.DaysToExpiry -and $ex.DaysToExpiry -le $ExceptionExpiringDays) { $ex.State = 'Expiring soon'; [void]$notes.Insert(0, "Expires in $($ex.DaysToExpiry) day(s)") }
            foreach ($f in $open) {
                $f.AcceptedFrom = $f.Status
                $f.Status = 'Accepted'
                $f.Acceptance = [pscustomobject]@{
                    Reason = $ex.Reason; Owner = $ex.Owner; ApprovedBy = $ex.ApprovedBy; Approved = (Format-ExceptionDate $ex.Approved)
                    Reviewed = (Format-ExceptionDate $ex.Reviewed); Expires = (Format-ExceptionDate $ex.Expires); Notes = ($notes -join '; ')
                }
                $ex.Applied++
            }
        }
        $ex.Notes = @($notes)
    }
}

function Add-ExceptionFinding {
    param($Rows)
    $all = @($Rows)
    $active = @($all | Where-Object { $_.State -in @('Active', 'Expiring soon') })
    $soon = @($all | Where-Object { $_.State -eq 'Expiring soon' })
    $expired = @($all | Where-Object { $_.State -eq 'Expired' })
    $invalid = @($all | Where-Object { $_.State -eq 'Invalid' })
    $noMatch = @($all | Where-Object { $_.State -in @('No match', 'Nothing to accept') })
    $noExpiry = @($active | Where-Object { $null -eq $_.Expires })
    $noOwner = @($active | Where-Object { -not $_.Owner })
    $due = @($active | Where-Object { $_.ReviewDue })
    $accepted = 0
    foreach ($a in $all) { $accepted += [int]$a.Applied }
    $problems = $expired.Count + $invalid.Count + $noExpiry.Count + $noOwner.Count + $due.Count
    $st = if ($all.Count -eq 0) { 'Info' } elseif ($problems -gt 0) { 'Warning' } else { 'Pass' }
    $bits = New-Object System.Collections.ArrayList
    [void]$bits.Add("$($all.Count) exception row(s): $($active.Count) active, covering $accepted finding(s)")
    if ($soon.Count -gt 0) { [void]$bits.Add("$($soon.Count) expire within $ExceptionExpiringDays days") }
    if ($expired.Count -gt 0) { [void]$bits.Add("$($expired.Count) expired") }
    if ($invalid.Count -gt 0) { [void]$bits.Add("$($invalid.Count) invalid and not applied") }
    if ($noMatch.Count -gt 0) { [void]$bits.Add("$($noMatch.Count) matched no open finding") }
    if ($noExpiry.Count -gt 0) { [void]$bits.Add("$($noExpiry.Count) with no expiry date") }
    if ($noOwner.Count -gt 0) { [void]$bits.Add("$($noOwner.Count) with no owner") }
    if ($due.Count -gt 0) { [void]$bits.Add("$($due.Count) due for review (over $ExceptionReviewDays days)") }
    $evidence = @($all | Where-Object { $_.State -ne 'Active' -or @($_.Notes).Count -gt 0 } | ForEach-Object {
            [pscustomobject]@{ Row = $_.Row; Id = $_.Id; Title = $_.Title; State = $_.State; Owner = $_.Owner; Expires = (Format-ExceptionDate $_.Expires); Notes = (@($_.Notes) -join '; ') }
        })
    Add-Finding -Id '1.5' -Title 'Exception register (accepted risks)' -Status $st -Source ('Exceptions file: ' + [System.IO.Path]::GetFileName($ExceptionsPath)) `
        -Value ($bits -join '; ') -Evidence $evidence `
        -Detail 'The script reads only this file. It cannot see exceptions granted elsewhere, for example data policy exemptions in the Power Platform admin center, so compare them with the file. Accepted findings are not scored; each one stays listed under Accepted risks until it expires.' `
        -Recommendation $(if ($st -eq 'Warning') { 'Renew or remove expired exceptions, give every exception an owner and an expiry date, and review each one at least every quarter.' } else { '' })
}

function Format-Html { param($s) return [System.Net.WebUtility]::HtmlEncode([string]$s) }

# ------------------------------------------------------------------ owner names in evidence
# An evidence table that lists owned resources shows each owner's friendly name. Names come from the owner lookup in Test-Owners and from
# Resolve-EvidenceOwnerName (the same Microsoft Graph getByIds call, so no extra permission). An account that cannot be named shows its ID instead,
# and OwnerId (CSV only; the report hides it) keeps the account ID next to a name.
$script:GuidRegex = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'

# What the rows of an evidence table are, judged from the first row as the report does: Owner (an Owner column with account IDs), Agent, Flow or App
# (a resource named with its environment; the owner comes from the inventory), Creator (an environment with CreatedById). $null means no owner to show,
# including a table that already has its owner names.
function Get-EvidenceOwnerKind {
    param($Row)
    if ($null -eq $Row -or $Row -is [string] -or $Row -is [ValueType]) { return $null }
    $names = @($Row.PSObject.Properties.Name)
    if ($names -contains 'OwnerId') { return $null }
    if ($names -contains 'Owner') { return 'Owner' }
    if ($names -contains 'Environment') { foreach ($k in @('Agent', 'Flow', 'App')) { if ($names -contains $k) { return $k } } }
    if ($names -contains 'CreatedById' -and $names -notcontains 'CreatedBy') { return 'Creator' }
    return $null
}

# The owner account ID of each agent, flow or app by name and environment, from the inventory this run read. A name that several resources share in one
# environment with different owners has no single owner, so the lookup leaves it blank.
function Get-EvidenceOwnerIndex {
    param([string[]]$Kind)
    $pairs = New-Object System.Collections.ArrayList
    if ($Kind -contains 'Agent') {
        foreach ($a in @($script:AgentView)) { [void]$pairs.Add(@('Agent', [string]$a.Agent, [string]$a.Environment, [string]$a.Owner)) }
    }
    foreach ($spec in @(@('Flow', 'Flows'), @('App', 'Apps'))) {
        if ($Kind -notcontains $spec[0] -or -not $script:Inventory) { continue }
        foreach ($r in @(Get-OkRows $script:Inventory[$spec[1]])) {
            $envLabel = Get-EnvLabel $script:EnvMap (Get-Prop $r 'properties.environmentId' '')
            [void]$pairs.Add(@($spec[0], [string](Get-Prop $r 'properties.displayName' $r.name), [string]$envLabel, [string](Get-Prop $r 'properties.ownerId' '')))
        }
    }
    $index = @{}
    foreach ($p in $pairs) {
        $key = ('{0}|{1}|{2}' -f $p[0], $p[1], $p[2]).ToLower()
        if (-not $index.ContainsKey($key)) { $index[$key] = New-Object System.Collections.ArrayList }
        if ($index[$key] -notcontains $p[3]) { [void]$index[$key].Add($p[3]) }
    }
    return $index
}

function Get-EvidenceRowOwnerId {
    param($Row, [string]$Kind, $Index)
    if ($null -eq $Row -or $Row -is [string] -or $Row -is [ValueType]) { return '' }
    if ($Kind -eq 'Owner') { return [string](Get-Prop $Row 'Owner' '') }
    if ($Kind -eq 'Creator') { return [string](Get-Prop $Row 'CreatedById' '') }
    $key = ('{0}|{1}|{2}' -f $Kind, (Get-Prop $Row $Kind ''), (Get-Prop $Row 'Environment' '')).ToLower()
    $owners = @($Index[$key])
    if ($owners.Count -eq 1 -and $owners[0]) { return [string]$owners[0] }
    return ''
}

# Adds the owner's friendly name to every evidence table of owned resources (see Get-EvidenceOwnerKind). The rows are copied, never changed in place,
# because some of them are shared with other checks. Running it again changes nothing.
function Add-EvidenceOwner {
    $plan = @{}
    foreach ($f in @($script:Findings)) {
        if ($f.EvidenceCount -le 0) { continue }
        $k = Get-EvidenceOwnerKind (@($f.Evidence)[0])
        if ($k) { $plan[[string]$f.Key] = $k }
    }
    if ($plan.Count -eq 0) { return }
    $index = Get-EvidenceOwnerIndex -Kind @($plan.Values | Select-Object -Unique)
    foreach ($f in @($script:Findings)) {
        $kind = $plan[[string]$f.Key]
        if (-not $kind) { continue }
        $rows = @($f.Evidence)
        $ids = @($rows | ForEach-Object { Get-EvidenceRowOwnerId -Row $_ -Kind $kind -Index $index })
        $labels = @($ids | ForEach-Object { Resolve-OwnerLabel $_ })
        $named = @(for ($i = 0; $i -lt $ids.Count; $i++) { if ($ids[$i] -match $script:GuidRegex -and $labels[$i] -ne $ids[$i]) { $i } }).Count -gt 0
        $worthIt = if ($kind -eq 'Owner' -or $kind -eq 'Creator') { $named } else { @($ids | Where-Object { $_ }).Count -gt 0 }
        if (-not $worthIt) { continue }
        $out = New-Object System.Collections.ArrayList
        for ($i = 0; $i -lt $rows.Count; $i++) {
            if ($null -eq $rows[$i] -or $rows[$i] -is [string] -or $rows[$i] -is [ValueType]) { [void]$out.Add($rows[$i]); continue }
            $o = [ordered]@{}
            foreach ($p in $rows[$i].PSObject.Properties) { $o[$p.Name] = $p.Value }
            $accountId = if ($ids[$i] -match $script:GuidRegex) { $ids[$i] } else { '' }
            if ($kind -eq 'Creator') { $o['CreatedBy'] = $labels[$i] }
            else {
                $o['Owner'] = $labels[$i]
                if ($named) { $o['OwnerId'] = $accountId }
            }
            [void]$out.Add([pscustomobject]$o)
        }
        $f.Evidence = @($out)
    }
}

# One batched getByIds call per 1,000 accounts for the owners and creators in evidence that no earlier step named (for example who created an environment).
# It is cosmetic, so it never adds a finding: when the lookup cannot run, evidence shows account IDs and a limitation says so.
function Resolve-EvidenceOwnerName {
    if ($SkipEntra -or $AuthMethod -eq 'Token' -or $script:OwnerLookupFailed) { return }
    $ids = New-Object System.Collections.ArrayList
    foreach ($f in @($script:Findings)) {
        if ($f.EvidenceCount -le 0) { continue }
        $kind = Get-EvidenceOwnerKind (@($f.Evidence)[0])
        if ($kind -ne 'Owner' -and $kind -ne 'Creator') { continue }
        foreach ($row in @($f.Evidence)) {
            $id = (Get-EvidenceRowOwnerId -Row $row -Kind $kind -Index @{}).ToLower()
            if ($id -match $script:GuidRegex -and -not $script:OwnerNames.ContainsKey($id) -and -not $ids.Contains($id)) { [void]$ids.Add($id) }
        }
    }
    if ($ids.Count -eq 0) { return }
    for ($i = 0; $i -lt $ids.Count; $i += 1000) {
        $chunk = @($ids[$i..([Math]::Min($i + 999, $ids.Count - 1))])
        $r = Invoke-Api -Name 'Graph: directoryObjects/getByIds (evidence owners)' -Method POST -Uri "https://$GraphHost/v1.0/directoryObjects/getByIds" -Body @{ ids = $chunk; types = @('user', 'servicePrincipal') } -Resource "https://$GraphHost"
        if (-not $r.Ok) {
            $script:OwnerLookupFailed = $true
            Add-Limitation 'Ownership' "Friendly names for $($ids.Count) owner or creator account(s) in the evidence tables could not be read from Microsoft Graph (HTTP $($r.Status)), so those rows show the account ID."
            return
        }
        foreach ($o in @(Get-Prop $r.Data 'value' @())) {
            $upn = [string](Get-Prop $o 'userPrincipalName' '')
            $nm = [string](Get-Prop $o 'displayName' '')
            if (-not $nm) { $nm = $upn }
            if ($nm) { $script:OwnerNames[([string]$o.id).ToLower()] = $nm }
            if ($upn) { $script:OwnerUpns[([string]$o.id).ToLower()] = $upn }
        }
    }
}

function Save-Evidence {
    param([string]$Dir)
    foreach ($f in $script:Findings) {
        if ($f.EvidenceCount -gt 0) {
            $slug = ((Protect-Text $f.Title) -replace '[^A-Za-z0-9]+', '-').Trim('-')
            if ($slug.Length -gt 50) { $slug = $slug.Substring(0, 50) }
            $name = "$($f.Key)-$($f.Id)-$slug.csv"
            try {
                $flat = $f.Evidence | ForEach-Object {
                    $o = [ordered]@{}
                    foreach ($p in $_.PSObject.Properties) { $o[$p.Name] = if ($p.Value -is [System.Collections.IEnumerable] -and $p.Value -isnot [string]) { (@($p.Value) -join '; ') } else { $p.Value } }
                    [pscustomobject]$o
                }
                Export-SafeCsv -Rows @($flat) -Path (Join-Path $Dir $name)
                $f.EvidenceFile = "evidence/$name"
            }
            catch { Add-Limitation 'Evidence files' "Could not write evidence file $name for finding $($f.Key): $($_.Exception.Message)" }
        }
    }
}

# ------------------------------------------------------------------ report model: scoring, priorities, roadmap
function Get-StatusCounts {
    param($Findings)
    $c = [ordered]@{ Fail = 0; Warning = 0; Pass = 0; Info = 0; Unavailable = 0; Accepted = 0 }
    foreach ($f in @($Findings)) { $c[[string]$f.Status] = 1 + [int]$c[[string]$f.Status] }
    return $c
}

# Framework scoring: Pass = 2, Warning = 1, Fail = 0, Info and Unavailable excluded; score = points / (2 x scored checks).
function Get-MaturityScore {
    param($Findings)
    $items = @($Findings)
    $p = @($items | Where-Object Status -eq 'Pass').Count
    $w = @($items | Where-Object Status -eq 'Warning').Count
    $x = @($items | Where-Object Status -eq 'Fail').Count
    $den = $p + $w + $x
    if ($den -eq 0) { return $null }
    return [int][math]::Round(100 * ($p + 0.5 * $w) / $den, 0)
}

# Bands from the framework: below 40 At risk, 40-69 Developing, 70-89 Established, 90 and above Leading.
# A result cannot be rated above Developing while it still has a Critical gap.
function Get-MaturityBand {
    param($Score, [int]$CriticalGaps = 0)
    if ($null -eq $Score) { return [pscustomobject]@{ Name = 'Not rated'; Key = 'none'; Capped = $false } }
    $name = if ($Score -ge 90) { 'Leading' } elseif ($Score -ge 70) { 'Established' } elseif ($Score -ge 40) { 'Developing' } else { 'At risk' }
    $capped = $false
    if ($CriticalGaps -gt 0 -and ($name -eq 'Leading' -or $name -eq 'Established')) { $name = 'Developing'; $capped = $true }
    return [pscustomobject]@{ Name = $name; Key = ($name -replace '\s', '').ToLower(); Capped = $capped }
}

function Get-AreaStats {
    $areas = foreach ($t in 1..18) {
        $fs = @($script:Findings | Where-Object { $_.Topic -eq $t })
        $counts = Get-StatusCounts $fs
        $score = Get-MaturityScore $fs
        $crit = @($fs | Where-Object { $_.Status -eq 'Fail' -and $_.Severity -eq 'Critical' }).Count
        $band = Get-MaturityBand $score $crit
        [pscustomobject]@{
            Topic = $t; Name = $TopicNames[$t]; Section = $TopicSection[$t]; Why = $TopicWhy[$t]; Total = $fs.Count
            Fail = $counts.Fail; Warning = $counts.Warning; Pass = $counts.Pass; Info = $counts.Info; Unavailable = $counts.Unavailable; Accepted = $counts.Accepted
            Score = $score; Band = $band.Name; BandKey = $band.Key; Capped = $band.Capped; CriticalGaps = $crit
            ChecklistItems = @($script:Checklist.Values | Where-Object { [string]$_.Topic -eq [string]$t }).Count
        }
    }
    return @($areas)
}

function Get-OverallStats {
    param($Findings = $null)
    $all = if ($null -ne $Findings) { @($Findings) } else { @($script:Findings) }
    $counts = Get-StatusCounts $all
    $score = Get-MaturityScore $all
    $crit = @($all | Where-Object { $_.Status -eq 'Fail' -and $_.Severity -eq 'Critical' }).Count
    $scored = $counts.Pass + $counts.Warning + $counts.Fail
    $unav = $counts.Unavailable
    # Too few scored checks cannot support a rating; many unverified checks make the rating provisional.
    $rated = $scored -ge $MinScoredChecks
    $prov = $rated -and (($unav / [double]($scored + $unav)) -ge 0.25)
    if (-not $rated) { $score = $null }
    return [pscustomobject]@{
        Counts = $counts; Total = $all.Count; Score = $score; Band = (Get-MaturityBand $score $crit); CriticalFail = $crit
        Scored = $scored; UnverifiedAll = $unav; Rated = $rated; Provisional = $prov
        HighFail = @($all | Where-Object { $_.Status -eq 'Fail' -and $_.Severity -eq 'High' }).Count
        CriticalWarn = @($all | Where-Object { $_.Status -eq 'Warning' -and $_.Severity -eq 'Critical' }).Count
        Unverified = @($all | Where-Object { $_.Status -eq 'Unavailable' -and $_.Severity -in @('Critical', 'High') }).Count
        Accepted = $counts.Accepted
        AcceptedCritical = @($all | Where-Object { $_.Status -eq 'Accepted' -and $_.Severity -eq 'Critical' }).Count
        AcceptedHigh = @($all | Where-Object { $_.Status -eq 'Accepted' -and $_.Severity -eq 'High' }).Count
    }
}

# Critical gap first, then critical partial, then high gap, and so on.
function Get-PriorityRank {
    param($Finding)
    $sev = switch ($Finding.Severity) { 'Critical' { 0 } 'High' { 1 } 'Medium' { 2 } default { 3 } }
    $st = if ($Finding.Status -eq 'Fail') { 0 } else { 1 }
    return ($sev * 2 + $st)
}

# Everything that needs action or verification, ranked; findings that describe the same root cause are rolled into one entry.
# Without -Findings it ranks this run's findings; the drift report passes the findings of an earlier run to count its fixes the same way.
function Get-ActionList {
    param($Findings = $null)
    $pool = if ($null -ne $Findings) { @($Findings) } else { @($script:Findings) }
    $act = @($pool | Where-Object { $_.Status -in @('Fail', 'Warning') -or ($_.Status -eq 'Unavailable' -and $_.Severity -in @('Critical', 'High')) })
    $ordered = @($act | Sort-Object @{ Expression = { Get-PriorityRank $_ } }, Topic, @{ Expression = { [version]($_.Id + '.0') } }, Key)
    $seen = @{}
    $out = New-Object System.Collections.ArrayList
    foreach ($f in $ordered) {
        $k = if ($f.RollupKey) { $f.RollupKey } else { $f.Key }
        if ($seen.ContainsKey($k)) { $seen[$k].Related += $f.Id; continue }
        $entry = [pscustomobject]@{ Finding = $f; Rank = (Get-PriorityRank $f); Related = @($f.Id) }
        $seen[$k] = $entry
        [void]$out.Add($entry)
    }
    return $out.ToArray()
}

# 30/60/90 roadmap from the framework: Contain, Standardize, Automate and measure, Optimize.
function Get-RoadmapBuckets {
    $b = [ordered]@{ Contain = @(); Standardize = @(); Automate = @(); Optimize = @() }
    foreach ($e in @(Get-ActionList)) {
        $f = $e.Finding
        $bucket = switch ($f.Severity) {
            'Critical' { 'Contain' }
            'High' { 'Standardize' }
            'Medium' { if ($f.Status -eq 'Fail') { 'Standardize' } else { 'Automate' } }
            default { if ($f.Status -eq 'Fail') { 'Automate' } else { 'Optimize' } }
        }
        $b[$bucket] += $e
    }
    return $b
}

# The framework's highest-value checks, each rolled up from the findings that map to it.
function Get-StartHereRows {
    $rows = foreach ($s in $StartHere) {
        $ids = @($s.Ids)
        $fs = @($script:Findings | Where-Object { ($ids -contains $_.Id) -or (@($_.AlsoCovers | Where-Object { $ids -contains $_ }).Count -gt 0) })
        $manualIds = @($ids | Where-Object { $i = $_; @($fs | Where-Object { $_.Id -eq $i -or (@($_.AlsoCovers) -contains $i) }).Count -eq 0 })
        $nFail = @($fs | Where-Object Status -eq 'Fail').Count
        $nWarn = @($fs | Where-Object Status -eq 'Warning').Count
        $nPass = @($fs | Where-Object Status -eq 'Pass').Count
        $nUnav = @($fs | Where-Object Status -eq 'Unavailable').Count
        $nAcc = @($fs | Where-Object Status -eq 'Accepted').Count
        $status = if ($fs.Count -eq 0) { 'Manual' } elseif ($nFail -gt 0) { 'Fail' } elseif ($nWarn -gt 0) { 'Warning' } elseif ($nAcc -gt 0) { 'Accepted' } elseif ($nPass -gt 0) { 'Pass' } elseif ($nUnav -gt 0) { 'Unavailable' } else { 'Info' }
        $worst = @($fs | Sort-Object @{ Expression = { switch ($_.Status) { 'Fail' { 0 } 'Warning' { 1 } 'Unavailable' { 2 } 'Accepted' { 3 } 'Pass' { 4 } default { 5 } } } }, @{ Expression = { Get-PriorityRank $_ } }, @{ Expression = 'EvidenceCount'; Descending = $true } | Select-Object -First 1)
        [pscustomobject]@{
            N = $s.N; Check = $s.Check; Question = $s.Question; Area = $s.Area; Ids = $ids; Status = $status; Worst = $(if ($worst.Count -gt 0) { $worst[0] } else { $null })
            Linked = $fs.Count; Unverified = $nUnav; ManualIds = $manualIds
        }
    }
    return @($rows)
}

# ------------------------------------------------------------------ report model: agent risk register and environment profile
# Transparent additive scoring from signals the script already collected. Each signal is listed so the score can be challenged.
function Get-AgentRiskRegister {
    $view = @($script:AgentView)
    if ($view.Count -eq 0) { return @() }
    $deep = @{}
    foreach ($d in @($script:DeepAgentRows)) { $deep[([string]$d.AgentId).ToLower()] = $d }
    $orphan = @{}
    foreach ($o in @($script:OrphanedAssets)) { if ($o.Kind -eq 'Agent' -and $o.Id) { $orphan[([string]$o.Id).ToLower()] = $true } }
    $openChannel = 'Demo|Custom website|Direct Line|WhatsApp|Facebook|Telephony|Twilio|Slack|Telegram|\bLine\b|GroupMe'
    $rows = foreach ($a in $view) {
        $id = ([string]$a.Id).ToLower()
        $d = $deep[$id]
        $sigs = New-Object System.Collections.ArrayList
        $isNone = [bool]($a.Auth -match '^None$|No authentication')
        $published = [bool]$a.LastPublished
        $open = [bool]($a.Channels -match $openChannel)
        if ($isNone) {
            [void]$sigs.Add([pscustomobject]@{ P = $(if ($published) { 35 } else { 10 }); T = $(if ($published) { 'No authentication (published)' } else { 'No authentication (draft)' }) })
            if ($open) { [void]$sigs.Add([pscustomobject]@{ P = 15; T = 'Unauthenticated on an open channel' }) }
        }
        elseif ($open) { [void]$sigs.Add([pscustomobject]@{ P = 8; T = 'Open web or external channel' }) }
        if ($a.EntireTenant) { [void]$sigs.Add([pscustomobject]@{ P = 12; T = 'Shared with the entire tenant' }) }
        $acc = $script:AgentAccess[$id]
        if ($acc -and $acc.MultiTenant) { [void]$sigs.Add([pscustomobject]@{ P = 12; T = 'Usable from other Microsoft Entra tenants' }) }
        if ($acc -and $acc.SignInAsNeeded -and $acc.Published) { [void]$sigs.Add([pscustomobject]@{ P = 6; T = 'Asks for sign-in only when a topic needs it' }) }
        if (($a.EditorUsers + $a.EditorGroups) -gt 5) { [void]$sigs.Add([pscustomobject]@{ P = 4; T = 'More than 5 co-authors' }) }
        $maker = @($a.Ops | Where-Object { $_.Provider -eq 'Maker' -and $_.UsedAs -ne 'Knowledge' })
        if ($maker.Count -gt 0) { [void]$sigs.Add([pscustomobject]@{ P = 8; T = "Maker credentials on $($maker.Count) tool operation(s)" }) }
        $makerWrite = @($maker | Where-Object { $_.Operation -match $WriteLikeOperation })
        if ($makerWrite.Count -gt 0) { [void]$sigs.Add([pscustomobject]@{ P = 14; T = "$($makerWrite.Count) write-like action(s) run as the maker" }) }
        if (@($a.Ops | Where-Object { $ExternalDataConnectors.ContainsKey($_.Connector) }).Count -gt 0) { [void]$sigs.Add([pscustomobject]@{ P = 6; T = 'External-service connector' }) }
        if ($a.WebSearch) { [void]$sigs.Add([pscustomobject]@{ P = 4; T = 'Web search grounding' }) }
        if ($orphan.ContainsKey($id)) { [void]$sigs.Add([pscustomobject]@{ P = 8; T = 'Owner deleted or disabled' }) }
        if ($d) {
            if ($d.Autonomous) {
                [void]$sigs.Add([pscustomobject]@{ P = 8; T = 'Autonomous (external trigger)' })
                if ($d.MakerCredentialTools -gt 0) { [void]$sigs.Add([pscustomobject]@{ P = 14; T = 'Autonomous with maker credentials' }) }
            }
            if ($d.DynamicHttpUrl) { [void]$sigs.Add([pscustomobject]@{ P = 10; T = 'HTTP node with a dynamic URL' }) }
            elseif ($d.HttpNodes -gt 0) { [void]$sigs.Add([pscustomobject]@{ P = 4; T = 'HTTP request nodes' }) }
            if ($d.McpActions -gt 0) { [void]$sigs.Add([pscustomobject]@{ P = 5; T = 'MCP or external agent actions' }) }
            if ($d.Skills -gt 0) { [void]$sigs.Add([pscustomobject]@{ P = 4; T = 'Bot Service skills' }) }
            if ($d.PublicSites -or $d.ClassicPublicSource) { [void]$sigs.Add([pscustomobject]@{ P = 6; T = 'Public website knowledge' }) }
            if ($d.ModelKnowledge) { [void]$sigs.Add([pscustomobject]@{ P = 2; T = 'General model knowledge' }) }
            if ($d.SecretComponents) { [void]$sigs.Add([pscustomobject]@{ P = 25; T = 'Possible hard-coded secret' }) }
            if ($isNone -and $d.SharePointSites) { [void]$sigs.Add([pscustomobject]@{ P = 20; T = 'SharePoint knowledge without sign-in' }) }
            if ($d.ContentModeration -match '^(low|minimal)$') { [void]$sigs.Add([pscustomobject]@{ P = 4; T = 'Low content moderation' }) }
        }
        $pts = 0; foreach ($s in $sigs) { $pts += $s.P }
        $score = [Math]::Min(100, $pts)
        $rating = if ($score -ge 60) { 'Critical' } elseif ($score -ge 35) { 'High' } elseif ($score -ge 15) { 'Medium' } elseif ($score -gt 0) { 'Low' } else { 'None' }
        $credits = $null
        if ($script:AgentCredits.ContainsKey($id)) { $credits = [math]::Round([double]$script:AgentCredits[$id].Consumed, 0) }
        [pscustomobject]@{
            Agent = $a.Agent; Environment = $a.Environment; Owner = (Resolve-OwnerLabel $a.Owner); Authentication = $(if ($a.Auth) { $a.Auth } else { 'not reported' }); Channels = $a.Channels
            Published = $(if ($published) { 'Yes' } else { 'No' }); RiskScore = $score; Rating = $rating; Signals = (($sigs | ForEach-Object { $_.T }) -join '; ')
            Credits30d = $credits; OwnerId = $a.Owner; AgentId = $a.Id; EnvironmentId = $a.EnvironmentId
        }
    }
    return @($rows | Sort-Object @{ Expression = 'RiskScore'; Descending = $true }, @{ Expression = { if ($null -ne $_.Credits30d) { $_.Credits30d } else { -1 } }; Descending = $true }, Agent)
}

function Get-EnvironmentProfile {
    $envs = @($script:EnvMap.Values)
    if ($envs.Count -eq 0) { return @() }
    $unauth = @{}; $makerAg = @{}
    function AddFlag($p, $t) { [void]$flags.Add([pscustomobject]@{ P = $p; T = $t }) }
    foreach ($a in @($script:AgentView)) {
        $k = ([string]$a.EnvironmentId).ToLower()
        if ($a.Auth -match '^None$|No authentication' -and $a.LastPublished) { $unauth[$k] = 1 + [int]$unauth[$k] }
        if (@($a.Ops | Where-Object { $_.Provider -eq 'Maker' -and $_.UsedAs -ne 'Knowledge' }).Count -gt 0) { $makerAg[$k] = 1 + [int]$makerAg[$k] }
    }
    $rows = foreach ($e in ($envs | Sort-Object Type, Name)) {
        $k = ([string]$e.Id).ToLower()
        $facts = $script:EnvFacts[$k]
        $flags = New-Object System.Collections.ArrayList
        $assets = $e.Apps + $e.Flows + $e.Agents + $e.Sites
        $isProd = $e.Type -in @('Production', 'Default')
        if ($e.Type -eq 'Teams') { AddFlag 3 'Dataverse for Teams (deprecated)' }
        elseif (-not $e.IsManaged) {
            switch ($e.Type) {
                'Default' { AddFlag 10 'Default environment is not managed (recommended)' }
                'Production' { AddFlag 10 'Production environment is not managed (recommended)' }
                'Developer' { AddFlag 10 'Unmanaged developer environment (deprecation)' }
                'Sandbox' { AddFlag 4 'Sandbox is not managed (recommended)' }
                default { AddFlag 3 "Unmanaged $($e.Type) environment" }
            }
        }
        if ($e.DataverseId -and -not $e.SecurityGroupId) {
            if ($e.Type -in @('Production', 'Sandbox')) { AddFlag 12 'No security group restricts access' } elseif ($e.Type -eq 'Trial') { AddFlag 3 'No security group' }
        }
        if ($null -ne $facts -and $facts.ContainsKey('ConvAudit') -and $null -ne $facts['ConvAudit'] -and -not [bool]$facts['ConvAudit']) { AddFlag 10 'Conversation audit logging is off' }
        if ($null -ne $facts -and $facts.ContainsKey('DvAudit') -and -not [bool]$facts['DvAudit']) { AddFlag $(if ($isProd) { 15 } else { 6 }) 'Dataverse auditing is off' }
        if ($null -ne $facts -and $facts.ContainsKey('GuestRestricted') -and -not [bool]$facts['GuestRestricted'] -and $isProd) { AddFlag 8 'Guest access to Dataverse is allowed' }
        if ($e.Type -eq 'Production' -and $e.Retention -eq 'P7D') { AddFlag 5 'Production backups kept 7 days' }
        if ($e.Type -eq 'Default' -and $assets -gt $DefaultEnvironmentAssetWarnThreshold) { AddFlag 15 "$assets assets live in the default environment" }
        if ($unauth.ContainsKey($k)) { AddFlag ([Math]::Min(20, 10 * [int]$unauth[$k])) "$($unauth[$k]) published agent(s) with no authentication" }
        if ($makerAg.ContainsKey($k)) { AddFlag ([Math]::Min(9, 3 * [int]$makerAg[$k])) "$($makerAg[$k]) agent(s) use maker credentials" }
        if ($null -ne $facts -and $facts.ContainsKey('SysAdmins')) { $sa = [int]$facts['SysAdmins']; if ($sa -gt 10) { AddFlag 15 "$sa System Administrators" } elseif ($sa -gt 5) { AddFlag 8 "$sa System Administrators" } }
        if ($null -ne $facts -and $facts.ContainsKey('DefaultTeamPrivileged') -and [bool]$facts['DefaultTeamPrivileged']) { AddFlag 12 'A default team holds an administrator or build role' }
        if ($null -ne $facts -and $facts.ContainsKey('GuestTeamPrivileged') -and [bool]$facts['GuestTeamPrivileged']) { AddFlag 8 'A team with guest members holds an administrator or build role' }
        if ($null -ne $facts -and $facts.ContainsKey('CreditPool') -and [bool]$facts['CreditPool'] -and [double]$facts['CreditAllocated'] -eq 0 -and $e.Type -in @('Developer', 'Trial', 'Sandbox', 'Default')) { AddFlag 5 'Draws on the credit pool with no allocation' }
        if ($e.State -and $e.State -notin @('Ready', 'Succeeded', 'Enabled')) { AddFlag 8 "State: $($e.State)" }
        if ($e.Type -in @('Production', 'Sandbox', 'Trial') -and $assets -eq 0 -and $null -ne (Get-DaysSince $e.CreatedAt) -and (Get-DaysSince $e.CreatedAt) -gt 90) { AddFlag 3 'No assets after 90 days' }
        $pts = 0; foreach ($f in $flags) { $pts += $f.P }
        $score = [Math]::Min(100, $pts)
        $rating = if ($score -ge 50) { 'Critical' } elseif ($score -ge 30) { 'High' } elseif ($score -ge 15) { 'Medium' } elseif ($score -gt 0) { 'Low' } else { 'None' }
        $onOff = { param($v) if ($null -eq $v) { 'n/a' } elseif ([bool]$v) { 'On' } else { 'Off' } }
        [pscustomobject]@{
            Environment = $e.Name; Type = $e.Type; Managed = $(if ($e.Type -eq 'Teams') { 'n/a' } elseif ($e.IsManaged) { 'Yes' } else { 'No' }); Group = $e.Group
            SecurityGroup = $(if (-not $e.DataverseId) { 'n/a' } elseif ($e.SecurityGroupId) { 'Yes' } else { 'No' }); Geo = $(if ($e.Geo) { $e.Geo } else { $e.Location }); Retention = $e.Retention; State = $e.State
            Apps = $e.Apps; Flows = $e.Flows; Agents = $e.Agents; Sites = $e.Sites
            ConversationAudit = $(if ($null -ne $facts -and $facts.ContainsKey('ConvAudit')) { & $onOff $facts['ConvAudit'] } else { 'n/a' })
            DataverseAudit = $(if ($null -ne $facts -and $facts.ContainsKey('DvAudit')) { & $onOff $facts['DvAudit'] } else { 'n/a' })
            SystemAdmins = $(if ($null -ne $facts -and $facts.ContainsKey('SysAdmins')) { $facts['SysAdmins'] } else { $null })
            RiskScore = $score; Rating = $rating; Flags = (($flags | ForEach-Object { $_.T }) -join '; '); EnvironmentId = $e.Id
        }
    }
    return @($rows | Sort-Object @{ Expression = 'RiskScore'; Descending = $true }, Environment)
}

# ------------------------------------------------------------------ report model: data collection health, baseline comparison
function Get-FailureCause {
    param($Status)
    $s = [int]$Status
    if ($s -eq 0) { return 'No token or no response' }
    if ($s -eq 401) { return 'Not signed in or token rejected (401)' }
    if ($s -eq 403) { return 'Permission denied (403)' }
    if ($s -eq 404) { return 'Endpoint or feature not available (404)' }
    if ($s -eq 429) { return 'Throttled (429)' }
    if ($s -ge 500) { return 'Service error (5xx)' }
    return "HTTP $s"
}

function Get-ApiHostClass {
    param([string]$Endpoint)
    $h = ''
    try { $h = ([uri]$Endpoint).Host } catch { Write-Verbose "Endpoint '$Endpoint' is not a valid URI." }
    if ($h -match '\.dynamics\.com$') { return 'Dataverse (per environment)' }
    if ($h) { return $h }
    return 'local'
}

function Get-FailureHint {
    param([string]$HostName, $Status, [string]$ErrorText = '')
    $s = [int]$Status
    if ($s -eq 429) { return 'Throttled. Re-run later or lower the scan caps.' }
    if ($HostName -like 'Dataverse*') { if ($s -eq 401 -or $s -eq 403) { return 'Add the signed-in user to a security role in the environment, or lower -MaxDataverseEnvironments.' } }
    if ($HostName -like 'graph*') { if ($s -eq 401 -or $s -eq 403) { return 'Needs directory read rights (for example Global Reader). The Microsoft 365 Copilot checks also need Copilot-specific delegated permissions that the default sign-in client may not carry (see -ClientId). Use -SkipM365Copilot to skip only those, or -SkipEntra to skip all Graph checks.' } }
    if ($HostName -like '*bap*') { return 'Best-effort fallback with no api.powerplatform.com equivalent. Use -SkipLegacyApis to skip it.' }
    if ($HostName -like '*powerplatform*') {
        if ($s -eq 401 -or $s -eq 403) {
            $perm = @(Get-MissingPermission $ErrorText)
            if ($perm.Count -gt 0) { return "The token lacks the delegated permission $($perm -join ', '). Add it to your app registration (Power Platform API delegated permissions), grant admin consent and run the script again." }
            return 'Needs the Power Platform Administrator role (or equivalent) in the tenant. With your own app registration (-ClientId) it also needs Power Platform API delegated permissions with admin consent.'
        }
        if ($s -eq 404) { return 'Preview endpoint not available in this tenant or region yet.' }
    }
    if ($s -eq 0) { return 'No token for this resource (AuthMethod Token only covers api.powerplatform.com) or no response.' }
    return ''
}

function Get-ApiHealth {
    $log = @($script:ApiLog)
    $byHost = @($log | Group-Object { Get-ApiHostClass $_.Endpoint } | Sort-Object Count -Descending | ForEach-Object {
            $g = @($_.Group); $bad = @($g | Where-Object { -not $_.Ok }).Count
            [pscustomobject]@{ Host = $_.Name; Calls = $g.Count; Succeeded = ($g.Count - $bad); Failed = $bad; SuccessRate = $(if ($g.Count -gt 0) { [int][math]::Round(100 * ($g.Count - $bad) / $g.Count, 0) } else { 100 }) }
        })
    $failed = @($log | Where-Object { -not $_.Ok })
    $causes = @($failed | Group-Object { "$(Get-ApiHostClass $_.Endpoint)|$($_.Status)" } | Sort-Object Count -Descending | ForEach-Object {
            $g = @($_.Group); $first = $g[0]; $hostName = Get-ApiHostClass $first.Endpoint
            [pscustomobject]@{ Host = $hostName; Cause = (Get-FailureCause $first.Status); Calls = $g.Count; Example = $first.Name; Error = $first.Error; WhatToDo = (Get-FailureHint $hostName $first.Status ([string]$first.Error)); RequestId = $first.RequestId }
        })
    $slow = @($log | Sort-Object { [double]$_.Ms } -Descending | Select-Object -First 5 | ForEach-Object { [pscustomobject]@{ Call = $_.Name; Ms = $_.Ms; Status = $_.Status } })
    return [pscustomobject]@{ Total = $log.Count; Ok = ($log.Count - $failed.Count); Failed = $failed.Count; Hosts = $byHost; Causes = $causes; Slowest = $slow }
}

# Compares this run with a previous run folder (or its findings.json): new, resolved, improved, regressed.
function Get-BaselineDiff {
    param([string]$Path)
    if (-not $Path) { return $null }
    $file = $Path
    if (Test-Path -LiteralPath $Path -PathType Container) { $file = Join-Path $Path 'findings.json' }
    if (-not (Test-Path -LiteralPath $file)) { Add-Limitation 'Baseline' "Baseline findings.json was not found at $Path, so no comparison is shown."; return $null }
    # foreach unrolls the array that Windows PowerShell 5.1 returns as a single object; @() alone does not.
    try { $base = @(); foreach ($x in (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json)) { $base += $x } }
    catch { Add-Limitation 'Baseline' "Baseline could not be read: $($_.Exception.Message)"; return $null }
    # A baseline from an unredacted run can name things that no longer exist (for example a deleted data policy), so register those names before the report is redacted.
    if ($script:Redaction.Active -and $script:Redaction.Ready) {
        foreach ($b in $base) { if ([string]$b.Id -eq '4.3' -and [string]$b.Title -match '^Default group for new connectors: (.+)$') { [void](Add-RedactionValue $Matches[1] 'Policy') } }
    }
    $sumFile = Join-Path (Split-Path -Parent $file) 'run-summary.json'
    $baseSummary = $null
    if (Test-Path -LiteralPath $sumFile) { try { $baseSummary = Get-Content -LiteralPath $sumFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { Write-Verbose "Baseline run-summary.json could not be read: $($_.Exception.Message)" } }
    $keyOf = { param($f) "$($f.Id)|$($f.Title)" }
    $bm = @{}; foreach ($b in $base) { $bm[(& $keyOf $b)] = $b }
    $cm = @{}; foreach ($c in $script:Findings) { $cm[(& $keyOf $c)] = $c }
    $value = @{ Pass = 2; Warning = 1; Fail = 0 }
    $new = New-Object System.Collections.ArrayList; $resolved = New-Object System.Collections.ArrayList
    $improved = New-Object System.Collections.ArrayList; $regressed = New-Object System.Collections.ArrayList; $gone = New-Object System.Collections.ArrayList; $accepted = New-Object System.Collections.ArrayList
    $unchanged = 0
    foreach ($k in $cm.Keys) {
        $c = $cm[$k]
        if (-not $bm.ContainsKey($k)) { if ($c.Status -in @('Fail', 'Warning')) { [void]$new.Add([pscustomobject]@{ Id = $c.Id; Title = $c.Title; Was = ''; Now = $c.Status; Severity = $c.Severity; Key = $c.Key }) }; continue }
        $b = $bm[$k]
        if ($b.Status -eq $c.Status) { $unchanged++; continue }
        $row = [pscustomobject]@{ Id = $c.Id; Title = $c.Title; Was = $b.Status; Now = $c.Status; Severity = $c.Severity; Key = $c.Key }
        # An accepted risk is a decision, not a fix: list it on its own, and treat a lapsed acceptance as a regression.
        if ($c.Status -eq 'Accepted') { [void]$accepted.Add($row); continue }
        if ($b.Status -eq 'Accepted') {
            if ($c.Status -in @('Fail', 'Warning')) { [void]$regressed.Add($row) }
            elseif ($c.Status -eq 'Pass') { [void]$resolved.Add($row) }
            continue
        }
        if ($value.ContainsKey([string]$b.Status) -and $value.ContainsKey([string]$c.Status)) {
            if ($value[[string]$c.Status] -gt $value[[string]$b.Status]) { if ($c.Status -eq 'Pass') { [void]$resolved.Add($row) } else { [void]$improved.Add($row) } }
            else { [void]$regressed.Add($row) }
        }
    }
    foreach ($k in $bm.Keys) { if (-not $cm.ContainsKey($k) -and $bm[$k].Status -in @('Fail', 'Warning')) { [void]$gone.Add([pscustomobject]@{ Id = $bm[$k].Id; Title = $bm[$k].Title; Was = $bm[$k].Status; Now = 'not reported'; Severity = $bm[$k].Severity; Key = '' }) } }
    $kpi = @()
    if ($baseSummary -and $baseSummary.Kpis) {
        foreach ($p in $baseSummary.Kpis.PSObject.Properties) {
            if (-not $script:Kpi.Contains($p.Name)) { continue }
            $now = $script:Kpi[$p.Name]
            $change = ''
            $bv = 0.0; $nv = 0.0
            $inv = [System.Globalization.CultureInfo]::InvariantCulture
            if ([double]::TryParse([string]$p.Value, [System.Globalization.NumberStyles]::Float, $inv, [ref]$bv) -and [double]::TryParse([string]$now, [System.Globalization.NumberStyles]::Float, $inv, [ref]$nv)) {
                $delta = [math]::Round($nv - $bv, 1)
                if ($delta -ne 0) { $change = $(if ($delta -gt 0) { '+' } else { '' }) + $delta.ToString($inv) }
            }
            $kpi += [pscustomobject]@{ Metric = $p.Name; Before = $p.Value; Now = $now; Change = $change }
        }
    }
    $when = ''
    if ($baseSummary -and $baseSummary.GeneratedAt) { $when = Format-IsoDate $baseSummary.GeneratedAt }
    elseif (Test-Path -LiteralPath $file) { $when = (Get-Item -LiteralPath $file).LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
    $beforeScore = $null
    if ($baseSummary -and $baseSummary.Scores -and $null -ne $baseSummary.Scores.Overall) { $beforeScore = [int]$baseSummary.Scores.Overall }
    return [pscustomobject]@{
        Path = $file; When = $when; BeforeScore = $beforeScore; New = $new.ToArray(); Resolved = $resolved.ToArray(); Improved = $improved.ToArray()
        Regressed = $regressed.ToArray(); Gone = $gone.ToArray(); Accepted = $accepted.ToArray(); Unchanged = $unchanged; Kpis = $kpi
    }
}

# Good / bad direction for each governance KPI, used to color the tiles and the drift trend.
$KpiRules = @{
    'Environments in a group %' = @{ Dir = 'high'; Good = 80; Warn = 40 }
    'Highest Dataverse capacity use %' = @{ Dir = 'low'; Good = 70; Warn = 85 }
    'Unauthenticated agents' = @{ Dir = 'zero' }
    'Agents shared with entire tenant' = @{ Dir = 'zero' }
    'Orphaned assets' = @{ Dir = 'zero' }
    'Agents using maker credentials' = @{ Dir = 'zero' }
    'Unused apps (Advisor, 60d)' = @{ Dir = 'zerowarn' }
    'Sites without traffic (30d)' = @{ Dir = 'zerowarn' }
    'Published agents with no credit use' = @{ Dir = 'zerowarn' }
    'Flows with no runs (sample)' = @{ Dir = 'zerowarn' }
    'Environments drawing on the credit tenant pool' = @{ Dir = 'zerowarn' }
}

function Get-KpiClass {
    param([string]$Name, $Value)
    $v = 0.0
    if (-not [double]::TryParse([string]$Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)) { return 'neutral' }
    if (-not $KpiRules.ContainsKey($Name)) { return 'neutral' }
    $r = $KpiRules[$Name]
    switch ($r.Dir) {
        'zero' { if ($v -eq 0) { return 'good' } else { return 'bad' } }
        'zerowarn' { if ($v -eq 0) { return 'good' } else { return 'warn' } }
        'high' { if ($v -ge $r.Good) { return 'good' } elseif ($v -ge $r.Warn) { return 'warn' } else { return 'bad' } }
        'low' { if ($v -le $r.Good) { return 'good' } elseif ($v -le $r.Warn) { return 'warn' } else { return 'bad' } }
    }
    return 'neutral'
}

# The direction that is an improvement for a KPI: 'down' when fewer is better, 'up' when more is better, '' when it is context only.
function Get-KpiGoodDirection {
    param([string]$Name)
    if (-not $KpiRules.ContainsKey($Name)) { return '' }
    if ($KpiRules[$Name].Dir -eq 'high') { return 'up' }
    return 'down'
}

function Get-Coverage {
    $rows = New-Object System.Collections.ArrayList
    foreach ($id in ($script:Checklist.Keys | Sort-Object { [version]($_ + '.0') })) {
        $c = $script:Checklist[$id]
        $fs = @($script:Findings | Where-Object { $_.Id -eq $id -or @($_.AlsoCovers) -contains $id })
        $auto = @($fs | Where-Object { $_.Status -ne 'Unavailable' })
        $cov = if ($auto.Count -gt 0) { 'Automated (verify remaining aspects)' } elseif ($fs.Count -gt 0) { 'Attempted, unavailable' } else { 'Manual' }
        [void]$rows.Add([pscustomobject]@{ Id = $id; Topic = [int]$c.Topic; Priority = $c.Priority; Feature = $c.Feature; Coverage = $cov; Check = $c.Check; Verify = $c.Verify; Target = $c.Target })
    }
    return $rows.ToArray()
}

# ------------------------------------------------------------------ report model: executive overview (risk level and urgent fixes)
# Urgent means a Critical-severity fix and high risk means a High-severity fix: the severities the roadmap places in Contain (days 0-30) and
# Standardize (days 31-60). A fix is an open gap (Fail or Warning); findings that share a root cause are counted once, as in Fix these first.
# The overall risk level is the worst open gap: Critical when an urgent control fails, High when an urgent control is only partly met or a
# high-risk control fails, Moderate when a high-risk control is only partly met or a medium-risk control fails, otherwise Low. The same function
# summarizes earlier runs from their findings.json, so the trend in the drift report uses one definition.
$RiskMeaning = @{
    Critical = 'At least one urgent control is failing. Treat the urgent fixes as a 30-day priority.'
    High = 'No urgent control is failing, but an urgent control is only partly in place or a high-risk control is failing. Plan these fixes within 60 days.'
    Moderate = 'No urgent gaps and no failing high-risk control, but some high-risk controls are only partly in place or medium-risk controls are failing. Work through them within 90 days.'
    Low = 'No urgent or high-risk gaps were found. Keep the controls in place and work through the remaining improvements.'
    Unrated = 'Too few checks returned a result to rate the tenant, so no risk level is given. Fix the access problems listed in the appendix of the full report and run again.'
}

function Get-FixSummary {
    param($Entries, [bool]$Rated)
    $all = @($Entries)
    $open = @($all | Where-Object { $_.Finding.Status -in @('Fail', 'Warning') })
    $uf = @($open | Where-Object { $_.Finding.Severity -eq 'Critical' -and $_.Finding.Status -eq 'Fail' }).Count
    $uw = @($open | Where-Object { $_.Finding.Severity -eq 'Critical' -and $_.Finding.Status -eq 'Warning' }).Count
    $hf = @($open | Where-Object { $_.Finding.Severity -eq 'High' -and $_.Finding.Status -eq 'Fail' }).Count
    $hw = @($open | Where-Object { $_.Finding.Severity -eq 'High' -and $_.Finding.Status -eq 'Warning' }).Count
    $mf = @($open | Where-Object { $_.Finding.Severity -eq 'Medium' -and $_.Finding.Status -eq 'Fail' }).Count
    $low = @($open | Where-Object { $_.Finding.Severity -eq 'Low' }).Count
    $level = 'Low'
    if (-not $Rated) { $level = 'Unrated' }
    elseif ($uf -gt 0) { $level = 'Critical' }
    elseif ($uw -gt 0 -or $hf -gt 0) { $level = 'High' }
    elseif ($hw -gt 0 -or $mf -gt 0) { $level = 'Moderate' }
    $hot = $uf + $uw + $hf + $hw
    $share = if ($open.Count -gt 0) { [int][math]::Round(100 * $hot / $open.Count, 0) } else { 0 }
    return [pscustomobject]@{
        Level = $level; Key = $level.ToLower(); Rated = $Rated
        Urgent = ($uf + $uw); UrgentFail = $uf; UrgentWarn = $uw
        High = ($hf + $hw); HighFail = $hf; HighWarn = $hw
        Medium = ($open.Count - $hot - $low); Low = $low
        Fixes = $open.Count; UrgentOrHigh = $hot; Share = $share
        Verify = @($all | Where-Object { $_.Finding.Status -eq 'Unavailable' }).Count
    }
}

# The model behind executive-overview.html: the fix summary plus who has to act, how much work it is and where the urgent and high-risk fixes sit.
function Get-ExecutiveOverview {
    param($Actions, $Overall, $Areas, $Roadmap)
    $fix = Get-FixSummary -Entries $Actions -Rated ([bool]$Overall.Rated)
    $hot = @(@($Actions) | Where-Object { $_.Finding.Status -in @('Fail', 'Warning') -and $_.Finding.Severity -in @('Critical', 'High') } | ForEach-Object {
            $route = Get-OwnerRoute $_.Finding
            [pscustomobject]@{ Entry = $_; Finding = $_.Finding; Severity = [string]$_.Finding.Severity; Topic = [int]$_.Finding.Topic; Role = $route.Role; Effort = $route.Effort }
        })
    $byRole = @(foreach ($role in $OwnerRoles) {
            $mine = @($hot | Where-Object { $_.Role -eq $role })
            if ($mine.Count -gt 0) {
                [pscustomobject]@{
                    Role = $role; Urgent = @($mine | Where-Object { $_.Severity -eq 'Critical' }).Count; High = @($mine | Where-Object { $_.Severity -eq 'High' }).Count
                    Total = $mine.Count; QuickWins = @($mine | Where-Object { $_.Effort -eq 'Quick win' }).Count
                }
            }
        })
    $byRole = @($byRole | Sort-Object @{ Expression = 'Total'; Descending = $true }, Role)
    $byEffort = @(foreach ($eff in @('Quick win', 'Policy or process change', 'Project')) { [pscustomobject]@{ Effort = $eff; Count = @($hot | Where-Object { $_.Effort -eq $eff }).Count } })
    $byArea = @($hot | Group-Object Topic | ForEach-Object {
            $t = [int]$_.Name
            $a = @($Areas | Where-Object { $_.Topic -eq $t } | Select-Object -First 1)
            [pscustomobject]@{
                Topic = $t; Name = $(if ($TopicNames.ContainsKey($t)) { $TopicNames[$t] } else { 'Other' })
                Urgent = @($_.Group | Where-Object { $_.Severity -eq 'Critical' }).Count; High = @($_.Group | Where-Object { $_.Severity -eq 'High' }).Count; Total = $_.Count
                Score = $(if ($a.Count -gt 0) { $a[0].Score } else { $null }); Band = $(if ($a.Count -gt 0) { $a[0].Band } else { '' }); BandKey = $(if ($a.Count -gt 0) { $a[0].BandKey } else { 'none' })
            }
        })
    $byArea = @($byArea | Sort-Object @{ Expression = 'Urgent'; Descending = $true }, @{ Expression = 'Total'; Descending = $true }, Topic)
    return [pscustomobject]@{
        Fix = $fix; Hot = $hot; Top = @($hot | Select-Object -First 10); ByRole = $byRole; ByEffort = $byEffort; ByArea = $byArea
        QuickWins = @($hot | Where-Object { $_.Effort -eq 'Quick win' }).Count
        Plan = [ordered]@{ Contain = @($Roadmap['Contain']).Count; Standardize = @($Roadmap['Standardize']).Count; Automate = @($Roadmap['Automate']).Count; Optimize = @($Roadmap['Optimize']).Count }
    }
}

# ------------------------------------------------------------------ report model: run history and tenant configuration drift
# At the end of each run the script looks next to the output folder for earlier runs of the same tenant and combines their statistics with this run's.
# Every run, earlier or current, is reduced to the same snapshot (score, counts, KPIs, findings, environments, agents and a few configuration tables),
# and the snapshots are compared in pairs. Earlier runs are only read. A folder that cannot be read, belongs to another tenant or was made with -Redact
# (its pseudonyms change from run to run, so names cannot be compared) is left out and listed in the notes.

# Configuration tables compared row by row. Id and Title (a regular expression) pick the findings whose evidence is the table, and Key names the columns that identify a row.
$DriftTables = @(
    @{ Label = 'Tenant setting'; Id = '2.3'; Title = '^Tenant settings snapshot$'; Key = @('Setting') }
    @{ Label = 'Data policy'; Id = '4.1'; Title = '^Data policy inventory$'; Key = @('Policy') }
    @{ Label = 'Admin role member'; Id = '2.1'; Title = ': active members$'; Key = @('Role', 'User') }
    @{ Label = 'Conditional Access policy'; Id = '5.1'; Title = '^Conditional Access requires MFA'; Key = @('Policy') }
    @{ Label = 'Cross-tenant connection'; Id = '2.5'; Title = '^Cross-tenant connections observed$'; Key = @('Direction', 'TenantId') }
    @{ Label = 'Environment group'; Id = '3.7'; Title = '^Environment groups$'; Key = @('Id') }
    @{ Label = 'Environment setting'; Id = '11.8'; Title = '^Connected agents and code interpreter settings$'; Key = @('Id') }
    @{ Label = 'Environment security setting'; Id = '6.6'; Title = '.'; Key = @('Environment') }
    @{ Label = 'Guest access setting'; Id = '5.7'; Title = '^Guest access to Dataverse'; Key = @('Environment') }
    @{ Label = 'Sharing limit'; Id = '7.1'; Title = '^Sharing limits on the default environment'; Key = @('Environment') }
    @{ Label = 'Sharing limit'; Id = '9.4'; Title = '^Agent sharing limits'; Key = @('Environment') }
    @{ Label = 'Solution checker setting'; Id = '7.6'; Title = '^Solution checker enforcement'; Key = @('Environment') }
)

# The columns of environment-profile.csv and agent-risk-register.csv. The exports and the in-memory copy of this run (used for drift) both use these lists, so they always match.
$EnvProfileColumns = @('Environment', 'Type', 'Managed', 'Group', 'SecurityGroup', 'Geo', 'Retention', 'State', 'Apps', 'Flows', 'Agents', 'Sites', 'ConversationAudit', 'DataverseAudit', 'SystemAdmins', 'RiskScore', 'Rating', 'Flags', 'EnvironmentId')
$AgentRiskColumns = @('Agent', 'Environment', 'Owner', 'Authentication', 'Channels', 'Published', 'RiskScore', 'Rating', 'Signals', 'Credits30d', 'OwnerId', 'AgentId', 'EnvironmentId')

# Environments and agents come from the CSV exports, matched on their ID. Config lists the columns that count as configuration.
$DriftEntities = @(
    @{ Kind = 'Environment'; Member = 'Envs'; Key = 'EnvironmentId'; Name = 'Environment'; Summary = @('Type', 'Managed', 'Rating')
        Config = @('Environment', 'Type', 'Managed', 'Group', 'SecurityGroup', 'Geo', 'Retention', 'State', 'ConversationAudit', 'DataverseAudit', 'SystemAdmins', 'Rating') }
    @{ Kind = 'Agent'; Member = 'Agents'; Key = 'AgentId'; Name = 'Agent'; Summary = @('Environment', 'Authentication', 'Rating')
        Config = @('Agent', 'Environment', 'Owner', 'Authentication', 'Channels', 'Published', 'Rating') }
)

function ConvertTo-UtcDate {
    param($Value)
    if ($null -eq $Value -or "$Value" -eq '') { return $null }
    if ($Value -is [datetime]) { return $(if ($Value.Kind -eq [DateTimeKind]::Unspecified) { [datetime]::SpecifyKind($Value, [DateTimeKind]::Utc) } else { $Value.ToUniversalTime() }) }
    $o = [datetimeoffset]::MinValue
    if ([datetimeoffset]::TryParse([string]$Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$o)) { return $o.UtcDateTime }
    return $null
}

function Format-RunDate {
    param($When, [switch]$DateOnly)
    if ($null -eq $When) { return '' }
    $fmt = if ($DateOnly) { 'yyyy-MM-dd' } else { "yyyy-MM-dd HH:mm 'UTC'" }
    return ([datetime]$When).ToString($fmt, [System.Globalization.CultureInfo]::InvariantCulture)
}

# One label per run for chart and table headings: the date, plus the time when two runs fall on the same day, plus a counter if even that is not unique.
function Get-RunLabel {
    param($Runs)
    $items = @($Runs)
    $dates = @($items | ForEach-Object { Format-RunDate $_.When -DateOnly })
    $labels = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $items.Count; $i++) {
        $l = $dates[$i]
        if (@($dates | Where-Object { $_ -eq $dates[$i] }).Count -gt 1) { $l = ([datetime]$items[$i].When).ToString('yyyy-MM-dd HH:mm', [System.Globalization.CultureInfo]::InvariantCulture) }
        $base = $l
        $n = 1
        while ($labels.Contains($l)) { $n++; $l = "$base ($n)" }
        [void]$labels.Add($l)
    }
    return $labels.ToArray()
}

# Round trip rows through the CSV writer and reader, so rows kept in memory look exactly like the same rows read back from an earlier run's files.
function ConvertTo-CsvRowSet {
    param($Rows)
    $items = @($Rows | Where-Object { $null -ne $_ })
    if ($items.Count -eq 0) { return @() }
    $safe = foreach ($r in $items) {
        $o = [ordered]@{}
        foreach ($p in $r.PSObject.Properties) { $o[$p.Name] = ConvertTo-SafeCsvCell $p.Value }
        [pscustomobject]$o
    }
    $csvParam = if ($PSVersionTable.PSVersion.Major -lt 6) { @{ NoTypeInformation = $true } } else { @{} }
    return @(@($safe | ConvertTo-Csv @csvParam) | ConvertFrom-Csv)
}

# Evidence rows as Save-Evidence writes them (lists joined with a semicolon), then round tripped like any other CSV.
function ConvertTo-EvidenceRowSet {
    param($Rows)
    $flat = foreach ($r in @($Rows)) {
        if ($null -eq $r -or $r -is [string] -or $r -is [ValueType]) { continue }
        $o = [ordered]@{}
        foreach ($p in $r.PSObject.Properties) { $o[$p.Name] = if ($p.Value -is [System.Collections.IEnumerable] -and $p.Value -isnot [string]) { (@($p.Value) -join '; ') } else { $p.Value } }
        [pscustomobject]$o
    }
    return @(ConvertTo-CsvRowSet $flat)
}

function Read-EvidenceCsv {
    param([string]$Dir, [string]$Relative)
    if (-not $Relative) { return @() }
    try {
        $root = [System.IO.Path]::GetFullPath($Dir).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
        $full = [System.IO.Path]::GetFullPath((Join-Path $Dir $Relative))
        if (-not $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $full -PathType Leaf)) { return @() }
        return @(Import-Csv -LiteralPath $full -Encoding UTF8)
    }
    catch { Write-Verbose "Evidence file $Relative could not be read: $($_.Exception.Message)"; return @() }
}

# The configuration tables of one run, keyed by table label, finding ID and finding title. A finding that could not be read (Not verified) has no table, so it is never compared.
# -Memory reads this run's evidence from the findings; otherwise it reads the evidence files of an earlier run folder.
function Get-RunTableSet {
    param($Findings, [string]$Dir = '', [switch]$Memory)
    $set = @{}
    foreach ($f in @($Findings)) {
        if ([string]$f.Status -eq 'Unavailable') { continue }
        foreach ($spec in $DriftTables) {
            if ([string]$f.Id -ne $spec.Id -or [string]$f.Title -notmatch $spec.Title) { continue }
            $rows = if ($Memory) { @(ConvertTo-EvidenceRowSet $f.Evidence) } else { @(Read-EvidenceCsv -Dir $Dir -Relative ([string](Get-Prop $f 'EvidenceFile' ''))) }
            $set["$($spec.Label)|$($f.Id)|$($f.Title)"] = [pscustomobject]@{ Spec = $spec; Id = [string]$f.Id; Title = [string]$f.Title; Rows = $rows }
            break
        }
    }
    return $set
}

# What a run covered, so a change that comes from a different scope is not mistaken for drift.
function Get-ScopeText {
    param($Flags, [string]$Method)
    $parts = New-Object System.Collections.ArrayList
    if ($Method -eq 'Token') { [void]$parts.Add('AuthMethod Token') }
    foreach ($n in @('SkipLegacyApis', 'SkipEntra', 'SkipM365Copilot', 'SkipDataverse', 'SkipDeepScan', 'SkipUsage')) { if ($Flags[$n]) { [void]$parts.Add($n) } }
    if ($parts.Count -eq 0) { return 'Full' }
    return ($parts -join ', ')
}

# The few finding fields the history needs (no detail or recommendation text), from a finding in memory or a row of findings.json.
function ConvertTo-SlimFinding {
    param($F)
    return [pscustomobject]@{
        Key = [string]$F.Key; Id = [string]$F.Id; Topic = [int](Get-Prop $F 'Topic' 0); Title = [string]$F.Title; Status = [string]$F.Status; Severity = [string]$F.Severity
        Value = [string](Get-Prop $F 'Value' ''); RollupKey = [string](Get-Prop $F 'RollupKey' ''); EvidenceFile = [string](Get-Prop $F 'EvidenceFile' '')
    }
}

function ConvertTo-RunSnapshot {
    param([string]$Name, $When, [string]$Version, [string]$Tenant, [string]$Customer, [bool]$Redacted, $Findings, $Kpis, $ApiTotal, $ApiOk, [string]$Scope, $Envs, $Agents, $Tables, [bool]$IsCurrent)
    $rows = @($Findings)
    $overall = Get-OverallStats -Findings $rows
    $entries = @(Get-ActionList -Findings $rows)
    $areaScore = @{}
    foreach ($t in 1..18) { $areaScore[$t] = Get-MaturityScore @($rows | Where-Object { $_.Topic -eq $t }) }
    return [pscustomobject]@{
        Name = $Name; When = $When; Version = $Version; Tenant = $Tenant; Customer = $Customer; Redacted = $Redacted; IsCurrent = $IsCurrent
        Score = $overall.Score; Band = $overall.Band.Name; BandKey = $overall.Band.Key; Rated = $overall.Rated; Provisional = $overall.Provisional
        Counts = $overall.Counts; Total = $overall.Total; Fix = (Get-FixSummary -Entries $entries -Rated ([bool]$overall.Rated)); AreaScore = $areaScore
        Kpis = $Kpis; ApiTotal = [int]$ApiTotal; ApiOk = [int]$ApiOk; Scope = $Scope
        Findings = $rows; Envs = $Envs; Agents = $Agents; Tables = $Tables
    }
}

# The folder that holds the runs to compare: -HistoryPath, otherwise the folder that contains this run's output folder.
function Get-HistoryRoot {
    param([string]$Dir)
    $sess = $ExecutionContext.SessionState.Path
    $path = $script:HistoryFolder
    if (-not $path) { $path = Split-Path -Parent ($sess.GetUnresolvedProviderPathFromPSPath($Dir).TrimEnd('\', '/')) }
    if (-not $path) { return '' }
    $full = $sess.GetUnresolvedProviderPathFromPSPath($path)
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { return '' }
    return $full
}

# Every folder under the history folder that has a run-summary.json, except this run's own folder. Only the summary is read here.
function Get-RunCandidate {
    param([string]$Root, [string]$CurrentDir)
    $cur = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($CurrentDir).TrimEnd('\', '/')
    $out = New-Object System.Collections.ArrayList
    foreach ($d in @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue)) {
        if ($d.FullName.TrimEnd('\', '/') -ieq $cur) { continue }
        $file = Join-Path $d.FullName 'run-summary.json'
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
        $c = [pscustomobject]@{ Dir = $d.FullName; Name = $d.Name; Summary = $null; When = $null; Tenant = ''; Redacted = $false; Problem = '' }
        try {
            $s = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
            # A run summary always carries its scores and counts; anything else with this file name is not a review run.
            if ($null -eq $s -or ($null -eq (Get-Prop $s 'Scores') -and $null -eq (Get-Prop $s 'Counts'))) { continue }
            $c.Summary = $s
            $c.When = ConvertTo-UtcDate (Get-Prop $s 'GeneratedAt' $null)
            if ($null -eq $c.When) { $c.When = (Get-Item -LiteralPath $file).LastWriteTimeUtc }
            $c.Tenant = [string](Get-Prop $s 'Tenant' '')
            $c.Redacted = [bool](Get-Prop $s 'Redacted' $false)
        }
        catch { $c.Problem = 'run-summary.json could not be read' }
        [void]$out.Add($c)
    }
    return $out.ToArray()
}

# Reads the rest of one earlier run (findings, environment and agent exports, configuration tables) and returns its snapshot, or the reason it cannot be used.
function Read-RunSnapshot {
    param($Candidate)
    $dir = [string]$Candidate.Dir
    $file = Join-Path $dir 'findings.json'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return [pscustomobject]@{ Snapshot = $null; Problem = 'findings.json is missing' } }
    $rows = New-Object System.Collections.ArrayList
    try {
        # foreach unrolls the array that Windows PowerShell 5.1 returns as a single object; @() alone does not.
        foreach ($x in (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json)) { if ($null -ne $x) { [void]$rows.Add((ConvertTo-SlimFinding $x)) } }
    }
    catch { return [pscustomobject]@{ Snapshot = $null; Problem = "findings.json could not be read: $($_.Exception.Message)" } }
    if ($rows.Count -eq 0) { return [pscustomobject]@{ Snapshot = $null; Problem = 'findings.json has no findings' } }
    $csv = @{}
    foreach ($n in @('environment-profile', 'agent-risk-register')) {
        $csv[$n] = $null
        $path = Join-Path $dir "$n.csv"
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            try { $csv[$n] = @(Import-Csv -LiteralPath $path -Encoding UTF8) } catch { Write-Verbose "$n.csv in $($Candidate.Name) could not be read: $($_.Exception.Message)" }
        }
    }
    $s = $Candidate.Summary
    $kpis = [ordered]@{}
    $k = Get-Prop $s 'Kpis' $null
    if ($k) { foreach ($p in $k.PSObject.Properties) { $kpis[$p.Name] = $p.Value } }
    $par = Get-Prop $s 'Parameters' $null
    $flags = @{}
    foreach ($n in @('SkipLegacyApis', 'SkipEntra', 'SkipM365Copilot', 'SkipDataverse', 'SkipDeepScan', 'SkipUsage')) { $flags[$n] = [bool](Get-Prop $par $n $false) }
    $snap = ConvertTo-RunSnapshot -Name $Candidate.Name -When $Candidate.When -Version ([string](Get-Prop $s 'ScriptVersion' '')) -Tenant $Candidate.Tenant -Customer ([string](Get-Prop $s 'Customer' '')) -Redacted $false `
        -Findings $rows.ToArray() -Kpis $kpis -ApiTotal (Get-Prop $s 'Api.Total' 0) -ApiOk (Get-Prop $s 'Api.Ok' 0) -Scope (Get-ScopeText $flags ([string](Get-Prop $par 'AuthMethod' ''))) `
        -Envs $csv['environment-profile'] -Agents $csv['agent-risk-register'] -Tables (Get-RunTableSet -Findings $rows.ToArray() -Dir $dir) -IsCurrent $false
    return [pscustomobject]@{ Snapshot = $snap; Problem = '' }
}

# In -Redact mode the names in earlier runs must be registered before anything is written, so the drift pages replace them like every other name.
function Register-HistoryRedaction {
    param($Runs)
    foreach ($r in @($Runs)) {
        foreach ($row in @($r.Envs)) { Register-RedactionRow $row }
        foreach ($row in @($r.Agents)) { Register-RedactionRow $row }
        foreach ($t in @($r.Tables.Values)) { foreach ($row in @($t.Rows)) { Register-RedactionRow $row } }
        foreach ($f in @($r.Findings)) {
            Register-RedactionPattern ([string]$f.Title)
            Register-RedactionPattern ([string]$f.Value)
            if ($f.Id -eq '4.3' -and [string]$f.Title -match '^Default group for new connectors: (.+)$') { [void](Add-RedactionValue $Matches[1] 'Policy') }
        }
    }
}

function Add-DriftEvent {
    param($List, $Pair, [string]$Kind, [string]$Id = '', [string]$Item, [string]$Change, [string]$Direction = 'neutral', [string]$Severity = '', [string]$Before = '', [string]$After = '')
    [void]$List.Add([pscustomobject]@{
            Index = $Pair.Index; Run = $Pair.To.When; Since = $Pair.From.When; Kind = $Kind; Id = $Id; Item = $Item; Change = $Change; Direction = $Direction; Severity = $Severity
            Before = $Before; After = $After
        })
}

# Dates, times and "N days from today" change on every run without the tenant changing, so they are masked before two values are compared.
function ConvertTo-StableValue {
    param([string]$Text)
    $t = [regex]::Replace([string]$Text, '\d{4}-\d{2}-\d{2}([T ]\d{2}:\d{2}(:\d{2})?)?( ?UTC|Z)?', '<date>')
    $t = [regex]::Replace($t, '(passed )?\d+ days? (from today|ago)', '<days>')
    return ([regex]::Replace($t, '\s+', ' ')).Trim()
}

# Free text from an earlier run can name things that no longer exist, so in -Redact mode it is not shown (only text that comes from this run is).
function Get-DriftText {
    param([string]$Text, [bool]$FromThisRun)
    if ($script:Redaction.Active -and -not $FromThisRun) { return '(not shown in redacted output)' }
    return (Get-ShortText $Text 220)
}

# Controls (findings) matched on ID and title. Pass, Warning and Fail are compared; Info and Not verified are not scores, so a move between them is reported as a coverage change.
function Compare-FindingSet {
    param($Pair, $List)
    $from = @{}; foreach ($f in @($Pair.From.Findings)) { $from["$($f.Id)|$($f.Title)"] = $f }
    $to = @{}; foreach ($f in @($Pair.To.Findings)) { $to["$($f.Id)|$($f.Title)"] = $f }
    $open = @('Fail', 'Warning')
    $rank = @{ Fail = 0; Warning = 1; Pass = 2 }
    foreach ($k in @($to.Keys | Sort-Object)) {
        $t = $to[$k]
        $item = "$($t.Id) $($t.Title)"
        $ts = [string]$t.Status
        if (-not $from.ContainsKey($k)) {
            if ($ts -in $open) { Add-DriftEvent -List $List -Pair $Pair -Kind 'Control' -Id $t.Id -Item $item -Change 'New problem' -Direction 'worse' -Severity $t.Severity -After $ts }
            continue
        }
        $f = $from[$k]
        $fs = [string]$f.Status
        if ($fs -eq $ts) {
            # Usage lists and the KPI summary change with use rather than with configuration, so their wording is not compared.
            if ($t.Topic -eq 18 -or $t.Id -eq '14.8') { continue }
            $a = ConvertTo-StableValue $f.Value
            $b = ConvertTo-StableValue $t.Value
            if ($a -ne $b -and ($a -or $b)) {
                Add-DriftEvent -List $List -Pair $Pair -Kind 'Control' -Id $t.Id -Item $item -Change 'Value changed' -Severity $t.Severity -Before (Get-DriftText $f.Value $false) -After (Get-DriftText $t.Value $Pair.To.IsCurrent)
            }
            continue
        }
        if ($ts -eq 'Accepted') { Add-DriftEvent -List $List -Pair $Pair -Kind 'Control' -Id $t.Id -Item $item -Change 'Risk accepted' -Severity $t.Severity -Before $fs -After $ts; continue }
        if ($fs -eq 'Accepted') {
            if ($ts -in $open) { Add-DriftEvent -List $List -Pair $Pair -Kind 'Control' -Id $t.Id -Item $item -Change 'Acceptance lapsed' -Direction 'worse' -Severity $t.Severity -Before $fs -After $ts }
            elseif ($ts -eq 'Pass') { Add-DriftEvent -List $List -Pair $Pair -Kind 'Control' -Id $t.Id -Item $item -Change 'Resolved' -Direction 'better' -Severity $t.Severity -Before $fs -After $ts }
            continue
        }
        if ($ts -eq 'Unavailable') { Add-DriftEvent -List $List -Pair $Pair -Kind 'Coverage' -Id $t.Id -Item $item -Change 'Not verified now' -Severity $t.Severity -Before $fs -After $ts; continue }
        if ($fs -eq 'Unavailable') {
            if ($ts -in $open) { Add-DriftEvent -List $List -Pair $Pair -Kind 'Control' -Id $t.Id -Item $item -Change 'New problem' -Direction 'worse' -Severity $t.Severity -Before 'Not verified' -After $ts }
            else { Add-DriftEvent -List $List -Pair $Pair -Kind 'Coverage' -Id $t.Id -Item $item -Change 'Verified now' -Severity $t.Severity -Before $fs -After $ts }
            continue
        }
        if ($ts -in $open -and $fs -in $open) {
            if ($rank[$ts] -lt $rank[$fs]) { Add-DriftEvent -List $List -Pair $Pair -Kind 'Control' -Id $t.Id -Item $item -Change 'Got worse' -Direction 'worse' -Severity $t.Severity -Before $fs -After $ts }
            else { Add-DriftEvent -List $List -Pair $Pair -Kind 'Control' -Id $t.Id -Item $item -Change 'Improved' -Direction 'better' -Severity $t.Severity -Before $fs -After $ts }
        }
        elseif ($ts -in $open) { Add-DriftEvent -List $List -Pair $Pair -Kind 'Control' -Id $t.Id -Item $item -Change 'Got worse' -Direction 'worse' -Severity $t.Severity -Before $fs -After $ts }
        elseif ($fs -in $open) {
            $change = if ($ts -eq 'Pass') { 'Resolved' } else { 'Improved' }
            Add-DriftEvent -List $List -Pair $Pair -Kind 'Control' -Id $t.Id -Item $item -Change $change -Direction 'better' -Severity $t.Severity -Before $fs -After $ts
        }
    }
    foreach ($k in @($from.Keys | Sort-Object)) {
        if ($to.ContainsKey($k) -or $from[$k].Status -notin $open) { continue }
        $f = $from[$k]
        Add-DriftEvent -List $List -Pair $Pair -Kind 'Coverage' -Id $f.Id -Item "$($f.Id) $($f.Title)" -Change 'No longer reported' -Severity $f.Severity -Before ([string]$f.Status) -After 'not reported'
    }
}

function Get-RowKey {
    param($Row, [string[]]$Columns)
    return (@($Columns | ForEach-Object { [string]$Row.$_ }) -join '|').ToLowerInvariant()
}

function ConvertTo-FriendlyName {
    param([string]$Name)
    $t = [regex]::Replace($Name, '(?<=[a-z0-9])(?=[A-Z])', ' ').ToLower()
    if ($t.Length -eq 0) { return $t }
    return $t.Substring(0, 1).ToUpper() + $t.Substring(1)
}

# "Column = value" pairs; a table with a single value column (setting and value) shows just the value.
function Format-RowText {
    param($Row, [string[]]$Columns, [bool]$Bare)
    if ($Bare -and $Columns.Count -eq 1) { return [string]$Row.($Columns[0]) }
    return (@($Columns | ForEach-Object { "$(ConvertTo-FriendlyName $_) = $($Row.$_)" }) -join '; ')
}

# Rows of the configuration tables: added, removed and changed rows, matched on the table's key columns.
function Compare-TableSet {
    param($Pair, $List)
    foreach ($tk in @($Pair.To.Tables.Keys | Sort-Object)) {
        if (-not $Pair.From.Tables.ContainsKey($tk)) { continue }
        $a = $Pair.From.Tables[$tk]
        $b = $Pair.To.Tables[$tk]
        $keyCols = @($b.Spec.Key)
        $oldRows = @($a.Rows)
        $newRows = @($b.Rows)
        $probe = @(@($oldRows) + @($newRows) | Select-Object -First 1)
        # Nothing to compare when neither run has rows; a table whose rows lack the key columns comes from a script version with another layout.
        if ($probe.Count -eq 0) { continue }
        $names = @($probe[0].PSObject.Properties.Name)
        if (@($keyCols | Where-Object { $names -notcontains $_ }).Count -gt 0) { continue }
        $old = @{}; foreach ($r in $oldRows) { $key = Get-RowKey $r $keyCols; if (-not $old.ContainsKey($key)) { $old[$key] = $r } }
        $new = @{}; foreach ($r in $newRows) { $key = Get-RowKey $r $keyCols; if (-not $new.ContainsKey($key)) { $new[$key] = $r } }
        $label = [string]$b.Spec.Label
        $id = [string]$b.Id
        foreach ($key in @($new.Keys | Sort-Object)) {
            $n = $new[$key]
            $item = (@($keyCols | ForEach-Object { [string]$n.$_ }) -join ' / ')
            $others = @($n.PSObject.Properties.Name | Where-Object { $keyCols -notcontains $_ })
            if (-not $old.ContainsKey($key)) {
                $text = Get-DriftText (Format-RowText $n $others ($others.Count -eq 1)) $Pair.To.IsCurrent
                Add-DriftEvent -List $List -Pair $Pair -Kind $label -Id $id -Item $item -Change 'Added' -After $text
                continue
            }
            $o = $old[$key]
            $shared = @($others | Where-Object { $o.PSObject.Properties.Name -contains $_ })
            $changed = @($shared | Where-Object { [string]$o.$_ -ne [string]$n.$_ })
            if ($changed.Count -eq 0) { continue }
            $before = Get-DriftText (Format-RowText $o $changed ($others.Count -eq 1)) $false
            $after = Get-DriftText (Format-RowText $n $changed ($others.Count -eq 1)) $Pair.To.IsCurrent
            Add-DriftEvent -List $List -Pair $Pair -Kind $label -Id $id -Item $item -Change 'Changed' -Before $before -After $after
        }
        foreach ($key in @($old.Keys | Sort-Object)) {
            if ($new.ContainsKey($key)) { continue }
            $o = $old[$key]
            $item = (@($keyCols | ForEach-Object { [string]$o.$_ }) -join ' / ')
            $others = @($o.PSObject.Properties.Name | Where-Object { $keyCols -notcontains $_ })
            Add-DriftEvent -List $List -Pair $Pair -Kind $label -Id $id -Item $item -Change 'Removed' -Before (Get-DriftText (Format-RowText $o $others ($others.Count -eq 1)) $false)
        }
    }
}

# Environments and agents: added, removed and changed, matched on their ID. Whether a change is better or worse follows the change in their risk score.
function Compare-EntitySet {
    param($Pair, $List, $Spec)
    $old = $Pair.From.($Spec.Member)
    $new = $Pair.To.($Spec.Member)
    # A run with no export (an older script version, or nothing was found) cannot be compared, and a list that is empty on one side only is a coverage change, not drift.
    if ($null -eq $old -or $null -eq $new) { return }
    $old = @($old); $new = @($new)
    if ($old.Count -eq 0 -or $new.Count -eq 0) { return }
    $keyOf = { param($r) $k = ([string]$r.($Spec.Key)).ToLower(); if ($k) { $k } else { ([string]$r.($Spec.Name)).ToLower() } }
    $om = @{}; foreach ($r in $old) { $om[(& $keyOf $r)] = $r }
    $nm = @{}; foreach ($r in $new) { $nm[(& $keyOf $r)] = $r }
    $summary = { param($r) (@($Spec.Summary | Where-Object { $r.PSObject.Properties.Name -contains $_ } | ForEach-Object { "$(ConvertTo-FriendlyName $_) = $($r.$_)" }) -join '; ') }
    foreach ($key in @($nm.Keys | Sort-Object)) {
        $n = $nm[$key]
        $name = [string]$n.($Spec.Name)
        if (-not $om.ContainsKey($key)) {
            Add-DriftEvent -List $List -Pair $Pair -Kind $Spec.Kind -Item $name -Change 'Added' -Severity ([string](Get-Prop $n 'Rating' '')) -After (& $summary $n)
            continue
        }
        $o = $om[$key]
        $changed = @($Spec.Config | Where-Object { $o.PSObject.Properties.Name -contains $_ -and $n.PSObject.Properties.Name -contains $_ -and [string]$o.$_ -ne [string]$n.$_ })
        if ($changed.Count -eq 0) { continue }
        $a = 0.0; $b = 0.0
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $dir = 'neutral'
        if ([double]::TryParse([string](Get-Prop $o 'RiskScore' ''), [System.Globalization.NumberStyles]::Float, $inv, [ref]$a) -and [double]::TryParse([string](Get-Prop $n 'RiskScore' ''), [System.Globalization.NumberStyles]::Float, $inv, [ref]$b)) {
            if ($b -gt $a) { $dir = 'worse' } elseif ($b -lt $a) { $dir = 'better' }
        }
        $before = (@($changed | ForEach-Object { "$(ConvertTo-FriendlyName $_) = $($o.$_)" }) -join '; ')
        $after = (@($changed | ForEach-Object { "$(ConvertTo-FriendlyName $_) = $($n.$_)" }) -join '; ')
        Add-DriftEvent -List $List -Pair $Pair -Kind $Spec.Kind -Item $name -Change 'Changed' -Direction $dir -Severity ([string](Get-Prop $n 'Rating' '')) -Before $before -After $after
    }
    foreach ($key in @($om.Keys | Sort-Object)) {
        if ($nm.ContainsKey($key)) { continue }
        $o = $om[$key]
        Add-DriftEvent -List $List -Pair $Pair -Kind $Spec.Kind -Item ([string]$o.($Spec.Name)) -Change 'Removed' -Severity ([string](Get-Prop $o 'Rating' '')) -Before (& $summary $o)
    }
}

# A control that was fixed and then slipped back (Pass, Warning and Fail results only; Info and Not verified do not count).
function Get-RecurringControl {
    param($Runs)
    $rank = @{ Fail = 0; Warning = 1; Pass = 2 }
    $seq = @{}
    $meta = @{}
    foreach ($r in @($Runs)) {
        foreach ($f in @($r.Findings)) {
            $st = [string]$f.Status
            if (-not $rank.ContainsKey($st)) { continue }
            $k = "$($f.Id)|$($f.Title)"
            if (-not $seq.ContainsKey($k)) { $seq[$k] = New-Object System.Collections.ArrayList }
            [void]$seq[$k].Add($st)
            $meta[$k] = $f
        }
    }
    $out = New-Object System.Collections.ArrayList
    foreach ($k in @($seq.Keys | Sort-Object)) {
        $s = @($seq[$k])
        if ($s.Count -lt 3) { continue }
        $improved = $false; $slipped = 0
        $trail = New-Object System.Collections.ArrayList
        [void]$trail.Add($s[0])
        for ($i = 1; $i -lt $s.Count; $i++) {
            if ($rank[$s[$i]] -gt $rank[$s[$i - 1]]) { $improved = $true }
            elseif ($rank[$s[$i]] -lt $rank[$s[$i - 1]] -and $improved) { $slipped++ }
            if ($s[$i] -ne $s[$i - 1]) { [void]$trail.Add($s[$i]) }
        }
        if ($slipped -eq 0) { continue }
        $m = $meta[$k]
        [void]$out.Add([pscustomobject]@{ Id = [string]$m.Id; Control = [string]$m.Title; Severity = [string]$m.Severity; SlippedBack = $slipped; Trail = ($trail -join ' > '); Latest = [string]$s[-1] })
    }
    return @($out | Sort-Object @{ Expression = 'SlippedBack'; Descending = $true }, @{ Expression = { $SeverityOrder.IndexOf($_.Severity) } }, Id)
}

# Earlier runs plus this one, compared in pairs. Returns the model behind drift-report.html; Used is 0 when there is nothing to compare.
function Get-DriftModel {
    param([string]$Dir, $Current)
    $model = [pscustomobject]@{
        Root = ''; Looked = 0; Used = 0; Skipped = @(); Runs = @($Current); Current = $Current; Previous = $null; First = $null
        Events = @(); Latest = @(); History = @(); Kpis = @(); Areas = @(); Recurring = @(); Tables = @(); Notes = @()
    }
    $root = Get-HistoryRoot -Dir $Dir
    $model.Root = $root
    if (-not $root) { return $model }
    $skipped = New-Object System.Collections.ArrayList
    $kept = New-Object System.Collections.ArrayList
    foreach ($c in @(Get-RunCandidate -Root $root -CurrentDir $Dir)) {
        $model.Looked++
        $why = ''
        if ($c.Problem) { $why = $c.Problem }
        elseif ($c.Redacted) { $why = 'Made with -Redact: its pseudonyms change from run to run, so names cannot be compared' }
        elseif (-not $Current.Tenant -or $c.Tenant -ine $Current.Tenant) { $why = 'A different tenant, or no tenant recorded' }
        elseif ($c.When -gt $Current.When) { $why = 'Dated after this run' }
        if ($why) { [void]$skipped.Add([pscustomobject]@{ Folder = $c.Name; Reason = $why }); continue }
        [void]$kept.Add($c)
    }
    $sorted = @($kept | Sort-Object When -Descending)
    foreach ($c in @($sorted | Select-Object -Skip $script:HistoryRunLimit)) { [void]$skipped.Add([pscustomobject]@{ Folder = $c.Name; Reason = "Older than the $($script:HistoryRunLimit) most recent runs (-MaxHistoryRuns)" }) }
    $snaps = New-Object System.Collections.ArrayList
    foreach ($c in @($sorted | Select-Object -First $script:HistoryRunLimit)) {
        $r = Read-RunSnapshot -Candidate $c
        if ($r.Snapshot) { [void]$snaps.Add($r.Snapshot) } else { [void]$skipped.Add([pscustomobject]@{ Folder = $c.Name; Reason = $r.Problem }) }
    }
    $model.Skipped = @($skipped)
    $prior = @($snaps | Sort-Object When)
    $model.Used = $prior.Count
    if ($prior.Count -eq 0) { return $model }
    if ($script:Redaction.Active) { Register-HistoryRedaction $prior }

    $runs = @($prior) + @($Current)
    $model.Runs = $runs
    $model.First = $runs[0]
    $model.Previous = $runs[$runs.Count - 2]
    $events = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $runs.Count - 1; $i++) {
        $pair = [pscustomobject]@{ Index = ($i + 1); From = $runs[$i]; To = $runs[$i + 1] }
        Compare-FindingSet -Pair $pair -List $events
        Compare-TableSet -Pair $pair -List $events
        foreach ($spec in $DriftEntities) { Compare-EntitySet -Pair $pair -List $events -Spec $spec }
    }
    $model.Events = $events.ToArray()
    $model.Latest = @($events | Where-Object { $_.Index -eq ($runs.Count - 1) })
    $model.Recurring = @(Get-RecurringControl -Runs $runs)

    $model.History = @($runs | ForEach-Object {
            [pscustomobject][ordered]@{
                Run = (Format-RunDate $_.When); Folder = $(if ($script:Redaction.Active) { '' } else { $_.Name }); ScriptVersion = $_.Version
                Maturity = $_.Score; Band = $_.Band; RiskLevel = $_.Fix.Level; UrgentFixes = $_.Fix.Urgent; HighRiskFixes = $_.Fix.High; RecommendedFixes = $_.Fix.Fixes
                Findings = $_.Total; Fail = $_.Counts.Fail; Warning = $_.Counts.Warning; Pass = $_.Counts.Pass; Info = $_.Counts.Info; NotVerified = $_.Counts.Unavailable; Accepted = $_.Counts.Accepted
                ApiCalls = $_.ApiTotal; ApiCallsSucceeded = $(if ($_.ApiTotal -gt 0) { [int][math]::Round(100 * $_.ApiOk / $_.ApiTotal, 0) } else { $null }); Scope = $_.Scope; ThisRun = $(if ($_.IsCurrent) { 'Yes' } else { '' })
            }
        })

    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $kpiNames = New-Object System.Collections.ArrayList
    foreach ($r in @(@($Current) + @($prior | Sort-Object When -Descending))) { foreach ($n in $r.Kpis.Keys) { if (-not $kpiNames.Contains([string]$n)) { [void]$kpiNames.Add([string]$n) } } }
    $model.Kpis = @(foreach ($n in $kpiNames) {
            $vals = @($runs | ForEach-Object { if ($_.Kpis.Contains($n)) { $_.Kpis[$n] } else { $null } })
            $now = $vals[$vals.Count - 1]
            $was = $vals[$vals.Count - 2]
            $change = ''
            $cls = ''
            $x = 0.0; $y = 0.0
            if ($null -ne $now -and $null -ne $was -and [double]::TryParse([string]$was, [System.Globalization.NumberStyles]::Float, $inv, [ref]$x) -and [double]::TryParse([string]$now, [System.Globalization.NumberStyles]::Float, $inv, [ref]$y)) {
                $delta = [math]::Round($y - $x, 1)
                if ($delta -ne 0) {
                    $change = $(if ($delta -gt 0) { '+' } else { '' }) + $delta.ToString($inv)
                    $good = Get-KpiGoodDirection $n
                    $cls = if (-not $good) { 'neutral' } elseif (($good -eq 'down') -eq ($delta -lt 0)) { 'good' } else { 'bad' }
                }
            }
            [pscustomobject]@{ Metric = $n; Values = $vals; Now = $now; Was = $was; Change = $change; Class = $cls }
        })
    $model.Areas = @(foreach ($t in 1..18) {
            $vals = @($runs | ForEach-Object { $_.AreaScore[$t] })
            $now = $vals[$vals.Count - 1]
            $was = $vals[$vals.Count - 2]
            $first = $vals[0]
            [pscustomobject]@{
                Topic = $t; Name = $TopicNames[$t]; Values = $vals; Now = $now; Was = $was
                Change = $(if ($null -ne $now -and $null -ne $was) { [int]$now - [int]$was } else { $null }); SinceFirst = $(if ($null -ne $now -and $null -ne $first) { [int]$now - [int]$first } else { $null })
            }
        })

    # Which configuration tables could be compared with the previous run (a table needs a result in both runs).
    $model.Tables = @(foreach ($label in @($DriftTables | ForEach-Object { $_.Label } | Select-Object -Unique)) {
            $keys = @($Current.Tables.Keys | Where-Object { $_ -like "$label|*" -and $model.Previous.Tables.ContainsKey($_) })
            $rowsNow = 0; foreach ($k in $keys) { $rowsNow += @($Current.Tables[$k].Rows).Count }
            [pscustomobject]@{ Table = $label; Compared = $keys.Count; Rows = $rowsNow; Changes = @($model.Latest | Where-Object { $_.Kind -eq $label }).Count }
        })

    $notes = New-Object System.Collections.ArrayList
    $versions = @($runs | ForEach-Object { $_.Version } | Where-Object { $_ } | Select-Object -Unique)
    if ($versions.Count -gt 1) { [void]$notes.Add("The runs come from different script versions ($($versions -join ', ')). A check that was added, renamed or removed between versions shows up as a new problem or as no longer reported.") }
    $scopes = @($runs | ForEach-Object { $_.Scope } | Select-Object -Unique)
    if ($model.Previous.Scope -ne $Current.Scope) { [void]$notes.Add("This run and the previous run covered a different scope ($($Current.Scope) now, $($model.Previous.Scope) before), so a change in what could be verified is not drift.") }
    elseif ($scopes.Count -gt 1) { [void]$notes.Add('Some earlier runs covered a different scope (see the Scope column of the run history), so a change in what could be verified is not drift.') }
    $model.Notes = @($notes)
    return $model
}

# ------------------------------------------------------------------ report: HTML building blocks
function Get-ReportCss {
    return @'
:root{--bg:#f3f6fa;--card:#fff;--ink:#14202e;--muted:#52606f;--line:#dbe3ec;--soft:#eaf1f9;--brand:#0f5fa8;--brand2:#0f6cbd;
--fail:#b42318;--fail-bg:#fde8e6;--warn:#8f4300;--warn-bg:#fdeed3;--pass:#05683f;--pass-bg:#d9f3e4;--info:#0b6a74;--info-bg:#d7f0f2;--na:#475467;--na-bg:#e8ebf0;--man:#6a35a8;--man-bg:#ece3f7;--acc:#2f3f8f;--acc-bg:#e3e8fa;
--c-fail:#d92d20;--c-warn:#f79009;--c-pass:#12b76a;--c-info:#1b9aaa;--c-na:#98a2b3;--c-acc:#6b7fd7;--high:#8f4300;--med:#44506b;--low:#667085;
--shadow:0 1px 2px rgba(20,32,46,.06),0 6px 18px rgba(20,32,46,.05)}
@media (prefers-color-scheme:dark){:root{--bg:#0b1522;--card:#111f31;--ink:#e6eef8;--muted:#9fb1c5;--line:#25384f;--soft:#182a41;--brand:#6cb6ff;--brand2:#4da3ff;
--fail:#ff9a90;--fail-bg:#3d1714;--warn:#ffbc66;--warn-bg:#3a2a10;--pass:#6fdca0;--pass-bg:#10301f;--info:#5fd3de;--info-bg:#0e3238;--na:#b3bccb;--na-bg:#262b36;--man:#c9aef5;--man-bg:#2a2147;--acc:#b4c0ff;--acc-bg:#1f2547;
--high:#ffbc66;--med:#b3bccb;--low:#9aa3b2;--shadow:none}}
*{box-sizing:border-box}
html{scroll-behavior:smooth;scroll-padding-top:64px}
body{margin:0;background:var(--bg);color:var(--ink);font:14px/1.5 "Segoe UI",system-ui,-apple-system,Roboto,Helvetica,Arial,sans-serif}
a{color:var(--brand2)}
.wrap{max-width:1360px;margin:0 auto;padding:0 28px}
.hero{background:linear-gradient(120deg,#00264d,#0067b8);color:#fff;padding:26px 0 22px}
.hero h1{margin:2px 0 4px;font-size:28px;font-weight:650}
.hero .sub{margin:0;color:#cfe4fa;font-size:13px;letter-spacing:.3px;text-transform:uppercase}
.hero .meta{display:flex;flex-wrap:wrap;gap:6px 24px;margin-top:12px;font-size:12.5px;color:#e3eefb}
.hero .meta b{color:#fff;font-weight:600;margin-right:4px}
.hero .conf{margin-top:12px;display:inline-block;background:rgba(255,255,255,.12);border:1px solid rgba(255,255,255,.28);border-radius:8px;padding:5px 11px;font-size:12px}
.hero .conf.red{background:#fff3c4;border-color:#f5c542;color:#4a3500}
nav.top{position:sticky;top:0;z-index:30;background:var(--card);border-bottom:1px solid var(--line);box-shadow:var(--shadow)}
nav.top .wrap{display:flex;gap:12px;padding-top:6px;padding-bottom:6px;align-items:center}
nav.top .links{display:flex;flex:1 1 auto;flex-wrap:wrap;justify-content:center;gap:4px 2px;min-width:0}
nav.top a{text-align:center;white-space:nowrap;text-decoration:none;color:var(--muted);padding:6px 9px;border-radius:18px;font-weight:600;font-size:13px}
nav.top a:hover{background:var(--soft);color:var(--ink)}
nav.top a.on{background:var(--brand);color:#fff}
nav.top .tools{display:flex;flex:none;gap:4px;padding-left:12px;border-left:1px solid var(--line)}
nav.top .tool{margin:0;padding:6px 12px;font-size:13px;white-space:nowrap}
main{padding:22px 0 60px}
section.panel{background:var(--card);border:1px solid var(--line);border-radius:14px;box-shadow:var(--shadow);padding:22px 24px;margin:0 0 20px}
section.panel>h2{margin:0 0 2px;font-size:20px}
section.panel>.lead{margin:0 0 16px;color:var(--muted);max-width:980px}
h3{margin:22px 0 8px;font-size:15px}
.small{color:var(--muted);font-size:12px}
.grid{display:grid;gap:16px}
.grid>*{min-width:0}
.g3{grid-template-columns:1.25fr 1fr 1.15fr}
.g2{grid-template-columns:1fr 1fr}
.g4{grid-template-columns:repeat(4,1fr)}
@media (max-width:1100px){.g3,.g4{grid-template-columns:1fr 1fr}}
@media (max-width:720px){.g2,.g3,.g4{grid-template-columns:1fr}.wrap{padding:0 14px}.verdict{gap:14px}.verdict .big{font-size:26px}nav.top{position:static}nav.top .wrap{flex-direction:column;align-items:stretch;gap:6px}nav.top .tools{justify-content:center;padding-left:0;border-left:0}}
.box{border:1px solid var(--line);border-radius:12px;padding:16px 18px;background:var(--card)}
.box h3{margin:0 0 10px;font-size:13px;text-transform:uppercase;letter-spacing:.5px;color:var(--muted)}
.verdict{display:flex;gap:18px;align-items:center}
.verdict .big{font-size:30px;font-weight:700;line-height:1.1}
.verdict .cap{margin-top:6px;font-size:12px;color:var(--muted)}
.b-atrisk{--bc:var(--c-fail);--bt:var(--fail)}.b-developing{--bc:var(--c-warn);--bt:#b54708}.b-established{--bc:var(--c-info);--bt:var(--info)}.b-leading{--bc:var(--c-pass);--bt:var(--pass)}.b-none{--bc:var(--c-na);--bt:var(--na)}
.ring{--p:0;width:112px;height:112px;flex:none;border-radius:50%;background:conic-gradient(var(--bc,var(--c-na)) calc(var(--p)*1%),var(--line) 0);display:grid;place-items:center;position:relative}
.ring:before{content:"";position:absolute;inset:11px;border-radius:50%;background:var(--card)}
.ring span{position:relative;font-size:25px;font-weight:700}
.bandtxt{color:var(--bt,var(--bc))}
.headline{margin:12px 0 0;font-size:14px}
.donutbox{display:flex;gap:16px;align-items:center}
.donut{width:136px;height:136px;flex:none}.donut-n{font-size:26px;font-weight:700;fill:var(--ink)}.donut-l{font-size:11px;fill:var(--muted)}
.legend{list-style:none;margin:0;padding:0;font-size:13px}.legend li{display:flex;align-items:center;gap:8px;margin:3px 0}
.legend i{width:11px;height:11px;border-radius:3px;display:inline-block}.legend b{min-width:28px;display:inline-block;text-align:right}
.i-fail{background:var(--c-fail)}.i-warn{background:var(--c-warn)}.i-pass{background:var(--c-pass)}.i-info{background:var(--c-info)}.i-na{background:var(--c-na)}.i-acc{background:var(--c-acc)}
table.matrix{border-collapse:collapse;width:100%;font-size:13px}
table.matrix th{font-weight:600;color:var(--muted);text-align:center;padding:4px 6px;font-size:12px}
table.matrix td{text-align:center;padding:7px 6px;border-top:1px solid var(--line)}
table.matrix td:first-child,table.matrix th:first-child{text-align:left}
table.matrix td.h1{background:var(--fail-bg);color:var(--fail);font-weight:700}table.matrix td.h2{background:var(--warn-bg);color:var(--warn);font-weight:700}table.matrix td.h3{background:var(--na-bg);color:var(--na);font-weight:700}table.matrix td.h0{color:var(--muted)}
.tiles{display:grid;grid-template-columns:repeat(auto-fill,minmax(190px,1fr));gap:12px;margin-top:16px}
.tile{border:1px solid var(--line);border-left:5px solid var(--c-na);border-radius:10px;padding:11px 14px;background:var(--card)}
.tile b{display:block;font-size:24px;line-height:1.15}.tile span{font-size:12px;color:var(--muted)}
.tile.good{border-left-color:var(--c-pass)}.tile.warn{border-left-color:var(--c-warn)}.tile.bad{border-left-color:var(--c-fail)}
.tile .delta{font-size:11.5px;font-weight:600;margin-left:6px}.delta.up{color:var(--pass)}.delta.down{color:var(--fail)}
.fixlist{display:grid;gap:10px;margin:0;padding:0;list-style:none;counter-reset:fx}
.fixlist li{display:grid;grid-template-columns:34px 1fr;gap:12px;border:1px solid var(--line);border-radius:10px;padding:11px 14px;background:var(--card)}
.fixlist .n{width:30px;height:30px;border-radius:50%;background:var(--brand);color:#fff;display:grid;place-items:center;font-weight:700;font-size:13px}
.fixlist .t{font-weight:650}.fixlist .v{color:var(--muted);font-size:13px;margin-top:2px}.fixlist .a{margin-top:4px;font-size:13px}
.fixlist .a:before{content:"Do: ";font-weight:650;color:var(--brand2)}
.fixlist .w{margin-top:2px;font-size:13px;color:var(--muted)}.fixlist .w:before{content:"Why: ";font-weight:650;color:var(--brand2)}
.why{margin-top:-4px;font-size:12.5px;color:var(--muted)}.why b{color:var(--brand2)}
.route{font-size:12.5px;color:var(--muted)}.route b{color:var(--brand2)}
.fixlist .rt{margin-top:2px;font-size:13px;color:var(--muted)}.fixlist .rt b{font-weight:650;color:var(--brand2)}
.chip{display:inline-block;padding:2px 9px;border-radius:999px;font-size:12px;font-weight:650;line-height:1.5;white-space:nowrap}
.s-Fail{background:var(--fail-bg);color:var(--fail)}.s-Warning{background:var(--warn-bg);color:var(--warn)}.s-Pass{background:var(--pass-bg);color:var(--pass)}
.s-Info{background:var(--info-bg);color:var(--info)}.s-Unavailable{background:var(--na-bg);color:var(--na)}.s-Manual{background:var(--man-bg);color:var(--man)}.s-Accepted{background:var(--acc-bg);color:var(--acc)}
.sev-Critical,.r-Critical{background:#b42318;color:#fff}
.sev-High,.r-High{background:var(--warn-bg);color:var(--high);box-shadow:inset 0 0 0 1px var(--high)}
.sev-Medium,.r-Medium{background:var(--soft);color:var(--med);box-shadow:inset 0 0 0 1px var(--line)}
.sev-Low,.r-Low{background:transparent;color:var(--low);box-shadow:inset 0 0 0 1px var(--line)}
.r-None{background:var(--pass-bg);color:var(--pass)}
.bd{background:var(--bc,var(--c-na));color:#fff}.b-developing .bd{color:#2d1a00}.b-established .bd,.b-leading .bd,.b-none .bd{color:#0b1b33}
.stack{display:flex;height:9px;border-radius:6px;overflow:hidden;background:var(--line)}
.stack i{display:block}.stack .fail{background:var(--c-fail)}.stack .warn{background:var(--c-warn)}.stack .pass{background:var(--c-pass)}.stack .info{background:var(--c-info)}.stack .na{background:var(--c-na)}.stack .acc{background:var(--c-acc)}
.sechead{display:flex;align-items:baseline;gap:10px;margin:22px 0 10px}.sechead h3{margin:0}.sechead span{color:var(--muted);font-size:12px}
.cards{display:grid;grid-template-columns:repeat(auto-fill,minmax(310px,1fr));gap:12px}
.acard{border:1px solid var(--line);border-top:4px solid var(--bc,var(--c-na));border-radius:10px;padding:12px 14px;background:var(--card);display:flex;flex-direction:column;gap:7px}
.acard .h{display:flex;gap:8px;align-items:flex-start;justify-content:space-between}.acard .h b{font-size:14px}
.acard .num{display:inline-grid;place-items:center;min-width:24px;height:24px;border-radius:7px;background:var(--soft);color:var(--brand);font-weight:700;font-size:12px;margin-right:6px}
.acard .counts{font-size:12px;color:var(--muted)}.acard p{margin:0;font-size:12px;color:var(--muted)}
.acard a.go{font-size:12px;font-weight:600;text-decoration:none;margin-top:auto}
.road{display:grid;grid-template-columns:repeat(4,1fr);gap:14px}
@media (max-width:1100px){.road{grid-template-columns:1fr 1fr}}@media (max-width:720px){.road{grid-template-columns:1fr}}
.rcol{border:1px solid var(--line);border-radius:12px;padding:12px 14px;background:var(--card)}
.rcol h3{margin:0;font-size:14px}.rcol .when{color:var(--muted);font-size:12px;margin-bottom:8px}
.rcol ul{list-style:none;margin:0;padding:0;display:grid;gap:7px}.rcol li{font-size:13px;line-height:1.35;display:grid;grid-template-columns:minmax(0,1fr) 5.5rem;gap:8px;align-items:start}
.rcol li .chip{text-align:center;font-size:11.5px;line-height:1.4;padding:2px 6px}
.rcol li a{text-decoration:none;color:var(--ink);font-weight:600}.rcol li .id{color:var(--muted);font-size:12px;margin-right:4px}.rcol li .rt{color:var(--muted);font-size:11.5px;margin-top:1px}
.rcol details summary{cursor:pointer;color:var(--brand2);font-size:12.5px;margin-top:8px}
.tablewrap{overflow-x:auto;border:1px solid var(--line);border-radius:10px}
table.data{border-collapse:collapse;width:100%;font-size:12.5px;background:var(--card)}
table.data th{background:var(--brand);color:#fff;text-align:left;padding:7px 10px;position:sticky;top:0;white-space:nowrap}
@media (prefers-color-scheme:dark){table.data th{color:#06182b}}
table.data.sortable th{cursor:pointer}table.data th[aria-sort=ascending]:after{content:" \25B2";font-size:10px}table.data th[aria-sort=descending]:after{content:" \25BC";font-size:10px}
table.data td{padding:7px 10px;border-top:1px solid var(--line);vertical-align:top;overflow-wrap:break-word}
table.data td.wide{min-width:260px}
table.data.narrow{max-width:760px}
table.data.st td:first-child{white-space:nowrap}
.found a.go{font-size:12px;margin-left:6px;white-space:nowrap}
table.data tr:hover td{background:var(--soft)}
table.data tr.xrow{display:none}
table.data td.barcell{min-width:150px}.barcell .bar{display:inline-block;width:70px;height:8px;border-radius:5px;background:var(--line);vertical-align:middle;margin-right:8px}.barcell .bar i{display:block;height:8px;border-radius:5px;background:var(--brand2)}
.ev table.data th{position:static}
button.more{margin:8px 0 0;border:1px solid var(--line);background:var(--card);color:var(--brand2);border-radius:8px;padding:4px 12px;font-size:12px;cursor:pointer}
.chipbtn,.tool{border:1px solid var(--line);background:var(--card);color:var(--ink);border-radius:18px;padding:5px 13px;margin:2px;cursor:pointer;font-size:12.5px;font-weight:600}
.chipbtn.on{background:var(--brand);color:#fff;border-color:var(--brand)}
@media (prefers-color-scheme:dark){.chipbtn.on,nav.top a.on,.fixlist .n,.anum,.verdict .n{color:#06182b}.sev-Critical,.r-Critical{background:#ff9a90;color:#2a0b08}.bd{color:#06182b}.b-atrisk .bd{color:#fff}.b-developing{--bt:var(--warn)}}
.chipbtn span{opacity:.75;font-weight:500;margin-left:3px}.chipbtn.on span{opacity:1}
.filters{display:flex;flex-wrap:wrap;gap:6px 18px;align-items:center;margin:6px 0 14px;padding:12px 14px;background:var(--soft);border-radius:12px}
.filters label{font-size:12px;color:var(--muted);font-weight:600;margin-right:4px}
.filters input,.filters select{padding:6px 10px;border:1px solid var(--line);border-radius:8px;background:var(--card);color:var(--ink);font-size:13px}.filters input[type=search]{min-width:230px}
details.area,details.marea{border:1px solid var(--line);border-radius:12px;margin:0 0 12px;background:var(--card)}
details.area>summary,details.marea>summary{display:flex;gap:12px;align-items:center;flex-wrap:wrap;cursor:pointer;padding:12px 16px;list-style:none;border-radius:12px}
details.area>summary::-webkit-details-marker,details.marea>summary::-webkit-details-marker{display:none}
details.area>summary:before,details.marea>summary:before{content:"\25B8";color:var(--muted);transition:transform .15s}details.area[open]>summary:before,details.marea[open]>summary:before{transform:rotate(90deg)}
details.area>summary:hover,details.marea>summary:hover{background:var(--soft)}
.anum{display:inline-grid;place-items:center;min-width:26px;height:26px;border-radius:8px;background:var(--brand);color:#fff;font-weight:700;font-size:12.5px}
@media (prefers-color-scheme:dark){.anum{color:#06182b}}
.aname{font-weight:650;font-size:15px}.asum{display:flex;gap:6px;flex-wrap:wrap;margin-left:auto}
.why{margin:0 16px 10px;color:var(--muted);font-size:13px;max-width:1000px}
.areabody{padding:0 16px 14px;display:grid;gap:10px}
.finding{border:1px solid var(--line);border-left:5px solid var(--c-na);border-radius:10px;padding:11px 14px;background:var(--card)}
.finding.st-Fail{border-left-color:var(--c-fail)}.finding.st-Warning{border-left-color:var(--c-warn)}.finding.st-Pass{border-left-color:var(--c-pass)}.finding.st-Info{border-left-color:var(--c-info)}.finding.st-Accepted{border-left-color:var(--c-acc)}
.finding[hidden]{display:none}.finding.flash{animation:fl 1.6s ease}@keyframes fl{0%{box-shadow:0 0 0 4px var(--c-warn)}100%{box-shadow:none}}
.f-top{display:flex;gap:8px;align-items:center;flex-wrap:wrap}.f-top .ft{flex:1;min-width:200px;margin:0;font-size:14.5px}
.fid{font:600 12px/1 ui-monospace,Consolas,monospace;color:var(--muted);background:var(--soft);padding:4px 7px;border-radius:6px}
.ctag{font-size:11px;padding:2px 8px;border-radius:6px;border:1px solid var(--line);color:var(--muted)}.ctag.c-Heuristic{border-color:var(--c-warn);color:var(--warn)}.ctag.c-NotVerified{border-color:var(--c-na)}
a.perma{text-decoration:none;color:var(--muted);font-weight:700;padding:0 4px}a.perma:hover{color:var(--brand2)}
.f-body{display:grid;grid-template-columns:1.1fr 1fr;gap:6px 24px;margin-top:8px}.f-body.one{grid-template-columns:1fr}
@media (max-width:900px){.f-body{grid-template-columns:1fr}}
.lbl{font-size:11px;text-transform:uppercase;letter-spacing:.5px;color:var(--muted);font-weight:700;margin-bottom:2px}
.f-body p{margin:0 0 4px}
.f-meta{margin-top:8px;font-size:11.5px;color:var(--muted)}
.finding details{margin-top:8px}.finding summary{cursor:pointer;color:var(--brand2);font-size:12.5px;font-weight:600}
.ctl dl{margin:6px 0 0;display:grid;grid-template-columns:150px 1fr;gap:4px 14px;font-size:12.5px}.ctl dt{color:var(--muted);font-weight:600}.ctl dd{margin:0}
.note{background:var(--warn-bg);border-left:5px solid var(--c-warn);border-radius:8px;padding:10px 14px;margin:0 0 14px;font-size:13px}
.note.info{background:var(--info-bg);border-left-color:var(--c-info)}
.accnote{background:var(--acc-bg);border-left:4px solid var(--c-acc);border-radius:8px;padding:8px 12px;margin:8px 0 0;font-size:12.5px}.accnote b{color:var(--acc)}
.scope ul{margin:0;padding-left:18px;font-size:13px}.scope li{margin:3px 0}
.meter{display:grid;gap:9px}.meter .row{display:grid;grid-template-columns:170px 1fr 70px;gap:10px;align-items:center;font-size:12.5px}.meter .row b{text-align:right}
.mbar{height:10px;border-radius:6px;background:var(--line);overflow:hidden}.mbar i{display:block;height:100%;background:var(--brand2)}
.two{columns:2;column-gap:28px}@media (max-width:900px){.two{columns:1}}
.legendtbl{width:100%;border-collapse:collapse;font-size:13px}.legendtbl td,.legendtbl th{border-top:1px solid var(--line);padding:7px 8px;vertical-align:top;text-align:left}
.diffgrid{display:grid;grid-template-columns:repeat(auto-fit,minmax(170px,1fr));gap:12px;margin-bottom:12px}
.mini{border:1px solid var(--line);border-radius:10px;padding:10px 14px}.mini b{font-size:24px;display:block}.mini span{font-size:12px;color:var(--muted)}
footer.page{color:var(--muted);font-size:12px;text-align:center;padding:10px 0 30px}
.about-body{display:grid;gap:14px}
.learn{display:flex;flex-wrap:wrap;align-items:baseline;gap:4px 12px;margin-top:10px;font-size:12.5px}
.learn .lbl{margin:0}.learn ul{display:flex;flex-wrap:wrap;gap:4px 14px;list-style:none;margin:0;padding:0}
.learn a{color:var(--brand2);font-weight:600;text-decoration:none}.learn a:hover{text-decoration:underline}
.sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}
.about-id{display:flex;gap:16px;align-items:center}
.avatar{width:64px;height:64px;flex:none;border-radius:50%;background:linear-gradient(135deg,#00264d,#0f6cbd);color:#fff;display:grid;place-items:center;font-weight:700;font-size:22px;letter-spacing:1px}
.about-name{font-size:18px;font-weight:700;color:var(--ink)}
.about-role{color:var(--muted);font-size:13px;margin-bottom:6px}
.about-links{display:flex;flex-wrap:wrap;gap:6px 16px;font-size:13px}
.related{background:var(--soft);border-left:4px solid var(--brand2);border-radius:8px;padding:11px 14px;font-size:12.5px;line-height:1.5;color:var(--ink);text-align:left}.related a{color:var(--brand2);font-weight:600;text-decoration:none}.related a:hover{text-decoration:underline}
.panel p.small a{color:var(--brand2);font-weight:600;text-decoration:none}.panel p.small a:hover{text-decoration:underline}
.alink{display:inline-flex;align-items:center;gap:6px;color:var(--brand2);text-decoration:none;font-weight:600}.alink:hover{text-decoration:underline}
.disclaimer{background:var(--soft);border-left:4px solid var(--brand2);border-radius:8px;padding:11px 14px;font-size:12.5px;line-height:1.5;color:var(--ink);text-align:left}
.aboutcard{max-width:760px;margin:6px auto 16px;background:var(--card);border:1px solid var(--line);border-radius:14px;padding:18px 20px;text-align:left;box-shadow:var(--shadow)}
dialog.about{border:0;border-radius:16px;padding:20px 22px;width:min(560px,calc(100% - 28px));background:var(--card);color:var(--ink);box-shadow:0 20px 60px rgba(0,20,40,.35)}
dialog.about::backdrop{background:rgba(0,20,40,.55)}
.about-head{display:flex;justify-content:space-between;align-items:center;margin-bottom:14px}.about-head h2{margin:0;font-size:17px}
html.js .rpage{display:none}html.js .rpage.on{display:block}.rpage [tabindex="-1"]:focus{outline:none}
nav.pager{display:flex;flex-wrap:wrap;justify-content:space-between;gap:12px;margin:2px 0 30px}
html:not(.js) nav.pager{display:none}
nav.pager a{display:flex;flex-direction:column;gap:2px;max-width:100%;padding:9px 18px;border:1px solid var(--line);border-radius:12px;background:var(--card);color:var(--ink);text-decoration:none;box-shadow:var(--shadow)}
nav.pager a:hover{background:var(--soft)}
nav.pager .k{font-size:11px;font-weight:700;letter-spacing:.5px;text-transform:uppercase;color:var(--muted)}
nav.pager .t{font-size:14.5px;font-weight:650}
nav.pager a.pager-next{margin-left:auto;align-items:flex-end;text-align:right;background:var(--brand);border-color:var(--brand);color:#fff}
nav.pager a.pager-next:hover{background:var(--brand2);border-color:var(--brand2)}
nav.pager a.pager-next .k{color:inherit;opacity:.85}
nav.pager a:focus-visible,nav.top a:focus-visible{outline:3px solid var(--c-warn);outline-offset:2px}
@media (prefers-color-scheme:dark){nav.pager a.pager-next,nav.pager a.pager-next:hover{color:#06182b}}
@media (max-width:720px){nav.pager a{padding:8px 14px}}
@media (prefers-reduced-motion:reduce){html{scroll-behavior:auto}*,*:before{transition:none!important}.finding.flash{animation:none;box-shadow:0 0 0 3px var(--c-warn)}}
@media print{
html.js .rpage{display:block!important}nav.pager{display:none!important}
nav.top,.filters,button.more,.tool,a.perma{display:none!important}
body{background:#fff;color:#000;font-size:11px}.hero{background:#00264d!important;-webkit-print-color-adjust:exact;print-color-adjust:exact}
section.panel{box-shadow:none;break-inside:auto}.finding,.acard,.rcol,.box{break-inside:avoid}
table.data tr.xrow{display:table-row}details.area>summary:before{display:none}
*{-webkit-print-color-adjust:exact;print-color-adjust:exact}}
'@
}

function Get-ReportJs {
    return @'
(function(){
'use strict';
var $=function(s,r){return (r||document).querySelector(s)};
var $$=function(s,r){return Array.prototype.slice.call((r||document).querySelectorAll(s))};
var links=$$('nav.top a[href^="#"]');
var secs=links.map(function(a){return document.getElementById(a.getAttribute('href').slice(1))}).filter(Boolean);
function onScroll(){var y=window.scrollY+110,cur=secs[0];secs.forEach(function(s){if(s.offsetTop<=y)cur=s});links.forEach(function(a){a.classList.toggle('on',!!cur&&a.getAttribute('href')==='#'+cur.id)})}
var pages=$$('.rpage'),paged=false,curPage=null,baseTitle=document.title,live=$('#pageStatus');
function jump(el,block,instant){var r=document.documentElement,p=r.style.scrollBehavior;if(instant)r.style.scrollBehavior='auto';el.scrollIntoView({block:block});r.style.scrollBehavior=p}
function setPad(){var n=$('nav.top');document.documentElement.style.scrollPaddingTop=(n&&getComputedStyle(n).position==='sticky'?n.offsetHeight+8:8)+'px'}
function showPage(pg){if(pg===curPage)return false;
var key=pg.getAttribute('data-page'),label=key;
pages.forEach(function(p){p.classList.toggle('on',p===pg)});curPage=pg;
links.forEach(function(a){var on=a.getAttribute('href')==='#'+key;a.classList.toggle('on',on);if(on){a.setAttribute('aria-current','page');label=a.textContent.trim()}else a.removeAttribute('aria-current')});
document.title=label+' - '+baseTitle;
if(live)live.textContent=label+', topic '+(pages.indexOf(pg)+1)+' of '+pages.length;
return true}
var src=null,srcAt=0;
document.addEventListener('click',function(e){src=e.target.closest?e.target.closest('a[href^="#"]'):null;srcAt=Date.now()},true);
function focusOn(el){if(!el)return;if(!el.hasAttribute('tabindex'))el.tabIndex=-1;el.focus({preventScroll:true})}
if(pages.length){try{paged=true;try{history.scrollRestoration='manual'}catch(x){}setPad();window.addEventListener('resize',setPad)}catch(x){paged=false;document.documentElement.classList.remove('js')}}
if(!paged){window.addEventListener('scroll',onScroll,{passive:true});onScroll()}
function applyLimit(t){var lim=parseInt(t.getAttribute('data-limit')||'0',10);if(!lim)return;var open=t.classList.contains('open');$$('tr',t.tBodies[0]).forEach(function(r,i){r.classList.toggle('xrow',!open&&i>=lim)})}
function sortTable(t,i,th){var tb=t.tBodies[0],rows=$$('tr',tb),dir=th.getAttribute('aria-sort')==='ascending'?'descending':'ascending';
$$('th',t).forEach(function(x){x.removeAttribute('aria-sort')});th.setAttribute('aria-sort',dir);
var num=/^-?\d+(\.\d+)?$/;var key=function(r){var c=r.cells[i];if(!c)return '';var v=c.getAttribute('data-v');return v===null?c.textContent.trim():v};
rows.sort(function(a,b){var x=key(a),y=key(b),r;if(num.test(x)&&num.test(y))r=parseFloat(x)-parseFloat(y);else r=x.localeCompare(y,undefined,{numeric:true,sensitivity:'base'});return dir==='ascending'?r:-r});
rows.forEach(function(r){tb.appendChild(r)});applyLimit(t)}
$$('table.sortable').forEach(function(t){$$('th',t).forEach(function(th,i){th.tabIndex=0;th.addEventListener('click',function(){sortTable(t,i,th)});th.addEventListener('keydown',function(e){if(e.key==='Enter'||e.key===' '){e.preventDefault();sortTable(t,i,th)}})})});
$$('button.more').forEach(function(b){b.addEventListener('click',function(){var t=b.previousElementSibling&&b.previousElementSibling.querySelector('table');if(!t)return;var open=t.classList.toggle('open');applyLimit(t);b.textContent=open?'Show fewer':'Show all '+b.getAttribute('data-more')+' '+(b.getAttribute('data-label')||'rows')})});
var state={status:'all',sev:'all',area:'all',owner:'all',q:''};
function applyFilters(){var filtered=state.status!=='all'||state.sev!=='all'||state.area!=='all'||state.owner!=='all'||state.q!=='';
$$('.finding').forEach(function(f){var ok=(state.status==='all'||f.getAttribute('data-status')===state.status)&&(state.sev==='all'||f.getAttribute('data-sev')===state.sev)&&(state.area==='all'||f.getAttribute('data-area')===state.area)&&(state.owner==='all'||f.getAttribute('data-owner')===state.owner)&&(!state.q||f.textContent.toLowerCase().indexOf(state.q)>=0);f.hidden=!ok});
$$('details.area').forEach(function(d){var n=$$('.finding:not([hidden])',d).length;d.hidden=n===0;var c=$('.vis',d);if(c)c.textContent=n;if(filtered&&n>0)d.open=true});
var el=$('#visCount');if(el)el.textContent=$$('.finding:not([hidden])').length+' of '+$$('.finding').length+' findings shown'}
$$('.chipbtn[data-k]').forEach(function(b){b.addEventListener('click',function(){var k=b.getAttribute('data-k');state[k]=b.getAttribute('data-v');$$('.chipbtn[data-k="'+k+'"]').forEach(function(x){x.classList.toggle('on',x===b)});applyFilters()})});
var q=$('#q');if(q)q.addEventListener('input',function(){state.q=q.value.toLowerCase().trim();applyFilters()});
var af=$('#areaFilter');if(af)af.addEventListener('change',function(){state.area=af.value;applyFilters()});
var ex=$('#expandAll');if(ex)ex.addEventListener('click',function(){$$('details.area').forEach(function(d){d.open=true})});
var co=$('#collapseAll');if(co)co.addEventListener('click',function(){$$('details.area').forEach(function(d){d.open=false})});
var rs=$('#resetFilters');if(rs)rs.addEventListener('click',function(){state={status:'all',sev:'all',area:'all',owner:'all',q:''};if(q)q.value='';if(af)af.value='all';$$('.chipbtn[data-k]').forEach(function(x){x.classList.toggle('on',x.getAttribute('data-v')==='all')});applyFilters()});
$$('a.perma').forEach(function(a){a.addEventListener('click',function(e){var url=location.href.split('#')[0]+a.getAttribute('href');if(navigator.clipboard&&navigator.clipboard.writeText){e.preventDefault();navigator.clipboard.writeText(url).then(function(){a.textContent='\u2713';setTimeout(function(){a.textContent='#'},1200)},function(){})}})});
function reveal(el,block,instant){var d=el.closest('details');while(d){d.open=true;d=d.parentElement?d.parentElement.closest('details'):null}
if(el.hidden){el.hidden=false}jump(el,block,instant);if(el.classList.contains('finding')){el.classList.remove('flash');void el.offsetWidth;el.classList.add('flash')}}
function route(first){var h=location.hash.slice(1);try{h=decodeURIComponent(h)}catch(x){}
var from=src&&Date.now()-srcAt<500?src:null;src=null;
var el=h?document.getElementById(h):null;
if(!paged){if(el)reveal(el,'center');return}
var pg=el&&el.closest('.rpage');
if(!pg){if(h&&!first)return;pg=pages[0];el=null}
var changed=showPage(pg);
if(el)reveal(el,el.parentElement===pg?'start':'center',changed||first);else if(changed&&!first)jump(pg,'start',true);
if(from){if(from.closest('nav.top'))from.focus({preventScroll:true});else focusOn(el&&el.parentElement!==pg?el:$('h2',pg))}}
window.addEventListener('hashchange',function(){route(false)});
try{route(true)}catch(x){if(paged){paged=false;document.documentElement.classList.remove('js');window.addEventListener('scroll',onScroll,{passive:true});onScroll()}}
var was=[];window.addEventListener('beforeprint',function(){was=$$('details').map(function(d){return d.open});$$('details').forEach(function(d){d.open=true});$$('table[data-limit]').forEach(function(t){t.classList.add('open');applyLimit(t)})});
window.addEventListener('afterprint',function(){$$('details').forEach(function(d,i){d.open=was[i]});$$('table[data-limit]').forEach(function(t){t.classList.remove('open');applyLimit(t)})});
var ad=$('#aboutDlg'),ab=$('#aboutBtn'),ac=$('#aboutClose');
if(ad&&ab){ab.addEventListener('click',function(){if(ad.showModal)ad.showModal();else ad.setAttribute('open','')});
if(ac)ac.addEventListener('click',function(){if(ad.close)ad.close();else ad.removeAttribute('open')});
ad.addEventListener('click',function(e){if(e.target===ad&&ad.close)ad.close()})}
var pb=$('#printBtn');if(pb)pb.addEventListener('click',function(){window.print()});
$$('table[data-limit]').forEach(applyLimit);applyFilters();
})();
'@
}

$script:JsMarker = "document.documentElement.className+=' js'"

# Every report is one file with two inline scripts and inline styles, and it loads nothing, so the policy lets those two scripts run (by hash) and blocks every other
# script, request, frame, image and form. It is a second line of defense: tenant text is HTML-encoded before it is written.
function Get-CspMeta {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hashes = foreach ($js in @($script:JsMarker, (Get-ReportJs))) {
            # Browsers hash the script text after they normalize line endings, so the line endings of this file must not change the hash.
            $text = $js.Replace("`r`n", "`n").Replace("`r", "`n")
            "'sha256-" + [Convert]::ToBase64String($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($text))) + "'"
        }
    }
    finally { $sha.Dispose() }
    return "<meta http-equiv=""Content-Security-Policy"" content=""default-src 'none'; script-src $($hashes -join ' '); style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'"">"
}

function Resolve-OwnerLabel {
    param($Id)
    $s = [string]$Id
    if ($s.Length -eq 36 -and $s -match '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') {
        $k = $s.ToLower()
        if ($script:OwnerNames.ContainsKey($k)) { return $script:OwnerNames[$k] }
    }
    return $s
}

function ConvertTo-CellText {
    param($Value)
    if ($null -eq $Value) { return '' }
    if ($Value -is [bool]) { return $(if ($Value) { 'Yes' } else { 'No' }) }
    if ($Value -is [datetime]) { return $Value.ToString('yyyy-MM-dd') }
    if ($Value -is [System.Collections.IEnumerable] -and $Value -isnot [string]) { return (@($Value | ForEach-Object { ConvertTo-CellText $_ }) -join '; ') }
    $s = ConvertTo-IsoText ([string]$Value)
    if ($s -match '^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}') { return $s.Substring(0, 10) }
    return (Resolve-OwnerLabel $s)
}

function Format-StatusChip {
    param([string]$Status)
    $label = switch ($Status) { 'Unavailable' { 'Not verified' } 'Accepted' { 'Accepted risk' } default { $Status } }
    return "<span class='chip s-$(Format-Html $Status)'>$(Format-Html $label)</span>"
}

function Format-SeverityChip {
    param([string]$Severity)
    return "<span class='chip sev-$(Format-Html $Severity)' title='Severity if this is a gap'>$(Format-Html $Severity)</span>"
}

function Format-StackedBar {
    param($Fail, $Warning, $Pass, $Info, $Unavailable, $Accepted = 0)
    $total = [int]$Fail + [int]$Warning + [int]$Pass + [int]$Info + [int]$Unavailable + [int]$Accepted
    if ($total -eq 0) { return "<div class='stack'></div>" }
    $seg = { param($n, $cls, $label) if ([int]$n -gt 0) { "<i class='$cls' style='flex:$([int]$n)' title='$($label): $([int]$n)'></i>" } else { '' } }
    return "<div class='stack' role='img' aria-label='Fail $Fail, warning $Warning, pass $Pass, info $Info, not verified $Unavailable, accepted $Accepted'>$(& $seg $Fail 'fail' 'Fail')$(& $seg $Warning 'warn' 'Warning')$(& $seg $Pass 'pass' 'Pass')$(& $seg $Info 'info' 'Info')$(& $seg $Unavailable 'na' 'Not verified')$(& $seg $Accepted 'acc' 'Accepted risk')</div>"
}

function Format-DonutSvg {
    param($Counts, [int]$Total)
    $r = 52
    $circ = 2 * [math]::PI * $r
    $map = [ordered]@{ Fail = 'var(--c-fail)'; Warning = 'var(--c-warn)'; Pass = 'var(--c-pass)'; Info = 'var(--c-info)'; Unavailable = 'var(--c-na)'; Accepted = 'var(--c-acc)' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<svg class='donut' viewBox='0 0 140 140' role='img' aria-label='Findings by status'><circle cx='70' cy='70' r='$r' fill='none' stroke='var(--line)' stroke-width='18'/>")
    $offset = 0.0
    foreach ($s in $map.Keys) {
        $n = [int]$Counts[$s]
        if ($n -le 0 -or $Total -le 0) { continue }
        $len = [math]::Round($circ * $n / $Total, 2)
        $gap = [math]::Round($circ - $len, 2)
        $off = [math]::Round(-$offset, 2)
        $label = switch ($s) { 'Unavailable' { 'Not verified' } 'Accepted' { 'Accepted risk' } default { $s } }
        [void]$sb.Append("<circle cx='70' cy='70' r='$r' fill='none' stroke='$($map[$s])' stroke-width='18' stroke-dasharray='$len $gap' stroke-dashoffset='$off' transform='rotate(-90 70 70)'><title>$($label): $n</title></circle>")
        $offset += $circ * $n / $Total
    }
    [void]$sb.Append("<text x='70' y='68' text-anchor='middle' class='donut-n'>$Total</text><text x='70' y='85' text-anchor='middle' class='donut-l'>findings</text></svg>")
    return $sb.ToString()
}

# Generic sortable table. Rows are objects; Columns picks and orders properties. BarColumn draws an in-cell bar; ChipColumn renders rating chips.
# HtmlColumns holds markup the caller has already escaped (a chip or an arrow), so it is written as is.
function Format-HtmlTable {
    param($Rows, [string[]]$Columns, [string]$Class = '', [int]$Limit = 0, [string]$BarColumn = '', [string[]]$ChipColumns = @(), [string[]]$WideColumns = @(), [string]$MoreLabel = 'rows', [string[]]$HtmlColumns = @())
    $items = @($Rows | Where-Object { $null -ne $_ })
    if ($items.Count -eq 0) { return '' }
    if (-not $Columns -or $Columns.Count -eq 0) { $Columns = @($items[0].PSObject.Properties.Name) }
    $max = 0.0
    if ($BarColumn) {
        foreach ($r in $items) { $v = 0.0; if ([double]::TryParse([string]$r.$BarColumn, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v) -and $v -gt $max) { $max = $v } }
    }
    $limited = ($Limit -gt 0 -and $items.Count -gt $Limit)
    $lim = if ($limited) { " data-limit='$Limit'" } else { '' }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<div class='tablewrap'><table class='data sortable $Class'$lim><thead><tr>")
    foreach ($c in $Columns) { [void]$sb.Append("<th scope='col'>$(Format-Html $c)</th>") }
    [void]$sb.Append('</tr></thead><tbody>')
    $i = 0
    foreach ($r in $items) {
        $i++
        $x = if ($limited -and $i -gt $Limit) { " class='xrow'" } else { '' }
        [void]$sb.Append("<tr$x>")
        foreach ($c in $Columns) {
            $raw = $r.$c
            $txt = ConvertTo-CellText $raw
            if ($HtmlColumns -contains $c) { [void]$sb.Append("<td>$raw</td>") }
            elseif ($BarColumn -and $c -eq $BarColumn -and $max -gt 0) {
                $v = 0.0
                [void][double]::TryParse([string]$raw, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$v)
                $pct = [int][math]::Round(100 * $v / $max, 0)
                if ($v -gt 0 -and $pct -lt 3) { $pct = 3 }
                [void]$sb.Append("<td class='barcell' data-v='$v'><span class='bar'><i style='width:$pct%'></i></span><b>$(Format-Html $txt)</b></td>")
            }
            elseif ($ChipColumns -contains $c -and $txt) { [void]$sb.Append("<td><span class='chip r-$(Format-Html $txt)'>$(Format-Html $txt)</span></td>") }
            elseif ($WideColumns -contains $c) { [void]$sb.Append("<td class='wide'>$(Format-Html $txt)</td>") }
            else { [void]$sb.Append("<td>$(Format-Html $txt)</td>") }
        }
        [void]$sb.Append('</tr>')
    }
    [void]$sb.Append('</tbody></table></div>')
    if ($limited) { [void]$sb.Append("<button type='button' class='more' data-more='$($items.Count)' data-label='$MoreLabel'>Show all $($items.Count) $MoreLabel</button>") }
    return $sb.ToString()
}

# ------------------------------------------------------------------ Why it is recommended
# One plain sentence per control. First matching rule wins; Title is an optional extra filter.
$WhyRules = @(
    @{ Id = '^1\.3$'; Title = 'welcome content'; Why = 'Welcome content tells new makers where to build, what data is allowed and who to ask, before they create anything.' }
    @{ Id = '^1\.3$'; Why = 'Environment group rules apply governance consistently to every environment in the group instead of one at a time.' }
    @{ Id = '^1\.5$'; Why = 'Time-boxed, owned exceptions keep accepted risk visible and reviewed, so a temporary exemption cannot quietly become a permanent, undocumented one.' }
    @{ Id = '^1\.7$'; Title = 'agent catalog'; Why = 'Agents built by partners and colleagues can be made available or deployed to everyone, so the catalog shows which ones reach the whole tenant and who answers for them.' }
    @{ Id = '^1\.7$'; Title = 'pending requests'; Why = 'People ask administrators to approve agents, so the queue shows what they want to use and whether requests are being answered.' }
    @{ Id = '^1\.[67]$'; Why = 'You cannot govern what you cannot see, so a current inventory of apps, flows and agents is the baseline for every other control.' }
    @{ Id = '^2\.1$'; Why = 'Standing admin accounts are the highest-value targets in the tenant, so fewer of them means less damage if one is compromised.' }
    @{ Id = '^2\.2$'; Why = 'Just-in-time activation through PIM limits how long admin rights exist and adds approval, MFA and an audit trail.' }
    @{ Id = '^2\.3$'; Title = 'enhanced personalization'; Why = 'Memory lets Copilot remember details about people and use them in later answers, so decide on purpose whether it is on for everyone, for a group or for no one.' }
    @{ Id = '^2\.3$'; Title = 'limited mode'; Why = 'Limited mode stops Copilot in Teams meetings from answering prompts that infer emotions, behavior or judgments about people, so decide which people it should apply to.' }
    @{ Id = '^2\.3$'; Title = 'Teams meetings and calls'; Why = 'Teams policies decide whether Copilot works in meetings and calls and whether a transcript has to be saved for it.' }
    @{ Id = '^2\.3$'; Title = '^(Microsoft 365 Copilot|Admin Copilot)'; Why = 'These Microsoft 365 admin settings decide which Copilot features people can use, so they are worth setting on purpose instead of leaving to defaults.' }
    @{ Id = '^2\.3$'; Why = 'Tenant settings decide who can create environments, share broadly and share data with Microsoft, so they set the baseline for everything else.' }
    @{ Id = '^2\.4$'; Why = 'Uncontrolled environment creation produces sprawl outside data policies, ownership and monitoring.' }
    @{ Id = '^2\.5$'; Why = 'Without tenant isolation, connectors can move data to and from other tenants outside your control.' }
    @{ Id = '^2\.6$'; Why = 'Advisor already detected these exposures (broad sharing, idle assets, heavily used apps in the default environment), so they are cheap to confirm and fix.' }
    @{ Id = '^3\.1$'; Why = 'Every licensed user can build in the default environment, so unless it is hardened it becomes where shadow apps and data pile up.' }
    @{ Id = '^3\.2$'; Why = 'Knowing every environment, its type and its owner is the starting point for applying the right controls to each one.' }
    @{ Id = '^3\.3$'; Why = 'Build roles in production let people change live apps outside change control; makers should build in development and deploy through pipelines.' }
    @{ Id = '^3\.4$'; Why = 'Managed Environments adds sharing limits, usage insights and solution checks. It is a recommendation, and each customer decides how far to roll it out.' }
    @{ Id = '^3\.5$'; Why = 'Microsoft documents a deprecation for unmanaged developer environments, so ones you want to keep need a plan before the deadline.' }
    @{ Id = '^3\.6$'; Why = 'Environment routing sends new makers to their own governed developer environments instead of the shared default environment.' }
    @{ Id = '^3\.7$'; Why = 'Grouping environments lets you apply rules in bulk and keep production separate from experimentation.' }
    @{ Id = '^3\.8$'; Why = 'A security group limits who can enter a Dataverse environment, so access is intentional rather than tenant-wide.' }
    @{ Id = '^3\.9$'; Title = '^Assets in trial'; Why = 'A standard trial environment is disabled and deleted after 30 days and cannot be backed up, so the apps, flows and agents built there are lost unless someone moves them.' }
    @{ Id = '^3\.9$'; Why = 'Empty, trial or unhealthy environments use capacity and widen the attack surface without delivering value.' }
    @{ Id = '^4\.2$'; Why = 'Consumer and external-service connectors in the Business group let business data flow to personal or untrusted services.' }
    @{ Id = '^4\.3$'; Why = 'The default group decides how every new connector is treated, and Blocked or Non-business is the safer default.' }
    @{ Id = '^4\.4$'; Title = 'no effective data policy'; Why = 'An environment that no data policy covers has no connector classification or blocking, so makers there can combine any connectors and send business data to any service.' }
    @{ Id = '^4\.6$'; Title = 'HTTP'; Why = 'The HTTP connector can send data to any endpoint, so block it or limit it to approved endpoints.' }
    @{ Id = '^4\.6$'; Why = 'Custom and third-party connectors reach outside Microsoft services and need review for authentication and ownership.' }
    @{ Id = '^4\.7$'; Why = 'The unauthenticated chat connector lets agents answer anyone who finds them, and blocking it enforces sign-in tenant-wide.' }
    @{ Id = '^4\.8$'; Why = 'Classifying the connectors that agents use controls where agent data and triggers can flow.' }
    @{ Id = '^4\.12$'; Why = 'Desktop flows can touch local apps and data, so data policies should cover them too.' }
    @{ Id = '^4\.'; Why = 'Data policies stop business data from flowing to consumer or untrusted services, and a tenant baseline covers new environments automatically.' }
    @{ Id = '^5\.1$'; Title = 'legacy authentication'; Why = 'Legacy authentication protocols cannot ask for multifactor authentication, so a guessed or stolen password is enough to sign in, which makes them a common route for password spray and credential stuffing.' }
    @{ Id = '^5\.1$'; Why = 'MFA and Conditional Access protect makers, admins and agent users from stolen or phished credentials.' }
    @{ Id = '^5\.3$'; Why = 'Authentication rules make sure every agent in the group requires users to sign in.' }
    @{ Id = '^5\.4$'; Title = 'Application users and the roles'; Why = 'Application users act without a person signing in, so each one that holds a role needs an owner, a reason and only the access it uses.' }
    @{ Id = '^5\.4$'; Why = 'Application users with System Administrator hold powerful non-interactive access that is easy to forget and hard to audit.' }
    @{ Id = '^5\.7$'; Title = 'Guest access to Dataverse'; Why = 'Restricting guest access keeps external B2B users out of Dataverse data and apps in that environment, which matters most in production.' }
    @{ Id = '^5\.7$'; Why = 'Guest users can reach business data, so each one should be intentional and reviewed.' }
    @{ Id = '^5\.8$'; Why = 'Assets owned by deleted or disabled people have no one accountable and often keep running with stale connections.' }
    @{ Id = '^5\.10$'; Why = 'A secret stored as plain text in an environment variable can be read by anyone who can see the variable or export the solution, and it is hard to rotate.' }
    @{ Id = '^6\.1$'; Why = 'Many System Administrators means many people who can read all data and change security, so least privilege reduces risk.' }
    @{ Id = '^6\.2$'; Title = 'Teams that hold'; Why = 'A role given to a team reaches every member, so an administrator or build role on a default team or on a team with guests grants far more access than it appears to.' }
    @{ Id = '^6\.2$'; Title = 'Dataverse team'; Why = 'Teams hand roles to many people at once, so how many teams exist, how large they are and which ones are empty shows where access is granted in bulk.' }
    @{ Id = '^6\.2$'; Title = 'Business unit'; Why = 'Business units are the data boundary in Dataverse, so their structure shows how well records are separated between parts of the organization.' }
    @{ Id = '^6\.3$'; Why = 'Column security keeps sensitive columns, such as personal or financial data, hidden from people who can otherwise see the rest of the record.' }
    @{ Id = '^6\.4$'; Title = 'audit retention'; Why = 'How long audit data is kept decides whether you can investigate an incident that is found months later.' }
    @{ Id = '^6\.4$'; Why = 'Auditing is the evidence trail for who accessed or changed data, and it has to be on before an incident happens.' }
    @{ Id = '^6\.5$'; Title = 'Bot Transcript Viewer'; Why = 'Holders of this role can read conversation transcripts, which can contain personal data, so the group should stay small and reviewed.' }
    @{ Id = '^6\.5$'; Why = 'Conversation transcripts can hold personal data, so retention and access should be limited to what the business needs.' }
    @{ Id = '^6\.6$'; Title = 'SAS call logging'; Why = 'Logging SAS calls to Microsoft Purview gives an audit trail of who created and used storage access links, which an investigation depends on.' }
    @{ Id = '^6\.6$'; Title = 'Shared Access Signature'; Why = 'A storage access signature is a link that opens a file to whoever holds it, so limiting which IP addresses can use one stops a leaked link from working from another network.' }
    @{ Id = '^6\.6$'; Title = 'IP firewall'; Why = 'The IP firewall rejects Dataverse requests, and replayed tokens, that come from outside the IP ranges you approve.' }
    @{ Id = '^6\.6$'; Title = 'cookie binding'; Why = 'Binding the session cookie to the sign-in IP address stops a stolen cookie from being replayed from another network.' }
    @{ Id = '^6\.6$'; Title = 'Content security policy'; Why = 'A content security policy limits what scripts, frames and connections apps can use, which reduces cross-site scripting and clickjacking risk.' }
    @{ Id = '^6\.6$'; Title = 'Session'; Why = 'Session and inactivity timeouts limit how long an unattended or hijacked session stays usable.' }
    @{ Id = '^6\.6$'; Why = 'These environment settings narrow who can reach Dataverse and for how long, which limits the damage from stolen credentials or sessions.' }
    @{ Id = '^6\.7$'; Why = 'Virtual network injection keeps Dataverse and connector traffic on your private network.' }
    @{ Id = '^6\.8$'; Why = 'Customer-managed keys give you control over the encryption keys protecting regulated data.' }
    @{ Id = '^6\.9$'; Why = 'Longer backup retention gives you more recovery options after accidental deletion or corruption of production data.' }
    @{ Id = '^7\.1$'; Title = 'default environment'; Why = 'Sharing limits keep apps in the default environment from spreading across the tenant without review.' }
    @{ Id = '^7\.1$'; Title = 'solution checker'; Why = 'Managed Environments add sharing limits and solution checker enforcement, which control what makers can share and what reaches production.' }
    @{ Id = '^7\.[12]$'; Why = 'Sharing with Everyone exposes apps and connections to the whole organization, including guests where allowed.' }
    @{ Id = '^7\.4$'; Why = 'Unowned or long-unchanged apps keep live connections and access without anyone maintaining them.' }
    @{ Id = '^7\.5$'; Why = 'Code apps run custom code outside the low-code guardrails, so they need review and an allow-list.' }
    @{ Id = '^7\.6$'; Title = 'enforcement'; Why = 'Enforcement turns solution checker from advice into a gate, so risky solutions are caught on import instead of in production.' }
    @{ Id = '^7\.6$'; Why = 'Solution checker finds security and quality issues before solutions reach production.' }
    @{ Id = '^7\.9$'; Why = 'Anonymous Power Pages sites are exposed to the internet, so site visibility and table permissions must be deliberate.' }
    @{ Id = '^8\.1$'; Title = 'Orphaned'; Why = 'Flows owned by deleted or disabled accounts can fail or keep running with no one accountable.' }
    @{ Id = '^8\.1$'; Title = 'rule'; Why = 'Flow rules in the environment group apply the same automation limits to every environment in it.' }
    @{ Id = '^8\.1$'; Why = 'Business-critical flows in the default environment lack ownership, isolation and lifecycle control.' }
    @{ Id = '^8\.2$'; Why = 'A flow started by an HTTP request can be called by anyone who has the URL, so access and input need to be restricted.' }
    @{ Id = '^8\.3$'; Why = 'Secrets stored in flow definitions can be read by anyone with access to the flow and are hard to rotate.' }
    @{ Id = '^8\.4$'; Why = 'Resubmitting a run restarts it with the data of the original run, so letting other people resubmit runs lets them reach data they might not otherwise see.' }
    @{ Id = '^8\.5$'; Why = 'A secret that an action returns is written to the run history and the audit logs unless secure outputs is on, so everyone who can open the run could read it.' }
    @{ Id = '^8\.6$'; Title = 'unencrypted HTTP'; Why = 'A request sent over http:// is not encrypted in transit, so anyone on the network path can read or change the data and any credentials in it.' }
    @{ Id = '^8\.6$'; Title = 'service endpoints'; Why = 'A service endpoint or webhook sends Dataverse record data to another system whenever something changes, so each destination should be known and approved.' }
    @{ Id = '^8\.6$'; Why = 'Flows and apps that send data to external services can move business data outside approved boundaries.' }
    @{ Id = '^8\.8$'; Why = 'A suspended flow usually means repeated failures, so the process it automates is silently not running.' }
    @{ Id = '^9\.1$'; Title = 'multitenant'; Why = 'An agent open to other Microsoft Entra tenants can be used by people outside your organization, so each one should be a deliberate choice.' }
    @{ Id = '^9\.1$'; Title = 'sign.in'; Why = 'When sign-in waits until a topic asks for it, anyone can start a conversation, so agents that reach sensitive data should require sign-in first.' }
    @{ Id = '^9\.1$'; Why = 'Agents without authentication answer anyone, so they must not be able to reach internal knowledge or actions.' }
    @{ Id = '^9\.[23]$'; Why = 'Open and website channels expose agents to the internet, where an unauthenticated agent can leak data or be abused.' }
    @{ Id = '^9\.4$'; Title = 'sharing limits'; Why = 'Sharing limits control how widely an agent spreads and whether owners can add editors without an admin.' }
    @{ Id = '^9\.4$'; Why = 'Sharing an agent tenant-wide puts it in front of every user, guests included.' }
    @{ Id = '^9\.6$'; Title = 'Microsoft 365 Copilot web search'; Why = 'Web search lets Copilot use public web content, which Microsoft Learn says is handled under different terms than your Microsoft 365 data, so decide on purpose whether it is allowed.' }
    @{ Id = '^9\.6$'; Title = 'AI feature settings'; Why = 'Copilot and AI assistance features can read and summarize the data in an environment, so each one should be on or off on purpose for the data it holds.' }
    @{ Id = '^9\.6$'; Why = 'Environment group rules for Copilot settings enforce one standard for agent behavior.' }
    @{ Id = '^9\.7$'; Title = 'secret'; Why = 'Secrets written into agent topics can be read by anyone who can edit or export the agent and are hard to rotate.' }
    @{ Id = '^9\.7$'; Why = 'HTTP requests from topics send data to external endpoints that data policies may not govern.' }
    @{ Id = '^9\.8$'; Why = 'The roles that let people build and change agents decide who can alter what an agent says and does, so they should reach as few people as the work needs.' }
    @{ Id = '^9\.9$'; Why = 'Drafts, stale publishes and orphaned agents are unmanaged risk, so retire or reassign them.' }
    @{ Id = '^10\.4$'; Why = 'SharePoint knowledge without user authentication can expose internal content to anonymous users.' }
    @{ Id = '^10\.5$'; Why = 'Public websites and web search let agents answer from content nobody on your side has vetted.' }
    @{ Id = '^10\.8$'; Why = 'Allowing general model knowledge can produce answers that are not grounded in your approved content.' }
    @{ Id = '^10\.'; Why = 'Knowledge sources decide what an agent can reveal, so each one should be approved and access-controlled.' }
    @{ Id = '^11\.2$'; Title = 'Computer use'; Why = 'Computer use with stored credentials or shared machines can act with broad rights on desktops.' }
    @{ Id = '^11\.2$'; Why = 'A tool that runs as the maker gives every user of the agent the maker''s access, which breaks least privilege.' }
    @{ Id = '^11\.3$'; Why = 'Write-like actions that run as the maker or without user consent can change data without the user approving it.' }
    @{ Id = '^11\.4$'; Why = 'Autonomous agents act without a person present, so they need a reviewed identity, limits and monitoring.' }
    @{ Id = '^11\.5$'; Why = 'MCP servers and external agents extend an agent''s reach into systems you may not control.' }
    @{ Id = '^11\.8$'; Why = 'Connected agents and skills pass data between agents, so each hop needs to be trusted.' }
    @{ Id = '^11\.7$'; Title = 'unencrypted HTTP'; Why = 'A request sent over http:// is not encrypted in transit, so anyone on the network path can read or change the data and any credentials in it.' }
    @{ Id = '^11\.'; Why = 'Tools let an agent take actions, so credential mode, scope and approval decide how much damage a bad prompt can do.' }
    @{ Id = '^12\.'; Why = 'Weaker content moderation raises the chance of harmful or off-topic responses.' }
    @{ Id = '^13\.1$'; Title = 'default publisher'; Why = 'Solutions under the default publisher get a generic prefix, so their components cannot be traced to a team or product and are harder to move between environments.' }
    @{ Id = '^13\.'; Why = 'Managed solutions deployed through pipelines give repeatable, reviewable releases instead of untracked changes in production.' }
    @{ Id = '^14\.1$'; Why = 'Conversation audit logging records what agents said and did, which investigations and compliance reviews depend on.' }
    @{ Id = '^14\.3$'; Why = 'The weekly admin digest keeps new risks in front of admins without anyone having to go looking.' }
    @{ Id = '^14\.8$'; Why = 'Tracking these indicators over time shows whether governance is improving.' }
    @{ Id = '^15\.3$'; Why = 'Running out of Dataverse capacity blocks new data and can stop apps from working.' }
    @{ Id = '^15\.1$'; Title = 'Add-on capacity'; Why = 'Add-on capacity is bought once and then assigned to environments, so deciding who can assign it keeps paid capacity from being spread across environments with nobody owning the choice.' }
    @{ Id = '^15\.2$'; Title = 'Cowork'; Why = 'A spending policy is what gives people access to Cowork, so who the policies cover is who can use it, however small the credit limit is.' }
    @{ Id = '^15\.2$'; Title = 'no monthly limit'; Why = 'Without a monthly limit, pay-as-you-go use can keep growing, so a limit is the control that keeps spending predictable.' }
    @{ Id = '^15\.2$'; Title = 'policy alerts'; Why = 'Alerts tell admins that spending is near the limit, so they hear about it before the limit is reached instead of after.' }
    @{ Id = '^15\.2$'; Title = 'Credits balance'; Why = 'The balance shows how much of the purchased credits has been used, so spending does not come as a surprise.' }
    @{ Id = '^15\.2$'; Title = 'spending policies \(Microsoft 365\)'; Why = 'Spending policies decide who can use services that run on Copilot Credits and how much they can use, so they are the main access and cost control.' }
    @{ Id = '^15\.7$'; Why = 'When people can buy licenses themselves, subscriptions and costs appear outside IT, so decide per product whether that is allowed.' }
    @{ Id = '^15\.'; Why = 'Credit boundaries stop one agent or environment from draining the shared pool or causing unexpected cost.' }
    @{ Id = '^16\.1$'; Title = 'sharing'; Why = 'Sharing data with Microsoft for AI features is optional and should be a deliberate decision.' }
    @{ Id = '^16\.1$'; Title = 'CrossGeo'; Why = 'Cross-geography data movement for AI features can conflict with data-residency requirements.' }
    @{ Id = '^16\.1$'; Why = 'Where data is stored and processed affects privacy and data-residency obligations.' }
    @{ Id = '^16\.6$'; Why = 'Agents that use consumer or external connectors can send business data outside the organization.' }
    @{ Id = '^17\.6$'; Why = 'Deprecated connectors lose support, which eventually breaks the apps and flows that depend on them.' }
    @{ Id = '^17\.7$'; Title = 'rule'; Why = 'Lifecycle rules keep environments and assets from lingering after they stop being used.' }
    @{ Id = '^17\.7$'; Why = 'Quarantine lets you isolate a risky app, flow or agent quickly while you investigate.' }
    @{ Id = '^18\.[67]$'; Why = 'Credit consumption shows which agents cost money and which are idle but still exposed.' }
    @{ Id = '^18\.9$'; Title = 'Microsoft Copilot licenses'; Why = 'Licenses cost money whether or not they are used, so comparing what is bought and assigned with what is used finds seats to reclaim.' }
    @{ Id = '^18\.'; Why = 'Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.' }
)

function Get-WhyText {
    param($F)
    foreach ($r in $WhyRules) {
        if ([string]$F.Id -notmatch $r.Id) { continue }
        if ($r.ContainsKey('Title') -and [string]$F.Title -notmatch $r.Title) { continue }
        return [string]$r.Why
    }
    $cl = $script:Checklist[[string]$F.Id]
    if ($cl -and $cl.PSObject.Properties['Why'] -and $cl.Why) { return [string]$cl.Why }
    if ($TopicWhy.ContainsKey([int]$F.Topic)) { return (Get-FirstSentence ([string]$TopicWhy[[int]$F.Topic]) 220) }
    return ''
}

# ------------------------------------------------------------------ Microsoft Learn references
# Every URL below was checked and returned HTTP 200 on learn.microsoft.com when this list was written.
$LearnRoot = 'https://learn.microsoft.com/en-us/'
$Learn = @{
    AdminBP        = @('Power Platform governance overview and strategy', 'power-platform/guidance/adoption/admin-best-practices')
    GovernScale    = @('Manage Power Platform adoption at scale', 'power-platform/guidance/adoption/govern-at-scale')
    AdminRoles     = @('Use service admin roles to manage your tenant', 'power-platform/admin/use-service-admin-role-manage-tenant')
    PIM            = @('Use Entra Privileged Identity Management in the admin center', 'power-platform/admin/manage-high-privileged-admin-roles')
    EntraRoleBP    = @('Best practices for Microsoft Entra roles', 'entra/identity/role-based-access-control/best-practices')
    CA             = @('Microsoft Entra Conditional Access overview', 'entra/identity/conditional-access/overview')
    CATemplates    = @('Conditional Access templates', 'entra/identity/conditional-access/concept-conditional-access-policy-common')
    TenantSettings = @('Tenant settings', 'power-platform/admin/tenant-settings')
    CrossTenant    = @('Restrict cross-tenant inbound and outbound access', 'power-platform/admin/cross-tenant-restrictions')
    Advisor        = @('Actions overview (Advisor recommendations)', 'power-platform/admin/power-platform-advisor')
    Inventory      = @('Power Platform inventory', 'power-platform/admin/power-platform-inventory')
    InventoryApi   = @('Power Platform inventory API', 'power-platform/admin/inventory-api')
    EnvOverview    = @('Power Platform environments overview', 'power-platform/admin/environments-overview')
    EnvStrategy    = @('Develop a tenant environment strategy', 'power-platform/guidance/adoption/environment-strategy')
    SecureDefault  = @('Secure the default environment', 'power-platform/guidance/adoption/secure-default-environment')
    EnvCreate      = @('Control who can create and manage environments', 'power-platform/admin/control-environment-creation')
    EnvGroups      = @('Environment groups', 'power-platform/admin/environment-groups')
    EnvGroupRules  = @('Rules for environment groups', 'power-platform/admin/environment-groups-rules')
    Routing        = @('Environment routing', 'power-platform/admin/default-environment-routing')
    ManagedOverview = @('Managed Environments overview', 'power-platform/admin/managed-environment-overview')
    ManagedEnable  = @('Enable Managed Environments', 'power-platform/admin/managed-environment-enable')
    SharingLimits  = @('Limit sharing in Managed Environments', 'power-platform/admin/managed-environment-sharing-limits')
    UsageInsights  = @('Usage insights', 'power-platform/admin/managed-environment-usage-insights')
    SolutionChecker = @('Solution checker enforcement', 'power-platform/admin/managed-environment-solution-checker')
    DLP            = @('Data policies', 'power-platform/admin/wp-data-loss-prevention')
    DlpStrategy    = @('Implement a data policy strategy', 'power-platform/guidance/adoption/dlp-strategy')
    ConnClass      = @('Connector classification', 'power-platform/admin/dlp-connector-classification')
    CustomConn     = @('Data policies for custom connectors', 'power-platform/admin/dlp-custom-connector-parity')
    EndpointFilter = @('Connector endpoint filtering', 'power-platform/admin/connector-endpoint-filtering')
    SecOverview    = @('Power Platform security overview', 'power-platform/admin/security/security-overview')
    SecRoles       = @('Security roles for Dataverse', 'power-platform/admin/database-security')
    Auditing       = @('Manage Dataverse auditing', 'power-platform/admin/manage-dataverse-auditing')
    AdminLogs      = @('View admin activity logs in Microsoft Purview', 'power-platform/admin/activity-logging-auditing/activity-logs-power-platform-admin')
    CMK            = @('Manage your customer-managed encryption key', 'power-platform/admin/customer-managed-key')
    VNet           = @('Azure Virtual Network support', 'power-platform/admin/vnet-support-overview')
    Backup         = @('Back up and restore environments', 'power-platform/admin/backup-restore-environments')
    Capacity       = @('Dataverse capacity-based storage', 'power-platform/admin/capacity-storage')
    Regions        = @('Choose the region when setting up an environment', 'power-platform/admin/regions-overview')
    DataShare      = @('FAQ: optional data sharing for Copilot AI features', 'power-platform/faqs-copilot-data-sharing')
    CopilotRegions = @('Move data across regions for Copilots and AI agents', 'power-platform/admin/geographical-availability-copilot')
    ALM            = @('Solution concepts for ALM', 'power-platform/alm/solution-concepts-alm')
    Pipelines      = @('Pipelines in Power Platform', 'power-platform/alm/pipelines')
    ShareApp       = @('Share a canvas app', 'power-apps/maker/canvas-apps/share-app')
    CodeApps       = @('Power Apps code apps', 'power-apps/developer/code-apps/overview')
    PagesSecurity  = @('Power Pages security', 'power-pages/security/power-pages-security')
    SiteVisibility = @('Site visibility in Power Pages', 'power-pages/security/site-visibility')
    PagesBP        = @('Power Pages security best practices', 'power-pages/security/security-best-practices')
    PagesAdmin     = @('Manage website security from the admin center', 'power-pages/admin/admin-center-security')
    HttpAuth       = @('Add OAuth authentication for HTTP request triggers', 'power-automate/oauth-authentication')
    SecureInputs   = @('Secure data used in cloud flows', 'power-automate/guidance/coding-guidelines/use-secure-inputs-outputs-triggers')
    FlowLimits     = @('Limits of automated, scheduled, and instant flows', 'power-automate/limits-and-config')
    KeyVaultEnv    = @('Environment variables for Azure Key Vault secrets', 'power-apps/maker/data-platform/environmentvariables-azure-key-vault-secrets')
    Secrets        = @('Recommendations for protecting application secrets', 'power-platform/well-architected/security/application-secrets')
    CSSecurity     = @('Copilot Studio security and governance', 'microsoft-copilot-studio/security-and-governance')
    CSGuidance     = @('Manage your Copilot Studio projects', 'microsoft-copilot-studio/guidance/sec-gov-intro')
    CSAuth         = @('Configure user authentication', 'microsoft-copilot-studio/configuration-end-user-authentication')
    CSWeb          = @('Configure web and Direct Line channel security', 'microsoft-copilot-studio/configure-web-security')
    CSChannels     = @('Publish and deploy your agent: key concepts', 'microsoft-copilot-studio/publication-fundamentals-publish-channels')
    CSDlp          = @('Configure data policies for agents', 'microsoft-copilot-studio/admin-data-loss-prevention')
    CSShare        = @('Share agents with other users', 'microsoft-copilot-studio/admin-share-bots')
    CSKnowledge    = @('Knowledge sources summary', 'microsoft-copilot-studio/knowledge-copilot-studio')
    CSSharePoint   = @('Add SharePoint as a knowledge source', 'microsoft-copilot-studio/knowledge-add-sharepoint')
    CSPublicWeb    = @('Add a public website as a knowledge source', 'microsoft-copilot-studio/knowledge-add-public-website')
    CSGenAnswers   = @('FAQ for generative answers', 'microsoft-copilot-studio/faqs-generative-answers')
    CSTools        = @('Add tools to custom agents', 'microsoft-copilot-studio/add-tools-custom-agent')
    CSMcp          = @('Connect an agent to an MCP server', 'microsoft-copilot-studio/mcp-add-existing-server-to-agent')
    CSComputerUse  = @('Computer use in Copilot Studio', 'microsoft-copilot-studio/computer-use')
    CSTriggers     = @('Event trigger overview', 'microsoft-copilot-studio/authoring-triggers-about')
    CSOtherAgents  = @('Add other agents overview', 'microsoft-copilot-studio/authoring-add-other-agents')
    CSQuarantine   = @('Quarantine agents with the Power Platform API', 'microsoft-copilot-studio/admin-api-quarantine')
    CSTranscripts  = @('Control transcript access and retention', 'microsoft-copilot-studio/admin-transcript-controls')
    CSAnalytics    = @('Monitor agent performance', 'microsoft-copilot-studio/analytics-overview')
    CSSolutions    = @('Create and manage custom solutions', 'microsoft-copilot-studio/authoring-solutions-overview')
    CSCredits      = @('Manage Copilot Credits and capacity', 'power-platform/admin/manage-copilot-studio-copilot-credits-capacity')
    CSBilling      = @('Billing rates and management', 'microsoft-copilot-studio/requirements-messages-management')
    CSGovernCredit = @('Govern Copilot Credit consumption', 'microsoft-copilot-studio/guidance/govern-credit-consumption')
    CSDataMove     = @('Configure data movement across geographic locations', 'microsoft-copilot-studio/manage-data-movement-outside-us')
    IpFirewall     = @('IP firewall in Power Platform environments', 'power-platform/admin/ip-firewall')
    CookieBinding  = @('Safeguard Dataverse sessions with IP cookie binding', 'power-platform/admin/block-cookie-replay-attack')
    GuestAccess    = @('Control guest access in Power Platform environments', 'power-platform/admin/security/guest-access')
    CSP            = @('Content security policy', 'power-platform/admin/content-security-policy')
    SessionMgmt    = @('Security enhancements for user sessions and access management', 'power-platform/admin/user-session-management')
    PrivacySecurity = @('Manage privacy and security settings', 'power-platform/admin/settings-privacy-security')
    IdentityAccess = @('Identity and access management', 'power-platform/admin/security/identity-access-management')
    ReactiveGov    = @('Implement reactive governance controls', 'power-platform/guidance/adoption/reactive-governance')
    WelcomeContent = @('Maker welcome content', 'power-platform/admin/welcome-content')
    CSMultitenant  = @('Multitenant mode in Copilot Studio (preview)', 'microsoft-copilot-studio/multi-tenant-overview')
    GroupTeams     = @('Manage group teams', 'power-platform/admin/manage-group-teams')
    ManageTeams    = @('Teams in Dataverse', 'power-platform/admin/manage-teams')
    OwnerAccessTeams = @('Access Teams and Owner Teams for Record Sharing', 'power-apps/developer/data-platform/use-access-teams-owner-teams-collaborate-share-information')
    OwnershipSecurity = @('Ownership-based security in Microsoft Dataverse', 'power-platform/admin/wp-security-cds')
    SecRolesPrivileges = @('Security roles and privileges for Dataverse', 'power-platform/admin/security-roles-privileges')
    BusinessUnits  = @('Create or edit business units', 'power-platform/admin/create-edit-business-units')
    ColumnSecurity = @('Column-level security', 'power-platform/admin/field-level-security')
    CSSecureProject = @('Secure your Copilot Studio projects', 'microsoft-copilot-studio/guidance/sec-gov-phase3')
    BulkDelete     = @('Delete bulk records', 'power-platform/admin/delete-bulk-records')
    RegisterWebhook = @('Register a WebHook', 'power-apps/developer/data-platform/register-web-hook')
    UseWebhooks    = @('Use Webhooks to Create External Handlers for Server Events', 'power-apps/developer/data-platform/use-webhooks')
    AppUsers       = @('Manage application users in the Power Platform admin center', 'power-platform/admin/manage-application-users')
    CreateSolution = @('Create a solution in Power Apps', 'power-apps/maker/data-platform/create-solution')
    CopilotAdminCenter = @('Configure Microsoft Copilot settings in the Microsoft 365 admin center', 'copilot/implement/configure-copilot-admin-center')
    CopilotWebSearch = @('Data, privacy, and security for web search in Microsoft Copilot and Microsoft Copilot Chat', 'copilot/plan/manage-public-web-access')
    CopilotMemory  = @('Manage Copilot personalization and memory', 'copilot/manage/copilot-personalization-memory')
    EnhancedPersonal = @('Enhanced personalization control overview', 'graph/control-enhanced-personalization-privacy')
    PolicySettingApi = @('Get copilotPolicySetting', 'microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get')
    LimitedModeApi = @('copilotAdminLimitedMode resource type', 'microsoft-365/copilot/extensibility/api/admin-settings/resources/copilotadminlimitedmode')
    TeamsCopilotMeet = @('Manage Teams meeting transcription', 'microsoftteams/copilot-teams-transcription')
    TeamsCopilotCall = @('Manage Microsoft Copilot in Teams calls', 'microsoftteams/copilot-teams-calling-transcription')
    CoworkGovern   = @('Manage Copilot Cowork for your organization', 'copilot/cowork/cowork-admin-governance')
    CoworkAccess   = @('Determine access controls for Copilot Cowork', 'copilot/cowork/cowork-access')
    CoworkUsage    = @('Copilot Cowork usage', 'microsoft-365/admin/activity-reports/cowork-usage-report')
    CreditsManage  = @('Managing AI experiences enabled by usage-based billing', 'copilot/implement/usage-based-billing-manage-copilot-credits')
    CreditsOverview = @('Understand usage-based billing and cost management for Copilot Credits', 'copilot/plan/usage-based-billing-overview-copilot-credits')
    CostMgmtApi    = @('Microsoft 365 Copilot Cost Management API overview', 'microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview')
    SelfServiceCmd = @('Use AllowSelfServicePurchase for the MSCommerce PowerShell module', 'microsoft-365/commerce/subscriptions/allowselfservicepurchase-powershell')
    SelfServiceAdmin = @('Manage self-service purchases and trials (for admins)', 'microsoft-365/commerce/subscriptions/manage-self-service-purchases-admins')
    AgentAdmin     = @('Manage agents in the Microsoft 365 admin center', 'microsoft-agent-365/admin/manage-copilot-agents-integrated-apps')
    PackageApi     = @('Agent 365 Package Management API overview', 'microsoft-365/copilot/extensibility/api/admin-settings/package/overview')
    CopilotLicense = @('License options for Microsoft Copilot', 'copilot/plan/copilot-license-options')
    CopilotUsageReport = @('Microsoft Copilot usage report', 'microsoft-365/admin/activity-reports/microsoft-365-copilot-usage')
    ManageDlp      = @('Manage data policies', 'power-platform/admin/prevent-data-loss')
    LegacyAuthCA   = @('Block legacy authentication with Conditional Access', 'entra/identity/conditional-access/policy-block-legacy-authentication')
    Office365Auth  = @('Use of Office365 authentication with Microsoft Dataverse', 'power-apps/developer/data-platform/authenticate-office365-deprecation')
    SasIp          = @('Storage Shared Access Signature (SAS) IP restriction', 'power-platform/admin/security/data-storage#storage-shared-access-signature-sas-ip-restriction')
    FlowResubmit   = @('Cancel or resubmit flow runs in bulk', 'power-automate/how-tos-bulk-resubmit')
    CapacityAddOn  = @('Capacity add-ons', 'power-platform/admin/capacity-add-on')
    TrialEnv       = @('About trial environments', 'power-platform/admin/trial-environments')
    SensitiveInput = @('Manage sensitive input like passwords', 'power-automate/how-tos-use-sensitive-input')
    EncryptionWaf  = @('Recommendations for data encryption', 'power-platform/well-architected/security/encryption')
    CopilotHub     = @('Track, manage, and scale Copilot adoption in the Power Platform', 'power-platform/admin/copilot/copilot-hub')
    PagesCopilotHub = @('Copilot hub for Power Pages', 'power-pages/admin/copilot-hub')
    CSCopilotFeatures = @('Manage Copilot features in Customer Service', 'dynamics365/customer-service/administer/configure-copilot-features')
}

# First matching rule wins (checked in order); Title is an optional extra filter. Topic defaults fill up to three links.
$LearnRules = @(
    @{ Id = '^1\.3$'; Title = 'welcome content'; Links = 'WelcomeContent', 'ReactiveGov', 'EnvGroupRules' }
    @{ Id = '^1\.3$'; Links = 'EnvGroupRules', 'EnvGroups' }
    @{ Id = '^1\.5$'; Links = 'GovernScale', 'AdminBP' }
    @{ Id = '^1\.7$'; Title = 'Microsoft 365 agent'; Links = 'AgentAdmin', 'PackageApi' }
    @{ Id = '^1\.[67]$'; Links = 'Inventory', 'InventoryApi', 'CSGuidance' }
    @{ Id = '^2\.[12]$'; Links = 'AdminRoles', 'PIM', 'EntraRoleBP' }
    @{ Id = '^2\.3$'; Title = 'enhanced personalization'; Links = 'CopilotMemory', 'EnhancedPersonal', 'CopilotAdminCenter' }
    @{ Id = '^2\.3$'; Title = 'limited mode'; Links = 'LimitedModeApi', 'TeamsCopilotMeet', 'CopilotAdminCenter' }
    @{ Id = '^2\.3$'; Title = 'Teams meetings and calls'; Links = 'TeamsCopilotMeet', 'TeamsCopilotCall' }
    @{ Id = '^2\.3$'; Title = '^(Microsoft 365 Copilot|Admin Copilot)'; Links = 'CopilotAdminCenter', 'PolicySettingApi' }
    @{ Id = '^2\.3$'; Links = 'TenantSettings', 'AdminBP' }
    @{ Id = '^2\.4$'; Links = 'EnvCreate', 'TenantSettings', 'EnvStrategy' }
    @{ Id = '^2\.5$'; Links = 'CrossTenant', 'TenantSettings' }
    @{ Id = '^2\.6$'; Links = 'Advisor', 'ManagedOverview' }
    @{ Id = '^3\.1$'; Links = 'SecureDefault', 'EnvStrategy', 'Routing' }
    @{ Id = '^3\.2$'; Links = 'EnvOverview', 'Inventory' }
    @{ Id = '^3\.3$'; Links = 'SecRoles', 'ALM', 'Pipelines' }
    @{ Id = '^3\.[45]$'; Links = 'ManagedOverview', 'ManagedEnable', 'EnvStrategy' }
    @{ Id = '^3\.6$'; Links = 'Routing', 'SecureDefault' }
    @{ Id = '^3\.7$'; Links = 'EnvGroups', 'EnvGroupRules' }
    @{ Id = '^3\.9$'; Title = '^Assets in trial'; Links = 'TrialEnv', 'EnvCreate', 'EnvStrategy' }
    @{ Id = '^3\.[89]$'; Links = 'EnvOverview', 'EnvCreate', 'EnvStrategy' }
    @{ Id = '^4\.4$'; Title = 'no effective data policy'; Links = 'DlpStrategy', 'ManageDlp', 'DLP' }
    @{ Id = '^4\.6$'; Title = 'HTTP'; Links = 'EndpointFilter', 'DLP', 'ConnClass' }
    @{ Id = '^4\.6$'; Links = 'CustomConn', 'ConnClass', 'DLP' }
    @{ Id = '^4\.[78]$'; Links = 'CSDlp', 'ConnClass', 'DLP' }
    @{ Id = '^4\.'; Links = 'DLP', 'DlpStrategy', 'ConnClass' }
    @{ Id = '^5\.1$'; Title = 'legacy authentication'; Links = 'LegacyAuthCA', 'Office365Auth', 'CA' }
    @{ Id = '^5\.1$'; Links = 'CA', 'CATemplates', 'SecOverview' }
    @{ Id = '^5\.3$'; Links = 'EnvGroupRules', 'CSAuth' }
    @{ Id = '^5\.8$'; Links = 'Inventory', 'InventoryApi', 'CSQuarantine' }
    @{ Id = '^5\.7$'; Title = 'Guest access to Dataverse'; Links = 'GuestAccess', 'IdentityAccess' }
    @{ Id = '^5\.4$'; Title = 'Application users and the roles'; Links = 'AppUsers', 'SecRoles', 'SecOverview' }
    @{ Id = '^5\.10$'; Links = 'KeyVaultEnv', 'Secrets' }
    @{ Id = '^5\.[47]$'; Links = 'SecOverview', 'SecRoles' }
    @{ Id = '^6\.1$'; Links = 'SecRoles', 'SecOverview' }
    @{ Id = '^6\.2$'; Title = 'Teams that hold'; Links = 'GroupTeams', 'ManageTeams', 'SecRolesPrivileges' }
    @{ Id = '^6\.2$'; Title = 'Business unit'; Links = 'BusinessUnits', 'OwnershipSecurity' }
    @{ Id = '^6\.2$'; Links = 'ManageTeams', 'GroupTeams', 'OwnerAccessTeams' }
    @{ Id = '^6\.3$'; Links = 'ColumnSecurity', 'SecRoles' }
    @{ Id = '^6\.4$'; Links = 'Auditing', 'AdminLogs' }
    @{ Id = '^6\.5$'; Title = 'transcript retention'; Links = 'CSTranscripts', 'BulkDelete' }
    @{ Id = '^6\.5$'; Links = 'CSTranscripts', 'SecRoles' }
    @{ Id = '^6\.6$'; Title = 'SAS call logging'; Links = 'SasIp', 'AdminLogs' }
    @{ Id = '^6\.6$'; Title = 'Shared Access Signature'; Links = 'SasIp', 'PrivacySecurity', 'IdentityAccess' }
    @{ Id = '^6\.6$'; Title = 'IP firewall'; Links = 'IpFirewall', 'IdentityAccess', 'ManagedOverview' }
    @{ Id = '^6\.6$'; Title = 'cookie binding'; Links = 'CookieBinding', 'IdentityAccess', 'ManagedOverview' }
    @{ Id = '^6\.6$'; Title = 'Content security policy'; Links = 'CSP', 'PrivacySecurity' }
    @{ Id = '^6\.6$'; Title = 'Session'; Links = 'SessionMgmt', 'PrivacySecurity' }
    @{ Id = '^6\.6$'; Links = 'PrivacySecurity', 'IdentityAccess' }
    @{ Id = '^6\.7$'; Links = 'VNet', 'SecOverview' }
    @{ Id = '^6\.8$'; Links = 'CMK', 'SecOverview' }
    @{ Id = '^6\.9$'; Links = 'Backup', 'EnvOverview' }
    @{ Id = '^7\.1$'; Title = 'default environment'; Links = 'SharingLimits', 'SecureDefault', 'ReactiveGov' }
    @{ Id = '^7\.1$'; Title = 'solution checker'; Links = 'ManagedOverview', 'SharingLimits', 'SolutionChecker' }
    @{ Id = '^7\.[12]$'; Links = 'SharingLimits', 'ShareApp', 'EnvGroupRules' }
    @{ Id = '^7\.4$'; Links = 'Inventory', 'UsageInsights', 'ManagedOverview' }
    @{ Id = '^7\.5$'; Links = 'CodeApps', 'ManagedOverview' }
    @{ Id = '^7\.6$'; Title = 'enforcement'; Links = 'SolutionChecker', 'ReactiveGov', 'ALM' }
    @{ Id = '^7\.6$'; Links = 'SolutionChecker', 'ALM', 'EnvGroupRules' }
    @{ Id = '^7\.9$'; Links = 'PagesSecurity', 'SiteVisibility', 'PagesBP' }
    @{ Id = '^8\.1$'; Title = 'default environment'; Links = 'SecureDefault', 'EnvStrategy' }
    @{ Id = '^8\.1$'; Title = 'rule'; Links = 'EnvGroupRules', 'EnvGroups' }
    @{ Id = '^8\.1$'; Links = 'Inventory', 'SecureDefault' }
    @{ Id = '^8\.2$'; Links = 'HttpAuth', 'SecureInputs' }
    @{ Id = '^8\.3$'; Links = 'KeyVaultEnv', 'Secrets', 'SecureInputs' }
    @{ Id = '^8\.4$'; Links = 'FlowResubmit', 'TenantSettings' }
    @{ Id = '^8\.5$'; Links = 'SecureInputs', 'KeyVaultEnv', 'SensitiveInput' }
    @{ Id = '^8\.6$'; Title = 'unencrypted HTTP'; Links = 'EncryptionWaf', 'EndpointFilter', 'DLP' }
    @{ Id = '^8\.6$'; Title = 'service endpoints'; Links = 'UseWebhooks', 'RegisterWebhook', 'Secrets' }
    @{ Id = '^8\.6$'; Links = 'DlpStrategy', 'EndpointFilter', 'ConnClass' }
    @{ Id = '^8\.8$'; Links = 'FlowLimits', 'Advisor' }
    @{ Id = '^8\.'; Links = 'SecureInputs', 'DLP' }
    @{ Id = '^9\.1$'; Title = 'multitenant'; Links = 'CSMultitenant', 'CrossTenant', 'CSAuth' }
    @{ Id = '^9\.1$'; Links = 'CSAuth', 'CSSecurity' }
    @{ Id = '^9\.[23]$'; Links = 'CSChannels', 'CSWeb', 'CSAuth' }
    @{ Id = '^9\.4$'; Title = 'sharing limits'; Links = 'SharingLimits', 'CSShare', 'SecureDefault' }
    @{ Id = '^9\.4$'; Links = 'CSShare', 'CSSecurity' }
    @{ Id = '^9\.6$'; Title = 'Microsoft 365 Copilot web search'; Links = 'CopilotWebSearch', 'CopilotAdminCenter', 'PolicySettingApi' }
    @{ Id = '^9\.6$'; Title = 'AI feature settings'; Links = 'CopilotHub', 'PagesCopilotHub', 'CSCopilotFeatures' }
    @{ Id = '^9\.6$'; Links = 'EnvGroupRules', 'CSSecurity' }
    @{ Id = '^9\.7$'; Title = 'secret'; Links = 'KeyVaultEnv', 'Secrets', 'CSSecurity' }
    @{ Id = '^9\.7$'; Links = 'CSDlp', 'EndpointFilter', 'CSSecurity' }
    @{ Id = '^9\.9$'; Title = 'Orphaned'; Links = 'Inventory', 'CSQuarantine' }
    @{ Id = '^9\.9$'; Links = 'CSQuarantine', 'CSSolutions', 'CSSecurity' }
    @{ Id = '^9\.8$'; Links = 'CSSecureProject', 'SecRolesPrivileges', 'GroupTeams' }
    @{ Id = '^10\.4$'; Links = 'CSSharePoint', 'CSAuth', 'CSKnowledge' }
    @{ Id = '^10\.5$'; Links = 'CSPublicWeb', 'CSKnowledge' }
    @{ Id = '^10\.8$'; Links = 'CSGenAnswers', 'CSKnowledge' }
    @{ Id = '^10\.'; Links = 'CSKnowledge', 'CSSecurity' }
    @{ Id = '^11\.2$'; Title = 'Computer use'; Links = 'CSComputerUse', 'CSTools' }
    @{ Id = '^11\.4$'; Links = 'CSTriggers', 'CSTools', 'CSSecurity' }
    @{ Id = '^11\.5$'; Links = 'CSMcp', 'CSOtherAgents', 'CSTools' }
    @{ Id = '^11\.8$'; Links = 'CSOtherAgents', 'CSTools', 'CSSecurity' }
    @{ Id = '^11\.7$'; Title = 'unencrypted HTTP'; Links = 'EncryptionWaf', 'CSDlp', 'EndpointFilter' }
    @{ Id = '^11\.'; Links = 'CSTools', 'CSDlp', 'CSSecurity' }
    @{ Id = '^12\.'; Links = 'CSGenAnswers', 'CSSecurity' }
    @{ Id = '^13\.1$'; Title = 'Agents'; Links = 'CSSolutions', 'ALM' }
    @{ Id = '^13\.1$'; Title = 'default publisher'; Links = 'CreateSolution', 'ALM' }
    @{ Id = '^13\.'; Links = 'ALM', 'Pipelines', 'CSSolutions' }
    @{ Id = '^14\.1$'; Links = 'AdminLogs', 'CSTranscripts', 'CSAnalytics' }
    @{ Id = '^14\.3$'; Links = 'TenantSettings', 'EnvGroupRules' }
    @{ Id = '^14\.8$'; Links = 'GovernScale', 'AdminBP' }
    @{ Id = '^15\.1$'; Title = 'Add-on capacity'; Links = 'CapacityAddOn', 'TenantSettings' }
    @{ Id = '^15\.3$'; Links = 'Capacity', 'TenantSettings' }
    @{ Id = '^15\.2$'; Title = 'Cowork'; Links = 'CoworkAccess', 'CoworkGovern', 'CoworkUsage' }
    @{ Id = '^15\.2$'; Title = 'spending polic|Credits balance'; Links = 'CreditsManage', 'CreditsOverview', 'CostMgmtApi' }
    @{ Id = '^15\.7$'; Links = 'SelfServiceCmd', 'SelfServiceAdmin' }
    @{ Id = '^15\.'; Links = 'CSCredits', 'CSGovernCredit', 'CSBilling' }
    @{ Id = '^16\.1$'; Title = 'sharing'; Links = 'DataShare', 'CopilotRegions' }
    @{ Id = '^16\.1$'; Title = 'CrossGeo'; Links = 'CopilotRegions', 'CSDataMove', 'EnvGroupRules' }
    @{ Id = '^16\.1$'; Links = 'Regions', 'CopilotRegions', 'CSDataMove' }
    @{ Id = '^16\.6$'; Links = 'ConnClass', 'DLP', 'DlpStrategy' }
    @{ Id = '^17\.6$'; Links = 'ConnClass', 'DLP' }
    @{ Id = '^17\.7$'; Title = 'rule'; Links = 'EnvGroupRules', 'EnvGroups' }
    @{ Id = '^17\.7$'; Links = 'CSQuarantine', 'Inventory' }
    @{ Id = '^18\.[67]$'; Links = 'CSCredits', 'CSAnalytics', 'CSGovernCredit' }
    @{ Id = '^18\.9$'; Title = 'Microsoft Copilot licenses'; Links = 'CopilotLicense', 'CopilotUsageReport' }
    @{ Id = '^18\.'; Links = 'Advisor', 'UsageInsights', 'Inventory' }
)

$LearnTopicDefaults = @{
    1 = 'AdminBP', 'GovernScale'; 2 = 'AdminRoles', 'TenantSettings'; 3 = 'EnvOverview', 'ManagedOverview'; 4 = 'DLP', 'DlpStrategy'
    5 = 'CA', 'SecOverview'; 6 = 'SecRoles', 'Auditing'; 7 = 'SharingLimits', 'PagesSecurity'; 8 = 'SecureInputs', 'DLP'
    9 = 'CSSecurity', 'CSAuth'; 10 = 'CSKnowledge', 'CSSecurity'; 11 = 'CSTools', 'CSSecurity'; 12 = 'CSSecurity', 'CSGenAnswers'
    13 = 'ALM', 'Pipelines'; 14 = 'AdminLogs', 'CSAnalytics'; 15 = 'Capacity', 'CSCredits'; 16 = 'Regions', 'SecOverview'
    17 = 'EnvOverview', 'CSQuarantine'; 18 = 'Advisor', 'UsageInsights'
}

function Get-LearnLinks {
    param($F, [int]$Max = 3)
    $keys = New-Object System.Collections.ArrayList
    foreach ($r in $LearnRules) {
        if ([string]$F.Id -notmatch $r.Id) { continue }
        if ($r.ContainsKey('Title') -and [string]$F.Title -notmatch $r.Title) { continue }
        foreach ($k in $r.Links) { if (-not $keys.Contains($k)) { [void]$keys.Add($k) } }
        break
    }
    if ($keys.Count -lt 2 -and $LearnTopicDefaults.ContainsKey([int]$F.Topic)) {
        foreach ($k in $LearnTopicDefaults[[int]$F.Topic]) { if (-not $keys.Contains($k)) { [void]$keys.Add($k) } }
    }
    return @($keys | Where-Object { $Learn.ContainsKey($_) } | Select-Object -First $Max | ForEach-Object {
            [pscustomobject]@{ Title = $Learn[$_][0]; Url = $LearnRoot + $Learn[$_][1] }
        })
}

# ------------------------------------------------------------------ Owner routing: who fixes it and how much work it is
# Every finding gets a suggested role and an effort level, so the report can be handed to the people who act on it.
# Effort is one of: Quick win (a setting), Policy or process change, Project.
# First matching rule wins; Title is an optional extra filter, so Title-specific rules come before the generic rule for the same Id.
$OwnerRoles = @('Power Platform admin', 'Microsoft 365 / AI admin', 'Entra / identity admin', 'Security and compliance', 'Environment admin', 'Maker or asset owner', 'Governance lead')
$OwnerRules = @(
    @{ Id = '.'; Title = '^Check failed'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '.'; Title = '^Environment group rule:'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '.'; Title = '^Orphaned '; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^1\.3$'; Title = 'welcome content'; Role = 'Governance lead'; Effort = 'Policy or process change' }
    @{ Id = '^1\.3$'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^1\.7$'; Title = 'Microsoft 365 agent'; Role = 'Microsoft 365 / AI admin'; Effort = 'Policy or process change' }
    @{ Id = '^1\.[67]$'; Role = 'Governance lead'; Effort = 'Policy or process change' }
    @{ Id = '^2\.[12]$'; Role = 'Entra / identity admin'; Effort = 'Policy or process change' }
    @{ Id = '^2\.3$'; Title = '^(Microsoft 365 Copilot|Microsoft Copilot|Admin Copilot)'; Role = 'Microsoft 365 / AI admin'; Effort = 'Quick win' }
    @{ Id = '^2\.3$'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^2\.4$'; Title = 'created by non-admins'; Role = 'Governance lead'; Effort = 'Policy or process change' }
    @{ Id = '^2\.4$'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^2\.5$'; Title = 'Cross-tenant'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^2\.5$'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^2\.6$'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^3\.1$'; Title = 'renamed'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^3\.1$'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^3\.2$'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^3\.3$'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^3\.4$'; Role = 'Power Platform admin'; Effort = 'Project' }
    @{ Id = '^3\.5$'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^3\.6$'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^3\.7$'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^3\.8$'; Role = 'Environment admin'; Effort = 'Quick win' }
    @{ Id = '^3\.9$'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^4\.(3|7|12)$'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^4\.6$'; Title = 'HTTP'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^4\.'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^5\.1$'; Role = 'Entra / identity admin'; Effort = 'Policy or process change' }
    @{ Id = '^5\.3$'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^5\.4$'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^5\.7$'; Title = 'Guests cannot create'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^5\.7$'; Title = 'Guest users present'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^5\.7$'; Role = 'Environment admin'; Effort = 'Quick win' }
    @{ Id = '^5\.8$'; Title = 'Owner lookup'; Role = 'Entra / identity admin'; Effort = 'Quick win' }
    @{ Id = '^5\.8$'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^5\.10$'; Role = 'Maker or asset owner'; Effort = 'Quick win' }
    @{ Id = '^6\.1$'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^6\.2$'; Title = 'Business unit'; Role = 'Environment admin'; Effort = 'Project' }
    @{ Id = '^6\.2$'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^6\.3$'; Role = 'Security and compliance'; Effort = 'Policy or process change' }
    @{ Id = '^6\.4$'; Title = 'Dataverse checks'; Role = 'Environment admin'; Effort = 'Quick win' }
    @{ Id = '^6\.4$'; Title = 'audit retention'; Role = 'Security and compliance'; Effort = 'Policy or process change' }
    @{ Id = '^6\.4$'; Role = 'Security and compliance'; Effort = 'Quick win' }
    @{ Id = '^6\.5$'; Title = 'Who can read'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^6\.5$'; Role = 'Security and compliance'; Effort = 'Policy or process change' }
    @{ Id = '^6\.6$'; Title = 'SAS call logging'; Role = 'Environment admin'; Effort = 'Quick win' }
    @{ Id = '^6\.6$'; Title = 'Shared Access Signature'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^6\.6$'; Title = 'IP firewall'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^6\.6$'; Role = 'Environment admin'; Effort = 'Quick win' }
    @{ Id = '^6\.7$'; Role = 'Power Platform admin'; Effort = 'Project' }
    @{ Id = '^6\.8$'; Role = 'Security and compliance'; Effort = 'Project' }
    @{ Id = '^6\.9$'; Role = 'Environment admin'; Effort = 'Quick win' }
    @{ Id = '^7\.[126]$'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^7\.4$'; Title = 'inventory'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^7\.4$'; Role = 'Maker or asset owner'; Effort = 'Policy or process change' }
    @{ Id = '^7\.5$'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^7\.9$'; Title = 'creation limited|non-production'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^7\.9$'; Role = 'Maker or asset owner'; Effort = 'Policy or process change' }
    @{ Id = '^8\.1$'; Title = 'inventory'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^8\.1$'; Title = 'default environment'; Role = 'Maker or asset owner'; Effort = 'Project' }
    @{ Id = '^8\.1$'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^8\.2$'; Title = 'definition scan'; Role = 'Environment admin'; Effort = 'Quick win' }
    @{ Id = '^8\.2$'; Role = 'Maker or asset owner'; Effort = 'Quick win' }
    @{ Id = '^8\.3$'; Role = 'Maker or asset owner'; Effort = 'Policy or process change' }
    @{ Id = '^8\.4$'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^8\.5$'; Role = 'Maker or asset owner'; Effort = 'Quick win' }
    @{ Id = '^8\.6$'; Title = 'unencrypted HTTP'; Role = 'Maker or asset owner'; Effort = 'Quick win' }
    @{ Id = '^8\.6$'; Title = 'service endpoints'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^8\.6$'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^8\.8$'; Role = 'Maker or asset owner'; Effort = 'Quick win' }
    @{ Id = '^9\.1$'; Title = '^Copilot Studio agent'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^9\.1$'; Title = '^Agent access control'; Role = 'Environment admin'; Effort = 'Quick win' }
    @{ Id = '^9\.4$'; Title = 'sharing limits'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^9\.[1-5]$'; Role = 'Maker or asset owner'; Effort = 'Quick win' }
    @{ Id = '^9\.6$'; Title = 'Microsoft 365 Copilot web search'; Role = 'Microsoft 365 / AI admin'; Effort = 'Quick win' }
    @{ Id = '^9\.6$'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^9\.8$'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^9\.[79]$'; Role = 'Maker or asset owner'; Effort = 'Policy or process change' }
    @{ Id = '^10\.1$'; Role = 'Governance lead'; Effort = 'Policy or process change' }
    @{ Id = '^10\.'; Role = 'Maker or asset owner'; Effort = 'Quick win' }
    @{ Id = '^11\.1$'; Role = 'Governance lead'; Effort = 'Policy or process change' }
    @{ Id = '^11\.2$'; Title = 'Computer use'; Role = 'Environment admin'; Effort = 'Quick win' }
    @{ Id = '^11\.7$'; Title = 'unencrypted HTTP'; Role = 'Maker or asset owner'; Effort = 'Quick win' }
    @{ Id = '^11\.[234]$'; Role = 'Maker or asset owner'; Effort = 'Policy or process change' }
    @{ Id = '^11\.[58]$'; Title = 'Connected agents and code interpreter'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^11\.[58]$'; Role = 'Security and compliance'; Effort = 'Policy or process change' }
    @{ Id = '^12\.'; Role = 'Maker or asset owner'; Effort = 'Quick win' }
    @{ Id = '^13\.'; Title = 'Production environments'; Role = 'Environment admin'; Effort = 'Policy or process change' }
    @{ Id = '^13\.'; Role = 'Maker or asset owner'; Effort = 'Project' }
    @{ Id = '^14\.1$'; Title = 'management settings'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^14\.1$'; Role = 'Security and compliance'; Effort = 'Quick win' }
    @{ Id = '^14\.3$'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^14\.'; Role = 'Governance lead'; Effort = 'Policy or process change' }
    @{ Id = '^15\.3$'; Title = 'Storage warning'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^15\.1$'; Title = 'Add-on capacity'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^15\.2$'; Title = 'Cowork'; Role = 'Microsoft 365 / AI admin'; Effort = 'Policy or process change' }
    @{ Id = '^15\.2$'; Title = 'no monthly limit|policy alerts'; Role = 'Microsoft 365 / AI admin'; Effort = 'Quick win' }
    @{ Id = '^15\.2$'; Title = 'spending polic|Credits balance'; Role = 'Microsoft 365 / AI admin'; Effort = 'Policy or process change' }
    @{ Id = '^15\.7$'; Role = 'Microsoft 365 / AI admin'; Effort = 'Policy or process change' }
    @{ Id = '^15\.'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^16\.1$'; Title = 'Model data sharing'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^16\.'; Role = 'Security and compliance'; Effort = 'Policy or process change' }
    @{ Id = '^17\.6$'; Role = 'Maker or asset owner'; Effort = 'Project' }
    @{ Id = '^17\.'; Role = 'Power Platform admin'; Effort = 'Policy or process change' }
    @{ Id = '^18\.1$'; Role = 'Power Platform admin'; Effort = 'Quick win' }
    @{ Id = '^18\.7$'; Role = 'Maker or asset owner'; Effort = 'Quick win' }
    @{ Id = '^18\.9$'; Title = 'Microsoft Copilot licenses'; Role = 'Microsoft 365 / AI admin'; Effort = 'Policy or process change' }
    @{ Id = '^18\.(6|9|10)$'; Role = 'Governance lead'; Effort = 'Policy or process change' }
    @{ Id = '^18\.'; Role = 'Maker or asset owner'; Effort = 'Policy or process change' }
)
# Used only when no rule above matches (a new check that has no rule yet), so no finding is ever left without an owner.
$OwnerTopicDefault = @{
    1 = 'Governance lead'; 2 = 'Power Platform admin'; 3 = 'Environment admin'; 4 = 'Power Platform admin'; 5 = 'Entra / identity admin'; 6 = 'Environment admin'
    7 = 'Maker or asset owner'; 8 = 'Maker or asset owner'; 9 = 'Maker or asset owner'; 10 = 'Maker or asset owner'; 11 = 'Maker or asset owner'; 12 = 'Maker or asset owner'
    13 = 'Maker or asset owner'; 14 = 'Security and compliance'; 15 = 'Power Platform admin'; 16 = 'Security and compliance'; 17 = 'Governance lead'; 18 = 'Governance lead'
}

function Get-OwnerRoute {
    param($F)
    foreach ($r in $OwnerRules) {
        if ([string]$F.Id -notmatch $r.Id) { continue }
        if ($r.ContainsKey('Title') -and [string]$F.Title -notmatch $r.Title) { continue }
        return [pscustomobject]@{ Role = [string]$r.Role; Effort = [string]$r.Effort }
    }
    $role = if ($OwnerTopicDefault.ContainsKey([int]$F.Topic)) { $OwnerTopicDefault[[int]$F.Topic] } else { 'Power Platform admin' }
    return [pscustomobject]@{ Role = $role; Effort = 'Policy or process change' }
}

# ------------------------------------------------------------------ Hand-off: owner outreach and tracker import files
# Which owner to contact: the owner lookup in Test-Owners fills OwnerNames, OwnerUpns and OwnerState (Deleted or Disabled).
$script:OwnerUpns = @{}
$script:OwnerState = @{}
$script:OwnerCandidates = @()
$script:HandoffEnabled = -not $SkipHandoff

# What to ask an owner for each kind of reason. First matches win; an empty action means the owner status covers it.
$OutreachActions = @(
    @{ Match = 'Owner account|No owner reported'; Action = '' }
    @{ Match = 'No authentication|without sign-in'; Action = 'require sign-in (Authenticate with Microsoft or Entra ID) or unpublish the agent' }
    @{ Match = 'hard-coded secret'; Action = 'remove the secret, store it in Key Vault and rotate it' }
    @{ Match = 'Maker credentials|as the maker'; Action = 'switch tools to end-user credentials or document the exception' }
    @{ Match = 'entire tenant|Everyone'; Action = 'share with a security group instead of the whole tenant' }
    @{ Match = 'other Microsoft Entra tenants'; Action = 'turn off multitenant access unless there is a documented need' }
    @{ Match = 'sign-in only when'; Action = 'ask users to sign in up front' }
    @{ Match = 'open channel|external channel|Open web'; Action = 'confirm the website or external channels are intended and require sign-in' }
    @{ Match = 'Autonomous|HTTP'; Action = 'review the triggers and HTTP requests and the identity the agent runs as' }
    @{ Match = 'MCP|Bot Service|External-service connector'; Action = 'confirm the external connectors, MCP actions and skills are approved' }
    @{ Match = 'co-authors'; Action = 'trim co-authors to the people who need edit access' }
    @{ Match = 'Public website|Web search|General model knowledge'; Action = 'confirm the public and web knowledge sources are approved' }
    @{ Match = 'content moderation'; Action = 'raise content moderation' }
    @{ Match = 'Never published|Not published|Not modified'; Action = 'confirm it is still needed and archive or delete it if not' }
)

# Apps and flows that are dormant or have no owner. Test-Owners only keeps the orphaned ones, so these are saved while the inventory is at hand.
function Get-OwnerCandidate {
    param($Apps, $Flows, $EnvMap)
    $rows = New-Object System.Collections.ArrayList
    foreach ($set in @(@{ Kind = 'App'; Items = $Apps }, @{ Kind = 'Flow'; Items = $Flows })) {
        foreach ($r in @($set.Items)) {
            $owner = [string](Get-Prop $r 'properties.ownerId' '')
            $days = Get-DaysSince (Get-Prop $r 'properties.lastModifiedAt' '')
            $reasons = New-Object System.Collections.ArrayList
            if (-not $owner) { [void]$reasons.Add('No owner reported') }
            if ($days -gt $StaleDays) { [void]$reasons.Add("Not modified for $days days (may be dormant)") }
            if ($reasons.Count -eq 0) { continue }
            $envId = [string](Get-Prop $r 'properties.environmentId' '')
            [void]$rows.Add([pscustomobject]@{ Kind = $set.Kind; Name = [string](Get-Prop $r 'properties.displayName' $r.name); OwnerId = $owner; EnvId = $envId; Environment = (Get-EnvLabel $EnvMap $envId); Reasons = @($reasons) })
        }
    }
    return $rows.ToArray()
}

# Deleted or Disabled come from the owner lookup; Active means the lookup found the account; Not checked means Graph owner lookup did not run.
function Get-OwnerStatus {
    param([string]$OwnerId)
    if (-not $OwnerId) { return 'No owner reported' }
    $k = $OwnerId.ToLower()
    if ($script:OwnerState.ContainsKey($k)) { return [string]$script:OwnerState[$k] }
    if ($script:OwnerNames.Count -eq 0) { return 'Not checked' }
    return 'Active'
}

function Add-OutreachReason {
    param($Assets, [string]$Key, [string]$Kind, [string]$Name, [string]$Environment, [string]$OwnerId, [string]$Priority, [string]$Reason)
    if (-not $Assets.ContainsKey($Key)) {
        $Assets[$Key] = [pscustomobject]@{ Kind = $Kind; Name = $Name; Environment = $Environment; OwnerId = $OwnerId; Priority = 'Low'; Reasons = (New-Object System.Collections.ArrayList) }
    }
    $a = $Assets[$Key]
    if ($Reason -and -not $a.Reasons.Contains($Reason)) { [void]$a.Reasons.Add($Reason) }
    $want = [array]::IndexOf($SeverityOrder, $Priority)
    if ($want -ge 0 -and $want -lt [array]::IndexOf($SeverityOrder, $a.Priority)) { $a.Priority = $Priority }
}

# One row per owner with the assets that need attention. Assets with no usable owner (none reported, or the account was deleted)
# are grouped under one clearly labeled "No owner" row, because there is nobody to notify.
function Get-OwnerOutreach {
    param($AgentRisk)
    $assets = @{}
    $riskById = @{}
    foreach ($r in @($AgentRisk)) { if ($r.AgentId) { $riskById[([string]$r.AgentId).ToLower()] = $r } }
    foreach ($a in @($script:AgentView)) {
        $id = ([string]$a.Id).ToLower()
        $key = "agent|$id"
        $owner = [string]$a.Owner
        $risk = $riskById[$id]
        # Medium rating (15 points) and above; lower-rated agents only appear for ownership or lifecycle reasons.
        if ($risk -and [int]$risk.RiskScore -ge 15) {
            foreach ($s in @(([string]$risk.Signals) -split '; ' | Where-Object { $_ -and $_ -ne 'Owner deleted or disabled' })) {
                Add-OutreachReason -Assets $assets -Key $key -Kind 'Agent' -Name $a.Agent -Environment $a.Environment -OwnerId $owner -Priority $risk.Rating -Reason $s
            }
        }
        if (-not $owner) { Add-OutreachReason -Assets $assets -Key $key -Kind 'Agent' -Name $a.Agent -Environment $a.Environment -OwnerId $owner -Priority 'High' -Reason 'No owner reported' }
        if (-not $a.LastPublished -and (Get-DaysSince $a.Created) -gt 90) { Add-OutreachReason -Assets $assets -Key $key -Kind 'Agent' -Name $a.Agent -Environment $a.Environment -OwnerId $owner -Priority 'Low' -Reason 'Never published and older than 90 days' }
        elseif ($a.LastPublished -and (Get-DaysSince $a.LastPublished) -gt $StaleDays) { Add-OutreachReason -Assets $assets -Key $key -Kind 'Agent' -Name $a.Agent -Environment $a.Environment -OwnerId $owner -Priority 'Low' -Reason "Not published for $(Get-DaysSince $a.LastPublished) days" }
    }
    foreach ($o in @($script:OrphanedAssets)) {
        $oid = [string]$o.Owner
        $key = if ($o.Kind -eq 'Agent' -and $o.Id) { 'agent|' + ([string]$o.Id).ToLower() } else { ("$($o.Kind)|$oid|$($o.Env)|$($o.Name)").ToLower() }
        $reason = if ((Get-OwnerStatus $oid) -eq 'Disabled') { 'Owner account is disabled' } else { 'Owner account was deleted' }
        Add-OutreachReason -Assets $assets -Key $key -Kind $o.Kind -Name $o.Name -Environment (Get-EnvLabel $script:EnvMap $o.Env) -OwnerId $oid -Priority 'High' -Reason $reason
    }
    foreach ($c in @($script:OwnerCandidates)) {
        $key = ("$($c.Kind)|$($c.OwnerId)|$($c.EnvId)|$($c.Name)").ToLower()
        foreach ($reason in @($c.Reasons)) {
            Add-OutreachReason -Assets $assets -Key $key -Kind $c.Kind -Name $c.Name -Environment $c.Environment -OwnerId $c.OwnerId -Priority $(if ($reason -like 'No owner*') { 'High' } else { 'Low' }) -Reason $reason
        }
    }

    $groups = @{}
    foreach ($a in $assets.Values) {
        if ($a.Reasons.Count -eq 0) { continue }
        $gk = if ((Get-OwnerStatus $a.OwnerId) -in @('No owner reported', 'Deleted')) { 'no-owner' } else { ([string]$a.OwnerId).ToLower() }
        if (-not $groups.ContainsKey($gk)) { $groups[$gk] = New-Object System.Collections.ArrayList }
        [void]$groups[$gk].Add($a)
    }
    $assetCap = 25
    $rows = foreach ($gk in @($groups.Keys)) {
        $list = @($groups[$gk] | Sort-Object @{ Expression = { [array]::IndexOf($SeverityOrder, $_.Priority) } }, Kind, Name)
        $noOwner = ($gk -eq 'no-owner')
        $ownerId = [string]$list[0].OwnerId
        $status = if ($noOwner) { 'No owner' } else { Get-OwnerStatus $ownerId }
        $label = if ($noOwner) { 'No owner' } else { Resolve-OwnerLabel $ownerId }
        $upn = ''
        if (-not $noOwner) {
            $upn = [string]$script:OwnerUpns[$ownerId.ToLower()]
            if (-not $upn -and $label -match '^[^@\s]+@[^@\s]+$') { $upn = $label }
        }
        $reasonCount = @{}
        foreach ($a in $list) { foreach ($rs in $a.Reasons) { $reasonCount[$rs] = 1 + [int]$reasonCount[$rs] } }
        $reasonText = (@($reasonCount.Keys | Sort-Object @{ Expression = { $reasonCount[$_] }; Descending = $true }, @{ Expression = { $_ } } | Select-Object -First 12 | ForEach-Object { if ($reasonCount[$_] -gt 1) { "$_ (x$($reasonCount[$_]))" } else { $_ } })) -join '; '
        $lines = New-Object System.Collections.ArrayList
        $len = 0
        foreach ($a in $list) {
            $where = if ($a.Environment) { " [$($a.Environment)]" } else { '' }
            $line = "$($a.Kind): $($a.Name)$where - $($a.Reasons -join '; ')"
            if ($lines.Count -ge $assetCap -or ($len + $line.Length) -gt 30000) { break }
            [void]$lines.Add($line)
            $len += $line.Length + 3
        }
        $assetText = $lines -join ' | '
        if ($list.Count -gt $lines.Count) { $assetText += " | (+$($list.Count - $lines.Count) more assets not listed here; the counts in this row cover all of them)" }
        $asks = New-Object System.Collections.ArrayList
        foreach ($rule in $OutreachActions) {
            if (-not $rule.Action) { continue }
            if (@($reasonCount.Keys | Where-Object { $_ -match $rule.Match }).Count -gt 0 -and -not $asks.Contains($rule.Action)) { [void]$asks.Add($rule.Action) }
        }
        $todo = if ($asks.Count -gt 0) { (@($asks | Select-Object -First 5) -join '; ') + '.' } else { 'review the flagged items.' }
        $action = switch ($status) {
            'No owner' { "Nobody to notify: assign an owner to each asset (or retire it), then ask the new owner to $todo" }
            'Disabled' { "The owner account is disabled: ask their manager to nominate a new owner and reassign these assets, then ask the new owner to $todo" }
            'Not checked' { "Owner status was not checked (the Microsoft Graph owner lookup did not run). Confirm the owner is still active, then ask them to $todo" }
            default { "Contact the owner and ask them to $todo" }
        }
        [pscustomobject][ordered]@{
            Owner = $label; Contact = $upn; OwnerStatus = $status; HighestRisk = $list[0].Priority; AtRiskAssets = $list.Count
            Agents = @($list | Where-Object Kind -eq 'Agent').Count; Apps = @($list | Where-Object Kind -eq 'App').Count; Flows = @($list | Where-Object Kind -eq 'Flow').Count
            Environments = (@($list | ForEach-Object { $_.Environment } | Where-Object { $_ } | Sort-Object -Unique) -join '; ')
            Reasons = $reasonText; Assets = $assetText; RecommendedAction = $action; OwnerId = $(if ($noOwner) { '' } else { $ownerId })
        }
    }
    return @($rows | Sort-Object @{ Expression = { [array]::IndexOf($SeverityOrder, $_.HighestRisk) } }, @{ Expression = 'AtRiskAssets'; Descending = $true }, Owner)
}

# Tracker files are ASCII-safe: typographic punctuation becomes plain punctuation.
function ConvertTo-AsciiText {
    param([string]$Text)
    if (-not $Text) { return '' }
    return $Text.Replace([string][char]0x2018, "'").Replace([string][char]0x2019, "'").Replace([string][char]0x201C, '"').Replace([string][char]0x201D, '"').Replace([string][char]0x2013, '-').Replace([string][char]0x2014, '-').Replace([string][char]0x2026, '...').Replace([string][char]0x00A0, ' ')
}

# Tags and labels cannot hold spaces in Jira, so every value is reduced to letters, digits and hyphens.
function ConvertTo-TagText {
    param([string]$Text)
    return (([string]$Text -replace '[^A-Za-z0-9]+', '-').Trim('-'))
}

# One work item per open (Fail or Warning) action, in priority order, for Azure DevOps and Jira CSV import.
# Work Item Type and Issue Type are Task, which exists in every Azure DevOps process and Jira project type. Severity text is in Tags or Labels and in the description,
# because the Severity field exists only on some Azure DevOps work item types and an unknown column would stop the import.
function Export-WorkItem {
    param([string]$Dir, $Actions)
    $open = @($Actions | Where-Object { $_.Finding.Status -in @('Fail', 'Warning') })
    if ($open.Count -eq 0) { return }
    $adoPriority = @{ Critical = 1; High = 2; Medium = 3; Low = 4 }
    $jiraPriority = @{ Critical = 'Highest'; High = 'High'; Medium = 'Medium'; Low = 'Low' }
    $ado = New-Object System.Collections.ArrayList
    $jira = New-Object System.Collections.ArrayList
    foreach ($e in $open) {
        $f = $e.Finding
        $route = Get-OwnerRoute $f
        $why = ConvertTo-AsciiText (Get-WhyText $f)
        $found = ConvertTo-AsciiText $(if ($f.Value) { $f.Value } else { $f.Detail })
        $rec = ConvertTo-AsciiText $f.Recommendation
        $links = @(Get-LearnLinks $f)
        $related = @($e.Related | Select-Object -Skip 1)
        $title = ConvertTo-AsciiText "PPCS $($f.Id): $($f.Title)"
        if ($title.Length -gt 250) { $title = $title.Substring(0, 247) + '...' }
        $statusText = if ($f.Status -eq 'Fail') { 'Fail' } else { 'Warning' }

        $h = New-Object System.Text.StringBuilder
        [void]$h.Append("<p><b>Severity:</b> $(Format-Html $f.Severity) ($statusText) &middot; <b>Check:</b> $(Format-Html $f.Id) &middot; <b>Area:</b> $(Format-Html (ConvertTo-AsciiText $f.TopicName))</p>")
        if ($found) { [void]$h.Append("<p><b>What we found:</b> $(Format-Html $found)</p>") }
        if ($rec) { [void]$h.Append("<p><b>Recommended action:</b> $(Format-Html $rec)</p>") }
        if ($why) { [void]$h.Append("<p><b>Why:</b> $(Format-Html $why)</p>") }
        [void]$h.Append("<p><b>Suggested owner:</b> $(Format-Html $route.Role) &middot; <b>Effort:</b> $(Format-Html $route.Effort)</p>")
        if ($related.Count -gt 0) { [void]$h.Append("<p><b>Also counted in:</b> $(Format-Html ($related -join ', '))</p>") }
        if ($links.Count -gt 0) { [void]$h.Append('<p><b>Microsoft Learn:</b> ' + ((@($links | ForEach-Object { "<a href='$(Format-Html $_.Url)'>$(Format-Html $_.Title)</a>" })) -join '; ') + '</p>') }
        $tags = @('PPCS', "Severity-$($f.Severity)", "Area-$($f.Topic)", "Owner-$(ConvertTo-TagText $route.Role)", "Effort-$(ConvertTo-TagText $route.Effort)")
        [void]$ado.Add([pscustomobject][ordered]@{ 'Work Item Type' = 'Task'; Title = $title; Description = $h.ToString(); Priority = $adoPriority[[string]$f.Severity]; Tags = ($tags -join '; ') })

        $t = New-Object System.Collections.ArrayList
        [void]$t.Add("Severity: $($f.Severity) ($statusText)  |  Check: $($f.Id)  |  Area: $(ConvertTo-AsciiText $f.TopicName)")
        if ($found) { [void]$t.Add("What we found: $found") }
        if ($rec) { [void]$t.Add("Recommended action: $rec") }
        if ($why) { [void]$t.Add("Why: $why") }
        [void]$t.Add("Suggested owner: $($route.Role)  |  Effort: $($route.Effort)")
        if ($related.Count -gt 0) { [void]$t.Add("Also counted in: $($related -join ', ')") }
        if ($links.Count -gt 0) { [void]$t.Add("Microsoft Learn:`n" + ((@($links | ForEach-Object { "- $($_.Title): $($_.Url)" })) -join "`n")) }
        [void]$jira.Add([pscustomobject][ordered]@{
                Summary = $title; 'Issue Type' = 'Task'; Priority = $jiraPriority[[string]$f.Severity]; Description = ($t -join "`n`n")
                Labels = 'PPCS'; Labels2 = $tags[1]; Labels3 = $tags[3]; Labels4 = $tags[4]
            })
    }
    Export-SafeCsv -Rows $ado.ToArray() -Path (Join-Path $Dir 'workitems-azure-devops.csv')
    $jiraPath = Join-Path $Dir 'workitems-jira.csv'
    Export-SafeCsv -Rows $jira.ToArray() -Path $jiraPath
    # Jira reads several Labels columns of the same name as several labels, so the numbered names are only needed to build the rows.
    $jt = [System.IO.File]::ReadAllText($jiraPath)
    $eol = $jt.IndexOf("`n")
    [System.IO.File]::WriteAllText($jiraPath, (($jt.Substring(0, $eol) -replace '"Labels[0-9]"', '"Labels"') + $jt.Substring($eol)), (New-Object System.Text.UTF8Encoding($true)))
}

function Export-Handoff {
    param([string]$Dir, $Actions, $AgentRisk)
    try {
        $outreach = @(Get-OwnerOutreach -AgentRisk $AgentRisk)
        if ($outreach.Count -gt 0) { Export-SafeCsv -Rows $outreach -Path (Join-Path $Dir 'owner-outreach.csv') }
        Export-WorkItem -Dir $Dir -Actions $Actions
    }
    catch { Add-Limitation 'Hand-off exports' "owner-outreach.csv and the work-item import files could not be written: $($_.Exception.Message)" }
}

function Format-FindingCard {
    param($F)
    $actionable = $F.Status -in @('Fail', 'Warning', 'Unavailable', 'Accepted')
    $route = Get-OwnerRoute $F
    $cl = $script:Checklist[$F.Id]
    $confLabel = switch ($F.Confidence) { 'Configuration' { 'Configuration' } 'Sample' { 'Sample' } 'Heuristic' { 'Heuristic' } 'NotVerified' { 'Not verified' } default { [string]$F.Confidence } }
    $confTitle = switch ($F.Confidence) {
        'Configuration' { 'Confirmed by configuration: read directly from the service.' }
        'Sample' { 'Confirmed by sample: covers only part of the tenant (see Scope and confidence).' }
        'Heuristic' { 'Heuristic: pattern-based detection, verify before reporting.' }
        'NotVerified' { 'Not verified: the data could not be read.' }
        default { '' }
    }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<article class='finding st-$($F.Status)' id='f-$($F.Key)' data-status='$($F.Status)' data-sev='$($F.Severity)' data-area='$($F.Topic)' data-owner='$(Format-Html $route.Role)'><header class='f-top'>")
    [void]$sb.Append((Format-StatusChip $F.Status))
    if ($actionable) { [void]$sb.Append((Format-SeverityChip $F.Severity)) }
    [void]$sb.Append("<span class='fid'>$(Format-Html $F.Id)</span><h3 class='ft'>$(Format-Html $F.Title)</h3><span class='ctag c-$($F.Confidence)' title='$(Format-Html $confTitle)'>$(Format-Html $confLabel)</span><a class='perma' href='#f-$($F.Key)' title='Copy link to this finding' aria-label='Copy link to this finding'>#</a></header>")
    if ($F.Status -eq 'Accepted' -and $F.Acceptance) {
        $ac = $F.Acceptance
        $parts = New-Object System.Collections.ArrayList
        [void]$parts.Add("<b>Accepted risk</b> (was $(Format-Html $F.AcceptedFrom)). Reason: $(Format-Html $ac.Reason)")
        if ($ac.Owner) { [void]$parts.Add("Owner: $(Format-Html $ac.Owner)") }
        if ($ac.ApprovedBy) { [void]$parts.Add("Approved by $(Format-Html $ac.ApprovedBy)$(if ($ac.Approved) { ' on ' + (Format-Html $ac.Approved) })") }
        if ($ac.Expires) { [void]$parts.Add("Expires $(Format-Html $ac.Expires)") }
        if ($ac.Notes) { [void]$parts.Add("<i>$(Format-Html $ac.Notes)</i>") }
        [void]$sb.Append("<div class='accnote'>$($parts -join '. ')</div>")
    }
    $hasRec = [bool]$F.Recommendation
    $found = ''
    if ($F.Value) { $found += "<p>$(Format-Html $F.Value)</p>" }
    if ($F.Detail) { $found += "<p class='small'>$(Format-Html $F.Detail)</p>" }
    if (-not $found) { $found = "<p class='small'>No further detail.</p>" }
    $one = if ($hasRec) { '' } else { ' one' }
    [void]$sb.Append("<div class='f-body$one'><div><div class='lbl'>What we found</div>$found</div>")
    if ($hasRec) {
        $whyCard = Get-WhyText $F
        $whyHtml = if ($whyCard) { "<p class='why'><b>Why:</b> $(Format-Html $whyCard)</p>" } else { '' }
        [void]$sb.Append("<div><div class='lbl'>Recommended action</div><p>$(Format-Html $F.Recommendation)</p>$whyHtml<p class='route'><b>Suggested owner:</b> $(Format-Html $route.Role) &middot; <b>Effort:</b> $(Format-Html $route.Effort)</p></div>")
    }
    [void]$sb.Append('</div>')
    if ($F.EvidenceCount -gt 0) {
        $cols = @($F.Evidence[0].PSObject.Properties.Name | Where-Object { $_ -ne 'OwnerId' })
        $shown = @($F.Evidence | Select-Object -First $HtmlEvidenceRows)
        $file = ''
        if ($F.EvidenceFile) { $file = " <a href='$(Format-Html $F.EvidenceFile)'>Open full list (CSV)</a>" }
        $trunc = if ($F.EvidenceCount -gt $shown.Count) { " Showing the first $($shown.Count) of $($F.EvidenceCount)." } else { '' }
        [void]$sb.Append("<details class='ev'><summary>Evidence: $($F.EvidenceCount) row(s)</summary>$(Format-HtmlTable -Rows $shown -Columns $cols -Limit 12 -MoreLabel 'rows')<p class='small'>$trunc$file</p></details>")
    }
    if ($actionable -and $cl) {
        $extra = ''
        foreach ($opt in @('Why', 'Reference', 'Framework')) { if ($cl.PSObject.Properties[$opt] -and $cl.$opt) { $extra += "<dt>$opt</dt><dd>$(Format-Html $cl.$opt)</dd>" } }
        [void]$sb.Append("<details class='ctl'><summary>About this control: $(Format-Html $F.Id) $(Format-Html $cl.Feature)</summary><dl><dt>What to check</dt><dd>$(Format-Html $cl.Check)</dd><dt>How to verify</dt><dd>$(Format-Html $cl.Verify)</dd><dt>Target state</dt><dd>$(Format-Html $cl.Target)</dd>$extra</dl></details>")
    }
    $learn = @(Get-LearnLinks $F)
    if ($learn.Count -gt 0) {
        $li = ($learn | ForEach-Object { "<li><a href='$(Format-Html $_.Url)' target='_blank' rel='noopener noreferrer'>$(Format-Html $_.Title)<span aria-hidden='true'> &#8599;</span><span class='sr'> (opens Microsoft Learn in a new tab)</span></a></li>" }) -join ''
        [void]$sb.Append("<div class='learn'><span class='lbl'>Microsoft Learn</span><ul>$li</ul></div>")
    }
    $also = if (@($F.AlsoCovers).Count -gt 0) { ' &middot; Also covers ' + (Format-Html (@($F.AlsoCovers) -join ', ')) } else { '' }
    [void]$sb.Append("<footer class='f-meta'>Source: $(Format-Html $F.Source)$also</footer></article>")
    return $sb.ToString()
}

function Write-Report {
    param([string]$Dir, $Started, [switch]$AfterRedactionCheck)
    $evDir = Join-Path $Dir 'evidence'
    New-Item -ItemType Directory -Force -Path $evDir | Out-Null
    Add-EvidenceOwner
    if ($script:Redaction.Active) { Initialize-Redaction }
    Save-Evidence $evDir

    # ---- report model (everything is computed before any file is written so limitations from this stage are included)
    $coverage = @(Get-Coverage)
    $areas = @(Get-AreaStats)
    $overall = Get-OverallStats
    $startHere = @(Get-StartHereRows)
    $roadmap = Get-RoadmapBuckets
    $actions = @(Get-ActionList)
    $agentRisk = @(Get-AgentRiskRegister)
    $envProfile = @(Get-EnvironmentProfile)
    $diff = Get-BaselineDiff -Path $BaselinePath
    $health = Get-ApiHealth
    $manual = @($coverage | Where-Object { $_.Coverage -eq 'Manual' -or $_.Coverage -eq 'Attempted, unavailable' })
    $tenantLabel = if ($script:Auth.TenantGuid) { $script:Auth.TenantGuid } else { $TenantId }
    $exec = $null
    try { $exec = Get-ExecutiveOverview -Actions $actions -Overall $overall -Areas $areas -Roadmap $roadmap }
    catch { Add-Limitation 'Executive overview' "The executive overview could not be built, so it was left out: $($_.Exception.Message)" }
    $script:Executive = $exec

    # ---- machine-readable exports (existing columns first, new columns appended)
    $props = @('Key', 'Id', 'Topic', 'TopicName', 'Title', 'Status', 'Severity', 'Value', 'Detail', 'Recommendation', 'Source', 'EvidenceCount', 'EvidenceFile') +
    @(@{ Name = 'Confidence'; Expression = { $_.Confidence } }, @{ Name = 'AlsoCovers'; Expression = { @($_.AlsoCovers) -join '; ' } }, @{ Name = 'RollupKey'; Expression = { $_.RollupKey } }, @{ Name = 'LearnLinks'; Expression = { (@(Get-LearnLinks $_) | ForEach-Object { $_.Url }) -join '; ' } }, @{ Name = 'Why'; Expression = { Get-WhyText $_ } }, @{ Name = 'AcceptedFrom'; Expression = { $_.AcceptedFrom } }, @{ Name = 'AcceptedReason'; Expression = { if ($_.Acceptance) { $_.Acceptance.Reason } else { '' } } }, @{ Name = 'AcceptedOwner'; Expression = { if ($_.Acceptance) { $_.Acceptance.Owner } else { '' } } }, @{ Name = 'AcceptedApprovedBy'; Expression = { if ($_.Acceptance) { $_.Acceptance.ApprovedBy } else { '' } } }, @{ Name = 'AcceptedExpires'; Expression = { if ($_.Acceptance) { $_.Acceptance.Expires } else { '' } } })
    $props += @(@{ Name = 'OwnerRole'; Expression = { (Get-OwnerRoute $_).Role } }, @{ Name = 'Effort'; Expression = { (Get-OwnerRoute $_).Effort } })
    $flat = @($script:Findings | Select-Object -Property $props)
    Export-SafeCsv -Rows $flat -Path (Join-Path $Dir 'findings.csv')
    $jsonRows = $flat
    if ($script:Redaction.Active) { $jsonRows = Protect-Object $flat }
    ConvertTo-Json -InputObject $jsonRows -Depth 4 | Out-File -FilePath (Join-Path $Dir 'findings.json') -Encoding UTF8
    Export-SafeCsv -Rows @($script:ApiLog) -Path (Join-Path $Dir 'api-log.csv')
    if ($coverage.Count -gt 0) { Export-SafeCsv -Rows $coverage -Path (Join-Path $Dir 'checklist-coverage.csv') }
    if ($script:ExceptionsLoaded -and @($script:ExceptionRows).Count -gt 0) {
        $exRows = @($script:ExceptionRows | ForEach-Object {
                [pscustomobject][ordered]@{
                    Row = $_.Row; Id = $_.Id; TitlePattern = $_.Title; State = $_.State; FindingsAccepted = $_.Applied; Findings = $_.Findings; Was = $_.Was; Severity = $_.Severity
                    Reason = $_.Reason; Owner = $_.Owner; ApprovedBy = $_.ApprovedBy; Approved = (Format-ExceptionDate $_.Approved); Reviewed = (Format-ExceptionDate $_.Reviewed)
                    Expires = (Format-ExceptionDate $_.Expires); DaysToExpiry = $_.DaysToExpiry; Notes = (@($_.Notes) -join '; ')
                }
            })
        Export-SafeCsv -Rows $exRows -Path (Join-Path $Dir 'accepted-risks.csv')
    }
    foreach ($u in $script:Usage.Values) {
        if (@($u.Rows).Count -gt 0) { Export-SafeCsv -Rows @($u.Rows) -Path (Join-Path $Dir ('usage-' + $u.Key + '.csv')) }
    }
    # Findings register in the framework template layout (ID, Area, Finding, Evidence, Risk, Recommendation, Owner / date).
    $register = New-Object System.Collections.ArrayList
    $n = 0
    foreach ($e in @($actions | Where-Object { $_.Finding.Status -in @('Fail', 'Warning') })) {
        $n++
        $f = $e.Finding
        $route = Get-OwnerRoute $f
        $areaTxt = (@($f.Topic) + @(@($f.AlsoCovers) | ForEach-Object { ([string]$_).Split('.')[0] }) | Where-Object { $_ } | Select-Object -Unique) -join ' / '
        $evTxt = $f.Source + $(if ($f.EvidenceFile) { '; ' + $f.EvidenceFile } else { '' })
        [void]$register.Add([pscustomobject][ordered]@{
                'ID' = ('F-{0:D2}' -f $n); 'Area' = $areaTxt; 'Finding' = ((@($f.Title, $f.Value) | Where-Object { $_ }) -join ': '); 'Evidence' = $evTxt
                'Risk' = $f.Severity; 'Recommendation' = $f.Recommendation; 'Owner / date' = ''; 'Status' = $f.Status; 'Check' = $f.Id; 'Finding key' = $f.Key
                'Suggested owner' = $route.Role; 'Effort' = $route.Effort
            })
    }
    if ($register.Count -gt 0) { Export-SafeCsv -Rows $register.ToArray() -Path (Join-Path $Dir 'findings-register.csv') }
    if ($script:HandoffEnabled) { Export-Handoff -Dir $Dir -Actions $actions -AgentRisk $agentRisk }
    if ($agentRisk.Count -gt 0) { Export-SafeCsv -Rows ($agentRisk | Select-Object -Property $AgentRiskColumns) -Path (Join-Path $Dir 'agent-risk-register.csv') }
    if ($envProfile.Count -gt 0) { Export-SafeCsv -Rows ($envProfile | Select-Object -Property $EnvProfileColumns) -Path (Join-Path $Dir 'environment-profile.csv') }

    # ---- earlier runs of this tenant next to this folder: combine their statistics with this run's (the tenant configuration drift model)
    $script:DriftModel = $null
    $drift = $null
    if ($script:RunDrift) {
        try {
            $skipFlags = @{ SkipLegacyApis = [bool]$SkipLegacyApis; SkipEntra = [bool]$SkipEntra; SkipM365Copilot = [bool]$SkipM365Copilot; SkipDataverse = [bool]$SkipDataverse; SkipDeepScan = [bool]$SkipDeepScan; SkipUsage = [bool]$SkipUsage }
            $curSnap = ConvertTo-RunSnapshot -Name ([System.IO.Path]::GetFileName(([string]$Dir).TrimEnd('\', '/'))) -When $Started.ToUniversalTime() -Version $ScriptVersion -Tenant ([string]$tenantLabel) -Customer ([string]$CustomerName) -Redacted ([bool]$script:Redaction.Active) `
                -Findings @($script:Findings | ForEach-Object { ConvertTo-SlimFinding $_ }) -Kpis $script:Kpi -ApiTotal $health.Total -ApiOk $health.Ok -Scope (Get-ScopeText $skipFlags $AuthMethod) `
                -Envs $(if ($envProfile.Count -gt 0) { @(ConvertTo-CsvRowSet ($envProfile | Select-Object -Property $EnvProfileColumns)) } else { $null }) `
                -Agents $(if ($agentRisk.Count -gt 0) { @(ConvertTo-CsvRowSet ($agentRisk | Select-Object -Property $AgentRiskColumns)) } else { $null }) `
                -Tables (Get-RunTableSet -Findings $script:Findings -Memory) -IsCurrent $true
            $drift = Get-DriftModel -Dir $Dir -Current $curSnap
            $script:DriftModel = $drift
            if ($drift.Used -gt 0) {
                Export-SafeCsv -Rows @($drift.History) -Path (Join-Path $Dir 'drift-history.csv')
                $changeRows = @(Get-DriftChangeRow $drift)
                if ($changeRows.Count -gt 0) { Export-SafeCsv -Rows $changeRows -Path (Join-Path $Dir 'drift-changes.csv') }
            }
        }
        catch {
            $drift = $null
            Add-Limitation 'Drift report' "The tenant configuration drift report could not be built, so it was left out: $($_.Exception.Message)"
        }
    }
    $exSummary = $null
    if ($script:ExceptionsLoaded) {
        $er = @($script:ExceptionRows)
        $exSummary = [ordered]@{
            File = [System.IO.Path]::GetFileName($ExceptionsPath); Rows = $er.Count
            Active = @($er | Where-Object { $_.State -eq 'Active' }).Count; ExpiringSoon = @($er | Where-Object { $_.State -eq 'Expiring soon' }).Count
            Expired = @($er | Where-Object { $_.State -eq 'Expired' }).Count; Invalid = @($er | Where-Object { $_.State -eq 'Invalid' }).Count
            NoOpenFinding = @($er | Where-Object { $_.State -in @('No match', 'Nothing to accept') }).Count; AcceptedFindings = $overall.Accepted
        }
    }
    $summaryCounts = [ordered]@{ Total = $overall.Total }
    foreach ($k in $overall.Counts.Keys) { $summaryCounts[$k] = $overall.Counts[$k] }
    $riskSummary = $null
    if ($exec) {
        $riskSummary = [ordered]@{
            Level = $exec.Fix.Level; UrgentFixes = $exec.Fix.Urgent; HighRiskFixes = $exec.Fix.High; RecommendedFixes = $exec.Fix.Fixes; UrgentOrHighPercent = $exec.Fix.Share
            NotVerifiedCriticalHigh = $exec.Fix.Verify; QuickWinsAmongUrgentOrHigh = $exec.QuickWins
        }
    }
    $driftSummary = $null
    if ($drift -and $drift.Used -gt 0) {
        $tableKinds = @($DriftTables | ForEach-Object { $_.Label } | Select-Object -Unique)
        $driftSummary = [ordered]@{
            EarlierRuns = $drift.Used; FirstRun = (Format-RunDate $drift.First.When); PreviousRun = (Format-RunDate $drift.Previous.When)
            ControlsGotWorse = @($drift.Latest | Where-Object { $_.Kind -eq 'Control' -and $_.Direction -eq 'worse' }).Count
            ControlsImproved = @($drift.Latest | Where-Object { $_.Kind -eq 'Control' -and $_.Direction -eq 'better' }).Count
            ConfigurationChanges = @($drift.Latest | Where-Object { $tableKinds -contains $_.Kind }).Count
            EnvironmentChanges = @($drift.Latest | Where-Object { $_.Kind -eq 'Environment' }).Count
            AgentChanges = @($drift.Latest | Where-Object { $_.Kind -eq 'Agent' }).Count
        }
    }
    $summary = [ordered]@{
        SchemaVersion = 1; ScriptVersion = $ScriptVersion; GeneratedAt = ($Started.ToUniversalTime().ToString('s') + 'Z'); Customer = $CustomerName; Tenant = $tenantLabel; RunBy = $script:Auth.User
        Redacted = [bool]$script:Redaction.Active
        PowerShell = $PSVersionTable.PSVersion.ToString()
        Scores = [ordered]@{ Overall = $overall.Score; Band = $overall.Band.Name; Capped = $overall.Band.Capped; Provisional = $overall.Provisional; ScoredChecks = $overall.Scored; CriticalGaps = $overall.CriticalFail }
        Counts = $summaryCounts
        Areas = @($areas | Select-Object Topic, Name, Section, Score, Band, Fail, Warning,         Pass, Info, Unavailable, Accepted)
        Kpis = $script:Kpi
        Risk = $riskSummary
        Drift = $driftSummary
                Exceptions = $exSummary
        Limitations = @($script:Limitations)
        Api = [ordered]@{ Total = $health.Total; Ok = $health.Ok; Failed = $health.Failed }
        Parameters = [ordered]@{
            AuthMethod = $AuthMethod; UsageLookbackDays = $UsageLookbackDays; TopN = $TopN; StaleDays = $StaleDays; EvidenceRowLimit = $EvidenceRowLimit
            MaxDataverseEnvironments = $MaxDataverseEnvironments; MaxEnvironmentSettingsCalls = $MaxEnvironmentSettingsCalls; MaxAgentComponentsPerEnvironment = $MaxAgentComponentsPerEnvironment
            MaxFlowDefinitionsPerEnvironment = $MaxFlowDefinitionsPerEnvironment; MaxTeamsPerEnvironment = $MaxTeamsPerEnvironment; MaxEntitlementEnvironments = $MaxEntitlementEnvironments; FlowRunSampleLimit = $FlowRunSampleLimit
            MaxAppSharingEnvironments = $MaxAppSharingEnvironments; DefaultEnvironmentAssetWarnThreshold = $DefaultEnvironmentAssetWarnThreshold
            DeveloperEnvironmentDeadline = $DeveloperEnvironmentDeadline.ToString('yyyy-MM-dd'); SkipLegacyApis = [bool]$SkipLegacyApis; SkipEntra = [bool]$SkipEntra; SkipM365Copilot = [bool]$SkipM365Copilot; UseAdminModules = [bool]$UseAdminModules
            SkipDataverse = [bool]$SkipDataverse; SkipUsage = [bool]$SkipUsage; SkipDeepScan = [bool]$SkipDeepScan; SkipHandoff = [bool]$SkipHandoff; ChecklistSource = $script:ChecklistSource
            PowerPlatformApiHost = $PowerPlatformApiHost; BapApiHost = $BapApiHost; GraphHost = $GraphHost; ExceptionsFile = $(if ($ExceptionsPath) { [System.IO.Path]::GetFileName($ExceptionsPath) } else { '' })
        }
    }
    $summaryOut = $summary
    if ($script:Redaction.Active) {
        $summaryOut = Protect-Object $summary
        $summaryOut['RedactionNote'] = 'Names, accounts, IDs and URLs from the tenant were replaced with consistent pseudonyms (for example Environment 001 and User 001). Names that are common words, such as Production or Test, are not replaced. Do not use this run as the -BaselinePath for an unredacted run.'
    }
    ConvertTo-Json -InputObject $summaryOut -Depth 6 | Out-File -FilePath (Join-Path $Dir 'run-summary.json') -Encoding UTF8

    # ---- HTML
    $pages = New-Object System.Collections.ArrayList
    if ($exec) { [void]$pages.Add([pscustomobject]@{ File = 'executive-overview.html'; Label = 'Executive overview' }) }
    if ($drift -and $drift.Used -gt 0) { [void]$pages.Add([pscustomobject]@{ File = 'drift-report.html'; Label = 'Tenant drift' }) }
    $m = @{
        Started = $Started; TenantLabel = $tenantLabel; Areas = $areas; Overall = $overall; StartHere = $startHere; Roadmap = $roadmap; Actions = $actions
        AgentRisk = $agentRisk; EnvProfile = $envProfile; Diff = $diff; Health = $health; Coverage = $coverage; Manual = $manual; Register = @($register)
        Exec = $exec; Drift = $drift; Pages = $pages.ToArray()
    }
    # The extra pages are built before the report so a problem building one is listed under Limitations.
    $pageHtml = Get-InsightPage $m
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'><!--ppcs-csp--><meta name='viewport' content='width=device-width,initial-scale=1'><title>Power Platform and Copilot Studio review</title><style>$(Get-ReportCss)</style><script>$($script:JsMarker)</script></head><body>")
    [void]$sb.Append((Get-HtmlHero $m))
    # Each section is its own page. Without JavaScript the pages stay stacked, as before.
    $sections = @(
        @{ Id = 'summary'; Label = 'Summary'; Html = (Get-HtmlSummary $m) }
        if ($diff) { @{ Id = 'changes'; Label = 'Since last run'; Html = (Get-HtmlChanges $m) } }
        @{ Id = 'starthere'; Label = 'Start here'; Html = (Get-HtmlStartHere $m) }
        @{ Id = 'roadmap'; Label = 'Roadmap'; Html = (Get-HtmlRoadmap $m) }
        if ($script:ExceptionsLoaded) { @{ Id = 'accepted'; Label = 'Accepted risks'; Html = (Get-HtmlAcceptedRisk) } }
        @{ Id = 'scorecard'; Label = 'Scorecard'; Html = (Get-HtmlScorecard $m) }
        @{ Id = 'usage'; Label = 'Usage'; Html = (Get-HtmlUsage) }
        @{ Id = 'agents'; Label = 'Agents'; Html = (Get-HtmlAgents $m) }
        @{ Id = 'environments'; Label = 'Environments'; Html = (Get-HtmlEnvironments $m) }
        @{ Id = 'findings'; Label = 'All findings'; Html = (Get-HtmlFindings $m) }
        @{ Id = 'manual'; Label = 'Manual checks'; Html = (Get-HtmlManual $m) }
        @{ Id = 'appendix'; Label = 'Appendix'; Html = (Get-HtmlAppendix $m) }
    )
    $sections = @($sections | Where-Object { $_.Html })
    [void]$sb.Append((Get-HtmlNav $m $sections))
    [void]$sb.Append("<main class='wrap'><div class='sr' id='pageStatus' role='status' aria-live='polite'></div>")
    [void]$sb.Append((Get-HtmlPagedBody $sections))
    [void]$sb.Append("</main><footer class='page'><div class='aboutcard'>$(Get-HtmlAbout)</div>Generated by Invoke-PPCSReview v$ScriptVersion. Results are point-in-time and read-only.$(if ($script:Redaction.Active) { '<!--ppcs-redaction-footer-->' })</footer><script>$(Get-ReportJs)</script></body></html>")

    $html = Join-Path $Dir 'report.html'
    $htmlText = $sb.ToString()
    if ($script:Redaction.Active) {
        # The banners are added after redaction so their wording can never be changed by it.
        $htmlText = (Protect-Html $htmlText).Replace('<!--ppcs-redaction-banner-->', (Get-RedactionBanner 'Cover')).Replace('<!--ppcs-redaction-footer-->', (Get-RedactionBanner 'Footer'))
    }
    $htmlText = $htmlText.Replace('<!--ppcs-csp-->', (Get-CspMeta))
    [System.IO.File]::WriteAllText($html, $htmlText, (New-Object System.Text.UTF8Encoding($true)))
    $script:ExtraReports = [ordered]@{}
    foreach ($file in @($pageHtml.Keys)) {
        Write-HtmlPage -Path (Join-Path $Dir $file) -Html $pageHtml[$file]
        $script:ExtraReports[$file] = Join-Path $Dir $file
    }

    if ($script:Redaction.Active) {
        $check = Test-RedactionOutput -Dir $Dir
        if ($check.Count -gt 0 -and -not $AfterRedactionCheck) {
            $where = (@($check.Survivors | ForEach-Object { $_.File }) -join ', ')
            Add-Limitation 'Redaction' "The post-write redaction check found $($check.Count) value(s) that were not replaced, in: $where. Review those files before you share this folder."
            Write-Warning "Redaction check FAILED: $($check.Count) registered or unregistered value(s) survived in $where. Writing the files again with this noted as a limitation; review them before you share the folder."
            return (Write-Report -Dir $Dir -Started $Started -AfterRedactionCheck)
        }
        if ($check.Count -gt 0) {
            foreach ($s in $check.Survivors) { Write-Warning "Redaction check: $($s.Count) value(s) survived in $($s.File) ($($s.Kinds)). Review this file before you share the folder." }
        }
        else { Write-Information "Redaction check: passed. Scanned $($check.Files) file(s) for $($script:Redaction.Entries.Count) registered value(s) and the email, GUID and tenant host patterns." -InformationAction Continue }
        Export-RedactionMap -Dir $Dir
    }
    return $html
}

# ------------------------------------------------------------------ report sections
function Get-ShortText {
    param([string]$Text, [int]$Max = 170)
    if (-not $Text) { return '' }
    # In -Redact mode names are replaced before the text is cut, so a cut can never leave half a name behind.
    if ($script:Redaction.Active) { $Text = Protect-Text $Text }
    if ($Text.Length -le $Max) { return $Text }
    return $Text.Substring(0, $Max - 1).TrimEnd() + [string][char]0x2026
}

function Get-FirstSentence {
    param([string]$Text, [int]$Max = 200)
    if (-not $Text) { return '' }
    if ($script:Redaction.Active) { $Text = Protect-Text $Text }
    $mt = [regex]::Match($Text, '^.+?[.!?](\s|$)')
    if ($mt.Success -and $mt.Value.Trim().Length -le $Max) { return $mt.Value.Trim() }
    return (Get-ShortText $Text $Max)
}

function Get-FindingLink {
    param([string]$Id)
    $hit = @($script:Findings | Where-Object { $_.Id -eq $Id } | Select-Object -First 1)
    if ($hit.Count -gt 0) { return "<a href='#f-$($hit[0].Key)'>$(Format-Html $Id)</a>" }
    return (Format-Html $Id)
}

function Get-HtmlHero {
    param($M)
    $subtitle = if ($CustomerName) { "$(Format-Html $CustomerName) &middot; Security, best-practice and risk review" } else { 'Security, best-practice and risk review' }
    $by = if ($PreparedBy) { $PreparedBy } else { $script:Auth.User }
    $conf = if ($script:Redaction.Active) { '<!--ppcs-redaction-banner-->' } else { "<div class='conf'>Confidential: this report names users, environments and agents from the tenant. Share it only with people who need it.</div>" }
    return @"
<header class='hero'><div class='wrap'><p class='sub'>$subtitle</p><h1>Power Platform and Copilot Studio review</h1>
<div class='meta'><span><b>Tenant</b>$(Format-Html $M.TenantLabel)</span><span><b>Prepared by</b>$(Format-Html $by)</span><span><b>Run</b>$($M.Started.ToString('yyyy-MM-dd HH:mm'))</span><span><b>Access</b>read-only</span><span><b>Script</b>v$ScriptVersion</span></div>
$conf</div></header>
"@
}

$script:NavigatorUrl = 'https://akadrno.github.io/agent-governance-navigator-site/'

# Link only: the report never fetches from the navigator, so it stays offline-safe.
function Get-NavigatorLink {
    param([string]$Text = 'Agent Governance Navigator')
    return "<a href='$(Format-Html $script:NavigatorUrl)' target='_blank' rel='noopener noreferrer'>$(Format-Html $Text)<span aria-hidden='true'> &#8599;</span><span class='sr'> (opens in a new tab)</span></a>"
}

function Get-HtmlRelatedTool {
    return "<div class='related'><b>Related tool:</b> $(Get-NavigatorLink) is an independent web tool by GitHub user akadrno that helps you choose the Microsoft tools, admin centers and products to govern, secure and manage your agents. Use it to plan the fixes for the agent findings in this report. It is a separate third-party project, not part of this script and not an official Microsoft product; nothing in this report is fetched from it.</div>"
}

function Get-HtmlAbout {
    return @'
<div class='about-body'>
<div class='about-id'><div class='avatar' aria-hidden='true'>RR</div>
<div><div class='about-name'>Russ Rimmerman</div><div class='about-role'>Cloud Solution Architect, Microsoft</div>
<div class='about-links'><a class='alink' href='mailto:russ.rimmerman@microsoft.com'><svg viewBox='0 0 24 24' width='16' height='16' aria-hidden='true'><path fill='none' stroke='currentColor' stroke-width='1.8' stroke-linejoin='round' d='M3 6.5h18v11H3z'/><path fill='none' stroke='currentColor' stroke-width='1.8' stroke-linejoin='round' d='M3.5 7l8.5 6.5L20.5 7'/></svg>russ.rimmerman@microsoft.com</a>
<a class='alink' href='https://www.linkedin.com/in/russrimm' target='_blank' rel='noopener noreferrer'><svg viewBox='0 0 24 24' width='16' height='16' aria-hidden='true'><rect x='2.5' y='2.5' width='19' height='19' rx='3.5' fill='currentColor'/><path fill='var(--card)' d='M7 10h2.2v7H7zM8.1 6.8a1.3 1.3 0 110 2.6 1.3 1.3 0 010-2.6zM10.9 10H13v1c.4-.7 1.2-1.2 2.3-1.2 2.2 0 2.7 1.4 2.7 3.3V17h-2.2v-3.4c0-.9-.1-1.6-1.1-1.6s-1.4.7-1.4 1.6V17h-2.2z'/></svg>linkedin.com/in/russrimm</a></div></div></div>
<div class='disclaimer'><b>This is a personal project, not an official Microsoft product.</b> It is not supported or endorsed by Microsoft. Created by <a href='https://www.linkedin.com/in/russrimm' target='_blank' rel='noopener noreferrer'>Russ Rimmerman</a> (linkedin.com/in/russrimm) to help customers evaluate the current state of their overall Power Platform governance.<br><br>The script, reports, and related information are provided 'as is', without warranty of any kind, express or implied, including warranties of merchantability or fitness for a particular purpose. Findings are point-in-time informational guidance, not a guarantee of security or compliance. Validate findings against current Microsoft documentation before acting on them.<br><br><b>Next step:</b> contact your Microsoft Customer Success Account Manager (CSAM) to schedule a review of these findings with a Microsoft Cloud Solution Architect (CSA). The script itself is still an unsupported personal project; the review is a conversation about your findings, not support for the script.<br><br>Microsoft and the names of Microsoft products and services referenced here are trademarks or registered trademarks of Microsoft Corporation. Other trademarks are the property of their respective owners. Use of these names does not imply endorsement or grant rights to use trademarks or logos.</div>
'@ + (Get-HtmlRelatedTool) + '</div>'
}

function Get-HtmlNavBar {
    param($Items)
    $links = (@($Items | ForEach-Object { $cls = if ([string]$_[0] -like '#*') { '' } else { " class='pg'" }; "<a$cls href='$($_[0])'>$($_[1])</a>" })) -join ''
    return "<nav class='top' aria-label='Report sections'><div class='wrap'><div class='links'>$links</div><div class='tools'><button type='button' class='tool' id='aboutBtn' aria-haspopup='dialog'><svg viewBox='0 0 24 24' width='14' height='14' aria-hidden='true' style='vertical-align:-2px;margin-right:5px'><circle cx='12' cy='12' r='9.5' fill='none' stroke='currentColor' stroke-width='2'/><path d='M12 11v6' stroke='currentColor' stroke-width='2' stroke-linecap='round'/><circle cx='12' cy='7.5' r='1.2' fill='currentColor'/></svg>About</button><button type='button' class='tool' id='printBtn'>Print</button></div></div></nav><dialog id='aboutDlg' class='about' aria-labelledby='aboutTitle'><div class='about-head'><h2 id='aboutTitle'>About this report</h2><button type='button' class='tool' id='aboutClose' aria-label='Close about'>Close</button></div>$(Get-HtmlAbout)</dialog>"
}

function Get-HtmlNav {
    param($M, $Sections)
    $items = New-Object System.Collections.ArrayList
    foreach ($s in @($Sections)) { [void]$items.Add(@("#$($s.Id)", $s.Label)) }
    foreach ($p in @($M.Pages | Where-Object { $_ })) { [void]$items.Add(@([string]$p.File, [string]$p.Label)) }
    return (Get-HtmlNavBar $items)
}

# Wraps each section in its own page with Previous and Next links in the order of the navigation bar. The last page has no Next link.
function Get-HtmlPagedBody {
    param($Sections)
    $list = @($Sections)
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $list.Count; $i++) {
        $links = ''
        if ($i -gt 0) { $links += "<a class='pager-prev' rel='prev' href='#$($list[$i - 1].Id)'><span class='k'>Previous topic</span><span class='t'><span aria-hidden='true'>&larr; </span>$(Format-Html $list[$i - 1].Label)</span></a>" }
        if ($i -lt $list.Count - 1) { $links += "<a class='pager-next' rel='next' href='#$($list[$i + 1].Id)'><span class='k'>Next topic</span><span class='t'>$(Format-Html $list[$i + 1].Label)<span aria-hidden='true'> &rarr;</span></span></a>" }
        $pager = if ($links) { "<nav class='pager' aria-label='Previous and next topic'>$links</nav>" } else { '' }
        [void]$sb.Append("<div class='rpage' data-page='$($list[$i].Id)'>$($list[$i].Html)$pager</div>")
    }
    return $sb.ToString()
}

function Get-HtmlSummary {
    param($M)
    $o = $M.Overall
    $c = $o.Counts
    $scoreTxt = if ($null -ne $o.Score) { "$($o.Score)" } else { '&ndash;' }
    $pctMark = if ($null -ne $o.Score) { "<small style='font-size:14px'>%</small>" } else { '' }
    $ringP = if ($null -ne $o.Score) { [int]$o.Score } else { 0 }
    $cap = if ($o.Band.Capped) { "<div class='cap'>Rated no higher than Developing while a Critical gap is open.</div>" } else { '' }
    if (-not $o.Rated) { $cap += "<div class='cap'><b>Not rated:</b> only $($o.Scored) automated check(s) returned a result (at least $MinScoredChecks are needed), so no maturity band is shown. Fix the access or data problems listed in the appendix and run again.</div>" }
    elseif ($o.Provisional) { $cap += "<div class='cap'><b>Provisional:</b> $($o.UnverifiedAll) of $($o.Scored + $o.UnverifiedAll) checks could not be verified, so this rating may change once the data is available.</div>" }
    $parts = New-Object System.Collections.ArrayList
    if (-not $o.Rated) { [void]$parts.Add('Most checks could not be verified in this run, so no conclusion about the tenant should be drawn yet.') }
    elseif ($o.CriticalFail -gt 0 -or $o.HighFail -gt 0) { [void]$parts.Add("<b>$($o.CriticalFail) Critical</b> and <b>$($o.HighFail) High</b> gap(s) are open.") }
    else { [void]$parts.Add('No Critical or High gaps were found by the automated checks.') }
    if ($o.CriticalWarn -gt 0) { [void]$parts.Add("$($o.CriticalWarn) Critical control(s) are only partly met.") }
    if ($o.Unverified -gt 0) { [void]$parts.Add("$($o.Unverified) Critical or High check(s) could not be verified.") }
    if ($o.Accepted -gt 0) {
        $accSev = if ($o.AcceptedCritical -gt 0 -or $o.AcceptedHigh -gt 0) { " ($($o.AcceptedCritical) Critical, $($o.AcceptedHigh) High)" } else { '' }
        [void]$parts.Add("$($o.Accepted) accepted risk(s)$accSev are left out of the score; see <a href='#accepted'>Accepted risks</a>.")
    }
    $headline = $parts -join ' '
    $pageNote = ''
    $pg = @($M.Pages | Where-Object { $_ })
    if ($pg.Count -gt 0) { $pageNote = "<p class='small' style='margin:-8px 0 14px'>Also in this folder: " + ((@($pg | ForEach-Object { $note = if ($_.File -eq 'executive-overview.html') { ' (a short page for leadership)' } else { ' (what changed since earlier runs)' }; "<a href='$($_.File)'>$(Format-Html $_.Label)</a>$note" })) -join ' &middot; ') + '.</p>' }

    $matrix = New-Object System.Text.StringBuilder
    [void]$matrix.Append("<table class='matrix'><thead><tr><th scope='col'>Severity</th><th scope='col'>Fail</th><th scope='col'>Warning</th><th scope='col'>Not verified</th></tr></thead><tbody>")
    foreach ($sev in $SeverityOrder) {
        [void]$matrix.Append("<tr><td>$(Format-SeverityChip $sev)</td>")
        $i = 0
        foreach ($st in @('Fail', 'Warning', 'Unavailable')) {
            $i++
            $n = @($script:Findings | Where-Object { $_.Severity -eq $sev -and $_.Status -eq $st }).Count
            $cls = if ($n -eq 0) { 'h0' } else { "h$i" }
            [void]$matrix.Append("<td class='$cls'>$n</td>")
        }
        [void]$matrix.Append('</tr>')
    }
    [void]$matrix.Append('</tbody></table>')

    $legend = ''
    foreach ($p in @(@('Fail', 'i-fail', 'Fail'), @('Warning', 'i-warn', 'Warning'), @('Pass', 'i-pass', 'Pass'), @('Info', 'i-info', 'Info'), @('Unavailable', 'i-na', 'Not verified'), @('Accepted', 'i-acc', 'Accepted risk'))) {
        if ($p[0] -eq 'Accepted' -and [int]$c['Accepted'] -eq 0) { continue }
        $legend += "<li><i class='$($p[1])'></i><b>$($c[$p[0]])</b> $($p[2])</li>"
    }

    $kpiBefore = @{}
    if ($M.Diff) { foreach ($k in @($M.Diff.Kpis)) { $kpiBefore[[string]$k.Metric] = $k.Before } }
    $tiles = ''
    foreach ($k in $script:Kpi.Keys) {
        $v = $script:Kpi[$k]
        $cls = Get-KpiClass $k $v
        $pct = if ($k -match '%$') { '%' } else { '' }
        $label = ($k -replace '\s*%$', '')
        $was = if ($kpiBefore.ContainsKey($k) -and "$($kpiBefore[$k])" -ne "$v") { " <span class='delta'>was $(Format-Html $kpiBefore[$k])$pct</span>" } else { '' }
        $tiles += "<div class='tile $cls'><b>$(Format-Html $v)$pct</b><span>$(Format-Html $label)</span>$was</div>"
    }
    if ($tiles) { $tiles = "<div class='tiles' aria-label='Governance KPIs'>$tiles</div>" }

    $fix = ''
    $rank = 0
    foreach ($e in @($M.Actions | Select-Object -First 8)) {
        $rank++
        $f = $e.Finding
        $related = ''
        if (@($e.Related).Count -gt 1) { $related = " <span class='small'>Also counted in $(Format-Html ((@($e.Related | Select-Object -Skip 1)) -join ', '))</span>" }
        $val = Get-ShortText $(if ($f.Value) { $f.Value } else { $f.Detail }) 190
        $act = Get-FirstSentence $f.Recommendation 220
        $actHtml = if ($act) { "<div class='a'>$(Format-Html $act)</div>" } else { '' }
        $whyTxt = Get-WhyText $f
        if ($act -and $whyTxt) { $actHtml += "<div class='w'>$(Format-Html $whyTxt)</div>" }
        $fixRoute = Get-OwnerRoute $f
        $actHtml += "<div class='rt'><b>Suggested owner:</b> $(Format-Html $fixRoute.Role) &middot; <b>Effort:</b> $(Format-Html $fixRoute.Effort)</div>"
        $fix += "<li><span class='n'>$rank</span><div><div class='t'>$(Format-StatusChip $f.Status) $(Format-SeverityChip $f.Severity) <a href='#f-$($f.Key)'>$(Format-Html $f.Title)</a> <span class='fid'>$(Format-Html $f.Id)</span>$related</div><div class='v'>$(Format-Html $val)</div>$actHtml</div></li>"
    }
    $fixHtml = if ($fix) { "<ol class='fixlist'>$fix</ol><p class='small' style='margin-top:10px'>$(@($M.Actions).Count) item(s) need action or verification. The roadmap below groups all of them.</p>" } else { '<p>No open gaps were found by the automated checks.</p>' }

    $autoCov = @($M.Coverage | Where-Object { $_.Coverage -like 'Automated*' }).Count
    $covTotal = @($M.Coverage).Count
    $covPct = if ($covTotal -gt 0) { [int][math]::Round(100 * $autoCov / $covTotal, 0) } else { 0 }
    $okPct = if ($M.Health.Total -gt 0) { [int][math]::Round(100 * $M.Health.Ok / $M.Health.Total, 0) } else { 100 }
    $confCounts = [ordered]@{ Configuration = 0; Sample = 0; Heuristic = 0; NotVerified = 0 }
    foreach ($f in $script:Findings) { if ($confCounts.Contains([string]$f.Confidence)) { $confCounts[[string]$f.Confidence] = 1 + [int]$confCounts[[string]$f.Confidence] } }
    $tot = [math]::Max(1, $o.Total)
    $confRows = ''
    foreach ($p in @(@('Configuration', 'Confirmed by configuration'), @('Sample', 'Confirmed by sample'), @('Heuristic', 'Heuristic (verify)'), @('NotVerified', 'Not verified'))) {
        $n = [int]$confCounts[$p[0]]
        $confRows += "<div class='row'><span>$($p[1])</span><div class='mbar'><i style='width:$([int][math]::Round(100 * $n / $tot, 0))%'></i></div><b>$n</b></div>"
    }
    $covNote = if ($covTotal -eq 0) { "<p class='small'>Checklist file not found, so coverage is not calculated.</p>" } else { "<p class='small'>$($covTotal - $autoCov) checklist item(s) need a manual review (see Manual checks).</p>" }
    $lims = New-Object System.Collections.ArrayList
    [void]$lims.Add('Point-in-time, read-only snapshot. A Pass means the specific automated test passed, not that the whole checklist item is met.')
    [void]$lims.Add('Advisor-based usage covers managed environments only; flow runs and app sharing counts are sampled.')
    foreach ($l in @($script:Limitations | Group-Object Text | ForEach-Object { $_.Group[0] })) { [void]$lims.Add("$($l.Area): $($l.Text)") }
    if ($c.Unavailable -gt 0) { [void]$lims.Add("$($c.Unavailable) finding(s) could not be verified; treat them as unknown, not as passes (see Data collection health in the appendix).") }
    $limHtml = '<ul>' + ((@($lims | Select-Object -First 8) | ForEach-Object { "<li>$(Format-Html $_)</li>" }) -join '') + '</ul>'
    if ($lims.Count -gt 8) { $limHtml += "<details><summary class='small'>$($lims.Count - 8) more</summary><ul>" + ((@($lims | Select-Object -Skip 8) | ForEach-Object { "<li>$(Format-Html $_)</li>" }) -join '') + '</ul></details>' }

    return @"
<section class='panel' id='summary'><h2>Executive summary</h2><p class='lead'>Where the tenant stands, what to fix first, and how much to trust the result.</p>$pageNote
<div class='grid g3'>
<div class='box'><h3>Overall maturity</h3><div class='verdict b-$($o.Band.Key)'><div class='ring' style='--p:$ringP'><span>$scoreTxt$pctMark</span></div><div><div class='big bandtxt'>$(Format-Html $o.Band.Name)</div>$cap<div class='small' style='margin-top:6px'>Score = points / (2 x scored checks): Pass 2, Warning 1, Fail 0. Bands: At risk below 40, Developing 40-69, Established 70-89, Leading 90+.</div></div></div><p class='headline'>$headline</p></div>
<div class='box'><h3>Findings by status</h3><div class='donutbox'>$(Format-DonutSvg $c $o.Total)<ul class='legend'>$legend</ul></div></div>
<div class='box'><h3>Open items by severity</h3>$($matrix.ToString())</div>
</div>
$tiles
<h3>Fix these first</h3>$fixHtml
<h3>Scope and confidence</h3>
<div class='grid g2 scope'><div class='box'><h3>How complete is this picture</h3><div class='meter'><div class='row'><span>Checklist items covered by automation</span><div class='mbar'><i style='width:$covPct%'></i></div><b>$autoCov / $covTotal</b></div><div class='row'><span>API calls that succeeded</span><div class='mbar'><i style='width:$okPct%'></i></div><b>$($M.Health.Ok) / $($M.Health.Total)</b></div>$confRows</div>$covNote</div>
<div class='box'><h3>Limitations to keep in mind</h3>$limHtml</div></div>
</section>
"@
}

function Get-HtmlChanges {
    param($M)
    $d = $M.Diff
    $when = if ($d.When) { Format-Html (ConvertTo-CellText $d.When) } else { 'an earlier run' }
    $scoreNote = ''
    if ($null -ne $d.BeforeScore -and $null -ne $M.Overall.Score) {
        $delta = [int]$M.Overall.Score - [int]$d.BeforeScore
        $sign = if ($delta -gt 0) { '+' } else { '' }
        $scoreNote = " Overall score $($d.BeforeScore)% to $($M.Overall.Score)% ($sign$delta points)."
    }
    $cards = "<div class='diffgrid'>"
    foreach ($p in @(@('New', 'New problems', $d.New.Count), @('Regressed', 'Got worse', $d.Regressed.Count), @('Improved', 'Improved', $d.Improved.Count), @('Resolved', 'Resolved', $d.Resolved.Count), @('Unchanged', 'Unchanged', $d.Unchanged))) {
        $cards += "<div class='mini'><b>$($p[2])</b><span>$($p[1])</span></div>"
    }
    if (@($d.Accepted).Count -gt 0) { $cards += "<div class='mini'><b>$(@($d.Accepted).Count)</b><span>Risks accepted</span></div>" }
    $cards += '</div>'
    $lists = ''
    foreach ($p in @(@('Regressed', 'Findings that got worse', $d.Regressed), @('New', 'New problems', $d.New), @('Improved', 'Findings that improved', $d.Improved), @('Resolved', 'Findings resolved', $d.Resolved), @('Accepted', 'Risks accepted since the last run', $d.Accepted), @('Gone', 'No longer reported (check was not run or no longer applies)', $d.Gone))) {
        $rows = @($p[2] | Select-Object Id, Title, Was, Now, Severity)
        if ($rows.Count -gt 0) { $lists += "<details><summary>$($p[1]) ($($rows.Count))</summary>$(Format-HtmlTable -Rows $rows -Columns @('Id', 'Title', 'Was', 'Now', 'Severity') -Limit 15 -MoreLabel 'rows')</details>" }
    }
    $kp = ''
    if (@($d.Kpis).Count -gt 0) { $kp = "<h3>Governance KPIs</h3>$(Format-HtmlTable -Rows @($d.Kpis) -Columns @('Metric', 'Before', 'Now', 'Change'))" }
    return "<section class='panel' id='changes'><h2>Since the last run</h2><p class='lead'>Compared with the run from $when.$scoreNote Findings are matched on check ID and title.</p>$cards$lists$kp</section>"
}

function Get-HtmlStartHere {
    param($M)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<section class='panel' id='starthere'><h2>Start here: the highest-value checks</h2><p class='lead'>If time is short, these cover the controls that most often turn a configuration gap into a data exposure or an uncontrolled action. Each row rolls up the automated findings that map to it. The last two rank by real usage.</p>")
    [void]$sb.Append("<div class='tablewrap'><table class='data st'><thead><tr><th>#</th><th>Check</th><th>Result</th><th>What we found</th><th>Area</th><th>Checklist items</th></tr></thead><tbody>")
    foreach ($r in $M.StartHere) {
        $w = $r.Worst
        if ($w) {
            $txt = if ($w.Value) { $w.Value } else { $w.Detail }
            $found = "$(Format-Html (Get-ShortText $txt 170))<a class='go' href='#f-$($w.Key)'>details</a>"
            if (@($r.ManualIds).Count -gt 0) { $found += "<div class='small'>Also review manually: $(Format-Html ((@($r.ManualIds)) -join ', '))</div>" }
        }
        else { $found = "<span class='small'>Not automated. Review manually.</span>" }
        $res = if ($r.Status -eq 'Manual') { "<span class='chip s-Manual'>Manual</span>" } else { Format-StatusChip $r.Status }
        if ($r.Unverified -gt 0 -and $r.Status -ne 'Unavailable') { $res += "<div class='small'>$($r.Unverified) not verified</div>" }
        $ids = (@($r.Ids | ForEach-Object { Get-FindingLink $_ })) -join ', '
        [void]$sb.Append("<tr><td>$($r.N)</td><td><b>$(Format-Html $r.Check)</b><div class='small'>$(Format-Html $r.Question)</div></td><td>$res</td><td class='found'>$found</td><td><a href='#area-$($r.Area)'>$($r.Area)</a></td><td>$ids</td></tr>")
    }
    [void]$sb.Append('</tbody></table></div></section>')
    return $sb.ToString()
}

function Get-HtmlRoadmap {
    param($M)
    $defs = @(
        @{ K = 'Contain'; T = 'Contain'; W = 'Days 0-30'; D = 'Critical gaps and partly met critical controls' }
        @{ K = 'Standardize'; T = 'Standardize'; W = 'Days 31-60'; D = 'High-severity items and medium gaps' }
        @{ K = 'Automate'; T = 'Automate and measure'; W = 'Days 61-90'; D = 'Medium partials and low gaps' }
        @{ K = 'Optimize'; T = 'Optimize'; W = 'Beyond 90 days'; D = 'Low-severity improvements' }
    )
    $cols = ''
    foreach ($d in $defs) {
        $items = @($M.Roadmap[$d.K])
        $li = foreach ($e in $items) {
            $f = $e.Finding
            $verify = if ($f.Status -eq 'Unavailable') { 'Verify: ' } else { '' }
            $also = if (@($e.Related).Count -gt 1) { " <span class='small'>(+$(@($e.Related).Count - 1) related)</span>" } else { '' }
            $rt = Get-OwnerRoute $f
            "<li><div><span class='id'>$(Format-Html $f.Id)</span><a href='#f-$($f.Key)'>$verify$(Format-Html $f.Title)</a>$also<div class='rt'>$(Format-Html $rt.Role) &middot; $(Format-Html $rt.Effort)</div></div>$(Format-StatusChip $f.Status)</li>"
        }
        $li = @($li)
        $body = if ($li.Count -eq 0) { "<p class='small'>Nothing in this window.</p>" } else { '<ul>' + (($li | Select-Object -First 6) -join '') + '</ul>' }
        if ($li.Count -gt 6) { $body += "<details><summary>$($li.Count - 6) more</summary><ul>" + (($li | Select-Object -Skip 6) -join '') + '</ul></details>' }
        $cols += "<div class='rcol'><h3>$($d.T) <span class='small'>($($items.Count))</span></h3><div class='when'>$($d.W): $($d.D)</div>$body</div>"
    }
    $critManual = @($M.Manual | Where-Object { $_.Priority -eq 'Critical' }).Count
    $manualNote = if (@($M.Manual).Count -gt 0) { " Plan time for the <a href='#manual'>$(@($M.Manual).Count) manual checklist item(s)</a> too, $critManual of them Critical." } else { '' }
    $handoffNote = if ($script:HandoffEnabled) { ' To hand the work over, use owner-outreach.csv (who to notify) and workitems-azure-devops.csv or workitems-jira.csv (tracker import) in the report folder.' } else { '' }
    return "<section class='panel' id='roadmap'><h2>Suggested 30/60/90-day roadmap</h2><p class='lead'>Open findings placed by severity and status: Critical goes to Contain, High and medium gaps to Standardize, the rest to later windows. Each item names the role best placed to fix it and how much work it is. Adjust each item for the customer's likelihood and impact.$manualNote$handoffNote</p><div class='road'>$cols</div><p class='small'>Planning agent governance fixes? The independent $(Get-NavigatorLink) can help you pick the Microsoft tools and admin centers for each area.</p></section>"
}

function Get-HtmlAcceptedRisk {
    $rows = @($script:ExceptionRows)
    $acc = @($script:Findings | Where-Object { $_.Status -eq 'Accepted' } | Sort-Object @{ Expression = { $SeverityOrder.IndexOf([string]$_.Severity) } }, @{ Expression = { [version]($_.Id + '.0') } }, Key)
    $needs = @($rows | Where-Object { $_.State -in @('Invalid', 'No match', 'Nothing to accept') }).Count
    $tileData = @(
        , @($acc.Count, 'Findings accepted (not scored)')
        , @(@($rows | Where-Object { $_.State -eq 'Active' }).Count, 'Active exceptions')
        , @(@($rows | Where-Object { $_.State -eq 'Expiring soon' }).Count, "Expire within $ExceptionExpiringDays days")
        , @(@($rows | Where-Object { $_.State -eq 'Expired' }).Count, 'Expired (finding open again)')
        , @($needs, 'Rows to fix or remove')
    )
    $tiles = "<div class='diffgrid'>" + ((@($tileData | ForEach-Object { "<div class='mini'><b>$($_[0])</b><span>$($_[1])</span></div>" })) -join '') + '</div>'
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<section class='panel' id='accepted'><h2>Accepted risks</h2><p class='lead'>Gaps the customer has accepted on purpose, read from $(Format-Html ([System.IO.Path]::GetFileName($ExceptionsPath))). They are left out of the score, Fix these first and the roadmap, but stay listed here until they expire. An expired row no longer applies, so its finding is open again. The script sees only this file, not exemptions granted elsewhere.</p>$tiles")
    if ($acc.Count -gt 0) {
        [void]$sb.Append("<div class='tablewrap'><table class='data'><thead><tr><th scope='col'>Finding</th><th scope='col'>Severity</th><th scope='col'>Was</th><th scope='col'>Reason</th><th scope='col'>Owner</th><th scope='col'>Expires</th></tr></thead><tbody>")
        foreach ($f in $acc) {
            $ac = $f.Acceptance
            $exp = if ($ac -and $ac.Expires) { Format-Html $ac.Expires } else { 'No expiry' }
            [void]$sb.Append("<tr><td><a href='#f-$($f.Key)'>$(Format-Html $f.Title)</a> <span class='fid'>$(Format-Html $f.Id)</span></td><td>$(Format-SeverityChip $f.Severity)</td><td>$(Format-Html $f.AcceptedFrom)</td><td class='wide'>$(Format-Html $(if ($ac) { $ac.Reason }))</td><td>$(Format-Html $(if ($ac) { $ac.Owner }))</td><td>$exp</td></tr>")
        }
        [void]$sb.Append('</tbody></table></div>')
    }
    else { [void]$sb.Append("<p class='small'>No finding is accepted in this run.</p>") }
    $display = @($rows | ForEach-Object {
            [pscustomobject]@{
                Row = $_.Row; Finding = $(if ($_.Findings) { $_.Findings } else { (($_.Id, $_.Title) -join ' ').Trim() }); State = $_.State; Reason = $_.Reason; Owner = $_.Owner
                'Approved by' = $_.ApprovedBy; Expires = (Format-ExceptionDate $_.Expires); Notes = (@($_.Notes) -join '; ')
            }
        })
    if ($display.Count -gt 0) { [void]$sb.Append("<details style='margin-top:14px'><summary>Exception register: every row in the file ($($display.Count))</summary>$(Format-HtmlTable -Rows $display -Columns @('Row', 'Finding', 'State', 'Reason', 'Owner', 'Approved by', 'Expires', 'Notes') -WideColumns @('Finding', 'Reason', 'Notes') -Limit 15 -MoreLabel 'rows')</details>") }
    [void]$sb.Append('</section>')
    return $sb.ToString()
}

function Get-HtmlScorecard {
    param($M)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<section class='panel' id='scorecard'><h2>Scorecard by assessment area</h2><p class='lead'>Each area is scored from its automated checks and placed in a maturity band. Areas with a Critical gap are held at Developing. Select an area to see its findings.</p>")
    foreach ($sec in $SectionOrder) {
        $as = @($M.Areas | Where-Object { $_.Section -eq $sec })
        if ($as.Count -eq 0) { continue }
        $topics = @($as | ForEach-Object { $_.Topic })
        $secF = @($script:Findings | Where-Object { $topics -contains $_.Topic })
        $secScore = Get-MaturityScore $secF
        $secBand = Get-MaturityBand $secScore @($secF | Where-Object { $_.Status -eq 'Fail' -and $_.Severity -eq 'Critical' }).Count
        $secTxt = if ($null -ne $secScore) { "$($secBand.Name), $secScore%" } else { 'no scored checks' }
        [void]$sb.Append("<div class='sechead'><h3>$(Format-Html $sec)</h3><span>$(Format-Html $secTxt)</span></div><div class='cards'>")
        foreach ($a in $as) {
            $chip = if ($null -ne $a.Score) { "<span class='chip bd'>$(Format-Html $a.Band) $($a.Score)%</span>" } else { "<span class='chip s-Manual'>Not scored</span>" }
            $counts = "$($a.Fail) fail &middot; $($a.Warning) warning &middot; $($a.Pass) pass &middot; $($a.Info) info &middot; $($a.Unavailable) not verified$(if ([int]$a.Accepted -gt 0) { " &middot; $($a.Accepted) accepted" })"
            $link = if ($a.Total -gt 0) { "<a class='go' href='#area-$($a.Topic)'>View $($a.Total) finding(s)</a>" } else { "<span class='small'>No automated checks. $($a.ChecklistItems) checklist item(s) need a manual review.</span>" }
            [void]$sb.Append("<div class='acard b-$($a.BandKey)'><div class='h'><b><span class='num'>$($a.Topic)</span>$(Format-Html $a.Name)</b>$chip</div>$(Format-StackedBar $a.Fail $a.Warning $a.Pass $a.Info $a.Unavailable $a.Accepted)<div class='counts'>$counts</div><p>$(Format-Html $a.Why)</p>$link</div>")
        }
        [void]$sb.Append('</div>')
    }
    [void]$sb.Append('</section>')
    return $sb.ToString()
}

function Get-HtmlUsage {
    if ($script:Usage.Count -eq 0) { return '' }
    $usageCols = @{
        UnusedApps = @('Name', 'Environment', 'Owner', 'LastAccessed', 'Users30d')
        UnusedSites = @('Name', 'Environment', 'Owner', 'LastAccessed')
        TopUsedAssets = @('Name', 'Environment', 'Owner', 'Users30d', 'OpenRecommendations')
        TopAgents = @('Agent', 'Environment', 'Owner', 'CreditsConsumed')
        TopFlows = @('Flow', 'Environment', 'Owner', 'Runs', 'Failed', 'LastRun')
        UnusedFlows = @('Flow', 'Environment', 'Owner', 'LastRun', 'LastModified')
        UnusedAgents = @('Agent', 'Environment', 'Owner', 'Channels', 'LastPublished')
        TopSharedApps = @('App', 'Environment', 'Owner', 'SharedUsers', 'SharedGroups', 'LastModified')
    }
    $render = {
        param($Lists)
        $out = ''
        foreach ($u in $Lists) {
            $rows = @($u.Rows)
            if ($rows.Count -eq 0) { $tbl = "<p class='small'>None found.</p>" }
            else {
                $first = $rows[0]
                $cols = if ($usageCols.ContainsKey($u.Key)) { @($usageCols[$u.Key] | Where-Object { $first.PSObject.Properties[$_] }) } else { @($first.PSObject.Properties.Name | Select-Object -First 6) }
                $tbl = Format-HtmlTable -Rows $rows -Columns $cols -Limit 8 -BarColumn $u.Metric -WideColumns @('OpenRecommendations') -MoreLabel 'rows'
            }
            $out += "<div class='box'><h3 style='text-transform:none;letter-spacing:0;font-size:14px;color:var(--ink)'>$(Format-Html $u.Title) ($($rows.Count))</h3><p class='small'>$(Format-Html $u.Note)</p>$tbl</div>"
        }
        return $out
    }
    $top = @($script:Usage.Values | Where-Object { $_.Group -eq 'top' })
    $unused = @($script:Usage.Values | Where-Object { $_.Group -ne 'top' })
    $html = "<section class='panel' id='usage'><h2>Usage and adoption: highest used and not used</h2><p class='lead'>Usage multiplies impact. The busiest apps, flows and agents get the strongest controls first; assets nobody uses add exposure and cost, so they are quarantined and retired. Look-back: $UsageLookbackDays days. Full lists are in the usage-*.csv files.</p>"
    if ($top.Count -gt 0) { $html += "<div class='sechead'><h3>Highest used: protect first</h3></div><div class='grid g2'>$(& $render $top)</div>" }
    if ($unused.Count -gt 0) { $html += "<div class='sechead'><h3>Not used: retire candidates</h3></div><div class='grid g2'>$(& $render $unused)</div>" }
    return $html + '</section>'
}

function Get-HtmlAgents {
    param($M)
    $rows = @($M.AgentRisk)
    if ($rows.Count -eq 0) { return '' }
    $tiles = "<div class='tiles'>"
    foreach ($r in @('Critical', 'High', 'Medium', 'Low', 'None')) {
        $n = @($rows | Where-Object { $_.Rating -eq $r }).Count
        $cls = switch ($r) { 'Critical' { if ($n -gt 0) { 'bad' } else { 'good' } } 'High' { if ($n -gt 0) { 'warn' } else { 'good' } } default { 'neutral' } }
        $label = if ($r -eq 'None') { 'No risk signals' } else { "$r risk" }
        $tiles += "<div class='tile $cls'><b>$n</b><span>$label</span></div>"
    }
    $tiles += '</div>'
    $view = @($rows | Select-Object -First 100 | Select-Object Agent, Environment, Owner, Authentication, Channels, Published, Rating, RiskScore, Signals, Credits30d)
    $tbl = Format-HtmlTable -Rows $view -Columns @('Agent', 'Environment', 'Owner', 'Authentication', 'Channels', 'Published', 'Rating', 'RiskScore', 'Signals', 'Credits30d') -Limit 15 -BarColumn 'RiskScore' -ChipColumns @('Rating') -WideColumns @('Signals') -MoreLabel 'agents'
    $more = if ($rows.Count -gt 100) { " Showing the 100 highest of $($rows.Count); the full register is in agent-risk-register.csv." } else { " The full register is in agent-risk-register.csv." }
    return "<section class='panel' id='agents'><h2>Agent risk register</h2><p class='lead'>Every agent scored from the signals the script collected: authentication, channels, sharing, tool credentials, autonomy, knowledge and ownership. Compounding signals add up, so the top of the list is where exposure, reach and action risk meet. Credits show 30-day Copilot credit use, a proxy for how much the agent is used.</p>$tiles$tbl<p class='small'>Points per signal are listed in the Signals column (for example, no authentication on a published agent adds 35, maker credentials on write-like actions adds 14). Rating: 60+ Critical, 35+ High, 15+ Medium.$more</p><p class='small'>To decide which Microsoft tools and admin centers govern these agents, see the independent $(Get-NavigatorLink).</p></section>"
}

function Get-HtmlEnvironments {
    param($M)
    $rows = @($M.EnvProfile)
    if ($rows.Count -eq 0) { return '' }
    $view = @($rows | ForEach-Object {
            [pscustomobject]@{
                Environment = $_.Environment; Type = $_.Type; Managed = $_.Managed; 'Security group' = $_.SecurityGroup
                Assets = "$($_.Apps) / $($_.Flows) / $($_.Agents) / $($_.Sites)"; Audit = "$($_.ConversationAudit) / $($_.DataverseAudit)"
                Admins = $_.SystemAdmins; Rating = $_.Rating; Risk = $_.RiskScore; Flags = $_.Flags
            }
        })
    $tbl = Format-HtmlTable -Rows $view -Columns @('Environment', 'Type', 'Managed', 'Security group', 'Assets', 'Audit', 'Admins', 'Rating', 'Risk', 'Flags') -Limit 20 -ChipColumns @('Rating') -BarColumn 'Risk' -WideColumns @('Flags') -MoreLabel 'environments'
    return "<section class='panel' id='environments'><h2>Environment profile</h2><p class='lead'>Every environment on one line with the signals that decide its risk: management, security group, audit, admin count, assets and agent exposure. Sorted by risk; select a column heading to re-sort. Assets shows apps / flows / agents / sites. Audit shows Copilot Studio conversation audit logging / Dataverse auditing (n/a when the environment could not be read). Admins counts interactive System Administrators.</p>$tbl<p class='small'>Rating: 50+ Critical, 30+ High, 15+ Medium. The full profile is in environment-profile.csv.</p></section>"
}

function Get-HtmlFindings {
    param($M)
    $all = @($script:Findings)
    $c = $M.Overall.Counts
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<section class='panel' id='findings'><h2>All findings</h2><p class='lead'>Every automated result with its evidence, grouped by assessment area and ordered by priority. Select an area to open it, or use Expand all. Filters combine; search also looks inside evidence tables. Select the # next to a title to copy a link to it.</p><div class='filters'>")
    [void]$sb.Append("<div><label>Status</label><button type='button' class='chipbtn on' data-k='status' data-v='all'>All <span>$($all.Count)</span></button>")
    foreach ($p in @(@('Fail', 'Fail'), @('Warning', 'Warning'), @('Unavailable', 'Not verified'), @('Accepted', 'Accepted risk'), @('Pass', 'Pass'), @('Info', 'Info'))) { if ($p[0] -eq 'Accepted' -and [int]$c['Accepted'] -eq 0) { continue }; [void]$sb.Append("<button type='button' class='chipbtn' data-k='status' data-v='$($p[0])'>$($p[1]) <span>$($c[$p[0]])</span></button>") }
    [void]$sb.Append("</div><div><label>Severity</label><button type='button' class='chipbtn on' data-k='sev' data-v='all'>All</button>")
    foreach ($s in $SeverityOrder) { [void]$sb.Append("<button type='button' class='chipbtn' data-k='sev' data-v='$s'>$s <span>$(@($all | Where-Object { $_.Severity -eq $s }).Count)</span></button>") }
    $roleCount = @{}
    foreach ($f in $all) { $rr = (Get-OwnerRoute $f).Role; $roleCount[$rr] = 1 + [int]$roleCount[$rr] }
    [void]$sb.Append("</div><div><label>Owner</label><button type='button' class='chipbtn on' data-k='owner' data-v='all'>All</button>")
    foreach ($role in $OwnerRoles) { if ([int]$roleCount[$role] -gt 0) { [void]$sb.Append("<button type='button' class='chipbtn' data-k='owner' data-v='$(Format-Html $role)' title='Who is best placed to fix it'>$(Format-Html $role) <span>$($roleCount[$role])</span></button>") } }
    [void]$sb.Append("</div><div><label for='areaFilter'>Area</label><select id='areaFilter'><option value='all'>All areas</option>")
    $topics = @($all | ForEach-Object { if ($_.Topic -ge 1 -and $_.Topic -le 18) { $_.Topic } else { 0 } } | Sort-Object -Unique)
    foreach ($t in $topics) { $nm = if ($t -eq 0) { 'Other' } else { $TopicNames[$t] }; [void]$sb.Append("<option value='$t'>$t. $(Format-Html $nm)</option>") }
    [void]$sb.Append("</select></div><div><input id='q' type='search' placeholder='Search findings and evidence' aria-label='Search findings'></div><div><button type='button' class='tool' id='expandAll'>Expand all</button><button type='button' class='tool' id='collapseAll'>Collapse all</button><button type='button' class='tool' id='resetFilters'>Reset</button></div><span class='small' id='visCount'></span></div>")
    $statusRank = { param($s) switch ($s) { 'Fail' { 0 } 'Warning' { 1 } 'Unavailable' { 2 } 'Accepted' { 3 } 'Pass' { 4 } default { 5 } } }
    foreach ($t in $topics) {
        $fs = @($all | Where-Object { if ($t -eq 0) { $_.Topic -lt 1 -or $_.Topic -gt 18 } else { $_.Topic -eq $t } })
        if ($fs.Count -eq 0) { continue }
        $cnt = Get-StatusCounts $fs
        $score = Get-MaturityScore $fs
        $band = Get-MaturityBand $score @($fs | Where-Object { $_.Status -eq 'Fail' -and $_.Severity -eq 'Critical' }).Count
        $name = if ($t -eq 0) { 'Other' } else { $TopicNames[$t] }
        $why = if ($t -ge 1 -and $t -le 18) { "<p class='why'>$(Format-Html $TopicWhy[$t])</p>" } else { '' }
        $chips = ''
        if ($cnt.Fail -gt 0) { $chips += "<span class='chip s-Fail'>$($cnt.Fail) fail</span>" }
        if ($cnt.Warning -gt 0) { $chips += "<span class='chip s-Warning'>$($cnt.Warning) warning</span>" }
        if ($cnt.Unavailable -gt 0) { $chips += "<span class='chip s-Unavailable'>$($cnt.Unavailable) not verified</span>" }
        if ($cnt.Accepted -gt 0) { $chips += "<span class='chip s-Accepted'>$($cnt.Accepted) accepted</span>" }
        if ($cnt.Pass -gt 0) { $chips += "<span class='chip s-Pass'>$($cnt.Pass) pass</span>" }
        if ($cnt.Info -gt 0) { $chips += "<span class='chip s-Info'>$($cnt.Info) info</span>" }
        $bandChip = if ($null -ne $score) { "<span class='b-$($band.Key)'><span class='chip bd'>$(Format-Html $band.Name) $score%</span></span>" } else { '' }
        [void]$sb.Append("<details class='area' id='area-$t'><summary><span class='anum'>$t</span><span class='aname'>$(Format-Html $name)</span><span class='asum'>$chips$bandChip<span class='small'><span class='vis'>$($fs.Count)</span> shown</span></span></summary>$why<div class='areabody'>")
        $ordered = @($fs | Sort-Object @{ Expression = { & $statusRank $_.Status } }, @{ Expression = { Get-PriorityRank $_ } }, @{ Expression = { [version]($_.Id + '.0') } }, Key)
        foreach ($f in $ordered) { [void]$sb.Append((Format-FindingCard $f)) }
        [void]$sb.Append('</div></details>')
    }
    [void]$sb.Append('</section>')
    return $sb.ToString()
}

function Get-HtmlManual {
    param($M)
    $sb = New-Object System.Text.StringBuilder
    $items = @($M.Manual)
    [void]$sb.Append("<section class='panel' id='manual'><h2>Checklist items needing manual review ($($items.Count))</h2>")
    if (@($M.Coverage).Count -eq 0) {
        [void]$sb.Append("<p class='lead'>The checklist file was not found ($(Format-Html $ChecklistPath)), so the framework items that automation cannot cover are not listed here and findings without their own severity default to Medium. Get PPCS-Checklist.csv from the repository (or rebuild it with tools\Export-Checklist.ps1), keep it next to the script, and run again.</p></section>")
        return $sb.ToString()
    }
    [void]$sb.Append("<p class='lead'>These checklist items have no automated test, or the test could not run. Nothing is silently skipped: review each one with the customer, using the how-to-verify guidance.</p>")
    $prio = { param($p) switch ($p) { 'Critical' { 0 } 'High' { 1 } 'Medium' { 2 } default { 3 } } }
    foreach ($t in (@($items | ForEach-Object { [int]$_.Topic } | Sort-Object -Unique))) {
        $grp = @($items | Where-Object { [int]$_.Topic -eq $t } | Sort-Object @{ Expression = { & $prio $_.Priority } }, @{ Expression = { [version]($_.Id + '.0') } })
        $rows = @($grp | ForEach-Object { [pscustomobject]@{ ID = $_.Id; Priority = $_.Priority; Feature = $_.Feature; 'What to check' = $_.Check; 'How to verify' = $_.Verify; 'Target state' = $_.Target; Status = $_.Coverage } })
        $nm = $TopicNames[$t]
        $crit = @($grp | Where-Object { $_.Priority -eq 'Critical' }).Count
        $critChip = if ($crit -gt 0) { "<span class='chip r-Critical'>$crit Critical</span>" } else { '' }
        [void]$sb.Append("<details class='marea'><summary><span class='anum'>$t</span><span class='aname'>$(Format-Html $nm)</span><span class='asum'>$critChip<span class='chip s-Manual'>$($grp.Count) item(s)</span></span></summary><div class='areabody'>$(Format-HtmlTable -Rows $rows -Columns @('ID', 'Priority', 'Feature', 'What to check', 'How to verify', 'Target state', 'Status') -ChipColumns @('Priority'))</div></details>")
    }
    [void]$sb.Append('</section>')
    return $sb.ToString()
}

function Get-HtmlAppendix {
    param($M)
    $h = $M.Health
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<section class='panel' id='appendix'><h2>Appendix</h2><p class='lead'>How to read the results, what could not be read and why, and what was run.</p>")
    [void]$sb.Append(@'
<h3>How to read this report</h3>
<table class="legendtbl"><thead><tr><th>Result</th><th>Framework term</th><th>Meaning</th></tr></thead><tbody>
<tr><td><span class="chip s-Fail">Fail</span></td><td>Gap (0)</td><td>The control is absent or ineffective. Raise a finding.</td></tr>
<tr><td><span class="chip s-Warning">Warning</span></td><td>Partial (1)</td><td>The control exists but is inconsistent, incomplete or only partly evidenced.</td></tr>
<tr><td><span class="chip s-Pass">Pass</span></td><td>Meets (2)</td><td>The automated test passed. This is not proof that the whole checklist item is satisfied.</td></tr>
<tr><td><span class="chip s-Info">Info</span></td><td>Not scored</td><td>Context or inventory. It does not change the score.</td></tr>
<tr><td><span class="chip s-Unavailable">Not verified</span></td><td>Not verified</td><td>The data could not be read (permissions, preview endpoint or the tenant lacks the feature). Treat it as unknown, never as a pass.</td></tr>
<tr><td><span class="chip s-Accepted">Accepted risk</span></td><td>Not scored</td><td>A Fail or Warning the customer accepted in the exceptions file (-ExceptionsPath). It is left out of the score, Fix these first and the roadmap, and stays listed under Accepted risks until it expires.</td></tr>
</tbody></table>
<h3>Severity, confidence and scoring</h3>
<table class="legendtbl"><tbody>
<tr><th>Severity</th><td>The checklist's default priority: the severity if the check is a gap. Adjust it with likelihood and impact for the customer (an unauthenticated agent that only reads public content ranks below one that reaches HR data). Severity is shown only on items that need action or verification.</td></tr>
<tr><th>Confidence</th><td><b>Configuration</b>: read directly from the service. <b>Sample</b>: covers only part of the tenant because of a scan cap or sampling (see Scope and confidence). <b>Heuristic</b>: pattern-based detection such as secret scanning or write-like tool names, so verify before reporting. <b>Not verified</b>: could not be read.</td></tr>
<tr><th>Score</th><td>Points divided by twice the number of scored checks (Pass 2, Warning 1, Fail 0). Bands: below 40 At risk, 40-69 Developing, 70-89 Established, 90 and above Leading. An area or the overall result is held at Developing while it has a Critical gap. Accepted risks are not scored and do not count as open gaps.</td></tr>
<tr><th>Risk ratings</th><td>Agent and environment ratings add points for each signal that is present; the points are listed beside every row so the rating can be challenged.</td></tr>
</tbody></table>
'@)
    $hostRows = @($h.Hosts | Select-Object @{ n = 'Service'; e = { $_.Host } }, Calls, Succeeded, Failed, @{ n = 'Success rate'; e = { "$($_.SuccessRate)%" } })
    [void]$sb.Append("<h3>Data collection health</h3><p class='small'>$($h.Ok) of $($h.Total) API calls succeeded. Failed calls produce Not verified findings rather than guesses. The full call log is below and in api-log.csv (request IDs help when opening a support case).</p>")
    if ($hostRows.Count -gt 0) { [void]$sb.Append((Format-HtmlTable -Rows $hostRows -Columns @('Service', 'Calls', 'Succeeded', 'Failed', 'Success rate') -Class 'narrow')) }
    if (@($h.Causes).Count -gt 0) {
        $causeRows = @($h.Causes | Select-Object Host, Cause, Calls, @{ n = 'Example call'; e = { $_.Example } }, @{ n = 'Server message'; e = { Get-ShortText $_.Error 140 } }, @{ n = 'What to do'; e = { $_.WhatToDo } })
        [void]$sb.Append("<h3>Why some data is missing</h3>" + (Format-HtmlTable -Rows $causeRows -Columns @('Host', 'Cause', 'Calls', 'Example call', 'Server message', 'What to do') -Limit 15 -MoreLabel 'causes'))
    }
    $pr = @(@{ N = 'Authentication method'; V = $AuthMethod }, @{ N = 'Look-back (days)'; V = $UsageLookbackDays }, @{ N = 'Stale after (days)'; V = $StaleDays }, @{ N = 'Dataverse environments scanned (max)'; V = $MaxDataverseEnvironments }, @{ N = 'Environment settings calls (max)'; V = $MaxEnvironmentSettingsCalls }, @{ N = 'Flow run sample (max flows)'; V = $FlowRunSampleLimit }, @{ N = 'Agent components per environment (max)'; V = $MaxAgentComponentsPerEnvironment }, @{ N = 'Flow definitions per environment (max)'; V = $MaxFlowDefinitionsPerEnvironment }, @{ N = 'Teams per environment (max)'; V = $MaxTeamsPerEnvironment }, @{ N = 'Evidence rows per CSV (max)'; V = $EvidenceRowLimit }, @{ N = 'Checklist source'; V = $script:ChecklistSource }, @{ N = 'Exceptions file'; V = $(if ($ExceptionsPath) { [System.IO.Path]::GetFileName($ExceptionsPath) } else { 'none' }) }, @{ N = 'Developer environment deadline'; V = $DeveloperEnvironmentDeadline.ToString('yyyy-MM-dd') })
    $skips = @(@('SkipLegacyApis', $SkipLegacyApis), @('SkipEntra', $SkipEntra), @('SkipM365Copilot', $SkipM365Copilot), @('SkipDataverse', $SkipDataverse), @('SkipDeepScan', $SkipDeepScan), @('SkipUsage', $SkipUsage), @('SkipHandoff', $SkipHandoff) | Where-Object { [bool]$_[1] } | ForEach-Object { $_[0] })
    $pr += @{ N = 'Skipped steps'; V = $(if ($skips.Count -gt 0) { $skips -join ', ' } else { 'none' }) }
    $pr += @{ N = 'Admin modules (opt-in)'; V = $(if ($UseAdminModules) { 'on (MSCommerce and MicrosoftTeams)' } else { 'off' }) }
    [void]$sb.Append("<h3>Run parameters</h3>" + (Format-HtmlTable -Rows @($pr | ForEach-Object { [pscustomobject]@{ Setting = $_.N; Value = $_.V } }) -Columns @('Setting', 'Value') -Class 'narrow'))
    [void]$sb.Append(@'
<h3>Files in this folder</h3>
<table class="legendtbl"><tbody>
<tr><th>report.html</th><td>This report. It is self-contained and works offline.</td></tr>
<tr><th>executive-overview.html</th><td>A short page for leadership: the overall risk level, how many of the recommended fixes are urgent (Critical) or high risk (High), who has to act and how much work it is.</td></tr>
<tr><th>drift-report.html, drift-history.csv, drift-changes.csv</th><td>The tenant configuration drift report: this run combined with the earlier runs of the same tenant found next to this folder (trend, controls that got worse, tenant setting, data policy, admin role, environment and agent changes). Written only when an earlier run is found; turned off with -SkipDrift.</td></tr>
<tr><th>findings.csv, findings.json</th><td>Every finding with status, severity, confidence and recommendation. Use findings.json as the baseline for the next run (-BaselinePath).</td></tr>
<tr><th>findings-register.csv</th><td>Open gaps in the framework findings-register layout, with Owner / date left blank for the remediation backlog.</td></tr>
<tr><th>agent-risk-register.csv, environment-profile.csv</th><td>Full risk views behind the Agents and Environments sections.</td></tr>
<tr><th>owner-outreach.csv</th><td>One row per asset owner with the assets that need attention and the recommended action, so an admin can notify makers. Assets with no usable owner are in one No owner row.</td></tr>
<tr><th>workitems-azure-devops.csv, workitems-jira.csv</th><td>The open Fail and Warning findings as work items for CSV import into Azure DevOps or Jira, with priority, suggested owner and effort. Not written with -SkipHandoff.</td></tr>
<tr><th>usage-*.csv, evidence\*.csv</th><td>Full lists behind the usage tables and the evidence shown under each finding.</td></tr>
<tr><th>checklist-coverage.csv</th><td>Every checklist item with its coverage: automated, attempted but unavailable, or manual.</td></tr>
<tr><th>accepted-risks.csv</th><td>Every row of the exceptions file with its state, the findings it accepted, owner, approver and expiry (only with -ExceptionsPath).</td></tr>
<tr><th>run-summary.json, api-log.csv</th><td>Scores, KPIs, limitations and parameters for this run, and the log of every API call.</td></tr>
</tbody></table>
'@)
    $log = @($script:ApiLog | Sort-Object @{ Expression = { if ($_.Ok) { 1 } else { 0 } } }, Name | Select-Object Name, Method, Endpoint, Status, Ok, Rows, Ms, Error, RequestId)
    [void]$sb.Append("<h3>Related tools</h3>" + (Get-HtmlRelatedTool))
    if ($log.Count -gt 0) { [void]$sb.Append("<details style='margin-top:14px'><summary>API call log ($($log.Count) calls, failures first)</summary>$(Format-HtmlTable -Rows $log -Columns @('Name', 'Method', 'Endpoint', 'Status', 'Ok', 'Rows', 'Ms', 'Error', 'RequestId') -Limit 25 -MoreLabel 'calls')</details>") }
    [void]$sb.Append('</section>')
    return $sb.ToString()
}

# ------------------------------------------------------------------ report pages: executive overview and tenant configuration drift
# Two standalone pages that share the report's look and are written next to report.html: executive-overview.html (every run) and drift-report.html
# (when earlier runs of the tenant were found). Both link back to report.html and to each other.
function Get-InsightCss {
    return @'
:root{--c-mod:#d99a00;--mod:#7a5200;--mod-bg:#fcf0c8}
@media (prefers-color-scheme:dark){:root{--c-mod:#f2c14e;--mod:#f2c14e;--mod-bg:#3a3010}}
.rk-critical{--rc:var(--c-fail);--rt:var(--fail);--rb:var(--fail-bg)}
.rk-high{--rc:var(--c-warn);--rt:var(--warn);--rb:var(--warn-bg)}
.rk-moderate{--rc:var(--c-mod);--rt:var(--mod);--rb:var(--mod-bg)}
.rk-low{--rc:var(--c-pass);--rt:var(--pass);--rb:var(--pass-bg)}
.rk-unrated{--rc:var(--c-na);--rt:var(--na);--rb:var(--na-bg)}
.riskhero{display:grid;grid-template-columns:minmax(210px,290px) 1fr minmax(130px,150px);gap:24px;align-items:center}
@media (max-width:900px){.riskhero{grid-template-columns:1fr}}
.riskbadge{border:2px solid var(--rc);background:var(--rb);color:var(--rt);border-radius:16px;padding:18px 20px;text-align:center}
.riskbadge .k{display:block;font-size:12px;letter-spacing:.6px;text-transform:uppercase;font-weight:700}
.riskbadge .v{display:block;font-size:40px;font-weight:750;line-height:1.1;margin-top:4px}
.riskmean{font-size:15px;margin:0 0 8px}
.cautions{margin:8px 0 0;padding:0;list-style:none;font-size:12.5px;color:var(--muted)}
.cautions li{margin:3px 0;padding-left:16px;position:relative}
.cautions li:before{content:"!";position:absolute;left:0;font-weight:700;color:var(--c-warn)}
.ringbox{display:flex;flex-direction:column;align-items:center;gap:6px;font-size:12px;color:var(--muted)}
.r-Moderate{background:var(--mod-bg);color:var(--mod);box-shadow:inset 0 0 0 1px var(--c-mod)}
.r-Unrated{background:var(--na-bg);color:var(--na)}
.stack .u{background:var(--c-fail)}.stack .h{background:var(--c-warn)}.stack .m{background:var(--c-mod)}.stack .l{background:var(--c-na)}
.stack.big{height:16px}
.i-mod{background:var(--c-mod)}
.dr-worse{background:var(--fail-bg);color:var(--fail)}.dr-better{background:var(--pass-bg);color:var(--pass)}.dr-neutral{background:var(--na-bg);color:var(--na)}
.dl{font-weight:650;white-space:nowrap}.dl.good{color:var(--pass)}.dl.bad{color:var(--fail)}.dl.flat{color:var(--muted);font-weight:500}
.tile .dl{display:block;font-size:11.5px;margin-top:2px}
.twocol{display:grid;grid-template-columns:1fr 1fr;gap:16px;align-items:start}
@media (max-width:900px){.twocol{grid-template-columns:1fr}}
td.hm{text-align:center;font-weight:650;min-width:56px}
.hm-atrisk{background:var(--fail-bg);color:var(--fail)}.hm-developing{background:var(--warn-bg);color:var(--warn)}.hm-established{background:var(--info-bg);color:var(--info)}.hm-leading{background:var(--pass-bg);color:var(--pass)}.hm-none{background:var(--na-bg);color:var(--na)}
svg.chart{width:100%;height:auto;max-width:720px;display:block}
svg.chart .gl{stroke:var(--line);stroke-width:1}
svg.chart text{fill:var(--muted);font-size:11px}
svg.chart .ln{fill:none;stroke:var(--brand2);stroke-width:2.5;stroke-linejoin:round}
svg.chart .pt{fill:var(--card);stroke:var(--brand2);stroke-width:2}
svg.chart .pt.now{fill:var(--brand2)}
svg.chart .bu{fill:var(--c-fail)}svg.chart .bh{fill:var(--c-warn)}svg.chart .bo{fill:var(--c-na)}
svg.spark{width:84px;height:22px;vertical-align:middle}
svg.spark polyline{fill:none;stroke:var(--brand2);stroke-width:1.8;stroke-linejoin:round}
svg.spark circle{fill:var(--brand2)}
nav.top a.pg{border:1px solid var(--line)}
.chartnote{margin:6px 0 0;font-size:12px;color:var(--muted)}
.notes{margin:0;padding-left:18px;font-size:13px}.notes li{margin:4px 0}
details.sub{margin:10px 0}details.sub>summary{cursor:pointer;font-weight:650;color:var(--brand2);margin-bottom:6px}
@media print{
body.exec section.panel{break-inside:avoid;padding:12px 14px;margin:0 0 10px}
body.exec .riskhero{grid-template-columns:190px 1fr 110px;gap:14px}
body.exec .riskbadge{padding:10px}body.exec .riskbadge .v{font-size:28px}
body.exec .twocol,body.drift .twocol{grid-template-columns:1fr 1fr}
body.exec .tiles{grid-template-columns:repeat(5,1fr);gap:8px;margin-top:10px}
body.exec .diffgrid{grid-template-columns:repeat(4,1fr);gap:8px}
body.exec .fixlist{gap:6px}body.exec .fixlist li{padding:7px 9px}
body.drift .tiles{break-inside:avoid}}
'@
}

# Change text with an arrow, colored by whether the change is an improvement ($Good is 'up', 'down' or '' when the direction has no meaning).
function Format-Delta {
    param($Before, $Now, [string]$Good = '', [string]$Suffix = '')
    if ($null -eq $Before -or $null -eq $Now) { return '' }
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $x = 0.0; $y = 0.0
    if (-not [double]::TryParse([string]$Before, [System.Globalization.NumberStyles]::Float, $inv, [ref]$x) -or -not [double]::TryParse([string]$Now, [System.Globalization.NumberStyles]::Float, $inv, [ref]$y)) { return '' }
    $d = [math]::Round($y - $x, 1)
    if ($d -eq 0) { return "<span class='dl flat'>no change</span>" }
    $arrow = if ($d -gt 0) { '&#9650;' } else { '&#9660;' }
    $cls = 'flat'
    if ($Good) { $cls = if (($Good -eq 'up') -eq ($d -gt 0)) { 'good' } else { 'bad' } }
    $sign = if ($d -gt 0) { '+' } else { '' }
    return "<span class='dl $cls'>$arrow $sign$($d.ToString($inv))$Suffix</span>"
}

function Format-ChangeChip {
    param([string]$Change, [string]$Direction)
    $d = if ($Direction -in @('worse', 'better')) { $Direction } else { 'neutral' }
    return "<span class='chip dr-$d'>$(Format-Html $Change)</span>"
}

# A small trend line for a table cell; empty when fewer than two runs have a number.
function Format-SparklineSvg {
    param($Values)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $pts = @(foreach ($v in @($Values)) { $d = 0.0; if ($null -ne $v -and [double]::TryParse([string]$v, [System.Globalization.NumberStyles]::Float, $inv, [ref]$d)) { $d } else { $null } })
    $nums = @($pts | Where-Object { $null -ne $_ })
    if ($nums.Count -lt 2) { return '' }
    $min = ($nums | Measure-Object -Minimum).Minimum
    $max = ($nums | Measure-Object -Maximum).Maximum
    $span = if ($max -eq $min) { 1.0 } else { [double]($max - $min) }
    $n = $pts.Count
    $coords = New-Object System.Collections.ArrayList
    $last = ''
    for ($i = 0; $i -lt $n; $i++) {
        if ($null -eq $pts[$i]) { continue }
        $px = ([math]::Round(3 + 78.0 * $i / [math]::Max(1, $n - 1), 1)).ToString($inv)
        $py = ([math]::Round(19 - 16.0 * ($pts[$i] - $min) / $span, 1)).ToString($inv)
        $last = "cx='$px' cy='$py'"
        [void]$coords.Add("$px,$py")
    }
    return "<svg class='spark' viewBox='0 0 84 22' role='img' aria-label='Trend over the runs'><polyline points='$($coords -join ' ')'/><circle $last r='2.4'/></svg>"
}

# The x-axis labels of a chart, thinned so they never overlap.
function Get-ChartLabelStep {
    param([int]$Count, [double]$PlotWidth)
    if ($Count -le 1) { return 1 }
    return [int][math]::Max(1, [math]::Ceiling(78 / ($PlotWidth / ($Count - 1))))
}

function Format-LineChartSvg {
    param($Values, $Labels, [string]$Title, [double]$Max = 100, [string]$Unit = '')
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $fmt = { param($v) ([math]::Round([double]$v, 1)).ToString($inv) }
    $vals = @($Values)
    $labels = @($Labels)
    $n = $vals.Count
    $w = 640.0; $h = 220.0; $left = 40.0; $right = 36.0; $top = 14.0; $bottom = 36.0
    $plotW = $w - $left - $right
    $plotH = $h - $top - $bottom
    $xAt = { param($i) if ($n -le 1) { $left + $plotW / 2 } else { $left + $plotW * $i / ($n - 1) } }
    $yAt = { param($v) $top + $plotH * (1 - [double]$v / $Max) }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<svg class='chart' viewBox='0 0 640 220' role='img' aria-label='$(Format-Html $Title)'><title>$(Format-Html $Title)</title>")
    for ($g = 0; $g -le 4; $g++) {
        $gv = $Max * $g / 4
        $gy = & $yAt $gv
        [void]$sb.Append("<line class='gl' x1='$(& $fmt $left)' y1='$(& $fmt $gy)' x2='$(& $fmt ($w - $right))' y2='$(& $fmt $gy)'/><text x='$(& $fmt ($left - 6))' y='$(& $fmt ($gy + 4))' text-anchor='end'>$(& $fmt $gv)</text>")
    }
    $step = Get-ChartLabelStep $n $plotW
    for ($i = 0; $i -lt $n; $i++) {
        if ($i -ne ($n - 1) -and (($i % $step) -ne 0 -or ($n - 1 - $i) -lt [math]::Ceiling($step / 2))) { continue }
        [void]$sb.Append("<text x='$(& $fmt (& $xAt $i))' y='$(& $fmt ($h - 14))' text-anchor='middle'>$(Format-Html $labels[$i])</text>")
    }
    $segments = New-Object System.Collections.ArrayList
    $cur = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $n; $i++) {
        if ($null -eq $vals[$i]) {
            if ($cur.Count -gt 0) { [void]$segments.Add($cur); $cur = New-Object System.Collections.ArrayList }
            continue
        }
        [void]$cur.Add("$(& $fmt (& $xAt $i)),$(& $fmt (& $yAt $vals[$i]))")
    }
    if ($cur.Count -gt 0) { [void]$segments.Add($cur) }
    foreach ($s in $segments) { if ($s.Count -gt 1) { [void]$sb.Append("<polyline class='ln' points='$($s -join ' ')'/>") } }
    for ($i = 0; $i -lt $n; $i++) {
        if ($null -eq $vals[$i]) { continue }
        $cls = if ($i -eq ($n - 1)) { 'pt now' } else { 'pt' }
        [void]$sb.Append("<circle class='$cls' cx='$(& $fmt (& $xAt $i))' cy='$(& $fmt (& $yAt $vals[$i]))' r='4'><title>$(Format-Html $labels[$i]): $(& $fmt $vals[$i])$(Format-Html $Unit)</title></circle>")
    }
    [void]$sb.Append('</svg>')
    return $sb.ToString()
}

# One stacked column per run: urgent fixes on top, then high-risk, then the rest.
function Format-FixChartSvg {
    param($Runs)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    $fmt = { param($v) ([math]::Round([double]$v, 1)).ToString($inv) }
    $items = @($Runs)
    $labels = @(Get-RunLabel $items)
    $n = $items.Count
    $top = 14.0; $bottom = 36.0; $left = 40.0; $right = 16.0; $w = 640.0; $h = 220.0
    $plotW = $w - $left - $right
    $plotH = $h - $top - $bottom
    $peak = 1
    foreach ($r in $items) { if ([int]$r.Fix.Fixes -gt $peak) { $peak = [int]$r.Fix.Fixes } }
    $ceil = [int]([math]::Ceiling($peak / 4.0) * 4)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<svg class='chart' viewBox='0 0 640 220' role='img' aria-label='Recommended fixes per run, split into urgent, high risk and other'><title>Recommended fixes per run</title>")
    for ($g = 0; $g -le 4; $g++) {
        $gv = $ceil * $g / 4
        $gy = $top + $plotH * (1 - $g / 4.0)
        [void]$sb.Append("<line class='gl' x1='$(& $fmt $left)' y1='$(& $fmt $gy)' x2='$(& $fmt ($w - $right))' y2='$(& $fmt $gy)'/><text x='$(& $fmt ($left - 6))' y='$(& $fmt ($gy + 4))' text-anchor='end'>$gv</text>")
    }
    $slot = $plotW / [math]::Max(1, $n)
    $bw = [math]::Min(44.0, $slot * 0.6)
    $step = Get-ChartLabelStep $n ($plotW - $slot)
    $base = $top + $plotH
    for ($i = 0; $i -lt $n; $i++) {
        $r = $items[$i]
        $cx = $left + $slot * ($i + 0.5)
        $x0 = $cx - $bw / 2
        $parts = @(@('bo', ([int]$r.Fix.Fixes - [int]$r.Fix.UrgentOrHigh), 'Other'), @('bh', [int]$r.Fix.High, 'High risk'), @('bu', [int]$r.Fix.Urgent, 'Urgent'))
        $y = $base
        foreach ($p in $parts) {
            if ($p[1] -le 0) { continue }
            $hh = $plotH * $p[1] / $ceil
            $y -= $hh
            [void]$sb.Append("<rect class='$($p[0])' x='$(& $fmt $x0)' y='$(& $fmt $y)' width='$(& $fmt $bw)' height='$(& $fmt $hh)'><title>$(Format-Html $labels[$i]): $($p[1]) $($p[2])</title></rect>")
        }
        if ($i -eq ($n - 1) -or (($i % $step) -eq 0 -and ($n - 1 - $i) -ge [math]::Ceiling($step / 2))) {
            [void]$sb.Append("<text x='$(& $fmt $cx)' y='$(& $fmt ($h - 14))' text-anchor='middle'>$(Format-Html $labels[$i])</text>")
        }
    }
    [void]$sb.Append('</svg>')
    return $sb.ToString()
}

function Get-HtmlPageHero {
    param([string]$Title, $M, [string]$Lead = '')
    $subtitle = if ($CustomerName) { "$(Format-Html $CustomerName) &middot; Power Platform and Copilot Studio review" } else { 'Power Platform and Copilot Studio review' }
    $by = if ($PreparedBy) { $PreparedBy } else { $script:Auth.User }
    $conf = if ($script:Redaction.Active) { '<!--ppcs-redaction-banner-->' } else { "<div class='conf'>Confidential: this page summarizes findings about the tenant and can name users, environments and agents. Share it only with people who need it.</div>" }
    return "<header class='hero'><div class='wrap'><p class='sub'>$subtitle</p><h1>$(Format-Html $Title)</h1><div class='meta'><span><b>Tenant</b>$(Format-Html $M.TenantLabel)</span><span><b>Prepared by</b>$(Format-Html $by)</span><span><b>Run</b>$($M.Started.ToString('yyyy-MM-dd HH:mm'))</span><span><b>Access</b>read-only</span><span><b>Script</b>v$ScriptVersion</span>$Lead</div>$conf</div></header>"
}

function Get-HtmlPage {
    param([string]$Title, [string]$Hero, [string]$Nav, [string]$Body, [string]$BodyClass)
    $foot = "<footer class='page'><div class='aboutcard'>$(Get-HtmlAbout)</div>Generated by Invoke-PPCSReview v$ScriptVersion. Results are point-in-time and read-only.$(if ($script:Redaction.Active) { '<!--ppcs-redaction-footer-->' })</footer>"
    return "<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'><!--ppcs-csp--><meta name='viewport' content='width=device-width,initial-scale=1'><title>$(Format-Html $Title)</title><style>$(Get-ReportCss)$(Get-InsightCss)</style></head><body class='$BodyClass'>$Hero$Nav<main class='wrap'>$Body</main>$foot<script>$(Get-ReportJs)</script></body></html>"
}

function Write-HtmlPage {
    param([string]$Path, [string]$Html)
    $text = $Html
    if ($script:Redaction.Active) {
        # The banners are added after redaction so their wording can never be changed by it.
        $text = (Protect-Html $text).Replace('<!--ppcs-redaction-banner-->', (Get-RedactionBanner 'Cover')).Replace('<!--ppcs-redaction-footer-->', (Get-RedactionBanner 'Footer'))
    }
    $text = $text.Replace('<!--ppcs-csp-->', (Get-CspMeta))
    [System.IO.File]::WriteAllText($Path, $text, (New-Object System.Text.UTF8Encoding($true)))
}

# ---- executive overview
function Get-HtmlExecutive {
    param($M)
    $x = $M.Exec
    $f = $x.Fix
    $o = $M.Overall
    $drift = $M.Drift
    $prev = $null
    if ($drift -and $drift.Used -gt 0) { $prev = $drift.Previous }
    $levelName = if ($f.Level -eq 'Unrated') { 'Not rated' } else { $f.Level }
    $scoreTxt = if ($null -ne $o.Score) { "$($o.Score)" } else { '&ndash;' }
    $pctMark = if ($null -ne $o.Score) { "<small style='font-size:14px'>%</small>" } else { '' }
    $ringP = if ($null -ne $o.Score) { [int]$o.Score } else { 0 }
    if ($f.Level -eq 'Unrated') { $headline = "Only $($o.Scored) automated check(s) returned a result, so the tenant cannot be rated yet." }
    elseif ($f.Fixes -eq 0) { $headline = 'The automated checks found no open gaps, so no fixes are recommended.' }
    else {
        $headline = "<b>$($f.UrgentOrHigh) of $($f.Fixes)</b> recommended fixes ($($f.Share)%) are urgent or high risk: <b>$($f.Urgent) urgent</b> ($($f.UrgentFail) failing, $($f.UrgentWarn) partly met) and <b>$($f.High) high risk</b> ($($f.HighFail) failing, $($f.HighWarn) partly met)."
        if (@($x.Hot).Count -gt 0) { $headline += " $($x.QuickWins) of them are quick wins that an administrator can finish by changing a setting." }
    }
    $cautions = New-Object System.Collections.ArrayList
    if ($o.Provisional) { [void]$cautions.Add("Provisional: $($o.UnverifiedAll) of $($o.Scored + $o.UnverifiedAll) checks could not be verified, so this result may change once the data is available.") }
    if ($f.Verify -gt 0) { [void]$cautions.Add("$($f.Verify) Critical or High check(s) could not be verified. The real risk could be higher until they are checked.") }
    if ($o.Accepted -gt 0) { [void]$cautions.Add("$($o.Accepted) accepted risk(s) ($($o.AcceptedCritical) Critical, $($o.AcceptedHigh) High) are left out of these numbers.") }
    $cautionHtml = if ($cautions.Count -gt 0) { "<ul class='cautions'>" + ((@($cautions | ForEach-Object { "<li>$(Format-Html $_)</li>" })) -join '') + '</ul>' } else { '' }

    $tileRows = New-Object System.Collections.ArrayList
    [void]$tileRows.Add(@($f.Urgent, 'Urgent fixes (Critical)', $(if ($f.Urgent -gt 0) { 'bad' } else { 'good' }), $(if ($prev) { Format-Delta $prev.Fix.Urgent $f.Urgent 'down' } else { '' })))
    [void]$tileRows.Add(@($f.High, 'High-risk fixes (High)', $(if ($f.High -gt 0) { 'warn' } else { 'good' }), $(if ($prev) { Format-Delta $prev.Fix.High $f.High 'down' } else { '' })))
    [void]$tileRows.Add(@($f.Fixes, 'Recommended fixes in total', 'neutral', $(if ($prev) { Format-Delta $prev.Fix.Fixes $f.Fixes 'down' } else { '' })))
    [void]$tileRows.Add(@($x.QuickWins, 'Urgent or high-risk quick wins', 'neutral', ''))
    [void]$tileRows.Add(@($f.Verify, 'Critical or High checks not verified', $(if ($f.Verify -gt 0) { 'warn' } else { 'good' }), ''))
    $tiles = "<div class='tiles' aria-label='Key numbers'>" + ((@($tileRows | ForEach-Object { "<div class='tile $($_[2])'><b>$($_[0])</b><span>$(Format-Html $_[1])</span>$($_[3])</div>" })) -join '') + '</div>'
    $verdict = @"
<section class='panel' id='overview'><h2>Overall risk</h2><p class='lead'>The overall level of risk and how much of the recommended work is urgent. Every number comes from the same findings as the full report.</p>
<div class='riskhero rk-$($f.Key)'><div class='riskbadge'><span class='k'>Overall risk</span><span class='v'>$(Format-Html $levelName)</span></div>
<div><p class='riskmean'>$headline</p><p class='small'>$(Format-Html $RiskMeaning[$f.Level])</p>$cautionHtml</div>
<div class='ringbox b-$($o.Band.Key)'><div class='ring' style='--p:$ringP'><span>$scoreTxt$pctMark</span></div><span>Maturity: $(Format-Html $o.Band.Name)</span></div></div>
$tiles</section>
"@

    $seg = { param($n, $cls, $label) if ([int]$n -gt 0) { "<i class='$cls' style='flex:$([int]$n)' title='$($label): $([int]$n)'></i>" } else { '' } }
    $bar = "<div class='stack big' role='img' aria-label='Urgent $($f.Urgent), high risk $($f.High), medium $($f.Medium), low $($f.Low)'>$(& $seg $f.Urgent 'u' 'Urgent')$(& $seg $f.High 'h' 'High risk')$(& $seg $f.Medium 'm' 'Medium')$(& $seg $f.Low 'l' 'Low')</div>"
    $legend = "<ul class='legend'><li><i class='i-fail'></i><b>$($f.Urgent)</b> Urgent (Critical severity)</li><li><i class='i-warn'></i><b>$($f.High)</b> High risk (High severity)</li><li><i class='i-mod'></i><b>$($f.Medium)</b> Medium</li><li><i class='i-na'></i><b>$($f.Low)</b> Low</li></ul>"
    $sevMeaning = @{ Critical = 'Urgent: contain within 30 days'; High = 'High risk: standardize within 60 days'; Medium = 'Plan within 90 days'; Low = 'Improve when convenient' }
    $sevRows = @(foreach ($s in $SeverityOrder) {
            $fails = @($M.Actions | Where-Object { $_.Finding.Status -eq 'Fail' -and $_.Finding.Severity -eq $s }).Count
            $warns = @($M.Actions | Where-Object { $_.Finding.Status -eq 'Warning' -and $_.Finding.Severity -eq $s }).Count
            $share = if ($f.Fixes -gt 0) { [int][math]::Round(100 * ($fails + $warns) / $f.Fixes, 0) } else { 0 }
            [pscustomobject]@{ Severity = $s; 'What it means' = $sevMeaning[$s]; Failed = $fails; 'Partly met' = $warns; Total = ($fails + $warns); 'Share of all fixes' = "$share%" }
        })
    $fixes = "<section class='panel' id='fixes'><h2>Recommended fixes by urgency</h2><p class='lead'>A fix is an open gap: a control that failed or is only partly met. Urgent means Critical severity and high risk means High severity, the two groups the roadmap puts first. Findings that share a root cause count once.</p><div class='twocol'><div>$bar<p class='chartnote'>$($f.UrgentOrHigh) of $($f.Fixes) fixes are urgent or high risk ($($f.Share)%).</p></div><div>$legend</div></div>$(Format-HtmlTable -Rows $sevRows -Columns @('Severity', 'What it means', 'Failed', 'Partly met', 'Total', 'Share of all fixes') -ChipColumns @('Severity'))</section>"

    $li = ''
    $rank = 0
    foreach ($r in @($x.Top)) {
        $rank++
        $fd = $r.Finding
        $related = ''
        if (@($r.Entry.Related).Count -gt 1) { $related = " <span class='small'>Also counted in $(Format-Html ((@($r.Entry.Related | Select-Object -Skip 1)) -join ', '))</span>" }
        $val = Get-ShortText $(if ($fd.Value) { $fd.Value } else { $fd.Detail }) 190
        $act = Get-FirstSentence $fd.Recommendation 220
        $actHtml = if ($act) { "<div class='a'>$(Format-Html $act)</div>" } else { '' }
        $whyTxt = Get-WhyText $fd
        if ($act -and $whyTxt) { $actHtml += "<div class='w'>$(Format-Html $whyTxt)</div>" }
        $actHtml += "<div class='rt'><b>Suggested owner:</b> $(Format-Html $r.Role) &middot; <b>Effort:</b> $(Format-Html $r.Effort)</div>"
        $li += "<li><span class='n'>$rank</span><div><div class='t'>$(Format-StatusChip $fd.Status) $(Format-SeverityChip $fd.Severity) <a href='report.html#f-$($fd.Key)'>$(Format-Html $fd.Title)</a> <span class='fid'>$(Format-Html $fd.Id)</span>$related</div><div class='v'>$(Format-Html $val)</div>$actHtml</div></li>"
    }
    $more = @($x.Hot).Count - $rank
    if ($li) { $topBody = "<ol class='fixlist'>$li</ol>" + $(if ($more -gt 0) { "<p class='small' style='margin-top:10px'>$more more urgent or high-risk fix(es) are listed in the roadmap of the <a href='report.html#roadmap'>full report</a>.</p>" } else { '' }) }
    else { $topBody = '<p>No urgent or high-risk fixes are open.</p>' }
    $top = "<section class='panel' id='top'><h2>Urgent and high-risk fixes</h2><p class='lead'>The most important fixes first: urgent (Critical) before high risk (High), failed controls before partly met ones. Each title opens the finding in the full report.</p>$topBody</section>"

    $roleRows = @($x.ByRole | ForEach-Object { [pscustomobject]@{ 'Suggested owner' = $_.Role; Urgent = $_.Urgent; 'High risk' = $_.High; Total = $_.Total; 'Quick wins' = $_.QuickWins } })
    $effortHelp = @{ 'Quick win' = 'a setting an administrator can change'; 'Policy or process change' = 'needs a decision or a procedure'; 'Project' = 'needs planning and time' }
    $effortCards = "<div class='diffgrid'>" + ((@($x.ByEffort | ForEach-Object { "<div class='mini'><b>$($_.Count)</b><span>$(Format-Html $_.Effort): $(Format-Html $effortHelp[$_.Effort])</span></div>" })) -join '') + '</div>'
    $ownersBody = if ($roleRows.Count -gt 0) { "$effortCards$(Format-HtmlTable -Rows $roleRows -Columns @('Suggested owner', 'Urgent', 'High risk', 'Total', 'Quick wins') -BarColumn 'Total')" } else { '<p class=''small''>No urgent or high-risk fixes, so no one needs to act urgently.</p>' }
    $owners = "<section class='panel' id='owners'><h2>Who needs to act</h2><p class='lead'>The urgent and high-risk fixes by the role best placed to make them, and how much work they are. The suggested owner is a starting point; adjust it for your organization.</p>$ownersBody</section>"

    $areaRows = @($x.ByArea | Select-Object -First 8 | ForEach-Object { [pscustomobject]@{ Area = "$($_.Topic). $($_.Name)"; Urgent = $_.Urgent; 'High risk' = $_.High; Total = $_.Total; Maturity = $(if ($null -ne $_.Score) { "$($_.Band) $($_.Score)%" } else { 'Not scored' }) } })
    $areasBody = if ($areaRows.Count -gt 0) { Format-HtmlTable -Rows $areaRows -Columns @('Area', 'Urgent', 'High risk', 'Total', 'Maturity') -BarColumn 'Total' } else { "<p class='small'>No area has an urgent or high-risk fix.</p>" }
    $areas = "<section class='panel' id='areas'><h2>Where the risk is concentrated</h2><p class='lead'>The assessment areas that hold the most urgent and high-risk fixes, with each area's maturity.</p>$areasBody</section>"

    $planDefs = @(
        @('Contain', 'Contain', 'Days 0-30', 'Critical gaps and partly met critical controls'),
        @('Standardize', 'Standardize', 'Days 31-60', 'High-severity items and medium gaps'),
        @('Automate', 'Automate and measure', 'Days 61-90', 'Medium partials and low gaps'),
        @('Optimize', 'Optimize', 'Beyond 90 days', 'Low-severity improvements')
    )
    $planCards = "<div class='diffgrid'>" + ((@($planDefs | ForEach-Object { "<div class='mini'><b>$($x.Plan[$_[0]])</b><span>$(Format-Html $_[1]) ($(Format-Html $_[2])): $(Format-Html $_[3])</span></div>" })) -join '') + '</div>'
    $plan = "<section class='panel' id='plan'><h2>30/60/90-day plan at a glance</h2><p class='lead'>How many fixes fall into each window of the roadmap. The full report lists every item with its owner and effort.</p>$planCards<p class='small'>See the <a href='report.html#roadmap'>roadmap</a> in the full report.</p></section>"

    $trend = ''
    if ($drift -and $drift.Used -gt 0) {
        $trendRows = @($drift.History | Select-Object -Last 8 | ForEach-Object { [pscustomobject]@{ Run = $_.Run; 'Risk level' = $_.RiskLevel; Urgent = $_.UrgentFixes; 'High risk' = $_.HighRiskFixes; 'Recommended fixes' = $_.RecommendedFixes; 'Maturity %' = $_.Maturity } })
        [array]::Reverse($trendRows)
        $trend = "<section class='panel' id='trend'><h2>Trend</h2><p class='lead'>This run against the $($drift.Used) earlier run(s) of this tenant found next to it. The <a href='drift-report.html'>tenant configuration drift report</a> shows what changed.</p>$(Format-HtmlTable -Rows $trendRows -Columns @('Run', 'Risk level', 'Urgent', 'High risk', 'Recommended fixes', 'Maturity %') -ChipColumns @('Risk level') -Class 'st')</section>"
    }

    $autoCov = @($M.Coverage | Where-Object { $_.Coverage -like 'Automated*' }).Count
    $covTotal = @($M.Coverage).Count
    $okPct = if ($M.Health.Total -gt 0) { [int][math]::Round(100 * $M.Health.Ok / $M.Health.Total, 0) } else { 100 }
    $covText = if ($covTotal -gt 0) { "$autoCov of $covTotal checklist items have an automated check; the rest need a manual review." } else { 'The checklist was not available, so coverage is not calculated.' }
    $levels = "<ul><li><b>Critical</b>: an urgent control is failing.</li><li><b>High</b>: no urgent control is failing, but one is only partly met or a high-risk control is failing.</li><li><b>Moderate</b>: no urgent gap and no failing high-risk control, but a high-risk control is partly met or a medium-risk control is failing.</li><li><b>Low</b>: nothing above that is open.</li></ul>"
    $scope = "<section class='panel' id='scope'><h2>How to read this overview</h2><ul class='notes'><li><b>Severity</b> is the checklist's default priority for the control: how serious it is if it is a gap. Adjust it for the customer's likelihood and impact.</li><li><b>Overall risk</b> is the worst open gap. $levels</li><li><b>Scope:</b> $(Format-Html $covText) $($M.Health.Ok) of $($M.Health.Total) API calls succeeded ($okPct%). Anything that could not be read is Not verified, never a pass.</li><li>Results are a point-in-time, read-only snapshot. The <a href='report.html'>full report</a> has every finding with its evidence, why it matters and Microsoft Learn links.</li></ul></section>"

    $items = New-Object System.Collections.ArrayList
    foreach ($i in @(@('#overview', 'Overview'), @('#fixes', 'Fixes'), @('#top', 'Top fixes'), @('#owners', 'Who acts'), @('#areas', 'Areas'), @('#plan', 'Plan'))) { [void]$items.Add($i) }
    if ($trend) { [void]$items.Add(@('#trend', 'Trend')) }
    [void]$items.Add(@('#scope', 'How to read'))
    [void]$items.Add(@('report.html', 'Full report'))
    foreach ($p in @($M.Pages | Where-Object { $_ -and $_.File -ne 'executive-overview.html' })) { [void]$items.Add(@([string]$p.File, [string]$p.Label)) }
    $body = $verdict + $fixes + $top + $owners + $areas + $plan + $trend + $scope
    return (Get-HtmlPage -Title 'Executive overview' -Hero (Get-HtmlPageHero 'Executive overview' $M) -Nav (Get-HtmlNavBar $items) -Body $body -BodyClass 'exec')
}

# ---- tenant configuration drift
# "Got worse" and "New problem" are drift; the Coverage kind lists changes in what could be verified, which are not.
function Get-HtmlDriftGlance {
    param($D)
    $cur = $D.Current
    $prev = $D.Previous
    $first = $D.First
    $latest = @($D.Latest)
    $tableKinds = @($DriftTables | ForEach-Object { $_.Label } | Select-Object -Unique)
    $ctl = @($latest | Where-Object { $_.Kind -eq 'Control' })
    $worse = @($ctl | Where-Object { $_.Direction -eq 'worse' }).Count
    $better = @($ctl | Where-Object { $_.Direction -eq 'better' }).Count
    $cfg = @($latest | Where-Object { $tableKinds -contains $_.Kind }).Count
    $envE = @($latest | Where-Object { $_.Kind -eq 'Environment' })
    $agE = @($latest | Where-Object { $_.Kind -eq 'Agent' })
    $count = { param($list, $what) @($list | Where-Object { $_.Change -eq $what }).Count }
    $tiles = New-Object System.Collections.ArrayList
    $scoreNow = if ($null -ne $cur.Score) { "$($cur.Score)%" } else { 'n/a' }
    [void]$tiles.Add(@($scoreNow, 'Maturity score', 'neutral', (Format-Delta $prev.Score $cur.Score 'up' ' points')))
    [void]$tiles.Add(@($cur.Fix.UrgentOrHigh, 'Urgent and high-risk fixes', $(if ($cur.Fix.UrgentOrHigh -gt $prev.Fix.UrgentOrHigh) { 'bad' } elseif ($cur.Fix.UrgentOrHigh -lt $prev.Fix.UrgentOrHigh) { 'good' } else { 'neutral' }), (Format-Delta $prev.Fix.UrgentOrHigh $cur.Fix.UrgentOrHigh 'down')))
    [void]$tiles.Add(@($worse, 'Controls that got worse', $(if ($worse -gt 0) { 'bad' } else { 'good' }), ''))
    [void]$tiles.Add(@($better, 'Controls improved or resolved', $(if ($better -gt 0) { 'good' } else { 'neutral' }), ''))
    [void]$tiles.Add(@($cfg, 'Tenant configuration changes', $(if ($cfg -gt 0) { 'warn' } else { 'good' }), ''))
    [void]$tiles.Add(@("$(& $count $envE 'Added') / $(& $count $envE 'Removed') / $(& $count $envE 'Changed')", 'Environments added / removed / changed', $(if ($envE.Count -gt 0) { 'warn' } else { 'good' }), ''))
    [void]$tiles.Add(@("$(& $count $agE 'Added') / $(& $count $agE 'Removed') / $(& $count $agE 'Changed')", 'Agents added / removed / changed', $(if ($agE.Count -gt 0) { 'warn' } else { 'good' }), ''))
    $tileHtml = "<div class='tiles' aria-label='Changes since the previous run'>" + ((@($tiles | ForEach-Object { "<div class='tile $($_[2])'><b>$(Format-Html $_[0])</b><span>$(Format-Html $_[1])</span>$($_[3])</div>" })) -join '') + '</div>'
    $net = ''
    if ($D.Used -gt 1) {
        $fs = if ($null -ne $first.Score) { "$($first.Score)%" } else { 'not rated' }
        $net = "<p>Since the first run ($(Format-Html (Format-RunDate $first.When -DateOnly))): maturity $fs to $scoreNow, urgent and high-risk fixes $($first.Fix.UrgentOrHigh) to $($cur.Fix.UrgentOrHigh), recommended fixes $($first.Fix.Fixes) to $($cur.Fix.Fixes).</p>"
    }
    $range = "$($D.Used) earlier run(s) from $(Format-RunDate $first.When -DateOnly) to $(Format-RunDate $prev.When -DateOnly)"
    return "<section class='panel' id='glance'><h2>Drift at a glance</h2><p class='lead'>This run compared with $(Format-Html $range) of this tenant. The tiles compare it with the previous run ($(Format-Html (Format-RunDate $prev.When))). Drift means a control that got worse, a new problem, or a change in the tenant's configuration.</p>$tileHtml$net</section>"
}

function Get-HtmlDriftTrend {
    param($D)
    $runs = @($D.Runs)
    $labels = @(Get-RunLabel $runs)
    $scores = @($runs | ForEach-Object { $_.Score })
    $scoreChart = Format-LineChartSvg -Values $scores -Labels $labels -Title 'Maturity score per run' -Max 100 -Unit '%'
    $fixChart = Format-FixChartSvg -Runs $runs
    $legend = "<ul class='legend' style='display:flex;gap:16px;flex-wrap:wrap;margin-top:6px'><li><i class='i-fail'></i> Urgent</li><li><i class='i-warn'></i> High risk</li><li><i class='i-na'></i> Other fixes</li></ul>"
    $rows = @($D.History | ForEach-Object {
            [pscustomobject]@{
                Run = $_.Run; Script = $_.ScriptVersion; 'Maturity %' = $_.Maturity; 'Risk level' = $_.RiskLevel; Urgent = $_.UrgentFixes; 'High risk' = $_.HighRiskFixes; 'Recommended fixes' = $_.RecommendedFixes
                Fail = $_.Fail; Warning = $_.Warning; Pass = $_.Pass; 'Not verified' = $_.NotVerified; 'API calls ok %' = $_.ApiCallsSucceeded; Scope = $_.Scope; 'This run' = $_.ThisRun
            }
        })
    [array]::Reverse($rows)
    $tbl = Format-HtmlTable -Rows $rows -Columns @('Run', 'Script', 'Maturity %', 'Risk level', 'Urgent', 'High risk', 'Recommended fixes', 'Fail', 'Warning', 'Pass', 'Not verified', 'API calls ok %', 'Scope', 'This run') -ChipColumns @('Risk level') -Class 'st' -Limit 12 -MoreLabel 'runs'
    return "<section class='panel' id='trend'><h2>Trend across $($runs.Count) runs</h2><p class='lead'>The statistics of each run side by side. Each run is read from its own folder: run-summary.json and findings.json. The same table is in drift-history.csv.</p><div class='twocol'><div><h3 style='margin-top:0'>Maturity score</h3>$scoreChart</div><div><h3 style='margin-top:0'>Recommended fixes</h3>$fixChart$legend</div></div><h3>Run history</h3>$tbl</section>"
}

function Get-HtmlDriftControl {
    param($D)
    $ctl = @($D.Latest | Where-Object { $_.Kind -eq 'Control' })
    $order = { $SeverityOrder.IndexOf([string]$_.Severity) }
    $view = {
        param($events, [bool]$values)
        $rows = @($events | Sort-Object @{ Expression = $order }, Id | ForEach-Object {
                [pscustomobject]@{ Control = $_.Item; Severity = $_.Severity; Change = (Format-ChangeChip $_.Change $_.Direction); Was = $_.Before; Now = $_.After }
            })
        if ($values) { return (Format-HtmlTable -Rows $rows -Columns @('Control', 'Severity', 'Change', 'Was', 'Now') -ChipColumns @('Severity') -HtmlColumns @('Change') -WideColumns @('Control', 'Was', 'Now') -Limit 15 -MoreLabel 'changes') }
        return (Format-HtmlTable -Rows $rows -Columns @('Control', 'Severity', 'Change', 'Was', 'Now') -ChipColumns @('Severity') -HtmlColumns @('Change') -WideColumns @('Control') -Limit 15 -MoreLabel 'changes')
    }
    $groups = @(
        @('Got worse or new problems', @($ctl | Where-Object { $_.Direction -eq 'worse' }), $false, $true),
        @('Improved or resolved', @($ctl | Where-Object { $_.Direction -eq 'better' }), $false, $true),
        @('Risks accepted since the previous run', @($ctl | Where-Object { $_.Change -eq 'Risk accepted' }), $false, $false),
        @('Value changed (same result, different configuration or count)', @($ctl | Where-Object { $_.Change -eq 'Value changed' }), $true, $false)
    )
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<section class='panel' id='controls'><h2>Controls that drifted since the previous run</h2><p class='lead'>Each control is matched on its check ID and title. Pass, Warning and Fail are compared; a control that moved from Info or Not verified into Warning or Fail counts as a new problem. Usage lists and the KPI summary are left out of the value comparison because they change with use, not with configuration.</p>")
    $any = $false
    foreach ($g in $groups) {
        $ev = @($g[1])
        if ($ev.Count -eq 0) { continue }
        $any = $true
        $open = if ($g[3]) { ' open' } else { '' }
        [void]$sb.Append("<details class='sub'$open><summary>$(Format-Html $g[0]) ($($ev.Count))</summary>$(& $view $ev ([bool]$g[2]))</details>")
    }
    if (-not $any) { [void]$sb.Append('<p>No control changed its result or its value since the previous run.</p>') }
    $cov = @($D.Latest | Where-Object { $_.Kind -eq 'Coverage' })
    if ($cov.Count -gt 0) {
        $covRows = @($cov | Sort-Object @{ Expression = $order }, Id | ForEach-Object { [pscustomobject]@{ Control = $_.Item; Severity = $_.Severity; Change = $_.Change; Was = $_.Before; Now = $_.After } })
        [void]$sb.Append("<details class='sub'><summary>Coverage changes, not drift ($($cov.Count))</summary><p class='small'>A control that could not be read (or was not run) in one of the two runs. Check the scope of each run in the run history before you read these as changes in the tenant.</p>$(Format-HtmlTable -Rows $covRows -Columns @('Control', 'Severity', 'Change', 'Was', 'Now') -ChipColumns @('Severity') -WideColumns @('Control') -Limit 15 -MoreLabel 'changes')</details>")
    }
    [void]$sb.Append('</section>')
    return $sb.ToString()
}

function Get-HtmlDriftConfig {
    param($D)
    $kinds = @($DriftTables | ForEach-Object { $_.Label } | Select-Object -Unique)
    $ev = @($D.Latest | Where-Object { $kinds -contains $_.Kind })
    $body = ''
    if ($ev.Count -gt 0) {
        $rows = @($ev | Sort-Object Kind, Item | ForEach-Object { [pscustomobject]@{ Type = $_.Kind; Item = $_.Item; Change = (Format-ChangeChip $_.Change $_.Direction); Was = $_.Before; Now = $_.After } })
        $body = Format-HtmlTable -Rows $rows -Columns @('Type', 'Item', 'Change', 'Was', 'Now') -HtmlColumns @('Change') -WideColumns @('Item', 'Was', 'Now') -Limit 20 -MoreLabel 'changes'
    }
    else { $body = '<p>No change was found in the configuration tables that both runs could read.</p>' }
    $cmp = Format-HtmlTable -Rows @($D.Tables | ForEach-Object { [pscustomobject]@{ Table = $_.Table; 'Compared in both runs' = $(if ($_.Compared -gt 0) { 'Yes' } else { 'Not in both runs' }); 'Rows now' = $(if ($_.Compared -gt 0) { $_.Rows } else { '' }); Changes = $(if ($_.Compared -gt 0) { $_.Changes } else { '' }) } }) -Columns @('Table', 'Compared in both runs', 'Rows now', 'Changes')
    return "<section class='panel' id='config'><h2>Tenant configuration changes</h2><p class='lead'>The tenant settings, data policies, admin role members, Conditional Access policies, environment groups and environment settings that both runs could read, compared row by row. An empty list is only meaningful for a table that was compared in both runs.</p>$body<details class='sub'><summary>Which tables were compared</summary>$cmp</details></section>"
}

function Get-HtmlDriftEntity {
    param($D, [string]$Kind, [string]$Id, [string]$Heading, [string]$Lead)
    $ev = @($D.Latest | Where-Object { $_.Kind -eq $Kind })
    if ($ev.Count -eq 0) { $body = "<p>No $($Kind.ToLower()) was added, removed or changed since the previous run, or the earlier run has no $($Kind.ToLower()) export to compare.</p>" }
    else {
        $rows = @($ev | Sort-Object @{ Expression = { switch ($_.Direction) { 'worse' { 0 } 'better' { 2 } default { 1 } } } }, Item | ForEach-Object { [pscustomobject]@{ $Kind = $_.Item; Change = (Format-ChangeChip $_.Change $_.Direction); Was = $_.Before; Now = $_.After; Rating = $_.Severity } })
        $body = Format-HtmlTable -Rows $rows -Columns @($Kind, 'Change', 'Was', 'Now', 'Rating') -HtmlColumns @('Change') -ChipColumns @('Rating') -WideColumns @('Was', 'Now') -Limit 20 -MoreLabel 'changes'
    }
    return "<section class='panel' id='$Id'><h2>$(Format-Html $Heading)</h2><p class='lead'>$(Format-Html $Lead)</p>$body</section>"
}

function Get-HtmlDriftRecurring {
    param($D)
    $rec = @($D.Recurring)
    if ($rec.Count -eq 0) { return '' }
    $rows = @($rec | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Control = $_.Control; Severity = $_.Severity; 'Slipped back' = $_.SlippedBack; 'Results over the runs' = $_.Trail; 'Latest result' = $_.Latest } })
    return "<section class='panel' id='recurring'><h2>Controls that keep drifting</h2><p class='lead'>Controls that were fixed and then slipped back at least once across the runs. A fix that does not stay fixed needs an owner, a policy or automation, not another one-off change.</p>$(Format-HtmlTable -Rows $rows -Columns @('Id', 'Control', 'Severity', 'Slipped back', 'Results over the runs', 'Latest result') -ChipColumns @('Severity') -WideColumns @('Control') -Limit 15 -MoreLabel 'controls')</section>"
}

function Get-HtmlDriftKpi {
    param($D)
    $kpis = @($D.Kpis)
    if ($kpis.Count -eq 0) { return '' }
    $show = @($D.Runs | Select-Object -Last 6)
    $cols = @(Get-RunLabel $show)
    $rows = @(foreach ($k in $kpis) {
            $o = [ordered]@{ Metric = $k.Metric }
            $vals = @($k.Values)
            $tail = @($vals | Select-Object -Last 6)
            for ($i = 0; $i -lt $cols.Count; $i++) {
                $v = if ($i -lt $tail.Count) { $tail[$i] } else { $null }
                $o[$cols[$i]] = if ($null -eq $v) { '' } else { "$v" }
            }
            $o['Change'] = if ($k.Change) { "<span class='dl $(if ($k.Class -eq 'neutral') { 'flat' } else { $k.Class })'>$(Format-Html $k.Change)</span>" } else { '' }
            $o['Trend'] = Format-SparklineSvg $vals
            [pscustomobject]$o
        })
    $columns = @('Metric') + $cols + @('Change', 'Trend')
    return "<section class='panel' id='kpis'><h2>Governance KPI trend</h2><p class='lead'>The governance KPIs of each run (the most recent $($show.Count) are shown). Change compares this run with the previous one: green is an improvement, red is a step backward. The same numbers are in run-summary.json.</p>$(Format-HtmlTable -Rows $rows -Columns $columns -HtmlColumns @('Change', 'Trend'))</section>"
}

function Get-HtmlDriftArea {
    param($D)
    $show = @($D.Runs | Select-Object -Last 6)
    $showLabels = @(Get-RunLabel $show)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("<section class='panel' id='areas'><h2>Maturity by assessment area</h2><p class='lead'>The score of each of the 18 areas in the most recent $($show.Count) runs, colored by maturity band (below 40 At risk, 40-69 Developing, 70-89 Established, 90 and above Leading). A blank cell means the area had no scored checks in that run.</p>")
    [void]$sb.Append("<div class='tablewrap'><table class='data'><thead><tr><th scope='col'>Area</th>")
    foreach ($l in $showLabels) { [void]$sb.Append("<th scope='col'>$(Format-Html $l)</th>") }
    [void]$sb.Append("<th scope='col'>Change</th><th scope='col'>Since first run</th></tr></thead><tbody>")
    foreach ($a in @($D.Areas)) {
        [void]$sb.Append("<tr><td><b>$($a.Topic)</b> $(Format-Html $a.Name)</td>")
        $tail = @($a.Values | Select-Object -Last 6)
        for ($i = 0; $i -lt $show.Count; $i++) {
            $v = if ($i -lt $tail.Count) { $tail[$i] } else { $null }
            if ($null -eq $v) { [void]$sb.Append("<td class='hm hm-none'></td>"); continue }
            $band = Get-MaturityBand ([int]$v) 0
            [void]$sb.Append("<td class='hm hm-$($band.Key)'>$v%</td>")
        }
        [void]$sb.Append("<td>$(Format-Delta $a.Was $a.Now 'up' ' points')</td><td>$(if ($null -ne $a.SinceFirst) { Format-Delta 0 $a.SinceFirst 'up' ' points' } else { '' })</td></tr>")
    }
    [void]$sb.Append('</tbody></table></div></section>')
    return $sb.ToString()
}

function Get-HtmlDriftHistory {
    param($D)
    $ev = @($D.Events | Where-Object { $_.Kind -ne 'Coverage' } | Sort-Object @{ Expression = 'Run'; Descending = $true }, Kind, Item | Select-Object -First 1500)
    if ($ev.Count -eq 0) { return '' }
    $rows = @($ev | ForEach-Object { [pscustomobject]@{ Run = (Format-RunDate $_.Run -DateOnly); Type = $_.Kind; Item = $_.Item; Change = (Format-ChangeChip $_.Change $_.Direction); Was = $_.Before; Now = $_.After } })
    $total = @($D.Events | Where-Object { $_.Kind -ne 'Coverage' }).Count
    $cap = if ($total -gt $ev.Count) { " The newest $($ev.Count) of $total are shown; all of them are in drift-changes.csv." } else { ' The same list is in drift-changes.csv.' }
    return "<section class='panel' id='history'><h2>Every change between runs</h2><p class='lead'>All the changes found between each pair of consecutive runs, newest first. Run is the date of the later run of the pair.$cap</p>$(Format-HtmlTable -Rows $rows -Columns @('Run', 'Type', 'Item', 'Change', 'Was', 'Now') -HtmlColumns @('Change') -WideColumns @('Item', 'Was', 'Now') -Class 'st' -Limit 25 -MoreLabel 'changes')</section>"
}

function Get-HtmlDriftNote {
    param($D)
    $items = New-Object System.Collections.ArrayList
    $where = if ($script:Redaction.Active) { 'the folder that holds the earlier runs' } else { "<b>$(Format-Html $D.Root)</b>" }
    [void]$items.Add("Earlier runs were looked for in $where`: $($D.Looked) folder(s) with a run summary, $($D.Used) used. Only runs of this tenant that were not made with -Redact are used, the most recent $($script:HistoryRunLimit) at most (-MaxHistoryRuns). Change the folder with -HistoryPath; turn this page off with -SkipDrift.")
    foreach ($n in @($D.Notes)) { [void]$items.Add((Format-Html $n)) }
    [void]$items.Add('Controls are matched on check ID and title, environments and agents on their ID, and configuration table rows on their key columns. Dates, times and "days from today" are ignored when two values are compared. The page counts a control that moved from Info or Not verified into Warning or Fail as a new problem, so its numbers can differ a little from Since the last run (-BaselinePath).')
    [void]$items.Add('Earlier runs are only read. Nothing in them or in the tenant is changed.')
    if ($script:Redaction.Active) { [void]$items.Add('Redacted output: the earlier wording of a value is not shown (it can name things that no longer exist). Names from earlier runs are replaced like every other name.') }
    $skipHtml = ''
    if (@($D.Skipped).Count -gt 0) {
        $skipHtml = "<details class='sub'><summary>Folders that were looked at but not used ($(@($D.Skipped).Count))</summary>$(Format-HtmlTable -Rows @($D.Skipped | ForEach-Object { [pscustomobject]@{ Folder = $(if ($script:Redaction.Active) { '' } else { $_.Folder }); Reason = $_.Reason } }) -Columns @('Folder', 'Reason') -WideColumns @('Reason') -Limit 15 -MoreLabel 'folders')</details>"
    }
    $li = (@($items | ForEach-Object { "<li>$_</li>" })) -join ''
    return "<section class='panel' id='notes'><h2>About this comparison</h2><ul class='notes'>$li</ul>$skipHtml</section>"
}

function Get-HtmlDrift {
    param($M)
    $d = $M.Drift
    $sections = (Get-HtmlDriftGlance $d) + (Get-HtmlDriftTrend $d) + (Get-HtmlDriftControl $d) + (Get-HtmlDriftConfig $d) +
    (Get-HtmlDriftEntity -D $d -Kind 'Environment' -Id 'environments' -Heading 'Environment changes' -Lead 'Environments that were added, removed or changed since the previous run: type, management, security group, retention, state, audit settings, System Administrator count and risk rating. Better or worse follows the change in the environment risk score.') +
    (Get-HtmlDriftEntity -D $d -Kind 'Agent' -Id 'agents' -Heading 'Agent changes' -Lead 'Copilot Studio agents that were added, removed or changed since the previous run: name, environment, owner, authentication, channels, publishing and risk rating. Better or worse follows the change in the agent risk score.') +
    (Get-HtmlDriftRecurring $d) + (Get-HtmlDriftKpi $d) + (Get-HtmlDriftArea $d) + (Get-HtmlDriftHistory $d) + (Get-HtmlDriftNote $d)
    $items = New-Object System.Collections.ArrayList
    foreach ($i in @(@('#glance', 'At a glance'), @('#trend', 'Trend'), @('#controls', 'Controls'), @('#config', 'Configuration'), @('#environments', 'Environments'), @('#agents', 'Agents'))) { [void]$items.Add($i) }
    if (@($d.Recurring).Count -gt 0) { [void]$items.Add(@('#recurring', 'Keeps drifting')) }
    foreach ($i in @(@('#kpis', 'KPIs'), @('#areas', 'Areas'), @('#history', 'All changes'), @('#notes', 'About'))) { [void]$items.Add($i) }
    [void]$items.Add(@('report.html', 'Full report'))
    foreach ($p in @($M.Pages | Where-Object { $_ -and $_.File -ne 'drift-report.html' })) { [void]$items.Add(@([string]$p.File, [string]$p.Label)) }
    return (Get-HtmlPage -Title 'Tenant configuration drift' -Hero (Get-HtmlPageHero 'Tenant configuration drift' $M) -Nav (Get-HtmlNavBar $items) -Body $sections -BodyClass 'drift')
}

# Every change found between runs, one row each, for drift-changes.csv.
function Get-DriftChangeRow {
    param($D)
    return @($D.Events | Sort-Object @{ Expression = 'Run'; Descending = $true }, Kind, Item | ForEach-Object {
            [pscustomobject][ordered]@{
                Run = (Format-RunDate $_.Run); ComparedWith = (Format-RunDate $_.Since); Type = $_.Kind; CheckId = $_.Id; Item = $_.Item; Change = $_.Change
                Direction = $_.Direction; Severity = $_.Severity; Was = $_.Before; Now = $_.After
            }
        })
}

# Builds the extra pages, File => HTML. A page that fails to build is replaced by a short notice (and listed under Limitations), so a link in the report never leads nowhere.
function Get-InsightPage {
    param($M)
    $pages = [ordered]@{}
    foreach ($p in @($M.Pages | Where-Object { $_ })) {
        $file = [string]$p.File
        try { $pages[$file] = $(if ($file -eq 'drift-report.html') { Get-HtmlDrift $M } else { Get-HtmlExecutive $M }) }
        catch {
            Add-Limitation 'Report pages' "$($p.Label) could not be built, so the page only says so: $($_.Exception.Message)"
            try {
                $note = "<section class='panel'><h2>$(Format-Html $p.Label)</h2><p>This page could not be built. The reason is listed under Limitations in the <a href='report.html'>full report</a>.</p></section>"
                $pages[$file] = Get-HtmlPage -Title ([string]$p.Label) -Hero (Get-HtmlPageHero ([string]$p.Label) $M) -Nav (Get-HtmlNavBar @(, @('report.html', 'Full report'))) -Body $note -BodyClass ''
            }
            catch { $pages[$file] = "<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'><title>$(Format-Html $p.Label)</title></head><body><p>This page could not be built. See the full report.</p></body></html>" }
        }
    }
    return $pages
}

# ---- redaction (-Redact share-safe mode)
# Names, accounts, GUIDs and URLs from the tenant are replaced with consistent pseudonyms at the OUTPUT boundary only. The checks,
# scores and rankings run on the real values; every string written to a file then passes through Protect-Text (CSV cells, JSON
# values, evidence file names) or Protect-Html (report.html). What gets replaced comes from a registry of the sensitive values
# found in the run (inventory, owners, evidence tables, run parameters) plus catch-all patterns for emails, GUIDs and tenant,
# Dataverse, SharePoint and Power Pages hosts. Pseudonyms are numbered in registration order (sorted by name within each kind) and
# are never derived from the real value. Values that are common words (Production, Test, ...) are not replaced: they carry no
# identity, and replacing them everywhere would corrupt the report text and the Type column.

# Label used in the pseudonym, and the hex digit that starts a pseudonym GUID. Single kinds use the bare label.
$script:RedactionKinds = @{
    Environment = @{ Label = 'Environment'; Code = 'e' }
    Agent = @{ Label = 'Agent'; Code = 'a' }
    App = @{ Label = 'App'; Code = 'b' }
    Flow = @{ Label = 'Flow'; Code = 'f' }
    Site = @{ Label = 'Site'; Code = 'c' }
    Policy = @{ Label = 'Policy'; Code = 'd' }
    Group = @{ Label = 'Environment group'; Code = '2' }
    SecurityGroup = @{ Label = 'Security group'; Code = '3' }
    User = @{ Label = 'User'; Code = '1' }
    Component = @{ Label = 'Component'; Code = '6' }
    Network = @{ Label = 'IP range'; Code = '8' }
    Path = @{ Label = 'Local path'; Code = '0' }
    Host = @{ Label = 'Host'; Code = '7' }
    Item = @{ Label = 'Item'; Code = '5' }
    Team = @{ Label = 'Team'; Code = '9' }
    BusinessUnit = @{ Label = 'Business unit'; Code = '9' }
    Guid = @{ Label = 'Id'; Code = '9' }
    Tenant = @{ Label = 'Tenant'; Code = '4'; Single = $true }
    Customer = @{ Label = 'Customer'; Code = '4'; Single = $true }
}

$script:RedactionGenericWords = @(
    'production', 'prod', 'sandbox', 'test', 'tests', 'testing', 'dev', 'development', 'developer', 'trial', 'default', 'demo', 'sample', 'training', 'staging'
    'teams', 'user', 'users', 'admin', 'admins', 'administrator', 'owner', 'system', 'tenant', 'name', 'group', 'groups', 'policy', 'policies', 'agent', 'agents'
    'app', 'apps', 'flow', 'flows', 'site', 'sites', 'environment', 'environments', 'copilot', 'dataverse', 'microsoft', 'sharepoint', 'power', 'platform'
    'yes', 'no', 'none', 'n/a', 'unknown', 'other', 'all', 'any', 'general', 'standard', 'personal', 'public', 'private', 'internal', 'external', 'main', 'primary'
    'global administrator', 'power platform administrator', 'dynamics 365 administrator'
    'system administrator', 'system customizer', 'environment maker', 'bot contributor', 'bot transcript viewer', 'bot author (deprecated)', 'bot author'
)

# Evidence, usage and agent columns that hold a name of a given kind (an ordered list, so numbering is the same on every run).
$script:RedactionColumns = @(
    @{ Name = 'Environment'; Kind = 'Environment' }
    @{ Name = 'Agent'; Kind = 'Agent' }
    @{ Name = 'App'; Kind = 'App' }
    @{ Name = 'Flow'; Kind = 'Flow' }
    @{ Name = 'Site'; Kind = 'Site' }
    @{ Name = 'Policy'; Kind = 'Policy' }
    @{ Name = 'Group'; Kind = 'Group' }
    @{ Name = 'SecurityGroup'; Kind = 'SecurityGroup' }
    @{ Name = 'Security group'; Kind = 'SecurityGroup' }
    @{ Name = 'Team'; Kind = 'Team' }
    @{ Name = 'BusinessUnit'; Kind = 'BusinessUnit' }
    @{ Name = 'ParentBusinessUnit'; Kind = 'BusinessUnit' }
    @{ Name = 'Profile'; Kind = 'Item' }
    @{ Name = 'Variable'; Kind = 'Item' }
    @{ Name = 'Solution'; Kind = 'Item' }
    @{ Name = 'Publisher'; Kind = 'Item' }
    @{ Name = 'Endpoint'; Kind = 'Item' }
    @{ Name = 'Roles'; Kind = 'Item'; Split = $true }
    @{ Name = 'DestinationHost'; Kind = 'Host' }
    @{ Name = 'Resource'; Kind = 'Item' }
    @{ Name = 'Components'; Kind = 'Component'; Split = $true }
    @{ Name = 'AllowedIpRanges'; Kind = 'Network'; Split = $true }
    @{ Name = 'Url'; Kind = 'Host' }
    @{ Name = 'SharePointSites'; Kind = 'Host'; Split = $true }
    @{ Name = 'PublicSites'; Kind = 'Host'; Split = $true }
    @{ Name = 'HttpHosts'; Kind = 'Host'; Split = $true }
    @{ Name = 'ExternalHosts'; Kind = 'Host'; Split = $true }
)
$script:RedactionUserColumns = @('Owner', 'OwnerUpn', 'Upn', 'User', 'DisplayName', 'Guest', 'ApplicationUser', 'CreatedBy', 'Account', 'Administrator')

# Catch-all patterns, tried on every string: SharePoint sites (host and path), Dataverse and Dynamics hosts, tenant domains,
# Power Pages portals, environment- and tenant-specific Power Platform API hosts, email addresses and GUIDs.
$script:RedactionPattern = @(
    '(?<![\p{L}\p{N}@.-])(?:https?://)?[a-z0-9][a-z0-9-]*\.sharepoint\.com(?:/[^\s''"<>,;)\]]*)?'
    '(?<![\p{L}\p{N}@.-])(?:https?://)?(?:[a-z0-9][a-z0-9-]*\.)+dynamics\.com'
    '(?<![\p{L}\p{N}@.-])(?:https?://)?[a-z0-9][a-z0-9-]*\.onmicrosoft\.com'
    '(?<![\p{L}\p{N}@.-])(?:https?://)?[a-z0-9][a-z0-9-]*\.(?:powerappsportals|microsoftcrmportals|powerpagesites)\.(?:com|us|cn)'
    '(?<![\p{L}\p{N}@.-])(?:https?://)?[a-z0-9][a-z0-9-]*(?:\.[a-z0-9-]+)*\.(?:environment|tenant)\.api\.powerplatform\.(?:com|us)'
    '(?<![\p{L}\p{N}._%+''-])[\p{L}\p{N}._%+''-]+@[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)+'
    '(?<![0-9a-f])[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(?![0-9a-f])'
) -join '|'

function Get-RedactionShape {
    param([string]$Value)
    if ($Value -match '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') { return 'guid' }
    if ($Value -match '^[^@\s]+@[^@\s]+\.[^@\s]+$') { return 'email' }
    if ($Value -match '^https?://') { return 'url' }
    return 'text'
}

function Get-RedactionNumber {
    param([string]$Counter)
    $c = $script:Redaction.Counters
    $c[$Counter] = 1 + [int]$c[$Counter]
    return [int]$c[$Counter]
}

# Words that appear in the report's own static text (checklist, why rules, topic names), so a single-word name that is also
# ordinary report vocabulary is left alone instead of corrupting the prose.
function Get-RedactionVocabulary {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($w in $script:RedactionGenericWords) { [void]$set.Add($w) }
    $texts = New-Object System.Collections.ArrayList
    foreach ($row in @($script:Checklist.Values)) { foreach ($p in $row.PSObject.Properties) { [void]$texts.Add([string]$p.Value) } }
    foreach ($t in (@($TopicNames.Values) + @($TopicWhy.Values))) { [void]$texts.Add([string]$t) }
    foreach ($s in @($StartHere)) { [void]$texts.Add([string]$s.Check); [void]$texts.Add([string]$s.Question) }
    foreach ($w in @($WhyRules)) { [void]$texts.Add([string]$w.Why); [void]$texts.Add([string]$w.Title) }
    foreach ($l in @($Learn.Values)) { [void]$texts.Add([string]@($l)[0]) }
    foreach ($t in $texts) { foreach ($m in [regex]::Matches($t, '[A-Za-z]{3,}')) { [void]$set.Add($m.Value) } }
    return , $set
}

function Optimize-RedactionIndex {
    param([string]$Key)
    $list = $script:Redaction.First[$Key]
    if ($list.Count -gt 1) { $list.Sort(); $list.Reverse() }
}

# Registers one sensitive value and returns its entry (Value, Alias, Kind, Number), or $null when it is too short, generic or kept.
function Add-RedactionValue {
    param([string]$Value, [string]$Kind = 'Item', [int]$Number = 0, [switch]$AsHost)
    $r = $script:Redaction
    $v = ([string]$Value).Trim()
    if ($v.Length -lt 3) { return $null }
    $known = $r.Exact[$v]
    if ($known) { return $known }
    if ($r.Keep.Contains($v)) { return $null }
    if (-not $script:RedactionKinds.ContainsKey($Kind)) { $Kind = 'Item' }
    $meta = $script:RedactionKinds[$Kind]
    $shape = if ($AsHost) { 'host' } else { Get-RedactionShape $v }
    # A name that is ordinary report vocabulary is left alone, and so is a host with no dot in it (an agent HTTP node can call a placeholder host such as "dataverse"),
    # because registering the word would replace it everywhere in the report text.
    if (($shape -eq 'text' -or ($shape -eq 'host' -and $v -notmatch '\.')) -and $Kind -ne 'Customer' -and $Kind -ne 'Tenant' -and $r.Vocabulary.Contains($v)) { $r.Skipped = 1 + [int]$r.Skipped; return $null }
    $n = $Number
    $alias = ''
    if ($shape -eq 'guid') {
        $n = Get-RedactionNumber ('G' + $meta.Code)
        $alias = '{0}0000000-0000-0000-0000-{1:D12}' -f $meta.Code, $n
    }
    elseif ($shape -eq 'email') {
        if ($n -le 0) { $n = Get-RedactionNumber 'User' }
        $alias = 'user{0:D3}@redacted.example' -f $n
    }
    elseif ($shape -eq 'url' -or $shape -eq 'host') {
        if ($Kind -eq 'Tenant') { $hostAlias = 'tenant.redacted.example' }
        elseif ($Kind -eq 'Environment' -and $n -gt 0) { $hostAlias = 'org{0:D3}.crm.redacted.example' -f $n }
        else { $n = Get-RedactionNumber 'Host'; $hostAlias = 'host{0:D3}.redacted.example' -f $n }
        $alias = if ($shape -eq 'url') { $v.Substring(0, $v.IndexOf('://') + 3) + $hostAlias } else { $hostAlias }
    }
    elseif ($meta.ContainsKey('Single')) { $alias = $meta.Label }
    else {
        if ($n -le 0) { $n = Get-RedactionNumber $Kind }
        $alias = '{0} {1:D3}' -f $meta.Label, $n
    }
    $entry = [pscustomobject]@{ Value = $v; Alias = $alias; Kind = $Kind; Number = $n; Shape = $shape }
    $r.Exact[$v] = $entry
    [void]$r.Entries.Add($entry)
    [void]$r.AliasSet.Add($alias)
    if ($shape -eq 'text' -or $shape -eq 'host') {
        # Free-text matching looks up runs of whole tokens: the first token picks the possible token counts, then the run itself is looked up.
        $r.Free[$v] = $entry
        $first = $r.Token.Match($v).Value
        if (-not $r.First.ContainsKey($first)) { $r.First[$first] = New-Object System.Collections.ArrayList }
        $count = $r.Token.Matches($v).Count
        if (-not $r.First[$first].Contains($count)) { [void]$r.First[$first].Add($count); if ($r.Ready) { Optimize-RedactionIndex $first } }
    }
    return $entry
}

# A person: a display name or an email address. Suffixes the owner lookup adds ("(disabled)", "(deleted account 1a2b3c4d)") are handled.
function Add-RedactionUser {
    param([string]$Value, [int]$Number = 0)
    $v = ([string]$Value).Trim()
    if ($v -match '^\(deleted account ([0-9a-fA-F]{8})\)$') { return (Add-RedactionValue $Matches[1] 'User') }
    if ($v -eq '(disabled account)') { return $null }
    $v = $v -replace '\s*\(disabled\)$', ''
    return (Add-RedactionValue $v 'User' $Number)
}

# Decides what a catch-all match becomes. In -Scan mode (the post-write check) nothing is allocated and any match that is not a
# pseudonym or a kept value is reported as a survivor.
function Resolve-RedactionMatch {
    param([string]$Value, [switch]$Scan)
    $r = $script:Redaction
    if ($r.Keep.Contains($Value)) { return $null }
    if ($Value -match '[@.]redacted\.example' -or $Value -match '^[0-9a-f]0000000-0000-0000-0000-[0-9]{12}$') { return $null }
    $shape = Get-RedactionShape $Value
    if ($shape -ne 'guid' -and $shape -ne 'email') {
        # Shared Microsoft hosts (for example api.crm.dynamics.com) carry no tenant identity.
        $hostPart = ($Value -replace '^https?://', '') -replace '[/?#].*$', ''
        if ($hostPart -match '^(api|admin|login|www|home|make)\.(crm\d*\.)?dynamics\.com$') { return $null }
    }
    $known = $r.Exact[$Value]
    if ($Scan) { return [pscustomobject]@{ Alias = ''; Kind = $(if ($known) { $known.Kind } else { 'Unregistered' }) } }
    if ($known) { return $known }
    $kind = switch ($shape) { 'guid' { 'Guid' } 'email' { 'User' } default { 'Host' } }
    return (Add-RedactionValue -Value $Value -Kind $kind -AsHost:($shape -eq 'text'))
}

# Registers whatever the catch-all patterns find in a string, so numbering is allocated in a fixed order before any file is written.
function Register-RedactionPattern {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text) -or $Text.Length -lt 8) { return }
    foreach ($m in $script:Redaction.CatchAll.Matches($Text)) { [void](Resolve-RedactionMatch -Value $m.Value) }
}

function Register-RedactionRow {
    param($Row)
    if ($null -eq $Row -or $Row -is [string] -or $Row -is [ValueType]) { return }
    $vals = @{}
    foreach ($p in $Row.PSObject.Properties) { if ($null -ne $p.Value) { $vals[$p.Name] = $p.Value } }
    if ($vals.Count -eq 0) { return }
    foreach ($col in $script:RedactionColumns) {
        if (-not $vals.ContainsKey($col.Name)) { continue }
        $raw = $vals[$col.Name]
        $text = if ($raw -is [System.Collections.IEnumerable] -and $raw -isnot [string]) { (@($raw) -join '; ') } else { [string]$raw }
        $parts = if ($col.ContainsKey('Split')) { @($text -split '\s*[;,]\s*') } else { @($text) }
        foreach ($part in $parts) {
            $s = $part.Trim()
            if ($s.Length -lt 3 -or ($col.Kind -ne 'Network' -and $s -match '^[\d\s.,:%+-]+$')) { continue }
            if ($col.Kind -eq 'Host') {
                $h = ($s -replace '^https?://', '') -replace '[/?#:].*$', ''
                if ($h -match '(^|\.)(microsoft\.com|microsoftonline\.com|office\.com|office365\.com|azure\.com|github\.com|aka\.ms)$') { continue }
                [void](Add-RedactionValue $h 'Host' -AsHost)
                if ($s -match '^https?://') { [void](Add-RedactionValue $s 'Host') }
            }
            else { [void](Add-RedactionValue $s $col.Kind) }
        }
    }
    if ($vals.ContainsKey('Name')) {
        $kind = $null
        if ($vals.ContainsKey('Kind')) { $kind = switch ([string]$vals['Kind']) { 'App' { 'App' } 'Flow' { 'Flow' } 'Agent' { 'Agent' } 'Site' { 'Site' } default { $null } } }
        elseif (-not $vals.ContainsKey('Holder') -and -not $vals.ContainsKey('Setting')) { $kind = 'Item' }
        if ($kind) { [void](Add-RedactionValue ([string]$vals['Name']) $kind) }
    }
    # People: a name and an email in the same row share one number. In the transcript viewer rows a team holder's Name is a team, not a person.
    $userCols = @($script:RedactionUserColumns)
    $teamHolder = ($vals.ContainsKey('Holder') -and [string]$vals['Holder'] -match '(?i)team$')
    if ($teamHolder -and $vals.ContainsKey('Name')) { [void](Add-RedactionValue ([string]$vals['Name']) 'Team') }
    elseif ($vals.ContainsKey('Holder')) { $userCols += 'Name' }
    $email = ''; $name = ''
    foreach ($c in $userCols) {
        if (-not $vals.ContainsKey($c)) { continue }
        $s = ([string]$vals[$c]).Trim()
        if ($s.Length -lt 3) { continue }
        $shape = Get-RedactionShape $s
        if ($shape -eq 'email') { if (-not $email) { $email = $s } }
        elseif ($shape -eq 'guid') { [void](Add-RedactionValue $s 'User') }
        elseif (-not $name) { $name = $s }
    }
    $ne = $null
    if ($name) { $ne = Add-RedactionUser $name }
    if ($email) {
        $ee = Add-RedactionValue $email 'User' $(if ($ne) { $ne.Number } else { 0 })
        # The email was registered earlier under another number: give it the name's number (nothing has been written yet).
        if ($ne -and $ee -and $ne.Shape -eq 'text' -and $ee.Shape -eq 'email' -and $ee.Number -ne $ne.Number -and -not $script:Redaction.Ready) {
            $ee.Number = $ne.Number
            $ee.Alias = 'user{0:D3}@redacted.example' -f $ne.Number
            [void]$script:Redaction.AliasSet.Add($ee.Alias)
        }
    }
}

function Register-RedactionSource {
    $r = $script:Redaction
    # ---- the run itself
    if ($CustomerName) { [void](Add-RedactionValue $CustomerName 'Customer') }
    $tenantLabels = New-Object System.Collections.ArrayList
    $upnDomain = ''
    if (([string]$script:Auth.User) -match '@([^@\s]+)$') { $upnDomain = $Matches[1] }
    foreach ($t in @($script:Auth.TenantGuid, $TenantId, $upnDomain)) {
        $tv = ([string]$t).Trim()
        if (-not $tv -or $tv -eq 'organizations') { continue }
        if ((Get-RedactionShape $tv) -eq 'guid') { [void](Add-RedactionValue $tv 'Tenant'); continue }
        [void](Add-RedactionValue $tv 'Tenant' -AsHost)
        $label = ($tv -split '\.')[0]
        if ($label.Length -ge 4 -and -not $r.Vocabulary.Contains($label)) { [void]$tenantLabels.Add($label) }
    }
    foreach ($u in @($script:Auth.User, $PreparedBy)) { if ($u) { [void](Add-RedactionUser $u) } }
    # ---- owners found through Microsoft Graph
    $ownerKeys = @($script:OwnerNames.Keys | Sort-Object -Property @{ Expression = { [string]$script:OwnerNames[$_] } }, @{ Expression = { [string]$_ } })
    foreach ($k in $ownerKeys) {
        [void](Add-RedactionUser ([string]$script:OwnerNames[$k]))
        [void](Add-RedactionValue ([string]$k) 'User')
    }
    # ---- owner contact addresses (hand-off files) and the owners and approvers named in the exceptions file
    foreach ($u in @($script:OwnerUpns.Values | Sort-Object)) { [void](Add-RedactionUser ([string]$u)) }
    foreach ($ex in @($script:ExceptionRows | Sort-Object -Property Row)) {
        foreach ($p in @($ex.Owner, $ex.ApprovedBy)) { if ($p) { [void](Add-RedactionUser ([string]$p)) } }
    }
    # ---- environments and their groups
    $envs = @($script:EnvMap.Values | Sort-Object -Property @{ Expression = { [string]$_.Name } }, @{ Expression = { [string]$_.Id } })
    foreach ($e in $envs) {
        $ne = Add-RedactionValue ([string]$e.Name) 'Environment'
        $n = if ($ne) { [int]$ne.Number } else { 0 }
        [void](Add-RedactionValue ([string]$e.Id) 'Environment')
        $url = ([string]$e.Url).Trim().TrimEnd('/')
        if ($url) {
            [void](Add-RedactionValue $url 'Environment' $n)
            $hostName = ''
            try { $hostName = ([uri]$url).Host } catch { Write-Verbose "Environment URL '$url' is not a valid URI." }
            if ($hostName) { [void](Add-RedactionValue $hostName 'Environment' $n -AsHost) }
        }
        [void](Add-RedactionValue ([string]$e.DataverseId) 'Environment')
        [void](Add-RedactionValue ([string]$e.SecurityGroupId) 'SecurityGroup')
        [void](Add-RedactionValue ([string]$e.GroupId) 'Group')
        [void](Add-RedactionValue ([string]$e.CreatedById) 'User')
    }
    foreach ($g in @($envs | ForEach-Object { [string]$_.Group } | Where-Object { $_ } | Sort-Object -Unique)) { [void](Add-RedactionValue $g 'Group') }
    # ---- inventory: groups, agents, apps, flows and Power Pages sites
    $inv = $script:Inventory
    if ($inv) {
        foreach ($spec in @(@('Groups', 'Group'), @('Agents', 'Agent'), @('Apps', 'App'), @('Flows', 'Flow'), @('Sites', 'Site'))) {
            $rows = @(Get-OkRows $inv[$spec[0]])
            $sorted = @($rows | Sort-Object -Property @{ Expression = { [string](Get-Prop $_ 'properties.displayName' '') } }, @{ Expression = { [string]$_.name } })
            foreach ($row in $sorted) {
                [void](Add-RedactionValue ([string](Get-Prop $row 'properties.displayName' '')) $spec[1])
                [void](Add-RedactionValue ([string]$row.name) $spec[1])
                [void](Add-RedactionValue ([string](Get-Prop $row 'properties.ownerId' '')) 'User')
                if ($spec[1] -eq 'Site') {
                    $su = ([string](Get-Prop $row 'properties.siteUrl' '')).Trim()
                    if ($su) { Register-RedactionRow ([pscustomobject]@{ Url = $su }) }
                }
            }
        }
    }
    foreach ($a in @($script:AgentView | Sort-Object -Property @{ Expression = { [string]$_.Agent } }, @{ Expression = { [string]$_.Id } })) {
        [void](Add-RedactionValue ([string]$a.Agent) 'Agent')
        [void](Add-RedactionValue ([string]$a.Id) 'Agent')
        [void](Add-RedactionValue ([string]$a.Owner) 'User')
    }
    # ---- Dataverse teams, business units and team administrators read by the team checks (names that may not reach an evidence row)
    foreach ($k in @($script:DvTeams.Keys | Sort-Object)) {
        foreach ($t in @($script:DvTeams[$k].Teams | Sort-Object -Property Name, Id)) {
            [void](Add-RedactionValue ([string]$t.Name) 'Team')
            [void](Add-RedactionValue ([string]$t.BusinessUnit) 'BusinessUnit')
            if ($t.Administrator) { [void](Add-RedactionUser ([string]$t.Administrator)) }
        }
    }
    # ---- evidence, usage and scan rows
    foreach ($f in @($script:Findings)) { foreach ($row in @($f.Evidence)) { Register-RedactionRow $row } }
    foreach ($u in @($script:Usage.Values)) { foreach ($row in @($u.Rows)) { Register-RedactionRow $row } }
    foreach ($row in @($script:DeepAgentRows)) { Register-RedactionRow $row }
    foreach ($row in @($script:OrphanedAssets)) { Register-RedactionRow $row }
    # The tenant name (for example the contoso in contoso.onmicrosoft.com) goes last so a more specific kind, such as an environment with that name, wins.
    foreach ($label in $tenantLabels) { [void](Add-RedactionValue $label 'Tenant') }
    # ---- local paths that show in limitations and run parameters
    foreach ($p in @($ChecklistPath, $BaselinePath, $OutputPath, $scriptDir, (Get-Location).Path)) {
        if (-not $p -or ([string]$p).Length -lt 4) { continue }
        [void](Add-RedactionValue ([string]$p) 'Path')
        $full = ''
        try { $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath([string]$p) } catch { Write-Verbose "Path '$p' could not be resolved." }
        if ($full -and $full.Length -ge 4) { [void](Add-RedactionValue $full 'Path') }
    }
    # ---- catch-all pass over every string that will be written, in a fixed order
    foreach ($f in @($script:Findings)) {
        foreach ($s in @($f.Title, $f.Value, $f.Detail, $f.Recommendation, $f.Source)) { Register-RedactionPattern ([string]$s) }
        foreach ($row in @($f.Evidence)) {
            if ($null -eq $row -or $row -is [ValueType]) { continue }
            if ($row -is [string]) { Register-RedactionPattern $row; continue }
            foreach ($p in $row.PSObject.Properties) { if ($p.Value -is [string]) { Register-RedactionPattern $p.Value } }
        }
    }
    foreach ($l in @($script:Limitations)) { Register-RedactionPattern ([string]$l.Text) }
    foreach ($ex in @($script:ExceptionRows | Sort-Object -Property Row)) { foreach ($s in @($ex.Reason, $ex.Title, (@($ex.Notes) -join ' '))) { Register-RedactionPattern ([string]$s) } }
    foreach ($a in @($script:ApiLog)) { foreach ($s in @($a.Name, $a.Endpoint, $a.Error)) { Register-RedactionPattern ([string]$s) } }
    foreach ($u in @($script:Usage.Values)) { foreach ($row in @($u.Rows)) { foreach ($p in $row.PSObject.Properties) { if ($p.Value -is [string]) { Register-RedactionPattern $p.Value } } } }
}

function Complete-Redaction {
    $r = $script:Redaction
    foreach ($k in @($r.First.Keys)) { Optimize-RedactionIndex $k }
    $r.Ready = $true
}

# Builds the registry from everything the run collected. Call it once the findings are final and before any file is written.
function Initialize-Redaction {
    $r = $script:Redaction
    $r.Ready = $false
    $r.Exact = @{}
    $r.Free = @{}
    $r.First = @{}
    $r.Entries = New-Object System.Collections.ArrayList
    $r.Counters = @{}
    $r.Skipped = 0
    $r.AliasSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $r.Keep = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    # The author's contact details are in the report's About card, and the Microsoft and sign-in client IDs are not tenant data.
    foreach ($k in @('russ.rimmerman@microsoft.com', 'Russ Rimmerman', '00000000-0000-0000-0000-000000000000', '00000007-0000-0000-c000-000000000000', '11648597-926c-4cf3-9c36-bcebb0ba8dcc', '1950a258-227b-4e31-a9cf-717495945fc2', '44367163-eba1-44c3-98af-f5787879f96a', '475226c6-020e-4fb2-8a90-7a972cbfc1d4', '62e90394-69f5-4237-9190-012177145e10', '7df0a125-d3be-4c96-aa54-591f83ff541c')) { [void]$r.Keep.Add($k) }
    $r.Vocabulary = Get-RedactionVocabulary
    $opts = [System.Text.RegularExpressions.RegexOptions]'IgnoreCase, CultureInvariant, Compiled'
    $r.CatchAll = New-Object System.Text.RegularExpressions.Regex($script:RedactionPattern, $opts)
    $r.Token = New-Object System.Text.RegularExpressions.Regex('[\p{L}\p{N}]+|[^\p{L}\p{N}\s]', $opts)
    Register-RedactionSource
    Complete-Redaction
}

# Finds what must be replaced in a string: catch-all matches plus registered values (whole tokens, case-insensitive, longest first).
# Each span is an array: Index, Length, Alias, Kind (arrays are much cheaper than objects when this runs on every string).
function Get-RedactionSpan {
    param([string]$Text, [switch]$Scan)
    $r = $script:Redaction
    $spans = New-Object System.Collections.ArrayList
    foreach ($m in $r.CatchAll.Matches($Text)) {
        $hit = Resolve-RedactionMatch -Value $m.Value -Scan:$Scan
        if ($hit) { [void]$spans.Add(@($m.Index, $m.Length, $hit.Alias, $hit.Kind)) }
    }
    $tokens = $r.Token.Matches($Text)
    $n = $tokens.Count
    for ($i = 0; $i -lt $n; $i++) {
        $t = $tokens[$i]
        $counts = $r.First[$t.Value]
        if ($null -eq $counts) { continue }
        foreach ($k in $counts) {
            $j = $i + $k - 1
            if ($j -ge $n) { continue }
            $last = $tokens[$j]
            $len = $last.Index + $last.Length - $t.Index
            $hit = $r.Free[$Text.Substring($t.Index, $len)]
            if ($null -eq $hit) { continue }
            if ($Scan -and $r.AliasSet.Contains($hit.Value)) { break }
            [void]$spans.Add(@($t.Index, $len, $hit.Alias, $hit.Kind))
            break
        }
    }
    return , $spans
}

function Protect-Text {
    param([string]$Text)
    $r = $script:Redaction
    if (-not $r.Active -or [string]::IsNullOrEmpty($Text) -or $Text.Length -lt 3) { return $Text }
    if (-not $r.Ready) { Initialize-Redaction }
    $whole = $r.Exact[$Text.Trim()]
    if ($whole) { return $Text.Replace($Text.Trim(), $whole.Alias) }
    $spans = Get-RedactionSpan -Text $Text
    if ($spans.Count -eq 0) { return $Text }
    $ordered = $spans
    if ($spans.Count -gt 1) { $ordered = @($spans | Sort-Object -Property @{ Expression = { $_[0] } }, @{ Expression = { $_[1] }; Descending = $true }) }
    $sb = New-Object System.Text.StringBuilder
    $pos = 0
    foreach ($s in $ordered) {
        $end = $s[0] + $s[1]
        if ($end -le $pos) { continue }
        if ($s[0] -gt $pos) { [void]$sb.Append($Text, $pos, $s[0] - $pos) }
        [void]$sb.Append($s[2])
        $pos = $end
    }
    if ($pos -lt $Text.Length) { [void]$sb.Append($Text, $pos, $Text.Length - $pos) }
    return $sb.ToString()
}

# Walks an object and returns a copy whose string values are redacted (used for the JSON files). Arrays come back as arrays.
function Protect-Object {
    param($Obj)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [string]) { return (Protect-Text $Obj) }
    if ($Obj -is [guid] -or $Obj -is [uri]) { return (Protect-Text ([string]$Obj)) }
    if ($Obj -is [System.Collections.IDictionary]) {
        $o = [ordered]@{}
        foreach ($k in $Obj.Keys) { $o[$k] = Protect-Object $Obj[$k] }
        return $o
    }
    if ($Obj -is [System.Collections.IEnumerable]) {
        $list = New-Object System.Collections.ArrayList
        foreach ($i in $Obj) { [void]$list.Add((Protect-Object $i)) }
        return , $list.ToArray()
    }
    if ($Obj -is [ValueType]) { return $Obj }
    if ($Obj.PSObject -and $Obj.PSObject.Properties.Count -gt 0) {
        $o = [ordered]@{}
        foreach ($p in $Obj.PSObject.Properties) { $o[$p.Name] = Protect-Object $p.Value }
        return [pscustomobject]$o
    }
    return $Obj
}

# Redacts the human-visible parts of the report (text nodes and title, alt, href, value attributes) and leaves tags, class names,
# styles and scripts alone. With -Scan it returns the decoded visible text instead, for the post-write check.
function Convert-HtmlText {
    param([string]$Html, [switch]$Scan)
    $attr = New-Object System.Text.RegularExpressions.Regex('(\s(?:title|aria-label|alt|placeholder|href|value|content)\s*=\s*)(?:''([^'']*)''|"([^"]*)")', 'IgnoreCase')
    $evaluator = [System.Text.RegularExpressions.MatchEvaluator] {
        param($m)
        $quote = if ($m.Groups[2].Success) { "'" } else { '"' }
        $val = if ($m.Groups[2].Success) { $m.Groups[2].Value } else { $m.Groups[3].Value }
        $dec = [System.Net.WebUtility]::HtmlDecode($val)
        $red = Protect-Text $dec
        if ([string]::Equals($red, $dec, [System.StringComparison]::Ordinal)) { return $m.Value }
        return $m.Groups[1].Value + $quote + [System.Net.WebUtility]::HtmlEncode($red) + $quote
    }
    $sb = New-Object System.Text.StringBuilder
    foreach ($p in [regex]::Split($Html, '(?is)(<script\b.*?</script>|<style\b.*?</style>|<!--.*?-->|<[^>]*>)')) {
        if ($p.Length -eq 0) { continue }
        if ($p[0] -eq '<') {
            $skip = ($p -match '^<(script|style|!--|meta http-equiv="Content-Security-Policy")')
            if ($Scan) {
                if (-not $skip -and $p.IndexOf('=') -ge 0) {
                    foreach ($am in $attr.Matches($p)) {
                        $val = if ($am.Groups[2].Success) { $am.Groups[2].Value } else { $am.Groups[3].Value }
                        [void]$sb.Append([System.Net.WebUtility]::HtmlDecode($val)).Append("`n")
                    }
                }
            }
            elseif (-not $skip -and $p.IndexOf('=') -ge 0) { [void]$sb.Append($attr.Replace($p, $evaluator)) }
            else { [void]$sb.Append($p) }
            continue
        }
        $dec = if ($p.IndexOf('&') -ge 0) { [System.Net.WebUtility]::HtmlDecode($p) } else { $p }
        if ($Scan) { [void]$sb.Append($dec).Append("`n"); continue }
        $red = if ($p.Trim().Length -eq 0) { $dec } else { Protect-Text $dec }
        if ([string]::Equals($red, $dec, [System.StringComparison]::Ordinal)) { [void]$sb.Append($p) } else { [void]$sb.Append([System.Net.WebUtility]::HtmlEncode($red)) }
    }
    return $sb.ToString()
}

function Protect-Html {
    param([string]$Html)
    if (-not $script:Redaction.Active) { return $Html }
    if (-not $script:Redaction.Ready) { Initialize-Redaction }
    return (Convert-HtmlText -Html $Html)
}

# Post-write check: scans every text file in the output folder for a registered original or an unregistered email, GUID or tenant
# host. It reports counts and kinds only, never the values, because the report it feeds is the file that is being shared.
function Test-RedactionOutput {
    param([string]$Dir)
    $root = (Resolve-Path -LiteralPath $Dir).Path
    $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.html', '.htm', '.csv', '.json', '.txt', '.md', '.xml', '.tsv', '.yml', '.yaml', '.log') })
    $found = New-Object System.Collections.ArrayList
    foreach ($f in $files) {
        $text = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
        $ext = $f.Extension.ToLowerInvariant()
        if ($ext -eq '.html' -or $ext -eq '.htm') { $text = Convert-HtmlText -Html $text -Scan }
        elseif ($ext -eq '.json') { try { $text = [regex]::Unescape($text) } catch { Write-Verbose "Could not unescape $($f.Name): $($_.Exception.Message)" } }
        elseif ($ext -eq '.csv' -or $ext -eq '.tsv') { $text = $text.Replace('""', '"') }
        $hits = Get-RedactionSpan -Text $text -Scan
        if ($hits.Count -gt 0) {
            $kinds = (@($hits | ForEach-Object { $_[3] } | Sort-Object -Unique)) -join ', '
            [void]$found.Add([pscustomobject]@{ File = $f.FullName.Substring($root.Length).TrimStart('\', '/'); Count = $hits.Count; Kinds = $kinds })
        }
    }
    return [pscustomobject]@{ Files = $files.Count; Survivors = $found.ToArray(); Count = [int](($found | Measure-Object -Property Count -Sum).Sum) }
}

# The map holds the real values, so it must never be written into the folder that gets shared.
function Test-RedactionSetting {
    param([string]$OutputDir)
    $mapPath = $script:Redaction.MapPath
    if ($mapPath -and -not $script:Redaction.Active) { throw '-RedactionMapPath needs -Redact. Run again with -Redact, or leave -RedactionMapPath out.' }
    if (-not $mapPath) { return }
    if (-not $OutputDir) { $OutputDir = $OutputPath }
    $sess = $ExecutionContext.SessionState.Path
    $map = $sess.GetUnresolvedProviderPathFromPSPath($mapPath).TrimEnd('\', '/')
    $out = $sess.GetUnresolvedProviderPathFromPSPath($OutputDir).TrimEnd('\', '/')
    if ($map -ieq $out -or $map.StartsWith($out + '\', [System.StringComparison]::OrdinalIgnoreCase) -or $map.StartsWith($out + '/', [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "-RedactionMapPath ($mapPath) is inside the output folder ($OutputDir), which is meant to be shared. The map holds the real names, so choose a path outside the output folder."
    }
    if (Test-Path -LiteralPath $map -PathType Container) { throw "-RedactionMapPath ($mapPath) is a folder. Give a file name, for example redaction-map.csv." }
}

function Export-RedactionMap {
    param([string]$Dir)
    $r = $script:Redaction
    if (-not $r.Active -or -not $r.MapPath) { return }
    Test-RedactionSetting -OutputDir $Dir
    $map = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($r.MapPath)
    $parent = Split-Path -Parent $map
    if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    $rows = @($r.Entries | Sort-Object -Property Kind, Alias | ForEach-Object { [pscustomobject]@{ Pseudonym = $_.Alias; Original = $_.Value; Kind = $_.Kind } })
    Export-SafeCsv -Rows $rows -Path $map -Raw
    Write-Warning "Redaction map written to $map. It contains the REAL names and IDs behind every pseudonym, so keep it private and never share it with the report."
}

function Get-RedactionBanner {
    param([ValidateSet('Cover', 'Footer')][string]$Place)
    if ($Place -eq 'Cover') {
        return "<div class='conf red'><b>Redacted for sharing.</b> Names, accounts, IDs and URLs from the tenant were replaced with consistent pseudonyms (for example Environment 001 and User 001). Counts, ratings and scores are unchanged. Redaction is best effort, so review the files before you share them.</div>"
    }
    return "<p class='small'><b>Redacted output.</b> Tenant names, accounts, IDs and URLs were replaced with pseudonyms. Do not use a redacted run as the baseline (-BaselinePath) for an unredacted run.</p>"
}

# ------------------------------------------------------------------ built-in checklist
# A compressed copy of PPCS-Checklist.csv so the script still has the framework checklist when it is copied on its own.
# A PPCS-Checklist.csv next to the script (or passed with -ChecklistPath) is used instead when present.
# The block below is generated by tools\Export-Checklist.ps1 from the framework document. Do not edit it by hand.
# BEGIN EMBEDDED CHECKLIST
$EmbeddedChecklist = @'
H4sIAAAAAAAACpW923LcRtYmer8j5h0yGPHHT8agZMnW0Yyxgk1KNndLNltUtyf2XRYqqwotFBKNBEixd8yTzcV+pP0KE9865AEF
yv4vusMqAonMlZnr+K21/v///f+dXG9OqpPPvm/qk+rkvbPjNLiT6uRy7+ovJ9XJP9zQbB/wiB12bjypTm6Gxg/N+HDy3/6vk2dP
np1UJ/jfz/7ODZ3tamfqvR1GNxjbbcyni8vrk+rkOphx7wZnrNn4ejq4bnQb4+87N5jTS//O+MH0rR23fjiY0dnDmblvxj0ed9um
czyQWbvx3rnOXH+uTHD1hGlUpvaHvm3o0/jkuHdmPYWmcyG8NenLnXFfXT2NzZ0zofdd8MNbTK0b3XDXuPs0AZrXuRkc/SzLqYwf
dvyPSpfFNPnRdPbgNjpoZbCg1tlNmqRpG9sE3z0xn9zGbFu7+9HsEsWaYJoOn7YtKBGaMfD67/fe3bkBD9jNoelOqpNfmt2eSf+9
kP7/8SBQNtzBb1x7Up1cDM5MwZnaBhfM2LjBbcxp74bgO9uafvCbqR6bO6IiqF4ZbMzQD01w3/WDX23cnezEptlu3eC60bjurhl8
hz0MIH7XuXr0Q6iUYNiEiw8fzTC1LpitH4yz9Z6+D4Jf+kNvB2f+7TvH29uMje+CGT3tna3Hybb5Z2jE3rdN/WCa7s51ox8ezGlw
znxwduh+NNeHvnX8KI1bkCOMgx3d7uHspDp5h5nQlw+2p0/iXGSfGh96V5mNHa18sTJhb4em25m2OTQ8F1lob8d9vqMYVqZJq75z
w8O4b7pdsW0/yLZ9tF/cYHy39nbYYHw6vINtOn7jypsDHgl8wN3o4l/pUVt/6fx96zY7+Wrjglm7rR+c2blxxHPrqWnxZK13wfKY
5t61tT84c3Ah2J3DNm6b3TS4Dbbo5ubicvZg7bvRdeN5OYcPH2/N4Go/bIKuKBhMy9zTpRs9T6Ey93s7MllxltvW37sNDXG/93is
tm2b05LnbNYPOCJ2asfKdD4nz0e3aaYDk/S5kPS6G+0X5gK27wd/Z1tz74cv29bfl1xocP+aXBhpC2mz9DL44jiEyvSDOzTTAfey
nsLoD8WR/+Xz5xuae6iM+zriyLWrra2JQDuMwLOZRt/5g5+C/PrW4HLefrgIyuFA989N/cXRxoWHMLpDlZYhVK5MsDgMxm9Na8No
nj3VtWAHPtHBdBu6s02X8c/bDxd8kSNLCs2uW/ntlpa/b3b71dCEL6AIlhHyzQh7u/H3OY1A1dZb2vZ0tF/IPrz7WruenjvYzu7o
Zgo/uvpwk24USBOpaZy+FWS1sg5cUWLJlRks/m5b3mP3tW+GB5wq97b46uB2TRjBw2thNqPXm6knnUYyTWdw2DG5ts1nMDYHt1r7
CZsXbzyO7AjWHkbzr4nEQvuQE6p3w8F24CNTlwk699UdeNzZwX0ZD65yNWICDsxsHB7KM6tsoDL1NBArTszQb3FUQmVw1EMlpyyy
Z3y65NX5IaePMq+pTNPV7UT8yA/93nYhMoT4tYqFkbnx92643bu2Nac/u3F1gV/px4u+r0z86X3r788qc2VHe+eG4Mzaj2a069YV
Sx/cdnBhnxP53rkvLRMFR6Krm9ZtsJl0HoozmmgBBmNCPzi7CXvnRlzdjXfBdH407msTxuLQvpI9uBx8CKuoBBAF5STRTuD0ypXe
Dv5gLn3ftH40t+O0aXxlPjb14IPfjuaHly/iX083rm4tTtudMCYMsSKuCB2JBjyjv7zHaRsewOTqL26DswmJolMo7wLJ1LfmFxuy
D1/QnPH5NdQkd2fbyeIAWpAELHzwLfScji5MOWPe05o0AB4pGDs4e54Nq2eaL8/pHSmH8TjaO9u0dt20YC9YUdvUrgtNt4Po/a0T
+s1WxFu5b3p5Zevqh7qF2LajK0QCz+muCc0aHLBrH0RnaAY5vrPr9Vq2FifP1K0Nodk2NU/ets2Ojn+8ZKb2Q++hK7Cgmr1wsH3P
hy+xrN3gpz6Y07+IvlmZX323Uu2zMn9pPbaS93f0JoAcrHGZ1q5dS7frsvyQMKq7kKshJd8iYdv3uKVNyFVqZh9hdJucckcTrvc+
uA7Stfa4N43ralcQ73vS7KFi0hU2gwfTDRAaxDNOqpPf997sfbsJ5ufWr21r6MmK2YK50YvE72NiVw+dPTR1oKNEP781l35qN+Zd
poHx834wtyQD+d84LxYLWJNKi8sRRmc3b80VVLiHkp/t7R20YPD9ve0gI+lwE7HfdeNg5bBjUeGcJIC5Vbn4k/ntTiyCU9JHi+/3
Q3PXtG7nWEgdDq7b8LZtm8EFY9f+zplnT3Hi37v7im2DivnZKr7Nn873aOP/7boARp6ECM+aeFMzNrVteWewK/jfjY62Mdcb142Y
/ce5wCXJPvuucW2zo0t0+s8pjKumW0Heiar/8f1FqUIJrTG3MNoOwiE3rOTAmfXg7JfVDocZqgLpnJHgN9cf+QwFVk1VL9o0o9k3
AYz7pDr51ccvLB6juA2sHi6L3nRKWdPAteAzWNd+4rNbEvQHIehn19luTFNkqR/1Kj0o/NcfSXWtbWfqwYFplHrjODS2pUVu3J1r
fQ+eXTxBcyOxzXR/B3vBd64io21HOl1FI+DfF9dmy9Z5ODfg22G1c55ZxMHfsfUDVW7nOify5uL6iQrvn+K8z0kw81L1N+OnsZ8g
HXs/KB8hkw8Cy+IAGGvWNri26cAo4osHO8K227ucC+mDxflmNT6YjixaVagyUfw96fHYh5wdEHFJqWt2e9q765B+xHWJWimU426z
9l//mPpszDE7T7yh2F/zk5mfh9PcUtQ5nJ2bGs4SQ4cLM6KPfxft7OK7fFY2rLy/eWo29gFrotMdSKZV6vqINgrfpUIUdg8iXB2d
jiE7hwVFX5Qnuwm+VQEC5sDnaJQ/dknf9dPI/8gUSDO4MA5NrWSDQ6WH3TmyQbdqm8Drp/ESRX/KmWvkVGzDYmV8IlVx5Kle60xv
SPw9Mb/60f1IB61UvJJB8/7ib6w0hPkjUfsLU48DLjNM5KhMgFg/9K4LuMrs8ojSF5Y1GRzdpvcN7lnTjg4mDB1HGcTALuKtY4dQ
okrhJdhuoRXSbeBHQrkPGcnPis18WW6m7Wz7MEKeYm7Jrqs9efDAoOnBVYsrkD3uOzY/QcwlsVcKNmWDkSuEQxOCbYOB7Gi2TeYz
+GlpvCfm897N5sdKei+OFGFspoGPAWYfu09Ie9XdAQ/ESeP3/KEnjwDYEkylpsbBY7OR+HW5AtxIiMmD78Z9abJlZNluyckQuX6u
Db0S2t+6drsKWBg8SzChJ1Zc6dKTaLEdXclgAj07Whw4+is793admXpa4uyY+mEu9OSOE38OzcaZ689JpIalqSivOj++JtnTzB7F
IAjn5uPtJeg11OrAOqlORHfFrNiZVuqU4hOQuw7qi7eKBFbHhr+QpWCBM8K+FsJeknPFDeaDr7+s/Vcap/Nj1IuF9R89t3F1s9HD
GWUQn3Bm7SZM61APzZoZV/R5sanDl4fpsne2HfeZKIiH+TI6mc9nll453JM0L2U6NajHqs6q9bsdlJto4oO8yb7KvJYO5izWfOXq
JrBXI3eKhNr3jsVYgLfBDWH0vtgiG8J0UJMFcyg8kmkTfiBdH0rQlbClXM7t7bBx4nQTQ2mz8NjgRNOVnYe74Y48zusHEmYsO6CW
PO5d5dMz8znyVi45n8BAAp7QDcsUh3D+qHsk2eHkYMxXcSoOZdp599hiwZZvltzoJMDPzcXljVnj+pCrM/O7iFtUSJTvldqMq1o0
U+yeGxEY0BnM1NYfyA74YaYuxTXD/lDXezb1H8nDbU4XtaaoK4kCVemnz6rogXM7fkevBlmU4NDtRJtDWlDF+o0VsjxZ3p8jn1H2
5/M5K8wX9qsvNg33wU+jOEYoWDANvQ+F/jl18EuTYUnPtXAvz/iSitofyCLgC3FnviMDx3xHO22C68mdE3WodBqVfOS62bi7ytzZ
toF7kn6hUciVNZHjMW0Bn3DhnxCKrEaTm8ltGvIIZ+d/0wyuHtuHt8kyieRv7QMpJtUjHm1x65MZWJm+6UlRz0wwceLDsIcwTI+X
U85JiynCEti4ODV9uCDqcyEq26iF1Y8gx50b7A6ay++IFfSQRt0Izuq3M8uJ4wZNvX/cbW/TNXtrfqdn5Z8rchyp7KMHOeTEv0oY
xJyWjCk/4dD2cReub8jov7dtC27nvzTOrBuyXitz+fGvlcoCjg2QZrO29ZepP/u2xkRBOl19lKVn58VGbtxoG9I44Lp+hBC6aJYZ
akBm68z3UZ9tOlJgiZkdMZ0X6WYc21Vm4/rBsbwuHIwqmCE/LLzj+q1HzDPsio4lsv0wBQijO2cWz4/r4FDeaATs2Qtz5Wp3WLvB
fP/0+5cUinLmi+vHJ3IevvHpMDZtm2a5KF/ECGABR0z1f5hEFHap8zz/h/nVIxTRbRuEt/fOtLBSKB4GKnMU05zquorpeDkTZ7kq
QHeNQyAIaavGDF7vS7O78+TvrUzr4YjVqJ4fvhzt7MsFcTL4aYyif1Hs8wNYRfCmc/fKxlpMD1yP3LPgvIv0zp1LoIw4bBY+9V+N
X2Z2/MKKiHocgp2pG+SqXlLP8QYLpQv4bHidBR8UBw7HPGeiO7HBVwt0Fr8sS4fW0a0eSpcS8Ae2a/5NF3T0+gpdbA61K8ta4lUF
2fSf9eDIGgfsgONTVe5nSlzqkal+kqn+zD8Nbtu6eqT4+jFhil3PGO36wextV0qK1wskKjWOkPkP+HRKxHj0fA9StKnUUmcuDDWl
8rHVuakhEfLriMBo+YSVE1OTi2gVx5r7h3FD8/1UtWX+ebIy8x9wuezjPP6PHUNkmRQEfiME/hDDLRSLbZ2FFSmnT3TApiM9TsJX
a9ttCGFRrGXjRkdU5VAdHJIbIiPUCrmgYeIgqAa46HQ9ouRVTMva9rYmeEq+idAtV6pbEhPFEfibBmTjMnLC7BFbcxsyVMOICPIf
WKbPySh6ntwt6tRMFnLhAidPCxllm1ncBlEyMBwEmAsdJYVawTdxaVRV4W1vSmsLBwgPJnMi3s+r3FXFivVV299EU16nTtHPcB6H
5O9klv7Gtc0a7uO5EBHflFpt87PsvmIpomfgUA/OBtIBchnznEwW0PQyRqTKKBtTlS5wffSI25jlQBumo4tQ3FjyRvNUWMdOOIfM
KDsFiqMytx/x/+/xf9F3K8cXHLVubHtGrApqhro+WQt/R35zvqRxFxQ/Vkb3yEmqPnXa3oVYIwVBLLmyZsFB3B0HTSdBGvKdUvrI
zoJp4Uty/YA3GiJORb0e83jIc7J+sEu/5qeNly5oJn9PelLn7lswOkS3XIblCEonBPjib/E5u4Xj5funz96Y03QJAsSEbY+8Yp0L
Z/HEjr7c+akjQy6/J/Hy1HvbwcxevCXmp9kLwsYTZiStnPZs9GzURvegOkv05OF+5m4O/VJxk4r7a6ZAWwmbzsJ5kDvvn5O99FwA
fqvQuxrHIA6rTJo4kEi1IS0Ps3nMV8NMurVf4aaJ3t3iVQ7+4ddlocPMmzgce6Jmet35MQ4PAXQ+PvIiXsFTcwzdjsPJCUpXs7he
01fgfW7uSkq9EEpdbO7wqRxVlJHr99z5Us3Z6yPqCb6LDZ57ck4B6XlIFw40LU4mqykVvUcjuE1SqL4x0XMC0IFRHBoGWpAmSTYC
lnh5wxFwdiX1PhAcYmbHAUGZBWU2Q7PNldDnpOwTI55j2h4PdMCxrYhEjngeAeKYyTI7nf9RHDPrtqlX924dGgqZ8neK2NL6wfz9
0wcFokk4DGPekkUaaZghx46my+rMfAZRtQZlWNx1D/iefGuuScVxB0gkuqrkkyHUX+c3bgkVeMRNX0WZV5oT07iH8i2MXfTLHI2i
076EyayCNdnUrLpeX81Haro5C5XjBwtN3J617eCapu0I+zg4RRGaDiROzPJhxgnP2ZMlglachwLtCU5Y9HxSp/qpsCfEx9rFS5HF
GppuwVbgg65oyoHNq7EStF7GqfhsCfoyYfnKXfXdQ4bDjPfnaNdeL+8aZErn2sqEL3ARSORnt4OmLS4lYczkZoqTk/cS9vX0s7MH
vm1FPKEytzCBb3DuKnNF/jTzoQEs4LdD18Tvv7e1W3v/pTJwl4WLvj8TUCkmJnbhHKPGN/Oih+7C+3LdBYqr87WH9q3rCeY0TWxO
BT0QZ7ldRDHafMo51jcheZ/8wem6VFL1MBzcMNBFJWfX8dk+qU7+3hE/TBTG1bc9A9EIFM2n69gilVeM792xqvpGDsBfI8o6+AkR
stk+p+1a4nBfZm+HGEzjHTpmXdH6lJFIPzz9C1B0YqVnNJ+L3fnNTRwMrK90IBZAkWjFYlV6aLECBiUwRpomlJZUutczDn7v1iT+
yBVaiJ1nT4WqogKQYIqoNX6aoj1yNEiDCxw8g8wWqBFBmyPn+TY+N9IThFwpXehURe8RsXByrdCmkNpcRxcrSZyJPbOMWCJqFFM8
h78pYhiu2v4dvqA+KEqowXMRhJmgjyUVc9Qw3OqVCU2L3SJ0lXjDEcuaG6tqrb472AZIZpwnATmr2Lvy5t1Xni/siC6Q0cK+I0lu
mEZ/II9rZiQIJGTrh3s7SFQii6PBF3YKpWdnvq4OYYXvr2zGYvbOIjpJyk/8foE2pSljSHVk/eko3LtimirnRDLQTG33CA4DAp6+
CQ+JEI0HI693dmbVaL1y4cvoe35rpobPwCJYPiuPm+wl8ZrdXCzZ8PmDhQchu5m3cMsPzQ7aVDB16yesxt8XMg7jK14g+irSWXlB
jg1ozJe+Q3CJDN0L9p5lUZgrbxYeiEs8/fj+giKGiJunFCw4mnnfK9UmDOztMwlBlw6fHBQO0szEDK6Z4tIllC/aKSMsEhbieKYs
F8311ozet2kyrSdK/uqTe38lq4gowRnaipwb8LuzaZRBZoHr3Nn6gbQdFXUzSfKCnB6gN8f5XbdZkWeu1JA0XkuCiZSTH81FekIw
SUkiK4TorFJ9X/VB8s4caWDEBm9vf8td5fipdoNgLNwKLq5NNB9KBS6zOQBMa8TVPtuxBDMsI1vZShrfnS/lAph/TW54OM+BQrYz
93YA9oCuWUaNQp/ItupY8YTvtGPQA8eeMCrp8wQ3IuaB23a0az/IrlGQYAWJSDCT5DNXQIpw9Mdc6qQTn8ZdZ4gfP8z/DVSzH/dn
kF25fFa4tiH8lroGs6wiZimCvm8fCCI1n0VgrezHjF70NVKkJWbGAVWHDERWnXWu2TAsf4IJ9d5tJmge4EHztKYMbvpuaSXF8bhh
z4L5yUjaKX6cG0k0LF3zpTnFNZ0fL5z1FuA7Yl4Qx0pUVSC/xVGCAaLzAdxVIiZ4ZT14mwUbynPyXM7JrWCI+qHp6qbHDEQ+asJD
gjGldJ9MTjJobPEdvn1rFlhFJg+zzevvLq+eGMrZlXwKQmgMjnWr7I5L0lQVPSkYnVnvEa8Hs1N0g2kYtwl/VkLRz+cpIZCL+apy
zNTPg+33oGKaFDlwt25Djufiip2LNhcB7OdmvF9K/2l9t1u1DWmttHCyFYhcRzv2YrZjigtnKJggxhNW/MrnTrAcEIsLF13F+kYE
nUOnWPuvvDpFmOlTbKvNf42xmwoo/JWK1bEygweyVcC595IveJnNhfw8R064I4hNegX4KEl9Jt1mw4y1SgaKzi7b+ozirKdAFbjf
OzBZ4w596x+cw57dkWakStQL8jeJziHfnyX+SOyS3HTgczmdKSTPRIWIPKzdBqwYwhraZ4JzKZNcO5wHUr8acrFKcKOHTZApD5xr
kj6VAlB8kllRyP5OpCe+o+PK1hVYLmIXpMJJUPKusWbth4Es4TRcQaFXQqGfCfSNNf3l+79kTMd2khMgWb1+oPM3i6Axaowke2aQ
0Ys6mYVYJNJoXIgZCBGUx855TUYwpw2QHHlg2C3GQZk7RBOi9m1r18isothGUmdpqcVEc1suJ+nRzER0FRR8LRT8v33TuWGFIOSw
orM4HMfTJROmgE5LZDlKiMHtptaqDZnO6+NwQjKrtm6go9rxRciyjngDePxwDsRxzP4mlP9mGty5JF6awcE+KyKbWYZ9MtUQ39KM
l8dCngnyxgekoNubQj9Ntx2SaruYXugH2WM7e4WuakNcnzFY4949zFweS7q6UCaLFhTJgG/N6T8ezzWkJG2GwY12hDKS5x4+gZ2Y
po6/8dyLZMbzwiIldVN3lBM2bHiED8rO09KAw+V860y8zq2vp1H8sJwqcqSv/CP55YsebRZBv0EzjsBbnSZBi//qHsw/SOkbLCJF
nBD3xT1wZF6AiYA64FhkgML8ptzZocFtA8KElQrAnc6WXPw0EZYMqbKDJHYlsVyL63xE2ZGCmBc31zy7pss+S0bXAYhOgpTykHp+
X5I9C/kS7Q2CK24cLoUmuvBM+c6T/1iuZ65bvDWIax7gGGBdjECQi2mIKT2RAyjNv93AIp0/oSxkjhX5yfydRv7vyTiSjDyKIKfg
Iy0hSzYcvfmnX5vt1EUCfGy6BhVDslzGnJSL87YJxcWG9X8uYDtnCtNLMmBB4BjsmjrFakemyGc3i8uS8wpVRQTWROj1jIkqWijG
wCnhyA4PAt0XOA8NQApUyaShEau3UyzJ/NviU7QHhEanWqra3Op/m0MD/5yk2MZJFQkOTbdrsRF+nA3NvjtGYxHzWN3D14KE8+Ku
vyQbEoS79O106GIizsZsG9cmwSOHVLOD4U/B88Gc3lxfV2bbgCUSFocTFM6wWQK4EYclnk806ge/bVoXSgLNnjpfgh7QNZpPIwno
nEA319cxGRtgqrblQzijwXOhwQU8pxFLmPl95Hey1AsLuBLHAJeJoLmLKYx7Shoergo8OmaAq7bLaoqIkMXxOjyG2CLHxKYB2Dx3
72aTVWUpbQ1NidAdAAsyGHOs9y4soDH8dlswqhfxOHRYe0R0dMhO6WNStXgouJRR8ezn+CzPY0aJbKhIEMqQzv8gmBDaPr5XxJYZ
l0vMCdx9drdCya0YHbk4saPEo5RglRTERLxMG/wgKZl88yn3gHY0PnysYxOV9PmGhS+iLvGVI1YG8uN/GXZbzlcO3+Yzmj+j8GKs
vPRZXt8Yu9kMyN1g/1k5VOFvixDfEkjM7g9SVL6hVT8CLAwJsJpO6WP4QM5H0gkVh/OVUOZXN8LoL3JFr2HCDFSXqZM/ayplBpUo
ArWw6Ek7Jtw2O9wgz2J5BYmHRVPiH7MPJDzExb/BseV3QZDISGpLERKQ6/ikTxTp4fmnIWyxU+N+8NNur4GtiEaYcbDXem0l9Wyl
mhZpKlQHiXH+wscvP/6VXSrzVDV1nApUCMYFDjzm9BaearzYsGirOH+sGaMNNs9ppZfwuS8O11JqcqioJTcyR8uW0tkoRkjhStCl
fjhPmuK5wNExGURg2QUSo1IbxaCnUhPxgznB8bq63DrPk9R5SUbzjMxvVMugFAlZCWmpmhNCwX/+6zEH0SQacl7zU8GgHlSnOQEH
+09okhSAIosuZmWk0cjRVm7PEewJtORJhnNz9QkeQ0TiCSoq9KBp5+SQnyT7nek2Wz8ZBqzHzquESDpBkNOPharEOi4pwpmQVBeA
35CoWubBF+upJdtURjpfyquYDaEVX3LrC1zrA394cECpiXdePMJFdJMmSJ6lpGIo6D6R4hVp9OBHiK0LD9WQO6IYVDihqJkQ/THi
VyuTCuGBb7QY1Qy5fAo2fddsKOTRbdTlTi8KomJJ9czzFtIIdD4WyiucyvRo5r83417nfSYe09Jf/pN5hyjzwnzNT4bEZOYuOyLB
ebbswkWKaoVZ6k3MFhDvjjCaefzqFan/2A1U2aN0/8whluYBy9V2d0jQhlMOhikZltO498N/hvyl00ZHktfPSIFkjZ9OLisi9wQV
gszyMF7vm0Badk0Zuhd9n48psfpoxy/69KR4Wsqx5EA622RZ4IisU6rCMfeFpnELH0Dfm11zBztOd6NYe+YLzGTuK7IP6JxLvsbK
3tvBcbLlJrlqZvmvRN8GCTf8VrLEOBcpmUxz/23hBbBq4oDY3wLjn6d8kuw3zraMTqpf/VIOa9/HULSNo8woR2v5SLEQdrIx++iy
e1UQ7bkQ7Tdyk4nKz5h+2U+JlJFvGEisx5y2RKWpizz/zdP/TgU5vk2Mi81dEwTPSJcXq5wISBJ1Xdq0eg8OR7KEPXRL9QfI3bBB
7U94tWIxGIQych/4jEG+EBpcwpNCvhGUvpk5iTZOZUXKWorPmu1gD440rdOby/dnR6NgZCZhhE/MHLTwtrO10hy4rIbYWkdKrBZ4
SMrsEm9TbAzcq1ohsoeMpblE3PVFwrWm2RRnalg342AB8Eprmns40nl6ObuEmjTFwmaeSiVxUq63kym/j8gXliDxQrAYlSGSZrYk
eX8yCxMioCQCGa0HXpzzGQg4TwowmxxHGv+xs/wVqft8go7ifsJiBJGQZDX7vHGjdoPt4Bn/JkJEQTDzMnHipGUnuvhEVMCnyIKA
MWj/xdd8DJh1X4k/Jo8FHVhRs+H58R2QmXizcO0ARiPixgrPZhGDAWZX7bUQ6ipaDlyqhK594WQUU7pKXsyCfCQEUE1hhfOs4Ssw
nsPU2lDNHZ5tK3efdFV6O6acgrU7FBNhRyqFuvfNZuM6U7cNUbnZuMyfW4i8c/qwnCq5XkBbUF3XmYZYOG/P5cMr+nCELBZRB5lF
zK8OuZsrnb83QlbhszA0zGmzJeWKiqdpQitAiAVwV8x9gAwljZ3dRJnLvSKqShwgjHHbKvP7xXu2za5+lSIGKXlU0HLMT2ZTy6MD
M4yKYg8kBoFE1vl8oCLPCsAVsy0xL5S/toxaJoeH32YuCPZHHelsZEy8EjVpVlB0Ef8LqJXvmtGrwq2MjSBP+elR5SsxczbQP/Lr
UEnZt0r2pRuosDVCOn6N04P5HiWXxWoo3ZFylu7ia7ILcB9/K0PHyidJe4IGcqwzsS8iV5qqP6UxSfpB7VfsJNYIs0T+FrWLGF4u
KqDOCqLSEj751n2z0sUstf94FUWZR6VcfOyjIEaym/ea1HkQkWJLWmRMQd+ZCxJhJ76Cv0uAv3ijoQqIjiAXCoE/1dgJ17uADVSZ
mLlEdCG8k+3I+InQXH2f8j6ia5ukO+MeQM33ZVhJ7tu5sKGs2gtOLE01W1QJHsPSoPKDby5fNMwkuom4MDnDxagGfn7XXpMW/zoL
6GXAExb+Ec5SmdF/oTKPwzwINwtwHUmDqAkS0VJcL7pwV1SDYCluF2Mlcwpy0MkEZ4d6DzG7EPM7Ct5lgb3CwdZaEOjrSAs7otFz
odGnqeMCHFntZ50KOHSWXDjoo2wM5rU5COn2kL9/F56kUgNn5S2FZSaDQEGi9ISULU6ClcLU9bfMTaKd+hUyp2wsxz0rtKknALZl
AWYR+QqMfT80s0zb2ZqRJpqsyFKgpAv9Ip0/Vk36SaNzVNZRQExystjTz/mZ8yAAldcIjw1DheOUO6D6PgrZSOWYSCL+Su7rTw8l
EzjT2GRWcDQ9Hl9CgDONU6z+paw+QsEZ1a9JYEWBzGgb8sEg0HiEqTgAtirDeTmSGoAaOVPY45zcWntLzIv5or5FjCZ6jmNhPdzk
LPMlg3MTAEFh8GQPcBuKyL1oagyo/227hTgCbuG3aWwp3SdPVr59//nmPI02w9HnBeEJMpIZcqUJGoK8C8R8RLRJ2fxE6ldCak4Q
iQhHRqJIOU71Dyv3kwyoIaRiSBSSEgE6jX4lj/ANag49Ui9srvo6oKxnmS+ihXCFWl6zGoi/TAe4N+IfCUUOTZVQesc5YRFJE19B
kYDkouQMj5kq8lqPHWWSaG60eq2bVksqx6Xy3QLmFK0ypm7FWdCt3zU1snDHgdQN27phHlsv6+CJU3IKvRRLpOG1AkO6iOqLODdb
27QUQpmV03vPv5NaCYeJYPLKKDhln+gIfivRaDI7fvmkrvwj8rwR8lwtpT/I0TjYeg+HkXi36R/qY1XHW1VAekVcMocCdnrqkLnJ
PnzC7UrqEkOaF5MyEgsDR+F5IVAhNaJ4SskDdCGnI04wwXXOze9Nt6EYl/wt1soTt+5jOR04pPQowUT5k5D4UzvDv0rh6IQEmZVg
PC5ujLUgA0SHLS4wWQXYlg+KjuIwzn7w4yi5/dgZ2S2USE/6DxXgTbgqKlJFcorAxPROpedBPOcwhFVfzAr8oZI/OQM4+w/GZF65
R6t+nCscVryMFDguBkN8SpM5YtkT7dgxlQXg0iIhTY59lSqw0yl+Q/YGTnKZvkANdoiIMC1TwgatjdZ4/PgTBrV0D4+myKY8NQHo
fCv7g0OE9L2QEoHvvn8keSPTnWo/SIm2U2VGpJMCJk+MrkKWyNkjuR3/lYQOCST+CCcRf90s573AyIm5GJrfkOvr38zgJcrE11O+
JeHLOGaUq6JvyP7Bpkqeaa56coWARiqQ8KZK4rLb/MiqwSOdHmZ5u+7g4aGA8yLi5DQn9DRLkT1L+bt5Tm+W6ss3aZoluWqqW6lc
LOyaZtMK2ifLWsTaE5KQUATtg+mc2yzkK5elvNPiyPvUu47cMTGftpvv59Em/CCb8Hv2WuYngvcnFgkgvDdFqmAW5PnFqrfaO0/J
OU10f8GnxQWISFZwTqp+SJT/Uzn4orxV5aEzwbGufVb4a/9kwtPSumJeY7oQ9wuPwfv1GTNjPAnyCfwwSnLDcXbaMT3I141wBEMs
jmj/XGiv0VVmySu2M1KBF4LYoJRjcR1Y6BBpJX4XU5k19CWQ0hwhl0Er45diDsQCsM+UOKgEX1reAswi50ElXOmRnDKGzAgNihVk
WNKVFIfJH0t1RgWMcKw1pQh1KgoXk5UykfyGjDfajGKK6skXy01qFWTVGri2qnskW86cdnPxIjlni4lsMWWlmLHI8DhmVrbrsRLs
NIkIh4eChb4S6tKRykbjFKJoEO2qqcsxUPTGDZDqqLPEwD6dR2m5UDmSZtcBW5HlCib6vhT6/lxku3OZ4SxLvch/pw5q+eNaEa/K
0vs1Jz8NQffokc4MkPqpuFbLxW/m1Q2Leu2y2wRC3GbzWWH6IiTFwqS66RyFyeqj6Cal9gVSxIuz/VIeddyNeAbfX/ztuMnDvFRP
7OgQm93loxab8Eo2gfpMFr4tzCWWU5HjzrBwVvbnHoocF052ZOGTpEHYQEdBArF9k4Vfmum5ZZHiMm9Tpi67x75LDmZ1OaYCMLOy
xDFOkirbPGZ1S5CIuKW030wEey0E4wqVpeOH+u5Y1hUZjkkeHfqOdKWArATnpP+YegAF1R3iWu4wJ0foNKov8U5P6xg2rb4NP4Wa
DzzOEtK86NLzWClHYc9HpaI4gKI15VVeZyigWy60lxUz/kPoe0omLyj9RlV82vKYcaLVtVwYgUQ9+Fn1QyHf1EX1UMrnOXFwKBZE
WCFZ/6mRXS44Ki1XnYWzY1O7x2EIknqTfqCyiGk6GCHL56C5vGQEQkEszjZCSxJyx6m6VphBT/X+xkANWM4u1sF+LKgk6iWUGGk+
mOG+0rkSEFiqIkh+KOC6hZKzRliEEmjGP1LHtMjWTPWN2SqLU16qMBMLouSBqjJyADaVqgtkTciecovcp0uVZBaLtfO+UtgyKy1D
pVgq81vnrobmDj2CeqTl4vsA+qtgUqU55JUV+K6W/f8oC3eeR8xxvItrc0sRAUJUf+WE3yM6x8XkehfPPaEuvhnbIuCakgIMLfa2
41qkeVpCoVxJIZ3Or/3mAa8UXSifcmNcEDyjH7kgc6xaVmIrVrqhS5one5vTiK6TmiJRlkgwi0F1sdZbNE7bpvsSKgwGE6Pp9kBo
4DSecdM+WyRgy6Wnrn3gLzjZeV2hvFhKqnubEgmzZ2NludQJLKU3MPA6Zon4QKgc8a5EoEbRtu+mmCan7MR0GBiL+db88olw3+Ih
lPJBsA4lPySMllIicnvk2VNuiUsbtgxmTfrjnwC/ptIrWb2mVPXwCKHKusDVh5uyAKIe+Cy58xjqvgCjlXmQMelX9A+VvfEbHKKM
LSJn+Ji8dtXZLB+HV6Iw2ow25T50XsnB3VAzoHl5VZ4r5RGmEsUzno9xaA4HvTCkZqQOjoywmbmZghc/NnWNo7Y7B2lAQrW9yZ2I
IiyEOJQYnV5nqicK35G8pN5Fc0r65VcOtAVU6i55H0EXyLbJim/IqOTHWtBuiXTz2lzICA15dTuUGuBAHAIbsQN2url8P7gwhVIL
O3LHzRUx0mKB8OCcFJj4T2RWUNRidide6M7cFIw9TZrFbmaPpOXkzc1UdG38gSrBfqvqGAyazJ4pzAqcJPh6tttHa4zFwco6Y7ll
lfUJm4feI2iPfCJ6Z7mOJlXZm8Z9eXhfxsNbnIcY5JsdE018OgKfvzWfoTXPn7ep1yjVCqed055/Ed5M90Gq0Oa97TWC/CTqlkn8
wzlDuIVMBeBzV1x3ngZaFjBAIBZ9k8M9a/G5ZdQK6tnEbgtxSViBQZpi+xDjBphVSdFXStEyxSl1hVcWcuUzqX9c407YbJa/NyB6
rhdQa9NqIScJFsy0D7w2U1PiB3SolXILTr8m5EmW/mx1rV8c2cVl0u350ScLJFjOCXBsU2wf31GeKTDExPgejdB8cXng+tlTbk/7
VOrnixeCaumS/qPFX6X2QzpstgvQqUhHZrdASyGGzPlNcWqu24enjjZI7N9YXzZFH6ia+da2LSwU3vxQW2lwR93SqdoH3Es8jQbi
cuoyszlznfAzKfOPIxYdp+TK4siUy2NNKBe2eLTjcLFcqZyGJhdyyxHJZ0/J0iNyv0eb6Vi0V3g/9W1kFgMDG1pl4kJ1PQ22fmAv
5pZaG4F+Up1Q1KJY8R5IdH1Va+Ez0pZ+4rDuuQkPXR3rKcF9QE0D9cUjn6KfRm4lJGw3XXJW08t0omfP2O7A/332MJcyzTsLXCFE
QqJWSo5lufwKRNKaQ/PaA5X5eHkjgFAtVUAOmMrUe6lQkjTsVCDqyJTA/ECP1ELqT9kPKSmtMjD0D+Xdo+APUjPBMHtX43g0d64o
7vfsGRsL3P87Kg+4TUQUjKHaDxlnRC7EjVWMHhelUm2kLMIlsb3oz6CeEiVkiA4J7dVCzicDTcWv9+2CY3m1rIUSaTKFPGgcy0uR
4wwKz1wfecY6Ouj0+wA1hH1JcpETjCfKXqY+A2wYV0NuKCd1ACi9l5vZK/qDAKjUt7lzsWinxgyleY6gTLQ8uW2z51JjLm4FCSMO
Xl6aLk0n0pcUEPXlEZPP3RF8VdPnIK0YlbKdlgEkbPXC9V1TXQl7WDe7CWagYCH7aY4afPaMdW9Q9F1ZdlcxNUVltZTVwrYIziAl
j2utXqFyHoRU3nL21vwdDQKhvKCLpghIKOCWcJw4mWsubm83zRRMs9WR+VwcLCwjzIbWIign/XammUDp3Tvzx4WD51FLFh2fZcjC
Y4N2x0mvl6vBDWHZ8/kHlevuUagZAJacqkCLUF9R+Y0Dn7DLk5c+qRIJ5p9GgAYoinal0GkFWonSXbAjpRZ3dYtgNS4SlteZK729
s0PzQg9Nxnvj2ch+YwGl3JfjaXsfErJIKiOQRNuQffZQxD9lj3FdNo6dvinVTPCA4zBRgjHvBYWkFzp3Z06mORSuDVKcPNDc6WsS
4Yxngq7uOU2ejZKoMJeAmlS1WCjAYbLCQi0Aq2xXJZrxCxm/KAXFS6U80FWSBAovvDyZYDPFX2L8mSJy0T0kpwFFC9B3W6BxFKab
AX6KdsCPw6BPqpN/ZM0G+6ng+YQ/ot0SfpLCgGCaByc1j7LlvopycbFDAKR9WVsneyBGXk5/612HQEeaL0fZqwRuq7LyhGinnXoI
cIRlOZJCCtW8/FB2NhY7GEQ0ZG1H2/oib2Xqyui/rOri5npGmNdKGDqeK+AXhf+3dBCQBwv1J/pbpWqd3nhh4AK1JZmlmaISLNdK
ONp2WjMPEHJXjtQjOTQh4d5qwiF8QezTU7dC62weQcoGn9dH4POW6ftaH8HqTY82Y6FovlGKfMJSMpxX6z2lcFBdpKmz9/aBf0N0
que6WnTnswpXPowm9M0XrUktWz2gGnaWoRLNZUqHFqFJ0MlyU2m1mHjJ+sslfM+6MrUhFvUbKuBxwToSmNmf2GHWFK7BqExr/ktu
EOFEK3Yi3hLqtzJtCDFKL0G01Dag7Bknkq+0FkqY1v8kD6zy2oZ7DOt1Tq2yMyOLMX6IMYogy0qiLReB1xoQUf2kzPgUn+s8xZay
shDyZlp9uQ1SKCIBIArqkw6O/7uhxt6m6bBILTLxT4hIVJ9NvTGYvjKoNlMSZL+oXPkIEfWfftajHa0oTiijghcVq6xKN2SkksBL
IhGBP23CtCZIaNOL+Um9+UgytVywnZPwNisqRkXKphbKkdwBO46wtdtmDfdX7BsloaQbgLMBUgR+WWvizHy9dkPKKwGc8YUjveF7
Vt9B4nexrbrW5dqhdk2M46WOZpipE/+H+ypuczXByxKEqVd7PNxTLLvBpV8Eu0LvEfCZXRZsI9KVE3N6IarH250+Ikr74ALhDzS7
4HRpQoKkL5l7BMtOaK7+5zRWulqUM5krHmflNQBbxtlyAbXjZlgVQmaGHiV4MAynH+XC5Xu2CbBN1+n+mv3DrnGESrry5cVOLk3J
PC3cgKJlkXtK6Az9Hot5kMwDTVd4MDhBqECQKfPMv9ywyqvZSZHIbBbn5udmzFIzopTt6TbPUtSSXt50c1dQRogXSggC86+abjXu
3QrCQ2KlebJAzDkwud+CDZuYgoDyablsg0N0j8EZR6ud2aUPqQ5JkR32KAnzPBdWqtkRlGwgd/bPpxpkU84LHcyo8DIeB17oUa02
hBKzqDEFELN2eesHsVzLIMovn7hwfbtQWw7twLdufIhxSvhygdEGu7u4jlmug7m6ub5IIcuF2vACPRCLX1YGvAb67x2cRW10TdFW
bMeMsx0vOBHnlRKHYCmomtiRIXClQRu4PcWwwSm3LUnM0ZuL68rcQ5TnsSdW27uN2eMtz1ljW+c25AkF9fjwEEP/eXAMo5E8oQrZ
n3VrmwOU+vjWehpHPtpX+DOnjkvT+gILdK2/sukgJ3MuJ1/riv82WZTeyfQh0bKmjhk0NAEoy1xQO3Pjsocx+jqySpW5A1jyicSV
Cmpsm69mZyX5N8sskZWez8rYfeRCF+jCQhM9LtIg0Xv4aUJRN6NY8ZvED2v2AeuccJ73djjAJ8PiuZRfeQNIP5FJJ4Fubm6PPest
VCWux4g+MmbqcPhjkJMOPu13/Hyq9XQlKlmCLNx+uJi3Xl4odPXsB9Y2f8jrvnDlOLge4JVdKPlCpWDKoi+nWb/u2Fse75zFJpha
jFZAQTxN4fQI+uVVL1L+7FEVcWoqj1U8e/r0P8AhU452nFesKrSUmZyKDmmrndTYbtYm/tkPrA6CPDfSnn6eZ6Y9V6gMhjSg5Zo7
rNTNHBDa5R6VGSjgc+XufkOtmQGS65dpbS40N5PoptltLBgAmJhV9p+V0eGEOZIU8qVZSQHSs4r0Rc0qQhIHSk3Ok+JVWYibwwVW
yBU3g7A9+4GVu3m/5BJjmaXKDo7i2Nz4c1YVO7WZhAJ19G6IZiyaJUX8NiEzUypzTE5egTW4TYbYLMqsZG7+tJUpVoTwJ6Mqs6IZ
PK0iqI42SaJTMplK4jxPly1v3zWr7iJRoNOp62nOZ1jIzw3jcmcqIdSdDP8mpeVb/7CCb2+FPz9Wa+2T630Ay344qpN58eGj2U3N
BgZWoUVNKKzKANe5eEwHquAvL+b85Q9K2uBs4iYW102THh6tbBMrtYDt6MHPjGWqVUP6DXQ1bu/ajGWBVHIqFvWdnnEjepo+yukl
2SacPapQZOmY06y4EZ4377oddctjnxeeqY4MiHCmdjaDS3uCZpkwuj6o2SLdailowNaGbJ26ZcT8IJsKwqF2jISGOiYvFw7g2Lqs
qENUbNyruHGwyiTnFdiTSeqxaySYKtgw3+F2ACmOwpEZKhCEFsHxW3SSM5FSQGuzMCVqUphUUT6cp82NnJFmGMMtelIWkPlQrPBN
ad9U7vNrXe0nn8Wbk3j6hkCX50+p8DucOvFMy+sKsZWdlv0gxwWd3E8sx8/1sax4oww+F+XtXB/jLuosqHyAjybyMErOyEUVHcb0
a/QNin9p6vWMZqh/Yr0pTyuTJ6xniWLHl5jr9aYZgJMwG4Gf7THxQuedAhIHdzhiJNwC/Rk11qW2d1xHKmshnKrsXofMhC6b5fFy
pQv6vF3FcdMvakJJdVbsmBXmZFxfMKe30hvb3AVzw6meDENfLCmdI/MgG2ybij4LLizO9mguRL8/LvMsy9xuIQnePF1xL+f2QaEj
ErUIY8M3+sg9w33RidC31+8+mgZ+kKg5cGZ3nlLPm0F0QoiV8kkT9W8xYUrDg77HZa0wrALu0njcD96c8tE7WES9KSpSmY6ztOY5
kFUOYtR8UaofEKtJFi2upW8bF5nn5ymIEeeYqkNLh8oURsjSUvRhzo3PwZNxo67SqlKS1qxF0C5oWS2shEuxoutYU9RGe8YN0Pnc
c5g8TpKzysOe2nboflDtP6yUxVkVE5hFe9LeeNmbj/UY4YrfvLT9tIa0IBmrFVy4vVKyv7Jnv4mVUHtsyQ5LsYLi7j+PNBBn65+q
IQXz/85SzYBYVjGvAUWaBZeHUhSPel6yGuvua4wx5xXNhWS0v1K4ODoOWE4rPJ/55XlW5qW0T3+LpajyKsgrWH+lzNYBSbsNgPnP
6fQi0gmnM8uhl+IKlfnX5Kl03N5OdKu5pgFYxp0buGwB9dj0B9tClt2h1j2UDAzImKiOsEESCNJv6ZXJyzoIFF0f0dIO5E4o1WYq
+EFeMGwOTD5p31RehZe6vGQCi12c2cKZmJYfs95L1IITZwjlGqIfOHVSHqcBSs5WgUaDu/Nfirintr9K+b4d1ekBajqgxDOcrRQi
g8uqET/Y4PbODnJxorzfDIADJJ+USH2cKeRvIPb64OysKyuCwiP1CM4o8yry7AiY9l7qC+TJMZxUnjp7URKz26JqBWclXVIfT2iw
VfrD/7z6xBVGRTo1XCZhRc4zbohymDrZ9dgpDDqoNtPTWcgtlKzHuQCW4unHHXZyGDoFjOIyWY6SFJN2oUtxidmHtAxsDCn5XqJo
M/cIt94mwv6cIk5/5TgsLhb+U5NRfzT/sWicAACp1WHJRcGC666RmvaBSoeUMQGKy1bzOk6suFacxpCaiuNM/RWBbWXp5Id0jOLc
+PsCatB5Ay5y5N/iJtO01A9+FytSJoY0bwjBkp8EGcWmsrxoSA8Z4J9gM/D/wge4A2no4ebgVllIda7na43C5VojRVbM6Bfzt8rF
cZ/ZZ9z0rQypEPdLjbohKjW4GkXnKexw5DUNbtVPQ723aCnV24eVDasHP612/gwufthTra3dQn/Mos436oxMB4e0seTphKFXWzIy
o3RFhW0tcfKd+UvT4krPJK0oJpxiY/7E8p6Y2e0iyAWxdZ3r2IysW0cLFHKD5cklTZ6bWComXRNYCntar2MTSOPmLmRNd+cbcipE
7sVNaWlzbnKSYsI8ofW02XH1aZiNxTPIbVJIeZjWERwkpRIt+Ji8nsXlI4HXTFKyqCIG+xJx/5SyRKYuXHSAGnerZLaWfLm2fV/q
bty3lRaWNb5Jhww/wtmKyIcI/9bvpHwzmoXmfs90v8QBidvHmPbd4O/Hfd7JhJ6gms+2fbJ0mH4yl9lhZ3mTbft8H+Osq1TsI9qq
xT17rivmb5V5hZ8cqu1grclRUul/iy+lmh3hR0qccBJTpKpItBAD8LamBh5ZH1NivU/UTJv1LaPwVFa3Z9bS+aj2jyjClDvxDVVX
iEDnk54uYS48E/FbRxWU35kTllQ76oyX0CMEUMlKxlyJxVriN1Ob3BzuE4vi4hqTkpcFYJHiQcf5yMsmCnjERor2yByNbh68bQJ0
yX4te1gL/EhLbW6QRgocg3yUSFXepJe6/E/HJZyOSkbNdmS56pPgtLJSTJj0EEbvZ4Vmte9sWKgKxc6ULGT0i7ObwftD5iN6vPLT
Y9437sBJ67117XYVvf4ifMR3uvQnuOj+2LER70sWYj/9eHuJXj4DEkMxn/jP3JMqiO+2XFbY2w2yajIOfMQaXuuSrlHtUU59xFlR
oeHVhJB6VmNIFSFRxwspyhWVZR2Z0/DxNHXmrJI29ImN3fjhMs0jjIy1TlOdL+dN1Cj2yLuNPsOw9/f4hyISGeg6jkOznsSCKjvT
4RfX1X4icbnD8Vu7vb1rPHVC+Gx35cpzuKIwJErR5c9GJWSOy2GYiTRKKRfDbQufvdRkOhQNhBOZnQZFwcq8JlU+J0BiJXBbFhux
VIXE7JzfIX9KU1qXa5poFRFJtUeJHojcJAHSvSV8PnfM06YOCrpFG2hRi4+q//Pfotb0s06r5rHiyrUrwHHpFL0IGdLmMZz11CHs
T9ccuip1gfGp5GFkb9zVkOjPp5JCnwfb93kXYkkrYrRU36Nq2s9XN58q88v1zcVFZW4urytz+9v/rMx7t/l08fGGanmDVmSbC5j1
j3lDZr95pJlK2RXizJw9S40VLtNj3HcbxcjTTn0GStNcpjzxP/GVxF7yDwqM46h/mA1QopNTq4i1cb9DIWmuFnHRETGGpY9TUpx6
NzR+w0c0s2jyCgakeUlIJwukVstuqFSZKdUP5blo7OixhoApUz5OT2DmB0sdLhWGKeI9J03Wfg6TwzlGpDwHW5TEIrWN+j0JqJMK
LIo5ALwINcuSoE8sykqzgU8y2Tm5k2wNo2bqNpVUr5GbEguT5Nnz6SOlOz95G7Uz1NVtrPSZ4aE40bng4bYDGpUuXGT6BdN7oYtG
wQxi3WV/hLiyovKVeG0p0tqEvrUPJUEyNaow6iUxDMFqKTKKIsOKbCoBTBRAubm+0Moqqd8IkgmD9PsAfqos2SyVP47w43t7lPPD
7Qdp+Z/3zbBZoR95bIeW852SA4u+wRhVKe9B8Ene/zztQ0qyS7sIRHayg0ISPWscX0LmGR9Yc8ch5esyN1+60qfuzo1YJYoil6f6
VTzVZICi600CDzMR4e6S5tLiBGLN7OfLy8pc+StKXqWwRcrq5JcA26LyzVF25QF2vEcKHu1c8mgBz0LvkxuLkc15B7PUQ+G99KmB
aRoDPvmjs4rn3DEDN6ZLs9DJzY8+6WKxE6pxEjTOorp5xTzRU118TrgJc+rTUA/OdWHvwSj5qqMaid+Fs4gnh6FFnE5HiCFsLr+i
46Km+8F2m6UIYT3YA3cBydbCDdqeUROmWKMYc2u6SczsVP+oxArNCyHZohQS86ok5GPiMl9w7uUepHg5sSj6vqhk5/OCxCjIxS2u
JIME5YvZLV9Y21TVl+ER8SRz2zNao95hOioNxzEF7xVDcqxZ46/Q6o+qy1YCTaGGCMq6BKeFYZgVSktNBltLsWdhQGMU+GAeTTLg
HgFOyjzn+/aDrqlospi1i4zpGtKvkEz+T6k7PYrUkcO8sNaObISIAsvgE+RxFzP+KOpuO5y3siSEpg3MF0GCk1ryOCqBDaU5KW5X
3jz4icGfzC2EA27o6VTrWfOas4Tm40oGVBbp5rpELvFIruP2pDbPu9k0djfYA4mv7KlHLNMwSVkFym9gA7xYKolLak4lZ4PYvriF
5bxIJRGeKztRMixnd5TAXwSLZYy32SeOIY44TPMDpoeVwJXzab+M0xZLmbHFEdKwo8geZbDE3kn5g5XiavOiR/BAH2yfpd1nte0Z
0ikKzuBGVV7zqpUfizG1U+C8KDoK5lLHHxL7y/tFrqv0lfnyX6UDijANJ159C9CSAW15VOm1JUdULfIciDd3cCOVENXTKP4A4Q9F
Cdx+DmKXr8J1CULkxGLFHZ8nkMmxjvtvf1g3y8Y5N8riVcsnEvhxVrRGErt7JM9RUrhOSk4pJfAWUuNUSuRVtLaqaNCT30Zyovze
fGmycgLF4FRTsaGsiaM0GpT/KRfFHYeeYWV/p6OTAsKMBEh9jGVlnK5F/eATaoCyHrlWd3KHmFNpJFhJF0F9PIaHM1desn0AaIqq
hqjtXCCVgCauIwQsDpLtvqhcgqOVoWzilY4QAmZwPJEjt+rFzTUKbsuj31l+7FPZfrrKSsJn7mwKWO72YrV94pw7JiJ3w0z6EtSV
tl2M451ry0QTOttD3aF6OLONS0SlJJ2UW4HUSJxldDg9qgjCnZBocykxIYzIHd8sNJEknYXKN8BHpTMSVpuKQxSqTWaFqq4TltHe
UIIW1p66gs1qEDMoWT3Z6iaHNkrKgnSnpDAmoWWp2VvZM9ycDo7PLe2IdqFNp+KnLFqgjJJIgWRenQjnUMm76bQX+JjPvucXA/AO
4jXKq9znjiJSh4CDpfh+BnkovbmOnHmEeNcWn6pSlZWMY/E+Ngwe+Wyu9XEzJ77w3aOnAeADybKkQQk18PIp9w4lCcTTFtlCQX+8
+a/JDpawTJsKL3Zqlwt82aKxIvzK5BHJd5Nds+iUEmZbeY6Kl6uLvr8If0vD64aKsJA+CYoCUvdrXs46F4NFld+8NekX5/qj1qR8
0ik+nCosZhR9vnjLtN1C3o8Hrh26Yn47uo7K+5JNL7nSx73ZEo+Pd8kV/Vi40wo3nJK+gez9piYIGecSPY8D5NBCKKAQ8+0JpYOz
f9rjXqgj6bucV333/zab//WdcjvcqbKBSNaQ5Rvhq7/I0U4N5oqkD4qXRFpoHmMRqV/ubJH61OFC8H0pujKXm/Zidg1Q1tE2FENZ
2jm5E0SmpjM/PIUEesM3Qt+NOd/AukV/DdA/GH+7RUj2a1lHd07+b9GUBORjnW44/AEXSL6IpEIuNOYtn0ztdrgjDprPUKCC/5yX
ZM9yHOcC5+X8KrCIT/WY52VeFLUQhY96dAVk8Kj4qSTCQ6quaJBS35GOeNHsIIavzZaDiHlh8qJbzIKAN6cfL29FtabKb1J5MVYr
mqfTRiSDWu0ZtEIkhiybTP27oqTAsTygFkAa6CFWKRHNMj6ane1XcxZfkj6VUJZNQHSJkhGLxDmyf+d6Gh/szWC3in2YV4xmdRv+
WUq1odKKI9XlAdQfIKPYegM9MCRAPWsVw0Hyo53A7KhGT/TpzROp03VJ6V6QXje65osx3pZvVbguHN/Z0yxQ8lWUpCcb4fWstyrX
idWljoNF17O4HVqalxiM/FF4jHIXSu9Ezm0wdk1jeDhRmiGPr4f9NBIyS3Kh7whcmQtZda6uZCor/dpc4haNYbM4tJwnnnH8XsFU
/LDzgBJq+Rl6tqTRm9LkkE2NokozXPG3Ht2vhk4r9GtkVlrGEA5jmNhJqY3Wl7TsSHvN3o0jSQocpBB2OQv9crJrQb8kTUuCqYqY
2EjEdCxCPRKIA0EhKmt/BORY7vfEVpbEj7mgoE75yLB7WpJZ8ppry05RsaySgZ8Z7moAoLPXs6es/vgR1WKePZWNkdF6KHVkwFJz
zkfULSCEVXOjTnDyVRoZIEP1lVDmccJE1sBZbyw8GakFH5c7mCkYhP8kIKP5x/fHNf7KyKqSgGZ7cBZAF3hlWQ8kzGYR81FlskG1
PbP3uLqR1P8HCzLsWmPUAAA=
'@
# END EMBEDDED CHECKLIST

function Get-BuiltInChecklist {
    try {
        $bytes = [Convert]::FromBase64String(($EmbeddedChecklist -replace '\s', ''))
        $in = New-Object System.IO.MemoryStream(, $bytes)
        $gz = New-Object System.IO.Compression.GZipStream($in, [System.IO.Compression.CompressionMode]::Decompress)
        $reader = New-Object System.IO.StreamReader($gz, [System.Text.Encoding]::UTF8)
        try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
        return @($text | ConvertFrom-Csv)
    }
    catch { Write-Verbose "The built-in checklist could not be read: $($_.Exception.Message)"; return @() }
}

# ------------------------------------------------------------------ main
function Invoke-Review {
    if ($ExceptionsPath) {
        $script:ExceptionRows = @(Read-ExceptionFile -Path $ExceptionsPath)
        $script:ExceptionsLoaded = $true
        Write-Information "Loaded $($script:ExceptionRows.Count) exception row(s) from $ExceptionsPath" -InformationAction Continue
    }
    $started = Get-Date
    Test-RedactionSetting -OutputDir $OutputPath
    if ($script:Redaction.Active) { Write-Information 'Redact mode: names, accounts, IDs and URLs will be replaced with pseudonyms in every file this run writes.' -InformationAction Continue }
    New-Item -ItemType Directory -Force -Path $OutputPath | Out-Null
    $checklistRows = @()
    if (Test-Path -LiteralPath $ChecklistPath) {
        $checklistRows = @(Import-Csv -LiteralPath $ChecklistPath)
        $script:ChecklistSource = $ChecklistPath
        Write-Host "Loaded $($checklistRows.Count) checklist items from $ChecklistPath"
    }
    else {
        $checklistRows = @(Get-BuiltInChecklist)
        if ($checklistRows.Count -gt 0) {
            $script:ChecklistSource = 'Built into the script'
            Write-Information "Checklist file not found at $ChecklistPath; using the $($checklistRows.Count) items built into this script. Keep PPCS-Checklist.csv next to the script to customize it." -InformationAction Continue
        }
        else {
            Write-Warning "Checklist file not found at $ChecklistPath and the checklist built into this script could not be read. The report will not list manual checks or coverage, and findings without their own severity default to Medium. Get PPCS-Checklist.csv from the repository (or rebuild it with tools\Export-Checklist.ps1) and keep it next to the script."
            Add-Limitation 'Checklist' "No checklist was available, so manual checks and coverage are not listed and findings without their own severity default to Medium. Severity counts, the roadmap and Fix these first can differ from a run that has the checklist."
        }
    }
    foreach ($row in $checklistRows) { $script:Checklist[$row.Id] = $row }

    Write-Host 'Signing in...' -ForegroundColor Cyan
    Initialize-Auth
    Write-Host "Signed in as $($script:Auth.User) (tenant $($script:Auth.TenantGuid))" -ForegroundColor Green

    Write-Host 'Loading Power Platform inventory and environments...' -ForegroundColor Cyan
    $inv = Get-Inventory
    $script:Inventory = $inv
    $envMap = Merge-Environments $inv
    $script:EnvMap = $envMap
    $catalog = @{}
    foreach ($c in (Get-OkRows $inv.Connectors)) {
        $cid = [string](Get-Prop $c 'connectorId' '')
        if ($cid) { $catalog[$cid] = [pscustomobject]@{ ConnectorId = $cid; Publisher = [string](Get-Prop $c 'publisher' ''); Tier = [string](Get-Prop $c 'tier' ''); Deprecated = [bool](Get-Prop $c 'isDeprecated' $false); Name = [string](Get-Prop $c 'displayName' '') } }
    }

    if ($AuthMethod -eq 'Token') { Add-Limitation 'Authentication' 'AuthMethod Token covers api.powerplatform.com only, so Microsoft Graph (including the Microsoft 365 Copilot checks), BAP and Dataverse checks could not run.' }
    if ($SkipLegacyApis) { Add-Limitation 'Scope' 'Tenant settings, tenant isolation, data policies and Managed Environment settings were skipped (-SkipLegacyApis).' }
    if ($SkipEntra) { Add-Limitation 'Scope' 'Admin roles, PIM, Conditional Access, owner lookups and the Microsoft 365 Copilot checks were skipped (-SkipEntra).' }
    elseif ($SkipM365Copilot) { Add-Limitation 'Scope' 'The Microsoft 365 Copilot checks (Copilot admin settings, Copilot Credits spending policies and Cowork access, agent catalog and Copilot licenses) were skipped (-SkipM365Copilot).' }
    if ($SkipDataverse) { Add-Limitation 'Scope' 'All Dataverse checks were skipped (-SkipDataverse): auditing, admin counts, teams and team membership, business units, column security, transcripts, solutions, service endpoints, environment variables, environment security settings, production roles, agent author roles, agent access settings, agent topics and flow definitions.' }
    elseif ($SkipDeepScan) { Add-Limitation 'Scope' 'Agent topic, knowledge and trigger scans and flow definition scans were skipped (-SkipDeepScan).' }
    if ($SkipUsage) { Add-Limitation 'Scope' 'The usage and adoption analysis was skipped (-SkipUsage).' }

    # Each step runs on its own: one failure becomes a Not verified finding and the run continues.
    function Invoke-Step {
        param([string]$Label, [string]$FailId, [scriptblock]$Action)
        Write-Host "Checking: $Label" -ForegroundColor Cyan
        $script:StepConfidence = 'Configuration'
        try { & $Action }
        catch { Add-Finding -Id $FailId -Title "Check failed: $Label" -Status Unavailable -Detail $_.Exception.Message -Source 'script' }
        $script:StepConfidence = 'Configuration'
    }

    Invoke-Step 'Environments' '3.2' { Test-Environments -EnvMap $envMap -Inv $inv }
    Invoke-Step 'Environment settings' '14.1' { Test-EnvironmentSettings -EnvMap $envMap }
    Invoke-Step 'Managed Environment settings' '7.1' { Test-ManagedEnvironmentConfiguration -EnvMap $envMap }
    Invoke-Step 'Environment group rules' '3.7' { Test-RuleSets }
    Invoke-Step 'Advisor recommendations' '2.6' { Test-AdvisorRecommendations }
    Invoke-Step 'Capacity and billing' '15.3' { Test-Capacity }
    Invoke-Step 'Tenant settings' '2.3' { Test-TenantSettings }
    Invoke-Step 'Tenant isolation' '2.5' { Test-TenantIsolation }
    Invoke-Step 'Data policies' '4.1' { Test-DataPolicies -EnvMap $envMap }
    $agentView = @(Invoke-Step 'Copilot Studio agents' '9.1' { Test-Agents -Inv $inv -EnvMap $envMap })
    $script:AgentView = $agentView
    [void](Invoke-Step 'apps, flows, Power Pages' '7.4' { Test-AppsFlowsSites -Inv $inv -EnvMap $envMap -Catalog $catalog })
    if (-not $SkipUsage) { Invoke-Step 'usage and adoption (highest used, not used)' '18.1' { Test-Usage -Inv $inv -EnvMap $envMap -AgentView $agentView } }
    Invoke-Step 'Copilot credit controls' '15.2' { Test-CreditControls -EnvMap $envMap }
    if (-not $SkipEntra) {
        Invoke-Step 'owners (Microsoft Graph)' '5.8' { Test-Owners -Inv $inv -EnvMap $envMap -AgentView $agentView }
        Invoke-Step 'Entra roles and Conditional Access (Microsoft Graph)' '2.1' { Test-Entra }
    }
    if ($script:RunM365Copilot) {
        Invoke-Step 'Microsoft Copilot licenses (Microsoft Graph)' '18.9' { Test-CopilotLicense }
        Invoke-Step 'Microsoft 365 Copilot admin settings (Microsoft Graph)' '2.3' { Test-M365CopilotSetting }
        Invoke-Step 'Copilot Credits spending policies and Cowork access (Microsoft Graph)' '15.2' { Test-CopilotSpendingPolicy }
        Invoke-Step 'Microsoft 365 agent catalog (Microsoft Graph)' '1.7' { Test-M365AgentCatalog }
    }
    # Opt-in: each module signs in on its own, so it runs early, while the person who started the review is still at the keyboard.
    if ($script:RunAdminModules) {
        Invoke-Step 'self-service purchase policy (MSCommerce module)' '15.7' { Test-SelfServicePurchase }
        Invoke-Step 'Copilot in Teams meeting and calling policies (MicrosoftTeams module)' '2.3' { Test-TeamsCopilotPolicy }
    }
    Invoke-Step 'shadow environments' '2.4' { Test-ShadowEnvironments -EnvMap $envMap }
    if (-not $SkipDataverse) {
        Invoke-Step 'Dataverse (per environment)' '6.4' { Test-Dataverse -EnvMap $envMap }
        Invoke-Step 'Dataverse environment security settings' '6.6' { Test-DataverseEnvironmentSecurity -EnvMap $envMap }
        Invoke-Step 'Dataverse access review' '3.3' { Test-DataverseAccess -EnvMap $envMap }
        Invoke-Step 'Dataverse teams and team membership' '6.2' { Test-DataverseTeam -EnvMap $envMap }
        Invoke-Step 'Dataverse business units and column security' '6.3' { Test-DataverseStructure -EnvMap $envMap }
        Invoke-Step 'agent author roles (Dataverse)' '9.8' { Test-DataverseAuthorRole -EnvMap $envMap }
        Invoke-Step 'application users (Dataverse)' '5.4' { Test-DataverseApplicationUser -EnvMap $envMap }
        Invoke-Step 'service endpoints, environment variables and publishers (Dataverse)' '8.6' { Test-DataverseIntegration -EnvMap $envMap }
        if (-not $SkipDeepScan) {
            Invoke-Step 'agent topics, knowledge and triggers (Dataverse)' '9.7' { Test-DeepAgents -EnvMap $envMap -AgentView $agentView }
            Invoke-Step 'flow definitions (Dataverse)' '8.2' { Test-DeepFlows -EnvMap $envMap }
        }
        Invoke-Step 'agent access control and sign-in (Dataverse)' '9.1' { Test-AgentAccessControl -EnvMap $envMap -AgentView $agentView }
    }

    Add-TokenScopeLimitation

    if ($script:ExceptionsLoaded) {
        Invoke-Step 'accepted risks (exceptions file)' '1.5' {
            Resolve-AcceptedRisk -Rows $script:ExceptionRows
            $script:Kpi['Accepted risks'] = @($script:Findings | Where-Object { $_.Status -eq 'Accepted' }).Count
            Add-ExceptionFinding -Rows $script:ExceptionRows
            if ($script:Redaction.Active) { Add-Limitation 'Redaction' 'Reasons in the exceptions file are free text written by people. Names the script knows were replaced, but other names were not, so read the Accepted risks section before sharing the report.' }
        }
    }

    if ($script:Kpi.Count -gt 0) {
        $kv = ($script:Kpi.Keys | ForEach-Object { "$_=$($script:Kpi[$_])" }) -join '; '
        Add-Finding -Id '14.8' -Title 'Governance KPIs (this run)' -Status Info -Value $kv -Source 'derived from the checks above' `
            -Recommendation 'Track these monthly: managed environment %, unauthenticated agents, orphaned assets, maker-credential agents, tenant-wide shared agents.'
    }

    try { Resolve-EvidenceOwnerName }
    catch { Add-Limitation 'Ownership' "Friendly names for the owners in the evidence tables could not be looked up, so those rows show the account ID: $($_.Exception.Message)" }

    $html = Write-Report -Dir $OutputPath -Started $started
    $c = @{}; foreach ($s in 'Pass', 'Fail', 'Warning', 'Info', 'Unavailable', 'Accepted') { $c[$s] = @($script:Findings | Where-Object Status -eq $s).Count }
    $ov = Get-OverallStats
    Write-Host ''
    Write-Host "Done. Fail=$($c.Fail) Warning=$($c.Warning) Pass=$($c.Pass) Info=$($c.Info) Unavailable=$($c.Unavailable)$(if ($script:ExceptionsLoaded) { " Accepted=$($c.Accepted)" })" -ForegroundColor Green
    $matText = if ($ov.Rated) { "$($ov.Band.Name) ($($ov.Score)%)$(if ($ov.Provisional) { ', provisional' })" } else { "not rated (only $($ov.Scored) check(s) returned a result)" }
    Write-Host "Maturity: $matText; Critical gaps: $($ov.CriticalFail); High gaps: $($ov.HighFail)" -ForegroundColor Green
    Write-Host "Report: $html"
    if ($script:ExtraReports.Contains('executive-overview.html') -and $script:Executive) {
        $fx = $script:Executive.Fix
        $riskText = if ($fx.Level -eq 'Unrated') { 'not rated' } else { $fx.Level }
        Write-Information "Executive overview: $($script:ExtraReports['executive-overview.html'])" -InformationAction Continue
        Write-Information "  Overall risk: $riskText. $($fx.Urgent) urgent and $($fx.High) high-risk fix(es) among $($fx.Fixes) recommended." -InformationAction Continue
    }
    if ($script:ExtraReports.Contains('drift-report.html')) {
        $dm = $script:DriftModel
        $dctl = @($dm.Latest | Where-Object { $_.Kind -eq 'Control' })
        $scoreWas = if ($null -ne $dm.Previous.Score) { "$($dm.Previous.Score)%" } else { 'not rated' }
        $scoreNow = if ($null -ne $dm.Current.Score) { "$($dm.Current.Score)%" } else { 'not rated' }
        Write-Information "Tenant configuration drift: $($script:ExtraReports['drift-report.html'])" -InformationAction Continue
        Write-Information "  Compared with $($dm.Used) earlier run(s) of this tenant. Since the previous run: maturity $scoreWas to $scoreNow; $(@($dctl | Where-Object { $_.Direction -eq 'worse' }).Count) control(s) got worse, $(@($dctl | Where-Object { $_.Direction -eq 'better' }).Count) improved." -InformationAction Continue
    }
    elseif (-not $script:RunDrift) { Write-Information 'Tenant configuration drift: skipped (-SkipDrift).' -InformationAction Continue }
    elseif ($script:DriftModel) {
        $why = if ($script:DriftModel.Root) { "no earlier run of this tenant was found in $($script:DriftModel.Root)" } else { 'the folder that holds earlier runs could not be found' }
        if (@($script:DriftModel.Skipped).Count -gt 0) { $why += " ($(@($script:DriftModel.Skipped).Count) run folder(s) there were not used, for example: $(@($script:DriftModel.Skipped)[0].Reason))" }
        Write-Information "Tenant configuration drift: not written because $why. Run the review again to build a history (see -HistoryPath)." -InformationAction Continue
    }
    if ($OpenReport) {
        Start-Process $html
        foreach ($p in @($script:ExtraReports.Values)) { Start-Process $p }
    }
}

if (-not $env:PPCS_DOTSOURCE) { Invoke-Review }
