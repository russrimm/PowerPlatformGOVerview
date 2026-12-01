# PowerPlatformGOVerview

Power Platform and Copilot Studio governance review.

`Invoke-PPCSReview.ps1` is a single PowerShell script that reviews the governance and security posture of a Power Platform tenant, including Copilot Studio agents. It only reads. It writes one self-contained HTML report plus CSV and JSON exports that show the current state, what to fix first, why, and where to read more on Microsoft Learn.

> **Not an official Microsoft product.** This is a personal creation of Russ Rimmerman (Cloud Solution Architect), built to help customers evaluate the current state of their overall Power Platform governance. It is not supported by Microsoft. See the disclaimer at the top of the script.

**Ready to run it?** Follow the [Quick start](#quick-start) below for download, setup, sign-in and report-opening instructions.

## What the report looks like

The screenshots below come from the redacted sample report. [Open the full sample report](docs/sample-report/PowerPlatformCopilotStudioAudit.html) (download it and open it in a browser; GitHub shows HTML files as source, not rendered).

**Executive summary:** maturity band and score, findings by status, open items by severity, and headline numbers.

![Executive summary with maturity score, findings by status and open items by severity](docs/sample-report/report-summary.png)

**Start here:** the 16 highest-value checks, each with its result, what was found and the checklist items behind it.

![Start here table of the highest-value checks](docs/sample-report/report-start-here.png)

**30/60/90-day roadmap:** open items grouped into Contain, Standardize, Automate and measure, and Optimize.

![30/60/90-day roadmap](docs/sample-report/report-roadmap.png)

**Scorecard:** each of the 18 governance areas scored and placed in a maturity band.

![Scorecard by assessment area](docs/sample-report/report-scorecard.png)

**Usage and adoption:** the busiest and unused apps, flows and agents, so the strongest controls go where they matter most.

![Usage and adoption: highest used and not used](docs/sample-report/report-usage.png)

**Agent risk register:** every Copilot Studio agent scored from its authentication, channels, sharing, credentials and knowledge signals.

![Agent risk register](docs/sample-report/report-agents.png)

**Environment profile:** every environment on one line with its management, assets, rating and risk flags.

![Environment profile](docs/sample-report/report-environments.png)

**All findings:** filterable by status, severity and area, with evidence behind every result.

![All findings with status, severity and area filters](docs/sample-report/report-findings.png)

**A single finding:** what we found, the recommended action, why it matters, and Microsoft Learn references.

![Expanded findings showing evidence, recommended action, why and Microsoft Learn links](docs/sample-report/report-finding-detail.png)

## Contents

- [What the report looks like](#what-the-report-looks-like)
- [What you get](#what-you-get)
- [What's new](#whats-new)
- [Quick start](#quick-start)
- [Access required](#access-required)
- [Parameters](#parameters)
- [How a review runs](#how-a-review-runs)
- [Reading the report](#reading-the-report)
- [Accepting a risk](#accepting-a-risk)
- [What it checks](#what-it-checks)
- [Risk signals behind the agent and environment ratings](#risk-signals-behind-the-agent-and-environment-ratings)
- [What it does not check](#what-it-does-not-check)
- [Output files](#output-files)
- [Data handling and safety](#data-handling-and-safety)
- [Troubleshooting](#troubleshooting)
- [Repository contents](#repository-contents)
- [Related tools](#related-tools)
- [Contributing, license and contact](#contributing-license-and-contact)

## What you get

- **Maturity band and score** (At risk, Developing, Established, Leading) with the number of Critical and High gaps.
- **Fix these first:** the highest-priority open items, each with a one-sentence **Do** and a one-sentence **Why**.
- **Start here:** the framework's 16 highest-value checks, each rolled up from the findings behind it.
- **30/60/90-day roadmap:** open items grouped into Contain, Standardize, Automate and measure, and Optimize.
- **Scorecard** for 18 governance areas, a **usage lens** (highest-used and not-used apps, flows, agents and Power Pages sites), an **agent risk register** and an **environment profile**, each with the signals listed beside the score.
- **Every finding** with status, severity, confidence, an evidence table, the recommended action, why it matters, a suggested owner role and effort level, and two or three Microsoft Learn references.
- **Hand-off files:** `owner-outreach.csv` (who to notify, with their at-risk assets and the recommended action) and `workitems-azure-devops.csv` and `workitems-jira.csv` (the open gaps as work items you can import into a tracker).
- **Manual checks:** framework items that cannot be automated, so nothing is silently skipped.
- **Since the last run:** new, resolved, improved and regressed findings when you pass a previous run as a baseline.
- **Accepted risks:** gaps the customer has accepted on purpose, with a reason, owner and expiry date, when you pass an exceptions file. They are left out of the score but stay visible until they expire.
- **Data collection health:** which API calls failed and why, so a gap in the data is never mistaken for a pass.
- **Share-safe mode (`-Redact`):** the same report and exports with names, accounts, IDs and URLs replaced by consistent pseudonyms, so you can share them without exposing the tenant. See [Sharing a report safely](#sharing-a-report-safely).

The checks map to the numbered items in the assessment framework (`PowerPlatform_CopilotStudio_Security_Review_v2.docx`). About 90 of its 167 items are automated, fully or in part (two more, 2.7 and 15.7, with `-UseAdminModules`); the rest appear as manual checks.

## What's new

Version 2.2.0, not yet released (see [CHANGELOG.md](CHANGELOG.md)):

- **Microsoft 365 Copilot and Cowork checks** (`-SkipM365Copilot` turns them off): the Copilot Cloud Policy settings (web search, image generation, the open file, Copilot Chat pinning, Admin Copilot), limited mode in Teams meetings and enhanced personalization (memory), the Copilot Credits spending policies that grant access to Copilot Cowork (who can use it, limits, alerts and the credit balance), the Microsoft 365 agent catalog and its pending requests, and the Copilot licenses (9.6, 2.3, 15.2, 1.7 and 18.9). They need Copilot-specific Microsoft Graph permissions that the default sign-in client may not have, so each data source is Not verified when it cannot be read. See [Access required](#access-required) and the entries under [Capacity and cost](#15-capacity-and-cost).
- **Opt-in admin modules** (`-UseAdminModules`): self-service purchase through the MSCommerce module (15.7, also 2.7) and the Copilot policies for Teams meetings and calls through the MicrosoftTeams module (2.3). Each module signs in on its own. The script uses a module that is already installed; it never installs one or changes a setting.
- **A new suggested owner role,** Microsoft 365 / AI admin, for the Copilot settings, spending policies, agent catalog, licenses and self-service purchase.
- **Dataverse team counts and membership** (6.2): teams per environment by type (owner, Microsoft Entra security group, Microsoft 365 group, access and default teams), member counts for every team, and the teams that hold administrator or build roles, including a default team or a team with guest members that holds one. `-MaxTeamsPerEnvironment` caps the team list. See [What it checks](#6-dataverse-and-data-protection).
- **Administrator, maker and transcript viewer counts now include teams.** The System Administrator count (6.1) and the production maker list (3.3) count people who hold the role through a team, so they can rate higher than before, and the transcript viewer list (6.5) shows how many members each team has.
- **More Dataverse governance checks:** business unit structure (6.2), column security (6.3), audit retention and access logging (6.4), transcript deletion jobs (6.5), who holds the agent author roles (9.8), application users and the roles they hold (5.4), service endpoints and webhooks (8.6), environment variables that may hold secrets (5.10), and solutions that use the default publisher (13.1).
- **Accepted risks** (`-ExceptionsPath`): record a gap the customer has accepted, with a reason, owner and expiry date. It leaves the score but stays visible until it expires. See [Accepting a risk](#accepting-a-risk).
- **Owner routing and hand-off:** a suggested fixer role and effort on every finding, `owner-outreach.csv` (who to notify, with their at-risk assets), and Azure DevOps and Jira work item files.
- **Share-safe reports** (`-Redact`): names, accounts, IDs and URLs replaced with consistent pseudonyms. See [Sharing a report safely](#sharing-a-report-safely).

Version 2.1.0:

- **Managed Environments coverage is informational and recommended**, not a Fail or Critical gap. How far to roll it out is each customer's decision.
- **A "Why" line under every "Do"** in "Fix these first" and in each finding card.
- **Dataverse environment security checks:** IP firewall, IP address-based cookie binding, content security policy, session and inactivity timeouts (all informational and recommended), and guest access to Dataverse.
- **Copilot Studio agent access checks:** agents reachable from other Microsoft Entra tenants (multitenant mode), agents that do not ask for sign-in up front, and who holds the Bot Transcript Viewer role.
- **Managed Environment settings:** sharing limits on the default environment for canvas apps and agents, solution checker enforcement, and maker welcome content.
- **Microsoft Learn links on every finding**, an About dialog, a Microsoft blue theme, and a complete reference of every check in this file.

## Quick start

### 1. Check what you need

- **PowerShell 7 or later is recommended.** On Windows, [install PowerShell](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-windows) if needed, then open **PowerShell 7** from the Start menu. Windows PowerShell 5.1 also works but can fail on large inventory responses.
- **A user account in the tenant you want to review**, normally with the Power Platform Administrator role. Activate the role first if your organization uses Privileged Identity Management (PIM). See [Access required](#access-required) for the additional Microsoft Graph and Dataverse permissions. Service principal sign-in is not supported.
- **Internet access** to Microsoft sign-in and the APIs listed under [Data handling and safety](#data-handling-and-safety), and a local folder where you can save the results.

The default sign-in needs **no additional PowerShell modules**. You do not need to run PowerShell as a local Windows administrator; tenant permissions are separate from local administrator rights.

### 2. Download and open the script folder

On this repository's GitHub page, select **Code > Download ZIP**, then right-click the downloaded ZIP in File Explorer and select **Extract All**. Open the extracted folder that contains `Invoke-PPCSReview.ps1`. Do not run it from inside the ZIP or double-click the script.

In PowerShell 7, change to that folder. Replace the example path below with your actual extracted folder path; keep the quotes if it contains spaces.

```powershell
Set-Location "C:\Users\YourName\Downloads\PowerPlatformGOVerview-main"
$PSVersionTable.PSVersion
Get-Item .\Invoke-PPCSReview.ps1
```

The version command should show a major version of **7 or higher** for the recommended setup. `Get-Item` should show the script; if it says the file is missing, check the folder path before continuing.

The script carries its own copy of the framework checklist, so it also works when copied on its own. Leave the repository's `PPCS-Checklist.csv` beside it when using the ZIP download; that file takes precedence over the built-in copy. You do not need the Word or PowerPoint files to run a review.

### 3. Allow the downloaded script to run, if needed

Read the script before running it. On Windows, if you trust this downloaded copy, remove its downloaded-file block:

```powershell
Unblock-File -LiteralPath .\Invoke-PPCSReview.ps1
```

If PowerShell says **running scripts is disabled on this system**, and your organization's policy permits it, allow local scripts for this PowerShell window only:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned
```

This setting ends when you close the window. It does not override an organization-managed execution policy. If the command is blocked by policy, ask your administrator for an approved way to run the script rather than changing machine-wide settings.

### 4. Run the review and sign in

Run this command in the same PowerShell window, replacing `contoso.onmicrosoft.com` with the tenant domain or tenant ID you want to review:

```powershell
.\Invoke-PPCSReview.ps1 -TenantId "contoso.onmicrosoft.com" -OpenReport
```

Keep the `.\` at the beginning: it tells PowerShell to run the script in the current folder. To add a customer name to the report cover, append `-CustomerName "Contoso"`.

The script displays a Microsoft sign-in URL and a device code. Open that URL in your browser, enter the code, and sign in with the user account for the target tenant. Complete any required MFA or consent prompts. Only enter the code shown by the script you just started, and verify the account and tenant before approving sign-in.

Return to PowerShell and keep the window open while it displays `Loading Power Platform inventory and environments...` and `Checking:` messages. Run time depends on tenant size, scan limits and API throttling. The script reads tenant data; it does not change tenant settings.

### 5. Open and review the results

When collection finishes, PowerShell displays **`Done.`**, finding counts and a **`Report:`** path. `-OpenReport` opens `report.html` in your default browser. If it does not open, use File Explorer to open the file at the displayed path.

By default, the report and exports are saved in a new `PPCS-Review-<timestamp>` folder **under the folder you ran the command from**. To choose another location, add `-OutputPath "C:\Reports\Contoso-Review-20261120"` to the run command; use a new folder for each run to preserve earlier results.

Start with **Summary** and **Start here**, then check **Appendix > Data collection health** for missing access or failed API calls. **Not verified** means data could not be read, not that a control passed. Review **Manual checks** for items that still need a person. See [Output files](#output-files) for the CSV and JSON exports. The output contains tenant data; store and share the entire folder accordingly.

### Other run options

These commands assume you are already in the script folder:

```powershell
# Let sign-in determine the tenant instead of specifying one
.\Invoke-PPCSReview.ps1 -OpenReport

# Skip Graph and Dataverse checks when you do not have their permissions
.\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -CustomerName "Contoso" -SkipDataverse -SkipEntra

# Skip only the Microsoft 365 Copilot checks (for example when your sign-in lacks the Copilot permissions)
.\Invoke-PPCSReview.ps1 -SkipM365Copilot

# Also read self-service purchase (MSCommerce module) and Copilot in Teams policies (MicrosoftTeams module); each module opens its own sign-in
.\Invoke-PPCSReview.ps1 -UseAdminModules

# Reuse an Az.Accounts session (Install-Module Az.Accounts)
.\Invoke-PPCSReview.ps1 -AuthMethod Az

# Power Platform API only; prompt for an existing token without saving it in shell history
$env:PPCS_ACCESS_TOKEN = [System.Net.NetworkCredential]::new('', (Read-Host 'Power Platform access token' -AsSecureString)).Password
.\Invoke-PPCSReview.ps1 -AuthMethod Token
Remove-Item Env:\PPCS_ACCESS_TOKEN

# Compare with a previous run (replace this example with your previous output folder)
.\Invoke-PPCSReview.ps1 -BaselinePath .\PPCS-Review-20261101-090000

# Record accepted risks (see "Accepting a risk"; start from docs\exceptions-template.csv)
.\Invoke-PPCSReview.ps1 -ExceptionsPath .\exceptions.csv

# Produce a copy that is safer to share, and keep a private map of the pseudonyms outside the output folder
.\Invoke-PPCSReview.ps1 -Redact -RedactionMapPath D:\private\contoso-redaction-map.csv
```

Skip switches reduce coverage; they do not grant access. Token mode covers only the Power Platform API and skips Microsoft Graph, BAP and Dataverse checks. Run `Get-Help .\Invoke-PPCSReview.ps1 -Full` for every parameter, or see the [Parameters](#parameters) table below.

## Access required

The script only reads. It runs as a signed-in user; service principals are not supported because the inventory API returns 403 to them. Anything the signed-in user cannot read is reported as **Not verified** rather than guessed.

| Data source | What the script reads | Minimum access | If access is missing |
|---|---|---|---|
| Power Platform API (`api.powerplatform.com`) | Inventory of apps, flows, agents, Power Pages sites, connectors and environments; environment management and settings; governance rule sets and cross-tenant connection reports; Advisor recommendations; licensing (capacity, billing policies, Copilot credit entitlements and consumption); flow runs; app sharing counts | Power Platform Administrator or Global Administrator | Affected checks are Not verified. Inventory-based checks need this access. |
| Business Application Platform (`api.bap.microsoft.com`) | Tenant settings, tenant isolation, data policies, Managed Environment settings, and each environment's Dataverse URL when the environment management call of the Power Platform API is refused for the sign-in. Best effort: there is no `api.powerplatform.com` equivalent yet. | Power Platform Administrator or Global Administrator | Not verified. Skip with `-SkipLegacyApis`. |
| Microsoft Graph (`graph.microsoft.com`) | Admin role assignments and PIM eligibility, Conditional Access policies, owner lookup for orphaned assets | Global Reader (or another directory reader role) plus delegated `Directory.Read.All`, `RoleManagement.Read.Directory` and `Policy.Read.All` with admin consent | Not verified. Skip with `-SkipEntra`. |
| Microsoft Graph, Microsoft 365 Copilot (`graph.microsoft.com`, mostly beta) | Copilot Cloud Policy settings (web search, image generation, the open file, Copilot Chat pinning, Admin Copilot), limited mode in Teams meetings, enhanced personalization, Copilot Credits spending policies with their services, groups and alerts, the tenant credit balance, the Microsoft 365 agent catalog and its pending requests, and the Copilot licenses (the service plans in `subscribedSkus`) | A role that can read them, such as AI Administrator or Global Reader (Microsoft Learn lists the roles for each endpoint), plus these delegated permissions with admin consent: `CopilotPolicySettings.Read`, `CopilotSettings-LimitedMode.Read`, `PeopleSettings.Read.All`, `CopilotCostManagement-Policy.Read.All`, `CopilotCostManagement-Assignment.Read.All`, `CopilotCostManagement.Read.All`, `CopilotPackages.Read.All` and `LicenseAssignment.Read.All` (or `Directory.Read.All`). The agent catalog also needs a Microsoft Agent 365 license. | Each data source is Not verified, one finding per source (five Cloud Policy settings that all fail the same way are one finding). Skip with `-SkipM365Copilot` (`-SkipEntra` skips them too). |
| Dataverse Web API (one call set per environment) | Auditing and retention, System Administrators, teams, team members and their roles, business units, column security, conversation transcripts and their deletion jobs, solutions and publishers, role members, application users, service endpoints, environment variable definitions (names and types, never values), environment security settings, agent access settings, agent topics and knowledge, flow definitions | A security role that can read those tables in each scanned environment, typically System Administrator. Tenant admins must elevate themselves in each environment first. A user with a narrower read scope sees fewer rows, so counts are what the signed-in user can read. | That environment is Not verified. Skip with `-SkipDataverse` or lower `-MaxDataverseEnvironments`. |

Optional components: `Az.Accounts` for `-AuthMethod Az`, and `Microsoft.PowerApps.Administration.PowerShell`, which is used only as a fallback for data policies when the BAP endpoints do not answer. With `-UseAdminModules`, also the `MSCommerce` module (Windows only; the Global Reader, Billing Administrator or Global Administrator role) for self-service purchase, and the `MicrosoftTeams` module (an account that can read Teams policies, for example a Teams Administrator) for the Copilot policies in Teams. The script only imports a module that is already installed, never installs one, runs only read cmdlets (`Get-MSCommerceProductPolicies`, `Get-CsTenant`, `Get-CsTeamsMeetingPolicy` and `Get-CsTeamsCallingPolicy`) after the module's own sign-in, and does not sign a module out afterward, so sign out yourself if you do not want to keep the session. The MSCommerce module has no tenant parameter, so its result is for the tenant of the account that signed in to it, and the report lists that as a limitation. The MicrosoftTeams module is checked against the tenant under review (`Get-CsTenant`).

**About the default sign-in.** Device code sign-in uses `-ClientId`, which defaults to the public Microsoft Azure PowerShell client (`1950a258-227b-4e31-a9cf-717495945fc2`, listed in [Commonly used Microsoft first-party services](https://learn.microsoft.com/en-us/power-platform/admin/apps-to-allow)). The script asks for `/.default` scopes for each resource, so what it can read depends on the consent your tenant has granted to that client. If the Entra checks return 403, supply your own public-client app registration with `-ClientId`, or use `-AuthMethod Az`. That path has not been tested with every tenant configuration.

**About the Copilot permissions.** The Microsoft 365 Copilot checks need delegated permissions that the default client may not have consent for. Microsoft Learn notes that some `CopilotCostManagement-*` permissions might not appear in the Microsoft Entra admin center permission picker yet, and describes requesting them by their full scope name (for example `https://graph.microsoft.com/CopilotCostManagement-Policy.Read.All`) in an administrator consent request for your own app registration. Supply that app with `-ClientId`, or skip these checks with `-SkipM365Copilot`. Several of these endpoints are Microsoft Graph beta, which Microsoft can change, so a result that does not have the documented shape is reported as Not verified rather than as "not configured". The script has not been run against a live tenant with these permissions, so check `api-log.csv` after your first run to see which calls worked.

## Parameters

| Parameter | Default | Purpose |
|---|---|---|
| `-TenantId` | `organizations` | Tenant domain or ID to sign in to. |
| `-AuthMethod` | `DeviceCode` | `DeviceCode` uses the OAuth device code flow. `Az` uses or starts an `Az.Accounts` session. `Token` uses `-AccessToken` for the Power Platform API only, so Graph (including the Microsoft 365 Copilot checks), BAP and Dataverse checks are skipped. |
| `-ClientId` | `1950a258-227b-4e31-a9cf-717495945fc2` | Public client for device code sign-in. |
| `-AccessToken` | none | Bearer token for `https://api.powerplatform.com` with `-AuthMethod Token`. If omitted, the `PPCS_ACCESS_TOKEN` environment variable is used. |
| `-OutputPath` | `.\PPCS-Review-<timestamp>` | Folder for the report and exports. |
| `-ChecklistPath` | `PPCS-Checklist.csv` next to the script | Framework checklist. When the file is not found, the copy built into the script is used. Items that are not automated are listed as manual checks, coverage is calculated and each finding without its own severity takes the checklist priority. The Run parameters table in the appendix and `run-summary.json` show which source was used. |
| `-PowerPlatformApiHost`, `-BapApiHost`, `-GraphHost`, `-BapResource` | `api.powerplatform.com`, `api.bap.microsoft.com`, `graph.microsoft.com`, `https://service.powerapps.com` | Endpoint overrides, for example for sovereign clouds (not tested). |
| `-SkipLegacyApis` | off | Skip everything read from `api.bap.microsoft.com`: tenant settings, tenant isolation, data policies, Managed Environment settings and the Dataverse URL fallback. |
| `-SkipEntra` | off | Skip Microsoft Graph checks: admin roles, PIM, Conditional Access, owner lookup and the Microsoft 365 Copilot checks. |
| `-SkipM365Copilot` | off | Skip only the Microsoft 365 Copilot checks: Copilot admin settings, Copilot Credits spending policies and Cowork access, the agent catalog and the Copilot licenses. Use it when your sign-in lacks the Copilot permissions. |
| `-UseAdminModules` | off | Also read self-service purchase through the `MSCommerce` module (15.7, 2.7) and the Copilot policies in Teams meetings and calls through the `MicrosoftTeams` module (2.3). The modules must already be installed. Each one signs in on its own, the script never installs a module, changes a setting or signs a module out, and the report lists the switch under Run parameters as Admin modules (opt-in). See [Access required](#access-required). |
| `-SkipDataverse` | off | Skip every per-environment Dataverse check. |
| `-SkipDeepScan` | off | Skip the agent topic, knowledge and trigger scan and the flow definition scan (the heaviest Dataverse reads). The agent access settings check still runs. |
| `-SkipUsage` | off | Skip the usage and adoption analysis. |
| `-SkipHandoff` | off | Skip `owner-outreach.csv`, `workitems-azure-devops.csv` and `workitems-jira.csv`. The suggested owner and effort columns in the report and in `findings.csv`, `findings.json` and `findings-register.csv` are still written. |
| `-MaxDataverseEnvironments` | `10` | Environments scanned in Dataverse, default then production then sandbox first. A capped scan is labeled Sample. |
| `-MaxEnvironmentSettingsCalls` | `200` | Environments whose management settings and Managed Environment settings are read. |
| `-MaxAgentComponentsPerEnvironment` | `2000` | Agent components (topics, knowledge, triggers) read per environment. |
| `-MaxFlowDefinitionsPerEnvironment` | `300` | Cloud flow definitions read per environment. |
| `-MaxTeamsPerEnvironment` | `500` | Owner and Microsoft Entra group teams listed per environment for the team counts. Teams that hold an administrator, maker or transcript role are always read in full, and access teams are only counted. A capped list is labeled Sample and its counts are lower bounds. |
| `-MaxEntitlementEnvironments` | `100` | Environments whose Copilot credit entitlements are read. |
| `-FlowRunSampleLimit` | `100` | Cloud flows sampled for run history. `0` skips run history. |
| `-MaxAppSharingEnvironments` | `25` | Environments (those with the most apps) whose app sharing counts are read. |
| `-UsageLookbackDays` | `30` | Look-back for credit consumption and flow runs. |
| `-StaleDays` | `365` | Age after which an app, flow, published agent or widely shared app counts as dormant when not modified. |
| `-DefaultEnvironmentAssetWarnThreshold` | `25` | Apps, flows, agents and sites in the default environment above which it is flagged. |
| `-DeveloperEnvironmentDeadline` | `2026-12-15` | Date by which unmanaged developer environments must be managed or removed. Confirm the latest date on [Managed environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview). |
| `-TopN` | `15` | Rows in each top-N list. |
| `-EvidenceRowLimit` | `500` | Evidence rows written per finding CSV. The report shows the first 50. |
| `-BaselinePath` | none | A previous run folder or its `findings.json`, for the "Since the last run" section. |
| `-ExceptionsPath` | none | A CSV or JSON file of accepted risks. Matching Fail and Warning findings become Accepted: left out of the score, Fix these first and the roadmap, and listed under Accepted risks. See [Accepting a risk](#accepting-a-risk). |
| `-CustomerName`, `-PreparedBy` | none, signed-in user | Shown on the report cover and in `run-summary.json`. |
| `-Redact` | off | Share-safe mode. Replaces names, accounts, IDs and URLs from the tenant with consistent pseudonyms in every file the run writes, then scans the output folder for anything that survived. Scores, counts and rankings do not change. See [Sharing a report safely](#sharing-a-report-safely). |
| `-RedactionMapPath` | none | With `-Redact`, writes a CSV that maps each pseudonym back to the real value so you can un-redact later. The file holds the real names, so the script refuses a path inside the output folder. No map is written unless you supply this. |
| `-OpenReport` | off | Open the report when the run finishes. |

## How a review runs

1. **Sign in** with the chosen method and read the tenant ID from the token.
2. **Load the inventory** (environments, environment groups, agents, apps, flows, Power Pages sites, connector catalog) from the Power Platform API. Each environment's Dataverse URL comes from its environment management call. If that call is refused for your sign-in, the URLs are read from the BAP environment list instead (not with `-SkipLegacyApis`), so the Dataverse checks still run, and the report notes it. When no environment has a Dataverse URL at all, the report says the Dataverse checks did not run.
3. **Run each check step on its own.** A failure in one step becomes a Not verified finding and the run continues. The steps run in this order: environments, environment settings, Managed Environment settings, environment group rules, Advisor recommendations, capacity and billing, tenant settings, tenant isolation, data policies, Copilot Studio agents, apps, flows and Power Pages, usage and adoption, Copilot credit controls, owners (Graph), Entra roles and Conditional Access (Graph), Microsoft Copilot licenses (Graph), Microsoft 365 Copilot admin settings (Graph), Copilot Credits spending policies and Cowork access (Graph), the Microsoft 365 agent catalog (Graph), with `-UseAdminModules` the self-service purchase policy (MSCommerce module) and the Copilot policies in Teams (MicrosoftTeams module), shadow environments, Dataverse (per environment), Dataverse environment security settings, Dataverse access review, Dataverse teams and team membership, Dataverse business units and column security, agent author roles, application users, service endpoints, environment variables and publishers, agent topics, knowledge and triggers, flow definitions, and agent access control and sign-in.
4. **Score and write the report** and the CSV and JSON exports.

The script never changes anything in the tenant. Every call is a read; a few read endpoints (the Resource Query API, listing tenant settings, and two Microsoft Graph lookups) use POST because the service requires it. The Microsoft 365 Copilot checks use GET only.

## Reading the report

A redacted sample of the generated report is included so you can see what it looks like: [docs/sample-report/PowerPlatformCopilotStudioAudit.html](docs/sample-report/PowerPlatformCopilotStudioAudit.html). Download it and open it in a browser (GitHub shows HTML files as source, not rendered).

The navigation bar jumps between Summary, Start here, Roadmap, Scorecard, Usage, Agents, Environments, All findings, Manual checks and Appendix. The findings list can be filtered by status, severity, suggested owner and area, searched, and expanded or collapsed. There is a light and a dark theme, and the page prints cleanly.

### Results

| Result | Framework term | Meaning |
|---|---|---|
| Fail | Gap (0) | The control is absent or ineffective. |
| Warning | Partial (1) | The control exists but is inconsistent, incomplete or only partly evidenced. |
| Pass | Meets (2) | The automated test passed. It is not proof that the whole checklist item is satisfied. |
| Info | Not scored | Context, inventory, or an optional recommendation. It does not change the score. |
| Not verified | Not verified | The data could not be read (permissions, a preview endpoint, or the tenant lacks the feature). Treat it as unknown, never as a pass. The CSV and JSON files call this status `Unavailable`. |
| Accepted risk | Not scored | A Fail or Warning the customer accepted in the exceptions file. Left out of the score, Fix these first and the roadmap. The CSV and JSON files call this status `Accepted` and keep the original result in `AcceptedFrom`. See [Accepting a risk](#accepting-a-risk). |
| Manual | Not automated | A framework item the script cannot test. Review it by hand. |

### Severity, confidence and scoring

- **Severity** (Critical, High, Medium, Low) is the checklist's default priority: how serious the item is if it is a gap. Adjust it for likelihood and impact in the customer's context. It is shown only on items that need action or verification.
- **Confidence** tells you how much to trust a result. **Configuration**: read directly from the service. **Sample**: covers only part of the tenant because of a scan cap or sampling. **Heuristic**: pattern-based detection such as secret scanning or write-like tool names, so verify before reporting. **Not verified**: could not be read.
- **Score** is points divided by twice the number of scored checks, where Pass is 2, Warning is 1 and Fail is 0. Info and Not verified are not scored. Bands: below 40 At risk, 40 to 69 Developing, 70 to 89 Established, 90 and above Leading.
- **Critical gaps** are Fail results with Critical severity. An area or the overall result is held at Developing while it has a Critical gap.
- **Not rated and Provisional.** Fewer than 10 scored checks means no band is shown. If 25% or more of the checks could not be verified, the rating is marked Provisional. Missing Microsoft 365 Copilot permissions add a few Not verified findings (one per data source); run with `-SkipM365Copilot` to leave those checks out instead of counting them as unverified.
- **Optional features are never gaps.** Features that each customer decides on (Managed Environments coverage and management of the default environment, environment routing, the admin digest, IP firewall, cookie binding, content security policy, session timeouts, sharing limits, solution checker enforcement, and the Microsoft 365 Copilot settings, Cowork access and self-service purchase) are reported as Pass when adopted or Info with a "Recommended" action when not. The one Microsoft 365 Copilot Warning is an enabled spending policy that can bill pay-as-you-go with no monthly limit.
- **Accepted risks are not scored.** A Fail or Warning the customer has accepted in an exceptions file leaves the score, Fix these first and the roadmap, and stays listed under Accepted risks with its reason, owner and expiry. See [Accepting a risk](#accepting-a-risk).

### Fix these first, roadmap and Start here

- **Fix these first** ranks every Fail and Warning (and Not verified items of High or Critical severity) by severity, then by Fail before Warning. Findings with the same root cause, such as orphaned assets, are shown once.
- **Roadmap** places the same items: Critical goes to Contain, High to Standardize, Medium to Standardize (Fail) or Automate and measure (Warning), and Low to Automate and measure (Fail) or Optimize (Warning).
- **Start here** rolls up the framework's 16 highest-value checks: admin roles and PIM; tenant data policy; default environment; Managed Environments and developer environments; unauthenticated agents; maker-provided credentials; sharing with Everyone; HTTP triggers and secrets; knowledge oversharing; write tools and autonomy; audit and detection; ownership and orphaned assets; transcripts; spend controls; most-used assets; unused assets. The spend controls row rolls up every 15.2 finding, so the Microsoft 365 spending policy findings count in it too (the Warning for an enabled pay-as-you-go policy with no monthly limit turns the row to Warning).

### Owner routing and hand-off

Every finding names a **suggested owner** (the role best placed to fix it) and an **effort** level. Both come from a rules table in the script, so treat them as a starting point and adjust them for your organization.

| Suggested owner | Typical items |
|---|---|
| Power Platform admin | Tenant settings, data policies, environment groups, Managed Environment settings, capacity and credit controls, reassigning orphaned assets. |
| Microsoft 365 / AI admin | Microsoft 365 Copilot settings (web search, image generation, personalization, limited mode), Copilot Credits spending policies and Cowork access, the Microsoft 365 agent catalog, Copilot licenses and self-service purchase. |
| Entra / identity admin | Admin roles and PIM, Conditional Access, directory access for the owner lookup. |
| Security and compliance | Auditing, transcript retention, customer-managed keys, external connectors, MCP and skills. |
| Environment admin | Dataverse environment security settings, production roles, guest users, security groups, backups. |
| Maker or asset owner | The app, flow or agent itself: authentication, sharing, secrets, stale or unused assets. |
| Governance lead | Inventories, ownership and lifecycle process, usage reviews, privacy decisions. |

Effort is **Quick win** (a setting), **Policy or process change**, or **Project**. The owner and effort show on each finding card, under Fix these first and in the roadmap, and the findings list has an Owner filter. They are the last columns of `findings.csv` and `findings.json` (`OwnerRole`, `Effort`) and of `findings-register.csv` (`Suggested owner`, `Effort`, next to the blank `Owner / date`).

Three files hand the work over (skip them with `-SkipHandoff`):

- **`owner-outreach.csv`** has one row per asset owner, so an admin can notify makers. Each row gives the owner, contact (sign-in name when the owner lookup resolved it), owner status (Active, Disabled, or Not checked when `-SkipEntra` or the lookup failed), highest risk, counts of agents, apps and flows, the environments, the reasons, the assets (type, name, environment and reasons, up to 25 per owner) and a recommended action. It lists agents rated Medium or higher in the agent risk register, apps and flows with a deleted or disabled owner, assets with no owner, apps and flows not modified for `-StaleDays`, and agents never published (over 90 days old) or not published for `-StaleDays` (dormant is judged from dates only). Assets whose owner is unknown or whose account was deleted go in one row labeled `No owner`, because there is nobody to notify. Owners of disabled accounts get their own row with a reassign step first.
- **`workitems-azure-devops.csv`** and **`workitems-jira.csv`** have one work item per open (Fail or Warning) finding, in priority order, with the same roll-up as Fix these first. Description carries the finding value, recommended action, why, suggested owner, effort and Microsoft Learn links. Severity is mapped to Priority (Azure DevOps 1 to 4, Jira Highest, High, Medium, Low), and the severity text is also in Tags (Azure DevOps) or Labels (Jira) and in the Description. The work item type is `Task`, which exists in every Azure DevOps process and Jira project type; change it in the file if you prefer another type. There is no `Severity` column because that field exists only on some Azure DevOps work item types and an unknown column stops the import. The Jira file repeats the `Labels` header on purpose, which is how Jira reads several labels. Azure DevOps imports up to 1,000 work items per file.

The hand-off files name people (display names and sign-in names), so store and share them like the rest of the output folder. Every cell is formula-safe, typographic punctuation in the work item text is converted to plain ASCII, and the Azure DevOps description is HTML-encoded.

### Governance KPIs

The summary tiles and finding 14.8 track: environments, managed environments %, environments in a group %, data policies, rule-set types configured, agents, unauthenticated agents, agents shared with the entire tenant, agents using maker credentials, autonomous agents, apps, flows, orphaned assets, highest Dataverse capacity use %, environments drawing on the credit tenant pool, unused apps, sites without traffic, published agents with no credit use, and flows with no runs (sample). Run monthly with `-BaselinePath` to see the trend.

### Accepting a risk

Some gaps are a deliberate decision, for example a public FAQ agent that does not ask users to sign in. Record them in an exceptions file and pass it with `-ExceptionsPath`. It answers checklist item 1.5 (exceptions recorded with an owner, rationale and expiry date). Start from [docs/exceptions-template.csv](docs/exceptions-template.csv) and copy each `Id` and `Title` from `findings.csv`. A file with the extension `.json` is read as a JSON array of objects with the same property names; anything else is read as CSV.

| Column | Required | Meaning |
|---|---|---|
| `Id` | Yes | The check ID, for example `9.1`. |
| `Title` | No | The finding title. Blank covers every finding with that ID. A full title (not case sensitive) covers one finding. `*` and `?` are wildcards. |
| `Reason` | Yes | Why the risk is accepted. |
| `Owner` | Recommended | Who is accountable for the accepted risk. |
| `ApprovedBy` | No | Who approved the exception. |
| `Approved`, `Reviewed` | No | Dates as `yyyy-MM-dd`: when the exception was approved and last reviewed. |
| `Expires` | Recommended | The last day the acceptance applies, as `yyyy-MM-dd`. |

How it works:

- **Only Fail and Warning findings can be accepted.** Pass, Info and Not verified findings never change. A result the script could not read is unknown, not accepted.
- **Accepted findings are not scored.** They leave the score, Fix these first, the roadmap and the open-items matrix, and an accepted Critical gap no longer holds a band at Developing. The summary always says how many risks are accepted and how many are Critical or High, and the Accepted risks section lists every one with its reason, owner and expiry. `accepted-risks.csv` is the register for audits, and `findings.csv` and `findings.json` keep the original result in `AcceptedFrom`.
- **An exception covers a whole finding**, not single assets in its evidence table. To keep other assets open, fix them or leave the finding unaccepted.
- **An expired row does not apply.** The finding is open again and the row is flagged. Invalid rows (a missing or malformed `Id`, no `Reason`, a date that is not `yyyy-MM-dd`) are not applied and are listed. A row that matches no open finding is listed too. When several rows match the same finding, the first one applies.
- **Finding 1.5** is a Warning when an active row has no owner or no expiry date, a row is expired or invalid, or a row was last approved or reviewed more than 90 days ago. Otherwise it is Pass, or Info when the file has no rows. Without `-ExceptionsPath` item 1.5 stays on the manual list.
- **Matching uses `Id` and `Title`**, not the `F001` key, which changes between runs. If a later version renames a finding, the row shows "No match"; leave `Title` blank or use a wildcard to keep it stable.
- **A blank `Title` also covers findings added later.** An exception for `15.2` with no title covers every Fail or Warning with that ID, including the Warning "Spending policies with no monthly limit" that this version adds. Give a title when you mean one finding.
- **With `-BaselinePath`**, a newly accepted gap is listed as "Risks accepted", not as resolved, and an acceptance that lapsed shows as "got worse".
- The script reads only this file. It cannot see exemptions granted elsewhere, such as data policy exemptions in the Power Platform admin center.
- **With `-Redact`**, owners and approvers are replaced like any other user, but `Reason` is free text: names the script knows are replaced and other names are not, so read the Accepted risks section before you share the report. The report lists this as a limitation.

An accepted risk is a decision, not a fix. Review the file at least every quarter and keep it under version control.

## What it checks

Every automated finding is listed below, grouped like the report: six sections and 18 areas. IDs are the numbered items of the assessment framework. A few IDs carry several findings. For each finding you get how it is rated, the **Do** and **Why** shown in the report, and the same Microsoft Learn references the report links to.

- **How it is rated** names the result each condition produces. "Critical", "High" and similar words are the severity used when the finding is a gap.
- **Heuristic** findings are pattern-based. **Sample** findings read only part of the tenant. Neither is proof; verify before reporting.
- Findings that say "Needs the Dataverse agent scan" or "flow definition scan" run unless you pass `-SkipDataverse` or `-SkipDeepScan`.
- Where an item needs data the signed-in user cannot read, the finding is **Not verified** instead of Pass.
- A finding labeled `<Role>`, `<scenario>`, `<policy>` or `<N>` repeats once per role, Advisor scenario, policy or configured number of days.
- Findings with no **Do** are informational. They show inventory or context, and appear in the report without a recommendation.

### Foundation

#### 1. Governance and ownership

*Why this area matters:* Technology controls fail without clear ownership. A defined operating model decides who can build what, where, with which data, and who answers when something goes wrong.

- **1.3** **Maker welcome content on managed environments**
  - **Rated:** Pass when every assessed managed environment (outside environment groups) has welcome content, otherwise Info. Judged only when the environment API returns the welcome fields; if it does not, nothing is reported and the item stays on the manual list. Never a gap.
  - **Do (optional):** add maker welcome content that explains what the environment is for, which data is allowed and who to ask for help (PPAC > Environments > Edit Managed Environments > Maker welcome content).
  - **Why:** Welcome content tells new makers where to build, what data is allowed and who to ask, before they create anything.
  - **Learn:** [Maker welcome content](https://learn.microsoft.com/en-us/power-platform/admin/welcome-content); [Implement reactive governance controls](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/reactive-governance); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **1.3** **Environment group rule: MakerOnboarding**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups)
- **1.5** **Exception register (accepted risks)**
  - **Rated:** Only when you pass `-ExceptionsPath`; otherwise the item stays on the manual list. Pass when every active exception has an owner and an expiry date, none is expired or invalid, and none was last approved or reviewed more than 90 days ago. Warning otherwise. Info when the file has no rows.
  - **Do:** Renew or remove expired exceptions, give every exception an owner and an expiry date, and review each one at least every quarter.
  - **Why:** Time-boxed, owned exceptions keep accepted risk visible and reviewed, so a temporary exemption cannot quietly become a permanent, undocumented one.
  - **Learn:** [Manage Power Platform adoption at scale](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/govern-at-scale); [Power Platform governance overview and strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/admin-best-practices)
- **1.6** **Asset inventory totals**
  - **Rated:** Informational. Counts of apps, flows, agents and Power Pages sites from the inventory.
  - **Do:** No action; informational.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Power Platform inventory API](https://learn.microsoft.com/en-us/power-platform/admin/inventory-api); [Manage your Copilot Studio projects](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/sec-gov-intro)
- **1.7** **Agent registry from inventory**
  - **Rated:** Informational. Agents by creating surface and harness, with owner, authentication, channels and publish date.
  - **Do:** Reconcile this registry with Microsoft 365 admin center Agents and any Foundry agents; every agent needs an owner and lifecycle state.
  - **Why:** You cannot govern what you cannot see, so a current inventory of apps, flows and agents is the baseline for every other control.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Power Platform inventory API](https://learn.microsoft.com/en-us/power-platform/admin/inventory-api); [Manage your Copilot Studio projects](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/sec-gov-intro)

- **1.7** **Microsoft 365 agent catalog**
  - **Rated:** Informational. Reads the agent catalog behind the Agents page of the Microsoft 365 admin center (`GET /v1.0/copilot/admin/catalog/packages`, delegated `CopilotPackages.Read.All`, up to 50 pages): agent packages by type (Microsoft, external, shared, custom), how many are blocked, and how many external, shared and custom packages are available to all users or deployed to all users. The evidence lists those packages with the widest reach first. Only packages that contain an agent are counted, not plugins, MCP servers or skills. Needs a Microsoft Agent 365 license and a role such as AI Administrator; otherwise Not verified. A catalog longer than 50 pages is labeled Sample and its counts are a floor.
  - **Do (optional):** review the external, shared and custom agents that are available or deployed to all users, and confirm that each has an owner and a reason to be tenant-wide (Microsoft 365 admin center > Agents (the Agent Registry)). Shown only when there are any.
  - **Why:** Agents built by partners and colleagues can be made available or deployed to everyone, so the catalog shows which ones reach the whole tenant and who answers for them.
  - **Learn:** [Manage agents in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/microsoft-agent-365/admin/manage-copilot-agents-integrated-apps); [Agent 365 Package Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/package/overview)
- **1.7** **Microsoft 365 agent packages with pending requests**
  - **Rated:** Informational. The packages with a pending user request (publish, activate, access or update) and the most recent package update. The dates are when each package was last modified, not when the request was submitted. Not verified when the call fails.
  - **Do (optional):** review the pending agent requests so that people are not left waiting and nothing is approved unseen (Microsoft 365 admin center > Agents (the Agent Registry)). Shown only when requests are pending.
  - **Why:** People ask administrators to approve agents, so the queue shows what they want to use and whether requests are being answered.
  - **Learn:** [Manage agents in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/microsoft-agent-365/admin/manage-copilot-agents-integrated-apps); [Agent 365 Package Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/package/overview)

#### 2. Tenant settings and admin access

*Why this area matters:* Tenant-level switches and admin roles set the ceiling for everything below them. A few over-privileged or standing admin accounts can undo every other control.

- **2.1** **`<Role>`: active members (Global Administrator, Power Platform Administrator, Dynamics 365 Administrator)**
  - **Rated:** Critical. Fail above 5 active user assignments in a role; Warning above 3 for the two Power Platform roles; otherwise Pass. Eligible (PIM) assignments are shown for comparison.
  - **Do:** Reduce standing assignments; use Environment Admin or System Administrator where possible and make the rest PIM-eligible.
  - **Why:** Standing admin accounts are the highest-value targets in the tenant, so fewer of them means less damage if one is compromised.
  - **Learn:** [Use service admin roles to manage your tenant](https://learn.microsoft.com/en-us/power-platform/admin/use-service-admin-role-manage-tenant); [Use Entra Privileged Identity Management in the admin center](https://learn.microsoft.com/en-us/power-platform/admin/manage-high-privileged-admin-roles); [Best practices for Microsoft Entra roles](https://learn.microsoft.com/en-us/entra/identity/role-based-access-control/best-practices)
- **2.2** **`<Role>`: PIM just-in-time usage**
  - **Rated:** Critical. Warning when a role has active assignments but no eligible (PIM) assignments; otherwise Pass. Skipped when eligibility cannot be read.
  - **Do:** No eligible assignments found; convert standing assignments to PIM-eligible with MFA and approval.
  - **Why:** Just-in-time activation through PIM limits how long admin rights exist and adds approval, MFA and an audit trail.
  - **Learn:** [Use service admin roles to manage your tenant](https://learn.microsoft.com/en-us/power-platform/admin/use-service-admin-role-manage-tenant); [Use Entra Privileged Identity Management in the admin center](https://learn.microsoft.com/en-us/power-platform/admin/manage-high-privileged-admin-roles); [Best practices for Microsoft Entra roles](https://learn.microsoft.com/en-us/entra/identity/role-based-access-control/best-practices)
- **2.3** **Tenant settings snapshot**
  - **Rated:** Informational. Every tenant setting the service returns, to compare with your documented baseline.
  - **Do:** No action; informational.
  - **Learn:** [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Power Platform governance overview and strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/admin-best-practices)
- **2.3** **Microsoft 365 Copilot image generation (Designer)**
  - **Rated:** Informational. Reads the Cloud Policy setting `microsoft.copilot.imagegeneration` (`GET /beta/copilot/admin/policySettings/{id}`, delegated `CopilotPolicySettings.Read`): 1 blocks access to Designer image generation, 0 or no value keeps it. Info with the configured value, or "Not configured" with a "Recommended" action. A setting that only a group-level Cloud Policy configures (HTTP 422), more group-level policies than the preview endpoint supports (HTTP 502), or an answer without a `value` is Not verified, never "not configured".
  - **Do (optional):** decide whether users may generate images with Designer in Copilot. To block it, turn on the "Control access to Designer Image Generation" Cloud Policy in the Microsoft 365 Apps admin center. Shown only when the setting is not configured.
  - **Why:** These Microsoft 365 admin settings decide which Copilot features people can use, so they are worth setting on purpose instead of leaving to defaults.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Microsoft 365 Copilot access to the open file (users without a Copilot license)**
  - **Rated:** Informational. Cloud Policy setting `microsoft.copilot.blockaccesstoopenfiles`: 1 blocks Copilot from using the file a user has open. It applies only to users without a Microsoft 365 Copilot license, and in Outlook, blocking access also removes every entry point to Copilot Chat. Same read, values and Not verified rules as image generation.
  - **Do (optional):** decide whether users without a Copilot license may ask Copilot about the file they have open, and set the "Block Copilot Access to Open Content" Cloud Policy in the Microsoft 365 Apps admin center to match. Shown only when the setting is not configured.
  - **Why:** These Microsoft 365 admin settings decide which Copilot features people can use, so they are worth setting on purpose instead of leaving to defaults.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Microsoft 365 Copilot Chat pinned in Microsoft 365 apps**
  - **Rated:** Informational. Cloud Policy setting `microsoft.copilot.copilotchatpinning` (1 means pinned). Microsoft Learn says that as of January 20, 2026 this policy no longer governs the Microsoft Copilot app. Same read and Not verified rules as image generation.
  - **Do:** No action; informational.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Admin Copilot in the Microsoft 365 admin center**
  - **Rated:** Informational. Cloud Policy setting `microsoft.copilot.allowinadmincenters` (1 lets tenant admins use Admin Copilot in the admin centers). Same read and Not verified rules as image generation.
  - **Do:** No action; informational.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Microsoft 365 Copilot limited mode in Teams meetings**
  - **Rated:** Informational. Reads limited mode (`GET /v1.0/copilot/admin/settings/limitedMode`, delegated `CopilotSettings-LimitedMode.Read`; Global Reader is enough). On for the members of one Microsoft Entra group (the group ID is in the evidence), or off, which is the default, with a "Recommended" action. Limited mode applies only to the members of that group.
  - **Do (optional):** decide whether Copilot in Teams meetings may answer prompts that infer emotions, behavior or judgments about people. A Global Administrator can turn on limited mode for a Microsoft Entra group. Shown only when limited mode is off.
  - **Why:** Limited mode stops Copilot in Teams meetings from answering prompts that infer emotions, behavior or judgments about people, so decide which people it should apply to.
  - **Learn:** [copilotAdminLimitedMode resource type](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/resources/copilotadminlimitedmode); [Manage Teams meeting transcription](https://learn.microsoft.com/en-us/microsoftteams/copilot-teams-transcription); [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center)
- **2.3** **Microsoft Copilot enhanced personalization (memory)**
  - **Rated:** Informational. Reads `GET /beta/copilot/settings/people/enhancedpersonalization` (delegated `PeopleSettings.Read.All`; both the plain answer and the `value`-wrapped answer that Microsoft Learn shows are accepted). Off for the organization, on but off for one Microsoft Entra group (the group ID is in the evidence), or on for everyone, which is the default, with a "Recommended" action. Copilot personalization and memory are in preview; when the control is off at the admin level, details inferred from chat history are deleted after 30 days.
  - **Do (optional):** decide on purpose whether Copilot may personalize responses and remember details about users. It is on by default; a tenant administrator can turn it off for the organization or for a group with the enhanced personalization control. Shown only when it is on for everyone.
  - **Why:** Memory lets Copilot remember details about people and use them in later answers, so decide on purpose whether it is on for everyone, for a group or for no one.
  - **Learn:** [Manage Copilot personalization and memory](https://learn.microsoft.com/en-us/copilot/manage/copilot-personalization-memory); [Enhanced personalization control overview](https://learn.microsoft.com/en-us/graph/control-enhanced-personalization-privacy); [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center)
- **2.3** **Microsoft 365 Copilot admin settings**
  - **Rated:** Not verified. None of the seven Microsoft 365 Copilot admin setting reads (the five Cloud Policy settings, limited mode and enhanced personalization) succeeded, so this one finding stands for all of them. When some reads work, each failed setting is Not verified under its own title, except that five Cloud Policy reads that all fail the same way are one finding (the next entry). Medium severity, so it never appears under Fix these first.
  - **Do:** For a 401 or 403, give the sign-in the delegated permissions `CopilotPolicySettings.Read`, `CopilotSettings-LimitedMode.Read` and `PeopleSettings.Read.All` with admin consent and a role such as AI Administrator or Global Reader (the default sign-in client may not carry them, so supply your own app registration with `-ClientId`), or skip these checks with `-SkipM365Copilot`. For other failures the Detail shows what the service returned, and each setting can be checked in the Microsoft 365 admin center.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Microsoft 365 Copilot Cloud Policy settings**
  - **Rated:** Not verified. All five Cloud Policy reads (web search, image generation, the open file, Copilot Chat pinning and Admin Copilot) failed with the same HTTP status while limited mode or enhanced personalization could still be read, so this one finding stands for the five instead of repeating one error five times. Also covers 9.6, because web search is one of the five. Medium severity, so it never appears under Fix these first. When only some of the five fail, or they fail in different ways, each failed setting is Not verified under its own title.
  - **Do:** For a 401 or 403, give the sign-in the delegated permission `CopilotPolicySettings.Read` with admin consent and a role such as AI Administrator or Global Reader (the default sign-in client may not carry it, so supply your own app registration with `-ClientId`), or skip these checks with `-SkipM365Copilot`. For HTTP 422 (settings that a group-level Cloud Policy configures) or HTTP 502 (more group-level policies than the preview endpoint supports), check the five settings in the Microsoft 365 Apps admin center (Cloud Policy), because the endpoint cannot read them.
  - **Learn:** [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **2.3** **Microsoft 365 Copilot in Teams meetings and calls (policies)**
  - **Rated:** Only with `-UseAdminModules`. Informational. Reads the `Copilot` value of every Teams meeting policy (`Get-CsTeamsMeetingPolicy`) and calling policy (`Get-CsTeamsCallingPolicy`) through the MicrosoftTeams module, and shows the Global policy of each kind and the other policies counted by value (`Enabled`, `EnabledWithTranscript`, `EnabledWithTranscriptDefaultOn`, `Disabled`). In a meeting policy, `Disabled` makes Copilot off by default while organizers can still turn it on for a meeting (Microsoft Learn). The module must be connected to the tenant under review: the script checks `Get-CsTenant`, reuses a matching session or signs in with `Connect-MicrosoftTeams -TenantId`, and treats another tenant, an unknown tenant of the review (checked before any sign-in prompt), a missing module or a module too old to return `Copilot` as Not verified (Medium severity, so it stays out of Fix these first). A module can return the value for one kind of policy and not the other, so each kind is counted: when some policies carry no `Copilot` value, the finding says which, is labeled Sample and adds a limitation, and a kind that returned no policies at all is reported as "none returned".
  - **Do:** No action; informational.
  - **Learn:** [Manage Teams meeting transcription](https://learn.microsoft.com/en-us/microsoftteams/copilot-teams-transcription); [Manage Microsoft Copilot in Teams calls](https://learn.microsoft.com/en-us/microsoftteams/copilot-teams-calling-transcription)
- **2.4** **Environment creation limited to admins**
  - **Rated:** High. Pass when `disableEnvironmentCreationByNonAdminUsers` is true, otherwise Fail. The documented service default is assumed when the tenant does not return the key.
  - **Do:** Set "Who can create production and sandbox environments" to Only specific admins in PPAC > Settings.
  - **Why:** Uncontrolled environment creation produces sprawl outside data policies, ownership and monitoring.
  - **Learn:** [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **2.4** **Trial environment creation limited to admins**
  - **Rated:** High. Pass when `disableTrialEnvironmentCreationByNonAdminUsers` is true, otherwise Fail.
  - **Do:** Restrict trial environment creation to admins to prevent unmanaged shadow environments.
  - **Why:** Uncontrolled environment creation produces sprawl outside data policies, ownership and monitoring.
  - **Learn:** [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **2.4** **Developer environment creation limited to admins**
  - **Rated:** Medium. Pass when `powerPlatform.governance.disableDeveloperEnvironmentCreationByNonAdminUsers` is true, otherwise Fail.
  - **Do:** Restrict developer environment creation if default environment routing is not used.
  - **Why:** Uncontrolled environment creation produces sprawl outside data policies, ownership and monitoring.
  - **Learn:** [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **2.4** **Environments created by non-admins in the last 90 days**
  - **Rated:** High. Warning when an environment (other than the default) created in the last 90 days was created by a user who does not currently hold an active Global, Power Platform or Dynamics 365 Administrator assignment (an admin who is only PIM-eligible and has not activated the role is listed too); otherwise Pass.
  - **Do:** Restrict environment creation to admins and route new environments through your request process; investigate how these were created.
  - **Why:** Uncontrolled environment creation produces sprawl outside data policies, ownership and monitoring.
  - **Learn:** [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **2.5** **Tenant isolation enabled**
  - **Rated:** Fail when tenant isolation is off; Pass when on (with the number of allow-listed tenants); Info when the policy cannot be interpreted.
  - **Do:** Turn on tenant isolation and allow-list only required tenants (PPAC > Security > Identity and access).
  - **Why:** Without tenant isolation, connectors can move data to and from other tenants outside your control.
  - **Learn:** [Restrict cross-tenant inbound and outbound access](https://learn.microsoft.com/en-us/power-platform/admin/cross-tenant-restrictions); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings)
- **2.5** **Cross-tenant connections observed**
  - **Rated:** Warning when the latest cross-tenant connection report lists connections; Pass when it lists none; Info when no report has been generated yet.
  - **Do:** Review each tenant; if not required, enable tenant isolation and block it.
  - **Why:** Without tenant isolation, connectors can move data to and from other tenants outside your control.
  - **Learn:** [Restrict cross-tenant inbound and outbound access](https://learn.microsoft.com/en-us/power-platform/admin/cross-tenant-restrictions); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings)
- **2.6** **Advisor recommendation: `<scenario>`**
  - **Rated:** One finding per Advisor scenario. Warning when the scenario lists resources; Pass when it lists none. Advisor covers managed environments only.
  - **Do:** Open the Actions page in PPAC and remediate the listed resources (managed environments only).
  - **Why:** Advisor already detected these exposures (broad sharing, idle assets, heavily used apps in the default environment), so they are cheap to confirm and fix.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)

#### 3. Environments and Managed Environments

*Why this area matters:* Environments are the security, data and lifecycle boundary for Power Platform and Copilot Studio. Weak separation means weak controls everywhere else.

- **3.1** **Default environment hardening**
  - **Rated:** Critical. Warning when the default environment holds more than 25 apps, flows, agents and sites (`-DefaultEnvironmentAssetWarnThreshold`); Info (recommended, never a gap) when it holds fewer but is not a managed environment; otherwise Pass.
  - **Do:** Move business-critical apps, flows and agents out of the default environment into governed environments. If it is not managed, also consider Managed Environments on it: add sharing limits, a restrictive data policy and maker welcome content. Each customer decides how far to roll Managed Environments out.
  - **Why:** Every licensed user can build in the default environment, so unless it is hardened it becomes where shadow apps and data pile up.
  - **Learn:** [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy); [Environment routing](https://learn.microsoft.com/en-us/power-platform/admin/default-environment-routing)
- **3.1** **Default environment renamed to state its purpose**
  - **Rated:** Medium. Warning when the name still ends with "(default)".
  - **Do:** Rename to something like "Personal Productivity" to communicate intent.
  - **Why:** Every licensed user can build in the default environment, so unless it is hardened it becomes where shadow apps and data pile up.
  - **Learn:** [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy); [Environment routing](https://learn.microsoft.com/en-us/power-platform/admin/default-environment-routing)
- **3.2** **Environment inventory**
  - **Rated:** Informational. Environments by type, with security group, state, geography, retention and asset counts.
  - **Do:** No action; informational.
  - **Learn:** [Power Platform environments overview](https://learn.microsoft.com/en-us/power-platform/admin/environments-overview); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **3.3** **Makers and customizers holding build roles in production**
  - **Rated:** High. Warning when any user holds Environment Maker or System Customizer in a production environment, directly or through a team; otherwise Pass. The list includes enabled, interactive members of the teams that hold these roles (the evidence shows whether each came through the user or a team). Pass needs the team data too: when teams or their members cannot be read in full in a production environment the result is Not verified instead.
  - **Do:** Remove build roles from production, including from teams; makers should work in development environments and deploy through pipelines.
  - **Why:** Build roles in production let people change live apps outside change control; makers should build in development and deploy through pipelines.
  - **Learn:** [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security); [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm); [Pipelines in Power Platform](https://learn.microsoft.com/en-us/power-platform/alm/pipelines)
- **3.4** **Managed Environments coverage**
  - **Rated:** Informational and never scored (Low). How far to roll Managed Environments out is each customer's decision, so the finding reports coverage and the unmanaged production, default and other environments.
  - **Do (optional):** consider Managed Environments for production, default and other environments that hold business-critical assets. How far to roll it out is each customer's decision (PPAC > Security > Overview > Turn on environment management).
  - **Why:** Managed Environments adds sharing limits, usage insights and solution checks. It is a recommendation, and each customer decides how far to roll it out.
  - **Learn:** [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview); [Enable Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-enable); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **3.5** **Unmanaged developer environments (deprecation)**
  - **Rated:** Critical. Fail when any unmanaged developer environment exists (Microsoft documents a deadline, default 15 Dec 2026, set with `-DeveloperEnvironmentDeadline`); otherwise Pass.
  - **Do:** Enable Managed Environments on developer environments you want to keep, or delete them. Confirm the latest date on Microsoft Learn (Managed environments overview).
  - **Why:** Microsoft documents a deprecation for unmanaged developer environments, so ones you want to keep need a plan before the deadline.
  - **Learn:** [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview); [Enable Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-enable); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **3.6** **Default environment routing enabled**
  - **Rated:** High. Pass when `powerPlatform.governance.enableDefaultEnvironmentRouting` is true, otherwise Info (recommended, never a gap): environment routing is a premium governance feature that needs Managed Environments.
  - **Do (optional):** enable environment routing so new makers build in a personal developer environment rather than the shared default environment.
  - **Why:** Environment routing sends new makers to their own governed developer environments instead of the shared default environment.
  - **Learn:** [Environment routing](https://learn.microsoft.com/en-us/power-platform/admin/default-environment-routing); [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment)
- **3.7** **Environment groups**
  - **Rated:** Warning when the tenant has no environment groups; otherwise Info with group and membership counts.
  - **Do:** Create environment groups per governance zone so sharing, solution-checker and maker-credential rules apply at scale.
  - **Why:** Grouping environments lets you apply rules in bulk and keep production separate from experimentation.
  - **Learn:** [Environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **3.7** **Environment group rule sets configured**
  - **Rated:** Informational. The rule sets returned by the governance API with their scope and rules.
  - **Do:** No action; informational.
  - **Learn:** [Environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **3.8** **Dataverse environments restricted to a security group**
  - **Rated:** Fail when a production or sandbox Dataverse environment has no security group; Warning when only a trial environment lacks one; otherwise Pass. Developer environments are not counted: they are for one person, and Microsoft's security group guidance covers other environment types.
  - **Do:** Associate an Entra security group with each Dataverse environment so only licensed, intended users can enter.
  - **Why:** A security group limits who can enter a Dataverse environment, so access is intentional rather than tenant-wide.
  - **Learn:** [Power Platform environments overview](https://learn.microsoft.com/en-us/power-platform/admin/environments-overview); [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **3.9** **Environment lifecycle (empty, trial, unhealthy)**
  - **Rated:** Warning when a production, sandbox or trial environment older than 90 days holds no apps, flows, agents or sites, or when any environment is not in the Ready state; otherwise Pass.
  - **Do:** Retire environments with no apps, flows or agents and investigate environments that are not Ready.
  - **Why:** Empty, trial or unhealthy environments use capacity and widen the attack surface without delivering value.
  - **Learn:** [Power Platform environments overview](https://learn.microsoft.com/en-us/power-platform/admin/environments-overview); [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **3.9** **Teams environments and environments in admin mode**
  - **Rated:** Warning when any environment is in admin mode; otherwise Info with the Dataverse for Teams environment count.
  - **Do:** Review Dataverse for Teams environments for upgrade or retirement, and confirm why any environment is left in admin mode.
  - **Why:** Empty, trial or unhealthy environments use capacity and widen the attack surface without delivering value.
  - **Learn:** [Power Platform environments overview](https://learn.microsoft.com/en-us/power-platform/admin/environments-overview); [Control who can create and manage environments](https://learn.microsoft.com/en-us/power-platform/admin/control-environment-creation); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)

### Data and identity

#### 4. Data policies and connectors

*Why this area matters:* Data policies are the main preventive control against data exfiltration through connectors, HTTP calls, channels and knowledge sources.

- **4.1** **Data policy inventory**
  - **Rated:** Informational. Each data policy with scope, default group, connector counts per group and number of environments.
  - **Do:** No action; informational.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.1** **Tenant-level data policy exists**
  - **Rated:** Critical. Fail when no data policy applies to all environments (scope all, or all except some); otherwise Pass.
  - **Do:** Create a tenant-scoped baseline data policy; set the default connector group to Blocked where practical. Create a tenant-scoped baseline policy so new environments are covered automatically.
  - **Why:** Data policies stop business data from flowing to consumer or untrusted services, and a tenant baseline covers new environments automatically.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.2** **Consumer / external-service connectors in the Business group**
  - **Rated:** Critical, heuristic. Warning when connectors such as Dropbox, Google, Gmail, Twitter, Facebook, Instagram, LinkedIn, Box, FTP, SMTP, Outlook.com or WhatsApp are classified Business in any policy; otherwise Pass.
  - **Do:** Move consumer and external-service connectors out of the Business group, or block them.
  - **Why:** Consumer and external-service connectors in the Business group let business data flow to personal or untrusted services.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.3** **Default group for new connectors: `<policy>`**
  - **Rated:** One finding per tenant-scoped policy. Pass when the default group is Blocked, Warning when Non-business, Fail when Business.
  - **Do:** Set the default group to Blocked (at least for the default-environment policy) so new connectors stay unusable until reviewed.
  - **Why:** The default group decides how every new connector is treated, and Blocked or Non-business is the safer default.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.4** **Data policy applies to the default environment**
  - **Rated:** Critical. Fail when no data policy covers the default environment; otherwise Pass.
  - **Do:** Apply a restrictive data policy to the default environment.
  - **Why:** Data policies stop business data from flowing to consumer or untrusted services, and a tenant baseline covers new environments automatically.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.5** **Restrictive policy (blocked default or many blocked connectors) on default environment**
  - **Rated:** Warning when no policy that applies to the default environment blocks new connectors by default or blocks 50 or more connectors; otherwise Pass.
  - **Do:** Use advanced connector policies (managed) or block new connectors by default for the default environment.
  - **Why:** Data policies stop business data from flowing to consumer or untrusted services, and a tenant baseline covers new environments automatically.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.6** **HTTP connector blocked or endpoint-filtered**
  - **Rated:** Pass when the HTTP connector is Blocked in a tenant-scoped policy (explicitly, or because the policy's default group is Blocked and the connector is not listed), or when a tenant-scoped policy has HTTP endpoint filtering rules that end with Deny `*`; otherwise Warning. HTTP endpoint filtering rules are read only when the policy data includes them, so the Warning says to confirm in the policy rather than claiming no rules exist. Custom connector URL pattern rules are reported separately because they apply to custom connectors, not to the HTTP connector.
  - **Do:** Block the HTTP connector or configure connector endpoint filtering that ends with Deny * so agents and flows can only reach approved endpoints. If you already filter endpoints, confirm the rules in the data policy.
  - **Why:** The HTTP connector can send data to any endpoint, so block it or limit it to approved endpoints.
  - **Learn:** [Connector endpoint filtering](https://learn.microsoft.com/en-us/power-platform/admin/connector-endpoint-filtering); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **4.6** **Apps/flows using non-Microsoft or custom connectors**
  - **Rated:** Info when apps or flows use connectors published by someone other than Microsoft (includes custom connectors); otherwise Pass.
  - **Do:** Review custom connectors for authentication, ownership and endpoint restrictions.
  - **Why:** Custom and third-party connectors reach outside Microsoft services and need review for authentication and ownership.
  - **Learn:** [Data policies for custom connectors](https://learn.microsoft.com/en-us/power-platform/admin/dlp-custom-connector-parity); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention)
- **4.7** **Unauthenticated agent chat connector blocked by a tenant-scoped policy**
  - **Rated:** Critical. Pass when "Chat without Microsoft Entra ID authentication in Copilot Studio" is Blocked in a tenant-scoped policy (explicitly, or because the policy's default group is Blocked and the connector is not listed); otherwise Fail.
  - **Do:** Block "Chat without Microsoft Entra ID authentication in Copilot Studio" in a data policy so agents must authenticate users.
  - **Why:** The unauthenticated chat connector lets agents answer anyone who finds them, and blocking it enforces sign-in tenant-wide.
  - **Learn:** [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention)
- **4.8** **Copilot Studio channel, skill, trigger and telemetry connector classification**
  - **Rated:** Informational. How 11 Copilot Studio connectors (unauthenticated chat, HTTP, skills, event triggers, Application Insights, Direct Line, Facebook, WhatsApp, Omnichannel, SharePoint and Teams plus Microsoft 365 channels) are classified in each tenant-scoped policy.
  - **Do:** Block channels and capabilities you do not use. Direct Line channels are allowed by default.
  - **Why:** Classifying the connectors that agents use controls where agent data and triggers can flow.
  - **Learn:** [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention)
- **4.12** **Desktop flow data policy management enabled**
  - **Rated:** Medium. Pass when `powerPlatform.governance.policy.enableDesktopFlowDataPolicyManagement` is true, otherwise Fail.
  - **Do:** Enable desktop flow data policy management so RPA actions fall under data policies.
  - **Why:** Desktop flows can touch local apps and data, so data policies should cover them too.
  - **Learn:** [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)

#### 5. Identity and authentication

*Why this area matters:* Most incidents trace back to who an asset runs as and who can reach it: shared connections, maker credentials, anonymous access and orphaned owners.

- **5.1** **Conditional Access requires MFA for all apps or targets Power Platform**
  - **Rated:** Critical. Pass when an enabled policy requires MFA (or an authentication strength) for all users on all cloud apps, or on the Power Apps, Dataverse or Power Automate service apps; Warning when such policies exist but only for selected users or roles; Fail when none exist.
  - **Do:** Create Conditional Access policies (MFA, compliant device) covering makers, admins and agent end users. If MFA policies exist only for selected users or roles, extend them to all users or document who is intentionally excluded.
  - **Why:** MFA and Conditional Access protect makers, admins and agent users from stolen or phished credentials.
  - **Learn:** [Microsoft Entra Conditional Access overview](https://learn.microsoft.com/en-us/entra/identity/conditional-access/overview); [Conditional Access templates](https://learn.microsoft.com/en-us/entra/identity/conditional-access/concept-conditional-access-policy-common); [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview)
- **5.3** **Environment group rule: CopilotAuth**
  - **Rated:** Warning when no environment group rule set of this type exists; otherwise Pass.
  - **Do:** Configure the CopilotAuth rule on environment groups; it controls maker-provided credentials for agent tools.
  - **Why:** Authentication rules make sure every agent in the group requires users to sign in.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication)
- **5.4** **Application users holding System Administrator**
  - **Rated:** Critical. Warning when any application user holds System Administrator in a scanned environment; otherwise Pass.
  - **Do:** Replace with a least-privilege custom role; check each app registration for owners and secret or certificate expiry.
  - **Why:** Application users with System Administrator hold powerful non-interactive access that is easy to forget and hard to audit.
  - **Learn:** [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security)
- **5.4** **Application users and the roles they hold**
  - **Rated:** Informational. Lists the application users (service principals) in each scanned environment with the roles each holds directly, including users that Microsoft creates for its own services. The System Administrator case is still rated by the Warning above. Roles given through a team are not listed. Up to 1,000 application users are read per environment.
  - **Do (optional):** confirm each enabled application user is still needed, give it a least-privilege role, and check its app registration owners and secret or certificate expiry in Microsoft Entra ID.
  - **Why:** Application users act without a person signing in, so each one that holds a role needs an owner, a reason and only the access it uses.
  - **Learn:** [Manage application users in the Power Platform admin center](https://learn.microsoft.com/en-us/power-platform/admin/manage-application-users); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security); [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview)
- **5.7** **Guests cannot create Power Apps**
  - **Rated:** High. Pass when `powerPlatform.powerApps.enableGuestsToMake` is false, otherwise Fail.
  - **Do:** Keep enableGuestsToMake false unless a reviewed business case exists.
  - **Why:** Guest users can reach business data, so each one should be intentional and reviewed.
  - **Learn:** [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security)
- **5.7** **Guest access to Dataverse restricted per environment**
  - **Rated:** Medium. Warning when guest access is allowed in a production or default environment; Info when it is allowed only in other environments (a supported pattern for partner collaboration); Pass when it is restricted everywhere that was read. Reads `restrictGuestUserAccess`.
  - **Do (optional):** restrict guest access to Dataverse in production and default environments unless guests need it there (PPAC > Security > Identity and access > Guest access). Allowing it in development or test environments for partner collaboration is a supported pattern.
  - **Why:** Restricting guest access keeps external B2B users out of Dataverse data and apps in that environment, which matters most in production.
  - **Learn:** [Control guest access in Power Platform environments](https://learn.microsoft.com/en-us/power-platform/admin/security/guest-access); [Identity and access management](https://learn.microsoft.com/en-us/power-platform/admin/security/identity-access-management)
- **5.7** **Guest users present in Dataverse environments**
  - **Rated:** High. Warning when enabled guest users exist in production, default or sandbox environments (up to 200 per environment are read); otherwise Pass.
  - **Do:** Review guest access with the business owner and restrict guest access on the environment.
  - **Why:** Guest users can reach business data, so each one should be intentional and reviewed.
  - **Learn:** [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security)
- **5.8** **Orphaned `<apps, flows, agents or assets>` (owner deleted or disabled)**
  - **Rated:** Fail when an owner is a deleted or disabled account (looked up in Microsoft Entra ID); otherwise Pass. One root cause is reported in four findings (5.8 for all assets, 7.4 apps, 8.1 flows, 9.9 agents) and counted once in "Fix these first". The flow finding (8.1) shows this Why instead: Flows owned by deleted or disabled accounts can fail or keep running with no one accountable.
  - **Do:** Reassign ownership (PPAC, Reassign Copilot Agent API, or admin cmdlets) and add a leaver step to offboarding.
  - **Why:** Assets owned by deleted or disabled people have no one accountable and often keep running with stale connections.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Power Platform inventory API](https://learn.microsoft.com/en-us/power-platform/admin/inventory-api); [Quarantine agents with the Power Platform API](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-api-quarantine)
- **5.10** **Environment variables that may hold secrets as plain text (heuristic)**
  - **Rated:** High, heuristic. Info when an environment variable definition has a name that suggests a secret (password, secret, token, key, connection string and similar) but is not the Secret type; Pass when none does. A name that ends in a word like endpoint, URL, ID or name (for example "Token Endpoint") describes where a secret lives rather than the secret, so it is not listed. Names and types only: values are never read, so a name can match without any secret being stored, and a secret stored under a harmless name is not found.
  - **Do (optional):** check these variables and move any real secret to a Secret type variable backed by Azure Key Vault, then rotate the value that was stored as plain text.
  - **Why:** A secret stored as plain text in an environment variable can be read by anyone who can see the variable or export the solution, and it is hard to rotate.
  - **Learn:** [Environment variables for Azure Key Vault secrets](https://learn.microsoft.com/en-us/power-apps/maker/data-platform/environmentvariables-azure-key-vault-secrets); [Recommendations for protecting application secrets](https://learn.microsoft.com/en-us/power-platform/well-architected/security/application-secrets)

#### 6. Dataverse and data protection

*Why this area matters:* Dataverse holds business data and, for Copilot Studio, agent definitions and conversation transcripts. Its security roles and environment controls decide who can read or change them.

*How team counts work.* A role given to a team reaches every member, so the administrator, maker and transcript viewer findings count people who hold a role through a team, and the 6.2 findings count teams and members. Counts are the people recorded in Dataverse and what the signed-in user can read. A Microsoft Entra group team lists only people who have signed in to the environment, so it can be smaller than the group, and it can still list a person removed from the group until their next sign-in. Access teams are created per record, so they are only counted. A count marked with a plus sign (for example `5000+`) is a lower bound. When teams or their members cannot be read in full, a result that would be Pass is reported as Not verified instead, and a Fail or Warning says "at least".

- **6.1** **Interactive System Administrators per environment**
  - **Rated:** Critical. Fail above 10 interactive System Administrators in any scanned environment, Warning above 5, otherwise Pass. The count is per person and includes enabled, interactive members of teams that hold System Administrator (counted once); the evidence shows whether each administrator came through the user or a team. Not verified instead of Pass when teams or their members cannot be read in full, and "at least" is added to a Fail or Warning then. Not verified when the role members cannot be read in any accessible environment. These thresholds are this script's own; the Power Platform admin center administrator privileges recommendation (managed environments, preview) currently lists environments with more than 20.
  - **Do:** Replace System Administrator with least-privilege custom roles and review who holds the role in each environment listed in the evidence, including the teams that hold it.
  - **Why:** Many System Administrators means many people who can read all data and change security, so least privilege reduces risk.
  - **Learn:** [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security); [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview)
- **6.2** **Dataverse team counts by environment**
  - **Rated:** Informational. For each environment: owner teams (not counting the default team), Microsoft Entra security group teams, Microsoft 365 group teams, access teams, default teams, total team memberships, teams with no members and the largest team. Not verified when teams cannot be read in any accessible environment. A list capped by `-MaxTeamsPerEnvironment` is labeled Sample and its counts carry a plus sign.
  - **Do:** No action; informational.
  - **Why:** Teams hand roles to many people at once, so how many teams exist, how large they are and which ones are empty shows where access is granted in bulk.
  - **Learn:** [Teams in Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/manage-teams); [Manage group teams](https://learn.microsoft.com/en-us/power-platform/admin/manage-group-teams); [Access Teams and Owner Teams for Record Sharing](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/use-access-teams-owner-teams-collaborate-share-information)
- **6.2** **Dataverse team membership counts by team**
  - **Rated:** Informational. One row per owner or group team with its member count, team type, whether a group team includes guests, the admin, maker and transcript roles it holds, its business unit, its administrator (marked when that is a person whose account is disabled; the built-in SYSTEM and INTEGRATION accounts and application users are never marked), whether it is the default team and the Microsoft Entra group ID. Largest teams first. Not verified when teams cannot be read in any accessible environment.
  - **Do (optional):** review teams with no members or a disabled administrator, and remove the ones that are no longer used.
  - **Why:** Teams hand roles to many people at once, so how many teams exist, how large they are and which ones are empty shows where access is granted in bulk.
  - **Learn:** [Teams in Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/manage-teams); [Manage group teams](https://learn.microsoft.com/en-us/power-platform/admin/manage-group-teams); [Access Teams and Owner Teams for Record Sharing](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/use-access-teams-owner-teams-collaborate-share-information)
- **6.2** **Teams that hold administrator or build roles**
  - **Rated:** High. Administrator roles are System Administrator and System Customizer; build roles are Environment Maker, Bot Contributor and Bot Author. Fail when the default team of a business unit holds System Administrator in a production or default environment. Warning when the default team holds System Administrator elsewhere or holds System Customizer in a production or default environment or a build role in production, or when a team with an enabled guest among its members holds an administrator role in a production or default environment or a build role in production. Any other team that holds one of these roles is listed as Info for review. Pass when no team holds them, or Not verified instead when the roles of teams cannot be read in an accessible environment. Guests are found from the first 200 enabled guest users of each environment. Also covers 6.1.
  - **Do:** Remove the administrator or build role from the default team and from teams that include guests. Give these roles to named teams with a small, reviewed membership and keep guest accounts out of them.
  - **Why:** A role given to a team reaches every member, so an administrator or build role on a default team or on a team with guests grants far more access than it appears to.
  - **Learn:** [Manage group teams](https://learn.microsoft.com/en-us/power-platform/admin/manage-group-teams); [Teams in Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/manage-teams); [Security roles and privileges for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/security-roles-privileges)
- **6.2** **Business unit structure**
  - **Rated:** Informational. Business units per environment with their parent, level, whether they are disabled, the enabled interactive users and the owner and group teams in each; the value counts production environments that have only the root business unit. Not verified when business units cannot be read in any accessible environment.
  - **Do:** No action; informational.
  - **Why:** Business units are the data boundary in Dataverse, so their structure shows how well records are separated between parts of the organization.
  - **Learn:** [Create or edit business units](https://learn.microsoft.com/en-us/power-platform/admin/create-edit-business-units); [Ownership-based security in Microsoft Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/wp-security-cds)
- **6.3** **Column security profiles and secured columns**
  - **Rated:** Informational. Column security profiles per environment with the columns and tables each protects and the users and teams that are members. The script cannot tell which columns hold sensitive data, so it reports what is protected and leaves the judgment to you. Not verified when profiles cannot be read in any accessible environment.
  - **Do (optional):** if production tables hold personal, financial or health data, protect those columns with column security profiles and give each profile a small, reviewed membership.
  - **Why:** Column security keeps sensitive columns, such as personal or financial data, hidden from people who can otherwise see the rest of the record.
  - **Learn:** [Column-level security](https://learn.microsoft.com/en-us/power-platform/admin/field-level-security); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security)
- **6.4** **Dataverse auditing enabled**
  - **Rated:** Fail when auditing is off in any scanned environment; otherwise Pass.
  - **Do:** Turn on auditing and define retention (environment Settings > Audit settings).
  - **Why:** Auditing is the evidence trail for who accessed or changed data, and it has to be on before an incident happens.
  - **Learn:** [Manage Dataverse auditing](https://learn.microsoft.com/en-us/power-platform/admin/manage-dataverse-auditing); [View admin activity logs in Microsoft Purview](https://learn.microsoft.com/en-us/power-platform/admin/activity-logging-auditing/activity-logs-power-platform-admin)
- **6.4** **Dataverse audit retention and access logging**
  - **Rated:** Informational. For each scanned environment: whether auditing, user access logging and read logging are on, and the audit retention period (forever, a number of days, or not set when the environment stores no period and the platform default applies). How long audit data is kept is each customer's decision, so this is never a gap. Also covers 16.3.
  - **Do (optional):** in production environments, check that the audit retention period matches your policy and consider turning on user access logging, so sign-ins and changes to sensitive data can be traced. Shown when a production environment has auditing on but access logging off, or keeps audit data for less than a year.
  - **Why:** How long audit data is kept decides whether you can investigate an incident that is found months later.
  - **Learn:** [Manage Dataverse auditing](https://learn.microsoft.com/en-us/power-platform/admin/manage-dataverse-auditing); [View admin activity logs in Microsoft Purview](https://learn.microsoft.com/en-us/power-platform/admin/activity-logging-auditing/activity-logs-power-platform-admin)
- **6.5** **Conversation transcript retention**
  - **Rated:** Critical. Warning when an environment holds transcripts older than 365 days; otherwise Info. Counts are capped at 5,000 by the API. The evidence adds a `DeletionJob` column from the recurring bulk delete jobs that target conversation transcripts: their state, what they delete (for example records older than 6 months) and when they run next, `No recurring job found`, or `Not read`. A job that exists is not proof that it runs or removes everything. Also covers 16.3.
  - **Do:** Define and enforce transcript retention, restrict read access to the Conversation Transcript table and review for PII.
  - **Why:** Conversation transcripts can hold personal data, so retention and access should be limited to what the business needs.
  - **Learn:** [Control transcript access and retention](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-transcript-controls); [Delete bulk records](https://learn.microsoft.com/en-us/power-platform/admin/delete-bulk-records)
- **6.5** **Who can read conversation transcripts (Bot Transcript Viewer role)**
  - **Rated:** Medium. Info when users or teams hold the role (listed as evidence, including group teams, with a `Members` column that counts the people recorded for each team); Pass when none do. System Administrators can also read every transcript (see 6.1).
  - **Do (optional):** keep this role to the people who review conversations, assign it through a group team, and review the membership regularly. Transcripts can hold personal data and anything users typed.
  - **Why:** Holders of this role can read conversation transcripts, which can contain personal data, so the group should stay small and reviewed.
  - **Learn:** [Control transcript access and retention](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-transcript-controls); [Security roles for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/database-security)
- **6.6** **IP firewall on managed production environments**
  - **Rated:** Medium. Pass when the firewall is enforced in every managed production environment read; otherwise Info (audit-only counts as not yet enforced). Optional and a customer decision. Never a gap.
  - **Do (optional):** consider the IP firewall for managed production environments that hold sensitive data. Try it in a test environment, run audit-only in production for at least a week, then enforce it (PPAC > Security > Identity and access > IP firewall).
  - **Why:** The IP firewall rejects Dataverse requests, and replayed tokens, that come from outside the IP ranges you approve.
  - **Learn:** [IP firewall in Power Platform environments](https://learn.microsoft.com/en-us/power-platform/admin/ip-firewall); [Identity and access management](https://learn.microsoft.com/en-us/power-platform/admin/security/identity-access-management); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)
- **6.6** **IP address-based cookie binding on managed production environments**
  - **Rated:** Medium. Pass when cookie binding is on in every managed production environment read; otherwise Info. Optional and a customer decision. Never a gap.
  - **Do (optional):** consider IP address-based cookie binding for managed production environments so a stolen session cookie cannot be replayed from another network (PPAC > environment > Settings > Product > Privacy + Security).
  - **Why:** Binding the session cookie to the sign-in IP address stops a stolen cookie from being replayed from another network.
  - **Learn:** [Safeguard Dataverse sessions with IP cookie binding](https://learn.microsoft.com/en-us/power-platform/admin/block-cookie-replay-attack); [Identity and access management](https://learn.microsoft.com/en-us/power-platform/admin/security/identity-access-management); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)
- **6.6** **Content security policy enforced on production environments**
  - **Rated:** Medium. Pass when the policy is enforced for both model-driven and canvas apps in every production environment read; otherwise Info (report-only mode is counted separately). Optional and a customer decision. Never a gap.
  - **Do (optional):** enforce the content security policy in development and test, run report-only in production, then enforce it in production once no violations are reported (PPAC > environment > Settings > Product > Privacy + Security).
  - **Why:** A content security policy limits what scripts, frames and connections apps can use, which reduces cross-site scripting and clickjacking risk.
  - **Learn:** [Content security policy](https://learn.microsoft.com/en-us/power-platform/admin/content-security-policy); [Manage privacy and security settings](https://learn.microsoft.com/en-us/power-platform/admin/settings-privacy-security)
- **6.6** **Session expiration and inactivity timeout on production environments**
  - **Rated:** Medium. Pass when both a session length and an inactivity timeout are on in every production environment read; otherwise Info. Optional and a customer decision. Never a gap.
  - **Do (optional):** consider a session length and an inactivity timeout for production environments that hold sensitive data (PPAC > environment > Settings > Product > Privacy + Security).
  - **Why:** Session and inactivity timeouts limit how long an unattended or hijacked session stays usable.
  - **Learn:** [Security enhancements for user sessions and access management](https://learn.microsoft.com/en-us/power-platform/admin/user-session-management); [Manage privacy and security settings](https://learn.microsoft.com/en-us/power-platform/admin/settings-privacy-security)
- **6.7** **Virtual network (network injection) linked environments**
  - **Rated:** Informational. Environments with a network injection enterprise policy linked.
  - **Do:** No action; informational.
  - **Learn:** [Azure Virtual Network support](https://learn.microsoft.com/en-us/power-platform/admin/vnet-support-overview); [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview)
- **6.8** **Customer-managed key linked environments**
  - **Rated:** Informational. Environments with an encryption enterprise policy linked.
  - **Do:** If regulated data requires CMK, confirm it covers Copilot Studio data and that key recovery is tested.
  - **Why:** Customer-managed keys give you control over the encryption keys protecting regulated data.
  - **Learn:** [Manage your customer-managed encryption key](https://learn.microsoft.com/en-us/power-platform/admin/customer-managed-key); [Power Platform security overview](https://learn.microsoft.com/en-us/power-platform/admin/security/security-overview)
- **6.9** **Production backup retention**
  - **Rated:** Warning when a production environment still uses the 7-day default retention (P7D); otherwise Pass.
  - **Do:** Extend backup retention (up to 28 days in managed environments) for production and take manual backups before changes.
  - **Why:** Longer backup retention gives you more recovery options after accidental deletion or corruption of production data.
  - **Learn:** [Back up and restore environments](https://learn.microsoft.com/en-us/power-platform/admin/backup-restore-environments); [Power Platform environments overview](https://learn.microsoft.com/en-us/power-platform/admin/environments-overview)

### Build platforms

#### 7. Power Apps and Power Pages

*Why this area matters:* Apps are easy to build and easy to overshare. Risk concentrates in sharing scope, borrowed connections, personal ownership and exposed external sites.

- **7.1** **Share with Everyone disabled for Power Apps**
  - **Rated:** Critical. Pass when `powerPlatform.powerApps.disableShareWithEveryone` is true, otherwise Fail. Everyone includes guests.
  - **Do:** Keep Share with Everyone disabled (Everyone includes guests). Use security groups instead.
  - **Why:** Sharing with Everyone exposes apps and connections to the whole organization, including guests where allowed.
  - **Learn:** [Limit sharing in Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-sharing-limits); [Share a canvas app](https://learn.microsoft.com/en-us/power-apps/maker/canvas-apps/share-app); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **7.1** **Environment group rule: Sharing**
  - **Rated:** Warning when no environment group rule set of this type exists; otherwise Pass.
  - **Do:** Configure the Sharing rule on environment groups; it limits how broadly apps, flows and agents can be shared.
  - **Why:** Sharing with Everyone exposes apps and connections to the whole organization, including guests where allowed.
  - **Learn:** [Limit sharing in Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-sharing-limits); [Share a canvas app](https://learn.microsoft.com/en-us/power-apps/maker/canvas-apps/share-app); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **7.1** **Sharing limits on the default environment (canvas apps)**
  - **Rated:** Medium. Pass when the default environment is managed (and not in a group) and limits canvas app sharing (excludes security groups and/or caps individuals); otherwise Info. Only reported when the default environment is managed and assessed. Optional and a customer decision.
  - **Do (optional):** limit sharing in the default environment, for example exclude sharing with security groups and cap the number of individuals (the Microsoft example uses 20), so apps do not spread across the tenant unreviewed (PPAC > Environments > Edit Managed Environments > Limit sharing).
  - **Why:** Sharing limits keep apps in the default environment from spreading across the tenant without review.
  - **Learn:** [Limit sharing in Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-sharing-limits); [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment); [Implement reactive governance controls](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/reactive-governance)
- **7.2** **Sharing connections with Everyone disabled**
  - **Rated:** High. Pass when `powerPlatform.powerApps.DisableConnectionSharingWithEveryone` is true, otherwise Fail.
  - **Do:** Set DisableConnectionSharingWithEveryone to true so makers cannot share a connection tenant-wide.
  - **Why:** Sharing with Everyone exposes apps and connections to the whole organization, including guests where allowed.
  - **Learn:** [Limit sharing in Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-sharing-limits); [Share a canvas app](https://learn.microsoft.com/en-us/power-apps/maker/canvas-apps/share-app); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **7.4** **Apps not modified for over `<N>` days**
  - **Rated:** Warning when any app has not been modified for more than 365 days (`-StaleDays`); otherwise Pass. Last-modified is only a proxy for dormancy.
  - **Do:** Archive or reassign dormant apps; they keep live connections and licenses.
  - **Why:** Unowned or long-unchanged apps keep live connections and access without anyone maintaining them.
  - **Learn:** [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)
- **7.5** **Code apps allowed in environments**
  - **Rated:** Informational. Environments whose settings allow Power Apps code apps.
  - **Do:** Allow code apps only in governed environments with a review process for custom code.
  - **Why:** Code apps run custom code outside the low-code guardrails, so they need review and an allow-list.
  - **Learn:** [Power Apps code apps](https://learn.microsoft.com/en-us/power-apps/developer/code-apps/overview); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)
- **7.5** **Code apps present**
  - **Rated:** Warning whenever any code app exists in the inventory.
  - **Do:** Require code review and an allow-list for code apps and confirm they are only enabled in governed environments.
  - **Why:** Code apps run custom code outside the low-code guardrails, so they need review and an allow-list.
  - **Learn:** [Power Apps code apps](https://learn.microsoft.com/en-us/power-apps/developer/code-apps/overview); [Managed Environments overview](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-overview)
- **7.6** **Environment group rule: SolutionChecker**
  - **Rated:** Warning when no environment group rule set of this type exists; otherwise Pass.
  - **Do:** Configure the SolutionChecker rule on environment groups; it enforces solution checker on solution import.
  - **Why:** Solution checker finds security and quality issues before solutions reach production.
  - **Learn:** [Solution checker enforcement](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-solution-checker); [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **7.6** **Solution checker enforcement on managed environments**
  - **Rated:** Medium. Pass when every assessed managed environment (outside groups) matches the Microsoft example settings (Block in production and default; Warn or Block in sandbox and developer); otherwise Info. Optional and a customer decision.
  - **Do (optional):** turn on solution checker enforcement in managed environments, Block in production and default and Warn in sandbox and developer, so solutions with high-severity issues are caught on import (PPAC > Environments > Edit Managed Environments > Solution checker).
  - **Why:** Enforcement turns solution checker from advice into a gate, so risky solutions are caught on import instead of in production.
  - **Learn:** [Solution checker enforcement](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-solution-checker); [Implement reactive governance controls](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/reactive-governance); [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm)
- **7.9** **Power Pages site creation limited to admins**
  - **Rated:** High. Pass when `disablePortalsCreationByNonAdminUsers` is true, otherwise Fail.
  - **Do:** Restrict portal creation to admins so external-facing sites go through review.
  - **Why:** Anonymous Power Pages sites are exposed to the internet, so site visibility and table permissions must be deliberate.
  - **Learn:** [Power Pages security](https://learn.microsoft.com/en-us/power-pages/security/power-pages-security); [Site visibility in Power Pages](https://learn.microsoft.com/en-us/power-pages/security/site-visibility); [Power Pages security best practices](https://learn.microsoft.com/en-us/power-pages/security/security-best-practices)
- **7.9** **Public non-production Power Pages sites allowed**
  - **Rated:** Warning when any environment allows public non-production sites; otherwise Pass. Read from the environment management settings.
  - **Do:** Disallow public non-production sites to reduce unreviewed exposure.
  - **Why:** Anonymous Power Pages sites are exposed to the internet, so site visibility and table permissions must be deliberate.
  - **Learn:** [Power Pages security](https://learn.microsoft.com/en-us/power-pages/security/power-pages-security); [Site visibility in Power Pages](https://learn.microsoft.com/en-us/power-pages/security/site-visibility); [Power Pages security best practices](https://learn.microsoft.com/en-us/power-pages/security/security-best-practices)
- **7.9** **Power Pages sites allowing anonymous access**
  - **Rated:** Critical. Warning when a production site allows anonymous access; otherwise Pass.
  - **Do:** Review table permissions, web roles and form/list exposure on every anonymous site; enable WAF for production sites.
  - **Why:** Anonymous Power Pages sites are exposed to the internet, so site visibility and table permissions must be deliberate.
  - **Learn:** [Power Pages security](https://learn.microsoft.com/en-us/power-pages/security/power-pages-security); [Site visibility in Power Pages](https://learn.microsoft.com/en-us/power-pages/security/site-visibility); [Power Pages security best practices](https://learn.microsoft.com/en-us/power-pages/security/security-best-practices)

#### 8. Power Automate

*Why this area matters:* Flows move data between systems with the identity that created the connection. Poorly scoped triggers, secrets in actions and orphaned owners create silent, high-impact risk.

- **8.1** **Flows living in the default environment**
  - **Rated:** Warning when more than 25 flows are in the default environment (`-DefaultEnvironmentAssetWarnThreshold`); otherwise Info.
  - **Do:** Move business-critical flows to solution-aware production environments with service identities.
  - **Why:** Business-critical flows in the default environment lack ownership, isolation and lifecycle control.
  - **Learn:** [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment); [Develop a tenant environment strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/environment-strategy)
- **8.1** **Environment group rule: FlowAutomationRestrictions**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups)
- **8.2** **Flow trigger distribution (connector-based triggers only)**
  - **Rated:** Informational. The most common connector-based triggers. The inventory does not expose HTTP request triggers, so the definition scan below covers them.
  - **Do:** The inventory does not expose HTTP request triggers. The finding Flows started by an HTTP request trigger covers them when the Dataverse flow definition scan runs; otherwise review flows with "When an HTTP request is received" manually.
  - **Why:** A flow started by an HTTP request can be called by anyone who has the URL, so access and input need to be restricted.
  - **Learn:** [Add OAuth authentication for HTTP request triggers](https://learn.microsoft.com/en-us/power-automate/oauth-authentication); [Secure data used in cloud flows](https://learn.microsoft.com/en-us/power-automate/guidance/coding-guidelines/use-secure-inputs-outputs-triggers)
- **8.2** **Flows started by an HTTP request trigger**
  - **Rated:** Critical. Fail when an HTTP-triggered flow has Who can trigger the flow? set to Anyone (`triggerAuthenticationType` All, Anonymous or Anyone); Warning when none is set to Anyone but some flows do not state a recognized setting in their definition (verify those in the designer; the script does not assume what a missing setting means); Pass when every HTTP-triggered flow is restricted to Any user in my tenant or Specific users in my tenant, or when there are none. The evidence lists each flow with its setting and whether it is On, Off or Suspended. Needs the Dataverse flow definition scan.
  - **Do:** Set Who can trigger the flow? to Any user in my tenant or Specific users in my tenant on each flow, validate the input and treat the URL as a secret; review flows set to Anyone first.
  - **Why:** A flow started by an HTTP request can be called by anyone who has the URL, so access and input need to be restricted.
  - **Learn:** [Add OAuth authentication for HTTP request triggers](https://learn.microsoft.com/en-us/power-automate/oauth-authentication); [Secure data used in cloud flows](https://learn.microsoft.com/en-us/power-automate/guidance/coding-guidelines/use-secure-inputs-outputs-triggers)
- **8.3** **Possible hard-coded secrets in flow definitions (heuristic)**
  - **Rated:** Critical, heuristic. Fail when a flow definition contains a key, token, password or similar literal (values are never recorded); otherwise Pass. Needs the Dataverse flow definition scan.
  - **Do:** Move secrets to Key Vault-backed environment variables or managed identity and rotate exposed values.
  - **Why:** Secrets stored in flow definitions can be read by anyone with access to the flow and are hard to rotate.
  - **Learn:** [Environment variables for Azure Key Vault secrets](https://learn.microsoft.com/en-us/power-apps/maker/data-platform/environmentvariables-azure-key-vault-secrets); [Recommendations for protecting application secrets](https://learn.microsoft.com/en-us/power-platform/well-architected/security/application-secrets); [Secure data used in cloud flows](https://learn.microsoft.com/en-us/power-automate/guidance/coding-guidelines/use-secure-inputs-outputs-triggers)
- **8.6** **Apps and flows using external-service connectors**
  - **Rated:** Warning when apps or flows use connectors such as SMTP, SFTP, FTP, Gmail, Dropbox, Google Drive, Box, Twitter/X, Facebook, Instagram, LinkedIn, consumer OneDrive or Outlook.com, Google Calendar or Contacts, Azure Blob Storage or HTTP with Entra ID; otherwise Pass.
  - **Do:** Review the data leaving the tenant through these connectors and confirm they are allowed by data policy.
  - **Why:** Flows and apps that send data to external services can move business data outside approved boundaries.
  - **Learn:** [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector endpoint filtering](https://learn.microsoft.com/en-us/power-platform/admin/connector-endpoint-filtering); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **8.6** **Flows calling external (non-Microsoft) hosts**
  - **Rated:** High, heuristic. Warning when a flow definition calls a URI on a non-Microsoft host; otherwise Pass. Needs the Dataverse flow definition scan.
  - **Do:** Confirm each destination is approved and covered by connector endpoint filtering.
  - **Why:** Flows and apps that send data to external services can move business data outside approved boundaries.
  - **Learn:** [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy); [Connector endpoint filtering](https://learn.microsoft.com/en-us/power-platform/admin/connector-endpoint-filtering); [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification)
- **8.6** **Dataverse service endpoints and webhooks**
  - **Rated:** High, heuristic. Warning when a service endpoint or webhook registered in Dataverse has a destination that is not confirmed as hosted by Microsoft or Azure (the host is compared with Microsoft and Azure domains, so a customer-owned app on Azure still counts as Azure-hosted); Info when every destination is; Pass when none are registered. Endpoints the platform creates for its own features, such as Managed Data Lake, have no address; they are listed as Microsoft platform and are not counted. Hosting on Azure is not approval. Only the destination host is shown: the address, its query string and any key in it are never recorded.
  - **Do:** Confirm each destination outside Microsoft and Azure is approved and covered by your data policies, prefer an authentication type that keeps the key out of the address, and remove endpoints that are no longer used.
  - **Why:** A service endpoint or webhook sends Dataverse record data to another system whenever something changes, so each destination should be known and approved.
  - **Learn:** [Use Webhooks to Create External Handlers for Server Events](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/use-webhooks); [Register a WebHook](https://learn.microsoft.com/en-us/power-apps/developer/data-platform/register-web-hook); [Recommendations for protecting application secrets](https://learn.microsoft.com/en-us/power-platform/well-architected/security/application-secrets)
- **8.8** **Suspended flows**
  - **Rated:** Medium. Warning when any cloud flow is suspended; otherwise Pass. Needs the Dataverse flow definition scan.
  - **Do:** Fix or retire suspended flows; Power Automate suspends flows after repeated failures.
  - **Why:** A suspended flow usually means repeated failures, so the process it automates is silently not running.
  - **Learn:** [Limits of automated, scheduled, and instant flows](https://learn.microsoft.com/en-us/power-automate/limits-and-config); [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor)

### Copilot Studio

#### 9. Copilot Studio: configuration and publishing

*Why this area matters:* An agent is an externally reachable application. How it authenticates users, where it is published and who can edit it determines its exposure.

- **9.1** **Agents configured with No authentication**
  - **Rated:** Critical. Fail when a published agent has no authentication; Warning when only unpublished agents do; Pass when none. Also covers 5.2 and 9.5.
  - **Do:** Switch to Authenticate with Microsoft or manual Entra ID, and block the unauthenticated chat connector in a data policy.
  - **Why:** Agents without authentication answer anyone, so they must not be able to reach internal knowledge or actions.
  - **Learn:** [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.1** **Authentication mode distribution**
  - **Rated:** Informational. Count of agents per authentication mode.
  - **Do:** No action; informational.
  - **Learn:** [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.1** **Agents reachable from other Microsoft Entra tenants (multitenant access)**
  - **Rated:** High. Warning when an agent uses the access control policy Any (multi-tenant), which matches Copilot Studio multitenant mode (preview); otherwise Pass. The value also shows how many agents use each access policy.
  - **Do:** Confirm each of these agents is meant to be used from other Microsoft Entra tenants and turn multitenant mode off where it is not. Turning on tenant isolation (PPAC > Security > Identity and access) also blocks multitenant use.
  - **Why:** An agent open to other Microsoft Entra tenants can be used by people outside your organization, so each one should be a deliberate choice.
  - **Learn:** [Multitenant mode in Copilot Studio (preview)](https://learn.microsoft.com/en-us/microsoft-copilot-studio/multi-tenant-overview); [Restrict cross-tenant inbound and outbound access](https://learn.microsoft.com/en-us/power-platform/admin/cross-tenant-restrictions); [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication)
- **9.1** **Agents that do not ask users to sign in up front**
  - **Rated:** High. For published agents with manual authentication: Warning when sign-in is only requested when a topic needs it and the agent also uses maker credentials or SharePoint knowledge; Info when sign-in is optional but no such capability is present; Pass when sign-in is always required.
  - **Do:** Turn on Require users to sign in for agents that reach sensitive or restricted information (Copilot Studio > Settings > Security > Authentication). Leave it off only for agents that are meant to be public.
  - **Why:** When sign-in waits until a topic asks for it, anyone can start a conversation, so agents that reach sensitive data should require sign-in first.
  - **Learn:** [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.2** **Agents published to external or open-web channels**
  - **Rated:** Critical. Warning when an agent is published to the Demo website, a custom website, Direct Line, WhatsApp, Facebook, telephony, Twilio, Slack, Telegram, Line or GroupMe; otherwise Pass.
  - **Do:** Confirm each web/external agent requires authentication, uses secured web channel access and is intentionally public.
  - **Why:** Open and website channels expose agents to the internet, where an unauthenticated agent can leak data or be abused.
  - **Learn:** [Publish and deploy your agent: key concepts](https://learn.microsoft.com/en-us/microsoft-copilot-studio/publication-fundamentals-publish-channels); [Configure web and Direct Line channel security](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configure-web-security); [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication)
- **9.3** **Unauthenticated agents on open channels**
  - **Rated:** Critical. Fail for any agent with no authentication on the Demo website, a custom website, Direct Line, WhatsApp or Facebook. Only shown when such an agent exists.
  - **Do:** Highest priority: require authentication or unpublish these agents.
  - **Why:** Open and website channels expose agents to the internet, where an unauthenticated agent can leak data or be abused.
  - **Learn:** [Publish and deploy your agent: key concepts](https://learn.microsoft.com/en-us/microsoft-copilot-studio/publication-fundamentals-publish-channels); [Configure web and Direct Line channel security](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configure-web-security); [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication)
- **9.4** **Agent sharing scope**
  - **Rated:** Fail when an agent is shared with the entire tenant; Warning when an agent has more than 5 editors or more than 100 individual viewers; otherwise Pass.
  - **Do:** Share by security group, reduce co-authors, and require review for tenant-wide sharing (Sharing and CopilotAuth rules in environment groups).
  - **Why:** Sharing an agent tenant-wide puts it in front of every user, guests included.
  - **Learn:** [Share agents with other users](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-share-bots); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.4** **Agent sharing limits on the default environment**
  - **Rated:** Medium. Pass when the default environment is managed (and not in a group) and limits agent sharing (no security groups, a viewer cap, or no editor sharing); otherwise Info. Only reported when the default environment is managed and assessed. Optional and a customer decision.
  - **Do (optional):** set agent sharing limits in the default environment: restrict sharing with security groups, cap the number of viewers and decide whether owners may add editors (PPAC > Environments > Edit Managed Environments > Limit sharing > Agent sharing rules).
  - **Why:** Sharing limits control how widely an agent spreads and whether owners can add editors without an admin.
  - **Learn:** [Limit sharing in Managed Environments](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-sharing-limits); [Share agents with other users](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-share-bots); [Secure the default environment](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/secure-default-environment)
- **9.6** **Environment group rule: GenerativeAISettings**
  - **Rated:** Warning when no environment group rule set of this type exists; otherwise Pass.
  - **Do:** Configure the GenerativeAISettings rule on environment groups; it controls generative AI features in Copilot Studio.
  - **Why:** Environment group rules for Copilot settings enforce one standard for agent behavior.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.6** **Environment group rule: Copilot**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.6** **Microsoft 365 Copilot web search policy**
  - **Rated:** Informational. Reads the Cloud Policy setting `microsoft.copilot.allowwebsearch` (`GET /beta/copilot/admin/policySettings/{id}`, delegated `CopilotPolicySettings.Read`): 0 web search enabled in Microsoft 365 Copilot and Copilot Chat, 1 disabled in both, 2 disabled in Copilot Work mode (including Researcher and Cowork) and enabled in Web mode and Copilot Chat. Info with the configured value, or "Not configured" with a "Recommended" action. Without a value, web search is available to users unless the policy "Allow the use of additional optional connected experiences in Office" is Disabled or a group-level policy turns it off; in US government clouds it stays off until this policy turns it on. A setting that only a group-level Cloud Policy configures, or a read that fails or returns an unexpected shape, is Not verified, never "not configured".
  - **Do (optional):** decide on purpose whether Copilot may use public web content, and set the "Allow web search in Copilot" Cloud Policy in the Microsoft 365 Apps admin center (Enabled, Disabled, or Disabled in Copilot Work mode only). Shown only when the policy is not configured.
  - **Why:** Web search lets Copilot use public web content, which Microsoft Learn says is handled under different terms than your Microsoft 365 data, so decide on purpose whether it is allowed.
  - **Learn:** [Data, privacy, and security for web search in Microsoft Copilot and Microsoft Copilot Chat](https://learn.microsoft.com/en-us/copilot/plan/manage-public-web-access); [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center); [Get copilotPolicySetting](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/copilotpolicysetting-get)
- **9.7** **Agents making HTTP requests from topics**
  - **Rated:** High. Fail when an HTTP request node uses a URL built at run time (so it cannot be reviewed); Warning when HTTP request nodes exist with fixed URLs; Pass when none. Needs the Dataverse agent scan.
  - **Do:** Allow-list endpoints with connector endpoint filtering or block the HTTP connector; avoid URLs built from user input.
  - **Why:** HTTP requests from topics send data to external endpoints that data policies may not govern.
  - **Learn:** [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Connector endpoint filtering](https://learn.microsoft.com/en-us/power-platform/admin/connector-endpoint-filtering); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.7** **Possible hard-coded secrets in agent topics (heuristic)**
  - **Rated:** Critical, heuristic. Fail when a topic contains a key, token, password or similar literal (values are never recorded); otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Move secrets to Azure Key Vault-backed environment variables or managed identity and rotate the exposed values.
  - **Why:** Secrets written into agent topics can be read by anyone who can edit or export the agent and are hard to rotate.
  - **Learn:** [Environment variables for Azure Key Vault secrets](https://learn.microsoft.com/en-us/power-apps/maker/data-platform/environmentvariables-azure-key-vault-secrets); [Recommendations for protecting application secrets](https://learn.microsoft.com/en-us/power-platform/well-architected/security/application-secrets); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **9.8** **Who holds the agent author roles**
  - **Rated:** Informational. For each scanned environment, how many enabled, interactive users hold System Administrator, System Customizer, Environment Maker, Bot Author (deprecated) or Bot Contributor directly (a user with several roles is counted in each, and counts stop at 5,000), and how many teams hold each role with how many team memberships. Custom roles with the same privileges are not evaluated, and role names are matched in English. Not verified when none of this can be read.
  - **Do (optional):** keep System Administrator and System Customizer to a few named people, give makers Environment Maker in development environments only, and assign roles through group teams. Shown when an environment has more than 5 users with System Administrator or System Customizer.
  - **Why:** The roles that let people build and change agents decide who can alter what an agent says and does, so they should reach as few people as the work needs.
  - **Learn:** [Secure your Copilot Studio projects](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/sec-gov-phase3); [Security roles and privileges for Dataverse](https://learn.microsoft.com/en-us/power-platform/admin/security-roles-privileges); [Manage group teams](https://learn.microsoft.com/en-us/power-platform/admin/manage-group-teams)
- **9.9** **Agent lifecycle: drafts, stale publishes, quarantine**
  - **Rated:** Warning when an agent was never published and is older than 90 days, or was last published more than 365 days ago (`-StaleDays`); otherwise Pass. Quarantined agents are listed too.
  - **Do:** Delete or archive abandoned agents and review stale published agents with their owners.
  - **Why:** Drafts, stale publishes and orphaned agents are unmanaged risk, so retire or reassign them.
  - **Learn:** [Quarantine agents with the Power Platform API](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-api-quarantine); [Create and manage custom solutions](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-solutions-overview); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)

#### 10. Copilot Studio: knowledge

*Why this area matters:* Agents surface whatever their knowledge sources let them reach. Oversharing in SharePoint and other sources becomes immediately discoverable once an agent can search it.

- **10.1** **Knowledge sources referenced by agents**
  - **Rated:** Informational. Agents that reference SharePoint sites or public websites. Needs the Dataverse agent scan.
  - **Do:** Review permissions and sensitivity labels on each referenced SharePoint site before agents can search it.
  - **Why:** Knowledge sources decide what an agent can reveal, so each one should be approved and access-controlled.
  - **Learn:** [Knowledge sources summary](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **10.4** **Agents grounded on SharePoint without user authentication**
  - **Rated:** Critical. Fail when an agent with SharePoint knowledge does not require sign-in; otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Require authentication on these agents, or remove the SharePoint knowledge source until sign-in is enforced.
  - **Why:** SharePoint knowledge without user authentication can expose internal content to anonymous users.
  - **Learn:** [Add SharePoint as a knowledge source](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-add-sharepoint); [Configure user authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configuration-end-user-authentication); [Knowledge sources summary](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio)
- **10.5** **Agents with web search enabled as a knowledge source**
  - **Rated:** Warning when any agent has web search enabled; otherwise Pass.
  - **Do:** Limit public-web grounding to approved sites with endpoint filtering and disable it where agents handle internal data.
  - **Why:** Public websites and web search let agents answer from content nobody on your side has vetted.
  - **Learn:** [Add a public website as a knowledge source](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-add-public-website); [Knowledge sources summary](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio)
- **10.5** **Agents grounded on public websites**
  - **Rated:** High. Warning when an agent references public websites or the classic public data source; otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Limit public grounding to approved domains with endpoint filtering and confirm answers are acceptable for the audience.
  - **Why:** Public websites and web search let agents answer from content nobody on your side has vetted.
  - **Learn:** [Add a public website as a knowledge source](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-add-public-website); [Knowledge sources summary](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio)
- **10.8** **Agents allowed to answer from general model knowledge**
  - **Rated:** Info when any agent allows general AI knowledge; otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** For regulated or policy-bound scenarios, restrict answers to approved knowledge and require citations.
  - **Why:** Allowing general model knowledge can produce answers that are not grounded in your approved content.
  - **Learn:** [FAQ for generative answers](https://learn.microsoft.com/en-us/microsoft-copilot-studio/faqs-generative-answers); [Knowledge sources summary](https://learn.microsoft.com/en-us/microsoft-copilot-studio/knowledge-copilot-studio)

#### 11. Copilot Studio: tools, MCP and autonomy

*Why this area matters:* Tools let an agent take actions. Combined with autonomy and untrusted input, they turn a chat risk into an action risk, so credential mode, scope and approval matter most.

- **11.1** **Tool inventory (top agents by operations)**
  - **Rated:** Informational. The 25 agents with the most tool and knowledge operations.
  - **Do:** No action; informational.
  - **Learn:** [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.2** **Agent tools using maker-provided credentials**
  - **Rated:** Critical. Warning when a tool operation (other than knowledge) uses the maker's connection; otherwise Pass. Also covers 5.3 and 9.5.
  - **Do:** Move tools to end-user credentials (PPAC > environment/group > Control maker credential options) or document each exception. Note: enforcing end-user credentials breaks scheduled/autonomous agents.
  - **Why:** A tool that runs as the maker gives every user of the agent the maker's access, which breaks least privilege.
  - **Learn:** [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.2** **Computer use: stored credentials or shared machines allowed**
  - **Rated:** High. Warning when an environment allows computer-use credentials or shared machines; otherwise Pass. Also covers 5.10.
  - **Do:** Disable computer-use credential and shared-machine settings unless a reviewed scenario needs them.
  - **Why:** Computer use with stored credentials or shared machines can act with broad rights on desktops.
  - **Learn:** [Computer use in Copilot Studio](https://learn.microsoft.com/en-us/microsoft-copilot-studio/computer-use); [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent)
- **11.3** **Write-like tool operations running as the maker**
  - **Rated:** Critical, heuristic. Fail when an operation whose name looks like a write (Post, Send, Create, Update, Delete, Add, Remove, Run, Approve and similar) uses maker credentials; otherwise Pass.
  - **Do:** Require end-user credentials or user confirmation for these actions; confirm the maker account is least privilege.
  - **Why:** Write-like actions that run as the maker or without user consent can change data without the user approving it.
  - **Learn:** [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.3** **Write-like tools available "Anytime" without end-user consent**
  - **Rated:** Heuristic. Warning when a write-like operation can run Anytime without end-user consent; otherwise Pass.
  - **Do:** Set whenCanBeUsed to specific topics or add confirmation for impactful actions.
  - **Why:** Write-like actions that run as the maker or without user consent can change data without the user approving it.
  - **Learn:** [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Configure data policies for agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-data-loss-prevention); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.4** **Autonomous agents (external triggers)**
  - **Rated:** Critical. Fail when an agent that runs on an event trigger also uses maker-credential tools; Warning when any autonomous agent exists; Pass when none. Needs the Dataverse agent scan.
  - **Do:** Give autonomous agents a reviewed service identity, least-privilege tools, volume limits and monitoring; avoid maker credentials with broad access.
  - **Why:** Autonomous agents act without a person present, so they need a reviewed identity, limits and monitoring.
  - **Learn:** [Event trigger overview](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-triggers-about); [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.5** **Agents invoking MCP or external agent actions**
  - **Rated:** Warning when an agent has MCP or external-agent task actions; otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Confirm each MCP server is approved, owned and authenticated; blocking Power Platform connectors by data policy also blocks MCP tools.
  - **Why:** MCP servers and external agents extend an agent's reach into systems you may not control.
  - **Learn:** [Connect an agent to an MCP server](https://learn.microsoft.com/en-us/microsoft-copilot-studio/mcp-add-existing-server-to-agent); [Add other agents overview](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-add-other-agents); [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent)
- **11.8** **Connected agents and code interpreter settings**
  - **Rated:** Informational. Environments that allow agent-to-agent calls or the code interpreter.
  - **Do:** Enable agent-to-agent calls and code execution only in environments where the permission boundaries have been reviewed.
  - **Why:** Connected agents and skills pass data between agents, so each hop needs to be trusted.
  - **Learn:** [Add other agents overview](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-add-other-agents); [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)
- **11.8** **Agents invoking Azure Bot Service skills**
  - **Rated:** Warning when an agent invokes a skill; otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Allow-list skills or block the Skills with Copilot Studio connector.
  - **Why:** Connected agents and skills pass data between agents, so each hop needs to be trusted.
  - **Learn:** [Add other agents overview](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-add-other-agents); [Add tools to custom agents](https://learn.microsoft.com/en-us/microsoft-copilot-studio/add-tools-custom-agent); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)

#### 12. Responsible AI and quality

*Why this area matters:* Security controls prevent unauthorized access; responsible-AI controls prevent harmful, wrong or manipulated answers. Both are needed before agents influence decisions.

- **12.1** **Agents with reduced content moderation**
  - **Rated:** Warning when an agent uses a low or minimal moderation level (unset means the platform default); otherwise Pass. Needs the Dataverse agent scan.
  - **Do:** Confirm a reduced moderation level is intended for the audience and use case, especially on agents with open channels.
  - **Why:** Weaker content moderation raises the chance of harmful or off-topic responses.
  - **Learn:** [FAQ for generative answers](https://learn.microsoft.com/en-us/microsoft-copilot-studio/faqs-generative-answers); [Copilot Studio security and governance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/security-and-governance)

### Operate

#### 13. ALM and DevOps

*Why this area matters:* Repeatable, reviewed deployment is both a quality and a security control. Manual production changes bypass review, break traceability and cause drift.

- **13.1** **Agents delivered in managed solutions (preview field)**
  - **Rated:** Warning when an agent reports that it is not in a managed solution; otherwise Pass. Uses a preview inventory field.
  - **Do:** Package production agents in solutions and deploy through pipelines.
  - **Why:** Managed solutions deployed through pipelines give repeatable, reviewable releases instead of untracked changes in production.
  - **Learn:** [Create and manage custom solutions](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-solutions-overview); [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm)
- **13.1** **Production environments use managed solutions only**
  - **Rated:** Warning when a production environment has unmanaged solutions or no managed solutions; otherwise Pass.
  - **Do:** Deploy managed solutions through pipelines; do not build directly in production.
  - **Why:** Managed solutions deployed through pipelines give repeatable, reviewable releases instead of untracked changes in production.
  - **Learn:** [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm); [Pipelines in Power Platform](https://learn.microsoft.com/en-us/power-platform/alm/pipelines); [Create and manage custom solutions](https://learn.microsoft.com/en-us/microsoft-copilot-studio/authoring-solutions-overview)
- **13.1** **Solutions that use the default publisher**
  - **Rated:** Informational. Info when a solution in a scanned environment uses the default publisher (recognized by its unique name, DefaultPublisher or CDSDefaultPublisher, or its fixed identifier); Pass when none does. The built-in Default, Active, Basic and System solutions are left out.
  - **Do (optional):** create a publisher with your own prefix and create solutions under it, so components can be traced and solutions move between environments cleanly.
  - **Why:** Solutions under the default publisher get a generic prefix, so their components cannot be traced to a team or product and are harder to move between environments.
  - **Learn:** [Create a solution in Power Apps](https://learn.microsoft.com/en-us/power-apps/maker/data-platform/create-solution); [Solution concepts for ALM](https://learn.microsoft.com/en-us/power-platform/alm/solution-concepts-alm)

#### 14. Monitoring and response

*Why this area matters:* You can only defend what you can see. Audit trails, alerting and rehearsed response shorten detection and containment time for misuse or compromise.

- **14.1** **Copilot Studio conversation audit logging enabled**
  - **Rated:** Critical. Fail when conversation audit logging is off in a production, default or sandbox environment; Warning when it is off only elsewhere; otherwise Pass.
  - **Do:** Enable conversation audit logging (environment management settings) so agent conversations reach Purview audit.
  - **Why:** Conversation audit logging records what agents said and did, which investigations and compliance reviews depend on.
  - **Learn:** [View admin activity logs in Microsoft Purview](https://learn.microsoft.com/en-us/power-platform/admin/activity-logging-auditing/activity-logs-power-platform-admin); [Control transcript access and retention](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-transcript-controls); [Monitor agent performance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/analytics-overview)
- **14.3** **Weekly admin digest enabled**
  - **Rated:** Medium. Pass when `powerPlatform.governance.disableAdminDigest` is false, otherwise Info (recommended, never a gap): the digest is a Managed Environments feature.
  - **Do (optional):** keep the admin digest on so managed environment usage and recommendations reach admins.
  - **Why:** The weekly admin digest keeps new risks in front of admins without anyone having to go looking.
  - **Learn:** [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **14.3** **Environment group rule: AdminDigest**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **14.8** **Governance KPIs (this run)**
  - **Rated:** Informational. The KPI tiles from the summary (environments, managed environment %, agents, unauthenticated agents, orphaned assets and more) to track monthly and compare with a baseline.
  - **Do:** Track these monthly: managed environment %, unauthenticated agents, orphaned assets, maker-credential agents, tenant-wide shared agents.
  - **Why:** Tracking these indicators over time shows whether governance is improving.
  - **Learn:** [Manage Power Platform adoption at scale](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/govern-at-scale); [Power Platform governance overview and strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/admin-best-practices)

#### 15. Capacity and cost

*Why this area matters:* Unmetered consumption becomes a security and operational risk: autonomous agents can exhaust credits, and license gaps push work into shadow tenants.

- **15.2** **Pay-as-you-go billing policies**
  - **Rated:** Informational. Billing policies with status and linked subscription. Caps are not readable through the API.
  - **Do:** Confirm budgets, caps and alerts exist for each linked Azure subscription (Azure Cost Management) and for Copilot Studio credits; caps are not readable through this API.
  - **Why:** Credit boundaries stop one agent or environment from draining the shared pool or causing unexpected cost.
  - **Learn:** [Manage Copilot Credits and capacity](https://learn.microsoft.com/en-us/power-platform/admin/manage-copilot-studio-copilot-credits-capacity); [Govern Copilot Credit consumption](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/govern-credit-consumption); [Billing rates and management](https://learn.microsoft.com/en-us/microsoft-copilot-studio/requirements-messages-management)
- **15.2** **Copilot credit boundaries by environment**
  - **Rated:** High. Warning when an environment is in overage, or when a developer, trial, sandbox or default environment draws on the tenant credit pool with no allocation; otherwise Pass.
  - **Do:** Allocate defined credits to exploration and test environments and turn off tenant-pool draw; use agent-level limits where a hard stop is needed.
  - **Why:** Credit boundaries stop one agent or environment from draining the shared pool or causing unexpected cost.
  - **Learn:** [Manage Copilot Credits and capacity](https://learn.microsoft.com/en-us/power-platform/admin/manage-copilot-studio-copilot-credits-capacity); [Govern Copilot Credit consumption](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/govern-credit-consumption); [Billing rates and management](https://learn.microsoft.com/en-us/microsoft-copilot-studio/requirements-messages-management)
- **15.2** **Exploration and test environments consuming credits**
  - **Rated:** Info when developer, trial or sandbox environments have consumed credits; otherwise Pass.
  - **Do:** No action; informational.
  - **Learn:** [Manage Copilot Credits and capacity](https://learn.microsoft.com/en-us/power-platform/admin/manage-copilot-studio-copilot-credits-capacity); [Govern Copilot Credit consumption](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/govern-credit-consumption); [Billing rates and management](https://learn.microsoft.com/en-us/microsoft-copilot-studio/requirements-messages-management)
- **15.2** **Copilot Credits spending policies (Microsoft 365)**
  - **Rated:** Informational. Reads the Microsoft 365 spending policies (`GET /beta/copilot/costManagement/spendingPolicies`, delegated `CopilotCostManagement-Policy.Read.All`): status, audience (all users or selected groups), billing method, monthly and per-user limit, the enabled services and the number of assigned groups. Only enabled policies are enforced, so services, groups and alerts are read for the first 100 enabled policies; the others are listed but not read further. A list that is cut is labeled Sample. When the policy list cannot be read, this one finding stands for the policies, Cowork access and the limits, and its Not verified result is High severity (the checklist rates spend controls High), so it can appear under Fix these first.
  - **Do:** No action; informational.
  - **Learn:** [Managing AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/usage-based-billing-manage-copilot-credits); [Understand usage-based billing and cost management for Copilot Credits](https://learn.microsoft.com/en-us/copilot/plan/usage-based-billing-overview-copilot-credits); [Microsoft 365 Copilot Cost Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview)
- **15.2** **Copilot Cowork access**
  - **Rated:** Informational, because who may use Cowork is each customer's decision. Microsoft Learn says a spending policy that selects Cowork is what grants access to it, however small the credit limit is, and that the Cowork agent entry under Agents does not control access. The finding reads each enabled policy's services (`/spendingPolicies/{id}/serviceSettings`, where `cowork` is enabled) and, for group-scoped policies, its groups (`/assignedGroups`, delegated `CopilotCostManagement-Assignment.Read.All`), then reports one of four results: available to every user in the tenant (an enabled all-users policy selects Cowork, with a "Recommended" action), available to the members of the listed security groups (the evidence has one row per group, and a group can contain everyone, so confirm its membership), no enabled policy selects Cowork, or an audience that was not returned. A tenant that is only partly read is labeled Sample and the Detail says what was missed; a tenant whose services cannot be read is Not verified. A service list that is empty, or whose rows lack the service ID or state, counts as not read and is never taken as "Cowork is off" (Microsoft Learn says a policy always keeps at least one service enabled), a group-scoped policy with no groups returned says so instead of naming groups, and an empty policy list is reported as "returned none", not as proof that no policy exists. Cowork Browsing and Auto-apply new services are admin center settings that the API does not return.
  - **Do (optional):** confirm that every user should be able to use Cowork. To limit it to selected people, remove Cowork from the all-users spending policy and select it only in a group-scoped policy (Microsoft 365 admin center > Copilot > Cost Management > Configuration). A low credit limit does not block access. Shown only when an enabled all-users policy selects Cowork.
  - **Why:** A spending policy is what gives people access to Cowork, so who the policies cover is who can use it, however small the credit limit is.
  - **Learn:** [Determine access controls for Copilot Cowork](https://learn.microsoft.com/en-us/copilot/cowork/cowork-access); [Manage Copilot Cowork for your organization](https://learn.microsoft.com/en-us/copilot/cowork/cowork-admin-governance); [Copilot Cowork usage](https://learn.microsoft.com/en-us/microsoft-365/admin/activity-reports/cowork-usage-report)
- **15.2** **Spending policies with no monthly limit**
  - **Rated:** High. Warning when an enabled policy has no monthly limit and its billing methods include `payAsYouGo`, so the policy itself sets no cap other than the per-user limit (the evidence shows both limits). Otherwise Info: policies with no monthly limit that do not bill pay-as-you-go, or every enabled policy has a limit. It is never a Pass, because a limit does not show that the amount is right. A limit that is not a recognized quantity type is counted separately and never assumed unlimited. `billingMethods` is read as the text flags Microsoft Graph sends (`prepaidCredits,payAsYouGo`) or as the documented numbers (1 and 2), so pay-as-you-go is not missed.
  - **Do:** Set a monthly limit on each policy in the evidence (Microsoft 365 admin center > Copilot > Cost Management > Configuration, edit the policy, Spending limits), and turn on a threshold alert so admins are told before the limit is reached.
  - **Why:** Without a monthly limit, pay-as-you-go use can keep growing, so a limit is the control that keeps spending predictable.
  - **Learn:** [Managing AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/usage-based-billing-manage-copilot-credits); [Understand usage-based billing and cost management for Copilot Credits](https://learn.microsoft.com/en-us/copilot/plan/usage-based-billing-overview-copilot-credits); [Microsoft 365 Copilot Cost Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview)
- **15.2** **Spending policy alerts**
  - **Rated:** Informational. Reads each enabled policy's alert setting (`/spendingPolicies/{id}/emailThresholdSettings`)   and counts the policies with a threshold alert turned on. Only HTTP 404 with the error code `itemNotFound` means no alert is configured (Microsoft Learn); any other failure, including a different 404, is "Not read" and never "no alert". The evidence lists the policies without a working alert and the ones whose alert could not be read. Alerts are notify-only: Microsoft Learn says thresholds notify recipients but do not increase limits or authorize consumption. Sample when only some policies could be read; Not verified when none could.
    - **Do (optional):** turn on a usage threshold alert with recipients on each enabled spending policy, so spending is noticed before the limit is reached (Microsoft 365 admin center > Copilot > Cost Management > Configuration). Shown only when an enabled policy is known to have no working alert.
  - **Why:** Alerts tell admins that spending is near the limit, so they hear about it before the limit is reached instead of after.
  - **Learn:** [Managing AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/usage-based-billing-manage-copilot-credits); [Understand usage-based billing and cost management for Copilot Credits](https://learn.microsoft.com/en-us/copilot/plan/usage-based-billing-overview-copilot-credits); [Microsoft 365 Copilot Cost Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview)
- **15.2** **Copilot Credits balance (Microsoft 365)**
  - **Rated:** Informational. The tenant credit balance by billing method (`GET /beta/copilot/costManagement/getTenantCreditBalance`, delegated `CopilotCostManagement.Read.All`): purchased, consumed and remaining credits and the time of the snapshot. Credits only, with no prices or invoices. Only the quantities the service returns are shown: Microsoft Learn says purchased credits are omitted for pay-as-you-go and remaining credits when there is no finite pool, and an omitted quantity is never shown as zero. Not verified when the call fails.
  - **Do:** No action; informational.
  - **Learn:** [Managing AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/usage-based-billing-manage-copilot-credits); [Understand usage-based billing and cost management for Copilot Credits](https://learn.microsoft.com/en-us/copilot/plan/usage-based-billing-overview-copilot-credits); [Microsoft 365 Copilot Cost Management API overview](https://learn.microsoft.com/en-us/microsoft-365/copilot/extensibility/api/admin-settings/cost-management/overview)
- **15.3** **Dataverse capacity (database, file, log)**
  - **Rated:** Fail above 100% of any of the three capacity types, Warning above 85%, otherwise Pass.
  - **Do:** Reclaim storage (transcripts, audit, attachments) or purchase capacity; over-capacity can block backups and environment operations.
  - **Why:** Running out of Dataverse capacity blocks new data and can stop apps from working.
  - **Learn:** [Dataverse capacity-based storage](https://learn.microsoft.com/en-us/power-platform/admin/capacity-storage); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings)
- **15.3** **Storage warning thresholds configured**
  - **Rated:** Informational. The storage warning threshold documents the service returns.
  - **Do:** No action; informational.
  - **Learn:** [Dataverse capacity-based storage](https://learn.microsoft.com/en-us/power-platform/admin/capacity-storage); [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings)

- **15.7** **Self-service purchase policy (MSCommerce)**
  - **Rated:** Only with `-UseAdminModules`; otherwise the item stays on the manual list. Pass when self-service purchase is Disabled or OnlyTrialsWithoutPaymentMethod for every Copilot and Power Platform product the MSCommerce module lists (Microsoft Copilot, Power Apps per user, Power Automate per user and Power Automate RPA, matched by product ID or name); Info with a "Recommended" action when any of them allows it. Not verified when the module is not installed, the computer is not running Windows, the sign-in fails, or the module returns no policy rows in the documented shape. The module has its own sign-in and no tenant parameter, so the result is for the tenant of the account that signed in to it, and the report lists that as a limitation. Also covers 2.7.
  - **Do (optional):** decide per product whether people may buy or try it without IT. To stop it, set AllowSelfServicePurchase to Disabled (or OnlyTrialsWithoutPaymentMethod) for the products in the evidence with Update-MSCommerceProductPolicy, or in Settings > Org settings > Services > Self-service trials and purchases in the Microsoft 365 admin center. Shown only when a product allows it.
  - **Why:** When people can buy licenses themselves, subscriptions and costs appear outside IT, so decide per product whether that is allowed.
  - **Learn:** [Use AllowSelfServicePurchase for the MSCommerce PowerShell module](https://learn.microsoft.com/en-us/microsoft-365/commerce/subscriptions/allowselfservicepurchase-powershell); [Manage self-service purchases and trials (for admins)](https://learn.microsoft.com/en-us/microsoft-365/commerce/subscriptions/manage-self-service-purchases-admins)

#### 16. Compliance and privacy

*Why this area matters:* Regulators and customers ask where data lives, how long it stays, who processes it and how a person's data is found or deleted. Agents add new places where personal data can accumulate.

- **16.1** **Environment geography distribution**
  - **Rated:** Informational. Environments per geography.
  - **Do:** Confirm every geography is approved for the data it holds and review cross-geo generative AI data movement.
  - **Why:** Where data is stored and processed affects privacy and data-residency obligations.
  - **Learn:** [Choose the region when setting up an environment](https://learn.microsoft.com/en-us/power-platform/admin/regions-overview); [Move data across regions for Copilots and AI agents](https://learn.microsoft.com/en-us/power-platform/admin/geographical-availability-copilot); [Configure data movement across geographic locations](https://learn.microsoft.com/en-us/microsoft-copilot-studio/manage-data-movement-outside-us)
- **16.1** **Model data sharing with Microsoft disabled**
  - **Rated:** Medium. Pass when `powerPlatform.modelExperimentation.enableModelDataSharing` is false, otherwise Fail.
  - **Do:** Leave Power Automate Copilot data sharing off unless approved by privacy and legal.
  - **Why:** Sharing data with Microsoft for AI features is optional and should be a deliberate decision.
  - **Learn:** [FAQ: optional data sharing for Copilot AI features](https://learn.microsoft.com/en-us/power-platform/faqs-copilot-data-sharing); [Move data across regions for Copilots and AI agents](https://learn.microsoft.com/en-us/power-platform/admin/geographical-availability-copilot)
- **16.1** **Environment group rule: CrossGeoCopilotDataMovement**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Move data across regions for Copilots and AI agents](https://learn.microsoft.com/en-us/power-platform/admin/geographical-availability-copilot); [Configure data movement across geographic locations](https://learn.microsoft.com/en-us/microsoft-copilot-studio/manage-data-movement-outside-us); [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules)
- **16.6** **Agents using external-service connectors**
  - **Rated:** Warning when an agent tool uses an external-service connector (SMTP, SFTP, Gmail, Dropbox and similar); otherwise Pass.
  - **Do:** Confirm each external connector is approved by data policy and reviewed for data exfiltration risk.
  - **Why:** Agents that use consumer or external connectors can send business data outside the organization.
  - **Learn:** [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention); [Implement a data policy strategy](https://learn.microsoft.com/en-us/power-platform/guidance/adoption/dlp-strategy)

#### 17. Resilience and lifecycle

*Why this area matters:* Business processes depend on apps, flows and agents long after their makers move on. Ownership, support and retirement planning prevent outages and abandoned risk.

- **17.6** **Resources using deprecated connectors**
  - **Rated:** Warning when apps or flows use connectors flagged as deprecated in the connector catalog. Only shown when found.
  - **Do:** Plan migration away from deprecated connectors before retirement.
  - **Why:** Deprecated connectors lose support, which eventually breaks the apps and flows that depend on them.
  - **Learn:** [Connector classification](https://learn.microsoft.com/en-us/power-platform/admin/dlp-connector-classification); [Data policies](https://learn.microsoft.com/en-us/power-platform/admin/wp-data-loss-prevention)
- **17.7** **Quarantined apps and flows**
  - **Rated:** Informational. Count of quarantined apps and flows.
  - **Do:** No action; informational.
  - **Learn:** [Quarantine agents with the Power Platform API](https://learn.microsoft.com/en-us/microsoft-copilot-studio/admin-api-quarantine); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **17.7** **Environment group rule: Lifecycle**
  - **Rated:** Pass when at least one environment group rule set of this type exists, otherwise Info.
  - **Do:** No action; informational.
  - **Learn:** [Rules for environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups-rules); [Environment groups](https://learn.microsoft.com/en-us/power-platform/admin/environment-groups)

### Usage

#### 18. Usage and adoption (highest used, not used)

*Why this area matters:* Usage shows where risk is concentrated and where it is wasted. The assets used most deserve the strongest controls; assets nobody uses add exposure and cost with no benefit.

- **18.1** **Advisor usage data**
  - **Rated:** Not verified when Advisor returned no usage data. It covers managed environments only, needs tenant-wide analytics, and can take up to 72 hours to populate.
  - **Do:** Turn on tenant-wide analytics and convert environments to Managed Environments, then re-run (data can take up to 72 hours).
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.1** **Usage data sources available**
  - **Rated:** Informational. Which usage sources returned data in this run.
  - **Do:** Complement with PPAC analytics (Power Apps, Power Automate, Copilot Studio) for full per-app usage; the API exposes usage through Advisor, credit consumption and flow runs.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.2** **High-value apps (heavily used) flagged by Advisor**
  - **Rated:** High, heuristic. Warning when Advisor flags heavily used apps; otherwise Pass.
  - **Do:** Move heavily used apps out of the default environment into managed, solution-based environments with ALM, an owner and a backup owner.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.2** **Most-used assets that also carry open recommendations**
  - **Rated:** Informational. The top assets by unique users that also appear in an Advisor recommendation.
  - **Do:** Fix these first: high usage multiplies the impact of any security or ownership gap.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.2** **Widely shared apps (reach)**
  - **Rated:** Informational. Apps with the widest sharing (reach, not usage), read for the environments with the most apps (`-MaxAppSharingEnvironments`).
  - **Do:** Treat widely shared apps as high-value: confirm ownership, managed environment, ALM and premium licensing.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.3** **Unused apps (no use in 60 days)**
  - **Rated:** High, heuristic. Warning when Advisor lists unused apps; Pass when none; Info when no unused-app scenario was returned.
  - **Do:** Notify owners, quarantine, and delete after a grace period; unused apps keep live connections and shared access. Convert environments to Managed Environments and turn on tenant-wide analytics so Advisor can report unused apps, or review usage in PPAC analytics.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.3** **Widely shared apps not modified for over `<N>` days**
  - **Rated:** Warning when apps shared with 10 or more users or groups were not modified for more than 365 days (`-StaleDays`); otherwise Pass.
  - **Do:** Confirm these are still used (Advisor or PPAC analytics) before leaving broad access in place.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.4** **Most-run flows**
  - **Rated:** Informational, sample. The busiest cloud flows in the look-back period, from a sample of flow run history (`-FlowRunSampleLimit`).
  - **Do:** For the busiest flows confirm solution-based delivery, a service identity, run-only access, error handling and licensing.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.5** **Flows with no runs or mostly failing**
  - **Rated:** Medium, sample. Warning when a sampled flow had no runs in the look-back period, or failed in at least half of 5 or more runs; otherwise Pass.
  - **Do:** Retire flows nobody triggers and fix or turn off flows that fail repeatedly; both leave connections and credentials active.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.5** **Flows not modified for over `<N>` days (proxy for dormant)**
  - **Rated:** Informational. Modification date is not a usage measure.
  - **Do:** No action; informational.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.6** **Highest Copilot credit consumers**
  - **Rated:** High. Informational. The agents that consumed the most Copilot credits in the look-back period.
  - **Do:** Confirm each top consumer has an owner, a cost center, authentication, an agent-level limit and a funded environment.
  - **Why:** Credit consumption shows which agents cost money and which are idle but still exposed.
  - **Learn:** [Manage Copilot Credits and capacity](https://learn.microsoft.com/en-us/power-platform/admin/manage-copilot-studio-copilot-credits-capacity); [Monitor agent performance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/analytics-overview); [Govern Copilot Credit consumption](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/govern-credit-consumption)
- **18.7** **Published agents with no consumption**
  - **Rated:** High. Warning when a published agent shows no Copilot credit consumption in the look-back period; otherwise Pass.
  - **Do:** Confirm with owners, then unpublish or delete idle agents (especially any with open channels or no authentication).
  - **Why:** Credit consumption shows which agents cost money and which are idle but still exposed.
  - **Learn:** [Manage Copilot Credits and capacity](https://learn.microsoft.com/en-us/power-platform/admin/manage-copilot-studio-copilot-credits-capacity); [Monitor agent performance](https://learn.microsoft.com/en-us/microsoft-copilot-studio/analytics-overview); [Govern Copilot Credit consumption](https://learn.microsoft.com/en-us/microsoft-copilot-studio/guidance/govern-credit-consumption)
- **18.8** **Power Pages sites without traffic**
  - **Rated:** High, heuristic. Warning when Advisor lists sites with no traffic in 30 days; Pass when none; Info when no traffic scenario was returned. The High severity comes from the framework checklist, where it matches the Advisor recommendation's own High severity.
  - **Do:** Shut down or retire sites nobody visits; each one is an exposed endpoint.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.9** **Usage versus licensing recommendations**
  - **Rated:** Heuristic. Warning when Advisor lists licensing-related rows. Only shown when found.
  - **Do:** Review users and apps running without the required license in managed environments and reclaim idle licenses.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)
- **18.9** **Microsoft Copilot licenses (purchased and assigned)**
  - **Rated:** Informational. Reads `GET /v1.0/subscribedSkus` (delegated `LicenseAssignment.Read.All` or `Directory.Read.All`) and counts the SKUs whose service plans include `M365_COPILOT_APPS`, `M365_COPILOT_TEAMS` or `M365_COPILOT_BUSINESS_CHAT`, so a bundle that includes Microsoft 365 Copilot (Microsoft 365 E7, for example) is found as well as the stand-alone license. The evidence shows the seats purchased, assigned and not assigned for each SKU, and its status. Seats are counted per SKU, so a person who holds two of these SKUs is counted twice, and assigned is not the same as used. The count is never used to decide who can use Cowork. Not verified when the SKUs cannot be read or none is returned.
  - **Do (optional):** compare the assigned seats with the Microsoft Copilot usage report in the Microsoft 365 admin center and reclaim the seats nobody uses. Shown whenever Copilot licenses are found.
  - **Why:** Licenses cost money whether or not they are used, so comparing what is bought and assigned with what is used finds seats to reclaim.
  - **Learn:** [License options for Microsoft Copilot](https://learn.microsoft.com/en-us/copilot/plan/copilot-license-options); [Microsoft Copilot usage report](https://learn.microsoft.com/en-us/microsoft-365/admin/activity-reports/microsoft-365-copilot-usage)
- **18.10** **Dormant asset summary**
  - **Rated:** Warning when any unused app or site was found, otherwise Info. Summarizes unused apps, sites, flows and agents.
  - **Do:** Run a monthly usage review: top 10 and bottom 10 per asset type, owner notification, quarantine, then retirement.
  - **Why:** Usage shows where risk and value meet: heavily used assets deserve stronger controls, and unused ones are risk with no benefit.
  - **Learn:** [Actions overview (Advisor recommendations)](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-advisor); [Usage insights](https://learn.microsoft.com/en-us/power-platform/admin/managed-environment-usage-insights); [Power Platform inventory](https://learn.microsoft.com/en-us/power-platform/admin/power-platform-inventory)

### Findings the script adds when a step cannot run

- **varies** **Check failed: `<step>`**
  - **Rated:** Not verified. A check step threw an unexpected error; the run continues and the message is recorded.
  - **Do:** Review the message and the API call log, then re-run or verify the item manually.
- **varies** **Any check, Not verified**
  - **Rated:** Not verified. The API call behind the check failed (permissions, a preview endpoint, or a feature the tenant does not have). The Detail shows the HTTP status and message.
  - **Do:** Check permissions or endpoint availability, then verify this item manually.

## Risk signals behind the agent and environment ratings

The risk views add points for each signal that is present and list the signals beside every row so a rating can be challenged. Scores are capped at 100.

**Agent risk register** (Critical 60 and above, High 35, Medium 15, Low above 0):

| Signal | Points |
|---|---|
| No authentication, published (draft) | 35 (10) |
| Unauthenticated on an open channel | +15 |
| Open web or external channel, authenticated | 8 |
| Shared with the entire tenant | 12 |
| Usable from other Microsoft Entra tenants (multitenant) | 12 |
| Asks for sign-in only when a topic needs it | 6 |
| More than 5 co-authors | 4 |
| Maker credentials on tool operations | 8 |
| Write-like actions run as the maker | 14 |
| External-service connector | 6 |
| Web search grounding | 4 |
| Owner deleted or disabled | 8 |
| Autonomous (external trigger); also with maker credentials | 8; +14 |
| HTTP node with a dynamic URL (fixed URL) | 10 (4) |
| MCP or external agent actions | 5 |
| Azure Bot Service skills | 4 |
| Public website knowledge | 6 |
| General model knowledge | 2 |
| Possible hard-coded secret | 25 |
| SharePoint knowledge without sign-in | 20 |
| Low content moderation | 4 |

**Environment profile** (Critical 50 and above, High 30, Medium 15, Low above 0):

| Signal | Points |
|---|---|
| Dataverse for Teams environment (deprecated) | 3 |
| Not managed (recommended): default, production or developer / sandbox / other | 10 / 4 / 3 |
| No security group: production or sandbox / trial | 12 / 3 |
| Conversation audit logging off | 10 |
| Dataverse auditing off: production or default / other | 15 / 6 |
| Guest access to Dataverse allowed on production or default | 8 |
| Production backups kept 7 days | 5 |
| More than 25 assets in the default environment | 15 |
| Published agents with no authentication (per agent, up to 20) | 10 |
| Agents using maker credentials (per agent, up to 9) | 3 |
| More than 10 System Administrators / more than 5 (including administrators who hold the role through a team) | 15 / 8 |
| A default team holds an administrator or build role (rated Fail or Warning in 6.2) | 12 |
| A team with guest members holds an administrator or build role (rated Fail or Warning in 6.2) | 8 |
| Draws on the credit pool with no allocation | 5 |
| Environment not in a Ready state | 8 |
| No assets after 90 days | 3 |

## What it does not check

The script is deliberately honest about its limits.

**Framework items that need a person.** Items such as the governance charter and RACI, intake and approval workflow, maker training, exception management (until you pass `-ExceptionsPath`), SIEM ingestion and detections, alerting, the incident response runbook, DPIA and sensitive data in agents, and evaluation and testing practice are listed in the report's **Manual checks** section, grouped by area, with what to check, how to verify it and the target state. That list is built from the framework checklist. The script carries a compressed copy of it, and a `PPCS-Checklist.csv` next to the script (or passed with `-ChecklistPath`) is used instead when present. The file has the columns `Id, Topic, Feature, Check, Verify, Target, Priority` (optional extra columns `Why`, `Reference`, `Framework`). The framework document is the source of both copies: run `.\tools\Export-Checklist.ps1` to rebuild the CSV and the built-in copy after the document changes, and `.\tools\Test-Checklist.ps1` to confirm they are present, current and identical. Only if neither copy can be read does the report lose its manual items and coverage and default findings without their own severity to Medium (so the Critical and High counts, the roadmap and Fix these first can differ); the script then warns and records it in the report's limitations.

**Settings the script does not read yet.** The script reads these only where a documented read path exists. The items below are worth reviewing by hand until a check can be added.

| Setting | Where to look | Microsoft Learn |
|---|---|---|
| Control maker credential options (end-user, maker or both) | PPAC > environment or environment group > Settings > Features. The script reports observed maker-credential use (11.2) but not the configured policy. | [Control maker-provided credentials for authentication](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configure-no-maker-authentication) |
| Sharing agents with embedded maker credentials (preview) | PPAC > Security > Threat detection | [Control sharing agents with embedded maker credentials](https://learn.microsoft.com/en-us/power-platform/admin/security/control-sharing-agents-with-embedded-maker-credentials) |
| External threat detection for agents (preview) | Copilot Studio security settings | [Enable external threat detection and protection](https://learn.microsoft.com/en-us/microsoft-copilot-studio/external-security-provider) |
| Direct Line "Require secured access" per agent | Copilot Studio > agent > Settings > Security | [Configure web and Direct Line channel security](https://learn.microsoft.com/en-us/microsoft-copilot-studio/configure-web-security) |
| Client application access control | PPAC > environment (Managed Environments) | [Control which apps are allowed in your environment](https://learn.microsoft.com/en-us/power-platform/admin/control-app-access-environment) |
| Customer Lockbox | PPAC > Security > Overview (Managed Environments) | [Customer Lockbox](https://learn.microsoft.com/en-us/power-platform/admin/about-lockbox) |
| Block unmanaged customizations | PPAC > environment > Settings > Product > Features | [Block unmanaged customizations in Dataverse](https://learn.microsoft.com/en-us/power-platform/alm/block-unmanaged-customizations) |
| Purview integration for Copilot Studio (DSPM for AI, auditing, sensitivity labels, DLP, insider risk, retention) | Microsoft Purview portal | [Microsoft Purview and Copilot Studio](https://learn.microsoft.com/en-us/purview/ai-copilot-studio) |
| Connection ownership and sharing, and custom connector authentication | PPAC > Connections; Power Automate > Custom connectors | [Data policies for custom connectors](https://learn.microsoft.com/en-us/power-platform/admin/dlp-custom-connector-parity) |
| Other tenant settings not listed above (for example Copilot Studio authors, flow run resubmission) | PPAC > Settings. The tenant settings snapshot (2.3) lists whatever the service returns. | [Tenant settings](https://learn.microsoft.com/en-us/power-platform/admin/tenant-settings) |

**Microsoft 365 Copilot and Cowork settings the script does not read.** The script reads the Copilot settings listed under [Tenant settings and admin access](#2-tenant-settings-and-admin-access), [Copilot Studio: configuration and publishing](#9-copilot-studio-configuration-and-publishing) and [Capacity and cost](#15-capacity-and-cost), using the read paths Microsoft documents. These are not read, so check them in the admin center:

| Setting | Where to look | Microsoft Learn |
|---|---|---|
| Which AI models and model providers Copilot and Cowork may use (for example the Anthropic models) | Microsoft 365 admin center > Copilot > Settings | [Manage Copilot Cowork for your organization](https://learn.microsoft.com/en-us/copilot/cowork/cowork-admin-governance) |
| Cowork Browsing (whether Cowork may complete web tasks in Microsoft Edge for a user) | The Cowork Browsing tenant setting in the Microsoft 365 admin center | [Manage Copilot Cowork for your organization](https://learn.microsoft.com/en-us/copilot/cowork/cowork-admin-governance) |
| Auto-apply new services on a spending policy (newly supported services and agents join the policy on their own) | Microsoft 365 admin center > Copilot > Cost Management > Configuration, edit the policy | [Managing AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/copilot/implement/usage-based-billing-manage-copilot-credits) |
| The discovery setting "AI experiences enabled by usage-based billing" (it controls visibility only; spending policies decide access) | Microsoft 365 admin center > Copilot > Settings > AI experiences enabled by usage-based billing | [Discovery setting for AI experiences enabled by usage-based billing](https://learn.microsoft.com/en-us/microsoft-365/copilot/discovery-setting-ai-experiences) |
| Copilot Cloud Policy settings other than the five the script reads (web search, image generation, the open file, Copilot Chat pinning and Admin Copilot) | Cloud Policy in the Microsoft 365 Apps admin center | [Configure Microsoft Copilot settings in the Microsoft 365 admin center](https://learn.microsoft.com/en-us/copilot/implement/configure-copilot-admin-center) |

**Coverage limits.**

- Dataverse reads cover `-MaxDataverseEnvironments` environments (default, production and sandbox first). Findings from a capped scan carry the **Sample** label and the appendix explains the cap.
- Team and role counts are the people recorded in Dataverse that the signed-in user can read. A Microsoft Entra group team lists only people who have signed in to the environment, so it can be smaller than the group, and it can still list a person removed from the group until their next sign-in. Access teams are counted, not listed. Group membership in Microsoft Entra ID, group owners and nested groups are not read. Custom roles that carry administrator or maker privileges are not evaluated, and built-in role names are matched in English.
- Some Dataverse reads are new and have not been confirmed against every tenant (team filters on roles, grouped team member counts, business unit user counts, bulk delete job criteria). When one fails, the finding says so instead of guessing, and `api-log.csv` shows which calls worked.
- Several `api.powerplatform.com` operations are preview, and the BAP calls are best-effort fallbacks. Review `api-log.csv` after the first run to see which calls worked in your tenant.
- Most Microsoft 365 Copilot endpoints are Microsoft Graph beta, which Microsoft can change. An answer that does not have the documented shape is Not verified, a setting that only a group-level Cloud Policy configures cannot be read, an empty list is reported as "returned none" and never as a Pass, and the checks have not been run against a live tenant while the script was written. Spending policy services, groups and alerts are read for the first 100 enabled policies and the agent catalog for up to 50 pages; a longer list is labeled Sample.
- Heuristic findings (secret scanning, write-like tool names, consumer-connector lists) can produce false positives and false negatives.
- Usage lists come from Advisor, Copilot credit consumption and a flow run sample. They show where to look, not complete usage.
- Results are a point-in-time read. Re-run and compare with `-BaselinePath`.

## Output files

Each run writes a `PPCS-Review-<timestamp>` folder:

| File | Contents |
|---|---|
| `report.html` | The report. Self-contained and works offline (Microsoft Learn links open in your browser). |
| `findings.csv`, `findings.json` | Every finding with status, severity, confidence, value, detail, recommendation, why, Microsoft Learn links, suggested owner role, effort and evidence count. Use `findings.json` as the baseline for the next run. |
| `findings-register.csv` | Open gaps in the framework findings-register layout, with Owner and date left blank for a remediation backlog, plus a suggested owner and effort. |
| `agent-risk-register.csv`, `environment-profile.csv` | The full risk views behind the Agents and Environments sections. |
| `owner-outreach.csv` | One row per asset owner with their at-risk assets (type, name, environment, reasons) and a recommended action, so an admin can notify makers. Assets with no usable owner are in one `No owner` row. Written when at least one asset needs attention; skipped with `-SkipHandoff`. |
| `workitems-azure-devops.csv`, `workitems-jira.csv` | The open Fail and Warning findings as work items for CSV import into Azure DevOps (Work Item Type, Title, Description, Priority, Tags) or Jira (Summary, Issue Type, Priority, Description, Labels), with the value, recommendation, why, suggested owner, effort and Microsoft Learn links. Skipped with `-SkipHandoff`. |
| `usage-*.csv`, `evidence\*.csv` | Full lists behind the usage tables and the evidence under each finding. |
| `checklist-coverage.csv` | Every checklist item with its coverage: automated, attempted but unavailable, or manual. |
| `accepted-risks.csv` | With `-ExceptionsPath` only: every row of the exceptions file with its state, the findings it accepted, owner, approver and expiry. |
| `run-summary.json`, `api-log.csv` | Scores, KPIs, limitations and parameters for the run (with `"Redacted": true` when `-Redact` was used), and the log of every API call (request IDs help when opening a support case; a redacted run replaces them, so keep the map if you need them). |

## Data handling and safety

- **Read-only.** The script never creates, changes or deletes anything in the tenant.
- **Tokens stay in memory.** The script never writes them to disk (the optional Az.Accounts, Power Apps admin, MSCommerce and MicrosoftTeams modules keep their own sign-in caches). Prefer `PPCS_ACCESS_TOKEN` to `-AccessToken` so a token stays out of shell history.
- **Secrets are not recorded.** The secret scans in flows and agent topics report that a key, token or password-like value exists, never the value.
- **The output folder contains tenant data** such as user names, environment names and agent names. Store and share it accordingly, or run with `-Redact` for a copy that is safer to share (see [Sharing a report safely](#sharing-a-report-safely)). `.gitignore` excludes `PPCS-Review-*/` so a run is not committed by accident.
- **Spreadsheet safety.** CSV cells that start with `=`, `+`, `-` or `@` are prefixed with an apostrophe so a maker-chosen name cannot run as a formula, and the HTML report encodes all names.
- **Network.** The script contacts only Microsoft endpoints: `login.microsoftonline.com`, the Power Platform and BAP APIs, Microsoft Graph, and your Dataverse environment URLs. With `-UseAdminModules`, the MSCommerce and MicrosoftTeams modules also contact their own Microsoft services when they sign in and read.

### Sharing a report safely

By default the output folder names real users, environments, agents and URLs, so treat all of it as confidential. To share a copy with a vendor, in a support case or in a blog post, run with `-Redact` (and, if you want to un-redact later, `-RedactionMapPath` with a file **outside** the output folder):

```powershell
.\Invoke-PPCSReview.ps1 -Redact -RedactionMapPath D:\private\redaction-map.csv
```

- **What is replaced.** Every value gets the same pseudonym in every file (`report.html`, all CSV files, `findings.json`, `run-summary.json`, `api-log.csv`, `usage-*.csv` and `evidence\*.csv`): environments become `Environment 001`, agents `Agent 001`, apps `App 001`, flows `Flow 001`, Power Pages sites `Site 001`, data policies, Copilot Credits spending policies and Teams policies `Policy 001`, environment groups `Environment group 001`, security groups `Security group 001`, Dataverse teams `Team 001`, business units `Business unit 001`, and people `User 001` (or `user001@redacted.example` for an account). The customer name, tenant ID and domain, the run-by user, Dataverse organization URLs, SharePoint and Power Pages URLs, IP ranges and every GUID (including request IDs) are replaced too. Microsoft Learn links and the report's product text stay as they are.
- **How it works.** The checks, scores, counts, rankings and charts run on the real values and only the output is redacted, so a redacted report reads exactly like the original. The script collects the names it saw (inventory, owner lookup, evidence tables) and replaces them as whole words, longest first and ignoring case, together with patterns for email addresses, GUIDs and tenant, Dataverse, SharePoint and Power Pages hosts. Pseudonyms are numbered in sorted order within each kind and are not derived from the real value, so they cannot be reversed without the map.
- **What it leaves alone.** A name that is an ordinary word, such as an environment named `Production` or an agent named `Test` (or a word the report's own text uses), is not replaced, because replacing it everywhere would garble the report and it identifies no one. The same goes for a host with no dot that is an ordinary word, such as the placeholder host `dataverse` in an agent HTTP request. Names shorter than three characters are not replaced either. Redaction is best effort: text that names something the script did not collect (for example the name of an agent topic inside an error message) can survive, so review the files before you share them.
- **Check after writing.** The script scans every text file in the output folder for a registered value or for any email address, GUID or tenant host that is left. It prints `Redaction check: passed`, or warns, lists the files (never the values) and records a limitation in the report and `run-summary.json`. The report cover and footer say the output is redacted, and `run-summary.json` has `"Redacted": true`.
- **The map.** `-RedactionMapPath` writes a CSV (`Pseudonym`, `Original`, `Kind`) so you can look up the real value behind a pseudonym, for example a request ID for a support case. It holds the real names: keep it private. The script refuses a path inside the output folder and warns each time it writes the file. No map is written unless you supply the parameter.
- **Baselines.** Findings are matched on check ID and title, and some titles contain names, so do not use a redacted run as `-BaselinePath` for a later unredacted run: its pseudonyms will not match and the comparison will list those findings as new and no longer reported. A redacted run can use an unredacted baseline; the comparison is built on the real names and the section is redacted like the rest.

## Troubleshooting

Start with **Appendix > Data collection health** in the report, or `api-log.csv`. Failed calls are grouped by service and cause with a suggested fix.

| Symptom | Likely cause | What to do |
|---|---|---|
| `.\Invoke-PPCSReview.ps1` is not recognized, or the file cannot be found | PowerShell is in the wrong folder, or the ZIP was not extracted | Follow [Quick start, step 2](#2-download-and-open-the-script-folder). Use `Get-Item .\Invoke-PPCSReview.ps1` to confirm the file is in the current folder. |
| The script is not digitally signed, or running scripts is disabled | Windows blocked the downloaded file, or execution policy prevents scripts | Follow [Quick start, step 3](#3-allow-the-downloaded-script-to-run-if-needed). Organization-managed policy needs an administrator-approved solution. |
| Device code sign-in is blocked by Conditional Access | Your organization does not allow this sign-in method | Ask your administrator for an approved method. If approved, install `Az.Accounts`, connect to the intended tenant with `Connect-AzAccount -Tenant "contoso.onmicrosoft.com"` and run with `-AuthMethod Az`. |
| Many Not verified findings from `api.powerplatform.com` (401 or 403) | The signed-in user lacks the Power Platform Administrator role, or a service principal was used | Sign in as a user with the role. Service principals are not supported by the inventory API. |
| Not verified findings from `graph.microsoft.com` (403) | Missing directory read rights or consent for the sign-in client | Use a user with Global Reader, grant consent, supply your own `-ClientId`, or use `-AuthMethod Az`. Use `-SkipEntra` to skip. |
| Not verified Microsoft 365 Copilot findings (403, or 404 for the agent catalog) | The sign-in client has no consent for the Copilot permissions (`CopilotPolicySettings.Read`, `CopilotSettings-LimitedMode.Read`, `PeopleSettings.Read.All`, `CopilotCostManagement-*`, `CopilotPackages.Read.All`, `LicenseAssignment.Read.All`), the role cannot read them, or the agent catalog needs a Microsoft Agent 365 license | Supply your own public-client `-ClientId` with those delegated permissions consented (see [Access required](#access-required)), use a role such as AI Administrator or Global Reader, or leave these checks out with `-SkipM365Copilot`. |
| Not verified self-service purchase or Teams Copilot policy findings with `-UseAdminModules` | The `MSCommerce` or `MicrosoftTeams` module is not installed, the sign-in failed, MSCommerce is not running on Windows, or the Teams module is signed in to another tenant | Install the module yourself (`Install-Module -Name MSCommerce -Scope CurrentUser` or `Install-Module -Name MicrosoftTeams -Scope CurrentUser`), sign in to the tenant under review and run again with `-UseAdminModules`. |
| Not verified findings for a Dataverse environment (401 or 403) | The user has no security role in that environment | Add the user (for example as System Administrator), or lower `-MaxDataverseEnvironments`. |
| The report says no environment reported a Dataverse URL and the Dataverse checks did not run | Neither the environment management API nor the BAP environment list returned a URL: the sign-in cannot read them, `-SkipLegacyApis` was used, or no environment has a Dataverse database | Sign in as a Power Platform Administrator and run without `-SkipLegacyApis`. Look at the `EnvironmentManagement` and `BAP: environments` rows in `api-log.csv`. |
| 404 from a Power Platform API endpoint | A preview endpoint is not available in this tenant or region yet | Verify the item manually. |
| 429 (throttled) | Too many calls | Re-run later or lower the scan caps. |
| "Not rated" or "Provisional" | Fewer than 10 scored checks, or 25% or more not verified | Fix the access problems listed in the appendix and run again. |
| Device code sign-in times out | The code was not entered in time | Re-run and complete sign-in sooner. |
| Large responses fail on Windows PowerShell 5.1 | Known limitation of 5.1 | Use PowerShell 7 or later. |
| `Redaction check` warns that values survived | The script found a registered name, or an email, GUID or tenant host, that was not replaced (for example text split by markup, or a name the script did not collect) | Open the files the warning lists, edit them by hand and scan again before you share the folder. The report and `run-summary.json` list the files in a limitation. |
| `-RedactionMapPath` is refused | The path is inside the output folder, is a folder, or `-Redact` is missing | Give a file path outside the output folder (the map holds the real names) and add `-Redact`. |

## Repository contents

| Path | Purpose |
|---|---|
| `Invoke-PPCSReview.ps1` | The review script. It includes a compressed copy of the checklist (the `EMBEDDED CHECKLIST` block), used when no CSV is found next to it. |
| `PPCS-Checklist.csv` | The 167 framework checklist items the script reads for its manual-checks list, coverage and default severities. Generated from the framework document. A CSV next to the script overrides the built-in copy. |
| `PowerPlatform_CopilotStudio_Security_Review_v2.docx`, `.pptx` | The assessment framework the checks and scoring follow. The `.docx` is the source of `PPCS-Checklist.csv`. |
| `README.md` | This file. |
| `CHANGELOG.md` | What changed in each version. |
| `CONTRIBUTING.md` | Conventions for changing the script, adding a check and keeping this reference current. |
| `tools/Test-ReadmeCoverage.ps1` | Checks that every finding in the script appears in this README. |
| `tools/Export-Checklist.ps1` | Rebuilds `PPCS-Checklist.csv` and the script's built-in checklist copy from the framework document. |
| `tools/Test-Checklist.ps1` | Checks that `PPCS-Checklist.csv` is present, matches the framework document, equals the script's built-in copy and covers every check ID the script reports. |
| `.github/workflows/validate.yml` | Runs the parse, lint, README coverage and checklist checks on every push and pull request. |
| `docs/exceptions-template.csv` | A starting point for the exceptions file passed with `-ExceptionsPath`. |
| `.gitignore`, `.gitattributes` | Exclude run folders; keep the script's and the checklist's encoding and line endings intact. |

## Related tools

- [Agent Governance Navigator](https://akadrno.github.io/agent-governance-navigator-site/) by GitHub user [akadrno](https://github.com/akadrno): an independent web tool that helps you choose the Microsoft tools, admin centers and products to govern, secure and manage your agents. Use it alongside this review to plan fixes for the Copilot Studio and agent findings.

It is linked from the report (About dialog, roadmap, agent risk register and appendix) and from here, nothing more. It is a separate third-party project with no license published in its repository, so none of its content or code is copied or bundled here, and the script never contacts it: the report only contains a link. It is not affiliated with this repository and is not an official Microsoft product.

## Contributing, license and contact

See [CONTRIBUTING.md](CONTRIBUTING.md) before changing the script: it must stay UTF-8 with a byte order mark, CRLF line endings and ASCII-only text so it parses in both PowerShell 7 and Windows PowerShell 5.1.

No open-source license is attached to this repository yet. The disclaimer at the top of the script applies.

Questions or feedback: Russ Rimmerman, Cloud Solution Architect, [russ.rimmerman@microsoft.com](mailto:russ.rimmerman@microsoft.com), [linkedin.com/in/russrimm](https://www.linkedin.com/in/russrimm).
