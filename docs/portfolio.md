# Reviewing many tenants: the portfolio view

Part of [PowerPlatformGOVerview](../README.md). One review covers one tenant, and the [drift report](../README.md#tenant-configuration-drift) compares the runs of that one tenant. A consultant, a Center of Excellence or an IT group with many customers or business units also needs one page that says **which tenants are worst, which got better or worse, which review is stale and which one failed**. `companions\Invoke-PPCSPortfolio.ps1` (PowerShell 7) writes that page from the review runs you already have, and can also run the reviews for you first.

It is a companion, not part of the review: the review script never starts it, and it never changes a run folder. Words are explained in the [glossary](glossary.md); to publish the result, see [Publishing a run folder or the portfolio](publishing.md).

**The portfolio names your customers and links to their full reports. Treat it as confidential.** Keep it in an access-controlled place and use `-Redact` for anything that leaves the organization (see [Sharing a redacted copy](#sharing-a-redacted-copy)).

## Quick start

```powershell
# 1. Read every run folder under D:\ppcs and write portfolio.html, portfolio.csv and portfolio.json there (no network, no sign-in)
.\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs

# 2. Check the plan for a list of tenants and start nothing
.\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs -ConfigPath .\tenants.json -WhatIf

# 3. Review every tenant of the list, one after the other, then write the portfolio
.\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs -ConfigPath .\tenants.json
```

Open `D:\ppcs\portfolio.html`. It is one file with nothing loaded from outside, no script and a strict Content-Security-Policy (the same approach as `report.html`), so it also works from a file share or when it is sent as an attachment. The links to each tenant's reports are relative: they work while the page and the run folders keep their layout.

## The folder layout

A **run folder** is a folder that holds `run-summary.json`, which every review writes. The script accepts two layouts:

```text
D:\ppcs\                              <- -Path
  contoso\                            <- one folder for each tenant (the runner makes it from the customer name)
    PPCS-Review-20261114-090000\      <- a run folder
    PPCS-Review-20261214-090000\
    last-attempt.json                 <- written by run mode (what the runner did last for this tenant)
  fabrikam\
    PPCS-Review-20261201-060000\
  _logs\                              <- run mode logs (not redacted: do not publish this folder)
  portfolio.html  portfolio.csv  portfolio.json
```

A flat folder of run folders works too, and so does a run folder as `-Path`. The script looks up to three folders below each `-Path` (never inside a run folder, and never through a link such as a junction, so it cannot be steered out of the folder you gave). **It groups runs by the tenant ID that `run-summary.json` records, not by the folder**, so the runs of one tenant are found even when they sit in different folders. The layout `<root>\<tenant>\PPCS-Review-<timestamp>` is the one the [drift report](../README.md#tenant-configuration-drift) already uses (it looks for earlier runs in the folder that holds the output folder), so a tenant folder that holds many runs also gives that tenant its drift report.

For each tenant the **newest** run is its current state and the one before it is its previous state. A run with no readable date is ordered by its file time, and the row says so.

## Aggregate mode (the default)

```powershell
.\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs
.\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs\customers, D:\ppcs\business-units -OutputPath D:\ppcs\portfolio -Sort Change -StaleAfterDays 45
```

| Parameter | Default | What it does |
|---|---|---|
| `-Path` | (required) | The folder or folders that hold the runs. Several folders: an array, or one string separated by semicolons (a `pwsh -File` call cannot pass an array). |
| `-OutputPath` | the first `-Path` | Where `portfolio.html`, `portfolio.csv` and `portfolio.json` are written (created when missing, replaced on every run). It cannot be a run folder. |
| `-StaleAfterDays` | `35` | A run is **Stale** when it is more than this many whole days old (a run that is exactly 35 days old is not). |
| `-Sort` | `Worst` | The order of the rows in all three files: `Worst`, `Customer`, `Score` (lowest first), `Change` (the biggest drop first) or `Age` (the oldest run first). The **Rank** column is always the worst-first rank. |
| `-TopN` | `0` (all) | Show only the first N rows in `portfolio.html`, and say so on the page. The CSV and JSON files and the totals always cover every tenant. |
| `-Redact`, `-RedactionMapPath` | off | Pseudonyms for customers and tenant IDs. See [Sharing a redacted copy](#sharing-a-redacted-copy). |
| `-AsOf` | now | The date and time (UTC) that ages are measured from. Use it to reproduce a page. |
| `-PassThru` | off | Also return one object for each row of `portfolio.csv`. |
| `-WhatIf` | off | Read everything and write nothing. |

What it reads: **only `run-summary.json`** (the shape of [docs\sample-report\run-summary.json](sample-report/run-summary.json)), and `last-attempt.json` that run mode writes. It never reads `findings.json` or the evidence files, so memory stays small for hundreds of tenants (500 made-up tenants with three runs each took about 12 seconds and 45 MB in the test). It reads only fields that exist. An older or partial schema is read as far as it goes: **a field that is missing is blank, never 0**. A folder that cannot be read (a file that is empty, too large (8 MB), not JSON, not a review run summary, or with a run date in the future) is listed as **Could not read** with the reason, and the run carries on. Nothing is skipped silently. It makes no network call and reads or writes no token.

Exit codes: `0` when the portfolio was written, `1` for a mistake in an input or an error (the console says what to do), and in run mode `2` when the portfolio was written but a review failed, timed out or could not start.

## Reading the page and the columns

The page opens with **Portfolio at a glance** (one sentence, then eight numbers, each with a word as well as a color), then the table, then **How to read this page**.

| At a glance | Meaning |
|---|---|
| Tenants | Tenants found (a run folder that could not be read is not a tenant), and how many run folders were read. |
| At Critical or High risk | Rated tenants whose overall risk level is Critical or High. |
| Average maturity score | The average of the scores of the rated tenants. A tenant that is not rated is never counted as 0. |
| Got worse since the previous run | Tenants whose score is lower than in their previous run (and how many improved or stayed the same). |
| Runs older than N days | Stale runs. |
| Incomplete runs | Runs whose outcome is INCOMPLETE. |
| Failed, not reliable or no run | Tenants with no usable result. |
| Run folders that could not be read | Folders listed as Could not read. |

| Column | What it shows |
|---|---|
| **Rank** | Worst first. A run folder that could not be read, a tenant with no run, a failed run, a run that is not reliable and a tenant that was not rated come first, then the rated tenants by risk level (Critical first), urgent fixes, high-risk fixes and the lowest score. A tenant that needs a person never hides at the bottom. |
| **Tenant** | The customer name from the run and the short tenant ID (the full ID is in the tooltip, `portfolio.csv` and `portfolio.json`). |
| **Outcome** | How far to trust the newest run: OK, Incomplete, Failed, Not reliable, or one of three states the portfolio adds: **No run** (the runner tried and no run folder exists), **Could not read** and **Not recorded** (an older run summary with no outcome). The first reason of the run is shown under it. |
| **Maturity** | The overall score (0 to 100) and its band (At risk, Developing, Established, Leading). A failed or not reliable run is **Not rated**: the report says so too, so the portfolio never ranks or averages its score. |
| **Change and history** | A line chart (inline SVG, no script) of the score of up to the last 12 runs, oldest to newest, with the scores as its text, and under it the change in points since the previous run (newest minus previous, only when both runs have a score). A run with no verdict is a gap in the line, never a 0. A run made with another script version or profile is not a like-for-like comparison, and the row says so. |
| **Risk and fixes** | The overall risk level and how many open fixes are urgent (Critical) or high risk (High). |
| **Not verified** | How many checks could not be read, and how many of them are Critical or High. Not verified is never a pass. |
| **Accepted risks** | Gaps the customer accepted on purpose (`-ExceptionsPath`). |
| **Run** | The date of the newest run (UTC), its age, the script version and the profile, a **Stale** chip when the run is older than the limit, and **Last attempt** when the runner tried this tenant after its newest run and the attempt did not finish. |
| **Reports** | Links to `report.html`, `executive-overview.html` and `drift-report.html` of the newest run, for the files that exist. |

`portfolio.csv` has one row for each tenant in the same order, with the columns `Rank`, `Kind`, `Customer`, `TenantId`, `TenantShort`, `RunDate`, `AgeDays`, `Stale`, `ScriptVersion`, `Profile`, `Outcome`, `OutcomeReason`, `Score`, `Band`, `Change`, `PreviousScore`, `PreviousRunDate`, `RiskLevel`, `UrgentFixes`, `HighRiskFixes`, `NotVerified`, `NotVerifiedCriticalHigh`, `AcceptedRisks`, `Runs`, `ScoreHistory` (for example `55 62 n/a 70`), `LastAttempt`, `LastAttemptDate`, `RunFolder`, the three links and `Notes`. `Kind` is `Tenant`, `NoRun` or `Unreadable`. A cell that starts with `=`, `+`, `-`, `@`, a tab or a carriage return gets a leading apostrophe, as in the review's own CSV files, so a customer name cannot start a spreadsheet formula. `portfolio.json` holds the same rows, the score history of each tenant, the totals and the notes. The files are written with a temporary name and moved into place, so a reader never sees half a file.

Every text from a run (a customer name, a reason) is treated as untrusted: control characters and bidirectional marks are removed, long names are cut, and the page encodes every tenant string with the same rules as `report.html`. Folder names are never used to build a file name.

## Run mode: reviewing every tenant of a list

Give `-ConfigPath` a `tenants.json` or `tenants.csv` and the script starts `Invoke-PPCSReview.ps1` for each tenant, then writes the portfolio. `-Path` is the root: each tenant's runs go to `<root>\<slug>\PPCS-Review-<timestamp>`, so the drift feature of the review finds the earlier runs of the same tenant.

```json
{
  "Defaults": {
    "TimeoutMinutes": 180,
    "ReviewArguments": ["-AuthMethod", "Certificate", "-ClientId", "00000000-0000-0000-0000-000000000000", "-CertificateThumbprint", "A1B2C3D4E5F60718293A4B5C6D7E8F9012345678", "-Profile", "Standard"]
  },
  "Tenants": [
    { "TenantId": "contoso.onmicrosoft.com", "CustomerName": "Contoso Energy", "Slug": "contoso" },
    { "TenantId": "5d2f7a1c-3b84-4e6d-9a10-c47e8b2f6d35", "CustomerName": "Fabrikam Test Tenant", "ReviewArguments": ["-SkipDataverse"], "TimeoutMinutes": 90 },
    { "TenantId": "adatum.onmicrosoft.com", "CustomerName": "Adatum", "OutputRoot": "E:\\reviews\\adatum", "Enabled": false }
  ]
}
```

A plain array of tenant objects works too, and so does a CSV file with the columns below (in the `ReviewArguments` cell the parameters are separated by spaces, double quotes group a value that holds spaces, or the cell is a JSON array).

| Field | Meaning |
|---|---|
| `TenantId` (required) | A domain such as `contoso.onmicrosoft.com` or a tenant ID (a GUID). Given as `-TenantId`. |
| `CustomerName` | Given as `-CustomerName`, so it is on the cover of the report. |
| `Slug` | The folder name under the root: lower-case letters, digits and dashes (up to 63 characters). Made from the customer name when it is missing (a second Contoso becomes `contoso-2`), never from raw tenant text. |
| `OutputRoot` | The folder that holds this tenant's runs instead of `<root>\<slug>`. The portfolio reads it too. |
| `ReviewArguments` | An array of extra parameters for the review (`-Profile Quick`, `-AuthMethod Certificate`, `-ClientId <guid>`, `-SkipEntra`, `-FailOn High` and so on). `Defaults.ReviewArguments` comes first for every tenant; a parameter given in both places is refused. |
| `TimeoutMinutes` | Stops this review after that many minutes (0.05 to 2880). Default: `Defaults.TimeoutMinutes`, else `-TenantTimeoutMinutes` (240). |
| `Enabled` | `false` skips the tenant (it is listed in the plan). |

The runner sets `-TenantId`, `-OutputPath` and `-CustomerName` itself, so `ReviewArguments` cannot contain them, nor `-OpenReport`, `-BaselinePath`, `-CheckpointPath`, `-ResumeFrom` or `-RedactionMapPath` (they belong to one tenant at a time). `-Redact` is allowed. The whole file is checked before anything starts, **every problem is listed at once**, and nothing is started on a file with a problem.

### Sign-in and secrets

**The tenant file never holds a secret.** A field or a parameter named like a secret (`ClientSecret`, `Password`, `Token`, `AccessToken`, `ApiKey`, `Credential` and so on) is refused whatever its value, a value that looks like a token, a key, a password or a URL with a password is refused, and the message never repeats the value. `ReviewArguments` may *name* sign-in parameters that are not secret (`-AuthMethod`, `-ClientId`, `-CertificateThumbprint`); a secret comes from the **environment of the process that runs the portfolio script**, which every review inherits:

```powershell
$env:PPCS_CLIENT_SECRET = Read-Host 'Client secret'   # or read it from your secret store; never type it into a file
.\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs -ConfigPath .\tenants.json
```

A review that runs without a person must sign in without one: use a service principal with a certificate or a secret (`-AuthMethod Certificate` or `-AuthMethod ClientSecret`; see [service-principal.md](service-principal.md) for the app registration, the consent in each tenant and the permissions), or an `Az` session that is already signed in (`-AuthMethod Az`). A device code sign-in cannot work here: the code would only reach the log file. When every tenant uses the same app registration, one certificate or one secret serves all of them; when some customers need their own app registration and secret, run the script once for each group, each with its own environment.

### What happens for each tenant

1. The tenant folder is created, and the review starts in **its own `pwsh -NoProfile -NonInteractive -File` process**: the PowerShell 7 that runs the portfolio script, never Windows PowerShell. The review script is the `Invoke-PPCSReview.ps1` next to the `companions` folder; `-ReviewScriptPath` points to another copy (the tests use a stub). Its standard input is closed at once (a question cannot stop it), and it does not inherit `PPCS_DOTSOURCE`.
2. Everything the review prints, and everything it writes to the error stream, goes to `<OutputPath>\_logs\<slug>-<timestamp>.log`. **The console is not redacted, so the log is not either**: it holds what the review printed, such as the signed-in account, the tenant and the titles of the most urgent findings. The logs stay inside the portfolio folder; do not publish `_logs`. A log is cut at 64 MB.
3. The exit code is captured. The review exits with `0` (finished), `2` (the `-FailOn` gate found open gaps) or `3` (the tenant could not be rated) after it has written its run folder: all three count as **finished**. Any other code, a review that could not start, or a review that ran past its timeout (the whole process tree is stopped) counts as **failed**, and the runner **carries on with the next tenant**.
4. `last-attempt.json` is written in the tenant folder (the tenant, the customer, the start and end, the exit code, the result `Finished`, `Failed`, `Timed out` or `Not started`, the run folder, the log and the duration; no secret and no output of the review). A later aggregate, even one run on its own, uses it: a tenant whose review failed before it wrote any run is a **No run** row, and a tenant with an earlier run shows a **Last attempt** chip.
5. When all reviews are done the portfolio is written, and the console says how many finished and how many failed.

`-MaxParallel N` (1 to 16, default 1) runs N reviews at the same time. **A review already makes thousands of calls** (about 530 for 10 environments and 7,000 for 200, one after the other), so N at once send N times as many calls to Microsoft at the same moment, and throttling (HTTP 429) can slow or fail them. The script warns when you raise it. Start with 1, or 2 at most, and read `api-log.csv` of a run.

`-WhatIf` prints the plan (the folder, the exact command line and the timeout of every review, and the logs folder) and starts nothing and writes nothing.

| Exit code | Meaning |
|---|---|
| `0` | The portfolio was written and every review finished. |
| `2` | The portfolio was written, but at least one review failed, timed out or could not start. The portfolio shows the tenant; the log says why. |
| `1` | A mistake in an input (the tenant file, a path) or an error. The console prints `ERROR`, and `Try` says what to do. Nothing was started when the tenant file is wrong. |

## Sharing a redacted copy

```powershell
.\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs -OutputPath D:\ppcs-shared -Redact -RedactionMapPath D:\private\portfolio-map.csv
```

`-Redact` replaces every customer name with `Tenant 01`, `Tenant 02` and so on and every tenant ID with `tenant-01`, in all three files, with the same pseudonym for the same tenant. The numbers follow the order of the tenant IDs, so they do not depend on a name, and they stay stable when you keep `-RedactionMapPath` (a CSV with `Pseudonym`, `Original` and `Kind`, read the next time and written again; a tenant keeps its number when tenants are added). **The map holds the real names: keep it private.** The script refuses a map inside the output folder. A run folder that could not be read becomes `Unreadable run 01`.

**The links and the folder names are left out.** A link in a portfolio shows the folder names (which are often the customer names), and the folders it points to hold the unredacted reports, so in a redacted portfolio the three links, the run folder and the outcome reasons are empty (a reason can name things). The rank and the sorting are worked out after the names are replaced, so no real name decides an order. The page says "Redacted" and carries a notice. Redaction is best effort: read the three files before you share them, and keep the unredacted folders private. A run that was itself made with `-Redact` cannot be matched to a tenant (its tenant ID is a pseudonym that is the same for every tenant), so it is grouped by its folder.

## Running it on a schedule

Schedule the portfolio command, not the review script: it runs every review and writes the portfolio.

```powershell
pwsh -NoProfile -File D:\ppcs-tools\companions\Invoke-PPCSPortfolio.ps1 -Path D:\ppcs -ConfigPath D:\ppcs\tenants.json -MaxParallel 2
```

The scheduler has to give the process PowerShell 7, a folder it can write to and the secret in its environment (from a secret store or the protected variables of the scheduler; never in the tenant file or on the command line), and it must allow the run enough time: the longest review, times the number of tenants, divided by `-MaxParallel`. Check the exit code: `2` means the portfolio is written but at least one review needs a look. The GitHub Actions and Azure DevOps templates in `companions/templates` ([scheduling.md](scheduling.md)) are YAML that you edit, so put the command above in place of their review step. `companions/Register-PPCSSchedule.ps1` registers the review of one tenant and does not start this script: for a Task Scheduler task that runs the portfolio, register a task of your own with the command above. Run it monthly, as the review itself is run (the **Stale** limit of 35 days allows for a month plus a few days).

## Limits and decisions to know about

- **Not a verdict.** Every number comes from `run-summary.json` of a run. Nothing is checked again, so a run is as old as its date, and a score from another script version, profile or scan limit is not strictly comparable (the row says when two runs differ).
- **A failed run has no score.** The review itself says Not rated for FAILED and NOT RELIABLE, so the portfolio shows no score for them, ranks them first and never averages them.
- **Tenants are matched by the tenant ID in the run.** A run with no usable tenant ID, or one made with `-Redact`, is grouped by its folder and says so.
- **Folders.** The scan goes three levels deep and does not follow links. A folder it could not list is counted and named on the page. A file that is online only (OneDrive Files On-Demand) has to be downloaded when it is opened, and cannot be opened offline ([Can't open online-only file](https://learn.microsoft.com/en-us/troubleshoot/sharepoint/lists-and-libraries/cant-open-online-only-file) on Learn), so a portfolio root in a synced folder can be slow or fail: keep the root on a local disk or a file share, or make the folder available offline first.
- **Large portfolios.** The page and the files were tested with 1, 10 and 500 made-up tenants. The page of 500 tenants is about 650 KB; use `-TopN` for a shorter page, and the CSV or JSON file for the rest.
- **The tests use made-up data.** `tools\Test-Portfolio.ps1` builds run folders from the real shape of `run-summary.json` and runs the script against a stub review script; nothing here was run against a real tenant.

## When something is wrong

| Message or symptom | What to do |
|---|---|
| `No review run was found under ...` | Check `-Path`: a run folder is a folder that holds `run-summary.json`, directly under the folder or in a folder for each tenant, up to three levels deep. |
| A row says **Could not read** | The reason is under the name: open that folder's `run-summary.json`. A review that was stopped part-way has no run summary, only a `partial` folder. |
| `The tenant file has N problems, so nothing was started` | Fix each line and run again; `-WhatIf` shows the plan. A line that says the field or the parameter looks like a secret means a secret must move to the environment. |
| A tenant is **No run** | Its review failed before it wrote a run. Open the log named in `last-attempt.json` in the tenant folder (the `_logs` folder of the output). |
| The exit code is `2` | At least one review failed, timed out or could not start. The portfolio is still written. |
| Reviews are slow or fail with HTTP 429 | Lower `-MaxParallel` (see above). |
