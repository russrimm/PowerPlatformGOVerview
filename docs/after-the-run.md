# After the run: what to do with the results

Part of [PowerPlatformGOVerview](../README.md). The run is finished and the console printed a RESULT block and a FILES block. Work through these steps in order; each one says where to look. Words are explained in the [glossary](glossary.md), and [the reading guide](reading-guide.md) lists the pages by role. Something looks wrong? See [troubleshooting](troubleshooting.md).

All files are in the run folder, `PPCS-Review-<timestamp>` or the folder you gave with `-OutputPath`. **The folder holds tenant data** (people, environments, agents): store it like any other confidential file.

## 1. Check how far to trust the result (2 minutes)

Read the first word of the RESULT block:

| It says | It means | Do this |
|---|---|---|
| `OK` | No Critical or High check was left unverified. | Go to step 2. |
| `INCOMPLETE` | Critical or High checks could not be verified, 25% or more of the checks could not be verified, too few checks returned a result to rate the tenant, or a scan limit cut a step short. | Open **Appendix > Getting more coverage**, fix the first group (a role, a consent, a switch, a limit) and run again. The numbers you have are real but partial, and a verdict is a lower bound: a check that could not be verified can only add risk. |
| `FAILED` | Most calls failed, so no score is shown. | Fix the connection or the access first: [troubleshooting](troubleshooting.md). |
| `NOT RELIABLE` | The inventory was empty or refused, so most checks had nothing to look at. The score is for reference only. | Check the role (activate PIM first), the tenant and `-TenantId`: [troubleshooting](troubleshooting.md). |

Then open the **Summary**. When the run is not OK, a note under the verdict repeats the word (**Incomplete**, **Not reliable** or **Failed**) with the reasons: fix the access and run again before you share anything. With fewer than 10 checks scored there is no maturity band and the verdict says **Not rated**. **Not verified** means unknown, never a pass, and **Not read** means the data was not read, never that the number is 0.

## 2. Read the headline (5 minutes)

1. Open `report.html` (it opens first if you used `-OpenReport`). The **Summary** answers first: one sentence with the overall risk (for example `Critical risk: 8 urgent fixes cannot wait, 3 of them are quick wins.`), the maturity band with its change since the last run, and three columns. **How are we doing** counts the urgent fixes, the high-risk fixes, the controls in place and what could not be checked. **What do I do** lists the five fixes that come first, each with its suggested owner role and effort. **Who does it** groups the urgent and high-risk fixes by role and effort.
2. Under **Start with your question** open the door for your role (CIO and leadership, Security, Platform admin and CoE, Compliance and audit, Cost and licensing; Service desk and Architect are under More). Each door lists the pages that answer that question; [the reading guide](reading-guide.md) says what each page and file holds.
3. Read **Dates that matter**: dated Microsoft changes (for example the suspension of unmanaged developer environments) with how many of your own environments each one hits, a Microsoft Learn link and the day the date was checked, plus the expiry dates of your accepted risks. Microsoft dates can move, so confirm a date on the linked page before you plan around it. `important-dates.csv` holds every date.
4. Read **Decisions for you**: optional choices the review already evaluates, with where your tenant stands (the first six are shown; `decisions.csv` holds them all). A decision is information, never a gap, and it changes no score.
5. Read the **Key numbers** and open the list under a number to see the objects behind it: **Show the 4 published agents that need no sign-in**, **Show the 9 apps, flows and agents with no active owner** and the other numbers that count apps, flows, agents, sites or environments, each with its owner (or the reason there is none) and why it is listed. A list shows its first 100 rows and says when there are more; `key-number-objects.csv` holds every row, and `report.docx` has the same lists in the section Objects behind the key numbers. A number that counts a whole inventory names the page and the file that list it.
6. Give leaders `executive-overview.html` or the first slides of `report.pptx`: the verdict and the overall risk level, how many fixes are urgent (Critical) or high risk (High), who has to act and how much work it is, the first dates and the decisions that are still open. The overview is a short document: use **Print** in its header for one page (up to six urgent and high-risk fixes) or two (up to ten), where the whole report runs to dozens of pages (about 112 Letter pages for the sample report in this repository, which has 179 findings; it varies with the tenant).
7. **Start here** has 16 rows: the framework's 14 highest-value checks and two usage-first rows. **Roadmap** puts the same open items in four phases: Contain (days 0-30), Standardize (31-60), Automate and measure, and Optimize.

## 3. Hand the fixes to their owners

1. On the **Summary**, **What do I do** ranks the open gaps and **Who does it** groups them by owner role. Each fix names a suggested owner role and an effort level (Quick win, Policy or process change, Project): a starting point, so adjust it for your organization. To hand over one fix, press **Copy as ticket** on it (under **What do I do**, or on its card in **All findings**) and paste the plain text into a work item, an email or a chat: the ID and title, severity and status, area, why it matters, the action, the suggested owner and effort, and a link back to the finding. The text is built in your browser and sent nowhere.
2. Import the open Fail and Warning findings into your tracker: `workitems-azure-devops.csv` (up to 1,000 work items per file) or `workitems-jira.csv`. One work item per finding, in priority order, with the value, the recommended action, why, the owner role, the effort and Microsoft Learn links. **Or publish them directly:** the optional companion `companions\Publish-PPCSWorkItems.ps1` creates, updates, closes and reopens the work items in Azure DevOps or Jira for you, so a monthly review does not create duplicates or leave fixed items open. It is a dry run until you add `-Apply`, never deletes anything and touches only items that carry its own tags. See [Publish the findings to Azure DevOps or Jira](trackers.md).
3. Tell the people who own the at-risk assets: `owner-outreach.csv` has one row per owner with their assets (agents, apps, flows), the reasons and a recommended action. Assets whose owner is unknown or deleted are in one `No owner` row, and owners of disabled accounts come with a reassign step first.
4. To see who owns what, use the **Estate** page (`makers.csv` lists every maker with their assets, `asset-register.csv` every asset with its owner, flags and connectors). To see who can administer or change production, use **People and access** (`privileged-access.csv`: the person or application, where, which role and how it is held, including who holds Power Platform Owner, Contributor or RBAC Administrator for the whole tenant). To see what could be reclaimed, use **Spend and capacity**: the Microsoft 365 Copilot seats with no activity in the last 28 days (finding 18.9, also in `licenses.csv`; Info, a cost to reclaim and not a security gap) and how last month's credits were funded (finding 15.2, also in `credit-consumption.csv`). Prices are not in the review: take those from your agreement, Azure Cost Management and the billing pages of the Microsoft 365 admin center.

These files name people. Store and share them like the rest of the folder. `-SkipHandoff` and `-Profile Quick` do not write the work item and owner files.

The suggested owner roles are a starting point. To decide which team is Responsible and Accountable for each kind of agent work, and which Microsoft tool or admin center it is done in, you can use the independent [Agent Governance Navigator](https://akadrno.github.io/agent-governance-navigator-site/#/governance) (its RACI builder) alongside this report. It is a third-party web tool by GitHub user akadrno, not part of this script and not a Microsoft product; the report only links to it and the review never contacts it.

## 4. Decide on each gap: fix it or accept it

- **Fix it**: follow the finding's Do text and its Microsoft Learn links in **All findings**.
- **Accept it on purpose** (for example a public FAQ agent that does not ask users to sign in): record it in an exceptions file with a reason, an owner and an expiry date, and run again with `-ExceptionsPath`. Start from [exceptions-template.csv](exceptions-template.csv) and copy each `Id` and `Title` from `findings.csv`. The finding leaves the score, the **What do I do** list on the Summary and the roadmap, and stays visible in **Accepted risks** and `accepted-risks.csv` until it expires. Its expiry date also appears under **Dates that matter** on the Summary. See [Accepting a risk](../README.md#accepting-a-risk).

An accepted risk is a decision, not a fix. Review the file at least every quarter and keep it under version control.

## 5. Track change over time

Run the review again each month and keep the `PPCS-Review-*` folders side by side in one parent folder. At the end of each run the script finds the earlier runs of the same tenant and writes `drift-report.html`: the score and risk trends, controls that got worse, and changes to tenant settings, data policies, admin role members, environments and agents. The maturity band on the **Summary** then shows the change in points since the last run. For a single comparison with one earlier run, pass it with `-BaselinePath` to get **Since last run**. See [Tenant configuration drift](../README.md#tenant-configuration-drift).

## 6. Share safely

- Run again with `-Redact` (and `-RedactionMapPath` with a file **outside** the output folder, if you want to un-redact later). Names, accounts, IDs and URLs are replaced by consistent pseudonyms in every file. Read the files before you send them: redaction is best effort.
- Give leaders the executive overview or the deck. Keep the unredacted folder private.
- To share on paper or as a PDF, run with `-Format Pdf` (add `-Redact` first when the copy leaves your organization, and `-PdfPageSize A4` for A4 paper): the script prints `report.pdf` (the whole report, each topic on its own sheet, starting with a line that says Redacted for sharing), `executive-overview.pdf` (the short copy) and `drift-report.pdf` from the redacted pages. It needs Microsoft Edge, Google Chrome or Chromium on the computer that runs the script, and it is not part of `-Format All`, so add it (`-Format All,Pdf`). Without a browser, print from the redacted `report.html` instead: **Print this page** prints the page you are on, **Print everything** prints every page, and `executive-overview.html` is the short copy; choose Save as PDF in the print dialog. A printout is black on white and leaves out the buttons. See [PDF files](../README.md#pdf-files).
- The console and PowerShell transcripts are not redacted.

See [Sharing a report safely](../README.md#sharing-a-report-safely).

## 7. Run it in a pipeline

`-FailOn High` ends the run with exit code 2 when an open gap is High or Critical and 3 when the tenant could not be rated. Add `-Quiet` for a short log and `-Format Html` if you only need the page. Nobody can enter a device code in a pipeline, so sign in as an application (`-AuthMethod Certificate` or `ClientSecret`, with the secret in an environment variable; it reads only what the application was given, and the rest is Not verified), or use `-AuthMethod Az` with a session that is already signed in, or a token. See [Unattended sign-in as an application](service-principal.md) and [Running in a pipeline](../README.md#running-in-a-pipeline).

To run the review every month or week and be told when something needs attention, use a scheduled task or pipeline with the alert companion: [Running the review on a schedule, and getting alerts](scheduling.md) has the templates, the exit codes and what to do with an alert.

## If you see X, do Y

| You see | What it means | Do |
|---|---|---|
| **Not verified** | The data could not be read. | Open **Appendix > Getting more coverage**; the first group adds the most coverage. Do not read it as a pass. |
| **Not read** (Estate, Spend and capacity, People and access) | The page could not read that source, or the service does not return it. It is never counted as 0. | Open **What this page read** at the end of the page: it lists each source, whether it was read and what is missing. |
| A number with a plus sign (for example `12+`) | A floor: at least that many, because a source was only partly read or the service cuts a count. | Treat it as a minimum. |
| **Incomplete**, **Not reliable**, **Failed** or **Not rated** | The run could not read enough: 25% or more of the checks could not be verified, Critical or High checks could not be verified, the inventory was empty or refused, most calls failed, or fewer than 10 checks were scored. | Fix access and run again: step 1 above and [troubleshooting](troubleshooting.md). |
| **Sample** (confidence) | A scan limit or sampling covered only part of the tenant. | Run again with the limit at `0` (the default) to scan everything. |
| **Heuristic** (Pattern match in the HTML report) | Pattern-based detection, such as secret scanning. | Verify before you report it. |
| **Accepted risk** | A gap the customer accepted. | Check its owner and expiry in **Accepted risks**. |
| **Manual** | The script cannot test it. | Review it by hand: **Manual checks** says what to check and how. |
| **Info** with a "Recommended" action | An optional feature each customer decides on. It is never a gap. | Decide; see **Decisions for you** on the Summary. |
| **Copy failed** on **Copy as ticket** or **Copy link** | The browser refused to write to the clipboard. | For a ticket the text is shown selected under the button: press Ctrl+C. For a link the report opens the finding: copy its address from the address bar. |
