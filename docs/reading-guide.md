# Reading guide: which page answers which question

Part of [PowerPlatformGOVerview](../README.md). Pick your role. Each section says what to open first, then which page of `report.html` or which file in the run folder answers which question. Everything is in the folder one run writes (see [Output files](../README.md#output-files)); words are explained in the [glossary](glossary.md). To act on the results, see [After the run](after-the-run.md).

`report.html` has five groups of pages: **Brief** (Summary, Since last run), **Plan** (Start here, Roadmap, Accepted risks), **Explore** (Scorecard, Estate, Environments, Agents, Data policies, People and access, Spend and capacity, Usage), **Evidence** (All findings, Manual checks) and **Method** (Appendix). Since last run needs `-BaselinePath`, Accepted risks needs `-ExceptionsPath`, and a page that has nothing to show for your tenant is left out.

Before you rely on any page, check how complete the picture is: the RESULT block at the end of the run, **Summary** and **Appendix > Getting more coverage**. **Not verified** means the data could not be read, never that a control passed.

## CIO, IT director or sponsor

Open first: `executive-overview.html` (or the first slides of `report.pptx`), then **Summary**.

| Question | Where |
|---|---|
| How risky is our Power Platform and Copilot estate, and is it getting better? | `executive-overview.html` (overall risk level, urgent and high-risk fixes, the trend) and **Summary**; `drift-report.html` after the second run |
| What do we have? | **Summary** (the headline numbers) and **Estate** (environments, makers, apps, flows, agents, connectors) |
| Will we run out of capacity or credits, and are licenses used? | **Spend and capacity**; `capacity.csv`, `credit-consumption.csv`, `licenses.csv` |
| What decisions and deadlines are coming? | **Summary** (Decisions for you, Dates that matter); `decisions.csv`, `important-dates.csv` |
| What should we fix first, and who does it? | **Summary** (what to do, who does it), **Roadmap** |
| Can I trust these numbers? | **Summary** (how complete this picture is), **Appendix > Getting more coverage** |

Skip for now: everything else. Hand the executive overview or the deck to the people who decide.

## Security leadership and security operations

Open first: **Start here**, then **Agents** and **Data policies**.

| Question | Where |
|---|---|
| Which agents, apps, flows and Power Pages sites can be reached without sign-in, by everyone, or from other tenants? | **Agents** (authentication, channels, sharing, multitenant access), **Start here**, findings in areas 7, 8 and 9 of **All findings**; `agent-risk-register.csv` |
| Can data leave through connectors, HTTP calls, knowledge sources or MCP? Does a data policy cover every environment? | **Data policies**, findings in areas 4, 10 and 11; `data-policies.csv`, `data-policy-connectors.csv`, `environment-effective-policies.csv` |
| Who holds privileged power: standing or eligible, directly or through a team? | **People and access**; `privileged-access.csv`; findings 2.1, 2.2, 3.3, 5.4, 6.1 and 9.8 |
| Is identity protection adequate (MFA, Conditional Access, guests, cross-tenant connections)? | **Scorecard** area 5, findings 5.1, 5.7 and 2.5 |
| Are there secrets, maker credentials or autonomous actions that can be abused? | **Agents** (signals), findings 8.3, 8.5, 9.7, 5.10 and 11.2 to 11.4 |
| What changed since the last run that I should look at? | `drift-report.html` (controls that got worse, tenant setting, data policy, admin role, environment and agent changes) |
| What risk have we accepted, and when does it expire? | **Accepted risks**; `accepted-risks.csv` |
| Is the script safe to run? | [Is it safe to run this?](security.md#is-it-safe-to-run-this) |

Skip for now: Usage.

## Power Platform admin and Center of Excellence lead

Open first: **Summary** (Fix these first), then **Roadmap** and **Environments**.

| Question | Where |
|---|---|
| What do I fix first, and how big is each job? | **Summary** (Fix these first), **Start here**, **Roadmap**; every finding names a suggested owner role and an effort level |
| Which environments exist: type, creator, managed, group, security group, state? | **Environments**; `environment-profile.csv` |
| Who are the makers, what do they own, which assets have no owner? | **Estate**; `makers.csv`, `asset-register.csv`; `owner-outreach.csv` |
| Which connectors are used, and where do the data policies apply? | **Estate** (connectors), **Data policies**; `connector-usage.csv` |
| What is unused, orphaned, widely shared or heavily used? | **Usage**, **Estate**, findings in areas 17 and 18 |
| How do I hand the work to the people who fix it? | `workitems-azure-devops.csv`, `workitems-jira.csv`, `owner-outreach.csv` (see [After the run](after-the-run.md)) |

Skip for now: Manual checks, until the first fixes are done.

## Compliance, privacy and audit

Open first: `checklist-coverage.csv`, **Manual checks** and **Accepted risks**.

| Question | Where |
|---|---|
| Can we evidence a control: what was read, when and how? | `findings.csv` and `findings.json` (value, detail, source, confidence), `evidence\*.csv`, `api-log.csv`, `run-summary.json`; [what each check does](checks.md) |
| Which framework items are automated, attempted but unavailable, or manual? | `checklist-coverage.csv`, **Manual checks** |
| Which exceptions exist, who owns them and when do they expire? | **Accepted risks**, `accepted-risks.csv`, finding 1.5 |
| How long are audit data, transcripts and backups kept? | Findings 6.4, 6.5, 6.9 and 16.1 in **All findings** |
| Which third parties can receive data (external connectors, public sites, MCP, webhooks)? | Findings 4.6, 8.6, 10.5, 11.5 and 16.6 |
| Is there a repeatable review trail? | Keep the dated run folders side by side: `drift-report.html`, `drift-history.csv`, `drift-changes.csv`, **Since last run** |
| What are the limits of this review? | **Appendix** (Run parameters, Limitations, Data collection health), [What it does not check](../README.md#what-it-does-not-check) |

Skip for now: Roadmap.

## FinOps, licensing and procurement

Open first: **Spend and capacity**, then **Usage**.

| Question | Where |
|---|---|
| What capacity do we own and use (Database, File, Log, add-ons), and where? | **Spend and capacity**; `capacity.csv`; finding 15.3 |
| Where do Copilot Credits go: which environment, product, feature or agent? | **Spend and capacity**, **Usage**; `credit-consumption.csv`; findings 18.6 and 18.7 |
| Which environments can draw on the shared credit pool, and which have no limit? | **Spend and capacity**; findings 15.2 |
| Which licenses do we own and assign, and which seats are idle? | **Spend and capacity**; `licenses.csv`; finding 18.9 |
| What can we reclaim? | **Usage** (not used lists), findings 18.3, 18.7 and 18.10 |

The numbers are credits and capacity units. The script reads no prices, so the report shows no currency.

## Service desk and IT support

Open first: **Estate**, then **Data policies**.

| Question | Where |
|---|---|
| Who owns this app, flow or agent, and who administers its environment? | **Estate** (search the asset); `asset-register.csv`, `makers.csv`; the Owner column of the evidence under each finding |
| Why can a user not use a connector? Which connectors are blocked where? | **Data policies** (pick the environment); `environment-effective-policies.csv`, `data-policy-effective-connectors.csv` |
| Is the environment healthy, and what is its security group? | **Environments** |
| Is something being retired? | **Summary** (Dates that matter); `important-dates.csv` |

## Enterprise architect and integration owner

Open first: **Estate** (connectors), **Agents** and **Environments**.

| Question | Where |
|---|---|
| Which systems are integrated, and how (connectors, custom connectors, HTTP hosts, webhooks, service endpoints)? | **Estate**; `connector-usage.csv`; findings 4.6, 8.6, 9.7 and 11.7 |
| What is the environment strategy (types, groups, regions, security groups)? | **Environments**, **Scorecard** area 3; `environment-profile.csv` |
| Which models, orchestration modes, knowledge sources and tools do agents use? | **Agents**; `agent-risk-register.csv`; findings 1.7 and 10.x, 11.x |
| What depends on deprecated or preview features? | Finding 17.6 and the preview labels in [docs/checks.md](checks.md) |

## Makers and their managers

Open your rows in `owner-outreach.csv`: one row per asset owner with the assets at risk, the reasons and a recommended action. The finding it came from, with the Microsoft Learn pages, is in **All findings**. See [After the run](after-the-run.md#3-hand-the-fixes-to-their-owners).
