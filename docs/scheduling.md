# Running the review on a schedule, and getting alerts

The review is most useful when it repeats: the drift report and the maturity trend need earlier runs, and a risk that appeared last Tuesday should not wait for the next person to open a report. This page shows how to run the review every month or week and be told when something needs attention. It covers Windows Task Scheduler, GitHub Actions, Azure DevOps and, as examples only, cron and systemd on Linux and macOS, and the alert companion that works with all of them.

Nothing on this page changes the review script. The companions in the `companions` folder never sign in, never call a Microsoft service and never change a tenant.

| File | What it does |
|---|---|
| [`companions/Send-PPCSAlert.ps1`](../companions/Send-PPCSAlert.ps1) | Reads a finished run folder and decides whether to alert. Always writes `alert.json` and `alert.md`. Can post a short message to a Microsoft Teams workflow, a Slack incoming webhook or any endpoint that takes JSON. It is a dry run until you pass `-Send`. |
| [`companions/Register-PPCSSchedule.ps1`](../companions/Register-PPCSSchedule.ps1) | Windows only. Registers (or removes) a Task Scheduler task that runs the review every month or week, with no secret in the task, and optionally the alert after it and a watchdog for "the schedule stopped". It changes only the Task Scheduler of the computer it runs on. |
| [`companions/templates/goverview-review.github-actions.yml.template`](../companions/templates/goverview-review.github-actions.yml.template) | A GitHub Actions workflow to copy into your own private repository. |
| [`companions/templates/goverview-review.azure-pipelines.yml.template`](../companions/templates/goverview-review.azure-pipelines.yml.template) | An Azure DevOps pipeline to copy into your own repository. |

The review signs in without a person through a certificate (recommended), a client secret or an `Az.Accounts` session: [service-principal.md](service-principal.md) explains how to create the app registration and what it can and cannot read. Everything below uses those methods through `-AuthMethod Certificate`, `-AuthMethod ClientSecret` or `-AuthMethod Az`. Nothing here stores a secret in a task, a template or a file of this repository.

## Contents

1. [Choose a schedule, and keep the run folders side by side](#1-choose-a-schedule-and-keep-the-run-folders-side-by-side)
2. [Exit codes](#2-exit-codes)
3. [The alert: what it decides and what it writes](#3-the-alert-what-it-decides-and-what-it-writes)
4. [Delivering the alert: Teams, Slack, a generic webhook and email](#4-delivering-the-alert-teams-slack-a-generic-webhook-and-email)
5. [Windows: Task Scheduler](#5-windows-task-scheduler)
6. [GitHub Actions and Azure DevOps](#6-github-actions-and-azure-devops)
7. [Linux and macOS: cron and systemd timers](#7-linux-and-macos-cron-and-systemd-timers)
8. [What to do with an alert](#8-what-to-do-with-an-alert)
9. [Store the outputs safely, and how long to keep them](#9-store-the-outputs-safely-and-how-long-to-keep-them)
10. [The watchdog: when the schedule itself stops](#10-the-watchdog-when-the-schedule-itself-stops)
11. [Many tenants](#11-many-tenants)
12. [Parameter reference](#12-parameter-reference)
13. [What is tested, and what is not](#13-what-is-tested-and-what-is-not)

## 1. Choose a schedule, and keep the run folders side by side

| Situation | Schedule | Alert settings |
|---|---|---|
| Ongoing governance of a tenant that changes slowly | **Monthly**, early on day 1 or on a fixed working day | The defaults. The watchdog limit of 35 days (`-MaxRunAgeDays`) fits a monthly run. |
| A tenant that is changing fast (a migration, a new agent program, a recent incident), or a customer that wants to see progress | **Weekly** | `-MaxRunAgeDays 10`, and maybe `-ScoreDropPoints 3` |
| Many tenants | One task for each tenant, spread over the night with `-RandomDelayMinutes` | See [Many tenants](#11-many-tenants) |

Do not schedule it more often than weekly. A review of a large tenant runs for hours (see **What it costs** under [Scan limits and large tenants](../README.md#scan-limits-and-large-tenants) in the README), and the drift report compares runs, not minutes.

**Keep the run folders side by side.** The review writes each run to its own folder, `PPCS-Review-<yyyyMMdd-HHmmss>`, and the drift report finds the earlier runs of the same tenant next to it (see [Tenant configuration drift](../README.md#tenant-configuration-drift)). The alert uses the same rule to find the previous run. So keep one folder for each tenant and let every run write into it:

```text
D:\Reviews\
  contoso\
    PPCS-Review-20261014-052300\
    PPCS-Review-20261114-052300\
    PPCS-Review-20261214-052300\    <- the newest run
  fabrikam\
    PPCS-Review-20261201-060000\
```

- The layout is `<root>\<tenant>\PPCS-Review-<timestamp>`. `Register-PPCSSchedule.ps1` and both templates produce it. If the runs live somewhere else, point the review at them with `-HistoryPath` and the alert with `-HistoryPath` or `-PreviousRunPath`.
- Do not mix tenants in one folder. The drift report and the alert ignore a run of another tenant, but the alert says in its notes that the folder holds more than one tenant.
- Do not use `-Redact` for the scheduled run. A run made with `-Redact` is not used as the previous run (its pseudonyms change from run to run, so nothing can be compared), and the alert does not compare the findings of a redacted run. Make a redacted copy of a run when you need to share it.
- A runner that starts empty every time (a hosted GitHub Actions or Azure DevOps agent) has no earlier runs, so the drift report is not written and the rules that compare runs are listed as not evaluated. The templates have optional steps that restore the earlier runs from, and publish the new one to, an access-controlled location. See [GitHub Actions and Azure DevOps](#6-github-actions-and-azure-devops).

## 2. Exit codes

**The review** (`Invoke-PPCSReview.ps1`). See [Running in a pipeline](../README.md#running-in-a-pipeline) for the full text.

| Exit code | Meaning |
|---|---|
| `0` | The review finished and, with `-FailOn`, no open gap reached the level. Always the result without `-FailOn`. |
| `1` | The review stopped with an error (a sign-in that failed, a bad path, an expired token). |
| `2` | `-FailOn <level>` found an open gap at that severity or higher. The reports are written. |
| `3` | `-FailOn` found no gap, but the tenant could not be rated (fewer than 10 scored checks returned a result). The reports are written. |

**The alert** (`Send-PPCSAlert.ps1`). The exit code follows the decision in a dry run too, so a pipeline can test it without posting anything.

| Exit code | Meaning |
|---|---|
| `0` | Nothing to alert. `alert.json` and `alert.md` are written anyway. |
| `10` | An alert was raised (and, with `-Send`, delivered). This is a result, not an error. |
| `1` | An error: a folder that does not exist, a `run-summary.json` that cannot be read, a bad parameter, or a delivery that failed (no webhook address, an address that is not https, an answer that was not a success after the retries). |

**In Task Scheduler** "Last Run Result" shows the exit code of the last action of the task. With `-Alert` the task has two actions (the review, then the alert) and both run even when the first ends with a non-zero code, so the result shows the alert's code (`0`, `10` or `1`). The review's own code is in `run-summary.json` (`Gate.ExitCode`) and in the log. In a pipeline, the templates run the alert step after the review step whatever the review returned, turn an alert (`10`) into a warning, and fail the job at the end when the review's gate failed (`2` or `3`).

## 3. The alert: what it decides and what it writes

`Send-PPCSAlert.ps1` reads one run folder (`run-summary.json`, `findings.json`, `drift-changes.csv` and `drift-history.csv`) and the previous run of the same tenant. Pass `-RunPath` a run folder, or the folder that holds the runs of one tenant (the newest run in it is used). It raises an alert when any selected rule fires:

| Rule | Fires when | Change it with |
|---|---|---|
| `Outcome` | The run outcome is `INCOMPLETE`, `FAILED` or `NOT RELIABLE` (not `OK`). | `-OutcomeLevel Unreliable` leaves `INCOMPLETE` alone, for a tenant whose access you cannot widen. |
| `Gate` | The `-FailOn` gate of the review failed. Needs `-FailOn` in the review command. | The `-FailOn` level of the review. |
| `NewFindings` | A Critical or High finding is new or got worse since the previous run. | `-NewFindingSeverity` (default `Critical`, `High`). |
| `ScoreDrop` | The maturity score dropped by 5 points or more since the previous run. | `-ScoreDropPoints`. |
| `Age` | The newest run is older than 35 days. This is the watchdog for "the schedule stopped". | `-MaxRunAgeDays`; `-Rule Age` runs only this rule. |

`-Rule` chooses which rules apply (default: all five).

- **Not evaluated is not a pass.** A rule that cannot be evaluated (the first run has nothing to compare with, the review ran without `-FailOn`, an older script version wrote no `Gate` block) is listed under "Not evaluated" in `alert.md`, with what to do. A rule that is quiet because it could not look is never reported as OK.
- **The previous run** is found next to the run the way the drift report finds it: a folder with a `run-summary.json` for the same tenant, not made with `-Redact`, dated before this run. Use `-HistoryPath` to look in another folder, or `-PreviousRunPath` to name it. Without a previous run the score change is read from `drift-history.csv` (the row before this run), and new findings from the latest comparison in `drift-changes.csv`.
- **New findings** are the controls of the latest comparison that are a new problem, whose accepted risk lapsed, or that got worse, at the severities you set. A finding that was fixed and comes back counts as new. When scan coverage changed between the two runs the notes say so, because some "new" findings then come from a bigger scan and not from a change in the tenant.

**What it writes.** `alert.json` (version 1: the decision, the rules with their status and text, the reasons, up to five findings, the counts, and what happened to the delivery) and `alert.md` are always written, also when nothing needs an alert, to `-OutputPath` (default: the run folder). `alert.md` is plain text with counts, finding IDs and titles only, so a pipeline can mail it with its own mail task. Neither file nor the message holds an object name, an account name, a tenant ID, a folder path or the webhook address. The customer name is left out unless you pass `-IncludeCustomerName`, and a link to the report is added only when you pass `-ReportUrl`. Finding titles are cleaned of markup, links, accounts and IDs, and the title of finding 4.3 loses the name of the data policy it contains.

**A dry run is the default.** Without `-Send` the script prints the decision and the payload that `-Send` would post, writes the two files and posts nothing. `-WhatIf` also skips writing the files (the exit code is the same). This is the dry run for the sample report, a made-up tenant (the line that says when the run was made depends on the day you run it; `-AsOf` fixes the day):

```text
GOVerview alert check
Run: generated 2026-12-14 10:00 UTC, 6.1 days before this check.
Decision: ALERT (exit code 10)
Verdict: Critical risk: 15 urgent fixes and 28 high-risk fixes are open.

  Outcome      FIRED          The run outcome is INCOMPLETE (5 Critical or High checks could not be verified; a scan limit cut 1 step short).
  Gate         not evaluated  The review was started without -FailOn, so there is no gate to read. Add -FailOn High (or another level) to the review command to use this rule.
  NewFindings  ok             No Critical or High finding is new or got worse since 2026-11-14.
  ScoreDrop    ok             The maturity score is 62 (+4 since 2026-11-14); the rule fires at a drop of 5.
  Age          ok             The newest run is 6.1 days old (the limit is 35).

Top findings
  2.1 Global Administrator: active members (Critical)
  3.5 Unmanaged developer environments (deprecation) (Critical)
  4.7 Unauthenticated agent chat connector blocked by a tenant-scoped policy (Critical)
  5.1 Conditional Access requires MFA for all apps or targets Power Platform (Critical)
  8.2 Flows started by an HTTP request trigger (Critical)

Delivery: dry run, nothing was sent (add -Send to post it). Target Generic. PPCS_ALERT_WEBHOOK is not set.
```

The message is minimal on purpose: the verdict, the outcome, the score and its change, the counts of urgent and high-risk fixes and of new findings, why the alert was raised, and the five most important findings with their IDs and titles. The first ones are the new findings, then the most urgent open gaps.

## 4. Delivering the alert: Teams, Slack, a generic webhook and email

The webhook address is a secret: anyone who has it can post to your channel. The script therefore reads it **only** from the environment variable `PPCS_ALERT_WEBHOOK` (there is no parameter for it, so it can never appear in a command line, a task definition or a log), accepts only `https://` addresses without a user name or password, never prints it (the console shows only its host name), does not follow a redirect, stops waiting after `-TimeoutSec` seconds (default 30), and retries a throttled (`429`) or failed (`5xx`) answer at most twice, waiting for the time of the `Retry-After` header (never more than 120 seconds; 2 and then 4 seconds when there is none). A timeout or a network error is not retried. Treat the value like a password: store it in your pipeline's secret store, a vault or the protected environment of the account that runs the task (see [Windows: Task Scheduler](#5-windows-task-scheduler)).

```powershell
$env:PPCS_ALERT_WEBHOOK = Read-Host 'Webhook address'          # this session only
.\companions\Send-PPCSAlert.ps1 -RunPath D:\Reviews\contoso -Target Teams -Send
```

### Microsoft Teams (Workflows)

Use `-Target Teams`. The script posts a message with one Adaptive Card (version 1.2) to a **Workflows** webhook.

1. In Teams, go to the team and channel that should receive the alerts, select **More options (...)** next to the channel, select **Workflows** and choose the template **Send webhook alerts to a channel** (or **Send webhook alerts to a chat** for a chat). Its trigger is **When a Teams webhook request is received**. Do not choose the variants for specific people or for people in your organization: they need an authorization token that the script does not send, so use the template that lets anyone with the link post.
2. Copy the HTTP POST URL that the workflow shows and keep it as `PPCS_ALERT_WEBHOOK`. The URL is the only protection of the workflow: do not paste it in a chat, a wiki or a ticket, and create a new one if it leaks.
3. Run `Send-PPCSAlert.ps1 -Target Teams -Send` once on a run that raises an alert (for example `-ScoreDropPoints 1` or `-Rule Age -MaxRunAgeDays 0.01`) and check the channel. The message appears under the name of the Workflows bot.

Good to know: the older **Office 365 connector** webhooks of Teams (the Incoming Webhook connector with `webhook.office.com` addresses) were retired in May 2026, so the script does not support them; use a workflow. A Teams webhook workflow accepts a message of up to 28 KB (the alert is a few KB) and throttles above about four requests per second (the alert sends one). The card has an **Open the report** button only when you pass `-ReportUrl`, because the workflow supports `Action.OpenUrl` but not `Action.Submit`. Sources: [Create an Incoming Webhook](https://learn.microsoft.com/en-us/microsoftteams/platform/webhooks-and-connectors/how-to/add-incoming-webhook) (which also announces the retirement of the connectors), [Send messages in Teams using incoming webhooks](https://support.microsoft.com/en-us/office/send-messages-in-teams-using-incoming-webhooks-323660ec-12ca-40b1-a1d3-a3df47e808c4) and the [Microsoft Teams connector reference](https://learn.microsoft.com/en-us/connectors/teams/).

### Slack

Use `-Target Slack`. Create an app with **Incoming Webhooks** (see [Sending messages using incoming webhooks](https://docs.slack.dev/messaging/sending-messages-using-incoming-webhooks)), add it to the channel and keep the webhook URL (`https://hooks.slack.com/services/T.../B.../...`; GovSlack uses `slack-gov.com`) as `PPCS_ALERT_WEBHOOK`. The script posts `{ "text": ... }` in Slack's text format. Slack answers `ok` with HTTP 200; when it refuses, the console shows its error code (for example `invalid_payload`, `no_service` or `channel_is_archived`). Slack revokes a webhook URL that it finds published in a public place.

### A generic JSON webhook

Use `-Target Generic` (the default) for any service that takes a JSON object: a POST with `Content-Type: application/json; charset=utf-8` and this body (the `Customer` and `ReportUrl` properties exist only when you pass `-IncludeCustomerName` and `-ReportUrl`):

```json
{
  "Source": "GOVerview",
  "Alert": true,
  "Verdict": "Critical risk: 15 urgent fixes and 28 high-risk fixes are open.",
  "Outcome": "INCOMPLETE",
  "Score": 62,
  "ScoreChange": 4,
  "Counts": { "UrgentFixes": 15, "HighRiskFixes": 28, "NewFindings": 0 },
  "Reasons": [ "The run outcome is INCOMPLETE (5 Critical or High checks could not be verified; a scan limit cut 1 step short)." ],
  "TopFindings": [ { "Id": "2.1", "Title": "Global Administrator: active members", "Severity": "Critical", "New": false } ]
}
```

### Email

Email is not built in, so that no mail server, address or password is ever configured in a companion. Use the mail task of your pipeline or scheduler: run `Send-PPCSAlert.ps1` without `-Send`, and when the exit code is `10` mail the contents of `alert.md` (plain text: counts, finding IDs and titles only) from the run folder. The exit code (`0`, `10`, `1`) is what the pipeline tests.

## 5. Windows: Task Scheduler

`Register-PPCSSchedule.ps1` registers a task that runs `pwsh -NoProfile -NonInteractive -File Invoke-PPCSReview.ps1 ...` in the folder `<OutputRoot>\<slug>`, so every run writes its own `PPCS-Review-<timestamp>` folder next to the earlier ones. It uses the Task Scheduler XML schema with `Register-ScheduledTask -Xml`, because `New-ScheduledTaskTrigger` has no monthly trigger. Start with `-WhatIf`: it shows the task and its command lines, and registers nothing and creates no folder.

```powershell
# 1. Look at it first (nothing is registered or created)
.\companions\Register-PPCSSchedule.ps1 -TenantId contoso.onmicrosoft.com -AuthMethod Certificate `
    -ClientId 00000000-0000-0000-0000-000000000000 -CertificateThumbprint 0123456789ABCDEF0123456789ABCDEF01234567 `
    -OutputRoot D:\Reviews -FailOn High -Alert -AlertTarget Teams -WatchdogDays 40 -WhatIf

# 2. Register it: the same command without -WhatIf
# 3. Try it now, and look at the result
Start-ScheduledTask -TaskPath '\GOVerview\' -TaskName 'GOVerview review - contoso'
schtasks /query /tn "\GOVerview\GOVerview review - contoso" /v /fo list

# 4. Remove it again (the run folders are never deleted)
.\companions\Register-PPCSSchedule.ps1 -Unregister -Slug contoso
```

What it registers:

- **The task** `\GOVerview\GOVerview review - <slug>`, monthly (`-Frequency Monthly`, the default, on `-DayOfMonth` 1 to 28 or `Last`) or weekly (`-Frequency Weekly` on `-DayOfWeek`), at `-At` local time (default 06:00; it keeps its local time through daylight saving changes), with a random delay of up to `-RandomDelayMinutes`, a time limit of `-TimeLimitHours` (default 4; a tenant with 500 environments can need about 2.5 hours), no second instance, and "run as soon as possible after a missed start". `-WhatIf` prints the date of the first run. `-FailOn` is passed to the review.
- **With `-Alert`**, a second action that runs `Send-PPCSAlert.ps1 -RunPath <OutputRoot>\<slug> -Target <AlertTarget> -Send -MaxRunAgeDays 1` after the review. The age limit of one day makes a missing new run an alert too (the review failed or was cut by the time limit); give your own `-MaxRunAgeDays` with `-AlertArgument` to change it, for example `-AlertArgument '-ScoreDropPoints','3'`. `-AlertTarget` is required with `-Alert`.
- **With `-WatchdogDays N`**, a second, daily task `GOVerview review - <slug> (watchdog)` at `-WatchdogAt` (default 08:00) that runs only the `Age` rule: it alerts when the newest run is older than N days. Use about 40 for a monthly schedule and 10 for a weekly one. See [The watchdog](#10-the-watchdog-when-the-schedule-itself-stops).
- **Extra arguments** for the review with `-ReviewArgument` (for example `-ReviewArgument '-Profile','Quick'`). Never put a secret in an argument: a command line is visible to every user of the computer.
- **`-TaskName`, `-TaskPath` and `-Slug`** name the task, its Task Scheduler folder and the tenant folder. `-PwshPath` and `-ScriptPath` name PowerShell 7 and the review script when the defaults (the `pwsh.exe` on the path, and `Invoke-PPCSReview.ps1` next to the `companions` folder) are not right. Use a PowerShell path that does not change when PowerShell updates (the MSI install in `C:\Program Files\PowerShell\7`): the versioned folder of the Store package breaks the task at the next update, and the script warns about it. `-PassThru` returns the plan, including the XML, as an object.

**No secret is stored in the task.** The definition holds the tenant, the client ID, a certificate thumbprint or path, folders and switches, and nothing else.

- **Certificate sign-in is the recommended unattended method** (`-AuthMethod Certificate` with `-CertificateThumbprint`): the private key stays in a certificate store and never in the task, and the task itself needs no password. Install the certificate where [service-principal.md](service-principal.md) says the review looks for it, mark the private key not exportable when you import it, and give the thumbprint. Which logon type below can use which store was not verified here, so test the first run (see the table). A certificate file given with `-CertificatePath` needs its password in the environment variable `PPCS_CERTIFICATE_PASSWORD` of that account, which is a secret again, so prefer the store.
- **The client-secret route** (`-AuthMethod ClientSecret`) reads `PPCS_CLIENT_SECRET` from the environment of the account that runs the task, and the alert reads `PPCS_ALERT_WEBHOOK` the same way. The script only checks that the variable exists and warns when it does not; it never reads, prints or stores the value. A user-level environment variable (`[Environment]::SetEnvironmentVariable('PPCS_CLIENT_SECRET', $value, 'User')`, run as that account) lives in that account's registry hive: it is readable by that account and by local administrators, so protect it like a password:
  - use a dedicated account for the task that is not a person, has no other rights and cannot log on interactively;
  - restrict who may log on to the computer and who is a local administrator, and encrypt the disk (BitLocker);
  - give the app registration a short-lived secret (months, not years), rotate it, and keep the value in a vault (Azure Key Vault, a password manager) and never in a script, a ticket or a chat;
  - if the vault is the source, start the review from a small wrapper script of your own that fetches the secret, sets the variable for that process only and starts the review, and register that wrapper instead with `-ScriptPath` (the wrapper must take the same parameters as the review and pass them on).
- `-AuthMethod Az` needs an `Az.Accounts` session that is already signed in for that account. See [service-principal.md](service-principal.md) for what each identity can read.

**Who runs the task.** The default logon type is `Interactive` for the current user: no password is needed and nothing is stored, but the task runs only while that user is logged on (a run that is missed starts when the user next logs on). For a task that runs when nobody is logged on:

| `-LogonType` | What it needs | Limits |
|---|---|---|
| `Interactive` (default) | The current user, no password. | Runs only while the user is logged on. |
| `S4U` | The account needs the "Log on as a batch job" right. No password is stored. | Microsoft documents that an S4U logon has no access to the network or to encrypted files, so a share that needs the user's credentials is out. Whether the private key of a certificate in the user's own store can be used is **not verified here**: test the first run by hand before you rely on it, and use `Password` if it fails. |
| `Password` with `-Credential` | The account's password, passed once to Task Scheduler (never in the task definition; Windows keeps it). The account needs "Log on as a batch job". | The task stops working when the password changes. |

`S4U` and `Password` were not exercised on the computer where this was written (registering an `S4U` task there was refused with "Access is denied" for a standard domain account); the plan and the XML are tested, and the registration is tested with `Interactive` only. Check the first run of an `S4U` or `Password` task by hand.

**Check on it.** `Get-ScheduledTaskInfo` and the Task Scheduler window show the last run and its result; for a task registered from XML `Get-ScheduledTaskInfo` can show the next run time shifted by your UTC offset on some computers, while `schtasks /query /tn "<path><name>" /v /fo list` and the window show the right local time. Remember that "Last Run Result" is the exit code of the last action (see [Exit codes](#2-exit-codes)).

## 6. GitHub Actions and Azure DevOps

Both templates live under `companions/templates` with the ending `.template`, which is where GitHub does not run workflows and Azure DevOps does not look for pipelines. Copy one into your **own** repository, as the comment at the top of the file says, and read the comments first: they are the instructions. Both use `-AuthMethod Certificate` (recommended) and show `-AuthMethod ClientSecret` and `-AuthMethod Az` as commented alternatives; [service-principal.md](service-principal.md) explains the app registration.

**Where the data goes.** The run folder holds tenant data (the names of users, environments, agents, apps and flows). A pipeline artifact can be read by everyone who can read the repository or the pipeline run, and in a public GitHub repository that is every signed-in GitHub user. So: use a private repository, give the repository or project to the governance team only, keep the artifact for a few days (the GitHub template keeps it for 7), and publish the run folder to a location that only that team can read when it must be kept longer. Each template has that step ready as a commented example (**publish to an access-controlled location**: an Azure Blob Storage container, a file share, a document library) that also restores the earlier runs before the next review, so the drift report and the alert rules that compare runs work.

| | GitHub Actions | Azure DevOps |
|---|---|---|
| File | [`goverview-review.github-actions.yml.template`](../companions/templates/goverview-review.github-actions.yml.template), copied to `.github/workflows/goverview-review.yml` | [`goverview-review.azure-pipelines.yml.template`](../companions/templates/goverview-review.azure-pipelines.yml.template), copied to your repository and created as a pipeline from an existing YAML file |
| Schedule | `schedule` (cron, UTC, `23 5 1 * *` = 05:23 on day 1) and `workflow_dispatch` to start it by hand | `schedules` (cron, UTC) with `always: true`, and `trigger: none` and `pr: none` so nothing else starts it |
| Secrets | Repository variables `PPCS_TENANT_ID`, `PPCS_CLIENT_ID`, `PPCS_TENANT_SLUG`; secrets `PPCS_CERTIFICATE_PFX_BASE64`, `PPCS_CERTIFICATE_PASSWORD`, `PPCS_ALERT_WEBHOOK`, used only as `${{ secrets.NAME }}` environment variables of the step that needs them | A variable group `goverview-review` (optionally linked to Azure Key Vault) with the same names, a secure file `goverview-signin.pfx`, and each secret mapped into the environment of the step that needs it |
| Pinning | Actions pinned to a commit SHA, the way `validate.yml` pins `actions/checkout`; the review script is checked out at a commit you have read (`ref:`) | `GOVERVIEW_COMMIT` is the commit of the review script that you have read |
| Permissions | `permissions: contents: read` | Nothing is checked out from your repository (`checkout: none`); the review script is cloned from GitHub at the commit you name |
| Output | `actions/upload-artifact`, kept 7 days, with a warning that it holds tenant data | `PublishPipelineArtifact@1`; how long artifacts are kept is a **project** setting (Project settings > Pipelines > Settings), not a setting of the pipeline |
| Alert | `Send-PPCSAlert.ps1 -Send -MaxRunAgeDays 1`; exit code 10 becomes a warning | The same, with a pipeline warning |
| Gate | The last step fails the job when the review ended with `2` or `3` | The same, as a failed run |

**Both templates** run the alert after the review even when the review failed, and end the review step with an explicit `exit 0` after the exit for code 1 (GitHub and Azure DevOps otherwise end a PowerShell step with the exit code of the last native command, which would turn a gate result into a failed step before the artifact and the alert are done).

**What to know about the schedules.**

- GitHub runs scheduled workflows only from the default branch, in UTC, can start them late at busy times (so the minute is not `0`), and switches a schedule off after 60 days without repository activity in a public repository. A private repository is not affected, but the [watchdog](#10-the-watchdog-when-the-schedule-itself-stops) is still wise.
- Azure DevOps schedules use UTC and run only for the branches listed. A schedule that someone sets in the pipeline's settings page replaces the one in the YAML file.
- Hosted runners and agents start empty and are deleted afterwards, so without the restore and publish steps there is nothing to compare with, and the alert says so (the comparing rules are "not evaluated"). A self-hosted agent with a persistent folder, laid out as in [section 1](#1-choose-a-schedule-and-keep-the-run-folders-side-by-side), does not need them.
- `windows-latest` is the platform the review is tested on. The templates were checked against the documentation of GitHub Actions and Azure Pipelines and by a structural test (see [What is tested](#13-what-is-tested-and-what-is-not)), not by running them on those services.

## 7. Linux and macOS: cron and systemd timers

These are examples only. The review is tested on Windows with PowerShell 7; on Linux it is tested against a mock tenant, and macOS is not tested (see [Supported platforms](../README.md#supported-platforms)). The calendar expressions and the two unit files below were checked with `systemd-analyze calendar` and `systemd-analyze verify`, and the wrapper script with `bash -n`; nothing was run against a live tenant. Both examples call a small wrapper script, which avoids the quoting problems of a crontab line (a `%` is special there) and keeps the timestamped folder name in one place:

```bash
#!/usr/bin/env bash
# /opt/goverview/run-review.sh: one review and one alert check for one tenant (make it executable).
set -u
root=/srv/goverview/contoso                  # <root>/<tenant>: one folder for each tenant, so the runs sit side by side
mkdir -p "$root" && cd "$root" || exit 1
run="$root/PPCS-Review-$(date +%Y%m%d-%H%M%S)"

# Secrets never go in this file. systemd puts the credentials it loaded in files; cron has no secret store,
# so read an environment file that only this account can read (chmod 600) with PPCS_ALERT_WEBHOOK=... in it.
if [ -n "${CREDENTIALS_DIRECTORY:-}" ]; then
  [ -r "$CREDENTIALS_DIRECTORY/alert-webhook" ] && export PPCS_ALERT_WEBHOOK="$(cat "$CREDENTIALS_DIRECTORY/alert-webhook")"
  [ -r "$CREDENTIALS_DIRECTORY/cert-password" ] && export PPCS_CERTIFICATE_PASSWORD="$(cat "$CREDENTIALS_DIRECTORY/cert-password")"
elif [ -r /etc/goverview/contoso.env ]; then
  set -a; . /etc/goverview/contoso.env; set +a
fi

pwsh -NoProfile -File /opt/goverview/Invoke-PPCSReview.ps1 \
  -TenantId contoso.onmicrosoft.com -AuthMethod Certificate -ClientId 00000000-0000-0000-0000-000000000000 \
  -CertificatePath /etc/goverview/contoso.pfx -OutputPath "$run" -FailOn High -Quiet
review=$?

pwsh -NoProfile -File /opt/goverview/companions/Send-PPCSAlert.ps1 \
  -RunPath "$root" -Target Teams -Send -MaxRunAgeDays 1
alert=$?

echo "review exit code $review, alert exit code $alert"
# 2 (gaps found) and 10 (alert raised) are results, not failures of the job itself.
case $review in 0|2) ;; *) exit 1 ;; esac
case $alert in 0|10) ;; *) exit 1 ;; esac
```

**cron** (`crontab -e` for the account that owns the folder):

```text
# minute hour day-of-month month day-of-week  command   (the first day of every month at 05:23, the server's local time)
23 5 1 * *  /opt/goverview/run-review.sh >> /var/log/goverview/contoso.log 2>&1
# the watchdog: every day at 08:15, alert when the newest run is older than 40 days
15 8 * * *  /usr/bin/pwsh -NoProfile -File /opt/goverview/companions/Send-PPCSAlert.ps1 -RunPath /srv/goverview/contoso -Rule Age -MaxRunAgeDays 40 -Target Teams -Send >> /var/log/goverview/contoso-watchdog.log 2>&1
```

The watchdog line needs `PPCS_ALERT_WEBHOOK` too: cron starts it with an almost empty environment, so put `PPCS_ALERT_WEBHOOK` where it can read it (a `chmod 600` file that a small wrapper loads, as above).

**systemd timer** (better than cron: a missed run is caught up, the log is in the journal, and secrets stay out of the environment). The service runs the wrapper; the timer starts the service:

```ini
# /etc/systemd/system/goverview-contoso.service
[Unit]
Description=GOVerview review of contoso
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
User=goverview
ExecStart=/opt/goverview/run-review.sh
TimeoutStartSec=4h
# Secrets as credentials (files under $CREDENTIALS_DIRECTORY, read by the wrapper), not as environment variables:
# systemd advises against environment variables for secrets. LoadCredentialEncrypted= keeps them encrypted at rest.
LoadCredential=alert-webhook:/etc/goverview/credentials/alert-webhook
LoadCredential=cert-password:/etc/goverview/credentials/cert-password
```

```ini
# /etc/systemd/system/goverview-contoso.timer
[Unit]
Description=Monthly GOVerview review of contoso

[Timer]
# 05:23 on day 1 of every month. For a weekly run use: OnCalendar=Mon *-*-* 05:23:00
OnCalendar=*-*-01 05:23:00
# Persistent=true runs a missed start (the computer was off) at the next opportunity.
Persistent=true
RandomizedDelaySec=15min

[Install]
WantedBy=timers.target
```

```text
sudo systemctl daemon-reload
sudo systemctl enable --now goverview-contoso.timer
systemctl list-timers goverview-contoso.timer
systemd-analyze calendar '*-*-01 05:23:00'          # shows when the expression fires next
journalctl -u goverview-contoso.service              # the log of the last runs
```

On macOS cron works too, but launchd is the native scheduler; no launchd example is given here.

## 8. What to do with an alert

An alert says that someone should look, not what to fix: open the report and follow [After the run](after-the-run.md). The reasons in the message tell you where to start.

| The alert says | What to do |
|---|---|
| **The run outcome is `INCOMPLETE`, `NOT RELIABLE` or `FAILED`** | The result cannot be trusted as a clean bill: a check that could not be verified can only add risk. Read the RESULT block and **Appendix > Getting more coverage** in `report.html`, fix the access they name (a role that lapsed, a certificate or secret that expired, a permission that lost consent) and run again. `INCOMPLETE` that you accept (a tenant where you cannot widen the access) is silenced with `-OutcomeLevel Unreliable`. See [Troubleshooting](troubleshooting.md). |
| **The `-FailOn` gate failed** | Open the **What do I do** list on the Summary, or the `Gate.Findings` list in `run-summary.json`: every gap that counted, with its ID, severity and title. Fix it, or accept the risk on purpose with an exceptions file ([Accepting a risk](../README.md#accepting-a-risk)). |
| **New Critical or High findings** | Open `drift-report.html` (or `drift-changes.csv`): it says which control got worse and when. Ask who changed the setting, and fix or accept it. A "new" finding after a change of coverage may be an old one that a bigger scan found. |
| **The maturity score dropped** | The same drift report shows the score trend and which areas moved. A score also drops when accepted risks expire. |
| **The run is older than the limit** | The schedule stopped. Look at the scheduler first: Task Scheduler's last result, the workflow or pipeline history (a GitHub schedule is switched off after 60 days without activity in a public repository), an expired certificate or secret, a disabled account, a computer that is off. Then run the review by hand. |
| **The delivery failed** (exit code 1, `Delivery: failed`) | The review itself is fine. The console says why: no `PPCS_ALERT_WEBHOOK`, an address that is not https, an HTTP 404 (the webhook was deleted: create a new one), a redirect (the address changed), or a timeout. The decision and the reasons are in `alert.json` and `alert.md` all the same. |

## 9. Store the outputs safely, and how long to keep them

- **A run folder is sensitive.** It holds the names of users, environments, apps, flows and agents. Keep the root folder (`D:\Reviews`) on an encrypted volume (BitLocker) with a permission list for the governance team only, not on a shared drive, in a public repository or in a ticket. See [Data handling and safety](../README.md#data-handling-and-safety) and [security.md](security.md).
- **To share, make a copy.** Run the review again by hand with `-Redact`, or hand over the executive overview. The scheduled run must not use `-Redact` (see [section 1](#1-choose-a-schedule-and-keep-the-run-folders-side-by-side)).
- **The alert files are safe to store with the run.** `alert.json` and `alert.md` hold counts, finding IDs and cleaned titles only. The alert never holds a name, an account, a tenant ID or the webhook address.
- **Retention.** Keep as many runs as the drift report should compare (`-MaxHistoryRuns` is 24 by default, two years of monthly runs) and no more. The companions never delete a run folder; prune by hand or with a job of your own, and always with `-WhatIf` first:

  ```powershell
  # runs older than 25 months in one tenant folder (check the list, then remove -WhatIf)
  Get-ChildItem D:\Reviews\contoso -Directory -Filter 'PPCS-Review-*' |
      Where-Object LastWriteTime -lt (Get-Date).AddMonths(-25) | Remove-Item -Recurse -WhatIf
  ```

- **Pipelines.** Keep the artifact short (7 days in the GitHub template) and publish the run folder to the access-controlled location when it must be kept. Never print a secret, and never pass one on a command line: the templates map each secret into the environment of the one step that needs it.
- **Secrets.** The webhook address, the client secret and the certificate password are secrets. Keep them in a vault or the pipeline's secret store, rotate them on a schedule, and create a new webhook when one leaks.

## 10. The watchdog: when the schedule itself stops

An alert can only come from a run. If the schedule stops (the computer is off, the task is disabled, the certificate expired, a GitHub schedule was switched off), nothing runs and nothing says so. The `Age` rule is the watchdog: it alerts when the newest run in a tenant folder is older than `-MaxRunAgeDays` (default 35, for a monthly schedule; use about 10 for a weekly one), and when the folder holds no run at all.

```powershell
.\companions\Send-PPCSAlert.ps1 -RunPath D:\Reviews\contoso -Rule Age -MaxRunAgeDays 40 -Target Teams -Send
```

- Run it **on its own schedule**, daily. `Register-PPCSSchedule.ps1 -WatchdogDays 40 -AlertTarget Teams` registers it as a second task.
- The best watchdog runs **somewhere else** than the thing it watches: a watchdog on the computer that stopped stops with it. Give it a different computer, a pipeline or a monitoring tool that can read the same folder (or the copy in the access-controlled location).
- In a pipeline, each run's alert step also uses `-MaxRunAgeDays 1`, so a run that failed before it wrote a new folder is itself an alert.

## 11. Many tenants

- Give each tenant its own folder, `<root>\<tenant>\PPCS-Review-<timestamp>`, and its own task (section 5), spread over the night with `-RandomDelayMinutes` so that the reviews do not all start together. Each tenant has to consent to the app registration you use ([service-principal.md](service-principal.md)), and a credential that belongs to one tenant only is easier to rotate, and safer, than one that opens several customers' data.
- The portfolio script `companions/Invoke-PPCSPortfolio.ps1` ranks the latest review of every tenant on one page. Keep the run folders in the layout above so that it and the alert read the same folders ([portfolio.md](portfolio.md) has its parameters). To keep a work item tracker in step after each review, run `companions/Publish-PPCSWorkItems.ps1` (a dry run first): see [trackers.md](trackers.md).
- Send the alert for each tenant folder, so that the right team hears about the right tenant. Each call reads its address from `PPCS_ALERT_WEBHOOK`, so set the variable before each call from your own secret store. This only illustrates the loop (`Get-TenantWebhook` is a function you write; the addresses must never be in the script):

  ```powershell
  foreach ($tenant in Get-ChildItem D:\Reviews -Directory) {
      $env:PPCS_ALERT_WEBHOOK = Get-TenantWebhook $tenant.Name      # from your vault
      .\companions\Send-PPCSAlert.ps1 -RunPath $tenant.FullName -Target Teams -Send
      if ($LASTEXITCODE -eq 1) { Write-Warning "The alert for $($tenant.Name) failed." }
  }
  Remove-Item Env:\PPCS_ALERT_WEBHOOK
  ```

## 12. Parameter reference

### `Send-PPCSAlert.ps1`

| Parameter | Default | What it does |
|---|---|---|
| `-RunPath` | (required) | A run folder (`PPCS-Review-<timestamp>`), or the folder that holds the runs of one tenant (the newest run is used; a folder with no run at all is an alert for the `Age` rule). |
| `-OutputPath` | the run folder | The folder for `alert.json` and `alert.md`. Created when it does not exist. |
| `-HistoryPath` | the folder that contains the run folder | Where to look for the previous run. |
| `-PreviousRunPath` | (found next to the run) | The previous run, instead of looking for it. It must belong to the same tenant. |
| `-Rule` | all five | Which rules apply: `Outcome`, `Gate`, `NewFindings`, `ScoreDrop`, `Age`. |
| `-OutcomeLevel` | `NotOk` | `NotOk` fires the `Outcome` rule for `INCOMPLETE`, `FAILED` and `NOT RELIABLE`; `Unreliable` only for `FAILED` and `NOT RELIABLE`. |
| `-NewFindingSeverity` | `Critical`, `High` | The severities that count as new findings (`Critical`, `High`, `Medium`, `Low`). |
| `-ScoreDropPoints` | `5` | Fire the `ScoreDrop` rule when the maturity score fell by at least this many points (1 to 100). |
| `-MaxRunAgeDays` | `35` | Fire the `Age` rule when the newest run is older than this many days (can be fractional). |
| `-AsOf` | now | The time the age is measured at, in UTC unless it has an offset. For tests and for replaying history. |
| `-Target` | `Generic` | The payload: `Generic` (JSON), `Teams` (an Adaptive Card for a Workflows webhook) or `Slack` (an incoming webhook message). |
| `-Send` | off | Post the alert to the webhook in `PPCS_ALERT_WEBHOOK`. Without it nothing is posted. |
| `-ReportUrl` | (none) | An https address to add as a link to the report. No token and no signed address in it. |
| `-IncludeCustomerName` | off | Add the customer name of the run to the files and the message. |
| `-TimeoutSec` | `30` | Seconds to wait for the webhook (5 to 300). A timeout is not retried. |
| `-WhatIf` | | Write nothing and post nothing; the exit code still follows the decision. |

### `Register-PPCSSchedule.ps1`

| Parameter | Default | What it does |
|---|---|---|
| `-TenantId` | (required) | The tenant: a domain such as `contoso.onmicrosoft.com`, or a tenant ID. Passed to the review. With `-AuthMethod Certificate` or `ClientSecret` it must be the domain (it has a dot) or the ID: the review refuses `organizations`, `common` and `consumers`, and so does the registrar, so a task cannot end at its first run for that reason. |
| `-AuthMethod` | (required) | `Certificate`, `ClientSecret` or `Az`. |
| `-ClientId` | | The application (client) ID of the app registration. Needed for `Certificate` and `ClientSecret`, refused for `Az`. |
| `-CertificateThumbprint` | | The thumbprint of the certificate (`-AuthMethod Certificate`). The review looks for it in the Current User store of the account that runs the task (`Cert:\CurrentUser\My`) and then in the computer store (`Cert:\LocalMachine\My`). |
| `-CertificatePath` | | A certificate file instead of a thumbprint; its password is read from `PPCS_CERTIFICATE_PASSWORD`. |
| `-OutputRoot` | (required) | The folder that holds one folder for each tenant. Keep it in a protected place. |
| `-Slug` | from `-TenantId` | The tenant folder name: lower-case letters, digits and hyphens (`contoso.onmicrosoft.com` gives `contoso`). |
| `-Frequency` | `Monthly` | `Monthly` or `Weekly`. |
| `-DayOfMonth` | `1` | For a monthly task, 1 to 28 or `Last`. |
| `-DayOfWeek` | `Monday` | For a weekly task. |
| `-At` | `06:00` | The local time of day, `HH:mm`. |
| `-RandomDelayMinutes` | `0` | Spread the start by up to this many minutes (0 to 720). |
| `-TimeLimitHours` | `4` | Stop the review when it runs longer (1 to 72). |
| `-FailOn` | `None` | The `-FailOn` level of the review. The alert's `Gate` rule needs it. |
| `-ReviewArgument` | | More arguments for the review. Never a secret. |
| `-Alert` | off | Run `Send-PPCSAlert.ps1 -Send` after the review. Needs `-AlertTarget`. |
| `-AlertTarget` | | `Teams`, `Slack` or `Generic`. Required with `-Alert` or `-WatchdogDays`. |
| `-AlertArgument` | | More arguments for the alert, for example `'-ScoreDropPoints','3'`. |
| `-WatchdogDays` | `0` | Also register a daily task that alerts when the newest run is older than this many days (0 for none). |
| `-WatchdogAt` | `08:00` | The local time of the watchdog. |
| `-LogonType` | `Interactive` | `Interactive`, `S4U` or `Password` (see section 5). |
| `-Credential` | | The account and its Windows password, for `-LogonType Password`. |
| `-ScriptPath` | next to the `companions` folder | The review script. |
| `-PwshPath` | `pwsh.exe` on the path | The PowerShell 7 executable. Use a path that does not change when PowerShell updates. |
| `-TaskName` | `GOVerview review - <slug>` | The name of the task; the watchdog adds ` (watchdog)`. |
| `-TaskPath` | `\GOVerview\` | The Task Scheduler folder. |
| `-Unregister` | off | Remove the task and its watchdog (name them with `-Slug`, `-TenantId` or `-TaskName`). Run folders are never deleted. |
| `-PassThru` | off | Return the plan, with the XML, as an object. |
| `-WhatIf` | | Show the plan and register nothing. |

## 13. What is tested, and what is not

`tools\Test-ScheduledRuns.ps1` needs no tenant and no internet. It checks the alert decision for each rule (with fixtures built from the sample report), what `alert.json` and `alert.md` hold (and that they do not hold a name, an account or an address), the webhook delivery for the three targets against a server on the loopback address (retries, `Retry-After`, a redirect that is not followed, https only, a dry run that connects nowhere, and an address that never appears in any output), the Task Scheduler XML, the plan and `-WhatIf` of the registration script (and, on Windows, the registration and removal of a real task in a scratch folder of Task Scheduler), and the structure of the two templates.

Not tested, because it needs a live service or another account: posting to a real Teams workflow or Slack webhook (the message formats follow the Microsoft Learn and Slack documentation), running the two templates on GitHub or Azure DevOps, the `S4U` and `Password` logon types, running the cron and systemd examples (their syntax was checked, see [section 7](#7-linux-and-macos-cron-and-systemd-timers)), and the sign-in methods of the review itself.
