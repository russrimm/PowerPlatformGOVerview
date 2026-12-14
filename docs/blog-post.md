# See where your Power Platform governance stands, and how it changes over time

*A walkthrough of what PowerPlatformGOVerview version 2.2.0 added (see the [CHANGELOG](../CHANGELOG.md)). Later versions change the report's design and the console; the [README](../README.md) has the current overview, a quick start and a reading guide.*

> **Not an official Microsoft product.** `Invoke-PPCSReview.ps1` is a personal project by Russ Rimmerman (Principal Microsoft Cloud Solution Architect). It is not supported by Microsoft. Test it before you rely on it, and see the disclaimer in the [README](../README.md).

Most Power Platform governance conversations start with the same questions. How many environments do we have, and which ones are managed? Which Copilot Studio agents are reachable without sign-in? Who holds System Administrator in Dataverse? Are we better off than we were last quarter?

`Invoke-PPCSReview.ps1` answers them with one read-only PowerShell script. It signs in as you, reads the tenant, and writes a self-contained HTML report plus CSV and JSON exports. It never changes a setting. The checks map to the numbered items in the assessment framework that ships with the repository: 102 of its <!--n:items-->167<!--/n--> items have at least one automated finding (104 with `-UseAdminModules`), and the rest appear as manual checks so nothing is silently skipped.

This post covers what changed most recently, and why.

## A page for leadership: the executive overview

The full report is built for the people who fix things. Leaders need two answers: how risky is the tenant, and how much of the work is urgent?

Every run now writes `executive-overview.html`. It shows:

- **The overall risk level**: Critical, High, Moderate, Low, or Not rated. The level is the worst open gap. Critical means an urgent control fails. High means an urgent control is only partly met or a high-risk control fails. Moderate and Low follow the same logic one step down.
- **How many recommended fixes are urgent (Critical severity) or high risk (High severity)**, with their share of all fixes. Findings that share a root cause count once, as they do in Fix these first.
- **Who has to act and how much work it is**: the urgent and high-risk fixes split by suggested owner role and effort, plus the 30/60/90-day plan counts.
- **The most important fixes**, each linked to its finding in the full report.

The level and counts are also in `run-summary.json`, so you can feed them into your own dashboards.

## Drift: what changed since last time

Point-in-time reviews go stale. The new drift report shows movement.

At the end of each run the script looks in the folder that contains the output folder (or in `-HistoryPath`) for earlier runs of the same tenant. When it finds one or more, it writes `drift-report.html`, `drift-history.csv` and `drift-changes.csv`. You do not need a baseline parameter. Keep each run in its own `PPCS-Review-<timestamp>` folder next to the others and the history builds itself.

The report covers:

- **Trends**: maturity score, risk level and recommended fixes for every run, as charts and a table.
- **Controls that drifted**: controls that got worse, improved, were resolved or changed value.
- **Controls that keep drifting**: controls that were fixed and slipped back. These usually need an owner or automation, not another one-off change.
- **Configuration changes**: changes to the tenant settings snapshot, data policies, admin role members, Conditional Access policies, cross-tenant connections, environment groups, environment settings, Dataverse security settings, guest access, sharing limits and solution checker enforcement.
- **Environments and agents** that were added, removed or changed.
- **Coverage changes**: if a control could not be read in one run, that is reported as a coverage change, not as drift.

Three switches control it: `-HistoryPath`, `-MaxHistoryRuns` (default 24) and `-SkipDrift`. Runs of another tenant, runs made with `-Redact`, runs dated after the current one and unreadable folders are left out and listed. Earlier runs are only read.

```powershell
# Use history from another folder and keep the 12 most recent runs
.\Invoke-PPCSReview.ps1 -HistoryPath D:\Reviews\Contoso -MaxHistoryRuns 12

# No history lookup and no drift report (the executive overview is still written)
.\Invoke-PPCSReview.ps1 -SkipDrift
```

## Microsoft 365 Copilot and Cowork checks

Governance now includes the Copilot settings that sit outside the Power Platform admin center. The new checks read:

- Copilot Cloud Policy settings (web search, image generation, the open file, Copilot Chat pinning, Admin Copilot)
- Limited mode in Teams meetings and enhanced personalization (memory)
- The Copilot Credits spending policies that grant access to Copilot Cowork: who can use it, limits, alerts and the credit balance
- The Microsoft 365 agent catalog and its pending requests
- Copilot licenses

Most of these are informational, because how far to adopt Copilot features is each customer's decision. They need Copilot-specific Microsoft Graph permissions that the default sign-in client may not have, so each data source reports Not verified instead of guessing when it cannot be read. `-SkipM365Copilot` turns them off. Two opt-in admin modules (`-UseAdminModules`) add self-service purchase through MSCommerce and the Teams Copilot policies through MicrosoftTeams. The script uses a module that is already installed. It never installs one.

## Deeper Dataverse governance

Dataverse checks now look at how access is actually granted:

- **Teams**: teams per environment by type, member counts, and teams that hold administrator or build roles, including a default team or a team with guest members that holds one.
- **Administrator and maker counts include teams**, so they can rate higher than before.
- Business unit structure, column security, audit retention, transcript deletion jobs, agent author roles, application users, service endpoints and webhooks, environment variables that may hold secrets, and solutions that use the default publisher.

## From findings to fixes

- **Suggested owner and effort** on every finding, with a new Microsoft 365 / AI admin role for the Copilot items.
- **Hand-off files**: `owner-outreach.csv` (who to notify and what is at risk) plus `workitems-azure-devops.csv` and `workitems-jira.csv` you can import into a tracker.
- **Accepted risks** (`-ExceptionsPath`): record a gap the customer accepted on purpose, with a reason, owner and expiry date. It leaves the score but stays visible until it expires.

## Share the report without sharing the tenant

Add `-Redact` and names, accounts, IDs and URLs are replaced with consistent pseudonyms (`Environment 001`, `Agent 001`, `user001@redacted.example`). Scores, counts and charts are unchanged. The executive overview and drift report are redacted too, and the script scans the output folder afterward for anything it registered. Use `-RedactionMapPath` (outside the output folder) if you want to un-redact later.

## Try it

1. Download `Invoke-PPCSReview.ps1`. It needs PowerShell 7 or later (`pwsh`); Windows PowerShell 5.1 is not supported.
2. Sign in with a user account that has the Power Platform Administrator role.
3. Run it:

   ```powershell
   .\Invoke-PPCSReview.ps1 -OpenReport
   ```

4. Read the executive overview first, then Start here and the 30/60/90-day roadmap in the full report.
5. Run it again next month. The drift report appears on its own.
6. Want a second opinion? Contact your Microsoft Customer Success Account Manager (CSAM) to schedule a review of the findings with a Microsoft Cloud Solution Architect (CSA). The report's About dialog says the same.

The [README](../README.md) has the full parameter list and the permissions each check needs, and [docs/checks.md](checks.md) describes every check, with a [one-row-per-check table with the recommended setting and a Learn link](check-reference.md). A [sample report](sample-report/README.md) from a made-up tenant shows the full report: download `report.html` from that folder and open it in a browser.

*The drift and executive pages were validated against a mock tenant on PowerShell 7, not yet against a live tenant. Check the results against your own tenant before acting on them.*
