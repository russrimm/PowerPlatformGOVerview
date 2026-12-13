# After the run: what to do with the results

Part of [PowerPlatformGOVerview](../README.md). The run is finished and the console printed a RESULT block and a FILES block. Work through these steps in order; each one says where to look. Words are explained in the [glossary](glossary.md), and [the reading guide](reading-guide.md) lists the pages by role. Something looks wrong? See [troubleshooting](troubleshooting.md).

All files are in the run folder, `PPCS-Review-<timestamp>` or the folder you gave with `-OutputPath`. **The folder holds tenant data** (people, environments, agents): store it like any other confidential file.

## 1. Check how far to trust the result (2 minutes)

Read the first word of the RESULT block:

| It says | It means | Do this |
|---|---|---|
| `OK` | No Critical or High check was left unverified. | Go to step 2. |
| `INCOMPLETE` | Critical or High checks could not be verified, or a scan limit cut a step short. | Open **Appendix > Getting more coverage**, fix the first group (a role, a consent, a switch, a limit) and run again. The numbers you have are real but partial. |
| `FAILED` | Most calls failed, so no score is shown. | Fix the connection or the access first: [troubleshooting](troubleshooting.md). |
| `NOT RELIABLE` | The inventory was empty or refused, so most checks had nothing to look at. The score is for reference only. | Check the role (activate PIM first), the tenant and `-TenantId`: [troubleshooting](troubleshooting.md). |

Then check **Summary**. When 25% or more of the checks could not be verified, the rating is marked Provisional: fix the access and run again before you share anything. **Not verified** means unknown, never a pass.

## 2. Read the headline (5 minutes)

1. Open `report.html` (it opens first if you used `-OpenReport`). **Summary** shows the maturity band, the numbers that matter and **Fix these first**; **Start here** shows the 16 highest-value checks.
2. Give leaders `executive-overview.html` or the first slides of `report.pptx`: the overall risk level, how many fixes are urgent (Critical) or high risk (High), who has to act and how much work it is.
3. **Roadmap** puts the same open items in four phases: Contain (days 0-30), Standardize (31-60), Automate and measure, and Optimize.

## 3. Hand the fixes to their owners

1. On the **Summary**, **Fix these first** ranks the open gaps. Each one names a suggested owner role and an effort level (Quick win, Policy or process change, Project): a starting point, so adjust it for your organization.
2. Import the open Fail and Warning findings into your tracker: `workitems-azure-devops.csv` (up to 1,000 work items per file) or `workitems-jira.csv`. One work item per finding, in priority order, with the value, the recommended action, why, the owner role, the effort and Microsoft Learn links.
3. Tell the people who own the at-risk assets: `owner-outreach.csv` has one row per owner with their assets (agents, apps, flows), the reasons and a recommended action. Assets whose owner is unknown or deleted are in one `No owner` row, and owners of disabled accounts come with a reassign step first.

These files name people. Store and share them like the rest of the folder. `-SkipHandoff` and `-Profile Quick` do not write them.

## 4. Decide on each gap: fix it or accept it

- **Fix it**: follow the finding's Do text and its Microsoft Learn links in **All findings**.
- **Accept it on purpose** (for example a public FAQ agent that does not ask users to sign in): record it in an exceptions file with a reason, an owner and an expiry date, and run again with `-ExceptionsPath`. Start from [exceptions-template.csv](exceptions-template.csv) and copy each `Id` and `Title` from `findings.csv`. The finding leaves the score, Fix these first and the roadmap, and stays visible in **Accepted risks** and `accepted-risks.csv` until it expires. See [Accepting a risk](../README.md#accepting-a-risk).

An accepted risk is a decision, not a fix. Review the file at least every quarter and keep it under version control.

## 5. Track change over time

Run the review again each month and keep the `PPCS-Review-*` folders side by side in one parent folder. At the end of each run the script finds the earlier runs of the same tenant and writes `drift-report.html`: the score and risk trends, controls that got worse, and changes to tenant settings, data policies, admin role members, environments and agents. For a single comparison with one earlier run, pass it with `-BaselinePath` to get **Since last run**. See [Tenant configuration drift](../README.md#tenant-configuration-drift).

## 6. Share safely

- Run again with `-Redact` (and `-RedactionMapPath` with a file **outside** the output folder, if you want to un-redact later). Names, accounts, IDs and URLs are replaced by consistent pseudonyms in every file. Read the files before you send them: redaction is best effort.
- Give leaders the executive overview or the deck. Keep the unredacted folder private.
- The console and PowerShell transcripts are not redacted.

See [Sharing a report safely](../README.md#sharing-a-report-safely).

## 7. Run it in a pipeline

`-FailOn High` ends the run with exit code 2 when an open gap is High or Critical and 3 when the tenant could not be rated. Add `-Quiet` for a short log and `-Format Html` if you only need the page. The sign-in is a user's: use `-AuthMethod Az` with a session that is already signed in, or a token. See [Running in a pipeline](../README.md#running-in-a-pipeline).

## If you see X, do Y

| You see | What it means | Do |
|---|---|---|
| **Not verified** | The data could not be read. | Open **Appendix > Getting more coverage**; the first group adds the most coverage. Do not read it as a pass. |
| **Provisional** or **Not rated** | 25% or more checks could not be verified, or fewer than 10 checks were scored. | Fix access and run again. |
| **Sample** (confidence) | A scan limit or sampling covered only part of the tenant. | Run again with the limit at `0` (the default) to scan everything. |
| **Heuristic** (Pattern match in the HTML report) | Pattern-based detection, such as secret scanning. | Verify before you report it. |
| **Accepted risk** | A gap the customer accepted. | Check its owner and expiry in **Accepted risks**. |
| **Manual** | The script cannot test it. | Review it by hand: **Manual checks** says what to check and how. |
| **Info** with a "Recommended" action | An optional feature each customer decides on. It is never a gap. | Decide; see **Decisions for you** on the Summary. |
