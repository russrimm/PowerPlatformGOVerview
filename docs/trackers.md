# Publish the findings to Azure DevOps or Jira

Part of [PowerPlatformGOVerview](../README.md). The review writes `workitems-azure-devops.csv` and `workitems-jira.csv` for a person to import by hand (see [After the run](after-the-run.md)). Imported again every month, those files create the same work items twice and never close what was fixed. The companion script `companions\Publish-PPCSWorkItems.ps1` does the same job without a person: it reads `findings.json` from a finished run folder and **creates, updates, closes and reopens** work items, so the tracker always shows the findings that are open now. Run it after every review and it keeps the tracker in step.

It is a **companion, not part of the review**. The review stays read-only and contacts Microsoft endpoints only; it never starts this script. The companion is the only part of the repository that writes anywhere, it is **a dry run unless you add `-Apply`**, and it contacts only the Azure DevOps or Jira host that you name. The CSV hand-off files are unchanged: use them if you prefer to import by hand.

> **Tested against mock servers only.** The script was written from the vendors' REST references and tested against local mock servers (`tools\Test-WorkItemPublisher.ps1`). It has not been run against a live Azure DevOps organization or Jira site. Run the dry run first, then try the first `-Apply` in a project of its own. [What is not verified](#what-is-not-verified) lists what to watch.

## What a run does

For each finding the script compares the finding in `findings.json` with the item in the tracker that carries its key (see [How an item is matched](#how-an-item-is-matched)):

| In the run folder | In the tracker | What the script does |
|---|---|---|
| Fail (and Warning with `-IncludeWarning`) at `-MinimumSeverity` or above | No item | **Creates** the item. |
| Open, nothing changed | Item is open | Nothing. No write call is made. |
| Open, severity or text changed | Item is open | **Updates** the title, priority, description and the `ppcs-` tags the script manages. A comment says so when the severity changed. Your comments, assignee, state and own tags are kept. |
| Pass, Info, an accepted risk, or counted in another finding | Item is open | **Closes** it (the closed state; a comment says why). |
| The finding is gone from the run | Item is open | **Closes** it, but only when the run was complete (see below). |
| Open again after it was closed | Item is closed | **Reopens** it with a comment. No second item is created. |
| Not verified (the data could not be read), or any row of that check is Not verified | Item is open | Nothing: it stays open. Not verified is never read as fixed. |
| Open | Azure DevOps item in a Resolved state (for example a Bug that was resolved) | Nothing: it is still open work. It is closed when its finding passes. |
| Anything | Item was removed by a person (Azure DevOps state category Removed) | Nothing: a decision to remove is respected, and the plan says so. |

What it never does:

- **It never deletes anything.** The script cannot send a delete request (its request function accepts only GET, POST, PATCH and PUT), and a test fails if the word appears.
- **It never changes an item that does not carry its tags.** An item is ours only when it has the tool tag `ppcs-governance` *and* a key of this tenant. On Azure DevOps a change is made only if the item is still at the revision that was read.
- It never sends a secret anywhere but the host you configured, and never prints one.
- It never writes when it cannot be sure it would not duplicate or close the wrong item: a query result that lost an item, an item with two keys (of one tenant or of two), or a redacted run folder without `-TenantKey` stop the run before the first write.

**A run is complete** when `run-summary.json` shows an outcome of OK, a Standard or Deep profile and no `-Skip...` switch. Only then does a finding that is missing from `findings.json` mean "fixed". A Quick run, a run with a skip switch, an INCOMPLETE, FAILED or NOT RELIABLE run, or a folder without `run-summary.json` leaves such items open and says so in the plan. A check that has a Not verified row in the run is never closed as "gone", even if that row has another title.

**The scope** (`-MinimumSeverity`, default High, and `-IncludeWarning`) decides which findings get an item created or reopened. An item that exists is always kept up to date and closed when its finding is fixed, whatever the scope is now. Findings that share a root cause become one item, and the one that stands for the group is the first (by severity, Fail before Warning) that is in scope, so a Warning you do not publish never hides a Fail you do.

## Quick start

Dry run first: it prints the plan and writes nothing.

```powershell
# Azure DevOps
$env:PPCS_ADO_PAT = '<a personal access token>'
.\companions\Publish-PPCSWorkItems.ps1 -RunFolder .\PPCS-Review-20261214-100000 `
    -Target AzureDevOps -OrganizationUrl https://dev.azure.com/contoso -Project Governance

# Jira Cloud
$env:PPCS_JIRA_USER = 'alice@contoso.com'
$env:PPCS_JIRA_TOKEN = '<an API token>'
.\companions\Publish-PPCSWorkItems.ps1 -RunFolder .\PPCS-Review-20261214-100000 `
    -Target Jira -SiteUrl https://contoso.atlassian.net -ProjectKey GOV
```

The plan looks like this:

```text
GOVerview work item publisher: DRY RUN - nothing is written (add -Apply to publish)
Run:     PPCS-Review-20261214-100000 (review of 2026-12-14, tenant key 5d2f7a1c)
Target:  Azure DevOps, host dev.azure.com, project Governance, type Task
Scope:   Fail findings of severity High or above (-MinimumSeverity, -IncludeWarning)
Reading: the existing items, with the credential from PPCS_ADO_PAT (read calls are made in a dry run too)
Found:   4 tagged items for this tenant (3 read calls)

Plan: 2 create, 1 update, 1 close, 0 reopen, 2 unchanged (6 items).
  CREATE  9.1    PPCS 9.1: Agents that do not ask users to sign in up front
  CREATE  7.4    PPCS 7.4: Apps not modified for over 365 days
  UPDATE  6.1    PPCS 6.1: System Administrator count [412] (text changed)
  CLOSE   5.2    PPCS 5.2: Environment creation is not restricted [409] (passes now)

Dry run: nothing was written. Run again with -Apply to publish these 4 changes.
```

Read the plan, then add `-Apply`. Add `-Verbose` to list the unchanged items and every call (never a secret). `-WhatIf` with `-Apply` shows each write without making it, and `-Confirm` asks before each one.

A dry run **does make read calls** when a credential is set (a query for the tagged items and, for Azure DevOps, the states of the work item type), because it cannot tell what to create, update or close without them. A read-only credential is enough for it. Without a credential it prints an offline plan that assumes the project holds none of these items, and makes no request at all. `-Apply` without a credential is an error.

### Safety limits

| Option | Default | What it does |
|---|---|---|
| `-Apply` | off | Without it nothing is written. |
| `-MaxChanges` | 100 | A plan with more changes (create, update, close and reopen together) stops **before the first write**. Read the plan, then raise it. |
| `-MinimumSeverity` | High | The lowest severity to create or reopen items for: Critical, High, Medium or Low. |
| `-IncludeWarning` | off | Also publish Warning findings (partly met). |
| `-TimeoutSec` | 60 | The time limit for one request. |

The apply stops at the first HTTP 401 or 403 (the credential is refused, so nothing else is attempted) and after five failed changes in a row. A failure of one item is reported with what to do, and the other items go on. The exit code is 0 when everything went well (a dry run included) and 1 when an error stopped the run or any item failed. `-ResultPath <file>` writes what was done to a JSON file (item keys, tracker IDs and addresses, never a secret), and `-PassThru` returns it as an object.

## Set up Azure DevOps

1. Pick the organization, the project and the work item type. The default type is `Task`, which exists in every process. Use a type that has a Description field. `-AreaPath` and `-IterationPath` set the paths of **new** items (they are not changed on an item that exists); the default is the project's own.
2. Create a credential. The least privilege is a **personal access token** with one scope, **Work Items: Read & write** (`vso.work_write`), for one organization and a short life. **Work Items: Read** (`vso.work`) is enough for a dry run. Set it in the environment variable `PPCS_ADO_PAT` (never as a parameter). To use a Microsoft Entra access token instead, set `PPCS_ADO_TOKEN` (it wins when both are set). A token for the Azure DevOps resource `499b84ac-1321-427f-aa17-267ca6975798` is sent as a Bearer token:

   ```powershell
   $env:PPCS_ADO_TOKEN = az account get-access-token --resource 499b84ac-1321-427f-aa17-267ca6975798 --query accessToken --output tsv
   ```

3. The person or identity behind the credential needs **View work items in this node** and **Edit work items in this node** on the area path, and **Create tag definition** on the project to add the `ppcs-` tags. Contributors have all three by default.
4. Check the closed state. By default the script moves a fixed item to the first state of its type in the **Completed** category (for example Closed or Done) and a regressed item to the first state in the **Proposed** category (for example New or To Do). It reads the states of the type from the service, so it needs no list. Pass `-ClosedState` or `-ReopenState` to use another state of the type. A state that does not exist is reported with the states that do, in a dry run too.

References on Microsoft Learn: [create](https://learn.microsoft.com/en-us/rest/api/azure/devops/wit/work-items/create?view=azure-devops-rest-7.1) and [update](https://learn.microsoft.com/en-us/rest/api/azure/devops/wit/work-items/update?view=azure-devops-rest-7.1) a work item, [query by WIQL](https://learn.microsoft.com/en-us/rest/api/azure/devops/wit/wiql/query-by-wiql?view=azure-devops-rest-7.1), [get work items batch](https://learn.microsoft.com/en-us/rest/api/azure/devops/wit/work-items/get-work-items-batch?view=azure-devops-rest-7.1), [work item type states](https://learn.microsoft.com/en-us/rest/api/azure/devops/wit/work-item-type-states/list?view=azure-devops-rest-7.1), [personal access tokens](https://learn.microsoft.com/en-us/azure/devops/organizations/accounts/use-personal-access-tokens-to-authenticate?view=azure-devops), [Microsoft Entra tokens](https://learn.microsoft.com/en-us/azure/devops/integrate/get-started/authentication/service-principal-managed-identity?view=azure-devops) and [rate limits](https://learn.microsoft.com/en-us/azure/devops/integrate/concepts/rate-limits?view=azure-devops).

`-OrganizationUrl` is `https://dev.azure.com/<organization>`, with no project in it. `-AdoApiVersion` (default 7.1) sets the REST API version. Azure DevOps Server was not tested; see [What is not verified](#what-is-not-verified).

## Set up Jira

1. Pick the site and the project. `-ProjectKey` is the project key (for example `GOV`), `-IssueType` the issue type (default `Task`). The create screen of that issue type must have Summary, Description, Labels and Priority (use `-SkipPriority` when it has no Priority field).
2. **Jira Cloud** (REST API v3, Atlassian Document Format). Create an [API token](https://support.atlassian.com/atlassian-account/docs/manage-api-tokens-for-your-atlassian-account/) for the account that will publish and set the account email in `PPCS_JIRA_USER` and the token in `PPCS_JIRA_TOKEN` (HTTP Basic; never parameters). The account needs these project permissions: **Browse projects**, **Create issues**, **Edit issues**, **Transition issues** and **Add comments**. Use a service account that sees only this project.
   - A token created **with scopes** needs the scopes `read:jira-work` and `write:jira-work`, and works only through the Atlassian gateway: pass `-SiteUrl https://api.atlassian.com/ex/jira/<cloud ID>` instead of the site address. [How to find the cloud ID](https://support.atlassian.com/jira/kb/retrieve-my-atlassian-sites-cloud-id/).
   - Tokens expire (one to 365 days). A 401 usually means an expired token.
3. **Jira Data Center and Server** (REST API v2, wiki markup). Create a personal access token (Jira 8.14 or later; [Atlassian's guide](https://confluence.atlassian.com/enterprise/using-personal-access-tokens-1026032365.html)) and set it in `PPCS_JIRA_PAT` (a Bearer token; it acts with the permissions of its owner). `-JiraEdition Auto` (the default) reads an `atlassian.net` or `api.atlassian.com` address as Cloud and any other host as Data Center; pass `-JiraEdition DataCenter` or `Cloud` to say so. If the site is under a context path, include it: `-SiteUrl https://jira.contoso.com/jira`.
4. A fixed issue is moved with the **transition** the workflow offers to a status in the **Done** category, and a regressed issue with the transition to a status in the **To Do** category. The script reads the transitions of each issue, so it needs no list of status names. If a transition asks for a resolution it sends `-Resolution` (default `Done`); any other required field is reported, because the script cannot fill it. Pass `-ClosedState` or `-ReopenState` with the name of a status (or a transition) when your workflow has several choices. The comment is added after the transition.
5. **Jira search is eventually consistent.** An issue created a moment ago may not appear in the next search for some seconds, in some cases minutes. After it creates issues the script therefore asks the search for the last one, every few seconds for at most a minute, and says so if the search is still behind. If it says so, **wait a few minutes before you run it again**, or a rerun can create an issue a second time. A scheduled monthly run is not affected.

References: [create issue](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issues/) and [transitions](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issues/), [search for issues using JQL](https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issue-search/) (Jira Cloud uses the `search/jql` endpoint; Atlassian is removing the older `search` endpoint), [basic authentication for REST APIs](https://developer.atlassian.com/cloud/jira/platform/basic-auth-for-rest-apis/), [Atlassian Document Format](https://developer.atlassian.com/cloud/jira/platform/apis/document/structure/), [rate limiting](https://developer.atlassian.com/cloud/jira/platform/rate-limiting/) and the [Data Center REST API](https://developer.atlassian.com/server/jira/platform/rest/v12000/).

## Credentials: where they come from, and where they go

| Target | Environment variable | What it holds |
|---|---|---|
| Azure DevOps | `PPCS_ADO_PAT` | A personal access token (Basic). |
| Azure DevOps | `PPCS_ADO_TOKEN` | A Microsoft Entra access token (Bearer). Wins over the PAT. |
| Jira Cloud | `PPCS_JIRA_USER` and `PPCS_JIRA_TOKEN` | The account email and an API token (Basic). |
| Jira Data Center | `PPCS_JIRA_PAT` | A personal access token (Bearer). |

A secret is **never a parameter**, so it stays out of shell history and process listings. In a scheduled job, put it in the scheduler's secret store (for example an Azure Key Vault reference, or a secret in your pipeline) and map it to the variable. The script:

- sends the `Authorization` header only to the host of `-OrganizationUrl` or `-SiteUrl`, only over **https**, and **never follows a redirect** (a redirect is an error that names the host it pointed to, and no credential is sent there);
- gives every request a time limit and retries HTTP 429 up to four times, after the time the service names in `Retry-After` (at most two minutes), and does the same for HTTP 503 when the request is a read or an update. A create, a transition or a comment that gets 503 is reported and **not repeated**, because it may already have been done; the next run finds what exists by its key;
- explains a 401 or 403 with the permission or scope that is needed;
- never prints the credential, its Base64 form or a token that the service echoes back: every message from a service is cleaned first, and a test checks all output of the test run for the made-up secrets.

## How an item is matched

Every item the script creates carries two tags (Azure DevOps) or labels (Jira), and nothing else identifies it:

| Tag or label | Example | Meaning |
|---|---|---|
| `ppcs-governance` | `ppcs-governance` | The tool tag. The script reads only items that carry it, and it is the handle for [cleaning up](#clean-up-after-the-wrong-project). |
| Key | `ppcs-key-5d2f7a1c-9-1-3fa9c1d2` | `ppcs-key-` + the tenant (the first 8 characters of the tenant ID, or `-TenantKey`) + the check ID (`9.1` becomes `9-1`) + the first 8 characters of the SHA-256 of the finding title. |
| `ppcs-severity-high`, `ppcs-area-9`, `ppcs-owner-power-platform-admin`, `ppcs-effort-quick-win` | | Filters for people. Rewritten when the finding changes. |

Rules that follow from this:

- **An item is matched by its key**, never by its title. A hand-made item with the same title is not adopted, and a person may rename or retag the others freely.
- **The tags that the script manages are `ppcs-governance`, the key, `ppcs-severity-*`, `ppcs-area-*`, `ppcs-owner-*` and `ppcs-effort-*`.** Other tags (a person's, or the `ppcs-key-` tag of another tenant), comments, the assignee and the state are never overwritten (a regression and a fix move the state by design). The description ends with a content fingerprint (`ppcs-fp:...`) and says that notes belong in comments: the description is rewritten when the finding changes.
- **A finding that is renamed** (the review changed its title, or a name inside it changed) has a new key, so its old item is closed (no longer reported) and a new one is created. A maker renaming an environment that appears in a finding title does the same.
- **The items of the CSV hand-off are not adopted.** They carry other tags (`Severity-High` and so on) and no key. If you imported them before, close them by hand or filter them out.
- **A key is per tenant.** One project can hold the items of several tenants. A run folder made with `-Redact` has the same pseudonym for every tenant, so the dry run warns and **`-Apply` refuses it until you pass `-TenantKey contoso`** (letters and digits, up to 24): two tenants with one key would close each other's items. Use the same `-TenantKey` for every later run.
- The script reads a tagged item only when its key has this tenant's part. Another tenant's items, and items with the tool tag but no key, are left alone.

## What an item contains

- **Title:** `PPCS <check ID>: <finding title>` (at most 255 characters), the same as the CSV hand-off.
- **Description:** severity and status, check ID and area; what we found; the recommended action; why it matters; the suggested owner and effort; the findings it also counts (roll-up); links to Microsoft Learn; a link to the report with `-ReportUrl`; and the fingerprint line. It uses the same words on every target.
- **Priority:** Critical, High, Medium and Low become Azure DevOps priority 1 to 4 and Jira Highest, High, Medium and Low (`-SkipPriority` leaves it out).
- **Owner and team:** `-Assign <file>` maps a suggested owner role to a user, a team, or both, for **new** items, with a small JSON file. A text is a user. An object may hold `User`, `AreaPath` (Azure DevOps: the area path of the team that owns the work; it wins over `-AreaPath` for that role) and `Component` (Jira: a component of the project):

  ```json
  {
    "Power Platform admin": "alice@contoso.com",
    "Environment admin": { "User": "bob@contoso.com", "AreaPath": "Governance\\Environments" },
    "Governance lead": { "AreaPath": "Governance\\Leads", "Component": "Governance" }
  }
  ```

  Azure DevOps takes a sign-in address or a display name as a user, Jira Cloud an account ID and Jira Data Center a user name. A key that the target does not use is ignored, and the plan says so, so one file can serve both targets. The area paths and components must already exist (otherwise the create is refused with HTTP 400 and the message says what to check). A role that is not in the file leaves the item unassigned and in the default area, which is the default. Role names are matched exactly.
- **Extra tags:** `-Tag governance, q4` adds your own tags or labels to new items.
- **Source:** the same open findings, in the same priority order and with the same roll-up, as the CSV hand-off. A run folder from an older version of the review that lacks the why text, owner, effort or Learn links in `findings.json` takes them from `workitems-jira.csv` in the folder.

Text in a finding can come from a maker in the tenant (the name of an app, an agent or a flow), so it is **treated as hostile**:

- Azure DevOps: the description is HTML, and every piece of text is HTML-encoded.
- Jira Cloud: the description is built from Atlassian Document Format nodes (paragraphs, text, line breaks and bullet lists, with bold and links only). Text is never concatenated into markup, so a finding that contains document JSON stays plain text.
- Jira Data Center: every wiki markup character is escaped.
- Control, bidirectional and zero-width characters are removed. A text longer than the field allows is cut at the end of a sentence and says "(shortened; the full text is in findings.json)", and the plan reports how many fields were cut.
- **Links are made only for Microsoft Learn pages** (`https://learn.microsoft.com`) and for `-ReportUrl` (https only).
- A run folder produced with `-Redact` is published as it is: the script reads what is in the folder, so the tracker gets the pseudonyms, not the real names.

## Run it after a scheduled review

Run the review, then publish its latest run. `-RunFolder` accepts the folder of one run or the folder that holds several runs of one tenant (the layout `<root>\<tenant>\PPCS-Review-<timestamp>` that the scheduling templates use); in the second case the **latest** run is used.

```powershell
# A step after the scheduled review. The credentials come from the job's secret store.
.\companions\Publish-PPCSWorkItems.ps1 -RunFolder D:\reviews\contoso `
    -Target AzureDevOps -OrganizationUrl https://dev.azure.com/contoso -Project Governance `
    -TenantKey contoso -IncludeWarning -MinimumSeverity Medium -MaxChanges 150 -Apply `
    -ReportUrl https://reports.contoso.com/ppcs/latest -ResultPath D:\reviews\contoso\publish-result.json
```

- Check the first scheduled run as a dry run (leave out `-Apply`), then add `-Apply`.
- Keep `-MaxChanges` as a brake. A review that suddenly closes or creates many items (a tenant that was not read, a changed scope) stops with a message instead of rewriting the project.
- A review that ended **FAILED** or **NOT RELIABLE**, or a Quick run, never closes items on the strength of what is missing; the plan says why they were left open.
- The exit code is non-zero when an error stopped the run or an item failed, so a scheduler can alert on it.
- The scheduling scripts and templates are `companions\Register-PPCSSchedule.ps1`, `companions\Send-PPCSAlert.ps1` and `templates\`; [scheduling.md](scheduling.md) explains them.

## Clean up after the wrong project

The script never deletes, so a run against the wrong project is undone in the tracker. Everything it created carries `ppcs-governance`:

- **Azure DevOps:** make a query on the project with **Tags Contains ppcs-governance**, check the result, then delete or close the items with the tracker's own tools ([remove or delete work items](https://learn.microsoft.com/en-us/azure/devops/boards/backlogs/remove-delete-work-items?view=azure-devops)). Add `Tags Contains ppcs-key-<tenant>-` to keep one tenant.
- **Jira:** search with the JQL `project = GOV AND labels = "ppcs-governance"`, check the result, then use a [bulk change](https://support.atlassian.com/jira-software-cloud/docs/edit-multiple-issues-at-the-same-time/) to delete or transition the issues.

The result file from `-ResultPath` lists the tracker ID and address of everything that a run created. It is written over nothing or over an earlier result of the script, never over another file (`findings.json`, for example), and not with `-WhatIf`.

## Parameters

| Parameter | Default | Meaning |
|---|---|---|
| `-RunFolder` | (required) | The run folder, or a folder that holds several `PPCS-Review-*` folders (the latest is used). |
| `-Target` | (required) | `AzureDevOps` or `Jira`. |
| `-OrganizationUrl`, `-Project` | | Azure DevOps: `https://dev.azure.com/<organization>` and the project. |
| `-WorkItemType` | `Task` | Azure DevOps: the type to create. |
| `-AreaPath`, `-IterationPath` | project default | Azure DevOps: the paths of new items. |
| `-AdoApiVersion` | `7.1` | Azure DevOps: the REST API version. |
| `-SiteUrl`, `-ProjectKey` | | Jira: the site address (https only) and the project key. |
| `-IssueType` | `Task` | Jira: the issue type to create. |
| `-JiraEdition` | `Auto` | `Auto`, `Cloud` (API v3) or `DataCenter` (API v2). |
| `-Resolution` | `Done` | Jira: the resolution a closing transition may ask for. |
| `-ClosedState`, `-ReopenState` | discovered | The state (or Jira status) for a fixed item and for a regressed one. |
| `-Tag` (alias `-Label`) | none | Extra tags or labels for new items. |
| `-MinimumSeverity` | `High` | `Critical`, `High`, `Medium` or `Low`. |
| `-IncludeWarning` | off | Also publish Warning findings. |
| `-ReportUrl` | none | An https link back to the published report, added to every item. |
| `-Assign` | none | A JSON file that maps an owner role to a user or a team (new items only). |
| `-TenantKey` | from the run | The tenant part of the key. |
| `-SkipPriority` | off | Do not set the priority. |
| `-Apply` | off | Write to the tracker. Without it, a dry run. |
| `-MaxChanges` | `100` | The most changes one run may make. |
| `-TimeoutSec` | `60` | The time limit of one request. |
| `-ResultPath` | none | Write what was done to this JSON file. |
| `-PassThru` | off | Return the plan and the result as an object. |
| `-WhatIf`, `-Confirm` | | Show each write without making it, or ask before each one. |

## If you see X, do Y

| You see | What it means | Do |
|---|---|---|
| `did not accept the credential (HTTP 401` | The token is wrong, expired, or for another organization or site. | Check the variable it names. An API token with scopes needs the `api.atlassian.com/ex/jira/<cloud ID>` address. |
| `refused the request (HTTP 403` | The credential works but may not do this. | The message names the scope and the permissions. For Azure DevOps a PAT needs Work Items: Read & write. |
| `a web page instead of data` or `redirect was not followed` | Azure DevOps sends an unaccepted credential to a sign-in page. | Check the token and `-OrganizationUrl`. The script never follows the redirect. |
| `The plan has N changes, more than -MaxChanges` | The brake worked. | Read the plan. If it is right, raise `-MaxChanges`. |
| `The state 'X' does not exist` | `-ClosedState` or `-ReopenState` is not a state of the type. | Use one of the states the message lists. |
| `Jira offers no transition to a status in the To Do category` | The workflow has no way back from Done. | Pass `-ReopenState` with a status the workflow allows, or reopen by hand. |
| `Items whose finding is missing were left open` | The run was not a complete one. | Run the full review again (Standard or Deep, no skip switch). |
| Two items for one finding on Jira | A rerun came before the search had caught up. | Close one by hand (a later run closes every open duplicate of a key when its finding passes). Wait a few minutes between runs. |
| `The run folder was made with -Redact` | Every redacted run has the same tenant pseudonym. | Pass `-TenantKey` (a short name for the tenant) and keep using it: `-Apply` needs it. |
| `carries more than one key tag` (or `label`) | A work item or issue has two `ppcs-key-` tags, of one tenant or of two, so the script cannot tell which finding or tenant it belongs to. | Remove all but one of the tags (or its `ppcs-governance` tag, so that the script leaves it alone). Nothing was written. |
| `returned N of the M work items that the query found` | Azure DevOps did not return some tagged items (deleted a moment ago, or not visible to this account). | Run again; check the permission View work items on every area path. Nothing was written, so that no item is made twice. |
| `changed by someone else after the script read it` | A person changed the item between the read and the write. | Run again: the script reads the items again. |
| `The request was not repeated, because it may already have been done` | A create got HTTP 503. | Run again: the script finds what exists by its key (on Jira wait a few minutes first). |
| `was moved, but its comment was refused` | The account may not add comments (Jira). | Give it the project permission Add comments (a token with scopes: `write:jira-work`). The issue was already moved. |
| `-ResultPath names a file that exists and is not a result of this script` | The path would overwrite another file. | Give a new file name. |
| `Jira search did not show the new issues` | The search is behind. | Wait a few minutes before the next run. |

## What is not verified

The script was written from the vendor documentation listed above and tested with mock servers. It was **not run against a live Azure DevOps organization, a live Jira Cloud site or a Jira Data Center server**. These points are not stated in the documentation, so the script is written to cope with either answer:

- **Azure DevOps** answers a refused credential with HTTP 401 or 203 or a redirect to a sign-in page. The script treats a 401, a redirect, and a web page where JSON was expected all as "the credential was not accepted".
- Whether the WIQL operator **Contains on Tags** matches a whole tag or part of one is not stated. The script asks for the tool tag and then checks the exact tag on every item it reads.
- Jira Cloud **status category keys** (`new`, `indeterminate`, `done`) are not listed in the reference. A workflow that does not follow them needs `-ClosedState` or `-ReopenState`.
- Jira Data Center and Server: written from the REST API reference (version 12.0) and untested on a live server. That `\` escapes every wiki markup character is not stated; the script escapes every special character and a test checks the output.
- Azure DevOps Server was not tested. Azure DevOps Services is what the script was written for; Azure DevOps Server accepts the same requests at its own address when it supports the API version.
- Jira search can lag behind a create (see [Set up Jira](#set-up-jira)); the wait after a create is bounded, so a very slow search can still be behind.
- Jira comments follow the change that they describe, as a separate call, and are not retried: a comment that fails (other than a refused credential, which stops the run) is noted and the change stays.
- An Azure DevOps update starts with a test of the revision that was read (the JSON Patch `test` operation on `/rev`, which the update reference lists). The HTTP status and message that Azure DevOps answers when that test fails are not documented; the script reports whatever it answers as a failed item with the service's message, and the next run goes through. **Jira has no such check**: an issue that a person edits in the moments between the read and the write can be overwritten.
- Whether HTTP 503 can arrive after the work was done is not stated. The script assumes it can, so it repeats a 503 only for a read or an update (never a create, a transition or a comment).
- Azure DevOps limits a WIQL result to 20,000 items. The script stops with a message at that number, because a rerun could then create duplicates. Use a project of its own for these items.

## For contributors: how the test reaches a mock server

The script refuses everything but https. To test it against a mock server on the loopback address, `tools\Test-WorkItemPublisher.ps1` sets a global variable in its own session before it starts the script:

```powershell
Set-Variable -Name PPCSWorkItemTestSeam -Scope Global -Value @{ AllowLoopbackHttp = $true }
```

The script reads that variable and then allows **http for a loopback address only** (`127.0.0.1`, `::1`, `localhost`). The same variable may also carry `SearchPollSeconds` and `SearchWaitSeconds` (whole numbers) that shorten the wait for Jira search, which a test cannot spend a minute on. There is **no parameter, environment variable or switch** for any of it: only code that already runs in the same PowerShell session can set it, so a real run never has it and an address that is not loopback is refused over http in every case. The same test runs the script without the variable and checks that http is refused.

`tools\Test-WorkItemPublisher.ps1` starts mock Azure DevOps, Jira Cloud and Jira Data Center servers on a free port and runs the real script against them. It covers create, a rerun without duplicates, update, close, reopen, items it must never touch, a dry run that makes no write call, `-MaxChanges`, `Retry-After`, a redirect, secrets, hostile text, `-Redact` run folders and bad input. At the end it also runs the script with deliberate breakages (for example a followed redirect or a dry run that writes) and expects each one to be noticed.
