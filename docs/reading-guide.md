# Reading guide: which page answers which question

Part of [PowerPlatformGOVerview](../README.md). Pick your role. Each section says what to open first, then which page of `report.html` or which file in the run folder answers which question. Everything is in the folder one run writes (see [Output files](../README.md#output-files)); words are explained in the [glossary](glossary.md). To act on the results, see [After the run](after-the-run.md).

`report.html` has five groups of pages: **Brief** (Summary, Since last run), **Plan** (Start here, Roadmap, Accepted risks), **Explore** (Scorecard, Estate, Environments, Agents, Data policies, People and access, Spend and capacity, Usage), **Evidence** (All findings, Manual checks) and **Method** (Appendix, which holds Terms and numbers). Since last run needs `-BaselinePath`, Accepted risks needs `-ExceptionsPath`, and a page that has nothing to show for your tenant is left out.

The **Summary** has a door for each of the roles below (**Start with your question**). A door lists up to five pages in a fixed order, and leaves out a page this run does not have; the lists below show what each door holds when every page exists. Service desk and Architect sit under **More**. [What the Summary shows](../README.md#the-summary).

To find your way in `report.html`: **Ctrl+F** searches every page in Edge and Chrome (another browser searches only the open page, so use the search box on **All findings**), `/` goes to the search box of the page you are on, the header has **Print this page** and **Print everything**, and every finding has **Copy link** and **Copy as ticket**. [Reading the report](../README.md#reading-the-report) has the details.

Before you rely on any page, check how complete the picture is: the RESULT block at the end of the run, the note under the verdict on the **Summary** (Incomplete, Not reliable or Failed when the run is not OK), **Scope and confidence** on the Summary and **Appendix > Getting more coverage**. **Not verified** and **Not read** mean the data could not be read, never that a control passed or that a number is 0. A run that signed in as an application (the console and the cover say `application <client ID>`) reads only what that application was given, so expect more Not verified: **Appendix > Getting more coverage** names what to set up, and the Limitations say what an app-only run is expected to miss ([Unattended sign-in as an application](service-principal.md)).

## CIO, IT director or sponsor

Open first: `executive-overview.html` (a short document that prints on one or two pages) or the first slides of `report.pptx`, then the **Summary**: its door lists Decisions for you, Dates that matter, Since last run, Spend and capacity and Roadmap.

| Question | Where |
|---|---|
| How risky is our Power Platform and Copilot estate, and is it getting better? | The verdict and the maturity band with its change since the last run on the **Summary**; `executive-overview.html` (the verdict, urgent and high-risk fixes, who has to act, the first dates and open decisions, the trend); `drift-report.html` after the second run (it opens with a verdict on what changed) |
| Across all our customers or business units, which tenants are worst, which got better or worse, and whose review is stale or failed? | `portfolio.html` from `companions\Invoke-PPCSPortfolio.ps1`: one row per tenant, worst first, with the score, the change since the previous run, the risk level, the age of the run and links to its reports ([Reviewing many tenants](../README.md#reviewing-many-tenants), [portfolio.md](portfolio.md)). It names customers: keep it where only the right people can open it ([publishing.md](publishing.md)) |
| What do we have? | **Summary** (Key numbers: environments, agents, makers and more; open the list under a number to see the objects behind it, or use `key-number-objects.csv`) and **Estate** (makers, apps, flows, agents, sites, connectors) |
| Will we run out of capacity or credits, and are licenses used? | **Spend and capacity**; `capacity.csv`, `credit-consumption.csv`, `environment-entitlements.csv`, `licenses.csv`, `billing-policies.csv`. Credits and capacity units only: no prices. Idle Copilot seats come from the usage report, and say Not read when it could not be read |
| What decisions and deadlines are coming? | **Summary** (Decisions for you, Dates that matter); `decisions.csv`, `important-dates.csv` |
| Who can administer or change production? | **People and access**; `privileged-access.csv` |
| What should we fix first, and who does it? | **Summary** (What do I do, Who does it), **Roadmap** |
| Can I trust these numbers? | **Summary** (the run outcome note, Scope and confidence), **Appendix > Getting more coverage** |

Skip for now: everything else. Hand the executive overview or the deck to the people who decide.

## Security leadership and security operations (CISO, SecOps)

Open first: **Start here**, then **People and access**, **Agents** and **Data policies**. The Security door of the Summary lists Start here, Agents, People and access, Data policies and All findings.

| Question | Where |
|---|---|
| Who can administer or change production: directly, through a team, as a standing or PIM eligible Entra role, as an application or as a guest? | **People and access** (people with privileged access, guests, application users, standing Entra admin assignments, environments with more than 5 System Administrators, **Who holds what**); `privileged-access.csv`; findings 2.1, 2.2, 3.3, 5.4, 6.1, 6.2, 6.5 and 9.8. An account that is only PIM eligible has no name in what the review read, and people who hold Bot Contributor or Bot Author directly are counted by finding 9.8 but not named |
| Which agents, apps, flows and Power Pages sites can be reached without sign-in, by everyone, or from other tenants? | **Agents** (authentication, channels, sharing, multitenant access), **Start here**, findings in areas 7, 8 and 9 of **All findings**; `agent-risk-register.csv` |
| How is each agent built and shared: harness, orchestration, model, Entra Agent ID, creator, editors and viewers? | **Agents** (**How each agent is built and shared**); the columns at the end of `agent-risk-register.csv` (a field the inventory does not return says Not reported) |
| Can data leave through connectors, HTTP calls, knowledge sources or MCP? Does a data policy cover every environment? | **Data policies**, **Estate** (connectors and how the data policies classify them), findings in areas 4, 10 and 11; `data-policies.csv`, `data-policy-connectors.csv`, `environment-effective-policies.csv`, `connector-usage.csv` |
| Which environments are the riskiest, what does each hold and audit, who made it and how are its keys and backups kept? | **Environments** (the risk register, what each environment holds and audits, who created it and how it is kept); `environment-profile.csv` |
| Is identity protection adequate (MFA, Conditional Access, guests, cross-tenant connections)? | **Scorecard** area 5 (its score, biggest gap and owner), findings 5.1, 5.7 and 2.5; guests with a privileged role on **People and access** |
| Are there secrets, maker credentials or autonomous actions that can be abused? | **Agents** (signals), findings 8.3, 8.5, 9.7, 5.10 and 11.2 to 11.4 |
| What changed since the last run that I should look at? | `drift-report.html` (controls that got worse, tenant setting, data policy, admin role, environment and agent changes) |
| What risk have we accepted, and when does it expire? | **Accepted risks**; `accepted-risks.csv`; the expiry dates under **Dates that matter** on the Summary |
| Is the script safe to run? | [Is it safe to run this?](security.md#is-it-safe-to-run-this) |

Skip for now: Usage.

## Power Platform admin and Center of Excellence lead

Open first: the **Summary** (What do I do), then **Roadmap**, **Estate** and **Environments**. The door lists Roadmap, Estate, Environments, Data policies and Usage.

| Question | Where |
|---|---|
| What do I fix first, and how big is each job? | **Summary** (What do I do, Who does it), **Start here**, **Roadmap**; every finding names a suggested owner role and an effort level |
| Which of the tenants I look after need attention first, and did the reviews run? | `portfolio.html`, `portfolio.csv` and `portfolio.json` from `companions\Invoke-PPCSPortfolio.ps1`, ranked worst first (a failed, not rated or unreadable tenant is shown, never hidden); with `-ConfigPath` it also runs the reviews for a list of tenants, with a log and an exit code for each ([portfolio.md](portfolio.md#run-mode-reviewing-every-tenant-of-a-list)) |
| Which environments exist: type, creator, managed, group, security group, state? | **Environments**; `environment-profile.csv` |
| Who has System Administrator in each environment, and who else can build there? | **People and access** (Environments by System Administrators, Who holds what), **Environments**; `privileged-access.csv` |
| Who are the makers, what do they own, which assets have no owner? | **Estate**; `makers.csv`, `asset-register.csv`; `owner-outreach.csv` |
| Which connectors are used, and where do the data policies apply? | **Estate** (connectors), **Data policies**; `connector-usage.csv` |
| What is unused, orphaned, widely shared or heavily used? | **Usage**, **Estate** (flags); findings 5.8 (orphaned), 18.2 (widely shared), 18.3 and 18.10 (unused) |
| How do I hand the work to the people who fix it? | `workitems-azure-devops.csv`, `workitems-jira.csv`, `owner-outreach.csv`; **Copy as ticket** on a finding, or on a fix under **What do I do** on the Summary, for a single ticket (see [After the run](after-the-run.md)); to create, update and close the work items in Azure DevOps or Jira directly instead of importing the files, [Publish the findings to Azure DevOps or Jira](trackers.md) |
| Which team is Responsible and Accountable for each kind of agent work, and in which admin center or product is it done? | **Roadmap** and the **Summary** (Who does it) give a suggested owner role for each fix. For a RACI across your own teams, the independent [Agent Governance Navigator](https://akadrno.github.io/agent-governance-navigator-site/#/who) is a third-party web tool (not part of this script, not a Microsoft product; the report only links to it) |

Skip for now: Manual checks, until the first fixes are done.

## Compliance, privacy and audit

Open first: `checklist-coverage.csv`, **Manual checks** and **Accepted risks**. The door lists Accepted risks, Manual checks, Since last run, the Appendix (coverage and terms) and All findings.

| Question | Where |
|---|---|
| Can we evidence a control: what was read, when and how? | `findings.csv` and `findings.json` (value, detail, source, confidence), `evidence\*.csv`, `api-log.csv`, `run-summary.json`; [what each check does](checks.md) |
| Which framework items are automated, attempted but unavailable, or manual? | `checklist-coverage.csv`, **Manual checks** |
| Which exceptions exist, who owns them and when do they expire? | **Accepted risks**, `accepted-risks.csv`, finding 1.5; **Dates that matter** on the Summary |
| Who holds administrator, build or transcript access, and through which check was it read? | **People and access** (the **Check** column links each row to its finding, including who holds Power Platform Owner, Contributor or RBAC Administrator for the whole tenant); `privileged-access.csv` (it names people, so handle it as personal data); findings 2.1, 2.2, 3.3, 5.4, 6.1, 6.2 and 6.5 |
| Who can read conversation transcripts, and how long are audit data, transcripts and backups kept? | **People and access** (Bot Transcript Viewer rows); findings 6.4 (audit), 6.5 (transcripts and who can read them), 6.9 (backups) and 14.1 (conversation audit logging) in **All findings** |
| Which third parties can receive data (external connectors, public sites, MCP, webhooks)? | Findings 4.6, 8.6, 10.5, 11.5 and 16.6; **Estate** (connectors) |
| Is there a repeatable review trail? | Keep the dated run folders side by side: `drift-report.html`, `drift-history.csv`, `drift-changes.csv`, **Since last run** |
| Can I give an auditor a paper or PDF copy? | Run with `-Format Pdf` (opt-in; it needs Microsoft Edge, Google Chrome or Chromium installed on the computer that runs the script): `report.pdf` is the whole report as **Print everything** prints it (every page, each topic on its own sheet and starting with a line that names the customer, the short tenant ID, the run and the script version) and `executive-overview.pdf` is the short copy. Run with `-Redact` too when the copy leaves your organization. Without a browser, **Print everything** in `report.html` and choose Save as PDF in the print dialog of Edge or Chrome for a file; for a short copy, print `executive-overview.html` (one or two pages). See [PDF files](../README.md#pdf-files) |
| What are the limits of this review? | **Appendix** (Terms and numbers, Run parameters, Limitations, Data collection health), [What it does not check](../README.md#what-it-does-not-check) |

Skip for now: Roadmap.

## FinOps, licensing and procurement

Open first: **Spend and capacity**, then **Usage**. The Cost and licensing door lists Spend and capacity, Usage, Key numbers, Estate and Dates that matter.

| Question | Where |
|---|---|
| What capacity do we own and use (Database, File, Log, add-ons), and where do the totals come from? | **Spend and capacity** (Capacity); `capacity.csv`; finding 15.3 |
| Where do Copilot Credits go: which environment, product, feature, channel or model, billed or not billed? And how was last month funded? | **Spend and capacity** (Credits), **Usage**; `credit-consumption.csv` (the funding class rows too); findings 18.6, 18.7 and 15.2 (credits used by funding class) |
| Which environments are in overage, can draw on the shared credit pool or have no allocation? | **Spend and capacity** (Allocations by environment); `environment-entitlements.csv`; finding 15.2 |
| Which spending policies and billing policies exist, and which environments are on pay-as-you-go? | **Spend and capacity** (Credits and Billing policies); `billing-policies.csv`; finding 15.2 |
| Which licenses do we own and assign, and which Copilot seats are idle? | **Spend and capacity** (Licenses: purchased, assigned and not assigned; trial and next change when read; Seats assigned vs active, from the Microsoft 365 Copilot usage report); `licenses.csv`; finding 18.9 (the evidence lists the people with no activity, unless your tenant conceals user names in reports) |
| What can we reclaim? | **Spend and capacity** (storage the service says could be reclaimed, seats not assigned, assigned seats with no activity), **Usage** (not used lists), findings 18.3, 18.7, 18.9 and 18.10 |

The numbers are credits and capacity units. No source the review reads returns a price (the Copilot Cost Management API says it returns no currency, invoice, price or settlement amounts), so the report shows no currency; money is in your agreement, in Azure Cost Management (pay-as-you-go is billed in Azure) and in the billing pages of the Microsoft 365 admin center. Two things are not read: the storage use of single environments, and how much of each spending policy's limit has been used (no usage report is split by spending policy, so the page lists the limits and alerts and shows no estimate). Whether an assigned Copilot seat is used is read from the usage report when your sign-in may read it (`Reports.Read.All`; the page says Not read when not), and the idle seat count is a lower bound.

## Service desk and IT support

Open first: **Estate**, then **Data policies**. The door (under More on the Summary) lists Estate, Dates that matter, Environments, Data policies and All findings.

| Question | Where |
|---|---|
| Who owns this app, flow or agent, and who administers its environment? | **Estate** (search the asset); `asset-register.csv`, `makers.csv`; **People and access** for who administers the environment; the Owner column of the evidence under each finding |
| Why can a user not use a connector? Which connectors are blocked where? | **Data policies** (pick the environment); `environment-effective-policies.csv`, `data-policy-effective-connectors.csv` |
| Is the environment healthy, who made it and what is its security group? | **Environments** (the risk register and **Who created each environment and how it is kept**) |
| Is something being retired? | **Summary** (Dates that matter); `important-dates.csv` |

## Enterprise architect and integration owner

Open first: **Estate** (connectors), **Agents** and **Environments**. The door (under More on the Summary) lists Estate, Agents, Environments, Data policies and Scorecard.

| Question | Where |
|---|---|
| Which systems are integrated, and how (connectors, custom connectors, HTTP hosts, webhooks, service endpoints)? | **Estate** (connectors: tier with Deprecated and Preview marks, publisher, data policy class); `connector-usage.csv`; findings 4.6, 8.6, 9.7 and 11.7 |
| What is the environment strategy (types, groups, regions, security groups, release channel, key management)? | **Environments**, **Scorecard** area 3; `environment-profile.csv` |
| Which models, orchestration modes, harnesses, knowledge sources and tools do agents use, and which have their own Entra identity? | **Agents** (**How each agent is built and shared**, **Agents by model**); `agent-risk-register.csv`; findings 1.7 and 10.x, 11.x |
| What depends on deprecated or preview features? | Finding 17.6, the Deprecated and Preview marks on connectors under **Estate**, and the preview labels in [docs/checks.md](checks.md) |

## Makers and their managers

Open your rows in `owner-outreach.csv`: one row per asset owner with the assets at risk, the reasons and a recommended action. The finding it came from, with the Microsoft Learn pages, is in **All findings**. See [After the run](after-the-run.md#3-hand-the-fixes-to-their-owners).
