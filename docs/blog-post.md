# See where your Power Platform governance stands, what to fix first, and how it changes over time

*This post is about PowerPlatformGOVerview version 2.3.0, updated on 16 December 2026. The [CHANGELOG](../CHANGELOG.md) lists every change. The [README](../README.md) has the full parameter list, the permissions each check needs and a reading guide.*

> **Not an official Microsoft product.** `Invoke-PPCSReview.ps1` is a personal project. I'm Russ Rimmerman (Principal Microsoft Cloud Solution Architect), and Microsoft doesn't support the script. Please test it before you rely on it, and read the disclaimer in the [README](../README.md).

Most Power Platform governance conversations I have start with the same questions. How many environments do we have, and which ones are managed? Which Copilot Studio agents can people reach without signing in? Who holds System Administrator in Dataverse? Where are our Copilot Credits going? Are we better off than we were last quarter?

The answers live in a lot of places: the Power Platform admin center, Microsoft Entra ID, Microsoft Graph, Dataverse in every environment, the licensing and credit reports. Nobody wants to click through all of them before every customer review, and I don't either.

`Invoke-PPCSReview.ps1` reads them for you. It's one read-only PowerShell 7 script that signs in as you, reads the tenant and writes a report that says what to fix first, why, and who should do it. It also writes CSV and JSON files for everything behind the report. It never changes a setting. There are <!--n:checks-->185<!--/n--> automated checks in <!--n:areas-->18<!--/n--> areas. They map to the numbered items in the assessment framework that ships with the repository: 102 of its <!--n:items-->167<!--/n--> items have at least one automated finding (104 with `-UseAdminModules`), and the rest appear as manual checks so nothing is silently skipped.

If you'd rather look before you run anything, the [screenshot walkthrough](https://russrimm.github.io/PowerPlatformGOVerview/) goes through a whole run page by page, and the [interactive sample report](https://russrimm.github.io/PowerPlatformGOVerview/sample-report/report.html) is the real report for a made-up tenant. Every name and number in both is invented.

## Run it

You need a user account with the Power Platform Administrator role. Activate it first if your organization uses Privileged Identity Management. (For a scheduled run, an application can sign in instead; see [Scheduled runs and pipelines](#scheduled-runs-and-pipelines).) Whatever the account can't read is reported as Not verified, never as a pass.

First, install PowerShell 7 once. It installs next to Windows PowerShell and replaces nothing. On Windows Server 2022 or earlier winget isn't available, so use the MSI package from [Microsoft's install page](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-windows) instead.

```powershell
winget install --id Microsoft.PowerShell --source winget
```

Open PowerShell 7 from the Start menu (it's the `pwsh` command), then download the script and unblock it.

```powershell
Invoke-WebRequest https://github.com/russrimm/PowerPlatformGOVerview/archive/refs/heads/main.zip -OutFile GOVerview.zip
Expand-Archive GOVerview.zip .
Set-Location .\PowerPlatformGOVerview-main
Unblock-File -LiteralPath .\Invoke-PPCSReview.ps1
```

Read the script before you run it. Then run it and sign in.

```powershell
.\Invoke-PPCSReview.ps1 -TenantId contoso.onmicrosoft.com -OutputPath .\contoso-review -OpenReport
```

Replace `contoso.onmicrosoft.com` with your tenant's domain or tenant ID. The script shows a short Microsoft sign-in step with an address and a one-time code. Open the address, enter the code, and sign in as an administrator of the tenant you want to review. Check the account and tenant it reports once you're signed in. If you want a much shorter first look, add `-Profile Quick`. I would recommend that for a first run, because a small tenant takes minutes but a big one takes a fair bit longer.

## What to look at first

When the run finishes, the console prints a RESULT block. Its first word says how far to trust the run: `OK`, `INCOMPLETE`, `FAILED` or `NOT RELIABLE`.

![The end of a run in a dark terminal: the INCOMPLETE result with the most urgent gaps and what could not be verified, grouped by cause](assets/screens/console-3-result.png)

Then open `report.html`, which opens on the Summary. If anything says Not verified, go to Appendix > Getting more coverage before you trust a clean-looking page. Not verified means the script couldn't read the data. It doesn't mean the control passed. Leaders can skip all of that and take `executive-overview.html`, which prints on one or two pages.

## The report answers first

The Summary opens with one sentence that says how the tenant is doing, for example `Critical risk: 8 urgent fixes cannot wait, 3 of them are quick wins.` Under it are three columns: how are we doing, what do I do first, and who does it. There's a door for each role (leadership, security, platform admin, compliance, cost), and each door links to the pages that answer that person's question.

![The Summary of the sample report: Critical risk with 15 urgent fixes, the maturity band at 62 percent (Developing, up 4 points), a note that the run is Incomplete, and the columns how are we doing, what do I do and who does it](sample-report/report-summary.png)

Two parts are new in 2.3.0. Dates that matter lists Microsoft's dated changes, such as the deprecation of unmanaged developer environments, with the Microsoft Learn page, the day it was checked and how many of your own environments each date hits. Microsoft dates can move, so confirm one on the linked page before you plan around it. Decisions for you lists optional settings that each customer decides on, like Managed Environments, as adopted, not adopted, to review or not read. They're information only. None of them is a gap or changes the score.

Below the Summary, Start here lists the framework's 14 highest-value checks plus two usage rows, and the 30/60/90-day roadmap groups the open items into Contain, Standardize, Automate and measure, and Optimize.

The rest of the report is one section per page. The top navigation has five groups: Brief, Plan, Explore, Evidence and Method. The Next topic and Previous topic buttons walk you through them in that order, and every section and finding has an address you can bookmark or send to someone. There's a dark theme, a layout for a phone and a print layout. The file is self-contained, so it opens from disk without a network. Ctrl+F searches every page in Edge and Chrome, and every finding has Copy link and Copy as ticket buttons. The ticket is plain text built in your browser from what's already on the page, and it's never sent anywhere.

## Three new pages

Estate, People and access, and Spend and capacity are new, and the Agents and Environments pages say more than they did. These pages are informational: they add no finding and change no score or exit code. Anything the script couldn't read says Not read, never 0.

- Estate counts the apps, flows, agents and Power Pages sites, their makers and the connectors they use (`makers.csv`, `asset-register.csv` and `connector-usage.csv` hold the full lists).
- People and access shows who can administer or change production: directly, through a team, as a standing or PIM eligible Microsoft Entra role, or as an application (`privileged-access.csv`).
- Spend and capacity shows whether you're close to running out of capacity or credits, where the credit consumption comes from and which Copilot seats sit idle. It uses credits and capacity units only, because the script reads no prices.
- The Agents page now says how each agent is built and shared, and the Environments page says who made each environment and how it's kept.

## Data policies on one page

The Data policies page came with 2.2.0, and I left it out of the last version of this post. It lists every data policy and every advanced connector policy, where each one is assigned and what it sets. Advanced connector policies are the newer control: Microsoft Learn describes them as a strict allowlist that blocks every connector and action that isn't explicitly allowed. The page shows both kinds side by side.

![Data policies: the summary of 2 data policies, 2 advanced connector policies and 15 environments, 13 covered by a policy and 2 with none, and call-outs that explain what applies where](sample-report/report-policies.png)

Pick an environment and you see every policy that applies to it and the combined effect, worked out the way Learn documents it: a connector that any applicable policy blocks is blocked. An environment-by-policy matrix and a connector-by-policy matrix show where policies overlap and which connectors they treat differently. One thing it can't read is ACP-only mode, the advanced connector policy setting that makes data policies stop applying in that scope. So the page says where an advanced connector policy applies and asks you to confirm the mode in the admin center.

## Evidence you can hand to someone

Evidence tables under a finding now show the owner's display name instead of an account ID. The names come from the Microsoft Graph lookup the script already makes for orphaned assets, so there's no new permission. In the evidence CSV files the account ID is in a new `OwnerId` column.

Every run also writes a Word report and a PowerPoint deck with speaker notes (`report.docx` and `report.pptx`). The script builds them itself, so you don't need Office installed. `-Format` picks which documents to write, for example `-Format Html,Docx`, and the CSV and JSON files are always written. PDF files of the report, the executive overview and the drift report are opt-in (`-Format All,Pdf`): an installed Edge or Chrome prints them, which also works in a scheduled run. For leaders there's `executive-overview.html`: the verdict, how many fixes are urgent or high risk, who has to act and the decisions that are still open, on one or two printed pages. The hand-off files are still there too: `owner-outreach.csv` for who to notify, and `workitems-azure-devops.csv` and `workitems-jira.csv` for the open gaps. If a customer accepts a gap on purpose, `-ExceptionsPath` records it with a reason, an owner and an expiry date, and it leaves the score but stays visible until it expires.

## What changed since the last run

Point-in-time reviews go stale, so at the end of each run the script looks next to the output folder for earlier runs of the same tenant. If it finds some, it writes `drift-report.html` with the trend, the controls that got worse or better, and the configuration changes. You don't need a baseline parameter. Keep each run in its own folder next to the others and the history builds itself. `-HistoryPath`, `-MaxHistoryRuns` (the default is 24) and `-SkipDrift` control it.

## Scan everything, and say so when it can't

Every environment is scanned by default. The four environment limits used to default to 10, 200, 100 and 25, and they now default to `0`, which means no limit. A large tenant takes longer, and the README has a table with the call counts. If you set a limit and it cuts a scan short, the console, every affected finding, the reports and `run-summary.json` all say so, for example `Showing 10 of 84 environments`. A limit is a gap in coverage, not a gap in the tenant, so it never changes an exit code.

The run also ends with the Not verified findings grouped by cause, the group that would add the most coverage first, with one thing to do for each. That's the Getting more coverage list.

![The Appendix sections Scan coverage and Getting more coverage: a table of each step with a scan limit and what it covered, then the Not verified findings grouped by cause with what to do](assets/screens/report-appendix-coverage.png)

When a call fails, the finding and `api-log.csv` now show the service's own error, including the missing permission when the service names one. Finding 18.6 (credit consumption by agent) used to be able to end in an HTTP 403 with no explanation. When the older call is refused, the script now requests the Copilot Credit usage report once. Microsoft Learn documents that report API as a preview. `-SkipCreditReport` turns it off. Long steps also say what they're doing now: the Advisor step prints its progress, and a long per-environment step prints a line every 15 seconds, so a large tenant doesn't look hung.

## Scheduled runs and pipelines

By default the script exits with 0 whatever it finds, so a pipeline couldn't tell a clean tenant from one with Critical gaps. `-FailOn` fixes that. This example starts it the way a pipeline should, with `pwsh -File`, so the exit code reaches the caller.

```powershell
pwsh -NoProfile -File .\Invoke-PPCSReview.ps1 -AuthMethod Az -TenantId contoso.onmicrosoft.com -Format Html -OutputPath .\out -FailOn High
if ($LASTEXITCODE -eq 2) { 'Open gaps: see .\out\report.html' }
```

Exit code 0 means the review finished and, with `-FailOn`, no open gap reached the level. Code 1 means it stopped with an error. Code 2 means it found an open gap at that severity or higher. Code 3 means it found no gap but couldn't rate the tenant, so "no gaps" would mean nothing. A failed gate names the five most urgent gaps and writes error annotations for GitHub Actions and Azure DevOps.

![The last lines of a run started with -FailOn High: the FILES block, then a red Gate line that says FAILED with the number of open gaps and Exit code 2, and the first five gaps](assets/screens/console-4-files-and-gate.png)

The sign-in changes only in who signs in. A pipeline can't enter a device code, so it can sign in as an application, with a certificate or a client secret that it takes from an environment variable (`-AuthMethod Certificate` or `-AuthMethod ClientSecret`, with `-TenantId` and `-ClientId`), or it can use an `Az.Accounts` session that's already signed in (`-AuthMethod Az`). An application reads only what it was given: a Power Platform role, Microsoft Graph application permissions and a Dataverse application user. Whatever it can't read is Not verified with the cause, and a few settings that only the legacy API offers stay Not verified because reading them would need a registration that isn't read-only. I've only tested this against a mocked tenant so far, so run it once by hand before you schedule it. [Unattended sign-in as an application](service-principal.md) has the setup and the limits. For a very large tenant there's also an opt-in checkpoint. `-CheckpointPath` saves the results after every step, and `-ResumeFrom` skips the finished steps and carries on after an interruption. The checkpoint holds real tenant names even with `-Redact`, so keep it private.

## Microsoft 365 Copilot and Dataverse checks

Governance now includes Copilot settings that sit outside the Power Platform admin center: the Copilot Cloud Policy settings, limited mode in Teams meetings, enhanced personalization, the Copilot Credits spending policies that grant access to Copilot Cowork (generally available, according to [Microsoft Learn](https://learn.microsoft.com/en-us/copilot/cowork/cowork-admin-governance)), the Microsoft 365 agent catalog and its pending requests, and the Copilot licenses. Most are informational, because how far to adopt a Copilot feature is each customer's decision. They need Copilot-specific Microsoft Graph permissions that the default sign-in client may not have, and several of these endpoints are Microsoft Graph beta, which Microsoft can change. When a source can't be read, the finding says Not verified instead of guessing. `-SkipM365Copilot` turns them off.

On the Dataverse side, the checks now count teams and the roles they hold, so a default team or a team with guest members that holds an administrator role shows up. I also compared the existing checks with current Microsoft Learn guidance and added ten more, for example environments that no data policy covers and flows or agents that call `http://` addresses.

## Share it without sharing the tenant

Add `-Redact` and names, accounts, IDs and URLs are replaced with consistent pseudonyms such as `Environment 001`, `Agent 001` and `user001@redacted.example`, in every file the run writes. Scores, counts and charts don't change. The script then scans the output folder for anything it registered that survived. Redaction is best effort, so please read the files before you share them. If you want to un-redact later, `-RedactionMapPath` writes a private map, and it has to be outside the output folder.

## Security

`SECURITY.md` says how to report a vulnerability. The script attaches an access token only to https requests to the Power Platform, BAP, Graph and Dataverse hosts it expects, and it follows a paging link only on the same host. Every HTML page carries a Content-Security-Policy. Agent topic and flow evidence records only a host and port, never a credential inside a URL. [docs/security.md](security.md) records a review of 2.2.0 that read the code and ran tests with made-up hostile data. It doesn't cover later versions, so the changes since then rely on the tests that run in CI.

## Why PowerShell 7 is now required

This is the one breaking change, so I'll be direct about it. Windows PowerShell 5.1 is no longer supported. If you start the script there, it ends at once with exit code 1 and a message that gives the install command. I made the change for three reasons. Windows PowerShell 5.1 gets servicing with Windows and no new features, while Microsoft supports PowerShell 7.6 (long-term servicing) until 14 November 2028. It also cost the script real defects: response headers were lost, so `Retry-After` and request IDs were ignored, JSON arrays came back as one object, some large inventory responses failed, and the report and Dataverse steps ran two to three times slower. And it took about five of the nine minutes of every CI run.

PowerShell 7 installs next to Windows PowerShell, so nothing else on the machine changes. If a scheduled task or pipeline step starts `powershell.exe`, change it to `pwsh`. Nothing else changes: the parameters, checks, findings, scores, files and exit codes are the same. I would recommend the current long-term servicing release, PowerShell 7.6. Microsoft's [support lifecycle](https://learn.microsoft.com/en-us/powershell/scripting/install/powershell-support-lifecycle) page lists 10 November 2026 as the end of support for 7.4 and 7.5, and that date has passed, so I'd skip those.

## Try it

So ultimately my advice is pretty simple - start with `-Profile Quick` on a tenant you own, read the Summary, and run it again next month so the drift report appears. If you want a second opinion, contact your Microsoft Customer Success Account Manager (CSAM) to schedule a review of the findings with a Microsoft Cloud Solution Architect (CSA).

The repository is [russrimm/PowerPlatformGOVerview](https://github.com/russrimm/PowerPlatformGOVerview). The [README](../README.md) has the full parameter list and the permissions each check needs, [docs/checks.md](checks.md) describes every check, and a [one-row-per-check table](check-reference.md) has the recommended setting and a Learn link. If something goes wrong or you have an idea, please open an [issue](https://github.com/russrimm/PowerPlatformGOVerview/issues/new/choose). For a failed first run, use the first-run problem form and attach an `api-log.csv` made with `-Redact`. Please let me know if you have any questions on this.

*The tests run the real script against a mocked tenant with made-up answers. They show how the script reads those answers, not what your tenant returns, and the Microsoft 365 Copilot checks haven't been run against a live tenant yet. Check the results against your own tenant before acting on them.*
