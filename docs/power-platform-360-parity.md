# Power Platform 360 coverage review

Part of [PowerPlatformGOVerview](../README.md). This page maps every check, risk rule and indicator that the Power Platform 360 sample evaluates to the check in `Invoke-PPCSReview.ps1` that covers it, and says what was added, what cannot be done read-only and what is not a check.

> **Attribution and disclaimer.** [Power Platform 360](https://github.com/microsoft/power-cat-skills/tree/main/Power%20Platform%20360) is a sample from Microsoft Power CAT: an admin portal that you rebuild in your own tenant from a prompt and screenshots. It is not a Microsoft-supported product, and this project is not endorsed by Microsoft. The review used the published prompt, README and screenshots only to list what the sample evaluates. The sample's repository is published under the MIT license (Copyright (c) Microsoft Corporation). No text, screenshot or code from it was copied here: every check below is an independent implementation in this script's own code, words and conventions.

## How to read the table

- **Covered** means a check in this script already evaluates the same condition. The GOVerview column names the check ID, and the note says where the rule or threshold differs.
- **Added** means the check was added by this review. Each has a full entry in [What it checks](checks.md).
- **Not possible read-only** means the sample uses something this script cannot read, or that no Microsoft documentation describes well enough to evaluate without guessing. The note says exactly why.
- **Not a check** means an action (quarantine, reassign, delete, email, turn a flow on or off, edit a policy), a what-if simulation, a chart or another feature of the app that evaluates nothing about the tenant.

This script only reads. It never changes a tenant, so every action of the sample is out of scope by design.

## The mapping

### Command center

| # | Power Platform 360 | Rule as the sample states it | GOVerview | Status |
|---|---|---|---|---|
| 1 | Open Advisor recommendations (pending actions, security risks, priorities) | Every open recommendation of the Advisor actions page | 2.6 Advisor recommendation: one finding per scenario, with its resources | Covered |
| 2 | Tenant health: high-impact recommendations | Count of recommendations whose impact is High | The documented recommendation response has only the scenario, a resource count and refresh times, so no impact can be read. [Learn](https://learn.microsoft.com/en-us/power-platform/admin/security-recommendations) lists a severity per recommendation but no scenario IDs that map to it | Not possible read-only |
| 3 | Active makers | Distinct `lastModifiedBy` over the last 30 days | 18.1 Adoption in the last 30 days (`lastModifiedBy` and `lastModifiedAt` are documented inventory fields) | Added |
| 4 | In use: apps, flows and agents used in 30 days | Usage records with a last-used date in 30 days | 18.1 Usage recency of apps, flows and agents (optional read of the inventory usage table) | Added |
| 5 | Failed automations: failing plus suspended flows | Flows whose status is suspended, plus failing flows | 8.8 Suspended flows (Dataverse flow scan), 18.5 Flows with no runs or mostly failing (run sample), 2.6 Advisor failing automations | Covered |
| 6 | Licenses suspended or in warning | License state per product | 15.4 Licenses in warning or suspended state | Added |
| 7 | Licenses expiring within 90 days | Licenses and temporary licenses with an end date in 90 days | 15.4 Temporary licenses ending soon. A permanent subscription's lifecycle date is also its renewal date, so it is not alerted | Added |
| 8 | Capacity status and capacity entries that are not Available | The service status of each capacity entry | 15.3 Capacity availability status reported by the service | Added |
| 9 | Dataverse database, file and log utilization | Percent of the entitlement used | 15.3 Dataverse capacity (database, file, log): Warning above 85 percent, Fail above 100 | Covered |
| 10 | Suspended flows in the priority list | Flows the service suspended | 8.8 Suspended flows | Covered |
| 11 | Agents shared with the entire organization | `sharedWithViewers.entireTenant` | 9.4 Agent sharing scope (Fail) | Covered |
| 12 | Quarantined apps and agents | `isQuarantined` | 17.7 Quarantined apps and flows, 9.9 Agent lifecycle (quarantined agents) | Covered |
| 13 | Apps shared with everyone | The app is shared with the whole organization | 7.1 Share with Everyone disabled for Power Apps (tenant setting), 18.2 Widely shared apps, 2.6 Advisor. A per-app Everyone flag is not in the inventory | Not possible read-only |
| 14 | Adoption cards: total, new in 30 days, used in 30 days | Counts per kind | 1.6 Asset inventory totals; new, edited and used in 30 days in 18.1 | Added |

### Search

| # | Power Platform 360 | Rule as the sample states it | GOVerview | Status |
|---|---|---|---|---|
| 15 | Usage health | Active up to 30 days, Cooling off 31 to 90, Dormant over 90, No usage recorded | 18.1 Usage recency of apps, flows and agents | Added |
| 16 | Age and lifecycle (created, modified, published, last used) | Dates on a timeline | 7.4 Apps not modified, 18.5 Flows not modified, 9.9 Agent lifecycle (never published over 90 days, last published over 365 days) | Covered |
| 17 | Reach: how many people an item is shared with | Shared count | 18.2 Widely shared apps (reach), 18.3 Widely shared apps not modified, 9.4 Agent sharing scope | Covered |
| 18 | Flow run history over 28 days | Runs, success rate, failures, average duration | 18.4 Most-run flows, 18.5 Flows with no runs or mostly failing (a sample, `-FlowRunSampleLimit`). Average duration is descriptive and is not rated | Covered |
| 19 | Dependencies: connectors with a Standard or Premium tier | Connector tier from the connector catalog | 15.4 Apps and flows that use Premium connectors; the Estate page lists every connector with its tier | Added |
| 20 | Dependencies of an agent: topics, knowledge, tools, flows, channels | Lists | 9.2, 10.1, 10.4, 10.5, 11.1 to 11.5 | Covered |
| 21 | Licensing: premium or standard classification of an item | Premium when it uses a Premium connector | 15.4 Apps and flows that use Premium connectors | Added |
| 22 | Sharing: role assignments of an app or flow, viewer and editor counts of an agent | Lists | 9.4 for agents. The sharing list of one app or flow is a per-item lookup, shown in the Estate asset register as the shared count | Covered |
| 23 | Search by name, GUID, owner, environment or connector; people lookup | A search box | A feature that evaluates nothing about the tenant | Not a check |

### Ownerless resources

| # | Power Platform 360 | Rule as the sample states it | GOVerview | Status |
|---|---|---|---|---|
| 24 | Owner deleted | The owner is not found in the directory | 5.8, 7.4, 8.1, 9.9 Orphaned assets (owner deleted or disabled) | Covered |
| 25 | Owner disabled | `accountEnabled` is false | 5.8, 7.4, 8.1, 9.9 (the first 500 distinct owners are checked for disabled accounts, and a limitation says so) | Covered |
| 26 | System accounts excluded | Owner IDs that start with 00000000-0000-0000-0000- are skipped | The existing orphan findings are unchanged and do not skip them; the new risk finding 5.8 Orphaned assets by risk does | Added |
| 27 | Owner falls back to the creator | Model-driven apps have no `ownerId` | The inventory schema documents `ownerId` for model-driven apps. A fallback to `createdBy` needs another directory lookup that this script does not make | Not possible read-only |
| 28 | Lookups that fail are counted, not guessed | Inconclusive owners are excluded and counted | 5.8 Owner lookup is Not verified when the call fails | Covered |
| 29 | Still in use: used in the last 30 days | Usage records | 5.8 Orphaned assets by risk | Added |
| 30 | Flows still on | Activated flows of a departed owner | The flow state is read from Dataverse only for the scanned environments and is not keyed to the inventory in a documented way, so it is not used | Not possible read-only |
| 31 | Risk: High, Medium, Low | High: used in 30 days, an activated flow or shared with the whole organization. Medium: used in 90 days or a published agent. Low: the rest | 5.8 Orphaned assets by risk uses the usage and the agent signals. The activated-flow and app-shared-with-everyone signals are not available (see the rows on flows still on and apps shared with everyone) | Added |
| 32 | Departed owners: deleted versus disabled; ownerless by kind | Counts | Evidence of 5.8, 7.4, 8.1 and 9.9 (Reason column), split by kind | Covered |
| 33 | Reassign, quarantine, email, export | Bulk actions | Not a check | Not a check |

### Governance

| # | Power Platform 360 | Rule as the sample states it | GOVerview | Status |
|---|---|---|---|---|
| 34 | Connector restrictions | Allow-list and blocked connectors of the advanced connector policy | 4.1 to 4.8 (data policies, including advanced connector policies on the Data policies page) | Covered |
| 35 | Environment creation | Environment routing rules and who may create environments | 2.4 Environment creation limited to admins, 3.6 Default environment routing enabled. The routing rules themselves are not read: their schema is not documented | Covered |
| 36 | Environment routing rules (security group to environment group) | Ordered rules | No Microsoft documentation describes the rule contents, so they cannot be evaluated without guessing | Not possible read-only |
| 37 | App and agent creation: maker welcome content | Rule present | 1.3 Maker welcome content, 1.3 Environment group rule: MakerOnboarding | Covered |
| 38 | Custom admin message and privacy URL rules | Rule present | The rule contents are not documented | Not possible read-only |
| 39 | Sharing limits | Agent viewers and editors; managed apps maximum, no groups, no guests, no viral sharing | 7.1 Sharing limits on the default environment, 9.4 Agent sharing limits on the default environment, 7.1 Environment group rule: Sharing (that a rule exists) | Covered |
| 40 | Sharing limit values inside an environment group rule | The viewer and editor limits and the managed app limits of the rule | The names and values inside the rule are not documented on Microsoft Learn, so only that a Sharing rule exists is evaluated | Not possible read-only |
| 41 | External access: agent publishing channels and agent sign-in | What agents may publish to and how they sign users in | The outcome is checked by 9.1, 9.2, 9.3, 4.7 and 4.8 | Covered |
| 42 | Contents of the agent publishing channel and agent sign-in rules | The allowed channels and the sign-in mode that the rule sets | The rule contents are not documented, and the outcome is covered by the row above | Not possible read-only |
| 43 | AI features: draw from the tenant credit pool | Switch | 15.2 Copilot credit boundaries by environment | Covered |
| 44 | Data residency | Environments per region | 16.1 Environment geography distribution, 16.1 Environment group rule: CrossGeoCopilotDataMovement | Covered |
| 45 | What-if simulator, policy editors, enforce | Simulations and writes | Not a check | Not a check |
| 46 | Synced environment policy copies | A data-handling detail of the sample | Not a check | Not a check |

### AI governance

| # | Power Platform 360 | Rule as the sample states it | GOVerview | Status |
|---|---|---|---|---|
| 47 | Agents and AI apps by experience | Counts per experience | 1.7 Agent registry (by creating surface and harness), 1.6 Asset inventory totals, 7.5 Code apps | Covered |
| 48 | Builders, models in use | Counts | Descriptive. The Estate and People pages list makers. No Microsoft recommendation rates a model or a builder count | Not a check |
| 49 | Published, not published, quarantined | Status counts | 9.9 Agent lifecycle, KPIs Agents (published) and Agents (not published) | Covered |
| 50 | Knowledge sources and publishing channels | Counts by type | 10.1, 10.4, 10.5, 9.2, 9.3 | Covered |
| 51 | AI capabilities switched on | Generative orchestration, web search, memory, tools, flows, connectors, shared with everyone | 10.5 web search, 11.x tools, 9.4 shared with everyone, and the orchestration mode in the 1.7 agent registry. Memory is not read, and no documented rule rates it | Covered |
| 52 | Copilot credits purchased, allocated and consumed; allocation per environment | Cards and table | 15.2 Copilot credit boundaries, 18.6, 18.7, and the Spend and capacity page | Covered |
| 53 | Access and rollout | Routing rules and environments with security groups | 3.8 Dataverse environments restricted to a security group | Covered |

### Environments and environment groups

| # | Power Platform 360 | Rule as the sample states it | GOVerview | Status |
|---|---|---|---|---|
| 54 | Managed percentage and environment mix | Managed environments over all | 3.4 Managed Environments coverage (informational, never scored), 3.2 Environment inventory | Covered |
| 55 | Environment state | Ready or not | 3.9 Environment lifecycle | Covered |
| 56 | Advisor recommendations by environment | Panel | 2.6 | Covered |
| 57 | Turn Managed Environments on or off | Action | Not a check | Not a check |
| 58 | Groups with environment and rule counts; environments not in a group | Counts | 3.7 Environment groups, 3.7 Environment group rule sets configured | Covered |
| 59 | Group rules: publishing channels, authentication, privacy, credit pool, admin message, welcome content, connector allow-list | A rule of each kind is present | 1.3, 5.3, 7.1, 7.6, 9.6, 14.3, 16.1, 17.7 and 8.1 Environment group rule checks (that a rule of each type exists; for the values see the rows above) | Covered |
| 60 | Create, rename, delete groups; impact of a sharing limit | Actions and what-if | Not a check | Not a check |

### Insights, email and Ask Advisor

| # | Power Platform 360 | Rule as the sample states it | GOVerview | Status |
|---|---|---|---|---|
| 61 | Dashboards: composition, adoption over time, flow status, top makers, top environments, environments by type, resources by region | Charts | 1.6, 3.2, 16.1, 8.8 and the Estate page. Charts evaluate nothing by themselves | Not a check |
| 62 | Usage tab: four usage buckets, last used by month, most active environments and makers | Charts and counts | The four buckets are in 18.1 Usage recency; the rest are charts | Added |
| 63 | Email makers, branded emails, deep links, Ask Advisor chat | Actions | Not a check | Not a check |

## Counts

| Status | Rows |
|---|---|
| Covered by an existing check | 33 |
| Added in this change | 13 |
| Extended (an existing check was changed) | 0 |
| Not possible read-only | 8 |
| Not a check | 9 |
| **Total** | **63** |

Some rows are the two halves of one item of the sample: the outcome is covered by an existing check, and the contents of a rule cannot be read, so the second half is its own row.

The 13 added rows are covered by seven findings. None of them changes an existing check, a rating or a score, and none needs a new permission or token.

| Finding | Recommended setting | Data source |
|---|---|---|
| 15.3 Capacity availability status reported by the service | Every capacity type Available; Warning when one is NotAvailable | `licensing/tenantCapacity`, already read |
| 15.4 Licenses in warning or suspended state | None; renew or replace them | `licensing/tenantCapacity`, already read |
| 15.4 Temporary licenses ending soon | None ending within 90 days | `licensing/tenantCapacity`, already read |
| 15.4 Apps and flows that use Premium connectors | Informational; confirm premium licenses | Inventory and its connector catalog, already read |
| 18.1 Adoption in the last 30 days | Informational | Inventory fields `createdAt`, `lastModifiedAt` and `lastModifiedBy`, already read |
| 18.1 Usage recency of apps, flows and agents | Informational (heuristic) | The inventory usage table, one optional read through the same endpoint; skipped with `-SkipUsage` |
| 5.8 Orphaned assets by risk | Informational (heuristic); reassign High first | The owner lookup, the agent inventory and the usage table |

The usage table is the one source that Microsoft Learn does not document. The Power Platform 360 prompt describes it, and this script reads it as an optional extra that is Not verified when the service refuses it or answers in another shape. It could not be tried against a live tenant while this page was written, so the shape of its records is taken from that prompt.

## What this review did not change

No existing check, status, severity or score changed. Where the sample's rule differs from a check that already exists (for example the 85 percent capacity threshold, or the orphan findings that rate every orphaned asset a Fail), the existing check stands and the new finding is a separate one. No new permission, token audience or required call was added. The new findings read the tenant capacity answer that the script already requests, the connector catalog and inventory it already reads, and one optional inventory read that is Not verified when it is refused.

## Keeping this page up to date

When Microsoft Power CAT changes the sample, read its prompt and screenshots again, add a row for every new evaluation, and map it to a check ID, a new check or a reason. When a check is added or renamed, change its row here in the same pull request. `tools\Test-PowerPlatform360Parity.ps1` tests the findings that this review added.
